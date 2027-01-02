#include "integrations/CiStatus.h"
#include "integrations/ReadTimeout.h"
#include "integrations/ReplyError.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TicketForm.h"
#include "integrations/TrackerAccess.h"
#include "net/Backoff.h"
#include "net/FeatureGate.h"
#include "net/Network.h"

#include <QElapsedTimer>
#include <QFutureWatcher>
#include <QIODevice>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPromise>
#include <QRegularExpression>
#include <QSet>
#include <QThreadPool>
#include <QTimer>
#include <QTimeZone>
#include <QUrl>
#include <QUrlQuery>

#include <algorithm>
#include <utility>

namespace heap::integrations {

namespace {

bool teaServer(const QString& id) {
  return id == QLatin1String("gitea") || id == QLatin1String("forgejo");
}

QString readError(QNetworkReply* reply, int status) {
  return describeHttpError(status, reply->isOpen() ? reply->readAll() : QByteArray{}, reply->errorString());
}

QString teaRepo(const QString& site, const QString& htmlUrl, const QString& number) {
  const QUrl base(site);
  const QUrl issue(htmlUrl);
  if(!base.isValid() || base.host().isEmpty() || !issue.isValid() || issue.scheme() != base.scheme() ||
     issue.authority() != base.authority()) {
    return {};
  }
  const QString prefix = base.path() + QChar('/');
  const QString suffix = QStringLiteral("/issues/") + number;
  const auto path = issue.path();
  if(!path.startsWith(prefix) || !path.endsWith(suffix)) {
    return {};
  }
  const auto repo = path.mid(prefix.size(), path.size() - prefix.size() - suffix.size());
  return tickets::validProject(repo, false) ? repo : QString();
}

}  // namespace

QVector<ExternalTask> parseWithFieldMap(const QByteArray& json, const FieldMap& map, const QString& providerId, const QString& baseUrl) {
  QVector<ExternalTask> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);

  QJsonArray arr;
  if(map.arrayPointer.isEmpty()) {
    if(!doc.isArray()) {
      return out;
    }
    arr = doc.array();
  } else {
    if(!doc.isObject()) {
      return out;
    }
    arr = valueAtPath(doc.object(), map.arrayPointer).toArray();
  }

  QString site = baseUrl;
  while(site.endsWith('/')) {
    site.chop(1);
  }

  out.reserve(arr.size());
  for(const auto& v : arr) {
    if(!v.isObject()) {
      continue;
    }
    const QJsonObject o = v.toObject();
    // Both endpoints can include PRs despite type=issues. Never import one
    // as a writable issue. Ordinary issues may carry a null pull_request.
    if(teaServer(providerId) && !o.value(QStringLiteral("pull_request")).isUndefined() &&
       !o.value(QStringLiteral("pull_request")).isNull()) {
      continue;
    }
    ExternalTask t;
    t.providerId = providerId;
    t.externalId = fieldStr(o, map.id);
    t.title = fieldStr(o, map.title);
    t.body = fieldStr(o, map.body);

    if(!map.boolStatusField.isEmpty()) {
      const bool done = valueAtPath(o, map.boolStatusField).toBool();
      t.status = done ? map.boolTrueStatus : map.boolFalseStatus;
    } else {
      t.status = fieldStr(o, map.status);
    }
    t.priority = fieldStr(o, map.priority);

    if(!map.urlTemplate.isEmpty()) {
      QString url = map.urlTemplate;
      url.replace(QStringLiteral("{baseUrl}"), site);
      url.replace(QStringLiteral("{id}"), t.externalId);
      t.url = url;
    } else {
      t.url = fieldStr(o, map.url);
    }

    t.updatedAt = parseTrackerTimestamp(valueAtPath(o, map.updatedAt));
    t.createdAt = parseTrackerTimestamp(valueAtPath(o, map.createdAt));
    t.dueAt = parseTrackerTimestamp(valueAtPath(o, map.dueAt), &t.dueHasTime);
    // A provider that answers the question separately (ClickUp's due_date_time)
    // overrules what the value's own shape suggested.
    if(!map.dueHasTimeField.isEmpty() && t.dueAt.isValid()) {
      t.dueHasTime = valueAtPath(o, map.dueHasTimeField).toBool();
    }
    t.assignee = fieldStr(o, map.assignee);
    t.author = fieldStr(o, map.author);
    t.issueType = fieldStr(o, map.issueType);
    t.project = sanitizeProject(fieldStr(o, map.project));
    if(providerId == QLatin1String("asana")) {
      t.project = joinObjectField(o.value(QStringLiteral("projects")), QStringLiteral("name"));
    } else if(providerId == QLatin1String("clickup") || providerId == QLatin1String("redmine")) {
      // These are human display names only, never repository URL segments.
      t.project = fieldStr(o, map.project).trimmed();
      if(providerId == QLatin1String("clickup")) {
        t.assignee = joinObjectField(o.value(QStringLiteral("assignees")), QStringLiteral("username"));
        t.details.insert(QStringLiteral("sourceListId"), fieldStr(o, QStringLiteral("list.id")));
        t.details.insert(QStringLiteral("parentId"), fieldStr(o, QStringLiteral("parent")));
        const auto list = fieldStr(o, QStringLiteral("list.id"));
        if(!list.isEmpty() && !t.status.isEmpty()) {
          t.details.insert(QStringLiteral("listName"), t.status);
          t.status += QStringLiteral(" [") + list + QChar(']');
        }
        if(fieldStr(o, QStringLiteral("status.type")) == QLatin1String("closed")) {
          t.statusCategory = QStringLiteral("done");
        }
      } else if(valueAtPath(o, QStringLiteral("status.is_closed")).toBool() || !fieldStr(o, QStringLiteral("closed_on")).isEmpty()) {
        t.statusCategory = QStringLiteral("done");
      }
    } else if(providerId == QLatin1String("todoist")) {
      const auto due = o.value(QStringLiteral("due")).toObject();
      const auto zoneName = tickets::text(due, "timezone");
      if(due.value(QStringLiteral("is_recurring")).toBool()) {
        t.details.insert(QStringLiteral("recurringDue"), tickets::text(due, "string"));
      }
      if(!zoneName.isEmpty() && t.dueHasTime) {
        const auto text = fieldStr(o, map.dueAt).trimmed();
        const auto dt = QDateTime::fromString(text, Qt::ISODate);
        // A Z or explicit offset already identifies an instant. Only a
        // wall-clock value needs to be interpreted in the accompanying zone.
        if(dt.timeSpec() == Qt::LocalTime) {
          const QTimeZone zone(zoneName.toUtf8());
          const auto wall = QDateTime::fromString(text + QChar('Z'), Qt::ISODate);
          const QDateTime instant(wall.date(), wall.time(), zone);
          if(zone.isValid() && instant.isValid() && instant.date() == wall.date() && instant.time() == wall.time()) {
            t.dueAt = instant.toLocalTime();
          } else {
            t.dueAt = QDateTime();
            t.dueHasTime = false;
            t.details.insert(QStringLiteral("unknownDue"), text + QChar(' ') + zoneName);
          }
        }
      }
    }
    if(teaServer(providerId) && t.project.isEmpty()) {
      t.project = teaRepo(site, t.url, t.externalId);
    }
    if(providerId == QLatin1String("sentry")) {
      // Only group facts survive sync. A full event can contain request data,
      // user details and local variables. It never belongs on the card.
      t.details.insert(QStringLiteral("sentry"),
                       QJsonObject{{QStringLiteral("projectId"), tickets::text(o.value(QStringLiteral("project")).toObject(), "id")},
                                   {QStringLiteral("shortId"), tickets::text(o, "shortId")},
                                   {QStringLiteral("count"), tickets::text(o, "count")},
                                   {QStringLiteral("users"), tickets::text(o, "userCount")}});
    }
    t.milestone = fieldStr(o, map.milestone);
    if(!map.commentCount.isEmpty()) {
      const QJsonValue n = valueAtPath(o, map.commentCount);
      if(n.isDouble()) {
        t.commentCount = n.toInt(-1);
      }
    }

    if(!map.labels.isEmpty()) {
      const QJsonArray labels = valueAtPath(o, map.labels).toArray();
      for(const auto& lv : labels) {
        QString name;
        QString color;
        if(map.labelNameKey.isEmpty()) {
          name = lv.toString();
        } else if(lv.isObject()) {
          const QJsonObject lo = lv.toObject();
          name = lo.value(map.labelNameKey).toString();
          if(!map.labelColorKey.isEmpty()) {
            color = normalizeHexColor(lo.value(map.labelColorKey).toString());
          }
        }
        if(!name.isEmpty()) {
          t.labels.append(name);
          if(!color.isEmpty()) {
            t.labelColors.insert(name, color);
          }
        }
      }
    }
    out.append(t);
  }
  return out;
}

QVector<ExternalComment> parseCommentsWithMap(const QByteArray& json, const CommentMap& map) {
  QVector<ExternalComment> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);

  QJsonArray arr;
  if(map.arrayPointer.isEmpty()) {
    if(!doc.isArray()) {
      return out;
    }
    arr = doc.array();
  } else {
    if(!doc.isObject()) {
      return out;
    }
    arr = valueAtPath(doc.object(), map.arrayPointer).toArray();
  }

  out.reserve(arr.size());
  for(const auto& v : arr) {
    if(!v.isObject()) {
      continue;
    }
    const QJsonObject o = v.toObject();
    // GitLab returns "changed the description" alongside real comments.
    if(!map.skipIfTrue.isEmpty() && valueAtPath(o, map.skipIfTrue).toBool()) {
      continue;
    }
    ExternalComment c;
    c.author = fieldStr(o, map.author);
    c.body = fieldStr(o, map.body);
    c.createdAt = parseTrackerTimestamp(valueAtPath(o, map.createdAt));
    c.url = fieldStr(o, map.url);
    if(c.url.isEmpty() && !map.anchorId.isEmpty()) {
      const QJsonValue id = valueAtPath(o, map.anchorId);
      const QString idText = id.isDouble() ? QString::number(static_cast<qint64>(id.toDouble())) : id.toString();
      if(!idText.isEmpty()) {
        c.anchor = map.anchorPrefix + idText;
      }
    }
    if(c.body.isEmpty()) {
      continue;
    }
    out.append(c);
  }
  return out;
}

RestIssueProvider::RestIssueProvider(ProviderDescriptor desc, QObject* parent) :
    IntegrationProvider(parent), m_desc(std::move(desc)), m_nam(heap::net::Network::instance().createManager(this)) {
}

RestIssueProvider::~RestIssueProvider() = default;

void RestIssueProvider::setConfig(const QVariantMap& cfg) {
  stopWatchingCi();
  m_selfLogin.clear();
  ++m_configGeneration;
  ++m_reviewGeneration;
  // In-flight callbacks belong to the previous account. A fresh pull must
  // neither inherit its pages nor wait for a dead socket on that server.
  m_pull = Pull{};
  m_reviewInFlight = false;
  m_explicitRead = false;
  setLastRetryAfterSecs(0);
  m_reviewPolls.clear();
  m_forgeRetryAt = {};
  m_reviewTurn = 0;
  m_liveReviews.clear();
  m_openByRole.clear();
  m_roleTurn = 0;
  m_roleInFlight = false;
  m_roleRetryAt = {};
  m_roleFailures = 0;
  m_probeETag.clear();
  m_probeNewest = {};
  m_cfg.clear();
  for(auto it = cfg.constBegin(); it != cfg.constEnd(); ++it) {
    m_cfg.insert(it.key(), it.value().toString().trimmed());
  }
}

bool RestIssueProvider::isConfigured() const {
  if(m_desc.archiveOnly) {
    return false;
  }
  for(const QString& key : m_desc.requiredKeys) {
    if(m_cfg.value(key).toString().isEmpty()) {
      return false;
    }
  }
  return true;
}

QString RestIssueProvider::expand(const QString& tmpl, const QVariantMap& extra) const {
  QString out;
  out.reserve(tmpl.size());
  int i = 0;
  while(i < tmpl.size()) {
    const QChar c = tmpl.at(i);
    if(c != QChar('{')) {
      out += c;
      ++i;
      continue;
    }
    const int close = tmpl.indexOf(QChar('}'), i);
    if(close < 0) {
      out += tmpl.mid(i);
      break;
    }
    QString token = tmpl.mid(i + 1, close - i - 1);
    bool enc = false;
    if(token.endsWith(QStringLiteral(":enc"))) {
      enc = true;
      token.chop(4);
    }
    QString value = extra.contains(token) ? extra.value(token).toString() : m_cfg.value(token).toString();
    if(token == QStringLiteral("host") || token == QStringLiteral("baseUrl")) {
      while(value.endsWith('/')) {
        value.chop(1);
      }
    }
    if(enc) {
      value = QString::fromUtf8(QUrl::toPercentEncoding(value));
    }
    out += value;
    i = close + 1;
  }
  return out;
}

bool RestIssueProvider::inSelfScope() const {
  return !m_desc.selfListPathTemplate.isEmpty() && !m_desc.scopeKey.isEmpty() && m_cfg.value(m_desc.scopeKey).toString().isEmpty();
}

QString RestIssueProvider::listPath() const {
  return inSelfScope() ? m_desc.selfListPathTemplate : m_desc.listPathTemplate;
}

QString RestIssueProvider::resolvedBaseUrl() const {
  QString base = expand(m_desc.baseUrlTemplate);
  if(base.isEmpty()) {
    base = m_desc.baseUrlFallback;
  }
  while(base.endsWith('/')) {
    base.chop(1);
  }
  return base;
}

QNetworkRequest RestIssueProvider::buildRequest(const QString& url) const {
  QNetworkRequest req{QUrl(url)};
  // Qt would follow a redirect to another host and carry the credentials
  // with it; keep every authenticated call on the origin it was aimed at.
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
  req.setRawHeader("User-Agent", "tabless-sync");
  for(const auto& h : authHeaders(m_desc, m_cfg)) {
    req.setRawHeader(h.first, h.second);
  }
  return req;
}

