#pragma once

#include <QHash>
#include <QStringView>
#include <QVariantMap>
#include <QVector>

#include <algorithm>
#include <utility>

namespace heap::notes {

// A read-only view over the exact snapshot the user is about to approve.
// Build the index on the vault worker. The GUI receives just two small
// slices per navigation, including for a single multi-megabyte line.
class VaultReview {
  struct Mark {
    int start;
    int line;
  };

  struct Document {
    QString text;
    QVector<Mark> marks;

    void index(QString value) {
      text = std::move(value);
      // Avoid millions of row allocations for files of mostly empty lines.
      const bool dense = text.count(QLatin1Char('\n')) > 100000;
      const auto length = static_cast<int>(text.size());
      int line = 1;
      for(int start = 0; start < length;) {
        marks.append({start, line});
        const int stop = std::min(start + 1024, length);
        const int minimum = dense ? start + 64 : start;
        do {
          if(text.at(start++) == QLatin1Char('\n')) {
            ++line;
            if(start >= minimum) {
              break;
            }
          }
        } while(start < stop);
        if(start < length && text.at(start).isLowSurrogate() && text.at(start - 1).isHighSurrogate()) {
          ++start;
        }
      }
      marks.append({length, line});
    }

    int end() const {
      return static_cast<int>(marks.size()) - 1;
    }

    QStringView part(int i) const {
      return QStringView(text).mid(marks.at(i).start, marks.at(i + 1).start - marks.at(i).start);
    }

    int next(int start, int last) const {
      int pos = start;
      while(pos < last && marks.at(pos + 1).start - marks.at(start).start <= 4096 && marks.at(pos).line - marks.at(start).line < 80) {
        ++pos;
      }
      return pos;
    }

    QString slice(int first, int last) const {
      return text.mid(marks.at(first).start, marks.at(last).start - marks.at(first).start);
    }
  };

  struct Page {
    int a, b, endA, endB, change;
  };

  Document left, right;
  QVector<Page> pages;
  QVector<int> changes;

  void append(int a, int b, int endA, int endB, bool changed) {
    if(changed) {
      changes.append(static_cast<int>(pages.size()) + 1);
    }
    while(a < endA || b < endB) {
      const int i = left.next(a, endA);
      const int j = right.next(b, endB);
      pages.append({a, b, i, j, changed ? static_cast<int>(changes.size()) : 0});
      a = i;
      b = j;
    }
  }

 public:
  void build(QString original, QString proposed) {
    *this = VaultReview{};
    if(original == proposed) {
      return;
    }
    left.index(std::move(original));
    right.index(std::move(proposed));
    // Resynchronize at the closest shared row. A bounded look-ahead keeps
    // even entirely unrelated inputs linear apart from the binary lookup
    // in the positions of repeated lines. No edit is made from this diff.
    QHash<QStringView, QVector<int>> positions;
    for(int j = 0; j < right.end(); ++j) {
      positions[right.part(j)].append(j);
    }
    int a = 0, b = 0;
    while(a < left.end() || b < right.end()) {
      const int equalA = a, equalB = b;
      while(a < left.end() && b < right.end() && left.part(a) == right.part(b)) {
        ++a;
        ++b;
      }
      append(equalA, equalB, a, b, false);
      if(a == left.end() && b == right.end()) {
        break;
      }
      const int fromA = a, fromB = b;
      bool found = false;
      while(a < left.end() && b < right.end() && !found) {
        int nextA = std::min(a + 32, left.end()), nextB = b, distance = left.end() + right.end() + 1;
        for(int i = a; i < std::min(a + 32, left.end()); ++i) {
          const auto it = positions.constFind(left.part(i));
          if(it == positions.cend()) {
            continue;
          }
          const auto j = std::lower_bound(it->cbegin(), it->cend(), b);
          if(j != it->cend() && i - a + *j - b < distance) {
            distance = i - a + *j - b;
            nextA = i;
            nextB = *j;
            found = true;
            if(distance <= i - a + 1) {
              break;
            }
          }
        }
        a = nextA;
        b = nextB;
      }
      if(!found) {
        a = left.end();
        b = right.end();
      }
      append(fromA, fromB, a, b, true);
    }
  }

  QVariantMap page(int number = 0) const {
    if(changes.isEmpty()) {
      return {};
    }
    if(!number) {
      number = changes.first();
    }
    if(number < 1 || number > pages.size()) {
      return {};
    }
    const auto& p = pages.at(number - 1);
    const int done = p.change ? p.change : static_cast<int>(std::upper_bound(changes.cbegin(), changes.cend(), number) - changes.cbegin());
    const int previous = done - (p.change ? 1 : 0);
    QVariantMap out{{"page", number},
                    {"pages", static_cast<int>(pages.size())},
                    {"change", p.change},
                    {"changes", static_cast<int>(changes.size())},
                    {"prevChange", previous > 0 ? changes.at(previous - 1) : 0},
                    {"nextChange", done < changes.size() ? changes.at(done) : 0},
                    {"before", left.slice(p.a, p.endA)},
                    {"after", right.slice(p.b, p.endB)},
                    {"beforeLine", left.marks.at(p.a).line},
                    {"afterLine", right.marks.at(p.b).line}};
    if(p.change && p.a > 0 && p.b > 0 && left.part(p.a - 1) == right.part(p.b - 1)) {
      auto context = left.part(p.a - 1).right(200);
      if(!context.isEmpty() && context.front().isLowSurrogate()) {
        context = context.mid(1);
      }
      out["leading"] = context.toString();
    }
    if(p.change && p.endA < left.end() && p.endB < right.end() && left.part(p.endA) == right.part(p.endB)) {
      auto context = left.part(p.endA).left(200);
      if(!context.isEmpty() && context.back().isHighSurrogate()) {
        context = context.left(context.size() - 1);
      }
      out["trailing"] = context.toString();
    }
    return out;
  }
};

}  // namespace heap::notes
