// Calendar fixes from the 2026-09-30 audit (TIME-*, and the PLAT/TASKS items
// that live in the calendar's code). Each case names the finding it pins.
//
// Driven through a real AppController. Every clock-dependent case hands the
// tick its own `now` (runAutomationAt), so none of them depends on when the
// suite runs.

#include "AppController.h"
#include "Models.h"

#include "cal/Occurrences.h"
#include "notify/NotificationCenter.h"
#include "platform/Paths.h"

#include <QApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

namespace {

const QDate kMon(2026, 9, 21);  // a Monday

QString settingsJson(const QJsonObject& notif, const QJsonObject& cal = {}) {
  QJsonObject c = cal;
  if(!c.contains("snapMinutes")) {
    c["snapMinutes"] = 15;
  }
  QJsonObject root;
  root["notifications"] = notif;
  root["calendar"] = c;
  return QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact));
}

QJsonObject quietNotif() {
  QJsonObject n;
  n["meetingReminders"] = false;
  n["deadlineReminders"] = false;
  n["standupReminder"] = false;
  n["blockedDailyDigest"] = false;
  n["quietHours"] = false;
  return n;
}

}  // namespace

class TimeAudit : public ::testing::Test {
 protected:
  void SetUp() override {
    // Nothing sent is remembered from an earlier run of the suite.
    QFile::remove(heap::paths::dataDir() + QStringLiteral("/reminders.json"));
    QFile::remove(heap::paths::dataDir() + QStringLiteral("/snoozes.json"));
    app_ = std::make_unique<AppController>();
    app_->events()->reset({});
    app_->tasks()->reset({});
    app_->setAppSettingsJson(settingsJson(quietNotif()));
  }

  void TearDown() override {
    app_.reset();
  }

  QString seed(const QString& rule, double start = 10.0, double end = 11.0, const QDate& day = kMon) {
    QVariantMap d = app_->newEventDraft(start, day);
    d["title"] = QStringLiteral("sync");
    d["date"] = day;
    d["start"] = start;
    d["end"] = end;
    d["rrule"] = rule;
    app_->saveEvent(d);
    return d.value("id").toString();
  }

  QVariantList occ(int days = 35, const QDate& from = kMon) const {
    return app_->eventOccurrences(from, from.addDays(days));
  }

  QVariantMap on(const QDate& day) const {
    for(const QVariant& v : occ(60)) {
      if(v.toMap().value("date").toDate() == day) {
        return v.toMap();
      }
    }
    return {};
  }

  QVector<QDate> dates(int days = 35) const {
    QVector<QDate> out;
    for(const QVariant& v : occ(days)) {
      out.append(v.toMap().value("date").toDate());
    }
    std::sort(out.begin(), out.end());
    return out;
  }

  std::unique_ptr<AppController> app_;
};

// ── TIME-1: a drag on one occurrence asks, and "this" moves only it ──

TEST_F(TimeAudit, DraggingOneOccurrenceMovesOnlyThatOne) {
  seed(QStringLiteral("FREQ=DAILY;COUNT=7"));
  const QVariantMap third = on(kMon.addDays(2));
  ASSERT_FALSE(third.isEmpty());

  app_->moveOccurrence(third, 2.0, QStringLiteral("this"));

  EXPECT_EQ(dates().size(), 7) << "no occurrence vanishes";
  EXPECT_NEAR(on(kMon.addDays(2)).value("start").toDouble(), 12.0, 1e-6);
  EXPECT_NEAR(on(kMon.addDays(1)).value("start").toDouble(), 10.0, 1e-6);
  EXPECT_NEAR(on(kMon).value("start").toDouble(), 10.0, 1e-6);
}

TEST_F(TimeAudit, DraggingForAllKeepsThePastOccurrences) {
  seed(QStringLiteral("FREQ=DAILY;COUNT=7"));
  app_->moveOccurrence(on(kMon.addDays(4)), 1.0, QStringLiteral("all"));

  const QVector<QDate> d = dates();
  ASSERT_EQ(d.size(), 7);
  EXPECT_EQ(d.first(), kMon) << "moving the hour must not re-date the series";
  for(const QVariant& v : occ()) {
    EXPECT_NEAR(v.toMap().value("start").toDouble(), 11.0, 1e-6);
  }
}

// The raw updateEvent on a series master no longer re-dates it to the day
// one occurrence was dropped on.
TEST_F(TimeAudit, UpdateEventOnAMasterKeepsTheSeriesStart) {
  const QString id = seed(QStringLiteral("FREQ=DAILY;COUNT=7"));
  app_->updateEvent(id, 10.5, 11.5, kMon.addDays(4));

  const QVector<QDate> d = dates();
  ASSERT_EQ(d.size(), 7);
  EXPECT_EQ(d.first(), kMon);
}

TEST_F(TimeAudit, DraggingAcrossDaysForAllMovesTheWeekday) {
  seed(QStringLiteral("FREQ=WEEKLY;BYDAY=MO"));
  app_->moveOccurrence(on(kMon.addDays(7)), 24.0, QStringLiteral("all"));

  for(const QDate& d : dates(28)) {
    EXPECT_EQ(d.dayOfWeek(), 2) << d.toString(Qt::ISODate).toStdString();
  }
}

TEST_F(TimeAudit, ResizingOneOccurrenceLeavesTheRest) {
  seed(QStringLiteral("FREQ=DAILY;COUNT=5"));
  app_->resizeOccurrence(on(kMon.addDays(1)), 10.0, 12.0, QStringLiteral("this"));

  EXPECT_NEAR(on(kMon.addDays(1)).value("end").toDouble(), 12.0, 1e-6);
  EXPECT_NEAR(on(kMon.addDays(2)).value("end").toDouble(), 11.0, 1e-6);
  EXPECT_EQ(dates().size(), 5);
}

// ── TIME-2: "all" from a later occurrence does not stretch the series ──

TEST_F(TimeAudit, EditingAllFromALaterOccurrenceKeepsOneDayEvents) {
  seed(QStringLiteral("FREQ=WEEKLY"));
  QVariantMap o = on(kMon.addDays(14));
  o["title"] = QStringLiteral("renamed");
  o["endDate"] = kMon.addDays(14);  // what the editor sends: the same day
  app_->saveOccurrence(o, QStringLiteral("all"));

  for(const QVariant& v : occ(28)) {
    const QVariantMap m = v.toMap();
    EXPECT_FALSE(m.value("endDate").toDate().isValid()) << "every occurrence stays a single-day event";
  }
}

TEST_F(TimeAudit, TextAutosaveKeepsTheSourceClockAcrossDatesAndDifferentDstTransitions) {
  CalEvent event;
  event.id = QStringLiteral("new-york");
  event.title = QStringLiteral("Handoff");
  event.profileId = app_->activeProfileId();
  event.date = QDate(2026, 10, 20);
  event.start = 23.5;
  event.end = 0.5;
  event.endDate = event.date.addDays(1);
  event.tz = QStringLiteral("America/New_York");
  event.rrule = QStringLiteral("FREQ=WEEKLY");
  event.notes = QStringLiteral("Keep the agenda");
  event.taskId = QStringLiteral("PLAN-1");
  event.reminderMinutes = 20;
  app_->events()->reset({event});
  const QTimeZone berlin("Europe/Berlin");
  const QTimeZone home("America/Los_Angeles");
  ASSERT_TRUE(berlin.isValid() && home.isValid());
  const auto shown = [&](QDate date, const QTimeZone& zone) {
    const auto items = heap::cal::expandEvents(app_->events()->items(), date, date, nullptr, zone);
    return items.size() == 1 ? items.first().event.start : -1.0;
  };
  EXPECT_DOUBLE_EQ(shown(QDate(2026, 10, 27), home), 20.5);

  // Even a stale set of wall fields cannot move an occurrence via autosave.
  const QVariantMap changes{{"title", "Renamed"},
                            {"date", QDate(2026, 10, 27)},
                            {"start", 20.5},
                            {"end", 21.5},
                            {"tz", "America/Los_Angeles"},
                            {"rrule", ""},
                            {"allDay", true},
                            {"expectedProfileId", event.profileId}};
  ASSERT_TRUE(app_->updateEventDetails(event.id, changes));
  auto expected = event;
  expected.title = QStringLiteral("Renamed");
  EXPECT_EQ(app_->events()->items().first(), expected);
  EXPECT_DOUBLE_EQ(shown(QDate(2026, 10, 21), berlin), 5.5);
  EXPECT_DOUBLE_EQ(shown(QDate(2026, 10, 28), berlin), 4.5);
  EXPECT_DOUBLE_EQ(shown(QDate(2026, 11, 4), berlin), 5.5);
  app_->undo();
  EXPECT_EQ(app_->events()->items().first(), event);
}

TEST_F(TimeAudit, DetailChangesFollowInheritedFieldsWithoutRewritingAnotherSlotOrOwner) {
  const auto id = seed(QStringLiteral("FREQ=DAILY;COUNT=4"));
  const auto moved = app_->moveOccurrence(on(kMon.addDays(1)), 1.0, QStringLiteral("this"));
  ASSERT_FALSE(moved.isEmpty());
  const auto own = app_->moveOccurrence(on(kMon.addDays(2)), 2.0, QStringLiteral("this"));
  ASSERT_FALSE(own.isEmpty());
  ASSERT_TRUE(app_->updateEventDetails(own, {{"title", "Separate"}}));
  const auto prior = app_->events()->items();
  ASSERT_TRUE(app_->updateEventDetails(id, {{"title", "Shared"}}));
  EXPECT_EQ(app_->eventById(moved).value("title").toString(), "Shared");
  EXPECT_EQ(app_->eventById(moved).value("start").toDouble(), 11);
  EXPECT_EQ(app_->eventById(own).value("title").toString(), "Separate");
  EXPECT_EQ(app_->eventById(own).value("start").toDouble(), 12);
  app_->undo();
  EXPECT_EQ(app_->events()->items(), prior);
  EXPECT_FALSE(app_->updateEventDetails(id, {{"expectedProfileId", "another"}, {"notes", "Private"}}));
  EXPECT_FALSE(app_->updateEventDetails(id, {{"expectedTaskId", "another"}, {"title", "Stale"}}));
  EXPECT_FALSE(app_->updateEventDetails("deleted", {{"title", "Missing"}}));
  EXPECT_EQ(app_->events()->items(), prior);
  CalEvent subscription;
  subscription.id = QStringLiteral("sub:office:handoff");
  subscription.title = QStringLiteral("Read-only");
  subscription.date = kMon;
  app_->events()->reset({subscription});
  EXPECT_FALSE(app_->updateEventDetails(subscription.id, {{"title", "Unexpected"}}));
  EXPECT_EQ(app_->events()->items().first(), subscription);
}

// ── TIME-3: the rule itself is editable and removable ──

TEST_F(TimeAudit, TheRuleCanBeChangedForAll) {
  seed(QStringLiteral("FREQ=WEEKLY"));
  QVariantMap o = on(kMon.addDays(7));
  o["rrule"] = QStringLiteral("FREQ=DAILY");
  app_->saveOccurrence(o, QStringLiteral("all"));

  EXPECT_EQ(dates(6).size(), 7);
}

TEST_F(TimeAudit, TheRuleCanBeRemovedForAll) {
  seed(QStringLiteral("FREQ=WEEKLY"));
  QVariantMap o = on(kMon.addDays(7));
  o["rrule"] = QString();
  app_->saveOccurrence(o, QStringLiteral("all"));

  EXPECT_EQ(dates(60).size(), 1);
  EXPECT_EQ(app_->events()->rowCount(), 1);
}

TEST_F(TimeAudit, TheRuleCanBeChangedForFollowing) {
  seed(QStringLiteral("FREQ=WEEKLY"));
  QVariantMap o = on(kMon.addDays(14));
  o["rrule"] = QStringLiteral("FREQ=DAILY");
  app_->saveOccurrence(o, QStringLiteral("following"));

  const QVector<QDate> d = dates(17);
  // Weekly Mon 21, Mon 28; then daily from Mon Oct 5 to Thu Oct 8.
  EXPECT_EQ(d, (QVector<QDate>{kMon, kMon.addDays(7), kMon.addDays(14), kMon.addDays(15), kMon.addDays(16), kMon.addDays(17)}));
}

// ── TIME-9: splitting a COUNT series keeps its length; moves survive ──

TEST_F(TimeAudit, SplittingACountedSeriesKeepsTheTotal) {
  seed(QStringLiteral("FREQ=DAILY;COUNT=10"));
  QVariantMap sixth = on(kMon.addDays(5));
  sixth["title"] = QStringLiteral("later ones");
  app_->saveOccurrence(sixth, QStringLiteral("following"));

  EXPECT_EQ(dates(40).size(), 10) << "5 before the split and 5 after, not 5 + 10";
}

TEST_F(TimeAudit, AMovedOccurrenceAfterASplitStaysMoved) {
  seed(QStringLiteral("FREQ=DAILY;COUNT=10"));
  QVariantMap eighth = on(kMon.addDays(7));
  eighth["start"] = 15.0;
  eighth["end"] = 16.0;
  app_->saveOccurrence(eighth, QStringLiteral("this"));

  QVariantMap fifth = on(kMon.addDays(4));
  fifth["title"] = QStringLiteral("renamed");
  app_->saveOccurrence(fifth, QStringLiteral("following"));

  EXPECT_NEAR(on(kMon.addDays(7)).value("start").toDouble(), 15.0, 1e-6) << "the moved occurrence must not revert";
  EXPECT_EQ(dates(40).size(), 10);
}

// ── TIME-10: the after-midnight piece of an overnight event ──

TEST_F(TimeAudit, DraggingTheAfterMidnightPieceShiftsTheHours) {
  QVariantMap d = app_->newEventDraft(22.0, kMon);
  d["date"] = kMon;
  d["endDate"] = kMon.addDays(1);
  d["start"] = 22.0;
  d["end"] = 2.0;
  app_->saveEvent(d);
  const QVariantMap o = app_->eventOccurrences(kMon, kMon.addDays(1)).value(0).toMap();

  app_->moveOccurrence(o, 1.0, QStringLiteral("this"));

  const QVariantMap after = app_->eventById(d.value("id").toString());
  EXPECT_EQ(after.value("date").toDate(), kMon);
  EXPECT_NEAR(after.value("start").toDouble(), 23.0, 1e-6);
  EXPECT_NEAR(after.value("end").toDouble(), 3.0, 1e-6);
}

// ── TIME-20 / TIME-25: deleting says so; redo says what it redid ──

TEST_F(TimeAudit, DeletingAnOccurrenceOffersUndo) {
  const QString id = seed(QStringLiteral("FREQ=WEEKLY"));
  QSignalSpy spy(app_.get(), &AppController::undoableToast);

  app_->deleteOccurrence(id, kMon.addDays(7), QStringLiteral("this"));
  app_->deleteOccurrence(id, kMon.addDays(14), QStringLiteral("following"));
  app_->deleteOccurrence(id, kMon, QStringLiteral("all"));

  EXPECT_EQ(spy.count(), 3);
}

