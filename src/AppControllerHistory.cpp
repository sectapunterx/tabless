// The time machine (APP-162): the history/ snapshots the save path writes
// (storage/Snapshots.h), read back — listed, compared with now, and restored
// whole, one profile at a time, or one task, note or doc page at a time.

#include "AppController.h"
#include "StateSerializer.h"

#include "platform/Paths.h"
#include "profile/ProfileArchive.h"
#include "storage/AsyncSaver.h"
#include "storage/Attachments.h"
#include "storage/Snapshots.h"
#include "storage/StateIO.h"
#include "sync/GitSyncPolicy.h"
#include "text/LocaleFormat.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QScopedValueRollback>
#include <QSet>
#include <QTemporaryFile>
#include <QThread>
#include <QTimer>
#include <QUuid>

#include <algorithm>
#include <atomic>
#include <limits>
#include <type_traits>
#include <utility>

namespace {

// Past this many rows, a "deleted since" list is not something anyone scrolls.
constexpr int kMaxListedItems = 500;

struct Counts {
  int added = 0;
  int removed = 0;
  int changed = 0;
};

// Whether two versions of an element say the same thing. The order key is left
// out: loading spreads tied ranks and a drag renumbers neighbours, neither of
// which is an edit anyone would want to roll back one card at a time.
template<typename T>
bool sameContent(const T& a, const T& b) {
  if constexpr(std::is_same_v<T, Note>) {
    // A file acknowledgement alone is not a version the user can restore.
    if(a.vaultHash != b.vaultHash) {
      T acknowledged = b;
      acknowledged.vaultHash = a.vaultHash;
      return a == acknowledged;
    }
  }
  if constexpr(requires { a.rank; }) {
    if(a.rank != b.rank) {
      T unranked = b;
      unranked.rank = a.rank;
      return a == unranked;
    }
  }
  return a == b;
}

// Compares two collections of elements with an `id`: what `now` has that
// `then` did not (added), the reverse (removed), and what both hold but
// differently (changed). `removedOut` / `changedOut` get those elements of `then`.
template<typename T>
Counts diffById(const QVector<T>& then, const QVector<T>& now, QVector<T>* removedOut, QVector<T>* changedOut) {
  Counts c;
  QHash<QString, const T*> byId;
  for(const T& x : now) {
    byId.insert(x.id, &x);
  }
  QSet<QString> thenIds;
  for(const T& x : then) {
    thenIds.insert(x.id);
    const T* cur = byId.value(x.id, nullptr);
    if(!cur) {
      ++c.removed;
      if(removedOut) {
        removedOut->append(x);
      }
    } else if(!sameContent(*cur, x)) {
      ++c.changed;
      if(changedOut) {
        changedOut->append(x);
      }
    }
  }
  for(const T& x : now) {
    if(!thenIds.contains(x.id)) {
      ++c.added;
    }
  }
  return c;
}

QVariantMap itemRow(const QString& kind,
                    const QString& id,
                    const QString& title,
                    const QString& profileId,
                    const QString& profileName,
                    bool profileExists) {
  return QVariantMap{{QStringLiteral("kind"), kind},
                     {QStringLiteral("id"), id},
                     {QStringLiteral("title"), title},
                     {QStringLiteral("profileId"), profileId},
                     {QStringLiteral("profileName"), profileName},
                     {QStringLiteral("profileExists"), profileExists}};
}

// "Restore everything" brings back the data — profiles, events, task history —
// and not the app's settings (TM-3). Those describe the install, not a moment
// of the work: the theme, the shortcuts, the integrations, and the time
// machine's own retention, which taken back to the snapshot's (the 30-day
// default, typically) let the next hourly copy prune the months of history
// the user had asked to keep. The snapshot is brought up to this build's
// schema first, so the settings it is given are read at the version they were
// written in. Only `demoActive` comes from the snapshot: it says whether the
// restored profiles are the seeded demo.
void applyCurrentSettings(QJsonObject& root, const QJsonObject& now, const QDateTime& at, const QVector<Profile>& live) {
  heap::profiles::prepareRestoredState(root, at, live);
  if(!now.value(QStringLiteral("settings")).isObject()) {
    heap::sync::resetRestoredScope(root);
    return;
  }
  const QJsonObject then = root.value(QStringLiteral("settings")).toObject();
  QJsonObject settings = now.value(QStringLiteral("settings")).toObject();
  const QString demo = QStringLiteral("demoActive");
  if(then.contains(demo)) {
    settings.insert(demo, then.value(demo));
  } else {
    settings.remove(demo);
  }
  root.insert(QStringLiteral("settings"), settings);
  heap::sync::resetRestoredScope(root);
}

}  // namespace

QString AppController::historyDirPath() const {
  return heap::history::dirFor(heap::paths::dataDir());
}

namespace {
QVariantList snapshotRows(const QString& dir, bool twelveHour) {
  QVariantList out;
  for(const heap::history::SnapshotFile& f : heap::history::list(dir)) {
    const QJsonObject s = heap::history::readSummary(dir + QLatin1Char('/') + f.name);
    out.append(QVariantMap{{QStringLiteral("name"), f.name},
                           {QStringLiteral("at"), f.at.toString(Qt::ISODate)},
                           {QStringLiteral("day"), f.at.date().toString(Qt::ISODate)},
                           {QStringLiteral("time"), heap::text::formatTime(f.at.time(), twelveHour)},
                           {QStringLiteral("sizeKb"), qMax<qint64>(1, f.bytes / 1024)},
                           {QStringLiteral("tag"), f.tag},
                           {QStringLiteral("profiles"), s.value(QStringLiteral("profiles")).toInt()},
                           {QStringLiteral("tasks"), s.value(QStringLiteral("tasks")).toInt()},
                           {QStringLiteral("notes"), s.value(QStringLiteral("notes")).toInt()},
                           {QStringLiteral("docs"), s.value(QStringLiteral("docs")).toInt(-1)},
                           {QStringLiteral("people"), s.value(QStringLiteral("people")).toInt(-1)},
                           {QStringLiteral("events"), s.value(QStringLiteral("events")).toInt(-1)}});
  }
  return out;
}

int nextTicket(int previous) {
  return previous == std::numeric_limits<int>::max() ? 1 : previous + 1;
}

struct SnapshotStamp {
  QString path;
  qint64 size = -1;
  QDateTime modified;

  bool operator==(const SnapshotStamp&) const = default;

