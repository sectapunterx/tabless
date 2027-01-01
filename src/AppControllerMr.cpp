// The two dots of a merge / pull request card (dogfood 2026-10-20 item 9):
// CI on the left, "can it be merged" on the right, and under the cursor who
// the request waits on. Everything here is read from facts the app already
// holds — the PR watcher's PrInfo (m_tasks' git facts), a tracker card's
// details, a CODEOWNERS report. Nothing here asks a forge anything: the
// dots never cost a request (2026-10-20: a company GitLab took the old
// polling for brute force).

#include "AppController.h"

#include "git/GitWatcher.h"
#include "git/MrThreads.h"
#include "git/PrFacts.h"
#include "integrations/IntegrationProvider.h"
#include "integrations/ProviderMessage.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrackerConnections.h"
#include "net/FeatureGate.h"
#include "people/PingTime.h"
#include "platform/Accessibility.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSet>
#include <QTimer>
#include <QUrl>

#include <algorithm>

namespace {

QString ciFailure(const AppController& app, const QString& error) {
  if(error == QLatin1String("no pipeline") || error == QLatin1String("no job")) {
    return app.tr_("ci.noRun");
  }
  if(error == QLatin1String("gh failed")) {
    return app.tr_("ci.cliFailed");
  }
  if(error == QLatin1String("Unsafe or excessive log redirect")) {
    return app.tr_("ci.logRedirect");
  }
  return heap::integrations::providerMessage(app, error, heap::integrations::RequestStage::Read, QLatin1String("ci."));
}

// "@Ira" and "ira" are one person.
QString handleKey(const QString& handle) {
  QString s = handle.trimmed();
  if(s.startsWith(QLatin1Char('@'))) {
    s = s.mid(1);
  }
  return s.toLower();
}

QString bareHandle(const QString& handle) {
  QString s = handle.trimmed();
  return s.startsWith(QLatin1Char('@')) ? s.mid(1) : s;
}

bool isReviewKind(const QString& kind) {
  return kind == QLatin1String("mr") || kind == QLatin1String("pr");
}

QString bareUrl(QString u) {
  while(u.endsWith(QChar('/'))) {
    u.chop(1);
  }
  return u.toLower();
}

// Every look already taken at one request's CI: the tracker's pull (first,
// when the task's request is a tracker's) and the git watcher's when it is
// the same request. A result about an older push than the latest head
// either look saw is "unknown", not that result; of the current ones the
// later look's, the tracker's when neither says when (dogfood 2026-10-21).
QList<heap::git::CiReading> ciLooks(
    bool review, const QVariantMap& details, const QString& trackerUrl, const QDateTime& trackerSeen, const QVariantMap& git) {
  QList<heap::git::CiReading> looks;
  if(review) {
    looks.append({details.value(QStringLiteral("pipeline")).toString(),
                  details.value(QStringLiteral("ciHead")).toString(),
                  details.value(QStringLiteral("headSha")).toString(),
                  trackerSeen});
  }
  const QString gitUrl = git.value(QStringLiteral("prUrl")).toString();
  if(!review || (!gitUrl.isEmpty() && bareUrl(gitUrl) == bareUrl(trackerUrl))) {
    looks.append({git.value(QStringLiteral("prChecks")).toString(),
                  git.value(QStringLiteral("prChecksHead")).toString(),
                  git.value(QStringLiteral("prHeadSha")).toString(),
                  git.value(QStringLiteral("prSeenAt")).toDateTime()});
  }
  return looks;
}

// The commit a reading's result is about.
QString ciAbout(const heap::git::CiReading& r) {
  return r.ciHead.isEmpty() ? r.mrHead : r.ciHead;
}

// A read of a run's jobs or a job's log is good for: a finished run's for
// good, a running one's a minute, a failed read five minutes (not asked
// again sooner: 2026-10-20, a company GitLab took retries for brute force).
constexpr qint64 kCiRunningSecs = 60;
constexpr qint64 kCiFailedReadSecs = 5 * 60;
constexpr int kCiReadsKept = 200;

bool terminalCi(const QString& state) {
  return state == QLatin1String("success") || state == QLatin1String("failed") || state == QLatin1String("canceled");
}

}  // namespace

void AppController::putPrReviewFacts(QVariantMap& entry, const QVariantMap& pr) {
  entry[QStringLiteral("prDraft")] = pr.value(QStringLiteral("draft")).toBool();
  entry[QStringLiteral("prReviewDecision")] = pr.value(QStringLiteral("reviewDecision")).toString();
  entry[QStringLiteral("prMergeable")] = pr.value(QStringLiteral("mergeable")).toString();
  entry[QStringLiteral("prReviewRequests")] = pr.value(QStringLiteral("reviewRequests")).toStringList();
}

void AppController::bumpMrRevision() {
  // A sync touches hundreds of rows at once: one bump for all of them.
  if(m_mrBumpQueued) {
    return;
  }
  m_mrBumpQueued = true;
  QTimer::singleShot(0, this, [this]() {
    m_mrBumpQueued = false;
    ++m_mrRevision;
    emit mrRevisionChanged();
  });
}

void AppController::wireMrRevision() {
  connect(this, &AppController::activeProfileChanged, this, &AppController::resetCiReads);
  connect(&m_tasks, &QAbstractItemModel::dataChanged, this, [this](const QModelIndex&, const QModelIndex&, const QList<int>& roles) {
    if(roles.isEmpty() || roles.contains(TaskModel::PrStateRole) || roles.contains(TaskModel::TicketRole) ||
       roles.contains(TaskModel::PrMoveRole)) {
      bumpMrRevision();
    }
  });
  connect(&m_tasks, &QAbstractItemModel::modelReset, this, &AppController::bumpMrRevision);
  connect(&m_tasks, &QAbstractItemModel::rowsInserted, this, &AppController::bumpMrRevision);
  connect(&m_tasks, &QAbstractItemModel::rowsRemoved, this, &AppController::bumpMrRevision);
  connect(this, &AppController::codeOwnersChanged, this, &AppController::bumpMrRevision);
  // Who we wait on is shown by the name a person has here.
  connect(&m_people, &QAbstractItemModel::dataChanged, this, &AppController::bumpMrRevision);
  connect(&m_people, &QAbstractItemModel::rowsInserted, this, &AppController::bumpMrRevision);
  connect(&m_people, &QAbstractItemModel::modelReset, this, &AppController::bumpMrRevision);
}

void AppController::setGitInfoForTest(const QString& taskId, const QVariantMap& info) {
  m_tasks.setGitInfoForId(taskId, info);
}

