// The task's local layer as the UI works it (ADR 0001; APP-236…241, 246,
// 251): my priority and due over the tracker's, the notepad, the checklist,
// my tags, links drawn by hand, the comment draft, estimates and timer
// sessions. Nothing here reaches a tracker — no push, no comment, no worklog —
// and no sync path writes any of it. Kept out of AppController.cpp.

#include "AppController.h"

#include "board/Rank.h"
#include "integrations/SmartChecklist.h"
#include "integrations/TrackerConnections.h"
#include "integrations/TrackerEstimate.h"
#include "integrations/TrackerMerge.h"
#include "local/Checklist.h"
#include "local/Effective.h"
#include "local/IssueIndex.h"
#include "local/SessionLog.h"
#include "local/Sessions.h"
#include "notes/NoteId.h"
#include "plan/Dependencies.h"
#include "query/TaskQuery.h"
#include "recur/FreshTask.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QMap>
#include <QMimeData>
#include <QSet>
#include <QTextDocument>
#include <QUuid>

#include <algorithm>

namespace cl = heap::local::checklist;

namespace {

QString statusNameIn(const QVariantList& statuses, const QString& id) {
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("id")).toString() == id) {
      return m.value(QStringLiteral("name")).toString();
    }
  }
  return id;
}

int itemIndex(const QVector<LocalCheckItem>& items, const QString& itemId) {
  for(int i = 0; i < items.size(); ++i) {
    if(items.at(i).id == itemId) {
      return i;
    }
  }
  return -1;
}

QString tagId(const QString& raw) {
  QString s = raw.trimmed();
  while(s.startsWith(QLatin1Char('#'))) {
    s.remove(0, 1);
  }
  return s.trimmed();
}

bool looksLikeUrl(const QString& s) {
  return s.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive) || s.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive);
}

}  // namespace

// ── APP-238: my priority and due ──

QVariantMap AppController::trackerValues(const QString& id) const {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const Task& t = m_tasks.items().at(row);
  const TaskLocal& l = t.local;
  return {
      {QStringLiteral("isTicket"), !t.externalId.isEmpty()},
      {QStringLiteral("trackerPriority"), t.priority},
      {QStringLiteral("trackerDueAt"), t.dueAt},
      {QStringLiteral("trackerDueHasTime"), t.dueHasTime},
      {QStringLiteral("myPriority"), l.myPriority},
      {QStringLiteral("myDueAt"), l.myDueAt},
      {QStringLiteral("myDueHasTime"), l.myDueHasTime},
      {QStringLiteral("priorityChanged"), !l.myPriority.isEmpty() && l.myPriorityBase != t.priority},
      {QStringLiteral("dueChanged"), l.myDueAt.isValid() && l.myDueBase != t.dueAt},
  };
}

void AppController::resetToTracker(const QString& id, const QString& field) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  Task t = m_tasks.items().at(row);
  const bool priority = field.isEmpty() || field == QStringLiteral("priority");
  const bool due = field.isEmpty() || field == QStringLiteral("due");
  const TaskLocal before = t.local;
  if(priority) {
    t.local.myPriority.clear();
    t.local.myPriorityBase.clear();
  }
  if(due) {
    t.local.myDueAt = QDateTime();
    t.local.myDueHasTime = false;
    t.local.myDueBase = QDateTime();
  }
  if(t.local == before) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  m_tasks.upsert(t);
  scheduleSave();
}

void AppController::acknowledgeTrackerChange(const QString& id) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  Task t = m_tasks.items().at(row);
  const TaskLocal before = t.local;
  if(!t.local.myPriority.isEmpty()) {
    t.local.myPriorityBase = t.priority;
  }
  if(t.local.myDueAt.isValid()) {
    t.local.myDueBase = t.dueAt;
  }
  if(t.local == before) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  m_tasks.upsert(t);
  scheduleSave();
}

// ── APP-237: the notepad as a note ──

QString AppController::copyTaskNotesToNote(const QString& id) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const Task& t = m_tasks.items().at(row);
  if(t.local.notes.trimmed().isEmpty()) {
    return {};
  }
  const QString key = externalKeyOf(t).isEmpty() ? t.id : externalKeyOf(t);
  const QString stem = key + QStringLiteral(": ") + t.title.left(60).trimmed();
  QString title = stem;
  for(int n = 2;; ++n) {
    const bool taken = std::any_of(m_notes.items().cbegin(), m_notes.items().cend(), [&](const Note& x) {
      return x.title.compare(title, Qt::CaseInsensitive) == 0;
    });
    if(!taken) {
      break;
    }
    title = stem + QStringLiteral(" (%1)").arg(n);
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  Note n;
  n.id = heap::notes::unusedNoteId(m_notes.items());
  n.title = title;
  n.created = QDateTime::currentDateTime();
  n.updated = n.created;
  // The task's id as a word: the note shows under the task's "Mentioned in".
  n.body = QStringLiteral("# %1\n\n%2\n\n---\n%3\n").arg(title, t.local.notes.trimmed(), tr_("local.notesFrom").arg(t.id));
  m_notes.upsert(n);
  scheduleSave();
  emit toast(tr_("local.notesCopied").arg(title));
  // Titles can contain link syntax (e.g. "Auth #181") or a folder path.
  emit openNoteRequested(n.id);
  return title;
}

// ── APP-236: the checklist ──

void AppController::editChecklist_(const QString& id, const std::function<void(QVector<LocalCheckItem>&)>& edit) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  Task t = m_tasks.items().at(row);
  QVector<LocalCheckItem> items = t.local.checklist;
  edit(items);
  if(items == t.local.checklist) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  t.local.checklist = items;
  m_tasks.upsert(t);
  scheduleSave();
}

QVariantList AppController::taskChecklist(const QString& id, const QString& profileId) const {
  QVariantList out;
  const bool own = profileId.isEmpty() || profileId == m_activeProfileId;
  const int profile = own ? -1 : profileIndexOf(profileId);
  if(!own && profile < 0) {
    return {};
  }
  const auto& tasks = own ? m_tasks.items() : m_profiles.at(profile).tasks;
  const auto indexOf = [&](const QString& key) {
    if(own) {
      return m_tasks.indexOfId(key);
    }
    for(int i = 0; i < tasks.size(); ++i) {
      if(tasks.at(i).id == key) {
        return i;
      }
    }
    return -1;
  };
  const int row = indexOf(id);
  if(row < 0) {
    return {};
  }
  const QVector<LocalCheckItem>& items = tasks.at(row).local.checklist;
  for(int i = 0; i < items.size(); ++i) {
    const LocalCheckItem& c = items.at(i);
    out.append(QVariantMap{{QStringLiteral("id"), c.id},
                           {QStringLiteral("text"), c.text},
                           {QStringLiteral("level"), c.level},
                           {QStringLiteral("done"), c.done},
                           {QStringLiteral("autoDone"), c.autoDone},
                           {QStringLiteral("cardId"), c.cardId},
                           {QStringLiteral("cardExists"), !c.cardId.isEmpty() && indexOf(c.cardId) >= 0},
                           {QStringLiteral("hasChildren"), cl::hasChildren(items, i)}});
  }
  return out;
}

QString AppController::taskChecklistText(const QString& id) const {
  const int row = m_tasks.indexOfId(id);
  return row < 0 ? QString() : cl::serialize(m_tasks.items().at(row).local.checklist);
}

