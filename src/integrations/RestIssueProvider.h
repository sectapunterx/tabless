#pragma once

#include "integrations/IntegrationProvider.h"
#include "integrations/IntegrationTypes.h"
#include "integrations/ProviderDescriptor.h"
// valueAtPath / fieldStr / parseTrackerTimestamp and friends live in their own
// header so a bespoke parser can use them without linking the REST engine.
#include "integrations/TrackerFields.h"

#include <QByteArray>
#include <QJsonArray>
#include <QList>
#include <QPair>
#include <QSet>
#include <QString>
#include <QVariantMap>
#include <QVector>

#include <functional>
#include <memory>

class QNetworkAccessManager;
class QNetworkReply;
class QNetworkRequest;

namespace heap::integrations {

bool validReviewSha(const QString& sha);

// One IntegrationProvider implementation that drives every generic REST tracker
// from its ProviderDescriptor — auth, list endpoint, response parsing and
// optional status write-back are all data. Adding a token+REST+JSON provider is
// a descriptor entry, no new networking code. Bespoke providers (Jira, Trello)
// stay as their own subclasses.
class RestIssueProvider : public IntegrationProvider {
  Q_OBJECT

 public:
  explicit RestIssueProvider(ProviderDescriptor desc, QObject* parent = nullptr);
  ~RestIssueProvider() override;

  void requestCodeOwner(const ExternalTask& review,
                        const QString& handle,
                        const std::function<bool()>& current,
                        const std::function<void(const QJsonValue&, const QString&)>& done);

  // Config keys correspond to the descriptor's uiFields (non-secret from
  // settings, secret from the keychain). Values are trimmed.
  void setConfig(const QVariantMap& cfg);
  bool isConfigured() const;
  QString ticketSite() const override;
  void ticketForm(const QJsonObject& input, const FormResult& done) override;
  void createTicket(const QJsonObject& input, const TicketCurrent& current, const TicketResult& done) override;
  void lookupTicket(const QJsonObject& input, const TicketResult& done) override;

  QString id() const override {
    return m_desc.id;
  }

  QString displayName() const override {
    return m_desc.displayName;
  }

  void testConnection() override;
  void pullTasks() override;

  bool canLookUpIssues() const override {
    return id() == QLatin1String("redmine");
  }

  void lookUpIssues(const QStringList& externalIds) override;
  bool canProbeChanges() const override;
  void probeChanges(int withinMinutes) override;
  void probeReview();
  void pushStatusChange(const QString& externalId, const QString& newStatus, const QString& project) override;
  void fetchComments(const QString& externalId, const QString& project, int cursor, const CommentsResult& done) override;
  bool matchesCommentTarget(const ExternalTask& task) const;
  void postComment(const QString& externalId,
                   const QString& project,
                   const QString& body,
                   const TicketCurrent& current,
                   const CommentResult& done) override;
  // GET issuePathTemplate. In a repo/project filter the issue is in it when
  // it still lives there; under "assigned to me" when the signed-in user is
  // one of its assignees (selfUserPath, asked once per provider).
  void checkIssue(const QString& externalId, const QString& project) override;
  void fetchCiJobs(const QString& externalId, const QString& project, const QString& ref) override;
  void fetchCiLog(const QString& externalId, const QString& project, const QString& jobId) override;
  using CiResult = std::function<void(const ExternalTask&, const QString&)>;
  using Current = std::function<bool()>;
  // One explicit read (also the preflight of a retry). A watch reserves
  // existing probe slots; it never creates another poller.
  void refreshReviewCi(const ExternalTask& review, bool watch, const CiResult& done);
  void noteReviewMetadata(const ExternalTask& review);
  void retryCiJob(const ExternalTask& review, const QVariantMap& job, const Current& stillCurrent, const CiResult& done);
  bool watchingCi(const QString& url) const;
  QDateTime throttledUntil() const;
  QVariantMap reviewPolling(const QString& url, const QString& head) const;
  void stopWatchingCi();
  bool matchesReview(const ExternalTask& review) const;
  // The actual list filters for this connection, empty when switched off.
  QStringList reviewRoles() const;
  using JsonResult = std::function<void(const QJsonValue&, const QString&)>;
  // GitHub notifications group all comments on a PR or issue in one
  // notification thread. This is separate from resolving a code discussion.
  void githubNotification(const QString& subject, const Current& stillCurrent, const JsonResult& done, int page = 1);
  void readGithubNotification(const QString& subject, const QJsonObject& preview, const Current& stillCurrent, const JsonResult& done);
  void sentryEvent(const QString& groupId, const QString& projectId, const JsonResult& done);
  void reviewPage(const ExternalTask& review, int page, const JsonResult& done);
  void collapsedReviewFile(
      const ExternalTask& review, int page, const QJsonObject& options, const Current& stillCurrent, const JsonResult& done);
  void reviewRevision(const ExternalTask& review,
                      int page,
                      const QJsonObject& options,
                      const Current& stillCurrent,
                      const JsonResult& done,
                      const QString& checkpoint = {});
  void reviewHistory(const ExternalTask& review, const QString& thread, const QString& last, const QString& before, const JsonResult& done);
  void checkReviewReply(
      const ExternalTask& review, const QString& thread, const QJsonObject& attempt, const Current& stillCurrent, const JsonResult& done);
  void reviewLineFence(const ExternalTask& review, const Current& stillCurrent, const JsonResult& done);
  void checkReviewLines(const ExternalTask& review, const QJsonArray& attempts, const Current& stillCurrent, const JsonResult& done);
  void submitReviewBatch(const ExternalTask& review,
                         const QJsonObject& request,
                         const Current& stillCurrent,
                         const JsonResult& done,
                         const Current& beforeWrite);
  void submitReview(const ExternalTask& review,
                    const QJsonObject& draft,
                    const Current& stillCurrent,
                    const JsonResult& done,
                    const Current& beforeWrite = {});

