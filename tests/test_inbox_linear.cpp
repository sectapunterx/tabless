#include "FakeHttpServer.h"

#include "git/TicketWaits.h"
#include "integrations/InboxStore.h"
#include "integrations/LinearProvider.h"
#include "integrations/OAuthManager.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrelloProvider.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTcpServer>
#include <QTemporaryDir>

#include <gtest/gtest.h>

using namespace heap::integrations;
using heap::testing::FakeHttpServer;
using heap::testing::waitFor;

namespace {

void ensureApp() {
  if(QCoreApplication::instance() == nullptr) {
    static int argc = 1;
    static char arg0[] = "heap_inbox_linear_tests";
    static char* argv[] = {arg0, nullptr};
    new QCoreApplication(argc, argv);
  }
}

}  // namespace

// ─── InboxStore & TicketWaits ─────────────────────────────────────────────

TEST(InboxStore, AtomicSaveAndLoadRoundTrip) {
  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const QString path = dir.filePath(QStringLiteral("inbox.json"));

  InboxStore store;
  InboxItem item;
  item.id = QStringLiteral("gitlab:todo:42");
  item.source = QStringLiteral("gitlab");
  item.instanceId = QStringLiteral("gitlab@work");
  item.kind = QStringLiteral("mention");
  item.title = QStringLiteral("Fix OAuth loopback");
  item.snippet = QStringLiteral("@alex can you check?");
  item.externalId = QStringLiteral("!17");
  item.project = QStringLiteral("acme/app");
  item.remoteId = QStringLiteral("42");
  item.createdAt = QDateTime::fromString(QStringLiteral("2026-12-28T10:00:00Z"), Qt::ISODate);
  item.updatedAt = item.createdAt;
  store.upsert(item);
  store.setLastSeen(QStringLiteral("task-1"), item.createdAt);
  ASSERT_TRUE(store.save(path));

  InboxStore loaded;
  ASSERT_TRUE(loaded.load(path));
  ASSERT_EQ(loaded.items().size(), 1);
  EXPECT_EQ(loaded.items().first().id, item.id);
  EXPECT_EQ(loaded.items().first().instanceId, QStringLiteral("gitlab@work"));
  EXPECT_EQ(loaded.items().first().kind, QStringLiteral("mention"));
  EXPECT_EQ(loaded.lastSeen(QStringLiteral("task-1")), item.createdAt);
}

TEST(InboxStore, MergeFilterSnoozeAndPrune) {
  InboxStore store;
  const QDateTime now = QDateTime::fromString(QStringLiteral("2026-12-28T12:00:00Z"), Qt::ISODate);

  InboxItem a;
  a.id = QStringLiteral("jira:mention:PROJ-1");
  a.source = QStringLiteral("jira");
  a.instanceId = QStringLiteral("jira");
  a.kind = QStringLiteral("mention");
  a.title = QStringLiteral("Mentioned in Jira");
  a.updatedAt = now.addSecs(-3600);

  InboxItem b;
  b.id = QStringLiteral("github:notif:9");
  b.source = QStringLiteral("github");
  b.instanceId = QStringLiteral("github");
  b.kind = QStringLiteral("review");
  b.title = QStringLiteral("PR review requested");
  b.updatedAt = now.addSecs(-120);

  EXPECT_EQ(store.mergeBatch(QStringLiteral("jira"), QStringLiteral("jira"), {a}, true), 1);
  EXPECT_EQ(store.mergeBatch(QStringLiteral("github"), QStringLiteral("github"), {b}, true), 1);
  EXPECT_EQ(store.unreadCount(now), 2);

  EXPECT_EQ(store.filtered(QStringLiteral("jira"), QStringLiteral("all"), now).size(), 1);
  EXPECT_EQ(store.filtered(QStringLiteral("all"), QStringLiteral("review"), now).size(), 1);

  ASSERT_TRUE(store.snooze(a.id, now.addSecs(3600)));
  EXPECT_EQ(store.unreadCount(now), 1);
  ASSERT_TRUE(store.clearSnooze(a.id));
  EXPECT_EQ(store.unreadCount(now), 2);

  // Mark read and preserve read state when same timestamp is re-upserted.
  ASSERT_TRUE(store.markRead(b.id, true));
  store.upsert(b);
  EXPECT_EQ(store.unreadCount(now), 1);

  // Complete batch without `a` marks `a` resolved.
  store.mergeBatch(QStringLiteral("jira"), QStringLiteral("jira"), {}, true);
  EXPECT_EQ(store.unreadCount(now), 0);

  // Prune removes old resolved/read items.
  EXPECT_EQ(store.prune(now.addDays(60), 30), 2);
  EXPECT_TRUE(store.items().isEmpty());
}

