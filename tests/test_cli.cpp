// The command line (APP-173): verb detection, argument parsing, the wire
// format to a running window, `heap now`'s resolution order and the read-only
// answers — all pure — plus `add` and `done` through a headless AppController
// into a temporary data dir, read back from the state.json it saved.
//
// Runs under a plain QCoreApplication, as `heap add` does: the headless
// controller must not need a GUI application.

#include "AppController.h"
#include "Models.h"
#include "StateSerializer.h"

#include "cli/CliCore.h"
#include "cli/CliExecutor.h"
#include "cli/CliQuery.h"
#include "cli/VerbScan.h"
#include "git/BranchTaskResolve.h"
#include "platform/Paths.h"
#include "storage/Attachments.h"
#include "sync/SyncSerializer.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QTimeZone>

#include <gtest/gtest.h>

#include <cstdio>
#include <string_view>
#include <vector>

using namespace heap::cli;

namespace {

Invocation classifyArgs(std::initializer_list<std::string_view> args) {
  const std::vector<std::string_view> v(args);
  return classify<char>(v);
}

Task mkTask(const QString& id, const QString& title, const QString& status = QStringLiteral("todo")) {
  Task t;
  t.id = id;
  t.title = title;
  t.status = status;
  t.priority = QStringLiteral("P2");
  return t;
}

QVariantList columns() {
  QVariantList out;
  for(const auto& [id, name] : {std::pair{"todo", "To Do"}, {"prog", "In Progress"}, {"review", "Review"}, {"done", "Done"}}) {
    out.append(QVariantMap{{QStringLiteral("id"), QString::fromLatin1(id)}, {QStringLiteral("name"), QString::fromLatin1(name)}});
  }
  return out;
}

Snapshot twoProfiles() {
  Snapshot s;
  s.activeProfileId = QStringLiteral("work");
  s.idPrefix = QStringLiteral("APP");
  s.profiles.append({QStringLiteral("work"), QStringLiteral("Work"), {mkTask("APP-1", "login"), mkTask("APP-2", "search")}, columns()});
  s.profiles.append({QStringLiteral("home"), QStringLiteral("Home"), {mkTask("HOME-1", "taxes")}, columns()});
  return s;
}

QString dataFile() {
  return QDir(heap::paths::dataDir()).filePath(QStringLiteral("state.json"));
}

Snapshot reload() {
  QFile f(dataFile());
  EXPECT_TRUE(f.open(QIODevice::ReadOnly));
  const std::optional<Snapshot> s = snapshotFromState(QJsonDocument::fromJson(f.readAll()).object());
  EXPECT_TRUE(s.has_value());
  return s.value_or(Snapshot{});
}

}  // namespace

// ── Verb detection (before any Qt object exists) ──────────────────────────

TEST(CliVerbScan, FirstPositionalDecides) {
  EXPECT_EQ(classifyArgs({"add", "fix login"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"now"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"--data-dir", "C:/x", "list"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"--json", "today"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"--help"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"-v"}), Invocation::Command);
}

