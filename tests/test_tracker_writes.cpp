// Writing to a tracker is opt-in, per tracker (APP-243), and every write that
// is allowed is checked against the tracker first (APP-204). Tracker traffic
// goes to a local FakeHttpServer, never a live API; "nothing was written" is
// asserted on what that server actually received.

#include "AppController.h"
#include "FakeHttpServer.h"
#include "Models.h"
#include "ReviewSummary.h"
#include "WorkHistory.h"

#include "integrations/IntegrationTypes.h"
#include "integrations/JiraProvider.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/Sprints.h"
#include "integrations/SyncState.h"
#include "platform/Paths.h"

#include <QApplication>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkProxy>
#include <QSettings>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QUuid>

#include <gtest/gtest.h>

#include <algorithm>
#include <memory>

namespace trackerwrites {

using heap::integrations::ExternalTask;
using heap::testing::FakeHttpServer;

// Spin the event loop for a while: long enough for a request heap was going to
// make to reach the fake server.
void settle(int ms = 400) {
  heap::testing::waitUntil(
      []() {
        return false;
      },
      ms);
}

// One write-capable tracker, as the fake server needs to see it.
struct Tracker {
  QString id;
  QString cardId;
  QString externalId;
  QString project;      // the card's own project ("" = the configured one)
  QString remoteOpen;   // the status a pull reports for an open issue
  QByteArray checkKey;  // the fresh look before a write
  QByteArray writeKey;  // the write itself
};

Tracker trackerFor(const QString& id) {
  if(id == QStringLiteral("gitlab")) {
    return {id,
            QStringLiteral("gitlab-5"),
            QStringLiteral("5"),
            QString(),
            QStringLiteral("opened"),
            "GET /api/v4/projects/42/issues/5",
            "PUT /api/v4/projects/42/issues/5"};
  }
  if(id == QStringLiteral("jira")) {
    return {id,
            QStringLiteral("jira-HT-5"),
            QStringLiteral("HT-5"),
            QStringLiteral("HT"),
            QStringLiteral("To Do"),
            "GET /rest/api/3/issue/HT-5",
            "POST /rest/api/3/issue/HT-5/transitions"};
  }
  // Gitea and Forgejo share one API.
  return {id,
          id + QStringLiteral("-5"),
          QStringLiteral("5"),
          QStringLiteral("acme/web"),
          QStringLiteral("open"),
          "GET /api/v1/repos/acme/web/issues/5",
          "PATCH /api/v1/repos/acme/web/issues/5"};
}

class TrackerWrites : public ::testing::Test {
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
    for(const char* provider : {"gitea", "forgejo", "gitlab", "jira", "github"}) {
      app_->setIntegrationSecret(QString::fromLatin1(provider), QStringLiteral("token"), QString());
    }
    app_.reset();
  }

  void writeConfig(const QString& providerId, const QJsonObject& cfg) {
    QJsonObject settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
    QJsonObject integrations = settings.value(QStringLiteral("integrations")).toObject();
    integrations.insert(providerId, cfg);
    settings.insert(QStringLiteral("integrations"), integrations);
    app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  }

  // Connect a tracker to `server`, with its write switch on or off. Every
  // route a write would need answers as if all is well, so a missing request
  // can only mean heap chose not to make it.
  QString currentJiraSite;

  void connectTracker(const Tracker& tr, FakeHttpServer& server, bool writes, bool selfScope = false) {
    if(tr.id == QLatin1String("jira")) {
      currentJiraSite = server.base();
    }
    app_->setIntegrationSecret(tr.id, QStringLiteral("token"), QStringLiteral("tok"));
    QJsonObject cfg{
        {QStringLiteral("connected"), true}, {QStringLiteral("writeStatus"), writes}, {QStringLiteral("askBeforeWrite"), false}};
    if(tr.id == QStringLiteral("jira")) {
      cfg.insert(QStringLiteral("baseUrl"), server.base());
      cfg.insert(QStringLiteral("email"), QStringLiteral("me@example.com"));
      server.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Cloud"})", {}});
      const QByteArray open = R"({"key":"HT-5","fields":{"status":{"name":"To Do"}}})";
      server.routeSequence("GET /rest/api/3/issue/HT-5",
                           {{200, open, {}}, {200, open, {}}, {200, R"({"key":"HT-5","fields":{"status":{"name":"Done"}}})", {}}});
      server.route("POST /rest/api/3/search/jql",
                   {200, R"({"issues":[{"key":"HT-5","fields":{"summary":"five","status":{"name":"To Do"}}}]})", {}});
      server.route("GET /rest/api/3/issue/HT-5/transitions",
                   {200, R"({"transitions":[{"id":"31","to":{"name":"Done"}},{"id":"21","to":{"name":"In Progress"}}]})", {}});
      server.route("POST /rest/api/3/issue/HT-5/transitions", {204, "", {}});
    } else if(tr.id == QStringLiteral("gitlab")) {
      cfg.insert(QStringLiteral("host"), server.base());
      cfg.insert(QStringLiteral("projectId"), QStringLiteral("42"));
      server.route("GET /api/v4/projects/42/issues", {200, R"([{"iid":5,"title":"five","state":"opened"}])", {}});
      server.route("GET /api/v4/projects/42/issues/5", {200, R"({"iid":5,"title":"five","state":"opened"})", {}});
      server.route("PUT /api/v4/projects/42/issues/5", {200, R"({"iid":5,"title":"five","state":"closed"})", {}});
    } else {
      cfg.insert(QStringLiteral("host"), server.base());
      cfg.insert(QStringLiteral("repo"), selfScope ? QString() : QStringLiteral("acme/web"));
      server.route("GET /api/v1/user", {200, R"({"login":"me"})", {}});
      server.route("GET /api/v1/repos/acme/web/issues", {200, "[" + giteaIssue(QStringLiteral("open")) + "]", {}});
      server.route("GET /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("open")), {}});
      server.route("PATCH /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("closed")), {}});
    }
    writeConfig(tr.id, cfg);
  }

  static QByteArray giteaIssue(const QString& state, const QString& assignee = QStringLiteral("me")) {
    return QStringLiteral(
               R"({"number":5,"title":"five","body":"","state":"%1","html_url":"https://gitea.example.com/acme/web/issues/5","repository":{"full_name":"acme/web"},"assignees":[{"login":"%2"}]})")
        .arg(state, assignee)
        .toUtf8();
  }

  // A card as the last pull left it: in To Do, the tracker's status known.
  Task card(const Tracker& tr) const {
    Task t;
    t.id = tr.cardId;
    t.title = QStringLiteral("five");
    t.status = QStringLiteral("todo");
    t.externalId = tr.externalId;
    t.externalProvider = tr.id;
    t.externalUrl = tr.id == QLatin1String("jira") ? currentJiraSite + QStringLiteral("/browse/") + tr.externalId
                                                   : QStringLiteral("https://tracker.example.com/") + tr.externalId;
    t.externalMeta.project = tr.project;
    t.externalMeta.status = tr.remoteOpen;
    t.externalMeta.column = QStringLiteral("todo");
    t.externalMeta.title = t.title;
    return t;
  }

  void add(const Task& t) {
    QVector<Task> all = app_->tasks()->items();
    all.append(t);
    app_->tasks()->reset(all);
  }

  const Task* task(const QString& id) const {
    const int row = app_->tasks()->indexOfId(id);
    return row >= 0 ? &app_->tasks()->items().at(row) : nullptr;
  }

  void edit(const QString& id, const std::function<void(Task&)>& change) {
    Task t = *task(id);
    change(t);
    app_->tasks()->upsert(t);
  }

  void approveStatusQuestions() {
    QObject::connect(app_.get(), &::AppController::trackerWriteAsk, app_.get(), [this](const QString& taskId) {
      app_->confirmTrackerPush(taskId, app_->trackerStatusKey(taskId), false);
    });
    QObject::connect(app_.get(),
                     &::AppController::jiraTransitionReady,
                     app_.get(),
                     [this](const QString& taskId, const QString& address, const QVariantMap& form) {
                       const auto choices = form.value(QStringLiteral("choices")).toList();
                       ASSERT_EQ(choices.size(), 1);
                       app_->submitJiraTransition(taskId, address, choices.first().toMap().value(QStringLiteral("id")).toString(), {});
                     });
  }

  static int count(const FakeHttpServer& server, const QByteArray& key) {
    return static_cast<int>(server.seen().count(key));
  }

  QTemporaryDir dir_;
  std::unique_ptr<::AppController> app_;
};

const char* const kWriteCapable[] = {"gitea", "forgejo", "gitlab", "jira"};

// ── APP-243: off by default ──

TEST_F(TrackerWrites, EveryTrackerStartsWithWritesOff) {
  EXPECT_TRUE(app_->trackerWriteProviders().isEmpty());
  QStringList withSwitch;
  for(const QVariant& v : app_->integrationCatalog()) {
    const QVariantMap m = v.toMap();
    const QString id = m.value(QStringLiteral("id")).toString();
    EXPECT_FALSE(app_->trackerWriteEnabled(id)) << id.toStdString();
    if(m.value(QStringLiteral("writesStatus")).toBool()) {
      withSwitch.append(id);
    }
  }
  withSwitch.sort();
  EXPECT_EQ(withSwitch,
            QStringList({QStringLiteral("forgejo"),
                         QStringLiteral("gitea"),
                         QStringLiteral("github"),
                         QStringLiteral("gitlab"),
                         QStringLiteral("jira")}));
  // A pull-only tracker cannot be switched on by a hand-edited setting.
  writeConfig(QStringLiteral("trello"), QJsonObject{{QStringLiteral("writeStatus"), true}});
  EXPECT_FALSE(app_->trackerWriteEnabled(QStringLiteral("trello")));

  // The settings switch: per tracker, and only where there is one.
  app_->setTrackerWriteEnabled(QStringLiteral("gitlab"), true);
  app_->setTrackerWriteEnabled(QStringLiteral("todoist"), true);
  EXPECT_EQ(app_->trackerWriteProviders(), QStringList{QStringLiteral("gitlab")});
  app_->setTrackerWriteEnabled(QStringLiteral("gitlab"), false);
  EXPECT_TRUE(app_->trackerWriteProviders().isEmpty());
}

TEST_F(TrackerWrites, RetiredIssuesKeepTheirCardsAndCannotBeReconnectedOrPolled) {
  const auto id = QStringLiteral("bitbucket");
  Task old;
  old.id = QStringLiteral("bitbucket-7");
  old.title = QStringLiteral("legacy");
  old.externalProvider = id;
  old.externalId = QStringLiteral("7");
  old.local.notes = QStringLiteral("analysis");
  app_->tasks()->reset({old});
  writeConfig(id,
              {{QStringLiteral("connected"), true},
               {QStringLiteral("workspace"), QStringLiteral("old")},
               {QStringLiteral("repo"), QStringLiteral("app")}});
  bool archive = false;
  for(const auto& row : app_->integrationCatalog()) {
    const auto source = row.toMap();
    if(source.value(QStringLiteral("id")).toString() == id) {
      archive = source.value(QStringLiteral("archiveOnly")).toBool();
      EXPECT_FALSE(source.value(QStringLiteral("oauth")).toBool());
    }
  }
  EXPECT_TRUE(archive);
  for(const auto& row : app_->integrationHealth()) {
    EXPECT_NE(row.toMap().value(QStringLiteral("id")).toString(), id);
  }
  const auto& finished = QSignalSpy(app_.get(), &AppController::integrationActionFinished);
  app_->syncProvider(id);
  app_->testIntegration(id);
  ASSERT_EQ(finished.count(), 2);
  for(const auto& args : finished) {
    EXPECT_FALSE(args.at(2).toBool());
    EXPECT_TRUE(args.at(3).toString().contains(QStringLiteral("Bitbucket")));
  }
  app_->forgetIntegration(id);
  app_->connectIntegrationManually(id);
  EXPECT_FALSE(QJsonDocument::fromJson(app_->appSettingsJson().toUtf8())
                   .object()
                   .value(QStringLiteral("integrations"))
                   .toObject()
                   .value(id)
                   .toObject()
                   .value(QStringLiteral("connected"))
                   .toBool());
  ASSERT_NE(task(old.id), nullptr);
  EXPECT_EQ(task(old.id)->local.notes, old.local.notes);
}

TEST_F(TrackerWrites, AReadOnlyTaskCanLeaveItsFilterAndReturnWithoutLosingMyWork) {
  const auto id = QStringLiteral("asana");
  ExternalTask item;
  item.providerId = id;
  item.externalId = QStringLiteral("17");
  item.url = QStringLiteral("https://app.asana.com/0/1/17");
  item.title = QStringLiteral("Issue");
  item.status = QStringLiteral("open");
  item.project = QStringLiteral("Feature, Release");
  const auto prefix = id + QChar('-');
  app_->mergeExternalTasks(id, prefix, {item}, true);
  const auto card = prefix + item.externalId;
  ASSERT_NE(task(card), nullptr);
  auto row = *task(card);
  row.local.notes = QStringLiteral("my handoff");
  app_->tasks()->upsert(row);
  app_->mergeExternalTasks(id, prefix, {}, true);
  ASSERT_NE(task(card), nullptr);
  EXPECT_FALSE(task(card)->externalMeta.goneUpstream);
  EXPECT_TRUE(task(card)->externalMeta.outOfScope);
  EXPECT_EQ(task(card)->local.notes, row.local.notes);
  item.project = QStringLiteral("Other team");
  app_->mergeExternalTasks(id, prefix, {item}, true);
  ASSERT_NE(task(card), nullptr);
  EXPECT_FALSE(task(card)->externalMeta.outOfScope);
  EXPECT_EQ(task(card)->externalMeta.project, item.project);
  EXPECT_EQ(task(card)->local.notes, row.local.notes);
  EXPECT_EQ(app_->tasks()->items().size(), 1);
}

TEST_F(TrackerWrites, CredentialsAndEveryGrantStayWithTheirOriginalConnection) {
  const auto& first = FakeHttpServer{};
  const auto& second = FakeHttpServer{};
  const auto id = QStringLiteral("gitlab");
  const QStringList rights{QStringLiteral("writeStatus"),
                           QStringLiteral("writeContent"),
                           QStringLiteral("writeComments"),
                           QStringLiteral("writeCreate"),
                           QStringLiteral("writeCi"),
                           QStringLiteral("writeReadState"),
                           QStringLiteral("writeWorklog"),
                           QStringLiteral("writeRequestReview"),
                           QStringLiteral("writeReviews")};
  const auto current = [&] {
    return QJsonDocument::fromJson(app_->appSettingsJson().toUtf8())
        .object()
        .value(QStringLiteral("integrations"))
        .toObject()
        .value(id)
        .toObject();
  };
  const auto allow = [&] {
    auto cfg = current();
    for(const auto& right : rights) {
      cfg.insert(right, true);
    }
    writeConfig(id, cfg);
    EXPECT_TRUE(app_->trackerWriteEnabled(id));
  };
  const auto readOnly = [&] {
    const auto cfg = current();
    for(const auto& right : rights) {
      EXPECT_FALSE(cfg.value(right).toBool()) << right.toStdString();
    }
    EXPECT_FALSE(app_->trackerWriteEnabled(id));
  };
  const auto token = QStringLiteral("token");
  app_->setIntegrationSecret(id, token, QStringLiteral("first"));
  writeConfig(id,
              {{QStringLiteral("host"), first.base()},
               {QStringLiteral("projectId"), QStringLiteral("acme/api")},
               {QStringLiteral("connected"), true},
               {QStringLiteral("profileId"), app_->activeProfileId()}});
  allow();
  auto cfg = current();
  cfg.insert(QStringLiteral("projectId"), QStringLiteral("acme/app"));
  writeConfig(id, cfg);
  readOnly();
  allow();
  cfg = current();
  cfg.insert(QStringLiteral("mrRoles"), QString());
  writeConfig(id, cfg);
  readOnly();
  allow();
  cfg = current();
  cfg.insert(QStringLiteral("mrRoles"), QStringLiteral("author,reviewer"));
  writeConfig(id, cfg);
  readOnly();
  allow();
  app_->setIntegrationSecret(id, token, QStringLiteral("changed"));
  readOnly();
  allow();
  cfg = current();
  cfg.insert(QStringLiteral("profileId"), QStringLiteral("other-profile"));
  writeConfig(id, cfg);
  readOnly();
  allow();
  cfg = current();
  cfg.insert(QStringLiteral("host"), second.base());
  writeConfig(id, cfg);
  readOnly();
  EXPECT_FALSE(app_->hasIntegrationSecret(id, token));
  EXPECT_FALSE(current().value(QStringLiteral("connected")).toBool());
  app_->connectIntegrationManually(id);
  app_->syncProvider(id);
  settle(50);
  EXPECT_TRUE(second.seen().isEmpty());
  app_->setIntegrationSecret(id, token, QStringLiteral("second"));
  app_->connectIntegrationManually(id);
  ASSERT_TRUE(current().value(QStringLiteral("connected")).toBool());
  readOnly();
  allow();
  app_->disconnectIntegration(id);
  readOnly();
  EXPECT_EQ(app_->integrationSecret(id, token), QStringLiteral("second"));
  app_->forgetIntegration(id);
  EXPECT_FALSE(app_->hasIntegrationSecret(id, token));
}

TEST_F(TrackerWrites, PausedProviderDoesNotCheckOrResumeAConfirmedWrite) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, true);
  add(card(tr));
  QSignalSpy asked(app_.get(), &::AppController::trackerWriteAsk);
  app_->moveTask(tr.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return asked.count() == 1;
  }));
  const auto old = app_->trackerStatusKey(tr.cardId);
  app_->setTrackerEnabled(tr.id, false);
  app_->confirmTrackerPush(tr.cardId, old, false);
  app_->syncProvider(tr.id);
  app_->testIntegration(tr.id);
  settle(60);
  EXPECT_EQ(server.seen().size(), 1);
  EXPECT_EQ(count(server, tr.writeKey), 0);
  app_->setTrackerEnabled(tr.id, true);
  app_->confirmTrackerPush(tr.cardId, old, false);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return server.seen().contains("GET /api/v1/repos/acme/web/issues");
  }));
  settle(60);
  EXPECT_EQ(count(server, tr.writeKey), 0);
  EXPECT_EQ(asked.count(), 1);
  ASSERT_NE(task(tr.cardId), nullptr);
  EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, QStringLiteral("done"));
}

TEST_F(TrackerWrites, ARejectedWriteRevokesAllGrantsButPreservesTheLocalMove) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, true);
  add(card(tr));
  approveStatusQuestions();
  server.route(tr.writeKey, {403, R"({"message":"forbidden"})", {}});
  app_->moveTask(tr.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !app_->trackerWriteEnabled(tr.id);
  }));
  EXPECT_EQ(count(server, tr.writeKey), 1);
  EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, QStringLiteral("done"));
}

TEST_F(TrackerWrites, SentryKeepsALocalDecisionAndInvalidatesTheEventOnRecurrence) {
  const auto id = QStringLiteral("sentry");
  writeConfig(id,
              {{QStringLiteral("writeStatus"), true},
               {QStringLiteral("org"), QStringLiteral("acme")},
               {QStringLiteral("project"), QStringLiteral("web")}});
  EXPECT_FALSE(app_->trackerWriteEnabled(id));
  ExternalTask issue;
  issue.providerId = id;
  issue.externalId = QStringLiteral("55");
  issue.url = QStringLiteral("https://sentry.invalid/issues/55/");
  issue.project = QStringLiteral("web");
  issue.status = QStringLiteral("unresolved");
  issue.title = QStringLiteral("TypeError");
  const auto pull = [&](const QString& count) {
    issue.details.insert(QStringLiteral("sentry"),
                         QJsonObject{{QStringLiteral("count"), count}, {QStringLiteral("projectId"), QStringLiteral("73")}});
    app_->mergeExternalTasks(id, QStringLiteral("sentry-"), {issue}, false);
  };
  pull(QStringLiteral("2"));
  ASSERT_EQ(app_->tasks()->items().size(), 1);
  const QString taskId = app_->tasks()->items().first().id;
  const auto first = app_->sentryTarget(taskId);
  EXPECT_FALSE(first.value(QStringLiteral("enabled")).toBool());
  const auto key = first.value(QStringLiteral("key")).toString();
  ASSERT_FALSE(key.isEmpty());
  app_->setTaskLocalNotes(taskId, QStringLiteral("event A · fixed locally"));
  pull(QStringLiteral("3"));
  ASSERT_EQ(app_->tasks()->items().size(), 1);
  const auto next = app_->sentryTarget(taskId);
  EXPECT_EQ(next.value(QStringLiteral("count")).toString(), QStringLiteral("3"));
  EXPECT_NE(next.value(QStringLiteral("key")).toString(), key);
  EXPECT_EQ(app_->taskLocalNotes(taskId), QStringLiteral("event A · fixed locally"));
  QSignalSpy rejected(app_.get(), &::AppController::sentryEventReady);
  app_->fetchSentryEvent(taskId, key);
  ASSERT_EQ(rejected.count(), 1);
  EXPECT_FALSE(rejected.first().at(3).toString().isEmpty());
}

TEST_F(TrackerWrites, Off_MoveMoveToAndUndoWriteNothing_ForEveryWritableTracker) {
  for(const char* id : kWriteCapable) {
    SCOPED_TRACE(id);
    app_->tasks()->reset({});
    FakeHttpServer server;
    const Tracker tr = trackerFor(QString::fromLatin1(id));
    connectTracker(tr, server, /*writes=*/false);
    add(card(tr));

    app_->moveTask(tr.cardId, QStringLiteral("done"));
    EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("done")) << "the local move itself was refused";
    app_->moveTaskTo(tr.cardId, QStringLiteral("prog"), QString());
    EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("prog"));
    app_->undo();
    settle();

    EXPECT_EQ(count(server, tr.writeKey), 0) << "a write went out with the switch off";
    EXPECT_EQ(count(server, tr.checkKey), 0) << "the tracker was asked about a write that is off";
    EXPECT_TRUE(task(tr.cardId)->externalMeta.unsyncedStatus.isEmpty()) << "a local move reads as unsent";
    EXPECT_FALSE(task(tr.cardId)->externalMeta.pushQueued) << "a local move was queued for later";
  }
}

TEST_F(TrackerWrites, On_MoveSendsTheTransitionAfterTheCheck_ForEveryWritableTracker) {
  approveStatusQuestions();
  for(const char* id : kWriteCapable) {
    SCOPED_TRACE(id);
    app_->tasks()->reset({});
    FakeHttpServer server;
    const Tracker tr = trackerFor(QString::fromLatin1(id));
    connectTracker(tr, server, /*writes=*/true);
    add(card(tr));
    QSignalSpy asked(app_.get(), &::AppController::trackerPushNeedsConfirm);

    app_->moveTask(tr.cardId, QStringLiteral("done"));
    ASSERT_TRUE(heap::testing::waitUntil([&]() {
      return count(server, tr.writeKey) == 1;
    })) << "the transition was never sent";
    const auto& seen = server.seen();
    EXPECT_LT(seen.indexOf(tr.checkKey), seen.indexOf(tr.writeKey)) << "written before it was checked";
    EXPECT_EQ(asked.count(), 0) << "an issue in the filter and in step needed no question";
    EXPECT_TRUE(heap::testing::waitUntil([&]() {
      return task(tr.cardId)->externalMeta.unsyncedStatus.isEmpty();
    }));
  }
}

// R3-147: with writes on and the default "ask before a write", a move is held
// and asked about; nothing goes out until the user says send.
TEST_F(TrackerWrites, On_AskBeforeWrite_HoldsTheMoveUntilSend) {
  app_->tasks()->reset({});
  FakeHttpServer server;
  const Tracker tr = trackerFor(QString::fromLatin1(kWriteCapable[0]));
  connectTracker(tr, server, /*writes=*/true);
  // The retired "don't ask again" preference in this fixture must not
  // authorize today's status change.
  add(card(tr));
  QSignalSpy asked(app_.get(), &::AppController::trackerWriteAsk);

  app_->moveTask(tr.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return asked.count() == 1;
  })) << "the move was not asked about";
  EXPECT_EQ(count(server, tr.writeKey), 0) << "sent before the user answered";
  EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, QStringLiteral("done"));

  const auto address = app_->trackerStatusKey(tr.cardId);
  app_->confirmTrackerPush(tr.cardId, address + QChar('!'), false);
  EXPECT_EQ(count(server, tr.writeKey), 0);
  app_->confirmTrackerPush(tr.cardId, address, false);
  EXPECT_TRUE(heap::testing::waitUntil([&]() {
    return count(server, tr.writeKey) == 1;
  })) << "send did not send";
}

TEST_F(TrackerWrites, UndoRedoNeverAsksOrWritesAndRetiresThePreviousConfirmation) {
  app_->tasks()->reset({});
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitlab"));
  connectTracker(tr, server, true);
  add(card(tr));
  QSignalSpy asked(app_.get(), &::AppController::trackerWriteAsk);
  app_->moveTask(tr.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return asked.count() == 1;
  }));
  const auto address = app_->trackerStatusKey(tr.cardId);
  const int checks = count(server, tr.checkKey);
  app_->undo();
  ASSERT_EQ(task(tr.cardId)->status, "todo");
  app_->redo();
  ASSERT_EQ(task(tr.cardId)->status, "done");
  EXPECT_FALSE(task(tr.cardId)->externalMeta.pushQueued);
  EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, "done");
  EXPECT_NE(app_->trackerStatusKey(tr.cardId), address);
  app_->confirmTrackerPush(tr.cardId, address, false);
  settle();
  EXPECT_EQ(asked.count(), 1);
  EXPECT_EQ(count(server, tr.checkKey), checks);
  EXPECT_EQ(count(server, tr.writeKey), 0);
}

