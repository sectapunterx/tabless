#include "Models.h"

#include "query/TaskQuery.h"

#include <QDate>
#include <QDateTime>
#include <QVariantList>
#include <QVariantMap>

#include <gtest/gtest.h>

using heap::query::Op;
using heap::query::TaskQuery;

namespace {

const QDate kToday(2026, 9, 20);  // Sunday (dayOfWeek == 7)

Task makeTask(const QString& id,
              const QString& title,
              const QString& status = QStringLiteral("todo"),
              const QString& priority = QStringLiteral("P2")) {
  Task t;
  t.id = id;
  t.title = title;
  t.status = status;
  t.priority = priority;
  return t;
}

QVariantList cols() {
  return {
      QVariantMap{{"id", "todo"}, {"name", "To Do"}, {"category", "todo"}},
      QVariantMap{{"id", "prog"}, {"name", "In Progress"}, {"category", "prog"}},
      QVariantMap{{"id", "blocked"}, {"name", "Blocked"}, {"category", "blocked"}},
      QVariantMap{{"id", "review"}, {"name", "Code Review"}, {"category", "review"}},
      QVariantMap{{"id", "done"}, {"name", "Done"}, {"category", "done"}},
  };
}

}  // namespace

TEST(TaskQueryAst, MultiWordFreeTextIsAndAnyOrder) {
  const Task a = makeTask(QStringLiteral("T-1"), QStringLiteral("Fix login retry backoff"));
  const Task b = makeTask(QStringLiteral("T-2"), QStringLiteral("Fix login only"));

  EXPECT_TRUE(heap::query::textMatches(TaskModel::searchTextOf(a), QStringLiteral("backoff login")));
  EXPECT_FALSE(heap::query::textMatches(TaskModel::searchTextOf(b), QStringLiteral("backoff login")));
}

TEST(TaskQueryAst, QuotedPhraseMatchesContiguously) {
  const Task a = makeTask(QStringLiteral("T-1"), QStringLiteral("Review rate limit handling"));
  const Task b = makeTask(QStringLiteral("T-2"), QStringLiteral("Limit the API rate"));

  const TaskQuery q = TaskQuery::compile(QStringLiteral("\"rate limit\""), kToday, cols());
  EXPECT_TRUE(q.isQuery());
  EXPECT_TRUE(q.matches(a));
  EXPECT_FALSE(q.matches(b));
}

TEST(TaskQueryAst, ParenthesesCaseInsensitiveAndOr) {
  const Task p0Blocked = makeTask(QStringLiteral("1"), QStringLiteral("One"), QStringLiteral("blocked"), QStringLiteral("P0"));
  const Task p1Todo = makeTask(QStringLiteral("2"), QStringLiteral("Two"), QStringLiteral("todo"), QStringLiteral("P1"));
  const Task p2Blocked = makeTask(QStringLiteral("3"), QStringLiteral("Three"), QStringLiteral("blocked"), QStringLiteral("P2"));
  const Task p0Done = makeTask(QStringLiteral("4"), QStringLiteral("Four"), QStringLiteral("done"), QStringLiteral("P0"));

  const TaskQuery q =
      TaskQuery::compile(QStringLiteral("(status:blocked or status:todo) and (priority:P0 OR priority:P1)"), kToday, cols());
  EXPECT_TRUE(q.matches(p0Blocked));
  EXPECT_TRUE(q.matches(p1Todo));
  EXPECT_FALSE(q.matches(p2Blocked));
  EXPECT_FALSE(q.matches(p0Done));
}

TEST(TaskQueryAst, BranchScopedNegation) {
  const Task alpha = makeTask(QStringLiteral("1"), QStringLiteral("alpha noisy"));
  const Task alphaClean = makeTask(QStringLiteral("2"), QStringLiteral("alpha clean"));
  const Task betaNoisy = makeTask(QStringLiteral("3"), QStringLiteral("beta noisy"));

  // -noisy only applies to the first OR branch, NOT to beta!
  const TaskQuery q = TaskQuery::compile(QStringLiteral("(alpha -noisy) OR beta"), kToday, cols());
  EXPECT_FALSE(q.matches(alpha));
  EXPECT_TRUE(q.matches(alphaClean));
  EXPECT_TRUE(q.matches(betaNoisy));
}

TEST(TaskQueryAst, RussianFieldAliases) {
  Task t = makeTask(QStringLiteral("1"), QStringLiteral("Deploy"), QStringLiteral("blocked"), QStringLiteral("P0"));
  t.labels = {Label{QStringLiteral("infra"), QString()}};
  t.dueAt = QDateTime(kToday, QTime(0, 0));

  const TaskQuery q = TaskQuery::compile(QString::fromUtf8("статус:blocked приоритет:P0 тег:infra срок:today"), kToday, cols());
  EXPECT_TRUE(q.unknownClauses().isEmpty());
  EXPECT_TRUE(q.matches(t));
  EXPECT_FALSE(q.matches(makeTask(QStringLiteral("2"), QStringLiteral("Other"), QStringLiteral("todo"), QStringLiteral("P2"))));
}

