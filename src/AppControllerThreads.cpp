// "Ждут меня" (dogfood 2026-10-21 item 2): the owner kept in their head where
// on a merge / pull request they were pinged and which threads were left
// unanswered. Now the sidebar says so, oldest wait first; the MR card under
// the cursor says "1 тред ждёт тебя"; the MR's document lists its open
// threads, waiting on me and waiting on them.
//
// Where it comes from: the review requests a tracker pull already brought
// (mergeExternalTasks → noteThreadMrs) and, for each open one, its threads —
// read through ForgeApi's gate (back-off, breaker, ≤2 in flight, dedupe) and
// only when the list says the request moved: its updated_at or its note
// count. A quiet request is never asked again (incident 2026-10-20: a
// company GitLab took a re-asked request for brute force). Read only:
// nothing is posted, resolved or reacted to.

#include "AppController.h"

#include "git/ForgeApi.h"
#include "git/MrThreads.h"
#include "integrations/IntegrationTypes.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TrackerConnections.h"
#include "net/FeatureGate.h"
#include "people/PingTime.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSet>

#include <algorithm>
#include <utility>

namespace {

bool isOpenState(const QString& state) {
  return state == QLatin1String("open") || state == QLatin1String("opened");
}

QString threadProviderFromUrl(const QString& url) {
  return QUrl(url).path().contains(QStringLiteral("/-/merge_requests/")) ? QStringLiteral("gitlab") : QStringLiteral("github");
}

// "Вчера" is "1 дн"; under a minute is still a minute ("написал 1 мин назад").
QString agoAtLeastMinute(const QDateTime& since, const QDateTime& now, bool ru) {
  if(!since.isValid()) {
    return {};
  }
  const QDateTime from = since.secsTo(now) < 60 ? now.addSecs(-60) : since;
  return heap::people::agoShort(from, now, ru);
}

QString excerptOf(const QString& body) {
  QString s = body.simplified();
  // Quoted lines and code fences say little in one line.
  s.remove(QStringLiteral("```"));
  constexpr int kMax = 160;
  if(s.size() > kMax) {
    s = s.left(kMax - 1).trimmed() + QChar(0x2026);
  }
  return s;
}

}  // namespace

heap::git::MrThreadWatch* AppController::threadWatch() {
  if(m_threadWatch == nullptr) {
    m_threadWatch = new heap::git::MrThreadWatch(forgeApi(), this);
    connect(m_threadWatch, &heap::git::MrThreadWatch::changed, this, [this]() {
      // A read landed (or the list moved): what stopped waiting goes.
      reconcileWaits(true);
      ++m_mrThreadsRev;
      emit mrThreadsChanged();
      bumpMrRevision();
    });
  }
  return m_threadWatch;
}

bool AppController::mrThreadsOn() const {
  return settingsMap().value("git").toMap().value("mrThreads", true).toBool();
}

void AppController::noteThreadMrs(const QString& providerId, const QVector<heap::integrations::ExternalTask>& issues, bool complete) {
  if(providerId != QLatin1String("gitlab") && providerId != QLatin1String("github")) {
    return;
  }
  QSet<QString> seen;
  const auto scope = scopeFingerprintFor(providerId);
  const auto owner = heap::integrations::connections::accountScope(providerId, integrationConfig(providerId), scope);
  const auto* forge = reviewProvider(providerId);
  for(const heap::integrations::ExternalTask& ext : issues) {
    const QString kind = ext.details.value(QStringLiteral("kind")).toString();
    if((kind != QLatin1String("mr") && kind != QLatin1String("pr")) || ext.url.isEmpty()) {
      continue;
    }
    if(forge && !forge->matchesReview(ext)) {
      continue;
    }
    ThreadMr mr;
    mr.profileId = activeProfileId();
    mr.scope = scope;
    mr.owner = owner;
    mr.provider = providerId;
    mr.url = ext.url;
    mr.project = ext.project;
    mr.title = ext.title;
    mr.author = ext.author;
    mr.createdAt = ext.createdAt;
    mr.updatedAt = ext.updatedAt;
    mr.notes = ext.commentCount;
    mr.number = QString(ext.externalId).remove(QChar('!')).remove(QChar('#')).toInt();
    mr.open = isOpenState(ext.details.value(QStringLiteral("state")).toString());
    mr.requestedFromMe = providerId == QLatin1String("github") && !ext.details.contains(QStringLiteral("reviewers")) &&
                         ext.details.value(QStringLiteral("roles")).toArray().contains(QStringLiteral("reviewer"));
    for(const auto& r : ext.details.value(QStringLiteral("reviewers")).toArray()) {
      mr.reviewers << r.toString();
    }
    seen.insert(mr.url);
    m_threadMrs.insert(mr.url, mr);
  }
  if(complete) {
    m_threadMrs.removeIf([&](const QHash<QString, ThreadMr>::iterator& it) {
      return it.value().provider == providerId && it.value().me.isEmpty() && !seen.contains(it.key());
    });
  }
  syncMrThreads();
  // The pull succeeded: a request closed or merged since leaves the list.
  reconcileWaits(true);
}

void AppController::refreshReviewScope() {
  m_threadLoginAsked.clear();
  m_waitsSyncedAt = {};
  // A change of host, user or binding must not send old project names to
  // the next connection. Simply switching workspaces keeps its local rows.
  for(const auto& id : {QStringLiteral("github"), QStringLiteral("gitlab")}) {
    const auto scope = scopeFingerprintFor(id);
    const auto bound = integrationConfig(id).value(QStringLiteral("profileId")).toString();
    m_threadMrs.removeIf([&](const QHash<QString, ThreadMr>::iterator& it) {
      const auto& mr = it.value();
      if(mr.provider != id || !mr.me.isEmpty() || (mr.profileId == bound && mr.scope == scope && reviewProvider(id))) {
        return false;
      }
      m_waitsKnown.remove(mr.url);
      m_threadLogins.remove(id);
      if(m_threadWatch) {
        m_threadWatch->forget(mr.url);
      }
      return true;
    });
  }
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}

bool AppController::waitInScope(const heap::waits::Row& row) const {
  // Older daily snapshots carry no profile. Only show them if this
  // workspace still contains a card at that exact address.
  if(row.profileId.isEmpty()) {
    return !taskIdForMrUrl(row.url).isEmpty();
  }
  return row.profileId == activeProfileId() && trackerMatchesScope(row.flavor, row.scope);
}

