// First-run onboarding state on AppController (HEAP-51).
//
// Covers the persisted welcomeSeen / demoActive flags and startFresh():
//   - a fresh install shows the welcome and flags the demo,
//   - markWelcomeSeen / dismissDemo persist across restarts,
//   - startFresh clears the active profile's demo content.
//
// Headless via offscreen QPA + AppDataLocation test mode.

#include "AppController.h"
#include "Models.h"
#include "SampleData.h"
#include "StateSerializer.h"

#include "cli/CliCore.h"
#include "platform/Paths.h"
#include "platform/SingleInstance.h"
#include "storage/LocalReset.h"

#include <QApplication>
#include <QDate>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <QUuid>
#include <QVector>

#include <gtest/gtest.h>

#include <filesystem>

namespace {

Task makeTask(const QString& id) {
  Task t;
  t.id = id;
  t.title = id;
  t.priority = QStringLiteral("P2");
  t.status = QStringLiteral("todo");
  return t;
}

}  // namespace

class OnboardingTest : public ::testing::Test {
 protected:
  void SetUp() override {
    ASSERT_TRUE(sandbox.isValid());
    const auto path = sandbox.filePath(QStringLiteral("Tabless QA 125% — тест"));
    ASSERT_TRUE(QDir().mkpath(path));
    heap::paths::setDataDir(path);
  }

  QTemporaryDir sandbox;
};

// APP-271: a fresh install is one empty profile of the person's own — no
// sample tasks, people, meetings, notes, reference links or views in it —
// and Today is the first-run screen (welcomeSeen false) until a task.
TEST_F(OnboardingTest, FreshInstallIsAnEmptyProfileOfYourOwn) {
  AppController app;
  EXPECT_FALSE(app.welcomeSeen());
  EXPECT_FALSE(app.demoActive());
  ASSERT_EQ(app.profiles().size(), 1);
  EXPECT_NE(app.activeProfileId(), QString::fromLatin1(AppController::kExampleProfileId));
  EXPECT_EQ(app.tasks()->rowCount(), 0);
  EXPECT_EQ(app.people()->rowCount(), 0);
  EXPECT_EQ(app.events()->rowCount(), 0);
  EXPECT_EQ(app.notes()->rowCount(), 0);
  EXPECT_FALSE(app.hasExample());
  const QJsonObject docs = QJsonDocument::fromJson(app.docsState().toUtf8()).object();
  EXPECT_TRUE(docs["sections"].toArray().isEmpty());
  EXPECT_TRUE(docs["snippets"].toArray().isEmpty());
  EXPECT_GT(app.statuses().size(), 0) << "a profile needs its columns";
}

// Closed before the first task: the next start is the first-run screen again.
TEST_F(OnboardingTest, ClosedBeforeTheFirstTaskStartsFirstRunAgain) {
  {
    AppController a;
    a.flushSave();
  }
  AppController b;
  EXPECT_FALSE(b.welcomeSeen());
  EXPECT_EQ(b.tasks()->rowCount(), 0);
  EXPECT_EQ(b.profiles().size(), 1);
}

// The example is a profile of its own; the person's profile is not touched,
// a second "open" does not make a second one, and removing it takes its
// meetings too.
TEST_F(OnboardingTest, ExampleIsASeparateProfileMadeOnceAndRemovedWhole) {
  AppController app;
  const QString own = app.activeProfileId();
  app.tasks()->reset({makeTask(QStringLiteral("MINE-1"))});

  const QString ex = app.openExample();
  EXPECT_EQ(ex, QString::fromLatin1(AppController::kExampleProfileId));
  EXPECT_EQ(app.activeProfileId(), ex);
  EXPECT_GT(app.tasks()->rowCount(), 0);
  EXPECT_GT(app.events()->rowCount(), 0);
  EXPECT_EQ(app.profiles().size(), 2);
  EXPECT_EQ(app.exampleChanges(), 0);

  // Again: no duplicate, only a switch.
  app.setActiveProfileId(own);
  ASSERT_EQ(app.tasks()->rowCount(), 1);
  app.openExample();
  EXPECT_EQ(app.profiles().size(), 2);
  EXPECT_EQ(app.activeProfileId(), ex);

  app.removeExample();
  EXPECT_FALSE(app.hasExample());
  EXPECT_EQ(app.profiles().size(), 1);
  EXPECT_EQ(app.activeProfileId(), own);
  ASSERT_EQ(app.tasks()->rowCount(), 1);
  EXPECT_EQ(app.tasks()->items().at(0).id, QStringLiteral("MINE-1"));
  for(const CalEvent& e : app.events()->items()) {
    EXPECT_NE(e.profileId, ex) << "a sample meeting stayed behind";
  }
}