  static SnapshotStamp capture(const QString& path) {
    const QFileInfo file(path);
    if(!file.isFile() || file.isSymLink() || file.isJunction()) {
      return {};
    }
    return {file.canonicalFilePath(), file.size(), file.lastModified()};
  }
};

QJsonObject snapshotDocument(const QString& dir, const QString& name, QByteArray& hash, QString& errorKey) {
  if(!heap::history::parseName(name) || name.contains(QLatin1Char('/')) || name.contains(QChar(0x5C))) {
    errorKey = QStringLiteral("history.notFound");
    return {};
  }
  bool over = false;
  const auto bytes = heap::history::read(dir + QLatin1Char('/') + name, nullptr, &over);
  const auto doc = QJsonDocument::fromJson(bytes);
  if(bytes.isEmpty() || !doc.isObject() || !heap::storage::validateShape(doc.object())) {
    errorKey = over ? QStringLiteral("tm.tooLarge") : QStringLiteral("history.damaged");
    return {};
  }
  auto root = doc.object();
  const int schema = root.value(QStringLiteral("schemaVersion")).toInt(1);
  if(schema < 3 || schema > heap::state::kSchemaVersion) {
    errorKey = schema < 3 ? QStringLiteral("history.damaged") : QStringLiteral("history.newer");
    return {};
  }
  hash = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
  heap::state::migrateState(root, schema);
  return root;
}
}  // namespace

namespace {
// Export the actual text of local drafts, never editor options, links to
// server actions or connection settings. The destination profile has new
// IDs, so on import draft text becomes notes rather than pending actions.
QJsonArray recoveryDrafts(const QJsonObject& drafts) {
  QJsonArray rows;
  for(auto it = drafts.constBegin(); it != drafts.constEnd(); ++it) {
    if(it.key() == QLatin1String("chain")) {
      continue;
    }
    const auto item = it.value().toObject();
    const auto append = [&](const QJsonObject& row) {
      const QString text = row.value("text").toString();
      if(!text.trimmed().isEmpty()) {
        rows.append(text);
      }
    };
    append(item);
    const auto previous = item.value("previous").toArray();
    for(const auto& row : previous) {
      append(row.toObject());
    }
  }
  return rows;
}

bool validCopyTarget(const QString& directory, const QString& path) {
  const QFileInfo target(path);
  const auto parent = target.dir().canonicalPath();
  const auto root = QDir(directory).canonicalPath();
  const auto matches = [](const QString& base, const QString& location) {
    return !base.isEmpty() &&
           (location.compare(base, Qt::CaseInsensitive) == 0 || location.startsWith(base + QLatin1Char('/'), Qt::CaseInsensitive));
  };
#ifdef Q_OS_WIN
  if(target.fileName().contains(QLatin1Char(':'))) {
    return false;  // alternate data stream
  }
#endif
  return target.isAbsolute() && !target.exists() && !target.isSymLink() && !target.isJunction() && !parent.isEmpty() &&
         !matches(root, parent) && !matches(QDir(directory).absolutePath(), target.absolutePath()) &&
         target.suffix().compare(QStringLiteral("json"), Qt::CaseInsensitive) == 0;
}

bool matchesCopy(QIODevice& input, const QByteArray& digest) {
  QCryptographicHash hash(QCryptographicHash::Sha256);
  return hash.addData(&input) && hash.result() == digest;
}

struct RecoveryCopy {
  QString error;
  QByteArray digest;
  SnapshotStamp stamp;
  bool canImport = false;
};

void writeRecovery(RecoveryCopy& result, const QString& directory, const QString& path, const QByteArray& bytes) {
  if(!validCopyTarget(directory, path)) {
    result.error = QStringLiteral("storage.recovery.newFile");
    return;
  }
  if(bytes.isEmpty() || bytes.size() > heap::history::kMaxSnapshotBytes) {
    result.error = QStringLiteral("storage.recovery.tooLarge");
    return;
  }
  result.digest = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
  QTemporaryFile out(QFileInfo(path).dir().filePath(QStringLiteral(".tabless-copy-XXXXXX")));
  if(!out.open() || out.write(bytes) != bytes.size() || !out.flush() || !out.seek(0) || !matchesCopy(out, result.digest) ||
     !validCopyTarget(directory, path) || !out.rename(path)) {
    result.error = QStringLiteral("storage.recovery.writeFailed");
    return;
  }
  out.setAutoRemove(false);
  out.close();
  result.stamp = SnapshotStamp::capture(path);
}
}  // namespace

QVariantMap AppController::storageRecovery() const {
  return {{"busy", m_storageRecoveryBusy},
          {"edited", m_editsWhileBlocked},
          {"path", QDir::toNativeSeparators(m_recoveryCopyPath)},
          {"key", m_recoveryCopyKey}};
}

void AppController::clearRecoveryCopy() {
  m_recoveryCopyPath.clear();
  m_recoveryCopyKey.clear();
  m_recoveryCopyHash.clear();
}

void AppController::endStorageRecovery() {
  m_storageRecoveryBusy = false;
  emit storageRecoveryChanged();
  emit storageRecoveryFinished();
}

bool AppController::saveStateCopyTo(const QUrl& fileUrl) {
  if(m_loading || m_storageRecoveryBusy || m_exitStage != ExitStage::Idle || m_snapshotRestore || !fileUrl.isLocalFile() ||
     !fileUrl.host().isEmpty()) {
    emit toast(tr_("storage.recovery.newFile"), QStringLiteral("warning"));
    return false;
  }
  emit flushEditorsRequested();
  snapshotActiveProfile();
  const auto path = fileUrl.toLocalFile();
  const auto revision = m_storageRevision;
  const auto owner = m_activeProfileId;
  const auto statePath = stateFilePath();
  const auto copy = std::make_shared<RecoveryCopy>();
  // Only portable content goes into a recovery file. In particular do not
  // serialize the whole settings tree, which can include private endpoints.
  const QJsonObject header{{"kind", "tabless.recovery"},
                           {"schemaVersion", heap::state::kSchemaVersion},
                           {"activeProfileId", owner},
                           {"appVersion", appVersion()},
                           {"exportedAt", QDateTime::currentDateTime().toString(Qt::ISODate)}};
  auto* worker = QThread::create([copy,
                                  path,
                                  dir = dataDir(),
                                  head = header,
                                  profiles = m_profiles,
                                  events = m_events.items(),
                                  drafts = m_settingsExtra.value("quickNotes").toObject(),
                                  history = m_history]() mutable {
    QJsonArray rows;
    for(auto& profile : profiles) {
      heap::state::dropPassThrough(profile);
      auto row = heap::state::profileToJson(profile);
      const auto texts = recoveryDrafts(drafts.value(profile.id).toObject());
      if(!texts.isEmpty()) {
        row["recoveryDrafts"] = texts;
      }
      rows.append(row);
    }
    heap::state::dropPassThrough(events);
    head["profiles"] = rows;
    head["events"] = heap::state::eventsToJson(events);
    if(!history.isEmpty()) {
      head["taskHistory"] = history.toJson();
    }
    copy->canImport = heap::profiles::validRecoveryProfiles(head);
    writeRecovery(*copy, dir, path, QJsonDocument(head).toJson(QJsonDocument::Compact));
  });
  m_storageRecoveryBusy = true;
  emit storageRecoveryChanged();
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, copy, path, revision, owner, statePath] {
    emit flushEditorsRequested();
    const auto display = QDir::toNativeSeparators(path);
    if(!copy->error.isEmpty()) {
      emit toast(tr_(copy->error), QStringLiteral("warning"));
    } else if(copy->stamp.path.isEmpty() || copy->stamp != SnapshotStamp::capture(path)) {
      emit toast(tr_("storage.recovery.copyChanged"), QStringLiteral("warning"));
    } else if(!copy->canImport) {
      emit toast(tr_("storage.recovery.reviewFailed").arg(display), QStringLiteral("warning"));
    } else if(revision != m_storageRevision || owner != m_activeProfileId || statePath != stateFilePath()) {
      emit toast(tr_("storage.recovery.earlier").arg(display), QStringLiteral("warning"));
    } else {
      if(m_editsWhileBlocked || m_storageState == QLatin1String("writeFailed")) {
        m_recoveryCopyPath = path;
        m_recoveryCopyKey = QUuid::createUuid().toString(QUuid::Id128);
        m_recoveryCopyHash = copy->digest;
      }
      emit toast(tr_("storage.copySaved").arg(display));
    }
    endStorageRecovery();
  });
  worker->start(QThread::LowPriority);
  return true;
}