QList<QPair<QByteArray, QByteArray>> authHeaders(const ProviderDescriptor& desc, const QVariantMap& cfg) {
  QList<QPair<QByteArray, QByteArray>> out;
  for(const auto& h : desc.auth.extraHeaders) {
    out.append({h.first, h.second});
  }
  const QByteArray token = cfg.value(desc.tokenKey).toString().toUtf8();
  // A token obtained via browser OAuth is a bearer token regardless of the
  // provider's default PAT header (e.g. GitLab uses PRIVATE-TOKEN for PATs but
  // Authorization: Bearer for OAuth access tokens).
  if(cfg.value(QStringLiteral("authMode")).toString() == QStringLiteral("oauth")) {
    out.append({QByteArrayLiteral("Authorization"), QByteArrayLiteral("Bearer ") + token});
    return out;
  }
  switch(desc.auth.kind) {
    case AuthKind::HeaderToken:
      out.append({desc.auth.headerName, desc.auth.tokenPrefix + token});
      break;
    case AuthKind::CustomHeader:
      out.append({desc.auth.headerName, token});
      break;
  }
  return out;
}

void RestIssueProvider::testConnection() {
  if(!isConfigured()) {
    emit connectionTested(false, m_desc.displayName + QStringLiteral(" is not fully configured"));
    return;
  }
  const QString url = resolvedBaseUrl() + expand(listPath());
  QNetworkReply* reply = m_nam->get(buildRequest(url));
  connect(reply, &QNetworkReply::finished, this, [this, reply]() {
    reply->deleteLater();
    const bool ok = reply->error() == QNetworkReply::NoError;
    emit connectionTested(ok, ok ? QString() : describeReplyError(reply));
  });
}

QDateTime RestIssueProvider::throttledUntil() const {
  return m_forgeRetryAt > QDateTime::currentDateTime() ? m_forgeRetryAt : QDateTime{};
}

qint64 RestIssueProvider::recordServerDelay(QNetworkReply* reply) {
  const auto status = replyHttpStatus(reply);
  const auto now = QDateTime::currentDateTime();
  auto requested = heap::net::retryAfterHeaderSecs(reply->rawHeader("Retry-After"), now);
  const bool quota = status == 403 && reply->rawHeader("X-RateLimit-Remaining") == "0";
  if(quota) {
    const auto reset = reply->rawHeader("X-RateLimit-Reset").toLongLong();
    if(reset > now.toSecsSinceEpoch()) {
      requested = std::max(requested, reset - now.toSecsSinceEpoch());
    }
  }
  if(status == 429 || quota || (status >= 400 && requested > 0)) {
    // The limit applies to this connection, including /issues probes and
    // full sync. Another API response must not shorten a previous wait.
    const auto until = now.addSecs(heap::net::retryDelaySecs(1, requested));
    if(!m_forgeRetryAt.isValid() || until > m_forgeRetryAt) {
      m_forgeRetryAt = until;
    }
  }
  return requested;
}

void RestIssueProvider::pullTasks() {
  if(!isConfigured()) {
    emit pullFailed(0, m_desc.displayName + QStringLiteral(" is not fully configured"));
    return;
  }
  if(m_pull.active) {
    // The auto-sync timer and the Sync-now button can both land while a walk is
    // in flight. Starting a second one would interleave two page sequences into
    // one accumulator and emit twice.
    return;
  }
  if(throttledUntil().isValid()) {
    setLastRetryAfterSecs(static_cast<int>(QDateTime::currentDateTime().secsTo(m_forgeRetryAt)));
    emit pullFailed(429, describeHttpError(429, {}, {}));
    return;
  }
  m_pull = Pull{};
  m_pull.active = true;
  m_pull.base = resolvedBaseUrl();
  m_pull.url = QUrl(m_pull.base + expand(listPath()));
  // Which endpoint this pull went to decides whether the issue numbers coming
  // back are unique on their own. Captured now, not when a reply lands, so a
  // repo configured mid-flight cannot mislabel the answer.
  m_pull.crossProject = inSelfScope();
  m_pull.offset = m_desc.paging.firstOffset;
  fetchPage();
}

void RestIssueProvider::lookUpIssues(const QStringList& externalIds) {
  QStringList ids;
  QSet<QString> seen;
  for(const auto& id : externalIds) {
    if(id.toULongLong() > 0 && QString::number(id.toULongLong()) == id && !seen.contains(id)) {
      seen.insert(id);
      ids.append(id);
    }
  }
  if(!canLookUpIssues() || ids.isEmpty()) {
    emit issuesLookedUp({}, {});
    return;
  }
  lookUpRedmine(ids, 0, {}, {});
}

void RestIssueProvider::lookUpRedmine(const QStringList& ids, int start, const QVector<ExternalTask>& found, const QStringList& missing) {
  // The assigned/open list omits closed and reassigned issues. Ask for
  // those keys without either filter. A failed batch proves nothing.
  constexpr int batchSize = 50;
  const auto batch = ids.mid(start, batchSize);
  const auto path = QStringLiteral("/issues.json?status_id=*&limit=100&issue_id=") + batch.join(QChar(','));
  forgeRequest(path,
               "GET",
               {},
               heap::net::features::sync(id()),
               [this, ids, batch, start, found, missing](const QJsonValue& value, const QString& error) {
                 if(retired()) {
                   return;
                 }
                 const auto root = value.toObject();
                 const auto issues = root.value(QStringLiteral("issues")).toArray();
                 auto nextFound = found;
                 auto nextMissing = missing;
                 auto unseen = batch;
                 bool complete = error.isEmpty() && root.value(QStringLiteral("issues")).isArray() &&
                                 root.value(QStringLiteral("total_count")).toInt(-1) == issues.size();
                 if(complete) {
                   const auto parsed =
                       parseWithFieldMap(QJsonDocument(root).toJson(QJsonDocument::Compact), m_desc.fields, id(), resolvedBaseUrl());
                   complete = parsed.size() == issues.size();
                   for(const auto& task : parsed) {
                     if(!unseen.removeOne(task.externalId) || task.status.isEmpty()) {
                       complete = false;
                       break;
                     }
                     nextFound.append(task);
                   }
                 }
                 if(!complete) {
                   emit issuesLookedUp(found, missing);
                   emit pullFailed(0, error.isEmpty() ? QStringLiteral("unexpected list response") : error);
                   return;
                 }
                 nextMissing += unseen;
                 const auto next = start + static_cast<int>(batch.size());
                 if(next < ids.size() && next < 500) {
                   lookUpRedmine(ids, next, nextFound, nextMissing);
                   return;
                 }
                 // Unchecked cards remain eligible for the following pull.
                 emit issuesLookedUp(nextFound, nextMissing);
                 if(next < ids.size()) {
                   emit pullFailed(0, QStringLiteral("lookup batch limit reached"));
                 }
               });
}

void RestIssueProvider::fetchPage() {
  auto request = buildRequest(m_pull.url.toString());
  if(canProbeChanges()) {
    limitReadTimeout(request, m_nam);
  }
  QNetworkReply* reply = m_nam->get(request);
  connect(reply, &QNetworkReply::finished, this, [this, reply, config = m_configGeneration]() {
    reply->deleteLater();
    if(config != m_configGeneration || retired()) {
      return;
    }
    if(reply->error() != QNetworkReply::NoError) {
      const int status = readStatus(reply);
      // 429 is the server asking for a pause, and 5xx is it having a bad
      // moment. Both are worth waiting out; everything else (401, 404, a bad
      // query) will fail again identically, so retrying only delays the toast.
      const bool worthRetrying = status == 429 || (status >= 500 && status < 600);
      // readError() consumes the body, so read the header first.
      const QByteArray after = reply->rawHeader("Retry-After");
      const int asked = retryAfterMs(after, QDateTime::currentDateTime());
      // Retried inside the pull only when the server said when, and soon: a
      // failure without a Retry-After waits for the next sync, which backs off
      // by the shared rule (5 min, doubling, up to a day — net/Backoff.h).
      // Until 2026-10-21 a 5xx was re-asked after 1, 2, 4 s on every sync.
      const bool serverSaidSoon = !after.trimmed().isEmpty() && asked <= m_desc.retry.maxDelayMs;
      if(worthRetrying && serverSaidSoon && m_pull.attempt < m_desc.retry.maxRetries) {
        const int waitMs = qBound(0, asked, m_desc.retry.maxDelayMs);
        ++m_pull.attempt;
        QTimer::singleShot(waitMs, this, [this, config]() {
          if(m_pull.active && config == m_configGeneration && !retired()) {
            fetchPage();
          }
        });
        return;
      }
      recordServerDelay(reply);
      const QString error = readError(reply, status);
      if(m_pull.review) {
        // A review list that fails costs only its own items: the issues and
        // the other lists still land, and the pull says it was partial.
        if(m_pull.reviewError.isEmpty()) {
          m_pull.reviewError = error;
        }
        if(throttledUntil().isValid()) {
          m_pull.reviewQueue.clear();
        }
        nextReview();
        return;
      }
      if(m_pull.page > 0) {
        // Pages already in hand are real issues; throwing them away because the
        // tail failed would be a worse answer than a short one. Report the
        // truncation separately so it is not silent.
        finishPull(error);
        return;
      }
      m_pull.active = false;
      setLastPullComplete(false);
      setLastRetryAfterSecs(retryAfterMs(reply->rawHeader("Retry-After"), QDateTime::currentDateTime()) / 1000);
      emit pullFailed(status, error);
      return;
    }
    m_pull.attempt = 0;
    onPage(reply->readAll(), reply->rawHeader("Link"));
  });
}

void RestIssueProvider::onPage(const QByteArray& body, const QByteArray& linkHeader) {
  // A login page returned as 200, a partial search, or an unexpected
  // envelope does not mean all the user's previous tickets disappeared.
  const auto page = QJsonDocument::fromJson(body);
  const auto envelope = m_pull.review && id() == QLatin1String("github") ? QStringLiteral("items") : m_desc.fields.arrayPointer;
  const bool valid = envelope.isEmpty() ? page.isArray() : valueAtPath(page.object(), envelope).isArray();
  if(!valid) {
    const auto error = QStringLiteral("unexpected list response");
    if(m_pull.review) {
      m_pull.reviewError = error;
      nextReview();
    } else if(m_pull.page > 0) {
      finishPull(error);
    } else {
      m_pull.active = false;
      setLastPullComplete(false);
      emit pullFailed(0, error);
    }
    return;
  }
  if(m_pull.review) {
    QVector<ExternalTask> items = m_desc.reviewParser(body, m_pull.base);
    const int count = static_cast<int>(items.size());
    for(ExternalTask& t : items) {
      t.crossProject = m_pull.crossProject;
      t.details.insert(QStringLiteral("roles"), QJsonArray{m_pull.reviewRole});
    }
    m_pull.reviewTasks += items;
    ++m_pull.reviewPage;
    const QUrl next = nextPageUrl(body, linkHeader, count);
    if(page.object().value(QStringLiteral("incomplete_results")).toBool() ||
       page.object().value(QStringLiteral("total_count")).toInt() > 1000) {
      m_pull.reviewError = QStringLiteral("incomplete review search");
    }
    if(next.isValid() && !next.isEmpty() && m_pull.reviewPage < qMax(1, m_desc.paging.maxPages)) {
      m_pull.url = next;
      fetchPage();
    } else {
      if(!next.isEmpty()) {
        m_pull.reviewError = QStringLiteral("review page limit reached");
      }
      nextReview();
    }
    return;
  }
  QVector<ExternalTask> tasks =
      m_desc.parser ? m_desc.parser(body, m_pull.base) : parseWithFieldMap(body, m_desc.fields, m_desc.id, m_pull.base);
  const int count = static_cast<int>(envelope.isEmpty() ? page.array().size() : valueAtPath(page.object(), envelope).toArray().size());
  if(m_pull.crossProject) {
    for(ExternalTask& t : tasks) {
      t.crossProject = true;
    }
  }
  m_pull.tasks += tasks;
  ++m_pull.page;

  if(m_pull.page >= qMax(1, m_desc.paging.maxPages)) {
    // The cap is not an error — it is the promise that one sync is bounded —
    // but a walk that hits it did leave issues behind, so say so.
    finishPull(m_pull.page > 1 || m_desc.paging.style != PageStyle::None
                   ? QStringLiteral("stopped at the %1-page limit").arg(m_desc.paging.maxPages)
                   : QString());
    return;
  }
  const QUrl next = nextPageUrl(body, linkHeader, count);
  if(!next.isValid() || next.isEmpty()) {
    finishPull(QString());
    return;
  }
  m_pull.url = next;
  fetchPage();
}

