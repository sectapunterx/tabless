// Drag-to-reschedule (APP-249): AppController::rescheduleTask, clearTaskDate
// and resizeTaskBlock — what a drop or a move key in Week, Month and Timeline
// writes. One field, local only, one undo step with an undo toast, and the
// focus block a schedule came from moves with it. No clock is read: every
// date here is fixed.

#include "AppController.h"
#include "Models.h"

#include "local/Effective.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

#include <algorithm>

namespace {

const QDate kDay(2031, 3, 12);  // a Wednesday

Task makeTask(const QString& id) {
  Task t;
  t.id = id;
  t.title = id + QStringLiteral(" title");
  t.priority = QStringLiteral("P2");
  t.status = QStringLiteral("todo");
  return t;
}

}  // namespace

class RescheduleTest : public ::testing::Test {
 protected:
  void SetUp() override {
    app_ = std::make_unique<AppController>();
    app_->tasks()->reset({});
    app_->events()->reset({});
    app_->clearPendingUndo();
  }

  void TearDown() override {
    app_.reset();
  }

  Task task(const QString& id) const {
    const int row = app_->tasks()->indexOfId(id);
    return row >= 0 ? app_->tasks()->items().at(row) : Task{};
  }

  std::unique_ptr<AppController> app_;
};

TEST_F(RescheduleTest, SchedulesADateOnly) {
  app_->tasks()->reset({makeTask(QStringLiteral("A-1"))});
  ASSERT_TRUE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("scheduled"), QDateTime(kDay, QTime(0, 0)), false));
  const Task t = task(QStringLiteral("A-1"));
  EXPECT_EQ(t.scheduledAt, QDateTime(kDay, QTime(0, 0)));
  EXPECT_FALSE(t.scheduledHasTime);
  EXPECT_FALSE(t.dueAt.isValid()) << "the deadline is a different field";
}

TEST_F(RescheduleTest, KeepsTheClockWhenTimedAndDropsSeconds) {
  app_->tasks()->reset({makeTask(QStringLiteral("A-1"))});
  ASSERT_TRUE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("scheduled"), QDateTime(kDay, QTime(14, 30, 42)), true));
  const Task t = task(QStringLiteral("A-1"));
  EXPECT_EQ(t.scheduledAt, QDateTime(kDay, QTime(14, 30)));
  EXPECT_TRUE(t.scheduledHasTime);
}

TEST_F(RescheduleTest, MovesTheDeadlineOnlyWhenAskedFor) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.scheduledAt = QDateTime(kDay, QTime(9, 0));
  a.scheduledHasTime = true;
  app_->tasks()->reset({a});
  ASSERT_TRUE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("due"), QDateTime(kDay.addDays(2), QTime(0, 0)), false));
  const Task t = task(QStringLiteral("A-1"));
  EXPECT_EQ(t.dueAt.date(), kDay.addDays(2));
  EXPECT_FALSE(t.dueHasTime);
  EXPECT_EQ(t.scheduledAt, QDateTime(kDay, QTime(9, 0))) << "the schedule is left alone";
}

TEST_F(RescheduleTest, ClearsAField) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.dueAt = QDateTime(kDay, QTime(17, 0));
  a.dueHasTime = true;
  app_->tasks()->reset({a});
  ASSERT_TRUE(app_->clearTaskDate(QStringLiteral("A-1"), QStringLiteral("due")));
  const Task t = task(QStringLiteral("A-1"));
  EXPECT_FALSE(t.dueAt.isValid());
  EXPECT_FALSE(t.dueHasTime);
}

TEST_F(RescheduleTest, RefusesAnUnknownFieldOrTaskAndNoOps) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.scheduledAt = QDateTime(kDay, QTime(0, 0));
  app_->tasks()->reset({a});
  const int depth = app_->undoDepth();
  EXPECT_FALSE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("deadline"), QDateTime(kDay, QTime(0, 0)), false));
  EXPECT_FALSE(app_->rescheduleTask(QStringLiteral("NOPE"), QStringLiteral("scheduled"), QDateTime(kDay, QTime(0, 0)), false));
  EXPECT_FALSE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("scheduled"), QDateTime(kDay, QTime(0, 0)), false))
      << "the same date is not a change";
  EXPECT_EQ(app_->undoDepth(), depth) << "nothing recorded for nothing done";
}

