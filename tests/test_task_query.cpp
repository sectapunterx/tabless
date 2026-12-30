// TaskQuery compiles the expression and decides whether a task satisfies it.
//
// Pure and headless: no AppController, no models, no QApplication.

#include "Models.h"

#include "local/DisplayDates.h"
#include "query/TaskQuery.h"

#include <QDate>
#include <QDateTime>
#include <QTimeZone>
#include <QVariantList>
#include <QVariantMap>

#include <gtest/gtest.h>

using heap::query::TaskQuery;

namespace {

const QDate kToday(2026, 9, 20);  // a Sunday, so "friday" is unambiguous

Task mk(const QString& id, const QString& status = QStringLiteral("todo"), const QString& priority = QStringLiteral("P2")) {
  Task t;
  t.id = id;
  t.title = QStringLiteral("title of ") + id;
  t.status = status;
  t.priority = priority;
  return t;
}

TaskQuery q(const QString& text) {
  return TaskQuery::compile(text, kToday);
}

}  // namespace

// ─── What counts as a query at all ───

TEST(TaskQuery, PlainTextIsNotAQueryAndIsAllFreeText) {
  const TaskQuery query = q(QStringLiteral("fix the handover"));
  EXPECT_FALSE(query.isQuery());
  EXPECT_EQ(query.freeText(), QStringLiteral("fix the handover"));
  // With no clauses, everything matches — the caller does its own substring.
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"))));
}

TEST(TaskQuery, EmptyOrUnfinishedPhrasesNeverExposeTheWholeBoard) {
  for(const auto* raw : {"\"", "\"\"", "\"  \"", "\"oops", "status:todo OR \"\"", "\"\" OR priority:p0"}) {
    const auto parsed = q(QString::fromUtf8(raw));
    EXPECT_TRUE(parsed.isQuery()) << raw;
    EXPECT_FALSE(parsed.unknownClauses().isEmpty()) << raw;
    EXPECT_FALSE(parsed.matches(Task{}, QStringLiteral("oops"))) << raw;
  }
}

TEST(TaskQuery, AnUnknownFieldIsJustASearchWord) {
  // "http://x" and "note:foo" both contain a colon; only known fields count.
  const TaskQuery query = q(QStringLiteral("note:foo https://x/y"));
  EXPECT_FALSE(query.isQuery());
  EXPECT_EQ(query.freeText(), QStringLiteral("note:foo https://x/y"));
}

TEST(TaskQuery, NestedAndNegatedWordsUseTheSameFieldsWithoutAProfileCache) {
  Task t = mk(QStringLiteral("A"));
  t.branch = QStringLiteral("feature/retry-budget");
  t.externalMeta.milestone = QStringLiteral("WinterRelease");
  for(const auto& text : {QStringLiteral("absent OR budget"), QStringLiteral("absent OR winterrelease"), QStringLiteral("-budget")}) {
    const auto query = q(text);
    EXPECT_EQ(query.matches(t), query.matches(t, TaskModel::searchTextOf(t)));
  }
  EXPECT_TRUE(q(QStringLiteral("absent OR budget")).matches(t));
  EXPECT_FALSE(q(QStringLiteral("-budget")).matches(t));
}

TEST(TaskQuery, ClausesAndFreeTextCompose) {
  const TaskQuery query = q(QStringLiteral("status:blocked login"));
  EXPECT_TRUE(query.isQuery());
  // The clause is consumed; only the loose word is searched for.
  EXPECT_EQ(query.freeText(), QStringLiteral("login"));
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"), QStringLiteral("blocked"))));
  EXPECT_FALSE(query.matches(mk(QStringLiteral("B"), QStringLiteral("todo"))));
}

// ─── Clause semantics ───

TEST(TaskQuery, StatusAndPriorityMatchCaseInsensitivelyAndAsSets) {
  EXPECT_TRUE(q(QStringLiteral("status:BLOCKED")).matches(mk(QStringLiteral("A"), QStringLiteral("blocked"))));

  const TaskQuery two = q(QStringLiteral("priority:P0,P1"));
  EXPECT_TRUE(two.matches(mk(QStringLiteral("A"), QStringLiteral("todo"), QStringLiteral("P0"))));
  EXPECT_TRUE(two.matches(mk(QStringLiteral("B"), QStringLiteral("todo"), QStringLiteral("P1"))));
  EXPECT_FALSE(two.matches(mk(QStringLiteral("C"), QStringLiteral("todo"), QStringLiteral("P2"))));
}

// "з1" is "p1" typed in the Russian layout (A4-21).
TEST(TaskQuery, PriorityShorthandInTheRussianLayout) {
  const TaskQuery query = q(QString::fromUtf8("з1"));
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"), QStringLiteral("todo"), QStringLiteral("P1"))));
  EXPECT_FALSE(query.matches(mk(QStringLiteral("B"), QStringLiteral("todo"), QStringLiteral("P2"))));
}

TEST(TaskQuery, SeveralClausesAreAnded) {
  const TaskQuery query = q(QStringLiteral("status:prog priority:P0"));
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"), QStringLiteral("prog"), QStringLiteral("P0"))));
  EXPECT_FALSE(query.matches(mk(QStringLiteral("B"), QStringLiteral("prog"), QStringLiteral("P2"))));
  EXPECT_FALSE(query.matches(mk(QStringLiteral("C"), QStringLiteral("todo"), QStringLiteral("P0"))));
}

TEST(TaskQuery, TagMatchesAnyLabel) {
  Task t = mk(QStringLiteral("A"));
  t.labels = {Label{QStringLiteral("Infra"), QString()}, Label{QStringLiteral("bug"), QString()}};

  EXPECT_TRUE(q(QStringLiteral("tag:infra")).matches(t));   // case-insensitive
  EXPECT_TRUE(q(QStringLiteral("tag:ci,bug")).matches(t));  // any of the set
  EXPECT_FALSE(q(QStringLiteral("tag:windows")).matches(t));
  EXPECT_FALSE(q(QStringLiteral("tag:infra")).matches(mk(QStringLiteral("B"))));
}

