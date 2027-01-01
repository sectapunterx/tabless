#include "AppController.h"
#include "TaskPlanIndex.h"

#include "plan/WorkLeft.h"

#include <algorithm>
#include <limits>

AppController* TaskPlanIndex::controller() const {
  return m_controller;
}

void TaskPlanIndex::setController(AppController* app) {
  if(m_controller == app) {
    return;
  }
  if(m_controller) {
    disconnect(m_controller, nullptr, this, nullptr);
    disconnect(m_controller->tasks(), nullptr, this, nullptr);
  }
  m_controller = app;
  if(app) {
    connect(app, &AppController::activeProfileChanged, this, &TaskPlanIndex::invalidate);
    connect(app, &AppController::statusesChanged, this, &TaskPlanIndex::invalidate);
    auto* model = app->tasks();
    connect(model, &TaskModel::modelReset, this, &TaskPlanIndex::invalidate);
    connect(model, &TaskModel::rowsInserted, this, &TaskPlanIndex::invalidate);
    connect(model, &TaskModel::rowsRemoved, this, &TaskPlanIndex::invalidate);
    connect(model, &TaskModel::dataChanged, this, [this](const QModelIndex&, const QModelIndex&, const QList<int>& roles) {
      if(roles.isEmpty() || roles.contains(TaskModel::BlocksRole) || roles.contains(TaskModel::StatusRole) ||
         roles.contains(TaskModel::ArchivedRole) || roles.contains(TaskModel::SomedayRole) || roles.contains(TaskModel::IdRole) ||
         roles.contains(TaskModel::ExternalUrlRole) || roles.contains(TaskModel::ExternalKeyRole) ||
         roles.contains(TaskModel::ExternalProviderRole)) {
        invalidate();
      } else if(roles.contains(TaskModel::TitleRole) || roles.contains(TaskModel::TrackedSecondsRole) ||
                roles.contains(TaskModel::EstimateMinutesRole)) {
        ++m_revision;
        emit changed();
      }
    });
  }
  invalidate();
}

void TaskPlanIndex::invalidate() {
  m_dirty = true;
  m_steps.clear();
  ++m_revision;
  emit changed();
}

const Task* TaskPlanIndex::task(const QString& id) const {
  if(!m_controller || id.isEmpty()) {
    return nullptr;
  }
  const auto* model = m_controller->tasks();
  const auto row = model->indexOfId(id);
  return row < 0 ? nullptr : &model->items().at(row);
}

const heap::plan::Dependencies& TaskPlanIndex::graph() const {
  if(m_dirty && m_controller) {
    m_graph = heap::plan::Dependencies::build(m_controller->tasks()->items(), m_controller->statuses());
    m_dirty = false;
  }
  return m_graph;
}

QVariantMap TaskPlanIndex::summary(const QString& id) const {
  if(!m_controller || id.isEmpty()) {
    return {};
  }
  const auto& links = graph();
  const bool held = links.held.contains(id);
  const auto waits = links.before.value(id);
  const auto blocks = links.after.value(id);
  if(waits.isEmpty() && blocks.isEmpty()) {
    return {};
  }
  const auto& first = waits.isEmpty() ? blocks.constFirst() : waits.constFirst();
  const auto* prior = waits.isEmpty() ? nullptr : task(waits.constFirst());
  const auto* later = blocks.isEmpty() ? nullptr : task(blocks.constFirst());
  const auto* next = prior ? prior : later;
  const auto* paused = held ? task(id) : nullptr;
  return {{"waits", waits.size()},
          {"blocks", blocks.size()},
          {"held", held},
          {"someday", paused && paused->someday},
          {"first", first},
          {"key", m_controller->displayKey(first)},
          {"afterKey", later ? m_controller->displayKey(later->id) : QString()},
          {"afterTitle", later ? later->title : QString()},
          {"title", next ? next->title : QString()}};
}

QVariantMap TaskPlanIndex::describe(const QString& id) const {
  const auto* t = task(id);
  if(!t) {
    return {};
  }
  const auto work = heap::plan::WorkLeft::forTask(*t);
  const auto& links = graph();
  return {{"id", id},
          {"key", m_controller->displayKey(id)},
          {"step", m_steps.value(id)},
          {"title", t->title},
          {"minutes", work.remaining()},
          {"someday", t->someday},
          {"held", links.held.contains(id)},
          {"waits", links.before.value(id).size()}};
}

// A step is the earliest wave in which work could begin. A fork has two
// equal numbers. A join waits for the longest path. Never number a cycle
// (e.g. imported links) or give the impression its jobs can be scheduled.
void TaskPlanIndex::numberSteps() const {
  const auto& links = graph();
  if(!m_steps.isEmpty() || links.after.isEmpty()) {
    return;
  }
  QStringList ready;
  QHash<QString, qsizetype> pending;
  for(auto it = links.after.cbegin(); it != links.after.cend(); ++it) {
    if(!links.before.contains(it.key())) {
      ready.append(it.key());
      m_steps.insert(it.key(), 1);
    }
  }
  for(auto it = links.before.cbegin(); it != links.before.cend(); ++it) {
    pending.insert(it.key(), it.value().size());
  }
  for(qsizetype i = 0; i < ready.size(); ++i) {
    const auto next = m_steps.value(ready.at(i)) + 1;
    const auto targets = links.after.value(ready.at(i));
    for(const auto& key : targets) {
      if(--pending[key] == 0) {
        ready.append(key);
        m_steps.insert(key, next);
      }
    }
  }
}

