// Developer tools suite:
//   - DevUtils (offline converters in Ctrl+K & global utility launcher)
//   - CycleTime calculation & EN/RU formatting
//   - PeriodRetro & Brag Document Markdown export
//   - BranchTodoScanner unified diff parser
//   - CliCore parsing for `log` and `seen`
//   - AppController defaults (Priority 1 ON, Priority 2 OFF), debug log,
//     error memory, post-mortem note, context breadcrumb, deep work summary.

#include "AppController.h"
#include "DebugSeedData.h"

#include "cli/CliCore.h"
#include "cli/CliExecutor.h"
#include "devtools/CycleTime.h"
#include "devtools/DevUtils.h"
#include "git/BranchTodoScanner.h"
#include "platform/Paths.h"
#include "recap/PeriodRetro.h"
#include "search/FullTextIndex.h"

#include <QApplication>
#include <QDate>
#include <QDateTime>
#include <QEventLoop>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTimer>
#include <QTimeZone>

#include <gtest/gtest.h>

namespace {

TEST(DevUtilsTest, ConvertsTimestampsAndKeywords) {
  const QDateTime now = QDateTime::fromSecsSinceEpoch(1734868800, QTimeZone::utc());
  const auto res = heap::devtools::evaluate(QStringLiteral("1734868800"), now);
  ASSERT_GE(res.size(), 2);
  EXPECT_EQ(res[0].kind, QStringLiteral("timestamp"));
  EXPECT_EQ(res[1].kind, QStringLiteral("timestamp"));
  EXPECT_TRUE(res[1].value.endsWith(QLatin1Char('Z')));

  const auto nowRes = heap::devtools::evaluate(QStringLiteral("now"), now);
  ASSERT_GE(nowRes.size(), 2);
  EXPECT_EQ(nowRes[0].value, QStringLiteral("1734868800"));
}

TEST(DevUtilsTest, DecodesJwtAndReportsExpiry) {
  // Header: {"alg":"HS256","typ":"JWT"}
  // Payload: {"sub":"dev-1","exp":1734872400}
  const QByteArray hdr =
      QByteArrayLiteral(R"({"alg":"HS256","typ":"JWT"})").toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
  const QByteArray pay =
      QByteArrayLiteral(R"({"sub":"dev-1","exp":1734872400})").toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
  const QString token = QString::fromLatin1(hdr + "." + pay + ".sig");

  const QDateTime before = QDateTime::fromSecsSinceEpoch(1734868800, QTimeZone::utc());
  const auto validRes = heap::devtools::evaluate(token, before);
  ASSERT_GE(validRes.size(), 2);
  EXPECT_TRUE(validRes[0].value.contains(QStringLiteral("dev-1")));
  EXPECT_TRUE(validRes[0].title.contains(QStringLiteral("unverified")));
  EXPECT_TRUE(validRes[1].subtitle.contains(QStringLiteral("expires")));

  const QDateTime after = QDateTime::fromSecsSinceEpoch(1734876000, QTimeZone::utc());
  const auto expRes = heap::devtools::evaluate(token, after);
  ASSERT_GE(expRes.size(), 2);
  EXPECT_TRUE(expRes[1].subtitle.contains(QStringLiteral("EXPIRED")));
}

TEST(DevUtilsTest, TimeRoundTripPreservesFractionTimezoneAndNegativeEpoch) {
  const auto when = heap::devtools::evaluate("1700000000123");
  ASSERT_GE(when.size(), 2);
  EXPECT_EQ(when[1].value, QStringLiteral("2023-11-14T22:13:20.123Z"));
  const auto iso = heap::devtools::evaluate("2023-11-15T01:13:20.123+03:00");
  ASSERT_EQ(iso.size(), 2);
  EXPECT_EQ(iso.at(0).value, QStringLiteral("1700000000.123"));
  EXPECT_EQ(iso.at(0).subtitle, QStringLiteral("2023-11-14T22:13:20.123Z"));
  EXPECT_EQ(iso.at(1).value, QStringLiteral("1700000000123"));
  EXPECT_EQ(heap::devtools::evaluate("0").value(1).value, QStringLiteral("1970-01-01T00:00:00Z"));
  EXPECT_EQ(heap::devtools::evaluate("-1 ms").value(1).value, QStringLiteral("1969-12-31T23:59:59.999Z"));
  EXPECT_EQ(heap::devtools::evaluate("1969-12-31T23:59:59.999Z").value(0).value, QStringLiteral("-0.001"));
  EXPECT_EQ(heap::devtools::evaluate("2026-12-28").value(0).kind, QStringLiteral("timestamp"));
  EXPECT_EQ(heap::devtools::evaluate("2026-02-31 - 2026-02-28").value(0).kind, QStringLiteral("error"));
  EXPECT_EQ(heap::devtools::evaluate("00:05 - 23:55").value(1).value, QStringLiteral("10m"));
}

TEST(DevUtilsTest, SizeAndTextModesPreserveIntentAndRejectBrokenInput) {
  EXPECT_EQ(heap::devtools::evaluate("1,5 GB").value(0).value, QStringLiteral("1500000000 B"));
  EXPECT_EQ(heap::devtools::evaluate("1024 bytes").value(1).value, QStringLiteral("1.00 KiB"));
  EXPECT_EQ(heap::devtools::evaluate("512 B").value(1).value, QStringLiteral("0.50 KiB"));
  EXPECT_EQ(heap::devtools::evaluate("formd a+b").value(0).value, QStringLiteral("a b"));
  EXPECT_EQ(heap::devtools::evaluate("urld a+b").value(0).value, QStringLiteral("a+b"));
  EXPECT_EQ(heap::devtools::evaluate("form a +b").value(0).value, QStringLiteral("a+%2Bb"));
  EXPECT_EQ(heap::devtools::evaluate("1,5 + 2").value(0).value, QStringLiteral("3.5"));
  EXPECT_EQ(heap::devtools::evaluate("0xff + 1").value(0).value, QStringLiteral("256"));
  EXPECT_EQ(heap::devtools::evaluate("50%").value(0).value, QStringLiteral("0.5"));
  for(const QString input : {"1/0", "b64d aGVs!bG8=", "b64d AA==", "urld broken%0", "2026-02-29"}) {
    const auto row = heap::devtools::evaluate(input).value(0);
    EXPECT_EQ(row.kind, QStringLiteral("error")) << input.toStdString();
    EXPECT_TRUE(row.value.isEmpty());
  }
}

TEST(DevUtilsTest, ExplicitTextCommandsKeepWhitespaceAfterTheSeparator) {
  using heap::devtools::evaluate;
  EXPECT_EQ(evaluate("b64  a ").value(0).value, QStringLiteral("IGEg"));
  EXPECT_EQ(evaluate(" b64E  a ").value(0).value, QStringLiteral("IGEg"));
  EXPECT_EQ(evaluate(" b64d IGEg ").value(0).value, QStringLiteral(" a "));
  EXPECT_EQ(evaluate("url  a ").value(0).value, QStringLiteral("%20a%20"));
  EXPECT_EQ(evaluate("form  a ").value(0).value, QStringLiteral("+a+"));
  EXPECT_EQ(evaluate("urld %20a%20").value(0).value, QStringLiteral(" a "));
  EXPECT_EQ(evaluate("formd +a+").value(0).value, QStringLiteral(" a "));
  EXPECT_EQ(evaluate("url a\nb\n").value(0).value, QStringLiteral("a%0Ab%0A"));
  EXPECT_EQ(evaluate("  1 + 1 ").value(0).value, QStringLiteral("2"));
  EXPECT_EQ(evaluate(QStringLiteral("url x") + QString(65532, ' ')).value(0).kind, QStringLiteral("error"));
  for(const QString input : {"url ", "form ", "b64 ", "urltitle a", "b64data a", "formatted time"}) {
    EXPECT_TRUE(evaluate(input).isEmpty()) << input.toStdString();
  }
}

TEST(DevUtilsTest, KeepsTraceTimesAndLargeIntegerArithmeticExactForCopy) {
  const auto check = [](const QString& input, const QString& expected) {
    const auto row = heap::devtools::evaluate(input).value(0);
    EXPECT_EQ(row.kind, "math") << input.toStdString();
    EXPECT_EQ(row.value, expected) << input.toStdString();
    EXPECT_TRUE(row.subtitle.isEmpty());
  };
  check("1700000000000000001 - 1700000000000000000", "1");
  check("1700000000123 + 1", "1700000000124");
  check("0xFFFFFFFFFFFFFFFF + 1", "18446744073709551616");
  check("18446744073709551615 * 18446744073709551615", "340282366920938463426481119284349108225");
  check("-(9223372036854775808 + 1)", "-9223372036854775809");
  check("18446744073709551615 % 1000", "615");
  check("18446744073709551615 / 2", "9223372036854775807.5");
  check("0.3 - 0.2 - 0.1", "0");
  check("1 / 3 * 3", "1");
  check("-7,5 % 2", "-1.5");
  const auto third = heap::devtools::evaluate("1 / 3").value(0);
  EXPECT_EQ(third.value, "0.333333333333");
  EXPECT_EQ(third.subtitle, QStringLiteral("≈"));
  const auto overflow = heap::devtools::evaluate(QString(384, '9') + " + 1").value(0);
  EXPECT_EQ(overflow.kind, "error");
  EXPECT_TRUE(overflow.value.isEmpty());
}

TEST(DevUtilsTest, HandlesBase64RadixDiffBytesUrlUuidMath) {
  const auto b64e = heap::devtools::evaluate(QStringLiteral("b64 hello"));
  ASSERT_EQ(b64e.size(), 1);
  EXPECT_EQ(b64e[0].value, QStringLiteral("aGVsbG8="));

  const auto b64d = heap::devtools::evaluate(QStringLiteral("aGVsbG8="));
  ASSERT_EQ(b64d.size(), 1);
  EXPECT_EQ(b64d[0].value, QStringLiteral("hello"));

  const auto hexRes = heap::devtools::evaluate(QStringLiteral("0xFF"));
  ASSERT_EQ(hexRes.size(), 2);
  EXPECT_EQ(hexRes[0].value, QStringLiteral("255"));

  const auto hexCmd = heap::devtools::evaluate(QStringLiteral("hex 255"));
  ASSERT_EQ(hexCmd.size(), 1);
  EXPECT_EQ(hexCmd[0].value, QStringLiteral("0xFF"));

  const auto tdiff = heap::devtools::evaluate(QStringLiteral("14:23:10 - 13:47:02"));
  ASSERT_EQ(tdiff.size(), 1);
  EXPECT_EQ(tdiff[0].value, QStringLiteral("36m 8s"));

  const auto ddiff = heap::devtools::evaluate(QStringLiteral("2026-12-22 - 2026-12-12"));
  ASSERT_EQ(ddiff.size(), 1);
  EXPECT_EQ(ddiff[0].value, QStringLiteral("10d"));

  const auto bytes = heap::devtools::evaluate(QStringLiteral("2 MiB"));
  ASSERT_GE(bytes.size(), 1);
  EXPECT_EQ(bytes[0].value, QStringLiteral("2097152 B"));

  const auto url = heap::devtools::evaluate(QStringLiteral("hello%20world"));
  ASSERT_EQ(url.size(), 1);
  EXPECT_EQ(url[0].value, QStringLiteral("hello world"));

  const auto uuid = heap::devtools::evaluate(QStringLiteral("uuid"));
  ASSERT_EQ(uuid.size(), 1);
  EXPECT_EQ(uuid[0].value.size(), 36);

  const auto math = heap::devtools::evaluate(QStringLiteral("(2 + 3) * 4"));
  ASSERT_EQ(math.size(), 1);
  EXPECT_EQ(math[0].value, QStringLiteral("20"));

  // Ordinary search text returns empty.
  EXPECT_TRUE(heap::devtools::evaluate(QStringLiteral("fix login bug")).isEmpty());
}

TEST(CycleTimeTest, ComputesAndFormats) {
  Task t;
  t.id = QStringLiteral("T-1");
  t.status = QStringLiteral("done");
  const QDateTime d0(QDate(2026, 12, 1), QTime(10, 0), QTimeZone::utc());
  const QDateTime d1(QDate(2026, 12, 1), QTime(13, 30), QTimeZone::utc());
  QVector<heap::history::HistoryEvent> events{
      {.at = d0, .kind = QStringLiteral("status"), .from = QStringLiteral("todo"), .to = QStringLiteral("prog")},
      {.at = d1, .kind = QStringLiteral("status"), .from = QStringLiteral("prog"), .to = QStringLiteral("done")},
  };
  const int secs = heap::devtools::cycleTimeSeconds(t, events, {QStringLiteral("prog")}, {QStringLiteral("done")});
  EXPECT_EQ(secs, 3 * 3600 + 1800);
  EXPECT_EQ(heap::devtools::formatCycleTime(secs, false), QStringLiteral("3h 30m"));
  EXPECT_EQ(heap::devtools::formatCycleTime(secs, true), QStringLiteral("3 ч 30 мин"));
}

TEST(PeriodRetroTest, BuildsHeatmapCalibrationAndBragDoc) {
  Profile p;
  p.id = QStringLiteral("main");
  p.name = QStringLiteral("Work");
  p.statuses = {
      QVariantMap{{QStringLiteral("id"), QStringLiteral("prog")}, {QStringLiteral("category"), QStringLiteral("doing")}},
      QVariantMap{{QStringLiteral("id"), QStringLiteral("done")}, {QStringLiteral("category"), QStringLiteral("done")}},
  };

  Task t1;
  t1.id = QStringLiteral("T-1");
  t1.title = QStringLiteral("Fix auth outage");
  t1.priority = QStringLiteral("P0");
  t1.status = QStringLiteral("done");
  t1.archived = true;
  t1.statusChangedAt = QDateTime(QDate(2026, 12, 10), QTime(16, 0), QTimeZone::utc());
  t1.estimateMinutes = 60;
  t1.trackedSeconds = 7200;
  t1.labels = {{.id = QStringLiteral("backend"), .color = {}}};
  p.tasks.append(t1);

  Task t2 = t1;
  t2.id = QStringLiteral("T-2");
  t2.title = QStringLiteral("Optimize queries");
  t2.priority = QStringLiteral("P1");
  t2.archived = false;
  t2.statusChangedAt = QDateTime(QDate(2026, 12, 11), QTime(15, 0), QTimeZone::utc());
  t2.estimateMinutes = 60;
  t2.trackedSeconds = 3600;
  p.tasks.append(t2);

  CalEvent ev;
  ev.id = QStringLiteral("ev-1");
  ev.profileId = p.id;
  ev.title = QStringLiteral("Sync");
  ev.type = QStringLiteral("sync");
  ev.date = QDate(2026, 12, 10);
  ev.start = 11.0;
  ev.end = 12.0;

  heap::recap::RetroInput in;
  in.profiles = {p};
  in.events = {ev};
  in.fromDate = QDate(2026, 12, 1);
  in.toDate = QDate(2026, 12, 31);
  in.activeProfileId = p.id;
  in.preset = QStringLiteral("quarter");
  in.ru = false;

  const auto rep = heap::recap::buildRetro(in);
  EXPECT_EQ(rep.closedCount, 2);
  EXPECT_EQ(rep.byPriority.value(QStringLiteral("P0")), 1);
  EXPECT_EQ(rep.byPriority.value(QStringLiteral("P1")), 1);
  EXPECT_EQ(rep.focusSeconds, 0);  // Legacy totals carry no dates.
  EXPECT_EQ(rep.undatedSeconds, 10800);
  EXPECT_EQ(rep.meetingSeconds, 3600);
  EXPECT_EQ(rep.meetingCount, 1);
  EXPECT_EQ(rep.estimatedCount, 2);
  EXPECT_NEAR(rep.estimateRatio, 1.5, 0.01);
  EXPECT_EQ(rep.activeDays, 2);
  EXPECT_EQ(rep.longestStreak, 2);
  ASSERT_EQ(rep.byLabelCalibration.size(), 1);
  EXPECT_EQ(rep.byLabelCalibration[0].label, QStringLiteral("backend"));
  EXPECT_TRUE(rep.bragMarkdown.contains(QStringLiteral("Fix auth outage")));

  const QString ruDoc = heap::recap::buildBragDocument(rep, true);
  EXPECT_TRUE(ruDoc.contains(QStringLiteral("Итоги периода")));
}

TEST(PeriodRetroTest, SeparatesRecordedSessionsFromPlannedWorkAndRecurringMeetings) {
  const QDate today(2026, 12, 28);
  const QDateTime nine(today, QTime(9, 0));
  Profile work;
  work.id = "work";
  work.name = "Work";
  Task finished;
  finished.id = "APP-1";
  finished.title = "Deployment";
  finished.status = "done";
  finished.statusChangedAt = nine;
  finished.trackedSeconds = 10800;
  finished.local.sessions = {{QStringLiteral("past"), nine.addDays(-400), nine.addDays(-400).addSecs(7200), 0},
                             {QStringLiteral("now"), nine.addDays(-1), nine.addDays(-1).addSecs(3600), 0}};
  finished.scheduledAt = nine.addDays(-1);
  finished.scheduledHasTime = true;
  finished.scheduledMinutes = 90;
  work.tasks.append(finished);
  Task open;
  open.id = "APP-2";
  open.title = "Investigation";
  open.status = "prog";
  open.timerStartedAt = nine;
  work.tasks.append(open);

  CalEvent meeting;
  meeting.id = "meeting";
  meeting.profileId = work.id;
  meeting.date = today.addDays(-7);
  meeting.title = "Sync";
  meeting.start = 11;
  meeting.end = 12;
  meeting.rrule = "FREQ=WEEKLY;COUNT=2";
  CalEvent focus;
  focus.id = "block";
  focus.profileId = work.id;
  focus.date = today.addDays(-1);
  focus.type = "focus";
  focus.taskId = finished.id;
  focus.start = 9;
  focus.end = 10;
  CalEvent old = meeting;
  old.id = "old";
  old.date = today.addYears(-8);
  old.rrule.clear();
  auto privateMeeting = old;
  privateMeeting.date = today.addYears(-9);
  privateMeeting.profileId = "personal";
  privateMeeting.title = "PRIVATE-MARKER";
  auto personal = work;
  personal.id = "personal";
  personal.tasks[0].title = "PRIVATE-MARKER";
  heap::recap::RetroInput in;
  in.profiles = {work, personal};
  in.events = {meeting, focus, old, privateMeeting};
  in.fromDate = today.addYears(-1).addDays(1);
  in.toDate = today;
  in.preset = "year";
  in.now = nine.addSecs(1800);
  in.activeProfileId = work.id;
  const auto year = heap::recap::buildRetro(in);
  EXPECT_EQ(year.focusSeconds, 5400);
  EXPECT_EQ(year.plannedSeconds, 3600);
  auto separate = in;
  separate.events[1].start = 15;
  separate.events[1].end = 16;
  EXPECT_EQ(heap::recap::buildRetro(separate).plannedSeconds, 3600 + 90 * 60);
  separate.events[1].type = QStringLiteral("sync");
  EXPECT_EQ(heap::recap::buildRetro(separate).plannedSeconds, 90 * 60);
  EXPECT_EQ(year.meetingCount, 2);
  EXPECT_EQ(year.meetingSeconds, 7200);
  EXPECT_EQ(year.details.size(), 5);
  EXPECT_EQ(year.activeDays, 2);
  EXPECT_EQ(year.heatmap.last().trackedMinutes, 30);
  EXPECT_EQ(year.heatmap.at(year.heatmap.size() - 2).trackedMinutes, 60);
  ASSERT_EQ(year.closedTasks.size(), 1);
  EXPECT_EQ(year.closedTasks.first().trackedSeconds, 3600);
  EXPECT_EQ(year.closedTasks.first().profileId, work.id);
  EXPECT_TRUE(year.bragMarkdown.contains("tabless://task/APP-1?profile=work"));
  EXPECT_FALSE(year.bragMarkdown.contains("PRIVATE-MARKER"));
  in.profiles[0].tasks[0].status = "prog";
  const auto reopened = heap::recap::buildRetro(in);
  EXPECT_EQ(reopened.focusSeconds, year.focusSeconds);
  EXPECT_EQ(reopened.closedCount, 0);

  in.fromDate = {};
  in.preset = "all";
  const auto all = heap::recap::buildRetro(in);
  EXPECT_EQ(all.fromDate, old.date);
  EXPECT_EQ(all.meetingCount, 3);
  EXPECT_EQ(all.focusSeconds, 12600);
  EXPECT_EQ(all.activeDays, 3);
  in.allProfiles = true;
  const auto both = heap::recap::buildRetro(in);
  ASSERT_EQ(both.closedTasks.size(), 1);
  EXPECT_EQ(both.closedTasks.first().profileId, personal.id);
  EXPECT_TRUE(both.bragMarkdown.contains("tabless://task/APP-1?profile=personal"));
}

TEST(PeriodRetroTest, SplitsAtMidnightAndDoesNotInventEmptyCalendarCoverage) {
  heap::recap::RetroInput in;
  in.fromDate = QDate(2026, 12, 31);
  in.toDate = QDate(2027, 1, 1);
  in.activeProfileId = "work";
  const auto empty = heap::recap::buildRetro(in);
  EXPECT_EQ(empty.zeroMeetingWorkdays, 0);
  EXPECT_EQ(empty.recordedWorkdays, 0);
  EXPECT_FALSE(empty.heatmap.first().recorded);
  Profile p;
  p.id = in.activeProfileId;
  Task task;
  task.id = "task";
  const QDateTime late(in.fromDate, QTime(23, 45));
  task.local.sessions.append({QStringLiteral("one"), late, late.addSecs(1800), 0});
  p.tasks.append(task);
  in.profiles = {p};
  in.workDays = {4};
  const auto report = heap::recap::buildRetro(in);
  EXPECT_EQ(report.zeroMeetingWorkdays, 1);
  EXPECT_EQ(report.focusSeconds, 1800);
  EXPECT_EQ(report.heatmap.first().trackedMinutes, 15);
  EXPECT_EQ(report.heatmap.last().trackedMinutes, 15);
  EXPECT_EQ(report.details.size(), 2);
  in.fromDate = in.toDate;
  EXPECT_EQ(heap::recap::buildRetro(in).focusSeconds, 900);
}

TEST(BranchTodoScannerTest, ParsesAddedTodosOnly) {
  const QString diff = QStringLiteral(
      "diff --git a/src/auth.cpp b/src/auth.cpp\n"
      "--- a/src/auth.cpp\n"
      "+++ b/src/auth.cpp\n"
      "@@ -10,0 +11,3 @@\n"
      "+// TODO: remove fallback token\n"
      "+int x = 1;\n"
      "+/* FIXME: handle expired cookie */\n"
      "-// TODO: old removed comment\n");
  const auto todos = heap::git::parseAddedTodosFromDiff(diff);
  ASSERT_EQ(todos.size(), 2);
  EXPECT_EQ(todos[0].file, QStringLiteral("src/auth.cpp"));
  EXPECT_EQ(todos[0].line, 11);
  EXPECT_EQ(todos[0].tag, QStringLiteral("TODO"));
  EXPECT_EQ(todos[0].text, QStringLiteral("remove fallback token"));
  EXPECT_EQ(todos[1].line, 13);
  EXPECT_EQ(todos[1].tag, QStringLiteral("FIXME"));
  EXPECT_EQ(todos[1].text, QStringLiteral("handle expired cookie"));
}

TEST(BranchTodoScannerTest, ReadsFinalHunksAndOnlySelectedLocalUntrackedFiles) {
  const auto changes = heap::git::parseAddedTodosFromDiff(
      QStringLiteral("diff --git a/client.cpp b/client.cpp\n--- a/client.cpp\n+++ b/client.cpp\n@@ -1 +1,2 @@\n"
                     "-// TODO: committed api\n+// FIXME: current api\n+// TODO: staged api\n"));
  ASSERT_EQ(changes.size(), 2);
  EXPECT_EQ(changes[0].text, QStringLiteral("current api"));
  EXPECT_EQ(changes[1].text, QStringLiteral("staged api"));
  const QTemporaryDir root;
  ASSERT_TRUE(root.isValid());
  QFile file(root.filePath("new file.cpp"));
  ASSERT_TRUE(file.open(QIODevice::WriteOnly));
  file.write("\n// TODO: untracked api\n");
  file.close();
  QStringList skipped;
  const auto pending = heap::git::untrackedTodos(root.path(), QByteArrayLiteral("new file.cpp\0../escape\0missing.cpp\0"), &skipped);
  ASSERT_EQ(pending.size(), 1);
  EXPECT_EQ(pending[0].line, 2);
  EXPECT_EQ(pending[0].text, QStringLiteral("untracked api"));
  EXPECT_EQ(skipped.size(), 2);
}

TEST(CliDevToolsTest, ParsesLogAndSeenVerbs) {
  const auto logArgs = heap::cli::parseArgs({QStringLiteral("log"), QStringLiteral("checked redis cache")});
  ASSERT_TRUE(logArgs.ok) << logArgs.error.toStdString();
  EXPECT_EQ(logArgs.request.verb, heap::cli::Verb::Log);
  EXPECT_EQ(logArgs.request.text, QStringLiteral("checked redis cache"));

  const auto seenArgs = heap::cli::parseArgs({QStringLiteral("seen"), QStringLiteral("TypeError: undefined is not a function")});
  ASSERT_TRUE(seenArgs.ok) << seenArgs.error.toStdString();
  EXPECT_EQ(seenArgs.request.verb, heap::cli::Verb::Seen);
  EXPECT_EQ(seenArgs.request.text, QStringLiteral("TypeError: undefined is not a function"));
}

// Production main() maps HEAP_DATA_DIR to the Paths override. This suite
// constructs controllers directly, so the environment alone cannot isolate
// persisted app settings between tests or across repeated executions.
class ControllerDir {
 public:
  ControllerDir() {
    if(isValid()) {
      heap::paths::setDataDir(m_dir.path());
      qputenv("HEAP_DATA_DIR", m_dir.path().toUtf8());
    }
  }

