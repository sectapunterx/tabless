#include "FieldCount.h"
#include "StateSerializer.h"

#include "sync/SyncSerializer.h"

#include <QJsonDocument>
#include <QJsonValue>
#include <QSet>

#include <algorithm>
#include <utility>

namespace heap::sync {

namespace {

bool validTrackerDrafts(const QJsonValue& local) {
  if(local.isUndefined()) {
    return true;
  }
  if(!local.isObject()) {
    return false;
  }
  const auto fields = local.toObject();
  if(fields.contains("commentDraft") && !fields.value("commentDraft").isString()) {
    return false;
  }
  for(const auto* name : {"trackerDrafts", "issueDrafts", "reviewDrafts", "reviewLinks", "worklogs"}) {
    const auto value = fields.value(QLatin1String(name));
    if(value.isUndefined()) {
      continue;
    }
    if(!value.isObject()) {
      return false;
    }
    const auto records = value.toObject();
    const bool history = QLatin1String(name) == QLatin1String("worklogs");
    for(const auto& item : records) {
      if(history ? !item.isArray() : !item.isObject()) {
        return false;
      }
    }
  }
  return true;
}

// Kept in lockstep with src/StateSerializer.cpp: a field that only one of the
// two serializers knows about is a field the sync transport will drop (HEAP-131).
static_assert(heap::meta::fieldCount<TaskLink>() == 2,
              "TaskLink gained or lost a field. Update linksToJson/linksFromJson here AND in "
              "src/StateSerializer.cpp, extend makeFullTask() in tests/test_roundtrip.cpp, "
              "then bump this count.");
static_assert(heap::meta::fieldCount<Attachment>() == 4,
              "Attachment gained or lost a field. Update attachmentsToJson/attachmentsFromJson here AND in "
              "src/StateSerializer.cpp, extend makeFullTask() in tests/test_roundtrip.cpp, "
              "then bump this count.");
static_assert(heap::meta::fieldCount<Task>() == 30,
              "Task gained or lost a field. Update taskToJson/taskFromJson here AND in "
              "src/StateSerializer.cpp, extend makeFullTask() in tests/test_roundtrip.cpp, "
              "then bump this count.");
static_assert(heap::meta::fieldCount<ExternalMeta>() == 22,
              "ExternalMeta gained or lost a field. Update externalMetaToJson/FromJson here AND "
              "in src/StateSerializer.cpp, extend makeFullTask() in tests/test_roundtrip.cpp, "
              "then bump this count.");

QString dateTimeToStr(const QDateTime& dt) {
  return dt.isValid() ? dt.toString(Qt::ISODateWithMs) : QString();
}

QJsonArray labelsToJson(const QVector<Label>& labels) {
  QJsonArray a;
  for(const Label& l : labels) {
    QJsonObject o;
    o[QStringLiteral("id")] = l.id;
    o[QStringLiteral("color")] = l.color;
    a.append(o);
  }
  return a;
}

QJsonArray linksToJson(const QVector<TaskLink>& links) {
  QJsonArray a;
  for(const TaskLink& l : links) {
    QJsonObject o;
    o[QStringLiteral("type")] = l.type;
    o[QStringLiteral("targetId")] = l.targetId;
    a.append(o);
  }
  return a;
}

QJsonArray attachmentsToJson(const QVector<Attachment>& xs) {
  QJsonArray a;
  for(const Attachment& x : xs) {
    QJsonObject o;
    o[QStringLiteral("id")] = x.id;
    o[QStringLiteral("name")] = x.name;
    o[QStringLiteral("size")] = static_cast<double>(x.size);
    o[QStringLiteral("mime")] = x.mime;
    a.append(o);
  }
  return a;
}

}  // namespace

QJsonArray SyncSerializer::sortedById(const QJsonArray& arr) {
  QVector<QJsonObject> items;
  items.reserve(arr.size());
  for(const QJsonValue& v : arr) {
    items.append(v.toObject());
  }
  std::stable_sort(items.begin(), items.end(), [](const QJsonObject& a, const QJsonObject& b) {
    return a.value(QStringLiteral("id")).toString() < b.value(QStringLiteral("id")).toString();
  });
  QJsonArray out;
  for(const QJsonObject& o : items) {
    out.append(o);
  }
  return out;
}

// ── Task ──
// Every field is emitted unconditionally: this file feeds a 3-way merge, and a
// key that disappears when its value is default is a key the merger reads as
// "deleted on the other side".
QJsonObject SyncSerializer::taskToJson(const Task& t) {
  QJsonObject o = t.extra;  // unknown keys first, so every known one overwrites
  o[QStringLiteral("id")] = t.id;
  o[QStringLiteral("formerIds")] = QJsonArray::fromStringList(t.formerIds);
  o[QStringLiteral("title")] = t.title;
  o[QStringLiteral("desc")] = t.desc;
  o[QStringLiteral("priority")] = t.priority;
  o[QStringLiteral("status")] = t.status;
  o[QStringLiteral("scheduledAt")] = dateTimeToStr(t.scheduledAt);
  o[QStringLiteral("dueAt")] = dateTimeToStr(t.dueAt);
  o[QStringLiteral("scheduledHasTime")] = t.scheduledHasTime;
  o[QStringLiteral("dueHasTime")] = t.dueHasTime;
  o[QStringLiteral("branch")] = t.branch;
  o[QStringLiteral("statusChangedAt")] = dateTimeToStr(t.statusChangedAt);
  o[QStringLiteral("archived")] = t.archived;
  o[QStringLiteral("trackedSeconds")] = t.trackedSeconds;
  o[QStringLiteral("timerStartedAt")] = dateTimeToStr(t.timerStartedAt);
  o[QStringLiteral("recurrence")] = t.recurrence;
  o[QStringLiteral("externalId")] = t.externalId;
  o[QStringLiteral("externalUrl")] = t.externalUrl;
  o[QStringLiteral("externalProvider")] = t.externalProvider;
  o[QStringLiteral("labels")] = labelsToJson(t.labels);
  if(t.scheduledMinutes > 0) {
    o[QStringLiteral("scheduledMinutes")] = t.scheduledMinutes;
  }
  o[QStringLiteral("estimateMinutes")] = t.estimateMinutes;
  o[QStringLiteral("someday")] = t.someday;
  o[QStringLiteral("assignee")] = t.assignee;
  o[QStringLiteral("rank")] = t.rank;
  o[QStringLiteral("links")] = linksToJson(t.links);
  o[QStringLiteral("attachments")] = attachmentsToJson(t.attachments);
  // Tracker metadata (HEAP-117). Nested, and its timestamps are deliberately
  // not named `updatedAt`/`createdAt`: JsonMerger reads those names at a task's
  // top level as heap's own last-write clock, and it applies "earlier wins" to
  // a `createdAt` at any depth.
  QJsonObject meta;
  meta[QStringLiteral("author")] = t.externalMeta.author;
  meta[QStringLiteral("issueType")] = t.externalMeta.issueType;
  meta[QStringLiteral("project")] = t.externalMeta.project;
  meta[QStringLiteral("milestone")] = t.externalMeta.milestone;
  meta[QStringLiteral("commentCount")] = t.externalMeta.commentCount;
  meta[QStringLiteral("remoteCreatedAt")] = dateTimeToStr(t.externalMeta.createdAt);
  meta[QStringLiteral("remoteUpdatedAt")] = dateTimeToStr(t.externalMeta.updatedAt);
  meta[QStringLiteral("remoteDueAt")] = dateTimeToStr(t.externalMeta.dueAt);
  meta[QStringLiteral("crossProject")] = t.externalMeta.crossProject;
  meta[QStringLiteral("remoteStatus")] = t.externalMeta.status;
  meta[QStringLiteral("remoteTitle")] = t.externalMeta.title;
  meta[QStringLiteral("remoteBody")] = t.externalMeta.body;
  meta[QStringLiteral("remoteColumn")] = t.externalMeta.column;
  meta[QStringLiteral("unsyncedStatus")] = t.externalMeta.unsyncedStatus;
  meta[QStringLiteral("goneUpstream")] = t.externalMeta.goneUpstream;
  meta[QStringLiteral("remoteScope")] = t.externalMeta.scope;
  meta[QStringLiteral("outOfScope")] = t.externalMeta.outOfScope;
  meta[QStringLiteral("remotePriority")] = t.externalMeta.priority;
  meta[QStringLiteral("remoteLabels")] = QJsonArray::fromStringList(t.externalMeta.labels);
  meta[QStringLiteral("conflicts")] = QJsonArray::fromStringList(t.externalMeta.conflicts);
  meta[QStringLiteral("pushQueued")] = t.externalMeta.pushQueued;
  meta[QStringLiteral("remoteDetails")] = t.externalMeta.details;
  o[QStringLiteral("externalMeta")] = meta;
  // The local layer (APP-244): every key, like the rest of this form. Its
  // checklist, tags and links carry ids, so JsonMerger merges them per item.
  o[QStringLiteral("local")] = heap::local::toJson(t.local, /*compact=*/false);
  return o;
}

Task SyncSerializer::taskFromJson(const QJsonObject& o) {
  return state::taskFromJson(o);
}

QJsonObject SyncSerializer::personToJson(const Person& p) {
  return state::peopleToJson({p}).first().toObject();
}

Person SyncSerializer::personFromJson(const QJsonObject& o) {
  return state::peopleFromJson(QJsonArray{o}).value(0);
}

QJsonObject SyncSerializer::eventToJson(const CalEvent& e) {
  return state::eventToJson(e);
}

CalEvent SyncSerializer::eventFromJson(const QJsonObject& o) {
  return state::eventFromJson(o);
}

QByteArray SyncSerializer::serializeProfile(const Profile& p) {
  return QJsonDocument(profileToJson(p)).toJson(QJsonDocument::Indented);
}

QJsonObject SyncSerializer::profileToJson(const Profile& p) {
  // Start with the live profile contract. The previous projection only stored
  // the active editor text and could silently replace a whole notebook with it.
  Profile content = p;
  content.tasks.clear();
  QJsonObject root = state::profileToJson(content);
  root["syncFormat"] = 2;
  // Sort references before building the JSON array. Sorting the JSON objects
  // looked up and decoded both ids on every comparison.
  QVector<const Task*> ordered;
  ordered.reserve(p.tasks.size());
  for(const Task& t : p.tasks) {
    ordered.append(&t);
  }
  std::stable_sort(ordered.begin(), ordered.end(), [](const Task* a, const Task* b) {
    return a->id < b->id;
  });
  QJsonArray tasks;
  for(const Task* task : std::as_const(ordered)) {
    tasks.append(taskToJson(*task));
  }
  root["tasks"] = tasks;
  root["people"] = sortedById(root["people"].toArray());
  // Order of columns and saved views is user data. Empty collections are
  // explicit, so "removed the last item" differs from an old writer.
  for(const auto* name : {"notes", "docPages", "waitingOn", "statusLog", "savedViews"}) {
    if(!root.contains(QLatin1String(name))) {
      root.insert(QLatin1String(name), QJsonArray{});
    }
  }
  if(p.notes.isEmpty() && !p.notesState.isEmpty()) {
    root["notesState"] = p.notesState;
  }
  if(!p.docsState.isEmpty() && !root.contains("docs")) {
    root["docsState"] = p.docsState;
  }
  return root;
}

std::optional<Profile> SyncSerializer::deserializeProfile(const QByteArray& json) {
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isObject()) {
    return std::nullopt;
  }
  return profileFromJson(doc.object());
}

