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
#include "git/GitWatcher.h"
#include "git/MrThreads.h"
#include "integrations/IntegrationTypes.h"
#include "net/FeatureGate.h"
#include "people/PingTime.h"

#include <QDesktopServices>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSet>
#include <QStandardPaths>
#include <QUrl>

#include <algorithm>
#include <memory>

namespace {

bool isOpenState(const QString& state) {
  return state == QLatin1String("open") || state == QLatin1String("opened");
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
  for(const heap::integrations::ExternalTask& ext : issues) {
    const QString kind = ext.details.value(QStringLiteral("kind")).toString();
    if((kind != QLatin1String("mr") && kind != QLatin1String("pr")) || ext.url.isEmpty()) {
      continue;
    }
    ThreadMr mr;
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
    mr.draft = ext.details.value(QStringLiteral("draft")).toBool();
    mr.reviewDecision = ext.details.value(QStringLiteral("reviewDecision")).toString();
    mr.mergeable = ext.details.value(QStringLiteral("mergeable")).toString();
    if(mr.mergeable.isEmpty()) {
      const bool conflict = ext.details.value(QStringLiteral("conflicts")).toBool() ||
                            ext.details.value(QStringLiteral("mergeStatus")).toString() == QLatin1String("conflict");
      if(conflict) {
        mr.mergeable = QStringLiteral("CONFLICTING");
      } else if(ext.details.value(QStringLiteral("mergeStatus")).toString() == QLatin1String("mergeable")) {
        mr.mergeable = QStringLiteral("MERGEABLE");
      }
    }
    if(mr.reviewDecision.isEmpty()) {
      const QString ms = ext.details.value(QStringLiteral("mergeStatus")).toString();
      if(ms == QLatin1String("requested_changes")) {
        mr.reviewDecision = QStringLiteral("CHANGES_REQUESTED");
      } else if(ms == QLatin1String("not_approved")) {
        mr.reviewDecision = QStringLiteral("REVIEW_REQUIRED");
      }
    }
    mr.checks = ext.details.value(QStringLiteral("pipeline")).toString();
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
    if(mr.open && mr.me.isEmpty() && authOf.contains(mr.provider)) {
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
      forgeApi()->fetchLogin(a.withFeature(heap::net::features::mrThreads()), [this, a](const QString& me, int) {
        if(!me.isEmpty()) {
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
  return mr.me.isEmpty() ? m_threadLogins.value(mr.provider) : mr.me;
}

QString AppController::taskIdForMrUrl(const QString& url) const {
  if(url.isEmpty()) {
    return {};
  }
  for(const Task& t : m_tasks.items()) {
    if(!t.archived && t.externalUrl == url) {
      return t.id;
    }
  }
  // Folded into a Jira issue (APP-293): the issue's card is the request's.
  for(auto it = m_foldedReviews.constBegin(); it != m_foldedReviews.constEnd(); ++it) {
    if(it->url == url && m_tasks.indexOfId(it.key()) >= 0) {
      return it.key();
    }
  }
  return {};
}

QString AppController::mrUrlForTask(const QString& taskId) const {
  const int row = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  const Task& t = m_tasks.items().at(row);
  if(isReviewItem(t)) {
    return t.externalUrl;
  }
  return m_foldedReviews.value(taskId).url;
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
  brief.createdAt = mr.createdAt;
  brief.open = true;
  brief.reviewersPending = mr.provider == QLatin1String("github");
  brief.draft = mr.draft;
  brief.reviewDecision = mr.reviewDecision;
  brief.mergeable = mr.mergeable;
  brief.checks = mr.checks;
  // Overlay richer facts from the git watcher / task model when available.
  const QString taskId = taskIdForMrUrl(mr.url);
  if(!taskId.isEmpty()) {
    const QVariantMap git = m_tasks.gitFactsFor(taskId);
    if(brief.reviewDecision.isEmpty()) {
      brief.reviewDecision = git.value(QStringLiteral("prReviewDecision")).toString();
    }
    if(brief.mergeable.isEmpty()) {
      brief.mergeable = git.value(QStringLiteral("prMergeable")).toString();
    }
    if(brief.checks.isEmpty()) {
      brief.checks = git.value(QStringLiteral("prChecks")).toString();
    }
    if(!brief.draft && git.value(QStringLiteral("prDraft")).toBool()) {
      brief.draft = true;
    }
  }
  *out = heap::git::summarizeWaits(brief, facts, me, threadIgnoresOf(mr.url));
  // GitHub without its threads, or a PR with a direct whoseMove verdict:
  // still counts; a clear verdict with no threads read does not.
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
  if(!mrThreadsOn()) {
    return {};
  }
  const bool ru = m_language == QStringLiteral("ru");
  const QDateTime now = waitsNow();
  QList<Judged> judged;
  for(const ThreadMr& mr : std::as_const(m_threadMrs)) {
    heap::git::MrWaits w;
    if(judgeWaitMr(mr, &w) && w.waitsOnMe()) {
      judged.append({mr.url, w});
    }
  }
  std::sort(judged.begin(), judged.end(), [](const Judged& a, const Judged& b) {
    return heap::git::waitsLonger(a.waits, a.url, b.waits, b.url);
  });
  QVariantList rows;
  QSet<QString> listed;
  for(const Judged& j : std::as_const(judged)) {
    listed.insert(j.url);
    // Put off until tomorrow: not on the list till then.
    if(heap::waits::snoozed(m_waitSnoozes, j.url, now)) {
      continue;
    }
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
    const QVariantMap ciMap = taskId.isEmpty() ? QVariantMap() : ciOf(taskId);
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
                                 {QStringLiteral("who"), by},
                                 {QStringLiteral("reason"), item.verdict.reason},
                                 {QStringLiteral("ago"), heap::people::agoShort(item.verdict.since, now, ru)},
                                 {QStringLiteral("url"), item.verdict.url.isEmpty() ? mr.url : item.verdict.url}});
    }
    rows.append(
        QVariantMap{{QStringLiteral("url"), mr.url},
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
                    {QStringLiteral("changesRequested"), j.waits.changesRequested},
                    {QStringLiteral("conflicts"), j.waits.conflicts},
                    {QStringLiteral("readyToMerge"), j.waits.readyToMerge},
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
       heap::waits::snoozed(m_waitSnoozes, it.key(), now)) {
      continue;
    }
    QVariantMap row = snapshotRow(it.value(), now, ru);
    row.insert(QStringLiteral("held"), true);
    listed.insert(it.key());
    insertBySince(rows, row);
  }
  // Just went: struck through for a moment; and what was brought back today.
  if(m_waitsDay.date == now.date()) {
    for(const heap::waits::Gone& g : m_waitsDay.gone) {
      if(listed.contains(g.row.url)) {
        continue;
      }
      const bool back = m_waitsDay.back.contains(g.row.url);
      if((!back && !heap::waits::leaving(g, now)) || (back && heap::waits::snoozed(m_waitSnoozes, g.row.url, now))) {
        continue;
      }
      QVariantMap row = snapshotRow(g.row, now, ru);
      row.insert(back ? QStringLiteral("returned") : QStringLiteral("leaving"), true);
      row.insert(QStringLiteral("why"), g.why);
      listed.insert(g.row.url);
      insertBySince(rows, row);
    }
  }
  return rows;
}

QDateTime AppController::waitsNow() const {
  return m_waitsClock.isValid() ? m_waitsClock : QDateTime::currentDateTime();
}

void AppController::setWaitsClockForTest(const QDateTime& now) {
  m_waitsClock = now;
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}

QJsonObject AppController::waitsDayJson() const {
  QJsonObject o = heap::waits::dayToJson(m_waitsDay);
  if(!m_pingsRead.isEmpty()) {
    o.insert(QStringLiteral("pingsRead"), m_pingsRead);
  }
  return o;
}

QHash<QString, heap::waits::Observation> AppController::observeWaits() const {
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
    if(!on) {
      o.seen = heap::waits::Seen::Off;
    } else if(mr == m_threadMrs.constEnd() || !mr->open) {
      o.seen = heap::waits::Seen::Closed;
    } else if(threadMeFor(*mr).isEmpty()) {
      o.seen = heap::waits::Seen::Off;
    } else {
      heap::git::MrWaits w;
      if(!judgeWaitMr(*mr, &w)) {
        o.seen = heap::waits::Seen::Unknown;
      } else {
        const bool gitlab = mr->provider == QLatin1String("gitlab");
        o.row.url = url;
        o.row.title = mr->title;
        o.row.ref = refOf(gitlab, mr->number);
        o.row.taskId = taskIdForMrUrl(url);
        o.row.flavor = gitlab ? QStringLiteral("gitlab") : QStringLiteral("github");
        o.row.count = w.onMe;
        o.row.review = w.review;
        o.row.ci = !o.row.taskId.isEmpty() && ciOf(o.row.taskId).value(QStringLiteral("state")).toString() == QLatin1String("failed");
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
    // The fade ends by itself: the list is read again once it is over.
    if(m_waitsLeaveTimer == nullptr) {
      m_waitsLeaveTimer = new QTimer(this);
      m_waitsLeaveTimer->setSingleShot(true);
      connect(m_waitsLeaveTimer, &QTimer::timeout, this, [this]() {
        ++m_mrThreadsRev;
        emit mrThreadsChanged();
      });
    }
    m_waitsLeaveTimer->start(static_cast<int>(heap::waits::kLeaveMs) + 100);
  }
  if(before != heap::waits::dayToJson(m_waitsDay)) {
    scheduleSave();
  }
}

QVariantList AppController::mrWaitsGoneToday() const {
  const QDateTime now = waitsNow();
  QVariantList out;
  if(m_waitsDay.date != now.date()) {
    return out;
  }
  for(const heap::waits::Gone& g : m_waitsDay.gone) {
    if(m_waitsDay.back.contains(g.row.url)) {
      continue;
    }
    out.append(QVariantMap{{QStringLiteral("url"), g.row.url},
                           {QStringLiteral("title"), g.row.title},
                           {QStringLiteral("ref"), g.row.ref},
                           {QStringLiteral("why"), g.why},
                           {QStringLiteral("at"), g.at},
                           {QStringLiteral("taskId"), g.row.taskId},
                           {QStringLiteral("flavor"), g.row.flavor}});
  }
  return out;
}

QDateTime AppController::mrWaitsSyncedAt() const {
  return m_waitsSyncedAt;
}

bool AppController::returnMrWait(const QString& url) {
  const QDateTime now = waitsNow();
  heap::waits::rollDay(m_waitsDay, now.date());
  const bool known = std::any_of(m_waitsDay.gone.cbegin(), m_waitsDay.gone.cend(), [&](const heap::waits::Gone& g) {
    return g.row.url == url;
  });
  if(!known || m_waitsDay.back.contains(url)) {
    return false;
  }
  m_waitsDay.back.insert(url);
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  scheduleSave();
  return true;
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

bool AppController::snoozeMrWait(const QString& url) {
  const QDateTime now = waitsNow();
  if(url.isEmpty() || heap::waits::snoozed(m_waitSnoozes, url, now)) {
    return false;
  }
  const QDateTime wake = heap::waits::snoozeWake(now, m_workdayStart);
  QJsonObject next = heap::waits::pruneSnoozes(m_waitSnoozes, now);
  next.insert(url, wake.toString(Qt::ISODate));
  const UndoScope scope(this, tr_("waits.snoozeUndone"));
  setWaitSnoozes(next);
  emit undoableToast(tr_("waits.snoozed").arg(wake.time().toString(twelveHourClock() ? QStringLiteral("h:mm AP") : QStringLiteral("H:mm"))),
                     8);
  return true;
}

bool AppController::mrWaitSnoozed(const QString& url) const {
  return heap::waits::snoozed(m_waitSnoozes, url, waitsNow());
}

void AppController::markPingRead(const QString& key, const QDateTime& at) {
  if(key.isEmpty() || !at.isValid()) {
    return;
  }
  const QString v = at.toString(Qt::ISODateWithMs);
  if(m_pingsRead.value(key).toString() == v) {
    return;
  }
  QJsonObject next = heap::waits::pruneRead(m_pingsRead, waitsNow());
  next.insert(key, v);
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
      const QString key = mr.url + QLatin1Char('|') + h;
      // An answer goes by itself (dogfood 2026-10-22): an approval at
      // once, the rest after a day or once read from the row.
      if(answered &&
         !heap::waits::answeredRowStays(answeredAt,
                                        QDateTime::fromString(m_pingsRead.value(QStringLiteral("r:") + key).toString(), Qt::ISODateWithMs),
                                        now,
                                        approved)) {
        continue;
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
                            {QStringLiteral("flavor"), gitlab ? QStringLiteral("gitlab") : QStringLiteral("github")},
                            {QStringLiteral("taskId"), taskIdForMrUrl(mr.url)}};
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
    QVariantList notesList;
    notesList.reserve(t.notes.size());
    for(const heap::git::ThreadNote& n : t.notes) {
      const bool isMine = n.author.compare(me, Qt::CaseInsensitive) == 0;
      notesList.append(QVariantMap{
          {QStringLiteral("id"), n.id},
          {QStringLiteral("author"), nameOf(n.author)},
          {QStringLiteral("handle"), n.author},
          {QStringLiteral("body"), n.body},
          {QStringLiteral("at"), n.at},
          {QStringLiteral("ago"), agoAtLeastMinute(n.at, now, ru)},
          {QStringLiteral("url"), n.url},
          {QStringLiteral("mine"), isMine}});
    }
    out.append(QVariantMap{
        {QStringLiteral("wait"), item.verdict.wait == heap::git::ThreadWait::OnMe ? QStringLiteral("me") : QStringLiteral("them")},
        {QStringLiteral("reason"), item.verdict.reason},
        {QStringLiteral("place"),
         t.path.isEmpty() ? QString()
         : t.line > 0     ? t.path + QLatin1Char(':') + QString::number(t.line)
                          : t.path},
        {QStringLiteral("path"), t.path},
        {QStringLiteral("line"), t.line},
        {QStringLiteral("oldPath"), t.oldPath},
        {QStringLiteral("oldLine"), t.oldLine},
        {QStringLiteral("diffHunk"), t.diffHunk},
        {QStringLiteral("resolvable"), t.resolvable},
        {QStringLiteral("resolved"), t.resolved},
        {QStringLiteral("notesList"), notesList},
        {QStringLiteral("provider"), it->provider},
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
  m_lastOpenedThreadUrl = url;
  if(!QStandardPaths::isTestModeEnabled()) {
    QDesktopServices::openUrl(u);
  }
  return true;
}

QHash<QString, heap::git::ThreadIgnore> AppController::threadIgnoresOf(const QString& mrUrl) const {
  return heap::git::ignoresOf(m_threadIgnores, mrUrl);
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

bool AppController::ignoreMrThread(const QString& mrUrl, const QString& threadId) {
  if(mrUrl.isEmpty() || threadId.isEmpty() || m_threadWatch == nullptr) {
    return false;
  }
  const heap::git::MrThreadFacts facts = m_threadWatch->factsFor(mrUrl);
  const heap::git::MrThread* t = facts.ok ? findThread(facts, threadId) : nullptr;
  if(t == nullptr) {
    return false;
  }
  QJsonObject next = m_threadIgnores;
  // Marks somebody has written past since are spent: they go, so the store
  // keeps only what is aside now (requests read this launch; the rest wait).
  const QStringList keys = next.keys();
  for(const QString& k : keys) {
    const qsizetype bar = k.lastIndexOf(QLatin1Char('|'));
    const QString url = bar > 0 ? k.left(bar) : QString();
    if(url.isEmpty() || !m_threadWatch->has(url)) {
      continue;
    }
    const heap::git::MrThreadFacts other = url == mrUrl ? facts : m_threadWatch->factsFor(url);
    const heap::git::MrThread* ot = other.ok ? findThread(other, k.mid(bar + 1)) : nullptr;
    if(ot != nullptr && !heap::git::ignoreHolds(*ot, heap::git::ignoreFromJson(next.value(k).toObject()))) {
      next.remove(k);
    }
  }
  next.insert(heap::git::threadIgnoreKey(mrUrl, threadId), heap::git::ignoreToJson(heap::git::ignoreMarkOf(*t)));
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

bool AppController::unignoreMrThread(const QString& mrUrl, const QString& threadId) {
  const QString key = heap::git::threadIgnoreKey(mrUrl, threadId);
  if(mrUrl.isEmpty() || threadId.isEmpty() || !m_threadIgnores.contains(key)) {
    return false;
  }
  QJsonObject next = m_threadIgnores;
  next.remove(key);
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
  m_pingsRead = {};
  m_waitSnoozes = {};
  m_waitsSyncedAt = {};
  m_waitsClock = {};
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
}

// ---- Opt-in PR/MR Review Write Actions & Manual Refresh ----

bool AppController::forgeWriteEnabled(const QString& providerId) const {
  if(providerId != QLatin1String("gitlab") && providerId != QLatin1String("github")) {
    return false;
  }
  return settingsMap()
      .value(QStringLiteral("integrations"))
      .toMap()
      .value(providerId)
      .toMap()
      .value(QStringLiteral("writeForge"))
      .toBool();
}

void AppController::setForgeWriteEnabled(const QString& providerId, bool enabled) {
  if((providerId != QLatin1String("gitlab") && providerId != QLatin1String("github")) || forgeWriteEnabled(providerId) == enabled) {
    return;
  }
  setIntegrationField(providerId, QStringLiteral("writeForge"), enabled);
  ++m_mrThreadsRev;
  emit mrThreadsChanged();
  bumpMrRevision();
}

QString AppController::mrProviderOf(const QString& taskId) const {
  const QString url = mrUrlForTask(taskId);
  const auto it = m_threadMrs.constFind(url);
  if(it != m_threadMrs.constEnd() && !it->provider.isEmpty()) {
    return it->provider;
  }
  const int row = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
  if(row >= 0) {
    const Task& t = m_tasks.items().at(row);
    if(t.externalProvider == QLatin1String("gitlab") || t.externalProvider == QLatin1String("github")) {
      return t.externalProvider;
    }
    const QString prUrl = m_tasks.gitFactsFor(taskId).value(QStringLiteral("prUrl")).toString();
    if(prUrl.contains(QStringLiteral("/-/merge_requests/"))) {
      return QStringLiteral("gitlab");
    }
    if(prUrl.contains(QStringLiteral("/pull/"))) {
      return QStringLiteral("github");
    }
  }
  return {};
}

bool AppController::resolveForgeTarget(const QString& taskId,
                                       heap::git::ForgeAuth* authOut,
                                       QString* projectOut,
                                       int* numberOut,
                                       QString* urlOut) const {
  QString url = mrUrlForTask(taskId);
  if(url.isEmpty()) {
    url = m_tasks.gitFactsFor(taskId).value(QStringLiteral("prUrl")).toString();
  }
  heap::git::ForgePrRef ref = heap::git::parseForgePrUrl(url);
  const auto mit = m_threadMrs.constFind(url);
  if(mit != m_threadMrs.constEnd()) {
    if(ref.project.isEmpty()) {
      ref.project = mit->project;
    }
    if(ref.number <= 0) {
      ref.number = mit->number;
    }
    ref.glab = (mit->provider == QLatin1String("gitlab"));
  }
  const int row = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
  if(row >= 0) {
    const Task& t = m_tasks.items().at(row);
    if(ref.project.isEmpty() && !t.externalMeta.project.isEmpty()) {
      ref.project = t.externalMeta.project;
    }
    if(ref.number <= 0) {
      ref.number = QString(t.externalId).remove(QChar('!')).remove(QChar('#')).toInt();
    }
    if(t.externalProvider == QLatin1String("gitlab") || t.externalProvider == QLatin1String("github")) {
      ref.glab = (t.externalProvider == QLatin1String("gitlab"));
    }
  }
  if(ref.project.isEmpty() || ref.number <= 0) {
    return false;
  }
  const QList<heap::git::ForgeAuth> creds = forgeCredentials();
  for(const heap::git::ForgeAuth& a : creds) {
    if(a.glab == ref.glab && (ref.host.isEmpty() || heap::git::forgeHostMatches(a, ref.host))) {
      if(authOut) {
        *authOut = a;
      }
      if(projectOut) {
        *projectOut = ref.project;
      }
      if(numberOut) {
        *numberOut = ref.number;
      }
      if(urlOut) {
        *urlOut = url;
      }
      return true;
    }
  }
  for(const heap::git::ForgeAuth& a : creds) {
    if(a.glab == ref.glab) {
      if(authOut) {
        *authOut = a;
      }
      if(projectOut) {
        *projectOut = ref.project;
      }
      if(numberOut) {
        *numberOut = ref.number;
      }
      if(urlOut) {
        *urlOut = url;
      }
      return true;
    }
  }
  return false;
}

void AppController::replyMrThread(const QString& taskId, const QString& threadId, const QString& body) {
  const QString text = body.trimmed();
  if(text.isEmpty() || threadId.isEmpty()) {
    return;
  }
  heap::git::ForgeAuth auth;
  QString project;
  int number = 0;
  QString url;
  if(!resolveForgeTarget(taskId, &auth, &project, &number, &url)) {
    emit forgeActionDone(QStringLiteral("replyThread"), threadId, false, QStringLiteral("not connected"));
    return;
  }
  if(!forgeWriteEnabled(auth.providerId)) {
    emit forgeActionDone(QStringLiteral("replyThread"), threadId, false, tr_("forge.writeDisabled"));
    return;
  }
  const auto done = [this, url, threadId](const heap::git::ForgeApi::Reply& r) {
    const bool hasGqlErr = r.ok() && QJsonDocument::fromJson(r.body).object().contains(QStringLiteral("errors"));
    if(r.ok() && !hasGqlErr) {
      if(m_threadWatch != nullptr) {
        m_threadWatch->invalidate(url);
      }
      syncMrThreads();
      emit toast(tr_("threads.replySent"));
      emit forgeActionDone(QStringLiteral("replyThread"), threadId, true, QString());
    } else {
      const QString err = hasGqlErr ? QStringLiteral("GraphQL error") : QStringLiteral("HTTP %1").arg(r.status);
      emit toast(tr_("threads.actionFailed").arg(err), QStringLiteral("error"));
      emit forgeActionDone(QStringLiteral("replyThread"), threadId, false, err);
    }
  };
  if(auth.glab) {
    const QString path = QStringLiteral("/projects/") + QString::fromUtf8(QUrl::toPercentEncoding(project)) +
                         QStringLiteral("/merge_requests/") + QString::number(number) + QStringLiteral("/discussions/") +
                         threadId + QStringLiteral("/notes");
    const QByteArray payload = QJsonDocument(QJsonObject{{QStringLiteral("body"), text}}).toJson(QJsonDocument::Compact);
    forgeApi()->postJson(auth, path, payload, done, true);
  } else {
    forgeApi()->graphqlMutation(auth, heap::git::githubReplyThreadMutation(threadId, text), done, true);
  }
}

void AppController::resolveMrThread(const QString& taskId, const QString& threadId, bool resolve) {
  if(threadId.isEmpty()) {
    return;
  }
  heap::git::ForgeAuth auth;
  QString project;
  int number = 0;
  QString url;
  if(!resolveForgeTarget(taskId, &auth, &project, &number, &url)) {
    emit forgeActionDone(QStringLiteral("resolveThread"), threadId, false, QStringLiteral("not connected"));
    return;
  }
  if(!forgeWriteEnabled(auth.providerId)) {
    emit forgeActionDone(QStringLiteral("resolveThread"), threadId, false, tr_("forge.writeDisabled"));
    return;
  }
  const auto done = [this, url, threadId, resolve](const heap::git::ForgeApi::Reply& r) {
    const bool hasGqlErr = r.ok() && QJsonDocument::fromJson(r.body).object().contains(QStringLiteral("errors"));
    if(r.ok() && !hasGqlErr) {
      if(m_threadWatch != nullptr) {
        m_threadWatch->invalidate(url);
      }
      syncMrThreads();
      emit toast(resolve ? tr_("threads.resolvedToast") : tr_("threads.unresolvedToast"));
      emit forgeActionDone(QStringLiteral("resolveThread"), threadId, true, QString());
    } else {
      const QString err = hasGqlErr ? QStringLiteral("GraphQL error") : QStringLiteral("HTTP %1").arg(r.status);
      emit toast(tr_("threads.actionFailed").arg(err), QStringLiteral("error"));
      emit forgeActionDone(QStringLiteral("resolveThread"), threadId, false, err);
    }
  };
  if(auth.glab) {
    const QString path = QStringLiteral("/projects/") + QString::fromUtf8(QUrl::toPercentEncoding(project)) +
                         QStringLiteral("/merge_requests/") + QString::number(number) + QStringLiteral("/discussions/") +
                         threadId;
    const QByteArray payload = QJsonDocument(QJsonObject{{QStringLiteral("resolved"), resolve}}).toJson(QJsonDocument::Compact);
    forgeApi()->putJson(auth, path, payload, done, true);
  } else {
    forgeApi()->graphqlMutation(auth, heap::git::githubResolveThreadMutation(threadId, resolve), done, true);
  }
}

void AppController::approveMr(const QString& taskId) {
  heap::git::ForgeAuth auth;
  QString project;
  int number = 0;
  QString url;
  if(!resolveForgeTarget(taskId, &auth, &project, &number, &url)) {
    emit forgeActionDone(QStringLiteral("approve"), taskId, false, QStringLiteral("not connected"));
    return;
  }
  if(!forgeWriteEnabled(auth.providerId)) {
    emit forgeActionDone(QStringLiteral("approve"), taskId, false, tr_("forge.writeDisabled"));
    return;
  }
  const QString path = auth.glab ? QStringLiteral("/projects/") + QString::fromUtf8(QUrl::toPercentEncoding(project)) +
                                       QStringLiteral("/merge_requests/") + QString::number(number) + QStringLiteral("/approve")
                                 : QStringLiteral("/repos/") + project + QStringLiteral("/pulls/") + QString::number(number) +
                                       QStringLiteral("/reviews");
  const QByteArray payload = auth.glab ? QByteArrayLiteral("{}")
                                       : QJsonDocument(QJsonObject{{QStringLiteral("event"), QStringLiteral("APPROVE")}})
                                             .toJson(QJsonDocument::Compact);
  forgeApi()->postJson(
      auth,
      path,
      payload,
      [this, taskId](const heap::git::ForgeApi::Reply& r) {
        if(r.ok()) {
          emit toast(tr_("mr.action.approved"));
          refreshGitForTaskBranch(taskId);
          bumpMrRevision();
          emit forgeActionDone(QStringLiteral("approve"), taskId, true, QString());
        } else {
          const QString err = QStringLiteral("HTTP %1").arg(r.status);
          emit toast(tr_("mr.action.failed").arg(err), QStringLiteral("error"));
          emit forgeActionDone(QStringLiteral("approve"), taskId, false, err);
        }
      },
      true);
}

void AppController::requestMrReviewers(const QString& taskId, const QStringList& handles) {
  QStringList clean;
  for(const QString& raw : handles) {
    QString h = raw.trimmed();
    if(h.startsWith(QLatin1Char('@'))) {
      h = h.mid(1);
    }
    if(!h.isEmpty() && !clean.contains(h)) {
      clean.append(h);
    }
  }
  if(clean.isEmpty()) {
    return;
  }
  heap::git::ForgeAuth auth;
  QString project;
  int number = 0;
  QString url;
  if(!resolveForgeTarget(taskId, &auth, &project, &number, &url)) {
    emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, false, QStringLiteral("not connected"));
    return;
  }
  if(!forgeWriteEnabled(auth.providerId)) {
    emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, false, tr_("forge.writeDisabled"));
    return;
  }
  if(!auth.glab) {
    const QString path = QStringLiteral("/repos/") + project + QStringLiteral("/pulls/") + QString::number(number) +
                         QStringLiteral("/requested_reviewers");
    const QByteArray payload = QJsonDocument(QJsonObject{{QStringLiteral("reviewers"), QJsonArray::fromStringList(clean)}})
                                   .toJson(QJsonDocument::Compact);
    forgeApi()->postJson(
        auth,
        path,
        payload,
        [this, taskId, clean](const heap::git::ForgeApi::Reply& r) {
          if(r.ok()) {
            emit toast(tr_("mr.action.reviewRequested").arg(clean.join(QStringLiteral(", "))));
            refreshGitForTaskBranch(taskId);
            emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, true, QString());
          } else {
            const QString err = QStringLiteral("HTTP %1").arg(r.status);
            emit toast(tr_("mr.action.failed").arg(err), QStringLiteral("error"));
            emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, false, err);
          }
        },
        true);
    return;
  }
  // GitLab requires numeric user_ids: resolve each username via GET /users?username=<h>.
  auto ids = std::make_shared<QJsonArray>();
  auto left = std::make_shared<int>(static_cast<int>(clean.size()));
  for(const QString& h : clean) {
    const QString lookup = QStringLiteral("/users?username=") + QString::fromUtf8(QUrl::toPercentEncoding(h));
    forgeApi()->get(auth, lookup, [this, auth, project, number, taskId, clean, h, ids, left](const heap::git::ForgeApi::Reply& ur) {
      if(ur.ok()) {
        const qint64 uid = heap::git::parseGitlabUserId(ur.body, h);
        if(uid > 0) {
          ids->append(uid);
        }
      }
      if(--(*left) > 0) {
        return;
      }
      if(ids->isEmpty()) {
        emit toast(tr_("mr.action.failed").arg(QStringLiteral("users not found")), QStringLiteral("error"));
        emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, false, QStringLiteral("users not found"));
        return;
      }
      const QString mrPath = QStringLiteral("/projects/") + QString::fromUtf8(QUrl::toPercentEncoding(project)) +
                             QStringLiteral("/merge_requests/") + QString::number(number);
      const QByteArray payload = QJsonDocument(QJsonObject{{QStringLiteral("reviewer_ids"), *ids}}).toJson(QJsonDocument::Compact);
      forgeApi()->putJson(
          auth,
          mrPath,
          payload,
          [this, taskId, clean](const heap::git::ForgeApi::Reply& pr) {
            if(pr.ok()) {
              emit toast(tr_("mr.action.reviewRequested").arg(clean.join(QStringLiteral(", "))));
              refreshGitForTaskBranch(taskId);
              emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, true, QString());
            } else {
              const QString err = QStringLiteral("HTTP %1").arg(pr.status);
              emit toast(tr_("mr.action.failed").arg(err), QStringLiteral("error"));
              emit forgeActionDone(QStringLiteral("requestReviewers"), taskId, false, err);
            }
          },
          true);
    });
  }
}

void AppController::mergeMr(const QString& taskId) {
  heap::git::ForgeAuth auth;
  QString project;
  int number = 0;
  QString url;
  if(!resolveForgeTarget(taskId, &auth, &project, &number, &url)) {
    emit forgeActionDone(QStringLiteral("merge"), taskId, false, QStringLiteral("not connected"));
    return;
  }
  if(!forgeWriteEnabled(auth.providerId)) {
    emit forgeActionDone(QStringLiteral("merge"), taskId, false, tr_("forge.writeDisabled"));
    return;
  }
  const QString path = auth.glab ? QStringLiteral("/projects/") + QString::fromUtf8(QUrl::toPercentEncoding(project)) +
                                       QStringLiteral("/merge_requests/") + QString::number(number) + QStringLiteral("/merge")
                                 : QStringLiteral("/repos/") + project + QStringLiteral("/pulls/") + QString::number(number) +
                                       QStringLiteral("/merge");
  forgeApi()->putJson(
      auth,
      path,
      QByteArrayLiteral("{}"),
      [this, taskId, url](const heap::git::ForgeApi::Reply& r) {
        if(r.ok()) {
          if(auto it = m_threadMrs.find(url); it != m_threadMrs.end()) {
            it->open = false;
          }
          emit toast(tr_("mr.action.merged"));
          refreshGitForTaskBranch(taskId);
          reconcileWaits(true);
          ++m_mrThreadsRev;
          emit mrThreadsChanged();
          bumpMrRevision();
          emit forgeActionDone(QStringLiteral("merge"), taskId, true, QString());
        } else {
          const QString err = QStringLiteral("HTTP %1").arg(r.status);
          emit toast(tr_("mr.action.failed").arg(err), QStringLiteral("error"));
          emit forgeActionDone(QStringLiteral("merge"), taskId, false, err);
        }
      },
      true);
}

void AppController::refreshWaitsNow() {
  if(m_gitWatcher) {
    m_gitWatcher->refreshPrs();
  }
  if(m_threadWatch != nullptr) {
    for(auto it = m_threadMrs.constBegin(); it != m_threadMrs.constEnd(); ++it) {
      if(it->open) {
        m_threadWatch->invalidate(it.key());
      }
    }
  }
  syncMrThreads();
  reconcileWaits(false);
}