TEST_F(TimeAudit, RedoDoesNotRepeatTheUndoMessage) {
  const QString id = seed(QString());
  app_->deleteEvent(id);
  app_->undo();
  QSignalSpy spy(app_.get(), &AppController::toast);
  app_->redo();

  ASSERT_GE(spy.count(), 1);
  EXPECT_FALSE(spy.last().at(0).toString().startsWith(QStringLiteral("Restored"))) << spy.last().at(0).toString().toStdString();
}

// ── TIME-18: re-import keeps what heap knows ──

TEST_F(TimeAudit, DelayedDigestRechecksTheSettingAndTheExactWorkspace) {
  const auto original = app_->activeProfileId();
  const auto at = QDateTime(QDate::currentDate(), QTime(14, 0));
  auto settings = quietNotif();
  settings["blockedDailyDigest"] = true;
  app_->setAppSettingsJson(settingsJson(settings));
  Task task;
  task.id = "SAME-1";
  task.status = "blocked";
  task.statusChangedAt = at.addDays(-4);
  app_->tasks()->reset({task});
  const auto other = app_->createProfile("Daily digest", "");
  ASSERT_FALSE(other.isEmpty());
  app_->setStatusCategory("review", "blocked");
  task.status = "review";
  app_->tasks()->reset({task});
  QSignalSpy notices(app_.get(), &AppController::safetyNotice);
  app_->startImmersion();
  app_->runAutomationAt(at);
  settings["blockedDailyDigest"] = false;
  app_->setAppSettingsJson(settingsJson(settings));
  app_->stopImmersion();
  app_->releaseImmersionHeld();
  app_->runAutomationAt(at.addSecs(60));
  EXPECT_TRUE(notices.isEmpty());
  settings["blockedDailyDigest"] = true;
  app_->setAppSettingsJson(settingsJson(settings));
  app_->runAutomationAt(at.addSecs(120));
  app_->runAutomationAt(at.addSecs(180));
  ASSERT_EQ(notices.size(), 2);
  EXPECT_NE(notices.first().at(4).toString(), notices.last().at(4).toString());
  task.scheduledAt = at.addDays(3);
  app_->tasks()->upsert(task);
  app_->setActiveProfileId(original);
  app_->moveTask(task.id, "done");
  app_->runAutomationAt(at.addDays(1));
  EXPECT_EQ(notices.size(), 2);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, AForeignTimerAlwaysKeepsItsOwnTaskDespiteALocalNamesake) {
  const auto origin = app_->activeProfileId();
  Task work;
  work.id = "TASK-1";
  work.title = "Build";
  work.status = "todo";
  work.timerStartedAt = QDateTime::currentDateTime().addSecs(-120);
  app_->tasks()->reset({work});
  app_->setTaskChecklistText(work.id, "- [x] old\n- [ ] resume");
  const auto other = app_->createProfile("Home timer", "");
  ASSERT_FALSE(other.isEmpty());
  Task home;
  home.id = work.id;
  home.title = "Personal";
  home.status = "todo";
  app_->tasks()->reset({home});
  const auto running = app_->runningTimer();
  EXPECT_EQ(running.value("profileId").toString(), origin);
  ASSERT_EQ(running.value("title").toString(), "Build");
  const auto summary = app_->endOfDaySummary().value("timers").toList();
  ASSERT_EQ(summary.size(), 1);
  EXPECT_EQ(summary.first().toMap().value("title").toString(), "Build");
  EXPECT_EQ(summary.first().toMap().value("profileId").toString(), origin);
  const auto focus = app_->companionData().value("activeTask").toMap();
  EXPECT_EQ(focus.value("title").toString(), "Build");
  EXPECT_EQ(focus.value("checklist").toList().size(), 2);
  app_->startImmersion();
  app_->stopTaskTimer(work.id, origin);
  EXPECT_TRUE(app_->runningTimer().isEmpty());
  EXPECT_EQ(app_->activeProfileId(), other);
  EXPECT_EQ(app_->tasks()->items().first(), home);
  EXPECT_EQ(app_->companionData().value("activeTask").toMap().value("title").toString(), "Build");
  app_->stopImmersion();
  app_->setActiveProfileId(origin);
  EXPECT_GE(app_->tasks()->items().first().trackedSeconds, 119);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, CombinedDayUsesEachTimersOwnStartAndProfileWorkflow) {
  const auto origin = app_->activeProfileId();
  app_->addStatus("Deploying", "#888888");
  const auto custom = app_->statuses().last().toMap().value("id").toString();
  app_->setStatusCategory("prog", "done");
  app_->setStatusCategory(custom, "prog");
  Task work;
  work.id = "TASK-SAME";
  work.title = "Work";
  work.status = custom;
  work.timerStartedAt = QDateTime::currentDateTime().addSecs(-150);
  work.trackedSeconds = 227;
  Task done;
  done.id = "ALREADY-DONE";
  done.status = "prog";
  app_->tasks()->reset({work, done});
  const auto other = app_->createProfile("Another workflow", "");
  ASSERT_FALSE(other.isEmpty());
  Task home;
  home.id = work.id;
  home.status = "todo";
  home.trackedSeconds = 99;
  app_->tasks()->reset({home});
  const auto rows = app_->todayData(QDate::currentDate(), true).value("inProgress").toList();
  ASSERT_EQ(rows.size(), 1);
  const auto found = rows.first().toMap();
  EXPECT_EQ(found.value("profileId").toString(), origin);
  EXPECT_EQ(found.value("title").toString(), work.title);
  EXPECT_EQ(found.value("category").toString(), "prog");
  EXPECT_EQ(found.value("trackedSeconds").toInt(), 227);
  EXPECT_EQ(found.value("startedAt").toDateTime(), work.timerStartedAt);
  EXPECT_EQ(app_->elapsedSecondsFor(work.id), 99);
  app_->stopTaskTimer(work.id, origin);
  app_->setActiveProfileId(origin);
  app_->setStatusCategory("prog", "prog");
  app_->deleteStatus(custom, "todo");
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, CompanionUsesTheColumnCategoryAndIgnoresAReassignedProg) {
  app_->addStatus("Deploying", "#888888");
  const auto custom = app_->statuses().last().toMap().value("id").toString();
  app_->setStatusCategory("prog", "done");
  app_->setStatusCategory(custom, "prog");
  Task closed;
  closed.id = "T-1";
  closed.status = "prog";
  Task work;
  work.id = "T-2";
  work.status = custom;
  app_->tasks()->reset({closed, work});
  const auto active = app_->companionData().value("activeTask").toMap();
  EXPECT_EQ(active.value("id").toString(), work.id);
  EXPECT_EQ(active.value("category").toString(), "prog");
  app_->setStatusCategory("prog", "prog");
  app_->deleteStatus(custom, "todo");
}

TEST_F(TimeAudit, ThreeDueRemindersInTwoProfilesHaveThreeIndependentAddresses) {
  const auto original = app_->activeProfileId();
  const auto at = QDateTime::currentDateTime().addSecs(-600);
  Task t;
  t.id = "SAME-1";
  t.status = "todo";
  t.title = "Work";
  t.local.remindAt = at;
  t.local.reminder = true;
  app_->tasks()->reset({t});
  const auto other = app_->createProfile("Reminder home", "");
  ASSERT_FALSE(other.isEmpty());
  t.title = "Personal";
  app_->tasks()->reset({t});
  t.id = "LOCAL-2";
  app_->tasks()->upsert(t);
  t.id = "OLD-3";
  t.local.remindAt = at.addSecs(-13LL * 3600);
  app_->tasks()->upsert(t);
  const auto& reminders = QSignalSpy(app_.get(), &AppController::reminderToast);
  app_->startImmersion();
  const auto now = at.addSecs(600);
  app_->runAutomationAt(now);
  app_->runAutomationAt(now.addSecs(60));
  EXPECT_EQ(app_->immersionHeldCount(), 3);
  EXPECT_EQ(reminders.size(), 0);
  app_->stopImmersion();
  app_->releaseImmersionHeld();
  ASSERT_EQ(reminders.size(), 3);
  QSet<QString> ids;
  QString work;
  for(const auto& item : reminders) {
    ids.insert(item.at(0).toString());
    if(item.at(1).toString().startsWith("Work")) {
      work = item.at(0).toString();
    }
  }
  EXPECT_EQ(ids.size(), 3);
  app_->runAutomationAt(now.addSecs(120));
  ASSERT_EQ(reminders.size(), 3);
  ASSERT_FALSE(work.isEmpty());
  app_->setActiveProfileId(original);
  auto changed = app_->tasks()->items().first();
  changed.local.remindAt = now.addSecs(3600);
  app_->tasks()->upsert(changed);
  app_->setActiveProfileId(other);
  app_->reminderAction(work, "done");
  EXPECT_EQ(app_->activeProfileId(), other);
  EXPECT_EQ(app_->taskById("SAME-1").value("status").toString(), "todo");
  app_->setActiveProfileId(original);
  EXPECT_EQ(app_->taskById("SAME-1").value("status").toString(), "todo");
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, ExpiredManualSignalDoesNotReplaceTheExistingTime) {
  Task task;
  task.id = "LATE-1";
  task.status = "todo";
  const auto now = QDateTime(kMon, QTime(13, 0));
  task.local.remindAt = now.addSecs(3600);
  app_->tasks()->reset({task});
  EXPECT_FALSE(app_->setTaskReminderAt(task.id, "вчера 12:00", now));
  EXPECT_EQ(app_->tasks()->items().first().local.remindAt, task.local.remindAt);
  EXPECT_TRUE(app_->reminderCapture("напомни проверить вчера 12:00", now).value("expired").toBool());
}

TEST_F(TimeAudit, AScratchpadEditorCannotOverwriteChangesMadeSinceItOpened) {
  const auto original = app_->activeProfileId();
  const auto scratch = app_->createProfile("Scratchpad owner", "");
  ASSERT_FALSE(scratch.isEmpty());
  const auto id = app_->scratchpadNoteId();
  app_->setScratchpadText("original");
  const auto doc = app_->scratchpadDocument();
  app_->setNoteBody(id, "from Notes");
  const auto count = app_->notes()->rowCount();
  EXPECT_FALSE(app_->saveScratchpad(doc, "from Companion"));
  EXPECT_EQ(app_->scratchpadText(), "from Notes");
  ASSERT_EQ(app_->notes()->rowCount(), count + 1);
  bool found = false;
  for(const auto& note : app_->notes()->items()) {
    if(note.id != id && note.body == "from Companion") {
      found = true;
    }
  }
  EXPECT_TRUE(found);
  app_->setActiveProfileId(original);
  EXPECT_FALSE(app_->saveScratchpad(doc, "stale callback"));
  app_->deleteProfile(scratch);
}

TEST_F(TimeAudit, AQueuedCaptureBelongsToTheWorkspaceThatOpenedIt) {
  const auto original = app_->activeProfileId();
  const auto other = app_->createProfile("Capture draft profile", "");
  ASSERT_FALSE(other.isEmpty());
  app_->setActiveProfileId(original);
  app_->saveCaptureDraft(original, {{"text", "Incident"}, {"picked", other}, {"dismissed", true}});
  app_->setActiveProfileId(other);
  EXPECT_TRUE(app_->captureDraftFor(original).isEmpty());
  EXPECT_TRUE(app_->captureDraftProfiles().contains(original));
  app_->setActiveProfileId(original);
  EXPECT_EQ(app_->captureDraftFor(original)["picked"].toString(), other);
  app_->saveCaptureDraft(original, {});
  EXPECT_FALSE(app_->captureDraftProfiles().contains(original));
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, CaptureAndWidgetDraftsSurviveRestartAndUndoButNeverAReusedProfileName) {
  const auto original = app_->activeProfileId();
  const auto name = QStringLiteral("Capture lifetime 014");
  const auto owner = app_->createProfile(name);
  ASSERT_FALSE(owner.isEmpty());
  const auto widget = QStringLiteral("screen/a");
  const auto sibling = QStringLiteral("screen/b");
  ASSERT_TRUE(app_->saveCaptureDraft(owner, {{"text", "Console draft"}, {"priority", "P1"}}));
  ASSERT_TRUE(app_->saveCaptureDraft(owner, {{"text", "First review"}, {"review", true}}, widget));
  ASSERT_TRUE(app_->saveCaptureDraft(owner, {{"text", "Private branch"}}, sibling));
  app_->setQuickNoteDraft("Thinking", {}, {}, owner);
  app_->flushSave();
  app_.reset();
  app_ = std::make_unique<AppController>();
  ASSERT_EQ(app_->activeProfileId(), owner);
  EXPECT_EQ(app_->captureDraftFor(owner).value("text"), "Console draft");
  EXPECT_TRUE(app_->captureDraftFor(owner, widget).value("review").toBool());
  EXPECT_EQ(app_->quickNoteDraft().value("text"), "Thinking");
  ASSERT_TRUE(app_->saveCaptureDraft(owner, {{"text", "Edited"}}, widget));
  EXPECT_FALSE(app_->saveCaptureDraft(owner, {}, widget, "First review"));
  EXPECT_EQ(app_->captureDraftFor(owner, widget).value("text"), "Edited");

  app_->setActiveProfileId(original);
  EXPECT_TRUE(app_->captureDraftFor(owner, widget).isEmpty());
  EXPECT_TRUE(app_->saveCaptureDraft(owner, {}, widget, "Edited"));
  app_->deleteProfile(owner);
  EXPECT_FALSE(app_->captureDraftProfiles().contains(owner));
  EXPECT_FALSE(app_->saveCaptureDraft(owner, {{"text", "late"}}));
  app_->undo();
  app_->setActiveProfileId(owner);
  ASSERT_EQ(app_->activeProfileId(), owner);
  EXPECT_EQ(app_->captureDraftFor(owner).value("priority"), "P1");
  EXPECT_TRUE(app_->captureDraftFor(owner, widget).isEmpty());
  EXPECT_EQ(app_->captureDraftFor(owner, sibling).value("text"), "Private branch");
  EXPECT_EQ(app_->quickNoteDraft().value("text"), "Thinking");

  app_->deleteProfile(owner);
  ASSERT_EQ(app_->createProfile(name), owner);
  EXPECT_TRUE(app_->captureDraftFor(owner).isEmpty());
  EXPECT_TRUE(app_->captureDraftFor(owner, sibling).isEmpty());
  EXPECT_TRUE(app_->quickNoteDraft().isEmpty());
  app_->setActiveProfileId(original);
  app_->deleteProfile(owner);
}

