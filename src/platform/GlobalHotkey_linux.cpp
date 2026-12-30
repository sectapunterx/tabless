// The Linux global hotkey (APP-171). Two backends, picked by the session:
//
//   X11      → xcb_grab_key on the root window, through the xcb connection Qt
//              already has open, and a native event filter for the key press.
//   Wayland  → the org.freedesktop.portal.GlobalShortcuts desktop portal over
//              D-Bus: Tabless asks for the binding, the desktop shows the user a
//              dialog to confirm (or change) it and reports each press.
//
// Wayland without the portal (or another session type) gets the no-op
// backend; Settings then says how to bind `tabless --capture` in the desktop's
// own keyboard settings instead.
#include "platform/GlobalHotkey.h"
#include "platform/X11Keys.h"

#include <QAbstractNativeEventFilter>
#include <QByteArray>
#include <QCoreApplication>
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusPendingCallWatcher>
#include <QGuiApplication>
#include <QHash>
#include <QList>
#include <QMetaType>
#include <QTimer>
#include <QUuid>
#include <QVariantMap>

#include <cstdlib>
#include <memory>
#include <utility>
#include <vector>

#if defined(HEAP_HAVE_XCB) && QT_CONFIG(xcb)
#define HEAP_X11_HOTKEY
#include <xcb/xcb.h>
#endif

namespace heap::platform {

namespace {

#ifdef HEAP_X11_HOTKEY

// What the X server hands back is malloc'ed and must be freed with free().
struct XcbFree {
  void operator()(void* p) const {
    std::free(p);  // NOLINT(cppcoreguidelines-no-malloc)
  }
};

template<typename T>
using XcbReply = std::unique_ptr<T, XcbFree>;

class X11Hotkey : public GlobalHotkey, public QAbstractNativeEventFilter {
 public:
  X11Hotkey(xcb_connection_t* connection, QObject* parent) : GlobalHotkey(parent), connection_(connection) {
    const xcb_setup_t* setup = xcb_get_setup(connection_);
    const xcb_screen_iterator_t screens = xcb_setup_roots_iterator(setup);
    root_ = screens.data != nullptr ? screens.data->root : 0;
    if(auto* app = QCoreApplication::instance()) {
      app->installNativeEventFilter(this);
    }
  }

  ~X11Hotkey() override {
    unregisterAll();
    if(auto* app = QCoreApplication::instance()) {
      app->removeNativeEventFilter(this);
    }
  }

  X11Hotkey(const X11Hotkey&) = delete;
  X11Hotkey& operator=(const X11Hotkey&) = delete;

  QString backend() const override {
    return QStringLiteral("x11");
  }

  bool registerHotkey(int id, const QString& seq) override {
    unregister(id);
    int key = 0;
    int mods = 0;
    x11::KeyGrab grab;
    if(root_ == 0 || !decodeSequence(seq, key, mods) || !x11::toKeyGrab(key, mods, grab)) {
      return false;
    }
    const std::uint8_t keycode = keycodeFor(grab.keysym);
    if(keycode == 0) {
      return false;
    }
    // Every lock-key state, or the hotkey dies with Num Lock on. The grab is
    // checked: another program holding the combination is a BadAccess, and
    // then the in-app shortcut stays the only way in.
    const QList<std::uint16_t> variants = x11::lockVariants(grab.mods);
    bool ok = true;
    for(const std::uint16_t m : variants) {
      const xcb_void_cookie_t cookie = xcb_grab_key_checked(connection_, 1, root_, m, keycode, XCB_GRAB_MODE_ASYNC, XCB_GRAB_MODE_ASYNC);
      const XcbReply<xcb_generic_error_t> error(xcb_request_check(connection_, cookie));
      if(error) {
        ok = false;
      }
    }
    if(!ok) {
      for(const std::uint16_t m : variants) {
        xcb_ungrab_key(connection_, keycode, root_, m);
      }
      xcb_flush(connection_);
      return false;
    }
    xcb_flush(connection_);
    grabs_.insert(id, Grab{keycode, grab.mods});
    return true;
  }

  bool isRegistered(int id) const override {
    return grabs_.contains(id);
  }

  void unregister(int id) override {
    const auto it = grabs_.constFind(id);
    if(it == grabs_.constEnd()) {
      return;
    }
    ungrab(*it);
    grabs_.erase(it);
    xcb_flush(connection_);
  }

  void unregisterAll() override {
    for(const Grab& g : std::as_const(grabs_)) {
      ungrab(g);
    }
    grabs_.clear();
    xcb_flush(connection_);
  }

