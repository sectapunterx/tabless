// Unified Tracker Inbox (persistent inbox.json), TicketWaits wiring,
// opt-in write-back actions (comments, issue creation, worklogs, attachments),
// and multi-instance integration helpers.

#include "AppController.h"

#include "git/TicketWaits.h"
#include "integrations/InboxStore.h"
#include "integrations/IntegrationProvider.h"
#include "integrations/MattermostClient.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/SecretStore.h"
#include "platform/Paths.h"

#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrl>

namespace {

bool boolFlag(const QVariantMap& settings, const QString& providerId, const QString& key, bool fallback = false) {
  const QVariantMap integrations = settings.value(QStringLiteral("integrations")).toMap();
  return integrations.value(providerId).toMap().value(key, fallback).toBool();
}

QString sanitizeInstanceSlug(QString raw) {
  raw = raw.trimmed().toLower();
  QString out;
  for(QChar c : raw) {
    if(c.isLetterOrNumber() || c == QLatin1Char('-') || c == QLatin1Char('_')) {
      out.append(c);
    } else if(c.isSpace() && !out.endsWith(QLatin1Char('-'))) {
      out.append(QLatin1Char('-'));
    }
  }
  while(out.endsWith(QLatin1Char('-'))) {
    out.chop(1);
  }
  return out;
}

}  // namespace

// ───────────────────────── Unified Inbox Storage ─────────────────────────

QString AppController::inboxFilePath() const {
  return heap::paths::dataDir() + QStringLiteral("/inbox.json");
}

void AppController::ensureInboxLoaded() const {
  if(m_inboxLoaded) {
    return;
  }
  m_inboxLoaded = true;
  m_inbox.load(inboxFilePath());
}

void AppController::saveInbox() const {
  if(!m_inboxLoaded) {
    return;
  }
  m_inbox.save(inboxFilePath());
}

void AppController::evaluateLocalTicketWaits() {
  ensureInboxLoaded();
  const QDateTime now = QDateTime::currentDateTimeUtc();
  const QVariantMap integrations = settingsMap().value(QStringLiteral("integrations")).toMap();

  QVector<heap::integrations::InboxItem> found;
  for(const Task& t : m_tasks.items()) {
    if(t.archived || t.externalProvider.isEmpty() || t.externalId.isEmpty()) {
      continue;
    }
    const bool isDone = t.status == QLatin1String("done");
    const QVariantMap cfg = integrations.value(t.externalProvider).toMap();
    QStringList handles;
    const QString email = cfg.value(QStringLiteral("email")).toString().trimmed();
    if(!email.isEmpty()) {
      handles.append(email);
      handles.append(email.section(QLatin1Char('@'), 0, 0));
    }
    const QString user = cfg.value(QStringLiteral("username")).toString().trimmed();
    if(!user.isEmpty()) {
      handles.append(user);
    }
    const QVariantMap cached = ticketComments(t.id);
    QVector<heap::git::TicketCommentInput> comments;
    for(const QVariant& cv : cached.value(QStringLiteral("comments")).toList()) {
      const QVariantMap cm = cv.toMap();
      if(cm.value(QStringLiteral("mine")).toBool()) {
        const QString login = cm.value(QStringLiteral("login")).toString();
        const QString author = cm.value(QStringLiteral("author")).toString();
        if(!login.isEmpty() && !handles.contains(login, Qt::CaseInsensitive)) {
          handles.append(login);
        }
        if(!author.isEmpty() && !handles.contains(author, Qt::CaseInsensitive)) {
          handles.append(author);
        }
      }
      heap::git::TicketCommentInput in;
      in.author = cm.value(QStringLiteral("login")).toString();
      if(in.author.isEmpty()) {
        in.author = cm.value(QStringLiteral("author")).toString();
      }
      in.body = cm.value(QStringLiteral("body")).toString();
      in.createdAt = cm.value(QStringLiteral("createdAt")).toDateTime();
      comments.append(in);
    }
    if(handles.isEmpty()) {
      continue;
    }
    const QDateTime lastSeen = m_inbox.lastSeen(t.id);
    const heap::git::TicketWaitReason reason = heap::git::judgeTicketWait(t, comments, handles, lastSeen, isDone);
    if(reason.waiting) {
      found.append(heap::integrations::InboxStore::fromTicketWait(t, reason));
    }
  }

  for(const heap::integrations::InboxItem& it : found) {
    m_inbox.upsert(it);
  }
  m_inbox.prune(now, 30);
  saveInbox();
}