TEST_F(OnboardingTest, ExampleRemovalIsReversibleEvenForMeetingsWithTheSameTitle) {
  AppController app;
  const QString own = app.activeProfileId();
  const QString sample = app.openExample();
  ASSERT_GT(app.events()->rowCount(), 1);
  const CalEvent seed = app.events()->items().constFirst();
  const int count = app.events()->rowCount();
  CalEvent mine = seed;
  mine.id = QStringLiteral("calendar-mine");
  app.events()->upsert(mine);
  CalEvent privateMeeting = mine;
  privateMeeting.id = QStringLiteral("calendar-other-profile");
  privateMeeting.profileId = own;
  app.events()->upsert(privateMeeting);
  app.tasks()->upsert(makeTask(QStringLiteral("ADDED-1")));
  EXPECT_EQ(app.exampleChanges(), 2);

  app.removeExample();
  EXPECT_EQ(app.activeProfileId(), own);
  EXPECT_EQ(app.events()->rowCount(), 2);
  ASSERT_GE(app.events()->indexOfId(mine.id), 0);
  EXPECT_TRUE(app.eventById(mine.id).value("profileId").toString().isEmpty());
  EXPECT_EQ(app.eventById(privateMeeting.id).value("profileId").toString(), own);

  // An unrelated event has since claimed the original id.
  privateMeeting.id = seed.id;
  privateMeeting.title = QStringLiteral("Personal");
  app.events()->upsert(privateMeeting);
  app.undo();
  EXPECT_EQ(app.activeProfileId(), sample);
  EXPECT_GE(app.tasks()->indexOfId(QStringLiteral("ADDED-1")), 0);
  EXPECT_EQ(app.events()->rowCount(), count + 3);
  EXPECT_EQ(app.eventById(seed.id).value("title").toString(), privateMeeting.title);
  EXPECT_EQ(app.eventById(mine.id).value("profileId").toString(), sample);
  app.removeExample();
  EXPECT_EQ(app.events()->rowCount(), 3);
  EXPECT_EQ(app.eventById(seed.id).value("profileId").toString(), own);
}

// A sample task edited or added later is the person's work: counted, so the
// question before removing can say so.
TEST_F(OnboardingTest, AFirstUndatedTaskStaysAddressableAfterRestartAndInTheCombinedDay) {
  QString own;
  QString key;
  const QString title = QStringLiteral("Inspect reconnect retries");
  {
    AppController app;
    own = app.activeProfileId();
    const auto draft = app.quickTaskDraft(title, QDateTime::currentDateTime(), {});
    key = draft.value(QStringLiteral("id")).toString();
    ASSERT_FALSE(key.isEmpty());
    ASSERT_TRUE(app.saveCapturedTask(draft, {}));
    app.markWelcomeSeen();
    app.flushSave();
  }
  AppController app;
  EXPECT_TRUE(app.welcomeSeen());
  const auto task = [&app]() {
    return app.todayData(app.today(), true).value(QStringLiteral("onlyUndated")).toMap();
  };
  EXPECT_EQ(task().value(QStringLiteral("id")).toString(), key);
  EXPECT_EQ(task().value(QStringLiteral("title")).toString(), title);
  EXPECT_EQ(task().value(QStringLiteral("profileId")).toString(), own);
  const auto other = app.createProfile(QStringLiteral("Vendor"));
  app.setActiveProfileId(other);
  Task duplicate = makeTask(key);
  duplicate.title = QStringLiteral("Unrelated vendor task");
  app.tasks()->reset({duplicate});
  EXPECT_EQ(task().value(QStringLiteral("profileId")).toString(), other);
  EXPECT_EQ(task().value(QStringLiteral("title")).toString(), duplicate.title);
  app.setActiveProfileId(own);
  EXPECT_EQ(task().value(QStringLiteral("profileId")).toString(), own);
  EXPECT_EQ(task().value(QStringLiteral("title")).toString(), title);
  app.tasks()->upsert(makeTask(QStringLiteral("LOCAL-2")));
  EXPECT_TRUE(task().isEmpty()) << "the link must now lead to all undated tasks";
}

TEST_F(OnboardingTest, DuplicatingAProfileCommitsTheOutgoingNoteBeforeCopyOrSwitch) {
  AppController app;
  const auto own = app.activeProfileId();
  app.newNote(QStringLiteral("Pending note"));
  const auto typeBeforeSwitch = [&app](const QString& text) {
    QObject::connect(
        &app,
        &AppController::aboutToChangeActiveNote,
        &app,
        [&app, text]() {
          app.setNotesState(text);
        },
        Qt::SingleShotConnection);
  };
  typeBeforeSwitch(QStringLiteral("Last keystrokes"));
  const auto copy = app.duplicateProfile(own, QStringLiteral("Copy one"));
  ASSERT_FALSE(copy.isEmpty());
  EXPECT_EQ(app.notesState(), QStringLiteral("Last keystrokes"));
  typeBeforeSwitch(QStringLiteral("Copy only"));
  ASSERT_FALSE(app.duplicateProfile(own, QStringLiteral("Copy two")).isEmpty());
  EXPECT_EQ(app.notesState(), QStringLiteral("Last keystrokes"));
  app.setActiveProfileId(copy);
  EXPECT_EQ(app.notesState(), QStringLiteral("Copy only"));
}

TEST_F(OnboardingTest, ExampleChangesCountEditedAndAddedTasks) {
  AppController app;
  app.openExample();
  ASSERT_GT(app.tasks()->rowCount(), 1);
  Task edited = app.tasks()->items().at(0);
  edited.title += QStringLiteral(" (mine)");
  app.tasks()->upsert(edited);
  app.tasks()->upsert(makeTask(QStringLiteral("NEW-1")));
  EXPECT_EQ(app.exampleChanges(), 2);
}

