#include "git/PrFacts.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QStringList>

namespace heap::git {

QString ghPrJsonFields() {
  return QStringLiteral(
      "state,number,url,title,isDraft,statusCheckRollup,author,reviewDecision,reviewRequests,mergeable,baseRefName,headRefOid");
}

// Handles both CheckRun nodes (status QUEUED/IN_PROGRESS/COMPLETED +
// conclusion) and legacy StatusContext nodes (state SUCCESS/PENDING/FAILURE/
// ERROR). Any failure wins, then any pending, else passing.
QString rollupChecks(const QJsonArray& arr) {
  if(arr.isEmpty()) {
    return QString();
  }
  bool anyFail = false;
  bool anyPending = false;
  bool anySuccess = false;
  for(const auto& v : arr) {
    const auto o = v.toObject();
    const QString status = o.value(QStringLiteral("status")).toString().toUpper();
    const QString state = o.value(QStringLiteral("state")).toString().toUpper();
    QString concl = o.value(QStringLiteral("conclusion")).toString().toUpper();
    if(!state.isEmpty()) {
      concl = state;  // StatusContext carries no conclusion
    }
    if(status == QLatin1String("QUEUED") || status == QLatin1String("IN_PROGRESS") || status == QLatin1String("PENDING") ||
       state == QLatin1String("PENDING") || state == QLatin1String("EXPECTED")) {
      anyPending = true;
    } else if(concl == QLatin1String("FAILURE") || concl == QLatin1String("ERROR") || concl == QLatin1String("CANCELLED") ||
              concl == QLatin1String("TIMED_OUT") || concl == QLatin1String("ACTION_REQUIRED")) {
      anyFail = true;
    } else if(concl == QLatin1String("SUCCESS") || concl == QLatin1String("NEUTRAL") || concl == QLatin1String("SKIPPED")) {
      anySuccess = true;
    }
  }
  if(anyFail) {
    return QStringLiteral("failing");
  }
  if(anyPending) {
    return QStringLiteral("pending");
  }
  if(anySuccess) {
    return QStringLiteral("passing");
  }
  return QString();
}

namespace {

// A GitLab pipeline status in the rollup's words.
QString pipelineChecks(const QString& status) {
  const QString s = status.toLower();
  if(s == QLatin1String("failed") || s == QLatin1String("canceled")) {
    return QStringLiteral("failing");
  }
  // "manual": the pipeline waits for a person to start a job. Not a pass,
  // though the card's dot said so (dogfood 2026-10-21).
  if(s == QLatin1String("running") || s == QLatin1String("pending") || s == QLatin1String("created") ||
     s == QLatin1String("waiting_for_resource") || s == QLatin1String("preparing") || s == QLatin1String("scheduled") ||
     s == QLatin1String("manual")) {
    return QStringLiteral("pending");
  }
  if(s == QLatin1String("success")) {
    return QStringLiteral("passing");
  }
  // skipped: nothing ran, so nothing passed either.
  return QString();
}

void parseGlab(const QJsonObject& o, PrInfo& info) {
  QString state = o.value(QStringLiteral("state")).toString().toLower();
  if(state == QLatin1String("opened")) {
    state = QStringLiteral("open");
  }
  info.state = state;
  info.number = o.value(QStringLiteral("iid")).toInt();
  info.headSha = o.value(QStringLiteral("sha")).toString();
  info.url = o.value(QStringLiteral("web_url")).toString();
  info.title = o.value(QStringLiteral("title")).toString();
  info.baseRef = o.value(QStringLiteral("target_branch")).toString();
  info.projectId = o.value(QStringLiteral("project_id")).toInteger();
  info.draft = o.value(QStringLiteral("draft")).toBool() || o.value(QStringLiteral("work_in_progress")).toBool();
  info.author = o.value(QStringLiteral("author")).toObject().value(QStringLiteral("username")).toString();
  for(const auto& v : o.value(QStringLiteral("reviewers")).toArray()) {
    const QString name = v.toObject().value(QStringLiteral("username")).toString();
    if(!name.isEmpty()) {
      info.reviewRequests.append(name);
    }
  }
  QJsonObject pipeline = o.value(QStringLiteral("head_pipeline")).toObject();
  const bool ofHead = !pipeline.isEmpty();
  if(pipeline.isEmpty()) {
    pipeline = o.value(QStringLiteral("pipeline")).toObject();
  }
  info.checks = pipelineChecks(pipeline.value(QStringLiteral("status")).toString());
  info.checksSha = pipeline.value(QStringLiteral("sha")).toString();
  if(info.checksSha.isEmpty() && !info.checks.isEmpty()) {
    info.checksSha = info.headSha;
  }
  // The head pipeline is the head's by GitLab's own word (a merged-results
  // run has a commit of its own); the branch's last pipeline is the head's
  // only when its commit is.
  if(!info.checks.isEmpty()) {
    info.checksHead = ofHead ? info.headSha : info.checksSha;
  }
  // detailed_merge_status says why an MR cannot be merged yet; map the ones
  // that name a person's move onto GitHub's review vocabulary.
  const QString detailed = o.value(QStringLiteral("detailed_merge_status")).toString();
  if(detailed == QLatin1String("not_approved")) {
    info.reviewDecision = QStringLiteral("REVIEW_REQUIRED");
  } else if(detailed == QLatin1String("requested_changes")) {
    info.reviewDecision = QStringLiteral("CHANGES_REQUESTED");
  }
  if(o.value(QStringLiteral("has_conflicts")).toBool() || detailed == QLatin1String("conflict")) {
    info.mergeable = QStringLiteral("CONFLICTING");
  } else if(detailed == QLatin1String("mergeable")) {
    info.mergeable = QStringLiteral("MERGEABLE");
  } else if(!detailed.isEmpty()) {
    info.mergeable = QStringLiteral("UNKNOWN");
  }
}

void parseGh(const QJsonObject& o, PrInfo& info) {
  info.state = o.value(QStringLiteral("state")).toString().toLower();
  info.number = o.value(QStringLiteral("number")).toInt();
  info.url = o.value(QStringLiteral("url")).toString();
  info.title = o.value(QStringLiteral("title")).toString();
  info.baseRef = o.value(QStringLiteral("baseRefName")).toString();
  info.headSha = o.value(QStringLiteral("headRefOid")).toString();
  info.draft = o.value(QStringLiteral("isDraft")).toBool();
  info.checks = rollupChecks(o.value(QStringLiteral("statusCheckRollup")).toArray());
  info.checksSha = info.checks.isEmpty() ? QString() : info.headSha;
  info.checksHead = info.checksSha;
  info.author = o.value(QStringLiteral("author")).toObject().value(QStringLiteral("login")).toString();
  info.reviewDecision = o.value(QStringLiteral("reviewDecision")).toString().toUpper();
  info.mergeable = o.value(QStringLiteral("mergeable")).toString().toUpper();
  for(const auto& v : o.value(QStringLiteral("reviewRequests")).toArray()) {
    const QJsonObject r = v.toObject();
    // A user has a login; a team has a slug (or at least a name).
    QString who = r.value(QStringLiteral("login")).toString();
    if(who.isEmpty()) {
      who = r.value(QStringLiteral("slug")).toString();
    }
    if(who.isEmpty()) {
      who = r.value(QStringLiteral("name")).toString();
    }
    if(!who.isEmpty()) {
      info.reviewRequests.append(who);
    }
  }
}

}  // namespace

PrInfo parsePrJson(const QByteArray& raw, bool glab) {
  PrInfo info;
  QJsonParseError err{};
  const auto doc = QJsonDocument::fromJson(raw, &err);
  if(err.error != QJsonParseError::NoError || !doc.isObject()) {
    return info;
  }
  if(glab) {
    parseGlab(doc.object(), info);
  } else {
    parseGh(doc.object(), info);
  }
  return info;
}

QString parseLogin(const QByteArray& raw, bool glab) {
  if(glab) {
    const auto doc = QJsonDocument::fromJson(raw);
    return doc.isObject() ? doc.object().value(QStringLiteral("username")).toString().trimmed() : QString();
  }
  QString line = QString::fromUtf8(raw).trimmed();
  // `--jq .login` prints the bare login; anything with spaces or braces is an
  // error message or JSON, not a handle.
  if(line.isEmpty() || line.contains(QChar(' ')) || line.contains(QChar('{')) || line.contains(QChar('\n'))) {
    return {};
  }
  return line;
}

MoveVerdict whoseMove(const PrInfo& pr, const QString& myLogin) {
  if(pr.state != QLatin1String("open") || pr.draft || myLogin.isEmpty()) {
    return {};
  }
  const auto isMe = [&myLogin](const QString& who) {
    return who.compare(myLogin, Qt::CaseInsensitive) == 0;
  };
  for(const QString& who : pr.reviewRequests) {
    if(isMe(who)) {
      return {.move = Move::Mine, .reason = QStringLiteral("reviewRequested")};
    }
  }
  // Someone else's PR that does not ask me for anything: not my business.
  if(pr.author.isEmpty() || !isMe(pr.author)) {
    return {};
  }
  if(pr.checks == QLatin1String("failing")) {
    return {.move = Move::Mine, .reason = QStringLiteral("ciFailing")};
  }
  if(pr.reviewDecision == QLatin1String("CHANGES_REQUESTED")) {
    return {.move = Move::Mine, .reason = QStringLiteral("changesRequested")};
  }
  if(pr.mergeable == QLatin1String("CONFLICTING")) {
    return {.move = Move::Mine, .reason = QStringLiteral("conflicts")};
  }
  if(pr.checks == QLatin1String("pending")) {
    return {.move = Move::Theirs, .reason = QStringLiteral("ciRunning")};
  }
  const bool approved = pr.reviewDecision == QLatin1String("APPROVED");
  if(pr.reviewDecision == QLatin1String("REVIEW_REQUIRED") || (!approved && !pr.reviewRequests.isEmpty())) {
    return {.move = Move::Theirs, .reason = QStringLiteral("awaitingReview")};
  }
  // Approved, or a repo that asks for no review: mine once it can merge.
  if((approved || pr.reviewDecision.isEmpty()) && pr.mergeable == QLatin1String("MERGEABLE")) {
    return {.move = Move::Mine, .reason = QStringLiteral("readyToMerge")};
  }
  return {};
}

QString moveName(Move m) {
  switch(m) {
    case Move::Mine:
      return QStringLiteral("mine");
    case Move::Theirs:
      return QStringLiteral("theirs");
    case Move::None:
      break;
  }
  return {};
}

QString ciDotOf(const QString& ci) {
  const QString c = ci.trimmed().toLower();
  if(c == QLatin1String("failed") || c == QLatin1String("failing") || c == QLatin1String("failure") || c == QLatin1String("error")) {
    return QStringLiteral("failed");
  }
  if(c == QLatin1String("success") || c == QLatin1String("passed") || c == QLatin1String("passing")) {
    return QStringLiteral("passed");
  }
  if(c.isEmpty() || c == QLatin1String("canceled") || c == QLatin1String("cancelled") || c == QLatin1String("skipped")) {
    return {};
  }
  if(c == QLatin1String("unknown")) {
    return QStringLiteral("unknown");
  }
  // running, pending, created, preparing, scheduled, manual,
  // waiting_for_resource: not over yet.
  return QStringLiteral("running");
}

MrDots mrDots(const MrSignals& s) {
  const QString state = s.state.toLower();
  const bool open = state == QLatin1String("open") || state == QLatin1String("opened") || state == QLatin1String("draft");
  if(!open) {
    return {};
  }
  MrDots out;
  out.ci = ciDotOf(s.ci);
  const QString ms = s.mergeStatus.toLower();
  const bool draft = s.draft || state == QLatin1String("draft") || ms == QLatin1String("draft") || ms == QLatin1String("draft_status");
  const bool conflict = s.conflict || ms == QLatin1String("conflict") || ms == QLatin1String("dirty") ||
                        ms == QLatin1String("conflicting") || ms == QLatin1String("cannot_be_merged");
  const bool changes = s.reviewDecision == QLatin1String("CHANGES_REQUESTED") || ms == QLatin1String("requested_changes");
  const bool known =
      draft || conflict || changes || !s.reviewDecision.isEmpty() || !ms.isEmpty() || s.approvalsRequired >= 0 || s.ownersPending >= 0;
  if(!known) {
    return out;
  }
  if(conflict || changes) {
    out.merge = QStringLiteral("blocked");
    return out;
  }
  // Approvals: what says "not yet" wins over what says "enough".
  const bool notYet = s.reviewDecision == QLatin1String("REVIEW_REQUIRED") || ms == QLatin1String("not_approved") || s.ownersPending > 0 ||
                      (s.approvalsRequired > 0 && s.approvalsGiven >= 0 && s.approvalsGiven < s.approvalsRequired);
  const bool enough = s.reviewDecision == QLatin1String("APPROVED") ||
                      (s.approvalsRequired >= 0 && s.approvalsGiven >= s.approvalsRequired && s.approvalsGiven >= 0) ||
                      s.ownersPending == 0 || ms == QLatin1String("mergeable") || ms == QLatin1String("clean") ||
                      ms == QLatin1String("unstable") || ms == QLatin1String("ci_must_pass") || ms == QLatin1String("ci_still_running");
  const bool approved = enough && !notYet;
  out.merge = approved && !draft && out.ci == QLatin1String("passed") ? QStringLiteral("ready") : QStringLiteral("waiting");
  return out;
}

int reviewStateRank(const QString& state) {
  const QString s = state.trimmed().toLower();
  if(s == QLatin1String("open") || s == QLatin1String("opened") || s == QLatin1String("draft")) {
    return 2;
  }
  return s == QLatin1String("merged") ? 1 : 0;
}

bool reviewBeats(const ReviewPick& a, const ReviewPick& b) {
  const int ra = reviewStateRank(a.state);
  const int rb = reviewStateRank(b.state);
  if(ra != rb) {
    return ra > rb;
  }
  if(a.mine != b.mine) {
    return a.mine;
  }
  if(a.link != b.link) {
    return a.link > b.link;
  }
  if(a.updatedAt.isValid() != b.updatedAt.isValid()) {
    return a.updatedAt.isValid();
  }
  return a.updatedAt > b.updatedAt;
}

QString currentCi(const QList<CiReading>& readings) {
  return pickCi(readings).ci;
}

QString ciWordOf(const QString& ci) {
  const QString c = ci.trimmed().toLower();
  if(c == QLatin1String("canceled") || c == QLatin1String("cancelled") || c == QLatin1String("canceling")) {
    return QStringLiteral("canceled");
  }
  const QString dot = ciDotOf(c);
  if(dot == QLatin1String("passed")) {
    return QStringLiteral("success");
  }
  return dot;  // "failed" | "running" | "unknown" | ""
}

QString ciPageOf(const QString& requestUrl, bool gitlab) {
  QString u = requestUrl.trimmed();
  while(u.endsWith(QChar('/'))) {
    u.chop(1);
  }
  if(u.isEmpty()) {
    return {};
  }
  return u + (gitlab ? QStringLiteral("/pipelines") : QStringLiteral("/checks"));
}

CiPick pickCi(const QList<CiReading>& readings) {
  // The head as the latest look saw it: a result about another commit is
  // about an older push.
  QString head;
  QDateTime headAt;
  for(const CiReading& r : readings) {
    if(r.mrHead.isEmpty()) {
      continue;
    }
    if(head.isEmpty() || (r.seenAt.isValid() && (!headAt.isValid() || r.seenAt > headAt))) {
      head = r.mrHead;
      headAt = r.seenAt;
    }
  }
  CiPick out;
  const auto later = [&readings](int a, int b) {
    // Whether reading a is a later look than reading b (-1 = none yet).
    if(b < 0) {
      return true;
    }
    const QDateTime& at = readings.at(a).seenAt;
    const QDateTime& bt = readings.at(b).seenAt;
    return at.isValid() && (!bt.isValid() || at > bt);
  };
  for(int i = 0; i < readings.size(); ++i) {
    const CiReading& r = readings.at(i);
    if(r.ci.trimmed().isEmpty()) {
      continue;
    }
    const QString about = r.ciHead.isEmpty() ? r.mrHead : r.ciHead;
    const bool stale =
        (!r.ciHead.isEmpty() && !r.mrHead.isEmpty() && r.ciHead != r.mrHead) || (!about.isEmpty() && !head.isEmpty() && about != head);
    if(stale) {
      if(later(i, out.staleIndex)) {
        out.staleIndex = i;
      }
      continue;
    }
    if(later(i, out.index)) {
      out.index = i;
    }
  }
  if(out.index >= 0) {
    out.ci = readings.at(out.index).ci;
  } else if(out.staleIndex >= 0) {
    out.ci = QStringLiteral("unknown");
  }
  return out;
}

QString ghPrChecksJsonFields() {
  return QStringLiteral("name,state,link,startedAt,completedAt");
}

namespace {

bool checkFailed(const QString& state) {
  static const QStringList failed{QStringLiteral("FAILURE"),
                                  QStringLiteral("ERROR"),
                                  QStringLiteral("CANCELLED"),
                                  QStringLiteral("TIMED_OUT"),
                                  QStringLiteral("ACTION_REQUIRED"),
                                  QStringLiteral("STARTUP_FAILURE")};
  return failed.contains(state);
}

bool checkPending(const QString& state) {
  static const QStringList pending{QStringLiteral("PENDING"),
                                   QStringLiteral("QUEUED"),
                                   QStringLiteral("IN_PROGRESS"),
                                   QStringLiteral("WAITING"),
                                   QStringLiteral("REQUESTED"),
                                   QStringLiteral("EXPECTED")};
  return pending.contains(state);
}

}  // namespace

PrChecks parseGhPrChecks(const QByteArray& raw) {
  PrChecks out;
  QJsonParseError err{};
  const QJsonDocument doc = QJsonDocument::fromJson(raw.trimmed(), &err);
  if(err.error != QJsonParseError::NoError || !doc.isArray()) {
    return out;
  }
  out.ok = true;
  int total = 0;
  int done = 0;
  int failed = 0;
  int passed = 0;
  for(const QJsonValue& v : doc.array()) {
    const QJsonObject o = v.toObject();
    const QString name = o.value(QStringLiteral("name")).toString();
    if(name.isEmpty()) {
      continue;
    }
    const QString state = o.value(QStringLiteral("state")).toString().toUpper();
    ++total;
    if(state == QLatin1String("SUCCESS")) {
      ++passed;
    }
    if(!checkPending(state)) {
      ++done;
    }
    if(!checkFailed(state)) {
      continue;
    }
    ++failed;
    const QString link = o.value(QStringLiteral("link")).toString();
    const QDateTime started = QDateTime::fromString(o.value(QStringLiteral("startedAt")).toString(), Qt::ISODate);
    const QDateTime ended = QDateTime::fromString(o.value(QStringLiteral("completedAt")).toString(), Qt::ISODate);
    // gh prints 0001-01-01 for a time it does not have.
    const bool timed = started.isValid() && ended.isValid() && started.date().year() > 1 && ended >= started;
    out.jobs.append(QVariantMap{{QStringLiteral("id"), link.isEmpty() ? name : link},
                                {QStringLiteral("name"), name},
                                {QStringLiteral("seconds"), timed ? started.secsTo(ended) : 0},
                                {QStringLiteral("url"), link},
                                {QStringLiteral("hasLog"), false},
                                {QStringLiteral("state"), state.toLower()}});
  }
  out.counts = QVariantMap{{QStringLiteral("total"), total},
                           {QStringLiteral("done"), done},
                           {QStringLiteral("failed"), failed},
                           {QStringLiteral("passed"), passed}};
  return out;
}

bool ghPrChecksAnswered(int exitCode) {
  return exitCode == 0 || exitCode == 1 || exitCode == 8;
}

QString ghChecksTarget(const QString& requestUrl, bool gitlab, bool trackerRun, bool ghAvailable) {
  const QString u = requestUrl.trimmed();
  if(gitlab || trackerRun || !ghAvailable || !u.contains(QStringLiteral("/pull/"))) {
    return {};
  }
  return u;
}

}  // namespace heap::git
