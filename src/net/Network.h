#pragma once

#include "net/NetworkConfig.h"

#include <QDateTime>
#include <QList>
#include <QMutex>
#include <QNetworkAccessManager>
#include <QObject>
#include <QSet>
#include <QSslCertificate>
#include <QSslKey>
#include <QString>
#include <QStringList>
#include <QVector>

// The one place Tabless's network requests are made from. Every
// QNetworkAccessManager in the app — trackers, forges, calendars, sign-in,
// updates, pictures in notes — comes from Network::createManager(), so the
// proxy, the extra root certificates, the client certificate and the
// certificates the user chose to trust apply to all of them alike, and change
// at runtime without a restart.
//
// Nothing here decides on its own to trust a server: a certificate the
// system does not accept is refused, and noted (rejected()) so the user can
// look at it — its SHA-256, subject, issuer, why it failed — and trust it for
// that host. Only then do later requests to that host with that very
// certificate go through.
namespace heap::net {

// A certificate the system refused, waiting for the user to look at it.
struct RejectedCert {
  QString host;
  QString sha256;
  QString subject;
  QString issuer;
  QDateTime expires;
  QStringList errors;  // QSslError::errorString(), in English
  QDateTime seenAt;
};

// What the files in the config gave.
struct TlsStatus {
  int caCount = 0;
  QString caError;  // "" or why the file gave no certificate
  QString clientSubject;
  QDateTime clientExpires;
  QString clientError;
};

class Network : public QObject {
  Q_OBJECT
 public:
  static Network& instance();

  // A manager owned by `parent`, set up from the current config and kept up
  // to date with it. Safe to call from any thread (QML loads pictures off
  // the GUI thread).
  QNetworkAccessManager* createManager(QObject* parent = nullptr);

  NetworkConfig config() const;
  // Re-reads the certificate files when their paths or the password changed.
  void setConfig(const NetworkConfig& c);
  TlsStatus tlsStatus() const;

  // `request` as it goes out: the extra root certificates and the client
  // certificate added for https. Called by every manager from createManager().
  QNetworkRequest prepared(const QNetworkRequest& request) const;

  bool trusts(const QString& host, const QString& sha256) const;
  QVector<RejectedCert> rejected() const;
  void dismissRejected(const QString& host, const QString& sha256);

  // Tests: forget the config, the files and the rejected list.
  void resetForTests();

  // Called by a manager whose request failed the TLS check.
  void noteRejected(const QString& host, const QSslCertificate& cert, const QList<QSslError>& errors);

 signals:
  // The config changed: managers drop their pooled connections.
  void configChanged();
  // A certificate joined or left rejected().
  void rejectedChanged();

 private:
  Network() = default;
  void loadTlsLocked();

  mutable QMutex m_mutex;
  NetworkConfig m_config;
  // From the files in m_config.
  TlsStatus m_tls;
  QList<QSslCertificate> m_extraCa;
  QList<QSslCertificate> m_caDatabase;  // the system's plus m_extraCa, when there is any
  QList<QSslCertificate> m_localChain;  // client certificate first, then its chain
  QSslKey m_localKey;
  QVector<RejectedCert> m_rejected;
  QSet<QString> m_dismissed;
};

}  // namespace heap::net