  bool isValid() const {
    return m_dir.isValid();
  }

 private:
  QTemporaryDir m_dir;
};

TEST(AppControllerDevToolsTest, ErrorMemoryPointsAtTheBestMatchingZeroBasedLine) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  const QString error = QStringLiteral("ConnectionError: redis timeout on port 6380");
  const QString id = app.newNote(QStringLiteral("Synthetic trace"));
  const auto check = [&](const QString& body, int line) {
    app.setNoteBody(id, body);
    const auto seen = app.searchErrorMemory(error);
    ASSERT_FALSE(seen.isEmpty());
    const auto hit = seen.first().toMap();
    ASSERT_EQ(hit.value(QStringLiteral("id")).toString(), id);
    EXPECT_EQ(hit.value(QStringLiteral("line"), -1).toInt(), line);
    EXPECT_EQ(hit.value(QStringLiteral("excerpt")).toString(), error);
    EXPECT_EQ(hit.value(QStringLiteral("profileId")).toString(), app.activeProfileId());
  };
  check(error + QStringLiteral("\nretrying"), 0);
  check(QStringLiteral("ConnectionError: unrelated\nretrying\n") + error, 2);
}

TEST(AppControllerDevToolsTest, MemoryLookupCancelsOutdatedQueriesAndPagesAllDocuments) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  const QString query = QStringLiteral("staging_lookup_edge_74");
  QVector<Task> tasks;
  for(int i = 0; i < 87; ++i) {
    Task task;
    task.id = QStringLiteral("OPS-%1").arg(i);
    task.title = QStringLiteral("Synthetic incident %1").arg(i);
    task.desc = query;
    tasks.append(task);
  }
  app.tasks()->reset(tasks);
  QEventLoop loop;
  QStringList received;
  QVariantMap page;
  QObject::connect(&app, &AppController::errorMemoryReady, &loop, [&](const QString& token, const QVariantMap& result) {
    received.append(token);
    page = result;
    loop.quit();
  });
  const auto first = app.requestErrorMemory(query, {}, 0, 20, true, false);
  ASSERT_FALSE(first.isEmpty());
  app.cancelErrorMemory(first);
  const auto last = app.requestErrorMemory(query, {}, 80, 20, true, false);
  ASSERT_FALSE(last.isEmpty());
  EXPECT_TRUE(received.isEmpty());
  QTimer::singleShot(5000, &loop, &QEventLoop::quit);
  loop.exec();
  ASSERT_EQ(received, QStringList{last});
  EXPECT_EQ(page.value("offset").toInt(), 80);
  EXPECT_EQ(page.value("total").toInt(), 87);
  ASSERT_EQ(page.value("rows").toList().size(), 7);
  EXPECT_EQ(page.value("rows").toList().last().toMap().value("id").toString(), QStringLiteral("OPS-86"));
}