TEST(CliVerbScan, TheConsoleShimAndTheParserShareEveryCommand) {
  for(const auto& item : kVerbNames) {
    EXPECT_EQ(classifyArgs({"--view", "board", item.name}), Invocation::Command) << item.name;
    EXPECT_EQ(verbName(item.verb), QString::fromLatin1(item.name));
  }
  const std::vector<std::wstring_view> args{L"--profile", L"add", L"--page", L"3", L"seen", L"disk full"};
  EXPECT_EQ(classify<wchar_t>(args), Invocation::Command);
  EXPECT_EQ(classifyArgs({"--open-task", "log", "--open-task-profile", "seen"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--view=board", "extra"}), Invocation::Window);
  EXPECT_TRUE(helpText().contains(QStringLiteral("tabless --capture")));
}

TEST(CliVerbScan, WindowOptionsNeverChangeDataWhenMixedWithACommand) {
  EXPECT_TRUE(parseArgs({"--capture", "--help"}).ok);
  EXPECT_TRUE(parseArgs({"--view", "board", "--help"}).ok);
  EXPECT_FALSE(parseArgs({"--capture", "add", "text"}).ok);
  EXPECT_FALSE(parseArgs({"done", "APP-1", "--minimized"}).ok);
  EXPECT_FALSE(parseArgs({"--data-dir", "one", "--data-dir", "two", "log", "text"}).ok);
  EXPECT_FALSE(parseArgs({"note", "--stdin", "--title", "first", "--title", "other"}).ok);
  EXPECT_FALSE(parseArgs({"focus", "start", "  "}).ok);
}

TEST(CliVerbScan, WindowLaunchesStayWindowLaunches) {
  EXPECT_EQ(classifyArgs({}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--view", "board"}), Invocation::Window);
  // A notification click hands the window its URI.
  EXPECT_EQ(classifyArgs({"tabless://notify?task=TASK-1"}), Invocation::Window);
  // An option's value is never the verb: a data dir called "add".
  EXPECT_EQ(classifyArgs({"--data-dir", "add"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"-platform", "now"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--", "add"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--smoke"}), Invocation::Window);
}

// A typo is not a window launch: `tabless tody` printed nothing, exited 0 and
// opened the window (A3-17, A4-18).
TEST(CliVerbScan, AnyOtherWordIsAnUnknownCommand) {
  EXPECT_EQ(classifyArgs({"frobnicate"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"tody"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"board"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"--data-dir", "C:/x", "frobnicate"}), Invocation::Command);
  const ParsedArgs p = parseArgs({QStringLiteral("frobnicate")});
  EXPECT_FALSE(p.ok);
  EXPECT_EQ(p.error, QStringLiteral("unknown command"));
}

// A stray word after a window option, or a path, is the window launch's own
// mistake: the window refuses it as an unexpected argument instead of the
// command line reporting "Unknown option 'view'".
TEST(CliVerbScan, StrayWordAfterAWindowOptionStaysTheWindows) {
  EXPECT_EQ(classifyArgs({"--view", "board", "extra"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--capture", "extra"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--minimized", "extra"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--data-dir", "C:/x", "C:/tmp/dd"}), Invocation::Window);
  EXPECT_EQ(classifyArgs({"--view", "board", "add"}), Invocation::Command);
}

TEST(CliVerbScan, VersionIsAVerb) {
  EXPECT_EQ(classifyArgs({"version"}), Invocation::Command);
  const ParsedArgs p = parseArgs({QStringLiteral("version")});
  EXPECT_TRUE(p.ok) << p.error.toStdString();
  EXPECT_EQ(p.request.verb, Verb::Version);
}

// ── Arguments ─────────────────────────────────────────────────────────────

TEST(CliArgs, AddJoinsTheWordsOfTheText) {
  const ParsedArgs p =
      parseArgs({QStringLiteral("add"), QStringLiteral("fix"), QStringLiteral("login tomorrow"), QStringLiteral("--json")});
  ASSERT_TRUE(p.ok) << qPrintable(p.error);
  EXPECT_EQ(p.request.verb, Verb::Add);
  EXPECT_EQ(p.request.text, QStringLiteral("fix login tomorrow"));
  EXPECT_TRUE(p.request.json);
}

TEST(CliArgs, OptionsAnywhereAndDataDir) {
  const ParsedArgs p = parseArgs({QStringLiteral("--data-dir"),
                                  QStringLiteral("D:/p"),
                                  QStringLiteral("list"),
                                  QStringLiteral("--status"),
                                  QStringLiteral("In Progress"),
                                  QStringLiteral("--profile"),
                                  QStringLiteral("Work")});
  ASSERT_TRUE(p.ok) << qPrintable(p.error);
  EXPECT_EQ(p.request.verb, Verb::List);
  EXPECT_EQ(p.request.status, QStringLiteral("In Progress"));
  EXPECT_EQ(p.request.profile, QStringLiteral("Work"));
  EXPECT_TRUE(p.dataDirSet);
  EXPECT_EQ(p.dataDir, QStringLiteral("D:/p"));
}

TEST(CliArgs, NowTakesFormat) {
  const ParsedArgs p = parseArgs({QStringLiteral("now"), QStringLiteral("--format"), QStringLiteral("{id}")});
  ASSERT_TRUE(p.ok);
  EXPECT_EQ(p.request.verb, Verb::Now);
  EXPECT_EQ(p.request.format, QStringLiteral("{id}"));
}

TEST(CliArgs, DoneAndOpenTakeExactlyOneId) {
  const ParsedArgs p = parseArgs({QStringLiteral("done"), QStringLiteral("APP-12")});
  ASSERT_TRUE(p.ok);
  EXPECT_EQ(p.request.verb, Verb::Done);
  EXPECT_EQ(p.request.taskId, QStringLiteral("APP-12"));
  EXPECT_FALSE(parseArgs({QStringLiteral("done")}).ok);
  EXPECT_FALSE(parseArgs({QStringLiteral("open"), QStringLiteral("A-1"), QStringLiteral("A-2")}).ok);
}

TEST(CliArgs, RefusesWhatACommandDoesNotUse) {
  EXPECT_FALSE(parseArgs({QStringLiteral("add")}).ok);  // no text
  EXPECT_FALSE(parseArgs({QStringLiteral("now"), QStringLiteral("--status"), QStringLiteral("x")}).ok);
  EXPECT_FALSE(parseArgs({QStringLiteral("now"), QStringLiteral("extra")}).ok);
  EXPECT_FALSE(parseArgs({QStringLiteral("today"), QStringLiteral("--status"), QStringLiteral("x")}).ok);
  EXPECT_FALSE(parseArgs({QStringLiteral("list"), QStringLiteral("--stauts"), QStringLiteral("x")}).ok);
  EXPECT_FALSE(parseArgs({QStringLiteral("frobnicate")}).ok);
  EXPECT_FALSE(parseArgs({QStringLiteral("list"), QStringLiteral("--data-dir"), QString()}).ok);
}

TEST(CliArgs, InvalidInputDoesNotBecomeADiagnostic) {
  const QString marker = QStringLiteral("private-probe");
  const QString email = marker + QStringLiteral("@example.invalid");
  const QString url = QStringLiteral("https://example.invalid/") + marker;
  for(const QStringList& args : {QStringList{email},
                                 QStringList{"list", QStringLiteral("--") + marker},
                                 QStringList{"today", url},
                                 QStringList{"done", "APP-1", email},
                                 QStringList{"someday", "APP-1", email},
                                 QStringList{"est", "APP-1", email},
                                 QStringList{"timer", url},
                                 QStringList{"focus", url},
                                 QStringList{"focus", "start", "APP-1", url}}) {
    const auto parsed = parseArgs(args);
    EXPECT_FALSE(parsed.ok);
    EXPECT_FALSE(parsed.error.isEmpty());
    EXPECT_FALSE(parsed.error.contains(marker));
  }
}

TEST(CliArgs, HelpAndVersion) {
  EXPECT_EQ(parseArgs({QStringLiteral("help")}).request.verb, Verb::Help);
  EXPECT_EQ(parseArgs({QStringLiteral("--help")}).request.verb, Verb::Help);
  EXPECT_EQ(parseArgs({QStringLiteral("add"), QStringLiteral("--help")}).request.verb, Verb::Help);
  EXPECT_EQ(parseArgs({QStringLiteral("--version")}).request.verb, Verb::Version);
  EXPECT_TRUE(helpText().contains(QStringLiteral("now [--json]")));
}

// ── Wire format ───────────────────────────────────────────────────────────

TEST(CliIpc, RequestRoundTripsOnOneLine) {
  Request r;
  r.verb = Verb::Add;
  r.text = QStringLiteral("отчёт\nв пятницу \"p1\"");
  r.profile = QStringLiteral("Work");
  r.json = true;
  r.branch = QStringLiteral("feature/APP-1-x");
  const QByteArray line = encodeRequest(r);
  EXPECT_FALSE(line.contains('\n'));
  EXPECT_TRUE(line.startsWith('{'));
  const std::optional<Request> back = decodeRequest(line);
  ASSERT_TRUE(back.has_value());
  const Request b = back.value_or(Request{});
  EXPECT_EQ(b.verb, Verb::Add);
  EXPECT_EQ(b.text, r.text);
  EXPECT_EQ(b.profile, r.profile);
  EXPECT_EQ(b.branch, r.branch);
  EXPECT_EQ(b.worktree, r.worktree);
  EXPECT_TRUE(b.json);
}

TEST(CliIpc, ResponseRoundTrips) {
  const Response r{kExitNotFound, QStringLiteral("a\nb\n"), QStringLiteral("heap: no task 'X'\n")};
  const QByteArray line = encodeResponse(r);
  EXPECT_FALSE(line.contains('\n'));
  const std::optional<Response> back = decodeResponse(line);
  ASSERT_TRUE(back.has_value());
  const Response b = back.value_or(Response{});
  EXPECT_EQ(b.exitCode, kExitNotFound);
  EXPECT_EQ(b.out, r.out);
  EXPECT_EQ(b.err, r.err);
}

TEST(CliIpc, OlderMessagesAreNotRequests) {
  EXPECT_FALSE(decodeRequest("activate view=board").has_value());
  EXPECT_FALSE(decodeRequest("{\"verb\":\"add\"}").has_value());  // no protocol version
  EXPECT_FALSE(decodeRequest("{\"heap\":1,\"verb\":\"rm\"}").has_value());
  EXPECT_FALSE(decodeResponse("ok").has_value());  // a pre-APP-173 window
}

// ── `heap now` ────────────────────────────────────────────────────────────

TEST(CliNow, NothingCurrentIsNothing) {
  const NowResult r = resolveNow(twoProfiles(), QString());
  EXPECT_FALSE(r.ref.found());
  EXPECT_TRUE(r.source.isEmpty());
}

TEST(CliNow, BranchNamesTheTask) {
  const Snapshot s = twoProfiles();
  const NowResult r = resolveNow(s, QStringLiteral("feature/APP-2-search"));
  ASSERT_TRUE(r.ref.found());
  EXPECT_EQ(s.profiles.at(r.ref.profile).tasks.at(r.ref.task).id, QStringLiteral("APP-2"));
  EXPECT_EQ(r.source, QStringLiteral("branch"));
  EXPECT_FALSE(resolveNow(s, QStringLiteral("feature/APP-99-gone")).ref.found());
  EXPECT_FALSE(resolveNow(s, QStringLiteral("main")).ref.found());
}

TEST(CliNow, RunningTimerBeatsTheBranch) {
  Snapshot s = twoProfiles();
  s.profiles[0].tasks[0].timerStartedAt = QDateTime(QDate(2026, 10, 6), QTime(9, 0));
  const NowResult r = resolveNow(s, QStringLiteral("feature/APP-2-search"));
  ASSERT_TRUE(r.ref.found());
  EXPECT_EQ(s.profiles.at(r.ref.profile).tasks.at(r.ref.task).id, QStringLiteral("APP-1"));
  EXPECT_EQ(r.source, QStringLiteral("timer"));
}

TEST(CliNow, LatestTimerWinsAndArchivedNeverCounts) {
  Snapshot s = twoProfiles();
  s.profiles[0].tasks[0].timerStartedAt = QDateTime(QDate(2026, 10, 6), QTime(9, 0));
  s.profiles[0].tasks[1].timerStartedAt = QDateTime(QDate(2026, 10, 6), QTime(10, 0));
  NowResult r = resolveNow(s, QString());
  EXPECT_EQ(s.profiles.at(r.ref.profile).tasks.at(r.ref.task).id, QStringLiteral("APP-2"));
  s.profiles[0].tasks[1].archived = true;
  r = resolveNow(s, QString());
  EXPECT_EQ(s.profiles.at(r.ref.profile).tasks.at(r.ref.task).id, QStringLiteral("APP-1"));
}

TEST(CliNow, TimerInAnotherProfileStillCounts) {
  Snapshot s = twoProfiles();
  s.profiles[1].tasks[0].timerStartedAt = QDateTime(QDate(2026, 10, 6), QTime(9, 0));
  const NowResult r = resolveNow(s, QStringLiteral("feature/APP-2-search"));
  ASSERT_TRUE(r.ref.found());
  EXPECT_EQ(r.ref.profile, 1);
  EXPECT_EQ(r.source, QStringLiteral("timer"));
}

TEST(CliNow, ExplicitLocalKeySurvivesAChangeOfBranchPrefix) {
  auto s = twoProfiles();
  s.profiles[0].tasks.append(mkTask(QStringLiteral("OPS-92"), QStringLiteral("Restore payments")));
  const auto branch = QStringLiteral("hotfix/OPS-92-timeout");
  const auto now = resolveNow(s, branch);
  ASSERT_TRUE(now.ref.found());
  EXPECT_EQ(s.profiles.at(now.ref.profile).tasks.at(now.ref.task).id, QStringLiteral("OPS-92"));
  QString why;
  EXPECT_TRUE(resolveTaskArg(s, QStringLiteral("."), branch, &why).found());
  EXPECT_FALSE(resolveTaskArg(s, QStringLiteral("."), QStringLiteral("hotfix/OTHER-92-timeout"), &why).found());
}

TEST(CliNow, BranchResolvesAMirroredIssueByItsKey) {
  Snapshot s = twoProfiles();
  Task issue = mkTask(QStringLiteral("jira-LUX-7"), QStringLiteral("mirrored"));
  issue.externalId = QStringLiteral("LUX-7");
  issue.externalProvider = QStringLiteral("jira");
  s.profiles[0].tasks.append(issue);
  const NowResult r = resolveNow(s, QStringLiteral("LUX-7-fix"));
  ASSERT_TRUE(r.ref.found());
  EXPECT_EQ(s.profiles.at(r.ref.profile).tasks.at(r.ref.task).id, QStringLiteral("jira-LUX-7"));
}

TEST(CliNow, FormatFields) {
  const Snapshot s = twoProfiles();
  Task t = s.profiles.at(0).tasks.at(0);
  t.trackedSeconds = 3600;
  t.timerStartedAt = QDateTime(QDate(2026, 10, 6), QTime(9, 0));
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 5));
  EXPECT_EQ(formatNow(QString(), s.profiles.at(0), t, QStringLiteral("timer"), now), QStringLiteral("APP-1 login"));
  EXPECT_EQ(
      formatNow(
          QStringLiteral("[{id}|{status}|{priority}|{profile}|{source}|{elapsed}]"), s.profiles.at(0), t, QStringLiteral("timer"), now),
      QStringLiteral("[APP-1|To Do|P2|Work|timer|1h 05m]"));
  t.title = QStringLiteral("literal {id}");
  EXPECT_EQ(formatNow(QStringLiteral("{title}"), s.profiles.at(0), t, QString(), now), QStringLiteral("literal {id}"));
}

// ── list / today / lookup ─────────────────────────────────────────────────

TEST(CliQueries, ListIsBoardOrderWithoutArchived) {
  ProfileData p{QStringLiteral("w"), QStringLiteral("W"), {}, columns()};
  p.tasks = {
      mkTask("A-1", "done one", "done"), mkTask("A-2", "second", "todo"), mkTask("A-3", "first", "todo"), mkTask("A-4", "old", "todo")};
  p.tasks[1].rank = 2048;
  p.tasks[2].rank = 1024;
  p.tasks[3].archived = true;
  const QVector<int> rows = listTasks(p, QString());
  ASSERT_EQ(rows.size(), 3);
  EXPECT_EQ(p.tasks.at(rows[0]).id, QStringLiteral("A-3"));
  EXPECT_EQ(p.tasks.at(rows[1]).id, QStringLiteral("A-2"));
  EXPECT_EQ(p.tasks.at(rows[2]).id, QStringLiteral("A-1"));
  EXPECT_EQ(listTasks(p, QStringLiteral("done")).size(), 1);
  EXPECT_EQ(findStatus(p.statuses, QStringLiteral("in progress")), QStringLiteral("prog"));
}

TEST(CliQueries, TodayIsDoingOrScheduledOrDueToday) {
  const QDate today(2026, 10, 6);
  ProfileData p{QStringLiteral("w"), QStringLiteral("W"), {}, columns()};
  p.tasks = {mkTask("T-1", "doing", "prog"),
             mkTask("T-2", "due today", "todo"),
             mkTask("T-3", "tomorrow", "todo"),
             mkTask("T-4", "done today", "done"),
             mkTask("T-5", "someday", "todo"),
             mkTask("T-6", "scheduled", "review")};
  p.tasks[1].dueAt = QDateTime(today, QTime(17, 0));
  p.tasks[2].dueAt = QDateTime(today.addDays(1), QTime(0, 0));
  p.tasks[3].dueAt = QDateTime(today, QTime(0, 0));
  p.tasks[4].dueAt = QDateTime(today, QTime(0, 0));
  p.tasks[4].someday = true;
  p.tasks[5].scheduledAt = QDateTime(today, QTime(14, 0));
  QStringList ids;
  for(const int r : todayTasks(p, today)) {
    ids << p.tasks.at(r).id;
  }
  EXPECT_EQ(ids, (QStringList{QStringLiteral("T-2"), QStringLiteral("T-1"), QStringLiteral("T-6")}));
}

TEST(CliQueries, TodayUsesAllStagesAndTheSameLocalDayAsTheBoard) {
  const QDate today(2026, 9, 20);
  ProfileData p{"work", "Work", {}, {}};
  p.statuses = {QVariantMap{{"id", "qa"}, {"category", "done"}},
                QVariantMap{{"id", "shipped"}, {"category", "done"}},
                QVariantMap{{"id", "doing"}, {"category", "prog"}},
                QVariantMap{{"id", "done"}, {"category", "todo"}}};
  p.tasks = {mkTask("A", "Checked", "qa"),
             mkTask("B", "Shipped", "shipped"),
             mkTask("C", "In progress", "doing"),
             mkTask("D", "Reassigned", "done"),
             mkTask("E", "Today", "done")};
  for(const int i : {0, 1, 3}) {
    p.tasks[i].dueAt = today.addDays(-1).startOfDay();
  }
  p.tasks[4].dueHasTime = true;
  for(const auto offset : {-12, 14}) {
    p.tasks[4].dueAt = QDateTime(today, offset < 0 ? QTime(0, 5) : QTime(23, 55)).toTimeZone(QTimeZone(offset * 3600));
    EXPECT_EQ(overdueTasks(p, today), QVector<int>{3});
    EXPECT_EQ(todayTasks(p, today), (QVector<int>{2, 4}));
  }
  // The last column still holds open work when there is no Done stage.
  p.statuses = {QVariantMap{{"id", "doing"}, {"category", "prog"}}};
  p.tasks = {mkTask("F", "Work", "doing")};
  EXPECT_EQ(todayTasks(p, today), QVector<int>{0});
  p.tasks[0].dueAt = today.addDays(-1).startOfDay();
  EXPECT_EQ(overdueTasks(p, today), QVector<int>{0});
}

TEST(CliQueries, TaskAddressesIncludeRepositoryAndTheEntireTrackerContext) {
  Task issue;
  issue.id = QStringLiteral("gl-a-42");
  issue.externalId = QStringLiteral("42");
  issue.externalProvider = QStringLiteral("gitlab");
  issue.externalMeta.project = QStringLiteral("another/api");
  issue.externalUrl = QStringLiteral("https://forge.invalid:8443/dev/another/api/-/issues/42");
  EXPECT_TRUE(matchesTaskAddress(issue, QStringLiteral("#42")));
  EXPECT_TRUE(matchesTaskAddress(issue, QStringLiteral("42")));
  issue.externalMeta.crossProject = true;
  EXPECT_TRUE(matchesTaskAddress(issue, QStringLiteral("another/api#42")));
  EXPECT_TRUE(matchesTaskAddress(issue, QStringLiteral("api#42")));
  EXPECT_FALSE(matchesTaskAddress(issue, QStringLiteral("other/api#42")));
  EXPECT_TRUE(matchesTaskAddress(issue, issue.externalUrl + QStringLiteral("/?tag=1#notes")));
  EXPECT_FALSE(matchesTaskAddress(issue, QStringLiteral("https://forge.invalid/dev/another/api/-/issues/42")));
  EXPECT_FALSE(matchesTaskAddress(issue, QStringLiteral("https://forge.invalid:8443/other/another/api/-/issues/42")));
  EXPECT_FALSE(matchesTaskAddress(issue, QStringLiteral("https://second.invalid:8443/dev/another/api/-/issues/42")));
  EXPECT_FALSE(matchesTaskAddress(issue, QStringLiteral("http://forge.invalid:8443/dev/another/api/-/issues/42")));
}

TEST(CliQueries, RepeatedFullIdsAndTrackerKeysNeedAnExplicitTarget) {
  auto s = twoProfiles();
  s.profiles[1].tasks.append(mkTask("APP-1", "other profile"));
  QString why;
  EXPECT_FALSE(resolveTaskArg(s, "APP-1", {}, &why).found());
  EXPECT_TRUE(why.contains("--profile <id> id:<local-id>"));
  EXPECT_TRUE(why.contains("list --profile <id> --json"));
  EXPECT_FALSE(why.contains("APP-1"));
  EXPECT_FALSE(why.contains("work"));
  EXPECT_FALSE(why.contains("home"));
  EXPECT_EQ(resolveTaskArg(s, "APP-1", {}, &why, "Home").profile, 1);
  EXPECT_FALSE(resolveTaskArg(s, "APP-2", {}, &why, "Home").found());
  EXPECT_FALSE(resolveTaskArg(s, "APP-1", {}, &why, "missing").found());
  for(const QString& group : {QStringLiteral("one"), QStringLiteral("two")}) {
    Task issue = mkTask(group, group);
    issue.externalId = QStringLiteral("42");
    issue.externalProvider = QStringLiteral("github");
    issue.externalMeta.project = group + QStringLiteral("/api");
    issue.externalMeta.crossProject = true;
    s.profiles[0].tasks.append(issue);
  }
  EXPECT_FALSE(resolveTaskArg(s, "api#42", {}, &why, "Work").found());
  EXPECT_FALSE(why.contains("api#42"));
  EXPECT_FALSE(why.contains("id:one"));
  EXPECT_EQ(resolveTaskArg(s, "two/api#42", {}, &why).task, 3);
  EXPECT_EQ(resolveTaskArg(s, "id:one", {}, &why, "Work").task, 2);
  EXPECT_FALSE(parseArgs({"done", "APP-1", "--profile", " "}).ok);
  EXPECT_FALSE(parseArgs({"done", "APP-1", "--profile", "Work", "--profile", "Home"}).ok);
  EXPECT_FALSE(parseArgs({"done", ""}).ok);
}

TEST(CliQueries, LookupFailuresOmitNamesKeysAndArguments) {
  auto s = twoProfiles();
  s.profiles[0].name = "private-workspace";
  const auto now = QDateTime::currentDateTime();
  Request request;
  request.verb = Verb::List;
  request.json = true;
  request.status = "private-column";
  auto result = answer(s, request, now);
  EXPECT_EQ(result.exitCode, kExitNotFound);
  EXPECT_TRUE(result.err.contains("--status"));
  EXPECT_FALSE((result.err + result.out).contains("private-"));
  request.profile = "private-profile";
  result = answer(s, request, now);
  EXPECT_EQ(result.exitCode, kExitNotFound);
  EXPECT_TRUE(result.err.contains("--profile"));
  EXPECT_FALSE((result.err + result.out).contains("private-"));
  QString reason;
  EXPECT_FALSE(resolveTaskArg(s, "https://private-project.invalid/42", {}, &reason).found());
  EXPECT_TRUE(reason.contains("list --json"));
  EXPECT_FALSE(reason.contains("private-project"));
}

TEST(CliQueries, FindTaskPrefersExactThenAnyCaseThenKey) {
  const Snapshot s = twoProfiles();
  EXPECT_EQ(findTask(s, QStringLiteral("app-1"), 0).task, 0);
  const TaskRef home = findTask(s, QStringLiteral("HOME-1"), 0);
  EXPECT_EQ(home.profile, 1);
  EXPECT_FALSE(findTask(s, QStringLiteral("NOPE-1"), 0).found());
  EXPECT_EQ(findProfile(s, QStringLiteral("home")), 1);
  EXPECT_EQ(findProfile(s, QString()), 0);
  EXPECT_EQ(findProfile(s, QStringLiteral("nope")), -1);
}

TEST(CliQueries, AnswerReportsMissingThingsAsNotFound) {
  const Snapshot s = twoProfiles();
  Request r;
  r.verb = Verb::List;
  r.profile = QStringLiteral("nope");
  EXPECT_EQ(answer(s, r, QDateTime::currentDateTime()).exitCode, kExitNotFound);
  r.profile.clear();
  r.status = QStringLiteral("nope");
  EXPECT_EQ(answer(s, r, QDateTime::currentDateTime()).exitCode, kExitNotFound);
  r.status.clear();
  r.json = true;
  const Response ok = answer(s, r, QDateTime::currentDateTime());
  EXPECT_EQ(ok.exitCode, kExitOk);
  EXPECT_EQ(QJsonDocument::fromJson(ok.out.toUtf8()).array().size(), 2);
  Request now;
  now.verb = Verb::Now;
  EXPECT_EQ(answer(s, now, QDateTime::currentDateTime()).out, QString());  // silent for a prompt
}

TEST(CliSnapshot, ReadsProfilesActiveAndPrefix) {
  Profile a;
  a.id = QStringLiteral("a");
  a.name = QStringLiteral("A");
  a.tasks = {mkTask(QStringLiteral("X-1"), QStringLiteral("one"))};
  QJsonObject root;
  root.insert(QStringLiteral("schemaVersion"), heap::state::kSchemaVersion);
  root.insert(QStringLiteral("profiles"), QJsonArray{heap::state::profileToJson(a)});
  root.insert(QStringLiteral("activeProfileId"), QStringLiteral("gone"));
  root.insert(QStringLiteral("settings"),
              QJsonObject{{QStringLiteral("app"),
                           QJsonObject{{QStringLiteral("tasks"), QJsonObject{{QStringLiteral("idPrefix"), QStringLiteral("x")}}}}}});
  const std::optional<Snapshot> s = snapshotFromState(root);
  ASSERT_TRUE(s.has_value());
  const Snapshot snap = s.value_or(Snapshot{});
  EXPECT_EQ(snap.activeProfileId, QStringLiteral("a"));  // a dangling id falls back to the first
  EXPECT_EQ(snap.idPrefix, QStringLiteral("X"));
  ASSERT_EQ(snap.profiles.size(), 1);
  EXPECT_EQ(snap.profiles.at(0).tasks.at(0).id, QStringLiteral("X-1"));

  QString error;
  EXPECT_FALSE(snapshotFromState(QJsonObject{{QStringLiteral("tasks"), QJsonArray{}}}, &error).has_value());
  EXPECT_FALSE(error.isEmpty());
}

TEST(CliBranch, DotAndNowRespectPerTreeChoicesAndDoNotFollowStaleBindings) {
  auto s = twoProfiles();
  const QString branch = QStringLiteral("feature/APP-1-multi");
  const QTemporaryDir root;
  ASSERT_TRUE(root.isValid());
  const QString treeA = root.filePath(QStringLiteral("a"));
  const QString treeB = root.filePath(QStringLiteral("b"));
  auto& tasks = s.profiles.first().tasks;
  QSettings links(heap::paths::dataDir() + QStringLiteral("/git-worktrees.ini"), QSettings::IniFormat);
  const auto bind = [&](Task& task, const QString& tree) {
    task.branch = branch;
    links.setValue(heap::git::worktreeForTaskKey("work", task.id, branch), tree);
    links.setValue(heap::git::worktreeLinkKey("work", tree, branch), QStringList{task.id, heap::git::worktreeTicketFingerprint(task)});
    links.sync();
  };
  bind(tasks[1], treeA);
  bind(tasks[0], treeB);
  ASSERT_EQ(links.status(), QSettings::NoError);
  EXPECT_EQ(resolveNow(s, branch, "work", treeA).ref.task, 1);
  EXPECT_EQ(resolveNow(s, branch, "work", treeB).ref.task, 0);
  EXPECT_EQ(resolveTaskArg(s, ".", branch, nullptr, "work", treeA).task, 1);
  EXPECT_FALSE(resolveTaskArg(s, ".", branch, nullptr, "work", root.path()).found());
  s.linkBranches = false;
  EXPECT_FALSE(resolveNow(s, branch, "work", treeA).ref.found());
  EXPECT_FALSE(resolveTaskArg(s, ".", branch, nullptr, "work", treeA).found());
  s.linkBranches = true;
  tasks[1].externalUrl = QStringLiteral("https://different.example/browse/APP-2");
  EXPECT_FALSE(resolveNow(s, branch, "work", treeA).ref.found());
  EXPECT_FALSE(resolveTaskArg(s, ".", branch, nullptr, "work", treeA).found());
  links.remove(heap::git::worktreeLinkKey("work", treeA, branch));
  links.remove(heap::git::worktreeLinkKey("work", treeB, branch));
  for(const Task& task : tasks) {
    links.remove(heap::git::worktreeForTaskKey("work", task.id, branch));
  }
}

TEST(CliBranch, ReadsHeadOfTheEnclosingWorkTree) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const QDir root(dir.path());
  ASSERT_TRUE(root.mkpath(QStringLiteral("repo/.git")));
  ASSERT_TRUE(root.mkpath(QStringLiteral("repo/src/deep")));
  QFile head(root.filePath(QStringLiteral("repo/.git/HEAD")));
  ASSERT_TRUE(head.open(QIODevice::WriteOnly));
  head.write("ref: refs/heads/feature/APP-2-search\n");
  head.close();
  QString worktree;
  EXPECT_EQ(branchAt(root.filePath(QStringLiteral("repo/src/deep")), &worktree), QStringLiteral("feature/APP-2-search"));
  EXPECT_EQ(worktree, root.filePath(QStringLiteral("repo")));

  // A linked worktree: .git is a file naming the private git dir.
  ASSERT_TRUE(root.mkpath(QStringLiteral("repo/.git/worktrees/wt")));
  ASSERT_TRUE(root.mkpath(QStringLiteral("wt")));
  QFile wtHead(root.filePath(QStringLiteral("repo/.git/worktrees/wt/HEAD")));
  ASSERT_TRUE(wtHead.open(QIODevice::WriteOnly));
  wtHead.write("ref: refs/heads/APP-1-login\n");
  wtHead.close();
  QFile link(root.filePath(QStringLiteral("wt/.git")));
  ASSERT_TRUE(link.open(QIODevice::WriteOnly));
  link.write("gitdir: " + root.filePath(QStringLiteral("repo/.git/worktrees/wt")).toUtf8() + "\n");
  link.close();
  EXPECT_EQ(branchAt(root.filePath(QStringLiteral("wt")), &worktree), QStringLiteral("APP-1-login"));
  EXPECT_EQ(worktree, root.filePath(QStringLiteral("wt")));

  // Detached HEAD names no branch.
  ASSERT_TRUE(head.open(QIODevice::WriteOnly | QIODevice::Truncate));
  head.write("0123456789abcdef0123456789abcdef01234567\n");
  head.close();
  EXPECT_EQ(branchAt(root.filePath(QStringLiteral("repo"))), QString());
}

// ── add / done through a headless controller ──────────────────────────────

class CliHeadlessTest : public ::testing::Test {
 protected:
  void SetUp() override {
    QFile::remove(dataFile());
  }
};

TEST(CliStdin, OnlyNoteAcceptsAStreamAndTitle) {
  const auto parsed = parseArgs({"note", "--stdin", "--title", "my_app", "--profile", "work", "--json"});
  ASSERT_TRUE(parsed.ok);
  const auto decoded = decodeRequest(encodeRequest(parsed.request));
  ASSERT_TRUE(decoded.has_value());
  EXPECT_EQ(decoded->verb, Verb::Note);
  EXPECT_TRUE(decoded->stdinLog);
  EXPECT_EQ(decoded->text, QStringLiteral("my_app"));
  EXPECT_EQ(decoded->profile, QStringLiteral("work"));
  EXPECT_TRUE(decoded->json);
  Request target = parsed.request;
  target.queryNoteTarget = true;
  const auto resolved = decodeRequest(encodeRequest(target));
  if(!resolved) {
    FAIL() << "Expected resolved to contain a value";
  }
  EXPECT_TRUE(resolved->queryNoteTarget);
  EXPECT_FALSE(resolved->stdinLog);
  Request capture = parsed.request;
  capture.stdinOwner = "profile-id";
  capture.stdinOwnerCreated = QStringLiteral("2026-10-06T09:00:00.155Z");
  capture.stdinAttachment = "byte-id";
  const auto submitted = decodeRequest(encodeRequest(capture));
  if(!submitted) {
    FAIL() << "Expected submitted to contain a value";
  }
  EXPECT_EQ(submitted->stdinOwner, capture.stdinOwner);
  EXPECT_EQ(submitted->stdinOwnerCreated, capture.stdinOwnerCreated);
  const auto targetReply = decodeResponse(encodeResponse({kExitOk, capture.stdinOwner, {}, capture.stdinOwnerCreated}));
  if(!targetReply) {
    FAIL() << "Missing response for stdin capture";
  }
  EXPECT_EQ(targetReply->stdinOwnerCreated, capture.stdinOwnerCreated);
  EXPECT_EQ(submitted->stdinAttachment, capture.stdinAttachment);
  EXPECT_TRUE(parseArgs({"note", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "hello", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "--stdin", "--title", "  "}).ok);
  EXPECT_FALSE(parseArgs({"note", "hello", "--title", "test"}).ok);
  EXPECT_FALSE(parseArgs({"add", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "hello"}).request.stdinLog);
}

TEST_F(CliHeadlessTest, QuickNotesNameTheActualDestinationAndCanStartASeparateChain) {
  EXPECT_FALSE(parseArgs({"add", "--new", "task"}).ok);
  EXPECT_FALSE(parseArgs({"note", "--new"}).ok);
  EXPECT_FALSE(parseArgs({"note", "--new", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "--new", "--title", "Test", "body"}).ok);
  AppController c;
  const QString original = c.newNote(QStringLiteral("Original"));
  const QString editing = c.newNote(QStringLiteral("Keep open"), QStringLiteral("API"));
  const auto now = QDateTime::currentDateTime().addSecs(1);
  const auto existing = execute(c, parseArgs({"note", "First update", "--json"}).request, now);
  ASSERT_EQ(existing.exitCode, kExitOk) << qPrintable(existing.err);
  const auto saved = QJsonDocument::fromJson(existing.out.toUtf8()).object();
  EXPECT_EQ(saved.value("noteId").toString(), original);
  EXPECT_EQ(saved.value("title").toString(), QStringLiteral("Original"));
  EXPECT_EQ(saved.value("profile").toString(), c.activeProfileId());
  EXPECT_TRUE(c.noteBody(original).contains("First update"));

  const auto parsed = parseArgs({"note", "--new", "Separate investigation", "--json"});
  ASSERT_TRUE(parsed.ok);
  const auto encoded = encodeRequest(parsed.request);
  EXPECT_TRUE(encoded.contains("note-new"));
  const auto decoded = decodeRequest(encoded);
  if(!decoded) {
    FAIL() << "The separate note command must survive an IPC round trip";
  }
  EXPECT_TRUE(decoded->newNote);
  EXPECT_FALSE(decoded->stdinLog);
  const auto created = execute(c, *decoded, now.addSecs(1));
  ASSERT_EQ(created.exitCode, kExitOk) << qPrintable(created.err);
  const auto result = QJsonDocument::fromJson(created.out.toUtf8()).object();
  const auto id = result.value("noteId").toString();
  EXPECT_FALSE(id.isEmpty());
  EXPECT_NE(id, original);
  EXPECT_NE(id, editing);
  EXPECT_TRUE(result.value("link").toString().contains(id));
  EXPECT_TRUE(result.value("saved").toBool());
  EXPECT_EQ(result.value("title").toString(), QStringLiteral("Separate investigation"));
  const auto follow = execute(c, parseArgs({"note", "Second update"}).request, now.addSecs(2));
  ASSERT_EQ(follow.exitCode, kExitOk);
  EXPECT_TRUE(follow.out.contains("Separate investigation"));
  EXPECT_FALSE(follow.out.contains("Second update"));
  EXPECT_TRUE(c.noteBody(id).contains("Second update"));
  EXPECT_FALSE(c.noteBody(original).contains("Second update"));
  EXPECT_FALSE(c.noteBody(editing).contains("update"));
  EXPECT_EQ(c.activeNoteId(), editing);

  const auto gap = execute(c, parseArgs({"note", "Later entry", "--json"}).request, now.addSecs(3603));
  ASSERT_EQ(gap.exitCode, kExitOk);
  EXPECT_NE(QJsonDocument::fromJson(gap.out.toUtf8()).object().value("noteId").toString(), id);
  EXPECT_FALSE(c.noteBody(id).contains("Later entry"));
}

TEST_F(CliHeadlessTest, TerminalLogPersistsWithoutTakingOverAnOpenNote) {
  const QTemporaryDir spool(QDir(heap::paths::dataDir()).filePath(QStringLiteral(".stdin-XXXXXX")));
  ASSERT_TRUE(spool.isValid());
  QFile log(spool.filePath(QStringLiteral("terminal.log")));
  ASSERT_TRUE(log.open(QIODevice::WriteOnly));
  const QByteArray bytes("INFO start\nERROR refused\n");
  ASSERT_EQ(log.write(bytes), bytes.size());
  log.close();
  Request r = parseArgs({"note", "--stdin", "--title", "my_app", "--json"}).request;
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 0));
  QString id;
  {
    AppController c;
    const QString editing = c.newNote(QStringLiteral("Keep"));
    r.value = QStringLiteral("../not-a-spool");
    EXPECT_EQ(execute(c, r, now).exitCode, kExitData);
    r.value = QDir(spool.path()).dirName();
    Request target = r;
    target.queryNoteTarget = true;
    const auto probe = execute(c, target, now);
    ASSERT_EQ(probe.exitCode, kExitOk);
    EXPECT_EQ(probe.out, c.activeProfileId());
    r.stdinOwner = QStringLiteral("deleted-profile");
    EXPECT_EQ(execute(c, r, now).exitCode, kExitNotFound);
    r.stdinOwner = probe.out;
    r.stdinOwnerCreated = QStringLiteral("2001-01-01T10:00:00.000Z");
    EXPECT_EQ(execute(c, r, now).exitCode, kExitNotFound);
    r.stdinOwnerCreated = probe.stdinOwnerCreated;
    r.stdinAttachment = QStringLiteral("changed-bytes");
    EXPECT_EQ(execute(c, r, now).exitCode, kExitData);
    r.stdinAttachment.clear();
    const auto response = execute(c, r, now);
    ASSERT_EQ(response.exitCode, kExitOk) << qPrintable(response.err);
    const auto json = QJsonDocument::fromJson(response.out.toUtf8()).object();
    id = json.value("noteId").toString();
    EXPECT_FALSE(id.isEmpty());
    EXPECT_EQ(json.value("bytes").toInt(), bytes.size());
    EXPECT_TRUE(json.value("title").toString().startsWith(QStringLiteral("my_app · ")));
    EXPECT_FALSE(response.out.contains("refused"));
    EXPECT_EQ(c.activeNoteId(), editing);
    EXPECT_TRUE(c.noteBody(id).contains(QStringLiteral("attachments/")));
    const auto again = execute(c, r, now);
    EXPECT_EQ(again.exitCode, kExitOk);
    EXPECT_NE(QJsonDocument::fromJson(again.out.toUtf8()).object().value("noteId").toString(), id);
  }
  AppController reopened;
  EXPECT_TRUE(reopened.noteBody(id).contains(QString::fromUtf8(bytes)));
}

// HEAP_BENCH_FULL_LOG=1 exercises exactly 100 MiB. Build the fixture as the
// CLI spools it so process peak memory reflects the importer and viewer.
TEST_F(CliHeadlessTest, StreamedLogKeepsStateSmallAndSearchesTheOmittedMiddle) {
  const bool full = qEnvironmentVariable("HEAP_BENCH_FULL_LOG") == QLatin1String("1");
  const qint64 size = full ? heap::attachments::kMaxFileBytes : 2LL * 1024 * 1024;
  const QTemporaryDir spool(QDir(heap::paths::dataDir()).filePath(QStringLiteral(".stdin-XXXXXX")));
  ASSERT_TRUE(spool.isValid());
  QFile log(spool.filePath(QStringLiteral("terminal.log")));
  ASSERT_TRUE(log.open(QIODevice::WriteOnly));
  const QByteArray row = QByteArray("INFO build step completed").leftJustified(126, '.') + "\r\n";
  const auto block = row.repeated(512);
  const auto blocks = size / block.size();
  const QByteArray marker = "\x1b[31mERROR\x1b[0m missing-artifact";
  QCryptographicHash digest(QCryptographicHash::Sha256);
  for(qint64 i = 0; i < blocks; ++i) {
    auto part = block;
    if(i == blocks / 2) {
      part.replace(0, marker.size(), marker);
    } else if(i == blocks - 1) {
      part.replace(part.size() - row.size(), 13, "WARN finished");
    }
    digest.addData(part);
    ASSERT_EQ(log.write(part), part.size());
  }
  log.close();
  ASSERT_EQ(log.size(), size);

  AppController app;
  auto request = parseArgs({"note", "--stdin", "--title", "build", "--json"}).request;
  request.value = QDir(spool.path()).dirName();
  request.stdinOwner = request.profile = app.activeProfileId();
  request.stdinAttachment = heap::attachments::idFor(digest.result(), QStringLiteral("terminal.log"));
  EXPECT_LT(encodeRequest(request).size(), 1024);
  QElapsedTimer clock;
  clock.start();
  const auto response = execute(app, request, QDateTime::currentDateTime());
  const auto captureMs = clock.elapsed();
  ASSERT_EQ(response.exitCode, kExitOk) << qPrintable(response.err);
  ASSERT_LT(response.out.size(), 1024);
  const auto json = QJsonDocument::fromJson(response.out.toUtf8()).object();
  const auto id = json.value("attachmentId").toString();
  ASSERT_EQ(id, request.stdinAttachment);
  EXPECT_EQ(json.value("bytes").toInteger(), size);
  EXPECT_TRUE(json.value("previewClipped").toBool());
  const auto body = app.noteBody(json.value("noteId").toString());
  EXPECT_TRUE(body.contains("INFO build step"));
  EXPECT_TRUE(body.contains("WARN finished"));
  EXPECT_TRUE(body.contains(QStringLiteral("attachments/") + id));
  EXPECT_FALSE(body.contains("missing-artifact"));
  QFile state(dataFile());
  ASSERT_TRUE(state.open(QIODevice::ReadOnly));
  ASSERT_LT(state.size(), 1024 * 1024);
  EXPECT_FALSE(state.readAll().contains("missing-artifact"));
  QFile original(app.attachmentPath(id));
  ASSERT_TRUE(original.open(QIODevice::ReadOnly));
  ASSERT_EQ(original.size(), size);
  QCryptographicHash saved(QCryptographicHash::Sha256);
  ASSERT_TRUE(saved.addData(&original));
  EXPECT_EQ(saved.result(), digest.result());

  QEventLoop loop;
  QTimer timeout;
  timeout.setSingleShot(true);
  QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
  QVariantMap page;
  clock.restart();
  const auto token = app.openAttachmentSession(id, {{"query", "missing-artifact"}});
  QObject::connect(&app, &AppController::attachmentPageReady, &loop, [&](const QString& name, const QVariantMap& result) {
    if(name == token) {
      page = result;
      loop.quit();
    }
  });
  timeout.start(full ? 60000 : 15000);
  loop.exec();
  const auto searchMs = clock.elapsed();
  app.closeAttachmentSession(token);
  ASSERT_TRUE(timeout.isActive());
  EXPECT_EQ(page.value("language").toString(), QStringLiteral("log"));
  EXPECT_EQ(page.value("lineCount").toInt(), size / row.size() + 1);
  EXPECT_EQ(page.value("search").toMap().value("total").toInt(), 1);
  EXPECT_TRUE(page.value("text").toString().contains("ERROR missing-artifact"));
  EXPECT_LT(page.value("text").toString().size(), 50000);
  if(full) {
    std::printf("terminal log: %lld bytes, capture %lld ms, state %lld bytes, open and search %lld ms\n",
                static_cast<long long>(size),
                static_cast<long long>(captureMs),
                static_cast<long long>(state.size()),
                static_cast<long long>(searchMs));
  }
}

TEST_F(CliHeadlessTest, OpenWindowSerializesCapturesAndAcknowledgesOnlyPersistedNotes) {
  AppController app;
  const auto owner = app.activeProfileId();
  const auto side = app.createProfile(QStringLiteral("Side"));
  ASSERT_FALSE(side.isEmpty());
  app.setActiveProfileId(owner);
  const QTemporaryDir spool(QDir(heap::paths::dataDir()).filePath(QStringLiteral(".stdin-XXXXXX")));
  ASSERT_TRUE(spool.isValid());
  const QByteArray bytes = QByteArray("INFO parsing\n").repeated(50000) + "ERROR last line\n";
  QFile log(spool.filePath(QStringLiteral("terminal.log")));
  ASSERT_TRUE(log.open(QIODevice::WriteOnly));
  ASSERT_EQ(log.write(bytes), bytes.size());
  log.close();
  auto request = parseArgs({"note", "--stdin", "--title", "build", "--json"}).request;
  request.value = QDir(spool.path()).dirName();
  request.stdinOwner = request.profile = owner;
  request.stdinAttachment = heap::attachments::idFor(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256), "terminal.log");
  QStringList ids;
  int replied = 0;
  QEventLoop loop;
  QTimer timeout;
  timeout.setSingleShot(true);
  QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
  const auto complete = [&](const Response& response) {
    ++replied;
    if(replied == 3) {
      EXPECT_EQ(response.exitCode, kExitData);
      EXPECT_TRUE(response.out.isEmpty());
      loop.quit();
      return;
    }
    EXPECT_EQ(response.exitCode, kExitOk) << qPrintable(response.err);
    const auto json = QJsonDocument::fromJson(response.out.toUtf8()).object();
    const QString id = json.value("noteId").toString();
    EXPECT_FALSE(id.isEmpty());
    EXPECT_FALSE(ids.contains(id));
    ids.append(id);
    QFile state(dataFile());
    ASSERT_TRUE(state.open(QIODevice::ReadOnly));
    const auto profiles = QJsonDocument::fromJson(state.readAll()).object().value("profiles").toArray();
    bool persisted = false;
    for(const auto& item : profiles) {
      const auto profile = heap::state::profileFromJson(item.toObject());
      for(const auto& note : profile.notes) {
        if(note.id == id) {
          EXPECT_EQ(profile.id, owner);
          EXPECT_TRUE(note.body.contains("ERROR last line"));
          persisted = true;
        }
      }
    }
    EXPECT_TRUE(persisted) << "the reply must not race the save";
  };
  executeTerminalCapture(app, request, QDateTime::currentDateTime(), complete);
  executeTerminalCapture(app, request, QDateTime::currentDateTime(), complete);
  request.stdinAttachment = "wrong-bytes";
  executeTerminalCapture(app, request, QDateTime::currentDateTime(), complete);
  EXPECT_EQ(replied, 0);
  app.setActiveProfileId(side);
  timeout.start(15000);
  loop.exec();
  EXPECT_TRUE(timeout.isActive());
  EXPECT_EQ(ids.size(), 2);
  EXPECT_EQ(app.activeProfileId(), side);
  EXPECT_EQ(replied, 3);
}

TEST_F(CliHeadlessTest, RecreatingTheCaptureProfileDuringImportDoesNotRetargetAnAttachment) {
  Profile original;
  original.id = QStringLiteral("team");
  original.name = QStringLiteral("Team");
  original.statuses = columns();
  original.createdAt = QDateTime(QDate(2001, 1, 1), QTime(10, 0));
  Profile side = original;
  side.id = QStringLiteral("side");
  side.name = QStringLiteral("Side");
  const QJsonObject state{{"schemaVersion", heap::state::kSchemaVersion},
                          {"activeProfileId", "team"},
                          {"profiles", QJsonArray{heap::state::profileToJson(original), heap::state::profileToJson(side)}}};
  QFile file(dataFile());
  ASSERT_TRUE(file.open(QIODevice::WriteOnly));
  ASSERT_GT(file.write(QJsonDocument(state).toJson()), 0);
  file.close();
  AppController app;
  const QTemporaryDir spool(QDir(heap::paths::dataDir()).filePath(QStringLiteral(".stdin-XXXXXX")));
  ASSERT_TRUE(spool.isValid());
  QFile log(spool.filePath(QStringLiteral("terminal.log")));
  ASSERT_TRUE(log.open(QIODevice::WriteOnly));
  ASSERT_GT(log.write("ERROR private log\n"), 0);
  log.close();
  auto request = parseArgs({"note", "--stdin", "--profile", "team"}).request;
  request.value = QDir(spool.path()).dirName();
  request.stdinOwner = original.id;
  request.stdinOwnerCreated = original.createdAt.toUTC().toString(Qt::ISODateWithMs);
  QEventLoop loop;
  QTimer timeout;
  timeout.setSingleShot(true);
  QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
  std::optional<Response> result;
  executeTerminalCapture(app, request, QDateTime::currentDateTime(), [&](Response response) {
    result = std::move(response);
    loop.quit();
  });
  EXPECT_FALSE(result.has_value());
  app.setActiveProfileId(side.id);
  app.deleteProfile(original.id);
  EXPECT_EQ(app.createProfile(original.name), original.id);
  const int count = app.notes()->rowCount();
  if(!result) {
    timeout.start(15000);
    loop.exec();
  }
  if(!result) {
    FAIL() << "The CLI did not receive a response";
  }
  EXPECT_EQ(result->exitCode, kExitNotFound);
  EXPECT_TRUE(result->out.isEmpty());
  EXPECT_EQ(app.notes()->rowCount(), count);
  EXPECT_TRUE(log.exists());
}

TEST_F(CliHeadlessTest, RejectedWindowSaveNeverClaimsSuccessOrLeavesAPendingNote) {
  const QTemporaryDir spool(QDir(heap::paths::dataDir()).filePath(QStringLiteral(".stdin-XXXXXX")));
  ASSERT_TRUE(spool.isValid());
  QFile log(spool.filePath(QStringLiteral("terminal.log")));
  ASSERT_TRUE(log.open(QIODevice::WriteOnly));
  ASSERT_GT(log.write("ERROR test\n"), 0);
  log.close();
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  AppController app;
  const auto count = app.notes()->rowCount();
  auto request = parseArgs({"note", "--stdin", "--json"}).request;
  request.value = QDir(spool.path()).dirName();
  QEventLoop loop;
  QTimer timeout;
  timeout.setSingleShot(true);
  QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
  std::optional<Response> result;
  executeTerminalCapture(app, request, QDateTime::currentDateTime(), [&](Response r) {
    result = std::move(r);
    loop.quit();
  });
  if(!result) {
    timeout.start(15000);
    loop.exec();
  }
  AppController::setStateWriterForTesting({});
  if(!result) {
    FAIL() << "Expected result to contain a value";
  }
  EXPECT_EQ(result->exitCode, kExitData);
  EXPECT_TRUE(result->out.isEmpty());
  EXPECT_EQ(app.notes()->rowCount(), count);
  EXPECT_TRUE(log.exists());
}

TEST_F(CliHeadlessTest, TrackerDebugLogIsPrivateAndSeenIdentifiesItsLocalSource) {
  AppController c;
  Task issue;
  issue.id = QStringLiteral("PAY-23");
  issue.externalProvider = QStringLiteral("jira");
  issue.externalId = issue.id;
  issue.status = QStringLiteral("prog");
  issue.title = QStringLiteral("Webhook");
  issue.desc = QStringLiteral("## Release notes\nPublic text");
  issue.timerStartedAt = QDateTime::currentDateTime().addSecs(-120);
  c.tasks()->reset({issue});
  const QString text = QStringLiteral("ERROR connection refused stagingProxy");
  const auto saved = execute(c, parseArgs({"log", text, "--json"}).request, QDateTime::currentDateTime());
  ASSERT_EQ(saved.exitCode, kExitOk) << qPrintable(saved.err);
  EXPECT_FALSE(saved.out.contains("stagingProxy"));
  const auto info = QJsonDocument::fromJson(saved.out.toUtf8()).object();
  EXPECT_TRUE(info["logged"].toBool());
  EXPECT_EQ(info["section"].toString(), QStringLiteral("localNotes"));
  EXPECT_EQ(c.taskById(issue.id)["desc"].toString(), issue.desc);
  const auto found = execute(c, parseArgs({"seen", "stagingProxy", "--json"}).request, QDateTime::currentDateTime());
  ASSERT_EQ(found.exitCode, kExitOk);
  const auto hits = QJsonDocument::fromJson(found.out.toUtf8()).array();
  ASSERT_EQ(hits.size(), 1);
  const auto hit = hits.first().toObject();
  EXPECT_EQ(hit["link"], info["link"]);
  const int at = info["line"].toInt(-1);
  const auto lines = c.taskLocalNotes(issue.id).split(QLatin1Char('\n'));
  ASSERT_GE(at, 0);
  ASSERT_LT(at, lines.size());
  EXPECT_EQ(lines.at(at), text);
  EXPECT_EQ(hit["line"], info["line"]);
  EXPECT_FALSE(hit["basis"].toString().isEmpty());
  EXPECT_EQ(hit["section"].toString(), QStringLiteral("localNotes"));
}

TEST_F(CliHeadlessTest, SeenDocPageOpensTheMatchedProfileAndLineWithoutOpeningANote) {
  AppController app;
  const auto parent = app.newDocPage(QStringLiteral("Team"));
  const auto folder = app.newDocPage(QStringLiteral("Operations"), parent);
  const auto page = app.newDocPage(QStringLiteral("Runbook"), folder);
  app.setDocPageBody(page, QStringLiteral("# Runbook\n\nERROR redisWatchdog"));
  const auto response = execute(app, parseArgs({"seen", "redisWatchdog", "--json"}).request, QDateTime::currentDateTime());
  ASSERT_EQ(response.exitCode, kExitOk);
  const auto hits = QJsonDocument::fromJson(response.out.toUtf8()).array();
  ASSERT_EQ(hits.size(), 1);
  const auto link = hits.first().toObject()["link"].toString();
  EXPECT_EQ(hits.first().toObject()["location"].toString(), QStringLiteral("Team / Operations"));
  EXPECT_TRUE(link.startsWith("tabless://doc/"));
  EXPECT_TRUE(link.endsWith("&line=3"));
  QVariantMap match;
  QObject::connect(&app, &AppController::openKnowledgeMatchRequested, [&match](const QVariantMap& hit) {
    match = hit;
  });
  EXPECT_TRUE(app.handleDeepLink(link));
  EXPECT_EQ(match["profileId"].toString(), app.activeProfileId());
  EXPECT_EQ(match["kind"].toString(), "docPage");
  EXPECT_EQ(match["id"].toString(), page);
  EXPECT_EQ(match["line"].toInt(), 2);
}

TEST_F(CliHeadlessTest, SeenCanReadEveryResultInTheWindowAndHeadlessly) {
  AppController app;
  for(int n = 0; n < 7; ++n) {
    const auto id = app.newNote(QStringLiteral("probe %1").arg(n), QStringLiteral("API"));
    app.setNoteBody(id, QStringLiteral("panic: cliPagingProbeAborted"));
  }
  const auto now = QDateTime::currentDateTime();
  const auto first = execute(app, parseArgs({"seen", "cliPagingProbeAborted"}).request, now);
  ASSERT_EQ(first.exitCode, kExitOk);
  EXPECT_TRUE(first.out.contains(QStringLiteral("1-5 of 7")));
  EXPECT_TRUE(first.out.contains(QStringLiteral("--page 2")));
  const auto arg = parseArgs({"seen", "cliPagingProbeAborted", "--page", "2", "--json"});
  ASSERT_TRUE(arg.ok);
  const auto request = decodeRequest(encodeRequest(arg.request));
  if(!request) {
    FAIL() << "Expected request to contain a value";
  }
  ASSERT_EQ(request->incidentPage, 2);
  const auto last = execute(app, *request, now);
  ASSERT_EQ(last.exitCode, kExitOk);
  const auto rows = QJsonDocument::fromJson(last.out.toUtf8()).array();
  ASSERT_EQ(rows.size(), 2);
  EXPECT_EQ(rows.first().toObject()["position"].toInt(), 6);
  EXPECT_EQ(rows.first().toObject()["total"].toInt(), 7);
  EXPECT_EQ(rows.first().toObject()["location"].toString(), QStringLiteral("API"));
  QEventLoop wait;
  std::optional<Response> result;
  executeSeen(app, *request, [&](const Response& response) {
    result = response;
    wait.quit();
  });
  if(!result) {
    QTimer::singleShot(5000, &wait, &QEventLoop::quit);
    wait.exec();
  }
  if(!result) {
    FAIL() << "Expected result to contain a value";
  }
  EXPECT_EQ(result->out, last.out);
  EXPECT_FALSE(parseArgs({"seen", "x", "--page", "0"}).ok);
  EXPECT_FALSE(parseArgs({"seen", "x", "--page", "2", "--page", "3"}).ok);
  EXPECT_FALSE(parseArgs({"list", "--page", "2"}).ok);
  const auto past = execute(app, parseArgs({"seen", "cliPagingProbeAborted", "--page", "3"}).request, now);
  EXPECT_EQ(past.exitCode, kExitNotFound);
}

TEST_F(CliHeadlessTest, AddParsesLikeQuickCaptureAndSaves) {
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 0));
  {
    AppController c;
    Request r;
    r.verb = Verb::Add;
    r.text = QStringLiteral("fix login tomorrow 14:00 p1 #backend // check the tokens");
    const Response resp = execute(c, r, now);
    EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
    EXPECT_TRUE(resp.out.startsWith(QStringLiteral("Added "))) << qPrintable(resp.out);
    c.flushSave();
  }
  const Snapshot s = reload();
  const int pi = findProfile(s, QString());
  ASSERT_GE(pi, 0);
  // A fresh data dir gets an empty workspace, not the demo.
  ASSERT_EQ(s.profiles.at(pi).tasks.size(), 1);
  const Task& t = s.profiles.at(pi).tasks.at(0);
  EXPECT_EQ(t.title, QStringLiteral("fix login"));
  EXPECT_EQ(t.desc, QStringLiteral("check the tokens"));
  EXPECT_EQ(t.priority, QStringLiteral("P1"));
  ASSERT_EQ(t.labels.size(), 1);
  EXPECT_EQ(t.labels.at(0).id, QStringLiteral("backend"));
  // A date with no deadline word is when it is done, not a deadline (APP-245).
  EXPECT_EQ(t.scheduledAt, QDateTime(QDate(2026, 10, 7), QTime(14, 0)));
  EXPECT_TRUE(t.scheduledHasTime);
  EXPECT_FALSE(t.dueAt.isValid());
  EXPECT_TRUE(t.statusChangedAt.isValid());
}

