#include "StateSerializer.h"

#include "local/Sessions.h"
#include "notes/MeetingNotes.h"
#include "notes/NoteLinks.h"
#include "profile/ProfileArchive.h"
#include "storage/Attachments.h"

#include <QCryptographicHash>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QSet>

#include <algorithm>
#include <utility>

namespace heap::profiles {

namespace {
namespace att = heap::attachments;

QJsonArray attachmentsForExport(const Profile& p, const QVector<CalEvent>& events, const QString& directory, Export& result) {
  QSet<QString> refs;
  att::collectProfileRefs(p, &refs);
  const att::Store store(directory);
  // The names a task kept for its files, so a file only a note links still
  // gets a sensible one from the note's label.
  QHash<QString, ::Attachment> meta;
  for(const ::Task& t : p.tasks) {
    for(const ::Attachment& a : t.attachments) {
      meta.insert(a.id, a);
    }
  }
  const auto labelsFrom = [&](const QString& text) {
    const QHash<QString, QString> labels = att::refLabelsIn(text);
    for(auto it = labels.cbegin(); it != labels.cend(); ++it) {
      refs.insert(it.key());
      if(!meta.contains(it.key()) && !it.value().isEmpty()) {
        meta.insert(it.key(), ::Attachment{it.key(), it.value(), 0, QString()});
      }
    }
  };
  for(const Note& n : p.notes) {
    labelsFrom(n.body);
  }
  for(const DocPage& d : p.docPages) {
    labelsFrom(d.body);
  }
  for(const CalEvent& event : events) {
    labelsFrom(event.notes);
  }
  QStringList ids(refs.cbegin(), refs.cend());
  ids.sort();
  qint64 total = 0;
  QStringList present;
  for(const QString& id : ids) {
    const qint64 size = store.sizeOf(id);
    if(size >= 0) {
      total += size;
      present.append(id);
    } else {
      ++result.missing;
    }
  }
  QJsonArray out;
  if(total > att::kMaxExportBytes) {
    result.omittedBytes = total;
    result.overLimit = static_cast<int>(present.size());
    return out;
  }
  qint64 remaining = att::kMaxExportBytes;
  for(const QString& id : std::as_const(present)) {
    if(!store.contains(id)) {
      ++result.missing;
      continue;
    }
    QFile file(store.pathFor(id));
    if(!file.open(QIODevice::ReadOnly)) {
      ++result.missing;
      continue;
    }
    const QByteArray bytes = file.read(remaining + 1);
    if(bytes.size() > remaining || bytes.size() != file.size() || file.error() != QFileDevice::NoError ||
       att::idFor(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256), id) != id) {
      ++result.missing;
      continue;
    }
    remaining -= bytes.size();
    const ::Attachment a = meta.value(id, ::Attachment{id, id, 0, QString()});
    QJsonObject o;
    o["id"] = id;
    o["name"] = a.name.isEmpty() ? id : a.name;
    o["mime"] = a.mime.isEmpty() ? att::mimeFor(id) : a.mime;
    o["size"] = static_cast<double>(bytes.size());
    o["data"] = QString::fromLatin1(bytes.toBase64());
    out.append(o);
  }
  return out;
}

QHash<QString, QString> importAttachmentBlobs(const QJsonArray& blobs, const QString& directory, bool ru, QStringList* problems) {
  const att::Store store(directory);
  QHash<QString, QString> remap;
  for(const auto& v : blobs) {
    const QJsonObject o = v.toObject();
    const QString claimed = o.value("id").toString();
    QString name = o.value("name").toString();
    if(name.trimmed().isEmpty()) {
      name = claimed;
    }
    // Never a path: the name is metadata, the id is recomputed from the bytes.
    name = QFileInfo(name).fileName();
    if(!att::isValidId(claimed) || !o.value("data").isString()) {
      problems->append(att::errorText(att::AddResult::Unreadable, name, ru));
      continue;
    }
    const QByteArray b64 = o.value("data").toString().toLatin1();
    // A base64 string four thirds the size of the cap is the cap.
    if(b64.size() > att::kMaxFileBytes / 3 * 4 + 4) {
      problems->append(att::errorText(att::AddResult::TooLarge, name, ru));
      continue;
    }
    const auto decoded = QByteArray::fromBase64Encoding(b64, QByteArray::AbortOnBase64DecodingErrors);
    if(!decoded || (o.contains("size") && o.value("size").toInteger(-1) != (*decoded).size())) {
      problems->append(att::errorText(att::AddResult::Unreadable, name, ru));
      continue;
    }
    // The stored name decides the extension, and with it the id: keep the
    // claimed id's extension when the name lost it.
    if(att::isValidId(claimed) && att::extensionOf(name) != att::extensionOf(claimed) && !att::extensionOf(claimed).isEmpty()) {
      name += QLatin1Char('.') + att::extensionOf(claimed);
    }
    const att::AddResult r = store.addBytes(*decoded, name, o.value("mime").toString());
    if(!r.ok()) {
      problems->append(att::errorText(r.error, name, ru));
      continue;
    }
    if(att::isValidId(claimed) && claimed != r.attachment.id) {
      remap.insert(claimed, r.attachment.id);
    }
  }
  return remap;
}

bool validProfileExportShape(const QJsonObject& root, const QJsonObject& profile) {
  if(profile.isEmpty() || (profile.contains("docs") && !profile.value("docs").isObject())) {
    return false;
  }
  const auto docs = profile.value("docs").toObject();
  for(const auto* name : {"sections", "contacts", "snippets"}) {
    if(docs.contains(name) && !docs.value(name).isArray()) {
      return false;
    }
    const auto entries = docs.value(name).toArray();
    for(const auto& item : entries) {
      if(!item.isObject()) {
        return false;
      }
    }
  }
  const auto sections = docs.value("sections").toArray();
  for(const auto& section : sections) {
    const auto items = section.toObject().value("items");
    if(!items.isUndefined() && !items.isArray()) {
      return false;
    }
  }
  if(root.value("schemaVersion").toInt() > heap::state::kSchemaVersion ||
     (root.contains("attachments") && !root.value("attachments").isArray())) {
    return false;
  }
  for(const auto* name : {"tasks", "notes", "docPages", "statuses", "savedViews", "events", "people"}) {
    const auto value = profile.value(QLatin1String(name));
    if(value.isUndefined() ||
       (QLatin1String(name) == QLatin1String("notes") && value.isString() && root.value("schemaVersion").toInt(7) < 8)) {
      continue;
    }
    if(!value.isArray()) {
      return false;
    }
    const auto rows = value.toArray();
    QSet<QString> ids;
    for(const auto& row : rows) {
      const QString id = row.toObject().value("id").toString();
      if(!row.isObject() || id.trimmed().isEmpty() || ids.contains(id)) {
        return false;
      }
      ids.insert(id);
    }
  }
  return true;
}

}  // namespace

