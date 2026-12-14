#pragma once

#include "Models.h"

#include "sync/JsonMerger.h"

#include <QDateTime>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVector>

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
};

struct GitRemoteTestResult {
  bool ok = false;
  QString error;
};

GitRemoteTestResult testGitRemote(const QString& gitExecutable, const QString& remoteUrl);

// Synchronizes `local` state with `remoteUrl` using a local working clone at
// `workDir` and base snapshot at `baseDir`. Runs `git` synchronously with
// bounded timeouts (intended to be invoked on user action or background timer).
GitSyncResult runGitSync(const QString& gitExecutable,
                         const QString& remoteUrl,
                         const QString& workDir,
                         const QString& baseDir,
                         const SyncStateBundle& local,
                         const QDateTime& now = QDateTime::currentDateTimeUtc());

// Exports `bundle` deterministically into `dir` (profiles/<id>.json + events.json).
bool writeBundleToDir(const QString& dir, const SyncStateBundle& bundle, QString* error = nullptr);

// Reads all profiles/<id>.json and events.json from `dir`.
SyncStateBundle readBundleFromDir(const QString& dir);

// Merges `local` and `remote` bundles against `base` using JsonMerger.
// Returns merged bundle + any unresolved field conflicts.
struct BundleMergeResult {
  SyncStateBundle merged;
  QVector<MergeConflict> conflicts;
};

BundleMergeResult mergeBundles(const SyncStateBundle& base, const SyncStateBundle& local, const SyncStateBundle& remote);

}  // namespace heap::sync