void AppController::syncMrThreads() {
  if(!mrThreadsOn()) {
    if(m_threadWatch != nullptr) {
      m_threadWatch->clear();
    }
    return;
  }
  if(m_threadMrs.isEmpty() && m_threadWatch == nullptr) {
    return;
  }
  const QList<heap::git::ForgeAuth> creds = forgeCredentials();
  QHash<QString, heap::git::ForgeAuth> authOf;
  for(const heap::git::ForgeAuth& a : creds) {
    authOf.insert(a.providerId, a);
  }
  QSet<QString> needLogin;
  for(const ThreadMr& mr : std::as_const(m_threadMrs)) {
    if(mr.open && mr.profileId == activeProfileId() && mr.me.isEmpty() && authOf.contains(mr.provider)) {
      needLogin.insert(mr.provider);
    }
  }
  m_threadLogins.clear();
  for(const heap::git::ForgeAuth& a : creds) {
    const QString login = m_forgeLogins.value(a.apiBase);
    m_threadLogins.insert(a.providerId, login);
    // Who I am there: asked once per launch (and shared with CODEOWNERS);
    // without it nothing is read and nothing shown.
    if(login.isEmpty() && needLogin.contains(a.providerId) && !m_threadLoginAsked.contains(a.apiBase)) {
      m_threadLoginAsked.insert(a.apiBase);
      forgeApi()->fetchLogin(a.withFeature(heap::net::features::mrThreads()), [this, a, epoch = m_ciEpoch](const QString& me, int) {
        if(!me.isEmpty() && m_ciEpoch == epoch) {
          m_forgeLogins.insert(a.apiBase, me);
          syncMrThreads();
        }
      });
    }
  }
  QList<heap::git::WatchedMr> list;
  list.reserve(m_threadMrs.size());
  for(const ThreadMr& mr : std::as_const(m_threadMrs)) {
    heap::git::WatchedMr w;
    w.url = mr.url;
    w.auth = mr.me.isEmpty() ? authOf.value(mr.provider) : heap::git::ForgeAuth{};
    w.project = mr.project;
    w.number = mr.number;
    w.stamp = heap::git::threadStamp(mr.updatedAt, mr.notes);
    w.me = threadMeFor(mr);
    w.open = mr.open;
    list.append(w);
  }
  threadWatch()->sync(list);
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}

QString AppController::threadMeFor(const ThreadMr& mr) const {
  if(mr.profileId != activeProfileId()) {
    return {};
  }
  return mr.me.isEmpty() ? m_threadLogins.value(mr.provider) : mr.me;
}

QString AppController::taskIdForMrUrl(const QString& url) const {
  if(url.isEmpty()) {
    return {};
  }
  for(const Task& t : m_tasks.items()) {
    if(!t.archived && t.externalUrl == url && trackerMatchesScope(t.externalProvider, t.externalMeta.scope)) {
      return t.id;
    }
  }
  // Folded into a Jira issue (APP-293): the issue's card is the request's.
  for(auto it = m_foldedReviews.constBegin(); it != m_foldedReviews.constEnd(); ++it) {
    if(it->url == url && m_tasks.indexOfId(it.key()) >= 0 && trackerMatchesScope(it->provider, it->scope)) {
      return it.key();
    }
  }
  const auto provider = threadProviderFromUrl(url);
  const auto key = heap::integrations::connections::reviewKey(url, scopeFingerprintFor(provider));
  QHash<QString, QString> jira;
  for(const Task& issue : m_tasks.items()) {
    if(issue.local.reviewLinks.contains(key)) {
      if(jira.isEmpty()) {
        jira = jiraIssuesByKey();
      }
      const auto review = linkedReview(issue, key);
      if(!review.url.isEmpty() && reviewFoldOn(review.provider) && review.scope == scopeFingerprintFor(review.provider) &&
         jira.value(review.issueAddress) == issue.id) {
        return issue.id;
      }
    }
  }
  return {};
}

QString AppController::mrUrlForTask(const QString& taskId) const {
  const int row = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  const auto& t = m_tasks.items().at(row);
  const bool card = isReviewItem(t);
  const auto fold = m_foldedReviews.constFind(taskId);
  if(!card && fold == m_foldedReviews.cend()) {
    return {};
  }
  const auto& url = card ? t.externalUrl : fold->url;
  const auto& provider = card ? t.externalProvider : fold->provider;
  const auto& scope = card ? t.externalMeta.scope : fold->scope;
  const auto mr = m_threadMrs.constFind(url);
  if(mr == m_threadMrs.cend() || mr->profileId != activeProfileId() || mr->provider != provider ||
     (scope != mr->scope && !(scope.isEmpty() && ownsLegacyThreadMark(url)))) {
    return {};
  }
  return url;
}

namespace {

struct Judged {
  QString url;
  heap::git::MrWaits waits;
};

}  // namespace

bool AppController::judgeWaitMr(const ThreadMr& mr, heap::git::MrWaits* out) const {
  const QString me = threadMeFor(mr);
  if(!mr.open || me.isEmpty()) {
    return false;
  }
  const heap::git::MrThreadFacts facts = m_threadWatch != nullptr ? m_threadWatch->factsFor(mr.url) : heap::git::MrThreadFacts{};
  // GitLab keeps a reviewer listed after the review: only its threads
  // and pushes say whether one is still owed.
  if(!facts.ok && mr.provider == QLatin1String("gitlab")) {
    return false;
  }
  heap::git::MrBrief brief;
  brief.url = mr.url;
  brief.author = mr.author;
  brief.reviewers = mr.reviewers;
  if(mr.requestedFromMe) {
    brief.reviewers.append(me);
  }
  brief.createdAt = mr.createdAt;
  brief.open = true;
  brief.reviewersPending = mr.provider == QLatin1String("github");
  *out = heap::git::summarizeWaits(brief, facts, me, threadIgnoresOf(mr.url));
  // GitHub without its threads: a review still asked counts, a clear
  // verdict does not (nothing was read).
  return facts.ok || out->waitsOnMe();
}

namespace {

QString refOf(bool gitlab, int number) {
  return (gitlab ? QStringLiteral("!") : QStringLiteral("#")) + QString::number(number);
}

// A row out of what was last seen (held, leaving or brought back): no
// thread to open, the request's page instead.
QVariantMap snapshotRow(const heap::waits::Row& r, const QDateTime& now, bool ru) {
  return QVariantMap{{QStringLiteral("url"), r.url},
                     {QStringLiteral("profileId"), r.profileId},
                     {QStringLiteral("scope"), r.scope},
                     {QStringLiteral("project"), r.project},
                     {QStringLiteral("provider"), r.flavor},
                     {QStringLiteral("ref"), r.ref},
                     {QStringLiteral("ticket"), QString()},
                     {QStringLiteral("threads"), QVariantList()},
                     {QStringLiteral("reviewAgo"), QString()},
                     {QStringLiteral("ciFailed"), QString()},
                     {QStringLiteral("ciAgo"), QString()},
                     {QStringLiteral("title"), r.title},
                     {QStringLiteral("reason"), r.review ? QStringLiteral("review") : QStringLiteral("threads")},
                     {QStringLiteral("count"), r.count},
                     {QStringLiteral("review"), r.review},
                     {QStringLiteral("who"), QString()},
                     {QStringLiteral("since"), r.since},
                     {QStringLiteral("ago"), heap::people::agoShort(r.since, now, ru)},
                     {QStringLiteral("openUrl"), r.url},
                     {QStringLiteral("flavor"), r.flavor},
                     {QStringLiteral("ci"), r.ci ? QStringLiteral("failed") : QString()},
                     {QStringLiteral("taskId"), r.taskId}};
}

// Into the list by its wait, the longest first (the live rows' order).
void insertBySince(QVariantList& rows, const QVariantMap& row) {
  const QDateTime since = row.value(QStringLiteral("since")).toDateTime();
  qsizetype at = rows.size();
  if(since.isValid()) {
    for(qsizetype i = 0; i < rows.size(); ++i) {
      const QDateTime other = rows.at(i).toMap().value(QStringLiteral("since")).toDateTime();
      if(other.isValid() && other > since) {
        at = i;
        break;
      }
    }
  }
  rows.insert(at, row);
}

}  // namespace

