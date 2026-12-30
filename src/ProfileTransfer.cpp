#include "AppController.h"
#include "ProfileTransfer.h"
#include "SampleData.h"

#include "profile/ProfileArchive.h"
#include "storage/AsyncSaver.h"
#include "storage/Attachments.h"

#include <QDir>
#include <QFileInfo>
#include <QSaveFile>
#include <QThread>

#include <algorithm>
#include <utility>

// The JSON helpers are also used by in-memory imports. Desktop file actions
// always go through ProfileTransfer, with the same parser and apply path.
ProfileTransfer* AppController::profileTransfer() {
  if(!m_profileTransfer) {
    m_profileTransfer = new ProfileTransfer(this);
  }
  return m_profileTransfer;
}

void AppController::reportProfileFiles(int overLimit, qint64 omittedBytes, int missing) {
  QStringList warnings;
  if(overLimit) {
    warnings.append(
        attText("export.omitted")
            .arg(overLimit)
            .arg(formatBytes(static_cast<double>(omittedBytes)), formatBytes(static_cast<double>(heap::attachments::kMaxExportBytes))));
  }
  if(missing) {
    warnings.append(tr_("profileExport.missing").arg(missing));
  }
  if(!warnings.isEmpty()) {
    emit toast(warnings.join(QStringLiteral(" ")), QStringLiteral("warning"));
  }
}

QString AppController::exportActiveProfileJson() {
  emit flushEditorsRequested();
  snapshotActiveProfile();
  const int index = profileIndexOf(m_activeProfileId);
  if(index < 0) {
    return {};
  }
  const auto exported = heap::profiles::pack(m_profiles.at(index), m_events.items(), attachmentsDir(), appVersion());
  reportProfileFiles(exported.overLimit, exported.omittedBytes, exported.missing);
  return QString::fromUtf8(exported.bytes);
}

QString AppController::importProfileFromJson(const QString& text, bool activate) {
  auto incoming = heap::profiles::parse(text.toUtf8());
  if(!incoming.errorKey.isEmpty()) {
    return tr_(incoming.errorKey);
  }
  if(!snapshotBeforeChange(QStringLiteral("import"))) {
    return tr_("backup.snapshotFailed");
  }
  const auto warnings = heap::profiles::unpack(incoming, attachmentsDir(), m_language == QLatin1String("ru"));
  const auto error = addImportedProfile(std::move(incoming.profile), std::move(incoming.events), activate);
  if(!warnings.isEmpty()) {
    emit toast(attText("import.problems").arg(warnings.join(QStringLiteral("; "))), QStringLiteral("warning"));
  }
  return error;
}

QString AppController::addImportedProfile(Profile imported, QVector<CalEvent> importedEvents, bool activate) {
  if(imported.name.trimmed().isEmpty()) {
    imported.name = QStringLiteral("Imported");
  }
  // An import of a profile that is already here arrives as "Name (2)".
  imported.name = uniqueProfileName(imported.name.trimmed());

  // Collision resolution must retarget explicit links to the new copy.
  if(imported.id.isEmpty() || profileIndexOf(imported.id) >= 0) {
    heap::profiles::retarget(imported, makeProfileId(imported.name));
  }
  imported.createdAt = QDateTime::currentDateTime();
  if(imported.color.isEmpty()) {
    imported.color = QStringLiteral("#5cc2dd");
  }
  if(imported.statuses.isEmpty()) {
    for(const auto& m : SampleData::statuses(m_language == QStringLiteral("ru") ? SampleData::Lang::Ru : SampleData::Lang::En)) {
      imported.statuses.append(m);
    }
  }

  if(activate) {
    // Import can switch teams without taking a snapshot first. Finish
    // pending input and remember the outgoing note just as a manual switch
    // does, while the current models and chosen capture target still agree.
    clearSelection();
    emit flushEditorsRequested();
    emit aboutToChangeActiveNote();
    snapshotActiveProfile();
  }
  // Before the profile joins the list, and with the events it brought, whose
  // task links follow the renamed tasks (PLAT-9).
  reissueSharedTaskIds(imported, &importedEvents);

  // Hoist the imported calendar events into the global pool, re-attributed to
  // the (possibly re-slugged) imported profile and given fresh ids so they can
  // never collide with existing events — including on a same-instance
  // round-trip where the source ids are already present. A series' moved
  // occurrence follows its own copy of the series: left on the source id it
  // took over the source profile's occurrence (DATA-3).
  addProfileEvents(imported, imported, importedEvents);
  m_profiles.push_back(imported);

  if(activate) {
    parkWorkspaceUndo(m_activeProfileId);
    clearPendingUndo();  // undo is scoped to the active workspace
    m_activeProfileId = imported.id;
    applyProfileToModels(imported);
    emit activeProfileChanged();
  }
  emit profilesChanged();
  emit toast(tr_("profile.imported").arg(imported.name));
  scheduleSave();
  return QString();
}

