#include "git/TicketWaits.h"
#include "integrations/InboxStore.h"
#include "integrations/TrackerFields.h"

#include <QFile>
#include <QJsonDocument>
#include <QSaveFile>
#include <QUrl>

#include <algorithm>

namespace heap::integrations {

QJsonObject InboxItem::toJson() const {
  QJsonObject o;
  o.insert(QStringLiteral("id"), id);
  o.insert(QStringLiteral("source"), source);
  if(!instanceId.isEmpty()) {
    o.insert(QStringLiteral("instanceId"), instanceId);
  }
  o.insert(QStringLiteral("kind"), kind);
  o.insert(QStringLiteral("title"), title);
  if(!snippet.isEmpty()) {
    o.insert(QStringLiteral("snippet"), snippet);
  }
  if(!author.isEmpty()) {
    o.insert(QStringLiteral("author"), author);
  }
  if(!externalId.isEmpty()) {
    o.insert(QStringLiteral("externalId"), externalId);
  }
  if(!project.isEmpty()) {
    o.insert(QStringLiteral("project"), project);
  }
  if(!taskId.isEmpty()) {
    o.insert(QStringLiteral("taskId"), taskId);
  }
  if(!url.isEmpty()) {
    o.insert(QStringLiteral("url"), url);
  }
  if(!remoteId.isEmpty()) {
    o.insert(QStringLiteral("remoteId"), remoteId);
  }
  if(createdAt.isValid()) {
    o.insert(QStringLiteral("createdAt"), createdAt.toUTC().toString(Qt::ISODate));
  }
  if(updatedAt.isValid()) {
    o.insert(QStringLiteral("updatedAt"), updatedAt.toUTC().toString(Qt::ISODate));
  }
  if(snoozedUntil.isValid()) {
    o.insert(QStringLiteral("snoozedUntil"), snoozedUntil.toUTC().toString(Qt::ISODate));
  }
  if(read) {
    o.insert(QStringLiteral("read"), true);
  }
  if(resolved) {
    o.insert(QStringLiteral("resolved"), true);
  }
  return o;
}

InboxItem InboxItem::fromJson(const QJsonObject& obj) {
  InboxItem item;
  item.id = obj.value(QStringLiteral("id")).toString();
  item.source = obj.value(QStringLiteral("source")).toString();
  item.instanceId = obj.value(QStringLiteral("instanceId")).toString();
  item.kind = obj.value(QStringLiteral("kind")).toString();
  item.title = obj.value(QStringLiteral("title")).toString();
  item.snippet = obj.value(QStringLiteral("snippet")).toString();
  item.author = obj.value(QStringLiteral("author")).toString();
  item.externalId = obj.value(QStringLiteral("externalId")).toString();
  item.project = obj.value(QStringLiteral("project")).toString();
  item.taskId = obj.value(QStringLiteral("taskId")).toString();
  item.url = obj.value(QStringLiteral("url")).toString();
  item.remoteId = obj.value(QStringLiteral("remoteId")).toString();
  item.createdAt = QDateTime::fromString(obj.value(QStringLiteral("createdAt")).toString(), Qt::ISODate);
  item.updatedAt = QDateTime::fromString(obj.value(QStringLiteral("updatedAt")).toString(), Qt::ISODate);
  item.snoozedUntil = QDateTime::fromString(obj.value(QStringLiteral("snoozedUntil")).toString(), Qt::ISODate);
  item.read = obj.value(QStringLiteral("read")).toBool(false);
  item.resolved = obj.value(QStringLiteral("resolved")).toBool(false);
  return item;
}

QVariantMap InboxItem::toVariantMap() const {
  QVariantMap m;
  m.insert(QStringLiteral("id"), id);
  m.insert(QStringLiteral("source"), source);
  m.insert(QStringLiteral("instanceId"), instanceId.isEmpty() ? source : instanceId);
  m.insert(QStringLiteral("kind"), kind);
  m.insert(QStringLiteral("title"), title);
  m.insert(QStringLiteral("snippet"), snippet);
  m.insert(QStringLiteral("author"), author);
  m.insert(QStringLiteral("externalId"), externalId);
  m.insert(QStringLiteral("project"), project);
  m.insert(QStringLiteral("taskId"), taskId);
  m.insert(QStringLiteral("url"), url);
  m.insert(QStringLiteral("remoteId"), remoteId);
  m.insert(QStringLiteral("createdAt"), createdAt);
  m.insert(QStringLiteral("updatedAt"), updatedAt);
  m.insert(QStringLiteral("snoozedUntil"), snoozedUntil);
  m.insert(QStringLiteral("read"), read);
  m.insert(QStringLiteral("resolved"), resolved);
  return m;
}

bool InboxStore::load(const QString& filePath) {
  QFile f(filePath);
  if(!f.exists() || !f.open(QIODevice::ReadOnly)) {
    return false;
  }
  const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
  if(!doc.isObject()) {
    return false;
  }
  const QJsonObject root = doc.object();
  m_items.clear();
  for(const QJsonValue& v : root.value(QStringLiteral("items")).toArray()) {
    const InboxItem item = InboxItem::fromJson(v.toObject());
    if(!item.id.isEmpty()) {
      m_items.append(item);
    }
  }
  m_seenByTask.clear();
  const QJsonObject seen = root.value(QStringLiteral("seenByTask")).toObject();
  for(auto it = seen.constBegin(); it != seen.constEnd(); ++it) {
    const QDateTime dt = QDateTime::fromString(it.value().toString(), Qt::ISODate);
    if(dt.isValid()) {
      m_seenByTask.insert(it.key(), dt);
    }
  }
  return true;
}

bool InboxStore::save(const QString& filePath) const {
  QJsonArray items;
  for(const InboxItem& item : m_items) {
    items.append(item.toJson());
  }
  QJsonObject seen;
  for(auto it = m_seenByTask.constBegin(); it != m_seenByTask.constEnd(); ++it) {
    if(it.value().isValid()) {
      seen.insert(it.key(), it.value().toUTC().toString(Qt::ISODate));
    }
  }
  QJsonObject root;
  root.insert(QStringLiteral("version"), 1);
  root.insert(QStringLiteral("items"), items);
  root.insert(QStringLiteral("seenByTask"), seen);

  QSaveFile f(filePath);
  if(!f.open(QIODevice::WriteOnly)) {
    return false;
  }
  f.write(QJsonDocument(root).toJson(QJsonDocument::Compact));
  return f.commit();
}

int InboxStore::indexOf(const QString& id) const {
  for(int i = 0; i < m_items.size(); ++i) {
    if(m_items.at(i).id == id) {
      return i;
    }
  }
  return -1;
}

void InboxStore::upsert(const InboxItem& item) {
  if(item.id.isEmpty()) {
    return;
  }
  const int idx = indexOf(item.id);
  if(idx < 0) {
    m_items.append(item);
    return;
  }
  InboxItem& existing = m_items[idx];
  const bool newer = item.updatedAt.isValid() && (!existing.updatedAt.isValid() || item.updatedAt > existing.updatedAt);
  const bool keepRead = existing.read && !newer;
  const QDateTime keepSnooze = existing.snoozedUntil;
  const QString keepTaskId = !item.taskId.isEmpty() ? item.taskId : existing.taskId;
  existing = item;
  existing.read = keepRead ? true : item.read;
  existing.resolved = item.resolved;
  if(!item.snoozedUntil.isValid() && keepSnooze.isValid()) {
    existing.snoozedUntil = keepSnooze;
  }
  existing.taskId = keepTaskId;
}

int InboxStore::mergeBatch(const QString& source, const QString& instanceId, const QVector<InboxItem>& batch, bool complete) {
  int added = 0;
  QStringList seenIds;
  seenIds.reserve(batch.size());
  for(const InboxItem& item : batch) {
    if(item.id.isEmpty()) {
      continue;
    }
    seenIds.append(item.id);
    if(indexOf(item.id) < 0 && !item.read) {
      ++added;
    }
    upsert(item);
  }
  if(complete) {
    for(InboxItem& existing : m_items) {
      if(existing.source == source && (instanceId.isEmpty() || existing.instanceId == instanceId || existing.instanceId.isEmpty())) {
        if(!seenIds.contains(existing.id) && !existing.resolved) {
          existing.resolved = true;
        }
      }
    }
  }
  return added;
}

bool InboxStore::markRead(const QString& id, bool read) {
  const int idx = indexOf(id);
  if(idx < 0) {
    return false;
  }
  m_items[idx].read = read;
  return true;
}

int InboxStore::markAllRead(const QString& sourceFilter) {
  int count = 0;
  const QString sf = sourceFilter.trimmed().toLower();
  for(InboxItem& item : m_items) {
    if(item.read) {
      continue;
    }
    if(!sf.isEmpty() && sf != QLatin1String("all") && item.source.toLower() != sf) {
      continue;
    }
    item.read = true;
    ++count;
  }
  return count;
}

bool InboxStore::snooze(const QString& id, const QDateTime& until) {
  const int idx = indexOf(id);
  if(idx < 0) {
    return false;
  }
  m_items[idx].snoozedUntil = until;
  return true;
}

bool InboxStore::clearSnooze(const QString& id) {
  const int idx = indexOf(id);
  if(idx < 0) {
    return false;
  }
  m_items[idx].snoozedUntil = QDateTime();
  return true;
}

bool InboxStore::remove(const QString& id) {
  const int idx = indexOf(id);
  if(idx < 0) {
    return false;
  }
  m_items.removeAt(idx);
  return true;
}

QDateTime InboxStore::lastSeen(const QString& taskId) const {
  return m_seenByTask.value(taskId);
}

void InboxStore::setLastSeen(const QString& taskId, const QDateTime& when) {
  if(!taskId.isEmpty() && when.isValid()) {
    m_seenByTask.insert(taskId, when);
  }
}

int InboxStore::prune(const QDateTime& now, int maxAgeDays) {
  const QDateTime cutoff = now.addDays(-qMax(1, maxAgeDays));
  int removed = 0;
  for(int i = m_items.size() - 1; i >= 0; --i) {
    const InboxItem& it = m_items.at(i);
    const QDateTime ref = it.updatedAt.isValid() ? it.updatedAt : it.createdAt;
    if((it.read || it.resolved) && ref.isValid() && ref < cutoff) {
      m_items.removeAt(i);
      ++removed;
    }
  }
  return removed;
}

QVector<InboxItem> InboxStore::filtered(const QString& sourceFilter,
                                        const QString& kindFilter,
                                        const QDateTime& now,
                                        bool includeRead) const {
  const QString sf = sourceFilter.trimmed().toLower();
  const QString kf = kindFilter.trimmed().toLower();
  QVector<InboxItem> out;
  for(const InboxItem& item : m_items) {
    if(!includeRead && (item.read || item.resolved)) {
      continue;
    }
    if(!includeRead && item.snoozedUntil.isValid() && item.snoozedUntil > now) {
      continue;
    }
    if(!sf.isEmpty() && sf != QLatin1String("all") && item.source.toLower() != sf) {
      continue;
    }
    if(!kf.isEmpty() && kf != QLatin1String("all") && item.kind.toLower() != kf) {
      continue;
    }
    out.append(item);
  }
  std::sort(out.begin(), out.end(), [](const InboxItem& a, const InboxItem& b) {
    const QDateTime ta = a.updatedAt.isValid() ? a.updatedAt : a.createdAt;
    const QDateTime tb = b.updatedAt.isValid() ? b.updatedAt : b.createdAt;
    return ta > tb;
  });
  return out;
}

int InboxStore::unreadCount(const QDateTime& now) const {
  int n = 0;
  for(const InboxItem& item : m_items) {
    if(item.read || item.resolved) {
      continue;
    }
    if(item.snoozedUntil.isValid() && item.snoozedUntil > now) {
      continue;
    }
    ++n;
  }
  return n;
}

InboxItem InboxStore::fromTicketWait(const Task& task, const heap::git::TicketWaitReason& wait) {
  InboxItem item;
  item.source = task.externalProvider.section(QChar('@'), 0, 0);
  item.instanceId = task.externalProvider;
  item.externalId = task.externalId;
  item.project = task.externalMeta.project;
  item.taskId = task.id;
  item.title = task.title;
  item.snippet = wait.snippet;
  item.author = wait.author;
  item.url = task.externalUrl;
  item.createdAt = wait.since;
  item.updatedAt = wait.since;
  if(wait.mentioned) {
    item.kind = QStringLiteral("mention");
  } else if(wait.question) {
    item.kind = QStringLiteral("question");
  } else {
    item.kind = QStringLiteral("assigned");
  }
  item.id = QStringLiteral("%1:wait:%2:%3").arg(item.instanceId, task.externalId, item.kind);
  return item;
}

// ───────────────────────── Pure remote parsers ─────────────────────────

QVector<InboxItem> parseGitlabTodos(const QByteArray& json, const QString& instanceId) {
  QVector<InboxItem> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isArray()) {
    return out;
  }
  for(const QJsonValue& v : doc.array()) {
    const QJsonObject o = v.toObject();
    const QString todoId = o.value(QStringLiteral("id")).toVariant().toString();
    if(todoId.isEmpty()) {
      continue;
    }
    const QString action = o.value(QStringLiteral("action_name")).toString();
    const QString targetType = o.value(QStringLiteral("target_type")).toString();
    const QJsonObject target = o.value(QStringLiteral("target")).toObject();
    const QJsonObject proj = o.value(QStringLiteral("project")).toObject();
    const QJsonObject author = o.value(QStringLiteral("author")).toObject();

    InboxItem item;
    item.id = QStringLiteral("%1:todo:%2").arg(instanceId, todoId);
    item.remoteId = todoId;
    item.source = QStringLiteral("gitlab");
    item.instanceId = instanceId;
    item.title = target.value(QStringLiteral("title")).toString();
    item.snippet = o.value(QStringLiteral("body")).toString().left(200);
    item.author = author.value(QStringLiteral("name")).toString();
    if(item.author.isEmpty()) {
      item.author = author.value(QStringLiteral("username")).toString();
    }
    item.project = proj.value(QStringLiteral("path_with_namespace")).toString();
    const QString iid = target.value(QStringLiteral("iid")).toVariant().toString();
    item.externalId = targetType == QLatin1String("MergeRequest") ? (QLatin1Char('!') + iid) : iid;
    item.url = o.value(QStringLiteral("target_url")).toString();
    item.createdAt = parseTrackerTimestamp(o.value(QStringLiteral("created_at")));
    item.updatedAt = parseTrackerTimestamp(o.value(QStringLiteral("updated_at")));
    if(!item.updatedAt.isValid()) {
      item.updatedAt = item.createdAt;
    }
    if(action == QLatin1String("mentioned") || action == QLatin1String("directly_addressed")) {
      item.kind = QStringLiteral("mention");
    } else if(action == QLatin1String("review_requested")) {
      item.kind = QStringLiteral("review");
    } else if(action == QLatin1String("assigned")) {
      item.kind = QStringLiteral("assigned");
    } else if(action == QLatin1String("build_failed") || action == QLatin1String("unmergeable")) {
      item.kind = QStringLiteral("ci");
    } else {
      item.kind = QStringLiteral("comment");
    }
    out.append(item);
  }
  return out;
}