QVariantMap AppController::mrOf(const QVariantMap& task) const {
  const QString id = task.value(QStringLiteral("id")).toString();
  QVariantMap ticket = task.value(QStringLiteral("ticket")).toMap();
  QVariantMap details = ticket.value(QStringLiteral("details")).toMap();
  QString kind = details.value(QStringLiteral("kind")).toString();
  // Most cards have no request at all: out before any lookup.
  if(!isReviewKind(kind) && task.value(QStringLiteral("prState")).toString().isEmpty()) {
    return {};
  }
  const int row = id.isEmpty() ? -1 : m_tasks.indexOfId(id);
  // The watcher's facts, with what the card's own map says on top (the
  // board hands over some of them as roles; a test hands over all).
  QVariantMap git = row >= 0 ? m_tasks.gitFactsFor(id) : QVariantMap{};
  for(const char* key : {"prState", "prNumber", "prUrl", "prChecks", "prDraft", "prReviewDecision", "prMergeable", "prReviewRequests"}) {
    const QString k = QString::fromLatin1(key);
    if(task.contains(k)) {
      git.insert(k, task.value(k));
    }
  }
  QString sourceId = id;
  QString provider = ticket.value(QStringLiteral("provider")).toString();
  QString externalId;
  QDateTime since = ticket.value(QStringLiteral("createdAt")).toDateTime();
  // The tracker's look at the request: its URL and when a pull saw it.
  QString trackerUrl;
  QDateTime trackerSeen;
  if(row >= 0) {
    const Task& self = m_tasks.items().at(row);
    externalId = self.externalId;
    if(isReviewKind(kind)) {
      trackerUrl = self.externalUrl;
      trackerSeen = m_reviewSeenAt.value(self.externalUrl);
    } else {
      // A Jira card with its MR folded in (APP-293): that MR's facts, all of
      // them — the merge dot too, not only CI (dogfood 2026-10-21: the card
      // showed one green dot and nothing to say what it was).
      const ReviewSource src = reviewSourceOf(id);
      if(src.found) {
        details = src.details.toVariantMap();
        kind = details.value(QStringLiteral("kind")).toString();
        sourceId = src.sourceId;
        provider = src.provider;
        externalId = src.externalId;
        since = src.since;
        trackerUrl = src.url;
        trackerSeen = src.seenAt;
      }
    }
  }

  heap::git::MrSignals s;
  QStringList reviewers;
  if(isReviewKind(kind)) {
    s.state = details.value(QStringLiteral("state")).toString();
    s.draft = details.value(QStringLiteral("draft")).toBool();
    s.mergeStatus = details.value(QStringLiteral("mergeStatus")).toString();
    s.conflict = details.value(QStringLiteral("conflicts")).toBool();
    if(details.contains(QStringLiteral("approvalsRequired"))) {
      s.approvalsRequired = details.value(QStringLiteral("approvalsRequired")).toInt();
    }
    reviewers = details.value(QStringLiteral("reviewers")).toStringList();
  } else {
    s.state = git.value(QStringLiteral("prState")).toString();
    s.draft = git.value(QStringLiteral("prDraft")).toBool();
  }
  if(isReviewKind(kind) && (trackerUrl.isEmpty() || bareUrl(git.value(QStringLiteral("prUrl")).toString()) != bareUrl(trackerUrl))) {
    git.clear();
  }
  // CI from every look already taken at this request — the tracker's pull
  // and the git watcher's — never fetched for the dot (ciLooks).
  s.ci = heap::git::currentCi(ciLooks(isReviewKind(kind), details, trackerUrl, trackerSeen, git));
  s.reviewDecision = git.value(QStringLiteral("prReviewDecision")).toString();
  if(s.mergeStatus.isEmpty()) {
    s.mergeStatus = git.value(QStringLiteral("prMergeable")).toString();
  }
  if(reviewers.isEmpty()) {
    reviewers = git.value(QStringLiteral("prReviewRequests")).toStringList();
  }

  // CODEOWNERS: whose approval is in, whose a required need still waits on.
  QVariantMap report = codeOwnersOf(sourceId);
  if(report.isEmpty() && sourceId != id) {
    report = codeOwnersOf(id);
  }
  QStringList approvedHandles;
  QStringList ownerWaits;
  if(report.value(QStringLiteral("found")).toBool()) {
    int pending = 0;
    for(const QVariant& rv : report.value(QStringLiteral("requirements")).toList()) {
      const QVariantMap req = rv.toMap();
      const bool required = !req.value(QStringLiteral("optional")).toBool();
      const bool open = req.value(QStringLiteral("state")).toString() == QLatin1String("pending");
      if(required && open) {
        ++pending;
      }
      for(const QVariant& ov : req.value(QStringLiteral("owners")).toList()) {
        const QVariantMap o = ov.toMap();
        const QString st = o.value(QStringLiteral("state")).toString();
        const QString handle = o.value(QStringLiteral("handle")).toString();
        if(st == QLatin1String("approved")) {
          approvedHandles << handle;
        } else if(required && open && (st == QLatin1String("requested") || st == QLatin1String("missing"))) {
          ownerWaits << handle;
        }
      }
    }
    s.ownersPending = pending;
  }

  const heap::git::MrDots dots = heap::git::mrDots(s);

  // Who: asked reviewers and owners a required need waits on, less whoever
  // already approved; each once.
  QSet<QString> seen;
  QStringList approved;
  QStringList approvedNames;
  for(const QString& h : std::as_const(approvedHandles)) {
    const QString key = handleKey(h);
    if(key.isEmpty() || seen.contains(key)) {
      continue;
    }
    seen.insert(key);
    approved << h;
  }
  QStringList waiting;
  for(const QString& h : reviewers + ownerWaits) {
    const QString key = handleKey(h);
    if(key.isEmpty() || seen.contains(key)) {
      continue;
    }
    seen.insert(key);
    waiting << h;
  }
  const auto names = [this](const QStringList& handles) {
    QStringList out;
    for(const QString& h : handles) {
      const QString pid = personIdForHandle(h);
      const int pr = pid.isEmpty() ? -1 : m_people.indexOfId(pid);
      out << (pr >= 0 ? m_people.items().at(pr).name : bareHandle(h));
    }
    return out;
  };

  int number = git.value(QStringLiteral("prNumber")).toInt();
  if(number <= 0 && isReviewKind(kind)) {
    number = QString(externalId).remove(QChar('!')).remove(QChar('#')).toInt();
  }
  if(number <= 0 && isReviewKind(kind)) {
    // "!481", "api!481", "repo#77": the number after the last ! or #.
    const QString key = ticket.value(QStringLiteral("key")).toString();
    const qsizetype at = std::max(key.lastIndexOf(QChar('!')), key.lastIndexOf(QChar('#')));
    number = at >= 0 ? key.mid(at + 1).toInt() : 0;
  }
  const QString url = git.value(QStringLiteral("prUrl")).toString();
  const bool gitlab =
      kind == QLatin1String("mr") || provider == QLatin1String("gitlab") || url.contains(QStringLiteral("/-/merge_requests/"));
  const QString state = s.state.toLower();
  return {{QStringLiteral("ci"), dots.ci},
          {QStringLiteral("merge"), dots.merge},
          {QStringLiteral("ref"), number > 0 ? (gitlab ? QStringLiteral("!") : QStringLiteral("#")) + QString::number(number) : QString()},
          {QStringLiteral("state"), state == QLatin1String("opened") || state == QLatin1String("draft") ? QStringLiteral("open") : state},
          {QStringLiteral("draft"), s.draft || state == QLatin1String("draft")},
          {QStringLiteral("conflict"),
           dots.merge == QLatin1String("blocked") && s.reviewDecision != QLatin1String("CHANGES_REQUESTED") &&
               s.mergeStatus != QLatin1String("requested_changes")},
          {QStringLiteral("changes"),
           s.reviewDecision == QLatin1String("CHANGES_REQUESTED") || s.mergeStatus == QLatin1String("requested_changes")},
          {QStringLiteral("waiting"), names(waiting)},
          {QStringLiteral("waitingHandles"), waiting},
          {QStringLiteral("approved"), names(approved)},
          {QStringLiteral("since"), since}};
}

int AppController::pingMrReviewers(const QString& taskId) {
  const QVariantMap mr = mrOf(taskById(taskId));
  if(mr.value(QStringLiteral("state")).toString() != QLatin1String("open")) {
    emit toast(tr_("mr.ping.noRequest"));
    return 0;
  }
  const QStringList handles = mr.value(QStringLiteral("waitingHandles")).toStringList();
  if(handles.isEmpty()) {
    emit toast(tr_("mr.ping.nobody"));
    return 0;
  }
  // Use the same selected request as mrOf, including a review folded into
  // Jira. Two projects routinely have the same !number and the same reviewer.
  const auto source = reviewSourceOf(taskId);
  const auto url = QUrl(source.found ? source.url : m_tasks.gitFactsFor(taskId).value("prUrl").toString())
                       .adjusted(QUrl::RemoveUserInfo | QUrl::RemoveQuery | QUrl::RemoveFragment | QUrl::StripTrailingSlash);
  auto ref = mr.value("ref").toString();
  QJsonObject address;
  QString subject;
  if(url.isValid() && !url.host().isEmpty()) {
    address.insert("url", url.toString(QUrl::FullyEncoded));
    const auto path = url.path();
    static const QRegularExpression tail(QStringLiteral(R"((?:/-)?/(merge_requests|pulls?)/(\d+)$)"));
    const auto match = tail.match(path);
    auto project = source.project;
    if(match.hasMatch() && match.capturedStart() > 0) {
      project = path.mid(1, match.capturedStart() - 1);
      ref = (match.captured(1) == "merge_requests" ? "!" : "#") + match.captured(2);
    }
    subject = (project.isEmpty() ? taskId + " " : project) + ref + QStringLiteral(" · ") + url.authority();
  } else {
    // A watcher may have only a number and a local task. Never identify
    // that request by the number alone. People belong to the active profile.
    address = {{"task", taskId}, {"ref", ref}};
    if(!source.project.isEmpty()) {
      address.insert("project", source.project);
    }
    if(!source.scope.isEmpty()) {
      address.insert("scope", source.scope);
    }
    subject = (taskId + " " + ref).trimmed();
  }
  const auto question = tr_("mr.ping.question").arg(subject);
  QStringList added;
  QStringList existing;
  QStringList failed;
  UndoScope scope(this, QString());
  for(const QString& handle : handles) {
    address.insert("reviewer", handleKey(handle));
    const auto& people = m_people.items();
    const auto previous = std::find_if(people.cbegin(), people.cend(), [&address](const Person& p) {
      return p.extra.value("reviewQuestion").toObject() == address;
    });
    const bool known = previous != people.cend();
    if(known && (previous->state == "todo" || previous->state == "pinged")) {
      existing << previous->name;
      continue;
    }
    const auto contact = personById(known ? previous->id : personIdForHandle(handle));
    const auto name = contact.isEmpty() ? bareHandle(handle) : contact.value("name").toString();
    const auto previousQuestion = contact.value("question").toString();
    const bool separate = !known && !contact.isEmpty() &&
                          (contact.value("state").toString() == "pinged" || !previousQuestion.isEmpty() ||
                           contact.value("replyOwed").toBool() || contact.value("remindAt").toDateTime().isValid());
    auto draft = separate || contact.isEmpty() ? newPersonDraft() : contact;
    if(separate) {
      // Reuse Quick Capture's independent question and its verified chat
      // destinations. The earlier reminder and answer state stay untouched.
      draft["_captureHandle"] = bareHandle(handle);
      draft["role"] = contact.value("role");
      draft["color"] = contact.value("color");
    }
    draft["_reviewQuestion"] = address.toVariantMap();
    draft["name"] = separate && handleKey(name) != handleKey(handle) ? name + QStringLiteral(" · @") + bareHandle(handle) : name;
    draft["state"] = "todo";
    draft["question"] = known && !previousQuestion.isEmpty() ? previousQuestion : question;
    (savePerson(draft) ? added : failed).append(name);
  }
  QStringList summary;
  if(!added.isEmpty()) {
    const auto list = added.join(QStringLiteral(", "));
    scope.setLabel(tr_("mr.ping.undone").arg(list));
    summary << tr_("mr.ping.added").arg(list);
  }
  if(!existing.isEmpty()) {
    summary << tr_("mr.ping.existing").arg(existing.join(QStringLiteral(", ")));
  }
  if(!failed.isEmpty()) {
    summary << tr_("mr.ping.failed").arg(failed.join(QStringLiteral(", ")));
  }
  const auto message = summary.join(QStringLiteral(" · "));
  if(added.isEmpty()) {
    emit toast(message, failed.isEmpty() ? QStringLiteral("info") : QStringLiteral("warning"));
  } else {
    emit undoableToast(message, 6);
  }
  return static_cast<int>(added.size());
}

