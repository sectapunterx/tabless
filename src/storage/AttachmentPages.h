#pragma once

#include "markdown/Xlsx.h"
#include "notes/FindMatches.h"

#include <QStringView>
#include <QVariantMap>

#include <algorithm>
#include <utility>

// One immutable decoded snapshot per open attachment. The reader runs on a
// worker. Only the current text page or table rectangle travels through QML.
namespace heap::attachments {
class AttachmentPages {
 public:
  static constexpr qsizetype kChars = 48 * 1024;
  static constexpr int kLines = 800;
  static constexpr int kRows = 128;
  static constexpr int kColumns = 24;
  static constexpr int kPreview = 240;

  QVariantMap info{{"kind", "none"}};

  void setText(QString body, bool log) {
    info["kind"] = QStringLiteral("text");
    info["language"] = log ? QStringLiteral("log") : QString();
    // A CRLF counts as one break. Compact before computing page and
    // bookmark offsets without building a list of replacements.
    if(body.contains(QLatin1Char('\r')) || body.contains(QChar::ParagraphSeparator) || body.contains(QChar::LineSeparator)) {
      const auto length = body.size();
      auto* data = body.data();
      qsizetype out = 0;
      for(qsizetype i = 0; i < length; ++i) {
        auto c = data[i];
        if(c == QLatin1Char('\r')) {
          if(i + 1 < length && data[i + 1] == QLatin1Char('\n')) {
            ++i;
          }
          c = QLatin1Char('\n');
        } else if(c == QChar::ParagraphSeparator || c == QChar::LineSeparator) {
          c = QLatin1Char('\n');
        }
        data[out++] = c;
      }
      body.resize(out);
    }
    m_text = std::move(body);
    const QStringView view(m_text);
    qsizetype offset = 0;
    int line = 1;
    do {
      m_offsets.append(offset);
      m_lines.append(line);
      const auto chunk = view.mid(offset, kChars);
      qsizetype end = 0;
      int lines = 0;
      for(qsizetype i = 0; i < chunk.size(); ++i) {
        if(chunk.at(i) == QLatin1Char('\n')) {
          end = i + 1;
          if(++lines == kLines) {
            break;
          }
        }
      }
      if(!end || (offset + chunk.size() == view.size() && lines < kLines)) {
        end = chunk.size();
        if(end && chunk.at(end - 1).isHighSurrogate() && offset + end < view.size()) {
          --end;
        }
      }
      offset += end;
      line += lines;
    } while(offset < view.size());
    info["pages"] = static_cast<int>(m_offsets.size());
    info["lineCount"] = static_cast<int>(m_text.count(QLatin1Char('\n'))) + 1;
  }

  void setTable(QList<md::XlsxSheet> sheets) {
    info["kind"] = QStringLiteral("table");
    m_sheets = std::move(sheets);
    for(const auto& sheet : std::as_const(m_sheets)) {
      int columns = 0;
      for(const auto& row : sheet.rows) {
        columns = std::max(columns, static_cast<int>(row.size()));
      }
      m_widths.append(columns);
    }
  }

  QString cell(int sheet, int row, int column) const {
    if(sheet < 0 || sheet >= m_sheets.size()) {
      return {};
    }
    const auto& rows = m_sheets.at(sheet).rows;
    if(row < 0 || row >= rows.size() || column < 0 || column >= rows.at(row).size()) {
      return {};
    }
    return rows.at(row).at(column);
  }

  static QVariantMap cellPage(const QString& value, int part, qsizetype match = -1, qsizetype length = 0) {
    const auto offset = [&](int page) {
      auto at = std::min(value.size(), kChars * page);
      if(at > 0 && at < value.size() && value.at(at).isLowSurrogate()) {
        --at;
      }
      return at;
    };
    const int count = std::max(1, static_cast<int>((value.size() + kChars - 1) / kChars));
    if(match >= 0) {
      part = static_cast<int>(match / kChars);
      if(part + 1 < count && match >= offset(part + 1)) {
        ++part;
      }
    }
    part = std::clamp(part, 0, count - 1);
    const auto start = offset(part);
    const auto end = std::max(offset(part + 1), match + length);
    return {{"text", value.mid(start, end - start)},
            {"part", part},
            {"parts", count},
            {"matchStart", match < 0 ? -1 : static_cast<int>(match - start)},
            {"matchLength", static_cast<int>(length)}};
  }

  QVariantMap page(const QVariantMap& options) {
    if(!m_offsets.isEmpty()) {
      return textPage(options);
    }
    if(!m_sheets.isEmpty()) {
      return tablePage(options);
    }
    return info;
  }

