// Live tracker updates (dogfood 2026-10-19, item 14), through AppController:
// the probe pulls only when the tracker says something changed, the setting
// turns it all off, a catch-up pulls once, and nothing is ever written.
// Tracker traffic goes to a local FakeHttpServer, never a live API.

#include "AppController.h"
#include "FakeHttpServer.h"

#include "integrations/LiveSync.h"
#include "platform/Paths.h"

#include <QApplication>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QTemporaryDir>

#include <gtest/gtest.h>

#include <algorithm>
#include <memory>

namespace liveupdates {

using heap::testing::FakeHttpServer;

QByteArray searchAnswer(const char* updated) {
  return QByteArray(R"({"issues":[{"key":"HT-5","fields":{"summary":"five","status":{"name":"To Do"},"updated":")") + updated +
         QByteArray(R"("}}]})");
}

class LiveUpdates : public ::testing::Test {
 protected:
  void SetUp() override {
    ASSERT_TRUE(dir_.isValid());
    heap::paths::setDataDir(dir_.path());
    app_ = std::make_unique<::AppController>();
    app_->tasks()->reset({});
    app_->setLanguage(QStringLiteral("en"));
    app_->setAppSettingsJson(QStringLiteral("{}"));
  }

  void TearDown() override {
    app_->setAppSettingsJson(QStringLiteral("{}"));
    app_->setIntegrationSecret(QStringLiteral("jira"), QStringLiteral("token"), QString());
    app_->setIntegrationSecret(QStringLiteral("gitlab"), QStringLiteral("token"), QString());
    app_.reset();
  }

  void connectJira(FakeHttpServer& server, bool live) {
    server.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Cloud"})", {}});
    server.route("POST /rest/api/3/search/jql", {200, searchAnswer("2026-10-19T10:00:00.000+0000"), {}});
    app_->setIntegrationSecret(QStringLiteral("jira"), QStringLiteral("token"), QStringLiteral("tok"));
    QJsonObject integrations{{QStringLiteral("jira"),
                              QJsonObject{{QStringLiteral("connected"), true},
                                          {QStringLiteral("baseUrl"), server.base()},
                                          {QStringLiteral("email"), QStringLiteral("me@example.com")},
                                          {QStringLiteral("jql"), QStringLiteral("project = HT")}}}};
    if(!live) {
      integrations.insert(QStringLiteral("liveUpdates"), false);
    }
    app_->setAppSettingsJson(
        QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("integrations"), integrations}}).toJson(QJsonDocument::Compact)));
  }

  // Searches the server got: probes ask for one issue, pulls for a page.
  static int probes(const FakeHttpServer& server) {
    int n = 0;
    for(const auto& r : server.requests()) {
      n += r.key() == "POST /rest/api/3/search/jql" && QJsonDocument::fromJson(r.body).object().value("maxResults").toInt() == 1 ? 1 : 0;
    }
    return n;
  }

  // A pull's page, not the status-history lookup that may follow it (that
  // search expands the changelog).
  static int pulls(const FakeHttpServer& server) {
    int n = 0;
    for(const auto& r : server.requests()) {
      const QJsonObject body = QJsonDocument::fromJson(r.body).object();
      n += r.key() == "POST /rest/api/3/search/jql" && body.value("maxResults").toInt() > 1 &&
                   !body.value("expand").toVariant().toString().contains("changelog")
               ? 1
               : 0;
    }
    return n;
  }

  static int writes(const FakeHttpServer& server) {
    int n = 0;
    for(const auto& r : server.requests()) {
      // The success callback reloads the comments, sometimes before
      // waitUntil runs again. Neither that GET nor a preflight is a write.
      n += (r.method == "PUT" || r.method == "PATCH" || r.method == "DELETE" ||
            (r.method == "POST" && (r.path.endsWith("/transitions") || r.path.endsWith("/comment"))))
               ? 1
               : 0;
    }
    return n;
  }

  // Waits until the jira pull has answered and its state is in.
  bool pulledOnce() {
    return heap::testing::waitUntil([this]() {
      return app_->liveProbeState(QStringLiteral("jira")).lastPull.isValid() && !app_->syncing();
    });
  }

  QTemporaryDir dir_;
  std::unique_ptr<::AppController> app_;
};

