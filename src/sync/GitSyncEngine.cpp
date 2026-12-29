#include "StateSerializer.h"

#include "local/Sessions.h"
#include "notes/MeetingNotes.h"
#include "storage/Attachments.h"
#include "sync/GitSyncEngine.h"
#include "sync/GitSyncPolicy.h"
#include "sync/SyncSerializer.h"

#include <QCryptographicHash>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonDocument>
#include <QMap>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QTemporaryDir>

#include <algorithm>
#include <limits>
#include <utility>

namespace heap::sync {

namespace {

constexpr int kGitTimeoutMs = 20000;

struct ProcOut {
  bool ok = false;
  int exitCode = -1;
  QString out;
  QString err;
};

ProcOut runGitCmd(const QString& gitExe,
                  const QString& workDir,
                  const QStringList& args,
                  const std::shared_ptr<std::atomic_bool>& cancelled = {}) {
  ProcOut r;
  if(gitExe.isEmpty()) {
    r.err = QStringLiteral("git not found");
    return r;
  }
  QProcess proc;
  if(!workDir.isEmpty()) {
    proc.setWorkingDirectory(workDir);
  }
  // Never hang waiting for interactive credentials in a GUI app.
  QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
  env.insert(QStringLiteral("GIT_TERMINAL_PROMPT"), QStringLiteral("0"));
  proc.setProcessEnvironment(env);
  proc.start(gitExe, args);
  if(!proc.waitForStarted(5000)) {
    r.err = proc.errorString();
    return r;
  }
  QElapsedTimer timer;
  timer.start();
  while(!proc.waitForFinished(150) && proc.state() != QProcess::NotRunning) {
    if(timer.elapsed() < kGitTimeoutMs && !(cancelled && cancelled->load())) {
      continue;
    }
    proc.kill();
    proc.waitForFinished(1000);
    r.err = cancelled && cancelled->load() ? QStringLiteral("Sync cancelled") : QStringLiteral("git timed out");
    return r;
  }
  r.exitCode = proc.exitCode();
  r.out = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
  r.err = QString::fromUtf8(proc.readAllStandardError()).trimmed();
  r.ok = (proc.exitStatus() == QProcess::NormalExit && r.exitCode == 0);
  return r;
}

QString sanitizeProfileFileName(const QString& id) {
  QString out;
  out.reserve(id.size());
  for(const QChar c : id) {
    if(c.isLetterOrNumber() || c == QLatin1Char('-') || c == QLatin1Char('_')) {
      out.append(c);
    } else {
      out.append(QLatin1Char('_'));
    }
  }
  return out.isEmpty() ? QStringLiteral("default") : out;
}

bool writeFileAtomic(const QString& path, const QByteArray& bytes, QString* error) {
  QDir().mkpath(QFileInfo(path).absolutePath());
  QSaveFile f(path);
  if(!f.open(QIODevice::WriteOnly)) {
    if(error) {
      *error = f.errorString();
    }
    return false;
  }
  if(f.write(bytes) != bytes.size() || !f.commit()) {
    if(error) {
      *error = f.errorString();
    }
    return false;
  }
  return true;
}

QByteArray readFileBytes(const QString& path) {
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  return f.readAll();
}

QJsonObject toJsonObj(const QByteArray& bytes) {
  const QJsonDocument doc = QJsonDocument::fromJson(bytes);
  return doc.isObject() ? doc.object() : QJsonObject{};
}

bool fail(QString* error, const QString& why) {
  if(error != nullptr) {
    *error = why;
  }
  return false;
}

bool linked(const QString& path) {
  const QFileInfo info(path);
  return info.isSymLink() || info.isJunction();
}

bool validProfiles(const QVector<Profile>& profiles, QString* error) {
  QSet<QString> paths;
  for(const Profile& p : profiles) {
    const QString key = sanitizeProfileFileName(p.id).toCaseFolded();
    if(p.id.isEmpty() || paths.contains(key)) {
      return fail(error, QStringLiteral("Two profiles would share the same sync file. Rename one before syncing."));
    }
    paths.insert(key);
  }
  return true;
}

// Two offline devices can mint the same next number, even in different
// profiles. Only intervene if each side has exactly one local card with that
// key and it was absent in the common ancestor. Existing homonyms (including
// tracker mirrors on separate servers) are not evidence of a new collision.
std::optional<TaskIdCollision> newTaskCollision(const SyncStateBundle& base,
                                                const SyncStateBundle& local,
                                                const SyncStateBundle& remote,
                                                const QVector<MergeConflict>& conflicts) {
  QSet<QString> disputed;
  for(const auto& item : conflicts) {
    const auto parts = item.path.split('/');
    if(parts.size() == 5 && parts.at(1) == "profiles" && parts.at(3) == "tasks" && item.baseValue.isUndefined()) {
      disputed.insert(item.localValue.toObject().value("id").toString());
    }
  }
  if(!conflicts.isEmpty() && disputed.isEmpty()) {
    return std::nullopt;
  }

  struct Claim {
    bool excluded = false;
    const Profile* here = nullptr;
    const Profile* there = nullptr;
    const Task* other = nullptr;
  };

  QHash<QString, Claim> ids;
  for(const auto* source : {&base, &local, &remote}) {
    for(const auto& profile : source->profiles) {
      for(const auto& task : profile.tasks) {
        for(const auto& former : task.formerIds) {
          ids[former.toCaseFolded()].excluded = true;
        }
        auto& claim = ids[task.id.toCaseFolded()];
        const bool here = source == &local;
        auto& owner = here ? claim.here : claim.there;
        if(source == &base || owner || task.id.isEmpty() || !task.externalProvider.isEmpty() || !task.externalId.isEmpty() ||
           !task.externalUrl.isEmpty()) {
          claim.excluded = true;
        } else {
          owner = &profile;
          if(!here) {
            claim.other = &task;
          }
        }
      }
    }
  }
  for(const auto& profile : local.profiles) {
    for(const auto& task : profile.tasks) {
      const auto claim = ids.value(task.id.toCaseFolded());
      if(claim.excluded || !claim.here || !claim.there) {
        continue;
      }
      // The merger already offers an explicit one-version choice for two
      // additions to the same JSON path. Offer "keep both" alongside it,
      // never reinterpret a resolved choice or two identical copies.
      const bool samePath = profile.id == claim.there->id && task.id == claim.other->id;
      if(samePath ? !disputed.contains(task.id) : !conflicts.isEmpty()) {
        continue;
      }
      static const QRegularExpression invalid(QStringLiteral(R"([\s/\\])"));
      const auto prefix = invalid.match(task.id).hasMatch() ? QStringLiteral("TASK") : task.id;
      int suffix = 2;
      QString next = prefix + '-' + QString::number(suffix++);
      while(ids.contains(next.toCaseFolded())) {
        next = prefix + '-' + QString::number(suffix++);
      }
      return TaskIdCollision{profile.id, profile.name, task, claim.there->id, claim.there->name, claim.other->id, claim.other->title, next};
    }
  }
  return std::nullopt;
}

// A start time is a live clock on this machine, never a request to start a
// second clock elsewhere. Leave the lossless state serializer alone.
Profile withoutRunningTimers(Profile profile) {
  // Keep the shared task list intact on the common path with no active clock.
  if(std::ranges::any_of(std::as_const(profile.tasks), [](const auto& task) {
       return task.timerStartedAt.isValid();
     })) {
    for(auto& task : profile.tasks) {
      task.timerStartedAt = {};
    }
  }
  return profile;
}

QByteArray portableProfile(const Profile& profile) {
  return SyncSerializer::serializeProfile(withoutRunningTimers(profile));
}

int unrecordedSeconds(int tracked, const QVector<TimerSession>& sessions) {
  const auto seconds = heap::local::sessions::total(sessions);
  return std::max(tracked, seconds) - seconds;
}

QJsonObject profileForMerge(Profile profile) {
  // Completed sessions merge by id. Compare only the part of a legacy
  // counter which is not yet represented by a session. Otherwise equal
  // offline increments can be lost, and unequal ones cause a false conflict.
  if(std::ranges::any_of(std::as_const(profile.tasks), [](const auto& task) {
       return !task.local.sessions.isEmpty();
     })) {
    for(auto& task : profile.tasks) {
      if(!task.local.sessions.isEmpty()) {
        task.trackedSeconds = unrecordedSeconds(task.trackedSeconds, task.local.sessions);
      }
    }
  }
  return toJsonObj(portableProfile(profile));
}

bool hasTask(const SyncStateBundle& bundle, const QString& profileId, const QString& taskId) {
  for(const auto& profile : bundle.profiles) {
    if(profile.id == profileId) {
      return std::any_of(profile.tasks.cbegin(), profile.tasks.cend(), [&](const Task& t) {
        return t.id == taskId;
      });
    }
  }
  return false;
}

bool restoreRunningTimers(const Profile& source,
                          Profile* target,
                          QString* error,
                          const SyncStateBundle* base = nullptr,
                          const SyncStateBundle* remote = nullptr) {
  for(const auto& task : source.tasks) {
    if(!task.timerStartedAt.isValid()) {
      continue;
    }
    bool restored = false;
    if(target) {
      for(auto& saved : target->tasks) {
        if(saved.id != task.id || saved.externalProvider != task.externalProvider || saved.externalId != task.externalId ||
           saved.externalUrl != task.externalUrl) {
          continue;
        }
        // A choice to replace a newly added card under the same local id
        // cannot transfer the live clock to the other device's addition.
        if(base && remote && !hasTask(*base, source.id, task.id) && hasTask(*remote, source.id, task.id)) {
          Task stopped = task;
          stopped.timerStartedAt = {};
          if(stopped != saved) {
            break;
          }
        }
        saved.timerStartedAt = task.timerStartedAt;
        restored = true;
        break;
      }
    }
    if(!restored) {
      return fail(error,
                  QStringLiteral("Git would remove or replace %1 in %2 (%3). Stop its timer here, then sync again.")
                      .arg(task.id, source.name, source.id));
    }
  }
  return true;
}

bool decodeProfile(const QJsonObject& json, SyncStateBundle& bundle, QString* error) {
  auto p = SyncSerializer::deserializeProfile(QJsonDocument(json).toJson(QJsonDocument::Compact));
  if(!p || p->id.isEmpty() || !json.value("tasks").isArray() || !json.value("statuses").isArray() || !json.value("people").isArray()) {
    return fail(error, QStringLiteral("Incomplete or unsupported profile in the sync repository"));
  }
  if(json.value("syncFormat").toInt(1) < 2) {
    bundle.legacyProfiles.insert(p->id);
  }
  static const auto keys = heap::local::toJson(TaskLocal{}, false).keys();
  const auto tasks = json.value("tasks").toArray();
  for(const auto& item : tasks) {
    const auto task = item.toObject();
    const auto fields = task.value("local").toObject();
    QStringList omitted;
    for(const auto& key : keys) {
      if(!fields.contains(key)) {
        omitted.append(key);
      }
    }
    if(!omitted.isEmpty()) {
      bundle.omittedLocalFields[p->id].insert(task.value("id").toString(), omitted);
    }
  }
  // Older Git snapshots included a device's running clock.
  bundle.profiles.append(withoutRunningTimers(std::move(*p)));
  return true;
}

void preserveUnknownTaskFields(QJsonObject& incoming,
                               const QJsonObject& base,
                               const QJsonObject& local,
                               const QHash<QString, QStringList>& omissions) {
  // An absent property is not evidence that the sender cleared it. Use
  // its base value, so a newer local edit (including a clear) still wins.
  if(omissions.isEmpty()) {
    return;
  }
  QHash<QString, QJsonObject> known;
  const auto remember = [&](const QJsonObject& profile) {
    const auto tasks = profile.value("tasks").toArray();
    for(const auto& value : tasks) {
      const auto task = value.toObject();
      const auto id = task.value("id").toString();
      if(omissions.contains(id)) {
        known.insert(id, task.value("local").toObject());
      }
    }
  };
  remember(local);
  remember(base);
  auto rows = incoming.value("tasks").toArray();
  for(qsizetype i = 0; i < rows.size(); ++i) {
    auto task = rows.at(i).toObject();
    const auto id = task.value("id").toString();
    if(!known.contains(id)) {
      continue;
    }
    const auto original = known.value(id);
    auto fields = task.value("local").toObject();
    const auto missing = omissions.value(id);
    for(const auto& key : missing) {
      fields.insert(key, original.value(key));
    }
    if(missing.contains("sessions") && !original.value("sessions").toArray().isEmpty()) {
      // Older peers sent the cumulative counter without its rows. Restoring
      // the rows above must not turn their total into extra undated time.
      const auto restored = heap::local::fromJson({{"sessions", original.value("sessions")}});
      task.insert("trackedSeconds", unrecordedSeconds(task.value("trackedSeconds").toInt(), restored.sessions));
    }
    task.insert("local", fields);
    rows.replace(i, task);
  }
  incoming.insert("tasks", rows);
}

bool decodeEvents(const QJsonObject& json, SyncStateBundle& bundle, QString* error) {
  if(!json.value("events").isArray()) {
    return fail(error, QStringLiteral("Missing or unreadable events.json"));
  }
  QSet<QString> all;
  const auto events = json.value("events").toArray();
  for(const auto& item : events) {
    const QString id = item.toObject().value("id").toString();
    if(id.isEmpty() || all.contains(id)) {
      return fail(error, QStringLiteral("Ambiguous event ID in the sync repository"));
    }
    all.insert(id);
  }
  bundle.events = state::eventsFromJson(events);
  return true;
}

QJsonObject encodeAliases(const QHash<QString, QString>& aliases) {
  QJsonObject result;
  for(auto it = aliases.constBegin(); it != aliases.constEnd(); ++it) {
    result.insert(it.key(), it.value());
  }
  return result;
}

bool readAliases(const QJsonValue& value, SyncStateBundle& base, QString* error) {
  if(!value.isUndefined() && !value.isObject()) {
    return fail(error, QStringLiteral("Invalid profile addresses in the last sync snapshot"));
  }
  const auto aliases = value.toObject();
  QSet<QString> mapped;
  for(auto it = aliases.constBegin(); it != aliases.constEnd(); ++it) {
    const auto id = it.value().toString();
    if(it.key().isEmpty() || id.isEmpty() || !aliases.contains(id) || mapped.contains(id)) {
      return fail(error, QStringLiteral("Ambiguous profile addresses in the last sync snapshot"));
    }
    mapped.insert(id);
    base.profileAliases.insert(it.key(), id);
  }
  return true;
}

SyncStateBundle loadBase(const QString& dir, QString* error) {
  const QString path = QDir(dir).filePath("base.json");
  if(!QFileInfo::exists(path)) {
    return readBundleFromDir(dir, error);
  }
  SyncStateBundle base;
  const QJsonObject json = toJsonObj(readFileBytes(path));
  if(!json.value("profiles").isArray() || !decodeEvents(json, base, error)) {
    fail(error, QStringLiteral("Unreadable last sync snapshot"));
    return {};
  }
  const auto profiles = json.value("profiles").toArray();
  for(const auto& item : profiles) {
    if(!decodeProfile(item.toObject(), base, error)) {
      return {};
    }
  }
  if(!validProfiles(base.profiles, error)) {
    return {};
  }
  if(!readAliases(json.value("profileAliases"), base, error)) {
    return {};
  }
  return base;
}

// Old versions had no way to express a deletion in the notebook: only the
// current editor text was present. Preserve it as a separate recovered note
// when it actually contains new material, never as a replacement collection.
void preserveLegacyNotes(QJsonObject& remote, const QJsonObject& current, const QJsonObject& base) {
  for(const auto* name : {"notes", "docPages", "waitingOn", "statusLog", "activeNoteId", "activeDocPageId"}) {
    const QLatin1String key(name);
    remote.insert(key, current.value(key));
  }
  const QString old = remote.take("notesState").toString();
  if(old.isEmpty() || old == base.value("notesState").toString() || old == current.value("notesState").toString()) {
    return;
  }
  QJsonArray notes = remote.value("notes").toArray();
  for(const auto& n : std::as_const(notes)) {
    if(n.toObject().value("body").toString() == old) {
      return;
    }
  }
  Note note;
  note.id = "legacy-" + QString::fromLatin1(QCryptographicHash::hash(old.toUtf8(), QCryptographicHash::Sha256).toHex().left(24));
  note.title = QStringLiteral("Git · ") + old.section('\n', 0, 0).trimmed().left(80);
  note.body = old;
  notes.append(state::noteToJson(note));
  remote.insert("notes", notes);
}

// A repository can use different addresses for the same two profiles.
// Translate all owners together, including cross-profile task links. The
// alias table itself is local and is never trusted from a remote checkout.
void translateProfiles(SyncStateBundle& bundle, const QHash<QString, QString>& names) {
  if(names.isEmpty()) {
    return;
  }
  const auto legacy = std::exchange(bundle.legacyProfiles, {});
  const auto omitted = std::exchange(bundle.omittedLocalFields, {});
  for(auto& profile : bundle.profiles) {
    const auto old = profile.id;
    profile.id = names.value(old, old);
    if(legacy.contains(old)) {
      bundle.legacyProfiles.insert(profile.id);
    }
    if(omitted.contains(old)) {
      bundle.omittedLocalFields.insert(profile.id, omitted.value(old));
    }
    for(auto& task : profile.tasks) {
      for(auto& link : task.local.related) {
        link.profileId = names.value(link.profileId, link.profileId);
      }
    }
  }
  for(auto& event : bundle.events) {
    event.profileId = names.value(event.profileId, event.profileId);
  }
}

bool sameCreation(const QDateTime& a, const QDateTime& b) {
  // An absent date in an older export cannot establish a replacement.
  if(!a.isValid() || !b.isValid()) {
    return true;
  }
  // Qt persisted old local dates without an offset. Compare those by
  // their written clock, not the timezone of the machine doing the pull.
  // Explicit offsets, on the other hand, describe absolute instants.
  const bool floating = a.timeSpec() == Qt::LocalTime || b.timeSpec() == Qt::LocalTime;
  const auto left = floating ? a : a.toUTC();
  const auto right = floating ? b : b.toUTC();
  const auto lt = left.time();
  const auto rt = right.time();
  return left.date() == right.date() && lt.hour() == rt.hour() && lt.minute() == rt.minute() && lt.second() == rt.second() &&
         (lt.msec() == rt.msec() || !lt.msec() || !rt.msec());
}

QJsonObject profileVersion(const Profile& profile, const QVector<CalEvent>& calendar) {
  QVector<CalEvent> owned;
  for(const auto& event : calendar) {
    if(event.profileId == profile.id) {
      owned.append(event);
    }
  }
  QCryptographicHash hash(QCryptographicHash::Sha256);
  hash.addData(portableProfile(profile));
  hash.addData(SyncSerializer::serializeEvents(owned));
  return {{"id", profile.id},
          {"name", profile.name},
          {"createdAt", profile.createdAt.toString(Qt::ISODateWithMs)},
          {"tasks", profile.tasks.size()},
          {"notes", profile.notes.size() + profile.docPages.size()},
          {"events", owned.size()},
          {"version", QString::fromLatin1(hash.result().toHex())}};
}

bool emptyDefault(const Profile& p, const QJsonObject& version) {
  if(p.id != "default" || !p.tasks.isEmpty() || !p.people.isEmpty() || !p.notes.isEmpty() || !p.notesState.isEmpty() ||
     !p.docPages.isEmpty() || !p.savedViews.isEmpty() || !p.extra.isEmpty() || !p.waitingOn.isEmpty() || !p.statusLog.isEmpty() ||
     version.value("events").toInt() != 0) {
    return false;
  }
  const auto catalog = toJsonObj(p.docsState.toUtf8());
  if(!p.docsState.isEmpty() && catalog.isEmpty()) {
    return false;
  }
  return std::all_of(catalog.constBegin(), catalog.constEnd(), [](const QJsonValue& part) {
    return part.isArray() && part.toArray().isEmpty();
  });
}

// A copied calendar can still share event ids. Split whole series with
// their exceptions and meeting notes before the ordinary by-id merge.
void separateEvents(Profile& local, QVector<CalEvent>& calendar, const QVector<CalEvent>& remote, const QString& separateId) {
  QSet<QString> incoming;
  for(const auto& e : remote) {
    incoming.insert(e.id);
  }
  QSet<QString> reserved = incoming;
  for(const auto& e : std::as_const(calendar)) {
    reserved.insert(e.id);
  }
  QHash<QString, QString> renamed;
  for(const auto& event : std::as_const(calendar)) {
    if(event.profileId != local.id || !incoming.contains(event.id)) {
      continue;
    }
    const auto seed = QStringLiteral("ev-") + separateId + '-' + event.id;
    auto next = seed;
    int i = 2;
    while(reserved.contains(next)) {
      next = seed + '-' + QString::number(i++);
    }
    reserved.insert(next);
    renamed.insert(event.id, next);
  }
  if(renamed.isEmpty()) {
    return;
  }
  for(auto& event : calendar) {
    if(event.profileId == local.id) {
      event.id = renamed.value(event.id, event.id);
      event.masterId = renamed.value(event.masterId, event.masterId);
    }
  }
  const auto old = notes::meetingNotesMap(local);
  QJsonObject moved;
  for(auto it = old.constBegin(); it != old.constEnd(); ++it) {
    const auto id = notes::eventIdFromMeetingNoteKey(it.key());
    const auto key = renamed.contains(id) ? QStringLiteral("ev:") + renamed.value(id) + it.key().mid(3 + id.size()) : it.key();
    moved.insert(key, it.value());
  }
  notes::writeMeetingNotesMap(local, moved);
}

void resolveProfileIdentities(
    SyncStateBundle& base, SyncStateBundle& local, SyncStateBundle& remote, const QVector<MergeChoice>& choices, BundleMergeResult& out) {
  QSet<QString> reserved;
  QSet<QString> names;
  for(const auto* bundle : {&local, &remote, &base}) {
    for(const auto& p : std::as_const(bundle->profiles)) {
      reserved.insert(sanitizeProfileFileName(p.id).toCaseFolded());
      names.insert(p.name.toCaseFolded());
    }
  }
  for(auto it = base.profileAliases.constBegin(); it != base.profileAliases.constEnd(); ++it) {
    reserved.insert(sanitizeProfileFileName(it.key()).toCaseFolded());
  }
  QHash<QString, qsizetype> incoming;
  for(qsizetype i = 0; i < remote.profiles.size(); ++i) {
    incoming.insert(remote.profiles.at(i).id, i);
  }
  QHash<QString, QString> split;
  QSet<QString> independent;
  for(qsizetype i = 0; i < local.profiles.size(); ++i) {
    const auto id = local.profiles.at(i).id;
    if(!incoming.contains(id)) {
      continue;
    }
    const auto index = incoming.value(id);
    const auto& here = local.profiles.at(i);
    const auto& there = remote.profiles.at(index);
    const bool unknownFirstContact = (!here.createdAt.isValid() || !there.createdAt.isValid()) &&
                                     std::none_of(base.profiles.cbegin(),
                                                  base.profiles.cend(),
                                                  [&](const Profile& prior) {
                                                    return prior.id == id;
                                                  }) &&
                                     withoutRunningTimers(here) != withoutRunningTimers(there);
    if(!unknownFirstContact && sameCreation(here.createdAt, there.createdAt)) {
      if(here.createdAt.isValid() && !there.createdAt.isValid()) {
        remote.profiles[index].createdAt = here.createdAt;
      } else if(!here.createdAt.isValid() && there.createdAt.isValid()) {
        local.profiles[i].createdAt = there.createdAt;
      }
      continue;
    }
    auto a = profileVersion(here, local.events);
    const auto b = profileVersion(there, remote.events);
    const bool empty = local.defaultUnbound && emptyDefault(here, a) && (here.statuses.isEmpty() || here.statuses == there.statuses);
    a.insert("empty", empty);
    QString nextName = here.name;
    if(nextName.compare(there.name, Qt::CaseInsensitive) == 0) {
      nextName = here.name + QStringLiteral(" (2)");
      int n = 3;
      while(names.contains(nextName.toCaseFolded())) {
        nextName = here.name + QStringLiteral(" (%1)").arg(n++);
      }
      names.insert(nextName.toCaseFolded());
    }
    a.insert("separateName", nextName);
    auto next = sanitizeProfileFileName(id) + QStringLiteral("-2");
    int n = 3;
    while(reserved.contains(next.toCaseFolded())) {
      next = sanitizeProfileFileName(id) + '-' + QString::number(n++);
    }
    reserved.insert(next.toCaseFolded());
    const MergeConflict conflict{QStringLiteral("/profileIdentity/") + id, next, a, b};
    const auto choice = std::find_if(choices.cbegin(), choices.cend(), [&](const MergeChoice& answer) {
      const auto& seen = answer.conflict;
      return seen.path == conflict.path && seen.localValue == a && seen.remoteValue == b && seen.baseValue == next;
    });
    if(choice == choices.cend()) {
      out.conflicts.append(conflict);
      continue;
    }
    // Neither incarnation can confer permission to delete the other's
    // records. Even "combine" starts from independent additions.
    independent.insert(id);
    if(choice->useRemote) {
      if(empty) {
        local.profiles[i] = there;
      } else {
        local.profiles[i].createdAt = there.createdAt;
      }
    } else {
      local.profiles[i].name = nextName;
      separateEvents(local.profiles[i], local.events, remote.events, next);
      split.insert(id, next);
      auto& aliases = out.merged.profileAliases;
      const auto wire = aliases.key(id, id);
      aliases.insert(wire, next);
      aliases.insert(next, id);
    }
  }
  if(!independent.isEmpty()) {
    base.profiles.removeIf([&](const Profile& p) {
      return independent.contains(p.id);
    });
    base.events.removeIf([&](const CalEvent& event) {
      return independent.contains(event.profileId);
    });
    translateProfiles(remote, split);
  }
}

// Keep only fingerprints in the local journal. A lost acknowledgement may
// have left the device with the pre-split name and event ids. Replay that
// step only if neither side's complete profile and calendar changed.
QJsonObject pendingVersions(const SyncStateBundle& local, const SyncStateBundle& merged) {
  QJsonObject versions;
  for(const auto& here : local.profiles) {
    if(!merged.profileAliases.contains(here.id)) {
      continue;
    }
    for(const auto& after : merged.profiles) {
      if(after.id == here.id) {
        const auto beforeId = profileVersion(here, local.events).value("version");
        const auto afterId = profileVersion(after, merged.events).value("version");
        if(beforeId != afterId) {
          versions.insert(here.id, QJsonObject{{"before", beforeId}, {"after", afterId}});
        }
        break;
      }
    }
  }
  return versions;
}

void recoverProfileSplit(SyncStateBundle& local,
                         SyncStateBundle remote,
                         const QHash<QString, QString>& aliases,
                         const QJsonObject& versions) {
  if(versions.isEmpty()) {
    return;
  }
  translateProfiles(remote, aliases);
  for(auto& profile : local.profiles) {
    const auto recorded = versions.value(profile.id).toObject();
    if(recorded.isEmpty() || profileVersion(profile, local.events).value("version") != recorded.value("before")) {
      continue;
    }
    for(const auto& after : std::as_const(remote.profiles)) {
      if(after.id != profile.id || profileVersion(after, remote.events).value("version") != recorded.value("after")) {
        continue;
      }
      auto replayed = after;
      if(!restoreRunningTimers(profile, &replayed, nullptr)) {
        continue;
      }
      profile = std::move(replayed);
      local.events.removeIf([&](const CalEvent& event) {
        return event.profileId == profile.id;
      });
      for(const auto& event : std::as_const(remote.events)) {
        if(event.profileId == profile.id) {
          local.events.append(event);
        }
      }
      break;
    }
  }
}

QSet<QString> attachmentIds(const SyncStateBundle& bundle) {
  QSet<QString> ids;
  for(const Profile& p : bundle.profiles) {
    attachments::collectProfileRefs(p, &ids);
  }
  for(const CalEvent& e : bundle.events) {
    for(const QString& id : attachments::refsIn(e.notes)) {
      ids.insert(id);
    }
  }
  return ids;
}

bool matchesId(const QString& path, const QString& id) {
  const QFileInfo info(path);
  if(!info.isFile() || linked(path) || info.size() > attachments::kMaxFileBytes) {
    return false;
  }
  QFile file(path);
  QCryptographicHash digest(QCryptographicHash::Sha256);
  return file.open(QIODevice::ReadOnly) && digest.addData(&file) && QString::fromLatin1(digest.result().toHex().left(32)) == id.left(32);
}

bool copyAttachments(const SyncStateBundle& local, const GitSyncOptions& options, const QString& workDir, GitSyncResult& res) {
  const QSet<QString> wanted = attachmentIds(res.merged);
  if(wanted.isEmpty()) {
    return true;
  }
  if(options.attachmentsDir.isEmpty()) {
    res.filesSkipped = static_cast<int>(wanted.size());
    return true;
  }
  const auto localIds = attachmentIds(local);
  const QString remoteDir = QDir(workDir).filePath("attachments");
  if(linked(remoteDir) || linked(options.attachmentsDir) || !QDir().mkpath(remoteDir) || !QDir().mkpath(options.attachmentsDir)) {
    return fail(&res.error, QStringLiteral("Cannot open the attachment folder"));
  }
  for(const QString& id : wanted) {
    const QString here = QDir(options.attachmentsDir).filePath(id);
    const QString there = QDir(remoteDir).filePath(id);
    const bool hasLocal = QFileInfo::exists(here);
    const bool hasRemote = QFileInfo::exists(there);
    if(linked(here) || linked(there) || (hasRemote && !matchesId(there, id)) || (hasLocal && !matchesId(here, id))) {
      return fail(&res.error, QStringLiteral("Attachment contents cannot be verified: %1").arg(id));
    }
    if(hasLocal && hasRemote) {
      continue;
    }
    // A reference received from the remote does not confer permission to
    // publish a different unreferenced file from this device.
    if(!hasRemote && (!hasLocal || !localIds.contains(id))) {
      return fail(&res.error, QStringLiteral("Attachment unavailable on both sides: %1").arg(id));
    }
    const QString from = hasRemote ? there : here;
    const QString to = hasRemote ? here : there;
    QFile source(from);
    QSaveFile dest(to);
    if(!source.open(QIODevice::ReadOnly) || !dest.open(QIODevice::WriteOnly)) {
      return fail(&res.error, QStringLiteral("Cannot copy attachment %1").arg(id));
    }
    while(!source.atEnd()) {
      const QByteArray block = source.read(1024LL * 1024);
      if(block.isEmpty() || dest.write(block) != block.size()) {
        return fail(&res.error, QStringLiteral("Incomplete attachment %1").arg(id));
      }
    }
    if(!dest.commit() || !matchesId(to, id)) {
      return fail(&res.error, QStringLiteral("Cannot verify copied attachment %1").arg(id));
    }
    ++res.filesCopied;
  }
  return true;
}

}  // namespace

bool saveSyncBase(const QString& baseDir, const SyncStateBundle& bundle, QString* error) {
  QJsonArray profiles;
  for(const Profile& p : bundle.profiles) {
    profiles.append(toJsonObj(portableProfile(p)));
  }
  QJsonObject base{{"profiles", profiles}, {"events", state::eventsToJson(bundle.events)}};
  if(!bundle.profileAliases.isEmpty()) {
    base.insert("profileAliases", encodeAliases(bundle.profileAliases));
  }
  if(!writeFileAtomic(QDir(baseDir).filePath("base.json"), QJsonDocument(base).toJson(QJsonDocument::Compact), error)) {
    return false;
  }
  QFile::remove(QDir(baseDir).filePath("pending-profiles.json"));
  return true;
}

bool writeBundleToDir(const QString& dir, const SyncStateBundle& bundle, QString* error) {
  if(!bundle.profileAliases.isEmpty()) {
    QHash<QString, QString> toGit;
    for(auto it = bundle.profileAliases.constBegin(); it != bundle.profileAliases.constEnd(); ++it) {
      toGit.insert(it.value(), it.key());
    }
    auto wire = bundle;
    wire.profileAliases.clear();
    translateProfiles(wire, toGit);
    return writeBundleToDir(dir, wire, error);
  }
  QDir root(dir);
  const QString profilesDir = root.filePath(QStringLiteral("profiles"));
  if(!validProfiles(bundle.profiles, error)) {
    return false;
  }
  if(linked(profilesDir) || linked(root.filePath("events.json")) || !QDir().mkpath(profilesDir)) {
    if(error) {
      *error = QStringLiteral("Could not create sync profiles directory");
    }
    return false;
  }

  QSet<QString> expectedFiles;
  for(const Profile& p : bundle.profiles) {
    const QString fname = sanitizeProfileFileName(p.id) + QStringLiteral(".json");
    expectedFiles.insert(fname);
    const QByteArray bytes = portableProfile(p);
    if(!SyncSerializer::deserializeProfile(bytes) || linked(QDir(profilesDir).filePath(fname))) {
      return fail(error, QStringLiteral("Cannot write an incomplete or ambiguous profile"));
    }
    if(!writeFileAtomic(QDir(profilesDir).filePath(fname), bytes, error)) {
      return false;
    }
  }

  // Remove stale profile files that no longer exist in the bundle.
  QDir pDir(profilesDir);
  for(const QString& existing : pDir.entryList({QStringLiteral("*.json")}, QDir::Files)) {
    if(!expectedFiles.contains(existing)) {
      if(!pDir.remove(existing)) {
        return fail(error, QStringLiteral("Could not remove obsolete sync data"));
      }
    }
  }

  const QByteArray evBytes = SyncSerializer::serializeEvents(bundle.events);
  return writeFileAtomic(root.filePath(QStringLiteral("events.json")), evBytes, error);
}

SyncStateBundle readBundleFromDir(const QString& dir, QString* error) {
  SyncStateBundle out;
  if(error) {
    error->clear();
  }
  const QDir root(dir);
  const QDir pDir(root.filePath("profiles"));
  const QString eventsFile = root.filePath("events.json");
  if(linked(pDir.absolutePath()) || linked(eventsFile)) {
    fail(error, QStringLiteral("Linked files are not allowed in a sync repository"));
    return {};
  }
  if(!pDir.exists() && !QFileInfo::exists(eventsFile)) {
    return out;  // A new remote or a first use of this device.
  }
  if(!decodeEvents(toJsonObj(readFileBytes(eventsFile)), out, error)) {
    return {};
  }
  const auto files = pDir.entryList({QStringLiteral("*.json")}, QDir::Files | QDir::Hidden, QDir::Name);
  for(const QString& file : files) {
    const QString path = pDir.filePath(file);
    if(linked(path) || !decodeProfile(toJsonObj(readFileBytes(path)), out, error)) {
      fail(error, QStringLiteral("Invalid sync file: profiles/%1").arg(file));
      return {};
    }
    if(sanitizeProfileFileName(out.profiles.constLast().id) + ".json" != file) {
      fail(error, QStringLiteral("The profile ID does not match %1").arg(file));
      return {};
    }
  }
  if(!validProfiles(out.profiles, error)) {
    return {};
  }
  return out;
}

BundleMergeResult mergeBundles(const SyncStateBundle& ancestor,
                               const SyncStateBundle& device,
                               const SyncStateBundle& server,
                               const QVector<MergeChoice>& choices) {
  BundleMergeResult out;
  auto base = ancestor;
  auto local = device;
  auto remote = server;
  translateProfiles(remote, base.profileAliases);
  out.merged.profileAliases = base.profileAliases;
  resolveProfileIdentities(base, local, remote, choices, out);
  if(!out.conflicts.isEmpty()) {
    out.merged = device;
    return out;
  }
  // Match by ID, never by vector position, human title or active selection.
  const auto index = [](const QVector<Profile>& profiles) {
    QMap<QString, QJsonObject> map;
    for(const auto& profile : profiles) {
      map.insert(profile.id, profileForMerge(profile));
    }
    return map;
  };
  if(!validProfiles(base.profiles, &out.error) || !validProfiles(local.profiles, &out.error) ||
     !validProfiles(remote.profiles, &out.error)) {
    return out;
  }
  const auto b = index(base.profiles);
  const auto l = index(local.profiles);
  auto r = index(remote.profiles);
  for(auto it = r.begin(); it != r.end(); ++it) {
    const QString& id = it.key();
    preserveUnknownTaskFields(it.value(), b.value(id), l.value(id), remote.omittedLocalFields.value(id));
    if(remote.legacyProfiles.contains(id)) {
      if(l.contains(id)) {
        const auto here = l.value(id);
        preserveLegacyNotes(it.value(), here, b.value(id));
        // Unknown profile metadata was left out entirely by the old writer.
        for(auto field = here.constBegin(); field != here.constEnd(); ++field) {
          if(!it.value().contains(field.key()) && !b.value(id).contains(field.key())) {
            it.value().insert(field.key(), field.value());
          }
        }
      } else {
        QJsonObject original = it.value();
        original.remove("notesState");
        preserveLegacyNotes(it.value(), original, {});
      }
    }
    // A device's selected document is not a competing edit to its contents.
    if(l.contains(id)) {
      for(const auto* name : {"activeNoteId", "activeDocPageId"}) {
        const QLatin1String key(name);
        it.value().insert(key, l.value(id).value(key));
      }
    }
  }
  // Existing on both machines but no common base: merge the collections as
  // additions. A collision on the same new card is still a real conflict.
  auto common = b;
  for(auto it = l.constBegin(); it != l.constEnd(); ++it) {
    if(!common.contains(it.key()) && r.contains(it.key())) {
      common.insert(it.key(), QJsonObject{{"id", it.key()}});
    }
  }
  const auto asArray = [](const QMap<QString, QJsonObject>& map) {
    QJsonArray rows;
    for(const auto& value : map) {
      rows.append(value);
    }
    return rows;
  };
  const auto object = [&](const QMap<QString, QJsonObject>& rows, const SyncStateBundle& state) {
    return QJsonObject{{"profiles", asArray(rows)}, {"events", SyncSerializer::sortedById(heap::state::eventsToJson(state.events))}};
  };
  auto merged = JsonMerger::merge(object(common, base), object(l, local), object(r, remote), choices);
  out.conflicts = merged.conflicts;
  out.collision = newTaskCollision(base, local, remote, out.conflicts);
  if(out.collision && out.conflicts.isEmpty()) {
    auto& c = *out.collision;
    // A proposed name is not yet visible in the profile switcher.
    for(const auto& current : device.profiles) {
      if(current.id == c.profileId) {
        c.profileName = current.name;
        break;
      }
    }
    out.error = QStringLiteral("Task %1 in %2 (%3) collides with %4 in %5 (%6). Open Git sync in %2 and change %1 to %7 to keep both.")
                    .arg(c.local.id, c.profileName, c.profileId, c.remoteId, c.remoteProfileName, c.remoteProfileId, c.proposedId);
  }
  if(!out.conflicts.isEmpty() || !out.error.isEmpty()) {
    // The preview may still contain invalid field combinations. Do not expose
    // it to the live models or let the caller use it as an agreed base.
    out.merged = device;
    return out;
  }
  QMap<QString, Profile> profiles;
  const auto items = merged.merged.value("profiles").toArray();
  for(const auto& item : items) {
    auto p = SyncSerializer::deserializeProfile(QJsonDocument(item.toObject()).toJson(QJsonDocument::Compact));
    if(!p || p->id.isEmpty() || profiles.contains(p->id)) {
      out.error = QStringLiteral("The merged profile is incomplete");
      return out;
    }
    for(auto& task : p->tasks) {
      const auto total = static_cast<qint64>(heap::local::sessions::total(task.local.sessions)) + task.trackedSeconds;
      task.trackedSeconds = static_cast<int>(std::min<qint64>(total, std::numeric_limits<int>::max()));
    }
    profiles.insert(p->id, *p);
  }
  for(const auto& existing : device.profiles) {
    auto it = profiles.find(existing.id);
    if(!restoreRunningTimers(existing, it == profiles.end() ? nullptr : &it.value(), &out.error, &base, &remote)) {
      out.merged = device;
      return out;
    }
    if(it != profiles.end()) {
      out.merged.profiles.append(std::move(it.value()));
      profiles.erase(it);
    }
  }
  for(const auto& extra : std::as_const(profiles)) {
    out.merged.profiles.append(extra);
  }
  if(out.merged.profiles.isEmpty() && !local.profiles.isEmpty()) {
    out.error = QStringLiteral("Sync cannot remove the last profile");
    return out;
  }
  if(!decodeEvents(merged.merged, out.merged, &out.error)) {
    return out;
  }
  return out;
}

GitRemoteTestResult testGitRemote(const QString& gitExecutable,
                                  const QString& remoteUrl,
                                  const std::shared_ptr<std::atomic_bool>& cancelled) {
  GitRemoteTestResult r;
  const QString remote = remoteUrl.trimmed();
  if(!allowedRemote(remote)) {
    r.error = QStringLiteral("Use a repository address without embedded credentials or query parameters");
    return r;
  }
  const ProcOut out = runGitCmd(gitExecutable, QString(), {QStringLiteral("ls-remote"), QStringLiteral("--heads"), remote}, cancelled);
  if(!out.ok) {
    r.error = out.err.isEmpty() ? QStringLiteral("git ls-remote failed") : out.err;
    r.error.replace(remote, QStringLiteral("<remote>"));
    return r;
  }
  r.ok = true;
  return r;
}

GitSyncResult runGitSync(const QString& gitExecutable,
                         const QString& remoteUrl,
                         const QString& workDir,
                         const QString& baseDir,
                         const SyncStateBundle& local,
                         const QDateTime& now,
                         const GitSyncOptions& options) {
  GitSyncResult res;
  res.syncedAt = now;
  res.merged = local;
  const QString url = remoteUrl.trimmed();
  if(!allowedRemote(url) || gitExecutable.isEmpty()) {
    res.error = QStringLiteral("Git and a private repository address are required");
    return res;
  }
  if(!validProfiles(local.profiles, &res.error)) {
    return res;
  }
  const auto cancelled = [&]() {
    if(options.cancelled && options.cancelled->load()) {
      res.error = QStringLiteral("Sync cancelled");
      return true;
    }
    return false;
  };
  if(!QDir().mkpath(workDir) || linked(workDir) || linked(baseDir)) {
    res.error = QStringLiteral("Could not open the local sync folder");
    return res;
  }
  // An interrupted process or a failed push must not contaminate the next
  // fetch. The temporary checkout lives only for this run. Reuse the local
  // object cache, but keep the work tree and index separate from user repos.
  const QTemporaryDir checkout(QDir(workDir).filePath("checkout-XXXXXX"));
  const QString path = checkout.path();
  if(!checkout.isValid()) {
    res.error = checkout.errorString();
    return res;
  }
  const auto run = [&](const QStringList& args) {
    return runGitCmd(gitExecutable, path, args, options.cancelled);
  };
  const auto checked = [&](const QStringList& args) {
    if(cancelled()) {
      return false;
    }
    const auto result = run(args);
    if(!result.ok) {
      res.error = result.err.isEmpty() ? QStringLiteral("Git %1 failed").arg(args.constFirst()) : result.err;
      res.error.replace(url, QStringLiteral("<remote>"));
    }
    return result.ok;
  };
  if(!checked({"init", "-b", "main"}) || !checked({"config", "user.name", "Tabless Sync"}) ||
     !checked({"config", "user.email", "sync@tabless.local"}) || !checked({"config", "core.autocrlf", "false"}) ||
     !checked({"remote", "add", "origin", url})) {
    return res;
  }
  const QString cache = QDir(workDir).filePath("objects.git");
  if(!QFileInfo::exists(cache) && !checked({"init", "--bare", cache})) {
    return res;
  }
  const QString cacheObjects = QDir(cache).filePath("objects");
  if(!writeFileAtomic(
         QDir(path).filePath(".git/objects/info/alternates"), QDir::fromNativeSeparators(cacheObjects).toUtf8() + '\n', &res.error)) {
    return res;
  }
  // Fetch into the cache. An empty remote is valid. Explicit refspecs and
  // pruning ensure a deleted branch cannot be mistaken for the current one.
  if(!checked({"--git-dir", cache, "fetch", "--prune", "--no-tags", url, "+refs/heads/*:refs/remotes/sync/*"})) {
    return res;
  }
  const auto refs = run({"--git-dir", cache, "for-each-ref", "--format=%(refname:strip=3)", "refs/remotes/sync/"});
  if(!refs.ok || cancelled()) {
    if(res.error.isEmpty()) {
      res.error = QStringLiteral("Could not read the remote branch list");
    }
    return res;
  }
  const auto names = refs.out.split('\n', Qt::SkipEmptyParts);
  QString branch = QStringLiteral("main");
  if(!names.isEmpty() && !names.contains(branch)) {
    if(!names.contains("master")) {
      res.error = QStringLiteral("Choose an empty sync repository or one with a main or master branch");
      return res;
    }
    branch = QStringLiteral("master");
  }
  const auto pendingPath = QDir(baseDir).filePath("pending-profiles.json");
  auto base = loadBase(baseDir, &res.error);
  if(!res.error.isEmpty()) {
    return res;
  }
  if(!names.isEmpty()) {
    const auto head = run({"--git-dir", cache, "rev-parse", "--verify", "refs/remotes/sync/" + branch});
    if(!head.ok || !checked({"checkout", "-B", branch, head.out})) {
      if(res.error.isEmpty()) {
        res.error = QStringLiteral("Could not check out remote data");
      }
      return res;
    }
    // A VPN drop can hide the server's acknowledgement of a successful
    // push. Reuse its reviewed addresses only when the fetched history
    // actually contains that commit. Do not advance the data merge base.
    QJsonObject versions;
    if(QFileInfo::exists(pendingPath)) {
      const auto pending = toJsonObj(readFileBytes(pendingPath));
      const auto commit = pending.value("commit").toString();
      static const QRegularExpression validCommit(QStringLiteral("^(?:[a-f0-9]{40}|[a-f0-9]{64})$"));
      if(!validCommit.match(commit).hasMatch() || !pending.value("profileAliases").isObject()) {
        res.error = QStringLiteral("Unreadable pending Git profile addresses");
        return res;
      }
      if(head.out == commit || run({"--git-dir", cache, "merge-base", "--is-ancestor", commit, head.out}).ok) {
        versions = pending.value("versions").toObject();
        if(!readAliases(pending.value("profileAliases"), base, &res.error)) {
          return res;
        }
      }
    }
    const SyncStateBundle remote = readBundleFromDir(path, &res.error);
    if(!res.error.isEmpty()) {
      return res;
    }
    if(!remote.profiles.isEmpty() || !remote.events.isEmpty()) {
      auto current = local;
      recoverProfileSplit(current, remote, base.profileAliases, versions);
      const BundleMergeResult bm = mergeBundles(base, current, remote, options.choices);
      if(!bm.error.isEmpty() || !bm.conflicts.isEmpty()) {
        res.error = bm.error;
        res.conflicts = bm.conflicts;
        res.collision = bm.collision;
        return res;
      }
      res.merged = bm.merged;
      res.changed = local.events != res.merged.events || local.profiles.size() != res.merged.profiles.size();
      for(int i = 0; !res.changed && i < local.profiles.size(); ++i) {
        res.changed = SyncSerializer::serializeProfile(local.profiles[i]) != SyncSerializer::serializeProfile(res.merged.profiles[i]);
      }
    } else if(!base.profiles.isEmpty() || !base.events.isEmpty()) {
      res.error = QStringLiteral("The remote no longer contains your synced data");
      return res;
    } else if(!QDir(path).entryList(QDir::Dirs | QDir::NoDotAndDotDot).isEmpty()) {
      res.error = QStringLiteral("Choose a dedicated Tabless sync repository");
      return res;
    }
  } else if(!base.profiles.isEmpty() || !base.events.isEmpty()) {
    res.error = QStringLiteral("The previously synced remote is empty");
    return res;
  }
  if(cancelled() || !writeBundleToDir(path, res.merged, &res.error) || !copyAttachments(local, options, path, res) || cancelled()) {
    return res;
  }
  QStringList files{"add", "-A", "-f", "--", "events.json", "profiles"};
  if(!options.attachmentsDir.isEmpty() && QDir(QDir(path).filePath("attachments")).exists()) {
    files.append("attachments");
  }
  if(!checked(files)) {
    return res;
  }
  const ProcOut status = run({"status", "--porcelain"});
  if(!status.ok) {
    res.error = QStringLiteral("Cannot check sync changes");
    return res;
  }
  if(!status.out.isEmpty() || names.isEmpty()) {
    const QString msg = QStringLiteral("Tabless sync %1").arg(now.toUTC().toString(Qt::ISODate));
    if(!checked({"commit", "-m", msg})) {
      return res;
    }
    if(res.merged.profileAliases != base.profileAliases) {
      const auto commit = run({"rev-parse", "--verify", "HEAD"});
      if(!commit.ok || commit.out.isEmpty()) {
        res.error = QStringLiteral("Cannot identify the profile separation commit");
        return res;
      }
      const QJsonObject pending{{"commit", commit.out},
                                {"profileAliases", encodeAliases(res.merged.profileAliases)},
                                {"versions", pendingVersions(local, res.merged)}};
      if(!writeFileAtomic(pendingPath, QJsonDocument(pending).toJson(QJsonDocument::Compact), &res.error)) {
        return res;
      }
    }
    if(!checked({"push", "origin", branch})) {
      return res;
    }
    res.pushed = true;
  }
  if(!options.deferBase && !saveSyncBase(baseDir, res.merged, &res.error)) {
    return res;
  }
  res.ok = true;
  return res;
}

}  // namespace heap::sync