std::optional<Profile> SyncSerializer::profileFromJson(QJsonObject root) {
  const int format = root.take("syncFormat").toInt(1);
  if(format < 1 || format > 2 || !root.value("id").isString()) {
    return std::nullopt;
  }
  for(const auto* key : {"tasks", "people", "statuses", "notes", "docPages", "savedViews", "statusLog", "waitingOn"}) {
    const auto arr = root.value(QLatin1String(key));
    if(format == 1 && arr.isUndefined()) {
      continue;
    }
    if(!arr.isArray()) {
      return std::nullopt;
    }
    const bool keyed = QLatin1String(key) != QLatin1String("statusLog") && QLatin1String(key) != QLatin1String("waitingOn");
    QSet<QString> seen;
    const auto values = arr.toArray();
    for(const auto& value : values) {
      const QString id = value.toObject().value("id").toString();
      if(!value.isObject() || (keyed && (id.isEmpty() || seen.contains(id)))) {
        return std::nullopt;
      }
      if(QLatin1String(key) == QLatin1String("tasks") && !validTrackerDrafts(value.toObject().value("local"))) {
        return std::nullopt;
      }
      seen.insert(id);
    }
  }
  if(root.contains("docs") && !root.value("docs").isObject()) {
    return std::nullopt;
  }
  const QString legacyNotes = root.take("notesState").toString();
  const QString legacyDocs = root.take("docsState").toString();
  Profile p = state::profileFromJson(root);
  if(p.notes.isEmpty()) {
    p.notesState = legacyNotes;
  } else {
    for(const Note& n : std::as_const(p.notes)) {
      if(n.id == p.activeNoteId) {
        p.notesState = n.body;
        break;
      }
    }
  }
  if(p.docsState.isEmpty()) {
    p.docsState = legacyDocs;
  }
  return p;
}

QByteArray SyncSerializer::serializeEvents(const QVector<CalEvent>& events) {
  const QJsonObject root{{"events", sortedById(state::eventsToJson(events))}};
  return QJsonDocument(root).toJson(QJsonDocument::Indented);
}

QVector<CalEvent> SyncSerializer::deserializeEvents(const QByteArray& json) {
  return state::eventsFromJson(QJsonDocument::fromJson(json).object().value("events").toArray());
}

}  // namespace heap::sync
