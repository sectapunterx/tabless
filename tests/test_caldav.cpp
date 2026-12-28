// CalDAV calendars: the request bodies, reading a server's
// multistatus answers, the way from a DAV root to the calendars, and one read
// end to end against a local server — discovery, a task list left out, the
// password sent only when asked, and a refresh that skips discovery.
#include "FakeHttpServer.h"

#include "cal/CalDav.h"
#include "cal/CalDavClient.h"
#include "cal/GoogleCalendarProvider.h"
#include "cal/GraphCalendarProvider.h"
#include "cal/IcsSubscription.h"
#include "cal/MeetingLink.h"
#include "net/Network.h"

#include <QCoreApplication>
#include <QSignalSpy>

#include <gtest/gtest.h>

using namespace heap::cal::dav;
using heap::testing::FakeHttpServer;

namespace {

// What Nextcloud answers, trimmed: the DAV root names the principal.
const QByteArray kRoot = R"(<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns" xmlns:cal="urn:ietf:params:xml:ns:caldav">
 <d:response>
  <d:href>/remote.php/dav/</d:href>
  <d:propstat>
   <d:prop>
    <d:resourcetype><d:collection/></d:resourcetype>
    <d:current-user-principal><d:href>/remote.php/dav/principals/users/me/</d:href></d:current-user-principal>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
  <d:propstat>
   <d:prop><d:displayname/><cal:calendar-home-set/></d:prop>
   <d:status>HTTP/1.1 404 Not Found</d:status>
  </d:propstat>
 </d:response>
</d:multistatus>)";

const QByteArray kPrincipal = R"(<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav">
 <d:response>
  <d:href>/remote.php/dav/principals/users/me/</d:href>
  <d:propstat>
   <d:prop>
    <d:resourcetype><d:principal/></d:resourcetype>
    <d:current-user-principal><d:href>/remote.php/dav/principals/users/me/</d:href></d:current-user-principal>
    <cal:calendar-home-set><d:href>/remote.php/dav/calendars/me/</d:href></cal:calendar-home-set>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
</d:multistatus>)";

// The home: itself, a calendar with events, a task list, the inbox.
const QByteArray kHome = R"(<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav">
 <d:response>
  <d:href>/remote.php/dav/calendars/me/</d:href>
  <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
 </d:response>
 <d:response>
  <d:href>/remote.php/dav/calendars/me/personal/</d:href>
  <d:propstat>
   <d:prop>
    <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
    <d:displayname>Personal</d:displayname>
    <cal:supported-calendar-component-set><cal:comp name="VEVENT"/><cal:comp name="VTODO"/></cal:supported-calendar-component-set>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
 <d:response>
  <d:href>/remote.php/dav/calendars/me/tasks/</d:href>
  <d:propstat>
   <d:prop>
    <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
    <d:displayname>Tasks</d:displayname>
    <cal:supported-calendar-component-set><cal:comp name="VTODO"/></cal:supported-calendar-component-set>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
 <d:response>
  <d:href>/remote.php/dav/calendars/me/inbox/</d:href>
  <d:propstat><d:prop><d:resourcetype><d:collection/><cal:schedule-inbox/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
 </d:response>
</d:multistatus>)";

const QByteArray kReport = R"(<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav">
 <d:response>
  <d:href>/remote.php/dav/calendars/me/personal/standup.ics</d:href>
  <d:propstat>
   <d:prop>
    <d:getetag>"1"</d:getetag>
    <cal:calendar-data>BEGIN:VCALENDAR&#13;
VERSION:2.0&#13;
BEGIN:VEVENT&#13;
UID:standup-1&#13;
DTSTART:20261116T094500&#13;
DTEND:20261116T100000&#13;
SUMMARY:Daily standup&#13;
LOCATION:https://meet.corp.local/standup&#13;
END:VEVENT&#13;
END:VCALENDAR&#13;
</cal:calendar-data>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
</d:multistatus>)";

