// CalDAV calendars: the request bodies, reading a server's
// multistatus answers, the way from a DAV root to the calendars, and one read
// end to end against a local server — discovery, a task list left out, the
// password sent only when asked, and a refresh that skips discovery.
#include "FakeHttpServer.h"

#include "cal/CalDav.h"
#include "cal/CalDavClient.h"
#include "cal/IcsSubscription.h"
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
  ASSERT_GE(server.requests().size(), 2);
  EXPECT_TRUE(server.requests().constFirst().headers.value("authorization").isEmpty());
  EXPECT_EQ(server.requests().at(1).body, server.requests().constFirst().body);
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
  EXPECT_EQ(server.requests().size(), 2);
  EXPECT_TRUE(server.requests().constFirst().headers.value("authorization").isEmpty());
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

namespace {
const QByteArray kAppointment =
    "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:u1\r\n"
    "DTSTART:20270108T080000Z\r\nDTEND:20270108T090000Z\r\nSEQUENCE:2\r\nSUMMARY:Sync\r\n"
    "X-SOURCE:preserve\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER:-PT15M\r\nEND:VALARM\r\n"
    "END:VEVENT\r\nEND:VCALENDAR\r\n";

Response writable() {
  Response r;
  r.etag = "\"v1\"";
  r.resource = QUrl("https://calendar.test/work/event.ics");
  r.writeContent = true;
  r.calendarData = QString::fromUtf8(kAppointment);
  return r;
}
}  // namespace

TEST(CalDav, RequiresStrongEntityTagAndExplicitMemberPrivileges) {
  const QByteArray xml = R"(<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
    <d:response><d:href>/work/event.ics</d:href>
    <d:propstat><d:prop>
      <d:getetag>"v7"</d:getetag>
      <d:current-user-privilege-set><d:privilege><d:write-content/></d:privilege></d:current-user-privilege-set>
      <c:calendar-user-address-set><d:href>mailto:ME@corp.test</d:href></c:calendar-user-address-set>
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
    <d:propstat><d:prop><d:current-user-privilege-set><d:privilege><c:schedule-send-reply/></d:privilege>
    </d:current-user-privilege-set></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
    </d:response></d:multistatus>)";
  const auto data = parseMultistatus(xml);
  ASSERT_EQ(data.responses.size(), 1);
  const auto r = data.responses.first();
  EXPECT_TRUE(r.writeContent);
  EXPECT_FALSE(r.sendReply);
  EXPECT_EQ(r.addresses, QStringList{"me@corp.test"});
  EXPECT_TRUE(strongEtag(r.etag));
  EXPECT_FALSE(strongEtag("W/\"v7\""));
  EXPECT_FALSE(strongEtag("*"));
  EXPECT_FALSE(strongEtag("\"v7\"\r\n"));
  const QUrl cal("https://calendar.test/work/");
  EXPECT_TRUE(calendarMember(cal, resolve(cal, r.href)));
  EXPECT_FALSE(calendarMember(cal, resolve(cal, "/personal/event.ics")));
  EXPECT_FALSE(calendarMember(cal, resolve(cal, "https://other.test/work/event.ics")));
}

TEST(CalDav, MovePreservesDurationAlarmAndExtensionAndMustBeReadBack) {
  const auto r = writable();
  const auto target = changeTarget(r, "worker");
  EXPECT_EQ(target.value("actions").toStringList(), QStringList{"move"});
  const QDateTime start(QDate(2027, 1, 8), QTime(13, 30), QTimeZone::UTC);
  const auto changed = changedCalendar(kAppointment, target, "move", start);
  EXPECT_TRUE(changed.contains("DTEND:20270108T143000Z"));
  EXPECT_TRUE(changed.contains("SEQUENCE:3"));
  EXPECT_TRUE(changed.contains("X-SOURCE:preserve"));
  EXPECT_TRUE(changed.contains("TRIGGER:-PT15M"));
  EXPECT_FALSE(verifyChange(kAppointment, target, "move", start));
  EXPECT_TRUE(verifyChange(changed, target, "move", start));
  EXPECT_TRUE(changedCalendar(QByteArray(kAppointment).replace("UID:u1", "UID:u2"), target, "move", start).isEmpty());
}

TEST(CalDav, ReplyRequiresServerSchedulingAndOneExactGuest) {
  auto r = writable();
  const auto invitation =
      QByteArray(kAppointment)
          .replace("SUMMARY:Sync",
                   "ORGANIZER:mailto:host@corp.test\r\nATTENDEE;CN=\"Alex; B\";RSVP=TRUE;PARTSTAT=NEEDS-ACTION:mailto:me@corp.test\r\n"
                   "ATTENDEE;CN=Alex;PARTSTAT=DECLINED:mailto:other@corp.test\r\nSUMMARY:Sync");
  r.calendarData = QString::fromUtf8(invitation);
  r.addresses = {"me@corp.test"};
  EXPECT_TRUE(changeTarget(r, "worker").value("actions").toStringList().isEmpty());
  r.autoSchedule = true;
  EXPECT_TRUE(changeTarget(r, "worker").value("actions").toStringList().isEmpty());
  r.sendReply = true;
  const auto target = changeTarget(r, "worker");
  EXPECT_TRUE(target.value("actions").toStringList().contains("accepted"));
  EXPECT_FALSE(target.value("actions").toStringList().contains("move"));
  const auto reply = changedCalendar(invitation, target, "accepted", {});
  EXPECT_TRUE(reply.contains("ATTENDEE;CN=\"Alex; B\";PARTSTAT=ACCEPTED:mailto:me@corp.test"));
  EXPECT_TRUE(reply.contains("ATTENDEE;CN=Alex;PARTSTAT=DECLINED:mailto:other@corp.test"));
  EXPECT_TRUE(verifyChange(reply, target, "accepted", {}));
  EXPECT_FALSE(verifyChange(invitation, target, "accepted", {}));
  r.addresses << "other@corp.test";
  EXPECT_TRUE(changeTarget(r, "worker").value("actions").toStringList().isEmpty());
}