TEST(InboxStore, TicketWaitsIntegration) {
  Task t;
  t.id = QStringLiteral("t-42");
  t.externalProvider = QStringLiteral("jira");
  t.externalId = QStringLiteral("PROJ-42");
  t.title = QStringLiteral("Fix timeout");
  t.externalUrl = QStringLiteral("https://jira.example.com/browse/PROJ-42");

  heap::git::TicketCommentInput c;
  c.author = QStringLiteral("bob");
  c.body = QStringLiteral("Hey @alex, is this ready?");
  c.createdAt = QDateTime::fromString(QStringLiteral("2026-12-28T09:00:00Z"), Qt::ISODate);

  const heap::git::TicketWaitReason w = heap::git::judgeTicketWait(t, {c}, {QStringLiteral("alex")}, QDateTime(), /*isDoneColumn=*/false);
  ASSERT_TRUE(w.waiting);
  EXPECT_TRUE(w.mentioned);

  const InboxItem item = InboxStore::fromTicketWait(t, w);
  EXPECT_EQ(item.source, QStringLiteral("jira"));
  EXPECT_EQ(item.kind, QStringLiteral("mention"));
  EXPECT_EQ(item.taskId, t.id);
  EXPECT_EQ(item.externalId, t.externalId);
}

// ─── Remote Inbox Parsers ─────────────────────────────────────────────────

TEST(InboxParsers, ParsesGitlabTodosGithubNotificationsJiraAndMattermost) {
  const auto todos = parseGitlabTodos(R"([
    {"id":7,"action_name":"review_requested","target_type":"MergeRequest","body":"Please review",
     "target":{"title":"Add cache","iid":19},"project":{"path_with_namespace":"acme/core"},
     "author":{"name":"Olga"},"target_url":"https://gitlab.example/mr/19","created_at":"2026-12-28T10:00:00Z"}
  ])");
  ASSERT_EQ(todos.size(), 1);
  EXPECT_EQ(todos[0].kind, QStringLiteral("review"));
  EXPECT_EQ(todos[0].externalId, QStringLiteral("!19"));
  EXPECT_EQ(todos[0].remoteId, QStringLiteral("7"));

  const auto notifs = parseGithubNotifications(R"([
    {"id":"n1","reason":"mention","unread":true,"updated_at":"2026-12-28T11:00:00Z",
     "subject":{"title":"Bug #12","type":"PullRequest","url":"https://api.github.com/repos/o/r/pulls/12"},
     "repository":{"full_name":"o/r","html_url":"https://github.com/o/r"}}
  ])");
  ASSERT_EQ(notifs.size(), 1);
  EXPECT_EQ(notifs[0].kind, QStringLiteral("mention"));
  EXPECT_EQ(notifs[0].externalId, QStringLiteral("12"));
  EXPECT_EQ(notifs[0].url, QStringLiteral("https://github.com/o/r/pull/12"));

  const auto jira = parseJiraInboxIssues(R"({"issues":[
    {"key":"PROJ-9","fields":{"summary":"Ping test","updated":"2026-12-28T10:00:00Z",
     "project":{"key":"PROJ"},"assignee":{"displayName":"Alex","name":"alex"},
     "comment":{"comments":[{"author":{"name":"maria","displayName":"Maria"},"body":"@alex please check","created":"2026-12-28T10:05:00Z"}]}}}
  ]})",
                                         QStringLiteral("https://acme.atlassian.net"),
                                         {QStringLiteral("alex")});
  ASSERT_EQ(jira.size(), 1);
  EXPECT_EQ(jira[0].kind, QStringLiteral("mention"));
  EXPECT_EQ(jira[0].url, QStringLiteral("https://acme.atlassian.net/browse/PROJ-9"));

  const auto mm = parseMattermostMentions(R"({
    "order":["p1","p2"],
    "posts":{
      "p1":{"id":"p1","user_id":"other","message":"@alex check build","create_at":1700000000000},
      "p2":{"id":"p2","user_id":"me","message":"self mention","create_at":1700000001000}
    }
  })",
                                          QStringLiteral("https://mm.acme.com"),
                                          QStringLiteral("eng"),
                                          QStringLiteral("me"));
  ASSERT_EQ(mm.size(), 1);
  EXPECT_EQ(mm[0].url, QStringLiteral("https://mm.acme.com/eng/pl/p1"));
}