void AppController::setTaskChecklistText(const QString& id, const QString& text) {
  editChecklist_(id, [&text](QVector<LocalCheckItem>& items) {
    items = cl::parse(text, items);
  });
}

QString AppController::addChecklistItems(const QString& id, const QString& afterItemId, const QString& text, int level) {
  QString last;
  editChecklist_(id, [&](QVector<LocalCheckItem>& items) {
    int at = items.size();
    if(!afterItemId.isEmpty()) {
      const int i = itemIndex(items, afterItemId);
      if(i >= 0) {
        at = cl::subtreeEnd(items, i);
        // A new line under an item that has children goes after them, at the
        // item's own level: Enter means "the next one like this".
      }
    }
    for(const QString& raw : text.split(QLatin1Char('\n'))) {
      const cl::Line l = cl::parseLine(raw);
      if(l.text.isEmpty()) {
        continue;
      }
      LocalCheckItem c;
      c.id = cl::newId();
      c.text = l.text;
      c.level = l.level > 0 ? l.level : std::max(1, level);
      c.done = l.done;
      items.insert(at++, c);
      last = c.id;
    }
    cl::settle(items);
  });
  return last;
}

void AppController::editChecklistItem(const QString& id, const QString& itemId, const QString& text) {
  editChecklist_(id, [&](QVector<LocalCheckItem>& items) {
    const int i = itemIndex(items, itemId);
    if(i < 0) {
      return;
    }
    const QString next = text.trimmed();
    if(next.isEmpty()) {
      cl::remove(items, i);
      return;
    }
    items[i].text = next;
  });
}

void AppController::toggleChecklistItem(const QString& id, const QString& itemId) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  const QVector<LocalCheckItem>& items = m_tasks.items().at(row).local.checklist;
  const int i = itemIndex(items, itemId);
  if(i < 0) {
    return;
  }
  // An item that became a card ticks with that card's Done: the tick is a
  // Done on the card, and the item follows it (followCardDone_).
  const QString cardId = items.at(i).cardId;
  if(!cardId.isEmpty() && m_tasks.indexOfId(cardId) >= 0) {
    toggleDone({cardId});
    return;
  }
  const bool done = !items.at(i).done;
  editChecklist_(id, [&](QVector<LocalCheckItem>& xs) {
    cl::setDone(xs, itemIndex(xs, itemId), done);
  });
}

void AppController::indentChecklistItem(const QString& id, const QString& itemId, int delta) {
  editChecklist_(id, [&](QVector<LocalCheckItem>& items) {
    cl::indent(items, itemIndex(items, itemId), delta);
  });
}

bool AppController::moveChecklistItem(const QString& id, const QString& itemId, int dir) {
  bool moved = false;
  editChecklist_(id, [&](QVector<LocalCheckItem>& items) {
    moved = cl::move(items, itemIndex(items, itemId), dir) >= 0;
  });
  return moved;
}

void AppController::removeChecklistItem(const QString& id, const QString& itemId) {
  editChecklist_(id, [&](QVector<LocalCheckItem>& items) {
    cl::remove(items, itemIndex(items, itemId));
  });
}

QString AppController::repeatPersonalTask(const QString& profileId, const QString& id, const QString& title, const QVariantMap& options) {
  const int row = m_tasks.indexOfId(id);
  if(profileId != m_activeProfileId || row < 0 || title.trimmed().isEmpty()) {
    return {};
  }
  auto fresh = heap::recur::freshPlan(m_tasks.items().at(row));
  auto draft = newTaskDraft({});
  auto newId = draft.value(QStringLiteral("id")).toString();
  if(newId.isEmpty() || m_tasks.indexOfId(newId) >= 0) {
    return {};
  }
  draft[QStringLiteral("title")] = title.trimmed();
  if(options.value(QStringLiteral("description")).toBool()) {
    draft[QStringLiteral("desc")] = fresh.desc;
  }
  if(options.value(QStringLiteral("priority")).toBool()) {
    draft[QStringLiteral("priority")] = fresh.priority;
  }
  if(options.value(QStringLiteral("estimate")).toBool()) {
    draft[QStringLiteral("estimateMinutes")] = fresh.estimateMinutes;
  }
  if(draft.value(QStringLiteral("status")).toString().isEmpty()) {
    emit toast(tr_("task.noOpenColumn"), QStringLiteral("warning"));
    return {};
  }
  const UndoScope scope(this, tr_("task.createUndone").arg(newId));
  if(!saveTask(draft, false)) {
    return {};
  }
  const int created = m_tasks.indexOfId(newId);
  if(created < 0) {
    return {};
  }
  auto card = m_tasks.items().at(created);
  if(options.value(QStringLiteral("plan")).toBool()) {
    card.local.checklist = std::move(fresh.local.checklist);
  }
  if(options.value(QStringLiteral("tags")).toBool()) {
    card.labels = std::move(fresh.labels);
    card.local.tags = std::move(fresh.local.tags);
  }
  m_tasks.upsert(card);
  scheduleSave();
  emit undoableToast(tr_("task.created").arg(newId), 6);
  return newId;
}

QString AppController::checklistItemToCard(const QString& id, const QString& itemId) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  Task parent = m_tasks.items().at(row);
  QVector<LocalCheckItem>& items = parent.local.checklist;
  const int i = itemIndex(items, itemId);
  if(i < 0) {
    return {};
  }
  if(!items.at(i).cardId.isEmpty() && m_tasks.indexOfId(items.at(i).cardId) >= 0) {
    return items.at(i).cardId;
  }
  const QVariantMap draft = newTaskDraft(QString());
  Task card;
  card.id = draft.value(QStringLiteral("id")).toString();
  const UndoScope scope(this, tr_("task.createUndone").arg(card.id));
  card.title = items.at(i).text;
  card.priority = draft.value(QStringLiteral("priority")).toString();
  card.status = draft.value(QStringLiteral("status")).toString();
  if(statusIndexOf(card.status) < 0 || statusCategory(card.status) == QLatin1String("done")) {
    emit toast(tr_("task.noOpenColumn"), QStringLiteral("warning"));
    return {};
  }
  card.statusChangedAt = QDateTime::currentDateTime();
  const QVector<::Task> ordered = columnTasks(card.status, card.id);
  card.rank = heap::board::beforeFirst(ordered.isEmpty() ? 0.0 : ordered.first().rank, !ordered.isEmpty());
  // The sub-items move with it, a level up so the first of them is level 1.
  const int end = cl::subtreeEnd(items, i);
  const int base = items.at(i).level;
  for(int k = i + 1; k < end; ++k) {
    LocalCheckItem c = items.at(k);
    c.level = std::max(1, c.level - base);
    card.local.checklist.append(c);
  }
  cl::settle(card.local.checklist);
  card.local.related.append(LocalLink{cl::newId(), QStringLiteral("partOf"), parent.id, QString()});
  items.remove(i + 1, end - i - 1);
  items[i].cardId = card.id;
  items[i].done = false;
  items[i].autoDone = false;
  cl::settle(items);
  m_tasks.upsert(card);
  noteTaskIdUsed(card.id);
  m_tasks.upsert(parent);
  scheduleSave();
  emit undoableToast(tr_("local.itemToCard").arg(card.id), 6);
  return card.id;
}

