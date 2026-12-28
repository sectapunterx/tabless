#pragma once

#include "CodeOwners.h"
#include "GitTypes.h"

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QList>
#include <QObject>
#include <QPair>
#include <QString>
#include <QStringList>
#include <QVariantMap>

#include <functional>
#include <memory>
#include <optional>

class QNetworkAccessManager;

// The forge without its CLI (dogfood 2026-10-20): GitLab's v4 API and
// GitHub's REST API (and GitHub Enterprise's /api/v3), read with the token of
// the GitLab / GitHub tracker the user already connected — so a work PC with
// neither `glab` nor `gh` installed still sees its MRs and their CODEOWNERS.
//
// Read only, always: every call is a GET, but for GitHub's GraphQL reads —
// a POST that carries a `query`, never a mutation. Nothing is ever sent to the forge,
// no reviewer is requested, no comment is written. The token travels only to
// the API base of the integration it belongs to and is never logged.
namespace heap::git {

// One connected forge integration, as GitWatcher and the tracker tickets use
// it. Built by AppController from the integration's config with the same
// auth-header code the tracker sync uses (integrations::authHeaders).
struct ForgeAuth {
  bool glab = false;                             // GitLab v4; false = GitHub REST
  QString providerId;                            // "gitlab" | "github"
  QString host;                                  // the web host it points at, lower-case: "gitlab.company.ru"
  QString apiBase;                               // "https://gitlab.company.ru/api/v4", "https://api.github.com"
  QList<QPair<QByteArray, QByteArray>> headers;  // auth + Accept; never logged
  // Which feature asks ("codeowners", "mrThreads"): its requests go through
  // heap::net::FeatureGate — held while the feature is paused, and every
  // answer counts toward its health. Not part of the identity below.
  QString feature;

  bool valid() const {
    return !apiBase.isEmpty();
  }

  ForgeAuth withFeature(const QString& f) const {
    ForgeAuth a = *this;
    a.feature = f;
    return a;
  }

  bool operator==(const ForgeAuth& o) const {
    return glab == o.glab && providerId == o.providerId && host == o.host && apiBase == o.apiBase && headers == o.headers;
  }
};

// "https://GitLab.Company.ru:8443/sub/" → "gitlab.company.ru"; a bare host is
// lower-cased; GitHub's API host is GitHub's host ("api.github.com" →
// "github.com").
QString forgeHostOf(const QString& urlOrHost);
// Where the API lives for an instance's web base ("https://gitlab.x.ru",
// with any relative root kept). GitHub.com has its own API host; any other
// GitHub host is an Enterprise server with /api/v3.
QString forgeApiBase(bool glab, const QString& webBase);
bool forgeHostMatches(const ForgeAuth& auth, const QString& repoHost);
// GitHub's GraphQL endpoint for a REST API base: "https://api.github.com" →
// ".../graphql"; an Enterprise "https://h/api/v3" → "https://h/api/graphql".
QString forgeGraphqlUrl(const QString& apiBase);
// Which of `auths` may answer for a repository whose origin names `repoHost`:
// the ones on that host; when none is, the host may be an ssh alias
// (`git@gitlab:group/app.git`, a HostName that is not the web host), so every
// one of them is a candidate to try — except for github.com and gitlab.com,
// which are nobody's alias. Indices into `auths`, the likelier first.
QList<int> forgeAuthCandidates(const QList<ForgeAuth>& auths, const QString& repoHost);

// A PR / MR web URL taken apart: https://host/group/app/-/merge_requests/7,
// https://github.com/o/r/pull/12.
struct ForgePrRef {
  QString host;
  QString project;  // "group/sub/app", "o/r"
  int number = 0;
  bool glab = false;

