#include "integrations/CiStatus.h"
#include "integrations/ReplyError.h"
#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"
#include "net/Network.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSet>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>

#include <algorithm>

namespace heap::integrations {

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
  ++m_reviewGeneration;
  m_liveReviews.clear();
  m_probeETag.clear();
  m_probeNewest = {};
  m_cfg.clear();
  for(auto it = cfg.constBegin(); it != cfg.constEnd(); ++it) {
    m_cfg.insert(it.key(), it.value().toString().trimmed());
  }
}

bool RestIssueProvider::isConfigured() const {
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

void RestIssueProvider::fetchPage() {
  QNetworkReply* reply = m_nam->get(buildRequest(m_pull.url.toString()));
  connect(reply, &QNetworkReply::finished, this, [this, reply]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      const int status = replyHttpStatus(reply);
      // 429 is the server asking for a pause, and 5xx is it having a bad
      // moment. Both are worth waiting out; everything else (401, 404, a bad
      // query) will fail again identically, so retrying only delays the toast.
      const bool worthRetrying = status == 429 || (status >= 500 && status < 600);
      // describeReplyError() consumes the body, so read the header first.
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
        QTimer::singleShot(waitMs, this, [this]() {
          if(m_pull.active) {
            fetchPage();
          }
        });
        return;
      }
      const QString error = describeReplyError(reply);
      if(m_pull.review) {
        // A review list that fails costs only its own items: the issues and
        // the other lists still land, and the pull says it was partial.
        if(m_pull.reviewError.isEmpty()) {
          m_pull.reviewError = error;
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
      setLastRetryAfterSecs(retryAfterMs(reply->rawHeader("Retry-After"), QDateTime::currentDateTime()) / 1000);
      emit pullFailed(status, error);
      return;
    }
    m_pull.attempt = 0;
    onPage(reply->readAll(), reply->rawHeader("Link"));
  });
}

void RestIssueProvider::onPage(const QByteArray& body, const QByteArray& linkHeader) {
  if(m_pull.review) {
    QVector<ExternalTask> items = m_desc.reviewParser(body, m_pull.base);
    const int count = static_cast<int>(items.size());
    for(ExternalTask& t : items) {
      t.crossProject = m_pull.crossProject;
    }
    m_pull.reviewTasks += items;
    ++m_pull.reviewPage;
    const QUrl next = m_pull.reviewPage < qMax(1, m_desc.paging.maxPages) ? nextPageUrl(body, linkHeader, count) : QUrl();
    if(next.isValid() && !next.isEmpty()) {
      m_pull.url = next;
      fetchPage();
    } else {
      nextReview();
    }
    return;
  }
  QVector<ExternalTask> tasks =
      m_desc.parser ? m_desc.parser(body, m_pull.base) : parseWithFieldMap(body, m_desc.fields, m_desc.id, m_pull.base);
  const int count = static_cast<int>(tasks.size());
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
      if(!url.isValid() || url.host() != m_pull.url.host() || url.scheme() != m_pull.url.scheme()) {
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
        if(!url.isValid() || url.host() != m_pull.url.host() || url.scheme() != m_pull.url.scheme()) {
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
      if(size <= 0 || lastCount < size || m_desc.paging.offsetParam.isEmpty()) {
        return {};
      }
      const int step = m_desc.paging.offsetStep > 0 ? m_desc.paging.offsetStep : size;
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
    roles.append(r.trimmed().toLower());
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
    }
  }
  m_pull.reviewQueue = seen;
}

void RestIssueProvider::nextReview() {
  if(!m_pull.active) {
    return;
  }
  if(m_pull.reviewQueue.isEmpty()) {
    finishAll();
    return;
  }
  m_pull.url = QUrl(m_pull.reviewQueue.takeFirst());
  m_pull.reviewPage = 0;
  m_pull.attempt = 0;
  fetchPage();
}