TEST_F(LiveUpdates, ProfileSwitchDuringFirstPullDoesNotRedirectItAndOnlyAnExplicitMoveCanResumeHere) {
  FakeHttpServer server;
  connectJira(server, true);
  const QString owner = app_->activeProfileId();
  const auto now = QDateTime::currentDateTime();
  app_->syncProvider("jira");
  ASSERT_TRUE(app_->syncing());
  const auto cfg = [this]() {
    return QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value("jira").toObject();
  };
  ASSERT_EQ(cfg().value("profileId").toString(), owner);
  const QString other = app_->createProfile(QStringLiteral("Other-") + QString::number(now.toMSecsSinceEpoch()));
  ASSERT_FALSE(other.isEmpty());
  ASSERT_EQ(app_->activeProfileId(), other);
  ASSERT_TRUE(heap::testing::waitUntil([this]() {
    return !app_->syncing();
  }));
  EXPECT_FALSE(app_->liveProbeState("jira").lastPull.isValid());
  EXPECT_EQ(app_->tasks()->rowCount(), 0);
  EXPECT_EQ(pulls(server), 1);
  const auto count = server.requests().size();
  app_->liveTickAt(now);
  app_->liveCatchUpAt(now.addSecs(3600));
  app_->syncNow(false);
  app_->syncNow(true);
  app_->syncProvider("jira");
  EXPECT_FALSE(app_->syncing());
  EXPECT_TRUE(app_->integrationHealth().first().toMap().value("elsewhere").toBool());
  EXPECT_EQ(cfg().value("profileId").toString(), owner);
  const auto request = app_->trackerProfileChange("jira", other);
  const auto key = request.value("key").toString();
  ASSERT_FALSE(key.isEmpty());
  app_->setActiveProfileId(owner);
  EXPECT_FALSE(app_->changeTrackerProfile("jira", other, key));
  app_->setActiveProfileId(other);
  EXPECT_EQ(server.requests().size(), count);
  ASSERT_TRUE(app_->changeTrackerProfile("jira", other, app_->trackerProfileChange("jira", other).value("key").toString()));
  app_->syncProvider("jira");
  ASSERT_TRUE(pulledOnce());
  EXPECT_EQ(pulls(server), 2);
  EXPECT_EQ(probes(server), 0);
  EXPECT_EQ(writes(server), 0);
  EXPECT_EQ(app_->tasks()->rowCount(), 1);
  app_->setActiveProfileId(owner);
  EXPECT_EQ(app_->tasks()->rowCount(), 0);
  app_->deleteProfile(other);
}

