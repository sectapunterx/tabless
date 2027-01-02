#pragma once

#include <QCryptographicHash>
#include <QDateTime>
#include <QObject>
#include <QString>
#include <QVector>

#include <memory>
#include <utility>

namespace heap::notify {

// ── Routing helpers ─────────────────────────────────────────────────
// Pack/unpack a `<kind>:<taskId>` notification id. Defined here so they
// can be unit-tested without pulling in QtDBus / QtGui.
//   routingId("deadline", "LTE-2398")  → "deadline:LTE-2398"
//   routingId("",         "LTE-2398")  → "task:LTE-2398"  (sane fallback)
//   parseRoutingId("deadline:LTE-2398") → {"deadline", "LTE-2398"}
//   parseRoutingId("no-colon")          → {"", ""}        (malformed)
inline QString routingId(const QString& kind, const QString& taskId) {
  return (kind.isEmpty() ? QStringLiteral("task") : kind) + QChar(':') + taskId;
}

inline std::pair<QString, QString> parseRoutingId(const QString& id) {
  const int sep = id.indexOf(QChar(':'));
  if(sep <= 0 || sep == id.size() - 1) {
    return {{}, {}};
  }
  return {id.left(sep), id.mid(sep + 1)};
}

// The task half of a task reminder's id names the profile too (PRES-2): a task
// id is unique only inside its profile, and "deadline:TASK-3" alone made Done
// act on whichever profile had a TASK-3 first, the active one.
//   taskRef("work", "TASK-3")    → "work/TASK-3"  (so "deadline:work/TASK-3")
//   parseTaskRef("work/TASK-3")  → {"work", "TASK-3"}
//   parseTaskRef("TASK-3")       → {"", "TASK-3"}  (a toast or snooze from before)
// A slash cannot be in a new task id; a profile id that has one is left out
// rather than misread.
inline QString taskRef(const QString& profileId, const QString& taskId) {
  if(profileId.isEmpty() || profileId.contains(QChar('/'))) {
    return taskId;
  }
  return profileId + QChar('/') + taskId;
}

inline std::pair<QString, QString> parseTaskRef(const QString& ref) {
  const int sep = ref.indexOf(QChar('/'));
  if(sep <= 0 || sep == ref.size() - 1) {
    return {{}, ref};
  }
  return {ref.left(sep), ref.mid(sep + 1)};
}

// New task notifications name one occurrence. Slashes are excluded
// from task keys. Older refs without this suffix still open normally.
inline QString occurrenceRef(const QString& profile, const QString& id, const QDateTime& when) {
  return taskRef(profile, id) + QStringLiteral("/@") + QString::number(when.toMSecsSinceEpoch());
}

inline std::pair<QString, QString> splitOccurrence(const QString& ref) {
  const auto pos = ref.lastIndexOf(QStringLiteral("/@"));
  return pos <= 0 ? std::make_pair(ref, QString()) : std::make_pair(ref.left(pos), ref.mid(pos + 2));
}

// A meeting id can include slashes, email addresses and imported UIDs.
// Keep it as the unparsed tail. Neither a URL nor its query belongs in a
// native notification action, but a replaced link requires a new decision.
struct MeetingTarget {
  QString id;
  QDate sourceDay;
  QDateTime start;
  QString linkTag;
};

inline QString meetingLinkTag(const QString& url) {
  return QString::fromLatin1(QCryptographicHash::hash(url.toUtf8(), QCryptographicHash::Sha256).toHex().left(24));
}

inline QString meetingRef(const QString& id, const QDate& sourceDay, const QDateTime& start, const QString& joinUrl) {
  return QStringLiteral("occ2/") + sourceDay.toString(Qt::ISODate) + "/" + QString::number(start.toMSecsSinceEpoch()) + "/" +
         meetingLinkTag(joinUrl) + "/" + id;
}

inline MeetingTarget parseMeetingRef(const QString& ref) {
  if(!ref.startsWith("occ2/")) {
    return {ref, {}, {}, {}};
  }
  const auto day = QDate::fromString(ref.section('/', 1, 1), Qt::ISODate);
  bool ok = false;
  const auto instant = ref.section('/', 2, 2).toLongLong(&ok);
  const auto tag = ref.section('/', 3, 3);
  const auto id = ref.section('/', 4);
  if(!day.isValid() || !ok || tag.isEmpty() || id.isEmpty()) {
    return {};
  }
  return {id, day, QDateTime::fromMSecsSinceEpoch(instant), tag};
}

struct NotificationAction {
  QString id;     // stable identifier — "snooze1h" / "done" / "open"
  QString label;  // user-visible button text
};

struct Notification {
  QString id;  // re-use to update / dismiss the toast
  QString title;
  QString body;
  QString iconPath;  // resource path or absolute fs path
  QVector<NotificationAction> actions;
  QString category;     // "deadline" | "standup" | "git" …
  int durationSec = 0;  // 0 = OS default
};

// OS-native notification surface. Created via `create(parent)` which picks
// the best available backend:
//   Linux  → org.freedesktop.Notifications (DBus). Supports action buttons.
//   Windows → WinRT toasts with buttons through the MinGW-w64 ABI headers
//             (NotificationCenter_win.cpp); clicks come back as heap://notify
//             URIs (protocol activation) and reach handleActivationUri().
//   macOS  → UNUserNotificationCenter with a category of buttons
//             (NotificationCenter_mac.mm); needs a real .app bundle.
// Where a status area exists the desktop backends keep its menu available.
// Qt test mode never registers an icon or contacts a notification daemon.
class NotificationCenter : public QObject {
  Q_OBJECT
 public:
  static std::unique_ptr<NotificationCenter> create(QObject* parent);
  // Off: create() keeps to the tray even where a native backend exists.
  // `heap --smoke` turns it off, so a health check registers nothing with
  // the OS (Qt's test mode does the same for the test suites).
  static void setNativeAllowed(bool allowed);
  ~NotificationCenter() override = default;

