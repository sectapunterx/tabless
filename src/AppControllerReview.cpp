#include "AppController.h"
#include "ReviewReceipt.h"
#include "ReviewSummary.h"

#include "git/MrThreads.h"
#include "integrations/CiNotify.h"
#include "integrations/ProviderMessage.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrackerConnections.h"
#include "markdown/JiraWiki.h"
#include "net/FeatureGate.h"

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QPointer>
#include <QSettings>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <memory>

using heap::integrations::providerMessage;
using heap::integrations::RequestStage;

namespace {
// A forge avatar is optional. Do not send corporate identities to a third
// party avatar service, use credentials or accept an arbitrary image origin.
QString reviewAvatar(const QString& request, const QString& value) {
  if(value.isEmpty() || heap::net::FeatureGate::instance().isPaused(heap::net::features::trackerImages())) {
    return {};
  }
  const QUrl origin(request);
  const auto url = origin.resolved(QUrl(value, QUrl::StrictMode)).adjusted(QUrl::NormalizePathSegments);
  if(!url.isValid() || url.host().isEmpty() || !url.userInfo().isEmpty() || url.hasFragment()) {
    return {};
  }
  const bool https = url.scheme() == QStringLiteral("https");
  const bool localFixture = url.scheme() == QStringLiteral("http") && url.host() == QStringLiteral("127.0.0.1");
  const bool sameHost = (https || localFixture) && origin.scheme() == url.scheme() && origin.host() == url.host() &&
                        origin.port(443) == url.port(443) && url.path().contains(QStringLiteral("/uploads/"));
  const bool github = origin.host() == QStringLiteral("github.com") && https && url.port(443) == 443 &&
                      url.host() == QStringLiteral("avatars.githubusercontent.com") && url.path().startsWith(QStringLiteral("/u/"));
  return sameHost || github ? url.toString(QUrl::FullyEncoded) : QString();
}

// A detached draft has no live target. The key permits deleting only this
// exact copy after confirmation, even when two projects have the same thread.
QString localDraftKey(const QString& taskId, quint64 epoch, const QString& address, const QJsonObject& saved) {
  const QJsonArray version{taskId, QString::number(epoch), address, saved};
  const auto bytes = QJsonDocument(version).toJson(QJsonDocument::Compact);
  return QStringLiteral("local:") + QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}

// While composing a replacement, selecting all and deleting the text
// must not discard the only record of a possibly accepted reply.
QJsonObject visibleDraft(QJsonObject saved) {
  const auto pending = saved.value(saved.contains("pendingLine") ? "pendingLine" : "pendingReply").toObject();
  if(saved.value("body").toString().isEmpty() && !pending.isEmpty()) {
    saved.insert("body", pending.value("body"));
    saved.insert("head", pending.value("head"));
  }
  return saved;
}

}  // namespace

QString AppController::draftAddress(const QString& profile, const QString& scope, const QString& url, const QString& thread) {
  return QString::fromUtf8(QJsonDocument(QJsonArray{profile, scope, url, thread}).toJson(QJsonDocument::Compact));
}