TEST_F(LiveUpdates, SwitchingJiraDropsThePreviousPullAndOnlyTheActiveSlotCanResume) {
  FakeHttpServer first;
  FakeHttpServer second;
  connectJira(first, true);
  const auto id = QStringLiteral("jira");
  const auto change = [&](const QString& slot, const QString& name = QString()) {
    const auto preview = app_->trackerConnectionChange(id, slot, name);
    return app_->changeTrackerConnection(id, slot, name, preview.value("key").toString());
  };
  app_->syncProvider(id);
  ASSERT_TRUE(app_->syncing());
  ASSERT_TRUE(change("add", "Second"));
  ASSERT_FALSE(app_->syncing());
  EXPECT_FALSE(app_->hasIntegrationSecret(id, "token"));
  EXPECT_TRUE(app_->tasks()->items().isEmpty());
  second.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Cloud"})", {}});
  second.route("POST /rest/api/3/search/jql", {200, searchAnswer("2026-10-19T10:00:00.000+0000"), {}});
  auto settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
  auto integrations = settings.value("integrations").toObject();
  auto jira = integrations.value(id).toObject();
  jira.insert("baseUrl", second.base());
  jira.insert("email", "two@example.invalid");
  integrations.insert(id, jira);
  settings.insert("integrations", integrations);
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson()));
  app_->setIntegrationSecret(id, "token", "second-pat");
  app_->connectIntegrationManually(id);
  app_->syncProvider(id);
  ASSERT_TRUE(pulledOnce());
  EXPECT_EQ(pulls(second), 1);
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  EXPECT_EQ(app_->tasks()->items().first().externalUrl, second.base() + "/browse/HT-5");
  ASSERT_TRUE(change("primary"));
  EXPECT_EQ(app_->integrationSecret(id, "token"), "tok");
  app_->syncProvider(id);
  ASSERT_TRUE(pulledOnce());
  ASSERT_EQ(app_->tasks()->rowCount(), 2);
  EXPECT_EQ(writes(first), 0);
  EXPECT_EQ(writes(second), 0);
}

TEST_F(LiveUpdates, OnlyTheConfirmedCommentIsPublishedAndFailuresKeepTheDraft) {
  FakeHttpServer server;
  connectJira(server, true);
  app_->liveTickAt(QDateTime::currentDateTime());
  ASSERT_TRUE(pulledOnce());
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  const auto id = app_->tasks()->items().first().id;
  app_->setTaskCommentDraft(id, QStringLiteral("Fixed in MR 73"));
  ASSERT_FALSE(app_->canPostTicketComment(id));
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  EXPECT_EQ(writes(server), 0);
  EXPECT_FALSE(app_->taskCommentDraft(id).isEmpty());

  auto settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
  auto integrations = settings.value("integrations").toObject();
  auto jira = integrations.value("jira").toObject();
  jira.insert("writeComments", true);
  integrations.insert("jira", jira);
  settings.insert("integrations", integrations);
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson()));
  ASSERT_TRUE(app_->canPostTicketComment(id));
  const auto path = QByteArrayLiteral("POST /rest/api/3/issue/HT-5/comment");
  server.route("GET /rest/api/3/issue/HT-5", {200, R"({"key":"HT-5","fields":{"project":{"key":"HT"}}})", {}});
  server.route(path, {403, R"({"errorMessages":["Not allowed"]})", {}});
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_EQ(writes(server), 1);
  EXPECT_EQ(app_->taskCommentDraft(id), QStringLiteral("Fixed in MR 73"));
  // A 403 revokes the grant. Restoring access on the server alone must
  // not publish this draft until the user also opts back into comments.
  server.route(path, {201, R"({"id":"20"})", {}});
  server.route("GET /rest/api/3/issue/HT-5/comment", {200, R"({"comments":[],"total":0})", {}});
  ASSERT_FALSE(app_->canPostTicketComment(id));
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  EXPECT_EQ(writes(server), 1);
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson()));
  ASSERT_TRUE(app_->canPostTicketComment(id));
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return writes(server) == 2;
  }));
  app_->setTaskCommentDraft(id, QStringLiteral("Another update"));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_EQ(app_->taskCommentDraft(id), QStringLiteral("Another update"));
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_TRUE(app_->taskCommentDraft(id).isEmpty());
  int posted = 0;
  for(const auto& req : server.requests()) {
    if(req.key() == path) {
      ++posted;
      EXPECT_EQ(QJsonDocument::fromJson(req.body).object().value("body").toObject().value("type").toString(), "doc");
    }
  }
  EXPECT_EQ(posted, 3);
}

