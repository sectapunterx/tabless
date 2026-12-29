#pragma once

#include "Models.h"

#include "sync/JsonMerger.h"

#include <QDateTime>
#include <QHash>
#include <QJsonObject>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVector>

#include <atomic>
#include <memory>
#include <optional>

// Personal Git-remote sync between a developer's own machines (PLAN 8).
//
// Syncs profiles (tasks, notes, docs, people, statuses, saved views) and
// global calendar events to a private git repository (bare local path or
// remote URL over ssh/https) using SyncSerializer for deterministic JSON and
// JsonMerger for 3-way structural merges when two machines diverge.
//
// Guarantees:
//   - Tokens / secrets, local repository paths, and window geometry are NEVER
//     written to the sync repo.
//   - Local changes are exported deterministically (one JSON file per profile
//     plus events.json).
//   - On divergence, 3-way merge runs against the last synced base snapshot;
//     field-level conflicts are returned for UI resolution (local kept by
//     default until resolved).
namespace heap::sync {

struct SyncStateBundle {
  QVector<Profile> profiles;
  QVector<CalEvent> events;
  QSet<QString> legacyProfiles;
  // Read-time provenance only. Sync writers emit every TaskLocal key,
  // whereas older writers may never have known a particular field.
  QHash<QString, QHash<QString, QStringList>> omittedLocalFields;  // profile -> task -> absent keys
  // Local to this repository's base. A profile that already owns a local
  // integration must keep its address even if another device used that slug.
  QHash<QString, QString> profileAliases;  // Git id -> on-device id
  // Controller-only evidence. The portable profile cannot tell us whether
  // this installation has private drafts or scoped tracker accounts.
  bool defaultUnbound = false;
};

struct GitSyncOptions {
  // Empty by default. Attachment content leaves the device only with
  // permission specific to the configured remote.
  QString attachmentsDir;
  std::shared_ptr<std::atomic_bool> cancelled;
  QVector<MergeChoice> choices;
  bool deferBase = false;
};

// A proposed local edit, never part of a remote write. Keep the exact task
// the user is about to rename so a stale prompt cannot re-key a replacement.
struct TaskIdCollision {
  QString profileId;
  QString profileName;
  Task local;
  QString remoteProfileId;
  QString remoteProfileName;
  QString remoteId;
  QString remoteTitle;
  QString proposedId;
};

struct GitSyncResult {
  bool ok = false;
  bool changed = false;  // true when remote brought new/merged state
  bool pushed = false;
  QString error;
  QString summary;
  SyncStateBundle merged;
  QVector<MergeConflict> conflicts;
  QDateTime syncedAt;
  int filesSkipped = 0;
  int filesCopied = 0;
  std::optional<TaskIdCollision> collision;
};

struct GitRemoteTestResult {
  bool ok = false;
  QString error;
};

GitRemoteTestResult testGitRemote(const QString& gitExecutable,
                                  const QString& remoteUrl,
                                  const std::shared_ptr<std::atomic_bool>& cancelled = {});

// Synchronizes `local` state with `remoteUrl` using a local working clone at
// `workDir` and base snapshot at `baseDir`. Runs `git` synchronously with
// bounded timeouts (intended to be invoked on user action or background timer).
GitSyncResult runGitSync(const QString& gitExecutable,
                         const QString& remoteUrl,
                         const QString& workDir,
                         const QString& baseDir,
                         const SyncStateBundle& local,
                         const QDateTime& now = QDateTime::currentDateTimeUtc(),
                         const GitSyncOptions& options = {});

// Exports `bundle` deterministically into `dir` (profiles/<id>.json + events.json).
bool writeBundleToDir(const QString& dir, const SyncStateBundle& bundle, QString* error = nullptr);

// Reads all profiles/<id>.json and events.json from `dir`.
SyncStateBundle readBundleFromDir(const QString& dir, QString* error = nullptr);
bool saveSyncBase(const QString& baseDir, const SyncStateBundle& bundle, QString* error);

// Merges `local` and `remote` bundles against `base` using JsonMerger.
// Returns merged bundle + any unresolved field conflicts.
struct BundleMergeResult {
  SyncStateBundle merged;
  QVector<MergeConflict> conflicts;
  QString error;
  std::optional<TaskIdCollision> collision;
};

BundleMergeResult mergeBundles(const SyncStateBundle& ancestor,
                               const SyncStateBundle& device,
                               const SyncStateBundle& server,
                               const QVector<MergeChoice>& choices = {});

}  // namespace heap::sync