// Drafts belong to the original profile, account and review URL, not to
// the current diff. A rebase can remove both the line and its discussion.
int AppController::reviewDraftsAt(const QString& taskId, const ReviewSource& src, QVariantList* rows) const {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return 0;
  }
  const auto& task = m_tasks.items().at(row);
  const auto& drafts = task.local.reviewDrafts;
  if(drafts.isEmpty()) {
    return 0;
  }
  // The Jira card survives a full pull that no longer includes its MR.
  // Resolve addresses against the active accounts only, independently of
  // the current selection, the network and any permission to publish.
  QHash<QString, QString> providers;
  QHash<QString, QString> owners;
  QString live;
  bool canPrepareSummary = false;
  for(const auto& provider : {QStringLiteral("gitlab"), QStringLiteral("github")}) {
    if(task.externalProvider != QLatin1String("jira") && task.externalProvider != provider) {
      continue;
    }
    const auto cfg = integrationConfig(provider);
    const auto profile = cfg.value(QStringLiteral("profileId")).toString();
    const auto scope = scopeFingerprintFor(provider);
    if((!profile.isEmpty() && profile != activeProfileId()) || scope.isEmpty()) {
      continue;
    }
    const auto owner = heap::integrations::connections::accountScope(provider, cfg, scope);
    providers.insert(owner, provider);
    owners.insert(owner, owner);
    owners.insert(scope, owner);  // pre-account addresses require the original pull scope
    if(src.found && src.provider == provider && src.scope == scope) {
      live = owner;
      canPrepareSummary = provider == QLatin1String("github") && cfg.value("connected").toBool() && cfg.value("enabled", true).toBool() &&
                          cfg.value("writeComments").toBool() && src.details.value("state").toString() == QLatin1String("open");
    }
  }
  int count = 0;
  for(auto it = drafts.constBegin(); it != drafts.constEnd(); ++it) {
    const auto address = QJsonDocument::fromJson(it.key().toUtf8()).array();
    if(address.size() != 4 || !address.at(3).isString() || address.at(0).toString() != activeProfileId()) {
      continue;
    }
    const auto original = address.at(1).toString();
    const auto owner = owners.value(original);
    const auto url = address.at(2).toString();
    const auto thread = address.at(3).toString();
    if(owner.isEmpty() || url.isEmpty() || (owner != original && drafts.contains(draftAddress(activeProfileId(), owner, url, thread)))) {
      continue;
    }
    const auto saved = visibleDraft(it.value().toObject());
    if(saved.value("body").toString().isEmpty()) {
      continue;
    }
    const bool summary = heap::review::summary::isSummary(thread);
    if(summary && canPrepareSummary && owner == live && url == src.url) {
      // The confirmation restores an attached summary. If any member is
      // missing, moved or awaiting verification, keep the body accessible
      // as an independent local draft with no publication destination.
      const auto group = heap::review::summary::address(thread);
      const auto members = group.isEmpty() ? QJsonArray{} : group.at(4).toArray();
      const auto& gate = heap::net::FeatureGate::instance();
      if(!members.isEmpty() && group.first() == saved.value("head") && group.first() == src.details.value("headSha") &&
         group.at(3) == src.details.value("targetBranch") && !gate.isPaused(heap::net::features::mrThreads()) &&
         !gate.isPaused(heap::net::features::edit(src.provider)) &&
         std::all_of(members.constBegin(), members.constEnd(), [&](const auto& member) {
           const auto current = draftAddress(activeProfileId(), owner, url, member.toString());
           const auto addressKey = drafts.contains(current) ? current : draftAddress(activeProfileId(), src.scope, url, member.toString());
           const auto line = drafts.value(addressKey).toObject();
           return heap::review::summary::sameVersion(group, line) && !line.value("body").toString().trimmed().isEmpty() &&
                  line.value("pendingLine").toObject().isEmpty();
         })) {
        continue;
      }
    }
    ++count;
    if(!rows) {
      continue;
    }
    QVariantMap draft{{"thread", thread},
                      {"body", saved.value("body").toString()},
                      {"head", saved.value("head").toString()},
                      {"page", saved.value("page").toInt()}};
    if(summary) {
      draft["summary"] = true;
    }
    if(!saved.value("pendingReply").toObject().isEmpty()) {
      draft["uncertain"] = true;
    }
    if(owner != live || url != src.url) {
      draft["localKey"] = localDraftKey(taskId, m_ciEpoch, it.key(), it.value().toObject());
      draft["account"] = trackerConnectionLabel(providers.value(owner));
      draft["url"] = url;
    }
    if(thread.startsWith(QLatin1String("line:"))) {
      const auto line = QJsonDocument::fromJson(thread.mid(5).toUtf8()).array();
      const auto start = line.size() == 4 ? line.at(3).toInt() : 0;
      if((line.size() == 3 || (line.size() == 4 && start > 0 && start < line.at(2).toInt())) && !line.at(0).toString().isEmpty() &&
         line.at(2).toInt() > 0 && (line.at(1).toString() == QLatin1String("LEFT") || line.at(1).toString() == QLatin1String("RIGHT"))) {
        draft["path"] = line.at(0).toString();
        draft["side"] = line.at(1).toString();
        draft["line"] = line.at(2).toInt();
        draft["startLine"] = start;
        for(const auto* name : {"base", "start", "target", "oldPath"}) {
          draft[QLatin1String(name)] = saved.value(QLatin1String(name)).toString();
        }
        const auto attempt = saved.value("pendingLine").toObject();
        if(!attempt.isEmpty()) {
          draft["uncertain"] = true;
          draft["receipt"] = attempt.value("id").toString();
          draft["checked"] = attempt.value("checked").toBool();
          draft["pendingBody"] = attempt.value("body").toString();
        }
      }
    }
    rows->append(draft);
  }
  return count;
}

QVariantList AppController::reviewDraftsForTarget(const QString& taskId, const QString& targetKey) const {
  if(targetKey.isEmpty() || targetKey != reviewTarget(taskId).value(QStringLiteral("key")).toString()) {
    return {};
  }
  QVariantList rows;
  reviewDraftsAt(taskId, reviewSourceOf(taskId), &rows);
  return rows;
}

QVariantMap AppController::reviewDraft(const QString& taskId, const QString& targetKey, const QString& threadId) const {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || targetKey.isEmpty() || targetKey != reviewTarget(taskId).value(QStringLiteral("key")).toString()) {
    return {};
  }
  const auto src = reviewSourceOf(taskId);
  if(!src.found || src.scope.isEmpty() || !trackerMatchesScope(src.provider, src.scope)) {
    return {};
  }
  const auto cfg = integrationConfig(src.provider);
  const auto profile = cfg.value(QStringLiteral("profileId")).toString();
  if(!profile.isEmpty() && profile != activeProfileId()) {
    return {};
  }
  const auto owner = heap::integrations::connections::accountScope(src.provider, cfg, src.scope);
  const auto& drafts = m_tasks.items().at(row).local.reviewDrafts;
  const auto address = draftAddress(activeProfileId(), owner, src.url, threadId);
  const auto legacy = draftAddress(activeProfileId(), src.scope, src.url, threadId);
  return visibleDraft(drafts.value(drafts.contains(address) ? address : legacy).toObject()).toVariantMap();
}