TEST_F(LiveUpdates, CorporateJiraPostsWikiToVersionTwo) {
  FakeHttpServer server;
  connectJira(server, true);
  server.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Server"})", {}});
  server.route("POST /rest/api/2/search", {200, searchAnswer("2026-10-19T10:00:00.000+0000"), {}});
  auto settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
  auto integrations = settings.value("integrations").toObject();
  auto jira = integrations.value("jira").toObject();
  jira.insert("writeComments", true);
  integrations.insert("jira", jira);
  settings.insert("integrations", integrations);
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson()));
  app_->liveTickAt(QDateTime::currentDateTime());
  ASSERT_TRUE(pulledOnce());
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  const auto id = app_->tasks()->items().first().id;
  const auto path = QByteArrayLiteral("POST /rest/api/2/issue/HT-5/comment");
  server.route("GET /rest/api/2/issue/HT-5", {200, R"({"key":"HT-5","fields":{"project":{"key":"HT"}}})", {}});
  server.route(path, {201, R"({"id":"42"})", {}});
  server.route("GET /rest/api/2/issue/HT-5/comment", {200, R"({"comments":[],"total":0})", {}});
  app_->setTaskCommentDraft(id, QStringLiteral("Resolved"));
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_TRUE(app_->taskCommentDraft(id).isEmpty());
  int posted = 0;
  for(const auto& req : server.requests()) {
    if(req.key() == path) {
      ++posted;
      EXPECT_EQ(QJsonDocument::fromJson(req.body).object().value("body").toString(), "Resolved");
    }
  }
  EXPECT_EQ(posted, 1);
}

TEST_F(LiveUpdates, TicketCommentPreviewCannotFollowAChangedDraftWrongProjectOrPause) {
  FakeHttpServer server;
  connectJira(server, true);
  app_->syncProvider("jira");
  ASSERT_TRUE(pulledOnce());
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  const auto id = app_->tasks()->items().first().id;
  auto settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
  auto integrations = settings.value("integrations").toObject();
  auto jira = integrations.value("jira").toObject();
  jira.insert("writeComments", true);
  integrations.insert("jira", jira);
  settings.insert("integrations", integrations);
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson()));
  app_->setTaskCommentDraft(id, "First draft");
  const auto original = app_->ticketCommentPreview(id);
  ASSERT_EQ(original.value("url").toString(), server.base() + "/browse/HT-5");
  app_->setTaskCommentDraft(id, "Second draft");
  app_->postTicketComment(id, original);
  EXPECT_FALSE(app_->postingTicketComment(id));
  EXPECT_EQ(writes(server), 0);
  server.route("GET /rest/api/3/issue/HT-5", {200, R"({"key":"OTHER-5","fields":{"project":{"key":"OTHER"}}})", {}});
  const auto before = app_->ticketCommentPreview(id);
  app_->postTicketComment(id, before);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_EQ(writes(server), 0);
  EXPECT_EQ(app_->taskCommentDraft(id), "Second draft");
  server.route("GET /rest/api/3/issue/HT-5", {200, R"({"key":"HT-5","fields":{"project":{"key":"HT"}}})", {}});
  app_->postTicketComment(id, before);
  ASSERT_TRUE(app_->postingTicketComment(id));
  app_->setTrackerEnabled("jira", false);
  EXPECT_FALSE(app_->postingTicketComment(id));
  app_->postTicketComment(id, before);
  EXPECT_EQ(writes(server), 0);
  EXPECT_EQ(app_->taskCommentDraft(id), "Second draft");
}

TEST_F(LiveUpdates, OnByDefault) {
  EXPECT_TRUE(app_->liveUpdatesEnabled());
  app_->setAppSettingsJson(QStringLiteral(R"({"integrations":{"liveUpdates":false}})"));
  EXPECT_FALSE(app_->liveUpdatesEnabled());
}

