#include "AppController.h"

#include "board/ColumnCategory.h"
#include "board/Rank.h"
#include "cal/EventClamp.h"
#include "local/Effective.h"
#include "notes/NoteLinks.h"
#include "notify/NotificationCenter.h"
#include "recap/WeeklyRecap.h"
#include "recur/FreshTask.h"
#include "recur/RecurrenceEngine.h"
#include "text/LocaleFormat.h"

#include <QRegularExpression>
#include <QScopedValueRollback>

#include <algorithm>
#include <utility>

namespace {

QString completionColumn(const QVariantList& statuses) {
  const auto closed = heap::board::doneColumnIds(statuses);
  for(const auto& item : statuses) {
    const auto id = item.toMap().value(QStringLiteral("id")).toString();
    if(!id.isEmpty() && closed.contains(id)) {
      return id;
    }
  }
  return {};
}

// A checklist can name either the stored task id or its familiar tracker key.
// Prefer an exact local id. Never resolve a pretty name to the first of two
// accounts or to an identically named task in the foreground profile.
QStringList checklistKeys(const Task& task, const QVector<Task>& tasks) {
  QStringList keys{task.id};
  const auto ext = externalKeyOf(task);
  if(!ext.isEmpty() && task.id.compare(ext, Qt::CaseInsensitive) != 0 && std::ranges::none_of(tasks, [&](const Task& other) {
       return other.id != task.id &&
              (other.id.compare(ext, Qt::CaseInsensitive) == 0 || externalKeyOf(other).compare(ext, Qt::CaseInsensitive) == 0);
     })) {
    keys << ext;
  }
  return keys;
}

QString checkedNoteBody(const Note& note, const QStringList& keys, bool done) {
  for(const auto& key : keys) {
    if(note.body.contains(key, Qt::CaseInsensitive)) {
      return heap::notes::markLinkedChecklists(note.body, keys, done);
    }
  }
  return note.body;
}

int openSteps(const TaskModel& tasks, int row) {
  if(row < 0) {
    return 0;
  }
  // The card already accounts for personal steps, Markdown and Smart
  // Checklist, including skipped items and headers. Count each source once.
  const auto progress = tasks.data(tasks.index(row, 0), TaskModel::ChecklistRole).toMap();
  return progress.value("total").toInt() - progress.value("done").toInt();
}

void trimStatusHistory(QVector<StatusChange>& log) {
  const auto horizon = QDateTime::currentDateTime().addDays(-92);
  if(log.size() > 2000 || (!log.isEmpty() && log.first().at < horizon)) {
    log = heap::recap::pruned(log, horizon);
  }
}

}  // namespace