TEST_F(TimeAudit, MixedCaptureCommitsOnlyValidRowsAndUndoesBothProfilesTogether) {
  const auto original = app_->activeProfileId();
  const auto other = app_->createProfile("CaptureHome", "");
  ASSERT_FALSE(other.isEmpty());
  app_->setActiveProfileId(original);
  const auto before = app_->tasks()->items().size();
  const QVariantList rows = {
      QVariantMap{{"raw", "Prepare deploy"}, {"profileId", original}, {"valid", true}},
      QVariantMap{{"raw", "Check calendar +CaptureHome"}, {"profileId", other}, {"valid", true}},
      QVariantMap{
          {"raw", "remind me buy milk tomorrow at 15:00 +CaptureHome"}, {"profileId", other}, {"kind", "reminder"}, {"valid", true}},
      QVariantMap{{"raw", "tomorrow"}, {"profileId", original}, {"valid", false}}};
  const auto saved = app_->saveCaptureBatch(rows, QDateTime(kMon, QTime(13, 0)), "todo", "Captured %1");
  EXPECT_EQ(saved.value("saved").toInt(), 3);
  EXPECT_EQ(saved.value("remaining").toStringList(), QStringList{"tomorrow"});
  EXPECT_EQ(app_->activeProfileId(), original);
  EXPECT_EQ(app_->tasks()->items().size(), before + 1);
  app_->setActiveProfileId(other);
  ASSERT_EQ(app_->tasks()->items().size(), 2);
  int reminders = 0;
  for(const auto& item : app_->tasks()->items()) {
    if(item.local.reminder && item.local.remindAt.isValid()) {
      ++reminders;
    }
  }
  EXPECT_EQ(reminders, 1);
  app_->setActiveProfileId(original);
  app_->undo();
  EXPECT_EQ(app_->tasks()->items().size(), before);
  app_->setActiveProfileId(other);
  EXPECT_TRUE(app_->tasks()->items().isEmpty());
  app_->setActiveProfileId(original);
  app_->redo();
  EXPECT_EQ(app_->tasks()->items().size(), before + 1);
  app_->setActiveProfileId(other);
  EXPECT_EQ(app_->tasks()->items().size(), 2);
  app_->setActiveProfileId(original);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, MovingAReminderRejectsStaleRowsAndDoesNotMutateThePlan) {
  const QDateTime when(QDate::currentDate().addDays(2), QTime(13, 30));
  Task t;
  t.id = "SAME-1";
  t.status = "todo";
  t.title = "Check release";
  t.local.remindAt = when;
  t.local.reminder = true;
  app_->tasks()->reset({t});
  const auto reminders = app_->todayData(when.date(), true).value("reminders").toList();
  ASSERT_EQ(reminders.size(), 1);
  auto row = reminders.first().toMap();
  const auto owner = app_->activeProfileId();
  ASSERT_EQ(row.value("ownerId").toString(), owner);
  row["profileId"] = row.value("ownerId");
  const auto other = app_->createProfile("Reminder keyboard", "");
  ASSERT_FALSE(other.isEmpty());
  app_->tasks()->reset({t});
  EXPECT_FALSE(app_->addCapturedReminder(row, when.addDays(1)));
  EXPECT_EQ(app_->tasks()->items().first(), t);
  app_->tasks()->reset({});  // The other profile's original alarm would also ring.
  app_->setActiveProfileId(owner);
  EXPECT_FALSE(app_->addCapturedReminder(row, when.addDays(-3)));
  ASSERT_TRUE(app_->addCapturedReminder(row, when.addDays(1)));
  EXPECT_FALSE(app_->addCapturedReminder(row, when.addDays(2)));
  EXPECT_FALSE(app_->tasks()->items().first().scheduledAt.isValid());
  EXPECT_EQ(app_->tasks()->items().first().local.remindAt, when.addDays(1));
  const QSignalSpy remindersShown(app_.get(), &AppController::reminderToast);
  app_->runAutomationAt(when);
  EXPECT_EQ(remindersShown.size(), 0);
  app_->runAutomationAt(when.addDays(1));
  EXPECT_EQ(remindersShown.size(), 1);
  app_->undo();
  EXPECT_EQ(app_->tasks()->items().first().local.remindAt, when);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, ABlockAlertMovesOnlyItsOwnersReservationAndKeepsTheVisibleFocusSession) {
  auto notif = quietNotif();
  notif["taskBlockReminders"] = true;
  app_->setAppSettingsJson(settingsJson(notif, {{"todayScope", "all"}, {"workDays", QJsonArray{1, 2, 3, 4, 5, 6, 7}}}));
  app_->setWorkdayStart(9);
  app_->setWorkdayEnd(18);
  const auto today = QDate::currentDate();
  const auto owner = app_->activeProfileId();
  Task t;
  t.id = "SAME-1";
  t.title = "Work review";
  t.estimateMinutes = 30;
  t.status = "todo";
  app_->tasks()->reset({t});
  app_->scheduleTask(t.id, 10, today);
  ASSERT_EQ(app_->events()->items().size(), 1);
  const auto reservation = app_->events()->items().first();
  const auto initial = app_->tasks()->items().first().scheduledAt;
  const auto route = heap::notify::routingId("taskBlock", heap::notify::occurrenceRef(owner, t.id, initial));
  // No room today, even if the test runs before work starts.
  CalEvent full;
  full.id = "all-day";
  full.date = today;
  full.allDay = true;
  full.transparency = "OPAQUE";
  app_->events()->upsert(full);

  const auto other = app_->createProfile("Visible during alert", "");
  ASSERT_FALSE(other.isEmpty());
  t.title = "Personal review";
  t.scheduledAt = QDateTime(today.addDays(1), QTime(9, 0));
  t.scheduledHasTime = true;
  app_->tasks()->reset({t});
  app_->startImmersion(t.id);
  const auto visible = app_->tasks()->items().first();
  const QSignalSpy switches(app_.get(), &AppController::activeProfileChanged);
  const QSignalSpy opens(app_.get(), &AppController::openTaskRequested);
  const QSignalSpy offered(app_.get(), &AppController::freeWindowMissing);
  app_->reminderAction(route, "nextWindow");
  ASSERT_EQ(offered.size(), 1);
  const auto offer = offered.first().last().toMap();
  EXPECT_EQ(offered.first().at(3).toDate(), today.addDays(1));
  EXPECT_DOUBLE_EQ(offered.first().at(4).toDouble(), 9.5);
  EXPECT_EQ(opens.size(), 0);
  EXPECT_EQ(switches.size(), 0);
  ASSERT_TRUE(app_->acceptFreeWindow(offer, false));
  EXPECT_FALSE(app_->acceptFreeWindow(offer, false));  // already moved
  EXPECT_EQ(app_->eventById(reservation.id).value("date").toDate(), today.addDays(1));
  EXPECT_DOUBLE_EQ(app_->eventById(reservation.id).value("start").toDouble(), 9.5);
  EXPECT_EQ(app_->tasks()->items().first(), visible);
  EXPECT_TRUE(app_->immersion());
  EXPECT_EQ(app_->activeProfileId(), other);
  app_->undo();
  EXPECT_EQ(app_->eventById(reservation.id).value("date").toDate(), today);
  EXPECT_DOUBLE_EQ(app_->eventById(reservation.id).value("start").toDouble(), 10);
  EXPECT_EQ(app_->tasks()->items().first(), visible);
  EXPECT_EQ(switches.size(), 0);
  app_->stopImmersion();
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, initial);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, AFreeWindowOfferCannotOverwriteANewMeetingOrANewerPlanAfterSwitchingProfiles) {
  app_->setAppSettingsJson(settingsJson(quietNotif(), {{"workDays", QJsonArray{1, 2, 3, 4, 5, 6, 7}}}));
  const auto owner = app_->activeProfileId();
  const auto date = QDate::currentDate().addDays(3);
  Task task;
  task.id = "T-1";
  task.title = "Verify ETA";
  task.status = "todo";
  app_->tasks()->reset({task});
  CalEvent busy;
  busy.id = "occupied";
  busy.date = date;
  busy.allDay = true;
  busy.transparency = "OPAQUE";
  app_->events()->upsert(busy);
  const QSignalSpy offered(app_.get(), &AppController::freeWindowMissing);
  app_->scheduleTaskAtNextFreeSlot(task.id, date);
  ASSERT_EQ(offered.size(), 1);
  const auto offer = offered.first().last().toMap();
  const auto other = app_->createProfile("Offer has a different owner", "");
  ASSERT_FALSE(other.isEmpty());
  app_->tasks()->reset({task});
  busy.id = "new-meeting";
  busy.date = date.addDays(1);
  app_->events()->upsert(busy);
  EXPECT_FALSE(app_->acceptFreeWindow(offer, false));
  EXPECT_FALSE(app_->tasks()->items().first().scheduledAt.isValid());
  app_->events()->removeById(busy.id);
  app_->setActiveProfileId(owner);
  EXPECT_FALSE(app_->tasks()->items().first().scheduledAt.isValid());
  const auto newer = QDateTime(date.addDays(3), QTime(10, 0));
  ASSERT_TRUE(app_->rescheduleTask(task.id, "scheduled", newer, true));
  app_->setActiveProfileId(other);
  EXPECT_FALSE(app_->acceptFreeWindow(offer, false));
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, newer);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, ExistingTicketGetsOnlyItsLocalReminderAndUndo) {
  auto task = app_->newTaskDraft("todo");
  task["id"] = "OPS-8";
  task["title"] = "Do not replace this title";
  ASSERT_TRUE(app_->saveTask(task));
  const auto parsed = app_->captureParse("OPS-8 remind me tomorrow");
  const auto matches = parsed.value("ticketMatches").toList();
  ASSERT_EQ(matches.size(), 1);
  const auto at = QDateTime(kMon, QTime(16, 20));
  ASSERT_TRUE(app_->addCapturedReminder(matches.first().toMap(), at));
  EXPECT_FALSE(app_->addCapturedReminder(matches.first().toMap(), at.addSecs(3600)));
  EXPECT_EQ(app_->taskById("OPS-8").value("title"), task.value("title"));
  EXPECT_EQ(app_->taskById("OPS-8").value("remindAt").toDateTime(), at);
  app_->undo();
  EXPECT_FALSE(app_->taskById("OPS-8").value("remindAt").toDateTime().isValid());
}

TEST_F(TimeAudit, ResolveTheActualMovedOccurrenceAcrossMonthsWithoutOpeningTheSeries) {
  CalEvent master;
  master.id = "master";
  master.date = kMon;
  master.start = 9;
  master.end = 10;
  master.rrule = "FREQ=WEEKLY";
  master.exdates = {kMon.addDays(7)};
  CalEvent moved = master;
  moved.id = "exception";
  moved.rrule.clear();
  moved.masterId = master.id;
  moved.originalDate = kMon;
  moved.date = kMon.addDays(56);
  moved.start = 11;
  moved.end = 12;
  app_->events()->reset({master, moved});
  EXPECT_EQ(app_->resolveEventOccurrence(master.id, kMon).value("id").toString(), moved.id);
  EXPECT_EQ(app_->resolveEventOccurrence(moved.id, kMon).value("date").toDate(), moved.date);
  EXPECT_TRUE(app_->resolveEventOccurrence(master.id, kMon.addDays(7)).isEmpty());
  EXPECT_EQ(app_->resolveEventOccurrence(master.id, moved.date).value("id").toString(), master.id);
  EXPECT_EQ(app_->resolveEventOccurrence(master.id, moved.date).value("start").toDouble(), 9);
  EXPECT_TRUE(app_->resolveEventOccurrence(moved.id, moved.date).isEmpty());
}

TEST_F(TimeAudit, MixedCaptureBooksOnlySelectedRowsAndKeepsEventsAndTasksTogetherOnUndo) {
  const auto profile = app_->activeProfileId();
  const auto other = app_->createProfile("TravelMeetings", "");
  ASSERT_FALSE(other.isEmpty());
  app_->setActiveProfileId(profile);
  const auto beforeTasks = app_->tasks()->rowCount();
  const auto beforeEvents = app_->events()->rowCount();
  const auto at = QDateTime(kMon, QTime(9, 0));
  const QVariantList rows = {
      QVariantMap{{"raw", "Release sync tomorrow 11:30-12:15 +TravelMeetings"}, {"profileId", other}, {"valid", true}, {"book", true}},
      QVariantMap{{"raw", "Check the pipeline tomorrow at 17:15"}, {"profileId", profile}, {"valid", true}},
      QVariantMap{{"raw", "Draft release notes"}, {"profileId", profile}, {"valid", true}},
      QVariantMap{
          {"raw", "Broken series tomorrow at 13:15"}, {"profileId", profile}, {"valid", true}, {"book", true}, {"rule", "FREQ=INVALID"}}};
  const auto result = app_->saveCaptureBatch(rows, at, "todo", "Captured %1");
  EXPECT_EQ(result.value("saved").toInt(), 3);
  EXPECT_EQ(result.value("remaining").toStringList().size(), 1);
  EXPECT_EQ(app_->activeProfileId(), profile);
  ASSERT_EQ(app_->events()->rowCount(), beforeEvents + 1);
  EXPECT_EQ(app_->tasks()->rowCount(), beforeTasks + 2);
  const auto meeting = app_->events()->items().last();
  EXPECT_FALSE(meeting.id.isEmpty());
  EXPECT_EQ(meeting.profileId, other);
  EXPECT_EQ(meeting.start, 11.5);
  EXPECT_EQ(meeting.end, 12.25);
  app_->undo();
  EXPECT_EQ(app_->tasks()->rowCount(), beforeTasks);
  EXPECT_LT(app_->events()->indexOfId(meeting.id), 0);
  app_->redo();
  ASSERT_GE(app_->events()->indexOfId(meeting.id), 0);
  app_->setActiveProfileId(other);
  EXPECT_EQ(app_->taskById(meeting.taskId).value("id"), meeting.taskId);
  app_->setActiveProfileId(profile);
  app_->undo();
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, RefusedMeetingCannotLeaveALoneTask) {
  const auto task = app_->quickTaskDraft("Sync tomorrow at 15:00");
  auto meeting = app_->newEventDraft(15, kMon);
  meeting["taskId"] = task["id"];
  meeting["rrule"] = "FREQ=INVALID";
  EXPECT_FALSE(app_->saveCapturedTask(task, meeting));
  EXPECT_TRUE(app_->taskById(task["id"].toString()).isEmpty());
}

TEST_F(TimeAudit, ReopeningAndCompletingASelfReminderDoesNotDuplicateTomorrow) {
  const auto day = QDate::currentDate().addDays(3);
  auto draft = app_->newTaskDraft("todo");
  draft["title"] = "Review deployment";
  draft["reminder"] = true;
  draft["remindAt"] = QDateTime(day, QTime(22, 30));
  draft["recurrence"] = "every:day";
  const auto id = draft["id"].toString();
  ASSERT_TRUE(app_->saveTask(draft));
  app_->moveTask(id, "done");
  app_->moveTask(id, "todo");
  app_->moveTask(id, "done");
  int count = 0;
  for(const auto& item : app_->tasks()->items()) {
    if(item.title == "Review deployment" && item.local.remindAt.date() == day.addDays(1)) {
      ++count;
    }
  }
  EXPECT_EQ(count, 1);
}

