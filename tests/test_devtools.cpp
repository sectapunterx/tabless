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
#include "git/GitWatcher.h"
#include "recap/PeriodRetro.h"
#include "search/FullTextIndex.h"

#include <QApplication>
#include <QDate>
#include <QDateTime>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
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
  EXPECT_TRUE(validRes[1].subtitle.contains(QStringLiteral("valid")));

  const QDateTime after = QDateTime::fromSecsSinceEpoch(1734876000, QTimeZone::utc());
  const auto expRes = heap::devtools::evaluate(token, after);
  ASSERT_GE(expRes.size(), 2);
  EXPECT_TRUE(expRes[1].subtitle.contains(QStringLiteral("EXPIRED")));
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
  EXPECT_EQ(rep.focusSeconds, 10800);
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

TEST(PeriodRetroTest, AggregatesSessionsOnActualDatesAndUsesEffectivePriorityAndLocalTags) {
  Profile p;
  p.id = QStringLiteral("work");
  p.name = QStringLiteral("Work");
  p.statuses = {
      QVariantMap{{QStringLiteral("id"), QStringLiteral("todo")}, {QStringLiteral("category"), QStringLiteral("todo")}},
      QVariantMap{{QStringLiteral("id"), QStringLiteral("done")}, {QStringLiteral("category"), QStringLiteral("done")}},
  };
  Task t;
  t.id = QStringLiteral("T-99");
  t.title = QStringLiteral("Retro accuracy task");
  t.status = QStringLiteral("done");
  t.priority = QStringLiteral("P3");
  t.local.myPriority = QStringLiteral("P0");
  t.local.tags = {LocalTag{QStringLiteral("mytag"), QStringLiteral("#ff0000")}};
  // Session ran on Dec 2, task closed on Dec 15.
  t.local.sessions = {TimerSession{QStringLiteral("s1"),
                                   QDateTime(QDate(2026, 12, 2), QTime(10, 0)),
                                   QDateTime(QDate(2026, 12, 2), QTime(12, 0)),
                                   0,
                                   QStringLiteral("deep work")}};
  t.trackedSeconds = 7200;
  t.statusChangedAt = QDateTime(QDate(2026, 12, 15), QTime(16, 0));
  p.tasks = {t};

  heap::recap::RetroInput in;
  in.profiles = {p};
  in.fromDate = QDate(2026, 12, 1);
  in.toDate = QDate(2026, 12, 31);
  in.activeProfileId = p.id;
  in.preset = QStringLiteral("quarter");

  const auto rep = heap::recap::buildRetro(in);
  EXPECT_EQ(rep.byPriority.value(QStringLiteral("P0")), 1);
  EXPECT_EQ(rep.byPriority.value(QStringLiteral("P3")), 0);
  ASSERT_EQ(rep.closedTasks.size(), 1);
  EXPECT_EQ(rep.closedTasks[0].profileId, QStringLiteral("work"));
  bool sawMyTag = false;
  for(const auto& c : rep.topLabels) {
    if(c.key == QStringLiteral("mytag") && c.count == 1) {
      sawMyTag = true;
    }
  }
  EXPECT_TRUE(sawMyTag);
  // 120 minutes must be on Dec 2, NOT Dec 15!
  int dec2Mins = -1;
  int dec15Mins = -1;
  for(const auto& d : rep.heatmap) {
    if(d.date == QDate(2026, 12, 2)) {
      dec2Mins = d.trackedMinutes;
    } else if(d.date == QDate(2026, 12, 15)) {
      dec15Mins = d.trackedMinutes;
    }
  }
  EXPECT_EQ(dec2Mins, 120);
  EXPECT_EQ(dec15Mins, 0);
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

TEST(AppControllerDevToolsTest, DefaultsAndWorkflows) {
  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  qputenv("HEAP_DATA_DIR", dir.path().toUtf8());
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");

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

  app.saveContextBreadcrumb(id, QStringLiteral("Line 42 in pool.cpp"));
  EXPECT_EQ(app.contextBreadcrumb(id).value(QStringLiteral("note")).toString(), QStringLiteral("Line 42 in pool.cpp"));

  const QVariantMap dw = app.deepWorkSummary(QDate(2026, 12, 22));
  EXPECT_GE(dw.value(QStringLiteral("count")).toInt(), 1);
  EXPECT_GE(dw.value(QStringLiteral("bestMinutes")).toInt(), 90);
}

TEST(DevToolsFixes, BreadcrumbPersistsInTaskLocalAndDeepWorkUsesWorkdayAndRecurrence) {
  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  qputenv("HEAP_DATA_DIR", dir.path().toUtf8());
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");

  AppController app;
  QVariantMap draft = app.newTaskDraft(QStringLiteral("todo"));
  draft.insert(QStringLiteral("_isNew"), true);
  draft.insert(QStringLiteral("title"), QStringLiteral("Sync task"));
  ASSERT_TRUE(app.saveTask(draft));
  const QString id = draft.value(QStringLiteral("id")).toString();

  app.saveContextBreadcrumb(id, QStringLiteral("Paused at parser.cpp:120"));
  const int row = app.tasks()->indexOfId(id);
  ASSERT_GE(row, 0);
  EXPECT_EQ(
      app.tasks()->items().at(row).local.extra.value(QStringLiteral("breadcrumb")).toObject().value(QStringLiteral("note")).toString(),
      QStringLiteral("Paused at parser.cpp:120"));

  // Deep work respects workdayStart/workdayEnd and recurring events.
  app.setWorkdayStart(10);
  app.setWorkdayEnd(16);
  QVariantMap ev;
  ev.insert(QStringLiteral("_isNew"), true);
  ev.insert(QStringLiteral("title"), QStringLiteral("Daily standup"));
  ev.insert(QStringLiteral("date"), QDate(2026, 12, 21));
  ev.insert(QStringLiteral("start"), 12.0);
  ev.insert(QStringLiteral("end"), 13.0);
  ev.insert(QStringLiteral("rrule"), QStringLiteral("FREQ=DAILY"));
  app.saveEvent(ev);
  const QVariantMap dw = app.deepWorkSummary(QDate(2026, 12, 22));
  EXPECT_EQ(dw.value(QStringLiteral("bestMinutes")).toInt(), 180);  // 13:00-16:00
}

TEST(DevToolsFixes, OnGitCommitsResolvesMirroredTaskId) {
  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  qputenv("HEAP_DATA_DIR", dir.path().toUtf8());
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");

  AppController app;
  Task jira;
  jira.id = QStringLiteral("jira-PROJ-77");
  jira.title = QStringLiteral("Mirrored task");
  jira.status = QStringLiteral("todo");
  jira.externalId = QStringLiteral("PROJ-77");
  jira.externalProvider = QStringLiteral("jira");
  app.tasks()->reset({jira});

  QVariantMap commitsByTask;
  commitsByTask.insert(QStringLiteral("PROJ-77"),
                       QVariantList{QVariantMap{{QStringLiteral("sha"), QStringLiteral("abc1234")},
                                                {QStringLiteral("subject"), QStringLiteral("PROJ-77 fix")},
                                                {QStringLiteral("at"), QDateTime::currentDateTime()}}});
  auto* watcher = app.findChild<heap::git::GitWatcher*>();
  ASSERT_NE(watcher, nullptr);
  emit watcher->commitsUpdated(QStringLiteral("/repo"), commitsByTask);
  const int row = app.tasks()->indexOfId(QStringLiteral("jira-PROJ-77"));
  ASSERT_GE(row, 0);
  const QVariantList commits = app.tasks()->data(app.tasks()->index(row, 0), TaskModel::RecentCommitsRole).toList();
  EXPECT_EQ(commits.size(), 1);
}

TEST(PerfOptimizations0131, I18nCatalogLookupFallbackAndDict) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");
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

TEST(PerfOptimizations0131, AppSettingsCachedMapAndFullTextIndex) {
  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  qputenv("HEAP_DATA_DIR", dir.path().toUtf8());
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");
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

  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  qputenv("HEAP_DATA_DIR", dir.path().toUtf8());
  qputenv("HEAP_DISABLE_GLOBAL_HOTKEYS", "1");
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

  EXPECT_TRUE(app.i18nHas(QStringLiteral("en"), QStringLiteral("settings.data.debugProfile")));
  EXPECT_TRUE(app.i18nHas(QStringLiteral("ru"), QStringLiteral("tools.retro.title")));
  EXPECT_FALSE(app.i18nHas(QStringLiteral("en"), QStringLiteral("no.such.key.xyz")));

  app.removeDebugProfile();
  EXPECT_FALSE(app.hasDebugProfile());
  EXPECT_TRUE(app.debugProfileScale().isEmpty());
}

}  // namespace

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QApplication app(argc, argv);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
