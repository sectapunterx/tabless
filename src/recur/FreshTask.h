#pragma once

#include "Models.h"

#include "local/Checklist.h"
#include "local/Effective.h"
#include "markdown/MdParser.h"
#include "markdown/MdSourceMap.h"

namespace heap::recur {

// Reset actual Markdown tasks, including nested and ordered ones. Commands
// and copied log lines inside code fences are data, even when they say [x].
inline QString cleanChecklist(QString text) {
  if(!text.contains(QStringLiteral("[x]"), Qt::CaseInsensitive)) {
    return text;
  }
  const md::MdSourceMap source(text);
  const auto ast = md::parse(source);
  if(!ast.isValid()) {
    return text;
  }
  for(const auto& block : ast.blocks) {
    if(block.isTask && block.taskMarkByte >= 0 && block.taskMark.toLower() == QLatin1Char('x')) {
      const auto pos = source.byteToUtf16(block.taskMarkByte);
      if(pos >= 0 && pos < text.size() && text.at(pos).toLower() == QLatin1Char('x')) {
        text[pos] = QLatin1Char(' ');
      }
    }
  }
  return text;
}

// Occurrences and manually repeated tasks inherit the work, never the
// previous execution, its tracker authority, workflow history or drafts.
inline Task freshPlan(const Task& original) {
  Task result;
  result.title = original.title;
  result.desc = cleanChecklist(original.desc);
  result.priority = local::effectivePriority(original);
  result.estimateMinutes = original.estimateMinutes;
  result.labels = original.labels;
  result.local.tags = original.local.tags;
  result.local.checklist.reserve(original.local.checklist.size());
  for(const auto& before : original.local.checklist) {
    LocalCheckItem row;
    row.id = local::checklist::newId();
    row.level = before.level;
    row.text = before.text;
    result.local.checklist.append(row);
  }
  return result;
}

// The rule advances from the deadline, then the plan, then a standalone
// reminder. Shift each timestamp by the same number of calendar days.
// Calendar previews use this without copying Markdown or minting checklist ids.
struct PlanDates {
  QDateTime due;
  QDateTime scheduled;
  QDateTime reminder;

  QDate anchor() const {
    if(due.isValid()) {
      return due.date();
    }
    return scheduled.isValid() ? scheduled.date() : reminder.date();
  }

  PlanDates shifted(qint64 days) const {
    return {due.addDays(days), scheduled.addDays(days), reminder.addDays(days)};
  }
};

inline PlanDates planDates(const Task& task) {
  return {local::effectiveDueAt(task), task.scheduledAt, task.local.reminder ? task.local.remindAt : QDateTime()};
}

inline Task nextPlan(const Task& original, qint64 days) {
  auto result = freshPlan(original);
  // Calendar days retain wall time and the zone across DST. A missing
  // deadline stays missing. The duration of a reservation is independent
  // of the estimated work.
  const auto dates = planDates(original).shifted(days);
  result.dueAt = dates.due;
  result.dueHasTime = result.dueAt.isValid() && local::effectiveDueHasTime(original);
  result.scheduledAt = dates.scheduled;
  result.scheduledHasTime = result.scheduledAt.isValid() && original.scheduledHasTime;
  result.scheduledMinutes = result.scheduledHasTime ? original.scheduledMinutes : 0;
  result.local.reminder = original.local.reminder;
  result.local.remindLead = original.local.remindLead;
  result.local.remindAt = original.local.reminder ? dates.reminder : original.local.remindAt.addDays(days);
  return result;
}

}  // namespace heap::recur