TEST_F(TrackerWrites, SwitchingBackAndForth) {
  approveStatusQuestions();
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, true);
  add(card(tr));
  app_->moveTask(tr.cardId, QStringLiteral("done"));
  // Answered, not only received: a settings write rebuilds the providers and
  // would drop a reply still in flight.
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return count(server, tr.writeKey) == 1 && task(tr.cardId)->externalMeta.status == QStringLiteral("closed");
  }));

  // Off: the move back stays in heap.
  connectTracker(tr, server, false);
  ASSERT_FALSE(app_->trackerWriteEnabled(tr.id));
  app_->moveTask(tr.cardId, QStringLiteral("prog"));
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 1);

  // On again: the next move goes out (its check sees the issue closed, as
  // the first write left it).
  server.route("GET /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("closed")), {}});
  connectTracker(tr, server, true);
  server.route("GET /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("closed")), {}});
  server.route("PATCH /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("open")), {}});
  app_->moveTask(tr.cardId, QStringLiteral("todo"));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return count(server, tr.writeKey) == 2;
  })) << server.seen().join(' ').toStdString()
      << " | unsynced=" << task(tr.cardId)->externalMeta.unsyncedStatus.toStdString()
      << " base=" << task(tr.cardId)->externalMeta.status.toStdString() << " queued=" << task(tr.cardId)->externalMeta.pushQueued
      << " oos=" << task(tr.cardId)->externalMeta.outOfScope << " conf=" << task(tr.cardId)->externalMeta.conflicts.join(",").toStdString();
}

TEST_F(TrackerWrites, OneTrackersSwitchDoesNotTurnOnAnother) {
  approveStatusQuestions();
  FakeHttpServer giteaServer;
  FakeHttpServer forgejoServer;
  const Tracker gitea = trackerFor(QStringLiteral("gitea"));
  const Tracker forgejo = trackerFor(QStringLiteral("forgejo"));
  connectTracker(gitea, giteaServer, true);
  connectTracker(forgejo, forgejoServer, false);
  add(card(gitea));
  add(card(forgejo));
  EXPECT_EQ(app_->trackerWriteProviders(), QStringList{QStringLiteral("gitea")});

  app_->moveTask(forgejo.cardId, QStringLiteral("done"));
  app_->moveTask(gitea.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return count(giteaServer, gitea.writeKey) == 1;
  }));
  settle();
  EXPECT_TRUE(forgejoServer.seen().isEmpty()) << "Forgejo was written to on Gitea's switch";
}

// GitHub's API host is fixed, so it cannot be pointed at the fake server. With
// the fake standing in as the proxy, every attempt shows up as a CONNECT and
// none leaves the machine.
TEST_F(TrackerWrites, GitHub_OffAttemptsNothing_OnAsksTheTracker) {
  FakeHttpServer proxy;
  const quint16 port = static_cast<quint16>(QUrl(proxy.base()).port());
  QNetworkProxy::setApplicationProxy(QNetworkProxy(QNetworkProxy::HttpProxy, QStringLiteral("127.0.0.1"), port));
  app_->setIntegrationSecret(QStringLiteral("github"), QStringLiteral("token"), QStringLiteral("tok"));
  writeConfig(QStringLiteral("github"),
              QJsonObject{{QStringLiteral("connected"), true}, {QStringLiteral("repo"), QStringLiteral("acme/web")}});
  Task t;
  t.id = QStringLiteral("github-5");
  t.title = QStringLiteral("five");
  t.status = QStringLiteral("todo");
  t.externalId = QStringLiteral("5");
  t.externalProvider = QStringLiteral("github");
  t.externalMeta.project = QStringLiteral("acme/web");
  t.externalMeta.status = QStringLiteral("open");
  t.externalMeta.column = QStringLiteral("todo");
  add(t);

  app_->moveTask(QStringLiteral("github-5"), QStringLiteral("done"));
  settle();
  const bool quietWhenOff = proxy.seen().isEmpty();

  writeConfig(QStringLiteral("github"),
              QJsonObject{{QStringLiteral("connected"), true},
                          {QStringLiteral("repo"), QStringLiteral("acme/web")},
                          {QStringLiteral("writeStatus"), true},
                          {QStringLiteral("askBeforeWrite"), false}});
  app_->moveTask(QStringLiteral("github-5"), QStringLiteral("prog"));
  const bool asked = heap::testing::waitUntil([&proxy]() {
    return proxy.seen().contains("CONNECT api.github.com:443");
  });
  QNetworkProxy::setApplicationProxy(QNetworkProxy(QNetworkProxy::NoProxy));
  EXPECT_TRUE(quietWhenOff) << "GitHub was contacted with its switch off";
  EXPECT_TRUE(asked) << "GitHub was not asked with its switch on";
}

// The REST side of GitHub, against a copy of its descriptor aimed at the fake.
TEST_F(TrackerWrites, GitHubProvider_ChecksTheIssueAndItsAssignees) {
  FakeHttpServer server;
  heap::integrations::ProviderDescriptor d = *heap::integrations::findDescriptor(QStringLiteral("github"));
  d.baseUrlTemplate = server.base();
  server.route("GET /user", {200, R"({"login":"me"})", {}});
  server.route(
      "GET /repos/acme/web/issues/5",
      {200,
       R"({"number":5,"title":"five","state":"open","repository_url":"https://api.github.com/repos/acme/web","assignees":[{"login":"someone"},{"login":"me"}]})",
       {}});
  server.route(
      "GET /repos/acme/web/issues/6",
      {200,
       R"({"number":6,"title":"six","state":"closed","repository_url":"https://api.github.com/repos/acme/web","assignees":[{"login":"someone"}]})",
       {}});
  heap::integrations::RestIssueProvider p(d);
  p.setConfig({{QStringLiteral("token"), QStringLiteral("tok")}});  // "my issues"
  QVariantList answers;
  QObject::connect(&p,
                   &heap::integrations::IntegrationProvider::issueChecked,
                   &p,
                   [&answers](const QString& id, const QString&, bool ok, int, const QString&, const QString& status, int match) {
                     answers.append(QVariantMap{{"id", id}, {"ok", ok}, {"status", status}, {"match", match}});
                   });
  p.checkIssue(QStringLiteral("5"), QStringLiteral("acme/web"));
  ASSERT_TRUE(heap::testing::waitUntil([&answers]() {
    return answers.size() == 1;
  }));
  p.checkIssue(QStringLiteral("6"), QStringLiteral("acme/web"));
  ASSERT_TRUE(heap::testing::waitUntil([&answers]() {
    return answers.size() == 2;
  }));
  using IP = heap::integrations::IntegrationProvider;
  EXPECT_EQ(answers.at(0).toMap().value("status").toString(), QStringLiteral("open"));
  EXPECT_EQ(answers.at(0).toMap().value("match").toInt(), IP::FilterIn);
  EXPECT_EQ(answers.at(1).toMap().value("status").toString(), QStringLiteral("closed"));
  EXPECT_EQ(answers.at(1).toMap().value("match").toInt(), IP::FilterOut) << "reassigned, still read as mine";
  EXPECT_EQ(count(server, "GET /user"), 1) << "who I am is asked once";
}

// ── APP-243: the queue left by an older version ──

TEST_F(TrackerWrites, Off_AQueuedMoveIsNotSentByAPull_ButShowsAsUnsentUntilTheUserActs) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  Task queued = card(tr);
  queued.status = QStringLiteral("done");
  queued.externalMeta.unsyncedStatus = QStringLiteral("done");
  queued.externalMeta.pushQueued = true;
  add(queued);
  Task other = card(tr);
  other.id = QStringLiteral("gitea-6");
  other.externalId = QStringLiteral("6");
  other.status = QStringLiteral("prog");
  other.externalMeta.unsyncedStatus = QStringLiteral("prog");
  other.externalMeta.pushQueued = true;
  add(other);
  connectTracker(tr, server, false);

  app_->syncProvider(tr.id);
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return count(server, "GET /api/v1/repos/acme/web/issues") >= 1;
  }));
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0) << "the queue was flushed with the switch off";
  EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("done")) << "the pull took the unsent move back";
  EXPECT_TRUE(task(tr.cardId)->externalMeta.pushQueued);
  const int row = app_->tasks()->indexOfId(tr.cardId);
  EXPECT_EQ(app_->tasks()->data(app_->tasks()->index(row, 0), TaskModel::TicketRole).toMap().value(QStringLiteral("syncState")).toString(),
            QStringLiteral("queued"));

  // "Cancel": dropped, the column stays, nothing is sent.
  app_->discardTrackerPush(QStringLiteral("gitea-6"));
  EXPECT_TRUE(task(QStringLiteral("gitea-6"))->externalMeta.unsyncedStatus.isEmpty());
  EXPECT_FALSE(task(QStringLiteral("gitea-6"))->externalMeta.pushQueued);
  EXPECT_EQ(task(QStringLiteral("gitea-6"))->status, QStringLiteral("prog"));

  // A retry never overrides the current connection's read-only policy.
  app_->retryTrackerPush(tr.cardId);
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0);
  app_->setTrackerWriteEnabled(tr.id, true);
  approveStatusQuestions();
  app_->retryTrackerPush(tr.cardId);
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return count(server, tr.writeKey) == 1;
  }));
  EXPECT_GE(count(server, tr.checkKey), 1);
  settle();
  EXPECT_EQ(count(server, "PATCH /api/v1/repos/acme/web/issues/6"), 0);
}

TEST_F(TrackerWrites, Off_KeepingMyStatusInAConflictKeepsItHereOnly) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, false);
  Task t = card(tr);
  t.status = QStringLiteral("prog");
  t.externalMeta.unsyncedStatus = QStringLiteral("prog");
  t.externalMeta.conflicts = {QStringLiteral("status")};
  add(t);
  app_->resolveTrackerConflictField(tr.cardId, QStringLiteral("status"), false);
  settle();
  EXPECT_EQ(server.seen().size(), 0);
  EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("prog"));
  EXPECT_TRUE(task(tr.cardId)->externalMeta.unsyncedStatus.isEmpty());
  EXPECT_TRUE(task(tr.cardId)->externalMeta.conflicts.isEmpty());
}

// ── APP-243: the update from 0.7.x ──

TEST_F(TrackerWrites, UpdateFrom07x_EveryTrackerIsOff_AndTheNoticeComesOnce) {
  // A state.json as 0.7.x writes it (schema 11), with trackers connected and
  // no write switch anywhere — and no record of the notice.
  QFile fixture(QStringLiteral(HEAP_STATE_FIXTURES_DIR "/v0.5.4.json"));
  ASSERT_TRUE(fixture.open(QIODevice::ReadOnly));
  QJsonObject root = QJsonDocument::fromJson(fixture.readAll()).object();
  QJsonObject settings = root.value(QStringLiteral("settings")).toObject();
  QJsonObject appSettings = settings.value(QStringLiteral("app")).toObject();
  appSettings.insert(
      QStringLiteral("integrations"),
      QJsonDocument::fromJson(
          R"({"github":{"connected":true,"repo":"acme/web"},"gitea":{"connected":true,"host":"https://gitea.example.com"},"trello":{"connected":true}})")
          .object());
  settings.insert(QStringLiteral("app"), appSettings);
  settings.remove(QStringLiteral("trackerWriteNotice"));
  root.insert(QStringLiteral("settings"), settings);
  app_.reset();
  const QString statePath = dir_.filePath(QStringLiteral("state.json"));
  QFile::remove(statePath);
  {
    QFile out(statePath);
    ASSERT_TRUE(out.open(QIODevice::WriteOnly));
    out.write(QJsonDocument(root).toJson());
  }
  app_ = std::make_unique<::AppController>();
  ASSERT_TRUE(app_->appSettingsJson().contains(QStringLiteral("gitea.example.com"))) << "the 0.7.x state was not loaded";

  EXPECT_TRUE(app_->trackerWriteProviders().isEmpty());
  EXPECT_FALSE(app_->trackerWriteEnabled(QStringLiteral("github")));
  EXPECT_FALSE(app_->trackerWriteEnabled(QStringLiteral("gitea")));

  const QString notice = app_->trackerWriteNoticeOnce();
  EXPECT_TRUE(notice.contains(QStringLiteral("GitHub"))) << notice.toStdString();
  EXPECT_TRUE(notice.contains(QStringLiteral("Gitea"))) << notice.toStdString();
  EXPECT_FALSE(notice.contains(QStringLiteral("Trello"))) << "a pull-only tracker never wrote anything";
  EXPECT_TRUE(app_->trackerWriteNoticeOnce().isEmpty()) << "the notice came twice";

  // …and stays said across a restart.
  app_->flushSave();
  app_ = std::make_unique<::AppController>();
  EXPECT_TRUE(app_->trackerWriteNoticeOnce().isEmpty()) << "the notice came back after a restart";
}

TEST_F(TrackerWrites, FreshInstall_HasNoNoticeToGive) {
  EXPECT_TRUE(app_->trackerWriteNoticeOnce().isEmpty());
  // A tracker connected later is not told "no longer": it never did.
  writeConfig(QStringLiteral("github"), QJsonObject{{QStringLiteral("connected"), true}});
  EXPECT_TRUE(app_->trackerWriteNoticeOnce().isEmpty());
}

TEST_F(TrackerWrites, Off_APullDoesNotUndoALocalMove_AndTheTrackersStageStaysKnown) {
  const auto pulled = [](const QString& state) {
    ExternalTask e;
    e.providerId = QStringLiteral("gitea");
    e.externalId = QStringLiteral("5");
    e.url = QStringLiteral("https://gitea.example.com/acme/web/issues/5");
    e.title = QStringLiteral("five");
    e.status = state;
    e.project = QStringLiteral("acme/web");
    return e;
  };
  app_->mergeExternalTasks(QStringLiteral("gitea"), QStringLiteral("gitea-"), {pulled(QStringLiteral("open"))}, false);
  app_->moveTask(QStringLiteral("gitea-5"), QStringLiteral("review"));
  app_->mergeExternalTasks(QStringLiteral("gitea"), QStringLiteral("gitea-"), {pulled(QStringLiteral("closed"))}, false);
  EXPECT_EQ(task(QStringLiteral("gitea-5"))->status, QStringLiteral("review"));
  EXPECT_TRUE(task(QStringLiteral("gitea-5"))->externalMeta.conflicts.isEmpty());
  const int row = app_->tasks()->indexOfId(QStringLiteral("gitea-5"));
  const QVariantMap ticket = app_->tasks()->data(app_->tasks()->index(row, 0), TaskModel::TicketRole).toMap();
  EXPECT_EQ(ticket.value(QStringLiteral("remoteStatus")).toString(), QStringLiteral("closed"));
  EXPECT_EQ(ticket.value(QStringLiteral("remoteColumn")).toString(), QStringLiteral("done"));
  EXPECT_EQ(ticket.value(QStringLiteral("syncState")).toString(), QStringLiteral("synced"));
}

TEST(TrackerWritesPure, LocalOwnsColumnKeepsAPlacedCard) {
  using heap::integrations::mergeStatusOnPull;
  using heap::integrations::StatusPull;
  const QString open = QStringLiteral("open");
  const QString closed = QStringLiteral("closed");
  // Placed by the user, tracker moved: kept while heap does not write.
  EXPECT_EQ(mergeStatusOnPull(QStringLiteral("prog"), {}, open, closed, QStringLiteral("done"), QStringLiteral("todo"), true),
            StatusPull::Keep);
  EXPECT_EQ(mergeStatusOnPull(QStringLiteral("prog"), {}, open, closed, QStringLiteral("done"), QStringLiteral("todo"), false),
            StatusPull::TakeRemote);
  // Never placed: follows the tracker either way.
  EXPECT_EQ(mergeStatusOnPull(QStringLiteral("todo"), {}, open, closed, QStringLiteral("done"), QStringLiteral("todo"), true),
            StatusPull::TakeRemote);
  // An unsent move left over is not a conflict when nothing will be sent.
  EXPECT_EQ(
      mergeStatusOnPull(QStringLiteral("prog"), QStringLiteral("prog"), open, closed, QStringLiteral("done"), QStringLiteral("todo"), true),
      StatusPull::Keep);
}

// ── APP-204: outside the filter, gone ──

TEST_F(TrackerWrites, On_OutOfScopeOrGoneCardRefusesTheDropAndSendsNothing) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, true);
  Task out = card(tr);
  out.externalMeta.outOfScope = true;
  add(out);
  Task gone = card(tr);
  gone.id = QStringLiteral("gitea-6");
  gone.externalId = QStringLiteral("6");
  gone.externalMeta.goneUpstream = true;
  add(gone);
  QSignalSpy refused(app_.get(), &::AppController::trackerReadOnlyMove);

  app_->moveTaskTo(tr.cardId, QStringLiteral("done"), QString());
  app_->moveTask(QStringLiteral("gitea-6"), QStringLiteral("done"));
  settle();
  EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("todo")) << "the card did not snap back";
  EXPECT_EQ(task(QStringLiteral("gitea-6"))->status, QStringLiteral("todo"));
  EXPECT_TRUE(server.seen().isEmpty()) << "the tracker was written for a card that is not mine";
  ASSERT_EQ(refused.count(), 2);
  EXPECT_TRUE(refused.at(0).at(1).toString().contains(QStringLiteral("filter")));
  EXPECT_EQ(refused.at(0).at(2).toString(), out.externalUrl) << "no way to open the issue";

  // Local things still work on it.
  app_->setArchived(tr.cardId, true);
  EXPECT_TRUE(task(tr.cardId)->archived);
}

TEST_F(TrackerWrites, Off_OutOfScopeCardMovesLocally) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, false);
  Task out = card(tr);
  out.externalMeta.outOfScope = true;
  add(out);
  app_->moveTask(tr.cardId, QStringLiteral("done"));
  settle();
  EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("done"));
  EXPECT_TRUE(server.seen().isEmpty());
}

TEST_F(TrackerWrites, On_AQueuedMoveOfACardThatLeftTheFilterIsHeldNotSent) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  Task t = card(tr);
  t.status = QStringLiteral("done");
  t.externalMeta.unsyncedStatus = QStringLiteral("done");
  t.externalMeta.pushQueued = true;
  // Pulled under a filter that is not the one configured now: missing from
  // a complete pull, it is outside the filter.
  t.externalMeta.scope = QStringLiteral("an older filter");
  add(t);
  connectTracker(tr, server, true);
  server.route("GET /api/v1/repos/acme/web/issues", {200, "[]", {}});

  app_->syncProvider(tr.id);
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return task(tr.cardId)->externalMeta.outOfScope;
  }));
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0) << "a move of a card that is not mine went out";
  EXPECT_EQ(count(server, tr.checkKey), 0);
  EXPECT_FALSE(task(tr.cardId)->externalMeta.pushQueued);
  EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, QStringLiteral("done")) << "the held move should read as unsent";
}

// ── APP-204: the check before a write ──

TEST_F(TrackerWrites, Check_ReassignedIssueAsksBeforeSending_AndOnlyConfirmationSends) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("gitea"));
  connectTracker(tr, server, true, /*selfScope=*/true);
  server.route("GET /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("open"), QStringLiteral("someone")), {}});
  add(card(tr));
  QSignalSpy asked(app_.get(), &::AppController::trackerPushNeedsConfirm);

  app_->moveTask(tr.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&asked]() {
    return asked.count() == 1;
  })) << "the user was not asked";
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0) << "sent without the user's word";
  EXPECT_EQ(asked.at(0).at(0).toString(), tr.cardId);
  EXPECT_EQ(asked.at(0).at(4).toString(), QStringLiteral("open")) << "the dialog must show the tracker's status now";
  EXPECT_TRUE(task(tr.cardId)->externalMeta.outOfScope);
  EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, QStringLiteral("done"));
  EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("done"));

  // Cancel is doing nothing: still nothing sent.
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0);

  // "Send anyway".
  app_->confirmTrackerPush(tr.cardId, app_->trackerStatusKey(tr.cardId), true);
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return count(server, tr.writeKey) == 1;
  }));
}

TEST_F(TrackerWrites, Check_JiraIssueOutsideTheJqlIsNotTransitioned) {
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("jira"));
  connectTracker(tr, server, true);
  server.route("POST /rest/api/3/search/jql", {200, R"({"issues":[]})", {}});
  add(card(tr));
  QSignalSpy asked(app_.get(), &::AppController::trackerPushNeedsConfirm);

  app_->moveTask(tr.cardId, QStringLiteral("done"));
  ASSERT_TRUE(heap::testing::waitUntil([&asked]() {
    return asked.count() == 1;
  }));
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0);
  EXPECT_EQ(count(server, "GET /rest/api/3/issue/HT-5/transitions"), 0);
  const QByteArray search = server.lastRequest("POST /rest/api/3/search/jql").body;
  EXPECT_TRUE(search.contains("key = \\\"HT-5\\\" AND (assignee = currentUser())")) << search.toStdString();
}

TEST_F(TrackerWrites, Check_StatusChangedInTheTrackerIsAConflictNotAWrite) {
  approveStatusQuestions();
  for(const char* id : {"gitea", "jira"}) {
    SCOPED_TRACE(id);
    app_->tasks()->reset({});
    FakeHttpServer server;
    const Tracker tr = trackerFor(QString::fromLatin1(id));
    connectTracker(tr, server, true);
    if(tr.id == QStringLiteral("jira")) {
      const QByteArray reviewing = R"({"key":"HT-5","fields":{"status":{"name":"In Review"}}})";
      server.routeSequence("GET /rest/api/3/issue/HT-5",
                           {{200, reviewing, {}},
                            {200, reviewing, {}},
                            {200, reviewing, {}},
                            {200, R"({"key":"HT-5","fields":{"status":{"name":"In Progress"}}})", {}}});
    } else {
      server.route("GET /api/v1/repos/acme/web/issues/5", {200, giteaIssue(QStringLiteral("closed")), {}});
    }
    add(card(tr));
    app_->moveTask(tr.cardId, QStringLiteral("prog"));
    ASSERT_TRUE(heap::testing::waitUntil([&]() {
      return task(tr.cardId)->externalMeta.conflicts.contains(QStringLiteral("status"));
    })) << "no conflict for a status the tracker changed";
    settle();
    EXPECT_EQ(count(server, tr.writeKey), 0) << "overwrote the tracker's move unseen";
    EXPECT_EQ(task(tr.cardId)->status, QStringLiteral("prog"));
    EXPECT_EQ(task(tr.cardId)->externalMeta.unsyncedStatus, QStringLiteral("prog"));

    // "Keep mine" is an explicit choice: now in step with what heap saw, it goes.
    app_->resolveTrackerConflictField(tr.cardId, QStringLiteral("status"), false);
    ASSERT_TRUE(heap::testing::waitUntil([&]() {
      return count(server, tr.writeKey) == 1;
    })) << "keeping mine did not send it";
  }
}

// ── APP-242: merge / pull requests are read-only cards ──

namespace {

ExternalTask mergeRequest(const QString& status, const QString& state) {
  ExternalTask e;
  e.providerId = QStringLiteral("gitlab");
  e.externalId = QStringLiteral("!17");
  e.url = QStringLiteral("https://gitlab.example.com/acme/app/-/merge_requests/17");
  e.title = QStringLiteral("login fix");
  e.status = status;
  e.project = QStringLiteral("acme/app");
  e.issueType = QStringLiteral("MR");
  e.details = QJsonObject{{QStringLiteral("kind"), QStringLiteral("mr")},
                          {QStringLiteral("state"), state},
                          {QStringLiteral("sourceBranch"), QStringLiteral("fix/login")},
                          {QStringLiteral("targetBranch"), QStringLiteral("main")}};
  return e;
}

ExternalTask issue17() {
  ExternalTask e;
  e.providerId = QStringLiteral("gitlab");
  e.externalId = QStringLiteral("17");
  e.url = QStringLiteral("https://gitlab.example.com/acme/app/-/issues/17");
  e.title = QStringLiteral("login broken");
  e.status = QStringLiteral("opened");
  e.project = QStringLiteral("acme/app");
  return e;
}

}  // namespace