QVector<InboxItem> parseGithubNotifications(const QByteArray& json, const QString& instanceId) {
  QVector<InboxItem> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isArray()) {
    return out;
  }
  for(const QJsonValue& v : doc.array()) {
    const QJsonObject o = v.toObject();
    const QString threadId = o.value(QStringLiteral("id")).toString();
    if(threadId.isEmpty()) {
      continue;
    }
    const QString reason = o.value(QStringLiteral("reason")).toString();
    const QJsonObject subj = o.value(QStringLiteral("subject")).toObject();
    const QJsonObject repo = o.value(QStringLiteral("repository")).toObject();
    const QString subjType = subj.value(QStringLiteral("type")).toString();
    const QString apiUrl = subj.value(QStringLiteral("url")).toString();

    InboxItem item;
    item.id = QStringLiteral("%1:notif:%2").arg(instanceId, threadId);
    item.remoteId = threadId;
    item.source = QStringLiteral("github");
    item.instanceId = instanceId;
    item.title = subj.value(QStringLiteral("title")).toString();
    item.project = repo.value(QStringLiteral("full_name")).toString();
    item.updatedAt = parseTrackerTimestamp(o.value(QStringLiteral("updated_at")));
    item.createdAt = item.updatedAt;
    item.read = !o.value(QStringLiteral("unread")).toBool(true);

    // Derive issue/PR number and html URL from GitHub's API URL when possible.
    const QString num = apiUrl.section(QLatin1Char('/'), -1);
    bool isNum = false;
    num.toLongLong(&isNum);
    if(isNum) {
      item.externalId = num;
      const QString htmlRepo = repo.value(QStringLiteral("html_url")).toString();
      if(!htmlRepo.isEmpty()) {
        item.url = htmlRepo + (subjType == QLatin1String("PullRequest") ? QStringLiteral("/pull/") : QStringLiteral("/issues/")) + num;
      }
    }
    if(item.url.isEmpty()) {
      item.url = repo.value(QStringLiteral("html_url")).toString();
    }

    if(reason == QLatin1String("mention") || reason == QLatin1String("team_mention")) {
      item.kind = QStringLiteral("mention");
    } else if(reason == QLatin1String("review_requested")) {
      item.kind = QStringLiteral("review");
    } else if(reason == QLatin1String("assign")) {
      item.kind = QStringLiteral("assigned");
    } else if(reason == QLatin1String("ci_activity")) {
      item.kind = QStringLiteral("ci");
    } else {
      item.kind = QStringLiteral("comment");
    }
    out.append(item);
  }
  return out;
}