void RestIssueProvider::finishAll() {
  QVector<ExternalTask> tasks = m_pull.tasks;
  // The same merge request comes back from several lists (mine and assigned
  // to me, open and recently updated): keep its first copy.
  QSet<QString> have;
  for(ExternalTask t : std::as_const(m_pull.reviewTasks)) {
    const QString key = t.url.isEmpty() ? t.project + QChar('\n') + t.externalId : t.url;
    if(have.contains(key)) {
      continue;
    }
    have.insert(key);
    // Mine: I opened it or it is assigned to me, not one I only review — its
    // CI is news to me (dogfood 2026-10-20). Without a login (no reviewer
    // list asked for one) every list is author / assignee.
    if(!m_selfLogin.isEmpty()) {
      bool mine = t.author.compare(m_selfLogin, Qt::CaseInsensitive) == 0;
      for(const QString& a : t.assignee.split(QChar(','), Qt::SkipEmptyParts)) {
        mine = mine || a.trimmed().compare(m_selfLogin, Qt::CaseInsensitive) == 0;
      }
      t.details.insert(QStringLiteral("mine"), mine);
    }
    tasks.append(t);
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
  m_liveReviews.clear();
  if(id() == QLatin1String("gitlab") && m_cfg.value(QStringLiteral("ciFacts")).toString() != QLatin1String("false")) {
    for(const auto& task : tasks) {
      if(task.details.value(QStringLiteral("kind")) == QLatin1String("mr") &&
         task.details.value(QStringLiteral("state")) == QLatin1String("opened") &&
         task.details.value(QStringLiteral("mine")).toBool(true) && !task.project.isEmpty() && !task.url.isEmpty()) {
        m_liveReviews.append(task);
      }
    }
  }
  const QString truncated = m_pull.issuesTruncated;
  const QString reviewError = m_pull.reviewError;
  const int pages = m_pull.page;
  m_pull = Pull{};
  setLastPullComplete(truncated.isEmpty() && reviewError.isEmpty());
  emit tasksFetched(tasks);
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

void RestIssueProvider::storeCi(
    int index, const QString& state, const QString& url, const QString& ref, const QString& at, const QString& sha, const QString& head) {
  setCiDetails(m_pull.ciTasks[index].details, state, url, ref, at, sha, head);
}

bool RestIssueProvider::canProbeChanges() const {
  return id() == QLatin1String("gitlab") || id() == QLatin1String("github");
}

void RestIssueProvider::probeChanges(int withinMinutes) {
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
  if(!m_probeETag.isEmpty()) {
    req.setRawHeader("If-None-Match", m_probeETag);
  }
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply]() {
    reply->deleteLater();
    const int status = replyHttpStatus(reply);
    if(status != 304) {
      if(reply->error() != QNetworkReply::NoError) {
        const auto retry = heap::net::retryAfterHeaderSecs(reply->rawHeader("Retry-After"), QDateTime::currentDateTime());
        emit changesProbed(false, status, static_cast<int>(retry), {}, describeReplyError(reply));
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
    // A changed issue may already have started a full pull, including CI.
    probeReview();
  });
}

QString RestIssueProvider::gitlabReviewUrl(const ExternalTask& task) const {
  const QString project = QString::fromLatin1(QUrl::toPercentEncoding(task.project));
  const QString iid = task.externalId.startsWith(QChar('!')) ? task.externalId.mid(1) : task.externalId;
  return resolvedBaseUrl() + QStringLiteral("/api/v4/projects/%1/merge_requests/%2").arg(project, iid);
}

void RestIssueProvider::probeReview() {
  if(m_pull.active || m_reviewInFlight || m_liveReviews.isEmpty()) {
    return;
  }
  // GitLab does not bump the issue timestamp when CI finishes. Bound the
  // extra work to one MR per tick. Reserve every fourth slot for new runs.
  const auto running = [](const ExternalTask& t) {
    return t.details.value(QStringLiteral("pipeline")).toString() == QLatin1String("running");
  };
  const bool checkIdle = ++m_reviewTurn % 4 == 0;
  auto selected = std::find_if(m_liveReviews.begin(), m_liveReviews.end(), [checkIdle, &running](const ExternalTask& t) {
    return running(t) != checkIdle;
  });
  if(selected == m_liveReviews.end()) {
    if(!checkIdle) {
      return;
    }
    selected = m_liveReviews.begin();
  }
  const QString feature = heap::net::features::ci(id());
  if(!heap::net::FeatureGate::instance().allow(feature)) {
    return;
  }
  std::rotate(selected, selected + 1, m_liveReviews.end());
  const auto generation = m_reviewGeneration;
  m_reviewInFlight = true;
  QNetworkReply* reply = m_nam->get(buildRequest(gitlabReviewUrl(m_liveReviews.last())));
  connect(reply, &QNetworkReply::finished, this, [this, reply, generation, feature]() {
    reply->deleteLater();
    m_reviewInFlight = false;
    const int status = replyHttpStatus(reply);
    const auto retry = heap::net::retryAfterHeaderSecs(reply->rawHeader("Retry-After"), QDateTime::currentDateTime());
    heap::net::FeatureGate::instance().report(feature, status, reply->url().host(), retry);
    if(m_pull.active || generation != m_reviewGeneration || reply->error() != QNetworkReply::NoError) {
      return;
    }
    const auto mr = QJsonDocument::fromJson(reply->readAll()).object();
    const auto state = mr.value(QStringLiteral("state")).toString();
    if(!state.isEmpty() && state != QLatin1String("opened")) {
      m_liveReviews.removeLast();
      return;
    }
    const auto p = heap::ci::gitlabPipeline(mr);
    auto& task = m_liveReviews.last();
    auto& d = task.details;
    if(p.state.isEmpty() ||
       (d.value(QStringLiteral("pipeline")).toString() == p.state && d.value(QStringLiteral("ciRef")).toString() == p.id &&
        d.value(QStringLiteral("ciSha")).toString() == p.sha && d.value(QStringLiteral("ciHead")).toString() == p.head)) {
      return;
    }
    setCiDetails(d, p.state, p.url, p.id, p.at, p.sha, p.head);
    if(!mr.value(QStringLiteral("sha")).toString().isEmpty()) {
      d.insert(QStringLiteral("headSha"), mr.value(QStringLiteral("sha")));
    }
    emit reviewCiUpdated(task);
  });
}

void RestIssueProvider::nextCi() {
  if(!m_pull.active) {
    return;
  }
  if(m_pull.ciQueue.isEmpty()) {
    const QVector<ExternalTask> tasks = m_pull.ciTasks;
    emitAll(tasks);
    return;
  }
  // CI paused after failing again and again (net/FeatureGate.h): the pull
  // goes on without it, and nothing more is asked.
  const QString feature = heap::net::features::ci(id());
  if(!heap::net::FeatureGate::instance().allow(feature)) {
    m_pull.ciQueue.clear();
    nextCi();
    return;
  }
  const int i = m_pull.ciQueue.takeFirst();
  const ExternalTask& t = m_pull.ciTasks.at(i);
  const QString base = resolvedBaseUrl();
  const QString host = QUrl(base).host();
  const auto report = [feature, host](QNetworkReply* r) {
    heap::net::FeatureGate::instance().report(feature,
                                              r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt(),
                                              host,
                                              heap::net::retryAfterHeaderSecs(r->rawHeader("Retry-After"), QDateTime::currentDateTime()));
  };
  if(t.project.isEmpty()) {
    nextCi();
    return;
  }
  // Any error (no rights to pipelines, a 404, offline): no CI, said as
  // nothing, and the pull goes on.
  if(m_desc.ciStyle == QLatin1String("gitlab")) {
    QNetworkReply* reply = m_nam->get(buildRequest(gitlabReviewUrl(t)));
    connect(reply, &QNetworkReply::finished, this, [this, reply, i, report]() {
      reply->deleteLater();
      report(reply);
      if(m_pull.active && reply->error() == QNetworkReply::NoError) {
        const QJsonObject mr = QJsonDocument::fromJson(reply->readAll()).object();
        const heap::ci::Pipeline p = heap::ci::gitlabPipeline(mr);
        storeCi(i, p.state, p.url, p.id, p.at, p.sha, p.head);
        // This answer is newer than the list's: its head is the head.
        const QString headSha = mr.value(QStringLiteral("sha")).toString();
        if(!headSha.isEmpty()) {
          m_pull.ciTasks[i].details.insert(QStringLiteral("headSha"), headSha);
        }
      }
      nextCi();
    });
    return;
  }
  // GitHub: the pull request's head commit, then its checks, then (for a CI
  // that posts statuses) the combined status.
  const QString repo = t.project;
  QNetworkReply* reply = m_nam->get(buildRequest(base + QStringLiteral("/repos/%1/pulls/%2").arg(repo, t.externalId)));
  connect(reply, &QNetworkReply::finished, this, [this, reply, i, base, repo, report]() {
    reply->deleteLater();
    report(reply);
    if(!m_pull.active || reply->error() != QNetworkReply::NoError) {
      nextCi();
      return;
    }
    const QString sha =
        QJsonDocument::fromJson(reply->readAll()).object().value(QStringLiteral("head")).toObject().value(QStringLiteral("sha")).toString();
    if(sha.isEmpty()) {
      nextCi();
      return;
    }
    QNetworkReply* checks = m_nam->get(buildRequest(base + QStringLiteral("/repos/%1/commits/%2/check-runs?per_page=100").arg(repo, sha)));
    connect(checks, &QNetworkReply::finished, this, [this, checks, i, base, repo, sha, report]() {
      checks->deleteLater();
      report(checks);
      if(!m_pull.active) {
        return;
      }
      const QJsonArray runs = checks->error() == QNetworkReply::NoError
                                  ? QJsonDocument::fromJson(checks->readAll()).object().value(QStringLiteral("check_runs")).toArray()
                                  : QJsonArray();
      QNetworkReply* status = m_nam->get(buildRequest(base + QStringLiteral("/repos/%1/commits/%2/status").arg(repo, sha)));
      connect(status, &QNetworkReply::finished, this, [this, status, i, runs, repo, sha, report]() {
        status->deleteLater();
        report(status);
        if(!m_pull.active) {
          return;
        }
        QString combined;
        if(status->error() == QNetworkReply::NoError) {
          const QJsonObject o = QJsonDocument::fromJson(status->readAll()).object();
          // An empty combined status says "pending" with no statuses at all.
          if(!o.value(QStringLiteral("statuses")).toArray().isEmpty()) {
            combined = o.value(QStringLiteral("state")).toString();
          }
        }
        const QString state = heap::ci::githubState(runs, combined);
        const QString url = m_pull.ciTasks.at(i).url.isEmpty() ? QString() : m_pull.ciTasks.at(i).url + QStringLiteral("/checks");
        storeCi(i, state, url, sha, QString(), sha, state.isEmpty() ? QString() : sha);
        nextCi();
      });
    });
  });
}

void RestIssueProvider::getFollowing(const QString& url, const std::function<void(QNetworkReply*)>& done, int redirects) {
  const QUrl target(url, QUrl::StrictMode);
  if(!target.isValid() || target.host().isEmpty() || !target.userInfo().isEmpty() ||
     (target.scheme() != QLatin1String("https") && target.scheme() != QLatin1String("http")) || redirects > 5) {
    done(nullptr);
    return;
  }
  // A signed link of its own: no token goes with any redirected request.
  QNetworkRequest req = redirects == 0 ? buildRequest(url) : QNetworkRequest(target);
  req.setRawHeader("User-Agent", "tabless-sync");
  req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply, done, redirects]() {
    reply->deleteLater();
    const QUrl to = reply->attribute(QNetworkRequest::RedirectionTargetAttribute).toUrl();
    if(reply->error() != QNetworkReply::NoError || to.isEmpty()) {
      done(reply);
      return;
    }
    const QUrl next = reply->url().resolved(to);
    if(reply->url().scheme() == QLatin1String("https") && next.scheme() != QLatin1String("https")) {
      done(nullptr);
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
  const QString base = resolvedBaseUrl();
  const bool gitlab = m_desc.ciStyle == QLatin1String("gitlab");
  const QString url = gitlab ? base + QStringLiteral("/api/v4/projects/%1/pipelines/%2/jobs?per_page=100")
                                          .arg(QString::fromLatin1(QUrl::toPercentEncoding(project)), ref)
                             : base + QStringLiteral("/repos/%1/commits/%2/check-runs?per_page=100").arg(project, ref);
  QNetworkReply* reply = m_nam->get(buildRequest(url));
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, gitlab]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      emit ciJobsFetched(externalId, {}, describeReplyError(reply), {});
      return;
    }
    // Every job of the run, read once: the failed ones and how far it got.
    const QByteArray raw = reply->readAll();
    emit ciJobsFetched(externalId,
                       gitlab ? heap::ci::gitlabFailedJobs(raw) : heap::ci::githubFailedChecks(raw),
                       QString(),
                       gitlab ? heap::ci::gitlabJobCounts(raw) : heap::ci::githubCheckCounts(raw));
  });
}

