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
#include "platform/Paths.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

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
  EXPECT_EQ(p.error, QStringLiteral("unknown command 'frobnicate'"));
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
  EXPECT_EQ(branchAt(root.filePath(QStringLiteral("repo/src/deep"))), QStringLiteral("feature/APP-2-search"));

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
  EXPECT_EQ(branchAt(root.filePath(QStringLiteral("wt"))), QStringLiteral("APP-1-login"));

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
  EXPECT_TRUE(parseArgs({"note", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "hello", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "--stdin", "--title", "  "}).ok);
  EXPECT_FALSE(parseArgs({"note", "hello", "--title", "test"}).ok);
  EXPECT_FALSE(parseArgs({"add", "--stdin"}).ok);
  EXPECT_FALSE(parseArgs({"note", "hello"}).request.stdinLog);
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
  EXPECT_TRUE(execute(c, r, now).out.startsWith(QStringLiteral("INC-100: when"))) << qPrintable(execute(c, r, now).out);
  r.verb = Verb::Done;
  r.value.clear();
  resp = execute(c, r, now);
  EXPECT_EQ(resp.exitCode, kExitOk) << qPrintable(resp.err);
  EXPECT_TRUE(resp.out.startsWith(QStringLiteral("Done INC-100"))) << qPrintable(resp.out);
  EXPECT_TRUE(execute(c, r, now).out.contains(QStringLiteral("INC-100")));
  r.verb = Verb::Open;
  EXPECT_TRUE(execute(c, r, now).out.contains(QStringLiteral("INC-100")));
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
    r.profile = QStringLiteral("nowhere");
    EXPECT_EQ(execute(c, r, QDateTime::currentDateTime()).exitCode, kExitNotFound);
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
    EXPECT_TRUE(resp.err.contains(QStringLiteral("+Globex not followed"))) << qPrintable(resp.err);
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
  const Request b = decodeRequest(encodeRequest(r)).value_or(Request{});
  EXPECT_EQ(b.verb, Verb::Est);
  EXPECT_EQ(b.taskId, QStringLiteral("."));
  EXPECT_EQ(b.value, QStringLiteral("2h"));
  EXPECT_EQ(b.branch, r.branch);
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
  EXPECT_FALSE(resolveTaskArg(s, QStringLiteral("."), QStringLiteral("main"), &why).found());
  EXPECT_TRUE(why.contains(QStringLiteral("main")));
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
    EXPECT_EQ(resp.out, QStringLiteral("TASK-1: when → Wed, Oct 7, 14:00\n"));
    EXPECT_EQ(execute(c, r, now).out, QStringLiteral("TASK-1: already so\n"));

    r.verb = Verb::Due;
    r.value = QStringLiteral("2026-10-09");
    resp = execute(c, r, now);
    EXPECT_EQ(resp.out, QStringLiteral("TASK-1: due → Fri, Oct 9\n")) << qPrintable(resp.err);

    r.verb = Verb::Est;
    r.value = QStringLiteral("1h30m");
    EXPECT_EQ(execute(c, r, now).out, QStringLiteral("TASK-1: estimate 1h 30m\n"));

    r.verb = Verb::Sched;
    r.value = QStringLiteral("tomorrow or never");  // words left over: refused, nothing guessed
    EXPECT_EQ(execute(c, r, now).exitCode, kExitUsage);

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
  EXPECT_EQ(resp.out, QStringLiteral("TASK-1: no longer planned for a day\n")) << qPrintable(resp.err);
  EXPECT_FALSE(c.taskById(QStringLiteral("TASK-1")).value(QStringLiteral("scheduledAt")).toDateTime().isValid());

  r.branch = QStringLiteral("main");
  const Response miss = execute(c, r, now);
  EXPECT_EQ(miss.exitCode, kExitNotFound);
  EXPECT_TRUE(miss.err.contains(QStringLiteral("main"))) << qPrintable(miss.err);

  r.verb = Verb::Someday;
  r.taskId = QStringLiteral("TASK-1");
  r.value = QStringLiteral("off");
  EXPECT_EQ(execute(c, r, now).out, QStringLiteral("TASK-1: already so\n"));
}