TEST_F(RescheduleTest, IsOneUndoStepWithAnUndoToast) {
  app_->tasks()->reset({makeTask(QStringLiteral("A-1"))});
  QSignalSpy toasts(app_.get(), &AppController::undoableToast);
  const int depth = app_->undoDepth();
  ASSERT_TRUE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("scheduled"), QDateTime(kDay, QTime(10, 0)), true));
  EXPECT_EQ(app_->undoDepth(), depth + 1);
  ASSERT_EQ(toasts.count(), 1);
  EXPECT_TRUE(toasts.at(0).at(0).toString().contains(QStringLiteral("A-1")));

  // The toast's own action takes it back.
  ASSERT_TRUE(app_->undoEntry(app_->undoSerialForToast()));
  EXPECT_FALSE(task(QStringLiteral("A-1")).scheduledAt.isValid());
}

TEST_F(RescheduleTest, ATrackerDeadlineIsChangedLocallyAndSaysSo) {
  Task a = makeTask(QStringLiteral("GH-7"));
  a.externalProvider = QStringLiteral("github");
  a.externalId = QStringLiteral("7");
  a.dueAt = QDateTime(kDay, QTime(0, 0));
  a.externalMeta.dueAt = a.dueAt;
  app_->tasks()->reset({a});
  QSignalSpy toasts(app_.get(), &AppController::undoableToast);
  ASSERT_TRUE(app_->rescheduleTask(QStringLiteral("GH-7"), QStringLiteral("due"), QDateTime(kDay.addDays(7), QTime(0, 0)), false));
  const Task t = task(QStringLiteral("GH-7"));
  // A tracker card's date is mine now (APP-238): it sits in the local layer,
  // and the tracker's own field keeps what the tracker sent.
  EXPECT_EQ(heap::local::effectiveDueAt(t).date(), kDay.addDays(7));
  EXPECT_EQ(t.local.myDueAt.date(), kDay.addDays(7));
  EXPECT_EQ(t.dueAt, QDateTime(kDay, QTime(0, 0)));
  EXPECT_EQ(t.externalMeta.dueAt, QDateTime(kDay, QTime(0, 0))) << "what the tracker last sent is kept";
  ASSERT_EQ(toasts.count(), 1);
  EXPECT_NE(toasts.at(0).at(0).toString(), QString()) << "the toast names the change";
  EXPECT_TRUE(toasts.at(0).at(0).toString().contains(QStringLiteral(" · "))) << "and says it stays local";
}

TEST_F(RescheduleTest, TheFocusBlockTheScheduleCameFromMovesWithIt) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.scheduledAt = QDateTime(kDay, QTime(10, 0));
  a.scheduledHasTime = true;
  CalEvent block;
  block.id = QStringLiteral("ev-1");
  block.profileId = app_->activeProfileId();
  block.type = QStringLiteral("focus");
  block.taskId = QStringLiteral("A-1");
  block.date = kDay;
  block.start = 10.0;
  block.end = 11.5;
  CalEvent other = block;  // another block of the same task, at another time
  other.id = QStringLiteral("ev-2");
  other.start = 15.0;
  other.end = 16.0;
  CalEvent shared = block;
  shared.id = QStringLiteral("ev-global");
  shared.profileId.clear();
  CalEvent invited = block;
  invited.id = QStringLiteral("ev-invited");
  invited.response = QStringLiteral("accepted");
  app_->tasks()->reset({a});
  app_->events()->reset({block, other, shared, invited});

  ASSERT_TRUE(app_->rescheduleTask(QStringLiteral("A-1"), QStringLiteral("scheduled"), QDateTime(kDay.addDays(1), QTime(13, 0)), true));
  const CalEvent moved = app_->events()->items().at(app_->events()->indexOfId(QStringLiteral("ev-1")));
  EXPECT_EQ(moved.date, kDay.addDays(1));
  EXPECT_DOUBLE_EQ(moved.start, 13.0);
  EXPECT_DOUBLE_EQ(moved.end, 14.5) << "the block keeps its length";
  const CalEvent kept = app_->events()->items().at(app_->events()->indexOfId(QStringLiteral("ev-2")));
  EXPECT_EQ(kept.date, kDay);
  EXPECT_DOUBLE_EQ(kept.start, 15.0);
  for(const auto& protectedId : {shared.id, invited.id}) {
    const auto& fixed = app_->events()->items().at(app_->events()->indexOfId(protectedId));
    EXPECT_EQ(fixed.date, kDay);
    EXPECT_DOUBLE_EQ(fixed.start, 10.0);
  }

  // One step: the undo puts the block back too.
  app_->undo();
  const CalEvent back = app_->events()->items().at(app_->events()->indexOfId(QStringLiteral("ev-1")));
  EXPECT_EQ(back.date, kDay);
  EXPECT_DOUBLE_EQ(back.start, 10.0);
  EXPECT_EQ(task(QStringLiteral("A-1")).scheduledAt, QDateTime(kDay, QTime(10, 0)));
}