// ---- One reading of a task's CI (dogfood 2026-10-22) ----
// The "provider" of a run read by `gh pr checks` for the git watcher.
namespace {
constexpr auto kGhChecks = "gh-cli";
}  // namespace

AppController::FoldedReview AppController::linkedReview(const Task& issue, const QString& url) const {
  const auto saved = issue.local.reviewLinks.value(url).toObject();
  if(issue.externalProvider != QLatin1String("jira") || saved.isEmpty() ||
     saved.value(QStringLiteral("profile")).toString() != activeProfileId() ||
     saved.value(QStringLiteral("issue")).toString() != issue.externalId ||
     saved.value(QStringLiteral("site")).toString() != issue.externalUrl) {
    return {};
  }
  FoldedReview r;
  r.url = saved.value(QStringLiteral("url")).toString(url);
  r.provider = saved.value(QStringLiteral("provider")).toString();
  r.scope = saved.value(QStringLiteral("scope")).toString();
  if(url != heap::integrations::connections::reviewKey(r.url, r.scope)) {
    return {};
  }
  r.issueAddress = saved.value(QStringLiteral("address")).toString();
  r.project = saved.value(QStringLiteral("project")).toString();
  r.externalId = saved.value(QStringLiteral("ref")).toString();
  r.cardId = saved.value(QStringLiteral("card")).toString();
  r.title = saved.value(QStringLiteral("title")).toString();
  r.details = saved.value(QStringLiteral("details")).toObject();
  r.createdAt = QDateTime::fromString(saved.value(QStringLiteral("created")).toString(), Qt::ISODateWithMs);
  r.updatedAt = QDateTime::fromString(saved.value(QStringLiteral("updated")).toString(), Qt::ISODateWithMs);
  r.seenAt = QDateTime::fromString(saved.value(QStringLiteral("checked")).toString(), Qt::ISODateWithMs);
  r.link = saved.value(QStringLiteral("strength")).toInt();
  return r;
}

// Keep the full set behind the Jira issue's one visible PR. Only replace
// the address just read; notes, worklogs and pending review drafts belong
// to the user. An incomplete list says nothing about a missing request.
bool AppController::storeReviewLinks(const IssueReviews& links, const QString& provider, bool complete, const QSet<QString>& seen) {
  if(links.isEmpty() && !complete && seen.isEmpty()) {
    return false;
  }
  QSet<QString> issueIds(links.keyBegin(), links.keyEnd());
  const auto scope = provider.isEmpty() ? QString() : scopeFingerprintFor(provider);
  if(!provider.isEmpty()) {
    for(const Task& t : m_tasks.items()) {
      if(!t.local.reviewLinks.isEmpty() && t.externalProvider == QLatin1String("jira")) {
        issueIds.insert(t.id);
      }
    }
  }
  bool changed = false;
  for(const auto& id : std::as_const(issueIds)) {
    const int row = m_tasks.indexOfId(id);
    if(row < 0) {
      continue;
    }
    Task issue = m_tasks.items().at(row);
    if(issue.externalProvider != QLatin1String("jira")) {
      continue;
    }
    auto next = issue.local.reviewLinks;
    const auto fresh = links.value(id);
    if(!provider.isEmpty()) {
      for(auto it = issue.local.reviewLinks.constBegin(); it != issue.local.reviewLinks.constEnd(); ++it) {
        const auto old = linkedReview(issue, it.key());
        if(old.provider == provider && old.scope == scope && !fresh.contains(old.url) && (complete || seen.contains(old.url))) {
          next.remove(it.key());
        }
      }
    }
    for(const auto& r : fresh) {
      next.insert(heap::integrations::connections::reviewKey(r.url, r.scope),
                  QJsonObject{{QStringLiteral("profile"), activeProfileId()},
                              {QStringLiteral("url"), r.url},
                              {QStringLiteral("issue"), issue.externalId},
                              {QStringLiteral("site"), issue.externalUrl},
                              {QStringLiteral("address"), r.issueAddress},
                              {QStringLiteral("strength"), r.link},
                              {QStringLiteral("provider"), r.provider},
                              {QStringLiteral("scope"), r.scope},
                              {QStringLiteral("project"), r.project},
                              {QStringLiteral("ref"), r.externalId},
                              {QStringLiteral("card"), r.cardId},
                              {QStringLiteral("title"), r.title},
                              {QStringLiteral("created"), r.createdAt.toString(Qt::ISODateWithMs)},
                              {QStringLiteral("updated"), r.updatedAt.toString(Qt::ISODateWithMs)},
                              {QStringLiteral("checked"), r.seenAt.toString(Qt::ISODateWithMs)},
                              {QStringLiteral("details"), r.details}});
    }
    if(next == issue.local.reviewLinks) {
      continue;
    }
    const auto pick = m_foldedReviews.value(id);
    const auto pickKey = heap::integrations::connections::reviewKey(pick.url, pick.scope);
    if(!pick.url.isEmpty() && issue.local.reviewLinks.contains(pickKey) && !next.contains(pickKey)) {
      m_foldedReviews.remove(id);
      if(m_tasks.gitFactsFor(id).value(QStringLiteral("prUrl")).toString() == pick.url) {
        m_tasks.setGitInfoForId(id, reviewGitFacts({}, {}, {}, {}));
      }
    }
    issue.local.reviewLinks = next;
    m_tasks.upsert(issue);
    changed = true;
  }
  if(changed) {
    bumpMrRevision();
  }
  return changed;
}

bool AppController::selectReviewLink(
    const QString& taskId, const QString& provider, const QString& scope, const QString& subject, bool focus) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || !reviewFoldOn(provider) || scope != scopeFingerprintFor(provider)) {
    return false;
  }
  const auto& issue = m_tasks.items().at(row);
  for(auto it = issue.local.reviewLinks.constBegin(); it != issue.local.reviewLinks.constEnd(); ++it) {
    auto selected = linkedReview(issue, it.key());
    if(heap::ci::keyOf(selected.url) != subject) {
      continue;
    }
    if(selected.provider != provider || selected.scope != scope || jiraIssuesByKey().value(selected.issueAddress) != taskId) {
      continue;
    }
    if(focus) {
      selected.selected = true;
      applyFold(taskId, selected);
      bumpMrRevision();
    }
    return true;
  }
  return false;
}