TEST(TaskQuery, MentionMatchesTheAssigneeOrAnAtNameInTheText) {
  Task assigned = mk(QStringLiteral("A"));
  assigned.assignee = QStringLiteral("Ada");
  EXPECT_TRUE(q(QStringLiteral("mention:@ada")).matches(assigned));
  EXPECT_TRUE(q(QStringLiteral("mention:ada")).matches(assigned)) << "the @ is optional";

  Task mentioned = mk(QStringLiteral("B"));
  mentioned.desc = QStringLiteral("ask @grace about the trace");
  EXPECT_TRUE(q(QStringLiteral("mention:@grace")).matches(mentioned));

  EXPECT_FALSE(q(QStringLiteral("mention:@ada")).matches(mk(QStringLiteral("C"))));
  // A bare name in the text is not a mention.
  Task bare = mk(QStringLiteral("D"));
  bare.desc = QStringLiteral("ada wrote this");
  EXPECT_FALSE(q(QStringLiteral("mention:@ada")).matches(bare));
}

// ─── Dates ───

TEST(TaskQuery, DeadlineComparesAgainstAResolvedDate) {
  Task soon = mk(QStringLiteral("A"));
  soon.dueAt = QDateTime(kToday.addDays(2), QTime(0, 0));
  Task later = mk(QStringLiteral("B"));
  later.dueAt = QDateTime(kToday.addDays(30), QTime(0, 0));

  EXPECT_TRUE(q(QStringLiteral("deadline:<7d")).matches(soon));
  EXPECT_FALSE(q(QStringLiteral("deadline:<7d")).matches(later));
  EXPECT_TRUE(q(QStringLiteral("deadline:>7d")).matches(later));
  // Week and month shorthands.
  EXPECT_TRUE(q(QStringLiteral("deadline:<1w")).matches(soon));
  EXPECT_TRUE(q(QStringLiteral("deadline:<2m")).matches(later));
}

TEST(TaskQuery, DeadlineAcceptsWhatTheRestOfTheAppAccepts) {
  Task t = mk(QStringLiteral("A"));
  t.dueAt = QDateTime(QDate(2026, 9, 24), QTime(0, 0));
  // An ISO date, and the natural-language forms the task editor takes.
  EXPECT_TRUE(q(QStringLiteral("deadline:2026-09-24")).matches(t));
  EXPECT_TRUE(q(QStringLiteral("deadline:<2026-09-30")).matches(t));
  EXPECT_FALSE(q(QStringLiteral("deadline:<2026-09-01")).matches(t));
}

TEST(TaskQuery, AnUndatedTaskSatisfiesNoComparisonButMatchesNone) {
  const Task undated = mk(QStringLiteral("A"));
  // Not "before Friday" — simply not scheduled.
  EXPECT_FALSE(q(QStringLiteral("deadline:<7d")).matches(undated));
  EXPECT_FALSE(q(QStringLiteral("deadline:>7d")).matches(undated));
  EXPECT_TRUE(q(QStringLiteral("deadline:none")).matches(undated));

  Task dated = mk(QStringLiteral("B"));
  dated.dueAt = QDateTime(kToday, QTime(0, 0));
  EXPECT_FALSE(q(QStringLiteral("deadline:none")).matches(dated));
}

TEST(TaskQuery, AnUnreadableDateDropsTheClauseRatherThanMatchingNothing) {
  // "deadline:banana" is a typo, not an instruction to show an empty board.
  const TaskQuery query = q(QStringLiteral("deadline:banana status:todo"));
  EXPECT_TRUE(query.isQuery());
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"), QStringLiteral("todo"))));
  EXPECT_FALSE(query.matches(mk(QStringLiteral("B"), QStringLiteral("done"))));
}

// ─── Clauses that parse but do not filter here ───

TEST(TaskQuery, SortAndLimitAreRecognisedWithoutFiltering) {
  // They belong to a saved view, not to a board filter — but they must not be
  // substring-matched either, or "sort:deadline" would find nothing.
  const TaskQuery query = q(QStringLiteral("sort:-deadline limit:20"));
  EXPECT_TRUE(query.isQuery());
  EXPECT_TRUE(query.freeText().isEmpty());
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"))));
}

TEST(TaskQuery, ProfileParsesAndIsIgnoredOnASingleProfileView) {
  const TaskQuery query = q(QStringLiteral("profile:other"));
  EXPECT_TRUE(query.isQuery());
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A")))) << "an ignored clause must not filter everything out";
}

TEST(TaskQuery, EmptyInputIsNeitherQueryNorFilter) {
  const TaskQuery query = q(QString());
  EXPECT_FALSE(query.isQuery());
  EXPECT_TRUE(query.freeText().isEmpty());
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"))));
}

TEST(TaskQuery, AReminderGroupMatchesOnlyTheExactIdsEvenWhenAnotherTaskMentionsThem) {
  const auto q = TaskQuery::compile("id:OPS-1,lab%2Fgroup%2C2", kToday, {});
  EXPECT_TRUE(q.isQuery());
  EXPECT_TRUE(q.statusIds().isEmpty());
  EXPECT_TRUE(q.matches(mk("OPS-1")));
  EXPECT_TRUE(q.matches(mk("lab/group,2")));
  EXPECT_FALSE(q.matches(mk("OPS-12")));
  EXPECT_FALSE(q.matches(mk("ops-1")));
  Task related = mk("OPS-2");
  related.desc = "Follow up on OPS-1";
  EXPECT_FALSE(q.matches(related));
}