void AppController::requestStorageReload(bool automatic, const QString& reviewedCopy) {
  if(m_storageState != QLatin1String("unreadable") || m_loading || m_storageRecoveryBusy || m_exitStage != ExitStage::Idle) {
    return;
  }
  emit flushEditorsRequested();
  if(m_editsWhileBlocked && (automatic || reviewedCopy.isEmpty() || reviewedCopy != m_recoveryCopyKey)) {
    if(!automatic) {
      emit toast(tr_("storage.recovery.saveFirst"), QStringLiteral("warning"));
    }
    return;
  }

  struct Reload {
    SnapshotStamp source;
    SnapshotStamp copy;
    PreparedSnapshot prepared;
    QString error;
  };

  auto result = std::make_shared<Reload>();
  const auto source = stateFilePath();
  const auto owner = m_activeProfileId;
  const auto revision = m_storageRevision;
  const auto copyPath = m_recoveryCopyPath;
  auto* worker = QThread::create([result, source, copyPath, digest = m_recoveryCopyHash] {
    if(!copyPath.isEmpty()) {
      result->copy = SnapshotStamp::capture(copyPath);
      QFile copy(copyPath);
      if(result->copy.path.isEmpty() || !copy.open(QIODevice::ReadOnly) || !matchesCopy(copy, digest)) {
        result->error = QStringLiteral("storage.recovery.copyChanged");
        return;
      }
    }
    result->source = SnapshotStamp::capture(source);
    if(result->source.path.isEmpty()) {
      result->error = QStringLiteral("storage.stillLocked");
      return;
    }
    const auto read = heap::storage::readWithRetry(source, {});
    if(read.kind != heap::storage::ReadResult::Ok) {
      result->error = QStringLiteral("storage.stillLocked");
      return;
    }
    auto& ready = result->prepared;
    ready.root = QJsonDocument::fromJson(read.bytes).object();
    const auto schema = ready.root.value("schemaVersion").toInt(1);
    if(!heap::storage::validateShape(ready.root) || schema < 1 || schema > heap::state::kSchemaVersion) {
      result->error = QStringLiteral("storage.recovery.unsupported");
      return;
    }
    if(schema == heap::state::kSchemaVersion) {
      if(!heap::profiles::validRecoveryProfiles(ready.root)) {
        result->error = QStringLiteral("storage.recovery.unsupported");
        return;
      }
      for(const auto& item : ready.root.value("profiles").toArray()) {
        if(item.isObject()) {
          ready.profiles.append(heap::state::profileFromJson(item.toObject()));
        }
      }
      ready.events = heap::state::eventsFromJson(ready.root.value("events").toArray());
    }
  });
  m_storageRecoveryBusy = true;
  emit storageRecoveryChanged();
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, result, source, owner, revision, copyPath, reviewedCopy, automatic] {
    emit flushEditorsRequested();
    if(m_exitStage != ExitStage::Idle || m_storageState != QLatin1String("unreadable") || m_activeProfileId != owner ||
       revision != m_storageRevision || stateFilePath() != source || (m_editsWhileBlocked && reviewedCopy != m_recoveryCopyKey)) {
      result->error = QStringLiteral("storage.recovery.changed");
    } else if(result->error == QLatin1String("storage.recovery.copyChanged") ||
              (!copyPath.isEmpty() && result->copy != SnapshotStamp::capture(copyPath))) {
      clearRecoveryCopy();
      result->error = QStringLiteral("storage.recovery.copyChanged");
    } else if(result->error.isEmpty() && result->source != SnapshotStamp::capture(source)) {
      result->error = QStringLiteral("storage.stillLocked");
    }
    if(result->error.isEmpty()) {
      // Use exactly the document reviewed on the worker. A missing file on
      // retry is never a first launch and cannot seed an empty workspace.
      reloadStateFromDisk(&result->prepared);
      if(m_storageState == QLatin1String("ok")) {
        emit toast(tr_("storage.reopened"));
      }
    } else if(!automatic) {
      emit toast(tr_(result->error), QStringLiteral("warning"));
    }
    endStorageRecovery();
  });
  worker->start(QThread::LowPriority);
}

QVariantList AppController::listSnapshots() const {
  return snapshotRows(historyDirPath(), twelveHourClock());
}

int AppController::requestSnapshotList() {
  if(m_listingSnapshots) {
    return m_snapshotListTicket;
  }
  m_listingSnapshots = true;
  m_snapshotListTicket = nextTicket(m_snapshotListTicket);
  const auto rows = std::make_shared<QVariantList>();
  auto* worker = QThread::create([rows, dir = historyDirPath(), twelveHour = twelveHourClock()] {
    *rows = snapshotRows(dir, twelveHour);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, rows]() {
    m_listingSnapshots = false;
    emit snapshotListReady(m_snapshotListTicket, *rows);
  });
  worker->start(QThread::LowPriority);
  return m_snapshotListTicket;
}

// A copy before an import or an update replaces what is there (Settings →
// Safety net "Snapshot before import and update", on unless switched off).
bool AppController::snapshotBeforeChange(const QString& tag) {
  if(m_saveBlocked || m_loading) {
    return false;
  }
  if(tag != QStringLiteral("update") &&
     !settingsMap().value(QStringLiteral("data")).toMap().value(QStringLiteral("snapshotBeforeImport"), true).toBool()) {
    return m_storageState != QLatin1String("writeFailed");
  }
  return !takeSnapshotNow(tag).isEmpty();
}

