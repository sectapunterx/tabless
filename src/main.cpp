#include "AppController.h"
#include "Logger.h"
#include "ScrollFeel.h"
#include "ViewNames.h"

#include "cli/CliCore.h"
#include "cli/CliExecutor.h"
#include "cli/CliMain.h"
#include "cli/CliQuery.h"
#include "diag/FrameLog.h"
#include "diag/JournalPath.h"
#include "diag/PerfLog.h"
#include "net/Network.h"
#include "net/QmlNetworkFactory.h"
#include "notify/NotificationCenter.h"
#include "notify/NotifyPayload.h"
#include "platform/AltGrGuard.h"
#include "platform/Autostart.h"
#include "platform/Brand.h"
#include "platform/BundledFonts.h"
#include "platform/DeepLink.h"
#include "platform/LegacyData.h"
#include "platform/Paths.h"
#include "platform/QuickRenderer.h"
#include "platform/SingleInstance.h"
#include "platform/Sound.h"
#include "storage/LocalReset.h"
#include "storage/StateIO.h"
#ifdef Q_OS_MACOS
#include "update/UpdateInstall.h"
#endif

#include <QApplication>
#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QDateTime>
#include <QDir>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QFont>
#include <QGuiApplication>
#include <QIcon>
#include <QImageReader>
#include <QLocale>
#include <QMessageBox>
#include <QMessageLogger>
#include <QPointer>
#include <QQmlApplicationEngine>
#include <QQmlError>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>
#include <QTemporaryDir>
#include <QThread>
#include <QTimer>

#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <memory>
#include <optional>
#include <utility>

#ifdef Q_OS_MACOS
#include "platform/MacWindow.h"
#endif

// Injected by CMake from project() VERSION; fallback keeps ad-hoc builds sane.
#ifndef HEAP_VERSION
#define HEAP_VERSION "0.0.0-dev"
#endif

