// Unit & integration tests for daily-driver features:
//   - Deep links (tabless://task, note, capture, companion, today + hostile inputs)
//   - Meeting notes (stable keys, template, action-item extraction & linking)
//   - Ticket waits (mentions, unanswered questions, fresh assignments)
//   - Explicit local Git repo discovery
//   - Personal Git sync between two machines (end-to-end against a bare repo)
//   - Extended CLI verbs (waits, next, timer, note --json)
//   - AppController companionData, Scratchpad, Smart URL paste, Meeting notes

#include "AppController.h"
#include "Models.h"

#include "cli/CliCore.h"
#include "cli/CliExecutor.h"
#include "git/RepoDiscovery.h"
#include "git/TicketWaits.h"
#include "notes/MeetingNotes.h"
#include "platform/DeepLink.h"
#include "platform/Paths.h"
#include "sync/GitSyncEngine.h"

#include <QApplication>
#include <QDate>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

// ── 1. Deep links ──────────────────────────────────────────────────────

TEST(DeepLink, ParsesAllValidRoutes) {
  auto t = heap::platform::parseDeepLink(QStringLiteral("tabless://task/APP-112"));
  ASSERT_TRUE(t.has_value());
  EXPECT_EQ(t->kind, heap::platform::DeepLink::Kind::Task);
  EXPECT_EQ(t->target, QStringLiteral("APP-112"));

  auto tf = heap::platform::parseDeepLink(QStringLiteral("tabless://task/web#42"));
  ASSERT_TRUE(tf.has_value());
  EXPECT_EQ(tf->kind, heap::platform::DeepLink::Kind::Task);
  EXPECT_EQ(tf->target, QStringLiteral("web#42"));

  auto n = heap::platform::parseDeepLink(QStringLiteral("tabless://note/note-abc_1"));
  ASSERT_TRUE(n.has_value());
  EXPECT_EQ(n->kind, heap::platform::DeepLink::Kind::Note);
  EXPECT_EQ(n->target, QStringLiteral("note-abc_1"));

  auto cap = heap::platform::parseDeepLink(QStringLiteral("tabless://capture?text=Review%20PR%20p1"));
  ASSERT_TRUE(cap.has_value());
  EXPECT_EQ(cap->kind, heap::platform::DeepLink::Kind::Capture);
  EXPECT_EQ(cap->target, QStringLiteral("Review PR p1"));

  auto comp = heap::platform::parseDeepLink(QStringLiteral("tabless://companion"));
  ASSERT_TRUE(comp.has_value());
  EXPECT_EQ(comp->kind, heap::platform::DeepLink::Kind::Companion);

  auto td = heap::platform::parseDeepLink(QStringLiteral("tabless://today"));
  ASSERT_TRUE(td.has_value());
  EXPECT_EQ(td->kind, heap::platform::DeepLink::Kind::Today);
}

TEST(DeepLink, RejectsHostileAndUnknownUris) {
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("heap://notify?id=1")).has_value());
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("https://example.com/task/1")).has_value());
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("tabless://task/../../etc/passwd")).has_value());
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("tabless://note/bad/path")).has_value());
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("tabless://task/")).has_value());
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("tabless://unknown/123")).has_value());
  const QString huge(heap::platform::kMaxDeepLinkTargetLen + 200, QLatin1Char('a'));
  EXPECT_FALSE(heap::platform::parseDeepLink(QStringLiteral("tabless://capture?text=") + huge).has_value());
}

TEST(DeepLink, BuildersRoundTrip) {
  const QString tl = heap::platform::taskDeepLink(QStringLiteral("APP-77"));
  auto parsed = heap::platform::parseDeepLink(tl);
  ASSERT_TRUE(parsed.has_value());
  EXPECT_EQ(parsed->kind, heap::platform::DeepLink::Kind::Task);
  EXPECT_EQ(parsed->target, QStringLiteral("APP-77"));
}

// ── 2. Meeting notes & action items ────────────────────────────────────

