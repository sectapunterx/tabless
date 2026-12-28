// Tasks → List (APP-263): the rows of the list lens, groups and tasks in the
// order they are drawn. The grouping itself is views/TaskListGroups; this is
// the part that knows the profile, the query and the columns.

#include "AppController.h"

#include "board/ColumnCategory.h"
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
  QSet<QString> visible;
  for(const QVariant& row : rows) {
    visible.insert(row.toMap().value("id").toString());
  }
  QHash<QString, QString> parents;
  for(auto it = resolved.cbegin(); it != resolved.cend(); ++it) {
    if(it.key() != it.value() && visible.contains(it.value())) {
      parents.insert(it.key(), it.value());
    }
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
  heap::savedviews::CompiledView c = heap::savedviews::compile(v, today, m_statuses);
  // `is:blocked` is a fact about other rows, as on the board: without the set
  // the list showed nothing the board did (IDIOT-TASKS-13).
  if(c.query.usesBlocked()) {
    c.query.setBlockedIds(heap::query::openlyBlockedIds(m_tasks.items(), [&c](const Task& t) {
      return c.query.isDone(t);
    }));
  }

  QStringList order;
  for(const QVariant& s : m_statuses) {
    order << s.toMap().value(QStringLiteral("id")).toString();
  }

  struct Src {
    const Task* task;
    QString profile;
    bool own;
  };

  QVector<Src> src;
  const QVector<Task>& own = m_tasks.items();
  for(int row = 0; row < own.size(); ++row) {
    if(heap::savedviews::accepts(c, own.at(row), m_tasks.searchTextAt(row))) {
      src.append({&own.at(row), QString(), true});
    }
  }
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
      for(const Task& t : p.tasks) {
        if(heap::savedviews::accepts(c, t, TaskModel::searchTextOf(t))) {
          src.append({&t, p.name, false});
        }
      }
    }
  }
  QHash<QString, int> profileIndex;
  profileIndex.insert(activeName, 0);
  for(int i = 0; i < snapshot.size(); ++i) {
    if(snapshot.at(i).id != m_activeProfileId) {
      profileIndex.insert(snapshot.at(i).name, i + 1);
    }
  }

  QVector<heap::tasklist::Item> items;
  items.reserve(src.size());
  QStringList categories;
  for(const Src& s : std::as_const(src)) {
    const Task& t = *s.task;
    const QString cat = s.own ? statusCategory(t.status) : heap::board::defaultCategoryFor(t.status);
    categories << cat;
    heap::tasklist::Item it;
    it.id = t.id;
    it.when = t.scheduledAt.isValid() ? t.scheduledAt.date() : QDate();
    const QDateTime due = heap::local::effectiveDueAt(t);
    it.due = due.isValid() ? due.date() : QDate();
    it.done = cat == QStringLiteral("done");
    it.status = t.status;
    it.statusIndex = s.own ? std::max(0, static_cast<int>(order.indexOf(t.status))) : order.size();
    it.priority = heap::local::effectivePriority(t);
    it.profile = s.profile;
    it.profileIndex = profileIndex.value(s.profile, 0);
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
      const int si = statusIndexOf(g.value);
      head[QStringLiteral("name")] = si >= 0 ? m_statuses.at(si).toMap().value(QStringLiteral("name")).toString() : g.value;
      head[QStringLiteral("category")] = si >= 0 ? statusCategory(g.value) : heap::board::defaultCategoryFor(g.value);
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
                    {QStringLiteral("category"), categories.at(i)},
                    {QStringLiteral("priority"), items.at(i).priority},
                    {QStringLiteral("label"), t.labels.isEmpty() ? QString() : t.labels.first().id},
                    {QStringLiteral("when"), dateOrNull(t.scheduledAt)},
                    {QStringLiteral("whenHasTime"), t.scheduledHasTime},
                    {QStringLiteral("due"), dateOrNull(heap::local::effectiveDueAt(t))},
                    {QStringLiteral("dueHasTime"), heap::local::effectiveDueHasTime(t)},
                    {QStringLiteral("repeats"), !t.recurrence.isEmpty()},
                    {QStringLiteral("archived"), t.archived},
                    {QStringLiteral("changed"), dateOrNull(t.statusChangedAt)},
                    {QStringLiteral("own"), src.at(i).own},
                    {QStringLiteral("profile"), src.at(i).profile}};
      r[QStringLiteral("provider")] = t.externalProvider;
      r[QStringLiteral("statusName")] = src.at(i).own ? columnDisplayName(t.status) : t.status;
      r[QStringLiteral("remoteStatus")] = t.externalMeta.status;
      if(t.externalProvider == QStringLiteral("jira")) {
        const auto parent = t.externalMeta.details.value(QStringLiteral("parent")).toObject();
        const auto type = parent.value(QStringLiteral("issueType")).toString().toLower();
        if(!parent.isEmpty() && type != QStringLiteral("epic") && type != QStringLiteral("эпик")) {
          if(tree) {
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
