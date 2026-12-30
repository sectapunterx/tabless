#include "git/MrThreads.h"
#include "integrations/ReviewThreadState.h"
#include "net/FeatureGate.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QRegularExpression>
#include <QSet>
#include <QUrl>

#include <algorithm>
#include <chrono>
#include <memory>

namespace heap::git {

namespace {

int discussionReadStatus(const ForgeApi::Reply& reply, bool parsed) {
  if(!reply.ok()) {
    return reply.status;
  }
  return parsed ? 200 : 422;
}

QString bare(const QString& handle) {
  QString s = handle.trimmed();
  while(s.startsWith(QLatin1Char('@'))) {
    s = s.mid(1);
  }
  return s;
}

bool same(const QString& a, const QString& b) {
  const QString x = bare(a);
  return !x.isEmpty() && x.compare(bare(b), Qt::CaseInsensitive) == 0;
}

QDateTime stamp(const QJsonValue& v) {
  QDateTime t = QDateTime::fromString(v.toString(), Qt::ISODateWithMs);
  if(!t.isValid()) {
    t = QDateTime::fromString(v.toString(), Qt::ISODate);
  }
  return t;
}

// Pages one after another ("[…]\n[…]"): each top-level array, in order.
QList<QJsonArray> splitPages(const QByteArray& pages) {
  QList<QJsonArray> out;
  int depth = 0;
  bool inString = false;
  qsizetype start = -1;
  for(qsizetype i = 0; i < pages.size(); ++i) {
    const char c = pages.at(i);
    if(inString) {
      if(c == '\\') {
        ++i;
      } else if(c == '"') {
        inString = false;
      }
      continue;
    }
    if(c == '"') {
      inString = true;
    } else if(c == '[' || c == '{') {
      if(depth++ == 0) {
        start = i;
      }
    } else if((c == ']' || c == '}') && --depth == 0 && start >= 0) {
      const QJsonDocument doc = QJsonDocument::fromJson(pages.mid(start, i - start + 1));
      if(doc.isArray()) {
        out << doc.array();
      }
      start = -1;
    }
  }
  return out;
}

// GitLab's system notes that matter here: a push, an approval, a review asked.
void readSystemNote(const QJsonObject& n, MrThreadFacts& f) {
  const QString body = n.value(QStringLiteral("body")).toString().trimmed();
  const QString who = n.value(QStringLiteral("author")).toObject().value(QStringLiteral("username")).toString();
  const QDateTime at = stamp(n.value(QStringLiteral("created_at")));
  static const QRegularExpression pushRx(QStringLiteral("^added \\d+ (new )?commits?"));
  if(pushRx.match(body).hasMatch()) {
    f.events.append({MrEvent::Push, who, at});
  } else if(body.startsWith(QStringLiteral("approved this merge request"))) {
    f.events.append({MrEvent::Approved, who, at});
  } else if(body.startsWith(QStringLiteral("requested review from"))) {
    static const QRegularExpression handleRx(QStringLiteral("@([\\w.\\-]+)"));
    auto it = handleRx.globalMatch(body);
    while(it.hasNext()) {
      f.events.append({MrEvent::ReviewRequested, it.next().captured(1), at});
    }
  }
}

ThreadNote githubNote(const QJsonObject& c) {
  ThreadNote n;
  n.id = QString::number(c.value(QStringLiteral("databaseId")).toVariant().toLongLong());
  const auto author = c.value(QStringLiteral("author")).toObject();
  n.author = author.value(QStringLiteral("login")).toString();
  n.displayName = author.value(QStringLiteral("name")).toString();
  n.email = author.value(QStringLiteral("email")).toString();
  n.avatar = author.value(QStringLiteral("avatarUrl")).toString();
  n.at = stamp(c.value(QStringLiteral("createdAt")));
  n.body = c.value(QStringLiteral("body")).toString();
  n.url = c.value(QStringLiteral("url")).toString();
  return n;
}

}  // namespace

MrThreadFacts parseGitlabDiscussions(const QByteArray& pages, const QString& mrUrl, bool* ok) {
  MrThreadFacts f;
  const QList<QJsonArray> arrays = splitPages(pages);
  QSet<QString> seen;
  const bool good = !arrays.isEmpty() || pages.trimmed().isEmpty();
  QString base = mrUrl;
  const qsizetype hash = base.indexOf(QLatin1Char('#'));
  if(hash >= 0) {
    base.truncate(hash);
  }
  for(const QJsonArray& arr : arrays) {
    for(const auto& dv : arr) {
      const QJsonObject d = dv.toObject();
      MrThread t;
      t.id = d.value(QStringLiteral("id")).toString();
      if(t.id.isEmpty() || seen.contains(t.id)) {
        f.partial = true;
        continue;
      }
      seen.insert(t.id);
      heap::review::threads::GitlabState state;
      for(const auto& nv : d.value(QStringLiteral("notes")).toArray()) {
        const QJsonObject n = nv.toObject();
        if(n.value(QStringLiteral("system")).toBool()) {
          readSystemNote(n, f);
          continue;
        }
        state.observe(n);
        if(t.path.isEmpty()) {
          const QJsonObject pos = n.value(QStringLiteral("position")).toObject();
          if(!pos.isEmpty()) {
            t.diffHead = pos.value(QStringLiteral("head_sha")).toString();
            t.path = pos.value(QStringLiteral("new_path")).toString();
            if(t.path.isEmpty()) {
              t.path = pos.value(QStringLiteral("old_path")).toString();
            }
            const auto range = pos.value(QStringLiteral("line_range")).toObject();
            const auto first = range.value(QStringLiteral("start")).toObject();
            const auto last = range.value(QStringLiteral("end")).toObject();
            const int oldNumber = pos.value(QStringLiteral("old_line")).toInt();
            const int newNumber = pos.value(QStringLiteral("new_line")).toInt();
            // A context line may carry both numbers. Respect a typed LEFT
            // endpoint when it also agrees with the position itself.
            const bool left =
                newNumber <= 0 || (oldNumber > 0 && last.value("type") == "old" && last.value("old_line").toInt() == oldNumber);
            t.line = left ? oldNumber : newNumber;
            t.side = left ? QStringLiteral("LEFT") : QStringLiteral("RIGHT");
            if(left) {
              const auto oldPath = pos.value(QStringLiteral("old_path")).toString();
              if(!oldPath.isEmpty()) {
                t.path = oldPath;
              }
            }
            const auto coordinate = [left](const QJsonObject& endpoint) {
              const auto type = endpoint.value("type").toString();
              if(!type.isEmpty() && type != (left ? QLatin1String("old") : QLatin1String("new"))) {
                return 0;
              }
              return endpoint.value(left ? "old_line" : "new_line").toInt();
            };
            const int start = coordinate(first);
            if(start > 0 && start < t.line && coordinate(last) == t.line) {
              t.startLine = start;
            }
          }
        }
        ThreadNote note;
        note.id = QString::number(n.value(QStringLiteral("id")).toVariant().toLongLong());
        const auto author = n.value(QStringLiteral("author")).toObject();
        note.author = author.value(QStringLiteral("username")).toString();
        note.displayName = author.value(QStringLiteral("name")).toString();
        note.email = author.value(QStringLiteral("public_email")).toString();
        note.avatar = author.value(QStringLiteral("avatar_url")).toString();
        note.at = stamp(n.value(QStringLiteral("created_at")));
        note.body = n.value(QStringLiteral("body")).toString();
        note.url = base.isEmpty() ? QString() : base + QStringLiteral("#note_") + note.id;
        t.notes.append(note);
      }
      if(t.notes.isEmpty()) {
        continue;  // system notes only
      }
      const auto individual = d.value(QStringLiteral("individual_note")).toBool(!state.any);
      t.resolvable = state.any;
      t.resolved = state.canReopen();
      t.canResolve = !individual && state.canResolve();
      t.canReopen = !individual && state.canReopen();
      t.canReply = !individual && (!state.any || state.canResolve());
      t.lastStamp = heap::review::threads::stamp(t.notes.last().body);
      t.noteCount = static_cast<int>(t.notes.size());
      t.starter = t.notes.first().author;
      f.threads.append(t);
    }
  }
  f.ok = good;
  if(ok != nullptr) {
    *ok = good;
  }
  return f;
}

QByteArray githubThreadsQuery(const QString& owner, const QString& repo, int number, const QString& after) {
  // Read only: review threads (resolved or not, the file and line, who
  // started it, the last 20 words), the general conversation's last 50, and
  // the timeline's review requests, reviews and commits.
  QString query = QStringLiteral(
      "query($owner:String!,$name:String!,$number:Int!,$after:String){viewer{id login} rateLimit{cost remaining} "
      "repository(owner:$owner,name:$name){nameWithOwner pullRequest(number:$number){id number headRefOid updatedAt "
      "reviewThreads(first:100,after:$after){totalCount pageInfo{hasNextPage endCursor} "
      "nodes{id isResolved viewerCanResolve viewerCanUnresolve viewerCanReply path line diffSide isOutdated "
      "originalLine startLine startDiffSide originalStartLine "
      "head:comments(first:1){nodes{author{login} diffHunk originalCommit{oid}}} "
      "comments(last:20){totalCount pageInfo{startCursor hasPreviousPage} nodes{databaseId:fullDatabaseId "
      "author{login avatarUrl(size:64) ... on User{name email}} body createdAt "
      "url}}}}");
  QJsonObject vars{{QStringLiteral("owner"), owner}, {QStringLiteral("name"), repo}, {QStringLiteral("number"), number}};
  if(!after.isEmpty()) {
    vars.insert(QStringLiteral("after"), after);
  } else {
    query += QStringLiteral(
        "comments(last:50){totalCount pageInfo{startCursor hasPreviousPage} nodes{databaseId:fullDatabaseId "
        "author{login avatarUrl(size:64) ... on User{name email}} body createdAt "
        "url}}"
        "timelineItems(last:50,itemTypes:[REVIEW_REQUESTED_EVENT,PULL_REQUEST_REVIEW,PULL_REQUEST_COMMIT]){nodes{__typename "
        "... on ReviewRequestedEvent{createdAt requestedReviewer{... on User{login}}} "
        "... on PullRequestReview{author{login} submittedAt state} "
        "... on PullRequestCommit{commit{committedDate}}}}");
  }
  query += QStringLiteral("}}}");
  return QJsonDocument(QJsonObject{{QStringLiteral("query"), query}, {QStringLiteral("variables"), vars}}).toJson(QJsonDocument::Compact);
}

static MrThreadFacts parseGithubObject(const QJsonObject& root, bool* ok) {
  MrThreadFacts f;
  const QJsonObject data = root.value(QStringLiteral("data")).toObject();
  const QJsonObject pr = data.value(QStringLiteral("repository")).toObject().value(QStringLiteral("pullRequest")).toObject();
  const bool good = !pr.isEmpty() && root.value(QStringLiteral("errors")).toArray().isEmpty();
  if(ok != nullptr) {
    *ok = good;
  }
  if(!good) {
    return f;
  }
  f.viewer = data.value(QStringLiteral("viewer")).toObject().value(QStringLiteral("login")).toString();
  f.head = pr.value(QStringLiteral("headRefOid")).toString();
  const auto connection = pr.value(QStringLiteral("reviewThreads")).toObject();
  f.partial = connection.value("pageInfo").toObject().value("hasNextPage").toBool() ||
              connection.value("totalCount").toInt() > connection.value("nodes").toArray().size();
  const auto before = [](const QJsonObject& comments) {
    const auto page = comments.value(QStringLiteral("pageInfo")).toObject();
    return page.value(QStringLiteral("hasPreviousPage")).toBool() ? page.value(QStringLiteral("startCursor")).toString() : QString();
  };
  QSet<QString> seen;
  for(const auto& tv : connection.value(QStringLiteral("nodes")).toArray()) {
    const QJsonObject o = tv.toObject();
    MrThread t;
    t.id = o.value(QStringLiteral("id")).toString();
    if(t.id.isEmpty() || t.id == QLatin1String("conversation") || seen.contains(t.id)) {
      f.partial = true;
      continue;
    }
    seen.insert(t.id);
    t.resolvable = true;
    const auto resolved = o.value(QStringLiteral("isResolved"));
    t.resolved = resolved.toBool();
    t.canResolve = resolved.isBool() && !t.resolved && o.value(QStringLiteral("viewerCanResolve")).toBool();
    t.canReopen = t.resolved && o.value(QStringLiteral("viewerCanUnresolve")).toBool();
    t.canReply = resolved.isBool() && !t.resolved && o.value(QStringLiteral("viewerCanReply")).toBool();
    t.path = o.value(QStringLiteral("path")).toString();
    t.line = o.value(QStringLiteral("line")).toInt();
    t.outdated = o.value(QStringLiteral("isOutdated")).toBool();
    t.side = o.value(QStringLiteral("diffSide")).toString();
    t.originalLine = o.value(QStringLiteral("originalLine")).toInt();
    if(t.side == o.value(QStringLiteral("startDiffSide")).toString() && (t.side == "LEFT" || t.side == "RIGHT")) {
      const auto begin = o.value(QStringLiteral("startLine")).toInt();
      const auto original = o.value(QStringLiteral("originalStartLine")).toInt();
      if(begin > 0 && begin < t.line) {
        t.startLine = begin;
      }
      if(original > 0 && original < t.originalLine) {
        t.originalStartLine = original;
      }
    }
    if((t.outdated || t.line <= 0) && t.originalLine > 0) {
      // The old number alone is not proof of a position in the current diff.
      t.outdated = true;
      t.line = t.originalLine;
      t.startLine = t.originalStartLine;
    }
    const QJsonArray head = o.value(QStringLiteral("head")).toObject().value(QStringLiteral("nodes")).toArray();
    if(!head.isEmpty()) {
      t.starter = head.first().toObject().value(QStringLiteral("author")).toObject().value(QStringLiteral("login")).toString();
      t.hunk = head.first().toObject().value(QStringLiteral("diffHunk")).toString();
      t.diffHead = head.first().toObject().value(QStringLiteral("originalCommit")).toObject().value(QStringLiteral("oid")).toString();
    }
    const QJsonObject comments = o.value(QStringLiteral("comments")).toObject();
    t.before = before(comments);
    for(const auto& cv : comments.value(QStringLiteral("nodes")).toArray()) {
      t.notes.append(githubNote(cv.toObject()));
    }
    t.noteCount = qMax(static_cast<int>(t.notes.size()), comments.value(QStringLiteral("totalCount")).toInt());
    if(!t.notes.isEmpty()) {
      t.lastStamp = heap::review::threads::stamp(t.notes.last().body);
      f.threads.append(t);
    }
  }
  // The conversation: one stream of general notes.
  MrThread general;
  general.id = QStringLiteral("conversation");
  const QJsonObject conv = pr.value(QStringLiteral("comments")).toObject();
  general.before = before(conv);
  for(const auto& cv : conv.value(QStringLiteral("nodes")).toArray()) {
    general.notes.append(githubNote(cv.toObject()));
  }
  general.noteCount = qMax(static_cast<int>(general.notes.size()), conv.value(QStringLiteral("totalCount")).toInt());
  if(!general.notes.isEmpty()) {
    general.starter = general.notes.first().author;
    f.threads.append(general);
  }
  for(const auto& ev : pr.value(QStringLiteral("timelineItems")).toObject().value(QStringLiteral("nodes")).toArray()) {
    const QJsonObject e = ev.toObject();
    const QString type = e.value(QStringLiteral("__typename")).toString();
    if(type == QLatin1String("ReviewRequestedEvent")) {
      const QString who = e.value(QStringLiteral("requestedReviewer")).toObject().value(QStringLiteral("login")).toString();
      if(!who.isEmpty()) {
        f.events.append({MrEvent::ReviewRequested, who, stamp(e.value(QStringLiteral("createdAt")))});
      }
    } else if(type == QLatin1String("PullRequestReview")) {
      const QString who = e.value(QStringLiteral("author")).toObject().value(QStringLiteral("login")).toString();
      const bool approved = e.value(QStringLiteral("state")).toString() == QLatin1String("APPROVED");
      f.events.append({approved ? MrEvent::Approved : MrEvent::Reviewed, who, stamp(e.value(QStringLiteral("submittedAt")))});
    } else if(type == QLatin1String("PullRequestCommit")) {
      f.events.append(
          {MrEvent::Push, QString(), stamp(e.value(QStringLiteral("commit")).toObject().value(QStringLiteral("committedDate")))});
    }
  }
  f.ok = true;
  return f;
}

MrThreadFacts parseGithubThreads(const QByteArray& raw, bool* ok) {
  return parseGithubObject(QJsonDocument::fromJson(raw).object(), ok);
}

bool mentions(const QString& body, const QString& login) {
  const QString me = bare(login);
  if(me.isEmpty()) {
    return false;
  }
  const QRegularExpression rx(QStringLiteral("(^|[^\\w@])@") + QRegularExpression::escape(me) + QStringLiteral("(?![\\w-])"),
                              QRegularExpression::CaseInsensitiveOption);
  return rx.match(body).hasMatch();
}

ThreadVerdict judgeThread(const MrThread& t, const QString& me, const QString& mrAuthor, const QDateTime& lastMineAt) {
  ThreadVerdict v;
  if(bare(me).isEmpty() || t.notes.isEmpty() || t.resolved) {
    return v;
  }
  int myLast = -1;
  bool mentioned = false;
  for(int i = 0; i < t.notes.size(); ++i) {
    const ThreadNote& n = t.notes.at(i);
    if(same(n.author, me)) {
      myLast = i;
    } else if(mentions(n.body, me)) {
      mentioned = true;
    }
  }
  if(!t.resolvable) {
    // A general note waits only for an answer to an @mention: the first
    // one after my last word anywhere on the request.
    for(int i = myLast + 1; i < t.notes.size(); ++i) {
      const ThreadNote& n = t.notes.at(i);
      if(same(n.author, me) || !mentions(n.body, me) || (lastMineAt.isValid() && n.at.isValid() && n.at <= lastMineAt)) {
        continue;
      }
      v.wait = ThreadWait::OnMe;
      v.reason = QStringLiteral("mention");
      v.since = n.at;
      v.who = n.author;
      v.url = n.url;
      return v;
    }
    return v;
  }
  const ThreadNote& last = t.notes.last();
  if(same(last.author, me)) {
    v.wait = ThreadWait::OnThem;
    v.since = last.at;
    v.url = last.url;
    return v;
  }
  const bool wrote = myLast >= 0 || same(t.starter, me);
  const bool author = same(mrAuthor, me);
  if(!wrote && !author && !mentioned) {
    return v;  // not my conversation
  }
  const ThreadNote& first = t.notes.at(myLast + 1);
  v.wait = ThreadWait::OnMe;
  v.reason = wrote ? QStringLiteral("replied") : mentioned && !author ? QStringLiteral("mention") : QStringLiteral("started");
  v.since = first.at;
  v.who = last.author;
  v.url = first.url;
  return v;
}

ThreadIgnore ignoreMarkOf(const MrThread& t) {
  ThreadIgnore mark;
  if(!t.notes.isEmpty()) {
    mark.noteId = t.notes.last().id;
    mark.at = t.notes.last().at;
  }
  return mark;
}

bool ignoreHolds(const MrThread& t, const ThreadIgnore& mark) {
  if(t.notes.isEmpty()) {
    return true;
  }
  const ThreadNote& last = t.notes.last();
  if(!mark.noteId.isEmpty() && last.id == mark.noteId) {
    return true;
  }
  // Another last word: a new one brings the thread back, the one before a
  // deleted note does not. Without times to compare, it comes back.
  return last.at.isValid() && mark.at.isValid() && last.at <= mark.at;
}

QString threadIgnoreKey(const QString& mrUrl, const QString& threadId) {
  return mrUrl + QLatin1Char('|') + threadId;
}

QJsonObject ignoreToJson(const ThreadIgnore& mark) {
  QJsonObject o;
  o.insert(QStringLiteral("note"), mark.noteId);
  if(mark.at.isValid()) {
    o.insert(QStringLiteral("at"), mark.at.toUTC().toString(Qt::ISODateWithMs));
  }
  return o;
}

ThreadIgnore ignoreFromJson(const QJsonObject& o) {
  ThreadIgnore mark;
  mark.noteId = o.value(QStringLiteral("note")).toString();
  mark.at = QDateTime::fromString(o.value(QStringLiteral("at")).toString(), Qt::ISODateWithMs);
  if(!mark.at.isValid()) {
    mark.at = QDateTime::fromString(o.value(QStringLiteral("at")).toString(), Qt::ISODate);
  }
  return mark;
}

QHash<QString, ThreadIgnore> ignoresOf(const QJsonObject& store, const QString& mrUrl) {
  QHash<QString, ThreadIgnore> out;
  if(mrUrl.isEmpty()) {
    return out;
  }
  const QString prefix = mrUrl + QLatin1Char('|');
  for(auto it = store.constBegin(); it != store.constEnd(); ++it) {
    if(it.key().startsWith(prefix) && it.value().isObject()) {
      out.insert(it.key().mid(prefix.size()), ignoreFromJson(it.value().toObject()));
    }
  }
  return out;
}

MrWaits summarizeWaits(const MrBrief& mr, const MrThreadFacts& facts, const QString& me, const QHash<QString, ThreadIgnore>& ignores) {
  MrWaits w;
  if(!mr.open || bare(me).isEmpty()) {
    return w;
  }
  QDateTime lastMine;
  for(const MrThread& t : facts.threads) {
    for(const ThreadNote& n : t.notes) {
      if(same(n.author, me) && n.at.isValid() && (!lastMine.isValid() || n.at > lastMine)) {
        lastMine = n.at;
      }
    }
  }
  QDateTime lastPush;
  QDateTime askedAt;
  QDateTime gaveAt;  // my approval or review
  for(const MrEvent& e : facts.events) {
    if(!e.at.isValid()) {
      continue;
    }
    if(e.kind == MrEvent::Push && (!lastPush.isValid() || e.at > lastPush)) {
      lastPush = e.at;
    } else if(e.kind == MrEvent::ReviewRequested && same(e.who, me) && (!askedAt.isValid() || e.at > askedAt)) {
      askedAt = e.at;
    } else if((e.kind == MrEvent::Approved || e.kind == MrEvent::Reviewed) && same(e.who, me) && (!gaveAt.isValid() || e.at > gaveAt)) {
      gaveAt = e.at;
    }
  }

  QList<ThreadItem> onMe;
  QList<ThreadItem> onThem;
  for(const MrThread& t : facts.threads) {
    const ThreadVerdict v = judgeThread(t, me, mr.author, lastMine);
    const auto mark = ignores.constFind(t.id);
    if(v.wait != ThreadWait::None && mark != ignores.constEnd() && ignoreHolds(t, *mark)) {
      w.ignored.append({t, v});
    } else if(v.wait == ThreadWait::OnMe) {
      onMe.append({t, v});
    } else if(v.wait == ThreadWait::OnThem) {
      onThem.append({t, v});
    }
  }
  const auto older = [](const ThreadItem& a, const ThreadItem& b) {
    if(a.verdict.since.isValid() != b.verdict.since.isValid()) {
      return a.verdict.since.isValid();
    }
    if(a.verdict.since != b.verdict.since) {
      return a.verdict.since < b.verdict.since;
    }
    return a.thread.id < b.thread.id;
  };
  std::stable_sort(onMe.begin(), onMe.end(), older);
  std::stable_sort(onThem.begin(), onThem.end(), older);
  std::stable_sort(w.ignored.begin(), w.ignored.end(), older);
  w.items = onMe + onThem;
  w.onMe = static_cast<int>(onMe.size());

  // A review asked of me (never of my own request) and not given since the
  // last push — or since it was asked, whichever is later.
  bool asked = false;
  for(const QString& r : mr.reviewers) {
    asked = asked || same(r, me);
  }
  if(asked && !same(mr.author, me)) {
    QDateTime from = lastPush;
    if(askedAt.isValid() && (!from.isValid() || askedAt > from)) {
      from = askedAt;
    }
    QDateTime gave = gaveAt;
    if(!mr.reviewersPending && lastMine.isValid() && (!gave.isValid() || lastMine > gave)) {
      gave = lastMine;
    }
    w.review = !gave.isValid() || (from.isValid() && gave < from);
    w.reviewSince = from.isValid() ? from : mr.createdAt;
  }

  if(w.onMe >= 2) {
    w.reason = QStringLiteral("threads");
    w.since = onMe.first().verdict.since;
    w.who = onMe.first().verdict.who;
    w.url = onMe.first().verdict.url;
  } else if(w.onMe == 1) {
    w.reason = onMe.first().verdict.reason;
    w.since = onMe.first().verdict.since;
    w.who = onMe.first().verdict.who;
    w.url = onMe.first().verdict.url;
  } else if(w.review) {
    w.reason = QStringLiteral("review");
    w.since = w.reviewSince;
    w.url = mr.url;
  }
  // The row waits as long as its oldest reason has.
  if(w.review && w.reviewSince.isValid() && (!w.since.isValid() || w.reviewSince < w.since)) {
    w.since = w.reviewSince;
  }
  if(w.url.isEmpty()) {
    w.url = mr.url;
  }
  return w;
}

bool waitsLonger(const MrWaits& a, const QString& aUrl, const MrWaits& b, const QString& bUrl) {
  if(a.since.isValid() != b.since.isValid()) {
    return a.since.isValid();
  }
  if(a.since != b.since) {
    return a.since < b.since;
  }
  return aUrl < bUrl;
}

QString threadStamp(const QDateTime& updatedAt, int noteCount) {
  const QString when = updatedAt.isValid() ? updatedAt.toUTC().toString(Qt::ISODateWithMs) : QStringLiteral("-");
  return when + QLatin1Char('|') + QString::number(noteCount);
}

// ---- MrThreadWatch ----

MrThreadWatch::MrThreadWatch(ForgeApi* api, QObject* parent) : QObject(parent), m_api(api) {
}

void MrThreadWatch::clear() {
  if(m_entries.isEmpty()) {
    return;
  }
  m_entries.clear();
  emit changed();
}

void MrThreadWatch::invalidate(const QString& url) {
  auto it = m_entries.find(url);
  if(it != m_entries.end()) {
    it->generation = ++m_generation;
    it->reading = false;
    it->readStamp.clear();
  }
}

void MrThreadWatch::setFactsForTests(const QString& url, const MrThreadFacts& facts, const QString& stamp) {
  Entry& e = m_entries[url];
  e.facts = facts;
  e.readStamp = stamp;
  e.wantStamp = stamp;
  emit changed();
}

void MrThreadWatch::sync(const QList<WatchedMr>& mrs) {
  QSet<QString> keep;
  QList<const WatchedMr*> due;
  for(const WatchedMr& mr : mrs) {
    if(!mr.open || mr.url.isEmpty()) {
      continue;  // closed or merged: forgotten, never read
    }
    keep.insert(mr.url);
    // Read only on a forge I know who I am on.
    if(bare(mr.me).isEmpty() || !mr.auth.valid() || mr.number <= 0 || !mr.project.contains(QLatin1Char('/'))) {
      continue;
    }
    Entry& e = m_entries[mr.url];
    e.wantStamp = mr.stamp;
    if(!e.reading && threadsNeedRead(e.readStamp, mr.stamp)) {
      due.append(&mr);
    }
  }
  bool dropped = false;
  for(auto it = m_entries.begin(); it != m_entries.end();) {
    if(!keep.contains(it.key())) {
      it = m_entries.erase(it);
      dropped = true;
    } else {
      ++it;
    }
  }
  if(dropped) {
    emit changed();
  }
  int budget = kReadsPerSync;
  for(const WatchedMr* mr : std::as_const(due)) {
    if(budget-- <= 0) {
      break;
    }
    read(*mr);
  }
}

// Pages are read only for a changed PR or an explicit refresh. An interrupted
// walk keeps the confirmed prefix, never joins threads across users or pushes,
// and never treats a partial result as a reason to poll again on its own.
struct MrThreadWatch::GithubWalk {
  WatchedMr request;
  quint64 generation = 0;
  MrThreadFacts facts;
  QString after;
  QSet<QString> cursors;
  QSet<QString> ids;
  QJsonArray identity;
  qsizetype bytes = 0;
  static constexpr qsizetype maxBytes = qsizetype{16} * 1024 * 1024;
  static constexpr int maxPages = 10;

