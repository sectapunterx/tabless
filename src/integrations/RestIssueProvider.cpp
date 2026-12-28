#include "integrations/CiStatus.h"
#include "integrations/InboxStore.h"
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
#include <functional>
#include <memory>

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

void RestIssueProvider::storeCi(
    int index, const QString& state, const QString& url, const QString& ref, const QString& at, const QString& sha, const QString& head) {
  QJsonObject d = m_pull.ciTasks[index].details;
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
  m_pull.ciTasks[index].details = d;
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
  const QString project = QString::fromLatin1(QUrl::toPercentEncoding(t.project));
  if(t.project.isEmpty()) {
    nextCi();
    return;
  }
  // Any error (no rights to pipelines, a 404, offline): no CI, said as
  // nothing, and the pull goes on.
  if(m_desc.ciStyle == QLatin1String("gitlab")) {
    const QString iid = t.externalId.startsWith(QChar('!')) ? t.externalId.mid(1) : t.externalId;
    QNetworkReply* reply = m_nam->get(buildRequest(base + QStringLiteral("/api/v4/projects/%1/merge_requests/%2").arg(project, iid)));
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
  const QString firstUrl = gitlab ? base + QStringLiteral("/api/v4/projects/%1/pipelines/%2/jobs?per_page=100")
                                               .arg(QString::fromLatin1(QUrl::toPercentEncoding(project)), ref)
                                  : base + QStringLiteral("/repos/%1/commits/%2/check-runs?per_page=100").arg(project, ref);
  auto acc = std::make_shared<QJsonArray>();
  auto fetchPage = std::make_shared<std::function<void(const QString&, int)>>();
  *fetchPage = [this, externalId, gitlab, base, acc, fetchPage](const QString& url, int page) {
    QNetworkReply* reply = m_nam->get(buildRequest(url));
    connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, gitlab, base, url, page, acc, fetchPage]() {
      reply->deleteLater();
      if(reply->error() != QNetworkReply::NoError) {
        emit ciJobsFetched(externalId, {}, describeReplyError(reply), {});
        return;
      }
      const QByteArray raw = reply->readAll();
      const QJsonDocument doc = QJsonDocument::fromJson(raw);
      if(gitlab) {
        if(doc.isArray()) {
          for(const QJsonValue& v : doc.array()) {
            acc->append(v);
          }
        }
      } else {
        const QJsonArray runs = doc.object().value(QStringLiteral("check_runs")).toArray();
        for(const QJsonValue& v : runs) {
          acc->append(v);
        }
      }
      QString nextUrl;
      const QByteArray link = reply->rawHeader("Link");
      if(!link.isEmpty()) {
        for(const QByteArray& part : link.split(',')) {
          const qsizetype lt = part.indexOf('<');
          const qsizetype gt = part.indexOf('>');
          if(lt >= 0 && gt > lt && part.mid(gt).contains("rel=\"next\"")) {
            const QString candidate = QString::fromUtf8(part.mid(lt + 1, gt - lt - 1));
            if(candidate.startsWith(base)) {
              nextUrl = candidate;
            }
            break;
          }
        }
      }
      if(nextUrl.isEmpty()) {
        const QByteArray xNext = reply->rawHeader("X-Next-Page").trimmed();
        if(!xNext.isEmpty() && xNext != "0") {
          QUrl u(url);
          QUrlQuery q(u);
          q.removeAllQueryItems(QStringLiteral("page"));
          q.addQueryItem(QStringLiteral("page"), QString::fromUtf8(xNext));
          u.setQuery(q);
          nextUrl = u.toString(QUrl::FullyEncoded);
        }
      }
      constexpr int kMaxCiJobPages = 10;
      if(!nextUrl.isEmpty() && page + 1 < kMaxCiJobPages) {
        (*fetchPage)(nextUrl, page + 1);
        return;
      }
      const QByteArray merged = gitlab ? QJsonDocument(*acc).toJson(QJsonDocument::Compact)
                                       : QJsonDocument(QJsonObject{{QStringLiteral("check_runs"), *acc}}).toJson(QJsonDocument::Compact);
      QVariantList jobs = gitlab ? heap::ci::gitlabFailedJobs(merged) : heap::ci::githubFailedChecks(merged);
      if(gitlab) {
        jobs.append(heap::ci::gitlabManualJobs(merged));
      }
      emit ciJobsFetched(externalId,
                         jobs,
                         QString(),
                         gitlab ? heap::ci::gitlabJobCounts(merged) : heap::ci::githubCheckCounts(merged));
    });
  };
  (*fetchPage)(firstUrl, 0);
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