  bool nativeEventFilter(const QByteArray& event_type, void* message, qintptr* /*result*/) override {
    if(event_type != "xcb_generic_event_t" || message == nullptr) {
      return false;
    }
    const auto* event = static_cast<const xcb_generic_event_t*>(message);
    constexpr std::uint8_t kSendEventBit = 0x80;
    if((event->response_type & static_cast<std::uint8_t>(~kSendEventBit)) != XCB_KEY_PRESS) {
      return false;
    }
    const auto* press = reinterpret_cast<const xcb_key_press_event_t*>(event);
    const std::uint16_t mods = x11::significantMods(press->state);
    for(auto it = grabs_.constBegin(); it != grabs_.constEnd(); ++it) {
      if(it->keycode == press->detail && it->mods == mods) {
        emit activated(it.key());
        return true;
      }
    }
    return false;
  }

 private:
  struct Grab {
    std::uint8_t keycode = 0;
    std::uint16_t mods = 0;
  };

  void ungrab(const Grab& g) const {
    for(const std::uint16_t m : x11::lockVariants(g.mods)) {
      xcb_ungrab_key(connection_, g.keycode, root_, m);
    }
  }

  // The keycode that types `keysym` on the keyboard as it is mapped now.
  std::uint8_t keycodeFor(std::uint32_t keysym) const {
    const xcb_setup_t* setup = xcb_get_setup(connection_);
    const int min = setup->min_keycode;
    const int count = setup->max_keycode - setup->min_keycode + 1;
    const xcb_get_keyboard_mapping_cookie_t cookie =
        xcb_get_keyboard_mapping(connection_, setup->min_keycode, static_cast<std::uint8_t>(count));
    const XcbReply<xcb_get_keyboard_mapping_reply_t> reply(xcb_get_keyboard_mapping_reply(connection_, cookie, nullptr));
    if(!reply) {
      return 0;
    }
    const xcb_keysym_t* syms = xcb_get_keyboard_mapping_keysyms(reply.get());
    const int length = xcb_get_keyboard_mapping_keysyms_length(reply.get());
    const std::vector<std::uint32_t> table(syms, syms + length);
    return x11::keycodeFor(table, reply->keysyms_per_keycode, min, keysym);
  }

  xcb_connection_t* connection_ = nullptr;
  xcb_window_t root_ = 0;
  QHash<int, Grab> grabs_;
};

xcb_connection_t* x11Connection() {
  auto* app = qobject_cast<QGuiApplication*>(QCoreApplication::instance());
  if(app == nullptr || QGuiApplication::platformName() != QLatin1String("xcb")) {
    return nullptr;
  }
  auto* x11 = app->nativeInterface<QNativeInterface::QX11Application>();
  return x11 != nullptr ? x11->connection() : nullptr;
}

#endif  // HEAP_X11_HOTKEY

// ── Wayland: the GlobalShortcuts desktop portal ─────────────────────────

constexpr QLatin1String kPortalService("org.freedesktop.portal.Desktop");
constexpr QLatin1String kPortalPath("/org/freedesktop/portal/desktop");
constexpr QLatin1String kShortcutsInterface("org.freedesktop.portal.GlobalShortcuts");
constexpr QLatin1String kRequestInterface("org.freedesktop.portal.Request");

}  // namespace

// One entry of BindShortcuts' a(sa{sv}).
struct PortalShortcut {
  QString id;
  QVariantMap properties;
};

QDBusArgument& operator<<(QDBusArgument& arg, const PortalShortcut& s) {
  arg.beginStructure();
  arg << s.id << s.properties;
  arg.endStructure();
  return arg;
}

const QDBusArgument& operator>>(const QDBusArgument& arg, PortalShortcut& s) {
  arg.beginStructure();
  arg >> s.id >> s.properties;
  arg.endStructure();
  return arg;  // NOLINT(bugprone-return-const-ref-from-parameter): QtDBus streaming shape
}

}  // namespace heap::platform

Q_DECLARE_METATYPE(heap::platform::PortalShortcut)

