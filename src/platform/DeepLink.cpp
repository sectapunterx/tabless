#include "platform/DeepLink.h"

#include <QRegularExpression>
#include <QUrl>
#include <QUrlQuery>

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
  if(id.isEmpty() || id.size() > kMaxDeepLinkIdLen) {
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
  if(trimmed.isEmpty() || trimmed.size() > kMaxDeepLinkTargetLen + 128) {
    return std::nullopt;
  }
  const QUrl url(trimmed, QUrl::StrictMode);
  if(!url.isValid()) {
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

  if(host == QLatin1String("task")) {
    // Support `#42` fragment when unencoded (e.g. tabless://task/web#42 -> path "web", fragment "42").
    QString id = path;
    if(url.hasFragment()) {
      id += QLatin1Char('#') + url.fragment(QUrl::FullyDecoded);
    }
    if(!isSafeId(id)) {
      return std::nullopt;
    }
    return DeepLink{DeepLink::Kind::Task, id};
  }

  if(host == QLatin1String("note")) {
    if(!isSafeId(path)) {
      return std::nullopt;
    }
    return DeepLink{DeepLink::Kind::Note, path};
  }

  if(host == QLatin1String("capture")) {
    const QUrlQuery q(url);
    const QString text = q.queryItemValue(QStringLiteral("text"), QUrl::FullyDecoded).trimmed();
    if(text.size() > kMaxDeepLinkTargetLen || hasControlChars(text, true)) {
      return std::nullopt;
    }
    return DeepLink{DeepLink::Kind::Capture, text};
  }

  if(host == QLatin1String("companion")) {
    return DeepLink{DeepLink::Kind::Companion, {}};
  }

  if(host == QLatin1String("today")) {
    return DeepLink{DeepLink::Kind::Today, {}};
  }

  return std::nullopt;
}

QString taskDeepLink(const QString& taskId) {
  return QStringLiteral("tabless://task/") + QString::fromUtf8(QUrl::toPercentEncoding(taskId.trimmed()));
}

QString noteDeepLink(const QString& noteId) {
  return QStringLiteral("tabless://note/") + QString::fromUtf8(QUrl::toPercentEncoding(noteId.trimmed()));
}

QString captureDeepLink(const QString& text) {
  QUrl url(QStringLiteral("tabless://capture"));
  if(!text.trimmed().isEmpty()) {
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("text"), text.trimmed());
    url.setQuery(q);
  }
  return url.toString(QUrl::FullyEncoded);
}

bool registerDeepLinkScheme(const QString& exePath) {
#ifdef Q_OS_WIN
  if(exePath.isEmpty()) {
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

}  // namespace heap::platform