QVariantList AppController::inboxItems(const QString& sourceFilter, const QString& kindFilter, bool includeRead) const {
  ensureInboxLoaded();
  const QDateTime now = QDateTime::currentDateTimeUtc();
  QVariantList out;
  for(const heap::integrations::InboxItem& item : m_inbox.filtered(sourceFilter, kindFilter, now, includeRead)) {
    QVariantMap m = item.toVariantMap();
    m.insert(QStringLiteral("canReply"), trackerCommentWriteEnabled(item.instanceId.isEmpty() ? item.source : item.instanceId));
    m.insert(QStringLiteral("canMarkRemote"),
             !item.remoteId.isEmpty() && trackerInboxReadWriteEnabled(item.instanceId.isEmpty() ? item.source : item.instanceId));
    out.append(m);
  }
  return out;
}

int AppController::inboxUnreadCount() const {
  ensureInboxLoaded();
  return m_inbox.unreadCount(QDateTime::currentDateTimeUtc());
}

void AppController::refreshInboxNow() {
  ensureInboxLoaded();
  // Always evaluate local cached comments via TicketWaits::judgeTicketWait first (offline-first).
  evaluateLocalTicketWaits();
  emit inboxChanged();

  // Trigger remote inbox fetches for every connected provider that supports it.
  for(const auto& provider : m_syncProviders) {
    if(!provider || !provider->canFetchInbox()) {
      continue;
    }
    const QString instId = provider->id();
    const QString src = provider->providerType();
    auto* guard = new QObject(this);
    connect(provider.get(),
            &heap::integrations::IntegrationProvider::inboxFetched,
            guard,
            [this, guard, instId, src](const QVector<heap::integrations::InboxItem>& items, const QString& error) {
              guard->deleteLater();
              if(error == QLatin1String("not_modified") || error == QLatin1String("not_due")) {
                return;
              }
              if(!error.isEmpty()) {
                return;
              }
              ensureInboxLoaded();
              const int added = m_inbox.mergeBatch(src, instId, items, /*complete=*/true);
              saveInbox();
              emit inboxChanged();
              if(added > 0) {
                toastAndLog(tr_("inbox.newItems").arg(added), QStringLiteral("sync"), {}, QStringLiteral("inbox"));
              }
            });
    provider->fetchInbox();
  }

  // Opt-in Mattermost @mentions polling (only when explicitly enabled).
  const QVariantMap integrations = settingsMap().value(QStringLiteral("integrations")).toMap();
  for(auto it = m_directoryClients.constBegin(); it != m_directoryClients.constEnd(); ++it) {
    const QString instId = it.key();
    heap::integrations::MattermostClient* client = it.value();
    if(!client || !integrations.value(instId).toMap().value(QStringLiteral("pollMentions"), false).toBool()) {
      continue;
    }
    auto* guard = new QObject(this);
    connect(client,
            &heap::integrations::MattermostClient::mentionsFetched,
            guard,
            [this, guard, instId](const QVector<heap::integrations::InboxItem>& items, const QString& error) {
              guard->deleteLater();
              if(!error.isEmpty()) {
                return;
              }
              ensureInboxLoaded();
              const int added = m_inbox.mergeBatch(QStringLiteral("mattermost"), instId, items, /*complete=*/false);
              saveInbox();
              emit inboxChanged();
              if(added > 0) {
                toastAndLog(tr_("inbox.newItems").arg(added), QStringLiteral("sync"), {}, QStringLiteral("inbox"));
              }
            });
    client->fetchMentions();
  }
}