bool AppController::checklistCardBack(const QString& id, const QString& itemId) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return false;
  }
  Task parent = m_tasks.items().at(row);
  const int i = itemIndex(parent.local.checklist, itemId);
  if(i < 0 || parent.local.checklist.at(i).cardId.isEmpty()) {
    return false;
  }
  const QString cardId = parent.local.checklist.at(i).cardId;
  const int cardRow = m_tasks.indexOfId(cardId);
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  LocalCheckItem& item = parent.local.checklist[i];
  if(cardRow >= 0) {
    const Task& card = m_tasks.items().at(cardRow);
    // Time on the card is a history of its own: not thrown away by this. Said
    // so, not refused in silence (IDIOT-TASKS-4).
    if(card.trackedSeconds > 0 || card.timerStartedAt.isValid() || !card.local.sessions.isEmpty() || !card.local.worklogs.isEmpty()) {
      emit toast(tr_("local.cardBackTimed").arg(cardId));
      return false;
    }
    // Neither is what was written on the card: a list item holds a line of
    // text and its sub-items, nothing more (IDIOT-TASKS-4). "Back to list"
    // deleted the description, notes, labels and links without a word.
    const bool ownLinks = std::ranges::any_of(card.local.related, [](const LocalLink& l) {
      return l.kind != QStringLiteral("partOf");
    });
    if(!card.desc.trimmed().isEmpty() || !card.local.notes.trimmed().isEmpty() || heap::local::hasDraft(card.local) ||
       !card.local.reviewLinks.isEmpty() || !card.labels.isEmpty() || !card.local.tags.isEmpty() || !card.links.isEmpty() ||
       !card.attachments.isEmpty() || ownLinks) {
      emit toast(tr_("local.cardBackRefused").arg(cardId));
      return false;
    }
    // The card's title is the item's text now: a rename on the card is kept.
    item.text = card.title;
    item.done = statusCategory(card.status) == QStringLiteral("done");
    QVector<LocalCheckItem> back = card.local.checklist;
    for(LocalCheckItem& c : back) {
      c.level += item.level;
    }
    item.cardId.clear();
    parent.local.checklist.insert(i + 1, back.size(), LocalCheckItem{});
    std::copy(back.cbegin(), back.cend(), parent.local.checklist.begin() + i + 1);
    m_tasks.removeById(cardId);
  } else {
    item.cardId.clear();
  }
  cl::settle(parent.local.checklist);
  m_tasks.upsert(parent);
  scheduleSave();
  if(cardRow >= 0) {
    emit undoableToast(tr_("local.cardBack").arg(cardId), 5);
  }
  return true;
}

QVariantList AppController::smartChecklistStatuses(const QString& id) const {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const Task& ticket = m_tasks.items().at(row);
  if(ticket.externalProvider.isEmpty()) {
    return {};
  }
  // Read only and not persisted: the statuses are what the project's pulled
  // checklists say, so they follow every pull without a cache to go stale.
  const QString key = QStringLiteral("smartChecklist");
  QList<QJsonArray> lists;
  for(const Task& t : m_tasks.items()) {
    if(t.externalProvider == ticket.externalProvider && t.externalMeta.project == ticket.externalMeta.project &&
       t.externalMeta.details.contains(key)) {
      lists.append(heap::integrations::smartchecklist::withStatuses(t.externalMeta.details.value(key).toArray()));
    }
  }
  return heap::integrations::smartchecklist::knownStatuses(lists).toVariantList();
}

void AppController::followCardDone_(const Task* before, const Task& after) {
  if(m_followingCards || before == nullptr || before->status == after.status) {
    return;
  }
  const bool done = statusCategory(after.status) == QStringLiteral("done");
  if(done == (statusCategory(before->status) == QStringLiteral("done"))) {
    return;
  }
  m_followingCards = true;
  QStringList parents;
  for(const Task& t : m_tasks.items()) {
    for(const LocalCheckItem& c : t.local.checklist) {
      if(c.cardId == after.id && c.done != done) {
        parents << t.id;
        break;
      }
    }
  }
  const QString cardId = after.id;  // `after` may be a row the upserts move
  for(const QString& pid : parents) {
    const int row = m_tasks.indexOfId(pid);
    if(row < 0) {
      continue;
    }
    Task t = m_tasks.items().at(row);
    for(int i = 0; i < t.local.checklist.size(); ++i) {
      if(t.local.checklist.at(i).cardId == cardId) {
        cl::setDone(t.local.checklist, i, done);
      }
    }
    m_tasks.upsert(t);
  }
  m_followingCards = false;
}

// ── APP-239: my tags ──

QVariantList AppController::localTagCatalog() const {
  QMap<QString, QPair<QString, int>> seen;  // lowercase id → (shown id+colour, count)
  QHash<QString, QString> shown;
  for(const Task& t : m_tasks.items()) {
    for(const LocalTag& tag : t.local.tags) {
      const QString key = tag.id.toLower();
      auto& e = seen[key];
      if(e.second == 0) {
        shown.insert(key, tag.id);
      }
      if(e.first.isEmpty() && !tag.color.isEmpty()) {
        e.first = tag.color;
      }
      ++e.second;
    }
  }
  QVariantList out;
  for(auto it = seen.cbegin(); it != seen.cend(); ++it) {
    out.append(QVariantMap{{QStringLiteral("id"), shown.value(it.key())},
                           {QStringLiteral("color"), it.value().first},
                           {QStringLiteral("count"), it.value().second}});
  }
  return out;
}

void AppController::setTaskLocalTags(const QString& id, const QVariantList& tags) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  // A tag already in use elsewhere keeps its spelling and colour.
  QHash<QString, LocalTag> known;
  for(const Task& t : m_tasks.items()) {
    for(const LocalTag& tag : t.local.tags) {
      LocalTag& k = known[tag.id.toLower()];
      if(k.id.isEmpty()) {
        k.id = tag.id;
      }
      if(k.color.isEmpty()) {
        k.color = tag.color;
      }
    }
  }
  QVector<LocalTag> next;
  for(const QVariant& v : tags) {
    LocalTag tag;
    if(v.typeId() == QMetaType::QString) {
      tag.id = tagId(v.toString());
    } else {
      const QVariantMap m = v.toMap();
      tag.id = tagId(m.value(QStringLiteral("id")).toString());
      tag.color = m.value(QStringLiteral("color")).toString();
    }
    if(tag.id.isEmpty() || tag.id.contains(QLatin1Char(' '))) {
      continue;
    }
    const auto k = known.constFind(tag.id.toLower());
    if(k != known.constEnd()) {
      tag.id = k->id;
      if(tag.color.isEmpty()) {
        tag.color = k->color;
      }
    }
    const bool dup = std::any_of(next.cbegin(), next.cend(), [&](const LocalTag& x) {
      return x.id.compare(tag.id, Qt::CaseInsensitive) == 0;
    });
    if(!dup) {
      next.append(tag);
    }
  }
  Task t = m_tasks.items().at(row);
  if(t.local.tags == next) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  t.local.tags = next;
  m_tasks.upsert(t);
  scheduleSave();
}