// An untouched example is no work of the person's, in either language: its
// tasks, notes and meetings all read as samples.
TEST_F(OnboardingTest, UntouchedExampleHasNoChangesInBothLanguages) {
  for(const char* lang : {"en", "ru"}) {
    const auto local = sandbox.filePath(QString::fromLatin1(lang));
    ASSERT_TRUE(QDir().mkpath(local));
    heap::paths::setDataDir(local);
    AppController app;
    app.setLanguage(QString::fromLatin1(lang));
    app.openExample();
    EXPECT_GT(app.notes()->rowCount(), 1) << lang;
    EXPECT_EQ(app.exampleChanges(), 0) << lang;
    // ...also when it is not the active profile.
    app.setActiveProfileId(app.profiles().at(0).toMap().value("id").toString());
    EXPECT_EQ(app.exampleChanges(), 0) << lang;
    // The wait on QA came with it.
    app.openExample();
    EXPECT_TRUE(app.waitingOnMap().contains(QStringLiteral("APP-115"))) << lang;
  }
}

// A sample id the person already uses gets a fresh one (TASKS-1); the notes'
// #references and the wait follow it, and the example still counts as
// untouched.
TEST_F(OnboardingTest, ExampleWithRenamedIdsStillHasNoChanges) {
  AppController app;
  app.tasks()->reset({makeTask(QStringLiteral("APP-115")), makeTask(QStringLiteral("APP-112"))});
  app.openExample();
  ASSERT_EQ(app.activeProfileId(), QString::fromLatin1(AppController::kExampleProfileId));
  const QStringList waiting = app.waitingOnMap().keys();
  ASSERT_EQ(waiting.size(), 1);
  EXPECT_NE(waiting.at(0), QStringLiteral("APP-115"));
  EXPECT_GE(app.tasks()->indexOfId(waiting.at(0)), 0);
  EXPECT_EQ(app.exampleChanges(), 0);
}

// An example made by 0.8.1 - 0.8.5 kept its notes of then: still samples.
TEST_F(OnboardingTest, LegacyExampleNotesAreNotChanges) {
  AppController app;
  app.openExample();
  app.notes()->reset(SampleData::legacy::notes(SampleData::Lang::En) + SampleData::legacy::notes(SampleData::Lang::Ru));
  QVector<Task> old = SampleData::legacy::tasks(SampleData::Lang::Ru);
  app.tasks()->reset(old);
  EXPECT_EQ(app.exampleChanges(), 0);
  Note mine;
  mine.id = QStringLiteral("mine");
  mine.title = QStringLiteral("Mine");
  mine.body = QStringLiteral("# Mine\n");
  app.notes()->upsert(mine);
  EXPECT_EQ(app.exampleChanges(), 1);
}

TEST_F(OnboardingTest, ExampleExplainsCurrentPresetsAndHowToLeaveWithoutRemoval) {
  for(const auto lang : {SampleData::Lang::En, SampleData::Lang::Ru}) {
    const auto notes = SampleData::notes(lang);
    ASSERT_FALSE(notes.isEmpty());
    const auto& guide = notes.constFirst();
    ASSERT_EQ(guide.id, QStringLiteral("note-example-guide"));
    EXPECT_TRUE(guide.pinned);
    EXPECT_TRUE(guide.body.contains(QStringLiteral("Classic")));
    EXPECT_TRUE(guide.body.contains(QStringLiteral("Vim")));
    EXPECT_TRUE(guide.body.contains(QStringLiteral("Ctrl+K")));
    EXPECT_TRUE(guide.body.contains(QStringLiteral("Ctrl+D")));
    EXPECT_TRUE(guide.body.contains(QStringLiteral("Alt+B")));
    const bool ru = lang == SampleData::Lang::Ru;
    const auto leave = ru ? QStringLiteral("Выйти из примера") : QStringLiteral("Leave example");
    const auto remove = ru ? QStringLiteral("Убрать пример") : QStringLiteral("Remove the example");
    ASSERT_TRUE(guide.body.contains(leave));
    EXPECT_GT(guide.body.indexOf(remove), guide.body.indexOf(leave));
    for(const auto& line : SampleData::captureExamples(lang)) {
      EXPECT_TRUE(guide.body.contains(line));
    }
  }
}

