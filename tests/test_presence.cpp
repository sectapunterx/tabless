// heap staying around: start at login (APP-154) and the buttons on a
// reminder (APP-155).
//
// Runs in Qt's test mode, where the autostart entry goes to a scratch folder
// rather than the real Run key / launch agent / autostart folder, and the
// notifications use the tray fallback rather than registering with the OS.

#include "AppController.h"
#include "Models.h"

#include "cal/OutlookWatch.h"
#include "notify/NotificationCenter.h"
#include "notify/NotifyPayload.h"
#include "platform/Autostart.h"
#include "platform/GlobalHotkey.h"
#include "platform/Paths.h"

#include <QAbstractEventDispatcher>
#include <QApplication>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSemaphore>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QUuid>

#include <gtest/gtest.h>

namespace {

QJsonObject systemSettings(const AppController& c) {
  return QJsonDocument::fromJson(c.appSettingsJson().toUtf8()).object().value(QStringLiteral("system")).toObject();
}

// A scratch root per case, so cases do not see each other's entry.
struct AutostartRoot {
  QTemporaryDir dir;

  AutostartRoot() {
    heap::platform::autostart::setRootForTesting(dir.path());
  }

  ~AutostartRoot() {
    heap::platform::autostart::setRootForTesting(QString());
  }

  AutostartRoot(const AutostartRoot&) = delete;
  AutostartRoot& operator=(const AutostartRoot&) = delete;
};

}  // namespace

#ifdef Q_OS_WIN
TEST(Presence, OutlookStopWakesAnAlreadyIdleEventLoop) {
  ASSERT_TRUE(QStandardPaths::isTestModeEnabled());  // no Outlook instance or polling timer
  QSemaphore sleeping;
  heap::cal::OutlookWatch watch;
  QObject::connect(
      &watch,
      &QThread::started,
      &watch,
      [&] {
        if(auto* pump = QAbstractEventDispatcher::instance()) {
          QObject::connect(
              pump,
              &QAbstractEventDispatcher::aboutToBlock,
              pump,
              [&] {
                sleeping.release();
              },
              Qt::SingleShotConnection);
        }
      },
      Qt::DirectConnection);
  watch.start();
  EXPECT_TRUE(sleeping.tryAcquire(1, 5000));
  EXPECT_TRUE(watch.stop(5000));
}
#endif

TEST(Presence, NativeBackendsRelayTheWholeTraySurfaceAndRespectTheAbsenceOfAnIcon) {
  using Center = heap::notify::NotificationCenter;

  struct Fake : Center {
    Fake() : Center(nullptr) {
    }

    using Center::attachTray;

    void post(const heap::notify::Notification&) override {
    }

    void dismiss(const QString&) override {
    }

    bool supportsActions() const override {
      return false;
    }
  };

  struct Tray : Fake {
    QString menuHeader;
    QString tip;

    bool trayAvailable() const override {
      return true;
    }

    void setTrayMenu(const QString& value, const QVector<TrayItem>&) override {
      menuHeader = value;
    }

    void setTrayToolTip(const QString& value) override {
      tip = value;
    }
  };

  Fake native;
  EXPECT_FALSE(native.trayAvailable());
  EXPECT_FALSE(Center::create(nullptr)->trayAvailable());
  auto tray = std::make_unique<Tray>();
  auto* icon = tray.get();
  native.attachTray(std::move(tray));
  EXPECT_TRUE(native.trayAvailable());
  native.setTrayMenu("Tabless", {});
  native.setTrayToolTip("Focus");
  EXPECT_EQ(icon->menuHeader, "Tabless");
  EXPECT_EQ(icon->tip, "Focus");
  const QSignalSpy opened(&native, &Center::showWindowRequested);
  const QSignalSpy compact(&native, &Center::companionRequested);
  const QSignalSpy actions(&native, &Center::trayItemTriggered);
  const QSignalSpy refresh(&native, &Center::trayMenuAboutToShow);
  const QSignalSpy quit(&native, &Center::quitRequested);
  emit icon->showWindowRequested();
  emit icon->companionRequested();
  emit icon->trayMenuAboutToShow();
  emit icon->trayItemTriggered("capture");
  emit icon->quitRequested();
  EXPECT_EQ(opened.count(), 1);
  EXPECT_EQ(compact.count(), 1);
  EXPECT_EQ(refresh.count(), 1);
  EXPECT_EQ(quit.count(), 1);
  ASSERT_EQ(actions.count(), 1);
  EXPECT_EQ(actions.first().first().toString(), "capture");
}

TEST(Autostart, TestModeNeverPointsAtTheSystem) {
  heap::platform::autostart::setRootForTesting(QString());
  EXPECT_FALSE(heap::platform::autostart::testRoot().isEmpty());
}

