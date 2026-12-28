#include "cal/CalDav.h"

#include <QHostAddress>
#include <QXmlStreamReader>

namespace heap::cal::dav {

namespace {

constexpr QLatin1StringView kDav("DAV:");
constexpr QLatin1StringView kCalDav("urn:ietf:params:xml:ns:caldav");
constexpr QLatin1StringView kAppleIcal("http://apple.com/ns/ical/");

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

QString xmlEscape(const QString& s) {
  QString out;
  out.reserve(s.size());
  for(const QChar c : s) {
    switch(c.unicode()) {
      case '&':
        out += QLatin1String("&amp;");
        break;
      case '<':
        out += QLatin1String("&lt;");
        break;
      case '>':
        out += QLatin1String("&gt;");
        break;
      case '"':
        out += QLatin1String("&quot;");
        break;
      default:
        out += c;
        break;
    }
  }
  return out;
}

struct PropStat {
  int status = 0;
  bool collection = false;
  bool calendar = false;
  bool componentSetSeen = false;
  bool hasEvents = false;
  QString displayName;
  QString color;
  QString etag;
  QString syncToken;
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
    } else if(ns == kDav && name == QLatin1String("getetag")) {
      ps.etag = xml.readElementText().trimmed();
    } else if(ns == kDav && name == QLatin1String("sync-token")) {
      ps.syncToken = xml.readElementText().trimmed();
    } else if((ns == kAppleIcal || ns == kCalDav) && name == QLatin1String("calendar-color")) {
      ps.color = xml.readElementText().trimmed();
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
        if(!ps.color.isEmpty()) {
          r.color = normalizeCalendarColor(ps.color);
        }
        if(!ps.etag.isEmpty()) {
          r.etag = ps.etag;
        }
        if(!ps.syncToken.isEmpty()) {
          r.syncToken = ps.syncToken;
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

QString partstatToken(const QString& response) {
  const QString r = response.trimmed().toLower();
  if(r == QLatin1String("accepted")) {
    return QStringLiteral("ACCEPTED");
  }
  if(r == QLatin1String("tentative")) {
    return QStringLiteral("TENTATIVE");
  }
  if(r == QLatin1String("declined")) {
    return QStringLiteral("DECLINED");
  }
  if(r == QLatin1String("needsaction") || r == QLatin1String("needs-action")) {
    return QStringLiteral("NEEDS-ACTION");
  }
  return {};
}

}  // namespace

QString normalizeCalendarColor(const QString& raw) {
  QString c = raw.trimmed();
  if(c.isEmpty()) {
    return {};
  }
  if(!c.startsWith(QLatin1Char('#'))) {
    c.prepend(QLatin1Char('#'));
  }
  if(c.size() == 9) {
    // Strip alpha channel from Apple's #RRGGBBAA format.
    c = c.left(7);
  }
  if(c.size() != 7) {
    return {};
  }
  for(int i = 1; i < 7; ++i) {
    if(!c.at(i).isDigit() && !(c.at(i).toLower() >= QLatin1Char('a') && c.at(i).toLower() <= QLatin1Char('f'))) {
      return {};
    }
  }
  return c.toLower();
}

QByteArray discoveryBody() {
  return QByteArrayLiteral(
      "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
      "<d:propfind xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\" xmlns:a=\"http://apple.com/ns/ical/\">\n"
      "  <d:prop>\n"
      "    <d:resourcetype/>\n"
      "    <d:displayname/>\n"
      "    <d:current-user-principal/>\n"
      "    <d:sync-token/>\n"
      "    <c:calendar-home-set/>\n"
      "    <c:supported-calendar-component-set/>\n"
      "    <a:calendar-color/>\n"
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

QByteArray syncCollectionBody(const QString& syncToken) {
  return QStringLiteral(
             "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
             "<d:sync-collection xmlns:d=\"DAV:\">\n"
             "  <d:sync-token>%1</d:sync-token>\n"
             "  <d:sync-level>1</d:sync-level>\n"
             "  <d:prop>\n"
             "    <d:getetag/>\n"
             "  </d:prop>\n"
             "</d:sync-collection>\n")
      .arg(xmlEscape(syncToken))
      .toUtf8();
}

QByteArray calendarMultigetBody(const QStringList& hrefs) {
  QString items;
  for(const QString& h : hrefs) {
    items += QStringLiteral("  <d:href>%1</d:href>\n").arg(xmlEscape(h));
  }
  return QStringLiteral(
             "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
             "<c:calendar-multiget xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\n"
             "  <d:prop>\n"
             "    <d:getetag/>\n"
             "    <c:calendar-data/>\n"
             "  </d:prop>\n"
             "%1"
             "</c:calendar-multiget>\n")
      .arg(items)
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
    } else if(xml.namespaceUri() == kDav && xml.name() == QLatin1String("sync-token")) {
      out.syncToken = xml.readElementText().trimmed();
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
  for(const CalendarInfo& info : calendarInfosIn(home, answer)) {
    out.append(info.url);
  }
  return out;
}

QVector<CalendarInfo> calendarInfosIn(const QUrl& home, const Multistatus& answer) {
  QVector<CalendarInfo> out;
  if(!answer.ok) {
    return out;
  }
  QSet<QUrl> seen;
  for(const Response& r : answer.responses) {
    if(!r.calendar || !r.holdsEvents || r.status < 200 || r.status >= 300) {
      continue;
    }
    const QUrl u = resolve(home, r.href);
    if(!u.isEmpty() && !seen.contains(u)) {
      seen.insert(u);
      out.append(CalendarInfo{.url = u, .displayName = r.displayName, .color = r.color, .syncToken = r.syncToken});
    }
  }
  return out;
}

IcsImport importCalendarData(const QVector<Response>& responses,
                             const QTimeZone& display,
                             const QStringList& self,
                             const QString& calendarId) {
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
    // CRITICAL FIX: A standalone STATUS:CANCELLED VEVENT is valid iCalendar
    // data (cancelledCount), not a corrupt event that should abort the sync.
    if(!one.recognised || one.skipped > one.cancelledCount) {
      return {};
    }
    out.recognised = true;
    for(CalEvent e : one.events) {
      e.etag = r.etag;
      e.remoteHref = r.href;
      if(!calendarId.isEmpty()) {
        e.calendarId = calendarId;
      }
      out.events.append(e);
    }
    out.cancelled += one.cancelled;
    out.warnings += one.warnings;
    out.skipped += one.skipped;
    out.cancelledCount += one.cancelledCount;
  }
  // No event in the window is a calendar with nothing on it, not an error.
  out.recognised = true;
  return out;
}

QString updateAttendeePartstat(const QString& icsText, const QStringList& self, const QString& response) {
  const QString token = partstatToken(response);
  if(token.isEmpty() || icsText.trimmed().isEmpty() || self.isEmpty()) {
    return {};
  }
  QStringList lowerSelf;
  for(QString addr : self) {
    addr = addr.trimmed().toLower();
    if(addr.startsWith(QLatin1String("mailto:"))) {
      addr = addr.mid(7);
    }
    if(!addr.isEmpty()) {
      lowerSelf << addr;
    }
  }
  if(lowerSelf.isEmpty()) {
    return {};
  }

  const QStringList lines = detail::unfold(icsText);
  QStringList out;
  out.reserve(lines.size() + 1);
  bool changed = false;
  bool inEvent = false;
  int nesting = 0;
  qsizetype eventEndIdx = -1;

  for(const QString& raw : lines) {
    const QString trimmed = raw.trimmed();
    if(trimmed.isEmpty()) {
      continue;
    }
    const detail::ContentLine cl = detail::parseLine(trimmed);
    if(cl.name == QLatin1String("BEGIN")) {
      if(!inEvent && cl.value.trimmed().compare(QLatin1String("VEVENT"), Qt::CaseInsensitive) == 0) {
        inEvent = true;
        nesting = 0;
      } else if(inEvent) {
        nesting++;
      }
      out.append(trimmed);
      continue;
    }
    if(cl.name == QLatin1String("END")) {
      if(inEvent && nesting == 0 && cl.value.trimmed().compare(QLatin1String("VEVENT"), Qt::CaseInsensitive) == 0) {
        eventEndIdx = out.size();
        inEvent = false;
      } else if(inEvent && nesting > 0) {
        nesting--;
      }
      out.append(trimmed);
      continue;
    }
    if(inEvent && nesting == 0 && cl.name == QLatin1String("ATTENDEE")) {
      const QString addr = detail::calAddress(cl.value);
      if(!addr.isEmpty() && lowerSelf.contains(addr)) {
        const int colon = trimmed.indexOf(QLatin1Char(':'));
        if(colon > 0) {
          QString valuePart = trimmed.mid(colon);
          // Rebuild parameter list with updated PARTSTAT.
          QStringList params;
          params << QStringLiteral("ATTENDEE");
          bool replaced = false;
          for(auto it = cl.params.constBegin(); it != cl.params.constEnd(); ++it) {
            QString val = it.value();
            if(it.key() == QLatin1String("PARTSTAT")) {
              val = token;
              replaced = true;
            }
            if(val.contains(QLatin1Char(':')) || val.contains(QLatin1Char(';')) || val.contains(QLatin1Char(',')) ||
               val.contains(QLatin1Char(' '))) {
              params << (it.key() + QStringLiteral("=\"") + val + QLatin1Char('"'));
            } else {
              params << (it.key() + QLatin1Char('=') + val);
            }
          }
          if(!replaced) {
            params << (QStringLiteral("PARTSTAT=") + token);
          }
          out.append(params.join(QLatin1Char(';')) + valuePart);
          changed = true;
          continue;
        }
      }
    }
    out.append(trimmed);
  }

  // If no matching ATTENDEE existed, add one before END:VEVENT for the first self email.
  if(!changed && eventEndIdx >= 0) {
    out.insert(eventEndIdx, QStringLiteral("ATTENDEE;PARTSTAT=%1:mailto:%2").arg(token, lowerSelf.first()));
    changed = true;
  }
  if(!changed) {
    return {};
  }
  QStringList folded;
  folded.reserve(out.size());
  for(const QString& l : out) {
    folded.append(detail::foldLine(l));
  }
  return folded.join(QStringLiteral("\r\n")) + QStringLiteral("\r\n");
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