QDate AppController::spawnNext(TaskModel& tasks, const QVariantList& statuses, const Task& source, const QString& owner) {
  const auto& taskId = source.id;
  const auto& recurrence = source.recurrence;
  const auto recurBase = heap::recur::planDates(source).anchor();
  const QDate today = QDate::currentDate();
  const QDate base = recurBase.isValid() ? recurBase : today;
  // The first occurrence still ahead: a weekly task finished three weeks
  // late used to spawn a copy that was already overdue.
  // A plain monthly rule keeps the day of the date it starts from, so the
  // 31st became the 28th after February for good (IDIOT-CAL-5). The copy
  // carries the day as the parser writes it, "every:month:31" (and
  // "every:2:month:31" for one every two months).
  const QString seriesRule = heap::recur::seriesRule(recurrence, recurBase);
  const QDate next = heap::recur::nextOccurrenceAfter(seriesRule, base, today);
  const int srcRow = tasks.indexOfId(taskId);
  const auto done = heap::board::doneColumnIds(statuses);
  // Fresh unique id (strip any prior "-rN" suffix) so upsert inserts a new
  // row rather than overwriting the just-completed one.
  QString stem = taskId;
  static const QRegularExpression kRSuffix(QStringLiteral("-r\\d+$"));
  stem.remove(kRSuffix);
  // Done → In Progress → Done again is one completion, not two: when the
  // series already holds an open copy on that date, none is spawned.
  const QString successor = srcRow < 0 ? QString() : tasks.items().at(srcRow).local.nextOccurrenceId;
  bool alreadySpawned = !successor.isEmpty() && tasks.indexOfId(successor) >= 0;
  const QRegularExpression series(QStringLiteral("^%1(-r\\d+)?$").arg(QRegularExpression::escape(stem)));
  for(const Task& other : tasks.items()) {
    if(alreadySpawned) {
      break;
    }
    if(other.id == taskId || other.archived || done.contains(other.status) ||
       (other.recurrence != recurrence && other.recurrence != seriesRule) || !series.match(other.id).hasMatch()) {
      continue;
    }
    const QDateTime otherDue = heap::local::effectiveDueAt(other);
    QDate otherDate;
    if(otherDue.isValid()) {
      otherDate = otherDue.date();
    } else if(other.scheduledAt.isValid()) {
      otherDate = other.scheduledAt.date();
    } else if(other.local.reminder) {
      otherDate = other.local.remindAt.date();
    }
    if(otherDate == next) {
      alreadySpawned = true;
      break;
    }
  }
  const QString nextColumn = heap::board::firstOpenColumn(statuses);
  if(next.isValid() && srcRow >= 0 && !alreadySpawned && !nextColumn.isEmpty()) {
    Task copy = heap::recur::nextPlan(tasks.items().at(srcRow), base.daysTo(next));
    // A completed copy may have been moved to another workspace. Reserve
    // its id there too, as we do for ordinary new tasks.
    const QString prefix = stem + QStringLiteral("-r");
    QSet<QString> reserved;
    for(const auto& profile : std::as_const(m_profiles)) {
      if(profile.id != owner) {
        for(const auto& existing : profile.id == m_activeProfileId ? m_tasks.items() : profile.tasks) {
          if(existing.id.startsWith(prefix)) {
            reserved.insert(existing.id);
          }
        }
      }
    }
    QString newId = prefix + QLatin1Char('1');
    for(int n = 2; tasks.indexOfId(newId) >= 0 || reserved.contains(newId); ++n) {
      newId = prefix + QString::number(n);
    }
    copy.id = newId;
    copy.status = nextColumn;
    bool hasTail = false;
    double tail = 0;
    for(const auto& other : tasks.items()) {
      if(other.status == copy.status && (!hasTail || other.rank > tail)) {
        tail = other.rank;
        hasTail = true;
      }
    }
    copy.rank = heap::board::between(tail, 0.0, hasTail, false);
    copy.statusChangedAt = QDateTime::currentDateTime();
    copy.recurrence = seriesRule;
    Task previous = tasks.items().at(srcRow);
    previous.local.nextOccurrenceId = newId;
    tasks.upsert(previous);
    tasks.upsert(copy);
    // The day as everywhere else ("tomorrow, Tue, Oct 13"), not an ISO
    // date and the copy's "-r1" id (A2-19); the copy is planned, not due.
    return copy.scheduledAt.isValid() ? copy.scheduledAt.date() : next;
  }
  return {};
}

void AppController::noteStatusMoves(int first, int last) {
  bool moved = false;
  for(int r = qMax(0, first); r <= last && r < m_tasks.items().size(); ++r) {
    const Task& t = m_tasks.items().at(r);
    const auto it = m_knownStatus.find(t.id);
    if(it == m_knownStatus.end()) {
      m_knownStatus.insert(t.id, t.status);
      continue;
    }
    if(*it == t.status) {
      continue;
    }
    m_statusLog.append({.taskId = t.id,
                        .from = *it,
                        .to = t.status,
                        .at = t.statusChangedAt.isValid() ? t.statusChangedAt : QDateTime::currentDateTime()});
    *it = t.status;
    moved = true;
  }
  if(moved) {
    // A recap looks back one week; a quarter of a year is plenty.
    trimStatusHistory(m_statusLog);
    scheduleSave();
  }
}

void AppController::moveTask(const QString& id, const QString& newStatus) {
  moveTaskRanked(id, newStatus, std::nullopt);
}

QString AppController::doneColumn() const {
  return completionColumn(m_statuses);
}