QString AppController::takeSnapshotNow(const QString& tag) {
  emit flushEditorsRequested();
  // What is on disk has to be what is on screen: a pending edit goes first.
  if(!m_saveBlocked && !m_loading) {
    if(m_saveTimer) {
      m_saveTimer->stop();
    }
    saveStateNow();
  }
  if(m_saver) {
    m_saver->flush();
  }
  if(m_loading || m_storageState == QLatin1String("writeFailed")) {
    // The existing file could be older than the visible edits. Never
    // authorize replacement by taking a backup of that stale file.
    return {};
  }
  QFile f(stateFilePath());
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  const QByteArray bytes = f.readAll();
  f.close();
  const QJsonDocument doc = QJsonDocument::fromJson(bytes);
  if(!doc.isObject()) {
    return {};
  }
  return heap::history::write(historyDirPath(), bytes, heap::history::summarize(doc.object()), QDateTime::currentDateTime(), tag);
}

// The worker owns data copies only. Never pass a model, editor or the
// controller itself across threads. Qt containers share unchanged values.
struct AppController::SnapshotReview {
  QString name;
  QString owner;
  QString errorKey;
  QByteArray hash;
  QVector<Profile> pastProfiles;
  QVector<CalEvent> pastEvents;
  QVector<Profile> liveProfiles;
  QVector<CalEvent> liveEvents;
  bool compared = false;

  bool read(const QString& dir);
  QVariantMap compare(const QString& filter) const;
};

bool AppController::SnapshotReview::read(const QString& dir) {
  const auto root = snapshotDocument(dir, name, hash, errorKey);
  if(root.isEmpty()) {
    return false;
  }
  QVector<Profile> profiles;
  const QVector<CalEvent> events = heap::state::eventsFromJson(root.value(QStringLiteral("events")).toArray());
  const QJsonArray profilesArr = root.value(QStringLiteral("profiles")).toArray();
  QDateTime captured;
  heap::history::parseName(name, &captured);
  for(const auto& v : profilesArr) {
    profiles.append(heap::state::profileFromJson(v.toObject()));
    heap::profiles::freezeTimers(profiles.last(), captured);
  }
  pastProfiles = std::move(profiles);
  pastEvents = events;
  return true;
}

QVariantMap AppController::SnapshotReview::compare(const QString& filter) const {
  QVariantMap out;
  QDateTime at;
  heap::history::parseName(name, &at);
  const QString query = filter.trimmed();
  QHash<QString, const Profile*> current;
  QSet<QString> taskIdsNow;
  for(const Profile& p : std::as_const(liveProfiles)) {
    current.insert(p.id, &p);
    for(const Task& t : p.tasks) {
      taskIdsNow.insert(t.id);
    }
  }

  Counts totalTasks;
  Counts totalNotes;
  Counts totalPeople;
  QVariantList profiles;
  QVariantList missing;
  QVariantList changed;
  QVariantList nowOnly;
  QStringList profileChanges;
  int matches = 0;
  auto listItem = [&](QVariantList& list,
                      const QString& kind,
                      const QString& id,
                      const QString& title,
                      const QString& profileId,
                      const QString& profileName,
                      bool exists) {
    if(!query.isEmpty() && !title.contains(query, Qt::CaseInsensitive) && !id.contains(query, Qt::CaseInsensitive) &&
       !profileName.contains(query, Qt::CaseInsensitive)) {
      return;
    }
    ++matches;
    if(list.size() < kMaxListedItems) {
      list.append(itemRow(kind, id, title, profileId, profileName, exists));
    }
  };
  const auto add = [](Counts& total, const Counts& c) {
    total.added += c.added;
    total.removed += c.removed;
    total.changed += c.changed;
  };
  const Profile empty;
  for(const Profile& then : std::as_const(pastProfiles)) {
    const bool exists = current.contains(then.id);
    const Profile& now = *current.value(then.id, &empty);
    if(!exists || then.name != now.name || then.color != now.color || then.statuses != now.statuses || then.savedViews != now.savedViews ||
       then.waitingOn != now.waitingOn || then.docsState != now.docsState || then.statusLog != now.statusLog || then.extra != now.extra) {
      profileChanges.append(then.name);
    }
    auto compare = [&]<typename T>(const QVector<T>& past, const QVector<T>& live, const QString& kind, Counts& total) {
      QVector<T> gone;
      QVector<T> edited;
      const Counts counts = diffById(past, live, &gone, &edited);
      add(total, counts);
      const auto append = [&](QVariantList& target, const T& value) {
        QString label;
        if constexpr(std::is_same_v<T, Person>) {
          label = value.name;
          if(!value.question.isEmpty()) {
            label += QStringLiteral(" · ") + value.question;
          }
        } else {
          label = value.title;
        }
        listItem(target, kind, value.id, label, then.id, then.name, exists);
      };
      for(const T& value : std::as_const(gone)) {
        if(kind != QLatin1String("task") || !taskIdsNow.contains(value.id)) {
          append(missing, value);
        }
      }
      for(const T& value : std::as_const(edited)) {
        append(changed, value);
      }
      if(counts.added) {
        QSet<QString> pastIds;
        for(const auto& value : past) {
          pastIds.insert(value.id);
        }
        for(const auto& value : live) {
          if(!pastIds.contains(value.id)) {
            append(nowOnly, value);
          }
        }
      }
      return counts;
    };
    const auto t = compare(then.tasks, now.tasks, QStringLiteral("task"), totalTasks);
    const auto n = compare(then.notes, now.notes, QStringLiteral("note"), totalNotes);
    const auto d = compare(then.docPages, now.docPages, QStringLiteral("doc"), totalNotes);
    const auto p = compare(then.people, now.people, QStringLiteral("person"), totalPeople);
    profiles.append(QVariantMap{{"id", then.id},
                                {"name", then.name},
                                {"color", then.color},
                                {"tasks", then.tasks.size()},
                                {"notes", then.notes.size()},
                                {"docs", then.docPages.size()},
                                {"people", then.people.size()},
                                {"existsNow", exists},
                                {"tasksAdded", t.added},
                                {"tasksRemoved", t.removed},
                                {"tasksChanged", t.changed},
                                {"notesAdded", n.added + d.added},
                                {"notesRemoved", n.removed + d.removed},
                                {"notesChanged", n.changed + d.changed},
                                {"peopleAdded", p.added},
                                {"peopleRemoved", p.removed},
                                {"peopleChanged", p.changed}});
  }
  // The calendar is global. Count each event once, including events with no
  // profile and overrides of a recurring series.
  QVector<CalEvent> goneEvents;
  QVector<CalEvent> editedEvents;
  const auto eventCounts = diffById(pastEvents, liveEvents, &goneEvents, &editedEvents);
  const auto listEvent = [&](QVariantList& target, const CalEvent& event) {
    const auto* profile = current.value(event.profileId, nullptr);
    listItem(target,
             QStringLiteral("event"),
             event.id,
             event.title + QStringLiteral(" · ") + event.date.toString(Qt::ISODate),
             event.profileId,
             profile ? profile->name : QString(),
             profile || event.profileId.isEmpty());
  };
  for(const auto& event : std::as_const(goneEvents)) {
    listEvent(missing, event);
  }
  for(const auto& event : std::as_const(editedEvents)) {
    listEvent(changed, event);
  }
  if(eventCounts.added) {
    QSet<QString> ids;
    for(const auto& event : std::as_const(pastEvents)) {
      ids.insert(event.id);
    }
    for(const auto& event : liveEvents) {
      if(!ids.contains(event.id)) {
        listEvent(nowOnly, event);
      }
    }
  }
  QSet<QString> thenIds;
  for(const Profile& then : std::as_const(pastProfiles)) {
    thenIds.insert(then.id);
  }
  QVariantList removedProfiles;
  for(const Profile& p : std::as_const(liveProfiles)) {
    if(thenIds.contains(p.id)) {
      continue;
    }
    totalTasks.added += static_cast<int>(p.tasks.size());
    totalNotes.added += static_cast<int>(p.notes.size() + p.docPages.size());
    totalPeople.added += static_cast<int>(p.people.size());
    removedProfiles.append(QVariantMap{{"id", p.id},
                                       {"name", p.name},
                                       {"tasks", p.tasks.size()},
                                       {"notes", p.notes.size() + p.docPages.size()},
                                       {"people", p.people.size()}});
  }
  QVariantMap totals;
  const auto put = [&](const QString& key, const Counts& c) {
    totals[key + "Added"] = c.added;
    totals[key + "Removed"] = c.removed;
    totals[key + "Changed"] = c.changed;
  };
  put("tasks", totalTasks);
  put("notes", totalNotes);
  put("events", eventCounts);
  put("people", totalPeople);
  out["ok"] = true;
  out["name"] = name;
  out["at"] = at.toString(Qt::ISODate);
  out["removedProfiles"] = removedProfiles;
  out["profiles"] = profiles;
  out["profileChanges"] = profileChanges;
  out["totals"] = totals;
  out["missing"] = missing;
  out["changed"] = changed;
  out["nowOnly"] = nowOnly;
  out["matches"] = matches;
  return out;
}

