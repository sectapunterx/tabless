#include "NotificationCenter.h"

#include "platform/BuildInfo.h"

#include <QAction>
#include <QApplication>
#include <QElapsedTimer>
#include <QFontMetrics>
#include <QGuiApplication>
#include <QIcon>
#include <QMenu>
#include <QStandardPaths>
#include <QStyleHints>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QVariantMap>

#include <optional>

namespace heap::notify {

namespace {

// The tray shows the glyph alone, in one colour (APP-280): the full app icon
// with its tile turns to mush at 16 px on a taskbar. macOS recolours a
// template image for the menu bar itself; elsewhere the glyph is white on a
// dark taskbar or panel and near-black on a light one.
QIcon trayIcon() {
#ifdef Q_OS_MACOS
  QIcon icon(QStringLiteral(":/brand/tabless/tabless-tray-template.svg"));
  icon.setIsMask(true);
#else
  // colorScheme() is Qt 6.5+; the clang-tidy job builds against the distro's
  // older Qt, where a dark panel is the safer guess.
#if QT_VERSION >= QT_VERSION_CHECK(6, 5, 0)
  const bool dark = QGuiApplication::styleHints()->colorScheme() != Qt::ColorScheme::Light;
#else
  const bool dark = true;
#endif
  QIcon icon(dark ? QStringLiteral(":/brand/tabless/tabless-tray-light.svg") : QStringLiteral(":/brand/tabless/tabless-tray-dark.svg"));
#endif
  return icon.isNull() ? QGuiApplication::windowIcon() : icon;
}

// Fallback backend: legacy QSystemTrayIcon::showMessage. No action buttons
// (the Shell_NotifyIcon balloon API does not support them). Clicking the
// message body translates to `activated(id)`.
class TrayBackend : public NotificationCenter {
  Q_OBJECT
 public:
  explicit TrayBackend(QObject* parent) : NotificationCenter(parent) {
    if(QStandardPaths::isTestModeEnabled() || !qobject_cast<QApplication*>(QCoreApplication::instance()) ||
       !QSystemTrayIcon::isSystemTrayAvailable()) {
      return;
    }
    m_tray = new QSystemTrayIcon(trayIcon(), this);
#if QT_VERSION >= QT_VERSION_CHECK(6, 5, 0) && !defined(Q_OS_MACOS)
    connect(QGuiApplication::styleHints(), &QStyleHints::colorSchemeChanged, this, [this]() {
      m_tray->setIcon(trayIcon());
    });
#endif
    m_tray->setToolTip(heap::build::productTitle());

    // Context menu so the app is controllable while running windowless (the
    // window hides to the tray on close). QMenu needs QtWidgets, which the app
    // already links. The backend owns the menu, not QSystemTrayIcon.
    // The items come from the app (setTrayMenu), refreshed
    // each time it opens so the timer and the next meeting are current.
    auto* menu = new QMenu();
    connect(menu, &QMenu::aboutToShow, this, [this]() {
      m_click.stop();
      m_opening = true;
      emit trayMenuAboutToShow();
      m_opening = false;
    });
    m_tray->setContextMenu(menu);
    m_menu = menu;
    setTrayMenu(QStringLiteral("Tabless"),
                {{QStringLiteral("open"), QStringLiteral("Open Tabless"), {}, true},
                 {},
                 {QStringLiteral("quit"), QStringLiteral("Quit"), {}, true}});

    m_tray->show();
    // Single left-click toggles the compact Companion mini-panel; double-click
    // restores the full window.
    m_click.setSingleShot(true);
    connect(&m_click, &QTimer::timeout, this, &NotificationCenter::companionRequested);
    connect(m_tray, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason reason) {
      if(reason == QSystemTrayIcon::Trigger) {
        // Some shells also send a final release after DoubleClick.
        if(!m_doubleClick.isValid() || m_doubleClick.elapsed() > 100) {
          m_click.start(QGuiApplication::styleHints()->mouseDoubleClickInterval());
        }
      } else if(reason == QSystemTrayIcon::DoubleClick) {
        m_click.stop();
        m_doubleClick.start();
        emit showWindowRequested();
      } else if(reason == QSystemTrayIcon::Context) {
        m_click.stop();
      }
    });
    connect(m_tray, &QSystemTrayIcon::messageClicked, this, [this]() {
      if(!m_lastId.isEmpty()) {
        emit activated(m_lastId);
      }
    });
  }