TEST(MeetingNotes, StableKeysAndTemplate) {
  const QDate d(2026, 12, 14);
  EXPECT_EQ(heap::notes::meetingNoteKey(QStringLiteral("ev-1"), QStringLiteral("Daily"), d), QStringLiteral("ev:ev-1@2026-12-14"));
  EXPECT_EQ(heap::notes::meetingNoteFallbackKey(QStringLiteral("  Daily   Standup "), d), QStringLiteral("title:daily standup@2026-12-14"));

  const QString body = heap::notes::buildMeetingNoteBody(QStringLiteral("Design review"),
                                                         d,
                                                         11.5,
                                                         12.25,
                                                         QStringLiteral("Maya, Tom"),
                                                         QStringLiteral("https://meet.example/abc"),
                                                         QStringLiteral("en"));
  EXPECT_TRUE(body.contains(QStringLiteral("# Design review")));
  EXPECT_TRUE(body.contains(QStringLiteral("11:30–12:15")));
  EXPECT_TRUE(body.contains(QStringLiteral("Maya, Tom")));
  EXPECT_TRUE(body.contains(QStringLiteral("https://meet.example/abc")));
}

TEST(MeetingNotes, ExtractsUnlinkedActionItemsAndIgnoresCodeFences) {
  const QString body = QStringLiteral(
      "# Sync\n"
      "- [ ] Send schema to Maya\n"
      "- [x] Already done\n"
      "- [ ] Linked item (#APP-12)\n"
      "```\n"
      "- [ ] Inside code block\n"
      "```\n"
      "* [ ] Update CI cache\n");
  const auto items = heap::notes::extractActionItems(body);
  ASSERT_EQ(items.size(), 2);
  EXPECT_EQ(items.at(0).text, QStringLiteral("Send schema to Maya"));
  EXPECT_EQ(items.at(1).text, QStringLiteral("Update CI cache"));

  const QString linked = heap::notes::appendTaskLinkToLine(body, items.at(0).lineIndex, QStringLiteral("TASK-9"));
  EXPECT_TRUE(linked.contains(QStringLiteral("- [ ] Send schema to Maya (#TASK-9)")));
  // Re-extracting skips the newly linked line.
  const auto after = heap::notes::extractActionItems(linked);
  ASSERT_EQ(after.size(), 1);
  EXPECT_EQ(after.at(0).text, QStringLiteral("Update CI cache"));
}

// ── 3. Ticket waits ────────────────────────────────────────────────────

TEST(TicketWaits, DetectsMentionQuestionAndReplyClears) {
  Task t;
  t.id = QStringLiteral("APP-50");
  t.externalProvider = QStringLiteral("jira");
  t.assignee = QStringLiteral("alice");

  const QDateTime t1(QDate(2026, 12, 14), QTime(10, 0), QTimeZone::utc());
  const QDateTime t2(QDate(2026, 12, 14), QTime(11, 0), QTimeZone::utc());
  const QDateTime t3(QDate(2026, 12, 14), QTime(12, 0), QTimeZone::utc());
  const QStringList me = {QStringLiteral("alice")};

  QVector<heap::git::TicketCommentInput> comments = {
      {QStringLiteral("bob"), QStringLiteral("Hey @alice can you check this?"), t1},
  };
  auto r1 = heap::git::judgeTicketWait(t, comments, me, QDateTime(), false);
  EXPECT_TRUE(r1.waiting);
  EXPECT_TRUE(r1.mentioned);

  // Alice replies -> wait clears.
  comments.append({QStringLiteral("alice"), QStringLiteral("On it!"), t2});
  auto r2 = heap::git::judgeTicketWait(t, comments, me, t2, false);
  EXPECT_FALSE(r2.waiting);

  // Bob asks a follow-up question after Alice's reply -> waiting again.
  comments.append({QStringLiteral("bob"), QStringLiteral("Should we backport to 0.10?"), t3});
  auto r3 = heap::git::judgeTicketWait(t, comments, me, t2, false);
  EXPECT_TRUE(r3.waiting);
  EXPECT_TRUE(r3.question);

  // Done column never waits.
  auto rDone = heap::git::judgeTicketWait(t, comments, me, t2, true);
  EXPECT_FALSE(rDone.waiting);
}