TEST_F(CliHeadlessTest, AddUsesTheTicketKeyAndNumbersTheRest) {
  {
    AppController c;
    Request r;
    r.verb = Verb::Add;
    r.text = QStringLiteral("LTE-2398 review the patch");
    EXPECT_EQ(execute(c, r, QDateTime::currentDateTime()).exitCode, kExitOk);
    r.text = QStringLiteral("LTE-2398 follow up");  // the key is taken now
    EXPECT_EQ(execute(c, r, QDateTime::currentDateTime()).exitCode, kExitOk);
    r.text = QStringLiteral("tomorrow");  // a date and nothing else
    EXPECT_EQ(execute(c, r, QDateTime::currentDateTime()).exitCode, kExitUsage);
    c.flushSave();
  }
  const Snapshot s = reload();
  const ProfileData& p = s.profiles.at(findProfile(s, QString()));
  ASSERT_EQ(p.tasks.size(), 2);
  EXPECT_TRUE(findTask(s, QStringLiteral("LTE-2398"), 0).found());
  const TaskRef second = findTask(s, QStringLiteral("TASK-1"), 0);
  ASSERT_TRUE(second.found());
  EXPECT_TRUE(p.tasks.at(second.task).title.contains(QStringLiteral("LTE-2398")));
}

TEST_F(CliHeadlessTest, DoneMovesToDoneAndIsIdempotent) {
  {
    AppController c;
    Request add;
    add.verb = Verb::Add;
    add.text = QStringLiteral("ship it");
    ASSERT_EQ(execute(c, add, QDateTime::currentDateTime()).exitCode, kExitOk);
    Request done;
    done.verb = Verb::Done;
    done.taskId = QStringLiteral("task-1");  // any case
    const Response first = execute(c, done, QDateTime::currentDateTime());
    EXPECT_EQ(first.exitCode, kExitOk) << qPrintable(first.err);
    EXPECT_TRUE(first.out.startsWith(QStringLiteral("Done TASK-1"))) << qPrintable(first.out);
    EXPECT_TRUE(execute(c, done, QDateTime::currentDateTime()).out.startsWith(QStringLiteral("Already done")));
    done.taskId = QStringLiteral("NOPE-9");
    EXPECT_EQ(execute(c, done, QDateTime::currentDateTime()).exitCode, kExitNotFound);
    c.flushSave();
  }
  const Snapshot s = reload();
  const TaskRef ref = findTask(s, QStringLiteral("TASK-1"), 0);
  ASSERT_TRUE(ref.found());
  EXPECT_EQ(s.profiles.at(ref.profile).tasks.at(ref.task).status, QStringLiteral("done"));
}