void RestIssueProvider::fetchComments(const QString& externalId, const QString& project) {
  if(m_desc.commentsPathTemplate.isEmpty()) {
    emit commentsFetched(externalId, {}, QStringLiteral("unsupported"));
    return;
  }
  if(!isConfigured() || externalId.isEmpty()) {
    emit commentsFetched(externalId, {}, QStringLiteral("not configured"));
    return;
  }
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
  const QString url = resolvedBaseUrl() + expand(tmpl, extra);

  QNetworkReply* reply = m_nam->get(buildRequest(url));
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, url]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      emit commentsFetched(externalId, {}, describeReplyError(reply));
      return;
    }
    const QByteArray raw = reply->readAll();
    const QByteArray link = reply->rawHeader("Link");
    // GitHub / Gitea / Forgejo return oldest-first with no sort=desc parameter.
    // When the response carries Link: <...>; rel="last", fetch the last page so
    // we display the newest comments instead of the 30 oldest.
    if(m_desc.comments.newestLast && !link.isEmpty()) {
      QString lastUrl;
      const QUrl origUrl(url);
      for(const QByteArray& part : link.split(',')) {
        const qsizetype lt = part.indexOf('<');
        const qsizetype gt = part.indexOf('>');
        if(lt >= 0 && gt > lt && part.mid(gt).contains("rel=\"last\"")) {
          const QString candidate = QString::fromUtf8(part.mid(lt + 1, gt - lt - 1));
          const QUrl candUrl(candidate);
          if(candUrl.isValid() && candUrl.host() == origUrl.host() && candUrl.scheme() == origUrl.scheme() && candUrl != origUrl) {
            lastUrl = candidate;
          }
          break;
        }
      }
      if(!lastUrl.isEmpty()) {
        QNetworkReply* lastReply = m_nam->get(buildRequest(lastUrl));
        connect(lastReply, &QNetworkReply::finished, this, [this, lastReply, externalId, raw]() {
          lastReply->deleteLater();
          QVector<ExternalComment> comments = lastReply->error() == QNetworkReply::NoError
                                                  ? parseCommentsWithMap(lastReply->readAll(), m_desc.comments)
                                                  : parseCommentsWithMap(raw, m_desc.comments);
          std::reverse(comments.begin(), comments.end());
          emit commentsFetched(externalId, comments, QString());
        });
        return;
      }
    }
    QVector<ExternalComment> comments = parseCommentsWithMap(raw, m_desc.comments);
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

bool RestIssueProvider::canLookUpIssues() const {
  return !m_desc.issuePathTemplate.isEmpty() && m_desc.scopeKey.isEmpty();
}

void RestIssueProvider::lookUpIssues(const QStringList& externalIds) {
  if(!canLookUpIssues() || !isConfigured() || externalIds.isEmpty()) {
    emit issuesLookedUp({}, {});
    return;
  }
  const QString base = resolvedBaseUrl();
  auto found = std::make_shared<QVector<ExternalTask>>();
  auto missing = std::make_shared<QStringList>();
  auto queue = std::make_shared<QStringList>(externalIds);
  auto step = std::make_shared<std::function<void()>>();
  *step = [this, base, found, missing, queue, step]() {
    if(retired()) {
      return;
    }
    if(queue->isEmpty()) {
      emit issuesLookedUp(*found, *missing);
      return;
    }
    const QString extId = queue->takeFirst();
    QVariantMap extra{{QStringLiteral("externalId"), extId}};
    QNetworkReply* reply = m_nam->get(buildRequest(base + expand(m_desc.issuePathTemplate, extra)));
    connect(reply, &QNetworkReply::finished, this, [this, reply, base, extId, found, missing, step]() {
      reply->deleteLater();
      const int status = replyHttpStatus(reply);
      if(status == 404 || status == 410) {
        missing->append(extId);
      } else if(reply->error() == QNetworkReply::NoError) {
        const QByteArray raw = reply->readAll().trimmed();
        // Redmine wraps single issue responses in {"issue":{...}}.
        const QJsonDocument doc = QJsonDocument::fromJson(raw);
        QByteArray wrapped;
        if(doc.isObject() && doc.object().contains(QStringLiteral("issue")) && !m_desc.fields.arrayPointer.isEmpty()) {
          wrapped = QJsonDocument(QJsonObject{{m_desc.fields.arrayPointer, QJsonArray{doc.object().value(QStringLiteral("issue"))}}})
                        .toJson(QJsonDocument::Compact);
        } else if(raw.startsWith('{')) {
          wrapped = '[' + raw + ']';
        } else {
          wrapped = raw;
        }
        const QVector<ExternalTask> parsed =
            m_desc.parser ? m_desc.parser(wrapped, base) : parseWithFieldMap(wrapped, m_desc.fields, m_desc.id, base);
        if(!parsed.isEmpty()) {
          found->append(parsed.first());
        }
      }
      (*step)();
    });
  };
  (*step)();
}

