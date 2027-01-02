// Unit & integration tests for daily-driver features:
//   - Deep links (tabless://task, note, capture, companion, today + hostile inputs)
//   - Meeting notes (stable keys, template, action-item extraction & linking)
//   - Explicit local Git repo discovery
//   - Personal Git sync between two machines (end-to-end against a bare repo)
//   - Extended CLI verbs (waits, next, timer, note --json)
//   - AppController companionData, Scratchpad, Smart URL paste, Meeting notes

#include "AppController.h"
#include "Models.h"
#include "WindowPlacement.h"

#include "cli/CliCore.h"
#include "cli/CliExecutor.h"
#include "git/RepoDiscovery.h"
#include "keys/KeyRouter.h"
#include "local/Sessions.h"
#include "markdown/MarkdownEditorController.h"
#include "notes/MeetingNotes.h"
#include "platform/DeepLink.h"
#include "platform/Paths.h"
#include "storage/Attachments.h"
#include "sync/GitSyncEngine.h"
#include "sync/GitSyncPolicy.h"
#include "sync/SyncSerializer.h"

#include <QApplication>
#include <QDate>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileOpenEvent>
#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeyEvent>
#include <QProcess>
#include <QQmlComponent>
#include <QQuickItem>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTextCursor>
#include <QTextDocument>
#include <QUrl>
#include <QWindow>

#include <gtest/gtest.h>

#include <memory>

TEST(DesktopKeyboard, HoldingEscapeDismissesOneLayerOnlyInTheRoutedWindow) {
  // No native window is created or shown. Deliver both Qt events directly
  // so this covers the auto-repeat bit that QML keyClick cannot express.
  struct Receiver final : QWindow {
    int presses = 0;

    bool event(QEvent* e) override {
      if(e->type() == QEvent::KeyPress) {
        ++presses;
        return true;
      }
      return QWindow::event(e);
    }
  };

  const auto escape = [](QWindow* target, bool repeat) {
    QKeyEvent press(QEvent::KeyPress, Qt::Key_Escape, Qt::NoModifier, QString(), repeat);
    QCoreApplication::sendEvent(target, &press);
  };
  Receiver other;
  KeyRouter keys;
  {
    Receiver tool;
    keys.setWindow(&tool);
    escape(&tool, false);
    escape(&tool, true);
    escape(&tool, true);
    EXPECT_EQ(tool.presses, 1);
    escape(&other, true);
    EXPECT_EQ(other.presses, 1);
    escape(&tool, false);
    EXPECT_EQ(tool.presses, 2);
  }
  // A router whose tool was destroyed must not become application-wide.
  escape(&other, true);
  EXPECT_EQ(other.presses, 2);
}

namespace {

// Drive the filter directly so a missing ShortcutOverride or KeyPress is
// reproducible without opening a native window or waiting for the OS.
struct RoutedKeyboard {
  QJSEngine js;
  QWindow window;

  struct Router : KeyRouter {
    using KeyRouter::eventFilter;
  } keys;

  RoutedKeyboard() {
    keys.setWindow(&window);
    keys.setHandler(js.evaluate(QStringLiteral("var ran = []; (function(ids, dry) { if (!dry) ran.push(ids); return ids; })")));
  }

  QString commands() {
    return js.evaluate(QStringLiteral("ran.join(',')")).toString();
  }

  int count() const {
    return js.globalObject().property(QStringLiteral("ran")).property(QStringLiteral("length")).toInt();
  }

  bool key(QEvent::Type type, int code, Qt::KeyboardModifiers mods = {}, bool repeat = false, const QString& text = {}) {
    QKeyEvent event(type, code, mods, text, repeat);
    return keys.eventFilter(&window, &event);
  }

  bool press(int code, Qt::KeyboardModifiers mods = {}, bool repeat = false, const QString& text = {}) {
    const bool taken = key(QEvent::ShortcutOverride, code, mods, repeat, text);
    EXPECT_EQ(key(QEvent::KeyPress, code, mods, repeat, text), taken);
    return taken;
  }
};

}  // namespace

TEST(DesktopKeyboard, DeactivationCancelsAPrefixOnlyForItsOwnWindow) {
  RoutedKeyboard k;
  k.keys.setBindings(
      {QVariantMap{{"id", "section.knowledge.alt"}, {"sequence", "G, N"}}, QVariantMap{{"id", "task.done"}, {"sequence", "D"}}});
  QWindow other;
  QEvent away(QEvent::WindowDeactivate);
  QEvent back(QEvent::WindowActivate);
  ASSERT_TRUE(k.press(Qt::Key_G));
  k.keys.eventFilter(&other, &away);
  EXPECT_EQ(k.keys.pending(), "G");
  ASSERT_TRUE(k.press(Qt::Key_N));
  EXPECT_EQ(k.commands(), "section.knowledge.alt");

  ASSERT_TRUE(k.press(Qt::Key_G));
  QSignalSpy alt(&k.keys, &KeyRouter::altHeldChanged);
  k.press(Qt::Key_Alt);
  k.keys.eventFilter(&k.window, &away);
  EXPECT_TRUE(k.keys.pending().isEmpty());
  ASSERT_EQ(alt.size(), 2);
  EXPECT_FALSE(alt.last().first().toBool());
  k.keys.eventFilter(&k.window, &back);
  EXPECT_FALSE(k.press(Qt::Key_N));
  EXPECT_EQ(k.commands(), "section.knowledge.alt");

  // An unfinished type-to-search decision cannot cross a window switch,
  // including when the window manager did not deliver an Alt press.
  k.keys.setHoldUnlive(true);
  k.keys.setTypingHoldMs(150);
  const QSignalSpy typed(&k.keys, &KeyRouter::typedText);
  ASSERT_TRUE(k.press(Qt::Key_D, {}, false, "d"));
  k.keys.eventFilter(&k.window, &away);
  k.keys.eventFilter(&k.window, &back);
  EXPECT_FALSE(k.press(Qt::Key_A, {}, false, "a"));
  EXPECT_EQ(typed.size(), 0);
  EXPECT_EQ(k.commands(), "section.knowledge.alt");
}

TEST(DesktopKeyboard, InterruptedOverrideCannotSwallowTheNextDeliberatePress) {
  RoutedKeyboard k;
  k.keys.setBindings({QVariantMap{{"id", "task.new"}, {"sequence", "Ctrl+N"}}});
  QEvent away(QEvent::WindowDeactivate);
  QEvent back(QEvent::WindowActivate);
  ASSERT_TRUE(k.key(QEvent::ShortcutOverride, Qt::Key_N, Qt::ControlModifier));
  k.keys.eventFilter(&k.window, &away);
  k.keys.eventFilter(&k.window, &back);
  EXPECT_TRUE(k.key(QEvent::KeyPress, Qt::Key_N, Qt::ControlModifier));
  EXPECT_EQ(k.count(), 2);

  // The keymap may consume a Qt shortcut without delivering its press.
  EXPECT_FALSE(k.key(QEvent::ShortcutOverride, Qt::Key_N));
  k.key(QEvent::KeyRelease, Qt::Key_N);
  EXPECT_TRUE(k.key(QEvent::KeyPress, Qt::Key_N, Qt::ControlModifier));
  EXPECT_TRUE(k.press(Qt::Key_N, Qt::ControlModifier, true));
  EXPECT_EQ(k.count(), 3);
  EXPECT_TRUE(k.press(Qt::Key_N, Qt::ControlModifier));
  EXPECT_EQ(k.count(), 4);
  EXPECT_FALSE(k.key(QEvent::ShortcutOverride, Qt::Key_N));
  EXPECT_FALSE(k.key(QEvent::KeyPress, Qt::Key_A));
  EXPECT_TRUE(k.key(QEvent::KeyPress, Qt::Key_N, Qt::ControlModifier));
  EXPECT_EQ(k.count(), 5);
}

TEST(DesktopKeyboard, CyrillicShortcutRunsOncePerPressAndTheLatinChordStaysWithQt) {
  RoutedKeyboard k;
  k.keys.setBindings({QVariantMap{{"id", "task.new"}, {"sequence", "Ctrl+N"}}});
  k.keys.setQtOwned({QStringLiteral("task.new")});
  k.keys.setLayout(QStringLiteral("other"));
  EXPECT_FALSE(k.press(Qt::Key_N, Qt::ControlModifier));
  EXPECT_TRUE(k.commands().isEmpty());
  constexpr int cyrillicTe = 0x0422;  // Т on the physical N key (ЙЦУКЕН)
  EXPECT_TRUE(k.press(cyrillicTe, Qt::ControlModifier));
  EXPECT_TRUE(k.press(cyrillicTe, Qt::ControlModifier, true));
  EXPECT_EQ(k.commands(), "task.new");
  EXPECT_TRUE(k.press(cyrillicTe, Qt::ControlModifier));
  EXPECT_EQ(k.count(), 2);
}