void retarget(Profile& profile, const QString& id) {
  const QString previous = profile.id;
  if(previous == id) {
    return;
  }
  profile.id = id;
  if(!previous.isEmpty()) {
    for(Task& task : profile.tasks) {
      for(LocalLink& link : task.local.related) {
        if(link.profileId == previous) {
          link.profileId = id;
        }
      }
    }
  }
}

int freezeTimers(Profile& profile, const QDateTime& captured) {
  int stopped = 0;
  for(Task& task : profile.tasks) {
    if(!task.timerStartedAt.isValid()) {
      continue;
    }
    // Never let an old archive accrue hours while it sits on disk. A bare
    // profile may lack an export timestamp. Keep recorded time in that case.
    if(captured.isValid() && captured > task.timerStartedAt && captured <= QDateTime::currentDateTime()) {
      local::sessions::adoptTotal(task.local.sessions, task.trackedSeconds);
      local::sessions::record(task.local.sessions, task.timerStartedAt, captured);
      // Re-reading the same snapshot must reproduce the same session.
      task.local.sessions.last().id =
          QStringLiteral("archive-%1-%2").arg(task.timerStartedAt.toMSecsSinceEpoch()).arg(captured.toMSecsSinceEpoch());
      task.trackedSeconds = local::sessions::total(task.local.sessions);
    }
    task.timerStartedAt = {};
    ++stopped;
  }
  return stopped;
}