QUrl RestIssueProvider::nextPageUrl(const QByteArray& body, const QByteArray& linkHeader, int lastCount) {
  switch(m_desc.paging.style) {
    case PageStyle::None:
      return {};
    case PageStyle::LinkHeader: {
      const QString next = nextLinkFromHeader(linkHeader);
      if(next.isEmpty()) {
        return {};
      }
      const QUrl url(next);
      // The link is server-supplied. Following it to another host would carry
      // the token there, which is exactly what SameOriginRedirectPolicy is set
      // to prevent on redirects.
      if(!url.isValid() || url.authority() != m_pull.url.authority() || url.scheme() != m_pull.url.scheme()) {
        return {};
      }
      return url;
    }
    case PageStyle::BodyNext: {
      const QJsonObject root = QJsonDocument::fromJson(body).object();
      const QString leaf = fieldStr(root, m_desc.paging.bodyPath);
      if(leaf.isEmpty()) {
        return {};
      }
      if(m_desc.paging.cursorParam.isEmpty()) {
        const QUrl url(leaf);
        if(!url.isValid() || url.authority() != m_pull.url.authority() || url.scheme() != m_pull.url.scheme()) {
          return {};
        }
        return url;
      }
      return withQueryParam(m_pull.url, m_desc.paging.cursorParam, leaf);
    }
    case PageStyle::Offset: {
      // A page shorter than the size we asked for is the last one. An endpoint
      // that ignores the parameter therefore stops after one page rather than
      // looping on the same content.
      const int size = m_desc.paging.pageSize;
      if(size <= 0 || lastCount <= 0 || m_desc.paging.offsetParam.isEmpty()) {
        return {};
      }
      const auto root = QJsonDocument::fromJson(body).object();
      const auto total = root.value(QStringLiteral("total_count")).toInt(-1);
      const auto last = root.value(QStringLiteral("last_page"));
      const bool exhausted = total >= 0 ? m_pull.offset + lastCount >= total : lastCount < size;
      if(last.isBool() ? last.toBool() : exhausted) {
        return {};
      }
      const int step = m_desc.paging.offsetStep > 0 ? m_desc.paging.offsetStep : lastCount;
      m_pull.offset += step;
      return withQueryParam(m_pull.url, m_desc.paging.offsetParam, QString::number(m_pull.offset));
    }
  }
  return {};
}

QStringList RestIssueProvider::reviewRoles() const {
  if(m_desc.reviewLists.isEmpty() || m_desc.reviewParser == nullptr) {
    return {};
  }
  if(!m_desc.reviewEnabledKey.isEmpty() && m_cfg.value(m_desc.reviewEnabledKey).toString() != QLatin1String("true")) {
    return {};
  }
  if(m_desc.reviewRolesKey.isEmpty() || !m_cfg.contains(m_desc.reviewRolesKey)) {
    return m_desc.reviewRolesDefault;
  }
  QStringList roles;
  for(const QString& r : m_cfg.value(m_desc.reviewRolesKey).toString().split(QChar(','), Qt::SkipEmptyParts)) {
    const auto role = r.trimmed().toLower();
    if(!roles.contains(role) && std::any_of(m_desc.reviewLists.cbegin(), m_desc.reviewLists.cend(), [&role](const ReviewList& list) {
         return list.role == role;
       })) {
      roles.append(role);
    }
  }
  return roles;
}

void RestIssueProvider::startReviews(const QStringList& roles) {
  m_pull.review = true;
  const bool needsLogin = std::any_of(m_desc.reviewLists.cbegin(), m_desc.reviewLists.cend(), [&roles](const ReviewList& l) {
    return l.needsLogin && roles.contains(l.role);
  });
  if(!needsLogin) {
    queueReviews(roles, QString());
    nextReview();
    return;
  }
  withSelfLogin([this, roles](const QString& me, int, const QString& error) {
    if(!m_pull.active) {
      return;
    }
    if(me.isEmpty() && m_pull.reviewError.isEmpty()) {
      m_pull.reviewError = error.isEmpty() ? QStringLiteral("could not tell who is signed in") : error;
    }
    queueReviews(roles, me);
    nextReview();
  });
}

void RestIssueProvider::queueReviews(const QStringList& roles, const QString& me) {
  // Open ones of any age, plus the ones merged or closed lately, so a card
  // follows its merge request to Done; older closed ones are left alone.
  const QDateTime since = QDateTime::currentDateTimeUtc().addDays(-qMax(1, m_desc.reviewRecentDays));
  QVariantMap extra;
  extra.insert(QStringLiteral("since"), since.toString(Qt::ISODate));
  extra.insert(QStringLiteral("sinceDate"), since.date().toString(Qt::ISODate));
  extra.insert(QStringLiteral("me"), me);
  const bool self = inSelfScope();
  QStringList seen;
  for(const ReviewList& l : m_desc.reviewLists) {
    if(!roles.contains(l.role) || (l.needsLogin && me.isEmpty())) {
      continue;
    }
    const QString path = self ? l.selfPath : l.path;
    if(path.isEmpty()) {
      continue;
    }
    const QString url = m_pull.base + expand(path, extra);
    if(!seen.contains(url)) {
      seen.append(url);
      m_pull.reviewQueue.append({url, l.previousReview ? QStringLiteral("reviewed") : l.role});
    }
  }
}

void RestIssueProvider::nextReview() {
  if(!m_pull.active) {
    return;
  }
  if(m_pull.reviewQueue.isEmpty()) {
    finishAll();
    return;
  }
  const auto [url, role] = m_pull.reviewQueue.takeFirst();
  m_pull.url = QUrl(url);
  m_pull.reviewRole = role;
  m_pull.reviewPage = 0;
  m_pull.attempt = 0;
  fetchPage();
}

void RestIssueProvider::finishAll() {
  QVector<ExternalTask> tasks = m_pull.tasks;
  // Preserve all matching roles on one card. The search response alone
  // cannot say whether @me was asked for a review or already gave one.
  QHash<QString, qsizetype> have;
  for(ExternalTask t : std::as_const(m_pull.reviewTasks)) {
    const QString key = t.url.isEmpty() ? t.project + QChar('\n') + t.externalId : t.url;
    const auto at = have.constFind(key);
    if(at != have.cend()) {
      auto& previous = tasks[*at];
      auto roles = previous.details.value(QStringLiteral("roles")).toArray();
      const auto role = t.details.value(QStringLiteral("roles")).toArray().at(0);
      if(!roles.contains(role)) {
        roles.append(role);
      }
      if(t.updatedAt.isValid() && (!previous.updatedAt.isValid() || t.updatedAt > previous.updatedAt)) {
        previous = std::move(t);
      }
      previous.details.insert(QStringLiteral("roles"), roles);
      continue;
    }
    have.insert(key, tasks.size());
    tasks.append(std::move(t));
  }
  // Only notify on CI for work I own. GitHub's @me lists require no
  // extra user lookup, so a missing login must not imply ownership.
  for(const auto index : std::as_const(have)) {
    auto& t = tasks[index];
    const auto roles = t.details.value(QStringLiteral("roles")).toArray();
    bool mine = roles.contains(QStringLiteral("author")) || roles.contains(QStringLiteral("assignee"));
    if(!m_selfLogin.isEmpty()) {
      mine = t.author.compare(m_selfLogin, Qt::CaseInsensitive) == 0;
      for(const QString& a : t.assignee.split(QChar(','), Qt::SkipEmptyParts)) {
        mine = mine || a.trimmed().compare(m_selfLogin, Qt::CaseInsensitive) == 0;
      }
    }
    t.details.insert(QStringLiteral("mine"), mine);
  }
  // The open ones' CI first (APP-318): a request each, one at a time, for at
  // most a page of them; a closed or merged one keeps what it had.
  // Off for this tracker ("ciFacts": false, the problems strip's "switch
  // off" or Settings): no CI request at all.
  const bool ciOn = m_cfg.value(QStringLiteral("ciFacts")).toString() != QLatin1String("false");
  if(ciOn && !m_desc.ciStyle.isEmpty() && m_pull.ciQueue.isEmpty() && m_pull.ciTasks.isEmpty()) {
    // Mine first: past the cap a request keeps no CI at all, and mine are
    // the ones whose dots the owner reads (the same requests, reordered).
    QVector<int> queue;
    for(const bool mineOnly : {true, false}) {
      for(int i = 0; i < tasks.size() && queue.size() < 30; ++i) {
        const QJsonObject d = tasks.at(i).details;
        const QString kind = d.value(QStringLiteral("kind")).toString();
        const QString state = d.value(QStringLiteral("state")).toString();
        const bool mine = d.value(QStringLiteral("mine")).toBool(true);
        if((kind == QLatin1String("mr") || kind == QLatin1String("pr")) &&
           (state == QLatin1String("open") || state == QLatin1String("opened")) && mine == mineOnly) {
          queue.append(i);
        }
      }
    }
    if(!queue.isEmpty()) {
      m_pull.ciTasks = tasks;
      m_pull.ciQueue = queue;
      nextCi();
      return;
    }
  }
  emitAll(tasks);
}

void RestIssueProvider::emitAll(const QVector<ExternalTask>& tasks) {
  ++m_reviewGeneration;
  const bool complete = m_pull.issuesTruncated.isEmpty() && m_pull.reviewError.isEmpty();
  const auto previous = std::exchange(m_liveReviews, {});
  QSet<QString> active;
  for(auto& poll : m_reviewPolls) {
    poll.queued = false;
  }
  for(const auto& task : tasks) {
    const auto kind = task.details.value(QStringLiteral("kind")).toString();
    if(kind == QLatin1String("mr") || kind == QLatin1String("pr")) {
      active.insert(task.url);
      if(task.url == m_priorityReview &&
         (task.details.contains(QStringLiteral("pipeline")) || task.details.value(QStringLiteral("state")) != QLatin1String("opened"))) {
        rememberReviewCi(task, false);
      }
    }
  }
  if(complete) {
    m_reviewPolls.removeIf([&](const QHash<QString, ReviewPoll>::iterator& it) {
      return !active.contains(it.key());
    });
    if(id() == QLatin1String("gitlab")) {
      m_openByRole.clear();
      for(const auto& role : reviewRoles()) {
        m_openByRole.insert(role, QHash<QString, QDateTime>{});
      }
      for(const auto& task : std::as_const(m_pull.reviewTasks)) {
        if(task.details.value("state") == QLatin1String("opened") && !task.url.isEmpty()) {
          const auto role = task.details.value("roles").toArray().at(0).toString();
          auto& known = m_openByRole[role];
          if(!known.contains(task.url) || task.updatedAt > known.value(task.url)) {
            known.insert(task.url, task.updatedAt);
          }
        }
      }
      m_roleFailures = 0;
      m_roleRetryAt = {};
    }
  }
  if(id() == QLatin1String("gitlab") && m_cfg.value(QStringLiteral("ciFacts")).toString() != QLatin1String("false")) {
    QHash<QString, const ExternalTask*> eligible;
    for(const auto& task : tasks) {
      if(task.details.value(QStringLiteral("kind")) == QLatin1String("mr") &&
         task.details.value(QStringLiteral("state")) == QLatin1String("opened") &&
         (task.details.value(QStringLiteral("mine")).toBool(true) || watchingCi(task.url)) && !task.project.isEmpty() &&
         !task.url.isEmpty()) {
        eligible.insert(task.url, &task);
      }
    }
    // Keep the rotation between full pulls. A failed page says nothing
    // about the open requests it used to contain.
    for(const auto& prior : previous) {
      if(const auto* updated = eligible.take(prior.url)) {
        m_liveReviews.append(*updated);
      } else if(!complete && !active.contains(prior.url) && (prior.details.value("mine").toBool(true) || watchingCi(prior.url))) {
        m_liveReviews.append(prior);
      }
    }
    for(const auto& task : tasks) {
      if(eligible.remove(task.url)) {
        m_liveReviews.append(task);
      }
    }
    for(const auto& task : std::as_const(m_liveReviews)) {
      m_reviewPolls[task.url].queued = true;
    }
  }
  const QString truncated = m_pull.issuesTruncated;
  const QString reviewError = m_pull.reviewError;
  const int pages = m_pull.page;
  m_pull = Pull{};
  setLastPullComplete(complete);
  emit tasksFetched(tasks);
  if(!m_desc.ciStyle.isEmpty()) {
    emit reviewPollingChanged();
  }
  if(!truncated.isEmpty()) {
    emit pullFailed(0, QStringLiteral("%1: only %2 page(s) — %3").arg(m_desc.displayName).arg(pages).arg(truncated));
  } else if(!reviewError.isEmpty()) {
    emit pullFailed(0, QStringLiteral("%1: merge requests — %2").arg(m_desc.displayName, reviewError));
  }
}

static void setCiDetails(QJsonObject& d,
                         const QString& state,
                         const QString& url,
                         const QString& ref,
                         const QString& at,
                         const QString& sha,
                         const QString& head) {
  // "" is "no pipeline": the parser's own empty value is kept as it was.
  for(const QString& key : {QStringLiteral("pipelineAt"),
                            QStringLiteral("pipelineUrl"),
                            QStringLiteral("ciRef"),
                            QStringLiteral("ciSha"),
                            QStringLiteral("ciAttempt")}) {
    d.remove(key);
  }
  d.insert(QStringLiteral("pipeline"), state);
  if(!url.isEmpty()) {
    d.insert(QStringLiteral("pipelineUrl"), url);
  }
  if(!ref.isEmpty()) {
    d.insert(QStringLiteral("ciRef"), ref);
  }
  if(!at.isEmpty()) {
    d.insert(QStringLiteral("pipelineAt"), at);
  }
  // The head commit the run is for: what tells a new run from the same one
  // for CI notifications, from either a pull or the git watcher.
  if(!sha.isEmpty()) {
    d.insert(QStringLiteral("ciSha"), sha);
  }
  // The request's head the result speaks for (dogfood 2026-10-21): a card
  // whose head moved on since shows its CI as not known, never as this.
  if(head.isEmpty()) {
    d.remove(QStringLiteral("ciHead"));
  } else {
    d.insert(QStringLiteral("ciHead"), head);
  }
}

bool RestIssueProvider::canProbeChanges() const {
  return id() == QLatin1String("gitlab") || id() == QLatin1String("github");
}