TEST(Autostart, OffByDefault) {
  const AutostartRoot root;
  AppController c;
  // The test profile persists between runs; start from no settings at all.
  c.setAppSettingsJson(QStringLiteral("{}"));
  const QVariantMap s = c.autostartState();
  EXPECT_TRUE(s.value(QStringLiteral("supported")).toBool());
  EXPECT_FALSE(s.value(QStringLiteral("enabled")).toBool());
  EXPECT_FALSE(s.value(QStringLiteral("minimized")).toBool());
}

TEST(Autostart, EnablingWritesTheEntryAndRemembersTheChoice) {
  const AutostartRoot root;
  AppController c;
  ASSERT_TRUE(c.setAutostart(true, true));
  const QVariantMap s = c.autostartState();
  EXPECT_TRUE(s.value(QStringLiteral("enabled")).toBool());
  EXPECT_TRUE(s.value(QStringLiteral("minimized")).toBool());
  EXPECT_TRUE(systemSettings(c).value(QStringLiteral("startAtLogin")).toBool());
  EXPECT_TRUE(heap::platform::autostart::read().minimized);

  // Off: the entry goes, the "minimized" choice stays for next time.
  ASSERT_TRUE(c.setAutostart(false, true));
  EXPECT_FALSE(heap::platform::autostart::read().enabled);
  EXPECT_FALSE(c.autostartState().value(QStringLiteral("enabled")).toBool());
  EXPECT_TRUE(c.autostartState().value(QStringLiteral("minimized")).toBool());
}

// The state comes from the OS, not from settings: an entry removed by hand
// reads as off even though settings still say on.
TEST(Autostart, StateFollowsTheSystemEntry) {
  const AutostartRoot root;
  AppController c;
  ASSERT_TRUE(c.setAutostart(true, false));
  ASSERT_TRUE(heap::platform::autostart::write(false, false));
  EXPECT_FALSE(c.autostartState().value(QStringLiteral("enabled")).toBool());
}

// Starting at login answers an open close-to-tray question with the tray...
TEST(Autostart, EnablingAnswersAnUnsetCloseToTray) {
  const AutostartRoot root;
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{\"system\":{}}"));
  ASSERT_TRUE(c.setAutostart(true, true));
  EXPECT_TRUE(systemSettings(c).value(QStringLiteral("closeToTray")).toBool());
}

// ...but never overrides an explicit "quit".
TEST(Autostart, EnablingKeepsAnExplicitQuit) {
  const AutostartRoot root;
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{\"system\":{\"closeToTray\":false}}"));
  ASSERT_TRUE(c.setAutostart(true, true));
  EXPECT_FALSE(systemSettings(c).value(QStringLiteral("closeToTray")).toBool(true));
}

// ── Reminder buttons (APP-155) ──

namespace {

const QDateTime kNoon(QDate(2026, 10, 6), QTime(12, 0));

// Snoozes are kept on disk and the test profile persists: start without any.
void dropSavedSnoozes() {
  QFile::remove(heap::paths::dataDir() + QStringLiteral("/snoozes.json"));
}

// The reminder the snoozed one came back as, if it did.
int refired(const QSignalSpy& spy, const QString& routeId) {
  int n = 0;
  for(const QList<QVariant>& args : spy) {
    if(args.size() > 3 && args.at(3).toString() == routeId) {
      ++n;
    }
  }
  return n;
}

}  // namespace

TEST(ReminderButtons, DistinguishesAWorkdayFromTomorrowAndNamesTheDateAcrossMidnight) {
  dropSavedSnoozes();
  AppController c;
  const auto original = c.language();
  c.setAppSettingsJson(QStringLiteral("{}"));
  for(const auto& language : {QStringLiteral("ru"), QStringLiteral("en")}) {
    c.setLanguage(language);
    const bool ru = language == QLatin1String("ru");
    EXPECT_EQ(c.tr_("notify.action.tomorrow"), ru ? QStringLiteral("В следующий рабочий день") : QStringLiteral("Next workday"));
    EXPECT_EQ(c.tr_("notify.action.completeReminder"), ru ? QStringLiteral("Завершить напоминание") : QStringLiteral("Complete reminder"));
    EXPECT_NE(c.tr_("notify.action.done"), c.tr_("notify.action.completeReminder"));
    QSignalSpy spy(&c, &AppController::toast);
    const auto late = QDateTime(QDate(2026, 10, 9), QTime(23, 55));
    c.snoozeReminderAt(QStringLiteral("test:heap"), 15, late);
    ASSERT_EQ(spy.size(), 1);
    EXPECT_EQ(spy.first().first().toString(),
              c.tr_("notify.snoozedUntil").arg(c.dateTimeLabel(late.addSecs(900), QStringLiteral("dayMonth"))));
    ASSERT_EQ(c.pendingSnoozes().size(), 1);
    EXPECT_EQ(c.pendingSnoozes().first().fireAt, late.addSecs(900));
  }
  c.setLanguage(original);
  dropSavedSnoozes();
}