TEST_F(CliHeadlessTest, DoneUsesTheSelectedProfilesActualClosingColumn) {
  AppController app;
  const QString home = app.activeProfileId();
  const QString work = app.createProfile("Delivery");
  ASSERT_FALSE(work.isEmpty());
  ASSERT_EQ(app.activeProfileId(), work);
  app.tasks()->upsert(mkTask("SHIP-9", "Ship", "prog"));
  app.setStatusCategory("done", "review");
  ASSERT_TRUE(app.doneColumn().isEmpty());
  app.setActiveProfileId(home);

  const auto request = parseArgs({"done", "SHIP-9", "--profile", "Delivery"}).request;
  const auto now = QDateTime::currentDateTime();
  int activations = 0;
  const QObject guard;
  QObject::connect(&app, &AppController::activeProfileChanged, &guard, [&] {
    ++activations;
  });
  const Response missing = execute(app, request, now);
  EXPECT_EQ(missing.exitCode, kExitData);
  EXPECT_TRUE(missing.out.isEmpty());
  EXPECT_TRUE(missing.err.contains("Done"));
  EXPECT_EQ(activations, 0);
  EXPECT_EQ(app.activeProfileId(), home);
  app.setActiveProfileId(work);
  EXPECT_EQ(app.taskById("SHIP-9").value("status").toString(), "prog");

  app.setStatusCategory("review", "done");
  ASSERT_EQ(app.doneColumn(), "review");
  app.setActiveProfileId(home);
  activations = 0;
  EXPECT_EQ(execute(app, request, now).exitCode, kExitOk);
  EXPECT_EQ(activations, 0);
  EXPECT_EQ(app.activeProfileId(), home);
  app.setActiveProfileId(work);
  EXPECT_EQ(app.taskById("SHIP-9").value("status").toString(), "review");
  app.setStatusCategory("done", "done");
  EXPECT_TRUE(execute(app, request, now).out.startsWith("Already done"));
  EXPECT_EQ(app.taskById("SHIP-9").value("status").toString(), "review");
  app.toggleDone({"SHIP-9"});
  EXPECT_EQ(app.taskById("SHIP-9").value("status").toString(), "prog");
}

