// Storage safety, profile scoping and platform fixes from the 2026-09-30 audit
// (PLAT-1…26, TASKS-1/31, UX-32).
//
// Every case drives a real AppController against the QStandardPaths test-mode
// profile, starting from an empty data directory, and judges what reached the
// disk — the only place "heap lost my data" is decided.

#include "AppController.h"
#include "RecoveryLog.h"
#include "StateSerializer.h"

#include "git/BranchTaskMatcher.h"
#include "git/BranchTaskResolve.h"
#include "git/GitWatcher.h"
#include "platform/Paths.h"
#include "storage/StateIO.h"

#include <QApplication>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSettings>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <QTimer>

#include <gtest/gtest.h>

#include <algorithm>
#include <iostream>

#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace {

QString appDataDir() {
  return heap::paths::dataDir();
}

QString statePath() {
  return appDataDir() + QStringLiteral("/state.json");
}

QString backupDir() {
  return appDataDir() + QStringLiteral("/backups");
}

void writeRaw(const QString& path, const QByteArray& bytes) {
  QDir().mkpath(QFileInfo(path).absolutePath());
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::WriteOnly));
  f.write(bytes);
}

QByteArray readRaw(const QString& path) {
  QFile f(path);
  return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray();
}

QJsonObject readJson(const QString& path) {
  return QJsonDocument::fromJson(readRaw(path)).object();
}

QJsonObject taskJson(const QString& id, const QString& status, const QDateTime& changed = QDateTime::currentDateTime()) {
  return QJsonObject{{"id", id},
                     {"title", id + QStringLiteral(" title")},
                     {"status", status},
                     {"priority", "P2"},
                     {"statusChangedAt", changed.toString(Qt::ISODate)}};
}

QJsonArray defaultStatuses() {
  QJsonArray a;
  for(const char* id : {"backlog", "todo", "prog", "blocked", "review", "done"}) {
    a.append(QJsonObject{{"id", id}, {"name", id}, {"color", "#888888"}});
  }
  return a;
}

QJsonObject profileJson(const QString& id, const QJsonArray& tasks) {
  return QJsonObject{{"id", id}, {"name", id.toUpper()}, {"color", "#5cc2dd"}, {"tasks", tasks}, {"statuses", defaultStatuses()}};
}

QByteArray stateDoc(const QJsonArray& profiles, const QString& active, const QJsonObject& extraRoot = {}) {
  QJsonObject root = extraRoot;
  root["schemaVersion"] = heap::state::kSchemaVersion;
  root["activeProfileId"] = active;
  root["profiles"] = profiles;
  root["events"] = QJsonArray();
  root["settings"] = QJsonObject{{"welcomeSeen", true}};
  return QJsonDocument(root).toJson();
}

bool hasTask(AppController& app, const QString& id) {
  return app.tasks()->indexOfId(id) >= 0;
}

bool logHas(AppController& app, const char* kind) {
  for(const QVariant& v : app.recoveryLog()) {
    if(v.toMap().value(QStringLiteral("kind")).toString() == QLatin1String(kind)) {
      return true;
    }
  }
  return false;
}

QStringList corruptFiles() {
  return QDir(appDataDir()).entryList({QStringLiteral("state.corrupt-*.json")}, QDir::Files);
}

bool waitForStorage(const AppController& app) {
  return QTest::qWaitFor(
      [&] {
        return !app.storageRecovery().value("busy").toBool();
      },
      5000);
}

class StorageSafety : public ::testing::Test {
 protected:
  QTemporaryDir sandbox;

  void SetUp() override {
    ASSERT_TRUE(sandbox.isValid());
    heap::paths::setDataDir(sandbox.path());
  }

  void TearDown() override {
    heap::storage::setReaderForTesting({});
    AppController::setStateWriterForTesting({});
  }
};

// ── PLAT-1: a file that cannot be opened is not a damaged file ──

TEST_F(StorageSafety, AnUnreadableFileIsNeverQuarantinedOrSavedOver) {
  const QByteArray real = stateDoc({profileJson("work", {taskJson("REAL-1", "todo")})}, "work");
  writeRaw(statePath(), real);
  // An older backup, which the buggy path loaded and then wrote over the file.
  writeRaw(backupDir() + "/state-20260101-000000.json", stateDoc({profileJson("work", {taskJson("OLD-1", "todo")})}, "work"));

  int attempts = 0;
  heap::storage::setReaderForTesting([&attempts](const QString&) {
    ++attempts;
    heap::storage::ReadResult r;
    r.kind = heap::storage::ReadResult::Unreadable;
    r.error = QStringLiteral("sharing violation");
    return r;
  });
  {
    AppController app;
    EXPECT_GT(attempts, 1) << "an open failure must be retried before giving up";
    EXPECT_EQ(app.storageState(), QStringLiteral("unreadable"));
    EXPECT_TRUE(app.storageMessage().contains(QStringLiteral("sharing violation")));
    EXPECT_TRUE(hasTask(app, "OLD-1")) << "the newest backup is shown read-only";
    EXPECT_FALSE(app.demoActive()) << "never the demo seed";
    QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
    draft["title"] = QStringLiteral("typed while locked");
    app.saveTask(draft);
    app.flushSave();
  }
  EXPECT_EQ(readRaw(statePath()), real) << "the locked file must be left byte-identical";
  EXPECT_TRUE(corruptFiles().isEmpty()) << "an unreadable file is not damage";

  // The lock lifts: Retry loads the real file and saving works again.
  heap::storage::setReaderForTesting({});
  AppController app;
  EXPECT_EQ(app.storageState(), QStringLiteral("ok"));
  EXPECT_TRUE(hasTask(app, "REAL-1"));
}

TEST_F(StorageSafety, RetryLoadsTheFileOnceTheLockLifts) {
  const auto current = stateDoc({profileJson("work", {taskJson("REAL-1", "todo")})}, "work");
  writeRaw(statePath(), current);
  writeRaw(backupDir() + "/state-20260101-000000.json", stateDoc({profileJson("work", {taskJson("OLD-1", "todo")})}, "work"));
  using Read = heap::storage::ReadResult;
  Read::Kind kind = Read::Unreadable;
  QByteArray bytes;
  int reads = 0;
  heap::storage::setReaderForTesting([&](const QString&) {
    ++reads;
    Read r;
    r.kind = kind;
    r.bytes = bytes;
    r.error = QStringLiteral("locked");
    return r;
  });
  AppController app;
  ASSERT_EQ(app.storageState(), QStringLiteral("unreadable"));
  EXPECT_TRUE(hasTask(app, "OLD-1"));
  auto* timer = app.findChild<QTimer*>("storage-reopen-timer");
  ASSERT_NE(timer, nullptr);
  kind = Read::Missing;
  ASSERT_TRUE(QMetaObject::invokeMethod(timer, "timeout"));
  ASSERT_TRUE(waitForStorage(app));
  EXPECT_EQ(app.storageState(), "unreadable");
  EXPECT_TRUE(hasTask(app, "OLD-1"));
  kind = Read::Ok;
  bytes = QByteArray("{");
  app.retryStorage();
  ASSERT_TRUE(waitForStorage(app));
  EXPECT_EQ(app.storageState(), "unreadable");
  EXPECT_TRUE(hasTask(app, "OLD-1"));
  EXPECT_TRUE(corruptFiles().isEmpty());
  EXPECT_EQ(readRaw(statePath()), current);
  bytes = current;
  reads = 0;
  app.retryStorage();
  ASSERT_TRUE(waitForStorage(app));
  EXPECT_EQ(reads, 1) << "use the prepared document, not another uncontrolled read";
  EXPECT_EQ(app.storageState(), QStringLiteral("ok"));
  EXPECT_TRUE(hasTask(app, "REAL-1"));
}

