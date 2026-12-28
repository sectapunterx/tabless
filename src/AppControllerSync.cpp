// Personal Git sync between machines (PLAN 8).
// Uses SyncSerializer + JsonMerger + GitSyncEngine with a Time Machine
// snapshot before every merge. Never syncs tokens, repo paths or window state.
// Runs git off the GUI thread so the UI never freezes.

#include "AppController.h"

#include "sync/GitSyncEngine.h"

#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMetaObject>
#include <QPointer>
#include <QStandardPaths>
#include <QThread>
#include <QUuid>

#include <memory>

namespace {

QVariantList conflictsToVariant(const QVector<heap::sync::MergeConflict>& conflicts) {
  QVariantList out;
  out.reserve(conflicts.size());
  for(const auto& c : conflicts) {
    QVariantMap cm;
    cm[QStringLiteral("path")] = c.path;
    cm[QStringLiteral("local")] = c.localValue.toVariant();
    cm[QStringLiteral("remote")] = c.remoteValue.toVariant();
    cm[QStringLiteral("base")] = c.baseValue.toVariant();
    out.append(cm);
  }
  return out;
}

}  // namespace

void AppController::ensureTaskUuids(QVector<Profile>& profiles) {
  bool modified = false;
  for(Profile& p : profiles) {
    for(Task& t : p.tasks) {
      if(t.uuid.isEmpty()) {
        t.uuid = QUuid::createUuid().toString(QUuid::WithoutBraces);
        modified = true;
      }
    }
  }
  if(modified) {
    m_profiles = profiles;
  }
}

QVariantMap AppController::gitSyncStatus() const {
  const QVariantMap syncCfg = settingsMap().value(QStringLiteral("gitSync")).toMap();
  QVariantMap out;
  out[QStringLiteral("remote")] = syncCfg.value(QStringLiteral("remote")).toString();
  out[QStringLiteral("autoSync")] = syncCfg.value(QStringLiteral("autoSync")).toBool();
  out[QStringLiteral("authorName")] = syncCfg.value(QStringLiteral("authorName")).toString();
  out[QStringLiteral("authorEmail")] = syncCfg.value(QStringLiteral("authorEmail")).toString();
  out[QStringLiteral("lastSyncedAt")] =
      m_gitSyncLastAt.isValid() ? m_gitSyncLastAt.toString(Qt::ISODate) : syncCfg.value(QStringLiteral("lastSyncedAt")).toString();
  out[QStringLiteral("lastError")] = m_gitSyncLastError;
  out[QStringLiteral("conflictCount")] = m_gitSyncConflicts.size();
  out[QStringLiteral("conflicts")] = m_gitSyncConflicts;
  out[QStringLiteral("syncing")] = m_gitSyncRunning;
  out[QStringLiteral("testing")] = m_gitSyncTestRunning;
  return out;
}

void AppController::setGitSyncRemote(const QString& remoteUrl) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject cfg = root.value(QStringLiteral("gitSync")).toObject();
  const QString clean = remoteUrl.trimmed();
  if(clean.isEmpty()) {
    cfg.remove(QStringLiteral("remote"));
  } else {
    cfg.insert(QStringLiteral("remote"), clean);
  }
  root.insert(QStringLiteral("gitSync"), cfg);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  emit gitSyncChanged();
}

void AppController::setGitSyncAuthor(const QString& name, const QString& email) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject cfg = root.value(QStringLiteral("gitSync")).toObject();
  const QString cleanName = name.trimmed();
  const QString cleanEmail = email.trimmed();
  if(cleanName.isEmpty()) {
    cfg.remove(QStringLiteral("authorName"));
  } else {
    cfg.insert(QStringLiteral("authorName"), cleanName);
  }
  if(cleanEmail.isEmpty()) {
    cfg.remove(QStringLiteral("authorEmail"));
  } else {
    cfg.insert(QStringLiteral("authorEmail"), cleanEmail);
  }
  root.insert(QStringLiteral("gitSync"), cfg);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  emit gitSyncChanged();
}