TEST_F(CliHeadlessTest, EditingATitleKeepsTheOriginalOffsetForStorageAndJson) {
  AppController app;
  const QDate day(2026, 9, 20);
  const QDateTime clock = QDateTime::fromString("2026-09-20T00:00:00+14:00", Qt::ISODate);
  const QDateTime plan = day.addDays(2).startOfDay();
  for(const bool timed : {false, true}) {
    Task task = mkTask(timed ? "DAY-1" : "DAY-2", "Check");
    task.dueAt = clock;
    task.dueHasTime = timed;
    task.scheduledAt = plan;
    app.tasks()->upsert(task);
    auto draft = app.taskById(task.id);
    EXPECT_EQ(draft.value("dueAt").toDateTime().date(), timed ? clock.toLocalTime().date() : day);
    draft["title"] = "Updated";
    ASSERT_TRUE(app.saveTask(draft));
    const int row = app.tasks()->indexOfId(task.id);
    ASSERT_GE(row, 0);
    const auto& saved = app.tasks()->items().at(row);
    EXPECT_EQ(saved.scheduledAt, plan);
    EXPECT_EQ(saved.dueAt.offsetFromUtc(), clock.offsetFromUtc());
    EXPECT_EQ(saved.dueHasTime, timed);
    const auto json = taskJson({}, saved, QDateTime::currentDateTime());
    EXPECT_EQ(json.value("dueAt").toString(), timed ? clock.toString(Qt::ISODate) : day.toString(Qt::ISODate));
  }
}

TEST_F(CliHeadlessTest, IsoPlansAndDeadlinesKeepTheInstantAndShareTheDisplayedCalendarDay) {
  const QDateTime now(QDate(2026, 9, 18), QTime(12, 0));
  const QString id = QStringLiteral("PLAN-1");
  {
    AppController app;
    app.tasks()->upsert(mkTask(id, "Plan"));
    for(const auto* raw : {"2026-09-20T23:59:00Z",
                           "2026-09-20T00:00:00+14:00",
                           "2026-09-20T15:00:00-11:00",
                           "2026-10-25T02:30:00+02:00",
                           "2026-10-25T02:30:00+01:00",
                           "2026-09-20"}) {
      const auto iso = QString::fromLatin1(raw);
      const bool timed = iso.contains('T');
      const auto expected = timed ? QDateTime::fromString(iso, Qt::ISODate) : QDate::fromString(iso, Qt::ISODate).startOfDay();
      const auto local = expected.toLocalTime();
      for(const auto& verb : {QStringLiteral("due"), QStringLiteral("sched")}) {
        const auto parsed = parseArgs({verb, id, iso});
        ASSERT_TRUE(parsed.ok) << raw;
        const auto response = execute(app, parsed.request, now);
        ASSERT_EQ(response.exitCode, kExitOk) << qPrintable(response.err);
        EXPECT_TRUE(response.out.contains(humanDate(local, timed, app.language(), now.date()))) << qPrintable(response.out);
      }
      const auto tasks = app.calendarTasks(local.date(), local.date(), false);
      ASSERT_EQ(tasks.size(), 1) << raw;
      const auto row = tasks.first().toMap();
      EXPECT_EQ(row.value("dueDay").toInt(), 0);
      EXPECT_EQ(row.value("schedDay").toInt(), 0);
      EXPECT_EQ(row.value("dueHasTime").toBool(), timed);
      EXPECT_EQ(row.value("scheduledHasTime").toBool(), timed);
      EXPECT_DOUBLE_EQ(row.value("schedHour").toDouble(), timed ? local.time().hour() + local.time().minute() / 60.0 : -1.0);
      EXPECT_EQ(app.dayLoads(local.date(), 1).first().toMap().value("taskCount").toInt(), 1);
      for(const auto& field : {QStringLiteral("dueAt"), QStringLiteral("scheduledAt")}) {
        EXPECT_EQ(row.value(field).toDateTime().toMSecsSinceEpoch(), expected.toMSecsSinceEpoch());
        const auto stored = taskJson({}, app.tasks()->items().first(), now);
        EXPECT_EQ(stored.value(field).toString(), iso);
      }
    }
    app.flushSave();
  }
  const auto saved = reload();
  const auto ref = findTask(saved, id, 0);
  ASSERT_TRUE(ref.found());
  const auto& task = saved.profiles.at(ref.profile).tasks.at(ref.task);
  EXPECT_FALSE(task.dueHasTime);
  EXPECT_FALSE(task.scheduledHasTime);
  EXPECT_EQ(task.dueAt.date(), QDate(2026, 9, 20));
  EXPECT_EQ(task.scheduledAt.date(), task.dueAt.date());
}

// A3-10: `list` names a tracker card by its key, so the lines that answer a
// change do too — "Done INC-100", never the local id behind it.
TEST_F(CliHeadlessTest, ChangeLinesNameATrackerCardByItsKey) {
  {
    AppController c;
    Request add;
    add.verb = Verb::Add;
    add.text = QStringLiteral("raise the k8s limits");
    ASSERT_EQ(execute(c, add, QDateTime::currentDateTime()).exitCode, kExitOk);
    c.flushSave();
  }
  {
    QFile f(dataFile());
    ASSERT_TRUE(f.open(QIODevice::ReadOnly));
    QJsonObject root = QJsonDocument::fromJson(f.readAll()).object();
    f.close();
    QJsonArray profiles = root.value(QStringLiteral("profiles")).toArray();
    QJsonObject prof = profiles.at(0).toObject();
    QJsonArray tasks = prof.value(QStringLiteral("tasks")).toArray();
    ASSERT_EQ(tasks.size(), 1);
    QJsonObject t = tasks.at(0).toObject();
    t.insert(QStringLiteral("externalId"), QStringLiteral("INC-100"));
    t.insert(QStringLiteral("externalProvider"), QStringLiteral("jira"));
    tasks.replace(0, t);
    prof.insert(QStringLiteral("tasks"), tasks);
    profiles.replace(0, prof);
    root.insert(QStringLiteral("profiles"), profiles);
    ASSERT_TRUE(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
    f.write(QJsonDocument(root).toJson());
  }
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 0));
  AppController c;
  Request r;
  r.taskId = QStringLiteral("INC-100");
  r.verb = Verb::Est;
  r.value = QStringLiteral("2h");
  Response resp = execute(c, r, now);
  EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
  EXPECT_EQ(resp.out, QStringLiteral("INC-100: estimate 2h\n"));
  r.verb = Verb::Sched;
  r.value = QStringLiteral("tomorrow");
  EXPECT_EQ(execute(c, r, now).out, QStringLiteral("INC-100: Planned for Wed, Oct 7\n"));
  r.verb = Verb::Due;
  EXPECT_EQ(execute(c, r, now).out, QStringLiteral("INC-100: Due Wed, Oct 7 · in Tabless only\n"));
  r.verb = Verb::Done;
  r.value.clear();
  resp = execute(c, r, now);
  EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
  EXPECT_TRUE(resp.out.startsWith(QStringLiteral("Done INC-100 in Tabless"))) << qPrintable(resp.out);
  EXPECT_TRUE(execute(c, r, now).out.startsWith(QStringLiteral("Already done INC-100 in Tabless")));
  c.setLanguage(QStringLiteral("ru"));
  EXPECT_TRUE(execute(c, r, now).out.startsWith(QStringLiteral("Задача INC-100 уже выполнена в Tabless")));
  r.verb = Verb::Open;
  EXPECT_TRUE(execute(c, r, now).out.contains(QStringLiteral("INC-100")));
}