TEST_F(LiveUpdates, ProbePullsOnlyWhenSomethingChanged) {
  FakeHttpServer server;
  connectJira(server, /*live=*/true);
  app_->setLivePresence(heap::integrations::live::Presence::Active);

  // Never pulled: the first tick pulls.
  app_->liveTickAt(QDateTime::currentDateTime());
  ASSERT_TRUE(pulledOnce());
  EXPECT_EQ(pulls(server), 1);
  EXPECT_EQ(probes(server), 0);

  // One foreground tick on, nothing new: one probe, no pull.
  app_->liveTickAt(QDateTime::currentDateTime().addSecs(15));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return probes(server) == 1 && !app_->liveProbeState(QStringLiteral("jira")).inFlight;
  }));
  heap::testing::waitUntil(
      []() {
        return false;
      },
      300);
  EXPECT_EQ(pulls(server), 1);

  // An issue changed in Jira: the next probe sees it and pulls.
  server.route("POST /rest/api/3/search/jql", {200, searchAnswer("2026-10-19T10:05:00.000+0000"), {}});
  app_->liveTickAt(QDateTime::currentDateTime().addSecs(30));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return pulls(server) == 2;
  }));
  EXPECT_EQ(probes(server), 2);
  EXPECT_EQ(writes(server), 0) << "live updates only read";
}

TEST_F(LiveUpdates, NewJiraTicketAfterEmptyImportRoutesOneBackgroundNotification) {
  FakeHttpServer server;
  connectJira(server, true);
  server.route("POST /rest/api/3/search/jql", {200, R"({"issues":[]})", {}});
  app_->setLivePresence(heap::integrations::live::Presence::Hidden);
  QStringList routes;
  QObject context;
  QObject::connect(
      app_.get(), &AppController::notification, &context, [&](const QString&, const QString&, const QString& kind, const QString& route) {
        if(kind == QLatin1String("tracker")) {
          routes.append(route);
        }
      });
  const auto now = QDateTime::currentDateTime();
  app_->liveTickAt(now);
  ASSERT_TRUE(pulledOnce());
  EXPECT_TRUE(routes.isEmpty());
  server.route("POST /rest/api/3/search/jql", {200, searchAnswer("2026-10-19T10:05:00.000+0000"), {}});
  app_->liveTickAt(now.addSecs(30));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !routes.isEmpty();
  }));
  EXPECT_TRUE(routes.first().endsWith(QLatin1String("jira-HT-5")));
  app_->liveTickAt(now.addSecs(60));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return probes(server) == 2 && !app_->liveProbeState(QStringLiteral("jira")).inFlight;
  }));
  EXPECT_EQ(routes.size(), 1);
  EXPECT_EQ(writes(server), 0);
}