TEST(ReminderButtons, SnoozeBringsTheSameReminderBackLater) {
  dropSavedSnoozes();
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{}"));
  c.sendTestNotification();
  const QString id = QStringLiteral("test:heap");
  c.snoozeReminderAt(id, 10, kNoon);
  ASSERT_EQ(c.pendingSnoozes().size(), 1);
  EXPECT_EQ(c.pendingSnoozes().at(0).fireAt, kNoon.addSecs(600));

  QSignalSpy spy(&c, &AppController::notification);
  c.runAutomationAt(kNoon.addSecs(540));
  EXPECT_EQ(refired(spy, id), 0) << "not before its time";
  c.runAutomationAt(kNoon.addSecs(600));
  EXPECT_EQ(refired(spy, id), 1);
  EXPECT_TRUE(c.pendingSnoozes().isEmpty());
  c.runAutomationAt(kNoon.addSecs(660));
  EXPECT_EQ(refired(spy, id), 1) << "once";
}

TEST(ReminderButtons, AQuietSnoozeIsDeliveredOnceWhenTheWindowEnds) {
  dropSavedSnoozes();
  AppController c;
  c.setAppSettingsJson(R"({"notifications":{"quietHours":true,"quietFrom":"11:59","quietTo":"12:30","desktopNotif":false}})");
  const auto id = QStringLiteral("test:heap");
  c.snoozeReminderAt(id, 10, kNoon);
  const auto& spy = QSignalSpy(&c, &AppController::notification);
  c.runAutomationAt(kNoon.addSecs(600));
  c.runAutomationAt(kNoon.addSecs(1740));
  EXPECT_EQ(refired(spy, id), 0);
  ASSERT_EQ(c.pendingSnoozes().size(), 1);
  c.runAutomationAt(kNoon.addSecs(1800));
  c.runAutomationAt(kNoon.addSecs(1860));
  EXPECT_EQ(refired(spy, id), 1);
  EXPECT_TRUE(c.pendingSnoozes().isEmpty());
}

// A7-5: the test button always answers in the app, and says when real
// reminders will not reach the system because the switch is off.
TEST(ReminderButtons, TestReminderSaysWhatHappened) {
  dropSavedSnoozes();
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{}"));
  QSignalSpy spy(&c, &AppController::toast);
  c.sendTestNotification();
  ASSERT_EQ(spy.size(), 1);
  EXPECT_EQ(spy.at(0).at(0).toString(), c.tr_(QStringLiteral("notify.test.sent")));

  c.setAppSettingsJson(QStringLiteral("{\"notifications\":{\"desktopNotif\":false}}"));
  spy.clear();
  c.sendTestNotification();
  ASSERT_EQ(spy.size(), 1);
  EXPECT_EQ(spy.at(0).at(0).toString(), c.tr_(QStringLiteral("notify.test.sentSystemOff")));
  c.setAppSettingsJson(QStringLiteral("{}"));
}

// The click arrives as a heap://notify URI; the durations come from settings.
TEST(ReminderButtons, SnoozeButtonFromUriUsesTheSetting) {
  dropSavedSnoozes();
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{\"notifications\":{\"snoozeShortMin\":20,\"snoozeLongMin\":90}}"));
  const QDateTime before = QDateTime::currentDateTime();
  ASSERT_TRUE(c.handleNotificationUri(heap::notify::notifyUri(QStringLiteral("test:heap"), QStringLiteral("snoozeLong"))));
  ASSERT_EQ(c.pendingSnoozes().size(), 1);
  const qint64 secs = before.secsTo(c.pendingSnoozes().at(0).fireAt);
  EXPECT_GE(secs, 90 * 60);
  EXPECT_LE(secs, 90 * 60 + 60);
  EXPECT_FALSE(c.handleNotificationUri(QStringLiteral("heap://elsewhere")));
}

// A snooze puts the reminder off; the task's deadline stays where it was.
TEST(ReminderButtons, SnoozeLeavesTheDeadlineAlone) {
  dropSavedSnoozes();
  AppController c;
  Task t;
  t.id = QStringLiteral("SNZ-155");
  t.title = QStringLiteral("ship it");
  t.status = QStringLiteral("todo");
  t.dueAt = QDateTime(QDate(2026, 10, 6), QTime(13, 0));
  t.dueHasTime = true;
  c.tasks()->upsert(t);
  c.snoozeReminderAt(QStringLiteral("deadline:SNZ-155"), 60, kNoon);
  EXPECT_EQ(c.taskById(QStringLiteral("SNZ-155")).value(QStringLiteral("dueAt")).toDateTime(), t.dueAt);
  ASSERT_EQ(c.pendingSnoozes().size(), 1);
  // Without the shown text (a restart), the task's title stands in.
  EXPECT_EQ(c.pendingSnoozes().at(0).body, QStringLiteral("ship it"));
}

