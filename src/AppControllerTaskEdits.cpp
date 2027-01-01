// Quick task edits that do not need the editor: priority and labels, on one
// card or on the whole selection (audit TASKS-32 / UX-26). Kept out of
// AppController.cpp, which is long enough; these are ordinary members.

#include "AppController.h"

#include "board/ColumnCategory.h"
#include "local/Effective.h"
#include "query/TaskQuery.h"

#include <QRegularExpression>

namespace {

bool validPriority(const QString& p) {
  static const QRegularExpression kPriority(QStringLiteral("^P[0-3]$"));
  return kPriority.match(p).hasMatch();
}

}  // namespace

bool AppController::setPriorityOf(const QString& id, const QString& priority) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return false;
  }
  Task t = m_tasks.items().at(row);
  if(heap::local::effectivePriority(t) == priority) {
    return false;
  }
  heap::local::setMyPriority(t, priority);  // a tracker card's is mine (APP-238)
  m_tasks.upsert(t);
  return true;
}

// The text editor owns precisely the fields it changed. Reusing an entire
// task snapshot here could overwrite a new schedule or tracker metadata.
// If another writer got to the same field first, retain the draft separately.
QVariantMap AppController::saveTaskDocumentText(const QString& profileId, const QString& id, const QVariantMap& edit) {
  if(profileId.isEmpty() || profileId != m_activeProfileId || id.isEmpty()) {
    return {};
  }
  const bool titleEdited = edit.contains("title");
  const bool descriptionEdited = edit.contains("description");
  const bool notesEdited = edit.contains("notes");
  if((!titleEdited && !descriptionEdited && !notesEdited) || (descriptionEdited && !edit.contains("beforeDescription")) ||
     (notesEdited && !edit.contains("beforeNotes")) ||
     (titleEdited && (!edit.contains("beforeTitle") || edit.value("title").toString().trimmed().isEmpty()))) {
    return {};
  }
  const int row = m_tasks.indexOfId(id);
  Task task = row >= 0 ? m_tasks.items().at(row) : Task();
  const bool sameTarget = row >= 0 && task.externalProvider == edit.value("provider").toString() &&
                          task.externalUrl == edit.value("url").toString() && externalKeyOf(task) == edit.value("externalKey").toString();
  // Deleting from Notes is conditional on the exact text the reader saw.
  // A stale delete must not erase a later edit or create an empty recovery note.
  const bool removeNotes = edit.value("removeNotes").toBool();
  if(removeNotes && (!sameTarget || titleEdited || descriptionEdited || !notesEdited || !edit.value("notes").toString().isEmpty() ||
                     task.local.notes.trimmed().isEmpty() || task.local.notes != edit.value("beforeNotes").toString())) {
    return {{"stale", true}};
  }
  // A concurrent edit of one field must not displace a clean edit of
  // another. Tracker descriptions go through the separate review flow.
  QStringList conflicts;
  bool changed = false;
  const auto apply = [&](const QString& name, const QString& before, QString& field, bool writable) {
    const QString value = edit.value(name).toString();
    if(!sameTarget || !writable || (value != field && field != edit.value(before).toString())) {
      conflicts.append(name == QLatin1String("title") ? QStringLiteral("# ") + value : value);
    } else if(value != field) {
      field = value;
      changed = true;
    }
  };
  if(titleEdited) {
    apply("title", "beforeTitle", task.title, true);
  }
  if(descriptionEdited) {
    apply("description", "beforeDescription", task.desc, task.externalProvider.isEmpty());
  }
  if(notesEdited) {
    apply("notes", "beforeNotes", task.local.notes, true);
  }
  if(changed) {
    const UndoScope scope(this, tr_(removeNotes ? "notes.taskNoteRestored" : "task.editUndone").arg(displayKey(id)));
    m_tasks.upsert(task);
    scheduleSave();
    if(removeNotes) {
      emit undoableToast(tr_("notes.taskNoteDeleted").arg(displayKey(id)), 8);
    }
  }
  if(conflicts.isEmpty()) {
    return {{"saved", true}};
  }

  const QString key = edit.value("externalKey").toString();
  const QString caption = tr_("task.recoveredEdit").arg(key.isEmpty() ? id : key);
  const QString contents = conflicts.join(QStringLiteral("\n\n---\n\n"));
  const QString noteId = storeTextNote(caption, contents, false);
  const int note = m_notes.indexOfId(noteId);
  if(note < 0) {
    return {};
  }
  const QString actual = m_notes.items().at(note).title;
  emit toast(tr_("task.recoveryCopy").arg(actual), QStringLiteral("warning"));
  return {{"recovered", actual}};
}

void AppController::setTaskPriority(const QString& taskId, const QString& priority) {
  if(!validPriority(priority)) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(taskId)));
  if(setPriorityOf(taskId, priority)) {
    emit undoableToast(tr_("task.moved").arg(displayKey(taskId), priority), 5);
    scheduleSave();
  }
}

void AppController::setSelectedTasksPriority(const QString& priority) {
  pruneSelectionToFilter_();
  if(!validPriority(priority) || m_selectedTaskIdsList.isEmpty()) {
    return;
  }
  const auto selected = m_selectedTaskIdsList;
  UndoScope scope(this, tr_("undo.bulkEdit").arg(selected.size()));
  int n = 0;
  for(const QString& id : selected) {
    n += setPriorityOf(id, priority) ? 1 : 0;
  }
  if(n > 0) {
    scope.setLabel(tr_("undo.bulkEdit").arg(n));
    emit undoableToast(tr_("task.bulkPriority").arg(n).arg(priority), 5);
    scheduleSave();
  }
}