QString restoredVaultHash(const QString& source, const QString& path, const Note* live) {
  // The last file we actually acknowledged is the comparison base. If the
  // note was deleted or the link changed, require a review on divergence.
  return live && !path.isEmpty() && source == live->vaultSource && path == live->vaultPath ? live->vaultHash : QString();
}

void prepareRestoredState(QJsonObject& root, const QDateTime& at, const QVector<Profile>& live) {
  // Leave the archive and unrelated JSON values intact. Running timers
  // need a closed session and linked notes need today's file baseline.
  QHash<QString, const Profile*> byProfile;
  for(const Profile& p : live) {
    byProfile.insert(p.id, &p);
  }
  auto profiles = root.value("profiles").toArray();
  bool changed = false;
  for(auto&& profileRow : profiles) {
    auto profile = profileRow.toObject();
    auto tasks = profile.value("tasks").toArray();
    bool profileChanged = false;
    for(auto&& taskRow : tasks) {
      auto task = taskRow.toObject();
      if(!task.contains("timerStartedAt")) {
        continue;
      }
      Profile single;
      single.tasks.append(state::taskFromJson(task));
      freezeTimers(single, at);
      const auto frozen = state::taskToJson(single.tasks.first());
      task.remove("timerStartedAt");
      for(const auto* key : {"local", "trackedSeconds"}) {
        if(frozen.contains(key)) {
          task[key] = frozen.value(key);
        }
      }
      taskRow = task;
      profileChanged = true;
    }
    if(profileChanged) {
      profile["tasks"] = tasks;
    }
    auto notes = profile.value("notes").toArray();
    if(!notes.isEmpty()) {
      QHash<QString, const Note*> byId;
      if(const auto* current = byProfile.value(profile.value("id").toString())) {
        for(const Note& n : current->notes) {
          if(!n.vaultPath.isEmpty()) {
            byId.insert(n.id, &n);
          }
        }
      }
      bool notesChanged = false;
      for(auto&& noteRow : notes) {
        auto note = noteRow.toObject();
        if(!note.contains("vaultPath")) {
          continue;
        }
        const QString base = restoredVaultHash(
            note.value("vaultSource").toString(), note.value("vaultPath").toString(), byId.value(note.value("id").toString()));
        if(note.value("vaultHash").toString() != base) {
          if(base.isEmpty()) {
            note.remove("vaultHash");
          } else {
            note["vaultHash"] = base;
          }
          noteRow = note;
          notesChanged = true;
        }
      }
      if(notesChanged) {
        profile["notes"] = notes;
        profileChanged = true;
      }
    }
    if(profileChanged) {
      profileRow = profile;
      changed = true;
    }
  }
  if(changed) {
    root["profiles"] = profiles;
  }
}

Export pack(const Profile& p, const QVector<CalEvent>& events, const QString& directory, const QString& version) {
  Export result;
  QJsonObject profObj = heap::state::profileToJson(p);

  // Events live in the global pool, so profileToJson() cannot see them — a
  // profile export used to silently drop the whole calendar. Include the
  // events attributed to this profile so the export is a complete snapshot;
  // import re-attributes them to the (possibly re-slugged) imported profile.
  QVector<CalEvent> profileEvents;
  for(const CalEvent& e : events) {
    if(e.profileId == p.id) {
      profileEvents.append(e);
    }
  }
  profObj["events"] = heap::state::eventsToJson(profileEvents);

  QJsonObject root;
  root["schemaVersion"] = heap::state::kSchemaVersion;
  root["kind"] = "todocpp.profile";
  // Which build wrote it, for the import preview (R3-080).
  root["appVersion"] = version;
  root["exportedAt"] = QDateTime::currentDateTime().toString(Qt::ISODate);
  root["profile"] = profObj;
  const QJsonArray files = attachmentsForExport(p, profileEvents, directory, result);
  if(!files.isEmpty()) {
    root["attachments"] = files;
  }
  if(result.overLimit || result.missing) {
    root["attachmentsOmitted"] = result.overLimit + result.missing;
  }
  result.bytes = QJsonDocument(root).toJson(QJsonDocument::Indented);
  return result;
}