// Finished in the meantime: the snoozed reminder has nothing left to say.
TEST(ReminderButtons, SnoozedReminderOfADoneTaskStaysQuiet) {
  dropSavedSnoozes();
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{\"notifications\":{\"quietHours\":false}}"));
  Task t;
  t.id = QStringLiteral("SNZ-156");
  t.title = QStringLiteral("done already");
  t.status = QStringLiteral("done");
  c.tasks()->upsert(t);
  c.snoozeReminderAt(QStringLiteral("deadline:SNZ-156"), 10, kNoon);
  QSignalSpy toasts(&c, &AppController::toast);
  c.runAutomationAt(kNoon.addSecs(600));
  EXPECT_TRUE(c.pendingSnoozes().isEmpty());
  for(const QList<QVariant>& args : toasts) {
    EXPECT_FALSE(args.at(0).toString().contains(QStringLiteral("done already")));
  }
}

TEST(ReminderButtons, OpenOnAMeetingGoesToItsDay) {
  dropSavedSnoozes();
  AppController c;
  QSignalSpy spy(&c, &AppController::openEventRequested);
  ASSERT_TRUE(c.handleNotificationUri(heap::notify::notifyUri(QStringLiteral("meeting:ev-1"), QStringLiteral("open"))));
  ASSERT_EQ(spy.count(), 1);
  EXPECT_EQ(spy.at(0).at(0).toString(), QStringLiteral("ev-1"));
  EXPECT_EQ(spy.at(0).at(1).toDate(), c.today()) << "a day it was not shown for falls back to today";
}

TEST(ReminderButtons, OpenOnATaskOpensIt) {
  dropSavedSnoozes();
  AppController c;
  Task t;
  t.id = QStringLiteral("OPN-1");
  t.title = QStringLiteral("look at me");
  t.status = QStringLiteral("todo");
  c.tasks()->upsert(t);
  QSignalSpy spy(&c, &AppController::openTaskRequested);
  ASSERT_TRUE(c.handleNotificationUri(heap::notify::notifyUri(QStringLiteral("deadline:OPN-1"), QString())));
  ASSERT_EQ(spy.count(), 1);
  EXPECT_EQ(spy.at(0).at(0).toString(), QStringLiteral("OPN-1"));
}

// ── A reminder acts on its own task, in its own profile (PRES-1, PRES-2) ──

namespace {

// Two profiles, A active, each holding a task with the same id, and one task
// only one of them has. Removed again at the end: the test profile persists.
struct TwoProfiles {
  AppController& c;
  QString a;
  QString b;

  explicit TwoProfiles(AppController& controller) : c(controller) {
    const QString tag = QUuid::createUuid().toString(QUuid::Id128).left(8);
    b = c.createProfile(QStringLiteral("pres b ") + tag, QString());
    c.tasks()->upsert(task(QStringLiteral("DUP-777"), QStringLiteral("B's task")));
    c.tasks()->upsert(task(QStringLiteral("ONLYB-1"), QStringLiteral("only in B")));
    a = c.createProfile(QStringLiteral("pres a ") + tag, QString());
    c.tasks()->upsert(task(QStringLiteral("DUP-777"), QStringLiteral("A's task")));
    c.tasks()->upsert(task(QStringLiteral("ONLYA-1"), QStringLiteral("only in A")));
  }

  ~TwoProfiles() {
    c.setActiveProfileId(a);
    c.deleteProfile(b);
    c.deleteProfile(a);
  }

  TwoProfiles(const TwoProfiles&) = delete;
  TwoProfiles& operator=(const TwoProfiles&) = delete;

  static Task task(const QString& id, const QString& title) {
    Task t;
    t.id = id;
    t.title = title;
    t.status = QStringLiteral("todo");
    return t;
  }

  // The task as profile `profileId` holds it; the active profile is put back.
  QVariantMap in(const QString& profileId, const QString& id) const {
    const QString keep = c.activeProfileId();
    c.setActiveProfileId(profileId);
    const QVariantMap t = c.taskById(id);
    c.setActiveProfileId(keep);
    return t;
  }

  static QString uri(const QString& ref, const QString& action) {
    return heap::notify::notifyUri(heap::notify::routingId(QStringLiteral("deadline"), ref), action);
  }
};

QString status(const QVariantMap& task) {
  return task.value(QStringLiteral("status")).toString();
}

QVariantMap trayItem(AppController& c, const QString& id) {
  for(const auto& item : c.trayMenuItems()) {
    const auto row = item.toMap();
    if(row.value("id").toString() == id) {
      return row;
    }
  }
  return {};
}

}  // namespace

