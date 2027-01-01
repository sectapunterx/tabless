#pragma once

#include "Models.h"

#include "board/ColumnCategory.h"
#include "local/IssueIndex.h"

#include <QHash>
#include <QJsonArray>
#include <QSet>
#include <QStringList>

#include <optional>

namespace heap::plan {

// Links are directional and scoped to one profile. A folded, filtered or
// deferred prerequisite still exists. Completing or archiving it clears the
// wait without rewriting the link, so that reopening also works.
template<typename Visitor>
void forEachDependency(const QVector<Task>& tasks, const Visitor& visit) {
  std::optional<local::IssueIndex> issues;
  for(const auto& source : tasks) {
    for(const auto& link : source.links) {
      if(link.type == QLatin1String("blocks") && !link.targetId.isEmpty() && source.id != link.targetId) {
        visit(source, link.targetId, false);
      }
    }
    // Only explicit, directional Jira Blocks links backed by two unambiguous
    // cards on this site. Never infer a dependency from a key in text, a
    // parent, a review reference, or an arbitrary translated relationship.
    const auto& meta = source.externalMeta;
    if(source.externalProvider != QLatin1String("jira") || meta.goneUpstream || meta.outOfScope || !meta.details.contains("links") ||
       local::IssueIndex::site(source.externalUrl).isEmpty()) {
      continue;
    }
    const auto links = meta.details.value("links").toArray();
    bool checked = false;
    for(const auto& entry : links) {
      const auto issue = entry.toObject();
      const auto type = issue.value("type").toString().trimmed().toCaseFolded();
      const auto direction = issue.value("direction").toString();
      const auto label = issue.value("label").toString().trimmed().toCaseFolded();
      if((type != QLatin1String("blocks") && type != QStringLiteral("блокирует")) ||
         (direction != QLatin1String("inward") && direction != QLatin1String("outward")) ||
         (direction == QLatin1String("inward") && (label == QLatin1String("blocks") || label == QStringLiteral("блокирует"))) ||
         (direction == QLatin1String("outward") && (label == QLatin1String("is blocked by") || label == QStringLiteral("блокируется")))) {
        continue;
      }
      if(!issues) {
        issues.emplace(tasks);
      }
      if(!checked) {
        // A duplicate source key is as ambiguous as a duplicate target.
        const auto row = issues->resolve(source, {{"key", externalKeyOf(source)}, {"url", source.externalUrl}});
        if(row < 0 || &tasks.at(row) != &source) {
          break;
        }
        checked = true;
      }
      const int row = issues->resolve(source, issue);
      if(row < 0) {
        continue;
      }
      const auto& other = tasks.at(row);
      if(other.id == source.id || other.externalMeta.goneUpstream || other.externalMeta.outOfScope ||
         meta.scope != other.externalMeta.scope) {
        continue;
      }
      if(direction == QLatin1String("inward")) {
        visit(other, source.id, true);
      } else {
        visit(source, other.id, true);
      }
    }
  }
}

// Never scan all tasks from individual board delegates. Build both directions
// in one pass, including the blockers in columns outside the viewport.
struct Dependencies {
  QHash<QString, QStringList> before;
  QHash<QString, QStringList> after;
  QHash<QString, QStringList> completed;
  QSet<QPair<QString, QString>> tracker;
  QSet<QString> held;

  static Dependencies build(const QVector<Task>& tasks, const QVariantList& statuses) {
    Dependencies graph;
    const auto stages = board::columnStages(statuses);
    QSet<QString> open;
    open.reserve(tasks.size());
    for(const auto& t : tasks) {
      const auto category = board::stageFor(stages, t.status).category;
      if(t.archived || category == QLatin1String("done")) {
        continue;
      }
      open.insert(t.id);
      if(t.someday || category == QLatin1String("blocked")) {
        graph.held.insert(t.id);
      }
    }
    QSet<QPair<QString, QString>> seen;
    forEachDependency(tasks, [&](const Task& source, const QString& to, bool imported) {
      if(source.archived || !open.contains(to)) {
        return;
      }
      const auto edge = qMakePair(source.id, to);
      if(imported) {
        graph.tracker.insert(edge);
      }
      if(seen.contains(edge)) {
        return;
      }
      seen.insert(edge);
      if(!open.contains(source.id)) {
        graph.completed[source.id].append(to);
        return;
      }
      graph.before[to].append(source.id);
      graph.after[source.id].append(to);
    });
    return graph;
  }

  bool waiting(const QString& id) const {
    return before.contains(id) || held.contains(id);
  }

  // Only a *last* prerequisite actually makes a task available.
  int releases(const QString& id) const {
    int total = 0;
    const auto targets = after.value(id);
    for(const auto& target : targets) {
      if(before.value(target).size() == 1 && !held.contains(target)) {
        ++total;
      }
    }
    return total;
  }
};

}  // namespace heap::plan
