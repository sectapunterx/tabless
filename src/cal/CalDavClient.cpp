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
    if(!reply->property("negotiate").toBool() || reply->property("authTried").toBool() || m_user.isEmpty()) {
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
                         const QList<QUrl>& known,
                         bool discoverWrites) {
  m_discoverWrites = discoverWrites;
  m_writing = false;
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

void CalDavClient::send(const QByteArray& verb,
                        const QUrl& url,
                        int depth,
                        const QByteArray& body,
                        const Done& done,
                        int redirects,
                        bool challenged,
                        bool basic) {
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
  if(depth >= 0) {
    req.setRawHeader("Depth", QByteArray::number(depth));
    req.setHeader(QNetworkRequest::ContentTypeHeader, QByteArrayLiteral("application/xml; charset=utf-8"));
  }
  if(verb == "PUT") {
    req.setRawHeader("If-Match", m_ifMatch);
    req.setHeader(QNetworkRequest::ContentTypeHeader, QByteArrayLiteral("text/calendar; charset=utf-8"));
  }
  if(verb == "GET") {
    req.setRawHeader("Cache-Control", "no-cache");
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
  }
  req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("Tabless/%1").arg(QString::fromLatin1(kVersion)));
  req.setTransferTimeout(30 * 1000);
  // Qt may try to resend a custom verb on a socket the server has already
  // closed after its 401. Finish that challenge before answering Basic on
  // a fresh request. The header only goes to the exact challenged URL.
  if(basic && mayAuthenticate(url)) {
    req.setRawHeader("Authorization", QByteArrayLiteral("Basic ") + (m_user + ":" + m_password).toUtf8().toBase64());
  }
  QNetworkReply* reply = verb == "GET" ? m_nam->get(req) : m_nam->sendCustomRequest(req, verb, body);
  reply->setProperty("negotiate", challenged && !basic);
  connect(reply, &QNetworkReply::downloadProgress, reply, [this, reply](qint64 received, qint64) {
    if(m_bytes + received > kMaxBytes) {
      reply->setProperty("tooBig", true);
      reply->abort();
    }
  });
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, verb, depth, body, redirects, challenged]() {
    reply->deleteLater();
    if(m_done) {
      return;
    }
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    m_result.httpStatus = status;
    m_etag = QString::fromLatin1(reply->rawHeader("ETag")).trimmed();
    if(verb == "OPTIONS") {
      m_autoSchedule = false;
      for(const auto& token : reply->rawHeader("DAV").split(',')) {
        if(token.trimmed().toLower() == "calendar-auto-schedule") {
          m_autoSchedule = true;
        }
      }
    }
    if(reply->property("tooBig").toBool()) {
      finish(false, QStringLiteral("tooBig"));
      return;
    }
    if(reply->property("plainHttp").toBool()) {
      finish(false, QStringLiteral("plainHttp"));
      return;
    }
    if(status == 401 || reply->error() == QNetworkReply::AuthenticationRequiredError) {
      if(status == 401 && !challenged && !m_user.isEmpty() && sameOrigin(m_address, reply->url())) {
        if(!mayAuthenticate(reply->url())) {
          finish(false, QStringLiteral("plainHttp"));
          return;
        }
        // A 401 rejects the request. Never retry an interrupted write.
        const QByteArray challenge = reply->rawHeader("WWW-Authenticate").trimmed().toLower();
        if(!challenge.isEmpty()) {
          const bool onlyBasic = challenge.startsWith("basic ") && !challenge.contains("digest ") && !challenge.contains("negotiate") &&
                                 !challenge.contains("ntlm");
          send(verb, reply->url(), depth, body, done, redirects, true, onlyBasic);
          return;
        }
      }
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
      if(m_writing) {
        finish(false, QStringLiteral("conflict"));
        return;
      }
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
  send("REPORT", cal, 1, calendarQueryBody(m_from, m_to), [this](int status, const QByteArray& body, const QUrl& finalUrl) {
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
    const auto first = m_result.results.size();
    QSet<QUrl> principals;
    for(auto r : ms.responses) {
      const auto url = resolve(finalUrl, r.href);
      if(calendarMember(finalUrl, url)) {
        r.resource = url;
      } else {
        r.writeContent = false;
      }
      const auto principal = resolve(finalUrl, r.principal);
      if(r.writeContent && !r.principal.isEmpty() && !r.owner.isEmpty() && sameOrigin(m_address, principal) &&
         resolve(finalUrl, r.owner) == principal) {
        principals.insert(principal);
      }
      m_result.results.append(r);
    }
    if(m_discoverWrites && principals.size() == 1) {
      discoverScheduling(finalUrl, *principals.constBegin(), first);
    } else {
      queryNext();
    }
  });
}

namespace {
Response exactProperties(const QUrl& requested, const QUrl& finalUrl, int status, const QByteArray& body) {
  if(status != 207 || requested != finalUrl) {
    return {};
  }
  const auto parsed = parseMultistatus(body);
  if(!parsed.ok || parsed.responses.size() != 1) {
    return {};
  }
  const auto& item = parsed.responses.first();
  return item.status == 200 && resolve(requested, item.href) == requested ? item : Response{};
}

QString failureReason(int status) {
  if(status == 404 || status == 409 || status == 412) {
    return "conflict";
  }
  if(status == 403 || status == 405) {
    return "noRights";
  }
  return "unconfirmed";
}
}  // namespace

void CalDavClient::discoverScheduling(const QUrl& cal, const QUrl& principal, qsizetype first) {
  // RFC 6638. A write permission alone does not grant authority to send.
  send("OPTIONS", cal, -1, {}, [this, cal, principal, first](int status, const QByteArray&, const QUrl& finalUrl) {
    if(status < 200 || status >= 300 || !m_autoSchedule || finalUrl != cal) {
      queryNext();
      return;
    }
    send("PROPFIND", principal, 0, discoveryBody(), [this, cal, principal, first](int code, const QByteArray& body, const QUrl& url) {
      const auto actor = exactProperties(principal, url, code, body);
      const auto outbox = resolve(principal, actor.outbox);
      if(actor.addresses.isEmpty() || actor.outbox.isEmpty() || !sameOrigin(m_address, outbox)) {
        queryNext();
        return;
      }
      send("PROPFIND",
           outbox,
           0,
           discoveryBody(),
           [this, first, cal, principal, actor, outbox](int s, const QByteArray& xml, const QUrl& u) {
             const auto rights = exactProperties(outbox, u, s, xml);
             for(qsizetype i = first; i < m_result.results.size(); ++i) {
               auto& r = m_result.results[i];
               if(resolve(cal, r.owner) != principal || resolve(cal, r.principal) != principal) {
                 continue;
               }
               r.autoSchedule = true;
               r.addresses = actor.addresses;
               r.sendReply = rights.sendReply;
               r.sendInvite = rights.sendInvite;
             }
             queryNext();
           });
    });
  });
}

void CalDavClient::submit(const QUrl& address,
                          const QString& user,
                          const QString& password,
                          const QVariantMap& target,
                          const QString& action,
                          const QDateTime& localStart) {
  m_address = address;
  m_user = user;
  m_password = password;
  m_result = {};
  m_result.user = user;
  m_result.host = address.host();
  m_writing = true;
  m_bytes = 0;
  m_done = false;
  const auto resource = target.value("resource").toUrl();
  const auto etag = target.value("etag").toString();
  if(!strongEtag(etag) || !mayAuthenticate(resource) || !sameOrigin(address, resource) || !resource.userInfo().isEmpty() ||
     user.isEmpty() || !target.value("actions").toStringList().contains(action)) {
    QMetaObject::invokeMethod(
        this,
        [this]() {
          finish(false, "noRights");
        },
        Qt::QueuedConnection);
    return;
  }
  // GET the full representation before patching. Never PUT an abbreviated
  // REPORT or reconstruct a calendar from the display model.
  send("GET", resource, -1, {}, [this, resource, action, localStart, target, etag](int status, const QByteArray& original, const QUrl&) {
    if(status != 200) {
      finish(false, failureReason(status));
      return;
    }
    if(m_etag != etag) {
      finish(false, "conflict");
      return;
    }
    const auto updated = changedCalendar(original, target, action, localStart);
    if(updated.isEmpty()) {
      finish(false, "conflict");
      return;
    }
    m_ifMatch = etag.toLatin1();
    send("PUT", resource, -1, updated, [this, resource, target, action, localStart](int code, const QByteArray&, const QUrl&) {
      if(code != 200 && code != 204) {
        finish(false, failureReason(code));
        return;
      }
      send("GET", resource, -1, {}, [this, target, action, localStart](int reply, const QByteArray& current, const QUrl&) {
        if(reply != 200 || !verifyChange(current, target, action, localStart)) {
          finish(false, "unconfirmed");
          return;
        }
        finish(true);
      });
    });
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