TEST_F(RescheduleTest, ClearingATimeReleasesTheMovedReservationButNotManuallyLinkedEventsAndUndoesBoth) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.estimateMinutes = 60;
  app_->tasks()->reset({a});
  app_->scheduleTask(a.id, 10.0, kDay);
  ASSERT_EQ(app_->events()->rowCount(), 1);
  const QString booked = app_->events()->items().first().id;
  ASSERT_TRUE(app_->resizeTaskBlock(a.id, kDay, 11.0, 12.5));
  auto linked = app_->events()->items().first();
  linked.id = QStringLiteral("linked");
  linked.extra = {};
  app_->events()->upsert(linked);

  ASSERT_TRUE(app_->clearTaskDate(a.id, QStringLiteral("scheduled")));
  EXPECT_LT(app_->events()->indexOfId(booked), 0);
  EXPECT_GE(app_->events()->indexOfId(linked.id), 0);
  EXPECT_FALSE(task(a.id).scheduledAt.isValid());
  EXPECT_EQ(task(a.id).scheduledMinutes, 0);
  EXPECT_EQ(task(a.id).estimateMinutes, 60);
  app_->undo();
  EXPECT_EQ(task(a.id).scheduledAt, QDateTime(kDay, QTime(11, 0)));
  EXPECT_EQ(task(a.id).scheduledMinutes, 90);
  ASSERT_GE(app_->events()->indexOfId(booked), 0);
  EXPECT_DOUBLE_EQ(app_->events()->items().at(app_->events()->indexOfId(booked)).end, 12.5);

  ASSERT_TRUE(app_->rescheduleTask(a.id, QStringLiteral("scheduled"), QDateTime(kDay.addDays(1), QTime(0, 0)), false));
  EXPECT_LT(app_->events()->indexOfId(booked), 0);
  EXPECT_GE(app_->events()->indexOfId(linked.id), 0);
  EXPECT_FALSE(task(a.id).scheduledHasTime);
  EXPECT_EQ(task(a.id).scheduledAt.date(), kDay.addDays(1));
}

TEST_F(RescheduleTest, TaskEditorKeepsABookingThroughRenameButNeverRewritesAnAmbiguousOrSubscribedLink) {
  const Task a = makeTask(QStringLiteral("PROJ-9"));
  const auto home = app_->activeProfileId();
  const auto other = app_->createProfile(QStringLiteral("Calendar collision"));
  ASSERT_FALSE(other.isEmpty());
  app_->setActiveProfileId(other);
  app_->tasks()->reset({a});
  app_->setActiveProfileId(home);
  app_->tasks()->reset({a});
  app_->events()->reset({});
  app_->scheduleTask(a.id, 10.0, kDay);
  ASSERT_EQ(app_->events()->rowCount(), 1);
  const auto reserved = app_->events()->items().first();
  auto linked = reserved;
  linked.id = QStringLiteral("ambiguous");
  linked.extra = {};
  linked.profileId.clear();
  app_->events()->upsert(linked);
  linked.profileId = other;
  linked.id = QStringLiteral("elsewhere");
  app_->events()->upsert(linked);
  linked.profileId = home;
  linked.id = QStringLiteral("sub:office:1");
  app_->events()->upsert(linked);

  auto draft = app_->taskById(a.id);
  draft["_originalId"] = a.id;
  const auto renamed = QStringLiteral("PROJ-99");
  draft["id"] = renamed;
  draft["scheduledAt"] = QDateTime(kDay, QTime(13, 30));
  ASSERT_TRUE(app_->saveTask(draft));
  ASSERT_EQ(app_->events()->rowCount(), 4);
  for(const auto& e : app_->events()->items()) {
    EXPECT_EQ(e.taskId, e.id == reserved.id ? renamed : a.id);
    EXPECT_DOUBLE_EQ(e.start, e.id == reserved.id ? 13.5 : 10.0);
  }
  ASSERT_TRUE(app_->clearTaskDate(renamed, QStringLiteral("scheduled")));
  EXPECT_LT(app_->events()->indexOfId(reserved.id), 0);
  EXPECT_EQ(app_->events()->rowCount(), 3);
}

