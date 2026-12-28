#include "integrations/LinearProvider.h"
#include "integrations/ReplyError.h"
#include "integrations/StatusMap.h"
#include "integrations/TrackerFields.h"
#include "net/Network.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrl>

#include <algorithm>

namespace heap::integrations {

namespace {

constexpr int kMaxPages = 10;

QString defaultEndpoint() {
  return QStringLiteral("https://api.linear.app/graphql");
}

QString linearIssueFields() {
  return QStringLiteral(
      "id identifier title description url priority createdAt updatedAt dueDate "
      "state { id name type } "
      "team { id key name } "
      "assignee { id name email } "
      "creator { id name email } "
      "project { name } "
      "cycle { name number } "
      "labels { nodes { name color } } "
      "comments { nodes { id } }");
}

ExternalTask parseLinearIssueObject(const QJsonObject& o) {
  ExternalTask t;
  t.providerId = QStringLiteral("linear");
  t.externalId = o.value(QStringLiteral("identifier")).toString();
  if(t.externalId.isEmpty()) {
    t.externalId = o.value(QStringLiteral("id")).toString();
  }
  t.url = o.value(QStringLiteral("url")).toString();
  t.title = o.value(QStringLiteral("title")).toString();
  t.body = o.value(QStringLiteral("description")).toString();
  t.priority = linearPriorityName(o.value(QStringLiteral("priority")).toInt(0));
  t.createdAt = parseTrackerTimestamp(o.value(QStringLiteral("createdAt")));
  t.updatedAt = parseTrackerTimestamp(o.value(QStringLiteral("updatedAt")));
  t.dueAt = parseTrackerTimestamp(o.value(QStringLiteral("dueDate")), &t.dueHasTime);

  const QJsonObject state = o.value(QStringLiteral("state")).toObject();
  t.status = state.value(QStringLiteral("name")).toString();
  t.statusCategory = linearStateCategory(state.value(QStringLiteral("type")).toString());

  const QJsonObject team = o.value(QStringLiteral("team")).toObject();
  t.project = team.value(QStringLiteral("key")).toString();

  const QJsonObject assignee = o.value(QStringLiteral("assignee")).toObject();
  t.assignee = assignee.value(QStringLiteral("name")).toString();
  const QJsonObject creator = o.value(QStringLiteral("creator")).toObject();
  t.author = creator.value(QStringLiteral("name")).toString();

  const QJsonObject cycle = o.value(QStringLiteral("cycle")).toObject();
  if(!cycle.isEmpty()) {
    t.milestone = cycle.value(QStringLiteral("name")).toString();
    if(t.milestone.isEmpty() && cycle.value(QStringLiteral("number")).isDouble()) {
      t.milestone = QStringLiteral("Cycle %1").arg(cycle.value(QStringLiteral("number")).toInt());
    }
  } else {
    t.milestone = o.value(QStringLiteral("project")).toObject().value(QStringLiteral("name")).toString();
  }

  const QJsonArray labels = o.value(QStringLiteral("labels")).toObject().value(QStringLiteral("nodes")).toArray();
  for(const QJsonValue& lv : labels) {
    const QJsonObject lo = lv.toObject();
    const QString name = lo.value(QStringLiteral("name")).toString();
    if(!name.isEmpty()) {
      t.labels.append(name);
      const QString color = normalizeHexColor(lo.value(QStringLiteral("color")).toString());
      if(!color.isEmpty()) {
        t.labelColors.insert(name, color);
      }
    }
  }

  const QJsonValue commentsVal = o.value(QStringLiteral("comments"));
  if(commentsVal.isObject()) {
    t.commentCount = static_cast<int>(commentsVal.toObject().value(QStringLiteral("nodes")).toArray().size());
  }

  // Store internal Linear UUID in details so mutations can reference it directly.
  const QString uuid = o.value(QStringLiteral("id")).toString();
  if(!uuid.isEmpty()) {
    t.details.insert(QStringLiteral("linearId"), uuid);
  }
  const QString teamId = team.value(QStringLiteral("id")).toString();
  if(!teamId.isEmpty()) {
    t.details.insert(QStringLiteral("teamId"), teamId);
  }
  return t;
}

int linearPriorityFromName(const QString& priority) {
  const QString p = priority.trimmed().toLower();
  if(p == QLatin1String("p0") || p == QLatin1String("urgent") || p == QLatin1String("critical")) {
    return 1;
  }
  if(p == QLatin1String("p1") || p == QLatin1String("high")) {
    return 2;
  }
  if(p == QLatin1String("p2") || p == QLatin1String("medium")) {
    return 3;
  }
  if(p == QLatin1String("p3") || p == QLatin1String("low")) {
    return 4;
  }
  return 0;
}

}  // namespace

QString linearPriorityName(int priority) {
  switch(priority) {
    case 1:
      return QStringLiteral("Urgent");
    case 2:
      return QStringLiteral("High");
    case 3:
      return QStringLiteral("Medium");
    case 4:
      return QStringLiteral("Low");
    default:
      return {};
  }
}

QString linearStateCategory(const QString& type) {
  const QString t = type.trimmed().toLower();
  if(t == QLatin1String("completed") || t == QLatin1String("canceled") || t == QLatin1String("cancelled")) {
    return QStringLiteral("done");
  }
  if(t == QLatin1String("started")) {
    return QStringLiteral("indeterminate");
  }
  return QStringLiteral("new");
}

QVector<ExternalTask> parseLinearIssues(const QByteArray& json) {
  QVector<ExternalTask> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isObject()) {
    return out;
  }
  const QJsonObject data = doc.object().value(QStringLiteral("data")).toObject();
  QJsonArray nodes = data.value(QStringLiteral("issues")).toObject().value(QStringLiteral("nodes")).toArray();
  if(nodes.isEmpty()) {
    nodes = data.value(QStringLiteral("viewer"))
                .toObject()
                .value(QStringLiteral("assignedIssues"))
                .toObject()
                .value(QStringLiteral("nodes"))
                .toArray();
  }
  out.reserve(nodes.size());
  for(const QJsonValue& v : nodes) {
    if(!v.isObject()) {
      continue;
    }
    ExternalTask t = parseLinearIssueObject(v.toObject());
    if(!t.externalId.isEmpty()) {
      out.append(t);
    }
  }
  return out;
}