bool AppController::loadSnapshot(const QString& name, QString* error) {
  if(m_snapshotReview && m_snapshotReview->name == name && !name.isEmpty()) {
    return true;
  }
  auto data = std::make_shared<SnapshotReview>();
  data->name = name;
  if(!data->read(historyDirPath())) {
    *error = tr_(data->errorKey);
    return false;
  }
  m_snapshotReview = std::move(data);
  return true;
}

QVariantMap AppController::previewSnapshot(const QString& name, const QString& filter) {
  QString error;
  if(!loadSnapshot(name, &error)) {
    return {{"ok", false}, {"error", error}};
  }
  const auto review = m_snapshotReview;
  emit flushEditorsRequested();
  snapshotActiveProfile();
  review->owner = m_activeProfileId;
  review->liveProfiles = m_profiles;
  review->liveEvents = m_events.items();
  review->compared = true;
  return review->compare(filter);
}

int AppController::requestSnapshotPreview(const QString& name, const QString& filter) {
  if(name.isEmpty()) {
    return 0;
  }
  // At most one read and the newest pending request, even if the user
  // holds an arrow key or filters a large history on a slow disk.
  m_snapshotTicket = nextTicket(m_snapshotTicket);
  m_snapshotQueuedName = name;
  m_snapshotQueuedQuery = filter;
  if(!m_readingSnapshot) {
    startSnapshotPreview();
  }
  return m_snapshotTicket;
}

void AppController::releaseSnapshotPreview(int ticket) {
  if(!ticket || ticket != m_snapshotTicket) {
    return;
  }
  m_snapshotTicket = nextTicket(ticket);
  m_snapshotQueuedName.clear();
  m_snapshotQueuedQuery.clear();
  m_snapshotReview.reset();
}

void AppController::startSnapshotPreview() {
  const auto ticket = m_snapshotTicket;
  auto data = std::make_shared<SnapshotReview>();
  data->name = std::exchange(m_snapshotQueuedName, {});
  const auto filter = std::exchange(m_snapshotQueuedQuery, {});
  m_readingSnapshot = true;
  if(m_snapshotReview && m_snapshotReview->name == data->name) {
    data->hash = m_snapshotReview->hash;
    data->pastProfiles = m_snapshotReview->pastProfiles;
    data->pastEvents = m_snapshotReview->pastEvents;
  }
  emit flushEditorsRequested();
  snapshotActiveProfile();
  data->owner = m_activeProfileId;
  data->liveProfiles = m_profiles;
  data->liveEvents = m_events.items();
  data->compared = true;
  auto out = std::make_shared<QVariantMap>();
  auto* worker = QThread::create([data, out, dir = historyDirPath(), filter] {
    if(!data->hash.isEmpty() || data->read(dir)) {
      *out = data->compare(filter);
    }
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, ticket, data, out]() {
    m_readingSnapshot = false;
    if(ticket == m_snapshotTicket) {
      if(data->errorKey.isEmpty()) {
        m_snapshotReview = data;
      } else {
        m_snapshotReview.reset();
        *out = {{"ok", false}, {"error", tr_(data->errorKey)}};
      }
      emit snapshotPreviewReady(ticket, data->name, *out);
    }
    if(!m_readingSnapshot && !m_snapshotQueuedName.isEmpty()) {
      startSnapshotPreview();
    }
  });
  worker->start(QThread::LowPriority);
}

bool AppController::reviewStillApplies(const QString& name, const QString& kind, const QString& profileId, const QString& itemId) {
  const auto review = m_snapshotReview;
  emit flushEditorsRequested();
  if(!review || review->name != name || !review->compared) {
    return true;  // Recovery at startup has a separate confirmation.
  }
  snapshotActiveProfile();
  const auto unchanged = [&itemId](const auto& seen, const auto& live) {
    const auto match = [&itemId](const auto& v) {
      return v.id == itemId;
    };
    const auto a = std::find_if(seen.cbegin(), seen.cend(), match);
    const auto b = std::find_if(live.cbegin(), live.cend(), match);
    return a == seen.cend() ? b == live.cend() : b != live.cend() && *a == *b;
  };
  bool valid = false;
  if(kind.isEmpty()) {
    valid = review->owner == m_activeProfileId && review->liveProfiles == m_profiles && review->liveEvents == m_events.items();
  } else if(kind == QLatin1String("event")) {
    valid = unchanged(review->liveEvents, m_events.items());
  } else {
    const int row = profileIndexOf(profileId);
    const auto& seen = review->liveProfiles;
    auto it = std::find_if(seen.cbegin(), seen.cend(), [&](const Profile& p) {
      return p.id == profileId;
    });
    if(row >= 0 && it != seen.cend()) {
      const auto& live = m_profiles.at(row);
      if(kind == QLatin1String("task")) {
        valid = unchanged(it->tasks, live.tasks);
      } else if(kind == QLatin1String("note")) {
        valid = unchanged(it->notes, live.notes);
      } else if(kind == QLatin1String("doc")) {
        valid = unchanged(it->docPages, live.docPages);
      } else {
        valid = kind == QLatin1String("person") && unchanged(it->people, live.people);
      }
    }
  }
  if(!valid) {
    emit toast(tr_("history.changed"), QStringLiteral("warning"));
  }
  return valid;
}