TEST_F(StorageSafety, AReadOnlyEditRequiresTheCurrentVerifiedCopyAndExplicitApprovalToReload) {
  const auto current = stateDoc({profileJson("work", {taskJson("REAL-1", "todo")})}, "work");
  writeRaw(statePath(), current);
  const auto before =
      stateDoc({profileJson("work", {taskJson("OLD-1", "todo")}), profileJson("private", {taskJson("OTHER-1", "todo")})}, "work");
  auto previous = QJsonDocument::fromJson(before).object();
  previous["futureToken"] = "mock-redaction-root";
  previous["settings"] =
      QJsonObject{{"welcomeSeen", true},
                  {"futureToken", "mock-redaction-settings"},
                  {"app",
                   QJsonObject{{"network", QJsonObject{{"proxyPassword", "mock-redaction-proxy"}}},
                               {"integrations", QJsonObject{{"testOnly", QJsonObject{{"token", "mock-redaction-provider"}}}}}}}};
  writeRaw(backupDir() + "/state-20260101-000000.json", QJsonDocument(previous).toJson());
  heap::storage::setReaderForTesting([](const QString&) {
    heap::storage::ReadResult r;
    r.kind = heap::storage::ReadResult::Unreadable;
    r.error = "locked";
    return r;
  });
  AppController app;
  ASSERT_EQ(app.storageState(), "unreadable");
  ASSERT_TRUE(hasTask(app, "OLD-1"));
  heap::storage::setReaderForTesting({});
  const auto proof = [&] {
    return app.storageRecovery().value("key").toString();
  };
  auto draft = app.newTaskDraft("todo");
  draft["title"] = "keep this edit";
  ASSERT_TRUE(app.saveTask(draft));
  ASSERT_TRUE(app.saveCaptureDraft("private", {{"text", "offline draft"}, {"token", "mock-redaction-option"}}));
  const auto localId = draft.value("id").toString();
  const auto unchanged = [&] {
    EXPECT_TRUE(hasTask(app, localId));
    EXPECT_EQ(app.storageState(), "unreadable");
    EXPECT_EQ(readRaw(statePath()), current);
    EXPECT_TRUE(proof().isEmpty());
  };
  auto* timer = app.findChild<QTimer*>("storage-reopen-timer");
  ASSERT_NE(timer, nullptr);
  ASSERT_TRUE(QMetaObject::invokeMethod(timer, "timeout"));
  app.retryStorage();
  ASSERT_TRUE(waitForStorage(app));
  unchanged();
  const QTemporaryDir outside;
  ASSERT_TRUE(outside.isValid());
  const auto first = outside.filePath("first.json");
  const auto save = [&](const QString& path) {
    return app.saveStateCopyTo(QUrl::fromLocalFile(path)) && waitForStorage(app);
  };
  // No replacement of either the user's state file or a prior backup.
  ASSERT_TRUE(save(statePath()));
  const auto internal = appDataDir() + "/another.json";
  ASSERT_TRUE(save(internal));
  EXPECT_FALSE(QFileInfo::exists(internal));
  unchanged();
  QSignalSpy exits(&app, &AppController::exitPrepared);
  ASSERT_TRUE(app.saveStateCopyTo(QUrl::fromLocalFile(first)));
  EXPECT_FALSE(app.saveStateCopyTo(QUrl::fromLocalFile(first)));
  app.prepareExit(false);
  EXPECT_TRUE(exits.isEmpty());
  ASSERT_TRUE(waitForStorage(app));
  ASSERT_EQ(exits.size(), 1);
  EXPECT_FALSE(exits.first().at(0).toBool());
  EXPECT_TRUE(exits.first().at(1).toBool());
  const auto firstProof = proof();
  ASSERT_FALSE(firstProof.isEmpty());
  const auto original = readRaw(first);
  ASSERT_TRUE(original.contains("keep this edit"));
  EXPECT_TRUE(original.contains("offline draft"));
  EXPECT_TRUE(original.contains("OTHER-1"));
  EXPECT_EQ(readJson(first)["profiles"].toArray().size(), 2);
  EXPECT_FALSE(original.contains("mock-redaction"));
  app.retryStorage();  // copying alone never approves a reload
  EXPECT_TRUE(hasTask(app, localId));
  ASSERT_TRUE(app.saveCaptureDraft("private", {{"text", "later change"}}));
  app.retryStorage(firstProof);
  ASSERT_TRUE(waitForStorage(app));
  ASSERT_TRUE(save(first));
  EXPECT_EQ(readRaw(first), original);
  unchanged();

  const auto second = outside.filePath("new.json");
  ASSERT_TRUE(save(second));
  const auto secondProof = proof();
  ASSERT_FALSE(secondProof.isEmpty());
  auto tampered = readRaw(second);
  tampered.replace("later change", "other change");
  writeRaw(second, tampered);
  app.retryStorage(secondProof);
  ASSERT_TRUE(waitForStorage(app));
  unchanged();

  ASSERT_TRUE(save(outside.filePath("third.json")));
  ASSERT_FALSE(proof().isEmpty());
  app.retryStorage(proof());
  ASSERT_TRUE(app.storageRecovery().value("busy").toBool());
  ASSERT_TRUE(app.saveCaptureDraft("private", {{"text", "typed while reading"}}));
  ASSERT_TRUE(waitForStorage(app));
  unchanged();

  const auto latest = outside.filePath("latest.json");
  ASSERT_TRUE(save(latest));
  ASSERT_FALSE(proof().isEmpty());
  app.retryStorage(proof());
  ASSERT_TRUE(waitForStorage(app));
  EXPECT_EQ(app.storageState(), "ok");
  EXPECT_TRUE(hasTask(app, "REAL-1"));
  EXPECT_FALSE(hasTask(app, localId));
  EXPECT_TRUE(proof().isEmpty());
  EXPECT_FALSE(app.appSettingsJson().contains("mock-redaction"));
  EXPECT_TRUE(readRaw(latest).contains("typed while reading"));
  EXPECT_EQ(readRaw(first), original);
}

TEST_F(StorageSafety, AShortLockIsWaitedOut) {
  writeRaw(statePath(), stateDoc({profileJson("work", {taskJson("REAL-1", "todo")})}, "work"));
  int calls = 0;
  heap::storage::setReaderForTesting([&calls](const QString& path) {
    heap::storage::ReadResult r;
    if(++calls < 3) {
      r.kind = heap::storage::ReadResult::Unreadable;
      r.error = QStringLiteral("busy");
      return r;
    }
    QFile f(path);
    EXPECT_TRUE(f.open(QIODevice::ReadOnly));
    r.kind = heap::storage::ReadResult::Ok;
    r.bytes = f.readAll();
    return r;
  });
  AppController app;
  EXPECT_EQ(app.storageState(), QStringLiteral("ok"));
  EXPECT_TRUE(hasTask(app, "REAL-1"));
}