bool AppController::markInboxItemRead(const QString& itemId) {
  ensureInboxLoaded();
  QString remoteId;
  QString instId;
  QString taskId;
  for(const heap::integrations::InboxItem& it : m_inbox.items()) {
    if(it.id == itemId) {
      remoteId = it.remoteId;
      instId = it.instanceId.isEmpty() ? it.source : it.instanceId;
      taskId = it.taskId;
      break;
    }
  }
  const bool ok = m_inbox.markRead(itemId, true);
  if(!ok) {
    return false;
  }
  if(!taskId.isEmpty()) {
    m_inbox.setLastSeen(taskId, QDateTime::currentDateTimeUtc());
  }
  saveInbox();
  emit inboxChanged();

  // Opt-in remote mark-as-done / mark-as-read (GitLab todos / GitHub notifications).
  if(!remoteId.isEmpty() && trackerInboxReadWriteEnabled(instId)) {
    for(const auto& provider : m_syncProviders) {
      if(provider && provider->id() == instId && provider->canMarkInboxRead()) {
        provider->markInboxRead(remoteId, QString());
        break;
      }
    }
  }
  return true;
}

int AppController::markAllInboxRead(const QString& sourceFilter) {
  ensureInboxLoaded();
  const int n = m_inbox.markAllRead(sourceFilter);
  if(n > 0) {
    saveInbox();
    emit inboxChanged();
  }
  return n;
}

bool AppController::snoozeInboxItem(const QString& itemId, int hours) {
  ensureInboxLoaded();
  const QDateTime until = QDateTime::currentDateTimeUtc().addSecs(static_cast<qint64>(qMax(1, hours)) * 3600);
  if(!m_inbox.snooze(itemId, until)) {
    return false;
  }
  saveInbox();
  emit inboxChanged();
  return true;
}

bool AppController::unsnoozeInboxItem(const QString& itemId) {
  ensureInboxLoaded();
  if(!m_inbox.clearSnooze(itemId)) {
    return false;
  }
  saveInbox();
  emit inboxChanged();
  return true;
}

void AppController::replyToInboxItem(const QString& itemId, const QString& body) {
  ensureInboxLoaded();
  for(const heap::integrations::InboxItem& it : m_inbox.items()) {
    if(it.id != itemId) {
      continue;
    }
    const QString instId = it.instanceId.isEmpty() ? it.source : it.instanceId;
    if(!trackerCommentWriteEnabled(instId)) {
      emit toast(tr_("inbox.writeDisabled"), QStringLiteral("warning"));
      return;
    }
    if(!it.taskId.isEmpty()) {
      postTrackerComment(it.taskId, body);
      markInboxItemRead(itemId);
      return;
    }
    if(it.externalId.isEmpty()) {
      return;
    }
    for(const auto& provider : m_syncProviders) {
      if(provider && provider->id() == instId && provider->canPostComments()) {
        auto* guard = new QObject(this);
        connect(provider.get(),
                &heap::integrations::IntegrationProvider::commentPosted,
                guard,
                [this, guard, itemId](const QString&, const QString&, bool ok, const QString& err, const heap::integrations::ExternalComment&) {
                  guard->deleteLater();
                  if(ok) {
                    markInboxItemRead(itemId);
                    emit toast(tr_("inbox.replySent"), QStringLiteral("success"));
                  } else {
                    emit toast(providerReason(err), QStringLiteral("error"));
                  }
                });
        provider->postComment(it.externalId, it.project, body);
        return;
      }
    }
    return;
  }
}

QString AppController::createTaskFromInboxItem(const QString& itemId) {
  ensureInboxLoaded();
  for(const heap::integrations::InboxItem& it : m_inbox.items()) {
    if(it.id != itemId) {
      continue;
    }
    if(!it.taskId.isEmpty() && m_tasks.indexOfId(it.taskId) >= 0) {
      return it.taskId;
    }
    Task t;
    t.id = mintTaskId(taskIdPrefix());
    t.title = it.externalId.isEmpty() ? it.title : QStringLiteral("%1: %2").arg(it.externalId, it.title);
    t.desc = it.snippet;
    t.status = QStringLiteral("todo");
    t.priority = QStringLiteral("P2");
    t.externalUrl = it.url;
    t.externalProvider = it.instanceId;
    t.externalId = it.externalId;
    t.externalMeta.project = it.project;
    m_tasks.upsert(t);
    scheduleSave();
    emit inboxChanged();
    return t.id;
  }
  return {};
}