bool AppController::revealSnapshot(const QString& name) const {
  if(!heap::history::parseName(name)) {
    return false;
  }
  const QString path = historyDirPath() + QLatin1Char('/') + name;
  return QFile::exists(path) && heap::attachments::shell(path, true);
}

struct AppController::SnapshotRestore {
  // The UI owns admission and the final rename. Only the saver worker ever
  // populates the prepared data, before it publishes this generation's result.
  QString name;
  QString owner;
  QString statePath;
  QString sourcePath;
  QByteArray expectedHash;
  QVector<Profile> liveProfiles;
  QVector<CalEvent> liveEvents;
  int ticket = 0;
  int previewTicket = 0;
  quint64 generation = 0;
  std::atomic_bool canceled = false;
  bool saved = false;
  QString errorKey;
  SnapshotStamp source;
  SnapshotStamp state;
  SnapshotStamp recovery;
  QDateTime at;
  PreparedSnapshot prepared;
  QByteArray bytes;
};

bool AppController::canRestoreSnapshot() const {
  return !m_loading && !m_saveBlocked && !m_storageRecoveryBusy && !m_gitSyncRunning && m_exitStage == ExitStage::Idle &&
         (!m_profileTransfer || !m_profileTransfer->busy()) && m_storageState != QLatin1String("writeFailed");
}

std::shared_ptr<AppController::SnapshotRestore> AppController::beginSnapshotRestore(const QString& name) {
  if(m_snapshotRestore || !canRestoreSnapshot()) {
    emit toast(tr_(m_saveBlocked || m_storageState == QLatin1String("writeFailed") ? "backup.snapshotFailed" : "tm.restoreBusy"),
               QStringLiteral("warning"));
    return {};
  }
  if(!heap::history::parseName(name)) {
    emit toast(tr_("history.notFound"), QStringLiteral("warning"));
    return {};
  }
  auto request = std::make_shared<SnapshotRestore>();
  request->owner = m_activeProfileId;
  request->name = name;
  request->previewTicket = m_snapshotTicket;
  request->statePath = stateFilePath();
  request->sourcePath = historyDirPath() + QLatin1Char('/') + name;
  request->source = SnapshotStamp::capture(request->sourcePath);
  if(request->source.path.isEmpty()) {
    emit toast(tr_("history.notFound"), QStringLiteral("warning"));
    return {};
  }
  if(m_snapshotReview && m_snapshotReview->name == name) {
    request->expectedHash = m_snapshotReview->hash;
  }
  if(!reviewStillApplies(name)) {
    return {};
  }
  if(m_snapshotRestore || !canRestoreSnapshot() || request->owner != m_activeProfileId || request->previewTicket != m_snapshotTicket) {
    emit toast(tr_("history.changed"), QStringLiteral("warning"));
    return {};
  }
  if(m_saveTimer) {
    m_saveTimer->stop();
  }
  snapshotActiveProfile();
  request->liveProfiles = m_profiles;
  request->liveEvents = m_events.items();
  request->generation = m_saveGeneration + 1;
  request->ticket = m_snapshotRestoreTicket = nextTicket(m_snapshotRestoreTicket);
  m_snapshotRestore = request;
  saveStateNow();
  return request;
}

int AppController::requestSnapshotRestore(const QString& name, int previewTicket) {
  const bool recovering = !previewTicket && (m_storageState == QLatin1String("damaged") || m_storageState == QLatin1String("recovered"));
  const bool reviewed = previewTicket > 0 && previewTicket == m_snapshotTicket && !m_readingSnapshot && m_snapshotReview &&
                        m_snapshotReview->compared && m_snapshotReview->name == name;
  if(!reviewed && !recovering) {
    emit toast(tr_("history.changed"), QStringLiteral("warning"));
    return 0;
  }
  const auto request = beginSnapshotRestore(name);
  return request ? request->ticket : 0;
}

void AppController::cancelSnapshotRestore(int ticket) {
  if(m_snapshotRestore && m_snapshotRestore->ticket == ticket) {
    m_snapshotRestore->canceled.store(true);
    m_snapshotRestore.reset();
    emit snapshotRestoreFinished(ticket, false);
  }
}

std::shared_ptr<AppController::SnapshotRestore> AppController::pendingSnapshotRestore() const {
  return m_snapshotRestore && m_snapshotRestore->generation == m_saveGeneration + 1 ? m_snapshotRestore : nullptr;
}

void AppController::prepareSnapshotRestore(
    SnapshotRestore& request, const QByteArray& current, const QJsonObject& root, const QString& dir, const QVector<Profile>& profiles) {
  if(request.canceled.load()) {
    return;
  }
  if(current.size() > heap::history::kMaxSnapshotBytes) {
    request.errorKey = QStringLiteral("tm.currentTooLarge");
    return;
  }
  request.state = SnapshotStamp::capture(request.statePath);
  if(request.state.path.isEmpty() || request.state.size != current.size() || request.source != SnapshotStamp::capture(request.sourcePath)) {
    request.errorKey = QStringLiteral("history.changed");
    return;
  }
  QByteArray hash;
  auto& ready = request.prepared;
  ready.root = snapshotDocument(dir, request.name, hash, request.errorKey);
  if(!request.errorKey.isEmpty() || request.canceled.load()) {
    return;
  }
  if(!request.expectedHash.isEmpty() && hash != request.expectedHash) {
    request.errorKey = QStringLiteral("history.changed");
    return;
  }
  heap::history::parseName(request.name, &request.at);
  applyCurrentSettings(ready.root, root, request.at, profiles);
  request.bytes = QJsonDocument(ready.root).toJson(QJsonDocument::Compact);
  if(request.bytes.isEmpty() || request.bytes.size() > heap::history::kMaxSnapshotBytes) {
    request.errorKey = QStringLiteral("tm.currentTooLarge");
    return;
  }
  const auto rows = ready.root.value("profiles").toArray();
  for(const auto& row : rows) {
    if(request.canceled.load()) {
      return;
    }
    if(row.isObject()) {
      ready.profiles.append(heap::state::profileFromJson(row.toObject()));
    }
  }
  ready.events = heap::state::eventsFromJson(ready.root.value("events").toArray());
  if(request.canceled.load()) {
    return;
  }
  QFile persisted(request.statePath);
  if(!persisted.open(QIODevice::ReadOnly) || persisted.read(current.size() + 1) != current) {
    request.errorKey = QStringLiteral("history.changed");
    return;
  }
  persisted.close();
  // The replacement is never attempted unless the exact saved state comes
  // back from its recovery file. This verification also stays off the GUI.
  const auto name = heap::history::write(dir, current, heap::history::summarize(root), QDateTime::currentDateTime(), QStringLiteral("pre"));
  const auto path = dir + QLatin1Char('/') + name;
  request.recovery = SnapshotStamp::capture(path);
  if(name.isEmpty() || request.recovery.path.isEmpty() || heap::history::read(path) != current) {
    request.errorKey = QStringLiteral("backup.snapshotFailed");
  }
}