FetchResult run(CalDavClient& client, const QUrl& address, const QString& user, const QString& password, const QList<QUrl>& known = {}) {
  QSignalSpy spy(&client, &CalDavClient::finished);
  client.fetch(address,
               user,
               password,
               QDateTime(QDate(2026, 11, 1), QTime(0, 0), QTimeZone::UTC),
               QDateTime(QDate(2027, 2, 1), QTime(0, 0), QTimeZone::UTC),
               known);
  EXPECT_TRUE(spy.wait(10000));
  return spy.isEmpty() ? FetchResult{} : spy.first().first().value<FetchResult>();
}

}  // namespace

TEST(CalDav, TheQueryAsksForEventsInTheWindowInUtc) {
  const QByteArray body = calendarQueryBody(QDateTime(QDate(2026, 11, 1), QTime(3, 0), QTimeZone::fromSecondsAheadOfUtc(3 * 3600)),
                                            QDateTime(QDate(2027, 2, 1), QTime(0, 0), QTimeZone::UTC));
  EXPECT_TRUE(body.contains(R"(<c:comp-filter name="VEVENT">)"));
  EXPECT_TRUE(body.contains(R"(start="20261101T000000Z")"));
  EXPECT_TRUE(body.contains(R"(end="20270201T000000Z")"));
  EXPECT_TRUE(discoveryBody().contains("calendar-home-set"));
}

TEST(CalDav, FromTheRootToThePrincipalToTheHome) {
  const QUrl root(QStringLiteral("https://cloud.corp.local/remote.php/dav/"));
  const Step s1 = nextStep(root, parseMultistatus(kRoot));
  EXPECT_EQ(s1.next, Next::Principal);
  EXPECT_EQ(s1.url, QUrl(QStringLiteral("https://cloud.corp.local/remote.php/dav/principals/users/me/")));

  const Step s2 = nextStep(s1.url, parseMultistatus(kPrincipal));
  EXPECT_EQ(s2.next, Next::Home);
  EXPECT_EQ(s2.url, QUrl(QStringLiteral("https://cloud.corp.local/remote.php/dav/calendars/me/")));

  const QList<QUrl> cals = calendarsIn(s2.url, parseMultistatus(kHome));
  ASSERT_EQ(cals.size(), 1) << "the task list and the inbox are left out";
  EXPECT_EQ(cals.first(), QUrl(QStringLiteral("https://cloud.corp.local/remote.php/dav/calendars/me/personal/")));
}

TEST(CalDav, AnAddressThatIsACalendarIsReadAsIs) {
  const QUrl cal(QStringLiteral("https://cloud.corp.local/remote.php/dav/calendars/me/personal"));
  Multistatus ms = parseMultistatus(kHome);
  ms.responses = {ms.responses.at(1)};
  const Step s = nextStep(cal, ms);
  EXPECT_EQ(s.next, Next::Calendar);
  EXPECT_EQ(s.url, cal);
}

TEST(CalDav, NotAMultistatusIsNotCalDav) {
  EXPECT_FALSE(parseMultistatus("<html><body>Login</body></html>").ok);
  EXPECT_EQ(nextStep(QUrl(QStringLiteral("https://x/")), parseMultistatus("{}")).next, Next::None);
}

TEST(CalDav, CalendarDataBecomesSubscriptionEvents) {
  const Multistatus ms = parseMultistatus(kReport);
  ASSERT_TRUE(ms.ok);
  ASSERT_EQ(ms.responses.size(), 1);
  const heap::cal::IcsImport in = importCalendarData(ms.responses);
  ASSERT_TRUE(in.recognised);
  ASSERT_EQ(in.events.size(), 1);
  const QVector<CalEvent> events = heap::cal::subscriptionEvents(in, QStringLiteral("dav1"));
  EXPECT_EQ(events.first().id, QStringLiteral("sub:dav1:standup-1"));
  EXPECT_EQ(events.first().title, QStringLiteral("Daily standup"));
  EXPECT_EQ(events.first().date, QDate(2026, 11, 16));
}