TEST_F(LiveUpdates, TrayDiscoversAnAssignedGitlabReviewWithoutAnIssueOrWebhook) {
  FakeHttpServer server;
  const auto id = QStringLiteral("gitlab");
  server.route("GET /api/v4/issues", {200, "[]", {}});
  server.route("GET /api/v4/user", {200, R"({"username":"developer"})", {}});
  server.route("GET /api/v4/merge_requests", {200, "[]", {}});
  app_->setIntegrationSecret(id, "token", "tok");
  app_->setAppSettingsJson(
      QStringLiteral(R"({"integrations":{"gitlab":{"connected":true,"host":"%1","mrRoles":"reviewer","ciFacts":false}}})")
          .arg(server.base()));
  app_->setLivePresence(heap::integrations::live::Presence::Hidden);
  const auto now = QDateTime::currentDateTime();
  app_->liveTickAt(now);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return app_->liveProbeState(id).lastPull.isValid() && !app_->syncing();
  }));
  ASSERT_EQ(app_->tasks()->rowCount(), 0);
  server.route("GET /api/v4/merge_requests",
               {200,
                R"([{"iid":7,"title":"Review","state":"opened","web_url":"https://git.example/team/repo/-/merge_requests/7",
                     "updated_at":"2026-03-16T08:30:42Z","author":{"username":"team"},"reviewers":[{"username":"developer"}]}])",
                {{"X-Total", "1"}}});
  for(int i = 1; i <= 4; ++i) {
    app_->liveTickAt(now.addSecs(i * 30LL));
    ASSERT_TRUE(heap::testing::waitUntil([&] {
      return !app_->liveProbeState(id).inFlight;
    }));
  }
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return app_->tasks()->rowCount() == 1 && !app_->syncing();
  }));
  const auto rows = app_->inboxReviews().value("rows").toList();
  ASSERT_EQ(rows.size(), 1);
  EXPECT_EQ(rows.first().toMap().value("url").toString(), "https://git.example/team/repo/-/merge_requests/7");
  int discovery = 0;
  int pulls = 0;
  for(const auto& req : server.requests()) {
    if(req.path == "/api/v4/merge_requests") {
      EXPECT_TRUE(req.query.contains("reviewer_username=developer"));
      EXPECT_FALSE(req.query.contains("assigned_to_me"));
      EXPECT_FALSE(req.query.contains("created_by_me"));
      if(req.query.contains("order_by=updated_at")) {
        ++discovery;
        EXPECT_TRUE(req.query.contains("state=opened"));
        EXPECT_TRUE(req.query.contains("per_page=1&"));
      }
    } else if(req.path == "/api/v4/issues" && !req.query.contains("order_by=updated_at")) {
      ++pulls;
    }
  }
  EXPECT_EQ(discovery, 1);
  EXPECT_EQ(pulls, 2);
  EXPECT_EQ(writes(server), 0);
}

TEST_F(LiveUpdates, FirstHealthyProbeAfterVpnFailureCatchesUpEvenWithTheSameWatermark) {
  FakeHttpServer server;
  connectJira(server, true);
  app_->setLivePresence(heap::integrations::live::Presence::Hidden);
  const auto now = QDateTime::currentDateTime();
  app_->liveTickAt(now);
  ASSERT_TRUE(pulledOnce());
  server.route("POST /rest/api/3/search/jql", {503, "{}", {}});
  app_->liveTickAt(now.addSecs(30));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return app_->liveProbeState("jira").failures > 0;
  }));
  const auto retryAt = app_->liveProbeState("jira").retryAt;
  ASSERT_TRUE(retryAt.isValid());
  server.route("POST /rest/api/3/search/jql", {200, searchAnswer("2026-10-19T10:00:00.000+0000"), {}});
  // Keep the laptop awake and online. Only the private VPN was down.
  for(auto tick = now.addSecs(60); tick < retryAt; tick = tick.addSecs(30)) {
    app_->liveTickAt(tick);
  }
  EXPECT_EQ(pulls(server), 1);
  app_->liveTickAt(retryAt.addSecs(1));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return pulls(server) == 2 && !app_->syncing();
  }));
  EXPECT_EQ(probes(server), 2);
  EXPECT_EQ(app_->liveProbeState("jira").failures, 0);
  EXPECT_EQ(writes(server), 0);
}