TEST(Presence, RecordingGlobalShortcutsInterceptsOnlyTheKeyboardActivation) {
  AppController c;
  auto* keyboard = c.findChild<heap::platform::GlobalHotkey*>();
  auto* tray = c.findChild<heap::notify::NotificationCenter*>();
  ASSERT_NE(keyboard, nullptr);
  ASSERT_NE(tray, nullptr);
  ASSERT_EQ(c.globalHotkeyBackend(), QStringLiteral("none"));
  const QSignalSpy opened(&c, &AppController::quickCaptureRequested);
  QSignalSpy recorded(&c, &AppController::globalShortcutRecorded);
  c.setRecordingGlobalShortcuts(true);
  int id = 0;
  for(const char* action : {"quick-capture", "quick-capture-notes", "companion.open", "devtools.open"}) {
    emit keyboard->activated(++id);
    ASSERT_EQ(recorded.count(), 1);
    EXPECT_EQ(recorded.takeFirst().at(0).toString(), c.shortcutFor(QString::fromLatin1(action)));
  }
  emit keyboard->activated(999);
  EXPECT_EQ(recorded.count(), 0);
  EXPECT_EQ(opened.count(), 0);
  emit tray->trayItemTriggered(trayItem(c, QStringLiteral("capture")).value("action").toString());
  EXPECT_EQ(opened.count(), 1);
  EXPECT_EQ(recorded.count(), 0);
  c.setRecordingGlobalShortcuts(false);
  emit keyboard->activated(1);
  EXPECT_EQ(opened.count(), 2);
  EXPECT_EQ(recorded.count(), 0);
}

TEST(Presence, TrayOnlyAdvertisesRegisteredKeysAndKeepsTheTimerItShowed) {
  AppController c;
  const TwoProfiles profiles(c);
  auto* tray = c.findChild<heap::notify::NotificationCenter*>();
  ASSERT_NE(tray, nullptr);
  EXPECT_EQ(c.globalHotkeyBackend(), QStringLiteral("none"));
  const auto capture = trayItem(c, QStringLiteral("capture"));
  EXPECT_TRUE(capture.value("hint").toString().isEmpty());
  const QSignalSpy opened(&c, &AppController::quickCaptureRequested);
  emit tray->trayItemTriggered(capture.value("action").toString());
  EXPECT_EQ(opened.count(), 1);

  auto task = TwoProfiles::task("DUP-777", QStringLiteral("A & B\n\tlong title for the tray"));
  task.timerStartedAt = QDateTime::currentDateTime().addSecs(-90);
  c.tasks()->upsert(task);
  const auto first = trayItem(c, QStringLiteral("stopTimer"));
  ASSERT_FALSE(first.isEmpty());
  EXPECT_FALSE(first.value("hint").toString().contains(QLatin1Char('\n')));
  task.timerStartedAt = task.timerStartedAt.addSecs(10);
  c.tasks()->upsert(task);
  const auto second = trayItem(c, QStringLiteral("stopTimer"));
  ASSERT_NE(first.value("action"), second.value("action"));
  emit tray->trayItemTriggered(first.value("action").toString());
  EXPECT_EQ(c.runningTimer().value("startedAt").toDateTime(), task.timerStartedAt);
  emit tray->trayItemTriggered(second.value("action").toString());
  EXPECT_TRUE(c.runningTimer().isEmpty());
}

TEST(Presence, TrayMeetingOpensItsDateAndRefusesAnIdenticalIdAfterSwitchingProfiles) {
  AppController c;
  const TwoProfiles profiles(c);
  auto* tray = c.findChild<heap::notify::NotificationCenter*>();
  ASSERT_NE(tray, nullptr);
  CalEvent event;
  event.id = QStringLiteral("sync:duplicate");
  event.title = QStringLiteral("R&D\n\tstandup");
  event.type = QStringLiteral("sync");
  event.date = QDate::currentDate();
  event.end = 24;
  c.events()->upsert(event);
  const auto meeting = trayItem(c, QStringLiteral("next"));
  ASSERT_TRUE(meeting.value("enabled").toBool());
  EXPECT_TRUE(meeting.value("text").toString().contains(QStringLiteral("R&D standup")));
  const QSignalSpy opened(&c, &AppController::openEventRequested);
  emit tray->trayItemTriggered(meeting.value("action").toString());
  ASSERT_EQ(opened.count(), 1);
  EXPECT_EQ(opened.at(0).at(0).toString(), event.id);
  EXPECT_EQ(opened.at(0).at(1).toDate(), event.date);
  EXPECT_EQ(opened.at(0).at(2).toDate(), event.date);
  c.setActiveProfileId(profiles.b);
  c.events()->upsert(event);
  const auto current = trayItem(c, QStringLiteral("next"));
  ASSERT_EQ(meeting.value("text"), current.value("text"));
  const auto snapshot = [](const QVariantMap& row) {
    using Item = heap::notify::NotificationCenter::TrayItem;
    return QVector<Item>{
        {row.value("action").toString(), row.value("text").toString(), row.value("hint").toString(), row.value("enabled").toBool()}};
  };
  EXPECT_NE(snapshot(meeting), snapshot(current));
  EXPECT_EQ(snapshot(current), snapshot(trayItem(c, QStringLiteral("next"))));
  emit tray->trayItemTriggered(meeting.value("action").toString());
  EXPECT_EQ(opened.count(), 1);
  emit tray->trayItemTriggered(current.value("action").toString());
  EXPECT_EQ(opened.count(), 2);
}

