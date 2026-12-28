#include "cal/EventSpan.h"
#include "cal/EventZone.h"
#include "cal/GraphCalendarProvider.h"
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

namespace heap::cal::graph {

namespace {

QString graphResponseToLocal(const QString& status) {
  const QString s = status.trimmed().toLower();
  if(s == QLatin1String("accepted") || s == QLatin1String("organizer")) {
    return QStringLiteral("accepted");
  }
  if(s == QLatin1String("tentativelyaccepted") || s == QLatin1String("tentative")) {
    return QStringLiteral("tentative");
  }
  if(s == QLatin1String("declined")) {
    return QStringLiteral("declined");
  }
  if(s == QLatin1String("notresponded") || s == QLatin1String("none")) {
    return QStringLiteral("needsAction");
  }
  return {};
}

QString graphColorToHex(const QString& color) {
  const QString c = color.trimmed().toLower();
  if(c == QLatin1String("lightblue")) {
    return QStringLiteral("#4f8df7");
  }
  if(c == QLatin1String("lightgreen")) {
    return QStringLiteral("#3fb950");
  }
  if(c == QLatin1String("lightorange")) {
    return QStringLiteral("#f0883e");
  }
  if(c == QLatin1String("lightgray")) {
    return QStringLiteral("#8b949e");
  }
  if(c == QLatin1String("lightyellow")) {
    return QStringLiteral("#d29922");
  }
  if(c == QLatin1String("lightteal")) {
    return QStringLiteral("#39c5cf");
  }
  if(c == QLatin1String("lightpink") || c == QLatin1String("lightred")) {
    return QStringLiteral("#f85149");
  }
  if(c == QLatin1String("lightpurple")) {
    return QStringLiteral("#a371f7");
  }
  if(c.startsWith(QLatin1Char('#')) && c.size() == 7) {
    return c;
  }
  return {};
}

double hourOf(const QTime& t) {
  return t.hour() + (t.minute() / 60.0) + (t.second() / 3600.0);
}

QDateTime parseGraphDateTime(const QJsonObject& obj, const QTimeZone& display, QTimeZone* outZone = nullptr) {
  const QString dtStr = obj.value(QStringLiteral("dateTime")).toString();
  const QString tzStr = obj.value(QStringLiteral("timeZone")).toString();
  QTimeZone tz;
  if(tzStr.compare(QLatin1String("UTC"), Qt::CaseInsensitive) == 0) {
    tz = QTimeZone::utc();
  } else if(!tzStr.isEmpty()) {
    tz = QTimeZone(tzStr.toUtf8());
    if(!tz.isValid()) {
      const QByteArray iana = QTimeZone::windowsIdToDefaultIanaId(tzStr.toUtf8());
      if(!iana.isEmpty()) {
        tz = QTimeZone(iana);
      }
    }
  }
  if(outZone != nullptr) {
    *outZone = tz;
  }
  QDateTime dt = QDateTime::fromString(dtStr, Qt::ISODateWithMs);
  if(!dt.isValid()) {
    dt = QDateTime::fromString(dtStr, Qt::ISODate);
  }
  if(!dt.isValid()) {
    return {};
  }
  const QTimeZone srcZone = tz.isValid() ? tz : QTimeZone::utc();
  return QDateTime(dt.date(), dt.time(), srcZone).toTimeZone(display);
}

CalEvent parseGraphEvent(const QJsonObject& o, const QString& calendarId, const QString& subId, const QTimeZone& display) {
  CalEvent e;
  const QString remoteId = o.value(QStringLiteral("id")).toString();
  e.id = subId.isEmpty() ? remoteId : subscriptionPrefix(subId) + remoteId;
  e.title = o.value(QStringLiteral("subject")).toString();
  e.type = QStringLiteral("sync");
  e.location = o.value(QStringLiteral("location")).toObject().value(QStringLiteral("displayName")).toString();
  e.notes = o.value(QStringLiteral("bodyPreview")).toString();
  e.url = o.value(QStringLiteral("webLink")).toString();
  e.conferenceUrl = o.value(QStringLiteral("onlineMeeting")).toObject().value(QStringLiteral("joinUrl")).toString().trimmed();
  if(e.conferenceUrl.isEmpty()) {
    e.conferenceUrl = o.value(QStringLiteral("onlineMeetingUrl")).toString().trimmed();
  }
  e.calendarId = calendarId;
  e.etag = o.value(QStringLiteral("@odata.etag")).toString();
  e.remoteHref = remoteId;
  e.response = graphResponseToLocal(o.value(QStringLiteral("responseStatus")).toObject().value(QStringLiteral("response")).toString());
  e.allDay = o.value(QStringLiteral("isAllDay")).toBool();

  QTimeZone srcTz;
  const QDateTime s = parseGraphDateTime(o.value(QStringLiteral("start")).toObject(), display, &srcTz);
  QDateTime en = parseGraphDateTime(o.value(QStringLiteral("end")).toObject(), display);
  if(s.isValid()) {
    if(e.allDay) {
      e.date =
          QDate::fromString(o.value(QStringLiteral("start")).toObject().value(QStringLiteral("dateTime")).toString().left(10), Qt::ISODate);
      const QDate excl =
          QDate::fromString(o.value(QStringLiteral("end")).toObject().value(QStringLiteral("dateTime")).toString().left(10), Qt::ISODate);
      const QDate last = excl.isValid() && excl > e.date ? excl.addDays(-1) : e.date;
      e.endDate = last == e.date ? QDate() : last;
      e.start = 0.0;
      e.end = 24.0;
    } else {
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
      if(display.isValid()) {
        e.tz = QString::fromUtf8(display.id());
      }
    }
  }

  QStringList flat;
  const QJsonObject orgEmailObj = o.value(QStringLiteral("organizer")).toObject().value(QStringLiteral("emailAddress")).toObject();
  const QString orgEmail = orgEmailObj.value(QStringLiteral("address")).toString().trimmed().toLower();
  if(!orgEmail.isEmpty()) {
    Attendee org;
    org.email = orgEmail;
    org.name = orgEmailObj.value(QStringLiteral("name")).toString().trimmed();
    org.partstat = QStringLiteral("accepted");
    org.role = QStringLiteral("CHAIR");
    org.organizer = true;
    e.attendeeList.append(org);
    const QString label = !org.name.isEmpty() ? org.name : org.email;
    if(!label.isEmpty()) {
      flat << label;
    }
  }
  for(const QJsonValue& av : o.value(QStringLiteral("attendees")).toArray()) {
    const QJsonObject ao = av.toObject();
    const QJsonObject ea = ao.value(QStringLiteral("emailAddress")).toObject();
    Attendee a;
    a.email = ea.value(QStringLiteral("address")).toString().trimmed().toLower();
    a.name = ea.value(QStringLiteral("name")).toString().trimmed();
    a.partstat = graphResponseToLocal(ao.value(QStringLiteral("status")).toObject().value(QStringLiteral("response")).toString());
    const QString type = ao.value(QStringLiteral("type")).toString().toLower();
    a.role = type == QLatin1String("optional") ? QStringLiteral("OPT-PARTICIPANT") : QStringLiteral("REQ-PARTICIPANT");
    a.organizer = (!orgEmail.isEmpty() && a.email == orgEmail);
    if(a.organizer) {
      continue;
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
#ifdef HEAP_OAUTH_MICROSOFT_CLIENT_ID
  return QByteArrayLiteral(HEAP_OAUTH_MICROSOFT_CLIENT_ID).size() > 0;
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
  for(const QJsonValue& v : doc.object().value(QStringLiteral("value")).toArray()) {
    const QJsonObject o = v.toObject();
    CalendarInfo c;
    c.id = o.value(QStringLiteral("id")).toString();
    c.name = o.value(QStringLiteral("name")).toString();
    c.color = graphColorToHex(o.value(QStringLiteral("hexColor")).toString().isEmpty() ? o.value(QStringLiteral("color")).toString()
                                                                                       : o.value(QStringLiteral("hexColor")).toString());
    c.isDefault = o.value(QStringLiteral("isDefaultCalendar")).toBool();
    c.canEdit = o.value(QStringLiteral("canEdit")).toBool();
    if(!c.id.isEmpty()) {
      out.append(c);
    }
  }
  if(ok != nullptr) {
    *ok = true;
  }
  return out;
}

SyncResult parseEventsDelta(const QByteArray& json, const QString& calendarId, const QString& subId, const QTimeZone& display) {
  SyncResult out;
  QJsonParseError err;
  const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
  if(err.error != QJsonParseError::NoError || !doc.isObject()) {
    out.error = QStringLiteral("invalidJson");
    return out;
  }
  const QJsonObject root = doc.object();
  out.deltaLink = root.value(QStringLiteral("@odata.deltaLink")).toString();
  out.nextLink = root.value(QStringLiteral("@odata.nextLink")).toString();
  for(const QJsonValue& v : root.value(QStringLiteral("value")).toArray()) {
    const QJsonObject o = v.toObject();
    const QString remoteId = o.value(QStringLiteral("id")).toString();
    if(remoteId.isEmpty()) {
      continue;
    }
    if(o.contains(QStringLiteral("@removed")) || o.value(QStringLiteral("isCancelled")).toBool()) {
      out.deletedIds.append(subId.isEmpty() ? remoteId : subscriptionPrefix(subId) + remoteId);
      continue;
    }
    const CalEvent e = parseGraphEvent(o, calendarId, subId, display);
    if(e.date.isValid()) {
      out.events.append(e);
    }
  }
  out.ok = true;
  return out;
}

QByteArray eventToGraphJson(const CalEvent& e, const QTimeZone& display) {
  QJsonObject o;
  o[QStringLiteral("subject")] = e.title;
  if(!e.location.isEmpty()) {
    o[QStringLiteral("location")] = QJsonObject{{QStringLiteral("displayName"), e.location}};
  }
  if(!e.notes.isEmpty()) {
    o[QStringLiteral("body")] = QJsonObject{{QStringLiteral("contentType"), QStringLiteral("text")}, {QStringLiteral("content"), e.notes}};
  }
  const QDate last = e.endDate.isValid() && e.endDate > e.date ? e.endDate : e.date;
  if(e.allDay) {
    o[QStringLiteral("isAllDay")] = true;
    o[QStringLiteral("start")] = QJsonObject{{QStringLiteral("dateTime"), e.date.toString(Qt::ISODate) + QStringLiteral("T00:00:00")},
                                             {QStringLiteral("timeZone"), QStringLiteral("UTC")}};
    o[QStringLiteral("end")] =
        QJsonObject{{QStringLiteral("dateTime"), last.addDays(1).toString(Qt::ISODate) + QStringLiteral("T00:00:00")},
                    {QStringLiteral("timeZone"), QStringLiteral("UTC")}};
  } else {
    const QTimeZone z = zoneOf(e).isValid() ? zoneOf(e) : display;
    const QDateTime s = wallInstant(e.date, e.start, z);
    const QDateTime en = wallInstant(last, e.end, z);
    const QString tzId = QString::fromUtf8(z.id());
    o[QStringLiteral("isAllDay")] = false;
    o[QStringLiteral("start")] =
        QJsonObject{{QStringLiteral("dateTime"), s.toString(QStringLiteral("yyyy-MM-dd'T'HH:mm:ss"))}, {QStringLiteral("timeZone"), tzId}};
    o[QStringLiteral("end")] =
        QJsonObject{{QStringLiteral("dateTime"), en.toString(QStringLiteral("yyyy-MM-dd'T'HH:mm:ss"))}, {QStringLiteral("timeZone"), tzId}};
  }
  return QJsonDocument(o).toJson(QJsonDocument::Compact);
}

QString rsvpActionPath(const QString& response) {
  const QString r = response.trimmed().toLower();
  if(r == QLatin1String("accepted")) {
    return QStringLiteral("accept");
  }
  if(r == QLatin1String("tentative")) {
    return QStringLiteral("tentativelyAccept");
  }
  if(r == QLatin1String("declined")) {
    return QStringLiteral("decline");
  }
  return {};
}

GraphCalendarClient::GraphCalendarClient(QObject* parent) : QObject(parent), m_nam(heap::net::Network::instance().createManager(this)) {
}

void GraphCalendarClient::setBaseUrl(const QUrl& baseUrl) {
  m_baseUrl = baseUrl;
}

void GraphCalendarClient::listCalendars(const QString& accessToken) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/me/calendars"));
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

void GraphCalendarClient::fetchEvents(const QString& accessToken,
                                      const QString& calendarId,
                                      const QString& subId,
                                      const QDateTime& from,
                                      const QDateTime& to,
                                      const QString& deltaOrNextLink) {
  QUrl url;
  if(!deltaOrNextLink.isEmpty()) {
    url = QUrl(deltaOrNextLink);
  } else {
    url = m_baseUrl;
    url.setPath(m_baseUrl.path() +
                QStringLiteral("/me/calendars/%1/calendarView/delta").arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId))));
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("startDateTime"), from.toUTC().toString(Qt::ISODate));
    q.addQueryItem(QStringLiteral("endDateTime"), to.toUTC().toString(Qt::ISODate));
    url.setQuery(q);
  }
  QNetworkReply* reply = m_nam->get(authReq(url, accessToken));
  connect(reply, &QNetworkReply::finished, this, [this, reply, calendarId, subId]() {
    reply->deleteLater();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if(status == 410) {
      SyncResult r;
      r.httpStatus = 410;
      r.fullSyncRequired = true;
      r.error = QStringLiteral("deltaLinkExpired");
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
    SyncResult r = parseEventsDelta(reply->readAll(), calendarId, subId);
    r.httpStatus = status;
    emit eventsFetched(r);
  });
}

void GraphCalendarClient::createEvent(const QString& accessToken, const QString& calendarId, const CalEvent& event) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/me/calendars/%1/events").arg(QString::fromUtf8(QUrl::toPercentEncoding(calendarId))));
  QNetworkReply* reply = m_nam->post(authReq(url, accessToken), eventToGraphJson(event));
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
    wr.event = parseGraphEvent(o, calendarId, QString(), QTimeZone::systemTimeZone());
    wr.eventId = wr.event.id;
    wr.etag = wr.event.etag;
    emit writeFinished(wr);
  });
}