// The capture lines the guide note shows read the way it says: a time puts
// the task into the day, `~30m` is an estimate, after "by" / "до" the date is
// the deadline, and p1 / #auth are priority and label.
TEST_F(OnboardingTest, GuideCaptureExamplesParseAsDescribed) {
  AppController app;
  const QDateTime ref(QDate(2026, 10, 12), QTime(9, 0));  // a Monday
  for(const SampleData::Lang lang : {SampleData::Lang::En, SampleData::Lang::Ru}) {
    const QStringList lines = SampleData::captureExamples(lang);
    ASSERT_EQ(lines.size(), 3);

    const QVariantMap a = app.captureParse(lines.at(0), ref, {});
    EXPECT_EQ(a.value("when").toDateTime(), QDateTime(ref.date(), QTime(15, 0))) << lines.at(0).toStdString();
    EXPECT_TRUE(a.value("whenHasTime").toBool());
    EXPECT_FALSE(a.value("due").toDateTime().isValid());
    EXPECT_EQ(a.value("priority").toString(), QStringLiteral("P1"));
    EXPECT_EQ(a.value("labels").toStringList(), QStringList{QStringLiteral("auth")});

    const QVariantMap b = app.captureParse(lines.at(1), ref, {});
    EXPECT_EQ(b.value("when").toDateTime(), QDateTime(ref.date().addDays(1), QTime(11, 0))) << lines.at(1).toStdString();
    EXPECT_EQ(b.value("estimateMinutes").toInt(), 30);
    EXPECT_FALSE(b.value("due").toDateTime().isValid());

    const QVariantMap c = app.captureParse(lines.at(2), ref, {});
    EXPECT_FALSE(c.value("when").toDateTime().isValid()) << lines.at(2).toStdString();
    EXPECT_EQ(c.value("due").toDateTime().date(), QDate(2026, 10, 16)) << lines.at(2).toStdString();
    EXPECT_EQ(c.value("priority").toString(), QStringLiteral("P2"));
  }
}

// A new user starts on lowkey / lowkey light with normal contrast (heap 2), written into the
// settings so the built-in fallback (heap. dark) still holds for everyone who
// has never opened Appearance.
TEST_F(OnboardingTest, FreshInstallStartsOnLowkeyWithNormalContrast) {
  AppController app;
  const QJsonObject appearance = QJsonDocument::fromJson(app.appSettingsJson().toUtf8()).object()["appearance"].toObject();
  EXPECT_EQ(appearance["darkPreset"].toString(), QStringLiteral("heap-ink"));
  EXPECT_EQ(appearance["lightPreset"].toString(), QStringLiteral("porcelain"));
  EXPECT_EQ(appearance["contrast"].toString(), QStringLiteral("normal"));
}

// ...and an install that already has settings keeps its own.
TEST_F(OnboardingTest, ExistingSettingsKeepTheirTheme) {
  {
    AppController a;
    a.setAppSettingsJson(QStringLiteral(R"({"appearance":{"darkPreset":"slate"}})"));
    a.markWelcomeSeen();
    a.flushSave();
  }
  AppController b;
  const QJsonObject appearance = QJsonDocument::fromJson(b.appSettingsJson().toUtf8()).object()["appearance"].toObject();
  EXPECT_EQ(appearance["darkPreset"].toString(), QStringLiteral("slate"));
  EXPECT_FALSE(appearance.contains(QStringLiteral("contrast")));
}

TEST_F(OnboardingTest, MarkWelcomeSeenPersists) {
  {
    AppController a;
    ASSERT_FALSE(a.welcomeSeen());
    a.markWelcomeSeen();
    a.flushSave();
  }
  AppController b;
  EXPECT_TRUE(b.welcomeSeen());
}

TEST_F(OnboardingTest, DismissDemoPersists) {
  {
    AppController a;
    a.dismissDemo();
    a.flushSave();
  }
  AppController b;
  EXPECT_FALSE(b.demoActive());
}

TEST_F(OnboardingTest, ReplayWelcomeEmitsSignalAndKeepsState) {
  AppController app;
  app.markWelcomeSeen();
  app.dismissDemo();
  ASSERT_TRUE(app.welcomeSeen());
  ASSERT_FALSE(app.demoActive());

  QSignalSpy spy(&app, &AppController::welcomeReplayRequested);
  app.replayWelcome();

  // Replay is a pure UI request: it fires the signal but leaves the persisted
  // onboarding flags exactly as they were (no demo banner resurrection).
  EXPECT_EQ(spy.count(), 1);
  EXPECT_TRUE(app.welcomeSeen());
  EXPECT_FALSE(app.demoActive());
}

TEST_F(OnboardingTest, StartFreshClearsActiveProfileContent) {
  AppController app;
  const QString active = app.activeProfileId();

  app.tasks()->reset({makeTask(QStringLiteral("T-1")), makeTask(QStringLiteral("T-2"))});
  app.people()->reset({[] {
    Person p;
    p.id = QStringLiteral("alice");
    p.name = QStringLiteral("Alice");
    return p;
  }()});
  CalEvent e;
  e.id = QStringLiteral("ev-1");
  e.title = QStringLiteral("Demo event");
  e.date = QDate(2026, 5, 19);
  e.profileId = active;
  app.events()->reset({e});
  app.setNotesState(QStringLiteral("demo notes"));

  app.startFresh();

  EXPECT_EQ(app.tasks()->rowCount(), 0);
  EXPECT_EQ(app.people()->rowCount(), 0);
  EXPECT_EQ(app.events()->rowCount(), 0);
  EXPECT_TRUE(app.notesState().isEmpty());
  EXPECT_FALSE(app.demoActive());
}