void AppController::snapshotRestoreSaved(const heap::storage::SaveOutcome& outcome) {
  const auto request = m_snapshotRestore;
  if(!request || outcome.generation < request->generation) {
    return;
  }
  // A newer coalesced save may supersede this one before it starts. Never
  // install the replacement inside AsyncSaver::flush (shutdown/import/reset).
  request->saved = outcome.generation == request->generation && outcome.ok;
  QMetaObject::invokeMethod(
      this,
      [this, request] {
        finishSnapshotRestore(request);
      },
      Qt::QueuedConnection);
}

bool AppController::finishSnapshotRestore(const std::shared_ptr<SnapshotRestore>& request) {
  if(m_snapshotRestore != request) {
    return false;
  }
  emit flushEditorsRequested();
  snapshotActiveProfile();
  if(m_snapshotRestore != request) {
    return false;
  }
  m_snapshotRestore.reset();
  bool ok = false;
  const bool changed = request->generation != m_saveGeneration || request->previewTicket != m_snapshotTicket ||
                       request->owner != m_activeProfileId || (m_saveTimer && m_saveTimer->isActive()) ||
                       request->statePath != stateFilePath() || request->liveProfiles != m_profiles ||
                       request->liveEvents != m_events.items();
  if(!changed && (!request->saved || !canRestoreSnapshot() || request->bytes.isEmpty() || !request->errorKey.isEmpty())) {
    emit toast(tr_(request->errorKey.isEmpty() ? QStringLiteral("backup.snapshotFailed") : request->errorKey), QStringLiteral("warning"));
  } else if(changed || request->state != SnapshotStamp::capture(request->statePath) ||
            request->source != SnapshotStamp::capture(request->sourcePath) ||
            request->recovery != SnapshotStamp::capture(request->recovery.path)) {
    emit toast(tr_("history.changed"), QStringLiteral("warning"));
  } else if(replaceStateFile(request->bytes, &request->prepared)) {
    ok = true;
    emit toast(tr_("history.restored").arg(dateTimeLabel(request->at, QStringLiteral("dayMonthYear"))));
  }
  emit snapshotRestoreFinished(request->ticket, ok);
  return ok;
}

bool AppController::restoreSnapshot(const QString& name) {
  // Synchronous C++ counterpart to previewSnapshot. UI callers always use
  // requestSnapshotRestore, including the damaged-file recovery dialog.
  const auto request = beginSnapshotRestore(name);
  if(!request) {
    return false;
  }
  m_saver->flush();
  return finishSnapshotRestore(request);
}

QString AppController::restoreSnapshotProfile(const QString& name, const QString& profileId) {
  if(m_snapshotRestore || m_saveBlocked || m_loading || m_storageState == QLatin1String("writeFailed")) {
    emit toast(tr_("backup.snapshotFailed"), QStringLiteral("warning"));
    return {};
  }
  emit flushEditorsRequested();
  QString error;
  if(!loadSnapshot(name, &error)) {
    emit toast(error, QStringLiteral("warning"));
    return {};
  }
  const auto review = m_snapshotReview;
  const auto it = std::find_if(review->pastProfiles.cbegin(), review->pastProfiles.cend(), [&profileId](const Profile& p) {
    return p.id == profileId;
  });
  if(it == review->pastProfiles.cend()) {
    emit toast(tr_("history.notFound"), QStringLiteral("warning"));
    return {};
  }
  QDateTime at;
  heap::history::parseName(name, &at);
  Profile copy = *it;
  for(Note& note : copy.notes) {
    note.vaultHash.clear();  // A separate profile has never acknowledged the file.
  }
  copy.name = uniqueProfileName(tr_("history.restoredName").arg(copy.name).arg(heap::text::formatTime(at.time(), twelveHourClock())));
  heap::profiles::retarget(copy, makeProfileId(copy.name));
  copy.createdAt = QDateTime::currentDateTime();
  QVector<CalEvent> events;
  for(const CalEvent& e : review->pastEvents) {
    if(e.profileId == profileId) {
      CalEvent local = e;
      local.invitation = {};
      local.response.clear();
      events.append(local);
    }
  }
  snapshotActiveProfile();
  // The copy's tasks are new tasks: an id the live profile still holds gets a
  // fresh one, and the copied events follow it (PLAT-9).
  reissueSharedTaskIds(copy, &events);
  // The copied overrides follow the copied series, as duplicateProfile's do (TM-1).
  addProfileEvents(copy, copy, events);
  m_profiles.push_back(copy);
  emit profilesChanged();
  emit toast(tr_("history.profileRestored").arg(copy.name));
  scheduleSave();
  return copy.id;
}

