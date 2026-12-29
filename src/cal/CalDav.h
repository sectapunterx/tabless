#pragma once

#include "cal/IcsCodec.h"

#include <QByteArray>
#include <QDateTime>
#include <QList>
#include <QString>
#include <QUrl>
#include <QVariantMap>
#include <QVector>

#include <cstdint>

// Meetings from a CalDAV server: Nextcloud, Radicale, SOGo, Zimbra,
// Baïkal, Apple Calendar Server — the calendars of a closed network that has
// no Exchange and publishes no .ics link. Changes require an explicit
// grant and an independent version-checked request.
//
// The way in, RFC 4791 / RFC 6764 without the DNS part:
//   1. PROPFIND Depth 0 on the address the user gave: a calendar itself, a
//      calendar home, or a principal (or the server's DAV root, which names
//      the principal as current-user-principal);
//   2. from a principal, its calendar-home-set;
//   3. PROPFIND Depth 1 on the home: every calendar that holds events;
//   4. REPORT calendar-query on each, for a window around today.
// Steps 1–3 are remembered for the session, so a refresh is only step 4.
//
// This half is pure — request bodies and answer parsing — so it is tested on
// every platform without a server. CalDavClient.h does the requests.
namespace heap::cal::dav {

// One <d:response> of a multistatus answer, with what Tabless reads of it.
struct Response {
  QString href;
  int status = 0;           // of the propstat holding the props, else of the response
  bool collection = false;  // resourcetype has <d:collection/>
  bool calendar = false;    // resourcetype has <c:calendar/>
  bool holdsEvents = true;  // supported-calendar-component-set names VEVENT, or says nothing
  QString displayName;
  QString principal;     // current-user-principal href
  QString home;          // calendar-home-set href
  QString calendarData;  // the iCalendar text of a calendar-query result
  QUrl resource;
  QString owner;
  QString etag;
  QString outbox;
  QStringList addresses;
  bool writeContent = false;
  bool autoSchedule = false;
  bool sendReply = false;
  bool sendInvite = false;
};

struct Multistatus {
  bool ok = false;  // a DAV:multistatus document at all
  QVector<Response> responses;
};

// PROPFIND body asking what an address is and where the calendars are.
QByteArray discoveryBody();
// REPORT calendar-query body: every VEVENT overlapping [from, to).
QByteArray calendarQueryBody(const QDateTime& from, const QDateTime& to);
// "20261101T000000Z".
QString utcStamp(const QDateTime& t);

Multistatus parseMultistatus(const QByteArray& body);

// An href from the server, against the URL it answered for.
QUrl resolve(const QUrl& base, const QString& href);

// Where to go from a Depth 0 answer about `asked`:
//   kind Calendar — `asked` is a calendar; Home — `next` is the calendar
//   home; Principal — `next` is a principal to ask for its home; None — not
//   a CalDAV address.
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

// Every calendar-data of the query answers, read as one calendar. A failed
// resource or malformed calendar rejects the whole read; never a partial mirror.
IcsImport importCalendarData(const QVector<Response>& responses,
                             const QTimeZone& display = QTimeZone::systemTimeZone(),
                             const QStringList& self = {},
                             QHash<QString, QVariantMap>* targets = nullptr,
                             const QString& user = {});

// Write authority belongs to one exact resource, never merely to its UID.
// These maps live in memory only and never go to the GUI or the state file.
bool strongEtag(const QString& tag);
bool calendarMember(const QUrl& collection, const QUrl& resource);
QVariantMap changeTarget(const Response& resource, const QString& user);
QByteArray changedCalendar(const QByteArray& original, const QVariantMap& target, const QString& action, const QDateTime& localStart);
bool verifyChange(const QByteArray& received, const QVariantMap& target, const QString& action, const QDateTime& localStart);

// Whether credentials may be sent to `url`: https, or plain http to this
// computer. A password over plain http to another host is refused.
bool mayAuthenticate(const QUrl& url);

// Whether `url` is on the origin (scheme, host, port) of `address`, the one
// the user typed. A server names the principal, home and calendars in hrefs;
// one on another origin is never asked, so the password never goes there.
bool sameOrigin(const QUrl& address, const QUrl& url);

}  // namespace heap::cal::dav