TEST_F(RescheduleTest, ResizingABlockKeepsTheEstimateAndChangesOnlyTheReservation) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.scheduledAt = QDateTime(kDay, QTime(10, 0));
  a.scheduledHasTime = true;
  a.estimateMinutes = 60;
  app_->tasks()->reset({a});
  ASSERT_TRUE(app_->resizeTaskBlock(QStringLiteral("A-1"), kDay, 9.5, 11.0));
  Task t = task(QStringLiteral("A-1"));
  EXPECT_EQ(t.scheduledAt, QDateTime(kDay, QTime(9, 30)));
  EXPECT_TRUE(t.scheduledHasTime);
  EXPECT_EQ(t.estimateMinutes, 60);
  EXPECT_EQ(t.scheduledMinutes, 90);
  EXPECT_EQ(app_->taskBlockMinutes(a.id), 90);

  app_->undo();
  t = task(QStringLiteral("A-1"));
  EXPECT_EQ(t.scheduledAt, QDateTime(kDay, QTime(10, 0)));
  EXPECT_EQ(t.estimateMinutes, 60);
  EXPECT_EQ(t.scheduledMinutes, 0);
  EXPECT_EQ(app_->taskBlockMinutes(a.id), 60);
}

TEST_F(RescheduleTest, ResizingALinkedSlotKeepsOtherProfilesAndFacts) {
  Task a = makeTask(QStringLiteral("A-1"));
  a.scheduledAt = QDateTime(kDay, QTime(10, 0));
  a.scheduledHasTime = true;
  a.trackedSeconds = 600;
  CalEvent block;
  block.id = QStringLiteral("own");
  block.profileId = app_->activeProfileId();
  block.type = QStringLiteral("focus");
  block.taskId = a.id;
  block.date = kDay;
  block.start = 10.0;
  block.end = 10.5;
  CalEvent foreign = block;
  foreign.id = QStringLiteral("other");
  foreign.profileId = QStringLiteral("another");
  app_->tasks()->reset({a});
  app_->events()->reset({block, foreign});
  ASSERT_TRUE(app_->resizeTaskBlock(a.id, kDay, 10.0, 11.25));
  EXPECT_DOUBLE_EQ(app_->events()->items().at(0).end, 11.25);
  EXPECT_DOUBLE_EQ(app_->events()->items().at(1).end, 10.5);
  EXPECT_EQ(task(a.id).estimateMinutes, 0);
  EXPECT_EQ(task(a.id).trackedSeconds, 600);
  EXPECT_EQ(app_->taskBlockMinutes(a.id), 75);
  app_->undo();
  EXPECT_DOUBLE_EQ(app_->events()->items().at(0).end, 10.5);
  EXPECT_EQ(task(a.id).scheduledMinutes, 0);
}

