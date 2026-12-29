#pragma once

#include <QDateTime>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVector>

#include <cstdint>
#include <optional>

// When CI of my merge / pull request is news (dogfood 2026-10-20, item 1).
// Read only from what the app already fetched — a tracker pull's CI and the
// git watcher's PR facts; nothing here asks a forge anything. Pure: `now` is
// an argument, the store is a plain map AppController keeps in ci-seen.json.
namespace heap::ci {

// One word for a run's state from either source: "success", "failed",
// "running", "canceled" or "" (unknown). The git watcher says "passing",
// "failing", "pending".
inline QString normalState(const QString& s) {
  if(s == QLatin1String("success") || s == QLatin1String("passing")) {
    return QStringLiteral("success");
  }
  if(s == QLatin1String("failed") || s == QLatin1String("failing")) {
    return QStringLiteral("failed");
  }
  if(s == QLatin1String("running") || s == QLatin1String("pending")) {
    return QStringLiteral("running");
  }
  if(s == QLatin1String("canceled")) {
    return QStringLiteral("canceled");
  }
  return {};
}

// The same merge request from a tracker pull and from the git watcher.
inline QString keyOf(const QString& url) {
  QString k = url.trimmed().toLower();
  while(k.endsWith(QLatin1Char('/'))) {
    k.chop(1);
  }
  return k;
}

// What was last seen of one merge request's CI: the run (its head commit),
// the state, and when it was seen (for pruning).
struct Seen {
  QString run;
  QString state;
  QDateTime at;
  QString attempt = {};
  QDateTime finishedAt = {};
  QJsonArray history = {};
};

inline constexpr int kHistoryLimit = 6;

// What a source sees now.
struct Observation {
  QString key;           // keyOf(the merge request's URL)
  QString run;           // head commit; "" when the source cannot say
  QString state;         // normalState()
  QDateTime finishedAt;  // when the run last changed, if known
  QString title;         // "!7 cache the build"
  QString taskId;        // the card a click opens ("" = none)
  QString attempt = {};  // the tracker knows the pipeline/check ids; Git may know only the head
  QDateTime observedAt = {};  // Git can re-emit cached PR facts when only a local branch changed
};

enum class News : std::uint8_t { None, Failed, Passed };

// A run that finished longer ago than this is not news any more: the app was
// closed for the weekend, say.
inline constexpr qint64 kStaleSecs = 12LL * 3600;
// Records of merge requests not seen for this long are dropped.
inline constexpr qint64 kForgetSecs = 30LL * 24 * 3600;

inline bool obsolete(const Seen& previous, const Observation& next) {
  if(next.observedAt.isValid() && previous.at.isValid() && next.observedAt < previous.at) {
    return true;
  }
  return next.finishedAt.isValid() && previous.finishedAt.isValid() && next.finishedAt < previous.finishedAt;
}

// Whether a run's change is news. Never from nothing (the first time a merge
// request is seen, after an install or an upgrade), never for the same state
// of the same run twice (a restart, two sources), never for a run still
// going or cancelled. A run is new when its head commit moved.
inline News newsOf(const std::optional<Seen>& before, const Observation& now, const QDateTime& clock) {
  if(!before.has_value() || now.state.isEmpty() || obsolete(*before, now)) {
    return News::None;
  }
  if(now.state != QLatin1String("failed") && now.state != QLatin1String("success")) {
    return News::None;
  }
  if(now.finishedAt.isValid() && clock.isValid() && now.finishedAt.secsTo(clock) > kStaleSecs) {
    return News::None;
  }
  const bool sameRun = before->run.isEmpty() || now.run.isEmpty() || before->run == now.run;
  const bool sameAttempt = before->attempt.isEmpty() || now.attempt.isEmpty() || before->attempt == now.attempt;
  if(sameRun && sameAttempt && before->state == now.state) {
    return News::None;
  }
  return now.state == QLatin1String("failed") ? News::Failed : News::Passed;
}

// What the store keeps after `now` is seen: an unknown state leaves the
// record as it was (an error reading CI is not "no CI").
inline std::optional<Seen> nextSeen(const std::optional<Seen>& before, const Observation& now, const QDateTime& clock) {
  if(now.state.isEmpty() || (before && obsolete(*before, now))) {
    return before;
  }
  const bool sameHead = before && (now.run.isEmpty() || now.run == before->run);
  QJsonArray history = before ? before->history : QJsonArray{};
  if(before && !before->state.isEmpty() &&
     (before->state != now.state || (!before->run.isEmpty() && !sameHead) ||
      (!before->attempt.isEmpty() && !now.attempt.isEmpty() && now.attempt != before->attempt))) {
    // Keep only the identity and outcome. Never persist output or log text.
    const auto pipeline = before->attempt.contains(QChar('/')) ? before->attempt.section(QChar('/'), 0, 0) : QString();
    history.prepend(QJsonObject{{QStringLiteral("run"), before->run},
                                {QStringLiteral("state"), before->state},
                                {QStringLiteral("pipeline"), pipeline},
                                {QStringLiteral("at"), before->at.toUTC().toString(Qt::ISODateWithMs)}});
    while(history.size() > kHistoryLimit) {
      history.removeLast();
    }
  }
  // Git can learn the outcome of a retry before its attempt id arrives
  // through the tracker. Do not attribute that outcome to the old attempt,
  // or receiving its id later would ring a second time.
  const bool sameState = sameHead && before->state == now.state;
  return Seen{sameHead ? before->run : now.run,
              now.state,
              now.observedAt.isValid() ? now.observedAt : clock,
              sameState && now.attempt.isEmpty() ? before->attempt : now.attempt,
              sameHead && !now.finishedAt.isValid() ? before->finishedAt : now.finishedAt,
              history};
}

// One notification of a batch.
struct Message {
  bool failed = false;  // any failed in it: the louder kind ("ci", else "ciPassed")
  int failedCount = 0;
  int passedCount = 0;
  QStringList lines;  // "!7 cache the build"
  QString subject;    // single request's address; a batch opens the inbox
};

// The notifications of one batch: failed ones together, passed ones
// together. `summary` (the first batch after launch: runs that finished while
// the app was closed) folds everything into one.
inline QVector<Message> compose(const QVector<std::pair<Observation, News>>& news, bool summary) {
  Message failed;
  failed.failed = true;
  Message passed;
  for(const auto& [o, n] : news) {
    if(n == News::Failed) {
      ++failed.failedCount;
      failed.lines.append(o.title);
      failed.subject = failed.failedCount == 1 ? o.key : QString();
    } else if(n == News::Passed) {
      ++passed.passedCount;
      passed.lines.append(o.title);
      passed.subject = passed.passedCount == 1 ? o.key : QString();
    }
  }
  QVector<Message> out;
  if(summary && failed.failedCount > 0 && passed.passedCount > 0) {
    failed.subject.clear();
    failed.passedCount = passed.passedCount;
    failed.lines.append(passed.lines);
    out.append(failed);
    return out;
  }
  if(failed.failedCount > 0) {
    out.append(failed);
  }
  if(passed.passedCount > 0) {
    out.append(passed);
  }
  return out;
}

// ci-seen.json: {key: {run, state, at}}, the stale ones left out.
inline QHash<QString, Seen> seenFromJson(const QJsonObject& o, const QDateTime& clock) {
  QHash<QString, Seen> out;
  for(auto it = o.constBegin(); it != o.constEnd(); ++it) {
    const QJsonObject r = it.value().toObject();
    Seen s{r.value(QStringLiteral("run")).toString(),
           r.value(QStringLiteral("state")).toString(),
           QDateTime::fromString(r.value(QStringLiteral("at")).toString(), Qt::ISODate),
           r.value(QStringLiteral("attempt")).toString(),
           QDateTime::fromString(r.value(QStringLiteral("finishedAt")).toString(), Qt::ISODateWithMs)};
    if(s.at.isValid() && s.at.secsTo(clock) > kForgetSecs) {
      continue;
    }
    for(const auto& item : r.value(QStringLiteral("history")).toArray()) {
      if(s.history.size() >= kHistoryLimit) {
        break;
      }
      const auto step = item.toObject();
      const auto at = QDateTime::fromString(step.value(QStringLiteral("at")).toString(), Qt::ISODateWithMs);
      if(at.isValid() && at.secsTo(clock) <= kForgetSecs && !normalState(step.value(QStringLiteral("state")).toString()).isEmpty()) {
        s.history.append(step);
      }
    }
    out.insert(it.key(), s);
  }
  return out;
}

inline QJsonObject seenToJson(const QHash<QString, Seen>& seen) {
  QJsonObject o;
  for(auto it = seen.constBegin(); it != seen.constEnd(); ++it) {
    o.insert(it.key(),
             QJsonObject{{QStringLiteral("run"), it->run},
                         {QStringLiteral("state"), it->state},
                         {QStringLiteral("at"), it->at.toString(Qt::ISODateWithMs)},
                         {QStringLiteral("attempt"), it->attempt},
                         {QStringLiteral("history"), it->history},
                         {QStringLiteral("finishedAt"), it->finishedAt.toString(Qt::ISODateWithMs)}});
  }
  return o;
}

}  // namespace heap::ci