TEST(TaskQuery, TheFieldListIsWhatTheParserAccepts) {
  const QStringList fields = heap::query::queryFields();
  for(const char* f : {"status", "priority", "due", "tag", "mention", "profile", "sort", "limit"}) {
    EXPECT_TRUE(fields.contains(QLatin1String(f))) << f << " is missing from the advertised field list";
  }
  // The old name still parses but is not offered (EYE-28).
  EXPECT_FALSE(fields.contains(QLatin1String("deadline")));
  EXPECT_TRUE(heap::query::TaskQuery::compile(QStringLiteral("deadline:today"), QDate(2026, 10, 14), {}).unknownClauses().isEmpty());
}

// ─── The audit's TASKS-21: the query speaks the board's language ───

namespace {

const QVariantList kColumns = {
    QVariantMap{{"id", "todo"}, {"name", "To Do"}},
    QVariantMap{{"id", "prog"}, {"name", "In Progress"}},
    QVariantMap{{"id", "review"}, {"name", "Code Review"}},
    QVariantMap{{"id", "done"}, {"name", "Done"}},
};

TaskQuery qc(const QString& text) {
  return TaskQuery::compile(text, kToday, kColumns);
}

}  // namespace

TEST(TaskQuery, StatusIsNamedAsTheBoardShowsIt) {
  const Task review = mk(QStringLiteral("A"), QStringLiteral("review"));
  const Task prog = mk(QStringLiteral("B"), QStringLiteral("prog"));
  EXPECT_TRUE(qc(QStringLiteral("status:review")).matches(review));
  EXPECT_TRUE(qc(QStringLiteral("status:\"Code Review\"")).matches(review));
  EXPECT_TRUE(qc(QStringLiteral("status:code-review")).matches(review));
  EXPECT_TRUE(qc(QStringLiteral("status:in-progress")).matches(prog));
  EXPECT_TRUE(qc(QStringLiteral("status:\"in progress\"")).matches(prog));
  EXPECT_FALSE(qc(QStringLiteral("status:in-progress")).matches(review));
}

TEST(TaskQuery, SeveralTrackerStatusesIntersectWithTheLocalFilter) {
  Task issue = mk(QStringLiteral("J-11"), QStringLiteral("review"));
  issue.externalProvider = QStringLiteral("jira");
  const auto filtered = qc(QStringLiteral("is:open remote:\"On Hold,In Review,Waiting%2C Team %22A%22,100%25\""));
  for(const auto* name : {"On Hold", "In Review", "Waiting, Team \"A\"", "100%"}) {
    issue.externalMeta.status = QString::fromLatin1(name);
    EXPECT_TRUE(filtered.matches(issue)) << name;
  }
  issue.externalMeta.status = QStringLiteral("Waiting");
  EXPECT_FALSE(filtered.matches(issue));
  issue.externalMeta.status = QStringLiteral("In Review");
  issue.status = QStringLiteral("done");
  EXPECT_FALSE(filtered.matches(issue));
  issue.externalMeta.status = QStringLiteral("%2C");
  EXPECT_TRUE(qc(QStringLiteral("remote:%252C")).matches(issue));
}

TEST(TaskQuery, LocalAndTrackerStatusAreSeparateAndWorkInsideAlternatives) {
  Task issue = mk(QStringLiteral("J-11"), QStringLiteral("review"));
  issue.externalProvider = QStringLiteral("jira");
  issue.externalMeta.status = QStringLiteral("On Hold");
  EXPECT_TRUE(qc(QStringLiteral("статус:\"Code Review\" AND remote:\"On Hold\"")).matches(issue));
  EXPECT_TRUE(qc(QStringLiteral("колонка:\"Code Review\" задачи:open план:none")).matches(issue));
  EXPECT_TRUE(qc(QStringLiteral("column:\"Code Review\" tasks:open")).matches(issue));
  EXPECT_FALSE(qc(QStringLiteral("колонка:\"In Progress\" задачи:open")).matches(issue));
  const auto trackerOnly = QStringLiteral("колонка:\"On Hold\" задачи:open");
  EXPECT_FALSE(qc(trackerOnly).unknownClauses().isEmpty());
  EXPECT_FALSE(TaskQuery::compile(trackerOnly, kToday, kColumns, {}, true).matches(issue));
  EXPECT_FALSE(qc(QStringLiteral("remote:\"In Progress\"")).matches(issue));
  EXPECT_TRUE(qc(QStringLiteral("status:done или remote:\"On Hold\"")).matches(issue));
  EXPECT_TRUE(qc(QStringLiteral("status = \"On Hold\" OR status=Closed")).matches(issue));
  EXPECT_TRUE(qc(QStringLiteral("статус=\"On Hold\"")).matches(issue));
  EXPECT_FALSE(qc(QStringLiteral("status= \"Code Review\"")).matches(issue));
  EXPECT_EQ(qc(QStringLiteral("\"status = Open\"")).freeText(), QStringLiteral("status = open"));
  EXPECT_TRUE(qc(QStringLiteral("status:done or статус:\"Code Review\"")).matches(issue));
  EXPECT_EQ(qc(QStringLiteral("\"OR\"")).freeText(), QStringLiteral("or"));
}

TEST(TaskQuery, HashIsALabelButANumberIsAnIssue) {
  Task t = mk(QStringLiteral("A"));
  t.labels = {Label{QStringLiteral("infra"), QString()}};
  EXPECT_TRUE(qc(QStringLiteral("#infra")).matches(t));
  EXPECT_FALSE(qc(QStringLiteral("#infra")).matches(mk(QStringLiteral("B"))));
  const TaskQuery issue = qc(QStringLiteral("#42"));
  EXPECT_FALSE(issue.isQuery());
  EXPECT_EQ(issue.freeText(), QStringLiteral("#42"));
}

