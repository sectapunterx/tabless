// The time machine (APP-162): retention of the hourly snapshots in history/,
// the snapshot file format, and restoring from one — whole, one profile as a
// copy, one task or note.
//
// Retention and the format are plain functions of their arguments, the clock
// included. The restore cases drive a real AppController against the
// QStandardPaths test-mode profile and judge what reached the models and disk.

#include "AppController.h"
#include "StateSerializer.h"

#include "platform/Paths.h"
#include "storage/Snapshots.h"
#include "sync/GitSyncEngine.h"

#include <QApplication>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QtEndian>
#include <QTest>

#include <gtest/gtest.h>

#include <iostream>

namespace hh = heap::history;

namespace {

// ── helpers ──

hh::SnapshotFile snap(const QDateTime& at, qint64 bytes = 1000, const QString& tag = QString()) {
  hh::SnapshotFile f;
  f.at = at;
  f.bytes = bytes;
  f.tag = tag;
  f.name = hh::fileNameFor(at, tag);
  return f;
}

QDateTime fixedNow() {
  return {QDate(2026, 10, 5), QTime(14, 30)};
}

QString appDataDir() {
  return heap::paths::dataDir();
}

QString historyDir() {
  return appDataDir() + QStringLiteral("/history");
}

void writeRaw(const QString& path, const QByteArray& bytes) {
  QDir().mkpath(QFileInfo(path).absolutePath());
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::WriteOnly));
  f.write(bytes);
}

QJsonObject taskJson(const QString& id) {
  return QJsonObject{{"id", id},
                     {"title", id + QStringLiteral(" title")},
                     {"status", "todo"},
                     {"priority", "P2"},
                     {"statusChangedAt", QDateTime::currentDateTime().toString(Qt::ISODate)}};
}

QJsonArray defaultStatuses() {
  QJsonArray a;
  for(const char* id : {"backlog", "todo", "prog", "blocked", "review", "done"}) {
    a.append(QJsonObject{{"id", id}, {"name", id}, {"color", "#888888"}});
  }
  return a;
}

QJsonObject profileJson(const QString& id, const QJsonArray& tasks, const QJsonArray& notes = {}) {
  return QJsonObject{
      {"id", id}, {"name", id.toUpper()}, {"color", "#5cc2dd"}, {"tasks", tasks}, {"statuses", defaultStatuses()}, {"notes", notes}};
}

QByteArray stateDoc(const QJsonArray& profiles, const QString& active) {
  QJsonObject root;
  root["schemaVersion"] = heap::state::kSchemaVersion;
  root["activeProfileId"] = active;
  root["profiles"] = profiles;
  root["events"] = QJsonArray();
  root["settings"] = QJsonObject{{"welcomeSeen", true}};
  return QJsonDocument(root).toJson();
}

QStringList historyFiles() {
  return QDir(historyDir()).entryList({QStringLiteral("state-*.json.z")}, QDir::Files, QDir::Name);
}

}  // namespace

// ── File names ──

TEST(TimeMachineNames, RoundTripAndRejectJunk) {
  QDateTime at;
  QString tag;
  ASSERT_TRUE(hh::parseName(hh::fileNameFor(fixedNow()), &at, &tag));
  EXPECT_EQ(at, fixedNow());
  EXPECT_TRUE(tag.isEmpty());
  ASSERT_TRUE(hh::parseName(QStringLiteral("state-20261005-1430-pre-2.json.z"), &at, &tag));
  EXPECT_EQ(tag, QStringLiteral("pre"));
  EXPECT_FALSE(hh::parseName(QStringLiteral("state-20261005-143000.json")));  // a backups/ copy
  EXPECT_FALSE(hh::parseName(QStringLiteral("state-20261399-1430.json.z")));
  EXPECT_FALSE(hh::parseName(QStringLiteral("../state-20261005-1430.json.z")));
}

TEST(TimeMachineFormat, PreGitSyncSnapshotsAreRecognizedRotatedAndNeverCountAsTheHourlyCopy) {
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto dir = tmp.filePath("history");
  const auto bytes = stateDoc({profileJson("work", {taskJson("BEFORE-1")})}, "work");
  const auto meta = hh::summarize(QJsonDocument::fromJson(bytes).object());
  const auto at = fixedNow().addDays(-60);
  const auto name = hh::write(dir, bytes, meta, at, "before-git-sync");
  const auto sameMinute = hh::write(dir, bytes, meta, at, "before-git-sync");
  EXPECT_NE(name, sameMinute);
  const auto copies = hh::list(dir);
  ASSERT_EQ(copies.size(), 2);
  for(const auto& file : copies) {
    EXPECT_EQ(file.tag, "before-git-sync");
    EXPECT_EQ(file.at, at);
    EXPECT_EQ(hh::read(dir + "/" + file.name), bytes);
  }
  EXPECT_TRUE(hh::isDue(copies, at));
  EXPECT_FALSE(hh::parseName("state-20261005-1430-before-sync.json.z"));
  EXPECT_FALSE(hh::parseName("state-20261005-1430-before-git-sync-extra.json.z"));
  EXPECT_FALSE(hh::parseName("../state-20261005-1430-before-git-sync.json.z"));
  const auto recent = hh::write(dir, bytes, meta, fixedNow());
  ASSERT_FALSE(recent.isEmpty());
  EXPECT_EQ(hh::prune(dir, fixedNow(), {}), 2);
  const auto after = hh::list(dir);
  ASSERT_EQ(after.size(), 1);
  EXPECT_EQ(after.first().name, recent);
}

TEST(TimeMachinePolicy, DefaultsAndClamps) {
  const hh::Policy d = hh::policyFrom({});
  EXPECT_EQ(d.dailyDays, 30);
  EXPECT_EQ(d.maxBytes, 200LL * 1024 * 1024);
  const hh::Policy p = hh::policyFrom({{"historyDays", 90}, {"historyMaxMb", 500}});
  EXPECT_EQ(p.dailyDays, 90);
  EXPECT_EQ(p.maxBytes, 500LL * 1024 * 1024);
  EXPECT_EQ(hh::policyFrom({{"historyDays", 100000}}).dailyDays, 365);
  EXPECT_EQ(hh::policyFrom({{"historyDays", "junk"}}).dailyDays, 30);
}

// ── When a copy is due ──

TEST(TimeMachineDue, HourlyFromTheNewestUntaggedCopy) {
  EXPECT_TRUE(hh::isDue({}, fixedNow()));
  EXPECT_FALSE(hh::isDue({snap(fixedNow().addSecs(-30LL * 60))}, fixedNow()));
  EXPECT_TRUE(hh::isDue({snap(fixedNow().addSecs(-61LL * 60))}, fixedNow()));
  // A copy dated in the future (the clock went back) does not stop copies.
  EXPECT_TRUE(hh::isDue({snap(fixedNow().addDays(1))}, fixedNow()));
  // The copy taken before a restore is not the hourly one.
  EXPECT_TRUE(hh::isDue({snap(fixedNow().addSecs(-60), 1000, QStringLiteral("pre")), snap(fixedNow().addSecs(-2LL * 3600))}, fixedNow()));
}

// ── Retention ──

TEST(TimeMachineRetention, EveryHourOfTheLastTwoDaysIsKept) {
  QVector<hh::SnapshotFile> files;
  for(int h = 0; h < 47; ++h) {
    files.append(snap(fixedNow().addSecs(-3600LL * h)));
  }
  EXPECT_TRUE(hh::pickToDelete(files, fixedNow(), hh::Policy{}).isEmpty());
}

