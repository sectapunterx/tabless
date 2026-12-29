// Qt Quick Test entry point for the QML-side unit tests.
//
// quick_test_main_with_setup loads every tst_*.qml under the directory passed
// via the QUICK_TEST_SOURCE_DIR compile definition (see tests/CMakeLists.txt)
// and runs each TestCase. Runs headless under the offscreen QPA platform.
//
// The Setup object enables QStandardPaths test mode before any test loads, so
// component tests that construct AppController (which reads/seeds state.json
// under AppDataLocation) never touch the real user data.
#include "ScrollFeel.h"

#include "diag/FrameLog.h"
#include "platform/AltGrGuard.h"
#include "platform/BundledFonts.h"
#include "platform/Paths.h"

#include <QCoreApplication>
#include <QDir>
#include <QKeyEvent>
#include <QMutex>
#include <QObject>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQmlError>
#include <QStandardPaths>
#include <QStringList>
#include <QTemporaryDir>
#include <QtPlugin>
#include <QtQuickTest/quicktest.h>

#include <cstdlib>
#include <iostream>
#include <utility>

// Explicitly instantiate the statically-linked TodoCpp module plugin so its
// type registrations run. Auto-registration happens to work on Windows but is
// stripped on Linux (the test references no plugin symbol otherwise), leaving
// "SideRail is not a type" at runtime. Q_IMPORT_PLUGIN forces the static plugin
// instance in; heap_core is WHOLE_ARCHIVE-linked so the module's qml resources
// (qmldir + component .qml) are retained alongside it.
Q_IMPORT_PLUGIN(TodoCppPlugin)

namespace {

// A TypeError or ReferenceError in a binding is logged and then ignored by
// QML: the binding keeps its old value and the test that happened to exercise
// it passes. A missing Q_INVOKABLE (DocPageModel::indexOfId) lived behind a
// fully green suite that way. Every such error is collected here, and the run
// fails at the end if there was one.
QtMessageHandler g_previousHandler = nullptr;
QMutex g_errorsMutex;
QStringList g_scriptErrors;

void checkBinding(const QString& message) {
  if(message.contains(QLatin1String("TypeError:")) || message.contains(QLatin1String("ReferenceError:")) ||
     message.contains(QLatin1String("Binding loop detected")) || message.contains(QLatin1String("Unable to assign [undefined]"))) {
    const QMutexLocker lock(&g_errorsMutex);
    g_scriptErrors.append(message);
  }
}

void collectScriptErrors(QtMsgType type, const QMessageLogContext& context, const QString& message) {
  if(type == QtWarningMsg) {
    checkBinding(message);
  }
  if(g_previousHandler != nullptr) {
    g_previousHandler(type, context, message);
  }
}

}  // namespace

// What TestCase.keyPress cannot do: a key the keyboard repeats while it is
// held (isAutoRepeat), as the window sees it — ShortcutOverride, then the
// press unless that was taken (IDIOT-TASKS-2).
class KeyTest : public QObject {
  Q_OBJECT
 public:
  using QObject::QObject;

  Q_INVOKABLE void press(QObject* window, int key, int modifiers, const QString& text, bool autoRepeat) {
    if(window == nullptr) {
      return;
    }
    const auto mods = Qt::KeyboardModifiers(modifiers);
    QKeyEvent over(QEvent::ShortcutOverride, key, mods, text, autoRepeat);
    over.ignore();
    QCoreApplication::sendEvent(window, &over);
    QKeyEvent down(QEvent::KeyPress, key, mods, text, autoRepeat);
    QCoreApplication::sendEvent(window, &down);
  }
};

class Setup : public QObject {
  Q_OBJECT
 public slots:

  void applicationAvailable() {
    // ctest runs every tst_*.qml as its own process, side by side (see
    // tests/CMakeLists.txt). Test-mode data lives under the application name,
    // so each file gets a name of its own and none reads another's profile.
    const QString file = qEnvironmentVariable("HEAP_QML_TEST_FILE");
    if(!file.isEmpty()) {
      QCoreApplication::setApplicationName(QCoreApplication::applicationName() + QLatin1Char('_') + file);
    }
    QStandardPaths::setTestModeEnabled(true);
    // Test mode isolates files from production but leaves them around between
    // runs. Repeated note titles then become ambiguous and queued operations
    // from a previous run can change the next test's starting state.
    static const QTemporaryDir sandbox(QDir::tempPath() + QStringLiteral("/Tabless-quick-XXXXXX"));
    if(!sandbox.isValid()) {
      qFatal("Unable to create an isolated Qt Quick test profile");
    }
    heap::paths::setDataDir(sandbox.path());
    // The suite was written against the Vim keymap (a fresh profile would be
    // Classic, dogfood 2026-10-19); the Classic tests switch on their own.
    if(!qEnvironmentVariableIsSet("HEAP_TEST_KEYMAP")) {
      qputenv("HEAP_TEST_KEYMAP", "vim");
    }
    g_previousHandler = qInstallMessageHandler(collectScriptErrors);
    // The same AltGr rule main() installs, so key tests see it (SHELL-2).
    QCoreApplication::instance()->installEventFilter(new heap::platform::AltGrGuard(QCoreApplication::instance()));
    // And the app's wheel and middle-click scrolling (dogfood 2026-10-20).
    QCoreApplication::instance()->installEventFilter(ScrollFeel::instance());
    // The fonts main() registers, so the views are measured in the faces the
    // app really draws with, on every CI runner alike.
    heap::platform::registerBundledFonts();
    heap::platform::useBundledUiFontByDefault();
    // HEAP_FRAME_LOG works here too, for scripted jank scenarios (APP-203).
    heap::frame::installFromEnvironment();
  }

  void qmlEngineAvailable(QQmlEngine* engine) {
    engine->rootContext()->setContextProperty(QStringLiteral("KeyTest"), new KeyTest(engine));
    // While a case runs Qt Test installs its own message handler. A broken
    // binding can otherwise appear only as a warning in the XML of a pass.
    connect(engine, &QQmlEngine::warnings, engine, [](const QList<QQmlError>& warnings) {
      for(const auto& warning : warnings) {
        checkBinding(warning.toString());
      }
    });
  }
};

int main(int argc, char** argv) {
  QTEST_SET_MAIN_SOURCE_PATH
  Setup setup;
  const int result = quick_test_main_with_setup(argc, argv, "heap_qml", QUICK_TEST_SOURCE_DIR, &setup);
  const QMutexLocker lock(&g_errorsMutex);
  if(g_scriptErrors.isEmpty()) {
    return result;
  }
  g_scriptErrors.removeDuplicates();
  std::cerr << '\n' << g_scriptErrors.size() << " script error(s) were logged during the QML tests:\n";
  for(const QString& error : std::as_const(g_scriptErrors)) {
    std::cerr << "  " << qUtf8Printable(error) << '\n';
  }
  return EXIT_FAILURE;
}

#include "quick_test_main.moc"