TEST(WindowPlacement, KeepsNegativeCoordinatesAndDeliberateSpansButNotMissingDisplays) {
  const QRect primary(0, 25, 1440, 835);
  const QRect left(-1600, 0, 1600, 900);
  const QMargins frame(5, 28, 5, 5);
  const QList<QRect> both{primary, left};
  const QRect onLeft(-1520, 64, 900, 600);
  EXPECT_EQ(WindowPlacement::fit(onLeft, frame, both, true), onLeft);
  const QRect across(-360, 80, 1200, 720);
  EXPECT_EQ(WindowPlacement::fit(across, frame, both, true), across);
  const auto moved = WindowPlacement::fit(onLeft, frame, {primary}, true);
  EXPECT_TRUE(primary.contains(moved.marginsAdded(frame)));
  EXPECT_EQ(moved.size(), onLeft.size());
  EXPECT_NEAR(moved.center().x(), primary.center().x(), 1);
  // A virtual desktop bounding box includes the dead zone between displays.
  const QRect separated(-1800, 0, 1600, 900);
  EXPECT_TRUE(primary.contains(WindowPlacement::fit(across, frame, {primary, separated}, true).marginsAdded(frame)));
}

TEST(WindowPlacement, AccountsForTheTitleBarAndForDocksOnEveryEdge) {
  const QMargins frame(5, 28, 5, 5);
  const QRect screen(60, 25, 1300, 710);
  const auto fit = [&](const QRect& rect) {
    return WindowPlacement::fit(rect, frame, {screen}, true);
  };
  const auto partial = fit(QRect(90, -400, 900, 560));
  EXPECT_EQ(partial, QRect(90, 53, 900, 560));
  EXPECT_EQ(fit(QRect(-50, -780, 2200, 1010)).marginsAdded(frame), screen);
  const auto firstLaunch = WindowPlacement::fit(QRect(0, 0, 1440, 900), frame, {screen}, false);
  EXPECT_EQ(firstLaunch.marginsAdded(frame), screen);
  EXPECT_EQ(fit(firstLaunch), firstLaunch);
}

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

TEST(DeepLink, DesktopKeepsEarlyUrlsAndHandlesRepeatedLaunchesExactlyOnce) {
  QObject desktop;
  heap::platform::DesktopLinks links(&desktop);
  const auto send = [&desktop](const QString& raw) {
    QFileOpenEvent file{QUrl(raw)};
    QCoreApplication::sendEvent(&desktop, &file);
  };
  const auto capture = heap::platform::captureDeepLink(QStringLiteral("Open %2F"));
  const auto task = heap::platform::taskDeepLink(QStringLiteral("PAY-23"), QStringLiteral("work"));
  send(capture);
  links.setLaunchUri(capture);  // argv and FileOpen refer to the same launch
  send(QStringLiteral("file:///tmp/ignored"));
  send(QStringLiteral("tabless://capture?profile=other"));
  send(QStringLiteral("tabless://notify?id=123"));
  send(task);
  EXPECT_EQ(links.firstPending(), capture);
  QStringList received;
  links.start([&received](const QString& uri) {
    received.append(uri);
  });
  EXPECT_EQ(received, (QStringList{capture, task}));
  send(capture);  // deliberate later click in the same running instance
  EXPECT_EQ(received, (QStringList{capture, task, capture}));
}

TEST(DeepLink, SecondaryLaunchOnlyForwardsUrlsNotAlreadyAcknowledged) {
  QObject desktop;
  heap::platform::DesktopLinks links(&desktop);
  const auto task = heap::platform::taskDeepLink(QStringLiteral("PAY-42"));
  links.setLaunchUri(task);
  QFileOpenEvent first{QUrl(task)};
  QCoreApplication::sendEvent(&desktop, &first);
  QFileOpenEvent another{QUrl(QStringLiteral("tabless://today"))};
  QCoreApplication::sendEvent(&desktop, &another);
  QStringList forwarded;
  links.start(
      [&forwarded](const QString& uri) {
        forwarded.append(uri);
      },
      true);
  EXPECT_EQ(forwarded, (QStringList{QStringLiteral("tabless://today")}));
}

TEST(DeepLink, CaptureKeepsCodeWhitespaceLiteralEscapesAndUnicode) {
  const QString text =
      QStringLiteral("  C++\tQUrl\nhttps://example.invalid/a%2Fb?url=%23&next=#42\n") + QString(800, QChar(0x0416)) + QStringLiteral("  ");
  const auto parsed = heap::platform::parseDeepLink(heap::platform::captureDeepLink(text));
  if(!parsed) {
    FAIL() << "Capture link did not round-trip";
  }
  EXPECT_EQ(parsed->target, text);
  const QString limit(heap::platform::kMaxDeepLinkTargetLen, QChar(0x4E00));
  EXPECT_TRUE(heap::platform::parseDeepLink(heap::platform::captureDeepLink(limit)));
  EXPECT_FALSE(heap::platform::parseDeepLink(heap::platform::captureDeepLink(limit + QLatin1Char('a'))));
  for(const char* raw : {"tabless://capture?text=a&text=b",
                         "tabless://capture?profile=other&text=a",
                         "tabless://capture/other?text=a",
                         "tabless://capture?text=one#two",
                         "tabless://today?profile=other",
                         "tabless://companion/work",
                         "tabless://note/."}) {
    EXPECT_FALSE(heap::platform::parseDeepLink(QString::fromLatin1(raw))) << raw;
  }
}