TEST_F(TrackerWrites, ACreateWithALostReplyStaysLockedUntilAnExplicitReadConfirmsTheIssue) {
  FakeHttpServer server;
  const auto provider = QStringLiteral("gitlab");
  app_->setIntegrationSecret(provider, QStringLiteral("token"), QStringLiteral("tok"));
  QJsonObject cfg{
      {QStringLiteral("host"), server.base()}, {QStringLiteral("connected"), true}, {QStringLiteral("profileId"), app_->activeProfileId()}};
  writeConfig(provider, cfg);
  Task local;
  local.id = QStringLiteral("L1");
  local.title = QStringLiteral("Personal");
  local.local.notes = QStringLiteral("private text");
  app_->tasks()->reset({local});
  const auto source = [&]() {
    return app_->ticketSources(local.id).value(0).toMap();
  };
  ASSERT_FALSE(source().isEmpty());
  EXPECT_FALSE(source().value(QStringLiteral("write")).toBool());
  const auto old = source().value(QStringLiteral("key")).toString();
  cfg.insert(QStringLiteral("writeCreate"), true);
  writeConfig(provider, cfg);
  auto key = source().value(QStringLiteral("key")).toString();
  ASSERT_NE(key, old);
  ASSERT_TRUE(source().value(QStringLiteral("write")).toBool());
  server.route("GET /api/v4/projects/acme%2Fapp", {200, R"({"id":11,"path_with_namespace":"acme/app"})", {}});
  const QByteArray post = "POST /api/v4/projects/acme%2Fapp/issues";
  server.route(post, {503, "{}", {}});
  server.route(
      "GET /api/v4/projects/acme%2Fapp/issues/17",
      {200,
       QByteArray(R"({"iid":17,"title":"Fix","state":"opened","web_url":")") + server.base().toUtf8() + R"(/acme/app/-/issues/17"})",
       {}});
  QVariantMap input{{QStringLiteral("project"), QStringLiteral("acme/app")}, {QStringLiteral("title"), QStringLiteral("Fix")}};
  app_->saveTicketDraft(local.id, key, input);
  bool finished = false;
  QString error;
  QVariantMap answer;
  QObject::connect(app_.get(),
                   &AppController::ticketActionFinished,
                   app_.get(),
                   [&](const QString&, const QString&, const QVariantMap& result, const QString& failure) {
                     answer = result;
                     error = failure;
                     finished = true;
                   });
  const auto act = [&](const QString& name) {
    finished = false;
    app_->ticketAction(local.id, key, name, input);
    ASSERT_TRUE(heap::testing::waitFor(finished));
  };
  act(QStringLiteral("form"));
  ASSERT_TRUE(error.isEmpty()) << error.toStdString();
  input.insert(QStringLiteral("stamp"), answer.value(QStringLiteral("stamp")));
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  act(QStringLiteral("create"));
  AppController::setStateWriterForTesting({});
  EXPECT_FALSE(error.isEmpty());
  EXPECT_FALSE(app_->ticketDraft(local.id, key).value(QStringLiteral("pending")).toBool());
  EXPECT_EQ(server.seen().count(post), 0);
  act(QStringLiteral("create"));
  EXPECT_FALSE(error.isEmpty());
  EXPECT_TRUE(app_->ticketDraft(local.id, key).value(QStringLiteral("pending")).toBool());
  EXPECT_FALSE(server.lastRequest(post).body.contains("private text"));
  // Narrow the filter after losing the response. The consent expires;
  // the uncertain creation and its original project must survive.
  const auto stale = key;
  cfg.insert(QStringLiteral("projectId"), QStringLiteral("acme/app"));
  writeConfig(provider, cfg);
  EXPECT_FALSE(source().value("write").toBool());
  writeConfig(provider, cfg);
  key = source().value("key").toString();
  ASSERT_NE(key, stale);
  ASSERT_TRUE(source().value("write").toBool());
  EXPECT_TRUE(app_->ticketDraft(local.id, stale).isEmpty());
  EXPECT_TRUE(app_->ticketDraft(local.id, key).value("pending").toBool());
  app_->saveTicketDraft(local.id, key, {});
  EXPECT_EQ(app_->ticketDraft(local.id, key).value("project").toString(), "acme/app");
  act(QStringLiteral("create"));
  EXPECT_FALSE(error.isEmpty());
  EXPECT_EQ(server.seen().count(post), 1);
  input.insert(QStringLiteral("lookup"), QStringLiteral("17"));
  act(QStringLiteral("verify"));
  EXPECT_TRUE(error.isEmpty()) << error.toStdString();
  EXPECT_EQ(server.seen().count(post), 1);
  EXPECT_TRUE(app_->ticketDraft(local.id, key).isEmpty());
  EXPECT_FALSE(answer.value(QStringLiteral("linked")).toString().isEmpty());
  ASSERT_NE(task(local.id), nullptr);
  EXPECT_EQ(task(local.id)->local.notes, local.local.notes);
  EXPECT_EQ(task(local.id)->local.related.size(), 1);
}

TEST_F(TrackerWrites, JiraRecoveryShowsEachMatchingKeyWithoutPostingOrExposingPrivateDraftText) {
  FakeHttpServer server;
  const Tracker jira = trackerFor(QStringLiteral("jira"));
  connectTracker(jira, server, false);
  const QByteArray search = "GET /rest/api/3/search/jql";
  server.route(search,
               {200,
                R"({"issues":[
    {"key":"HT-42","fields":{"summary":"Fix","created":"2026-03-20T14:12:07Z","creator":{"displayName":"Anna"}}},
    {"key":"HT-41","fields":{"summary":"Unrelated"}},
    {"key":"HT-40","fields":{"summary":"Fix","created":"2026-03-20T12:09:48Z","creator":{"displayName":"Boris"}}}
  ]})",
                {}});
  Task local;
  local.id = "LOCAL";
  local.title = "Local task";
  app_->tasks()->reset({local});
  const auto source = app_->ticketSources(local.id).value(0).toMap();
  const auto key = source.value("key").toString();
  ASSERT_FALSE(key.isEmpty());
  EXPECT_FALSE(source.value("write").toBool());
  const QJsonObject draft{{"pending", true}, {"project", "HT"}, {"title", "Fix"}, {"body", "unpublished"}};
  local.local.issueDrafts.insert(source.value("address").toString(), draft);
  app_->tasks()->reset({local});
  QSignalSpy completed(app_.get(), &AppController::ticketActionFinished);
  app_->ticketAction(local.id, key, "find", {});
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !completed.isEmpty();
  }));
  EXPECT_TRUE(completed.first().at(3).toString().isEmpty()) << completed.first().at(3).toString().toStdString();
  const auto matches = completed.first().at(2).toMap().value("candidates").toList();
  ASSERT_EQ(matches.size(), 2);
  EXPECT_EQ(matches[0].toMap().value("key").toString(), "HT-42");
  EXPECT_EQ(matches[0].toMap().value("author").toString(), "Anna");
  EXPECT_EQ(matches[1].toMap().value("key").toString(), "HT-40");
  EXPECT_EQ(matches[1].toMap().value("created").toString(), "2026-03-20T12:09:48Z");
  EXPECT_EQ(app_->ticketDraft(local.id, key), draft.toVariantMap());
  EXPECT_TRUE(task(local.id)->local.related.isEmpty());
  const auto request = server.lastRequest(search);
  EXPECT_TRUE(request.query.contains("creator"));
  EXPECT_FALSE(request.query.contains("unpublished"));
  EXPECT_TRUE(request.body.isEmpty());
  EXPECT_EQ(server.seen().count("POST /rest/api/3/issue"), 0);
}

TEST_F(TrackerWrites, TicketRecoveryRequiresTheChosenIssueAndTheChosenLocalCard) {
  FakeHttpServer server;
  const QString provider = QStringLiteral("gitlab");
  app_->setIntegrationSecret(provider, "token", "tok");
  writeConfig(provider, QJsonObject{{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}});
  const auto project = QStringLiteral("acme/platform/mobile");
  const auto url = server.base() + "/" + project + "/-/issues/17";
  const auto endpoint = QByteArray("/api/v4/projects/acme%2Fplatform%2Fmobile/issues");
  server.route("GET " + endpoint, {200, R"([{"iid":23,"title":"Fix"},{"iid":17,"title":"Fix"},{"iid":10,"title":"Old"}])", {}});
  server.route("GET " + endpoint + "/17",
               {200, QByteArray(R"({"iid":17,"title":"Fix","state":"opened","web_url":")") + url.toUtf8() + R"("})", {}});
  Task local;
  local.id = "LOCAL";
  local.title = "Local task";
  app_->tasks()->reset({local});
  const auto source = app_->ticketSources(local.id).value(0).toMap();
  const auto key = source.value("key").toString();
  ASSERT_FALSE(key.isEmpty());
  EXPECT_FALSE(source.value("write").toBool());
  local.local.issueDrafts.insert(source.value("address").toString(),
                                 QJsonObject{{"pending", true}, {"project", project}, {"title", "Fix"}});
  Task one;
  one.id = "A";
  one.title = "First copy";
  one.externalProvider = provider;
  one.externalId = "17";
  one.externalUrl = url;
  one.externalMeta.project = project;
  auto two = one;
  two.id = "17";
  two.title = "Second copy";
  app_->tasks()->reset({local, one, two});
  EXPECT_FALSE(app_->addRelatedLink(local.id, two.id));
  QSignalSpy completed(app_.get(), &AppController::ticketActionFinished);
  const auto request = [&](const QString& name, const QVariantMap& data) -> QVariantMap {
    completed.clear();
    app_->ticketAction(local.id, key, name, data);
    if(completed.isEmpty() && !completed.wait(5000)) {
      ADD_FAILURE() << "ticket action timed out";
      return {};
    }
    EXPECT_TRUE(completed.first().at(3).toString().isEmpty()) << completed.first().at(3).toString().toStdString();
    return completed.first().at(2).toMap();
  };
  const auto found = request("find", {});
  EXPECT_EQ(found.value("candidates").toList().size(), 2);
  EXPECT_FALSE(found.contains("candidate"));
  const auto matches = request("verify", {{"lookup", "17"}}).value("localChoices").toList();
  ASSERT_EQ(matches.size(), 2);
  EXPECT_EQ(app_->ticketDraft(local.id, key).value("receipt").toString(), "17");
  EXPECT_TRUE(task(local.id)->local.related.isEmpty());
  EXPECT_EQ(task(one.id)->title, one.title);
  const auto pick = [&two](const QVariantList& choices) -> QString {
    for(const auto& item : choices) {
      if(item.toMap().value("id").toString() == two.id) {
        return item.toMap().value("choice").toString();
      }
    }
    return {};
  };
  ASSERT_FALSE(pick(matches).isEmpty());
  two.title = "Renamed";
  app_->tasks()->upsert(two);
  const auto fresh = request("verify", {{"lookup", "17"}, {"localChoice", pick(matches)}}).value("localChoices").toList();
  EXPECT_TRUE(task(local.id)->local.related.isEmpty());
  ASSERT_FALSE(pick(fresh).isEmpty());
  EXPECT_NE(pick(fresh), pick(matches));
  const auto answer = request("verify", {{"lookup", "17"}, {"localChoice", pick(fresh)}});
  EXPECT_EQ(answer.value("linked").toString(), two.id);
  EXPECT_TRUE(app_->ticketDraft(local.id, key).isEmpty());
  EXPECT_TRUE(task(one.id)->local.related.isEmpty());
  ASSERT_EQ(task(local.id)->local.related.size(), 1);
  EXPECT_EQ(task(local.id)->local.related.front().target, two.id);
  ASSERT_EQ(task(two.id)->local.related.size(), 1);
  EXPECT_EQ(task(two.id)->local.related.front().target, local.id);
  EXPECT_EQ(server.seen().count("POST " + endpoint), 0);
}

TEST_F(TrackerWrites, InboxFollowsTheExactCardWorkspaceAndCommentRevision) {
  auto issue = issue17();
  // The local inbox is deliberately persistent. Use a fresh server so the
  // previous run's third comment cannot satisfy the wait for comment two.
  const auto site = QStringLiteral("https://") + QUuid::createUuid().toString(QUuid::WithoutBraces) + QStringLiteral(".invalid");
  issue.url = site + QStringLiteral("/acme/app/-/issues/17");
  const auto provider = issue.providerId;
  const auto prefix = QStringLiteral("gitlab-");
  const auto home = app_->activeProfileId();
  const auto host = QStringLiteral("host");
  writeConfig(provider, {{host, site}});
  issue.commentCount = 1;
  app_->mergeExternalTasks(provider, prefix, {issue}, false);
  issue.commentCount++;
  app_->mergeExternalTasks(provider, prefix, {issue}, false);
  const auto findComment = [&]() {
    const auto items = app_->inboxItems();
    for(const auto& row : items) {
      const auto item = row.toMap();
      if(item.value(QStringLiteral("url")).toString() == issue.url &&
         item.value(QStringLiteral("kind")).toString() == QStringLiteral("comments")) {
        return item;
      }
    }
    return QVariantMap{};
  };
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !findComment().isEmpty();
  }));
  const auto entry = findComment();
  const auto id = entry.value(QStringLiteral("id")).toString();
  const auto revision = entry.value(QStringLiteral("revision")).toString();
  EXPECT_EQ(app_->inboxAction(id, revision, QStringLiteral("open")).value(QStringLiteral("taskId")).toString(),
            QStringLiteral("gitlab-17"));
  EXPECT_TRUE(findComment().value(QStringLiteral("read")).toBool());
  app_->inboxAction(id, revision, QStringLiteral("hour"));
  EXPECT_TRUE(findComment().value(QStringLiteral("later")).toBool());
  app_->setActiveProfileId(app_->createProfile(QStringLiteral("away")));
  EXPECT_TRUE(findComment().isEmpty());
  EXPECT_TRUE(app_->inboxAction(id, revision, QStringLiteral("done")).isEmpty());
  app_->setActiveProfileId(home);
  EXPECT_TRUE(findComment().value(QStringLiteral("later")).toBool());
  issue.commentCount++;
  app_->mergeExternalTasks(provider, prefix, {issue}, false);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    const auto fresh = findComment();
    return !fresh.isEmpty() && fresh.value(QStringLiteral("revision")).toString() != revision;
  }));
  EXPECT_FALSE(findComment().value(QStringLiteral("later")).toBool());
  EXPECT_TRUE(app_->inboxAction(id, revision, QStringLiteral("done")).isEmpty());
  writeConfig(provider, {{host, QStringLiteral("https://other.example.com")}});
  EXPECT_TRUE(findComment().isEmpty());
}

TEST_F(TrackerWrites, SameNumberOnAnotherInstanceCannotReplaceAnExistingCard) {
  auto a = issue17();
  auto b = a;
  b.url.replace(QStringLiteral("gitlab.example.com"), QStringLiteral("other.example.com"));
  b.title = QStringLiteral("other title");
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {a}, false);
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {b}, false);
  const Task* first = task(QStringLiteral("gitlab-17"));
  ASSERT_NE(first, nullptr);
  EXPECT_EQ(first->externalUrl, a.url);
  EXPECT_EQ(first->title, a.title);
  int found = 0;
  for(const auto& item : app_->tasks()->items()) {
    if(item.externalUrl == b.url) {
      EXPECT_NE(item.id, first->id);
      EXPECT_EQ(item.title, b.title);
      ++found;
    }
  }
  EXPECT_EQ(found, 1);
}

TEST_F(TrackerWrites, MergeRequest_IsItsOwnCard_InTheColumnOfItsStage) {
  app_->mergeExternalTasks(QStringLiteral("gitlab"),
                           QStringLiteral("gitlab-"),
                           {issue17(), mergeRequest(QStringLiteral("MR open"), QStringLiteral("opened"))},
                           false);
  const Task* issue = task(QStringLiteral("gitlab-17"));
  const Task* mr = task(QStringLiteral("gitlab-MR17"));
  ASSERT_NE(issue, nullptr);
  ASSERT_NE(mr, nullptr);
  EXPECT_EQ(issue->status, QStringLiteral("todo"));
  EXPECT_EQ(mr->status, QStringLiteral("review"));
  EXPECT_EQ(externalKeyOf(*mr), QStringLiteral("!17"));
  EXPECT_TRUE(isReviewItem(*mr));
  EXPECT_FALSE(isReviewItem(*issue));
  const int row = app_->tasks()->indexOfId(QStringLiteral("gitlab-MR17"));
  const QVariantMap ticket = app_->tasks()->data(app_->tasks()->index(row, 0), TaskModel::TicketRole).toMap();
  EXPECT_TRUE(ticket.value(QStringLiteral("review")).toBool());
  EXPECT_EQ(ticket.value(QStringLiteral("details")).toMap().value(QStringLiteral("sourceBranch")).toString(), QStringLiteral("fix/login"));

  // Merged: the card follows it to Done.
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {mergeRequest(QStringLiteral("MR merged"), QStringLiteral("merged"))}, false);
  EXPECT_EQ(task(QStringLiteral("gitlab-MR17"))->status, QStringLiteral("done"));
  EXPECT_EQ(task(QStringLiteral("gitlab-17"))->status, QStringLiteral("todo")) << "the issue with the same number is untouched";
}

TEST_F(TrackerWrites, MergeRequest_DragIsRefusedWithAReason_AndNothingIsSent) {
  FakeHttpServer server;
  connectTracker(trackerFor(QStringLiteral("gitlab")), server, /*writes=*/true);
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {mergeRequest(QStringLiteral("MR open"), QStringLiteral("opened"))}, false);
  QSignalSpy refused(app_.get(), &AppController::trackerReadOnlyMove);
  app_->moveTask(QStringLiteral("gitlab-MR17"), QStringLiteral("done"));
  EXPECT_EQ(task(QStringLiteral("gitlab-MR17"))->status, QStringLiteral("review"));
  ASSERT_EQ(refused.count(), 1);
  EXPECT_TRUE(refused.at(0).at(1).toString().contains(QStringLiteral("!17"))) << refused.at(0).at(1).toString().toStdString();
  EXPECT_EQ(refused.at(0).at(2).toString(), QStringLiteral("https://gitlab.example.com/acme/app/-/merge_requests/17"));
  settle();
  for(const auto& r : server.requests()) {
    EXPECT_EQ(r.method, QByteArray("GET")) << r.key().toStdString();
  }
}

TEST_F(TrackerWrites, MergeRequest_Movable_MovesHereOnly_AndTheNextSyncKeepsTheColumn) {
  FakeHttpServer server;
  connectTracker(trackerFor(QStringLiteral("gitlab")), server, /*writes=*/true);
  {
    QJsonObject settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
    QJsonObject integrations = settings.value(QStringLiteral("integrations")).toObject();
    QJsonObject gitlab = integrations.value(QStringLiteral("gitlab")).toObject();
    gitlab.insert(QStringLiteral("reviewMovable"), true);
    writeConfig(QStringLiteral("gitlab"), gitlab);
  }
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {mergeRequest(QStringLiteral("MR open"), QStringLiteral("opened"))}, false);
  app_->moveTask(QStringLiteral("gitlab-MR17"), QStringLiteral("prog"));
  EXPECT_EQ(task(QStringLiteral("gitlab-MR17"))->status, QStringLiteral("prog"));
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {mergeRequest(QStringLiteral("MR open"), QStringLiteral("opened"))}, false);
  EXPECT_EQ(task(QStringLiteral("gitlab-MR17"))->status, QStringLiteral("prog"));
  EXPECT_EQ(task(QStringLiteral("gitlab-MR17"))->externalMeta.status, QStringLiteral("MR open")) << "the real stage stays known";
  EXPECT_TRUE(task(QStringLiteral("gitlab-MR17"))->externalMeta.unsyncedStatus.isEmpty()) << "nothing is waiting to be sent";
  settle();
  for(const auto& r : server.requests()) {
    EXPECT_EQ(r.method, QByteArray("GET")) << r.key().toStdString();
  }
}

// ── APP-293: a review folds into its Jira issue ──

namespace {

ExternalTask jiraIssue(const QString& key) {
  ExternalTask e;
  e.providerId = QStringLiteral("jira");
  e.externalId = key;
  e.url = QStringLiteral("https://jira.example.com/browse/") + key;
  e.title = QStringLiteral("refactor jobs");
  e.status = QStringLiteral("In Progress");
  e.project = QStringLiteral("HT");
  return e;
}

TEST_F(TrackerWrites, ReconnectAfterAMissingKeyNeedsSeparateConsentAndNeverUsesTheOldRefreshToken) {
  const auto& server = FakeHttpServer{};
  const auto jira = QStringLiteral("jira");
  const auto cfg = [&] {
    return QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value(jira).toObject();
  };
  const auto select = [&](const QString& target, const QString& name = QString()) {
    const auto preview = app_->trackerConnectionChange(jira, target, name);
    return app_->changeTrackerConnection(jira, target, name, preview.value("key").toString());
  };
  app_->setIntegrationSecret(jira, "refreshToken", "old-refresh");
  writeConfig(jira,
              {{"connected", true},
               {"enabled", false},
               {"profileId", app_->activeProfileId()},
               {"baseUrl", server.base()},
               {"email", "one@example.invalid"},
               {"authMode", "oauth"},
               {"writeStatus", true}});
  ASSERT_TRUE(select("add", "Consulting"));
  const auto second = cfg().value("connectionId").toString();
  ASSERT_FALSE(second.isEmpty());
  app_->setIntegrationSecret(jira, "token", "consulting-pat");
  EXPECT_TRUE(app_->trackerConnectionChange(jira, "recover", {}).isEmpty());
  ASSERT_TRUE(select("primary"));
  ASSERT_EQ(cfg().value("connectionId").toString(), second);
  EXPECT_EQ(app_->integrationSecret(jira, "token"), "consulting-pat");
  const auto recovery = app_->trackerConnectionChange(jira, "recover", {});
  ASSERT_EQ(recovery.value("id").toString(), "primary");
  ASSERT_TRUE(select("recover"));
  EXPECT_TRUE(app_->trackerConnectionChange(jira, "recover", {}).isEmpty());
  EXPECT_FALSE(app_->changeTrackerConnection(jira, "recover", {}, recovery.value("key").toString()));
  EXPECT_FALSE(cfg().value("connected").toBool());
  EXPECT_FALSE(cfg().value("writeStatus").toBool());
  EXPECT_FALSE(app_->hasIntegrationSecret(jira, "refreshToken"));
  EXPECT_FALSE(app_->hasIntegrationSecret(jira, "token"));
  EXPECT_EQ(cfg().value("baseUrl").toString(), server.base());
  app_->setIntegrationSecret(jira, "token", "replacement");
  app_->connectIntegrationManually(jira);
  ASSERT_TRUE(cfg().value("connected").toBool());
  EXPECT_EQ(app_->integrationSecret(jira, "token"), "replacement");
  EXPECT_FALSE(app_->hasIntegrationSecret(jira, "refreshToken"));
  EXPECT_FALSE(cfg().value("writeStatus").toBool());
  ASSERT_TRUE(select(second));
  EXPECT_EQ(app_->integrationSecret(jira, "token"), "consulting-pat");
  EXPECT_TRUE(server.seen().isEmpty());
}

TEST_F(TrackerWrites, TwoJiraAccountsOnTheSameServerKeepSeparateCardsDraftsAndPermissions) {
  const auto& server = FakeHttpServer{};
  const auto jira = QStringLiteral("jira");
  const auto cfg = [&] {
    return QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value(jira).toObject();
  };
  const auto select = [&](const QString& target, const QString& name = QString()) {
    const auto preview = app_->trackerConnectionChange(jira, target, name);
    return app_->changeTrackerConnection(jira, target, name, preview.value("key").toString());
  };
  app_->setIntegrationSecret(jira, "token", "first-pat");
  app_->setIntegrationSecret(jira, "refreshToken", "first-refresh");
  writeConfig(jira,
              {{"connected", true},
               {"profileId", app_->activeProfileId()},
               {"baseUrl", server.base()},
               {"email", "one@example.invalid"},
               {"writeComments", true},
               {"writeStatus", true},
               {"writeUnknown", true}});
  auto ticket = jiraIssue("HT-7");
  ticket.url = server.base() + "/browse/HT-7";
  app_->mergeExternalTasks(jira, "jira-", {ticket}, true);
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  const auto first = app_->tasks()->items().first().id;
  app_->setTaskCommentDraft(first, "First only");
  const auto preview = app_->ticketCommentPreview(first);
  ASSERT_FALSE(preview.isEmpty());
  const auto stale = cfg();
  ASSERT_TRUE(select("add", "Consulting"));
  const auto secondSlot = cfg().value("connectionId").toString();
  ASSERT_FALSE(secondSlot.isEmpty());
  EXPECT_FALSE(app_->hasIntegrationSecret(jira, "token"));
  EXPECT_FALSE(app_->hasIntegrationSecret(jira, "refreshToken"));
  EXPECT_TRUE(cfg().value("baseUrl").toString().isEmpty());
  EXPECT_FALSE(cfg().value("writeComments").toBool());
  EXPECT_FALSE(app_->canPostTicketComment(first));
  writeConfig(jira, stale);
  ASSERT_EQ(cfg().value("connectionId").toString(), secondSlot);
  auto second = cfg();
  second.insert("baseUrl", server.base());
  second.insert("email", "two@example.invalid");
  writeConfig(jira, second);
  app_->setIntegrationSecret(jira, "token", "second-pat");
  app_->connectIntegrationManually(jira);
  ASSERT_TRUE(cfg().value("connected").toBool());
  second = cfg();
  second.insert("writeComments", true);
  writeConfig(jira, second);
  app_->mergeExternalTasks(jira, "jira-", {ticket}, true);
  ASSERT_EQ(app_->tasks()->rowCount(), 2);
  const auto other = app_->tasks()->items().first().id == first ? app_->tasks()->items().last().id : app_->tasks()->items().first().id;
  EXPECT_FALSE(task(first)->externalMeta.outOfScope);
  EXPECT_FALSE(task(first)->externalMeta.goneUpstream);
  EXPECT_NE(task(first)->externalMeta.scope, task(other)->externalMeta.scope);
  EXPECT_TRUE(app_->canPostTicketComment(other));
  EXPECT_FALSE(app_->canPostTicketComment(first));
  EXPECT_FALSE(app_->taskTrackerConnection(first).value("active").toBool());
  EXPECT_TRUE(app_->taskTrackerConnection(other).value("active").toBool());
  EXPECT_TRUE(app_->taskCommentDraft(other).isEmpty());
  app_->setTaskCommentDraft(other, "Second only");
  app_->postTicketComment(first, preview);
  EXPECT_FALSE(app_->postingTicketComment(first));
  ASSERT_TRUE(select("primary"));
  EXPECT_EQ(app_->integrationSecret(jira, "token"), "first-pat");
  EXPECT_EQ(app_->integrationSecret(jira, "refreshToken"), "first-refresh");
  EXPECT_FALSE(cfg().value("writeStatus").toBool());
  EXPECT_FALSE(cfg().value("writeUnknown").toBool());
  EXPECT_FALSE(cfg().value("writeComments").toBool());
  app_->mergeExternalTasks(jira, "jira-", {ticket}, true);
  EXPECT_EQ(app_->tasks()->rowCount(), 2);
  EXPECT_EQ(app_->taskCommentDraft(first), "First only");
  EXPECT_EQ(app_->taskCommentDraft(other), "Second only");
  ASSERT_TRUE(select(secondSlot));
  EXPECT_EQ(app_->integrationSecret(jira, "token"), "second-pat");
  EXPECT_FALSE(cfg().value("writeComments").toBool());
  EXPECT_FALSE(app_->appSettingsJson().contains("-pat"));
  EXPECT_FALSE(app_->appSettingsJson().contains("first-refresh"));
  EXPECT_EQ(server.requests().size(), 0);
  ASSERT_TRUE(select("remove"));
  EXPECT_EQ(app_->trackerConnections(jira).size(), 1);
  EXPECT_EQ(app_->integrationSecret(jira, "token"), "first-pat");
  EXPECT_EQ(app_->taskCommentDraft(other), "Second only");
  EXPECT_FALSE(select(secondSlot));
  EXPECT_EQ(server.requests().size(), 0);
}

TEST_F(TrackerWrites, ImagesPeopleAndDeletionsStayWithTheirAccountEvenOnTheSameJiraIssue) {
  FakeHttpServer server;
  const auto id = QStringLiteral("jira");
  const auto cfg = [&] {
    return QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value(id).toObject();
  };
  const auto select = [&](const QString& target, const QString& name = QString()) {
    const auto request = app_->trackerConnectionChange(id, target, name);
    return app_->changeTrackerConnection(id, target, name, request.value("key").toString());
  };
  const auto picture = QByteArrayLiteral("GET /rest/api/3/attachment/content/10001");
  const auto directory = QByteArrayLiteral("GET /rest/api/3/user/assignable/search");
  const auto png =
      QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==");
  server.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Cloud"})", {}});
  server.route(picture, {200, png, {}});
  server.routeSequence(directory,
                       {{200, R"([{"accountId":"first","displayName":"Bob","active":true}])", {}},
                        {200, R"([{"accountId":"second","displayName":"Bob","active":true}])", {}}});
  app_->setIntegrationSecret(id, "token", "pat-one");
  writeConfig(id,
              {{"connected", true},
               {"profileId", app_->activeProfileId()},
               {"baseUrl", server.base()},
               {"email", "one@example.invalid"},
               {"writeContent", true}});
  auto ticket = jiraIssue("HT-7");
  ticket.url = server.base() + "/browse/HT-7";
  ticket.details.insert("attachments",
                        QJsonArray{QJsonObject{{"id", "10001"}, {"name", "screen.png"}, {"mime", "image/png"}, {"size", png.size()}}});
  app_->mergeExternalTasks(id, "jira-", {ticket}, true);
  const auto first = QStringLiteral("jira-HT-7");
  QSignalSpy found(app_.get(), &AppController::trackerAssigneesFound);
  app_->searchTrackerAssignees(first, "bo");
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return found.size() == 1;
  }));
  ASSERT_EQ(found[0][2].toList().size(), 1);
  EXPECT_EQ(found[0][2].toList().first().toMap().value("id").toString(), "first");
  // The actual image read is queued. A switch in between must retire it.
  ASSERT_TRUE(app_->trackerImage(first, "10001").value("loading").toBool());
  ASSERT_TRUE(select("add", "Other"));
  auto next = cfg();
  const auto slot = next.value("connectionId").toString();
  next.insert("baseUrl", server.base());
  next.insert("email", "two@example.invalid");
  writeConfig(id, next);
  app_->setIntegrationSecret(id, "token", "pat-two");
  app_->connectIntegrationManually(id);
  next = cfg();
  next.insert("writeContent", true);
  writeConfig(id, next);
  app_->mergeExternalTasks(id, "jira-", {ticket}, true);
  ASSERT_EQ(app_->tasks()->rowCount(), 2);
  const auto other = app_->tasks()->items().first().id == first ? app_->tasks()->items().last().id : app_->tasks()->items().first().id;
  app_->searchTrackerAssignees(other, "bo");
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return found.size() == 2;
  }));
  ASSERT_EQ(found[1][2].toList().size(), 1);
  EXPECT_EQ(found[1][2].toList().first().toMap().value("id").toString(), "second");
  EXPECT_EQ(count(server, directory), 2);
  EXPECT_EQ(count(server, picture), 0);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !app_->trackerImage(other, "10001").value("attId").toString().isEmpty();
  }));
  EXPECT_EQ(count(server, picture), 1);
  EXPECT_TRUE(app_->trackerImage(first, "10001").value("attId").toString().isEmpty());
  app_->deleteTask(first);
  app_->clearPendingUndo();
  ASSERT_TRUE(select("primary"));
  app_->mergeExternalTasks(id, "jira-", {ticket}, true);
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  ASSERT_TRUE(select(slot));
  ticket.title = "Still syncing";
  app_->mergeExternalTasks(id, "jira-", {ticket}, true);
  ASSERT_NE(task(other), nullptr);
  EXPECT_EQ(task(other)->externalMeta.title, "Still syncing");
}