#ifdef Q_OS_WIN
// The real thing: an exclusive lock (an AV scan) for the whole start-up.
TEST_F(StorageSafety, AnExclusivelyLockedFileOpensReadOnly) {
  const QByteArray real = stateDoc({profileJson("work", {taskJson("REAL-1", "todo")})}, "work");
  writeRaw(statePath(), real);
  const std::wstring native = QDir::toNativeSeparators(statePath()).toStdWString();
  HANDLE h = CreateFileW(native.c_str(), GENERIC_READ, 0, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  ASSERT_NE(h, INVALID_HANDLE_VALUE);
  {
    AppController app;
    EXPECT_EQ(app.storageState(), QStringLiteral("unreadable"));
    app.flushSave();
  }
  CloseHandle(h);
  EXPECT_EQ(readRaw(statePath()), real);
  EXPECT_TRUE(corruptFiles().isEmpty());
}

// A lock that allows reading but not renaming: the damaged file is kept as a
// byte-identical copy, and the toast names that copy.
TEST_F(StorageSafety, ADamagedFileThatCannotBeRenamedIsCopiedAside) {
  const QByteArray damaged("{ \"profiles\": [ truncated");
  writeRaw(statePath(), damaged);
  const std::wstring native = QDir::toNativeSeparators(statePath()).toStdWString();
  HANDLE h = CreateFileW(native.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  ASSERT_NE(h, INVALID_HANDLE_VALUE);
  {
    AppController app;
    const QStringList kept = corruptFiles();
    ASSERT_EQ(kept.size(), 1);
    EXPECT_EQ(readRaw(appDataDir() + "/" + kept.first()), damaged);
    // The file is still held, so the first save fails — and says so.
    QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
    draft["title"] = QStringLiteral("x");
    app.saveTask(draft);
    app.flushSave();
    EXPECT_EQ(app.storageState(), QStringLiteral("writeFailed"));
  }
  CloseHandle(h);
}
#endif

// ── PLAT-4: a failed save is visible and retried ──

TEST_F(StorageSafety, AFailedSaveRaisesTheBannerAndRetryClearsIt) {
  bool fail = true;
  AppController::setStateWriterForTesting([&fail](const QString& path, const QByteArray& bytes) {
    if(fail) {
      return false;
    }
    return heap::storage::writeAtomically(path, bytes);
  });
  AppController app;
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("unsaved");
  app.saveTask(draft);
  app.flushSave();
  EXPECT_EQ(app.storageState(), QStringLiteral("writeFailed"));
  EXPECT_FALSE(app.storageMessage().isEmpty());

  QTemporaryDir outside;
  ASSERT_TRUE(outside.isValid());
  const auto copy = [&](const QString& name) {
    return app.saveStateCopyTo(QUrl::fromLocalFile(outside.filePath(name))) && waitForStorage(app);
  };
  ASSERT_TRUE(copy("first.json"));
  EXPECT_FALSE(app.storageRecovery().value("key").toString().isEmpty());
  EXPECT_FALSE(app.storageRecovery().value("edited").toBool()) << "the primary save can still be retried";
  ASSERT_TRUE(app.saveCaptureDraft(app.activeProfileId(), {{"text", "more work"}}));
  EXPECT_TRUE(app.storageRecovery().value("key").toString().isEmpty());
  ASSERT_TRUE(copy("latest.json"));
  EXPECT_FALSE(app.storageRecovery().value("key").toString().isEmpty());
  EXPECT_TRUE(readRaw(outside.filePath("latest.json")).contains("more work"));
  fail = false;
  app.retryStorage();
  app.flushSave();
  EXPECT_EQ(app.storageState(), QStringLiteral("ok"));
  EXPECT_TRUE(app.storageRecovery().value("key").toString().isEmpty());
  EXPECT_TRUE(QFile::exists(statePath()));
}

TEST_F(StorageSafety, ClosingWaitsForTheLatestEditAndRequiresAnExplicitDecisionAfterDiskFailure) {
  AppController app;
  app.flushSave();
  QSignalSpy exits(&app, &AppController::exitPrepared);
  auto draft = app.newTaskDraft("todo");
  draft["title"] = "work that only exists in the editor";
  ASSERT_TRUE(app.saveTask(draft));
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  app.prepareExit(false);
  app.prepareExit(false);
  EXPECT_EQ(exits.size(), 0) << "closing must not wait on the writer";
  ASSERT_TRUE(exits.wait(5000));
  ASSERT_EQ(exits.size(), 1);
  EXPECT_FALSE(exits.first().at(0).toBool());
  EXPECT_TRUE(exits.first().at(1).toBool());
  EXPECT_EQ(app.storageState(), "writeFailed");

  exits.clear();
  AppController::setStateWriterForTesting({});
  app.prepareExit(false);
  auto late = app.newTaskDraft("todo");
  late["title"] = "arrived before the save finished";
  ASSERT_TRUE(app.saveTask(late));
  ASSERT_TRUE(exits.wait(5000));
  ASSERT_EQ(exits.size(), 1);
  EXPECT_TRUE(exits.first().at(0).toBool());
  EXPECT_FALSE(exits.first().at(1).toBool());
  EXPECT_EQ(app.storageState(), "ok");
  const auto saved = readRaw(statePath());
  EXPECT_TRUE(saved.contains("work that only exists in the editor"));
  EXPECT_TRUE(saved.contains("arrived before the save finished"));

  exits.clear();
  // A stale install request cannot fall through to a normal quit.
  app.prepareExit(true);
  ASSERT_EQ(exits.size(), 1);
  EXPECT_FALSE(exits.first().at(0).toBool());
  EXPECT_FALSE(exits.first().at(1).toBool());
}

TEST_F(StorageSafety, AStaleStateFileCannotAuthorizeInstallImportOrRestoreAfterDiskFailure) {
  const auto original = stateDoc({profileJson("work", {taskJson("WORK-1", "todo")})}, "work");
  writeRaw(statePath(), original);
  AppController app;
  const QString before = app.takeSnapshotNow("pre");
  ASSERT_FALSE(before.isEmpty());
  const auto durable = readRaw(statePath());
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  QVariantMap draft = app.newTaskDraft("todo");
  draft["title"] = "Keep this unsaved edit";
  ASSERT_TRUE(app.saveTask(draft));
  EXPECT_FALSE(app.snapshotBeforeChange("update"));
  EXPECT_EQ(app.storageState(), "writeFailed");
  EXPECT_FALSE(app.restoreSnapshot(before));
  EXPECT_EQ(app.importProfileFromJson(QStringLiteral(R"({"id":"other","name":"Other"})"), false), app.tr_("backup.snapshotFailed"));
  EXPECT_TRUE(hasTask(app, draft["id"].toString()));
  EXPECT_EQ(readRaw(statePath()), durable);
  AppController::setStateWriterForTesting({});
  app.retryStorage();
  app.flushSave();
  EXPECT_EQ(app.storageState(), "ok");
  EXPECT_TRUE(app.snapshotBeforeChange("update"));
}

TEST_F(StorageSafety, AnUnwritableDirectoryIsReported) {
  QString why;
  EXPECT_TRUE(heap::storage::probeWritableDir(appDataDir(), &why));
  // A path under an existing FILE can never be a directory.
  writeRaw(appDataDir() + "/blocker", "x");
  EXPECT_FALSE(heap::storage::probeWritableDir(appDataDir() + "/blocker/sub", &why));
  EXPECT_FALSE(why.isEmpty());
}

// ── PLAT-3: restore always snapshots the current state first ──

TEST_F(StorageSafety, RestoreSnapshotsCurrentWorkEvenWithAFreshBackup) {
  const QString stamp = QDateTime::currentDateTime().addSecs(-60).toString("yyyyMMdd-HHmmss");
  const QString fresh = "state-" + stamp + ".json";
  writeRaw(backupDir() + "/" + fresh, stateDoc({profileJson("work", {taskJson("OLD-1", "todo")})}, "work"));
  writeRaw(statePath(), stateDoc({profileJson("work", {taskJson("OLD-1", "todo")})}, "work"));

  AppController app;
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["id"] = QStringLiteral("NEW-9");
  draft["title"] = QStringLiteral("work since the backup");
  app.saveTask(draft);
  ASSERT_TRUE(app.restoreFromBackup(fresh));
  EXPECT_FALSE(hasTask(app, "NEW-9"));

  bool snapshotHasIt = false;
  for(const QString& name : QDir(backupDir()).entryList({"state-*prerestore*.json"}, QDir::Files)) {
    snapshotHasIt = snapshotHasIt || readRaw(backupDir() + "/" + name).contains("NEW-9");
  }
  EXPECT_TRUE(snapshotHasIt) << "the work since the backup must survive the restore";
}

// ── PLAT-15 / TASKS-1: undo is scoped to its workspace ──

TEST_F(StorageSafety, RestoreClearsTheUndoHistory) {
  writeRaw(statePath(), stateDoc({profileJson("work", {taskJson("APP-101", "todo")})}, "work"));
  AppController app;
  app.flushSave();
  const QString name = QStringLiteral("state-20260101-000000.json");
  writeRaw(backupDir() + "/" + name, readRaw(statePath()));
  app.deleteTask(QStringLiteral("APP-101"));
  ASSERT_TRUE(app.hasPendingUndo());
  ASSERT_TRUE(app.restoreFromBackup(name));
  EXPECT_FALSE(app.hasPendingUndo());
  app.undo();
  int copies = 0;
  for(const Task& t : app.tasks()->items()) {
    copies += t.id == QStringLiteral("APP-101") ? 1 : 0;
  }
  EXPECT_EQ(copies, 1);
}

TEST_F(StorageSafety, UndoAfterAProfileSwitchNeverTouchesTheOtherProfile) {
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("TASK-1", "todo")}), profileJson("b", {taskJson("TASK-2", "todo")})}, "a"));
  AppController app;
  app.deleteTask(QStringLiteral("TASK-1"));
  app.setActiveProfileId(QStringLiteral("b"));
  EXPECT_FALSE(app.hasPendingUndo());
  app.undo();
  EXPECT_TRUE(hasTask(app, "TASK-2"));
  EXPECT_FALSE(hasTask(app, "TASK-1")) << "A's deletion must not be undone into B";
}

TEST_F(StorageSafety, ACardWhoseColumnIsGoneLandsInTheFirstColumn) {
  // A2-2: a status no column has hid the card on the board; a done card
  // stays done.
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("QA-261", "c-deleted"), taskJson("QA-1", "todo")})}, "a"));
  AppController app;
  const int row = app.tasks()->indexOfId(QStringLiteral("QA-261"));
  ASSERT_GE(row, 0);
  EXPECT_EQ(app.tasks()->items().at(row).status, QStringLiteral("backlog"));
  EXPECT_EQ(app.tasks()->items().at(app.tasks()->indexOfId(QStringLiteral("QA-1"))).status, QStringLiteral("todo"));
}

TEST_F(StorageSafety, ABuiltInStatusMissingFromTheColumnListIsKept) {
  // An older profile's column list may lack a built-in status; the card's
  // status is data and loading must not rewrite it (upgrade loses nothing).
  QJsonObject profile = profileJson("a", {taskJson("QA-7", "review"), taskJson("QA-8", "prog"), taskJson("QA-9", "c-gone")});
  profile["statuses"] = QJsonArray{QJsonObject{{"id", "todo"}, {"name", "To Do"}, {"category", "todo"}}};
  writeRaw(statePath(), stateDoc({profile}, "a"));
  AppController app;
  EXPECT_EQ(app.tasks()->items().at(app.tasks()->indexOfId(QStringLiteral("QA-9"))).status, QStringLiteral("todo"))
      << "an unknown status still lands in the first column";
  EXPECT_EQ(app.tasks()->items().at(app.tasks()->indexOfId(QStringLiteral("QA-7"))).status, QStringLiteral("review"));
  EXPECT_EQ(app.tasks()->items().at(app.tasks()->indexOfId(QStringLiteral("QA-8"))).status, QStringLiteral("prog"));
}

TEST_F(StorageSafety, AFilterThatFindsNothingHereSaysWhereItWould) {
  // A3-13: "Taxes" from Acme names Personal instead of only "Nothing under".
  writeRaw(statePath(),
           stateDoc({profileJson("acme", {taskJson("ACM-1", "todo")}), profileJson("me", {taskJson("ME-106", "todo")})}, "acme"));
  AppController app;
  const QString where = app.matchesElsewhere(QStringLiteral("me-106"));
  EXPECT_TRUE(where.contains(QStringLiteral("ME"))) << where.toStdString();
  EXPECT_TRUE(where.contains(QStringLiteral("1"))) << where.toStdString();
  EXPECT_TRUE(app.matchesElsewhere(QStringLiteral("zzqnothing")).isEmpty());
}

TEST_F(StorageSafety, AProfileKeepsItsUndoAcrossASwitchAndBack) {
  // A3-14 / A5-7: delete, Ctrl ], Ctrl [, u — the delete must not be final.
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("TASK-1", "todo")}), profileJson("b", {taskJson("TASK-2", "todo")})}, "a"));
  AppController app;
  app.deleteTask(QStringLiteral("TASK-1"));
  ASSERT_TRUE(app.hasPendingUndo());
  app.setActiveProfileId(QStringLiteral("b"));
  EXPECT_FALSE(app.hasPendingUndo()) << "B has nothing of A's to undo";
  app.setActiveProfileId(QStringLiteral("a"));
  EXPECT_TRUE(app.hasPendingUndo()) << "A's history comes back with A";
  app.undo();
  EXPECT_TRUE(hasTask(app, "TASK-1"));
  // And B's own history survives a visit to A as well.
  app.setActiveProfileId(QStringLiteral("b"));
  app.deleteTask(QStringLiteral("TASK-2"));
  app.setActiveProfileId(QStringLiteral("a"));
  app.setActiveProfileId(QStringLiteral("b"));
  app.undo();
  EXPECT_TRUE(hasTask(app, "TASK-2"));
}

// ── TASKS-1/31, UX-32: task ids ──