TEST_F(CliHeadlessTest, ExplicitProfileScopesUpdatesTimersHistoryAndTheReturnedTask) {
  const QDateTime now = QDateTime::currentDateTime();
  Profile home;
  home.id = QStringLiteral("home");
  home.name = QStringLiteral("Home");
  home.statuses = columns();
  home.tasks = {mkTask("PAY-81", "Private")};
  home.tasks[0].timerStartedAt = now.addSecs(-60);
  home.tasks[0].desc = QStringLiteral("Personal trace");
  Profile team;
  team.id = QStringLiteral("team");
  team.name = QStringLiteral("Team");
  team.statuses = columns();
  team.tasks = {mkTask("PAY-81", "Shared")};
  team.tasks[0].desc = QStringLiteral("Team trace");
  const QJsonObject state{{"schemaVersion", heap::state::kSchemaVersion},
                          {"activeProfileId", "home"},
                          {"profiles", QJsonArray{heap::state::profileToJson(home), heap::state::profileToJson(team)}}};
  QFile file(dataFile());
  ASSERT_TRUE(file.open(QIODevice::WriteOnly));
  ASSERT_GT(file.write(QJsonDocument(state).toJson()), 0);
  file.close();
  AppController app;
  const auto run = [&](const QStringList& args) {
    const auto parsed = parseArgs(args);
    EXPECT_TRUE(parsed.ok) << qPrintable(parsed.error);
    return execute(app, parsed.request, now);
  };
  EXPECT_EQ(run({"done", "PAY-81"}).exitCode, kExitNotFound);
  EXPECT_EQ(run({"log", "Should not land", "--profile", "Team"}).exitCode, kExitNotFound);
  EXPECT_EQ(run({"log", "stale", "--profile", "NotHere"}).exitCode, kExitNotFound);
  EXPECT_EQ(run({"now", "--profile", "Team", "--json"}).out.trimmed(), "null");
  EXPECT_EQ(run({"timer", "stop", "--profile", "Team"}).exitCode, kExitOk);
  EXPECT_EQ(app.runningTimer().value("id").toString(), "PAY-81");
  EXPECT_EQ(run({"timer", "start", "PAY-81", "--profile", "Team"}).exitCode, kExitData);
  const auto hits = run({"seen", "trace", "--profile", "Team", "--json"});
  const auto rows = QJsonDocument::fromJson(hits.out.toUtf8()).array();
  ASSERT_EQ(rows.size(), 1);
  EXPECT_EQ(rows.first().toObject().value("profileId").toString(), "team");
  EXPECT_EQ(rows.first().toObject().value("link").toString(), "tabless://task/PAY-81?profile=team&section=description&line=1");
  QString openedIn;
  QObject::connect(&app, &AppController::openTaskRequested, [&openedIn](const QString&, const QString& profile) {
    openedIn = profile;
  });
  EXPECT_TRUE(app.handleDeepLink(QStringLiteral("tabless://task/PAY-81")));
  EXPECT_TRUE(openedIn.isEmpty());
  QVariantMap match;
  QObject::connect(&app, &AppController::openKnowledgeMatchRequested, [&match](const QVariantMap& hit) {
    match = hit;
  });
  EXPECT_TRUE(app.handleDeepLink(rows.first().toObject().value("link").toString()));
  EXPECT_EQ(match["profileId"].toString(), "team");
  EXPECT_EQ(match["id"].toString(), "PAY-81");
  EXPECT_EQ(match["section"].toString(), "description");
  EXPECT_EQ(match["line"].toInt(), 0);
  EXPECT_TRUE(app.handleDeepLink(QStringLiteral("tabless://task/PAY-81?profile=team")));
  EXPECT_EQ(openedIn, "team");
  EXPECT_EQ(run({"est", "PAY-81", "2h", "--profile", "Team"}).exitCode, kExitOk);
  const Response result = run({"done", "PAY-81", "--profile", "Team", "--json"});
  ASSERT_EQ(result.exitCode, kExitOk) << qPrintable(result.err);
  EXPECT_EQ(QJsonDocument::fromJson(result.out.toUtf8()).object().value("title").toString(), "Shared");
  EXPECT_EQ(app.activeProfileId(), "home");
  EXPECT_EQ(app.taskById("PAY-81").value("status").toString(), "todo");
  EXPECT_EQ(app.taskById("PAY-81").value("desc").toString(), "Personal trace");
  app.flushSave();
  const auto saved = reload();
  EXPECT_EQ(saved.profiles.at(findProfile(saved, "team")).tasks.first().estimateMinutes, 120);
  EXPECT_EQ(saved.profiles.at(findProfile(saved, "team")).tasks.first().status, "done");
}

TEST_F(CliHeadlessTest, HeadlessFocusDoesNotClaimSuccessForAnEphemeralSession) {
  const auto request = parseArgs({"focus", "start"});
  ASSERT_TRUE(request.ok);
  EXPECT_EQ(applyHeadless(request.request, QDateTime::currentDateTime()).exitCode, kExitData);
}

TEST_F(CliHeadlessTest, AddToAnotherProfileLeavesTheActiveOne) {
  QString other;
  {
    AppController c;
    const QString active = c.activeProfileId();
    other = c.createProfile(QStringLiteral("Side"));
    c.setActiveProfileId(active);
    Request r;
    r.verb = Verb::Add;
    r.text = QStringLiteral("side quest");
    r.profile = QStringLiteral("side");
    const Response resp = execute(c, r, QDateTime::currentDateTime());
    EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
    EXPECT_EQ(c.activeProfileId(), active);
    r.profile = QStringLiteral("private-profile");
    const auto missing = execute(c, r, QDateTime::currentDateTime());
    EXPECT_EQ(missing.exitCode, kExitNotFound);
    EXPECT_FALSE(missing.err.contains(r.profile));
    EXPECT_TRUE(missing.err.contains("--profile"));
    c.flushSave();
  }
  const Snapshot s = reload();
  const int side = findProfile(s, other);
  ASSERT_GE(side, 0);
  ASSERT_EQ(s.profiles.at(side).tasks.size(), 1);
  EXPECT_EQ(s.profiles.at(side).tasks.at(0).title, QStringLiteral("side quest"));
}

// F1-new-2: "+Globex" in the text sends the task there, as quick capture
// does; it used to be cut from the title and the task saved in the active
// profile. An explicit --profile wins, and the CLI says the "+Name" was not
// followed.
TEST_F(CliHeadlessTest, AddFollowsAPlusProfileInTheText) {
  QString globex;
  QString active;
  {
    AppController c;
    active = c.activeProfileId();
    globex = c.createProfile(QStringLiteral("Globex"));
    c.setActiveProfileId(active);
    Request r;
    r.verb = Verb::Add;
    r.text = QStringLiteral("Call vendor tomorrow +Globex");
    Response resp = execute(c, r, QDateTime::currentDateTime());
    EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
    EXPECT_TRUE(resp.out.contains(QStringLiteral(" to Globex: Call vendor"))) << qPrintable(resp.out);
    EXPECT_EQ(c.activeProfileId(), active) << "the CLI does not switch the app";
    r.text = QStringLiteral("Ship it +globex");
    EXPECT_EQ(execute(c, r, QDateTime::currentDateTime()).exitCode, kExitOk);
    // --profile given: it wins, and the note says so.
    r.text = QStringLiteral("Recap +Globex");
    r.profile = active;
    resp = execute(c, r, QDateTime::currentDateTime());
    EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
    EXPECT_TRUE(resp.err.contains(QStringLiteral("--profile"))) << qPrintable(resp.err);
    EXPECT_FALSE(resp.err.contains(QStringLiteral("Globex")));
    EXPECT_FALSE(resp.err.contains(c.activeProfileId()));
    c.flushSave();
  }
  const Snapshot s = reload();
  const int g = findProfile(s, globex);
  const int a = findProfile(s, active);
  ASSERT_GE(g, 0);
  ASSERT_GE(a, 0);
  QStringList inGlobex;
  for(const Task& t : s.profiles.at(g).tasks) {
    inGlobex << t.title;
  }
  EXPECT_EQ(inGlobex, (QStringList{QStringLiteral("Call vendor"), QStringLiteral("Ship it")}));
  ASSERT_EQ(s.profiles.at(a).tasks.size(), 1);
  EXPECT_EQ(s.profiles.at(a).tasks.at(0).title, QStringLiteral("Recap"));
}

// CLI-1: `heap add` with no window used to load a damaged state.json the way
// the window does — quarantine it, promote the newest backup (or an empty
// workspace) — then report "nothing changed". The window opened later found a
// healthy file and no banner, so the rollback went unnoticed. The command line
// now refuses and leaves every file in the data dir as it was.
class CliDamagedStateTest : public CliHeadlessTest {
 protected:
  void TearDown() override {
    const QDir dir(heap::paths::dataDir());
    for(const QString& f : dir.entryList({QStringLiteral("state.corrupt-*.json")}, QDir::Files)) {
      QFile::remove(dir.filePath(f));
    }
    QDir(dir.filePath(QStringLiteral("backups"))).removeRecursively();
    QFile::remove(dataFile());
  }

  // Every file under the data dir with its size and a hash of its contents.
  static std::string dataDirListing() {
    QStringList out;
    QDirIterator it(heap::paths::dataDir(), QDir::Files, QDirIterator::Subdirectories);
    while(it.hasNext()) {
      QFile f(it.next());
      EXPECT_TRUE(f.open(QIODevice::ReadOnly));
      const QByteArray bytes = f.readAll();
      out << QStringLiteral("%1 %2 %3")
                 .arg(it.fileName())
                 .arg(bytes.size())
                 .arg(QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha1).toHex()));
    }
    out.sort();
    return out.join(QChar('\n')).toStdString();
  }

  // A saved profile with one task, a backup of it, then state.json cut short.
  static void damageWithBackup(const QByteArray& replacement = {}) {
    Request add;
    add.verb = Verb::Add;
    add.text = QStringLiteral("before the damage");
    ASSERT_EQ(applyHeadless(add, QDateTime::currentDateTime()).exitCode, kExitOk);
    const QDir backups(QDir(heap::paths::dataDir()).filePath(QStringLiteral("backups")));
    ASSERT_TRUE(QDir().mkpath(backups.path()));
    QFile::remove(backups.filePath(QStringLiteral("state-20261006-102419.json")));
    ASSERT_TRUE(QFile::copy(dataFile(), backups.filePath(QStringLiteral("state-20261006-102419.json"))));
    QFile f(dataFile());
    ASSERT_TRUE(f.open(QIODevice::ReadWrite));
    const QByteArray whole = f.readAll();
    ASSERT_TRUE(f.resize(0));
    f.seek(0);
    f.write(replacement.isNull() ? whole.left(whole.size() / 2) : replacement);
  }
};

TEST_F(CliDamagedStateTest, AddAndDoneRefuseAndTouchNothing) {
  damageWithBackup();
  const std::string before = dataDirListing();

  Request add;
  add.verb = Verb::Add;
  add.text = QStringLiteral("after the damage");
  const Response added = applyHeadless(add, QDateTime::currentDateTime());
  EXPECT_EQ(added.exitCode, kExitData);
  EXPECT_TRUE(added.err.contains(QStringLiteral("damaged"))) << qPrintable(added.err);
  EXPECT_TRUE(added.err.contains(QStringLiteral("open Tabless"))) << qPrintable(added.err);
  EXPECT_FALSE(added.err.contains(QDir::toNativeSeparators(heap::paths::dataDir())));
  QString reason;
  EXPECT_FALSE(readSnapshot(&reason).has_value());
  EXPECT_TRUE(reason.contains("damaged"));
  EXPECT_FALSE(reason.contains(QDir::toNativeSeparators(heap::paths::dataDir())));
  EXPECT_EQ(dataDirListing(), before);

  Request done;
  done.verb = Verb::Done;
  done.taskId = QStringLiteral("TASK-1");
  EXPECT_EQ(applyHeadless(done, QDateTime::currentDateTime()).exitCode, kExitData);
  EXPECT_EQ(dataDirListing(), before);

  // No quarantined copy: recovering is left to the window, which shows it.
  EXPECT_TRUE(QDir(heap::paths::dataDir()).entryList({QStringLiteral("state.corrupt-*.json")}, QDir::Files).isEmpty());
}

TEST_F(CliDamagedStateTest, ValidJsonThatIsNotAStateFileIsDamageToo) {
  damageWithBackup(QByteArrayLiteral("{}"));
  const std::string before = dataDirListing();
  Request add;
  add.verb = Verb::Add;
  add.text = QStringLiteral("after the damage");
  const Response r = applyHeadless(add, QDateTime::currentDateTime());
  EXPECT_EQ(r.exitCode, kExitData);
  EXPECT_TRUE(r.err.contains(QStringLiteral("open Tabless"))) << qPrintable(r.err);
  EXPECT_EQ(dataDirListing(), before);
}

TEST_F(CliDamagedStateTest, QuestionsRefuseAndTouchNothing) {
  damageWithBackup();
  const std::string before = dataDirListing();
  for(const Verb v : {Verb::List, Verb::Today, Verb::Now}) {
    Request r;
    r.verb = v;
    EXPECT_EQ(runQuery(r), std::optional<int>(kExitData));
    EXPECT_EQ(dataDirListing(), before);
  }
}

TEST_F(CliDamagedStateTest, AFreshDataDirStillTakesAnAdd) {
  Request add;
  add.verb = Verb::Add;
  add.text = QStringLiteral("first one");
  const Response r = applyHeadless(add, QDateTime::currentDateTime());
  EXPECT_EQ(r.exitCode, kExitOk) << qPrintable(r.err);
  const Snapshot s = reload();
  const int pi = findProfile(s, QString());
  ASSERT_GE(pi, 0);
  EXPECT_EQ(s.profiles.at(pi).tasks.size(), 1);
}

// ── APP-254: today with overdue, sched / due / est / someday ──────────────

TEST(CliPlanVerbs, AreCommands) {
  EXPECT_EQ(classifyArgs({"sched", "APP-1", "tomorrow"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"due", ".", "fri"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"est", "APP-1", "2h"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"someday", "APP-1"}), Invocation::Command);
}

TEST(CliPlanVerbs, ArgumentsAreTheIdThenTheValue) {
  const ParsedArgs sched = parseArgs({QStringLiteral("sched"), QStringLiteral("."), QStringLiteral("tomorrow"), QStringLiteral("14:00")});
  ASSERT_TRUE(sched.ok) << qPrintable(sched.error);
  EXPECT_EQ(sched.request.verb, Verb::Sched);
  EXPECT_EQ(sched.request.taskId, QStringLiteral("."));
  EXPECT_EQ(sched.request.value, QStringLiteral("tomorrow 14:00"));
  EXPECT_EQ(parseArgs({QStringLiteral("due"), QStringLiteral("APP-1"), QStringLiteral("none")}).request.value, QStringLiteral("none"));
  EXPECT_FALSE(parseArgs({QStringLiteral("sched"), QStringLiteral("APP-1")}).ok);  // no date
  EXPECT_FALSE(parseArgs({QStringLiteral("due")}).ok);                             // no id
  EXPECT_FALSE(parseArgs({QStringLiteral("est"), QStringLiteral("APP-1"), QStringLiteral("soon")}).ok);
  EXPECT_TRUE(parseArgs({QStringLiteral("est"), QStringLiteral("APP-1"), QStringLiteral("1h30m")}).ok);
  EXPECT_TRUE(parseArgs({QStringLiteral("someday"), QStringLiteral("APP-1")}).ok);
  EXPECT_EQ(parseArgs({QStringLiteral("someday"), QStringLiteral("APP-1"), QStringLiteral("OFF")}).request.value, QStringLiteral("off"));
  EXPECT_FALSE(parseArgs({QStringLiteral("someday"), QStringLiteral("APP-1"), QStringLiteral("later")}).ok);
  EXPECT_FALSE(
      parseArgs({QStringLiteral("est"), QStringLiteral("APP-1"), QStringLiteral("2h"), QStringLiteral("--status"), QStringLiteral("x")})
          .ok);
  EXPECT_TRUE(helpText().contains(QStringLiteral("sched <ID> <when>")));
}