// ───────────────────────── Opt-in Write-Back Switches ─────────────────────────

bool AppController::trackerCanPostComments(const QString& providerId) const {
  const auto* d = heap::integrations::findDescriptor(providerId);
  return d != nullptr && (!d->postCommentPathTemplate.isEmpty() || d->bespokeCommentWrite);
}

bool AppController::trackerCommentWriteEnabled(const QString& providerId) const {
  return trackerCanPostComments(providerId) && boolFlag(settingsMap(), providerId, QStringLiteral("writeComments"), false);
}

bool AppController::taskCommentWriteEnabled(const QString& taskId) const {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return false;
  }
  return trackerCommentWriteEnabled(m_tasks.items().at(row).externalProvider);
}

void AppController::setTrackerCommentWriteEnabled(const QString& providerId, bool enabled) {
  setIntegrationField(providerId, QStringLiteral("writeComments"), enabled);
}

void AppController::postTrackerComment(const QString& taskId, const QString& body) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    emit trackerCommentPosted(taskId, false, QStringLiteral("unknown task"));
    return;
  }
  const Task& t = m_tasks.items().at(row);
  const QString providerId = t.externalProvider;
  if(!trackerCommentWriteEnabled(providerId)) {
    emit trackerCommentPosted(taskId, false, tr_("inbox.writeDisabled"));
    return;
  }
  if(body.trimmed().isEmpty()) {
    emit trackerCommentPosted(taskId, false, QStringLiteral("empty comment"));
    return;
  }
  const QString externalId = t.externalId;
  const QString project = t.externalMeta.project;
  ensureFreshToken(providerId, [this, taskId, providerId, externalId, project, body]() {
    for(const auto& provider : m_syncProviders) {
      if(!provider || provider->id() != providerId) {
        continue;
      }
      auto* guard = new QObject(this);
      connect(provider.get(),
              &heap::integrations::IntegrationProvider::commentPosted,
              guard,
              [this, guard, taskId, externalId](
                  const QString& id, const QString&, bool ok, const QString& error, const heap::integrations::ExternalComment&) {
                if(id != externalId) {
                  return;
                }
                guard->deleteLater();
                if(ok) {
                  clearTaskCommentDraft(taskId);
                  fetchTicketComments(taskId);
                  emit toast(tr_("inbox.replySent"), QStringLiteral("success"));
                } else {
                  emit toast(providerReason(error), QStringLiteral("error"));
                }
                emit trackerCommentPosted(taskId, ok, ok ? QString() : providerReason(error));
              });
      provider->postComment(externalId, project, body);
      return;
    }
    emit trackerCommentPosted(taskId, false, tr_("ticket.notConnected"));
  });
}

bool AppController::trackerCanCreateIssue(const QString& providerId) const {
  const auto* d = heap::integrations::findDescriptor(providerId);
  return d != nullptr && (!d->createIssuePathTemplate.isEmpty() || d->bespokeCreateIssue);
}

bool AppController::trackerCreateIssueEnabled(const QString& providerId) const {
  return trackerCanCreateIssue(providerId) && boolFlag(settingsMap(), providerId, QStringLiteral("writeCreate"), false);
}

void AppController::setTrackerCreateIssueEnabled(const QString& providerId, bool enabled) {
  setIntegrationField(providerId, QStringLiteral("writeCreate"), enabled);
}

