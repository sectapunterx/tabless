#include "CodeHighlighter.h"

#include "diag/Trace.h"
#include "markdown/LogSyntax.h"
#include "markdown/MdHighlighter.h"
#include "markdown/MdMath.h"
#include "markdown/TableCells.h"
#include "markdown/TableText.h"

#include <QAbstractTextDocumentLayout>
#include <QCache>
#include <QElapsedTimer>
#include <QFontInfo>
#include <QFontMetricsF>
#include <QHash>
#include <QMutex>
#include <QRegularExpression>
#include <QScopedValueRollback>
#include <QScopeGuard>
#include <QSet>
#include <QTextBlock>
#include <QTextCursor>
#include <QTextDocument>
#include <QTextLayout>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <functional>

namespace heap::md {

namespace {

QColor colorAt(const QVariantMap& palette, const char* key, const QColor& fallback) {
  const QVariant value = palette.value(QLatin1String(key));
  if(!value.isValid()) {
    return fallback;
  }
  const auto color = value.value<QColor>();
  return color.isValid() ? color : fallback;
}

// A fence opens with three or more backticks or tildes; the info string after
// it names the language.
const QRegularExpression& fenceRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s{0,3}(`{3,}|~{3,})\\s*([A-Za-z0-9_+#.-]*)"));
  return rx;
}

const QRegularExpression& atxHeadingRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s{0,3}(#{1,6})(\\s+.*)?$"));
  return rx;
}

// A line of only = or - under text makes that text a heading. A per-line
// highlighter cannot see the text above it, but it can at least mark the
// underline, which is what the old one missed entirely.
const QRegularExpression& setextRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s{0,3}(={2,}|-{2,})\\s*$"));
  return rx;
}

const QRegularExpression& thematicBreakRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s{0,3}(?:-\\s*){3,}$|^\\s{0,3}(?:\\*\\s*){3,}$|^\\s{0,3}(?:_\\s*){3,}$"));
  return rx;
}

const QRegularExpression& listMarkerRx() {
  static const QRegularExpression rx(QStringLiteral("^(\\s*)([-*+]|\\d+[.)])(\\s+)(\\[([ xX])\\]\\s+)?"));
  return rx;
}

// "> [!note] Title": a callout's first line; the kind is group 1.
const QRegularExpression& calloutRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s*(?:>\\s?)+(\\[!([A-Za-z]+)\\][+-]?\\s*)"));
  return rx;
}

const QRegularExpression& quoteRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s*(?:>\\s?)+"));
  return rx;
}

const QRegularExpression& tableRowRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s*\\|.*\\|\\s*$"));
  return rx;
}

// The |---| line under a table's header, as decorations() reads it.
const QRegularExpression& tableSeparatorRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s*\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?\\s*$"));
  return rx;
}

// A table line's cells as the grid draws them, "\|" a "|" in its cell.
QStringList drawnCells(const QString& line) {
  QString l = line.trimmed();
  if(l.startsWith(QLatin1Char('|'))) {
    l.remove(0, 1);
  }
  if(l.endsWith(QLatin1Char('|'))) {
    l.chop(1);
  }
  QStringList cells;
  QString cur;
  for(qsizetype k = 0; k < l.size(); ++k) {
    if(l.at(k) == QLatin1Char('\\') && k + 1 < l.size() && l.at(k + 1) == QLatin1Char('|')) {
      cur += QLatin1Char('|');
      ++k;
    } else if(l.at(k) == QLatin1Char('|')) {
      cells << cur.trimmed();
      cur.clear();
    } else {
      cur += l.at(k);
    }
  }
  cells << cur.trimmed();
  return cells;
}

// The |---| line's own height: a hairline in the header's box.
constexpr qreal kTableRuleHeight = 1;

// Per-block metadata kept across incremental re-highlights:
// - fenceLanguage: open fence language relayed down fenced code lines
// - calloutKind: active "[!kind]" relayed O(1) down contiguous '>' lines
// - listContext: true inside a list item or blank/indented continuation under one (O(1) indented-code disambiguation)
// - hasTableRowLook / tableRowHidden: how a table row was last drawn (E2-1)
// - wasRevealed / hasCollapsibleMarkup: skips rehighlightBlock on caret moves that do not change hidden markup
// - lastTableLayoutSig: last laid-out grid dimensions for incremental tableGridsChanged detection
class BlockMeta : public QTextBlockUserData {
 public:
  QString fenceLanguage;
  QString calloutKind;
  QList<qreal> lastTableLayoutSig;
  bool hasTableRowLook = false;
  bool tableRowHidden = false;
  bool wasRevealed = false;
  bool hasCollapsibleMarkup = false;
  bool listContext = false;
  bool delimitedFence = false;
  bool logFence = false;
};

const BlockMeta* blockMetaOf(const QTextBlock& block) {
  return block.isValid() ? dynamic_cast<const BlockMeta*>(block.userData()) : nullptr;
}

bool mayBeFenceLine(const QString& s) {
  qsizetype k = 0;
  while(k < s.size() && k < 4 && s.at(k) == QLatin1Char(' ')) {
    ++k;
  }
  return k < s.size() && (s.at(k) == QLatin1Char('`') || s.at(k) == QLatin1Char('~'));
}

enum LineCharBits : uint32_t {
  kChStar = 1u << 0,
  kChUnder = 1u << 1,
  kChBacktick = 1u << 2,
  kChTilde = 1u << 3,
  kChEq = 1u << 4,
  kChLBracket = 1u << 5,
  kChLParen = 1u << 6,
  kChBang = 1u << 7,
  kChHash = 1u << 8,
  kChAt = 1u << 9,
  kChLt = 1u << 10,
  kChDollar = 1u << 11,
  kChBackslash = 1u << 12,
  kChColon = 1u << 13,
  kChGt = 1u << 14,
};

uint32_t scanLineChars(const QString& line) {
  uint32_t mask = 0;
  const QChar* d = line.constData();
  const qsizetype n = line.size();
  for(qsizetype i = 0; i < n; ++i) {
    switch(d[i].unicode()) {
      case '*':
        mask |= kChStar;
        break;
      case '_':
        mask |= kChUnder;
        break;
      case '`':
        mask |= kChBacktick;
        break;
      case '~':
        mask |= kChTilde;
        break;
      case '=':
        mask |= kChEq;
        break;
      case '[':
        mask |= kChLBracket;
        break;
      case '(':
        mask |= kChLParen;
        break;
      case '!':
        mask |= kChBang;
        break;
      case '#':
        mask |= kChHash;
        break;
      case '@':
        mask |= kChAt;
        break;
      case '<':
        mask |= kChLt;
        break;
      case '$':
        mask |= kChDollar;
        break;
      case '\\':
        mask |= kChBackslash;
        break;
      case ':':
        mask |= kChColon;
        break;
      case '>':
        mask |= kChGt;
        break;
      default:
        break;
    }
  }
  return mask;
}

bool mayHaveInlineCollapsible(const QString& line) {
  constexpr uint32_t kCollapsibleMask =
      kChStar | kChUnder | kChBacktick | kChLBracket | kChTilde | kChEq | kChDollar | kChHash | kChLt | kChAt | kChBackslash | kChColon;
  return (scanLineChars(line) & kCollapsibleMask) != 0;
}

// A line that is only a picture: drawn as a figure, its alt text the caption
// under it (a-09). Group 1 is the alt text, 2 the address.
const QRegularExpression& imageLineRx() {
  static const QRegularExpression rx(QStringLiteral("^\\s*!\\[([^\\]\\n]*)\\]\\(([^)\\s]*)(?:\\s+\"[^\"]*\")?\\)\\s*$"));
  return rx;
}

// Keep the hidden markup, the visible label and the click target in sync.
// 1 is the label, 2 the closing markup, 3 an angle-bracketed destination,
// 4 a plain destination. (?4) consumes balanced parentheses in paths.
const QRegularExpression& inlineLinkRx() {
  static const QRegularExpression rx(
      QStringLiteral(R"rx((?<!!)\[((?:\\[^\n]|[^\]\\\n])++)(\]\(\h*(?:<([^>\n]*)>|((?:[^\\\s()<>]++|\\[^\n]|\((?4)\))*+)))rx"
                     R"rx((?:\h+(?:"[^"\n]*"|'[^'\n]*'|\([^)\n]*\)))?\h*\)))rx"));
  return rx;
}

const QRegularExpression& bareLinkRx() {
  static const QRegularExpression rx(
      QStringLiteral(R"rx(\b(?:https?|tabless)://(?:[^\s()<>\[\]]++|\[[^\s\[\]]++\]|(\((?:[^\s()<>]++|(?1))*+\)))++)rx"));
  return rx;
}

// The sheet's proportions against its 15px body text (H2/Q-Knowledge,
// N/X-Oth-Knowledge): a list's gutter 20, `code` 13, a caption 12.
constexpr qreal kListGutter = 20.0 / 15.0;
constexpr qreal kTaskGutter = 1.6;  // the box (14) and the gap after it
constexpr qreal kCodeScale = 13.0 / 15.0;
constexpr qreal kCaptionScale = 12.0 / 15.0;

}  // namespace

MdHighlighter::MdHighlighter(QObject* parent) : QSyntaxHighlighter(parent) {
  rebuildFormats();
}

MdHighlighter::~MdHighlighter() {
  disconnect(m_contentsWatch);
  disconnect(m_historyWatch);
  disconnect(m_layoutSizeWatch);
}

qreal MdHighlighter::markerWidth(const QFont& font, const QString& text) const {
  // A pasted checklist can repeat a handful of markers thousands of times.
  // Cache only their widths, never link targets or arbitrary note text.
  if(text.size() > 24) {
    return QFontMetricsF(font).horizontalAdvance(text);
  }
  if(m_markerFont != font) {
    m_markerFont = font;
    m_markerWidths.clear();
  }
  const auto found = m_markerWidths.constFind(text);
  if(found != m_markerWidths.cend()) {
    return *found;
  }
  if(m_markerWidths.size() >= 128) {
    m_markerWidths.clear();
  }
  const qreal value = QFontMetricsF(font).horizontalAdvance(text);
  m_markerWidths.insert(text, value);
  return value;
}

void MdHighlighter::bumpDocumentRevision() {
  ++m_documentRevision;
  emit documentRevisionChanged();
}

void MdHighlighter::markDirtyBlocks(int firstBlock, int lastBlock) {
  if(firstBlock < 0 || lastBlock < firstBlock) {
    return;
  }
  m_dirtyBlockMin = m_dirtyBlockMin < 0 ? firstBlock : std::min(m_dirtyBlockMin, firstBlock);
  m_dirtyBlockMax = std::max(m_dirtyBlockMax, lastBlock);
}

void MdHighlighter::ensureDocumentConnected() {
  QTextDocument* doc = document();
  if(doc != m_watchedDoc) {
    disconnect(m_contentsWatch);
    disconnect(m_historyWatch);
    disconnect(m_layoutSizeWatch);
    m_layoutUndo.clear();
    m_layoutRedo.clear();
    m_fenceEnds.clear();
    m_watchedDoc = doc;
    m_lastDocSize = QSizeF();
    if(doc != nullptr) {
      // Reusing a control for identical text may clear its native history
      // without changing a single character.
      m_historyWatch = connect(doc, &QTextDocument::undoAvailable, this, [this](bool available) {
        if(!available) {
          m_layoutUndo.clear();
        }
      });
      m_contentsWatch = connect(doc, &QTextDocument::contentsChange, this, [this, doc](int from, int charsRemoved, int charsAdded) {
        if(m_applyingLook || m_inRevealMoved) {
          return;
        }
        m_fenceEnds.clear();
        if(!doc->isRedoAvailable()) {
          m_layoutRedo.clear();
        }
        if(from == 0 && charsRemoved > 0 && charsAdded > 0) {
          m_lookAllDirty = true;
        }
        bumpDocumentRevision();
      });
    }
  }
}

void MdHighlighter::layoutSizeChanged(const QSizeF& size) {
  QTextDocument* doc = document();
  if(doc != nullptr && std::abs(doc->textWidth() - m_lookTextWidth) > 0.5) {
    m_lookAllDirty = true;
    scheduleBlockLook();
  }
  if(std::abs(size.width() - m_lastDocSize.width()) > 0.5 || std::abs(size.height() - m_lastDocSize.height()) > 0.5) {
    m_lastDocSize = size;
    if(!m_applyingLook) {
      bumpDocumentRevision();
    }
  }
}

bool MdHighlighter::loadLargeSource(QObject* editor, const QString& text) {
  QTextDocument* doc = document();
  if(text.size() < 4096 || !doc || !m_livePreview || metric("leading") <= 0 || m_applyingLook || !m_target ||
     m_target->parent() != editor || m_target->textDocument() != doc || doc->signalsBlocked()) {
    return false;
  }

  // setPlainText starts with Qt's default line height and width. A later
  // change to every paragraph then measures and shapes the entire note
  // a second time. Seed the prose format in the same edit as the text.
  // Headings, tables and fences still receive their own block look.
  m_layoutUndo.clear();
  m_layoutRedo.clear();
  m_lookAllDirty = true;
  const bool undo = doc->isUndoRedoEnabled();
  doc->setUndoRedoEnabled(false);
  QTextBlockFormat prose;
  prose.setLineHeight(std::round(bodyPx() * metric("leading")), QTextBlockFormat::FixedHeight);
  prose.setRightMargin(std::max<qreal>(0, metric("proseRight")));

  QTextCursor cursor(doc);
  cursor.beginEditBlock();
  cursor.select(QTextCursor::Document);
  cursor.removeSelectedText();
  cursor.setBlockFormat(prose);
  cursor.setBlockCharFormat(QTextCharFormat());
  cursor.insertText(text, QTextCharFormat());
  cursor.endEditBlock();
  doc->setUndoRedoEnabled(undo);
  return true;
}

void MdHighlighter::passLayoutHistory(bool redo) {
  QTextDocument* doc = document();
  if(doc == nullptr || m_applyingLook) {
    return;
  }
  auto& steps = redo ? m_layoutRedo : m_layoutUndo;
  auto& passed = redo ? m_layoutUndo : m_layoutRedo;
  const QScopedValueRollback guard(m_applyingLook, true);
  while(!steps.isEmpty()) {
    const auto step = steps.last();
    if(doc->availableUndoSteps() != (redo ? step.from : step.to)) {
      break;
    }
    if(redo) {
      doc->redo();
    } else {
      doc->undo();
    }
    passed.append(steps.takeLast());
  }
}

namespace {
constexpr int kBulkHighlightBlocks = 128;
}

void MdHighlighter::rehighlight() {
#if QT_VERSION >= QT_VERSION_CHECK(6, 4, 0)
  // Reformatting every decorated line otherwise invalidates the layout
  // repeatedly, even inside QSyntaxHighlighter's single edit block. Leave
  // another caller's layout suspension intact.
  if(auto* doc = document(); doc && doc->blockCount() >= kBulkHighlightBlocks && doc->isLayoutEnabled()) {
    doc->setLayoutEnabled(false);
    const auto restore = qScopeGuard([owner = QPointer<QTextDocument>(doc)] {
      if(owner) {
        owner->setLayoutEnabled(true);
      }
    });
    QSyntaxHighlighter::rehighlight();
    return;
  }
#endif
  QSyntaxHighlighter::rehighlight();
}

void MdHighlighter::setTarget(QQuickTextDocument* target) {
  if(m_target == target) {
    return;
  }
  m_target = target;
  m_tableUnit = {-1, -1};
  m_lookAllDirty = true;
  m_dirtyBlockMin = -1;
  m_dirtyBlockMax = -1;
  m_lookSliceCursor = -1;
  m_lookSliceLaidOut.clear();
  setDocument(target != nullptr ? target->textDocument() : nullptr);
  ensureDocumentConnected();
  // Sizes measured from the document's font (`code`, captions) come now.
  rebuildFormats();
  // Attaching to preloaded text normally queues a full, unbatched pass
  // inside Qt. An explicit pass consumes that pending work as well.
  if(document() && document()->blockCount() >= kBulkHighlightBlocks) {
    rehighlight();
  }
  bumpDocumentRevision();
  emit targetChanged();
}

void MdHighlighter::setPalette(const QVariantMap& palette) {
  if(m_palette == palette) {
    return;
  }
  m_palette = palette;
  rebuildFormats();
  rehighlight();
  emit paletteChanged();
}

void MdHighlighter::setHeadingScale(qreal scale) {
  if(qFuzzyCompare(m_headingScale, scale)) {
    return;
  }
  m_headingScale = scale;
  m_lookAllDirty = true;
  rebuildFormats();
  rehighlight();
  emit headingScaleChanged();
}

void MdHighlighter::setLivePreview(bool on) {
  if(m_livePreview == on) {
    return;
  }
  m_livePreview = on;
  m_lookAllDirty = true;
  // Links and `code` read differently drawn than as source (a-06, b-25).
  rebuildFormats();
  rehighlight();
  bumpDocumentRevision();
  emit livePreviewChanged();
}

void MdHighlighter::setRevealStart(int position) {
  if(m_revealStart == position) {
    return;
  }
  const int oldStart = m_revealStart;
  m_revealStart = position;
  revealMoved(oldStart, m_revealEnd);
  emit revealChanged();
}

void MdHighlighter::setRevealEnd(int position) {
  if(m_revealEnd == position) {
    return;
  }
  const int oldEnd = m_revealEnd;
  m_revealEnd = position;
  revealMoved(m_revealStart, oldEnd);
  emit revealChanged();
}

void MdHighlighter::setRevealRange(int start, int end) {
  if(m_revealStart == start && m_revealEnd == end) {
    return;
  }
  const int oldStart = m_revealStart;
  const int oldEnd = m_revealEnd;
  m_revealStart = start;
  m_revealEnd = end;
  revealMoved(oldStart, oldEnd);
  emit revealChanged();
}

void MdHighlighter::setMonoFamily(const QString& family) {
  if(m_monoFamily == family) {
    return;
  }
  m_monoFamily = family;
  m_lookAllDirty = true;
  rebuildFormats();
  rehighlight();
  emit monoFamilyChanged();
}

void MdHighlighter::setDisplayFamily(const QString& family) {
  if(m_displayFamily == family) {
    return;
  }
  m_displayFamily = family;
  m_lookAllDirty = true;
  rebuildFormats();
  rehighlight();
  emit displayFamilyChanged();
}

void MdHighlighter::setTicketTitles(const QVariantMap& titles) {
  if(m_ticketTitles == titles) {
    return;
  }
  m_ticketTitles = titles;
  if(m_livePreview) {
    rehighlight();
    bumpDocumentRevision();
  }
  emit ticketTitlesChanged();
}

void MdHighlighter::setMetrics(const QVariantMap& metrics) {
  if(m_metrics == metrics) {
    return;
  }
  // A column resize or an image finishing its load affects paragraph layout
  // only. Re-parsing the whole buffer here would also repeat syntax work on
  // every intermediate width while a pane is opening or being resized.
  const auto changed = [this, &metrics](const char* key) {
    return metrics.value(QLatin1String(key)).toReal() != metric(key);
  };
  const bool bodyChanged = changed("body");
  const bool charactersChanged = bodyChanged || changed("ticketScale") || changed("ticketChrome") || changed("codePad");
  m_metrics = metrics;
  m_lookAllDirty = true;
  if(bodyChanged) {
    rebuildFormats();
  }
  if(charactersChanged) {
    rehighlight();
  } else {
    scheduleBlockLook();
  }
  emit metricsChanged();
}

qreal MdHighlighter::metric(const char* key) const {
  return m_metrics.value(QLatin1String(key)).toReal();
}

QFont MdHighlighter::bodyFont() const {
  return document() != nullptr ? document()->defaultFont() : QFont();
}

qreal MdHighlighter::bodyPx() const {
  const qreal given = metric("body");
  if(given > 0) {
    return given;
  }
  const QFont f = bodyFont();
  return f.pixelSize() > 0 ? f.pixelSize() : QFontInfo(f).pixelSize();
}

int MdHighlighter::headingPx(int level) const {
  // The sheet sets H1 at twice the text and H2 at 1.2 (30 and 18 over 15);
  // headingScale is H1's, the levels under it closer to the text, and 1.0
  // keeps an even page. Pixel sizes, not FontSizeAdjustment's coarse steps,
  // so the ratio holds at every interface scale.
  static constexpr qreal kShare[6] = {1.0, 0.2, 0.1, 0.0, 0.0, 0.0};
  const qreal ratio = 1.0 + (m_headingScale - 1.0) * kShare[std::clamp(level, 1, 6) - 1];
  return std::max(1, static_cast<int>(std::round(bodyPx() * ratio)));
}

void MdHighlighter::spaceAfter(int pos, qreal spacing) {
  if(pos < 0 || std::abs(spacing) < 0.01) {
    return;
  }
  QTextCharFormat f = format(pos);
  f.setFontLetterSpacingType(QFont::AbsoluteSpacing);
  f.setFontLetterSpacing(spacing);
  setFormat(pos, 1, f);
}

MdHighlighter::ListIndent MdHighlighter::listIndentFor(const QString& line,
                                                       const QRegularExpressionMatch& m,
                                                       const QFont& font,
                                                       qreal px) const {
  ListIndent out;
  if(!m.hasMatch()) {
    return out;
  }
  const qreal gutter = std::round(px * kListGutter);
  const QString lead = m.captured(1);
  const QString prefix = line.mid(m.capturedStart(2), m.capturedEnd() - m.capturedStart(2));
  // Two spaces a level, as the overlay counts a bullet's depth.
  const qreal leadWidth = static_cast<qreal>(lead.size() / 2) * gutter;
  const qreal natural = markerWidth(font, prefix);
  const qreal room = std::max(m.capturedLength(4) <= 0 ? gutter : std::round(px * kTaskGutter), natural);
  out.ok = true;
  out.leadEnd = static_cast<int>(m.capturedEnd(1));
  out.prefixEnd = static_cast<int>(m.capturedEnd());
  out.leadSpacing = lead.isEmpty() ? 0.0 : leadWidth - markerWidth(font, lead);
  out.prefixSpacing = room - natural;
  out.indent = leadWidth + room;
  return out;
}

MdHighlighter::ListIndent MdHighlighter::listIndent(const QString& line) const {
  return listIndentFor(line, listMarkerRx().match(line), bodyFont(), bodyPx());
}

namespace {

// Decorations and caret movements record ordinary code block boundaries. The
// index is cleared on text changes. A table fence deliberately has no entry
// because moving the caret inside it reveals every source row.
QMap<int, int>::const_iterator containingFence(const QMap<int, int>& ends, int position) {
  auto it = ends.upperBound(position);
  if(it != ends.cbegin()) {
    --it;
    if(*it < 0 || position <= *it) {
      return it;
    }
  }
  return ends.cend();
}

}  // namespace

QPair<QTextBlock, QTextBlock> MdHighlighter::revealUnit(const QTextBlock& block) const {
  // A table is drawn as one grid and a fence as one box: the caret on any of
  // their lines shows all of their source.
  const bool steadyFence = m_textSteady && block.isValid() && (block.userState() == InFence || block.previous().userState() == InFence);
  if(steadyFence && !m_fenceEnds.isEmpty()) {
    const auto it = containingFence(m_fenceEnds, block.position());
    if(it != m_fenceEnds.cend()) {
      const auto* doc = block.document();
      return {doc->findBlock(it.key()), *it < 0 ? doc->lastBlock() : doc->findBlock(*it)};
    }
  }
  const auto isTable = [](const QTextBlock& b) {
    if(!b.isValid()) {
      return false;
    }
    const QString text = b.text();
    return text.contains(QLatin1Char('|')) && tableRowRx().match(text).hasMatch();
  };
  // Before the first decoration pass a log record such as "| INFO | 42 |"
  // still belongs to the surrounding fence, not an inline Markdown table.
  const auto* meta = steadyFence ? blockMetaOf(block) : nullptr;
  if((meta == nullptr || !meta->logFence) && isTable(block)) {
    // Every row of a table asks this, so the walk over the table is kept:
    // a walk a row made a pass over a 200-row table 40 000 matches (E2-1).
    // It holds while the text does - an edit opens a new revision - and
    // through revealMoved, which edits no text but opens a revision a line.
    QTextDocument* doc = document();
    const int number = block.blockNumber();
    if(doc != nullptr && m_tableUnit.first >= 0 && number >= m_tableUnit.first && number <= m_tableUnit.second &&
       (m_textSteady || doc->revision() == m_tableUnitRevision)) {
      return {doc->findBlockByNumber(m_tableUnit.first), doc->findBlockByNumber(m_tableUnit.second)};
    }
    QTextBlock first = block;
    QTextBlock last = block;
    while(isTable(first.previous())) {
      first = first.previous();
    }
    while(isTable(last.next())) {
      last = last.next();
    }
    m_tableUnit = {first.blockNumber(), last.blockNumber()};
    m_tableUnitRevision = doc != nullptr ? doc->revision() : -1;
    return {first, last};
  }
  const auto inMath = [](const QTextBlock& b) {
    return b.isValid() && b.userState() == InMathBlock;
  };
  if(inMath(block) || inMath(block.previous())) {
    QTextBlock first = block;
    while(inMath(first.previous())) {
      first = first.previous();
    }
    QTextBlock last = block;
    while(inMath(last) && last.next().isValid()) {
      last = last.next();
    }
    return {first, last};
  }
  const auto inFence = [](const QTextBlock& b) {
    return b.isValid() && b.userState() == InFence;
  };
  const QString text = block.text();
  const bool opens = (text.contains(QLatin1Char('`')) || text.contains(QLatin1Char('~'))) && fenceRx().match(text).hasMatch() &&
                     !inFence(block.previous());
  if(inFence(block) || inFence(block.previous()) || opens) {
    QTextBlock first = block;
    for(QTextBlock prev = first.previous(); inFence(prev); prev = prev.previous()) {
      first = prev;
    }
    QTextBlock last = block;
    while(inFence(last)) {
      const QTextBlock next = last.next();
      if(!next.isValid()) {
        break;
      }
      last = next;
    }
    return {first, last};
  }
  return {block, block};
}

bool MdHighlighter::revealed(const QTextBlock& block) const {
  if(m_revealStart < 0) {
    return false;
  }
  // A drawn table keeps its grid with the caret in it: its cells are edited
  // in place, the raw "|" never shows (dogfood 2026-10-30).
  if(block.userState() == InTable) {
    return false;
  }
  const int from = std::min(m_revealStart, std::max(m_revealEnd, m_revealStart));
  const int to = std::max(m_revealStart, m_revealEnd);
  const auto [first, last] = revealUnit(block);
  const int start = first.position();
  const int end = last.position() + last.length() - 1;  // the line break belongs to it
  return from <= end && to >= start;
}

void MdHighlighter::ghost(int start, int length) {
  if(length <= 0) {
    return;
  }
  QTextCharFormat f = format(start);
  f.merge(m_ghost);
  setFormat(start, length, f);
}

void MdHighlighter::revealMoved(int oldStart, int oldEnd) {
  if(!m_livePreview || document() == nullptr) {
    return;
  }
  // Only the lines entering or leaving the range change: a full pass on
  // every caret move would be felt in a long note.
  const auto range = [](int a, int b) {
    return std::make_pair(std::min(a, std::max(a, b)), std::max(a, b));
  };
  const auto [oa, ob] = range(oldStart, oldEnd < 0 ? oldStart : oldEnd);
  const auto [na, nb] = range(m_revealStart, m_revealEnd < 0 ? m_revealStart : m_revealEnd);
  QTextDocument* doc = document();
  // No text changes from here to the end, so what revealUnit learns of a
  // table holds for all of it.
  m_textSteady = true;
  m_inRevealMoved = true;
  m_tableUnit = {-1, -1};
  bool heightShifted = false;
  const auto blockLayoutHeight = [](const QTextBlock& b) -> qreal {
    const QTextLayout* tl = b.layout();
    return (tl != nullptr && tl->lineCount() > 0) ? tl->boundingRect().height() : -1.0;
  };
  // Ctrl+V moves the caret before the queued viewport pass. Reuse the
  // bounds we just walked for the marker checks and the next viewport.
  // Never infer an end from a partial highlighting pass, or skip the
  // body of a CSV/TSV fence: its individual rows change on reveal.
  const auto endpoint = [&](int pos) {
    const auto unit = revealUnit(doc->findBlock(pos));
    const auto& [first, last] = unit;
    if(first != last && first.userState() == InFence && last.userState() == Normal && !m_fenceEnds.contains(first.position())) {
      const auto* meta = blockMetaOf(first);
      if(meta != nullptr && meta->logFence && !meta->delimitedFence) {
        const auto start = fenceRx().match(first.text());
        const auto end = fenceRx().match(last.text());
        if(start.hasMatch() && isLogLanguage(start.captured(2)) && end.hasMatch() && end.captured(2).isEmpty()) {
          m_fenceEnds.insert(first.position(), last.position());
        }
      }
    }
    return unit;
  };
  const auto refresh = [&](int a, int b) {
    if(a < 0 || a >= doc->characterCount()) {
      return;
    }
    const auto left = endpoint(a);
    QTextBlock block = left.first;
    const QTextBlock last = a == b ? left.second : endpoint(std::min(b, doc->characterCount() - 1)).second;
    while(block.isValid()) {
      // Only re-highlight blocks whose visible/hidden markup look actually changes:
      // moving the caret within a line or across plain prose touches nothing.
      // Never wrap two distant blocks in one QTextCursor edit block: QTextDocument
      // merges dirty spans inside an edit block into [minPos..maxPos], which would
      // re-layout the entire document when clicking across a large note.
      const auto* meta = blockMetaOf(block);
      bool need = false;
      if(meta == nullptr) {
        need = true;
      } else if(meta->hasTableRowLook) {
        need = meta->tableRowHidden == revealed(block);
      } else if(meta->hasCollapsibleMarkup) {
        need = meta->wasRevealed != revealed(block);
      }
      if(need) {
        const qreal beforeH = blockLayoutHeight(block);
        rehighlightBlock(block);
        const qreal afterH = blockLayoutHeight(block);
        if(beforeH >= 0.0 && afterH >= 0.0 && std::abs(afterH - beforeH) > 0.5) {
          heightShifted = true;
        }
      }
      if(block == last) {
        break;
      }
      // Only the two fence markers can change. Jump over the body instead
      // of visiting every log line twice per caret movement.
      if(block.userState() == InFence && block.previous().userState() != InFence) {
        const auto end = m_fenceEnds.constFind(block.position());
        if(end != m_fenceEnds.cend() && *end > block.position() && *end <= last.position()) {
          block = doc->findBlock(*end);
          continue;
        }
      }
      block = block.next();
    }
  };
  refresh(oa, ob);
  refresh(na, nb);
  m_inRevealMoved = false;
  m_textSteady = false;
  m_tableUnit = {-1, -1};
  if(heightShifted) {
    emit layoutShifted();
  }
  // The cell with the caret is measured as its source: into, out of and
  // across a table its rows are sized again.
  const auto markTableAt = [this, doc](int pos) {
    if(pos < 0) {
      return false;
    }
    const QTextBlock b = doc->findBlock(pos);
    if(!b.isValid() || b.userState() != InTable) {
      return false;
    }
    QTextBlock first = b;
    QTextBlock last = b;
    while(first.previous().isValid() && first.previous().userState() == InTable) {
      first = first.previous();
    }
    while(last.next().isValid() && last.next().userState() == InTable) {
      last = last.next();
    }
    markDirtyBlocks(first.blockNumber(), last.blockNumber());
    return true;
  };
  const bool t1 = markTableAt(oa);
  const bool t2 = ob != oa && markTableAt(ob);
  const bool t3 = markTableAt(na);
  const bool t4 = nb != na && markTableAt(nb);
  if(t1 || t2 || t3 || t4) {
    scheduleBlockLook();
  }
}

QList<QPair<int, int>> MdHighlighter::hiddenMarkup(const QString& line) {
  QList<QPair<int, int>> out;
  const uint32_t mask = scanLineChars(line);
  if(mask == 0) {
    return out;
  }
  const auto add = [&out](qsizetype start, qsizetype length) {
    if(length > 0) {
      out.append({static_cast<int>(start), static_cast<int>(length)});
    }
  };
  // "## " of a heading.
  // A bare "#" is an empty heading, and "1. # Title" a heading in a list
  // item: their "#" is markup too, not a character of the text.
  if((mask & kChHash) != 0) {
    static const QRegularExpression headingRx(QStringLiteral("^(\\s{0,3}#{1,6}(?:\\s+|$))"));
    if(const auto m = headingRx.match(line); m.hasMatch()) {
      add(m.capturedStart(1), m.capturedLength(1));
    } else if(const auto item = listMarkerRx().match(line); item.hasMatch()) {
      static const QRegularExpression itemHeadingRx(QStringLiteral("\\G#{1,6}(?:\\s+|$)"));
      if(const auto h = itemHeadingRx.match(line, item.capturedEnd()); h.hasMatch()) {
        add(h.capturedStart(), h.capturedLength());
      }
    }
  }
  // Inline code first: what is inside backticks is not markup.
  static const QRegularExpression codeRx(QStringLiteral("(`)([^`\\n]+)(`)"));
  QList<QPair<int, int>> code;
  if((mask & kChBacktick) != 0) {
    for(auto it = codeRx.globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      add(m.capturedStart(1), 1);
      add(m.capturedStart(3), 1);
      code.append({static_cast<int>(m.capturedStart()), static_cast<int>(m.capturedEnd())});
    }
  }
  const auto inCode = [&code](qsizetype at) {
    for(const auto& [a, b] : code) {
      if(at >= a && at < b) {
        return true;
      }
    }
    return false;
  };

  struct Pair {
    QRegularExpression rx;
    int open;
    int close;
    uint32_t needMask;
  };

  // The delimiters of a span: the opening and closing groups are hidden, the
  // text between keeps its style.
  static const Pair pairs[] = {
      {QRegularExpression(QStringLiteral("(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1")), 1, 1, kChStar | kChUnder},
      {QRegularExpression(QStringLiteral("(?<![*\\w])(\\*)(?!\\s)([^*\\n]+?)(\\*)(?!\\w)")), 1, 3, kChStar},
      {QRegularExpression(QStringLiteral("(?<![_\\w])(_)(?!\\s)([^_\\n]+?)(_)(?!\\w)")), 1, 3, kChUnder},
      {QRegularExpression(QStringLiteral("(~~)([^~\\n]+)(~~)")), 1, 3, kChTilde},
      {QRegularExpression(QStringLiteral("(==)([^=\\n]+)(==)")), 1, 3, kChEq},
  };
  for(const Pair& p : pairs) {
    if((mask & p.needMask) == 0) {
      continue;
    }
    for(auto it = p.rx.globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      if(inCode(m.capturedStart())) {
        continue;
      }
      add(m.capturedStart(p.open), m.capturedLength(p.open));
      // Group 1 doubles as the closing delimiter for ** and __.
      add(m.capturedEnd() - m.capturedLength(p.close), m.capturedLength(p.close));
    }
  }
  // [text](url): the brackets and the address go, the text stays as a link.
  if((mask & (kChLBracket | kChLParen)) == (kChLBracket | kChLParen)) {
    for(auto it = inlineLinkRx().globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      if(inCode(m.capturedStart())) {
        continue;
      }
      add(m.capturedStart(), 1);
      add(m.capturedStart(2), m.capturedLength(2));
    }
  }
  // "> [!note] Title": the kind is drawn as the callout's colour, the title stays.
  if((mask & (kChGt | kChLBracket | kChBang)) == (kChGt | kChLBracket | kChBang)) {
    if(const auto callout = calloutRx().match(line); callout.hasMatch()) {
      add(callout.capturedStart(1), callout.capturedLength(1));
    }
  }
  // [^1] is drawn as a raised "1"; a definition line "[^1]: text" as "1 text".
  if((mask & (kChLBracket | kChColon)) == (kChLBracket | kChColon)) {
    static const QRegularExpression footnoteDefRx(QStringLiteral("^(\\[\\^)[^\\]\\s]+(\\]:)"));
    const auto def = footnoteDefRx.match(line);
    if(def.hasMatch()) {
      add(def.capturedStart(1), 2);
      add(def.capturedStart(2), 2);
    }
  }
  // <kbd>Ctrl</kbd>: the key stays, in a key's face.
  if((mask & kChLt) != 0) {
    static const QRegularExpression kbdRx(QStringLiteral("(<kbd>)[^<\\n]*(</kbd>)"), QRegularExpression::CaseInsensitiveOption);
    for(auto it = kbdRx.globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      if(inCode(m.capturedStart())) {
        continue;
      }
      add(m.capturedStart(1), m.capturedLength(1));
      add(m.capturedStart(2), m.capturedLength(2));
    }
  }
  // ![alt](src): the alt text stays, read as the image's name (rich mode
  // draws no picture in the source).
  if((mask & (kChBang | kChLBracket | kChLParen)) == (kChBang | kChLBracket | kChLParen)) {
    static const QRegularExpression imageRx(QStringLiteral("(!\\[)([^\\]\\n]*)(\\]\\([^)\\n]*\\))"));
    for(auto it = imageRx.globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      if(inCode(m.capturedStart())) {
        continue;
      }
      add(m.capturedStart(1), 2);
      add(m.capturedStart(3), m.capturedLength(3));
    }
  }
  // [[target]] and [[target|alias]]: what is read is the target, or the alias.
  if((mask & kChLBracket) != 0) {
    static const QRegularExpression wikiRx(QStringLiteral("(\\[\\[)([^\\]|\\n]+\\|)?([^\\]\\n]+)(\\]\\])"));
    for(auto it = wikiRx.globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      if(inCode(m.capturedStart())) {
        continue;
      }
      add(m.capturedStart(1), 2);
      if(m.capturedLength(2) > 0) {
        add(m.capturedStart(2), m.capturedLength(2));
      }
      add(m.capturedStart(4), 2);
    }
  }
  // A backslash escape (\$, \*, \#): the backslash goes, the character stays.
  if((mask & kChBackslash) != 0) {
    static const QRegularExpression escapeRx(QStringLiteral("\\\\[!-/:-@\\[-`{-~]"));
    for(auto it = escapeRx.globalMatch(line); it.hasNext();) {
      const auto m = it.next();
      if(!inCode(m.capturedStart())) {
        add(m.capturedStart(), 1);
      }
    }
  }
  return out;
}

QVariantList MdHighlighter::decorations(const QString& text, const QVariantMap& ticketTitles) {
  QVariantList out;
  QString callout;  // the kind of the callout the quote being read opened
  const QStringList lines = text.split(QLatin1Char('\n'));
  QVector<int> starts(lines.size());
  int at = 0;
  for(int i = 0; i < lines.size(); ++i) {
    starts[i] = at;
    at += static_cast<int>(lines.at(i).size()) + 1;
  }
  const auto lineEnd = [&](int i) {
    return starts.at(i) + static_cast<int>(lines.at(i).size());
  };
  const QRegularExpression& separatorRx = tableSeparatorRx();
  const auto cellsOf = drawnCells;

  int i = 0;
  while(i < lines.size()) {
    const QString& line = lines.at(i);
    // Fenced code: one box from the opening fence to the closing one.
    if(const auto f = fenceRx().match(line); f.hasMatch()) {
      int j = i + 1;
      while(j < lines.size() && !(fenceRx().match(lines.at(j)).hasMatch() && fenceRx().match(lines.at(j)).captured(2).isEmpty())) {
        ++j;
      }
      // A fence never closed runs to the end of the note: drawn so, and
      // said so, rather than quietly swallowing everything after it.
      const bool closed = j < lines.size();
      const int last = std::min(j, static_cast<int>(lines.size()) - 1);
      const QStringList body = lines.mid(i + 1, (closed ? j : static_cast<int>(lines.size())) - i - 1);
      // ```csv / ```tsv: the grid of its records over the hidden source
      // (APP-315). A record whose quoted field runs over lines starts on its
      // first line; the lines after it are part of its row.
      if(const QChar sep = separatorForLanguage(f.captured(2), body.join(QLatin1Char('\n'))); closed && !sep.isNull() && !body.isEmpty()) {
        QVariantList rows;
        bool quoted = false;
        QString record;
        int recordLine = -1;
        for(int k = 0; k < body.size(); ++k) {
          const QString& l = body.at(k);
          if(!quoted) {
            if(recordLine >= 0) {
              const QStringList cells = parseDelimited(record, sep).value(0);
              rows.append(
                  QVariantMap{{"start", starts.at(recordLine)}, {"cells", cells}, {"header", rows.isEmpty()}, {"separator", false}});
            }
            record = l;
            recordLine = i + 1 + k;
          } else {
            record += QLatin1Char('\n') + l;
          }
          quoted = (quoted ? 1 : 0) + static_cast<int>(l.count(QLatin1Char('"'))) % 2 == 1;
        }
        if(recordLine >= 0) {
          rows.append(QVariantMap{{"start", starts.at(recordLine)},
                                  {"cells", parseDelimited(record, sep).value(0)},
                                  {"header", rows.isEmpty()},
                                  {"separator", false}});
        }
        out.append(
            QVariantMap{{"kind", "table"}, {"start", starts.at(i)}, {"end", lineEnd(last)}, {"rows", rows}, {"align", QVariantList()}});
        i = last + 1;
        continue;
      }
      out.append(QVariantMap{{"kind", "code"},
                             {"start", starts.at(i)},
                             {"end", lineEnd(last)},
                             {"bodyAt", i + 1 < lines.size() ? starts.at(i + 1) : lineEnd(i)},
                             {"language", f.captured(2)},
                             {"closed", closed},
                             {"fenced", true},
                             {"code", body.join(QLatin1Char('\n'))}});
      i = last + 1;
      continue;
    }
    // Indented code: four spaces (or a tab) after a blank line, not under a
    // list item, where the indent continues the item.
    static const QRegularExpression indentedRx(QStringLiteral("^(?: {4}|\\t)"));
    const auto blankAbove = i == 0 || lines.at(i - 1).trimmed().isEmpty();
    const auto underItem = [&]() {
      for(int k = i - 1; k >= 0; --k) {
        if(!lines.at(k).trimmed().isEmpty()) {
          return listMarkerRx().match(lines.at(k)).hasMatch() || indentedRx.match(lines.at(k)).hasMatch();
        }
      }
      return false;
    };
    if(blankAbove && indentedRx.match(line).hasMatch() && !line.trimmed().isEmpty() && !underItem()) {
      int j = i;
      int last = i;
      while(j < lines.size() && (indentedRx.match(lines.at(j)).hasMatch() || lines.at(j).trimmed().isEmpty())) {
        if(!lines.at(j).trimmed().isEmpty()) {
          last = j;
        }
        ++j;
      }
      QStringList body;
      for(int k = i; k <= last; ++k) {
        body << lines.at(k).mid(lines.at(k).startsWith(QLatin1Char('\t')) ? 1 : 4);
      }
      out.append(QVariantMap{{"kind", "code"},
                             {"start", starts.at(i)},
                             {"end", lineEnd(last)},
                             {"language", QString()},
                             {"closed", true},
                             {"fenced", false},
                             {"code", body.join(QLatin1Char('\n'))}});
      i = last + 1;
      continue;
    }
    // $$ on its own line opens display maths, to the next $$.
    if(line.trimmed() == QStringLiteral("$$")) {
      int j = i + 1;
      QStringList body;
      while(j < lines.size() && lines.at(j).trimmed() != QStringLiteral("$$")) {
        body << lines.at(j);
        ++j;
      }
      const int last = std::min(j, static_cast<int>(lines.size()) - 1);
      const MathRender math = renderMath(body.join(QLatin1Char('\n')), true);
      if(math.ok) {
        out.append(QVariantMap{{"kind", "math"},
                               {"display", true},
                               {"start", starts.at(i)},
                               {"end", lineEnd(last)},
                               {"at", starts.at(i)},
                               {"html", math.html}});
      }
      i = last + 1;
      continue;
    }
    // A table: a header row, the |---| line, then rows.
    if(tableRowRx().match(line).hasMatch() && i + 1 < lines.size() && separatorRx.match(lines.at(i + 1)).hasMatch()) {
      int j = i;
      while(j + 1 < lines.size() && tableRowRx().match(lines.at(j + 1)).hasMatch()) {
        ++j;
      }
      QVariantList rows;
      QVariantList align;
      for(const QString& cell : cellsOf(lines.at(i + 1))) {
        const bool l = cell.startsWith(QLatin1Char(':'));
        const bool r = cell.endsWith(QLatin1Char(':'));
        align << QString(l && r ? "c" : r ? "r" : l ? "l" : "");
      }
      for(int k = i; k <= j; ++k) {
        if(k == i + 1) {
          rows.append(QVariantMap{{"start", starts.at(k)}, {"separator", true}, {"cells", QStringList()}});
          continue;
        }
        // Each cell also typeset (its formulas set, its markup gone) and as
        // plain text to measure: a pasted spec table is mostly formulas.
        const QStringList cells = cellsOf(lines.at(k));
        QStringList html;
        QStringList plain;
        for(const QString& cell : cells) {
          html << cellHtml(cell, &plain);
        }
        rows.append(QVariantMap{
            {"start", starts.at(k)}, {"header", k == i}, {"separator", false}, {"cells", cells}, {"html", html}, {"plain", plain}});
      }
      out.append(QVariantMap{{"kind", "table"}, {"start", starts.at(i)}, {"end", lineEnd(j)}, {"rows", rows}, {"align", align}});
      i = j + 1;
      continue;
    }
    // "---" right under a plain line of text underlines it as a heading; under
    // a blank line, a quote, a list item or a heading it is a rule.
    const auto underText = [&]() {
      if(i == 0 || !line.trimmed().startsWith(QLatin1Char('-'))) {
        return false;
      }
      const QString& above = lines.at(i - 1);
      return !above.trimmed().isEmpty() && !quoteRx().match(above).hasMatch() && !listMarkerRx().match(above).hasMatch() &&
             !atxHeadingRx().match(above).hasMatch();
    };
    if(thematicBreakRx().match(line).hasMatch() && !underText()) {
      out.append(QVariantMap{{"kind", "rule"}, {"start", starts.at(i)}, {"end", lineEnd(i)}});
      ++i;
      continue;
    }
    // A picture on a line of its own: the figure in the room above the line,
    // the alt text under it as its caption (a-09).
    if(const auto img = imageLineRx().match(line); img.hasMatch()) {
      out.append(QVariantMap{{"kind", "image"},
                             {"start", starts.at(i)},
                             {"end", lineEnd(i)},
                             {"at", starts.at(i)},
                             {"src", img.captured(2)},
                             {"alt", img.captured(1)}});
      ++i;
      continue;
    }
    // `code` in a pill under it (a-06, b-02) and a link's underline under its
    // text (b-25): drawn, as a text format can neither pad a span nor move or
    // tint an underline.
    {
      static const QRegularExpression codeSpanRx(QStringLiteral("`[^`\\n]+`"));
      QList<QPair<qsizetype, qsizetype>> taken;
      const auto inTaken = [&taken](qsizetype pos) {
        return std::any_of(taken.cbegin(), taken.cend(), [pos](const auto& r) {
          return pos >= r.first && pos < r.second;
        });
      };
      const auto span = [&](const QString& kind, qsizetype from, qsizetype to) {
        out.append(QVariantMap{{"kind", kind},
                               {"start", starts.at(i)},
                               {"end", lineEnd(i)},
                               {"at", starts.at(i) + static_cast<int>(from)},
                               {"to", starts.at(i) + static_cast<int>(to)}});
      };
      for(auto it = codeSpanRx.globalMatch(line); it.hasNext();) {
        const auto m = it.next();
        taken.append({m.capturedStart(), m.capturedEnd()});
        span(QStringLiteral("inlineCode"), m.capturedStart(), m.capturedEnd());
      }
      for(auto it = inlineLinkRx().globalMatch(line); it.hasNext();) {
        const auto m = it.next();
        if(inTaken(m.capturedStart())) {
          continue;
        }
        taken.append({m.capturedStart(), m.capturedEnd()});
        span(QStringLiteral("link"), m.capturedStart(1), m.capturedEnd(1));
      }
      for(auto it = bareLinkRx().globalMatch(line); it.hasNext();) {
        const auto m = it.next();
        if(!inTaken(m.capturedStart())) {
          span(QStringLiteral("link"), m.capturedStart(), m.capturedEnd());
        }
      }
    }
    for(const MathSpan& span : mathSpans(line)) {
      const MathRender math = renderMath(span.tex, span.display);
      if(!math.ok) {
        continue;
      }
      // A line that is nothing but $$ … $$ is a centred formula.
      const bool whole = span.display && line.trimmed().size() == span.length;
      out.append(QVariantMap{{"kind", "math"},
                             {"display", whole},
                             {"start", starts.at(i)},
                             {"end", lineEnd(i)},
                             {"at", starts.at(i) + span.start},
                             {"html", math.html}});
    }
    if(const auto q = quoteRx().match(line); !q.hasMatch() || q.capturedLength() == 0) {
      callout.clear();
    }
    for(const TicketSpan& span : footnoteSpans(line)) {
      out.append(QVariantMap{{"kind", "footnote"},
                             {"start", starts.at(i)},
                             {"end", lineEnd(i)},
                             {"at", starts.at(i) + span.start},
                             {"length", span.length},
                             {"label", span.title}});
    }
    for(const TicketSpan& span : ticketSpans(line, ticketTitles)) {
      out.append(QVariantMap{{"kind", "ticket"},
                             {"start", starts.at(i)},
                             {"end", lineEnd(i)},
                             {"at", starts.at(i) + span.start},
                             {"length", span.length},
                             {"id", span.id},
                             {"label", span.title}});
    }
    if(const auto q = quoteRx().match(line); q.hasMatch() && q.capturedLength() > 0) {
      // A callout runs from its "[!kind]" line to the end of the quote.
      const auto head = calloutRx().match(line);
      if(head.hasMatch()) {
        callout = head.captured(2).toLower();
      }
      out.append(QVariantMap{{"kind", "quote"},
                             {"start", starts.at(i)},
                             {"end", lineEnd(i)},
                             {"depth", static_cast<int>(q.captured(0).count(QLatin1Char('>')))},
                             {"callout", callout},
                             {"head", head.hasMatch()}});
    } else if(const auto m = listMarkerRx().match(line); m.hasMatch() && !m.captured(2).at(0).isDigit()) {
      if(!m.captured(4).isEmpty()) {
        out.append(QVariantMap{{"kind", "task"},
                               {"start", starts.at(i)},
                               {"end", lineEnd(i)},
                               {"text", starts.at(i) + static_cast<int>(m.capturedEnd())},
                               {"at", starts.at(i) + static_cast<int>(m.capturedStart(2))},
                               {"box", starts.at(i) + static_cast<int>(m.capturedStart(4))},
                               {"checked", m.captured(5).toLower() == QStringLiteral("x")}});
      } else {
        out.append(QVariantMap{{"kind", "bullet"},
                               {"start", starts.at(i)},
                               {"end", lineEnd(i)},
                               {"text", starts.at(i) + static_cast<int>(m.capturedEnd())},
                               {"at", starts.at(i) + static_cast<int>(m.capturedStart(2))},
                               {"depth", static_cast<int>(m.captured(1).size()) / 2}});
      }
    }
    ++i;
  }
  return out;
}

namespace {

void appendBlockRangeDecorations(QVariantList* out,
                                 QTextBlock first,
                                 const std::function<bool(const QTextBlock&)>& pastEnd,
                                 const QVariantMap& ticketTitles,
                                 QSet<int>* emittedTables,
                                 QMap<int, int>& fenceEnds) {
  if(!first.isValid()) {
    return;
  }
  QString callout;
  if(const auto* pm = blockMetaOf(first.previous())) {
    callout = pm->calloutKind;
  } else if(first.previous().isValid() && quoteRx().match(first.previous().text()).hasMatch()) {
    for(QTextBlock q = first.previous(); q.isValid() && quoteRx().match(q.text()).hasMatch(); q = q.previous()) {
      if(const auto head = calloutRx().match(q.text()); head.hasMatch()) {
        callout = head.captured(2).toLower();
        break;
      }
    }
  }

  static const QRegularExpression indentedRx(QStringLiteral("^(?: {4}|\\t)"));
  static const QRegularExpression codeSpanRx(QStringLiteral("`[^`\\n]+`"));
  const QRegularExpression& separatorRx = tableSeparatorRx();

  QTextBlock b = first;
  while(b.isValid()) {
    if(b != first && pastEnd && pastEnd(b)) {
      break;
    }
    const QString line = b.text();
    const int lineStart = b.position();
    const int lineEndPos = lineStart + static_cast<int>(line.size());

    // Fenced code: one box from the opening fence to the closing one.
    if(mayBeFenceLine(line)) {
      if(const auto f = fenceRx().match(line); f.hasMatch()) {
        const QString language = f.captured(2);
        const bool delimited = !separatorForLanguage(language, QStringLiteral("a,b")).isNull();
        QTextBlock last = b;
        QStringList body;
        bool closed = false;
        if(const auto saved = fenceEnds.constFind(lineStart); saved != fenceEnds.cend()) {
          closed = *saved >= 0;
          last = closed ? b.document()->findBlock(*saved) : b.document()->lastBlock();
        } else {
          // A log can span thousands of lines. Only delimited tables need
          // their contents to draw a viewport, ordinary code needs the box.
          for(QTextBlock cur = b.next(); cur.isValid(); cur = cur.next()) {
            last = cur;
            const QString cl = cur.text();
            if(mayBeFenceLine(cl)) {
              if(const auto cf = fenceRx().match(cl); cf.hasMatch() && cf.captured(2).isEmpty()) {
                closed = true;
                break;
              }
            }
            if(delimited) {
              body << cl;
            }
          }
          if(!delimited) {
            fenceEnds.insert(lineStart, closed ? last.position() : -1);
          }
        }
        const int lastEnd = last.position() + last.length() - 1;
        const QString joined = body.join(QLatin1Char('\n'));
        if(const QChar sep = separatorForLanguage(language, joined); closed && !sep.isNull() && !body.isEmpty()) {
          QVariantList rows;
          bool quoted = false;
          QString record;
          int recordPos = -1;
          QTextBlock rb = b.next();
          for(int k = 0; k < body.size() && rb.isValid(); ++k, rb = rb.next()) {
            const QString& l = body.at(k);
            if(!quoted) {
              if(recordPos >= 0) {
                const QStringList cells = parseDelimited(record, sep).value(0);
                rows.append(QVariantMap{{"start", recordPos}, {"cells", cells}, {"header", rows.isEmpty()}, {"separator", false}});
              }
              record = l;
              recordPos = rb.position();
            } else {
              record += QLatin1Char('\n') + l;
            }
            quoted = (quoted ? 1 : 0) + static_cast<int>(l.count(QLatin1Char('"'))) % 2 == 1;
          }
          if(recordPos >= 0) {
            rows.append(QVariantMap{
                {"start", recordPos}, {"cells", parseDelimited(record, sep).value(0)}, {"header", rows.isEmpty()}, {"separator", false}});
          }
          out->append(QVariantMap{{"kind", "table"}, {"start", lineStart}, {"end", lastEnd}, {"rows", rows}, {"align", QVariantList()}});
          b = last.next();
          continue;
        }
        QVariantMap code{{"kind", "code"},
                         {"start", lineStart},
                         {"end", lastEnd},
                         {"bodyAt", b.next().isValid() ? b.next().position() : lineEndPos},
                         {"language", language},
                         {"closed", closed},
                         {"fenced", true}};
        if(delimited) {
          code.insert(QStringLiteral("code"), joined);
        }
        out->append(code);
        b = last.next();
        continue;
      }
    }

    // Indented code: four spaces (or a tab) after a blank line, not under a list item.
    const bool blankAbove = !b.previous().isValid() || b.previous().text().trimmed().isEmpty();
    const auto underItem = [&b]() {
      if(const auto* pm = blockMetaOf(b.previous())) {
        return pm->listContext;
      }
      for(QTextBlock prev = b.previous(); prev.isValid(); prev = prev.previous()) {
        const QString pt = prev.text();
        if(!pt.trimmed().isEmpty()) {
          return listMarkerRx().match(pt).hasMatch() || indentedRx.match(pt).hasMatch();
        }
      }
      return false;
    };
    if(blankAbove && indentedRx.match(line).hasMatch() && !line.trimmed().isEmpty() && !underItem()) {
      QTextBlock cur = b;
      QTextBlock last = b;
      while(cur.isValid()) {
        const QString cl = cur.text();
        const bool empty = cl.trimmed().isEmpty();
        if(!empty && !indentedRx.match(cl).hasMatch()) {
          break;
        }
        if(!empty) {
          last = cur;
        }
        cur = cur.next();
      }
      QStringList body;
      for(QTextBlock kb = b; kb.isValid(); kb = kb.next()) {
        const QString kl = kb.text();
        body << kl.mid(kl.startsWith(QLatin1Char('\t')) ? 1 : 4);
        if(kb == last) {
          break;
        }
      }
      const int lastEnd = last.position() + static_cast<int>(last.text().size());
      out->append(QVariantMap{{"kind", "code"},
                              {"start", lineStart},
                              {"end", lastEnd},
                              {"language", QString()},
                              {"closed", true},
                              {"fenced", false},
                              {"code", body.join(QLatin1Char('\n'))}});
      b = last.next();
      continue;
    }

    // $$ on its own line opens display maths, to the next $$.
    if(line.trimmed() == QStringLiteral("$$")) {
      QTextBlock cur = b.next();
      QTextBlock last = b;
      QStringList body;
      while(cur.isValid()) {
        last = cur;
        if(cur.text().trimmed() == QStringLiteral("$$")) {
          break;
        }
        body << cur.text();
        cur = cur.next();
      }
      const int lastEnd = last.position() + static_cast<int>(last.text().size());
      const MathRender math = renderMath(body.join(QLatin1Char('\n')), true);
      if(math.ok) {
        out->append(QVariantMap{
            {"kind", "math"}, {"display", true}, {"start", lineStart}, {"end", lastEnd}, {"at", lineStart}, {"html", math.html}});
      }
      b = last.next();
      continue;
    }

    // A table: a header row, the |---| line, then rows.
    if(line.contains(QLatin1Char('|')) && tableRowRx().match(line).hasMatch() && b.next().isValid() &&
       separatorRx.match(b.next().text()).hasMatch()) {
      QTextBlock last = b.next();
      while(last.next().isValid() && last.next().text().contains(QLatin1Char('|')) && tableRowRx().match(last.next().text()).hasMatch()) {
        last = last.next();
      }
      if(emittedTables == nullptr || !emittedTables->contains(lineStart)) {
        if(emittedTables != nullptr) {
          emittedTables->insert(lineStart);
        }
        QVariantList rows;
        QVariantList align;
        for(const QString& cell : drawnCells(b.next().text())) {
          const bool l = cell.startsWith(QLatin1Char(':'));
          const bool r = cell.endsWith(QLatin1Char(':'));
          align << QString(l && r ? "c" : r ? "r" : l ? "l" : "");
        }
        int rowIdx = 0;
        for(QTextBlock kb = b; kb.isValid(); kb = kb.next(), ++rowIdx) {
          if(rowIdx == 1) {
            rows.append(QVariantMap{{"start", kb.position()}, {"separator", true}, {"cells", QStringList()}});
          } else {
            const QStringList cells = drawnCells(kb.text());
            QStringList html;
            QStringList plain;
            for(const QString& cell : cells) {
              html << MdHighlighter::cellHtml(cell, &plain);
            }
            rows.append(QVariantMap{{"start", kb.position()},
                                    {"header", rowIdx == 0},
                                    {"separator", false},
                                    {"cells", cells},
                                    {"html", html},
                                    {"plain", plain}});
          }
          if(kb == last) {
            break;
          }
        }
        const int lastEnd = last.position() + static_cast<int>(last.text().size());
        out->append(QVariantMap{{"kind", "table"}, {"start", lineStart}, {"end", lastEnd}, {"rows", rows}, {"align", align}});
      }
      b = last.next();
      continue;
    }

    const auto underText = [&b, &line]() {
      if(!b.previous().isValid() || !line.trimmed().startsWith(QLatin1Char('-'))) {
        return false;
      }
      const QString above = b.previous().text();
      return !above.trimmed().isEmpty() && !quoteRx().match(above).hasMatch() && !listMarkerRx().match(above).hasMatch() &&
             !atxHeadingRx().match(above).hasMatch();
    };
    if((line.contains(QLatin1Char('-')) || line.contains(QLatin1Char('*')) || line.contains(QLatin1Char('_'))) &&
       thematicBreakRx().match(line).hasMatch() && !underText()) {
      out->append(QVariantMap{{"kind", "rule"}, {"start", lineStart}, {"end", lineEndPos}});
      b = b.next();
      continue;
    }

    if(line.contains(QLatin1String("!["))) {
      if(const auto img = imageLineRx().match(line); img.hasMatch()) {
        out->append(QVariantMap{{"kind", "image"},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"at", lineStart},
                                {"src", img.captured(2)},
                                {"alt", img.captured(1)}});
        b = b.next();
        continue;
      }
    }

    if(line.contains(QLatin1Char('`')) || line.contains(QLatin1Char('[')) || line.contains(QLatin1String("http"))) {
      QList<QPair<qsizetype, qsizetype>> taken;
      const auto inTaken = [&taken](qsizetype pos) {
        return std::any_of(taken.cbegin(), taken.cend(), [pos](const auto& r) {
          return pos >= r.first && pos < r.second;
        });
      };
      const auto span = [&](const QString& kind, qsizetype from, qsizetype to) {
        out->append(QVariantMap{{"kind", kind},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"at", lineStart + static_cast<int>(from)},
                                {"to", lineStart + static_cast<int>(to)}});
      };
      if(line.contains(QLatin1Char('`'))) {
        for(auto it = codeSpanRx.globalMatch(line); it.hasNext();) {
          const auto m = it.next();
          taken.append({m.capturedStart(), m.capturedEnd()});
          span(QStringLiteral("inlineCode"), m.capturedStart(), m.capturedEnd());
        }
      }
      if(line.contains(QLatin1Char('['))) {
        for(auto it = inlineLinkRx().globalMatch(line); it.hasNext();) {
          const auto m = it.next();
          if(inTaken(m.capturedStart())) {
            continue;
          }
          taken.append({m.capturedStart(), m.capturedEnd()});
          span(QStringLiteral("link"), m.capturedStart(1), m.capturedEnd(1));
        }
      }
      if(line.contains(QLatin1String("://"))) {
        for(auto it = bareLinkRx().globalMatch(line); it.hasNext();) {
          const auto m = it.next();
          if(!inTaken(m.capturedStart())) {
            span(QStringLiteral("link"), m.capturedStart(), m.capturedEnd());
          }
        }
      }
    }

    if(line.contains(QLatin1Char('$'))) {
      for(const MdHighlighter::MathSpan& span : MdHighlighter::mathSpans(line)) {
        const MathRender math = renderMath(span.tex, span.display);
        if(!math.ok) {
          continue;
        }
        const bool whole = span.display && line.trimmed().size() == span.length;
        out->append(QVariantMap{{"kind", "math"},
                                {"display", whole},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"at", lineStart + span.start},
                                {"html", math.html}});
      }
    }

    const bool hasQuoteChar = line.contains(QLatin1Char('>'));
    const auto qMatch = hasQuoteChar ? quoteRx().match(line) : QRegularExpressionMatch();
    if(!qMatch.hasMatch() || qMatch.capturedLength() == 0) {
      callout.clear();
    }

    if(line.contains(QLatin1String("[^"))) {
      for(const MdHighlighter::TicketSpan& span : MdHighlighter::footnoteSpans(line)) {
        out->append(QVariantMap{{"kind", "footnote"},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"at", lineStart + span.start},
                                {"length", span.length},
                                {"label", span.title}});
      }
    }

