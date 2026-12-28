#include "cal/EventSpan.h"
#include "cal/EventZone.h"
#include "cal/GoogleCalendarProvider.h"
#include "cal/IcsSubscription.h"
#include "cal/MeetingLink.h"
#include "integrations/OAuthClients.h"
#include "net/Network.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrlQuery>

namespace heap::cal::google {

namespace {

QString googleResponseToLocal(const QString& status) {
  const QString s = status.trimmed().toLower();
  if(s == QLatin1String("accepted")) {
    return QStringLiteral("accepted");
  }
  if(s == QLatin1String("tentative")) {
    return QStringLiteral("tentative");
  }
  if(s == QLatin1String("declined")) {
    return QStringLiteral("declined");
  }
  if(s == QLatin1String("needsaction")) {
    return QStringLiteral("needsAction");
  }
  return {};
}

QString localResponseToGoogle(const QString& status) {
  const QString s = status.trimmed().toLower();
  if(s == QLatin1String("accepted")) {
    return QStringLiteral("accepted");
  }
  if(s == QLatin1String("tentative")) {
    return QStringLiteral("tentative");
  }
  if(s == QLatin1String("declined")) {
    return QStringLiteral("declined");
  }
  if(s == QLatin1String("needsaction") || s == QLatin1String("needs-action")) {
    return QStringLiteral("needsAction");
  }
  return {};
}

double hourOf(const QTime& t) {
  return t.hour() + (t.minute() / 60.0) + (t.second() / 3600.0);
}

QString extractConferenceUrl(const QJsonObject& obj) {
  const QString hangout = obj.value(QStringLiteral("hangoutLink")).toString().trimmed();
  if(!hangout.isEmpty()) {
    return hangout;
  }
  const QJsonArray eps = obj.value(QStringLiteral("conferenceData")).toObject().value(QStringLiteral("entryPoints")).toArray();
  for(const QJsonValue& v : eps) {
    const QJsonObject ep = v.toObject();
    if(ep.value(QStringLiteral("entryPointType")).toString() == QLatin1String("video")) {
      const QString uri = ep.value(QStringLiteral("uri")).toString().trimmed();
      if(!uri.isEmpty()) {
        return uri;
      }
    }
  }
  return {};
}

CalEvent parseGoogleEvent(const QJsonObject& o, const QString& calendarId, const QString& subId, const QTimeZone& display) {
  CalEvent e;
  const QString remoteId = o.value(QStringLiteral("id")).toString();
  e.id = subId.isEmpty() ? remoteId : subscriptionPrefix(subId) + remoteId;
  e.title = o.value(QStringLiteral("summary")).toString();
  e.type = QStringLiteral("sync");
  e.location = o.value(QStringLiteral("location")).toString();
  e.notes = o.value(QStringLiteral("description")).toString();
  e.url = o.value(QStringLiteral("htmlLink")).toString();
  e.conferenceUrl = extractConferenceUrl(o);
  e.calendarId = calendarId;
  e.etag = o.value(QStringLiteral("etag")).toString();
  e.remoteHref = remoteId;

  const QJsonObject startObj = o.value(QStringLiteral("start")).toObject();
  const QJsonObject endObj = o.value(QStringLiteral("end")).toObject();
  const QString startDateStr = startObj.value(QStringLiteral("date")).toString();
  if(!startDateStr.isEmpty()) {
    e.allDay = true;
    e.date = QDate::fromString(startDateStr, Qt::ISODate);
    const QDate exclEnd = QDate::fromString(endObj.value(QStringLiteral("date")).toString(), Qt::ISODate);
    const QDate last = exclEnd.isValid() && exclEnd > e.date ? exclEnd.addDays(-1) : e.date;
    e.endDate = last == e.date ? QDate() : last;
    e.start = 0.0;
    e.end = 24.0;
  } else {
    const QDateTime sdt = QDateTime::fromString(startObj.value(QStringLiteral("dateTime")).toString(), Qt::ISODateWithMs);
    const QDateTime edt = QDateTime::fromString(endObj.value(QStringLiteral("dateTime")).toString(), Qt::ISODateWithMs);
    const QString tzStr = startObj.value(QStringLiteral("timeZone")).toString();
    const QTimeZone tz = !tzStr.isEmpty() ? QTimeZone(tzStr.toUtf8()) : QTimeZone();
    const QTimeZone wallZone = tz.isValid() ? tz : display;
    const QDateTime s = (sdt.isValid() ? sdt : QDateTime::fromString(startObj.value(QStringLiteral("dateTime")).toString(), Qt::ISODate))
                            .toTimeZone(wallZone);
    QDateTime en = (edt.isValid() ? edt : QDateTime::fromString(endObj.value(QStringLiteral("dateTime")).toString(), Qt::ISODate))
                       .toTimeZone(wallZone);
    if(s.isValid()) {
      if(!en.isValid() || en <= s) {
        en = s.addSecs(3600);
      }
      QDate endD = en.date();
      double endH = hourOf(en.time());
      if(endH <= 0.0 && endD > s.date()) {
        endD = endD.addDays(-1);
        endH = 24.0;
      }
      const Span span = normalizeSpan(s.date(), endD, hourOf(s.time()), endH, false, 1.0 / 60.0);
      e.date = span.date;
      e.endDate = span.endDate == span.date ? QDate() : span.endDate;
      e.start = span.start;
      e.end = span.end;
      if(tz.isValid()) {
        e.tz = QString::fromUtf8(tz.id());
      }
    }
  }

  const QJsonArray rec = o.value(QStringLiteral("recurrence")).toArray();
  for(const QJsonValue& rv : rec) {
    const QString line = rv.toString().trimmed();
    if(line.startsWith(QLatin1String("RRULE:"), Qt::CaseInsensitive)) {
      e.rrule = line.mid(6).trimmed();
      break;
    }
  }

  QStringList flat;
  const QJsonObject org = o.value(QStringLiteral("organizer")).toObject();
  const QString orgEmail = org.value(QStringLiteral("email")).toString().trimmed().toLower();
  if(org.value(QStringLiteral("self")).toBool()) {
    e.response = QStringLiteral("accepted");
  }
  for(const QJsonValue& av : o.value(QStringLiteral("attendees")).toArray()) {
    const QJsonObject ao = av.toObject();
    Attendee a;
    a.email = ao.value(QStringLiteral("email")).toString().trimmed().toLower();
    a.name = ao.value(QStringLiteral("displayName")).toString().trimmed();
    a.partstat = googleResponseToLocal(ao.value(QStringLiteral("responseStatus")).toString());
    a.role = ao.value(QStringLiteral("optional")).toBool() ? QStringLiteral("OPT-PARTICIPANT") : QStringLiteral("REQ-PARTICIPANT");
    a.organizer = ao.value(QStringLiteral("organizer")).toBool() || (!orgEmail.isEmpty() && a.email == orgEmail);
    if(ao.value(QStringLiteral("self")).toBool() && !a.partstat.isEmpty()) {
      e.response = a.partstat;
    }
    const QString label = !a.name.isEmpty() ? a.name : a.email;
    if(!label.isEmpty() && !flat.contains(label)) {
      flat << label;
    }
    if(!a.email.isEmpty() || !a.name.isEmpty()) {
      e.attendeeList.append(a);
    }
  }
  e.attendees = flat.join(QStringLiteral(", "));
  return e;
}

QNetworkRequest authReq(const QUrl& url, const QString& accessToken) {
  QNetworkRequest req(url);
  req.setRawHeader("Authorization", QByteArrayLiteral("Bearer ") + accessToken.toUtf8());
  req.setHeader(QNetworkRequest::ContentTypeHeader, QByteArrayLiteral("application/json; charset=utf-8"));
  req.setTransferTimeout(30 * 1000);
  return req;
}

}  // namespace

bool oauthAvailable() {
#ifdef HEAP_OAUTH_GOOGLE_CLIENT_ID
  return QByteArrayLiteral(HEAP_OAUTH_GOOGLE_CLIENT_ID).size() > 0;
#else
  return false;
#endif
}

QVector<CalendarInfo> parseCalendarList(const QByteArray& json, bool* ok) {
  QJsonParseError err;
  const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
  if(err.error != QJsonParseError::NoError || !doc.isObject()) {
    if(ok != nullptr) {
      *ok = false;
    }
    return {};
  }
  QVector<CalendarInfo> out;
  for(const QJsonValue& v : doc.object().value(QStringLiteral("items")).toArray()) {
    const QJsonObject o = v.toObject();
    CalendarInfo c;
    c.id = o.value(QStringLiteral("id")).toString();
    c.summary = o.value(QStringLiteral("summary")).toString();
    c.backgroundColor = o.value(QStringLiteral("backgroundColor")).toString();
    c.primary = o.value(QStringLiteral("primary")).toBool();
    const QString role = o.value(QStringLiteral("accessRole")).toString();
    c.writable = (role == QLatin1String("owner") || role == QLatin1String("writer"));
    if(!c.id.isEmpty()) {
      out.append(c);
    }
  }
  if(ok != nullptr) {
    *ok = true;
  }
  return out;
}

SyncResult parseEventsPage(const QByteArray& json, const QString& calendarId, const QString& subId, const QTimeZone& display) {
  SyncResult out;
  QJsonParseError err;
  const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
  if(err.error != QJsonParseError::NoError || !doc.isObject()) {
    out.error = QStringLiteral("invalidJson");
    return out;
  }
  const QJsonObject root = doc.object();
  out.nextSyncToken = root.value(QStringLiteral("nextSyncToken")).toString();
  out.nextPageToken = root.value(QStringLiteral("nextPageToken")).toString();
  for(const QJsonValue& v : root.value(QStringLiteral("items")).toArray()) {
    const QJsonObject o = v.toObject();
    const QString remoteId = o.value(QStringLiteral("id")).toString();
    if(remoteId.isEmpty()) {
      continue;
    }
    if(o.value(QStringLiteral("status")).toString().compare(QLatin1String("cancelled"), Qt::CaseInsensitive) == 0) {
      out.deletedIds.append(subId.isEmpty() ? remoteId : subscriptionPrefix(subId) + remoteId);
      continue;
    }
    const CalEvent e = parseGoogleEvent(o, calendarId, subId, display);
    if(e.date.isValid()) {
      out.events.append(e);
    }
  }
  out.ok = true;
  return out;
}

QByteArray eventToGoogleJson(const CalEvent& e, const QTimeZone& display) {
  QJsonObject o;
  o[QStringLiteral("summary")] = e.title;
  if(!e.location.isEmpty()) {
    o[QStringLiteral("location")] = e.location;
  }
  if(!e.notes.isEmpty()) {
    o[QStringLiteral("description")] = e.notes;
  }
  const QDate last = e.endDate.isValid() && e.endDate > e.date ? e.endDate : e.date;
  if(e.allDay) {
    o[QStringLiteral("start")] = QJsonObject{{QStringLiteral("date"), e.date.toString(Qt::ISODate)}};
    o[QStringLiteral("end")] = QJsonObject{{QStringLiteral("date"), last.addDays(1).toString(Qt::ISODate)}};
  } else {
    const QTimeZone z = zoneOf(e).isValid() ? zoneOf(e) : display;
    const QDateTime s = wallInstant(e.date, e.start, z);
    const QDateTime en = wallInstant(last, e.end, z);
    const QString tzId = QString::fromUtf8(z.id());
    o[QStringLiteral("start")] = QJsonObject{{QStringLiteral("dateTime"), s.toString(Qt::ISODate)}, {QStringLiteral("timeZone"), tzId}};
    o[QStringLiteral("end")] = QJsonObject{{QStringLiteral("dateTime"), en.toString(Qt::ISODate)}, {QStringLiteral("timeZone"), tzId}};
  }
  if(!e.rrule.isEmpty()) {
    o[QStringLiteral("recurrence")] = QJsonArray{QStringLiteral("RRULE:") + e.rrule};
  }
  if(!e.attendeeList.isEmpty()) {
    QJsonArray att;
    for(const Attendee& a : e.attendeeList) {
      if(a.email.isEmpty()) {
        continue;
      }
      QJsonObject ao{{QStringLiteral("email"), a.email}};
      if(!a.name.isEmpty()) {
        ao[QStringLiteral("displayName")] = a.name;
      }
      const QString rs = localResponseToGoogle(a.partstat);
      if(!rs.isEmpty()) {
        ao[QStringLiteral("responseStatus")] = rs;
      }
      if(a.role == QLatin1String("OPT-PARTICIPANT")) {
        ao[QStringLiteral("optional")] = true;
      }
      att.append(ao);
    }
    if(!att.isEmpty()) {
      o[QStringLiteral("attendees")] = att;
    }
  }
  return QJsonDocument(o).toJson(QJsonDocument::Compact);
}

QByteArray rsvpPatchJson(const QString& selfEmail, const QString& response, const QVector<Attendee>& existing) {
  const QString status = localResponseToGoogle(response);
  const QString me = selfEmail.trimmed().toLower();
  if(status.isEmpty() || me.isEmpty()) {
    return {};
  }
  QJsonArray att;
  bool found = false;
  for(const Attendee& a : existing) {
    if(a.email.isEmpty()) {
      continue;
    }
    QJsonObject ao{{QStringLiteral("email"), a.email}};
    if(!a.name.isEmpty()) {
      ao[QStringLiteral("displayName")] = a.name;
    }
    if(a.email.compare(me, Qt::CaseInsensitive) == 0) {
      ao[QStringLiteral("responseStatus")] = status;
      found = true;
    } else if(!a.partstat.isEmpty()) {
      ao[QStringLiteral("responseStatus")] = localResponseToGoogle(a.partstat);
    }
    att.append(ao);
  }
  if(!found) {
    att.append(QJsonObject{{QStringLiteral("email"), me}, {QStringLiteral("responseStatus"), status}});
  }
  return QJsonDocument(QJsonObject{{QStringLiteral("attendees"), att}}).toJson(QJsonDocument::Compact);
}

GoogleCalendarClient::GoogleCalendarClient(QObject* parent) : QObject(parent), m_nam(heap::net::Network::instance().createManager(this)) {
}

void GoogleCalendarClient::setBaseUrl(const QUrl& baseUrl) {
  m_baseUrl = baseUrl;
}

void GoogleCalendarClient::listCalendars(const QString& accessToken) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/users/me/calendarList"));
  QNetworkReply* reply = m_nam->get(authReq(url, accessToken));
  connect(reply, &QNetworkReply::finished, this, [this, reply]() {
    reply->deleteLater();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if(status == 401) {
      emit calendarsListed(false, {}, QStringLiteral("auth"));
      return;
    }
    if(reply->error() != QNetworkReply::NoError) {
      emit calendarsListed(false, {}, status > 0 ? QStringLiteral("HTTP %1").arg(status) : reply->errorString());
      return;
    }
    bool ok = false;
    const QVector<CalendarInfo> list = parseCalendarList(reply->readAll(), &ok);
    emit calendarsListed(ok, list, ok ? QString() : QStringLiteral("invalidJson"));
  });
}