TEST(TimeMachineRetention, TwoAutomaticCopiesInOneHourKeepTheLater) {
  const QDateTime a(fixedNow().date(), QTime(10, 5));
  const QDateTime b(fixedNow().date(), QTime(10, 50));
  const QStringList gone = hh::pickToDelete({snap(a), snap(b), snap(fixedNow())}, fixedNow(), hh::Policy{});
  EXPECT_EQ(gone, QStringList{hh::fileNameFor(a)});
}

TEST(TimeMachineRetention, ACopyBeforeARestoreIsNotThinnedOutWithinTwoDays) {
  const QDateTime a(fixedNow().date(), QTime(10, 5));
  const QDateTime b(fixedNow().date(), QTime(10, 50));
  EXPECT_TRUE(hh::pickToDelete({snap(a, 1000, QStringLiteral("pre")), snap(b), snap(fixedNow())}, fixedNow(), hh::Policy{}).isEmpty());
}

TEST(TimeMachineRetention, OlderThanTwoDaysOnePerDayTheDaysLast) {
  const QDate day = fixedNow().date().addDays(-5);
  const QDateTime morning(day, QTime(9, 0));
  const QDateTime noon(day, QTime(12, 0));
  const QDateTime evening(day, QTime(22, 0));
  const QStringList gone = hh::pickToDelete({snap(fixedNow()), snap(morning), snap(noon), snap(evening)}, fixedNow(), hh::Policy{});
  EXPECT_EQ(gone.size(), 2);
  EXPECT_TRUE(gone.contains(hh::fileNameFor(morning)));
  EXPECT_TRUE(gone.contains(hh::fileNameFor(noon)));
}

TEST(TimeMachineRetention, PastTheDailyWindowEverythingGoesButTheNewest) {
  hh::Policy p;
  p.dailyDays = 7;
  const QDateTime old1 = fixedNow().addDays(-8);
  const QDateTime old2 = fixedNow().addDays(-40);
  const QDateTime kept = fixedNow().addDays(-6);
  QStringList gone = hh::pickToDelete({snap(fixedNow()), snap(kept), snap(old1), snap(old2)}, fixedNow(), p);
  gone.sort();
  QStringList want{hh::fileNameFor(old1), hh::fileNameFor(old2)};
  want.sort();
  EXPECT_EQ(gone, want);

  // The one copy there is stays, however old: it is all the history there is.
  EXPECT_TRUE(hh::pickToDelete({snap(old2)}, fixedNow(), p).isEmpty());
}

TEST(TimeMachineRetention, TheSizeCapTakesTheOldestFirstAndNeverTheNewest) {
  hh::Policy p;
  p.maxBytes = 2500;
  const QVector<hh::SnapshotFile> files{snap(fixedNow(), 1000),
                                        snap(fixedNow().addSecs(-3600), 1000),
                                        snap(fixedNow().addSecs(-7200), 1000),
                                        snap(fixedNow().addSecs(-3LL * 3600), 1000)};
  QStringList gone = hh::pickToDelete(files, fixedNow(), p);
  gone.sort();
  QStringList want{hh::fileNameFor(fixedNow().addSecs(-7200)), hh::fileNameFor(fixedNow().addSecs(-3LL * 3600))};
  want.sort();
  EXPECT_EQ(gone, want);

  p.maxBytes = 10;  // smaller than any one copy
  EXPECT_EQ(hh::pickToDelete(files, fixedNow(), p).size(), 3) << "the newest copy stays even over the cap";
}

TEST(TimeMachineRetention, TheWayBackFromTheLastRestoreIsNeverPruned) {
  // TM-3: the copy taken before a restore is five days old, and an hourly one
  // later that day would normally stand for the day; the cap fits one copy.
  const QDate day = fixedNow().date().addDays(-5);
  const hh::SnapshotFile pre = snap(QDateTime(day, QTime(9, 0)), 1000, QStringLiteral("pre"));
  const hh::SnapshotFile olderPre = snap(QDateTime(day.addDays(-1), QTime(9, 0)), 1000, QStringLiteral("pre"));
  const QVector<hh::SnapshotFile> files{snap(fixedNow()), snap(QDateTime(day, QTime(18, 0))), pre, olderPre};
  EXPECT_FALSE(hh::pickToDelete(files, fixedNow(), hh::Policy{}).contains(pre.name));
  hh::Policy tiny;
  tiny.maxBytes = 10;
  const QStringList gone = hh::pickToDelete(files, fixedNow(), tiny);
  EXPECT_FALSE(gone.contains(pre.name)) << "not even the size cap takes it";
  EXPECT_TRUE(gone.contains(olderPre.name)) << "only the newest one is exempt";
}

// ── The file ──

TEST(TimeMachineFormat, EncodeDecodeRoundTrip) {
  const QByteArray state = stateDoc({profileJson("work", {taskJson("A-1"), taskJson("A-2")})}, "work");
  const QJsonObject summary = hh::summarize(QJsonDocument::fromJson(state).object());
  EXPECT_EQ(summary.value("tasks").toInt(), 2);
  EXPECT_EQ(summary.value("profiles").toInt(), 1);

  QByteArray back;
  QJsonObject sum;
  ASSERT_TRUE(hh::decode(hh::encode(state, summary), &back, &sum));
  EXPECT_EQ(back, state);
  EXPECT_EQ(sum, summary);
  EXPECT_FALSE(hh::decode(state, &back)) << "plain JSON is not a snapshot";
  EXPECT_FALSE(hh::decode(QByteArray("HEAPSNAP 1\n{}\nnot zlib"), &back));
}

TEST(TimeMachineFormat, DeclaredSizesCannotForceAnAllocationOrHideAnOversizedStream) {
  const QByteArray data(160000, 'x');
  QByteArray encoded = hh::encode(data, {});
  const auto start = encoded.indexOf('\n', encoded.indexOf('\n') + 1) + 1;
  ASSERT_GT(start, 0);
  QByteArray back;
  bool over = true;
  ASSERT_TRUE(hh::decode(encoded, &back, nullptr, &over));
  EXPECT_FALSE(over);
  EXPECT_EQ(back, data);
  qToBigEndian<quint32>(1, encoded.data() + start);
  EXPECT_FALSE(hh::decode(encoded, &back, nullptr, &over));
  EXPECT_FALSE(over);
  qToBigEndian<quint32>(static_cast<quint32>(hh::kMaxSnapshotBytes + 1), encoded.data() + start);
  EXPECT_FALSE(hh::decode(encoded, &back, nullptr, &over));
  EXPECT_TRUE(over);
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto path = tmp.filePath("too-large.json.z");
  writeRaw(path, encoded);
  EXPECT_TRUE(hh::read(path, nullptr, &over).isEmpty());
  EXPECT_TRUE(over);
  EXPECT_EQ(QFileInfo(path).size(), encoded.size());
}

TEST(TimeMachineFormat, NumericSuffixKeepsTheLatestPreRestoreCopyWhenManyShareAMinute) {
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  QString latest;
  for(int n = 1; n <= 10; ++n) {
    latest = hh::write(tmp.path(), QByteArray::number(n), {}, fixedNow(), "pre");
    ASSERT_FALSE(latest.isEmpty());
  }
  EXPECT_TRUE(latest.endsWith("-pre-10.json.z"));
  EXPECT_EQ(hh::list(tmp.path()).first().name, latest);
  hh::Policy p;
  p.maxBytes = 1;
  EXPECT_EQ(hh::prune(tmp.path(), fixedNow().addDays(90), p), 9);
  EXPECT_EQ(hh::read(tmp.filePath(latest)), "10");
}