TEST_F(TrackerWrites, ASessionWorklogNeedsAnExplicitFreshGrantAndOnlyLogsTheRemainingPart) {
  FakeHttpServer server;
  const auto id = QStringLiteral("jira");
  server.route("GET /rest/api/2/serverInfo", {200, R"({"deploymentType":"Cloud"})", {}});
  server.route("GET /rest/api/3/myself", {200, R"({"accountId":"me","displayName":"Developer","timeZone":"UTC"})", {}});
  server.route("GET /rest/api/3/issue/HT-7", {200, R"({"id":"123","key":"HT-7","fields":{"project":{"key":"HT"}}})", {}});
  server.route("GET /rest/api/3/mypermissions", {200, R"({"permissions":{"WORK_ON_ISSUES":{"havePermission":true}}})", {}});
  const auto list = QByteArrayLiteral("GET /rest/api/3/issue/123/worklog");
  const auto post = QByteArrayLiteral("POST /rest/api/3/issue/123/worklog");
  const auto before = QByteArrayLiteral(
      R"({"startAt":0,"total":1,"worklogs":[{"id":"12","author":{"accountId":"me"},"started":"2026-03-15T10:00:00.000+0000","timeSpentSeconds":900}]})");
  const auto after = QByteArrayLiteral(
      R"({"startAt":0,"total":2,"worklogs":[{"id":"12","author":{"accountId":"me"},"started":"2026-03-15T10:00:00.000+0000","timeSpentSeconds":900},{"id":"13","author":{"accountId":"me"},"started":"2026-03-15T10:15:00.000+0000","timeSpentSeconds":2700}]})");
  server.routeSequence(list, {{200, before, {}}, {200, before, {}}, {200, before, {}}, {200, after, {}}});
  server.route(post, {201, R"({"id":"13"})", {}});
  app_->setIntegrationSecret(id, QStringLiteral("token"), QStringLiteral("tok"));
  QJsonObject cfg{{QStringLiteral("connected"), true},
                  {QStringLiteral("profileId"), app_->activeProfileId()},
                  {QStringLiteral("email"), QStringLiteral("me@example.com")},
                  {QStringLiteral("baseUrl"), server.base()}};
  writeConfig(id, cfg);
  auto issue = jiraIssue(QStringLiteral("HT-7"));
  issue.url = server.base() + QStringLiteral("/browse/HT-7");
  app_->mergeExternalTasks(id, QStringLiteral("jira-"), {issue}, false);
  ASSERT_EQ(app_->tasks()->items().size(), 1);
  const auto key = app_->tasks()->items().first().id;
  const auto start = QDateTime::fromString(QStringLiteral("2026-03-15T10:00:00Z"), Qt::ISODate);
  edit(key, [start](Task& t) {
    t.estimateMinutes = 105;
    t.scheduledAt = start.addDays(7);
  });
  ASSERT_TRUE(app_->addTaskSession(key, start, start.addSecs(3600)));
  const auto session = task(key)->local.sessions.first().id;
  const auto source = [&] {
    return app_->worklogSources(key).value(0).toMap();
  };
  QSignalSpy results(app_.get(), &AppController::worklogResult);
  const auto answer = [&](const QString& consent) {
    results.clear();
    app_->worklogAction(key, session, source().value(QStringLiteral("address")).toString(), consent);
    EXPECT_TRUE(heap::testing::waitUntil([&] {
      return !results.isEmpty();
    }));
    return results.value(0).value(3).toMap();
  };
  ASSERT_TRUE(source().value(QStringLiteral("active")).toBool());
  EXPECT_FALSE(source().value(QStringLiteral("write")).toBool());
  EXPECT_EQ(source().value(QStringLiteral("writeBlock")).toString(), "worklog.off");
  const auto read = answer({});
  EXPECT_EQ(results.value(0).value(4).toString(), app_->tr_("worklog.off"));
  EXPECT_EQ(read.value(QStringLiteral("seconds")).toInt(), 2700);
  EXPECT_FALSE(read.contains(QStringLiteral("consent")));
  cfg.insert(QStringLiteral("writeWorklog"), true);
  writeConfig(id, cfg);
  ASSERT_TRUE(source().value(QStringLiteral("write")).toBool());
  EXPECT_TRUE(source().value(QStringLiteral("writeBlock")).toString().isEmpty());
  const auto preview = answer({});
  const auto consent = preview.value(QStringLiteral("consent")).toString();
  ASSERT_FALSE(consent.isEmpty());
  EXPECT_TRUE(answer(QStringLiteral("forged")).isEmpty());
  EXPECT_EQ(count(server, post), 0);

  results.clear();
  app_->worklogAction(key, session, source().value(QStringLiteral("address")).toString(), consent);
  // The pending receipt is on the task before any network write.
  const auto row = [&] {
    return app_->taskSessions(key).value(0).toMap();
  };
  ASSERT_TRUE(row().value(QStringLiteral("worklogPending")).toBool());
  app_->removeTaskSession(key, session);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !results.isEmpty();
  }));
  ASSERT_EQ(count(server, post), 1);
  EXPECT_EQ(server.lastRequest(post).query, QByteArrayLiteral("adjustEstimate=leave"));
  EXPECT_EQ(QJsonDocument::fromJson(server.lastRequest(post).body).object().value(QStringLiteral("timeSpentSeconds")).toInt(), 2700);
  EXPECT_FALSE(row().value(QStringLiteral("worklogPending")).toBool());
  EXPECT_EQ(row().value(QStringLiteral("worklogSeconds")).toInt(), 2700);
  EXPECT_EQ(row().value(QStringLiteral("worklogIds")).toStringList(), QStringList{QStringLiteral("13")});
  EXPECT_EQ(task(key)->trackedSeconds, 3600);
  EXPECT_EQ(task(key)->estimateMinutes, 105);
  EXPECT_EQ(task(key)->scheduledAt, start.addDays(7));
  EXPECT_TRUE(answer(consent).isEmpty());
  EXPECT_EQ(answer({}).value(QStringLiteral("uncovered"), -1).toInt(), 0);
  ASSERT_TRUE(app_->updateTaskSession(key, session, start, start.addSecs(4200)));
  EXPECT_EQ(answer({}).value(QStringLiteral("seconds")).toInt(), 600);
  ASSERT_TRUE(app_->updateTaskSession(key, session, start.addDays(1), start.addDays(1).addSecs(3600)));
  EXPECT_TRUE(answer({}).isEmpty());
  EXPECT_EQ(count(server, post), 1);
}

ExternalTask reviewFor(const QString& key, const QString& state) {
  ExternalTask e = mergeRequest(QStringLiteral("MR ") + state, state);
  e.title = key + QStringLiteral(" [refactor] jobs");
  e.body = QStringLiteral("Closes ") + key;
  return e;
}

}  // namespace

TEST_F(TrackerWrites, APullBetweenTypingAndAutosaveKeepsLocalInputOnTheOriginalJiraCard) {
  const auto provider = QStringLiteral("jira");
  auto issue = jiraIssue("HT-7");
  issue.project = QStringLiteral("HT");
  const auto id = QStringLiteral("jira-HT-7");
  QJsonObject cfg{{"baseUrl", "https://jira.example.com"}, {"jql", "project = HT"}, {"accountId", "a"}};
  writeConfig(provider, cfg);
  app_->mergeExternalTasks(provider, "jira-", {issue}, true);
  const auto before = app_->trackerEditPreview(id, "description");
  const auto plan = app_->taskInput(id, "plan");
  const auto step = app_->taskInput(id, "step");
  cfg.insert("jql", "project = HT and status != Done");
  writeConfig(provider, cfg);
  // The field can receive focus while the previous query is still on screen.
  const auto comment = app_->taskInput(id, "comment");
  ASSERT_FALSE(comment.value("owner").toString().isEmpty());
  app_->mergeExternalTasks(provider, "jira-", {issue}, true);
  EXPECT_NE(app_->trackerEditPreview(id, "description").value("key"), before.value("key"));
  ASSERT_TRUE(app_->saveTaskInput(id, comment, "ready for review"));
  EXPECT_EQ(app_->taskCommentDraft(id), "ready for review");
  ASSERT_TRUE(app_->saveTaskInput(id, plan, "- [ ] verify"));
  EXPECT_TRUE(app_->taskInput(id, "plan").value("value").toString().contains("verify"));
  ASSERT_TRUE(app_->saveTaskInput(id, step, "verify rollback"));
  EXPECT_EQ(app_->taskInput(id, "step").value("value").toString(), "verify rollback");

  const auto competing = app_->taskInput(id, "comment");
  cfg.insert("jql", "project = HT");
  writeConfig(provider, cfg);
  app_->setTaskCommentDraft(id, "from a second window");
  app_->mergeExternalTasks(provider, "jira-", {issue}, true);
  ASSERT_FALSE(app_->saveTaskInput(id, competing, "from the keyboard"));
  const auto choice = app_->taskInput(id, "comment");
  EXPECT_EQ(choice.value("other").toString(), "from the keyboard");
  EXPECT_EQ(app_->taskCommentDraft(id), "from a second window");
  ASSERT_TRUE(app_->resolveTaskInput(id, choice, true));

  const auto pending = app_->taskInput(id, "comment");
  cfg.insert("accountId", "b");
  writeConfig(provider, cfg);
  app_->mergeExternalTasks(provider, "jira-", {issue}, true);
  EXPECT_FALSE(app_->saveTaskInput(id, pending, "private to a"));
  EXPECT_EQ(app_->taskCommentDraft(id), "from the keyboard");
  EXPECT_FALSE(app_->taskInput(id, "comment").contains("conflict"));
  cfg.insert("accountId", "a");
  writeConfig(provider, cfg);
  app_->mergeExternalTasks(provider, "jira-", {issue}, true);
  const auto recovered = app_->taskInput(id, "comment");
  EXPECT_EQ(recovered.value("other").toString(), "private to a");
  ASSERT_TRUE(app_->resolveTaskInput(id, recovered, true));
  EXPECT_EQ(app_->taskCommentDraft(id), "private to a");
}

TEST_F(TrackerWrites, JiraFieldDraftSurvivesANarrowerQueryButNotAnAccountReplacement) {
  const auto provider = QStringLiteral("jira");
  const auto issue = jiraIssue("HT-7");
  const auto id = QStringLiteral("jira-HT-7");
  QJsonObject cfg{{"baseUrl", "https://jira.example.com"}, {"jql", "project = HT"}, {"accountId", "a"}};
  const auto pull = [&] {
    writeConfig(provider, cfg);
    app_->mergeExternalTasks(provider, "jira-", {issue}, true);
    return app_->trackerEditPreview(id, "description");
  };
  const auto first = pull();
  ASSERT_TRUE(app_->saveTrackerFieldDraft(id, first, "first draft", false));
  cfg.insert("jql", "project = HT and status != Done");
  const auto narrowed = pull();
  EXPECT_NE(first.value("key"), narrowed.value("key"));
  EXPECT_EQ(narrowed.value("draft").toMap().value("value").toString(), "first draft");
  EXPECT_FALSE(app_->saveTrackerFieldDraft(id, first, {}, true));
  cfg.insert("accountId", "b");
  const auto other = pull();
  EXPECT_TRUE(other.value("draft").toMap().isEmpty());
  ASSERT_TRUE(app_->saveTrackerFieldDraft(id, other, "second draft", false));
  cfg.insert("accountId", "a");
  EXPECT_EQ(pull().value("draft").toMap().value("value").toString(), "first draft");
}

TEST_F(TrackerWrites, ReviewDraftFollowsTheSameUrlAndAccountAcrossRoleFilters) {
  for(const auto& provider : {QStringLiteral("gitlab"), QStringLiteral("github")}) {
    const bool lab = provider == "gitlab";
    auto review = mergeRequest("MR open", "open");
    if(!lab) {
      review.providerId = provider;
      review.externalId = "17";
      review.url = "https://github.com/acme/app/pull/17";
      review.issueType = "PR";
      review.details.insert("kind", "pr");
    }
    QJsonObject cfg{{"accountId", "a"}};
    const auto id = provider + (lab ? "-MR17" : "-17");
    const auto pull = [&] {
      writeConfig(provider, cfg);
      app_->mergeExternalTasks(provider, provider + "-", {review}, true);
      return app_->reviewTarget(id).value("key").toString();
    };
    const auto first = pull();
    ASSERT_FALSE(first.isEmpty());
    app_->saveReviewDraft(id, first, "thread", "abc", "draft");
    cfg.insert(lab ? "mrRoles" : "prRoles", "reviewer");
    const auto next = pull();
    ASSERT_NE(first, next);
    EXPECT_TRUE(app_->reviewDraft(id, first, "thread").isEmpty());
    ASSERT_EQ(app_->reviewDraftsForTarget(id, next).size(), 1);
    EXPECT_EQ(app_->reviewDraft(id, next, "thread").value("body").toString(), "draft");
    cfg.insert("accountId", "b");
    const auto other = pull();
    EXPECT_TRUE(app_->reviewDraft(id, other, "thread").isEmpty());
    EXPECT_TRUE(app_->reviewDraftsForTarget(id, other).isEmpty());
  }
}

TEST_F(TrackerWrites, GithubSummaryStaysLocalToTheExactPullAndSurvivesOnlyPartialOrOlderReceipts) {
  // Use the normal disconnected provider. The synthetic receipts below
  // exercise storage and reconciliation without contacting github.com.
  auto review = mergeRequest("PR open", "open");
  review.providerId = "github";
  review.externalId = "17";
  review.url = "https://github.com/acme/app/pull/17";
  review.issueType = "PR";
  const QString head(40, QChar('d'));
  const QString base(40, QChar('e'));
  review.details["kind"] = "pr";
  review.details["headSha"] = head;
  const QString card = "github-17";
  const auto select = [&](const QString& account) {
    writeConfig("github", {{"accountId", account}});
    app_->mergeExternalTasks("github", "github-", {review}, true);
    return app_->reviewTarget(card).value("key").toString();
  };
  const auto key = select("first");
  ASSERT_FALSE(key.isEmpty());
  EXPECT_FALSE(app_->reviewTarget(card).value("connected").toBool());
  const QString one = QStringLiteral("line:[\"a.cpp\",\"RIGHT\",3,2]");
  const QString two = QStringLiteral("line:[\"a.cpp\",\"RIGHT\",8]");
  const auto version = QJsonObject{{"head", head}, {"base", base}, {"start", ""}, {"target", "main"}, {"oldPath", "a.cpp"}};
  const auto groupFor = [&](const QJsonArray& members) {
    const auto json = QJsonDocument(QJsonArray{head, base, "", "main", members}).toJson(QJsonDocument::Compact);
    return QStringLiteral("summary:") + QString::fromUtf8(json);
  };
  const auto whole = groupFor({one, two});
  const auto subset = groupFor({two});
  const auto read = [&](const QString& thread) {
    return app_->reviewDraft(card, key, thread);
  };
  EXPECT_TRUE(heap::review::summary::matches(whole, version, {two, one}));
  EXPECT_FALSE(heap::review::summary::matches(whole, version, {two}));
  EXPECT_FALSE(heap::review::summary::matches(groupFor({one, one}), version, {one, one}));
  auto other = version;
  other["head"] = base;
  EXPECT_FALSE(heap::review::summary::matches(whole, other, {one, two}));
  app_->saveReviewDraft(card, key, "", head, "General comment");
  app_->saveReviewDraft(card, key, subset, head, "Only the last line");
  app_->saveReviewDraft(card, key, whole, head, "First pass");
  const auto initial = read(whole).value("summaryId").toString();
  ASSERT_FALSE(initial.isEmpty());
  const QString body = QStringLiteral(" Review\r\nsummary ");
  const QSignalSpy changed(app_.get(), &AppController::mrRevisionChanged);
  app_->saveReviewDraft(card, key, whole, head, body);
  const auto revision = read(whole).value("summaryId").toString();
  ASSERT_FALSE(revision.isEmpty());
  EXPECT_NE(initial, revision);
  app_->saveReviewDraft(card, key, whole, head, body);
  app_->saveReviewDraft(card, key, whole, base, "Wrong head");
  EXPECT_EQ(read(whole).value("summaryId").toString(), revision);
  EXPECT_EQ(read(whole).value("body").toString(), body);
  EXPECT_EQ(changed.size(), 0);
  const auto detached = app_->reviewDraftsForTarget(card, key);
  EXPECT_EQ(std::count_if(detached.cbegin(),
                          detached.cend(),
                          [](const auto& item) {
                            return item.toMap().value("summary").toBool();
                          }),
            2);
  const auto pending = [&](const QString& thread, const QString& id, const QString& group) {
    app_->saveReviewDraft(card, key, thread, head, "Inline text", 1, version.toVariantMap());
    auto local = task(card)->local;
    auto& drafts = local.reviewDrafts;
    const auto addresses = drafts.keys();
    for(const auto& address : addresses) {
      if(QJsonDocument::fromJson(address.toUtf8()).array().at(3).toString() != thread) {
        continue;
      }
      auto draft = drafts.value(address).toObject();
      auto line = draft;
      line["id"] = id;
      line["group"] = group;
      line["checked"] = true;
      line["thread"] = thread;
      line["summaryId"] = read(whole).value("summaryId").toString();
      line["summaryDigest"] = heap::review::summary::digest(body);
      draft["pendingLine"] = line;
      drafts.insert(address, draft);
      app_->tasks()->setMessageDrafts(card, local);
      return;
    }
    FAIL() << "Missing local line";
  };
  pending(one, "a", "first");
  pending(two, "b", "first");
  ASSERT_TRUE(app_->resolveReviewLine(card, key, two, "b", true));
  EXPECT_FALSE(app_->resolveReviewLine(card, key, two, "b", true));
  EXPECT_EQ(read(whole).value("body").toString(), body);
  app_->saveReviewDraft(card, key, one, head, "Later inline edit", 1, version.toVariantMap());
  ASSERT_TRUE(app_->resolveReviewLine(card, key, one, "a", true));
  EXPECT_TRUE(read(whole).isEmpty());
  EXPECT_EQ(read(one).value("body").toString(), "Later inline edit");
  EXPECT_EQ(read(subset).value("body").toString(), "Only the last line");
  EXPECT_EQ(read("").value("body").toString(), "General comment");

  app_->saveReviewDraft(card, key, whole, head, body);
  pending(one, "c", "second");
  pending(two, "d", "second");
  ASSERT_TRUE(app_->resolveReviewLine(card, key, one, "c", true));
  app_->saveReviewDraft(card, key, whole, head, "Changed after the POST");
  app_->saveReviewDraft(card, key, whole, head, body);
  ASSERT_TRUE(app_->resolveReviewLine(card, key, two, "d", true));
  EXPECT_EQ(read(whole).value("body").toString(), body);
  const auto foreign = select("second");
  EXPECT_NE(key, foreign);
  app_->saveReviewDraft(card, key, whole, head, "Stale dialog");
  EXPECT_TRUE(app_->reviewDraft(card, foreign, whole).isEmpty());
  const auto returned = select("first");
  EXPECT_EQ(app_->reviewDraft(card, returned, whole).value("body").toString(), body);
}

TEST_F(TrackerWrites, GitlabThreadsIgnoreAndSnoozeStayWithTheirOriginalConnection) {
  const auto lab = QStringLiteral("gitlab");
  const auto& server = FakeHttpServer{};
  app_->setIntegrationSecret(lab, "token", "first-pat");
  writeConfig(lab, {{"connected", true}, {"profileId", app_->activeProfileId()}, {"host", server.base()}});
  const auto select = [&](const QString& target, const QString& name = QString()) {
    const auto preview = app_->trackerConnectionChange(lab, target, name);
    return app_->changeTrackerConnection(lab, target, name, preview.value("key").toString());
  };
  auto review = mergeRequest("MR opened", "opened");
  const auto url = server.base() + "/acme/app/-/merge_requests/17";
  review.url = url;
  const auto read = [&](int last) {
    const auto note = [](int id, const QString& who) {
      return QJsonObject{{"id", id},
                         {"type", "DiffNote"},
                         {"body", "Please reply"},
                         {"author", QJsonObject{{"username", who}}},
                         {"created_at", QDateTime::currentDateTimeUtc().addSecs(id - 1000).toString(Qt::ISODate)},
                         {"system", false},
                         {"resolvable", true},
                         {"resolved", false}};
    };
    const QJsonArray notes{note(101, "ira"), note(102, "fin"), note(last, "ira")};
    const QJsonArray rows{QJsonObject{{"id", "d1"}, {"individual_note", false}, {"notes", notes}}};
    const auto body = QString::fromUtf8(QJsonDocument(rows).toJson(QJsonDocument::Compact));
    return app_->setMrThreadsForTest(lab, url, "Review", "fin", {}, "fin", body);
  };
  app_->mergeExternalTasks(lab, "gitlab-", {review}, true);
  ASSERT_TRUE(read(103));
  const auto first = QStringLiteral("gitlab-MR17");
  const auto popup = app_->mrThreadsOf(first).value(0).toMap();
  ASSERT_EQ(popup.value("id").toString(), "d1");
  const auto wait = app_->mrWaitRows().value(0).toMap();
  ASSERT_EQ(wait.value("url").toString(), url);
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return !app_->inboxThreadContext().isEmpty();
  }));
  const auto snippets = app_->inboxThreadContext();
  ASSERT_EQ(snippets.size(), 1);
  EXPECT_EQ(snippets.first().toMap().value("text").toString(), "Please reply");
  EXPECT_EQ(snippets.first().toMap().value("login").toString(), "ira");
  ASSERT_TRUE(app_->snoozeMrWait(url, wait));
  ASSERT_TRUE(app_->ignoreMrThread(url, "d1", popup));
  ASSERT_TRUE(select("add", "Consulting"));
  EXPECT_TRUE(app_->inboxThreadContext().isEmpty());
  auto cfg = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value(lab).toObject();
  cfg.insert("host", server.base());
  writeConfig(lab, cfg);
  app_->setIntegrationSecret(lab, "token", "second-pat");
  app_->connectIntegrationManually(lab);
  app_->mergeExternalTasks(lab, "gitlab-", {review}, true);
  ASSERT_TRUE(read(103));
  const auto second = QStringLiteral("gitlab-MR17-2");
  EXPECT_TRUE(app_->mrThreadsOf(first).isEmpty());
  EXPECT_TRUE(app_->mrThreadsBrief(first).isEmpty());
  EXPECT_TRUE(app_->reviewConversations(first).isEmpty());
  EXPECT_EQ(app_->reviewConversations(second).size(), 1);
  EXPECT_EQ(app_->mrThreadsBrief(second).value("count").toInt(), 1);
  EXPECT_FALSE(app_->mrWaitSnoozed(url));
  EXPECT_FALSE(app_->snoozeMrWait(url, wait));
  EXPECT_FALSE(app_->unignoreMrThread(url, "d1", popup));
  EXPECT_FALSE(app_->ignoreMrThread(url, "d1", popup));
  const auto now = app_->mrThreadsOf(second).value(0).toMap();
  ASSERT_EQ(now.value("id").toString(), "d1");
  ASSERT_TRUE(read(104));
  EXPECT_FALSE(app_->ignoreMrThread(url, "d1", now)) << "the menu predates the new reply";
  ASSERT_TRUE(select("primary"));
  ASSERT_TRUE(read(103));
  EXPECT_TRUE(app_->mrWaitSnoozed(url));
  EXPECT_TRUE(app_->mrThreadsOf(first).value(0).toMap().value("ignored").toBool());
  EXPECT_TRUE(app_->mrThreadsOf(second).isEmpty());
}