AppController::ReviewSource AppController::reviewSourceOf(const QString& taskId) const {
  ReviewSource out;
  const int row = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
  if(row < 0) {
    return out;
  }
  const Task& self = m_tasks.items().at(row);
  const auto fromCard = [this, &out](const Task& t) {
    out.found = true;
    out.details = t.externalMeta.details;
    out.sourceId = t.id;
    out.provider = t.externalProvider;
    out.externalId = t.externalId;
    out.project = t.externalMeta.project;
    if(!t.externalMeta.outOfScope && !t.externalMeta.goneUpstream) {
      out.scope = t.externalMeta.scope;
    }
    out.url = t.externalUrl;
    out.since = t.externalMeta.createdAt;
    out.seenAt = m_reviewSeenAt.value(t.externalUrl);
  };
  if(isReviewKind(self.externalMeta.details.value(QStringLiteral("kind")).toString())) {
    fromCard(self);
    return out;
  }
  // Restored snapshots and the active pull use one selection. Looking up
  // a former archived card by bare Jira key would revive rejected links
  // when a second server introduces an ambiguous key.
  const auto picked = m_foldedReviews.constFind(taskId);
  if(picked == m_foldedReviews.constEnd()) {
    return out;
  }
  out.found = true;
  out.details = picked->details;
  out.sourceId = taskId;
  if(!picked->cardId.isEmpty()) {
    const auto index = m_tasks.indexOfId(picked->cardId);
    if(index >= 0) {
      const auto& card = m_tasks.items().at(index);
      if(card.externalProvider == picked->provider && card.externalUrl == picked->url && card.externalMeta.project == picked->project &&
         card.externalId == picked->externalId && card.externalMeta.scope == picked->scope) {
        out.sourceId = card.id;
      }
    }
  }
  out.scope = picked->scope;
  out.provider = picked->provider;
  out.externalId = picked->externalId;
  out.project = picked->project;
  out.url = picked->url;
  out.since = picked->createdAt;
  out.seenAt = picked->seenAt;
  return out;
}

QVariantList AppController::ciHistory(const QString& taskId) const {
  if(taskId.isEmpty() || m_tasks.indexOfId(taskId) < 0) {
    return {};
  }
  const auto src = reviewSourceOf(taskId);
  const auto url = src.found ? src.url : m_tasks.gitFactsFor(taskId).value(QStringLiteral("prUrl")).toString();
  if(url.isEmpty() || (src.found && !src.scope.isEmpty() && src.scope != scopeFingerprintFor(src.provider))) {
    return {};
  }
  const auto provider = url.contains(QStringLiteral("/-/merge_requests/")) ? QStringLiteral("gitlab") : QStringLiteral("github");
  const auto key = ciSeenPrefix(provider) + heap::ci::keyOf(url);
  return m_ciSeen.value(key).history.toVariantList();
}

QVariantMap AppController::ciOf(const QString& taskId) const {
  if(m_tasks.indexOfId(taskId) < 0) {
    return {};
  }
  const ReviewSource src = reviewSourceOf(taskId);
  const QVariantMap details = src.found ? src.details.toVariantMap() : QVariantMap{};
  const bool review = src.found && isReviewKind(details.value(QStringLiteral("kind")).toString());
  const QVariantMap git = m_tasks.gitFactsFor(taskId);
  const QList<heap::git::CiReading> looks = ciLooks(review, details, src.url, src.seenAt, git);
  const heap::git::CiPick pick = heap::git::pickCi(looks);
  if(pick.ci.isEmpty()) {
    return {};
  }
  // The tracker's run, when it is about the commit the answer is about: its
  // link, its number, its time, its jobs. Else only the watcher's word.
  const int used = pick.index >= 0 ? pick.index : pick.staleIndex;
  const heap::git::CiReading& reading = looks.at(used);
  // A retry can change the outcome while keeping both the commit and the
  // pipeline number. A newer watcher verdict cannot identify the old jobs.
  const bool trackerRun = pick.index >= 0 && review && !looks.first().ci.trimmed().isEmpty() &&
                          (used == 0 || (!ciAbout(looks.first()).isEmpty() && ciAbout(looks.first()) == ciAbout(reading) &&
                                         heap::ci::normalState(looks.first().ci) == heap::ci::normalState(reading.ci)));

  QString requestUrl = src.url;
  if(requestUrl.isEmpty()) {
    requestUrl = git.value(QStringLiteral("prUrl")).toString();
  }
  const QString kind = details.value(QStringLiteral("kind")).toString();
  const bool gitlab =
      kind == QLatin1String("mr") || src.provider == QLatin1String("gitlab") || requestUrl.contains(QStringLiteral("/-/merge_requests/"));
  QString url = trackerRun ? details.value(QStringLiteral("pipelineUrl")).toString() : QString();
  if(url.isEmpty()) {
    // The run left no link (GitLab gives one only with a web_url): the
    // request's own pipelines / checks page is where it is.
    url = heap::git::ciPageOf(requestUrl, gitlab);
  }
  QString sha = trackerRun ? details.value(QStringLiteral("ciSha")).toString() : QString();
  if(sha.isEmpty()) {
    sha = ciAbout(reading);
  }
  const QString at = trackerRun ? details.value(QStringLiteral("pipelineAt")).toString() : QString();
  const QString runRef = trackerRun ? details.value(QStringLiteral("ciRef")).toString() : QString();
  const QString state = heap::git::ciWordOf(pick.ci);

  int number = review ? 0 : git.value(QStringLiteral("prNumber")).toInt();
  if(number <= 0 && review) {
    number = QString(src.externalId).remove(QChar('!')).remove(QChar('#')).toInt();
  }
  const bool fetchable = !runRef.isEmpty() && !src.provider.isEmpty() && !src.project.isEmpty() && !requestUrl.isEmpty();
  // A pull request only the git watcher reads (`gh pr view`): its failed
  // checks come from `gh pr checks` (dogfood 2026-10-22).
  const QString ghTarget =
      fetchable || pick.index < 0
          ? QString()
          : heap::git::ghChecksTarget(requestUrl, gitlab, trackerRun, m_gitWatcher && m_gitWatcher->hasGhFor(requestUrl));

  QVariantMap out{
      {QStringLiteral("state"), state},
      {QStringLiteral("observedAt"), reading.seenAt},
      {QStringLiteral("stale"), pick.index < 0},
      {QStringLiteral("staleState"), pick.index < 0 ? heap::git::ciWordOf(looks.at(pick.staleIndex).ci) : QString()},
      {QStringLiteral("url"), url},
      {QStringLiteral("pipeline"), gitlab ? runRef : QString()},
      {QStringLiteral("sha"), sha.left(7)},
      {QStringLiteral("at"), at},
      {QStringLiteral("ago"),
       heap::people::agoShort(QDateTime::fromString(at, Qt::ISODate), QDateTime::currentDateTime(), m_language == QStringLiteral("ru"))},
      {QStringLiteral("ref"), number > 0 ? (gitlab ? QStringLiteral("!") : QStringLiteral("#")) + QString::number(number) : QString()},
      {QStringLiteral("gitlab"), gitlab},
      {QStringLiteral("requestUrl"), requestUrl},
      {QStringLiteral("hasRef"), fetchable || !ghTarget.isEmpty()},
      {QStringLiteral("source"), src.sourceId}};
  if(fetchable || !ghTarget.isEmpty()) {
    // The full address is also the correlation id across the provider signal
    // boundary. A bare PR number or commit can occur in many repositories.
    const QJsonArray address{activeProfileId(),
                             QString::number(m_ciEpoch),
                             src.scope,
                             fetchable ? src.provider : QString(kGhChecks),
                             requestUrl,
                             src.project,
                             kind,
                             src.externalId,
                             ciAbout(reading),
                             sha,
                             runRef,
                             at,
                             state,
                             details.value(QStringLiteral("ciAttempt")).toString()};
    out.insert(QStringLiteral("key"), QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact)));
    // The epoch rejects late responses, but changes when reconnecting.
    // Reading positions are scoped by reviewTarget.returnAddress as well.
    auto runAddress = address;
    runAddress.removeAt(1);
    out.insert(QStringLiteral("runAddress"), QString::fromUtf8(QJsonDocument(runAddress).toJson(QJsonDocument::Compact)));
  }
  if(fetchable) {
    out.insert(QStringLiteral("provider"), src.provider);
    out.insert(QStringLiteral("externalId"), src.externalId);
    out.insert(QStringLiteral("project"), src.project);
    out.insert(QStringLiteral("runRef"), runRef);
    out.insert(QStringLiteral("attempt"), details.value(QStringLiteral("ciAttempt")).toString());
  } else if(!ghTarget.isEmpty()) {
    // One run of the watcher's: the request, the commit, how it ended.
    out.insert(QStringLiteral("provider"), QString(kGhChecks));
  }
  if(const QString key = out.value(QStringLiteral("key")).toString(); !key.isEmpty()) {
    const auto read = m_ciJobsRead.constFind(key);
    if(read != m_ciJobsRead.constEnd() && read->error.isEmpty()) {
      QStringList failedNames;
      for(const QVariant& j : read->jobs) {
        failedNames << j.toMap().value(QStringLiteral("name")).toString();
      }
      out.insert(QStringLiteral("jobsRead"), true);
      out.insert(QStringLiteral("jobs"), read->jobs);
      out.insert(QStringLiteral("total"), read->counts.value(QStringLiteral("total"), 0).toInt());
      out.insert(QStringLiteral("done"), read->counts.value(QStringLiteral("done"), 0).toInt());
      out.insert(QStringLiteral("passed"), read->counts.value(QStringLiteral("passed")).toInt());
      out.insert(QStringLiteral("failed"), read->counts.value(QStringLiteral("failed"), failedNames.size()).toInt());
      out.insert(QStringLiteral("failedNames"), failedNames);
      out.insert(QStringLiteral("firstFailed"), failedNames.value(0));
    }
  }
  return out;
}