TEST(DeepLink, BuildersRoundTrip) {
  const QString tl = heap::platform::taskDeepLink(QStringLiteral("APP-77"));
  auto parsed = heap::platform::parseDeepLink(tl);
  ASSERT_TRUE(parsed.has_value());
  EXPECT_EQ(parsed->kind, heap::platform::DeepLink::Kind::Task);
  EXPECT_EQ(parsed->target, QStringLiteral("APP-77"));
  const QString profile = QStringLiteral("работа");
  const auto task = heap::platform::parseDeepLink(heap::platform::taskDeepLink(QStringLiteral("org/repo#42"), profile));
  if(!task) {
    FAIL() << "Expected task to contain a value";
  }
  EXPECT_EQ(task->profile, profile);
  EXPECT_EQ(task->target, QStringLiteral("org/repo#42"));
  for(const int line : {0, 499}) {
    auto note = heap::platform::parseDeepLink(heap::platform::noteDeepLink(QStringLiteral("note-1"), profile, line));
    if(!note) {
      FAIL() << "Expected note to contain a value";
    }
    EXPECT_EQ(note->profile, profile);
    EXPECT_EQ(note->line, line);
    auto page = heap::platform::parseDeepLink(heap::platform::docPageDeepLink(QStringLiteral("doc-1"), profile, line));
    if(!page) {
      FAIL() << "Expected page to contain a value";
    }
    EXPECT_EQ(page->kind, heap::platform::DeepLink::Kind::DocPage);
    EXPECT_EQ(page->line, line);
    auto local =
        heap::platform::parseDeepLink(heap::platform::taskDeepLink(QStringLiteral("APP-77"), profile, QStringLiteral("localNotes"), line));
    if(!local) {
      FAIL() << "Expected local to contain a value";
    }
    EXPECT_EQ(local->section, "localNotes");
    EXPECT_EQ(local->line, line);
  }
  for(const auto* uri : {"tabless://note/n?profile=",
                         "tabless://note/n?profile=a&profile=b",
                         "tabless://note/n?line=0",
                         "tabless://note/n?line=99999999999",
                         "tabless://task/T-1?line=2",
                         "tabless://task/T-1?section=description",
                         "tabless://task/T-1?section=other&line=2",
                         "tabless://doc/doc-1?section=description&line=2",
                         "tabless://doc/doc-1?line=1&line=2",
                         "tabless://note/n?profile=../a"}) {
    EXPECT_FALSE(heap::platform::parseDeepLink(QString::fromLatin1(uri)));
  }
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
  auto items = heap::notes::extractActionItems(body);
  ASSERT_EQ(items.size(), 2);
  EXPECT_EQ(items.at(0).text, QStringLiteral("Send schema to Maya"));
  EXPECT_EQ(items.at(1).text, QStringLiteral("Update CI cache"));

  items[0].taskId = QStringLiteral("TASK-9");
  const QString linked = heap::notes::linkActionItems(body, items);
  EXPECT_TRUE(linked.contains(QStringLiteral("- [ ] Send schema to Maya [[TASK-9]]")));
  // Re-extracting skips the newly linked line.
  const auto after = heap::notes::extractActionItems(linked);
  ASSERT_EQ(after.size(), 1);
  EXPECT_EQ(after.at(0).text, QStringLiteral("Update CI cache"));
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

TEST(GitSyncEngine, TwoDevicesKeepBothNotesDocsAndOnlyConsentedFiles) {
  using namespace heap::sync;
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const QDir root(tmp.path());
  const auto remote = root.filePath("sync.git");
  ASSERT_EQ(QProcess::execute(git, {"init", "--bare", remote}), 0);

  const heap::attachments::Store storeA(root.filePath("a/files"));
  const heap::attachments::Store storeB(root.filePath("b/files"));
  const auto file = storeA.addBytes("line1\r\nline2\n", "engine.log", "text/plain");
  ASSERT_TRUE(file.ok());
  const auto unused = storeA.addBytes("not referenced", "other.txt", "text/plain");
  ASSERT_TRUE(unused.ok());
  const auto sync = [&](const QString& name, const SyncStateBundle& bundle, const GitSyncOptions& options) {
    return runGitSync(
        git, remote, root.filePath(name + "/work"), root.filePath(name + "/base"), bundle, QDateTime::currentDateTimeUtc(), options);
  };
  Profile p;
  p.id = "work";
  p.name = "Work";
  Note first;
  first.id = "one";
  first.title = "Incident";
  first.body = "investigate";
  Note second = first;
  second.id = "two";
  second.body = "more context";
  p.notes = {first, second};
  p.activeNoteId = second.id;
  DocPage page;
  page.id = "guide";
  page.title = "Recovery";
  page.body = "[engine](attachments/" + file.attachment.id + ")";
  p.docPages = {page};
  SyncStateBundle initial;
  initial.profiles = {p};

  auto a = sync("a", initial, {});
  ASSERT_TRUE(a.ok) << a.error.toStdString();
  EXPECT_EQ(a.filesSkipped, 1);
  GitSyncOptions bOpts;
  bOpts.attachmentsDir = storeB.dir();
  const auto missing = sync("b", {}, bOpts);
  EXPECT_FALSE(missing.ok);
  EXPECT_FALSE(missing.pushed);
  EXPECT_FALSE(storeB.contains(file.attachment.id));

  GitSyncOptions aOpts;
  aOpts.attachmentsDir = storeA.dir();
  a = sync("a", a.merged, aOpts);
  ASSERT_TRUE(a.ok) << a.error.toStdString();
  EXPECT_EQ(a.filesCopied, 1);
  auto b = sync("b", {}, bOpts);
  ASSERT_TRUE(b.ok) << b.error.toStdString();
  ASSERT_EQ(b.merged.profiles.size(), 1);
  ASSERT_EQ(b.merged.profiles.first().notes.size(), 2);
  ASSERT_EQ(b.merged.profiles.first().docPages.size(), 1);
  EXPECT_EQ(b.merged.profiles.first().docPages.first().body, page.body);
  EXPECT_TRUE(storeB.contains(file.attachment.id));
  EXPECT_FALSE(storeB.contains(unused.attachment.id));
  QFile bytes(storeB.pathFor(file.attachment.id));
  ASSERT_TRUE(bytes.open(QIODevice::ReadOnly));
  EXPECT_EQ(bytes.readAll(), "line1\r\nline2\n");

  auto fromA = a.merged;
  auto fromB = b.merged;
  fromA.profiles[0].notes[0].body = "new A";
  fromB.profiles[0].notes[0].body = "new B";
  fromB.profiles[0].notes[1].body = "keep independent B edit";
  const auto pushedA = sync("a", fromA, aOpts);
  ASSERT_TRUE(pushedA.ok) << pushedA.error.toStdString();
  const auto preview = sync("b", fromB, bOpts);
  ASSERT_FALSE(preview.ok);
  EXPECT_FALSE(preview.pushed);
  ASSERT_EQ(preview.conflicts.size(), 1) << preview.error.toStdString();
  EXPECT_EQ(preview.conflicts.first().path, "/profiles/work/notes/one/body");
  bOpts.choices = {{preview.conflicts.first(), true}};
  const auto applied = sync("b", fromB, bOpts);
  ASSERT_TRUE(applied.ok) << applied.error.toStdString();
  ASSERT_EQ(applied.merged.profiles[0].notes.size(), 2);
  EXPECT_EQ(applied.merged.profiles[0].notes[0].body, "new A");
  EXPECT_EQ(applied.merged.profiles[0].notes[1].body, "keep independent B edit");
  const auto repeated = sync("b", applied.merged, bOpts);
  ASSERT_TRUE(repeated.ok) << repeated.error.toStdString();
  EXPECT_FALSE(repeated.changed);
  EXPECT_FALSE(repeated.pushed);
  bOpts.cancelled = std::make_shared<std::atomic_bool>(true);
  const auto stopped = sync("b", applied.merged, bOpts);
  EXPECT_FALSE(stopped.ok);
  EXPECT_FALSE(stopped.pushed);
}

TEST(GitSyncEngine, OnlyTheStartingDeviceKeepsItsRunningClock) {
  using namespace heap::sync;
  const auto start = QDateTime::fromString("2026-03-16T08:30:42.123Z", Qt::ISODate);
  Profile profile;
  profile.id = "work";
  profile.createdAt = start.addDays(-1);
  Task first;
  first.id = "APP-1";
  Task second;
  second.id = "APP-2";
  profile.tasks = {first, second};
  SyncStateBundle base;
  base.profiles = {profile};
  auto laptop = base;
  auto office = base;
  laptop.profiles[0].tasks[0].timerStartedAt = start;
  office.profiles[0].tasks[1].timerStartedAt = start.addSecs(120);
  office.profiles[0].tasks[0].title = "Edit at work";
  const auto here = mergeBundles(base, laptop, office);
  ASSERT_TRUE(here.error.isEmpty()) << here.error.toStdString();
  ASSERT_TRUE(here.conflicts.isEmpty());
  ASSERT_EQ(here.merged.profiles.size(), 1);
  const auto& tasks = here.merged.profiles.first().tasks;
  ASSERT_EQ(tasks.size(), 2);
  EXPECT_EQ(tasks.first().timerStartedAt, start);
  EXPECT_EQ(tasks.first().title, "Edit at work");
  EXPECT_FALSE(tasks.last().timerStartedAt.isValid());
  EXPECT_EQ(tasks.first().trackedSeconds, 0);
  EXPECT_TRUE(tasks.first().local.sessions.isEmpty());

  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  QString error;
  ASSERT_TRUE(writeBundleToDir(tmp.path(), here.merged, &error)) << error.toStdString();
  ASSERT_TRUE(saveSyncBase(tmp.path(), here.merged, &error)) << error.toStdString();
  for(const auto* name : {"profiles/work.json", "base.json"}) {
    QFile file(tmp.filePath(name));
    ASSERT_TRUE(file.open(QIODevice::ReadOnly));
    EXPECT_FALSE(file.readAll().contains(start.toString(Qt::ISODateWithMs).toUtf8()));
  }
  // An old peer may still send an open start time. Never start, stop or
  // estimate an interval on its behalf.
  QFile old(tmp.filePath("profiles/work.json"));
  ASSERT_TRUE(old.open(QIODevice::WriteOnly | QIODevice::Truncate));
  const auto bytes = SyncSerializer::serializeProfile(here.merged.profiles.first());
  ASSERT_EQ(old.write(bytes), bytes.size());
  old.close();
  const auto wire = readBundleFromDir(tmp.path(), &error);
  ASSERT_TRUE(error.isEmpty()) << error.toStdString();
  ASSERT_EQ(wire.profiles.size(), 1);
  ASSERT_EQ(wire.profiles.first().tasks.size(), 2);
  EXPECT_FALSE(wire.profiles.first().tasks.first().timerStartedAt.isValid());
  const auto there = mergeBundles(base, office, wire);
  ASSERT_TRUE(there.error.isEmpty()) << there.error.toStdString();
  ASSERT_TRUE(there.conflicts.isEmpty());
  ASSERT_EQ(there.merged.profiles.first().tasks.size(), 2);
  EXPECT_FALSE(there.merged.profiles.first().tasks.first().timerStartedAt.isValid());
  EXPECT_EQ(there.merged.profiles.first().tasks.last().timerStartedAt, start.addSecs(120));
}

TEST(GitSyncEngine, TwoOfflineIntervalsShareOneLegacyBalanceAndNoElapsedGuess) {
  using namespace heap::sync;
  namespace sessions = heap::local::sessions;
  const auto start = QDateTime::fromString("2026-03-16T08:30:42Z", Qt::ISODate);
  Task task;
  task.id = "APP-1";
  task.trackedSeconds = 120;
  Profile profile;
  profile.id = "work";
  profile.createdAt = start.addDays(-1);
  profile.tasks = {task};
  SyncStateBundle base;
  base.profiles = {profile};
  const auto finished = [&](const QString& id, const QDateTime& from, int seconds) {
    auto result = base;
    auto& card = result.profiles[0].tasks[0];
    sessions::adoptTotal(card.local.sessions, card.trackedSeconds);
    card.local.sessions.append(TimerSession{id, from, from.addSecs(seconds), 0});
    card.trackedSeconds = sessions::total(card.local.sessions);
    return result;
  };
  auto laptop = finished("a", start, 60);
  laptop.profiles[0].tasks[0].timerStartedAt = start.addSecs(7200);
  for(const int seconds : {60, 75}) {
    const auto office = finished("b", start.addSecs(3600), seconds);
    const auto result = mergeBundles(base, laptop, office);
    ASSERT_TRUE(result.error.isEmpty()) << result.error.toStdString();
    ASSERT_TRUE(result.conflicts.isEmpty());
    ASSERT_EQ(result.merged.profiles.size(), 1);
    ASSERT_EQ(result.merged.profiles.first().tasks.size(), 1);
    const auto& card = result.merged.profiles.first().tasks.first();
    EXPECT_EQ(card.local.sessions.size(), 3);
    EXPECT_EQ(card.trackedSeconds, 120 + 60 + seconds);
    EXPECT_EQ(card.timerStartedAt, start.addSecs(7200));
    const auto again = mergeBundles(office, office, result.merged);
    ASSERT_TRUE(again.conflicts.isEmpty());
    ASSERT_TRUE(again.error.isEmpty()) << again.error.toStdString();
    const auto& peer = again.merged.profiles.first().tasks.first();
    EXPECT_EQ(peer.trackedSeconds, card.trackedSeconds);
    EXPECT_FALSE(peer.timerStartedAt.isValid());
    EXPECT_EQ(peer.local.sessions, card.local.sessions);
  }

  // Two corrections to one interval cannot be combined into invented time.
  const auto prior = finished("a", start, 60);
  const auto left = finished("a", start.addSecs(15), 45);
  const auto right = finished("a", start, 50);
  const auto conflict = mergeBundles(prior, left, right);
  ASSERT_EQ(conflict.conflicts.size(), 1);
  EXPECT_TRUE(conflict.conflicts.first().path.endsWith("/local/sessions/a"));
  const auto chosen = mergeBundles(prior, left, right, {{conflict.conflicts.first(), true}});
  ASSERT_TRUE(chosen.conflicts.isEmpty());
  ASSERT_TRUE(chosen.error.isEmpty());
  EXPECT_EQ(chosen.merged.profiles.first().tasks.first().trackedSeconds, 170);

  const auto zone = finished("z", start.toLocalTime(), 60);
  const auto decoded = SyncSerializer::taskFromJson(SyncSerializer::taskToJson(zone.profiles.first().tasks.first()));
  ASSERT_EQ(decoded.local.sessions.size(), 2);
  EXPECT_NE(decoded.local.sessions.last().start.timeSpec(), Qt::LocalTime);
  EXPECT_NE(decoded.local.sessions.last().end.timeSpec(), Qt::LocalTime);
  EXPECT_EQ(decoded.local.sessions.last().start, start);
  EXPECT_EQ(decoded.local.sessions.last().end, start.addSecs(60));
}

TEST(GitSyncEngine, ReplacingTheLocalClockOwnerRequiresStoppingItFirst) {
  using namespace heap::sync;
  const auto start = QDateTime::fromString("2026-03-16T08:30:42Z", Qt::ISODate);
  Profile profile;
  profile.id = "work";
  profile.name = "Work";
  profile.createdAt = start.addDays(-1);
  Task task;
  task.id = "APP-1";
  task.title = "Local";
  profile.tasks = {task};
  SyncStateBundle base;
  base.profiles = {profile};
  auto local = base;
  local.profiles[0].tasks[0].timerStartedAt = start;
  auto removed = base;
  removed.profiles[0].tasks.clear();
  auto replaced = base;
  replaced.profiles[0].tasks[0].externalUrl = "https://jira.invalid/browse/APP-1";
  for(const auto& remote : {removed, replaced}) {
    const auto result = mergeBundles(base, local, remote);
    EXPECT_TRUE(result.error.contains("APP-1"));
    EXPECT_TRUE(result.error.contains("work"));
    EXPECT_EQ(result.merged.profiles, local.profiles);
  }
  auto server = base;
  server.profiles[0].tasks[0].title = "Another new card";
  const auto pending = mergeBundles(removed, local, server);
  ASSERT_EQ(pending.conflicts.size(), 1);
  const auto result = mergeBundles(removed, local, server, {{pending.conflicts.first(), true}});
  EXPECT_TRUE(result.error.contains("APP-1"));
  EXPECT_EQ(result.merged.profiles, local.profiles);
}

TEST(GitSyncEngine, RecreatedSlugNeedsAChoiceBeforeMergingTasksAndCalendarOwnership) {
  using namespace heap::sync;
  SyncStateBundle base;
  Profile original;
  original.id = "work";
  original.name = "Work";
  original.createdAt = QDateTime::fromString("2026-03-16T08:30:42.123Z", Qt::ISODate);
  base.profiles = {original};
  auto here = base;
  auto there = base;
  Task first;
  first.id = "APP-10";
  first.title = "Offline";
  first.status = "todo";
  Task second = first;
  second.id = "APP-11";
  second.title = "Second device";
  second.local.related.append(LocalLink{"ref", "related", second.id, "work"});
  here.profiles[0].tasks = {first};
  there.profiles[0].createdAt = original.createdAt.addDays(7);
  there.profiles[0].tasks = {second};
  CalEvent event;
  event.id = "meeting";
  event.date = QDate(2026, 3, 28);
  event.profileId = "work";
  event.title = "Laptop";
  event.rrule = "FREQ=WEEKLY";
  CalEvent moved = event;
  moved.id = "moved";
  moved.masterId = event.id;
  moved.rrule.clear();
  moved.originalDate = event.date;
  moved.date = moved.date.addDays(1);
  here.events = {event, moved};
  heap::notes::writeMeetingNotesMap(here.profiles[0], {{"ev:meeting@2026-03-28", "report"}});
  event.title = "Office";
  there.events = {event};

  const auto pending = mergeBundles(base, here, there);
  ASSERT_EQ(pending.conflicts.size(), 1);
  EXPECT_EQ(pending.conflicts.first().path, "/profileIdentity/work");
  EXPECT_EQ(pending.merged.profiles, here.profiles);
  const QVector<MergeChoice> apart{{pending.conflicts.first(), false}};
  auto changed = there;
  changed.events[0].title = "Moved while comparing";
  EXPECT_FALSE(mergeBundles(base, here, changed, apart).conflicts.isEmpty());
  const auto kept = mergeBundles(base, here, there, apart);
  ASSERT_TRUE(kept.error.isEmpty()) << kept.error.toStdString();
  ASSERT_TRUE(kept.conflicts.isEmpty());
  ASSERT_EQ(kept.merged.profiles.size(), 2);
  EXPECT_EQ(kept.merged.profiles.first().id, "work");
  EXPECT_EQ(kept.merged.profiles.first().tasks.first().id, "APP-10");
  EXPECT_EQ(kept.merged.profiles.last().id, "work-2");
  EXPECT_EQ(kept.merged.profiles.last().tasks.first().id, "APP-11");
  EXPECT_EQ(kept.merged.profiles.last().tasks.first().local.related.first().profileId, "work-2");
  EXPECT_NE(kept.merged.profiles.first().name, kept.merged.profiles.last().name);
  ASSERT_EQ(kept.merged.events.size(), 3);
  for(const auto& item : kept.merged.events) {
    if(item.id == "meeting") {
      EXPECT_EQ(item.title, "Office");
      EXPECT_EQ(item.profileId, "work-2");
    } else {
      EXPECT_EQ(item.profileId, "work");
      if(item.id == "moved") {
        EXPECT_FALSE(item.masterId.isEmpty());
        EXPECT_NE(item.masterId, "meeting");
        const auto key = heap::notes::meetingNoteKey(item.masterId, {}, item.originalDate);
        EXPECT_EQ(heap::notes::meetingNotesMap(kept.merged.profiles.first()).value(key).toString(), "report");
      }
    }
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  QString error;
  ASSERT_TRUE(writeBundleToDir(tmp.path(), kept.merged, &error)) << error.toStdString();
  const auto wire = readBundleFromDir(tmp.path(), &error);
  ASSERT_TRUE(error.isEmpty()) << error.toStdString();
  EXPECT_TRUE(wire.profileAliases.isEmpty());
  for(const auto& item : wire.events) {
    EXPECT_EQ(item.profileId, item.id == "meeting" ? "work" : "work-2");
  }
  const auto again = mergeBundles(kept.merged, kept.merged, wire);
  EXPECT_TRUE(again.conflicts.isEmpty());
  EXPECT_TRUE(again.error.isEmpty());
  EXPECT_EQ(again.merged.profiles, kept.merged.profiles);
  EXPECT_EQ(again.merged.events, kept.merged.events);
  const auto secondDevice = mergeBundles(there, there, wire);
  EXPECT_TRUE(secondDevice.conflicts.isEmpty());
  EXPECT_TRUE(secondDevice.error.isEmpty());
  EXPECT_EQ(secondDevice.merged.profiles.size(), 2);
}

TEST(GitSyncEngine, ProfileIdentityRecognizesInstantsLegacyDatesAndPrivateDefaults) {
  using namespace heap::sync;
  SyncStateBundle local;
  Profile p;
  p.id = "default";
  p.name = "Personal";
  p.createdAt = QDateTime::fromString("2026-03-16T08:30:42.125Z", Qt::ISODate);
  local.profiles = {p};
  auto remote = local;
  remote.profiles[0].createdAt = QDateTime::fromString("2026-03-16T13:30:42.125+05:00", Qt::ISODate);
  EXPECT_TRUE(mergeBundles({}, local, remote).conflicts.isEmpty());
  remote.profiles[0].createdAt = QDateTime::fromString("2026-03-16T08:30:42", Qt::ISODate);
  EXPECT_TRUE(mergeBundles({}, local, remote).conflicts.isEmpty());
  remote.profiles[0].createdAt = {};
  EXPECT_TRUE(mergeBundles(local, local, remote).conflicts.isEmpty());
  Note note;
  note.id = "portable";
  note.title = "Team";
  note.body = "Shared notes";
  remote.profiles[0].notes = {note};
  const auto privateDefault = mergeBundles({}, local, remote);
  ASSERT_EQ(privateDefault.conflicts.size(), 1);
  EXPECT_FALSE(privateDefault.conflicts.first().localValue.toObject().value("empty").toBool());
  local.defaultUnbound = true;
  const auto clean = mergeBundles({}, local, remote);
  ASSERT_EQ(clean.conflicts.size(), 1);
  EXPECT_TRUE(clean.conflicts.first().localValue.toObject().value("empty").toBool());
  const auto adopted = mergeBundles({}, local, remote, {{clean.conflicts.first(), true}});
  ASSERT_TRUE(adopted.conflicts.isEmpty());
  ASSERT_EQ(adopted.merged.profiles.size(), 1);
  ASSERT_EQ(adopted.merged.profiles.first().notes.size(), 1);
  EXPECT_EQ(adopted.merged.profiles.first().notes.first().body, "Shared notes");
  local.profiles[0].docsState = R"({"snippets":[{"id":"private"}]})";
  const auto changed = mergeBundles({}, local, remote, {{clean.conflicts.first(), true}});
  ASSERT_EQ(changed.conflicts.size(), 1);
  EXPECT_FALSE(changed.conflicts.first().localValue.toObject().value("empty").toBool());
}

TEST(GitSyncEngine, ProfileSeparationSurvivesALostPushAcknowledgementAndTheNextPull) {
  using namespace heap::sync;
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto remote = tmp.filePath("sync.git");
  ASSERT_EQ(QProcess::execute(git, {"init", "--bare", remote}), 0);
  const auto run = [&](const QString& name, const SyncStateBundle& data, const GitSyncOptions& options) {
    return runGitSync(
        git, remote, tmp.filePath(name + "/work"), tmp.filePath(name + "/base"), data, QDateTime::currentDateTimeUtc(), options);
  };
  Profile profile;
  profile.id = "work";
  profile.name = "Work";
  profile.createdAt = QDateTime::fromString("2026-03-15T10:00:00Z", Qt::ISODate);
  SyncStateBundle first;
  first.profiles = {profile};
  auto other = first;
  other.profiles[0].createdAt = profile.createdAt.addDays(2);
  Task running;
  running.id = "T-1";
  running.timerStartedAt = profile.createdAt.addDays(3);
  other.profiles[0].tasks.append(running);
  ASSERT_TRUE(run("office", first, {}).ok);
  const auto pending = run("home", other, {});
  ASSERT_FALSE(pending.ok);
  EXPECT_FALSE(pending.pushed);
  ASSERT_EQ(pending.conflicts.size(), 1);
  const auto combined = mergeBundles({}, other, first, {{pending.conflicts.first(), true}});
  EXPECT_TRUE(combined.conflicts.isEmpty());
  EXPECT_EQ(combined.merged.profiles.size(), 1);
  GitSyncOptions defer;
  defer.deferBase = true;
  defer.choices = {{pending.conflicts.first(), false}};
  const auto uploaded = run("home", other, defer);
  ASSERT_TRUE(uploaded.ok) << uploaded.error.toStdString();
  ASSERT_TRUE(uploaded.pushed);
  const auto retry = run("home", other, {});
  ASSERT_TRUE(retry.ok) << retry.error.toStdString();
  ASSERT_EQ(retry.merged.profiles.size(), 2);
  EXPECT_EQ(retry.merged.profiles.first().createdAt, other.profiles.first().createdAt);
  ASSERT_EQ(retry.merged.profiles.first().tasks.size(), 1);
  EXPECT_EQ(retry.merged.profiles.first().tasks.first().timerStartedAt, running.timerStartedAt);
  const auto again = run("home", retry.merged, {});
  ASSERT_TRUE(again.ok) << again.error.toStdString();
  EXPECT_FALSE(again.pushed);
  const auto office = run("office", first, {});
  ASSERT_TRUE(office.ok) << office.error.toStdString();
  ASSERT_EQ(office.merged.profiles.size(), 2);
  EXPECT_EQ(office.merged.profiles.first().createdAt, first.profiles.first().createdAt);
  ASSERT_EQ(office.merged.profiles.last().tasks.size(), 1);
  EXPECT_FALSE(office.merged.profiles.last().tasks.first().timerStartedAt.isValid());
}

TEST(GitSyncEngine, OnlyNewIndependentLocalNumbersRequireAProfileSpecificRename) {
  using namespace heap::sync;
  SyncStateBundle base;
  Profile first;
  first.id = "client";
  first.name = "Work";
  Profile second;
  second.id = "personal";
  second.name = "Home";
  base.profiles = {first, second};
  auto here = base;
  auto there = base;
  Task a;
  a.id = "DEV-44";
  a.title = "Local estimate";
  a.status = "todo";
  Task b = a;
  b.title = "Other machine";
  Task reserved = b;
  reserved.id = "dev-44-2";
  reserved.formerIds = {"DEV-44-3"};
  here.profiles[0].tasks = {a};
  there.profiles[1].tasks = {b, reserved};
  const auto blocked = mergeBundles(base, here, there);
  if(!blocked.collision) {
    FAIL() << "Expected blocked.collision to contain a value";
  }
  EXPECT_TRUE(blocked.error.contains("DEV-44"));
  EXPECT_TRUE(blocked.error.contains("Work"));
  EXPECT_TRUE(blocked.error.contains("Home"));
  EXPECT_EQ(blocked.collision->profileId, first.id);
  EXPECT_EQ(blocked.collision->remoteProfileId, second.id);
  EXPECT_EQ(blocked.collision->proposedId, "DEV-44-4");
  EXPECT_EQ(blocked.merged.profiles, here.profiles);
  auto fixed = here;
  fixed.profiles[0].tasks[0].id = blocked.collision->proposedId;
  fixed.profiles[0].tasks[0].formerIds = {a.id};
  const auto both = mergeBundles(base, fixed, there);
  ASSERT_TRUE(both.error.isEmpty()) << both.error.toStdString();
  ASSERT_TRUE(both.conflicts.isEmpty());
  ASSERT_EQ(both.merged.profiles[0].tasks.size(), 1);
  ASSERT_EQ(both.merged.profiles[1].tasks.size(), 2);
  EXPECT_EQ(both.merged.profiles[0].tasks.first().title, a.title);
  EXPECT_EQ(both.merged.profiles[1].tasks.first().title, b.title);

  // An old pair of names already held on one or both devices must not
  // prevent an ordinary update, including on first sync with no base.
  auto prior = here;
  prior.profiles[1].tasks = {b};
  auto edited = prior;
  edited.profiles[0].tasks[0].desc = "edited";
  const auto accepted = mergeBundles(prior, edited, prior);
  EXPECT_TRUE(accepted.error.isEmpty());
  EXPECT_FALSE(accepted.collision);
  EXPECT_TRUE(mergeBundles({}, prior, prior).error.isEmpty());
  EXPECT_TRUE(mergeBundles({}, {}, prior).error.isEmpty());

  here.profiles[0].tasks[0].externalProvider = "jira";
  here.profiles[0].tasks[0].externalId = "1024";
  here.profiles[0].tasks[0].externalUrl = "https://first.example/browse/DEV-44";
  EXPECT_TRUE(mergeBundles(base, here, there).error.isEmpty());
  there.profiles[1].tasks[0].externalProvider = "jira";
  there.profiles[1].tasks[0].externalId = "1024";
  there.profiles[1].tasks[0].externalUrl = "https://second.example/browse/DEV-44";
  const auto mirrored = mergeBundles(base, here, there);
  EXPECT_TRUE(mirrored.error.isEmpty());
  EXPECT_FALSE(mirrored.collision);
  EXPECT_TRUE(mirrored.conflicts.isEmpty());
}

TEST(GitSyncEngine, ConcurrentAdditionsInOneProfileCanKeepEitherVersionOrBoth) {
  using namespace heap::sync;
  Profile profile;
  profile.id = "work";
  profile.name = "Client";
  SyncStateBundle base;
  base.profiles = {profile};
  auto here = base;
  Task card;
  card.id = "BUG-1";
  card.title = "One";
  card.status = "todo";
  here.profiles[0].tasks = {card};
  auto there = here;
  EXPECT_FALSE(mergeBundles(base, here, there).collision);
  there.profiles[0].tasks[0].title = "Two";
  const auto conflict = mergeBundles(base, here, there);
  ASSERT_EQ(conflict.conflicts.size(), 1);
  if(!conflict.collision) {
    FAIL() << "Expected conflict.collision to contain a value";
  }
  EXPECT_EQ(conflict.collision->remoteTitle, "Two");
  const auto chosen = mergeBundles(base, here, there, {{conflict.conflicts.first(), true}});
  ASSERT_TRUE(chosen.conflicts.isEmpty());
  ASSERT_FALSE(chosen.collision);
  ASSERT_EQ(chosen.merged.profiles.first().tasks.size(), 1);
  EXPECT_EQ(chosen.merged.profiles.first().tasks.first().title, "Two");
  here.profiles[0].tasks[0].id = conflict.collision->proposedId;
  const auto both = mergeBundles(base, here, there);
  ASSERT_TRUE(both.error.isEmpty());
  ASSERT_TRUE(both.conflicts.isEmpty());
  EXPECT_EQ(both.merged.profiles.first().tasks.size(), 2);
}

TEST(GitSyncEngine, MissingDraftColumnsPreserveExistingDataAndAnExplicitClearNeedsAnUnchangedPeer) {
  using namespace heap::sync;
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  Profile p;
  p.id = "work";
  Task t;
  t.id = "OPS-1";
  t.title = "Original";
  t.local.trackerDrafts.insert("jira", QJsonObject{{"value", "keep"}, {"version", "v1"}});
  t.local.issueDrafts.insert("gh", QJsonObject{{"pending", true}, {"title", "check before retry"}});
  t.local.worklogs.insert("session", QJsonArray{QJsonObject{{"id", "123"}, {"seconds", 30}}});
  t.local.sessions.append(TimerSession{"session", {}, {}, 30});
  t.trackedSeconds = 30;
  t.local.commentDraft = "reply";
  p.tasks.append(t);
  SyncStateBundle base;
  base.profiles = {p};
  QString error;
  ASSERT_TRUE(writeBundleToDir(tmp.path(), base, &error)) << error.toStdString();
  QFile file(tmp.filePath("profiles/work.json"));
  ASSERT_TRUE(file.open(QIODevice::ReadOnly));
  auto json = QJsonDocument::fromJson(file.readAll()).object();
  file.close();
  auto old = json.value("tasks").toArray().first().toObject();
  old.insert("title", "Other machine");
  const auto writeRemote = [&](const QJsonObject& fields) {
    old.insert("local", fields);
    json.insert("tasks", QJsonArray{old});
    if(!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
      return false;
    }
    const auto bytes = QJsonDocument(json).toJson();
    const bool ok = file.write(bytes) == bytes.size();
    file.close();
    return ok;
  };
  ASSERT_TRUE(writeRemote({{"notes", "remote notes"}}));
  const auto older = readBundleFromDir(tmp.path(), &error);
  ASSERT_TRUE(error.isEmpty()) << error.toStdString();
  auto local = base;
  local.profiles[0].tasks[0].local.trackerDrafts.insert("jira", QJsonObject{{"value", "typing"}, {"version", "v1"}});
  const auto merged = mergeBundles(base, local, older);
  ASSERT_TRUE(merged.error.isEmpty()) << merged.error.toStdString();
  ASSERT_TRUE(merged.conflicts.isEmpty());
  ASSERT_EQ(merged.merged.profiles.size(), 1);
  ASSERT_EQ(merged.merged.profiles.first().tasks.size(), 1);
  const auto result = merged.merged.profiles.first().tasks.first();
  EXPECT_EQ(result.title, "Other machine");
  EXPECT_EQ(result.local.notes, "remote notes");
  EXPECT_EQ(result.local.worklogs, t.local.worklogs);
  EXPECT_EQ(result.local.sessions, t.local.sessions);
  EXPECT_EQ(result.trackedSeconds, 30);
  EXPECT_EQ(result.local.issueDrafts, t.local.issueDrafts);
  EXPECT_EQ(result.local.trackerDrafts, local.profiles.first().tasks.first().local.trackerDrafts);
  EXPECT_EQ(result.local.commentDraft, t.local.commentDraft);

  ASSERT_TRUE(writeRemote({{"trackerDrafts", QJsonObject{}}}));
  const auto cleared = readBundleFromDir(tmp.path(), &error);
  ASSERT_TRUE(error.isEmpty());
  const auto clean = mergeBundles(base, base, cleared);
  ASSERT_TRUE(clean.error.isEmpty());
  ASSERT_TRUE(clean.conflicts.isEmpty());
  ASSERT_EQ(clean.merged.profiles.size(), 1);
  EXPECT_TRUE(clean.merged.profiles.first().tasks.first().local.trackerDrafts.isEmpty());
  const auto conflict = mergeBundles(base, local, cleared);
  ASSERT_EQ(conflict.conflicts.size(), 1);
  EXPECT_EQ(conflict.conflicts.first().path, "/profiles/work/tasks/OPS-1/local/trackerDrafts/jira");
  EXPECT_TRUE(conflict.conflicts.first().remoteValue.isUndefined());
  EXPECT_EQ(conflict.merged.profiles.first().tasks.first().title, "Original");
  const auto reconciled = mergeBundles(base, local, cleared, {{conflict.conflicts.first(), true}});
  ASSERT_TRUE(reconciled.conflicts.isEmpty());
  ASSERT_EQ(reconciled.merged.profiles.size(), 1);
  EXPECT_TRUE(reconciled.merged.profiles.first().tasks.first().local.trackerDrafts.isEmpty());
  ASSERT_TRUE(writeRemote({{"trackerDrafts", QJsonArray{}}}));
  EXPECT_TRUE(readBundleFromDir(tmp.path(), &error).profiles.isEmpty());
  EXPECT_FALSE(error.isEmpty());
}

TEST(GitSyncEngine, LegacyTextBecomesANoteAndAmbiguousOrCorruptStateStops) {
  using namespace heap::sync;
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  Profile p;
  p.id = "work";
  p.notesState = "legacy body";
  SyncStateBundle remote;
  remote.profiles = {p};
  remote.legacyProfiles.insert(p.id);
  const auto result = mergeBundles({}, {}, remote);
  ASSERT_TRUE(result.error.isEmpty()) << result.error.toStdString();
  ASSERT_EQ(result.merged.profiles.size(), 1);
  ASSERT_EQ(result.merged.profiles.first().notes.size(), 1);
  EXPECT_EQ(result.merged.profiles.first().notes.first().body, p.notesState);
  QString error;
  ASSERT_TRUE(writeBundleToDir(tmp.path(), result.merged, &error)) << error.toStdString();
  QFile json(tmp.filePath("profiles/work.json"));
  ASSERT_TRUE(json.open(QIODevice::WriteOnly | QIODevice::Truncate));
  json.write("{\"broken\":");
  json.close();
  EXPECT_TRUE(readBundleFromDir(tmp.path(), &error).profiles.isEmpty());
  EXPECT_FALSE(error.isEmpty());
  p.id = "WORK";
  remote.profiles.append(p);
  EXPECT_FALSE(writeBundleToDir(tmp.path(), remote, &error));
}

TEST(DailyDriverCliAndController, ChangingGitDestinationRequiresNewUploadConsent) {
  AppController app;
  app.setGitSyncRemote("git@host:me/work.git");
  auto root = QJsonDocument::fromJson(app.appSettingsJson().toUtf8()).object();
  auto previous = root.value("gitSync").toObject();
  previous.insert("autoSync", true);
  root.insert("gitSync", previous);
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson()));
  QSignalSpy asked(&app, &AppController::gitSyncReviewRequested);
  const auto pending = app.gitSyncStatus();
  EXPECT_TRUE(pending.value("autoPaused").toBool());
  EXPECT_FALSE(pending.value("autoSync").toBool());
  EXPECT_FALSE(app.runPersonalGitSync(false).value("ok").toBool());
  EXPECT_TRUE(asked.isEmpty());
  EXPECT_TRUE(app.runPersonalGitSync().value("needsReview").toBool());
  ASSERT_EQ(asked.size(), 1);
  EXPECT_FALSE(asked.first().at(1).toBool());
  EXPECT_FALSE(app.gitSyncStatus().value("syncing").toBool());
  app.setGitSyncFiles(true);
  app.approveGitSync(pending.value("scope").toString(), true);
  EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
  app.setGitAutoSync(true);
  ASSERT_EQ(asked.size(), 2);
  EXPECT_TRUE(asked.last().at(1).toBool());
  const auto approved = asked.last().at(0).toMap();
  app.approveGitSync(approved.value("scope").toString(), true);
  EXPECT_TRUE(app.gitSyncStatus().value("files").toBool());
  EXPECT_TRUE(app.gitSyncStatus().value("autoSync").toBool());
  EXPECT_FALSE(app.gitSyncStatus().value("needsReview").toBool());
  EXPECT_FALSE(app.createProfile("New private notebook 014", "#456677").isEmpty());
  const auto changed = app.gitSyncStatus();
  EXPECT_TRUE(changed.value("autoPaused").toBool());
  EXPECT_FALSE(changed.value("autoSync").toBool());
  EXPECT_TRUE(changed.value("profileNames").toStringList().contains("New private notebook 014"));
  EXPECT_FALSE(app.runPersonalGitSync(false).value("ok").toBool());
  app.setGitSyncRemote("git@host:me/personal.git");
  app.approveGitSync(changed.value("scope").toString(), true);
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
  EXPECT_FALSE(app.gitSyncStatus().value("files").toBool());
  EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
  app.setGitSyncRemote("");
}