TEST(TaskQueryAst, PriorityComparisons) {
  const Task p0 = makeTask(QStringLiteral("0"), QStringLiteral("P0"), QStringLiteral("todo"), QStringLiteral("P0"));
  const Task p1 = makeTask(QStringLiteral("1"), QStringLiteral("P1"), QStringLiteral("todo"), QStringLiteral("P1"));
  const Task p2 = makeTask(QStringLiteral("2"), QStringLiteral("P2"), QStringLiteral("todo"), QStringLiteral("P2"));
  const Task p3 = makeTask(QStringLiteral("3"), QStringLiteral("P3"), QStringLiteral("todo"), QStringLiteral("P3"));
  const Task none = makeTask(QStringLiteral("4"), QStringLiteral("None"), QStringLiteral("todo"), QString());

  const TaskQuery leP1 = TaskQuery::compile(QStringLiteral("priority:<=P1"), kToday, cols());
  EXPECT_TRUE(leP1.matches(p0));
  EXPECT_TRUE(leP1.matches(p1));
  EXPECT_FALSE(leP1.matches(p2));
  EXPECT_FALSE(leP1.matches(none));

  const TaskQuery gtP1 = TaskQuery::compile(QStringLiteral("priority:>P1"), kToday, cols());
  EXPECT_FALSE(gtP1.matches(p0));
  EXPECT_FALSE(gtP1.matches(p1));
  EXPECT_TRUE(gtP1.matches(p2));
  EXPECT_TRUE(gtP1.matches(p3));
}

TEST(TaskQueryAst, NewFieldsAndNegativeRelativeOffsets) {
  Task t = makeTask(QStringLiteral("1"), QStringLiteral("MR fix"));
  t.assignee = QStringLiteral("Alice");
  t.externalMeta.author = QStringLiteral("Bob");
  t.externalMeta.project = QStringLiteral("core/api");
  t.externalMeta.issueType = QStringLiteral("bug");
  t.externalMeta.createdAt = QDateTime(kToday.addDays(-3), QTime(12, 0));
  t.externalMeta.updatedAt = QDateTime(kToday.addDays(-1), QTime(12, 0));
  t.externalMeta.conflicts = {QStringLiteral("title")};
  t.externalMeta.details.insert(QStringLiteral("kind"), QStringLiteral("mr"));
  t.labels = {Label{QStringLiteral("backend"), QString()}};
  t.attachments = {Attachment{QStringLiteral("a1"), QStringLiteral("crash.log"), 128, QStringLiteral("text/plain")}};

  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("assignee:me"), kToday, cols(), {}, false, 1, {QStringLiteral("alice")}).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("assignee:ali"), kToday, cols()).matches(t));
  EXPECT_FALSE(TaskQuery::compile(QStringLiteral("assignee:none"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("author:bob"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("project:core"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("type:bug"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("created:>-7d"), kToday, cols()).matches(t));
  EXPECT_FALSE(TaskQuery::compile(QStringLiteral("created:<-7d"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("updated:>=-2d"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("has:attachments"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("has:tags"), kToday, cols()).matches(t));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("is:conflict"), kToday, cols()).matches(t));
}

TEST(TaskQueryAst, DueWeekHonorsWeekStart) {
  Task mon = makeTask(QStringLiteral("1"), QStringLiteral("Monday task"));
  mon.dueAt = QDateTime(kToday.addDays(1), QTime(0, 0));  // 2026-09-21 (Monday), kToday is Sunday

  EXPECT_FALSE(TaskQuery::compile(QStringLiteral("due:week"), kToday, cols(), {}, false, 1).matches(mon));
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("due:week"), kToday, cols(), {}, false, 7).matches(mon));
}

TEST(TaskQueryAst, UnimplementedFieldsRemovedFromAdvertisedList) {
  const QStringList fields = heap::query::queryFields();
  EXPECT_FALSE(fields.contains(QStringLiteral("sort")));
  EXPECT_FALSE(fields.contains(QStringLiteral("limit")));
  EXPECT_FALSE(fields.contains(QStringLiteral("profile")));
  for(const char* f : {"assignee", "author", "project", "type", "created", "updated", "status", "priority", "due", "tag"}) {
    EXPECT_TRUE(fields.contains(QLatin1String(f))) << f;
  }
}