void AppController::renameLocalTag(const QString& from, const QString& to) {
  const QString src = tagId(from);
  const QString dst = tagId(to);
  if(src.isEmpty() || dst.isEmpty() || dst.contains(QLatin1Char(' ')) || src == dst) {
    return;
  }
  // The colour the target already has wins a merge; else the source's.
  QString color;
  for(const Task& t : m_tasks.items()) {
    for(const LocalTag& tag : t.local.tags) {
      if(tag.id.compare(dst, Qt::CaseInsensitive) == 0 && !tag.color.isEmpty()) {
        color = tag.color;
      }
    }
  }
  const UndoScope scope(this, tr_("local.tagRenamed").arg(src, dst));
  const QVector<Task> all = m_tasks.items();
  for(const Task& orig : all) {
    Task t = orig;
    bool changed = false;
    QVector<LocalTag> next;
    for(const LocalTag& tag : t.local.tags) {
      LocalTag out = tag;
      if(tag.id.compare(src, Qt::CaseInsensitive) == 0) {
        out.id = dst;
        if(!color.isEmpty()) {
          out.color = color;
        }
        changed = true;
      }
      const bool dup = std::any_of(next.cbegin(), next.cend(), [&](const LocalTag& x) {
        return x.id.compare(out.id, Qt::CaseInsensitive) == 0;
      });
      if(!dup) {
        next.append(out);
      }
    }
    if(changed) {
      t.local.tags = next;
      m_tasks.upsert(t);
    }
  }
  scheduleSave();
  emit toast(tr_("local.tagRenamed").arg(src, dst));
}

void AppController::deleteLocalTag(const QString& tag) {
  const QString id = tagId(tag);
  if(id.isEmpty()) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(QLatin1Char('#') + id));
  int n = 0;
  const QVector<Task> all = m_tasks.items();
  for(const Task& orig : all) {
    Task t = orig;
    const auto before = t.local.tags.size();
    t.local.tags.removeIf([&](const LocalTag& x) {
      return x.id.compare(id, Qt::CaseInsensitive) == 0;
    });
    if(t.local.tags.size() != before) {
      m_tasks.upsert(t);
      ++n;
    }
  }
  if(n > 0) {
    scheduleSave();
    emit undoableToast(tr_("local.tagDeleted").arg(id).arg(n), 5);
  }
}

void AppController::setLocalTagColor(const QString& tag, const QString& color) {
  const QString id = tagId(tag);
  if(id.isEmpty()) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(QLatin1Char('#') + id));
  bool any = false;
  const QVector<Task> all = m_tasks.items();
  for(const Task& orig : all) {
    Task t = orig;
    bool changed = false;
    for(LocalTag& x : t.local.tags) {
      if(x.id.compare(id, Qt::CaseInsensitive) == 0 && x.color != color) {
        x.color = color;
        changed = true;
      }
    }
    if(changed) {
      m_tasks.upsert(t);
      any = true;
    }
  }
  if(any) {
    scheduleSave();
  }
}

// ── APP-240: links drawn by hand ──

int AppController::resolveTaskRef_(const QString& ref) const {
  const auto address = ref.trimmed();
  if(address.isEmpty()) {
    return -1;
  }
  int row = -1;
  const auto& tasks = m_tasks.items();
  for(int i = 0; i < tasks.size(); ++i) {
    if(!matchesTaskAddress(tasks.at(i), address)) {
      continue;
    }
    if(row >= 0) {
      return -2;
    }
    row = i;
  }
  return row;
}

QVariantList AppController::taskRelations(const QString& id) const {
  QVariantList out;
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return out;
  }
  const Task& self = m_tasks.items().at(row);
  const auto describe = [this](const QString& kind, const QString& linkId, const QString& target) {
    QVariantMap m{{QStringLiteral("kind"), kind}, {QStringLiteral("linkId"), linkId}, {QStringLiteral("target"), target}};
    const int r = m_tasks.indexOfId(target);
    if(r >= 0) {
      const Task& t = m_tasks.items().at(r);
      m[QStringLiteral("isTask")] = true;
      m[QStringLiteral("review")] = isReviewItem(t);
      m[QStringLiteral("exists")] = true;
      m[QStringLiteral("title")] = t.title;
      m[QStringLiteral("key")] = externalKeyOf(t).isEmpty() ? t.id : externalKeyOf(t);
      m[QStringLiteral("url")] = t.externalUrl;
      m[QStringLiteral("statusName")] = statusNameIn(m_statuses, t.status);
      m[QStringLiteral("done")] = statusCategory(t.status) == QStringLiteral("done") || t.archived;
    } else {
      const bool url = looksLikeUrl(target);
      m[QStringLiteral("isTask")] = !url;
      m[QStringLiteral("exists")] = url;
      m[QStringLiteral("title")] = target;
      m[QStringLiteral("key")] = url ? QString() : target;
      m[QStringLiteral("url")] = url ? target : QString();
      m[QStringLiteral("statusName")] = QString();
      m[QStringLiteral("done")] = false;
    }
    return m;
  };
  QSet<QString> seen;
  for(const LocalLink& l : self.local.related) {
    seen.insert(l.id);
    out.append(describe(l.kind.isEmpty() ? QStringLiteral("related") : l.kind, l.id, l.target));
  }
  // The other half of a "related" link drawn from the other card (another
  // device's merge may have brought only one side).
  for(const Task& t : m_tasks.items()) {
    for(const LocalLink& l : t.local.related) {
      if(l.target == self.id && l.kind == QStringLiteral("related") && !seen.contains(l.id)) {
        seen.insert(l.id);
        out.append(describe(QStringLiteral("related"), l.id, t.id));
      }
    }
    for(const TaskLink& l : t.links) {
      if(l.type == QStringLiteral("blocks") && l.targetId == self.id) {
        out.append(describe(QStringLiteral("blockedBy"), QString(), t.id));
      }
    }
  }
  for(const TaskLink& l : self.links) {
    if(l.type == QStringLiteral("blocks")) {
      out.append(describe(QStringLiteral("blocks"), QString(), l.targetId));
    }
  }
  return out;
}

