#include "cal/CalDavClient.h"
#include "net/Network.h"

#include <QAuthenticator>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>

namespace heap::cal::dav {

namespace {
#ifdef HEAP_VERSION
constexpr auto kVersion = HEAP_VERSION;
#else
constexpr auto kVersion = "dev";
#endif
}  // namespace

CalDavClient::CalDavClient(QObject* parent) : QObject(parent), m_nam(heap::net::Network::instance().createManager(this)) {
  connect(m_nam, &QNetworkAccessManager::authenticationRequired, this, [this](QNetworkReply* reply, QAuthenticator* auth) {
    // Asked once per request: a second ask means the server refused them,
    // and leaving the authenticator empty ends the request with an error.
    if(reply->property("authTried").toBool() || m_user.isEmpty()) {
      return;
    }
    // send() asks nothing off the typed origin; this is the second lock.
    if(!sameOrigin(m_address, reply->url())) {
      return;
    }
    if(!mayAuthenticate(reply->url())) {
      reply->setProperty("plainHttp", true);
      return;
    }
    reply->setProperty("authTried", true);
    auth->setUser(m_user);
    auth->setPassword(m_password);
  });
}

void CalDavClient::fetch(const QUrl& address,
                         const QString& user,
                         const QString& password,
                         const QDateTime& from,
                         const QDateTime& to,
                         const QList<QUrl>& known) {
  m_address = address;
  m_user = user;
  m_password = password;
  m_from = from;
  m_to = to;
  m_result = {};
  m_result.host = address.host();
  m_result.user = user;
  m_bytes = 0;
  m_done = false;
  if(!known.isEmpty()) {
    m_result.calendars = known;
    m_pending = known;
    queryNext();
    return;
  }
  discover(address, 0);
}

void CalDavClient::send(const QByteArray& verb, const QUrl& url, int depth, const QByteArray& body, const Done& done, int redirects) {
  // A principal, home or calendar the server names on another origin (or a
  // saved one that pointed there) is not followed: it would get the password.
  // Queued, as every other answer is: fetch() never answers before it returns.
  if(!sameOrigin(m_address, url) || !url.userInfo().isEmpty()) {
    QMetaObject::invokeMethod(
        this,
        [this]() {
          finish(false, QStringLiteral("crossOrigin"));
        },
        Qt::QueuedConnection);
    return;
  }
  QNetworkRequest req(url);
  // Handle redirects ourselves: Qt can turn a custom PROPFIND/REPORT into
  // GET on a 301/302 (including the common added-trailing-slash redirect).
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  req.setRawHeader("Depth", QByteArray::number(depth));
  req.setHeader(QNetworkRequest::ContentTypeHeader, QByteArrayLiteral("application/xml; charset=utf-8"));
  req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("Tabless/%1").arg(QString::fromLatin1(kVersion)));
  req.setTransferTimeout(30 * 1000);
  QNetworkReply* reply = m_nam->sendCustomRequest(req, verb, body);
  connect(reply, &QNetworkReply::downloadProgress, reply, [this, reply](qint64 received, qint64) {
    if(m_bytes + received > kMaxBytes) {
      reply->setProperty("tooBig", true);
      reply->abort();
    }
  });
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, verb, depth, body, redirects]() {
    reply->deleteLater();
    if(m_done) {
      return;
    }
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    m_result.httpStatus = status;
    if(reply->property("tooBig").toBool()) {
      finish(false, QStringLiteral("tooBig"));
      return;
    }
    if(reply->property("plainHttp").toBool()) {
      finish(false, QStringLiteral("plainHttp"));
      return;
    }
    if(status == 401 || reply->error() == QNetworkReply::AuthenticationRequiredError) {
      finish(false, QStringLiteral("auth"));
      return;
    }
    const QByteArray data = reply->readAll();
    m_bytes += data.size();
    if(m_bytes > kMaxBytes) {
      finish(false, QStringLiteral("tooBig"));
      return;
    }
    if(reply->error() != QNetworkReply::NoError && (status == 0 || status == 207)) {
      // The reply's text can quote the address; only the kind of failure.
      finish(false, reply->errorString().section(QLatin1Char('-'), 0, 0).trimmed());
      return;
    }
    if(status == 301 || status == 302 || status == 307 || status == 308) {
      const QUrl target = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
      if(redirects >= kMaxHops || target.isEmpty()) {
        finish(false, QStringLiteral("notCalDav"));
        return;
      }
      send(verb, reply->url().resolved(target), depth, body, done, redirects + 1);
      return;
    }
    done(status, data, reply->url());
  });
}

void CalDavClient::discover(const QUrl& url, int hops) {
  if(hops >= kMaxHops) {
    finish(false, QStringLiteral("notCalDav"));
    return;
  }
  send("PROPFIND", url, 0, discoveryBody(), [this, hops](int status, const QByteArray& body, const QUrl& finalUrl) {
    if(status != 207) {
      finish(false, status == 404 || (status >= 200 && status < 300) ? QStringLiteral("notCalDav") : QStringLiteral("HTTP %1").arg(status));
      return;
    }
    const Step step = nextStep(finalUrl, parseMultistatus(body));
    switch(step.next) {
      case Next::Calendar:
        m_result.calendars = {step.url};
        m_pending = m_result.calendars;
        queryNext();
        return;
      case Next::Home:
        listHome(step.url);
        return;
      case Next::Principal:
        discover(step.url, hops + 1);
        return;
      case Next::None:
        break;
    }
    finish(false, QStringLiteral("notCalDav"));
  });
}

void CalDavClient::listHome(const QUrl& home) {
  send("PROPFIND", home, 1, discoveryBody(), [this](int status, const QByteArray& body, const QUrl& finalUrl) {
    if(status != 207) {
      finish(false, QStringLiteral("HTTP %1").arg(status));
      return;
    }
    const Multistatus ms = parseMultistatus(body);
    if(!ms.ok) {
      finish(false, QStringLiteral("notCalDav"));
      return;
    }
    m_result.calendars = calendarsIn(finalUrl, ms);
    if(m_result.calendars.isEmpty()) {
      finish(false, QStringLiteral("noCalendars"));
      return;
    }
    m_pending = m_result.calendars;
    queryNext();
  });
}

void CalDavClient::queryNext() {
  if(m_pending.isEmpty()) {
    finish(true);
    return;
  }
  const QUrl cal = m_pending.takeFirst();
  send("REPORT", cal, 1, calendarQueryBody(m_from, m_to), [this](int status, const QByteArray& body, const QUrl&) {
    if(status != 207) {
      finish(false, QStringLiteral("HTTP %1").arg(status));
      return;
    }
    const Multistatus ms = parseMultistatus(body);
    if(!ms.ok) {
      finish(false, QStringLiteral("notCalDav"));
      return;
    }
    if(!importCalendarData(ms.responses).recognised) {
      finish(false, QStringLiteral("invalidData"));
      return;
    }
    m_result.results += ms.responses;
    queryNext();
  });
}

void CalDavClient::finish(bool ok, const QString& error) {
  if(m_done) {
    return;
  }
  m_done = true;
  m_result.ok = ok;
  m_result.error = error;
  emit finished(m_result);
}

}  // namespace heap::cal::dav