TEST(CalDav, AnEmptyWindowIsNotAnError) {
  EXPECT_TRUE(importCalendarData({}).recognised);
}

TEST(CalDav, ATruncatedMultistatusNeverReturnsAPartialCalendar) {
  QByteArray body = kReport;
  body.truncate(body.lastIndexOf("</d:multistatus>"));
  const Multistatus ms = parseMultistatus(body);
  EXPECT_FALSE(ms.ok);
  EXPECT_TRUE(ms.responses.isEmpty());
  EXPECT_FALSE(parseMultistatus("<html><d:multistatus xmlns:d=\"DAV:\"/></html>").ok);
  EXPECT_FALSE(parseMultistatus(kReport + "<extra/>").ok);
}

TEST(CalDav, AHomeAddressIsListedDirectly) {
  const QUrl home(QStringLiteral("https://cloud.corp.local/remote.php/dav/calendars/me/"));
  Multistatus ms = parseMultistatus(kHome);
  ms.responses = {ms.responses.first()};  // Depth 0 only describes the home itself.
  const Step step = nextStep(home, ms);
  EXPECT_EQ(step.next, Next::Home);
  EXPECT_EQ(step.url, home);
}

TEST(CalDav, ABadResourceRejectsTheWholeImport) {
  const Response good = parseMultistatus(kReport).responses.first();
  Response bad = good;
  for(const QString& data : {QString(),
                             QStringLiteral("<html>Login</html>"),
                             good.calendarData.left(good.calendarData.indexOf(QStringLiteral("END:VCALENDAR")))}) {
    bad.calendarData = data;
    const heap::cal::IcsImport in = importCalendarData({good, bad});
    EXPECT_FALSE(in.recognised);
    EXPECT_TRUE(in.events.isEmpty());
  }
  bad = good;
  bad.status = 403;
  EXPECT_FALSE(importCalendarData({good, bad}).recognised);
}

TEST(CalDavClient, ReadsFromAHomeAddress) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  server.route("PROPFIND /remote.php/dav/calendars/me/", {207, kHome, {}});
  server.route("REPORT /remote.php/dav/calendars/me/personal/", {207, kReport, {}});
  CalDavClient client;
  const FetchResult r = run(client, QUrl(server.base() + QStringLiteral("/remote.php/dav/calendars/me/")), {}, {});
  ASSERT_TRUE(r.ok) << r.error.toStdString();
  EXPECT_EQ(importCalendarData(r.results).events.size(), 1);
}

TEST(CalDavClient, RelativeHrefsResolveAgainstTheRedirectDestination) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  server.route("PROPFIND /dav", {301, {}, {{"Location", "/remote.php/dav/"}}});
  QByteArray root = kRoot;
  root.replace("<d:href>/remote.php/dav/principals/users/me/</d:href>", "<d:href>principals/users/me/</d:href>");
  server.route("PROPFIND /remote.php/dav/", {207, root, {}});
  server.route("PROPFIND /remote.php/dav/principals/users/me/", {207, kPrincipal, {}});
  server.route("PROPFIND /remote.php/dav/calendars/me/", {207, kHome, {}});
  server.route("REPORT /remote.php/dav/calendars/me/personal/", {207, kReport, {}});
  CalDavClient client;
  const FetchResult r = run(client, QUrl(server.base() + QStringLiteral("/dav")), {}, {});
  EXPECT_TRUE(r.ok) << r.error.toStdString();
  EXPECT_FALSE(server.lastRequest("PROPFIND /remote.php/dav/").body.isEmpty());
  EXPECT_TRUE(server.lastRequest("GET /remote.php/dav/").method.isEmpty());
}

