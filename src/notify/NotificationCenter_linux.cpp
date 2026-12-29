#include "NotificationCenter.h"

#include <QHash>
#include <QSet>
#include <QtDBus/QDBusConnection>
#include <QtDBus/QDBusMessage>
#include <QtDBus/QDBusPendingCallWatcher>
#include <QtDBus/QDBusPendingReply>

namespace heap::notify {

namespace {

// Native Freedesktop notifications backend. Speaks
// `org.freedesktop.Notifications` on the session bus. The Notify method
// supports an `actions` parameter (alternating id / label pairs); the daemon
// emits `ActionInvoked(uint id, string action_key)` when the user clicks
// one. We map the DBus-assigned numeric id back to our string id.
class LinuxDBusBackend : public NotificationCenter {
  Q_OBJECT
 public:
  explicit LinuxDBusBackend(QObject* parent) : NotificationCenter(parent) {
    auto bus = QDBusConnection::sessionBus();
    bus.connect(QStringLiteral("org.freedesktop.Notifications"),
                QStringLiteral("/org/freedesktop/Notifications"),
                QStringLiteral("org.freedesktop.Notifications"),
                QStringLiteral("ActionInvoked"),
                this,
                SLOT(onActionInvoked(uint, QString)));
    bus.connect(QStringLiteral("org.freedesktop.Notifications"),
                QStringLiteral("/org/freedesktop/Notifications"),
                QStringLiteral("org.freedesktop.Notifications"),
                QStringLiteral("NotificationClosed"),
                this,
                SLOT(onNotificationClosed(uint, uint)));
  }

  bool supportsActions() const override {
    return true;
  }

  void post(const Notification& n) override {
    if(m_pending.contains(n.id)) {
      // Replacements share a daemon ID. Dispatch in order and coalesce the
      // intermediate states while the desktop is busy (e.g. during resume).
      m_next.insert(n.id, n);
      return;
    }
    m_pending.insert(n.id);
    QStringList actions;
    // Add "default" so plain body-clicks invoke our `activated` signal.
    actions << QStringLiteral("default") << QStringLiteral("Open");
    for(const auto& a : n.actions) {
      actions << a.id << a.label;
    }
    QVariantMap hints;
    if(!n.category.isEmpty()) {
      hints[QStringLiteral("category")] = n.category;
    }
    // Suppress system bell for non-critical pings.
    hints[QStringLiteral("urgency")] = QVariant::fromValue(static_cast<uchar>(1));

    const uint replaceId = m_idMap.value(n.id, 0u);
    const QString iconPath = n.iconPath.isEmpty() ? QStringLiteral("dialog-information") : n.iconPath;
    const int expireMs = n.durationSec > 0 ? n.durationSec * 1000 : -1;

    auto request = message(QStringLiteral("Notify"));
    request << QStringLiteral("Tabless") << replaceId << iconPath << n.title << n.body << actions << hints << expireMs;
    auto* watcher = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(request, 5000), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, n](QDBusPendingCallWatcher* finished) {
      const QDBusPendingReply<uint> reply = *finished;
      finished->deleteLater();
      m_pending.remove(n.id);
      const bool cancelled = m_cancelled.remove(n.id);
      if(!reply.isError() && reply.value()) {
        const uint dbusId = reply.value();
        const uint old = m_idMap.take(n.id);
        m_dbusMap.remove(old);
        if(cancelled) {
          closeNotification(dbusId);
        } else {
          m_dbusMap.insert(dbusId, n.id);
          m_idMap.insert(n.id, dbusId);
        }
      } else if(!cancelled && !m_next.contains(n.id) && m_fallback) {
        m_fallback->post(n);
      }
      if(m_next.contains(n.id)) {
        post(m_next.take(n.id));
      }
    });
  }

  void dismiss(const QString& id) override {
    m_next.remove(id);
    if(m_pending.contains(id)) {
      m_cancelled.insert(id);
    }
    if(const uint dbusId = m_idMap.take(id)) {
      m_dbusMap.remove(dbusId);
      closeNotification(dbusId);
    }
    if(m_fallback) {
      m_fallback->dismiss(id);
    }
  }

 private slots:

  void onActionInvoked(uint dbusId, const QString& actionKey) {
    const QString ourId = m_dbusMap.value(dbusId);
    if(ourId.isEmpty()) {
      return;
    }
    if(actionKey == QStringLiteral("default")) {
      emit activated(ourId);
    } else {
      emit actionInvoked(ourId, actionKey);
    }
  }

  void onNotificationClosed(uint dbusId, uint /*reason*/) {
    const QString ourId = m_dbusMap.take(dbusId);
    if(ourId.isEmpty()) {
      return;
    }
    m_idMap.remove(ourId);
    emit dismissed(ourId);
  }

 private:
  static QDBusMessage message(const QString& method) {
    return QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.Notifications"),
                                          QStringLiteral("/org/freedesktop/Notifications"),
                                          QStringLiteral("org.freedesktop.Notifications"),
                                          method);
  }

  static void closeNotification(uint dbusId) {
    auto request = message(QStringLiteral("CloseNotification"));
    request << dbusId;
    QDBusConnection::sessionBus().send(request);
  }

  QSet<QString> m_pending;
  QSet<QString> m_cancelled;
  QHash<QString, Notification> m_next;
  QHash<uint, QString> m_dbusMap;  // dbusId → ourId
  QHash<QString, uint> m_idMap;    // ourId  → dbusId
};

}  // namespace

std::unique_ptr<NotificationCenter> createLinuxDBus(QObject* parent) {
  if(!QDBusConnection::sessionBus().isConnected()) {
    return nullptr;
  }
  // A connected bus does not imply a running notification daemon. A failed
  // asynchronous Notify call falls back to the desktop tray when available.
  return std::make_unique<LinuxDBusBackend>(parent);
}

}  // namespace heap::notify

#include "NotificationCenter_linux.moc"