    if(!ticketTitles.isEmpty() && line.contains(QLatin1Char('#'))) {
      for(const MdHighlighter::TicketSpan& span : MdHighlighter::ticketSpans(line, ticketTitles)) {
        out->append(QVariantMap{{"kind", "ticket"},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"at", lineStart + span.start},
                                {"length", span.length},
                                {"id", span.id},
                                {"label", span.title}});
      }
    }

    if(qMatch.hasMatch() && qMatch.capturedLength() > 0) {
      const auto head = line.contains(QLatin1String("[!")) ? calloutRx().match(line) : QRegularExpressionMatch();
      if(head.hasMatch()) {
        callout = head.captured(2).toLower();
      }
      out->append(QVariantMap{{"kind", "quote"},
                              {"start", lineStart},
                              {"end", lineEndPos},
                              {"depth", static_cast<int>(qMatch.captured(0).count(QLatin1Char('>')))},
                              {"callout", callout},
                              {"head", head.hasMatch()}});
    } else if(const auto m = listMarkerRx().match(line); m.hasMatch() && !m.captured(2).at(0).isDigit()) {
      if(!m.captured(4).isEmpty()) {
        out->append(QVariantMap{{"kind", "task"},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"text", lineStart + static_cast<int>(m.capturedEnd())},
                                {"at", lineStart + static_cast<int>(m.capturedStart(2))},
                                {"box", lineStart + static_cast<int>(m.capturedStart(4))},
                                {"checked", m.captured(5).toLower() == QStringLiteral("x")}});
      } else {
        out->append(QVariantMap{{"kind", "bullet"},
                                {"start", lineStart},
                                {"end", lineEndPos},
                                {"text", lineStart + static_cast<int>(m.capturedEnd())},
                                {"at", lineStart + static_cast<int>(m.capturedStart(2))},
                                {"depth", static_cast<int>(m.captured(1).size()) / 2}});
      }
    }

    b = b.next();
  }
}

