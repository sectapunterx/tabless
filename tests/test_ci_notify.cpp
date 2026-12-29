// When CI of my merge request is news (dogfood 2026-10-20, item 1): the pure
// rule, with `now` as an argument, and the batch it makes notifications of.

#include "integrations/CiNotify.h"
#include "notify/ActionInbox.h"

#include <QTemporaryDir>

#include <gtest/gtest.h>

using heap::ci::News;
using heap::ci::Observation;
using heap::ci::Seen;

namespace {

const QDateTime kNow(QDate(2026, 10, 20), QTime(14, 0));

Observation seen(const QString& state, const QString& run = QStringLiteral("abc"), const QDateTime& finished = {}) {
  Observation o;
  o.key = heap::ci::keyOf(QStringLiteral("https://g/acme/app/-/merge_requests/17"));
  o.run = run;
  o.state = state;
  o.finishedAt = finished;
  o.title = QStringLiteral("!17 cache the build");
  o.taskId = QStringLiteral("MR17");
  return o;
}

std::optional<Seen> was(const QString& state, const QString& run = QStringLiteral("abc")) {
  return Seen{run, state, kNow.addSecs(-600)};
}

}  // namespace

TEST(ActionInbox, ALocalDecisionSurvivesRestartButCannotAffectAnotherReasonOrRevision) {
  using heap::notify::ActionInbox;
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto path = tmp.filePath(QStringLiteral("inbox.json"));
  QJsonObject item{{QStringLiteral("profile"), QStringLiteral("work")},
                   {QStringLiteral("provider"), QStringLiteral("gitlab")},
                   {QStringLiteral("scope"), QStringLiteral("project")},
                   {QStringLiteral("subject"), QStringLiteral("https://g/acme/app/-/merge_requests/17")},
                   {QStringLiteral("kind"), QStringLiteral("thread")},
                   {QStringLiteral("thread"), QStringLiteral("one")},
                   {QStringLiteral("revision"), QStringLiteral("first")}};
  const auto id = ActionInbox::keyFor(item);
  for(const char* field : {"profile", "provider", "scope", "subject", "kind", "thread"}) {
    auto other = item;
    other.insert(QLatin1String(field), QStringLiteral("different"));
    EXPECT_NE(id, ActionInbox::keyFor(other));
  }
  ActionInbox inbox;
  ASSERT_TRUE(inbox.observe(item, kNow));
  EXPECT_FALSE(inbox.confirmRemoteRead(id, QStringLiteral("old"), QStringLiteral("before")));
  EXPECT_TRUE(inbox.confirmRemoteRead(id, QStringLiteral("first"), QStringLiteral("first-version")));
  EXPECT_FALSE(inbox.rows().value(id).value(QStringLiteral("read")).toBool()) << "the server mark and local mark are independent";
  EXPECT_FALSE(inbox.observe(item, kNow.addSecs(10)));
  ASSERT_TRUE(inbox.act(id, QStringLiteral("first"), QStringLiteral("hour"), kNow));
  ASSERT_TRUE(inbox.save(path));
  ActionInbox restored;
  ASSERT_TRUE(restored.load(path));
  EXPECT_FALSE(restored.observe(item, kNow.addSecs(20)));
  EXPECT_EQ(restored.rows().value(id).value(QStringLiteral("remoteRead")).toString(), QStringLiteral("first-version"));
  EXPECT_TRUE(ActionInbox::deferred(restored.rows().value(id), kNow.addSecs(3599)));
  EXPECT_FALSE(ActionInbox::deferred(restored.rows().value(id), kNow.addSecs(3600)));
  ASSERT_TRUE(restored.act(id, QStringLiteral("first"), QStringLiteral("done"), kNow));
  EXPECT_TRUE(ActionInbox::closed(restored.rows().value(id)));
  item.insert(QStringLiteral("revision"), QStringLiteral("second"));
  ASSERT_TRUE(restored.observe(item, kNow.addSecs(60)));
  EXPECT_FALSE(restored.rows().value(id).contains(QStringLiteral("remoteRead")));
  EXPECT_FALSE(restored.act(id, QStringLiteral("first"), QStringLiteral("read"), kNow));
  EXPECT_FALSE(ActionInbox::closed(restored.rows().value(id)));
  EXPECT_FALSE(restored.rows().value(id).value(QStringLiteral("read")).toBool());
  EXPECT_TRUE(restored.settle(id));
  EXPECT_FALSE(restored.settle(id));
  QFile file(path);
  ASSERT_TRUE(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
  file.write("{broken");
  file.close();
  EXPECT_FALSE(restored.load(path));
  EXPECT_TRUE(ActionInbox::closed(restored.rows().value(id)));
}

TEST(ActionInbox, AJobIdArrivingAfterGitDoesNotWakeTheSameFailure) {
  using heap::notify::ActionInbox;
  ActionInbox inbox;
  QJsonObject item{{"profile", "work"},
                   {"provider", "gitlab"},
                   {"scope", "project"},
                   {"subject", "https://g/a/b/-/merge_requests/9"},
                   {"kind", "ci"},
                   {"head", "abc"},
                   {"state", "failed"},
                   {"revision", "abc//failed"}};
  const auto id = ActionInbox::keyFor(item);
  ASSERT_TRUE(inbox.observe(item, kNow));
  ASSERT_TRUE(inbox.act(id, "abc//failed", "hour", kNow));
  item.insert("attempt", "12/1");
  item.insert("revision", "abc/12/1/failed");
  ASSERT_TRUE(inbox.observe(item, kNow.addSecs(1)));
  EXPECT_TRUE(ActionInbox::deferred(inbox.rows().value(id), kNow.addSecs(10)));
  item.insert("attempt", "12/2");
  item.insert("revision", "abc/12/2/failed");
  ASSERT_TRUE(inbox.observe(item, kNow.addSecs(2)));
  EXPECT_FALSE(ActionInbox::deferred(inbox.rows().value(id), kNow.addSecs(10)));
}

TEST(CiNotify, BothSourcesSpeakOneLanguage) {
  EXPECT_EQ(heap::ci::normalState(QStringLiteral("failing")), QStringLiteral("failed"));
  EXPECT_EQ(heap::ci::normalState(QStringLiteral("passing")), QStringLiteral("success"));
  EXPECT_EQ(heap::ci::normalState(QStringLiteral("pending")), QStringLiteral("running"));
  EXPECT_EQ(heap::ci::normalState(QStringLiteral("skipped")), QString());
  EXPECT_EQ(heap::ci::keyOf(QStringLiteral("https://G/acme/app/-/merge_requests/17/")),
            heap::ci::keyOf(QStringLiteral("https://g/acme/app/-/merge_requests/17")));
}

TEST(CiNotify, ARunThatFinishesIsNews) {
  EXPECT_EQ(heap::ci::newsOf(was("running"), seen("failed"), kNow), News::Failed);
  EXPECT_EQ(heap::ci::newsOf(was("running"), seen("success"), kNow), News::Passed);
  EXPECT_EQ(heap::ci::newsOf(was("success"), seen("failed"), kNow), News::Failed) << "a retried job broke it";
  EXPECT_EQ(heap::ci::newsOf(was("failed"), seen("success"), kNow), News::Passed) << "a retry fixed it";
  // A push between two syncs: the new run was never seen running.
  EXPECT_EQ(heap::ci::newsOf(was("failed", "abc"), seen("failed", "def"), kNow), News::Failed);
  EXPECT_EQ(heap::ci::newsOf(was("success", "abc"), seen("success", "def"), kNow), News::Passed);
}

TEST(CiNotify, NothingNewIsNotNews) {
  EXPECT_EQ(heap::ci::newsOf(std::nullopt, seen("failed"), kNow), News::None) << "first sight: an install, an upgrade";
  EXPECT_EQ(heap::ci::newsOf(was("failed"), seen("failed"), kNow), News::None) << "a restart, a second source";
  EXPECT_EQ(heap::ci::newsOf(was("success"), seen("running", "def"), kNow), News::None) << "still going";
  EXPECT_EQ(heap::ci::newsOf(was("running"), seen("canceled"), kNow), News::None) << "cancelled by hand";
  EXPECT_EQ(heap::ci::newsOf(was("running"), seen(QString()), kNow), News::None) << "CI could not be read";
  // One source knows the commit, the other does not: the same run.
  EXPECT_EQ(heap::ci::newsOf(was("failed", QString()), seen("failed", "abc"), kNow), News::None);
}

TEST(CiNotify, ANewAttemptOnTheSameCommitIsNewsButDuplicatesAndLateAnswersAreNot) {
  auto last = seen("failed", "abc", kNow.addSecs(-60));
  last.attempt = QStringLiteral("12/1");
  auto previous = heap::ci::nextSeen(std::nullopt, last, kNow);
  auto retry = seen("failed", "abc", kNow);
  retry.attempt = QStringLiteral("12/2");
  EXPECT_EQ(heap::ci::newsOf(previous, retry, kNow), News::Failed);
  previous = heap::ci::nextSeen(previous, retry, kNow);
  previous = heap::ci::nextSeen(previous, seen("failed", "abc"), kNow);
  EXPECT_EQ(heap::ci::newsOf(previous, retry, kNow), News::None);
  last.state = QStringLiteral("success");
  EXPECT_EQ(heap::ci::newsOf(previous, last, kNow), News::None);
  const auto kept = heap::ci::nextSeen(previous, last, kNow);
  if(!kept) {
    FAIL() << "Expected kept to contain a value";
  }
  EXPECT_EQ(kept->attempt, retry.attempt);
  EXPECT_EQ(kept->state, retry.state);
  QHash<QString, Seen> stored;
  stored.insert(last.key, *kept);
  const auto restored = heap::ci::seenFromJson(heap::ci::seenToJson(stored), kNow);
  EXPECT_EQ(restored.value(last.key).attempt, retry.attempt);
  EXPECT_EQ(restored.value(last.key).finishedAt, retry.finishedAt);
  const auto history = restored.value(last.key).history;
  ASSERT_EQ(history.size(), 1);
  EXPECT_EQ(history.first().toObject().value(QStringLiteral("pipeline")).toString(), QStringLiteral("12"));
  EXPECT_EQ(history.first().toObject().value(QStringLiteral("state")).toString(), QStringLiteral("failed"));
}

TEST(CiNotify, HistoryStoresOnlyTheLatestDistinctVersionsWithoutDuplicatingTheGitObserver) {
  std::optional<Seen> state;
  for(int index = 1; index <= 12; ++index) {
    auto current = seen("failed", "abc", kNow.addSecs(index));
    current.attempt = QString::number(index) + QStringLiteral("/time");
    state = heap::ci::nextSeen(state, current, kNow.addSecs(index));
    state = heap::ci::nextSeen(state, seen("failed", "abc"), kNow.addSecs(index));
  }
  if(!state) {
    FAIL() << "Expected state to contain a value";
  }
  ASSERT_EQ(state->history.size(), heap::ci::kHistoryLimit);
  EXPECT_EQ(state->history.first().toObject().value(QStringLiteral("pipeline")).toString(), QStringLiteral("11"));
  EXPECT_EQ(state->history.last().toObject().value(QStringLiteral("pipeline")).toString(), QStringLiteral("6"));
}

TEST(CiNotify, GitAndTrackerShareTheOutcomeWithoutReplayingStaleGitFacts) {
  auto poll = seen("running");
  poll.attempt = "12/1";
  auto state = heap::ci::nextSeen(std::nullopt, poll, kNow);
  auto git = seen("failed");
  git.observedAt = kNow.addSecs(5);
  EXPECT_EQ(heap::ci::newsOf(state, git, kNow.addSecs(6)), News::Failed);
  state = heap::ci::nextSeen(state, git, kNow.addSecs(6));
  poll.state = "failed";
  poll.attempt = "12/2";
  EXPECT_EQ(heap::ci::newsOf(state, poll, kNow.addSecs(8)), News::None);
  state = heap::ci::nextSeen(state, poll, kNow.addSecs(8));
  if(!state) {
    FAIL() << "Expected state to contain a value";
  }
  ASSERT_EQ(state->history.size(), 1);
  EXPECT_EQ(state->attempt, poll.attempt);
  poll.state = "success";
  poll.attempt = "12/3";
  EXPECT_EQ(heap::ci::newsOf(state, poll, kNow.addSecs(12)), News::Passed);
  state = heap::ci::nextSeen(state, poll, kNow.addSecs(12));
  EXPECT_EQ(heap::ci::newsOf(state, git, kNow.addSecs(14)), News::None);
  state = heap::ci::nextSeen(state, git, kNow.addSecs(14));
  if(!state) {
    FAIL() << "Expected state to contain a value";
  }
  EXPECT_EQ(state->state, "success");
  EXPECT_EQ(state->attempt, "12/3");
  EXPECT_EQ(state->history.size(), 2);
}

TEST(CiNotify, ARunLongFinishedIsNotNews) {
  EXPECT_EQ(heap::ci::newsOf(was("running"), seen("failed", "abc", kNow.addSecs(-heap::ci::kStaleSecs - 60)), kNow), News::None)
      << "the app was closed for the weekend";
  EXPECT_EQ(heap::ci::newsOf(was("running"), seen("failed", "abc", kNow.addSecs(-3600)), kNow), News::Failed);
}

TEST(CiNotify, AnUnreadStateKeepsWhatWasSeen) {
  const auto kept = heap::ci::nextSeen(was("running"), seen(QString()), kNow);
  ASSERT_TRUE(kept.has_value());
  EXPECT_EQ(kept->state, QStringLiteral("running"));
  EXPECT_FALSE(heap::ci::nextSeen(std::nullopt, seen(QString()), kNow).has_value());
  const auto next = heap::ci::nextSeen(was("running", "abc"), seen("failed", QString()), kNow);
  ASSERT_TRUE(next.has_value());
  EXPECT_EQ(next->run, QStringLiteral("abc")) << "a source without the commit does not forget it";
  EXPECT_EQ(next->state, QStringLiteral("failed"));
}

TEST(CiNotify, TheStoreRoundTripsAndForgetsOldOnes) {
  QHash<QString, Seen> store;
  store.insert(QStringLiteral("a"), Seen{QStringLiteral("abc"), QStringLiteral("failed"), kNow});
  store.insert(QStringLiteral("old"), Seen{QStringLiteral("x"), QStringLiteral("success"), kNow.addDays(-40)});
  const QHash<QString, Seen> back = heap::ci::seenFromJson(heap::ci::seenToJson(store), kNow);
  ASSERT_EQ(back.size(), 1);
  EXPECT_EQ(back.value(QStringLiteral("a")).run, QStringLiteral("abc"));
  EXPECT_EQ(back.value(QStringLiteral("a")).state, QStringLiteral("failed"));
}

TEST(CiNotify, ABatchIsAtMostOneFailedAndOnePassed) {
  Observation a = seen("failed");
  Observation b = seen("failed");
  b.key = QStringLiteral("https://g/acme/app/-/merge_requests/18");
  b.title = QStringLiteral("!18 other");
  b.taskId = QStringLiteral("MR18");
  Observation c = seen("success");
  c.key = QStringLiteral("https://g/acme/app/-/merge_requests/19");
  c.title = QStringLiteral("!19 green");
  c.taskId = QStringLiteral("MR19");
  const QVector<std::pair<Observation, News>> news{{c, News::Passed}, {a, News::Failed}, {b, News::Failed}};
  const QVector<heap::ci::Message> out = heap::ci::compose(news, /*summary=*/false);
  ASSERT_EQ(out.size(), 2);
  EXPECT_TRUE(out.at(0).failed);
  EXPECT_EQ(out.at(0).failedCount, 2);
  EXPECT_TRUE(out.at(0).subject.isEmpty()) << "a batch must open the inbox";
  EXPECT_FALSE(out.at(1).failed);
  EXPECT_EQ(out.at(1).passedCount, 1);
  EXPECT_EQ(out.at(1).subject, c.key);
  // The first batch after launch: one summary.
  const QVector<heap::ci::Message> summary = heap::ci::compose(news, /*summary=*/true);
  ASSERT_EQ(summary.size(), 1);
  EXPECT_EQ(summary.first().failedCount, 2);
  EXPECT_EQ(summary.first().passedCount, 1);
  EXPECT_TRUE(summary.first().subject.isEmpty());
  EXPECT_EQ(summary.first().lines.size(), 3);
  EXPECT_TRUE(heap::ci::compose({}, true).isEmpty());
}