TEST_F(RescheduleTest, SuggestWorkThatFitsAndCanStartBeforeWaitingHighPriorityWork) {
  auto urgent = makeTask("LOCAL-1");
  urgent.priority = "P0";
  urgent.estimateMinutes = 15;
  auto free = makeTask("LOCAL-2");
  free.estimateMinutes = 20;
  auto needed = makeTask("LOCAL-3");
  needed.estimateMinutes = 75;
  needed.trackedSeconds = 50 * 60;
  auto longTask = makeTask("LOCAL-4");
  longTask.priority = "P0";
  longTask.estimateMinutes = 45;
  auto unknown = makeTask("LOCAL-5");
  app_->tasks()->reset({urgent, free, needed, longTask, unknown});
  const auto choices = [&]() {
    return app_->todaySlotChoices(kDay, 10, 10.5, false).value("rows").toList();
  };
  const auto original = choices();
  ASSERT_EQ(original.size(), 5);
  EXPECT_EQ(original.first().toMap().value("id").toString(), urgent.id);
  ASSERT_TRUE(app_->addBlockLink(needed.id, urgent.id, true));
  EXPECT_FALSE(app_->placeIntoTodaySlot(original.first().toMap())) << "a stale recommendation needs a fresh choice";
  const auto rows = choices();
  ASSERT_EQ(rows.size(), 5);
  const auto offer = rows.first().toMap();
  EXPECT_EQ(offer.value("id").toString(), needed.id);
  EXPECT_EQ(offer.value("releases").toInt(), 1);
  EXPECT_EQ(offer.value("minutes").toInt(), 25);
  EXPECT_EQ(rows[1].toMap().value("id").toString(), free.id);
  EXPECT_EQ(rows[2].toMap().value("id").toString(), longTask.id);
  EXPECT_EQ(rows[3].toMap().value("id").toString(), unknown.id);
  const auto waiting = rows.last().toMap();
  EXPECT_EQ(waiting.value("firstBlocker").toString(), needed.id);
  EXPECT_EQ(waiting.value("id").toString(), urgent.id);
  EXPECT_TRUE(waiting.value("waiting").toBool());
  ASSERT_TRUE(app_->placeIntoTodaySlot(waiting)) << "the user may explicitly reserve later time for a blocked task";
  app_->undo();
  ASSERT_TRUE(app_->placeIntoTodaySlot(offer));
  EXPECT_EQ(task(needed.id).estimateMinutes, 75);
  EXPECT_EQ(task(needed.id).scheduledMinutes, 25);
}

TEST_F(RescheduleTest, PreviewAndSavedSequenceAgreeWithoutChangingEstimatesOrDoubleSubtractingTrackerTime) {
  auto local = makeTask("A-1");
  local.estimateMinutes = 60;
  local.trackedSeconds = 40 * 60;
  auto remote = makeTask("B-1");
  remote.externalProvider = "jira";
  remote.externalId = "ABC-12";
  remote.externalUrl = "https://jira.example/browse/ABC-12";
  remote.externalMeta.details["estimate"] = QJsonObject{{"remaining", 15 * 60}};
  remote.trackedSeconds = 45 * 60;
  auto fixed = makeTask("C-1");
  fixed.estimateMinutes = 110;
  fixed.trackedSeconds = 30 * 60;
  fixed.scheduledMinutes = 35;
  fixed.scheduledAt = QDateTime(kDay.addDays(1), QTime(13, 30));
  fixed.scheduledHasTime = true;
  app_->tasks()->reset({local, remote, fixed});
  const QStringList ids{local.id, remote.id, fixed.id};
  const auto preview = app_->taskScheduleSequence(ids);
  ASSERT_EQ(preview.size(), 3);
  EXPECT_EQ(preview.at(0).toMap().value("minutes").toInt(), 20);
  EXPECT_EQ(preview.at(1).toMap().value("minutes").toInt(), 15);
  EXPECT_EQ(preview.at(2).toMap().value("minutes").toInt(), 35);
  const QDateTime start(kDay, QTime(11, 0));
  ASSERT_TRUE(app_->rescheduleTasks(ids, "scheduled", start, true, false));
  EXPECT_EQ(app_->taskBlockMinutes(local.id), 20);
  EXPECT_EQ(task(local.id).estimateMinutes, 60);
  EXPECT_EQ(task(remote.id).scheduledAt, start.addSecs(20LL * 60));
  EXPECT_EQ(task(fixed.id).scheduledAt, start.addSecs(35LL * 60));
  EXPECT_EQ(app_->taskBlockMinutes(fixed.id), 35);
  app_->undo();
  EXPECT_FALSE(task(local.id).scheduledAt.isValid());
  EXPECT_FALSE(task(remote.id).scheduledAt.isValid());
  EXPECT_EQ(task(fixed.id).scheduledAt, fixed.scheduledAt);
}

