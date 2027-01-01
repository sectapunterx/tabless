#include "GitWatcher.h"
#include "PrFacts.h"

#include "diag/Trace.h"
#include "net/FeatureGate.h"
#include "safety/EndOfDay.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTextStream>
#include <QtGlobal>
#include <QUrl>

#include <algorithm>
#include <memory>

namespace heap::git {

namespace {

// A remote repository's poll, and every git command over ssh, gets longer
// than a local one: the connection itself costs a round trip or three.
constexpr int kLocalGitTimeoutMs = 15000;
constexpr int kRemoteGitTimeoutMs = 30000;
// Polled this often with no window activation in between.
constexpr int kRemotePollDefaultMs = 60000;
// pollRemoteNow() more often than this is ignored (alt-tabbing).
constexpr qint64 kRemotePollMinGapMs = 10000;

// Even a missing executable can cost a walk of every PATH entry, including network drives.
const QString& programPath(std::optional<QString>& cached, const QString& name) {
  if(!cached) {
    cached = QStandardPaths::findExecutable(name);
    if(cached->isEmpty()) {
      qInfo("git.tool-missing");
    }
  }
  return *cached;
}

bool sameReview(const PrInfo& a, const PrInfo& b) {
  return a.number == b.number && a.projectId == b.projectId && a.url == b.url && a.state == b.state && a.headSha == b.headSha &&
         a.baseRef == b.baseRef && a.author == b.author;
}

}  // namespace

GitWatcher::GitWatcher(QObject* parent) :
    QObject(parent),
    m_fsw(new QFileSystemWatcher(this)),
    m_debounce(new QTimer(this)),
    m_remotePoll(new QTimer(this)),
    m_api(new ForgeApi(this)) {
  m_debounce->setSingleShot(true);
  m_debounce->setInterval(250);
  connect(m_debounce, &QTimer::timeout, this, &GitWatcher::onDebounceFired);
  connect(m_fsw, &QFileSystemWatcher::fileChanged, this, &GitWatcher::onFsPathChanged);
  connect(m_fsw, &QFileSystemWatcher::directoryChanged, this, &GitWatcher::onFsPathChanged);
  m_remotePoll->setTimerType(Qt::VeryCoarseTimer);
  m_remotePoll->setInterval(kRemotePollDefaultMs);
  connect(m_remotePoll, &QTimer::timeout, this, [this]() {
    for(auto it = m_runners.constBegin(); it != m_runners.constEnd(); ++it) {
      if(it.value()->isRemote()) {
        pollRemote(it.key());
      }
    }
    m_lastRemotePoll.start();
  });

  if(QStandardPaths::isTestModeEnabled()) {
    // Tests use local git, but only explicitly supplied SSH and forge tools.
    m_ghPath.emplace();
    m_glabPath.emplace();
    m_sshPath.emplace();
    m_sshAliases.emplace();
  }
}

GitWatcher::~GitWatcher() = default;

QStringList GitWatcher::watchedRepos() const {
  return m_configs.keys();
}

QVariantMap GitWatcher::snapshot() const {
  QVariantMap out;
  for(auto it = m_state.constBegin(); it != m_state.constEnd(); ++it) {
    out.insert(it.key(), it.value().toVariant());
  }
  return out;
}

QString GitWatcher::cacheKey(const QString& repo, const QString& branch) {
  return repo + QChar('\n') + branch;
}

QString GitWatcher::repoKey(const QString& entry) {
  if(entry.trimmed().isEmpty() || isCloneAddress(entry)) {
    return {};
  }
  if(const auto spec = parseRemoteSpec(entry)) {
    return spec->canonical();
  }
  return QDir(entry).absolutePath();
}

bool GitWatcher::isRemote(const QString& repo) const {
  const GitRunner* r = runnerFor(repo);
  return r != nullptr && r->isRemote();
}

void GitWatcher::setWatchedRepos(const QStringList& paths) {
  QSet<QString> wanted;
  QStringList ordered;
  for(const QString& p : paths) {
    if(p.trimmed().isEmpty()) {
      continue;
    }
    const QString key = repoKey(p.trimmed());
    if(!key.isEmpty() && !wanted.contains(key)) {
      wanted.insert(key);
      ordered.append(key);
    }
  }
  const auto current = QSet<QString>(m_configs.keyBegin(), m_configs.keyEnd());
  for(const QString& p : current) {
    if(!wanted.contains(p)) {
      removeRepo(p);
    }
  }
  for(const QString& p : ordered) {
    if(!m_configs.contains(p)) {
      if(const auto spec = parseRemoteSpec(p)) {
        addRemoteRepo(*spec);
      } else {
        addRepo(p);
      }
    }
  }
}

void GitWatcher::setPrefixes(const QStringList& prefixes) {
  if(prefixes == m_matcher.prefixes()) {
    return;
  }
  m_matcher.setPrefixes(prefixes);
  // Settings apply prefixes and watched trees in the same event. Don't
  // start another SSH command against a removed tree during that event.
  QTimer::singleShot(0, this, [this, previous = watchedRepos()] {
    for(const auto& repo : previous) {
      if(m_configs.contains(repo)) {
        fetchCommitsAsync(repo);
      }
    }
  });
}

void GitWatcher::setPrFetchEnabled(bool on) {
  if(on == m_prEnabled) {
    return;
  }
  m_prEnabled = on;
  invalidateForgeReads();
}

void GitWatcher::setCodeOwnersEnabled(bool on) {
  m_ownersEnabled = on;
  if(!on) {
    m_owners.clear();
  }
}

void GitWatcher::setRemotePollMs(int ms) {
  m_remotePoll->setInterval(qMax(1000, ms));
}

void GitWatcher::pollRemoteNow() {
  if(m_lastRemotePoll.isValid() && m_lastRemotePoll.elapsed() < kRemotePollMinGapMs) {
    return;
  }
  m_lastRemotePoll.start();
  for(auto it = m_runners.constBegin(); it != m_runners.constEnd(); ++it) {
    if(it.value()->isRemote()) {
      pollRemote(it.key());
    }
  }
}

void GitWatcher::addRepo(const QString& path) {
  const QString gitDir = BranchTaskMatcher::resolveGitDir(path);
  if(gitDir.isEmpty()) {
    qInfo("git.checkout-missing");
    return;
  }
  // A worktree's .git file can name /private/var/... while the checkout
  // arrived via /var/... or a symlink. A single physical config needs one
  // watch with all its owners, even if the original checkout is removed.
  const auto common = BranchTaskMatcher::resolveCommonDir(gitDir);
  const auto canonical = QFileInfo(common).canonicalFilePath();
  const RepoConfig cfg{.path = path, .resolvedGitDir = gitDir, .commonGitDir = canonical.isEmpty() ? common : canonical};
  m_configs.insert(path, cfg);
  m_runners.insert(path, new LocalGitRunner(programPath(m_gitPath, QStringLiteral("git")), path, this));
  RepoState st;
  st.repoPath = path;
  m_state.insert(path, st);
  recomputeForRepo(path);
}

void GitWatcher::addRemoteRepo(const RemoteSpec& spec) {
  const QString key = spec.canonical();
  // No git dir here: HEAD and refs are read with git commands over ssh.
  m_configs.insert(key, RepoConfig{.path = key, .resolvedGitDir = {}, .commonGitDir = {}});
  m_runners.insert(key, new SshGitRunner(programPath(m_sshPath, QStringLiteral("ssh")), spec, defaultSshOptions(), this));
  RepoState st;
  st.repoPath = key;
  st.remote = true;
  m_state.insert(key, st);
  if(!m_remotePoll->isActive()) {
    m_remotePoll->start();
  }
  pollRemote(key);
}

void GitWatcher::removeRepo(const QString& path) {
  auto it = m_configs.find(path);
  if(it == m_configs.end()) {
    return;
  }
  removeUnusedWatches(path);
  m_upstreamChanged.remove(path);
  m_configs.erase(it);
  ++m_repoRevision[path];
  m_repoAuth.remove(path);
  m_pendingRepos.remove(path);
  m_prCache.removeIf([&path](const auto& entry) {
    return entry.key().startsWith(path + QLatin1Char('\n'));
  });
  m_owners.removeIf([&path](const auto& entry) {
    return entry.key().startsWith(path + QLatin1Char('\n'));
  });
  if(m_lastRepo == path) {
    m_lastRepo.clear();
    m_lastBranch.clear();
    m_lastTaskId.clear();
  }
  m_state.remove(path);
  m_originUrl.remove(path);
  if(GitRunner* r = m_runners.take(path)) {
    delete r;  // kills what it still runs, silently
  }
  // Its callbacks will never run now, so nothing else clears the in-flight
  // marks it left ("poll:<repo>", "ab:<repo>\n<branch>", …): the same repo
  // added again would wait on them forever.
  for(auto it = m_workingTreeChecks.begin(); it != m_workingTreeChecks.end();) {
    const QString rest = it->section(QLatin1Char(':'), 1);
    if(rest == path || rest.startsWith(path + QLatin1Char('\n'))) {
      m_refreshAgain.remove(*it);
      it = m_workingTreeChecks.erase(it);
    } else {
      ++it;
    }
  }
  const bool anyRemote = std::ranges::any_of(m_runners, [](const GitRunner* r) {
    return r->isRemote();
  });
  if(!anyRemote) {
    m_remotePoll->stop();
  }
}

void GitWatcher::removeUnusedWatches(const QString& repo, const QSet<QString>& keep) {
  for(auto it = m_watchedFileOwner.begin(); it != m_watchedFileOwner.end();) {
    if(!keep.contains(it.key()) && it->remove(repo) && it->isEmpty()) {
      if(m_fsw->files().contains(it.key()) || m_fsw->directories().contains(it.key())) {
        m_fsw->removePath(it.key());
      }
      it = m_watchedFileOwner.erase(it);
    } else {
      ++it;
    }
  }
}

void GitWatcher::rewatchFiles(const RepoConfig& cfg) {
  if(cfg.resolvedGitDir.isEmpty()) {
    return;
  }
  const auto state = m_state.value(cfg.path);
  QSet<QString> watch{cfg.resolvedGitDir + "/HEAD",
                      cfg.resolvedGitDir + "/FETCH_HEAD",
                      cfg.commonGitDir + "/config",
                      cfg.commonGitDir + "/packed-refs",
                      cfg.commonGitDir + "/refs/heads"};
#ifdef Q_OS_MACOS
  // Git atomically renames config.lock over config. A file-only FSEvents
  // stream can stop at the old inode. A directory event also rearms config,
  // without starting a Git process if the tracked values are unchanged.
  watch.insert(cfg.commonGitDir);
#endif
  // Branch names often contain slashes. Watching refs/heads alone misses an
  // atomic rename of refs/heads/feature/APP-42 deep inside that directory.
  const auto ref = [&watch, &cfg](const QString& kind, const QString& name) {
    if(name.isEmpty() || name == "(detached HEAD)" || name.contains("..")) {
      return;
    }
    const auto path = cfg.commonGitDir + "/refs/" + kind + "/" + name;
    watch.insert(path);
    auto dir = QFileInfo(path).dir();
    while(dir.absolutePath().startsWith(cfg.commonGitDir + "/")) {
      if(dir.exists()) {
        watch.insert(dir.absolutePath());
        break;
      }
      if(!dir.cdUp()) {
        break;
      }
    }
  };
  ref("heads", state.branch);
  ref("remotes", state.upstream);
  removeUnusedWatches(cfg.path, watch);
  const auto files = m_fsw->files();
  const auto dirs = m_fsw->directories();
  for(const auto& path : std::as_const(watch)) {
    if(!files.contains(path) && !dirs.contains(path)) {
      // The active watches are already known to Qt. Only new or dropped
      // paths require another filesystem check (notably on network mounts).
      if(!QFileInfo::exists(path)) {
        continue;
      }
      m_fsw->addPath(path);
    }
    m_watchedFileOwner[path].insert(cfg.path);
  }
}

void GitWatcher::onFsPathChanged(const QString& path) {
  const auto repos = m_watchedFileOwner.value(path);
  if(repos.isEmpty()) {
    return;
  }
  m_pendingRepos.unite(repos);
  if(path.contains("/refs/remotes/") || path.endsWith("/refs/remotes") || path.endsWith("/FETCH_HEAD") || path.endsWith("/packed-refs") ||
     path.endsWith("/config")) {
    m_upstreamChanged.unite(repos);
  }
  m_debounce->start();
}

void GitWatcher::onDebounceFired() {
  const auto repos = m_pendingRepos;
  m_pendingRepos.clear();
  for(const QString& r : repos) {
    if(m_configs.contains(r)) {
      recomputeForRepo(r);
    }
  }
}

QString GitWatcher::readHeadText(const QString& gitDir) {
  QFile f(gitDir + QStringLiteral("/HEAD"));
  if(!f.open(QIODevice::ReadOnly | QIODevice::Text)) {
    return QString();
  }
  return QString::fromUtf8(f.readAll());
}

QString GitWatcher::readShaForBranch(const QString& gitDir, const QString& branch) {
  if(branch.isEmpty() || branch == QStringLiteral("(detached HEAD)")) {
    return QString();
  }
  {
    QFile f(gitDir + QStringLiteral("/refs/heads/") + branch);
    if(f.open(QIODevice::ReadOnly | QIODevice::Text)) {
      return QString::fromUtf8(f.readAll()).trimmed();
    }
  }
  QFile pr(gitDir + QStringLiteral("/packed-refs"));
  if(!pr.open(QIODevice::ReadOnly | QIODevice::Text)) {
    return QString();
  }
  QTextStream ts(&pr);
  const QString needle = QStringLiteral(" refs/heads/") + branch;
  while(!ts.atEnd()) {
    const QString line = ts.readLine();
    if(line.startsWith('#') || line.startsWith('^')) {
      continue;
    }
    if(line.endsWith(needle)) {
      return line.left(line.indexOf(' '));
    }
  }
  return QString();
}

namespace {

struct BranchConfig {
  QString upstream;
  QString origin;
};

// Upstream and origin live in the same common config, including for
// worktrees. Read one version of it for each debounced HEAD check.
BranchConfig readBranchConfig(const QString& gitDir, const QString& branch) {
  QFile f(gitDir + QStringLiteral("/config"));
  if(gitDir.isEmpty() || !f.open(QIODevice::ReadOnly | QIODevice::Text)) {
    return {};
  }
  BranchConfig result;
  QTextStream ts(&f);
  const bool wantBranch = !branch.isEmpty() && branch != QStringLiteral("(detached HEAD)");
  const QString header = QStringLiteral("[branch \"") + branch + QChar('"');
  bool inSection = false;
  bool inOrigin = false;
  bool foundOrigin = false;
  QString remote;
  QString merge;
  while(!ts.atEnd()) {
    const QString line = ts.readLine().trimmed();
    if(line.startsWith('[')) {
      inSection = wantBranch && line.startsWith(header);
      inOrigin = !foundOrigin && line == QLatin1String("[remote \"origin\"]");
      continue;
    }
    if(inOrigin && line.startsWith(QStringLiteral("url"))) {
      const auto eq = line.indexOf('=');
      if(eq > 0 && line.left(eq).trimmed() == QLatin1String("url")) {
        result.origin = line.mid(eq + 1).trimmed();
        if(!wantBranch) {
          break;
        }
        foundOrigin = true;
        inOrigin = false;
      }
      continue;
    }
    if(!inSection) {
      continue;
    }
    if(line.startsWith(QStringLiteral("remote"))) {
      const int eq = line.indexOf('=');
      if(eq > 0) {
        remote = line.mid(eq + 1).trimmed();
      }
    } else if(line.startsWith(QStringLiteral("merge"))) {
      const int eq = line.indexOf('=');
      if(eq > 0) {
        merge = line.mid(eq + 1).trimmed();
      }
    }
  }
  if(remote.isEmpty() || merge.isEmpty()) {
    return result;
  }
  QString mergeBranch = merge;
  const QString p = QStringLiteral("refs/heads/");
  if(mergeBranch.startsWith(p)) {
    mergeBranch = mergeBranch.mid(p.size());
  }
  result.upstream = remote + QChar('/') + mergeBranch;
  return result;
}

}  // namespace

QString GitWatcher::upstreamForBranch(const QString& gitDir, const QString& branch) {
  return readBranchConfig(gitDir, branch).upstream;
}

QString GitWatcher::originUrlFromConfig(const QString& commonGitDir) {
  return readBranchConfig(commonGitDir, {}).origin;
}

void GitWatcher::recomputeForRepo(const QString& path) {
  auto cit = m_configs.constFind(path);
  if(cit == m_configs.constEnd()) {
    return;
  }
  if(isRemote(path)) {
    pollRemote(path);
    return;
  }
  const RepoConfig& cfg = *cit;
  const QString headText = readHeadText(cfg.resolvedGitDir);
  const QString branch = BranchTaskMatcher::branchFromHeadText(headText);
  const QString sha = branch == QStringLiteral("(detached HEAD)") ? headText.trimmed() : readShaForBranch(cfg.commonGitDir, branch);
  const auto config = readBranchConfig(cfg.commonGitDir, branch);
  const auto version = m_repoRevision.value(path);
  const bool fetched = m_upstreamChanged.remove(path);
  applyHead(path, branch, sha, config.upstream, std::nullopt, config.origin);
  if(!m_configs.contains(path)) {
    return;
  }
  rewatchFiles(m_configs.value(path));
  if(fetched && version == m_repoRevision.value(path)) {
    fetchAheadBehindAsync(path, branch);
    fetchCommitsAsync(path);
  }
}

void GitWatcher::pollRemote(const QString& key) {
  GitRunner* runner = runnerFor(key);
  if(runner == nullptr || !runner->isRemote()) {
    return;
  }
  const QString inflightKey = QStringLiteral("poll:") + key;
  if(m_workingTreeChecks.contains(inflightKey)) {
    return;  // the poll already on its way answers this one too
  }
  m_workingTreeChecks.insert(inflightKey);
  runner->runBatch(remotePollCommands(),
                   kRemoteGitTimeoutMs,
                   [this, key, inflightKey, timer = trace::Timer{}](const QList<GitResult>& results, const GitResult& overall) {
                     m_workingTreeChecks.remove(inflightKey);
                     const auto sit = m_state.find(key);
                     if(sit == m_state.end()) {
                       return;
                     }
                     const RemoteHead head = parseRemotePoll(results);
                     timer.finish(trace::Step::GitRefresh, head.ok ? trace::Result::Completed : trace::Result::Failed);
                     RemoteFailure failure = classifyRemoteFailure(overall.code, overall.err);
                     if(failure == RemoteFailure::None && !head.ok) {
                       failure = RemoteFailure::Other;
                     }
                     const QString error = remoteFailureKey(failure);
                     if(!head.ok) {
                       if(sit->error != error) {
                         sit->error = error;
                         qInfo("git.refresh-failed");
                         emit repoStateUpdated(key, sit->toVariant());
                       }
                       return;
                     }
                     const bool errorCleared = !sit->error.isEmpty();
                     sit->checkedAt = QDateTime::currentDateTime();
                     sit->error.clear();
                     const QString oldBranch = sit->branch;
                     const QString oldSha = sit->headSha;
                     applyHead(key, head.branch, head.sha, head.upstream, std::make_pair(head.ahead, head.behind), head.originUrl);
                     if(errorCleared && oldBranch == head.branch && oldSha == head.sha) {
                       emit repoStateUpdated(key, m_state.value(key).toVariant());
                     }
                   });
}

void GitWatcher::applyHead(const QString& path,
                           const QString& branch,
                           const QString& sha,
                           const QString& upstream,
                           const std::optional<std::pair<int, int>>& aheadBehind,
                           const QString& origin) {
  const bool changedOrigin = m_originUrl.value(path) != origin;
  if(changedOrigin) {
    m_originUrl.insert(path, origin);
    m_repoAuth.remove(path);
    const auto prefix = path + QLatin1Char('\n');
    const auto oldRepo = [&prefix](const auto& entry) {
      return entry.key().startsWith(prefix);
    };
    m_prCache.removeIf(oldRepo);
    m_cliPrHold.removeIf(oldRepo);
    m_cliOwnersHold.removeIf(oldRepo);
    for(const auto& key : m_owners.keys()) {
      if(key.startsWith(prefix)) {
        dropOwners(path, key.mid(prefix.size()));
      }
    }
  }
  RepoState& st = m_state[path];
  const QString oldBranch = st.branch;
  const QString oldSha = st.headSha;
  if(!changedOrigin && oldBranch == branch && oldSha == sha && st.upstream == upstream) {
    // A remote poll also reads ahead/behind: a fetch on the server moves it
    // without moving HEAD.
    if(aheadBehind && (st.ahead != aheadBehind->first || st.behind != aheadBehind->second || st.upstream != upstream)) {
      st.ahead = aheadBehind->first;
      st.behind = aheadBehind->second;
      st.upstream = upstream;
      emit repoStateUpdated(path, st.toVariant());
    }
    return;
  }

  ++m_repoRevision[path];
  st.pr = {};
  m_prCache.remove(cacheKey(path, oldBranch));
  m_prCache.remove(cacheKey(path, branch));
  if(!oldBranch.isEmpty()) {
    dropOwners(path, oldBranch);
  }
  st.branch = branch;
  st.headSha = sha;
  st.upstream = upstream;

  const bool branchActuallyChanged = (oldBranch != branch);
  if(aheadBehind) {
    st.ahead = aheadBehind->first;
    st.behind = aheadBehind->second;
  } else {
    // Reset ahead/behind until rev-list returns.
    st.ahead = 0;
    st.behind = 0;
  }
  if(branchActuallyChanged) {
    const auto mr = m_matcher.extract(branch);
    const QString taskId = mr.matched ? mr.taskId : QString();
    m_lastRepo = path;
    m_lastBranch = branch;
    m_lastTaskId = taskId;
    emit branchChanged(path, branch, taskId);
  }

  emit repoStateUpdated(path, st.toVariant());

  GitRunner* runner = runnerFor(path);
  const bool gitOk = runner != nullptr && runner->available();
  if(gitOk && !aheadBehind) {
    fetchAheadBehindAsync(path, branch);
  }
  if(m_prEnabled) {
    fetchPrAsync(path, branch, /*emitOneShot=*/false);
  }
  // HEAD moved (branch and/or SHA) → recent commit↔task links may have
  // changed. Refresh them regardless of whether the branch name changed.
  if(gitOk) {
    fetchCommitsAsync(path);
  }
}

void GitWatcher::fetchCommitsAsync(const QString& repoPath) {
  auto* runner = runnerFor(repoPath);
  if(!runner || !runner->available()) {
    return;
  }
  const auto key = QStringLiteral("log:") + repoPath;
  if(m_workingTreeChecks.contains(key)) {
    m_refreshAgain.insert(key);
    return;
  }
  m_workingTreeChecks.insert(key);
  // Worktrees share a history even over SSH. Keep the team's recent window
  // for the ticket view, but a busy repository cannot be allowed to evict a
  // developer's own previous working day from the standup.
  const QStringList log{"log", "--all", "--no-color", "--no-show-signature", "--use-mailmap", "--pretty=format:%H%x1f%s%x1f%cI%x1f%aE"};
  constexpr int recentLimit = 200;
  QList<QStringList> commands{log + QStringList{QStringLiteral("--max-count=%1").arg(recentLimit)}, {"config", "--get", "user.email"}};
  if(runner->isRemote()) {
    commands.append({"rev-parse", "--path-format=absolute", "--git-common-dir"});
  }
  const int timeout = runner->isRemote() ? kRemoteGitTimeoutMs : kLocalGitTimeoutMs;
  const auto finish = [this, repoPath, key](const QByteArray& rows, const QString& email, const QString& repository) {
    m_workingTreeChecks.remove(key);
    if(!m_state.contains(repoPath)) {
      return;
    }
    if(m_refreshAgain.remove(key)) {
      fetchCommitsAsync(repoPath);
      return;
    }
    if(!repository.isEmpty()) {
      // Only a Boolean for authorship is published, never anyone's email.
      emit commitsUpdated(repoPath, m_matcher.groupCommitsByTask(rows, email, repository));
    }
  };
  runner->runBatch(
      commands, timeout, [this, repoPath, key, runner, log, timeout, finish](const QList<GitResult>& out, const GitResult& transport) {
        if(transport.code != 0 || out.size() < 2 || out.at(0).code != 0 || m_refreshAgain.contains(key) || !m_state.contains(repoPath)) {
          finish({}, {}, {});
          return;
        }
        const auto email = out.at(1).code == 0 ? QString::fromUtf8(out.at(1).out).trimmed() : QString();
        QString identity;
        if(auto spec = parseRemoteSpec(repoPath)) {
          if(out.size() > 2 && out.at(2).code == 0 && out.at(2).out.startsWith('/')) {
            spec->path = QString::fromUtf8(out.at(2).out).trimmed();
          }
          identity = spec->canonical();
        } else {
          identity = QFileInfo(m_configs.value(repoPath).commonGitDir).canonicalFilePath();
        }
        if(identity.isEmpty()) {
          identity = repoPath;
        }
        const auto repository = QString::fromLatin1(QCryptographicHash::hash(identity.toUtf8(), QCryptographicHash::Sha256).toHex());
        const auto recent = out.at(0).out;
        if(recent.count('\n') < recentLimit - 1 || email.isEmpty() || email.contains(QLatin1Char('\n')) ||
           email.contains(QLatin1Char('\r')) || email.contains(QChar::Null)) {
          finish(recent, email, repository);
          return;
        }
        // A work week may contain just one enabled weekday. Filter by author
        // inside git so a monorepo's entire history never reaches the UI thread.
        const auto since = QDate::currentDate().addDays(-8).startOfDay().toSecsSinceEpoch();
        const QStringList mine{"--fixed-strings",
                               "--regexp-ignore-case",
                               QStringLiteral("--author=<%1>").arg(email),
                               QStringLiteral("--since=@%1").arg(since)};
        runner->run(log + mine, timeout, [finish, recent, email, repository](const GitResult& own) {
          finish(own.code == 0 && !own.out.isEmpty() ? recent + '\n' + own.out : recent, email, repository);
        });
      });
}

void GitWatcher::readBranchDiff(const QString& repo,
                                const QString& base,
                                bool untracked,
                                const std::function<void(const QByteArray&, const QByteArray&, const QString&)>& done) {
  auto* runner = runnerFor(repo);
  if(!runner || !runner->available() || (runner->isRemote() && untracked)) {
    done({}, {}, QStringLiteral("git.work.error"));
    return;
  }
  if(base.isEmpty() || base.startsWith('-') || base.contains(QChar::Null) || base.contains('\n') || base.contains('\r')) {
    done({}, {}, QStringLiteral("branchTodos.baseError"));
    return;
  }
  const int timeout = runner->isRemote() ? kRemoteGitTimeoutMs : kLocalGitTimeoutMs;
  runner->run({"merge-base", "HEAD", base}, timeout, [runner, untracked, done, timeout](const GitResult& ancestor) {
    static const QRegularExpression sha(QStringLiteral("^(?:[a-f0-9]{40}|[a-f0-9]{64})$"));
    const auto source = QString::fromLatin1(ancestor.out).trimmed();
    if(ancestor.code != 0 || !sha.match(source).hasMatch()) {
      done({}, {}, QStringLiteral("branchTodos.baseError"));
      return;
    }
    // A single comparison against the merge base: the working copy wins
    // over staged edits, which in turn win over committed versions.
    QList<QStringList> commands{{"-c",
                                 "core.quotePath=false",
                                 "diff",
                                 "--no-color",
                                 "--no-ext-diff",
                                 "--no-textconv",
                                 "--unified=0",
                                 "--src-prefix=a/",
                                 "--dst-prefix=b/",
                                 source,
                                 "--"}};
    if(untracked) {
      commands.append({"ls-files", "--others", "--exclude-standard", "-z"});
    }
    runner->runBatch(commands, timeout, [done, untracked](const QList<GitResult>& out, const GitResult& transport) {
      if(transport.code != 0 || out.size() != (untracked ? 2 : 1) || std::ranges::any_of(out, [](const auto& result) {
           return result.code != 0;
         })) {
        done({}, {}, QStringLiteral("branchTodos.diffError"));
        return;
      }
      if(out.first().out.size() > 32LL * 1024 * 1024 || (untracked && out.last().out.size() > 4LL * 1024 * 1024)) {
        done({}, {}, QStringLiteral("branchTodos.tooLarge"));
        return;
      }
      done(out.first().out, untracked ? out.last().out : QByteArray{}, {});
    });
  });
}

void GitWatcher::inspectTree(const QString& repo, const std::function<void(const QVariantMap&)>& done) {
  GitRunner* runner = runnerFor(repo);
  if(!runner || !runner->available()) {
    done({});
    return;
  }
  const bool remote = runner->isRemote();
  const QList<QStringList> commands = {
      {QStringLiteral("rev-parse"), QStringLiteral("--show-prefix")},
      {QStringLiteral("rev-parse"), QStringLiteral("--abbrev-ref"), QStringLiteral("HEAD")},
      {QStringLiteral("rev-parse"), QStringLiteral("--verify"), QStringLiteral("HEAD")},
      {QStringLiteral("--no-optional-locks"),
       QStringLiteral("status"),
       QStringLiteral("--porcelain=v1"),
       QStringLiteral("--untracked-files=normal")},
  };
  runner->runBatch(
      commands, remote ? kRemoteGitTimeoutMs : kLocalGitTimeoutMs, [remote, done](const QList<GitResult>& out, const GitResult& transport) {
        if(transport.code != 0 || out.size() != 4 || !out.at(0).out.trimmed().isEmpty() || std::ranges::any_of(out, [](const GitResult& r) {
             return r.code != 0;
           })) {
          done({});
          return;
        }
        const auto branch = QString::fromUtf8(out.at(1).out).trimmed();
        const auto sha = QString::fromLatin1(out.at(2).out).trimmed();
        static const QRegularExpression object(QStringLiteral("^(?:[a-f0-9]{40}|[a-f0-9]{64})$"));
        if(branch.isEmpty() || !object.match(sha).hasMatch()) {
          done({});
          return;
        }
        const auto& status = out.at(3).out;
        done({{"branch", branch},
              {"sha", sha},
              {"remote", remote},
              {"dirty", heap::safety::countPorcelainEntries(status)},
              {"statusHash", QCryptographicHash::hash(status, QCryptographicHash::Sha256).toHex()}});
      });
}

bool GitWatcher::createBranch(const QString& repoPath, const QString& branchName, QString* errorOut, const QString& sourceSha) {
  const auto fail = [&](const QString& e) {
    if(errorOut) {
      *errorOut = e;
    }
    emit branchCreated(repoPath, branchName, false, e);
    return false;
  };
  if(repoPath.isEmpty()) {
    return fail(QStringLiteral("no repository selected"));
  }
  if(branchName.isEmpty() || branchName.startsWith(QLatin1Char('-')) || branchName.contains(QLatin1Char('\n')) ||
     branchName.contains(QLatin1Char('\r')) || branchName.contains(QChar::Null) || branchName.contains(QStringLiteral("@{"))) {
    return fail(QStringLiteral("invalid branch name"));
  }
  const QString key = m_runners.contains(repoPath) ? repoPath : repoKey(repoPath);
  GitRunner* runner = runnerFor(key);
  if(!runner || !m_configs.contains(key)) {
    return fail(QStringLiteral("repository is no longer watched"));
  }
  if(!runner->available()) {
    return fail(runner->isRemote() ? QStringLiteral("ssh not found on PATH") : QStringLiteral("git not found on PATH"));
  }

  // Asynchronous on purpose. `git checkout -b` is fast on a warm repository
  // and not at all fast on a cold or very large one, and waiting for it here
  // froze the window — this was the only blocking process call in heap. A
  // checkout that never returns is killed after 30 s.
  QStringList args{QStringLiteral("checkout"), QStringLiteral("-b"), branchName};
  if(!sourceSha.isEmpty()) {
    args.append(sourceSha);
  }
  runner->run(args, 30000, [this, repoPath, key, branchName](const GitResult& r) {
    if(r.code != 0) {
      QString err = QString::fromUtf8(r.err).trimmed();
      if(isRemote(key)) {
        const RemoteFailure f = classifyRemoteFailure(r.code < 0 ? 255 : 0, r.err);
        if(f != RemoteFailure::None && f != RemoteFailure::Other) {
          err = QStringLiteral("ssh: ") + remoteFailureKey(f);
        }
      }
      if(err.isEmpty()) {
        err = QStringLiteral("git checkout -b failed");
      }
      emit branchCreated(repoPath, branchName, false, err);
      return;
    }
    // Reflect the new checkout immediately (the FS watcher would catch
    // up too, but an explicit recompute makes the banner update
    // deterministic; a remote repo is polled right away).
    if(m_configs.contains(key)) {
      recomputeForRepo(key);
    }
    emit branchCreated(repoPath, branchName, true, QString());
  });
  return true;
}

void GitWatcher::runGitAsync(const QString& repoPath, const QStringList& args, const std::function<void(int, const QByteArray&)>& done) {
  GitRunner* runner = runnerFor(repoPath);
  if(runner == nullptr) {
    // An unwatched folder (the safety net may ask about one).
    runner = new LocalGitRunner(programPath(m_gitPath, QStringLiteral("git")), repoPath, this);
    runner->run(args, kLocalGitTimeoutMs, [runner, done](const GitResult& r) {
      runner->deleteLater();
      done(r.code, r.out);
    });
    return;
  }
  runner->run(args, runner->isRemote() ? kRemoteGitTimeoutMs : kLocalGitTimeoutMs, [done](const GitResult& r) {
    done(r.code, r.out);
  });
}

void GitWatcher::checkWorkingTree(const QString& repoPath) {
  const GitRunner* runner = runnerFor(repoPath);
  if(repoPath.isEmpty() || (runner ? !runner->available() : programPath(m_gitPath, QStringLiteral("git")).isEmpty())) {
    emit workingTreeChecked(repoPath, 0, 0, false);
    return;
  }
  const QString key = QStringLiteral("wt:") + repoPath;
  if(m_workingTreeChecks.contains(key)) {
    return;  // the answer to the first request answers this one too
  }
  m_workingTreeChecks.insert(key);
  runGitAsync(repoPath, {QStringLiteral("status"), QStringLiteral("--porcelain")}, [this, repoPath, key](int code, const QByteArray& out) {
    if(code != 0) {
      m_workingTreeChecks.remove(key);
      emit workingTreeChecked(repoPath, 0, 0, false);
      return;
    }
    const int changed = heap::safety::countPorcelainEntries(out);
    runGitAsync(repoPath,
                {QStringLiteral("stash"), QStringLiteral("list")},
                [this, repoPath, key, changed](int stashCode, const QByteArray& stashOut) {
                  m_workingTreeChecks.remove(key);
                  emit workingTreeChecked(repoPath, changed, stashCode == 0 ? heap::safety::countStashEntries(stashOut) : 0, true);
                });
  });
}

void GitWatcher::fetchAheadBehindAsync(const QString& repoPath, const QString& branch) {
  if(branch.isEmpty() || branch == QStringLiteral("(detached HEAD)")) {
    return;
  }
  const RepoState& st = m_state.value(repoPath);
  if(st.upstream.isEmpty()) {
    return;
  }

  const QString key = QStringLiteral("ab:") + cacheKey(repoPath, branch);
  if(m_workingTreeChecks.contains(key)) {
    m_refreshAgain.insert(key);
    return;
  }
  m_workingTreeChecks.insert(key);
  runGitAsync(
      repoPath,
      {QStringLiteral("rev-list"), QStringLiteral("--left-right"), QStringLiteral("--count"), branch + QStringLiteral("...") + st.upstream},
      [this, key, repoPath, branch](int code, const QByteArray& out) {
        m_workingTreeChecks.remove(key);
        const auto sit = m_state.find(repoPath);
        if(m_refreshAgain.remove(key)) {
          if(sit != m_state.end()) {
            fetchAheadBehindAsync(repoPath, sit->branch);
          }
          return;
        }
        if(sit == m_state.end() || sit->branch != branch || sit->upstream.isEmpty()) {
          return;
        }
        if(code == 0) {
          static const QRegularExpression ws(QStringLiteral("\\s+"));
          const QStringList parts = QString::fromUtf8(out).trimmed().split(ws, Qt::SkipEmptyParts);
          if(parts.size() == 2) {
            const int ahead = parts[0].toInt();
            const int behind = parts[1].toInt();
            if(sit->ahead != ahead || sit->behind != behind) {
              sit->ahead = ahead;
              sit->behind = behind;
              emit repoStateUpdated(repoPath, sit->toVariant());
            }
          }
        }
      });
}

QString GitWatcher::forgeHostFor(const QString& repo) const {
  return forgeRepoOf(repo).host.toLower();
}

bool GitWatcher::hasGhFor(const QString& prUrl) const {
  const auto host = forgeHostOf(prUrl);
  return m_prEnabled && !host.isEmpty() && !m_disabledHosts.contains(host) && forgeAuthCandidates(m_forgeAuths, host).isEmpty() &&
         !programPath(m_ghPath, QStringLiteral("gh")).isEmpty();
}

bool GitWatcher::fetchPrChecks(const QString& prUrl, const std::function<void(int, const QByteArray&)>& done) {
  if(!hasGhFor(prUrl)) {
    return false;
  }
  runForge(QDir::tempPath(),
           programPath(m_ghPath, QStringLiteral("gh")),
           {QStringLiteral("pr"), QStringLiteral("checks"), prUrl, QStringLiteral("--json"), ghPrChecksJsonFields()},
           [this, done, gen = m_authGen](int code, const QByteArray& output) {
             if(gen == m_authGen) {
               done(code, output);
             } else {
               done(-1, {});
             }
           });
  return true;
}

QProcess* GitWatcher::runForge(const QString& workDir,
                               const QString& tool,
                               const QStringList& args,
                               const std::function<void(int, const QByteArray&)>& done) {
  return runForgeErr(workDir, tool, args, [done](int code, const QByteArray& out, const QByteArray&) {
    done(code, out);
  });
}

QProcess* GitWatcher::runForgeErr(const QString& workDir,
                                  const QString& tool,
                                  const QStringList& args,
                                  const std::function<void(int, const QByteArray&, const QByteArray&)>& done) {
  auto* p = new QProcess(this);
  p->setWorkingDirectory(workDir);
  p->setProgram(tool);
  p->setArguments(args);
  auto reported = std::make_shared<bool>(false);
  auto timedOut = std::make_shared<bool>(false);
  // A gh/glab that never returns (a hung network, a prompt nobody sees)
  // would hold its in-flight mark forever: killed after the timeout, like
  // GitRunner's git.
  auto* timer = new QTimer(p);
  timer->setSingleShot(true);
  timer->setInterval(m_forgeTimeoutMs);
  connect(timer, &QTimer::timeout, p, [p, timedOut]() {
    if(p->state() != QProcess::NotRunning) {
      *timedOut = true;
      p->kill();
    }
  });
  connect(p, &QProcess::finished, this, [p, done, reported, timedOut](int code, QProcess::ExitStatus status) {
    if(*reported) {
      return;
    }
    *reported = true;
    p->deleteLater();
    done(status == QProcess::NormalExit && !*timedOut ? code : -1, p->readAllStandardOutput(), p->readAllStandardError());
  });
  connect(p, &QProcess::errorOccurred, this, [p, done, reported](QProcess::ProcessError e) {
    // Only a process that never started emits no finished().
    if(e != QProcess::FailedToStart || *reported) {
      return;
    }
    *reported = true;
    p->deleteLater();
    done(-1, {}, {});
  });
  p->start();
  p->closeWriteChannel();
  timer->start();
  return p;
}

void GitWatcher::probeForgeHost(const QString& host) {
  // Both asked at once; the answer is in when both have answered.
  struct Probe {
    int left = 2;
    bool gh = false;
    bool glab = false;
  };

  auto probe = std::make_shared<Probe>();
  const auto answered = [this, host, probe, gen = m_authGen]() {
    if(gen != m_authGen) {
      return;
    }
    if(--probe->left > 0) {
      return;
    }
    // Signed in to that host with glab and not gh → GitLab; the other way →
    // GitHub; neither or both: the name decides, as it did before.
    bool glab = host.contains(QStringLiteral("gitlab"));
    if(probe->glab != probe->gh) {
      glab = probe->glab;
    }
    m_forgeByHost.insert(host, glab);
    const QList<PendingPr> waiting = m_forgeProbes.take(host);
    for(const PendingPr& w : waiting) {
      if(m_state.contains(w.repo)) {
        fetchPrAsync(w.repo, w.branch, w.emitOneShot);
      }
    }
  };
  const QString dir = QDir::tempPath();
  runForge(dir,
           programPath(m_ghPath, QStringLiteral("gh")),
           {QStringLiteral("auth"), QStringLiteral("status"), QStringLiteral("--hostname"), host},
           [probe, answered](int code, const QByteArray&) {
             probe->gh = code == 0;
             answered();
           });
  runForge(dir,
           programPath(m_glabPath, QStringLiteral("glab")),
           {QStringLiteral("auth"), QStringLiteral("status"), QStringLiteral("--hostname"), host},
           [probe, answered](int code, const QByteArray&) {
             probe->glab = code == 0;
             answered();
           });
}

bool GitWatcher::forgeToolFor(const QString& repo, QString* tool, bool* glab, QStringList* repoArgs, QString* pendingHost) {
  repoArgs->clear();
  const QString host = forgeHostFor(repo);
  if((host.isEmpty() && (!m_disabledHosts.isEmpty() || !m_forgeAuths.isEmpty())) || m_disabledHosts.contains(host) ||
     !forgeAuthCandidates(m_forgeAuths, host).isEmpty()) {
    return false;
  }
  const bool remote = isRemote(repo) || !host.isEmpty();
  ForgeRepo forge;
  if(remote) {
    // Pin gh/glab to this origin even for a local worktree with a fork or several remotes.
    forge = forgeRepoOf(repo);
    if(!forge.valid()) {
      return false;
    }
  }
  const QString ghPath = programPath(m_ghPath, QStringLiteral("gh"));
  const QString glabPath = programPath(m_glabPath, QStringLiteral("glab"));
  bool useGlab = false;
  if(ghPath.isEmpty() || glabPath.isEmpty()) {
    if(ghPath.isEmpty() && glabPath.isEmpty()) {
      return false;
    }
    useGlab = ghPath.isEmpty();
    // The one tool there is cannot answer for the other forge: gh asked
    // about a GitLab host failed, silently, every time.
    const bool hostIsGithub = host == QLatin1String("github.com") || host.endsWith(QLatin1String(".github.com"));
    const bool hostIsGitlab = host.contains(QLatin1String("gitlab"));
    if((useGlab && hostIsGithub) || (!useGlab && hostIsGitlab)) {
      return false;
    }
  } else if(host.isEmpty()) {
    useGlab = false;  // no origin to go by: gh, as before
  } else if(host == QLatin1String("github.com") || host.endsWith(QLatin1String(".github.com"))) {
    useGlab = false;
  } else if(host == QLatin1String("gitlab.com")) {
    useGlab = true;
  } else if(const auto known = m_forgeByHost.constFind(host); known != m_forgeByHost.constEnd()) {
    useGlab = *known;
  } else {
    // A self-hosted instance, by any name: whichever CLI is signed in to it.
    if(pendingHost != nullptr) {
      *pendingHost = host;
    }
    return false;
  }
  *tool = useGlab ? glabPath : ghPath;
  *glab = useGlab;
  if(remote) {
    *repoArgs = {QStringLiteral("-R"), useGlab ? glabRepoArg(forge) : ghRepoArg(forge)};
  }
  return true;
}

void GitWatcher::fetchPrAsync(const QString& repoPath, const QString& branch, bool emitOneShot) {
  if(!mayReadForge(repoPath) || (!emitOneShot && (!m_state.contains(repoPath) || m_state.value(repoPath).branch != branch)) ||
     branch.isEmpty() || branch == QStringLiteral("(detached HEAD)")) {
    return;
  }

  const QString key = QStringLiteral("pr:") + cacheKey(repoPath, branch);
  if((m_inflight.contains(key) && m_inflight.value(key)) || m_workingTreeChecks.contains(key)) {
    return;
  }

  // A connected GitLab / GitHub tracker for this forge: its API, no CLI.
  ForgeAuth auth;
  QString project;
  const int api = apiAuthFor(repoPath, &auth, &project);
  if(api < 0) {
    const auto host = forgeHostFor(repoPath);
    emitOwnersReason(repoPath, branch, QStringLiteral("noAccess"), host, !host.contains(QStringLiteral("github")), PrInfo{});
    return;
  }
  if(api > 0) {
    fetchPrViaApi(repoPath, branch, emitOneShot, auth, project);
    return;
  }
  m_repoAuth.remove(repoPath);

  QString tool;
  bool glab = false;
  QStringList repoArgs;
  QString pendingHost;
  if(!forgeToolFor(repoPath, &tool, &glab, &repoArgs, &pendingHost)) {
    if(!pendingHost.isEmpty()) {
      // Asked once per host; this fetch runs again when it answers.
      const bool asking = m_forgeProbes.contains(pendingHost);
      QList<PendingPr>& waiting = m_forgeProbes[pendingHost];
      const bool queued = std::ranges::any_of(waiting, [&](const PendingPr& w) {
        return w.repo == repoPath && w.branch == branch;
      });
      if(!queued) {
        waiting.append(PendingPr{.repo = repoPath, .branch = branch, .emitOneShot = emitOneShot});
      }
      if(!asking) {
        probeForgeHost(pendingHost);
      }
      return;
    }
    // No integration and no CLI that can ask this forge: say so rather than
    // stay silent (only a line in the task's owners block).
    const QString host = forgeHostFor(repoPath);
    if(!host.isEmpty()) {
      emitOwnersReason(repoPath, branch, QStringLiteral("noAccess"), host, !host.contains(QLatin1String("github")), PrInfo{});
    }
    return;
  }
  QStringList args =
      glab ? QStringList{QStringLiteral("mr"), QStringLiteral("view"), QStringLiteral("--output"), QStringLiteral("json"), branch}
           : QStringList{QStringLiteral("pr"), QStringLiteral("view"), QStringLiteral("--json"), ghPrJsonFields(), branch};
  args << repoArgs;
  // This branch's read failed lately (no answer, the forge erroring): left
  // alone until the shared back-off runs out: 5 min, doubling, up to a day.
  const QString ckey = cacheKey(repoPath, branch);
  const auto hold = m_cliPrHold.constFind(ckey);
  if(hold != m_cliPrHold.constEnd() && QDateTime::currentMSecsSinceEpoch() < hold->second) {
    return;
  }
  // PR facts paused (they kept failing): the CLI asks nothing either, but
  // for the daily probe.
  if(!heap::net::FeatureGate::instance().allow(heap::net::features::prFacts())) {
    return;
  }
  const GitRunner* runner = runnerFor(repoPath);
  const QString workDir = runner != nullptr ? runner->localWorkDir() : repoPath;
  // Whose move it is needs to know who "me" is: asked the first time a PR
  // is looked at (and again after a failed ask), so a setup with no watched
  // repo never runs the tool.
  fetchLoginAsync(workDir, tool, glab, forgeHostFor(repoPath));

  QProcess* p =
      runForgeErr(workDir,
                  tool,
                  args,
                  [this, key, ckey, repoPath, branch, emitOneShot, glab, gen = m_authGen, version = m_repoRevision.value(repoPath)](
                      int code, const QByteArray& out, const QByteArray& err) {
                    if(gen != m_authGen) {
                      return;
                    }
                    m_inflight.remove(key);
                    if(version != m_repoRevision.value(repoPath) || !mayReadForge(repoPath)) {
                      if(m_state.contains(repoPath) && m_state.value(repoPath).branch == branch) {
                        fetchPrAsync(repoPath, branch, false);
                      }
                      return;
                    }
                    PrInfo info;
                    if(code == 0) {
                      info = parsePrJson(out, glab);
                      m_cliPrHold.remove(ckey);
                      heap::net::FeatureGate::instance().report(heap::net::features::prFacts(), 200);
                    } else if(!cliSaysNoPr(code, err)) {
                      // No answer, a timeout, the forge failing: a failure, backed off.
                      auto& h = m_cliPrHold[ckey];
                      ++h.first;
                      h.second = QDateTime::currentMSecsSinceEpoch() + heap::net::retryDelayMs(h.first);
                      heap::net::FeatureGate::instance().report(heap::net::features::prFacts(), -1, QStringLiteral("gh/glab"));
                    }
                    onPrFetched(repoPath, branch, emitOneShot, info);
                  });
  m_inflight.insert(key, p);
}

bool GitWatcher::cliSaysNoPr(int code, const QByteArray& err) {
  if(code <= 0) {
    return false;  // killed, timed out, never started
  }
  // gh: "no pull requests found for branch ..."; glab: "no open merge request
  // available for ..." or a 404 for a branch with none.
  // An exit with nothing said is not a server failing either.
  const QByteArray e = err.trimmed().toLower();
  return e.isEmpty() || e.contains("no pull requests found") || e.contains("no open merge request") || e.contains("no merge request") ||
         e.contains("not found");
}

void GitWatcher::onPrFetched(const QString& repoPath, const QString& branch, bool emitOneShot, PrInfo info) {
  info.fetchedAt = QDateTime::currentDateTime();
  applyMove(info, loginFor(repoPath));
  const auto key = cacheKey(repoPath, branch);
  if(m_owners.contains(key) && (!m_prCache.contains(key) || !sameReview(m_prCache.value(key).info, info))) {
    dropOwners(repoPath, branch);
    m_cliOwnersHold.remove(key);
  }
  CacheEntry& ce = m_prCache[key];
  ce.info = info;
  ce.age.start();

  const auto sit = m_state.find(repoPath);
  if(sit != m_state.end() && sit->branch == branch) {
    sit->pr = info;
    emit repoStateUpdated(repoPath, sit->toVariant());
  }
  if(emitOneShot) {
    emit prInfoUpdated(repoPath, branch, info.toVariant());
  }
  if(!m_state.contains(repoPath)) {
    return;
  }
  if(info.state == QLatin1String("open")) {
    if(m_ownersEnabled) {
      fetchOwnersFor(repoPath, branch, info);
    }
    return;
  }
  // Merged, closed or no PR at all: nobody is left to ping (E6-1).
  dropOwners(repoPath, branch);
}

void GitWatcher::dropOwners(const QString& repoPath, const QString& branch) {
  m_owners.remove(cacheKey(repoPath, branch));
  emit codeOwnersUpdated(repoPath, branch, {});
}

void GitWatcher::emitOwnersReason(
    const QString& repoPath, const QString& branch, const QString& reason, const QString& host, bool glab, const PrInfo& pr) {
  if(!m_ownersEnabled) {
    return;
  }
  const QVariantMap v = ownersReasonVariant(reason, host, glab, pr);
  OwnersEntry& e = m_owners[cacheKey(repoPath, branch)];
  e.report = v;
  e.age.start();
  emit codeOwnersUpdated(repoPath, branch, v);
}

bool GitWatcher::currentOwners(const QString& repo, const QString& branch, const PrInfo& pr) {
  const auto key = cacheKey(repo, branch);
  const auto current = m_prCache.constFind(key);
  if(current == m_prCache.cend() || current->info.state != "open") {
    return false;
  }
  if(sameReview(current->info, pr)) {
    return true;
  }
  // A force-push or a different PR for this branch arrived during the
  // slow owners read. Retry only after releasing the old in-flight key.
  QTimer::singleShot(0, this, [this, key, repo, branch] {
    const auto fresh = m_prCache.constFind(key);
    if(m_state.contains(repo) && fresh != m_prCache.cend() && fresh->info.state == "open") {
      fetchOwnersFor(repo, branch, fresh->info);
    }
  });
  return false;
}

void GitWatcher::fetchOwnersFor(const QString& repoPath, const QString& branch, const PrInfo& pr) {
  if(!mayReadForge(repoPath) || !m_ownersEnabled) {
    return;
  }
  const auto api = m_repoAuth.constFind(repoPath);
  if(api != m_repoAuth.constEnd()) {
    fetchOwnersViaApi(repoPath, branch, pr, *api);
    return;
  }
  QString tool;
  bool glab = false;
  QStringList repoArgs;
  if(forgeToolFor(repoPath, &tool, &glab, &repoArgs)) {
    fetchOwnersAsync(repoPath, branch, pr, glab);
  }
}

QString GitWatcher::loginFor(const QString& repo) const {
  const auto api = m_repoAuth.constFind(repo);
  return api != m_repoAuth.constEnd() ? m_apiLogins.value(api->apiBase) : m_cliLogins.value(forgeHostFor(repo), m_myLogin);
}

ForgeRepo GitWatcher::forgeRepoOf(const QString& repo) const {
  QString url = m_originUrl.value(repo);
  if(url.isEmpty() && !isRemote(repo)) {
    url = originUrlFromConfig(m_configs.value(repo).commonGitDir);
  }
  auto ref = forgeRepoFromRemoteUrl(url);
  if(!ref.host.isEmpty() && !isRemote(repo) &&
     (!url.contains(QLatin1String("://")) || url.startsWith(QLatin1String("ssh://"), Qt::CaseInsensitive))) {
    if(!m_sshAliases) {
      auto& aliases = m_sshAliases.emplace();
      QFile config(QDir::homePath() + QStringLiteral("/.ssh/config"));
      if(config.open(QIODevice::ReadOnly | QIODevice::Text) && config.size() < 1024LL * 1024) {
        parseSshConfigHosts(QString::fromUtf8(config.readAll()), nullptr, &aliases);
      }
    }
    ref.host = m_sshAliases->value(ref.host.toLower(), ref.host);
  }
  return ref;
}

bool GitWatcher::mayReadForge(const QString& repo) const {
  return m_prEnabled && (m_disabledHosts.isEmpty() || !m_disabledHosts.contains(forgeHostOf(forgeHostFor(repo))));
}

void GitWatcher::setForgeCredentials(const QList<ForgeAuth>& auths, const QSet<QString>& disabledHosts) {
  if(auths == m_forgeAuths && disabledHosts == m_disabledHosts) {
    return;
  }
  m_forgeAuths = auths;
  m_disabledHosts = disabledHosts;
  invalidateForgeReads();
}

void GitWatcher::invalidateForgeReads() {
  ++m_authGen;
  for(const auto& proc : std::as_const(m_inflight)) {
    if(proc && proc->state() != QProcess::NotRunning) {
      proc->kill();
    }
  }
  m_inflight.clear();
  m_forgeProbes.clear();
  m_forgeByHost.clear();
  m_loginAsked.clear();
  m_cliLogins.clear();
  m_loginFailures.clear();
  m_loginRetryAtMs.clear();
  m_cliPrHold.clear();
  m_cliOwnersHold.clear();
  for(auto it = m_state.begin(); it != m_state.end(); ++it) {
    it->pr = {};
    emit repoStateUpdated(it.key(), it->toVariant());
  }
  const auto entries = m_owners.keys();
  for(const auto& key : entries) {
    emit codeOwnersUpdated(key.section(QLatin1Char('\n'), 0, 0), key.section(QLatin1Char('\n'), 1), {});
  }
  m_repoAuth.clear();
  m_apiLogins.clear();
  m_apiLoginAsked.clear();
  m_prCache.clear();
  m_owners.clear();
  m_workingTreeChecks.removeIf([](const QString& k) {
    return k.startsWith(QStringLiteral("pr:")) || k.startsWith(QStringLiteral("owners:"));
  });
  // A tracker just connected (or its token changed): ask again now.
  if(!m_prEnabled) {
    return;
  }
  for(auto it = m_state.constBegin(); it != m_state.constEnd(); ++it) {
    if(!it->branch.isEmpty()) {
      fetchPrAsync(it.key(), it->branch, /*emitOneShot=*/false);
    }
  }
}

void GitWatcher::refreshPrs() {
  if(!m_prEnabled) {
    return;
  }
  for(auto it = m_state.constBegin(); it != m_state.constEnd(); ++it) {
    const QString& branch = it->branch;
    if(branch.isEmpty() || branch == QStringLiteral("(detached HEAD)")) {
      continue;
    }
    const auto cached = m_prCache.constFind(cacheKey(it.key(), branch));
    if(cached != m_prCache.constEnd() && cached->age.isValid() && cached->age.elapsed() < m_prTtlMs) {
      continue;
    }
    fetchPrAsync(it.key(), branch, /*emitOneShot=*/false);
  }
}

int GitWatcher::apiAuthFor(const QString& repo, ForgeAuth* out, QString* project) const {
  const auto origin = forgeRepoOf(repo);
  if(!origin.valid()) {
    return 0;
  }
  const auto matches = forgeAuthCandidates(m_forgeAuths, origin.host);
  if(matches.isEmpty()) {
    // CLI host arguments for approvals and user identity don't preserve
    // custom web ports or HTTP. Never silently query a default HTTPS host.
    if(!origin.webRoot.isEmpty()) {
      const auto root = QUrl(origin.webRoot);
      if(root.scheme() != "https" || root.port(443) != 443) {
        return -1;
      }
    }
    return 0;
  }
  bool found = false;
  for(const int index : matches) {
    const auto& auth = m_forgeAuths.at(index);
    const auto name =
        origin.webRoot.isEmpty() ? origin.path : forgeProjectAt(auth, origin.webRoot + QLatin1Char('/') + origin.path, origin.path);
    if(name.isEmpty()) {
      continue;
    }
    if(found) {
      return -1;
    }
    *out = auth;
    *project = name;
    found = true;
  }
  return found ? 1 : -1;
}

void GitWatcher::fetchApiLogin(const ForgeAuth& auth) {
  if(m_apiLogins.contains(auth.apiBase) || m_apiLoginAsked.contains(auth.apiBase)) {
    return;
  }
  m_apiLoginAsked.insert(auth.apiBase);
  const int gen = m_authGen;
  m_api->fetchLogin(auth, [this, gen, base = auth.apiBase](const QString& login, int) {
    if(gen != m_authGen) {
      return;
    }
    if(login.isEmpty()) {
      m_apiLoginAsked.remove(base);  // asked again with the next PR
      return;
    }
    m_apiLogins.insert(base, login);
    reapplyMoves();
  });
}

void GitWatcher::fetchPrViaApi(
    const QString& repoPath, const QString& branch, bool emitOneShot, const ForgeAuth& auth, const QString& project) {
  const QString key = QStringLiteral("pr:") + cacheKey(repoPath, branch);
  m_repoAuth.insert(repoPath, auth);
  fetchApiLogin(auth);
  m_workingTreeChecks.insert(key);
  const int gen = m_authGen;
  m_api->fetchPrForBranch(
      auth.withFeature(heap::net::features::prFacts()),
      project,
      branch,
      [this, gen, key, repoPath, branch, emitOneShot, auth, version = m_repoRevision.value(repoPath)](const PrInfo& pr, int status) {
        if(gen != m_authGen) {
          return;
        }
        m_workingTreeChecks.remove(key);
        if(version != m_repoRevision.value(repoPath) || !mayReadForge(repoPath)) {
          if(m_state.contains(repoPath) && m_state.value(repoPath).branch == branch) {
            fetchPrAsync(repoPath, branch, false);
          }
          return;
        }
        if(!m_state.contains(repoPath)) {
          return;
        }
        if(status < 200 || status >= 300) {
          const QString reason = ownersReasonForStatus(status);
          // Offline for a moment: what the banner shows stays.
          if(reason == QLatin1String("unreachable") || reason == QLatin1String("serverError")) {
            return;
          }
          emitOwnersReason(repoPath, branch, reason, forgeHostOf(auth.host), auth.glab, PrInfo{});
          return;
        }
        onPrFetched(repoPath, branch, emitOneShot, pr);
      });
}

void GitWatcher::fetchOwnersViaApi(const QString& repoPath, const QString& branch, const PrInfo& pr, const ForgeAuth& auth) {
  const QString login = m_apiLogins.value(auth.apiBase);
  if(login.isEmpty() || pr.number <= 0) {
    return;  // reapplyMoves() comes back here with the login
  }
  const QString host = forgeHostOf(auth.host);
  if(!pr.author.isEmpty() && pr.author.compare(login, Qt::CaseInsensitive) != 0) {
    emitOwnersReason(repoPath, branch, QStringLiteral("notMine"), host, auth.glab, pr);
    return;
  }
  const QString ckey = cacheKey(repoPath, branch);
  const auto cached = m_owners.constFind(ckey);
  if(cached != m_owners.constEnd() && cached->age.isValid() && cached->age.elapsed() < m_ownersTtlMs &&
     cached->report.value(QStringLiteral("prNumber")).toInt() == pr.number && cached->report.contains(QStringLiteral("found"))) {
    emit codeOwnersUpdated(repoPath, branch, cached->report);
    return;
  }
  const QString inflight = QStringLiteral("owners:") + ckey;
  if(m_workingTreeChecks.contains(inflight)) {
    return;
  }
  m_workingTreeChecks.insert(inflight);
  const int gen = m_authGen;
  // The checkout first: with the MR's head commit in it, the changed files
  // and CODEOWNERS come from git and the forge is asked for approvals only.
  readLocalOwners(
      repoPath,
      pr,
      auth.glab,
      [this, gen, inflight, ckey, repoPath, branch, pr, auth, version = m_repoRevision.value(repoPath)](
          const ForgeApi::LocalOwners& local) {
        if(gen != m_authGen) {
          return;
        }
        if(!m_state.contains(repoPath) || !mayReadForge(repoPath) || !m_ownersEnabled || version != m_repoRevision.value(repoPath)) {
          m_workingTreeChecks.remove(inflight);
          return;
        }
        QString project;
        ForgeAuth currentAuth;
        if(apiAuthFor(repoPath, &currentAuth, &project) != 1 || currentAuth != auth || !currentOwners(repoPath, branch, pr)) {
          m_workingTreeChecks.remove(inflight);
          return;
        }
        m_api->fetchOwnersReport(
            auth.withFeature(heap::net::features::codeOwners()),
            project,
            pr,
            [this, gen, inflight, ckey, repoPath, branch, version, pr](const QVariantMap& report) {
              if(gen != m_authGen) {
                return;
              }
              m_workingTreeChecks.remove(inflight);
              if(!m_state.contains(repoPath) || !mayReadForge(repoPath) || !m_ownersEnabled || version != m_repoRevision.value(repoPath) ||
                 !currentOwners(repoPath, branch, pr)) {
                return;
              }
              // A blip is not news: the last report stays.
              const QString why = report.value(QStringLiteral("reason")).toString();
              if((why == QLatin1String("unreachable") || why == QLatin1String("serverError")) && m_owners.contains(ckey)) {
                return;
              }
              OwnersEntry& e = m_owners[ckey];
              e.report = report;
              e.age.start();
              emit codeOwnersUpdated(repoPath, branch, report);
            },
            local);
      });
}

void GitWatcher::readLocalOwners(const QString& repoPath,
                                 const PrInfo& pr,
                                 bool glab,
                                 const std::function<void(const ForgeApi::LocalOwners&)>& done) {
  GitRunner* runner = runnerFor(repoPath);
  if(runner == nullptr || !runner->available() || pr.headSha.isEmpty() || pr.baseRef.isEmpty()) {
    done({});
    return;
  }
  // What the forge diffs: the target as origin has it, from where the MR
  // branched off, to the MR's head. --no-renames lists a renamed file under
  // both names, as the forge does.
  const QString target = QStringLiteral("refs/remotes/origin/") + pr.baseRef;
  const QStringList locations = codeOwnersLocations(glab ? OwnersFlavor::GitLab : OwnersFlavor::GitHub);
  QList<QStringList> cmds{{QStringLiteral("-c"),
                           QStringLiteral("core.quotePath=false"),
                           QStringLiteral("diff"),
                           QStringLiteral("--no-renames"),
                           QStringLiteral("--name-only"),
                           target + QStringLiteral("...") + pr.headSha}};
  for(const QString& loc : locations) {
    cmds.append({QStringLiteral("show"), target + QLatin1Char(':') + loc});
  }
  runner->runBatch(cmds,
                   runner->isRemote() ? kRemoteGitTimeoutMs : kLocalGitTimeoutMs,
                   [locations, done](const QList<GitResult>& results, const GitResult&) {
                     ForgeApi::LocalOwners local;
                     if(results.isEmpty() || results.at(0).code != 0) {
                       done(local);  // not fetched here: the forge lists them
                       return;
                     }
                     local.known = true;
                     for(const QString& line : QString::fromUtf8(results.at(0).out).split(QLatin1Char('\n'))) {
                       const QString f = line.trimmed();
                       if(!f.isEmpty()) {
                         local.files << f;
                       }
                     }
                     for(qsizetype i = 1; i < results.size(); ++i) {
                       if(results.at(i).code == 0) {
                         local.ownersLocation = locations.value(i - 1);
                         local.ownersText = QString::fromUtf8(results.at(i).out);
                         break;
                       }
                     }
                     done(local);
                   });
}

void GitWatcher::fetchOwnersAsync(const QString& repoPath, const QString& branch, const PrInfo& pr, bool glab) {
  // Only my own PRs: on someone else's, who to ping is not my question.
  // Until the login is known nothing is asked: setMyLogin() comes back here.
  const auto login = loginFor(repoPath);
  if(login.isEmpty()) {
    return;
  }
  if(!pr.author.isEmpty() && pr.author.compare(login, Qt::CaseInsensitive) != 0) {
    emitOwnersReason(repoPath, branch, QStringLiteral("notMine"), forgeHostFor(repoPath), glab, pr);
    return;
  }
  const QString ckey = cacheKey(repoPath, branch);
  const auto cached = m_owners.constFind(ckey);
  if(cached != m_owners.constEnd() && cached->age.isValid() && cached->age.elapsed() < m_ownersTtlMs) {
    emit codeOwnersUpdated(repoPath, branch, cached->report);
    return;
  }
  const QString inflight = QStringLiteral("owners:") + ckey;
  if(m_workingTreeChecks.contains(inflight)) {
    return;
  }
  // The CLI failed on this MR lately: the forge is left alone until the same
  // back-off ForgeApi keeps runs out (2026-10-20: re-asked every minute).
  const auto hold = m_cliOwnersHold.constFind(ckey);
  if(hold != m_cliOwnersHold.constEnd() && QDateTime::currentMSecsSinceEpoch() < hold->second) {
    return;
  }
  QString tool;
  bool toolGlab = false;
  QStringList repoArgs;
  if(!forgeToolFor(repoPath, &tool, &toolGlab, &repoArgs) || toolGlab != glab || pr.number <= 0) {
    return;
  }
  // CODEOWNERS paused (it kept failing): the CLI asks nothing either.
  if(!heap::net::FeatureGate::instance().allow(heap::net::features::codeOwners())) {
    return;
  }
  m_workingTreeChecks.insert(inflight);
  const GitRunner* runner = runnerFor(repoPath);
  const QString workDir = runner != nullptr ? runner->localWorkDir() : repoPath;
  const auto current = [this, repoPath, inflight, branch, pr, gen = m_authGen, version = m_repoRevision.value(repoPath)]() {
    if(gen != m_authGen) {
      return false;
    }
    if(!m_state.contains(repoPath) || version != m_repoRevision.value(repoPath) || !mayReadForge(repoPath) || !m_ownersEnabled ||
       !currentOwners(repoPath, branch, pr)) {
      m_workingTreeChecks.remove(inflight);
      return false;
    }
    return true;
  };
  const auto runTool = [this, tool, workDir, current](const QStringList& args, const std::function<void(int, const QByteArray&)>& done) {
    if(!current()) {
      return;
    }
    runForge(workDir, tool, args, [current, done](int code, const QByteArray& data) {
      if(current()) {
        done(code, data);
      }
    });
  };
  // `gh api` / `glab api` take no -R: a remote repo names its instance.
  QStringList hostArgs;
  ForgeRepo forge;
  if(!forgeHostFor(repoPath).isEmpty()) {
    forge = forgeRepoOf(repoPath);
    if(forge.valid()) {
      hostArgs = {QStringLiteral("--hostname"), forge.host};
    }
  }

  if(!glab) {
    // Reviews from the PR view; the files from the API, every page of them
    // (`pr view --json files` stops at 100).
    const QString repoPathArg = forge.valid() ? forge.path : QStringLiteral("{owner}/{repo}");
    const QString filesPath = QStringLiteral("repos/%1/pulls/%2/files?per_page=100").arg(repoPathArg).arg(pr.number);
    runTool(QStringList{QStringLiteral("pr"), QStringLiteral("view"), branch, QStringLiteral("--json"), ghOwnersJsonFields()} + repoArgs,
            [this, runTool, hostArgs, filesPath, repoPath, branch, pr, inflight](int code, const QByteArray& out) {
              const OwnersFacts facts = code == 0 ? parseGhOwnersFacts(out) : OwnersFacts{};
              if(!facts.ok) {
                cliOwnersFailed(inflight);
                return;
              }
              runTool(QStringList{QStringLiteral("api"), QStringLiteral("--paginate"), filesPath} + hostArgs,
                      [this, facts, repoPath, branch, pr, inflight](int fcode, const QByteArray& fout) {
                        bool ok = false;
                        const QStringList files = fcode == 0 ? parseGhPrFiles(fout, &ok) : QStringList{};
                        if(!ok) {
                          cliOwnersFailed(inflight);
                          return;
                        }
                        OwnersFacts all = facts;
                        all.files = files;
                        finishOwners(repoPath, branch, pr, false, all);
                      });
            });
    return;
  }
  if(pr.projectId <= 0) {
    m_workingTreeChecks.remove(inflight);
    return;
  }
  // `glab api` with an explicit project id.
  const QString base = QStringLiteral("projects/%1/merge_requests/%2/").arg(pr.projectId).arg(pr.number);
  const auto approvals = [this, runTool, hostArgs, base, repoPath, branch, pr, inflight](const QStringList& files) {
    runTool(QStringList{QStringLiteral("api"), base + QStringLiteral("approvals")} + hostArgs,
            [this, files, repoPath, branch, pr, inflight](int acode, const QByteArray& aout) {
              // Not knowing who approved is not "nobody approved": the last
              // report stays.
              if(acode != 0) {
                cliOwnersFailed(inflight);
                return;
              }
              OwnersFacts facts;
              facts.ok = true;
              facts.files = files;
              facts.baseRef = pr.baseRef;
              facts.author = pr.author;
              facts.requested = pr.reviewRequests;
              facts.approvedBy = parseGlabApprovedBy(aout);
              finishOwners(repoPath, branch, pr, true, facts);
            });
  };
  // The changed files from the checkout when it has the MR's head; only
  // otherwise every page of the diffs from the server.
  readLocalOwners(repoPath, pr, true, [this, runTool, hostArgs, base, approvals, inflight](const ForgeApi::LocalOwners& local) {
    if(local.known) {
      approvals(local.files);
      return;
    }
    runTool(QStringList{QStringLiteral("api"), QStringLiteral("--paginate"), base + QStringLiteral("diffs?per_page=100")} + hostArgs,
            [this, approvals, inflight](int code, const QByteArray& out) {
              bool ok = false;
              const QStringList files = code == 0 ? parseGlabChangedFiles(out, &ok) : QStringList{};
              if(!ok) {
                cliOwnersFailed(inflight);
                return;
              }
              approvals(files);
            });
  });
}

void GitWatcher::finishOwners(const QString& repoPath, const QString& branch, const PrInfo& pr, bool glab, const OwnersFacts& facts) {
  const QString ckey = cacheKey(repoPath, branch);
  const QString inflight = QStringLiteral("owners:") + ckey;
  GitRunner* runner = runnerFor(repoPath);
  if(runner == nullptr || !runner->available()) {
    m_workingTreeChecks.remove(inflight);
    return;
  }
  const OwnersFlavor flavor = glab ? OwnersFlavor::GitLab : OwnersFlavor::GitHub;
  const QStringList locations = codeOwnersLocations(flavor);
  const QString baseRef = facts.baseRef.isEmpty() ? pr.baseRef : facts.baseRef;
  // The target branch as the remote has it first (what the forge reads),
  // then the local branch of that name, in the forge's order of places.
  QList<QStringList> cmds;
  const QStringList refs =
      baseRef.isEmpty() ? QStringList{QStringLiteral("HEAD")} : QStringList{QStringLiteral("refs/remotes/origin/") + baseRef, baseRef};
  for(const QString& ref : refs) {
    for(const QString& loc : locations) {
      cmds.append({QStringLiteral("show"), ref + QLatin1Char(':') + loc});
    }
  }
  runner->runBatch(
      cmds,
      runner->isRemote() ? kRemoteGitTimeoutMs : kLocalGitTimeoutMs,
      [this, repoPath, branch, pr, facts, flavor, locations, inflight, ckey, gen = m_authGen, version = m_repoRevision.value(repoPath)](
          const QList<GitResult>& results, const GitResult&) {
        if(gen != m_authGen) {
          return;
        }
        m_workingTreeChecks.remove(inflight);
        if(!m_state.contains(repoPath) || !mayReadForge(repoPath) || !m_ownersEnabled || version != m_repoRevision.value(repoPath) ||
           !currentOwners(repoPath, branch, pr)) {
          return;
        }
        QString location;
        QString text;
        for(qsizetype i = 0; i < results.size(); ++i) {
          if(results.at(i).code == 0) {
            location = locations.value(i % locations.size());
            text = QString::fromUtf8(results.at(i).out);
            break;
          }
        }
        const QString author = facts.author.isEmpty() ? pr.author : facts.author;
        const CodeOwnersReport rep = buildOwnersReport(location, text, flavor, facts.files, facts.approvedBy, facts.requested, author);
        PrInfo shown = pr;
        if(!facts.baseRef.isEmpty()) {
          shown.baseRef = facts.baseRef;
        }
        const QVariantMap v = ownersReportVariant(rep, shown, flavor == OwnersFlavor::GitLab, static_cast<int>(facts.files.size()));
        OwnersEntry& e = m_owners[ckey];
        e.report = v;
        e.age.start();
        m_cliOwnersHold.remove(ckey);
        heap::net::FeatureGate::instance().report(heap::net::features::codeOwners(), 200);
        emit codeOwnersUpdated(repoPath, branch, v);
      });
}

void GitWatcher::cliOwnersFailed(const QString& inflight) {
  m_workingTreeChecks.remove(inflight);
  const QString ckey = inflight.mid(QStringLiteral("owners:").size());
  auto& hold = m_cliOwnersHold[ckey];
  ++hold.first;
  hold.second = QDateTime::currentMSecsSinceEpoch() + ForgeApi::backoffMs(hold.first, -1);
  // No HTTP status from a CLI: a failure without one.
  heap::net::FeatureGate::instance().report(heap::net::features::codeOwners(), -1, QStringLiteral("gh/glab"));
}

void GitWatcher::applyMove(PrInfo& info, const QString& login) const {
  const MoveVerdict v = whoseMove(info, login);
  info.move = moveName(v.move);
  info.moveReason = v.reason;
}

void GitWatcher::fetchLoginAsync(const QString& workDir, const QString& tool, bool glab, const QString& host) {
  if(m_loginAsked.contains(host) || tool.isEmpty() || QDateTime::currentMSecsSinceEpoch() < m_loginRetryAtMs.value(host)) {
    return;
  }
  m_loginAsked.insert(host);
  QStringList args{QStringLiteral("api"), QStringLiteral("user")};
  if(!glab) {
    args << QStringLiteral("--jq") << QStringLiteral(".login");
  }
  if(!host.isEmpty()) {
    args << QStringLiteral("--hostname") << host;
  }
  runForgeErr(workDir, tool, args, [this, glab, host, gen = m_authGen](int code, const QByteArray& out, const QByteArray& err) {
    if(gen != m_authGen) {
      return;
    }
    const auto login = code == 0 ? parseLogin(out, glab) : QString();
    if(login.isEmpty()) {
      m_loginAsked.remove(host);
      if(code < 0 || !err.trimmed().isEmpty()) {
        m_loginRetryAtMs[host] = QDateTime::currentMSecsSinceEpoch() + heap::net::retryDelayMs(++m_loginFailures[host]);
      }
      return;
    }
    m_loginFailures.remove(host);
    m_loginRetryAtMs.remove(host);
    m_cliLogins.insert(host, login);
    reapplyMoves();
  });
}

void GitWatcher::setMyLogin(const QString& login) {
  if(login == m_myLogin) {
    return;
  }
  m_myLogin = login;
  reapplyMoves();
}

void GitWatcher::reapplyMoves() {
  // PRs read before the answer came back said nothing about whose move it
  // is: read them again against the login, without asking the tool again.
  struct OpenPr {
    QString repo;
    QString branch;
    PrInfo pr;
  };

  QList<OpenPr> open;
  for(auto it = m_prCache.begin(); it != m_prCache.end(); ++it) {
    const QString repo = it.key().section(QChar('\n'), 0, 0);
    const QString branch = it.key().section(QChar('\n'), 1);
    applyMove(it->info, loginFor(repo));
    if(it->info.state == QLatin1String("open")) {
      open.append(OpenPr{.repo = repo, .branch = branch, .pr = it->info});
    }
    emit prInfoUpdated(repo, branch, it->info.toVariant());
  }
  for(auto it = m_state.begin(); it != m_state.end(); ++it) {
    if(it->pr.state.isEmpty()) {
      continue;
    }
    applyMove(it->pr, loginFor(it.key()));
    emit repoStateUpdated(it.key(), it->toVariant());
  }
  // Who to ping waited for the login (only my own PRs are asked about).
  if(!m_ownersEnabled) {
    return;
  }
  for(const OpenPr& o : std::as_const(open)) {
    if(m_state.contains(o.repo) && !loginFor(o.repo).isEmpty()) {
      fetchOwnersFor(o.repo, o.branch, o.pr);
    }
  }
}

void GitWatcher::requestPrFetch(const QString& repoPath, const QString& branch) {
  if(!mayReadForge(repoPath) || repoPath.isEmpty() || branch.isEmpty()) {
    return;
  }
  const QString key = cacheKey(repoPath, branch);
  auto it = m_prCache.constFind(key);
  if(it != m_prCache.constEnd() && it->age.isValid() && it->age.elapsed() < m_prTtlMs) {
    emit prInfoUpdated(repoPath, branch, it->info.toVariant());
    const auto owners = m_owners.constFind(key);
    if(owners != m_owners.constEnd()) {
      emit codeOwnersUpdated(repoPath, branch, owners->report);
    }
    return;
  }
  fetchPrAsync(repoPath, branch, /*emitOneShot=*/true);
}

}  // namespace heap::git