QTextBlock stepBackToMultiLineOpen(QTextBlock first, const QMap<int, int>& fenceEnds) {
  if(!first.isValid()) {
    return first;
  }
  if(const auto opening = containingFence(fenceEnds, first.position()); opening != fenceEnds.cend()) {
    return first.document()->findBlock(opening.key());
  }
  while(first.previous().isValid() && first.previous().userState() == 5 /* InTable */) {
    first = first.previous();
  }
  const auto closesFence = [](const QTextBlock& b) {
    if(!b.isValid() || !mayBeFenceLine(b.text())) {
      return false;
    }
    const auto m = fenceRx().match(b.text());
    return m.hasMatch() && m.captured(2).isEmpty();
  };
  if(first.userState() == 1 /* InFence */ || (first.previous().isValid() && first.previous().userState() == 1 && closesFence(first))) {
    while(first.previous().isValid() && first.previous().userState() == 1) {
      first = first.previous();
    }
  }
  if(first.userState() == 3 /* InMathBlock */ ||
     (first.previous().isValid() && first.previous().userState() == 3 && first.text().trimmed() == QStringLiteral("$$"))) {
    while(first.previous().isValid() && first.previous().userState() == 3) {
      first = first.previous();
    }
  }
  while(first.previous().isValid() && first.previous().userState() == 4 /* InIndentedCode */) {
    first = first.previous();
  }
  return first;
}

}  // namespace

