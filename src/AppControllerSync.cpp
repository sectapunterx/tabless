// Personal Git sync. Only immutable snapshots cross the worker boundary.
// The common ancestor advances after the merged profile is safely on disk.
#include "AppController.h"
#include "StateSerializer.h"

#include "storage/AsyncSaver.h"
#include "storage/Snapshots.h"
#include "sync/GitSyncEngine.h"
#include "sync/GitSyncPolicy.h"

#include <QCryptographicHash>
#include <QDir>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QThread>
#include <QTimer>
#include <QUuid>

namespace {
QString preview(const QJsonValue& value, const QString& deleted) {
  if(value.isUndefined()) {
    return deleted;
  }
  if(value.isString()) {
    return value.toString();
  }
  if(value.isArray() || value.isObject()) {
    return QString::fromUtf8(
               (value.isArray() ? QJsonDocument(value.toArray()) : QJsonDocument(value.toObject())).toJson(QJsonDocument::Indented))
        .trimmed();
  }
  return value.isNull() ? QStringLiteral("null") : value.toVariant().toString();
}

void changeSyncSetting(AppController& app, const QString& key, const QJsonValue& value) {
  QJsonObject root = QJsonDocument::fromJson(app.appSettingsJson().toUtf8()).object();
  QJsonObject cfg = root.value("gitSync").toObject();
  cfg.insert(key, value);
  root.insert("gitSync", cfg);
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
}
}  // namespace

struct AppController::PersonalSyncJob {
  static bool defaultUnbound(const AppController& app) {
    if(app.m_profiles.size() != 1 || app.m_activeProfileId != "default" || !app.m_events.items().isEmpty() ||
       !app.m_settingsExtra.value("quickNotes").toObject().isEmpty() || !app.m_inboxItems.isEmpty() || !app.m_history.isEmpty() ||
       !app.m_threadIgnores.isEmpty() || !app.m_calendarReads.isEmpty() || !app.m_waitSnoozes.isEmpty() || !app.m_pingsRead.isEmpty() ||
       app.m_undo.canUndo() || app.m_undo.canRedo()) {
      return false;
    }
    // Saving an unrelated preference also writes placeholder provider
    // defaults. An offline account or a saved connection is not a placeholder.
    const auto sources = app.settingsMap().value("integrations").toMap();
    for(const auto& item : sources) {
      const auto cfg = item.toMap();
      for(auto it = cfg.constBegin(); it != cfg.constEnd(); ++it) {
        if(it.key() == "branchTemplate" && it.value().toString() == "{type}/{id}-{slug}") {
          continue;
        }
        if((it.value().typeId() == QMetaType::Bool && !it.value().toBool()) || it.value().isNull()) {
          continue;
        }
        if(!it.value().toString().isEmpty() || !it.value().toMap().isEmpty() || !it.value().toList().isEmpty()) {
          return false;
        }
      }
    }
    return true;
  }

  heap::sync::GitSyncOptions options;
  heap::sync::SyncStateBundle local;
  heap::sync::GitSyncResult result;
  QString remote;
  QString scope;
  QVariantMap renameProposal;
  QString baseDir;
  bool testing = false;
  bool interactive = true;
  bool savingBase = false;
  quint64 awaitingSave = 0;
};

QVariantMap AppController::gitSyncStatus() const {
  QVariantMap out = settingsMap().value("gitSync").toMap();
  out["remote"] = out.value("remote").toString();
  out["files"] = out.value("files").toBool();
  // Consent for the old active-editor projection must never authorize the
  // complete notebook, docs, calendar and additional profiles in format 2.
  QStringList names;
  for(const Profile& profile : m_profiles) {
    names.append(profile.name);
  }
  const auto revision = m_settingsExtra.value("gitSyncRevision").toString();
  const QJsonArray fields{
      3, out.value("remote").toString(), out.value("files").toBool(), heap::sync::profileInstances(m_profiles), revision};
  const QString scope = QString::fromLatin1(
      QCryptographicHash::hash(QJsonDocument(fields).toJson(QJsonDocument::Compact), QCryptographicHash::Sha256).toHex());
  const bool needsReview =
      !out.value("remote").toString().isEmpty() && (revision.isEmpty() || scope != out.value("approvedScope").toString());
  const bool automatic = out.value("autoSync").toBool();
  out["scope"] = scope;
  out["profileNames"] = names;
  out["needsReview"] = needsReview;
  out["autoPaused"] = automatic && needsReview;
  out["autoSync"] = automatic && !needsReview;
  if(m_gitSyncLastAt.isValid()) {
    out["lastSyncedAt"] = m_gitSyncLastAt.toString(Qt::ISODate);
  }
  out["lastError"] = m_gitSyncLastError;
  out["conflictCount"] = m_gitSyncConflicts.size();
  out["conflicts"] = m_gitSyncConflicts;
  out["taskCollision"] =
      !m_gitSyncRunning && m_personalSync && m_personalSync->scope == scope ? m_personalSync->renameProposal : QVariantMap{};
  out["syncing"] = m_gitSyncRunning;
  out["canCancel"] = m_gitSyncRunning && (m_syncTest || (m_personalSync && !m_personalSync->awaitingSave && !m_personalSync->savingBase));
  out["filesSkipped"] = m_gitFilesSkipped;
  return out;
}

