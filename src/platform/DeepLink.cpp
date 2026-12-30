#include "platform/DeepLink.h"

#include <QEvent>
#include <QFileOpenEvent>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QUrl>
#include <QUrlQuery>

#include <utility>

#ifdef Q_OS_WIN
#include <QDir>
#include <QSettings>
#endif

namespace heap::platform {

namespace {

bool hasControlChars(const QString& s, bool allowNewlines) {
  for(const QChar ch : s) {
    const ushort u = ch.unicode();
    if(u == 0x7F) {
      return true;
    }
    if(u < 0x20) {
      if(allowNewlines && (u == '\n' || u == '\r' || u == '\t')) {
        continue;
      }
      return true;
    }
  }
  return false;
}

bool isSafeId(const QString& id) {
  if(id.isEmpty() || id == QLatin1String(".") || id.size() > kMaxDeepLinkIdLen) {
    return false;
  }
  if(hasControlChars(id, false)) {
    return false;
  }
  if(id.contains(QStringLiteral("..")) || id.contains(QLatin1Char('/')) || id.contains(QLatin1Char('\\'))) {
    return false;
  }
  // Allow task keys like APP-112, web#42, repo/sub#12 is disallowed above;
  // allow letters, digits, -, _, ., #, :, @.
  static const QRegularExpression rx(QStringLiteral(R"(^[\p{L}\p{N}\-_\.#:@]+$)"));
  return rx.match(id).hasMatch();
}

}  // namespace

std::optional<DeepLink> parseDeepLink(const QString& rawUri) {
  const QString trimmed = rawUri.trimmed();
  // The text limit applies after decoding. A single UTF-16 code unit can
  // occupy nine ASCII characters when percent-encoded as UTF-8.
  constexpr auto maxEncodedLength = 9 * kMaxDeepLinkTargetLen + 128;
  if(trimmed.isEmpty() || trimmed.size() > maxEncodedLength) {
    return std::nullopt;
  }
  const QUrl url(trimmed, QUrl::StrictMode);
  if(!url.isValid() || !url.userInfo().isEmpty() || url.port() != -1) {
    return std::nullopt;
  }
  const QString scheme = url.scheme().toLower();
  if(scheme != QLatin1String("tabless") && scheme != QLatin1String("heap")) {
    return std::nullopt;
  }
  const QString host = url.host().toLower();
  // Notification clicks belong to NotificationCenter::handleActivationUri.
  if(host == QLatin1String("notify")) {
    return std::nullopt;
  }

  // Extract first path segment (strip leading slash).
  QString path = url.path(QUrl::FullyDecoded);
  while(path.startsWith(QLatin1Char('/'))) {
    path.remove(0, 1);
  }
  while(path.endsWith(QLatin1Char('/'))) {
    path.chop(1);
  }

  QString profile;
  QString section;
  int line = -1;
  if(host == QLatin1String("task") || host == QLatin1String("note") || host == QLatin1String("doc")) {
    const auto items = QUrlQuery(url).queryItems(QUrl::FullyDecoded);
    for(const auto& [key, value] : items) {
      if(key == QLatin1String("profile") && profile.isEmpty() && isSafeId(value)) {
        profile = value;
      } else if(key == QLatin1String("section") && section.isEmpty() && host == QLatin1String("task") &&
                (value == QLatin1String("description") || value == QLatin1String("localNotes"))) {
        section = value;
      } else if(key == QLatin1String("line") && line < 0) {
        static const QRegularExpression number(QStringLiteral("^[1-9][0-9]{0,8}\\z"));
        if(!number.match(value).hasMatch()) {
          return std::nullopt;
        }
        line = value.toInt() - 1;
      } else {
        return std::nullopt;
      }
    }
  }
  if(host == QLatin1String("task")) {
    // Support `#42` fragment when unencoded (e.g. tabless://task/web#42 -> path "web", fragment "42").
    QString id = path;
    if(url.hasFragment()) {
      id += QLatin1Char('#') + url.fragment(QUrl::FullyDecoded);
    }
    if(id.size() > kMaxDeepLinkIdLen || (line >= 0) != !section.isEmpty()) {
      return std::nullopt;
    }
    for(const auto& part : id.split(QLatin1Char('/'))) {
      if(!isSafeId(part)) {
        return std::nullopt;
      }
    }
    return DeepLink{DeepLink::Kind::Task, id, profile, line, section};
  }

  if(host == QLatin1String("note") || host == QLatin1String("doc")) {
    if(!isSafeId(path) || url.hasFragment()) {
      return std::nullopt;
    }
    return DeepLink{host == QLatin1String("note") ? DeepLink::Kind::Note : DeepLink::Kind::DocPage, path, profile, line};
  }

  // No address may be silently dropped. In particular, do not put text
  // meant for a named profile into whichever profile happens to be active.
  if(!path.isEmpty() || url.hasFragment()) {
    return std::nullopt;
  }
  if(host == QLatin1String("capture")) {
    const auto items = QUrlQuery(url).queryItems(QUrl::FullyDecoded);
    if(items.size() > 1 || (!items.isEmpty() && items.front().first != QLatin1String("text"))) {
      return std::nullopt;
    }
    const QString text = items.isEmpty() ? QString() : items.front().second;
    if(text.size() > kMaxDeepLinkTargetLen || hasControlChars(text, true)) {
      return std::nullopt;
    }
    return DeepLink{DeepLink::Kind::Capture, text, {}};
  }

  if(url.hasQuery()) {
    return std::nullopt;
  }
  if(host == QLatin1String("companion")) {
    return DeepLink{DeepLink::Kind::Companion, {}, {}};
  }

  if(host == QLatin1String("today")) {
    return DeepLink{DeepLink::Kind::Today, {}, {}};
  }

  return std::nullopt;
}

namespace {

QString targetLink(const QString& kind, const QString& id, const QString& profile, int line, const QString& section = {}) {
  const QString uri = QStringLiteral("tabless://") + kind + QLatin1Char('/') + QString::fromUtf8(QUrl::toPercentEncoding(id.trimmed()));
  QStringList query;
  if(!profile.isEmpty()) {
    query << QStringLiteral("profile=") + QString::fromUtf8(QUrl::toPercentEncoding(profile));
  }
  if(line >= 0 && line < 999999999) {
    if(!section.isEmpty()) {
      query << QStringLiteral("section=") + QString::fromUtf8(QUrl::toPercentEncoding(section));
    }
    query << QStringLiteral("line=") + QString::number(line + 1);
  }
  return query.isEmpty() ? uri : uri + QLatin1Char('?') + query.join(QLatin1Char('&'));
}

}  // namespace

QString taskDeepLink(const QString& taskId, const QString& profile, const QString& section, int line) {
  return targetLink(QStringLiteral("task"), taskId, profile, section.isEmpty() ? -1 : line, section);
}

QString docPageDeepLink(const QString& pageId, const QString& profile, int line) {
  return targetLink(QStringLiteral("doc"), pageId, profile, line);
}

QString noteDeepLink(const QString& noteId, const QString& profile, int line) {
  return targetLink(QStringLiteral("note"), noteId, profile, line);
}

QString captureDeepLink(const QString& text) {
  QString uri = QStringLiteral("tabless://capture");
  if(!text.isEmpty()) {
    // Code, pasted URLs and logs can themselves contain literal %2F or %23.
    // QUrlQuery treats those as already escaped, so encode the raw bytes once.
    uri += QStringLiteral("?text=") + QString::fromLatin1(QUrl::toPercentEncoding(text));
  }
  return uri;
}

bool registerDeepLinkScheme(const QString& exePath) {
#ifdef Q_OS_WIN
  if(QStandardPaths::isTestModeEnabled() || exePath.isEmpty()) {
    return false;
  }
  const QString nativeExe = QDir::toNativeSeparators(exePath);
  QSettings reg(QStringLiteral("HKEY_CURRENT_USER\\Software\\Classes\\tabless"), QSettings::NativeFormat);
  reg.setValue(QStringLiteral("."), QStringLiteral("URL:Tabless Protocol"));
  reg.setValue(QStringLiteral("URL Protocol"), QString());
  reg.setValue(QStringLiteral("DefaultIcon/."), QStringLiteral("\"%1\",0").arg(nativeExe));
  reg.setValue(QStringLiteral("shell/open/command/."), QStringLiteral("\"%1\" \"%2\"").arg(nativeExe, QStringLiteral("%1")));
  reg.sync();
  return reg.status() == QSettings::NoError;
#else
  Q_UNUSED(exePath);
  return true;
#endif
}

DesktopLinks::DesktopLinks(QObject* eventTarget) : QObject(eventTarget) {
  if(eventTarget) {
    eventTarget->installEventFilter(this);
  }
}

void DesktopLinks::setLaunchUri(const QString& uri) {
  if(!parseDeepLink(uri)) {
    return;
  }
  m_launch = QUrl(uri, QUrl::StrictMode).toString(QUrl::FullyEncoded);
  // Finder and a launcher can represent the same opening request twice.
  m_pending.removeOne(m_launch);
  m_pending.prepend(m_launch);
}

QString DesktopLinks::firstPending() const {
  return m_pending.value(0);
}

void DesktopLinks::start(Handler handler, bool firstForwarded) {
  m_handler = std::move(handler);
  m_launch.clear();
  QStringList pending;
  pending.swap(m_pending);
  if(firstForwarded && !pending.isEmpty()) {
    pending.removeFirst();
  }
  for(const auto& uri : std::as_const(pending)) {
    m_handler(uri);
  }
}

bool DesktopLinks::eventFilter(QObject* watched, QEvent* event) {
  if(event->type() != QEvent::FileOpen || watched != parent()) {
    return false;
  }
  const QString uri = static_cast<QFileOpenEvent*>(event)->url().toString(QUrl::FullyEncoded);
  if(!parseDeepLink(uri)) {
    return false;
  }
  if(m_handler) {
    m_handler(uri);
  } else if(uri != m_launch) {
    m_pending.append(uri);
  }
  return true;
}

}  // namespace heap::platform