TEST(TaskQuery, DueTodayOverdueAndWeek) {
  Task today = mk(QStringLiteral("A"));
  today.dueAt = QDateTime(kToday, QTime(0, 0));
  Task late = mk(QStringLiteral("B"));
  late.dueAt = QDateTime(kToday.addDays(-3), QTime(0, 0));
  Task lateDone = late;
  lateDone.status = QStringLiteral("done");
  Task next = mk(QStringLiteral("C"));
  next.dueAt = QDateTime(kToday.addDays(1), QTime(0, 0));  // kToday is a Sunday

  EXPECT_TRUE(qc(QStringLiteral("due:today")).matches(today));
  EXPECT_FALSE(qc(QStringLiteral("due:today")).matches(late));
  EXPECT_TRUE(qc(QStringLiteral("due:overdue")).matches(late));
  EXPECT_FALSE(qc(QStringLiteral("due:overdue")).matches(lateDone)) << "done is not overdue";
  EXPECT_TRUE(qc(QStringLiteral("due:week")).matches(today));
  EXPECT_FALSE(qc(QStringLiteral("due:week")).matches(next)) << "Monday is next week";
  EXPECT_TRUE(qc(QStringLiteral("deadline:overdue")).matches(late)) << "due: and deadline: are one field";
}

TEST(TaskQuery, DeadlineDaysFollowTheLocalClockButPlainDatesStayPut) {
  const auto today = qc("due:today");
  const auto overdue = qc("due:overdue");
  const auto alsoOverdue = qc("is:overdue");
  for(const int offset : {-12, 14}) {
    const QTimeZone zone(offset * 3600);
    auto t = mk("DAY-1");
    t.scheduledAt = kToday.addDays(1).startOfDay();
    t.dueHasTime = true;
    for(const QTime clock : {QTime(0, 0), QTime(23, 55)}) {
      t.dueAt = QDateTime(kToday, clock).toTimeZone(zone);
      EXPECT_TRUE(today.matches(t));
      EXPECT_FALSE(overdue.matches(t));
      EXPECT_FALSE(alsoOverdue.matches(t));
    }
    t.dueAt = QDateTime(kToday.addDays(-1), QTime(23, 55)).toTimeZone(zone);
    EXPECT_TRUE(overdue.matches(t));
    EXPECT_TRUE(alsoOverdue.matches(t));
    t.archived = true;
    EXPECT_FALSE(overdue.matches(t));
    EXPECT_FALSE(alsoOverdue.matches(t));
    t.archived = false;
    t.local.myDueAt = QDateTime(kToday, QTime(0, 0), zone);
    t.local.myDueHasTime = false;
    EXPECT_TRUE(today.matches(t));
    EXPECT_FALSE(overdue.matches(t));
    EXPECT_TRUE(qc("scheduled:tomorrow").matches(t));
    t.scheduledAt = QDateTime(kToday, QTime(0, 5)).toTimeZone(zone);
    t.scheduledHasTime = true;
    EXPECT_TRUE(qc("scheduled:today").matches(t));
    EXPECT_FALSE(qc("scheduled:overdue").matches(t));
    t.scheduledAt = QDateTime(kToday, QTime(0, 0), zone);
    t.scheduledHasTime = false;
    EXPECT_TRUE(qc("scheduled:today").matches(t));
  }
}

TEST(TaskQuery, ClockChangesKeepBothInstantsEvenWhenTheHourRepeats) {
  const QTimeZone berlin("Europe/Berlin");
  ASSERT_TRUE(berlin.isValid());
  for(const QDate day : {QDate(2026, 3, 29), QDate(2026, 10, 25)}) {
    const auto first = QDateTime(day, QTime(0, 30), QTimeZone::UTC).toTimeZone(berlin);
    const auto second = first.addSecs(3600);
    ASSERT_NE(first.offsetFromUtc(), second.offsetFromUtc());
    ASSERT_EQ(first.time() == second.time(), day.month() == 10);
    for(const auto& instant : {first, second}) {
      auto t = mk("DST-1");
      t.dueAt = instant;
      t.dueHasTime = true;
      const auto local = heap::local::displayDueAt(t);
      EXPECT_EQ(local.toMSecsSinceEpoch(), instant.toMSecsSinceEpoch());
      EXPECT_EQ(local.date(), instant.toLocalTime().date());
      EXPECT_TRUE(TaskQuery::compile("due:today", local.date()).matches(t));
      EXPECT_FALSE(TaskQuery::compile("is:overdue", local.date()).matches(t));
      EXPECT_TRUE(TaskQuery::compile("is:overdue", local.date().addDays(1)).matches(t));
    }
  }
}

TEST(TaskQuery, IsOpenDoneArchived) {
  Task done = mk(QStringLiteral("A"), QStringLiteral("done"));
  Task archived = mk(QStringLiteral("B"));
  archived.archived = true;
  EXPECT_TRUE(qc(QStringLiteral("is:open")).matches(mk(QStringLiteral("C"))));
  EXPECT_FALSE(qc(QStringLiteral("is:open")).matches(done));
  EXPECT_FALSE(qc(QStringLiteral("is:open")).matches(archived));
  EXPECT_TRUE(qc(QStringLiteral("is:done")).matches(done));
  EXPECT_TRUE(qc(QStringLiteral("is:archived")).matches(archived));
}

TEST(TaskQuery, NegationAndOr) {
  const Task p0 = mk(QStringLiteral("A"), QStringLiteral("todo"), QStringLiteral("P0"));
  const Task blocked = mk(QStringLiteral("B"), QStringLiteral("blocked"), QStringLiteral("P3"));
  const Task other = mk(QStringLiteral("C"), QStringLiteral("todo"), QStringLiteral("P3"));
  const TaskQuery either = TaskQuery::compile(QStringLiteral("priority:p0 OR status:blocked"), kToday);
  EXPECT_TRUE(either.matches(p0));
  EXPECT_TRUE(either.matches(blocked));
  EXPECT_FALSE(either.matches(other));

  EXPECT_FALSE(qc(QStringLiteral("-status:done")).matches(mk(QStringLiteral("D"), QStringLiteral("done"))));
  EXPECT_TRUE(qc(QStringLiteral("-status:done")).matches(other));
  // A negated word excludes on the task's text.
  const TaskQuery noTitle = qc(QStringLiteral("-title"));
  EXPECT_TRUE(noTitle.isQuery());
  EXPECT_FALSE(noTitle.matches(other)) << "every mk() title contains 'title'";
}