bool RestIssueProvider::canProbeChanges() const {
  return !m_desc.probePathTemplate.isEmpty() || !m_desc.probeSelfPathTemplate.isEmpty();
}

void RestIssueProvider::probeChanges(int withinMinutes) {
  if(!canProbeChanges() || !isConfigured()) {
    emit changesProbed(false, 0, 0, QDateTime(), QStringLiteral("unsupported"));
    return;
  }
  const QString tmpl = (inSelfScope() && !m_desc.probeSelfPathTemplate.isEmpty()) ? m_desc.probeSelfPathTemplate : m_desc.probePathTemplate;
  if(tmpl.isEmpty()) {
    emit changesProbed(false, 0, 0, QDateTime(), QStringLiteral("unsupported"));
    return;
  }
  const QDateTime since = QDateTime::currentDateTimeUtc().addSecs(-static_cast<qint64>(qMax(1, withinMinutes)) * 60);
  QVariantMap extra{{QStringLiteral("since"), since.toString(Qt::ISODate)}};
  const QString url = resolvedBaseUrl() + expand(tmpl, extra);
  QNetworkRequest req = buildRequest(url);
  if(m_desc.probeUseEtag && !m_probeEtag.isEmpty()) {
    req.setRawHeader("If-None-Match", m_probeEtag);
  }
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply]() {
    reply->deleteLater();
    const int status = replyHttpStatus(reply);
    if(status == 304) {
      // Not Modified: costs zero rate limit on GitHub.
      emit changesProbed(true, 304, 0, QDateTime(), QString());
      return;
    }
    const int retryAfter = retryAfterMs(reply->rawHeader("Retry-After"), QDateTime::currentDateTime()) / 1000;
    if(reply->error() != QNetworkReply::NoError) {
      emit changesProbed(false, status, retryAfter, QDateTime(), describeReplyError(reply));
      return;
    }
    const QByteArray etag = reply->rawHeader("ETag");
    if(m_desc.probeUseEtag && !etag.isEmpty()) {
      m_probeEtag = etag;
    }
    const QJsonDocument doc = QJsonDocument::fromJson(reply->readAll());
    QJsonArray arr;
    if(m_desc.probeArrayPointer.isEmpty()) {
      arr = doc.array();
    } else {
      arr = valueAtPath(doc.object(), m_desc.probeArrayPointer).toArray();
    }
    QDateTime newest;
    for(const QJsonValue& v : arr) {
      const QDateTime dt = parseTrackerTimestamp(valueAtPath(v.toObject(), m_desc.probeUpdatedField));
      if(dt.isValid() && (!newest.isValid() || dt > newest)) {
        newest = dt;
      }
    }
    emit changesProbed(true, status, 0, newest, QString());
  });
}

bool RestIssueProvider::canPostComments() const {
  return !m_desc.postCommentPathTemplate.isEmpty();
}