void AppController::createIssueInTracker(const QString& providerId,
                                         const QString& project,
                                         const QString& title,
                                         const QString& body,
                                         const QString& parentId,
                                         const QStringList& labels,
                                         const QString& priority) {
  if(!trackerCreateIssueEnabled(providerId)) {
    emit trackerIssueCreated(providerId, false, tr_("inbox.writeDisabled"), QString(), QString());
    return;
  }
  ensureFreshToken(providerId, [this, providerId, project, title, body, parentId, labels, priority]() {
    for(const auto& provider : m_syncProviders) {
      if(!provider || provider->id() != providerId) {
        continue;
      }
      auto* guard = new QObject(this);
      connect(provider.get(),
              &heap::integrations::IntegrationProvider::issueCreated,
              guard,
              [this, guard, providerId](const QString&, bool ok, const QString& error, const QString& extId, const QString& url) {
                guard->deleteLater();
                if(ok) {
                  toastAndLog(tr_("tracker.create.done").arg(extId), QStringLiteral("sync"), {}, QStringLiteral("settings:integrations"));
                  syncProviderNow(providerId);
                } else {
                  emit toast(providerReason(error), QStringLiteral("error"));
                }
                emit trackerIssueCreated(providerId, ok, ok ? QString() : providerReason(error), extId, url);
              });
      provider->createIssue(project, title, body, parentId, labels, priority);
      return;
    }
    emit trackerIssueCreated(providerId, false, tr_("ticket.notConnected"), QString(), QString());
  });
}

bool AppController::trackerCanLogWork(const QString& providerId) const {
  return heap::integrations::providerTypeOf(providerId) == QLatin1String("jira");
}

bool AppController::trackerWorklogWriteEnabled(const QString& providerId) const {
  return trackerCanLogWork(providerId) && boolFlag(settingsMap(), providerId, QStringLiteral("writeWorklog"), false);
}

void AppController::setTrackerWorklogWriteEnabled(const QString& providerId, bool enabled) {
  setIntegrationField(providerId, QStringLiteral("writeWorklog"), enabled);
}

void AppController::pushTaskWorklog(const QString& taskId, qint64 seconds, const QString& comment) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    emit trackerWorklogPushed(taskId, false, QStringLiteral("unknown task"));
    return;
  }
  const Task& t = m_tasks.items().at(row);
  const QString providerId = t.externalProvider;
  if(!trackerWorklogWriteEnabled(providerId)) {
    emit trackerWorklogPushed(taskId, false, tr_("inbox.writeDisabled"));
    return;
  }
  const QString externalId = t.externalId;
  const qint64 secs = seconds > 0 ? seconds : t.trackedSeconds;
  ensureFreshToken(providerId, [this, taskId, providerId, externalId, secs, comment]() {
    for(const auto& provider : m_syncProviders) {
      if(!provider || provider->id() != providerId) {
        continue;
      }
      auto* guard = new QObject(this);
      connect(provider.get(),
              &heap::integrations::IntegrationProvider::workLogged,
              guard,
              [this, guard, taskId, externalId](const QString& id, bool ok, const QString& error) {
                if(id != externalId) {
                  return;
                }
                guard->deleteLater();
                emit trackerWorklogPushed(taskId, ok, ok ? QString() : providerReason(error));
              });
      provider->logWork(externalId, secs, QDateTime::currentDateTimeUtc().addSecs(-secs), comment);
      return;
    }
    emit trackerWorklogPushed(taskId, false, tr_("ticket.notConnected"));
  });
}

bool AppController::trackerCanUploadAttachment(const QString& providerId) const {
  return heap::integrations::providerTypeOf(providerId) == QLatin1String("jira");
}

bool AppController::trackerAttachmentWriteEnabled(const QString& providerId) const {
  return trackerCanUploadAttachment(providerId) && boolFlag(settingsMap(), providerId, QStringLiteral("writeAttachments"), false);
}

void AppController::setTrackerAttachmentWriteEnabled(const QString& providerId, bool enabled) {
  setIntegrationField(providerId, QStringLiteral("writeAttachments"), enabled);
}