TEST(Presence, ExpiredTrayQuietHoursCannotTurnThemselvesBackOn) {
  AppController c;
  c.setAppSettingsJson(QStringLiteral("{}"));
  auto* tray = c.findChild<heap::notify::NotificationCenter*>();
  ASSERT_NE(tray, nullptr);
  const auto enable = trayItem(c, QStringLiteral("dnd")).value("action").toString();
  emit tray->trayItemTriggered(enable);
  const auto disable = trayItem(c, QStringLiteral("dnd")).value("action").toString();
  ASSERT_NE(enable, disable);
  c.doNotDisturbFor(0, QDateTime::currentDateTime());
  emit tray->trayItemTriggered(disable);
  EXPECT_EQ(trayItem(c, QStringLiteral("dnd")).value("action").toString(), enable);
}

// The id of a task reminder names the profile; Done closes that profile's
// task, not the active profile's namesake (PRES-2).
TEST(ReminderProfiles, DoneClosesTheTaskOfTheProfileItNames) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  ASSERT_EQ(c.activeProfileId(), p.a);
  ASSERT_TRUE(c.handleNotificationUri(TwoProfiles::uri(heap::notify::taskRef(p.b, QStringLiteral("DUP-777")), QStringLiteral("done"))));
  EXPECT_EQ(status(p.in(p.b, QStringLiteral("DUP-777"))), QStringLiteral("done"));
  EXPECT_EQ(status(p.in(p.a, QStringLiteral("DUP-777"))), QStringLiteral("todo"))
      << "the active profile's task of the same id was closed instead";
}

// Done does not move the window to the task's profile: that switch pulled the
// workspace out from under an open editor (PRES-1). Also for a toast from
// before profiles were named.
TEST(ReminderProfiles, DoneLeavesTheActiveProfileAlone) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  ASSERT_TRUE(c.handleNotificationUri(TwoProfiles::uri(QStringLiteral("ONLYB-1"), QStringLiteral("done"))));
  EXPECT_EQ(c.activeProfileId(), p.a);
  EXPECT_EQ(status(p.in(p.b, QStringLiteral("ONLYB-1"))), QStringLiteral("done"));
  EXPECT_EQ(status(p.in(p.a, QStringLiteral("ONLYA-1"))), QStringLiteral("todo"));
}

TEST(ReminderProfiles, CompletionKeepsForegroundSelectionNotesAndUndoWhileFinishingTheRightSeries) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  const auto id = QStringLiteral("DUP-777");
  c.setActiveProfileId(p.b);
  auto recurring = TwoProfiles::task(id, QStringLiteral("Recurring"));
  recurring.status = QStringLiteral("prog");
  recurring.recurrence = QStringLiteral("every:day");
  recurring.scheduledAt = QDateTime(QDate::currentDate(), QTime(13, 30));
  recurring.scheduledHasTime = true;
  recurring.timerStartedAt = QDateTime::currentDateTime().addSecs(-60);
  c.tasks()->reset({recurring});
  const auto note = c.newNote(QStringLiteral("Release"));
  const auto before = QStringLiteral("- [ ] Check [[DUP-777]]");
  c.setNoteBody(note, before);

  c.setActiveProfileId(p.a);
  const auto mine = c.newNote(QStringLiteral("My work"));
  c.setNoteBody(mine, before);
  auto reserved = TwoProfiles::task(QStringLiteral("DUP-777-r1"), QStringLiteral("Keep"));
  c.tasks()->upsert(reserved);
  c.setTaskLocalNotes(id, QStringLiteral("Keep my undo"));
  c.toggleTaskSelection(id);
  const auto serial = c.pendingUndoSerial();
  const auto selected = c.selectedTaskIds();
  const QSignalSpy switches(&c, &AppController::activeProfileChanged);
  const QSignalSpy reset(c.tasks(), &QAbstractItemModel::modelReset);
  const QSignalSpy leaves(&c, &AppController::aboutToChangeActiveNote);
  QSignalSpy notices(&c, &AppController::toast);

  ASSERT_TRUE(c.handleNotificationUri(TwoProfiles::uri(heap::notify::taskRef(p.b, id), QStringLiteral("done"))));
  EXPECT_EQ(switches.count(), 0);
  EXPECT_EQ(reset.count(), 0);
  EXPECT_EQ(leaves.count(), 0);
  EXPECT_EQ(c.activeProfileId(), p.a);
  EXPECT_EQ(c.activeNoteId(), mine);
  EXPECT_EQ(c.noteBody(mine), before);
  EXPECT_EQ(c.pendingUndoSerial(), serial);
  EXPECT_EQ(c.selectedTaskIds(), selected);
  EXPECT_EQ(status(c.taskById(id)), QStringLiteral("todo"));
  ASSERT_FALSE(notices.isEmpty());
  EXPECT_TRUE(notices.last().first().toString().contains(QStringLiteral("Recurring")));
  EXPECT_TRUE(c.completeTaskInProfile(p.b, id).value("alreadyDone").toBool());
  EXPECT_FALSE(c.completeTaskInProfile(QStringLiteral("absent"), id).value("error").toString().isEmpty());

  c.setActiveProfileId(p.b);
  ASSERT_EQ(c.tasks()->items().size(), 2);
  const auto completed = c.tasks()->items().first();
  EXPECT_EQ(completed.local.doneFrom, QStringLiteral("prog"));
  EXPECT_EQ(completed.status, QStringLiteral("done"));
  EXPECT_FALSE(completed.timerStartedAt.isValid());
  EXPECT_GE(completed.trackedSeconds, 60);
  EXPECT_EQ(completed.local.nextOccurrenceId, QStringLiteral("DUP-777-r2"));
  EXPECT_EQ(c.tasks()->items().last().scheduledAt.date(), QDate::currentDate().addDays(1));
  EXPECT_EQ(c.noteBody(note), QStringLiteral("- [x] Check [[DUP-777]]"));
  ASSERT_TRUE(c.hasPendingUndo());
  c.undo();
  ASSERT_EQ(c.tasks()->items().size(), 1);
  EXPECT_EQ(c.tasks()->items().first().status, QStringLiteral("prog"));
  EXPECT_EQ(c.noteBody(note), before);
  c.redo();
  EXPECT_EQ(c.tasks()->items().size(), 2);
  EXPECT_EQ(c.noteBody(note), QStringLiteral("- [x] Check [[DUP-777]]"));
}