void RestIssueProvider::probeChanges(int withinMinutes) {
  if(throttledUntil().isValid()) {
    emit changesProbed(false, 429, static_cast<int>(QDateTime::currentDateTime().secsTo(m_forgeRetryAt)), {}, QStringLiteral("paused"));
    return;
  }
  if(!canProbeChanges()) {
    IntegrationProvider::probeChanges(withinMinutes);
    return;
  }
  // Keep the URL stable across ticks so a self-hosted forge can return
  // 304. Reuse the timestamp too: a failed pull must not swallow a change.
  QUrl url(resolvedBaseUrl() + expand(listPath()));
  QUrlQuery query(url);
  query.removeAllQueryItems(QStringLiteral("per_page"));
  query.addQueryItem(QStringLiteral("per_page"), QStringLiteral("1"));
  if(id() == QLatin1String("gitlab")) {
    query.addQueryItem(QStringLiteral("order_by"), QStringLiteral("updated_at"));
    query.addQueryItem(QStringLiteral("sort"), QStringLiteral("desc"));
  } else {
    query.addQueryItem(QStringLiteral("sort"), QStringLiteral("updated"));
    query.addQueryItem(QStringLiteral("direction"), QStringLiteral("desc"));
  }
  url.setQuery(query);
  QNetworkRequest req = buildRequest(url.toString(QUrl::FullyEncoded));
  limitReadTimeout(req, m_nam);
  if(!m_probeETag.isEmpty()) {
    req.setRawHeader("If-None-Match", m_probeETag);
  }
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply, config = m_configGeneration]() {
    reply->deleteLater();
    if(config != m_configGeneration || retired()) {
      return;
    }
    const int status = readStatus(reply);
    if(status != 304) {
      if(reply->error() != QNetworkReply::NoError) {
        const auto retry = recordServerDelay(reply);
        emit changesProbed(false, status, static_cast<int>(retry), {}, readError(reply, status));
        return;
      }
      const auto doc = QJsonDocument::fromJson(reply->readAll());
      const auto issues = doc.array();
      const QDateTime newest =
          issues.isEmpty() ? QDateTime() : parseTrackerTimestamp(issues.first().toObject().value(QStringLiteral("updated_at")));
      if(!doc.isArray() || (!issues.isEmpty() && !newest.isValid())) {
        emit changesProbed(false, status, 0, {}, QStringLiteral("Invalid issue list"));
        return;
      }
      m_probeETag = reply->rawHeader("ETag");
      m_probeNewest = newest;
    }
    emit changesProbed(true, status, 0, m_probeNewest, {});
  });
}

QString RestIssueProvider::repositoryPath(const QString& project) const {
  if(id() == QLatin1String("gitlab")) {
    return QStringLiteral("/api/v4/projects/") + QString::fromLatin1(QUrl::toPercentEncoding(project));
  }
  return QStringLiteral("/repos/") + project;
}

QString RestIssueProvider::reviewPath(const ExternalTask& review) const {
  const bool lab = id() == QLatin1String("gitlab");
  const auto number = review.externalId.startsWith(QChar('!')) ? review.externalId.mid(1) : review.externalId;
  return repositoryPath(review.project) + (lab ? QStringLiteral("/merge_requests/") : QStringLiteral("/pulls/")) + number;
}

bool RestIssueProvider::matchesReview(const ExternalTask& review) const {
  const bool lab = id() == QLatin1String("gitlab");
  const auto kind = review.details.value(QStringLiteral("kind")).toString();
  if(retired() || !isConfigured() || review.providerId != id() ||
     (lab ? kind != QLatin1String("mr") : (id() != QLatin1String("github") || kind != QLatin1String("pr")))) {
    return false;
  }
  const auto number = lab && review.externalId.startsWith(QChar('!')) ? review.externalId.mid(1) : review.externalId;
  const auto parts = review.project.split(QChar('/'));
  if(number.toULongLong() == 0 || QString::number(number.toULongLong()) != number || parts.size() < 2 || (!lab && parts.size() != 2) ||
     std::any_of(parts.cbegin(), parts.cend(), [](const QString& segment) {
       static const QRegularExpression slug(QStringLiteral("^[a-zA-Z0-9._-]+$"));
       return segment == QLatin1String(".") || segment == QLatin1String("..") || !slug.match(segment).hasMatch();
     })) {
    return false;
  }
  const auto base = resolvedBaseUrl();
  const auto web = !lab && base == QLatin1String("https://api.github.com") ? QStringLiteral("https://github.com") : base;
  const auto expected =
      web + QChar('/') + review.project + (lab ? QStringLiteral("/-/merge_requests/") : QStringLiteral("/pull/")) + number;
  return QUrl(review.url).adjusted(QUrl::StripTrailingSlash) == QUrl(expected);
}

void RestIssueProvider::forgeRequest(
    const QString& path, const QByteArray& verb, const QJsonObject& body, const QString& feature, const JsonResult& done) {
  forgePage(path, verb, body, feature, [done](const QJsonValue& value, const QString& error, const QNetworkReply*) {
    done(value, error);
  });
}

namespace {

bool forgeRead(const QString& path, const QByteArray& verb, const QJsonObject& body) {
  return verb == QByteArrayLiteral("GET") || (verb == QByteArrayLiteral("POST") && path == QLatin1String("/graphql") &&
                                              body.value(QStringLiteral("query")).toString().startsWith(QLatin1String("query(")));
}

// Qt considers PUT idempotent and can replay a buffered request if the
// connection drops before the reply. A thread might already have changed
// again. Once the payload has left us, only a fresh read may confirm it.
class SingleUseUpload final : public QIODevice {
 public:
  explicit SingleUseUpload(QByteArray data) : m_data(std::move(data)) {
    open(ReadOnly | Unbuffered);
  }

  bool isSequential() const override {
    return true;
  }

  bool reset() override {
    return m_position == 0;
  }

  qint64 bytesAvailable() const override {
    return m_data.size() - m_position + QIODevice::bytesAvailable();
  }

 private:
  qint64 readData(char* target, qint64 maxSize) override {
    if(maxSize == 0) {
      return 0;
    }
    // A sequential device returning 0 would tell Qt to wait for more data.
    if(m_position >= m_data.size()) {
      return -1;
    }
    const auto count = qMin<qint64>(maxSize, m_data.size() - m_position);
    std::copy_n(m_data.constData() + m_position, count, target);
    m_position += count;
    return count;
  }

  qint64 writeData(const char*, qint64) override {
    return -1;
  }

  QByteArray m_data;
  qint64 m_position = 0;
};

// setReadBufferSize only throttles Qt. Enforce the budget on the actual
// decoded bytes, including chunked replies and a final unread tail.
struct LimitedDownload {
  static constexpr qint64 chunkSize = 64LL * 1024;

  explicit LimitedDownload(qint64 maximum) : limit(maximum) {
  }

  qint64 limit;
  QByteArray data;
  bool exceeded = false;

  void consume(QNetworkReply* reply) {
    if(exceeded || !reply->isOpen()) {
      return;
    }
    const auto declared = reply->header(QNetworkRequest::ContentLengthHeader).toLongLong();
    while(declared > limit || reply->bytesAvailable() > 0) {
      const auto remaining = limit - data.size();
      if(declared > limit || reply->bytesAvailable() > remaining) {
        exceeded = true;
        data.clear();
        // abort() can emit finished() synchronously.
        if(reply->isRunning()) {
          reply->abort();
        }
        return;
      }
      const auto chunk = reply->read(qMin<qint64>(chunkSize, remaining));
      if(chunk.isEmpty()) {
        return;
      }
      data.append(chunk);
    }
  }
};

}  // namespace

void RestIssueProvider::forgePage(
    const QString& path, const QByteArray& verb, const QJsonObject& body, const QString& feature, const PageResult& done) {
  const bool read = forgeRead(path, verb, body);
  forgeBytes(path, verb, body, feature, 0, [done, read](const QByteArray& raw, const QString& error, const QNetworkReply* reply) {
    if(!error.isEmpty()) {
      done({}, error, reply);
      return;
    }
    if(raw.isEmpty() && !read) {
      done(QJsonObject{}, {}, reply);
      return;
    }
    const auto doc = QJsonDocument::fromJson(raw);
    if(!doc.isArray() && !doc.isObject()) {
      done({}, read ? QStringLiteral("ci.invalid") : QStringLiteral("ci.unconfirmed"), reply);
      return;
    }
    done(doc.isArray() ? QJsonValue(doc.array()) : QJsonValue(doc.object()), {}, reply);
  });
}

void RestIssueProvider::forgeBytes(const QString& path,
                                   const QByteArray& verb,
                                   const QJsonObject& body,
                                   const QString& feature,
                                   qint64 maxBytes,
                                   const BytesResult& done) {
  auto& gate = heap::net::FeatureGate::instance();
  if(retired() || !isConfigured() || !path.startsWith(QChar('/')) || gate.isPaused(heap::net::features::sync(id())) ||
     m_forgeRetryAt > QDateTime::currentDateTime() || !gate.allow(feature)) {
    done({}, QStringLiteral("paused"), nullptr);
    return;
  }
  QNetworkRequest req = buildRequest(resolvedBaseUrl() + path);
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  const bool read = forgeRead(path, verb, body);
  if(read && canProbeChanges()) {
    limitReadTimeout(req, m_nam);
  }
  if(read && verb == QByteArrayLiteral("POST")) {
    req.setAttribute(readOnlyQueryAttribute, true);
  }
  QNetworkReply* reply = nullptr;
  if(verb == QByteArrayLiteral("GET")) {
    reply = m_nam->get(req);
  } else if(verb == QByteArrayLiteral("PUT")) {
    auto* payload = new SingleUseUpload(QJsonDocument(body).toJson(QJsonDocument::Compact));
    req.setAttribute(QNetworkRequest::DoNotBufferUploadDataAttribute, true);
    req.setHeader(QNetworkRequest::ContentLengthHeader, payload->bytesAvailable());
    reply = m_nam->sendCustomRequest(req, verb, payload);
    payload->setParent(reply);
  } else {
    reply = m_nam->sendCustomRequest(req, verb, QJsonDocument(body).toJson(QJsonDocument::Compact));
  }
  const auto limited = maxBytes > 0 ? std::make_shared<LimitedDownload>(maxBytes) : nullptr;
  connect(reply, &QNetworkReply::finished, this, [this, reply, feature, done, limited, read, config = m_configGeneration]() {
    reply->deleteLater();
    if(read && canProbeChanges() && (retired() || config != m_configGeneration)) {
      // No cross-account pagination, rate limits or health reports.
      QString reason = QStringLiteral("inbox.changed");
      if(feature == heap::net::features::mrThreads()) {
        reason = QStringLiteral("review.changed");
      } else if(feature == heap::net::features::ci(id())) {
        reason = QStringLiteral("ci.changed");
      }
      done({}, reason, nullptr);
      return;
    }
    // LimitedDownload deliberately calls abort() on an oversized diff.
    // Only the server's own status can tell us about its health here.
    const bool localAbort = limited && limited->exceeded;
    const int http = read && !localAbort ? readStatus(reply) : replyHttpStatus(reply);
    if(!localAbort || http > 0) {
      const auto retryAfter = recordServerDelay(reply);
      const bool quota = http == 403 && reply->rawHeader("X-RateLimit-Remaining") == "0";
      heap::net::FeatureGate::instance().report(feature, quota ? 429 : http, reply->url().host(), retryAfter);
    }
    if(limited) {
      limited->consume(reply);
      if(limited->exceeded) {
        done({}, QStringLiteral("review.fileLimit"), reply);
        return;
      }
    }
    if(retired() || reply->error() != QNetworkReply::NoError || http < 200 || http >= 300) {
      if(!read && (http < 400 || http == 408 || http >= 500)) {
        done({}, QStringLiteral("ci.unconfirmed"), reply);
        return;
      }
      // No response body (possibly code) in a raw diff error.
      const auto error = limited ? describeHttpError(http, {}, reply->errorString()) : readError(reply, http);
      done({}, error.isEmpty() ? QStringLiteral("ci.invalid") : error, reply);
      return;
    }
    done(limited ? limited->data : reply->readAll(), {}, reply);
  });
  if(limited) {
    reply->setReadBufferSize(LimitedDownload::chunkSize);
    const auto consume = [reply, limited] {
      limited->consume(reply);
    };
    connect(reply, &QNetworkReply::metaDataChanged, this, consume);
    connect(reply, &QIODevice::readyRead, this, consume);
    consume();
  }
}

namespace {

// Only an exact subject on this forge can be addressed. Never send a token
// to an URL supplied by a response or to a URL read from the local queue.
struct GithubSubject {
  QString repo;
  QString api;
  QString type;
};

GithubSubject githubSubject(const QString& base, const QString& subject, const QString& repo) {
  const auto web = base == QLatin1String("https://api.github.com") ? QStringLiteral("https://github.com") : base;
  static const QRegularExpression path(QStringLiteral("^/([^/]+/[^/]+)/(pull|issues)/([1-9][0-9]*)$"));
  if(!subject.startsWith(web, Qt::CaseInsensitive)) {
    return {};
  }
  const auto parts = path.match(subject.mid(web.size()));
  const auto project = parts.captured(1);
  if(!parts.hasMatch() || !tickets::validProject(project, false) || (!repo.isEmpty() && repo.compare(project, Qt::CaseInsensitive) != 0)) {
    return {};
  }
  const bool pull = parts.captured(2) == QLatin1String("pull");
  return {project,
          base + QStringLiteral("/repos/") + project + (pull ? QStringLiteral("/pulls/") : QStringLiteral("/issues/")) + parts.captured(3),
          pull ? QStringLiteral("PullRequest") : QStringLiteral("Issue")};
}

QJsonObject notificationPreview(const GithubSubject& target, const QJsonObject& thread) {
  const auto id = tickets::text(thread, "id");
  const auto updated = tickets::text(thread, "updated_at");
  const auto subject = thread.value(QStringLiteral("subject")).toObject();
  const auto repo = thread.value(QStringLiteral("repository")).toObject();
  if(target.api.isEmpty() || tickets::text(subject, "type") != target.type ||
     tickets::text(subject, "url").compare(target.api, Qt::CaseInsensitive) != 0 ||
     tickets::text(repo, "full_name").compare(target.repo, Qt::CaseInsensitive) != 0 ||
     !QDateTime::fromString(updated, Qt::ISODate).isValid() || !thread.value(QStringLiteral("unread")).isBool() || id.toULongLong() == 0 ||
     QString::number(id.toULongLong()) != id) {
    return {};
  }
  return {{QStringLiteral("thread"), id},
          {QStringLiteral("updated"), updated},
          {QStringLiteral("latest"), tickets::text(subject, "latest_comment_url")},
          {QStringLiteral("title"), tickets::text(subject, "title")}};
}
}  // namespace