// TASKS-4 (2026-09-30-1): OR splits search words too. "alpha OR beta" used to
// search for the phrase "alpha beta" and find nothing.
TEST(TaskQuery, GroupedFiltersNeverLeakLocalTasksIntoAJiraSelection) {
  const TaskQuery grouped = q("source:jira AND (priority:p0 OR priority:p1) is:open");
  ASSERT_TRUE(grouped.unknownClauses().isEmpty());
  Task t = mk("A", "todo", "P1");
  EXPECT_FALSE(grouped.matches(t));
  t.externalId = "PAY-5";
  t.externalProvider = "jira";
  EXPECT_TRUE(grouped.matches(t));
  t.priority = "P3";
  EXPECT_FALSE(grouped.matches(t));
  t.priority = "P0";
  EXPECT_TRUE(grouped.matches(t));
  t.status = "done";
  EXPECT_FALSE(grouped.matches(t));
  EXPECT_FALSE(q("p0 AND p1").matches(t));
  EXPECT_TRUE(q("p0 p1").matches(t));
}

TEST(TaskQuery, NestedGroupsScopeNegationAndKeepQuotedStatuses) {
  Task issue = mk("A", "todo", "P1");
  issue.externalProvider = "jira";
  issue.externalId = "PAY-5";
  issue.externalMeta.status = "On Hold (QA)";
  const auto filtered = q(R"x((status = "On Hold (QA)" OR (source:jira AND p0)) is:open)x");
  EXPECT_TRUE(filtered.matches(issue));
  issue.externalMeta.status = "Open";
  EXPECT_FALSE(filtered.matches(issue));
  issue.priority = "P0";
  EXPECT_TRUE(filtered.matches(issue));
  EXPECT_TRUE(q("source:local -title OR source:jira").matches(issue));
  EXPECT_FALSE(q("source:jira -(p0 OR p1)").matches(issue));
  EXPECT_TRUE(q("source:jira -(p2 OR p3)").matches(issue));
  EXPECT_TRUE(q("(source:jira И (p2 ИЛИ p0))").matches(issue));
  EXPECT_TRUE(q("source:jira (is:blocked OR status:review)").usesBlocked());
  EXPECT_TRUE(q("source:jira (is:archived OR p1)").asksArchived());
  EXPECT_TRUE(q("source:jira (status:review OR p1)").statusIds().contains("review"));
  EXPECT_EQ(q("debug run(x)").freeText(), QStringLiteral("debug run(x)"));
  EXPECT_EQ(q("https://jira.example/wiki/Foo_(API)").freeText(), QStringLiteral("https://jira.example/wiki/foo_(api)"));
}

TEST(TaskQuery, IncompleteGroupsCannotBroadenTheResultOrGrowExponentially) {
  for(const auto& expr : QStringList{"(source:jira OR p1",
                                     "source:jira) OR p1",
                                     "(p0 OR )",
                                     "p0 AND OR p1",
                                     "source:jira AND ()",
                                     "status:\"On Hold",
                                     "is:open AND (p0 OR (p1 AND ))",
                                     QString(40, '(') + "is:open" + QString(40, ')')}) {
    const auto parsed = q(expr);
    EXPECT_FALSE(parsed.unknownClauses().isEmpty()) << expr.toStdString();
    EXPECT_FALSE(parsed.matches(mk("A"))) << expr.toStdString();
  }
  EXPECT_TRUE(q(QString(" (p0 OR p2)").repeated(80)).matches(mk("A")));
}

TEST(TaskQuery, OrBetweenWords) {
  Task alpha = mk(QStringLiteral("A"));
  alpha.title = QStringLiteral("qzalpha login");
  Task beta = mk(QStringLiteral("B"), QStringLiteral("done"));
  beta.title = QStringLiteral("qzbeta signup");
  Task other = mk(QStringLiteral("C"), QStringLiteral("done"));

  for(const char* text : {"qzalpha OR qzbeta", "qzalpha | qzbeta"}) {
    const TaskQuery either = qc(QString::fromLatin1(text));
    EXPECT_TRUE(either.isQuery()) << text;
    EXPECT_TRUE(either.freeText().isEmpty()) << "the words must not also be ANDed as one phrase: " << text;
    EXPECT_TRUE(either.matches(alpha)) << text;
    EXPECT_TRUE(either.matches(beta)) << text;
    EXPECT_FALSE(either.matches(other)) << text;
  }
  // A clause on one side, a word on the other.
  const TaskQuery mixed = qc(QStringLiteral("is:open OR qzbeta"));
  EXPECT_TRUE(mixed.matches(alpha)) << "open";
  EXPECT_TRUE(mixed.matches(beta)) << "qzbeta, though done";
  EXPECT_FALSE(mixed.matches(other));
  // Words of one side stay a phrase, as without OR; the caller's haystack wins.
  const TaskQuery phrase = qc(QStringLiteral("qzalpha login OR nothing-here"));
  EXPECT_TRUE(phrase.matches(alpha));
  EXPECT_TRUE(phrase.matches(other, QStringLiteral("cached haystack: qzalpha login")));
  // No OR: unchanged — one free text for the caller.
  EXPECT_EQ(qc(QStringLiteral("status:done qzbeta")).freeText(), QStringLiteral("qzbeta"));
  EXPECT_EQ(qc(QStringLiteral("qzalpha OR")).freeText(), QStringLiteral("qzalpha"));
}