QVariantList AppController::mrWaitRows() const {
  QVariantList rows;
  collectMrWaits(&rows);
  return rows;
}

QVariantMap AppController::mrWaitSummary() const {
  const int count = collectMrWaits(nullptr);
  // Fading rows are already in today's history. They keep the section
  // accessible but no longer contribute to the badge.
  return {{QStringLiteral("liveCount"), count}, {QStringLiteral("hasAny"), count > 0 || collectGoneWaits(nullptr)}};
}

int AppController::collectMrWaits(QVariantList* rows) const {
  if(!mrThreadsOn()) {
    return 0;
  }
  const bool ru = m_language == QStringLiteral("ru");
  const QDateTime now = waitsNow();
  int count = 0;
  QList<Judged> judged;
  QSet<QString> listed;
  for(const ThreadMr& mr : std::as_const(m_threadMrs)) {
    heap::git::MrWaits w;
    if(!judgeWaitMr(mr, &w) || !w.waitsOnMe()) {
      continue;
    }
    // A snoozed request must not come back as a held or returned row.
    listed.insert(mr.url);
    if(mrWaitSnoozed(mr.url)) {
      continue;
    }
    ++count;
    if(rows) {
      judged.append({mr.url, std::move(w)});
    }
  }
  std::sort(judged.begin(), judged.end(), [](const Judged& a, const Judged& b) {
    return heap::git::waitsLonger(a.waits, a.url, b.waits, b.url);
  });
  for(const Judged& j : std::as_const(judged)) {
    const ThreadMr mr = m_threadMrs.value(j.url);
    const QString pid = j.waits.who.isEmpty() ? QString() : personIdForHandle(j.waits.who);
    const int prow = pid.isEmpty() ? -1 : m_people.indexOfId(pid);
    QString who = prow >= 0 ? m_people.items().at(prow).name : j.waits.who;
    if(who.startsWith(QLatin1Char('@'))) {
      who = who.mid(1);
    }
    const bool gitlab = mr.provider == QLatin1String("gitlab");
    const QString taskId = taskIdForMrUrl(mr.url);
    // "✕ CI" on the row: the same reading as the card's (dogfood 2026-10-22).
    const QVariantMap ciMap = taskId.isEmpty() ? QVariantMap() : reviewWaitCi(taskId, mr.url);
    const QString ci = ciMap.value(QStringLiteral("state")).toString();
    const QString ref = refOf(gitlab, mr.number);
    // The ticket the request is folded into, when it is not the request
    // itself ("!2342 · TEL-401198" on the row's card).
    QString ticket;
    const int trow = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
    if(trow >= 0) {
      const QString key = externalKeyOf(m_tasks.items().at(trow));
      if(!key.isEmpty() && key != ref && key != QString::number(mr.number)) {
        ticket = key;
      }
    }
    // Each thread that waits, for the row's card: who and since when; the
    // first one is what i (or the middle button) sets aside.
    QVariantList waiting;
    for(const heap::git::ThreadItem& item : j.waits.items) {
      if(item.verdict.wait != heap::git::ThreadWait::OnMe) {
        continue;
      }
      QString by = item.verdict.who;
      const QString bpid = by.isEmpty() ? QString() : personIdForHandle(by);
      const int bprow = bpid.isEmpty() ? -1 : m_people.indexOfId(bpid);
      if(bprow >= 0) {
        by = m_people.items().at(bprow).name;
      }
      if(by.startsWith(QLatin1Char('@'))) {
        by = by.mid(1);
      }
      waiting.append(QVariantMap{{QStringLiteral("id"), item.thread.id},
                                 {QStringLiteral("last"), item.thread.notes.isEmpty() ? QString() : item.thread.notes.last().id},
                                 {QStringLiteral("who"), by},
                                 {QStringLiteral("reason"), item.verdict.reason},
                                 {QStringLiteral("ago"), heap::people::agoShort(item.verdict.since, now, ru)},
                                 {QStringLiteral("url"), item.verdict.url.isEmpty() ? mr.url : item.verdict.url}});
    }
    rows->append(
        QVariantMap{{QStringLiteral("url"), mr.url},
                    {QStringLiteral("profileId"), mr.profileId},
                    {QStringLiteral("scope"), mr.scope},
                    {QStringLiteral("project"), mr.project},
                    {QStringLiteral("provider"), mr.provider},
                    {QStringLiteral("ref"), ref},
                    {QStringLiteral("ticket"), ticket},
                    {QStringLiteral("threads"), waiting},
                    {QStringLiteral("reviewAgo"), j.waits.review ? heap::people::agoShort(j.waits.reviewSince, now, ru) : QString()},
                    {QStringLiteral("ciFailed"), ciMap.value(QStringLiteral("failedNames")).toStringList().join(QStringLiteral(", "))},
                    {QStringLiteral("ciAgo"), ciMap.value(QStringLiteral("ago")).toString()},
                    {QStringLiteral("title"), mr.title},
                    {QStringLiteral("reason"), j.waits.reason},
                    {QStringLiteral("count"), j.waits.onMe},
                    {QStringLiteral("review"), j.waits.review},
                    {QStringLiteral("who"), who},
                    {QStringLiteral("since"), j.waits.since},
                    {QStringLiteral("ago"), heap::people::agoShort(j.waits.since, now, ru)},
                    {QStringLiteral("openUrl"), j.waits.url.isEmpty() ? mr.url : j.waits.url},
                    {QStringLiteral("flavor"), gitlab ? QStringLiteral("gitlab") : QStringLiteral("github")},
                    {QStringLiteral("ci"), ci},
                    {QStringLiteral("taskId"), taskId}});
  }
  // Seen waiting, now not read (the forge unreachable, the read failed):
  // nothing leaves without a sync, the row stays as it was.
  for(auto it = m_waitsKnown.constBegin(); it != m_waitsKnown.constEnd(); ++it) {
    const auto mr = m_threadMrs.constFind(it.key());
    heap::git::MrWaits w;
    if(listed.contains(it.key()) || mr == m_threadMrs.constEnd() || !mr->open || threadMeFor(*mr).isEmpty() || judgeWaitMr(*mr, &w) ||
       mrWaitSnoozed(it.key())) {
      continue;
    }
    ++count;
    listed.insert(it.key());
    if(rows) {
      QVariantMap row = snapshotRow(it.value(), now, ru);
      row.insert(QStringLiteral("held"), true);
      insertBySince(*rows, row);
    }
  }
  // Just went: struck through for a moment; and what was brought back today.
  if(m_waitsDay.date == now.date() && (rows || !m_waitsDay.back.isEmpty())) {
    for(const heap::waits::Gone& g : m_waitsDay.gone) {
      if(listed.contains(g.row.url) || !waitInScope(g.row)) {
        continue;
      }
      const bool back = m_waitsDay.back.contains(g.row.url);
      if((!back && !heap::waits::leaving(g, now)) || (back && mrWaitSnoozed(g.row.url))) {
        continue;
      }
      if(back) {
        ++count;
      }
      listed.insert(g.row.url);
      if(rows) {
        QVariantMap row = snapshotRow(g.row, now, ru);
        row.insert(back ? QStringLiteral("returned") : QStringLiteral("leaving"), true);
        row.insert(QStringLiteral("why"), g.why);
        insertBySince(*rows, row);
      }
    }
  }
  return count;
}