TEST_F(TrackerWrites, ReadingJiraKeepsSeparateBaselinesForTheLinkedReviewsWithoutMovingTheDraft) {
  const FakeHttpServer server;
  app_->setIntegrationSecret("gitlab", "token", "test-token");
  writeConfig("gitlab", {{"connected", true}, {"profileId", app_->activeProfileId()}, {"host", server.base()}});
  const auto issue = QStringLiteral("jira-HT-7");
  app_->mergeExternalTasks("jira", "jira-", {jiraIssue("HT-7")}, true);
  auto first = mergeRequest("MR opened", "opened");
  first.url = server.base() + "/acme/app/-/merge_requests/17";
  first.details.insert("headSha", "first");
  auto second = first;
  second.externalId = QStringLiteral("!18");
  second.url = server.base() + "/acme/app/-/merge_requests/18";
  second.details.insert("headSha", "second");
  app_->mergeExternalTasks("gitlab", "gitlab-", {first, second}, true);
  ASSERT_TRUE(app_->addRelatedLink(issue, "gitlab-MR17"));
  ASSERT_TRUE(app_->addRelatedLink(issue, "gitlab-MR18"));
  const auto links = app_->taskRelations(issue);
  ASSERT_EQ(links.size(), 2);

  WorkHistory history;
  history.setController(app_.get());
  const auto ticket = history.identify("task", issue);
  const auto review = history.identify("review", "gitlab-MR17");
  ASSERT_TRUE(history.remember(review, {{"draft", true}, {"caret", 8}}));
  history.observe(ticket, links);
  const auto related = history.read("task", issue).value("related").toMap();
  ASSERT_EQ(related.size(), 2);
  for(const auto& item : links) {
    const auto link = item.toMap();
    const auto row = related.value(history.fingerprint(link.value("linkId").toString())).toMap();
    const auto target = link.value("target").toString();
    EXPECT_EQ(row.value("address"), history.identify("review", target).value("address"));
    EXPECT_EQ(row.value("head").toString(), history.fingerprint(target == "gitlab-MR17" ? "first" : "second"));
    EXPECT_FALSE(row.contains("title"));
    EXPECT_FALSE(row.contains("body"));
  }
  EXPECT_EQ(history.read("review", "gitlab-MR17").value("position").toMap().value("caret").toInt(), 8);
  EXPECT_TRUE(history.read("review", "gitlab-MR18").isEmpty());
  EXPECT_EQ(history.recent(4).size(), 1);
  history.observe(ticket);
  EXPECT_FALSE(history.read("task", issue).contains("related"));
  EXPECT_TRUE(server.seen().isEmpty());
}

TEST_F(TrackerWrites, ASharedGitlabMergeRequestKeepsItsOwnHeadAndDraftInEachConnection) {
  const auto lab = QStringLiteral("gitlab");
  const auto& server = FakeHttpServer{};
  app_->setIntegrationSecret(lab, "token", "first-pat");
  const auto cfg = [&] {
    return QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value(lab).toObject();
  };
  const auto select = [&](const QString& target, const QString& name = QString()) {
    const auto preview = app_->trackerConnectionChange(lab, target, name);
    return app_->changeTrackerConnection(lab, target, name, preview.value("key").toString());
  };
  writeConfig(lab, {{"connected", true}, {"profileId", app_->activeProfileId()}, {"host", server.base()}, {"writeReviews", true}});
  const auto issue = QStringLiteral("jira-HT-7");
  app_->mergeExternalTasks("jira", "jira-", {jiraIssue("HT-7")}, true);
  auto review = reviewFor("HT-7", "opened");
  review.url = server.base() + "/acme/app/-/merge_requests/17";
  review.details.insert("headSha", "abc");
  app_->mergeExternalTasks(lab, "gitlab-", {review}, true);
  ASSERT_EQ(app_->reviewTarget(issue).value("head").toString(), "abc");
  const auto currentKey = [&] {
    return app_->reviewTarget(issue).value("key").toString();
  };
  app_->saveReviewDraft(issue, currentKey(), "thread", "abc", "First only");
  const auto originalKey = currentKey();
  ASSERT_EQ(app_->reviewDraftsForTarget(issue, originalKey).size(), 1);
  const auto old = app_->trackerConnectionChange(lab, "add", "First attempt");
  ASSERT_FALSE(old.isEmpty());
  ASSERT_TRUE(select("add", "Other"));
  EXPECT_FALSE(app_->changeTrackerConnection(lab, "add", "First attempt", old.value("key").toString()));
  EXPECT_TRUE(app_->reviewTarget(issue).isEmpty());
  const auto second = cfg().value("connectionId").toString();
  auto next = cfg();
  next.insert("host", server.base());
  writeConfig(lab, next);
  app_->setIntegrationSecret(lab, "token", "second-pat");
  app_->connectIntegrationManually(lab);
  review.details.insert("headSha", "other");
  app_->mergeExternalTasks(lab, "gitlab-", {review}, true);
  ASSERT_EQ(app_->reviewTarget(issue).value("head").toString(), "other");
  EXPECT_TRUE(app_->reviewDraft(issue, currentKey(), "thread").isEmpty());
  EXPECT_TRUE(app_->reviewDraftsForTarget(issue, originalKey).isEmpty());
  EXPECT_TRUE(app_->reviewDraftsForTarget(issue, currentKey()).isEmpty());
  app_->saveReviewDraft(issue, currentKey(), "thread", "other", "Second only");
  ASSERT_NE(task(issue), nullptr);
  ASSERT_EQ(task(issue)->local.reviewLinks.size(), 2);
  ASSERT_TRUE(select("primary"));
  EXPECT_EQ(app_->reviewTarget(issue).value("head").toString(), "abc");
  EXPECT_EQ(app_->reviewDraft(issue, currentKey(), "thread").value("body").toString(), "First only");
  const auto drafts = app_->reviewDraftsForTarget(issue, currentKey());
  ASSERT_EQ(drafts.size(), 1);
  EXPECT_EQ(drafts.first().toMap().value("body").toString(), "First only");
  EXPECT_FALSE(cfg().value("writeReviews").toBool());
  ASSERT_TRUE(select(second));
  EXPECT_EQ(app_->reviewTarget(issue).value("head").toString(), "other");
  EXPECT_EQ(app_->reviewDraft(issue, currentKey(), "thread").value("body").toString(), "Second only");
}

// Sync everything: GitLab answered before Jira. The review's card folds once
// the issue arrives, without waiting for GitLab's next pull.
TEST_F(TrackerWrites, Review_PulledBeforeItsIssue_FoldsWhenTheIssueArrives) {
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-7"), QStringLiteral("opened"))}, false);
  ASSERT_NE(task(QStringLiteral("gitlab-MR17")), nullptr);
  EXPECT_FALSE(task(QStringLiteral("gitlab-MR17"))->archived);

  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-7"))}, false);
  EXPECT_TRUE(task(QStringLiteral("gitlab-MR17"))->archived) << "the review is the issue's work, not a card of its own";
  const QVariantMap facts = app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-7"));
  EXPECT_EQ(facts.value(QStringLiteral("prNumber")).toInt(), 17);
  EXPECT_EQ(facts.value(QStringLiteral("prUrl")).toString(), QStringLiteral("https://gitlab.example.com/acme/app/-/merge_requests/17"));
}

// A merged MR names a ticket already done and archived here: it folds into
// that one too, rather than standing alone on the board.
TEST_F(TrackerWrites, Review_OfAnArchivedIssue_Folds) {
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-8"))}, false);
  app_->tasks()->setArchived(QStringLiteral("jira-HT-8"), true);
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-8"), QStringLiteral("merged"))}, false);
  EXPECT_EQ(task(QStringLiteral("gitlab-MR17")), nullptr) << "no card is made for it";
  EXPECT_EQ(app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-8")).value(QStringLiteral("prState")).toString(), QStringLiteral("merged"));
}

// The issue's "PR #n" is kept in memory only; a profile loaded again (a
// restart, a switch away and back) gets it back from the folded card instead
// of showing the issue without its MR until GitLab's next pull.
TEST_F(TrackerWrites, Review_FoldedBefore_ComesBackWhenTheProfileLoads) {
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-9"), QStringLiteral("opened"))}, false);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-9"))}, false);
  ASSERT_TRUE(task(QStringLiteral("gitlab-MR17"))->archived);

  const QString home = app_->activeProfileId();
  const QString away = app_->createProfile(QStringLiteral("away"));
  app_->setActiveProfileId(away);
  app_->setActiveProfileId(home);
  ASSERT_NE(task(QStringLiteral("jira-HT-9")), nullptr);
  EXPECT_EQ(app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-9")).value(QStringLiteral("prNumber")).toInt(), 17);
  EXPECT_EQ(app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-9")).value(QStringLiteral("prState")).toString(), QStringLiteral("opened"));
}

// Settings → GitLab → "Fold a request into its Jira ticket", off: the
// request is a card of its own, and the issue shows no "PR #n" (0.9.4).
TEST_F(TrackerWrites, Review_FoldingOff_KeepsItsOwnCard) {
  app_->setCoachMarksEnabled(true);
  app_->forgetCoachMarks();
  writeConfig(QStringLiteral("gitlab"), QJsonObject{{QStringLiteral("reviewFold"), false}});
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-10"))}, false);
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-10"), QStringLiteral("opened"))}, false);
  ASSERT_NE(task(QStringLiteral("gitlab-MR17")), nullptr);
  EXPECT_FALSE(task(QStringLiteral("gitlab-MR17"))->archived);
  EXPECT_EQ(app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-10")).value(QStringLiteral("prNumber")).toInt(), 0);
  EXPECT_TRUE(app_->coachMark().isEmpty()) << "nothing folded, nothing to tell";
}

// Turned off after the fact, the folded card comes back and the issue loses
// its "PR #n"; on again, it folds again. A card the user archived by hand
// stays archived.
TEST_F(TrackerWrites, Review_FoldingTurnedOff_BringsTheFoldedCardBack) {
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-11"), QStringLiteral("opened"))}, false);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-11"))}, false);
  ASSERT_TRUE(task(QStringLiteral("gitlab-MR17"))->archived);

  app_->setReviewFold(QStringLiteral("gitlab"), false);
  EXPECT_FALSE(app_->reviewFoldOn(QStringLiteral("gitlab")));
  EXPECT_FALSE(task(QStringLiteral("gitlab-MR17"))->archived) << "the folded card is back on the board";
  EXPECT_FALSE(task(QStringLiteral("gitlab-MR17"))->externalMeta.details.contains(QStringLiteral("foldedInto")));
  EXPECT_EQ(app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-11")).value(QStringLiteral("prNumber")).toInt(), 0);

  app_->setReviewFold(QStringLiteral("gitlab"), true);
  EXPECT_TRUE(task(QStringLiteral("gitlab-MR17"))->archived);
  EXPECT_EQ(app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-11")).value(QStringLiteral("prNumber")).toInt(), 17);
}

// The coach mark is offered once, on the first live issue a review folds
// into, and never again once read.
TEST_F(TrackerWrites, Review_FoldHint_IsOfferedOnce) {
  app_->setCoachMarksEnabled(true);
  app_->forgetCoachMarks();
  QSignalSpy changed(app_.get(), &AppController::coachMarkChanged);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-12"))}, false);
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-12"), QStringLiteral("opened"))}, false);
  const QVariantMap hint = app_->coachMark();
  EXPECT_EQ(hint.value(QStringLiteral("taskId")).toString(), QStringLiteral("jira-HT-12"));
  EXPECT_EQ(hint.value(QStringLiteral("issueKey")).toString(), QStringLiteral("HT-12"));
  EXPECT_EQ(hint.value(QStringLiteral("provider")).toString(), QStringLiteral("gitlab"));
  EXPECT_EQ(hint.value(QStringLiteral("mr")).toString(), QStringLiteral("!17"));
  EXPECT_EQ(changed.count(), 1);

  app_->dismissCoachMark(QStringLiteral("reviewFold"));
  EXPECT_TRUE(app_->coachMark().isEmpty());
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-12"))}, false);
  app_->mergeExternalTasks(
      QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {reviewFor(QStringLiteral("HT-12"), QStringLiteral("opened"))}, false);
  EXPECT_TRUE(app_->coachMark().isEmpty()) << "read once, never again";
}

// ── Coach marks on tracker cards ──

// A tracker card moved with writing off says so once, on that card: the
// tracker's own status, and nothing sent. With writing on there is nothing
// to explain.
// ── Dogfood 2026-10-21: the CI a Jira card shows is its open MR's, now ──

namespace {

// Another request naming the same issue: !16, already merged.
ExternalTask mergedReviewFor(const QString& key) {
  ExternalTask e = reviewFor(key, QStringLiteral("merged"));
  e.externalId = QStringLiteral("!16");
  e.url = QStringLiteral("https://gitlab.example.com/acme/app/-/merge_requests/16");
  e.details.insert(QStringLiteral("pipeline"), QStringLiteral("success"));
  return e;
}

}  // namespace

// The owner's card showed one green dot: the folded MR's CI with no merge
// dot beside it, and the MR folded was the first one met. An open one wins
// whatever the order (GitLab says "opened", which the old test for "open"
// never matched), and the card has both dots.
TEST_F(TrackerWrites, Review_TheOpenMrIsFolded_WhicheverComesFirst_WithBothDots) {
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-30"))}, false);
  ExternalTask open = reviewFor(QStringLiteral("HT-30"), QStringLiteral("opened"));
  open.details.insert(QStringLiteral("pipeline"), QStringLiteral("failed"));
  open.details.insert(QStringLiteral("mergeStatus"), QStringLiteral("not_approved"));
  const ExternalTask merged = mergedReviewFor(QStringLiteral("HT-30"));
  for(const auto& batch : {QVector<ExternalTask>{merged, open}, QVector<ExternalTask>{open, merged}}) {
    app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), batch, false);
    const QVariantMap facts = app_->tasks()->gitFactsFor(QStringLiteral("jira-HT-30"));
    EXPECT_EQ(facts.value(QStringLiteral("prNumber")).toInt(), 17);
    const QVariantMap mr = app_->mrOf(app_->taskById(QStringLiteral("jira-HT-30")));
    EXPECT_EQ(mr.value(QStringLiteral("ci")).toString(), QStringLiteral("failed")) << "the open MR's CI, not the merged one's green";
    EXPECT_EQ(mr.value(QStringLiteral("merge")).toString(), QStringLiteral("waiting")) << "the right dot is there too";
    EXPECT_EQ(mr.value(QStringLiteral("ref")).toString(), QStringLiteral("!17"));
  }
}

TEST_F(TrackerWrites, ASharedKeyNeedsTheRightJiraOriginAndContextEvenWhenTheBranchNamesIt) {
  const auto key = QStringLiteral("HT-77");
  auto first = jiraIssue(key);
  first.url = QStringLiteral("https://jira.invalid/corp/browse/HT-77");
  auto second = first;
  second.url = QStringLiteral("https://jira.invalid/other/browse/HT-77");
  const auto pull = [&](const ExternalTask& review) {
    app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {review}, true);
  };
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {first}, false);
  auto review = reviewFor(key, QStringLiteral("opened"));
  review.details.insert(QStringLiteral("sourceBranch"), QStringLiteral("fix/ht-77-report"));
  pull(review);
  const auto jira = QStringLiteral("jira-HT-77");
  EXPECT_EQ(app_->reviewTarget(jira).value(QStringLiteral("url")).toString(), review.url);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {first, second}, false);
  EXPECT_TRUE(app_->reviewTarget(jira).isEmpty());
  pull(review);
  ASSERT_NE(task(QStringLiteral("gitlab-MR17")), nullptr);
  EXPECT_FALSE(task(QStringLiteral("gitlab-MR17"))->archived);
  review.body = QStringLiteral("Closes https://elsewhere.invalid/corp/browse/HT-77");
  pull(review);
  EXPECT_TRUE(app_->reviewTarget(jira).isEmpty());
  review.body = QStringLiteral("[ticket](https://JIRA.invalid:443/other/browse/HT-77?focusedCommentId=5#comment-5)");
  pull(review);
  EXPECT_TRUE(app_->reviewTarget(jira).isEmpty());
  EXPECT_EQ(app_->reviewTarget(jira + QStringLiteral("-2")).value(QStringLiteral("url")).toString(), review.url);
}

TEST_F(TrackerWrites, ASharedKeyInTwoJiraConnectionsStillNeedsTheOriginFromTheReview) {
  const auto& server = FakeHttpServer{};
  const auto jira = QStringLiteral("jira");
  app_->setIntegrationSecret(jira, "token", "first-pat");
  writeConfig(jira, {{"connected", true}, {"profileId", app_->activeProfileId()}, {"baseUrl", server.base() + "/corp"}});
  auto ticket = jiraIssue("HT-77");
  ticket.url = server.base() + "/corp/browse/HT-77";
  app_->mergeExternalTasks(jira, "jira-", {ticket}, true);
  const auto first = QStringLiteral("jira-HT-77");
  auto review = reviewFor("HT-77", "opened");
  review.details.insert("sourceBranch", "fix/ht-77-report");
  const auto pull = [&] {
    app_->mergeExternalTasks("gitlab", "gitlab-", {review}, true);
  };
  pull();
  EXPECT_EQ(app_->reviewTarget(first).value("url").toString(), review.url);
  const auto add = app_->trackerConnectionChange(jira, "add", "Consulting");
  ASSERT_TRUE(app_->changeTrackerConnection(jira, "add", "Consulting", add.value("key").toString()));
  auto cfg = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object().value("integrations").toObject().value(jira).toObject();
  cfg.insert("baseUrl", server.base() + "/other");
  writeConfig(jira, cfg);
  ticket.url = server.base() + "/other/browse/HT-77";
  app_->mergeExternalTasks(jira, "jira-", {ticket}, true);
  const auto second = QStringLiteral("jira-HT-77-2");
  ASSERT_NE(task(second), nullptr);
  pull();
  EXPECT_TRUE(app_->reviewTarget(first).isEmpty());
  EXPECT_TRUE(app_->reviewTarget(second).isEmpty());
  ASSERT_NE(task("gitlab-MR17"), nullptr);
  EXPECT_FALSE(task("gitlab-MR17")->archived);
  review.body = "Related: " + server.base() + "/corp/browse/HT-77";
  pull();
  EXPECT_TRUE(app_->reviewTarget(first).isEmpty());
  EXPECT_TRUE(app_->reviewTarget(second).isEmpty());
  review.body = "Related: " + ticket.url;
  pull();
  EXPECT_TRUE(app_->reviewTarget(first).isEmpty());
  EXPECT_EQ(app_->reviewTarget(second).value("url").toString(), review.url);
}

TEST_F(TrackerWrites, SeveralReviewsOnOneJiraTicketSurviveProfileChangesAndNeverOverwriteLocalEdits) {
  const auto key = QStringLiteral("HT-78");
  const auto jira = QStringLiteral("jira-HT-78");
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(key)}, false);
  auto first = reviewFor(key, QStringLiteral("opened"));
  auto second = first;
  second.project = QStringLiteral("acme/jobs");
  second.url = QStringLiteral("https://gitlab.example.com/acme/jobs/-/merge_requests/17");
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {first, second}, true);
  ASSERT_EQ(task(jira)->local.reviewLinks.size(), 2);
  const auto profile = app_->activeProfileId();
  ASSERT_FALSE(app_->createProfile(QStringLiteral("other")).isEmpty());
  app_->setActiveProfileId(profile);
  ASSERT_EQ(task(jira)->local.reviewLinks.size(), 2);
  EXPECT_FALSE(app_->reviewTarget(jira).isEmpty());
  app_->setTaskLocalNotes(jira, QStringLiteral("my note"));
  first.title = key + QStringLiteral(" updated");
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {first}, false);
  EXPECT_EQ(task(jira)->local.reviewLinks.size(), 2) << "partial response";
  EXPECT_EQ(task(jira)->local.reviewLinks.value(first.url).toObject().value(QStringLiteral("title")).toString(), first.title);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(key)}, true);
  EXPECT_EQ(task(jira)->local.reviewLinks.size(), 2);
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {second}, true);
  EXPECT_EQ(task(jira)->local.reviewLinks.size(), 1);
  EXPECT_EQ(app_->reviewTarget(jira).value(QStringLiteral("url")).toString(), second.url);
  EXPECT_EQ(task(jira)->local.notes, QStringLiteral("my note"));
}

TEST_F(TrackerWrites, ADetachedReplyCanBeRecoveredLocallyWithoutBecomingADraftOnTheOtherProject) {
  const auto profile = app_->activeProfileId();
  const auto jira = QStringLiteral("jira-HT-78");
  app_->mergeExternalTasks("jira", "jira-", {jiraIssue("HT-78")}, false);
  auto first = reviewFor("HT-78", "opened");
  first.details.insert("headSha", "abc");
  auto second = first;
  second.project = "acme/jobs";
  second.url = "https://gitlab.example.com/acme/jobs/-/merge_requests/17";
  const auto pull = [&](const QVector<ExternalTask>& reviews) {
    app_->mergeExternalTasks("gitlab", "gitlab-", reviews, true);
  };
  const auto key = [&] {
    return app_->reviewTarget(jira).value("key").toString();
  };
  const auto drafts = [&] {
    return app_->reviewDraftsForTarget(jira, key());
  };
  pull({first});
  const auto original = key();
  ASSERT_FALSE(original.isEmpty());
  app_->saveReviewDraft(jira, original, "d1", "abc", "A only");
  pull({second});
  ASSERT_EQ(app_->reviewTarget(jira).value("url").toString(), second.url);
  EXPECT_FALSE(app_->reviewTarget(jira).value("canComment").toBool());
  EXPECT_TRUE(app_->reviewDraftsForTarget(jira, original).isEmpty());
  EXPECT_TRUE(app_->reviewDraft(jira, key(), "d1").isEmpty());
  ASSERT_EQ(drafts().size(), 1);
  const auto saved = drafts().first().toMap();
  const auto stale = saved.value("localKey").toString();
  ASSERT_FALSE(stale.isEmpty());
  EXPECT_EQ(saved.value("url").toString(), first.url);
  EXPECT_EQ(saved.value("body").toString(), "A only");
  app_->saveReviewDraft(jira, stale, "d1", "abc", "not an editor");
  app_->saveReviewDraft(jira, key(), "d1", "abc", "B only");
  EXPECT_EQ(drafts().size(), 2);
  ASSERT_FALSE(app_->createProfile("away").isEmpty());
  EXPECT_TRUE(drafts().isEmpty());
  app_->setActiveProfileId(profile);
  app_->saveReviewDraft(jira, stale, "d1", {}, {});
  ASSERT_EQ(drafts().size(), 2);
  EXPECT_EQ(app_->reviewDraft(jira, key(), "d1").value("body").toString(), "B only");
  pull({first});
  EXPECT_EQ(app_->reviewDraft(jira, key(), "d1").value("body").toString(), "A only");
  app_->saveReviewDraft(jira, key(), "d1", {}, {});
  pull({});
  ASSERT_EQ(drafts().size(), 1);
  EXPECT_FALSE(app_->reviewTarget(jira).value("connected").toBool());
  EXPECT_TRUE(app_->reviewDraft(jira, key(), "d1").isEmpty());
  const auto local = drafts().first().toMap();
  EXPECT_EQ(local.value("url").toString(), second.url);
  EXPECT_EQ(local.value("body").toString(), "B only");
  app_->saveReviewDraft(jira, local.value("localKey").toString(), "d1", {}, {});
  EXPECT_TRUE(app_->reviewTarget(jira).isEmpty());
  EXPECT_TRUE(task(jira)->local.reviewDrafts.isEmpty());
}

TEST_F(TrackerWrites, DesktopCiClickOpensTheFailedFoldAcrossProfilesAndCannotFollowANewerAttempt) {
  const auto profile = app_->activeProfileId();
  const auto key = QStringLiteral("HT-78");
  const auto jira = QStringLiteral("jira-HT-78");
  app_->mergeExternalTasks("jira", "jira-", {jiraIssue(key)}, false);
  auto first = reviewFor(key, "opened");
  first.details.insert("headSha", "aaa");
  first.details.insert("ciHead", "aaa");
  first.details.insert("ciRef", "43");
  first.details.insert("mine", true);
  first.details.insert("roles", QJsonArray{"author"});
  first.details.insert("pipeline", "success");
  auto second = first;
  second.project = "acme/jobs";
  second.url = "https://gitlab.example.com/acme/jobs/-/merge_requests/17";
  second.details.insert("headSha", "bbb");
  second.details.insert("ciHead", "bbb");
  second.details.insert("ciRef", "44");
  second.details.insert("pipeline", "running");
  const auto pull = [&] {
    app_->mergeExternalTasks("gitlab", "gitlab-", {first, second}, true);
  };
  pull();
  QString firstId;
  const auto rows = app_->inboxReviews().value("rows").toList();
  for(const auto& item : rows) {
    if(item.toMap().value("url").toString() == first.url) {
      firstId = item.toMap().value("id").toString();
    }
  }
  ASSERT_FALSE(firstId.isEmpty());
  ASSERT_FALSE(app_->openInboxReview(firstId, "ci").isEmpty());
  EXPECT_TRUE(app_->reviewTarget(jira).value("multipleLinks").toBool());
  const auto& messages = QSignalSpy(app_.get(), &AppController::notification);
  QSignalSpy clicked(app_.get(), &AppController::ciInboxRequested);
  const auto& wrong = QSignalSpy(app_.get(), &AppController::openTaskRequested);
  second.details.insert("pipeline", "failed");
  pull();
  ASSERT_EQ(app_->reviewTarget(jira).value("url").toString(), first.url);
  QString route;
  for(const auto& message : messages) {
    if(message.at(2).toString() == "ci") {
      route = message.at(3).toString();
    }
  }
  ASSERT_FALSE(route.isEmpty());
  ASSERT_FALSE(app_->createProfile("away").isEmpty());
  app_->reminderAction(route, "open");
  ASSERT_EQ(clicked.count(), 1);
  EXPECT_EQ(wrong.count(), 0);
  const auto target = clicked.takeFirst();
  EXPECT_EQ(target.at(0).toString(), profile);
  const auto open = [&] {
    return app_->inboxAction(target.at(1).toString(), target.at(2).toString(), "ciNotification");
  };
  EXPECT_TRUE(open().isEmpty());
  app_->setActiveProfileId(profile);
  const auto item = open();
  EXPECT_EQ(item.value("taskId").toString(), jira);
  EXPECT_EQ(item.value("url").toString(), second.url);
  EXPECT_EQ(app_->reviewTarget(jira).value("url").toString(), second.url);
  EXPECT_EQ(app_->ciOf(jira).value("pipeline").toString(), "44");
  EXPECT_EQ(app_->ciOf(jira).value("state").toString(), "failed");
  second.details.insert("ciRef", "45");
  second.details.insert("pipeline", "running");
  pull();
  EXPECT_TRUE(open().isEmpty());
  app_->reminderAction(route, "open");
  EXPECT_EQ(clicked.count(), 0);
  second.details.insert("pipeline", "failed");
  pull();
  EXPECT_TRUE(open().isEmpty());
  app_->reminderAction(route, "open");
  EXPECT_EQ(clicked.count(), 0);
}

