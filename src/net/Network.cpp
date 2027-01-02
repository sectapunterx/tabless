#include "diag/Trace.h"
#include "net/Network.h"

#include <QAuthenticator>
#include <QFile>
#include <QMutexLocker>
#include <QNetworkProxyFactory>
#include <QNetworkProxyQuery>
#include <QNetworkReply>
#include <QSslConfiguration>
#include <QSslError>

namespace heap::net {

namespace {

// An incomplete manual proxy must fail locally, never silently connect direct.
class ProxyConfigReply : public QNetworkReply {
 public:
  ProxyConfigReply(QNetworkAccessManager::Operation op, const QNetworkRequest& request, QObject* parent) : QNetworkReply(parent) {
    setOperation(op);
    setRequest(request);
    setUrl(request.url());
    open(QIODevice::ReadOnly | QIODevice::Unbuffered);
    setError(QNetworkReply::ProxyNotFoundError, QStringLiteral("The manual proxy configuration is incomplete or invalid"));
    QMetaObject::invokeMethod(
        this,
        [this]() {
          setFinished(true);
          emit errorOccurred(error());
          emit finished();
        },
        Qt::QueuedConnection);
  }

  void abort() override {
  }

 protected:
  qint64 readData(char*, qint64) override {
    return -1;
  }
};

// Asks the current config on every connection, so a change in Settings
// applies to the next request without a restart. System mode keeps what Qt
// did before there was a setting: the application-wide proxy factory.
class ConfigProxyFactory : public QNetworkProxyFactory {
 public:
  QList<QNetworkProxy> queryProxy(const QNetworkProxyQuery& query) override {
    const QList<QNetworkProxy> mine = proxiesFor(Network::instance().config(), query.peerHostName());
    return mine.isEmpty() ? QNetworkProxyFactory::proxyForQuery(query) : mine;
  }
};

class NetworkManager : public QNetworkAccessManager {
 public:
  explicit NetworkManager(QObject* parent) : QNetworkAccessManager(parent) {
    setProxyFactory(new ConfigProxyFactory);
    connect(this, &QNetworkAccessManager::sslErrors, this, [](QNetworkReply* reply, const QList<QSslError>& errors) {
      QSslCertificate peer = reply->sslConfiguration().peerCertificate();
      if(peer.isNull()) {
        for(const QSslError& e : errors) {
          if(!e.certificate().isNull()) {
            peer = e.certificate();
            break;
          }
        }
      }
      const QString host = reply->url().host();
      if(Network::instance().trusts(host, certificateSha256(peer))) {
        reply->ignoreSslErrors(errors);
        return;
      }
      Network::instance().noteRejected(host, peer, errors);
    });
    // A system proxy that asks who we are: the user and password from
    // Settings → Network, when there are any. A manual proxy carries them
    // itself.
    connect(this, &QNetworkAccessManager::proxyAuthenticationRequired, this, [](const QNetworkProxy&, QAuthenticator* auth) {
      const NetworkConfig c = Network::instance().config();
      if(!c.proxyUser.isEmpty() && auth->user().isEmpty()) {
        auth->setUser(c.proxyUser);
        auth->setPassword(c.proxyPassword);
      }
    });
    connect(&Network::instance(), &Network::configChanged, this, [this]() {
      clearConnectionCache();
    });
  }