TEST(CalDavClient, MoveRequiresFreshGetAndIfMatchAndReadback) {
  for(int mode = 0; mode < 4; ++mode) {
    heap::net::Network::instance().resetForTests();
    FakeHttpServer server;
    auto r = writable();
    r.resource = QUrl(server.base() + "/work/event.ics");
    const auto target = changeTarget(r, "worker");
    const QDateTime start(QDate(2027, 1, 8), QTime(13, 30), QTimeZone::UTC);
    const auto changed = changedCalendar(kAppointment, target, "move", start);
    server.routeSequence("GET /work/event.ics",
                         {{200, kAppointment, {{"ETag", mode == 1 ? "\"v3\"" : "\"v1\""}}},
                          {200, mode == 3 ? kAppointment : changed, {{"ETag", "\"v2\""}}}});
    server.route("PUT /work/event.ics", {mode == 2 ? 412 : 204, {}, {}});
    CalDavClient client;
    QSignalSpy spy(&client, &CalDavClient::finished);
    client.submit(QUrl(server.base()), "worker", "synthetic", target, "move", start);
    ASSERT_TRUE(spy.wait(10000));
    const auto result = spy.first().first().value<FetchResult>();
    EXPECT_EQ(result.ok, mode == 0);
    if(mode == 1 || mode == 2) {
      EXPECT_EQ(result.error, "conflict");
    }
    if(mode == 3) {
      EXPECT_EQ(result.error, "unconfirmed");
    }
    const auto put = server.lastRequest("PUT /work/event.ics");
    if(mode == 1) {
      EXPECT_TRUE(put.method.isEmpty());
    } else {
      EXPECT_EQ(put.headers.value("if-match"), QByteArray("\"v1\""));
      EXPECT_TRUE(put.body.contains("DTSTART:20270108T133000Z"));
    }
    EXPECT_EQ(server.requests().size(), mode == 1 ? 1 : mode == 2 ? 2 : 3);
  }
}

TEST(CalDavClient, DiscoversAddressAndSchedulingPrivilegeOnTheAuthenticatedOutbox) {
  heap::net::Network::instance().resetForTests();
  FakeHttpServer server;
  const QByteArray report = QByteArray(R"(<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
    <d:response><d:href>/work/event.ics</d:href><d:propstat><d:prop>
    <d:owner><d:href>/me/</d:href></d:owner>
    <d:current-user-principal><d:href>/me/</d:href></d:current-user-principal>
    <d:current-user-privilege-set><d:privilege><d:write-content/></d:privilege></d:current-user-privilege-set>
    <d:getetag>"v7"</d:getetag>
    <c:calendar-data>)") + kAppointment +
                            R"(</c:calendar-data></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>)";
  server.route("REPORT /work/", {207, report, {}});
  server.route("OPTIONS /work/", {200, {}, {{"DAV", "calendar-access, calendar-auto-schedule"}}});
  server.route("PROPFIND /me/",
               {207,
                R"(<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
    <d:response><d:href>/me/</d:href><d:propstat><d:prop>
    <c:calendar-user-address-set><d:href>mailto:worker@example.test</d:href></c:calendar-user-address-set>
    <c:schedule-outbox-URL><d:href>/outbox/</d:href></c:schedule-outbox-URL>
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>)",
                {}});
  server.route("PROPFIND /outbox/",
               {207,
                R"(<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
    <d:response><d:href>/outbox/</d:href><d:propstat><d:prop>
    <d:current-user-privilege-set><d:privilege><c:schedule-send-reply/></d:privilege></d:current-user-privilege-set>
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>)",
                {}});
  CalDavClient client;
  QSignalSpy spy(&client, &CalDavClient::finished);
  const QUrl url(server.base() + "/work/");
  client.fetch(url, "worker", "synthetic", QDateTime::currentDateTime(), QDateTime::currentDateTime().addDays(1), {url}, true);
  ASSERT_TRUE(spy.wait(10000));
  const auto reply = spy.first().first().value<FetchResult>();
  ASSERT_TRUE(reply.ok);
  ASSERT_EQ(reply.results.size(), 1);
  EXPECT_TRUE(reply.results.first().autoSchedule);
  EXPECT_TRUE(reply.results.first().sendReply);
  EXPECT_FALSE(reply.results.first().sendInvite);
  EXPECT_EQ(reply.results.first().addresses, QStringList{"worker@example.test"});
}

int main(int argc, char** argv) {
  const QCoreApplication app(argc, argv);
  qRegisterMetaType<heap::cal::dav::FetchResult>();
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