void RestIssueProvider::fetchCiLog(const QString& externalId, const QString& project, const QString& jobId) {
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
  getFollowing(url, [this, externalId, jobId](QNetworkReply* reply) {
    if(reply == nullptr) {
      emit ciLogFetched(externalId, jobId, QString(), QStringLiteral("Unsafe or excessive log redirect"));
      return;
    }
    if(reply->error() != QNetworkReply::NoError) {
      emit ciLogFetched(externalId, jobId, QString(), describeReplyError(reply));
      return;
    }
    // Its end is what matters: a huge log is read from the last few MB.
    QByteArray raw = reply->readAll();
    if(raw.size() > heap::ci::kLogMaxBytes) {
      raw = raw.right(heap::ci::kLogMaxBytes);
    }
    emit ciLogFetched(externalId, jobId, heap::ci::logTail(raw), QString());
  });
}

void RestIssueProvider::finishPull(const QString& truncatedReason) {
  // The review lists come after the issues, whatever became of the issues.
  if(!m_pull.review) {
    const QStringList roles = reviewRoles();
    if(!roles.isEmpty()) {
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

void RestIssueProvider::postComment(const QString& externalId, const QString& project, const QString& body, const CommentResult& done) {
  const bool gitlab = id() == QLatin1String("gitlab");
  const auto number = gitlab && externalId.startsWith(QChar('!')) ? externalId.mid(1) : externalId;
  if((!gitlab && id() != QLatin1String("github")) || !isConfigured() || number.toULongLong() == 0 || project.isEmpty() ||
     body.trimmed().isEmpty() || m_desc.commentsPathTemplate.isEmpty()) {
    done(false, QStringLiteral("unsupported"));
    return;
  }
  QUrl url(commentsUrl(externalId, project));
  url.setQuery(QString());
  auto request = buildRequest(url.toString(QUrl::FullyEncoded));
  request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  const auto payload = QJsonDocument(QJsonObject{{QStringLiteral("body"), body}}).toJson(QJsonDocument::Compact);
  auto* reply = m_nam->post(request, payload);
  connect(reply, &QNetworkReply::finished, this, [reply, done]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      done(false, replyHttpStatus(reply) > 0 ? describeReplyError(reply) : QString());
      return;
    }
    const auto result = QJsonDocument::fromJson(reply->readAll()).object();
    const bool created = replyHttpStatus(reply) == 201 && result.value(QStringLiteral("id")).toInteger() > 0;
    done(created, {});
  });
}

void RestIssueProvider::fetchComments(const QString& externalId, const QString& project) {
  if(m_desc.commentsPathTemplate.isEmpty()) {
    emit commentsFetched(externalId, {}, QStringLiteral("unsupported"));
    return;
  }
  if(!isConfigured() || externalId.isEmpty()) {
    emit commentsFetched(externalId, {}, QStringLiteral("not configured"));
    return;
  }
  const QString url = commentsUrl(externalId, project);

  QNetworkReply* reply = m_nam->get(buildRequest(url));
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      emit commentsFetched(externalId, {}, describeReplyError(reply));
      return;
    }
    QVector<ExternalComment> comments = parseCommentsWithMap(reply->readAll(), m_desc.comments);
    // GitHub and Gitea have no sort parameter and answer oldest-first.
    if(m_desc.comments.newestLast) {
      std::reverse(comments.begin(), comments.end());
    }
    emit commentsFetched(externalId, comments, QString());
  });
}