TEST(CalDavClient, ARedirectLoopTerminates) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  server.route("PROPFIND /dav/", {301, {}, {{"Location", "/dav/"}}});
  CalDavClient client;
  const FetchResult r = run(client, QUrl(server.base() + QStringLiteral("/dav/")), {}, {});
  EXPECT_FALSE(r.ok);
  EXPECT_LE(server.requests().size(), CalDavClient::kMaxHops + 1);
}

TEST(CalDavClient, FailedResourcesAndBrokenReportsFailTheRead) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  const QUrl cal(server.base() + QStringLiteral("/cal/"));
  QByteArray badData = kReport;
  badData.replace("END:VCALENDAR", "");
  QByteArray forbidden = kReport;
  forbidden.replace("200 OK", "403 Forbidden");
  for(const QByteArray& body : {kReport.left(kReport.lastIndexOf("</d:multistatus>")), badData, forbidden}) {
    server.route("REPORT /cal/", {207, body, {}});
    CalDavClient client;
    const FetchResult r = run(client, cal, {}, {}, {cal});
    EXPECT_FALSE(r.ok);
    EXPECT_FALSE(r.error.isEmpty());
  }
}

TEST(CalDav, APasswordGoesOnlyOverHttpsOrToThisComputer) {
  EXPECT_TRUE(mayAuthenticate(QUrl(QStringLiteral("https://cloud.corp.local/"))));
  EXPECT_TRUE(mayAuthenticate(QUrl(QStringLiteral("http://127.0.0.1:5232/"))));
  EXPECT_TRUE(mayAuthenticate(QUrl(QStringLiteral("http://localhost:5232/"))));
  EXPECT_FALSE(mayAuthenticate(QUrl(QStringLiteral("http://cloud.corp.local/"))));
}

TEST(CalDavClient, DiscoversThenReadsAndRefreshesWithoutDiscovery) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  // The root first asks who we are; the rest answer as Nextcloud does.
  FakeHttpServer::Response challenge;
  challenge.status = 401;
  challenge.body = "";
  challenge.headers = {{"WWW-Authenticate", "Basic realm=\"Nextcloud\""}};
  server.routeSequence("PROPFIND /remote.php/dav/", {challenge, {207, kRoot, {}}});
  server.route("PROPFIND /remote.php/dav/principals/users/me/", {207, kPrincipal, {}});
  server.route("PROPFIND /remote.php/dav/calendars/me/", {207, kHome, {}});
  server.route("REPORT /remote.php/dav/calendars/me/personal/", {207, kReport, {}});

  CalDavClient client;
  const QUrl root(server.base() + QStringLiteral("/remote.php/dav/"));
  const FetchResult r = run(client, root, QStringLiteral("me"), QStringLiteral("pw"));
  ASSERT_TRUE(r.ok) << r.error.toStdString();
  ASSERT_EQ(r.calendars.size(), 1);
  EXPECT_EQ(importCalendarData(r.results).events.size(), 1);
  EXPECT_EQ(server.lastRequest("PROPFIND /remote.php/dav/").headers.value("authorization"),
            QByteArray("Basic ") + QByteArray("me:pw").toBase64());
  EXPECT_EQ(server.lastRequest("REPORT /remote.php/dav/calendars/me/personal/").headers.value("depth"), QByteArray("1"));
  EXPECT_TRUE(server.lastRequest("PROPFIND /remote.php/dav/calendars/me/tasks/").method.isEmpty());

  const qsizetype before = server.requests().size();
  CalDavClient again;
  const FetchResult r2 = run(again, root, QStringLiteral("me"), QStringLiteral("pw"), r.calendars);
  ASSERT_TRUE(r2.ok);
  ASSERT_EQ(server.requests().size() - before, 1) << "only the REPORT";
  EXPECT_EQ(server.requests().last().method, QByteArray("REPORT"));
}

