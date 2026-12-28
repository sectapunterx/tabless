// The calendar lens (APP-264): what the day / week / month zoom reads that
// the views cannot cheaply work out in QML — the load of each day on screen
// (APP-247) and the tray of tasks without a date.
#include "AppController.h"

#include "board/ColumnCategory.h"
#include "cal/Occurrences.h"
#include "cal/Reminders.h"
#include "local/Effective.h"
#include "plan/DayPlan.h"
#include "query/TaskQuery.h"
#include "recur/RecurrenceEngine.h"

#include <algorithm>

QVariantList AppController::dayLoads(const QDate& from, int days) const {
  QVariantList out;
  if(!from.isValid() || days <= 0) {
    return out;
  }
  days = std::min(days, 62);
  const QDate to = from.addDays(days - 1);
  const QDateTime now = QDateTime::currentDateTime();

  // Everything the range touches, read once: the day before too, for a
  // meeting that runs past midnight into the first day.
  QVector<heap::plan::EventIn> events;
  for(const heap::cal::Occurrence& o : heap::cal::expandEvents(m_events.items(), from.addDays(-1), to)) {
    heap::plan::EventIn e;
    e.id = o.event.id;
    e.title = o.event.title;
    e.type = o.event.type;
    e.taskId = o.event.taskId;
    e.date = o.event.date;
    e.endDate = o.event.endDate;
    e.start = o.event.start;
    e.end = o.event.end;
    e.allDay = o.event.allDay;
    e.response = o.event.response;
    events.append(e);
  }
  QVector<heap::plan::TaskIn> timed;
  for(const Task& t : m_tasks.items()) {
    if(t.archived) {
      continue;
    }
    if(t.scheduledHasTime && t.scheduledAt.isValid() && t.scheduledAt.date() >= from && t.scheduledAt.date() <= to) {
      heap::plan::TaskIn in;
      in.id = t.id;
      in.title = t.title;
      in.scheduledAt = t.scheduledAt;
      in.minutes = taskBlockMinutes(t.id);
      timed.append(in);
    }
    // Include timed recurring task ghosts in day load calculation.
    if(!t.recurrence.isEmpty() && statusCategory(t.status) != QLatin1String("done")) {
      const QDateTime dueAt = heap::local::effectiveDueAt(t);
      const bool hasTime = t.scheduledAt.isValid() ? t.scheduledHasTime : heap::local::effectiveDueHasTime(t);
      if(hasTime) {
        const QDate anchor = dueAt.isValid() ? dueAt.date() : t.scheduledAt.date();
        const QTime clock = t.scheduledAt.isValid() ? t.scheduledAt.time() : dueAt.time();
        const int mins = taskBlockMinutes(t.id);
        for(const QDate& rd : heap::recur::occurrencesBetween(t.recurrence, anchor, m_today, from, to)) {
          heap::plan::TaskIn gin;
          gin.id = t.id + QLatin1Char('@') + rd.toString(Qt::ISODate);
          gin.title = t.title;
          gin.scheduledAt = QDateTime(rd, clock);
          gin.minutes = mins;
          timed.append(gin);
        }
      }
    }
  }
  // Include first-class TimeBlocks in day load calculation.
  for(const TimeBlock& b : m_timeBlocks) {
    if(!b.date.isValid() || b.date < from || b.date > to || b.end <= b.start) {
      continue;
    }
    const int row = m_tasks.indexOfId(b.taskId);
    heap::plan::TaskIn in;
    in.id = b.id;
    in.title = row >= 0 ? m_tasks.items().at(row).title : b.taskId;
    in.scheduledAt = QDateTime(b.date, heap::cal::hourToTime(b.start));
    in.minutes = static_cast<int>(std::lround((b.end - b.start) * 60.0));
    timed.append(in);
  }
  for(int i = 0; i < days; ++i) {
    const QDate d = from.addDays(i);
    const bool work = isWorkDay(d);
    const heap::plan::Day day = heap::plan::buildDay(d, now, events, timed, m_workdayStart, m_workdayEnd, work, lunchSpan());
    const double lunchHours = day.lunchEnd > day.lunchStart ? day.lunchEnd - day.lunchStart : 0;
    out.append(QVariantMap{{QStringLiteral("date"), d},
                           {QStringLiteral("workday"), work},
                           {QStringLiteral("meetings"), day.load.meetings},
                           {QStringLiteral("tasks"), day.load.tasks},
                           {QStringLiteral("free"), day.load.free},
                           {QStringLiteral("overWork"), day.load.overWork},
                           {QStringLiteral("work"), work ? static_cast<int>((m_workdayEnd - m_workdayStart - lunchHours) * 60) : 0}});
  }
  return out;
}

std::pair<double, double> AppController::lunchSpan() const {
  // settings.calendar.lunch* (APP-319), off unless switched on. Times that do
  // not read, or that end before they start, are no lunch at all.
  const QVariantMap cal = settingsMap().value(QStringLiteral("calendar")).toMap();
  if(!cal.value(QStringLiteral("lunchOn"), false).toBool()) {
    return {-1, -1};
  }
  const QTime from = heap::cal::clockTime(cal.value(QStringLiteral("lunchStart"), QStringLiteral("13:00")).toString());
  const QTime to = heap::cal::clockTime(cal.value(QStringLiteral("lunchEnd"), QStringLiteral("14:00")).toString());
  if(!from.isValid() || !to.isValid() || to <= from) {
    return {-1, -1};
  }
  return {from.hour() + (from.minute() / 60.0), to.hour() + (to.minute() / 60.0)};
}

QVariantMap AppController::lunch() const {
  const auto [start, end] = lunchSpan();
  if(end <= start) {
    return {};
  }
  return {{QStringLiteral("start"), start}, {QStringLiteral("end"), end}};
}

QVariantList AppController::undatedTasks(const QString& search) const {
  // The same rule as the query "is:undated" (no plan, no deadline, not parked
  // for someday), narrowed by the section's query, so the tray, the list and
  // Today count the same tasks.
  const QString text = QStringLiteral("is:undated ") + search;
  const heap::query::TaskQuery q = heap::query::TaskQuery::compile(text, m_today, m_statuses, m_syncNewIds, isStrictQuery_(search));
  QVariantList out;
  for(int row = 0; row < m_tasks.rowCount(); ++row) {
    if(!passesFilter_(row, q, {}, false, true)) {
      continue;
    }
    const Task& t = m_tasks.items().at(row);
    out.append(QVariantMap{{QStringLiteral("id"), t.id},
                           {QStringLiteral("title"), t.title},
                           {QStringLiteral("status"), t.status},
                           {QStringLiteral("category"), statusCategory(t.status)},
                           {QStringLiteral("priority"), heap::local::effectivePriority(t)},
                           {QStringLiteral("blockMinutes"), taskBlockMinutes(t.id)}});
  }
  return out;
}