TEST(DailyDriverCliAndController, GitKeepsTheLocalTaskAndItsLinksUntilTheExactRenameIsChosen) {
  using namespace heap::sync;
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    GTEST_SKIP() << "git not found on PATH";
  }
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto remote = tmp.filePath("sync.git");
  ASSERT_EQ(QProcess::execute(git, {"init", "--bare", remote}), 0);
  Task task;
  task.id = "OFFLINE-17";
  task.title = "Peer";
  task.status = "todo";
  Profile peer;
  peer.id = "git-other-device";
  peer.name = "Other device";
  peer.tasks = {task};
  SyncStateBundle initial;
  initial.profiles = {peer};
  const auto seeded = runGitSync(git, remote, tmp.filePath("peer/work"), tmp.filePath("peer/base"), initial);
  ASSERT_TRUE(seeded.ok) << seeded.error.toStdString();

  AppController app;
  const auto before = app.activeProfileId();
  const auto owner = app.createProfile("Offline local 0141");
  ASSERT_FALSE(owner.isEmpty());
  app.setActiveProfileId(owner);
  task.title = "Local";
  task.local.commentDraft = "draft";
  app.tasks()->upsert(task);
  Task linked;
  linked.id = "OFFLINE-18";
  linked.status = "todo";
  linked.title = "Linked";
  linked.links.append(TaskLink{QStringLiteral("blocks"), task.id});
  app.tasks()->upsert(linked);
  app.setGitSyncRemote(remote);
  app.approveGitSync(app.gitSyncStatus().value("scope").toString(), true);
  const auto preview = [&]() -> QVariantMap {
    QSignalSpy changed(&app, &AppController::gitSyncChanged);
    if(!app.runPersonalGitSync().value("queued").toBool()) {
      return {};
    }
    while(app.gitSyncStatus().value("syncing").toBool()) {
      if(!changed.wait(20000)) {
        return {};
      }
    }
    return app.gitSyncStatus().value("taskCollision").toMap();
  };
  const auto prompt = preview();
  ASSERT_EQ(prompt.value("profileId").toString(), owner) << app.gitSyncStatus().value("lastError").toString().toStdString();
  const auto key = prompt.value("key").toString();
  EXPECT_FALSE(app.renameGitSyncTask("unrelated"));
  app.setActiveProfileId(before);
  EXPECT_FALSE(app.renameGitSyncTask(key));
  app.setActiveProfileId(owner);
  app.setTaskLocalNotes(task.id, "latest");
  EXPECT_FALSE(app.renameGitSyncTask(key));
  EXPECT_GE(app.tasks()->indexOfId(task.id), 0);
  const auto latest = preview();
  const auto next = latest.value("proposedId").toString();
  ASSERT_FALSE(next.isEmpty());
  ASSERT_TRUE(app.renameGitSyncTask(latest.value("key").toString()));
  EXPECT_FALSE(app.renameGitSyncTask(latest.value("key").toString()));
  EXPECT_FALSE(app.gitSyncStatus().value("syncing").toBool());
  ASSERT_GE(app.tasks()->indexOfId(next), 0);
  EXPECT_LT(app.tasks()->indexOfId(task.id), 0);
  const auto renamed = app.tasks()->items().at(app.tasks()->indexOfId(next));
  EXPECT_EQ(renamed.local.notes, "latest");
  EXPECT_EQ(renamed.local.commentDraft, "draft");
  EXPECT_EQ(app.tasks()->items().at(app.tasks()->indexOfId(linked.id)).links.first().targetId, next);
  app.undo();
  EXPECT_GE(app.tasks()->indexOfId(task.id), 0);
  EXPECT_LT(app.tasks()->indexOfId(next), 0);
  EXPECT_EQ(app.tasks()->items().at(app.tasks()->indexOfId(linked.id)).links.first().targetId, task.id);
  app.setGitSyncRemote("");
  app.setActiveProfileId(before);
  app.deleteProfile(owner);
}