 signals:
  void reviewPollingChanged();
  void reviewListChanged();

 private:
  void lookUpRedmine(const QStringList& ids, int start, const QVector<ExternalTask>& found, const QStringList& missing);
  // The signed-in user's login, fetched once. `done(login, httpStatus, error)`.
  void withSelfLogin(const std::function<void(const QString&, int, const QString&)>& done);
  QString m_selfLogin;
  // Expand "{key}" / "{key:enc}" placeholders from the config (plus any `extra`
  // overrides such as {externalId} / {state}). ":enc" percent-encodes the value;
  // host/baseUrl values have trailing slashes trimmed.
  QString expand(const QString& tmpl, const QVariantMap& extra = {}) const;
  QNetworkRequest buildRequest(const QString& url) const;
  // Resolved base URL (descriptor template, falling back to baseUrlFallback when
  // {host} is blank). Trailing slash trimmed.
  QString resolvedBaseUrl() const;
  // The list endpoint: the zero-config "assigned to me" path when the scoping
  // field is blank and a self endpoint exists, else the scoped list path.
  QString listPath() const;
  QString commentsUrl(const QString& externalId, const QString& project) const;
  // True when the descriptor has a self endpoint and the scoping field is blank.
  bool inSelfScope() const;

  // One pull in progress. A pull is a walk over pages, and every page may be
  // retried, so the state that used to live in a single lambda's capture now
  // outlives it.
  struct Pull {
    QString base;  // resolved base URL, for FieldMap::urlTemplate
    bool crossProject = false;
    QUrl url;         // the page currently being fetched
    int page = 0;     // pages already accepted
    int offset = 0;   // PageStyle::Offset only
    int attempt = 0;  // retries of the current page
    QVector<ExternalTask> tasks;
    bool active = false;
    // The merge / pull request lists walked after the issues (APP-242).
    bool review = false;
    QList<QPair<QString, QString>> reviewQueue;  // full URL and role that selected it
    QString reviewRole;
    int reviewPage = 0;       // pages of the current list
    QString issuesTruncated;  // why the issue walk stopped early, if it did
    QString reviewError;      // the first review list that failed
    QVector<ExternalTask> reviewTasks;
    // After the lists (APP-318): the open ones' CI, one at a time.
    QVector<ExternalTask> ciTasks;
    QVector<int> ciQueue;
  };

  // After the issue walk: queue the review lists and walk them.
  void startReviews(const QStringList& roles);
  void queueReviews(const QStringList& roles, const QString& me);
  // Walk the next queued review list, or finish the pull.
  void nextReview();
  // Emit issues and review items together.
  void finishAll();
  void emitAll(const QVector<ExternalTask>& tasks);
  void probeReviewList();
  // The CI of the next queued open merge / pull request, then the rest.
  void nextCi();
  void readReviewCi(ExternalTask task, const CiResult& done);
  void rememberReviewCi(const ExternalTask& review, bool watch);
  void recordReviewPoll(const QString& url, const ExternalTask& task, const QString& error, qint64 elapsedMs);
  qint64 recordServerDelay(QNetworkReply* reply);
  void forgeRequest(const QString& path, const QByteArray& verb, const QJsonObject& body, const QString& feature, const JsonResult& done);
  using PageResult = std::function<void(const QJsonValue&, const QString&, const QNetworkReply*)>;
  void forgePage(const QString& path, const QByteArray& verb, const QJsonObject& body, const QString& feature, const PageResult& done);
  using BytesResult = std::function<void(const QByteArray&, const QString&, const QNetworkReply*)>;
  void forgeBytes(const QString& path,
                  const QByteArray& verb,
                  const QJsonObject& body,
                  const QString& feature,
                  qint64 maxBytes,
                  const BytesResult& done);