void AppController::saveReviewDraft(const QString& taskId,
                                    const QString& targetKey,
                                    const QString& threadId,
                                    const QString& head,
                                    const QString& body,
                                    int page,
                                    const QVariantMap& position) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || targetKey.isEmpty()) {
    return;
  }
  const auto src = reviewSourceOf(taskId);
  if(targetKey.startsWith(QLatin1String("local:"))) {
    if(!body.isEmpty() || !head.isEmpty()) {
      return;
    }
    QVariantList rows;
    reviewDraftsAt(taskId, src, &rows);
    const bool available = std::any_of(rows.cbegin(), rows.cend(), [&](const QVariant& value) {
      const auto item = value.toMap();
      return item.value("localKey").toString() == targetKey && item.value("thread").toString() == threadId;
    });
    if(!available) {
      return;
    }
    Task task = m_tasks.items().at(row);
    auto& drafts = task.local.reviewDrafts;
    for(auto it = drafts.constBegin(); it != drafts.constEnd(); ++it) {
      if(localDraftKey(taskId, m_ciEpoch, it.key(), it.value().toObject()) == targetKey) {
        drafts.remove(it.key());
        m_tasks.setMessageDrafts(task.id, task.local);
        bumpMrRevision();
        scheduleSave();
        return;
      }
    }
    return;
  }
  if(!src.found || src.scope.isEmpty() || targetKey != reviewTarget(taskId).value(QStringLiteral("key")).toString() ||
     !trackerMatchesScope(src.provider, src.scope)) {
    return;
  }
  const auto cfg = integrationConfig(src.provider);
  const auto profile = cfg.value(QStringLiteral("profileId")).toString();
  if(!profile.isEmpty() && profile != activeProfileId()) {
    return;
  }
  const auto owner = heap::integrations::connections::accountScope(src.provider, cfg, src.scope);
  const auto address = draftAddress(activeProfileId(), owner, src.url, threadId);
  const auto legacy = draftAddress(activeProfileId(), src.scope, src.url, threadId);
  Task task = m_tasks.items().at(row);
  auto& drafts = task.local.reviewDrafts;
  const auto previousCount = drafts.size();
  if(!drafts.contains(address) && drafts.contains(legacy)) {
    drafts.insert(address, drafts.take(legacy));
  }
  const auto previous = drafts.value(address).toObject();
  const bool summary = heap::review::summary::isSummary(threadId);
  if(summary && !body.isEmpty()) {
    const auto group = heap::review::summary::address(threadId);
    if(src.provider != QLatin1String("github") || group.isEmpty() || group.first().toString() != head) {
      return;
    }
    if(previous.value("body").toString() == body && previous.value("head").toString() == head &&
       !previous.value("summaryId").toString().isEmpty()) {
      return;
    }
  }
  const auto pending = previous.value("pendingReply").toObject();
  const auto sentLine = previous.value("pendingLine").toObject();
  if(!sentLine.isEmpty() && body.isEmpty()) {
    // A field clear or an old QML instance cannot unlock a lost POST.
    // Only the explicit receipt check or manual resolution can do that.
    return;
  }
  if(body.isEmpty() && (head.isEmpty() || pending.isEmpty())) {
    if(!drafts.contains(address)) {
      return;
    }
    drafts.remove(address);
  } else {
    QJsonObject draft{{QStringLiteral("head"), head}, {QStringLiteral("body"), body}};
    if(summary) {
      // Each actual edit is a new revision. A late receipt from the old
      // selection must never delete a retyped or subsequently edited body.
      draft.insert("summaryId", QUuid::createUuid().toString(QUuid::WithoutBraces));
    }
    if(!pending.isEmpty()) {
      draft.insert("pendingReply", pending);
    }
    if(!sentLine.isEmpty()) {
      draft.insert("pendingLine", sentLine);
    }
    if(page > 0 && threadId.startsWith(QLatin1String("line:"))) {
      draft.insert(QStringLiteral("page"), page);
      for(const auto* field : {"base", "start", "target", "oldPath"}) {
        const auto name = QLatin1String(field);
        if(position.contains(name)) {
          draft.insert(name, position.value(name).toString());
        } else if(previous.value("head").toString() == head && previous.contains(name)) {
          draft.insert(name, previous.value(name));
        }
      }
    }
    if(drafts.value(address).toObject() == draft) {
      return;
    }
    drafts.insert(address, draft);
  }
  m_tasks.setMessageDrafts(task.id, task.local);
  if(previousCount != drafts.size()) {
    bumpMrRevision();
  }
  scheduleSave();
}

// The inbox stores notification addresses, never conversation bodies. Join
// those addresses to already fetched notes only while the user is reading
// the queue. An older revision must not borrow a newer comment or author.
QVariantMap AppController::inboxThreadContext() const {
  QVariantMap result;
  if(!m_threadWatch || !mrThreadsOn() || m_inboxItems.isEmpty()) {
    return result;
  }
  QHash<QString, QHash<QString, QVariantMap>> wanted;
  for(const auto& item : m_inboxItems) {
    const auto row = item.toMap();
    if(row.value(QStringLiteral("kind")).toString() == QLatin1String("thread")) {
      wanted[row.value(QStringLiteral("subject")).toString()].insert(row.value(QStringLiteral("thread")).toString(), row);
    }
  }
  if(wanted.isEmpty()) {
    return result;
  }
  const auto profile = activeProfileId();
  for(const auto& request : m_threadMrs) {
    if(request.profileId != profile || request.scope.isEmpty()) {
      continue;
    }
    const auto byId = wanted.constFind(heap::ci::keyOf(request.url));
    if(byId == wanted.cend()) {
      continue;
    }
    const auto facts = m_threadWatch->factsFor(request.url);
    for(const auto& thread : facts.threads) {
      const auto item = byId->constFind(thread.id);
      if(item == byId->cend() || thread.notes.isEmpty() || item->value(QStringLiteral("scope")).toString() != request.scope ||
         item->value(QStringLiteral("provider")).toString() != request.provider) {
        continue;
      }
      const auto& note = thread.notes.constLast();
      if(note.id != item->value(QStringLiteral("revision")).toString() || note.id.isEmpty()) {
        continue;
      }
      result.insert(item->value(QStringLiteral("id")).toString(),
                    QVariantMap{{QStringLiteral("text"), note.body.left(768)},
                                {QStringLiteral("login"), note.author},
                                {QStringLiteral("name"), note.displayName},
                                {QStringLiteral("avatar"), reviewAvatar(request.url, note.avatar)},
                                {QStringLiteral("at"), note.at}});
    }
  }
  return result;
}