QVector<InboxItem> parseJiraInboxIssues(const QByteArray& json,
                                        const QString& baseUrl,
                                        const QStringList& myHandles,
                                        const QString& instanceId) {
  QVector<InboxItem> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isObject()) {
    return out;
  }
  QString site = baseUrl.trimmed();
  while(site.endsWith(QLatin1Char('/'))) {
    site.chop(1);
  }
  const QJsonArray issues = doc.object().value(QStringLiteral("issues")).toArray();
  for(const QJsonValue& v : issues) {
    const QJsonObject issue = v.toObject();
    const QString key = issue.value(QStringLiteral("key")).toString();
    if(key.isEmpty()) {
      continue;
    }
    const QJsonObject fields = issue.value(QStringLiteral("fields")).toObject();
    const QString summary = fields.value(QStringLiteral("summary")).toString();
    const QJsonObject assigneeObj = fields.value(QStringLiteral("assignee")).toObject();
    const QString assignee = assigneeObj.value(QStringLiteral("displayName")).toString();
    const QString assigneeName = assigneeObj.value(QStringLiteral("name")).toString();
    const QString assigneeEmail = assigneeObj.value(QStringLiteral("emailAddress")).toString();
    const QDateTime updatedAt = parseTrackerTimestamp(fields.value(QStringLiteral("updated")));

    InboxItem item;
    item.source = QStringLiteral("jira");
    item.instanceId = instanceId;
    item.externalId = key;
    item.project = fields.value(QStringLiteral("project")).toObject().value(QStringLiteral("key")).toString();
    item.title = summary;
    item.url = site.isEmpty() ? QString() : (site + QStringLiteral("/browse/") + key);
    item.updatedAt = updatedAt;
    item.createdAt = updatedAt;

    // Inspect recent comments (if included) for mentions.
    bool mentioned = false;
    const QJsonArray comments = fields.value(QStringLiteral("comment")).toObject().value(QStringLiteral("comments")).toArray();
    for(const QJsonValue& cv : comments) {
      const QJsonObject c = cv.toObject();
      const QJsonObject auth = c.value(QStringLiteral("author")).toObject();
      const QString authName = auth.value(QStringLiteral("displayName")).toString();
      const QString authLogin = auth.value(QStringLiteral("name")).toString();
      if(heap::git::isSelfAuthor(authLogin, myHandles) || heap::git::isSelfAuthor(authName, myHandles)) {
        continue;
      }
      const QJsonValue bodyVal = c.value(QStringLiteral("body"));
      const QString bodyText = bodyVal.isString() ? bodyVal.toString() : QString::fromUtf8(QJsonDocument(bodyVal.toObject()).toJson());
      if(heap::git::bodyMentionsSelf(bodyText, myHandles)) {
        mentioned = true;
        item.author = authName.isEmpty() ? authLogin : authName;
        item.snippet = bodyText.left(180);
        const QDateTime cAt = parseTrackerTimestamp(c.value(QStringLiteral("created")));
        if(cAt.isValid()) {
          item.updatedAt = cAt;
          item.createdAt = cAt;
        }
      }
    }

    const bool assignedToMe = heap::git::isSelfAuthor(assigneeName, myHandles) ||
                              heap::git::isSelfAuthor(assignee, myHandles) ||
                              heap::git::isSelfAuthor(assigneeEmail, myHandles);
    if(mentioned) {
      item.kind = QStringLiteral("mention");
    } else if(assignedToMe) {
      item.kind = QStringLiteral("assigned");
    } else {
      item.kind = QStringLiteral("comment");
    }
    item.id = QStringLiteral("%1:inbox:%2:%3").arg(instanceId, key, item.kind);
    out.append(item);
  }
  return out;
}

