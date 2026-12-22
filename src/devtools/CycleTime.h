#pragma once

#include "Models.h"

#include "history/TaskHistory.h"

#include <QDateTime>
#include <QSet>
#include <QString>
#include <QVector>

namespace heap::devtools {

// Computes a task's personal cycle time (seconds from first entering a `doing`
// column — or task creation if no `doing` move exists — to entering a `done`
// column). Returns -1 if the task is not done or timestamps are missing.
inline int cycleTimeSeconds(const Task& task,
                            const QVector<heap::history::HistoryEvent>& events,
                            const QSet<QString>& doingIds,
                            const QSet<QString>& doneIds) {
  if(!doneIds.contains(task.status)) {
    return -1;
  }
  QDateTime firstDoing;
  QDateTime created;
  QDateTime lastDone;
  for(const heap::history::HistoryEvent& e : events) {
    if(!e.at.isValid()) {
      continue;
    }
    if(e.kind == QLatin1String("created") && (!created.isValid() || e.at < created)) {
      created = e.at;
    }
    if(e.kind == QLatin1String("status")) {
      if(doingIds.contains(e.to) && (!firstDoing.isValid() || e.at < firstDoing)) {
        firstDoing = e.at;
      }
      if(doneIds.contains(e.to) && (!lastDone.isValid() || e.at > lastDone)) {
        lastDone = e.at;
      }
    }
  }
  const QDateTime start = firstDoing.isValid() ? firstDoing : (created.isValid() ? created : task.externalMeta.createdAt);
  const QDateTime end = lastDone.isValid() ? lastDone : task.statusChangedAt;
  if(!start.isValid() || !end.isValid()) {
    return -1;
  }
  const qint64 secs = start.secsTo(end);
  if(secs < 0) {
    return -1;
  }
  return static_cast<int>(qMin<qint64>(secs, 365 * 86400 * 5));
}

inline QString formatCycleTime(int seconds, bool ru) {
  if(seconds < 0) {
    return {};
  }
  if(seconds < 3600) {
    const int mins = qMax(1, seconds / 60);
    return ru ? QStringLiteral("%1 мин").arg(mins) : QStringLiteral("%1m").arg(mins);
  }
  if(seconds < 86400) {
    const int h = seconds / 3600;
    const int m = (seconds % 3600) / 60;
    if(ru) {
      return m > 0 ? QStringLiteral("%1 ч %2 мин").arg(h).arg(m) : QStringLiteral("%1 ч").arg(h);
    }
    return m > 0 ? QStringLiteral("%1h %2m").arg(h).arg(m) : QStringLiteral("%1h").arg(h);
  }
  const int d = seconds / 86400;
  const int h = (seconds % 86400) / 3600;
  if(ru) {
    return h > 0 ? QStringLiteral("%1 д %2 ч").arg(d).arg(h) : QStringLiteral("%1 д").arg(d);
  }
  return h > 0 ? QStringLiteral("%1d %2h").arg(d).arg(h) : QStringLiteral("%1d").arg(d);
}

}  // namespace heap::devtools