void RestIssueProvider::githubNotification(const QString& subject, const Current& stillCurrent, const JsonResult& done, int page) {
  const auto target = githubSubject(resolvedBaseUrl(), subject, m_cfg.value(QStringLiteral("repo")).toString().trimmed());
  if(id() != QLatin1String("github") || target.api.isEmpty() || !stillCurrent || !stillCurrent() || page < 1) {
    done({}, QStringLiteral("inbox.changed"));
    return;
  }
  const auto path = QStringLiteral("/repos/%1/notifications?all=false&per_page=50&page=%2").arg(target.repo).arg(page);
  forgeRequest(path,
               "GET",
               {},
               heap::net::features::sync(id()),
               [this, target, subject, page, stillCurrent, done](const QJsonValue& value, const QString& error) {
                 if(!error.isEmpty() || !stillCurrent() || !value.isArray()) {
                   done({}, error.isEmpty() ? QStringLiteral("inbox.changed") : error);
                   return;
                 }
                 const auto threads = value.toArray();
                 for(const auto& row : threads) {
                   const auto item = row.toObject();
                   const auto preview = notificationPreview(target, item);
                   if(!preview.isEmpty() && item.value(QStringLiteral("unread")).toBool()) {
                     done(preview, {});
                     return;
                   }
                 }
                 if(threads.size() < 50 || page >= 10) {
                   done({}, threads.size() < 50 ? QStringLiteral("inbox.noMatch") : QStringLiteral("inbox.partial"));
                   return;
                 }
                 githubNotification(subject, stillCurrent, done, page + 1);
               });
}

void RestIssueProvider::readGithubNotification(const QString& subject,
                                               const QJsonObject& preview,
                                               const Current& stillCurrent,
                                               const JsonResult& done) {
  const auto target = githubSubject(resolvedBaseUrl(), subject, m_cfg.value(QStringLiteral("repo")).toString().trimmed());
  const auto thread = tickets::text(preview, "thread");
  const auto allowed = [this, stillCurrent] {
    return !retired() && m_cfg.value(QStringLiteral("writeReadState")).toBool() && stillCurrent && stillCurrent();
  };
  if(id() != QLatin1String("github") || target.api.isEmpty() || thread.toULongLong() == 0 ||
     QString::number(thread.toULongLong()) != thread || !allowed()) {
    done({}, QStringLiteral("inbox.changed"));
    return;
  }
  const auto path = QStringLiteral("/notifications/threads/") + thread;
  const auto read = heap::net::features::sync(id());
  forgeRequest(path, "GET", {}, read, [this, path, read, target, preview, allowed, done](const QJsonValue& value, const QString& error) {
    if(!error.isEmpty() || !allowed() || notificationPreview(target, value.toObject()) != preview) {
      done({}, error.isEmpty() ? QStringLiteral("inbox.changed") : error);
      return;
    }
    if(!value.toObject().value(QStringLiteral("unread")).toBool()) {
      done(preview, {});
      return;
    }
    // Exactly one PATCH. A lost response is verified by reading this same
    // revision, never by repeating the write or by marking the repo read.
    forgeRequest(path,
                 "PATCH",
                 {},
                 heap::net::features::edit(id()),
                 [this, path, read, target, preview, allowed, done](const QJsonValue&, const QString& failure) {
                   if(!allowed() || (!failure.isEmpty() && failure != QLatin1String("ci.unconfirmed"))) {
                     done({}, failure.isEmpty() ? QStringLiteral("inbox.unknown") : failure);
                     return;
                   }
                   forgeRequest(path, "GET", {}, read, [target, preview, allowed, done](const QJsonValue& after, const QString& reason) {
                     if(!reason.isEmpty() || !allowed() || notificationPreview(target, after.toObject()) != preview ||
                        after.toObject().value(QStringLiteral("unread")).toBool(true)) {
                       done({}, QStringLiteral("inbox.unknown"));
                       return;
                     }
                     done(preview, {});
                   });
                 });
  });
}

void RestIssueProvider::sentryEvent(const QString& groupId, const QString& projectId, const JsonResult& done) {
  const auto org = m_cfg.value(QStringLiteral("org")).toString().trimmed();
  static const QRegularExpression numeric(QStringLiteral("^[1-9][0-9]*$"));
  static const QRegularExpression slug(QStringLiteral("^[a-zA-Z0-9_-]+$"));
  if(id() != QLatin1String("sentry") || !numeric.match(groupId).hasMatch() || !numeric.match(projectId).hasMatch() ||
     !slug.match(org).hasMatch()) {
    done({}, QStringLiteral("sentry.mismatch"));
    return;
  }
  const auto path = QStringLiteral("/api/0/organizations/%1/issues/%2/events/latest/").arg(org, groupId);
  forgeRequest(path, "GET", {}, heap::net::features::sync(id()), [done, groupId, projectId](const QJsonValue& value, const QString& error) {
    if(!error.isEmpty()) {
      done({}, error == QLatin1String("ci.invalid") ? QStringLiteral("sentry.mismatch") : error);
      return;
    }
    const auto event = value.toObject();
    const auto eventId = tickets::text(event, "eventID");
    static const QRegularExpression uuid(QStringLiteral("^[0-9a-fA-F]{32}$"));
    if(tickets::text(event, "groupID") != groupId || tickets::text(event, "projectID") != projectId || !uuid.match(eventId).hasMatch()) {
      done({}, QStringLiteral("sentry.mismatch"));
      return;
    }
    QString release = tickets::text(event.value(QStringLiteral("release")).toObject(), "version");
    QString environment;
    const auto tags = event.value(QStringLiteral("tags")).toArray();
    for(const auto& tag : tags) {
      const auto item = tag.toObject();
      if(tickets::text(item, "key") == QLatin1String("environment")) {
        environment = tickets::text(item, "value");
      } else if(release.isEmpty() && tickets::text(item, "key") == QLatin1String("release")) {
        release = tickets::text(item, "value");
      }
    }
    QJsonArray frames;
    QString type;
    const auto entries = event.value(QStringLiteral("entries")).toArray();
    for(const auto& entry : entries) {
      if(tickets::text(entry.toObject(), "type") != QLatin1String("exception")) {
        continue;
      }
      const auto errors = entry.toObject().value(QStringLiteral("data")).toObject().value(QStringLiteral("values")).toArray();
      if(errors.isEmpty()) {
        continue;
      }
      const auto cause = errors.last().toObject();
      type = tickets::text(cause, "type").simplified().left(160);
      const auto stack = cause.value(QStringLiteral("stacktrace")).toObject().value(QStringLiteral("frames")).toArray();
      for(auto i = stack.size(); i > 0 && frames.size() < 12; --i) {
        const auto frame = stack.at(i - 1).toObject();
        if(!frame.value(QStringLiteral("inApp")).toBool()) {
          continue;
        }
        const auto file = tickets::text(frame, "filename")
                              .section(QChar('?'), 0, 0)
                              .section(QChar('#'), 0, 0)
                              .replace(QChar('\\'), QChar('/'))
                              .section(QChar('/'), -1);
        if(file.isEmpty()) {
          continue;
        }
        const auto line = frame.value(QStringLiteral("lineNo")).toInt();
        const auto place = file.simplified().left(200) + (line > 0 ? QChar(':') + QString::number(line) : QString());
        frames.append(place + QStringLiteral("  ") + tickets::text(frame, "function").simplified().left(160));
      }
      break;
    }
    done(QJsonObject{{QStringLiteral("eventId"), eventId},
                     {QStringLiteral("seen"), tickets::text(event, "dateCreated")},
                     {QStringLiteral("release"), release.simplified().left(200)},
                     {QStringLiteral("environment"), environment.simplified().left(100)},
                     {QStringLiteral("type"), type},
                     {QStringLiteral("frames"), frames}},
         {});
  });
}

bool RestIssueProvider::watchingCi(const QString& url) const {
  return !url.isEmpty() && url == m_priorityReview && QDateTime::currentDateTime() < m_priorityUntil;
}

QVariantMap RestIssueProvider::reviewPolling(const QString& url, const QString& head) const {
  const auto poll = m_reviewPolls.value(url);
  const bool sameHead = poll.head == head;
  const auto retryAt = throttledUntil();
  return {{QStringLiteral("queued"), poll.queued},
          {QStringLiteral("queueSize"), m_liveReviews.size()},
          {QStringLiteral("checked"), sameHead ? poll.checked : QDateTime{}},
          {QStringLiteral("intervalSecs"), sameHead ? poll.intervalSecs : -1},
          {QStringLiteral("elapsedMs"), poll.elapsedMs},
          {QStringLiteral("error"), poll.error},
          {QStringLiteral("retryAt"), retryAt}};
}

void RestIssueProvider::recordReviewPoll(const QString& url, const ExternalTask& task, const QString& error, qint64 elapsedMs) {
  if(url.isEmpty()) {
    return;
  }
  auto& poll = m_reviewPolls[url];
  poll.elapsedMs = elapsedMs;
  poll.error = error;
  if(error.isEmpty()) {
    const auto now = QDateTime::currentDateTime();
    const auto head = task.details.value(QStringLiteral("headSha")).toString();
    poll.intervalSecs = poll.checked.isValid() && poll.head == head && poll.checked <= now ? poll.checked.secsTo(now) : -1;
    poll.checked = now;
    poll.head = head;
  }
}

void RestIssueProvider::stopWatchingCi() {
  if(!m_priorityReview.isEmpty()) {
    // Review requests outside the user's own work only joined this queue
    // for the temporary watch. Their slot ends with it.
    m_liveReviews.removeIf([this](const ExternalTask& task) {
      if(task.url != m_priorityReview || task.details.value(QStringLiteral("mine")).toBool(true)) {
        return false;
      }
      m_reviewPolls[task.url].queued = false;
      return true;
    });
  }
  m_priorityReview.clear();
  m_priorityUntil = {};
  m_priorityRun.clear();
}

static QString runStamp(const ExternalTask& review) {
  return review.details.value(QStringLiteral("ciRef")).toString() + QChar('/') +
         review.details.value(QStringLiteral("pipelineAt")).toString() + QChar('/') +
         review.details.value(QStringLiteral("pipeline")).toString();
}

void RestIssueProvider::rememberReviewCi(const ExternalTask& review, bool watch) {
  if(id() != QLatin1String("gitlab")) {
    return;
  }
  if(watch && m_priorityReview != review.url) {
    stopWatchingCi();
  }
  const auto found = std::find_if(m_liveReviews.begin(), m_liveReviews.end(), [&review](const ExternalTask& t) {
    return t.url == review.url;
  });
  const bool open = review.details.value(QStringLiteral("state")) == QLatin1String("opened");
  if(found != m_liveReviews.end()) {
    if(open) {
      *found = review;
    } else {
      m_liveReviews.erase(found);
      m_reviewPolls[review.url].queued = false;
    }
  } else if(open && watch) {
    m_liveReviews.append(review);
    m_reviewPolls[review.url].queued = true;
  }
  if(open && watch) {
    m_priorityReview = review.url;
    m_priorityRun = runStamp(review);
    m_priorityUntil = QDateTime::currentDateTime().addSecs(30LL * 60);
  } else if(m_priorityReview == review.url && (!open || (m_priorityRun != runStamp(review) &&
                                                         review.details.value(QStringLiteral("pipeline")) != QLatin1String("running")))) {
    stopWatchingCi();
  }
}

void RestIssueProvider::noteReviewMetadata(const ExternalTask& review) {
  // The files view or a confirmed verdict just learned something a
  // concurrent poll started before. Keep its old CI attached to its SHA.
  ++m_reviewGeneration;
  for(auto& task : m_liveReviews) {
    if(task.url == review.url && task.project == review.project && task.externalId == review.externalId) {
      task.details = review.details;
      break;
    }
  }
}

void RestIssueProvider::refreshReviewCi(const ExternalTask& review, bool watch, const CiResult& done) {
  if(!matchesReview(review) || m_cfg.value(QStringLiteral("ciFacts")).toString() == QLatin1String("false")) {
    done({}, QStringLiteral("ci.changed"));
    return;
  }
  if(m_pull.active || m_explicitRead) {
    done({}, QStringLiteral("ci.busy"));
    return;
  }
  const auto generation = ++m_reviewGeneration;
  m_explicitRead = true;
  QElapsedTimer elapsed;
  elapsed.start();
  readReviewCi(review,
               [this, watch, done, generation, elapsed, url = review.url, config = m_configGeneration](const ExternalTask& result,
                                                                                                       const QString& error) {
                 if(config != m_configGeneration) {
                   done({}, QStringLiteral("ci.changed"));
                   return;
                 }
                 m_explicitRead = false;
                 if(m_pull.active || generation != m_reviewGeneration || retired()) {
                   done({}, QStringLiteral("ci.changed"));
                   return;
                 }
                 recordReviewPoll(url, result, error, elapsed.elapsed());
                 if(error.isEmpty()) {
                   rememberReviewCi(result, watch);
                 }
                 emit reviewPollingChanged();
                 done(result, error);
               });
}