// A file that fails profile import must never authorize the replacement of
// edits made while the main file is inaccessible. Check in one pass so a
// large calendar is not rescanned once per profile.
bool validRecoveryProfiles(const QJsonObject& root) {
  const auto events = root.value("events");
  if(!events.isUndefined() && !events.isArray()) {
    return false;
  }
  QHash<QString, QJsonArray> calendars;
  const auto rows = events.toArray();
  for(const auto& row : rows) {
    if(!row.isObject()) {
      return false;
    }
    calendars[row.toObject().value("profileId").toString()].append(row);
  }
  QSet<QString> ids;
  const auto profiles = root.value("profiles").toArray();
  for(const auto& row : profiles) {
    auto entry = row.toObject();
    const auto id = entry.value("id").toString();
    if(id.trimmed().isEmpty() || ids.contains(id) || entry.contains("events")) {
      return false;
    }
    ids.insert(id);
    entry["events"] = calendars.value(id);
    if(!validProfileExportShape(root, entry)) {
      return false;
    }
  }
  return ids.contains(root.value("activeProfileId").toString());
}

namespace {
// Recovery copies contain all local profiles. Only an explicit preview
// selects one of them. A raw, single-profile import never picks a default.
bool pickRecovery(const QJsonObject& root, const QString& requested, QJsonObject& object, QVariantMap& summary) {
  const auto selected = requested.isEmpty() ? root.value("activeProfileId").toString() : requested;
  if(selected.isEmpty() || !root.value("events").isArray() || root.contains("attachments") || root.contains("profile") ||
     root.value("schemaVersion").toInt() < 3 || root.value("schemaVersion").toInt() > state::kSchemaVersion) {
    return false;
  }
  const auto profiles = root.value("profiles").toArray();
  QSet<QString> ids;
  QHash<QString, int> names;
  for(const auto& item : profiles) {
    auto entry = item.toObject();
    const auto id = entry.value("id").toString();
    if(id.trimmed().isEmpty() || ids.contains(id)) {
      return false;
    }
    ids.insert(id);
    ++names[entry.value("name").toString().simplified().toCaseFolded()];
    if(id == selected) {
      object = entry;
    }
  }
  if(object.isEmpty() || object.contains("events")) {
    return false;
  }
  QVariantList choices;
  for(const auto& item : profiles) {
    const auto entry = item.toObject();
    const auto id = entry.value("id").toString();
    auto label = entry.value("name").toString().simplified();
    if(label.isEmpty()) {
      label = id;
    } else if(names.value(label.toCaseFolded()) > 1) {
      label = id + QStringLiteral(" · ") + label;
    }
    choices.append(QVariantMap{{"id", id}, {"label", label}});
  }
  QJsonArray owned;
  const auto events = root.value("events").toArray();
  for(const auto& item : events) {
    if(item.toObject().value("profileId").toString() == selected) {
      owned.append(item);
    }
  }
  object["events"] = owned;
  summary["recoveryId"] = selected;
  summary["recoveryProfiles"] = choices;
  return true;
}

// The original capture slot or editor may no longer exist. Retain the
// user's text in a regular note without resurrecting a pending command.
bool appendRecoveredDrafts(Import& incoming, const QJsonArray& drafts, const QDateTime& captured) {
  QSet<QString> used;
  for(const Note& note : std::as_const(incoming.profile.notes)) {
    used.insert(note.id);
  }
  int index = 0;
  for(const auto& row : drafts) {
    Note note;
    note.body = row.toString();
    if(note.body.trimmed().isEmpty()) {
      return false;
    }
    const auto payload = QJsonDocument(QJsonArray{incoming.profile.id, index++, note.body}).toJson(QJsonDocument::Compact);
    const auto hash = QCryptographicHash::hash(payload, QCryptographicHash::Sha256);
    note.id = QStringLiteral("recovered-") + QString::fromLatin1(hash.left(16).toHex());
    if(used.contains(note.id)) {
      return false;
    }
    used.insert(note.id);
    note.created = note.updated = captured;
    note.title = note.body.trimmed().section(QLatin1Char('\n'), 0, 0).left(72).simplified();
    if(!note.title.isEmpty() && note.title.back().isHighSurrogate()) {
      note.title.chop(1);
    }
    incoming.profile.notes.append(std::move(note));
  }
  incoming.summary["recoveryDrafts"] = index;
  return true;
}

Import parseDocument(const QByteArray& bytes, const QString* selected) {
  Import incoming;
  const QJsonDocument doc = QJsonDocument::fromJson(bytes);
  if(!doc.isObject()) {
    incoming.errorKey = bytes.trimmed().isEmpty() ? QStringLiteral("import.emptyJson") : QStringLiteral("import.invalidJson");
    return incoming;
  }
  const QJsonObject root = doc.object();
  QJsonObject object;
  const bool recovery = root.value("kind").toString() == QLatin1String("tabless.recovery");
  QJsonArray drafts;
  if(recovery) {
    if(!selected || !pickRecovery(root, *selected, object, incoming.summary) ||
       (object.contains("recoveryDrafts") && !object.value("recoveryDrafts").isArray())) {
      incoming.errorKey = QStringLiteral("profileImport.incompatible");
      return incoming;
    }
    drafts = object.take("recoveryDrafts").toArray();
  } else if(selected && !selected->isEmpty()) {
    incoming.errorKey = QStringLiteral("profileImport.changed");
    return incoming;
  } else if(root.value("profile").isObject()) {
    object = root.value("profile").toObject();
  } else if(root.contains("id") && root.contains("name")) {
    object = root;
  } else {
    incoming.errorKey = QStringLiteral("import.missingProfile");
    return incoming;
  }
  if(!validProfileExportShape(root, object)) {
    incoming.errorKey = QStringLiteral("profileImport.incompatible");
    return incoming;
  }
  // Reuse the state migration ladder for older portable exports, including
  // notes stored as a single string and pre-v12 tracking sessions.
  const int schema = root.value("schemaVersion").toInt(object.value("notes").isString() ? 7 : state::kSchemaVersion);
  if(schema < state::kSchemaVersion) {
    QJsonObject document{{"profiles", QJsonArray{object}}};
    state::migrateState(document, schema);
    object = document.value("profiles").toArray().first().toObject();
  }
  incoming.files = root.value("attachments").toArray();
  incoming.profile = state::profileFromJson(object, &incoming.events);
  const auto exported = QDateTime::fromString(root.value("exportedAt").toString(), Qt::ISODate);
  if(recovery && !appendRecoveredDrafts(incoming, drafts, exported)) {
    incoming.errorKey = QStringLiteral("profileImport.incompatible");
    return incoming;
  }
  incoming.summary["timers"] = freezeTimers(incoming.profile, exported);
  // A detached override cannot suppress an identically named series on
  // this machine. Preserve its own date and details as a single event.
  QSet<QString> recurring;
  for(const auto& event : std::as_const(incoming.events)) {
    if(!event.rrule.isEmpty() && event.masterId.isEmpty()) {
      recurring.insert(event.id);
    }
  }
  int detached = 0;
  for(auto& event : incoming.events) {
    if(!event.masterId.isEmpty() && !recurring.contains(event.masterId)) {
      event.masterId.clear();
      event.rrule.clear();
      event.originalDate = {};
      ++detached;
    }
  }
  incoming.summary["standalone"] = detached;
  const auto& p = incoming.profile;
  const auto& events = incoming.events;
  auto& out = incoming.summary;
  out["name"] = p.name.trimmed().isEmpty() ? QStringLiteral("Imported") : p.name.trimmed();
  out["version"] = root.value("appVersion").toString();
  out["schema"] = root.value("schemaVersion").toInt();
  out["tasks"] = static_cast<int>(p.tasks.size());
  out["notes"] = static_cast<int>(p.notes.size());
  out["views"] = static_cast<int>(p.savedViews.size());
  out["events"] = static_cast<int>(events.size());
  out["people"] = static_cast<int>(p.people.size());
  out["docs"] = static_cast<int>(p.docPages.size());
  out["attachments"] = root.value("attachments").toArray().size();
  out["omitted"] = root.value("attachmentsOmitted").toInt();
  const auto docs = object.value("docs").toObject();
  int links = 0;
  const auto sections = docs.value("sections").toArray();
  for(const auto& section : sections) {
    links += static_cast<int>(section.toObject().value("items").toArray().size());
  }
  out["links"] = links;
  out["snippets"] = docs.value("snippets").toArray().size();
  out["contacts"] = docs.value("contacts").toArray().size();
  return incoming;
}

}  // namespace

