#include "NotificationCenter.h"

#include <QStandardPaths>
#include <QtGlobal>

namespace heap::notify {

// Forward declarations of platform-specific factories. Each lives in its own
// .cpp; the linker pulls only the one matching the current platform.
#if defined(Q_OS_LINUX)
std::unique_ptr<NotificationCenter> createLinuxDBus(QObject* parent);
#elif defined(Q_OS_WIN)
std::unique_ptr<NotificationCenter> createWindowsToast(QObject* parent);
#elif defined(Q_OS_MACOS)
std::unique_ptr<NotificationCenter> createMacNative(QObject* parent);
#endif
std::unique_ptr<NotificationCenter> createTrayFallback(QObject* parent);

namespace {
bool& nativeAllowed() {
  static bool allowed = true;
  return allowed;
}
}  // namespace

void NotificationCenter::setNativeAllowed(bool allowed) {
  nativeAllowed() = allowed;
}

void NotificationCenter::attachTray(std::unique_ptr<NotificationCenter> fallback) {
  m_fallback = std::move(fallback);
  connect(m_fallback.get(), &NotificationCenter::showWindowRequested, this, &NotificationCenter::showWindowRequested);
  connect(m_fallback.get(), &NotificationCenter::companionRequested, this, &NotificationCenter::companionRequested);
  connect(m_fallback.get(), &NotificationCenter::quitRequested, this, &NotificationCenter::quitRequested);
  connect(m_fallback.get(), &NotificationCenter::activated, this, &NotificationCenter::activated);
  connect(m_fallback.get(), &NotificationCenter::trayMenuAboutToShow, this, &NotificationCenter::trayMenuAboutToShow);
  connect(m_fallback.get(), &NotificationCenter::trayItemTriggered, this, &NotificationCenter::trayItemTriggered);
}

std::unique_ptr<NotificationCenter> NotificationCenter::create(QObject* parent) {
  std::unique_ptr<NotificationCenter> backend;
  // Do not register an application, prompt for permission or contact a
  // desktop notification daemon from a test or a headless client.
  if(nativeAllowed() && !QStandardPaths::isTestModeEnabled()) {
#if defined(Q_OS_LINUX)
    backend = createLinuxDBus(parent);
#elif defined(Q_OS_WIN)
    backend = createWindowsToast(parent);
#elif defined(Q_OS_MACOS)
    backend = createMacNative(parent);
#endif
  }
  if(!backend) {
    return createTrayFallback(parent);
  }
  backend->attachTray(createTrayFallback(backend.get()));
  return backend;
}

}  // namespace heap::notify