namespace {
using Reset = heap::storage::LocalReset;

const auto kAttachment = QStringLiteral("attachments/0123456789abcdef0123456789abcdef.bin");
const auto kSyncFolder = QStringLiteral("sync/") + QString(64, QLatin1Char('a'));

void putFile(const QDir& dir, const QString& name, const QByteArray& bytes) {
  const auto path = dir.filePath(name);
  ASSERT_TRUE(QDir().mkpath(QFileInfo(path).absolutePath()));
  QFile out(path);
  ASSERT_TRUE(out.open(QIODevice::WriteOnly));
  ASSERT_EQ(out.write(bytes), bytes.size());
}

QByteArray readFile(const QDir& dir, const QString& name) {
  QFile in(dir.filePath(name));
  return in.open(QIODevice::ReadOnly) ? in.readAll() : QByteArray();
}

QByteArray emptyState(const QString& profile) {
  const QJsonObject p{{"id", profile}, {"name", profile}, {"tasks", QJsonArray{}}};
  return QJsonDocument(
             QJsonObject{{"profiles", QJsonArray{p}}, {"activeProfileId", profile}, {"schemaVersion", heap::state::kSchemaVersion}})
      .toJson(QJsonDocument::Compact);
}

std::shared_ptr<const Reset> prepareForTest(const QDir& dir) {
  QString error;
  return Reset::prepare(dir.absolutePath(), {"mine"}, "mine", emptyState("default"), &error);
}

QString reviewed(AppController& app) {
  QSignalSpy checked(&app, &AppController::localResetReviewed);
  const auto ticket = app.reviewLocalReset();
  if(!checked.wait(10000) || checked.first().at(0).toString() != ticket) {
    ADD_FAILURE() << "local reset review did not finish";
    return {};
  }
  const auto problem = checked.first().at(1).toString();
  EXPECT_TRUE(problem.isEmpty()) << problem.toStdString();
  return problem.isEmpty() ? ticket : QString();
}
}  // namespace

TEST_F(OnboardingTest, ResetReceiptKeepsTheLockAndRefusesCommandsAndActivations) {
  using Instance = heap::platform::SingleInstance;
  const auto path = heap::paths::dataDir();
  Instance other(path);
  EXPECT_FALSE(other.ownsLock());
  {
    Instance owner(path);
    ASSERT_EQ(owner.acquire("activate", true), Instance::Result::Primary);
    ASSERT_TRUE(owner.ownsLock());
    const QSignalSpy activations(&owner, &Instance::messageReceived);
    int commands = 0;
    owner.setRequestHandler([&](const QByteArray&, const Instance::Reply& send) {
      ++commands;
      send("handled");
    });
    const auto request = [&](const QByteArray& line) -> QByteArray {
      QLocalSocket client;
      client.connectToServer(Instance::serverName(path));
      if(!QTest::qWaitFor(
             [&] {
               return client.state() == QLocalSocket::ConnectedState;
             },
             3000)) {
        return {};
      }
      client.write(line + '\n');
      client.flush();
      if(!QTest::qWaitFor(
             [&] {
               return client.canReadLine();
             },
             3000)) {
        return {};
      }
      return client.readLine().trimmed();
    };
    EXPECT_EQ(request("activate"), "ok");
    EXPECT_EQ(request("{}"), "handled");
    owner.declineRequests(heap::cli::encodeResponse({heap::cli::kExitData, {}, "reset in progress"}));
    for(const auto& message : {"activate", "capture", "open {}", "{}"}) {
      const auto reply = heap::cli::decodeResponse(request(message));
      if(!reply) {
        FAIL() << "Missing refusal for " << message;
      }
      EXPECT_EQ(reply->exitCode, heap::cli::kExitData);
      EXPECT_EQ(reply->err, "reset in progress");
    }
    EXPECT_EQ(activations.size(), 1);
    EXPECT_EQ(commands, 1);
    EXPECT_FALSE(other.tryLock());
    EXPECT_TRUE(owner.ownsLock());
  }
  EXPECT_TRUE(other.tryLock());
}