QString AppController::mergeImportedProfile(Profile imported, QVector<CalEvent> importedEvents) {
  const int ai = profileIndexOf(m_activeProfileId);
  if(ai < 0) {
    return tr_("profileImport.changed");
  }
  Profile& target = m_profiles[ai];

  // Matching ids are never overwritten: they stay as they are and are listed.
  QStringList kept;
  int added = 0;
  const auto idsOf = [](const auto& items) {
    QSet<QString> s;
    for(const auto& x : items) {
      s.insert(x.id);
    }
    return s;
  };
  const QSet<QString> haveTasks = idsOf(target.tasks);
  QVector<Task> newTasks;
  for(const Task& t : imported.tasks) {
    if(haveTasks.contains(t.id)) {
      kept << t.id;
    } else {
      newTasks.append(t);
    }
  }
  imported.tasks = newTasks;
  // A skipped task cannot donate history to an unrelated local task.
  const QSet<QString> newIds = idsOf(newTasks);
  imported.waitingOn.removeIf([&](const auto& item) {
    return !newIds.contains(item.taskId);
  });
  imported.statusLog.removeIf([&](const auto& item) {
    return !newIds.contains(item.taskId);
  });
  heap::profiles::retarget(imported, target.id);
  // A task id another profile holds gets a fresh one (PLAT-9).
  reissueSharedTaskIds(imported, &importedEvents);
  // A column the profile does not have comes with its tasks.
  QSet<QString> haveStatuses;
  for(const QVariant& v : target.statuses) {
    haveStatuses.insert(v.toMap().value("id").toString());
  }
  for(const QVariant& v : imported.statuses) {
    const QString sid = v.toMap().value("id").toString();
    if(!sid.isEmpty() && !haveStatuses.contains(sid)) {
      bool used = false;
      for(const Task& t : imported.tasks) {
        used = used || t.status == sid;
      }
      if(used) {
        target.statuses.append(v);
        haveStatuses.insert(sid);
      }
    }
  }
  for(const Task& t : imported.tasks) {
    target.tasks.append(t);
    ++added;
  }
  const auto mergeById = [&kept, &added](auto& into, const auto& from) {
    QSet<QString> have;
    for(const auto& x : into) {
      have.insert(x.id);
    }
    for(const auto& x : from) {
      if(have.contains(x.id)) {
        kept << x.id;
      } else {
        into.append(x);
        ++added;
      }
    }
  };
  mergeById(target.notes, imported.notes);
  mergeById(target.docPages, imported.docPages);
  mergeById(target.people, imported.people);
  mergeById(target.savedViews, imported.savedViews);
  target.waitingOn += imported.waitingOn;
  target.statusLog += imported.statusLog;
  std::stable_sort(target.statusLog.begin(), target.statusLog.end(), [](const auto& a, const auto& b) {
    return a.at < b.at;
  });
  const int catalogKept = heap::profiles::mergeDocs(target.docsState, imported.docsState, &added);
  if(catalogKept) {
    kept << tr_("profileImport.catalogKept").arg(catalogKept);
  }

  added += addProfileEvents(target, imported, importedEvents, &kept);

  clearPendingUndo();
  applyProfileToModels(target);
  emit profilesChanged();
  const QString keptText = kept.size() <= 5 ? kept.join(QStringLiteral(", "))
                                            : tr_("profileImport.keptCount").arg(kept.size() + catalogKept - (catalogKept ? 1 : 0));
  emit toast(kept.isEmpty() ? tr_("profile.merged").arg(target.name).arg(added)
                            : tr_("profile.mergedKept").arg(target.name).arg(added).arg(keptText));
  scheduleSave();
  return {};
}

struct ProfileTransfer::Operation {
  QString path;
  QString hash;
  Profile target;
  QVector<CalEvent> calendar;
  QVariantMap summary;
  heap::profiles::Import incoming;
  QStringList warnings;
  bool reading = true;
  bool merge = false;
};

ProfileTransfer::ProfileTransfer(AppController* owner) : QObject(owner), m_app(owner) {
}

bool ProfileTransfer::busy() const {
  return m_exporting || m_pending || (m_review && m_review->reading);
}