int AppController::unfinishedSteps(const QString& taskId) const {
  return openSteps(m_tasks, m_tasks.indexOfId(taskId));
}

QVariantMap AppController::toggleDone(const QStringList& ids) {
  QVariantMap out{{QStringLiteral("count"), 0}};
  QStringList present;
  QSet<QString> seen;
  bool allDone = true;
  for(const QString& id : ids) {
    const int row = m_tasks.indexOfId(id);
    if(row < 0 || seen.contains(id)) {
      continue;
    }
    seen.insert(id);
    present << id;
    allDone = allDone && statusCategory(m_tasks.items().at(row).status) == QStringLiteral("done");
  }
  if(present.isEmpty()) {
    return out;
  }
  const QString doneCol = doneColumn();
  if(!allDone && doneCol.isEmpty()) {
    out[QStringLiteral("error")] = QStringLiteral("noDoneColumn");
    emit doneColumnMissing();
    return out;
  }
  // Where a task goes back to when it has no column of its own to return
  // to: the first "to do" stage, else the first column that is not done.
  const QString backTo = heap::board::firstOpenColumn(m_statuses);

  int moved = 0;
  int unchecked = 0;
  bool localOnly = false;
  bool tracked = false;
  QString lastTarget;
  QString lastMoved;
  m_heldRecursNote.clear();
  {
    const UndoScope scope(this, allDone ? tr_(QStringLiteral("task.reopenUndone")) : tr_(QStringLiteral("task.doneUndone")));
    for(const QString& id : present) {
      const int row = m_tasks.indexOfId(id);
      if(row < 0) {
        continue;  // a recurrence spawn reordered nothing, but stay safe
      }
      const Task t = m_tasks.items().at(row);
      const bool isDone = statusCategory(t.status) == QStringLiteral("done");
      QString target;
      if(allDone) {
        target = t.local.doneFrom;
        if(target.isEmpty() || statusIndexOf(target) < 0 || statusCategory(target) == QStringLiteral("done")) {
          target = backTo;
        }
        if(target.isEmpty()) {
          continue;
        }
      } else if(!isDone) {
        target = doneCol;
      } else {
        continue;
      }
      const int unfinished = allDone ? 0 : unfinishedSteps(id);
      m_moveToastHeld = true;
      moveTask(id, target);
      m_moveToastHeld = false;
      const int after = m_tasks.indexOfId(id);
      if(after < 0 || m_tasks.items().at(after).status != target) {
        continue;
      }
      // Rejected moves must not change the return column or count towards
      // the completion message. Preserve the fields updated by moveTask.
      Task updated = m_tasks.items().at(after);
      updated.local.doneFrom = allDone ? QString() : t.status;
      m_tasks.upsert(updated);
      unchecked += unfinished;
      tracked |= !t.externalProvider.isEmpty();
      localOnly |= !t.externalProvider.isEmpty() && (isReviewItem(t) || !trackerWriteEnabled(t.externalProvider));
      lastTarget = target;
      lastMoved = id;
      ++moved;
    }
  }
  out[QStringLiteral("count")] = moved;
  out[QStringLiteral("reopened")] = allDone;
  out[QStringLiteral("unchecked")] = unchecked;
  out[QStringLiteral("localOnly")] = localOnly;
  if(moved == 0) {
    m_heldRecursNote.clear();
    return out;
  }
  const auto columnName = [this](const QString& id) {
    const int i = statusIndexOf(id);
    return i < 0 ? id : m_statuses[i].toMap().value(QStringLiteral("name")).toString();
  };
  QString msg;
  const int lastRow = m_tasks.indexOfId(lastMoved);
  if(moved == 1 && lastRow >= 0 && m_tasks.items().at(lastRow).local.reminder) {
    msg = tr_(allDone ? QStringLiteral("notify.selfReopened") : QStringLiteral("notify.selfDone"));
  } else if(allDone) {
    msg = moved == 1 ? tr_(QStringLiteral("task.reopened.one")).arg(displayKey(lastMoved), columnName(lastTarget))
                     : tr_(QStringLiteral("task.reopened.many")).arg(moved);
  } else {
    msg = moved == 1 ? tr_(QStringLiteral("task.done.one")).arg(displayKey(lastMoved)) : tr_(QStringLiteral("task.done.many")).arg(moved);
  }
  if(tracked) {
    // At this point only the local move is known to have succeeded.
    if(moved == 1) {
      msg += tr_(QStringLiteral("task.done.tracked"));
    } else {
      msg = tr_(allDone ? QStringLiteral("task.reopened.manyTracked") : QStringLiteral("task.done.manyTracked")).arg(moved);
    }
  }
  if(unchecked > 0) {
    msg += tr_(QStringLiteral("task.done.unchecked")).arg(unchecked);
  }
  if(!m_heldRecursNote.isEmpty()) {
    msg += QStringLiteral(" · ") + m_heldRecursNote;
  }
  m_heldRecursNote.clear();
  emit undoableToast(msg, 5);
  return out;
}