TEST_F(OnboardingTest, ResetToFirstRunRebuildsFreshInstall) {
  const QDir data(heap::paths::dataDir());
  std::shared_ptr<const Reset> plan;
  {
    AppController app;
    app.markWelcomeSeen();
    app.tasks()->reset({makeTask("T-1")});
    app.setNotesState("my notes");
    app.flushSave();
    const auto snap = app.takeSnapshotNow("pre");
    ASSERT_FALSE(snap.isEmpty());
    putFile(data, "backups/state-20261229-234759.json", "{}");
    putFile(data, "state.corrupt-20261229-101207.json", "partial");
    putFile(data, kAttachment, "sample");
    putFile(data, "workspace/bg_sample.png", "sample");
    putFile(data, "vault-backups/a2d6a9c5-b32b-4bfc-a6e9-01f50740146f/055f8731-379c-4872-a989-908e754e0ebe.md", "# backup");
    putFile(data, kSyncFolder + "/base/base.json", "{}");
    putFile(data, kSyncFolder + "/work/objects.git/config", "[core]\n\tbare = true\n");
    putFile(data, kSyncFolder + "/work/objects.git/refs/remotes/sync/main", "branch");
    for(const auto* file : {"review-reading.ini",
                            "review-baselines.ini",
                            "review-worktrees.ini",
                            "git-worktrees.ini",
                            "vault-roots.ini",
                            "vault-live.ini",
                            "dev_breadcrumbs.json",
                            "inbox.json",
                            "ticket-comments.json",
                            "tracker-images.json",
                            "ci-seen.json",
                            "feature-pause.json",
                            "reminders.json",
                            "snoozes.json",
                            "autosync.json"}) {
      putFile(data, file, "{}");
    }
    putFile(data, "notes/outside.md", "keep");
    putFile(data, "personal.git/HEAD", "keep");
    putFile(data, "logs/recovery.log", "diagnostic");
    putFile(data, "export.json", "keep");
    putFile(data, "secrets.json", "{}");
    app.setLocalResetHandler([&](auto request) {
      plan = std::move(request);
    });
    const auto canceled = reviewed(app);
    ASSERT_FALSE(canceled.isEmpty());
    app.cancelLocalReset(canceled);
    EXPECT_FALSE(app.resetToFirstRun(canceled));
    EXPECT_FALSE(plan);
    EXPECT_TRUE(data.exists(kAttachment));
    const auto confirmed = reviewed(app);
    ASSERT_FALSE(confirmed.isEmpty());
    EXPECT_FALSE(app.resetToFirstRun(canceled));
    ASSERT_TRUE(app.resetToFirstRun(confirmed));
    EXPECT_FALSE(app.resetToFirstRun(confirmed));
    EXPECT_TRUE(data.exists(kAttachment));
    EXPECT_GE(app.tasks()->indexOfId("T-1"), 0);
  }
  ASSERT_TRUE(plan);
  const auto result = plan->apply();
  ASSERT_EQ(result.status, Reset::Status::Clean) << result.folder.toStdString();
  EXPECT_EQ(plan->apply().status, Reset::Status::Refused) << "a stale plan never authorizes a second reset";
  for(const auto* name : {"backups",
                          "history",
                          "attachments",
                          "sync",
                          "workspace",
                          "vault-backups",
                          "review-reading.ini",
                          "review-baselines.ini",
                          "review-worktrees.ini",
                          "state.corrupt-20261229-101207.json",
                          "inbox.json",
                          "ticket-comments.json",
                          "vault-live.ini",
                          "vault-roots.ini",
                          "dev_breadcrumbs.json"}) {
    EXPECT_FALSE(data.exists(name)) << name;
  }
  EXPECT_EQ(readFile(data, "personal.git/HEAD"), "keep");
  EXPECT_EQ(readFile(data, "notes/outside.md"), "keep");
  EXPECT_EQ(readFile(data, "export.json"), "keep");
  EXPECT_EQ(readFile(data, "logs/recovery.log"), "diagnostic");
  EXPECT_EQ(readFile(data, "secrets.json"), "{}");
  EXPECT_FALSE(QUuid(QString::fromLatin1(readFile(data, heap::storage::kCredentialScopeFile))).isNull());
  EXPECT_TRUE(heap::storage::interruptedReset(data.path()).isEmpty());
  AppController fresh;
  EXPECT_FALSE(fresh.welcomeSeen());
  EXPECT_FALSE(fresh.demoActive());
  EXPECT_EQ(fresh.profiles().size(), 1);
  EXPECT_EQ(fresh.tasks()->rowCount(), 0);
  EXPECT_EQ(fresh.notes()->rowCount(), 0);
  EXPECT_FALSE(fresh.notesState().contains("my notes"));
  EXPECT_EQ(fresh.settingsUndoSerial(), 0);
}

TEST_F(OnboardingTest, ResetDoesNotAuthorizeChangesWhileTheQuestionIsOpen) {
  AppController app;
  app.markWelcomeSeen();
  app.tasks()->reset({makeTask("T-1")});
  app.flushSave();
  int requests = 0;
  app.setLocalResetHandler([&](const auto&) {
    ++requests;
  });
  const auto ticket = reviewed(app);
  ASSERT_FALSE(ticket.isEmpty());
  app.setTaskPriority("T-1", "P0");
  EXPECT_FALSE(app.resetToFirstRun(ticket));
  EXPECT_EQ(app.taskById("T-1").value("priority").toString(), "P0");
  EXPECT_EQ(requests, 0);
  app.flushSave();
  const auto changeProfile = reviewed(app);
  ASSERT_FALSE(changeProfile.isEmpty());
  const auto other = app.createProfile("Other", "#999999");
  ASSERT_FALSE(other.isEmpty());
  EXPECT_FALSE(app.resetToFirstRun(changeProfile));
  EXPECT_EQ(requests, 0);
  EXPECT_EQ(app.profiles().size(), 2);
}