QVariantMap AppController::trackerRelations(const QString& id) const {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const QVector<Task>& items = m_tasks.items();
  const Task& self = items.at(row);
  if(self.externalProvider.isEmpty()) {
    return {};
  }
  const QJsonObject& details = self.externalMeta.details;
  const bool selfIsEpic = details.value(QStringLiteral("isEpic")).toBool() ||
                          self.externalMeta.issueType.compare(QStringLiteral("epic"), Qt::CaseInsensitive) == 0 ||
                          self.externalMeta.issueType.compare(QStringLiteral("эпик"), Qt::CaseInsensitive) == 0;
  if(!details.contains(QStringLiteral("parent")) && !details.contains(QStringLiteral("subtasks")) &&
     !details.contains(QStringLiteral("links")) && !selfIsEpic) {
    return {};  // the common case: nothing to look up
  }
  const heap::local::IssueIndex byKey(items);
  const auto isEpic = [](const QJsonObject& issue) {
    const QString type = issue.value(QStringLiteral("issueType")).toString();
    return type.compare(QStringLiteral("epic"), Qt::CaseInsensitive) == 0 || type.compare(QStringLiteral("эпик"), Qt::CaseInsensitive) == 0;
  };
  const auto describe = [&](const QJsonObject& issue) {
    QVariantMap m = issue.toVariantMap();
    const int r = byKey.resolve(self, issue);
    m[QStringLiteral("localId")] = r >= 0 ? items.at(r).id : QString();
    m[QStringLiteral("done")] = issue.value(QStringLiteral("statusCategory")).toString() == QLatin1String("done");
    m[QStringLiteral("self")] = r == row;
    return m;
  };
  // A list of issues, and how many of them are done.
  const auto describeAll = [&](const QJsonArray& list, int* done) {
    QVariantList out;
    for(const QJsonValue& v : list) {
      const QVariantMap m = describe(v.toObject());
      *done += m.value(QStringLiteral("done")).toBool() ? 1 : 0;
      out.append(m);
    }
    return out;
  };

  QVariantMap out;
  int count = 0;
  // Part of: the parent and, through a parent that is a card here, its epic.
  // On Cloud an issue's parent is its epic; a sub-task's is a task.
  const QJsonObject parent = details.value(QStringLiteral("parent")).toObject();
  if(!parent.isEmpty()) {
    ++count;
    if(isEpic(parent)) {
      out[QStringLiteral("epic")] = describe(parent);
    } else {
      out[QStringLiteral("parent")] = describe(parent);
      const int pr = byKey.resolve(self, parent);
      if(pr >= 0) {
        const QJsonObject& pd = items.at(pr).externalMeta.details;
        const QJsonObject grand = pd.value(QStringLiteral("parent")).toObject();
        if(!grand.isEmpty()) {
          ++count;
          out[QStringLiteral("epic")] = describe(grand);
        }
        // The parent's sub-tasks, this one among them.
        int done = 0;
        const QVariantList siblings = describeAll(pd.value(QStringLiteral("subtasks")).toArray(), &done);
        if(!siblings.isEmpty()) {
          out[QStringLiteral("siblings")] = siblings;
          out[QStringLiteral("siblingsDone")] = done;
        }
      }
    }
  }
  {
    int done = 0;
    const QVariantList subtasks = describeAll(details.value(QStringLiteral("subtasks")).toArray(), &done);
    if(!subtasks.isEmpty()) {
      count += static_cast<int>(subtasks.size());
      out[QStringLiteral("subtasks")] = subtasks;
      out[QStringLiteral("subtasksDone")] = done;
    }
  }
  // An epic's issues: the cards here whose parent it is. Jira lists them on
  // no field of the epic, and asking would be a search per epic.
  if(selfIsEpic) {
    QVariantList issues;
    int done = 0;
    for(const Task& t : items) {
      if(t.externalProvider != self.externalProvider || t.id == self.id ||
         byKey.resolve(t, t.externalMeta.details.value(QStringLiteral("parent")).toObject()) != row) {
        continue;
      }
      const bool finished = statusCategory(t.status) == QStringLiteral("done") || t.archived;
      done += finished ? 1 : 0;
      issues.append(QVariantMap{{QStringLiteral("key"), externalKeyOf(t)},
                                {QStringLiteral("summary"), t.title},
                                {QStringLiteral("status"), t.externalMeta.status},
                                {QStringLiteral("issueType"), t.externalMeta.issueType},
                                {QStringLiteral("url"), t.externalUrl},
                                {QStringLiteral("localId"), t.id},
                                {QStringLiteral("done"), finished},
                                {QStringLiteral("self"), false}});
    }
    if(!issues.isEmpty()) {
      count += static_cast<int>(issues.size());
      // Open ones first, then by key.
      std::stable_sort(issues.begin(), issues.end(), [](const QVariant& a, const QVariant& b) {
        return !a.toMap().value(QStringLiteral("done")).toBool() && b.toMap().value(QStringLiteral("done")).toBool();
      });
      out[QStringLiteral("epicIssues")] = issues;
      out[QStringLiteral("epicDone")] = done;
      out[QStringLiteral("epicTotal")] = static_cast<int>(issues.size());
    }
  }
  // Links, grouped by how Jira reads them from here, in the order first seen.
  {
    QVariantList groups;
    QHash<QString, int> at;
    for(const QJsonValue& v : details.value(QStringLiteral("links")).toArray()) {
      const QJsonObject l = v.toObject();
      const QString label = l.value(QStringLiteral("label")).toString();
      if(!at.contains(label)) {
        at.insert(label, static_cast<int>(groups.size()));
        groups.append(QVariantMap{{QStringLiteral("label"), label}, {QStringLiteral("items"), QVariantList()}});
      }
      QVariantMap g = groups.at(at.value(label)).toMap();
      QVariantList list = g.value(QStringLiteral("items")).toList();
      list.append(describe(l));
      g[QStringLiteral("items")] = list;
      groups[at.value(label)] = g;
      ++count;
    }
    if(!groups.isEmpty()) {
      out[QStringLiteral("linkGroups")] = groups;
    }
  }
  if(count == 0) {
    return {};
  }
  out[QStringLiteral("count")] = count;
  return out;
}

bool AppController::addRelatedLink(const QString& id, const QString& ref) {
  if(m_tasks.indexOfId(id) < 0) {
    return false;
  }
  const int other = resolveTaskRef_(ref);
  QString target;
  if(other >= 0) {
    target = m_tasks.items().at(other).id;
  } else if(other == -1 && looksLikeUrl(ref.trimmed()) && isSafeLink(ref.trimmed())) {
    target = ref.trimmed();
  } else {
    emit toast(tr_(other == -2 ? "local.relatedAmbiguous" : "local.relatedNotFound").arg(ref.trimmed()), QStringLiteral("warning"));
    return false;
  }
  return addResolvedRelatedLink_(id, target, other >= 0);
}

bool AppController::addResolvedRelatedLink_(const QString& id, const QString& target, bool isTask) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0 || target == id || (isTask && m_tasks.indexOfId(target) < 0)) {
    return false;
  }
  const Task& self = m_tasks.items().at(row);
  for(const LocalLink& l : self.local.related) {
    if(l.target == target && l.kind == QStringLiteral("related")) {
      return true;  // already there
    }
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  const QString linkId = heap::local::checklist::newId();
  Task a = self;
  a.local.related.append(LocalLink{linkId, QStringLiteral("related"), target, QString()});
  m_tasks.upsert(a);
  // Both ways: the other card names this one under the same link id.
  if(isTask) {
    Task b = m_tasks.items().at(m_tasks.indexOfId(target));
    b.local.related.append(LocalLink{linkId, QStringLiteral("related"), id, QString()});
    m_tasks.upsert(b);
  }
  scheduleSave();
  return true;
}

void AppController::removeRelatedLink(const QString& id, const QString& linkId) {
  if(linkId.isEmpty() || m_tasks.indexOfId(id) < 0) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  bool any = false;
  const QVector<Task> all = m_tasks.items();
  for(const Task& orig : all) {
    Task t = orig;
    const auto before = t.local.related.size();
    t.local.related.removeIf([&](const LocalLink& l) {
      return l.id == linkId;
    });
    if(t.local.related.size() != before) {
      m_tasks.upsert(t);
      any = true;
    }
  }
  if(any) {
    scheduleSave();
  }
}