TEST_F(StorageSafety, IdsStartAtOneAreNeverReusedAndNeverCollideAcrossProfiles) {
  writeRaw(statePath(), stateDoc({profileJson("a", {}), profileJson("b", {})}, "a"));
  {
    AppController app;
    QVariantMap d = app.newTaskDraft(QStringLiteral("todo"));
    EXPECT_EQ(d.value("id").toString(), QStringLiteral("TASK-1"));
    d["title"] = QStringLiteral("first");
    app.saveTask(d);
    app.deleteTask(QStringLiteral("TASK-1"));
    EXPECT_EQ(app.newTaskDraft(QStringLiteral("todo")).value("id").toString(), QStringLiteral("TASK-2"))
        << "a deleted id is not handed out again";
    QVariantMap d2 = app.newTaskDraft(QStringLiteral("todo"));
    d2["title"] = QStringLiteral("second");
    app.saveTask(d2);
    app.setActiveProfileId(QStringLiteral("b"));
    EXPECT_EQ(app.newTaskDraft(QStringLiteral("todo")).value("id").toString(), QStringLiteral("TASK-3"))
        << "another profile must not reuse TASK-2";
  }
  AppController reopened;
  EXPECT_EQ(reopened.newTaskDraft(QStringLiteral("todo")).value("id").toString(), QStringLiteral("TASK-3"))
      << "the counter survives a restart";
}

TEST_F(StorageSafety, ExistingIdsKeepTheirSequence) {
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("TASK-2705", "todo")})}, "a"));
  AppController app;
  EXPECT_EQ(app.newTaskDraft(QStringLiteral("todo")).value("id").toString(), QStringLiteral("TASK-2706"));
}

// ── PLAT-14: undoing a profile deletion ──

TEST_F(StorageSafety, ProfileDeletionDetachesBothPartsOfATaskLinkAndUndoRestoresTheOriginalFocusSlot) {
  writeRaw(statePath(), stateDoc({profileJson("keep", {taskJson("TASK-17", "todo")}), profileJson("gone", {})}, "keep"));
  AppController app;
  app.setActiveProfileId(QStringLiteral("gone"));
  Task own;
  own.id = QStringLiteral("TASK-17");
  own.title = QStringLiteral("Original owner");
  own.status = QStringLiteral("todo");
  app.tasks()->upsert(own);
  app.scheduleTask(own.id, 10.0, QDate(2032, 1, 7));
  ASSERT_EQ(app.events()->rowCount(), 1);
  const CalEvent before = app.events()->items().constFirst();
  ASSERT_EQ(before.taskId, own.id);
  ASSERT_EQ(before.profileId, QStringLiteral("gone"));

  app.deleteProfile(before.profileId);
  ASSERT_EQ(app.activeProfileId(), QStringLiteral("keep"));
  ASSERT_TRUE(app.taskById(own.id).contains("id"));
  ASSERT_EQ(app.events()->rowCount(), 1);
  const CalEvent detached = app.events()->items().constFirst();
  EXPECT_TRUE(detached.profileId.isEmpty());
  EXPECT_TRUE(detached.taskId.isEmpty());
  EXPECT_FALSE(app.eventTaskTarget(detached.taskId, detached.profileId, true).contains("id"));

  app.undo();
  ASSERT_EQ(app.activeProfileId(), before.profileId);
  ASSERT_EQ(app.events()->rowCount(), 1);
  EXPECT_EQ(app.events()->items().constFirst(), before);
  EXPECT_EQ(app.eventTaskTarget(own.id, before.profileId, true).value("title").toString(), own.title);
  app.deleteTask(own.id);
  EXPECT_EQ(app.events()->indexOfId(before.id), -1);
  app.setActiveProfileId(QStringLiteral("keep"));
  EXPECT_TRUE(app.taskById(own.id).contains("id"));
}

TEST_F(StorageSafety, ProfileUndoLeavesNewerCalendarChangesAndRemovalsAlone) {
  writeRaw(statePath(), stateDoc({profileJson("keep", {}), profileJson("gone", {taskJson("TASK-18", "todo")})}, "keep"));
  AppController app;
  CalEvent meeting;
  meeting.profileId = QStringLiteral("gone");
  meeting.taskId = QStringLiteral("TASK-18");
  meeting.title = QStringLiteral("Release review");
  meeting.type = QStringLiteral("sync");
  meeting.date = QDate(2032, 1, 7);
  meeting.start = 11;
  meeting.end = 12;
  for(const auto& id : {"edited", "reassigned", "removed", "untouched"}) {
    meeting.id = QString::fromLatin1(id);
    app.events()->upsert(meeting);
  }
  app.deleteProfile(meeting.profileId);
  ASSERT_EQ(app.events()->rowCount(), 4);
  // A background refresh does not push an entry onto the local undo stack.
  CalEvent edited = app.events()->items().at(0);
  edited.notes = QStringLiteral("Updated while the original profile was absent");
  app.events()->upsert(edited);
  CalEvent reassigned = app.events()->items().at(1);
  reassigned.profileId = QStringLiteral("keep");
  app.events()->upsert(reassigned);
  app.events()->removeById(QStringLiteral("removed"));

  app.undo();
  ASSERT_EQ(app.events()->rowCount(), 3);
  EXPECT_EQ(app.events()->items().at(0), edited);
  EXPECT_EQ(app.events()->items().at(1), reassigned);
  EXPECT_EQ(app.events()->indexOfId(QStringLiteral("removed")), -1);
  EXPECT_EQ(app.events()->items().at(2), meeting);
}

TEST_F(StorageSafety, UndoProfileDeleteGivesItsEventsBack) {
  writeRaw(statePath(), stateDoc({profileJson("a", {}), profileJson("dup", {})}, "a"));
  AppController app;
  app.setActiveProfileId(QStringLiteral("dup"));
  QVariantMap ev = app.newEventDraft(10.0, QDate::currentDate());
  ev["title"] = QStringLiteral("standup");
  app.saveEvent(ev);
  QString eventId;
  for(const CalEvent& e : app.events()->items()) {
    if(e.title == QStringLiteral("standup")) {
      eventId = e.id;
      EXPECT_EQ(e.profileId, QStringLiteral("dup"));
    }
  }
  ASSERT_FALSE(eventId.isEmpty());

  app.deleteProfile(QStringLiteral("dup"));
  app.undo();
  for(const CalEvent& e : app.events()->items()) {
    if(e.id == eventId) {
      EXPECT_EQ(e.profileId, QStringLiteral("dup"));
    }
  }
}

// IDIOT-SHELL-2: the delete dialog promises a snapshot in the Time Machine,
// and the in-memory undo of a deleted profile outlives a profile switch.
TEST_F(StorageSafety, DeleteProfileLeavesASnapshotAndSurvivesASwitch) {
  writeRaw(statePath(), stateDoc({profileJson("a", {}), profileJson("b", {}), profileJson("gone", {})}, "a"));
  AppController app;
  app.deleteProfile(QStringLiteral("gone"));
  bool tagged = false;
  for(const QVariant& v : app.listSnapshots()) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("tag")).toString() == QStringLiteral("profile")) {
      tagged = true;
      EXPECT_EQ(m.value(QStringLiteral("profiles")).toInt(), 3) << "the snapshot is taken before the removal";
    }
  }
  EXPECT_TRUE(tagged);
  EXPECT_EQ(app.profiles().size(), 2);
  app.setActiveProfileId(QStringLiteral("b"));
  app.setActiveProfileId(QStringLiteral("a"));
  EXPECT_TRUE(app.hasPendingUndo());
  app.undo();
  EXPECT_EQ(app.profiles().size(), 3);
}

// IDIOT-SHELL-5: the Time Machine preview names a profile the restore would
// remove (made after the snapshot) instead of saying "no changes".
TEST_F(StorageSafety, SnapshotPreviewNamesProfilesMadeSince) {
  writeRaw(statePath(), stateDoc({profileJson("a", {}), profileJson("old", {})}, "a"));
  AppController app;
  app.deleteProfile(QStringLiteral("old"));  // leaves a snapshot with a + old
  QString snap;
  for(const QVariant& v : app.listSnapshots()) {
    if(v.toMap().value(QStringLiteral("tag")).toString() == QStringLiteral("profile")) {
      snap = v.toMap().value(QStringLiteral("name")).toString();
    }
  }
  ASSERT_FALSE(snap.isEmpty());
  const QString fresh = app.createProfile(QStringLiteral("Fresh"));
  ASSERT_FALSE(fresh.isEmpty());
  const QVariantMap preview = app.previewSnapshot(snap);
  ASSERT_TRUE(preview.value(QStringLiteral("ok")).toBool());
  const QVariantList gone = preview.value(QStringLiteral("removedProfiles")).toList();
  ASSERT_EQ(gone.size(), 1);
  EXPECT_EQ(gone.at(0).toMap().value(QStringLiteral("id")).toString(), fresh);
}

TEST_F(StorageSafety, UndoProfileDeleteNeverDuplicatesAnId) {
  writeRaw(statePath(), stateDoc({profileJson("a", {})}, "a"));
  AppController app;
  const QString first = app.createProfile(QStringLiteral("DupProf"));
  app.deleteProfile(first);
  const QString second = app.createProfile(QStringLiteral("DupProf"));
  EXPECT_EQ(first, second);  // the freed id is handed out again…
  app.deleteProfile(second);
  app.undo();  // …undoes the second deletion only
  app.createProfile(QStringLiteral("DupProf"));
  QSet<QString> ids;
  QSet<QString> names;
  for(const QVariant& v : app.profiles()) {
    const QVariantMap m = v.toMap();
    EXPECT_FALSE(ids.contains(m.value("id").toString())) << qPrintable(m.value("id").toString());
    ids.insert(m.value("id").toString());
    names.insert(m.value("name").toString());
  }
  EXPECT_EQ(ids.size(), app.profiles().size());
}

// ── PLAT-5: a file from a newer heap ──