TEST(AppControllerDevToolsTest, CaptureHintAndPaletteAgreeOnTheSourceOfALongTrace) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  app.setAppSettingsJson(QStringLiteral(R"({"safety":{"seenBefore":true}})"));
  const QString line = QStringLiteral("ConnectionError: stagingProxy refused redis handshake");
  const QString trace = QStringLiteral("INFO pending\n").repeated(5002);
  const QString padding = QString(14000, QLatin1Char('x')) + QLatin1Char(' ');
  Task remote;
  remote.id = QStringLiteral("jira-worker");
  remote.title = QStringLiteral("Review");
  remote.externalProvider = QStringLiteral("jira");
  remote.externalId = QStringLiteral("PAY-3");
  remote.local.notes = trace + padding + line + padding;
  app.tasks()->reset({remote});
  const auto hint = app.seenBefore(trace + line);
  EXPECT_EQ(hint.value("id").toString(), remote.id);
  EXPECT_EQ(hint.value("section").toString(), QStringLiteral("localNotes"));
  EXPECT_EQ(hint.value("line", -1).toInt(), 5002);
  EXPECT_EQ(hint.value("offset", -1).toInt(), trace.size() + padding.size());
  EXPECT_EQ(hint.value("column", -1).toInt(), padding.size());
  EXPECT_TRUE(hint.value("anchor").toString().startsWith(QStringLiteral("ConnectionError")));
  EXPECT_TRUE(hint.value("excerpt").toString().contains(line));
  EXPECT_TRUE(app.seenBefore(trace + line, remote.id).isEmpty());
  const auto matches = app.searchErrorMemory(line);
  ASSERT_EQ(matches.size(), 1);
  const auto hit = matches.first().toMap();
  for(const QString& key : {QStringLiteral("line"), QStringLiteral("id"), QStringLiteral("section"), QStringLiteral("offset")}) {
    EXPECT_EQ(hit.value(key), hint.value(key));
  }
}