QVariantList AppController::matchTasks(const QString& text, int limit, const QString& exceptId) const {
  QVariantList open;
  QVariantList closed;
  const QStringList words = text.toLower().split(QLatin1Char(' '), Qt::SkipEmptyParts);
  if(words.isEmpty() || limit <= 0) {
    return open;
  }
  const QVector<Task>& items = m_tasks.items();
  for(int row = 0; row < items.size(); ++row) {
    const Task& t = items.at(row);
    if(t.id == exceptId) {
      continue;
    }
    const QString key = externalKeyOf(t);
    const QString hay = (t.title + QLatin1Char(' ') + t.id + QLatin1Char(' ') + key).toLower();
    const bool all = std::all_of(words.cbegin(), words.cend(), [&](const QString& w) {
      return hay.contains(w);
    });
    if(!all) {
      continue;
    }
    const bool done = t.archived || statusCategory(t.status) == QStringLiteral("done");
    (done ? closed : open)
        .append(QVariantMap{{QStringLiteral("id"), t.id},
                            {QStringLiteral("key"), key.isEmpty() ? t.id : key},
                            {QStringLiteral("title"), t.title},
                            {QStringLiteral("statusName"), statusNameIn(m_statuses, t.status)}});
    if(open.size() >= limit) {
      break;
    }
  }
  open += closed;
  if(open.size() > limit) {
    open.resize(limit);
  }
  return open;
}

bool AppController::addBlockLink(const QString& id, const QString& ref, bool blocksOther) {
  const int row = m_tasks.indexOfId(id);
  const int other = resolveTaskRef_(ref);
  if(row < 0 || other < 0 || other == row) {
    if(row >= 0 && other < 0) {
      emit toast(tr_(other == -2 ? "local.relatedAmbiguous" : "local.relatedNotFound").arg(ref.trimmed()), QStringLiteral("warning"));
    }
    return false;
  }
  const QString blocker = blocksOther ? id : m_tasks.items().at(other).id;
  const QString blocked = blocksOther ? m_tasks.items().at(other).id : id;
  Task t = m_tasks.items().at(m_tasks.indexOfId(blocker));
  QHash<QString, QStringList> links;
  heap::plan::forEachDependency(m_tasks.items(), [&](const Task& from, const QString& to, bool) {
    links[from.id].append(to);
  });
  if(links.value(blocker).contains(blocked)) {
    return true;
  }
  // A path back from `blocked` to `blocker` makes a cycle neither side can
  // ever leave (IDIOT-TASKS-14): refused, with the reason.
  QSet<QString> seen;
  QStringList queue{blocked};
  while(!queue.isEmpty()) {
    const QString at = queue.takeFirst();
    if(at == blocker) {
      const auto from = displayKey(blocker);
      const auto to = displayKey(blocked);
      const auto message =
          from.compare(to, Qt::CaseInsensitive) == 0 ? tr_("local.blockCycleSameKey") : tr_("local.blockCycle").arg(from, to);
      emit toast(message, QStringLiteral("warning"));
      return false;
    }
    if(seen.contains(at)) {
      continue;
    }
    seen.insert(at);
    queue.append(links.value(at));
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  t.links.append(TaskLink{QStringLiteral("blocks"), blocked});
  m_tasks.upsert(t);
  scheduleSave();
  return true;
}

void AppController::removeBlockLink(const QString& blockerId, const QString& blockedId) {
  const int row = m_tasks.indexOfId(blockerId);
  if(row < 0) {
    return;
  }
  Task t = m_tasks.items().at(row);
  const auto before = t.links.size();
  t.links.removeIf([&](const TaskLink& l) {
    return l.type == QStringLiteral("blocks") && l.targetId == blockedId;
  });
  if(t.links.size() == before) {
    return;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(blockerId)));
  m_tasks.upsert(t);
  scheduleSave();
}

void AppController::noteOpenBlockers_(const QString& taskId) {
  QStringList open;
  const auto blockers = heap::plan::Dependencies::build(m_tasks.items(), m_statuses).before.value(taskId);
  for(const auto& id : blockers) {
    open << displayKey(id);
  }
  if(!open.isEmpty()) {
    emit toast(tr_("local.waitsOn").arg(displayKey(taskId), open.join(QStringLiteral(", "))));
  }
}

// ── APP-241: the comment draft ──

namespace {
// A partially typed step and competing drafts share the existing private,
// per-address draft journal. They never become a note, a public Markdown
// export or the body of a tracker request on their own.
const auto kStep = QStringLiteral("local/step");

QString recoveryPrefix(const QString& field) {
  return QStringLiteral("local/recovery/") + field + QChar('/');
}

// A card can still refer to the previous pull while a new query is in
// flight. Resolve its own slot, including inactive connections. The
// fingerprint uses only account fields, never a secret or the filter.
QString inputOwner(const Task& task, const QVariantMap& settings) {
  namespace conn = heap::integrations::connections;
  const auto prefix = conn::scopePrefix(task.externalMeta.scope);
  const auto slot = prefix.isEmpty() ? QStringLiteral("primary") : prefix.chopped(1);
  auto cfg = settings.value(QStringLiteral("integrations")).toMap().value(task.externalProvider).toMap();
  if(slot != cfg.value(QStringLiteral("connectionId"), QStringLiteral("primary")).toString()) {
    cfg = cfg.value(QStringLiteral("savedConnections")).toMap().value(slot).toMap();
  }
  if(cfg.isEmpty() || !conn::valid(slot) || slot != cfg.value(QStringLiteral("connectionId"), QStringLiteral("primary")).toString()) {
    return {};
  }
  return conn::accountScope(task.externalProvider, cfg, slot);
}

void applyInput(Task& task, const QString& field, const QString& text) {
  auto& local = task.local;
  if(field == QLatin1String("comment")) {
    local.commentDraft = text;
  } else if(field == QLatin1String("plan")) {
    local.checklist = cl::parse(text, local.checklist);
  } else if(text.isEmpty()) {
    local.trackerDrafts.remove(kStep);
  } else {
    local.trackerDrafts.insert(kStep, QJsonObject{{QStringLiteral("value"), text}});
  }
}
}  // namespace

QVariantMap AppController::taskInput(const QString& id, const QString& field) const {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const auto& task = m_tasks.items().at(row);
  const auto& local = task.local;
  const auto& drafts = local.trackerDrafts;
  namespace conn = heap::integrations::connections;
  const auto owner = conn::supported(task.externalProvider) && !task.externalUrl.isEmpty() && !task.externalId.isEmpty()
                         ? inputOwner(task, settingsMap())
                         : QString();
  const auto scope = owner.isEmpty() ? task.externalMeta.scope : conn::scopePrefix(task.externalMeta.scope);
  QVariantMap input{{QStringLiteral("field"), field},
                    {QStringLiteral("taskId"), id},
                    {QStringLiteral("address"), heap::integrations::ticketAddress(activeProfileId(), task, scope)},
                    {QStringLiteral("owner"), owner},
                    {QStringLiteral("kind"), task.externalMeta.details.value(QStringLiteral("kind")).toString()}};
  if(field == QLatin1String("comment")) {
    input.insert(QStringLiteral("value"), local.commentDraft);
  } else if(field == QLatin1String("plan")) {
    input.insert(QStringLiteral("value"), cl::serialize(local.checklist));
    // Two plans can have the same visible lines but link different cards.
    QJsonArray rows;
    for(const auto& item : local.checklist) {
      rows.append(QJsonArray{item.id, item.cardId});
    }
    input.insert(QStringLiteral("rows"), QString::fromUtf8(QJsonDocument(rows).toJson(QJsonDocument::Compact)));
  } else if(field == QLatin1String("step")) {
    input.insert(QStringLiteral("value"), drafts.value(kStep).toObject().value(QStringLiteral("value")).toString());
  } else {
    return {};
  }
  const auto prefix = recoveryPrefix(field);
  for(auto it = drafts.constBegin(); it != drafts.constEnd(); ++it) {
    if(it.key().startsWith(prefix)) {
      const auto entry = it.value().toObject();
      if(entry.contains(QStringLiteral("owner")) && entry.value(QStringLiteral("owner")).toString() != owner) {
        continue;
      }
      input.insert(QStringLiteral("conflict"), it.key());
      input.insert(QStringLiteral("other"), entry.value(QStringLiteral("value")).toString());
      break;
    }
  }
  return input;
}

