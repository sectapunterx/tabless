#pragma once

#include "local/Effective.h"

namespace heap::local {

// A clock denotes an instant. A date without one belongs to the same calendar
// day in every zone. Keep the original value and offset for saving and sync.
inline QDateTime displayTaskDate(const QDateTime& at, bool hasTime) {
  if(!at.isValid()) {
    return {};
  }
  if(at.timeSpec() == Qt::LocalTime) {
    return at;
  }
  return hasTime ? at.toLocalTime() : at.date().startOfDay();
}

inline QDateTime displayDueAt(const Task& task) {
  return displayTaskDate(effectiveDueAt(task), effectiveDueHasTime(task));
}

inline QDateTime displayScheduledAt(const Task& task) {
  return displayTaskDate(task.scheduledAt, task.scheduledHasTime);
}

// Only a standalone reminder belongs in the daily list at its own time.
// An alert attached to an ordinary task does not change that task's date.
inline QDateTime displayReminderAt(const Task& task) {
  return task.local.reminder ? displayTaskDate(task.local.remindAt, true) : QDateTime();
}

// Daily lists and counts roll over together at midnight. The precise clock
// still drives reminders and the separate passed-time cue on today's rows.
inline bool overdueOn(const Task& task, const QDate& today, bool done) {
  if(done || task.archived) {
    return false;
  }
  const auto due = displayDueAt(task);
  return due.isValid() && due.date() < today;
}

}  // namespace heap::local