void RestIssueProvider::postComment(const QString& externalId, const QString& project, const QString& body) {
  if(!canPostComments()) {
    emit commentPosted(externalId, project, false, QStringLiteral("unsupported"), {});
    return;
  }
  const bool ownProject = !project.isEmpty() && !m_desc.scopeKey.isEmpty();
  if(inSelfScope() && !ownProject) {
    emit commentPosted(externalId, project, false, QStringLiteral("the issue's repo is unknown — sync it again first"), {});
    return;
  }
  if(!isConfigured() || externalId.isEmpty() || body.trimmed().isEmpty()) {
    emit commentPosted(externalId, project, false, QStringLiteral("invalid comment"), {});
    return;
  }
  QVariantMap extra;
  QString tmpl = m_desc.postCommentPathTemplate;
  if(externalId.startsWith(QChar('!'))) {
    extra.insert(QStringLiteral("externalId"), externalId.mid(1));
    tmpl.replace(QStringLiteral("/issues/"), QStringLiteral("/merge_requests/"));
  } else {
    extra.insert(QStringLiteral("externalId"), externalId);
  }
  if(ownProject) {
    extra.insert(m_desc.scopeKey, project);
  }
  QNetworkRequest req = buildRequest(resolvedBaseUrl() + expand(tmpl, extra));
  req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  QJsonObject payload;
  payload.insert(m_desc.postCommentBodyKey, body);
  QNetworkReply* reply = m_nam->post(req, QJsonDocument(payload).toJson(QJsonDocument::Compact));
  connect(reply, &QNetworkReply::finished, this, [this, reply, externalId, project]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      emit commentPosted(externalId, project, false, describeReplyError(reply), {});
      return;
    }
    const QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();
    ExternalComment c;
    c.author = fieldStr(o, m_desc.comments.author);
    c.body = fieldStr(o, m_desc.comments.body);
    if(c.body.isEmpty()) {
      c.body = QString();
    }
    c.createdAt = parseTrackerTimestamp(valueAtPath(o, m_desc.comments.createdAt));
    if(!c.createdAt.isValid()) {
      c.createdAt = QDateTime::currentDateTimeUtc();
    }
    c.url = fieldStr(o, m_desc.comments.url);
    c.mine = true;
    emit commentPosted(externalId, project, true, QString(), c);
  });
}

bool RestIssueProvider::canCreateIssue() const {
  return !m_desc.createIssuePathTemplate.isEmpty();
}

void RestIssueProvider::createIssue(const QString& project,
                                    const QString& title,
                                    const QString& body,
                                    const QString& /*parentId*/,
                                    const QStringList& labels,
                                    const QString& /*priority*/) {
  if(!canCreateIssue()) {
    emit issueCreated(project, false, QStringLiteral("unsupported"), QString(), QString());
    return;
  }
  if(!isConfigured() || title.trimmed().isEmpty()) {
    emit issueCreated(project, false, QStringLiteral("title is required"), QString(), QString());
    return;
  }
  QVariantMap extra;
  if(!project.trimmed().isEmpty() && !m_desc.scopeKey.isEmpty()) {
    extra.insert(m_desc.scopeKey, project.trimmed());
  }
  const QString scoped = expand(m_desc.scopeKey.isEmpty() ? QString() : QStringLiteral("{%1}").arg(m_desc.scopeKey), extra);
  if(!m_desc.scopeKey.isEmpty() && scoped.isEmpty()) {
    emit issueCreated(project, false, QStringLiteral("project or repo is required"), QString(), QString());
    return;
  }
  QNetworkRequest req = buildRequest(resolvedBaseUrl() + expand(m_desc.createIssuePathTemplate, extra));
  req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
  QJsonObject payload;
  payload.insert(QStringLiteral("title"), title.trimmed());
  const bool isGitlab = m_desc.id == QLatin1String("gitlab");
  if(!body.isEmpty()) {
    payload.insert(isGitlab ? QStringLiteral("description") : QStringLiteral("body"), body);
  }
  if(!labels.isEmpty()) {
    if(isGitlab) {
      payload.insert(QStringLiteral("labels"), labels.join(QLatin1Char(',')));
    } else {
      QJsonArray arr;
      for(const QString& l : labels) {
        if(!l.trimmed().isEmpty()) {
          arr.append(l.trimmed());
        }
      }
      payload.insert(QStringLiteral("labels"), arr);
    }
  }
  QNetworkReply* reply = m_nam->post(req, QJsonDocument(payload).toJson(QJsonDocument::Compact));
  connect(reply, &QNetworkReply::finished, this, [this, reply, project]() {
    reply->deleteLater();
    if(reply->error() != QNetworkReply::NoError) {
      emit issueCreated(project, false, describeReplyError(reply), QString(), QString());
      return;
    }
    const QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();
    const QString extId = o.contains(QStringLiteral("iid")) ? o.value(QStringLiteral("iid")).toVariant().toString()
                                                            : o.value(QStringLiteral("number")).toVariant().toString();
    const QString url = o.contains(QStringLiteral("web_url")) ? o.value(QStringLiteral("web_url")).toString()
                                                              : o.value(QStringLiteral("html_url")).toString();
    emit issueCreated(project, true, QString(), extId, url);
  });
}