Import parse(const QByteArray& bytes) {
  return parseDocument(bytes, nullptr);
}

Import read(const QString& path, const QString& expectedHash, const QString& recoveryId) {
  Import incoming;
  if(path.isEmpty()) {
    incoming.errorKey = QStringLiteral("import.emptyPath");
    return incoming;
  }
  QFile file(path);
  if(!file.open(QIODevice::ReadOnly)) {
    incoming.errorKey = QStringLiteral("import.openFail");
    incoming.detail = file.errorString();
    return incoming;
  }
  const QByteArray bytes = file.readAll();
  if(file.error() != QFileDevice::NoError || file.size() != bytes.size()) {
    incoming.errorKey = QStringLiteral("import.openFail");
    incoming.detail = file.errorString();
    return incoming;
  }
  const auto hash = QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
  if(!expectedHash.isEmpty() && expectedHash != hash) {
    incoming.errorKey = QStringLiteral("profileImport.changed");
    return incoming;
  }
  incoming = parseDocument(bytes, &recoveryId);
  incoming.summary["file"] = QFileInfo(path).fileName();
  incoming.summary["hash"] = hash;
  return incoming;
}

namespace {
// A skipped id must not change the meaning of records we do add. For
// example, attaching a new override to an unrelated meeting with the same
// id would also suppress that meeting on the day of the override.
QString ambiguousLink(const Import& src, const Profile& dst, const QVector<CalEvent>& calendar) {
  const auto& from = src.profile;
  const auto index = []<typename T>(const QVector<T>& records) {
    QHash<QString, const T*> out;
    for(const auto& record : records) {
      out.insert(record.id, &record);
    }
    return out;
  };
  const auto tasks = index(dst.tasks);
  const auto incomingTasks = index(from.tasks);
  QSet<QString> conflicts;
  // A missing source row is not evidence that an unqualified reference
  // intended to refer to the current workspace.
  for(const auto& task : dst.tasks) {
    const auto* original = incomingTasks.value(task.id);
    if(!original || from.id != dst.id || task != *original) {
      conflicts.insert(task.id);
    }
  }
  const auto references = [&](const QString& text) {
    if(!conflicts.isEmpty() && (text.contains('#') || text.contains(QStringLiteral("[[")))) {
      for(const auto& id : heap::notes::taskReferences(text)) {
        if(conflicts.contains(id)) {
          return id;
        }
      }
    }
    return QString();
  };
  for(const auto& task : from.tasks) {
    if(tasks.contains(task.id)) {
      continue;
    }
    if(conflicts.contains(task.local.nextOccurrenceId)) {
      return task.local.nextOccurrenceId;
    }
    for(const auto& link : task.links) {
      if(conflicts.contains(link.targetId)) {
        return link.targetId;
      }
    }
    for(const auto& link : task.local.related) {
      if((link.profileId.isEmpty() || link.profileId == from.id) && conflicts.contains(link.target)) {
        return link.target;
      }
    }
    for(const auto& entry : task.local.checklist) {
      if(conflicts.contains(entry.cardId)) {
        return entry.cardId;
      }
    }
    if(auto id = references(task.local.notes); !id.isEmpty()) {
      return id;
    }
    if(task.externalProvider.isEmpty()) {
      if(auto id = references(task.desc); !id.isEmpty()) {
        return id;
      }
    }
  }
  const auto people = index(dst.people);
  const auto incomingPeople = index(from.people);
  for(const auto& entry : from.waitingOn) {
    const auto* local = people.value(entry.personId);
    const auto* person = incomingPeople.value(entry.personId);
    if(!tasks.contains(entry.taskId) && local && (from.id != dst.id || !person || *person != *local)) {
      return entry.personId;
    }
  }
  const auto events = index(calendar);
  const auto incomingEvents = index(src.events);
  for(const auto& event : src.events) {
    if(events.contains(event.id)) {
      continue;
    }
    if(conflicts.contains(event.taskId)) {
      return event.taskId;
    }
    if(event.invitation.isEmpty()) {
      if(auto id = references(event.notes); !id.isEmpty()) {
        return id;
      }
    }
    const auto* master = events.value(event.masterId);
    const auto* series = incomingEvents.value(event.masterId);
    if(master && (master->profileId != dst.id || !series || *series != *master)) {
      return event.masterId;
    }
  }
  const auto existingNotes = index(dst.notes);
  const auto linked = heap::notes::meetingNotesMap(from);
  if(!linked.isEmpty()) {
    const auto originalNotes = index(from.notes);
    const auto destinationLinks = heap::notes::meetingNotesMap(dst);
    for(auto it = linked.constBegin(); it != linked.constEnd(); ++it) {
      auto meeting = heap::notes::eventIdFromMeetingNoteKey(it.key());
      auto noteId = it.value().toString();
      if(!incomingEvents.contains(meeting) || !originalNotes.contains(noteId)) {
        continue;
      }
      if(const auto* local = events.value(meeting); local && (local->profileId != dst.id || *local != *incomingEvents.value(meeting))) {
        return meeting;
      }
      if(const auto* note = existingNotes.value(noteId); note && (from.id != dst.id || *note != *originalNotes.value(noteId))) {
        return noteId;
      }
      if(destinationLinks.contains(it.key()) && destinationLinks.value(it.key()) != it.value()) {
        return meeting;
      }
    }
  }
  for(const auto& note : from.notes) {
    if(!existingNotes.contains(note.id)) {
      if(auto id = references(note.body); !id.isEmpty()) {
        return id;
      }
    }
  }
  const auto pages = index(dst.docPages);
  const auto incomingPages = index(from.docPages);
  for(const auto& page : from.docPages) {
    if(pages.contains(page.id)) {
      continue;
    }
    const auto* parent = pages.value(page.parentId);
    const auto* original = incomingPages.value(page.parentId);
    if(parent && (from.id != dst.id || !original || *original != *parent)) {
      return page.parentId;
    }
    if(auto id = references(page.body); !id.isEmpty()) {
      return id;
    }
  }
  return {};
}
}  // namespace