QDateTime AppController::waitsNow() const {
  return m_waitsClock.isValid() ? m_waitsClock : QDateTime::currentDateTime();
}

void AppController::setWaitsClockForTest(const QDateTime& now) {
  m_waitsClock = now;
  scheduleWaitsExpiry();
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}

void AppController::scheduleWaitsExpiry() {
  // A fixed test clock advances only via setWaitsClockForTest().
  const int ms = m_waitsClock.isValid() ? 0 : heap::waits::nextFadeMs(m_waitsDay, waitsNow());
  if(ms == 0) {
    if(m_waitsLeaveTimer != nullptr) {
      m_waitsLeaveTimer->stop();
    }
    return;
  }
  if(m_waitsLeaveTimer == nullptr) {
    m_waitsLeaveTimer = new QTimer(this);
    m_waitsLeaveTimer->setSingleShot(true);
    // A coarse timer may fire while the row still counts as leaving.
    m_waitsLeaveTimer->setTimerType(Qt::PreciseTimer);
    connect(m_waitsLeaveTimer, &QTimer::timeout, this, [this]() {
      scheduleWaitsExpiry();
      ++m_mrThreadsRev;
      emit mrThreadsChanged();
    });
  }
  m_waitsLeaveTimer->start(ms);
}

QJsonObject AppController::waitsDayJson() const {
  QJsonObject o = heap::waits::dayToJson(m_waitsDay);
  if(!m_pingsRead.isEmpty()) {
    o.insert(QStringLiteral("pingsRead"), m_pingsRead);
  }
  return o;
}

QHash<QString, heap::waits::Observation> AppController::observeWaits() {
  QHash<QString, heap::waits::Observation> out;
  const bool on = mrThreadsOn();
  QSet<QString> urls;
  for(auto it = m_waitsKnown.constBegin(); it != m_waitsKnown.constEnd(); ++it) {
    urls.insert(it.key());
  }
  for(auto it = m_threadMrs.constBegin(); it != m_threadMrs.constEnd(); ++it) {
    urls.insert(it.key());
  }
  for(const QString& url : std::as_const(urls)) {
    heap::waits::Observation o;
    const auto mr = m_threadMrs.constFind(url);
    const bool found = mr != m_threadMrs.constEnd();
    const bool outsideScope = !on || (found && (mr->profileId != activeProfileId() || (mr->open && threadMeFor(*mr).isEmpty())));
    if(outsideScope) {
      o.seen = heap::waits::Seen::Off;
    } else if(!found || !mr->open) {
      o.seen = heap::waits::Seen::Closed;
    } else {
      heap::git::MrWaits w;
      if(!judgeWaitMr(*mr, &w)) {
        o.seen = heap::waits::Seen::Unknown;
      } else {
        const bool gitlab = mr->provider == QLatin1String("gitlab");
        o.row.url = url;
        o.row.profileId = mr->profileId;
        o.row.scope = mr->scope;
        o.row.project = mr->project;
        o.row.title = mr->title;
        o.row.ref = refOf(gitlab, mr->number);
        o.row.taskId = taskIdForMrUrl(url);
        inboxWaits(*mr, w, o.row.taskId, waitsNow());
        o.row.flavor = gitlab ? QStringLiteral("gitlab") : QStringLiteral("github");
        o.row.count = w.onMe;
        o.row.review = w.review;
        o.row.ci =
            !o.row.taskId.isEmpty() && reviewWaitCi(o.row.taskId, url).value(QStringLiteral("state")).toString() == QLatin1String("failed");
        o.row.since = w.since;
        o.seen = w.waitsOnMe() ? heap::waits::Seen::Waits : heap::waits::Seen::Clear;
      }
    }
    out.insert(url, o);
  }
  return out;
}

void AppController::reconcileWaits(bool logGone) {
  const QDateTime now = waitsNow();
  const QHash<QString, heap::waits::Observation> seen = observeWaits();
  const heap::waits::Result r = heap::waits::reconcile(m_waitsKnown, seen, now, logGone);
  m_waitsKnown = r.known;
  if(logGone) {
    m_waitsSyncedAt = now;
  }
  const QJsonObject before = heap::waits::dayToJson(m_waitsDay);
  heap::waits::rollDay(m_waitsDay, now.date());
  // Waits again: a row of the list, not "ушло".
  for(auto it = r.known.constBegin(); it != r.known.constEnd(); ++it) {
    heap::waits::forgetGone(m_waitsDay, it.key());
  }
  if(!r.gone.isEmpty()) {
    heap::waits::addGone(m_waitsDay, r.gone, now.date());
  }
  if(before != heap::waits::dayToJson(m_waitsDay)) {
    scheduleWaitsExpiry();
    scheduleSave();
  }
}

QVariantList AppController::mrWaitsGoneToday() const {
  QVariantList out;
  collectGoneWaits(&out);
  return out;
}

bool AppController::collectGoneWaits(QVariantList* rows) const {
  if(m_waitsDay.date != waitsNow().date()) {
    return false;
  }
  for(const heap::waits::Gone& g : m_waitsDay.gone) {
    if(m_waitsDay.back.contains(g.row.url) || !waitInScope(g.row)) {
      continue;
    }
    if(!rows) {
      return true;
    }
    rows->append(QVariantMap{{QStringLiteral("url"), g.row.url},
                             {QStringLiteral("title"), g.row.title},
                             {QStringLiteral("ref"), g.row.ref},
                             {QStringLiteral("why"), g.why},
                             {QStringLiteral("at"), g.at},
                             {QStringLiteral("taskId"), g.row.taskId},
                             {QStringLiteral("flavor"), g.row.flavor}});
  }
  return rows && !rows->isEmpty();
}