TEST_F(TrackerWrites, InboxReviewOpensTheExactFoldedRequestAndRejectsAnOldRevisionOrWorkspace) {
  const auto key = QStringLiteral("HT-79");
  const auto jira = QStringLiteral("jira-HT-79");
  const auto profile = app_->activeProfileId();
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(key)}, false);
  auto first = reviewFor(key, QStringLiteral("opened"));
  first.details.insert(QStringLiteral("headSha"), QStringLiteral("aaa"));
  first.details.insert(QStringLiteral("roles"), QJsonArray{QStringLiteral("author"), QStringLiteral("assignee")});
  auto second = first;
  second.project = QStringLiteral("acme/jobs");
  second.url = QStringLiteral("https://gitlab.example.com/acme/jobs/-/merge_requests/17");
  second.details.insert(QStringLiteral("roles"), QJsonArray{QStringLiteral("reviewer")});
  second.details.insert(QStringLiteral("mine"), false);
  second.details.insert(QStringLiteral("pipeline"), QStringLiteral("success"));
  second.details.insert(QStringLiteral("ciHead"), QStringLiteral("bbb"));
  const auto pull = [&] {
    app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {first, second, mergedReviewFor(key)}, true);
  };
  pull();
  const auto inbox = app_->inboxReviews();
  const int unread = app_->inboxUnread();
  EXPECT_EQ(inbox.value(QStringLiteral("profile")).toString(), profile);
  const auto rows = inbox.value(QStringLiteral("rows")).toList();
  ASSERT_EQ(rows.size(), 2);
  EXPECT_EQ(rows.first().toMap().value(QStringLiteral("roles")).toStringList().size(), 2);
  const auto selected = rows.last().toMap();
  ASSERT_EQ(selected.value(QStringLiteral("url")).toString(), second.url);
  EXPECT_EQ(selected.value(QStringLiteral("state")).toString(), QStringLiteral("unknown"));
  const auto id = selected.value(QStringLiteral("id")).toString();
  const auto open = [&] {
    return app_->openInboxReview(id, QStringLiteral("ci"));
  };
  EXPECT_EQ(open().value(QStringLiteral("taskId")).toString(), jira);
  pull();
  EXPECT_EQ(app_->reviewTarget(jira).value(QStringLiteral("url")).toString(), second.url);
  ASSERT_FALSE(app_->createProfile(QStringLiteral("other")).isEmpty());
  EXPECT_TRUE(open().isEmpty());
  EXPECT_TRUE(app_->inboxReviews().value(QStringLiteral("rows")).toList().isEmpty());
  app_->setActiveProfileId(profile);
  EXPECT_FALSE(open().isEmpty());
  second.details.insert(QStringLiteral("headSha"), QStringLiteral("ccc"));
  pull();
  EXPECT_TRUE(open().isEmpty());
  EXPECT_EQ(app_->inboxUnread(), unread) << "browsing a review does not manufacture unread events";
}

// A pull that did not read the MR's CI this time, after a push: the run it
// read last is about the commit before, and is not shown as green.
TEST_F(TrackerWrites, Review_ARunAboutThePushBeforeIsNotGreen) {
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-31"))}, false);
  ExternalTask open = reviewFor(QStringLiteral("HT-31"), QStringLiteral("opened"));
  open.details.insert(QStringLiteral("mergeStatus"), QStringLiteral("mergeable"));
  open.details.insert(QStringLiteral("headSha"), QStringLiteral("aaa"));
  ExternalTask read = open;
  read.details.insert(QStringLiteral("pipeline"), QStringLiteral("success"));
  read.details.insert(QStringLiteral("ciHead"), QStringLiteral("aaa"));
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {read}, false);
  QVariantMap mr = app_->mrOf(app_->taskById(QStringLiteral("jira-HT-31")));
  EXPECT_EQ(mr.value(QStringLiteral("ci")).toString(), QStringLiteral("passed"));
  EXPECT_EQ(mr.value(QStringLiteral("merge")).toString(), QStringLiteral("ready"));

  ExternalTask pushed = open;
  pushed.details.insert(QStringLiteral("headSha"), QStringLiteral("bbb"));
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {pushed}, false);
  mr = app_->mrOf(app_->taskById(QStringLiteral("jira-HT-31")));
  EXPECT_EQ(mr.value(QStringLiteral("ci")).toString(), QStringLiteral("unknown"));
  EXPECT_EQ(mr.value(QStringLiteral("merge")).toString(), QStringLiteral("waiting")) << "never ready on an old pass";
}

// The same with the MR's own card folded (it came before its issue): the
// card keeps the last run read, and the head moves on beside it.
TEST_F(TrackerWrites, Review_AFoldedCardsOldRunIsNotGreenEither) {
  ExternalTask read = reviewFor(QStringLiteral("HT-32"), QStringLiteral("opened"));
  read.details.insert(QStringLiteral("headSha"), QStringLiteral("aaa"));
  read.details.insert(QStringLiteral("pipeline"), QStringLiteral("success"));
  read.details.insert(QStringLiteral("ciHead"), QStringLiteral("aaa"));
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {read}, false);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-32"))}, false);
  ASSERT_TRUE(task(QStringLiteral("gitlab-MR17"))->archived);
  EXPECT_EQ(app_->mrOf(app_->taskById(QStringLiteral("jira-HT-32"))).value(QStringLiteral("ci")).toString(), QStringLiteral("passed"));

  ExternalTask pushed = reviewFor(QStringLiteral("HT-32"), QStringLiteral("opened"));
  pushed.details.insert(QStringLiteral("headSha"), QStringLiteral("bbb"));
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {pushed}, false);
  EXPECT_EQ(app_->mrOf(app_->taskById(QStringLiteral("jira-HT-32"))).value(QStringLiteral("ci")).toString(), QStringLiteral("unknown"));
  EXPECT_EQ(app_->ciOf(QStringLiteral("jira-HT-32")).value(QStringLiteral("state")).toString(), QStringLiteral("unknown"));
}

// The whole way, against a fake GitLab: the pipeline of the MR's head goes
// from running to failed, and the Jira card says failed after the next
// normal sync. One read of the MR per pull, as before: nothing new is asked.
TEST_F(TrackerWrites, Review_CiOfTheFoldedMr_FollowsTheNextSync) {
  FakeHttpServer server;
  connectTracker(trackerFor(QStringLiteral("gitlab")), server, /*writes=*/false);
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-40"))}, false);
  server.route("GET /api/v4/user", {200, R"({"username":"me"})", {}});
  server.route("GET /api/v4/projects/42/merge_requests",
               {200,
                R"([{"iid":17,"title":"HT-40 login","state":"opened","sha":"aaa","source_branch":"ht-40-login",
                     "web_url":"https://gitlab.example.com/acme/app/-/merge_requests/17","references":{"full":"acme/app!17"},
                     "author":{"username":"me"},"assignees":[{"username":"me"}],"detailed_merge_status":"not_approved"}])",
                {}});
  const QByteArray mrKey = "GET /api/v4/projects/acme%2Fapp/merge_requests/17";
  const auto mrWith = [](const char* status) {
    return QByteArray(R"({"iid":17,"state":"opened","sha":"aaa","head_pipeline":{"id":5,"status":")") + status +
           R"(","sha":"aaa","web_url":"https://gitlab.example.com/acme/app/-/pipelines/5","updated_at":"2026-10-21T10:00:00Z"}})";
  };
  server.routeSequence(mrKey, {{200, mrWith("running"), {}}, {200, mrWith("failed"), {}}});

  const auto ci = [this]() {
    return app_->mrOf(app_->taskById(QStringLiteral("jira-HT-40"))).value(QStringLiteral("ci")).toString();
  };
  app_->syncProvider(QStringLiteral("gitlab"));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return ci() == QLatin1String("running");
  })) << ci().toStdString();
  EXPECT_EQ(app_->mrOf(app_->taskById(QStringLiteral("jira-HT-40"))).value(QStringLiteral("merge")).toString(), QStringLiteral("waiting"));
  EXPECT_EQ(count(server, mrKey), 1);

  app_->syncProvider(QStringLiteral("gitlab"));
  ASSERT_TRUE(heap::testing::waitUntil([&]() {
    return ci() == QLatin1String("failed");
  })) << ci().toStdString();
  EXPECT_EQ(count(server, mrKey), 2) << "one read of the MR per pull, nothing more";
  settle();
  for(const auto& r : server.requests()) {
    EXPECT_EQ(r.method, QByteArray("GET")) << r.key().toStdString();
  }
}

TEST_F(TrackerWrites, CoachMark_TrackerMove_OfferedOnAMoveWithWritesOff) {
  app_->setCoachMarksEnabled(true);
  app_->forgetCoachMarks();
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("jira"));
  connectTracker(tr, server, /*writes=*/false);
  add(card(tr));
  app_->moveTaskTo(tr.cardId, QStringLiteral("prog"), QString());
  const QVariantMap mark = app_->coachMark();
  EXPECT_EQ(mark.value(QStringLiteral("id")).toString(), QStringLiteral("trackerMove"));
  EXPECT_EQ(mark.value(QStringLiteral("taskId")).toString(), tr.cardId);
  EXPECT_EQ(mark.value(QStringLiteral("provider")).toString(), QStringLiteral("jira"));
  EXPECT_EQ(mark.value(QStringLiteral("remoteStatus")).toString(), QStringLiteral("To Do"));
  settle();
  EXPECT_EQ(count(server, tr.writeKey), 0) << "the coach mark turned writing on";
  EXPECT_FALSE(app_->trackerWriteEnabled(QStringLiteral("jira")));

  app_->dismissCoachMark(QStringLiteral("trackerMove"));
  app_->moveTaskTo(tr.cardId, QStringLiteral("todo"), QString());
  EXPECT_TRUE(app_->coachMark().isEmpty()) << "read once, never again";
}

TEST_F(TrackerWrites, CoachMark_TrackerMove_NotOfferedWithWritesOn) {
  app_->setCoachMarksEnabled(true);
  app_->forgetCoachMarks();
  FakeHttpServer server;
  const Tracker tr = trackerFor(QStringLiteral("jira"));
  connectTracker(tr, server, /*writes=*/true);
  add(card(tr));
  app_->moveTaskTo(tr.cardId, QStringLiteral("prog"), QString());
  EXPECT_TRUE(app_->coachMark().isEmpty());
}

// A field changed on both sides: the first such card gets the coach mark,
// and the local value stays.
TEST_F(TrackerWrites, CoachMark_Conflict_OfferedOnTheFirstConflictedCard) {
  app_->setCoachMarksEnabled(true);
  app_->forgetCoachMarks();
  ExternalTask e = jiraIssue(QStringLiteral("HT-20"));
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {e}, false);
  ASSERT_NE(task(QStringLiteral("jira-HT-20")), nullptr);
  EXPECT_TRUE(app_->coachMark().isEmpty()) << "a plain pull has nothing to explain";
  edit(QStringLiteral("jira-HT-20"), [](Task& t) {
    t.title = QStringLiteral("mine");
  });
  e.title = QStringLiteral("theirs");
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {e}, false);
  EXPECT_EQ(task(QStringLiteral("jira-HT-20"))->title, QStringLiteral("mine"));
  const QVariantMap mark = app_->coachMark();
  EXPECT_EQ(mark.value(QStringLiteral("id")).toString(), QStringLiteral("conflict"));
  EXPECT_EQ(mark.value(QStringLiteral("taskId")).toString(), QStringLiteral("jira-HT-20"));
  EXPECT_EQ(mark.value(QStringLiteral("field")).toString(), QStringLiteral("title"));
  EXPECT_EQ(mark.value(QStringLiteral("tracker")).toString(), QStringLiteral("Jira"));
}

// ── APP-255: the Jira sprint, read-only ──

TEST_F(TrackerWrites, SprintNamesAndDatesDoNotMergeBoardsOrInstallations) {
  const QDate today = QDate::currentDate();
  const auto jira = [&](int n, QString site, const QString& sprint) {
    Task t;
    t.id = QStringLiteral("PLAN-%1").arg(n);
    t.externalId = t.title = t.id;
    t.externalProvider = QStringLiteral("jira");
    t.externalUrl = site + QStringLiteral("/browse/") + t.id;
    t.status = QStringLiteral("todo");
    t.externalMeta.details["sprint"] = QJsonObject{{QStringLiteral("id"), sprint},
                                                   {QStringLiteral("name"), QStringLiteral("Sprint 18")},
                                                   {QStringLiteral("state"), QStringLiteral("active")},
                                                   {QStringLiteral("end"), today.toString(Qt::ISODate)}};
    return t;
  };
  const QString a = QStringLiteral("https://desk.example.test/team-a");
  const QString b = QStringLiteral("https://desk.example.test/team-b");
  app_->tasks()->reset({jira(1, a, "641"), jira(2, a, "641"), jira(3, a, "991"), jira(4, b, "641"), jira(5, a, {}), jira(6, b, {})});
  const auto marks = app_->sprintMarkers(today, today);
  ASSERT_EQ(marks.size(), 5);
  QSet<QString> keys;
  int total = 0;
  for(const auto& item : marks) {
    const auto marker = item.toMap();
    const auto key = marker.value("key").toString();
    ASSERT_TRUE(!key.isEmpty() && !keys.contains(key));
    keys.insert(key);
    EXPECT_TRUE(marker.value("disambiguate").toBool());
    const auto scope = QVariantMap{{"type", "taskPicker"}, {"sprintKey", key}};
    const auto page = app_->widgetTaskPage(scope, 0, 10);
    const auto count = page.value("total").toInt();
    EXPECT_EQ(count, marker.value("tasks").toInt());
    for(const auto& row : page.value("rows").toList()) {
      const auto task = app_->taskById(row.toMap().value("id").toString());
      EXPECT_EQ(task.value("trackerSite").toString(), marker.value("site").toString());
    }
    total += count;
  }
  EXPECT_EQ(total, 6);
  EXPECT_EQ(app_->compileSearch(QStringLiteral("sprint:current")).value("ids").toStringList().size(), 6);
}

TEST_F(TrackerWrites, Sprint_MarkersLabelAndSearch) {
  const QDate today = QDate::currentDate();
  const auto jira = [&](const QString& key, const QString& sprint, const QString& state, int endsIn) {
    ExternalTask e;
    e.providerId = QStringLiteral("jira");
    e.externalId = key;
    e.url = QStringLiteral("https://jira.example.com/browse/") + key;
    e.title = key;
    e.status = QStringLiteral("To Do");
    e.project = QStringLiteral("HT");
    if(!sprint.isEmpty()) {
      e.details.insert(QStringLiteral("sprint"),
                       QJsonObject{{QStringLiteral("name"), sprint},
                                   {QStringLiteral("state"), state},
                                   {QStringLiteral("end"), today.addDays(endsIn).toString(Qt::ISODate)}});
    }
    return e;
  };
  app_->mergeExternalTasks(QStringLiteral("jira"),
                           QString(),
                           {jira(QStringLiteral("HT-1"), QStringLiteral("S 14"), QStringLiteral("active"), 3),
                            jira(QStringLiteral("HT-2"), QStringLiteral("S 14"), QStringLiteral("active"), 3),
                            jira(QStringLiteral("HT-3"), QStringLiteral("S 15"), QStringLiteral("future"), 17),
                            jira(QStringLiteral("HT-4"), QString(), QString(), 0)},
                           false);
  const QVariantList week = app_->sprintMarkers(today, today.addDays(6));
  ASSERT_EQ(week.size(), 1);
  EXPECT_EQ(week.at(0).toMap().value(QStringLiteral("name")).toString(), QStringLiteral("S 14"));
  EXPECT_EQ(week.at(0).toMap().value(QStringLiteral("endDay")).toInt(), 3);
  EXPECT_EQ(week.at(0).toMap().value(QStringLiteral("tasks")).toInt(), 2);
  EXPECT_EQ(app_->sprintMarkers(today, today.addDays(30)).size(), 2);
  EXPECT_EQ(app_->sprintLabel(), QStringLiteral("S 14"));
  EXPECT_EQ(app_->currentSprint().value(QStringLiteral("daysLeft")).toInt(), 3);

  const QStringList current = app_->compileSearch(QStringLiteral("sprint:current")).value(QStringLiteral("ids")).toStringList();
  EXPECT_EQ(current, (QStringList{QStringLiteral("HT-1"), QStringLiteral("HT-2")}));
  const QStringList none = app_->compileSearch(QStringLiteral("sprint:none")).value(QStringLiteral("ids")).toStringList();
  EXPECT_EQ(none, QStringList{QStringLiteral("HT-4")});
  const QStringList named = app_->compileSearch(QStringLiteral("sprint:15")).value(QStringLiteral("ids")).toStringList();
  EXPECT_EQ(named, QStringList{QStringLiteral("HT-3")});
}

TEST(TrackerWritesPure, JiraJqlForOneIssue) {
  using heap::integrations::jiraJqlForIssue;
  EXPECT_EQ(jiraJqlForIssue(QStringLiteral("HT-5"), QString()), QStringLiteral(R"(key = "HT-5" AND (assignee = currentUser()))"));
  EXPECT_EQ(jiraJqlForIssue(QStringLiteral("HT-5"), QStringLiteral("project = HT and status != Done order by rank")),
            QStringLiteral(R"(key = "HT-5" AND (project = HT and status != Done))"));
  EXPECT_EQ(jiraJqlForIssue(QStringLiteral("HT-5"), QStringLiteral("ORDER BY created DESC")), QStringLiteral(R"(key = "HT-5")"));
}

// ── dogfood 2026-10-22: one reading of CI everywhere ──

// An MR first pulled after its Jira issue was here never gets a card of its
// own. Its CI was on the card's dot (mrOf) but ciOf found no card and the
// document had no CI block, no link and no jobs.
TEST_F(TrackerWrites, Ci_OfAFoldedMrWithNoCardOfItsOwn) {
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-40"))}, false);
  ExternalTask open = reviewFor(QStringLiteral("HT-40"), QStringLiteral("opened"));
  open.details.insert(QStringLiteral("pipeline"), QStringLiteral("failed"));
  open.details.insert(QStringLiteral("ciRef"), QStringLiteral("88412"));
  open.details.insert(QStringLiteral("ciSha"), QStringLiteral("a1f3c9e0123"));
  open.details.insert(QStringLiteral("headSha"), QStringLiteral("a1f3c9e0123"));
  open.details.insert(QStringLiteral("ciHead"), QStringLiteral("a1f3c9e0123"));
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {open}, false);
  ASSERT_EQ(task(QStringLiteral("gitlab-MR17")), nullptr) << "folded straight in: no card";

  const QString id = QStringLiteral("jira-HT-40");
  const QVariantMap ci = app_->ciOf(id);
  EXPECT_EQ(ci.value(QStringLiteral("state")).toString(), QStringLiteral("failed"));
  EXPECT_EQ(app_->mrOf(app_->taskById(id)).value(QStringLiteral("ci")).toString(), QStringLiteral("failed")) << "the dot agrees";
  EXPECT_TRUE(ci.value(QStringLiteral("hasRef")).toBool()) << "its jobs can be read";
  EXPECT_EQ(ci.value(QStringLiteral("pipeline")).toString(), QStringLiteral("88412"));
  EXPECT_EQ(ci.value(QStringLiteral("sha")).toString(), QStringLiteral("a1f3c9e"));
  EXPECT_EQ(ci.value(QStringLiteral("ref")).toString(), QStringLiteral("!17"));
  // GitLab gave no web_url: the MR's own pipelines tab.
  EXPECT_EQ(ci.value(QStringLiteral("url")).toString(),
            QStringLiteral("https://gitlab.example.com/acme/app/-/merge_requests/17/pipelines"));
  EXPECT_EQ(ci.value(QStringLiteral("project")).toString(), QStringLiteral("acme/app"));

  // The jobs are asked of the same request: not "no pipeline" (no GitLab is
  // connected in the test, so it ends there).
  QString error;
  int answers = 0;
  QObject::connect(app_.get(), &AppController::ciJobsLoaded, app_.get(), [&](const QString& taskId, const QVariantList&, const QString& e) {
    if(taskId == id) {
      error = e;
      ++answers;
    }
  });
  app_->fetchCiJobs(id);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return answers == 1;
  }));
  EXPECT_NE(error, app_->tr_("ci.noRun"));
  EXPECT_EQ(error, app_->tr_("provider.failure.connection"));
  EXPECT_FALSE(error.isEmpty());
  // A failed read is not asked again at once: answered from memory.
  app_->fetchCiJobs(id);
  EXPECT_EQ(answers, 2) << "answered at once, nothing asked";
}

TEST_F(TrackerWrites, ACollapsedReviewFileIsASeparateReadScopedToItsConnectionHeadAndRequest) {
  FakeHttpServer server;
  app_->setIntegrationSecret("gitlab", "token", "tok");
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}});
  const auto id = QStringLiteral("gitlab-MR17");
  auto review = mergeRequest("MR opened", "opened");
  review.url = server.base() + "/acme/app/-/merge_requests/17";
  review.details.insert("headSha", "abc");
  const QByteArray mr = "GET /api/v4/projects/acme%2Fapp/merge_requests/17";
  QJsonObject metadata{{"iid", 17},
                       {"state", "opened"},
                       {"sha", "abc"},
                       {"target_branch", "main"},
                       {"web_url", review.url},
                       {"diff_refs", QJsonObject{{"head_sha", "abc"}, {"base_sha", "base"}, {"start_sha", "start"}}}};
  server.route(mr, {200, QJsonDocument(metadata).toJson(), {}});
  server.route(mr + "/discussions", {200, "[]", {}});
  server.route(mr + "/notes", {200, "[]", {}});
  server.route(mr + "/diffs", {200, R"([{"new_path":"new","old_path":"old","collapsed":true}])", {}});
  metadata["changes"] = QJsonArray{QJsonObject{{"new_path", "new"}, {"old_path", "old"}, {"diff", "@@ -7 +7 @@\n-old\n+new\n"}}};
  server.route(mr + "/changes", {200, QJsonDocument(metadata).toJson(), {}});
  app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  const auto target = app_->reviewTarget(id);
  const auto key = target.value("key").toString();
  ASSERT_TRUE(target.value("connected").toBool());
  ASSERT_FALSE(target.value("canReview").toBool());
  ASSERT_FALSE(target.value("canComment").toBool());
  app_->saveReviewDraft(id, key, "thread", "abc", "local draft");
  QSignalSpy files(app_.get(), &AppController::reviewFileReady);
  const QSignalSpy pages(app_.get(), &AppController::reviewPageReady);
  QVariantMap request{{"requestId", "a"},
                      {"head", "abc"},
                      {"base", "base"},
                      {"start", "start"},
                      {"target", "main"},
                      {"path", "new"},
                      {"oldPath", "old"},
                      {"reason", "collapsed"},
                      {"patch", ""}};
  app_->fetchReviewPage(id, key, 1, request);
  request["requestId"] = "b";
  app_->fetchReviewPage(id, key, 1, request);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return files.size() == 2;
  }));
  const auto denied = files.takeFirst();
  EXPECT_EQ(denied.at(2).toString(), "b");
  EXPECT_TRUE(denied.at(3).toMap().isEmpty());
  EXPECT_FALSE(denied.at(4).toString().isEmpty());
  const auto read = files.takeFirst();
  EXPECT_EQ(read.at(0).toString(), id);
  EXPECT_EQ(read.at(1).toString(), key);
  EXPECT_EQ(read.at(2).toString(), "a");
  EXPECT_EQ(read.at(3).toMap().value("patch").toString(), "@@ -7 +7 @@\n-old\n+new\n");
  EXPECT_TRUE(read.at(4).toString().isEmpty()) << read.at(4).toString().toStdString();
  EXPECT_TRUE(pages.isEmpty());
  EXPECT_FALSE(app_->reviewTarget(id).value("reviewBusy").toBool());
  EXPECT_FALSE(app_->reviewTarget(id).value("canComment").toBool());
  EXPECT_FALSE(app_->reviewTarget(id).value("canReview").toBool());
  EXPECT_EQ(app_->reviewDraft(id, key, "thread").value("body").toString(), "local draft");
  request["requestId"] = "c";
  app_->fetchReviewPage(id, "different-connection", 1, request);
  request["requestId"] = "d";
  request["head"] = "stale";
  app_->fetchReviewPage(id, key, 1, request);
  ASSERT_EQ(files.size(), 2);
  for(const auto& failure : files) {
    EXPECT_TRUE(failure.at(3).toMap().isEmpty());
    EXPECT_FALSE(failure.at(4).toString().isEmpty());
  }
  files.clear();
  request["requestId"] = "e";
  request["head"] = "abc";
  app_->fetchReviewPage(id, key, 1, request);
  ASSERT_TRUE(app_->reviewTarget(id).value("reviewBusy").toBool());
  writeConfig("gitlab", {{"host", server.base()}, {"connected", false}, {"profileId", app_->activeProfileId()}});
  settle();
  EXPECT_FALSE(app_->reviewTarget(id).value("reviewBusy").toBool());
  for(const auto& late : files) {
    EXPECT_TRUE(late.at(3).toMap().isEmpty());
    EXPECT_FALSE(late.at(4).toString().isEmpty());
  }
  EXPECT_EQ(count(server, mr + "/changes"), 1);
  EXPECT_EQ(count(server, mr + "/diffs"), 1);
  for(const auto& req : server.requests()) {
    EXPECT_EQ(req.method, "GET");
  }
}