TEST(CalDavClient, AWrongPasswordSaysSo) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  FakeHttpServer::Response challenge;
  challenge.status = 401;
  challenge.body = "";
  challenge.headers = {{"WWW-Authenticate", "Basic realm=\"x\""}};
  server.route("PROPFIND /dav/", challenge);
  CalDavClient client;
  const FetchResult r = run(client, QUrl(server.base() + QStringLiteral("/dav/")), QStringLiteral("me"), QStringLiteral("wrong"));
  EXPECT_FALSE(r.ok);
  EXPECT_EQ(r.error, QStringLiteral("auth"));
}

TEST(CalDavClient, AWebPageIsNotCalDav) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  server.route("PROPFIND /", {200, "<html>hello</html>", {}});
  CalDavClient client;
  const FetchResult r = run(client, QUrl(server.base() + QStringLiteral("/")), QString(), QString());
  EXPECT_FALSE(r.ok);
  EXPECT_EQ(r.error, QStringLiteral("notCalDav"));
}

// The password belongs to the address the user typed. A server (or anyone
// rewriting its answer) that names another origin in a href must not get it
// sent there: both servers are loopback here, so "https or loopback" alone
// would let it through.
TEST(CalDavClient, APasswordNeverGoesToAnotherOriginNamedInAHref) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer typed;
  FakeHttpServer other;
  FakeHttpServer::Response challenge;
  challenge.status = 401;
  challenge.body = "";
  challenge.headers = {{"WWW-Authenticate", "Basic realm=\"x\""}};
  QByteArray root = kRoot;
  root.replace("<d:href>/remote.php/dav/principals/users/me/</d:href>",
               "<d:href>" + other.base().toUtf8() + "/remote.php/dav/principals/users/me/</d:href>");
  typed.route("PROPFIND /remote.php/dav/", {207, root, {}});
  other.route("PROPFIND /remote.php/dav/principals/users/me/", challenge);

  CalDavClient client;
  const FetchResult r = run(client, QUrl(typed.base() + QStringLiteral("/remote.php/dav/")), QStringLiteral("me"), QStringLiteral("pw"));
  for(const FakeHttpServer::Request& req : other.requests()) {
    EXPECT_TRUE(req.headers.value("authorization").isEmpty()) << "credentials sent to " << req.key().toStdString();
  }
  EXPECT_TRUE(other.requests().isEmpty()) << "the other origin is not asked at all";
  EXPECT_FALSE(r.ok);
  EXPECT_EQ(r.error, QStringLiteral("crossOrigin"));
}

// A calendar saved from an earlier read is refreshed only on the typed origin.
TEST(CalDavClient, AKnownCalendarOnAnotherOriginIsNotAsked) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer typed;
  FakeHttpServer other;
  CalDavClient client;
  const FetchResult r = run(client,
                            QUrl(typed.base() + QStringLiteral("/dav/")),
                            QStringLiteral("me"),
                            QStringLiteral("pw"),
                            {QUrl(other.base() + QStringLiteral("/dav/calendars/me/personal/"))});
  EXPECT_TRUE(other.requests().isEmpty());
  EXPECT_EQ(r.error, QStringLiteral("crossOrigin"));
}

TEST(CalDav, SameOriginIsSchemeHostAndPort) {
  const QUrl typed(QStringLiteral("https://Cloud.corp.local/remote.php/dav/"));
  EXPECT_TRUE(sameOrigin(typed, QUrl(QStringLiteral("https://cloud.corp.local:443/remote.php/dav/principals/me/"))));
  EXPECT_FALSE(sameOrigin(typed, QUrl(QStringLiteral("http://cloud.corp.local/remote.php/dav/"))));
  EXPECT_FALSE(sameOrigin(typed, QUrl(QStringLiteral("https://cloud.corp.local:8443/"))));
  EXPECT_FALSE(sameOrigin(typed, QUrl(QStringLiteral("https://evil.example/"))));
  EXPECT_FALSE(sameOrigin(typed, QUrl(QStringLiteral("https://cloud.corp.local.evil.example/"))));
}