void GraphCalendarClient::updateEvent(const QString& accessToken,
                                      const QString& calendarId,
                                      const QString& remoteEventId,
                                      const CalEvent& event) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/me/events/%1").arg(QString::fromUtf8(QUrl::toPercentEncoding(remoteEventId))));
  QNetworkReply* reply = m_nam->sendCustomRequest(authReq(url, accessToken), "PATCH", eventToGraphJson(event));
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
    wr.event = parseGraphEvent(o, calendarId, QString(), QTimeZone::systemTimeZone());
    wr.eventId = wr.event.id;
    wr.etag = wr.event.etag;
    emit writeFinished(wr);
  });
}

void GraphCalendarClient::deleteEvent(const QString& accessToken, const QString& /*calendarId*/, const QString& remoteEventId) {
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/me/events/%1").arg(QString::fromUtf8(QUrl::toPercentEncoding(remoteEventId))));
  QNetworkReply* reply = m_nam->deleteResource(authReq(url, accessToken));
  connect(reply, &QNetworkReply::finished, this, [this, reply, remoteEventId]() {
    reply->deleteLater();
    WriteResult wr;
    wr.httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    wr.ok = (wr.httpStatus >= 200 && wr.httpStatus < 300) || wr.httpStatus == 404;
    wr.eventId = remoteEventId;
    if(!wr.ok) {
      wr.error = wr.httpStatus > 0 ? QStringLiteral("HTTP %1").arg(wr.httpStatus) : reply->errorString();
    }
    emit writeFinished(wr);
  });
}

