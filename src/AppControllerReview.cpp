#include "AppController.h"

#include "git/MrThreads.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrackerConnections.h"
#include "net/FeatureGate.h"

#include <QJsonArray>
#include <QJsonDocument>

namespace {

QString draftAddress(const QString& profile, const QString& scope, const QString& url, const QString& thread) {
  return QString::fromUtf8(QJsonDocument(QJsonArray{profile, scope, url, thread}).toJson(QJsonDocument::Compact));
}

}  // namespace

// Drafts belong to the original profile, account and review URL, not to
// the current diff. A rebase can remove both the line and its discussion.
int AppController::reviewDraftsAt(const QString& taskId, const ReviewSource& src, QVariantList* rows) const {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || !src.found || src.url.isEmpty()) {
    return 0;
  }
  const auto& drafts = m_tasks.items().at(row).local.reviewDrafts;
  if(drafts.isEmpty() || !trackerMatchesScope(src.provider, src.scope)) {
    return 0;
  }
  const auto owner = heap::integrations::connections::accountScope(src.provider, integrationConfig(src.provider), src.scope);
  int count = 0;
  for(auto it = drafts.constBegin(); it != drafts.constEnd(); ++it) {
    const auto address = QJsonDocument::fromJson(it.key().toUtf8()).array();
    if(address.size() != 4 || !address.at(3).isString() || address.at(0).toString() != activeProfileId() ||
       address.at(2).toString() != src.url) {
      continue;
    }
    const auto thread = address.at(3).toString();
    if(address.at(1).toString() != owner &&
       (address.at(1).toString() != src.scope || drafts.contains(draftAddress(activeProfileId(), owner, src.url, thread)))) {
      continue;
    }
    const auto saved = it.value().toObject();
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
  if(!trackerMatchesScope(src.provider, src.scope)) {
    return {};
  }
  const auto owner = heap::integrations::connections::accountScope(src.provider, integrationConfig(src.provider), src.scope);
  const auto& drafts = m_tasks.items().at(row).local.reviewDrafts;
  const auto address = draftAddress(activeProfileId(), owner, src.url, threadId);
  const auto legacy = draftAddress(activeProfileId(), src.scope, src.url, threadId);
  return drafts.value(drafts.contains(address) ? address : legacy).toObject().toVariantMap();
}

void AppController::saveReviewDraft(
    const QString& taskId, const QString& targetKey, const QString& threadId, const QString& head, const QString& body, int page) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || targetKey.isEmpty() || targetKey != reviewTarget(taskId).value(QStringLiteral("key")).toString()) {
    return;
  }
  const auto src = reviewSourceOf(taskId);
  if(!trackerMatchesScope(src.provider, src.scope)) {
    return;
  }
  const auto owner = heap::integrations::connections::accountScope(src.provider, integrationConfig(src.provider), src.scope);
  const auto address = draftAddress(activeProfileId(), owner, src.url, threadId);
  const auto legacy = draftAddress(activeProfileId(), src.scope, src.url, threadId);
  Task task = m_tasks.items().at(row);
  auto& drafts = task.local.reviewDrafts;
  const auto previousCount = drafts.size();
  if(!drafts.contains(address) && drafts.contains(legacy)) {
    drafts.insert(address, drafts.take(legacy));
  }
  if(body.isEmpty()) {
    if(!drafts.contains(address)) {
      return;
    }
    drafts.remove(address);
  } else {
    QJsonObject draft{{QStringLiteral("head"), head}, {QStringLiteral("body"), body}};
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
  const auto src = reviewSourceOf(taskId);
  const auto facts = m_threadWatch->factsFor(src.url);
  QVariantList result;
  if(!src.found || !facts.ok || m_threadMrs.value(src.url).profileId != activeProfileId()) {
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
    for(const auto& item : conversations) {
      auto conversation = item.toMap();
      if(conversation.value(QStringLiteral("id")).toString() == thread && conversation.value(QStringLiteral("last")).toString() == last) {
        return true;
      }
    }
    return false;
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
  const auto right = action == QLatin1String("reply") || action == QLatin1String("line") || action == QLatin1String("comment")
                         ? QStringLiteral("canComment")
                         : QStringLiteral("canReview");
  const auto current = [this, taskId, targetKey, head, right]() {
    const auto now = reviewTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("key")).toString() == targetKey && now.value(right).toBool() &&
           !head.isEmpty() && now.value(QStringLiteral("head")).toString() == head;
  };
  if(!current() || m_reviewActions.contains(targetKey)) {
    emit reviewFinished(taskId, targetKey, tr_("review.changed"), false);
    return;
  }
  m_reviewActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, taskId, targetKey, url, thread, request, action, current](const QJsonValue&, const QString& error) {
    if(!m_reviewActions.remove(targetKey)) {
      return;
    }
    bumpMrRevision();
    if(!error.isEmpty() || !current()) {
      const auto message = error.isEmpty() ? tr_("ci.unconfirmed")
                           : (error.startsWith(QStringLiteral("review.")) || error.startsWith(QStringLiteral("ci.")))
                               ? tr_(error)
                               : providerReason(error);
      emit reviewFinished(taskId, targetKey, message, false);
      return;
    }
    const auto draft = reviewDraft(taskId, targetKey, thread);
    if(action != QLatin1String("resolve") && !draft.isEmpty() &&
       draft.value(QStringLiteral("body")) == request.value(QStringLiteral("body")) &&
       draft.value(QStringLiteral("head")) == request.value(QStringLiteral("head"))) {
      saveReviewDraft(taskId, targetKey, thread, {}, {});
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
      [this, taskId, request, provider, current, done]() {
        auto* forge = reviewProvider(provider);
        if(!forge || !current()) {
          done({}, QStringLiteral("review.changed"));
          return;
        }
        forge->submitReview(reviewTask(reviewSourceOf(taskId)), QJsonObject::fromVariantMap(request), current, done);
      },
      [done]() {
        done({}, QStringLiteral("token refresh failed"));
      });
}