TEST(AppControllerDevToolsTest, DebugLogStaysInSectionAndKeepsRemoteDescriptionsReadOnly) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  const QString before = QStringLiteral("~~~md\r\n## Debug Log\r\n~~~\r\n\r\n> ## Debug Log\r\n\r\n## Debug Log\r\nOld entry\r\n");
  const QString after = QStringLiteral("## Release notes\r\nPublic summary");
  Task t;
  t.id = QStringLiteral("OPS-5");
  t.status = QStringLiteral("prog");
  t.title = QStringLiteral("Network");
  t.desc = before + after;
  app.tasks()->reset({t});
  const QString first = QStringLiteral("ERROR connection refused stagingProxy\n~~~\n## Private");
  ASSERT_TRUE(app.appendTaskDebugLog(t.id, first));
  ASSERT_TRUE(app.appendTaskDebugLog(t.id, QStringLiteral("Second log")));
  const auto saved = app.taskById(t.id).value("desc").toString();
  EXPECT_TRUE(saved.startsWith(before));
  EXPECT_TRUE(saved.endsWith(after));
  EXPECT_TRUE(saved.contains(QStringLiteral("stagingProxy\r\n~~~\r\n## Private")));
  EXPECT_TRUE(saved.indexOf("Second log") > saved.indexOf("## Private"));
  const auto found = app.searchErrorMemory(QStringLiteral("ERROR connection refused stagingProxy"));
  ASSERT_FALSE(found.isEmpty());
  ASSERT_FALSE(found.first().toMap()["basis"].toString().isEmpty());
  EXPECT_EQ(found.first().toMap()["section"].toString(), QStringLiteral("description"));
  app.undo();
  EXPECT_FALSE(app.taskById(t.id).value("desc").toString().contains("Second log"));
  app.undo();
  EXPECT_EQ(app.taskById(t.id).value("desc").toString(), before + after);
  t.externalProvider = QStringLiteral("jira");
  t.externalId = t.id;
  t.local.notes = QStringLiteral("Personal context");
  app.tasks()->reset({t});
  ASSERT_TRUE(app.appendTaskDebugLog(t.id, first));
  EXPECT_EQ(app.taskById(t.id).value("desc").toString(), t.desc);
  EXPECT_TRUE(app.taskLocalNotes(t.id).contains("stagingProxy"));
  const auto seen = app.searchErrorMemory(QStringLiteral("stagingProxy"), {}, 5, app.activeProfileId(), true);
  ASSERT_EQ(seen.size(), 1);
  EXPECT_EQ(seen.first().toMap()["section"].toString(), QStringLiteral("localNotes"));
  app.undo();
  EXPECT_EQ(app.taskLocalNotes(t.id), t.local.notes);
  app.setDevToolSetting("debugLog", false);
  EXPECT_FALSE(app.appendTaskDebugLog(t.id, first));
  EXPECT_EQ(app.taskLocalNotes(t.id), t.local.notes);
}