  bool valid() const {
    return !host.isEmpty() && project.contains(QLatin1Char('/')) && number > 0;
  }
};

ForgePrRef parseForgePrUrl(const QString& url);

// ---- The pure half: answers into the watcher's types ----

// GitHub REST `GET /repos/o/r/pulls/N` (or one element of the list): state
// "open" / "closed" / "merged", requested reviewers and teams, mergeable.
PrInfo parseGithubRestPull(const QJsonObject& o);
// The first PR / MR of a list answer, or an empty PrInfo (no state).
PrInfo parseForgePrList(const QByteArray& raw, bool glab);
// Like parseForgePrList, but picks the PR whose head branch matches `branch`
// (for GitHub REST fork PRs where `head=owner:branch` misses forks).
PrInfo parseForgePrListForBranch(const QByteArray& raw, bool glab, const QString& branch);
// `GET /user`: `login` (GitHub) or `username` (GitLab).
QString parseForgeLogin(const QByteArray& raw);
// GitLab `GET /users?username=x`: first matching user's numeric id, or 0.
qint64 parseGitlabUserId(const QByteArray& raw, const QString& username);
// GitHub `…/pulls/N/reviews`, every page one after another: who approved in
// their latest say, and the review decision that adds up to
// ("CHANGES_REQUESTED" | "APPROVED" | "").
QStringList parseGithubApprovedBy(const QByteArray& pages, QString* decision = nullptr);
// The `rel="next"` URL of a Link header, "" when there is none.
QString nextLinkUrl(const QByteArray& linkHeader);

// What GitWatcher and the tracker tickets show: CodeOwnersReport::toVariant()
// plus the PR's number, URL, title, flavor, file count and target branch.
QVariantMap ownersReportVariant(const CodeOwnersReport& report, const PrInfo& pr, bool glab, int fileCount);
// A report that only says why there is none (TaskOwnersPanel's quiet line):
// {reason, host, flavor, prNumber, prUrl}. `reason` is an I18n key suffix
// (owners.reason.<reason>): noAccess, denied, unreachable, serverError,
// noFiles, noRepoAccess, notMine, off.
QVariantMap ownersReasonVariant(const QString& reason, const QString& host, bool glab, const PrInfo& pr);
// The reason for an HTTP status of a PR / MR read ("" for a success).
QString ownersReasonForStatus(int status);

// What a checkout of the repository already knows, so the forge is not asked
// for it: the MR's changed files (`git diff` against the target) and the
// CODEOWNERS of the target branch (`git show`; `ownersLocation` empty when
// there is none on it).
struct ForgeLocalOwners {
  bool known = false;
  QStringList files;
  QString ownersLocation;
  QString ownersText;
};

class ForgeApi : public QObject {
  Q_OBJECT
 public:
  explicit ForgeApi(QObject* parent = nullptr);
  ~ForgeApi() override;

  void setTimeoutMs(int ms) {
    m_timeoutMs = ms;
  }

  struct Reply {
    int status = 0;  // HTTP status; 0 = no answer (network, timeout)
    QByteArray body;
    QByteArray link;        // Link header
    QByteArray nextPage;    // GitLab's X-Next-Page
    QByteArray retryAfter;  // Retry-After, seconds
    // Not sent: the server failed this request (or too many lately) and is
    // left alone until its back-off ends. `status` repeats the last failure.
    bool held = false;

    bool ok() const {
      return status >= 200 && status < 300;
    }
  };

  // ---- Politeness (incident 2026-10-20) ----
  // A company GitLab saw Tabless re-ask a failing `…/diffs` every minute for
  // every MR — 500s by the hundred, "looks like brute force". So every
  // request of every ForgeApi in the process goes through one gate:
  //  - a request whose last answer was a 5xx / 429 / no answer is not sent
  //    again before its back-off ends: 5 min, doubling, up to a day, or the
  //    server's Retry-After when that is longer (heap::net::retryDelaySecs,
  //    the one rule every remote read follows);
  //  - a host that failed kHostTripFailures times within kHostTripWindowMs is
  //    left alone entirely for 15 min (doubling with every trip, up to a day);
  //  - a request of a paused feature (ForgeAuth::feature) is not sent at all;
  //  - at most kMaxInFlightPerHost requests at a time per host, kMinGapMs
  //    apart, and the same GET already on its way is not sent twice.
  static constexpr int kMaxInFlightPerHost = 2;
  static constexpr int kMinGapMs = 250;
  static constexpr qint64 kFirstBackoffMs = 5 * 60'000;
  static constexpr qint64 kMaxBackoffMs = 24 * 3600'000;
  static constexpr int kHostTripFailures = 5;
  static constexpr qint64 kHostTripWindowMs = 10 * 60'000;
  static constexpr qint64 kHostPauseMs = 15 * 60'000;
  static constexpr qint64 kMaxHostPauseMs = 24 * 3600'000;

  // The pure rule: how long a request that failed `failures` times in a row
  // waits before it may go again (`retryAfterSec` < 0 when not given).
  static qint64 backoffMs(int failures, int retryAfterSec);
  // Whether an answer counts as the server failing (5xx, 429, none at all).
  static bool isFailure(int status);
  // Tests: a clock to move by hand (ms since epoch), and a clean slate.
  static void setClockForTests(std::function<qint64()> now);
  static void resetPolitenessForTests();
  // How many requests to `apiBase` actually went out, process-wide.
  static int sentTo(const QString& apiBase);

  using Done = std::function<void(const Reply&)>;

  // One GET of apiBase + `path` (path and query, already encoded). `accept`
  // replaces the integration's Accept header (GitHub's raw file contents).
  void get(const ForgeAuth& auth, const QString& path, const Done& done, const QByteArray& accept = {});
  // One GitHub GraphQL read: `body` is the JSON {"query": …, "variables": …}
  // POSTed to forgeGraphqlUrl(). Through the same gate as a GET (back-off,
  // breaker, in-flight cap, dedupe by URL + body). A body that is not a
  // query (a mutation) is refused without a request.
  void graphql(const ForgeAuth& auth, const QByteArray& body, const Done& done);