bool AppController::restoreSnapshotItem(const QString& name, const QString& kind, const QString& profileId, const QString& itemId) {
  if(m_snapshotRestore) {
    emit toast(tr_("tm.restoreBusy"), QStringLiteral("warning"));
    return false;
  }
  QString error;
  if(!loadSnapshot(name, &error)) {
    emit toast(error, QStringLiteral("warning"));
    return false;
  }
  const auto review = m_snapshotReview;
  if(m_saveBlocked || m_loading || m_storageState == QLatin1String("writeFailed")) {
    emit toast(tr_("backup.snapshotFailed"), QStringLiteral("warning"));
    return false;
  }
  if(!reviewStillApplies(name, kind, profileId, itemId)) {
    return false;
  }
  if(kind == QLatin1String("event")) {
    const auto it = std::find_if(review->pastEvents.cbegin(), review->pastEvents.cend(), [&](const CalEvent& event) {
      return event.id == itemId && event.profileId == profileId;
    });
    if(it == review->pastEvents.cend() || (!profileId.isEmpty() && profileIndexOf(profileId) < 0)) {
      emit toast(tr_("history.notFound"), QStringLiteral("warning"));
      return false;
    }
    CalEvent copy = *it;
    const int row = m_events.indexOfId(itemId);
    // A remote occurrence may still exist in the source. Never replay a
    // server identity, modify another workspace or invent an RSVP on restore.
    const bool detached =
        isSubscriptionEvent(copy.id) || isSubscriptionEvent(copy.masterId) || (row >= 0 && m_events.items().at(row).profileId != profileId);
    if(detached) {
      copy.id = mintEventId();
      copy.invitation = {};
      copy.response.clear();
    }
    if(!copy.masterId.isEmpty() && (detached || m_events.indexOfId(copy.masterId) < 0)) {
      copy.masterId.clear();
      copy.originalDate = {};
    }
    if(!profileId.isEmpty()) {
      setActiveProfileId(profileId);
    }
    if(!copy.taskId.isEmpty() && m_tasks.indexOfId(copy.taskId) < 0) {
      copy.taskId.clear();
    }
    {
      const UndoScope scope(this, tr_("history.undo.item").arg(copy.title));
      m_events.upsert(copy);
    }
    scheduleSave();
    emit undoableToast(tr_("history.itemRestored").arg(copy.title), 8);
    return true;
  }
  const auto pit = std::find_if(review->pastProfiles.cbegin(), review->pastProfiles.cend(), [&profileId](const Profile& p) {
    return p.id == profileId;
  });
  if(pit == review->pastProfiles.cend()) {
    emit toast(tr_("history.notFound"), QStringLiteral("warning"));
    return false;
  }
  if(profileIndexOf(profileId) < 0) {
    // Nowhere to put it back: the profile itself is gone.
    emit toast(tr_("history.profileGone").arg(pit->name), QStringLiteral("warning"));
    return false;
  }
  const Profile& then = *pit;

  if(kind == QLatin1String("person")) {
    const auto contact = std::find_if(then.people.cbegin(), then.people.cend(), [&itemId](const Person& p) {
      return p.id == itemId;
    });
    if(contact == then.people.cend()) {
      emit toast(tr_("history.notFound"), QStringLiteral("warning"));
      return false;
    }
    setActiveProfileId(profileId);
    {
      const UndoScope scope(this, tr_("history.undo.item").arg(contact->name));
      m_people.upsert(*contact);
    }
    scheduleSave();
    emit undoableToast(tr_("history.itemRestored").arg(contact->name), 8);
    return true;
  }

  if(kind == QLatin1String("task")) {
    const auto t = std::find_if(then.tasks.cbegin(), then.tasks.cend(), [&itemId](const Task& x) {
      return x.id == itemId;
    });
    if(t == then.tasks.cend()) {
      emit toast(tr_("history.notFound"), QStringLiteral("warning"));
      return false;
    }
    // A task id is a key across the app (TASKS-1): one that lives in another
    // profile now was moved, not lost, and two copies of it would collide.
    for(const Profile& p : m_profiles) {
      const QVector<Task>& tasks = p.id == m_activeProfileId ? m_tasks.items() : p.tasks;
      const bool holds = std::any_of(tasks.cbegin(), tasks.cend(), [&itemId](const Task& x) {
        return x.id == itemId;
      });
      if(holds && p.id != profileId) {
        emit toast(tr_("history.taskElsewhere").arg(itemId).arg(p.name), QStringLiteral("warning"));
        return false;
      }
    }
    setActiveProfileId(profileId);
    const bool wasGone = m_tasks.indexOfId(itemId) < 0;
    {
      const UndoScope scope(this, tr_("history.undo.item").arg(t->title));
      m_tasks.upsert(*t);
      // Its calendar blocks went with it (deleteTask); they come back with it.
      if(wasGone) {
        for(const CalEvent& e : review->pastEvents) {
          if(e.taskId == itemId && (e.profileId == profileId || e.profileId.isEmpty()) && !isSubscriptionEvent(e.id) &&
             !isSubscriptionEvent(e.masterId) && m_events.indexOfId(e.id) < 0) {
            m_events.upsert(e);
          }
        }
      }
    }
    noteTaskIdUsed(itemId);
    if(wasGone) {
      // Deleting a mirrored issue told its tracker "not mine"; bringing it
      // back withdraws that, as undoing the delete would.
      setExternalTaskDismissed(*t, false);
    }
    scheduleSave();
    emit undoableToast(tr_("history.itemRestored").arg(t->title), 8);
    return true;
  }

  if(kind == QLatin1String("note")) {
    const auto n = std::find_if(then.notes.cbegin(), then.notes.cend(), [&itemId](const Note& x) {
      return x.id == itemId;
    });
    if(n == then.notes.cend()) {
      emit toast(tr_("history.notFound"), QStringLiteral("warning"));
      return false;
    }
    setActiveProfileId(profileId);
    emit flushEditorsRequested();
    emit aboutToChangeActiveNote();
    syncActiveNoteBody();
    const QScopedValueRollback<bool> appUndo(m_noteAppHistory, true);
    {
      const UndoScope scope(this, tr_("history.undo.item").arg(n->title));
      Note restored = *n;
      const auto before = m_notes.items();
      const auto row = m_notes.indexOfId(itemId);
      const Note* old = row < 0 ? nullptr : &before.at(row);
      restored.vaultHash = heap::profiles::restoredVaultHash(restored.vaultSource, restored.vaultPath, old);
      m_notes.upsert(restored);
      if(!old || old->title != restored.title || old->folder != restored.folder || old->vaultSource != restored.vaultSource) {
        refreshNoteLinks(before, {}, {}, {itemId});
      }
    }
    reconcileActiveNote();
    scheduleSave();
    emit undoableToast(tr_("history.itemRestored").arg(n->title), 8);
    return true;
  }

  if(kind == QLatin1String("doc")) {
    const auto d = std::find_if(then.docPages.cbegin(), then.docPages.cend(), [&itemId](const DocPage& x) {
      return x.id == itemId;
    });
    if(d == then.docPages.cend()) {
      emit toast(tr_("history.notFound"), QStringLiteral("warning"));
      return false;
    }
    setActiveProfileId(profileId);
    emit flushEditorsRequested();
    DocPage page = *d;
    // Its parent may be gone too; a page under nothing is unreachable, so it
    // comes back at the top of the tree.
    if(!page.parentId.isEmpty() && m_docPages.indexOfId(page.parentId) < 0) {
      page.parentId.clear();
    }
    {
      const UndoScope scope(this, tr_("history.undo.item").arg(page.title));
      m_docPages.upsert(page);
    }
    if(page.id == m_activeDocPageId) {
      emit activeDocPageChanged();
    }
    scheduleSave();
    emit undoableToast(tr_("history.itemRestored").arg(page.title), 8);
    return true;
  }
  return false;
}