void AppController::setForgeProgramsForTest(const QString& gh, const QString& glab) {
  if(m_gitWatcher) {
    m_gitWatcher->setForgePrograms(gh, glab);
  }
}

void AppController::resetCiReads() {
  const auto reset = [this](const QHash<QString, PendingCheck>& pending) {
    for(const auto& item : pending) {
      if(item.address == trackerStatusKey(item.taskId)) {
        m_tasks.setPushRuntime(item.taskId, false, tr_("ticketForm.changed"));
      }
    }
  };
  reset(m_pendingChecks);
  reset(m_pendingPushes);
  ++m_ciEpoch;
  cancelInboxNotification();
  cancelWorklog();
  const auto pendingComments = m_postingComments.keys();
  m_postingComments.clear();
  for(const auto& key : pendingComments) {
    if(key.section(QChar('\n'), 0, 0) == activeProfileId()) {
      emit ticketCommentPosted(key.section(QChar('\n'), 1), false, tr_("draft.unknown"));
    }
  }
  const auto reads = m_commentReads.keys();
  m_commentReads.clear();
  for(const auto& key : reads) {
    const auto taskId = key.section(QChar('\n'), 0, -2);
    const auto cursor = key.section(QChar('\n'), -1).toInt();
    if(cursor > 0) {
      emit ticketCommentPageLoaded(taskId, cursor, {}, tr_("ticket.notConnected"));
    } else {
      emit ticketCommentsLoaded(taskId, {}, tr_("ticket.notConnected"));
    }
  }
  m_reviewSeenAt.clear();
  m_ciJobsRead.clear();
  m_ciLogsRead.clear();
  m_ciJobsAsked.clear();
  m_ciLogsAsked.clear();
  m_ciActions.clear();
  m_reviewActions.clear();
  m_ticketActions.clear();
  m_jiraTransitions.clear();
  m_pendingChecks.clear();
  m_pendingPushes.clear();
  refreshReviewScope();
  for(const auto& provider : m_syncProviders) {
    if(auto* forge = qobject_cast<heap::integrations::RestIssueProvider*>(provider.get())) {
      forge->stopWatchingCi();
    }
  }
  bumpMrRevision();
}

heap::integrations::RestIssueProvider* AppController::reviewProvider(const QString& providerId) const {
  for(const auto& provider : m_syncProviders) {
    if(provider->id() == providerId) {
      return qobject_cast<heap::integrations::RestIssueProvider*>(provider.get());
    }
  }
  return nullptr;
}

heap::integrations::ExternalTask AppController::reviewTask(const ReviewSource& src) const {
  heap::integrations::ExternalTask task;
  task.providerId = src.provider;
  task.project = src.project;
  task.details = src.details;
  task.url = src.url;
  task.externalId = src.externalId;
  task.title = m_threadMrs.value(src.url).title;
  return task;
}

// A projection of the active workspace, never an additional poll or an
// inbox event. Its filters operate only on roles this user already syncs.
QVariantMap AppController::inboxReviews() const {
  const QString profile = activeProfileId();
  const auto name = profileById(profile).value(QStringLiteral("name")).toString();
  const auto& gate = heap::net::FeatureGate::instance();
  QVariantList sources;
  QHash<QString, QString> scopes;
  QSet<QString> folded;
  for(const auto& provider : {QStringLiteral("gitlab"), QStringLiteral("github")}) {
    const auto cfg = integrationConfig(provider);
    if(cfg.value(QStringLiteral("profileId")).toString() != profile) {
      continue;
    }
    scopes.insert(provider, scopeFingerprintFor(provider));
    if(reviewFoldOn(provider)) {
      folded.insert(provider);
    }
    const auto* forge = reviewProvider(provider);
    const auto site = forge ? forge->ticketSite() : cfg.value(QStringLiteral("host")).toString();
    const auto project = cfg.value(provider == QLatin1String("gitlab") ? QStringLiteral("projectId") : QStringLiteral("repo")).toString();
    const bool active = forge && trackerEnabled(provider) && !gate.isPaused(heap::net::features::sync(provider));
    sources.append(QVariantMap{{QStringLiteral("provider"), provider},
                               {QStringLiteral("name"), providerDisplayName(provider)},
                               {QStringLiteral("site"), site},
                               {QStringLiteral("project"), project},
                               {QStringLiteral("active"), active},
                               {QStringLiteral("roles"), forge ? forge->reviewRoles() : QStringList{}}});
  }
  QVariantList rows;
  QSet<QString> shown;
  const auto add = [&](const QString& taskId, const FoldedReview& r) {
    const auto state = r.details.value(QStringLiteral("state")).toString();
    if(r.url.isEmpty() || shown.contains(r.url) || r.scope.isEmpty() || r.scope != scopes.value(r.provider) ||
       (state != QLatin1String("open") && state != QLatin1String("opened"))) {
      return;
    }
    QStringList roles = r.details.value(QStringLiteral("roles")).toVariant().toStringList();
    // GitLab keeps people on the reviewer list after their verdict. An
    // observed review of this version belongs with already reviewed work.
    const auto thread = m_threadMrs.constFind(r.url);
    if(r.provider == QLatin1String("gitlab") && roles.contains(QStringLiteral("reviewer")) && thread != m_threadMrs.cend() &&
       thread->scope == r.scope && thread->profileId == profile) {
      heap::git::MrWaits waits;
      if(judgeWaitMr(*thread, &waits) && !waits.review) {
        roles.removeAll(QStringLiteral("reviewer"));
        roles.append(QStringLiteral("reviewed"));
      }
    }
    shown.insert(r.url);
    const auto head = r.details.value(QStringLiteral("headSha")).toString();
    const auto* forge = reviewProvider(r.provider);
    const auto polling = forge ? forge->reviewPolling(r.url, head) : QVariantMap{};
    const auto checked = polling.value(QStringLiteral("checked")).toDateTime();
    const auto latest = checked.isValid() ? checked : r.seenAt;
    const auto ci = heap::git::pickCi(ciLooks(true, r.details.toVariantMap(), r.url, latest, m_tasks.gitFactsFor(taskId)));
    const auto ref = r.provider == QLatin1String("github") ? QChar('#') + r.externalId : r.externalId;
    const QJsonArray address{profile, taskId, r.scope, r.provider, r.url, r.project, r.externalId, head};
    rows.append(QVariantMap{
        {QStringLiteral("id"), QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact))},
        {QStringLiteral("profile"), profile},
        {QStringLiteral("provider"), r.provider},
        {QStringLiteral("taskId"), taskId},
        {QStringLiteral("url"), r.url},
        {QStringLiteral("roles"), roles},
        {QStringLiteral("title"), r.title},
        {QStringLiteral("ref"), r.project + ref},
        {QStringLiteral("branch"), r.details.value(QStringLiteral("sourceBranch")).toString()},
        {QStringLiteral("head"), head},
        {QStringLiteral("state"), heap::git::ciWordOf(ci.ci)},
        {QStringLiteral("updated"), r.updatedAt},
        {QStringLiteral("checked"), latest},
        {QStringLiteral("checkFailed"),
         !polling.value(QStringLiteral("error")).toString().isEmpty() || (forge && m_liveProbe.value(r.provider).failures > 0)},
        {QStringLiteral("pipeline"),
         ci.index == 0 && r.provider == QLatin1String("gitlab") ? r.details.value(QStringLiteral("ciRef")).toString() : QString()}});
  };
  const auto jira = folded.isEmpty() ? QHash<QString, QString>{} : jiraIssuesByKey();
  for(const Task& t : m_tasks.items()) {
    if(!t.local.reviewLinks.isEmpty()) {
      for(auto it = t.local.reviewLinks.constBegin(); it != t.local.reviewLinks.constEnd(); ++it) {
        const auto r = linkedReview(t, it.key());
        if(folded.contains(r.provider) && jira.value(r.issueAddress) == t.id) {
          add(t.id, r);
        }
      }
    }
    if(t.archived || t.externalMeta.outOfScope || t.externalMeta.goneUpstream || !scopes.contains(t.externalProvider) ||
       !isReviewKind(t.externalMeta.details.value(QStringLiteral("kind")).toString())) {
      continue;
    }
    FoldedReview r;
    r.url = t.externalUrl;
    r.provider = t.externalProvider;
    r.title = t.title;
    r.project = t.externalMeta.project;
    r.externalId = t.externalId;
    r.scope = t.externalMeta.scope;
    r.details = t.externalMeta.details;
    r.updatedAt = t.externalMeta.updatedAt;
    r.seenAt = m_reviewSeenAt.value(r.url);
    add(t.id, r);
  }
  std::stable_sort(rows.begin(), rows.end(), [](const QVariant& a, const QVariant& b) {
    const auto first = a.toMap();
    const auto second = b.toMap();
    const auto at = first.value(QStringLiteral("updated")).toDateTime();
    const auto bt = second.value(QStringLiteral("updated")).toDateTime();
    return at == bt ? first.value(QStringLiteral("url")).toString() < second.value(QStringLiteral("url")).toString() : at > bt;
  });
  return {{QStringLiteral("profile"), profile},
          {QStringLiteral("name"), name},
          {QStringLiteral("sources"), sources},
          {QStringLiteral("rows"), rows}};
}