QVariantList AppController::reviewConversations(const QString& taskId) const {
  if(!m_threadWatch || !mrThreadsOn()) {
    return {};
  }
  const auto url = mrUrlForTask(taskId);
  if(url.isEmpty()) {
    return {};
  }
  const auto facts = m_threadWatch->factsFor(url);
  QVariantList result;
  if(!facts.ok) {
    return result;
  }
  for(const auto& thread : facts.threads) {
    if(thread.notes.isEmpty()) {
      continue;
    }
    QVariantList notes;
    for(const auto& n : thread.notes) {
      notes.append(QVariantMap{{QStringLiteral("id"), n.id},
                               {QStringLiteral("author"), n.author},
                               {QStringLiteral("displayName"), n.displayName},
                               {QStringLiteral("email"), n.email},
                               {QStringLiteral("avatar"), reviewAvatar(url, n.avatar)},
                               {QStringLiteral("body"), n.body},
                               {QStringLiteral("markdown"), heap::md::markdownForTextItem(n.body)},
                               {QStringLiteral("at"), n.at}});
    }
    QString place = thread.path;
    if(thread.line > 0) {
      place += QChar(':');
      if(thread.startLine > 0) {
        place += QString::number(thread.startLine) + QChar(0x2013);
      }
      place += QString::number(thread.line);
    }
    result.append(QVariantMap{{QStringLiteral("id"), thread.id},
                              {QStringLiteral("place"), place},
                              {QStringLiteral("path"), thread.path},
                              {QStringLiteral("line"), thread.line},
                              {QStringLiteral("startLine"), thread.startLine},
                              {QStringLiteral("side"), thread.side},
                              {QStringLiteral("diffHead"), thread.diffHead},
                              {QStringLiteral("reviewHead"), facts.head},
                              {QStringLiteral("hunk"), thread.hunk},
                              {QStringLiteral("originalLine"), thread.originalLine},
                              {QStringLiteral("originalStartLine"), thread.originalStartLine},
                              {QStringLiteral("outdated"), thread.outdated},
                              {QStringLiteral("notes"), notes},
                              {QStringLiteral("count"), thread.noteCount},
                              {QStringLiteral("before"), thread.before},
                              {QStringLiteral("last"), thread.notes.last().id},
                              {QStringLiteral("lastStamp"), thread.lastStamp},
                              {QStringLiteral("resolved"), thread.resolved},
                              {QStringLiteral("resolvable"), thread.resolvable},
                              {QStringLiteral("resolve"), thread.canResolve},
                              {QStringLiteral("reopen"), thread.canReopen},
                              {QStringLiteral("reply"), thread.canReply}});
  }
  return result;
}

void AppController::fetchReviewHistory(
    const QString& taskId, const QString& targetKey, const QString& thread, const QString& last, const QString& before) {
  const auto head = reviewTarget(taskId).value(QStringLiteral("head")).toString();
  const auto current = [this, taskId, targetKey, head, thread, last]() {
    const auto now = reviewTarget(taskId);
    if(targetKey.isEmpty() || !mrThreadsOn() || !now.value(QStringLiteral("connected")).toBool() ||
       now.value(QStringLiteral("provider")).toString() != QLatin1String("github") ||
       now.value(QStringLiteral("key")).toString() != targetKey || now.value(QStringLiteral("moved")).toBool() || head.isEmpty() ||
       now.value(QStringLiteral("head")).toString() != head) {
      return false;
    }
    // Validate the cursor's owner without constructing every author's card
    // and formatting thousands of unrelated notes before and after the read.
    if(!m_threadWatch) {
      return false;
    }
    const auto facts = m_threadWatch->factsFor(mrUrlForTask(taskId));
    if(!facts.ok || (!facts.head.isEmpty() && facts.head != head)) {
      return false;
    }
    return std::ranges::any_of(facts.threads, [&](const auto& item) {
      return item.id == thread && !item.notes.isEmpty() && item.notes.last().id == last;
    });
  };
  if(m_reviewActions.contains(targetKey) || !current()) {
    emit reviewHistoryReady(taskId, targetKey, thread, last, before, {}, tr_("review.changed"));
    return;
  }
  m_reviewActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, taskId, targetKey, thread, last, before, current](const QJsonValue& value, const QString& error) {
    if(!m_reviewActions.remove(targetKey)) {
      return;
    }
    bumpMrRevision();
    if(!current() || !error.isEmpty()) {
      emit reviewHistoryReady(
          taskId,
          targetKey,
          thread,
          last,
          before,
          {},
          error.isEmpty() || error.startsWith(QStringLiteral("review.")) ? tr_("review.changed") : providerMessage(*this, error));
      return;
    }
    auto history = value.toObject().toVariantMap();
    auto notes = history.value(QStringLiteral("notes")).toList();
    for(auto& note : notes) {
      auto entry = note.toMap();
      entry.insert(QStringLiteral("avatar"), reviewAvatar(mrUrlForTask(taskId), entry.value(QStringLiteral("avatar")).toString()));
      entry.insert(QStringLiteral("markdown"), heap::md::markdownForTextItem(entry.value(QStringLiteral("body")).toString()));
      entry.insert(QStringLiteral("at"), QDateTime::fromString(entry.value(QStringLiteral("at")).toString(), Qt::ISODate));
      note = entry;
    }
    history.insert(QStringLiteral("notes"), notes);
    emit reviewHistoryReady(taskId, targetKey, thread, last, before, history, {});
  };
  ensureFreshToken(
      QStringLiteral("github"),
      [this, taskId, thread, last, before, current, done]() {
        if(!current()) {
          done({}, QStringLiteral("review.changed"));
          return;
        }
        reviewProvider(QStringLiteral("github"))->reviewHistory(reviewTask(reviewSourceOf(taskId)), thread, last, before, done);
      },
      [done]() {
        done({}, QStringLiteral("token refresh failed"));
      });
}