QVector<ExternalComment> parseLinearComments(const QByteArray& json, int* total, const QString& selfEmail) {
  QVector<ExternalComment> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isObject()) {
    if(total) {
      *total = -1;
    }
    return out;
  }
  const QJsonArray nodes = doc.object()
                               .value(QStringLiteral("data"))
                               .toObject()
                               .value(QStringLiteral("issue"))
                               .toObject()
                               .value(QStringLiteral("comments"))
                               .toObject()
                               .value(QStringLiteral("nodes"))
                               .toArray();
  if(total) {
    *total = static_cast<int>(nodes.size());
  }
  out.reserve(nodes.size());
  for(const QJsonValue& v : nodes) {
    const QJsonObject o = v.toObject();
    const QString body = o.value(QStringLiteral("body")).toString();
    if(body.isEmpty()) {
      continue;
    }
    const QJsonObject user = o.value(QStringLiteral("user")).toObject();
    ExternalComment c;
    c.author = user.value(QStringLiteral("name")).toString();
    c.email = user.value(QStringLiteral("email")).toString();
    c.login = user.value(QStringLiteral("displayName")).toString();
    c.avatarUrl = user.value(QStringLiteral("avatarUrl")).toString();
    c.mine = !selfEmail.isEmpty() && c.email.compare(selfEmail, Qt::CaseInsensitive) == 0;
    c.body = body;
    c.createdAt = parseTrackerTimestamp(o.value(QStringLiteral("createdAt")));
    c.url = o.value(QStringLiteral("url")).toString();
    out.append(c);
  }
  std::sort(out.begin(), out.end(), [](const ExternalComment& a, const ExternalComment& b) {
    return a.createdAt > b.createdAt;
  });
  return out;
}