// ── 6. Extended CLI verbs & AppController integration ──────────────────

TEST(DailyDriverCliAndController, RejectsCredentialBearingSyncAddressesBeforeStorageOrATestJob) {
  AppController app;
  for(const auto* safe :
      {"git@host:me/project.git", "ssh://git@host:2222/me/project.git", "https://host/project.git", "/data/my git.git"}) {
    ASSERT_TRUE(heap::sync::allowedRemote(safe));
    app.setGitSyncRemote(safe);
    EXPECT_EQ(app.gitSyncStatus().value("remote").toString(), safe);
  }
  const auto saved = app.gitSyncStatus().value("remote");
  app.approveGitSync(app.gitSyncStatus().value("scope").toString(), true);
  ASSERT_TRUE(app.gitSyncStatus().value("autoSync").toBool());
  for(const auto* rejected : {"https://EXAMPLE_ONLY@host/repo.git",
                              "HTTPS://EXAMPLE_ONLY:@host/repo.git",
                              "https://git:EXAMPLE_ONLY@host/repo.git",
                              "https://host/repo.git?token=EXAMPLE_ONLY",
                              "git@host:me/repo.git?token=EXAMPLE_ONLY",
                              "https://host/repo.git#EXAMPLE_ONLY",
                              "ssh://git:EXAMPLE_ONLY@host/repo.git"}) {
    ASSERT_FALSE(heap::sync::allowedRemote(rejected));
    app.setGitSyncRemote(rejected);
    EXPECT_EQ(app.gitSyncStatus().value("remote"), saved);
    EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
    EXPECT_FALSE(app.appSettingsJson().contains("EXAMPLE_ONLY"));
    const auto test = app.testGitSyncRemote(rejected);
    EXPECT_FALSE(test.value("queued").toBool());
    EXPECT_FALSE(test.value("error").toString().contains("EXAMPLE_ONLY"));
    EXPECT_FALSE(app.gitSyncStatus().value("syncing").toBool());
  }
  auto root = QJsonDocument::fromJson(app.appSettingsJson().toUtf8()).object();
  root.insert("gitSync", QJsonObject{{"remote", "https://EXAMPLE_ONLY@host/repo.git"}, {"autoSync", true}});
  app.setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson()));
  EXPECT_FALSE(app.appSettingsJson().contains("EXAMPLE_ONLY"));
  EXPECT_TRUE(app.gitSyncStatus().value("remote").toString().isEmpty());
}

