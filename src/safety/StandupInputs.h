#pragma once

#include "board/ColumnCategory.h"
#include "local/DisplayDates.h"
#include "local/Sessions.h"
#include "recap/ReportCalendar.h"
#include "safety/Standup.h"

namespace heap::safety {

inline StandupFacts standupInputs(const QVector<Task>& tasks,
                                  const QVariantList& statuses,
                                  const QVector<StatusChange>& log,
                                  const QVector<CalEvent>& events,
                                  const QString& owner,
                                  const QDate& today,
                                  const QVariantList& workDays) {
  StandupFacts f;
  f.today = today;
  f.previousDay = previousWorkDay(today, [&workDays](const QDate& d) {
    if(workDays.isEmpty()) {
      return d.dayOfWeek() <= 5;
    }
    for(const auto& day : workDays) {
      if(day.toInt() == d.dayOfWeek()) {
        return true;
      }
    }
    return false;
  });
  const auto stages = heap::board::columnStages(statuses);
  for(const auto& v : statuses) {
    const auto m = v.toMap();
    f.statusNames.insert(m.value(QStringLiteral("id")).toString(), m.value(QStringLiteral("name")).toString());
  }
  QSet<QString> included;
  for(qsizetype i = 0; i < tasks.size(); ++i) {
    const auto& t = tasks.at(i);
    if(t.archived) {
      continue;
    }
    included.insert(t.id);
    const auto stage = heap::board::stageFor(stages, t.status);
    const auto& category = stage.category;
    const auto closed = t.statusChangedAt.toLocalTime().date();
    const bool done = category == QLatin1String("done");
    const bool worked = heap::local::sessions::secondsOn(t.local.sessions, f.previousDay, t.timerStartedAt, today.startOfDay()) > 0;
    f.tasks.append({.id = t.id,
                    .title = t.title,
                    .status = t.status,
                    .doing = stage.doing,
                    .blocked = category == QLatin1String("blocked"),
                    .done = done,
                    .archived = false,
                    .scheduledAt = heap::local::displayScheduledAt(t),
                    .timerStartedAt = t.timerStartedAt.toLocalTime(),
                    .worked = worked,
                    .closed = done ? closed : QDate(),
                    .row = static_cast<int>(i)});
  }
  for(const auto& move : log) {
    if(included.contains(move.taskId) && move.at.toLocalTime().date() == f.previousDay) {
      f.moves.append({.taskId = move.taskId, .from = move.from, .to = move.to, .at = move.at.toLocalTime()});
    }
  }
  for(const auto& item : heap::recap::reportCalendar(events, f.previousDay, today, owner)) {
    if(heap::cal::isMeeting(item.event)) {
      f.meetings.append(
          {.title = item.event.title, .date = item.start.date(), .start = item.start.time().msecsSinceStartOfDay() / 3600000.0});
    }
  }
  return f;
}

}  // namespace heap::safety