bool ProfileTransfer::applying() const {
  return m_pending != nullptr;
}

namespace {

// QFileInfo compares canonical names. Two files that do not exist yet
// can both have an empty canonical name, especially before the first save.
QString exportIdentity(const QString& path) {
  const QFileInfo file(path);
  if(file.exists()) {
    return file.canonicalFilePath();
  }
  if(file.isSymbolicLink()) {
    return {};  // QSaveFile follows links. Never guess where a broken one leads.
  }
  const auto parent = file.dir().canonicalPath();
  return parent.isEmpty() ? QString() : QDir(parent).absoluteFilePath(file.fileName());
}

bool safeProfileDestination(const QString& path, const QString& statePath) {
  const auto output = exportIdentity(path);
  const auto state = exportIdentity(statePath);
#if defined(Q_OS_WIN) || defined(Q_OS_MACOS)
  constexpr auto sensitivity = Qt::CaseInsensitive;
#else
  constexpr auto sensitivity = Qt::CaseSensitive;
#endif
  return !output.isEmpty() && !state.isEmpty() && output.compare(state, sensitivity) != 0;
}

}  // namespace

bool ProfileTransfer::exportFile(const QUrl& file) {
  if(busy() || !file.isLocalFile() || file.toLocalFile().isEmpty()) {
    return false;
  }
  emit m_app->flushEditorsRequested();
  m_app->snapshotActiveProfile();
  const int index = m_app->profileIndexOf(m_app->m_activeProfileId);
  if(index < 0) {
    return false;
  }
  const auto path = file.toLocalFile();
  auto result = std::make_shared<heap::profiles::Export>();
  auto* worker = QThread::create([profile = m_app->m_profiles.at(index),
                                  calendar = m_app->m_events.items(),
                                  directory = m_app->attachmentsDir(),
                                  version = m_app->appVersion(),
                                  statePath = m_app->stateFilePath(),
                                  path,
                                  result]() {
    if(!safeProfileDestination(path, statePath)) {
      return;
    }
    *result = heap::profiles::pack(profile, calendar, directory, version);
    QSaveFile output(path);
    if(!output.open(QIODevice::WriteOnly) || output.write(result->bytes) != result->bytes.size() || !output.commit()) {
      result->bytes.clear();
    }
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, path, result]() {
    m_exporting = false;
    const bool ok = !result->bytes.isEmpty();
    if(ok) {
      emit m_app->toast(m_app->tr_("profile.exported").arg(QFileInfo(path).fileName()));
      m_app->reportProfileFiles(result->overLimit, result->omittedBytes, result->missing);
    } else {
      emit m_app->toast(m_app->tr_("toast.profile.exportFail"), "error");
    }
    emit busyChanged();
    emit exported(ok);
  });
  m_exporting = true;
  emit busyChanged();
  worker->start(QThread::LowPriority);
  return true;
}

bool ProfileTransfer::preview(const QUrl& file) {
  return previewFile(file, {}, {});
}

bool ProfileTransfer::selectRecoveryProfile(const QString& profileId) {
  if(busy() || !m_review || profileId.isEmpty() || m_review->hash.isEmpty() || m_review->target.id != m_app->m_activeProfileId) {
    return false;
  }
  const auto choices = m_review->summary.value("recoveryProfiles").toList();
  for(const auto& choice : choices) {
    if(choice.toMap().value("id").toString() == profileId) {
      return previewFile(QUrl::fromLocalFile(m_review->path), m_review->hash, profileId);
    }
  }
  return false;
}

bool ProfileTransfer::previewFile(const QUrl& file, const QString& expectedHash, const QString& recoveryId) {
  if(m_pending || m_exporting || !file.isLocalFile()) {
    return false;
  }
  emit m_app->flushEditorsRequested();
  m_app->snapshotActiveProfile();
  const auto index = m_app->profileIndexOf(m_app->m_activeProfileId);
  if(index < 0) {
    return false;
  }
  auto op = std::make_shared<Operation>();
  op->path = file.toLocalFile();
  op->target = m_app->m_profiles.at(index);
  op->calendar = m_app->m_events.items();
  auto* worker = QThread::create([op, expectedHash, recoveryId]() {
    auto incoming = heap::profiles::read(op->path, expectedHash, recoveryId);
    if(incoming.errorKey.isEmpty()) {
      heap::profiles::inspect(incoming, op->target, op->calendar);
      op->summary = incoming.summary;
      op->hash = incoming.summary.value("hash").toString();
    } else {
      op->incoming.errorKey = incoming.errorKey;
      op->incoming.detail = incoming.detail;
    }
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, op]() {
    if(m_review != op) {
      return;
    }
    if(!op->incoming.errorKey.isEmpty()) {
      op->summary["error"] = m_app->tr_(op->incoming.errorKey) + op->incoming.detail;
    }
    op->reading = false;
    emit busyChanged();
    emit reviewed(op->summary);
  });
  m_review = op;
  emit busyChanged();
  worker->start(QThread::LowPriority);
  return true;
}

