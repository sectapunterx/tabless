#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QString>
#include <QStringList>
#include <QStringTokenizer>
#include <QVariantList>
#include <QVariantMap>

// CI of my merge and pull requests (APP-318): the last pipeline or
// checks of the branch, the jobs that failed, the tail of a failed job's log.
// Pure functions of what GitLab and GitHub answer, so they are tested on
// recorded answers without a network.
namespace heap::ci {

// One word for a pipeline, whoever ran it: "success", "failed", "running",
// "canceled" or "" (none, or nothing we can tell).
inline QString gitlabState(const QString& status) {
  const QString s = status.toLower();
  if(s == QLatin1String("success")) {
    return QStringLiteral("success");
  }
  if(s == QLatin1String("failed")) {
    return QStringLiteral("failed");
  }
  if(s == QLatin1String("running") || s == QLatin1String("pending") || s == QLatin1String("created") || s == QLatin1String("preparing") ||
     s == QLatin1String("waiting_for_resource") || s == QLatin1String("scheduled")) {
    return QStringLiteral("running");
  }
  if(s == QLatin1String("canceled") || s == QLatin1String("canceling")) {
    return QStringLiteral("canceled");
  }
  return {};  // skipped, manual, none
}

struct Pipeline {
  QString state;  // see gitlabState
  QString url;
  QString id;
  QString at;   // ISO, as the tracker says it
  QString sha;  // the head commit it ran on
  // The request's head commit the result speaks for: the request's own sha
  // for its head pipeline (a merged-results run has a commit of its own),
  // the run's commit for the branch's last pipeline, which may be older.
  QString head;
};

// A single GitLab merge request's head pipeline.
inline Pipeline gitlabPipeline(const QJsonObject& mr) {
  QJsonObject p = mr.value(QStringLiteral("head_pipeline")).toObject();
  const bool ofHead = !p.isEmpty();
  if(p.isEmpty()) {
    p = mr.value(QStringLiteral("pipeline")).toObject();
  }
  Pipeline out;
  out.state = gitlabState(p.value(QStringLiteral("status")).toString());
  out.url = p.value(QStringLiteral("web_url")).toString();
  const QJsonValue id = p.value(QStringLiteral("id"));
  out.id = id.isDouble() ? QString::number(static_cast<qlonglong>(id.toDouble())) : id.toString();
  out.at = p.value(QStringLiteral("updated_at")).toString();
  out.sha = p.value(QStringLiteral("sha")).toString();
  if(out.sha.isEmpty()) {
    out.sha = mr.value(QStringLiteral("sha")).toString();
  }
  if(!out.state.isEmpty()) {
    out.head = ofHead ? mr.value(QStringLiteral("sha")).toString() : p.value(QStringLiteral("sha")).toString();
  }
  return out;
}

// GitHub: the check runs of the head commit, and the combined status of the
// CI that posts statuses instead ("success" | "failure" | "pending" | "").
// A failure anywhere is a failure; something still going is running; all
// done and none failed is a success.
inline QString githubState(const QJsonArray& checkRuns, const QString& combined) {
  bool running = false;
  bool canceled = false;
  bool passed = false;
  bool any = false;
  for(const auto& v : checkRuns) {
    const QJsonObject r = v.toObject();
    any = true;
    const QString status = r.value(QStringLiteral("status")).toString();
    const QString conclusion = r.value(QStringLiteral("conclusion")).toString();
    if(status != QLatin1String("completed")) {
      running = true;
      continue;
    }
    if(conclusion == QLatin1String("cancelled") || conclusion == QLatin1String("stale")) {
      canceled = true;
    }
    if(conclusion == QLatin1String("success")) {
      passed = true;
    }
    if(conclusion == QLatin1String("failure") || conclusion == QLatin1String("timed_out") ||
       conclusion == QLatin1String("action_required") || conclusion == QLatin1String("startup_failure")) {
      return QStringLiteral("failed");
    }
  }
  if(combined == QLatin1String("failure") || combined == QLatin1String("error")) {
    return QStringLiteral("failed");
  }
  if(running || combined == QLatin1String("pending")) {
    return any || combined == QLatin1String("pending") ? QStringLiteral("running") : QString();
  }
  if(canceled) {
    return QStringLiteral("canceled");
  }
  if(passed || combined == QLatin1String("success")) {
    return QStringLiteral("success");
  }
  return {};
}

// Check IDs identify attempts, even when the head commit, name and outcome
// all stay the same. The API can change the order between two pages/reads.
inline QString githubAttempt(const QJsonArray& runs) {
  QStringList ids;
  for(const auto& item : runs) {
    const auto id = item.toObject().value(QStringLiteral("id"));
    if(id.isDouble() || id.isString()) {
      ids.append(id.toVariant().toString());
    }
  }
  ids.sort();
  return ids.join(QChar(','));
}

// Each tick has one slot. Odd slots belong to a watched request, the
// remaining slots alternate between active and idle MRs. When nothing is
// running keep the original idle budget (one request in four).
inline int reviewSlot(const QStringList& urls, const QList<bool>& running, const QString& watched, quint64 turn) {
  if(urls.isEmpty() || urls.size() != running.size()) {
    return -1;
  }
  const int priority = watched.isEmpty() ? -1 : static_cast<int>(urls.indexOf(watched));
  if(priority >= 0 && turn % 2 == 1) {
    return priority;
  }
  const bool active = turn % 4 != 0;
  for(int i = 0; i < urls.size(); ++i) {
    if(i != priority && running.at(i) == active) {
      return i;
    }
  }
  if(priority >= 0 || !active) {
    for(int i = 0; i < urls.size(); ++i) {
      if(i != priority) {
        return i;
      }
    }
    return priority;
  }
  return -1;
}

inline QString jobEnvironment(const QJsonObject& j) {
  return j.value(QStringLiteral("environment")).toObject().value(QStringLiteral("name")).toString();
}

// The failed jobs of a GitLab pipeline: [{id, name, stage, seconds, url,
// hasLog: true}].
inline QVariantList gitlabFailedJobs(const QJsonArray& jobs) {
  QVariantList out;
  for(const auto& v : jobs) {
    const QJsonObject j = v.toObject();
    if(j.value(QStringLiteral("status")).toString() != QLatin1String("failed")) {
      continue;
    }
    out.append(QVariantMap{{QStringLiteral("id"), j.value(QStringLiteral("id")).toVariant().toString()},
                           {QStringLiteral("name"), j.value(QStringLiteral("name")).toString()},
                           {QStringLiteral("stage"), j.value(QStringLiteral("stage")).toString()},
                           {QStringLiteral("environment"), jobEnvironment(j)},
                           {QStringLiteral("seconds"), qRound(j.value(QStringLiteral("duration")).toDouble())},
                           {QStringLiteral("url"), j.value(QStringLiteral("web_url")).toString()},
                           {QStringLiteral("hasLog"), true}});
  }
  return out;
}

// The failed check runs of a GitHub commit: [{id, name, stage (the app),
// seconds, url, summary, hasLog}]. Only a GitHub Actions run has a log
// Tabless can read; another CI's check is its name and its link.
inline QVariantList githubFailedChecks(const QJsonArray& runs) {
  QVariantList out;
  for(const auto& v : runs) {
    const QJsonObject r = v.toObject();
    const QString conclusion = r.value(QStringLiteral("conclusion")).toString();
    if(conclusion != QLatin1String("failure") && conclusion != QLatin1String("timed_out") &&
       conclusion != QLatin1String("action_required") && conclusion != QLatin1String("startup_failure")) {
      continue;
    }
    const QString app = r.value(QStringLiteral("app")).toObject().value(QStringLiteral("slug")).toString();
    const QDateTime from = QDateTime::fromString(r.value(QStringLiteral("started_at")).toString(), Qt::ISODate);
    const QDateTime to = QDateTime::fromString(r.value(QStringLiteral("completed_at")).toString(), Qt::ISODate);
    out.append(QVariantMap{
        {QStringLiteral("id"), r.value(QStringLiteral("id")).toVariant().toString()},
        {QStringLiteral("name"), r.value(QStringLiteral("name")).toString()},
        {QStringLiteral("stage"), app},
        {QStringLiteral("seconds"), from.isValid() && to.isValid() ? static_cast<int>(from.secsTo(to)) : 0},
        {QStringLiteral("url"), r.value(QStringLiteral("html_url")).toString()},
        {QStringLiteral("summary"), r.value(QStringLiteral("output")).toObject().value(QStringLiteral("summary")).toString().left(2000)},
        {QStringLiteral("hasLog"), app == QLatin1String("github-actions")},
        {QStringLiteral("retryable"),
         app == QLatin1String("github-actions") && (conclusion == QLatin1String("failure") || conclusion == QLatin1String("timed_out"))}});
  }
  return out;
}

// How far a pipeline got (dogfood 2026-10-22: "CI идёт 4/7", "упал · 2 из
// 9"): {total, done, failed}. Manual and skipped GitLab jobs are not part of
// the run.
inline QVariantMap gitlabJobCounts(const QJsonArray& jobs) {
  int total = 0;
  int done = 0;
  int failed = 0;
  int passed = 0;
  for(const auto& v : jobs) {
    const QString s = v.toObject().value(QStringLiteral("status")).toString();
    if(s == QLatin1String("manual") || s == QLatin1String("skipped")) {
      continue;
    }
    ++total;
    if(s == QLatin1String("success") || s == QLatin1String("failed") || s == QLatin1String("canceled")) {
      ++done;
    }
    if(s == QLatin1String("failed")) {
      ++failed;
    }
    if(s == QLatin1String("success")) {
      ++passed;
    }
  }
  return {{QStringLiteral("total"), total},
          {QStringLiteral("done"), done},
          {QStringLiteral("failed"), failed},
          {QStringLiteral("passed"), passed}};
}

inline QVariantMap githubCheckCounts(const QJsonArray& runs) {
  int total = 0;
  int done = 0;
  int failed = 0;
  int passed = 0;
  for(const auto& v : runs) {
    const QJsonObject r = v.toObject();
    ++total;
    if(r.value(QStringLiteral("status")).toString() != QLatin1String("completed")) {
      continue;
    }
    ++done;
    const QString c = r.value(QStringLiteral("conclusion")).toString();
    if(c == QLatin1String("success")) {
      ++passed;
    }
    if(c == QLatin1String("failure") || c == QLatin1String("timed_out") || c == QLatin1String("action_required") ||
       c == QLatin1String("startup_failure")) {
      ++failed;
    }
  }
  return {{QStringLiteral("total"), total},
          {QStringLiteral("done"), done},
          {QStringLiteral("failed"), failed},
          {QStringLiteral("passed"), passed},
          {QStringLiteral("attempt"), githubAttempt(runs)}};
}

inline constexpr int kLogTailLines = 300;
inline constexpr qsizetype kLogMaxBytes = 5 * 1024 * 1024;

// Keep both ends while the log arrives. An early compiler error can be
// several megabytes away from the runner's cleanup and final exit code.
class LogWindow {
 public:
  void append(QByteArray data) {
    constexpr auto initial = kLogMaxBytes * 2 / 5;
    constexpr auto end = kLogMaxBytes - initial;
    if(head.size() < initial) {
      const auto n = qMin(data.size(), initial - head.size());
      head.append(data.constData(), n);
      data.remove(0, n);
    }
    if(data.isEmpty()) {
      return;
    }
    if(data.size() > end) {
      data = data.right(end);
      omitted = true;
    }
    tail.append(data);
    if(tail.size() > end) {
      tail.remove(0, tail.size() - end);
      omitted = true;
    }
  }

