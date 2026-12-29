#pragma once

#include "Models.h"

#include <algorithm>

namespace heap::local::sessions {

// A session can overlap another on the same task as well as a different
// task. Count both records as work logged and the union as elapsed time.
// Pass an invalid day to inspect the full journal of an open task.
struct Interval {
  QString taskId;
  QString sessionId;
  QString title;
  QDateTime start;
  QDateTime end;
  bool overlaps = false;
};

struct Journal {
  QVector<Interval> intervals;
  qint64 logged = 0;
  qint64 elapsed = 0;
};

inline Journal journal(const QVector<Task>& tasks, const QDateTime& now, const QDate& day = {}) {
  const auto from = day.startOfDay();
  const auto until = day.addDays(1).startOfDay();
  Journal result;
  for(const auto& task : tasks) {
    auto add = [&](QDateTime start, QDateTime end, const QString& id) {
      if(!start.isValid() || !end.isValid() || end <= start) {
        return;
      }
      if(day.isValid()) {
        if(end <= from || start >= until) {
          return;
        }
        start = qMax(start, from);
        end = qMin(end, until);
      }
      result.intervals.append({task.id, id, task.title, start.toLocalTime(), end.toLocalTime(), false});
    };
    for(const auto& session : task.local.sessions) {
      add(session.start, session.end, session.id);
    }
    add(task.timerStartedAt, now, {});
  }
  auto& spans = result.intervals;
  std::sort(spans.begin(), spans.end(), [](const Interval& a, const Interval& b) {
    return a.start == b.start ? a.end > b.end : a.start < b.start;
  });
  // Track the longest live interval. Adjacent pairs alone miss a short
  // session nested in a long one after a second, even shorter entry.
  qsizetype rightmost = -1;
  for(qsizetype i = 0; i < spans.size(); ++i) {
    auto& current = spans[i];
    const auto duration = current.start.secsTo(current.end);
    result.logged += duration;
    if(rightmost < 0 || current.start >= spans.at(rightmost).end) {
      result.elapsed += duration;
      rightmost = i;
      continue;
    }
    auto& earlier = spans[rightmost];
    current.overlaps = earlier.overlaps = true;
    if(current.end > earlier.end) {
      result.elapsed += earlier.end.secsTo(current.end);
      rightmost = i;
    }
  }
  return result;
}

}  // namespace heap::local::sessions