QVector<LinearState> parseLinearStates(const QByteArray& json) {
  QVector<LinearState> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isObject()) {
    return out;
  }
  const QJsonObject data = doc.object().value(QStringLiteral("data")).toObject();
  QJsonArray nodes =
      data.value(QStringLiteral("team")).toObject().value(QStringLiteral("states")).toObject().value(QStringLiteral("nodes")).toArray();
  if(nodes.isEmpty()) {
    nodes = data.value(QStringLiteral("workflowStates")).toObject().value(QStringLiteral("nodes")).toArray();
  }
  for(const QJsonValue& v : nodes) {
    const QJsonObject o = v.toObject();
    LinearState s;
    s.id = o.value(QStringLiteral("id")).toString();
    s.name = o.value(QStringLiteral("name")).toString();
    s.type = o.value(QStringLiteral("type")).toString();
    s.teamId = o.value(QStringLiteral("team")).toObject().value(QStringLiteral("id")).toString();
    if(!s.id.isEmpty() && !s.name.isEmpty()) {
      out.append(s);
    }
  }
  return out;
}

// ───────────────────────── LinearProvider ─────────────────────────

LinearProvider::LinearProvider(QObject* parent) : IntegrationProvider(parent), m_nam(heap::net::Network::instance().createManager(this)) {
}

LinearProvider::~LinearProvider() = default;

void LinearProvider::setConfig(const QString& token, const QString& teamKey, bool oauth, const QString& endpoint) {
  m_token = token.trimmed();
  m_teamKey = teamKey.trimmed().toUpper();
  m_oauth = oauth;
  const QString ep = endpoint.trimmed();
  m_endpoint = ep.isEmpty() ? defaultEndpoint() : ep;
}

bool LinearProvider::isConfigured() const {
  return !m_token.isEmpty();
}

void LinearProvider::query(const QString& gql, const QJsonObject& variables, const std::function<void(const GqlResult&)>& done) {
  if(retired()) {
    return;
  }
  QNetworkRequest req{QUrl(m_endpoint)};
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
  req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  req.setRawHeader("Accept", "application/json");
  req.setRawHeader("User-Agent", "tabless-sync");
  const QByteArray auth = m_oauth ? (QByteArrayLiteral("Bearer ") + m_token.toUtf8()) : m_token.toUtf8();
  req.setRawHeader("Authorization", auth);

  QJsonObject payload{{QStringLiteral("query"), gql}};
  if(!variables.isEmpty()) {
    payload.insert(QStringLiteral("variables"), variables);
  }
  QNetworkReply* reply = m_nam->post(req, QJsonDocument(payload).toJson(QJsonDocument::Compact));
  connect(reply, &QNetworkReply::finished, this, [reply, done]() {
    reply->deleteLater();
    GqlResult r;
    r.httpStatus = replyHttpStatus(reply);
    r.retryAfterSecs = retryAfterMs(reply->rawHeader("Retry-After"), QDateTime::currentDateTime()) / 1000;
    const QByteArray body = reply->readAll();
    if(reply->error() != QNetworkReply::NoError) {
      r.error = describeHttpError(r.httpStatus, body, reply->errorString());
      done(r);
      return;
    }
    const QJsonDocument doc = QJsonDocument::fromJson(body);
    if(!doc.isObject()) {
      r.error = QStringLiteral("Linear returned invalid JSON");
      done(r);
      return;
    }
    const QJsonObject root = doc.object();
    const QJsonArray errors = root.value(QStringLiteral("errors")).toArray();
    if(!errors.isEmpty()) {
      r.error = errors.first().toObject().value(QStringLiteral("message")).toString();
      if(r.error.isEmpty()) {
        r.error = QStringLiteral("Linear GraphQL error");
      }
      done(r);
      return;
    }
    r.ok = true;
    r.data = root.value(QStringLiteral("data")).toObject();
    done(r);
  });
}