  ~TrayBackend() override {
    delete m_menu;
  }

  bool trayAvailable() const override {
    return m_tray && m_tray->isVisible() && QSystemTrayIcon::isSystemTrayAvailable();
  }

  void setTrayMenu(const QString& header, const QVector<TrayItem>& items) override {
    // Never move an action under a pointer on a timer tick. The next open
    // pulls a fresh snapshot through trayMenuAboutToShow.
    if(!m_menu || (!m_opening && m_menu->isVisible())) {
      return;
    }
    // The minute tick and the menu opening often give the same snapshot.
    // Compare action IDs too: two profiles can show identical labels.
    const QFontMetrics metrics = m_menu->fontMetrics();
    if(m_menuMetrics && *m_menuMetrics == metrics && m_menuHeader == header && m_menuItems == items) {
      return;
    }
    m_menuMetrics = metrics;
    m_menuHeader = header;
    m_menuItems = items;
    m_menu->clear();
    QAction* head = m_menu->addAction(header);
    head->setEnabled(false);
    const auto label = [&metrics](const QString& text, int em) {
      // Imported titles may contain tabs, line breaks and literal ampersands.
      // Only our own separator may enter QMenu's shortcut column.
      return metrics.elidedText(text.simplified(), Qt::ElideRight, metrics.height() * em).replace(QLatin1Char('&'), QStringLiteral("&&"));
    };
    for(const TrayItem& item : items) {
      if(item.id.isEmpty() && item.text.isEmpty()) {
        m_menu->addSeparator();
        continue;
      }
      // "text<Tab>hint": QMenu puts the hint in the key column on the right.
      QString title = label(item.text, 26);
      if(!item.hint.isEmpty()) {
        title += QLatin1Char('\t') + label(item.hint, 20);
      }
      QAction* a = m_menu->addAction(title);
      a->setEnabled(item.enabled);
      const QString id = item.id;
      // Opening the target or stopping a timer may immediately rebuild the
      // menu. Dispatch once Qt has finished processing the QAction.
      connect(
          a,
          &QAction::triggered,
          this,
          [this, id]() {
            if(id == QLatin1String("open")) {
              emit showWindowRequested();
            } else if(id == QLatin1String("quit")) {
              emit quitRequested();
            } else {
              emit trayItemTriggered(id);
            }
          },
          Qt::QueuedConnection);
    }
  }

  void setTrayToolTip(const QString& text) override {
    if(m_tray && m_tray->toolTip() != text) {
      m_tray->setToolTip(text);
    }
  }

  void post(const Notification& n) override {
    if(!m_tray) {
      return;
    }
    m_lastId = n.id;
    const int ms = n.durationSec > 0 ? n.durationSec * 1000 : 5000;
    m_tray->showMessage(n.title, n.body, QSystemTrayIcon::Information, ms);
  }

  void dismiss(const QString& id) override {
    // An expired balloon must never activate a dismissed reminder.
    if(m_lastId == id) {
      m_lastId.clear();
    }
  }

  bool supportsActions() const override {
    return false;
  }

 private:
  QTimer m_click;
  QElapsedTimer m_doubleClick;
  bool m_opening = false;
  QSystemTrayIcon* m_tray{};
  QMenu* m_menu{};
  std::optional<QFontMetrics> m_menuMetrics;
  QString m_menuHeader;
  QVector<TrayItem> m_menuItems;
  QString m_lastId;
};

}  // namespace

std::unique_ptr<NotificationCenter> createTrayFallback(QObject* parent) {
  return std::make_unique<TrayBackend>(parent);
}

}  // namespace heap::notify

#include "NotificationCenter_tray.moc"
