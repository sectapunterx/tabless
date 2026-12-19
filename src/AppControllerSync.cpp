// Personal Git sync between machines (PLAN 8).
// Uses SyncSerializer + JsonMerger + GitSyncEngine with a Time Machine
// snapshot before every merge. Never syncs tokens, repo paths or window state.

#include "AppController.h"

#include "sync/GitSyncEngine.h"

#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>

QVariantMap AppController::gitSyncStatus() const {
  const QVariantMap syncCfg = settingsMap().value(QStringLiteral("gitSync")).toMap();
  QVariantMap out;
  out[QStringLiteral("remote")] = syncCfg.value(QStringLiteral("remote")).toString();
  out[QStringLiteral("autoSync")] = syncCfg.value(QStringLiteral("autoSync")).toBool();
  out[QStringLiteral("lastSyncedAt")] =
      m_gitSyncLastAt.isValid() ? m_gitSyncLastAt.toString(Qt::ISODate) : syncCfg.value(QStringLiteral("lastSyncedAt")).toString();
  out[QStringLiteral("lastError")] = m_gitSyncLastError;
  out[QStringLiteral("conflictCount")] = m_gitSyncConflicts.size();
  out[QStringLiteral("conflicts")] = m_gitSyncConflicts;
  out[QStringLiteral("syncing")] = m_gitSyncRunning;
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
  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));
  const heap::sync::GitRemoteTestResult res = heap::sync::testGitRemote(gitExe, target);
  out[QStringLiteral("ok")] = res.ok;
  if(!res.ok) {
    out[QStringLiteral("error")] = res.error;
  }
  return out;
}

QVariantMap AppController::runPersonalGitSync() {
  QVariantMap out;
  const QString remote = settingsMap().value(QStringLiteral("gitSync")).toMap().value(QStringLiteral("remote")).toString().trimmed();
  if(remote.isEmpty()) {
    m_gitSyncLastError = QStringLiteral("Sync repository address is empty");
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = m_gitSyncLastError;
    emit gitSyncChanged();
    return out;
  }

  m_gitSyncRunning = true;
  m_gitSyncLastError.clear();
  emit gitSyncChanged();

  // Persist current in-memory active profile into m_profiles before export.
  snapshotActiveProfile();
  // Safety snapshot in Time Machine before any merge.
  takeSnapshotNow(QStringLiteral("before-git-sync"));

  heap::sync::SyncStateBundle local;
  local.profiles = m_profiles;
  local.events = m_events.items();

  const QDir baseData(dataDir());
  const QString workDir = baseData.filePath(QStringLiteral("sync/work"));
  const QString baseDir = baseData.filePath(QStringLiteral("sync/base"));
  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));

  const heap::sync::GitSyncResult res = heap::sync::runGitSync(gitExe, remote, workDir, baseDir, local, QDateTime::currentDateTimeUtc());

  m_gitSyncRunning = false;
  m_gitSyncConflicts.clear();
  if(!res.ok) {
    m_gitSyncLastError = res.error;
    out[QStringLiteral("ok")] = false;
    out[QStringLiteral("error")] = res.error;
    emit gitSyncChanged();
    return out;
  }

  for(const auto& c : res.conflicts) {
    QVariantMap cm;
    cm[QStringLiteral("path")] = c.path;
    cm[QStringLiteral("local")] = c.localValue.toVariant();
    cm[QStringLiteral("remote")] = c.remoteValue.toVariant();
    m_gitSyncConflicts.append(cm);
  }

  if(res.changed) {
    m_profiles = res.merged.profiles;
    m_events.reset(res.merged.events);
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

  m_gitSyncLastAt = res.syncedAt;
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject cfg = root.value(QStringLiteral("gitSync")).toObject();
  cfg.insert(QStringLiteral("lastSyncedAt"), m_gitSyncLastAt.toString(Qt::ISODate));
  root.insert(QStringLiteral("gitSync"), cfg);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));

  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("changed")] = res.changed;
  out[QStringLiteral("conflicts")] = static_cast<int>(res.conflicts.size());
  emit gitSyncChanged();
  return out;
}
