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
    if(reply->property("authTried").toBool() || m_user.isEmpty()) {
      return;
    }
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
                         const QList<QUrl>& known,
                         const QHash<QString, QString>& syncTokens) {
  m_address = address;
  m_user = user;
  m_password = password;
  m_from = from;
  m_to = to;
  m_inSyncTokens = syncTokens;
  m_result = {};
  m_result.host = address.host();
  m_result.user = user;
  m_bytes = 0;
  m_done = false;
  m_writeMode = false;
  if(!known.isEmpty()) {
    m_result.calendars = known;
    m_pending = known;
    queryNext();
    return;
  }
  discover(address, 0);
}

void CalDavClient::getEvent(const QUrl& origin, const QUrl& eventUrl, const QString& user, const QString& password) {
  m_address = origin;
  m_user = user;
  m_password = password;
  m_bytes = 0;
  m_done = false;
  m_writeMode = true;
  send("GET",
       eventUrl,
       0,
       {},
       [this](int status, const QByteArray& body, const QUrl& finalUrl, const QString& etag) {
         const bool ok = status >= 200 && status < 300;
         finishWrite(ok, status, ok ? QString() : QStringLiteral("HTTP %1").arg(status), etag, body, finalUrl);
       },
       0,
       QByteArray());
}

void CalDavClient::putEvent(const QUrl& origin,
                            const QUrl& eventUrl,
                            const QByteArray& icsBody,
                            const QString& etag,
                            const QString& user,
                            const QString& password) {
  m_address = origin;
  m_user = user;
  m_password = password;
  m_bytes = 0;
  m_done = false;
  m_writeMode = true;
  send("PUT",
       eventUrl,
       0,
       icsBody,
       [this](int status, const QByteArray& body, const QUrl& finalUrl, const QString& newEtag) {
         const bool ok = status >= 200 && status < 300;
         QString err;
         if(!ok) {
           err = status == 412 ? QStringLiteral("conflict") : QStringLiteral("HTTP %1").arg(status);
         }
         finishWrite(ok, status, err, newEtag, body, finalUrl);
       },
       0,
       QByteArrayLiteral("text/calendar; charset=utf-8"),
       etag);
}

void CalDavClient::deleteEvent(const QUrl& origin,
                               const QUrl& eventUrl,
                               const QString& etag,
                               const QString& user,
                               const QString& password) {
  m_address = origin;
  m_user = user;
  m_password = password;
  m_bytes = 0;
  m_done = false;
  m_writeMode = true;
  send("DELETE",
       eventUrl,
       0,
       {},
       [this](int status, const QByteArray& body, const QUrl& finalUrl, const QString& newEtag) {
         const bool ok = (status >= 200 && status < 300) || status == 404;
         QString err;
         if(!ok) {
           err = status == 412 ? QStringLiteral("conflict") : QStringLiteral("HTTP %1").arg(status);
         }
         finishWrite(ok, status, err, newEtag, body, finalUrl);
       },
       0,
       QByteArray(),
       etag);
}

void CalDavClient::send(const QByteArray& verb,
                        const QUrl& url,
                        int depth,
                        const QByteArray& body,
                        const Done& done,
                        int redirects,
                        const QByteArray& contentType,
                        const QString& ifMatch) {
  if(!sameOrigin(m_address, url) || !url.userInfo().isEmpty()) {
    QMetaObject::invokeMethod(
        this,
        [this]() {
          if(m_writeMode) {
            finishWrite(false, 0, QStringLiteral("crossOrigin"));
          } else {
            finish(false, QStringLiteral("crossOrigin"));
          }
        },
        Qt::QueuedConnection);
    return;
  }
  QNetworkRequest req(url);
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  if(verb != "GET" && verb != "PUT" && verb != "DELETE") {
    req.setRawHeader("Depth", QByteArray::number(depth));
  }
  if(!contentType.isEmpty()) {
    req.setHeader(QNetworkRequest::ContentTypeHeader, contentType);
  }
  if(!ifMatch.trimmed().isEmpty()) {
    req.setRawHeader("If-Match", ifMatch.trimmed().toUtf8());
  }
  req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("Tabless/%1").arg(QString::fromLatin1(kVersion)));
  req.setTransferTimeout(30 * 1000);
  QNetworkReply* reply = m_nam->sendCustomRequest(req, verb, body);
  connect(reply, &QNetworkReply::downloadProgress, reply, [this, reply](qint64 received, qint64) {
    if(m_bytes + received > kMaxBytes) {
      reply->setProperty("tooBig", true);
      reply->abort();
    }
  });
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, verb, depth, body, redirects, contentType, ifMatch]() {
    reply->deleteLater();
    if(m_done) {
      return;
    }
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    m_result.httpStatus = status;
    const auto fail = [this, status](const QString& err) {
      if(m_writeMode) {
        finishWrite(false, status, err);
      } else {
        finish(false, err);
      }
    };
    if(reply->property("tooBig").toBool()) {
      fail(QStringLiteral("tooBig"));
      return;
    }
    if(reply->property("plainHttp").toBool()) {
      fail(QStringLiteral("plainHttp"));
      return;
    }
    if(status == 401 || reply->error() == QNetworkReply::AuthenticationRequiredError) {
      fail(QStringLiteral("auth"));
      return;
    }
    const QByteArray data = reply->readAll();
    m_bytes += data.size();
    if(m_bytes > kMaxBytes) {
      fail(QStringLiteral("tooBig"));
      return;
    }
    if(reply->error() != QNetworkReply::NoError && (status == 0 || status == 207)) {
      fail(reply->errorString().section(QLatin1Char('-'), 0, 0).trimmed());
      return;
    }
    if(status == 301 || status == 302 || status == 307 || status == 308) {
      const QUrl target = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
      if(redirects >= kMaxHops || target.isEmpty()) {
        fail(QStringLiteral("notCalDav"));
        return;
      }
      send(verb, reply->url().resolved(target), depth, body, done, redirects + 1, contentType, ifMatch);
      return;
    }
    const QString etag = QString::fromUtf8(reply->rawHeader("ETag")).trimmed();
    done(status, data, reply->url(), etag);
  });
}