bool AppController::saveTaskInput(const QString& id, const QVariantMap& original, const QString& text) {
  const auto field = original.value(QStringLiteral("field")).toString();
  const auto current = taskInput(id, field);
  if(current.isEmpty() || original.value("taskId") != id || current.value("address") != original.value("address") ||
     current.value("kind") != original.value("kind")) {
    emit toast(tr_("local.input.changed"), QStringLiteral("warning"));
    return false;
  }
  Task task = m_tasks.items().at(m_tasks.indexOfId(id));
  const auto owner = original.value("owner").toString();
  const bool ownerChanged = current.value("owner").toString() != owner;
  const auto recover = [&](const QString& name, const QString& alternative) {
    const auto live = name == field ? current : taskInput(id, name);
    if(ownerChanged || alternative != live.value("other").toString() || !live.contains("conflict")) {
      QJsonObject entry{{QStringLiteral("value"), alternative}};
      if(!owner.isEmpty()) {
        entry.insert(QStringLiteral("owner"), owner);
      }
      task.local.trackerDrafts.insert(recoveryPrefix(name) + QUuid::createUuid().toString(QUuid::WithoutBraces), entry);
      m_tasks.upsert(task);
      scheduleSave();
    }
    emit toast(ownerChanged ? tr_("local.input.owner") : tr_("local.input.both"), QStringLiteral("warning"));
    return false;
  };
  const bool changed = current.value("value") != original.value("value") || current.value("rows") != original.value("rows");
  const auto itemId = original.value("itemId").toString();
  if(ownerChanged) {
    // Same physical card, different credentials. Only the original account
    // may recover this keystroke. A line edit recovers as an unlinked step.
    if(owner.isEmpty()) {
      emit toast(tr_("local.input.changed"), QStringLiteral("warning"));
      return false;
    }
    return recover(itemId.isEmpty() ? field : QStringLiteral("step"), text);
  }
  if(field == QLatin1String("plan") && !itemId.isEmpty()) {
    const auto value = text.trimmed();
    const auto previous = original.value("itemText").toString();
    if(value == previous) {
      return true;
    }
    auto alternative = task.local.checklist;
    const auto at = itemIndex(alternative, itemId);
    if(at < 0 || alternative.at(at).cardId != original.value("cardId").toString()) {
      // Another edit deleted or relinked this line. Keep the text as an
      // unsubmitted step, without bringing back a link to the wrong task.
      return value.isEmpty() || recover(QStringLiteral("step"), value);
    }
    const auto liveText = alternative.at(at).text;
    if(value == liveText) {
      return true;
    }
    if(!changed || (!value.isEmpty() && liveText == previous)) {
      editChecklistItem(id, itemId, value);
      return true;
    }
    if(value.isEmpty()) {
      cl::remove(alternative, at);
    } else {
      alternative[at].text = value;
    }
    return recover(field, cl::serialize(alternative));
  }
  if(text == original.value("value").toString() || text == current.value("value").toString()) {
    return true;
  }
  if(changed) {
    return recover(field, text);
  }
  if(field == QLatin1String("plan")) {
    setTaskChecklistText(id, text);
  } else {
    applyInput(task, field, text);
    m_tasks.upsert(task);
    scheduleSave();
  }
  return true;
}

bool AppController::resolveTaskInput(const QString& id, const QVariantMap& shown, bool takeOther) {
  const auto field = shown.value(QStringLiteral("field")).toString();
  if(!shown.contains("conflict") || shown != taskInput(id, field)) {
    emit toast(tr_("local.input.changed"), QStringLiteral("warning"));
    return false;
  }
  const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(id)));
  Task task = m_tasks.items().at(m_tasks.indexOfId(id));
  if(takeOther) {
    applyInput(task, field, shown.value("other").toString());
  }
  task.local.trackerDrafts.remove(shown.value("conflict").toString());
  m_tasks.upsert(task);
  scheduleSave();
  return true;
}

QString AppController::taskCommentDraft(const QString& id) const {
  const int row = m_tasks.indexOfId(id);
  return row < 0 ? QString() : m_tasks.items().at(row).local.commentDraft;
}

void AppController::setTaskCommentDraft(const QString& id, const QString& text) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0 || m_tasks.items().at(row).local.commentDraft == text) {
    return;
  }
  // Typing is saved as it goes; it is not an undo step per keystroke.
  Task t = m_tasks.items().at(row);
  t.local.commentDraft = text;
  m_tasks.setMessageDrafts(t.id, t.local);
  scheduleSave();
}

void AppController::clearTaskCommentDraft(const QString& id) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0 || m_tasks.items().at(row).local.commentDraft.isEmpty()) {
    return;
  }
  const UndoScope scope(this, tr_("local.draftRestored"));
  Task t = m_tasks.items().at(row);
  t.local.commentDraft.clear();
  m_tasks.setMessageDrafts(t.id, t.local);
  scheduleSave();
  emit undoableToast(tr_("local.draftCleared"), 5);
}

QString AppController::copyCommentDraft(const QString& id) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const Task& t = m_tasks.items().at(row);
  const QString md = t.local.commentDraft.trimmed();
  if(!md.isEmpty()) {
    // Plain markdown for GitHub / GitLab text boxes; HTML for an editor that
    // takes rich text on paste (Jira's), so lists and code stay what they are.
    auto* mime = new QMimeData;
    mime->setText(md);
    QTextDocument doc;
    doc.setMarkdown(md);
    mime->setHtml(doc.toHtml());
    if(auto* cb = QGuiApplication::clipboard()) {
      cb->setMimeData(mime);
    } else {
      delete mime;
    }
    emit toast(tr_("local.draftCopied"));
  }
  return t.externalUrl;
}

// ── APP-246: estimates ──

