#include "net/NetworkConfig.h"

#include <QCryptographicHash>
#include <QHostAddress>
#include <QJsonArray>
#include <QRegularExpression>
#include <QSslCertificate>

#include <algorithm>

namespace heap::net {

namespace {

constexpr QLatin1StringView kModeSystem("system");
constexpr QLatin1StringView kModeNone("none");
constexpr QLatin1StringView kModeManual("manual");

bool isHex64(const QString& s) {
  static const QRegularExpression rx(QStringLiteral("^[0-9a-f]{64}$"));
  return rx.match(s).hasMatch();
}

}  // namespace

bool NetworkConfig::operator==(const NetworkConfig& o) const {
  return proxyMode == o.proxyMode && proxySocks == o.proxySocks && proxyHost == o.proxyHost && proxyPort == o.proxyPort &&
         proxyUser == o.proxyUser && proxyPassword == o.proxyPassword && noProxy == o.noProxy && caFile == o.caFile &&
         clientCertFile == o.clientCertFile && clientCertPassword == o.clientCertPassword && trusted == o.trusted;
}

QString proxyModeName(ProxyMode m) {
  switch(m) {
    case ProxyMode::None:
      return QString(kModeNone);
    case ProxyMode::Manual:
      return QString(kModeManual);
    case ProxyMode::System:
      break;
  }
  return QString(kModeSystem);
}

ProxyMode proxyModeFrom(const QString& name) {
  if(name == kModeNone) {
    return ProxyMode::None;
  }
  if(name == kModeManual) {
    return ProxyMode::Manual;
  }
  return ProxyMode::System;
}

NetworkConfig NetworkConfig::fromJson(const QJsonObject& o) {
  NetworkConfig c;
  c.proxyMode = proxyModeFrom(o.value(QStringLiteral("proxyMode")).toString());
  c.proxySocks = o.value(QStringLiteral("proxyType")).toString() == QStringLiteral("socks5");
  c.proxyHost = o.value(QStringLiteral("proxyHost")).toString().trimmed();
  const int port = o.value(QStringLiteral("proxyPort")).toVariant().toInt();
  c.proxyPort = port >= 1 && port <= 65535 ? port : 0;
  c.proxyUser = o.value(QStringLiteral("proxyUser")).toString();
  const QJsonValue np = o.value(QStringLiteral("noProxy"));
  if(np.isArray()) {
    QStringList hosts;
    for(const QJsonValue v : np.toArray()) {
      hosts << v.toString();
    }
    c.noProxy = parseHostList(hosts.join(QLatin1Char(' ')));
  } else {
    c.noProxy = parseHostList(np.toString());
  }
  c.caFile = o.value(QStringLiteral("caFile")).toString().trimmed();
  c.clientCertFile = o.value(QStringLiteral("clientCertFile")).toString().trimmed();
  for(const QJsonValue v : o.value(QStringLiteral("trusted")).toArray()) {
    const QJsonObject t = v.toObject();
    const QString host = normalizeHost(t.value(QStringLiteral("host")).toString());
    const QString sha = t.value(QStringLiteral("sha256")).toString().toLower().remove(QLatin1Char(':'));
    if(!host.isEmpty() && isHex64(sha)) {
      addTrusted(c, host, sha);
    }
  }
  return c;
}

QJsonObject NetworkConfig::toJson() const {
  QJsonObject o;
  o.insert(QStringLiteral("proxyMode"), proxyModeName(proxyMode));
  if(proxySocks) {
    o.insert(QStringLiteral("proxyType"), QStringLiteral("socks5"));
  }
  if(!proxyHost.isEmpty()) {
    o.insert(QStringLiteral("proxyHost"), proxyHost);
  }
  if(proxyPort > 0) {
    o.insert(QStringLiteral("proxyPort"), proxyPort);
  }
  if(!proxyUser.isEmpty()) {
    o.insert(QStringLiteral("proxyUser"), proxyUser);
  }
  if(!noProxy.isEmpty()) {
    o.insert(QStringLiteral("noProxy"), QJsonArray::fromStringList(noProxy));
  }
  if(!caFile.isEmpty()) {
    o.insert(QStringLiteral("caFile"), caFile);
  }
  if(!clientCertFile.isEmpty()) {
    o.insert(QStringLiteral("clientCertFile"), clientCertFile);
  }
  if(!trusted.isEmpty()) {
    QJsonArray arr;
    for(const TrustedCert& t : trusted) {
      arr.append(QJsonObject{{QStringLiteral("host"), t.host}, {QStringLiteral("sha256"), t.sha256}});
    }
    o.insert(QStringLiteral("trusted"), arr);
  }
  return o;
}

QString normalizeHost(const QString& host) {
  QString h = host.trimmed().toLower();
  if(h.startsWith(QLatin1Char('[')) && h.endsWith(QLatin1Char(']'))) {
    h = h.mid(1, h.size() - 2);
  }
  while(h.endsWith(QLatin1Char('.'))) {
    h.chop(1);
  }
  return h;
}

bool isLoopbackHost(const QString& host) {
  const QString h = normalizeHost(host);
  if(h == QStringLiteral("localhost") || h.endsWith(QStringLiteral(".localhost"))) {
    return true;
  }
  const QHostAddress a(h);
  return !a.isNull() && a.isLoopback();
}

bool bypassesProxy(const NetworkConfig& c, const QString& host) {
  const QString h = normalizeHost(host);
  if(h.isEmpty() || isLoopbackHost(h)) {
    return true;
  }
  return std::ranges::any_of(c.noProxy, [&h](const QString& entry) {
    return h == entry || h.endsWith(QLatin1Char('.') + entry);
  });
}

QList<QNetworkProxy> proxiesFor(const NetworkConfig& c, const QString& host) {
  switch(c.proxyMode) {
    case ProxyMode::System:
      return {};
    case ProxyMode::None:
      return {QNetworkProxy(QNetworkProxy::NoProxy)};
    case ProxyMode::Manual:
      break;
  }
  if(!proxyProblem(c).isEmpty() || bypassesProxy(c, host)) {
    return {QNetworkProxy(QNetworkProxy::NoProxy)};
  }
  const QNetworkProxy p(c.proxySocks ? QNetworkProxy::Socks5Proxy : QNetworkProxy::HttpProxy,
                        c.proxyHost,
                        static_cast<quint16>(c.proxyPort),
                        c.proxyUser,
                        c.proxyPassword);
  return {p};
}

QString proxyProblem(const NetworkConfig& c) {
  if(c.proxyMode != ProxyMode::Manual) {
    return {};
  }
  if(c.proxyHost.isEmpty()) {
    return QStringLiteral("noHost");
  }
  if(c.proxyHost.contains(QLatin1Char(' ')) || c.proxyHost.contains(QStringLiteral("://"))) {
    return QStringLiteral("badHost");
  }
  if(c.proxyPort <= 0 || c.proxyPort > 65535) {
    return QStringLiteral("noPort");
  }
  return {};
}

QStringList parseHostList(const QString& text) {
  static const QRegularExpression sep(QStringLiteral("[\\s,;]+"));
  QStringList out;
  for(QString part : text.split(sep, Qt::SkipEmptyParts)) {
    if(part.startsWith(QStringLiteral("*."))) {
      part = part.mid(2);
    } else if(part.startsWith(QLatin1Char('.'))) {
      part = part.mid(1);
    }
    const QString h = normalizeHost(part);
    if(!h.isEmpty() && !out.contains(h)) {
      out << h;
    }
  }
  return out;
}

QString certificateSha256(const QSslCertificate& cert) {
  if(cert.isNull()) {
    return {};
  }
  return QString::fromLatin1(cert.digest(QCryptographicHash::Sha256).toHex());
}

QString formatFingerprint(const QString& sha256) {
  QStringList pairs;
  const QString up = sha256.toUpper();
  for(qsizetype i = 0; i + 1 < up.size(); i += 2) {
    pairs << up.mid(i, 2);
  }
  return pairs.join(QLatin1Char(':'));
}

bool isTrusted(const NetworkConfig& c, const QString& host, const QString& sha256) {
  return c.trusted.contains(TrustedCert{.host = normalizeHost(host), .sha256 = sha256.toLower()});
}

bool addTrusted(NetworkConfig& c, const QString& host, const QString& sha256) {
  const TrustedCert t{.host = normalizeHost(host), .sha256 = sha256.toLower()};
  if(t.host.isEmpty() || !isHex64(t.sha256) || c.trusted.contains(t)) {
    return false;
  }
  c.trusted.append(t);
  return true;
}

bool removeTrusted(NetworkConfig& c, const QString& host, const QString& sha256) {
  return c.trusted.removeAll(TrustedCert{.host = normalizeHost(host), .sha256 = sha256.toLower()}) > 0;
}

}  // namespace heap::net
