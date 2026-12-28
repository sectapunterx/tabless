#pragma once

#include "Models.h"

#include "sync/JsonMerger.h"

#include <QDateTime>
#include <QHash>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVector>

// Personal Git-remote sync between a developer's own machines (PLAN 8).
//
// Syncs profiles (tasks, notes, docs, people, statuses, saved views),
// task sequence high-water marks, global calendar events, and content-addressed
// attachments to a private git repository (bare local path or remote URL over
// ssh/https) using SyncSerializer for deterministic JSON and JsonMerger for
// 3-way structural merges when two machines diverge.
//
// Guarantees:
//   - Tokens / secrets, local repository paths, and window geometry are NEVER
//     written to the sync repo.
//   - Local changes are exported deterministically (one JSON file per profile,
//     events.json, meta.json, and attachments/).
//   - On offline ID collision (same task id, different uuid), BOTH tasks are
//     preserved by renumbering the colliding remote task cleanly.
//   - On unresolved field conflicts, remote is NOT overwritten until the user
//     resolves conflicts (or explicitly forces a push).
namespace heap::sync {

struct SyncStateBundle {
  QVector<Profile> profiles;
  QVector<CalEvent> events;
  QHash<QString, int> taskSeq;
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
// bounded timeouts (intended to be invoked on a worker thread or headless CLI).
// When `attachmentsDir` is non-empty, valid content-addressed attachment files
// are copy-merged both ways between `attachmentsDir` and `<workDir>/attachments`.
// When `forcePush` is false and merge conflicts remain, the remote is NOT
// overwritten and `baseDir` is NOT advanced until conflicts are resolved.
GitSyncResult runGitSync(const QString& gitExecutable,
                         const QString& remoteUrl,
                         const QString& workDir,
                         const QString& baseDir,
                         const SyncStateBundle& local,
                         const QDateTime& now = QDateTime::currentDateTimeUtc(),
                         const QString& attachmentsDir = QString(),
                         bool forcePush = false,
                         const QString& authorName = QString(),
                         const QString& authorEmail = QString());

// Exports `bundle` deterministically into `dir` (profiles/<id>.json + events.json + meta.json).
bool writeBundleToDir(const QString& dir, const SyncStateBundle& bundle, QString* error = nullptr);

// Reads all profiles/<id>.json, events.json and meta.json from `dir`.
SyncStateBundle readBundleFromDir(const QString& dir);

// Merges `local` and `remote` bundles against `base` using JsonMerger,
// preserving both tasks on offline ID collisions and taking the high-water mark
// for `taskSeq`.
struct BundleMergeResult {
  SyncStateBundle merged;
  QVector<MergeConflict> conflicts;
};

BundleMergeResult mergeBundles(const SyncStateBundle& base, const SyncStateBundle& local, const SyncStateBundle& remote);

// Applies user conflict resolutions (path -> "local" | "remote" | "both")
// against `base`, `local`, and `remote`, returning the resolved bundle.
SyncStateBundle applyConflictChoices(const SyncStateBundle& base,
                                     const SyncStateBundle& local,
                                     const SyncStateBundle& remote,
                                     const QHash<QString, QString>& choices);

}  // namespace heap::sync