bool AppController::selectWaitReview(const QString& taskId, const QString& profile, const QString& scope, const QString& url) {
  const auto it = m_threadMrs.constFind(url);
  if(profile != activeProfileId() || it == m_threadMrs.cend() || it->profileId != profile || it->scope != scope || scope.isEmpty() ||
     scope != scopeFingerprintFor(it->provider)) {
    return false;
  }
  const auto provider = it->provider;
  selectReviewLink(taskId, provider, scope, heap::ci::keyOf(url), true);
  const auto current = reviewSourceOf(taskId);
  return current.found && current.provider == provider && current.scope == scope && current.url == url;
}

QVariantMap AppController::reviewWaitCi(const QString& taskId, const QString& url) const {
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  if(mrUrlForTask(taskId) == url || (mrUrlForTask(taskId).isEmpty() && m_tasks.gitFactsFor(taskId).value(QStringLiteral("prUrl")) == url)) {
    return ciOf(taskId);
  }
  const auto provider = url.contains(QStringLiteral("/-/merge_requests/")) ? QStringLiteral("gitlab") : QStringLiteral("github");
  const auto r = linkedReview(m_tasks.items().at(row), heap::integrations::connections::reviewKey(url, scopeFingerprintFor(provider)));
  if(r.url.isEmpty() || r.scope != scopeFingerprintFor(r.provider)) {
    return {};
  }
  const auto ci = heap::git::pickCi(ciLooks(true, r.details.toVariantMap(), r.url, r.seenAt, m_tasks.gitFactsFor(taskId)));
  return {{QStringLiteral("state"), heap::git::ciWordOf(ci.ci)}};
}

QVariantMap AppController::openInboxReview(const QString& id, const QString& action) {
  if(action != QLatin1String("review") && action != QLatin1String("ci")) {
    return {};
  }
  const auto rows = inboxReviews().value(QStringLiteral("rows")).toList();
  for(const auto& row : rows) {
    auto item = row.toMap();
    if(item.value(QStringLiteral("id")).toString() != id) {
      continue;
    }
    const auto taskId = item.value(QStringLiteral("taskId")).toString();
    const auto provider = item.value(QStringLiteral("provider")).toString();
    const auto url = item.value(QStringLiteral("url")).toString();
    selectReviewLink(taskId, provider, scopeFingerprintFor(provider), heap::ci::keyOf(url), true);
    const auto current = reviewSourceOf(taskId);
    if(!current.found || current.url != url || current.provider != provider || current.scope != scopeFingerprintFor(provider)) {
      break;
    }
    item.insert(QStringLiteral("kind"), action);
    return item;
  }
  emit toast(tr_("inbox.missing"), QStringLiteral("warning"));
  return {};
}

void AppController::notifyReviewPolling() {
  ++m_reviewPollingRevision;
  emit reviewPollingChanged();
}

QVariantMap AppController::ciPolling(const QString& taskId) const {
  const auto src = reviewSourceOf(taskId);
  const auto* forge = reviewProvider(src.provider);
  if(!forge || !src.found || src.scope.isEmpty() || !trackerInWorkspace(src.provider) || src.scope != scopeFingerprintFor(src.provider)) {
    return {};
  }
  auto polling = forge->reviewPolling(src.url, src.details.value(QStringLiteral("headSha")).toString());
  const auto& gate = heap::net::FeatureGate::instance();
  const bool automatic = trackerLiveHere(src.provider) && !gate.isPaused(heap::net::features::live(src.provider)) &&
                         !gate.isPaused(heap::net::features::ci(src.provider));
  const bool queued = automatic && polling.value(QStringLiteral("queued")).toBool();
  polling.insert(QStringLiteral("queued"), queued);
  if(queued) {
    polling.insert(QStringLiteral("slotSecs"),
                   heap::integrations::live::probeIntervalSecs(m_livePresence, heap::platform::systemEnergySaverOn()));
  }
  const auto probe = m_liveProbe.value(src.provider);
  const auto retryAt = polling.value(QStringLiteral("retryAt")).toDateTime();
  if(automatic && probe.retryAt > QDateTime::currentDateTime() && (!retryAt.isValid() || probe.retryAt > retryAt)) {
    polling.insert(QStringLiteral("retryAt"), probe.retryAt);
  }
  const auto error = polling.value(QStringLiteral("error")).toString();
  if(!error.isEmpty()) {
    polling.insert(QStringLiteral("error"), ciFailure(*this, error));
  } else if(automatic && probe.failures > 0) {
    polling.insert(QStringLiteral("error"), tr_("ci.pollFailed"));
  }
  return polling;
}

QString AppController::ciRetryAddress(const ReviewSource& src) const {
  const auto owner = heap::integrations::connections::accountScope(src.provider, integrationConfig(src.provider), src.scope);
  const QJsonArray address{activeProfileId(), owner, src.provider, src.url, src.project, src.externalId};
  return QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact));
}