QVariantList MdHighlighter::viewportDecorations(qreal viewportY, qreal viewportHeight, const QVariantList& extraPositions) {
  if(!m_livePreview || document() == nullptr) {
    return {};
  }
  ensureDocumentConnected();
  QTextDocument* doc = document();
  const int totalBlocks = doc->blockCount();
  if(totalBlocks <= 0) {
    return {};
  }

  QAbstractTextDocumentLayout* layout = doc->documentLayout();
  if(layout != nullptr && !m_layoutSizeWatch) {
    m_lastDocSize = layout->documentSize();
    m_layoutSizeWatch = connect(layout, &QAbstractTextDocumentLayout::documentSizeChanged, this, &MdHighlighter::layoutSizeChanged);
  }

  QVariantList out;
  QSet<int> emittedTables;

  // The number of visible blocks depends on font size, wrapping and window
  // height. A dense 200-line checklist still has hundreds of decorations.
  const qreal height = layout != nullptr ? layout->documentSize().height() : 0;
  if(viewportHeight <= 0.0 || (height > 0.0 && height <= viewportHeight)) {
    appendBlockRangeDecorations(&out, doc->begin(), nullptr, m_ticketTitles, &emittedTables, m_fenceEnds);
    return out;
  }

  const bool hasLayout = layout != nullptr && height > 0.0;
  if(!hasLayout) {
    const QTextBlock anchor = m_revealStart >= 0 ? doc->findBlock(m_revealStart) : doc->begin();
    const int startNum = std::max(0, (anchor.isValid() ? anchor.blockNumber() : 0) - 60);
    const int stopNum = startNum + 120;
    const QTextBlock first = stepBackToMultiLineOpen(doc->findBlockByNumber(startNum), m_fenceEnds);
    appendBlockRangeDecorations(
        &out,
        first,
        [stopNum](const QTextBlock& b) {
          return b.blockNumber() > stopNum;
        },
        m_ticketTitles,
        &emittedTables,
        m_fenceEnds);
  } else {
    const qreal top = std::max<qreal>(0.0, viewportY);
    const qreal bottom = std::max(top + 1.0, viewportY + viewportHeight);
    const int hitPos = layout->hitTest(QPointF(0.0, top), Qt::FuzzyHit);
    QTextBlock first = hitPos >= 0 ? doc->findBlock(hitPos) : doc->begin();
    if(!first.isValid()) {
      first = doc->begin();
    }
    while(first.previous().isValid() && layout->blockBoundingRect(first.previous()).bottom() >= top) {
      first = first.previous();
    }
    first = stepBackToMultiLineOpen(first, m_fenceEnds);
    const int firstNum = first.blockNumber();
    appendBlockRangeDecorations(
        &out,
        first,
        [layout, bottom, firstNum](const QTextBlock& b) {
          return b.blockNumber() > firstNum && layout->blockBoundingRect(b).top() > bottom;
        },
        m_ticketTitles,
        &emittedTables,
        m_fenceEnds);
  }

  if(!extraPositions.isEmpty()) {
    constexpr int kMaxExtraTables = 48;
    for(const QVariant& v : extraPositions) {
      if(emittedTables.size() >= kMaxExtraTables) {
        break;
      }
      const int pos = v.toInt();
      if(pos < 0) {
        continue;
      }
      QTextBlock mb = doc->findBlock(pos);
      if(!mb.isValid() || mb.userState() != InTable) {
        continue;
      }
      while(mb.previous().isValid() && mb.previous().userState() == InTable) {
        mb = mb.previous();
      }
      if(emittedTables.contains(mb.position())) {
        continue;
      }
      const int headerNum = mb.blockNumber();
      appendBlockRangeDecorations(
          &out,
          mb,
          [headerNum](const QTextBlock& b) {
            return b.blockNumber() > headerNum;
          },
          m_ticketTitles,
          &emittedTables,
          m_fenceEnds);
    }
  }
  return out;
}

QString MdHighlighter::fencedCode(int start) const {
  QTextDocument* doc = document();
  const auto closing = m_fenceEnds.constFind(start);
  if(doc == nullptr || doc != m_watchedDoc || closing == m_fenceEnds.cend()) {
    return {};
  }
  const QTextBlock first = doc->findBlock(start).next();
  const int end = *closing < 0 ? doc->characterCount() - 1 : *closing - 1;
  if(!first.isValid() || end <= first.position()) {
    return {};
  }
  QTextCursor cursor(doc);
  cursor.setPosition(first.position());
  cursor.setPosition(end, QTextCursor::KeepAnchor);
  return cursor.selectedText().replace(QChar::ParagraphSeparator, QLatin1Char('\n'));
}