// ── 4. Local repo discovery ────────────────────────────────────────────

TEST(RepoDiscovery, FindsDepth1AndDepth2ReposAndSkipsExcluded) {
  QTemporaryDir root;
  ASSERT_TRUE(root.isValid());
  QDir d(root.path());
  ASSERT_TRUE(d.mkpath(QStringLiteral("repo-a/.git")));
  ASSERT_TRUE(d.mkpath(QStringLiteral("org/repo-b/.git")));
  ASSERT_TRUE(d.mkpath(QStringLiteral("node_modules/ignored/.git")));

  const auto found = heap::git::discoverGitRepos({root.path()}, {d.filePath(QStringLiteral("repo-a"))});
  ASSERT_EQ(found.size(), 1);
  EXPECT_EQ(found.first().name, QStringLiteral("repo-b"));
}

// ── 5. Personal Git sync between 2 machines ────────────────────────────

TEST(GitSyncEngine, TwoMachinesDivergeMergeAndConflict) {
  const QString gitExe = QStandardPaths::findExecutable(QStringLiteral("git"));
  if(gitExe.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }

  QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  QDir d(tmp.path());
  const QString barePath = d.filePath(QStringLiteral("remote.git"));
  ASSERT_TRUE(d.mkpath(barePath));
  {
    QProcess init;
    init.setWorkingDirectory(barePath);
    init.start(gitExe, {QStringLiteral("init"), QStringLiteral("--bare")});
    ASSERT_TRUE(init.waitForFinished(10000));
    ASSERT_EQ(init.exitCode(), 0);
  }

  Profile pA;
  pA.id = QStringLiteral("work");
  pA.name = QStringLiteral("Work");
  Task t1;
  t1.id = QStringLiteral("TASK-1");
  t1.title = QStringLiteral("Initial task");
  t1.status = QStringLiteral("todo");
  pA.tasks.append(t1);

  heap::sync::SyncStateBundle bundleA;
  bundleA.profiles.append(pA);

  // Machine A initial sync -> pushes TASK-1.
  auto resA1 =
      heap::sync::runGitSync(gitExe, barePath, d.filePath(QStringLiteral("mA/work")), d.filePath(QStringLiteral("mA/base")), bundleA);
  ASSERT_TRUE(resA1.ok) << resA1.error.toStdString();
  EXPECT_TRUE(resA1.pushed);

  // Machine B empty -> pulls TASK-1.
  heap::sync::SyncStateBundle emptyB;
  auto resB1 =
      heap::sync::runGitSync(gitExe, barePath, d.filePath(QStringLiteral("mB/work")), d.filePath(QStringLiteral("mB/base")), emptyB);
  ASSERT_TRUE(resB1.ok) << resB1.error.toStdString();
  EXPECT_TRUE(resB1.changed);
  ASSERT_EQ(resB1.merged.profiles.size(), 1);
  ASSERT_EQ(resB1.merged.profiles.first().tasks.size(), 1);
  EXPECT_EQ(resB1.merged.profiles.first().tasks.first().title, QStringLiteral("Initial task"));

  // Machine A adds TASK-2, Machine B adds TASK-3 -> clean merge, zero conflicts.
  Task t2;
  t2.id = QStringLiteral("TASK-2");
  t2.title = QStringLiteral("From A");
  t2.status = QStringLiteral("todo");
  resA1.merged.profiles[0].tasks.append(t2);
  auto resA2 =
      heap::sync::runGitSync(gitExe, barePath, d.filePath(QStringLiteral("mA/work")), d.filePath(QStringLiteral("mA/base")), resA1.merged);
  ASSERT_TRUE(resA2.ok) << resA2.error.toStdString();

  Task t3;
  t3.id = QStringLiteral("TASK-3");
  t3.title = QStringLiteral("From B");
  t3.status = QStringLiteral("todo");
  resB1.merged.profiles[0].tasks.append(t3);
  auto resB2 =
      heap::sync::runGitSync(gitExe, barePath, d.filePath(QStringLiteral("mB/work")), d.filePath(QStringLiteral("mB/base")), resB1.merged);
  ASSERT_TRUE(resB2.ok) << resB2.error.toStdString();
  EXPECT_TRUE(resB2.conflicts.isEmpty());
  EXPECT_EQ(resB2.merged.profiles.first().tasks.size(), 3);
}