QDateTime AppController::mrWaitsSyncedAt() const {
  return m_waitsSyncedAt;
}

bool AppController::returnMrWait(const QString& url) {
  const QDateTime now = waitsNow();
  heap::waits::rollDay(m_waitsDay, now.date());
  const bool known = std::any_of(m_waitsDay.gone.cbegin(), m_waitsDay.gone.cend(), [&](const heap::waits::Gone& g) {
    return g.row.url == url && waitInScope(g.row);
  });
  if(!known || m_waitsDay.back.contains(url)) {
    return false;
  }
  m_waitsDay.back.insert(url);
  scheduleWaitsExpiry();
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  scheduleSave();
  return true;
}

QString AppController::threadPreferenceKey(const QString& url) const {
  if(url.isEmpty()) {
    return {};
  }
  const auto it = m_threadMrs.constFind(url);
  const auto provider = it != m_threadMrs.cend() ? it->provider : threadProviderFromUrl(url);
  const auto owner =
      it != m_threadMrs.cend() && it->profileId == activeProfileId() && !it->owner.isEmpty()
          ? it->owner
          : heap::integrations::connections::accountScope(provider, integrationConfig(provider), scopeFingerprintFor(provider));
  const QJsonArray tuple{activeProfileId(), provider, owner};
  return QString::fromUtf8(QJsonDocument(tuple).toJson(QJsonDocument::Compact)) + QChar('\n') + url;
}

// Pre-account marks knew only a URL. Never take one over on a named
// connection or when a different local card also claims that address.
bool AppController::ownsLegacyThreadMark(const QString& url) const {
  const auto provider = threadProviderFromUrl(url);
  const auto cfg = integrationConfig(provider);
  const auto bound = cfg.value(QStringLiteral("profileId")).toString();
  if(!cfg.value(QStringLiteral("connectionId")).toString().isEmpty() || (!bound.isEmpty() && bound != activeProfileId())) {
    return false;
  }
  const auto otherOwner = [&](const auto& cards, bool otherProfile) {
    for(const auto& task : cards) {
      if(task.externalProvider == provider && task.externalUrl == url &&
         (otherProfile || !heap::integrations::connections::scopePrefix(task.externalMeta.scope).isEmpty())) {
        return true;
      }
      for(auto link = task.local.reviewLinks.constBegin(); link != task.local.reviewLinks.constEnd(); ++link) {
        if(link.key().section(QChar('\n'), -1) == url && (otherProfile || link.key() != url)) {
          return true;
        }
      }
    }
    return false;
  };
  if(otherOwner(m_tasks.items(), false)) {
    return false;
  }
  for(const auto& profile : m_profiles) {
    if(profile.id != activeProfileId() && otherOwner(profile.tasks, true)) {
      return false;
    }
  }
  return !url.isEmpty();
}

bool AppController::threadActionCurrent(const QString& url, const QVariantMap& origin) const {
  const auto mr = m_threadMrs.constFind(url);
  if(mr == m_threadMrs.cend() || mr->profileId != activeProfileId() || !trackerMatchesScope(mr->provider, mr->scope)) {
    return false;
  }
  return origin.isEmpty() || (origin.value(QStringLiteral("profileId")).toString() == mr->profileId &&
                              origin.value(QStringLiteral("scope")).toString() == mr->scope &&
                              origin.value(QStringLiteral("provider")).toString() == mr->provider &&
                              origin.value(QStringLiteral("mrUrl"), origin.value(QStringLiteral("url"))).toString() == url);
}

void AppController::setWaitSnoozes(const QJsonObject& next) {
  if(next == m_waitSnoozes) {
    return;
  }
  m_waitSnoozes = next;
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  scheduleSave();
}

bool AppController::snoozeMrWait(const QString& url, const QVariantMap& origin) {
  const QDateTime now = waitsNow();
  if(!threadActionCurrent(url, origin) || mrWaitSnoozed(url)) {
    return false;
  }
  const QDateTime wake = heap::waits::snoozeWake(now, m_workdayStart);
  QJsonObject next = heap::waits::pruneSnoozes(m_waitSnoozes, now);
  next.insert(threadPreferenceKey(url), wake.toString(Qt::ISODate));
  const UndoScope scope(this, tr_("waits.snoozeUndone"));
  setWaitSnoozes(next);
  emit undoableToast(tr_("waits.snoozed").arg(wake.time().toString(twelveHourClock() ? QStringLiteral("h:mm AP") : QStringLiteral("H:mm"))),
                     8);
  return true;
}

bool AppController::mrWaitSnoozed(const QString& url) const {
  if(m_waitSnoozes.isEmpty()) {
    return false;
  }
  const auto now = waitsNow();
  return heap::waits::snoozed(m_waitSnoozes, threadPreferenceKey(url), now) ||
         (heap::waits::snoozed(m_waitSnoozes, url, now) && ownsLegacyThreadMark(url));
}

void AppController::markPingRead(const QString& key, const QDateTime& at) {
  if(key.startsWith(QLatin1String("r:"))) {
    // A row can outlive its profile or connection. The thread preference
    // address is a compact JSON tuple and the MR URL, separated by LF.
    const auto address = key.mid(2).section(QLatin1Char('\n'), 0, 1);
    const auto url = address.section(QLatin1Char('\n'), 1);
    if(url.isEmpty() || !threadActionCurrent(url, {}) || address != threadPreferenceKey(url)) {
      return;
    }
  }
  const QString readKey = key.startsWith(QLatin1String("p:")) ? m_activeProfileId + QLatin1Char('/') + key : key;
  if(readKey.isEmpty() || !at.isValid()) {
    return;
  }
  const QString v = at.toString(Qt::ISODateWithMs);
  if(m_pingsRead.value(readKey).toString() == v) {
    return;
  }
  QJsonObject next = heap::waits::pruneRead(m_pingsRead, waitsNow());
  next.insert(readKey, v);
  m_pingsRead = next;
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  scheduleSave();
}

void AppController::donePersonPing(const QString& id) {
  const int row = m_people.indexOfId(id);
  if(row < 0 || m_people.items().at(row).state == QLatin1String("idle")) {
    return;
  }
  const QString name = m_people.items().at(row).name;
  setPersonState(id, QStringLiteral("idle"));
  emit undoableToast(tr_("person.done").arg(name), 6);
}

void AppController::noteWaitsSyncedForTest() {
  reconcileWaits(true);
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}