  QByteArray bytes() const {
    if(!omitted) {
      return head + tail;
    }
    const auto left = head.lastIndexOf('\n');
    const auto right = tail.indexOf('\n');
    const auto marker = QByteArrayLiteral("\n\xE2\x80\xA6\n");
    return (left > 0 ? head.left(left) : head) + marker + (right >= 0 ? tail.mid(right + 1) : tail);
  }

 private:
  QByteArray head;
  QByteArray tail;
  bool omitted = false;
};

inline bool isErrorLine(const QString& line) {
  static const QRegularExpression kErr(QStringLiteral(R"(\b(error|failed|failure|fatal|panic|assertionerror|exception)\b|##\[error\])"),
                                       QRegularExpression::CaseInsensitiveOption);
  static const QRegularExpression kNone(
      QStringLiteral(R"(\b0\s+(?:tests?\s+)?(?:failed|errors?|failures?)\b|\b(?:failed|errors?|failures?)\s*:\s*0\b)"),
      QRegularExpression::CaseInsensitiveOption);
  if(!kErr.match(line).hasMatch()) {
    return false;
  }
  if(!kNone.match(line).hasMatch()) {
    return true;
  }
  auto rest = line;
  rest.remove(kNone);
  return kErr.match(rest).hasMatch();
}

// Drop ANSI control sequences and section markers. Keep the end and, when
// the first diagnostic would scroll out, include a short excerpt around it.
inline QString logTail(const QByteArray& raw, int lines = kLogTailLines) {
  if(lines < 1) {
    return {};
  }
  static const QRegularExpression kAnsi(QStringLiteral(R"(\x1B\[[0-9;?]*[ -/]*[@-~]|\x1B\][^\x07]*\x07)"));
  static const QRegularExpression kSection(QStringLiteral(R"(section_(?:start|end):\d+:[A-Za-z0-9_.-]+(?:\[[^\]]*\])?\r?)"));
  QString text = QString::fromUtf8(raw);
  text.remove(kAnsi);
  text.remove(kSection);
  text.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
  QStringList tail;
  QStringList first;
  int distance = 0;
  int blanks = 0;
  const auto append = [&](const QString& line) {
    if(first.isEmpty() && lines >= 16 && isErrorLine(line)) {
      first = tail.mid(tail.size() > 2 ? tail.size() - 2 : 0);
      first.append(line);
      distance = 1;
    } else if(!first.isEmpty()) {
      if(distance < 10) {
        first.append(line);
      }
      ++distance;
    }
    if(tail.size() == lines) {
      tail.removeFirst();
    }
    tail.append(line);
  };
  for(auto view : QStringView(text).tokenize(QChar('\n'))) {
    const auto cr = view.lastIndexOf(QChar('\r'));
    if(cr >= 0) {
      view = view.mid(cr + 1);
    }
    if(view.trimmed().isEmpty()) {
      if(blanks < lines) {
        ++blanks;
      }
      continue;
    }
    for(int i = 0; i < blanks; ++i) {
      append({});
    }
    blanks = 0;
    append(view.size() > 8192 ? view.left(8192).toString() + QChar(0x2026) : view.toString());
  }
  if(distance > lines) {
    first.append(QStringLiteral("…"));
    first.append(tail.mid(first.size()));
    return first.join(QChar('\n'));
  }
  return tail.join(QChar('\n'));
}

// Whether a pipeline's change is news: it was fine or still going, now it
// failed. Not from nothing (a first sync), not failed again.
inline bool turnedRed(const QString& before, const QString& after) {
  return after == QLatin1String("failed") &&
         (before == QLatin1String("success") || before == QLatin1String("running") || before == QLatin1String("canceled"));
}

}  // namespace heap::ci