  // Explicit opt-in write requests. Refused immediately with an empty Reply
  // unless `writeAllowed` is true. Writes bypass GET dedup, keep the polite
  // per-host backoff/breaker/FeatureGate intact, and never travel off apiBase.
  void postJson(const ForgeAuth& auth, const QString& path, const QByteArray& body, const Done& done, bool writeAllowed = false);
  void putJson(const ForgeAuth& auth, const QString& path, const QByteArray& body, const Done& done, bool writeAllowed = false);
  void graphqlMutation(const ForgeAuth& auth, const QByteArray& body, const Done& done, bool writeAllowed = false);

  // Every page of a list: `pages` is each page's body, one after another,
  // `last` the reply that ended the walk (an error stops it).
  void getAllPages(const ForgeAuth& auth,
                   const QString& firstPath,
                   const std::function<void(const Reply& last, const QByteArray& pages)>& done,
                   int maxPages = 30);

  // Who the token belongs to. `login` empty when it could not be read.
  void fetchLogin(const ForgeAuth& auth, const std::function<void(const QString& login, int status)>& done);
  // Whether this integration knows the project ("group/app", "o/r").
  void probeProject(const ForgeAuth& auth, const QString& project, const std::function<void(bool known, int status)>& done);
  // The PR / MR whose source branch is `branch`: the open one, else the
  // latest in any state (so a merged one shows as merged). An empty PrInfo
  // with a 2xx status is "no PR".
  void fetchPrForBranch(const ForgeAuth& auth,
                        const QString& project,
                        const QString& branch,
                        const std::function<void(const PrInfo& pr, int status)>& done);
  // One PR / MR by number (iid), with what a whose-move needs.
  void fetchPr(const ForgeAuth& auth, const QString& project, int number, const std::function<void(const PrInfo& pr, int status)>& done);
  // Changed files (every page), who approved, who is asked. With
  // `knownFiles` (from a checkout's git) the files are not asked for at all.
  //
  // GitLab: when neither `…/diffs` nor `…/changes` gives the list (a server
  // error on a big MR, seen 2026-10-20) the answer is `filesUnavailable`, and
  // it stays so for that head commit — process-wide, without asking again —
  // until the MR gets a new commit.
  void fetchOwnersFacts(const ForgeAuth& auth,
                        const QString& project,
                        const PrInfo& pr,
                        const std::function<void(const OwnersFacts& facts, int status)>& done,
                        const std::optional<QStringList>& knownFiles = std::nullopt);

  struct CodeOwnersText {
    bool ok = false;     // the answer is known (found or not)
    bool found = false;  // a CODEOWNERS file was read
    QString location;
    QString text;
    QString reason;  // with !ok: noRepoAccess, unreachable
  };

  // The first CODEOWNERS of the forge's places on `ref`. A 404 everywhere is
  // "no file" only when the branch itself can be read; otherwise the token
  // sees the MR but not the repository's files (noRepoAccess).
  void fetchCodeOwnersText(const ForgeAuth& auth,
                           const QString& project,
                           const QString& ref,
                           const std::function<void(const CodeOwnersText& result)>& done);
  using LocalOwners = ForgeLocalOwners;

  // All of it for one open PR: facts, CODEOWNERS, the report
  // (ownersReportVariant), or a reason (ownersReasonVariant). On GitLab the
  // project is the MR's numeric id when it has one ("tel/bts/app" need not be
  // spelled at all). With `local` known only the approvals are read.
  void fetchOwnersReport(const ForgeAuth& auth,
                         const QString& project,
                         const PrInfo& pr,
                         const std::function<void(const QVariantMap& report)>& done,
                         const LocalOwners& local = {});

  // How many requests went out, and with which methods — for the tests that
  // pin "read only".
  int requestCount() const {
    return m_requests;
  }

 private:
  struct Pending {
    ForgeAuth auth;
    QString url;
    QByteArray accept;
    QByteArray body;  // a GraphQL read; empty for a GET
  };

  void enqueue(const ForgeAuth& auth, const QString& url, const QByteArray& accept, const QByteArray& body, const Done& done);
  void sendWrite(
      const ForgeAuth& auth, const QString& url, const QByteArray& method, const QByteArray& body, const Done& done, bool writeAllowed);

  void send(const Pending& p);
  void drain(const QString& hostKey);
  void pageStep(const ForgeAuth& auth,
                const QString& path,
                const std::shared_ptr<QByteArray>& pages,
                int page,
                int maxPages,
                const std::function<void(const Reply&, const QByteArray&)>& done);
  void ownersFromForgeFile(const ForgeAuth& auth,
                           const QString& project,
                           const PrInfo& pr,
                           const OwnersFacts& facts,
                           const std::function<void(const QVariantMap&)>& done);
  void codeOwnersStep(
      const ForgeAuth& auth, const QString& project, const QString& ref, int at, const std::function<void(const CodeOwnersText&)>& done);

  QNetworkAccessManager* m_nam = nullptr;
  // apiBase|MR path|head sha → its changed files.
  QHash<QString, QStringList> m_filesByHead;
  int m_timeoutMs = 20000;
  int m_requests = 0;
};

}  // namespace heap::git