QString MdHighlighter::cellHtml(const QString& cell, QStringList* plainOut) {
  // Keep the formulas touched on every keystroke warm. A row pasted from a
  // log can dwarf a whole spec table, especially after HTML escaping.
  struct Typeset {
    QString html;
    QString plain;
  };

  constexpr qsizetype budget = 1024 * 1024LL;
  constexpr qsizetype minCost = budget / 4096;                 // also bound the number of short cells
  constexpr qsizetype overhead = 128;                          // estimate for the node and three QStrings
  constexpr qsizetype maxUnits = (budget / 8 - overhead) / 2;  // UTF-16 units in one entry
  if(cell.size() > maxUnits) {
    return cellHtmlUncached(cell, plainOut);
  }

  static QMutex cacheLock;
  static QCache<QString, Typeset> cache(budget);
  {
    const QMutexLocker lock(&cacheLock);
    if(const auto* hit = cache.object(cell)) {
      if(plainOut != nullptr) {
        *plainOut << hit->plain;
      }
      return hit->html;
    }
  }
  // Own the key, even if the caller supplied a borrowed or over-reserved
  // string. Render outside the lock and charge the actual output buffers.
  const QString key(cell.constData(), cell.size());
  QStringList plainOne;
  const QString html = cellHtmlUncached(key, &plainOne);
  const QString plain = plainOne.value(0);
  const qsizetype htmlUnits = std::max(html.size(), html.capacity());
  const qsizetype plainUnits = std::max(plain.size(), plain.capacity());
  if(htmlUnits <= maxUnits - key.size() && plainUnits <= maxUnits - key.size() - htmlUnits) {
    const qsizetype cost = std::max(minCost, overhead + 2 * (key.size() + htmlUnits + plainUnits));
    const QMutexLocker lock(&cacheLock);
    cache.insert(key, new Typeset{html, plain}, cost);
  }
  if(plainOut != nullptr) {
    *plainOut << plain;
  }
  return html;
}

QString MdHighlighter::cellHtmlUncached(const QString& cell, QStringList* plainOut) {
  // As the overlay's plain(): emphasis markers dropped, a link its label.
  static const QRegularExpression marks(QStringLiteral("\\*\\*|__|~~|==|`"));
  static const QRegularExpression link(QStringLiteral("\\[([^\\]]*)\\]\\([^)]*\\)"));
  static const QRegularExpression wiki(QStringLiteral("\\[\\[([^\\]|]*\\|)?([^\\]]*)\\]\\]"));
  QString html;
  QString plain;
  const auto addText = [&](QString t) {
    t.remove(marks);
    t.replace(link, QStringLiteral("\\1"));
    t.replace(wiki, QStringLiteral("\\2"));
    html += t.toHtmlEscaped();
    plain += t;
  };
  qsizetype at = 0;
  for(const MathSpan& span : mathSpans(cell)) {
    addText(cell.mid(at, span.start - at));
    const MathRender math = renderMath(span.tex, false);
    html += math.html;
    plain += math.plain;
    at = span.start + span.length;
  }
  addText(cell.mid(at));
  if(plainOut != nullptr) {
    *plainOut << plain;
  }
  return html;
}

QList<MdHighlighter::MathSpan> MdHighlighter::mathSpans(const QString& line) {
  QList<MathSpan> out;
  // Code spans first: nothing in them is maths.
  static const QRegularExpression codeRx(QStringLiteral("`[^`\\n]+`"));
  QList<QPair<qsizetype, qsizetype>> code;
  for(auto it = codeRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    code.append({m.capturedStart(), m.capturedEnd()});
  }
  const auto inCode = [&code](qsizetype at) {
    for(const auto& [a, b] : code) {
      if(at >= a && at < b) {
        return true;
      }
    }
    return false;
  };
  static const QRegularExpression displayRx(QStringLiteral("(?<!\\\\)\\$\\$(.+?)(?<!\\\\)\\$\\$"));
  static const QRegularExpression inlineRx(
      QStringLiteral("(?<![\\\\$])\\$(?![\\s$])((?:\\\\[^$]|[^$\\\\\\n])+?)(?<![\\s\\\\])\\$(?![$\\d])"));
  QList<QPair<qsizetype, qsizetype>> taken;
  for(auto it = displayRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(inCode(m.capturedStart())) {
      continue;
    }
    out.append({static_cast<int>(m.capturedStart()), static_cast<int>(m.capturedLength()), m.captured(1), true});
    taken.append({m.capturedStart(), m.capturedEnd()});
  }
  for(auto it = inlineRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    bool clash = inCode(m.capturedStart());
    for(const auto& [a, b] : taken) {
      clash = clash || (m.capturedStart() < b && m.capturedEnd() > a);
    }
    if(!clash) {
      out.append({static_cast<int>(m.capturedStart()), static_cast<int>(m.capturedLength()), m.captured(1), false});
    }
  }
  std::sort(out.begin(), out.end(), [](const MathSpan& a, const MathSpan& b) {
    return a.start < b.start;
  });
  return out;
}

namespace {

// A footnote number's size against the text's (the overlay draws it so).
constexpr qreal kFootnoteScale = 0.7;

// `code` spans of a line, as [start, end) pairs: nothing in them is markup.
QList<QPair<qsizetype, qsizetype>> codeRanges(const QString& line) {
  static const QRegularExpression codeRx(QStringLiteral("`[^`\\n]+`"));
  QList<QPair<qsizetype, qsizetype>> out;
  for(auto it = codeRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    out.append({m.capturedStart(), m.capturedEnd()});
  }
  return out;
}

bool within(const QList<QPair<qsizetype, qsizetype>>& ranges, qsizetype at) {
  return std::any_of(ranges.cbegin(), ranges.cend(), [at](const auto& r) {
    return at >= r.first && at < r.second;
  });
}

}  // namespace

QList<MdHighlighter::TicketSpan> MdHighlighter::footnoteSpans(const QString& line) {
  QList<TicketSpan> out;
  // A reference, not the definition at the start of its own line.
  static const QRegularExpression rx(QStringLiteral("\\[\\^([^\\]\\s]+)\\](?!:)"));
  const auto code = codeRanges(line);
  for(auto it = rx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(within(code, m.capturedStart())) {
      continue;
    }
    out.append({static_cast<int>(m.capturedStart()), static_cast<int>(m.capturedLength()), m.captured(1), m.captured(1)});
  }
  return out;
}

QList<MdHighlighter::TicketSpan> MdHighlighter::ticketSpans(const QString& line, const QVariantMap& ticketTitles) {
  QList<TicketSpan> out;
  if(ticketTitles.isEmpty()) {
    return out;
  }
  // As MdHtml reads them: "#APP-1" by key, "#jira-APP-1" (the shape of a tag)
  // only when a task has that id.
  static const QRegularExpression rx(QStringLiteral("(?<![\\p{L}\\p{N}_])#([\\p{L}][\\p{L}\\p{N}_/-]*)"));
  const auto code = codeRanges(line);
  for(auto it = rx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    const QString id = m.captured(1);
    const auto known = ticketTitles.constFind(id);
    if(known == ticketTitles.constEnd() || within(code, m.capturedStart())) {
      continue;
    }
    const QString title = known->toString().simplified();
    if(title.isEmpty()) {
      continue;
    }
    out.append({static_cast<int>(m.capturedStart()), static_cast<int>(m.capturedLength()), id, title});
  }
  return out;
}

QString MdHighlighter::linkAt(const QString& text, int pos, const QVariantMap& ticketTitles) {
  if(pos < 0 || pos > text.size()) {
    return {};
  }
  const qsizetype lineStart = pos > 0 ? text.lastIndexOf(QLatin1Char('\n'), pos - 1) + 1 : 0;
  qsizetype lineEnd = text.indexOf(QLatin1Char('\n'), pos);
  if(lineEnd < 0) {
    lineEnd = text.size();
  }
  const QString line = text.mid(lineStart, lineEnd - lineStart);
  const qsizetype at = pos - lineStart;
  const auto code = codeRanges(line);
  if(within(code, at)) {
    return {};
  }
  const auto hit = [at, &line](const QRegularExpressionMatch& m) {
    return at >= m.capturedStart() && (at < m.capturedEnd() || (at == m.capturedEnd() && (at == line.size() || line.at(at).isSpace())));
  };
  const auto encoded = [](const QString& s) {
    return QString::fromUtf8(QUrl::toPercentEncoding(s));
  };
  static const QRegularExpression wikiRx(QStringLiteral("\\[\\[([^\\]|\\n]+)(?:\\|[^\\]\\n]*)?\\]\\]"));
  for(auto it = wikiRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      const QString target = m.captured(1).trimmed();
      return (ticketTitles.contains(target) ? QStringLiteral("heap://task/") : QStringLiteral("heap://note/")) + encoded(target);
    }
  }
  for(auto it = inlineLinkRx().globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      QString url = m.capturedStart(3) >= 0 ? m.captured(3) : m.captured(4);
      if(url.contains(QLatin1Char('\\'))) {
        static const QRegularExpression escaped(QStringLiteral(R"(\\([!-/:-@\[-\x60{-~]))"));
        url.replace(escaped, QStringLiteral("\\1"));
      }
      return url;
    }
  }
  for(auto it = bareLinkRx().globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      return m.captured();
    }
  }
  static const QRegularExpression footnoteRx(QStringLiteral("\\[\\^([^\\]\\s]+)\\]"));
  for(auto it = footnoteRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      return QStringLiteral("heap://fn/") + encoded(m.captured(1));
    }
  }
  static const QRegularExpression keyRx(QStringLiteral("(?<![A-Za-z0-9_])#([A-Z][A-Z0-9]*-\\d+)"));
  for(auto it = keyRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      return QStringLiteral("heap://task/") + encoded(m.captured(1));
    }
  }
  static const QRegularExpression tagRx(QStringLiteral("(?<![\\p{L}\\p{N}_])#([\\p{L}][\\p{L}\\p{N}_/-]*)"));
  for(auto it = tagRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      const QString id = m.captured(1);
      return (ticketTitles.contains(id) ? QStringLiteral("heap://task/") : QStringLiteral("heap://tag/")) + encoded(id);
    }
  }
  static const QRegularExpression mentionRx(QStringLiteral("(?<![\\p{L}\\p{N}_])@([\\p{L}\\p{N}_.-]+)"));
  for(auto it = mentionRx.globalMatch(line); it.hasNext();) {
    const auto m = it.next();
    if(hit(m)) {
      return QStringLiteral("heap://person/") + encoded(m.captured(1));
    }
  }
  return {};
}

QString MdHighlighter::linkAtPosition(int pos) const {
  QTextDocument* doc = document();
  if(doc == nullptr || pos < 0) {
    return {};
  }
  const QTextBlock b = doc->findBlock(pos);
  if(!b.isValid() || b.userState() == InFence || b.userState() == InIndentedCode || b.userState() == InFrontmatter) {
    return {};
  }
  return linkAt(b.text(), pos - b.position(), m_ticketTitles);
}

QVariantList MdHighlighter::documentImages() const {
  QVariantList out;
  QTextDocument* doc = document();
  if(doc == nullptr) {
    return out;
  }
  for(QTextBlock b = doc->begin(); b.isValid(); b = b.next()) {
    if(b.userState() == InFence || b.userState() == InIndentedCode || b.userState() == InFrontmatter) {
      continue;
    }
    const QString line = b.text();
    if(!line.contains(QLatin1String("!["))) {
      continue;
    }
    if(const auto img = imageLineRx().match(line); img.hasMatch()) {
      out.append(QVariantMap{{"src", img.captured(2)}, {"alt", img.captured(1)}});
    }
  }
  return out;
}

QVariantMap MdHighlighter::imageAtPosition(int pos) const {
  QTextDocument* doc = document();
  if(doc == nullptr || pos < 0) {
    return {};
  }
  const QTextBlock b = doc->findBlock(pos);
  if(!b.isValid() || b.userState() == InFence || b.userState() == InIndentedCode || b.userState() == InFrontmatter) {
    return {};
  }
  const QString line = b.text();
  if(!line.contains(QLatin1String("!["))) {
    return {};
  }
  if(const auto img = imageLineRx().match(line); img.hasMatch()) {
    return QVariantMap{{"src", img.captured(2)}, {"alt", img.captured(1)}};
  }
  return {};
}

int MdHighlighter::footnoteOffset(const QString& id) const {
  QTextDocument* doc = document();
  if(doc == nullptr || id.isEmpty()) {
    return -1;
  }
  const QString mark = QStringLiteral("[^") + id + QStringLiteral("]:");
  for(QTextBlock b = doc->begin(); b.isValid(); b = b.next()) {
    if(b.text().startsWith(mark)) {
      return b.position();
    }
  }
  return -1;
}

void MdHighlighter::ghostTo(const QString& line, int start, int length, qreal width) {
  if(length <= 0 || document() == nullptr) {
    return;
  }
  const QString source = line.mid(start, length);
  const auto font = bodyFont();
  const qreal own = source == QLatin1String("`") ? markerWidth(font, source) : QFontMetricsF(font).horizontalAdvance(source);
  QTextCharFormat f;
  f.setForeground(QColor(0, 0, 0, 0));
  f.setFontLetterSpacingType(QFont::AbsoluteSpacing);
  f.setFontLetterSpacing((width - own) / length);
  setFormat(start, length, f);
}

void MdHighlighter::hideDrawn(const QString& text) {
  if(document() == nullptr) {
    return;
  }
  const uint32_t mask = scanLineChars(text);
  if((mask & (kChDollar | kChLBracket | kChHash | kChColon | kChBacktick)) == 0) {
    return;
  }
  if((mask & kChDollar) != 0) {
    for(const MathSpan& span : mathSpans(text)) {
      const MathRender math = renderMath(span.tex, span.display);
      if(!math.ok) {
        continue;  // shown as its source, which is what is drawn instead
      }
      QTextDocument measure;
      measure.setDocumentMargin(0);
      measure.setDefaultFont(document()->defaultFont());
      measure.setHtml(math.html);
      ghostTo(text, span.start, span.length, measure.idealWidth());
    }
  }
  // A footnote's number is drawn small and raised over its "[^1]".
  if((mask & kChLBracket) != 0 && text.contains(QLatin1String("[^"))) {
    const auto spans = footnoteSpans(text);
    if(!spans.isEmpty()) {
      QFont small = document()->defaultFont();
      if(small.pixelSize() > 0) {
        small.setPixelSize(std::max(1, static_cast<int>(std::round(small.pixelSize() * kFootnoteScale))));
      } else {
        small.setPointSizeF(small.pointSizeF() * kFootnoteScale);
      }
      const QFontMetricsF smallMetrics(small);
      for(const TicketSpan& span : spans) {
        ghostTo(text, span.start, span.length, smallMetrics.horizontalAdvance(span.title) + 2);
      }
    }
  }
  // A known task is drawn over its id: what ticketTitles names it (the key,
  // in the rich editor) and the ring and padding around it (a-05).
  if(!m_ticketTitles.isEmpty() && (mask & kChHash) != 0) {
    const auto spans = ticketSpans(text, m_ticketTitles);
    if(!spans.isEmpty()) {
      QFont label = bodyFont();
      const qreal labelScale = metric("ticketScale") > 0 ? metric("ticketScale") : 1.0;
      label.setPixelSize(std::max(1, static_cast<int>(std::round(bodyPx() * labelScale))));
      const QFontMetricsF metrics(label);
      const qreal chrome = metric("ticketChrome");
      for(const TicketSpan& span : spans) {
        ghostTo(text, span.start, span.length, metrics.horizontalAdvance(span.title) + chrome);
      }
    }
  }
  const bool wantLinkTail = (mask & (kChLBracket | kChLParen)) == (kChLBracket | kChLParen);
  const bool wantScheme = (mask & kChColon) != 0 && m_palette.value(QStringLiteral("quiet")).toBool();
  const auto code = (wantLinkTail || wantScheme) && (mask & kChBacktick) != 0 ? codeRanges(text) : QList<QPair<qsizetype, qsizetype>>{};
  // A link's "](address)" takes no room (b-25): collapsed to 1px glyphs, a
  // long address still left a word's gap between the link and the text.
  if(wantLinkTail) {
    static const QRegularExpression linkTailRx(QStringLiteral("(?<!!)\\[[^\\]\\n]+(\\]\\([^)\\n]*\\))"));
    for(auto it = linkTailRx.globalMatch(text); it.hasNext();) {
      const auto m = it.next();
      if(within(code, m.capturedStart())) {
        continue;
      }
      ghostTo(text, static_cast<int>(m.capturedStart(1)), static_cast<int>(m.capturedLength(1)), 0);
    }
  }
  // A tracker's text (quiet): a bare address reads without its "https://"
  // (dogfood 2026-10-30 #10); the whole of it shows on hover.
  if(wantScheme) {
    static const QRegularExpression schemeRx(QStringLiteral("(?<![\\w/(<\\[])https?://(?=[^\\s)\\]>])"),
                                             QRegularExpression::CaseInsensitiveOption);
    for(auto it = schemeRx.globalMatch(text); it.hasNext();) {
      const auto m = it.next();
      if(!within(code, m.capturedStart())) {
        ghostTo(text, static_cast<int>(m.capturedStart()), static_cast<int>(m.capturedLength()), 0);
      }
    }
  }
  // `code`: its backticks become the pill's padding (a-06).
  if((mask & kChBacktick) != 0) {
    if(const qreal pad = metric("codePad"); pad > 0) {
      static const QRegularExpression codeRx(QStringLiteral("`[^`\\n]+`"));
      for(auto it = codeRx.globalMatch(text); it.hasNext();) {
        const auto m = it.next();
        ghostTo(text, static_cast<int>(m.capturedStart()), 1, pad);
        ghostTo(text, static_cast<int>(m.capturedEnd()) - 1, 1, pad);
      }
    }
  }
}

