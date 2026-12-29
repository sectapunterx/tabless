#pragma once

#include "undo/UndoStack.h"

#include <type_traits>

namespace heap::undo {

// History only owns fields its operation actually changed. Copy every other
// field from the live row to both sides of the comparison. A field we do not
// handle (including a future field) therefore fails closed if it has changed.
namespace detail {
template<class T>
void carry(const T& live, T& expected, T& target, auto... fields) {
  if(((expected.*fields == target.*fields) && ...)) {
    ((expected.*fields = target.*fields = live.*fields), ...);
  }
}

inline bool rebase(const Task& live, Task expected, Task& target) {
  // A repeated key in a different project, site or connection is not the
  // same issue. Do not copy drafts or receipts between different addresses.
  const auto sameIssue = [&](const Task& row) {
    return row.externalProvider == expected.externalProvider && row.externalId == expected.externalId &&
           row.externalUrl == expected.externalUrl && row.externalMeta.project == expected.externalMeta.project &&
           row.externalMeta.scope == expected.externalMeta.scope;
  };
  if(!sameIssue(live) || (!sameIssue(target) && expected != live)) {
    return false;
  }
  // An acknowledgement or a subsequent pull owns the remote baseline.
  // Local history cannot renew a request to publish the old status.
  if(expected.status != target.status && sameIssue(target)) {
    expected.externalMeta.unsyncedStatus = target.externalMeta.unsyncedStatus;
    expected.externalMeta.pushQueued = target.externalMeta.pushQueued;
  }
  const auto task = [&](auto... fields) {
    carry(live, expected, target, fields...);
  };
  task(&Task::title);
  task(&Task::desc);
  task(&Task::priority);
  task(&Task::status, &Task::statusChangedAt, &Task::rank);
  task(&Task::scheduledAt, &Task::scheduledHasTime, &Task::scheduledMinutes);
  task(&Task::dueAt, &Task::dueHasTime);
  task(&Task::branch);
  task(&Task::archived);
  task(&Task::recurrence);
  task(&Task::labels);
  task(&Task::estimateMinutes);
  task(&Task::someday);
  task(&Task::assignee);
  task(&Task::externalMeta);
  task(&Task::links);
  task(&Task::attachments);
  task(&Task::extra);
  const auto local = [&](auto... fields) {
    carry(live.local, expected.local, target.local, fields...);
  };
  local(&TaskLocal::notes);
  local(&TaskLocal::checklist);
  local(&TaskLocal::myPriority, &TaskLocal::myPriorityBase);
  local(&TaskLocal::myDueAt, &TaskLocal::myDueHasTime, &TaskLocal::myDueBase);
  local(&TaskLocal::tags);
  local(&TaskLocal::related);
  local(&TaskLocal::commentDraft);
  local(&TaskLocal::trackerDrafts);
  local(&TaskLocal::reviewDrafts);
  local(&TaskLocal::issueDrafts);
  local(&TaskLocal::doneFrom);
  local(&TaskLocal::reviewLinks);
  local(&TaskLocal::nextOccurrenceId);
  local(&TaskLocal::remindAt, &TaskLocal::remindLead, &TaskLocal::reminder);
  local(&TaskLocal::extra);
  // A receipt that arrived after a session edit must not be separated from
  // its intervals. Unrelated operations keep the entire live journal.
  if(expected.trackedSeconds == target.trackedSeconds && expected.timerStartedAt == target.timerStartedAt &&
     expected.local.sessions == target.local.sessions && expected.local.worklogs == target.local.worklogs) {
    task(&Task::trackedSeconds, &Task::timerStartedAt);
    local(&TaskLocal::sessions, &TaskLocal::worklogs);
  }
  return live == expected;
}

inline bool rebase(const CalEvent& live, CalEvent expected, CalEvent& target) {
  // Keep the address, profile, task relationship, invitation version and
  // series identity strict. Treat the full time span as a single value.
  const auto event = [&](auto... fields) {
    carry(live, expected, target, fields...);
  };
  event(&CalEvent::title);
  event(&CalEvent::context);
  event(&CalEvent::location);
  event(&CalEvent::notes);
  event(&CalEvent::reminderMinutes);
  event(&CalEvent::date, &CalEvent::endDate, &CalEvent::start, &CalEvent::end, &CalEvent::allDay, &CalEvent::tz);
  return live == expected;
}
}  // namespace detail

// Stage all rows before making any change. An insertion requires an unused
// ID. Removing a row requires the exact recorded contents, since there is
// nowhere to preserve another edit on a row that is about to disappear.
template<class Model, class T>
bool stageChanges(const Model& model, Edits<T>& edits, bool backward) {
  for(auto& edit : edits) {
    const bool present = backward ? edit.existsAfter : edit.existedBefore;
    const bool keep = backward ? edit.existedBefore : edit.existsAfter;
    const auto row = model.indexOfId(edit.id);
    if(present != (row >= 0)) {
      return false;
    }
    if(!present) {
      continue;
    }
    const auto& live = model.items().at(row);
    auto& expected = backward ? edit.after : edit.before;
    auto& target = backward ? edit.before : edit.after;
    if constexpr(std::is_same_v<T, Task>) {
      // Restoring a deleted row never re-arms a queued status change.
      // The next redo should still recognize that exact restored row.
      if(!keep && !live.externalMeta.pushQueued) {
        expected.externalMeta.pushQueued = false;
      }
    }
    if(live != expected && (!keep || !detail::rebase(live, expected, target))) {
      return false;
    }
  }
  return true;
}

}  // namespace heap::undo
