#include "GlobalHotkey.h"

#include <QKeyCombination>
#include <QKeySequence>
#include <QStandardPaths>
#include <QtGlobal>

namespace heap::platform {

#if defined(Q_OS_WIN)
// Defined in GlobalHotkey_win.cpp — only compiled on Windows.
std::unique_ptr<GlobalHotkey> createWindowsHotkey(QObject* parent);
#elif defined(Q_OS_MAC)
// Defined in GlobalHotkey_mac.mm — only compiled on macOS.
std::unique_ptr<GlobalHotkey> createMacHotkey(QObject* parent);
#elif defined(Q_OS_LINUX)
// Defined in GlobalHotkey_linux.cpp: X11 or the Wayland portal, or null when
// the session has neither.
std::unique_ptr<GlobalHotkey> createLinuxHotkey(QObject* parent);
#endif

namespace {

// Fallback for platforms or sessions without a backend. Every
// registration fails, so AppController keeps the in-app QML shortcut as the
// only capture trigger.
class NullHotkey : public GlobalHotkey {
 public:
  using GlobalHotkey::GlobalHotkey;

  bool registerHotkey(int /*id*/, const QString& /*seq*/) override {
    return false;
  }

  void unregister(int /*id*/) override {
  }

  void unregisterAll() override {
  }

  QString backend() const override {
    return QStringLiteral("none");
  }
};

}  // namespace

std::unique_ptr<GlobalHotkey> GlobalHotkey::create(QObject* parent) {
  // AppController is also built by isolated UI tests. They must never own
  // the developer's desktop shortcuts, even with a real Windows message loop.
  if(QStandardPaths::isTestModeEnabled()) {
    return std::make_unique<NullHotkey>(parent);
  }
#if defined(Q_OS_WIN)
  return createWindowsHotkey(parent);
#elif defined(Q_OS_MAC)
  return createMacHotkey(parent);
#elif defined(Q_OS_LINUX)
  if(auto native = createLinuxHotkey(parent)) {
    return native;
  }
  return std::make_unique<NullHotkey>(parent);
#else
  return std::make_unique<NullHotkey>(parent);
#endif
}

bool decodeSequence(const QString& seq, int& key, int& mods) {
  const QKeySequence ks(seq.trimmed(), QKeySequence::PortableText);
  // Registering just the first stroke of a chord would swallow it in the
  // user's IDE or terminal. The full chord remains available in Tabless.
  if(ks.count() != 1) {
    return false;
  }
  const int combined = ks[0].toCombined();
  const int k = combined & ~Qt::KeyboardModifierMask;
  const int m = combined & Qt::KeyboardModifierMask;
  constexpr auto globalModifiers = Qt::ControlModifier | Qt::AltModifier | Qt::MetaModifier;
  constexpr int supported = int(globalModifiers | Qt::ShiftModifier);
  // The native adapters cannot distinguish e.g. keypad 1 from main-row 1.
  // Ordinary typing, including Shift+letter, must stay in the foreground app.
  if(k == 0 || k == Qt::Key_unknown || (m & ~supported) || (!(m & int(globalModifiers)) && (k < Qt::Key_F1 || k > Qt::Key_F24))) {
    return false;
  }
  key = k;
  mods = m;
  return true;
}

}  // namespace heap::platform