// Keep small connected groups stable as the pointer moves. If a link
// would run through another node or the group is large, show the selected
// task's immediate inputs and outputs, with the same global step numbers.
QVariantList TaskPlanIndex::diagram(const QString& focus) const {
  const auto& links = graph();
  const auto before = links.before.value(focus);
  const auto after = links.after.value(focus);
  if(before.isEmpty() && after.isEmpty()) {
    return {};
  }
  QStringList keys{focus};
  bool compact = true;
  constexpr auto maxSteps = 4;
  constexpr auto maxNodes = 10;
  for(qsizetype i = 0; i < keys.size() && compact; ++i) {
    const auto current = keys.at(i);
    const auto step = m_steps.value(current);
    const auto gather = [&](const QStringList& others, int adjacent) {
      for(const auto& key : others) {
        if(m_steps.value(key) != adjacent) {
          return false;
        }
        if(!keys.contains(key)) {
          if(keys.size() >= maxNodes) {
            return false;
          }
          keys.append(key);
        }
      }
      return true;
    };
    compact = step > 0 && step <= maxSteps && gather(links.before.value(current), step - 1) && gather(links.after.value(current), step + 1);
  }
  if(!compact) {
    return {};
  }
  // Source order, independent of the entry point, avoids flipping a fork
  // while following it. Use column-local indices for the drawing code.
  std::sort(keys.begin(), keys.end(), [this](const QString& a, const QString& b) {
    return m_controller->tasks()->indexOfId(a) < m_controller->tasks()->indexOfId(b);
  });
  QList<QStringList> lanes;
  for(const auto& key : std::as_const(keys)) {
    const auto step = m_steps.value(key);
    while(lanes.size() < step) {
      lanes.append(QStringList{});
    }
    lanes[step - 1].append(key);
  }
  QVariantList result;
  for(qsizetype i = 0; i < lanes.size(); ++i) {
    QVariantList lane;
    for(const auto& key : std::as_const(lanes.at(i))) {
      auto node = describe(key);
      QVariantList sources;
      const auto parents = links.before.value(key);
      for(const auto& parent : parents) {
        sources.append(lanes.at(i - 1).indexOf(parent));
      }
      node["inputs"] = sources;
      if(before.contains(key) || after.contains(key)) {
        const bool prior = before.contains(key);
        node["group"] = prior ? "before" : "after";
        node["imported"] = prior ? links.tracker.contains({key, focus}) : links.tracker.contains({focus, key});
      } else {
        node["group"] = key == focus ? "focus" : "related";
      }
      lane.append(node);
    }
    result.append(QVariant::fromValue(lane));
  }
  return result;
}

QVariantMap TaskPlanIndex::inspect(const QString& id) const {
  if(!task(id)) {
    return {};
  }
  const auto& links = graph();
  numberSteps();
  const auto waits = links.before.value(id);
  const auto blocks = links.after.value(id);
  QVariantList before;
  QVariantList after;
  for(const auto& key : waits) {
    auto row = describe(key);
    row["imported"] = links.tracker.contains({key, id});
    before.append(row);
  }
  for(const auto& key : blocks) {
    auto row = describe(key);
    row["imported"] = links.tracker.contains({id, key});
    after.append(row);
  }

  // Charge shared prerequisites once, even in a diamond. Imported or
  // concurrently merged links may contain a cycle, so never recurse.
  QStringList pending{id};
  QSet<QString> seen{id};
  QStringList found{id};
  bool canSchedule = true;
  const QSet<QString> direct(waits.cbegin(), waits.cend());
  QVariantList first;
  qint64 minutes = 0;
  int unknown = 0;
  int exhausted = 0;
  while(!pending.isEmpty()) {
    const auto key = pending.takeLast();
    const auto* current = task(key);
    if(!current) {
      continue;
    }
    const auto work = heap::plan::WorkLeft::forTask(*current);
    if(current->someday || current->local.reminder || links.held.contains(key)) {
      canSchedule = false;
    }
    minutes += work.remaining();
    unknown += work.estimate == 0;
    exhausted += work.exhausted();
    if(key != id && !links.waiting(key) && !direct.contains(key)) {
      first.append(describe(key));
    }
    const auto more = links.before.value(key);
    for(const auto& upstream : more) {
      if(!seen.contains(upstream)) {
        seen.insert(upstream);
        found.append(upstream);
        pending.append(upstream);
      }
    }
  }
  if(canSchedule && found.size() > 1 && m_steps.contains(id)) {
    std::stable_sort(found.begin(), found.end(), [this](const QString& a, const QString& b) {
      return m_steps.value(a) < m_steps.value(b);
    });
  } else {
    found.clear();
  }
  auto out = describe(id);
  out["diagram"] = diagram(id);
  out["order"] = found;
  out["before"] = before;
  out["after"] = after;
  out["first"] = first;
  out["chainSize"] = seen.size();
  out["chainMinutes"] = qMin<qint64>(minutes, std::numeric_limits<int>::max());
  out["unknown"] = unknown;
  out["exhaustedCount"] = exhausted;
  return out;
}

QVariantList TaskPlanIndex::released(const QStringList& completed) const {
  QVariantList rows;
  QSet<QString> seen;
  for(const auto& id : completed) {
    const auto* source = task(id);
    if(!source || source->archived || m_controller->statusCategory(source->status) != QLatin1String("done")) {
      continue;
    }
    const auto targets = graph().completed.value(id);
    for(const auto& key : targets) {
      if(!seen.contains(key) && !graph().waiting(key)) {
        seen.insert(key);
        rows.append(describe(key));
      }
    }
  }
  return rows;
}