void LinearProvider::withViewer(const std::function<void(const QString&, const QString&, const QString&)>& done) {
  if(!m_viewerId.isEmpty()) {
    done(m_viewerId, m_viewerEmail, QString());
    return;
  }
  query(QStringLiteral("query { viewer { id email name } }"), {}, [this, done](const GqlResult& r) {
    if(!r.ok) {
      done(QString(), QString(), r.error);
      return;
    }
    const QJsonObject v = r.data.value(QStringLiteral("viewer")).toObject();
    m_viewerId = v.value(QStringLiteral("id")).toString();
    m_viewerEmail = v.value(QStringLiteral("email")).toString();
    done(m_viewerId, m_viewerEmail, QString());
  });
}

void LinearProvider::testConnection() {
  if(!isConfigured()) {
    emit connectionTested(false, QStringLiteral("Linear API key is missing"));
    return;
  }
  query(QStringLiteral("query { viewer { id name email } }"), {}, [this](const GqlResult& r) {
    if(r.ok) {
      const QJsonObject v = r.data.value(QStringLiteral("viewer")).toObject();
      m_viewerId = v.value(QStringLiteral("id")).toString();
      m_viewerEmail = v.value(QStringLiteral("email")).toString();
    }
    emit connectionTested(r.ok, r.ok ? QString() : r.error);
  });
}

void LinearProvider::pullTasks() {
  if(!isConfigured()) {
    emit pullFailed(0, QStringLiteral("Linear API key is missing"));
    return;
  }
  if(m_pulling) {
    return;
  }
  m_pulling = true;
  pullPage(QString(), {}, 0);
}

void LinearProvider::pullPage(const QString& afterCursor, QVector<ExternalTask> accumulated, int page) {
  const bool byTeam = !m_teamKey.isEmpty();
  const QString fields = linearIssueFields();
  QString gql;
  QJsonObject vars;
  if(byTeam) {
    gql = QStringLiteral(
              "query($teamKey: String!, $after: String) { "
              "issues(first: 50, after: $after, filter: { team: { key: { eq: $teamKey } } }) { "
              "pageInfo { hasNextPage endCursor } nodes { %1 } } }")
              .arg(fields);
    vars.insert(QStringLiteral("teamKey"), m_teamKey);
  } else {
    gql = QStringLiteral(
              "query($after: String) { "
              "viewer { assignedIssues(first: 50, after: $after) { "
              "pageInfo { hasNextPage endCursor } nodes { %1 } } } }")
              .arg(fields);
  }
  if(!afterCursor.isEmpty()) {
    vars.insert(QStringLiteral("after"), afterCursor);
  }

  query(gql, vars, [this, byTeam, accumulated, page](const GqlResult& r) mutable {
    if(!r.ok) {
      m_pulling = false;
      setLastRetryAfterSecs(r.retryAfterSecs);
      if(!accumulated.isEmpty()) {
        setLastPullComplete(false);
        emit tasksFetched(accumulated);
      }
      emit pullFailed(r.httpStatus, r.error);
      return;
    }
    const QJsonObject wrapper = QJsonObject{{QStringLiteral("data"), r.data}};
    const QByteArray raw = QJsonDocument(wrapper).toJson(QJsonDocument::Compact);
    QVector<ExternalTask> items = parseLinearIssues(raw);
    for(ExternalTask& t : items) {
      t.crossProject = !byTeam;
      if(!t.project.isEmpty()) {
        const QString tid = t.details.value(QStringLiteral("teamId")).toString();
        if(!tid.isEmpty()) {
          m_teamIdsByKey.insert(t.project.toUpper(), tid);
        }
      }
    }
    accumulated += items;

    const QJsonObject conn = byTeam ? r.data.value(QStringLiteral("issues")).toObject()
                                    : r.data.value(QStringLiteral("viewer")).toObject().value(QStringLiteral("assignedIssues")).toObject();
    const QJsonObject pageInfo = conn.value(QStringLiteral("pageInfo")).toObject();
    const bool hasNext = pageInfo.value(QStringLiteral("hasNextPage")).toBool(false);
    const QString endCursor = pageInfo.value(QStringLiteral("endCursor")).toString();

    if(hasNext && !endCursor.isEmpty() && page + 1 < kMaxPages) {
      pullPage(endCursor, std::move(accumulated), page + 1);
      return;
    }
    m_pulling = false;
    setLastPullComplete(!(hasNext && page + 1 >= kMaxPages));
    emit tasksFetched(accumulated);
  });
}