TEST_F(TimeAudit, ReimportKeepsTypeAndAttendees) {
  QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("a.ics"));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::WriteOnly));
  f.write("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:ev-x\r\nDTSTART:20260921T100000\r\nSUMMARY:x\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n");
  f.close();
  app_->importIcs(QUrl::fromLocalFile(path));
  QVariantMap e = app_->eventById(QStringLiteral("ev-x"));
  e["type"] = QStringLiteral("focus");
  e["attendees"] = QStringLiteral("Ann");
  app_->saveEvent(e);

  app_->importIcs(QUrl::fromLocalFile(path));

  const QVariantMap back = app_->eventById(QStringLiteral("ev-x"));
  EXPECT_EQ(back.value("type").toString(), QStringLiteral("focus"));
  EXPECT_EQ(back.value("attendees").toString(), QStringLiteral("Ann"));
}

TEST_F(TimeAudit, AFileThatIsNotACalendarIsAnError) {
  QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("notes.ics"));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::WriteOnly));
  f.write("just some notes\n");
  f.close();

  const QVariantMap r = app_->importIcs(QUrl::fromLocalFile(path));
  EXPECT_FALSE(r.value("error").toString().isEmpty());
}

// ── TIME-25 (audit 2026-09-30): another heap's ev-2 is not ours ──

TEST_F(TimeAudit, AnotherHeapsEventWithOurIdIsANewEvent) {
  const QString id = seed(QString());
  const QString title = app_->eventById(id).value("title").toString();
  QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("colleague.ics"));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::WriteOnly));
  f.write(QStringLiteral("BEGIN:VCALENDAR\r\nPRODID:-//heap//EN\r\nBEGIN:VEVENT\r\nUID:%1@0123456789ab.heap\r\n"
                         "DTSTART:20261105T100000\r\nSUMMARY:Colleague's design review\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
              .arg(id)
              .toUtf8());
  f.close();

  const QVariantMap r = app_->importIcs(QUrl::fromLocalFile(path));

  EXPECT_EQ(r.value("imported").toInt(), 1);
  EXPECT_EQ(r.value("updated").toInt(), 0);
  EXPECT_EQ(app_->events()->rowCount(), 2);
  EXPECT_EQ(app_->eventById(id).value("title").toString(), title) << "our own event is left alone";
}

TEST_F(TimeAudit, OurOwnExportComesBackAsAnUpdate) {
  const QString id = seed(QString());
  QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("mine.ics"));
  ASSERT_TRUE(app_->exportIcsToFile(QUrl::fromLocalFile(path)));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  const QString text = QString::fromUtf8(f.readAll());
  f.close();
  EXPECT_TRUE(text.contains(QStringLiteral("UID:") + id + QLatin1Char('@') + app_->icsUidDomain())) << text.toStdString();

  const QVariantMap r = app_->importIcs(QUrl::fromLocalFile(path));

  EXPECT_EQ(r.value("imported").toInt(), 0);
  EXPECT_EQ(r.value("updated").toInt(), 1);
  EXPECT_EQ(app_->events()->rowCount(), 1);
}

// ── TIME-7 / TASKS-17: today moves ──

TEST_F(TimeAudit, TodayMovesAndASelectionOnTodayFollows) {
  const QDate was = app_->today();
  app_->setSelectedDate(was);
  QSignalSpy spy(app_.get(), &AppController::todayChanged);

  app_->refreshToday(was.addDays(1));

  EXPECT_EQ(spy.count(), 1);
  EXPECT_EQ(app_->today(), was.addDays(1));
  EXPECT_EQ(app_->selectedDate(), was.addDays(1));
}

TEST_F(TimeAudit, ASelectionElsewhereStaysPut) {
  const QDate was = app_->today();
  app_->setSelectedDate(was.addDays(10));
  app_->refreshToday(was.addDays(1));
  EXPECT_EQ(app_->selectedDate(), was.addDays(10));
}

// ── TIME-5 / TIME-21 / PLAT-10: reminders ──

namespace {

QJsonObject meetings(bool quiet = false) {
  QJsonObject n = quietNotif();
  n["meetingReminders"] = true;
  n["meetingLead"] = 5;
  n["quietHours"] = quiet;
  n["quietFrom"] = QStringLiteral("19:00");
  n["quietTo"] = QStringLiteral("09:00");
  return n;
}

int meetingCount(const QSignalSpy& spy) {
  int n = 0;
  for(const QList<QVariant>& args : spy) {
    if(args.at(2).toString() == QStringLiteral("meeting")) {
      ++n;
    }
  }
  return n;
}

}  // namespace

TEST_F(TimeAudit, LocalAlarmsFollowOneOffMovesButStayOnOneDayOfASeries) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  CalEvent daily;
  daily.id = "sub:work:daily";
  daily.title = "Morning";
  daily.date = kMon;
  daily.start = 10;
  daily.end = 11;
  daily.rrule = "FREQ=DAILY";
  daily.reminderMinutes = CalEvent::kReminderOff;
  auto other = daily;
  other.id = "sub:home:daily";
  auto once = daily;
  once.id = "sub:work:once";
  once.title = "Planning";
  once.rrule.clear();
  once.start = 11;
  once.end = 12;
  app_->events()->reset({daily, other, once});
  ASSERT_TRUE(app_->setLocalCalendarAlarm(daily.id, kMon, 20));
  ASSERT_TRUE(app_->setLocalCalendarAlarm(once.id, kMon, 20));
  once.date = kMon.addDays(1);
  app_->events()->upsert(once);
  const QSignalSpy spy(app_.get(), &AppController::notification);
  app_->runAutomationAt(QDateTime(kMon, QTime(9, 41)));
  EXPECT_EQ(meetingCount(spy), 1);
  app_->runAutomationAt(QDateTime(kMon, QTime(10, 41)));
  EXPECT_EQ(meetingCount(spy), 1);
  app_->runAutomationAt(QDateTime(once.date, QTime(9, 41)));
  EXPECT_EQ(meetingCount(spy), 1);
  app_->runAutomationAt(QDateTime(once.date, QTime(10, 41)));
  EXPECT_EQ(meetingCount(spy), 2);
  ASSERT_TRUE(app_->setLocalCalendarAlarm(daily.id, kMon, CalEvent::kReminderDefault));
  ASSERT_TRUE(app_->setLocalCalendarAlarm(once.id, once.date, CalEvent::kReminderDefault));
}

TEST_F(TimeAudit, PersonalAlarmFollowsOnlyTheMovedSubscriptionOccurrenceAcrossRefreshAndRestart) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  CalEvent master;
  master.id = "sub:office:private-alarm";
  master.title = "Late sync";
  master.date = kMon;
  master.start = 10;
  master.end = 11;
  master.reminderMinutes = 5;
  master.rrule = "FREQ=WEEKLY";
  auto second = master;
  second.id = "sub:home:private-alarm";
  second.reminderMinutes = CalEvent::kReminderOff;
  app_->events()->reset({master, second});
  ASSERT_TRUE(app_->setLocalCalendarAlarm(master.id, kMon, 30));
  EXPECT_EQ(app_->localCalendarAlarm(master.id, kMon), 30);
  EXPECT_EQ(app_->localCalendarAlarm(master.id, kMon.addDays(7)), CalEvent::kReminderDefault);
  EXPECT_EQ(app_->localCalendarAlarm(second.id, kMon), CalEvent::kReminderDefault);
  EXPECT_EQ(app_->eventById(master.id).value("reminderMinutes").toInt(), 5);
  app_->flushSave();
  app_.reset();
  app_ = std::make_unique<AppController>();
  app_->setAppSettingsJson(settingsJson(meetings()));
  auto moved = master;
  moved.id = "sub:office:private-alarm-exception";
  moved.rrule.clear();
  moved.masterId = master.id;
  moved.originalDate = kMon;
  moved.date = kMon.addDays(1);
  ASSERT_EQ(app_->replaceSubscriptionEvents("office", {master, moved}), 1);
  EXPECT_EQ(app_->localCalendarAlarm(moved.id, kMon), 30);
  EXPECT_FALSE(app_->setLocalCalendarAlarm(master.id, kMon, 45));
  const auto& spy = QSignalSpy(app_.get(), &AppController::notification);
  app_->runAutomationAt(QDateTime(kMon, QTime(9, 31)));
  EXPECT_EQ(meetingCount(spy), 0);
  app_->runAutomationAt(QDateTime(moved.date, QTime(9, 31)));
  EXPECT_EQ(meetingCount(spy), 1);
  app_->runAutomationAt(QDateTime(kMon.addDays(7), QTime(9, 31)));
  EXPECT_EQ(meetingCount(spy), 1);
  app_->runAutomationAt(QDateTime(kMon.addDays(7), QTime(9, 56)));
  EXPECT_EQ(meetingCount(spy), 2);
  ASSERT_TRUE(app_->setLocalCalendarAlarm(moved.id, kMon, CalEvent::kReminderDefault));
  EXPECT_EQ(app_->localCalendarAlarm(moved.id, kMon), CalEvent::kReminderDefault);
}

TEST_F(TimeAudit, HeldMeetingStillHasItsOwnActionsInTheWindowAndLog) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  app_->setSafetySetting("immersion", true);
  app_->setSafetySetting("immersionPassMeetings", false);
  seed({}, 10.0, 10.5);
  auto event = app_->events()->items().first();
  event.conferenceUrl = "https://meet.example.invalid/private/first";
  app_->events()->upsert(event);
  app_->startImmersion();
  QSignalSpy prompts(app_.get(), &AppController::reminderToast);
  app_->runAutomationAt(QDateTime(kMon, QTime(9, 56)));
  EXPECT_EQ(prompts.count(), 0);
  app_->stopImmersion();
  app_->releaseImmersionHeld();
  ASSERT_EQ(prompts.count(), 1);
  const auto route = prompts.first().first().toString();
  QStringList actions;
  for(const auto& option : app_->reminderOptions(route)) {
    actions << option.toMap().value("id").toString();
  }
  EXPECT_EQ(actions, (QStringList{"open", "join", "snoozeShort"}));
  bool logged = false;
  for(const auto& entry : app_->eventLog()) {
    if(entry.toMap().value("route").toString() == "reminder/" + route) {
      logged = true;
    }
  }
  EXPECT_TRUE(logged);
  EXPECT_FALSE(route.contains("private"));
  const auto& opened = QSignalSpy(app_.get(), &AppController::openEventRequested);
  app_->reminderAction(route, "open");
  ASSERT_EQ(opened.count(), 1);
  event.conferenceUrl = "https://meet.example.invalid/private/second";
  app_->events()->upsert(event);
  app_->reminderAction(route, "open");
  EXPECT_EQ(opened.count(), 1);
}

TEST_F(TimeAudit, MeetingAlertOpensTheSameOccurrenceAfterRestartAndChangedLinksCancelItsSnooze) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  const auto today = QDate::currentDate().addDays(1);
  auto event = app_->newEventDraft(10, today.addDays(-7));
  event["rrule"] = "FREQ=WEEKLY";
  event["title"] = "Review";
  app_->saveEvent(event);
  ASSERT_EQ(app_->events()->rowCount(), 1);
  auto original = app_->events()->items().first();
  original.conferenceUrl = "https://meet.example.invalid/private/first";
  app_->events()->upsert(original);
  const auto tick = QDateTime(today, QTime(9, 56));
  const auto& spy = QSignalSpy(app_.get(), &AppController::notification);
  app_->runAutomationAt(tick);
  ASSERT_EQ(meetingCount(spy), 1);
  QString route;
  for(const auto& row : spy) {
    if(row.at(2).toString() == "meeting") {
      route = row.at(3).toString();
    }
  }
  EXPECT_FALSE(route.contains("private"));
  ASSERT_FALSE(route.isEmpty());
  app_->snoozeReminderAt(route, 1, tick);
  app_->flushSave();
  app_.reset();
  app_ = std::make_unique<AppController>();
  const auto& open = QSignalSpy(app_.get(), &AppController::openEventRequested);
  app_->reminderAction(route, "open");
  ASSERT_EQ(open.count(), 1);
  EXPECT_EQ(open.at(0).at(0).toString(), event.value("id").toString());
  EXPECT_EQ(open.at(0).at(1).toDate(), today);
  EXPECT_EQ(open.at(0).at(2).toDate(), today);
  auto changed = app_->events()->items().first();
  changed.conferenceUrl = "https://meet.example.invalid/private/second";
  app_->events()->upsert(changed);
  const auto& after = QSignalSpy(app_.get(), &AppController::notification);
  app_->runAutomationAt(tick.addSecs(60));
  EXPECT_EQ(meetingCount(after), 0);
}

TEST_F(TimeAudit, EveryOccurrenceOfASeriesReminds) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  seed(QStringLiteral("FREQ=DAILY"), 10.0, 10.5);
  QSignalSpy spy(app_.get(), &AppController::notification);

  app_->runAutomationAt(QDateTime(kMon.addDays(3), QTime(9, 56)));

  EXPECT_EQ(meetingCount(spy), 1) << "today's occurrence of a series used to be silent";
}

TEST_F(TimeAudit, ADeletedOccurrenceDoesNotRemind) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  const QString id = seed(QStringLiteral("FREQ=DAILY"), 10.0, 10.5);
  app_->deleteOccurrence(id, kMon, QStringLiteral("this"));
  QSignalSpy spy(app_.get(), &AppController::notification);

  app_->runAutomationAt(QDateTime(kMon, QTime(9, 56)));

  EXPECT_EQ(meetingCount(spy), 0);
}

TEST_F(TimeAudit, ARestartDoesNotRemindAgain) {
  // Near the real date: the list on disk forgets what is days old.
  const QDate day = QDate::currentDate().addDays(1);
  app_->setAppSettingsJson(settingsJson(meetings()));
  seed(QString(), 10.0, 10.5, day);
  app_->runAutomationAt(QDateTime(day, QTime(9, 56)));
  app_->flushSave();

  // A fresh controller reads the sent list back from disk.
  const QString json = settingsJson(meetings());
  app_.reset();
  app_ = std::make_unique<AppController>();
  app_->setAppSettingsJson(json);
  ASSERT_FALSE(app_->eventOccurrences(day, day).isEmpty()) << "the event survived the restart";
  QSignalSpy spy(app_.get(), &AppController::notification);
  app_->runAutomationAt(QDateTime(day, QTime(9, 57)));
  EXPECT_EQ(meetingCount(spy), 0);
}