 protected:
  QNetworkReply* createRequest(Operation op, const QNetworkRequest& request, QIODevice* outgoingData) override {
    const NetworkConfig config = Network::instance().config();
    const QString scheme = request.url().scheme();
    const bool web = scheme == QStringLiteral("http") || scheme == QStringLiteral("https");
    const trace::Timer timer;
    QNetworkReply* reply = nullptr;
    if(web && !proxyProblem(config).isEmpty() && !bypassesProxy(config, request.url().host())) {
      reply = new ProxyConfigReply(op, request, this);
    } else {
      reply = QNetworkAccessManager::createRequest(op, Network::instance().prepared(request), outgoingData);
    }
    if(web && timer.active() && reply) {
      // The URL, custom method, headers, body and server-provided error
      // strings must never leave the request, even on a failed connection.
      const auto finished = [op, timer, reply] {
        auto step = trace::Step::NetworkOther;
        if(op == GetOperation || op == HeadOperation) {
          step = trace::Step::NetworkRead;
        } else if(op == PostOperation || op == PutOperation || op == DeleteOperation) {
          step = trace::Step::NetworkSend;
        }
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const auto error = reply->error();
        auto result = trace::Result::Completed;
        if(error == QNetworkReply::OperationCanceledError) {
          result = trace::Result::Cancelled;
        } else if(error == QNetworkReply::TimeoutError) {
          result = trace::Result::Timeout;
        } else if(error != QNetworkReply::NoError || status >= 400) {
          result = trace::Result::Failed;
        }
        timer.finish(step, result, -1, status >= 100 && status <= 599 ? status : 0, static_cast<int>(error));
      };
      if(reply->isFinished()) {
        finished();
      } else {
        connect(reply, &QNetworkReply::finished, reply, finished, Qt::SingleShotConnection);
      }
    }
    return reply;
  }
};

}  // namespace

Network& Network::instance() {
  static auto* const net = new Network;  // lives as long as the process
  return *net;
}

QNetworkAccessManager* Network::createManager(QObject* parent) {
  return new NetworkManager(parent);
}

NetworkConfig Network::config() const {
  const QMutexLocker lock(&m_mutex);
  return m_config;
}

void Network::setConfig(const NetworkConfig& c) {
  {
    const QMutexLocker lock(&m_mutex);
    if(c == m_config) {
      return;
    }
    const bool filesChanged =
        c.caFile != m_config.caFile || c.clientCertFile != m_config.clientCertFile || c.clientCertPassword != m_config.clientCertPassword;
    m_config = c;
    if(filesChanged) {
      loadTlsLocked();
    }
  }
  emit configChanged();
}

TlsStatus Network::tlsStatus() const {
  const QMutexLocker lock(&m_mutex);
  return m_tls;
}

void Network::loadTlsLocked() {
  m_tls = {};
  m_extraCa.clear();
  m_caDatabase.clear();
  m_localChain.clear();
  m_localKey = {};
  if(!m_config.caFile.isEmpty()) {
    QFile f(m_config.caFile);
    if(!f.open(QIODevice::ReadOnly)) {
      m_tls.caError = QStringLiteral("unreadable");
    } else {
      const QByteArray data = f.readAll();
      m_extraCa = QSslCertificate::fromData(data, QSsl::Pem);
      if(m_extraCa.isEmpty()) {
        m_extraCa = QSslCertificate::fromData(data, QSsl::Der);
      }
      if(m_extraCa.isEmpty()) {
        m_tls.caError = QStringLiteral("noCertificate");
      } else {
        // The system's roots stay: a company CA is added, not instead.
        m_caDatabase = QSslConfiguration::systemCaCertificates() + m_extraCa;
      }
    }
    m_tls.caCount = static_cast<int>(m_extraCa.size());
  }
  if(!m_config.clientCertFile.isEmpty()) {
    QFile f(m_config.clientCertFile);
    if(!f.open(QIODevice::ReadOnly)) {
      m_tls.clientError = QStringLiteral("unreadable");
    } else {
      QSslKey key;
      QSslCertificate cert;
      QList<QSslCertificate> chain;
      if(!QSslCertificate::importPkcs12(&f, &key, &cert, &chain, m_config.clientCertPassword.toUtf8()) || cert.isNull()) {
        m_tls.clientError = QStringLiteral("badPkcs12");
      } else {
        m_localKey = key;
        m_localChain = QList<QSslCertificate>{cert} + chain;
        m_tls.clientSubject = cert.subjectDisplayName();
        m_tls.clientExpires = cert.expiryDate();
      }
    }
  }
}

QNetworkRequest Network::prepared(const QNetworkRequest& request) const {
  if(request.url().scheme() != QStringLiteral("https")) {
    return request;
  }
  const QMutexLocker lock(&m_mutex);
  if(m_caDatabase.isEmpty() && m_localChain.isEmpty()) {
    return request;
  }
  QNetworkRequest r(request);
  QSslConfiguration conf = r.sslConfiguration();
  if(!m_caDatabase.isEmpty()) {
    conf.setCaCertificates(m_caDatabase);
  }
  if(!m_localChain.isEmpty()) {
    conf.setLocalCertificateChain(m_localChain);
    conf.setPrivateKey(m_localKey);
  }
  r.setSslConfiguration(conf);
  return r;
}

bool Network::trusts(const QString& host, const QString& sha256) const {
  if(sha256.isEmpty()) {
    return false;
  }
  const QMutexLocker lock(&m_mutex);
  return isTrusted(m_config, host, sha256);
}

QVector<RejectedCert> Network::rejected() const {
  const QMutexLocker lock(&m_mutex);
  return m_rejected;
}

void Network::dismissRejected(const QString& host, const QString& sha256) {
  bool changed = false;
  {
    const QMutexLocker lock(&m_mutex);
    const QString h = normalizeHost(host);
    for(qsizetype i = m_rejected.size() - 1; i >= 0; --i) {
      if(m_rejected.at(i).host == h && (sha256.isEmpty() || m_rejected.at(i).sha256 == sha256)) {
        m_dismissed.insert(h + QLatin1Char('\n') + m_rejected.at(i).sha256);
        m_rejected.removeAt(i);
        changed = true;
      }
    }
  }
  if(changed) {
    emit rejectedChanged();
  }
}

void Network::noteRejected(const QString& host, const QSslCertificate& cert, const QList<QSslError>& errors) {
  RejectedCert r;
  r.host = normalizeHost(host);
  r.sha256 = certificateSha256(cert);
  r.subject = cert.subjectDisplayName();
  r.issuer = cert.issuerDisplayName();
  r.expires = cert.expiryDate();
  for(const QSslError& e : errors) {
    if(!r.errors.contains(e.errorString())) {
      r.errors << e.errorString();
    }
  }
  r.seenAt = QDateTime::currentDateTimeUtc();
  if(r.host.isEmpty() || r.sha256.isEmpty()) {
    return;  // nothing the user could pin
  }
  {
    const QMutexLocker lock(&m_mutex);
    if(m_dismissed.contains(r.host + QLatin1Char('\n') + r.sha256)) {
      return;
    }
    for(const RejectedCert& old : std::as_const(m_rejected)) {
      if(old.host == r.host && old.sha256 == r.sha256) {
        return;
      }
    }
    m_rejected.append(r);
  }
  emit rejectedChanged();
}

void Network::resetForTests() {
  {
    const QMutexLocker lock(&m_mutex);
    m_config = {};
    m_rejected.clear();
    m_dismissed.clear();
    loadTlsLocked();
  }
  emit configChanged();
  emit rejectedChanged();
}

}  // namespace heap::net