QVariantMap AppController::estimateSummary(const QStringList& ids) const {
  int count = 0;
  qint64 minutes = 0;
  int without = 0;
  int fromTracker = 0;
  int tracked = 0;
  int archived = 0;
  int done = 0;
  bool singleReminder = false;
  QString priority;
  QString status;
  QHash<QString, bool> finishedColumns;
  for(const QString& id : ids) {
    const int row = m_tasks.indexOfId(id);
    if(row < 0) {
      continue;
    }
    const auto& task = m_tasks.items().at(row);
    if(!finishedColumns.contains(task.status)) {
      finishedColumns.insert(task.status, statusCategory(task.status) == QLatin1String("done"));
    }
    done += finishedColumns.value(task.status);
    tracked += !task.externalProvider.isEmpty();
    archived += task.archived;
    singleReminder = ids.size() == 1 && task.local.reminder;
    const auto effective = heap::local::effectivePriority(task);
    if(count == 0) {
      priority = effective;
      status = task.status;
    } else {
      if(priority != effective) {
        priority.clear();
      }
      if(status != task.status) {
        status.clear();
      }
    }
    ++count;
    // A resized calendar block is not an estimate. Prefer my own estimate,
    // then the tracker's remaining work, just as on the card.
    const int est = task.estimateMinutes > 0 ? task.estimateMinutes : heap::integrations::trackerEstimateMinutes(task);
    fromTracker += est > 0 && task.estimateMinutes <= 0;
    if(est > 0) {
      minutes += est;
    } else {
      ++without;
    }
  }
  return {{QStringLiteral("count"), count},
          {QStringLiteral("minutes"), minutes},
          {QStringLiteral("without"), without},
          {QStringLiteral("tracked"), tracked},
          {QStringLiteral("archived"), archived},
          {QStringLiteral("done"), done},
          {QStringLiteral("priority"), priority},
          {QStringLiteral("status"), status},
          {QStringLiteral("fromTracker"), fromTracker},
          {QStringLiteral("reminder"), singleReminder}};
}

// ── APP-250: queries that need the other rows ──

bool AppController::isStrictQuery_(const QString& text) const {
  return !m_strictQuery.isEmpty() && text.simplified() == m_strictQuery.simplified();
}

heap::query::TaskQuery AppController::compileTaskQuery_(const QString& text) const {
  heap::query::TaskQuery q = heap::query::TaskQuery::compile(text, m_today, m_statuses, syncNewTaskIds(), isStrictQuery_(text));
  if(q.usesBlocked()) {
    q.setBlockedIds(heap::query::openlyBlockedIds(m_tasks.items(), [this](const Task& t) {
      return statusCategory(t.status) == QStringLiteral("done");
    }));
  }
  return q;
}

// ── APP-251: timer sessions ──

namespace {

bool pendingWorklog(const Task& task, const QString& sessionId) {
  const auto entries = task.local.worklogs.value(sessionId).toArray();
  return std::any_of(entries.cbegin(), entries.cend(), [](const QJsonValue& entry) {
    return entry.toObject().value(QStringLiteral("id")).toString().isEmpty();
  });
}

}  // namespace

QVariantList AppController::taskSessions(const QString& id, bool checkOverlaps) const {
  QVariantList out;
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return out;
  }
  const Task& t = m_tasks.items().at(row);
  QVector<TimerSession> xs = t.local.sessions;
  // What the task tracked before sessions shows as one undated line.
  heap::local::sessions::adoptTotal(xs, t.trackedSeconds);
  QSet<QString> overlaps;
  if(checkOverlaps && !xs.isEmpty()) {
    const auto journal = heap::local::sessions::journal(m_tasks.items(), QDateTime::currentDateTime());
    for(const auto& interval : journal.intervals) {
      if(interval.taskId == id && interval.overlaps) {
        overlaps.insert(interval.sessionId);
      }
    }
  }
  std::stable_sort(xs.begin(), xs.end(), [](const TimerSession& a, const TimerSession& b) {
    if(a.start.isValid() != b.start.isValid()) {
      return a.start.isValid();  // dated first, the undated total last
    }
    return a.start > b.start;
  });
  for(const TimerSession& s : xs) {
    int posted = 0;
    QStringList ids;
    for(const auto& entry : t.local.worklogs.value(s.id).toArray()) {
      const auto receipt = entry.toObject();
      const auto number = receipt.value(QStringLiteral("id")).toString();
      if(number.isEmpty() || ids.contains(number)) {
        continue;
      }
      ids.append(number);
      posted += receipt.value(QStringLiteral("seconds")).toInt();
    }
    out.append(QVariantMap{{QStringLiteral("id"), s.id},
                           {QStringLiteral("worklogPending"), pendingWorklog(t, s.id)},
                           {QStringLiteral("worklogSeconds"), posted},
                           {QStringLiteral("worklogIds"), ids},
                           {QStringLiteral("start"), s.start},
                           {QStringLiteral("end"), s.end},
                           {QStringLiteral("seconds"), heap::local::sessions::lengthOf(s)},
                           {QStringLiteral("overlaps"), overlaps.contains(s.id)},
                           {QStringLiteral("undated"), !s.start.isValid()}});
  }
  return out;
}

bool AppController::addTaskSession(const QString& id, const QDateTime& start, const QDateTime& end) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0 || !start.isValid() || !end.isValid() || end <= start) {
    return false;
  }
  const UndoScope scope(this, tr_("undo.timer").arg(displayKey(id)));
  Task t = m_tasks.items().at(row);
  heap::local::sessions::adoptTotal(t.local.sessions, t.trackedSeconds);
  heap::local::sessions::record(t.local.sessions, start, end);
  t.trackedSeconds = heap::local::sessions::total(t.local.sessions);
  m_tasks.upsert(t);
  scheduleSave();
  return true;
}

bool AppController::updateTaskSession(const QString& id, const QString& sessionId, const QDateTime& start, const QDateTime& end) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0 || !start.isValid() || !end.isValid() || end <= start) {
    return false;
  }
  Task t = m_tasks.items().at(row);
  if(pendingWorklog(t, sessionId) || (m_worklog.task == id && m_worklog.session == sessionId && !m_worklog.running.isEmpty())) {
    emit toast(tr_("worklog.pending"), QStringLiteral("warning"));
    return false;
  }
  heap::local::sessions::adoptTotal(t.local.sessions, t.trackedSeconds);
  if(sessionId.isEmpty() || std::count_if(t.local.sessions.cbegin(), t.local.sessions.cend(), [&](const TimerSession& s) {
                              return s.id == sessionId;
                            }) != 1) {
    return false;
  }
  for(auto& session : t.local.sessions) {
    if(session.id == sessionId) {
      session.start = start;
      session.end = end;
      session.seconds = 0;
      break;
    }
  }
  const UndoScope scope(this, tr_("undo.timer").arg(displayKey(id)));
  t.trackedSeconds = heap::local::sessions::total(t.local.sessions);
  m_tasks.upsert(t);
  scheduleSave();
  return true;
}

void AppController::removeTaskSession(const QString& id, const QString& sessionId) {
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return;
  }
  Task t = m_tasks.items().at(row);
  if(pendingWorklog(t, sessionId) || (m_worklog.task == id && m_worklog.session == sessionId && !m_worklog.running.isEmpty())) {
    emit toast(tr_("worklog.pending"), QStringLiteral("warning"));
    return;
  }
  heap::local::sessions::adoptTotal(t.local.sessions, t.trackedSeconds);
  const auto before = t.local.sessions.size();
  t.local.sessions.removeIf([&](const TimerSession& s) {
    return s.id == sessionId;
  });
  if(sessionId.isEmpty() || before - t.local.sessions.size() != 1) {
    return;
  }
  const UndoScope scope(this, tr_("undo.timer").arg(displayKey(id)));
  t.local.worklogs.remove(sessionId);
  t.trackedSeconds = heap::local::sessions::total(t.local.sessions);
  m_tasks.upsert(t);
  scheduleSave();
}

int AppController::trackedSecondsOn(const QDate& day) const {
  const QDateTime now = QDateTime::currentDateTime();
  int sum = 0;
  for(const Task& t : m_tasks.items()) {
    sum += heap::local::sessions::secondsOn(t.local.sessions, day, t.timerStartedAt, now);
  }
  return sum;
}