TEST_F(StorageSafety, ANewerSchemaIsAPersistentReadOnlyStateWithOneCopy) {
  const QByteArray doc = [] {
    QJsonObject r = QJsonDocument::fromJson(stateDoc({profileJson("a", {taskJson("T-1", "todo")})}, "a")).object();
    r["schemaVersion"] = heap::state::kSchemaVersion + 1;
    return QJsonDocument(r).toJson();
  }();
  writeRaw(statePath(), doc);
  for(int launch = 0; launch < 3; ++launch) {
    AppController app;
    EXPECT_EQ(app.storageState(), QStringLiteral("tooNew"));
    EXPECT_FALSE(app.storageMessage().isEmpty());
  }
  EXPECT_EQ(QDir(backupDir()).entryList({"state-premigration-*.json"}, QDir::Files).size(), 1)
      << "an unchanged newer file is copied once, not once per launch";
  EXPECT_EQ(readRaw(statePath()), doc);
}

// ── PLAT-7: valid JSON that is not a state file ──

class NotAStateFile : public StorageSafety, public ::testing::WithParamInterface<const char*> {};

TEST_P(NotAStateFile, IsQuarantinedAndNeverLoadsAColumnlessProfile) {
  writeRaw(statePath(), QByteArray(GetParam()));
  AppController app;
  EXPECT_EQ(corruptFiles().size(), 1) << GetParam();
  EXPECT_TRUE(logHas(app, heap::recovery::kQuarantined));
  EXPECT_FALSE(app.statuses().isEmpty()) << "a profile with no columns is unusable";
}

INSTANTIATE_TEST_SUITE_P(
    Shapes,
    NotAStateFile,
    ::testing::Values("{}", "{\"schemaVersion\":9}", "{\"schemaVersion\":9,\"profiles\":\"x\"}", "{\"schemaVersion\":9,\"profiles\":[]}"));

TEST_F(StorageSafety, AProfileWithoutStatusesGetsTheDefaultColumns) {
  QJsonObject p{{"id", "a"}, {"name", "A"}, {"tasks", QJsonArray{taskJson("T-1", "todo")}}};
  writeRaw(statePath(), stateDoc({p}, "a"));
  AppController app;
  EXPECT_FALSE(app.statuses().isEmpty());
  EXPECT_TRUE(hasTask(app, "T-1"));
}

// ── PLAT-26: unknown keys pass through a save ──

TEST_F(StorageSafety, UnknownKeysSurviveASave) {
  QJsonObject p = profileJson("a", {taskJson("T-1", "todo")});
  p["futureProfileField"] = QStringLiteral("keep me");
  QJsonObject root = QJsonDocument::fromJson(stateDoc({p}, "a", QJsonObject{{"futureRootField", 42}})).object();
  QJsonObject settings = root["settings"].toObject();
  settings["futureSetting"] = true;
  root["settings"] = settings;
  writeRaw(statePath(), QJsonDocument(root).toJson());
  {
    AppController app;
    QVariantMap d = app.newTaskDraft(QStringLiteral("todo"));
    d["title"] = QStringLiteral("edit");
    app.saveTask(d);
    app.flushSave();
  }
  const QJsonObject saved = readJson(statePath());
  EXPECT_EQ(saved["futureRootField"].toInt(), 42);
  EXPECT_TRUE(saved["settings"].toObject()["futureSetting"].toBool());
  EXPECT_EQ(saved["profiles"].toArray().at(0).toObject()["futureProfileField"].toString(), QStringLiteral("keep me"));
}

// ── PLAT-8: views ──

// heap 2 (APP-260): the start screen is Today, so that is where an unknown
// view lands now.
TEST_F(StorageSafety, AnUnknownViewLandsOnTodayAndIsNeverPersisted) {
  QJsonObject root = QJsonDocument::fromJson(stateDoc({profileJson("a", {})}, "a")).object();
  root["settings"] = QJsonObject{{"welcomeSeen", true}, {"currentView", "kanban"}};
  writeRaw(statePath(), QJsonDocument(root).toJson());
  AppController app;
  EXPECT_EQ(app.currentView(), QStringLiteral("today"));
  app.setCurrentView(QStringLiteral("week"));
  app.setCurrentView(QStringLiteral("nonsense"));
  EXPECT_EQ(app.currentView(), QStringLiteral("today"));
}

// ── PLAT-9: automation covers every profile ──

TEST_F(StorageSafety, AutoArchiveReachesInactiveProfiles) {
  const QDateTime old = QDateTime::currentDateTime().addDays(-30);
  const auto pending = profileJson("b", {taskJson("B-1", "done", old), taskJson("B-2", "todo", old), taskJson("B-3", "done", old)});
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("A-1", "todo")}), pending}, "a"));
  AppController app;
  QMetaObject::invokeMethod(&app, "runAutomation");
  app.setActiveProfileId(QStringLiteral("b"));
  for(const auto& id : {QStringLiteral("B-1"), QStringLiteral("B-2"), QStringLiteral("B-3")}) {
    const int row = app.tasks()->indexOfId(id);
    ASSERT_GE(row, 0);
    EXPECT_EQ(app.tasks()->items().at(row).archived, id != QStringLiteral("B-2"));
  }
}

// ── PLAT-20: a person keeps a name ──

TEST_F(StorageSafety, APersonCannotBeRenamedToNothing) {
  writeRaw(statePath(), stateDoc({profileJson("a", {})}, "a"));
  AppController app;
  QVariantMap p = app.newPersonDraft();
  p["name"] = QStringLiteral("Ann Lee");
  app.savePerson(p);
  ASSERT_EQ(app.people()->rowCount(), 1);
  const QString id = app.people()->items().first().id;
  QVariantMap edit = app.personById(id);
  edit["name"] = QStringLiteral("   ");
  app.savePerson(edit);
  EXPECT_EQ(app.people()->items().first().name, QStringLiteral("Ann Lee"));
}

// ── PLAT-6: the git watcher only moves work forward ──

TEST_F(StorageSafety, CheckingOutTheBranchOfFinishedWorkLeavesItAlone) {
  QTemporaryDir repos;
  const auto makeRepo = [&repos](const QString& name, const QString& branch) {
    const QString dir = repos.path() + "/" + name;
    QDir().mkpath(dir + "/.git/refs/heads");
    QFile head(dir + "/.git/HEAD");
    EXPECT_TRUE(head.open(QIODevice::WriteOnly));
    head.write(("ref: refs/heads/" + branch + "\n").toUtf8());
    return dir;
  };
  const QString doneRepo = makeRepo("done", "TASK-5-fix");
  const QString todoRepo = makeRepo("todo", "TASK-6-feature");
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("TASK-5", "done"), taskJson("TASK-6", "todo")})}, "a"));
  AppController app;
  const QJsonObject settings{{"git", QJsonObject{{"watchedRepos", QJsonArray{doneRepo, todoRepo}}, {"watchPrState", false}}}};
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  QCoreApplication::processEvents();
  const auto statusOf = [&app](const QString& id) {
    const int row = app.tasks()->indexOfId(id);
    return row >= 0 ? app.tasks()->items().at(row).status : QString();
  };
  EXPECT_EQ(statusOf("TASK-5"), QStringLiteral("done")) << "finished work must not be reopened";
  EXPECT_EQ(statusOf("TASK-6"), QStringLiteral("todo")) << "the initial HEAD read is observation only";
  app.setAppSettingsJson(QStringLiteral(R"({"git":{"watchedRepos":[]}})"));
  EXPECT_TRUE(app.focusedRepo().isEmpty());
  EXPECT_TRUE(app.focusedTaskId().isEmpty());
  EXPECT_TRUE(app.gitRepoChoices().isEmpty());
  EXPECT_EQ(app.addDiscoveredRepos({todoRepo, todoRepo, repos.path()}), 1);
  EXPECT_EQ(app.gitRepoChoices().size(), 1);
  EXPECT_EQ(statusOf("TASK-6"), QStringLiteral("todo"));
  QVariantMap review;
  QObject::connect(&app, &AppController::gitWorkRequested, [&](const QVariantMap& request) {
    review = request;
  });
  app.createBranchForTask(QStringLiteral("TASK-6"));
  EXPECT_EQ(review.value("taskId").toString(), "TASK-6");
  EXPECT_EQ(review.value("owner").toString(), app.activeProfileId());
  EXPECT_EQ(review.value("suggested").toString(), todoRepo);
  EXPECT_TRUE(app.taskById("TASK-6").value("branch").toString().isEmpty());
  app.cancelGitWork(review.value("token").toString());
  app.confirmGitWork(review.value("token").toString(), todoRepo, QStringLiteral("feature/TASK-6"), true);
  EXPECT_TRUE(app.taskById("TASK-6").value("branch").toString().isEmpty());
}

// ── PLAT-23: a save does not freeze the UI thread ──

