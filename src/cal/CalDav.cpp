#include "cal/CalDav.h"

#include <QHostAddress>
#include <QXmlStreamReader>

namespace heap::cal::dav {

namespace {

constexpr QLatin1StringView kDav("DAV:");
constexpr QLatin1StringView kCalDav("urn:ietf:params:xml:ns:caldav");

int statusCode(const QString& line) {
  // "HTTP/1.1 200 OK"
  const QStringList parts = line.trimmed().split(QLatin1Char(' '), Qt::SkipEmptyParts);
  return parts.size() >= 2 ? parts.at(1).toInt() : 0;
}

// The text of the first <d:href> inside the current element; leaves the
// reader at the element's end.
QString hrefInside(QXmlStreamReader& xml) {
  QString href;
  const QString endName = xml.name().toString();
  while(!xml.atEnd()) {
    xml.readNext();
    if(xml.isStartElement() && xml.name() == QLatin1String("href") && xml.namespaceUri() == kDav && href.isEmpty()) {
      href = xml.readElementText().trimmed();
    } else if(xml.isEndElement() && xml.name() == endName) {
      break;
    }
  }
  return href;
}

struct PropStat {
  int status = 0;
  bool collection = false;
  bool calendar = false;
  bool componentSetSeen = false;
  bool hasEvents = false;
  QString displayName;
  QString principal;
  QString home;
  QString calendarData;
};

PropStat readPropStat(QXmlStreamReader& xml) {
  PropStat ps;
  while(!xml.atEnd()) {
    xml.readNext();
    if(xml.isEndElement() && xml.name() == QLatin1String("propstat")) {
      break;
    }
    if(!xml.isStartElement()) {
      continue;
    }
    const QStringView name = xml.name();
    const QStringView ns = xml.namespaceUri();
    if(ns == kDav && name == QLatin1String("status")) {
      ps.status = statusCode(xml.readElementText());
    } else if(ns == kDav && name == QLatin1String("displayname")) {
      ps.displayName = xml.readElementText().trimmed();
    } else if(ns == kDav && name == QLatin1String("current-user-principal")) {
      ps.principal = hrefInside(xml);
    } else if(ns == kCalDav && name == QLatin1String("calendar-home-set")) {
      ps.home = hrefInside(xml);
    } else if(ns == kDav && name == QLatin1String("collection")) {
      ps.collection = true;
    } else if(ns == kCalDav && name == QLatin1String("calendar")) {
      ps.calendar = true;  // inside <d:resourcetype>
    } else if(ns == kCalDav && name == QLatin1String("supported-calendar-component-set")) {
      ps.componentSetSeen = true;
    } else if(ns == kCalDav && name == QLatin1String("comp")) {
      if(xml.attributes().value(QStringLiteral("name")).compare(QLatin1String("VEVENT"), Qt::CaseInsensitive) == 0) {
        ps.hasEvents = true;
      }
    } else if(ns == kCalDav && name == QLatin1String("calendar-data")) {
      ps.calendarData = xml.readElementText();
    }
  }
  return ps;
}

Response readResponse(QXmlStreamReader& xml) {
  Response r;
  int responseStatus = 0;
  bool okSeen = false;
  while(!xml.atEnd()) {
    xml.readNext();
    if(xml.isEndElement() && xml.name() == QLatin1String("response")) {
      break;
    }
    if(!xml.isStartElement() || xml.namespaceUri() != kDav) {
      continue;
    }
    if(xml.name() == QLatin1String("href") && r.href.isEmpty()) {
      r.href = xml.readElementText().trimmed();
    } else if(xml.name() == QLatin1String("status")) {
      responseStatus = statusCode(xml.readElementText());
    } else if(xml.name() == QLatin1String("propstat")) {
      const PropStat ps = readPropStat(xml);
      // The 404 propstat lists what the server does not have; only a 2xx one
      // says what the resource is.
      if(ps.status >= 200 && ps.status < 300) {
        okSeen = true;
        r.status = ps.status;
        r.collection = r.collection || ps.collection;
        r.calendar = r.calendar || ps.calendar;
        if(ps.componentSetSeen) {
          r.holdsEvents = ps.hasEvents;
        }
        if(!ps.displayName.isEmpty()) {
          r.displayName = ps.displayName;
        }
        if(!ps.principal.isEmpty()) {
          r.principal = ps.principal;
        }
        if(!ps.home.isEmpty()) {
          r.home = ps.home;
        }
        if(!ps.calendarData.isEmpty()) {
          r.calendarData = ps.calendarData;
        }
      } else if(!okSeen) {
        r.status = ps.status;
      }
    }
  }
  if(!okSeen && responseStatus > 0) {
    r.status = responseStatus;
  }
  return r;
}

QString normalizedPath(const QUrl& u) {
  QString p = u.path(QUrl::FullyDecoded);
  if(!p.endsWith(QLatin1Char('/'))) {
    p += QLatin1Char('/');
  }
  return p;
}

}  // namespace

QByteArray discoveryBody() {
  return QByteArrayLiteral(
      "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
      "<d:propfind xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\n"
      "  <d:prop>\n"
      "    <d:resourcetype/>\n"
      "    <d:displayname/>\n"
      "    <d:current-user-principal/>\n"
      "    <c:calendar-home-set/>\n"
      "    <c:supported-calendar-component-set/>\n"
      "  </d:prop>\n"
      "</d:propfind>\n");
}

QString utcStamp(const QDateTime& t) {
  return t.toUTC().toString(QStringLiteral("yyyyMMdd'T'HHmmss'Z'"));
}

QByteArray calendarQueryBody(const QDateTime& from, const QDateTime& to) {
  return QStringLiteral(
             "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
             "<c:calendar-query xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\n"
             "  <d:prop>\n"
             "    <d:getetag/>\n"
             "    <c:calendar-data/>\n"
             "  </d:prop>\n"
             "  <c:filter>\n"
             "    <c:comp-filter name=\"VCALENDAR\">\n"
             "      <c:comp-filter name=\"VEVENT\">\n"
             "        <c:time-range start=\"%1\" end=\"%2\"/>\n"
             "      </c:comp-filter>\n"
             "    </c:comp-filter>\n"
             "  </c:filter>\n"
             "</c:calendar-query>\n")
      .arg(utcStamp(from), utcStamp(to))
      .toUtf8();
}

Multistatus parseMultistatus(const QByteArray& body) {
  Multistatus out;
  QXmlStreamReader xml(body);
  if(!xml.readNextStartElement() || xml.namespaceUri() != kDav || xml.name() != QLatin1String("multistatus")) {
    return out;
  }
  while(xml.readNextStartElement()) {
    if(xml.namespaceUri() == kDav && xml.name() == QLatin1String("response")) {
      out.responses.append(readResponse(xml));
    } else {
      xml.skipCurrentElement();
    }
  }
  // Also consume the document tail: a second root or a truncated closing
  // element must not turn the resources read so far into a successful sync.
  while(!xml.atEnd()) {
    xml.readNext();
  }
  if(xml.hasError()) {
    return {};
  }
  out.ok = true;
  return out;
}

QUrl resolve(const QUrl& base, const QString& href) {
  if(href.isEmpty()) {
    return {};
  }
  return base.resolved(QUrl(href));
}

Step nextStep(const QUrl& asked, const Multistatus& answer) {
  if(!answer.ok) {
    return {};
  }
  // The response about the address itself; a server may also list others.
  const Response* self = nullptr;
  for(const Response& r : answer.responses) {
    if(normalizedPath(resolve(asked, r.href)) == normalizedPath(asked)) {
      self = &r;
      break;
    }
  }
  if(self == nullptr && !answer.responses.isEmpty()) {
    self = &answer.responses.first();
  }
  if(self == nullptr || self->status < 200 || self->status >= 300) {
    return {};
  }
  if(self->calendar && self->holdsEvents) {
    return {.next = Next::Calendar, .url = asked};
  }
  if(!self->home.isEmpty()) {
    return {.next = Next::Home, .url = resolve(asked, self->home)};
  }
  if(!self->principal.isEmpty()) {
    const QUrl principal = resolve(asked, self->principal);
    // A principal that names itself and has no home is not a way in.
    if(normalizedPath(principal) != normalizedPath(asked)) {
      return {.next = Next::Principal, .url = principal};
    }
  }
  if(self->collection && !self->calendar) {
    return {.next = Next::Home, .url = asked};
  }
  return {};
}

QList<QUrl> calendarsIn(const QUrl& home, const Multistatus& answer) {
  QList<QUrl> out;
  if(!answer.ok) {
    return out;
  }
  for(const Response& r : answer.responses) {
    if(!r.calendar || !r.holdsEvents || r.status < 200 || r.status >= 300) {
      continue;
    }
    const QUrl u = resolve(home, r.href);
    if(!u.isEmpty() && !out.contains(u)) {
      out.append(u);
    }
  }
  return out;
}

IcsImport importCalendarData(const QVector<Response>& responses, const QTimeZone& display, const QStringList& self) {
  IcsImport out;
  for(const Response& r : responses) {
    if(r.status < 200 || r.status >= 300 || r.calendarData.trimmed().isEmpty()) {
      return {};
    }
    // The file importer is deliberately forgiving. A server mirror must be
    // complete: an unfinished component must not erase its previous events.
    QStringList components;
    bool calendarSeen = false;
    for(const QString& raw : detail::unfold(r.calendarData)) {
      if(raw.trimmed().isEmpty()) {
        continue;
      }
      const auto line = detail::parseLine(raw.trimmed());
      const QString kind = line.value.trimmed().toUpper();
      if(line.name == QLatin1String("BEGIN")) {
        if(components.isEmpty()) {
          if(calendarSeen || kind != QLatin1String("VCALENDAR")) {
            return {};
          }
          calendarSeen = true;
        }
        components.append(kind);
      } else if(line.name == QLatin1String("END")) {
        if(components.isEmpty() || components.takeLast() != kind) {
          return {};
        }
      } else if(components.isEmpty()) {
        return {};
      }
    }
    if(!calendarSeen || !components.isEmpty()) {
      return {};
    }
    const IcsImport one = parseIcs(r.calendarData, display, QString(), self);
    if(!one.recognised || one.skipped > 0) {
      return {};
    }
    out.recognised = true;
    out.events += one.events;
    out.cancelled += one.cancelled;
    out.warnings += one.warnings;
    out.skipped += one.skipped;
  }
  // No event in the window is a calendar with nothing on it, not an error.
  out.recognised = true;
  return out;
}

bool mayAuthenticate(const QUrl& url) {
  if(url.scheme() == QStringLiteral("https")) {
    return true;
  }
  if(url.scheme() != QStringLiteral("http")) {
    return false;
  }
  const QString host = url.host();
  if(host == QStringLiteral("localhost")) {
    return true;
  }
  const QHostAddress a(host);
  return !a.isNull() && a.isLoopback();
}

bool sameOrigin(const QUrl& address, const QUrl& url) {
  if(!address.isValid() || !url.isValid()) {
    return false;
  }
  const QString scheme = address.scheme().toLower();
  if(url.scheme().toLower() != scheme) {
    return false;
  }
  const int defaultPort = scheme == QLatin1String("https") ? 443 : 80;
  return url.host().compare(address.host(), Qt::CaseInsensitive) == 0 && url.port(defaultPort) == address.port(defaultPort);
}

}  // namespace heap::cal::dav