void AppController::uploadTrackerAttachment(const QString& taskId, const QString& filePath) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    emit trackerAttachmentUploaded(taskId, false, QStringLiteral("unknown task"));
    return;
  }
  const Task& t = m_tasks.items().at(row);
  const QString providerId = t.externalProvider;
  if(!trackerAttachmentWriteEnabled(providerId)) {
    emit trackerAttachmentUploaded(taskId, false, tr_("inbox.writeDisabled"));
    return;
  }
  const QString externalId = t.externalId;
  const QString fileName = QFileInfo(filePath).fileName();
  ensureFreshToken(providerId, [this, taskId, providerId, externalId, filePath, fileName]() {
    for(const auto& provider : m_syncProviders) {
      if(!provider || provider->id() != providerId) {
        continue;
      }
      auto* guard = new QObject(this);
      connect(provider.get(),
              &heap::integrations::IntegrationProvider::attachmentUploaded,
              guard,
              [this, guard, taskId, externalId](const QString& id, bool ok, const QString& error, const QJsonObject& att) {
                if(id != externalId) {
                  return;
                }
                guard->deleteLater();
                if(ok && !att.isEmpty()) {
                  const int at = m_tasks.indexOfId(taskId);
                  if(at >= 0) {
                    Task task = m_tasks.items().at(at);
                    QJsonArray files = task.externalMeta.details.value(QStringLiteral("attachments")).toArray();
                    files.append(QJsonObject{{QStringLiteral("id"), att.value(QStringLiteral("id")).toVariant().toString()},
                                             {QStringLiteral("name"), att.value(QStringLiteral("filename")).toString()},
                                             {QStringLiteral("mime"), att.value(QStringLiteral("mimeType")).toString()},
                                             {QStringLiteral("size"), att.value(QStringLiteral("size")).toDouble(-1)}});
                    task.externalMeta.details.insert(QStringLiteral("attachments"), files);
                    m_tasks.upsert(task);
                    scheduleSave();
                  }
                }
                emit trackerAttachmentUploaded(taskId, ok, ok ? QString() : providerReason(error));
              });
      provider->uploadAttachment(externalId, filePath, fileName);
      return;
    }
    emit trackerAttachmentUploaded(taskId, false, tr_("ticket.notConnected"));
  });
}

void AppController::downloadTrackerAttachment(const QString& taskId, const QString& attachmentId, const QString& fileName) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    emit trackerAttachmentDownloaded(taskId, QString(), QStringLiteral("unknown task"));
    return;
  }
  const Task& t = m_tasks.items().at(row);
  const QString providerId = t.externalProvider;
  const QString safeName = QFileInfo(fileName).fileName();
  const QString dir = heap::paths::dataDir() + QStringLiteral("/attachments/files");
  QDir().mkpath(dir);
  const QString dest = dir + QLatin1Char('/') + attachmentId + QLatin1Char('-') + (safeName.isEmpty() ? QStringLiteral("file") : safeName);
  if(QFile::exists(dest)) {
    QDesktopServices::openUrl(QUrl::fromLocalFile(dest));
    emit trackerAttachmentDownloaded(taskId, dest, QString());
    return;
  }
  ensureFreshToken(providerId, [this, taskId, providerId, attachmentId, safeName, dest]() {
    for(const auto& provider : m_syncProviders) {
      if(!provider || provider->id() != providerId) {
        continue;
      }
      auto* guard = new QObject(this);
      connect(provider.get(),
              &heap::integrations::IntegrationProvider::attachmentFetched,
              guard,
              [this, guard, taskId, attachmentId, dest](const QString& id, const QByteArray& bytes, const QString& error) {
                if(id != attachmentId) {
                  return;
                }
                guard->deleteLater();
                if(!error.isEmpty() || bytes.isEmpty()) {
                  emit trackerAttachmentDownloaded(taskId, QString(), providerReason(error.isEmpty() ? QStringLiteral("empty file") : error));
                  return;
                }
                QFile out(dest);
                if(!out.open(QIODevice::WriteOnly)) {
                  emit trackerAttachmentDownloaded(taskId, QString(), QStringLiteral("cannot save file"));
                  return;
                }
                out.write(bytes);
                out.close();
                QDesktopServices::openUrl(QUrl::fromLocalFile(dest));
                emit trackerAttachmentDownloaded(taskId, dest, QString());
              });
      provider->fetchAttachment(attachmentId, safeName);
      return;
    }
    emit trackerAttachmentDownloaded(taskId, QString(), tr_("ticket.notConnected"));
  });
}