namespace {
void quitOnSignal(int) {
  QCoreApplication::quit();
}

// Parsed command line. `--data-dir` is applied before anything resolves a path,
// so a throwaway run can be pointed away from the real profile.
struct CliOptions {
  QString initialView;
  QString dataDir;
  bool dataDirSet = false;
  bool smoke = false;
  bool capture = false;
  // Started by the login entry (APP-154): come up hidden in the tray.
  bool minimized = false;
  // A notification click (APP-155): the shell starts heap with the toast's
  // heap://notify URI as the only argument.
  QString notifyUri;
  QString deepLinkUri;
  QString openTask;  // `heap open <id>` started this window on that task
  QString openTaskProfile;
  bool perfLog = false;
};

// Exit code for a command line heap cannot act on — the same "usage" code the
// command-line verbs use (heap::cli::kExitUsage).
constexpr int kUsageExit = heap::cli::kExitUsage;

// How long --smoke lets the UI settle before judging it: long enough for the
// deferred loaders and the first frame, short enough for a CI step.
constexpr int kSmokeSettleMs = 2000;

[[noreturn]] void usageError(const QCommandLineParser& parser, const QString& message) {
  fputs(qPrintable(QStringLiteral("tabless: %1\n\n").arg(message) + parser.helpText()), stderr);
  std::exit(kUsageExit);
}

// Parses heap's own options. Qt's own switches (-platform, -style, ...) are
// consumed by QApplication before this sees the list. Anything else heap does
// not know is an error with the usage text and a non-zero exit (REL-2): a
// typo'd flag that silently started the GUI looked as if it had worked.
// --help and --version exit here.
CliOptions parseCommandLine(const QStringList& args) {
  QCommandLineParser parser;
  // ASCII only: this is printed straight to a console whose code page is not
  // guaranteed to be UTF-8 (cp866/cp1251 on a stock Windows shell).
  parser.setApplicationDescription(QStringLiteral("Tabless - a developer's workday in one window: tickets, planning and notes."));
  const QCommandLineOption helpOption = parser.addHelpOption();
  const QCommandLineOption versionOption = parser.addVersionOption();

  const QCommandLineOption viewOption(
      QStringLiteral("view"),
      QStringLiteral("Open <name> instead of the last used view: %1.").arg(heap::views::all().join(QStringLiteral(", "))),
      QStringLiteral("name"));
  parser.addOption(viewOption);

  const QCommandLineOption dataDirOption(QStringLiteral("data-dir"),
                                         QStringLiteral("Keep local data in <dir> and new credentials in memory for this session. "
                                                        "Also settable with HEAP_DATA_DIR."),
                                         QStringLiteral("dir"));
  parser.addOption(dataDirOption);
  const QCommandLineOption noUpdateCheck(
      QStringLiteral("no-update-check"),
      QStringLiteral("Skip automatic update checks for this run. Also settable with TABLESS_NO_UPDATE_CHECK=1."));
  parser.addOption(noUpdateCheck);

  const QCommandLineOption smokeOption(
      QStringLiteral("smoke"),
      QStringLiteral("Load the whole UI against a throwaway profile (a copy of --data-dir's state.json, if given), "
                     "report any QML error, missing plugin or image format on stderr, and exit: 0 when healthy. "
                     "With --data-dir the run's log is kept as <dir>/logs/smoke.log. Used to check a packaged build."));
  parser.addOption(smokeOption);

  // Bindable from the desktop's own keyboard settings where heap cannot grab
  // a global key itself (Wayland without the shortcuts portal, APP-171).
  const QCommandLineOption captureOption(QStringLiteral("capture"),
                                         QStringLiteral("Open quick capture - in the Tabless already running for this data "
                                                        "directory, or in a new one."));
  parser.addOption(captureOption);
  const QCommandLineOption minimizedOption(
      QStringLiteral("minimized"),
      QStringLiteral("Start hidden in the tray (minimized where there is no tray), and leave an already "
                     "running Tabless where it is. The start-at-login entry passes it."));
  parser.addOption(minimizedOption);
  QCommandLineOption openTaskOption(QString::fromLatin1(heap::cli::kOpenTaskOption), QString(), QStringLiteral("id"));
  openTaskOption.setFlags(QCommandLineOption::HiddenFromHelp);
  parser.addOption(openTaskOption);
  QCommandLineOption openTaskProfileOption(QString::fromLatin1(heap::cli::kOpenProfileOption), QString(), QStringLiteral("profile"));
  openTaskProfileOption.setFlags(QCommandLineOption::HiddenFromHelp);
  parser.addOption(openTaskProfileOption);
  const QCommandLineOption perfLogOption(QStringLiteral("perf-log"),
                                         QStringLiteral("Log startup and capture timings to the log (perf: ... lines). "
                                                        "Also settable with HEAP_PERF_LOG=1."));
  parser.addOption(perfLogOption);

  // A macOS Finder launch may still append -psn_<n>_<m>; it is not the user's.
  QStringList filtered;
  for(const QString& a : args) {
    if(!a.startsWith(QLatin1String("-psn_"))) {
      filtered << a;
    }
  }
  const bool parsed = parser.parse(filtered);

  // showHelp/showVersion terminate the process, so these come after parsing.
  if(parser.isSet(helpOption)) {
    parser.showHelp(0);
  }
  if(parser.isSet(versionOption)) {
    parser.showVersion();
  }
  if(!parsed) {
    usageError(parser, QStringLiteral("invalid command-line option (see tabless help)"));
  }
  // heap takes no positional arguments but a notification click's URI (the
  // verbs are answered before this parser runs). A path left over from a
  // forgotten `--data-dir` used to be ignored and the GUI opened — and
  // migrated — the real profile instead of the folder meant (PLAT-1).
  QStringList positional = parser.positionalArguments();
  CliOptions opts;
  if(positional.size() == 1 && heap::notify::isNotifyUri(positional.constFirst())) {
    opts.notifyUri = positional.takeFirst().trimmed();
  } else if(positional.size() == 1 && heap::platform::parseDeepLink(positional.constFirst()).has_value()) {
    opts.deepLinkUri = positional.takeFirst().trimmed();
  }
  if(!positional.isEmpty()) {
    if(positional.constFirst().startsWith(QLatin1String("tabless://capture"), Qt::CaseInsensitive) ||
       positional.constFirst().startsWith(QLatin1String("heap://capture"), Qt::CaseInsensitive)) {
      usageError(parser, QStringLiteral("invalid Tabless link. Check its target, profile and text."));
    }
    usageError(parser, QStringLiteral("unexpected argument (see tabless help)"));
  }

  opts.initialView = parser.value(viewOption);
  opts.dataDirSet = parser.isSet(dataDirOption);
  opts.dataDir = parser.value(dataDirOption);
  opts.smoke = parser.isSet(smokeOption);
  if(opts.smoke || parser.isSet(noUpdateCheck)) {
    qputenv("TABLESS_NO_UPDATE_CHECK", "1");
  }
  opts.capture = parser.isSet(captureOption);
  opts.minimized = parser.isSet(minimizedOption);
  opts.openTask = parser.value(openTaskOption).trimmed();
  opts.openTaskProfile = parser.value(openTaskProfileOption).trimmed();
  opts.perfLog = parser.isSet(perfLogOption);
  if(parser.isSet(viewOption) && !heap::views::isKnown(opts.initialView)) {
    usageError(parser, QStringLiteral("unknown view (valid: %1)").arg(heap::views::all().join(QStringLiteral(", "))));
  }
  // `--data-dir ""` (an unset shell variable) must never mean "the real
  // profile" — keeping a run away from it is what the flag is for (PLAT-22).
  if(parser.values(dataDirOption).size() > 1) {
    usageError(parser, QStringLiteral("supply only one --data-dir"));
  }
  if(opts.dataDirSet && opts.dataDir.trimmed().isEmpty()) {
    usageError(parser, QStringLiteral("--data-dir needs a directory"));
  }
  return opts;
}

// Judges a --smoke run once the UI has settled. Each line goes to the log and
// straight to stderr: the logger hands messages on to Qt's own handler, which
// in a Windows GUI-subsystem build is OutputDebugString, so a redirected
// stderr stayed empty (PLAT-2). The run's whole log is also kept next to the
// profile it was given — see LogCloser.
int smokeVerdict(const QQmlApplicationEngine& engine, qsizetype qmlWarnings) {
  // The explicit stderr path bypasses Qt's message filter. Emit fixed
  // diagnostics only, never QML source, font names or storage errors.
  qsizetype problems = 0;
  const auto problem = [&](const char* code, qsizetype count = 1) {
    problems += count;
    qCritical("smoke: %s", code);
    static_cast<void>(fprintf(stderr, "smoke: %s\n", code));
  };

  const QList<QObject*> roots = engine.rootObjects();
  if(roots.isEmpty() || qobject_cast<QQuickWindow*>(roots.constFirst()) == nullptr) {
    problem("no-window");
  }
  if(qmlWarnings > 0) {
    problem("qml-warning", qmlWarnings);
  }
  // The brand icons and logos are SVG; a bundle without the qsvg plugin (the
  // v0.4.3 Windows zip) starts fine and quietly shows no icons.
  if(!QImageReader::supportedImageFormats().contains("svg")) {
    problem("missing-svg");
  }
  if(QApplication::windowIcon().pixmap(32, 32).isNull()) {
    problem("missing-icon");
  }
  // The UI is set in the bundled fonts; without them it silently falls back
  // to whatever the system has (Segoe UI / Consolas on Windows).
  const auto missingFonts = heap::platform::missingBundledFonts();
  if(!missingFonts.isEmpty()) {
    problem("missing-font", missingFonts.size());
  }
  // A profile that did not load (damaged, newer, read-only) is not "OK"
  // (DATA-15): the window opened, but on something else.
  if(auto* controller = const_cast<QQmlApplicationEngine&>(engine).singletonInstance<AppController*>("TodoCpp", "AppController")) {
    if(heap::perf::enabled()) {
      static const QStringList builtInViews = {QStringLiteral("board"),
                                               QStringLiteral("list"),
                                               QStringLiteral("today"),
                                               QStringLiteral("week"),
                                               QStringLiteral("month"),
                                               QStringLiteral("day"),
                                               QStringLiteral("notes"),
                                               QStringLiteral("docs"),
                                               QStringLiteral("settings")};
      const QString view = controller->currentView();
      if(builtInViews.contains(view)) {
        qInfo("perf: smoke view %s, %d tasks", qUtf8Printable(view), controller->tasks()->rowCount());
      }
    }
    if(controller->storageState() != QLatin1String("ok")) {
      problem("storage-error");
    }
  }

  const QString verdict =
      QStringLiteral("smoke: %1 (%2 problem(s))").arg(problems == 0 ? QStringLiteral("OK") : QStringLiteral("FAILED")).arg(problems);
  qInfo("%s", qUtf8Printable(verdict));
  static_cast<void>(fprintf(stderr, "%s\n", qUtf8Printable(verdict)));
  static_cast<void>(fflush(stderr));
  return problems == 0 ? 0 : 1;
}

// Drain the writer on every exit. Declared between the smoke temp
// dir and the QML engine, so it runs after the engine (and AppController's
// final save) and before the temp dir is removed: an open log is what used to
// keep every --smoke run's %TEMP%\heap-XXXXXX behind (PLAT-16).
//
// With --data-dir, save this session's log to <dir>/logs/smoke.log:
// the temp folder goes, and with it the only record of *why* a packaged build
// failed its smoke test (PLAT-2). The profile's own tabless.log is not touched.
struct LogCloser {
  QString keepAs;  // where the smoke run's log is saved; empty = nowhere