void LinearProvider::fetchComments(const QString& externalId, const QString& /*project*/) {
  if(!isConfigured() || externalId.isEmpty()) {
    emit commentsFetched(externalId, {}, QStringLiteral("not configured"));
    return;
  }
  const QString gql = QStringLiteral(
      "query($id: String!) { issue(id: $id) { "
      "comments(last: 30) { nodes { id body createdAt url "
      "user { name displayName email avatarUrl } } } } }");
  query(gql, QJsonObject{{QStringLiteral("id"), externalId}}, [this, externalId](const GqlResult& r) {
    if(!r.ok) {
      emit commentsFetched(externalId, {}, r.error);
      return;
    }
    int total = -1;
    const QByteArray raw = QJsonDocument(QJsonObject{{QStringLiteral("data"), r.data}}).toJson(QJsonDocument::Compact);
    const QVector<ExternalComment> comments = parseLinearComments(raw, &total, m_viewerEmail);
    setLastCommentTotal(total);
    emit commentsFetched(externalId, comments, QString());
  });
}

void LinearProvider::fetchStatuses() {
  if(!isConfigured()) {
    return;
  }
  const QString gql = m_teamKey.isEmpty() ? QStringLiteral("query { workflowStates { nodes { id name type team { id key } } } }")
                                          : QStringLiteral(
                                                "query($key: String!) { workflowStates(filter: { team: { key: { eq: $key } } }) { nodes { "
                                                "id name type team { id key } } } }");
  const QJsonObject vars = m_teamKey.isEmpty() ? QJsonObject{} : QJsonObject{{QStringLiteral("key"), m_teamKey}};
  query(gql, vars, [this](const GqlResult& r) {
    if(!r.ok) {
      return;
    }
    const QByteArray raw = QJsonDocument(QJsonObject{{QStringLiteral("data"), r.data}}).toJson(QJsonDocument::Compact);
    const QVector<LinearState> states = parseLinearStates(raw);
    QStringList names;
    for(const LinearState& s : states) {
      if(!names.contains(s.name)) {
        names.append(s.name);
      }
      if(!s.teamId.isEmpty()) {
        m_statesByTeam[s.teamId].append(s);
      }
    }
    if(!names.isEmpty()) {
      emit statusesFetched(names);
    }
  });
}

void LinearProvider::checkIssue(const QString& externalId, const QString& project) {
  if(!isConfigured() || externalId.isEmpty()) {
    emit issueChecked(externalId, project, false, -1, QStringLiteral("not configured"), QString(), FilterUnknown);
    return;
  }
  const QString gql =
      QStringLiteral("query($id: String!) { issue(id: $id) { id identifier state { name type } team { key } assignee { id } } }");
  query(gql, QJsonObject{{QStringLiteral("id"), externalId}}, [this, externalId, project](const GqlResult& r) {
    if(!r.ok) {
      emit issueChecked(externalId, project, false, r.httpStatus, r.error, QString(), FilterUnknown);
      return;
    }
    const QJsonObject issue = r.data.value(QStringLiteral("issue")).toObject();
    if(issue.isEmpty()) {
      emit issueChecked(externalId, project, false, 404, QStringLiteral("issue not found"), QString(), FilterOut);
      return;
    }
    const QString status = issue.value(QStringLiteral("state")).toObject().value(QStringLiteral("name")).toString();
    const QString teamKey = issue.value(QStringLiteral("team")).toObject().value(QStringLiteral("key")).toString();
    const QString assigneeId = issue.value(QStringLiteral("assignee")).toObject().value(QStringLiteral("id")).toString();
    if(!m_teamKey.isEmpty()) {
      const bool match = teamKey.compare(m_teamKey, Qt::CaseInsensitive) == 0;
      emit issueChecked(externalId, project, true, 200, QString(), status, match ? FilterIn : FilterOut);
      return;
    }
    withViewer([this, externalId, project, status, assigneeId](const QString& viewerId, const QString&, const QString&) {
      if(viewerId.isEmpty()) {
        emit issueChecked(externalId, project, true, 200, QString(), status, FilterUnknown);
        return;
      }
      emit issueChecked(externalId, project, true, 200, QString(), status, assigneeId == viewerId ? FilterIn : FilterOut);
    });
  });
}

