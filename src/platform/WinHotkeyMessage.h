#pragma once

#include <QByteArray>
#include <QHash>
#include <QtCore/qt_windows.h>

#include <optional>

namespace heap::platform::win {

// RegisterHotKey(nullptr, ...) posts WM_HOTKEY to the GUI thread. The id
// identifies the action, while the message also carries the actual chord.
inline constexpr int kHotkeyIdBase = 0xB33F;

inline constexpr quint32 messageChord(UINT vk, UINT modifiers) {
  // MOD_NOREPEAT controls registration only.
  return (vk << 16U) | (modifiers & (MOD_ALT | MOD_CONTROL | MOD_SHIFT | MOD_WIN));
}

inline std::optional<int> hotkeyActivation(const QByteArray& type, const MSG* msg, const QHash<int, quint32>& registered) {
  if((type != "windows_dispatcher_MSG" && type != "windows_generic_MSG") || msg == nullptr || msg->message != WM_HOTKEY ||
     msg->hwnd != nullptr || msg->wParam < kHotkeyIdBase || msg->wParam > 0xBFFF) {
    return std::nullopt;
  }
  const int id = static_cast<int>(msg->wParam) - kHotkeyIdBase;
  const auto it = registered.constFind(id);
  // A queued message may refer to a key the user has since reassigned.
  if(it == registered.constEnd() || it.value() != messageChord(HIWORD(msg->lParam), LOWORD(msg->lParam))) {
    return std::nullopt;
  }
  return id;
}

}  // namespace heap::platform::win