void AppController::setSelectedTasksLabel(const QString& label, bool present) {
  pruneSelectionToFilter_();
  const QString name = label.trimmed().remove(QRegularExpression(QStringLiteral("^#+")));
  if(name.isEmpty() || m_selectedTaskIdsList.isEmpty()) {
    return;
  }
  // Matching a saved filter can change as a label is edited. Work on the
  // original addresses even if a changed task leaves the selection.
  const auto selected = m_selectedTaskIdsList;
  UndoScope scope(this, tr_("undo.bulkEdit").arg(selected.size()));
  QString color;
  if(present) {
    // Resolve a reused label's colour once for the entire selection.
    for(const Task& other : m_tasks.items()) {
      for(const Label& existing : other.labels) {
        if(existing.id.compare(name, Qt::CaseInsensitive) == 0 && !existing.color.isEmpty()) {
          color = existing.color;
          break;
        }
      }
      if(!color.isEmpty()) {
        break;
      }
    }
  }
  int n = 0;
  for(const QString& id : selected) {
    const int row = m_tasks.indexOfId(id);
    if(row < 0) {
      continue;
    }
    Task t = m_tasks.items().at(row);
    int at = -1;
    for(int i = 0; i < t.labels.size(); ++i) {
      if(t.labels.at(i).id.compare(name, Qt::CaseInsensitive) == 0) {
        at = i;
        break;
      }
    }
    if(present && at < 0) {
      t.labels.append(Label{name, color});
    } else if(!present && at >= 0) {
      t.labels.removeAt(at);
    } else {
      continue;
    }
    m_tasks.upsert(t);
    ++n;
  }
  if(n > 0) {
    scope.setLabel(tr_("undo.bulkEdit").arg(n));
    emit undoableToast(tr_(present ? "task.bulkLabel" : "task.bulkUnlabel").arg(n).arg(name), 5);
    scheduleSave();
  }
}

bool AppController::passesFilter_(
    int row, const heap::query::TaskQuery& q, const QStringList& priorities, bool showArchived, bool hideDone) const {
  const Task& t = m_tasks.items().at(row);
  if((t.archived && !showArchived && !q.asksArchived()) || (hideDone && q.isDone(t))) {
    return false;
  }
  if(!priorities.isEmpty() && !priorities.contains(heap::local::effectivePriority(t), Qt::CaseInsensitive)) {
    return false;
  }
  const QString free = q.freeText();
  if(!heap::query::textMatches(m_tasks.searchTextAt(row), free)) {
    return false;
  }
  return !q.isQuery() || q.matches(t, m_tasks.searchTextAt(row));
}

QVariantMap AppController::filteredCounts(
    const QString& search, const QStringList& priorities, bool showArchived, bool hideDone, const QVariant&) const {
  const heap::query::TaskQuery q = compileTaskQuery_(search);
  const auto stages = heap::board::columnStages(m_statuses);
  int total = 0;
  int done = 0;
  int active = 0;
  int blocked = 0;
  int review = 0;
  for(int row = 0; row < m_tasks.rowCount(); ++row) {
    if(!passesFilter_(row, q, priorities, showArchived, hideDone)) {
      continue;
    }
    const Task& t = m_tasks.items().at(row);
    ++total;
    const auto stage = heap::board::stageFor(stages, t.status);
    done += q.isDone(t) ? 1 : 0;
    active += (stage.doing || stage.category == QLatin1String("half")) ? 1 : 0;
    blocked += stage.category == QLatin1String("blocked") ? 1 : 0;
    review += stage.category == QLatin1String("review") ? 1 : 0;
  }
  return {{QStringLiteral("total"), total},
          {QStringLiteral("done"), done},
          {QStringLiteral("active"), active},
          {QStringLiteral("blocked"), blocked},
          {QStringLiteral("review"), review}};
}

bool AppController::taskInCurrentFilter(const QString& id) const {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return false;
  }
  const SelectionFilter& f = m_selectionFilter;
  const heap::query::TaskQuery q = compileTaskQuery_(f.search);
  return passesFilter_(row, q, f.priorities, f.showArchived, f.hideDone);
}

void AppController::setSelectionFilter(const QString& search, const QStringList& priorities, bool showArchived, bool hideDone) {
  m_selectionFilter = {search, priorities, showArchived, hideDone};
  pruneSelectionToFilter_();
}

bool AppController::canSelectForEdit_() {
  if(m_selectionFilter.search.isEmpty()) {
    return true;
  }
  const auto issues = searchProblems(m_selectionFilter.search);
  if(issues.isEmpty()) {
    return true;
  }
  clearSelection();
  emit toast(tr_("selection.invalidFilter").arg(issues.first()), QStringLiteral("warning"));
  return false;
}

void AppController::pruneSelectionToFilter_() {
  if(m_selectedTaskIds.isEmpty()) {
    return;
  }
  const SelectionFilter& f = m_selectionFilter;
  const heap::query::TaskQuery q = compileTaskQuery_(f.search);
  // A partial filter can preview the valid clauses while typing. A bulk
  // command must never inherit the widened preview as its target.
  if(!q.unknownClauses().isEmpty()) {
    clearSelection();
    return;
  }
  QSet<QString> kept;
  for(const QString& id : std::as_const(m_selectedTaskIds)) {
    const int row = m_tasks.indexOfId(id);
    if(row >= 0 && passesFilter_(row, q, f.priorities, f.showArchived, f.hideDone)) {
      kept.insert(id);
    }
  }
  if(kept.size() == m_selectedTaskIds.size()) {
    return;
  }
  m_selectedTaskIds = kept;
  rebuildSelectionList_();
  emit selectedTaskIdsChanged();
}