TEST(ReminderProfiles, NextWorkdayMovesOnlyAStandaloneReminderInItsOwnProfile) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  const auto id = QStringLiteral("DUP-777");
  c.setActiveProfileId(p.b);
  auto alarm = TwoProfiles::task(id, QStringLiteral("My reminder"));
  alarm.local.reminder = true;
  alarm.local.remindAt = QDateTime::currentDateTime().addSecs(-120);
  c.tasks()->reset({alarm});
  c.setActiveProfileId(p.a);
  c.toggleTaskSelection(id);
  const auto owner = heap::notify::taskRef(p.b, id);
  const auto route = heap::notify::routingId(QStringLiteral("selfRemind"), owner);
  const auto next = QString::fromLatin1(heap::notify::kTomorrow);
  const auto selected = c.selectedTaskIds();
  const auto buttons = c.reminderOptions(route);
  ASSERT_EQ(buttons.size(), 3);
  EXPECT_EQ(buttons.front().toMap().value("label").toString(), c.tr_("notify.action.completeReminder"));
  EXPECT_EQ(buttons.back().toMap().value("label").toString(), c.tr_("notify.action.tomorrow"));
  const QSignalSpy switches(&c, &AppController::activeProfileChanged);
  const QSignalSpy leaves(&c, &AppController::aboutToChangeActiveNote);
  c.reminderAction(route, next);
  EXPECT_EQ(switches.count(), 0);
  EXPECT_EQ(leaves.count(), 0);
  EXPECT_EQ(c.selectedTaskIds(), selected);
  const auto row = c.tasks()->indexOfId(id);
  ASSERT_GE(row, 0);
  EXPECT_FALSE(c.tasks()->items().at(row).local.remindAt.isValid());
  c.setActiveProfileId(p.b);
  const auto when = c.tasks()->items().first().local.remindAt;
  EXPECT_GT(when.date(), QDate::currentDate());
  EXPECT_FALSE(c.tasks()->items().first().scheduledAt.isValid());
  c.undo();
  EXPECT_EQ(c.tasks()->items().first().local.remindAt, alarm.local.remindAt);
}

// Open asks the window to go to the task's profile; the window does that once
// the editor is settled, so the controller itself does not switch (PRES-1).
TEST(ReminderProfiles, OpenNamesTheProfileAndDoesNotSwitchItself) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  QSignalSpy opened(&c, &AppController::openTaskRequested);
  ASSERT_TRUE(c.handleNotificationUri(TwoProfiles::uri(heap::notify::taskRef(p.b, QStringLiteral("DUP-777")), QStringLiteral("open"))));
  ASSERT_EQ(opened.count(), 1);
  EXPECT_EQ(opened.at(0).at(0).toString(), QStringLiteral("DUP-777"));
  EXPECT_EQ(opened.at(0).at(1).toString(), p.b);
  EXPECT_EQ(c.activeProfileId(), p.a) << "switched under whatever editor is open";
}

// A snooze brings back the words of the task it was about.
TEST(ReminderProfiles, SnoozeTakesTheTitleFromTheProfileItNames) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  c.snoozeReminderAt(heap::notify::routingId(QStringLiteral("deadline"), heap::notify::taskRef(p.b, QStringLiteral("DUP-777"))), 10, kNoon);
  ASSERT_EQ(c.pendingSnoozes().size(), 1);
  EXPECT_EQ(c.pendingSnoozes().at(0).body, QStringLiteral("B's task"));
  dropSavedSnoozes();
}