  struct JobPages {
    QJsonArray rows;
    QSet<QString> ids;
    int total = -1;
    int page = 1;
  };

  void ciJobsPage(const QString& project, const QString& ref, const JsonResult& done, const std::shared_ptr<JobPages>& previous = {});
  QString repositoryPath(const QString& project) const;
  QString reviewPath(const ExternalTask& review) const;
  struct RevisionRead;
  struct ReviewLineCheck;
  static QJsonObject inlinePayload(const QJsonObject& draft, bool lab);
  static bool confirmsLine(const QJsonObject& note, const QJsonObject& draft, bool lab);
  void reviewViewer(const ExternalTask& review, const Current& stillCurrent, const JsonResult& done);
  using ReviewHeaders = QHash<QByteArray, QByteArray>;
  using ReviewMetadata = std::function<void(const QJsonObject&, const QJsonObject&, const QString&)>;
  static ReviewHeaders reviewHeaders(const QNetworkReply& reply);
  static QJsonObject reviewPagination(
      const ReviewHeaders& headers, bool lab, int page, int count, const QString& reported, int limit, bool inferNext);
  static QJsonArray reviewFiles(const QJsonArray& rows, bool lab, QString& error);
  void reviewMetadata(const ExternalTask& review, const ReviewMetadata& done);
  void reviewVersion(const ExternalTask& review, const JsonResult& done);
  void reviewThread(const ExternalTask& review, const QString& thread, const JsonResult& done);
  void checkThreadState(const ExternalTask& review, const QJsonObject& draft, const Current& current, const JsonResult& done);
  QString m_priorityReview;
  QDateTime m_priorityUntil;
  QString m_priorityRun;
  bool m_explicitRead = false;
  QDateTime m_forgeRetryAt;

  // Session-only diagnostics. Polling an unchanged MR is not a new event
  // and must not rewrite a task or the notification history.
  struct ReviewPoll {
    QDateTime checked;
    QString head;
    QString error;
    qint64 intervalSecs = -1;
    qint64 elapsedMs = -1;
    bool queued = false;
  };

  QHash<QString, ReviewPoll> m_reviewPolls;
  QVector<ExternalTask> m_liveReviews;
  QHash<QString, QHash<QString, QDateTime>> m_openByRole;
  quint64 m_roleTurn = 0;
  bool m_roleInFlight = false;
  QDateTime m_roleRetryAt;
  int m_roleFailures = 0;
  quint64 m_configGeneration = 0;  // A background poll must not cancel an in-progress manual review.
  quint64 m_reviewGeneration = 0;
  quint64 m_reviewTurn = 0;
  bool m_reviewInFlight = false;
  QByteArray m_probeETag;
  QDateTime m_probeNewest;
  // A GET whose answer may be a redirect to another host (a GitHub log is
  // served from blob storage): web links only, without the credentials after
  // the first request. A rejected redirect passes nullptr to done.
  using LogResult = std::function<void(QNetworkReply*, const QByteArray&)>;
  void getFollowing(const QString& url, const LogResult& done, int redirects = 0);

  // Fetch m_pull.url, retrying it on 429/5xx, and hand the body to onPage().
  void fetchPage();
  // Accept one page's tasks and either queue the next page or finish.
  void onPage(const QByteArray& body, const QByteArray& linkHeader);
  // Work out where the next page lives. Empty URL = the walk is over.
  QUrl nextPageUrl(const QByteArray& body, const QByteArray& linkHeader, int lastCount);
  // Emit what the walk gathered, plus an error when it stopped early.
  void finishPull(const QString& truncatedReason);

  ProviderDescriptor m_desc;
  QVariantMap m_cfg;
  QNetworkAccessManager* m_nam = nullptr;
  Pull m_pull;
};

// The headers every authenticated call of this provider carries: its extra
// headers (Accept, API version) and the token in the provider's PAT header,
// or as a Bearer token when it came from browser sign-in. Shared with the
// CLI-free forge client (git/ForgeApi), so the token is read and sent the
// same way everywhere.
QList<QPair<QByteArray, QByteArray>> authHeaders(const ProviderDescriptor& desc, const QVariantMap& cfg);

// Pure, unit-tested extraction of a list response into ExternalTasks using a
// declarative FieldMap. `baseUrl` feeds FieldMap::urlTemplate. No network.
QVector<ExternalTask> parseWithFieldMap(const QByteArray& json, const FieldMap& map, const QString& providerId, const QString& baseUrl);

// The same, for a comment list. Entries whose `skipIfTrue` leaf is true are
// dropped. No network.
QVector<ExternalComment> parseCommentsWithMap(const QByteArray& json, const CommentMap& map);

}  // namespace heap::integrations