TEST_F(TimeAudit, AnOvernightSnoozeRetainsItsAddressAndActionsThroughRestartAndClockRollback) {
  const QDate day = QDate::currentDate().addDays(1);
  const QDateTime now(day, QTime(18, 55));
  auto n = quietNotif();
  n["desktopNotif"] = false;
  n["quietHours"] = true;
  n["quietFrom"] = "19:00";
  n["quietTo"] = "09:00";
  const auto json = settingsJson(n);
  app_->setAppSettingsJson(json);
  Task t;
  t.id = "NIGHT-3";
  t.title = "Report";
  t.status = "todo";
  t.local.remindAt = now;
  t.local.reminder = true;
  app_->tasks()->reset({t});
  QSignalSpy before(app_.get(), &AppController::reminderToast);
  app_->runAutomationAt(now);
  ASSERT_EQ(before.size(), 1);
  const auto route = before.first().at(0).toString();
  const auto actions = app_->reminderOptions(route);
  ASSERT_FALSE(actions.isEmpty());
  app_->snoozeReminderAt(route, 10, now);
  app_->runAutomationAt(now.addSecs(600));
  app_->runAutomationAt(now.addSecs(660));
  EXPECT_EQ(before.size(), 1);
  ASSERT_EQ(app_->pendingSnoozes().size(), 1);
  {
    QFile file(heap::paths::dataDir() + QStringLiteral("/snoozes.json"));
    ASSERT_TRUE(file.open(QIODevice::ReadOnly));
    const auto saved = QJsonDocument::fromJson(file.readAll()).array();
    ASSERT_EQ(saved.size(), 1);
    EXPECT_EQ(saved.first().toObject().value("fireAt").toString(), now.addSecs(600).toUTC().toString(Qt::ISODateWithMs));
  }
  app_->flushSave();
  app_.reset();
  app_ = std::make_unique<AppController>();
  app_->setAppSettingsJson(json);
  ASSERT_EQ(app_->pendingSnoozes().size(), 1);
  EXPECT_EQ(app_->pendingSnoozes().front().id, route);
  EXPECT_EQ(app_->pendingSnoozes().front().fireAt, now.addSecs(600));
  QSignalSpy after(app_.get(), &AppController::reminderToast);
  const auto morning = QDateTime(day.addDays(1), QTime(9, 0));
  app_->runAutomationAt(morning.addSecs(-60));
  EXPECT_TRUE(after.isEmpty());
  app_->runAutomationAt(morning);
  EXPECT_TRUE(app_->pendingSnoozes().isEmpty());
  app_->runAutomationAt(morning.addSecs(-60));
  app_->runAutomationAt(morning.addSecs(60));
  ASSERT_EQ(after.size(), 1);
  EXPECT_EQ(after.first().at(0).toString(), route);
  EXPECT_EQ(app_->reminderOptions(route), actions);
  QSignalSpy opened(app_.get(), &AppController::openTaskRequested);
  app_->reminderAction(route, "open");
  ASSERT_EQ(opened.size(), 1);
  EXPECT_EQ(opened.first().at(0).toString(), t.id);
}

TEST_F(TimeAudit, AMeetingRightAfterQuietHoursStillReminds) {
  app_->setAppSettingsJson(settingsJson(meetings(/*quiet=*/true)));
  seed(QString(), 9.0, 9.5);
  QSignalSpy spy(app_.get(), &AppController::notification);

  app_->runAutomationAt(QDateTime(kMon, QTime(8, 55)));

  EXPECT_EQ(meetingCount(spy), 1) << "a meeting reminder is an appointment, not held by quiet hours";
}

TEST_F(TimeAudit, ADeadlineInQuietHoursIsHeldNotDropped) {
  QJsonObject n = quietNotif();
  n["deadlineReminders"] = true;
  n["deadlineLeadHours"] = 24;
  n["quietHours"] = true;
  n["quietFrom"] = QStringLiteral("19:00");
  n["quietTo"] = QStringLiteral("09:00");
  app_->setAppSettingsJson(settingsJson(n));
  Task t;
  t.id = QStringLiteral("T-1");
  t.title = QStringLiteral("ship it");
  t.status = QStringLiteral("todo");
  t.dueAt = QDateTime(kMon, QTime(12, 0));
  t.dueHasTime = true;
  app_->tasks()->reset({t});
  QSignalSpy spy(app_.get(), &AppController::reminderToast);

  app_->runAutomationAt(QDateTime(kMon, QTime(7, 0)));
  const int during = spy.count();
  app_->runAutomationAt(QDateTime(kMon, QTime(9, 1)));

  EXPECT_EQ(during, 0);
  ASSERT_GE(spy.count(), 1) << "delivered once the quiet window ends";
  const auto route = spy.first().at(0).toString();
  const auto options = app_->reminderOptions(route);
  ASSERT_EQ(options.size(), 1);
  EXPECT_EQ(options.first().toMap().value("id").toString(), "open");
  const auto& opened = QSignalSpy(app_.get(), &AppController::openTaskRequested);
  app_->reminderAction(route, "open");
  ASSERT_EQ(opened.count(), 1);
  t.dueAt = t.dueAt.addSecs(3600);
  app_->tasks()->upsert(t);
  app_->reminderAction(route, "open");
  EXPECT_EQ(opened.count(), 1);
}

// ── APP-203: the minute tick writes reminders.json once, not per reminder ──

// A profile with many tasks coming due at once used to rewrite the file once
// per reminder inside the tick (~400 ms of frozen window at 2k tasks). The
// reminders are still each sent once, and all of them reach the file.
TEST_F(TimeAudit, ManyDeadlinesInOneTickAreEachSentOnceAndRemembered) {
  QJsonObject n = quietNotif();
  n["desktopNotif"] = false;
  n["deadlineReminders"] = true;
  n["deadlineLeadHours"] = 24;
  app_->setAppSettingsJson(settingsJson(n));
  // loadSentReminders() checks the wall clock on startup. A historic fixture
  // date would expire the entire file before we could test a restart.
  const QDateTime tick(QDate::currentDate().addDays(4), QTime(10, 0));
  constexpr int kDue = 512;
  QVector<Task> tasks;
  tasks.reserve(kDue);
  for(int i = 0; i < kDue; ++i) {
    Task t;
    t.id = QStringLiteral("DUE-%1").arg(i);
    t.title = t.id;
    t.status = QStringLiteral("todo");
    t.dueAt = tick.addSecs(7200);
    t.dueHasTime = true;
    tasks.append(t);
  }
  app_->tasks()->reset(tasks);
  const auto owner = app_->activeProfileId();
  const QSignalSpy sentNow(app_.get(), &AppController::reminderToast);

  app_->runAutomationAt(tick);
  EXPECT_EQ(sentNow.count(), kDue);

  QFile f(heap::paths::dataDir() + QStringLiteral("/reminders.json"));
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  const QJsonObject sent = QJsonDocument::fromJson(f.readAll()).object();
  f.close();
  // The same local task ID can appear in another profile. Each timestamp
  // belongs to this task in this profile, not to the legacy unscoped key.
  for(const Task& scheduled : tasks) {
    const auto key = QStringLiteral("%1/dl:%2@%3").arg(owner, scheduled.id, scheduled.dueAt.toString(Qt::ISODate));
    EXPECT_EQ(sent.value(key).toString(), tick.toString(Qt::ISODate)) << key.toStdString();
  }

  app_->runAutomationAt(tick);
  app_->runAutomationAt(tick.addSecs(60));
  EXPECT_EQ(sentNow.count(), kDue);

  app_->flushSave();
  app_.reset();
  app_ = std::make_unique<AppController>();
  ASSERT_EQ(app_->activeProfileId(), owner);
  app_->setAppSettingsJson(settingsJson(n));
  app_->tasks()->reset(tasks);
  const QSignalSpy restarted(app_.get(), &AppController::reminderToast);
  app_->runAutomationAt(tick.addSecs(120));
  EXPECT_TRUE(restarted.isEmpty());
  // A new task with the same deadline must still fire.
  Task extra = tasks.first();
  extra.id = QStringLiteral("DUE-EXTRA");
  extra.title = extra.id;
  app_->tasks()->upsert(extra);
  app_->runAutomationAt(tick.addSecs(180));
  ASSERT_EQ(restarted.count(), 1);
  EXPECT_TRUE(restarted.first().at(1).toString().contains(extra.title));
}

TEST_F(TimeAudit, DeadlineHistoryIsPrunedOnTheFirstActualDeliveryAtEachClock) {
  QJsonObject n = quietNotif();
  n["desktopNotif"] = false;
  n["deadlineReminders"] = true;
  n["deadlineLeadHours"] = 24;
  app_->setAppSettingsJson(settingsJson(n));
  const auto due = [](const QString& id, const QDateTime& at) {
    Task t;
    t.id = id;
    t.title = id;
    t.status = QStringLiteral("todo");
    t.dueAt = at.addSecs(7200);
    t.dueHasTime = true;
    return t;
  };
  const auto key = [this](const Task& t) {
    return QStringLiteral("%1/dl:%2@%3").arg(app_->activeProfileId(), t.id, t.dueAt.toString(Qt::ISODate));
  };
  const auto history = []() {
    QFile f(heap::paths::dataDir() + QStringLiteral("/reminders.json"));
    return f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()).object() : QJsonObject{};
  };
  const QDateTime tick(kMon, QTime(10, 0));
  const auto edge = tick.addDays(-3);
  const Task expired = due(QStringLiteral("OLD"), edge.addSecs(-1));
  const Task boundary = due(QStringLiteral("EDGE"), edge);
  app_->tasks()->reset({expired});
  app_->runAutomationAt(edge.addSecs(-1));
  app_->tasks()->reset({boundary});
  app_->runAutomationAt(edge);
  const auto seeded = history();
  ASSERT_TRUE(seeded.contains(key(expired)));
  ASSERT_TRUE(seeded.contains(key(boundary)));
  app_->tasks()->reset({});
  app_->runAutomationAt(tick);
  EXPECT_EQ(history(), seeded);

  const Task first = due(QStringLiteral("ONE"), tick);
  const Task second = due(QStringLiteral("TWO"), tick);
  const auto earlier = edge.addDays(-1);
  const Task nested = due(QStringLiteral("REPLAY"), earlier);
  app_->tasks()->reset({first, second, nested});
  // While the first notification is on the stack, insert an older delivery
  // and replay the current tick. The first key must already be visible and
  // the second delivery must reapply the current three-day cutoff.
  const QSignalSpy delivered(app_.get(), &AppController::reminderToast);
  const QObject observer;
  QObject::connect(
      app_.get(),
      &AppController::reminderToast,
      &observer,
      [this, earlier, tick]() {
        app_->runAutomationAt(earlier);
        app_->runAutomationAt(tick);
      },
      Qt::SingleShotConnection);
  app_->runAutomationAt(tick);
  EXPECT_EQ(delivered.count(), 3);
  const auto pruned = history();
  EXPECT_FALSE(pruned.contains(key(expired)));
  EXPECT_FALSE(pruned.contains(key(nested)));
  EXPECT_TRUE(pruned.contains(key(boundary)));
  EXPECT_TRUE(pruned.contains(key(first)));
  EXPECT_TRUE(pruned.contains(key(second)));
  app_->runAutomationAt(tick.addSecs(1));
  EXPECT_EQ(history(), pruned);
  const Task next = due(QStringLiteral("NEXT"), tick);
  app_->tasks()->upsert(next);
  app_->runAutomationAt(tick.addSecs(2));
  const auto latest = history();
  EXPECT_TRUE(latest.contains(key(next)));
  EXPECT_FALSE(latest.contains(key(boundary)));
}

// The tick skips tasks by calendar date before any clock arithmetic; the edges
// of the reminder window must still get through.
TEST_F(TimeAudit, TheDateShortcutKeepsBothEdgesOfTheReminderWindow) {
  QJsonObject n = quietNotif();
  n["deadlineReminders"] = true;
  n["deadlineLeadHours"] = 72;
  app_->setAppSettingsJson(settingsJson(n));
  const auto task = [](const QString& id, const QDateTime& due) {
    Task t;
    t.id = id;
    t.title = id;
    t.status = QStringLiteral("todo");
    t.dueAt = due;
    t.dueHasTime = true;
    return t;
  };
  const QDateTime now(kMon, QTime(10, 0));
  app_->tasks()->reset({task(QStringLiteral("LEAD"), now.addSecs(71 * 3600)),    // inside the 72 h lead
                        task(QStringLiteral("LATE"), now.addSecs(-23 * 3600)),   // passed less than a day ago
                        task(QStringLiteral("FAR"), now.addDays(10)),            // nowhere near
                        task(QStringLiteral("OLD"), now.addSecs(-30 * 3600))});  // passed too long ago
  const auto& spy = QSignalSpy(app_.get(), &AppController::reminderToast);

  app_->runAutomationAt(now);

  QStringList said;
  for(const QList<QVariant>& args : spy) {
    said << args.value(1).toString();
  }
  const QString all = said.join(QChar('|'));
  EXPECT_TRUE(all.contains(QLatin1String("LEAD"))) << qPrintable(all);
  EXPECT_TRUE(all.contains(QLatin1String("LATE"))) << qPrintable(all);
  EXPECT_FALSE(all.contains(QLatin1String("FAR"))) << qPrintable(all);
  EXPECT_FALSE(all.contains(QLatin1String("OLD"))) << qPrintable(all);
}

// ── PLAT-11: the in-app toast carries the title ──

TEST_F(TimeAudit, TheInAppToastSaysWhy) {
  app_->setAppSettingsJson(settingsJson(meetings()));
  seed(QString(), 10.0, 10.5);
  QSignalSpy spy(app_.get(), &AppController::reminderToast);

  app_->runAutomationAt(QDateTime(kMon, QTime(9, 56)));

  ASSERT_GE(spy.count(), 1);
  EXPECT_TRUE(spy.last().at(1).toString().contains(QStringLiteral("sync")));
  EXPECT_TRUE(spy.last().at(1).toString().contains(QStringLiteral("4"))) << "In 4 min · sync";
}

// ── PLAT-18: no standup on a weekend ──

