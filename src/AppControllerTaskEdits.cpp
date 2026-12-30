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
  const bool textEdited = edit.contains("text");
  if((!titleEdited && !textEdited) || (textEdited && !edit.contains("beforeText")) ||
     (titleEdited && (!edit.contains("beforeTitle") || edit.value("title").toString().trimmed().isEmpty()))) {
    return {};
  }
  const int row = m_tasks.indexOfId(id);
  const QString title = edit.value("title").toString();
  const QString text = edit.value("text").toString();
  if(row >= 0) {
    Task task = m_tasks.items().at(row);
    QString& body = task.externalProvider.isEmpty() ? task.desc : task.local.notes;
    const bool sameTarget = task.externalProvider == edit.value("provider").toString() &&
                            task.externalUrl == edit.value("url").toString() && externalKeyOf(task) == edit.value("externalKey").toString();
    const bool titleMatches = !titleEdited || title == task.title || task.title == edit.value("beforeTitle").toString();
    const bool textMatches = !textEdited || text == body || body == edit.value("beforeText").toString();
    if(sameTarget && titleMatches && textMatches) {
      if((textEdited && text != body) || (titleEdited && title != task.title)) {
        const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
        if(textEdited) {
          body = text;
        }
        if(titleEdited) {
          task.title = title;
        }
        m_tasks.upsert(task);
        scheduleSave();
      }
      return {{"saved", true}};
    }
  }

  const QString key = edit.value("externalKey").toString();
  const QString caption = tr_("task.recoveredEdit").arg(key.isEmpty() ? id : key);
  const QString contents = titleEdited ? QStringLiteral("# ") + title + QStringLiteral("\n\n") + text : text;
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
  const UndoScope scope(this, tr_("task.editUndone").arg(taskId));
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
