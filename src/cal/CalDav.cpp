#include "cal/CalDav.h"

#include <QHostAddress>
#include <QXmlStreamReader>

#include <utility>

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
  QString owner;
  QString etag;
  QString outbox;
  QStringList addresses;
  bool writeContent = false;
  bool sendReply = false;
  bool sendInvite = false;
};

void readPrivileges(QXmlStreamReader& xml, PropStat& ps) {
  while(xml.readNextStartElement()) {
    if(xml.namespaceUri() != kDav || xml.name() != QLatin1String("privilege")) {
      xml.skipCurrentElement();
      continue;
    }
    while(xml.readNextStartElement()) {
      const auto name = xml.name();
      if(xml.namespaceUri() == kDav &&
         (name == QLatin1String("write-content") || name == QLatin1String("write") || name == QLatin1String("all"))) {
        ps.writeContent = true;
      }
      if(xml.namespaceUri() == kCalDav) {
        if(name == QLatin1String("schedule-send") || name == QLatin1String("schedule-send-reply")) {
          ps.sendReply = true;
        }
        if(name == QLatin1String("schedule-send") || name == QLatin1String("schedule-send-invite")) {
          ps.sendInvite = true;
        }
      }
      xml.skipCurrentElement();
    }
  }
}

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
    } else if(ns == kDav && name == QLatin1String("getetag")) {
      ps.etag = xml.readElementText().trimmed();
    } else if(ns == kDav && name == QLatin1String("owner")) {
      ps.owner = hrefInside(xml);
    } else if(ns == kDav && name == QLatin1String("current-user-privilege-set")) {
      readPrivileges(xml, ps);
    } else if(ns == kCalDav && name == QLatin1String("schedule-outbox-URL")) {
      ps.outbox = hrefInside(xml);
    } else if(ns == kCalDav && name == QLatin1String("calendar-user-address-set")) {
      while(xml.readNextStartElement()) {
        if(xml.name() == QLatin1String("href") && xml.namespaceUri() == kDav) {
          const QString href = xml.readElementText().trimmed();
          if(href.startsWith("mailto:", Qt::CaseInsensitive)) {
            ps.addresses << detail::calAddress(href);
          }
        } else {
          xml.skipCurrentElement();
        }
      }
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
        r.writeContent |= ps.writeContent;
        r.sendReply |= ps.sendReply;
        r.sendInvite |= ps.sendInvite;
        if(!ps.etag.isEmpty()) {
          r.etag = ps.etag;
        }
        if(!ps.owner.isEmpty()) {
          r.owner = ps.owner;
        }
        if(!ps.outbox.isEmpty()) {
          r.outbox = ps.outbox;
        }
        r.addresses += ps.addresses;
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
      "    <d:owner/>\n"
      "    <d:current-user-privilege-set/>\n"
      "    <c:calendar-user-address-set/>\n"
      "    <c:schedule-outbox-URL/>\n"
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
             "    <d:current-user-privilege-set/>\n"
             "    <d:current-user-principal/>\n"
             "    <d:owner/>\n"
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

IcsImport importCalendarData(const QVector<Response>& responses,
                             const QTimeZone& display,
                             const QStringList& self,
                             QHash<QString, QVariantMap>* targets,
                             const QString& user) {
  IcsImport out;
  for(const Response& r : responses) {
    if(r.status < 200 || r.status >= 300 || r.calendarData.trimmed().isEmpty()) {
      return {};
    }
    QStringList addresses = self;
    addresses.append(r.addresses);
    IcsImport one = parseIcs(r.calendarData, display, QString(), addresses);
    if(!one.snapshotComplete) {
      return {};
    }
    out.recognised = true;
    if(targets) {
      // The same UID may be present in several collections (one shared).
      // Never choose arbitrary write authority or merge meeting notes.
      const QString scope =
          r.resource.isValid()
              ? QStringLiteral("dav-") +
                    QString::fromLatin1(QCryptographicHash::hash(r.resource.toEncoded(), QCryptographicHash::Sha256).toHex()) + '-'
              : QString();
      auto target = changeTarget(r, user);
      for(auto& event : one.events) {
        event.id.prepend(scope);
        if(!event.masterId.isEmpty()) {
          event.masterId.prepend(scope);
        }
        if(targets->contains(event.id)) {
          return {};
        }
        targets->insert(event.id, target);
      }
      for(auto& cancelled : one.cancelled) {
        cancelled.masterId.prepend(scope);
      }
    }
    out.events += one.events;
    out.cancelled += one.cancelled;
    out.warnings += one.warnings;
    out.skipped += one.skipped;
  }
  // No event in the window is a calendar with nothing on it, not an error.
  out.recognised = true;
  out.snapshotComplete = true;
  return out;
}

bool strongEtag(const QString& tag) {
  static const QRegularExpression tagPattern(QStringLiteral(R"(^"[\x21\x23-\x7e]+"$)"));
  return tag.size() <= 1024 && !tag.contains('\n') && tagPattern.match(tag).hasMatch();
}

bool calendarMember(const QUrl& collection, const QUrl& resource) {
  if(!sameOrigin(collection, resource) || !resource.userInfo().isEmpty() || resource.hasQuery() || resource.hasFragment()) {
    return false;
  }
  const auto dir = normalizedPath(collection.adjusted(QUrl::NormalizePathSegments));
  const auto path = resource.adjusted(QUrl::NormalizePathSegments).path(QUrl::FullyDecoded);
  if(!path.startsWith(dir)) {
    return false;
  }
  const auto name = path.mid(dir.size());
  return !name.isEmpty() && name != "." && name != ".." && !name.contains('/') && !name.contains('\\');
}

namespace {

// Keep the original component, including alarms, extensions, guests and
// attachment metadata. An ambiguous instance is never reconstructed.
struct SourceEvent {
  QStringList lines;
  QHash<QString, int> fields;
  QList<int> guests;
  bool recurring = false;
  int end = -1;

  QString value(const QString& key) const {
    return detail::parseLine(lines.value(fields.value(key, -1))).value;
  }

  QDateTime instant(const QString& key) const {
    const auto stamp = detail::parseInstant(detail::parseLine(lines.value(fields.value(key, -1))));
    if(!stamp.valid || stamp.dateOnly) {
      return {};
    }
    if(stamp.utc) {
      return QDateTime(stamp.date, stamp.time, QTimeZone::utc());
    }
    const auto tz = stamp.tzid.isEmpty() ? QTimeZone::systemTimeZone() : QTimeZone(stamp.tzid.toUtf8());
    return tz.isValid() ? QDateTime(stamp.date, stamp.time, tz) : QDateTime{};
  }
};

SourceEvent readEvent(const QString& data) {
  SourceEvent event;
  event.lines = detail::unfold(data);
  QStringList stack;
  int count = 0;
  bool calendar = false;
  for(int i = 0; i < event.lines.size(); ++i) {
    const auto line = detail::parseLine(event.lines.at(i));
    const auto value = line.value.toUpper();
    if(line.name == "BEGIN") {
      if(stack.isEmpty()) {
        if(calendar || value != "VCALENDAR") {
          return {};
        }
        calendar = true;
      }
      if(value == "VEVENT" && (++count != 1 || stack.size() != 1)) {
        return {};
      }
      if(value == "VTODO" || value == "VJOURNAL") {
        return {};
      }
      stack.append(value);
    } else if(line.name == "END") {
      if(stack.isEmpty() || stack.takeLast() != value) {
        return {};
      }
      if(value == "VEVENT") {
        event.end = i;
      }
    } else if(stack.size() == 2 && stack.constLast() == "VEVENT") {
      if(line.name == "RECURRENCE-ID" || (line.name == "STATUS" && value == "CANCELLED")) {
        return {};
      }
      if(line.name == "RRULE" || line.name == "RDATE" || line.name == "EXDATE") {
        event.recurring = true;
      }
      if(line.name == "ATTENDEE") {
        event.guests.append(i);
      }
      if(line.name == "UID" || line.name == "ORGANIZER" || line.name == "DTSTAMP" || line.name == "SEQUENCE" || line.name == "DTSTART" ||
         line.name == "DTEND" || line.name == "DURATION") {
        if(event.fields.contains(line.name)) {
          return {};
        }
        event.fields.insert(line.name, i);
      }
    } else if(line.name == "METHOD" || (stack.isEmpty() && !line.name.isEmpty())) {
      return {};
    }
  }
  if(!stack.isEmpty() || event.end < 0 || event.value("UID").isEmpty() || !event.fields.contains("DTSTART")) {
    return {};
  }
  return event;
}

bool scheduledByServer(const detail::ContentLine& line) {
  return line.params.value("SCHEDULE-AGENT", "SERVER").toUpper() == "SERVER" && !line.params.contains("DELEGATED-TO") &&
         !line.params.contains("DELEGATED-FROM") && !line.params.contains("SENT-BY");
}

int guestRow(const SourceEvent& event, const QString& address) {
  int result = -1;
  for(const int row : event.guests) {
    const auto line = detail::parseLine(event.lines.at(row));
    if(detail::calAddress(line.value) == address) {
      if(result >= 0 || !scheduledByServer(line)) {
        return -1;
      }
      result = row;
    }
  }
  return result;
}

QString changeGuest(QString text, const QString& action) {
  const auto guest = detail::parseLine(text);
  const QString head = text.left(text.size() - guest.value.size() - 1);
  // Locate parameters outside quoted names (a CN can contain semicolons).
  QString clean;
  bool quoted = false;
  int from = 0;
  int oldStatus = 0;
  for(int pos = 0; pos <= head.size(); ++pos) {
    if(pos < head.size() && head.at(pos) == '"') {
      quoted = !quoted;
    }
    if(pos < head.size() && (head.at(pos) != ';' || quoted)) {
      continue;
    }
    const auto field = head.mid(from, pos - from);
    from = pos + 1;
    const auto name = field.section('=', 0, 0).toUpper();
    if(name == "PARTSTAT") {
      ++oldStatus;
    } else if(name != "RSVP" && name != "SCHEDULE-STATUS") {
      if(!clean.isEmpty()) {
        clean += ';';
      }
      clean += field;
    }
  }
  if(quoted || oldStatus > 1 || guest.value.isEmpty()) {
    return {};
  }
  return clean + ";PARTSTAT=" + action.toUpper() + ":" + guest.value;
}

}  // namespace

QVariantMap changeTarget(const Response& r, const QString& user) {
  QVariantMap t{{"resource", r.resource}, {"etag", r.etag}, {"account", user}, {"reason", "noRights"}};
  if(!r.writeContent || !r.resource.isValid() || !mayAuthenticate(r.resource) || user.isEmpty()) {
    return t;
  }
  if(!strongEtag(r.etag)) {
    t["reason"] = "noEtag";
    return t;
  }
  const auto event = readEvent(r.calendarData);
  t["reason"] = "unsupported";
  if(event.end < 0) {
    return t;
  }
  t["uid"] = event.value("UID");
  const auto start = event.instant("DTSTART");
  const auto end = event.instant("DTEND");
  t["start"] = start;
  t["end"] = end;
  const bool movable = !event.recurring && start.isValid() && end > start && !event.fields.contains("DURATION");
  if(event.guests.isEmpty() && !event.fields.contains("ORGANIZER")) {
    if(movable) {
      t["status"] = 0;
      t["actions"] = QStringList{"move"};
    }
    return t;
  }
  t["reason"] = "noScheduling";
  if(!r.autoSchedule || r.addresses.isEmpty()) {
    return t;
  }
  const auto organizer = detail::parseLine(event.lines.value(event.fields.value("ORGANIZER", -1)));
  const QString host = detail::calAddress(organizer.value);
  if(host.isEmpty() || !scheduledByServer(organizer)) {
    return t;
  }
  if(r.addresses.contains(host)) {
    if(movable && r.sendInvite) {
      for(const int row : event.guests) {
        if(!scheduledByServer(detail::parseLine(event.lines.at(row)))) {
          return t;
        }
      }
      t["status"] = 1;
      t["actions"] = QStringList{"move"};
    }
    return t;
  }
  if(!r.sendReply) {
    return t;
  }
  t["reason"] = "noRecipient";
  QString address;
  for(const int row : event.guests) {
    const auto value = detail::calAddress(detail::parseLine(event.lines.at(row)).value);
    if(!r.addresses.contains(value)) {
      continue;
    }
    if(!address.isEmpty()) {
      return t;
    }
    address = value;
  }
  if(address.isEmpty()) {
    return t;
  }
  const int row = guestRow(event, address);
  if(row < 0) {
    return t;
  }
  const auto guest = detail::parseLine(event.lines.at(row));
  const auto status = detail::responseOf(guest.params.value("PARTSTAT", "NEEDS-ACTION"));
  if(status.isEmpty()) {
    return t;
  }
  QStringList actions{"accepted", "tentative", "declined"};
  actions.removeAll(status);
  t["status"] = 3;
  t["series"] = event.recurring;
  t["account"] = address;
  t["actions"] = actions;
  return t;
}

QByteArray changedCalendar(const QByteArray& original, const QVariantMap& target, const QString& action, const QDateTime& localStart) {
  const auto text = QString::fromUtf8(original);
  if(text.toUtf8() != original || !target.value("actions").toStringList().contains(action)) {
    return {};
  }
  auto event = readEvent(text);
  if(event.end < 0 || event.value("UID") != target.value("uid").toString()) {
    return {};
  }
  if(action == "move") {
    const auto start = event.instant("DTSTART");
    const auto end = event.instant("DTEND");
    if(!localStart.isValid() || event.recurring || !start.isValid() || end <= start || start != target.value("start").toDateTime() ||
       end != target.value("end").toDateTime()) {
      return {};
    }
    event.lines[event.fields["DTSTART"]] = "DTSTART:" + utcStamp(localStart);
    event.lines[event.fields["DTEND"]] = "DTEND:" + utcStamp(localStart.addSecs(start.secsTo(end)));
    if(event.fields.contains("SEQUENCE")) {
      bool valid = false;
      const auto sequence = event.value("SEQUENCE").toInt(&valid);
      if(!valid || sequence < 0 || sequence >= 2147483647) {
        return {};
      }
      event.lines[event.fields["SEQUENCE"]] = "SEQUENCE:" + QString::number(sequence + 1);
    } else {
      event.lines.insert(event.end, "SEQUENCE:1");
    }
  } else {
    const int row = guestRow(event, target.value("account").toString());
    if(row < 0) {
      return {};
    }
    const auto changed = changeGuest(event.lines.at(row), action);
    if(changed.isEmpty()) {
      return {};
    }
    event.lines[row] = changed;
  }
  const QString stamp = "DTSTAMP:" + utcStamp(QDateTime::currentDateTimeUtc());
  if(event.fields.contains("DTSTAMP")) {
    event.lines[event.fields["DTSTAMP"]] = stamp;
  } else {
    event.lines.insert(event.end, stamp);
  }
  QByteArray result;
  for(const auto& line : std::as_const(event.lines)) {
    if(!line.isEmpty()) {
      result += detail::foldLine(line).toUtf8() + "\r\n";
    }
  }
  return result;
}

bool verifyChange(const QByteArray& received, const QVariantMap& target, const QString& action, const QDateTime& localStart) {
  const auto event = readEvent(QString::fromUtf8(received));
  if(event.end < 0 || event.value("UID") != target.value("uid").toString()) {
    return false;
  }
  if(action == "move") {
    const auto duration = target.value("start").toDateTime().secsTo(target.value("end").toDateTime());
    return localStart.isValid() && event.instant("DTSTART") == localStart && event.instant("DTEND") == localStart.addSecs(duration);
  }
  const int row = guestRow(event, target.value("account").toString());
  if(row < 0) {
    return false;
  }
  return detail::responseOf(detail::parseLine(event.lines.at(row)).params.value("PARTSTAT")) == action;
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