  virtual void post(const Notification& n) = 0;
  virtual void dismiss(const QString& id) = 0;
  // True when the backend actually renders action buttons. Callers may
  // skip producing actions when this is false to avoid misleading toasts.
  virtual bool supportsActions() const = 0;

  // A heap://notify URI a click came back with (Windows protocol activation,
  // forwarded by the launch the shell started). Emits activated() or
  // actionInvoked() and returns true; false for anything else.
  bool handleActivationUri(const QString& uri);

  // The tray icon's menu and tooltip (N-Menus-Other "Меню в трее", R3-103,
  // R3-027). Built by the app; only the tray backend shows them. An item
  // with an empty id is a separator; a disabled one is a line of facts.
  struct TrayItem {
    QString id;
    QString text;
    QString hint;  // right column: the key, or the timer
    bool enabled = true;

    bool operator==(const TrayItem&) const = default;
  };

  virtual bool trayAvailable() const {
    return m_fallback && m_fallback->trayAvailable();
  }

  virtual void setTrayMenu(const QString& header, const QVector<TrayItem>& items) {
    if(m_fallback) {
      m_fallback->setTrayMenu(header, items);
    }
  }

  virtual void setTrayToolTip(const QString& text) {
    if(m_fallback) {
      m_fallback->setTrayToolTip(text);
    }
  }

 signals:
  void actionInvoked(const QString& notificationId, const QString& actionId);
  void dismissed(const QString& notificationId);
  // Emitted when the user clicks the toast body (default activation).
  void activated(const QString& notificationId);
  // Tray-icon presence signals (only the tray backend emits these). The app
  // uses them to run windowless: restore the window on a tray click / "Show",
  // and exit for real on "Quit". Backends without a tray never emit them.
  void showWindowRequested();
  void companionRequested();
  void quitRequested();
  // The tray menu is about to open (refresh it now), or one of the app's own
  // items in it was picked.
  void trayMenuAboutToShow();
  void trayItemTriggered(const QString& id);

 protected:
  using QObject::QObject;

  // Native notification delivery does not replace the status-area controls.
  void attachTray(std::unique_ptr<NotificationCenter> fallback);
  std::unique_ptr<NotificationCenter> m_fallback;
};

}  // namespace heap::notify