bool RestIssueProvider::canFetchInbox() const {
  return m_desc.inboxStyle == QLatin1String("gitlab") || m_desc.inboxStyle == QLatin1String("github");
}

void RestIssueProvider::fetchInbox() {
  if(!canFetchInbox() || !isConfigured()) {
    emit inboxFetched({}, QStringLiteral("unsupported"));
    return;
  }
  const QString base = resolvedBaseUrl();
  if(m_desc.inboxStyle == QLatin1String("gitlab")) {
    QNetworkReply* reply = m_nam->get(buildRequest(base + QStringLiteral("/api/v4/todos?state=pending&per_page=100")));
    connect(reply, &QNetworkReply::finished, this, [this, reply]() {
      reply->deleteLater();
      if(reply->error() != QNetworkReply::NoError) {
        emit inboxFetched({}, describeReplyError(reply));
        return;
      }
      emit inboxFetched(parseGitlabTodos(reply->readAll(), id()), QString());
    });
    return;
  }
  // GitHub: respect X-Poll-Interval and If-Modified-Since so 304 costs 0 rate limit.
  const QDateTime now = QDateTime::currentDateTimeUtc();
  if(m_inboxNextPollAt.isValid() && now < m_inboxNextPollAt) {
    emit inboxFetched({}, QStringLiteral("not_due"));
    return;
  }
  QNetworkRequest req = buildRequest(base + QStringLiteral("/notifications?all=false&per_page=50"));
  if(!m_inboxLastModified.isEmpty()) {
    req.setRawHeader("If-Modified-Since", m_inboxLastModified);
  }
  QNetworkReply* reply = m_nam->get(req);
  connect(reply, &QNetworkReply::finished, this, [this, reply]() {
    reply->deleteLater();
    const QByteArray pollHdr = reply->rawHeader("X-Poll-Interval").trimmed();
    bool okPoll = false;
    const int pollSecs = pollHdr.toInt(&okPoll);
    if(okPoll && pollSecs > 0) {
      m_inboxNextPollAt = QDateTime::currentDateTimeUtc().addSecs(pollSecs);
    }
    const int status = replyHttpStatus(reply);
    if(status == 304) {
      emit inboxFetched({}, QStringLiteral("not_modified"));
      return;
    }
    if(reply->error() != QNetworkReply::NoError) {
      emit inboxFetched({}, describeReplyError(reply));
      return;
    }
    const QByteArray lastMod = reply->rawHeader("Last-Modified");
    if(!lastMod.isEmpty()) {
      m_inboxLastModified = lastMod;
    }
    emit inboxFetched(parseGithubNotifications(reply->readAll(), id()), QString());
  });
}

bool RestIssueProvider::canMarkInboxRead() const {
  return m_desc.inboxStyle == QLatin1String("gitlab") || m_desc.inboxStyle == QLatin1String("github");
}

void RestIssueProvider::markInboxRead(const QString& itemId, const QString& /*sourceKind*/) {
  if(!canMarkInboxRead() || !isConfigured() || itemId.trimmed().isEmpty()) {
    emit inboxItemMarkedRead(itemId, false, QStringLiteral("unsupported"));
    return;
  }
  const QString base = resolvedBaseUrl();
  const QString enc = QString::fromLatin1(QUrl::toPercentEncoding(itemId.trimmed()));
  QNetworkRequest req;
  QByteArray method;
  if(m_desc.inboxStyle == QLatin1String("gitlab")) {
    req = buildRequest(base + QStringLiteral("/api/v4/todos/%1/mark_as_done").arg(enc));
    method = "POST";
  } else {
    req = buildRequest(base + QStringLiteral("/notifications/threads/%1").arg(enc));
    method = "PATCH";
  }
  QNetworkReply* reply = m_nam->sendCustomRequest(req, method);
  connect(reply, &QNetworkReply::finished, this, [this, reply, itemId]() {
    reply->deleteLater();
    const bool ok = reply->error() == QNetworkReply::NoError;
    emit inboxItemMarkedRead(itemId, ok, ok ? QString() : describeReplyError(reply));
  });
}

}  // namespace heap::integrations
