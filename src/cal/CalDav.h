#pragma once

#include "cal/IcsCodec.h"

#include <QByteArray>
#include <QDateTime>
#include <QList>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QVector>

#include <cstdint>

// Meetings from a CalDAV server: Nextcloud, Radicale, SOGo, Zimbra,
// Baïkal, Apple Calendar Server — the calendars of a closed network that has
// no Exchange and publishes no .ics link. Read-only by default; opt-in
// write-back supports PUT (with If-Match ETag), DELETE, and RSVP PARTSTAT
// updates on ATTENDEE lines.
//
// The way in, RFC 4791 / RFC 6578 / RFC 6764 without the DNS part:
//   1. PROPFIND Depth 0 on the address the user gave: a calendar itself, a
//      calendar home, or a principal (or the server's DAV root, which names
//      the principal as current-user-principal);
//   2. from a principal, its calendar-home-set;
//   3. PROPFIND Depth 1 on the home: every calendar that holds events, plus
//      its displayname, color, and sync-token;
//   4. REPORT calendar-query (or sync-collection + calendar-multiget when a
//      sync-token is known) on each calendar.
//
// This half is pure — request bodies, answer parsing, and RSVP ICS rewriting —
// so it is tested on every platform without a server. CalDavClient.h does the
// network requests.
namespace heap::cal::dav {

// One <d:response> of a multistatus answer, with what Tabless reads of it.
struct Response {
  QString href;
  int status = 0;           // of the propstat holding the props, else of the response
  bool collection = false;  // resourcetype has <d:collection/>
  bool calendar = false;    // resourcetype has <c:calendar/>
  bool holdsEvents = true;  // supported-calendar-component-set names VEVENT, or says nothing
  QString displayName;
  QString color;         // <a:calendar-color> (e.g. "#4f8df7ff" or "#4f8df7")
  QString etag;          // <d:getetag>
  QString syncToken;     // <d:sync-token>
  QString principal;     // current-user-principal href
  QString home;          // calendar-home-set href
  QString calendarData;  // the iCalendar text of a calendar-query result
};

struct CalendarInfo {
  QUrl url;
  QString displayName;
  QString color;
  QString syncToken;
};

struct Multistatus {
  bool ok = false;    // a DAV:multistatus document at all
  QString syncToken;  // collection-level <d:sync-token> (RFC 6578)
  QVector<Response> responses;
};

// PROPFIND body asking what an address is and where the calendars are.
QByteArray discoveryBody();
// REPORT calendar-query body: every VEVENT overlapping [from, to).
QByteArray calendarQueryBody(const QDateTime& from, const QDateTime& to);
// REPORT sync-collection body (RFC 6578): changes since `syncToken`.
QByteArray syncCollectionBody(const QString& syncToken);
// REPORT calendar-multiget body (RFC 4791 §7.9): fetch specific hrefs.
QByteArray calendarMultigetBody(const QStringList& hrefs);
// "20261101T000000Z".
QString utcStamp(const QDateTime& t);

Multistatus parseMultistatus(const QByteArray& body);

// An href from the server, against the URL it answered for.
QUrl resolve(const QUrl& base, const QString& href);

// Where to go from a Depth 0 answer about `asked`.
enum class Next : std::uint8_t {
  None,
  Calendar,
  Home,
  Principal,
};

struct Step {
  Next next = Next::None;
  QUrl url;
};

Step nextStep(const QUrl& asked, const Multistatus& answer);

// The calendars a Depth 1 answer on a home lists: collections that are
// calendars and hold events (a task list holds only VTODO).
QList<QUrl> calendarsIn(const QUrl& home, const Multistatus& answer);
QVector<CalendarInfo> calendarInfosIn(const QUrl& home, const Multistatus& answer);

// Normalize an Apple/CalDAV hex color ("#RRGGBBAA" or "#RRGGBB") to "#RRGGBB".
QString normalizeCalendarColor(const QString& raw);

// Every calendar-data of the query answers, read as one calendar. A failed
// resource or malformed calendar rejects the whole read; never a partial mirror.
// Standalone STATUS:CANCELLED VEVENTs are skipped cleanly without rejecting.
// Propagates each response's `etag` and `href` onto imported CalEvents.
IcsImport importCalendarData(const QVector<Response>& responses,
                             const QTimeZone& display = QTimeZone::systemTimeZone(),
                             const QStringList& self = {},
                             const QString& calendarId = {});

// Rewrites PARTSTAT on the matching ATTENDEE line(s) for `self` addresses
// inside `icsText` (RFC 5545). `response` is "accepted", "tentative",
// "declined", or "needsAction". Returns updated iCalendar text, or empty if
// `response` is unrecognised or no matching ATTENDEE exists and no self email
// is provided.
QString updateAttendeePartstat(const QString& icsText, const QStringList& self, const QString& response);

// Whether credentials may be sent to `url`: https, or plain http to this
// computer. A password over plain http to another host is refused.
bool mayAuthenticate(const QUrl& url);

// Whether `url` is on the origin (scheme, host, port) of `address`, the one
// the user typed. A server names the principal, home and calendars in hrefs;
// one on another origin is never asked, so the password never goes there.
bool sameOrigin(const QUrl& address, const QUrl& url);

}  // namespace heap::cal::dav
