#pragma once

#include <QJsonObject>
#include <QNetworkProxy>
#include <QString>
#include <QStringList>
#include <QVector>

#include <cstdint>

class QSslCertificate;

// How Tabless reaches the network: the proxy, extra root
// certificates for a company CA, a client certificate, and the servers whose
// certificate the user chose to trust. Kept in the settings blob under
// `network`; the two passwords live in the SecretStore (provider "network"),
// never in state.json.
//
// Pure: no I/O, no globals. heap::net::Network (Network.h) applies it to
// every request the app makes.
namespace heap::net {

enum class ProxyMode : std::uint8_t {
  System,  // what the OS says (Qt's default; the behaviour before 2a)
  None,    // straight to the server
  Manual,  // the proxy below
};

// A certificate the user looked at and chose to trust for one host: a
// self-signed or company-CA server. Pinned by its SHA-256, so a different
// certificate on the same host is asked about again.
struct TrustedCert {
  QString host;    // lower-case
  QString sha256;  // lower-case hex, no separators

  bool operator==(const TrustedCert& o) const {
    return host == o.host && sha256 == o.sha256;
  }
};

struct NetworkConfig {
  ProxyMode proxyMode = ProxyMode::System;
  bool proxySocks = false;  // SOCKS5 instead of an HTTP proxy
  QString proxyHost;
  int proxyPort = 0;
  QString proxyUser;
  QString proxyPassword;  // from the SecretStore
  // Hosts that skip the manual proxy: "corp.local" also covers
  // "jira.corp.local"; "*.corp.local" means the same. Loopback always skips.
  QStringList noProxy;
  QString caFile;              // PEM, one or more certificates
  QString clientCertFile;      // PKCS#12 (.p12 / .pfx)
  QString clientCertPassword;  // from the SecretStore
  QVector<TrustedCert> trusted;

  bool operator==(const NetworkConfig& o) const;

  bool operator!=(const NetworkConfig& o) const {
    return !(*this == o);
  }

  // The settings blob's `network` object. Unknown modes read as System,
  // a port outside 1..65535 as 0. Secrets are never read from it.
  static NetworkConfig fromJson(const QJsonObject& o);
  // Without the secrets; empty values are left out.
  QJsonObject toJson() const;
};

QString proxyModeName(ProxyMode m);
ProxyMode proxyModeFrom(const QString& name);

// "Jira.Corp.Local." → "jira.corp.local"; IPv6 brackets dropped.
QString normalizeHost(const QString& host);
bool isLoopbackHost(const QString& host);

// Whether a request to `host` goes around the manual proxy.
bool bypassesProxy(const NetworkConfig& c, const QString& host);

// The proxies to try for `host`, in Qt's terms. Empty for System: the caller
// then asks the OS (QNetworkProxyFactory::systemProxyForQuery).
QList<QNetworkProxy> proxiesFor(const NetworkConfig& c, const QString& host);

// Why the manual proxy cannot be used, as an I18n key suffix
// ("net.error.<key>"), or "" when it can (or the mode is not Manual).
QString proxyProblem(const NetworkConfig& c);

// "a,b c\nd" → ["a", "b", "c", "d"], normalized, duplicates dropped.
QStringList parseHostList(const QString& text);

// SHA-256 of the certificate's DER bytes, lower-case hex.
QString certificateSha256(const QSslCertificate& cert);
// "ab12cd…" → "AB:12:CD:…", for showing.
QString formatFingerprint(const QString& sha256);

bool isTrusted(const NetworkConfig& c, const QString& host, const QString& sha256);
// Adds (host, sha256) unless it is there; returns whether it changed.
bool addTrusted(NetworkConfig& c, const QString& host, const QString& sha256);
bool removeTrusted(NetworkConfig& c, const QString& host, const QString& sha256);

}  // namespace heap::net