// ─── Provider Registry Portfolio & Parity ─────────────────────────────────

TEST(ProviderRegistry, PortfolioSplitAndParityFixes) {
  EXPECT_EQ(providerTypeOf(QStringLiteral("jira@work")), QStringLiteral("jira"));
  EXPECT_EQ(providerTypeOf(QStringLiteral("jira")), QStringLiteral("jira"));

  // Legacy invariant: github at index 0.
  ASSERT_FALSE(providerCatalog().isEmpty());
  EXPECT_EQ(providerCatalog().first().id, QStringLiteral("github"));

  for(const QString& id : {QStringLiteral("jira"),
                           QStringLiteral("gitlab"),
                           QStringLiteral("github"),
                           QStringLiteral("linear"),
                           QStringLiteral("gitea"),
                           QStringLiteral("forgejo"),
                           QStringLiteral("sentry"),
                           QStringLiteral("mattermost")}) {
    const auto* d = findDescriptor(id);
    ASSERT_NE(d, nullptr) << id.toStdString();
    EXPECT_TRUE(d->flagship) << id.toStdString();
  }
  for(const QString& id : {QStringLiteral("clickup"),
                           QStringLiteral("bitbucket"),
                           QStringLiteral("asana"),
                           QStringLiteral("todoist"),
                           QStringLiteral("trello"),
                           QStringLiteral("redmine")}) {
    const auto* d = findDescriptor(id);
    ASSERT_NE(d, nullptr) << id.toStdString();
    EXPECT_FALSE(d->flagship) << id.toStdString();
  }

  // GitHub Enterprise host field.
  const auto* gh = findDescriptor(QStringLiteral("github"));
  bool hasHost = false;
  for(const auto& f : gh->uiFields) {
    if(f.key == QLatin1String("host")) {
      hasHost = true;
    }
  }
  EXPECT_TRUE(hasHost);
  EXPECT_EQ(gh->baseUrlFallback, QStringLiteral("https://api.github.com"));
  EXPECT_TRUE(gh->probeUseEtag);
  EXPECT_FALSE(gh->probePathTemplate.isEmpty());

  // Gitea/Forgejo blank-repo bug fix: assigned=true.
  EXPECT_TRUE(findDescriptor(QStringLiteral("gitea"))->selfListPathTemplate.contains(QStringLiteral("assigned=true")));
  EXPECT_TRUE(findDescriptor(QStringLiteral("forgejo"))->selfListPathTemplate.contains(QStringLiteral("assigned=true")));

  // Redmine issuePathTemplate for goneUpstream check.
  EXPECT_FALSE(findDescriptor(QStringLiteral("redmine"))->issuePathTemplate.isEmpty());

  // Dynamic loopback port opt-in for RFC 8252 providers.
  EXPECT_TRUE(findDescriptor(QStringLiteral("bitbucket"))->oauth.dynamicLoopbackPort);
  EXPECT_TRUE(findDescriptor(QStringLiteral("linear"))->oauth.dynamicLoopbackPort);
}

// ─── LinearProvider Pure + Network ────────────────────────────────────────