namespace {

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
  QNetworkReply* reply = m_nam->get(buildRequest(resolvedBaseUrl() + m_desc.selfUserPath));
  connect(reply, &QNetworkReply::finished, this, [this, reply, done]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      const int status = replyHttpStatus(reply);
      done(QString(), status, describeReplyError(reply));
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
  QNetworkReply* reply = m_nam->get(buildRequest(base + expand(m_desc.issuePathTemplate, extra)));
  connect(reply, &QNetworkReply::finished, this, [this, reply, base, project, answer]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      const int status = replyHttpStatus(reply);
      answer(false, status, describeReplyError(reply), QString(), FilterUnknown);
      return;
    }
    const QByteArray raw = reply->readAll().trimmed();
    const QByteArray list = raw.startsWith('{') ? '[' + raw + ']' : raw;
    const QVector<ExternalTask> parsed =
        m_desc.parser ? m_desc.parser(list, base) : parseWithFieldMap(list, m_desc.fields, m_desc.id, base);
    if(parsed.size() != 1) {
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
    // Pull-only provider: report success without touching the remote so
    // moving a linked task never spams the log with "push failed".
    emit taskPushed(externalId, project, true, QStringLiteral("pull-only"), QString());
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
  QByteArray body;
  if(!m_desc.pushBodyTemplate.isEmpty()) {
    body = m_desc.pushBodyTemplate;
    body.replace("{state}", state.toUtf8());
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  }
  QNetworkReply* reply = m_nam->sendCustomRequest(req, m_desc.pushMethod.toUtf8(), body);
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, project, base]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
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
    emit taskPushed(externalId, project, true, QString(), parsed.size() == 1 ? parsed.first().status : QString());
  });
}

}  // namespace heap::integrations