  // Opening the same PR twice in one minute can exhaust the local page
  // budget. Keep the extra rows from this exact snapshot in that case only.
  void retainTail(const Entry& previous) {
    if(!previous.facts.ok || identity.isEmpty() || previous.snapshot != identity || previous.facts.threads.size() <= facts.threads.size()) {
      return;
    }
    const auto& old = previous.facts.threads;
    const bool general = !facts.threads.isEmpty() && facts.threads.last().id == QLatin1String("conversation");
    const auto count = facts.threads.size() - (general ? 1 : 0);
    for(qsizetype i = 0; i < count; ++i) {
      const auto& prior = old.at(i);
      const auto& current = facts.threads.at(i);
      if(prior.id != current.id || prior.lastStamp != current.lastStamp || prior.noteCount != current.noteCount ||
         prior.resolved != current.resolved || prior.canResolve != current.canResolve || prior.canReply != current.canReply ||
         prior.canReopen != current.canReopen || prior.notes.isEmpty() || current.notes.isEmpty() ||
         prior.notes.last().id != current.notes.last().id) {
        return;
      }
    }
    const auto generalThread = general ? facts.threads.takeLast() : MrThread{};
    for(qsizetype i = count; i < old.size(); ++i) {
      if(old.at(i).id != QLatin1String("conversation")) {
        facts.threads.append(old.at(i));
      }
    }
    if(general) {
      facts.threads.append(generalThread);
    }
  }