// GitLab's /issues doesn't change when someone requests my review. Use
// one row of one enabled role every fourth successful, unchanged issue
// probe, including while the window is hidden and before the first MR.
void RestIssueProvider::probeReviewList() {
  if(m_openByRole.isEmpty() || m_roleInFlight || m_roleRetryAt > QDateTime::currentDateTime() || ++m_roleTurn % 4 != 0) {
    return;
  }
  const auto roles = reviewRoles();
  if(roles.isEmpty()) {
    return;
  }
  const auto& role = roles.at(static_cast<qsizetype>((m_roleTurn / 4 - 1) % static_cast<quint64>(roles.size())));
  for(const auto& list : std::as_const(m_desc.reviewLists)) {
    if(list.role != role || (list.needsLogin && m_selfLogin.isEmpty())) {
      continue;
    }
    QUrl path(expand(inSelfScope() ? list.selfPath : list.path, {{"me", m_selfLogin}}));
    QUrlQuery query(path);
    if(query.queryItemValue("state") != "opened") {
      continue;
    }
    query.removeAllQueryItems("per_page");
    query.addQueryItem("per_page", "1");
    query.addQueryItem("order_by", "updated_at");
    query.addQueryItem("sort", "desc");
    path.setQuery(query);
    m_roleInFlight = true;
    forgePage(path.toString(QUrl::FullyEncoded),
              "GET",
              {},
              heap::net::features::live(id()),
              [this, role, generation = m_reviewGeneration, config = m_configGeneration](
                  const QJsonValue& value, const QString& error, const QNetworkReply* reply) {
                if(config != m_configGeneration) {
                  return;
                }
                m_roleInFlight = false;
                if(retired() || generation != m_reviewGeneration || m_pull.active) {
                  return;
                }
                const auto rows = value.toArray();
                const auto row = rows.isEmpty() ? QJsonObject{} : rows.first().toObject();
                const auto url = row.value("web_url").toString();
                const auto updated = parseTrackerTimestamp(row.value("updated_at"));
                if(!error.isEmpty() || !value.isArray() || (!rows.isEmpty() && url.isEmpty())) {
                  m_roleRetryAt = QDateTime::currentDateTime().addSecs(heap::net::retryDelaySecs(++m_roleFailures));
                  return;
                }
                m_roleFailures = 0;
                m_roleRetryAt = {};
                const auto known = m_openByRole.value(role);
                bool hasCount = false;
                const auto count = reply ? reply->rawHeader("X-Total").toLongLong(&hasCount) : 0;
                if((hasCount && count >= 0 && count != known.size()) ||
                   (rows.isEmpty() ? !known.isEmpty() : (!known.contains(url) || known.value(url) != updated))) {
                  emit reviewListChanged();
                }
              });
    break;
  }
}

void RestIssueProvider::probeReview() {
  if(!retired() && !m_pull.active && !throttledUntil().isValid()) {
    probeReviewList();
  }
  if(m_pull.active || m_reviewInFlight || m_explicitRead || m_liveReviews.isEmpty() || m_forgeRetryAt > QDateTime::currentDateTime() ||
     heap::net::FeatureGate::instance().peek(heap::net::features::ci(id())) == heap::net::Decision::Paused) {
    return;
  }
  if(!m_priorityReview.isEmpty() && !watchingCi(m_priorityReview)) {
    stopWatchingCi();
    emit reviewPollingChanged();
  }
  QStringList urls;
  QList<bool> running;
  for(const auto& task : std::as_const(m_liveReviews)) {
    urls.append(task.url);
    running.append(task.details.value(QStringLiteral("pipeline")) == QLatin1String("running"));
  }
  const int index = heap::ci::reviewSlot(urls, running, m_priorityReview, ++m_reviewTurn);
  if(index < 0) {
    return;
  }
  const auto selected = m_liveReviews.begin() + index;
  std::rotate(selected, selected + 1, m_liveReviews.end());
  const auto generation = m_reviewGeneration;
  const auto before = m_liveReviews.last();
  m_reviewInFlight = true;
  QElapsedTimer elapsed;
  elapsed.start();
  readReviewCi(before, [this, before, generation, elapsed, config = m_configGeneration](const ExternalTask& task, const QString& error) {
    if(config != m_configGeneration) {
      return;
    }
    m_reviewInFlight = false;
    if(m_pull.active || generation != m_reviewGeneration || retired()) {
      return;
    }
    recordReviewPoll(before.url, task, error, elapsed.elapsed());
    if(error.isEmpty()) {
      rememberReviewCi(task, false);
      if(task.details != before.details) {
        emit reviewCiUpdated(task);
      }
    }
    emit reviewPollingChanged();
  });
}

void RestIssueProvider::nextCi() {
  if(!m_pull.active) {
    return;
  }
  if(m_pull.ciQueue.isEmpty() || m_forgeRetryAt > QDateTime::currentDateTime() ||
     heap::net::FeatureGate::instance().peek(heap::net::features::ci(id())) == heap::net::Decision::Paused) {
    const QVector<ExternalTask> tasks = m_pull.ciTasks;
    emitAll(tasks);
    return;
  }
  const int i = m_pull.ciQueue.takeFirst();
  const ExternalTask& t = m_pull.ciTasks.at(i);
  if(t.project.isEmpty()) {
    nextCi();
    return;
  }
  QElapsedTimer elapsed;
  elapsed.start();
  readReviewCi(t, [this, i, elapsed, config = m_configGeneration](const ExternalTask& task, const QString& error) {
    if(!m_pull.active || config != m_configGeneration || retired()) {
      return;
    }
    recordReviewPoll(m_pull.ciTasks.at(i).url, task, error, elapsed.elapsed());
    if(error.isEmpty()) {
      m_pull.ciTasks[i] = task;
    }
    nextCi();
  });
}

// Check refresh, the failed-jobs panel and retry must see the same complete
// attempt. Follow page numbers only, never a URL from a response header.
void RestIssueProvider::ciJobsPage(const QString& project,
                                   const QString& ref,
                                   const JsonResult& done,
                                   const std::shared_ptr<JobPages>& previous) {
  const bool lab = id() == QLatin1String("gitlab");
  static const QRegularExpression commit(QStringLiteral("^[a-fA-F0-9]{1,64}$"));
  const bool projectNumber = lab && project.toULongLong() > 0 && QString::number(project.toULongLong()) == project;
  if((!projectNumber && !tickets::validProject(project, lab)) ||
     (lab ? (ref.toULongLong() == 0 || QString::number(ref.toULongLong()) != ref) : !commit.match(ref).hasMatch())) {
    done({}, QStringLiteral("ci.invalid"));
    return;
  }
  auto pages = previous ? previous : std::make_shared<JobPages>();
  auto path = repositoryPath(project) + (lab ? QStringLiteral("/pipelines/") + ref + QStringLiteral("/jobs?per_page=100")
                                             : QStringLiteral("/commits/") + ref + QStringLiteral("/check-runs?per_page=100"));
  if(pages->page > 1) {
    path += QStringLiteral("&page=") + QString::number(pages->page);
  }
  forgePage(path,
            "GET",
            {},
            heap::net::features::ci(id()),
            [this, pages, project, ref, lab, done](const QJsonValue& value, const QString& error, const QNetworkReply* reply) {
              const auto obj = value.toObject();
              const auto data = lab ? value : obj.value(QStringLiteral("check_runs"));
              if(!error.isEmpty() || !data.isArray() || !reply) {
                done({}, error.isEmpty() ? QStringLiteral("ci.invalid") : error);
                return;
              }
              const auto count = lab ? reply->rawHeader("X-Total") : QByteArray();
              bool validTotal = false;
              const auto labTotal = count.toInt(&validTotal);
              const auto reported = validTotal ? labTotal : -1;
              const int total = lab ? reported : obj.value(QStringLiteral("total_count")).toInt(-1);
              if(lab && !count.isEmpty() && (!validTotal || labTotal < 0)) {
                done({}, QStringLiteral("ci.invalid"));
                return;
              }
              const auto jobs = data.toArray();
              if((total >= 0 && pages->total >= 0 && pages->total != total) || total > 10000 || jobs.size() > 100) {
                done({}, QStringLiteral("ci.invalid"));
                return;
              }
              if(total >= 0) {
                pages->total = total;
              }
              for(const auto& item : jobs) {
                const auto row = item.toObject();
                const auto job = tickets::text(row, "id");
                const auto run =
                    lab ? tickets::text(row.value(QStringLiteral("pipeline")).toObject(), "id") : tickets::text(row, "head_sha");
                if(job.toULongLong() == 0 || QString::number(job.toULongLong()) != job || pages->ids.contains(job) ||
                   tickets::text(row, "status").isEmpty() || (!run.isEmpty() && run != ref)) {
                  done({}, QStringLiteral("ci.changed"));
                  return;
                }
                pages->ids.insert(job);
                // Keep only the display and identity fields. GitHub check text can
                // be large, and GitLab returns full user and project records.
                QJsonObject kept;
                for(const char* key :
                    {"id", "name", "status", "conclusion", "stage", "duration", "started_at", "completed_at", "web_url", "html_url"}) {
                  kept.insert(QLatin1String(key), row.value(QLatin1String(key)));
                }
                if(lab) {
                  kept.insert(QStringLiteral("pipeline"), QJsonObject{{QStringLiteral("id"), run}});
                  kept.insert(QStringLiteral("environment"), QJsonObject{{QStringLiteral("name"), heap::ci::jobEnvironment(row)}});
                } else {
                  kept.insert(QStringLiteral("app"),
                              QJsonObject{{QStringLiteral("slug"), tickets::text(row.value(QStringLiteral("app")).toObject(), "slug")}});
                  kept.insert(QStringLiteral("output"),
                              QJsonObject{{QStringLiteral("summary"),
                                           tickets::text(row.value(QStringLiteral("output")).toObject(), "summary").left(2000)}});
                }
                pages->rows.append(kept);
              }
              const auto next = reply->rawHeader("X-Next-Page");
              const bool more = !nextLinkFromHeader(reply->rawHeader("Link")).isEmpty() || !next.isEmpty() ||
                                (pages->total >= 0 ? pages->rows.size() < pages->total : jobs.size() == 100);
              if((!next.isEmpty() && next.toInt() != pages->page + 1) || (pages->total >= 0 && pages->rows.size() > pages->total) ||
                 (more && (jobs.isEmpty() || pages->page >= 100 || pages->total == pages->rows.size()))) {
                done({}, QStringLiteral("ci.invalid"));
                return;
              }
              if(more) {
                ++pages->page;
                ciJobsPage(project, ref, done, pages);
                return;
              }
              done(pages->rows, {});
            });
}

void RestIssueProvider::readReviewCi(ExternalTask task, const CiResult& done) {
  const auto feature = heap::net::features::ci(id());
  const bool lab = id() == QLatin1String("gitlab");
  forgeRequest(
      reviewPath(task), "GET", {}, feature, [this, task, lab, feature, done](const QJsonValue& value, const QString& error) mutable {
        const auto mr = value.toObject();
        if(!error.isEmpty() || mr.isEmpty()) {
          done({}, error.isEmpty() ? QStringLiteral("ci.invalid") : error);
          return;
        }
        const auto head = lab ? mr.value(QStringLiteral("sha")).toString()
                              : mr.value(QStringLiteral("head")).toObject().value(QStringLiteral("sha")).toString();
        const auto state = mr.value(QStringLiteral("state")).toString();
        if(!state.isEmpty()) {
          task.details.insert(QStringLiteral("state"), state);
        }
        if(!head.isEmpty()) {
          task.details.insert(QStringLiteral("headSha"), head);
        }
        if(lab) {
          const auto p = heap::ci::gitlabPipeline(mr);
          if(head.isEmpty() && p.state.isEmpty() && state.isEmpty()) {
            done({}, QStringLiteral("ci.invalid"));
            return;
          }
          setCiDetails(task.details, p.state, p.url, p.id, p.at, p.sha, p.head);
          done(task, {});
          return;
        }
        if(head.isEmpty()) {
          done({}, QStringLiteral("ci.invalid"));
          return;
        }
        // Search items omit the branch names and pending reviewers. Use
        // the PR already read for this run, including an explicit empty list.
        const auto branch = mr.value(QStringLiteral("head")).toObject().value(QStringLiteral("ref")).toString();
        if(!branch.isEmpty()) {
          task.details.insert(QStringLiteral("sourceBranch"), branch);
        }
        const auto reviewers = mr.value(QStringLiteral("requested_reviewers"));
        if(reviewers.isArray()) {
          QJsonArray logins;
          for(const auto& item : reviewers.toArray()) {
            const auto login = item.toObject().value(QStringLiteral("login")).toString();
            if(!login.isEmpty()) {
              logins.append(login);
            }
          }
          task.details.insert(QStringLiteral("reviewers"), logins);
        }
        const auto base = repositoryPath(task.project) + QStringLiteral("/commits/") + head;
        ciJobsPage(task.project, head, [this, task, base, feature, head, done](const QJsonValue& result, const QString& err) {
          const auto runs = result.toArray();
          if(!err.isEmpty() || !result.isArray()) {
            done({}, err.isEmpty() ? QStringLiteral("ci.invalid") : err);
            return;
          }
          const auto complete = [task, head, runs, done](const QString& pipeline, const QString& error) {
            if(!error.isEmpty()) {
              done({}, error);
              return;
            }
            auto updated = task;
            setCiDetails(updated.details, pipeline, task.url + QStringLiteral("/checks"), head, {}, head, head);
            updated.details.insert(QStringLiteral("ciAttempt"), heap::ci::githubAttempt(runs));
            done(updated, {});
          };
          // A failed check is conclusive only after every page has been
          // validated. No commit status can override it, even on a mixed run.
          const auto checks = heap::ci::githubState(runs, {});
          if(checks == QLatin1String("failed")) {
            complete(checks, {});
            return;
          }
          forgeRequest(
              base + QStringLiteral("/status"), "GET", {}, feature, [runs, checks, complete](const QJsonValue& result, const QString& err) {
                const auto status = result.toObject();
                const auto combined = status.value(QStringLiteral("statuses")).toArray().isEmpty()
                                          ? QString()
                                          : status.value(QStringLiteral("state")).toString();
                const auto state = combined.isEmpty() ? checks : heap::ci::githubState(runs, combined);
                if(state != QLatin1String("failed") && (!err.isEmpty() || !status.value(QStringLiteral("statuses")).isArray())) {
                  complete({}, err.isEmpty() ? QStringLiteral("ci.invalid") : err);
                  return;
                }
                complete(state, {});
              });
        });
      });
}