TEST_F(RescheduleTest, TodayCanFindAndPlaceATaskOutsideTheFirstPage) {
  QVector<Task> all;
  for(int n = 1; n <= 130; ++n) {
    all.append(makeTask(QStringLiteral("PG-%1").arg(n)));
  }
  app_->tasks()->reset(all);
  const auto page = app_->todaySlotChoices(kDay, 10, 10.5, false);
  const auto rows = page.value("rows").toList();
  ASSERT_EQ(rows.size(), 50);
  EXPECT_TRUE(page.value("more").toBool());
  EXPECT_EQ(page.value("total").toInt(), 130);
  const auto expanded = app_->todaySlotChoices(kDay, 10, 10.5, false, 130);
  EXPECT_FALSE(expanded.value("more").toBool());
  EXPECT_EQ(expanded.value("rows").toList().mid(0, rows.size()), rows);
  for(qsizetype i = 0; i < rows.size(); ++i) {
    EXPECT_EQ(rows.at(i).toMap().value("id").toString(), all.at(i).id);
  }
  const auto found = app_->todaySlotChoices(kDay, 10, 10.5, false, 50, "pg-128").value("rows").toList();
  ASSERT_EQ(found.size(), 1);
  ASSERT_TRUE(app_->placeIntoTodaySlot(found.constFirst().toMap()));
  EXPECT_EQ(task("PG-128").scheduledAt, QDateTime(kDay, QTime(10, 0)));
}

TEST_F(RescheduleTest, TodaySlotSearchRespectsOtherProfilesReservationsEvenForMatchingIds) {
  const auto owner = app_->activeProfileId();
  auto booked = makeTask("SAME-1");
  booked.scheduledAt = QDateTime(kDay, QTime(10, 15));
  booked.scheduledHasTime = true;
  booked.estimateMinutes = 90;
  booked.scheduledMinutes = 45;
  app_->tasks()->reset({booked});
  ASSERT_FALSE(app_->createProfile(QStringLiteral("Slot search")).isEmpty());
  app_->tasks()->reset({makeTask(booked.id)});
  const auto offers = [&](double hour, bool all) {
    return app_->todaySlotChoices(kDay, hour, hour + 0.5, all).value("rows").toList();
  };
  EXPECT_EQ(offers(10, false).size(), 1);
  EXPECT_TRUE(offers(10, true).isEmpty());
  EXPECT_EQ(offers(11, true).size(), 1);
  const auto blocks = app_->todayData(kDay, true).value("blocks").toList();
  ASSERT_EQ(blocks.size(), 1);
  const auto reservation = blocks.constFirst().toMap();
  EXPECT_EQ(reservation.value("profileId").toString(), owner);
  EXPECT_DOUBLE_EQ(reservation.value("start").toDouble(), 10.25);
  EXPECT_DOUBLE_EQ(reservation.value("end").toDouble(), 11);
  EXPECT_EQ(reservation.value("title").toString(), booked.title);
  app_->setActiveProfileId(owner);
}

TEST_F(RescheduleTest, TodayOffersAnExplicitPartialBlockAndRechecksTheSlotAndProfile) {
  auto taskA = makeTask("A-1");
  taskA.estimateMinutes = 90;
  taskA.dueAt = QDateTime(kDay, QTime(13, 0));
  auto scheduled = makeTask("A-2");
  scheduled.scheduledAt = QDateTime(kDay.addDays(1), QTime(11, 0));
  scheduled.scheduledHasTime = true;
  app_->tasks()->reset({taskA, scheduled});
  const auto choices = app_->todaySlotChoices(kDay, 10.0, 10.5, false).value("rows").toList();
  ASSERT_EQ(choices.size(), 1);
  auto choice = choices.first().toMap();
  EXPECT_EQ(choice.value("minutes").toInt(), 30);
  EXPECT_EQ(choice.value("total").toInt(), 90);
  auto wrong = choice;
  wrong["profile"] = "elsewhere";
  EXPECT_FALSE(app_->placeIntoTodaySlot(wrong));
  CalEvent incoming;
  incoming.id = "new";
  incoming.date = kDay.addDays(-7);
  incoming.rrule = "FREQ=WEEKLY";
  incoming.start = 10.25;
  incoming.end = 11;
  app_->events()->reset({incoming});
  EXPECT_FALSE(app_->placeIntoTodaySlot(choice));
  EXPECT_FALSE(task(taskA.id).scheduledAt.isValid());
  app_->events()->reset({});
  ASSERT_TRUE(app_->placeIntoTodaySlot(choice));
  EXPECT_FALSE(app_->placeIntoTodaySlot(choice));
  EXPECT_EQ(task(taskA.id).scheduledAt, QDateTime(kDay, QTime(10, 0)));
  EXPECT_EQ(task(taskA.id).scheduledMinutes, 30);
  EXPECT_EQ(task(taskA.id).estimateMinutes, 90);
  EXPECT_EQ(task(taskA.id).dueAt, taskA.dueAt);
  EXPECT_EQ(task(scheduled.id).scheduledAt, scheduled.scheduledAt);
  app_->undo();
  EXPECT_FALSE(task(taskA.id).scheduledAt.isValid());
  EXPECT_EQ(task(taskA.id).scheduledMinutes, 0);
}