namespace {

constexpr int savedReviewLimit = 1500;

QString reviewBaselineKey(const QVariantMap& target, const QString& targetKey, const QString& branch) {
  const auto address = target.value("returnAddress").toString();
  if(targetKey.isEmpty() || target.value("key") != targetKey || address.isEmpty() || branch.isEmpty() ||
     !target.value("connected").toBool() || !target.value("open").toBool() || target.value("moved").toBool()) {
    return {};
  }
  const auto data = QJsonDocument(QJsonArray{address, branch}).toJson(QJsonDocument::Compact);
  return QString::fromLatin1(QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
}

using heap::integrations::validReviewSha;

// Persist only the digest of the local account/MR/branch address, the
// reviewed SHA and the explicit mark time. Never log or sync file contents.
bool saveReviewBaseline(QSettings& store, const QString& key, const QString& head) {
  const auto keys = store.childKeys();
  if(store.status() != QSettings::NoError) {
    return false;
  }
  QVariantMap before{{key, store.value(key)}};
  if(keys.size() >= savedReviewLimit) {
    QList<QPair<QString, QString>> entries;
    for(const auto& entry : keys) {
      if(entry != key && entry.size() == 64 && validReviewSha(entry)) {
        entries.append({store.value(entry).toStringList().value(1), entry});
      }
    }
    std::sort(entries.begin(), entries.end());
    for(qsizetype i = 0; i <= entries.size() - savedReviewLimit; ++i) {
      const auto expired = entries.at(i).second;
      before.insert(expired, store.value(expired));
      store.remove(expired);
    }
  }
  store.setValue(key, QStringList{head, QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs)});
  store.sync();
  if(store.status() == QSettings::NoError) {
    return true;
  }
  // Also roll back Qt's shared settings cache if the atomic sync failed.
  for(auto it = before.cbegin(); it != before.cend(); ++it) {
    if(it.value().isValid()) {
      store.setValue(it.key(), it.value());
    } else {
      store.remove(it.key());
    }
  }
  store.sync();
  return false;
}

}  // namespace

QVariantMap AppController::reviewBaseline(const QString& taskId, const QString& targetKey, const QString& targetBranch) const {
  const auto key = reviewBaselineKey(reviewTarget(taskId), targetKey, targetBranch);
  if(key.isEmpty()) {
    return {};
  }
  const QSettings store(dataDir() + QStringLiteral("/review-baselines.ini"), QSettings::IniFormat);
  const auto mark = store.value(key).toStringList();
  if(store.status() != QSettings::NoError || mark.size() != 2 || !validReviewSha(mark.at(0)) ||
     !QDateTime::fromString(mark.at(1), Qt::ISODateWithMs).isValid()) {
    return {};
  }
  return {{"head", mark.at(0)}, {"date", mark.at(1)}};
}

bool AppController::markReviewBaseline(const QString& taskId, const QString& targetKey, const QString& head, const QString& targetBranch) {
  const auto target = reviewTarget(taskId);
  const auto key = reviewBaselineKey(target, targetKey, targetBranch);
  const auto verified = m_verifiedReviewPages.value(targetKey);
  if(key.isEmpty() || m_storageState != QLatin1String("ok") || !validReviewSha(head) || target.value("head") != head ||
     verified.first != head || verified.second != targetBranch || m_reviewActions.contains(targetKey)) {
    return false;
  }
  QSettings store(dataDir() + QStringLiteral("/review-baselines.ini"), QSettings::IniFormat);
  return saveReviewBaseline(store, key, head);
}

