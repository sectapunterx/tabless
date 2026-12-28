#include "integrations/GithubProvider.h"
#include "integrations/GitlabProvider.h"
#include "integrations/JiraProvider.h"
#include "integrations/LinearProvider.h"
#include "integrations/OAuthClients.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrelloProvider.h"

namespace heap::integrations {

namespace {

// ── Baked-in OAuth app credentials ──────────────────────────────────────────
// One-click "Connect with browser" needs an OAuth app registered with each
// provider; only the maintainer can create those. Public client IDs are
// committed in OAuthClients.h; the secrets some providers insist on come from
// the release workflow. Register the redirect URI reported by
// OAuthManager::redirectUri() (http://127.0.0.1:51789/). See docs/INTEGRATIONS.md.
//
// An empty value falls back to manual entry under Advanced (still works, just
// not one-click), which is what local builds and forks get.
constexpr const char* kGithubClientId = HEAP_OAUTH_GITHUB_CLIENT_ID;
constexpr const char* kGithubClientSecret = HEAP_OAUTH_GITHUB_CLIENT_SECRET;
constexpr const char* kGitlabClientId = HEAP_OAUTH_GITLAB_CLIENT_ID;

// ── ParseFn adapters: the tested GitHub/GitLab parsers ignore baseUrl ──
QVector<ExternalTask> githubParse(const QByteArray& body, const QString&) {
  return parseGithubIssues(body);
}

QVector<ExternalTask> gitlabParse(const QByteArray& body, const QString&) {
  return parseGitlabIssues(body);
}

QVector<ExternalTask> gitlabMergeRequestParse(const QByteArray& body, const QString&) {
  return parseGitlabMergeRequests(body);
}

QVector<ExternalTask> githubPullParse(const QByteArray& body, const QString&) {
  return parseGithubPulls(body);
}

// GitLab merge requests by role (APP-242): open ones, and the ones updated
// lately whatever their state, so a merged one moves its card to Done.
QVector<ReviewList> gitlabReviewLists() {
  const QString project = QStringLiteral("/api/v4/projects/{projectId:enc}/merge_requests?per_page=100&");
  const QString self = QStringLiteral("/api/v4/merge_requests?per_page=100&");
  const QString open = QStringLiteral("&state=opened");
  const QString recent = QStringLiteral("&state=all&updated_after={since:enc}");
  QVector<ReviewList> out;
  const QList<QPair<QString, QString>> roles = {
      {QStringLiteral("author"), QStringLiteral("scope=created_by_me")},
      {QStringLiteral("assignee"), QStringLiteral("scope=assigned_to_me")},
      {QStringLiteral("reviewer"), QStringLiteral("scope=all&reviewer_username={me:enc}")},
  };
  for(const auto& [role, filter] : roles) {
    const bool login = role == QLatin1String("reviewer");
    out.append({role, project + filter + open, self + filter + open, login});
    out.append({role, project + filter + recent, self + filter + recent, login});
  }
  return out;
}

// GitHub pull requests by role, through the search API: it is the one
// endpoint that answers "mine" across repositories (APP-242).
QVector<ReviewList> githubReviewLists() {
  const QString search = QStringLiteral("/search/issues?per_page=100&q=is:pr+");
  const QString open = QStringLiteral("+is:open");
  const QString recent = QStringLiteral("+is:closed+updated:%3E={sinceDate}");
  const QString repo = QStringLiteral("+repo:{repo}");
  QVector<ReviewList> out;
  const QList<QPair<QString, QString>> roles = {
      {QStringLiteral("author"), QStringLiteral("author:@me")},
      {QStringLiteral("assignee"), QStringLiteral("assignee:@me")},
      {QStringLiteral("reviewer"), QStringLiteral("review-requested:@me")},
      {QStringLiteral("reviewer"), QStringLiteral("reviewed-by:@me")},
  };
  for(const auto& [role, filter] : roles) {
    out.append({role, search + filter + open + repo, search + filter + open, false});
    out.append({role, search + filter + recent + repo, search + filter + recent, false});
  }
  return out;
}

FieldSpec secret(QString key, QString label, QString placeholder = QStringLiteral("***")) {
  return FieldSpec{std::move(key), std::move(label), std::move(placeholder), /*mono*/ true, /*secret*/ true};
}

FieldSpec plain(QString key, QString label, QString placeholder, bool mono = false) {
  return FieldSpec{std::move(key), std::move(label), std::move(placeholder), mono, /*secret*/ false};
}

// Fill in an OAuthConfig for a provider that needs a client secret: they all
// refuse public/PKCE-only clients, so one-click only lights up in a build that
// carries the CI credentials (see OAuthClients.h).
OAuthConfig confidentialOAuth(
    const char* clientId, const char* clientSecret, QString authUrl, QString tokenUrl, QString scope, TokenStyle style) {
  OAuthConfig o;
  o.supported = true;
  o.authUrl = std::move(authUrl);
  o.tokenUrl = std::move(tokenUrl);
  o.scope = std::move(scope);
  o.usePkce = false;
  o.needsSecret = true;
  o.tokenStyle = style;
  o.clientId = QString::fromLatin1(clientId);
  o.clientSecret = QString::fromLatin1(clientSecret);
  return o;
}

// A provider that accepts a public client: PKCE stands in for the secret, so
// there is nothing confidential to ship. The client ID is public by design —
// it travels in every authorize URL the user's browser sends — so it is
// committed in OAuthClients.h rather than injected from CI, and browser
// sign-in therefore works in a local build and in a fork, not only in a
// release made with the CI credentials.
OAuthConfig publicOAuth(const char* clientId, QString authUrl, QString tokenUrl, QString scope, TokenStyle style) {
  OAuthConfig o;
  o.supported = true;
  o.authUrl = std::move(authUrl);
  o.tokenUrl = std::move(tokenUrl);
  o.scope = std::move(scope);
  o.usePkce = true;
  o.needsSecret = false;
  o.tokenStyle = style;
  o.clientId = QString::fromLatin1(clientId);
  return o;
}

// The pair of Advanced fields a provider needs when its OAuth app is
// registered by the user rather than shipped with the build.
QVector<FieldSpec> oauthAppFields() {
  return {plain(QStringLiteral("clientId"), QStringLiteral("OAuth client ID"), QStringLiteral("for browser sign-in"), true),
          secret(QStringLiteral("clientSecret"), QStringLiteral("OAuth client secret"))};
}

// The same, for a public client: offering a secret field there would ask for
// something the provider does not have and will not accept.
QVector<FieldSpec> publicOAuthAppFields() {
  return {plain(QStringLiteral("clientId"), QStringLiteral("OAuth client ID"), QStringLiteral("for browser sign-in"), true)};
}

ProviderDescriptor github() {
  ProviderDescriptor d;
  d.id = QStringLiteral("github");
  d.displayName = QStringLiteral("GitHub");
  d.color = QStringLiteral("#5a6371");
  d.icon = QStringLiteral("GH");
  d.descKey = QStringLiteral("settings.int.github.desc");
  d.flagship = true;
  d.uiFields = {plain(QStringLiteral("host"), QStringLiteral("Host (Enterprise)"), QStringLiteral("https://api.github.com")),
                plain(QStringLiteral("repo"), QStringLiteral("Repo"), QStringLiteral("org/name"), true),
                secret(QStringLiteral("token"), QStringLiteral("Access token")),
                plain(QStringLiteral("clientId"), QStringLiteral("OAuth client ID"), QStringLiteral("Iv1.… (for browser sign-in)"), true),
                secret(QStringLiteral("clientSecret"), QStringLiteral("OAuth client secret")),
                plain(QStringLiteral("branchTemplate"), QStringLiteral("Branch template"), QStringLiteral("feature/{id}-{slug}"), true)};
  // repo and host are optional: blank pulls issues assigned to the signed-in user on github.com.
  d.requiredKeys = {QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token"), QStringLiteral("clientSecret")};
  d.baseUrlTemplate = QStringLiteral("{host}");
  d.baseUrlFallback = QStringLiteral("https://api.github.com");
  d.auth.kind = AuthKind::HeaderToken;
  d.auth.tokenPrefix = "token ";
  d.auth.extraHeaders = {{"Accept", "application/vnd.github+json"}, {"X-GitHub-Api-Version", "2022-11-28"}};
  d.listPathTemplate = QStringLiteral("/repos/{repo}/issues?state=all&per_page=100");
  d.selfListPathTemplate = QStringLiteral("/issues?filter=assigned&state=all&per_page=100");
  // 100 per page is the API maximum, so a repo past that needs the walk.
  d.paging.style = PageStyle::LinkHeader;
  d.scopeKey = QStringLiteral("repo");
  d.parser = githubParse;
  // GitHub OAuth Apps can't do PKCE and would need a client secret for the web
  // flow (unsafe to embed in OSS). Use the Device Authorization Grant instead:
  // client ID only, no secret. Requires "Enable Device Flow" on the OAuth App.
  d.oauth = {true,
             QStringLiteral("https://github.com/login/oauth/authorize"),
             QStringLiteral("https://github.com/login/oauth/access_token"),
             QStringLiteral("repo"),
             false,
             QString::fromLatin1(kGithubClientId),
             QString::fromLatin1(kGithubClientSecret)};
  d.oauth.flow = OAuthFlow::Device;
  d.oauth.deviceFlow = true;
  d.oauth.deviceAuthUrl = QStringLiteral("https://github.com/login/device/code");
  // Read-only comments (HEAP-117). No sort parameter, so oldest-first.
  d.commentsPathTemplate = QStringLiteral("/repos/{repo}/issues/{externalId}/comments?per_page=30");
  d.comments.author = QStringLiteral("user.login");
  d.comments.body = QStringLiteral("body");
  d.comments.createdAt = QStringLiteral("created_at");
  d.comments.url = QStringLiteral("html_url");
  d.comments.newestLast = true;
  d.pushMethod = QStringLiteral("PATCH");
  d.pushPathTemplate = QStringLiteral("/repos/{repo}/issues/{externalId}");
  d.pushBodyTemplate = R"({"state":"{state}"})";
  d.pushMap = githubStateForColumn;
  d.postCommentPathTemplate = QStringLiteral("/repos/{repo}/issues/{externalId}/comments");
  d.createIssuePathTemplate = QStringLiteral("/repos/{repo}/issues");
  d.probePathTemplate = QStringLiteral("/repos/{repo}/issues?since={since:enc}&sort=updated&direction=desc&per_page=1");
  d.probeSelfPathTemplate = QStringLiteral("/issues?filter=assigned&since={since:enc}&sort=updated&direction=desc&per_page=1");
  d.probeUpdatedField = QStringLiteral("updated_at");
  d.probeUseEtag = true;
  d.inboxStyle = QStringLiteral("github");
  d.issuePathTemplate = QStringLiteral("/repos/{repo}/issues/{externalId}");
  d.selfUserPath = QStringLiteral("/user");
  d.selfLoginKey = QStringLiteral("login");
  // Pull requests only when switched on ("pullRequests": "true"): until then
  // the issue list skips them, as it always has (APP-242).
  d.reviewLists = githubReviewLists();
  d.reviewParser = githubPullParse;
  d.reviewEnabledKey = QStringLiteral("pullRequests");
  d.reviewRolesKey = QStringLiteral("prRoles");
  d.ciStyle = QStringLiteral("github");
  d.reviewRolesDefault = {QStringLiteral("assignee"), QStringLiteral("reviewer")};
  return d;
}

ProviderDescriptor gitlab() {
  ProviderDescriptor d;
  d.id = QStringLiteral("gitlab");
  d.displayName = QStringLiteral("GitLab");
  d.color = QStringLiteral("#e2683c");
  d.icon = QStringLiteral("▲");
  d.descKey = QStringLiteral("settings.int.gitlab.desc");
  d.flagship = true;
  d.uiFields = {plain(QStringLiteral("host"), QStringLiteral("Host"), QStringLiteral("https://gitlab.com")),
                plain(QStringLiteral("projectId"), QStringLiteral("Project"), QStringLiteral("12345 or group/name"), true),
                secret(QStringLiteral("token"), QStringLiteral("Access token")),
                plain(QStringLiteral("clientId"), QStringLiteral("OAuth application ID"), QStringLiteral("for browser sign-in"), true)};
  // host defaults to gitlab.com and projectId is optional (blank = my issues).
  d.requiredKeys = {QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token")};
  d.baseUrlTemplate = QStringLiteral("{host}");
  d.baseUrlFallback = QStringLiteral("https://gitlab.com");
  d.auth.kind = AuthKind::CustomHeader;
  d.auth.headerName = "PRIVATE-TOKEN";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  // with_labels_details turns the labels array into {name, color} objects so a
  // pulled chip keeps the colour the project gave it.
  d.listPathTemplate = QStringLiteral("/api/v4/projects/{projectId:enc}/issues?per_page=100&scope=all&with_labels_details=true");
  d.selfListPathTemplate = QStringLiteral("/api/v4/issues?scope=assigned_to_me&per_page=100&with_labels_details=true");
  d.paging.style = PageStyle::LinkHeader;
  d.scopeKey = QStringLiteral("projectId");
  d.parser = gitlabParse;
  // GitLab supports OAuth 2.0 with PKCE (no secret needed).
  d.oauth = {true,
             QStringLiteral("{host}/oauth/authorize"),
             QStringLiteral("{host}/oauth/token"),
             QStringLiteral("api"),
             true,
             QString::fromLatin1(kGitlabClientId),
             QString()};
  // Read-only comments (HEAP-117). GitLab calls them notes and mixes in
  // machine-generated ones ("changed the description"), flagged system=true.
  d.commentsPathTemplate =
      QStringLiteral("/api/v4/projects/{projectId:enc}/issues/{externalId}/notes?sort=desc&order_by=created_at&per_page=30");
  d.comments.author = QStringLiteral("author.username");
  d.comments.body = QStringLiteral("body");
  d.comments.createdAt = QStringLiteral("created_at");
  d.comments.skipIfTrue = QStringLiteral("system");
  // Notes have no web URL of their own; the issue page anchors each one.
  d.comments.anchorId = QStringLiteral("id");
  d.comments.anchorPrefix = QStringLiteral("#note_");
  d.pushMethod = QStringLiteral("PUT");
  d.pushPathTemplate = QStringLiteral("/api/v4/projects/{projectId:enc}/issues/{externalId}?state_event={state}");
  d.pushMap = gitlabStateEventForColumn;
  d.postCommentPathTemplate = QStringLiteral("/api/v4/projects/{projectId:enc}/issues/{externalId}/notes");
  d.createIssuePathTemplate = QStringLiteral("/api/v4/projects/{projectId:enc}/issues");
  d.probePathTemplate =
      QStringLiteral("/api/v4/projects/{projectId:enc}/issues?updated_after={since:enc}&order_by=updated_at&sort=desc&per_page=1");
  d.probeSelfPathTemplate =
      QStringLiteral("/api/v4/issues?scope=assigned_to_me&updated_after={since:enc}&order_by=updated_at&sort=desc&per_page=1");
  d.probeUpdatedField = QStringLiteral("updated_at");
  d.inboxStyle = QStringLiteral("gitlab");
  d.issuePathTemplate = QStringLiteral("/api/v4/projects/{projectId:enc}/issues/{externalId}");
  d.selfUserPath = QStringLiteral("/api/v4/user");
  d.selfLoginKey = QStringLiteral("username");
  // Merge requests (APP-242), read-only: assigned to me and where I review,
  // unless "mrRoles" says otherwise ("author,assignee,reviewer"; "" = none).
  // read_api is enough for all of it.
  d.reviewLists = gitlabReviewLists();
  d.reviewParser = gitlabMergeRequestParse;
  d.reviewRolesKey = QStringLiteral("mrRoles");
  d.ciStyle = QStringLiteral("gitlab");
  d.reviewRolesDefault = {QStringLiteral("assignee"), QStringLiteral("reviewer")};
  return d;
}

// Gitea and Forgejo share the same REST API (Forgejo is a Gitea fork). Only the
// card identity and default host differ.
ProviderDescriptor giteaLike(const QString& id,
                             const QString& name,
                             const QString& color,
                             const QString& icon,
                             const QString& descKey,
                             const QString& hostPlaceholder) {
  ProviderDescriptor d;
  d.id = id;
  d.displayName = name;
  d.color = color;
  d.icon = icon;
  d.descKey = descKey;
  d.flagship = true;
  d.uiFields = {plain(QStringLiteral("host"), QStringLiteral("Host"), hostPlaceholder),
                plain(QStringLiteral("repo"), QStringLiteral("Repo"), QStringLiteral("owner/name"), true),
                secret(QStringLiteral("token"), QStringLiteral("Access token")),
                plain(QStringLiteral("clientId"), QStringLiteral("OAuth client ID"), QStringLiteral("for browser sign-in"), true)};
  // repo optional: blank pulls issues across repos the user can access.
  d.requiredKeys = {QStringLiteral("host"), QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token")};
  d.baseUrlTemplate = QStringLiteral("{host}");
  d.auth.kind = AuthKind::HeaderToken;
  d.auth.tokenPrefix = "token ";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  d.listPathTemplate = QStringLiteral("/api/v1/repos/{repo}/issues?state=all&type=issues&limit=50");
  d.selfListPathTemplate = QStringLiteral("/api/v1/repos/issues/search?state=all&type=issues&assigned=true&limit=50");
  d.paging.style = PageStyle::LinkHeader;
  d.scopeKey = QStringLiteral("repo");
  // Gitea/Forgejo support OAuth 2.0 with PKCE.
  d.oauth = {true,
             QStringLiteral("{host}/login/oauth/authorize"),
             QStringLiteral("{host}/login/oauth/access_token"),
             QStringLiteral("read:issue write:issue read:user"),
             true};
  d.fields.id = QStringLiteral("number");
  d.fields.title = QStringLiteral("title");
  d.fields.body = QStringLiteral("body");
  d.fields.status = QStringLiteral("state");
  d.fields.url = QStringLiteral("html_url");
  d.fields.updatedAt = QStringLiteral("updated_at");
  d.fields.labels = QStringLiteral("labels");
  d.fields.labelNameKey = QStringLiteral("name");
  d.fields.labelColorKey = QStringLiteral("color");
  d.fields.assignee = QStringLiteral("assignees.0.login|assignee.login");
  d.fields.author = QStringLiteral("user.login");
  d.fields.createdAt = QStringLiteral("created_at");
  d.fields.dueAt = QStringLiteral("due_date");
  d.fields.commentCount = QStringLiteral("comments");
  d.fields.project = QStringLiteral("repository.full_name");
  d.fields.milestone = QStringLiteral("milestone.title");
  // Read-only comments (HEAP-117), same shape as GitHub's.
  d.commentsPathTemplate = QStringLiteral("/api/v1/repos/{repo}/issues/{externalId}/comments?limit=30");
  d.comments.author = QStringLiteral("user.login");
  d.comments.body = QStringLiteral("body");
  d.comments.createdAt = QStringLiteral("created_at");
  d.comments.url = QStringLiteral("html_url");
  d.comments.newestLast = true;
  d.pushMethod = QStringLiteral("PATCH");
  d.pushPathTemplate = QStringLiteral("/api/v1/repos/{repo}/issues/{externalId}");
  d.pushBodyTemplate = R"({"state":"{state}"})";
  d.pushMap = githubStateForColumn;  // Gitea state is "open"/"closed" like GitHub
  d.postCommentPathTemplate = QStringLiteral("/api/v1/repos/{repo}/issues/{externalId}/comments");
  d.createIssuePathTemplate = QStringLiteral("/api/v1/repos/{repo}/issues");
  d.issuePathTemplate = QStringLiteral("/api/v1/repos/{repo}/issues/{externalId}");
  d.selfUserPath = QStringLiteral("/api/v1/user");
  d.selfLoginKey = QStringLiteral("login");
  return d;
}

ProviderDescriptor redmine() {
  ProviderDescriptor d;
  d.id = QStringLiteral("redmine");
  d.displayName = QStringLiteral("Redmine");
  d.color = QStringLiteral("#b32024");
  d.icon = QStringLiteral("R");
  d.descKey = QStringLiteral("settings.int.redmine.desc");
  d.uiFields = {plain(QStringLiteral("host"), QStringLiteral("Host"), QStringLiteral("https://redmine.example.com")),
                secret(QStringLiteral("token"), QStringLiteral("API key"))};
  d.requiredKeys = {QStringLiteral("host"), QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token")};
  d.baseUrlTemplate = QStringLiteral("{host}");
  d.auth.kind = AuthKind::CustomHeader;
  d.auth.headerName = "X-Redmine-API-Key";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  d.listPathTemplate = QStringLiteral("/issues.json?assigned_to_id=me&status_id=open&limit=100");
  // No Link header and no cursor: step `offset` and stop on a short page.
  // pageSize must stay equal to the `limit` above.
  d.paging.style = PageStyle::Offset;
  d.paging.offsetParam = QStringLiteral("offset");
  d.paging.pageSize = 100;
  d.fields.arrayPointer = QStringLiteral("issues");
  d.fields.id = QStringLiteral("id");
  d.fields.title = QStringLiteral("subject");
  d.fields.body = QStringLiteral("description");
  d.fields.status = QStringLiteral("status.name");
  d.fields.priority = QStringLiteral("priority.name");
  d.fields.urlTemplate = QStringLiteral("{baseUrl}/issues/{id}");
  d.fields.updatedAt = QStringLiteral("updated_on");
  d.fields.assignee = QStringLiteral("assigned_to.name");
  d.fields.author = QStringLiteral("author.name");
  d.fields.createdAt = QStringLiteral("created_on");
  d.fields.dueAt = QStringLiteral("due_date");
  d.fields.issueType = QStringLiteral("tracker.name");
  d.fields.project = QStringLiteral("project.name");
  d.fields.milestone = QStringLiteral("fixed_version.name");
  // Closed issues vanish from status_id=open; look them up before marking goneUpstream.
  d.issuePathTemplate = QStringLiteral("/issues/{externalId}.json");
  // The journal (comment) count needs include=journals on a per-issue GET.
  return d;  // pull-only
}

ProviderDescriptor todoist() {
  ProviderDescriptor d;
  d.id = QStringLiteral("todoist");
  d.displayName = QStringLiteral("Todoist");
  d.color = QStringLiteral("#e44332");
  d.icon = QStringLiteral("T");
  d.descKey = QStringLiteral("settings.int.todoist.desc");
  d.uiFields = {secret(QStringLiteral("token"), QStringLiteral("API token"))};
  d.uiFields += oauthAppFields();
  d.requiredKeys = {QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token"), QStringLiteral("clientSecret")};
  d.baseUrlTemplate = QStringLiteral("https://api.todoist.com");
  d.auth.kind = AuthKind::HeaderToken;
  d.auth.tokenPrefix = "Bearer ";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  // Unified v1 API (REST v2 was retired). Active tasks come back under "results".
  d.listPathTemplate = QStringLiteral("/api/v1/tasks");
  // v1 pages with an opaque cursor handed back as `cursor`.
  d.paging.style = PageStyle::BodyNext;
  d.paging.bodyPath = QStringLiteral("next_cursor");
  d.paging.cursorParam = QStringLiteral("cursor");
  d.fields.arrayPointer = QStringLiteral("results");
  d.fields.id = QStringLiteral("id");
  d.fields.title = QStringLiteral("content");
  d.fields.body = QStringLiteral("description");
  // v1 renamed the completion flag; accept either spelling.
  d.fields.boolStatusField = QStringLiteral("is_completed|checked");
  d.fields.url = QStringLiteral("url");
  d.fields.updatedAt = QStringLiteral("updated_at");
  d.fields.createdAt = QStringLiteral("added_at|created_at");
  // The due object is a date, a floating datetime or a zoned datetime; the
  // timestamp parser tells a bare date from an instant by its length.
  d.fields.dueAt = QStringLiteral("due.datetime|due.date");
  d.fields.commentCount = QStringLiteral("note_count");
  d.fields.labels = QStringLiteral("labels");
  // Todoist's priority is 1–4, which StatusMap has no name for; mapping it
  // would resolve to the fallback and overwrite the user's own priority on
  // every pull. responsible_uid and project_id are ids, not names.
  // Todoist separates scopes with commas and issues a token that never expires,
  // so there is nothing to refresh. Sync is pull-only, hence a read-only scope.
  d.oauth = confidentialOAuth(HEAP_OAUTH_TODOIST_CLIENT_ID,
                              HEAP_OAUTH_TODOIST_CLIENT_SECRET,
                              QStringLiteral("https://todoist.com/oauth/authorize"),
                              QStringLiteral("https://todoist.com/oauth/access_token"),
                              QStringLiteral("data:read"),
                              TokenStyle::FormBody);
  d.oauth.scopeSeparator = QStringLiteral(",");
  // Todoist's allowlist documents "localhost is allowed", never the IP literal.
  d.oauth.redirectHost = QStringLiteral("localhost");
  return d;  // pull-only
}

ProviderDescriptor asana() {
  ProviderDescriptor d;
  d.id = QStringLiteral("asana");
  d.displayName = QStringLiteral("Asana");
  d.color = QStringLiteral("#f06a6a");
  d.icon = QStringLiteral("A");
  d.descKey = QStringLiteral("settings.int.asana.desc");
  d.uiFields = {secret(QStringLiteral("token"), QStringLiteral("Access token")),
                plain(QStringLiteral("workspace"), QStringLiteral("Workspace GID"), QStringLiteral("1200000000000000"), true)};
  d.uiFields += oauthAppFields();
  d.requiredKeys = {QStringLiteral("token"), QStringLiteral("workspace")};
  d.secretKeys = {QStringLiteral("token"), QStringLiteral("clientSecret")};
  d.baseUrlTemplate = QStringLiteral("https://app.asana.com");
  d.auth.kind = AuthKind::HeaderToken;
  d.auth.tokenPrefix = "Bearer ";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  // Asana returns only the fields named here. `tags` is deliberately absent:
  // the OAuth scopes below do not include tags:read, and an unscoped opt_field
  // fails the whole request rather than omitting that one field.
  d.listPathTemplate = QStringLiteral(
      "/api/1.0/tasks?assignee=me&workspace={workspace}&opt_fields=name,completed,permalink_url,notes,modified_at,created_at,"
      "due_on,due_at,assignee.name,created_by.name,projects.name,resource_subtype&limit=100");
  // Asana hands back an opaque token under next_page.offset, which goes
  // straight back as `offset` — it is a cursor, not an index.
  d.paging.style = PageStyle::BodyNext;
  d.paging.bodyPath = QStringLiteral("next_page.offset");
  d.paging.cursorParam = QStringLiteral("offset");
  d.fields.arrayPointer = QStringLiteral("data");
  d.fields.id = QStringLiteral("gid");
  d.fields.title = QStringLiteral("name");
  d.fields.body = QStringLiteral("notes");
  d.fields.boolStatusField = QStringLiteral("completed");
  d.fields.url = QStringLiteral("permalink_url");
  d.fields.updatedAt = QStringLiteral("modified_at");
  d.fields.createdAt = QStringLiteral("created_at");
  // due_at is the instant, due_on the all-day date; prefer the precise one.
  d.fields.dueAt = QStringLiteral("due_at|due_on");
  d.fields.assignee = QStringLiteral("assignee.name");
  d.fields.author = QStringLiteral("created_by.name");
  d.fields.project = QStringLiteral("projects.0.name");
  d.fields.issueType = QStringLiteral("resource_subtype");
  // Asana does support PKCE, but still wants the secret alongside it, and its
  // access token lives an hour — the refresh token is what keeps the session.
  d.oauth = confidentialOAuth(HEAP_OAUTH_ASANA_CLIENT_ID,
                              HEAP_OAUTH_ASANA_CLIENT_SECRET,
                              QStringLiteral("https://app.asana.com/-/oauth_authorize"),
                              QStringLiteral("https://app.asana.com/-/oauth_token"),
                              QStringLiteral("tasks:read projects:read workspaces:read users:read"),
                              TokenStyle::FormBody);
  d.oauth.usePkce = true;
  return d;  // pull-only
}

ProviderDescriptor clickup() {
  ProviderDescriptor d;
  d.id = QStringLiteral("clickup");
  d.displayName = QStringLiteral("ClickUp");
  d.color = QStringLiteral("#7b68ee");
  d.icon = QStringLiteral("U");
  d.descKey = QStringLiteral("settings.int.clickup.desc");
  d.uiFields = {secret(QStringLiteral("token"), QStringLiteral("API token")),
                plain(QStringLiteral("listId"), QStringLiteral("List ID"), QStringLiteral("901000000000"), true)};
  d.uiFields += oauthAppFields();
  d.requiredKeys = {QStringLiteral("token"), QStringLiteral("listId")};
  d.secretKeys = {QStringLiteral("token"), QStringLiteral("clientSecret")};
  d.baseUrlTemplate = QStringLiteral("https://api.clickup.com");
  d.auth.kind = AuthKind::CustomHeader;  // raw token in Authorization, no prefix
  d.auth.headerName = "Authorization";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  d.listPathTemplate = QStringLiteral("/api/v2/list/{listId}/task");
  // ClickUp pages by number from 0, 100 tasks to a page, with no way to ask
  // for more — so a short page is the last one.
  d.paging.style = PageStyle::Offset;
  d.paging.offsetParam = QStringLiteral("page");
  d.paging.offsetStep = 1;  // a page number, not a row offset
  d.paging.pageSize = 100;
  d.fields.arrayPointer = QStringLiteral("tasks");
  d.fields.id = QStringLiteral("id");
  d.fields.title = QStringLiteral("name");
  d.fields.body = QStringLiteral("description");
  d.fields.status = QStringLiteral("status.status");
  d.fields.priority = QStringLiteral("priority.priority");
  d.fields.url = QStringLiteral("url");
  // ClickUp timestamps are epoch milliseconds, as strings.
  d.fields.updatedAt = QStringLiteral("date_updated");
  d.fields.createdAt = QStringLiteral("date_created");
  d.fields.dueAt = QStringLiteral("due_date");
  d.fields.dueHasTimeField = QStringLiteral("due_date_time");
  d.fields.assignee = QStringLiteral("assignees.0.username");
  d.fields.author = QStringLiteral("creator.username");
  d.fields.project = QStringLiteral("list.name");
  d.fields.labels = QStringLiteral("tags");
  d.fields.labelNameKey = QStringLiteral("name");
  d.fields.labelColorKey = QStringLiteral("tag_bg");
  // ClickUp scopes the grant in its own consent screen rather than on the
  // authorize URL, and wants the exchange as JSON. Its token does not expire.
  d.oauth = confidentialOAuth(HEAP_OAUTH_CLICKUP_CLIENT_ID,
                              HEAP_OAUTH_CLICKUP_CLIENT_SECRET,
                              QStringLiteral("https://app.clickup.com/api"),
                              QStringLiteral("https://api.clickup.com/api/v2/oauth/token"),
                              QString(),
                              TokenStyle::JsonBody);
  return d;  // pull-only
}

ProviderDescriptor sentry() {
  ProviderDescriptor d;
  d.id = QStringLiteral("sentry");
  d.displayName = QStringLiteral("Sentry");
  d.color = QStringLiteral("#8d5494");
  d.icon = QStringLiteral("S");
  d.descKey = QStringLiteral("settings.int.sentry.desc");
  d.flagship = true;
  d.uiFields = {secret(QStringLiteral("token"), QStringLiteral("Auth token")),
                plain(QStringLiteral("org"), QStringLiteral("Org slug"), QStringLiteral("acme")),
                plain(QStringLiteral("project"), QStringLiteral("Project slug"), QStringLiteral("backend"))};
  d.uiFields += publicOAuthAppFields();
  d.requiredKeys = {QStringLiteral("token"), QStringLiteral("org"), QStringLiteral("project")};
  d.secretKeys = {QStringLiteral("token")};
  d.baseUrlTemplate = QStringLiteral("https://sentry.io");
  d.auth.kind = AuthKind::HeaderToken;
  d.auth.tokenPrefix = "Bearer ";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  d.listPathTemplate = QStringLiteral("/api/0/projects/{org}/{project}/issues/?query=is:unresolved&limit=50");
  // Sentry's cursor lives in a Link header, same shape as the forges'.
  d.paging.style = PageStyle::LinkHeader;
  d.fields.id = QStringLiteral("id");
  d.fields.title = QStringLiteral("title");
  d.fields.body = QStringLiteral("culprit");
  d.fields.status = QStringLiteral("status");
  d.fields.url = QStringLiteral("permalink");
  d.fields.updatedAt = QStringLiteral("lastSeen");
  d.fields.createdAt = QStringLiteral("firstSeen");
  d.fields.assignee = QStringLiteral("assignedTo.name");
  d.fields.commentCount = QStringLiteral("numComments");
  // Sentry has no issue type; its level (error/warning/…) is the closest thing.
  d.fields.issueType = QStringLiteral("level");
  d.fields.project = QStringLiteral("project.slug");
  // Sentry accepts a public client: no secret, PKCE instead. Its access token
  // lives 30 days and the refresh token rotates on every use with no grace
  // period — spend the same one twice and the grant is gone — so refreshes are
  // serialised per provider (AppController::m_refreshing).
  d.oauth = publicOAuth(HEAP_OAUTH_SENTRY_CLIENT_ID,
                        QStringLiteral("https://sentry.io/oauth/authorize/"),
                        QStringLiteral("https://sentry.io/oauth/token/"),
                        QStringLiteral("org:read project:read event:read"),
                        TokenStyle::FormBody);
  return d;  // pull-only
}

ProviderDescriptor bitbucket() {
  ProviderDescriptor d;
  d.id = QStringLiteral("bitbucket");
  d.displayName = QStringLiteral("Bitbucket");
  d.color = QStringLiteral("#2684ff");
  d.icon = QStringLiteral("B");
  d.descKey = QStringLiteral("settings.int.bitbucket.desc");
  d.uiFields = {secret(QStringLiteral("token"), QStringLiteral("Access token")),
                plain(QStringLiteral("workspace"), QStringLiteral("Workspace"), QStringLiteral("acme"), true),
                plain(QStringLiteral("repo"), QStringLiteral("Repo slug"), QStringLiteral("backend"), true)};
  d.uiFields += oauthAppFields();
  d.requiredKeys = {QStringLiteral("token"), QStringLiteral("workspace"), QStringLiteral("repo")};
  d.secretKeys = {QStringLiteral("token"), QStringLiteral("clientSecret")};
  d.baseUrlTemplate = QStringLiteral("https://api.bitbucket.org");
  d.auth.kind = AuthKind::HeaderToken;
  d.auth.tokenPrefix = "Bearer ";
  d.auth.extraHeaders = {{"Accept", "application/json"}};
  d.listPathTemplate = QStringLiteral("/2.0/repositories/{workspace}/{repo}/issues?pagelen=50");
  // Bitbucket puts the whole next URL in the body rather than a header.
  d.paging.style = PageStyle::BodyNext;
  d.paging.bodyPath = QStringLiteral("next");
  d.fields.arrayPointer = QStringLiteral("values");
  d.fields.id = QStringLiteral("id");
  d.fields.title = QStringLiteral("title");
  d.fields.body = QStringLiteral("content.raw");
  d.fields.status = QStringLiteral("state");
  d.fields.priority = QStringLiteral("priority");
  d.fields.url = QStringLiteral("links.html.href");
  d.fields.updatedAt = QStringLiteral("updated_on");
  d.fields.createdAt = QStringLiteral("created_on");
  d.fields.assignee = QStringLiteral("assignee.display_name");
  d.fields.author = QStringLiteral("reporter.display_name");
  d.fields.issueType = QStringLiteral("kind");
  d.fields.project = QStringLiteral("repository.full_name");
  d.fields.milestone = QStringLiteral("milestone.name");
  // Bitbucket takes the client credentials in an HTTP Basic header and rejects
  // them in the body. Its access token lives two hours; scopes are set on the
  // consumer, not on the authorize URL.
  d.oauth = confidentialOAuth(HEAP_OAUTH_BITBUCKET_CLIENT_ID,
                              HEAP_OAUTH_BITBUCKET_CLIENT_SECRET,
                              QStringLiteral("https://bitbucket.org/site/oauth2/authorize"),
                              QStringLiteral("https://bitbucket.org/site/oauth2/access_token"),
                              QString(),
                              TokenStyle::BasicAuthForm);
  d.oauth.dynamicLoopbackPort = true;
  return d;  // pull-only
}

ProviderDescriptor jira() {
  ProviderDescriptor d;
  d.id = QStringLiteral("jira");
  d.displayName = QStringLiteral("Jira");
  d.color = QStringLiteral("#5aa3e6");
  d.icon = QStringLiteral("J");
  d.descKey = QStringLiteral("settings.int.jira.desc");
  d.bespoke = true;
  d.flagship = true;
  // Status goes back through the issue's workflow transitions (JiraProvider).
  d.bespokeStatusWrite = true;
  d.bespokeCommentWrite = true;
  d.bespokeCreateIssue = true;
  d.inboxStyle = QStringLiteral("jira");
  d.uiFields = {plain(QStringLiteral("baseUrl"), QStringLiteral("Base URL"), QStringLiteral("https://acme.atlassian.net")),
                // Cloud authenticates an email + API token pair; Server/DC
                // authenticates a Personal Access Token on its own, so there
                // the email stays empty. Which one this is is detected, not asked.
                plain(QStringLiteral("email"), QStringLiteral("Email (Cloud only)"), QStringLiteral("you@company.com")),
                secret(QStringLiteral("token"), QStringLiteral("API token / PAT")),
                // The placeholder is the default the provider actually applies
                // when the field is left blank (see defaultJiraJql).
                plain(QStringLiteral("jql"), QStringLiteral("JQL"), defaultJiraJql(), true)};
  d.uiFields += oauthAppFields();
  // Browser sign-in supplies the token and the site, so only the token is
  // always required; the Basic-auth pair is checked by JiraProvider itself.
  // Typed in by hand there is no site to inherit, and a Jira with no base URL
  // has nowhere to send a request — Server/DC and self-hosted Cloud alike.
  d.requiredKeys = {QStringLiteral("token")};
  d.manualRequiredKeys = {QStringLiteral("baseUrl")};
  d.secretKeys = {QStringLiteral("token"), QStringLiteral("clientSecret")};
  // Atlassian OAuth 2.0 (3LO). It has no PKCE-only mode, so one-click needs a
  // client secret. `audience` picks the Jira API and `prompt=consent` is what
  // makes Atlassian hand out a refresh token alongside the 1h access token.
  d.oauth = confidentialOAuth(HEAP_OAUTH_JIRA_CLIENT_ID,
                              HEAP_OAUTH_JIRA_CLIENT_SECRET,
                              QStringLiteral("https://auth.atlassian.com/authorize"),
                              QStringLiteral("https://auth.atlassian.com/oauth/token"),
                              QStringLiteral("read:jira-work write:jira-work read:jira-user offline_access"),
                              TokenStyle::JsonBody);
  d.oauth.extraAuthParams = {{QStringLiteral("audience"), QStringLiteral("api.atlassian.com")},
                             {QStringLiteral("prompt"), QStringLiteral("consent")}};
  return d;
}

ProviderDescriptor trello() {
  ProviderDescriptor d;
  d.id = QStringLiteral("trello");
  d.displayName = QStringLiteral("Trello");
  d.color = QStringLiteral("#0079bf");
  d.icon = QStringLiteral("▤");
  d.descKey = QStringLiteral("settings.int.trello.desc");
  d.bespoke = true;
  d.uiFields = {secret(QStringLiteral("key"), QStringLiteral("API key")),
                secret(QStringLiteral("token"), QStringLiteral("Token")),
                plain(QStringLiteral("board"), QStringLiteral("Board ID (optional)"), QStringLiteral("5f...  — blank = all cards"), true)};
  d.requiredKeys = {QStringLiteral("key"), QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("key"), QStringLiteral("token")};
  // Trello has no authorization-code grant: /1/authorize returns the token in
  // the URL fragment, which the loopback listener only sees because the page it
  // serves posts it back. The app key is public (it is in every authorize URL),
  // so no secret is involved — but the key's allowed origins must include
  // http://127.0.0.1:51789. Sync is pull-only, hence the read-only scope.
  d.oauth.supported = true;
  d.oauth.flow = OAuthFlow::ImplicitFragment;
  d.oauth.authUrl = QStringLiteral("https://trello.com/1/authorize");
  d.oauth.scope = QStringLiteral("read");
  d.oauth.scopeSeparator = QStringLiteral(",");
  d.oauth.usePkce = false;
  d.oauth.clientId = QString::fromLatin1(HEAP_OAUTH_TRELLO_CLIENT_ID);
  d.oauth.clientIdParam = QStringLiteral("key");
  d.oauth.redirectParam = QStringLiteral("return_url");
  d.oauth.extraAuthParams = {{QStringLiteral("expiration"), QStringLiteral("never")},
                             {QStringLiteral("name"), QStringLiteral("Tabless")},
                             {QStringLiteral("response_type"), QStringLiteral("token")},
                             {QStringLiteral("callback_method"), QStringLiteral("fragment")}};
  return d;
}

ProviderDescriptor mattermost() {
  ProviderDescriptor d;
  d.id = QStringLiteral("mattermost");
  d.displayName = QStringLiteral("Mattermost");
  d.color = QStringLiteral("#4a7ec4");
  d.icon = QStringLiteral("◆");
  d.descKey = QStringLiteral("settings.int.mattermost.desc");
  d.kind = ProviderKind::Directory;
  d.bespoke = true;  // not a RestIssueProvider: there are no issues here
  d.flagship = true;
  d.uiFields = {plain(QStringLiteral("host"), QStringLiteral("Server URL"), QStringLiteral("https://mm.acme.com")),
                secret(QStringLiteral("token"), QStringLiteral("Personal access token")),
                plain(QStringLiteral("channels"),
                      QStringLiteral("Also import members of"),
                      QStringLiteral("backend, qa — blank = only people you have talked to"))};
  // Most corporate servers have personal access tokens switched off, so signing
  // in with the same credentials as the Mattermost app is the primary path.
  // These are never stored: the session token they return is.
  d.loginFields = {plain(QStringLiteral("loginId"), QStringLiteral("Username or email"), QStringLiteral("you@company.com")),
                   secret(QStringLiteral("password"), QStringLiteral("Password"), QString()),
                   plain(QStringLiteral("mfaToken"), QStringLiteral("MFA code (if enabled)"), QStringLiteral("123456"), true)};
  d.requiredKeys = {QStringLiteral("host"), QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token")};
  return d;
}

ProviderDescriptor linear() {
  ProviderDescriptor d;
  d.id = QStringLiteral("linear");
  d.displayName = QStringLiteral("Linear");
  d.color = QStringLiteral("#5e6ad2");
  d.icon = QStringLiteral("L");
  d.descKey = QStringLiteral("settings.int.linear.desc");
  d.bespoke = true;
  d.flagship = true;
  d.bespokeStatusWrite = true;
  d.bespokeCommentWrite = true;
  d.bespokeCreateIssue = true;
  d.uiFields = {secret(QStringLiteral("token"), QStringLiteral("API key")),
                plain(QStringLiteral("teamKey"), QStringLiteral("Team key (optional)"), QStringLiteral("ENG — blank = assigned to me"), true),
                plain(QStringLiteral("host"), QStringLiteral("Endpoint (optional)"), QStringLiteral("https://api.linear.app/graphql"))};
  d.uiFields += publicOAuthAppFields();
  d.requiredKeys = {QStringLiteral("token")};
  d.secretKeys = {QStringLiteral("token")};
  d.oauth = publicOAuth("",
                        QStringLiteral("https://linear.app/oauth/authorize"),
                        QStringLiteral("https://linear.app/oauth/token"),
                        QStringLiteral("read write"),
                        TokenStyle::FormBody);
  d.oauth.dynamicLoopbackPort = true;
  return d;
}

}  // namespace

const QVector<ProviderDescriptor>& providerCatalog() {
  static const QVector<ProviderDescriptor> kCatalog = {
      github(),
      gitlab(),
      jira(),
      giteaLike(QStringLiteral("gitea"),
                QStringLiteral("Gitea"),
                QStringLiteral("#609926"),
                QStringLiteral("G"),
                QStringLiteral("settings.int.gitea.desc"),
                QStringLiteral("https://gitea.com")),
      giteaLike(QStringLiteral("forgejo"),
                QStringLiteral("Forgejo"),
                QStringLiteral("#fb923c"),
                QStringLiteral("F"),
                QStringLiteral("settings.int.forgejo.desc"),
                QStringLiteral("https://codeberg.org")),
      redmine(),
      todoist(),
      trello(),
      asana(),
      clickup(),
      sentry(),
      bitbucket(),
      // Appended: the catalog order is load-bearing (a test pins github at 0).
      mattermost(),
      linear(),
  };
  return kCatalog;
}

QString providerTypeOf(const QString& instanceId) {
  return instanceId.section(QChar('@'), 0, 0);
}

const ProviderDescriptor* findDescriptor(const QString& id) {
  const QString type = providerTypeOf(id);
  for(const ProviderDescriptor& d : providerCatalog()) {
    if(d.id == type) {
      return &d;
    }
  }
  return nullptr;
}

bool writesStatus(const ProviderDescriptor& d) {
  return d.kind == ProviderKind::Tracker && (!d.pushPathTemplate.isEmpty() || d.bespokeStatusWrite);
}

bool writesStatus(const QString& id) {
  const ProviderDescriptor* d = findDescriptor(id);
  return d != nullptr && writesStatus(*d);
}

std::unique_ptr<IntegrationProvider> makeBespokeProvider(const QString& id, const QVariantMap& cfg, QObject* parent) {
  const QString type = providerTypeOf(id);
  const bool oauth = cfg.value(QStringLiteral("authMode")).toString() == QStringLiteral("oauth");
  if(type == QStringLiteral("jira")) {
    auto p = std::make_unique<JiraProvider>(parent);
    if(id != type) {
      p->setInstanceId(id);
    }
    if(oauth) {
      // cloudId was resolved from accessible-resources when the browser flow
      // finished; without it there is no API base to talk to.
      p->setOAuthConfig(cfg.value(QStringLiteral("cloudId")).toString(),
                        cfg.value(QStringLiteral("siteUrl")).toString(),
                        cfg.value(QStringLiteral("token")).toString(),
                        cfg.value(QStringLiteral("jql")).toString());
    } else {
      p->setConfig(cfg.value(QStringLiteral("baseUrl")).toString(),
                   cfg.value(QStringLiteral("email")).toString(),
                   cfg.value(QStringLiteral("token")).toString(),
                   cfg.value(QStringLiteral("jql")).toString());
    }
    return p->isConfigured() ? std::move(p) : nullptr;
  }
  if(type == QStringLiteral("trello")) {
    auto p = std::make_unique<TrelloProvider>(parent);
    if(id != type) {
      p->setInstanceId(id);
    }
    // A browser sign-in only hands back the token; the key is the app's own,
    // which the user never sees.
    QString key = cfg.value(QStringLiteral("key")).toString();
    if(oauth && key.isEmpty()) {
      key = QString::fromLatin1(HEAP_OAUTH_TRELLO_CLIENT_ID);
    }
    p->setConfig(key, cfg.value(QStringLiteral("token")).toString(), cfg.value(QStringLiteral("board")).toString());
    return p->isConfigured() ? std::move(p) : nullptr;
  }
  if(type == QStringLiteral("linear")) {
    auto p = std::make_unique<LinearProvider>(parent);
    if(id != type) {
      p->setInstanceId(id);
    }
    p->setConfig(cfg.value(QStringLiteral("token")).toString(),
                 cfg.value(QStringLiteral("teamKey")).toString(),
                 oauth,
                 cfg.value(QStringLiteral("host")).toString());
    return p->isConfigured() ? std::move(p) : nullptr;
  }
  return nullptr;
}

}  // namespace heap::integrations