TEST_F(LiveUpdates, TraySeesGitlabPipelineFinishWithoutPullingAllIssues) {
  FakeHttpServer server;
  const auto id = QStringLiteral("gitlab");
  const QByteArray mrPath = "GET /api/v4/projects/team%2Frepo/merge_requests/7";
  server.route("GET /api/v4/issues", {200, "[]", {{"ETag", "\"unchanged\""}}});
  server.route("GET /api/v4/merge_requests",
               {200,
                R"([{"iid":7,"title":"Compile","state":"opened",
    "web_url":"https://git.example/team/repo/-/merge_requests/7","sha":"abcdef"}])",
                {}});
  server.route(mrPath, {200, R"({"sha":"abcdef","head_pipeline":{"id":12,"status":"running"}})", {}});
  app_->setIntegrationSecret(id, QStringLiteral("token"), QStringLiteral("tok"));
  app_->setAppSettingsJson(
      QStringLiteral(R"({"integrations":{"gitlab":{"connected":true,"host":"%1","mrRoles":"author"}}})").arg(server.base()));
  app_->setLivePresence(heap::integrations::live::Presence::Hidden);
  int notifications = 0;
  QObject context;
  QObject::connect(app_.get(), &AppController::notification, &context, [&](const QString&, const QString&, const QString& kind) {
    if(kind == QLatin1String("ciPassed")) {
      ++notifications;
    }
  });
  const auto now = QDateTime::currentDateTime();
  app_->liveTickAt(now);
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return app_->liveProbeState(id).lastPull.isValid() && !app_->syncing();
  }));
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  const auto state = [&]() {
    return app_->tasks()->items().first().externalMeta.details.value(QStringLiteral("pipeline")).toString();
  };
  ASSERT_EQ(state(), QStringLiteral("running"));
  const auto task = app_->tasks()->items().first().id;
  const auto poll = app_->ciPolling(task);
  EXPECT_TRUE(poll.value("queued").toBool());
  EXPECT_EQ(poll.value("queueSize").toInt(), 1);
  EXPECT_GE(poll.value("slotSecs").toInt(), 30);
  EXPECT_TRUE(poll.value("checked").toDateTime().isValid());
  EXPECT_EQ(poll.value("intervalSecs").toInt(), -1);
  const auto firstPull = app_->liveProbeState(id).lastPull;
  server.route(mrPath, {200, R"({"sha":"abcdef","head_pipeline":{"id":12,"status":"success"}})", {}});
  app_->liveTickAt(now.addSecs(30));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return state() == QLatin1String("success");
  }));
  EXPECT_EQ(notifications, 1);
  EXPECT_GE(app_->ciPolling(task).value("intervalSecs").toInt(), 0);
  server.route("GET /api/v4/issues", {304, "", {}});
  app_->liveTickAt(now.addSecs(60));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !app_->liveProbeState(id).inFlight;
  }));
  EXPECT_EQ(app_->liveProbeState(id).lastPull, firstPull);
  const auto last = server.requests().last();
  EXPECT_TRUE(last.query.contains("scope=assigned_to_me"));
  EXPECT_TRUE(last.query.contains("order_by=updated_at"));
  EXPECT_TRUE(last.query.contains("per_page=1"));
  EXPECT_EQ(last.headers.value("if-none-match"), "\"unchanged\"");
  EXPECT_EQ(notifications, 1);
  EXPECT_EQ(writes(server), 0);
}

TEST_F(LiveUpdates, OffMeansNoRequestAtAll) {
  FakeHttpServer server;
  connectJira(server, /*live=*/false);
  app_->liveTickAt(QDateTime::currentDateTime());
  app_->liveCatchUpAt(QDateTime::currentDateTime());
  heap::testing::waitUntil(
      []() {
        return false;
      },
      500);
  EXPECT_EQ(probes(server) + pulls(server), 0);
}

TEST_F(LiveUpdates, CatchUpPullsOnceForBackToBackTriggers) {
  FakeHttpServer server;
  connectJira(server, /*live=*/true);
  const QDateTime now = QDateTime::currentDateTime();
  app_->liveCatchUpAt(now);             // e.g. the machine woke up…
  app_->liveCatchUpAt(now.addSecs(5));  // …and the network came back
  ASSERT_TRUE(pulledOnce());
  heap::testing::waitUntil(
      []() {
        return false;
      },
      300);
  EXPECT_EQ(pulls(server), 1);
  EXPECT_EQ(writes(server), 0);
}

TEST_F(LiveUpdates, ALateTickIsAWakeUp) {
  FakeHttpServer server;
  connectJira(server, /*live=*/true);
  const QDateTime now = QDateTime::currentDateTime();
  app_->liveTickAt(now);
  ASSERT_TRUE(pulledOnce());
  // An hour without a tick: the machine slept, and wakes to a catch-up pull.
  app_->liveTickAt(now.addSecs(3600));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return pulls(server) == 2;
  }));
  EXPECT_EQ(probes(server), 0);
}