TEST(AppControllerDevToolsTest, ErrorMemoryFindsTailOfLongTraceAndCentresLongLines) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  const auto id = app.newNote(QStringLiteral("Synthetic"));
  const QString error = QStringLiteral("ERROR connection refused stagingProxy");
  const QString body = QStringLiteral("INFO lookup\n").repeated(2600) + QString(300, QLatin1Char(' ')) + error;
  app.setNoteBody(id, body);
  const auto results = app.searchErrorMemory(QStringLiteral("INFO starting\n").repeated(2500) + error);
  ASSERT_FALSE(results.isEmpty());
  const auto hit = results.first().toMap();
  EXPECT_EQ(hit["id"].toString(), id);
  EXPECT_EQ(hit["line"].toInt(), 2600);
  EXPECT_TRUE(hit["excerpt"].toString().contains("stagingProxy"));
  EXPECT_FALSE(hit["basis"].toString().isEmpty());
  app.setDevToolSetting("errorMemory", false);
  EXPECT_TRUE(app.searchErrorMemory(error).isEmpty());
  EXPECT_EQ(app.noteBody(id), body);
}

TEST(AppControllerDevToolsTest, ContextBreadcrumbUsesTheSelectedDataDirectoryInsteadOfTheFallbackEnvironment) {
  const ControllerDir fallback;
  const QTemporaryDir chosen;
  ASSERT_TRUE(fallback.isValid());
  ASSERT_TRUE(chosen.isValid());
  const auto original = heap::paths::dataDir();
  heap::paths::setDataDir(chosen.path());
  {
    AppController app;
    app.saveContextBreadcrumb("TASK-1", "Paused in pool.cpp");
    EXPECT_EQ(app.contextBreadcrumb("TASK-1").value("note").toString(), "Paused in pool.cpp");
    EXPECT_TRUE(QFile::exists(chosen.filePath("dev_breadcrumbs.json")));
    EXPECT_FALSE(QFile::exists(original + "/dev_breadcrumbs.json"));
  }
  heap::paths::setDataDir(original);
  const AppController app;
  EXPECT_TRUE(app.contextBreadcrumb("TASK-1").isEmpty());
}