void AppController::syncNoteChecklistsForTask(const QString& taskId, bool done) {
  if(taskId.isEmpty()) {
    return;
  }
  const int row = m_tasks.indexOfId(taskId);
  const auto tokens = row >= 0 ? checklistKeys(m_tasks.items().at(row), m_tasks.items()) : QStringList{taskId};

  const QScopedValueRollback<bool> appUndo(m_noteAppHistory, true);
  const QVector<Note> notes = m_notes.items();
  for(const Note& n : notes) {
    const auto body = checkedNoteBody(n, tokens, done);
    if(body != n.body) {
      setNoteBody(n.id, body);
    }
  }
}

void AppController::moveTaskRanked(const QString& id, const QString& newStatus, std::optional<double> rank) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  const Task t = m_tasks.items().at(row);
  if(t.status == newStatus) {
    return;
  }
  if(!canTransitionStatus(id, newStatus)) {
    return;
  }
  QString statusName = newStatus;
  for(const auto& v : m_statuses) {
    const QVariantMap m = v.toMap();
    if(m.value("id").toString() == newStatus) {
      statusName = m.value("name").toString();
      break;
    }
  }
  const QString taskId = t.id;
  const QString prevStatus = t.status;
  // Placed after the guards so a rejected or no-op move records nothing. It
  // covers the recurrence spawn and the focus block below too, which the old
  // hand-written undo did not.
  if((statusCategory(newStatus) == QLatin1String("done")) != (statusCategory(prevStatus) == QLatin1String("done"))) {
    emit aboutToChangeActiveNote();
    syncActiveNoteBody();
  }
  const UndoScope scope(this, tr_("task.moveUndone").arg(taskId));
  // Capture before any upsert can invalidate the `t` reference (HEAP-77).
  const QString recurrence = t.recurrence;
  m_tasks.setStatus(id, newStatus, {}, rank);
  completionSoundOnMove_(prevStatus, newStatus);

  // Mirror the change back to the linked tracker issue (e.g. moving to Done
  // closes the GitHub issue / transitions the Jira issue). Routed to whichever
  // provider owns the task. No-op for locally-created, unlinked tasks.
  // An issue pulled from an "assigned to me" endpoint belongs to some other
  // repo, but the push path is built from the configured one — the PATCH would
  // land on a different issue that happens to share the number. Its own repo is
  // known, but writing back through it is HEAP-155's problem; skip it here.
  pushStatusToTracker(taskId, newStatus);

  // Re-evaluate blocked-stuck set (the task may have left "blocked").
  if(m_blockedStuckIds.remove(id)) {
    m_tasks.setBlockedStuckIds(m_blockedStuckIds);
    emit blockedStuckChanged();
  }

  // A focus block when the card enters a "doing" column (In Progress, or any
  // column marked so), and the future ones dropped when it leaves one — for
  // Done, and equally for a card put back in To Do.
  focusBlockOnStatusChange(taskId, prevStatus, newStatus);
  // Any column of the Done kind finishes the task, not only the one whose id
  // is "done" (IDIOT-CAL-4): a "Shipped" column ended a weekly series.
  const bool finished = statusCategory(newStatus) == QStringLiteral("done");
  const bool wasFinished = statusCategory(prevStatus) == QStringLiteral("done");
  if(finished) {
    dropFutureFocusBlocks(taskId);
    // A finished task tracks no more time (IDIOT-CAL-6).
    m_tasks.stopTiming(taskId);
  }
  if(finished != wasFinished) {
    syncNoteChecklistsForTask(taskId, finished);
    if(finished && (!t.links.isEmpty() || t.externalProvider == QLatin1String("jira"))) {
      emit dependencyCompleted(taskId);
    }
  }

  // Recurring task completed → spawn the next occurrence (HEAP-77).
  QString recursNote;
  if(finished && !wasFinished && !recurrence.isEmpty()) {
    const auto next = spawnNext(m_tasks, m_statuses, t, m_activeProfileId);
    if(next.isValid()) {
      recursNote = tr_("task.recurs").arg(dayWords_(next));
    }
  }

  // One toast: the move toast used to replace the recurrence one at once.
  if(m_bulkMoveDepth == 0 && !m_moveToastHeld) {
    const QString moved = tr_("task.moved").arg(displayKey(taskId), statusName);
    emit undoableToast(recursNote.isEmpty() ? moved : moved + QStringLiteral(" · ") + recursNote, 5);
  } else if(!recursNote.isEmpty() && m_moveToastHeld) {
    // toggleDone says it in its own toast (A2-18): a toast of its own here
    // was replaced at once by "Done".
    m_heldRecursNote = recursNote;
  } else if(!recursNote.isEmpty()) {
    emit toast(recursNote);
  }
  scheduleSave();
}

