#pragma once

#include <QHash>
#include <QObject>
#include <QString>

#include <memory>

namespace heap::platform {

// System-wide (global) hotkey manager. Fires `activated(id)` even when the
// Tabless window is not focused — this is what powers quick capture from anywhere.
// Several combinations can be registered at once, each under a caller-chosen
// integer `id` (e.g. one for quick-capture-task, one for quick-capture-note).
//
// Backends:
//   Windows → RegisterHotKey + a QAbstractNativeEventFilter that watches for
//             WM_HOTKEY on the GUI thread.
//   macOS   → Carbon RegisterEventHotKey.
//   Linux   → xcb_grab_key on X11, the GlobalShortcuts desktop portal on
//             Wayland (APP-171).
//   Others  → create() returns a no-op instance whose registerHotkey() always
//             returns false, so callers transparently fall back to the in-app
//             QML Shortcut (which only works while the window is focused).
class GlobalHotkey : public QObject {
  Q_OBJECT
 public:
  static std::unique_ptr<GlobalHotkey> create(QObject* parent = nullptr);
  ~GlobalHotkey() override = default;

  // Human-readable action from the same catalogue as Settings. The desktop
  // portal shows it when asking which of the requested shortcuts to grant.
  void setDescription(int id, const QString& label) {
    descriptions_.insert(id, label);
  }

  // Advertise a key outside the window only when the exact binding is known
  // to have succeeded. A portal may decline or choose another trigger.
  virtual bool isRegistered(int /*id*/) const {
    return false;
  }

  // Register `seq` (QKeySequence portable text, e.g. "Ctrl+Shift+Space") under
  // `id`. Re-registering the same `id` replaces its previous combination.
  // Returns false when the platform is unsupported, the sequence is
  // unparseable, or the OS refused the combination (already owned elsewhere).
  virtual bool registerHotkey(int id, const QString& seq) = 0;
  // Release the combination bound to `id` (no-op if `id` is not registered).
  virtual void unregister(int id) = 0;
  // Release every registered combination.
  virtual void unregisterAll() = 0;

  // Which backend this is: "native" (Windows, macOS), "x11", "portal", or
  // "none" when there is no way to listen system-wide — Settings then says
  // how to bind `tabless --capture` in the desktop's own keyboard settings.
  virtual QString backend() const {
    return QStringLiteral("native");
  }

 signals:
  // Emitted with the `id` the fired combination was registered under.
  void activated(int id);
  // The Wayland portal is probed asynchronously during startup.
  void backendChanged();

 protected:
  using QObject::QObject;

  QString description(int id) const {
    const QString label = descriptions_.value(id);
    return label.isEmpty() ? QStringLiteral("Tabless") : QStringLiteral("Tabless · %1").arg(label);
  }

 private:
  QHash<int, QString> descriptions_;
};

// Decode a QKeySequence portable string into a portable (Qt::Key, Qt::Keyboard-
// Modifiers) pair. Split out from the Windows backend so it can be unit-tested
// without pulling in <windows.h>. Reject in-app chords and ordinary typing.
//   "Ctrl+Shift+Space" → key=Qt::Key_Space, mods=Ctrl|Shift
bool decodeSequence(const QString& seq, int& key, int& mods);

}  // namespace heap::platform