QVector<InboxItem> parseMattermostMentions(const QByteArray& json,
                                           const QString& host,
                                           const QString& teamName,
                                           const QString& myUserId,
                                           const QString& instanceId) {
  QVector<InboxItem> out;
  const QJsonDocument doc = QJsonDocument::fromJson(json);
  if(!doc.isObject()) {
    return out;
  }
  QString base = host.trimmed();
  while(base.endsWith(QLatin1Char('/'))) {
    base.chop(1);
  }
  const QJsonObject root = doc.object();
  const QJsonArray order = root.value(QStringLiteral("order")).toArray();
  const QJsonObject posts = root.value(QStringLiteral("posts")).toObject();
  for(const QJsonValue& idVal : order) {
    const QString postId = idVal.toString();
    const QJsonObject post = posts.value(postId).toObject();
    if(post.isEmpty()) {
      continue;
    }
    const QString userId = post.value(QStringLiteral("user_id")).toString();
    if(!myUserId.isEmpty() && userId == myUserId) {
      continue;
    }
    InboxItem item;
    item.id = QStringLiteral("%1:mention:%2").arg(instanceId, postId);
    item.remoteId = postId;
    item.source = QStringLiteral("mattermost");
    item.instanceId = instanceId;
    item.kind = QStringLiteral("mention");
    item.externalId = postId;
    item.project = teamName;
    item.title = teamName.isEmpty() ? QStringLiteral("Mattermost") : (QStringLiteral("Mattermost · ") + teamName);
    item.snippet = post.value(QStringLiteral("message")).toString().left(200);
    item.createdAt = QDateTime::fromMSecsSinceEpoch(static_cast<qint64>(post.value(QStringLiteral("create_at")).toDouble(0)));
    item.updatedAt = item.createdAt;
    if(!base.isEmpty() && !teamName.isEmpty()) {
      item.url = QStringLiteral("%1/%2/pl/%3").arg(base, teamName, postId);
    }
    out.append(item);
  }
  return out;
}

}  // namespace heap::integrations