TEST(DailyDriverCliAndController, ReusingAProfileSlugCannotReuseGitConsentOrAnOpenReview) {
  AppController app;
  const QString name = QStringLiteral("Git consent round trip 014");
  const auto id = app.createProfile(name);
  ASSERT_FALSE(id.isEmpty());
  app.setGitSyncRemote("git@host:me/old.git");
  const auto before = app.gitSyncStatus().value("scope").toString();
  app.deleteProfile(id);
  ASSERT_EQ(app.createProfile(name), id);
  app.approveGitSync(before, true);
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
  EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
  const auto current = app.gitSyncStatus().value("scope").toString();
  app.approveGitSync(current, true);
  ASSERT_TRUE(app.gitSyncStatus().value("autoSync").toBool());
  app.deleteProfile(id);
  ASSERT_EQ(app.createProfile(name), id);
  EXPECT_TRUE(app.gitSyncStatus().value("autoPaused").toBool());
  EXPECT_TRUE(app.gitSyncStatus().value("needsReview").toBool());
  auto pending = app.gitSyncStatus().value("scope").toString();
  app.setGitSyncFiles(true);
  app.setGitSyncFiles(false);
  app.approveGitSync(pending, true);
  EXPECT_FALSE(app.gitSyncStatus().value("autoSync").toBool());
  app.setGitSyncRemote("");
  app.deleteProfile(id);
}