TEST(TimeMachineFormat, UnreadableBackupNamesTheProductAndLeavesTheOriginalAlone) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const auto path = dir.filePath("damaged.json.z");
  QFile file(path);
  ASSERT_TRUE(file.open(QIODevice::WriteOnly));
  ASSERT_EQ(file.write("partial"), 7);
  file.close();
  QString error;
  EXPECT_TRUE(hh::read(path, &error).isEmpty());
  EXPECT_TRUE(error.contains("Tabless"));
  ASSERT_TRUE(file.open(QIODevice::ReadOnly));
  EXPECT_EQ(file.readAll(), "partial");
}

TEST(TimeMachineFormat, WriteReadAndANameTakenTwice) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const QString d = dir.path() + QStringLiteral("/history");
  const QByteArray state = stateDoc({profileJson("work", {taskJson("A-1")})}, "work");
  const QJsonObject summary = hh::summarize(QJsonDocument::fromJson(state).object());
  const QString a = hh::write(d, state, summary, fixedNow(), QStringLiteral("pre"));
  const QString b = hh::write(d, state, summary, fixedNow(), QStringLiteral("pre"));
  EXPECT_EQ(a, QStringLiteral("state-20261005-1430-pre.json.z"));
  EXPECT_EQ(b, QStringLiteral("state-20261005-1430-pre-2.json.z"));
  EXPECT_EQ(hh::read(d + "/" + b), state);
  EXPECT_EQ(hh::readSummary(d + "/" + a).value("tasks").toInt(), 1);
  EXPECT_EQ(hh::list(d).size(), 2);
}

// 10k tasks: what one hourly copy costs the save worker.
TEST(TimeMachineFormat, TenThousandTasksEncodeCost) {
  QJsonArray tasks;
  for(int i = 0; i < 10000; ++i) {
    QJsonObject t = taskJson(QStringLiteral("BENCH-%1").arg(i));
    t["description"] = QStringLiteral("Some description text that a real task would carry, line %1").arg(i);
    tasks.append(t);
  }
  const QByteArray state = stateDoc({profileJson("work", tasks)}, "work");
  const QJsonObject summary = hh::summarize(QJsonDocument::fromJson(state).object());
  QElapsedTimer t;
  t.start();
  const QByteArray file = hh::encode(state, summary);
  const qint64 ms = t.elapsed();
  std::cout << "[time machine] 10k tasks: state " << state.size() / 1024 << " KB -> snapshot " << file.size() / 1024 << " KB in " << ms
            << " ms\n";
  EXPECT_LT(file.size(), state.size() / 3);
  EXPECT_LT(ms, 2000);
}

// ── Restoring, through AppController ──

class TimeMachine : public ::testing::Test {
 protected:
  static int review(AppController& app, const QString& name) {
    QSignalSpy ready(&app, &AppController::snapshotPreviewReady);
    const int ticket = app.requestSnapshotPreview(name, {});
    if(!ticket || !ready.wait(10000) || ready.first().at(0).toInt() != ticket || !ready.first().at(2).toMap().value("ok").toBool()) {
      return 0;
    }
    return ticket;
  }

  void SetUp() override {
    ASSERT_TRUE(sandbox.isValid());
    heap::paths::setDataDir(sandbox.path());
  }

  QTemporaryDir sandbox;
};

TEST_F(TimeMachine, LocalGitMergeHasARecoveryPointThatCanBePreviewedAndRestored) {
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto remote = tmp.filePath("local.git");
  ASSERT_EQ(QProcess::execute(git, {"init", "--bare", "--template=", remote}), 0);
  Profile peer;
  peer.id = "peer";
  peer.name = "Other device";
  peer.createdAt = fixedNow();
  Task task;
  task.id = "PEER-1";
  task.title = "Other device task";
  task.status = "todo";
  peer.tasks.append(task);
  heap::sync::SyncStateBundle incoming;
  incoming.profiles.append(peer);
  const auto seed = heap::sync::runGitSync(git, remote, tmp.filePath("peer/work"), tmp.filePath("peer/base"), incoming);
  ASSERT_TRUE(seed.ok) << seed.error.toStdString();

  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("HERE-1")})}, "work"));
  AppController app;
  app.setGitSyncRemote(remote);
  app.approveGitSync(app.gitSyncStatus().value("scope").toString(), true);
  QSignalSpy changed(&app, &AppController::gitSyncChanged);
  ASSERT_TRUE(app.runPersonalGitSync().value("queued").toBool());
  while(app.gitSyncStatus().value("syncing").toBool()) {
    ASSERT_TRUE(changed.wait(20000));
  }
  const auto status = app.gitSyncStatus();
  ASSERT_TRUE(status.value("lastError").toString().isEmpty()) << status.value("lastError").toString().toStdString();
  ASSERT_EQ(app.profiles().size(), 2);
  QSignalSpy listed(&app, &AppController::snapshotListReady);
  const int listing = app.requestSnapshotList();
  EXPECT_EQ(app.requestSnapshotList(), listing);
  EXPECT_TRUE(listed.isEmpty());
  ASSERT_TRUE(listed.wait(10000));
  ASSERT_EQ(listed.first().at(0).toInt(), listing);
  const auto rows = listed.first().at(1).toList();
  QString recovery;
  for(const auto& item : rows) {
    const auto row = item.toMap();
    if(row.value("tag").toString() == "before-git-sync") {
      recovery = row.value("name").toString();
      EXPECT_EQ(row.value("profiles").toInt(), 1);
      EXPECT_EQ(row.value("tasks").toInt(), 1);
    }
  }
  ASSERT_FALSE(recovery.isEmpty());
  ASSERT_TRUE(QFileInfo::exists(historyDir() + "/" + recovery));
  QSignalSpy ready(&app, &AppController::snapshotPreviewReady);
  const auto ticket = app.requestSnapshotPreview(recovery, {});
  EXPECT_TRUE(ready.isEmpty());
  ASSERT_TRUE(ready.wait(10000));
  const auto result = ready.takeFirst();
  ASSERT_EQ(result.at(0).toInt(), ticket);
  ASSERT_TRUE(result.at(2).toMap().value("ok").toBool());
  QSignalSpy finished(&app, &AppController::snapshotRestoreFinished);
  const int restore = app.requestSnapshotRestore(recovery, ticket);
  ASSERT_GT(restore, 0);
  EXPECT_TRUE(finished.isEmpty());
  ASSERT_TRUE(finished.wait(10000));
  ASSERT_EQ(finished.first().at(0).toInt(), restore);
  ASSERT_TRUE(finished.first().at(1).toBool());
  EXPECT_EQ(app.profiles().size(), 1);
  EXPECT_EQ(app.activeProfileId(), "work");
  EXPECT_GE(app.tasks()->indexOfId("HERE-1"), 0);
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
}