void GoogleCalendarClient::fetchEvents(const QString& accessToken,
                                       const QString& calendarId,
                                       const QString& subId,
                                       const QDateTime& from,
                                       const QDateTime& to,
                                       const QString& syncToken,
                                       const QString& pageToken) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/calendars/%1/events").arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId))));
  QUrlQuery q;
  if(!syncToken.isEmpty()) {
    q.addQueryItem(QStringLiteral("syncToken"), syncToken);
  } else {
    q.addQueryItem(QStringLiteral("singleEvents"), QStringLiteral("false"));
    if(from.isValid()) {
      q.addQueryItem(QStringLiteral("timeMin"), from.toUTC().toString(Qt::ISODate));
    }
    if(to.isValid()) {
      q.addQueryItem(QStringLiteral("timeMax"), to.toUTC().toString(Qt::ISODate));
    }
  }
  q.addQueryItem(QStringLiteral("showDeleted"), QStringLiteral("true"));
  if(!pageToken.isEmpty()) {
    q.addQueryItem(QStringLiteral("pageToken"), pageToken);
  }
  url.setQuery(q);
  QNetworkReply* reply = m_nam->get(authReq(url, accessToken));
  connect(reply, &QNetworkReply::finished, this, [this, reply, calendarId, subId]() {
    reply->deleteLater();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if(status == 410) {
      SyncResult r;
      r.httpStatus = 410;
      r.fullSyncRequired = true;
      r.error = QStringLiteral("syncTokenExpired");
      emit eventsFetched(r);
      return;
    }
    if(status == 401) {
      SyncResult r;
      r.httpStatus = 401;
      r.error = QStringLiteral("auth");
      emit eventsFetched(r);
      return;
    }
    if(reply->error() != QNetworkReply::NoError) {
      SyncResult r;
      r.httpStatus = status;
      r.error = status > 0 ? QStringLiteral("HTTP %1").arg(status) : reply->errorString();
      emit eventsFetched(r);
      return;
    }
    SyncResult r = parseEventsPage(reply->readAll(), calendarId, subId);
    r.httpStatus = status;
    emit eventsFetched(r);
  });
}