TEST(DailyDriverCliAndController, AReviewedGitDestinationSurvivesOnlyAnUnchangedScopeAcrossRestart) {
  QString scope;
  QString profile;
  {
    AppController app;
    profile = app.createProfile(QStringLiteral("Git restart 014"));
    ASSERT_FALSE(profile.isEmpty());
    app.setGitSyncRemote("git@host:me/restart.git");
    app.setGitSyncFiles(true);
    app.approveGitSync(app.gitSyncStatus().value("scope").toString(), true);
    ASSERT_TRUE(app.gitSyncStatus().value("autoSync").toBool());
    scope = app.gitSyncStatus().value("scope").toString();
    app.flushSave();
  }
  {
    AppController app;
    const auto status = app.gitSyncStatus();
    EXPECT_EQ(status.value("scope").toString(), scope);
    EXPECT_TRUE(status.value("autoSync").toBool());
    EXPECT_FALSE(status.value("needsReview").toBool());
    EXPECT_TRUE(status.value("files").toBool());
    app.deleteProfile(profile);
    app.flushSave();
  }
  {
    AppController app;
    const auto status = app.gitSyncStatus();
    EXPECT_NE(status.value("scope").toString(), scope);
    EXPECT_TRUE(status.value("autoPaused").toBool());
    EXPECT_TRUE(status.value("needsReview").toBool());
    app.setGitSyncRemote("");
    app.setGitSyncFiles(false);
  }
}

TEST(GitSyncEngine, RecoveryRetainsTheAddressButRevokesApprovalAndOpenReviews) {
  const QJsonObject cfg{{"remote", "git@internal:team/repo.git"}, {"files", true}, {"autoSync", true}, {"approvedScope", "old"}};
  const QJsonObject app{{"gitSync", cfg}, {"other", true}};
  QJsonObject document{{"settings", QJsonObject{{"gitSyncRevision", "previous"}, {"app", app}}}};
  heap::sync::resetRestoredScope(document);
  const auto settings = document.value("settings").toObject();
  EXPECT_NE(settings.value("gitSyncRevision").toString(), "previous");
  EXPECT_TRUE(settings.value("app").toObject().value("other").toBool());
  const auto clean = settings.value("app").toObject().value("gitSync").toObject();
  EXPECT_EQ(clean.value("remote"), cfg.value("remote"));
  EXPECT_TRUE(clean.value("files").toBool());
  EXPECT_FALSE(clean.contains("approvedScope"));
  EXPECT_FALSE(clean.value("autoSync").toBool());
}