void GraphCalendarClient::rsvpEvent(
    const QString& accessToken, const QString& remoteEventId, const QString& response, const QString& comment, bool sendResponse) {
  const QString action = rsvpActionPath(response);
  if(action.isEmpty()) {
    WriteResult wr;
    wr.error = QStringLiteral("invalidRsvp");
    emit writeFinished(wr);
    return;
  }
  QUrl url = m_baseUrl;
  url.setPath(m_baseUrl.path() + QStringLiteral("/me/events/%1/%2").arg(QString::fromUtf8(QUrl::toPercentEncoding(remoteEventId)), action));
  QJsonObject body{{QStringLiteral("sendResponse"), sendResponse}};
  if(!comment.isEmpty()) {
    body[QStringLiteral("comment")] = comment;
  }
  QNetworkReply* reply = m_nam->post(authReq(url, accessToken), QJsonDocument(body).toJson(QJsonDocument::Compact));
  connect(reply, &QNetworkReply::finished, this, [this, reply, remoteEventId]() {
    reply->deleteLater();
    WriteResult wr;
    wr.httpStatus = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    wr.ok = wr.httpStatus >= 200 && wr.httpStatus < 300;
    wr.eventId = remoteEventId;
    if(!wr.ok) {
      wr.error = wr.httpStatus > 0 ? QStringLiteral("HTTP %1").arg(wr.httpStatus) : reply->errorString();
    }
    emit writeFinished(wr);
  });
}

}  // namespace heap::cal::graph
