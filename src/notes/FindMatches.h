#pragma once

#include <QString>
#include <QStringView>
#include <QVariantMap>
#include <QVector>

#include <algorithm>

// Qt text controls address the original UTF-16 document. Searching a folded
// copy can shift every offset after a character such as capital dotted I.
// Record one position per block and expose only a bounded window around the
// selected hit. The navigation and counter always span the full document.
namespace heap::notes {
// Qt's fast case-insensitive substring search can skip a match containing
// a surrogate pair in a long document. Anchor on the first high surrogate,
// then compare the complete substring without folding or copying the body.
class LiteralSearch {
 public:
  void reset(const QString& query, Qt::CaseSensitivity cs) {
    m_text = query;
    m_case = cs;
    m_pair = -1;
    if(cs == Qt::CaseInsensitive) {
      for(qsizetype i = 0; i + 1 < query.size(); ++i) {
        if(query.at(i).isHighSurrogate() && query.at(i + 1).isLowSurrogate()) {
          m_pair = i;
          break;
        }
      }
    }
  }

  bool matches(const QString& query, Qt::CaseSensitivity cs) const {
    return query == m_text && cs == m_case;
  }

  qsizetype size() const {
    return m_text.size();
  }

  qsizetype indexIn(QStringView body, qsizetype start = 0) const {
    if(m_pair < 0) {
      return body.indexOf(m_text, start, m_case);
    }
    const auto anchor = m_text.at(m_pair);
    for(auto at = body.indexOf(anchor, start + m_pair); at >= 0; at = body.indexOf(anchor, at + 1)) {
      const auto pos = at - m_pair;
      if(pos + m_text.size() > body.size()) {
        break;
      }
      if(body.mid(pos, m_text.size()).compare(m_text, m_case) == 0) {
        return pos;
      }
    }
    return -1;
  }

 private:
  QString m_text;
  qsizetype m_pair = -1;
  Qt::CaseSensitivity m_case = Qt::CaseInsensitive;
};

class FindMatches {
 public:
  static constexpr int kWindow = 1024;

  void reset(const QString& text, const QString& query, bool sensitive) {
    m_starts.clear();
    m_size = 0;
    m_needle.reset(query, sensitive ? Qt::CaseSensitive : Qt::CaseInsensitive);
    if(query.isEmpty()) {
      return;
    }
    const QStringView body(text);
    for(qsizetype pos = m_needle.indexIn(body); pos >= 0; pos = m_needle.indexIn(body, pos + m_needle.size())) {
      if(m_size % kWindow == 0) {
        m_starts.append(pos);
      }
      ++m_size;
    }
  }

  bool matches(const QString& query, bool sensitive) const {
    return m_needle.matches(query, sensitive ? Qt::CaseSensitive : Qt::CaseInsensitive);
  }

  struct Result {
    int total = 0;
    int ordinal = -1;
    int current = -1;
    QVector<qsizetype> positions;

    qsizetype selected() const {
      return current >= 0 ? positions.at(current) : -1;
    }

    QVariantMap fields(qsizetype offset = 0, qsizetype end = -1) const {
      QVariantList list;
      int local = -1;
      for(qsizetype i = 0; i < positions.size(); ++i) {
        const auto pos = positions.at(i);
        if(pos < offset || (end >= 0 && pos >= end)) {
          continue;
        }
        if(i == current) {
          local = static_cast<int>(list.size());
        }
        list.append(static_cast<int>(pos - offset));
      }
      return {{"total", total}, {"ordinal", ordinal}, {"current", local}, {"positions", list}};
    }
  };

  Result window(const QString& text, qsizetype anchor, int ordinal = -1) const {
    if(m_starts.isEmpty()) {
      return {};
    }
    int block = 0;
    if(ordinal >= 0 && ordinal < m_size) {
      block = ordinal / kWindow;
    } else {
      const auto upper = std::upper_bound(m_starts.cbegin(), m_starts.cend(), anchor);
      block = std::max(0, static_cast<int>(upper - m_starts.cbegin()) - 1);
      ordinal = -1;
    }
    Result result;
    result.total = m_size;
    const QStringView body(text);
    const auto fill = [&](int start) {
      result.positions.clear();
      qsizetype at = m_starts.at(start);
      const int count = std::min(kWindow, m_size - start * kWindow);
      result.positions.reserve(count);
      result.positions.append(at);
      for(int i = 1; i < count; ++i) {
        at = m_needle.indexIn(body, at + m_needle.size());
        result.positions.append(at);
      }
    };
    fill(block);
    if(ordinal >= 0) {
      result.current = ordinal % kWindow;
    } else {
      const auto hit = std::lower_bound(result.positions.cbegin(), result.positions.cend(), anchor);
      if(hit == result.positions.cend()) {
        block = block + 1 < m_starts.size() ? block + 1 : 0;
        fill(block);
        result.current = 0;
      } else {
        result.current = static_cast<int>(hit - result.positions.cbegin());
      }
    }
    result.ordinal = block * kWindow + result.current;
    return result;
  }

 private:
  LiteralSearch m_needle;
  QVector<qsizetype> m_starts;
  int m_size = 0;
};
}  // namespace heap::notes