TEST_F(StorageSafety, ADebouncedSaveOfTenThousandTasksDoesNotBlockTheEventLoop) {
  writeRaw(statePath(), stateDoc({profileJson("a", {})}, "a"));
  AppController app;
  QVector<Task> many;
  for(int i = 0; i < 10000; ++i) {
    Task t;
    t.id = QStringLiteral("BIG-%1").arg(i);
    t.title = QStringLiteral("Task number %1 with a realistic title length").arg(i);
    t.desc = QStringLiteral("Several lines of description text.\nSecond line.");
    t.status = QStringLiteral("todo");
    t.priority = QStringLiteral("P2");
    t.statusChangedAt = QDateTime::currentDateTime();
    many.append(t);
  }
  app.tasks()->reset(many);

  // The whole cost of a save, snapshot to disk.
  app.setCrumbUser(QStringLiteral("warm"));
  app.flushSave();
  app.setCrumbUser(QStringLiteral("full"));
  QElapsedTimer full;
  full.start();
  app.flushSave();
  const qint64 fullMs = full.elapsed();

  // Now let the debounce fire on its own and watch how long the event loop
  // is ever held: only the snapshot may run on it.
  app.setCrumbUser(QStringLiteral("async"));
  QElapsedTimer window;
  window.start();
  QElapsedTimer gap;
  gap.start();
  qint64 worst = 0;
  // Long enough for the debounce plus a few full saves on this machine, so a
  // loaded runner (ASan, parallel builds) is not read as "never saved".
  // The loop stops as soon as the file has it, so a long cap costs nothing
  // on a fast machine.
  const qint64 watchMs = 10000;
  bool savedInTheWindow = false;
  while(window.elapsed() < watchMs && !savedInTheWindow) {
    QCoreApplication::processEvents(QEventLoop::AllEvents, 5);
    worst = std::max(worst, gap.restart());
    if(window.elapsed() > 300) {
      savedInTheWindow = readRaw(statePath()).contains("\"async\"");
    }
  }
  app.flushSave();
  std::cout << "[ save-ui-block ] full=" << fullMs << "ms worst-event-loop-gap=" << worst << "ms" << std::endl;
  // Below ~300 ms a shared runner's own stalls are as long as the save, so
  // the comparison says nothing; above it a UI-thread save (worst ≈ fullMs)
  // still fails the check below, slack included.
  if(fullMs < 300) {
    GTEST_SKIP() << "this machine saves too fast to tell the difference";
  }
#if defined(__SANITIZE_ADDRESS__)
  // ASan slows the snapshot on the UI thread several times over, so the
  // ratio measures the sanitizer, not the save; the plain builds check it.
  GTEST_SKIP() << "timing is not meaningful under AddressSanitizer";
#endif
  // 150 ms of slack: a shared CI runner stalls the loop on its own now and
  // then, and with a fast save (~80 ms) that noise alone broke the ratio. A
  // save still on the UI thread holds the loop for the whole fullMs.
  EXPECT_LT(worst, fullMs / 2 + 150) << "the save still runs on the UI thread";
  EXPECT_TRUE(savedInTheWindow) << "the debounced save did not run while the loop was watched";
}

// ── PLAT-17: git worktrees read refs from the common dir ──

TEST(GitWorktree, ShaAndUpstreamComeFromTheCommonDir) {
  QTemporaryDir tmp;
  const QString main = tmp.path() + "/main/.git";
  const QString wt = main + "/worktrees/feature";
  QDir().mkpath(main + "/refs/heads");
  QDir().mkpath(wt);
  const auto put = [](const QString& path, const QByteArray& bytes) {
    QFile f(path);
    ASSERT_TRUE(f.open(QIODevice::WriteOnly));
    f.write(bytes);
  };
  put(wt + "/commondir", "../..\n");
  put(wt + "/HEAD", "ref: refs/heads/feature\n");
  put(main + "/refs/heads/feature", "0123456789abcdef0123456789abcdef01234567\n");
  put(main + "/config", "[branch \"feature\"]\n\tremote = origin\n\tmerge = refs/heads/feature\n");

  const QString common = heap::git::BranchTaskMatcher::resolveCommonDir(wt);
  EXPECT_EQ(QDir(common).canonicalPath(), QDir(main).canonicalPath());
  EXPECT_EQ(heap::git::GitWatcher::readShaForBranch(common, "feature"), QStringLiteral("0123456789abcdef0123456789abcdef01234567"));
  EXPECT_EQ(heap::git::GitWatcher::upstreamForBranch(common, "feature"), QStringLiteral("origin/feature"));
  EXPECT_EQ(heap::git::BranchTaskMatcher::resolveCommonDir(main), main) << "a plain clone is its own common dir";
}

// ── PLAT-6 (2026-09-30-1): a damaged file is a banner, not a first run ──

TEST_F(StorageSafety, ADamagedFileWithNoBackupOpensAnEmptyWorkspaceUnderABanner) {
  const QByteArray damaged = stateDoc({profileJson("a", {taskJson("T-1", "todo")})}, "a").left(40);
  writeRaw(statePath(), damaged);
  {
    AppController app;
    const QStringList kept = corruptFiles();
    ASSERT_EQ(kept.size(), 1);
    EXPECT_EQ(readRaw(appDataDir() + "/" + kept.first()), damaged) << "the damaged bytes must be kept as they were";
    EXPECT_EQ(app.storageState(), QStringLiteral("damaged"));
    EXPECT_TRUE(app.storageMessage().contains(kept.first())) << app.storageMessage().toStdString();
    // Not a new install: no welcome tour, no demo board to work on in.
    EXPECT_TRUE(app.welcomeSeen());
    EXPECT_FALSE(app.demoActive());
    EXPECT_EQ(app.tasks()->rowCount(), 0);
    EXPECT_FALSE(app.statuses().isEmpty());
    app.dismissStorageNotice();
    EXPECT_EQ(app.storageState(), QStringLiteral("ok"));
    app.flushSave();
  }
  // The next launch opens the same empty workspace, not a first run either.
  AppController reopened;
  EXPECT_EQ(reopened.storageState(), QStringLiteral("ok"));
  EXPECT_TRUE(reopened.welcomeSeen());
  EXPECT_FALSE(reopened.demoActive());
  EXPECT_EQ(reopened.tasks()->rowCount(), 0);
  EXPECT_EQ(corruptFiles().size(), 1);
}

TEST_F(StorageSafety, ADamagedFileRestoredFromABackupSaysWhichOneAndStaysUp) {
  writeRaw(backupDir() + "/state-20260101-000000.json", stateDoc({profileJson("a", {taskJson("T-1", "todo")})}, "a"));
  writeRaw(statePath(), QByteArray("{ truncated"));
  AppController app;
  EXPECT_TRUE(hasTask(app, "T-1"));
  EXPECT_EQ(app.storageState(), QStringLiteral("recovered"));
  EXPECT_TRUE(app.storageMessage().contains(QStringLiteral("state-20260101-000000.json"))) << app.storageMessage().toStdString();
  ASSERT_EQ(corruptFiles().size(), 1);
  EXPECT_TRUE(app.storageMessage().contains(corruptFiles().first()));
  // An ordinary save does not take the notice down; only the user does.
  QVariantMap d = app.newTaskDraft(QStringLiteral("todo"));
  d["title"] = QStringLiteral("after");
  app.saveTask(d);
  app.flushSave();
  EXPECT_EQ(app.storageState(), QStringLiteral("recovered"));
}

// ── PLAT-9 (2026-09-30-1): a copied or imported profile gets its own task ids ──

TEST_F(StorageSafety, ADuplicatedProfileGetsFreshTaskIdsWithItsReferences) {
  QJsonObject blocker = taskJson("TASK-1", "todo");
  blocker["desc"] = QStringLiteral("see #TASK-2 and #TASK-20");
  blocker["links"] = QJsonArray{QJsonObject{{"type", "blocks"}, {"targetId", "TASK-2"}}};
  QJsonObject p = profileJson("a", {blocker, taskJson("TASK-2", "todo"), taskJson("TASK-20", "todo")});
  writeRaw(statePath(), stateDoc({p, profileJson("other", {taskJson("TASK-20", "todo")})}, "a"));
  AppController app;
  const QString copyId = app.duplicateProfile(QStringLiteral("a"), QStringLiteral("A copy"));
  ASSERT_FALSE(copyId.isEmpty());
  ASSERT_EQ(app.activeProfileId(), copyId);
  QSet<QString> ids;
  const Task* first = nullptr;
  for(const Task& t : app.tasks()->items()) {
    ids.insert(t.id);
    if(t.title == QStringLiteral("TASK-1 title")) {
      first = &t;
    }
  }
  ASSERT_EQ(ids.size(), 3);
  for(const char* shared : {"TASK-1", "TASK-2", "TASK-20"}) {
    EXPECT_FALSE(ids.contains(QString::fromLatin1(shared))) << shared << " is still shared with the original";
  }
  ASSERT_NE(first, nullptr);
  ASSERT_EQ(first->links.size(), 1);
  const QString newTwo = first->links.first().targetId;
  EXPECT_TRUE(ids.contains(newTwo)) << "the link must follow its target";
  EXPECT_TRUE(first->desc.contains(QStringLiteral("#") + newTwo)) << first->desc.toStdString();
  EXPECT_FALSE(first->desc.contains(QStringLiteral("#TASK-2 "))) << first->desc.toStdString();
  // A new task in the copy is not handed an id the copy just took either.
  EXPECT_FALSE(ids.contains(app.newTaskDraft(QStringLiteral("todo")).value("id").toString()));

  app.setActiveProfileId(QStringLiteral("a"));
  EXPECT_TRUE(hasTask(app, "TASK-1"));
  EXPECT_TRUE(hasTask(app, "TASK-2")) << "the original keeps its ids";
}

// ── PLAT-10 (2026-09-30-1): the copy has the calendar too ──