void MdHighlighter::ghostTableRow(int length, bool separator) {
  // A row's line is made taller (a big, narrow invisible face) so the cells
  // drawn over it have room; the |---| line under the header all but goes.
  const QFont base = document() != nullptr ? document()->defaultFont() : QFont();
  const int px = base.pixelSize() > 0 ? base.pixelSize() : QFontInfo(base).pixelSize();
  QTextCharFormat f = m_ghost;
  f.setProperty(QTextFormat::FontPixelSize, separator ? 2 : static_cast<int>(std::round(px * 1.55)));
  f.setFontStretch(1);
  setFormat(0, length, f);
}

void MdHighlighter::hideMarkup(const QString& text) {
  for(const auto& [start, length] : hiddenMarkup(text)) {
    // Kept in the text, drawn as nothing: a hairline glyph in no colour.
    setFormat(start, length, m_hidden);
  }
}

void MdHighlighter::rebuildFormats() {
  m_markerWidths.clear();
  const QColor text = colorAt(m_palette, "text", QColor(0xE6, 0xE6, 0xE6));
  const QColor dim = colorAt(m_palette, "dim", QColor(0x8A, 0x8E, 0x98));
  const QColor accent = colorAt(m_palette, "accent", QColor(0x5A, 0xC8, 0xD8));
  const QColor codeColor = colorAt(m_palette, "code", text);
  const QColor codeBg = colorAt(m_palette, "codeBg", QColor());

  // Headings: the level shows in the weight here, and in the size applied per
  // line in highlightBlock. Sizing relative to the document's own font keeps
  // the editor's font setting as the baseline instead of hard-coding points.
  // 600 at every level (a-07): the 700 asked for before is not a bundled
  // weight, so Qt faked it by smearing the 400.
  for(int level = 0; level < 6; ++level) {
    m_heading[level].setFontWeight(QFont::DemiBold);
    m_heading[level].setForeground(text);
    m_heading[level].setFontFamilies(level < 3 && !m_displayFamily.isEmpty() ? QStringList{m_displayFamily} : QStringList());
  }

  m_code = QTextCharFormat();
  m_code.setForeground(codeColor);
  m_code.setFontFixedPitch(true);
  if(!m_monoFamily.isEmpty()) {
    m_code.setFontFamilies(QStringList{m_monoFamily});
  }
  if(codeBg.isValid()) {
    m_code.setBackground(codeBg);
  }
  m_codeFence = m_code;
  m_codeFence.setForeground(dim);
  // `code` in a line and <kbd>: the theme's accent, when one is given.
  m_codeInline = m_code;
  m_codeInline.setForeground(colorAt(m_palette, "inlineCode", codeColor));
  if(m_livePreview) {
    // Drawn: a pill under the span (MdLiveDecorations), the sheet's 13 over
    // 15 so mono reads the size of the text around it (a-06).
    m_codeInline.clearBackground();
    m_codeInline.setProperty(QTextFormat::FontPixelSize, std::max(1, static_cast<int>(std::round(bodyPx() * kCodeScale))));
  }

  m_quote.setForeground(dim);
  m_quote.setFontItalic(true);
  m_marker.setForeground(accent);
  m_marker.setFontWeight(QFont::DemiBold);
  // Drawn, a link reads as text with a dim underline a little under it
  // (b-25); the source keeps the accent. A tracker's text read here draws
  // it in the link's own colour (dogfood 2026-10-30 #10).
  const bool quietText = m_palette.value(QStringLiteral("quiet")).toBool();
  m_link = QTextCharFormat();
  m_link.setForeground(m_livePreview ? (quietText ? colorAt(m_palette, "link", text) : text) : accent);
  m_link.setFontUnderline(!m_livePreview);
  m_markerLive = QTextCharFormat();
  m_markerLive.setForeground(accent);
  m_caption = QTextCharFormat();
  m_caption.setForeground(dim);
  m_caption.setProperty(QTextFormat::FontPixelSize, std::max(1, static_cast<int>(std::round(bodyPx() * kCaptionScale))));
  m_emphasis.setFontItalic(true);
  // 600, the heaviest bundled face, and a step brighter than the text
  // (dogfood 2026-10-20): 700 is not bundled, so Qt smeared the 400 into a
  // bold that all but merged with the text around it.
  m_strong.setFontWeight(QFont::DemiBold);
  m_strong.setForeground(colorAt(m_palette, "strong", text));
  m_strike.setFontStrikeOut(true);
  m_strike.setForeground(dim);
  m_taskDone.setFontStrikeOut(true);
  m_taskDone.setForeground(dim);
  m_mention.setForeground(colorAt(m_palette, "mention", accent));
  // A tracker's text read here («C · тише»): a name is the text's own
  // colour, underlined, and code keeps one weight; colour is for what asks
  // for an action.
  const bool quiet = m_palette.value(QStringLiteral("quiet")).toBool();
  m_mention.setFontUnderline(quiet);
  m_ticket.setForeground(colorAt(m_palette, "ticket", accent));
  m_ticket.setFontWeight(QFont::DemiBold);
  m_tag.setForeground(colorAt(m_palette, "tag", accent));
  m_wiki.setForeground(colorAt(m_palette, "wiki", accent));
  m_math.setForeground(colorAt(m_palette, "math", accent));
  m_math.setFontFixedPitch(true);
  m_highlight.setBackground(colorAt(m_palette, "highlightBg", QColor(0, 0, 0, 0)));
  m_frontmatter.setForeground(dim);
  m_frontmatter.setFontFixedPitch(true);
  m_rule.setForeground(dim);
  m_table.setForeground(dim);

  // Fenced code uses the same colours the docs viewer already speaks, so a
  // snippet looks the same wherever it is read.
  // On the code format, so a keyword keeps the code's face.
  m_codeKeyword = m_code;
  m_codeKeyword.setForeground(colorAt(m_palette, "keyword", accent));
  m_codeKeyword.setFontWeight(quiet ? QFont::Normal : QFont::DemiBold);
  m_codeString = m_code;
  m_codeString.setForeground(colorAt(m_palette, "string", QColor(0x9C, 0xC4, 0x8B)));
  m_codeComment = m_code;
  m_codeComment.setForeground(colorAt(m_palette, "comment", dim));
  m_logMuted = m_codeComment;
  m_codeComment.setFontItalic(true);
  m_codeNumber = m_code;
  m_codeNumber.setForeground(colorAt(m_palette, "number", QColor(0xD8, 0xC2, 0x77)));
  m_codeType = m_code;
  m_codeType.setForeground(colorAt(m_palette, "type", QColor(0x6C, 0xC4, 0xB8)));
  m_codeType.setFontWeight(quiet ? QFont::Normal : QFont::DemiBold);
  m_codeBuiltin = m_code;
  m_codeBuiltin.setForeground(colorAt(m_palette, "builtin", QColor(0xC0, 0x7A, 0xCF)));
  // Log fields are literal values. Skip optional font substitutions (notably
  // programming ligatures) for these spans. Qt retains shaping where the
  // writing system requires it. Other code and prose keep their font settings.
  m_logText = m_code;
  m_logPath = m_codeType;
  m_logString = m_codeString;
  for(auto* format : {&m_logText, &m_logPath, &m_logString, &m_logMuted}) {
    format->setFontStyleStrategy(QFont::PreferNoShaping);
  }
  m_logError = m_logText;
  m_logError.setForeground(colorAt(m_palette, "error", QColor(0xE5, 0x53, 0x4B)));
  m_logError.setFontWeight(QFont::DemiBold);
  m_logWarn = m_logText;
  m_logWarn.setForeground(colorAt(m_palette, "warn", QColor(0xD8, 0xA7, 0x3A)));
  m_logWarn.setFontWeight(QFont::DemiBold);

  // Collapsed: a one-pixel, 1%-wide glyph in no colour. A fresh format, not
  // a merge: a heading's size adjustment kept "## " a heading's width.
  m_hidden = QTextCharFormat();
  m_hidden.setForeground(QColor(0, 0, 0, 0));
  m_hidden.setProperty(QTextFormat::FontPixelSize, 1);
  m_hidden.setFontStretch(1);
  m_ghost = QTextCharFormat();
  m_ghost.setForeground(QColor(0, 0, 0, 0));
}

namespace {

// Which line-comment marker a fence's language actually uses. An unknown or
// absent language keeps the permissive union of all three, which is what every
// fence used to get.
const QRegularExpression& commentRxFor(const QString& language) {
  static const QRegularExpression anyRx(QStringLiteral("(//|#|--)[^\\n]*$"));
  static const QRegularExpression hashRx(QStringLiteral("#[^\\n]*$"));
  static const QRegularExpression slashRx(QStringLiteral("//[^\\n]*$"));
  static const QRegularExpression slashHashRx(QStringLiteral("(//|#)[^\\n]*$"));
  static const QRegularExpression dashRx(QStringLiteral("--[^\\n]*$"));
  static const QRegularExpression neverRx(QStringLiteral("(?!)"));

  static const QHash<QString, const QRegularExpression*> kByLanguage = {
      {QStringLiteral("python"), &hashRx},
      {QStringLiteral("py"), &hashRx},
      {QStringLiteral("ruby"), &hashRx},
      {QStringLiteral("rb"), &hashRx},
      {QStringLiteral("sh"), &hashRx},
      {QStringLiteral("bash"), &hashRx},
      {QStringLiteral("zsh"), &hashRx},
      {QStringLiteral("shell"), &hashRx},
      {QStringLiteral("yaml"), &hashRx},
      {QStringLiteral("yml"), &hashRx},
      {QStringLiteral("toml"), &hashRx},
      {QStringLiteral("ini"), &hashRx},
      {QStringLiteral("conf"), &hashRx},
      {QStringLiteral("cmake"), &hashRx},
      {QStringLiteral("make"), &hashRx},
      {QStringLiteral("makefile"), &hashRx},
      {QStringLiteral("dockerfile"), &hashRx},
      {QStringLiteral("perl"), &hashRx},
      {QStringLiteral("r"), &hashRx},
      {QStringLiteral("nix"), &hashRx},

      {QStringLiteral("c"), &slashRx},
      {QStringLiteral("cpp"), &slashRx},
      {QStringLiteral("c++"), &slashRx},
      {QStringLiteral("cxx"), &slashRx},
      {QStringLiteral("h"), &slashRx},
      {QStringLiteral("hpp"), &slashRx},
      {QStringLiteral("java"), &slashRx},
      {QStringLiteral("js"), &slashRx},
      {QStringLiteral("javascript"), &slashRx},
      {QStringLiteral("ts"), &slashRx},
      {QStringLiteral("typescript"), &slashRx},
      {QStringLiteral("jsx"), &slashRx},
      {QStringLiteral("tsx"), &slashRx},
      {QStringLiteral("go"), &slashRx},
      {QStringLiteral("rust"), &slashRx},
      {QStringLiteral("rs"), &slashRx},
      {QStringLiteral("kotlin"), &slashRx},
      {QStringLiteral("kt"), &slashRx},
      {QStringLiteral("swift"), &slashRx},
      {QStringLiteral("cs"), &slashRx},
      {QStringLiteral("csharp"), &slashRx},
      {QStringLiteral("scala"), &slashRx},
      {QStringLiteral("dart"), &slashRx},
      {QStringLiteral("qml"), &slashRx},
      {QStringLiteral("glsl"), &slashRx},
      {QStringLiteral("groovy"), &slashRx},

      {QStringLiteral("php"), &slashHashRx},

      {QStringLiteral("sql"), &dashRx},
      {QStringLiteral("lua"), &dashRx},
      {QStringLiteral("haskell"), &dashRx},
      {QStringLiteral("hs"), &dashRx},
      {QStringLiteral("ada"), &dashRx},

      // No line comment at all — greying out a `#` in JSON is pure noise.
      {QStringLiteral("json"), &neverRx},
      {QStringLiteral("csv"), &neverRx},
      {QStringLiteral("html"), &neverRx},
      {QStringLiteral("xml"), &neverRx},
      {QStringLiteral("css"), &neverRx},
      {QStringLiteral("text"), &neverRx},
      {QStringLiteral("plain"), &neverRx},
      {QStringLiteral("txt"), &neverRx},
      {QStringLiteral("diff"), &neverRx},
  };

  const auto it = kByLanguage.constFind(language.trimmed().toLower());
  return it == kByLanguage.constEnd() ? anyRx : **it;
}

}  // namespace

void MdHighlighter::highlightCodeLine(const QString& text, const QString& language, bool logFence) {
  if(text.isEmpty()) {
    return;
  }
  // A log (APP-315): its level, time, paths and quotes, as the drawn note
  // has them (LogSyntax).
  if(logFence) {
    // Log spans are sorted and disjoint. Paint each character only once.
    int next = 0;
    for(const LogSpan& s : logSpans(text)) {
      if(s.start > next) {
        setFormat(next, s.start - next, m_logText);
      }
      const QTextCharFormat* f = &m_logString;
      switch(s.kind) {
        case LogKind::Error:
          f = &m_logError;
          break;
        case LogKind::Warn:
          f = &m_logWarn;
          break;
        case LogKind::Quiet:
        case LogKind::Time:
          f = &m_logMuted;
          break;
        case LogKind::Path:
          f = &m_logPath;
          break;
        case LogKind::Quoted:
          break;
      }
      setFormat(s.start, s.length, *f);
      next = s.start + s.length;
    }
    if(next < text.size()) {
      setFormat(next, static_cast<int>(text.size()) - next, m_logText);
    }
    return;
  }
  setFormat(0, static_cast<int>(text.size()), m_code);

  // A language the docs viewer knows ("java", "sql", "yaml", …): its own
  // rules (CodeHighlighter), so a snippet in a note or a ticket's
  // description is coloured as in the docs viewer.
  if(CodeHighlighter::knowsLanguage(language)) {
    for(const CodeHighlighter::Span& span : CodeHighlighter::spans(text, language)) {
      const QTextCharFormat* f = &m_codeKeyword;
      switch(span.kind) {
        case CodeHighlighter::Kind::Comment:
          f = &m_codeComment;
          break;
        case CodeHighlighter::Kind::String:
          f = &m_codeString;
          break;
        case CodeHighlighter::Kind::Keyword:
          break;
        case CodeHighlighter::Kind::Number:
          f = &m_codeNumber;
          break;
        case CodeHighlighter::Kind::Type:
          f = &m_codeType;
          break;
        case CodeHighlighter::Kind::Builtin:
          f = &m_codeBuiltin;
          break;
      }
      setFormat(span.start, span.length, *f);
    }
    return;
  }

  // No language, or one the docs viewer does not know: deliberately coarse —
  // strings, comments and numbers, plus a handful of
  // words every language in a note is likely to use. A note is not an IDE,
  // and a per-keystroke highlighter cannot afford a real lexer per language.
  static const QRegularExpression stringRx(QStringLiteral("\"(?:[^\"\\\\\\n]|\\\\.)*\"|'(?:[^'\\\\\\n]|\\\\.)*'|`(?:[^`\\\\\\n]|\\\\.)*`"));
  static const QRegularExpression numberRx(QStringLiteral("\\b\\d+(?:\\.\\d+)?\\b"));
  // Comment syntax is the one thing the union gets visibly wrong: with a
  // single (//|#|--) rule, a `#include` line greys out in a ```cpp fence and
  // the `//` of a URL does the same in ```python. The fence's language narrows
  // it; an unknown or absent language keeps the permissive union.
  const QRegularExpression& commentRx = commentRxFor(language);
  static const QRegularExpression keywordRx(
      QStringLiteral("\\b(?:if|else|for|while|return|class|struct|def|function|fn|let|const|var|import|from|"
                     "include|namespace|public|private|protected|static|void|int|bool|true|false|null|nullptr|"
                     "None|True|False|async|await|try|catch|except|finally|throw|raise|new|delete|this|self)\\b"));

  auto apply = [&](const QRegularExpression& rx, const QTextCharFormat& format) {
    auto it = rx.globalMatch(text);
    while(it.hasNext()) {
      const auto match = it.next();
      setFormat(static_cast<int>(match.capturedStart()), static_cast<int>(match.capturedLength()), format);
    }
  };

  apply(keywordRx, m_codeKeyword);
  apply(numberRx, m_codeNumber);
  // Strings and comments come last so a keyword inside one is not recoloured,
  // and between the two, whichever starts first wins: the # in
  // `echo "#1"` is inside a string, not the start of a comment.
  qsizetype pos = 0;
  while(pos < text.size()) {
    const auto s = stringRx.match(text, pos);
    const auto c = commentRx.match(text, pos);
    const bool haveS = s.hasMatch() && s.capturedLength() > 0;
    const bool haveC = c.hasMatch() && c.capturedLength() > 0;
    if(!haveS && !haveC) {
      break;
    }
    if(haveC && (!haveS || c.capturedStart() < s.capturedStart())) {
      setFormat(static_cast<int>(c.capturedStart()), static_cast<int>(c.capturedLength()), m_codeComment);
      break;  // a line comment runs to the end
    }
    setFormat(static_cast<int>(s.capturedStart()), static_cast<int>(s.capturedLength()), m_codeString);
    pos = s.capturedEnd();
  }
}