namespace {
QVariantMap workspaceJob(AppController& app, const QString& op, const QString& file, const QString& json = {}) {
  QSignalSpy finished(&app, &AppController::workspaceFileFinished);
  if(!app.workspaceFile(op, file, json)) {
    return {};
  }
  EXPECT_FALSE(app.workspaceFile(op, file, json));
  if(!finished.wait(10000)) {
    return {};
  }
  const auto args = finished.takeFirst();
  EXPECT_EQ(args.first().toString(), op);
  return args.last().toMap();
}
}  // namespace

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

  QVariantMap other = c.newEventDraft(15.0, QDate(2026, 12, 14));
  other["title"] = ev["title"];
  c.saveEvent(other);
  const QString otherNote = c.openOrCreateMeetingNote(other["id"].toString(), QDate(2026, 12, 14));
  EXPECT_FALSE(otherNote.isEmpty());
  EXPECT_NE(noteId, otherNote);
  EXPECT_EQ(c.meetingNoteIdFor(evId, ev["title"].toString(), QDate(2026, 12, 14)), noteId);
  EXPECT_TRUE(c.openOrCreateMeetingNote("missing-event", QDate(2026, 12, 14)).isEmpty());

  c.setNoteBody(noteId, QStringLiteral("# Architecture Sync\n- [ ] Write RFC\n- [ ] Benchmark parser\n"));
  EXPECT_EQ(c.extractNoteActionItems(noteId), 2);
  EXPECT_EQ(c.extractNoteActionItems(noteId), 0);  // idempotent

  // Deep link signals
  QSignalSpy openSpy(&c, &AppController::openTaskRequested);
  EXPECT_TRUE(c.handleDeepLink(QStringLiteral("tabless://task/") + taskId));
  EXPECT_EQ(openSpy.count(), 1);
  QSignalSpy noteSpy(&c, &AppController::openQuickNoteRequested);
  const auto owner = c.activeProfileId();
  const auto uri = c.noteDeepLink(noteId, 1);
  ASSERT_TRUE(c.handleDeepLink(uri));
  ASSERT_EQ(noteSpy.size(), 1);
  EXPECT_EQ(noteSpy.first().at(0).toString(), owner);
  EXPECT_EQ(noteSpy.first().at(1).toString(), noteId);
  EXPECT_EQ(noteSpy.first().at(2).toInt(), 1);
  c.setSelectedDate(c.today().addDays(-8));
  ASSERT_TRUE(c.handleDeepLink(QStringLiteral("tabless://today")));
  EXPECT_EQ(c.selectedDate(), c.today());

  // Workspace Studio helpers: background import + blur + cleanup, and widget query
  const QString srcImgPath = heap::paths::dataDir() + QStringLiteral("/probe_wall.png");
  QImage probeImg(320, 200, QImage::Format_ARGB32);
  probeImg.fill(QColor(30, 80, 140));
  ASSERT_TRUE(probeImg.save(srcImgPath, "PNG"));
  const QVariantMap bgRes = workspaceJob(c, "background", srcImgPath);
  ASSERT_TRUE(bgRes.value(QStringLiteral("ok")).toBool()) << qPrintable(bgRes.value(QStringLiteral("error")).toString());
  const QString imgLocal = QUrl(bgRes.value(QStringLiteral("imageUrl")).toString()).toLocalFile();
  const QString blurLocal = QUrl(bgRes.value(QStringLiteral("blurUrl")).toString()).toLocalFile();
  EXPECT_TRUE(QFile::exists(imgLocal));
  EXPECT_TRUE(QFile::exists(blurLocal));
  const QVariantMap assetRes = workspaceJob(c, "asset", srcImgPath);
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

TEST(WorkspaceTransfer, PortableLayoutContainsOnlyChosenImagesAndRecoversAfterSourceRemoval) {
  AppController app;
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const QString source = tmp.filePath("chosen.png");
  const QString output = tmp.filePath("review.tabless-layout");
  QImage probe(64, 30, QImage::Format_ARGB32);
  probe.fill(QColor(70, 120, 80));
  ASSERT_TRUE(probe.save(source, "PNG"));

  const auto asset = workspaceJob(app, "asset", source);
  const auto bg = workspaceJob(app, "background", source);
  ASSERT_TRUE(asset.value("ok").toBool());
  ASSERT_TRUE(bg.value("ok").toBool());
  const auto json =
      QStringLiteral(
          R"({"version":3,"sidebar":{},"shell":{"bgImage":"%1","bgBlurImage":"%2"},"customPages":[{"id":"mine","widgets":[{"type":"imageWidget","config":{"imageUrl":"%3"}}]}]})")
          .arg(bg.value("reference").toString(), bg.value("blurReference").toString(), asset.value("reference").toString());
  const auto saved = workspaceJob(app, "save", output, json);
  ASSERT_TRUE(saved.value("ok").toBool());
  EXPECT_EQ(saved.value("images").toInt(), 3);
  QFile file(output);
  ASSERT_TRUE(file.open(QIODevice::ReadOnly));
  const auto bytes = file.readAll();
  file.close();
  EXPECT_FALSE(bytes.contains(heap::paths::dataDir().toUtf8()));
  EXPECT_FALSE(bytes.contains(source.toUtf8()));

  // A new machine has none of the original local files.
  app.clearWorkspaceBackground();
  ASSERT_TRUE(QFile::remove(QUrl(asset.value("imageUrl").toString()).toLocalFile()));
  ASSERT_TRUE(QFile::remove(source));
  const auto loaded = workspaceJob(app, "open", output);
  ASSERT_TRUE(loaded.value("ok").toBool());
  EXPECT_EQ(loaded.value("images").toInt(), 3);
  const auto recovered = QJsonDocument::fromJson(loaded.value("layout").toString().toUtf8()).object();
  const auto widget = recovered["customPages"].toArray().at(0).toObject()["widgets"].toArray().at(0).toObject();
  const auto address = widget["config"].toObject()["imageUrl"].toString();
  EXPECT_TRUE(address.startsWith("workspace:asset_"));
  EXPECT_NE(address, asset.value("reference").toString());
  const QImage actual(QUrl(app.workspaceImageSource(address)).toLocalFile());
  ASSERT_EQ(actual.size(), probe.size());
  EXPECT_EQ(actual.pixelColor(4, 4), probe.pixelColor(4, 4));
  EXPECT_TRUE(app.workspaceImageSource("https://example.org/tracker.png").isEmpty());
  EXPECT_TRUE(app.workspaceImageSource("workspace:cache/report.png").isEmpty());

  // A missing source cannot replace an existing export.
  EXPECT_FALSE(workspaceJob(app, "save", output, json).value("ok").toBool());
  ASSERT_TRUE(file.open(QIODevice::ReadOnly));
  EXPECT_EQ(file.readAll(), bytes);
  file.close();

  // Truncation of the final image leaves no partial import.
  const QDir folder(QDir(heap::paths::dataDir()).filePath("workspace"));
  const auto files = folder.entryList(QDir::Files);
  ASSERT_TRUE(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
  ASSERT_EQ(file.write(bytes.chopped(11)), bytes.size() - 11);
  file.close();
  const auto failed = workspaceJob(app, "open", output);
  EXPECT_EQ(failed.value("error").toString(), "ws.importErr");
  EXPECT_EQ(folder.entryList(QDir::Files), files);
}

TEST(DesktopEditing, PastingIntoAnEmptyFieldCullsOffscreenLinesWithoutClearingUndo) {
  QQmlEngine engine;
  QQmlComponent component(&engine);
  component.setData("import QtQuick\nTextEdit { width: 720; text: 'one' }", QUrl());
  const std::unique_ptr<QObject> editor(component.create());
  ASSERT_NE(editor, nullptr) << component.errorString().toStdString();
  auto* item = qobject_cast<QQuickItem*>(editor.get());
  ASSERT_NE(item, nullptr);
  auto* target = item->property("textDocument").value<QQuickTextDocument*>();
  ASSERT_NE(target, nullptr);
  heap::md::MarkdownEditorController controller;
  controller.setTarget(target);
  auto* doc = target->textDocument();
  ASSERT_NE(doc, nullptr);
  QTextCursor cursor(doc);
  cursor.movePosition(QTextCursor::End);
  const QString paste = QStringLiteral("\n- [ ] **fix** and follow up").repeated(500);
  cursor.insertText(paste);
  EXPECT_TRUE(item->flags().testFlag(QQuickItem::ItemObservesViewport));
  EXPECT_EQ(doc->blockCount(), 501);
  EXPECT_EQ(cursor.position(), doc->characterCount() - 1);
  doc->undo();
  EXPECT_EQ(doc->toPlainText(), QStringLiteral("one"));
  doc->redo();
  EXPECT_EQ(doc->toPlainText(), QStringLiteral("one") + paste);
  EXPECT_TRUE(item->flags().testFlag(QQuickItem::ItemObservesViewport));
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