TEST_F(CliHeadlessTest, Cli012BarStatusStandupFocusSync) {
  const QDateTime now(QDate(2026, 10, 6), QTime(9, 0));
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

TEST(CliCrudVerbs, ClassifyAndChangesData) {
  EXPECT_EQ(classifyArgs({"show", "APP-1"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"move", "APP-1", "done"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"edit", "APP-1", "--title", "x"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"delete", "APP-1", "--yes"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"search", "login"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"profile", "list"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"log", "msg"}), Invocation::Command);
  EXPECT_EQ(classifyArgs({"seen", "err"}), Invocation::Command);

  EXPECT_TRUE(changesData(Verb::Log));
  EXPECT_TRUE(changesData(Verb::Seen));
  EXPECT_TRUE(changesData(Verb::Move));
  EXPECT_TRUE(changesData(Verb::Edit));
  EXPECT_TRUE(changesData(Verb::Delete));
  EXPECT_TRUE(changesData(Verb::Profile));
  EXPECT_FALSE(changesData(Verb::Show));
  EXPECT_FALSE(changesData(Verb::Search));
}

TEST(CliCrudVerbs, ShowSearchProfileListFromSnapshot) {
  const Snapshot s = twoProfiles();
  const QDateTime now(QDate(2026, 10, 10), QTime(10, 0));

  const ParsedArgs showP = parseArgs({QStringLiteral("show"), QStringLiteral("APP-1"), QStringLiteral("--json")});
  ASSERT_TRUE(showP.ok) << qPrintable(showP.error);
  const Response showR = answer(s, showP.request, now);
  EXPECT_EQ(showR.exitCode, kExitOk);
  EXPECT_EQ(QJsonDocument::fromJson(showR.out.toUtf8()).object().value(QStringLiteral("title")).toString(), QStringLiteral("login"));

  const ParsedArgs searchP = parseArgs({QStringLiteral("search"), QStringLiteral("taxes")});
  ASSERT_TRUE(searchP.ok) << qPrintable(searchP.error);
  const Response searchR = answer(s, searchP.request, now);
  EXPECT_EQ(searchR.exitCode, kExitOk);
  EXPECT_TRUE(searchR.out.contains(QStringLiteral("HOME-1")));
  EXPECT_FALSE(searchR.out.contains(QStringLiteral("APP-1")));

  const ParsedArgs profP = parseArgs({QStringLiteral("profile"), QStringLiteral("list"), QStringLiteral("--json")});
  ASSERT_TRUE(profP.ok) << qPrintable(profP.error);
  const Response profR = answer(s, profP.request, now);
  EXPECT_EQ(profR.exitCode, kExitOk);
  EXPECT_EQ(QJsonDocument::fromJson(profR.out.toUtf8()).array().size(), 2);
}

TEST(CliCrudVerbs, MoveEditDeleteAndProfileSwitchRoundTrip) {
  const QDateTime now(QDate(2026, 10, 10), QTime(10, 0));
  AppController c;
  const ParsedArgs addP = parseArgs({QStringLiteral("add"), QStringLiteral("crud target")});
  ASSERT_TRUE(addP.ok);
  ASSERT_EQ(execute(c, addP.request, now).exitCode, kExitOk);
  const QString id = c.tasks()->items().constLast().id;

  const ParsedArgs editP = parseArgs({QStringLiteral("edit"),
                                      id,
                                      QStringLiteral("--title"),
                                      QStringLiteral("renamed"),
                                      QStringLiteral("--priority"),
                                      QStringLiteral("p0"),
                                      QStringLiteral("--desc"),
                                      QStringLiteral("details")});
  ASSERT_TRUE(editP.ok) << qPrintable(editP.error);
  EXPECT_EQ(execute(c, editP.request, now).exitCode, kExitOk);
  EXPECT_EQ(c.taskById(id).value(QStringLiteral("title")).toString(), QStringLiteral("renamed"));
  EXPECT_EQ(c.taskById(id).value(QStringLiteral("priority")).toString(), QStringLiteral("P0"));

  const ParsedArgs moveP = parseArgs({QStringLiteral("move"), id, QStringLiteral("prog")});
  ASSERT_TRUE(moveP.ok) << qPrintable(moveP.error);
  EXPECT_EQ(execute(c, moveP.request, now).exitCode, kExitOk);
  EXPECT_EQ(c.taskById(id).value(QStringLiteral("status")).toString(), QStringLiteral("prog"));

  const ParsedArgs delArcP = parseArgs({QStringLiteral("delete"), id, QStringLiteral("--archive")});
  ASSERT_TRUE(delArcP.ok) << qPrintable(delArcP.error);
  EXPECT_EQ(execute(c, delArcP.request, now).exitCode, kExitOk);
  EXPECT_TRUE(c.taskById(id).value(QStringLiteral("archived")).toBool());

  const ParsedArgs delYesP = parseArgs({QStringLiteral("delete"), id, QStringLiteral("--yes")});
  ASSERT_TRUE(delYesP.ok) << qPrintable(delYesP.error);
  EXPECT_EQ(execute(c, delYesP.request, now).exitCode, kExitOk);
  EXPECT_TRUE(c.taskById(id).isEmpty());

  const ParsedArgs swP = parseArgs({QStringLiteral("profile"), QStringLiteral("switch"), QStringLiteral("no-such-profile")});
  ASSERT_TRUE(swP.ok);
  EXPECT_EQ(execute(c, swP.request, now).exitCode, kExitNotFound);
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