TEST(TaskQuery, NonsenseIsReportedNotSilentlySearched) {
  const TaskQuery query = qc(QStringLiteral("stauts:done status:nope priority:p9 due:banana is:weird login"));
  const QStringList bad = query.unknownClauses();
  for(const char* tok : {"stauts:done", "status:nope", "priority:p9", "due:banana", "is:weird"}) {
    EXPECT_TRUE(bad.contains(QLatin1String(tok))) << tok << " was not reported";
  }
  EXPECT_FALSE(bad.contains(QStringLiteral("login")));
  EXPECT_TRUE(qc(QStringLiteral("status:done #infra")).unknownClauses().isEmpty());
  // A URL is text, not a clause.
  EXPECT_TRUE(qc(QStringLiteral("https://x/y")).unknownClauses().isEmpty());
}

// IDIOT-TASKS-11: a saved view's stored query is strict about columns. A
// typed query drops a status that names no column; a saved one matches
// nothing for it, and still reports it.
TEST(TaskQuery, AStrictQueryMatchesNothingForAGoneColumn) {
  QVariantList cols;
  cols << QVariantMap{{"id", "todo"}, {"name", "To Do"}} << QVariantMap{{"id", "done"}, {"name", "Done"}};
  const Task open = mk(QStringLiteral("A"), QStringLiteral("todo"));
  const TaskQuery typed = TaskQuery::compile(QStringLiteral("status:review"), kToday, cols);
  EXPECT_TRUE(typed.matches(open)) << "a typed typo narrowed to nothing";
  EXPECT_TRUE(typed.unknownClauses().contains(QStringLiteral("status:review")));
  const TaskQuery strict = TaskQuery::compile(QStringLiteral("status:review"), kToday, cols, {}, true);
  EXPECT_FALSE(strict.matches(open)) << "a view on a deleted column showed every task";
  EXPECT_TRUE(strict.unknownClauses().contains(QStringLiteral("status:review")));
  // A column it still names keeps matching; the gone one adds nothing.
  const TaskQuery partly = TaskQuery::compile(QStringLiteral("status:review,todo"), kToday, cols, {}, true);
  EXPECT_TRUE(partly.matches(open));
  EXPECT_FALSE(partly.matches(mk(QStringLiteral("B"), QStringLiteral("done"))));
  // Negated, a gone column excludes nothing.
  EXPECT_TRUE(TaskQuery::compile(QStringLiteral("-status:review"), kToday, cols, {}, true).matches(open));
}

// ─── APP-250: planning clauses ───

TEST(TaskQueryPlanning, ScheduledReadsLikeDue) {
  Task today = mk(QStringLiteral("T"));
  today.scheduledAt = QDateTime(kToday, QTime(10, 0));
  Task later = mk(QStringLiteral("L"));
  later.scheduledAt = QDateTime(kToday.addDays(10), QTime(0, 0));
  const Task none = mk(QStringLiteral("N"));
  EXPECT_TRUE(q(QStringLiteral("scheduled:today")).matches(today));
  EXPECT_FALSE(q(QStringLiteral("scheduled:today")).matches(later));
  EXPECT_TRUE(q(QStringLiteral("scheduled:none")).matches(none));
  EXPECT_FALSE(q(QStringLiteral("scheduled:none")).matches(today));
  EXPECT_TRUE(q(QStringLiteral("scheduled:>3d")).matches(later));
  EXPECT_FALSE(q(QStringLiteral("scheduled:>3d")).matches(none));
  EXPECT_TRUE(q(QStringLiteral("-scheduled:none")).matches(later));
  EXPECT_TRUE(q(QStringLiteral("scheduled:banana")).unknownClauses().contains(QStringLiteral("scheduled:banana")));
}

TEST(TaskQueryPlanning, EstimateComparesMinutesAndNoneIsItsOwnThing) {
  Task small = mk(QStringLiteral("S"));
  small.estimateMinutes = 20;
  Task big = mk(QStringLiteral("B"));
  big.estimateMinutes = 150;
  const Task none = mk(QStringLiteral("N"));
  EXPECT_TRUE(q(QStringLiteral("estimate:<30m")).matches(small));
  EXPECT_FALSE(q(QStringLiteral("estimate:<30m")).matches(none));  // no estimate is not "small"
  EXPECT_TRUE(q(QStringLiteral("estimate:>2h")).matches(big));
  EXPECT_TRUE(q(QStringLiteral("estimate:>1.5ч")).matches(big));
  EXPECT_TRUE(q(QStringLiteral("estimate:20")).matches(small));
  EXPECT_TRUE(q(QStringLiteral("estimate:none")).matches(none));
  EXPECT_FALSE(q(QStringLiteral("estimate:none")).matches(small));
  EXPECT_FALSE(q(QStringLiteral("estimate:lots")).unknownClauses().isEmpty());
}

TEST(TaskQueryPlanning, SomedayUnscheduledAndBranch) {
  Task parked = mk(QStringLiteral("P"));
  parked.someday = true;
  Task open = mk(QStringLiteral("O"));
  open.branch = QStringLiteral("fix/login-rate-limit");
  Task planned = mk(QStringLiteral("D"));
  planned.scheduledAt = QDateTime(kToday, QTime(9, 0));
  const Task done = mk(QStringLiteral("X"), QStringLiteral("done"));
  EXPECT_TRUE(q(QStringLiteral("is:someday")).matches(parked));
  EXPECT_FALSE(q(QStringLiteral("is:someday")).matches(open));
  EXPECT_TRUE(q(QStringLiteral("is:unscheduled")).matches(open));
  EXPECT_FALSE(q(QStringLiteral("is:unscheduled")).matches(parked));
  EXPECT_FALSE(q(QStringLiteral("is:unscheduled")).matches(planned));
  EXPECT_FALSE(q(QStringLiteral("is:unscheduled")).matches(done));
  EXPECT_TRUE(q(QStringLiteral("branch:login")).matches(open));
  EXPECT_FALSE(q(QStringLiteral("branch:login")).matches(parked));
  EXPECT_TRUE(q(QStringLiteral("branch:none")).matches(parked));
  EXPECT_TRUE(q(QStringLiteral("is:someday OR branch:login")).matches(open));
}