void AppController::setGitSyncRemote(const QString& remoteUrl) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  const QString clean = remoteUrl.trimmed();
  if(m_gitSyncRunning || root["gitSync"].toObject().value("remote").toString() == clean) {
    return;
  }
  if(!clean.isEmpty() && !heap::sync::allowedRemote(clean)) {
    // A rejected replacement must not leave the old destination primed
    // for a background upload or a follow-up click on Sync.
    heap::sync::renewScope(m_settingsExtra);
    scheduleSave();
    emit toast(tr_("settings.sync.credentials"), QStringLiteral("warning"));
    emit gitSyncChanged();
    return;
  }
  // Permission to upload files or run in the background is per destination.
  if(m_gitAutoSyncTimer) {
    m_gitAutoSyncTimer->stop();
  }
  m_personalSync.reset();
  m_gitSyncLastAt = {};
  m_gitSyncLastError.clear();
  m_gitFilesSkipped = 0;
  m_gitSyncConflicts.clear();
  heap::sync::renewScope(m_settingsExtra);
  root.insert("gitSync", QJsonObject{{"remote", clean}});
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  emit gitSyncChanged();
}

void AppController::setGitSyncFiles(bool enabled) {
  const auto status = gitSyncStatus();
  if(m_gitSyncRunning || (enabled && status.value("remote").toString().isEmpty()) || status.value("files").toBool() == enabled) {
    return;
  }
  heap::sync::renewScope(m_settingsExtra);
  changeSyncSetting(*this, "files", enabled);
  m_gitFilesSkipped = 0;
  emit gitSyncChanged();
}

void AppController::approveGitSync(const QString& scope, bool automatic) {
  const auto status = gitSyncStatus();
  if(m_gitSyncRunning || !status.value("needsReview").toBool() || scope != status.value("scope").toString()) {
    emit toast(tr_("settings.sync.scopeChanged"), QStringLiteral("warning"));
    return;
  }
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject cfg = root.value("gitSync").toObject();
  // Consume the reviewed revision. A dialog that was left open before a
  // restore or a round trip through another destination cannot be replayed.
  heap::sync::renewScope(m_settingsExtra);
  cfg.insert("approvedScope", gitSyncStatus().value("scope").toString());
  // A one-off approval must not reactivate an old automatic schedule.
  cfg.insert("autoSync", automatic);
  root.insert("gitSync", cfg);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  if(automatic) {
    setGitAutoSync(true);
  } else {
    emit gitSyncChanged();
    runPersonalGitSync();
  }
}

void AppController::setGitAutoSync(bool enabled) {
  const auto status = gitSyncStatus();
  if(m_gitSyncRunning || (enabled && status.value("remote").toString().isEmpty())) {
    return;
  }
  if(enabled && status.value("needsReview").toBool()) {
    emit gitSyncReviewRequested(status, true);
    return;
  }
  if(!enabled) {
    heap::sync::renewScope(m_settingsExtra);
  }
  changeSyncSetting(*this, "autoSync", enabled);
  const bool inTests = s_headless || QStandardPaths::isTestModeEnabled() || !qEnvironmentVariableIsEmpty("HEAP_QML_TEST_FILE") ||
                       !qEnvironmentVariableIsEmpty("HEAP_TEST_MODE");
  if(m_gitAutoSyncTimer) {
    if(enabled && !inTests) {
      m_gitAutoSyncTimer->start();
    } else {
      m_gitAutoSyncTimer->stop();
    }
  }
  emit gitSyncChanged();
}