QVariantList AppController::mrReviewPings() const {
  if(!mrThreadsOn()) {
    return {};
  }
  const bool ru = m_language == QStringLiteral("ru");
  const QDateTime now = waitsNow();
  const auto same = [](const QString& a, const QString& b) {
    QString x = a;
    QString y = b;
    if(x.startsWith(QLatin1Char('@'))) {
      x = x.mid(1);
    }
    if(y.startsWith(QLatin1Char('@'))) {
      y = y.mid(1);
    }
    return !x.isEmpty() && x.compare(y, Qt::CaseInsensitive) == 0;
  };
  QVariantList pinged;
  QVariantList replied;
  for(const ThreadMr& mr : std::as_const(m_threadMrs)) {
    const QString me = threadMeFor(mr);
    if(!mr.open || me.isEmpty() || !same(mr.author, me) || m_threadWatch == nullptr) {
      continue;
    }
    const heap::git::MrThreadFacts facts = m_threadWatch->factsFor(mr.url);
    if(!facts.ok) {
      continue;
    }
    // Who was asked: the list's reviewers and whoever an ask names; and
    // whoever reviewed (GitHub takes a reviewer off the list once they do).
    QStringList who;
    const auto add = [&](const QString& h) {
      if(h.isEmpty() || same(h, me)) {
        return;
      }
      for(const QString& w : std::as_const(who)) {
        if(same(w, h)) {
          return;
        }
      }
      who << h;
    };
    for(const QString& r : mr.reviewers) {
      add(r);
    }
    for(const heap::git::MrEvent& e : facts.events) {
      if(e.kind != heap::git::MrEvent::Push) {
        add(e.who);
      }
    }
    const bool gitlab = mr.provider == QLatin1String("gitlab");
    const QString ref = (gitlab ? QStringLiteral("!") : QStringLiteral("#")) + QString::number(mr.number);
    if(who.isEmpty()) {
      continue;
    }
    const QString taskId = taskIdForMrUrl(mr.url);
    const QString address = threadPreferenceKey(mr.url);
    for(const QString& h : std::as_const(who)) {
      QDateTime askedAt;
      QDateTime answeredAt;
      bool approved = false;
      for(const heap::git::MrEvent& e : facts.events) {
        if(!e.at.isValid() || !same(e.who, h)) {
          continue;
        }
        if(e.kind == heap::git::MrEvent::ReviewRequested && (!askedAt.isValid() || e.at > askedAt)) {
          askedAt = e.at;
        } else if((e.kind == heap::git::MrEvent::Approved || e.kind == heap::git::MrEvent::Reviewed) &&
                  (!answeredAt.isValid() || e.at > answeredAt)) {
          answeredAt = e.at;
          approved = e.kind == heap::git::MrEvent::Approved;
        }
      }
      if(!askedAt.isValid()) {
        askedAt = mr.createdAt;
      }
      // A word in a thread after the ask is an answer too.
      for(const heap::git::MrThread& t : facts.threads) {
        for(const heap::git::ThreadNote& n : t.notes) {
          if(same(n.author, h) && n.at.isValid() && (!askedAt.isValid() || n.at >= askedAt) &&
             (!answeredAt.isValid() || n.at > answeredAt)) {
            answeredAt = n.at;
            approved = false;
          }
        }
      }
      const bool answered = answeredAt.isValid() && (!askedAt.isValid() || answeredAt >= askedAt);
      const QDateTime at = answered ? answeredAt : askedAt;
      const QString key = address + QLatin1Char('\n') + h;
      // An answer goes by itself (dogfood 2026-10-22): an approval at
      // once, the rest after a day or once read from the row.
      if(answered) {
        auto readAt = m_pingsRead.value(QStringLiteral("r:") + key).toString();
        if(readAt.isEmpty()) {
          // Old marks were r:URL|login. Never borrow one from another
          // local card, profile or named connection. Old marks expire
          // through the existing pruneRead path, without rewriting them.
          const auto old = m_pingsRead.value(QStringLiteral("r:") + mr.url + QLatin1Char('|') + h).toString();
          if(!old.isEmpty() && ownsLegacyThreadMark(mr.url)) {
            readAt = old;
          }
        }
        if(!heap::waits::answeredRowStays(answeredAt, QDateTime::fromString(readAt, Qt::ISODateWithMs), now, approved)) {
          continue;
        }
      }
      const QString pid = personIdForHandle(h);
      const int prow = pid.isEmpty() ? -1 : m_people.indexOfId(pid);
      QString name = prow >= 0 ? m_people.items().at(prow).name : h;
      if(name.startsWith(QLatin1Char('@'))) {
        name = name.mid(1);
      }
      const QVariantMap row{{QStringLiteral("key"), key},
                            {QStringLiteral("handle"), h},
                            {QStringLiteral("personId"), pid},
                            {QStringLiteral("name"), name},
                            {QStringLiteral("state"), answered ? QStringLiteral("replied") : QStringLiteral("pinged")},
                            {QStringLiteral("at"), at},
                            {QStringLiteral("ago"), heap::people::agoShort(at, now, ru)},
                            {QStringLiteral("ref"), ref},
                            {QStringLiteral("url"), mr.url},
                            {QStringLiteral("profileId"), mr.profileId},
                            {QStringLiteral("provider"), mr.provider},
                            {QStringLiteral("scope"), mr.scope},
                            {QStringLiteral("project"), mr.project},
                            {QStringLiteral("title"), mr.title},
                            {QStringLiteral("flavor"), gitlab ? QStringLiteral("gitlab") : QStringLiteral("github")},
                            {QStringLiteral("taskId"), taskId}};
      (answered ? replied : pinged).append(row);
    }
  }
  // The longest wait first; the latest answer first.
  std::stable_sort(pinged.begin(), pinged.end(), [](const QVariant& a, const QVariant& b) {
    return a.toMap().value(QStringLiteral("at")).toDateTime() < b.toMap().value(QStringLiteral("at")).toDateTime();
  });
  std::stable_sort(replied.begin(), replied.end(), [](const QVariant& a, const QVariant& b) {
    return a.toMap().value(QStringLiteral("at")).toDateTime() > b.toMap().value(QStringLiteral("at")).toDateTime();
  });
  return pinged + replied;
}

QVariantMap AppController::mrThreadsBrief(const QString& taskId) const {
  const QString url = mrUrlForTask(taskId);
  const auto it = m_threadMrs.constFind(url);
  if(url.isEmpty() || it == m_threadMrs.constEnd() || !it->open || !mrThreadsOn() || m_threadWatch == nullptr) {
    return {};
  }
  const QString me = threadMeFor(*it);
  const heap::git::MrThreadFacts facts = m_threadWatch->factsFor(url);
  if(me.isEmpty() || !facts.ok) {
    return {};
  }
  heap::git::MrBrief brief;
  brief.url = url;
  brief.author = it->author;
  brief.open = true;
  const heap::git::MrWaits w = heap::git::summarizeWaits(brief, facts, me, threadIgnoresOf(url));
  if(w.onMe <= 0) {
    return {};
  }
  QDateTime oldest;
  for(const heap::git::ThreadItem& item : w.items) {
    if(item.verdict.wait == heap::git::ThreadWait::OnMe && item.verdict.since.isValid() &&
       (!oldest.isValid() || item.verdict.since < oldest)) {
      oldest = item.verdict.since;
    }
  }
  return {{QStringLiteral("count"), w.onMe},
          {QStringLiteral("ago"), heap::people::agoShort(oldest, QDateTime::currentDateTime(), m_language == QStringLiteral("ru"))}};
}