void RestIssueProvider::retryCiJob(const ExternalTask& review, const QVariantMap& job, const Current& stillCurrent, const CiResult& done) {
  const auto jobId = job.value(QStringLiteral("id")).toString();
  const auto head = review.details.value(QStringLiteral("headSha")).toString();
  const auto ref = review.details.value(QStringLiteral("ciRef")).toString();
  const auto name = job.value(QStringLiteral("name")).toString();
  const auto feature = heap::net::features::ci(id());
  const bool lab = id() == QLatin1String("gitlab");
  if(!matchesReview(review) || !m_cfg.value(QStringLiteral("writeCi")).toBool() || !stillCurrent || !stillCurrent() || head.isEmpty() ||
     ref.isEmpty() || name.isEmpty() || jobId.toULongLong() == 0 || QString::number(jobId.toULongLong()) != jobId ||
     !job.value(QStringLiteral("hasLog")).toBool() || !job.value(QStringLiteral("retryable"), true).toBool() ||
     review.details.value(QStringLiteral("pipeline")) != QLatin1String("failed") ||
     review.details.value(QStringLiteral("ciHead")) != head) {
    done({}, QStringLiteral("ci.changed"));
    return;
  }
  refreshReviewCi(
      review,
      false,
      [this, review, job, jobId, head, ref, name, feature, lab, stillCurrent, done](const ExternalTask& fresh, const QString& error) {
        if(!error.isEmpty()) {
          done({}, error);
          return;
        }
        const auto state = fresh.details.value(QStringLiteral("state")).toString();
        if(!stillCurrent() || (state != QLatin1String("opened") && state != QLatin1String("open")) || runStamp(fresh) != runStamp(review) ||
           fresh.details.value(QStringLiteral("headSha")) != head || fresh.details.value(QStringLiteral("ciHead")) != head ||
           fresh.details.value(QStringLiteral("ciAttempt")) != review.details.value(QStringLiteral("ciAttempt"))) {
          done(fresh, QStringLiteral("ci.changed"));
          return;
        }
        const auto generation = m_reviewGeneration;
        const auto path = repositoryPath(review.project);
        const auto verifyJob = [this, fresh, job, jobId, head, ref, name, feature, lab, generation, path, stillCurrent, done](
                                   const QJsonValue& value, const QString& error) {
          if(!error.isEmpty()) {
            done({}, error);
            return;
          }
          bool verified = false;
          if(lab) {
            for(const auto& item : value.toArray()) {
              const auto j = item.toObject();
              if(j.value(QStringLiteral("id")).toVariant().toString() == jobId && j.value(QStringLiteral("name")) == name &&
                 j.value(QStringLiteral("status")) == QLatin1String("failed") &&
                 j.value(QStringLiteral("stage")).toString() == job.value(QStringLiteral("stage")).toString() &&
                 heap::ci::jobEnvironment(j) == job.value(QStringLiteral("environment")).toString() &&
                 j.value(QStringLiteral("pipeline")).toObject().value(QStringLiteral("id")).toVariant().toString() == ref) {
                verified = true;
                break;
              }
            }
          } else {
            const auto j = value.toObject();
            const auto checkUrl = QUrl(j.value(QStringLiteral("check_run_url")).toString());
            const auto expected = QUrl(resolvedBaseUrl() + path + QStringLiteral("/check-runs/") + jobId);
            verified = checkUrl == expected && job.value(QStringLiteral("stage")).toString() == QLatin1String("github-actions") &&
                       j.value(QStringLiteral("id")).toVariant().toString() == jobId && j.value(QStringLiteral("name")) == name &&
                       j.value(QStringLiteral("head_sha")) == head && j.value(QStringLiteral("status")) == QLatin1String("completed") &&
                       (j.value(QStringLiteral("conclusion")) == QLatin1String("failure") ||
                        j.value(QStringLiteral("conclusion")) == QLatin1String("timed_out")) &&
                       fresh.details.value(QStringLiteral("ciAttempt")).toString().split(QChar(',')).contains(jobId);
          }
          if(!verified || retired() || m_pull.active || generation != m_reviewGeneration || !stillCurrent() ||
             !m_cfg.value(QStringLiteral("writeCi")).toBool()) {
            done({}, QStringLiteral("ci.changed"));
            return;
          }
          const auto target = lab ? path + QStringLiteral("/jobs/") + jobId + QStringLiteral("/retry")
                                  : path + QStringLiteral("/actions/jobs/") + jobId + QStringLiteral("/rerun");
          // A single POST. If it loses its response, the next user action is
          // a read of the current attempt, never an automatic second POST.
          forgeRequest(
              target,
              "POST",
              {},
              feature,
              [this, fresh, lab, name, ref, jobId, generation, done](const QJsonValue& result, const QString& error) {
                if(!error.isEmpty()) {
                  done({}, error);
                  return;
                }
                auto updated = fresh;
                if(lab) {
                  const auto retry = result.toObject();
                  const auto newId = retry.value(QStringLiteral("id")).toVariant().toString();
                  if(newId.toULongLong() == 0 || newId == jobId || retry.value(QStringLiteral("name")) != name ||
                     retry.value(QStringLiteral("pipeline")).toObject().value(QStringLiteral("id")).toVariant().toString() != ref) {
                    done({}, QStringLiteral("ci.unconfirmed"));
                    return;
                  }
                  updated.details.insert(QStringLiteral("retryJobId"), newId);
                }
                // GitHub only acknowledges the request. The actual CI verdict will
                // come from the next read, never from this response.
                updated.details.insert(QStringLiteral("pipeline"), QStringLiteral("pending"));
                if(!m_pull.active && generation == m_reviewGeneration && !retired()) {
                  rememberReviewCi(updated, lab);
                }
                done(updated, {});
              });
        };
        if(lab) {
          ciJobsPage(review.project, ref, verifyJob);
        } else {
          forgeRequest(path + QStringLiteral("/actions/jobs/") + jobId, "GET", {}, feature, verifyJob);
        }
      });
}

void RestIssueProvider::getFollowing(const QString& url, const LogResult& done, int redirects) {
  const QUrl target(url, QUrl::StrictMode);
  if(!target.isValid() || target.host().isEmpty() || !target.userInfo().isEmpty() ||
     (target.scheme() != QLatin1String("https") && target.scheme() != QLatin1String("http")) || redirects > 5) {
    done(nullptr, {});
    return;
  }
  // A signed link of its own: no token goes with any redirected request.
  QNetworkRequest req = redirects == 0 ? buildRequest(url) : QNetworkRequest(target);
  req.setRawHeader("User-Agent", "tabless-sync");
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  QNetworkReply* reply = m_nam->get(req);
  auto log = std::make_shared<heap::ci::LogWindow>();
  reply->setReadBufferSize(64LL * 1024);
  connect(reply, &QIODevice::readyRead, this, [reply, log] {
    log->append(reply->readAll());
  });
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, redirects, log]() {
    reply->deleteLater();
    const QUrl to = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
    if(reply->error() != QNetworkReply::NoError || to.isEmpty()) {
      if(reply->bytesAvailable()) {
        log->append(reply->readAll());
      }
      done(reply, log->bytes());
      return;
    }
    const QUrl next = reply->url().resolved(to);
    if(reply->url().scheme() == QLatin1String("https") && next.scheme() != QLatin1String("https")) {
      done(nullptr, {});
      return;
    }
    getFollowing(next.toString(QUrl::FullyEncoded), done, redirects + 1);
  });
}

void RestIssueProvider::fetchCiJobs(const QString& externalId, const QString& project, const QString& ref) {
  if(m_desc.ciStyle.isEmpty()) {
    emit ciJobsFetched(externalId, {}, QStringLiteral("unsupported"), {});
    return;
  }
  if(!isConfigured() || project.isEmpty() || ref.isEmpty()) {
    emit ciJobsFetched(externalId, {}, QStringLiteral("no pipeline"), {});
    return;
  }
  const bool gitlab = m_desc.ciStyle == QLatin1String("gitlab");
  ciJobsPage(project, ref, [this, externalId, gitlab](const QJsonValue& data, const QString& error) {
    if(!error.isEmpty()) {
      emit ciJobsFetched(externalId, {}, error, {});
      return;
    }
    // Every job of the run, read once: the failed ones and how far it got.
    const auto rows = data.toArray();
    emit ciJobsFetched(externalId,
                       gitlab ? heap::ci::gitlabFailedJobs(rows) : heap::ci::githubFailedChecks(rows),
                       QString(),
                       gitlab ? heap::ci::gitlabJobCounts(rows) : heap::ci::githubCheckCounts(rows));
  });
}

void RestIssueProvider::fetchCiLog(const QString& externalId, const QString& project, const QString& jobId) {
  if(throttledUntil().isValid()) {
    emit ciLogFetched(externalId, jobId, QString(), describeHttpError(429, {}, {}));
    return;
  }
  if(m_desc.ciStyle.isEmpty()) {
    emit ciLogFetched(externalId, jobId, QString(), QStringLiteral("unsupported"));
    return;
  }
  if(!isConfigured() || project.isEmpty() || jobId.isEmpty()) {
    emit ciLogFetched(externalId, jobId, QString(), QStringLiteral("no job"));
    return;
  }
  const QString base = resolvedBaseUrl();
  const QString url =
      m_desc.ciStyle == QLatin1String("gitlab")
          ? base + QStringLiteral("/api/v4/projects/%1/jobs/%2/trace").arg(QString::fromLatin1(QUrl::toPercentEncoding(project)), jobId)
          : base + QStringLiteral("/repos/%1/actions/jobs/%2/logs").arg(project, jobId);
  getFollowing(url, [this, externalId, jobId](QNetworkReply* reply, const QByteArray& raw) {
    if(reply == nullptr) {
      emit ciLogFetched(externalId, jobId, QString(), QStringLiteral("Unsafe or excessive log redirect"));
      return;
    }
    const auto origin = QUrl::RemovePath | QUrl::RemoveQuery | QUrl::RemoveFragment;
    if(reply->url().adjusted(origin) == QUrl(resolvedBaseUrl()).adjusted(origin)) {
      recordServerDelay(reply);
    }
    if(reply->error() != QNetworkReply::NoError) {
      emit ciLogFetched(externalId, jobId, QString(), describeHttpError(replyHttpStatus(reply), raw.left(8192), reply->errorString()));
      return;
    }
    // Parsing the log is independent of the provider. Destroying a session
    // retires the watcher without blocking the UI on a worker thread.
    auto promise = std::make_shared<QPromise<QString>>();
    auto* watcher = new QFutureWatcher<QString>(this);
    connect(watcher, &QFutureWatcher<QString>::finished, this, [this, watcher, externalId, jobId] {
      watcher->deleteLater();
      if(!retired() && !watcher->isCanceled()) {
        emit ciLogFetched(externalId, jobId, watcher->result(), {});
      }
    });
    promise->start();
    watcher->setFuture(promise->future());
    QThreadPool::globalInstance()->start(
        [raw, promise] {
          promise->addResult(heap::ci::logTail(raw));
          promise->finish();
        },
        -1);
  });
}

void RestIssueProvider::finishPull(const QString& truncatedReason) {
  // The review lists come after the issues, whatever became of the issues.
  if(!m_pull.review) {
    const QStringList roles = reviewRoles();
    if(!roles.isEmpty() && !throttledUntil().isValid()) {
      m_pull.issuesTruncated = truncatedReason;
      startReviews(roles);
      return;
    }
  }
  const QVector<ExternalTask> tasks = m_pull.tasks;
  const int pages = m_pull.page;
  m_pull.active = false;
  m_pull.tasks.clear();
  // tasksFetched first: the issues we did get should land whatever happened to
  // the rest, and AppController's toast for the merge is the useful one.
  setLastPullComplete(truncatedReason.isEmpty());
  emit tasksFetched(tasks);
  if(!truncatedReason.isEmpty()) {
    // Status 0 deliberately: a mid-walk 401 must not send AppController into
    // its refresh-and-resync path, which would re-pull page 1 forever. The next
    // sync's first page will fail the same way and refresh then.
    emit pullFailed(0, QStringLiteral("%1: only %2 page(s) — %3").arg(m_desc.displayName).arg(pages).arg(truncatedReason));
  }
}

QString RestIssueProvider::commentsUrl(const QString& externalId, const QString& project) const {
  QVariantMap extra;
  // A GitLab merge request ("!17") keeps its notes under merge_requests/17.
  QString tmpl = m_desc.commentsPathTemplate;
  if(externalId.startsWith(QChar('!'))) {
    extra.insert(QStringLiteral("externalId"), externalId.mid(1));
    tmpl.replace(QStringLiteral("/issues/"), QStringLiteral("/merge_requests/"));
  } else {
    extra.insert(QStringLiteral("externalId"), externalId);
  }
  // The issue's own repo, which in a cross-project pull is not the configured
  // one. expand() prefers `extra` over the config, so this simply wins.
  if(!project.isEmpty() && !m_desc.scopeKey.isEmpty()) {
    extra.insert(m_desc.scopeKey, project);
  }
  return resolvedBaseUrl() + expand(tmpl, extra);
}

bool RestIssueProvider::matchesCommentTarget(const ExternalTask& task) const {
  const bool lab = id() == QLatin1String("gitlab");
  const bool tea = teaServer(id());
  if(retired() || !isConfigured() || task.providerId != id() || (!lab && !tea && id() != QLatin1String("github")) ||
     !tickets::validProject(task.project, lab)) {
    return false;
  }
  const auto kind = task.details.value(QStringLiteral("kind")).toString();
  if(kind == QLatin1String("mr") || kind == QLatin1String("pr")) {
    return matchesReview(task);
  }
  const auto base = tea ? resolvedBaseUrl() : ticketSite();
  const auto path = lab ? QStringLiteral("/-/issues/") : QStringLiteral("/issues/");
  return task.externalId.toULongLong() > 0 && QString::number(task.externalId.toULongLong()) == task.externalId &&
         QUrl(task.url).adjusted(QUrl::StripTrailingSlash) == QUrl(base + QChar('/') + task.project + path + task.externalId);
}