TEST_F(TrackerWrites, ReviewRevisionCheckpointsAreExplicitLocalPrivateAndScopedToTheActualPage) {
  FakeHttpServer server;
  app_->setIntegrationSecret("gitlab", "token", "tok");
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"writeComments", true}});
  const auto id = QStringLiteral("gitlab-MR17");
  const auto old = QString(40, QChar('a'));
  const auto head = QString(40, QChar('b'));
  const auto base = QString(40, QChar('c'));
  auto review = mergeRequest("MR opened", "opened");
  review.url = server.base() + "/acme/app/-/merge_requests/17";
  const QByteArray repo = "GET /api/v4/projects/acme%2Fapp";
  const auto mr = repo + "/merge_requests/17";
  server.route(mr + "/discussions", {200, "[]", {}});
  server.route(mr + "/notes", {200, "[]", {}});
  server.route(mr + "/diffs", {200, R"([{"new_path":"new","old_path":"old","diff":"@@ -7 +7 @@\n-old\n+new\n"}])", {}});
  const auto switchHead = [&](const QString& commit) {
    review.details.insert("headSha", commit);
    const QJsonObject metadata{{"id", 100},
                               {"iid", 17},
                               {"state", "opened"},
                               {"sha", commit},
                               {"target_branch", "main"},
                               {"web_url", review.url},
                               {"diff_refs", QJsonObject{{"head_sha", commit}, {"base_sha", base}, {"start_sha", base}}}};
    server.route(mr, {200, QJsonDocument(metadata).toJson(), {}});
    app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  };
  switchHead(old);
  const auto key = app_->reviewTarget(id).value("key").toString();
  ASSERT_FALSE(key.isEmpty());
  EXPECT_FALSE(app_->markReviewBaseline(id, key, old, "main"));
  QSignalSpy pages(app_.get(), &AppController::reviewPageReady);
  QSignalSpy revisions(app_.get(), &AppController::reviewRevisionReady);
  QSignalSpy publishing(app_.get(), &AppController::reviewFinished);
  app_->fetchReviewPage(id, key, 1);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return pages.size() == 1;
  }));
  ASSERT_TRUE(pages.takeFirst().at(3).toString().isEmpty());
  EXPECT_TRUE(app_->reviewBaseline(id, key, "main").isEmpty());
  EXPECT_FALSE(app_->markReviewBaseline(id, key, head, "main"));
  EXPECT_FALSE(app_->markReviewBaseline(id, key, old, "release"));
  EXPECT_FALSE(app_->markReviewBaseline(id, "foreign", old, "main"));
  ASSERT_TRUE(app_->markReviewBaseline(id, key, old, "main"));
  const auto saved = app_->reviewBaseline(id, key, "main");
  EXPECT_EQ(saved.value("head").toString(), old);
  EXPECT_TRUE(QDateTime::fromString(saved.value("date").toString(), Qt::ISODateWithMs).isValid());
  EXPECT_TRUE(app_->reviewBaseline(id, "foreign", "main").isEmpty());
  EXPECT_TRUE(app_->reviewBaseline(id, key, "release").isEmpty());
  const auto path = heap::paths::dataDir() + "/review-baselines.ini";
  {
    QFile data(path);
    ASSERT_TRUE(data.open(QIODevice::ReadOnly));
    const auto bytes = data.readAll();
    EXPECT_FALSE(bytes.contains("acme"));
    EXPECT_FALSE(bytes.contains("main"));
    EXPECT_FALSE(bytes.contains("127.0.0.1"));
    EXPECT_FALSE(bytes.contains("@@"));
  }
  switchHead(head);
  ASSERT_EQ(app_->reviewTarget(id).value("head").toString(), head);
  EXPECT_EQ(app_->reviewBaseline(id, key, "main"), saved);
  EXPECT_FALSE(app_->markReviewBaseline(id, key, old, "main"));
  server.route(repo + "/repository/merge_base", {200, QJsonDocument(QJsonObject{{"id", old}}).toJson(), {}});
  const auto diff = QJsonObject{{"new_path", "a.cpp"}, {"old_path", "a.cpp"}, {"diff", "@@ -7 +7 @@\n-old\n+new\n"}};
  const auto comparison = QJsonObject{{"commit", QJsonObject{{"id", head}}}, {"diffs", QJsonArray{diff}}};
  const auto compare = repo + "/repository/compare";
  server.route(compare, {200, QJsonDocument(comparison).toJson(), {}});
  QVariantMap request{
      {"requestId", "a"}, {"mode", "since"}, {"baseline", base}, {"head", head}, {"base", base}, {"start", base}, {"target", "main"}};
  app_->fetchReviewPage(id, key, 1, request);
  ASSERT_EQ(revisions.size(), 1);
  EXPECT_FALSE(revisions.takeFirst().at(4).toString().isEmpty());
  request["baseline"] = old;
  request["requestId"] = "b";
  app_->fetchReviewPage(id, key, 1, request);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return revisions.size() == 1;
  }));
  const auto answer = revisions.takeFirst();
  EXPECT_EQ(answer.at(2).toString(), "b");
  ASSERT_TRUE(answer.at(4).toString().isEmpty()) << answer.at(4).toString().toStdString();
  auto view = answer.at(3).toMap();
  EXPECT_EQ(view.value("from").toString(), old);
  EXPECT_EQ(view.value("to").toString(), head);
  EXPECT_TRUE(view.value("readOnly").toBool());
  EXPECT_EQ(app_->reviewBaseline(id, key, "main"), saved);
  EXPECT_TRUE(pages.isEmpty());
  EXPECT_FALSE(app_->reviewTarget(id).value("reviewBusy").toBool());
  EXPECT_FALSE(app_->markReviewBaseline(id, key, head, "main"));
  EXPECT_EQ(count(server, compare), 1);
  ASSERT_TRUE(app_->reviewTarget(id).value("canComment").toBool());
  view["action"] = "comment";
  view["body"] = "wrong tree";
  app_->publishReview(id, key, view);
  ASSERT_EQ(publishing.size(), 1);
  EXPECT_FALSE(publishing.takeFirst().at(3).toBool());
  EXPECT_EQ(count(server, mr + "/diffs"), 1);

  app_->fetchReviewPage(id, key, 1);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return pages.size() == 1;
  }));
  {
    QSettings store(path, QSettings::IniFormat);
    const auto staleDate = QStringLiteral("2000-01-01T00:00:00.000Z");
    for(int i = 0; i < 1500; ++i) {
      store.setValue(QString::number(i, 16).rightJustified(64, QChar('0')), QStringList{old, staleDate});
    }
    store.sync();
    ASSERT_TRUE(app_->markReviewBaseline(id, key, head, "main"));
    store.sync();
    EXPECT_EQ(store.childKeys().size(), 1500);
  }
  EXPECT_EQ(app_->reviewBaseline(id, key, "main").value("head").toString(), head);
  writeConfig("gitlab", {{"host", server.base()}, {"connected", false}, {"profileId", app_->activeProfileId()}});
  EXPECT_TRUE(app_->reviewBaseline(id, key, "main").isEmpty());
  EXPECT_FALSE(app_->markReviewBaseline(id, key, head, "main"));
  for(const auto& req : server.requests()) {
    EXPECT_EQ(req.method, "GET");
  }
}

class ReviewLineWrites : public TrackerWrites {
 protected:
  FakeHttpServer server;
  const QString card = QStringLiteral("gitlab-MR17");
  const QString head = QString(40, QChar('d'));
  const QString base = QString(40, QChar('c'));
  const QString range = QStringLiteral("line:[\"b.cpp\",\"RIGHT\",3,2]");
  const QString fourth = QStringLiteral("line:[\"b.cpp\",\"RIGHT\",4]");
  const QString other = QStringLiteral("line:[\"b.cpp\",\"LEFT\",2]");
  const QByteArray subject = "GET /api/v4/projects/acme%2Fapp/merge_requests/17";
  const QByteArray write = "POST " + subject.mid(4) + "/discussions";
  QString key;
  QVariantMap position;

  void SetUp() override {
    TrackerWrites::SetUp();
    if(HasFatalFailure()) {
      return;
    }
    app_->setIntegrationSecret("gitlab", "token", "tok");
    writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"writeComments", true}});
    auto review = mergeRequest("MR opened", "opened");
    review.url = server.base() + "/acme/app/-/merge_requests/17";
    review.details.insert("headSha", head);
    const QJsonObject metadata{{"id", 100},
                               {"iid", 17},
                               {"state", "opened"},
                               {"sha", head},
                               {"target_branch", "main"},
                               {"web_url", review.url},
                               {"diff_refs", QJsonObject{{"head_sha", head}, {"base_sha", base}, {"start_sha", base}}}};
    server.route(subject, {200, QJsonDocument(metadata).toJson(), {}});
    server.route("GET /api/v4/user", {200, R"({"id":7,"username":"me"})", {}});
    server.route(subject + "/notes", {200, "[]", {}});
    server.route(subject + "/notes?sort=desc&order_by=created_at&per_page=1", {200, R"([{"id":100}])", {}});
    server.route(subject + "/discussions", {200, "[]", {}});
    server.route(
        subject + "/diffs",
        {200,
         R"([{"new_path":"b.cpp","old_path":"a.cpp","diff":"@@ -1,3 +1,5 @@\n a\n-old\n+new\n+two\n+three\n z\n@@ -9 +11 @@\n-test\n+more\n"}])",
         {}});
    app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
    key = app_->reviewTarget(card).value("key").toString();
    position = {{"base", base}, {"start", base}, {"target", "main"}, {"oldPath", "a.cpp"}};
    ASSERT_TRUE(app_->reviewTarget(card).value("canComment").toBool());
    ASSERT_FALSE(app_->reviewTarget(card).value("canReview").toBool());
  }

  void TearDown() override {
    AppController::setStateWriterForTesting({});
    TrackerWrites::TearDown();
  }

  void draft(const QString& thread, const QString& body = "Same comment") {
    app_->saveReviewDraft(card, key, thread, head, body, 1, position);
  }

  QVariantMap row(const QString& thread) const {
    const auto list = app_->reviewDraftsForTarget(card, key);
    for(const auto& item : list) {
      if(item.toMap().value("thread").toString() == thread) {
        return item.toMap();
      }
    }
    return {};
  }

  QVariantMap batch(const QStringList& threads, bool checking = false) const {
    QVariantList list;
    for(const auto& thread : threads) {
      list.append(row(thread));
    }
    return {
        {"requestId", "set-1"}, {"check", checking}, {"items", list}, {"head", head}, {"base", base}, {"start", base}, {"target", "main"}};
  }

  QJsonObject discussion(int line, int start = 0) const {
    QJsonObject pos{
        {"head_sha", head}, {"base_sha", base}, {"start_sha", base}, {"old_path", "a.cpp"}, {"new_path", "b.cpp"}, {"new_line", line}};
    if(start > 0) {
      pos["line_range"] = QJsonObject{{"start", QJsonObject{{"type", "new"}, {"new_line", start}}},
                                      {"end", QJsonObject{{"type", "new"}, {"new_line", line}}}};
    }
    const QJsonObject note{{"id", line + 100}, {"position", pos}, {"author", QJsonObject{{"id", 7}}}, {"body", "Same comment"}};
    return {{"id", "discussion" + QString::number(line)}, {"notes", QJsonArray{note}}};
  }

  QVariantMap perform(const QVariantMap& request, bool success) {
    QSignalSpy spy(app_.get(), &AppController::reviewBatchFinished);
    app_->publishReviewBatch(card, key, request);
    EXPECT_TRUE(heap::testing::waitUntil(
        [&] {
          return !spy.isEmpty();
        },
        12000));
    if(spy.isEmpty()) {
      return {};
    }
    const auto answer = spy.takeFirst();
    EXPECT_EQ(answer.at(2).toString(), "set-1");
    EXPECT_EQ(answer.at(4).toString().isEmpty(), success) << answer.at(4).toString().toStdString();
    return answer.at(3).toMap();
  }
};

TEST_F(ReviewLineWrites, MessagesDistinguishARejectedPostFromAFailedPreflightWithoutEchoingTheServer) {
  const QByteArray serverText = R"({"message":"https://private.invalid/api/secret?token=sample details"})";
  draft(fourth);
  auto action = row(fourth);
  action["action"] = "line";
  QSignalSpy spy(app_.get(), &AppController::reviewFinished);
  const auto attempt = [&](const QString& context) {
    app_->publishReview(card, key, action);
    ASSERT_TRUE(heap::testing::waitUntil(
        [&] {
          return !spy.isEmpty();
        },
        12000));
    const auto answer = spy.takeFirst();
    const auto message = answer.at(2).toString();
    EXPECT_FALSE(answer.at(3).toBool());
    EXPECT_FALSE(message.contains("private.invalid"));
    EXPECT_FALSE(message.contains("sample"));
    EXPECT_FALSE(message.contains("HTTP"));
    EXPECT_FALSE(message.contains("provider."));
    EXPECT_EQ(message, app_->tr_(context).arg(app_->tr_("provider.failure.request")));
    EXPECT_FALSE(row(fourth).value("uncertain").toBool());
    EXPECT_FALSE(row(fourth).value("body").toString().isEmpty());
  };
  server.route(write, {422, serverText, {}});
  attempt("provider.failure.rejected");
  EXPECT_EQ(count(server, write), 1);
  app_->setLanguage("ru");
  server.route(subject + "/diffs", {422, serverText, {}});
  attempt("provider.failure.notSent");
  EXPECT_EQ(count(server, write), 1);
  QSignalSpy pages(app_.get(), &AppController::reviewPageReady);
  app_->fetchReviewPage(card, key, 1);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !pages.isEmpty();
  }));
  EXPECT_EQ(pages.takeFirst().at(3).toString(), app_->tr_("provider.failure.request"));
}

TEST_F(ReviewLineWrites, GeneralReviewConsentCoversOnlyTheDisplayedDraftAndRevision) {
  const auto endpoint = "POST " + subject.mid(4) + "/notes";
  server.route(endpoint, {201, R"({"id":33,"noteable_iid":17,"noteable_id":100,"noteable_type":"MergeRequest","body":"Ready"})", {}});
  const QVariantMap action{{"action", "comment"}, {"head", head}, {"base", base}, {"start", base}, {"target", "main"}, {"body", "Ready"}};
  QSignalSpy spy(app_.get(), &AppController::reviewFinished);
  const auto response = [&](const QString& keyName, bool ok = false) {
    ASSERT_TRUE(heap::testing::waitUntil([&] {
      return !spy.isEmpty();
    }));
    const auto result = spy.takeFirst();
    const auto message = result.at(2).toString();
    EXPECT_EQ(result.at(3).toBool(), ok);
    EXPECT_NE(message, keyName);
    EXPECT_EQ(message, app_->tr_(keyName));
    EXPECT_FALSE(message.contains(server.base()));
  };
  draft("", "Later text");
  app_->publishReview(card, key, action);
  response("review.draftChanged");
  auto wrong = action;
  wrong["thread"] = fourth;
  draft(fourth, "Ready");
  app_->publishReview(card, key, wrong);
  response("review.changed");
  app_->saveReviewDraft(card, key, "", base, "Ready");
  app_->publishReview(card, key, action);
  response("review.draftChanged");
  EXPECT_EQ(count(server, endpoint), 0);

  app_->setLanguage("ru");
  draft("", "Ready");
  app_->publishReview(card, key, action);
  draft("", "Edited while reading metadata");
  response("review.draftChanged");
  EXPECT_EQ(count(server, endpoint), 0);
  EXPECT_EQ(row("").value("body").toString(), "Edited while reading metadata");

  draft("", "Ready");
  app_->publishReview(card, key, action);
  response("review.posted", true);
  EXPECT_EQ(count(server, endpoint), 1);
  EXPECT_TRUE(row("").isEmpty());
  EXPECT_EQ(row(fourth).value("body").toString(), "Ready");
}

TEST_F(ReviewLineWrites, GeneralReviewUnknownReceiptKeepsTheDraftWithoutReposting) {
  const auto endpoint = "POST " + subject.mid(4) + "/notes";
  server.route(endpoint, {0, {}, {}});
  draft("", "Ready");
  const QVariantMap action{{"action", "comment"}, {"head", head}, {"base", base}, {"start", base}, {"target", "main"}, {"body", "Ready"}};
  QSignalSpy spy(app_.get(), &AppController::reviewFinished);
  app_->publishReview(card, key, action);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !spy.isEmpty();
  }));
  const auto result = spy.takeFirst();
  EXPECT_FALSE(result.at(3).toBool());
  EXPECT_EQ(result.at(2).toString(), app_->tr_("ci.unconfirmed"));
  EXPECT_EQ(count(server, endpoint), 1);
  EXPECT_EQ(row("").value("body").toString(), "Ready");
}

TEST_F(ReviewLineWrites, GitlabCanExplicitlyApproveWithoutPublishingTheCurrentGeneralDraft) {
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"writeReviews", true}});
  key = app_->reviewTarget(card).value("key").toString();
  ASSERT_TRUE(app_->reviewTarget(card).value("canReview").toBool());
  ASSERT_FALSE(app_->reviewTarget(card).value("canComment").toBool());
  const auto endpoint = "POST " + subject.mid(4) + "/approve";
  server.route("GET /api/v4/user", {200, R"({"id":7,"username":"me"})", {}});
  server.route(endpoint, {201, R"({"id":100,"iid":17,"approved_by":[{"user":{"id":7,"username":"me"}}]})", {}});
  const QVariantMap approval{{"action", "approve"},
                             {"head", head},
                             {"base", base},
                             {"start", base},
                             {"target", "main"},
                             {"thread", ""},
                             {"body", ""},
                             {"keepDraft", true}};
  QSignalSpy spy(app_.get(), &AppController::reviewFinished);
  const auto result = [&](bool ok) {
    ASSERT_TRUE(heap::testing::waitUntil([&] {
      return !spy.isEmpty();
    }));
    EXPECT_EQ(spy.takeFirst().at(3).toBool(), ok);
  };
  app_->publishReview(card, key, approval);
  result(false);
  app_->saveReviewDraft(card, key, "", base, "Previous revision");
  app_->publishReview(card, key, approval);
  result(false);
  draft("", "Private note");
  for(const auto& item : {QVariantMap{{"keepDraft", false}},
                          QVariantMap{{"keepDraft", "true"}},
                          QVariantMap{{"thread", fourth}},
                          QVariantMap{{"body", "Private note"}}}) {
    auto other = approval;
    other.insert(item);
    app_->publishReview(card, key, other);
    result(false);
  }
  app_->publishReview(card, key, approval);
  draft("", "Edited after confirmation");
  result(false);
  EXPECT_EQ(count(server, endpoint), 0);
  app_->publishReview(card, key, approval);
  result(true);
  EXPECT_EQ(count(server, endpoint), 1);
  const auto sent = QJsonDocument::fromJson(server.lastBody(endpoint)).object();
  EXPECT_EQ(sent.size(), 1);
  EXPECT_EQ(sent.value("sha").toString(), head);
  EXPECT_EQ(count(server, "POST " + subject.mid(4) + "/notes"), 0);
  EXPECT_EQ(row("").value("body").toString(), "Edited after confirmation");
}

TEST_F(ReviewLineWrites, FailedReplyReceiptSavePreventsAnyWriteAndKeepsTheText) {
  const auto discussion = subject + "/discussions/d1";
  const auto post = "POST " + discussion.mid(4) + "/notes";
  server.route(discussion, {200, R"({"id":"d1","notes":[{"id":15}]})", {}});
  server.route(post, {201, R"({"id":16,"body":"answer"})", {}});
  draft("d1", "answer");
  app_->flushSave();
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  QSignalSpy spy(app_.get(), &AppController::reviewFinished);
  app_->publishReview(card,
                      key,
                      {{"action", "reply"},
                       {"head", head},
                       {"base", base},
                       {"start", base},
                       {"target", "main"},
                       {"thread", "d1"},
                       {"last", "15"},
                       {"body", "answer"}});
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !spy.isEmpty();
  }));
  const auto result = spy.takeFirst();
  EXPECT_FALSE(result.at(3).toBool());
  EXPECT_EQ(result.at(2).toString(), app_->tr_("review.batchSave"));
  EXPECT_EQ(count(server, post), 0);
  const auto saved = app_->reviewDraft(card, key, "d1");
  EXPECT_EQ(saved.value("body").toString(), "answer");
  EXPECT_FALSE(saved.contains("pendingReply"));
}

TEST_F(ReviewLineWrites, OnlySelectedCommentsGoOutAndARejectedOneStopsTheSet) {
  draft(range);
  draft(fourth);
  draft(other);
  app_->saveReviewDraft(card, key, "unrelated", head, "Private reply");
  server.routeSequence(write, {{201, QJsonDocument(discussion(3, 2)).toJson(), {}}, {422, "{}", {}}});
  const auto result = perform(batch({range, fourth, other}), false);
  EXPECT_EQ(result.value("sent").toStringList(), QStringList{range});
  EXPECT_EQ(result.value("remaining").toStringList(), (QStringList{fourth, other}));
  EXPECT_TRUE(result.value("unknown").toStringList().isEmpty());
  EXPECT_TRUE(row(range).isEmpty());
  EXPECT_FALSE(row(fourth).value("uncertain").toBool());
  EXPECT_FALSE(row(other).isEmpty());
  EXPECT_EQ(app_->reviewDraft(card, key, "unrelated").value("body").toString(), "Private reply");
  EXPECT_EQ(count(server, write), 2);
  EXPECT_EQ(count(server, subject + "/diffs"), 1);
  for(const auto& request : server.requests()) {
    EXPECT_FALSE(request.path.contains("draft_notes"));
  }
}

TEST_F(ReviewLineWrites, AReceiptSurvivesRoundTripBlocksSingleAndKeepsFollowUpInput) {
  draft(fourth);
  const auto request = batch({fourth});
  auto oldSingle = row(fourth);
  oldSingle["action"] = "line";
  server.route(write, {502, "{}", {}});
  const auto result = perform(request, false);
  EXPECT_EQ(result.value("unknown").toStringList(), QStringList{fourth});
  ASSERT_TRUE(row(fourth).value("uncertain").toBool());
  ASSERT_NE(task(card), nullptr);
  const auto local = task(card)->local;
  for(const bool compact : {true, false}) {
    EXPECT_EQ(heap::local::fromJson(heap::local::toJson(local, compact)).reviewDrafts, local.reviewDrafts);
  }
  const auto receipt = row(fourth).value("receipt").toString();
  EXPECT_FALSE(app_->resolveReviewLine(card, key, fourth, receipt, false));
  QSignalSpy single(app_.get(), &AppController::reviewFinished);
  app_->publishReview(card, key, oldSingle);
  ASSERT_EQ(single.size(), 1);
  EXPECT_FALSE(single.first().at(3).toBool());
  perform(request, false);
  EXPECT_EQ(count(server, write), 1);
  draft(fourth, "Keep this next edit");
  EXPECT_EQ(row(fourth).value("pendingBody").toString(), "Same comment");
  server.route(subject + "/discussions", {200, QJsonDocument(QJsonArray{discussion(4)}).toJson(), {}});
  const auto check = perform(batch({fourth}, true), true);
  EXPECT_EQ(check.value("sent").toStringList(), QStringList{fourth});
  EXPECT_EQ(check.value("changed").toStringList(), QStringList{fourth});
  EXPECT_EQ(row(fourth).value("body").toString(), "Keep this next edit");
  EXPECT_FALSE(row(fourth).value("uncertain").toBool());
  EXPECT_EQ(count(server, write), 1);
}

TEST_F(ReviewLineWrites, AManualDecisionNeedsTheExactCheckedReceiptAndNeverRetries) {
  draft(range);
  auto action = row(range);
  action["action"] = "line";
  server.route(write, {201, QJsonDocument(discussion(3)).toJson(), {}});
  QSignalSpy spy(app_.get(), &AppController::reviewFinished);
  app_->publishReview(card, key, action);
  ASSERT_TRUE(heap::testing::waitUntil(
      [&] {
        return !spy.isEmpty();
      },
      12000));
  EXPECT_FALSE(spy.first().at(3).toBool());
  const auto receipt = row(range).value("receipt").toString();
  ASSERT_FALSE(receipt.isEmpty());
  app_->saveReviewDraft(card, key, range, {}, {});
  EXPECT_EQ(row(range).value("receipt").toString(), receipt);
  EXPECT_FALSE(app_->resolveReviewLine(card, key, range, receipt, false));
  perform(batch({range}, true), false);
  EXPECT_TRUE(row(range).value("checked").toBool());
  EXPECT_FALSE(app_->resolveReviewLine(card, key, range, "older attempt", false));
  EXPECT_FALSE(app_->resolveReviewLine(card, "other-account", range, receipt, false));
  ASSERT_TRUE(app_->resolveReviewLine(card, key, range, receipt, false));
  EXPECT_FALSE(app_->resolveReviewLine(card, key, range, receipt, true));
  EXPECT_FALSE(row(range).value("uncertain").toBool());
  EXPECT_EQ(row(range).value("body").toString(), "Same comment");
  EXPECT_EQ(count(server, write), 1);
}