TEST_F(RescheduleTest, DeepWorkUsesExpandedMeetingsAndKeepsIndependentReservations) {
  CalEvent weekly;
  weekly.id = QStringLiteral("weekly");
  weekly.date = kDay.addDays(-7);
  weekly.rrule = QStringLiteral("FREQ=WEEKLY");
  weekly.start = 10;
  weekly.end = 11;
  app_->events()->reset({weekly});
  const auto proposals = app_->deepWorkSummary(kDay).value("slots").toList();
  bool capped = false;
  for(const QVariant& value : proposals) {
    const auto slot = value.toMap();
    const double from = slot.value("start").toDouble();
    const double end = slot.value("end").toDouble();
    EXPECT_DOUBLE_EQ(slot.value("reserveEnd").toDouble(), std::min(end, from + 2.0));
    capped |= end - from > 2.0;
  }
  EXPECT_TRUE(capped);
  EXPECT_FALSE(app_->protectFocusBlock(kDay, 9.0, 11.0));
  EXPECT_TRUE(app_->protectFocusBlock(kDay, 11.0, 13.0));
  EXPECT_FALSE(app_->protectFocusBlock(kDay, 11.0, 13.0));
  EXPECT_TRUE(app_->protectFocusBlock(kDay.addDays(1), 15.0, 17.0));
  ASSERT_EQ(app_->events()->rowCount(), 3);
  const auto events = app_->events()->items();
  EXPECT_FALSE(events[1].id.isEmpty());
  EXPECT_NE(events[1].id, events[2].id);
  EXPECT_EQ(events[1].profileId, app_->activeProfileId());
  EXPECT_EQ(events[2].profileId, app_->activeProfileId());
  app_->undo();
  ASSERT_EQ(app_->events()->rowCount(), 2);
  EXPECT_EQ(app_->events()->items()[1].id, events[1].id);
}

TEST_F(RescheduleTest, DroppingOnTheGridIsUndoableFromItsToast) {
  app_->tasks()->reset({makeTask(QStringLiteral("A-1"))});
  QSignalSpy toasts(app_.get(), &AppController::undoableToast);
  app_->scheduleTask(QStringLiteral("A-1"), 14.0, kDay);
  ASSERT_EQ(toasts.count(), 1) << "a drop on the hour grid gets an undo toast like every other drop";
  ASSERT_TRUE(app_->undoEntry(app_->undoSerialForToast()));
  EXPECT_FALSE(task(QStringLiteral("A-1")).scheduledAt.isValid());
  EXPECT_EQ(app_->events()->rowCount(), 0);
}

TEST_F(RescheduleTest, TheMoveKeysAreInTheCatalog) {
  QStringList ids;
  for(const QVariant& v : app_->shortcuts()) {
    ids << v.toMap().value("id").toString();
  }
  for(const char* id :
      {"cal.taskEarlier", "cal.taskLater", "cal.taskEarlierWeek", "cal.taskLaterWeek", "cal.taskTimeEarlier", "cal.taskTimeLater"}) {
    EXPECT_TRUE(ids.contains(QString::fromLatin1(id))) << id;
  }
  EXPECT_EQ(app_->shortcutFor(QStringLiteral("cal.taskLater")), QStringLiteral("Ctrl+Right"));
  EXPECT_EQ(app_->shortcutFor(QStringLiteral("cal.taskLaterWeek")), QStringLiteral("Ctrl+Shift+Right"));
}

// ─── headless boot ────────────────────────────────────────────────────

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  QApplication qapp(argc, argv);

  const QString appData = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
  if(!appData.isEmpty()) {
    QFile::remove(appData + QStringLiteral("/state.json"));
    QDir(appData + QStringLiteral("/backups")).removeRecursively();
  }

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
