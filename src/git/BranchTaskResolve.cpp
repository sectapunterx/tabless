#include "git/BranchTaskMatcher.h"
#include "git/BranchTaskResolve.h"

#include <QCryptographicHash>
#include <QRegularExpression>
#include <QSettings>

#include <algorithm>

namespace heap::git {

QStringList branchPrefixes(const QString& idPrefix, const QVector<Task>& tasks) {
  QStringList out;
  const QString def = idPrefix.trimmed().toUpper();
  if(!def.isEmpty()) {
    out << def;
  }
  // A mirrored issue's branch is named after the tracker's key ("PROJ-123"),
  // never after the heap id the merge invented for it ("jira-PROJ-123"). Unless
  // the project keys in play are registered here, such a branch cannot match
  // its own ticket — and, with a single local prefix, the digits-only fallback
  // used to answer with a different task entirely.
  static const QRegularExpression keyStem(QStringLiteral("^([A-Za-z][A-Za-z0-9]*)-\\d+$"));
  for(const Task& t : tasks) {
    // Quick Capture and the CLI accept an explicit local key, even when
    // the profile normally generates a different prefix.
    const QRegularExpressionMatch m = keyStem.match(t.externalId.isEmpty() ? t.id : externalKeyOf(t));
    if(!m.hasMatch()) {
      continue;  // a bare issue number has no key to register
    }
    const QString stem = m.captured(1).toUpper();
    if(!out.contains(stem)) {
      out << stem;
    }
  }
  return out;
}

QString taskIdForBranchMatch(const QString& matchedId, const QVector<Task>& tasks) {
  if(matchedId.isEmpty()) {
    return {};
  }
  // Rule 1 answers with the key it found in the branch. For a local task that
  // is already the task id; for a mirrored issue the id is prefixed with the
  // provider, so resolve through the tracker key instead.
  QString result;
  for(const Task& t : tasks) {
    if(matchesTaskAddress(t, matchedId)) {
      if(!result.isEmpty()) {
        return {};
      }
      result = t.id;
    }
  }
  return result.isEmpty() ? matchedId : result;
}

QString taskIdForBranch(const QString& branch, const QString& idPrefix, const QVector<Task>& tasks) {
  if(branch.isEmpty() || branch == QLatin1String("HEAD") || branch == QLatin1String("(detached HEAD)")) {
    return {};
  }
  const BranchTaskMatcher matcher(branchPrefixes(idPrefix, tasks));
  const MatchResult mr = matcher.extract(branch);
  if(!mr.matched) {
    return {};
  }
  const QString id = taskIdForBranchMatch(mr.taskId, tasks);
  const bool exists = std::any_of(tasks.cbegin(), tasks.cend(), [&id](const Task& t) {
    return t.id == id;
  });
  return exists ? id : QString();
}

QString worktreeForTaskKey(const QString& profile, const QString& id, const QString& branch) {
  const auto address = profile + QLatin1Char('\0') + id + QLatin1Char('\0') + branch;
  return QString::fromLatin1(QCryptographicHash::hash(address.toUtf8(), QCryptographicHash::Sha256).toHex());
}

QString worktreeLinkKey(const QString& profile, const QString& tree, const QString& branch) {
  return QStringLiteral("tree/") + worktreeForTaskKey(profile, tree, branch);
}

QString worktreeTicketFingerprint(const Task& task) {
  return worktreeForTaskKey(task.id, task.externalProvider, task.externalUrl);
}

QString taskIdForWorktree(const QString& dataDir,
                          const QString& profile,
                          const QString& tree,
                          const QString& branch,
                          const QString& idPrefix,
                          const QVector<Task>& tasks) {
  if(branch.isEmpty() || branch == QLatin1String("HEAD") || branch == QLatin1String("(detached HEAD)")) {
    return {};
  }
  if(tree.isEmpty() || profile.isEmpty() || dataDir.isEmpty()) {
    return taskIdForBranch(branch, idPrefix, tasks);
  }
  const QSettings links(dataDir + QStringLiteral("/git-worktrees.ini"), QSettings::IniFormat);
  const auto bound = [&](const QString& id) {
    return links.value(worktreeForTaskKey(profile, id, branch)).toString();
  };
  const auto choice = links.value(worktreeLinkKey(profile, tree, branch)).toStringList();
  if(links.status() != QSettings::NoError) {
    return {};
  }
  if(!choice.isEmpty()) {
    // A previous binding can outlive a removed ticket, a move to a new
    // checkout, or a tracker reconnect. Never fall through to a coincidental
    // prefix on a different ticket in that case.
    for(const Task& task : tasks) {
      if(task.id == choice.first() && task.branch == branch && bound(task.id) == tree &&
         choice.value(1) == worktreeTicketFingerprint(task)) {
        return task.id;
      }
    }
    return {};
  }
  QString candidate;
  for(const Task& task : tasks) {
    if(task.branch != branch) {
      continue;
    }
    const auto owner = bound(task.id);
    if(!owner.isEmpty() && owner != tree) {
      continue;
    }
    if(!candidate.isEmpty()) {
      return {};
    }
    candidate = task.id;
  }
  if(!candidate.isEmpty()) {
    return candidate;
  }
  const auto match = BranchTaskMatcher(branchPrefixes(idPrefix, tasks)).extract(branch);
  if(!match.matched) {
    return {};
  }
  candidate = taskIdForBranchMatch(match.taskId, tasks);
  const auto owner = bound(candidate);
  return owner.isEmpty() || owner == tree ? candidate : QString();
}

}  // namespace heap::git