TEST(CliPlanVerbs, ValueTravelsToTheWindow) {
  Request r;
  r.verb = Verb::Est;
  r.taskId = QStringLiteral(".");
  r.value = QStringLiteral("2h");
  r.branch = QStringLiteral("APP-1-login");
  r.worktree = QStringLiteral("/local/worktree");
  const Request b = decodeRequest(encodeRequest(r)).value_or(Request{});
  EXPECT_EQ(b.verb, Verb::Est);
  EXPECT_EQ(b.taskId, QStringLiteral("."));
  EXPECT_EQ(b.value, QStringLiteral("2h"));
  EXPECT_EQ(b.branch, r.branch);
  EXPECT_EQ(b.worktree, r.worktree);
}

TEST(CliPlanVerbs, EstimatesAndDurations) {
  EXPECT_EQ(parseEstimate(QStringLiteral("2h")), 120);
  EXPECT_EQ(parseEstimate(QStringLiteral("90m")), 90);
  EXPECT_EQ(parseEstimate(QStringLiteral("1.5h")), 90);
  EXPECT_EQ(parseEstimate(QStringLiteral("1,5ч")), 90);
  EXPECT_EQ(parseEstimate(QStringLiteral("1h30m")), 90);
  EXPECT_EQ(parseEstimate(QStringLiteral("~45мин")), 45);
  EXPECT_EQ(parseEstimate(QStringLiteral("none")), 0);
  EXPECT_EQ(parseEstimate(QStringLiteral("soon")), -1);
  EXPECT_EQ(parseEstimate(QStringLiteral("0m")), -1);
  // A bare number is minutes (A4-19).
  EXPECT_EQ(parseEstimate(QStringLiteral("90")), 90);
  EXPECT_EQ(parseEstimate(QStringLiteral("~25")), 25);
  EXPECT_EQ(parseEstimate(QStringLiteral("99999")), -1);
  EXPECT_EQ(humanMinutes(120, QStringLiteral("en")), QStringLiteral("2h"));
  EXPECT_EQ(humanMinutes(90, QStringLiteral("en")), QStringLiteral("1h 30m"));
  EXPECT_EQ(humanMinutes(45, QStringLiteral("ru")), QStringLiteral("45м"));
}

TEST(CliPlanVerbs, DotIsTheTaskOfTheBranch) {
  const Snapshot s = twoProfiles();
  QString why;
  const TaskRef hit = resolveTaskArg(s, QStringLiteral("."), QStringLiteral("feature/APP-2-search"), &why);
  ASSERT_TRUE(hit.found()) << qPrintable(why);
  EXPECT_EQ(s.profiles.at(hit.profile).tasks.at(hit.task).id, QStringLiteral("APP-2"));
  EXPECT_FALSE(resolveTaskArg(s, QStringLiteral("."), QString(), &why).found());
  EXPECT_TRUE(why.contains(QStringLiteral("git branch")));
  EXPECT_FALSE(resolveTaskArg(s, QStringLiteral("."), QStringLiteral("private-branch"), &why).found());
  EXPECT_TRUE(why.contains(QStringLiteral("current branch")));
  EXPECT_FALSE(why.contains(QStringLiteral("private-branch")));
  EXPECT_TRUE(resolveTaskArg(s, QStringLiteral("home-1"), QString(), &why).found());
}

TEST(CliToday, OverdueComesFirstInItsOwnGroup) {
  const QDate today(2026, 10, 6);
  Snapshot s;
  s.activeProfileId = QStringLiteral("w");
  ProfileData p{QStringLiteral("w"), QStringLiteral("W"), {}, columns()};
  p.tasks = {mkTask("T-1", "doing", "prog"),
             mkTask("T-2", "late", "todo"),
             mkTask("T-3", "late and doing", "prog"),
             mkTask("T-4", "late but done", "done"),
             mkTask("T-5", "late but archived", "todo"),
             mkTask("T-6", "scheduled yesterday", "todo")};
  p.tasks[1].dueAt = QDateTime(today.addDays(-2), QTime(0, 0));
  p.tasks[2].dueAt = QDateTime(today.addDays(-1), QTime(18, 0));
  p.tasks[2].dueHasTime = true;
  p.tasks[3].dueAt = QDateTime(today.addDays(-1), QTime(0, 0));
  p.tasks[4].dueAt = QDateTime(today.addDays(-1), QTime(0, 0));
  p.tasks[4].archived = true;
  p.tasks[5].scheduledAt = QDateTime(today.addDays(-1), QTime(10, 0));
  s.profiles.append(p);

  QStringList overdue;
  for(const int r : overdueTasks(p, today)) {
    overdue << p.tasks.at(r).id;
  }
  EXPECT_EQ(overdue, (QStringList{QStringLiteral("T-2"), QStringLiteral("T-3")}));
  QStringList rest;
  for(const int r : todayTasks(p, today)) {
    rest << p.tasks.at(r).id;
  }
  EXPECT_EQ(rest, QStringList{QStringLiteral("T-1")});  // an overdue one is not listed twice

  Request r;
  r.verb = Verb::Today;
  const QDateTime now(today, QTime(9, 0));
  const QString text = answer(s, r, now).out;
  const QStringList lines = text.split(QChar('\n'));
  ASSERT_GE(lines.size(), 6) << qPrintable(text);
  EXPECT_EQ(lines.at(0), QStringLiteral("Overdue"));
  EXPECT_TRUE(lines.at(1).startsWith(QStringLiteral("T-2"))) << qPrintable(text);
  EXPECT_TRUE(lines.at(2).startsWith(QStringLiteral("T-3"))) << qPrintable(text);
  EXPECT_EQ(lines.at(3), QString());
  EXPECT_EQ(lines.at(4), QStringLiteral("Today"));
  EXPECT_TRUE(lines.at(5).startsWith(QStringLiteral("T-1"))) << qPrintable(text);

  s.language = QStringLiteral("ru");
  EXPECT_TRUE(answer(s, r, now).out.startsWith(QStringLiteral("Просрочено\n")));

  r.json = true;
  const QJsonArray arr = QJsonDocument::fromJson(answer(s, r, now).out.toUtf8()).array();
  ASSERT_EQ(arr.size(), 3);
  EXPECT_TRUE(arr.at(0).toObject().value(QStringLiteral("overdue")).toBool());
  EXPECT_TRUE(arr.at(1).toObject().value(QStringLiteral("overdue")).toBool());
  EXPECT_FALSE(arr.at(2).toObject().value(QStringLiteral("overdue")).toBool());

  // Nothing overdue: no headings, the list as before.
  s.profiles[0].tasks.remove(1, 2);
  r.json = false;
  EXPECT_TRUE(answer(s, r, now).out.startsWith(QStringLiteral("T-1"))) << qPrintable(answer(s, r, now).out);
}

TEST(CliToday, ThePlanAndDeadlineKeepTheirLabelsAndTheirGroup) {
  const QDate today(2026, 10, 6);
  const QDateTime now(today, QTime(9, 0));
  Snapshot s;
  s.activeProfileId = QStringLiteral("w");
  ProfileData p{QStringLiteral("w"), QStringLiteral("W"), {}, columns()};
  p.tasks = {mkTask("A", "Trace\r\nfrom device", "todo"), mkTask("B", "Ship", "todo"), mkTask("C", "Triage", "todo")};
  p.tasks[0].dueAt = today.addDays(-1).startOfDay();
  p.tasks[0].scheduledAt = QDateTime(today, QTime(10, 30));
  p.tasks[0].scheduledHasTime = true;
  p.tasks[1].dueAt = today.startOfDay();
  p.tasks[1].scheduledAt = today.startOfDay();
  p.tasks[2].scheduledAt = today.startOfDay();
  p.tasks[2].dueAt = today.startOfDay();
  p.tasks[2].dueHasTime = true;
  s.profiles.append(p);
  Request r;
  r.verb = Verb::Today;
  const auto lines = answer(s, r, now).out.split(QChar('\n'));
  ASSERT_EQ(lines.size(), 7);
  EXPECT_EQ(lines.at(0), QStringLiteral("Overdue"));
  EXPECT_TRUE(lines.at(1).contains(QStringLiteral("Trace from device  (planned 2026-10-06 10:30)  (due 2026-10-05)")));
  EXPECT_EQ(lines.at(3), QStringLiteral("Today"));
  EXPECT_TRUE(lines.at(4).contains(QStringLiteral("Ship  (planned and due 2026-10-06)")));
  EXPECT_TRUE(lines.at(5).contains(QStringLiteral("Triage  (planned 2026-10-06)  (due 2026-10-06 00:00)")));
  s.language = QStringLiteral("ru");
  r.verb = Verb::List;
  const auto ru = answer(s, r, now).out;
  EXPECT_TRUE(ru.contains(QStringLiteral("(план 2026-10-06 10:30)  (срок 2026-10-05)")));
  EXPECT_TRUE(ru.contains(QStringLiteral("(план и срок 2026-10-06)")));
  r.json = true;
  const auto data = QJsonDocument::fromJson(answer(s, r, now).out.toUtf8()).array();
  ASSERT_EQ(data.size(), 3);
  EXPECT_EQ(data.at(0).toObject().value("title").toString(), p.tasks[0].title);
}

TEST(CliToday, AStandaloneReminderUsesItsLocalInstantWithoutBecomingAPlan) {
  const auto clock = QDateTime::fromString("2026-10-06T00:15:00+14:00", Qt::ISODate);
  const auto local = clock.toLocalTime();
  ProfileData p{QStringLiteral("w"), QStringLiteral("Work"), {}, columns()};
  p.tasks = {mkTask("A", "Review"), mkTask("B", "Ordinary alert"), mkTask("C", "Without time")};
  p.tasks[0].local.reminder = true;
  p.tasks[0].local.remindAt = clock;
  p.tasks[1].local.remindAt = clock;
  p.tasks[2].local.reminder = true;
  EXPECT_EQ(todayTasks(p, local.date()), QVector<int>{0});
  EXPECT_TRUE(todayTasks(p, local.date().addDays(1)).isEmpty());
  const auto listed = taskLines(p, {0, 1, 2}, QStringLiteral("en"));
  EXPECT_TRUE(listed.contains(QStringLiteral("Review  (reminder %1)").arg(local.toString("yyyy-MM-dd HH:mm"))));
  EXPECT_TRUE(listed.contains(QStringLiteral("Ordinary alert\n")));
  EXPECT_TRUE(listed.contains(QStringLiteral("Without time  (reminder without a time)")));
  EXPECT_FALSE(listed.contains("planned"));
  const auto listedRu = taskLines(p, {0}, QStringLiteral("ru"));
  EXPECT_TRUE(listedRu.contains(QStringLiteral("напоминание %1").arg(local.toString("yyyy-MM-dd HH:mm"))));
  const auto json = taskJson(p, p.tasks[0], local);
  EXPECT_TRUE(json.value("reminder").toBool());
  EXPECT_EQ(json.value("remindAt").toString(), clock.toString(Qt::ISODate));
  EXPECT_TRUE(json.value("scheduledAt").isNull());
  EXPECT_TRUE(json.value("dueAt").isNull());
  EXPECT_FALSE(taskJson(p, p.tasks[1], local).contains("reminder"));
  EXPECT_TRUE(taskJson(p, p.tasks[2], local).value("remindAt").isNull());
}

TEST(CliSnapshot, ReadsTheLanguage) {
  QJsonObject root;
  root.insert(QStringLiteral("schemaVersion"), heap::state::kSchemaVersion);
  root.insert(QStringLiteral("profiles"), QJsonArray{});
  root.insert(QStringLiteral("settings"), QJsonObject{{QStringLiteral("language"), QStringLiteral("ru")}});
  EXPECT_EQ(snapshotFromState(root).value_or(Snapshot{}).language, QStringLiteral("ru"));
  root.insert(QStringLiteral("settings"), QJsonObject{});
  EXPECT_EQ(snapshotFromState(root).value_or(Snapshot{}).language, QStringLiteral("en"));
}

TEST_F(CliHeadlessTest, SchedDueEstSomedayChangeTheTask) {
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 0));  // a Tuesday
  {
    AppController c;
    Request add;
    add.verb = Verb::Add;
    add.text = QStringLiteral("write the report");
    ASSERT_EQ(execute(c, add, now).exitCode, kExitOk);

    Request r;
    r.taskId = QStringLiteral("TASK-1");
    r.verb = Verb::Sched;
    r.value = QStringLiteral("tomorrow 14:00");
    Response resp = execute(c, r, now);
    EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
    EXPECT_EQ(resp.out, QStringLiteral("TASK-1: Planned for Wed, Oct 7, 14:00\n"));
    EXPECT_EQ(execute(c, r, now).out, QStringLiteral("TASK-1: No changes\n"));

    r.verb = Verb::Due;
    r.value = QStringLiteral("2026-10-09");
    resp = execute(c, r, now);
    EXPECT_EQ(resp.out, QStringLiteral("TASK-1: Due Fri, Oct 9\n")) << qPrintable(resp.err);

    r.verb = Verb::Est;
    r.value = QStringLiteral("1h30m");
    EXPECT_EQ(execute(c, r, now).out, QStringLiteral("TASK-1: estimate 1h 30m\n"));

    r.verb = Verb::Sched;
    r.value = QStringLiteral("tomorrow or never");  // words left over: refused, nothing guessed
    const auto invalid = execute(c, r, now);
    EXPECT_EQ(invalid.exitCode, kExitUsage);
    EXPECT_FALSE(invalid.err.contains(r.value));
    EXPECT_TRUE(invalid.err.contains("date"));

    r.verb = Verb::Someday;
    r.value.clear();
    r.json = true;
    resp = execute(c, r, now);
    const QJsonObject o = QJsonDocument::fromJson(resp.out.toUtf8()).object();
    EXPECT_TRUE(o.value(QStringLiteral("changed")).toBool()) << qPrintable(resp.out);
    EXPECT_TRUE(o.value(QStringLiteral("someday")).toBool());
    EXPECT_EQ(o.value(QStringLiteral("estimateMinutes")).toInt(), 90);

    r.taskId = QStringLiteral("NOPE-1");
    EXPECT_EQ(execute(c, r, now).exitCode, kExitNotFound);
    c.flushSave();
  }
  const Snapshot s = reload();
  const TaskRef ref = findTask(s, QStringLiteral("TASK-1"), 0);
  ASSERT_TRUE(ref.found());
  const Task& t = s.profiles.at(ref.profile).tasks.at(ref.task);
  EXPECT_EQ(t.scheduledAt, QDateTime(QDate(2026, 10, 7), QTime(14, 0)));
  EXPECT_TRUE(t.scheduledHasTime);
  EXPECT_EQ(t.dueAt.date(), QDate(2026, 10, 9));
  EXPECT_FALSE(t.dueHasTime);
  EXPECT_EQ(t.estimateMinutes, 90);
  EXPECT_TRUE(t.someday);
}