QVariantMap AppController::reviewTarget(const QString& taskId) const {
  const auto src = reviewSourceOf(taskId);
  if(!src.found || src.url.isEmpty() || (src.provider != QLatin1String("github") && src.provider != QLatin1String("gitlab"))) {
    const int count = reviewDraftsAt(taskId, src);
    if(count == 0) {
      return {};
    }
    // No MR remains on this issue. The local browser has no forge address
    // or write capabilities and expires when the profile or account changes.
    const QJsonArray address{activeProfileId(), QString::number(m_ciEpoch), QStringLiteral("drafts"), taskId};
    return {{QStringLiteral("key"), QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact))},
            {QStringLiteral("profile"), activeProfileId()},
            {QStringLiteral("profileName"), profileById(activeProfileId()).value(QStringLiteral("name"))},
            {QStringLiteral("draftCount"), count}};
  }
  const auto cfg = integrationConfig(src.provider);
  const auto* forge = reviewProvider(src.provider);
  const auto& gate = heap::net::FeatureGate::instance();
  const bool connected = forge && !src.scope.isEmpty() && src.scope == scopeFingerprintFor(src.provider) && trackerEnabled(src.provider) &&
                         cfg.value(QStringLiteral("profileId")).toString() == activeProfileId() &&
                         !gate.isPaused(heap::net::features::sync(src.provider)) && forge->matchesReview(reviewTask(src));
  const bool ci = connected && cfg.value(QStringLiteral("ciFacts"), true).toBool() && !gate.isPaused(heap::net::features::ci(src.provider));
  const bool reviewWrite =
      connected && !gate.isPaused(heap::net::features::mrThreads()) && !gate.isPaused(heap::net::features::edit(src.provider));
  const auto head = src.details.value(QStringLiteral("headSha")).toString();
  const auto git = m_tasks.gitFactsFor(taskId);
  const bool moved =
      git.value(QStringLiteral("prUrl")).toString() == src.url && git.value(QStringLiteral("prSeenAt")).toDateTime() > src.seenAt &&
      !git.value(QStringLiteral("prHeadSha")).toString().isEmpty() && git.value(QStringLiteral("prHeadSha")).toString() != head;
  const QJsonArray address{activeProfileId(), QString::number(m_ciEpoch), src.scope, src.provider, src.url, src.project, src.externalId};
  const auto key = QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact));
  // Stable across grant changes only. It cannot authorize a write, which
  // always requires the current key (including the connection epoch).
  auto returnAddress = address;
  returnAddress[1] = heap::integrations::connections::accountScope(src.provider, cfg, src.scope);
  const bool watch = ci && src.provider == QLatin1String("gitlab") && trackerLiveHere(src.provider) &&
                     !gate.isPaused(heap::net::features::live(src.provider));
  const auto openState = src.details.value(QStringLiteral("state")).toString();
  const bool open = openState == QLatin1String("opened") || openState == QLatin1String("open");
  const bool needsRead = !m_ciRetryNeedsRead.isEmpty() && connected && m_ciRetryNeedsRead.contains(ciRetryAddress(src));
  // The number on the review entry is the whole conversation feed (including
  // resolved threads), not just the subset currently waiting for my answer.
  const bool threadsEnabled = mrThreadsOn() && !gate.isPaused(heap::net::features::mrThreads());
  const auto discussion = threadsEnabled && m_threadWatch ? m_threadWatch->factsFor(src.url) : heap::git::MrThreadFacts{};
  const int row = m_tasks.indexOfId(taskId);
  return {
      {QStringLiteral("multipleLinks"), row >= 0 && m_tasks.items().at(row).local.reviewLinks.size() > 1},
      {QStringLiteral("threadsEnabled"), threadsEnabled},
      {QStringLiteral("threadCount"), discussion.ok ? static_cast<int>(discussion.threads.size()) : -1},
      {QStringLiteral("discussionPartial"), discussion.ok && discussion.partial},
      {QStringLiteral("key"), key},
      {QStringLiteral("returnAddress"), QString::fromUtf8(QJsonDocument(returnAddress).toJson(QJsonDocument::Compact))},
      {QStringLiteral("profile"), activeProfileId()},
      {QStringLiteral("profileName"), profileById(activeProfileId()).value(QStringLiteral("name"))},
      {QStringLiteral("draftCount"), reviewDraftsAt(taskId, src)},
      {QStringLiteral("account"), trackerConnectionLabel(src.provider)},
      {QStringLiteral("site"), QUrl(src.url).adjusted(QUrl::RemoveUserInfo).authority()},
      {QStringLiteral("roles"), src.details.value(QStringLiteral("roles")).toVariant().toStringList()},
      {QStringLiteral("project"), src.project},
      {QStringLiteral("provider"), src.provider},
      {QStringLiteral("url"), src.url},
      {QStringLiteral("ref"), src.externalId},
      {QStringLiteral("branch"), src.details.value(QStringLiteral("sourceBranch")).toString()},
      {QStringLiteral("targetBranch"), src.details.value(QStringLiteral("targetBranch")).toString()},
      {QStringLiteral("head"), head},
      {QStringLiteral("moved"), moved},
      {QStringLiteral("open"), open},
      {QStringLiteral("seenAt"), src.seenAt},
      {QStringLiteral("connected"), connected},
      {QStringLiteral("canReadCi"), ci},
      {QStringLiteral("watch"), watch && open},
      {QStringLiteral("watching"), watch && forge->watchingCi(src.url)},
      {QStringLiteral("ciBusy"), m_ciActions.contains(key)},
      {QStringLiteral("reviewBusy"), m_reviewActions.contains(key)},
      {QStringLiteral("retryNeedsRead"), needsRead},
      {QStringLiteral("canRetry"), ci && !needsRead && open && !moved && !head.isEmpty() && cfg.value(QStringLiteral("writeCi")).toBool()},
      {QStringLiteral("writeAvailable"), reviewWrite && open && !moved},
      {QStringLiteral("canComment"), reviewWrite && open && !moved && cfg.value(QStringLiteral("writeComments")).toBool()},
      {QStringLiteral("canReview"), reviewWrite && open && !moved && cfg.value(QStringLiteral("writeReviews")).toBool()}};
}

void AppController::ciCommand(
    const QString& taskId, const QString& targetKey, const QString& runKey, const QString& action, const QString& jobId) {
  const auto target = reviewTarget(taskId);
  const auto providerId = target.value(QStringLiteral("provider")).toString();
  const bool retry = action == QLatin1String("retry");
  const bool watch = action == QLatin1String("watch");
  const auto address = ciRetryAddress(reviewSourceOf(taskId));
  const auto sent = address + QChar('\n') + jobId;
  if(retry && target.value(QStringLiteral("retryNeedsRead")).toBool()) {
    emit ciCommandFinished(taskId, targetKey, tr_("ci.verifyRetry"), false);
    return;
  }
  const auto current = [this, taskId, targetKey, runKey, retry, head = target.value(QStringLiteral("head"))]() {
    const auto now = reviewTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("key")).toString() == targetKey &&
           now.value(QStringLiteral("canReadCi")).toBool() && now.value(QStringLiteral("head")) == head &&
           (!retry || (now.value(QStringLiteral("canRetry")).toBool() && !runKey.isEmpty() &&
                       ciOf(taskId).value(QStringLiteral("key")).toString() == runKey));
  };
  if(!current() || (watch && !target.value(QStringLiteral("watch")).toBool()) || m_ciActions.contains(targetKey)) {
    emit ciCommandFinished(taskId, targetKey, tr_("ci.changed"), false);
    return;
  }
  if(action == QLatin1String("stop")) {
    if(auto* forge = reviewProvider(providerId); forge && target.value(QStringLiteral("watching")).toBool()) {
      forge->stopWatchingCi();
      bumpMrRevision();
      emit ciCommandFinished(taskId, targetKey, {}, true);
    }
    return;
  }
  if(const auto* forge = reviewProvider(providerId); forge && forge->throttledUntil().isValid()) {
    emit ciCommandFinished(
        taskId, targetKey, tr_("ci.backoff").arg(dateTimeLabel(forge->throttledUntil(), QStringLiteral("dayMonth"))), false);
    return;
  }
  QVariantMap job;
  if(retry) {
    const auto jobs = ciOf(taskId).value(QStringLiteral("jobs")).toList();
    for(const auto& row : jobs) {
      if(row.toMap().value(QStringLiteral("id")).toString() == jobId) {
        job = row.toMap();
        break;
      }
    }
    if(job.isEmpty() || m_ciRetrySent.contains(sent)) {
      emit ciCommandFinished(taskId, targetKey, tr_("ci.alreadySent"), false);
      return;
    }
  } else if(!watch && action != QLatin1String("refresh")) {
    return;
  }
  m_ciActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, taskId, targetKey, runKey, providerId, watch, retry, address, sent, current](
                        const heap::integrations::ExternalTask& review, const QString& error) {
    // A timeout may already have launched a deployment. Require an explicit
    // read of this request, then the usual fresh job and confirmation.
    const bool unknown = retry && error == QLatin1String("ci.unconfirmed");
    if(retry && error.isEmpty()) {
      m_ciRetrySent.insert(sent);
    }
    if(!m_ciActions.remove(targetKey)) {
      if(unknown) {
        m_ciRetryNeedsRead.insert(address);
      }
      return;
    }
    const bool valid = current();
    if(unknown) {
      m_ciRetryNeedsRead.insert(address);
    } else if(valid && !retry && !watch && error.isEmpty() && !review.url.isEmpty()) {
      m_ciRetryNeedsRead.remove(address);
    }
    bumpMrRevision();
    if(!valid) {
      emit ciCommandFinished(taskId, targetKey, tr_(retry ? "ci.unconfirmed" : "ci.changed"), false);
      return;
    }
    if(!review.url.isEmpty()) {
      applyReviewCiUpdate(providerId, review);
    }
    if(!error.isEmpty()) {
      emit ciCommandFinished(taskId, targetKey, unknown ? tr_("ci.verifyRetry") : ciFailure(*this, error), false);
      return;
    }
    if(!retry && !runKey.isEmpty()) {
      m_ciJobsRead.remove(runKey);
    }
    const auto nextId = review.details.value(QStringLiteral("retryJobId")).toString();
    QString text;
    if(retry) {
      text = nextId.isEmpty() ? tr_("ci.accepted") : tr_("ci.newJob").arg(nextId);
    } else {
      text = tr_(watch ? "ci.priority" : "ci.refreshed");
    }
    emit ciCommandFinished(taskId, targetKey, text, true);
  };
  ensureFreshToken(
      providerId,
      [this, taskId, providerId, current, job, watch, retry, done]() {
        auto* forge = reviewProvider(providerId);
        if(!forge || !current()) {
          done({}, QStringLiteral("ci.changed"));
          return;
        }
        const auto review = reviewTask(reviewSourceOf(taskId));
        if(retry) {
          forge->retryCiJob(review, job, current, done);
        } else {
          forge->refreshReviewCi(review, watch, done);
        }
      },
      [done]() {
        done({}, QStringLiteral("token refresh failed"));
      });
}