TEST_F(StorageSafety, ADuplicatedProfileCopiesItsEvents) {
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("TASK-1", "todo")})}, "a"));
  AppController app;
  CalEvent series;
  series.id = QStringLiteral("ev-series");
  series.title = QStringLiteral("standup");
  series.date = QDate(2026, 9, 28);
  series.start = 10;
  series.end = 10.25;
  series.rrule = QStringLiteral("FREQ=DAILY");
  series.taskId = QStringLiteral("TASK-1");
  series.profileId = QStringLiteral("a");
  app.events()->upsert(series);
  CalEvent moved = series;
  moved.id = QStringLiteral("ev-moved");
  moved.rrule.clear();
  moved.masterId = series.id;
  moved.originalDate = QDate(2026, 9, 29);
  moved.start = 11;
  moved.end = 11.25;
  app.events()->upsert(moved);
  CalEvent global = series;
  global.id = QStringLiteral("ev-global");
  global.title = QStringLiteral("everyone");
  global.rrule.clear();
  global.taskId.clear();
  global.profileId.clear();
  app.events()->upsert(global);

  const QString copyId = app.duplicateProfile(QStringLiteral("a"), QStringLiteral("A copy"));
  ASSERT_FALSE(copyId.isEmpty());
  QString copiedTask;
  for(const Task& t : app.tasks()->items()) {
    copiedTask = t.id;
  }
  QVector<CalEvent> copied;
  int originals = 0;
  int globals = 0;
  for(const CalEvent& e : app.events()->items()) {
    if(e.profileId == copyId) {
      copied.append(e);
    } else if(e.profileId == QStringLiteral("a")) {
      ++originals;
    } else {
      ++globals;
    }
  }
  EXPECT_EQ(originals, 2) << "the original keeps its events";
  EXPECT_EQ(globals, 1) << "a global event is not the profile's to copy";
  ASSERT_EQ(copied.size(), 2);
  const CalEvent& master = copied.at(0).rrule.isEmpty() ? copied.at(1) : copied.at(0);
  const CalEvent& instead = copied.at(0).rrule.isEmpty() ? copied.at(0) : copied.at(1);
  EXPECT_NE(master.id, series.id);
  EXPECT_NE(instead.id, moved.id);
  EXPECT_EQ(instead.masterId, master.id) << "the override must stand in for the copy's series";
  EXPECT_EQ(master.taskId, copiedTask) << "the link must follow the copied task";
  EXPECT_NE(master.taskId, QStringLiteral("TASK-1"));
  // And the export of the copy is as complete as the original's.
  const QJsonObject exported = QJsonDocument::fromJson(app.exportActiveProfileJson().toUtf8()).object();
  EXPECT_EQ(exported.value("profile").toObject().value("events").toArray().size(), 2);
}

TEST_F(StorageSafety, AnImportedProfileNeverReusesATaskIdAndItsEventsFollow) {
  writeRaw(statePath(), stateDoc({profileJson("a", {taskJson("TASK-1", "todo")})}, "a"));
  AppController app;
  QJsonObject exported = profileJson("b", {taskJson("TASK-1", "todo"), taskJson("ZED-9", "todo")});
  exported["events"] = QJsonArray{
      QJsonObject{{"id", "ev-x"}, {"title", "pairing"}, {"date", "2026-09-30"}, {"start", 10}, {"end", 11}, {"taskId", "TASK-1"}}};
  ASSERT_TRUE(app.importProfileFromJson(QString::fromUtf8(QJsonDocument(QJsonObject{{"profile", exported}}).toJson())).isEmpty());
  EXPECT_FALSE(hasTask(app, "TASK-1")) << "the import took an id profile A holds";
  EXPECT_TRUE(hasTask(app, "ZED-9")) << "an id nobody holds is kept";
  QString renamed;
  for(const Task& t : app.tasks()->items()) {
    if(t.title == QStringLiteral("TASK-1 title")) {
      renamed = t.id;
    }
  }
  ASSERT_FALSE(renamed.isEmpty());
  bool sawEvent = false;
  for(const CalEvent& e : app.events()->items()) {
    if(e.title == QStringLiteral("pairing")) {
      sawEvent = true;
      EXPECT_EQ(e.taskId, renamed);
    }
  }
  EXPECT_TRUE(sawEvent);
}

// ── PLAT-14 (2026-09-30-1): a branch named by a tracker key ──

TEST_F(StorageSafety, GitSearchChecksAllAddressesBeforeLimitingTheVisibleMatches) {
  const QTemporaryDir root;
  const QString dir = root.path() + "/repo";
  ASSERT_TRUE(QDir().mkpath(dir + "/.git/refs/heads"));
  writeRaw(dir + "/.git/HEAD", "ref: refs/heads/main\n");
  QJsonArray tasks;
  for(int n = 1200; n < 1285; ++n) {
    tasks.append(taskJson(QStringLiteral("APP-%1").arg(n), "todo"));
  }
  auto ticket = taskJson("jira-api", "todo");
  ticket["externalId"] = QStringLiteral("APP-12");
  ticket["externalProvider"] = QStringLiteral("jira");
  ticket["externalUrl"] = QStringLiteral("https://corp.invalid/office/browse/APP-12");
  tasks.append(ticket);
  writeRaw(statePath(), stateDoc({profileJson("a", tasks)}, "a"));
  AppController app;
  const QJsonObject settings{{"git", QJsonObject{{"watchedRepos", QJsonArray{dir}}, {"watchPrState", false}}}};
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  QVariantMap context;
  QObject::connect(&app, &AppController::gitContextRequested, [&](const QVariantMap& request) {
    context = request;
  });
  app.showGitContext();
  const auto token = context.value("token").toString();
  ASSERT_FALSE(token.isEmpty());
  const auto first = app.gitTaskOptions(token, dir, "app-12");
  ASSERT_EQ(first.size(), 80);
  EXPECT_EQ(first.first().toMap().value("id").toString(), QStringLiteral("jira-api"));
  EXPECT_EQ(first.first().toMap().value("exactCount").toInt(), 1);
  EXPECT_EQ(first.first().toMap().value("total").toInt(), 86);
  EXPECT_EQ(app.gitTaskOptions(token, dir, "app-12", 160).size(), 86);
  EXPECT_TRUE(app.gitTaskOptions(token, dir, "https://corp.invalid/other/browse/APP-12").isEmpty());
  const auto url = app.gitTaskOptions(token, dir, "https://corp.invalid/office/browse/APP-12?focusedId=3#notes");
  ASSERT_EQ(url.size(), 1);
  EXPECT_EQ(url.first().toMap().value("id").toString(), QStringLiteral("jira-api"));
  EXPECT_TRUE(app.taskById("jira-api").value("branch").toString().isEmpty());
}

TEST_F(StorageSafety, AmbiguousGitKeyOpensTheChooserAndPersistsOnlyTheExplicitLink) {
  const QTemporaryDir root;
  const QString dir = root.path() + "/repo";
  ASSERT_TRUE(QDir().mkpath(dir + "/.git/refs/heads"));
  writeRaw(dir + "/.git/HEAD", "ref: refs/heads/fix/PAY-11\n");
  auto a = taskJson("jira-api", "todo");
  a["externalId"] = QStringLiteral("PAY-11");
  a["externalProvider"] = QStringLiteral("jira");
  a["externalUrl"] = QStringLiteral("https://api.invalid/browse/PAY-11");
  auto b = a;
  b["id"] = QStringLiteral("jira-worker");
  b["externalUrl"] = QStringLiteral("https://worker.invalid/browse/PAY-11");
  writeRaw(statePath(), stateDoc({profileJson("a", {a, b})}, "a"));
  AppController app;
  const QJsonObject settings{{"git", QJsonObject{{"watchedRepos", QJsonArray{dir}}, {"watchPrState", false}}}};
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  ASSERT_TRUE(app.focusedTaskId().isEmpty());
  QVariantMap context;
  QString opened;
  QObject::connect(&app, &AppController::gitContextRequested, [&](const QVariantMap& request) {
    context = request;
  });
  QObject::connect(&app, &AppController::openTaskRequested, [&](const QString& id) {
    opened = id;
  });
  app.openFocusedTask();
  EXPECT_TRUE(opened.isEmpty());
  const auto token = context.value("token").toString();
  ASSERT_FALSE(token.isEmpty());
  EXPECT_EQ(app.gitTaskOptions(token, dir, {}).size(), 2);
  const auto ambiguous = app.gitTaskOptions(token, dir, "PAY-11");
  ASSERT_EQ(ambiguous.size(), 2);
  EXPECT_EQ(ambiguous.first().toMap().value("exactCount").toInt(), 2);
  const auto choices = app.gitTaskOptions(token, dir, "worker.invalid");
  ASSERT_EQ(choices.size(), 1);
  EXPECT_EQ(choices.first().toMap().value("id").toString(), QStringLiteral("jira-worker"));
  EXPECT_TRUE(app.chooseGitTask(token, dir, "jira-worker", false));
  EXPECT_FALSE(app.chooseGitTask(token, dir, "jira-api", false));
  EXPECT_EQ(opened, QStringLiteral("jira-worker"));
  ASSERT_TRUE(app.selectGitRepo(dir));
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-worker"));
  EXPECT_EQ(app.taskById("jira-worker").value("branch").toString(), QStringLiteral("fix/PAY-11"));
  EXPECT_EQ(app.taskById("jira-worker").value("status").toString(), QStringLiteral("todo"));
  EXPECT_TRUE(app.taskById("jira-api").value("branch").toString().isEmpty());

  const auto branch = QStringLiteral("fix/PAY-11");
  const auto key = heap::git::worktreeLinkKey("a", dir, branch);
  const auto taskKey = heap::git::worktreeForTaskKey("a", "jira-worker", branch);
  QSettings links(appDataDir() + QStringLiteral("/git-worktrees.ini"), QSettings::IniFormat);
  ASSERT_EQ(links.value(taskKey).toString(), dir);
  app.undo();
  EXPECT_TRUE(app.focusedTaskId().isEmpty());
  EXPECT_TRUE(app.taskById("jira-worker").value("branch").toString().isEmpty());
  EXPECT_FALSE(links.contains(taskKey));
  EXPECT_FALSE(links.contains(key));
  app.redo();
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-worker"));
  EXPECT_EQ(links.value(taskKey).toString(), dir);

  const auto choose = [&](const QString& id) {
    app.showGitContext();
    const auto pick = context.value("token").toString();
    EXPECT_EQ(app.gitTaskOptions(pick, dir, {}).size(), 2);
    return app.chooseGitTask(pick, dir, id, false);
  };
  ASSERT_TRUE(choose(QStringLiteral("jira-api")));
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-api"));
  // Both tasks now carry the same branch name. Changing just the explicit
  // checkout choice is still an action and must be undoable in its own right.
  ASSERT_TRUE(choose(QStringLiteral("jira-worker")));
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-worker"));
  EXPECT_FALSE(app.undoIsKnowledgeOnly());
  app.undo();
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-api"));
  app.redo();
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-worker"));

  // A later operation outside this history owns the path now.
  const QStringList later{QStringLiteral("unrelated"), QStringLiteral("changed")};
  links.setValue(key, later);
  links.sync();
  EXPECT_FALSE(app.undoEntry(app.undoSerialForToast()));
  EXPECT_EQ(links.value(key).toStringList(), later);
}