void LinearProvider::lookUpIssues(const QStringList& externalIds) {
  if(!isConfigured() || externalIds.isEmpty()) {
    emit issuesLookedUp({}, {});
    return;
  }
  const QString gql =
      QStringLiteral("query($ids: [String!]) { issues(filter: { identifier: { in: $ids } }) { nodes { %1 } } }").arg(linearIssueFields());
  QJsonArray ids;
  for(const QString& id : externalIds) {
    ids.append(id);
  }
  // Note: Linear's identifier filter expects issue numbers or UUIDs; fall back to per-issue lookup if needed.
  query(gql, QJsonObject{{QStringLiteral("ids"), ids}}, [this](const GqlResult& r) {
    if(!r.ok) {
      emit issuesLookedUp({}, {});
      return;
    }
    const QByteArray raw = QJsonDocument(QJsonObject{{QStringLiteral("data"), r.data}}).toJson(QJsonDocument::Compact);
    const QVector<ExternalTask> found = parseLinearIssues(raw);
    emit issuesLookedUp(found, {});
  });
}

void LinearProvider::resolveTeamId(const QString& teamKey, const std::function<void(const QString&, const QString&)>& done) {
  const QString upper = teamKey.trimmed().toUpper();
  if(m_teamIdsByKey.contains(upper)) {
    done(m_teamIdsByKey.value(upper), QString());
    return;
  }
  const QString gql = upper.isEmpty()
                          ? QStringLiteral("query { teams(first: 1) { nodes { id key } } }")
                          : QStringLiteral("query($key: String!) { teams(filter: { key: { eq: $key } }) { nodes { id key } } }");
  const QJsonObject vars = upper.isEmpty() ? QJsonObject{} : QJsonObject{{QStringLiteral("key"), upper}};
  query(gql, vars, [this, done](const GqlResult& r) {
    if(!r.ok) {
      done(QString(), r.error);
      return;
    }
    const QJsonArray nodes = r.data.value(QStringLiteral("teams")).toObject().value(QStringLiteral("nodes")).toArray();
    if(nodes.isEmpty()) {
      done(QString(), QStringLiteral("Linear team not found"));
      return;
    }
    const QJsonObject team = nodes.first().toObject();
    const QString id = team.value(QStringLiteral("id")).toString();
    const QString key = team.value(QStringLiteral("key")).toString().toUpper();
    if(!id.isEmpty() && !key.isEmpty()) {
      m_teamIdsByKey.insert(key, id);
    }
    done(id, QString());
  });
}

void LinearProvider::fetchTeamStates(const QString& teamId, const std::function<void(const QVector<LinearState>&, const QString&)>& done) {
  if(m_statesByTeam.contains(teamId) && !m_statesByTeam.value(teamId).isEmpty()) {
    done(m_statesByTeam.value(teamId), QString());
    return;
  }
  const QString gql = QStringLiteral("query($id: String!) { team(id: $id) { states { nodes { id name type } } } }");
  query(gql, QJsonObject{{QStringLiteral("id"), teamId}}, [this, teamId, done](const GqlResult& r) {
    if(!r.ok) {
      done({}, r.error);
      return;
    }
    const QByteArray raw = QJsonDocument(QJsonObject{{QStringLiteral("data"), r.data}}).toJson(QJsonDocument::Compact);
    const QVector<LinearState> states = parseLinearStates(raw);
    m_statesByTeam.insert(teamId, states);
    done(states, QString());
  });
}