void GoogleCalendarClient::createEvent(const QString& accessToken, const QString& calendarId, const CalEvent& event) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/calendars/%1/events").arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId))));
  QNetworkReply* reply = m_nam->post(authReq(url, accessToken), eventToGoogleJson(event));
  connect(reply, &QNetworkReply::finished, this, [this, reply, calendarId]() {
    reply->deleteLater();
    WriteResult wr;
    wr.httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if(reply->error() != QNetworkReply::NoError) {
      wr.error = wr.httpStatus > 0 ? QStringLiteral("HTTP %1").arg(wr.httpStatus) : reply->errorString();
      emit writeFinished(wr);
      return;
    }
    const QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();
    wr.ok = true;
    wr.event = parseGoogleEvent(o, calendarId, QString(), QTimeZone::systemTimeZone());
    wr.eventId = wr.event.id;
    wr.etag = wr.event.etag;
    emit writeFinished(wr);
  });
}

void GoogleCalendarClient::updateEvent(const QString& accessToken,
                                       const QString& calendarId,
                                       const QString& remoteEventId,
                                       const CalEvent& event) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() +
              QStringLiteral("/calendars/%1/events/%2")
                  .arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId)), QString::fromUtf8(QUrl::toPercentEncoding(remoteEventId))));
  QNetworkRequest req = authReq(url, accessToken);
  if(!event.etag.isEmpty()) {
    req.setRawHeader("If-Match", event.etag.toUtf8());
  }
  QNetworkReply* reply = m_nam->sendCustomRequest(req, "PATCH", eventToGoogleJson(event));
  connect(reply, &QNetworkReply::finished, this, [this, reply, calendarId]() {
    reply->deleteLater();
    WriteResult wr;
    wr.httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if(reply->error() != QNetworkReply::NoError) {
      wr.error = wr.httpStatus == 412 ? QStringLiteral("conflict")
                                      : (wr.httpStatus > 0 ? QStringLiteral("HTTP %1").arg(wr.httpStatus) : reply->errorString());
      emit writeFinished(wr);
      return;
    }
    const QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();
    wr.ok = true;
    wr.event = parseGoogleEvent(o, calendarId, QString(), QTimeZone::systemTimeZone());
    wr.eventId = wr.event.id;
    wr.etag = wr.event.etag;
    emit writeFinished(wr);
  });
}