void MdHighlighter::highlightInline(const QString& text) {
  const uint32_t mask = scanLineChars(text);
  if(mask == 0) {
    return;
  }

  struct Rule {
    const QRegularExpression* pattern;
    const QTextCharFormat* format;
    int group;
    uint32_t needAny;
    uint32_t needAll;
  };

  static const QRegularExpression codeRx(QStringLiteral("`[^`\\n]+`"));
  static const QRegularExpression strongRx(QStringLiteral("\\*\\*[^*\\n]+\\*\\*|__[^_\\n]+__"));
  static const QRegularExpression emphasisRx(QStringLiteral("(?<![*\\w])\\*(?!\\s)[^*\\n]+\\*(?!\\w)|(?<![_\\w])_(?!\\s)[^_\\n]+_(?!\\w)"));
  static const QRegularExpression strikeRx(QStringLiteral("~~[^~\\n]+~~"));
  static const QRegularExpression highlightRx(QStringLiteral("==[^=\\n]+=="));
  static const QRegularExpression linkRx(QStringLiteral("!?\\[[^\\]\\n]*\\]\\([^)\\n]*\\)"));
  static const QRegularExpression wikiRx(QStringLiteral("\\[\\[[^\\]\\n]+\\]\\]"));
  static const QRegularExpression urlRx(QStringLiteral("\\b(?:https?|tabless)://[^\\s)\\]]+"));
  // Names and tags in any script: "@Олег_Т" is as much a mention as "@oleg".
  static const QRegularExpression mentionRx(QStringLiteral("(?<![\\p{L}\\p{N}_])@[\\p{L}\\p{N}_.-]+"));
  static const QRegularExpression ticketRx(QStringLiteral("(?<![A-Za-z0-9_])#[A-Z][A-Z0-9]*-\\d+"));
  static const QRegularExpression tagRx(QStringLiteral("(?<![\\p{L}\\p{N}_])#[\\p{L}][\\p{L}\\p{N}_/-]*"));
  static const QRegularExpression footnoteRx(QStringLiteral("\\[\\^[^\\]\\s]+\\]"));
  static const QRegularExpression kbdRx(QStringLiteral("<kbd>([^<\\n]*)</kbd>"), QRegularExpression::CaseInsensitiveOption);

  const Rule rules[] = {
      {&strongRx, &m_strong, 0, kChStar | kChUnder, 0},
      {&emphasisRx, &m_emphasis, 0, kChStar | kChUnder, 0},
      {&strikeRx, &m_strike, 0, kChTilde, 0},
      {&highlightRx, &m_highlight, 0, kChEq, 0},
      {&wikiRx, &m_wiki, 0, kChLBracket, 0},
      {&linkRx, &m_link, 0, 0, kChLBracket | kChLParen},
      {&urlRx, &m_link, 0, kChColon, 0},
      {&ticketRx, &m_ticket, 0, kChHash, 0},
      {&tagRx, &m_tag, 0, kChHash, 0},
      {&mentionRx, &m_mention, 0, kChAt, 0},
      {&footnoteRx, &m_wiki, 0, kChLBracket, 0},
      {&kbdRx, &m_codeInline, 1, kChLt, 0},
  };

  for(const Rule& rule : rules) {
    if(rule.needAny != 0 && (mask & rule.needAny) == 0) {
      continue;
    }
    if(rule.needAll != 0 && (mask & rule.needAll) != rule.needAll) {
      continue;
    }
    auto it = rule.pattern->globalMatch(text);
    while(it.hasNext()) {
      const auto match = it.next();
      setFormat(static_cast<int>(match.capturedStart(rule.group)), static_cast<int>(match.capturedLength(rule.group)), *rule.format);
    }
  }

  if((mask & kChDollar) != 0) {
    for(const MathSpan& span : mathSpans(text)) {
      setFormat(span.start, span.length, m_math);
    }
  }

  // Inline code last: what is inside backticks is not markdown, so nothing
  // else should have coloured it. "#tag" in a snippet is a comment.
  if((mask & kChBacktick) != 0) {
    auto it = codeRx.globalMatch(text);
    while(it.hasNext()) {
      const auto match = it.next();
      setFormat(static_cast<int>(match.capturedStart()), static_cast<int>(match.capturedLength()), m_codeInline);
    }
  }
}

void MdHighlighter::scheduleBlockLook() {
  if(m_lookPending || m_applyingLook) {
    return;
  }
  m_lookPending = true;
  // After the pass that called this: a block format set from inside
  // highlightBlock would edit the document the highlighter is walking.
  QMetaObject::invokeMethod(this, &MdHighlighter::applyBlockLook, Qt::QueuedConnection);
}

void MdHighlighter::applyBlockLook() {
  m_lookPending = false;
  QTextDocument* doc = document();
  if(doc == nullptr || m_applyingLook) {
    return;
  }
  // Changing a block format is itself an edit and would drop Qt's redo
  // branch. Keep the pending dirty range until typing or replay resumes.
  if(doc->isRedoAvailable()) {
    return;
  }
  const heap::trace::Span layoutTime(heap::trace::Step::MarkdownLayout, doc->blockCount());

  struct Look {
    bool fixed = false;
    qreal height = 0;
    qreal indent = 0;
    qreal top = 0;
    qreal right = 0;
  };

  const bool on = m_livePreview && metric("leading") > 0;
  const qreal lineHeight = std::round(bodyPx() * metric("leading"));
  // What a line needs: the leading (a-02) for text, code and lists, a list
  // item's hanging indent (a-04), the picture's room (a-09). Csv grids and
  // headings keep the font's own height: a csv row is made tall by its
  // glyphs, and a fixed height would pile a heading's line over the next.
  // A table's rows are as tall as its grid's (below).
  // The text column and the code column (Notes, dogfood 2026-10-19): the
  // editor is as wide as the wider; prose stops short of it by proseRight,
  // code, tables and csv grids by wideRight. In every mode, not just rich.
  const qreal proseRight = std::max<qreal>(0, metric("proseRight"));
  const qreal wideRight = std::max<qreal>(0, metric("wideRight"));
  const QFont curBodyFont = bodyFont();
  const qreal bodySize = bodyPx();
  const auto rightOf = [&](const QTextBlock& b) {
    const int state = b.userState();
    const int prev = b.previous().isValid() ? b.previous().userState() : static_cast<int>(Normal);
    const bool wide = state == InFence || prev == InFence || state == InIndentedCode || state == InTable;
    return wide ? wideRight : proseRight;
  };
  const auto lookOfText = [&](const QTextBlock& b) {
    Look look;
    if(!on) {
      return look;
    }
    const int state = b.userState();
    const int prev = b.previous().isValid() ? b.previous().userState() : static_cast<int>(Normal);
    if(state == InFrontmatter || prev == InFrontmatter) {
      return look;
    }
    look.fixed = true;
    look.height = lineHeight;
    if(state == InFence || prev == InFence) {
      const auto* meta = blockMetaOf(state == InFence ? b : b.previous());
      if(meta != nullptr && meta->delimitedFence) {
        look.fixed = false;
      }
      return look;
    }
    if(state == InMathBlock || prev == InMathBlock || state == InIndentedCode) {
      return look;
    }
    const QString t = b.text();
    qsizetype k = 0;
    while(k < t.size() && t.at(k).isSpace()) {
      ++k;
    }
    if(k == t.size()) {
      return look;
    }
    const QChar c = t.at(k);
    if(c == QLatin1Char('#') && atxHeadingRx().match(t).hasMatch()) {
      look.fixed = false;
    } else if(state == InTable) {
      look.fixed = false;
    } else if(const auto img = c == QLatin1Char('!') ? imageLineRx().match(t) : QRegularExpressionMatch(); img.hasMatch()) {
      look.fixed = false;
      const qreal fit =
          m_metrics.value(QStringLiteral("figures")).toMap().value(img.captured(2)).toMap().value(QStringLiteral("h")).toReal();
      look.top = fit > 0 ? fit + metric("figureGap") : metric("figureSpace");
    } else if((c == QLatin1Char('=') || c == QLatin1Char('-')) && setextRx().match(t).hasMatch() && b.previous().isValid() &&
              !b.previous().text().trimmed().isEmpty()) {
      look.fixed = false;
    } else if((c == QLatin1Char('-') || c == QLatin1Char('*') || c == QLatin1Char('+') || c.isDigit()) &&
              !thematicBreakRx().match(t).hasMatch()) {
      if(const ListIndent li = listIndentFor(t, listMarkerRx().match(t), curBodyFont, bodySize); li.ok) {
        look.indent = li.indent;
      }
    }
    return look;
  };
  ensureDocumentConnected();

  const int totalBlocks = doc->blockCount();
  if(totalBlocks <= 0) {
    m_lookAllDirty = false;
    m_dirtyBlockMin = -1;
    m_dirtyBlockMax = -1;
    m_lookSliceCursor = -1;
    m_lookSliceLaidOut.clear();
    return;
  }

  const bool startFullPass = m_lookAllDirty || std::abs(doc->textWidth() - m_lookTextWidth) > 0.5;
  if(startFullPass) {
    m_lookAllDirty = false;
    m_dirtyBlockMin = -1;
    m_dirtyBlockMax = -1;
    m_lookTextWidth = doc->textWidth();
    m_lookSliceCursor = 0;
    m_lookSliceLaidOut.clear();
  }

  const bool hasDirtyEdit = !startFullPass && m_dirtyBlockMin >= 0;
  int dirtyFrom = -1;
  int dirtyTo = -1;
  if(hasDirtyEdit) {
    dirtyFrom = std::max(0, m_dirtyBlockMin - 1);
    dirtyTo = std::min(totalBlocks - 1, m_dirtyBlockMax + 1);
    while(dirtyFrom > 0 &&
          (doc->findBlockByNumber(dirtyFrom).userState() == InTable || doc->findBlockByNumber(dirtyFrom - 1).userState() == InTable)) {
      --dirtyFrom;
    }
    while(dirtyTo + 1 < totalBlocks &&
          (doc->findBlockByNumber(dirtyTo).userState() == InTable || doc->findBlockByNumber(dirtyTo + 1).userState() == InTable)) {
      ++dirtyTo;
    }
    m_dirtyBlockMin = -1;
    m_dirtyBlockMax = -1;
  }

  if(!hasDirtyEdit && m_lookSliceCursor < 0) {
    return;
  }

  QHash<int, qreal> rowHeights;
  bool tableGridSigChanged = false;
  const auto collectTableHeights = [&](int rangeFrom, int rangeTo, QList<qreal>* recordSigs) {
    if(!m_livePreview || rangeFrom < 0 || rangeFrom > rangeTo) {
      return;
    }
    for(QTextBlock b = doc->findBlockByNumber(rangeFrom); b.isValid() && b.blockNumber() <= rangeTo; b = b.next()) {
      if(b.userState() != InTable || (b.previous().isValid() && b.previous().userState() == InTable)) {
        continue;
      }
      const TableGrid grid = tableGridOf(b);
      if(grid.heights.isEmpty()) {
        continue;
      }
      QList<qreal> sig;
      sig << grid.room << grid.widths << grid.heights;
      if(recordSigs != nullptr) {
        *recordSigs << sig;
      }
      if(auto* meta = dynamic_cast<BlockMeta*>(b.userData())) {
        if(meta->lastTableLayoutSig != sig) {
          meta->lastTableLayoutSig = sig;
          tableGridSigChanged = true;
        }
      } else {
        tableGridSigChanged = true;
      }
      int line = 0;
      for(QTextBlock r = b; r.isValid() && r.userState() == InTable; r = r.next(), ++line) {
        rowHeights.insert(r.blockNumber(),
                          line == 1 ? kTableRuleHeight : grid.heights.value(line == 0 ? 0 : line - 1, grid.heights.last()));
        b = r;
      }
    }
  };

  const auto lookOf = [&](const QTextBlock& b) {
    Look look = lookOfText(b);
    if(const auto it = rowHeights.constFind(b.blockNumber()); it != rowHeights.constEnd()) {
      look = Look{};
      look.fixed = true;
      look.height = *it;
    }
    look.right = rightOf(b);
    return look;
  };
  const auto same = [](const QTextBlockFormat& f, const Look& w) {
    const auto eq = [](qreal a, qreal b) {
      return std::abs(a - b) < 0.01;
    };
    const bool fixed = f.lineHeightType() == QTextBlockFormat::FixedHeight;
    if(fixed != w.fixed || (!fixed && f.lineHeightType() != QTextBlockFormat::SingleHeight)) {
      return false;
    }
    return (!fixed || eq(f.lineHeight(), w.height)) && eq(f.leftMargin(), w.indent) && eq(f.textIndent(), -w.indent) &&
           eq(f.topMargin(), w.top) && eq(f.rightMargin(), w.right);
  };
  const auto sameLook = [](const Look& a, const Look& b) {
    const auto eq = [](qreal x, qreal y) {
      return std::abs(x - y) < 0.01;
    };
    return a.fixed == b.fixed && (!a.fixed || eq(a.height, b.height)) && eq(a.indent, b.indent) && eq(a.top, b.top) && eq(a.right, b.right);
  };

  m_applyingLook = true;
  const int undoDepth = doc->availableUndoSteps();
  bool changed = false;
  QTextCursor cursor(doc);
  int runStartPos = -1;
  int runEndPos = -1;
  Look runLook;
  QTextBlockFormat runSourceFormat;
  QTextBlockFormat runTargetFormat;
  const auto flushRun = [&]() {
    if(runStartPos < 0) {
      return;
    }
    cursor.setPosition(runStartPos);
    if(runEndPos > runStartPos) {
      cursor.setPosition(runEndPos, QTextCursor::KeepAnchor);
    }
    cursor.setBlockFormat(runTargetFormat);
    runStartPos = -1;
    runEndPos = -1;
  };
  const auto formatOneBlock = [&](const QTextBlock& b) {
    const QTextBlockFormat curFmt = b.blockFormat();
    const Look want = lookOf(b);
    if(same(curFmt, want)) {
      flushRun();
      return;
    }
    if(!changed) {
      // joinPreviousEditBlock cannot join an ordinary typed character,
      // which Qt stores as a single command outside an edit block.
      cursor.beginEditBlock();
      changed = true;
    }
    if(runStartPos >= 0 && sameLook(want, runLook) && curFmt == runSourceFormat) {
      runEndPos = b.position();
      return;
    }
    flushRun();
    runStartPos = b.position();
    runEndPos = b.position();
    runLook = want;
    runSourceFormat = curFmt;
    runTargetFormat = curFmt;
    runTargetFormat.setLineHeight(want.fixed ? want.height : 0,
                                  want.fixed ? QTextBlockFormat::FixedHeight : QTextBlockFormat::SingleHeight);
    runTargetFormat.setLeftMargin(want.indent);
    runTargetFormat.setTextIndent(-want.indent);
    runTargetFormat.setTopMargin(want.top);
    runTargetFormat.setRightMargin(want.right);
  };

  if(hasDirtyEdit) {
    collectTableHeights(dirtyFrom, dirtyTo, nullptr);
    for(QTextBlock b = doc->findBlockByNumber(dirtyFrom); b.isValid() && b.blockNumber() <= dirtyTo; b = b.next()) {
      formatOneBlock(b);
    }
    flushRun();
  }

  bool completedFullPass = false;
  if(m_lookSliceCursor >= 0) {
    if(m_lookSliceCursor >= totalBlocks) {
      m_lookSliceCursor = -1;
      completedFullPass = true;
    } else {
      // Frame-budgeted progressive formatting: finish notes of a few thousand
      // blocks synchronously, and yield every ~10 ms on mega-pastes (50k+
      // lines) so UI input and 60-120 Hz rendering never stall.
      constexpr int kMinSliceBlocks = 2000;
      constexpr qint64 kFrameBudgetNs = 10'000'000;
      QElapsedTimer sliceTimer;
      sliceTimer.start();
      const bool firstSlice = m_lookSliceCursor == 0;
      int processed = 0;
      int nextCursor = -1;
      for(QTextBlock b = doc->findBlockByNumber(m_lookSliceCursor); b.isValid(); b = b.next()) {
        if(m_livePreview && b.userState() == InTable && (!b.previous().isValid() || b.previous().userState() != InTable)) {
          int tableEnd = b.blockNumber();
          for(QTextBlock r = b; r.isValid() && r.userState() == InTable; r = r.next()) {
            tableEnd = r.blockNumber();
          }
          collectTableHeights(b.blockNumber(), tableEnd, &m_lookSliceLaidOut);
        }
        formatOneBlock(b);
        ++processed;
        if(processed >= kMinSliceBlocks && (processed & 255) == 0 && b.userState() != InTable && b.next().isValid() &&
           b.next().userState() != InTable && sliceTimer.nsecsElapsed() >= kFrameBudgetNs) {
          nextCursor = b.blockNumber() + 1;
          break;
        }
      }
      flushRun();
      m_lookSliceCursor = nextCursor;
      if(m_lookSliceCursor < 0) {
        completedFullPass = true;
      } else if(firstSlice && m_revealStart > 0) {
        const QTextBlock caretBlk = doc->findBlock(m_revealStart);
        if(caretBlk.isValid() && caretBlk.blockNumber() >= m_lookSliceCursor) {
          int cFrom = std::max(m_lookSliceCursor, caretBlk.blockNumber() - 120);
          int cTo = std::min(totalBlocks - 1, caretBlk.blockNumber() + 240);
          while(cFrom > m_lookSliceCursor &&
                (doc->findBlockByNumber(cFrom).userState() == InTable || doc->findBlockByNumber(cFrom - 1).userState() == InTable)) {
            --cFrom;
          }
          while(cTo + 1 < totalBlocks &&
                (doc->findBlockByNumber(cTo).userState() == InTable || doc->findBlockByNumber(cTo + 1).userState() == InTable)) {
            ++cTo;
          }
          collectTableHeights(cFrom, cTo, nullptr);
          for(QTextBlock b = doc->findBlockByNumber(cFrom); b.isValid() && b.blockNumber() <= cTo; b = b.next()) {
            formatOneBlock(b);
          }
          flushRun();
        }
      }
    }
  }

  if(changed) {
    cursor.endEditBlock();
    if(undoDepth == 0) {
      doc->clearUndoRedoStacks();
      m_layoutUndo.clear();
    } else if(doc->availableUndoSteps() > undoDepth) {
      m_layoutUndo.append(LayoutStep{undoDepth, doc->availableUndoSteps()});
    }
  }
  m_applyingLook = false;
  if(QAbstractTextDocumentLayout* layout = doc->documentLayout(); layout != nullptr && !m_layoutSizeWatch) {
    m_lastDocSize = QSizeF(-1.0, -1.0);
    m_layoutSizeWatch = connect(layout, &QAbstractTextDocumentLayout::documentSizeChanged, this, &MdHighlighter::layoutSizeChanged);
  }
  if(changed) {
    bumpDocumentRevision();
  }
  if(completedFullPass) {
    if(m_lookSliceLaidOut != m_gridsLaidOut) {
      m_gridsLaidOut = m_lookSliceLaidOut;
      emit tableGridsChanged();
    }
    m_lookSliceLaidOut.clear();
  } else if(tableGridSigChanged) {
    emit tableGridsChanged();
  }
  if(m_lookSliceCursor >= 0 && !m_lookSliceScheduled) {
    m_lookSliceScheduled = true;
    QTimer::singleShot(1, this, [this]() {
      m_lookSliceScheduled = false;
      applyBlockLook();
    });
  }
}

