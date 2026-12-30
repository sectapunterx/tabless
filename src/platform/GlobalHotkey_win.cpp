#include "GlobalHotkey.h"
#include "WinHotkeyMessage.h"

#include <QAbstractNativeEventFilter>
#include <QByteArray>
#include <QCoreApplication>
#include <QHash>

namespace heap::platform {

namespace {

using win::kHotkeyIdBase;

UINT toWinMods(int qtMods) {
  UINT m = 0;
  if(qtMods & Qt::ControlModifier) {
    m |= MOD_CONTROL;
  }
  if(qtMods & Qt::ShiftModifier) {
    m |= MOD_SHIFT;
  }
  if(qtMods & Qt::AltModifier) {
    m |= MOD_ALT;
  }
  if(qtMods & Qt::MetaModifier) {
    m |= MOD_WIN;
  }
  // Don't auto-repeat while the keys are held — one press, one capture window.
  m |= MOD_NOREPEAT;
  return m;
}

// Map a Qt::Key to a Win32 virtual-key code. Covers the keys that make sense as
// a capture hotkey; returns 0 for anything unmapped so registration fails
// cleanly rather than binding the wrong key.
UINT toVk(int qtKey) {
  if(qtKey >= Qt::Key_A && qtKey <= Qt::Key_Z) {
    return static_cast<UINT>('A' + (qtKey - Qt::Key_A));
  }
  if(qtKey >= Qt::Key_0 && qtKey <= Qt::Key_9) {
    return static_cast<UINT>('0' + (qtKey - Qt::Key_0));
  }
  if(qtKey >= Qt::Key_F1 && qtKey <= Qt::Key_F24) {
    return static_cast<UINT>(VK_F1 + (qtKey - Qt::Key_F1));
  }
  switch(qtKey) {
    case Qt::Key_Space:
      return VK_SPACE;
    case Qt::Key_Return:
    case Qt::Key_Enter:
      return VK_RETURN;
    case Qt::Key_Tab:
      return VK_TAB;
    case Qt::Key_Backslash:
      return VK_OEM_5;
    case Qt::Key_Period:
      return VK_OEM_PERIOD;
    case Qt::Key_Comma:
      return VK_OEM_COMMA;
    case Qt::Key_Slash:
      return VK_OEM_2;
    default:
      return 0;
  }
}

class WinHotkey : public GlobalHotkey, public QAbstractNativeEventFilter {
 public:
  explicit WinHotkey(QObject* parent) : GlobalHotkey(parent) {
    if(auto* app = QCoreApplication::instance()) {
      app->installNativeEventFilter(this);
    }
  }

  ~WinHotkey() override {
    unregisterAll();
    if(auto* app = QCoreApplication::instance()) {
      app->removeNativeEventFilter(this);
    }
  }

  bool registerHotkey(int id, const QString& seq) override {
    unregister(id);
    int key = 0;
    int mods = 0;
    if(!decodeSequence(seq, key, mods)) {
      return false;
    }
    const UINT vk = toVk(key);
    if(vk == 0) {
      return false;
    }
    const UINT modifiers = toWinMods(mods);
    if(!::RegisterHotKey(nullptr, kHotkeyIdBase + id, modifiers, vk)) {
      return false;
    }
    m_registered.insert(id, win::messageChord(vk, modifiers));
    return true;
  }

  bool isRegistered(int id) const override {
    return m_registered.contains(id);
  }

  void unregister(int id) override {
    if(m_registered.remove(id)) {
      ::UnregisterHotKey(nullptr, kHotkeyIdBase + id);
    }
  }

  void unregisterAll() override {
    for(auto it = m_registered.cbegin(); it != m_registered.cend(); ++it) {
      ::UnregisterHotKey(nullptr, kHotkeyIdBase + it.key());
    }
    m_registered.clear();
  }

  bool nativeEventFilter(const QByteArray& eventType, void* message, qintptr* /*result*/) override {
    const auto id = win::hotkeyActivation(eventType, static_cast<const MSG*>(message), m_registered);
    if(!id) {
      return false;
    }
    emit activated(*id);
    return true;
  }

 private:
  QHash<int, quint32> m_registered;
};

}  // namespace

std::unique_ptr<GlobalHotkey> createWindowsHotkey(QObject* parent) {
  return std::make_unique<WinHotkey>(parent);
}

}  // namespace heap::platform