TEST_F(TimeAudit, AStandupOpensItsOwnerAndExpiresWhenItsTimeChanges) {
  auto n = quietNotif();
  n["standupReminder"] = true;
  n["meetingLead"] = 5;
  QJsonObject calendar{{"standupTime", "10:00"}, {"workDays", QJsonArray{1, 2, 3, 4, 5, 6, 7}}};
  app_->setAppSettingsJson(settingsJson(n, calendar));
  app_->setSafetySetting("standupDraft", true);
  const auto owner = app_->activeProfileId();
  QSignalSpy reminders(app_.get(), &AppController::reminderToast);
  QSignalSpy requests(app_.get(), &AppController::safetyOpenTasksRequested);
  const auto today = QDate::currentDate();
  app_->runAutomationAt(QDateTime(today, QTime(9, 56)));
  ASSERT_EQ(reminders.count(), 1);
  const auto route = reminders.first().first().toString();
  const auto other = app_->createProfile("Standup profile", {});
  ASSERT_FALSE(other.isEmpty());
  app_->reminderAction(route, "open");
  ASSERT_EQ(requests.count(), 1);
  EXPECT_EQ(requests.first().at(1).toString(), owner);
  EXPECT_EQ(requests.first().at(2).toString(), "standup");
  calendar["standupTime"] = "11:00";
  app_->setAppSettingsJson(settingsJson(n, calendar));
  app_->reminderAction(route, "open");
  EXPECT_EQ(requests.count(), 1);
  app_->setActiveProfileId(owner);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, OnlyTodaysTimedStandupOverridesTheDefaultReminder) {
  QJsonObject n = quietNotif();
  n["standupReminder"] = true;
  n["meetingLead"] = 5;
  const QJsonObject cal{{"standupTime", "10:00"}};
  app_->setAppSettingsJson(settingsJson(n, cal));

  CalEvent event;
  event.id = QStringLiteral("calendar-standup");
  event.type = QStringLiteral("standup");
  event.title = QStringLiteral("Team sync");
  event.date = kMon;
  event.start = 11;
  event.end = 11.25;
  event.profileId = app_->activeProfileId();
  event.rrule = QStringLiteral("FREQ=DAILY;COUNT=2");
  app_->events()->reset({event});
  QSignalSpy spy(app_.get(), &AppController::notification);

  app_->runAutomationAt(QDateTime(kMon, QTime(9, 57)));
  EXPECT_TRUE(spy.isEmpty()) << "the calendar matters even with meeting notifications disabled";
  n["meetingReminders"] = true;
  app_->setAppSettingsJson(settingsJson(n, cal));
  app_->runAutomationAt(QDateTime(kMon.addDays(1), QTime(9, 57)));
  EXPECT_TRUE(spy.isEmpty()) << "the second occurrence also overrides the default standup";
  app_->runAutomationAt(QDateTime(kMon.addDays(1), QTime(10, 57)));
  ASSERT_EQ(spy.count(), 1);
  EXPECT_EQ(spy.takeFirst().at(2).toString(), "meeting");

  app_->runAutomationAt(QDateTime(kMon.addDays(2), QTime(9, 57)));
  app_->runAutomationAt(QDateTime(kMon.addDays(2), QTime(9, 58)));
  ASSERT_EQ(spy.count(), 1) << "yesterday's occurrence does not suppress today's reminder";
  EXPECT_EQ(spy.takeFirst().at(2).toString(), "standup");
}

TEST_F(TimeAudit, NoStandupOnAWeekend) {
  QJsonObject n = quietNotif();
  n["standupReminder"] = true;
  n["meetingLead"] = 5;
  QJsonObject cal;
  cal["standupTime"] = QStringLiteral("10:00");
  app_->setAppSettingsJson(settingsJson(n, cal));
  QSignalSpy spy(app_.get(), &AppController::notification);

  app_->runAutomationAt(QDateTime(kMon.addDays(5), QTime(9, 57)));  // Saturday
  EXPECT_EQ(spy.count(), 0);
  app_->runAutomationAt(QDateTime(kMon, QTime(9, 57)));  // Monday
  EXPECT_EQ(spy.count(), 1);
}

// ── TIME-13 / TASKS-29: focus blocks and the task's schedule ──

namespace {

QVariantMap occurrenceOn(AppController& app, const QDate& day) {
  return app.eventOccurrences(day, day).value(0).toMap();
}

Task task(const QString& id, const QString& status) {
  Task t;
  t.id = id;
  t.title = id;
  t.status = status;
  t.priority = QStringLiteral("P2");
  return t;
}

int focusBlocks(AppController* app, const QString& taskId) {
  int n = 0;
  for(const CalEvent& e : app->events()->items()) {
    if(e.taskId == taskId && e.type == QStringLiteral("focus")) {
      ++n;
    }
  }
  return n;
}

}  // namespace

TEST_F(TimeAudit, CalendarLinksAndMeetingNotesStayWithTheOriginalWorkspace) {
  const auto owner = app_->activeProfileId();
  auto linked = task("T-1", "todo");
  linked.title = QStringLiteral("Original");
  auto a = task("jira-a", "todo");
  a.externalProvider = QStringLiteral("jira");
  a.externalId = QStringLiteral("PAY-3");
  a.externalUrl = QStringLiteral("https://jira.invalid/one/browse/PAY-3");
  auto b = a;
  b.id = QStringLiteral("jira-b");
  b.externalUrl = QStringLiteral("https://jira.invalid/two/browse/PAY-3");
  app_->tasks()->reset({linked, a, b});
  EXPECT_TRUE(app_->eventTaskTarget("pay-3", owner, false).value("ambiguous").toBool());
  EXPECT_EQ(app_->eventTaskTarget(b.externalUrl + "?page=2", owner, false).value("id").toString(), b.id);
  const auto event = seed({});
  const auto noteId = app_->openOrCreateMeetingNote(event, kMon);
  ASSERT_FALSE(noteId.isEmpty());
  app_->updateEvent(event, 10, 11, kMon.addDays(1));
  EXPECT_EQ(app_->openOrCreateMeetingNote(event, kMon.addDays(1)), noteId);
  EXPECT_EQ(app_->meetingForNote(noteId).value("date").toDate(), kMon.addDays(1));

  const auto other = app_->createProfile("Meeting links");
  ASSERT_FALSE(other.isEmpty());
  auto duplicate = task("T-1", "todo");
  duplicate.title = QStringLiteral("Other");
  app_->tasks()->reset({duplicate});
  EXPECT_EQ(app_->eventTaskTarget("T-1", owner, true).value("title").toString(), linked.title);
  EXPECT_EQ(app_->eventTaskTarget("T-1", other, true).value("title").toString(), duplicate.title);
  EXPECT_TRUE(app_->eventTaskTarget("T-1", {}, true).value("ambiguous").toBool());
  EXPECT_EQ(app_->meetingNoteIdFor(event, {}, kMon.addDays(1)), noteId);
  EXPECT_TRUE(app_->meetingForNote(noteId).isEmpty());
  const auto count = app_->notes()->items().size();
  QSignalSpy route(app_.get(), &AppController::meetingNoteProfileRequested);
  EXPECT_TRUE(app_->openOrCreateMeetingNote(event, kMon.addDays(1)).isEmpty());
  ASSERT_EQ(route.size(), 1);
  EXPECT_EQ(route.first().at(2).toString(), owner);
  EXPECT_EQ(app_->notes()->items().size(), count);
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->meetingForNote(noteId).value("id").toString(), event);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, MeetingBacklinkFollowsTheMovedSlotAndNeverItsSameDayNeighbor) {
  const QString id = seed(QStringLiteral("FREQ=DAILY;COUNT=4"));
  const auto next = kMon.addDays(1);
  const auto early = app_->openOrCreateMeetingNote(id, next);
  const auto late = app_->openOrCreateMeetingNote(id, kMon);
  ASSERT_FALSE(early.isEmpty());
  ASSERT_FALSE(late.isEmpty());
  ASSERT_NE(early, late);

  const auto moved = app_->moveOccurrence(occurrenceOn(*app_, kMon), 25.0, QStringLiteral("this"));
  ASSERT_FALSE(moved.isEmpty());
  ASSERT_NE(moved, id);
  const auto actual = app_->meetingForNote(late);
  EXPECT_EQ(actual.value("id").toString(), moved);
  EXPECT_EQ(actual.value("date").toDate(), next);
  EXPECT_EQ(actual.value("occurrenceDate").toDate(), kMon);
  EXPECT_EQ(actual.value("start").toDouble(), 11);
  EXPECT_EQ(app_->openOrCreateMeetingNote(moved, next, kMon.toString(Qt::ISODate)), late);
  EXPECT_EQ(app_->meetingForNote(early).value("id").toString(), id);
  EXPECT_EQ(app_->meetingForNote(early).value("start").toDouble(), 10);

  app_->deleteOccurrence(id, kMon, QStringLiteral("this"));
  EXPECT_TRUE(app_->meetingForNote(late).isEmpty());
  EXPECT_EQ(app_->meetingForNote(early).value("id").toString(), id);
}

TEST_F(TimeAudit, TwoOvernightOccurrencesOnOneScreenHaveSeparateMinutesAcrossProfiles) {
  const auto owner = app_->activeProfileId();
  const auto day = kMon.addDays(1);
  auto event = app_->newEventDraft(23.5, kMon);
  event["title"] = "Night handover";
  event["endDate"] = day;
  event["end"] = 0.5;
  event["rrule"] = "FREQ=DAILY;COUNT=4";
  app_->saveEvent(event);
  const auto id = event.value("id").toString();
  const auto blocks = app_->todayData(day, false).value("blocks").toList();
  ASSERT_EQ(blocks.size(), 2);
  const auto prior = blocks.at(0).toMap().value("occurrence").toString();
  const auto later = blocks.at(1).toMap().value("occurrence").toString();
  EXPECT_EQ(prior, kMon.toString(Qt::ISODate));
  EXPECT_EQ(later, day.toString(Qt::ISODate));
  EXPECT_TRUE(app_->openOrCreateMeetingNote(id, day).isEmpty());
  const auto evening = app_->openOrCreateMeetingNote(id, day, later);
  const auto morning = app_->openOrCreateMeetingNote(id, day, prior);
  ASSERT_FALSE(morning.isEmpty());
  ASSERT_FALSE(evening.isEmpty());
  ASSERT_NE(morning, evening);
  EXPECT_EQ(app_->meetingNoteIdFor(id, {}, kMon, prior), morning);
  EXPECT_EQ(app_->meetingNoteIdFor(id, {}, day, later), evening);
  EXPECT_EQ(app_->meetingForNote(morning).value("occurrenceDate").toDate(), kMon);
  EXPECT_EQ(app_->meetingForNote(evening).value("occurrenceDate").toDate(), day);
  EXPECT_TRUE(app_->openOrCreateMeetingNote(id, day, day.addDays(1).toString(Qt::ISODate)).isEmpty());
  const auto other = app_->createProfile("Night handover personal", "");
  ASSERT_FALSE(other.isEmpty());
  const QSignalSpy request(app_.get(), &AppController::meetingNoteProfileRequested);
  EXPECT_TRUE(app_->openOrCreateMeetingNote(id, day, later).isEmpty());
  ASSERT_EQ(request.size(), 1);
  const auto& args = request.first();
  EXPECT_EQ(args.at(2).toString(), owner);
  EXPECT_EQ(args.at(3).toString(), later);
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->openOrCreateMeetingNote(args.at(0).toString(), args.at(1).toDate(), args.at(3).toString()), evening);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, AForeignDateMustNotBorrowTheAdjacentMeetingNote) {
  CalEvent daily;
  daily.id = "nightly";
  daily.title = "Deployment handover";
  daily.date = kMon;
  daily.rrule = "FREQ=DAILY;COUNT=8";
  const bool ahead = QDateTime(kMon, QTime(12, 0)).offsetFromUtc() >= 0;
  daily.tz = ahead ? "UTC-08:00" : "UTC+08:00";
  daily.start = ahead ? 23.0 : 1.0;
  daily.end = daily.start + 0.5;
  app_->events()->reset({daily});
  const auto original = kMon.addDays(3);
  const auto viewer = original.addDays(ahead ? 1 : -1);
  const auto neighbor = viewer.addDays(ahead ? 1 : -1);
  const auto existing = app_->openOrCreateMeetingNote(daily.id, neighbor, viewer.toString(Qt::ISODate));
  ASSERT_FALSE(existing.isEmpty());
  EXPECT_TRUE(app_->meetingNoteIdFor(daily.id, {}, viewer, original.toString(Qt::ISODate)).isEmpty());
  const auto here = app_->openOrCreateMeetingNote(daily.id, viewer, original.toString(Qt::ISODate));
  ASSERT_FALSE(here.isEmpty());
  EXPECT_NE(existing, here);
  EXPECT_EQ(app_->meetingNoteIdFor(daily.id, {}, neighbor), existing);
  EXPECT_EQ(app_->meetingNoteIdFor(daily.id, {}, viewer), here);
}

TEST_F(TimeAudit, CompanionKeepsTheOriginalDayDuringAnOvernightMeeting) {
  CalEvent handover;
  handover.id = "night-shift";
  handover.date = QDate::currentDate().addDays(-1);
  handover.endDate = handover.date.addDays(2);
  handover.start = 23.5;
  handover.end = 0.5;
  handover.rrule = "FREQ=WEEKLY";
  app_->events()->reset({handover});
  const auto meeting = app_->companionData().value("nextMeeting").toMap();
  EXPECT_EQ(meeting.value("id").toString(), handover.id);
  EXPECT_TRUE(meeting.value("ongoing").toBool());
  EXPECT_EQ(meeting.value("sourceDay").toString(), handover.date.toString(Qt::ISODate));
}

TEST_F(TimeAudit, LinkingAMeetingNeitherHidesTheTaskNorMakesTheMeetingFree) {
  app_->setWorkdayStart(9);
  app_->setWorkdayEnd(18);
  auto t = task("T-1", "todo");
  t.scheduledAt = QDateTime(kMon, QTime(15, 0));
  t.scheduledHasTime = true;
  t.scheduledMinutes = 60;
  app_->tasks()->reset({t});
  auto meeting = app_->newEventDraft(9, kMon);
  meeting["taskId"] = t.id;
  app_->saveEvent(meeting);
  const auto check = [&]() {
    const auto day = app_->todayData(kMon, false);
    EXPECT_EQ(day.value("blocks").toList().size(), 2);
    EXPECT_EQ(day.value("load").toMap().value("tasks").toInt(), 60);
    const auto week = app_->dayLoads(kMon, 1);
    ASSERT_EQ(week.size(), 1);
    EXPECT_EQ(week.first().toMap().value("tasks").toInt(), 60);
    const auto gap = app_->freeWindowAt(t.id, kMon, QDateTime(kMon, QTime(8, 0)));
    EXPECT_TRUE(gap.value("found").toBool());
    EXPECT_DOUBLE_EQ(gap.value("start").toDouble(), 10);
  };
  check();
  meeting["type"] = "focus";
  app_->saveEvent(meeting);
  check();
  meeting["profileId"] = QString();
  app_->saveEvent(meeting);
  check();
}

TEST_F(TimeAudit, ASharedGridMovesAndUndoesOnlyTheOwnersTaskAndItsBlock) {
  const auto owner = app_->activeProfileId();
  app_->tasks()->reset({task("T-1", "todo")});
  app_->scheduleTask("T-1", 10, kMon);
  const auto block = app_->events()->items().first().id;
  const auto other = app_->createProfile("Shared focus calendar");
  ASSERT_FALSE(other.isEmpty());
  auto sameId = task("T-1", "todo");
  sameId.scheduledAt = QDateTime(kMon, QTime(10, 0));
  sameId.scheduledHasTime = true;
  app_->tasks()->reset({sameId});
  const auto moved = QDateTime(kMon.addDays(1), QTime(14, 0));
  app_->updateEvent(block, 14, 15.5, moved.date());
  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, sameId.scheduledAt);
  EXPECT_EQ(app_->activeProfileId(), other);
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, moved);
  EXPECT_EQ(app_->tasks()->items().first().scheduledMinutes, 90);
  app_->setActiveProfileId(other);
  app_->undo();
  EXPECT_EQ(app_->eventById(block).value("date").toDate(), kMon);
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, sameId.scheduledAt);
  app_->setActiveProfileId(other);
  app_->redo();
  app_->deleteEvent(block);
  EXPECT_TRUE(app_->tasks()->items().first().scheduledAt.isValid());
  app_->setActiveProfileId(owner);
  EXPECT_FALSE(app_->tasks()->items().first().scheduledAt.isValid());
  app_->setActiveProfileId(other);
  app_->undo();
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, moved);
  app_->deleteProfile(other);
}