TEST(AppControllerDevToolsTest, DefaultsAndWorkflows) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());

  AppController app;
  const QVariantMap defaults = app.devToolsSettings();
  // Priority 1: ON by default
  EXPECT_TRUE(defaults.value(QStringLiteral("retrospective")).toBool());
  EXPECT_TRUE(defaults.value(QStringLiteral("devUtils")).toBool());
  EXPECT_TRUE(defaults.value(QStringLiteral("errorMemory")).toBool());
  EXPECT_TRUE(defaults.value(QStringLiteral("debugLog")).toBool());
  EXPECT_TRUE(defaults.value(QStringLiteral("wipCycleTime")).toBool());
  EXPECT_EQ(defaults.value(QStringLiteral("softWipDefault")).toInt(), 3);
  // Priority 2: OFF by default
  EXPECT_FALSE(defaults.value(QStringLiteral("contextBreadcrumb")).toBool());
  EXPECT_FALSE(defaults.value(QStringLiteral("deepWorkBudget")).toBool());
  EXPECT_FALSE(defaults.value(QStringLiteral("branchTodoScan")).toBool());

  // Soft WIP default applies to doing columns
  EXPECT_EQ(app.effectiveWipLimit(QStringLiteral("prog")), 3);

  // Create task, append debug log, save post-mortem, breadcrumb, deep work
  QVariantMap draft = app.newTaskDraft(QStringLiteral("prog"));
  draft.insert(QStringLiteral("_isNew"), true);
  draft.insert(QStringLiteral("title"), QStringLiteral("Redis timeout bug"));
  draft.insert(QStringLiteral("desc"), QStringLiteral("ConnectionError: redis timeout on port 6379"));
  ASSERT_TRUE(app.saveTask(draft));
  const QString id = draft.value(QStringLiteral("id")).toString();

  EXPECT_TRUE(app.appendTaskDebugLog(id, QStringLiteral("Checked pool size — ok")));
  const QString desc = app.taskById(id).value(QStringLiteral("desc")).toString();
  EXPECT_TRUE(desc.contains(QStringLiteral("## Debug Log")));
  EXPECT_TRUE(desc.contains(QStringLiteral("Checked pool size")));

  const QVariantList seen = app.searchErrorMemory(QStringLiteral("ConnectionError: redis timeout on port 6380"));
  ASSERT_FALSE(seen.isEmpty());
  EXPECT_EQ(seen[0].toMap().value(QStringLiteral("id")).toString(), id);

  const QString pmId = app.savePostMortemNote(id, QStringLiteral("timeout"), QStringLiteral("stale DNS"), QStringLiteral("TTL fix"));
  EXPECT_FALSE(pmId.isEmpty());
  EXPECT_TRUE(app.noteBody(pmId).contains(QStringLiteral("stale DNS")));
  EXPECT_TRUE(app.taskLocalNotes(id).contains(pmId));
  EXPECT_TRUE(app.noteBody(pmId).contains(QStringLiteral("[[%1]]").arg(id)));
  EXPECT_EQ(app.taskById(id).value(QStringLiteral("desc")).toString(), desc);
  app.undo();
  EXPECT_TRUE(app.taskLocalNotes(id).isEmpty());
  EXPECT_TRUE(app.noteBody(pmId).isEmpty());

  app.saveContextBreadcrumb(id, QStringLiteral("Line 42 in pool.cpp"));
  EXPECT_EQ(app.contextBreadcrumb(id).value(QStringLiteral("note")).toString(), QStringLiteral("Line 42 in pool.cpp"));

  const QVariantMap dw = app.deepWorkSummary(QDate(2026, 12, 22));
  EXPECT_GE(dw.value(QStringLiteral("count")).toInt(), 1);
  EXPECT_GE(dw.value(QStringLiteral("bestMinutes")).toInt(), 90);
}

TEST(AppControllerDevToolsTest, IncidentKeepsAnAddressedSourceWhileSharingOnlyTheReviewedExplanation) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  const QString source = app.newNote(QStringLiteral("Trace | Private"), QStringLiteral("Local"));
  const QString trace = QStringLiteral("ConnectionError: private stack\n## Root Cause\nunknown");
  app.setNoteBody(source, QStringLiteral("header\n") + trace);
  EXPECT_TRUE(app.savePostMortemNote({}, trace, {}, {}, source, 0).isEmpty());
  const QString report = app.savePostMortemNote({},
                                                trace,
                                                QStringLiteral("Pool exhausted\n[[private]]\nC:\\secret\\trace"),
                                                QStringLiteral("Set a timeout\n[archive](attachment://private)"),
                                                source,
                                                7);
  ASSERT_FALSE(report.isEmpty());
  const QString body = app.noteBody(report);
  const qsizetype start = body.indexOf(QStringLiteral("[[id:"));
  ASSERT_GE(start, 0);
  const QString target = body.mid(start + 2).section(QStringLiteral("]]"), 0, 0);
  EXPECT_EQ(app.resolveNoteLink(target).value(QStringLiteral("noteId")).toString(), source);
  const auto line = [&] {
    return app.resolveNoteLink(target).value(QStringLiteral("sourceLine"), -2).toInt();
  };
  EXPECT_EQ(line(), 1);
  EXPECT_EQ(app.backlinksToNote(source).size(), 1);
  app.setNoteBody(source, QStringLiteral("new\nheader\n") + trace);
  EXPECT_EQ(line(), 2);
  app.setNoteBody(source, QStringLiteral("edited"));
  EXPECT_EQ(line(), -1);
  const QString share = app.incidentPreview(body);
  EXPECT_TRUE(share.contains(QStringLiteral("Pool exhausted")));
  EXPECT_TRUE(share.contains(QStringLiteral("Set a timeout")));
  EXPECT_FALSE(share.contains(QStringLiteral("private"), Qt::CaseInsensitive));
  EXPECT_FALSE(share.contains(QStringLiteral("secret")));
  EXPECT_FALSE(share.contains(source));
}

TEST(PerfOptimizations0131, I18nCatalogLookupFallbackAndDict) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  EXPECT_EQ(app.i18nLookup(QStringLiteral("en"), QStringLiteral("common.save")), QStringLiteral("Save"));
  EXPECT_EQ(app.i18nLookup(QStringLiteral("ru"), QStringLiteral("retro.scope.all")), QStringLiteral("Все профили"));
  EXPECT_EQ(app.i18nLookup(QStringLiteral("en"), QStringLiteral("retro.scope.current")), QStringLiteral("Current profile"));
  EXPECT_EQ(app.i18nLookup(QStringLiteral("ru"), QStringLiteral("no.such.key.xyz")), QStringLiteral("no.such.key.xyz"));
  const QVariantMap enDict = app.i18nDict(QStringLiteral("en"));
  const QVariantMap ruDict = app.i18nDict(QStringLiteral("ru"));
  EXPECT_GT(enDict.size(), 3000);
  EXPECT_EQ(enDict.size(), ruDict.size());
}

TEST(FullTextNavigation, PreviewsUseExactSourceSlicesAndDoNotLimitLaterHits) {
  const heap::search::FullTextIndex index;
  Profile p;
  p.id = "work";
  p.name = "Work";
  const QString intro = QStringLiteral("Preamble 🔧");
  const QString longSection =
      QStringLiteral("# Build\r\n") + QStringLiteral("step\r\n").repeated(1800) + QStringLiteral("  ДоСЧЁТ 🔧 END-NEEDLE");
  const QString tail = QStringLiteral("# Deploy\r\nNext section");
  Note note;
  note.id = "log";
  note.title = "Pipeline";
  note.body = intro + "\r\n" + longSection + "\r\n" + tail + "\r\n";
  p.notes.append(note);
  const auto preview = index.entriesForProfile(p, "Notes", "Docs", heap::search::FullTextIndex::kCommandPreviewLimit);
  ASSERT_EQ(preview.size(), 3);
  EXPECT_EQ(preview.first().toMap().value("body").toString(), intro);
  EXPECT_EQ(preview.at(1).toMap().value("body").toString(), longSection.left(8000));
  EXPECT_EQ(preview.last().toMap().value("body").toString(), tail);
  const auto hits = index.search({p}, QStringLiteral("досчет end-needle"), 1, "Notes", "Docs", true);
  ASSERT_EQ(hits.size(), 1);
  const auto result = hits.first().toMap();
  EXPECT_EQ(result.value("matchLine").toInt(), 1802);
  EXPECT_TRUE(result.value("body").toString().endsWith(QStringLiteral("ДоСЧЁТ 🔧 END-NEEDLE")));
  const auto full = index.search({p}, "end-needle", 1, "Notes", "Docs");
  ASSERT_EQ(full.size(), 1);
  EXPECT_EQ(full.first().toMap().value("body").toString(), longSection);
}

