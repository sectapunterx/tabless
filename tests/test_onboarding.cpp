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

#include <QApplication>
#include <QDate>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QVector>

#include <gtest/gtest.h>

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
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    QDir(dir).removeRecursively();
    QDir().mkpath(dir);
  }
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
    QDir(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).removeRecursively();
    QDir().mkpath(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation));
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

TEST_F(OnboardingTest, ResetToFirstRunRebuildsFreshInstall) {
  const QString base = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
  {
    AppController a;
    // Make it look like a used install: onboarding done, custom content, a
    // stale backup and a quarantined corrupt snapshot on disk.
    a.markWelcomeSeen();
    a.dismissDemo();
    a.tasks()->reset({makeTask(QStringLiteral("T-1"))});
    a.setNotesState(QStringLiteral("my notes"));
    a.flushSave();
    QDir().mkpath(base + QStringLiteral("/backups"));
    {
      QFile bk(base + QStringLiteral("/backups/state-old.json"));
      ASSERT_TRUE(bk.open(QIODevice::WriteOnly));
      bk.write("{}");
    }
    {
      QFile cr(base + QStringLiteral("/state.corrupt-1.json"));
      ASSERT_TRUE(cr.open(QIODevice::WriteOnly));
      cr.write("{}");
    }

    // A time-machine snapshot and an attachment: the same data, kept
    // elsewhere — the dialog promises they go too (A5-6).
    const QString snap = a.takeSnapshotNow(QStringLiteral("pre"));
    ASSERT_FALSE(snap.isEmpty());
    ASSERT_TRUE(QFile::exists(a.historyDirPath() + QLatin1Char('/') + snap));
    QDir().mkpath(base + QStringLiteral("/attachments"));
    {
      QFile at(base + QStringLiteral("/attachments/a1.png"));
      ASSERT_TRUE(at.open(QIODevice::WriteOnly));
      at.write("png");
    }

    a.resetToFirstRun();

    EXPECT_FALSE(QFile::exists(a.historyDirPath() + QLatin1Char('/') + snap));
    for(const QVariant& v : a.listSnapshots()) {
      EXPECT_NE(v.toMap().value(QStringLiteral("name")).toString(), snap);
    }
    EXPECT_FALSE(QFile::exists(base + QStringLiteral("/attachments/a1.png")));

    // In memory: exactly a fresh install — one empty profile (APP-271).
    EXPECT_FALSE(a.welcomeSeen());
    EXPECT_FALSE(a.demoActive());
    EXPECT_EQ(a.profiles().size(), 1);
    EXPECT_EQ(a.tasks()->rowCount(), 0);
    EXPECT_FALSE(a.notesState().contains(QStringLiteral("my notes")));
    EXPECT_EQ(a.notes()->rowCount(), 0);
    // On disk: stale backup + corrupt snapshot erased, fresh state.json written.
    EXPECT_FALSE(QFile::exists(base + QStringLiteral("/backups/state-old.json")));
    EXPECT_FALSE(QFile::exists(base + QStringLiteral("/state.corrupt-1.json")));
    EXPECT_TRUE(QFile::exists(base + QStringLiteral("/state.json")));
  }
  // Persisted: a relaunch still lands on the first-run screen.
  AppController b;
  EXPECT_FALSE(b.welcomeSeen());
  EXPECT_EQ(b.tasks()->rowCount(), 0);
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