TEST_F(OnboardingTest, UnsafeStatesUnexpectedFilesAndLateEditsPreventAnyReset) {
  const QDir dir(heap::paths::dataDir());
  const auto original = emptyState("mine");
  putFile(dir, kAttachment, "keep");
  putFile(dir, "state.json", "{corrupt");
  EXPECT_FALSE(prepareForTest(dir));
  auto newer = QJsonDocument::fromJson(original).object();
  newer["schemaVersion"] = heap::state::kSchemaVersion + 1;
  putFile(dir, "state.json", QJsonDocument(newer).toJson());
  EXPECT_FALSE(prepareForTest(dir));
  {
    AppController app;
    ASSERT_EQ(app.storageState(), "tooNew");
    int calls = 0;
    app.setLocalResetHandler([&](const auto&) {
      ++calls;
    });
    QSignalSpy result(&app, &AppController::localResetReviewed);
    const auto ticket = app.reviewLocalReset();
    ASSERT_TRUE(result.wait(5000));
    EXPECT_FALSE(result.first().at(1).toString().isEmpty());
    EXPECT_FALSE(app.resetToFirstRun(ticket));
    EXPECT_EQ(calls, 0);
  }
  putFile(dir, "state.json", original);
  auto plan = prepareForTest(dir);
  ASSERT_TRUE(plan);
  putFile(dir, "attachments/my-export.csv", "keep");
  EXPECT_FALSE(prepareForTest(dir));
  EXPECT_EQ(plan->apply().status, Reset::Status::Refused);
  EXPECT_EQ(readFile(dir, kAttachment), "keep");
  EXPECT_EQ(readFile(dir, "attachments/my-export.csv"), "keep");
  ASSERT_TRUE(QFile::remove(dir.filePath("attachments/my-export.csv")));
  putFile(dir, kSyncFolder + "/work/project/.git/HEAD", "keep");
  EXPECT_FALSE(prepareForTest(dir));
  EXPECT_EQ(readFile(dir, kSyncFolder + "/work/project/.git/HEAD"), "keep");
  EXPECT_EQ(readFile(dir, "state.json"), original);
}

TEST_F(OnboardingTest, ResetRefusesDamagedCollectionsAndUnexpectedLocalIdentity) {
  const QDir data(heap::paths::dataDir());
  const auto original = emptyState("mine");
  auto root = QJsonDocument::fromJson(original).object();
  auto profile = root.value("profiles").toArray().first().toObject();
  profile["tasks"] = "partial";
  root["profiles"] = QJsonArray{profile};
  const auto damaged = QJsonDocument(root).toJson();
  putFile(data, "state.json", damaged);
  EXPECT_FALSE(prepareForTest(data));
  EXPECT_EQ(readFile(data, "state.json"), damaged);
  profile["tasks"] = QJsonArray{};
  profile["notes"] = "legacy markdown";
  root["profiles"] = QJsonArray{profile};
  putFile(data, "state.json", QJsonDocument(root).toJson());
  ASSERT_TRUE(prepareForTest(data));
  putFile(data, heap::storage::kCredentialScopeFile, "not a local identity");
  EXPECT_FALSE(prepareForTest(data));
  EXPECT_EQ(readFile(data, heap::storage::kCredentialScopeFile), "not a local identity");
}

TEST_F(OnboardingTest, ANewSidecarDuringStagingNeverBelongsToTheFreshProfile) {
  const QDir data(heap::paths::dataDir());
  const auto original = emptyState("mine");
  putFile(data, "state.json", original);
  putFile(data, kAttachment, "keep");
  const auto plan = prepareForTest(data);
  ASSERT_TRUE(plan);
  const auto result = plan->apply([&](Reset::Step step, const QString&) {
    if(step == Reset::Step::Replace) {
      putFile(data, "inbox.json", "last message");
    }
    return true;
  });
  EXPECT_EQ(result.status, Reset::Status::RolledBack);
  EXPECT_EQ(readFile(data, "state.json"), original);
  EXPECT_EQ(readFile(data, kAttachment), "keep");
  EXPECT_EQ(readFile(data, "inbox.json"), "last message");
  EXPECT_FALSE(data.exists(heap::storage::kCredentialScopeFile));
}

TEST_F(OnboardingTest, ResetRollsBackBeforeCommitAndReportsUnfinishedCleanup) {
  const QDir dir(heap::paths::dataDir());
  const auto original = emptyState("mine");
  const auto previous = QUuid::createUuid().toString(QUuid::WithoutBraces).toLatin1();
  putFile(dir, heap::storage::kCredentialScopeFile, previous);
  putFile(dir, kAttachment, "keep");
  putFile(dir, "state.json", original);
  putFile(dir, "inbox.json", "{}");
  const auto plan = prepareForTest(dir);
  ASSERT_TRUE(plan);
  putFile(dir, "state.json", original + "\n");
  EXPECT_EQ(plan->apply().status, Reset::Status::Refused);
  EXPECT_EQ(readFile(dir, "state.json"), original + "\n");
  putFile(dir, "state.json", original);
  for(auto failure : {Reset::Step::Stage, Reset::Step::Replace}) {
    const auto result = plan->apply([failure](Reset::Step step, const QString& name) {
      return step != failure || (step == Reset::Step::Stage && name != "inbox.json");
    });
    EXPECT_EQ(result.status, Reset::Status::RolledBack);
    EXPECT_EQ(readFile(dir, kAttachment), "keep");
    EXPECT_EQ(readFile(dir, "inbox.json"), "{}");
    EXPECT_EQ(readFile(dir, heap::storage::kCredentialScopeFile), previous);
    EXPECT_EQ(readFile(dir, "state.json"), original);
    EXPECT_TRUE(heap::storage::interruptedReset(dir.absolutePath()).isEmpty());
  }
  const auto remaining = plan->apply([](Reset::Step step, const QString&) {
    return step != Reset::Step::Cleanup;
  });
  ASSERT_EQ(remaining.status, Reset::Status::Residue);
  EXPECT_EQ(readFile(dir, "state.json"), emptyState("default"));
  EXPECT_NE(readFile(dir, heap::storage::kCredentialScopeFile), previous);
  EXPECT_TRUE(heap::storage::interruptedReset(dir.absolutePath()).isEmpty());
  EXPECT_EQ(readFile(QDir(remaining.folder), kAttachment), "keep");
  EXPECT_EQ(readFile(QDir(remaining.folder), "state.json"), original);
}