QVariantList AppController::mrThreadsOf(const QString& taskId) const {
  const QString url = mrUrlForTask(taskId);
  const auto it = m_threadMrs.constFind(url);
  if(url.isEmpty() || it == m_threadMrs.constEnd() || !it->open || !mrThreadsOn() || m_threadWatch == nullptr) {
    return {};
  }
  const QString me = threadMeFor(*it);
  const heap::git::MrThreadFacts facts = m_threadWatch->factsFor(url);
  if(me.isEmpty() || !facts.ok) {
    return {};
  }
  heap::git::MrBrief brief;
  brief.url = url;
  brief.author = it->author;
  brief.open = true;
  const heap::git::MrWaits w = heap::git::summarizeWaits(brief, facts, me, threadIgnoresOf(url));
  const bool ru = m_language == QStringLiteral("ru");
  const QDateTime now = QDateTime::currentDateTime();
  const auto nameOf = [this](const QString& handle) {
    const QString pid = personIdForHandle(handle);
    const int row = pid.isEmpty() ? -1 : m_people.indexOfId(pid);
    return row >= 0 ? m_people.items().at(row).name : handle;
  };
  QVariantList out;
  // Waiting first, then the threads set aside (shown on asking, dimmed).
  QList<heap::git::ThreadItem> all = w.items;
  all.append(w.ignored);
  for(qsizetype i = 0; i < all.size(); ++i) {
    const heap::git::ThreadItem& item = all.at(i);
    const bool ignored = i >= w.items.size();
    const heap::git::MrThread& t = item.thread;
    const heap::git::ThreadNote& last = t.notes.last();
    QDateTime mineAt;
    for(const heap::git::ThreadNote& n : t.notes) {
      if(n.author.compare(me, Qt::CaseInsensitive) == 0) {
        mineAt = n.at;
      }
    }
    const bool lastMine = last.author.compare(me, Qt::CaseInsensitive) == 0;
    out.append(QVariantMap{
        {QStringLiteral("wait"), item.verdict.wait == heap::git::ThreadWait::OnMe ? QStringLiteral("me") : QStringLiteral("them")},
        {QStringLiteral("reason"), item.verdict.reason},
        {QStringLiteral("place"),
         t.path.isEmpty() ? QString()
         : t.line > 0     ? t.path + QLatin1Char(':') + QString::number(t.line)
                          : t.path},
        {QStringLiteral("who"), lastMine ? QString() : nameOf(last.author)},
        {QStringLiteral("mine"), lastMine},
        {QStringLiteral("excerpt"), excerptOf(last.body)},
        {QStringLiteral("notes"), qMax(t.noteCount, static_cast<int>(t.notes.size()))},
        {QStringLiteral("mineAgo"), lastMine ? QString() : agoAtLeastMinute(mineAt, now, ru)},
        {QStringLiteral("ago"), heap::people::agoShort(item.verdict.since, now, ru)},
        {QStringLiteral("since"), item.verdict.since},
        {QStringLiteral("url"), item.verdict.url.isEmpty() ? last.url : item.verdict.url},
        {QStringLiteral("id"), t.id},
        {QStringLiteral("mrUrl"), url},
        {QStringLiteral("profileId"), it->profileId},
        {QStringLiteral("provider"), it->provider},
        {QStringLiteral("scope"), it->scope},
        {QStringLiteral("last"), last.id},
        {QStringLiteral("ignored"), ignored}});
  }
  return out;
}

bool AppController::openMrThread(const QString& url) {
  const QUrl u(url);
  // The link came from the forge's answer: only a web page is opened.
  if(!u.isValid() || u.host().isEmpty() || (u.scheme() != QLatin1String("https") && u.scheme() != QLatin1String("http"))) {
    return false;
  }
  if(!openExternalLink(u.toString(QUrl::FullyEncoded))) {
    return false;
  }
  m_lastOpenedThreadUrl = url;
  return true;
}

QHash<QString, heap::git::ThreadIgnore> AppController::threadIgnoresOf(const QString& mrUrl) const {
  if(m_threadIgnores.isEmpty()) {
    return {};
  }
  auto marks = heap::git::ignoresOf(m_threadIgnores, threadPreferenceKey(mrUrl));
  const auto legacy = heap::git::ignoresOf(m_threadIgnores, mrUrl);
  if(!legacy.isEmpty() && ownsLegacyThreadMark(mrUrl)) {
    for(auto it = legacy.cbegin(); it != legacy.cend(); ++it) {
      if(!marks.contains(it.key())) {
        marks.insert(it.key(), it.value());
      }
    }
  }
  return marks;
}

void AppController::setThreadIgnores(const QJsonObject& next) {
  if(next == m_threadIgnores) {
    return;
  }
  m_threadIgnores = next;
  // Set aside (or back) here, not answered: what stopped waiting by it is
  // not "ушло"; what waits again is a row again.
  reconcileWaits(false);
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  bumpMrRevision();
  scheduleSave();
}

namespace {

const heap::git::MrThread* findThread(const heap::git::MrThreadFacts& facts, const QString& id) {
  for(const heap::git::MrThread& t : facts.threads) {
    if(t.id == id) {
      return &t;
    }
  }
  return nullptr;
}

}  // namespace

bool AppController::ignoreMrThread(const QString& mrUrl, const QString& threadId, const QVariantMap& origin) {
  if(mrUrl.isEmpty() || threadId.isEmpty() || m_threadWatch == nullptr || !threadActionCurrent(mrUrl, origin)) {
    return false;
  }
  const heap::git::MrThreadFacts facts = m_threadWatch->factsFor(mrUrl);
  const heap::git::MrThread* t = facts.ok ? findThread(facts, threadId) : nullptr;
  if(t == nullptr || t->notes.isEmpty() ||
     (!origin.isEmpty() && (origin.value(QStringLiteral("id")).toString() != threadId ||
                            origin.value(QStringLiteral("last")).toString() != t->notes.last().id))) {
    return false;
  }
  QJsonObject next = m_threadIgnores;
  // Marks somebody has written past since are spent: they go, so the store
  // keeps only what is aside now (requests read this launch; the rest wait).
  const QStringList keys = next.keys();
  for(const QString& k : keys) {
    const qsizetype bar = k.lastIndexOf(QLatin1Char('|'));
    const QString stored = bar > 0 ? k.left(bar) : QString();
    const QString url = stored.section(QChar('\n'), -1);
    if(url.isEmpty() || !m_threadWatch->has(url) || (stored != threadPreferenceKey(url) && !(stored == url && ownsLegacyThreadMark(url)))) {
      continue;
    }
    const heap::git::MrThreadFacts other = url == mrUrl ? facts : m_threadWatch->factsFor(url);
    const heap::git::MrThread* ot = other.ok ? findThread(other, k.mid(bar + 1)) : nullptr;
    if(ot != nullptr && !heap::git::ignoreHolds(*ot, heap::git::ignoreFromJson(next.value(k).toObject()))) {
      next.remove(k);
    }
  }
  const auto mark = heap::git::ignoreToJson(heap::git::ignoreMarkOf(*t));
  const auto legacy = heap::git::threadIgnoreKey(mrUrl, threadId);
  if(next.value(legacy).toObject() == mark && ownsLegacyThreadMark(mrUrl)) {
    return false;
  }
  next.insert(heap::git::threadIgnoreKey(threadPreferenceKey(mrUrl), threadId), mark);
  if(next == m_threadIgnores) {
    return false;
  }
  {
    const UndoScope scope(this, tr_("threads.ignoreUndone"));
    setThreadIgnores(next);
    emit undoableToast(tr_("threads.ignored"), 8);
  }
  // The first thread set aside: it comes back by itself (coach mark).
  offerCoachMark(QStringLiteral("threadIgnore"));
  return true;
}

