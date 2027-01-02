// Tasks → List (APP-263): the rows of the list lens, groups and tasks in the
// order they are drawn. The grouping itself is views/TaskListGroups; this is
// the part that knows the profile, the query and the columns.

#include "AppController.h"

#include "board/ColumnCategory.h"
#include "local/DisplayDates.h"
#include "local/Effective.h"
#include "local/IssueIndex.h"
#include "views/SavedViewMatch.h"
#include "views/TaskListGroups.h"

#include <optional>

namespace {

QVariant dateOrNull(const QDateTime& d) {
  return d.isValid() ? QVariant(d) : QVariant();
}

// Only nest issues already present in the filtered personal list. A reference
// in Jira is not permission to load the rest of the project's issues.
QVariantList nestTickets(const QVariantList& rows, const QHash<QString, QString>& resolved) {
  // This is the default list, including for entirely local workspaces.
  // Without a resolved subtask there is nothing to reorder or annotate.
  if(resolved.isEmpty()) {
    return rows;
  }
  QSet<QString> visible;
  visible.reserve(rows.size());
  for(const QVariant& row : rows) {
    visible.insert(row.toMap().value(QStringLiteral("id")).toString());
  }
  QHash<QString, QString> parents;
  for(auto it = resolved.cbegin(); it != resolved.cend(); ++it) {
    if(it.key() != it.value() && visible.contains(it.value())) {
      parents.insert(it.key(), it.value());
    }
  }
  if(parents.isEmpty()) {
    return rows;
  }
  // Jira has one level of sub-tasks beneath an issue. Keep malformed
  // chains and cycles visible rather than recursively following them.
  QHash<QString, QVariantList> children;
  QVariantList roots;
  for(const QVariant& row : rows) {
    auto r = row.toMap();
    const auto parent = parents.value(r.value(QStringLiteral("id")).toString());
    if(parent.isEmpty() || parents.contains(parent)) {
      roots.append(row);
    } else {
      r[QStringLiteral("parentId")] = parent;
      children[parent].append(r);
    }
  }
  QVariantList result;
  result.reserve(rows.size());
  for(const QVariant& row : std::as_const(roots)) {
    auto r = row.toMap();
    const auto it = children.constFind(r.value(QStringLiteral("id")).toString());
    if(it == children.cend()) {
      result.append(row);
      continue;
    }
    const auto& subs = it.value();
    r[QStringLiteral("childCount")] = subs.size();
    r[QStringLiteral("childrenDone")] = std::count_if(subs.cbegin(), subs.cend(), [](const QVariant& sub) {
      return sub.toMap().value(QStringLiteral("category")) == QStringLiteral("done");
    });
    result.append(r);
    for(int j = 0; j < subs.size(); ++j) {
      auto child = subs.at(j).toMap();
      child[QStringLiteral("lastChild")] = j == subs.size() - 1;
      result.append(child);
    }
  }
  return result;
}

}  // namespace

// Snapshot once on entering the task search. Suggestions must come from the
// active profile even when an existing filter currently hides those tasks.
QVariantMap AppController::taskFilterValues() const {
  QSet<QString> remote, sources, tags;
  for(const Task& t : m_tasks.items()) {
    if(!t.externalProvider.isEmpty()) {
      sources.insert(t.externalProvider);
      if(!t.externalMeta.status.isEmpty()) {
        remote.insert(t.externalMeta.status);
      }
    }
    for(const auto& tag : t.labels) {
      tags.insert(tag.id);
    }
    for(const auto& tag : t.local.tags) {
      tags.insert(tag.id);
    }
  }
  const auto sorted = [](const QSet<QString>& values) {
    QStringList list = values.values();
    list.sort(Qt::CaseInsensitive);
    return list;
  };
  sources.insert(QStringLiteral("local"));
  return {{QStringLiteral("remote"), sorted(remote)}, {QStringLiteral("source"), sorted(sources)}, {QStringLiteral("tag"), sorted(tags)}};
}