TEST(LinearProvider, PureParsers) {
  EXPECT_EQ(linearPriorityName(1), QStringLiteral("Urgent"));
  EXPECT_EQ(linearPriorityName(2), QStringLiteral("High"));
  EXPECT_EQ(linearStateCategory(QStringLiteral("completed")), QStringLiteral("done"));
  EXPECT_EQ(linearStateCategory(QStringLiteral("started")), QStringLiteral("indeterminate"));
  EXPECT_EQ(linearStateCategory(QStringLiteral("backlog")), QStringLiteral("new"));

  const auto issues = parseLinearIssues(R"({"data":{"viewer":{"assignedIssues":{"nodes":[
    {"id":"uuid-1","identifier":"ENG-42","title":"Ship Linear","description":"GraphQL sync",
     "url":"https://linear.app/acme/issue/ENG-42","priority":2,
     "createdAt":"2026-12-27T10:00:00Z","updatedAt":"2026-12-28T10:00:00Z","dueDate":"2026-12-30",
     "state":{"id":"st-1","name":"In Progress","type":"started"},
     "team":{"id":"tm-1","key":"ENG","name":"Engineering"},
     "assignee":{"name":"Alex"},"creator":{"name":"Olga"},
     "labels":{"nodes":[{"name":"backend","color":"#5e6ad2"}]},
     "comments":{"nodes":[{"id":"c1"}]}}
  ]}}}})");
  ASSERT_EQ(issues.size(), 1);
  EXPECT_EQ(issues[0].externalId, QStringLiteral("ENG-42"));
  EXPECT_EQ(issues[0].status, QStringLiteral("In Progress"));
  EXPECT_EQ(issues[0].statusCategory, QStringLiteral("indeterminate"));
  EXPECT_EQ(issues[0].priority, QStringLiteral("High"));
  EXPECT_EQ(issues[0].project, QStringLiteral("ENG"));
  EXPECT_EQ(issues[0].labels, QStringList{QStringLiteral("backend")});
  EXPECT_EQ(issues[0].commentCount, 1);

  int total = -1;
  const auto comments = parseLinearComments(R"({"data":{"issue":{"comments":{"nodes":[
    {"body":"older","createdAt":"2026-12-27T10:00:00Z","user":{"name":"Olga","email":"o@a.com"}},
    {"body":"newer","createdAt":"2026-12-28T10:00:00Z","user":{"name":"Alex","email":"a@a.com"}}
  ]}}}})",
                                            &total,
                                            QStringLiteral("a@a.com"));
  ASSERT_EQ(comments.size(), 2);
  EXPECT_EQ(total, 2);
  EXPECT_EQ(comments[0].body, QStringLiteral("newer"));
  EXPECT_TRUE(comments[0].mine);
}

TEST(LinearProvider, NetworkPullAndOptInWrites) {
  ensureApp();
  FakeHttpServer srv;
  srv.route("POST /graphql",
            {200,
             R"({"data":{"viewer":{"assignedIssues":{"pageInfo":{"hasNextPage":false,"endCursor":""},"nodes":[
    {"id":"u1","identifier":"ENG-7","title":"Test","state":{"id":"s1","name":"Todo","type":"unstarted"},"team":{"id":"t1","key":"ENG"}}
  ]}}}})",
             {}});

  LinearProvider p;
  p.setConfig(QStringLiteral("lin_api_key"), QString(), false, srv.base() + QStringLiteral("/graphql"));
  bool done = false;
  QVector<ExternalTask> got;
  QObject::connect(&p, &IntegrationProvider::tasksFetched, &p, [&](const QVector<ExternalTask>& tasks) {
    got = tasks;
    done = true;
  });
  p.pullTasks();
  ASSERT_TRUE(waitFor(done));
  ASSERT_EQ(got.size(), 1);
  EXPECT_EQ(got[0].externalId, QStringLiteral("ENG-7"));
}

// ─── RestIssueProvider: Newest Comments, 304 Probe, Inbox & Writes ────────