// CLI and desktop reminders are addressed to the profile that created them.
// Never swap the live models to get at a background task: the switch evicts
// the open document, selection, and any pending navigation in the window.
QVariantMap AppController::completeTaskInProfile(const QString& profileId, const QString& taskId) {
  const auto reject = [](const QString& code) {
    return QVariantMap{{"count", 0}, {"error", code}};
  };
  const int index = profileIndexOf(profileId);
  if(index < 0 || taskId.isEmpty()) {
    return reject(QStringLiteral("notFound"));
  }
  const bool active = profileId == m_activeProfileId;
  const auto& original = m_profiles.at(index);
  const auto& items = active ? m_tasks.items() : original.tasks;
  const auto& statuses = active ? m_statuses : original.statuses;
  const auto found = std::ranges::find(items, taskId, &Task::id);
  if(found == items.cend() || found->archived) {
    return reject(QStringLiteral("notFound"));
  }
  const Task& before = *found;
  if(heap::board::doneColumnIds(statuses).contains(before.status)) {
    return {{"count", 0}, {"alreadyDone", true}};
  }
  const auto destination = completionColumn(statuses);
  if(destination.isEmpty()) {
    return reject(QStringLiteral("noDoneColumn"));
  }
  if(active) {
    return toggleDone({taskId});
  }

  // The background operation is local. It cannot confirm a workflow
  // transition on behalf of an account that isn't in the foreground.
  if(isReviewItem(before) && !reviewCardsMovable(before.externalProvider)) {
    return reject(QStringLiteral("fixedReview"));
  }
  const bool tracked = !before.externalProvider.isEmpty() && !isReviewItem(before);
  const bool writable = tracked && trackerWriteEnabled(before.externalProvider);
  if(writable && (before.externalMeta.goneUpstream || before.externalMeta.outOfScope)) {
    return reject(QStringLiteral("readOnly"));
  }

  const auto now = QDateTime::currentDateTime();
  const auto blocks = futureFocusBlocks(profileId, taskId);
  const int row = static_cast<int>(found - items.cbegin());
  TaskModel tasks;
  tasks.reset(items);
  const int unfinished = openSteps(tasks, row);
  tasks.setStatus(taskId, destination, now);
  tasks.stopTiming(taskId);
  Task after = tasks.items().at(row);
  after.local.doneFrom = before.status;
  if(tracked) {
    auto& remote = after.externalMeta;
    remote.pushQueued = false;
    if(writable || !remote.unsyncedStatus.isEmpty()) {
      remote.unsyncedStatus = remote.column == destination ? QString() : destination;
    }
  }
  for(const auto& block : blocks) {
    if(after.scheduledHasTime && after.scheduledAt == QDateTime(block.date, heap::cal::hourToTime(block.start))) {
      after.scheduledAt = {};
      after.scheduledMinutes = 0;
      after.scheduledHasTime = false;
    }
  }
  tasks.upsert(after);
  if(!before.recurrence.isEmpty()) {
    spawnNext(tasks, statuses, before, profileId);
  }

  heap::undo::Entry undo;
  undo.serial = ++m_undoSerialCounter;
  undo.label = tr_(QStringLiteral("task.doneUndone"));
  undo.at = now;
  undo.tasks = heap::undo::diff(items, tasks.items(), [](const Task& t) {
    return t.id;
  });
  // Replacing the inactive profile's tasks invalidates references into the old list.
  const auto from = before.status;
  const auto keys = checklistKeys(before, tasks.items());
  auto& profile = m_profiles[index];
  profile.tasks = tasks.items();
  profile.statusLog.append({.taskId = taskId, .from = from, .to = destination, .at = now});
  trimStatusHistory(profile.statusLog);

  for(int n = 0; n < profile.notes.size(); ++n) {
    const auto& note = profile.notes.at(n);
    const auto body = checkedNoteBody(note, keys, true);
    if(body == note.body) {
      continue;
    }
    auto updated = note;
    updated.body = body;
    updated.updated = now;
    undo.notes.append({note.id, n, n, true, true, note, updated});
    if(note.id == profile.activeNoteId) {
      profile.notesState = body;
    }
    profile.notes[n] = std::move(updated);
  }

  if(!blocks.isEmpty()) {
    const auto events = m_events.items();
    for(const auto& block : blocks) {
      m_events.removeById(block.id);
    }
    undo.events = heap::undo::diff(events, m_events.items(), [](const CalEvent& event) {
      return event.id;
    });
  }
  m_parkedUndo[profileId].push(std::move(undo));
  scheduleSave();
  emit profilesChanged();
  return {{"count", 1}, {"reopened", false}, {"unchecked", unfinished}, {"localOnly", tracked}};
}