bool AppController::canReadCi(const QString& taskId, const QString& key) const {
  if(key.isEmpty() || ciOf(taskId).value(QStringLiteral("key")).toString() != key) {
    return false;
  }
  return reviewTarget(taskId).value(QStringLiteral("canReadCi")).toBool();
}

void AppController::fetchCiJobs(const QString& taskId) {
  const QVariantMap ci = ciOf(taskId);
  const QString key = ci.value(QStringLiteral("key")).toString();
  if(key.isEmpty()) {
    emit ciJobsLoaded(taskId, {}, tr_("ci.noRun"));
    return;
  }
  const auto read = m_ciJobsRead.constFind(key);
  if(read != m_ciJobsRead.constEnd()) {
    const qint64 age = read->at.secsTo(QDateTime::currentDateTime());
    const bool fresh = !read->error.isEmpty() ? age < kCiFailedReadSecs : (read->over || age < kCiRunningSecs);
    if(fresh) {
      emit ciJobsLoaded(taskId, read->jobs, ciFailure(*this, read->error));
      return;
    }
  }
  // One request a run, however many ask while it is out.
  if(m_ciJobsAsked.contains(key)) {
    QStringList& waiting = m_ciJobsAsked[key];
    if(!waiting.contains(taskId)) {
      waiting.append(taskId);
    }
    return;
  }
  const QString providerId = ci.value(QStringLiteral("provider")).toString();
  if(providerId != QLatin1String(kGhChecks) && heap::net::FeatureGate::instance().isPaused(heap::net::features::ci(providerId))) {
    emit ciJobsLoaded(taskId, {}, ciFailure(*this, QStringLiteral("paused")));
    return;
  }
  m_ciJobsAsked.insert(key, {taskId});
  const QString project = ci.value(QStringLiteral("project")).toString();
  const QString ref = ci.value(QStringLiteral("runRef")).toString();
  const bool over = terminalCi(ci.value(QStringLiteral("state")).toString());
  const auto finish = [this, key, over](const QVariantList& jobs, const QVariantMap& counts, const QString& error) {
    if(!m_ciJobsAsked.contains(key)) {
      return;
    }
    if(m_ciJobsRead.size() >= kCiReadsKept) {
      m_ciJobsRead.clear();
    }
    m_ciJobsRead.insert(key, {jobs, counts, QString(), error, QDateTime::currentDateTime(), over});
    const QStringList waiting = m_ciJobsAsked.take(key);
    for(const QString& id : waiting) {
      if(ciOf(id).value(QStringLiteral("key")).toString() == key) {
        emit ciJobsLoaded(id, jobs, ciFailure(*this, error));
      }
    }
    // The chips say how far the run got and what failed.
    bumpMrRevision();
  };
  // The git watcher's pull request: gh, no tracker and no token.
  if(providerId == QLatin1String(kGhChecks)) {
    const bool asked = m_gitWatcher && m_gitWatcher->fetchPrChecks(ci.value(QStringLiteral("requestUrl")).toString(),
                                                                   [finish](int code, const QByteArray& out) {
                                                                     const heap::git::PrChecks read = heap::git::parseGhPrChecks(out);
                                                                     if(!heap::git::ghPrChecksAnswered(code) || !read.ok) {
                                                                       finish({}, {}, QStringLiteral("gh failed"));
                                                                       return;
                                                                     }
                                                                     finish(read.jobs, read.counts, QString());
                                                                   });
    if(!asked) {
      finish({}, {}, QStringLiteral("not connected"));
    }
    return;
  }
  if(!canReadCi(taskId, key)) {
    finish({}, {}, QStringLiteral("not connected"));
    return;
  }
  ensureFreshToken(
      providerId,
      [this, providerId, taskId, key, project, ref, finish, attempt = ci.value(QStringLiteral("attempt")).toString()]() {
        if(!canReadCi(taskId, key)) {
          finish({}, {}, QStringLiteral("not connected"));
          return;
        }
        for(const auto& provider : m_syncProviders) {
          if(provider->id() != providerId) {
            continue;
          }
          auto* guard = new QObject(this);
          connect(
              provider.get(),
              &heap::integrations::IntegrationProvider::ciJobsFetched,
              guard,
              [guard, key, finish, attempt](const QString& id, const QVariantList& jobs, const QString& error, const QVariantMap& counts) {
                if(id != key) {
                  return;
                }
                guard->deleteLater();
                if(error.isEmpty() && !attempt.isEmpty() && attempt != counts.value(QStringLiteral("attempt")).toString()) {
                  finish({}, {}, QStringLiteral("ci.changed"));
                  return;
                }
                finish(jobs, counts, error);
              });
          provider->fetchCiJobs(key, project, ref);
          return;
        }
        finish({}, {}, QStringLiteral("not connected"));
      },
      [finish]() {
        finish({}, {}, QStringLiteral("token refresh failed"));
      });
}

void AppController::fetchCiLog(const QString& taskId, const QString& jobId) {
  const QVariantMap ci = ciOf(taskId);
  const QString providerId = ci.value(QStringLiteral("provider")).toString();
  const QString runKey = ci.value(QStringLiteral("key")).toString();
  const auto jobs = ci.value(QStringLiteral("jobs")).toList();
  const auto found = std::find_if(jobs.cbegin(), jobs.cend(), [&jobId](const QVariant& item) {
    const auto job = item.toMap();
    return job.value(QStringLiteral("id")).toString() == jobId && job.value(QStringLiteral("hasLog")).toBool();
  });
  if(providerId.isEmpty() || jobId.isEmpty() || found == jobs.cend() || !canReadCi(taskId, runKey)) {
    emit ciLogLoaded(taskId, jobId, QString(), tr_("ci.noRun"));
    return;
  }
  const QString key = runKey + QChar('|') + jobId;
  const auto read = m_ciLogsRead.constFind(key);
  // A failed job's log is final; a failed read waits a few minutes.
  if(read != m_ciLogsRead.constEnd() && (read->error.isEmpty() || read->at.secsTo(QDateTime::currentDateTime()) < kCiFailedReadSecs)) {
    emit ciLogLoaded(taskId, jobId, read->text, ciFailure(*this, read->error));
    return;
  }
  if(m_ciLogsAsked.contains(key)) {
    QStringList& waiting = m_ciLogsAsked[key];
    if(!waiting.contains(taskId)) {
      waiting.append(taskId);
    }
    return;
  }
  if(heap::net::FeatureGate::instance().isPaused(heap::net::features::ci(providerId))) {
    emit ciLogLoaded(taskId, jobId, QString(), ciFailure(*this, QStringLiteral("paused")));
    return;
  }
  m_ciLogsAsked.insert(key, {taskId});
  const QString project = ci.value(QStringLiteral("project")).toString();
  const auto finish = [this, key, runKey, jobId](const QString& text, const QString& error) {
    if(!m_ciLogsAsked.contains(key)) {
      return;
    }
    if(m_ciLogsRead.size() >= kCiReadsKept) {
      m_ciLogsRead.clear();
    }
    m_ciLogsRead.insert(key, {{}, {}, text, error, QDateTime::currentDateTime(), error.isEmpty()});
    const QStringList waiting = m_ciLogsAsked.take(key);
    for(const QString& id : waiting) {
      if(ciOf(id).value(QStringLiteral("key")).toString() == runKey) {
        emit ciLogLoaded(id, jobId, text, ciFailure(*this, error));
      }
    }
  };
  ensureFreshToken(
      providerId,
      [this, providerId, taskId, key, runKey, project, jobId, finish]() {
        if(!canReadCi(taskId, runKey)) {
          finish(QString(), QStringLiteral("not connected"));
          return;
        }
        for(const auto& provider : m_syncProviders) {
          if(provider->id() != providerId) {
            continue;
          }
          auto* guard = new QObject(this);
          connect(provider.get(),
                  &heap::integrations::IntegrationProvider::ciLogFetched,
                  guard,
                  [guard, key, jobId, finish](const QString& id, const QString& job, const QString& text, const QString& error) {
                    if(id != key || job != jobId) {
                      return;
                    }
                    guard->deleteLater();
                    finish(text, error);
                  });
          provider->fetchCiLog(key, project, jobId);
          return;
        }
        finish(QString(), QStringLiteral("not connected"));
      },
      [finish]() {
        finish(QString(), QStringLiteral("token refresh failed"));
      });
}