bool AppController::unignoreMrThread(const QString& mrUrl, const QString& threadId, const QVariantMap& origin) {
  if(threadId.isEmpty() || !threadActionCurrent(mrUrl, origin)) {
    return false;
  }
  if(!origin.isEmpty()) {
    const auto facts = m_threadWatch ? m_threadWatch->factsFor(mrUrl) : heap::git::MrThreadFacts{};
    const auto* t = facts.ok ? findThread(facts, threadId) : nullptr;
    if(!t || t->notes.isEmpty() || origin.value(QStringLiteral("id")).toString() != threadId ||
       origin.value(QStringLiteral("last")).toString() != t->notes.last().id) {
      return false;
    }
  }
  QJsonObject next = m_threadIgnores;
  next.remove(heap::git::threadIgnoreKey(threadPreferenceKey(mrUrl), threadId));
  const auto legacy = heap::git::threadIgnoreKey(mrUrl, threadId);
  if(next.contains(legacy) && ownsLegacyThreadMark(mrUrl)) {
    next.remove(legacy);
  }
  if(next == m_threadIgnores) {
    return false;
  }
  {
    const UndoScope scope(this, tr_("threads.unignoreUndone"));
    setThreadIgnores(next);
    emit undoableToast(tr_("threads.unignored"), 6);
  }
  return true;
}

bool AppController::copyMrThreadLink(const QString& url) {
  const QUrl u(url);
  if(!u.isValid() || u.host().isEmpty() || (u.scheme() != QLatin1String("https") && u.scheme() != QLatin1String("http"))) {
    return false;
  }
  copyToClipboard(url);
  emit toast(tr_("threads.linkCopied"));
  return true;
}

bool AppController::mrWaitsWatching() const {
  if(!mrThreadsOn()) {
    return false;
  }
  return std::any_of(m_threadMrs.cbegin(), m_threadMrs.cend(), [this](const ThreadMr& mr) {
    return mr.open && !threadMeFor(mr).isEmpty();
  });
}

bool AppController::setMrThreadsForTest(const QString& provider,
                                        const QString& url,
                                        const QString& title,
                                        const QString& author,
                                        const QStringList& reviewers,
                                        const QString& me,
                                        const QString& raw) {
  ThreadMr mr;
  mr.provider = provider;
  mr.profileId = activeProfileId();
  const auto cfg = integrationConfig(provider);
  const auto scope = scopeFingerprintFor(provider);
  if(cfg.value(QStringLiteral("connected")).toBool()) {
    mr.scope = scope;
  }
  mr.owner = heap::integrations::connections::accountScope(provider, cfg, scope);
  const auto path = QUrl(url).path().mid(1);
  mr.project = path.section(provider == QLatin1String("gitlab") ? QStringLiteral("/-/merge_requests/") : QStringLiteral("/pull/"), 0, 0);
  mr.url = url;
  mr.title = title;
  mr.author = author;
  mr.reviewers = reviewers;
  mr.me = me;
  mr.open = true;
  mr.createdAt = QDateTime::currentDateTime().addDays(-2);
  const qsizetype at = std::max(url.lastIndexOf(QLatin1Char('/')), qsizetype(0));
  mr.number = url.mid(at + 1).toInt();
  m_threadMrs.insert(url, mr);
  bool ok = false;
  const heap::git::MrThreadFacts facts = provider == QLatin1String("github") ? heap::git::parseGithubThreads(raw.toUtf8(), &ok)
                                                                             : heap::git::parseGitlabDiscussions(raw.toUtf8(), url, &ok);
  threadWatch()->setFactsForTests(url, facts, QStringLiteral("test"));
  return ok;
}

void AppController::setMrOpenForTest(const QString& url, bool open) {
  auto it = m_threadMrs.find(url);
  if(it == m_threadMrs.end()) {
    return;
  }
  it->open = open;
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  bumpMrRevision();
}

QString AppController::addMrTaskForTest(const QString& url, const QString& title) {
  const qsizetype at = std::max(url.lastIndexOf(QLatin1Char('/')), qsizetype(0));
  Task t;
  t.id = QStringLiteral("mrtest-") + url.mid(at + 1);
  const auto base = t.id;
  int suffix = 2;
  while(m_tasks.indexOfId(t.id) >= 0 && m_tasks.items().at(m_tasks.indexOfId(t.id)).externalUrl != url) {
    t.id = base + QChar('-') + QString::number(suffix++);
  }
  t.title = title;
  t.priority = QStringLiteral("P2");
  t.status = QStringLiteral("review");
  t.externalProvider = QStringLiteral("gitlab");
  t.externalId = QStringLiteral("!") + url.mid(at + 1);
  t.externalUrl = url;
  t.externalMeta.details.insert(QStringLiteral("kind"), QStringLiteral("mr"));
  t.externalMeta.details.insert(QStringLiteral("state"), QStringLiteral("opened"));
  m_tasks.upsert(t);
  return t.id;
}

void AppController::clearMrThreadsForTest() {
  // The QML suite's profile outlives a run: no thread stays aside, no card
  // made for a test stays behind.
  setThreadIgnores({});
  QStringList made;
  for(const Task& t : m_tasks.items()) {
    if(t.id.startsWith(QLatin1String("mrtest-"))) {
      made << t.id;
    }
  }
  for(const QString& id : std::as_const(made)) {
    m_tasks.removeById(id);
  }
  m_threadMrs.clear();
  if(m_threadWatch != nullptr) {
    m_threadWatch->clear();
  }
  // Nothing seen, gone, put off or read stays behind either.
  m_waitsKnown.clear();
  m_waitsDay = {};
  scheduleWaitsExpiry();
  m_pingsRead = {};
  m_waitSnoozes = {};
  m_waitsSyncedAt = {};
  m_waitsClock = {};
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}