QVariantList AppController::taskListRows(const QString& query,
                                         const QStringList& priorities,
                                         bool showArchived,
                                         const QString& groupBy) const {
  heap::savedviews::SavedView v;
  v.query = query;
  v.priorities = priorities;
  v.archived = showArchived;
  const QDate today = m_today.isValid() ? m_today : QDate::currentDate();
  QHash<QString, int> statusOrder;
  if(groupBy == QStringLiteral("status")) {
    // Keep the first position, as statusIndexOf does, even in old data
    // with duplicate column ids. Other lenses do not sort by column.
    for(int i = 0; i < m_statuses.size(); ++i) {
      const auto id = m_statuses.at(i).toMap().value(QStringLiteral("id")).toString();
      if(!statusOrder.contains(id)) {
        statusOrder.insert(id, i);
      }
    }
  }

  struct Src {
    const Task* task;
    QString profile;
    QString profileId;
    bool own;
    QString category;
    QString statusName;
  };

  QVector<Src> src;
  // The same column id can mean "done" on one board and "open" on
  // another. A blocker with a matching key belongs to its own profile too.
  const auto appendProfile = [&](const QVector<Task>& tasks, const QVariantList& statuses, const QString& id, const QString& name) {
    if(tasks.isEmpty()) {
      return;
    }
    const bool active = id == m_activeProfileId;
    auto c = heap::savedviews::compile(v, today, statuses, m_profileNews.value(id).latest);
    if(c.query.usesBlocked()) {
      c.query.setBlockedIds(heap::query::openlyBlockedIds(tasks, [&c](const Task& t) {
        return c.query.isDone(t);
      }));
    }
    const auto stages = heap::board::columnStages(statuses);
    QHash<QString, QString> names;
    for(const auto& item : statuses) {
      const auto column = item.toMap();
      names.insert(column.value(QStringLiteral("id")).toString(), column.value(QStringLiteral("name")).toString());
    }
    for(int row = 0; row < tasks.size(); ++row) {
      const Task& t = tasks.at(row);
      // Other profiles have no search cache. Pure filters need no text,
      // and the query builds it lazily for a nested or negated word.
      QString hay;
      if(active) {
        hay = m_tasks.searchTextAt(row);
      } else if(!c.freeText.isEmpty()) {
        hay = TaskModel::searchTextOf(t);
      }
      if(heap::savedviews::accepts(c, t, hay)) {
        src.append({&t, name, id, active, heap::board::stageFor(stages, t.status).category, names.value(t.status, t.status)});
      }
    }
  };
  const QVector<Task>& own = m_tasks.items();
  appendProfile(own, m_statuses, m_activeProfileId, {});
  QString activeName;
  // "By profile" lists every profile's tasks through the same query, the
  // active one first.
  QVector<Profile> snapshot;
  if(groupBy == QStringLiteral("profile")) {
    snapshot = profilesSnapshot();
    for(const Profile& p : std::as_const(snapshot)) {
      if(p.id == m_activeProfileId) {
        activeName = p.name;
      }
    }
    for(Src& s : src) {
      s.profile = activeName;
    }
    for(const Profile& p : std::as_const(snapshot)) {
      if(p.id == m_activeProfileId) {
        continue;
      }
      appendProfile(p.tasks, p.statuses, p.id, p.name);
    }
  }
  QHash<QString, int> profileIndex;
  profileIndex.insert(m_activeProfileId, 0);
  for(int i = 0; i < snapshot.size(); ++i) {
    if(snapshot.at(i).id != m_activeProfileId) {
      profileIndex.insert(snapshot.at(i).id, i + 1);
    }
  }

  QVector<heap::tasklist::Item> items;
  items.reserve(src.size());
  for(const Src& s : std::as_const(src)) {
    const Task& t = *s.task;
    heap::tasklist::Item it;
    it.id = t.id;
    it.when = heap::local::displayScheduledAt(t).date();
    if(!it.when.isValid()) {
      it.when = heap::local::displayReminderAt(t).date();
    }
    it.due = heap::local::displayDueAt(t).date();
    it.done = t.archived || s.category == QStringLiteral("done");
    if(groupBy == QStringLiteral("status")) {
      it.status = t.status;
      it.statusIndex = statusOrder.value(t.status, 0);
    }
    it.priority = heap::local::effectivePriority(t);
    // A name can be changed or shared. Selection, grouping and returning to a
    // row must all use its owner, even for equal ticket keys in two profiles.
    it.profile = s.profileId;
    it.profileIndex = profileIndex.value(s.profileId, 0);
    it.changed = t.statusChangedAt.isValid() ? t.statusChangedAt.date() : QDate();
    items.append(it);
  }

  const bool tree = groupBy == QStringLiteral("tickets");
  std::optional<heap::local::IssueIndex> issues;
  QHash<QString, QString> parents;
  const bool ungrouped = tree || groupBy == QStringLiteral("flat");
  const auto groups = heap::tasklist::group(items, ungrouped ? QStringLiteral("date") : groupBy, today);
  QVariantList rows;
  rows.reserve(items.size() + groups.size());
  for(const heap::tasklist::Group& g : groups) {
    QVariantMap head{{QStringLiteral("kind"), QStringLiteral("group")},
                     {QStringLiteral("key"), g.key},
                     {QStringLiteral("value"), g.value},
                     {QStringLiteral("count"), g.members.size()},
                     {QStringLiteral("from"), g.from.isValid() ? QVariant(g.from) : QVariant()},
                     {QStringLiteral("to"), g.to.isValid() ? QVariant(g.to) : QVariant()}};
    if(g.key == QStringLiteral("status")) {
      const int si = statusOrder.value(g.value, -1);
      head[QStringLiteral("name")] = si >= 0 ? m_statuses.at(si).toMap().value(QStringLiteral("name")).toString() : g.value;
      head[QStringLiteral("category")] = si >= 0 ? statusCategory(g.value) : heap::board::defaultCategoryFor(g.value);
    }
    if(g.key == QStringLiteral("profile") && !g.members.isEmpty()) {
      head[QStringLiteral("value")] = src.at(g.members.first()).profile;
    }
    const QString groupId = g.key + QLatin1Char(':') + g.value;
    head[QStringLiteral("groupId")] = groupId;
    if(!ungrouped) {
      rows.append(head);
    }
    for(int i : g.members) {
      const Task& t = *src.at(i).task;
      const QString key = displayTicketKey(t);
      QVariantMap r{{QStringLiteral("kind"), QStringLiteral("task")},
                    {QStringLiteral("groupId"), groupId},
                    {QStringLiteral("id"), t.id},
                    {QStringLiteral("key"), key.isEmpty() ? t.id : key},
                    {QStringLiteral("title"), t.title},
                    {QStringLiteral("status"), t.status},
                    {QStringLiteral("category"), src.at(i).category},
                    {QStringLiteral("priority"), items.at(i).priority},
                    {QStringLiteral("label"), t.labels.isEmpty() ? QString() : t.labels.first().id},
                    {QStringLiteral("when"), dateOrNull(heap::local::displayScheduledAt(t))},
                    {QStringLiteral("whenHasTime"), t.scheduledHasTime},
                    {QStringLiteral("due"), dateOrNull(heap::local::displayDueAt(t))},
                    {QStringLiteral("dueHasTime"), heap::local::effectiveDueHasTime(t)},
                    {QStringLiteral("repeats"), !t.recurrence.isEmpty()},
                    {QStringLiteral("archived"), t.archived},
                    {QStringLiteral("changed"), dateOrNull(t.statusChangedAt)},
                    {QStringLiteral("own"), src.at(i).own},
                    {QStringLiteral("profileId"), src.at(i).profileId},
                    {QStringLiteral("profile"), src.at(i).profile}};
      if(t.local.reminder) {
        r[QStringLiteral("reminder")] = true;
        r[QStringLiteral("remindAt")] = dateOrNull(heap::local::displayReminderAt(t));
      }
      r[QStringLiteral("provider")] = t.externalProvider;
      r[QStringLiteral("statusName")] = src.at(i).statusName;
      r[QStringLiteral("remoteStatus")] = t.externalMeta.status;
      if(t.externalProvider == QStringLiteral("jira")) {
        const auto parent = t.externalMeta.details.value(QStringLiteral("parent")).toObject();
        const auto type = parent.value(QStringLiteral("issueType")).toString().toLower();
        if(!parent.isEmpty()) {
          if(tree && type != QStringLiteral("epic") && type != QStringLiteral("эпик")) {
            if(!issues) {
              issues.emplace(own);
            }
            const auto idx = issues->resolve(t, parent);
            if(idx >= 0) {
              parents.insert(t.id, own.at(idx).id);
            }
          }
          r[QStringLiteral("parentKey")] = parent.value(QStringLiteral("key")).toString();
          r[QStringLiteral("parentTitle")] = parent.value(QStringLiteral("summary")).toString();
        }
      }
      rows.append(r);
    }
  }
  return tree ? nestTickets(rows, parents) : rows;
}