void AppController::setGitAutoSync(bool enabled) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject cfg = root.value(QStringLiteral("gitSync")).toObject();
  cfg.insert(QStringLiteral("autoSync"), enabled);
  root.insert(QStringLiteral("gitSync"), cfg);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  const QString remote = cfg.value(QStringLiteral("remote")).toString().trimmed();
  const bool inTests = s_headless || QStandardPaths::isTestModeEnabled() || !qEnvironmentVariableIsEmpty("HEAP_QML_TEST_FILE") ||
                       !qEnvironmentVariableIsEmpty("HEAP_TEST_MODE");
  if(m_gitAutoSyncTimer) {
    if(enabled && !remote.isEmpty() && !inTests) {
      if(!m_gitAutoSyncTimer->isActive()) {
        m_gitAutoSyncTimer->start();
      }
    } else {
      m_gitAutoSyncTimer->stop();
    }
  }
  emit gitSyncChanged();
}

QVariantMap AppController::testGitSyncRemote(const QString& remoteUrl) {
  QVariantMap out;
  QString target = remoteUrl.trimmed();
  if(target.isEmpty()) {
    target = settingsMap().value(QStringLiteral("gitSync")).toMap().value(QStringLiteral("remote")).toString().trimmed();
  }
  if(target.isEmpty()) {
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = QStringLiteral("Sync repository address is empty");
    emit gitSyncTestFinished(false, out[QStringLiteral("error")].toString());
    return out;
  }
  if(m_gitSyncTestRunning) {
    out[QStringLiteral("ok")] = true;
    out[QStringLiteral("started")] = true;
    return out;
  }

  m_gitSyncTestRunning = true;
  emit gitSyncChanged();

  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));
  auto result = std::make_shared<heap::sync::GitRemoteTestResult>();
  QPointer<AppController> self(this);

  if(m_gitTestThread != nullptr) {
    m_gitTestThread->wait();
    delete m_gitTestThread;
    m_gitTestThread = nullptr;
  }
  m_gitTestThread = QThread::create([gitExe, target, result]() {
    *result = heap::sync::testGitRemote(gitExe, target);
  });
  connect(m_gitTestThread, &QThread::finished, this, [self, result]() {
    if(!self) {
      return;
    }
    if(self->m_gitTestThread != nullptr) {
      self->m_gitTestThread->deleteLater();
      self->m_gitTestThread = nullptr;
    }
    self->m_gitSyncTestRunning = false;
    emit self->gitSyncChanged();
    emit self->gitSyncTestFinished(result->ok, result->error);
  });
  m_gitTestThread->start();

  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("started")] = true;
  return out;
}

QVariantMap AppController::applyGitSyncResult(bool ok,
                                              bool changed,
                                              bool pushed,
                                              const QString& error,
                                              const QDateTime& syncedAt,
                                              const QVector<Profile>& mergedProfiles,
                                              const QVector<CalEvent>& mergedEvents,
                                              const QHash<QString, int>& mergedSeq,
                                              const QVariantList& conflicts) {
  QVariantMap out;
  m_gitSyncRunning = false;
  m_gitSyncConflicts = conflicts;
  if(!ok) {
    m_gitSyncLastError = error;
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = error;
    emit gitSyncChanged();
    emit gitSyncFinished(false, false, 0, error);
    return out;
  }

  for(auto it = mergedSeq.constBegin(); it != mergedSeq.constEnd(); ++it) {
    m_taskSeq.insert(it.key(), qMax(it.value(), m_taskSeq.value(it.key(), 1)));
  }

  if(changed) {
    m_profiles = mergedProfiles;
    m_events.reset(mergedEvents);
    int idx = profileIndexOf(m_activeProfileId);
    if(idx < 0 && !m_profiles.isEmpty()) {
      m_activeProfileId = m_profiles.first().id;
      idx = 0;
    }
    if(idx >= 0) {
      applyProfileToModels(m_profiles.at(idx));
    }
    saveStateNow();
    emit profilesChanged();
  }

  if(pushed) {
    m_gitSyncLastAt = syncedAt;
    QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
    QJsonObject cfg = root.value(QStringLiteral("gitSync")).toObject();
    cfg.insert(QStringLiteral("lastSyncedAt"), m_gitSyncLastAt.toString(Qt::ISODate));
    root.insert(QStringLiteral("gitSync"), cfg);
    setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  }

  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("changed")] = changed;
  out[QStringLiteral("pushed")] = pushed;
  out[QStringLiteral("conflicts")] = static_cast<int>(conflicts.size());
  emit gitSyncChanged();
  emit gitSyncFinished(true, changed, static_cast<int>(conflicts.size()), QString());
  return out;
}