void ProfileTransfer::dismiss() {
  const bool reading = m_review && m_review->reading;
  m_review.reset();
  if(reading) {
    emit busyChanged();
  }
}

bool ProfileTransfer::matchesTarget() {
  emit m_app->flushEditorsRequested();
  m_app->snapshotActiveProfile();
  const auto index = m_app->profileIndexOf(m_pending->target.id);
  if(index < 0 || m_pending->target.id != m_app->m_activeProfileId) {
    return false;
  }
  // Another task could have adopted an incoming id while the user was
  // choosing. Never apply a different set of skips than the one reviewed.
  return !m_pending->merge || (m_app->m_profiles.at(index) == m_pending->target && m_app->m_events.items() == m_pending->calendar);
}

bool ProfileTransfer::apply(bool merge) {
  if(busy() || !m_review || m_review->hash.isEmpty() || (merge && !m_review->summary.value("mergeConflict").toString().isEmpty())) {
    return false;
  }
  auto op = std::exchange(m_review, {});
  op->merge = merge;
  m_pending = op;
  emit busyChanged();
  if(m_app->m_saveBlocked || m_app->m_storageRecoveryBusy || m_app->m_storageState == QLatin1String("writeFailed")) {
    finish(m_app->tr_("profileImport.storageBlocked"));
    return true;
  }
  if(!matchesTarget()) {
    finish(m_app->tr_("profileImport.changed"));
    return true;
  }
  auto* worker = QThread::create([op, directory = m_app->attachmentsDir(), ru = m_app->m_language == QLatin1String("ru")]() {
    op->incoming = heap::profiles::read(op->path, op->hash, op->summary.value("recoveryId").toString());
    if(op->incoming.errorKey.isEmpty()) {
      op->warnings = heap::profiles::unpack(op->incoming, directory, ru);
    }
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, op]() {
    if(!op->incoming.errorKey.isEmpty()) {
      finish(m_app->tr_(op->incoming.errorKey) + op->incoming.detail);
      return;
    }
    if(!matchesTarget()) {
      finish(m_app->tr_("profileImport.changed"));
      return;
    }
    if(m_app->m_loading || m_app->m_saveBlocked || !m_app->m_saver || m_app->m_storageState == QLatin1String("writeFailed")) {
      finish(m_app->tr_("backup.snapshotFailed"));
      return;
    }
    if(!m_app->settingsMap().value("data").toMap().value("snapshotBeforeImport", true).toBool()) {
      applyPrepared();
      return;
    }
    // The existing saver owns durability and snapshot ordering. A newer
    // save, if queued, carries the same before-import requirement.
    m_awaitingSnapshot = true;
    if(m_app->m_saveTimer) {
      m_app->m_saveTimer->stop();
    }
    m_app->saveStateNow();
  });
  worker->start(QThread::LowPriority);
  return true;
}

bool ProfileTransfer::awaitingSnapshot() const {
  return m_awaitingSnapshot;
}

void ProfileTransfer::afterSave(const heap::storage::SaveOutcome& outcome) {
  if(!m_awaitingSnapshot || outcome.generation != m_app->m_saveGeneration) {
    return;
  }
  m_awaitingSnapshot = false;
  if(!outcome.ok || !outcome.importSnapshot) {
    finish(m_app->tr_("backup.snapshotFailed"));
    return;
  }
  if(!matchesTarget()) {
    finish(m_app->tr_("profileImport.changed"));
    return;
  }
  applyPrepared();
}

void ProfileTransfer::applyPrepared() {
  auto& content = m_pending->incoming;
  const auto err = m_pending->merge ? m_app->mergeImportedProfile(std::move(content.profile), std::move(content.events))
                                    : m_app->addImportedProfile(std::move(content.profile), std::move(content.events), true);
  if(err.isEmpty() && !m_pending->warnings.isEmpty()) {
    emit m_app->toast(m_app->attText("import.problems").arg(m_pending->warnings.join(QStringLiteral("; "))), "warning");
  }
  finish(err);
}

void ProfileTransfer::finish(const QString& error) {
  m_pending.reset();
  emit busyChanged();
  emit finished(error);
}