  ~LogCloser() {
    heap::logging::closeFileLogger();
    if(!keepAs.isEmpty()) {
      // Only export this run's filtered records. Keep the previous artifact
      // intact if opening or writing the new file fails.
      const auto bytes = heap::logging::logTail(std::numeric_limits<int>::max()).toUtf8();
      const QFileInfo target(keepAs);
      QSaveFile file(keepAs);
      if(bytes.isEmpty() || heap::logging::journalPath::linked(target) ||
         heap::logging::journalPath::linked(QFileInfo(target.absolutePath())) || !QDir().mkpath(target.absolutePath()) ||
         !file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
        static_cast<void>(fputs("tabless: could not keep the smoke log\n", stderr));
      }
    }
  }
};
}  // namespace

int main(int argc, char* argv[]) {
  // `heap add …`, `heap now`, --help: answered on the console, no window and
  // no GUI application object (APP-173).
  if(heap::cli::isCommandLine(argc, argv)) {
    return heap::cli::run(argc, argv);
  }

  // CLI commands install their own quiet handler before QCoreApplication.
  // Protect all other paths, including the upgrade helper and UI teardown.
  const heap::logging::ScopedMessageFilter messageFilter;
#ifdef Q_OS_MACOS
  if(const int result = heap::update::runMacUpgradeIfRequested(argc, argv); result >= 0) {
    return result;
  }
#endif
  heap::perf::markProcessStart();
  QApplication app(argc, argv);
#ifdef Q_OS_MACOS
  heap::platform::DesktopLinks desktopLinks(&app);
#else
  heap::platform::DesktopLinks desktopLinks;
#endif
  // lowkey since 0.8.0 (APP-280); a 0.7.x data folder moves over below.
  QApplication::setOrganizationName(QLatin1String(heap::brand::kName));
  QApplication::setOrganizationDomain(QStringLiteral("tabless.local"));
  QApplication::setApplicationName(heap::brand::appName());
  QApplication::setApplicationDisplayName(heap::brand::displayName());
  QApplication::setApplicationVersion(QStringLiteral(HEAP_VERSION));
  QApplication::setWindowIcon(QIcon(QStringLiteral(":/brand/tabless/tabless-icon.svg")));
  // Wayland finds the window's icon and name by its app id, which a Flatpak
  // ships its .desktop file under.
  if(qEnvironmentVariableIsSet("FLATPAK_ID")) {
    QApplication::setDesktopFileName(qEnvironmentVariable("FLATPAK_ID"));
  }

  const CliOptions cli = parseCommandLine(QApplication::arguments());
  if(cli.smoke) {
    // Keep package checks out of the user's tray, credentials and hotkeys.
    QStandardPaths::setTestModeEnabled(true);
  } else {
    desktopLinks.setLaunchUri(cli.deepLinkUri);
  }
  if(cli.perfLog) {
    heap::perf::setEnabled(true);
  }

  // AltGr+E in a text field types €, not "new event" (SHELL-2).
  heap::platform::AltGrGuard altGrGuard;
  QApplication::instance()->installEventFilter(&altGrGuard);
  // The wheel and the middle button in every view, as other programs
  // scroll (dogfood 2026-10-20).
  QApplication::instance()->installEventFilter(ScrollFeel::instance());

  // Redirect the data directory before the logger opens its file and before
  // AppController resolves state.json. The flag wins over the environment so a
  // single run can override a shell-wide HEAP_DATA_DIR. --smoke never touches a
  // real profile: it always runs in a temporary one, removed on exit. With
  // --data-dir, that profile's state.json is copied in first, so the smoke
  // test loads real data without migrating or rewriting it (PLAT-16).
  std::optional<QTemporaryDir> smokeDataDir;
  QString dataDir = cli.dataDirSet ? cli.dataDir : qEnvironmentVariable("HEAP_DATA_DIR");
  QString smokeLogKeep;

  // A notification click from a throwaway profile names its folder. Only a
  // heap already running there is told; nothing is started or written in a
  // folder that came from a URI (APP-155).
  const heap::notify::NotifyUri clicked = heap::notify::parseNotifyUri(cli.notifyUri);
  if(!cli.notifyUri.isEmpty() && !clicked.ok) {
    return kUsageExit;
  }
  if(clicked.ok && !clicked.dataDir.isEmpty() && !cli.dataDirSet) {
    heap::platform::SingleInstance::forwardOnly(clicked.dataDir, "notify " + cli.notifyUri.toUtf8());
    return 0;
  }
  if(cli.smoke) {
    if(!smokeDataDir.emplace().isValid()) {
      static_cast<void>(fputs("tabless: cannot create temporary smoke directory\n", stderr));
      return 1;
    }
    heap::platform::setSoundSuppressed(true);
    const QString source = dataDir;
    if(!source.isEmpty()) {
      smokeLogKeep = QDir(source).filePath(QStringLiteral("logs/smoke.log"));
    }
    dataDir = smokeDataDir->path();
    if(!source.isEmpty()) {
      QFile::copy(QDir(source).filePath(QStringLiteral("state.json")), QDir(dataDir).filePath(QStringLiteral("state.json")));
    }
  }
  heap::paths::setDataDir(dataDir);
  const auto pendingReset = heap::storage::interruptedReset(heap::paths::dataDir());
  if(!pendingReset.isEmpty()) {
    const auto text = QLocale::system().language() == QLocale::Russian
                          ? QStringLiteral(
                                "Очистка Tabless прервалась. Чтобы не смешать старые и новые данные, запуск остановлен. "
                                "Сохраните копию папки данных и проверьте оставшиеся файлы перед повторным запуском.")
                          : QStringLiteral(
                                "A local reset was interrupted. Tabless stopped to keep old and new data separate. "
                                "Back up the data folder and check the remaining files before opening Tabless again.");
    QMessageBox notice(QMessageBox::Warning, QStringLiteral("Tabless"), text, QMessageBox::Ok);
    notice.setTextFormat(Qt::PlainText);
    notice.setInformativeText(QDir::toNativeSeparators(pendingReset));
    notice.exec();
    return 1;
  }

  // lowkey → Tabless (APP-283), heap → lowkey (APP-280): the first launch
  // copies the old data folder into the new one. Only for the user's own
  // folder, never a redirected one.
  // A channel build starts from a copy of the user's own Tabless folder instead
  // (APP-309): what it migrates or breaks stays in its own folder.
  heap::platform::legacy::MoveResult legacyMove;
  if(!heap::paths::dataDirOverridden() && !cli.smoke) {
    legacyMove = heap::brand::isChannelBuild() ? heap::platform::legacy::copyStableData(heap::paths::dataDir())
                                               : heap::platform::legacy::moveLegacyData(heap::paths::dataDir());
    if(legacyMove.kind == heap::platform::legacy::MoveKind::Busy) {
      QMessageBox::information(nullptr,
                               QStringLiteral("Tabless"),
                               QStringLiteral("%1 is now Tabless, and its data has to move to a new folder first.\n\n"
                                              "%1 is still running. Close it (also from the tray) and start Tabless again.")
                                   .arg(legacyMove.legacyName));
      return 1;
    }
    if(legacyMove.kind == heap::platform::legacy::MoveKind::Failed) {
      // Starting on an empty folder would look like everything was lost, and
      // the next launch would no longer move anything: stop and say why.
      QMessageBox::warning(nullptr,
                           QStringLiteral("Tabless"),
                           QStringLiteral("Your %1 data could not be copied to the Tabless folder:\n%2\n\n"
                                          "Nothing was changed; the data is still in\n%3")
                               .arg(legacyMove.legacyName, legacyMove.error, QDir::toNativeSeparators(legacyMove.from)));
      return 1;
    }
  }

  // Say it on the console too: a GUI that cannot save is otherwise only a
  // banner, and nobody scripting heap reads that (PLAT-4).
  {
    QString why;
    if(!heap::storage::probeWritableDir(heap::paths::dataDir(), &why)) {
      static_cast<void>(fputs("tabless: data directory is not writable, nothing will be saved\n", stderr));
    }
  }

  // One heap per data directory (PLAT-2): a second launch brings the running
  // window forward (switching view if --view was given) and exits.
  heap::platform::SingleInstance instance(heap::paths::dataDir());
#ifdef Q_OS_MACOS
  // Service the queued Apple URL event before deciding what to forward.
  QCoreApplication::processEvents(QEventLoop::ExcludeUserInputEvents);
#endif
  const QString launchLink = desktopLinks.firstPending();
  heap::cli::Request launchTask;
  launchTask.verb = heap::cli::Verb::Open;
  launchTask.taskId = cli.openTask;
  launchTask.profile = cli.openTaskProfile;
  if(!cli.smoke) {
    // A login start that finds heap already running leaves its window alone;
    // a notification click is the running heap's to act on.
    QByteArray hello = cli.capture ? QByteArrayLiteral("capture") : cli.minimized ? QByteArray("ping") : QByteArray("activate");
    if(clicked.ok) {
      hello = "notify " + cli.notifyUri.toUtf8();
    } else if(!launchLink.isEmpty()) {
      hello = "deeplink " + launchLink.toUtf8();
    } else if(!cli.openTask.isEmpty()) {
      // Another launch can win the lock after the CLI has resolved a task
      // but before its detached process starts. Preserve the exact address.
      hello = "open " + heap::cli::encodeRequest(launchTask);
    } else if(!cli.minimized && !cli.initialView.isEmpty()) {
      hello += " view=" + cli.initialView.toUtf8();
    }
    switch(instance.acquire(hello, /*waitForHandlers=*/true)) {
      case heap::platform::SingleInstance::Result::Primary:
        break;
      case heap::platform::SingleInstance::Result::Forwarded:
#ifdef Q_OS_MACOS
        // A second process can receive FileOpen while the first is taking
        // the lock. Forward the remaining URLs once, in arrival order.
        QCoreApplication::processEvents(QEventLoop::ExcludeUserInputEvents);
        desktopLinks.start(
            [](const QString& uri) {
              heap::platform::SingleInstance::forwardOnly(heap::paths::dataDir(), "deeplink " + uri.toUtf8());
            },
            !clicked.ok && !launchLink.isEmpty());
#endif
        return 0;
      case heap::platform::SingleInstance::Result::Busy:
        static_cast<void>(fputs("tabless: another Tabless is using this data directory and did not confirm the request\n", stderr));
        QMessageBox::warning(nullptr,
                             QStringLiteral("Tabless"),
                             QStringLiteral("Tabless has not confirmed the request for this data folder.\n%1\n\n"
                                            "Wait for the other window and check whether the action went through before trying again.")
                                 .arg(QDir::toNativeSeparators(heap::paths::dataDir())));
        return 1;
    }
  }

  // Route qDebug/qWarning/… to a rotating log file (must come after the
  // org/app names are set so AppDataLocation resolves to the heap folder).
  heap::logging::installFileLogger();
  const LogCloser logCloser{smokeLogKeep};
  qInfo("app.start");
  if(legacyMove.kind == heap::platform::legacy::MoveKind::Moved) {
    qInfo("storage.legacy-moved");
  }
  // A login entry that still starts heap 0.7's binary becomes lowkey's own.
  if(!cli.smoke && !heap::paths::dataDirOverridden()) {
    heap::platform::autostart::adoptLegacyEntry();
  }

  // Before any QML asks for "Tabless Inter" / "Tabless Golos Text" / "Tabless JetBrains Mono" (Theme.qml); after
  // the file logger, so a face that fails to load is in tabless.log.
  heap::platform::registerBundledFonts();
  heap::platform::useBundledUiFontByDefault();

#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID)
  if(heap::platform::preferRasterScene(
         QGuiApplication::platformName(), QProcessEnvironment::systemEnvironment(), QDir(QStringLiteral("/dev")))) {
    QQuickWindow::setSceneGraphBackend(QStringLiteral("software"));
  }
#endif
  QQuickStyle::setStyle("Basic");

  // A health check leaves the OS alone: no AppUserModelID, no heap:// handler.
  if(cli.smoke) {
    heap::notify::NotificationCenter::setNativeAllowed(false);
  }

  std::signal(SIGINT, quitOnSignal);
  std::signal(SIGTERM, quitOnSignal);

  // Main owns the explicit exit flow, including the no-tray fallback. A
  // temporary capture or utility can be the last visible window while Main
  // is in the tray. Its native close must not end the background session.
  QGuiApplication::setQuitOnLastWindowClosed(false);

  // Qt Quick draws text from distance fields by default: no hinting, so at
  // 100% scale the small UI sizes come out soft and smeared. Native rendering
  // uses the platform rasterizer (DirectWrite / CoreText / FreeType), but with
  // the font's full hinting it snaps every curve to the pixel grid and round
  // letters turn into steps. No hinting keeps the outlines as drawn and still
  // gets the platform's sharp antialiasing. The cost is scaled text: a card
  // lifted for a drag (scale 1.03) blurs slightly until it is dropped.
  QQuickWindow::setTextRenderType(QQuickWindow::NativeTextRendering);
  {
    QFont uiFont = QGuiApplication::font();
    uiFont.setHintingPreference(QFont::PreferNoHinting);
    QGuiApplication::setFont(uiFont);
  }
  // Late frames and GUI-thread stalls to a file, when HEAP_FRAME_LOG is set (APP-203).
  heap::frame::installFromEnvironment();
  using Reset = heap::storage::LocalReset;
  std::shared_ptr<const Reset> reset;
  QHash<Reset::Status, QString> resetMessages;
  qsizetype smokeWarnings = 0;
  auto engineOwner = std::make_unique<QQmlApplicationEngine>();
  auto& engine = *engineOwner;
  // Pictures in notes are fetched by the engine: through Settings → Network
  // like every other request. The factory outlives the engine.
  heap::net::Network::instance();  // created on the GUI thread, not a loader's
  static heap::net::QmlNetworkFactory qmlNetworkFactory;
  engine.setNetworkAccessManagerFactory(&qmlNetworkFactory);
  // A snooze clicked while heap was closed starts it in the tray: the click
  // asked for the reminder later, not for the window.
  const bool clickWantsWindow = !clicked.ok || clicked.actionId == QLatin1String(heap::notify::kDefaultAction) ||
                                clicked.actionId == QLatin1String(heap::notify::kOpen);
  // A desktop shortcut should focus the capture surface without first opening
  // the board over the user's IDE, including on the first launch.
  const bool captureAtLaunch = cli.capture && !clicked.ok && launchLink.isEmpty() && cli.openTask.isEmpty();
  engine.setInitialProperties({{QStringLiteral("initialViewAtLaunch"), cli.initialView},
                               {QStringLiteral("_startHidden"), (cli.minimized || !clickWantsWindow || captureAtLaunch) && !cli.smoke}});
  // A QML error can include the whole line of source, a URL or user data.
  // Do not let the engine write those directly to stderr.
  engine.setOutputWarningsToStandardError(false);
  QObject::connect(&engine, &QQmlEngine::warnings, &engine, [&smokeWarnings](const QList<QQmlError>& warnings) {
    smokeWarnings += warnings.size();
    QMessageLogger(nullptr, 0, nullptr, "qt.qml").warning("qt.qml");
  });
  QObject::connect(
      &engine,
      &QQmlApplicationEngine::objectCreationFailed,
      &app,
      []() {
        QCoreApplication::exit(-1);
      },
      Qt::QueuedConnection);
  engine.load(QUrl(QStringLiteral("qrc:/qt/qml/TodoCpp/qml/Main.qml")));
  heap::perf::log(QStringLiteral("startup qml-loaded"), heap::perf::sinceProcessStart());
  if(!cli.smoke && instance.ownsLock() && !engine.rootObjects().isEmpty()) {
    if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
      controller->setLocalResetHandler([controller, &reset, &resetMessages](std::shared_ptr<const Reset> plan) {
        if(reset) {
          return;
        }
        resetMessages = {{Reset::Status::Clean, controller->tr_("settings.data.wipe.clean")},
                         {Reset::Status::Refused, controller->tr_("settings.data.wipe.refused")},
                         {Reset::Status::RolledBack, controller->tr_("settings.data.wipe.rolledBack")},
                         {Reset::Status::Incomplete, controller->tr_("settings.data.wipe.incomplete")},
                         {Reset::Status::Residue, controller->tr_("settings.data.wipe.residue")}};
        reset = std::move(plan);
        QCoreApplication::exit(0);
      });
    }
  }

  // The first frame the main window presents, measured from main() (APP-161).
  // frameSwapped may come from the render thread; logging there is safe.
  if(heap::perf::enabled() && !engine.rootObjects().isEmpty()) {
    if(auto* win = qobject_cast<QQuickWindow*>(engine.rootObjects().constFirst())) {
      QObject::connect(
          win,
          &QQuickWindow::frameSwapped,
          win,
          []() {
            heap::perf::log(QStringLiteral("startup first-frame"), heap::perf::sinceProcessStart());
          },
          static_cast<Qt::ConnectionType>(Qt::DirectConnection | Qt::SingleShotConnection));
    }
  }