// An editor's save lands in the profile it was opened in or nowhere: with
// another profile active it became a same-id copy there (PRES-1).
TEST(ReminderProfiles, AnEditFromAnotherProfileIsNotSavedThere) {
  dropSavedSnoozes();
  AppController c;
  const TwoProfiles p(c);
  QVariantMap draft = c.taskById(QStringLiteral("ONLYA-1"));
  draft.insert(QStringLiteral("_originalId"), QStringLiteral("ONLYA-1"));
  draft.insert(QStringLiteral("_profileId"), p.a);
  draft.insert(QStringLiteral("title"), QStringLiteral("edited"));
  c.setActiveProfileId(p.b);
  EXPECT_FALSE(c.saveTask(draft));
  EXPECT_TRUE(c.taskById(QStringLiteral("ONLYA-1")).isEmpty()) << "copied into the other profile";
  EXPECT_EQ(p.in(p.a, QStringLiteral("ONLYA-1")).value(QStringLiteral("title")).toString(), QStringLiteral("only in A"));

  // In its own profile the same draft saves.
  c.setActiveProfileId(p.a);
  EXPECT_TRUE(c.saveTask(draft));
  EXPECT_EQ(c.taskById(QStringLiteral("ONLYA-1")).value(QStringLiteral("title")).toString(), QStringLiteral("edited"));
}

// ── The git "working on" line default (Review 2, R3-095) ──

// Data from before 0.8.1 keeps the line on: an unset switch is written as on.
TEST(GitWorkingLine, MigrationTurnsAnUnsetSwitchOn) {
  QJsonObject app;
  ASSERT_TRUE(AppController::migrateGitWorkingLine(app));
  EXPECT_TRUE(app.value(QStringLiteral("git")).toObject().value(QStringLiteral("workingOnLine")).toBool());
}

// A choice the person made stays, and the other git settings survive.
TEST(GitWorkingLine, MigrationKeepsAnExplicitChoice) {
  QJsonObject app{{QStringLiteral("git"), QJsonObject{{QStringLiteral("workingOnLine"), false}}}};
  EXPECT_FALSE(AppController::migrateGitWorkingLine(app));
  EXPECT_FALSE(app.value(QStringLiteral("git")).toObject().value(QStringLiteral("workingOnLine")).toBool(true));

  QJsonObject other{{QStringLiteral("git"), QJsonObject{{QStringLiteral("linkBranches"), false}}}};
  ASSERT_TRUE(AppController::migrateGitWorkingLine(other));
  const QJsonObject g = other.value(QStringLiteral("git")).toObject();
  EXPECT_TRUE(g.value(QStringLiteral("workingOnLine")).toBool());
  EXPECT_FALSE(g.value(QStringLiteral("linkBranches")).toBool(true));
}

// ── The move to the lowkey themes (0.8.1) ──

// Any theme in either slot moves to the references' look; the person's own
// themes and the other appearance settings stay.
TEST(LowkeyTheme, MigrationMovesBothSlotsAndKeepsCustomThemes) {
  const QJsonArray custom{QJsonObject{{QStringLiteral("id"), QStringLiteral("mine")}}};
  QJsonObject app{{QStringLiteral("appearance"),
                   QJsonObject{{QStringLiteral("darkPreset"), QStringLiteral("graphite")},
                               {QStringLiteral("lightPreset"), QStringLiteral("mine")},
                               {QStringLiteral("accent"), QStringLiteral("#3366ff")},
                               {QStringLiteral("cursorColor"), QStringLiteral("ink")},
                               {QStringLiteral("customThemes"), custom}}}};
  ASSERT_TRUE(AppController::migrateLowkeyTheme(app));
  const QJsonObject a = app.value(QStringLiteral("appearance")).toObject();
  EXPECT_EQ(a.value(QStringLiteral("darkPreset")).toString(), QStringLiteral("heap-ink"));
  EXPECT_EQ(a.value(QStringLiteral("lightPreset")).toString(), QStringLiteral("porcelain"));
  EXPECT_FALSE(a.contains(QStringLiteral("accent")));
  EXPECT_EQ(a.value(QStringLiteral("cursorColor")).toString(), QStringLiteral("ink"));
  EXPECT_EQ(a.value(QStringLiteral("customThemes")).toArray(), custom);
}

// A profile already on the lowkey themes is left as it is.
TEST(LowkeyTheme, MigrationLeavesTheLowkeyThemesAlone) {
  QJsonObject app{{QStringLiteral("appearance"),
                   QJsonObject{{QStringLiteral("darkPreset"), QStringLiteral("heap-ink")},
                               {QStringLiteral("lightPreset"), QStringLiteral("porcelain")}}}};
  EXPECT_FALSE(AppController::migrateLowkeyTheme(app));
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());
  if(!scratch.isValid()) {
    return 1;
  }
  heap::paths::setDataDir(scratch.path());

  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