void LinearProvider::pushStatusChange(const QString& externalId, const QString& newStatus, const QString& project) {
  if(!isConfigured() || externalId.isEmpty()) {
    emit taskPushed(externalId, project, false, QStringLiteral("not configured"), QString());
    return;
  }
  const QString gql = QStringLiteral("query($id: String!) { issue(id: $id) { id team { id key } } }");
  query(gql, QJsonObject{{QStringLiteral("id"), externalId}}, [this, externalId, newStatus, project](const GqlResult& r) {
    if(!r.ok) {
      emit taskPushed(externalId, project, false, r.error, QString());
      return;
    }
    const QJsonObject issue = r.data.value(QStringLiteral("issue")).toObject();
    const QString issueId = issue.value(QStringLiteral("id")).toString();
    const QString teamId = issue.value(QStringLiteral("team")).toObject().value(QStringLiteral("id")).toString();
    if(issueId.isEmpty() || teamId.isEmpty()) {
      emit taskPushed(externalId, project, false, QStringLiteral("issue not found"), QString());
      return;
    }
    fetchTeamStates(teamId, [this, externalId, newStatus, project, issueId](const QVector<LinearState>& states, const QString& err) {
      if(!err.isEmpty() || states.isEmpty()) {
        emit taskPushed(externalId, project, false, err.isEmpty() ? QStringLiteral("no workflow states") : err, QString());
        return;
      }
      // Prefer exact override match, then StatusMap column match.
      LinearState target;
      for(const LinearState& s : states) {
        if(s.name.compare(newStatus, Qt::CaseInsensitive) == 0) {
          target = s;
          break;
        }
      }
      if(target.id.isEmpty()) {
        for(const LinearState& s : states) {
          const QString col = StatusMap::column(s.name, m_statusOverrides, StatusMap::categoryColumn(linearStateCategory(s.type)));
          if(col.compare(newStatus, Qt::CaseInsensitive) == 0) {
            target = s;
            break;
          }
        }
      }
      if(target.id.isEmpty()) {
        emit taskPushed(externalId, project, false, QStringLiteral("no matching Linear state for %1").arg(newStatus), QString());
        return;
      }
      const QString mut = QStringLiteral(
          "mutation($id: String!, $stateId: String!) { "
          "issueUpdate(id: $id, input: { stateId: $stateId }) { "
          "success issue { state { name } } } }");
      query(mut,
            QJsonObject{{QStringLiteral("id"), issueId}, {QStringLiteral("stateId"), target.id}},
            [this, externalId, project, target](const GqlResult& mr) {
              if(!mr.ok) {
                emit taskPushed(externalId, project, false, mr.error, QString());
                return;
              }
              const QJsonObject upd = mr.data.value(QStringLiteral("issueUpdate")).toObject();
              if(!upd.value(QStringLiteral("success")).toBool(false)) {
                emit taskPushed(externalId, project, false, QStringLiteral("Linear rejected the status update"), QString());
                return;
              }
              const QString remote = upd.value(QStringLiteral("issue"))
                                         .toObject()
                                         .value(QStringLiteral("state"))
                                         .toObject()
                                         .value(QStringLiteral("name"))
                                         .toString();
              emit taskPushed(externalId, project, true, QString(), remote.isEmpty() ? target.name : remote);
            });
    });
  });
}