TEST(CalDavClient, APasswordNeverFollowsARedirectToAnotherOrigin) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer typed;
  FakeHttpServer other;
  FakeHttpServer::Response challenge;
  challenge.status = 401;
  challenge.body = "";
  challenge.headers = {{"WWW-Authenticate", "Basic realm=\"x\""}};
  FakeHttpServer::Response moved;
  moved.status = 301;
  moved.body = "";
  moved.headers = {{"Location", other.base().toUtf8() + "/dav/"}};
  typed.route("PROPFIND /dav/", moved);
  other.route("PROPFIND /dav/", challenge);

  CalDavClient client;
  run(client, QUrl(typed.base() + QStringLiteral("/dav/")), QStringLiteral("me"), QStringLiteral("pw"));
  for(const FakeHttpServer::Request& r : other.requests()) {
    EXPECT_TRUE(r.headers.value("authorization").isEmpty()) << "credentials sent to " << r.key().toStdString();
  }
}

TEST(CalDav, StandaloneCancelledVeventDoesNotAbortSync) {
  const QByteArray body = R"(<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav">
 <d:response>
  <d:href>/cal/ok.ics</d:href>
  <d:propstat>
   <d:prop>
    <d:getetag>"e1"</d:getetag>
    <cal:calendar-data>BEGIN:VCALENDAR&#13;
VERSION:2.0&#13;
BEGIN:VEVENT&#13;
UID:ok-1&#13;
DTSTART:20261116T100000Z&#13;
DTEND:20261116T110000Z&#13;
SUMMARY:Active meeting&#13;
END:VEVENT&#13;
END:VCALENDAR&#13;
</cal:calendar-data>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
 <d:response>
  <d:href>/cal/cancelled.ics</d:href>
  <d:propstat>
   <d:prop>
    <d:getetag>"e2"</d:getetag>
    <cal:calendar-data>BEGIN:VCALENDAR&#13;
VERSION:2.0&#13;
BEGIN:VEVENT&#13;
UID:gone-1&#13;
DTSTART:20261116T120000Z&#13;
DTEND:20261116T130000Z&#13;
STATUS:CANCELLED&#13;
SUMMARY:Cancelled meeting&#13;
END:VEVENT&#13;
END:VCALENDAR&#13;
</cal:calendar-data>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
</d:multistatus>)";
  const Multistatus ms = parseMultistatus(body);
  ASSERT_TRUE(ms.ok);
  const heap::cal::IcsImport imp = importCalendarData(ms.responses, QTimeZone::UTC, {}, QStringLiteral("cal1"));
  ASSERT_TRUE(imp.recognised);
  ASSERT_EQ(imp.events.size(), 1);
  EXPECT_EQ(imp.cancelledCount, 1);
  EXPECT_EQ(imp.events.first().etag, QStringLiteral("\"e1\""));
  EXPECT_EQ(imp.events.first().remoteHref, QStringLiteral("/cal/ok.ics"));
  EXPECT_EQ(imp.events.first().calendarId, QStringLiteral("cal1"));
}