  // One-based source coordinates survive a change in the viewer's page size.
  // Walk at most one page even for a log with a single multi-megabyte line.
  struct Position {
    int line = 0;
    int column = 0;
  };

  Position selection(int at, const QString& text) const {
    if(at < 0 || text.isEmpty() || at >= m_text.size() || QStringView(m_text).mid(at, text.size()) != text) {
      return {};
    }
    const auto index = textIndex(at);
    const qsizetype start = m_offsets.at(index);
    const auto part = QStringView(m_text).mid(start, at - start);
    const int line = m_lines.at(index) + static_cast<int>(part.count(QLatin1Char('\n')));
    const auto newline = part.lastIndexOf(QLatin1Char('\n'));
    const auto begin = newline >= 0 ? start + newline + 1 : lineStart(line);
    return {line, static_cast<int>(at - begin) + 1};
  }

 private:
  QString m_text;
  QVector<qsizetype> m_offsets;
  QVector<int> m_lines;
  notes::FindMatches m_find;
  QList<md::XlsxSheet> m_sheets;
  QVector<int> m_widths;

  static int option(const QVariantMap& options, const char* key, qsizetype count) {
    return std::clamp(options.value(QString::fromLatin1(key)).toInt(), 0, std::max(0, static_cast<int>(count) - 1));
  }

  int textIndex(qsizetype offset) const {
    return static_cast<int>(std::upper_bound(m_offsets.cbegin(), m_offsets.cend(), offset) - m_offsets.cbegin()) - 1;
  }

  qsizetype lineStart(int line) const {
    if(line <= 0 || m_lines.isEmpty()) {
      return -1;
    }
    const auto first = std::lower_bound(m_lines.cbegin(), m_lines.cend(), line);
    const auto index = first - m_lines.cbegin();
    if(first != m_lines.cend() && *first == line) {
      return m_offsets.at(index);
    }
    const auto end = index < m_offsets.size() ? m_offsets.at(index) : m_text.size();
    auto at = m_offsets.at(index - 1);
    for(int current = m_lines.at(index - 1); current < line; ++current) {
      const auto newline = QStringView(m_text).mid(at, end - at).indexOf(QLatin1Char('\n'));
      if(newline < 0) {
        return -1;
      }
      at += newline + 1;
    }
    return at;
  }

  QVariantMap textPage(const QVariantMap& options) {
    QVariantMap out = info;
    int index = option(options, "page", m_offsets.size());
    const QString query = options.value("query").toString();
    const bool sensitive = options.value("sensitive").toBool();
    notes::FindMatches::Result hit;
    if(!query.isEmpty()) {
      if(!m_find.matches(query, sensitive)) {
        m_find.reset(m_text, query, sensitive);
      }
      const qsizetype anchor = m_offsets.at(index) + options.value("anchor").toInt();
      hit = m_find.window(m_text, anchor, options.value("ordinal", -1).toInt());
      if(hit.selected() >= 0) {
        index = textIndex(hit.selected());
      }
    } else if(options.contains("line")) {
      const int line = options.value("line").toInt();
      const int column = options.value("column").toInt();
      const auto begin = lineStart(line);
      const auto at = begin + column - 1;
      out["sourceOffset"] = -1;
      if(!info.value("sourceChanged").toBool() && begin >= 0 && column > 0 && at < m_text.size() && !m_text.at(at).isLowSurrogate() &&
         selection(static_cast<int>(at), m_text.mid(at, 1)).line == line) {
        index = textIndex(at);
        out["sourceOffset"] = static_cast<int>(at - m_offsets.at(index));
      }
    }
    const qsizetype start = m_offsets.at(index);
    const qsizetype end = index + 1 < m_offsets.size() ? m_offsets.at(index + 1) : m_text.size();
    // A literal match can span two pages of a very long line. Include its
    // tail for selection without changing regular page boundaries.
    const auto shown = hit.selected() < 0 ? end : std::max(end, hit.selected() + query.size());
    out["page"] = index;
    out["offset"] = static_cast<int>(start);
    out["text"] = m_text.mid(start, shown - start);
    out["firstLine"] = m_lines.at(index);
    out["lastLine"] = m_lines.at(index) + static_cast<int>(QStringView(m_text).mid(start, shown - start).count(QLatin1Char('\n'))) -
                      (shown > start && m_text.at(shown - 1) == QLatin1Char('\n') ? 1 : 0);
    out["search"] = hit.fields(start, end);
    return out;
  }

  // Search counts matching cells across all worksheets. Pages consist of
  // a repeated header, a contiguous row range and a column range.
  struct Location {
    int sheet = 0;
    int row = 0;
    int column = 0;
  };