TableGrid MdHighlighter::tableGridOf(const QTextBlock& header) const {
  QTextDocument* doc = document();
  if(doc == nullptr || !header.isValid() || !tableRowRx().match(header.text()).hasMatch() ||
     !tableSeparatorRx().match(header.next().text()).hasMatch() ||
     (header.previous().isValid() && header.previous().userState() == InTable)) {
    return {};
  }
  QStringList lines{header.text(), header.next().text()};
  for(QTextBlock b = header.next().next(); b.isValid() && tableRowRx().match(b.text()).hasMatch(); b = b.next()) {
    lines << b.text();
  }
  // The caret's cell (a selection inside one cell) shows its source.
  int caretLine = -1;
  int caretColumn = -1;
  QString caretText;
  if(m_revealStart >= 0) {
    const TableCell a = tableCellAt(doc, m_revealStart);
    const TableCell b = m_revealEnd == m_revealStart ? a : tableCellAt(doc, std::max(m_revealEnd, 0));
    if(a.ok && b.ok && a.tableStart == header.position() && b.tableStart == a.tableStart && a.line == b.line && a.column == b.column) {
      caretLine = a.line;
      caretColumn = a.column;
      caretText = cellDisplayText(a.raw);
    }
  }
  const qreal margin = doc->documentMargin();
  const qreal room = doc->textWidth() > 0 ? std::max<qreal>(0, doc->textWidth() - 2 * margin - std::max<qreal>(0, metric("wideRight"))) : 0;
  TableGridStyle style;
  style.body = bodyFont();
  style.body.setPixelSize(static_cast<int>(std::round(bodyPx())));
  style.head = style.body;
  const qreal weight = metric("tableHeadWeight");
  style.head.setWeight(weight > 0 ? static_cast<QFont::Weight>(static_cast<int>(weight)) : QFont::Medium);
  style.padX = metric("tablePadX") > 0 ? metric("tablePadX") : std::round(bodyPx() * 0.6);
  style.padY = metric("tablePadY") > 0 ? metric("tablePadY") : std::round(bodyPx() * 0.3);
  style.minColumn = metric("tableMinColumn") > 0 ? metric("tableMinColumn") : std::round(bodyPx() * 8);
  style.room = room;

  const QString key = lines.join(QLatin1Char('\n')) + QStringLiteral("\x1f%1,%2,%3,%4,%5,%6,%7,%8")
                                                          .arg(caretLine)
                                                          .arg(caretColumn)
                                                          .arg(room)
                                                          .arg(style.body.key(), style.head.key())
                                                          .arg(style.padX)
                                                          .arg(style.padY)
                                                          .arg(style.minColumn);
  if(const auto it = m_tableGrids.constFind(key); it != m_tableGrids.constEnd()) {
    return *it;
  }
  QList<QStringList> rows;
  for(qsizetype k = 0; k < lines.size(); ++k) {
    if(k == 1) {
      continue;
    }
    QStringList plain;
    const QStringList cells = drawnCells(lines.at(k));
    for(qsizetype c = 0; c < cells.size(); ++c) {
      if(k == caretLine && c == caretColumn) {
        plain << caretText;
      } else {
        cellHtml(cells.at(c), &plain);
      }
    }
    rows << plain;
  }
  const TableGrid grid = layoutTableGrid(rows, style);
  // Bounded: a table a keystroke, each keystroke a new key.
  if(m_tableGrids.size() >= 32) {
    m_tableGrids.clear();
  }
  m_tableGrids.insert(key, grid);
  return grid;
}

QVariantMap MdHighlighter::tableLayout(int position) const {
  QTextDocument* doc = document();
  if(doc == nullptr) {
    return {};
  }
  const QTextBlock header = doc->findBlock(position);
  const TableGrid grid = tableGridOf(header);
  if(grid.widths.isEmpty()) {
    return {};
  }
  QVariantList widths;
  for(const qreal w : grid.widths) {
    widths << w;
  }
  QVariantList heights;
  // Where each row's text line sits in its line box: a fixed-height line
  // puts its baseline at 4/5 of the box, so a caret rectangle's top is
  // below the box's top by an amount that changes with the row's height.
  // The grid takes it off to draw each row from its box's top (acceptance
  // 2026-10-30: a taller first row left a band under the header).
  QVariantList lineY;
  int line = 0;
  for(QTextBlock b = header; b.isValid() && (line < 2 || tableRowRx().match(b.text()).hasMatch()); b = b.next(), ++line) {
    heights << (line == 1 ? kTableRuleHeight : grid.heights.value(line == 0 ? 0 : line - 1, grid.heights.last()));
    const QTextLayout* layout = b.layout();
    lineY << (layout != nullptr && layout->lineCount() > 0 ? layout->lineAt(0).y() : 0.0);
  }
  return {{"widths", widths}, {"heights", heights}, {"lineY", lineY}, {"width", grid.width}, {"room", grid.room}};
}

void MdHighlighter::tablesResized() {
  m_lookAllDirty = true;
  scheduleBlockLook();
}

void MdHighlighter::highlightBlock(const QString& text) {
  ensureDocumentConnected();
  const QTextBlock curBlock = currentBlock();
  // Setting only the margins and leading in applyBlockLook still triggers
  // QSyntaxHighlighter over the range. Qt rebuilds the format list from
  // setFormat calls, so replay the current ranges instead of parsing again.
  // During IME composition the layout offsets include preedit characters.
  if(m_applyingLook && blockMetaOf(curBlock) != nullptr && curBlock.layout()->preeditAreaPosition() < 0) {
    for(const auto& range : curBlock.layout()->formats()) {
      setFormat(range.start, range.length, range.format);
    }
    return;
  }
  const int previous = previousBlockState();
  const int length = static_cast<int>(text.size());
  if(!m_inRevealMoved) {
    markDirtyBlocks(curBlock.blockNumber(), curBlock.blockNumber());
    scheduleBlockLook();
  }

  auto* meta = dynamic_cast<BlockMeta*>(currentBlockUserData());
  if(meta == nullptr) {
    meta = new BlockMeta();
    setCurrentBlockUserData(meta);
  }
  const BlockMeta* prevMeta = blockMetaOf(curBlock.previous());
  const bool isBlank = QStringView(text).trimmed().isEmpty();
  meta->fenceLanguage.clear();
  meta->delimitedFence = false;
  meta->logFence = false;
  meta->calloutKind.clear();
  meta->hasTableRowLook = false;
  meta->tableRowHidden = false;
  meta->wasRevealed = false;
  meta->hasCollapsibleMarkup = false;
  meta->listContext = isBlank && prevMeta != nullptr ? prevMeta->listContext : false;
  // Only lines that actually hide markup need the bounds of their unit.
  // Walking to both ends of a fence on every code line was quadratic.
  const auto hides = [&]() {
    meta->wasRevealed = m_livePreview && revealed(curBlock);
    return m_livePreview && !meta->wasRevealed;
  };

  // A header is a header by the line under it: this line turning into or
  // out of a |---| line changes what the line above is, and a highlighter
  // only goes on downwards. The line above is done again, once this pass ends.
  if(const QTextBlock above = curBlock.previous(); above.isValid() && above.userState() != InFence && above.userState() != InFrontmatter &&
                                                   above.userState() != InMathBlock && above.userState() != InIndentedCode &&
                                                   above.text().contains(QLatin1Char('|')) && tableRowRx().match(above.text()).hasMatch() &&
                                                   above.previous().userState() != InTable) {
    const bool header = tableSeparatorRx().match(text).hasMatch();
    if(header != (above.userState() == InTable)) {
      QMetaObject::invokeMethod(
          this,
          [this, number = above.blockNumber()]() {
            if(document() != nullptr) {
              const QTextBlock b = document()->findBlockByNumber(number);
              if(b.isValid()) {
                rehighlightBlock(b);
              }
            }
          },
          Qt::QueuedConnection);
    }
  }

  // ── Multi-line state ────────────────────────────────────────────
  if(previous == InFrontmatter) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    setFormat(0, length, m_frontmatter);
    setCurrentBlockState(text.trimmed() == QStringLiteral("---") || text.trimmed() == QStringLiteral("...") ? Normal : InFrontmatter);
    return;
  }
  if(curBlock.blockNumber() == 0 && text.trimmed() == QStringLiteral("---")) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    setFormat(0, length, m_frontmatter);
    setCurrentBlockState(InFrontmatter);
    return;
  }

  if(previous == InFence) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    const bool delimited = prevMeta != nullptr && prevMeta->delimitedFence;
    if(mayBeFenceLine(text)) {
      const auto fence = fenceRx().match(text);
      if(fence.hasMatch() && fence.captured(2).isEmpty()) {
        meta->hasCollapsibleMarkup = true;
        setFormat(0, length, m_codeFence);
        setCurrentBlockState(Normal);
        if(hides()) {
          if(delimited) {
            setFormat(0, length, m_ghost);
          } else {
            ghost(0, length);
          }
        }
        return;
      }
    }
    if(prevMeta != nullptr) {
      meta->fenceLanguage = prevMeta->fenceLanguage;
      meta->logFence = prevMeta->logFence;
    }
    meta->delimitedFence = delimited;
    meta->hasCollapsibleMarkup = delimited;
    setCurrentBlockState(InFence);
    if(delimited && hides()) {
      ghostTableRow(length, false);
      return;
    }
    highlightCodeLine(text, meta->fenceLanguage, meta->logFence);
    return;
  }

  if(previous == InMathBlock) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    meta->hasCollapsibleMarkup = true;
    setFormat(0, length, m_math);
    setCurrentBlockState(text.trimmed() == QStringLiteral("$$") ? Normal : InMathBlock);
    if(hides()) {
      ghost(0, length);
    }
    return;
  }

  if(mayBeFenceLine(text)) {
    const auto fence = fenceRx().match(text);
    if(fence.hasMatch()) {
      meta->listContext = false;
      meta->lastTableLayoutSig.clear();
      meta->fenceLanguage = fence.captured(2);
      meta->delimitedFence = !separatorForLanguage(meta->fenceLanguage, QStringLiteral("a,b")).isNull();
      meta->logFence = isLogLanguage(meta->fenceLanguage);
      meta->hasCollapsibleMarkup = true;
      setFormat(0, length, m_codeFence);
      setCurrentBlockState(InFence);
      if(hides()) {
        if(meta->delimitedFence) {
          setFormat(0, length, m_ghost);
        } else {
          ghost(0, length);
        }
      }
      return;
    }
  }
  if(text.trimmed() == QStringLiteral("$$")) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    meta->hasCollapsibleMarkup = true;
    setFormat(0, length, m_math);
    setCurrentBlockState(InMathBlock);
    if(hides()) {
      ghost(0, length);
    }
    return;
  }

  setCurrentBlockState(Normal);

  static const QRegularExpression indentedRx(QStringLiteral("^(?: {4}|\\t)\\S"));
  if((text.startsWith(QLatin1String("    ")) || text.startsWith(QLatin1Char('\t'))) && indentedRx.match(text).hasMatch()) {
    bool code = previous == InIndentedCode;
    if(!code && curBlock.previous().isValid() && curBlock.previous().text().trimmed().isEmpty()) {
      code = !(previous == InListContext || (prevMeta != nullptr && prevMeta->listContext));
    }
    if(code) {
      meta->listContext = false;
      meta->lastTableLayoutSig.clear();
      setFormat(0, length, m_code);
      setCurrentBlockState(InIndentedCode);
      return;
    }
    if(previous == InListContext || (prevMeta != nullptr && prevMeta->listContext)) {
      meta->listContext = true;
    }
  }
  if(previous == InIndentedCode && isBlank) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    setCurrentBlockState(InIndentedCode);
    return;
  }

  // ── Line-level structure ────────────────────────────────────────
  const auto heading = text.contains(QLatin1Char('#')) ? atxHeadingRx().match(text) : QRegularExpressionMatch();
  if(heading.hasMatch()) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    meta->hasCollapsibleMarkup = true;
    const int level = static_cast<int>(heading.captured(1).size());
    QTextCharFormat format = m_heading[std::clamp(level, 1, 6) - 1];
    format.setProperty(QTextFormat::FontPixelSize, headingPx(level));
    setFormat(0, length, format);
    highlightInline(text);
    if(hides()) {
      hideMarkup(text);
      hideDrawn(text);
    }
    return;
  }

  const QString above = curBlock.blockNumber() > 0 ? curBlock.previous().text() : QString();
  if((text.contains(QLatin1Char('=')) || text.contains(QLatin1Char('-'))) && setextRx().match(text).hasMatch() &&
     !above.trimmed().isEmpty() && !quoteRx().match(above).hasMatch() && !listMarkerRx().match(above).hasMatch() &&
     !atxHeadingRx().match(above).hasMatch()) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    setFormat(0, length, m_heading[0]);
    return;
  }

  if((text.contains(QLatin1Char('-')) || text.contains(QLatin1Char('*')) || text.contains(QLatin1Char('_'))) &&
     thematicBreakRx().match(text).hasMatch()) {
    meta->listContext = false;
    meta->lastTableLayoutSig.clear();
    meta->hasCollapsibleMarkup = true;
    setFormat(0, length, m_rule);
    if(hides()) {
      ghost(0, length);
    }
    return;
  }

  const bool tableRow = text.contains(QLatin1Char('|')) && tableRowRx().match(text).hasMatch() &&
                        (previous == InTable || tableSeparatorRx().match(curBlock.next().text()).hasMatch());
  if(tableRow) {
    meta->listContext = false;
    meta->hasTableRowLook = true;
    meta->tableRowHidden = m_livePreview;
    setCurrentBlockState(InTable);
    setFormat(0, length, m_table);
    highlightInline(text);
    if(m_livePreview) {
      static const QRegularExpression separatorRx(QStringLiteral("^\\s*\\|?(\\s*:?-+:?\\s*\\|)+\\s*(:?-+:?)?\\s*$"));
      ghostTableRow(length, separatorRx.match(text).hasMatch());
    }
    return;
  }
  meta->lastTableLayoutSig.clear();

  const auto quote = text.contains(QLatin1Char('>')) ? quoteRx().match(text) : QRegularExpressionMatch();
  if(quote.hasMatch() && quote.capturedLength() > 0) {
    meta->listContext = false;
    meta->hasCollapsibleMarkup = true;
    const auto head = text.contains(QLatin1String("[!")) ? calloutRx().match(text) : QRegularExpressionMatch();
    if(head.hasMatch()) {
      meta->calloutKind = head.captured(2).toLower();
    } else if(previous == InCallout && prevMeta != nullptr) {
      meta->calloutKind = prevMeta->calloutKind;
    }
    const bool inCallout = !meta->calloutKind.isEmpty();
    if(inCallout) {
      setCurrentBlockState(InCallout);
      QTextCharFormat body;
      body.setForeground(colorAt(m_palette, "text", QColor(0xE6, 0xE6, 0xE6)));
      setFormat(0, length, body);
      if(head.hasMatch()) {
        QTextCharFormat title = body;
        title.setFontWeight(QFont::DemiBold);
        setFormat(static_cast<int>(head.capturedEnd()), length - static_cast<int>(head.capturedEnd()), title);
      }
    } else {
      setFormat(0, length, m_quote);
    }
    setFormat(0, static_cast<int>(quote.capturedLength()), m_marker);
    highlightInline(text);
    if(hides()) {
      hideMarkup(text);
      hideDrawn(text);
      ghost(0, static_cast<int>(quote.capturedLength()));
    }
    return;
  }

  const auto list = !isBlank ? listMarkerRx().match(text) : QRegularExpressionMatch();
  if(list.hasMatch()) {
    meta->listContext = true;
  }
  if(meta->listContext) {
    setCurrentBlockState(InListContext);
  }
  meta->hasCollapsibleMarkup = list.hasMatch() || (!isBlank && mayHaveInlineCollapsible(text));

  const QTextCharFormat& marker = m_livePreview ? m_markerLive : m_marker;
  if(list.hasMatch()) {
    setFormat(static_cast<int>(list.capturedStart(2)), static_cast<int>(list.capturedLength(2)), marker);
    if(!list.captured(4).isEmpty()) {
      setFormat(static_cast<int>(list.capturedStart(4)), static_cast<int>(list.capturedLength(4)), marker);
      if(list.captured(5).toLower() == QStringLiteral("x")) {
        setFormat(static_cast<int>(list.capturedEnd(4)), length - static_cast<int>(list.capturedEnd(4)), m_taskDone);
      }
    }
  }

  if(!isBlank) {
    highlightInline(text);
  }
  const auto image = m_livePreview && text.contains(QLatin1String("![")) ? imageLineRx().match(text) : QRegularExpressionMatch();
  if(image.hasMatch() && image.capturedLength(1) > 0) {
    setFormat(static_cast<int>(image.capturedStart(1)), static_cast<int>(image.capturedLength(1)), m_caption);
  }
  if(meta->hasCollapsibleMarkup && hides()) {
    hideMarkup(text);
    hideDrawn(text);
    if(list.hasMatch() && !list.captured(2).at(0).isDigit()) {
      const int to = list.captured(4).isEmpty() ? static_cast<int>(list.capturedEnd(2)) : static_cast<int>(list.capturedEnd(4)) - 1;
      ghost(static_cast<int>(list.capturedStart(2)), to - static_cast<int>(list.capturedStart(2)));
    }
  }
  if(m_livePreview && list.hasMatch()) {
    const ListIndent li = listIndentFor(text, list, bodyFont(), bodyPx());
    if(li.leadEnd > 0) {
      spaceAfter(li.leadEnd - 1, li.leadSpacing);
    }
    spaceAfter(li.prefixEnd - 1, li.prefixSpacing);
  }
}

}  // namespace heap::md