void inspect(Import& incoming, const Profile& target, const QVector<CalEvent>& calendar) {
  auto& out = incoming.summary;
  out["activeName"] = target.name;
  out["activeId"] = target.id;
  out["mergeConflict"] = ambiguousLink(incoming, target, calendar);
  const auto& p = incoming.profile;
  const auto& events = incoming.events;
  const auto overlaps = [](const auto& live, const auto& other) {
    QSet<QString> ids;
    for(const auto& x : live) {
      ids.insert(x.id);
    }
    return static_cast<int>(std::count_if(other.begin(), other.end(), [&](const auto& x) {
      return ids.contains(x.id);
    }));
  };
  out["kept"] = overlaps(target.tasks, p.tasks) + overlaps(target.notes, p.notes) + overlaps(target.docPages, p.docPages) +
                overlaps(target.people, p.people) + overlaps(target.savedViews, p.savedViews) + overlaps(calendar, events);
  int count = 0;
  QString existing = target.docsState;
  out["kept"] = out.value("kept").toInt() + mergeDocs(existing, p.docsState, &count);
}

QStringList unpack(Import& incoming, const QString& directory, bool ru) {
  QStringList problems;
  const auto remap = importAttachmentBlobs(incoming.files, directory, ru, &problems);
  incoming.files = {};
  attachments::remapProfile(incoming.profile, remap);
  if(!remap.isEmpty()) {
    for(CalEvent& event : incoming.events) {
      event.notes = attachments::remapRefs(event.notes, remap);
    }
  }
  return problems;
}