void AppController::fetchReviewPage(const QString& taskId, const QString& targetKey, int page, const QVariantMap& options) {
  const auto target = reviewTarget(taskId);
  const auto provider = target.value(QStringLiteral("provider")).toString();
  const bool extra = !options.isEmpty();
  const bool snapshot = options.contains("mode");
  const auto requestId = options.value(QStringLiteral("requestId")).toString();
  // A retired connection can outlive the controller until deleteLater().
  const QPointer<AppController> owner(this);
  const auto deliver = [owner, taskId, targetKey, extra, snapshot, requestId](const QVariantMap& value, const QString& error) {
    if(!owner) {
      return;
    }
    if(snapshot) {
      emit owner->reviewRevisionReady(taskId, targetKey, requestId, value, error);
    } else if(extra) {
      emit owner->reviewFileReady(taskId, targetKey, requestId, value, error);
    } else {
      emit owner->reviewPageReady(taskId, targetKey, value, error);
    }
  };
  const auto current = [owner, taskId, targetKey, extra, requestedHead = target.value(QStringLiteral("head"))]() {
    if(!owner) {
      return false;
    }
    const auto now = owner->reviewTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("key")).toString() == targetKey &&
           now.value(QStringLiteral("head")) == requestedHead && now.value(QStringLiteral("connected")).toBool() &&
           now.value(QStringLiteral("open")).toBool() && (!extra || !now.value(QStringLiteral("moved")).toBool());
  };
  const bool since = options.value("mode").toString() == QLatin1String("since");
  const auto checkpoint =
      since ? reviewBaseline(taskId, targetKey, options.value("target").toString()).value("head").toString() : QString();
  if(!current() || m_reviewActions.contains(targetKey) ||
     (extra &&
      ((!snapshot && provider != QLatin1String("gitlab")) || requestId.isEmpty() || options.value("head") != target.value("head"))) ||
     (since && (checkpoint.isEmpty() || options.value("baseline") != checkpoint))) {
    deliver({}, tr_("review.changed"));
    return;
  }
  m_reviewActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, owner, current, taskId, targetKey, provider, extra, snapshot, page, deliver](const QJsonValue& value,
                                                                                                        const QString& error) {
    if(!owner || !m_reviewActions.remove(targetKey)) {
      return;
    }
    bumpMrRevision();
    if(!owner) {
      return;
    }
    if(!current() || !error.isEmpty()) {
      const auto message =
          error.isEmpty() ? tr_("review.changed") : providerMessage(*this, error, RequestStage::Read, QLatin1String("review."));
      deliver({}, message);
      return;
    }
    // Neither snapshots nor a single-file read can change today's MR,
    // establish a checkpoint, or refresh CI and the discussion feed.
    if(extra) {
      if(!snapshot) {
        const auto file = value.toObject();
        const auto patch = file.value("patch").toString().toUtf8();
        if(!patch.isEmpty()) {
          m_expandedReviewPatches.insert(expandedReviewKey(targetKey, page, file), new QByteArray(patch), patch.size());
        }
      }
      deliver(value.toObject().toVariantMap(), {});
      return;
    }
    auto review = reviewTask(reviewSourceOf(taskId));
    const auto head = value.toObject().value(QStringLiteral("head")).toString();
    if(m_verifiedReviewPages.size() >= savedReviewLimit && !m_verifiedReviewPages.contains(targetKey)) {
      m_verifiedReviewPages.erase(m_verifiedReviewPages.begin());
    }
    m_verifiedReviewPages.insert(targetKey, {head, value.toObject().value("target").toString()});
    if(!head.isEmpty() && review.details.value(QStringLiteral("headSha")) != head) {
      // Only a new head was observed. Do not assign the previous verdict to it.
      if(!review.details.contains(QStringLiteral("ciHead"))) {
        review.details.insert(QStringLiteral("ciHead"), review.details.value(QStringLiteral("headSha")));
      }
      review.details.insert(QStringLiteral("headSha"), head);
      applyReviewCiUpdate(provider, review, false);
    }
    if(m_threadWatch && mrThreadsOn() && value.toObject().value(QStringLiteral("page")).toInt() == 1) {
      m_threadWatch->invalidate(review.url);
      syncMrThreads();
    }
    deliver(value.toObject().toVariantMap(), {});
  };
  ensureFreshToken(
      provider,
      [owner, taskId, provider, page, current, done, options, snapshot, checkpoint]() {
        auto* forge = owner ? owner->reviewProvider(provider) : nullptr;
        if(!forge || !current()) {
          done({}, QStringLiteral("review.changed"));
          return;
        }
        const auto review = owner->reviewTask(owner->reviewSourceOf(taskId));
        if(options.isEmpty()) {
          forge->reviewPage(review, page, done);
        } else if(snapshot) {
          forge->reviewRevision(review, page, QJsonObject::fromVariantMap(options), current, done, checkpoint);
        } else {
          forge->collapsedReviewFile(review, page, QJsonObject::fromVariantMap(options), current, done);
        }
      },
      [done]() {
        done({}, QStringLiteral("token refresh failed"));
      });
}