TEST(CalDav, ParsesColorSyncTokenAndUpdatesPartstat) {
  const QByteArray home = R"(<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav" xmlns:a="http://apple.com/ns/ical/">
 <d:response>
  <d:href>/dav/calendars/me/work/</d:href>
  <d:propstat>
   <d:prop>
    <d:resourcetype><d:collection/><cal:calendar/></d:resourcetype>
    <d:displayname>Work</d:displayname>
    <a:calendar-color>#4F8DF7FF</a:calendar-color>
    <d:sync-token>https://server/sync/100</d:sync-token>
   </d:prop>
   <d:status>HTTP/1.1 200 OK</d:status>
  </d:propstat>
 </d:response>
</d:multistatus>)";
  const auto infos = calendarInfosIn(QUrl(QStringLiteral("https://server/dav/calendars/me/")), parseMultistatus(home));
  ASSERT_EQ(infos.size(), 1);
  EXPECT_EQ(infos.first().color, QStringLiteral("#4f8df7"));
  EXPECT_EQ(infos.first().syncToken, QStringLiteral("https://server/sync/100"));

  const QString ics = QStringLiteral(
      "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:m1\r\n"
      "DTSTART:20261116T100000Z\r\nDTEND:20261116T103000Z\r\n"
      "ATTENDEE;CN=\"Me\";PARTSTAT=NEEDS-ACTION:mailto:me@corp.local\r\n"
      "END:VEVENT\r\nEND:VCALENDAR\r\n");
  const QString updated = updateAttendeePartstat(ics, {QStringLiteral("me@corp.local")}, QStringLiteral("accepted"));
  EXPECT_TRUE(updated.contains(QStringLiteral("PARTSTAT=ACCEPTED")));
  EXPECT_FALSE(updated.contains(QStringLiteral("PARTSTAT=NEEDS-ACTION")));
}

TEST(CalDavClient, PutAndDeleteSendIfMatchEtag) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  server.route("PUT /dav/cal/ev1.ics", {204, {}, {{"ETag", "\"v2\""}}});
  server.route("DELETE /dav/cal/ev1.ics", {204, {}, {}});
  const QUrl origin(server.base() + QStringLiteral("/dav/"));
  const QUrl evUrl(server.base() + QStringLiteral("/dav/cal/ev1.ics"));

  CalDavClient putter;
  QSignalSpy putSpy(&putter, &CalDavClient::writeFinished);
  putter.putEvent(origin, evUrl, "BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n", QStringLiteral("\"v1\""), {}, {});
  ASSERT_TRUE(putSpy.wait(10000));
  const auto pr = putSpy.first().first().value<WriteResult>();
  EXPECT_TRUE(pr.ok);
  EXPECT_EQ(pr.etag, QStringLiteral("\"v2\""));
  EXPECT_EQ(server.lastRequest("PUT /dav/cal/ev1.ics").headers.value("if-match"), QByteArray("\"v1\""));

  CalDavClient deleter;
  QSignalSpy delSpy(&deleter, &CalDavClient::writeFinished);
  deleter.deleteEvent(origin, evUrl, QStringLiteral("\"v2\""), {}, {});
  ASSERT_TRUE(delSpy.wait(10000));
  EXPECT_TRUE(delSpy.first().first().value<WriteResult>().ok);
  EXPECT_EQ(server.lastRequest("DELETE /dav/cal/ev1.ics").headers.value("if-match"), QByteArray("\"v2\""));
}

TEST(MeetingLink, RespectsPriorityAndSkipsNoise) {
  EXPECT_EQ(heap::cal::extractMeetingLink(QStringLiteral("https://meet.google.com/abc-defg-hij"),
                                            QStringLiteral("https://us02web.zoom.us/j/123"),
                                            QStringLiteral("https://teams.microsoft.com/l/meetup-join/xyz"),
                                            QStringLiteral("https://example.com/info")),
            QStringLiteral("https://meet.google.com/abc-defg-hij"));

  EXPECT_EQ(heap::cal::extractMeetingLink(QString(),
                                            QStringLiteral("Room 4"),
                                            QStringLiteral("Banner https://corp.example/logo.png and https://telemost.yandex.ru/j/999"),
                                            QStringLiteral("https://safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.com")),
            QStringLiteral("https://telemost.yandex.ru/j/999"));

  // SafeLink wrapping a known Teams meeting is unwrapped safely.
  EXPECT_EQ(heap::cal::extractMeetingLink(
                QString(),
                QString(),
                QStringLiteral("Join: https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2Fabc&data=1"),
                QString()),
            QStringLiteral("https://teams.microsoft.com/l/meetup-join/abc"));

  // Plain banner/safelink fallback yields empty instead of junk.
  EXPECT_TRUE(heap::cal::extractMeetingLink(QString(), QString(), QStringLiteral("https://corp.example/banner.png"), QString()).isEmpty());
}