namespace heap::platform {

// The portal is asynchronous: CreateSession answers through a Request
// object's Response signal, and the desktop asks the user before it binds
// anything. registerHotkey() therefore records what is wanted and (re)binds
// the whole set once the session exists; a press arrives as Activated.
class PortalHotkey : public GlobalHotkey {
  Q_OBJECT
 public:
  explicit PortalHotkey(QObject* parent) : GlobalHotkey(parent) {
    qDBusRegisterMetaType<PortalShortcut>();
    qDBusRegisterMetaType<QList<PortalShortcut>>();
    QDBusConnection::sessionBus().connect(kPortalService,
                                          kPortalPath,
                                          kShortcutsInterface,
                                          QStringLiteral("Activated"),
                                          this,
                                          SLOT(onActivated(QDBusObjectPath, QString, qulonglong, QVariantMap)));
    // Let the window and in-app shortcuts come up while the compositor replies.
    QDBusMessage get = QDBusMessage::createMethodCall(
        kPortalService, kPortalPath, QStringLiteral("org.freedesktop.DBus.Properties"), QStringLiteral("Get"));
    get << QString(kShortcutsInterface) << QStringLiteral("version");
    auto* probe = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(get, 1500), this);
    connect(probe, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher* reply) {
      available_ = !reply->isError();
      probing_ = false;
      reply->deleteLater();
      if(available_) {
        scheduleBind();
      } else {
        emit backendChanged();
      }
    });
  }

  QString backend() const override {
    return probing_ || (available_ && !declined_) ? QStringLiteral("portal") : QStringLiteral("none");
  }

  bool registerHotkey(int id, const QString& seq) override {
    int key = 0;
    int mods = 0;
    const QString trigger = decodeSequence(seq, key, mods) ? x11::portalTrigger(key, mods) : QString();
    if(trigger.isEmpty() || (!probing_ && !available_)) {
      unregister(id);
      return false;
    }
    if(wanted_.value(id) != trigger) {
      wanted_.insert(id, trigger);
      scheduleBind();
    }
    return true;
  }

  void unregister(int id) override {
    if(wanted_.remove(id)) {
      scheduleBind();
    }
  }

  void unregisterAll() override {
    wanted_.clear();
    scheduleBind();
  }

 private slots:

  void onSessionResponse(uint response, const QVariantMap& results) {
    creating_ = false;
    disconnectResponse(sessionRequest_, SLOT(onSessionResponse(uint, QVariantMap)));
    if(response != 0) {
      setDeclined(true);
      return;  // the user or the desktop said no; the in-app shortcut remains
    }
    const QVariant handle = results.value(QStringLiteral("session_handle"));
    session_ = handle.canConvert<QDBusObjectPath>() && handle.metaType() == QMetaType::fromType<QDBusObjectPath>()
                   ? handle.value<QDBusObjectPath>().path()
                   : handle.toString();
    if(wanted_.isEmpty()) {
      closeSession();
    } else if(!session_.isEmpty()) {
      bind();
    } else {
      setDeclined(true);
    }
  }

  void onBindResponse(uint response, const QVariantMap& /*results*/) {
    disconnectResponse(bindRequest_, SLOT(onBindResponse(uint, QVariantMap)));
    setDeclined(response != 0);
  }

  void onActivated(const QDBusObjectPath& session, const QString& shortcut_id, qulonglong /*timestamp*/, const QVariantMap& /*options*/) {
    if(session.path() != session_) {
      return;
    }
    // A portal may still deliver an earlier binding during an upgrade.
    const QString prefix = shortcut_id.startsWith(QLatin1String("heap-")) ? QStringLiteral("heap-") : QStringLiteral("tabless-");
    if(!shortcut_id.startsWith(prefix)) {
      return;
    }
    bool ok = false;
    const int id = shortcut_id.mid(prefix.size()).toInt(&ok);
    if(ok && wanted_.contains(id) && wanted_.value(id) == submitted_.value(id)) {
      emit activated(id);
    }
  }

 private:
  // The object path a Request for `token` will have, so its Response can be
  // subscribed to before the call that creates it (no race).
  static QString requestPath(const QString& token) {
    QString sender = QDBusConnection::sessionBus().baseService();
    sender.remove(0, 1);  // the leading ':'
    sender.replace(QLatin1Char('.'), QLatin1Char('_'));
    return QStringLiteral("/org/freedesktop/portal/desktop/request/%1/%2").arg(sender, token);
  }

  static QString newToken() {
    return QStringLiteral("heap_") + QUuid::createUuid().toString(QUuid::Id128);
  }

  void setDeclined(bool declined) {
    if(declined_ != declined) {
      declined_ = declined;
      emit backendChanged();
    }
  }

  void disconnectResponse(QString& path, const char* slot) {
    if(!path.isEmpty()) {
      QDBusConnection::sessionBus().disconnect(kPortalService, path, kRequestInterface, QStringLiteral("Response"), this, slot);
      path.clear();
    }
  }

  // A settings change presents every action again. Coalesce them so that the
  // desktop receives one complete list, without re-prompting for unrelated keys.
  void scheduleBind() {
    if(!available_ || queued_ || creating_) {
      return;
    }
    queued_ = true;
    QTimer::singleShot(0, this, [this] {
      queued_ = false;
      if(wanted_ != submitted_) {
        closeSession();
        if(!wanted_.isEmpty()) {
          createSession();
        }
      }
    });
  }

  void closeSession() {
    disconnectResponse(bindRequest_, SLOT(onBindResponse(uint, QVariantMap)));
    // A portal binding belongs to the entire session. Release the old grab
    // even when the last action has just been disabled.
    if(!session_.isEmpty()) {
      const auto close = QDBusMessage::createMethodCall(
          kPortalService, session_, QStringLiteral("org.freedesktop.portal.Session"), QStringLiteral("Close"));
      QDBusConnection::sessionBus().asyncCall(close);
      session_.clear();
    }
    submitted_.clear();
  }

  void createSession() {
    creating_ = true;
    const QString token = newToken();
    sessionRequest_ = requestPath(token);
    QDBusConnection::sessionBus().connect(
        kPortalService, sessionRequest_, kRequestInterface, QStringLiteral("Response"), this, SLOT(onSessionResponse(uint, QVariantMap)));
    QDBusMessage call = QDBusMessage::createMethodCall(kPortalService, kPortalPath, kShortcutsInterface, QStringLiteral("CreateSession"));
    const QVariantMap options{{QStringLiteral("handle_token"), token}, {QStringLiteral("session_handle_token"), newToken()}};
    call << options;
    auto* pending = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(call), this);
    connect(pending, &QDBusPendingCallWatcher::finished, this, [this](QDBusPendingCallWatcher* reply) {
      if(reply->isError()) {
        creating_ = false;
        disconnectResponse(sessionRequest_, SLOT(onSessionResponse(uint, QVariantMap)));
        setDeclined(true);
      }
      reply->deleteLater();
    });
  }

  void bind() {
    submitted_ = wanted_;
    QList<PortalShortcut> shortcuts;
    for(auto it = wanted_.constBegin(); it != wanted_.constEnd(); ++it) {
      shortcuts.append(PortalShortcut{.id = QStringLiteral("tabless-%1").arg(it.key()),
                                      .properties = QVariantMap{{QStringLiteral("description"), description(it.key())},
                                                                {QStringLiteral("preferred_trigger"), it.value()}}});
    }
    QDBusMessage call = QDBusMessage::createMethodCall(kPortalService, kPortalPath, kShortcutsInterface, QStringLiteral("BindShortcuts"));
    const QString token = newToken();
    bindRequest_ = requestPath(token);
    QDBusConnection::sessionBus().connect(
        kPortalService, bindRequest_, kRequestInterface, QStringLiteral("Response"), this, SLOT(onBindResponse(uint, QVariantMap)));
    call << QVariant::fromValue(QDBusObjectPath(session_)) << QVariant::fromValue(shortcuts) << QString()
         << QVariantMap{{QStringLiteral("handle_token"), token}};
    auto* pending = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(call), this);
    connect(pending, &QDBusPendingCallWatcher::finished, this, [this, path = bindRequest_](QDBusPendingCallWatcher* reply) {
      if(reply->isError() && bindRequest_ == path) {
        disconnectResponse(bindRequest_, SLOT(onBindResponse(uint, QVariantMap)));
        setDeclined(true);
      }
      reply->deleteLater();
    });
  }

  QHash<int, QString> wanted_;  // id -> preferred trigger
  QHash<int, QString> submitted_;
  QString session_;
  QString sessionRequest_;
  QString bindRequest_;
  bool declined_ = false;
  bool probing_ = true;
  bool available_ = false;
  bool queued_ = false;
  bool creating_ = false;
};

std::unique_ptr<GlobalHotkey> createLinuxHotkey(QObject* parent) {
  if(!qobject_cast<QGuiApplication*>(QCoreApplication::instance())) {
    return nullptr;
  }
#ifdef HEAP_X11_HOTKEY
  if(xcb_connection_t* connection = x11Connection()) {
    return std::make_unique<X11Hotkey>(connection, parent);
  }
#endif
  if(QGuiApplication::platformName().startsWith(QLatin1String("wayland")) && QDBusConnection::sessionBus().isConnected()) {
    return std::make_unique<PortalHotkey>(parent);
  }
  return nullptr;
}

}  // namespace heap::platform

#include "GlobalHotkey_linux.moc"