TEST_F(TimeAudit, MovingAFocusBlockMovesTheTasksSchedule) {
  app_->tasks()->reset({task(QStringLiteral("T-1"), QStringLiteral("todo"))});
  app_->scheduleTask(QStringLiteral("T-1"), 10.0, kMon);
  QString blockId;
  for(const CalEvent& e : app_->events()->items()) {
    blockId = e.id;
  }
  app_->updateEvent(blockId, 14.0, 15.5, kMon.addDays(1));

  EXPECT_EQ(app_->tasks()->items().first().scheduledAt, QDateTime(kMon.addDays(1), QTime(14, 0)));
}

TEST_F(TimeAudit, DeletingAFocusBlockUnschedulesTheTask) {
  app_->tasks()->reset({task(QStringLiteral("T-1"), QStringLiteral("todo"))});
  app_->scheduleTask(QStringLiteral("T-1"), 10.0, kMon);
  app_->deleteEvent(app_->events()->items().first().id);

  EXPECT_FALSE(app_->tasks()->items().first().scheduledAt.isValid());
}

TEST_F(TimeAudit, SchedulingKeepsADateOnlyDeadlineDateOnly) {
  Task t = task(QStringLiteral("T-1"), QStringLiteral("todo"));
  t.dueAt = QDateTime(kMon.addDays(3), QTime(0, 0));
  t.dueHasTime = false;
  app_->tasks()->reset({t});
  app_->scheduleTask(QStringLiteral("T-1"), 10.0, kMon);

  EXPECT_FALSE(app_->tasks()->items().first().dueHasTime) << "the deadline must not become 00:00";
}

TEST_F(TimeAudit, AColumnAloneDoesNotReserveTime) {
  ASSERT_TRUE(app_->automaticFocusOffer("prog", 30).isEmpty());
  app_->tasks()->reset({task("T-1", "todo")});
  app_->moveTask("T-1", "prog");
  auto d = app_->newTaskDraft("prog");
  d["id"] = "T-2";
  d["title"] = "Fix an input bug";
  ASSERT_TRUE(app_->saveTask(d));
  EXPECT_FALSE(app_->taskById("T-1").value("scheduledAt").toDateTime().isValid());
  EXPECT_FALSE(app_->taskById("T-2").value("scheduledAt").toDateTime().isValid());
  EXPECT_TRUE(app_->events()->items().isEmpty());
}

TEST_F(TimeAudit, AutoFocusOnlyReservesTheIntervalIReviewed) {
  app_->setWorkdayStart(9);
  app_->setWorkdayEnd(18);
  app_->setAppSettingsJson(settingsJson(quietNotif(), {{"autoFocusBlock", true}, {"focusBlockDuration", 70}}));
  EXPECT_TRUE(app_->automaticFocusOffer("todo", 0).isEmpty());
  EXPECT_EQ(app_->automaticFocusOffer("prog", 0).value("minutes").toInt(), 70);
  const auto offered = app_->automaticFocusOffer("prog", 25);
  const auto at = offered.value("start").toDateTime();
  ASSERT_TRUE(at.isValid());
  EXPECT_EQ(at.addSecs(25LL * 60), offered.value("end").toDateTime());
  auto d = app_->newTaskDraft("prog");
  d["id"] = "T-2";
  d["title"] = "Compile benchmark";
  d["estimateMinutes"] = 25;
  d["_focusOffer"] = offered;
  ASSERT_TRUE(app_->saveTask(d));
  EXPECT_EQ(app_->taskById("T-2").value("scheduledAt").toDateTime(), at);
  EXPECT_EQ(focusBlocks(app_.get(), "T-2"), 1);
  // A second capture with the same preview may not silently take a later interval.
  d["id"] = "T-3";
  EXPECT_FALSE(app_->saveTask(d));
  EXPECT_TRUE(app_->taskById("T-3").isEmpty());
  d["_focusOffer"] = QVariantMap{};
  ASSERT_TRUE(app_->saveTask(d));
  EXPECT_EQ(focusBlocks(app_.get(), "T-3"), 0);
  EXPECT_FALSE(app_->taskById("T-3").value("scheduledAt").toDateTime().isValid());
  app_->undo();
  EXPECT_TRUE(app_->taskById("T-3").isEmpty());
  EXPECT_EQ(focusBlocks(app_.get(), "T-2"), 1);
  app_->undo();
  EXPECT_TRUE(app_->taskById("T-2").isEmpty());
  EXPECT_TRUE(app_->events()->items().isEmpty());
}

TEST_F(TimeAudit, AutoFocusRespectsDateOnlyPlansAndPastSchedules) {
  app_->setAppSettingsJson(settingsJson(quietNotif(), {{"autoFocusBlock", true}}));
  Task tomorrow = task("T-1", "todo");
  tomorrow.scheduledAt = QDateTime(QDate::currentDate().addDays(1), QTime(0, 0));
  tomorrow.scheduledHasTime = false;
  Task late = task("T-2", "todo");
  late.scheduledAt = QDateTime::currentDateTime().addDays(-1);
  late.scheduledHasTime = true;
  app_->tasks()->reset({tomorrow, late});
  for(const auto& item : {tomorrow, late}) {
    app_->moveTask(item.id, "prog");
    EXPECT_EQ(app_->taskById(item.id).value("scheduledAt").toDateTime(), item.scheduledAt);
    EXPECT_EQ(focusBlocks(app_.get(), item.id), 0);
  }
}

TEST_F(TimeAudit, LeavingInProgressGivesTheBlockBack) {
  app_->setAppSettingsJson(settingsJson(quietNotif(), {{"autoFocusBlock", true}}));
  app_->tasks()->reset({task(QStringLiteral("T-1"), QStringLiteral("todo"))});
  app_->moveTask(QStringLiteral("T-1"), QStringLiteral("prog"));
  const int blocks = focusBlocks(app_.get(), QStringLiteral("T-1"));
  app_->moveTask(QStringLiteral("T-1"), QStringLiteral("todo"));

  if(blocks == 0) {
    GTEST_SKIP() << "no working-hours slot left this week to book";
  }
  EXPECT_EQ(focusBlocks(app_.get(), QStringLiteral("T-1")), 0);
}

TEST_F(TimeAudit, ADoingColumnBooksABlockLikeInProgress) {
  app_->setAppSettingsJson(settingsJson(quietNotif(), {{"autoFocusBlock", true}}));
  // Through the same call the board uses for a new column.
  app_->addStatus(QStringLiteral("Doing"), QStringLiteral("#888888"));
  QString doingId;
  for(const QVariant& v : app_->statuses()) {
    if(v.toMap().value("name").toString() == QStringLiteral("Doing")) {
      doingId = v.toMap().value("id").toString();
    }
  }
  ASSERT_FALSE(doingId.isEmpty());
  app_->setStatusDoing(doingId, true);
  EXPECT_TRUE(app_->isDoingStatus(doingId));
  app_->tasks()->reset({task(QStringLiteral("T-1"), QStringLiteral("todo"))});

  app_->moveTask(QStringLiteral("T-1"), doingId);

  if(focusBlocks(app_.get(), QStringLiteral("T-1")) == 0) {
    GTEST_SKIP() << "no working-hours slot left this week to book";
  }
  EXPECT_EQ(focusBlocks(app_.get(), QStringLiteral("T-1")), 1);
  EXPECT_TRUE(app_->tasks()->items().first().scheduledAt.isValid()) << "the auto block schedules the task";
}

// ── TIME-14: the free-slot finder sees the whole calendar ──

TEST_F(TimeAudit, TheFreeSlotSkipsARecurringStandup) {
  const QDate day = QDate::currentDate().addDays(7);  // never "today": no now-clamp
  seed(QStringLiteral("FREQ=DAILY"), 9.0, 10.0, day.addDays(-3));
  QJsonObject cal;
  app_->setAppSettingsJson(settingsJson(quietNotif(), cal));
  app_->setWorkdayStart(9);

  EXPECT_GE(app_->nextFreeSlot(day, 1.0), 10.0);
}

TEST_F(TimeAudit, AnAllDayEventDoesNotFillTheDay) {
  const QDate day = QDate::currentDate().addDays(7);
  QVariantMap d = app_->newEventDraft(0, day);
  d["date"] = day;
  d["allDay"] = true;
  app_->saveEvent(d);
  app_->setWorkdayStart(9);

  EXPECT_NEAR(app_->nextFreeSlot(day, 1.0), 9.0, 1e-6);
}

// ── PLAT-13 / TIME-15: what the week and month read ──

TEST_F(TimeAudit, CalendarTasksCarryScheduledOnes) {
  Task a = task(QStringLiteral("T-1"), QStringLiteral("todo"));
  a.scheduledAt = QDateTime(kMon.addDays(3), QTime(14, 0));
  a.scheduledHasTime = true;
  Task b = task(QStringLiteral("T-2"), QStringLiteral("todo"));
  b.dueAt = QDateTime(kMon.addDays(1), QTime(0, 0));
  Task c = task(QStringLiteral("T-3"), QStringLiteral("todo"));
  c.dueAt = QDateTime(kMon.addDays(30), QTime(0, 0));
  app_->tasks()->reset({a, b, c});

  const QVariantList got = app_->calendarTasks(kMon, kMon.addDays(6), false);

  ASSERT_EQ(got.size(), 2);
  EXPECT_EQ(got.at(0).toMap().value("schedDay").toInt(), 3);
  EXPECT_NEAR(got.at(0).toMap().value("schedHour").toDouble(), 14.0, 1e-6);
  EXPECT_EQ(got.at(1).toMap().value("dueDay").toInt(), 1);
}

// PLAT-13: the week asked every task in the profile for ten roles on every
// rebuild (2.9 s at 10k). The candidate list is built in C++ now.
TEST_F(TimeAudit, CalendarTasksIsCheapAtTenThousandTasks) {
  QVector<Task> many;
  many.reserve(10000);
  for(int i = 0; i < 10000; ++i) {
    Task t = task(QStringLiteral("T-%1").arg(i), QStringLiteral("todo"));
    t.dueAt = QDateTime(kMon.addDays(i % 365), QTime(0, 0));
    many.append(t);
  }
  app_->tasks()->reset(many);

  QElapsedTimer timer;
  timer.start();
  const QVariantList week = app_->calendarTasks(kMon, kMon.addDays(6), false);
  const qint64 ms = timer.elapsed();

  EXPECT_GT(week.size(), 100);
  EXPECT_LT(ms, 250) << "a week's candidates took " << ms << " ms";
}

// ── B·A tier of the 2026-09-30 audit: series edits and .ics round trips ──

namespace {

QVector<QDate> datesOf(const QVariantList& occurrences) {
  QVector<QDate> out;
  for(const QVariant& v : occurrences) {
    out.append(v.toMap().value("date").toDate());
  }
  std::sort(out.begin(), out.end());
  return out;
}

bool writeFile(const QString& path, const QString& text) {
  QFile f(path);
  if(!f.open(QIODevice::WriteOnly)) {
    return false;
  }
  f.write(text.toUtf8());
  return true;
}

}  // namespace

// TIME-3: the editor hands an imported "BYDAY=TU" weekly rule back without
// the BYDAY; the split still knows it is the same rule and the same COUNT.
TEST_F(TimeAudit, SplittingAnImportedCountedSeriesKeepsTheTotal) {
  const QDate tue(2031, 4, 1);
  seed(QStringLiteral("FREQ=WEEKLY;BYDAY=TU;COUNT=6"), 10.0, 11.0, tue);
  QVariantMap fourth = occurrenceOn(*app_, QDate(2031, 4, 22));
  ASSERT_FALSE(fourth.isEmpty());
  fourth["title"] = QStringLiteral("renamed");
  fourth["rrule"] = QStringLiteral("FREQ=WEEKLY;COUNT=6");

  app_->saveOccurrence(fourth, QStringLiteral("following"));

  const QVariantList all = app_->eventOccurrences(tue, tue.addDays(120));
  EXPECT_EQ(all.size(), 6) << "3 before the split and 3 after, not 3 + 6";
  int renamed = 0;
  for(const QVariant& v : all) {
    renamed += v.toMap().value("title").toString() == QStringLiteral("renamed") ? 1 : 0;
  }
  EXPECT_EQ(renamed, 3);
}

// TIME-5: a Tue/Thu meeting created on a Monday starts on Tuesday.
TEST_F(TimeAudit, ASeriesCreatedOffItsDaysStartsOnTheFirstOfThem) {
  const QDate mon(2031, 6, 2);
  seed(QStringLiteral("FREQ=WEEKLY;BYDAY=TU,TH;COUNT=4"), 10.0, 11.0, mon);

  EXPECT_EQ(datesOf(app_->eventOccurrences(mon, mon.addDays(30))),
            (QVector<QDate>{QDate(2031, 6, 3), QDate(2031, 6, 5), QDate(2031, 6, 10), QDate(2031, 6, 12)}))
      << "no Monday occurrence, and it does not eat one of the four";
}

// TIME-5: renaming a series that legally starts off its days (as an import
// may) leaves its start alone.
TEST_F(TimeAudit, RenamingAnOffDaySeriesKeepsItsStart) {
  const QDate mon(2031, 6, 2);
  const QString id = seed(QStringLiteral("FREQ=WEEKLY;BYDAY=TU"), 10.0, 11.0, mon.addDays(1));
  CalEvent stored = app_->events()->items().at(app_->events()->indexOfId(id));
  stored.date = mon;  // as an RFC import would store it
  app_->events()->upsert(stored);
  QVariantMap e = app_->eventById(id);
  e["title"] = QStringLiteral("renamed");

  app_->saveEvent(e);

  EXPECT_EQ(app_->eventById(id).value("date").toDate(), mon);
}

// TIME-7: moving "all" of a series on the 15th to the 16th moves every one.
TEST_F(TimeAudit, MovingAMonthDaySeriesForAllMovesEveryOccurrence) {
  const QDate first(2031, 8, 15);
  const QString id = seed(QStringLiteral("FREQ=MONTHLY;BYMONTHDAY=15"), 10.0, 11.0, first);
  app_->deleteOccurrence(id, QDate(2031, 10, 15), QStringLiteral("this"));

  EXPECT_EQ(app_->moveOccurrence(occurrenceOn(*app_, QDate(2031, 9, 15)), 24.0, QStringLiteral("all")), id);

  EXPECT_EQ(datesOf(app_->eventOccurrences(first, QDate(2031, 11, 30))),
            (QVector<QDate>{QDate(2031, 8, 16), QDate(2031, 9, 16), QDate(2031, 11, 16)}))
      << "the deleted October one stays deleted";
}