  bool append(const QByteArray& response) {
    if(response.size() > maxBytes - bytes) {
      return false;
    }
    bytes += response.size();
    const auto root = QJsonDocument::fromJson(response).object();
    const auto data = root.value("data").toObject();
    const auto project = data.value("repository").toObject();
    const auto pr = project.value("pullRequest").toObject();
    const auto connection = pr.value("reviewThreads").toObject();
    const auto rows = connection.value("nodes").toArray();
    const auto page = connection.value("pageInfo").toObject();
    const auto total = connection.value("totalCount").toInt(-1);
    const auto viewer = data.value("viewer").toObject();
    const auto repo = project.value("nameWithOwner").toString();
    const auto number = pr.value("number").toInt();
    if((!repo.isEmpty() && repo.compare(request.project, Qt::CaseInsensitive) != 0) || (number && number != request.number) ||
       !connection.value("nodes").isArray() || rows.size() > 100) {
      return false;
    }
    auto incoming = parseGithubObject(root, nullptr);
    if(!incoming.ok || !same(incoming.viewer, request.me)) {
      return false;
    }
    const bool first = after.isEmpty();
    if(first) {
      facts = incoming;
      if(!facts.partial) {
        return false;
      }
    }

    // The full address and a stable snapshot are required before continuing.
    // A server that omits cursor metadata can still show the first page.
    if(number != request.number || repo.isEmpty() || incoming.head.isEmpty() || incoming.viewer.isEmpty() ||
       viewer.value("id").toString().isEmpty() || pr.value("id").toString().isEmpty() || pr.value("updatedAt").toString().isEmpty() ||
       total < 0 || !page.value("hasNextPage").isBool() || rows.isEmpty()) {
      return false;
    }
    const QJsonArray snapshot{viewer.value("id"), incoming.viewer, pr.value("id"), incoming.head, pr.value("updatedAt"), total};
    if(first) {
      identity = snapshot;
    }
    if(snapshot != identity) {
      return false;
    }
    QSet<QString> extra;
    for(const auto& item : rows) {
      const auto id = item.toObject().value("id").toString();
      if(id.isEmpty() || id == QLatin1String("conversation") || ids.contains(id) || extra.contains(id)) {
        return false;
      }
      extra.insert(id);
    }
    const auto count = ids.size() + extra.size();
    const bool more = page.value("hasNextPage").toBool();
    if(count > total || (more && count >= total)) {
      return false;
    }
    if(!first) {
      // The general conversation and timeline belong only to page one.
      if(incoming.threads.size() != rows.size() || pr.contains("comments") || pr.contains("timelineItems")) {
        return false;
      }
      const bool general = !facts.threads.isEmpty() && facts.threads.last().id == QLatin1String("conversation");
      const auto generalThread = general ? facts.threads.takeLast() : MrThread{};
      facts.threads.append(incoming.threads);
      if(general) {
        facts.threads.append(generalThread);
      }
    }
    ids.unite(extra);
    facts.partial = more || count < total;
    if(!more || cursors.size() + 1 >= maxPages || bytes >= maxBytes) {
      return false;
    }
    after = page.value("endCursor").toString();
    const auto limit = data.value("rateLimit").toObject();
    const auto remaining = limit.value("remaining").toInt(-1);
    const auto cost = limit.value("cost").toInt(-1);
    if(after.isEmpty() || after.size() > 2048 || cursors.contains(after) || remaining < 100 || cost < 0 || cost > remaining / 2) {
      return false;
    }
    cursors.insert(after);
    return true;
  }
};

void MrThreadWatch::githubPage(const std::shared_ptr<GithubWalk>& walk) {
  const auto& mr = walk->request;
  const QString owner = mr.project.section(QLatin1Char('/'), 0, 0);
  const QString repo = mr.project.section(QLatin1Char('/'), 1, 1);
  const QPointer<MrThreadWatch> self(this);
  m_api->graphql(mr.auth.withFeature(heap::net::features::mrThreads()),
                 githubThreadsQuery(owner, repo, mr.number, walk->after),
                 [self, walk](const ForgeApi::Reply& reply) {
                   if(!self) {
                     return;
                   }
                   const auto& request = walk->request;
                   auto it = self->m_entries.find(request.url);
                   if(it == self->m_entries.end() || it->generation != walk->generation) {
                     return;
                   }
                   if(it->wantStamp != request.stamp) {
                     it->reading = false;
                     return;
                   }
                   if(reply.ok() && walk->append(reply.body)) {
                     // Share a rolling budget across all PRs in this watch, on top of
                     // ForgeApi's existing host throttling and per-request backoff.
                     using namespace std::chrono;
                     const auto now = duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
                     auto& times = self->m_extraReadTimes;
                     while(!times.isEmpty() && now - times.first() >= 60'000) {
                       times.removeFirst();
                     }
                     if(times.size() < GithubWalk::maxPages - 1) {
                       times.append(now);
                       self->githubPage(walk);
                       return;
                     }
                     walk->retainTail(*it);
                   }
                   if(walk->facts.ok) {
                     it->snapshot = walk->identity;
                   }
                   self->finish(
                       request.url, request.stamp, walk->generation, walk->facts, discussionReadStatus(reply, walk->facts.ok), reply.held);
                 });
}

void MrThreadWatch::read(const WatchedMr& mr) {
  if(m_api == nullptr) {
    return;
  }
  m_entries[mr.url].reading = true;
  const auto generation = ++m_generation;
  m_entries[mr.url].generation = generation;
  ++m_reads;
  QPointer<MrThreadWatch> self(this);
  const QString url = mr.url;
  const QString stamp = mr.stamp;
  if(mr.auth.glab) {
    // Concatenated, not .arg()-chained: the encoded path holds "%2F", which a
    // second .arg() would take for its own placeholder.
    const QString path = QStringLiteral("/projects/") + QString::fromUtf8(QUrl::toPercentEncoding(mr.project)) +
                         QStringLiteral("/merge_requests/") + QString::number(mr.number) + QStringLiteral("/discussions?per_page=100");
    m_api->getAllPages(
        mr.auth.withFeature(heap::net::features::mrThreads()),
        path,
        [self, url, stamp, generation](const ForgeApi::Reply& last, const QByteArray& pages) {
          if(!self) {
            return;
          }
          bool ok = false;
          auto f = !pages.isEmpty() ? parseGitlabDiscussions(pages, url, &ok) : MrThreadFacts{};
          f.partial = ok && (f.partial || !last.ok() || !last.nextPage.isEmpty() || !nextLinkUrl(last.link).isEmpty());
          self->finish(url, stamp, generation, f, discussionReadStatus(last, ok), last.held);
        },
        10);
    return;
  }
  auto walk = std::make_shared<GithubWalk>();
  walk->request = mr;
  walk->generation = generation;
  githubPage(walk);
}

void MrThreadWatch::finish(
    const QString& url, const QString& stamp, quint64 generation, const MrThreadFacts& facts, int status, bool held) {
  auto it = m_entries.find(url);
  if(it == m_entries.end() || it->generation != generation) {
    return;  // closed or gone meanwhile
  }
  it->reading = false;
  if(facts.ok) {
    it->facts = facts;
    it->readStamp = stamp;
    emit changed();
    return;
  }
  // The server failing (or held by the gate's back-off): asked again only
  // when the gate lets it. Anything else (no access, not found, an answer
  // that is not threads) is not asked again until the request moves.
  if(held || ForgeApi::isFailure(status)) {
    return;
  }
  it->readStamp = stamp;
  if(it->facts.ok) {
    it->facts = MrThreadFacts{};
    emit changed();
  }
}

}  // namespace heap::git
