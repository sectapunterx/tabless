// Regressions from the 2026-09-30 e2e audit, tasks area.
//
// Each block names the finding it pins (TASKS-n in the audit's FINDINGS.md).
// Headless via offscreen QPA + AppDataLocation test mode, like every other
// AppController suite.

#include "AppController.h"
#include "Models.h"

#include <QApplication>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimeZone>

#include <gtest/gtest.h>

namespace {

Task makeTask(const QString& id, const QString& status, double rank = 0.0) {
  Task t;
  t.id = id;
  t.title = id;
  t.priority = QStringLiteral("P2");
  t.status = status;
  t.rank = rank;
  t.statusChangedAt = QDateTime::currentDateTime();
  return t;
}

}  // namespace

class AuditTasksTest : public ::testing::Test {
 protected:
  void SetUp() override {
    // Every test starts from the demo seed: one of them deletes a column, and
    // the profile would otherwise carry that into the next.
    QDir(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).removeRecursively();
    app_ = std::make_unique<AppController>();
    app_->clearPendingUndo();
    // The demo seed ships these columns; tests that need others add them.
    ASSERT_GE(statusIdx(QStringLiteral("todo")), 0);
    ASSERT_GE(statusIdx(QStringLiteral("done")), 0);
  }

  void TearDown() override {
    app_.reset();
  }

  const Task& task(const QString& id) const {
    return app_->tasks()->items().at(app_->tasks()->indexOfId(id));
  }

  bool has(const QString& id) const {
    return app_->tasks()->indexOfId(id) >= 0;
  }

  QVariantMap editDraft(const QString& id) const {
    QVariantMap d = app_->taskById(id);
    d["_isNew"] = false;
    d["_originalId"] = id;
    return d;
  }

  int statusIdx(const QString& id) const {
    const QVariantList sts = app_->statuses();
    for(int i = 0; i < sts.size(); ++i) {
      if(sts.at(i).toMap().value("id").toString() == id) {
        return i;
      }
    }
    return -1;
  }

  QStringList columnNames() const {
    QStringList out;
    for(const QVariant& v : app_->statuses()) {
      out << v.toMap().value("name").toString();
    }
    return out;
  }

  std::unique_ptr<AppController> app_;
};

// ── TASKS-2: an editor save keeps what the editor does not show ──

TEST_F(AuditTasksTest, SavingFromTheEditorKeepsRankLinksAndLabelColours) {
  Task a = makeTask(QStringLiteral("A"), QStringLiteral("todo"), 5000.0);
  a.links = {TaskLink{QStringLiteral("blocks"), QStringLiteral("B")}};
  a.labels = {Label{QStringLiteral("infra"), QStringLiteral("#ff0000")}};
  app_->tasks()->reset({a, makeTask(QStringLiteral("B"), QStringLiteral("todo"), 1000.0)});

  QVariantMap d = editDraft(QStringLiteral("A"));
  // The editor hands labels back as plain text.
  d["labels"] = QVariantList{QStringLiteral("infra"), QStringLiteral("new")};
  ASSERT_TRUE(app_->saveTask(d));

  const Task& after = task(QStringLiteral("A"));
  EXPECT_DOUBLE_EQ(after.rank, 5000.0) << "a save must not move the card";
  ASSERT_EQ(after.links.size(), 1);
  EXPECT_EQ(after.links.first().targetId, QStringLiteral("B"));
  ASSERT_EQ(after.labels.size(), 2);
  EXPECT_EQ(after.labels.at(0).color, QStringLiteral("#ff0000"));
  EXPECT_TRUE(after.labels.at(1).color.isEmpty());
}

// ── TASKS-3: manual order works with rank-0 cards ──

TEST_F(AuditTasksTest, ANewCardLandsOnTopOfARankZeroColumn) {
  app_->tasks()->reset({makeTask(QStringLiteral("X-1"), QStringLiteral("todo")), makeTask(QStringLiteral("X-2"), QStringLiteral("todo"))});
  QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
  d["title"] = QStringLiteral("fresh");
  const QString id = d.value("id").toString();
  ASSERT_TRUE(app_->saveTask(d));
  EXPECT_LT(task(id).rank, task(QStringLiteral("X-1")).rank);
  EXPECT_LT(task(id).rank, task(QStringLiteral("X-2")).rank);
}

TEST_F(AuditTasksTest, DroppingOnTopOfARankZeroCardMovesIt) {
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo")), makeTask(QStringLiteral("B"), QStringLiteral("todo"))});
  app_->moveTaskTo(QStringLiteral("B"), QStringLiteral("todo"), QStringLiteral("A"));
  EXPECT_LT(task(QStringLiteral("B")).rank, task(QStringLiteral("A")).rank);
}

TEST_F(AuditTasksTest, TiedRanksAreSpreadWhenAProfileIsLoaded) {
  QVector<Task> tasks{makeTask(QStringLiteral("B"), QStringLiteral("todo")), makeTask(QStringLiteral("A"), QStringLiteral("todo"))};
  QVector<Task> copy = tasks;
  EXPECT_EQ(heap::board::spreadTiedRanks(copy), 2);
  EXPECT_LT(copy[1].rank, copy[0].rank) << "A sorted before B by id, and keeps that place";
}

// ── TASKS-6: due and scheduled each carry their own clock flag ──

TEST_F(AuditTasksTest, SchedulingATaskLeavesADateOnlyDeadlineDateOnly) {
  Task t = makeTask(QStringLiteral("S-1"), QStringLiteral("todo"));
  t.dueAt = QDateTime(QDate(2026, 10, 20), QTime(0, 0));
  app_->tasks()->reset({t});

  app_->scheduleTask(QStringLiteral("S-1"), 14.0, QDate(2026, 10, 12));

  const Task& after = task(QStringLiteral("S-1"));
  EXPECT_TRUE(after.scheduledHasTime);
  EXPECT_FALSE(after.dueHasTime) << "the deadline must not turn into a 00:00 deadline";
  const QVariantMap m = app_->taskById(QStringLiteral("S-1"));
  EXPECT_FALSE(m.value("dueHasTime").toBool());
  EXPECT_TRUE(m.value("scheduledHasTime").toBool());
}

