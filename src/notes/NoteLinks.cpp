#include "markdown/MdOutline.h"
#include "markdown/MdParser.h"
#include "markdown/MdSourceMap.h"
#include "notes/NoteChain.h"
#include "notes/NoteLinks.h"

#include <QCryptographicHash>
#include <QHash>
#include <QRegularExpression>
#include <QSet>
#include <QVariantMap>

#include <algorithm>
#include <optional>

namespace heap::notes {

QString lineFingerprint(QStringView line) {
  return QString::fromLatin1(QCryptographicHash::hash(line.trimmed().toUtf8(), QCryptographicHash::Sha256).toHex().left(24));
}

namespace {

struct Parsed {
  md::MdSourceMap src;
  md::MdAst ast;

  explicit Parsed(const QString& markdown, const md::MdAst* cached = nullptr) :
      src(markdown), ast(cached && cached->isValid() ? *cached : md::parse(src)) {
  }
};

// One lazily materialised tree for wiki links, issue keys and checklist anchors.
// A log with no candidates never builds a source map or a Markdown tree.
struct LinkScan {
  const QString& text;
  const md::MdAst* cached = nullptr;
  std::optional<Parsed> parsed = std::nullopt;

  const Parsed& original() {
    return parsed ? *parsed : parsed.emplace(text, cached);
  }
};

const QRegularExpression& taskKeyPattern(bool includeBare) {
  static const QRegularExpression marked(QStringLiteral(R"((?<![\w./:\\-])#([A-Z][A-Z0-9_]*-\d+)(?![\w-]))"));
  static const QRegularExpression any(QStringLiteral(R"((?<![\w./:\\-])#?([A-Z][A-Z0-9_]*-\d+)(?![\w-]))"));
  return includeBare ? any : marked;
}

}  // namespace

ReadCache::Entry& ReadCache::entry(const QString& id, const QString& body) {
  auto& value = m_entries[id];
  if(value.source != body) {
    value = Entry{};
    value.source = body;
  }
  return value;
}

QVector<WikiSpan> ReadCache::links(const QString& id, const QString& body) {
  auto& data = entry(id, body);
  if(!data.scannedLinks) {
    data.spans = wikiSpans(body);
    data.scannedLinks = true;
  }
  return data.spans;
}

QStringList ReadCache::tags(const QString& id, const QString& body) {
  auto& data = entry(id, body);
  if(!data.scannedTags) {
    data.tags = noteTags(body);
    data.scannedTags = true;
  }
  return data.tags;
}

namespace {

QVector<WikiSpan> scanWikiLinks(LinkScan& scan) {
  const QString& markdown = scan.text;
  if(!markdown.contains(QLatin1String("[["))) {
    return {};
  }
  // md4c builds a synthetic href for escapes and entities. Mask those bytes
  // inside candidate names only, preserving offsets and the surrounding
  // Markdown grammar. The parser still decides whether each candidate is
  // a real link, including in fenced, inline and indented code.
  static const QRegularExpression link(QStringLiteral(R"(\[\[([^\]\[\r\n]+)\]\])"));
  QString source = markdown;
  for(auto it = link.globalMatch(markdown); it.hasNext();) {
    const auto m = it.next();
    for(qsizetype i = m.capturedStart(1); i < m.capturedEnd(1); ++i) {
      if(markdown.at(i) == QLatin1Char('&')) {
        source[i] = QLatin1Char('_');
      } else if(markdown.at(i) == QLatin1Char('\\') && i + 1 < m.capturedEnd(1)) {
        source[i] = QLatin1Char('_');
        source[++i] = QLatin1Char('_');
      }
    }
  }
  std::optional<Parsed> masked;
  const Parsed& parsed = source == markdown ? scan.original() : masked.emplace(source);
  QVector<WikiSpan> out;
  for(const md::MdWikiRef& ref : md::wikiRefs(parsed.src, parsed.ast)) {
    const qsizetype start = ref.utf16Offset;
    if(start < 2 || QStringView(markdown).mid(start - 2, 2) != QLatin1String("[[")) {
      continue;
    }
    const auto m = link.match(markdown, start - 2, QRegularExpression::NormalMatch, QRegularExpression::AnchorAtOffsetMatchOption);
    if(m.hasMatch()) {
      out.append({start, m.capturedLength(1), ref.line});
    }
  }
  return out;
}

struct TaskReference {
  qsizetype offset;
  QString key;
  bool wiki = false;
};

QVector<TaskReference> taskSpans(LinkScan& scan, bool includeBare) {
  const QString& markdown = scan.text;
  QVector<TaskReference> refs;
  for(const WikiSpan& span : scanWikiLinks(scan)) {
    const QString raw = markdown.mid(span.start, span.length).section(QLatin1Char('|'), 0, 0);
    const QString name = raw.trimmed();
    if(!name.isEmpty()) {
      refs.append({span.start + raw.indexOf(name), name, true});
    }
  }
  const auto& key = taskKeyPattern(includeBare);
  if(markdown.contains(QLatin1Char('-')) && key.match(markdown).hasMatch()) {
    const Parsed& parsed = scan.original();
    QSet<int> protectedNodes;
    for(const md::MdBlock& block : parsed.ast.blocks) {
      if(block.type == md::BlockType::CodeBlock || block.type == md::BlockType::HtmlBlock || block.type == md::BlockType::Frontmatter ||
         block.type == md::BlockType::MathBlock) {
        for(const int index : block.inlines) {
          protectedNodes.insert(index);
        }
      }
    }
    for(int index = 0; index < parsed.ast.inlines.size(); ++index) {
      if(protectedNodes.contains(index)) {
        continue;
      }
      const auto& node = parsed.ast.inlines.at(index);
      if(node.type != md::InlineType::Text || !node.span.isValid() || !node.text.contains(QLatin1Char('-'))) {
        continue;
      }
      bool protectedText = false;
      for(int p = node.parent; p >= 0; p = parsed.ast.inlines.at(p).parent) {
        const auto type = parsed.ast.inlines.at(p).type;
        if(type == md::InlineType::Code || type == md::InlineType::WikiLink || type == md::InlineType::Link ||
           type == md::InlineType::Image) {
          protectedText = true;
          break;
        }
      }
      if(protectedText) {
        continue;
      }
      const int origin = parsed.src.byteToUtf16(node.span.byteStart);
      for(auto it = key.globalMatch(node.text); it.hasNext();) {
        const auto m = it.next();
        const QString name = m.captured(1);
        const qsizetype off = origin + m.capturedStart(1);
        if(markdown.mid(off, name.size()) != name || (off > 0 && markdown.at(off - 1) == QLatin1Char('\\')) ||
           (off >= 2 && markdown.at(off - 1) == QLatin1Char('#') && markdown.at(off - 2) == QLatin1Char('\\')) ||
           (off >= 2 && QStringView(markdown).mid(off - 2, 2) == QLatin1String("[["))) {
          continue;
        }
        refs.append({off, name});
      }
    }
  }
  std::sort(refs.begin(), refs.end(), [](const TaskReference& a, const TaskReference& b) {
    return a.offset < b.offset;
  });
  return refs;
}

}  // namespace

QVector<WikiSpan> wikiSpans(const QString& markdown) {
  LinkScan scan{markdown};
  return scanWikiLinks(scan);
}

bool mayHaveTaskReferences(const QString& markdown) {
  return markdown.contains(QLatin1String("[[")) || (markdown.contains(QLatin1Char('-')) && taskKeyPattern(true).match(markdown).hasMatch());
}

QStringList taskReferences(const QString& markdown) {
  return taskReferences(markdown, {});
}

QStringList taskReferences(const QString& markdown, const md::MdAst& cached) {
  if(!markdown.contains(QLatin1Char('-')) && !markdown.contains(QLatin1String("[["))) {
    return {};
  }
  QSet<QString> seen;
  QStringList keys;
  LinkScan scan{markdown, &cached};
  for(const TaskReference& ref : taskSpans(scan, true)) {
    if(!seen.contains(ref.key)) {
      keys.append(ref.key);
      seen.insert(ref.key);
    }
  }
  return keys;
}

QString markLinkedChecklists(const QString& markdown, const QStringList& keys, bool done) {
  LinkScan scan{markdown};
  const Parsed& parsed = scan.original();
  QSet<int> linked;
  for(const auto& ref : taskSpans(scan, true)) {
    if(!keys.contains(ref.key, Qt::CaseInsensitive)) {
      continue;
    }
    if(!ref.wiki) {
      // Legacy notation was (ID) or (#ID). An unrelated bare issue key
      // in the sentence must not control the checkbox.
      const qsizetype start = ref.offset > 0 && markdown.at(ref.offset - 1) == QChar(u'#') ? ref.offset - 1 : ref.offset;
      const qsizetype end = ref.offset + ref.key.size();
      if(start < 1 || end >= markdown.size() || markdown.at(start - 1) != QChar(u'(') || markdown.at(end) != QChar(u')')) {
        continue;
      }
    }
    linked.insert(parsed.src.lineOfByte(parsed.src.utf16ToByte(static_cast<int>(ref.offset))));
  }
  QString out = markdown;
  for(const auto& block : parsed.ast.blocks) {
    if(block.type == md::BlockType::ListItem && block.isTask && block.taskMarkByte >= 0 &&
       linked.contains(parsed.src.lineOfByte(block.taskMarkByte))) {
      const auto pos = parsed.src.byteToUtf16(block.taskMarkByte);
      if(pos >= 0 && pos < out.size() && (out.at(pos).toLower() == QChar(u'x')) != done) {
        out[pos] = done ? QChar(u'x') : QChar(u' ');
      }
    }
  }
  return out;
}

QString remapTaskLinks(const QString& markdown, const QHash<QString, QString>& ids) {
  if(ids.isEmpty() || (!markdown.contains(QLatin1Char('#')) && !markdown.contains(QLatin1String("[[")))) {
    return markdown;
  }
  QString out;
  qsizetype start = 0;
  LinkScan scan{markdown};
  for(const TaskReference& ref : taskSpans(scan, false)) {
    const auto replacement = ids.constFind(ref.key);
    if(replacement == ids.cend() || ref.offset < start) {
      continue;
    }
    out += QStringView(markdown).mid(start, ref.offset - start);
    out += replacement.value();
    start = ref.offset + ref.key.size();
  }
  if(start == 0) {
    return markdown;
  }
  out += QStringView(markdown).mid(start);
  return out;
}

QStringList collectHeadings(const QString& markdown) {
  const Parsed parsed(markdown);

  QStringList out;
  QSet<QString> seen;
  for(const md::MdHeading& heading : md::outline(parsed.src, parsed.ast)) {
    // An empty heading ("#### " on its own) is a target nobody can link to.
    if(heading.text.isEmpty() || seen.contains(heading.text)) {
      continue;
    }
    seen.insert(heading.text);
    out.append(heading.text);
  }
  return out;
}

QVariantList collectBacklinks(const QString& markdown) {
  const Parsed parsed(markdown);

  // Heading lookup is case-insensitive, matching headingOffset(): a link
  // written [[setup]] should resolve to "# Setup" rather than dangle, and the
  // two functions disagreeing about that was a real inconsistency.
  QSet<QString> headings;
  for(const md::MdHeading& heading : md::outline(parsed.src, parsed.ast)) {
    if(!heading.text.isEmpty()) {
      headings.insert(heading.text.toCaseFolded());
    }
  }

  // First-seen order is kept while collecting, then sorted for display.
  QStringList order;
  QHash<QString, QVariantList> refsByTarget;

  for(const md::MdWikiRef& ref : md::wikiRefs(parsed.src, parsed.ast)) {
    if(!refsByTarget.contains(ref.target)) {
      order.append(ref.target);
    }
    QVariantMap entry;
    entry.insert(QStringLiteral("line"), ref.line + 1);  // 1-based for the UI
    entry.insert(QStringLiteral("text"), ref.lineText);
    refsByTarget[ref.target].append(entry);
  }

  QVariantList out;
  order.sort(Qt::CaseInsensitive);
  for(const QString& target : order) {
    QVariantMap entry;
    entry.insert(QStringLiteral("target"), target);
    entry.insert(QStringLiteral("resolved"), headings.contains(target.toCaseFolded()));
    entry.insert(QStringLiteral("refs"), refsByTarget.value(target));
    out.append(entry);
  }
  return out;
}

int headingOffset(const QString& markdown, const QString& heading) {
  const QString needle = heading.trimmed();
  if(needle.isEmpty()) {
    return -1;
  }
  const Parsed parsed(markdown);
  for(const md::MdHeading& candidate : md::outline(parsed.src, parsed.ast)) {
    if(candidate.text.compare(needle, Qt::CaseInsensitive) == 0) {
      return candidate.utf16Offset;
    }
  }
  return -1;
}

}  // namespace heap::notes