TEST(TaskQueryPlanning, UndatedMatchesTodaysCountWithoutChangingThePlan) {
  Task item = mk(QStringLiteral("R"));
  item.local.remindAt = QDateTime(kToday, QTime(13, 30));
  EXPECT_TRUE(q(QStringLiteral("is:undated")).matches(item));
  item.local.reminder = true;
  EXPECT_FALSE(q(QStringLiteral("is:undated")).matches(item));
  EXPECT_TRUE(q(QStringLiteral("is:unscheduled")).matches(item));
  item.local.remindAt = {};
  EXPECT_FALSE(q(QStringLiteral("is:undated")).matches(item));
}

TEST(TaskQueryPlanning, BlockedNeedsAnOpenBlocker) {
  Task blocker = mk(QStringLiteral("A"));
  blocker.links = {TaskLink{QStringLiteral("blocks"), QStringLiteral("B")}};
  const Task blocked = mk(QStringLiteral("B"));
  Task doneBlocker = mk(QStringLiteral("C"), QStringLiteral("done"));
  doneBlocker.links = {TaskLink{QStringLiteral("blocks"), QStringLiteral("D")}};
  const Task freed = mk(QStringLiteral("D"));
  const QVector<Task> all{blocker, blocked, doneBlocker, freed};
  TaskQuery query = q(QStringLiteral("is:blocked"));
  ASSERT_TRUE(query.usesBlocked());
  query.setBlockedIds(heap::query::openlyBlockedIds(all, [](const Task& t) {
    return t.status == QStringLiteral("done");
  }));
  EXPECT_TRUE(query.matches(blocked));
  EXPECT_FALSE(query.matches(freed));
  EXPECT_FALSE(query.matches(blocker));
  EXPECT_FALSE(q(QStringLiteral("status:todo")).usesBlocked());
}

TEST(TaskQueryPlanning, MyTagsAndMyLayer) {
  Task t = mk(QStringLiteral("T"));
  t.local.tags = {LocalTag{QStringLiteral("after-release"), QString()}};
  t.local.notes = QStringLiteral("tried a smaller pool");
  const Task plain = mk(QStringLiteral("P"));
  EXPECT_TRUE(q(QStringLiteral("#after-release")).matches(t));
  EXPECT_FALSE(q(QStringLiteral("#after-release")).matches(plain));
  EXPECT_TRUE(q(QStringLiteral("has:notes")).matches(t));
  EXPECT_FALSE(q(QStringLiteral("has:draft")).matches(t));
  t.local.commentDraft = QStringLiteral("LGTM");
  EXPECT_TRUE(q(QStringLiteral("has:draft")).matches(t));
  t.local.commentDraft.clear();
  t.local.trackerDrafts.insert("address", QJsonObject{{"value", ""}});
  EXPECT_TRUE(q(QStringLiteral("has:draft")).matches(t));
  t.local.trackerDrafts = {};
  t.local.reviewDrafts.insert("hiddenaddress", QJsonObject{{"head", "abcde"}, {"body", "reviewmarker"}});
  EXPECT_TRUE(q(QStringLiteral("has:draft")).matches(t));
  EXPECT_TRUE(q(QStringLiteral("reviewmarker OR nothinghere")).matches(t));
  EXPECT_FALSE(q(QStringLiteral("hiddenaddress OR abcde")).matches(t));
  t.local.reviewDrafts = {};
  t.local.issueDrafts.insert("site", QJsonObject{{"values", QJsonObject{{"customfield_10", "prioritymarker"}}}});
  EXPECT_TRUE(q(QStringLiteral("has:draft")).matches(t));
  EXPECT_TRUE(q(QStringLiteral("prioritymarker OR nothinghere")).matches(t));
  EXPECT_TRUE(q(QStringLiteral("has:nothing")).unknownClauses().contains(QStringLiteral("has:nothing")));
  for(const char* f : {"scheduled", "estimate", "branch", "has"}) {
    EXPECT_TRUE(heap::query::queryFields().contains(QLatin1String(f))) << f;
  }
}

// ─── Done is a kind of column (IDIOT-TASKS-10) ───

TEST(TaskQuery, AUserDoneKindColumnIsDoneForIsOpenIsDoneAndOverdue) {
  const QVariantList statuses{
      QVariantMap{{"id", "todo"}, {"name", "To Do"}, {"category", "todo"}},
      QVariantMap{{"id", "shipped"}, {"name", "Shipped"}, {"category", "done"}},
  };
  Task shipped = mk(QStringLiteral("S"), QStringLiteral("shipped"));
  shipped.dueAt = QDateTime(kToday.addDays(-3), QTime(12, 0));
  Task open = mk(QStringLiteral("O"), QStringLiteral("todo"));
  open.dueAt = QDateTime(kToday.addDays(-3), QTime(12, 0));

  const TaskQuery isOpen = TaskQuery::compile(QStringLiteral("is:open"), kToday, statuses);
  EXPECT_FALSE(isOpen.matches(shipped));
  EXPECT_TRUE(isOpen.matches(open));
  const TaskQuery isDone = TaskQuery::compile(QStringLiteral("is:done"), kToday, statuses);
  EXPECT_TRUE(isDone.matches(shipped));
  EXPECT_FALSE(isDone.matches(open));
  const TaskQuery overdue = TaskQuery::compile(QStringLiteral("is:overdue"), kToday, statuses);
  EXPECT_FALSE(overdue.matches(shipped));
  EXPECT_TRUE(overdue.matches(open));
  const TaskQuery dl = TaskQuery::compile(QStringLiteral("deadline:overdue"), kToday, statuses);
  EXPECT_FALSE(dl.matches(shipped));
}

TEST(TaskQuery, TheDoneIdGivenAnotherStageIsNotDone) {
  const QVariantList statuses{QVariantMap{{"id", "done"}, {"name", "Done?"}, {"category", "review"}}};
  const TaskQuery isDone = TaskQuery::compile(QStringLiteral("is:done"), kToday, statuses);
  EXPECT_FALSE(isDone.matches(mk(QStringLiteral("D"), QStringLiteral("done"))));
  // With no board at all "done" still reads as done.
  EXPECT_TRUE(q(QStringLiteral("is:done")).matches(mk(QStringLiteral("D"), QStringLiteral("done"))));
}