void AppController::remindNextWorkday(const QString& notificationId, const QDateTime& now) {
  const auto [kind, ref] = heap::notify::parseRoutingId(notificationId);
  const ReminderTask target = reminderTask(ref);
  const int index = profileIndexOf(target.profileId);
  if(kind != QLatin1String("selfRemind") || index < 0 || !target.task.local.reminder || target.task.archived) {
    emit toast(tr_("remind.stale"), QStringLiteral("warning"));
    return;
  }
  const auto at = heap::capture::nextWorkdayStart(now, workHours());
  auto moved = target.task;
  moved.local.remindAt = at;
  moved.local.remindLead = -1;
  QString message = tr_("notify.selfRemindMoved").arg(dayWords_(at.date()), heap::text::formatTime(at.time(), twelveHourClock()));
  const auto label = tr_("undo.remind").arg(moved.id);
  if(target.profileId == m_activeProfileId) {
    const UndoScope scope(this, label);
    m_tasks.upsert(moved);
  } else {
    auto& profile = m_profiles[index];
    const auto& tasks = std::as_const(profile.tasks);
    const auto it = std::ranges::find(tasks, moved.id, &Task::id);
    if(it == tasks.cend()) {
      return;
    }
    const auto row = static_cast<int>(it - tasks.cbegin());
    message.prepend(profile.name + QStringLiteral(" · "));
    if(target.task != moved) {
      heap::undo::Entry undo;
      undo.serial = ++m_undoSerialCounter;
      undo.label = label;
      undo.at = now;
      undo.tasks.append({moved.id, row, row, true, true, target.task, moved});
      profile.tasks[row] = moved;
      m_parkedUndo[target.profileId].push(std::move(undo));
      emit profilesChanged();
    }
  }
  scheduleSave();
  if(m_notifier) {
    m_notifier->dismiss(notificationId);
  }
  emit toast(message);
}