TEST(GoogleAndGraphCalendar, ParsesSyncTokensAndBuildsRsvpPayloads) {
  const QByteArray gEvents = R"({
    "nextSyncToken": "tok-123",
    "items": [
      {
        "id": "g1",
        "etag": "\"ge1\"",
        "summary": "Sync",
        "hangoutLink": "https://meet.google.com/aaa-bbbb-ccc",
        "start": {"dateTime": "2026-11-16T10:00:00Z", "timeZone": "UTC"},
        "end": {"dateTime": "2026-11-16T10:30:00Z", "timeZone": "UTC"},
        "attendees": [{"email": "me@example.com", "self": true, "responseStatus": "accepted"}]
      },
      {"id": "g2", "status": "cancelled"}
    ]
  })";
  const auto gr = heap::cal::google::parseEventsPage(gEvents, QStringLiteral("primary"), QStringLiteral("goog1"), QTimeZone::UTC);
  ASSERT_TRUE(gr.ok);
  EXPECT_EQ(gr.nextSyncToken, QStringLiteral("tok-123"));
  ASSERT_EQ(gr.events.size(), 1);
  EXPECT_EQ(gr.events.first().conferenceUrl, QStringLiteral("https://meet.google.com/aaa-bbbb-ccc"));
  EXPECT_EQ(gr.events.first().response, QStringLiteral("accepted"));
  EXPECT_EQ(gr.deletedIds, QStringList{QStringLiteral("sub:goog1:g2")});
  EXPECT_TRUE(heap::cal::google::rsvpPatchJson(QStringLiteral("me@example.com"), QStringLiteral("tentative"), gr.events.first().attendeeList)
                  .contains("\"tentative\""));

  const QByteArray msEvents = R"({
    "@odata.deltaLink": "https://graph.microsoft.com/v1.0/delta?token=xyz",
    "value": [
      {
        "id": "m1",
        "@odata.etag": "W/\"1\"",
        "subject": "Weekly",
        "onlineMeeting": {"joinUrl": "https://teams.microsoft.com/l/meetup-join/123"},
        "responseStatus": {"response": "tentativelyAccepted"},
        "start": {"dateTime": "2026-11-16T14:00:00", "timeZone": "UTC"},
        "end": {"dateTime": "2026-11-16T15:00:00", "timeZone": "UTC"}
      },
      {"id": "m2", "@removed": {"reason": "deleted"}}
    ]
  })";
  const auto mr = heap::cal::graph::parseEventsDelta(msEvents, QStringLiteral("cal1"), QStringLiteral("ms1"), QTimeZone::UTC);
  ASSERT_TRUE(mr.ok);
  EXPECT_EQ(mr.deltaLink, QStringLiteral("https://graph.microsoft.com/v1.0/delta?token=xyz"));
  ASSERT_EQ(mr.events.size(), 1);
  EXPECT_EQ(mr.events.first().conferenceUrl, QStringLiteral("https://teams.microsoft.com/l/meetup-join/123"));
  EXPECT_EQ(mr.events.first().response, QStringLiteral("tentative"));
  EXPECT_EQ(mr.deletedIds, QStringList{QStringLiteral("sub:ms1:m2")});
  EXPECT_EQ(heap::cal::graph::rsvpActionPath(QStringLiteral("tentative")), QStringLiteral("tentativelyAccept"));
}

int main(int argc, char** argv) {
  const QCoreApplication app(argc, argv);
  qRegisterMetaType<heap::cal::dav::FetchResult>();
  qRegisterMetaType<heap::cal::dav::WriteResult>();
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