int mergeDocs(QString& docs, const QString& incoming, int* added) {
  const auto from = QJsonDocument::fromJson(incoming.toUtf8()).object();
  if(from.isEmpty()) {
    return 0;
  }
  auto into = QJsonDocument::fromJson(docs.toUtf8()).object();
  int kept = 0;
  const auto insert = [&](QJsonArray& rows, const QJsonValue& value, QSet<QString>& known, const QString& key) {
    if(known.contains(key)) {
      ++kept;
      return;
    }
    known.insert(key);
    rows.append(value);
    ++*added;
  };
  // URLs are unique across the catalogue. For legacy contacts and snippets
  // without ids, preserve distinct entries even if their titles coincide.
  const auto identity = [](const QJsonValue& row) {
    const auto item = row.toObject();
    const QString id = item.value("id").toString();
    return id.isEmpty() ? QString::fromUtf8(QJsonDocument(item).toJson(QJsonDocument::Compact)) : id;
  };
  for(const auto* key : {"snippets", "contacts"}) {
    const auto source = from.value(key).toArray();
    if(source.isEmpty()) {
      continue;
    }
    auto local = into.value(key).toArray();
    QSet<QString> known;
    for(const auto& item : std::as_const(local)) {
      known.insert(identity(item));
    }
    for(const auto& item : source) {
      insert(local, item, known, identity(item));
    }
    into[key] = local;
  }
  QJsonArray sections = into.value("sections").toArray();
  QHash<QString, qsizetype> byId;
  QSet<QString> urls;
  const auto sectionKey = [](const QJsonObject& section) {
    const QString id = section.value("id").toString();
    return id.isEmpty() ? QStringLiteral("title/") + section.value("title").toString() : QStringLiteral("id/") + id;
  };
  for(qsizetype i = 0; i < sections.size(); ++i) {
    const auto section = sections.at(i).toObject();
    byId.insert(sectionKey(section), i);
    const auto items = section.value("items").toArray();
    for(const auto& item : items) {
      urls.insert(item.toObject().value("url").toString());
    }
  }
  const auto incomingSections = from.value("sections").toArray();
  for(const auto& entry : incomingSections) {
    auto section = entry.toObject();
    const auto key = sectionKey(section);
    const auto items = section.value("items").toArray();
    const auto index = byId.value(key, -1);
    QJsonArray rows;
    if(index >= 0) {
      section = sections.at(index).toObject();
      rows = section.value("items").toArray();
    }
    for(const auto& item : items) {
      insert(rows, item, urls, item.toObject().value("url").toString());
    }
    section["items"] = rows;
    if(index >= 0) {
      sections[index] = section;
    } else if(!rows.isEmpty()) {
      byId.insert(key, sections.size());
      sections.append(section);
    }
  }
  if(!sections.isEmpty()) {
    into["sections"] = sections;
  }
  docs = QString::fromUtf8(QJsonDocument(into).toJson(QJsonDocument::Compact));
  return kept;
}

}  // namespace heap::profiles