TEST_F(AuditTasksTest, EditorDraftFlagsArePerField) {
  QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
  d["title"] = QStringLiteral("mixed");
  d["dueAt"] = QDateTime(QDate(2026, 10, 20), QTime(0, 0));
  d["scheduledAt"] = QDateTime(QDate(2026, 10, 12), QTime(9, 30));
  d["dueHasTime"] = false;
  d["scheduledHasTime"] = true;
  const QString id = d.value("id").toString();
  ASSERT_TRUE(app_->saveTask(d));
  EXPECT_FALSE(task(id).dueHasTime);
  EXPECT_TRUE(task(id).scheduledHasTime);
}

// ── TASKS-7 / TIME-12: every mutating action is one undo step ──

TEST_F(AuditTasksTest, ColumnEditsAreUndoable) {
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo"))});
  const QStringList before = columnNames();

  app_->addStatus(QStringLiteral("QA"), QStringLiteral("#123456"));
  ASSERT_EQ(columnNames().size(), before.size() + 1);
  app_->undo();
  EXPECT_EQ(columnNames(), before);

  app_->renameStatus(QStringLiteral("todo"), QStringLiteral("Later"));
  app_->undo();
  EXPECT_EQ(columnNames(), before);

  app_->setStatusWipLimit(QStringLiteral("todo"), 4);
  app_->undo();
  EXPECT_EQ(app_->statuses().at(statusIdx(QStringLiteral("todo"))).toMap().value("wip").toInt(), 0);

  app_->moveStatus(QStringLiteral("todo"), before.size() - 1);
  app_->undo();
  EXPECT_EQ(columnNames(), before);

  // And undo after a rename never reaches back into an older, unrelated task.
  EXPECT_TRUE(has(QStringLiteral("A")));
}

TEST_F(AuditTasksTest, RenameThenUndoDoesNotDeleteTheTaskCreatedBefore) {
  app_->tasks()->reset({});
  QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
  d["title"] = QStringLiteral("keep me");
  const QString id = d.value("id").toString();
  ASSERT_TRUE(app_->saveTask(d));
  app_->renameStatus(QStringLiteral("todo"), QStringLiteral("Inbox"));
  app_->undo();
  EXPECT_TRUE(has(id)) << "Ctrl+Z after a rename undid the task creation instead";
}

TEST_F(AuditTasksTest, ScheduleTemplateTimerAndSnoozeAreOneStepEach) {
  Task t = makeTask(QStringLiteral("T-1"), QStringLiteral("todo"));
  t.dueAt = QDateTime(QDate(2026, 10, 20), QTime(16, 0));
  t.dueHasTime = true;
  app_->tasks()->reset({t});
  const int events = app_->events()->rowCount();

  app_->scheduleTask(QStringLiteral("T-1"), 10.0, QDate(2026, 10, 12));
  EXPECT_EQ(app_->events()->rowCount(), events + 1);
  app_->undo();
  EXPECT_EQ(app_->events()->rowCount(), events) << "the focus block must go with the undo";
  EXPECT_FALSE(task(QStringLiteral("T-1")).scheduledAt.isValid());

  app_->startTaskTimer(QStringLiteral("T-1"));
  EXPECT_TRUE(task(QStringLiteral("T-1")).timerStartedAt.isValid());
  app_->undo();
  EXPECT_FALSE(task(QStringLiteral("T-1")).timerStartedAt.isValid());

  app_->snoozeDeadline(QStringLiteral("T-1"), 3600);
  app_->undo();
  EXPECT_EQ(task(QStringLiteral("T-1")).dueAt, t.dueAt);

  const int rows = app_->tasks()->rowCount();
  app_->createTaskFromTemplate(QStringLiteral("PR review"));
  EXPECT_EQ(app_->tasks()->rowCount(), rows + 1);
  app_->undo();
  EXPECT_EQ(app_->tasks()->rowCount(), rows);
}

TEST_F(AuditTasksTest, AnUndoGroupRecordsOneStep) {
  app_->tasks()->reset({});
  const int depth = app_->undoDepth();
  app_->beginUndoGroup(QStringLiteral("sync"));
  QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
  d["title"] = QStringLiteral("sync with Maria");
  const QString id = d.value("id").toString();
  ASSERT_TRUE(app_->saveTask(d));
  QVariantMap ev = app_->newEventDraft(15.0, QDate(2026, 10, 12));
  ev["title"] = QStringLiteral("sync with Maria");
  ev["type"] = QStringLiteral("sync");
  ev["taskId"] = id;
  app_->saveEvent(ev);
  app_->endUndoGroup();
  EXPECT_EQ(app_->undoDepth(), depth + 1);
  app_->undo();
  EXPECT_FALSE(has(id));
}

// The toast's Undo takes back the action it names, not whatever came after.
TEST_F(AuditTasksTest, ToastUndoUndoesTheActionItNames) {
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo"), 1024.0),
                        makeTask(QStringLiteral("B"), QStringLiteral("todo"), 2048.0),
                        makeTask(QStringLiteral("C"), QStringLiteral("todo"), 3072.0)});
  double serial = 0;
  QObject::connect(app_.get(), &AppController::undoableToast, [&](const QString&, int) {
    serial = app_->undoSerialForToast();
  });
  app_->deleteTask(QStringLiteral("A"));
  ASSERT_GT(serial, 0.0);
  // Something else happens before the user reaches the toast.
  app_->moveTaskTo(QStringLiteral("C"), QStringLiteral("todo"), QStringLiteral("B"));
  const double cRank = task(QStringLiteral("C")).rank;

  EXPECT_TRUE(app_->undoEntry(serial));
  EXPECT_TRUE(has(QStringLiteral("A"))) << "the deletion the toast named is undone";
  EXPECT_DOUBLE_EQ(task(QStringLiteral("C")).rank, cRank) << "the later reorder stays";
}

TEST_F(AuditTasksTest, ToastUndoRefusesWhenTheSameThingChangedSince) {
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo"), 1024.0)});
  double serial = 0;
  QObject::connect(app_.get(), &AppController::undoableToast, [&](const QString&, int) {
    serial = app_->undoSerialForToast();
  });
  app_->moveTask(QStringLiteral("A"), QStringLiteral("prog"));
  const double moveSerial = serial;
  app_->setArchived(QStringLiteral("A"), true);  // touches A again
  EXPECT_FALSE(app_->undoEntry(moveSerial));
  EXPECT_EQ(task(QStringLiteral("A")).status, QStringLiteral("prog"));
  EXPECT_TRUE(task(QStringLiteral("A")).archived);
}