void LinearProvider::postComment(const QString& externalId, const QString& project, const QString& body) {
  if(!isConfigured() || externalId.isEmpty() || body.trimmed().isEmpty()) {
    emit commentPosted(externalId, project, false, QStringLiteral("invalid comment"), {});
    return;
  }
  const QString lookup = QStringLiteral("query($id: String!) { issue(id: $id) { id } }");
  query(lookup, QJsonObject{{QStringLiteral("id"), externalId}}, [this, externalId, project, body](const GqlResult& r) {
    if(!r.ok) {
      emit commentPosted(externalId, project, false, r.error, {});
      return;
    }
    const QString issueId = r.data.value(QStringLiteral("issue")).toObject().value(QStringLiteral("id")).toString();
    if(issueId.isEmpty()) {
      emit commentPosted(externalId, project, false, QStringLiteral("issue not found"), {});
      return;
    }
    const QString mut = QStringLiteral(
        "mutation($issueId: String!, $body: String!) { "
        "commentCreate(input: { issueId: $issueId, body: $body }) { "
        "success comment { id body createdAt url user { name email displayName avatarUrl } } } }");
    query(mut,
          QJsonObject{{QStringLiteral("issueId"), issueId}, {QStringLiteral("body"), body}},
          [this, externalId, project](const GqlResult& mr) {
            if(!mr.ok) {
              emit commentPosted(externalId, project, false, mr.error, {});
              return;
            }
            const QJsonObject res = mr.data.value(QStringLiteral("commentCreate")).toObject();
            if(!res.value(QStringLiteral("success")).toBool(false)) {
              emit commentPosted(externalId, project, false, QStringLiteral("Linear rejected the comment"), {});
              return;
            }
            const QJsonObject co = res.value(QStringLiteral("comment")).toObject();
            const QJsonObject user = co.value(QStringLiteral("user")).toObject();
            ExternalComment c;
            c.author = user.value(QStringLiteral("name")).toString();
            c.email = user.value(QStringLiteral("email")).toString();
            c.login = user.value(QStringLiteral("displayName")).toString();
            c.avatarUrl = user.value(QStringLiteral("avatarUrl")).toString();
            c.mine = true;
            c.body = co.value(QStringLiteral("body")).toString();
            c.createdAt = parseTrackerTimestamp(co.value(QStringLiteral("createdAt")));
            c.url = co.value(QStringLiteral("url")).toString();
            emit commentPosted(externalId, project, true, QString(), c);
          });
  });
}

void LinearProvider::createIssue(const QString& project,
                                 const QString& title,
                                 const QString& body,
                                 const QString& parentId,
                                 const QStringList& /*labels*/,
                                 const QString& priority) {
  if(!isConfigured() || title.trimmed().isEmpty()) {
    emit issueCreated(project, false, QStringLiteral("title is required"), QString(), QString());
    return;
  }
  const QString teamKey = project.trimmed().isEmpty() ? m_teamKey : project.trimmed();
  resolveTeamId(teamKey, [this, project, title, body, parentId, priority](const QString& teamId, const QString& err) {
    if(teamId.isEmpty()) {
      emit issueCreated(project, false, err.isEmpty() ? QStringLiteral("team not found") : err, QString(), QString());
      return;
    }
    QJsonObject input;
    input.insert(QStringLiteral("teamId"), teamId);
    input.insert(QStringLiteral("title"), title.trimmed());
    if(!body.isEmpty()) {
      input.insert(QStringLiteral("description"), body);
    }
    if(!parentId.trimmed().isEmpty()) {
      input.insert(QStringLiteral("parentId"), parentId.trimmed());
    }
    const int prio = linearPriorityFromName(priority);
    if(prio > 0) {
      input.insert(QStringLiteral("priority"), prio);
    }
    const QString mut = QStringLiteral(
        "mutation($input: IssueCreateInput!) { "
        "issueCreate(input: $input) { success issue { identifier url } } }");
    query(mut, QJsonObject{{QStringLiteral("input"), input}}, [this, project](const GqlResult& mr) {
      if(!mr.ok) {
        emit issueCreated(project, false, mr.error, QString(), QString());
        return;
      }
      const QJsonObject res = mr.data.value(QStringLiteral("issueCreate")).toObject();
      if(!res.value(QStringLiteral("success")).toBool(false)) {
        emit issueCreated(project, false, QStringLiteral("Linear rejected issue creation"), QString(), QString());
        return;
      }
      const QJsonObject issue = res.value(QStringLiteral("issue")).toObject();
      emit issueCreated(
          project, true, QString(), issue.value(QStringLiteral("identifier")).toString(), issue.value(QStringLiteral("url")).toString());
    });
  });
}

}  // namespace heap::integrations