TEST_F(ReviewLineWrites, AChangedDraftForeignRevisionOrCrossHunkSelectionCannotBeSent) {
  draft(range);
  draft(fourth);
  draft(other);
  const auto old = batch({range, fourth});
  draft(range, "Another version");
  const auto stale = perform(old, false);
  EXPECT_EQ(stale.value("remaining").toStringList(), (QStringList{range, fourth}));
  EXPECT_TRUE(stale.value("sent").toStringList().isEmpty());
  EXPECT_TRUE(stale.value("unknown").toStringList().isEmpty());
  EXPECT_EQ(row(range).value("body").toString(), "Another version");
  EXPECT_FALSE(row(fourth).isEmpty());
  EXPECT_FALSE(row(other).isEmpty());
  auto wrong = batch({range});
  wrong["head"] = base;
  perform(wrong, false);
  EXPECT_EQ(perform(batch({range, range}), false).value("remaining").toStringList(), QStringList{range});
  const QString across = QStringLiteral("line:[\"b.cpp\",\"RIGHT\",11,2]");
  draft(across);
  perform(batch({across}), false);
  EXPECT_EQ(count(server, write), 0);
  EXPECT_EQ(row(range).value("body").toString(), "Another version");
}

TEST_F(ReviewLineWrites, ClosingAndReopeningAThreadNeverDiscardsTheUnsentReply) {
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"writeReviews", true}});
  key = app_->reviewTarget(card).value("key").toString();
  ASSERT_TRUE(app_->reviewTarget(card).value("canReview").toBool());
  app_->saveReviewDraft(card, key, "D1", head, "Unsent reply");
  const auto read = subject + "/discussions/D1";
  const auto update = "PUT " + read.mid(4);
  const FakeHttpServer::Response open{200, R"({"id":"D1","notes":[{"id":42,"resolvable":true,"resolved":false}]})", {}};
  const FakeHttpServer::Response closed{200, R"({"id":"D1","notes":[{"id":42,"resolvable":true,"resolved":true}]})", {}};
  const auto performAction = [&](const QString& action, const QString& message, bool ok) {
    QSignalSpy spy(app_.get(), &AppController::reviewFinished);
    auto request = position;
    request.insert("thread", "D1");
    request.insert("last", "42");
    request.insert("action", action);
    request.insert("head", head);
    app_->publishReview(card, key, request);
    ASSERT_TRUE(heap::testing::waitUntil([&] {
      return !spy.isEmpty();
    }));
    const auto result = spy.takeFirst();
    EXPECT_EQ(result.at(2).toString(), app_->tr_(message));
    EXPECT_EQ(result.at(3).toBool(), ok);
    EXPECT_EQ(app_->reviewDraft(card, key, "D1").value("body").toString(), "Unsent reply");
  };
  server.routeSequence(read, {open, closed, closed, closed, {503, "offline", {}}});
  server.routeSequence(update, {{0, {}, {}}, open, {0, {}, {}}});
  performAction("resolve", "review.resolved", true);
  EXPECT_EQ(count(server, update), 1);
  performAction("reopen", "review.reopened", true);
  EXPECT_EQ(count(server, update), 2);
  performAction("reopen", "review.threadUnknown", false);
  EXPECT_EQ(count(server, update), 3);
}

TEST_F(ReviewLineWrites, AFailedDurableSavePreventsAnyWrite) {
  draft(range);
  app_->flushSave();
  AppController::setStateWriterForTesting([](const QString&, const QByteArray&) {
    return false;
  });
  perform(batch({range}), false);
  EXPECT_EQ(count(server, write), 0);
  EXPECT_FALSE(row(range).value("uncertain").toBool());
  EXPECT_EQ(row(range).value("body").toString(), "Same comment");
}

TEST_F(TrackerWrites, GeneralReviewCommentChecksTheAddressAndLatestHeadBeforePublishing) {
  FakeHttpServer server;
  const auto id = QStringLiteral("gitlab-MR17");
  app_->setIntegrationSecret("gitlab", "token", "tok");
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"writeComments", true}});
  const QByteArray mr = "/api/v4/projects/acme%2Fapp/merge_requests/17";
  const QByteArray post = "POST " + mr + "/notes";
  server.route("GET /api/v4/user", {200, R"({"username":"me"})", {}});
  server.route("GET " + mr + "/discussions", {200, "[]", {}});
  server.route("GET " + mr + "/notes", {200, "[]", {}});
  server.route("GET " + mr, {200, R"({"iid":17,"state":"opened","sha":"later","target_branch":"main"})", {}});
  server.route(post, {201, R"({"id":91,"body":"Ready"})", {}});
  auto review = mergeRequest("MR opened", "opened");
  review.url = server.base() + QStringLiteral("/acme/app/-/merge_requests/17");
  review.details.insert("headSha", "abc");
  app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  app_->setTaskCommentDraft(id, "Ready");
  const auto preview = app_->ticketCommentPreview(id);
  ASSERT_EQ(preview.value("url").toString(), review.url);
  ASSERT_EQ(preview.value("head").toString(), "abc");
  app_->postTicketComment(id, preview);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_EQ(count(server, post), 0);
  EXPECT_EQ(app_->taskCommentDraft(id), "Ready");
  review.details.insert("headSha", "later");
  app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  app_->postTicketComment(id, preview);
  EXPECT_FALSE(app_->postingTicketComment(id));
  EXPECT_EQ(count(server, post), 0);
  app_->postTicketComment(id, app_->ticketCommentPreview(id));
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !app_->postingTicketComment(id);
  }));
  EXPECT_EQ(count(server, post), 1);
  EXPECT_TRUE(app_->taskCommentDraft(id).isEmpty());
  ASSERT_NE(task(id), nullptr);
  auto wrong = *task(id);
  wrong.externalUrl = QStringLiteral("https://other.invalid/acme/app/-/merge_requests/17");
  app_->tasks()->upsert(wrong);
  EXPECT_FALSE(app_->canPostTicketComment(id));
  const auto reads = count(server, "GET " + mr + "/notes");
  app_->fetchTicketComments(id);
  EXPECT_EQ(count(server, "GET " + mr + "/notes"), reads);
}

TEST_F(TrackerWrites, ALostRetryReceiptRequiresAnExplicitReadAndNeverResendsTheOldJob) {
  FakeHttpServer server;
  const auto id = QStringLiteral("gitlab-MR17");
  app_->setIntegrationSecret("gitlab", "token", "tok");
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"writeCi", true}});
  const QByteArray mr = "GET /api/v4/projects/acme%2Fapp/merge_requests/17";
  const QByteArray jobs = "GET /api/v4/projects/acme%2Fapp/pipelines/901/jobs";
  const QByteArray post = "POST /api/v4/projects/acme%2Fapp/jobs/55/retry";
  server.route("GET /api/v4/user", {200, R"({"username":"me"})", {}});
  server.route(mr + "/discussions", {200, "[]", {}});
  server.route(mr, {200, R"({"state":"opened","sha":"abc","head_pipeline":{"id":901,"sha":"abc","status":"failed"}})", {}});
  server.route(jobs, {200, R"([{"id":55,"name":"unit","stage":"test","pipeline":{"id":901},"status":"failed"}])", {}});
  server.route(post, {502, "{}", {}});
  auto review = mergeRequest("MR opened", "opened");
  review.url = server.base() + QStringLiteral("/acme/app/-/merge_requests/17");
  review.details.insert("headSha", "abc");
  review.details.insert("ciHead", "abc");
  review.details.insert("ciSha", "abc");
  review.details.insert("ciRef", "901");
  review.details.insert("pipeline", "failed");
  app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  const auto target = app_->reviewTarget(id);
  ASSERT_TRUE(target.value("canRetry").toBool());
  auto key = target.value("key").toString();
  auto run = app_->ciOf(id).value("key").toString();
  ASSERT_FALSE(run.isEmpty());
  app_->fetchCiJobs(id);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return app_->ciOf(id).value("jobs").toList().size() == 1;
  }));
  QSignalSpy finished(app_.get(), &AppController::ciCommandFinished);
  app_->ciCommand(id, key, run, "retry", "55");
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !finished.isEmpty();
  }));
  EXPECT_FALSE(finished.last().value(3).toBool());
  EXPECT_EQ(count(server, post), 1);
  EXPECT_TRUE(app_->reviewTarget(id).value("retryNeedsRead").toBool());
  EXPECT_FALSE(app_->reviewTarget(id).value("canRetry").toBool());
  // A different role selection refreshes the target and revokes writes.
  // Re-enabling them is not confirmation of the lost retry response.
  const QJsonObject filtered{
      {"host", server.base()}, {"connected", true}, {"profileId", app_->activeProfileId()}, {"mrRoles", "reviewer"}, {"writeCi", true}};
  writeConfig("gitlab", filtered);
  writeConfig("gitlab", filtered);
  app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  const auto sameJob = app_->reviewTarget(id);
  ASSERT_NE(key, sameJob.value("key").toString());
  ASSERT_TRUE(sameJob.value("retryNeedsRead").toBool());
  EXPECT_FALSE(sameJob.value("canRetry").toBool());
  key = sameJob.value("key").toString();
  run = app_->ciOf(id).value("key").toString();
  app_->ciCommand(id, key, run, "retry", "55");
  EXPECT_EQ(finished.size(), 2);
  EXPECT_EQ(count(server, post), 1);
  server.route(mr, {200, R"({"state":"opened","sha":"abc","head_pipeline":{"id":901,"sha":"abc","status":"running"}})", {}});
  app_->ciCommand(id, key, run, "refresh", "");
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return finished.size() == 3;
  }));
  EXPECT_TRUE(finished.last().value(3).toBool());
  EXPECT_FALSE(app_->reviewTarget(id).value("retryNeedsRead").toBool());
  EXPECT_EQ(app_->ciOf(id).value("state").toString(), "running");
  app_->ciCommand(id, key, run, "retry", "55");
  EXPECT_EQ(finished.size(), 4);
  EXPECT_EQ(count(server, post), 1);
}

TEST_F(TrackerWrites, ConfirmedApprovalLeavesTheReviewQueueWithoutTouchingOtherDraftsOrTheCiTimestamp) {
  FakeHttpServer server;
  const auto provider = QStringLiteral("gitlab");
  app_->setIntegrationSecret(provider, QStringLiteral("token"), QStringLiteral("tok"));
  const auto profile = app_->activeProfileId();
  writeConfig(provider,
              {{QStringLiteral("host"), server.base()},
               {QStringLiteral("connected"), true},
               {QStringLiteral("profileId"), profile},
               {QStringLiteral("writeReviews"), true}});
  const auto path = QByteArrayLiteral("/api/v4/projects/acme%2Fapp/merge_requests/17");
  server.route("GET /api/v4/user", {200, R"({"username":"me"})", {}});
  server.route("GET " + path + "/discussions", {200, "[]", {}});
  server.route("GET " + path, {200, R"({"iid":17,"state":"opened","sha":"abc","target_branch":"main"})", {}});
  const QByteArray post = "POST " + path + "/approve";
  server.route(post, {201, R"({"id":101,"iid":17,"approved_by":[{"user":{"username":"me"}}]})", {}});
  auto review = mergeRequest(QStringLiteral("MR opened"), QStringLiteral("opened"));
  review.url = server.base() + QStringLiteral("/acme/app/-/merge_requests/17");
  review.details.insert(QStringLiteral("headSha"), QStringLiteral("abc"));
  review.details.insert(QStringLiteral("roles"), QJsonArray{QStringLiteral("reviewer")});
  app_->mergeExternalTasks(provider, QStringLiteral("gitlab-"), {review}, false);
  const auto id = QStringLiteral("gitlab-MR17");
  const auto target = app_->reviewTarget(id);
  ASSERT_TRUE(target.value(QStringLiteral("canReview")).toBool());
  const auto key = target.value(QStringLiteral("key")).toString();
  app_->saveReviewDraft(id, key, QStringLiteral("thread1"), QStringLiteral("abc"), QStringLiteral("draft one"));
  QSignalSpy finished(app_.get(), &AppController::reviewFinished);
  const QVariantMap request{{QStringLiteral("action"), QStringLiteral("approve")},
                            {QStringLiteral("head"), QStringLiteral("abc")},
                            {QStringLiteral("target"), QStringLiteral("main")}};
  app_->publishReview(id, key, request);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return !finished.isEmpty();
  }));
  EXPECT_TRUE(finished.first().value(3).toBool()) << finished.first().value(2).toString().toStdString();
  EXPECT_EQ(count(server, post), 1);
  EXPECT_EQ(app_->reviewTarget(id).value(QStringLiteral("roles")).toStringList(), QStringList{QStringLiteral("reviewed")});
  EXPECT_EQ(app_->reviewDraft(id, key, QStringLiteral("thread1")).value(QStringLiteral("body")).toString(), QStringLiteral("draft one"));
  EXPECT_EQ(app_->reviewTarget(id).value(QStringLiteral("seenAt")), target.value(QStringLiteral("seenAt")));
}

TEST_F(TrackerWrites, AReplySurvivesALostReceiptAndAnotherProfileWithoutPostingTwiceOrDroppingNewText) {
  FakeHttpServer server;
  const auto profile = app_->activeProfileId();
  const auto id = QStringLiteral("gitlab-MR17");
  app_->setIntegrationSecret("gitlab", "token", "tok");
  writeConfig("gitlab", {{"host", server.base()}, {"connected", true}, {"profileId", profile}, {"writeComments", true}});
  const QByteArray path = "/api/v4/projects/acme%2Fapp/merge_requests/17";
  const QByteArray read = "GET " + path + "/discussions/d1";
  const QByteArray post = "POST " + path + "/discussions/d1/notes";
  server.route("GET /api/v4/user", {503, "offline", {}});
  server.route("GET " + path, {200, R"({"iid":17,"state":"opened","sha":"abc","target_branch":"main"})", {}});
  server.route("GET " + path + "/discussions", {200, "[]", {}});
  server.route(read, {200, R"({"id":"d1","notes":[{"id":15}]})", {}});
  server.routeSequence(post, {{201, R"({"id":16,"body":"answer"})", {}}, {201, "{}", {}}, {201, R"({"id":18,"body":"next"})", {}}});
  auto review = mergeRequest("MR opened", "opened");
  review.url = server.base() + "/acme/app/-/merge_requests/17";
  review.details.insert("headSha", "abc");
  app_->mergeExternalTasks("gitlab", "gitlab-", {review}, false);
  const auto key = [&] {
    return app_->reviewTarget(id).value("key").toString();
  };
  const auto draft = [&] {
    return app_->reviewDraft(id, key(), "d1");
  };
  const auto receipt = [&] {
    return draft().value("pendingReply").toMap().value("id").toString();
  };
  app_->saveReviewDraft(id, key(), "d1", "abc", "answer");
  QSignalSpy finished(app_.get(), &AppController::reviewFinished);
  QVariantMap reply{{"action", "reply"}, {"head", "abc"}, {"target", "main"}, {"thread", "d1"}, {"last", "15"}, {"body", "answer"}};
  // Leave after the write starts, before the loopback response reaches the controller.
  bool leaving = false;
  QObject context;
  server.onRequest = [&](const FakeHttpServer::Request& request) {
    if(!leaving && request.key() == post) {
      QFile saved(app_->dataDir() + "/state.json");
      EXPECT_TRUE(saved.open(QIODevice::ReadOnly));
      EXPECT_FALSE(receipt().isEmpty());
      EXPECT_TRUE(saved.readAll().contains(receipt().toUtf8()));
      leaving = true;
      QMetaObject::invokeMethod(
          &context,
          [&] {
            app_->createProfile("away");
          },
          Qt::QueuedConnection);
    }
  };
  app_->publishReview(id, key(), reply);
  ASSERT_TRUE(heap::testing::waitUntil([&] {
    return app_->activeProfileId() != profile && count(server, post) == 1;
  }));
  EXPECT_TRUE(draft().isEmpty());
  app_->setActiveProfileId(profile);
  ASSERT_FALSE(receipt().isEmpty());
  EXPECT_EQ(draft().value("body").toString(), "answer");
  const auto run = [&](const QVariantMap& action) {
    finished.clear();
    app_->publishReview(id, key(), action);
    return heap::testing::waitUntil([&] {
             return !finished.isEmpty();
           }) &&
           finished.first().at(3).toBool();
  };
  const auto check = [&] {
    return run({{"action", "checkReply"}, {"thread", "d1"}, {"head", "abc"}, {"receipt", receipt()}});
  };
  server.route(read, {200, R"({"id":"d1","notes":[{"id":15},{"id":16,"body":"answer","author":{"id":7}}]})", {}});
  reply.insert("last", "16");
  EXPECT_FALSE(run(reply)) << "the latest last-note id is not a receipt";
  EXPECT_EQ(count(server, post), 1);
  app_->saveReviewDraft(id, key(), "d1", "abc", {});
  app_->saveReviewDraft(id, key(), "d1", "abc", "next");
  ASSERT_FALSE(receipt().isEmpty());
  const auto pending = receipt();
  EXPECT_FALSE(check()) << "the current GitLab identity could not be established";
  EXPECT_EQ(receipt(), pending);
  EXPECT_EQ(count(server, post), 1);
  // A background assignee lookup may also ask for this identity.
  server.route("GET /api/v4/user", {200, R"({"id":7,"username":"me"})", {}});
  EXPECT_TRUE(check());
  EXPECT_EQ(count(server, "GET /user"), 0);
  EXPECT_GE(count(server, "GET /api/v4/user"), 2);
  EXPECT_EQ(count(server, post), 1);
  EXPECT_TRUE(receipt().isEmpty());
  EXPECT_EQ(draft().value("body").toString(), "next");

  reply.insert("body", "next");
  EXPECT_FALSE(run(reply)) << "the second POST has an incomplete response";
  ASSERT_EQ(count(server, post), 2);
  ASSERT_FALSE(receipt().isEmpty());
  reply.insert("receipt", receipt());
  EXPECT_FALSE(run(reply)) << "a retry always needs a fresh read";
  server.route(read, {200, R"({"id":"d1","notes":[{"id":17,"body":"next","author":{"id":9}}]})", {}});
  EXPECT_FALSE(check()) << "the original last note is missing";
  ASSERT_FALSE(receipt().isEmpty());
  server.route(read, {200, R"({"id":"d1","notes":[{"id":16},{"id":17,"body":"next","author":{"id":9}}]})", {}});
  EXPECT_TRUE(check());
  EXPECT_FALSE(receipt().isEmpty()) << "another author's identical text does not count";
  EXPECT_FALSE(run(reply)) << "the confirmation still points at note 16";
  EXPECT_EQ(count(server, post), 2);
  reply.insert("last", "17");
  EXPECT_TRUE(run(reply));
  EXPECT_EQ(count(server, post), 3);
  EXPECT_TRUE(draft().isEmpty());
}

TEST_F(TrackerWrites, ReviewDraftStaysWithTheOriginalThreadAndRevision) {
  ExternalTask review = mergeRequest(QStringLiteral("MR opened"), QStringLiteral("opened"));
  review.details.insert(QStringLiteral("headSha"), QStringLiteral("abc"));
  const auto merge = [&]() {
    app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {review}, false);
  };
  merge();
  const auto task = QStringLiteral("gitlab-MR17");
  const auto key = app_->reviewTarget(task).value(QStringLiteral("key")).toString();
  ASSERT_FALSE(key.isEmpty());
  const auto id = QStringLiteral("d1");
  app_->saveReviewDraft(task, key, id, QStringLiteral("abc"), QStringLiteral("answer"));
  const QString line = QStringLiteral("line:[\"old/path.cpp\",\"LEFT\",37]");
  app_->saveReviewDraft(task, key, line, QStringLiteral("abc"), QStringLiteral("Please keep this check"), 3);
  EXPECT_TRUE(app_->reviewDraftsForTarget(task, key + QStringLiteral("wrong")).isEmpty());
  EXPECT_TRUE(app_->reviewDraft(task, key, QStringLiteral("d2")).isEmpty());
  EXPECT_TRUE(app_->reviewDraft(task, key + QStringLiteral("wrong"), id).isEmpty());
  review.details.insert(QStringLiteral("headSha"), QStringLiteral("def"));
  merge();
  const auto draft = app_->reviewDraft(task, key, id);
  EXPECT_EQ(draft.value(QStringLiteral("head")).toString(), QStringLiteral("abc"));
  EXPECT_EQ(draft.value(QStringLiteral("body")).toString(), QStringLiteral("answer"));
  EXPECT_EQ(app_->reviewTarget(task).value(QStringLiteral("head")).toString(), QStringLiteral("def"));
  EXPECT_EQ(app_->reviewTarget(task).value("draftCount").toInt(), 2);
  app_->saveReviewDraft(task, key, id, {}, {});
  EXPECT_TRUE(app_->reviewDraft(task, key, id).isEmpty());
  const auto saved = app_->reviewDraftsForTarget(task, key);
  ASSERT_EQ(saved.size(), 1);
  const auto removedLine = saved.first().toMap();
  EXPECT_EQ(removedLine.value("thread").toString(), line);
  EXPECT_EQ(removedLine.value("head").toString(), QStringLiteral("abc"));
  EXPECT_EQ(removedLine.value("path").toString(), QStringLiteral("old/path.cpp"));
  EXPECT_EQ(removedLine.value("line").toInt(), 37);
  EXPECT_EQ(removedLine.value("side").toString(), QStringLiteral("LEFT"));
  EXPECT_EQ(removedLine.value("page").toInt(), 3);
  EXPECT_EQ(removedLine.value("body").toString(), QStringLiteral("Please keep this check"));
  app_->saveReviewDraft(task, key, line, {}, {});
  EXPECT_EQ(app_->reviewTarget(task).value("draftCount").toInt(), 0);
}

TEST_F(TrackerWrites, CiKeysScopeByRequestAndChangeOnRetryEvenWhenTheCommitAndOutcomeStayTheSame) {
  ExternalTask review = mergeRequest(QStringLiteral("MR opened"), QStringLiteral("opened"));
  review.details.insert(QStringLiteral("pipeline"), QStringLiteral("failed"));
  review.details.insert(QStringLiteral("headSha"), QStringLiteral("aaa"));
  review.details.insert(QStringLiteral("ciHead"), QStringLiteral("aaa"));
  review.details.insert(QStringLiteral("ciRef"), QStringLiteral("301"));
  review.details.insert(QStringLiteral("pipelineAt"), QStringLiteral("2026-01-02T00:00:00Z"));
  const auto merge = [&]() {
    app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {review}, false);
  };
  merge();
  const auto current = [&]() {
    return app_->ciOf(QStringLiteral("gitlab-MR17"));
  };
  const auto first = current().value(QStringLiteral("key")).toString();
  ASSERT_FALSE(first.isEmpty());
  review.details.insert(QStringLiteral("pipelineAt"), QStringLiteral("2026-01-02T00:05:00Z"));
  merge();
  EXPECT_NE(current().value(QStringLiteral("key")).toString(), first);
  review.details.insert(QStringLiteral("headSha"), QStringLiteral("bbb"));
  merge();
  EXPECT_TRUE(current().value(QStringLiteral("stale")).toBool());
  EXPECT_FALSE(current().value(QStringLiteral("hasRef")).toBool());
  EXPECT_TRUE(current().value(QStringLiteral("key")).toString().isEmpty());
}

// The document's PR row read the watcher's raw prChecks, which the tracker's
// fold and the watcher overwrite in turn: it said "failed" while the card
// said "passed". Both read ciOf now, and the later look at the newer push
// decides.
TEST_F(TrackerWrites, Ci_TheWatcherAndTheTrackerAgreeOnTheNewerPush) {
  app_->mergeExternalTasks(QStringLiteral("jira"), QStringLiteral("jira-"), {jiraIssue(QStringLiteral("HT-41"))}, false);
  ExternalTask open = reviewFor(QStringLiteral("HT-41"), QStringLiteral("opened"));
  open.details.insert(QStringLiteral("pipeline"), QStringLiteral("success"));
  open.details.insert(QStringLiteral("headSha"), QStringLiteral("aaa"));
  open.details.insert(QStringLiteral("ciHead"), QStringLiteral("aaa"));
  app_->mergeExternalTasks(QStringLiteral("gitlab"), QStringLiteral("gitlab-"), {open}, false);
  const QString id = QStringLiteral("jira-HT-41");
  EXPECT_EQ(app_->ciOf(id).value(QStringLiteral("state")).toString(), QStringLiteral("success"));

  // The watcher saw the next push fail, after the pull.
  QVariantMap watcher = app_->tasks()->gitFactsFor(id);
  watcher.insert(QStringLiteral("prChecks"), QStringLiteral("failing"));
  watcher.insert(QStringLiteral("prChecksHead"), QStringLiteral("bbb"));
  watcher.insert(QStringLiteral("prHeadSha"), QStringLiteral("bbb"));
  watcher.insert(QStringLiteral("prSeenAt"), QDateTime::currentDateTime().addSecs(60));
  app_->setGitInfoForTest(id, watcher);
  QVariantMap ci = app_->ciOf(id);
  EXPECT_EQ(ci.value(QStringLiteral("state")).toString(), QStringLiteral("failed"));
  EXPECT_EQ(ci.value(QStringLiteral("sha")).toString(), QStringLiteral("bbb"));
  EXPECT_FALSE(ci.value(QStringLiteral("hasRef")).toBool()) << "the tracker's run is the push before: not its jobs";
  EXPECT_EQ(app_->mrOf(app_->taskById(id)).value(QStringLiteral("ci")).toString(), QStringLiteral("failed"));

  // The watcher's look only knows the head moved: the old pass is not green.
  watcher.insert(QStringLiteral("prChecks"), QString());
  app_->setGitInfoForTest(id, watcher);
  ci = app_->ciOf(id);
  EXPECT_EQ(ci.value(QStringLiteral("state")).toString(), QStringLiteral("unknown"));
  EXPECT_TRUE(ci.value(QStringLiteral("stale")).toBool());
  EXPECT_EQ(ci.value(QStringLiteral("staleState")).toString(), QStringLiteral("success"));
  EXPECT_EQ(app_->mrOf(app_->taskById(id)).value(QStringLiteral("ci")).toString(), QStringLiteral("unknown"));
}

}  // namespace trackerwrites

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