void GoogleCalendarClient::deleteEvent(const QString& accessToken,
                                       const QString& calendarId,
                                       const QString& remoteEventId,
                                       const QString& etag) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() +
              QStringLiteral("/calendars/%1/events/%2")
                  .arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId)), QString::fromUtf8(QUrl::toPercentEncoding(remoteEventId))));
  QNetworkRequest req = authReq(url, accessToken);
  if(!etag.isEmpty()) {
    req.setRawHeader("If-Match", etag.toUtf8());
  }
  QNetworkReply* reply = m_nam->deleteResource(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply, remoteEventId]() {
    reply->deleteLater();
    WriteResult wr;
    wr.httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    wr.ok = (wr.httpStatus >= 200 && wr.httpStatus < 300) || wr.httpStatus == 404 || wr.httpStatus == 410;
    wr.eventId = remoteEventId;
    if(!wr.ok) {
      wr.error = wr.httpStatus > 0 ? QStringLiteral("HTTP %1").arg(wr.httpStatus) : reply->errorString();
    }
    emit writeFinished(wr);
  });
}

void GoogleCalendarClient::rsvpEvent(const QString& accessToken,
                                     const QString& calendarId,
                                     const QString& remoteEventId,
                                     const QString& selfEmail,
                                     const QString& response,
                                     const QVector<Attendee>& existing) {
  const QByteArray payload = rsvpPatchJson(selfEmail, response, existing);
  if(payload.isEmpty()) {
    WriteResult wr;
    wr.error = QStringLiteral("invalidRsvp");
    emit writeFinished(wr);
    return;
  }
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() +
              QStringLiteral("/calendars/%1/events/%2")
                  .arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId)), QString::fromUtf8(QUrl::toPercentEncoding(remoteEventId))));
  QNetworkReply* reply = m_nam->sendCustomRequest(authReq(url, accessToken), "PATCH", payload);
  connect(reply, &QNetworkReply::finished, this, [this, reply, calendarId]() {
    reply->deleteLater();
    WriteResult wr;
    wr.httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if(reply->error() != QNetworkReply::NoError) {
      wr.error = wr.httpStatus > 0 ? QStringLiteral("HTTP %1").arg(wr.httpStatus) : reply->errorString();
      emit writeFinished(wr);
      return;
    }
    const QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();
    wr.ok = true;
    wr.event = parseGoogleEvent(o, calendarId, QString(), QTimeZone::systemTimeZone());
    wr.eventId = wr.event.id;
    wr.etag = wr.event.etag;
    emit writeFinished(wr);
  });
}

}  // namespace heap::cal::google