TEST_F(StorageSafety, ABranchNamedByATrackerKeyFindsTheMirroredTaskWithoutMovingIt) {
  QTemporaryDir repos;
  const QString dir = repos.path() + "/lux";
  QDir().mkpath(dir + "/.git/refs/heads");
  writeRaw(dir + "/.git/HEAD", "ref: refs/heads/LUX-1-skeleton\n");
  QJsonObject mirrored = taskJson("jira-LUX-1", "todo");
  mirrored["externalId"] = QStringLiteral("LUX-1");
  mirrored["externalProvider"] = QStringLiteral("jira");
  mirrored["externalUrl"] = QStringLiteral("https://x.invalid/browse/LUX-1");
  writeRaw(statePath(), stateDoc({profileJson("a", {mirrored, taskJson("APP-110", "todo")})}, "a"));
  AppController app;
  const QJsonObject settings{{"git", QJsonObject{{"watchedRepos", QJsonArray{dir}}, {"watchPrState", false}}},
                             {"tasks", QJsonObject{{"idPrefix", "APP"}}}};
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  QCoreApplication::processEvents();
  const int row = app.tasks()->indexOfId(QStringLiteral("jira-LUX-1"));
  ASSERT_GE(row, 0);
  EXPECT_EQ(app.tasks()->items().at(row).status, QStringLiteral("todo"));
  EXPECT_EQ(app.focusedTaskId(), QStringLiteral("jira-LUX-1")) << "the banner's Open must open the mirrored task";
}

// ── PLAT-15 (2026-09-30-1): unknown keys of tasks, events, people and columns ──

TEST_F(StorageSafety, UnknownKeysOfTasksEventsPeopleAndColumnsSurviveASave) {
  QJsonObject task = taskJson("T-1", "todo");
  task["futureTask"] = QJsonObject{{"n", 1}};
  QJsonObject p = profileJson("a", {task});
  p["people"] = QJsonArray{QJsonObject{{"id", "ann"}, {"name", "Ann"}, {"state", "todo"}, {"color", "#7da8d9"}, {"futurePerson", "keep"}}};
  QJsonArray statuses = defaultStatuses();
  QJsonObject todo = statuses.at(1).toObject();
  todo["futureStatus"] = true;
  statuses[1] = todo;
  p["statuses"] = statuses;
  QJsonObject root = QJsonDocument::fromJson(stateDoc({p}, "a")).object();
  root["events"] = QJsonArray{QJsonObject{
      {"id", "ev-1"}, {"title", "sync"}, {"date", "2026-09-30"}, {"start", 10}, {"end", 11}, {"profileId", "a"}, {"futureEvent", 7}}};
  writeRaw(statePath(), QJsonDocument(root).toJson());
  {
    AppController app;
    // Edit each of them through the paths the editors use.
    QVariantMap d = app.taskById(QStringLiteral("T-1"));
    d["title"] = QStringLiteral("edited");
    app.saveTask(d);
    QVariantMap person = app.personById(QStringLiteral("ann"));
    person["role"] = QStringLiteral("dev");
    app.savePerson(person);
    QVariantMap ev;
    for(const CalEvent& e : app.events()->items()) {
      if(e.id == QStringLiteral("ev-1")) {
        ev = QVariantMap{{"id", e.id}, {"title", QStringLiteral("sync 2")}, {"date", e.date}, {"start", e.start}, {"end", e.end}};
      }
    }
    ASSERT_FALSE(ev.isEmpty());
    app.saveEvent(ev);
    app.flushSave();
  }
  const QJsonObject saved = readJson(statePath());
  const QJsonObject sp = saved["profiles"].toArray().at(0).toObject();
  const QJsonObject st = sp["tasks"].toArray().at(0).toObject();
  EXPECT_EQ(st["title"].toString(), QStringLiteral("edited"));
  EXPECT_EQ(st["futureTask"].toObject()["n"].toInt(), 1);
  const QJsonObject sperson = sp["people"].toArray().at(0).toObject();
  EXPECT_EQ(sperson["role"].toString(), QStringLiteral("dev"));
  EXPECT_EQ(sperson["futurePerson"].toString(), QStringLiteral("keep"));
  EXPECT_TRUE(sp["statuses"].toArray().at(1).toObject()["futureStatus"].toBool());
  EXPECT_FALSE(sp["statuses"].toArray().at(1).toObject().contains(QLatin1String(heap::state::kStatusExtraKey)));
  const QJsonObject sev = saved["events"].toArray().at(0).toObject();
  EXPECT_EQ(sev["title"].toString(), QStringLiteral("sync 2"));
  EXPECT_EQ(sev["futureEvent"].toInt(), 7);
}

// Below kPassThroughSince an unknown key is one a later version retired. A v11
// document's keys are kept on the way to v12 (APP-244: the upgrade loses
// nothing), so the oldest schema that still drops them is the one before.
TEST_F(StorageSafety, UnknownTaskKeysOfAnOlderSchemaAreNotCarried) {
  QJsonObject task = taskJson("T-1", "todo");
  task["retiredKey"] = true;
  QJsonObject root = QJsonDocument::fromJson(stateDoc({profileJson("a", {task})}, "a")).object();
  root["schemaVersion"] = heap::state::kPassThroughSince - 1;
  writeRaw(statePath(), QJsonDocument(root).toJson());
  {
    AppController app;
    app.flushSave();
    QVariantMap d = app.taskById(QStringLiteral("T-1"));
    d["title"] = QStringLiteral("edited");
    app.saveTask(d);
    app.flushSave();
  }
  const QJsonObject st = readJson(statePath())["profiles"].toArray().at(0).toObject()["tasks"].toArray().at(0).toObject();
  EXPECT_EQ(st["title"].toString(), QStringLiteral("edited"));
  EXPECT_FALSE(st.contains(QStringLiteral("retiredKey")));
}

}  // namespace

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}

// ── PLAT-11 (audit 2026-09-30): restoring does not eat the rotational copies ──

TEST_F(StorageSafety, RestoringOneBackupAfterAnotherKeepsThemAll) {
  writeRaw(statePath(), stateDoc({profileJson("work", {taskJson("NOW-1", "todo")})}, "work"));
  // Taken in the last hour, so no rotational copy is due meanwhile: only the
  // restores themselves could push one out.
  QStringList names;
  const QDateTime now = QDateTime::currentDateTime();
  for(int i = 1; i <= 20; ++i) {
    const QString name = QStringLiteral("state-") + now.addSecs(-60L * (21 - i)).toString("yyyyMMdd-HHmmss") + QStringLiteral(".json");
    writeRaw(backupDir() + "/" + name, stateDoc({profileJson("work", {taskJson(QStringLiteral("B-%1").arg(i), "todo")})}, "work"));
    names << name;
  }

  AppController app;
  for(int i = 0; i < 4; ++i) {
    ASSERT_TRUE(app.restoreFromBackup(names.at(i)));
  }

  const QStringList left = QDir(backupDir()).entryList({"state-*.json"}, QDir::Files);
  for(const QString& name : names) {
    EXPECT_TRUE(left.contains(name)) << name.toStdString() << " was pushed out by a restore";
  }
  int preRestore = 0;
  for(const QString& name : left) {
    preRestore += name.contains(QLatin1String("prerestore")) ? 1 : 0;
  }
  EXPECT_EQ(preRestore, 4);
}

// ── PLAT-8 (audit 2026-09-30): a read-only session says so at the edit ──

TEST_F(StorageSafety, AnEditInAReadOnlySessionSaysItIsNotKept) {
  writeRaw(statePath(), stateDoc({profileJson("work", {taskJson("REAL-1", "todo")})}, "work"));
  // A backup taken while the demo was still up carries its flag.
  QJsonObject backup = QJsonDocument::fromJson(stateDoc({profileJson("work", {taskJson("OLD-1", "todo")})}, "work")).object();
  backup["settings"] = QJsonObject{{"welcomeSeen", true}, {"demoActive", true}};
  writeRaw(backupDir() + "/state-20260101-000000.json", QJsonDocument(backup).toJson());
  heap::storage::setReaderForTesting([](const QString&) {
    heap::storage::ReadResult r;
    r.kind = heap::storage::ReadResult::Unreadable;
    r.error = QStringLiteral("locked");
    return r;
  });
  AppController app;
  ASSERT_EQ(app.storageState(), QStringLiteral("unreadable"));
  EXPECT_FALSE(app.demoActive()) << "a backup shown read-only is not the demo";

  QSignalSpy toasts(&app, &AppController::toast);
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("typed while locked");
  app.saveTask(draft);
  bool said = false;
  for(const QList<QVariant>& t : toasts) {
    const QString text = t.at(0).toString();
    said = said || text.contains(QStringLiteral("read-only")) || text.contains(QStringLiteral("только для чтения"));
  }
  EXPECT_TRUE(said) << "the edit itself must say it is not saved";
}