TEST_F(TimeMachine, RestoringATaskOrWholeStateNeverRestartsAHistoricalTimer) {
  const auto at = QDateTime(QDate(2025, 6, 12), QTime(13, 30));
  auto historical = taskJson("WORK-10");
  historical["timerStartedAt"] = at.addSecs(-600).toString(Qt::ISODate);
  const auto bytes = stateDoc({profileJson("work", {historical})}, "work");
  auto live = taskJson("HOME-1");
  live["timerStartedAt"] = QDateTime::currentDateTime().addSecs(-150).toString(Qt::ISODate);
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {}), profileJson("home", {live})}, "home"));
  AppController app;
  const auto name = hh::write(historyDir(), bytes, hh::summarize(QJsonDocument::fromJson(bytes).object()), at);
  ASSERT_FALSE(name.isEmpty());
  ASSERT_TRUE(app.restoreSnapshotItem(name, "task", "work", "WORK-10"));
  const auto checkTask = [&]() {
    const auto row = app.tasks()->indexOfId("WORK-10");
    ASSERT_GE(row, 0);
    const auto& task = app.tasks()->items().at(row);
    EXPECT_FALSE(task.timerStartedAt.isValid());
    EXPECT_EQ(task.trackedSeconds, 600);
    EXPECT_EQ(task.local.sessions.size(), 1);
  };
  checkTask();
  app.setActiveProfileId("home");
  ASSERT_GE(app.tasks()->indexOfId("HOME-1"), 0);
  EXPECT_TRUE(app.tasks()->items().at(app.tasks()->indexOfId("HOME-1")).timerStartedAt.isValid());
  app.previewSnapshot(name);
  ASSERT_TRUE(app.restoreSnapshot(name));
  EXPECT_EQ(app.activeProfileId(), "work");
  checkTask();
  writeRaw(appDataDir() + "/backups/state-20250612-133000.json", bytes);
  ASSERT_TRUE(app.restoreFromBackup("state-20250612-133000.json"));
  checkTask();
}

TEST_F(TimeMachine, RestoringAWholeSnapshotOrBackupRequiresReviewingGitScopeAgain) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("JOB-1")})}, "work"));
  AppController app;
  app.setGitSyncRemote("git@host:me/work.git");
  app.approveGitSync(app.gitSyncStatus().value("scope").toString(), true);
  ASSERT_TRUE(app.gitSyncStatus().value("autoSync").toBool());
  const auto name = app.takeSnapshotNow("pre");
  ASSERT_FALSE(name.isEmpty());
  const auto backup = hh::read(historyDir() + "/" + name);
  ASSERT_FALSE(backup.isEmpty());
  app.previewSnapshot(name);
  ASSERT_TRUE(app.restoreSnapshot(name));
  EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
  writeRaw(appDataDir() + "/backups/state-20260301-130000.json", backup);
  ASSERT_TRUE(app.restoreFromBackup("state-20260301-130000.json"));
  EXPECT_EQ(app.gitSyncStatus().value("remote").toString(), "git@host:me/work.git");
  EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
}

TEST_F(TimeMachine, CannotDeleteAProfileWithoutThePromisedRecoveryPoint) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("JOB-1")}), profileJson("home", {})}, "work"));
  // A file instead of the history directory makes snapshot creation fail
  // even where permissions cannot be simulated by setting read-only bits.
  writeRaw(historyDir(), "not a directory");
  AppController app;
  ASSERT_EQ(app.profiles().size(), 2);
  app.deleteProfile("work");
  EXPECT_EQ(app.profiles().size(), 2);
  EXPECT_EQ(app.activeProfileId(), "work");
  EXPECT_GE(app.tasks()->indexOfId("JOB-1"), 0);
  EXPECT_TRUE(QFileInfo(historyDir()).isFile());
}

TEST_F(TimeMachine, PreviewReturnsImmediatelyAndOnlyDeliversTheNewestFilter) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {})}, "work"));
  AppController app;
  QJsonArray rows;
  for(int i = 0; i < 10000; ++i) {
    auto task = taskJson(QStringLiteral("OPS-%1").arg(i));
    task["description"] = QString(250, QLatin1Char('a'));
    rows.append(task);
  }
  const auto bytes = stateDoc({profileJson("work", rows)}, "work");
  const auto name = hh::write(historyDir(), bytes, hh::summarize(QJsonDocument::fromJson(bytes).object()), fixedNow());
  ASSERT_FALSE(name.isEmpty());
  QElapsedTimer timer;
  timer.start();
  const auto sync = app.previewSnapshot(name, "OPS-9999");
  const auto blocking = timer.elapsed();
  ASSERT_TRUE(sync.value("ok").toBool());
  QSignalSpy ready(&app, &AppController::snapshotPreviewReady);
  // Start cold. While the worker is reading, skip stale selections and
  // requests for every intermediate keystroke.
  const int release = app.requestSnapshotPreview(name, "first");
  app.releaseSnapshotPreview(release);
  const int cancelled = app.requestSnapshotPreview("still typing", {});
  app.releaseSnapshotPreview(cancelled);
  timer.restart();
  app.requestSnapshotPreview(name, {});
  app.requestSnapshotPreview("obsolete", {});
  const auto ticket = app.requestSnapshotPreview(name, "OPS-9999");
  const auto returned = timer.elapsed();
  EXPECT_TRUE(ready.isEmpty());
  ASSERT_TRUE(ready.wait(30000));
  ASSERT_EQ(ready.size(), 1);
  const auto reply = ready.takeFirst();
  EXPECT_EQ(reply.at(0).toInt(), ticket);
  EXPECT_EQ(reply.at(1).toString(), name);
  const auto data = reply.at(2).toMap();
  ASSERT_TRUE(data.value("ok").toBool());
  EXPECT_EQ(data.value("matches").toInt(), 1);
  EXPECT_EQ(data.value("totals").toMap().value("tasksRemoved").toInt(), 10000);
  EXPECT_EQ(data.value("missing").toList(), sync.value("missing").toList());
  std::cout << "[time machine] 10k cards: synchronous preview " << blocking << " ms, dispatch " << returned << " ms, ready "
            << timer.elapsed() << " ms\n";
  app.releaseSnapshotPreview(ticket);

  const auto t = app.requestSnapshotPreview("../state.json", {});
  ASSERT_TRUE(ready.wait(5000));
  const auto invalid = ready.takeFirst();
  EXPECT_EQ(invalid.at(0).toInt(), t);
  EXPECT_FALSE(invalid.at(2).toMap().value("ok").toBool());
  EXPECT_FALSE(invalid.at(2).toMap().value("error").toString().isEmpty());
}

TEST_F(TimeMachine, OnlyStartupRecoveryCanRestoreWithoutReviewAndKeepsTheDamagedOriginal) {
  const auto old = stateDoc({profileJson("work", {taskJson("DATA-1")})}, "work");
  const auto name =
      hh::write(historyDir(), old, hh::summarize(QJsonDocument::fromJson(old).object()), QDateTime::currentDateTime().addDays(-1));
  ASSERT_FALSE(name.isEmpty());
  writeRaw(appDataDir() + "/state.json", "{broken");
  AppController app;
  ASSERT_EQ(app.storageState(), "damaged");
  QSignalSpy finished(&app, &AppController::snapshotRestoreFinished);
  const int ticket = app.requestSnapshotRestore(name, 0);
  ASSERT_GT(ticket, 0);
  EXPECT_TRUE(finished.isEmpty());
  ASSERT_TRUE(finished.wait(10000));
  EXPECT_EQ(finished.first().at(0).toInt(), ticket);
  ASSERT_TRUE(finished.first().at(1).toBool());
  EXPECT_EQ(app.storageState(), "ok");
  EXPECT_GE(app.tasks()->indexOfId("DATA-1"), 0);
  EXPECT_EQ(app.requestSnapshotRestore(name, 0), 0);
  EXPECT_FALSE(QDir(appDataDir()).entryList({"state.corrupt-*.json"}, QDir::Files).isEmpty());
}