// ── 6. Extended CLI verbs & AppController integration ──────────────────

TEST(DailyDriverCliAndController, NewVerbsAndMeetingNotesFlow) {
  AppController c;

  // Add a task and verify smart URL lookup + timer CLI + companionData.
  QVariantMap draft = c.newTaskDraft(QStringLiteral("prog"));
  draft.insert(QStringLiteral("title"), QStringLiteral("Fix auth race"));
  draft.insert(QStringLiteral("desc"), QStringLiteral("See https://github.com/org/repo/issues/99"));
  ASSERT_TRUE(c.saveTask(draft));
  const QString taskId = draft.value(QStringLiteral("id")).toString();

  const QVariantMap urlHit = c.findTaskByExternalUrl(QStringLiteral("https://github.com/org/repo/issues/99/"));
  EXPECT_EQ(urlHit.value(QStringLiteral("id")).toString(), taskId);

  // CLI timer start / status / stop
  const QDateTime now = QDateTime::currentDateTime();
  auto startParsed = heap::cli::parseArgs({QStringLiteral("timer"), QStringLiteral("start"), taskId, QStringLiteral("--json")});
  ASSERT_TRUE(startParsed.ok) << startParsed.error.toStdString();
  auto startRes = heap::cli::execute(c, startParsed.request, now);
  EXPECT_EQ(startRes.exitCode, heap::cli::kExitOk);
  EXPECT_TRUE(QJsonDocument::fromJson(startRes.out.toUtf8()).object().value(QStringLiteral("running")).toBool());

  const QVariantMap comp = c.companionData();
  EXPECT_EQ(comp.value(QStringLiteral("activeTask")).toMap().value(QStringLiteral("id")).toString(), taskId);

  auto stopParsed = heap::cli::parseArgs({QStringLiteral("timer"), QStringLiteral("stop"), QStringLiteral("--json")});
  ASSERT_TRUE(stopParsed.ok);
  auto stopRes = heap::cli::execute(c, stopParsed.request, now);
  EXPECT_EQ(stopRes.exitCode, heap::cli::kExitOk);
  EXPECT_FALSE(QJsonDocument::fromJson(stopRes.out.toUtf8()).object().value(QStringLiteral("running")).toBool());

  // CLI waits & next & note
  auto waitsParsed = heap::cli::parseArgs({QStringLiteral("waits"), QStringLiteral("--json")});
  ASSERT_TRUE(waitsParsed.ok);
  EXPECT_EQ(heap::cli::execute(c, waitsParsed.request, now).exitCode, heap::cli::kExitOk);

  auto nextParsed = heap::cli::parseArgs({QStringLiteral("next"), QStringLiteral("--json")});
  ASSERT_TRUE(nextParsed.ok);
  EXPECT_EQ(heap::cli::execute(c, nextParsed.request, now).exitCode, heap::cli::kExitOk);

  auto noteParsed = heap::cli::parseArgs({QStringLiteral("note"), QStringLiteral("Check staging DB"), QStringLiteral("--json")});
  ASSERT_TRUE(noteParsed.ok);
  auto noteRes = heap::cli::execute(c, noteParsed.request, now);
  EXPECT_EQ(noteRes.exitCode, heap::cli::kExitOk);
  EXPECT_FALSE(QJsonDocument::fromJson(noteRes.out.toUtf8()).object().value(QStringLiteral("noteId")).toString().isEmpty());

  // Scratchpad persistence
  c.setScratchpadText(QStringLiteral("SELECT 1;"));
  EXPECT_EQ(c.scratchpadText(), QStringLiteral("SELECT 1;"));

  // Meeting note -> extract action items -> tasks
  QVariantMap ev = c.newEventDraft(10.0, QDate(2026, 12, 14));
  ev.insert(QStringLiteral("title"), QStringLiteral("Architecture Sync"));
  ev.insert(QStringLiteral("end"), 11.0);
  ev.insert(QStringLiteral("attendees"), QStringLiteral("Maya, Alex"));
  c.saveEvent(ev);
  const QString evId = ev.value(QStringLiteral("id")).toString();

  const QString noteId = c.openOrCreateMeetingNote(evId, QDate(2026, 12, 14));
  ASSERT_FALSE(noteId.isEmpty());
  EXPECT_EQ(c.meetingNoteIdFor(evId, QStringLiteral("Architecture Sync"), QDate(2026, 12, 14)), noteId);
  // Same event id re-opens existing note instead of creating a duplicate.
  EXPECT_EQ(c.openOrCreateMeetingNote(evId, QDate(2026, 12, 14)), noteId);

  c.setNoteBody(noteId, QStringLiteral("# Architecture Sync\n- [ ] Write RFC\n- [ ] Benchmark parser\n"));
  EXPECT_EQ(c.extractNoteActionItems(noteId), 2);
  EXPECT_EQ(c.extractNoteActionItems(noteId), 0);  // idempotent

  // Deep link signals
  QSignalSpy openSpy(&c, &AppController::openTaskRequested);
  EXPECT_TRUE(c.handleDeepLink(QStringLiteral("tabless://task/") + taskId));
  EXPECT_EQ(openSpy.count(), 1);

  // Workspace Studio helpers: background import + blur + cleanup, and widget query
  const QString srcImgPath = heap::paths::dataDir() + QStringLiteral("/probe_wall.png");
  QImage probeImg(320, 200, QImage::Format_ARGB32);
  probeImg.fill(QColor(30, 80, 140));
  ASSERT_TRUE(probeImg.save(srcImgPath, "PNG"));
  const QVariantMap bgRes = c.importWorkspaceBackground(srcImgPath);
  ASSERT_TRUE(bgRes.value(QStringLiteral("ok")).toBool()) << qPrintable(bgRes.value(QStringLiteral("error")).toString());
  const QString imgLocal = QUrl(bgRes.value(QStringLiteral("imageUrl")).toString()).toLocalFile();
  const QString blurLocal = QUrl(bgRes.value(QStringLiteral("blurUrl")).toString()).toLocalFile();
  EXPECT_TRUE(QFile::exists(imgLocal));
  EXPECT_TRUE(QFile::exists(blurLocal));
  const QVariantMap assetRes = c.importWorkspaceAsset(srcImgPath);
  ASSERT_TRUE(assetRes.value(QStringLiteral("ok")).toBool()) << qPrintable(assetRes.value(QStringLiteral("error")).toString());
  const QString assetLocal = QUrl(assetRes.value(QStringLiteral("imageUrl")).toString()).toLocalFile();
  EXPECT_TRUE(QFile::exists(assetLocal));

  c.clearWorkspaceBackground();
  EXPECT_FALSE(QFile::exists(imgLocal));
  EXPECT_FALSE(QFile::exists(blurLocal));
  EXPECT_TRUE(QFile::exists(assetLocal));

  QVariantMap p1Draft = c.newTaskDraft(QStringLiteral("prog"));
  p1Draft.insert(QStringLiteral("title"), QStringLiteral("Urgent hotfix"));
  p1Draft.insert(QStringLiteral("priority"), QStringLiteral("P1"));
  c.saveTask(p1Draft);
  const QVariantList widgetHits = c.queryTasksForWidget(QStringLiteral("is:open priority:p0,p1"), 10);
  EXPECT_FALSE(widgetHits.isEmpty());
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  heap::paths::setDataDir(scratch.path());
  qputenv("HEAP_DATA_DIR", scratch.path().toUtf8());
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
