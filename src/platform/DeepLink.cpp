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
      if(!isSafeId(part) || part == QLatin1String(".")) {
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

  if(host == QLatin1String("capture")) {
    const QUrlQuery q(url);
    const QString text = q.queryItemValue(QStringLiteral("text"), QUrl::FullyDecoded).trimmed();
    if(text.size() > kMaxDeepLinkTargetLen || hasControlChars(text, true)) {
      return std::nullopt;
    }
    return DeepLink{DeepLink::Kind::Capture, text, {}};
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