QVariantMap AppController::runPersonalGitSync() {
  QVariantMap out;
  const QVariantMap syncCfg = settingsMap().value(QStringLiteral("gitSync")).toMap();
  const QString remote = syncCfg.value(QStringLiteral("remote")).toString().trimmed();
  if(remote.isEmpty()) {
    m_gitSyncLastError = QStringLiteral("Sync repository address is empty");
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = m_gitSyncLastError;
    emit gitSyncChanged();
    return out;
  }
  if(m_gitSyncRunning) {
    out[QStringLiteral("ok")] = true;
    out[QStringLiteral("started")] = true;
    out[QStringLiteral("syncing")] = true;
    return out;
  }

  m_gitSyncRunning = true;
  m_gitSyncLastError.clear();
  emit gitSyncChanged();

  // Persist current in-memory active profile into m_profiles before export.
  snapshotActiveProfile();
  ensureTaskUuids(m_profiles);
  // Safety snapshot in Time Machine before any merge.
  takeSnapshotNow(QStringLiteral("before-git-sync"));

  heap::sync::SyncStateBundle local;
  local.profiles = m_profiles;
  local.events = m_events.items();
  local.taskSeq = m_taskSeq;

  const QDir baseData(dataDir());
  const QString workDir = baseData.filePath(QStringLiteral("sync/work"));
  const QString baseDir = baseData.filePath(QStringLiteral("sync/base"));
  const QString attachmentsDir = baseData.filePath(QStringLiteral("attachments"));
  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));
  const QString authorName = syncCfg.value(QStringLiteral("authorName")).toString();
  const QString authorEmail = syncCfg.value(QStringLiteral("authorEmail")).toString();
  const QDateTime now = QDateTime::currentDateTimeUtc();

  auto result = std::make_shared<heap::sync::GitSyncResult>();
  QPointer<AppController> self(this);

  if(m_gitSyncThread != nullptr) {
    m_gitSyncThread->wait();
    delete m_gitSyncThread;
    m_gitSyncThread = nullptr;
  }
  m_gitSyncThread = QThread::create([gitExe, remote, workDir, baseDir, local, now, attachmentsDir, authorName, authorEmail, result]() {
    *result =
        heap::sync::runGitSync(gitExe, remote, workDir, baseDir, local, now, attachmentsDir, /*forcePush=*/false, authorName, authorEmail);
  });
  connect(m_gitSyncThread, &QThread::finished, this, [self, result]() {
    if(!self) {
      return;
    }
    if(self->m_gitSyncThread != nullptr) {
      self->m_gitSyncThread->deleteLater();
      self->m_gitSyncThread = nullptr;
    }
    self->applyGitSyncResult(result->ok,
                             result->changed,
                             result->pushed,
                             result->error,
                             result->syncedAt,
                             result->merged.profiles,
                             result->merged.events,
                             result->merged.taskSeq,
                             conflictsToVariant(result->conflicts));
  });
  m_gitSyncThread->start();

  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("started")] = true;
  out[QStringLiteral("syncing")] = true;
  return out;
}

bool AppController::runPersonalGitSyncBlocking(QVariantMap* outResult) {
  const QVariantMap syncCfg = settingsMap().value(QStringLiteral("gitSync")).toMap();
  const QString remote = syncCfg.value(QStringLiteral("remote")).toString().trimmed();
  if(remote.isEmpty()) {
    m_gitSyncLastError = QStringLiteral("Sync repository address is empty");
    if(outResult) {
      (*outResult)[QStringLiteral("ok")] = false;
      (*outResult)[QStringLiteral("error")] = m_gitSyncLastError;
    }
    emit gitSyncChanged();
    return false;
  }

  m_gitSyncRunning = true;
  m_gitSyncLastError.clear();
  emit gitSyncChanged();

  snapshotActiveProfile();
  ensureTaskUuids(m_profiles);
  takeSnapshotNow(QStringLiteral("before-git-sync"));

  heap::sync::SyncStateBundle local;
  local.profiles = m_profiles;
  local.events = m_events.items();
  local.taskSeq = m_taskSeq;

  const QDir baseData(dataDir());
  const QString workDir = baseData.filePath(QStringLiteral("sync/work"));
  const QString baseDir = baseData.filePath(QStringLiteral("sync/base"));
  const QString attachmentsDir = baseData.filePath(QStringLiteral("attachments"));
  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));
  const QString authorName = syncCfg.value(QStringLiteral("authorName")).toString();
  const QString authorEmail = syncCfg.value(QStringLiteral("authorEmail")).toString();

  const heap::sync::GitSyncResult res = heap::sync::runGitSync(gitExe,
                                                               remote,
                                                               workDir,
                                                               baseDir,
                                                               local,
                                                               QDateTime::currentDateTimeUtc(),
                                                               attachmentsDir,
                                                               /*forcePush=*/false,
                                                               authorName,
                                                               authorEmail);
  const QVariantMap out = applyGitSyncResult(res.ok,
                                             res.changed,
                                             res.pushed,
                                             res.error,
                                             res.syncedAt,
                                             res.merged.profiles,
                                             res.merged.events,
                                             res.merged.taskSeq,
                                             conflictsToVariant(res.conflicts));
  if(outResult) {
    *outResult = out;
  }
  return res.ok;
}

