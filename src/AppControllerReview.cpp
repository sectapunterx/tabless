#include "AppController.h"

#include "git/MrThreads.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrackerConnections.h"
#include "net/FeatureGate.h"

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QUuid>

#include <algorithm>

namespace {

QString draftAddress(const QString& profile, const QString& scope, const QString& url, const QString& thread) {
  return QString::fromUtf8(QJsonDocument(QJsonArray{profile, scope, url, thread}).toJson(QJsonDocument::Compact));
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
  const auto pending = saved.value("pendingReply").toObject();
  if(saved.value("body").toString().isEmpty() && !pending.isEmpty()) {
    saved.insert("body", pending.value("body"));
    saved.insert("head", pending.value("head"));
  }
  return saved;
}

}  // namespace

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
    ++count;
    if(!rows) {
      continue;
    }
    QVariantMap draft{{"thread", thread},
                      {"body", saved.value("body").toString()},
                      {"head", saved.value("head").toString()},
                      {"page", saved.value("page").toInt()}};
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
      if(line.size() == 3 && !line.at(0).toString().isEmpty() && line.at(2).toInt() > 0 &&
         (line.at(1).toString() == QLatin1String("LEFT") || line.at(1).toString() == QLatin1String("RIGHT"))) {
        draft["path"] = line.at(0).toString();
        draft["side"] = line.at(1).toString();
        draft["line"] = line.at(2).toInt();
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

void AppController::saveReviewDraft(
    const QString& taskId, const QString& targetKey, const QString& threadId, const QString& head, const QString& body, int page) {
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
        m_tasks.upsert(task);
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
  const auto pending = drafts.value(address).toObject().value("pendingReply").toObject();
  if(body.isEmpty() && (head.isEmpty() || pending.isEmpty())) {
    if(!drafts.contains(address)) {
      return;
    }
    drafts.remove(address);
  } else {
    QJsonObject draft{{QStringLiteral("head"), head}, {QStringLiteral("body"), body}};
    if(!pending.isEmpty()) {
      draft.insert("pendingReply", pending);
    }
    if(page > 0 && threadId.startsWith(QLatin1String("line:"))) {
      draft.insert(QStringLiteral("page"), page);
    }
    if(drafts.value(address).toObject() == draft) {
      return;
    }
    drafts.insert(address, draft);
  }
  m_tasks.upsert(task);
  if(previousCount != drafts.size()) {
    bumpMrRevision();
  }
  scheduleSave();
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
                               {QStringLiteral("body"), n.body},
                               {QStringLiteral("at"), n.at}});
    }
    const auto place = thread.path + (thread.line > 0 ? QChar(':') + QString::number(thread.line) : QString());
    result.append(QVariantMap{{QStringLiteral("id"), thread.id},
                              {QStringLiteral("place"), place},
                              {QStringLiteral("notes"), notes},
                              {QStringLiteral("count"), thread.noteCount},
                              {QStringLiteral("before"), thread.before},
                              {QStringLiteral("last"), thread.notes.last().id},
                              {QStringLiteral("resolved"), thread.resolved},
                              {QStringLiteral("resolvable"), thread.resolvable},
                              {QStringLiteral("resolve"), thread.canResolve},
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
    const auto conversations = reviewConversations(taskId);
    return std::ranges::any_of(conversations, [&](const QVariant& item) {
      auto conversation = item.toMap();
      return conversation.value(QStringLiteral("id")).toString() == thread && conversation.value(QStringLiteral("last")).toString() == last;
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
          error.isEmpty() || error.startsWith(QStringLiteral("review.")) ? tr_("review.changed") : providerReason(error));
      return;
    }
    auto history = value.toObject().toVariantMap();
    auto notes = history.value(QStringLiteral("notes")).toList();
    for(auto& note : notes) {
      auto entry = note.toMap();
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

void AppController::fetchReviewPage(const QString& taskId, const QString& targetKey, int page) {
  const auto target = reviewTarget(taskId);
  const auto provider = target.value(QStringLiteral("provider")).toString();
  const auto current = [this, taskId, targetKey, requestedHead = target.value(QStringLiteral("head"))]() {
    const auto now = reviewTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("key")).toString() == targetKey &&
           now.value(QStringLiteral("head")) == requestedHead && now.value(QStringLiteral("connected")).toBool() &&
           now.value(QStringLiteral("open")).toBool();
  };
  if(!current() || m_reviewActions.contains(targetKey)) {
    emit reviewPageReady(taskId, targetKey, {}, tr_("review.changed"));
    return;
  }
  m_reviewActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, current, taskId, targetKey, provider](const QJsonValue& value, const QString& error) {
    if(!m_reviewActions.remove(targetKey)) {
      return;
    }
    bumpMrRevision();
    if(!current() || !error.isEmpty()) {
      const auto message = error.isEmpty() || error.startsWith(QStringLiteral("review.")) || error.startsWith(QStringLiteral("ci."))
                               ? tr_(error.isEmpty() ? QStringLiteral("review.changed") : error)
                               : providerReason(error);
      emit reviewPageReady(taskId, targetKey, {}, message);
      return;
    }
    auto review = reviewTask(reviewSourceOf(taskId));
    const auto head = value.toObject().value(QStringLiteral("head")).toString();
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
    emit reviewPageReady(taskId, targetKey, value.toObject().toVariantMap(), {});
  };
  ensureFreshToken(
      provider,
      [this, taskId, provider, page, current, done]() {
        auto* forge = reviewProvider(provider);
        if(!forge || !current()) {
          done({}, QStringLiteral("review.changed"));
          return;
        }
        forge->reviewPage(reviewTask(reviewSourceOf(taskId)), page, done);
      },
      [done]() {
        done({}, QStringLiteral("token refresh failed"));
      });
}

void AppController::publishReview(const QString& taskId, const QString& targetKey, const QVariantMap& request) {
  const auto target = reviewTarget(taskId);
  const auto provider = target.value(QStringLiteral("provider")).toString();
  const auto url = target.value(QStringLiteral("url")).toString();
  const auto action = request.value(QStringLiteral("action")).toString();
  const auto thread = request.value(QStringLiteral("thread")).toString();
  const auto head = request.value(QStringLiteral("head")).toString();
  const bool checking = action == QLatin1String("checkReply");
  const bool reply = action == QLatin1String("reply");
  const bool comment = reply || action == QLatin1String("line") || action == QLatin1String("comment");
  const auto sendRight = comment ? QStringLiteral("canComment") : QStringLiteral("canReview");
  const auto right = checking ? QStringLiteral("connected") : sendRight;
  const auto current = [this, taskId, targetKey, head, right]() {
    const auto now = reviewTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("key")).toString() == targetKey && now.value(right).toBool() &&
           !head.isEmpty() && now.value(QStringLiteral("head")).toString() == head;
  };
  if(!current() || m_reviewActions.contains(targetKey)) {
    emit reviewFinished(taskId, targetKey, tr_("review.changed"), false);
    return;
  }
  const auto saved = reply || checking ? reviewDraft(taskId, targetKey, thread) : QVariantMap{};
  const auto prior = saved.value("pendingReply").toMap();
  const auto last = request.value("last").toString();
  const auto receipt = request.value("receipt").toString();
  const bool checked = prior.value("checkedLast").toString() == last && prior.value("checkedHead").toString() == head &&
                       prior.value("checkedTarget").toString() == targetKey;
  const bool sameDraft = saved.value("body") == request.value("body") && saved.value("head").toString() == head;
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
    m_tasks.upsert(task);
    scheduleSave();
    return true;
  };
  const QVariantMap attempt = reply ? QVariantMap{{"id", QUuid::createUuid().toString(QUuid::WithoutBraces)},
                                                  {"head", head},
                                                  {"body", request.value("body")},
                                                  {"last", last}}
                                    : QVariantMap{};
  const auto beforeWrite = [this, taskId, targetKey, thread, reply, saved, prior, attempt, current, record]() {
    if(reply && (reviewDraft(taskId, targetKey, thread) != saved || !record(prior, attempt, false))) {
      return false;
    }
    return current();
  };
  m_reviewActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, taskId, targetKey, url, thread, request, action, current, checking, reply, prior, attempt, record](
                        const QJsonValue& value, const QString& error) {
    if(!m_reviewActions.remove(targetKey)) {
      return;
    }
    bumpMrRevision();
    if(!error.isEmpty() || !current()) {
      if(reply && !error.isEmpty() && error != QLatin1String("ci.unconfirmed")) {
        record(attempt, prior, false);
      }
      const auto message = error.isEmpty() || error.startsWith(QStringLiteral("review.")) || error.startsWith(QStringLiteral("ci."))
                               ? tr_(error.isEmpty() ? QStringLiteral("ci.unconfirmed") : error)
                               : providerReason(error);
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
    } else if(action != QLatin1String("resolve")) {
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
    emit reviewFinished(taskId, targetKey, tr_("review.confirmed"), true);
  };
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
}