TEST_F(TimeMachine, RestoreRequiresTheReviewedVersionAndRejectsLateEditsOrProfileChanges) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("A")}), profileJson("home", {taskJson("B")})}, "work"));
  AppController app;
  const auto name = app.takeSnapshotNow("profile");
  ASSERT_FALSE(name.isEmpty());
  app.setTaskPriority("A", "P1");
  QSignalSpy finished(&app, &AppController::snapshotRestoreFinished);
  const auto preview = review(app, name);
  ASSERT_GT(preview, 0);
  EXPECT_EQ(app.requestSnapshotRestore(name, 0), 0);
  EXPECT_EQ(app.requestSnapshotRestore(name, preview + 1), 0);
  EXPECT_EQ(app.requestSnapshotRestore("../" + name, preview), 0);
  const auto first = app.requestSnapshotRestore(name, preview);
  ASSERT_GT(first, 0);
  EXPECT_EQ(app.requestSnapshotRestore(name, preview), 0);
  EXPECT_FALSE(app.restoreSnapshotItem(name, "task", "work", "A"));
  // The worker is done, but the queued UI commit must still notice an edit.
  app.flushSave();
  EXPECT_TRUE(finished.isEmpty());
  app.setTaskPriority("A", "P0");
  ASSERT_TRUE(finished.wait(5000));
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");

  const auto next = review(app, name);
  ASSERT_GT(next, 0);
  ASSERT_GT(app.requestSnapshotRestore(name, next), 0);
  app.setActiveProfileId("home");
  app.flushSave();  // superseding generation, whether or not the first job ran
  ASSERT_TRUE(finished.wait(5000));
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  EXPECT_EQ(app.activeProfileId(), "home");
  EXPECT_GE(app.tasks()->indexOfId("B"), 0);
  EXPECT_EQ(app.requestSnapshotRestore(name, next), 0);
  app.setActiveProfileId("work");
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");
}

TEST_F(TimeMachine, CancelExitAndADeletedSafetyCopyNeverInstallAnAlreadyPreparedSnapshot) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("A")})}, "work"));
  AppController app;
  const auto name = app.takeSnapshotNow("profile");
  app.setTaskPriority("A", "P0");
  const auto preview = review(app, name);
  ASSERT_GT(preview, 0);
  QSignalSpy finished(&app, &AppController::snapshotRestoreFinished);
  const auto first = app.requestSnapshotRestore(name, preview);
  ASSERT_GT(first, 0);
  app.flushSave();
  app.cancelSnapshotRestore(first + 1);
  EXPECT_TRUE(finished.isEmpty());
  app.cancelSnapshotRestore(first);
  ASSERT_EQ(finished.size(), 1);
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  ASSERT_GT(app.requestSnapshotRestore(name, preview), 0);
  app.flushSave();
  const auto files = hh::list(historyDir());
  int removed = 0;
  for(const auto& file : files) {
    if(file.tag == "pre" && QFile::remove(historyDir() + "/" + file.name)) {
      ++removed;
    }
  }
  ASSERT_GT(removed, 0);
  ASSERT_TRUE(finished.wait(5000));
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");

  ASSERT_GT(app.requestSnapshotRestore(name, preview), 0);
  QSignalSpy exits(&app, &AppController::exitPrepared);
  app.prepareExit(false);
  if(exits.isEmpty()) {
    ASSERT_TRUE(exits.wait(5000));
  }
  QCoreApplication::processEvents();
  ASSERT_EQ(finished.size(), 1);
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");
}

TEST_F(TimeMachine, SaveFailureAndAReplacedSnapshotAbortBeforeInstallation) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("A")})}, "work"));
  AppController app;
  const auto name = app.takeSnapshotNow("profile");
  app.setTaskPriority("A", "P0");
  const auto preview = review(app, name);
  ASSERT_GT(preview, 0);
  QSignalSpy finished(&app, &AppController::snapshotRestoreFinished);
  ASSERT_GT(app.requestSnapshotRestore(name, preview), 0);
  app.flushSave();
  writeRaw(historyDir() + "/" + name, "changed");
  ASSERT_TRUE(finished.wait(5000));
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");
  const auto other = app.takeSnapshotNow("profile");
  app.setTaskPriority("A", "P1");
  const auto second = review(app, other);
  ASSERT_GT(second, 0);
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  const auto ticket = app.requestSnapshotRestore(other, second);
  app.flushSave();
  AppController::setStateWriterForTesting({});
  ASSERT_GT(ticket, 0);
  ASSERT_TRUE(finished.wait(5000));
  EXPECT_FALSE(finished.takeFirst().at(1).toBool());
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P1");
  EXPECT_EQ(app.storageState(), "writeFailed");
}

TEST_F(TimeMachine, ANewerEditAfterPreviewBlocksOnlyTheAffectedRestores) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("A"), taskJson("B")})}, "work"));
  AppController app;
  const auto name = app.takeSnapshotNow("pre");
  ASSERT_FALSE(name.isEmpty());
  app.setTaskPriority("A", "P1");
  app.setTaskPriority("B", "P1");
  ASSERT_TRUE(app.previewSnapshot(name).value("ok").toBool());
  app.setTaskPriority("A", "P0");
  EXPECT_FALSE(app.restoreSnapshot(name));
  EXPECT_FALSE(app.restoreSnapshotItem(name, "task", "work", "A"));
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");
  EXPECT_TRUE(app.restoreSnapshotItem(name, "task", "work", "B"));
  EXPECT_EQ(app.taskById("B").value("priority").toString(), "P2");
  EXPECT_EQ(app.taskById("A").value("priority").toString(), "P0");
}

TEST_F(TimeMachine, ASaveTakesACopyOnceAnHour) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work"));
  AppController app;
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("first");
  app.saveTask(draft);
  app.flushSave();
  ASSERT_EQ(historyFiles().size(), 1);
  EXPECT_EQ(app.listSnapshots().size(), 1);
  EXPECT_GE(app.listSnapshots().first().toMap().value("tasks").toInt(), 2);

  draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("second");
  app.saveTask(draft);
  app.flushSave();
  EXPECT_EQ(historyFiles().size(), 1) << "not an hour yet";

  // The copy is two hours old now.
  const QString old = historyFiles().first();
  const QString aged = hh::fileNameFor(QDateTime::currentDateTime().addSecs(-2LL * 3600));
  ASSERT_TRUE(QFile::rename(historyDir() + "/" + old, historyDir() + "/" + aged));
  draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("third");
  app.saveTask(draft);
  app.flushSave();
  EXPECT_EQ(historyFiles().size(), 2);
}