TEST(FullTextNavigation, ProfileRemovalAndReplacementReleaseTheOriginalBuffers) {
  const heap::search::FullTextIndex index;
  Profile p;
  p.id = "temporary";
  p.name = "Temporary";
  p.notes.append(Note{});
  p.notes.last().id = "same";
  p.notes.last().body = QString(16384, QLatin1Char('a'));
  p.docPages.append(DocPage{});
  p.docPages.last().id = "same";
  p.docPages.last().body = QString(16384, QLatin1Char('b'));
  p.docsState = QString::fromUtf8(R"({"snippets":[{"title":"Test","code":"scratch"}]})");
  const auto released = [&] {
    return p.notes.constFirst().body.isDetached() && p.docPages.constFirst().body.isDetached() && p.docsState.isDetached();
  };
  ASSERT_TRUE(released());
  EXPECT_TRUE(index.search({p}, "absent", 1, "Notes", "Docs", true).isEmpty());
  EXPECT_FALSE(p.notes.constFirst().body.isDetached());
  EXPECT_FALSE(p.docPages.constFirst().body.isDetached());
  EXPECT_FALSE(p.docsState.isDetached());
  index.removeProfile(p.id);
  EXPECT_TRUE(released());
  EXPECT_EQ(index.search({p}, "scratch", 1, "Notes", "Docs", true).size(), 1);
  EXPECT_FALSE(released());
  Profile other;
  other.id = "replacement";
  EXPECT_TRUE(index.search({other}, "scratch", 1, "Notes", "Docs", true).isEmpty());
  EXPECT_TRUE(released());
  p.docsState.clear();
  p.notes.last().body = "recovered";
  EXPECT_TRUE(index.search({p}, "scratch", 1, "Notes", "Docs", true).isEmpty());
  EXPECT_EQ(index.search({p}, "recovered", 1, "Notes", "Docs").size(), 1);
}

TEST(FullTextNavigation, ActiveProfileAndDocumentOrderingStayCurrentAfterMovesEditsAndRenames) {
  const heap::search::FullTextIndex index;
  QVector<Profile> profiles;
  for(const QString& name : {QStringLiteral("home"), QStringLiteral("lab"), QStringLiteral("work")}) {
    Profile p;
    p.id = p.name = name;
    for(int i = 0; i < 3; ++i) {
      Note n;
      n.id = QString::number(i);
      n.title = "Test";
      n.body = name + " marker " + n.id;
      p.notes.append(n);
    }
    profiles.append(p);
  }
  heap::search::FullTextIndex::PaletteScope scope;
  scope.firstProfile = 2;
  int total = 0;
  const auto search = [&] {
    return index.search(profiles, "marker", 10, "Notes", "Docs", true, 0, &total, &scope);
  };
  auto hits = search();
  ASSERT_EQ(hits.size(), 9);
  EXPECT_EQ(hits.at(0).toMap().value("profileId").toString(), "work");
  EXPECT_EQ(hits.at(3).toMap().value("profileId").toString(), "home");
  EXPECT_EQ(hits.at(6).toMap().value("profileId").toString(), "lab");
  auto& work = profiles.last();
  work.name = "Project";
  work.notes.move(2, 0);
  work.notes.removeAt(1);
  work.notes.first().folder = "follow-ups";
  work.notes.first().title = "Renamed";
  work.notes.last().body = "changed";
  Note fresh;
  fresh.id = "new";
  fresh.body = "marker new";
  work.notes.prepend(fresh);
  hits = search();
  ASSERT_EQ(total, 8);
  ASSERT_EQ(hits.size(), 8);
  EXPECT_EQ(hits.at(0).toMap().value("noteId").toString(), "new");
  EXPECT_EQ(hits.at(1).toMap().value("noteId").toString(), "2");
  EXPECT_EQ(hits.at(1).toMap().value("label").toString(), "Renamed");
  EXPECT_EQ(hits.at(1).toMap().value("sub").toString(), QStringLiteral("Project · Notes / follow-ups"));
  EXPECT_EQ(hits.at(2).toMap().value("profileId").toString(), "home");
  scope.firstProfile = 0;
  scope.profileId = "work";
  scope.kind = "note";
  scope.id = "0";
  EXPECT_TRUE(search().isEmpty());
  EXPECT_EQ(total, 0);
}

TEST(FullTextNavigation, GroupsByProfileAndDocumentAndStillPagesEveryMatchingSection) {
  const heap::search::FullTextIndex index;
  Profile p;
  p.id = "work";
  p.name = "Work";
  Note note;
  note.id = "same";
  note.title = "Handoff";
  for(int n = 0; n < 37; ++n) {
    note.body += QStringLiteral("## Test %1\n\ntrace-6049 returned\n").arg(n);
  }
  p.notes.append(note);
  Profile other = p;
  other.id = "personal";
  other.name = "Home";
  int total = 0;
  const auto page = [&](int skip, const heap::search::FullTextIndex::PaletteScope& scope) {
    return index.search({p, other}, "trace-6049", 5, "Notes", "Docs", true, skip, &total, &scope);
  };
  auto hits = page(0, {});
  ASSERT_EQ(total, 2);
  ASSERT_EQ(hits.size(), 2);
  EXPECT_EQ(hits.first().toMap().value("label").toString(), "Handoff");
  EXPECT_EQ(hits.first().toMap().value("sectionCount").toInt(), 37);
  hits = page(1, {});
  ASSERT_EQ(hits.size(), 1);
  EXPECT_EQ(hits.first().toMap().value("profileId").toString(), "personal");
  hits = page(35, {"personal", "note", "same"});
  EXPECT_EQ(total, 37);
  ASSERT_EQ(hits.size(), 2);
  EXPECT_EQ(hits.last().toMap().value("profileId").toString(), "personal");
  EXPECT_EQ(hits.last().toMap().value("matchLine").toInt(), 36 * 3 + 2);
  EXPECT_TRUE(page(0, {"personal", "docPage", "same"}).isEmpty());
  EXPECT_EQ(total, 0);
}

TEST(FullTextNavigation, CountsAllSectionsAndReturnsOnlyTheRequestedSliceAtTheExactLine) {
  const heap::search::FullTextIndex index;
  Profile p;
  p.id = "work";
  p.name = "Work";
  for(int n = 0; n < 2000; ++n) {
    Note note;
    note.id = QString::number(n);
    note.title = "Diagnostic";
    note.body = "# Controller\n\nRun\n---\n" + QString("result\n").repeated(n == 1999 ? 495 : 1) + "  ZQVTARGET расчёт";
    p.notes.append(note);
  }
  int total = 0;
  auto hits = index.search({p}, "zqvtarget расчет", 5, "Notes", "Docs", true, 0, &total);
  ASSERT_EQ(total, 2000);
  ASSERT_EQ(hits.size(), 5);
  EXPECT_EQ(hits.first().toMap().value("matchLine").toInt(), 5);
  hits = index.search({p}, "zqvtarget", 5, "Notes", "Docs", true, 1999, &total);
  ASSERT_EQ(total, 2000);
  ASSERT_EQ(hits.size(), 1);
  const auto last = hits.first().toMap();
  EXPECT_EQ(last.value("profileId").toString(), "work");
  EXPECT_EQ(last.value("noteId").toString(), "1999");
  EXPECT_EQ(last.value("matchLine").toInt(), 499);
  EXPECT_LT(last.value("body").toString().size(), 128);
  p.notes[1999].body = "preamble\n\n  ZQVTARGET\n";
  hits = index.search({p}, "ZQVTARGET", 5, "Notes", "Docs", true, 1999, &total);
  ASSERT_EQ(hits.size(), 1);
  EXPECT_EQ(hits.first().toMap().value("matchLine").toInt(), 2);
}