QVariantMap AppController::resolveGitSyncConflicts(const QVariantMap& choices) {
  QVariantMap out;
  const QVariantMap syncCfg = settingsMap().value(QStringLiteral("gitSync")).toMap();
  const QString remote = syncCfg.value(QStringLiteral("remote")).toString().trimmed();
  if(remote.isEmpty()) {
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = QStringLiteral("Sync repository address is empty");
    return out;
  }
  if(m_gitSyncRunning) {
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = QStringLiteral("Sync already in progress");
    return out;
  }

  snapshotActiveProfile();
  ensureTaskUuids(m_profiles);

  const QDir baseData(dataDir());
  const QString workDir = baseData.filePath(QStringLiteral("sync/work"));
  const QString baseDir = baseData.filePath(QStringLiteral("sync/base"));
  const QString attachmentsDir = baseData.filePath(QStringLiteral("attachments"));
  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));
  const QString authorName = syncCfg.value(QStringLiteral("authorName")).toString();
  const QString authorEmail = syncCfg.value(QStringLiteral("authorEmail")).toString();

  QHash<QString, QString> choiceMap;
  for(auto it = choices.constBegin(); it != choices.constEnd(); ++it) {
    choiceMap.insert(it.key(), it.value().toString());
  }

  heap::sync::SyncStateBundle local;
  local.profiles = m_profiles;
  local.events = m_events.items();
  local.taskSeq = m_taskSeq;

  const heap::sync::SyncStateBundle baseBundle = heap::sync::readBundleFromDir(baseDir);
  const heap::sync::SyncStateBundle remoteBundle = heap::sync::readBundleFromDir(workDir);
  const heap::sync::SyncStateBundle resolved = heap::sync::applyConflictChoices(baseBundle, local, remoteBundle, choiceMap);

  m_gitSyncRunning = true;
  m_gitSyncLastError.clear();
  emit gitSyncChanged();

  auto result = std::make_shared<heap::sync::GitSyncResult>();
  QPointer<AppController> self(this);
  const QDateTime now = QDateTime::currentDateTimeUtc();

  if(m_gitSyncThread != nullptr) {
    m_gitSyncThread->wait();
    delete m_gitSyncThread;
    m_gitSyncThread = nullptr;
  }
  m_gitSyncThread = QThread::create([gitExe, remote, workDir, baseDir, resolved, now, attachmentsDir, authorName, authorEmail, result]() {
    *result = heap::sync::runGitSync(
        gitExe, remote, workDir, baseDir, resolved, now, attachmentsDir, /*forcePush=*/true, authorName, authorEmail);
  });
  connect(m_gitSyncThread, &QThread::finished, this, [self, result]() {
    if(!self) {
      return;
    }
    if(self->m_gitSyncThread != nullptr) {
      self->m_gitSyncThread->deleteLater();
      self->m_gitSyncThread = nullptr;
    }
    self->applyGitSyncResult(result->ok,
                             /*changed=*/result->ok,
                             result->pushed,
                             result->error,
                             result->syncedAt,
                             result->merged.profiles,
                             result->merged.events,
                             result->merged.taskSeq,
                             conflictsToVariant(result->conflicts));
  });
  m_gitSyncThread->start();

  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("started")] = true;
  return out;
}