TEST_F(TimeMachine, PreviewIncludesContactsAndGlobalMeetingsAndEitherCanBeRestoredAlone) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work"));
  AppController app;
  Person peer;
  peer.id = "paul";
  peer.name = "Paul";
  peer.question = "Was the migration applied?";
  peer.state = "todo";
  peer.color = QColor("#6699aa");
  app.people()->upsert(peer);
  CalEvent review;
  review.id = "meeting";
  review.date = QDate(2026, 12, 14);
  review.start = 11;
  review.end = 12;
  review.type = "sync";
  review.title = "Migration";
  app.events()->upsert(review);
  const QString name = app.takeSnapshotNow("pre");
  ASSERT_FALSE(name.isEmpty());
  peer.question = "New question";
  app.people()->upsert(peer);
  review.title = "Moved review";
  app.events()->upsert(review);
  const auto added = app.newTaskDraft("todo");
  QVariantMap draft = added;
  draft["title"] = "New after snapshot";
  ASSERT_TRUE(app.saveTask(draft));
  const auto preview = app.previewSnapshot(name);
  ASSERT_TRUE(preview.value("ok").toBool());
  const auto totals = preview.value("totals").toMap();
  EXPECT_EQ(totals.value("peopleChanged").toInt(), 1);
  EXPECT_EQ(totals.value("eventsChanged").toInt(), 1);
  EXPECT_EQ(totals.value("tasksAdded").toInt(), 1);
  EXPECT_EQ(preview.value("nowOnly").toList().size(), 1);
  const auto filtered = app.previewSnapshot(name, "paul");
  ASSERT_EQ(filtered.value("changed").toList().size(), 1);
  EXPECT_EQ(filtered.value("changed").toList().first().toMap().value("kind").toString(), "person");
  EXPECT_EQ(filtered.value("totals"), preview.value("totals"));
  ASSERT_TRUE(app.restoreSnapshotItem(name, "person", "work", "paul"));
  EXPECT_EQ(app.people()->items().first().question, "Was the migration applied?");
  EXPECT_EQ(app.events()->items().first().title, "Moved review");
  ASSERT_TRUE(app.restoreSnapshotItem(name, "event", "", "meeting"));
  EXPECT_EQ(app.events()->items().first().title, "Migration");
  app.undo();
  EXPECT_EQ(app.events()->items().first().title, "Moved review");
  app.events()->removeById(review.id);
  EXPECT_EQ(app.previewSnapshot(name).value("totals").toMap().value("eventsRemoved").toInt(), 1);
}

TEST_F(TimeMachine, ReplacedSnapshotIsNotTheVersionIReviewed) {
  const QByteArray first = stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work");
  const QByteArray other = stateDoc({profileJson("work", {taskJson("WORK-9")})}, "work");
  writeRaw(appDataDir() + "/state.json", first);
  AppController app;
  const QString name = app.takeSnapshotNow("pre");
  ASSERT_TRUE(app.previewSnapshot(name).value("ok").toBool());
  writeRaw(historyDir() + "/" + name, hh::encode(other, hh::summarize(QJsonDocument::fromJson(other).object())));
  EXPECT_FALSE(app.restoreSnapshot(name));
  EXPECT_GE(app.tasks()->indexOfId("WORK-1"), 0);
  EXPECT_LT(app.tasks()->indexOfId("WORK-9"), 0);
}

TEST_F(TimeMachine, ADeletedTaskComesBackAndUndoTakesItAgain) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1"), taskJson("WORK-2")})}, "work"));
  AppController app;
  const QString name = app.takeSnapshotNow(QString());
  ASSERT_FALSE(name.isEmpty());

  app.deleteTask(QStringLiteral("WORK-2"));
  ASSERT_LT(app.tasks()->indexOfId(QStringLiteral("WORK-2")), 0);

  const QVariantMap preview = app.previewSnapshot(name);
  ASSERT_TRUE(preview.value("ok").toBool()) << preview.value("error").toString().toStdString();
  const QVariantList missing = preview.value("missing").toList();
  ASSERT_EQ(missing.size(), 1);
  EXPECT_EQ(missing.first().toMap().value("id").toString(), QStringLiteral("WORK-2"));
  EXPECT_EQ(preview.value("totals").toMap().value("tasksRemoved").toInt(), 1);

  ASSERT_TRUE(app.restoreSnapshotItem(name, QStringLiteral("task"), QStringLiteral("work"), QStringLiteral("WORK-2")));
  EXPECT_GE(app.tasks()->indexOfId(QStringLiteral("WORK-2")), 0);
  EXPECT_TRUE(app.previewSnapshot(name).value("missing").toList().isEmpty());

  app.undo();
  EXPECT_LT(app.tasks()->indexOfId(QStringLiteral("WORK-2")), 0) << "restoring one item is undoable";
}

TEST_F(TimeMachine, AnEditedTaskGoesBackToTheSnapshotVersion) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work"));
  AppController app;
  const QString name = app.takeSnapshotNow(QString());
  QVariantMap t = app.taskById(QStringLiteral("WORK-1"));
  t["title"] = QStringLiteral("renamed");
  app.saveTask(t);
  ASSERT_EQ(app.taskById(QStringLiteral("WORK-1")).value("title").toString(), QStringLiteral("renamed"));

  const QVariantList changed = app.previewSnapshot(name).value("changed").toList();
  ASSERT_EQ(changed.size(), 1);
  ASSERT_TRUE(app.restoreSnapshotItem(name, QStringLiteral("task"), QStringLiteral("work"), QStringLiteral("WORK-1")));
  EXPECT_EQ(app.taskById(QStringLiteral("WORK-1")).value("title").toString(), QStringLiteral("WORK-1 title"));
}

TEST_F(TimeMachine, ARankTheLoadSpreadIsNotAChange) {
  // No ranks in the file: loading spreads the ties, so the live tasks carry
  // ranks the snapshot does not. That is not an edit to offer to roll back.
  const QByteArray doc = stateDoc({profileJson("work", {taskJson("WORK-1"), taskJson("WORK-2")})}, "work");
  writeRaw(appDataDir() + "/state.json", doc);
  const QString name =
      hh::write(historyDir(), doc, hh::summarize(QJsonDocument::fromJson(doc).object()), QDateTime::currentDateTime().addSecs(-2LL * 3600));
  ASSERT_FALSE(name.isEmpty());
  AppController app;
  const QVariantMap preview = app.previewSnapshot(name);
  ASSERT_TRUE(preview.value("ok").toBool());
  EXPECT_TRUE(preview.value("changed").toList().isEmpty());
  EXPECT_TRUE(preview.value("missing").toList().isEmpty());
}

TEST_F(TimeMachine, ADeletedNoteComesBack) {
  const QJsonArray notes{QJsonObject{{"id", "n-1"}, {"title", "Plan"}, {"body", "# Plan\n\nkeep this"}},
                         QJsonObject{{"id", "n-2"}, {"title", "Other"}, {"body", "# Other"}}};
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1")}, notes)}, "work"));
  AppController app;
  const QString name = app.takeSnapshotNow(QString());
  app.deleteNote(QStringLiteral("n-1"));
  ASSERT_TRUE(app.noteBody(QStringLiteral("n-1")).isEmpty());
  ASSERT_TRUE(app.restoreSnapshotItem(name, QStringLiteral("note"), QStringLiteral("work"), QStringLiteral("n-1")));
  EXPECT_EQ(app.noteBody(QStringLiteral("n-1")), QStringLiteral("# Plan\n\nkeep this"));
}