TEST_F(CliHeadlessTest, DotFollowsTheBranchAndNoneClears) {
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 0));
  AppController c;
  Request add;
  add.verb = Verb::Add;
  add.text = QStringLiteral("login page tomorrow");
  ASSERT_EQ(execute(c, add, now).exitCode, kExitOk);

  Request r;
  r.verb = Verb::Sched;
  r.taskId = QStringLiteral(".");
  r.value = QStringLiteral("none");
  r.branch = QStringLiteral("feature/TASK-1-login");
  const Response resp = execute(c, r, now);
  EXPECT_EQ(resp.out, QStringLiteral("TASK-1: Removed the planned date\n")) << qPrintable(resp.err);
  EXPECT_FALSE(c.taskById(QStringLiteral("TASK-1")).value(QStringLiteral("scheduledAt")).toDateTime().isValid());

  r.branch = QStringLiteral("main");
  const Response miss = execute(c, r, now);
  EXPECT_EQ(miss.exitCode, kExitNotFound);
  EXPECT_TRUE(miss.err.contains(QStringLiteral("--profile"))) << qPrintable(miss.err);
  EXPECT_FALSE(miss.err.contains(r.branch));

  r.verb = Verb::Someday;
  r.taskId = QStringLiteral("TASK-1");
  r.value = QStringLiteral("off");
  EXPECT_EQ(execute(c, r, now).out, QStringLiteral("TASK-1: No changes\n"));
}

TEST_F(CliHeadlessTest, SyncRepliesOnlyAfterTheWorkerAndSaveFinish) {
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto remote = QDir(tmp.path()).filePath("sync.git");
  ASSERT_EQ(QProcess::execute(git, {"init", "--bare", remote}), 0);

  AppController c;
  c.setGitSyncRemote(remote);
  const auto now = QDateTime::currentDateTime();
  const auto addTask = parseArgs({"add", "Verify async sync"});
  ASSERT_TRUE(addTask.ok);
  ASSERT_EQ(execute(c, addTask.request, now).exitCode, kExitOk);
  const auto pending = parseArgs({"sync", "--json"});
  ASSERT_TRUE(pending.ok);
  const auto denied = execute(c, pending.request, now);
  EXPECT_EQ(denied.exitCode, kExitData);
  EXPECT_TRUE((denied.err + denied.out).contains("--all-profiles"));
  EXPECT_FALSE(c.gitSyncStatus().value("syncing").toBool());
  EXPECT_FALSE(parseArgs({"list", "--all-profiles"}).ok);
  EXPECT_FALSE(parseArgs({"sync", "--profile", "work", "--all-profiles"}).ok);
  const auto sync = parseArgs({"sync", "--all-profiles", "--json"});
  ASSERT_TRUE(sync.ok);
  const auto transmitted = decodeRequest(encodeRequest(sync.request));
  if(!transmitted) {
    FAIL() << "Expected transmitted to contain a value";
  }
  EXPECT_EQ(transmitted->value, QStringLiteral("all-profiles"));
  bool serviced = false;
  QTimer::singleShot(0, &c, [&] {
    serviced = c.gitSyncStatus().value("syncing").toBool();
  });
  const auto result = execute(c, sync.request, now);
  EXPECT_TRUE(serviced);
  EXPECT_FALSE(c.gitSyncStatus().value("syncing").toBool());
  ASSERT_EQ(result.exitCode, kExitOk) << result.err.toStdString();
  const auto fields = QJsonDocument::fromJson(result.out.toUtf8()).object();
  EXPECT_TRUE(fields.value("ok").toBool());
  EXPECT_FALSE(fields.value("lastSyncedAt").toString().isEmpty());
  EXPECT_FALSE(result.out.contains(remote));
  EXPECT_TRUE(c.gitSyncStatus().value("needsReview").toBool());
  EXPECT_EQ(QProcess::execute(git, {"--git-dir", remote, "rev-list", "--all", "--max-count=1"}), 0);
  c.setGitSyncRemote(QDir(tmp.path()).filePath("private-missing.git"));
  const auto failed = execute(c, sync.request, now);
  EXPECT_EQ(failed.exitCode, kExitData);
  EXPECT_FALSE(failed.err.isEmpty());
  const auto error = QJsonDocument::fromJson(failed.out.toUtf8()).object().value("error").toString();
  EXPECT_FALSE(error.isEmpty());
  EXPECT_TRUE(failed.err.contains(error));
  EXPECT_FALSE((failed.err + failed.out).contains("private-missing"));
  EXPECT_FALSE((failed.err + failed.out).contains(tmp.path()));
  EXPECT_FALSE(c.gitSyncStatus().value("syncing").toBool());
}

TEST_F(CliHeadlessTest, SyncErrorsNeverQuoteFilesFromTheRemote) {
  const QString git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir remote;
  ASSERT_TRUE(remote.isValid());
  ASSERT_EQ(QProcess::execute(git, {"-c", "init.defaultBranch=main", "init", "--quiet", remote.path()}), 0);
  ASSERT_TRUE(QDir(remote.path()).mkdir("profiles"));
  // A missing event list would stop validation before the private path is read.
  QFile events(remote.filePath("events.json"));
  ASSERT_TRUE(events.open(QIODevice::WriteOnly));
  const auto content = heap::sync::SyncSerializer::serializeEvents({});
  ASSERT_EQ(events.write(content), content.size());
  events.close();
  QFile invalid(remote.filePath("profiles/private-project.json"));
  ASSERT_TRUE(invalid.open(QIODevice::WriteOnly));
  ASSERT_GT(invalid.write("invalid profile"), 0);
  invalid.close();
  ASSERT_EQ(QProcess::execute(git, {"-C", remote.path(), "add", "profiles", "events.json"}), 0);
  ASSERT_EQ(QProcess::execute(git,
                              {"-C",
                               remote.path(),
                               "-c",
                               "user.name=Test",
                               "-c",
                               "user.email=test@example.invalid",
                               "-c",
                               "commit.gpgSign=false",
                               "commit",
                               "--quiet",
                               "-m",
                               "malformed fixture"}),
            0);

  AppController c;
  c.setGitSyncRemote(remote.path());
  const auto parsed = parseArgs({"sync", "--all-profiles", "--json"});
  ASSERT_TRUE(parsed.ok);
  const Response result = execute(c, parsed.request, QDateTime::currentDateTime());
  EXPECT_EQ(result.exitCode, kExitData);
  const auto fields = QJsonDocument::fromJson(result.out.toUtf8()).object();
  EXPECT_FALSE(fields.value("ok").toBool(true));
  const auto error = fields.value("error").toString();
  EXPECT_TRUE(error.contains("Invalid profile"));
  EXPECT_TRUE(result.err.contains(error));
  EXPECT_FALSE((result.err + result.out).contains("private-project"));
  EXPECT_FALSE((result.err + result.out).contains(remote.path()));
}

TEST_F(CliHeadlessTest, AllProfilesNeverGrantsFileAccessAndTurningItOffRetainsBothCopies) {
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto remote = tmp.filePath("sync.git");
  ASSERT_EQ(QProcess::execute(git, {"init", "--bare", remote}), 0);
  const auto stored = [&]() {
    // The bare repository's HEAD follows the machine's init.defaultBranch.
    // Tabless creates main on the first write to an empty repository.
    QProcess tree;
    tree.start(git, {"--git-dir", remote, "ls-tree", "-r", "--name-only", "refs/heads/main", "--", "attachments"});
    EXPECT_TRUE(tree.waitForFinished(10000));
    EXPECT_EQ(tree.exitCode(), 0) << tree.readAllStandardError().toStdString();
    return QString::fromUtf8(tree.readAllStandardOutput()).trimmed();
  };
  AppController app;
  const heap::attachments::Store files(app.attachmentsDir());
  const auto first = files.addBytes("server log", "trace.log", "text/plain");
  const auto second = files.addBytes("extra", "next.log", "text/plain");
  ASSERT_TRUE(first.ok());
  ASSERT_TRUE(second.ok());
  auto card = mkTask("FILE-44", "Server logs");
  card.attachments = {first.attachment};
  app.tasks()->upsert(card);
  app.setGitSyncRemote(remote);
  app.setGitSyncFiles(true);
  ASSERT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
  const auto once = parseArgs({"sync", "--all-profiles", "--json"}).request;
  const auto approved = parseArgs({"sync", "--json"}).request;
  const auto now = QDateTime::currentDateTime();
  auto result = execute(app, once, now);
  auto fields = QJsonDocument::fromJson(result.out.toUtf8()).object();
  EXPECT_EQ(result.exitCode, kExitData);
  EXPECT_TRUE(fields.value("attachmentReviewRequired").toBool());
  EXPECT_EQ(fields.value("filesSkipped").toInt(), 1);
  EXPECT_FALSE(fields.value("lastSyncedAt").toString().isEmpty());
  EXPECT_TRUE(stored().isEmpty());
  EXPECT_TRUE(files.contains(first.attachment.id));
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());

  app.approveGitSync(app.gitSyncStatus().value("scope").toString(), true);
  result = execute(app, approved, now);
  ASSERT_EQ(result.exitCode, kExitOk) << result.err.toStdString();
  EXPECT_EQ(stored(), QStringLiteral("attachments/") + first.attachment.id);
  app.setGitSyncFiles(false);
  card.attachments.append(second.attachment);
  app.tasks()->upsert(card);
  result = execute(app, once, now);
  fields = QJsonDocument::fromJson(result.out.toUtf8()).object();
  EXPECT_EQ(result.exitCode, kExitData);
  EXPECT_FALSE(fields.value("attachmentReviewRequired").toBool());
  EXPECT_EQ(fields.value("filesSkipped").toInt(), 2);
  EXPECT_EQ(stored(), QStringLiteral("attachments/") + first.attachment.id);
  EXPECT_TRUE(files.contains(first.attachment.id));
  EXPECT_TRUE(files.contains(second.attachment.id));
}

TEST(CliStandup, IncludesPreviousWorkDaySessionsAndPlannedTasksOnlyFromTheRequestedProfile) {
  const QDateTime now(QDate(2027, 1, 4), QTime(9, 0));  // Monday
  auto s = twoProfiles();
  s.workDays = QVariantList{1, 2, 3, 4};
  auto& p = s.profiles.first();
  const auto thursday = now.addDays(-4);
  p.tasks[0].local.sessions.append({QStringLiteral("work"), thursday, thursday.addSecs(1800), 0});
  p.tasks[1].scheduledAt = now.addSecs(600);
  p.tasks.append(mkTask("APP-3", "no evidence", "done"));
  p.tasks.append(mkTask("APP-4", "released", "done"));
  p.tasks.last().statusChangedAt = thursday;
  CalEvent meeting;
  meeting.id = "rotation";
  meeting.profileId = p.id;
  meeting.title = "Rotation";
  meeting.date = thursday.date();
  meeting.start = 11;
  meeting.end = 12;
  meeting.rrule = "FREQ=DAILY;COUNT=7";
  s.events.append(meeting);
  meeting.id = "other";
  meeting.title = "PRIVATE-MARKER";
  meeting.profileId = "home";
  s.events.append(meeting);
  Request r;
  r.verb = Verb::Standup;
  r.json = true;
  const auto response = answer(s, r, now);
  const auto j = QJsonDocument::fromJson(response.out.toUtf8()).object();
  EXPECT_EQ(j.value("previousDay").toString(), "2026-12-31");
  EXPECT_EQ(j.value("done").toArray().size(), 1);
  EXPECT_EQ(j.value("active").toArray().size(), 1);
  r.json = false;
  const auto draft = answer(s, r, now).out.trimmed();
  EXPECT_EQ(draft, j.value("draft").toString());
  EXPECT_TRUE(draft.contains("login"));
  EXPECT_TRUE(draft.contains("released"));
  EXPECT_TRUE(draft.contains("search"));
  EXPECT_EQ(draft.count("Rotation"), 2);
  EXPECT_FALSE(draft.contains("PRIVATE-MARKER"));
  EXPECT_FALSE(draft.contains("no evidence"));
}

TEST_F(CliHeadlessTest, Cli012BarStatusStandupFocusSync) {
  const QDateTime now = QDateTime::currentDateTime();
  AppController c;

  Request add1;
  add1.verb = Verb::Add;
  add1.text = QStringLiteral("ship parser fix");
  ASSERT_EQ(execute(c, add1, now).exitCode, kExitOk);
  c.moveTask(QStringLiteral("TASK-1"), QStringLiteral("prog"));

  Request add2;
  add2.verb = Verb::Add;
  add2.text = QStringLiteral("verify migration");
  ASSERT_EQ(execute(c, add2, now).exitCode, kExitOk);
  c.moveTask(QStringLiteral("TASK-2"), QStringLiteral("done"));

  // status / now --format bar
  const ParsedArgs statusParsed = parseArgs({QStringLiteral("status")});
  ASSERT_TRUE(statusParsed.ok) << qPrintable(statusParsed.error);
  Request barReq = statusParsed.request;
  barReq.branch = QStringLiteral("feature/TASK-1-parser");
  const Response barResp = execute(c, barReq, now);
  EXPECT_EQ(barResp.exitCode, kExitOk);
  EXPECT_TRUE(barResp.out.contains(QStringLiteral("TASK-1"))) << qPrintable(barResp.out);

  // standup (text + json)
  const ParsedArgs stParsed = parseArgs({QStringLiteral("standup"), QStringLiteral("--json")});
  ASSERT_TRUE(stParsed.ok) << qPrintable(stParsed.error);
  const Response stJson = execute(c, stParsed.request, now);
  EXPECT_EQ(stJson.exitCode, kExitOk);
  const QJsonObject obj = QJsonDocument::fromJson(stJson.out.toUtf8()).object();
  EXPECT_EQ(obj.value(QStringLiteral("done")).toArray().size(), 1);
  EXPECT_EQ(obj.value(QStringLiteral("active")).toArray().size(), 1);
  EXPECT_EQ(obj.value(QStringLiteral("draft")).toString(), c.standupDraftFor(now.date()));

  Request stTextReq;
  stTextReq.verb = Verb::Standup;
  const Response stText = execute(c, stTextReq, now);
  EXPECT_TRUE(stText.out.contains(QStringLiteral("TASK-2")));
  EXPECT_TRUE(stText.out.contains(QStringLiteral("TASK-1")));

  // focus start / status / stop
  const ParsedArgs fStart = parseArgs({QStringLiteral("focus"), QStringLiteral("start"), QStringLiteral("TASK-1")});
  ASSERT_TRUE(fStart.ok);
  EXPECT_EQ(execute(c, fStart.request, now).exitCode, kExitOk);
  EXPECT_TRUE(c.immersion());
  const ParsedArgs fStop = parseArgs({QStringLiteral("focus"), QStringLiteral("stop")});
  ASSERT_TRUE(fStop.ok);
  EXPECT_EQ(execute(c, fStop.request, now).exitCode, kExitOk);
  EXPECT_FALSE(c.immersion());

  // sync fails cleanly with kExitData when remote is not configured
  const ParsedArgs syncParsed = parseArgs({QStringLiteral("sync")});
  ASSERT_TRUE(syncParsed.ok);
  EXPECT_EQ(execute(c, syncParsed.request, now).exitCode, kExitData);
}

int main(int argc, char** argv) {
  QStandardPaths::setTestModeEnabled(true);
  const QCoreApplication app(argc, argv);
  const QTemporaryDir data;
  heap::paths::setDataDir(data.path());
  AppController::setHeadless(true);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