TEST(TaskQuery, IsArchivedAsksForTheArchivedCards) {
  EXPECT_TRUE(q(QStringLiteral("is:archived")).asksArchived());
  EXPECT_FALSE(q(QStringLiteral("-is:archived")).asksArchived());
  EXPECT_FALSE(q(QStringLiteral("is:open")).asksArchived());
}

// ─── 0.9 acceptance (APP-221, batch B4) ───

TEST(TaskQuery, TwoPrioritiesMeanEither) {
  // A1-25 / A3-12: a task has one priority, so "p0 p1" can only mean either.
  // "з0,з1" is the list typed in the Russian layout (A4-21).
  for(const QString& text : {QStringLiteral("p0 p1"),
                             QStringLiteral("p0,p1"),
                             QStringLiteral("priority:p0 priority:p1"),
                             QString::fromUtf8("з0,з1"),
                             QString::fromUtf8("p0,з1")}) {
    const TaskQuery query = q(text);
    EXPECT_TRUE(query.isQuery()) << text.toStdString();
    EXPECT_TRUE(query.matches(mk(QStringLiteral("A"), QStringLiteral("todo"), QStringLiteral("P0")))) << text.toStdString();
    EXPECT_TRUE(query.matches(mk(QStringLiteral("B"), QStringLiteral("todo"), QStringLiteral("P1")))) << text.toStdString();
    EXPECT_FALSE(query.matches(mk(QStringLiteral("C"), QStringLiteral("todo"), QStringLiteral("P2")))) << text.toStdString();
    EXPECT_TRUE(query.unknownClauses().isEmpty()) << text.toStdString();
  }
  // A negated priority still narrows.
  EXPECT_FALSE(q(QStringLiteral("p0 -p0")).matches(mk(QStringLiteral("A"), QStringLiteral("todo"), QStringLiteral("P0"))));
}

TEST(TaskQuery, TwoStatusesMeanEither) {
  const QVariantList statuses{QVariantMap{{"id", "todo"}, {"name", "To Do"}}, QVariantMap{{"id", "prog"}, {"name", "In Progress"}}};
  const TaskQuery query = TaskQuery::compile(QStringLiteral("status:todo status:prog"), kToday, statuses);
  EXPECT_TRUE(query.matches(mk(QStringLiteral("A"), QStringLiteral("todo"))));
  EXPECT_TRUE(query.matches(mk(QStringLiteral("B"), QStringLiteral("prog"))));
}

TEST(TaskQuery, NoPriorityAndTrackerCards) {
  // A1-26: priority:none, has:priority, is:tracker / is:local, source:jira.
  const Task none = mk(QStringLiteral("N"), QStringLiteral("todo"), QString());
  const Task rated = mk(QStringLiteral("R"), QStringLiteral("todo"), QStringLiteral("P1"));
  Task jira = mk(QStringLiteral("J"));
  jira.externalId = QStringLiteral("PLAT-1");
  jira.externalProvider = QStringLiteral("jira");
  EXPECT_TRUE(q(QStringLiteral("priority:none")).matches(none));
  EXPECT_FALSE(q(QStringLiteral("priority:none")).matches(rated));
  EXPECT_TRUE(q(QStringLiteral("priority:none")).unknownClauses().isEmpty());
  EXPECT_TRUE(q(QStringLiteral("has:priority")).matches(rated));
  EXPECT_FALSE(q(QStringLiteral("has:priority")).matches(none));
  EXPECT_TRUE(q(QStringLiteral("is:tracker")).matches(jira));
  EXPECT_FALSE(q(QStringLiteral("is:tracker")).matches(none));
  EXPECT_TRUE(q(QStringLiteral("is:local")).matches(none));
  EXPECT_TRUE(q(QStringLiteral("source:jira")).matches(jira));
  EXPECT_FALSE(q(QStringLiteral("source:github")).matches(jira));
  EXPECT_TRUE(q(QStringLiteral("is:tracker")).unknownClauses().isEmpty());
}

TEST(TaskQuery, YoReadsAsYe) {
  // A3-11: «отчете» finds «отчёт».
  EXPECT_EQ(q(QString::fromUtf8("ошибка в отчёте")).freeText(), QString::fromUtf8("ошибка в отчете"));
  EXPECT_EQ(heap::query::foldSearch(QString::fromUtf8("Ёлка")), QString::fromUtf8("елка"));
  EXPECT_TRUE(TaskModel::searchTextOf(mk(QString::fromUtf8("Отчёт"))).contains(QString::fromUtf8("отчет")));
}

TEST(TaskQuery, AWholeKeyIsMatchedAsAKey) {
  // A3-23: SD-105 is not SD-1050.
  EXPECT_TRUE(heap::query::textMatches(QStringLiteral("sd-105 title"), QStringLiteral("sd-105")));
  EXPECT_TRUE(heap::query::textMatches(QStringLiteral("x sd-105"), QStringLiteral("sd-105")));
  EXPECT_FALSE(heap::query::textMatches(QStringLiteral("sd-1050 title"), QStringLiteral("sd-105")));
  EXPECT_TRUE(heap::query::textMatches(QStringLiteral("sd-1050 sd-105"), QStringLiteral("sd-105")));
  // Ordinary words still match inside words.
  EXPECT_TRUE(heap::query::textMatches(QStringLiteral("deployment"), QStringLiteral("deploy")));
}

TEST(TaskQuery, AProfileClauseIsReportedNotSwallowed) {
  // A3-13: profile: cannot narrow one profile's board; it says so.
  EXPECT_EQ(q(QStringLiteral("profile:Globex")).unknownClauses(), QStringList{QStringLiteral("profile:Globex")});
}