bool AppController::trackerInboxReadWriteEnabled(const QString& providerId) const {
  return boolFlag(settingsMap(), providerId, QStringLiteral("writeInboxRead"), false);
}

void AppController::setTrackerInboxReadWriteEnabled(const QString& providerId, bool enabled) {
  setIntegrationField(providerId, QStringLiteral("writeInboxRead"), enabled);
}

// ───────────────────────── Multi-instance Support ─────────────────────────

QVariantList AppController::integrationInstances() const {
  const QVariantMap integrations = settingsMap().value(QStringLiteral("integrations")).toMap();
  QVariantList out;
  for(auto it = integrations.constBegin(); it != integrations.constEnd(); ++it) {
    if(it.value().typeId() != QMetaType::QVariantMap) {
      continue;
    }
    const QString instId = it.key();
    const QString type = heap::integrations::providerTypeOf(instId);
    const auto* d = heap::integrations::findDescriptor(type);
    if(!d) {
      continue;
    }
    const QVariantMap cfg = it.value().toMap();
    QVariantMap m;
    m.insert(QStringLiteral("instanceId"), instId);
    m.insert(QStringLiteral("providerType"), type);
    m.insert(QStringLiteral("name"), d->displayName);
    m.insert(QStringLiteral("label"), cfg.value(QStringLiteral("instanceLabel")).toString());
    m.insert(QStringLiteral("connected"), cfg.value(QStringLiteral("connected"), false).toBool());
    m.insert(QStringLiteral("enabled"), cfg.value(QStringLiteral("enabled"), true).toBool());
    m.insert(QStringLiteral("multiInstance"), instId != type);
    out.append(m);
  }
  return out;
}

QString AppController::addIntegrationInstance(const QString& providerType, const QString& label) {
  const auto* d = heap::integrations::findDescriptor(providerType);
  if(!d || d->kind == heap::integrations::ProviderKind::Directory) {
    return {};
  }
  const QString slug = sanitizeInstanceSlug(label);
  const QString base = providerType + QLatin1Char('@') + (slug.isEmpty() ? QStringLiteral("2") : slug);
  QVariantMap integrations = settingsMap().value(QStringLiteral("integrations")).toMap();
  QString instId = base;
  int n = 2;
  while(integrations.contains(instId)) {
    instId = base + QLatin1Char('-') + QString::number(n++);
  }
  setIntegrationFields(instId, {{QStringLiteral("instanceLabel"), label.trimmed().isEmpty() ? instId : label.trimmed()},
                                {QStringLiteral("connected"), false},
                                {QStringLiteral("enabled"), true}});
  return instId;
}

bool AppController::removeIntegrationInstance(const QString& instanceId) {
  const QString type = heap::integrations::providerTypeOf(instanceId);
  if(instanceId == type || instanceId.isEmpty()) {
    return false;
  }
  QVariantMap settings = settingsMap();
  QVariantMap integrations = settings.value(QStringLiteral("integrations")).toMap();
  if(!integrations.contains(instanceId)) {
    return false;
  }
  if(m_secretStore) {
    m_secretStore->remove(instanceId, QStringLiteral("token"));
    m_secretStore->remove(instanceId, QStringLiteral("refreshToken"));
    m_secretStore->remove(instanceId, QStringLiteral("clientSecret"));
  }
  integrations.remove(instanceId);
  settings.insert(QStringLiteral("integrations"), integrations);
  m_appSettingsJson = QJsonDocument(QJsonObject::fromVariantMap(settings)).toJson(QJsonDocument::Compact);
  emit appSettingsJsonChanged();
  scheduleSave();
  return true;
}