// TIME-7: the second Tuesday dropped on the following Wednesday (the 3rd
// Wednesday that month) is "the third Wednesday" from then on.
TEST_F(TimeAudit, MovingAnOrdinalWeekdaySeriesForAllRereadsTheDay) {
  const QDate first(2031, 9, 9);  // the second Tuesday of September
  seed(QStringLiteral("FREQ=MONTHLY;BYDAY=2TU"), 10.0, 11.0, first);

  app_->moveOccurrence(occurrenceOn(*app_, QDate(2031, 10, 14)), 24.0, QStringLiteral("all"));

  EXPECT_EQ(datesOf(app_->eventOccurrences(QDate(2031, 9, 1), QDate(2031, 11, 30))),
            (QVector<QDate>{QDate(2031, 9, 17), QDate(2031, 10, 15), QDate(2031, 11, 19)}));
}

// TIME-7: a rule the new day cannot be said in is left whole and says why.
TEST_F(TimeAudit, AnUnmovableRuleIsNotMovedInPart) {
  const QDate first(2031, 9, 1);  // the first Monday
  const QString id = seed(QStringLiteral("FREQ=MONTHLY;BYDAY=1MO,3MO"), 10.0, 11.0, first);
  QSignalSpy spy(app_.get(), &AppController::toast);

  EXPECT_TRUE(app_->moveOccurrence(occurrenceOn(*app_, QDate(2031, 9, 15)), 24.0, QStringLiteral("all")).isEmpty());

  EXPECT_EQ(app_->eventById(id).value("date").toDate(), first);
  EXPECT_EQ(app_->eventById(id).value("rrule").toString(), QStringLiteral("FREQ=MONTHLY;BYDAY=1MO,3MO"));
  EXPECT_EQ(spy.count(), 1);
}

// TIME-9: a file that only cancels one occurrence of a stored series
// deletes it there.
TEST_F(TimeAudit, AnImportedCancellationDeletesTheStoredOccurrence) {
  const QDate mon(2031, 6, 2);
  const QString id = seed(QStringLiteral("FREQ=WEEKLY"), 10.0, 11.0, mon);
  QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("cancel.ics"));
  ASSERT_TRUE(writeFile(path,
                        QStringLiteral("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:%1@%2\r\n"
                                       "RECURRENCE-ID:20310609T100000\r\nSTATUS:CANCELLED\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
                            .arg(id, app_->icsUidDomain())));

  const QVariantMap r = app_->importIcs(QUrl::fromLocalFile(path));

  EXPECT_EQ(r.value("skipped").toInt(), 0);
  EXPECT_EQ(datesOf(app_->eventOccurrences(mon, mon.addDays(14))), (QVector<QDate>{mon, mon.addDays(14)}));
}

TEST_F(TimeAudit, OlderIcsDoesNotRestoreACancelledOccurrenceOrRewriteAnotherProfile) {
  const QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("series.ics"));
  const auto file = QUrl::fromLocalFile(path);
  const QString weekly = QStringLiteral(
      "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:team\r\nSEQUENCE:2\r\nSUMMARY:Platform\r\n"
      "DTSTART:20310602T100000\r\nRRULE:FREQ=WEEKLY\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n");
  ASSERT_TRUE(writeFile(path, weekly));
  const auto first = app_->importIcs(file, true);
  ASSERT_EQ(first.value("imported").toInt(), 1);
  ASSERT_EQ(app_->events()->rowCount(), 0);
  ASSERT_EQ(app_->importIcs(file, false, first.value("token").toString()).value("imported").toInt(), 1);
  ASSERT_TRUE(writeFile(path,
                        QStringLiteral("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:team\r\nSEQUENCE:3\r\n"
                                       "RECURRENCE-ID:20310609T100000\r\nSTATUS:CANCELLED\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")));
  ASSERT_EQ(app_->importIcs(file).value("updated").toInt(), 1);
  ASSERT_TRUE(writeFile(path, weekly));
  const auto skipped = app_->importIcs(file);
  EXPECT_EQ(skipped.value("skipped").toInt(), 1);
  EXPECT_EQ(skipped.value("updated").toInt(), 0);
  EXPECT_TRUE(app_->eventOccurrences(QDate(2031, 6, 9), QDate(2031, 6, 9)).isEmpty());

  const auto snapshot = app_->importIcs(file, true);
  const auto original = app_->activeProfileId();
  const QString second = app_->createProfile(QStringLiteral("Different team"));
  ASSERT_FALSE(second.isEmpty());
  ASSERT_NE(original, second);
  ASSERT_EQ(app_->activeProfileId(), second);
  ASSERT_FALSE(snapshot.value("token").toString().isEmpty());
  EXPECT_FALSE(app_->importIcs(file, false, snapshot.value("token").toString()).value("error").toString().isEmpty());
  ASSERT_TRUE(writeFile(path, QString(weekly).replace(QStringLiteral("Platform"), QStringLiteral("Private"))));
  const auto added = app_->importIcs(file);
  EXPECT_EQ(added.value("imported").toInt(), 1);
  EXPECT_EQ(app_->importIcs(file).value("updated").toInt(), 1);
  EXPECT_EQ(app_->events()->rowCount(), 2);
  EXPECT_EQ(app_->eventById(QStringLiteral("team")).value("title").toString(), QStringLiteral("Platform"));

  ASSERT_TRUE(app_->exportIcsToFile(file));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  const QByteArray output = f.readAll();
  EXPECT_TRUE(output.contains("SUMMARY:Private"));
  EXPECT_FALSE(output.contains("SUMMARY:Platform"));
  app_->setActiveProfileId(original);
  app_->deleteProfile(second);
}

TEST_F(TimeAudit, ShareOneCalendarAndDateWithoutAnotherFeedOrAnExceptionAddress) {
  const auto day = kMon.addDays(7);
  CalEvent master;
  master.id = "sub:office:private-user@example.invalid";
  master.date = kMon;
  master.start = 9;
  master.end = 10;
  master.title = "Old time";
  master.rrule = "FREQ=WEEKLY";
  auto moved = master;
  moved.id = "sub:office:private-override@example.invalid";
  moved.rrule.clear();
  moved.originalDate = day;
  moved.masterId = master.id;
  moved.date = day.addDays(1);
  moved.title = "Moved https://meet.example.invalid/private mail@example.invalid";
  moved.location = "Location-private";
  moved.conferenceUrl = "https://extra.example.invalid";
  auto other = master;
  other.id = "sub:home:family";
  other.date = moved.date;
  other.rrule.clear();
  other.title = "Family";
  auto local = moved;
  local.masterId.clear();
  local.originalDate = {};
  local.profileId = app_->activeProfileId();
  local.id = "local";
  local.title = "Local";
  app_->events()->reset({local, master, moved, other});
  const auto target = moved.date;
  QVariantMap options{{"subscriptionIds", QStringList{"office"}}, {"local", false}, {"details", false}, {"from", target}, {"to", target}};
  const QTemporaryDir dir;
  const auto file = QUrl::fromLocalFile(dir.filePath("limited.ics"));
  const auto preview = app_->previewCalendarExport(options);
  ASSERT_EQ(preview.value("count").toInt(), 1);
  options["token"] = preview.value("token");
  ASSERT_TRUE(app_->exportIcsToFile(file, options));
  QFile f(file.toLocalFile());
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  const auto bytes = f.readAll();
  f.close();
  EXPECT_TRUE(bytes.contains("SUMMARY:Moved"));
  for(const char* hidden : {"example.invalid", "Location-private", "RRULE", "RECURRENCE-ID", "Family", "Local", "Old time", "private"}) {
    EXPECT_FALSE(bytes.contains(hidden)) << hidden;
  }
  options["details"] = true;
  EXPECT_FALSE(app_->exportIcsToFile(file, options)) << "the redacted preview cannot authorize details";
  options.remove("token");
  options.remove("to");
  EXPECT_TRUE(app_->previewCalendarExport(options).value("invalidRange").toBool());
  EXPECT_FALSE(app_->exportIcsToFile(file, options));
  options["to"] = target.addDays(-1);
  EXPECT_FALSE(app_->exportIcsToFile(file, options));
  options["to"] = target.addDays(900);
  EXPECT_FALSE(app_->exportIcsToFile(file, options));
  app_->events()->reset({});
  ASSERT_EQ(app_->importIcs(file).value("imported").toInt(), 1);
  const auto copy = app_->events()->items().first();
  EXPECT_TRUE(copy.rrule.isEmpty());
  EXPECT_TRUE(copy.masterId.isEmpty());
  EXPECT_EQ(copy.date, target);
  EXPECT_FALSE(app_->isSubscriptionEvent(copy.id));
}

TEST_F(TimeAudit, ImportedSubscriptionSnapshotIsEditableAndRedactionIsExplicit) {
  const QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("copy.ics"));
  const auto file = QUrl::fromLocalFile(path);
  ASSERT_TRUE(writeFile(path,
                        QStringLiteral("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:sub:example:meeting\r\n"
                                       "DTSTART:20310602T100000\r\nSUMMARY:Sync\r\nDESCRIPTION:Private notes\r\n"
                                       "URL:https://docs.example.invalid/spec\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")));
  ASSERT_EQ(app_->importIcs(file).value("imported").toInt(), 1);
  ASSERT_EQ(app_->events()->rowCount(), 1);
  const QString id = app_->events()->items().first().id;
  EXPECT_FALSE(app_->isSubscriptionEvent(id));
  app_->updateEvent(id, 12, 13, QDate(2031, 6, 2));
  EXPECT_DOUBLE_EQ(app_->eventById(id).value("start").toDouble(), 12);
  ASSERT_TRUE(app_->exportIcsToFile(file, {{"details", false}}));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  const QByteArray output = f.readAll();
  EXPECT_TRUE(output.contains("SUMMARY:Sync"));
  EXPECT_FALSE(output.contains("Private notes"));
  EXPECT_FALSE(output.contains("docs.example"));
}

// TIME-10: our own export with a moved occurrence comes back as an update,
// however many times, and an earlier import's double is folded away.
TEST_F(TimeAudit, ReimportingOurExportDoesNotDoubleMovedOccurrences) {
  const QDate mon(2031, 3, 3);
  seed(QStringLiteral("FREQ=WEEKLY;COUNT=4"), 10.0, 11.0, mon);
  app_->moveOccurrence(occurrenceOn(*app_, mon.addDays(14)), 2.0, QStringLiteral("this"));
  ASSERT_EQ(app_->events()->rowCount(), 2);
  QTemporaryDir dir;
  const QString path = dir.filePath(QStringLiteral("mine.ics"));
  ASSERT_TRUE(app_->exportIcsToFile(QUrl::fromLocalFile(path)));

  for(int round = 0; round < 2; ++round) {
    const QVariantMap r = app_->importIcs(QUrl::fromLocalFile(path));
    EXPECT_EQ(r.value("imported").toInt(), 0) << "round " << round;
    EXPECT_EQ(r.value("updated").toInt(), 2) << "round " << round;
    EXPECT_EQ(app_->events()->rowCount(), 2) << "round " << round;
  }

  // The state an older build's import left: a second override of that date.
  CalEvent dup = app_->events()->items().at(1).masterId.isEmpty() ? app_->events()->items().at(0) : app_->events()->items().at(1);
  dup.id = dup.masterId + QStringLiteral("-20310317");
  app_->events()->upsert(dup);
  ASSERT_EQ(app_->events()->rowCount(), 3);
  app_->importIcs(QUrl::fromLocalFile(path));
  EXPECT_EQ(app_->events()->rowCount(), 2) << "the double is folded into one override";
  EXPECT_NEAR(occurrenceOn(*app_, mon.addDays(14)).value("start").toDouble(), 12.0, 1e-6);
}

// ── APP-122: auto-archive for any column ──

TEST_F(TimeAudit, AnyColumnArchivesAfterItsOwnDays) {
  // The test profile outlives a run: drop the column an earlier run left.
  app_->tasks()->reset({});
  for(const QVariant& s : app_->statuses()) {
    if(s.toMap().value("name").toString() == QStringLiteral("Obsolete")) {
      app_->deleteStatus(s.toMap().value("id").toString());
    }
  }
  app_->addStatus(QStringLiteral("Obsolete"));
  ASSERT_EQ(app_->statuses().constLast().toMap().value("name").toString(), QStringLiteral("Obsolete"));
  const QString obsolete = app_->statuses().constLast().toMap().value("id").toString();
  ASSERT_FALSE(obsolete.isEmpty());
  EXPECT_EQ(app_->statusArchiveDays(obsolete), 0) << "a new column never archives by default";
  app_->setStatusArchiveDays(obsolete, 3);
  EXPECT_EQ(app_->statusArchiveDays(obsolete), 3);

  const QDateTime moved(kMon, QTime(10, 0));
  Task old;
  old.id = QStringLiteral("OB-1");
  old.status = obsolete;
  old.statusChangedAt = moved;
  Task fresh = old;
  fresh.id = QStringLiteral("OB-2");
  fresh.statusChangedAt = moved.addDays(2);
  Task todo = old;
  todo.id = QStringLiteral("TD-1");
  todo.status = QStringLiteral("todo");
  app_->tasks()->reset({old, fresh, todo});

  app_->runAutomationAt(moved.addDays(3));
  EXPECT_TRUE(app_->tasks()->items().at(0).archived) << "three days in Obsolete";
  EXPECT_FALSE(app_->tasks()->items().at(1).archived) << "one day in Obsolete";
  EXPECT_FALSE(app_->tasks()->items().at(2).archived) << "To Do has no limit";
}

// Done keeps one number, the Settings → Tasks slider; the column menu writes
// the same one.
TEST_F(TimeAudit, DoneArchiveDaysAreTheSettingsSlider) {
  EXPECT_EQ(app_->statusArchiveDays(QStringLiteral("done")), 7) << "the slider's default";
  app_->setStatusArchiveDays(QStringLiteral("done"), 2);
  EXPECT_EQ(app_->settingsMapForTest().value("tasks").toMap().value("archiveDoneAfterDays").toInt(), 2);
  EXPECT_EQ(app_->statusArchiveDays(QStringLiteral("done")), 2);
  app_->setStatusArchiveDays(QStringLiteral("done"), 0);
  Task done;
  done.id = QStringLiteral("DN-1");
  done.status = QStringLiteral("done");
  done.statusChangedAt = QDateTime(kMon, QTime(10, 0));
  app_->tasks()->reset({done});
  app_->runAutomationAt(QDateTime(kMon.addDays(60), QTime(10, 0)));
  EXPECT_FALSE(app_->tasks()->items().at(0).archived) << "0 = never";
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  // Windows ignores XDG_DATA_HOME. Keep both state and delivery markers
  // in this invocation's directory so a previous run cannot retain profiles.
  if(!scratch.isValid()) {
    return 1;
  }
  heap::paths::setDataDir(scratch.path());
  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
