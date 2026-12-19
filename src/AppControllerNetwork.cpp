// Settings → Network: the glue between the settings blob, the
// keychain and heap::net::Network, through which every request goes.
#include "AppController.h"

#include "integrations/SecretStore.h"
#include "net/Network.h"
#include "net/NetworkConfig.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

namespace {

constexpr QLatin1StringView kNetworkSecretProvider("network");
constexpr QLatin1StringView kProxyPassword("proxyPassword");
constexpr QLatin1StringView kClientCertPassword("clientCertPassword");

QVariantMap rejectedToVariant(const heap::net::RejectedCert& r) {
  return {{QStringLiteral("host"), r.host},
          {QStringLiteral("sha256"), r.sha256},
          {QStringLiteral("fingerprint"), heap::net::formatFingerprint(r.sha256)},
          {QStringLiteral("subject"), r.subject},
          {QStringLiteral("issuer"), r.issuer},
          {QStringLiteral("expires"), r.expires.toString(Qt::ISODate)},
          {QStringLiteral("errors"), r.errors}};
}

}  // namespace

heap::net::NetworkConfig AppController::networkConfig() const {
  heap::net::NetworkConfig c =
      heap::net::NetworkConfig::fromJson(QJsonObject::fromVariantMap(settingsMap().value(QStringLiteral("network")).toMap()));
  if(m_secretStore) {
    c.proxyPassword = m_secretStore->value(kNetworkSecretProvider, kProxyPassword);
    c.clientCertPassword = m_secretStore->value(kNetworkSecretProvider, kClientCertPassword);
  }
  return c;
}

void AppController::applyNetworkSettings() {
  heap::net::Network::instance().setConfig(networkConfig());
  emit networkChanged();
}

QVariantMap AppController::networkStatus() const {
  // What Settings say, so the page is right even before it is applied.
  const heap::net::NetworkConfig c = networkConfig();
  const heap::net::TlsStatus tls = heap::net::Network::instance().tlsStatus();
  QVariantList trusted;
  for(const heap::net::TrustedCert& t : c.trusted) {
    trusted.append(QVariantMap{{QStringLiteral("host"), t.host},
                               {QStringLiteral("sha256"), t.sha256},
                               {QStringLiteral("fingerprint"), heap::net::formatFingerprint(t.sha256)}});
  }
  return {{QStringLiteral("proxyProblem"), heap::net::proxyProblem(c)},
          {QStringLiteral("caCount"), tls.caCount},
          {QStringLiteral("caError"), tls.caError},
          {QStringLiteral("clientSubject"), tls.clientSubject},
          {QStringLiteral("clientExpires"), tls.clientExpires.isValid() ? tls.clientExpires.toString(Qt::ISODate) : QString()},
          {QStringLiteral("clientError"), tls.clientError},
          {QStringLiteral("hasProxyPassword"), !c.proxyPassword.isEmpty()},
          {QStringLiteral("hasClientCertPassword"), !c.clientCertPassword.isEmpty()},
          {QStringLiteral("trusted"), trusted}};
}

void AppController::setNetworkPassword(const QString& field, const QString& value) {
  if((field != kProxyPassword && field != kClientCertPassword) || !m_secretStore) {
    return;
  }
  if(value.isEmpty()) {
    m_secretStore->remove(kNetworkSecretProvider, field);
  } else {
    m_secretStore->setValue(kNetworkSecretProvider, field, value);
  }
  applyNetworkSettings();
}

QVariantList AppController::untrustedCertificates() const {
  QVariantList out;
  for(const heap::net::RejectedCert& r : heap::net::Network::instance().rejected()) {
    out.append(rejectedToVariant(r));
  }
  return out;
}

void AppController::trustCertificate(const QString& host, const QString& sha256) {
  QVariantMap settings = settingsMap();
  heap::net::NetworkConfig c =
      heap::net::NetworkConfig::fromJson(QJsonObject::fromVariantMap(settings.value(QStringLiteral("network")).toMap()));
  if(heap::net::addTrusted(c, host, sha256)) {
    QVariantMap net = settings.value(QStringLiteral("network")).toMap();
    net.insert(QStringLiteral("trusted"), c.toJson().value(QStringLiteral("trusted")).toArray().toVariantList());
    settings.insert(QStringLiteral("network"), net);
    m_appSettingsJson = QJsonDocument(QJsonObject::fromVariantMap(settings)).toJson(QJsonDocument::Compact);
    emit appSettingsJsonChanged();  // applyNetworkSettings follows
    scheduleSave();
  }
  heap::net::Network::instance().dismissRejected(host, sha256);
}

void AppController::dismissCertificate(const QString& host, const QString& sha256) {
  heap::net::Network::instance().dismissRejected(host, sha256);
}

void AppController::forgetTrustedCertificate(const QString& host, const QString& sha256) {
  QVariantMap settings = settingsMap();
  QVariantMap net = settings.value(QStringLiteral("network")).toMap();
  heap::net::NetworkConfig c = heap::net::NetworkConfig::fromJson(QJsonObject::fromVariantMap(net));
  if(!heap::net::removeTrusted(c, host, sha256)) {
    return;
  }
  const QJsonArray left = c.toJson().value(QStringLiteral("trusted")).toArray();
  if(left.isEmpty()) {
    net.remove(QStringLiteral("trusted"));
  } else {
    net.insert(QStringLiteral("trusted"), left.toVariantList());
  }
  settings.insert(QStringLiteral("network"), net);
  m_appSettingsJson = QJsonDocument(QJsonObject::fromVariantMap(settings)).toJson(QJsonDocument::Compact);
  emit appSettingsJsonChanged();
  scheduleSave();
}

void AppController::onCertificatesRejected() {
  const QVector<heap::net::RejectedCert> rejected = heap::net::Network::instance().rejected();
  // One toast per new certificate, not per request that met it.
  if(rejected.size() > m_rejectedCertsSeen) {
    const heap::net::RejectedCert& r = rejected.last();
    toastAndLog(tr_(QStringLiteral("net.toast.untrusted")).arg(r.host), QStringLiteral("warning"), {}, QStringLiteral("settings:network"));
  }
  m_rejectedCertsSeen = static_cast<int>(rejected.size());
  emit networkChanged();
}