void AppController::publishReview(const QString& taskId, const QString& targetKey, const QVariantMap& request) {
  if(request.value("action").toString() == QLatin1String("line")) {
    sendReviewLines(taskId, targetKey, request, true);
    return;
  }
  const auto target = reviewTarget(taskId);
  const auto provider = target.value(QStringLiteral("provider")).toString();
  const auto url = target.value(QStringLiteral("url")).toString();
  const auto action = request.value(QStringLiteral("action")).toString();
  const auto thread = request.value(QStringLiteral("thread")).toString();
  const auto head = request.value(QStringLiteral("head")).toString();
  const bool checking = action == QLatin1String("checkReply");
  const bool reply = action == QLatin1String("reply");
  const bool comment = reply || action == QLatin1String("comment");
  const bool general =
      action == QLatin1String("comment") || action == QLatin1String("approve") || action == QLatin1String("requestChanges");
  const bool conversation =
      provider == QLatin1String("github") && action == QLatin1String("comment") && thread == QLatin1String("conversation");
  const auto sendRight = comment ? QStringLiteral("canComment") : QStringLiteral("canReview");
  const auto right = checking ? QStringLiteral("connected") : sendRight;
  const auto current = [this, taskId, targetKey, head, right]() {
    const auto now = reviewTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("key")).toString() == targetKey && now.value(right).toBool() &&
           !head.isEmpty() && now.value(QStringLiteral("head")).toString() == head;
  };
  if((general && !thread.isEmpty() && !conversation) || heap::review::summary::isSummary(thread) || request.value("readOnly").toBool() ||
     request.contains("mode") || !current() || m_reviewActions.contains(targetKey)) {
    emit reviewFinished(taskId, targetKey, tr_("review.changed"), false);
    return;
  }
  const auto saved = reply || checking || general ? reviewDraft(taskId, targetKey, thread) : QVariantMap{};
  const auto prior = saved.value("pendingReply").toMap();
  // GitLab's approval endpoint accepts no comment. A deliberate decision
  // without publishing an existing general draft is scoped to this head.
  const bool keepDraft = request.value("keepDraft").toBool();
  if(keepDraft &&
     (request.value("keepDraft").metaType().id() != QMetaType::Bool || action != QLatin1String("approve") ||
      provider != QLatin1String("gitlab") || !thread.isEmpty() || request.value("body").metaType().id() != QMetaType::QString ||
      !request.value("body").toString().isEmpty() || saved.value("body").toString().isEmpty() || saved.value("head").toString() != head ||
      !prior.isEmpty() || saved.contains("pendingLine"))) {
    emit reviewFinished(taskId, targetKey, tr_("review.draftChanged"), false);
    return;
  }
  const auto last = request.value("last").toString();
  const auto receipt = request.value("receipt").toString();
  const bool checked = prior.value("checkedLast").toString() == last && prior.value("checkedHead").toString() == head &&
                       prior.value("checkedTarget").toString() == targetKey;
  const bool sameDraft = saved.value("body") == request.value("body") && saved.value("head").toString() == head;
  // An empty approval is valid without a draft. Never turn a comment
  // from another line, a prior version, or a stale dialog into a verdict.
  if(general && !keepDraft && (!prior.isEmpty() || ((!saved.isEmpty() || !request.value("body").toString().isEmpty()) && !sameDraft))) {
    emit reviewFinished(taskId, targetKey, tr_("review.draftChanged"), false);
    return;
  }
  if(((checking || reply) && receipt != prior.value("id").toString()) || (checking && prior.isEmpty()) ||
     (reply && (last.isEmpty() || !sameDraft || (!prior.isEmpty() && !checked)))) {
    emit reviewFinished(taskId, targetKey, tr_(prior.isEmpty() ? "review.changed" : "review.replyUnknown"), false);
    return;
  }
  // Only the attempted reply owns its receipt. A follow-up draft can be
  // written while the response is outstanding and must survive the reply.
  const auto record = [this, taskId, targetKey, thread](const QVariantMap& expected, const QVariantMap& next, bool confirmed) {
    const auto draft = reviewDraft(taskId, targetKey, thread);
    if(draft.isEmpty() || draft.value("pendingReply").toMap() != expected) {
      return false;
    }
    if(confirmed && draft.value("body") == expected.value("body") && draft.value("head") == expected.value("head")) {
      saveReviewDraft(taskId, targetKey, thread, {}, {});
      return true;
    }
    const auto src = reviewSourceOf(taskId);
    const auto owner = heap::integrations::connections::accountScope(src.provider, integrationConfig(src.provider), src.scope);
    const auto address = draftAddress(activeProfileId(), owner, src.url, thread);
    Task task = m_tasks.items().at(m_tasks.indexOfId(taskId));
    auto& drafts = task.local.reviewDrafts;
    auto updated = QJsonObject::fromVariantMap(draft);
    if(next.isEmpty()) {
      updated.remove("pendingReply");
    } else {
      updated.insert("pendingReply", QJsonObject::fromVariantMap(next));
    }
    drafts.remove(draftAddress(activeProfileId(), src.scope, src.url, thread));
    drafts.insert(address, updated);
    m_tasks.setMessageDrafts(taskId, task.local);
    scheduleSave();
    return true;
  };
  const QVariantMap attempt = reply ? QVariantMap{{"id", QUuid::createUuid().toString(QUuid::WithoutBraces)},
                                                  {"head", head},
                                                  {"body", request.value("body")},
                                                  {"last", last}}
                                    : QVariantMap{};
  const auto stage = std::make_shared<RequestStage>(checking ? RequestStage::Verify : RequestStage::BeforeSend);
  auto reviewed = saved;
  if(reply) {
    reviewed.insert("pendingReply", attempt);
  }
  const auto unchanged = [this, taskId, targetKey, thread, reply, general, reviewed] {
    return (!reply && !general) || reviewDraft(taskId, targetKey, thread) == reviewed;
  };
  const auto beforeWrite = [unchanged, current, stage]() {
    if(!current() || !unchanged()) {
      return false;
    }
    *stage = RequestStage::Write;
    return true;
  };
  m_reviewActions.insert(targetKey);
  bumpMrRevision();
  const auto done =
      [this, taskId, targetKey, url, thread, request, action, current, checking, reply, prior, attempt, record, stage, unchanged](
          const QJsonValue& value, const QString& error) {
        if(!m_reviewActions.remove(targetKey)) {
          return;
        }
        bumpMrRevision();
        const bool resolution = action == QLatin1String("resolve") || action == QLatin1String("reopen");
        if(!error.isEmpty() || !current()) {
          const bool edited = *stage == RequestStage::BeforeSend && error == QLatin1String("review.changed") && current() && !unchanged();
          if(reply && !error.isEmpty() && error != QLatin1String("ci.unconfirmed")) {
            record(attempt, prior, false);
          }
          if(edited) {
            emit reviewFinished(taskId, targetKey, tr_("review.draftChanged"), false);
            return;
          }
          const auto reason = error.isEmpty() ? QStringLiteral("ci.unconfirmed") : error;
          const auto unknown = reason == QLatin1String("ci.unconfirmed");
          if((resolution || reply) && (unknown || reason == QLatin1String("review.changed")) && m_threadWatch && current()) {
            m_threadWatch->invalidate(url);
            syncMrThreads();
          }
          const auto message = reply && unknown        ? tr_("review.replyUnknown")
                               : resolution && unknown ? tr_("review.threadUnknown")
                                                       : providerMessage(*this, reason, *stage, QLatin1String("review."));
          emit reviewFinished(taskId, targetKey, message, false);
          return;
        }
        if(checking) {
          const auto result = value.toObject();
          const bool found = result.value("found").toBool();
          auto verified = prior;
          verified.insert("checkedLast", result.value("last").toString());
          verified.insert("checkedHead", request.value("head"));
          verified.insert("checkedTarget", targetKey);
          if(!record(prior, found ? QVariantMap{} : verified, found)) {
            emit reviewFinished(taskId, targetKey, tr_("review.draftChanged"), false);
            return;
          }
          if(m_threadWatch) {
            m_threadWatch->invalidate(url);
            syncMrThreads();
          }
          emit reviewFinished(taskId, targetKey, tr_(found ? "review.replyFound" : "review.replyMissing"), true);
          return;
        }
        if(reply) {
          record(attempt, {}, true);
        } else if(!resolution && !request.value("keepDraft").toBool()) {
          const auto draft = reviewDraft(taskId, targetKey, thread);
          if(!draft.isEmpty() && draft.value("body") == request.value("body") && draft.value("head") == request.value("head")) {
            saveReviewDraft(taskId, targetKey, thread, {}, {});
          }
        }
        if(action == QLatin1String("approve") || action == QLatin1String("requestChanges")) {
          // The forge echoed this verdict for this head. Stop asking for this
          // review now, but keep open discussions and pending drafts intact.
          const auto src = reviewSourceOf(taskId);
          auto review = reviewTask(src);
          auto roles = src.details.value(QStringLiteral("roles")).toVariant().toStringList();
          roles.removeAll(QStringLiteral("reviewer"));
          if(!roles.contains(QStringLiteral("reviewed"))) {
            roles.append(QStringLiteral("reviewed"));
          }
          review.details.insert(QStringLiteral("roles"), QJsonArray::fromStringList(roles));
          const auto it = m_threadMrs.find(url);
          if(it != m_threadMrs.end() && it->profileId == activeProfileId() && it->scope == src.scope) {
            it->requestedFromMe = false;
            const auto me = threadMeFor(*it);
            if(!me.isEmpty()) {
              it->reviewers.removeIf([&me](const QString& name) {
                return name.compare(me, Qt::CaseInsensitive) == 0;
              });
              review.details.insert(QStringLiteral("reviewers"), QJsonArray::fromStringList(it->reviewers));
            }
            settleInboxReview(*it);
          }
          applyReviewCiUpdate(src.provider, review, false);
          reconcileWaits(false);
        }
        if(m_threadWatch) {
          m_threadWatch->invalidate(url);
          syncMrThreads();
        }
        const auto message = action == QLatin1String("approve")
                                 ? (request.value("keepDraft").toBool() ? tr_("review.approvedKept") : tr_("review.approved"))
                             : action == QLatin1String("requestChanges") ? tr_("review.changesRequested")
                             : action == QLatin1String("resolve")        ? tr_("review.resolved")
                             : action == QLatin1String("reopen")         ? tr_("review.reopened")
                             : reply                                     ? tr_("review.answered")
                                                                         : tr_("review.posted");
        emit reviewFinished(taskId, targetKey, message, true);
      };
  const auto start = [this, taskId, request, provider, thread, checking, prior, current, unchanged, beforeWrite, done](bool savedOk) {
    if(!savedOk || !current() || !unchanged()) {
      done({}, savedOk ? QStringLiteral("review.changed") : QStringLiteral("review.batchSave"));
      return;
    }
    ensureFreshToken(
        provider,
        [this, taskId, request, provider, thread, checking, prior, current, beforeWrite, done]() {
          auto* forge = reviewProvider(provider);
          if(!forge || !current()) {
            done({}, QStringLiteral("review.changed"));
            return;
          }
          const auto review = reviewTask(reviewSourceOf(taskId));
          if(checking) {
            forge->checkReviewReply(review, thread, QJsonObject::fromVariantMap(prior), current, done);
            return;
          }
          forge->submitReview(review, QJsonObject::fromVariantMap(request), current, done, beforeWrite);
        },
        [done]() {
          done({}, QStringLiteral("token refresh failed"));
        });
  };
  if(!reply) {
    start(true);
    return;
  }
  // Persist the exact attempted reply before sending. A crash or VPN
  // switch can then only leave a checkable draft, never a silent retry.
  if(!current() || reviewDraft(taskId, targetKey, thread) != saved || !record(prior, attempt, false)) {
    done({}, QStringLiteral("review.changed"));
    return;
  }
  const bool writable = !m_loading && !m_saveBlocked && m_storageState == QLatin1String("ok");
  heap::review::persistReceipt(
      this,
      writable ? m_saver.get() : nullptr,
      m_saveTimer,
      m_saveGeneration,
      [this] {
        saveStateNow();
      },
      start);
}
