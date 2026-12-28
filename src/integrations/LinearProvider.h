#pragma once

#include "integrations/IntegrationProvider.h"
#include "integrations/IntegrationTypes.h"

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVector>

#include <functional>

class QNetworkAccessManager;

namespace heap::integrations {

// ── Pure helpers, unit-tested against canned Linear GraphQL JSON ──

// Map Linear numeric priority (0=None, 1=Urgent, 2=High, 3=Medium, 4=Low)
// to a human-readable string compatible with StatusMap.
QString linearPriorityName(int priority);

// Map Linear workflow state type ("triage"|"backlog"|"unstarted"|"started"|
// "completed"|"canceled") to Tabless statusCategory ("new"|"indeterminate"|"done").
QString linearStateCategory(const QString& type);

// Parse issues from a Linear GraphQL response (supports both
// `data.viewer.assignedIssues.nodes` and `data.issues.nodes`).
QVector<ExternalTask> parseLinearIssues(const QByteArray& json);

// Parse comments from `data.issue.comments.nodes`, newest first.
QVector<ExternalComment> parseLinearComments(const QByteArray& json, int* total = nullptr, const QString& selfEmail = QString());

// Parse workflow states from `data.team.states.nodes` or `data.workflowStates.nodes`:
// returns list of {id, name, type, teamId}.
struct LinearState {
  QString id;
  QString name;
  QString type;
  QString teamId;
};

QVector<LinearState> parseLinearStates(const QByteArray& json);

// Linear GraphQL provider (https://api.linear.app/graphql).
// Supports Personal API Key (Authorization: <key>) and OAuth Bearer tokens.
class LinearProvider : public IntegrationProvider {
  Q_OBJECT

 public:
  explicit LinearProvider(QObject* parent = nullptr);
  ~LinearProvider() override;

  void setConfig(const QString& token, const QString& teamKey = QString(), bool oauth = false, const QString& endpoint = QString());
  bool isConfigured() const;

  QString id() const override {
    return effectiveId(QStringLiteral("linear"));
  }

  QString providerType() const override {
    return QStringLiteral("linear");
  }

  QString displayName() const override {
    return QStringLiteral("Linear");
  }

  void testConnection() override;
  void pullTasks() override;
  void pushStatusChange(const QString& externalId, const QString& newStatus, const QString& project) override;
  void checkIssue(const QString& externalId, const QString& project) override;
  void fetchComments(const QString& externalId, const QString& project) override;
  void fetchStatuses() override;

  void setStatusOverrides(const QHash<QString, QString>& overrides) override {
    m_statusOverrides = overrides;
  }

  bool canLookUpIssues() const override {
    return true;
  }

  void lookUpIssues(const QStringList& externalIds) override;

  bool canPostComments() const override {
    return true;
  }

  void postComment(const QString& externalId, const QString& project, const QString& body) override;

  bool canCreateIssue() const override {
    return true;
  }

  void createIssue(const QString& project,
                   const QString& title,
                   const QString& body,
                   const QString& parentId,
                   const QStringList& labels,
                   const QString& priority) override;

 private:
  struct GqlResult {
    bool ok = false;
    int httpStatus = 0;
    QJsonObject data;
    QString error;
    int retryAfterSecs = 0;
  };

  void query(const QString& gql, const QJsonObject& variables, const std::function<void(const GqlResult&)>& done);
  void resolveTeamId(const QString& teamKey, const std::function<void(const QString&, const QString&)>& done);
  void fetchTeamStates(const QString& teamId, const std::function<void(const QVector<LinearState>&, const QString&)>& done);
  void pullPage(const QString& afterCursor, QVector<ExternalTask> accumulated, int page);
  void withViewer(const std::function<void(const QString&, const QString&, const QString&)>& done);

  QNetworkAccessManager* m_nam = nullptr;
  QString m_endpoint = QStringLiteral("https://api.linear.app/graphql");
  QString m_token;
  QString m_teamKey;
  bool m_oauth = false;
  bool m_pulling = false;
  QString m_viewerId;
  QString m_viewerEmail;
  QHash<QString, QString> m_statusOverrides;
  QHash<QString, QString> m_teamIdsByKey;
  QHash<QString, QVector<LinearState>> m_statesByTeam;
};

}  // namespace heap::integrations
