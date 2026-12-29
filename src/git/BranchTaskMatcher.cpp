#include "BranchTaskMatcher.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QSet>
#include <QTextStream>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>
#include <utility>

namespace heap::git {

BranchTaskMatcher::BranchTaskMatcher(QStringList prefixes) :
    m_prefixes(std::move(prefixes)), m_loneDigitsRx(QStringLiteral("(?:^|[-/_])(\\d{3,7})(?:[-/_]|$)")) {
  rebuildRegexes();
}

void BranchTaskMatcher::setPrefixes(QStringList prefixes) {
  m_prefixes = std::move(prefixes);
  rebuildRegexes();
}

void BranchTaskMatcher::rebuildRegexes() {
  m_prefixRx.clear();
  m_textRx.clear();
  // "A tracker key that is not one of mine." Deliberately case-SENSITIVE:
  // by convention a key is written in capitals in a branch name
  // (`feature/PROJ-123`), while a descriptive segment that happens to end in
  // digits is not (`fix/harq-retx-2398`). That is the only signal available
  // to tell the two apart, and getting it wrong in either direction costs a
  // match — so the narrow reading wins. Built from the registered prefixes,
  // so registering a key stops it from being foreign.
  QStringList alternatives;
  for(const QString& raw : m_prefixes) {
    const QString p = raw.trimmed();
    if(!p.isEmpty()) {
      alternatives << QRegularExpression::escape(p.toUpper());
    }
  }
  const QString known = alternatives.isEmpty() ? QStringLiteral("(?!)") : alternatives.join(QChar('|'));
  m_foreignKeyRx =
      QRegularExpression(QStringLiteral("(?:^|[-/_])(?!(?:") + known + QStringLiteral(")-\\d)([A-Z][A-Z0-9]*)-\\d+(?:[-/_]|$)"));
  m_prefixRx.reserve(m_prefixes.size());
  m_textRx.reserve(m_prefixes.size());
  for(const QString& raw : m_prefixes) {
    const QString p = raw.trimmed();
    if(p.isEmpty()) {
      continue;
    }
    // Branch names: (?:^|[-/_]) <PREFIX>-<digits> (?:[-/_]|$).
    const QRegularExpression rx(QStringLiteral("(?:^|[-/_])(") + QRegularExpression::escape(p) + QStringLiteral(")-(\\d+)(?=[-/_]|$)"),
                                QRegularExpression::CaseInsensitiveOption);
    m_prefixRx.push_back(rx);
    // Free text (commit subjects): word-boundary around the id so it is
    // caught amid prose ("fix HEAP-76: …") but not inside another token.
    const QRegularExpression tx(QStringLiteral("(?<![A-Za-z0-9])(") + QRegularExpression::escape(p) + QStringLiteral(")-(\\d+)(?![0-9])"),
                                QRegularExpression::CaseInsensitiveOption);
    m_textRx.push_back(tx);
  }
}

QStringList BranchTaskMatcher::explicitKeys(const QString& branch) const {
  QStringList keys;
  for(const auto& rx : m_prefixRx) {
    auto iter = rx.globalMatch(branch);
    while(iter.hasNext()) {
      const auto match = iter.next();
      bool ok = false;
      const int number = match.captured(2).toInt(&ok);
      if(!ok) {
        continue;
      }
      const auto key = match.captured(1).toUpper() + QLatin1Char('-') + QString::number(number);
      if(!keys.contains(key)) {
        keys.append(key);
      }
    }
  }
  return keys;
}

MatchResult BranchTaskMatcher::extract(const QString& branch) const {
  MatchResult out;
  if(branch.isEmpty() || branch == QStringLiteral("(detached HEAD)")) {
    return out;
  }
  if(m_prefixes.isEmpty()) {
    return out;
  }

  // The same key can be repeated. Two distinct keys need a human choice.
  const auto keys = explicitKeys(branch);
  if(keys.size() > 1) {
    return out;
  }
  if(!keys.isEmpty()) {
    out.matched = true;
    out.taskId = keys.first();
    out.matchedPrefix = out.taskId.section(QLatin1Char('-'), 0, -2);
    out.numericPart = out.taskId.section(QLatin1Char('-'), -1).toInt();
    return out;
  }

  // Rule 2: numeric-only fallback — only if exactly one registered prefix.
  QStringList nonEmpty;
  for(const QString& p : m_prefixes) {
    if(!p.trimmed().isEmpty()) {
      nonEmpty << p.trimmed();
    }
  }
  if(nonEmpty.size() != 1) {
    return out;
  }

  // …and only if the branch does not already name a key this matcher does not
  // know. `feature/PROJ-123` used to fall through to the digits and answer
  // "LTE-123" — a confident, wrong task. A branch that says which project it
  // belongs to is not a branch that meant the local prefix, so an unrecognised
  // key is a no-match rather than a guess at the wrong one.
  if(m_foreignKeyRx.match(branch).hasMatch()) {
    return out;
  }

  const auto dm = m_loneDigitsRx.match(branch);
  if(!dm.hasMatch()) {
    return out;
  }
  const QString prefix = nonEmpty.first().toUpper();
  const int n = dm.captured(1).toInt();
  out.matchedPrefix = prefix;
  out.numericPart = n;
  out.taskId = prefix + QChar('-') + QString::number(n);
  out.matched = true;
  return out;
}

QVariantMap BranchTaskMatcher::groupCommitsByTask(const QByteArray& gitLogOutput, const QString& email, const QString& repository) const {
  QHash<QString, QVariantList> grouped;
  QSet<QString> seen;
  const QString text = QString::fromUtf8(gitLogOutput);
  const auto lines = text.split(QChar('\n'), Qt::SkipEmptyParts);
  for(const QString& line : lines) {
    const int sep = line.indexOf(QChar(0x1f));
    if(sep < 0) {
      continue;
    }
    const QString sha = line.left(sep).trimmed();
    // `%H %s` or `%H %s %cI`: the commit time is optional, so an older
    // format (and the tests' fixtures) still parse.
    const qsizetype timeSep = line.indexOf(QChar(0x1f), sep + 1);
    const QString subject = (timeSep < 0 ? line.mid(sep + 1) : line.mid(sep + 1, timeSep - sep - 1)).trimmed();
    const auto tail = timeSep < 0 ? QString() : line.mid(timeSep + 1);
    const auto at = QDateTime::fromString(tail.section(QChar(0x1f), 0, 0).trimmed(), Qt::ISODate);
    const auto author = tail.section(QChar(0x1f), 1, 1).trimmed();
    if(sha.isEmpty() || seen.contains(sha)) {
      continue;
    }
    // The recent repository window and personal history overlap.
    seen.insert(sha);
    // Free-text match — the id can sit anywhere in the subject line.
    QString taskId;
    for(int i = 0; i < m_textRx.size(); ++i) {
      const auto m = m_textRx.at(i).match(subject);
      if(m.hasMatch()) {
        taskId = m_prefixes.at(i).trimmed().toUpper() + QChar('-') + QString::number(m.captured(2).toInt());
        break;
      }
    }
    if(taskId.isEmpty()) {
      continue;
    }
    QVariantMap commit;
    commit["fullSha"] = sha;
    commit["repository"] = repository;
    commit["mine"] = !email.isEmpty() && email.compare(author, Qt::CaseInsensitive) == 0;
    commit.insert(QStringLiteral("sha"), sha.left(7));
    commit.insert(QStringLiteral("subject"), subject);
    if(at.isValid()) {
      commit.insert(QStringLiteral("at"), at);
    }
    grouped[taskId].append(commit);
  }
  QVariantMap out;
  for(auto it = grouped.cbegin(); it != grouped.cend(); ++it) {
    out.insert(it.key(), it.value());
  }
  return out;
}

QVariantList BranchTaskMatcher::distinctCommits(const QVariantList& rows) {
  QVariantList sorted = rows;
  std::stable_sort(sorted.begin(), sorted.end(), [](const auto& a, const auto& b) {
    return a.toMap().value("at").toDateTime() > b.toMap().value("at").toDateTime();
  });
  QSet<QString> seen;
  QVariantList distinct;
  for(const auto& item : std::as_const(sorted)) {
    const auto row = item.toMap();
    const auto identity = row.value("repository").toString() + QLatin1Char('\n') + row.value("fullSha").toString();
    if(seen.contains(identity)) {
      continue;
    }
    seen.insert(identity);
    distinct.append(row);
  }
  return distinct;
}

QString BranchTaskMatcher::slugifyTitle(const QString& title) {
  QString s;
  s.reserve(title.size());
  bool lastDash = false;
  for(const QChar c : title.toLower()) {
    if(c.isLetterOrNumber()) {
      s.append(c);
      lastDash = false;
    } else if(!s.isEmpty() && !lastDash) {
      s.append(QChar('-'));
      lastDash = true;
    }
  }
  while(s.endsWith(QChar('-'))) {
    s.chop(1);
  }
  constexpr int kMaxSlug = 40;
  if(s.size() > kMaxSlug) {
    s = s.left(kMaxSlug);
    while(s.endsWith(QChar('-'))) {
      s.chop(1);
    }
  }
  return s;
}

QString BranchTaskMatcher::branchNameForTask(const QString& taskId, const QString& title, const QString& templ) {
  QString t = templ.trimmed();
  if(t.isEmpty()) {
    t = QStringLiteral("feature/{id}-{slug}");
  }
  const QString slug = slugifyTitle(title);
  t.replace(QStringLiteral("{type}"), QStringLiteral("feature"));
  t.replace(QStringLiteral("{id}"), taskId.trimmed().toLower());
  t.replace(QStringLiteral("{slug}"), slug);
  // A missing slug/id can leave a dangling separator — trim it.
  while(t.endsWith(QChar('-')) || t.endsWith(QChar('/'))) {
    t.chop(1);
  }
  return t;
}

QString BranchTaskMatcher::branchFromHeadText(QStringView headFileContents) {
  const QString t = headFileContents.trimmed().toString();
  static const QString kRef = QStringLiteral("ref: refs/heads/");
  if(t.startsWith(kRef)) {
    return t.mid(kRef.size());
  }
  static const QRegularExpression rxSha(QStringLiteral("^[0-9a-fA-F]{40}$"));
  if(rxSha.match(t).hasMatch()) {
    return QStringLiteral("(detached HEAD)");
  }
  return QString();
}

QString BranchTaskMatcher::resolveCommonDir(const QString& gitDir) {
  if(gitDir.isEmpty()) {
    return QString();
  }
  QFile f(QDir(gitDir).filePath(QStringLiteral("commondir")));
  if(!f.open(QIODevice::ReadOnly | QIODevice::Text)) {
    return gitDir;
  }
  const QString p = QString::fromUtf8(f.readLine()).trimmed();
  if(p.isEmpty()) {
    return gitDir;
  }
  const QString resolved = QDir::cleanPath(QFileInfo(p).isAbsolute() ? p : QDir(gitDir).absoluteFilePath(p));
  return QFileInfo(resolved).isDir() ? resolved : gitDir;
}

QString BranchTaskMatcher::resolveGitDir(const QString& repoPath) {
  if(repoPath.isEmpty()) {
    return QString();
  }
  const QFileInfo gi(QDir(repoPath).filePath(QStringLiteral(".git")));
  if(gi.isDir()) {
    return gi.absoluteFilePath();
  }
  if(gi.isFile()) {
    QFile f(gi.absoluteFilePath());
    if(!f.open(QIODevice::ReadOnly | QIODevice::Text)) {
      return QString();
    }
    const QString line = QString::fromUtf8(f.readLine()).trimmed();
    static const QString kPrefix = QStringLiteral("gitdir:");
    if(!line.startsWith(kPrefix)) {
      return QString();
    }
    const QString p = line.mid(kPrefix.size()).trimmed();
    if(p.isEmpty()) {
      return QString();
    }
    const QFileInfo pi(p);
    if(pi.isAbsolute()) {
      return QDir::cleanPath(pi.absoluteFilePath());
    }
    return QDir::cleanPath(QDir(repoPath).absoluteFilePath(p));
  }
  return QString();
}

}  // namespace heap::git