TEST_F(TimeMachine, RolledBackMarkdownSurvivesWatchResumeUndoReimportAndBackupRestore) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {}), profileJson("home", {})}, "work"));
  const QTemporaryDir vault;
  ASSERT_TRUE(vault.isValid());
  const QUrl folder = QUrl::fromLocalFile(vault.path());
  const QString path = vault.filePath("Incident.md");
  writeRaw(path, "old notes");
  AppController app;
  app.importNotesFolder(folder);
  const QString id = app.activeNoteId();
  ASSERT_FALSE(id.isEmpty());
  const QString snapshot = app.takeSnapshotNow("pre");
  ASSERT_FALSE(snapshot.isEmpty());
  const auto review = [&app, &id](const QString& action, const QString& token = {}) -> QString {
    QSignalSpy ready(&app, &AppController::vaultFileReady);
    auto request = app.requestVaultFile(id, action, token);
    if(request.isEmpty() || (!ready.count() && !ready.wait(10000))) {
      ADD_FAILURE() << "no response to " << action.toStdString();
      return {};
    }
    return request;
  };
  review("watch", review("inspect"));
  ASSERT_TRUE(app.vaultFileInfo(id).value("watching").toBool());
  writeRaw(path, "on disk");
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app.noteBody(id) == "on disk";
      },
      10000));
  const auto base = app.notes()->items().at(app.notes()->indexOfId(id)).vaultHash;
  ASSERT_FALSE(base.isEmpty());
  app.undo();
  EXPECT_EQ(app.noteBody(id), "old notes");
  EXPECT_EQ(app.previewNotesFolder(folder).value("kept").toInt(), 1);
  app.redo();
  EXPECT_EQ(app.noteBody(id), "on disk");
  ASSERT_TRUE(app.restoreSnapshotItem(snapshot, "note", "work", id));
  app.setActiveProfileId("home");
  QCoreApplication::processEvents();
  app.setActiveProfileId("work");
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app.vaultFileInfo(id).value("status").toString() == "local";
      },
      10000));
  EXPECT_EQ(app.noteBody(id), "old notes");
  app.stopVaultWatch(id);
  const auto check = [&]() {
    const int row = app.notes()->indexOfId(id);
    ASSERT_GE(row, 0);
    EXPECT_EQ(app.noteBody(id), "old notes");
    EXPECT_EQ(app.notes()->items().at(row).vaultHash, base);
    EXPECT_EQ(app.importNotesFolder(folder).value("kept").toInt(), 1);
    EXPECT_EQ(app.noteBody(id), "old notes");
    QFile file(path);
    ASSERT_TRUE(file.open(QIODevice::ReadOnly));
    EXPECT_EQ(file.readAll(), "on disk");
  };
  check();
  app.previewSnapshot(snapshot);
  ASSERT_TRUE(app.restoreSnapshot(snapshot));
  check();
  writeRaw(appDataDir() + "/backups/state-20260301-130000.json", hh::read(historyDir() + "/" + snapshot));
  ASSERT_TRUE(app.restoreFromBackup("state-20260301-130000.json"));
  check();
}

TEST_F(TimeMachine, ARecoveredNoteWithoutALiveFileBaselineRequiresReview) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {})}, "work"));
  const QTemporaryDir vault;
  ASSERT_TRUE(vault.isValid());
  const QUrl folder = QUrl::fromLocalFile(vault.path());
  writeRaw(vault.filePath("Incident.md"), "old notes");
  AppController app;
  app.importNotesFolder(folder);
  const auto id = app.activeNoteId();
  const auto snapshot = app.takeSnapshotNow("pre");
  app.deleteNote(id);
  writeRaw(vault.filePath("Incident.md"), "on disk");
  ASSERT_TRUE(app.restoreSnapshotItem(snapshot, "note", "work", id));
  EXPECT_EQ(app.previewNotesFolder(folder).value("conflicts").toInt(), 1);
  EXPECT_EQ(app.noteBody(id), "old notes");
}

TEST_F(TimeMachine, RestoringOneRenamedNoteRepairsExistingLinksInTheSameUndoStep) {
  const QJsonArray notes{QJsonObject{{"id", "n"}, {"title", "Spec"}, {"body", "# Spec\n[[Plan|old text]]"}},
                         QJsonObject{{"id", "journal"}, {"title", "Journal"}, {"body", "[[Spec#API|read it]]"}}};
  auto ticket = taskJson("WORK-1");
  ticket["desc"] = "Read [[Spec]]";
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {ticket}, notes)}, "work"));
  AppController app;
  app.setActiveNoteId("journal");
  const auto page = app.newDocPage("Team");
  app.setDocPageBody(page, "See [[Spec]]");
  const auto snapshot = app.takeSnapshotNow("pre");
  ASSERT_FALSE(snapshot.isEmpty());
  ASSERT_TRUE(app.renameNote("n", "Plan"));
  EXPECT_EQ(app.notesState(), "[[Plan#API|read it]]");
  ASSERT_TRUE(app.restoreSnapshotItem(snapshot, "note", "work", "n"));
  EXPECT_EQ(app.noteBody("n"), "# Spec\n[[Plan|old text]]");
  EXPECT_EQ(app.notesState(), "[[Spec#API|read it]]");
  EXPECT_EQ(app.taskById("WORK-1").value("desc").toString(), "Read [[Spec]]");
  EXPECT_EQ(app.docPageBody(page), "See [[Spec]]");
  app.undo();
  EXPECT_EQ(app.notesState(), "[[Plan#API|read it]]");
  EXPECT_EQ(app.taskById("WORK-1").value("desc").toString(), "Read [[Plan]]");
  EXPECT_EQ(app.docPageBody(page), "See [[Plan]]");
}

TEST_F(TimeMachine, AProfileComesBackAsACopyBesideTheLiveOne) {
  writeRaw(appDataDir() + "/state.json",
           stateDoc({profileJson("work", {taskJson("WORK-1"), taskJson("WORK-2")}), profileJson("home", {taskJson("HOME-1")})}, "work"));
  AppController app;
  const QString name = app.takeSnapshotNow(QString());
  app.deleteTask(QStringLiteral("WORK-1"));

  const QString id = app.restoreSnapshotProfile(name, QStringLiteral("work"));
  ASSERT_FALSE(id.isEmpty());
  EXPECT_NE(id, QStringLiteral("work"));
  const QVariantMap copy = app.profileById(id);
  const QString copyName = copy.value("name").toString();
  EXPECT_TRUE(copyName.startsWith(QStringLiteral("WORK ("))) << copyName.toStdString();
  EXPECT_EQ(app.profiles().size(), 3);
  EXPECT_EQ(app.activeProfileId(), QStringLiteral("work")) << "the live profile stays in front";

  // Its tasks are new tasks: WORK-2 is still live, so the copy's gets a fresh id.
  app.setActiveProfileId(id);
  EXPECT_EQ(app.tasks()->rowCount(), 2);
  EXPECT_GE(app.tasks()->indexOfId(QStringLiteral("WORK-1")), 0) << "an id nobody holds any more is kept";
  EXPECT_LT(app.tasks()->indexOfId(QStringLiteral("WORK-2")), 0) << "an id the live profile holds is reissued";
}

TEST_F(TimeMachine, RestoringEverythingIsItselfRestorable) {
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work"));
  AppController app;
  const QString name = app.takeSnapshotNow(QString());
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("made after the snapshot");
  const QString added = draft.value("id").toString();
  ASSERT_TRUE(app.saveTask(draft));
  ASSERT_GE(app.tasks()->indexOfId(added), 0);

  ASSERT_TRUE(app.restoreSnapshot(name));
  EXPECT_LT(app.tasks()->indexOfId(added), 0);

  QString pre;
  for(const QVariant& v : app.listSnapshots()) {
    if(v.toMap().value("tag").toString() == QLatin1String("pre")) {
      pre = v.toMap().value("name").toString();
    }
  }
  ASSERT_FALSE(pre.isEmpty()) << "the replaced state is in history";
  ASSERT_TRUE(app.restoreSnapshot(pre));
  EXPECT_GE(app.tasks()->indexOfId(added), 0);
}

