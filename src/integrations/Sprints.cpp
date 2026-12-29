#include "integrations/Sprints.h"
#include "integrations/TrackerFields.h"
#include "local/IssueIndex.h"

#include <QHash>
#include <QJsonObject>

#include <algorithm>

namespace heap::integrations {

namespace {

QDate localDate(const QJsonValue& v) {
  const QDateTime at = parseTrackerTimestamp(v);
  return at.isValid() ? at.toLocalTime().date() : QDate();
}

}  // namespace

SprintMarker sprintOf(const Task& t) {
  const QJsonObject s = t.externalMeta.details.value(QStringLiteral("sprint")).toObject();
  SprintMarker m;
  m.name = s.value(QStringLiteral("name")).toString();
  if(m.name.isEmpty()) {
    return {};
  }
  m.state = s.value(QStringLiteral("state")).toString();
  m.start = localDate(s.value(QStringLiteral("start")));
  m.end = localDate(s.value(QStringLiteral("end")));
  m.site = local::IssueIndex::site(t.externalUrl);
  m.id = s.value(QStringLiteral("id")).toVariant().toString().trimmed();
  // Imported old profiles may lack the ID. Keep legacy grouping inside
  // a known installation. Without a trusted site, keep cards separate.
  const QChar sep(0x1f);
  const auto scope = m.site.isEmpty() ? QStringLiteral("local:") + t.id : m.site;
  m.key =
      scope + sep +
      (m.id.isEmpty() ? m.name + sep + m.start.toString(Qt::ISODate) + sep + m.end.toString(Qt::ISODate) : QStringLiteral("id:") + m.id);
  return m;
}

QVector<SprintMarker> sprintMarkers(const QVector<Task>& tasks, const QDate& from, const QDate& to) {
  QVector<SprintMarker> out;
  QHash<QString, qsizetype> at;
  QHash<QString, int> names;
  for(const Task& t : tasks) {
    if(t.archived) {
      continue;
    }
    const SprintMarker m = sprintOf(t);
    if(m.name.isEmpty() || !m.end.isValid() || m.end < from || m.end > to) {
      continue;
    }
    const QString& key = m.key;
    const auto it = at.constFind(key);
    if(it != at.constEnd()) {
      ++out[*it].tasks;
      continue;
    }
    at.insert(key, out.size());
    ++names[m.name];
    SprintMarker added = m;
    added.tasks = 1;
    out.append(added);
  }
  for(auto& m : out) {
    m.ambiguous = names.value(m.name) > 1;
  }
  std::sort(out.begin(), out.end(), [](const SprintMarker& a, const SprintMarker& b) {
    if(a.end != b.end) {
      return a.end < b.end;
    }
    return a.name != b.name ? a.name < b.name : a.key < b.key;
  });
  return out;
}

SprintMarker currentSprint(const QVector<Task>& tasks, const QDate& today) {
  SprintMarker best;
  for(const Task& t : tasks) {
    if(t.archived) {
      continue;
    }
    const SprintMarker m = sprintOf(t);
    if(m.name.isEmpty() || m.state != QLatin1String("active") || (m.end.isValid() && m.end < today)) {
      continue;
    }
    if(best.name.isEmpty() || (m.end.isValid() && (!best.end.isValid() || m.end < best.end))) {
      best = m;
    }
  }
  return best;
}

}  // namespace heap::integrations