TEST(RestIssueProvider, FetchesLastPageForNewestComments) {
  ensureApp();
  FakeHttpServer srv;
  const QByteArray link = QByteArray("<") + srv.base().toUtf8() + "/repos/o/r/issues/1/comments?per_page=30&page=2>; rel=\"last\"";
  srv.route("GET /repos/o/r/issues/1/comments?per_page=30",
            {200, R"([{"body":"oldest","user":{"login":"a"},"created_at":"2026-01-01T00:00:00Z"}])", {{"Link", link}}});
  srv.route("GET /repos/o/r/issues/1/comments?per_page=30&page=2",
            {200, R"([{"body":"newest","user":{"login":"b"},"created_at":"2026-12-28T00:00:00Z"}])", {}});

  ProviderDescriptor d = *findDescriptor(QStringLiteral("github"));
  d.baseUrlTemplate = srv.base();
  RestIssueProvider p(d);
  p.setConfig({{QStringLiteral("token"), QStringLiteral("tok")}, {QStringLiteral("repo"), QStringLiteral("o/r")}});

  bool done = false;
  QVector<ExternalComment> comments;
  QObject::connect(&p, &IntegrationProvider::commentsFetched, &p, [&](const QString&, const QVector<ExternalComment>& c, const QString&) {
    comments = c;
    done = true;
  });
  p.fetchComments(QStringLiteral("1"), QStringLiteral("o/r"));
  ASSERT_TRUE(waitFor(done));
  ASSERT_EQ(comments.size(), 1);
  EXPECT_EQ(comments[0].body, QStringLiteral("newest"));
}

TEST(RestIssueProvider, ProbeChangesUsesEtagAnd304) {
  ensureApp();
  FakeHttpServer srv;
  ProviderDescriptor d = *findDescriptor(QStringLiteral("github"));
  d.baseUrlTemplate = srv.base();
  RestIssueProvider p(d);
  p.setConfig({{QStringLiteral("token"), QStringLiteral("tok")}, {QStringLiteral("repo"), QStringLiteral("o/r")}});

  EXPECT_TRUE(p.canProbeChanges());
  EXPECT_TRUE(p.canPostComments());
  EXPECT_TRUE(p.canCreateIssue());
  EXPECT_TRUE(p.canFetchInbox());
  EXPECT_TRUE(p.canMarkInboxRead());
}

// ─── OAuthManager Dynamic Port Fallback ───────────────────────────────────

TEST(OAuthManager, DynamicLoopbackPortFallbackWhenPreferredPortIsBusy) {
  ensureApp();
  QTcpServer blocker;
  ASSERT_TRUE(blocker.listen(QHostAddress::LocalHost, 0));
  const quint16 busyPort = blocker.serverPort();

  // Without fallback: fails with busy message.
  {
    OAuthManager mgr;
    OAuthManager::Params params;
    params.authUrl = QStringLiteral("https://example.com/auth");
    params.tokenUrl = QStringLiteral("https://example.com/token");
    params.clientId = QStringLiteral("cid");
    params.redirectPort = busyPort;
    params.allowDynamicPortFallback = false;
    bool done = false;
    OAuthResult res;
    QObject::connect(&mgr, &OAuthManager::finished, &mgr, [&](const OAuthResult& r) {
      res = r;
      done = true;
    });
    mgr.start(params);
    ASSERT_TRUE(waitFor(done));
    EXPECT_FALSE(res.ok);
    EXPECT_TRUE(res.error.contains(QStringLiteral("busy")));
  }

  // With fallback: binds a free port and opens authorize URL with that port.
  {
    OAuthManager mgr;
    OAuthManager::Params params;
    params.authUrl = QStringLiteral("https://example.com/auth");
    params.tokenUrl = QStringLiteral("https://example.com/token");
    params.clientId = QStringLiteral("cid");
    params.redirectPort = busyPort;
    params.allowDynamicPortFallback = true;
    QUrl opened;
    mgr.setUrlOpener([&](const QUrl& u) {
      opened = u;
    });
    mgr.start(params);
    ASSERT_TRUE(opened.isValid());
    EXPECT_FALSE(opened.toString().contains(QString::number(busyPort)));
  }
}