// ── TASKS-18: undoing a column delete keeps the column edits made after it ──

TEST_F(AuditTasksTest, UndoingAColumnDeleteKeepsLaterColumnEdits) {
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo"))});
  app_->addStatus(QStringLiteral("QA"), QString());
  double serial = 0;
  QObject::connect(app_.get(), &AppController::undoableToast, [&](const QString&, int) {
    serial = app_->undoSerialForToast();
  });
  app_->deleteStatus(QStringLiteral("qa"));
  const double deleteSerial = serial;
  app_->renameStatus(QStringLiteral("todo"), QStringLiteral("Inbox"));

  ASSERT_TRUE(app_->undoEntry(deleteSerial));
  EXPECT_TRUE(columnNames().contains(QStringLiteral("QA")));
  EXPECT_TRUE(columnNames().contains(QStringLiteral("Inbox"))) << "the rename made after the delete must survive";
}

// ── TASKS-15: recurring completion ──

TEST_F(AuditTasksTest, ALateRecurringTaskSpawnsItsNextOccurrenceInTheFuture) {
  const QDate today = QDate::currentDate();
  Task t = makeTask(QStringLiteral("R-1"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:week");
  t.dueAt = QDateTime(today.addDays(-21), QTime(0, 0));
  app_->tasks()->reset({t});
  app_->moveTask(QStringLiteral("R-1"), QStringLiteral("done"));
  ASSERT_TRUE(has(QStringLiteral("R-1-r1")));
  EXPECT_GT(task(QStringLiteral("R-1-r1")).dueAt.date(), today);
  EXPECT_LE(task(QStringLiteral("R-1-r1")).dueAt.date(), today.addDays(7));
}

TEST_F(AuditTasksTest, DoneAgainAfterReopeningDoesNotSpawnASecondCopy) {
  Task t = makeTask(QStringLiteral("R-1"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:day");
  t.dueAt = QDateTime(QDate::currentDate(), QTime(0, 0));
  app_->tasks()->reset({t});
  app_->moveTask(QStringLiteral("R-1"), QStringLiteral("done"));
  app_->moveTask(QStringLiteral("R-1"), QStringLiteral("prog"));
  app_->moveTask(QStringLiteral("R-1"), QStringLiteral("done"));
  EXPECT_TRUE(has(QStringLiteral("R-1-r1")));
  EXPECT_FALSE(has(QStringLiteral("R-1-r2")));
}

TEST_F(AuditTasksTest, TheNextOccurrenceResetsItsChecklistAndFindsAColumn) {
  // Drop To Do: the copy must land in a column that exists.
  app_->tasks()->reset({});
  app_->deleteStatus(QStringLiteral("todo"));
  ASSERT_LT(statusIdx(QStringLiteral("todo")), 0);
  const QString first = app_->statuses().constFirst().toMap().value("id").toString();

  Task t = makeTask(QStringLiteral("R-1"), first);
  t.recurrence = QStringLiteral("every:day");
  t.dueAt = QDateTime(QDate::currentDate(), QTime(0, 0));
  t.desc = QStringLiteral("- [x] one\n- [X] two\n- [ ] three\nnot [x] a list");
  app_->tasks()->reset({t});
  app_->moveTask(QStringLiteral("R-1"), QStringLiteral("done"));
  ASSERT_TRUE(has(QStringLiteral("R-1-r1")));
  EXPECT_EQ(task(QStringLiteral("R-1-r1")).status, first);
  EXPECT_EQ(task(QStringLiteral("R-1-r1")).desc, QStringLiteral("- [ ] one\n- [ ] two\n- [ ] three\nnot [x] a list"));
}

TEST_F(AuditTasksTest, RecurringWorkAvoidsIdsUsedInOtherWorkspaces) {
  const auto original = app_->activeProfileId();
  const auto second = app_->createProfile(QStringLiteral("Other"));
  ASSERT_FALSE(second.isEmpty());
  app_->setActiveProfileId(second);
  app_->tasks()->reset({makeTask(QStringLiteral("R-4-r1"), QStringLiteral("todo"))});
  app_->setActiveProfileId(original);
  Task t = makeTask(QStringLiteral("R-4"), QStringLiteral("prog"));
  t.recurrence = QStringLiteral("every:day");
  t.scheduledAt = QDateTime(QDate::currentDate(), QTime(10, 0));
  app_->tasks()->reset({t});
  app_->moveTask(t.id, QStringLiteral("done"));
  EXPECT_EQ(task(t.id).local.nextOccurrenceId, QStringLiteral("R-4-r2"));
  EXPECT_TRUE(has(QStringLiteral("R-4-r2")));
  EXPECT_FALSE(has(QStringLiteral("R-4-r1")));
  app_->setActiveProfileId(second);
  EXPECT_TRUE(has(QStringLiteral("R-4-r1")));
  EXPECT_FALSE(has(QStringLiteral("R-4-r2")));
}

TEST_F(AuditTasksTest, RecurringWorkDoesNotLandInAReorderedDoneColumn) {
  app_->tasks()->reset({});
  app_->moveStatus(QStringLiteral("done"), 0);
  app_->setStatusCategory(QStringLiteral("todo"), QStringLiteral("done"));
  app_->addStatus(QStringLiteral("Ready"), QString());
  app_->setStatusCategory(QStringLiteral("ready"), QStringLiteral("todo"));
  ASSERT_EQ(app_->statusCategory(QStringLiteral("todo")), QStringLiteral("done"));
  ASSERT_GE(statusIdx(QStringLiteral("ready")), 0);
  Task t = makeTask(QStringLiteral("R-4"), QStringLiteral("prog"));
  t.recurrence = QStringLiteral("every:day");
  t.scheduledAt = QDateTime(QDate::currentDate(), QTime(10, 0));
  app_->tasks()->reset({t});
  app_->moveTask(t.id, QStringLiteral("done"));
  const QString next = task(t.id).local.nextOccurrenceId;
  ASSERT_TRUE(has(next));
  EXPECT_EQ(task(next).status, QStringLiteral("ready"));
  EXPECT_EQ(app_->newTaskDraft({}).value("status").toString(), task(next).status);
  auto draft = app_->newQuickTaskDraft();
  EXPECT_EQ(draft.value("status").toString(), task(next).status);
  draft["status"] = QStringLiteral("removed-column");
  draft["title"] = QStringLiteral("Stay open");
  ASSERT_TRUE(app_->saveTask(draft));
  EXPECT_EQ(task(draft.value("id").toString()).status, task(next).status);
  EXPECT_EQ(app_->newTaskDraft(QStringLiteral("done")).value("status").toString(), QStringLiteral("done"));
  app_->deleteStatus(QStringLiteral("todo"));
  app_->moveTask(next, QStringLiteral("done"));
  const QString again = task(next).local.nextOccurrenceId;
  ASSERT_TRUE(has(again));
  EXPECT_EQ(task(again).status, QStringLiteral("ready"));
  EXPECT_EQ(task(again).scheduledAt, t.scheduledAt.addDays(2));
}

TEST_F(AuditTasksTest, PreviewAndCompletionAgreeWhenWorkPrecedesAPersonalDeadline) {
  const QDate today = QDate::currentDate();
  Task t = makeTask(QStringLiteral("R-5"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:week");
  t.scheduledAt = QDateTime(today.addDays(1), QTime(10, 15));
  t.scheduledHasTime = true;
  t.dueAt = t.scheduledAt.addDays(4);
  t.local.myDueAt = QDateTime(today.addDays(3), QTime(18, 30));
  t.local.myDueHasTime = true;
  app_->tasks()->reset({t});
  const QDate plan = today.addDays(8);
  const QDate due = today.addDays(10);
  const auto blocks = app_->calendarRepeats(plan, plan);
  const auto deadlines = app_->calendarRepeats(due, due);
  ASSERT_EQ(blocks.size(), 1);
  ASSERT_EQ(deadlines.size(), 1);
  const auto block = blocks.first().toMap();
  const auto limit = deadlines.first().toMap();
  EXPECT_EQ(block.value("date").toDate(), plan);
  EXPECT_EQ(block.value("repeatKind").toString(), QStringLiteral("plan"));
  EXPECT_DOUBLE_EQ(block.value("hour").toDouble(), 10.25);
  EXPECT_EQ(limit.value("date").toDate(), due);
  EXPECT_EQ(limit.value("repeatKind").toString(), QStringLiteral("due"));
  EXPECT_DOUBLE_EQ(limit.value("hour").toDouble(), 18.5);
  EXPECT_TRUE(app_->calendarRepeats(plan, plan, {{"timed", false}}).isEmpty());
  EXPECT_TRUE(app_->calendarRepeats(due, due, {{"deadlines", false}}).isEmpty());
  app_->moveTask(t.id, QStringLiteral("done"));
  const QString next = task(t.id).local.nextOccurrenceId;
  ASSERT_TRUE(has(next));
  EXPECT_EQ(task(next).scheduledAt, block.value("scheduledAt").toDateTime());
  EXPECT_EQ(task(next).dueAt, limit.value("dueAt").toDateTime());
  EXPECT_EQ(block.value("dueAt"), limit.value("dueAt"));
  app_->moveTask(t.id, QStringLiteral("prog"));
  EXPECT_TRUE(app_->calendarRepeats(plan, due).isEmpty());
  EXPECT_EQ(app_->calendarRepeats(plan.addDays(7), due.addDays(7)).size(), 2);
}

TEST_F(AuditTasksTest, AWeeklyPreviewCombinesThePlanAndDeadlineOnlyWhenTheyShareALocalDay) {
  const QDate origin = QDate::currentDate().addDays(3);
  const QDate next = origin.addDays(7);
  Task t = makeTask("R-ZONE", "todo");
  t.recurrence = "every:week";
  t.scheduledAt = QDateTime(origin, QTime(12, 15));
  t.scheduledHasTime = true;
  t.dueHasTime = true;
  for(const int offset : {-12, 14}) {
    t.dueAt = QDateTime(origin, offset < 0 ? QTime(23, 30) : QTime(0, 30), QTimeZone(offset * 3600));
    app_->tasks()->reset({t});
    const auto due = t.dueAt.addDays(7).toLocalTime();
    const auto limits = app_->calendarRepeats(due.date(), due.date(), {{"timed", false}});
    ASSERT_EQ(limits.size(), 1);
    const auto limit = limits.first().toMap();
    EXPECT_EQ(limit.value("repeatKind").toString(), "due");
    EXPECT_DOUBLE_EQ(limit.value("hour").toDouble(), due.time().hour() + due.time().minute() / 60.0);
    const auto all = app_->calendarRepeats(next.addDays(-2), next.addDays(2));
    ASSERT_EQ(all.size(), next == due.date() ? 1 : 2);
    EXPECT_EQ(all.first().toMap().value("repeatKind").toString(), next == due.date() ? "both" : "plan");
  }
}

TEST_F(AuditTasksTest, ARecurringAlarmKeepsItsOwnLocalClockBesideAnExplicitPlanAndDeadline) {
  const QDate origin = QDate::currentDate().addDays(3);
  Task t = makeTask("R-8", "todo");
  t.recurrence = "every:week";
  t.local.reminder = true;
  for(const int offset : {-12, 14}) {
    t.local.remindAt = QDateTime(origin, offset < 0 ? QTime(23, 30) : QTime(0, 30), QTimeZone(offset * 3600));
    t.scheduledAt = t.dueAt = {};
    for(const bool extra : {false, true}) {
      if(extra) {
        t.scheduledAt = QDateTime(origin, QTime(12, 15));
        t.dueAt = t.scheduledAt.addSecs(3600);
        t.scheduledHasTime = t.dueHasTime = true;
      }
      app_->tasks()->reset({t});
      const auto at = t.local.remindAt.addDays(7).toLocalTime();
      const auto alerts = app_->calendarRepeats(at.date(), at.date(), {{"timed", false}, {"deadlines", false}});
      ASSERT_EQ(alerts.size(), 1);
      EXPECT_EQ(alerts.first().toMap().value("repeatKind").toString(), "reminder");
      EXPECT_DOUBLE_EQ(alerts.first().toMap().value("hour").toDouble(), at.time().hour() + at.time().minute() / 60.0);
      EXPECT_EQ(app_->taskById(t.id).value("recurrenceAnchor").toDateTime().date(), origin);
      const auto all = app_->calendarRepeats(origin.addDays(5), origin.addDays(9));
      EXPECT_EQ(all.size(), extra ? 2 : 1);
    }
  }
}

TEST_F(AuditTasksTest, ASharedDayIsOneForecastAndAStandaloneReminderUsesItsOwnClock) {
  const QDate today = QDate::currentDate();
  Task t = makeTask(QStringLiteral("R-6"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:week");
  t.scheduledAt = QDateTime(today, QTime(10, 0));
  t.scheduledHasTime = true;
  t.dueAt = QDateTime(today, QTime(17, 0));
  t.dueHasTime = true;
  Task r = makeTask(QStringLiteral("R-7"), QStringLiteral("todo"));
  r.recurrence = QStringLiteral("every:week");
  r.local.reminder = true;
  r.local.remindAt = QDateTime(today, QTime(11, 45));
  app_->tasks()->reset({t, r});
  const QDate next = today.addDays(7);
  const auto both = app_->calendarRepeats(next, next, {{"reminders", false}});
  ASSERT_EQ(both.size(), 1);
  EXPECT_EQ(both.first().toMap().value("repeatKind").toString(), QStringLiteral("both"));
  const auto limits = app_->calendarRepeats(next, next, {{"reminders", false}, {"timed", false}});
  ASSERT_EQ(limits.size(), 1);
  EXPECT_DOUBLE_EQ(limits.first().toMap().value("hour").toDouble(), 17.0);
  const auto alerts = app_->calendarRepeats(next, next, {{"deadlines", false}, {"timed", false}});
  ASSERT_EQ(alerts.size(), 1);
  EXPECT_DOUBLE_EQ(alerts.first().toMap().value("hour").toDouble(), 11.75);
  app_->moveTask(r.id, QStringLiteral("done"));
  const QString copy = task(r.id).local.nextOccurrenceId;
  ASSERT_TRUE(has(copy));
  EXPECT_EQ(task(copy).local.remindAt, alerts.first().toMap().value("remindAt").toDateTime());
}

TEST_F(AuditTasksTest, RepeatedPlanHasIndependentStepsAndNoTicketState) {
  Task t = makeTask(QStringLiteral("R-1"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:week");
  t.dueAt = QDateTime(QDate::currentDate().addDays(1), QTime(8, 0));
  t.local.myDueAt = t.dueAt.addDays(2);
  t.local.myDueHasTime = true;
  t.local.myPriority = QStringLiteral("P0");
  t.priority = QStringLiteral("P2");
  t.estimateMinutes = 75;
  t.scheduledAt = t.local.myDueAt.addDays(-1);
  t.scheduledHasTime = true;
  t.scheduledMinutes = 25;
  t.desc = QStringLiteral("Проверка\n\n- [x] 🐙\n\n~~~text\n- [X] literal\n~~~");
  t.local.notes = QStringLiteral("private report");
  t.local.commentDraft = QStringLiteral("do not send");
  t.local.reviewDrafts = QJsonObject{{QStringLiteral("mr:41"), 2}};
  t.local.issueDrafts = QJsonObject{{QStringLiteral("new"), true}};
  t.local.worklogs = QJsonObject{{QStringLiteral("spent"), 7}};
  t.local.checklist = {{QStringLiteral("one"), QStringLiteral("Release"), 1, true, true, {}},
                       {QStringLiteral("two"), QStringLiteral("CI"), 2, true, false, QStringLiteral("CI-4")}};
  t.local.related = {{QStringLiteral("link"), QStringLiteral("partOf"), QStringLiteral("OLD-5"), {}}};
  t.branch = QStringLiteral("weekly/last");
  t.formerIds = {QStringLiteral("R-0")};
  app_->tasks()->reset({t});
  app_->moveTask(t.id, QStringLiteral("done"));
  const QString id = QStringLiteral("R-1-r1");
  ASSERT_TRUE(has(id));
  const Task copy = task(id);
  EXPECT_EQ(copy.local.checklist.size(), 2);
  for(qsizetype i = 0; i < copy.local.checklist.size(); ++i) {
    const auto& row = copy.local.checklist.at(i);
    EXPECT_EQ(row.text, t.local.checklist.at(i).text);
    EXPECT_EQ(row.level, t.local.checklist.at(i).level);
    EXPECT_NE(row.id, t.local.checklist.at(i).id);
    EXPECT_FALSE(row.id.isEmpty());
    EXPECT_FALSE(row.done || row.autoDone);
    EXPECT_TRUE(row.cardId.isEmpty());
  }
  EXPECT_EQ(copy.desc, QStringLiteral("Проверка\n\n- [ ] 🐙\n\n~~~text\n- [X] literal\n~~~"));
  EXPECT_TRUE(copy.local.notes.isEmpty() && copy.local.commentDraft.isEmpty() && copy.local.related.isEmpty());
  EXPECT_TRUE(copy.local.issueDrafts.isEmpty() && copy.local.reviewDrafts.isEmpty() && copy.local.worklogs.isEmpty());
  EXPECT_TRUE(copy.formerIds.isEmpty() && copy.branch.isEmpty());
  EXPECT_EQ(copy.dueAt, t.local.myDueAt.addDays(7));
  EXPECT_TRUE(copy.dueHasTime && copy.local.myDueAt.isNull());
  EXPECT_EQ(copy.priority, t.local.myPriority);
  EXPECT_EQ(copy.scheduledAt, t.scheduledAt.addDays(7));
  EXPECT_EQ(copy.scheduledMinutes, 25);
  EXPECT_EQ(copy.estimateMinutes, 75);
  EXPECT_EQ(task(t.id).local.checklist, t.local.checklist);
  app_->undo();
  EXPECT_FALSE(has(id));
  EXPECT_EQ(task(t.id).local.checklist, t.local.checklist);
  EXPECT_EQ(task(t.id).local.commentDraft, t.local.commentDraft);
}

TEST_F(AuditTasksTest, ARescheduledRenamedSuccessorIsNotSpawnedAgain) {
  Task t = makeTask(QStringLiteral("R-1"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:day");
  t.dueAt = QDateTime(QDate::currentDate(), QTime(10, 0));
  app_->tasks()->reset({t});
  app_->moveTask(t.id, QStringLiteral("done"));
  const QString id = task(t.id).local.nextOccurrenceId;
  ASSERT_TRUE(has(id));
  auto next = editDraft(id);
  next["id"] = QStringLiteral("PLANNED-15");
  next["dueAt"] = t.dueAt.addDays(7);
  ASSERT_TRUE(app_->saveTask(next));
  ASSERT_EQ(task(t.id).local.nextOccurrenceId, QStringLiteral("PLANNED-15"));
  app_->moveTask(t.id, QStringLiteral("prog"));
  app_->moveTask(t.id, QStringLiteral("done"));
  EXPECT_EQ(app_->tasks()->rowCount(), 2);
}

TEST_F(AuditTasksTest, RepeatingALongTitlePreservesItAndEmitsOneActionableReceipt) {
  Task source = makeTask(QStringLiteral("LONG-91"), QStringLiteral("done"));
  source.title = QString(530, QLatin1Char('A')) + QStringLiteral(" — итог");
  app_->tasks()->reset({source});
  const QSignalSpy plain(app_.get(), &AppController::toast);
  const QSignalSpy actions(app_.get(), &AppController::undoableToast);
  const auto id = app_->repeatPersonalTask(app_->activeProfileId(), source.id, source.title, {});
  ASSERT_TRUE(has(id));
  EXPECT_EQ(task(id).title, source.title);
  EXPECT_EQ(plain.count(), 0);
  EXPECT_EQ(actions.count(), 1);
}

TEST_F(AuditTasksTest, ManualRepeatOnlyCopiesReviewedFieldsAndUndoesAsOneAction) {
  Task t = makeTask(QStringLiteral("R-1"), QStringLiteral("done"));
  t.recurrence = QStringLiteral("every:day");
  t.estimateMinutes = 90;
  t.desc = QStringLiteral("private report");
  t.local.notes = QStringLiteral("operator log");
  t.local.checklist = {{QStringLiteral("old"), QStringLiteral("prepare"), 1, true, false, QStringLiteral("linked")}};
  t.local.remindAt = QDateTime::currentDateTime();
  t.local.reminder = true;
  app_->tasks()->reset({t});
  const QVariantMap options{{QStringLiteral("plan"), true}, {QStringLiteral("estimate"), true}};
  EXPECT_TRUE(app_->repeatPersonalTask(QStringLiteral("gone"), t.id, QStringLiteral("Next"), options).isEmpty());
  EXPECT_TRUE(app_->repeatPersonalTask(app_->activeProfileId(), t.id, QStringLiteral("   "), options).isEmpty());
  const auto id = app_->repeatPersonalTask(app_->activeProfileId(), t.id, QStringLiteral("Next"), options);
  ASSERT_TRUE(has(id));
  const auto repeated = task(id);
  EXPECT_EQ(repeated.title, QStringLiteral("Next"));
  EXPECT_TRUE(repeated.local.notes.isEmpty() && repeated.desc.isEmpty() && repeated.recurrence.isEmpty());
  EXPECT_FALSE(repeated.local.reminder);
  EXPECT_EQ(repeated.estimateMinutes, 90);
  ASSERT_EQ(repeated.local.checklist.size(), 1);
  EXPECT_NE(repeated.local.checklist.first().id, QStringLiteral("old"));
  EXPECT_TRUE(repeated.local.checklist.first().cardId.isEmpty() && !repeated.local.checklist.first().done);
  app_->undo();
  EXPECT_FALSE(has(id));
  ASSERT_TRUE(has(t.id));
  EXPECT_EQ(task(t.id), t);
}

TEST_F(AuditTasksTest, ExplicitArchiveQueryRestoresOnlyArchivedRowsAndKeepsTheRestSelected) {
  Task first = makeTask(QStringLiteral("A-1"), QStringLiteral("done"));
  Task second = makeTask(QStringLiteral("A-2"), QStringLiteral("done"));
  Task active = makeTask(QStringLiteral("A-3"), QStringLiteral("todo"));
  first.archived = second.archived = true;
  active.priority = QStringLiteral("P0");
  app_->tasks()->reset({first, second, active});
  app_->setSelectionFilter(QStringLiteral("is:archived OR priority:p0"), {}, false);
  app_->setSelectedTaskIds({first.id, second.id, active.id});
  EXPECT_EQ(app_->selectedArchivedCount(), 2);
  EXPECT_TRUE(app_->taskInCurrentFilter(first.id));
  app_->setSelectedTasksArchived(false);
  EXPECT_FALSE(task(first.id).archived || task(second.id).archived || task(active.id).archived);
  EXPECT_EQ(app_->selectedTaskIds(), QStringList{active.id});
  app_->undo();
  EXPECT_TRUE(task(first.id).archived && task(second.id).archived);
  EXPECT_FALSE(task(active.id).archived);
}

TEST_F(AuditTasksTest, TheRecurrenceIsNamedInTheMoveToast) {
  Task t = makeTask(QStringLiteral("R-1"), QStringLiteral("todo"));
  t.recurrence = QStringLiteral("every:day");
  t.dueAt = QDateTime(QDate::currentDate(), QTime(0, 0));
  app_->tasks()->reset({t});
  QSignalSpy spy(app_.get(), &AppController::undoableToast);
  app_->moveTask(QStringLiteral("R-1"), QStringLiteral("done"));
  ASSERT_EQ(spy.count(), 1);
  // The next one by its day, not by the copy's "-r1" id and an ISO date (A2-19).
  const QString msg = spy.at(0).at(0).toString();
  EXPECT_TRUE(msg.contains(QStringLiteral("next one"))) << msg.toStdString();
  EXPECT_FALSE(msg.contains(QStringLiteral("R-1-r1"))) << msg.toStdString();
}

// ── TASKS-26: a new task knows when it entered its column ──

TEST_F(AuditTasksTest, ANewTaskIsStampedWithItsStatusChange) {
  QVariantMap d = app_->newTaskDraft(QStringLiteral("done"));
  d["title"] = QStringLiteral("already done");
  const QString id = d.value("id").toString();
  ASSERT_TRUE(app_->saveTask(d));
  EXPECT_TRUE(task(id).statusChangedAt.isValid());
}

// ── TASKS-28: a refused status keeps the editor's draft ──

TEST_F(AuditTasksTest, AReviewWithoutABranchRefusesTheWholeSave) {
  if(statusIdx(QStringLiteral("review")) < 0) {
    GTEST_SKIP() << "no review column in this seed";
  }
  QVariantMap s = app_->settingsMapForTest();
  QVariantMap tasks = s.value("tasks").toMap();
  tasks["requireBranchOnReview"] = true;
  s["tasks"] = tasks;
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(s)).toJson()));
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo"))});

  QVariantMap d = editDraft(QStringLiteral("A"));
  d["status"] = QStringLiteral("review");
  d["title"] = QStringLiteral("renamed");
  EXPECT_FALSE(app_->saveTask(d));
  EXPECT_EQ(task(QStringLiteral("A")).title, QStringLiteral("A")) << "nothing of a refused save is written";

  d["branch"] = QStringLiteral("feat/a");  // typed in the same save
  EXPECT_TRUE(app_->saveTask(d));
  EXPECT_EQ(task(QStringLiteral("A")).status, QStringLiteral("review"));
}

// ── TASKS-20: counters are about the live board ──

TEST_F(AuditTasksTest, ArchivedTasksAreNotCounted) {
  Task b1 = makeTask(QStringLiteral("B1"), QStringLiteral("blocked"));
  Task b2 = makeTask(QStringLiteral("B2"), QStringLiteral("blocked"));
  b2.archived = true;
  app_->tasks()->reset({b1, b2, makeTask(QStringLiteral("T1"), QStringLiteral("todo"))});
  const QVariantMap counts = app_->statusCounts();
  EXPECT_EQ(counts.value(QStringLiteral("blocked")).toInt(), 1);
  EXPECT_EQ(counts.value(QStringLiteral("_total")).toInt(), 2);
  // A column delete re-homes archived cards too, so that count includes them.
  EXPECT_EQ(app_->countByStatus(QStringLiteral("blocked")), 2);
}

TEST_F(AuditTasksTest, TheFilterBarCountsFollowTheFilters) {
  Task a = makeTask(QStringLiteral("A"), QStringLiteral("blocked"));
  a.priority = QStringLiteral("P0");
  Task b = makeTask(QStringLiteral("B"), QStringLiteral("prog"));
  Task c = makeTask(QStringLiteral("C"), QStringLiteral("blocked"));
  c.archived = true;
  app_->tasks()->reset({a, b, c});
  QVariantMap all = app_->filteredCounts(QString(), {}, false);
  EXPECT_EQ(all.value("total").toInt(), 2);
  EXPECT_EQ(all.value("blocked").toInt(), 1);
  EXPECT_EQ(app_->filteredCounts(QString(), {}, true).value("blocked").toInt(), 2);
  EXPECT_EQ(app_->filteredCounts(QString(), {QStringLiteral("P0")}, false).value("total").toInt(), 1);
  EXPECT_EQ(app_->filteredCounts(QStringLiteral("status:prog"), {}, false).value("active").toInt(), 1);
  EXPECT_EQ(app_->filteredCounts(QStringLiteral("status:prog"), {}, false).value("total").toInt(), 1);
}

TEST_F(AuditTasksTest, BoardCountsUseTheSameColumnStagesAsTheOpenFilter) {
  app_->addStatus(QStringLiteral("Shipped"), QStringLiteral("#123456"));
  app_->setStatusCategory(QStringLiteral("shipped"), QStringLiteral("done"));
  app_->setStatusCategory(QStringLiteral("todo"), QStringLiteral("blocked"));
  app_->setStatusCategory(QStringLiteral("done"), QStringLiteral("review"));
  Task archived = makeTask(QStringLiteral("D"), QStringLiteral("shipped"));
  archived.archived = true;
  app_->tasks()->reset({makeTask("A", "todo"), makeTask("B", "shipped"), makeTask("C", "done"), archived});
  const auto board = app_->filteredCounts({}, {}, false);
  const auto open = app_->filteredCounts(QStringLiteral("is:open"), {}, false);
  EXPECT_EQ(board.value("total").toInt(), 3);
  EXPECT_EQ(board.value("done").toInt(), 1);
  EXPECT_EQ(board.value("blocked").toInt(), 1);
  EXPECT_EQ(board.value("review").toInt(), 1);
  EXPECT_EQ(open.value("total").toInt(), 2);
  EXPECT_EQ(open.value("done").toInt(), 0);
}

// ── TASKS-32: priority and labels without the editor ──

TEST_F(AuditTasksTest, BulkPriorityAndLabelsAreOneUndoStepEach) {
  Task a = makeTask(QStringLiteral("A"), QStringLiteral("todo"));
  a.labels = {Label{QStringLiteral("infra"), QStringLiteral("#00ff00")}};
  app_->tasks()->reset({a, makeTask(QStringLiteral("B"), QStringLiteral("todo")), makeTask(QStringLiteral("C"), QStringLiteral("todo"))});
  app_->setSelectedTaskIds({QStringLiteral("A"), QStringLiteral("B")});

  app_->setSelectedTasksPriority(QStringLiteral("P0"));
  EXPECT_EQ(task(QStringLiteral("A")).priority, QStringLiteral("P0"));
  EXPECT_EQ(task(QStringLiteral("B")).priority, QStringLiteral("P0"));
  EXPECT_EQ(task(QStringLiteral("C")).priority, QStringLiteral("P2"));

  app_->setSelectedTasksLabel(QStringLiteral("#infra"), true);
  ASSERT_EQ(task(QStringLiteral("B")).labels.size(), 1);
  EXPECT_EQ(task(QStringLiteral("B")).labels.first().color, QStringLiteral("#00ff00")) << "the label keeps its colour";
  EXPECT_EQ(task(QStringLiteral("A")).labels.size(), 1) << "already labelled";

  app_->undo();
  EXPECT_TRUE(task(QStringLiteral("B")).labels.isEmpty());
  app_->undo();
  EXPECT_EQ(task(QStringLiteral("B")).priority, QStringLiteral("P2"));

  app_->setSelectedTasksLabel(QStringLiteral("infra"), false);
  EXPECT_TRUE(task(QStringLiteral("A")).labels.isEmpty());
}

TEST_F(AuditTasksTest, OneCardsPriorityFromItsMenu) {
  app_->tasks()->reset({makeTask(QStringLiteral("A"), QStringLiteral("todo"))});
  app_->setTaskPriority(QStringLiteral("A"), QStringLiteral("P1"));
  EXPECT_EQ(task(QStringLiteral("A")).priority, QStringLiteral("P1"));
  app_->setTaskPriority(QStringLiteral("A"), QStringLiteral("P7"));
  EXPECT_EQ(task(QStringLiteral("A")).priority, QStringLiteral("P1")) << "not a priority";
  app_->undo();
  EXPECT_EQ(task(QStringLiteral("A")).priority, QStringLiteral("P2"));
}

// ── TASKS-33: an id is a key ──

TEST_F(AuditTasksTest, AnIdWithASpaceOrSlashIsRefused) {
  for(const QString& bad : {QStringLiteral("FOO 1"), QStringLiteral("feat/1"), QStringLiteral("a\\b")}) {
    QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
    d["id"] = bad;
    d["title"] = QStringLiteral("x");
    EXPECT_FALSE(app_->saveTask(d)) << bad.toStdString();
    EXPECT_FALSE(has(bad));
  }
}

// ── TASKS-30: "this week" is the calendar week ──

TEST_F(AuditTasksTest, ThisWeekEndsOnSunday) {
  const QDate today = app_->today();
  const QDate sunday = today.addDays(7 - today.dayOfWeek());
  const QDate nextMonday = sunday.addDays(1);
  if(today.daysTo(sunday) >= 2) {
    EXPECT_EQ(app_->deadlineBucket(sunday), QStringLiteral("thisweek"));
  }
  if(today.daysTo(nextMonday) >= 2) {
    EXPECT_EQ(app_->deadlineBucket(nextMonday), QStringLiteral("nextweek")) << "next Monday is not this week";
  }
  EXPECT_EQ(app_->deadlineBucket(sunday.addDays(7)), QStringLiteral("nextweek"));
  EXPECT_EQ(app_->deadlineBucket(sunday.addDays(8)), QStringLiteral("later"));
}

// ── TASKS-2 (B tier): a template task marks its id used ──

TEST_F(AuditTasksTest, ATemplateTasksIdIsNeverHandedOutAgain) {
  app_->tasks()->reset({});
  QSignalSpy opened(app_.get(), &AppController::openTaskRequested);
  app_->createTaskFromTemplate(QStringLiteral("PR review"));
  ASSERT_EQ(opened.count(), 1);
  const QString templateId = opened.first().first().toString();
  ASSERT_TRUE(has(templateId));
  app_->deleteTask(templateId);
  ASSERT_FALSE(has(templateId));
  const QString next = app_->newTaskDraft(QStringLiteral("todo")).value("id").toString();
  EXPECT_NE(next, templateId) << "the deleted template task's id was proposed again";
}

// ── TASKS-13 (B tier): bulk actions reach only the cards the filters show ──

TEST_F(AuditTasksTest, ASelectedCardTheSearchHidesLeavesTheSelection) {
  Task a = makeTask(QStringLiteral("SEL-1"), QStringLiteral("todo"));
  a.title = QStringLiteral("qzsel keep alpha");
  Task b = makeTask(QStringLiteral("SEL-2"), QStringLiteral("todo"));
  b.title = QStringLiteral("qzsel keep beta");
  Task c = makeTask(QStringLiteral("SEL-3"), QStringLiteral("todo"));
  c.title = QStringLiteral("qzsel gamma");
  app_->tasks()->reset({a, b, c});
  app_->setSelectionFilter(QString(), {}, false);
  app_->setSelectedTaskIds({QStringLiteral("SEL-1"), QStringLiteral("SEL-2"), QStringLiteral("SEL-3")});
  ASSERT_EQ(app_->selectionCount(), 3);

  app_->setSelectionFilter(QStringLiteral("gamma"), {}, false);
  EXPECT_EQ(app_->selectedTaskIds(), QStringList{QStringLiteral("SEL-3")});
  app_->deleteSelectedTasks();
  EXPECT_TRUE(has(QStringLiteral("SEL-1")));
  EXPECT_TRUE(has(QStringLiteral("SEL-2")));
  EXPECT_FALSE(has(QStringLiteral("SEL-3")));
}

TEST_F(AuditTasksTest, ABulkActionDropsCardsTheFiltersHideSinceSelecting) {
  Task a = makeTask(QStringLiteral("SEL-1"), QStringLiteral("todo"));
  a.priority = QStringLiteral("P0");
  Task b = makeTask(QStringLiteral("SEL-2"), QStringLiteral("todo"));
  b.priority = QStringLiteral("P0");
  app_->tasks()->reset({a, b});
  app_->setSelectionFilter(QString(), {QStringLiteral("P0")}, false);
  app_->setSelectedTaskIds({QStringLiteral("SEL-1"), QStringLiteral("SEL-2")});
  // SEL-2 leaves the P0 chip's view by an edit, not a filter change.
  QVariantMap d = editDraft(QStringLiteral("SEL-2"));
  d["priority"] = QStringLiteral("P3");
  ASSERT_TRUE(app_->saveTask(d));
  app_->setSelectedTasksArchived(true);
  EXPECT_TRUE(task(QStringLiteral("SEL-1")).archived);
  EXPECT_FALSE(task(QStringLiteral("SEL-2")).archived) << "a card no longer on screen was archived";
}

TEST_F(AuditTasksTest, TheArchiveViewKeepsArchivedCardsSelected) {
  Task a = makeTask(QStringLiteral("SEL-1"), QStringLiteral("todo"));
  a.archived = true;
  app_->tasks()->reset({a});
  app_->setSelectionFilter(QString(), {}, /*showArchived=*/true);
  app_->setSelectedTaskIds({QStringLiteral("SEL-1")});
  app_->setSelectedTasksArchived(false);
  EXPECT_FALSE(task(QStringLiteral("SEL-1")).archived);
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