#ifdef Q_OS_MACOS
  // Unify the title bar with the app's top strip (traffic lights inlaid).
  if(!engine.rootObjects().isEmpty()) {
    if(auto* win = qobject_cast<QQuickWindow*>(engine.rootObjects().constFirst())) {
      heap::platform::applyUnifiedTitlebar(win);
    }
  }
#endif

  const auto openLaunchTask = [&engine](const heap::cli::Request& request) {
    if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
      // This address was resolved by the CLI. A removed profile id must not
      // fall through to a different profile whose display name matches it.
      const bool missing = !request.profile.isEmpty() && controller->profileById(request.profile).isEmpty();
      if(missing || heap::cli::execute(*controller, request, QDateTime::currentDateTime()).exitCode != heap::cli::kExitOk) {
        emit controller->showWindowRequested();
        const auto id = request.taskId.startsWith(QLatin1String("id:")) ? request.taskId.mid(3) : request.taskId;
        emit controller->toast(controller->tr_("notes.link.noTask").arg(id), QStringLiteral("warning"));
      }
    }
  };

  // A second launch forwarded here: bring the window forward, the same way
  // the tray's "Show" does (it also restores a window hidden to the tray).
  QObject::connect(
      &instance, &heap::platform::SingleInstance::messageReceived, &engine, [&engine, openLaunchTask](const QByteArray& message) {
        const QList<QObject*> roots = engine.rootObjects();
        if(roots.isEmpty() || message == "ping") {
          return;
        }
        // A notification click: the controller decides whether the window comes
        // forward (Open does, a snooze does not).
        if(message.startsWith("open ")) {
          const auto request = heap::cli::decodeRequest(message.mid(5));
          if(request && request->verb == heap::cli::Verb::Open) {
            openLaunchTask(*request);
          }
          return;
        }
        if(message.startsWith("notify ")) {
          if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
            controller->handleNotificationUri(QString::fromUtf8(message.mid(7)));
          }
          return;
        }
        if(message.startsWith("deeplink ")) {
          if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
            controller->handleDeepLink(QString::fromUtf8(message.mid(9)));
          }
          return;
        }
        // `tabless --capture` from a desktop shortcut: the capture popup, the way
        // the global hotkey opens it, without raising the whole window.
        if(message == "capture" || message.startsWith("capture view=")) {
          if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
            if(message.startsWith("capture view=")) {
              controller->setCurrentView(QString::fromUtf8(message.mid(13)).trimmed());
            }
            emit controller->quickCaptureRequested();
          }
          return;
        }
        const qsizetype at = message.indexOf("view=");
        if(at >= 0) {
          if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
            controller->setCurrentView(QString::fromUtf8(message.mid(at + 5)).trimmed());
          }
        }
        QMetaObject::invokeMethod(roots.constFirst(), "_summon");
      });

  // Started by a notification click: act on it once the UI is up.
  if(captureAtLaunch && !cli.smoke) {
    QTimer::singleShot(0, &engine, [&engine]() {
      if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
        emit controller->quickCaptureRequested();
      }
    });
  }
  if(clicked.ok && !cli.smoke) {
    QTimer::singleShot(0, &engine, [&engine, uri = cli.notifyUri]() {
      if(auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController")) {
        controller->handleNotificationUri(uri);
      }
    });
  }
  if(!cli.smoke) {
    QTimer::singleShot(0, &engine, [&desktopLinks, window = QPointer<QQmlApplicationEngine>(&engine)]() {
      desktopLinks.start([window](const QString& uri) {
        if(window) {
          if(auto* controller = window->singletonInstance<AppController*>("TodoCpp", "AppController")) {
            controller->handleDeepLink(uri);
          }
        }
      });
    });
  }
  if(!cli.smoke && !QStandardPaths::isTestModeEnabled()) {
    heap::platform::registerDeepLinkScheme(QCoreApplication::applicationFilePath());
  }

  // `tabless add|done|now|…` run while this window is open (APP-173): applied to
  // the live models, so the change shows at once, undoes and saves as any
  // other. Set before exec(), so no request can arrive ahead of it.
  instance.setRequestHandler([&engine](const QByteArray& line, heap::platform::SingleInstance::Reply reply) {
    const std::optional<heap::cli::Request> request = heap::cli::decodeRequest(line);
    const auto finish = [reply = std::move(reply)](const heap::cli::Response& response) {
      reply(heap::cli::encodeResponse(response));
    };
    if(!request) {
      finish({heap::cli::kExitUsage, QString(), QStringLiteral("tabless: the window did not understand the request\n")});
      return;
    }
    auto* controller = engine.singletonInstance<AppController*>("TodoCpp", "AppController");
    if(controller == nullptr) {
      finish({heap::cli::kExitData, QString(), QStringLiteral("tabless: the window is not ready\n")});
      return;
    }
    // A window that cannot save (a newer or damaged file, a read-only
    // folder) must not answer "Added": nothing would reach the disk (DATA-2).
    const bool writes = heap::cli::changesData(request->verb);
    if(writes && controller->storageState() != QLatin1String("ok")) {
      finish({heap::cli::kExitData, QString(), QStringLiteral("tabless: nothing changed: %1\n").arg(controller->storageMessage())});
      return;
    }
    if(request->stdinLog) {
      heap::cli::executeTerminalCapture(*controller, *request, QDateTime::currentDateTime(), finish);
      return;
    }
    if(request->verb == heap::cli::Verb::Seen) {
      heap::cli::executeSeen(*controller, *request, finish);
      return;
    }
    if(request->verb == heap::cli::Verb::Sync && request->profile.isEmpty()) {
      heap::cli::executeSync(*controller, *request, finish);
      return;
    }
    heap::cli::Response response = heap::cli::execute(*controller, *request, QDateTime::currentDateTime());
    if(writes && !request->queryNoteTarget) {
      controller->flushSave();
      if(controller->storageState() != QLatin1String("ok")) {
        response.exitCode = heap::cli::kExitData;
        response.out.clear();
        response.err += QStringLiteral("tabless: the change was not saved: %1\n").arg(controller->storageMessage());
      }
    }
    finish(response);
  });

  // Started by `tabless open <id>` with no window open: show that task.
  if(!cli.openTask.isEmpty() && !cli.smoke && !clicked.ok && launchLink.isEmpty()) {
    QTimer::singleShot(0, &engine, [openLaunchTask, launchTask]() {
      openLaunchTask(launchTask);
    });
  }

  if(cli.smoke) {
    QTimer::singleShot(kSmokeSettleMs, &app, [&engine, &smokeWarnings]() {
      QCoreApplication::exit(smokeVerdict(engine, smokeWarnings));
    });
  }

  const int status = QApplication::exec();
  if(!reset || status != 0) {
    return status;
  }

  // Stop accepting requests, release QML settings and let all controller
  // writers finish before the transaction. SingleInstance still owns the
  // data directory until after the final result has been shown.
  instance.declineRequests(heap::cli::encodeResponse(
      {heap::cli::kExitData,
       {},
       QStringLiteral("tabless: local reset in progress. Nothing changed by this command. Reopen Tabless before retrying.\n")}));
  engineOwner.reset();
  heap::logging::closeFileLogger();
  // Large attachment caches can take time to remove. Answer other launches
  // with an explicit refusal while the worker holds the reviewed plan.
  Reset::Result result;
  QEventLoop cleanup;
  {
    const std::unique_ptr<QThread> worker(QThread::create([&result, reset] {
      result = reset->apply();
    }));
    QObject::connect(worker.get(), &QThread::finished, &cleanup, &QEventLoop::quit);
    worker->start(QThread::LowPriority);
    cleanup.exec();
    worker->wait();
  }
  const bool clean = result.status == Reset::Status::Clean;
  QMessageBox receipt(clean ? QMessageBox::Information : QMessageBox::Warning,
                      QStringLiteral("Tabless"),
                      resetMessages.value(result.status),
                      QMessageBox::Ok);
  receipt.setTextFormat(Qt::PlainText);
  if(!clean) {
    receipt.setInformativeText(QDir::toNativeSeparators(result.folder));
  }
  receipt.exec();
  return clean ? 0 : 1;
}