QVariantMap AppController::testGitSyncRemote(const QString& remoteUrl) {
  if(m_gitSyncRunning) {
    return {{"ok", false}, {"error", tr_("settings.sync.syncing")}};
  }
  auto job = std::make_shared<PersonalSyncJob>();
  job->testing = true;
  job->remote = remoteUrl.trimmed().isEmpty() ? gitSyncStatus().value("remote").toString() : remoteUrl.trimmed();
  if(!heap::sync::allowedRemote(job->remote)) {
    const auto error = tr_(job->remote.isEmpty() ? "settings.sync.empty" : "settings.sync.credentials");
    emit toast(error, QStringLiteral("warning"));
    return {{"ok", false}, {"error", error}};
  }
  job->options.cancelled = std::make_shared<std::atomic_bool>(false);
  m_gitSyncRunning = true;
  m_gitSyncLastError.clear();
  m_syncTest = job;
  emit gitSyncChanged();
  auto* worker = QThread::create([job] {
    const auto test = heap::sync::testGitRemote(QStandardPaths::findExecutable("git"), job->remote, job->options.cancelled);
    job->result.ok = test.ok;
    job->result.error = test.error;
  });
  connect(worker, &QThread::finished, this, [this, job] {
    finishPersonalSync(job);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  worker->start(QThread::LowPriority);
  return {{"queued", true}};
}

void AppController::cancelPersonalGitSync() {
  const auto job = m_syncTest ? m_syncTest : m_personalSync;
  if(m_gitSyncRunning && job && !job->awaitingSave && !job->savingBase && job->options.cancelled) {
    job->options.cancelled->store(true);
  }
}

void AppController::resolveGitSyncConflict(int index, bool useRemote) {
  if(m_gitSyncRunning || !m_personalSync || index < 0 || index >= m_gitSyncConflicts.size()) {
    return;
  }
  auto row = m_gitSyncConflicts[index].toMap();
  row["choice"] = useRemote ? "remote" : "local";
  m_gitSyncConflicts[index] = row;
  emit gitSyncChanged();
}

bool AppController::renameGitSyncTask(const QString& proposal) {
  const auto job = m_personalSync;
  if(m_gitSyncRunning || !job || proposal.isEmpty() || proposal != job->renameProposal.value("key").toString() || m_saveBlocked ||
     m_loading || m_storageState == QLatin1String("writeFailed")) {
    return false;
  }
  const auto& collision = job->result.collision;
  if(!collision) {
    return false;
  }
  const auto& c = *collision;
  if(m_activeProfileId != c.profileId) {
    return false;
  }
  emit flushEditorsRequested();
  flushNotesForUndo();
  if(m_gitSyncRunning || job != m_personalSync || job->scope != gitSyncStatus().value("scope").toString() ||
     m_activeProfileId != c.profileId || m_saveBlocked || m_loading || m_storageState == QLatin1String("writeFailed")) {
    emit toast(tr_("settings.sync.changed"), QStringLiteral("warning"));
    return false;
  }
  // The target may have been used since the worker scanned both devices.
  // Never run an upsert over it, or rename a new row under the old number.
  const int index = m_tasks.indexOfId(c.local.id);
  bool stale = index < 0 || m_tasks.items().at(index) != c.local;
  for(const auto& profile : std::as_const(m_profiles)) {
    const auto& tasks = profile.id == m_activeProfileId ? m_tasks.items() : profile.tasks;
    for(const auto& t : tasks) {
      if(t.id.compare(c.proposedId, Qt::CaseInsensitive) == 0 || t.formerIds.contains(c.proposedId, Qt::CaseInsensitive) ||
         (profile.id != c.profileId && t.id.compare(c.local.id, Qt::CaseInsensitive) == 0)) {
        stale = true;
      }
    }
  }
  m_personalSync.reset();
  m_gitSyncConflicts.clear();
  m_gitSyncLastError.clear();
  if(stale) {
    emit gitSyncChanged();
    emit toast(tr_("settings.sync.changed"), QStringLiteral("warning"));
    return false;
  }
  {
    const UndoScope scope(this, tr_("task.editUndone").arg(c.proposedId));
    Task renamed = c.local;
    renamed.id = c.proposedId;
    // Inside one profile the old number belongs to the incoming card. An
    // alias there would still make every reference to that number ambiguous.
    rekeyTask(renamed, c.local.id, c.profileId != c.remoteProfileId);
    m_tasks.upsert(renamed);
    scheduleSave();
  }
  emit gitSyncChanged();
  emit toast(tr_("settings.sync.renamedLocal").arg(c.local.id, c.proposedId));
  return true;
}

QVariantMap AppController::runPersonalGitSync(bool interactive) {
  return startPersonalGitSync(interactive, false);
}

QVariantMap AppController::startPersonalGitSync(bool interactive, bool explicitAllProfiles) {
  const auto fail = [&](const QString& error) -> QVariantMap {
    if(interactive) {
      emit toast(error, QStringLiteral("warning"));
    }
    return {{"ok", false}, {"error", error}};
  };
  if(m_gitSyncRunning) {
    return fail(tr_("settings.sync.syncing"));
  }
  const auto cfg = gitSyncStatus();
  const QString remote = cfg.value("remote").toString().trimmed();
  if(remote.isEmpty()) {
    return fail(tr_("settings.sync.empty"));
  }
  if(!heap::sync::allowedRemote(remote)) {
    return fail(tr_("settings.sync.credentials"));
  }
  if(cfg.value("needsReview").toBool() && !explicitAllProfiles) {
    if(interactive) {
      emit gitSyncReviewRequested(cfg, false);
      return {{"ok", false}, {"needsReview", true}};
    }
    auto refused = fail(tr_("settings.sync.cliReview"));
    refused["attachmentReviewRequired"] = cfg.value("files").toBool();
    return refused;
  }
  if(m_saveBlocked || m_loading || m_storageState == QLatin1String("writeFailed")) {
    return fail(tr_("settings.sync.saveFailed"));
  }
  auto job = std::make_shared<PersonalSyncJob>();
  job->remote = remote;
  job->scope = cfg.value("scope").toString();
  job->interactive = interactive;
  job->options.cancelled = std::make_shared<std::atomic_bool>(false);
  job->options.deferBase = true;
  // --all-profiles is one invocation's permission for records. A pending
  // review (including a recovered address) cannot also grant file access.
  const bool attachmentReview = cfg.value("files").toBool() && cfg.value("needsReview").toBool();
  if(cfg.value("files").toBool() && !attachmentReview) {
    job->options.attachmentsDir = attachmentsDir();
  }
  if(m_personalSync && m_personalSync->remote == remote && m_personalSync->scope == job->scope) {
    if(!interactive && (!m_gitSyncConflicts.isEmpty() || !m_personalSync->renameProposal.isEmpty())) {
      return fail(tr_("settings.sync.choose"));
    }
    job->options.choices = m_personalSync->options.choices;
    for(int i = 0; i < m_gitSyncConflicts.size(); ++i) {
      const QString choice = m_gitSyncConflicts.at(i).toMap().value("choice").toString();
      if(choice.isEmpty()) {
        return fail(tr_("settings.sync.choose"));
      }
      job->options.choices.append({m_personalSync->result.conflicts.at(i), choice == "remote"});
    }
  }
  const QString key = QString::fromLatin1(QCryptographicHash::hash(remote.toUtf8(), QCryptographicHash::Sha256).toHex());
  const QDir folder(QDir(dataDir()).filePath("sync/" + key));
  job->baseDir = folder.filePath("base");
  m_gitSyncRunning = true;
  emit flushEditorsRequested();
  snapshotActiveProfile();
  // Editor callbacks can synchronously create a profile. No data has
  // crossed the worker boundary yet, so re-check the reviewed scope here.
  if(gitSyncStatus().value("scope") != cfg.value("scope")) {
    m_gitSyncRunning = false;
    emit gitSyncChanged();
    return fail(tr_("settings.sync.scopeChanged"));
  }
  m_gitSyncLastError.clear();
  m_gitFilesSkipped = 0;
  job->local.profiles = m_profiles;
  job->local.events = m_events.items();
  job->local.defaultUnbound = PersonalSyncJob::defaultUnbound(*this);
  m_gitSyncConflicts.clear();
  m_personalSync = job;
  emit gitSyncChanged();

  auto* worker = QThread::create([job, folder, head = buildStateHead(), history = m_history, historyDir = historyDirPath()] {
    job->result = heap::sync::runGitSync(QStandardPaths::findExecutable("git"),
                                         job->remote,
                                         folder.filePath("work"),
                                         job->baseDir,
                                         job->local,
                                         QDateTime::currentDateTimeUtc(),
                                         job->options);
    if(job->result.ok && job->result.changed && !job->options.cancelled->load()) {
      // Serialize exactly the local snapshot that the merge compared against.
      QJsonObject root = head;
      QJsonArray profiles;
      for(const Profile& profile : job->local.profiles) {
        profiles.append(heap::state::profileToJson(profile));
      }
      root["profiles"] = profiles;
      root["events"] = heap::state::eventsToJson(job->local.events);
      if(!history.isEmpty()) {
        root["taskHistory"] = history.toJson();
      }
      const auto bytes = QJsonDocument(root).toJson(QJsonDocument::Compact);
      const auto path = heap::history::write(
          historyDir, bytes, heap::history::summarize(root), QDateTime::currentDateTime(), QStringLiteral("before-git-sync"));
      if(path.isEmpty()) {
        job->result.ok = false;
      }
    }
  });
  connect(worker, &QThread::finished, this, [this, job] {
    finishPersonalSync(job);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  worker->start(QThread::LowPriority);
  return {{"queued", true}, {"attachmentReviewRequired", attachmentReview}};
}

void AppController::personalSyncSaved(const heap::storage::SaveOutcome& outcome) {
  const auto job = m_personalSync;
  if(!job || !job->awaitingSave || outcome.generation < job->awaitingSave || job->savingBase) {
    return;
  }
  if(!outcome.ok) {
    job->result.ok = false;
    job->result.error = tr_("settings.sync.saveFailed");
  }
  finishPersonalSync(job);
}

void AppController::finishPersonalSync(const std::shared_ptr<PersonalSyncJob>& job) {
  if(!m_gitSyncRunning || !job || (job != m_syncTest && job != m_personalSync)) {
    return;
  }
  auto& r = job->result;
  if(job->options.cancelled->load()) {
    r.ok = false;
    r.error = tr_("settings.sync.stopped");
    r.conflicts.clear();
    r.collision.reset();
  }
  if(job->testing) {
    m_syncTest.reset();
  } else if(!job->savingBase && r.ok) {
    if(gitSyncStatus().value("remote").toString() != job->remote || m_loading || m_saveBlocked ||
       m_storageState == QLatin1String("writeFailed")) {
      r.ok = false;
      r.error = tr_("settings.sync.saveFailed");
    } else if(r.changed && !job->awaitingSave) {
      // Editing remains responsive throughout a pull. A stale snapshot must
      // never replace edits made in the meantime, even in a different profile.
      emit flushEditorsRequested();
      snapshotActiveProfile();
      if(m_profiles != job->local.profiles || m_events.items() != job->local.events || r.merged.profiles.isEmpty() ||
         (job->local.defaultUnbound && !PersonalSyncJob::defaultUnbound(*this))) {
        r.ok = false;
        r.error = tr_("settings.sync.changed");
      } else {
        clearWorkspaceUndo();
        m_profiles = r.merged.profiles;
        m_events.reset(r.merged.events);
        int idx = profileIndexOf(m_activeProfileId);
        const bool switched = idx < 0;
        if(switched) {
          m_activeProfileId = m_profiles.first().id;
          idx = 0;
        }
        applyProfileToModels(m_profiles.at(idx));
        if(switched) {
          emit activeProfileChanged();
        }
        emit profilesChanged();
        job->awaitingSave = m_saveGeneration + 1;
        saveStateNow();
        emit gitSyncChanged();
        return;
      }
    }
    if(r.ok) {
      job->savingBase = true;
      auto* worker = QThread::create([job] {
        job->result.ok = heap::sync::saveSyncBase(job->baseDir, job->result.merged, &job->result.error);
      });
      connect(worker, &QThread::finished, this, [this, job] {
        finishPersonalSync(job);
      });
      connect(worker, &QThread::finished, worker, &QObject::deleteLater);
      worker->start(QThread::LowPriority);
      emit gitSyncChanged();
      return;
    }
  }

  m_gitSyncRunning = false;
  QString feedback;
  if(r.collision) {
    const auto& c = *r.collision;
    job->renameProposal = {{"key", QUuid::createUuid().toString(QUuid::WithoutBraces)},
                           {"profileId", c.profileId},
                           {"profileName", c.profileName},
                           {"localId", c.local.id},
                           {"localTitle", c.local.title},
                           {"remoteProfileId", c.remoteProfileId},
                           {"remoteProfileName", c.remoteProfileName},
                           {"remoteId", c.remoteId},
                           {"remoteTitle", c.remoteTitle},
                           {"proposedId", c.proposedId}};
    if(r.conflicts.isEmpty()) {
      r.error = tr_("settings.sync.taskCollision")
                    .arg(c.local.id, c.profileName, c.profileId, c.remoteId, c.remoteProfileName, c.remoteProfileId);
    }
    job->local = {};
    r.merged = {};
  }
  if(!r.conflicts.isEmpty()) {
    for(const auto& c : std::as_const(r.conflicts)) {
      QVariantMap row;
      row["path"] = c.path;
      if(c.path.startsWith(QLatin1String("/profileIdentity/"))) {
        const auto local = c.localValue.toObject();
        const bool blank = local.value("empty").toBool();
        const auto describe = [this](const QJsonObject& p, const QString& side) {
          const auto at = QDateTime::fromString(p.value("createdAt").toString(), Qt::ISODate);
          return tr_("settings.sync.profileVersion")
              .arg(side,
                   p.value("name").toString(),
                   dateTimeLabel(at.toLocalTime(), QStringLiteral("dayMonthYear")),
                   QString::number(p.value("tasks").toInt()),
                   QString::number(p.value("notes").toInt()),
                   QString::number(p.value("events").toInt()));
        };
        row["path"] = tr_("settings.sync.profileSeparate").arg(local.value("separateName").toString(), c.baseValue.toString());
        row["caption"] = tr_(blank ? "settings.sync.blankProfile" : "settings.sync.profileIdentity").arg(local.value("id").toString());
        row["local"] = describe(local, tr_("settings.sync.local"));
        row["remote"] = describe(c.remoteValue.toObject(), tr_("settings.sync.remoteVersion"));
        row["localLabel"] = tr_("settings.sync.separate");
        row["remoteLabel"] = tr_(blank ? "settings.sync.takeProfile" : "settings.sync.combine");
        m_gitSyncConflicts.append(row);
        continue;
      }
      const auto parts = c.path.split(QLatin1Char('/'));
      if(parts.size() >= 7 && parts.at(1) == QLatin1String("profiles") && parts.at(3) == QLatin1String("tasks") &&
         parts.at(5) == QLatin1String("local")) {
        const auto unescape = [](QString component) {
          return component.replace(QStringLiteral("~1"), QStringLiteral("/")).replace(QStringLiteral("~0"), QStringLiteral("~"));
        };
        const auto& field = parts.at(6);
        const bool worklog = field == QLatin1String("worklogs");
        const bool link = field == QLatin1String("reviewLinks");
        if(field == QLatin1String("sessions")) {
          row["caption"] = tr_("settings.sync.sessionConflict").arg(trackerProfileName(unescape(parts.at(2))), unescape(parts.at(4)));
        } else if(worklog || link || field == QLatin1String("commentDraft") || field == QLatin1String("issueDrafts") ||
                  field == QLatin1String("reviewDrafts") || field == QLatin1String("trackerDrafts")) {
          const auto* other = link ? "settings.sync.reviewConflict" : "settings.sync.draftConflict";
          const auto* key = worklog ? "settings.sync.worklogConflict" : other;
          row["caption"] = tr_(key).arg(trackerProfileName(unescape(parts.at(2))), unescape(parts.at(4)));
        }
      }
      row["local"] = preview(c.localValue, tr_("settings.sync.deleted"));
      row["remote"] = preview(c.remoteValue, tr_("settings.sync.deleted"));
      m_gitSyncConflicts.append(row);
    }
    feedback = tr_("settings.sync.conflicts").arg(r.conflicts.size());
    job->local = {};
    r.merged = {};
  } else {
    if(!job->testing && !r.collision) {
      m_personalSync.reset();
    }
    if(!r.ok) {
      m_gitSyncLastError = r.error.isEmpty() ? tr_("settings.sync.saveFailed") : r.error;
      feedback = tr_("settings.sync.failed").arg(m_gitSyncLastError);
    } else if(job->testing) {
      feedback = tr_("settings.sync.testOk");
    } else {
      m_gitSyncLastAt = r.syncedAt;
      m_gitFilesSkipped = r.filesSkipped;
      changeSyncSetting(*this, "lastSyncedAt", m_gitSyncLastAt.toString(Qt::ISODate));
      feedback = m_gitFilesSkipped ? tr_("settings.sync.incomplete").arg(m_gitFilesSkipped) : tr_("settings.sync.ok");
    }
  }
  if(job->interactive || !r.conflicts.isEmpty() || r.collision) {
    emit toast(feedback, r.ok && !r.filesSkipped ? QString() : QStringLiteral("warning"));
  }
  emit gitSyncChanged();
}