TEST(FullTextNavigation, CatalogKeysSurviveReorderingAndBodyHitsUseTheOriginalSource) {
  const heap::search::FullTextIndex index;
  Profile p;
  p.id = QStringLiteral("work");
  p.name = QStringLiteral("Work");
  const auto prefix = QStringLiteral("echo 🔧\n").repeated(1500);
  const QJsonObject a{{"title", "Compile"}, {"lang", "sh"}, {"code", "echo old"}};
  const QJsonObject b{
      {"title", "Compile"}, {"lang", "sh"}, {"tags", QJsonArray{"delivery"}}, {"code", prefix + QStringLiteral("buildstep")}};
  const auto state = [](const QJsonArray& rows) {
    return QString::fromUtf8(QJsonDocument(QJsonObject{{"snippets", rows}}).toJson(QJsonDocument::Compact));
  };
  p.docsState = state({a, b});
  const auto search = [&](const QString& query) {
    return index.search({p}, query, 10, "Notes", "Docs", true);
  };
  const auto hits = search("compile delivery buildstep");
  ASSERT_EQ(hits.size(), 1);
  const auto hit = hits.front().toMap();
  const auto key = hit.value("catalogKey").toString();
  EXPECT_FALSE(key.isEmpty());
  EXPECT_FALSE(key.contains(QStringLiteral("buildstep")));
  EXPECT_EQ(hit.value("matchLine").toInt(), 1500);
  EXPECT_EQ(hit.value("matchLength").toInt(), 9);
  EXPECT_EQ(hit.value("matchOffset").toInt(), prefix.size());
  EXPECT_EQ(hit.value("matchText").toString(), "buildstep");
  EXPECT_LT(hit.value("body").toString().size(), 100);
  EXPECT_EQ(search("delivery").value(0).toMap().value("matchLine").toInt(), -1);
  EXPECT_TRUE(search("missing buildstep").isEmpty());
  EXPECT_TRUE(search("compile").isEmpty());  // title-only hits have a separate ranking
  EXPECT_TRUE(index.search({p}, "buildstep", 10, "Notes", "Docs").isEmpty());
  p.docsState = state({b, a});
  EXPECT_EQ(search("buildstep").value(0).toMap().value("catalogKey").toString(), key);
  p.docsState = state({a});
  EXPECT_TRUE(search("buildstep").isEmpty());
  index.clear();
  p.docsState = state({a, a});
  const auto copies = search("old");
  ASSERT_EQ(copies.size(), 2);
  EXPECT_NE(copies.front().toMap().value("catalogKey"), copies.back().toMap().value("catalogKey"));
}

TEST(PerfOptimizations0131, AppSettingsCachedMapAndFullTextIndex) {
  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  app.setAppSettingsJson(QStringLiteral(R"({"boardCollapsed":["done"],"customNum":42})"));
  EXPECT_EQ(app.appSettings().value(QStringLiteral("customNum")).toInt(), 42);
  app.setAppSettingsJson(QStringLiteral(R"({"boardCollapsed":["done"],"customNum":99})"));
  EXPECT_EQ(app.appSettings().value(QStringLiteral("customNum")).toInt(), 99);

  // FullTextIndex caching, update invalidation, and deletion pruning
  heap::search::FullTextIndex idx;
  Profile p;
  p.id = QStringLiteral("p1");
  p.name = QStringLiteral("Work");
  Note n;
  n.id = QStringLiteral("n1");
  n.title = QStringLiteral("Alpha");
  n.body = QStringLiteral("Initial needle token");
  p.notes.append(n);

  EXPECT_EQ(idx.search({p}, QStringLiteral("needle"), 10, QStringLiteral("Notes"), QStringLiteral("Docs")).size(), 1);
  p.notes[0].body = QStringLiteral("Updated beacon token");
  EXPECT_TRUE(idx.search({p}, QStringLiteral("needle"), 10, QStringLiteral("Notes"), QStringLiteral("Docs")).isEmpty());
  EXPECT_EQ(idx.search({p}, QStringLiteral("beacon"), 10, QStringLiteral("Notes"), QStringLiteral("Docs")).size(), 1);
  p.notes.clear();
  EXPECT_TRUE(idx.search({p}, QStringLiteral("beacon"), 10, QStringLiteral("Notes"), QStringLiteral("Docs")).isEmpty());

  // Multi-profile retrospective cache returns identical report on repeat call
  const QVariantMap r1 = app.periodRetrospective(QStringLiteral("year"), {}, {}, true);
  const QVariantMap r2 = app.periodRetrospective(QStringLiteral("year"), {}, {}, true);
  EXPECT_EQ(r1.value(QStringLiteral("closedCount")), r2.value(QStringLiteral("closedCount")));
  EXPECT_TRUE(r2.value(QStringLiteral("allProfiles")).toBool());
}

TEST(DebugAndSearch0133, DebugSeedDataAndProfileLifecycle) {
  const QDate today(2026, 12, 23);
  const auto light = DebugSeedData::build(DebugSeedData::Scale::Light, today, DebugSeedData::Lang::Ru);
  EXPECT_EQ(light.tasks.size(), 8);
  EXPECT_EQ(light.events.size(), 3);
  EXPECT_EQ(light.people.size(), 3);
  EXPECT_EQ(light.notes.size(), 4);
  for(const Task& t : light.tasks) {
    EXPECT_TRUE(t.externalProvider.isEmpty());
  }

  const auto heavy = DebugSeedData::build(DebugSeedData::Scale::Heavy, today, DebugSeedData::Lang::En);
  EXPECT_EQ(heavy.tasks.size(), 240);
  EXPECT_GE(heavy.events.size(), 40);
  EXPECT_EQ(heavy.people.size(), 20);
  EXPECT_EQ(heavy.notes.size(), 36);
  EXPECT_GE(heavy.notes[0].body.count(QLatin1Char('\n')), 450);
  int doneLastYear = 0;
  for(const Task& t : heavy.tasks) {
    EXPECT_TRUE(t.externalProvider.isEmpty());
    if(t.status == QLatin1String("done") && !t.archived && t.statusChangedAt.isValid() && t.statusChangedAt.date().daysTo(today) <= 365) {
      ++doneLastYear;
    }
  }
  EXPECT_GE(doneLastYear, 120);

  const ControllerDir dir;
  ASSERT_TRUE(dir.isValid());
  AppController app;
  EXPECT_FALSE(app.hasDebugProfile());
  EXPECT_TRUE(app.debugProfileScale().isEmpty());

  EXPECT_EQ(app.openDebugProfile(QStringLiteral("light")), QString::fromLatin1(AppController::kDebugProfileId));
  EXPECT_TRUE(app.hasDebugProfile());
  EXPECT_EQ(app.debugProfileScale(), QStringLiteral("light"));
  EXPECT_EQ(app.tasks()->rowCount(), 8);

  EXPECT_TRUE(app.seedDebugProfile(QStringLiteral("heavy")));
  EXPECT_EQ(app.debugProfileScale(), QStringLiteral("heavy"));
  EXPECT_EQ(app.tasks()->rowCount(), 240);
  EXPECT_GE(app.notes()->rowCount(), 36);
  const QVariantMap retro = app.periodRetrospective(QStringLiteral("year"), {}, {}, false);
  EXPECT_GE(retro.value(QStringLiteral("closedCount")).toInt(), 120);

  EXPECT_FALSE(app.i18nHas(QStringLiteral("en"), QStringLiteral("settings.data.debugProfile")));
  EXPECT_TRUE(app.i18nHas(QStringLiteral("ru"), QStringLiteral("tools.retro.title")));
  EXPECT_FALSE(app.i18nHas(QStringLiteral("en"), QStringLiteral("no.such.key.xyz")));

  app.removeDebugProfile();
  EXPECT_FALSE(app.hasDebugProfile());
  EXPECT_TRUE(app.debugProfileScale().isEmpty());
}

}  // namespace

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");
  QStandardPaths::setTestModeEnabled(true);
  QApplication app(argc, argv);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