void RestIssueProvider::postComment(
    const QString& externalId, const QString& project, const QString& body, const TicketCurrent& current, const CommentResult& done) {
  const bool gitlab = id() == QLatin1String("gitlab");
  const auto number = gitlab && externalId.startsWith(QChar('!')) ? externalId.mid(1) : externalId;
  if((!gitlab && id() != QLatin1String("github")) || retired() || !isConfigured() || !current || !current() || number.toULongLong() == 0 ||
     QString::number(number.toULongLong()) != number || !tickets::validProject(project, gitlab) || body.trimmed().isEmpty() ||
     m_desc.commentsPathTemplate.isEmpty()) {
    done(false, QStringLiteral("unsupported"));
    return;
  }
  if(throttledUntil().isValid()) {
    done(false, describeHttpError(429, {}, {}));
    return;
  }
  QUrl url(commentsUrl(externalId, project));
  url.setQuery(QString());
  auto request = buildRequest(url.toString(QUrl::FullyEncoded));
  request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  const auto payload = QJsonDocument(QJsonObject{{QStringLiteral("body"), body}}).toJson(QJsonDocument::Compact);
  auto* reply = m_nam->post(request, payload);
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, body]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      recordServerDelay(reply);
      done(false, replyHttpStatus(reply) > 0 ? describeReplyError(reply) : QString());
      return;
    }
    const auto result = QJsonDocument::fromJson(reply->readAll()).object();
    const bool created = replyHttpStatus(reply) == 201 && result.value(QStringLiteral("id")).toInteger() > 0 &&
                         result.value(QStringLiteral("body")).toString().trimmed() == body.trimmed();
    done(created, {});
  });
}

void RestIssueProvider::fetchComments(const QString& externalId, const QString& project, int cursor, const CommentsResult& done) {
  if(throttledUntil().isValid()) {
    done({}, -1, 0, describeHttpError(429, {}, {}));
    return;
  }
  if(m_desc.commentsPathTemplate.isEmpty()) {
    done({}, -1, 0, QStringLiteral("unsupported"));
    return;
  }
  if(!isConfigured() || externalId.isEmpty() || retired() || cursor < 0 || cursor > 70000000) {
    done({}, -1, 0, QStringLiteral("not configured"));
    return;
  }
  QString url = commentsUrl(externalId, project);
  if(cursor > 0) {
    url += QStringLiteral("&page=") + QString::number(cursor);
  }
  auto req = buildRequest(url);
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, project, cursor, done]() {
    reply->deleteLater();
    if(retired() || reply->error() != QNetworkReply::NoError || replyHttpStatus(reply) != 200) {
      done({}, -1, 0, describeReplyError(reply));
      return;
    }
    const auto raw = reply->readAll();
    const bool oldestFirst = m_desc.comments.newestLast;
    const bool lab = id() == QLatin1String("gitlab");
    const auto doc = QJsonDocument::fromJson(raw);
    if((oldestFirst || lab) && !doc.isArray()) {
      done({}, -1, 0, QStringLiteral("invalid response"));
      return;
    }
    int total = -1;
    int older = 0;
    if(oldestFirst) {
      // GitHub, Gitea and Forgejo return the oldest page first. Only use the numeric page
      // from Link; never forward credentials to a server-supplied URL.
      const auto links = reply->rawHeader("Link");
      const auto count = teaServer(id()) ? reply->rawHeader("X-Total-Count").toInt() : 0;
      if(cursor == 0 && (count > 30 || !nextLinkFromHeader(links).isEmpty())) {
        static const QRegularExpression last(QStringLiteral("<([^>]+)>\\s*;\\s*rel=\"last\""));
        const auto target = last.match(QString::fromLatin1(links)).captured(1);
        const auto page =
            target.isEmpty() && count > 30 ? 1 + (count - 1) / 30 : QUrlQuery(QUrl(target)).queryItemValue(QStringLiteral("page")).toInt();
        if(page <= 1) {
          done({}, -1, 0, QStringLiteral("invalid response"));
          return;
        }
        fetchComments(externalId, project, page, done);
        return;
      }
      older = qMax(0, cursor - 1);
      total = count > 0 ? count : older * 30 + static_cast<int>(doc.array().size());
    } else if(lab) {
      const int page = qMax(1, cursor);
      if(reply->rawHeader("X-Next-Page").toInt() > page || !nextLinkFromHeader(reply->rawHeader("Link")).isEmpty()) {
        older = page + 1;
      }
    }
    QVector<ExternalComment> comments = parseCommentsWithMap(raw, m_desc.comments);
    if(oldestFirst) {
      std::reverse(comments.begin(), comments.end());
    }
    done(comments, total, older, {});
  });
}

namespace {

bool matchingIssue(const QVector<ExternalTask>& parsed, const QString& externalId, const QString& project) {
  if(parsed.size() != 1 || parsed.front().externalId != externalId || parsed.front().status.isEmpty()) {
    return false;
  }
  const ExternalTask& issue = parsed.front();
  // A numeric GitLab project id cannot be compared to the full path.
  return project.isEmpty() || issue.project.isEmpty() || (issue.providerId == QLatin1String("gitlab") && project.toLongLong() > 0) ||
         project.compare(issue.project, Qt::CaseInsensitive) == 0;
}

// The logins an issue is assigned to: every entry of `assignees`, plus the
// single `assignee` older APIs still fill in.
QStringList assigneeLogins(const QJsonObject& issue, const QString& loginKey) {
  QStringList out;
  const QJsonArray list = issue.value(QStringLiteral("assignees")).toArray();
  for(const auto& v : list) {
    const QString login = v.toObject().value(loginKey).toString();
    if(!login.isEmpty()) {
      out.append(login);
    }
  }
  const QString single = issue.value(QStringLiteral("assignee")).toObject().value(loginKey).toString();
  if(!single.isEmpty() && !out.contains(single, Qt::CaseInsensitive)) {
    out.append(single);
  }
  return out;
}

}  // namespace

void RestIssueProvider::withSelfLogin(const std::function<void(const QString&, int, const QString&)>& done) {
  if(!m_selfLogin.isEmpty()) {
    done(m_selfLogin, 200, QString());
    return;
  }
  auto request = buildRequest(resolvedBaseUrl() + m_desc.selfUserPath);
  if(canProbeChanges()) {
    limitReadTimeout(request, m_nam);
  }
  QNetworkReply* reply = m_nam->get(request);
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, config = m_configGeneration]() {
    reply->deleteLater();
    if(config != m_configGeneration || retired()) {
      return;
    }
    if(reply->error() != QNetworkReply::NoError) {
      const int status = readStatus(reply);
      done(QString(), status, readError(reply, status));
      return;
    }
    m_selfLogin = QJsonDocument::fromJson(reply->readAll()).object().value(m_desc.selfLoginKey).toString();
    done(m_selfLogin, 200, m_selfLogin.isEmpty() ? QStringLiteral("could not tell who is signed in") : QString());
  });
}

void RestIssueProvider::checkIssue(const QString& externalId, const QString& project) {
  const auto answer = [this, externalId, project](bool ok, int status, const QString& error, const QString& remote, int match) {
    emit issueChecked(externalId, project, ok, status, error, remote, match);
  };
  if(m_desc.issuePathTemplate.isEmpty()) {
    answer(false, 0, QStringLiteral("unsupported"), QString(), FilterUnknown);
    return;
  }
  // Same rules as the push: the issue's own repo, never a guess.
  const bool ownProject = !project.isEmpty() && !m_desc.scopeKey.isEmpty();
  if(inSelfScope() && !ownProject) {
    answer(false, -1, QStringLiteral("the issue's repo is unknown — sync it again first"), QString(), FilterUnknown);
    return;
  }
  if(!isConfigured() || externalId.isEmpty()) {
    answer(false, -1, QStringLiteral("not configured"), QString(), FilterUnknown);
    return;
  }
  QVariantMap extra;
  extra.insert(QStringLiteral("externalId"), externalId);
  if(ownProject) {
    extra.insert(m_desc.scopeKey, project);
  }
  const QString base = resolvedBaseUrl();
  auto req = buildRequest(base + expand(m_desc.issuePathTemplate, extra));
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply, base, project, externalId, answer]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError || replyHttpStatus(reply) != 200) {
      const int status = replyHttpStatus(reply);
      answer(false, status, describeReplyError(reply), QString(), FilterUnknown);
      return;
    }
    const QByteArray raw = reply->readAll().trimmed();
    const QByteArray list = raw.startsWith('{') ? '[' + raw + ']' : raw;
    const QVector<ExternalTask> parsed =
        m_desc.parser ? m_desc.parser(list, base) : parseWithFieldMap(list, m_desc.fields, m_desc.id, base);
    if(!matchingIssue(parsed, externalId, project)) {
      answer(false, -1, QStringLiteral("the tracker's answer did not describe the issue"), QString(), FilterUnknown);
      return;
    }
    const ExternalTask issue = parsed.first();
    if(!inSelfScope()) {
      // A repo/project filter takes every issue that lives there. The one the
      // card came from, or the one the issue answered from after a transfer,
      // has to be the configured one. A numeric GitLab id cannot be compared
      // with a path, so it is taken on trust: the issue answered from it.
      const QString configured = m_cfg.value(m_desc.scopeKey).toString();
      bool numeric = false;
      configured.toLongLong(&numeric);
      const auto differs = [&configured](const QString& where) {
        return !where.isEmpty() && where.compare(configured, Qt::CaseInsensitive) != 0;
      };
      const bool in = configured.isEmpty() || numeric || (!differs(project) && !differs(issue.project));
      answer(true, 200, QString(), issue.status, in ? FilterIn : FilterOut);
      return;
    }
    if(m_desc.selfUserPath.isEmpty() || m_desc.selfLoginKey.isEmpty()) {
      answer(true, 200, QString(), issue.status, FilterUnknown);
      return;
    }
    const QStringList assignees = assigneeLogins(QJsonDocument::fromJson(raw).object(), m_desc.selfLoginKey);
    const QString status = issue.status;
    withSelfLogin([answer, assignees, status](const QString& me, int httpStatus, const QString& error) {
      if(me.isEmpty()) {
        answer(false, httpStatus == 200 ? -1 : httpStatus, error, QString(), FilterUnknown);
        return;
      }
      answer(true, 200, QString(), status, assignees.contains(me, Qt::CaseInsensitive) ? FilterIn : FilterOut);
    });
  });
}

void RestIssueProvider::pushStatusChange(const QString& externalId, const QString& newStatus, const QString& project) {
  if(externalId.startsWith(QChar('!'))) {
    // A merge request (APP-242) is read-only: nothing goes to the tracker.
    emit taskPushed(externalId, project, false, QStringLiteral("merge requests are read-only"), QString());
    return;
  }
  if(m_desc.pushPathTemplate.isEmpty()) {
    emit taskPushed(externalId, project, false, QStringLiteral("pull-only"), QString());
    return;
  }
  // The issue's own repo, when the card knows it. A "my issues" pull has no
  // configured repo to fall back on, so without it the write has nowhere to
  // go — and answering that as success hid a move that never left (INT-2).
  const bool ownProject = !project.isEmpty() && !m_desc.scopeKey.isEmpty();
  if(inSelfScope() && !ownProject) {
    emit taskPushed(externalId, project, false, QStringLiteral("the issue's repo is unknown — sync it again first"), QString());
    return;
  }
  if(!isConfigured() || externalId.isEmpty()) {
    emit taskPushed(externalId, project, false, QStringLiteral("not configured"), QString());
    return;
  }
  const QString state = m_desc.pushMap ? m_desc.pushMap(newStatus) : newStatus;
  QVariantMap extra;
  extra.insert(QStringLiteral("externalId"), externalId);
  extra.insert(QStringLiteral("state"), state);
  // expand() prefers `extra` over the config, so the issue's own repo wins.
  if(ownProject) {
    extra.insert(m_desc.scopeKey, project);
  }
  // Same base as pull and comments: GitLab with an empty Host is gitlab.com,
  // and a bare path has no scheme to send it with (INT-7).
  const QString base = resolvedBaseUrl();
  const QString url = base + expand(m_desc.pushPathTemplate, extra);

  QNetworkRequest req = buildRequest(url);
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  QByteArray body;
  if(!m_desc.pushBodyTemplate.isEmpty()) {
    body = m_desc.pushBodyTemplate;
    body.replace("{state}", state.toUtf8());
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  }
  QNetworkReply* reply = m_nam->sendCustomRequest(req, m_desc.pushMethod.toUtf8(), body);
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, project, base, state]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError || replyHttpStatus(reply) != 200) {
      emit taskPushed(externalId, project, false, describeReplyError(reply), QString());
      return;
    }
    // The trackers with a push path answer with the updated issue. Read its
    // status the way a pull would, so the sync base is what the next pull
    // compares against (INT-3).
    QByteArray issue = reply->readAll().trimmed();
    if(issue.startsWith('{')) {
      issue = '[' + issue + ']';
    }
    const QVector<ExternalTask> parsed =
        m_desc.parser ? m_desc.parser(issue, base) : parseWithFieldMap(issue, m_desc.fields, m_desc.id, base);
    auto expected = state;
    if(state == QLatin1String("close")) {
      expected = QStringLiteral("closed");
    } else if(state == QLatin1String("reopen")) {
      expected = QStringLiteral("opened");
    }
    if(!matchingIssue(parsed, externalId, project) || parsed.first().status != expected) {
      emit taskPushed(externalId, project, false, QStringLiteral("the tracker did not confirm the requested status"), QString());
      return;
    }
    emit taskPushed(externalId, project, true, QString(), parsed.first().status);
  });
}

}  // namespace heap::integrations