TEST_F(OnboardingTest, FailedRollbackPreservesBothSidesAndBlocksAnotherLaunch) {
  const QDir dir(heap::paths::dataDir());
  const auto original = emptyState("mine");
  putFile(dir, kAttachment, "original");
  putFile(dir, "state.json", original);
  const auto plan = prepareForTest(dir);
  ASSERT_TRUE(plan);
  const auto interrupted = plan->apply([&](Reset::Step step, const QString&) {
    if(step == Reset::Step::Replace) {
      putFile(dir, kAttachment, "late");
      return false;
    }
    return true;
  });
  ASSERT_EQ(interrupted.status, Reset::Status::Incomplete);
  EXPECT_EQ(QFileInfo(heap::storage::interruptedReset(dir.path())).canonicalFilePath(), QFileInfo(interrupted.folder).canonicalFilePath());
  EXPECT_FALSE(heap::storage::interruptedResetMessage(dir.path()).isEmpty());
  EXPECT_EQ(readFile(dir, kAttachment), "late");
  EXPECT_EQ(readFile(QDir(interrupted.folder), kAttachment), "original");
  EXPECT_EQ(readFile(dir, "state.json"), original);
  EXPECT_FALSE(prepareForTest(dir));
}

TEST_F(OnboardingTest, LinkedAttachmentFolderIsNeverFollowed) {
  const QDir dir(heap::paths::dataDir());
  putFile(dir, "state.json", emptyState("mine"));
  putFile(dir, "outside/0123456789abcdef0123456789abcdef.bin", "keep");
  std::error_code error;
  std::filesystem::create_directory_symlink(
      QFileInfo(dir.filePath("outside")).filesystemFilePath(), QFileInfo(dir.filePath("attachments")).filesystemFilePath(), error);
  if(error) {
    GTEST_SKIP() << "creating a test symlink requires a local OS privilege";
  }
  EXPECT_FALSE(prepareForTest(dir));
  EXPECT_EQ(readFile(dir, "outside/0123456789abcdef0123456789abcdef.bin"), "keep");
  putFile(dir, "outside/child/state.json", emptyState("mine"));
  EXPECT_FALSE(prepareForTest(QDir(dir.filePath("attachments/child"))));
  EXPECT_TRUE(prepareForTest(QDir(dir.filePath("outside/child"))));
}

// "There is a key for that" (APP-166): the third mouse use of an action names
// its key once, and the "once" survives a restart.
TEST_F(OnboardingTest, ThirdMouseUseSuggestsTheKeyOnceEver) {
  {
    AppController a;
    const QSignalSpy spy(&a, &AppController::shortcutHintRequested);
    a.noteMouseAction(QStringLiteral("palette.open"));
    a.noteMouseAction(QStringLiteral("palette.open"));
    EXPECT_EQ(spy.count(), 0);
    a.noteMouseAction(QStringLiteral("palette.open"));
    ASSERT_EQ(spy.count(), 1);
    EXPECT_EQ(spy.at(0).at(0).toString(), QStringLiteral("palette.open"));
    EXPECT_EQ(spy.at(0).at(1).toString(), a.shortcutFor(QStringLiteral("palette.open")));
    a.noteMouseAction(QStringLiteral("palette.open"));
    EXPECT_EQ(spy.count(), 1);
    // Two uses of another action, carried over the restart.
    a.noteMouseAction(QStringLiteral("section.today"));
    a.noteMouseAction(QStringLiteral("section.today"));
    a.flushSave();
  }
  AppController b;
  const QSignalSpy spy(&b, &AppController::shortcutHintRequested);
  for(int i = 0; i < 5; ++i) {
    b.noteMouseAction(QStringLiteral("palette.open"));
  }
  EXPECT_EQ(spy.count(), 0) << "already suggested before the restart";
  b.noteMouseAction(QStringLiteral("section.today"));
  EXPECT_EQ(spy.count(), 1) << "the third use, counting the two before the restart";
}

TEST_F(OnboardingTest, NoKeySuggestionsWhenSwitchedOff) {
  AppController app;
  app.setAppSettingsJson(QStringLiteral(R"({"shortcuts":{"mouseHints":false}})"));
  const QSignalSpy spy(&app, &AppController::shortcutHintRequested);
  for(int i = 0; i < 5; ++i) {
    app.noteMouseAction(QStringLiteral("task.new"));
  }
  EXPECT_EQ(spy.count(), 0);
  // An action with nothing bound has no key to suggest.
  app.setAppSettingsJson(QStringLiteral("{}"));
  app.setShortcut(QStringLiteral("task.new"), QString());
  for(int i = 0; i < 5; ++i) {
    app.noteMouseAction(QStringLiteral("task.new"));
  }
  EXPECT_EQ(spy.count(), 0);
}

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