TEST_F(TimeMachine, RestoringEverythingKeepsTheSettingsAndTheHistoryTheyKeep) {
  // TM-3: the snapshot was taken under the default 30-day retention; the user
  // has since asked for 90 days. Restoring the data must not restore that.
  QJsonObject root = QJsonDocument::fromJson(stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work")).object();
  // A real file has app settings of its own, just not the retention ones.
  QJsonObject settings = root.value("settings").toObject();
  settings["theme"] = QStringLiteral("dark");
  settings["app"] = QJsonObject{{"notifications", QJsonObject{{"enabled", true}}}};
  root["settings"] = settings;
  const QByteArray then = QJsonDocument(root).toJson();
  const QString name = hh::write(historyDir(), then, hh::summarize(root), QDateTime::currentDateTime().addSecs(-2LL * 3600));
  ASSERT_FALSE(name.isEmpty());
  // Copies the 90-day policy keeps and the 30-day one would not.
  const QString old47 = hh::write(historyDir(), then, hh::summarize(root), QDateTime::currentDateTime().addDays(-47));
  const QString old60 = hh::write(historyDir(), then, hh::summarize(root), QDateTime::currentDateTime().addDays(-60));
  settings["theme"] = QStringLiteral("light");
  settings["app"] = QJsonObject{{"data", QJsonObject{{"historyDays", 90}, {"historyMaxMb", 500}}}};
  root["settings"] = settings;
  writeRaw(appDataDir() + "/state.json", QJsonDocument(root).toJson());

  AppController app;
  ASSERT_TRUE(app.restoreSnapshot(name));
  const QJsonObject appSettings = QJsonDocument::fromJson(app.appSettingsJson().toUtf8()).object();
  EXPECT_EQ(appSettings.value("data").toObject().value("historyDays").toInt(), 90) << "retention is not part of the data";
  EXPECT_EQ(app.theme(), QStringLiteral("light")) << "neither are the other settings";

  // An hour on, the next save is due an hourly copy and prunes by the policy
  // in force. (The save before the restore took this hour's copy.)
  for(const QString& f : historyFiles()) {
    QDateTime at;
    QString tag;
    if(hh::parseName(f, &at, &tag) && tag.isEmpty() && at.secsTo(QDateTime::currentDateTime()) < 3600) {
      ASSERT_TRUE(QFile::rename(historyDir() + "/" + f, historyDir() + "/" + hh::fileNameFor(at.addSecs(-90LL * 60))));
    }
  }
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft["title"] = QStringLiteral("after the restore");
  ASSERT_TRUE(app.saveTask(draft));
  app.flushSave();
  const QStringList files = historyFiles();
  EXPECT_TRUE(files.contains(old47)) << files.join(' ').toStdString();
  EXPECT_TRUE(files.contains(old60)) << files.join(' ').toStdString();
}

TEST_F(TimeMachine, RestoringEverythingNeverHandsATaskIdOutTwice) {
  // TM-2: a task made after the snapshot is gone after the restore, but its id
  // is still in the "before restore" copy. A new task must not take it.
  writeRaw(appDataDir() + "/state.json", stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work"));
  QString added;
  {
    AppController app;
    const QString name = app.takeSnapshotNow(QString());
    QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
    draft["title"] = QStringLiteral("made after the snapshot");
    added = draft.value("id").toString();
    ASSERT_TRUE(app.saveTask(draft));

    ASSERT_TRUE(app.restoreSnapshot(name));
    ASSERT_LT(app.tasks()->indexOfId(added), 0);
    EXPECT_NE(app.newTaskDraft(QStringLiteral("todo")).value("id").toString(), added);
    app.flushSave();
  }
  // And the counter reached the disk: a restart does not hand it out either.
  AppController again;
  EXPECT_NE(again.newTaskDraft(QStringLiteral("todo")).value("id").toString(), added);
}

TEST_F(TimeMachine, RestoringABackupNeverHandsATaskIdOutTwice) {
  // The same as TM-2 for Settings → Data → backups: the backup's counter is
  // older than the ids the replaced state handed out.
  const QByteArray before = stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work");
  writeRaw(appDataDir() + "/state.json", before);
  writeRaw(appDataDir() + "/backups/state-20260101-000000.json", before);
  QString added;
  {
    AppController app;
    QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
    draft["title"] = QStringLiteral("made after the backup");
    added = draft.value("id").toString();
    ASSERT_TRUE(app.saveTask(draft));

    ASSERT_TRUE(app.restoreFromBackup(QStringLiteral("state-20260101-000000.json")));
    ASSERT_LT(app.tasks()->indexOfId(added), 0);
    EXPECT_NE(app.newTaskDraft(QStringLiteral("todo")).value("id").toString(), added);
    app.flushSave();
  }
  AppController again;
  EXPECT_NE(again.newTaskDraft(QStringLiteral("todo")).value("id").toString(), added);
}

TEST_F(TimeMachine, AProfileCopysOverridesFollowItsOwnSeries) {
  // TM-1: an edited occurrence of a recurring event, copied with its profile,
  // must stand in for the copy's series. Left on the live one's, it hid the
  // live profile's own override for that day.
  QJsonObject root = QJsonDocument::fromJson(stateDoc({profileJson("work", {taskJson("WORK-1")})}, "work")).object();
  root["events"] = QJsonArray{QJsonObject{{"id", "ev-series"},
                                          {"title", "weekly sync"},
                                          {"date", "2026-10-07"},
                                          {"start", 10},
                                          {"end", 11},
                                          {"rrule", "FREQ=WEEKLY"},
                                          {"profileId", "work"}},
                              QJsonObject{{"id", "ev-moved"},
                                          {"title", "moved sync"},
                                          {"date", "2026-10-14"},
                                          {"start", 10},
                                          {"end", 11},
                                          {"masterId", "ev-series"},
                                          {"originalDate", "2026-10-14"},
                                          {"profileId", "work"}}};
  writeRaw(appDataDir() + "/state.json", QJsonDocument(root).toJson());
  AppController app;
  const QString name = app.takeSnapshotNow(QString());
  const QString copyId = app.restoreSnapshotProfile(name, QStringLiteral("work"));
  ASSERT_FALSE(copyId.isEmpty());

  QVector<CalEvent> copied;
  for(const CalEvent& e : app.events()->items()) {
    if(e.profileId == copyId) {
      copied.append(e);
    } else if(e.id == QLatin1String("ev-moved")) {
      EXPECT_EQ(e.masterId, QStringLiteral("ev-series")) << "the live override is untouched";
    }
  }
  ASSERT_EQ(copied.size(), 2);
  const CalEvent& series = copied.at(0).rrule.isEmpty() ? copied.at(1) : copied.at(0);
  const CalEvent& moved = copied.at(0).rrule.isEmpty() ? copied.at(0) : copied.at(1);
  EXPECT_NE(series.id, QStringLiteral("ev-series"));
  EXPECT_NE(moved.id, QStringLiteral("ev-moved"));
  EXPECT_EQ(moved.masterId, series.id) << "the copy's override must stand in for the copy's series";
}

TEST_F(TimeMachine, ANameWithAPathIsRefused) {
  AppController app;
  const QVariantMap preview = app.previewSnapshot(QStringLiteral("../state.json"));
  EXPECT_FALSE(preview.value("ok").toBool());
  EXPECT_FALSE(app.restoreSnapshot(QStringLiteral("..\\state-20261005-1430.json.z")));
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  const QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