void CalDavClient::discover(const QUrl& url, int hops) {
  if(hops >= kMaxHops) {
    finish(false, QStringLiteral("notCalDav"));
    return;
  }
  send("PROPFIND", url, 0, discoveryBody(), [this, hops](int status, const QByteArray& body, const QUrl& finalUrl, const QString&) {
    if(status != 207) {
      finish(false, status == 404 || (status >= 200 && status < 300) ? QStringLiteral("notCalDav") : QStringLiteral("HTTP %1").arg(status));
      return;
    }
    const Multistatus ms = parseMultistatus(body);
    const Step step = nextStep(finalUrl, ms);
    switch(step.next) {
      case Next::Calendar: {
        m_result.calendars = {step.url};
        for(const CalendarInfo& info : calendarInfosIn(finalUrl, ms)) {
          m_result.calendarInfos.append(info);
          if(!info.syncToken.isEmpty()) {
            m_result.syncTokens.insert(info.url.toString(), info.syncToken);
          }
        }
        m_pending = m_result.calendars;
        queryNext();
        return;
      }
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
  send("PROPFIND", home, 1, discoveryBody(), [this](int status, const QByteArray& body, const QUrl& finalUrl, const QString&) {
    if(status != 207) {
      finish(false, QStringLiteral("HTTP %1").arg(status));
      return;
    }
    const Multistatus ms = parseMultistatus(body);
    if(!ms.ok) {
      finish(false, QStringLiteral("notCalDav"));
      return;
    }
    m_result.calendarInfos = calendarInfosIn(finalUrl, ms);
    m_result.calendars.clear();
    for(const CalendarInfo& info : m_result.calendarInfos) {
      m_result.calendars.append(info.url);
      if(!info.syncToken.isEmpty()) {
        m_result.syncTokens.insert(info.url.toString(), info.syncToken);
      }
    }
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
  const QString token = m_inSyncTokens.value(cal.toString());
  if(!token.isEmpty()) {
    queryIncremental(cal, token);
    return;
  }
  queryFull(cal);
}

void CalDavClient::queryIncremental(const QUrl& cal, const QString& token) {
  send("REPORT", cal, 1, syncCollectionBody(token), [this, cal](int status, const QByteArray& body, const QUrl&, const QString&) {
    if(status == 400 || status == 403 || status == 404 || status == 412 || status == 501) {
      // Token expired or sync-collection unsupported: fall back to full query.
      m_result.syncTokens.remove(cal.toString());
      queryFull(cal);
      return;
    }
    if(status != 207) {
      finish(false, QStringLiteral("HTTP %1").arg(status));
      return;
    }
    const Multistatus ms = parseMultistatus(body);
    if(!ms.ok) {
      queryFull(cal);
      return;
    }
    if(!ms.syncToken.isEmpty()) {
      m_result.syncTokens.insert(cal.toString(), ms.syncToken);
    }
    QStringList changedHrefs;
    for(const Response& r : ms.responses) {
      if(r.status == 404 || r.status == 410) {
        if(!r.href.isEmpty()) {
          m_result.deletedHrefs.append(r.href);
        }
      } else if(r.status >= 200 && r.status < 300 && !r.href.isEmpty()) {
        changedHrefs.append(r.href);
      }
    }
    m_result.incremental = true;
    if(changedHrefs.isEmpty()) {
      queryNext();
      return;
    }
    send("REPORT", cal, 1, calendarMultigetBody(changedHrefs), [this](int mgStatus, const QByteArray& mgBody, const QUrl&, const QString&) {
      if(mgStatus != 207) {
        finish(false, QStringLiteral("HTTP %1").arg(mgStatus));
        return;
      }
      const Multistatus mgMs = parseMultistatus(mgBody);
      if(!mgMs.ok) {
        finish(false, QStringLiteral("notCalDav"));
        return;
      }
      if(!importCalendarData(mgMs.responses).recognised) {
        finish(false, QStringLiteral("invalidData"));
        return;
      }
      m_result.results += mgMs.responses;
      queryNext();
    });
  });
}

void CalDavClient::queryFull(const QUrl& cal) {
  send("REPORT", cal, 1, calendarQueryBody(m_from, m_to), [this](int status, const QByteArray& body, const QUrl&, const QString&) {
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

void CalDavClient::finishWrite(
    bool ok, int status, const QString& error, const QString& etag, const QByteArray& body, const QUrl& url) {
  if(m_done) {
    return;
  }
  m_done = true;
  WriteResult r;
  r.ok = ok;
  r.httpStatus = status;
  r.error = error;
  r.etag = etag;
  r.body = body;
  r.url = url;
  emit writeFinished(r);
}

}  // namespace heap::cal::dav