// Dogfood 2026-10-21 #5: "Sync everything" right after launch brought in one
// tracker and lost the rest until each was synced from Settings. Binding a
// tracker to the open profile (and a pull's own merge) writes settings, and
// every settings write rebuilt every provider, dropping the pulls in flight.
TEST_F(LiveUpdates, SyncEverythingRightAfterLaunchPullsEveryTracker) {
  FakeHttpServer jira;
  jira.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Cloud"})", {}});
  jira.route("POST /rest/api/3/search/jql", {200, searchAnswer("2026-10-19T10:00:00.000+0000"), {}});
  FakeHttpServer gitlab;
  gitlab.route("GET /api/v4/issues",
               {200, R"([{"iid":17,"title":"gl issue","state":"opened","web_url":"https://g/acme/app/-/issues/17"}])", {}});
  gitlab.route("GET /api/v4/user", {200, R"({"username":"me"})", {}});
  gitlab.route("GET /api/v4/merge_requests", {200, "[]", {}});

  // Connected in an earlier run, never synced into this profile: no binding.
  app_->setIntegrationSecret(QStringLiteral("jira"), QStringLiteral("token"), QStringLiteral("tok"));
  app_->setIntegrationSecret(QStringLiteral("gitlab"), QStringLiteral("token"), QStringLiteral("glpat"));
  const QJsonObject integrations{
      {QStringLiteral("liveUpdates"), false},
      {QStringLiteral("jira"),
       QJsonObject{{QStringLiteral("connected"), true},
                   {QStringLiteral("baseUrl"), jira.base()},
                   {QStringLiteral("email"), QStringLiteral("me@example.com")},
                   {QStringLiteral("jql"), QStringLiteral("project = HT")}}},
      {QStringLiteral("gitlab"), QJsonObject{{QStringLiteral("connected"), true}, {QStringLiteral("host"), gitlab.base()}}},
  };
  app_->setAppSettingsJson(
      QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("integrations"), integrations}}).toJson(QJsonDocument::Compact)));
  app_->flushSave();

  // The isolated test store deliberately never saves new credentials to
  // disk. Model an existing installation on upgrade with fake fixture data,
  // so this still exercises a genuine initial read followed by an immediate sync.
  app_.reset();
  QFile legacy(dir_.filePath(QStringLiteral("secrets.json")));
  ASSERT_TRUE(legacy.open(QIODevice::WriteOnly | QIODevice::NewOnly));
  const QByteArray fixture = R"({"jira/token":"tok","gitlab/token":"glpat"})";
  ASSERT_EQ(legacy.write(fixture), fixture.size());
  legacy.close();
  app_ = std::make_unique<::AppController>();
  app_->tasks()->reset({});
  app_->syncNow();

  const auto has = [this](const QString& provider) {
    const QVector<Task>& items = app_->tasks()->items();
    return std::any_of(items.cbegin(), items.cend(), [&](const Task& t) {
      return t.externalProvider == provider;
    });
  };
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return has(QStringLiteral("jira")) && has(QStringLiteral("gitlab")) && !app_->syncing();
  })) << "jira: "
      << has(QStringLiteral("jira")) << ", gitlab: " << has(QStringLiteral("gitlab"));
  // One round a tracker: each list was asked once.
  EXPECT_EQ(pulls(jira), 1);
  int issueAsks = 0;
  for(const auto& r : gitlab.requests()) {
    issueAsks += r.key() == "GET /api/v4/issues" ? 1 : 0;
  }
  EXPECT_EQ(issueAsks, 1);
  EXPECT_EQ(writes(jira) + writes(gitlab), 0);

  app_->setIntegrationSecret(QStringLiteral("gitlab"), QStringLiteral("token"), QString());
}

}  // namespace liveupdates

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