  static constexpr int kStride = 256;
  QVector<Location> m_blocks;
  int m_count = 0;
  notes::LiteralSearch m_query;

  template<typename Visit>
  void visitMatches(Location start, Visit visit) const {
    for(int s = start.sheet; s < m_sheets.size(); ++s) {
      const auto& rows = m_sheets.at(s).rows;
      for(int r = s == start.sheet ? start.row : 0; r < rows.size(); ++r) {
        const auto& cells = rows.at(r);
        for(int c = s == start.sheet && r == start.row ? start.column : 0; c < cells.size(); ++c) {
          if(m_query.indexIn(cells.at(c)) >= 0 && !visit(Location{s, r, c})) {
            return;
          }
        }
      }
    }
  }

  Location tableHit(const QString& query, Qt::CaseSensitivity cs, int& rank, Location fallback) {
    if(!m_query.matches(query, cs)) {
      m_query.reset(query, cs);
      m_blocks.clear();
      m_count = 0;
      visitMatches({}, [this](const Location& loc) {
        if(m_count % kStride == 0) {
          m_blocks.append(loc);
        }
        ++m_count;
        return true;
      });
    }
    if(!m_count) {
      rank = -1;
      return fallback;
    }
    if(rank < 0 || rank >= m_count) {
      rank = 0;
    }
    int remaining = rank % kStride;
    visitMatches(m_blocks.at(rank / kStride), [&](const Location& here) {
      if(remaining-- > 0) {
        return true;
      }
      fallback = here;
      return false;
    });
    return fallback;
  }

  QVariantMap tablePage(const QVariantMap& options) {
    QVariantMap out = info;
    const auto query = options.value("query").toString();
    int rank = options.value("ordinal", -1).toInt();
    Location focus{option(options, "sheet", m_sheets.size()), -1, -1};
    if(!query.isEmpty()) {
      focus = tableHit(query, options.value("sensitive").toBool() ? Qt::CaseSensitive : Qt::CaseInsensitive, rank, focus);
      out["search"] = QVariantMap{{"total", m_count}, {"ordinal", rank}};
    }
    const auto& rows = std::as_const(m_sheets).at(focus.sheet).rows;
    const auto pages = std::max(1, (static_cast<int>(rows.size()) - 1 + kRows - 1) / kRows);
    const int page = focus.row >= 0 ? std::max(0, focus.row - 1) / kRows : option(options, "page", pages);
    const int columns = m_widths.at(focus.sheet);
    const int columnPages = std::max(1, (columns + kColumns - 1) / kColumns);
    const int columnPage = focus.column >= 0 ? focus.column / kColumns : option(options, "columnPage", columnPages);
    const int first = columnPage * kColumns;
    const int last = std::min(first + kColumns, columns);
    const int skip = page * kRows;
    const int until = std::min(skip + kRows + 1, static_cast<int>(rows.size()));
    QVariantList shown;
    for(int row = 0; row < until; row = !row ? skip + 1 : row + 1) {
      QStringList cells;
      for(int i = first; i < last; ++i) {
        const auto& items = rows.at(row);
        const auto value = i < items.size() ? items.at(i) : QString();
        const int limit = value.size() > kPreview && value.at(kPreview - 1).isHighSurrogate() ? kPreview - 1 : kPreview;
        cells << (value.size() <= kPreview ? value : value.left(limit) + QChar(0x2026));
      }
      shown.append(QVariant(cells));
    }
    QVariantList tabs;
    for(int i = 0; i < m_sheets.size(); ++i) {
      const auto& item = std::as_const(m_sheets).at(i);
      QVariantMap tab{{"name", item.name}, {"total", static_cast<int>(item.rows.size())}};
      if(i == focus.sheet) {
        tab["rows"] = shown;
        tab["columns"] = last - first;
      }
      tabs.append(tab);
    }
    out["sheets"] = tabs;
    out["sheetIndex"] = focus.sheet;
    out["page"] = page;
    out["pages"] = pages;
    out["columnPage"] = columnPage;
    out["columnPages"] = columnPages;
    out["firstColumn"] = first;
    out["columnCount"] = columns;
    out["rowBase"] = skip;
    out["focusRow"] = focus.row > 0 ? focus.row - skip : focus.row;
    out["focusColumn"] = focus.column < 0 ? -1 : focus.column - first;
    if(focus.column >= 0) {
      const auto value = cell(focus.sheet, focus.row, focus.column);
      const auto offset = m_query.indexIn(value);
      const auto details = cellPage(value, 0, offset, query.size());
      out["focusCell"] = details;
      out["focusPart"] = details.value("part");
    }
    return out;
  }
};
}  // namespace heap::attachments
