#include "sync/GitSyncEngine.h"
#include "sync/SyncSerializer.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonDocument>
#include <QProcess>
#include <QSaveFile>
#include <QSet>

#include <algorithm>

namespace heap::sync {

namespace {

constexpr int kGitTimeoutMs = 20000;

struct ProcOut {
  bool ok = false;
  int exitCode = -1;
  QString out;
  QString err;
};

ProcOut runGitCmd(const QString& gitExe, const QString& workDir, const QStringList& args) {
  ProcOut r;
  if(gitExe.isEmpty()) {
    r.err = QStringLiteral("git not found");
    return r;
  }
  QProcess proc;
  if(!workDir.isEmpty()) {
    proc.setWorkingDirectory(workDir);
  }
  // Never hang waiting for interactive credentials in a GUI app.
  QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
  env.insert(QStringLiteral("GIT_TERMINAL_PROMPT"), QStringLiteral("0"));
  proc.setProcessEnvironment(env);
  proc.start(gitExe, args);
  if(!proc.waitForStarted(5000)) {
    r.err = proc.errorString();
    return r;
  }
  if(!proc.waitForFinished(kGitTimeoutMs)) {
    proc.kill();
    proc.waitForFinished(1000);
    r.err = QStringLiteral("git timed out");
    return r;
  }
  r.exitCode = proc.exitCode();
  r.out = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
  r.err = QString::fromUtf8(proc.readAllStandardError()).trimmed();
  r.ok = (proc.exitStatus() == QProcess::NormalExit && r.exitCode == 0);
  return r;
}

QString sanitizeProfileFileName(const QString& id) {
  QString out;
  out.reserve(id.size());
  for(const QChar c : id) {
    if(c.isLetterOrNumber() || c == QLatin1Char('-') || c == QLatin1Char('_')) {
      out.append(c);
    } else {
      out.append(QLatin1Char('_'));
    }
  }
  return out.isEmpty() ? QStringLiteral("default") : out;
}

bool writeFileAtomic(const QString& path, const QByteArray& bytes, QString* error) {
  QDir().mkpath(QFileInfo(path).absolutePath());
  QSaveFile f(path);
  if(!f.open(QIODevice::WriteOnly)) {
    if(error) {
      *error = f.errorString();
    }
    return false;
  }
  if(f.write(bytes) != bytes.size() || !f.commit()) {
    if(error) {
      *error = f.errorString();
    }
    return false;
  }
  return true;
}

QByteArray readFileBytes(const QString& path) {
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  return f.readAll();
}

QJsonObject toJsonObj(const QByteArray& bytes) {
  const QJsonDocument doc = QJsonDocument::fromJson(bytes);
  return doc.isObject() ? doc.object() : QJsonObject{};
}

}  // namespace

bool writeBundleToDir(const QString& dir, const SyncStateBundle& bundle, QString* error) {
  QDir root(dir);
  const QString profilesDir = root.filePath(QStringLiteral("profiles"));
  if(!QDir().mkpath(profilesDir)) {
    if(error) {
      *error = QStringLiteral("Could not create sync profiles directory");
    }
    return false;
  }

  QSet<QString> expectedFiles;
  for(const Profile& p : bundle.profiles) {
    const QString fname = sanitizeProfileFileName(p.id) + QStringLiteral(".json");
    expectedFiles.insert(fname);
    const QByteArray bytes = SyncSerializer::serializeProfile(p);
    if(!writeFileAtomic(QDir(profilesDir).filePath(fname), bytes, error)) {
      return false;
    }
  }

  // Remove stale profile files that no longer exist in the bundle.
  QDir pDir(profilesDir);
  for(const QString& existing : pDir.entryList({QStringLiteral("*.json")}, QDir::Files)) {
    if(!expectedFiles.contains(existing)) {
      pDir.remove(existing);
    }
  }

  const QByteArray evBytes = SyncSerializer::serializeEvents(bundle.events);
  return writeFileAtomic(root.filePath(QStringLiteral("events.json")), evBytes, error);
}

SyncStateBundle readBundleFromDir(const QString& dir) {
  SyncStateBundle out;
  QDir root(dir);
  QDir pDir(root.filePath(QStringLiteral("profiles")));
  if(pDir.exists()) {
    const QStringList files = pDir.entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name);
    for(const QString& f : files) {
      const QByteArray raw = readFileBytes(pDir.filePath(f));
      if(raw.isEmpty()) {
        continue;
      }
      if(auto p = SyncSerializer::deserializeProfile(raw)) {
        out.profiles.append(std::move(*p));
      }
    }
  }
  const QByteArray evRaw = readFileBytes(root.filePath(QStringLiteral("events.json")));
  if(!evRaw.isEmpty()) {
    out.events = SyncSerializer::deserializeEvents(evRaw);
  }
  return out;
}

BundleMergeResult mergeBundles(const SyncStateBundle& base, const SyncStateBundle& local, const SyncStateBundle& remote) {
  BundleMergeResult out;

  // Map profiles by id.
  QHash<QString, QJsonObject> baseP, localP, remoteP;
  QStringList allIds;
  QSet<QString> seen;
  auto indexProfiles = [&](const QVector<Profile>& vec, QHash<QString, QJsonObject>& map) {
    for(const Profile& p : vec) {
      map.insert(p.id, toJsonObj(SyncSerializer::serializeProfile(p)));
      if(!seen.contains(p.id)) {
        seen.insert(p.id);
        allIds.append(p.id);
      }
    }
  };
  indexProfiles(base.profiles, baseP);
  indexProfiles(local.profiles, localP);
  indexProfiles(remote.profiles, remoteP);
  std::sort(allIds.begin(), allIds.end());

  for(const QString& id : allIds) {
    const bool inB = baseP.contains(id);
    const bool inL = localP.contains(id);
    const bool inR = remoteP.contains(id);
    QJsonObject mergedObj;
    if(inL && !inR) {
      if(inB && localP.value(id) == baseP.value(id)) {
        continue;  // deleted remotely, unchanged locally
      }
      mergedObj = localP.value(id);
    } else if(!inL && inR) {
      if(inB && remoteP.value(id) == baseP.value(id)) {
        continue;  // deleted locally, unchanged remotely
      }
      mergedObj = remoteP.value(id);
    } else if(inL && inR) {
      const MergeResult mr = JsonMerger::merge(baseP.value(id), localP.value(id), remoteP.value(id));
      mergedObj = mr.merged;
      for(MergeConflict c : mr.conflicts) {
        c.path = QStringLiteral("/profiles/%1%2").arg(id, c.path);
        out.conflicts.append(std::move(c));
      }
    } else {
      continue;
    }
    if(auto p = SyncSerializer::deserializeProfile(QJsonDocument(mergedObj).toJson(QJsonDocument::Compact))) {
      out.merged.profiles.append(std::move(*p));
    }
  }

  // Merge events.json via JsonMerger.
  const QJsonObject evBase = toJsonObj(SyncSerializer::serializeEvents(base.events));
  const QJsonObject evLocal = toJsonObj(SyncSerializer::serializeEvents(local.events));
  const QJsonObject evRemote = toJsonObj(SyncSerializer::serializeEvents(remote.events));
  const MergeResult evMr = JsonMerger::merge(evBase, evLocal, evRemote);
  out.merged.events = SyncSerializer::deserializeEvents(QJsonDocument(evMr.merged).toJson(QJsonDocument::Compact));
  for(MergeConflict c : evMr.conflicts) {
    c.path = QStringLiteral("/events%1").arg(c.path);
    out.conflicts.append(std::move(c));
  }
  return out;
}

GitRemoteTestResult testGitRemote(const QString& gitExecutable, const QString& remoteUrl) {
  GitRemoteTestResult r;
  const QString remote = remoteUrl.trimmed();
  if(remote.isEmpty()) {
    r.error = QStringLiteral("Sync repository address is empty");
    return r;
  }
  const ProcOut out = runGitCmd(gitExecutable, QString(), {QStringLiteral("ls-remote"), QStringLiteral("--heads"), remote});
  if(!out.ok) {
    r.error = out.err.isEmpty() ? QStringLiteral("git ls-remote failed") : out.err;
    return r;
  }
  r.ok = true;
  return r;
}

GitSyncResult runGitSync(const QString& gitExecutable,
                         const QString& remoteUrl,
                         const QString& workDir,
                         const QString& baseDir,
                         const SyncStateBundle& local,
                         const QDateTime& now) {
  GitSyncResult res;
  res.syncedAt = now;
  res.merged = local;

  const QString url = remoteUrl.trimmed();
  if(url.isEmpty()) {
    res.error = QStringLiteral("Sync repository address is empty");
    return res;
  }
  if(gitExecutable.isEmpty()) {
    res.error = QStringLiteral("git executable not found");
    return res;
  }

  QDir().mkpath(workDir);
  const bool hasGitDir = QFileInfo(QDir(workDir).filePath(QStringLiteral(".git"))).exists();
  if(!hasGitDir) {
    ProcOut init = runGitCmd(gitExecutable, workDir, {QStringLiteral("init"), QStringLiteral("-b"), QStringLiteral("main")});
    if(!init.ok) {
      // Older git without `-b`
      init = runGitCmd(gitExecutable, workDir, {QStringLiteral("init")});
      if(!init.ok) {
        res.error = init.err.isEmpty() ? QStringLiteral("git init failed") : init.err;
        return res;
      }
    }
    runGitCmd(gitExecutable, workDir, {QStringLiteral("config"), QStringLiteral("user.name"), QStringLiteral("Tabless Sync")});
    runGitCmd(gitExecutable, workDir, {QStringLiteral("config"), QStringLiteral("user.email"), QStringLiteral("sync@tabless.local")});
    runGitCmd(gitExecutable, workDir, {QStringLiteral("remote"), QStringLiteral("add"), QStringLiteral("origin"), url});
  } else {
    // Ensure origin points to the configured URL.
    const ProcOut cur = runGitCmd(gitExecutable, workDir, {QStringLiteral("remote"), QStringLiteral("get-url"), QStringLiteral("origin")});
    if(!cur.ok) {
      runGitCmd(gitExecutable, workDir, {QStringLiteral("remote"), QStringLiteral("add"), QStringLiteral("origin"), url});
    } else if(cur.out != url) {
      runGitCmd(gitExecutable, workDir, {QStringLiteral("remote"), QStringLiteral("set-url"), QStringLiteral("origin"), url});
    }
  }

  // Fetch remote refs (an empty remote repo is valid on first sync).
  const ProcOut fetch = runGitCmd(gitExecutable, workDir, {QStringLiteral("fetch"), QStringLiteral("origin")});
  if(!fetch.ok) {
    res.error = fetch.err.isEmpty() ? QStringLiteral("git fetch failed") : fetch.err;
    return res;
  }

  // Detect default remote branch (main or master, or whatever origin/HEAD points to).
  QString remoteBranch;
  for(const QString& cand : {QStringLiteral("main"), QStringLiteral("master")}) {
    const ProcOut rev = runGitCmd(
        gitExecutable, workDir, {QStringLiteral("rev-parse"), QStringLiteral("--verify"), QStringLiteral("refs/remotes/origin/") + cand});
    if(rev.ok) {
      remoteBranch = cand;
      break;
    }
  }

  SyncStateBundle remoteBundle;
  bool hasRemoteData = false;
  if(!remoteBranch.isEmpty()) {
    // Checkout/reset workDir to origin/<remoteBranch> so we can read clean remote state.
    const ProcOut co = runGitCmd(
        gitExecutable, workDir, {QStringLiteral("checkout"), QStringLiteral("-B"), remoteBranch, QStringLiteral("origin/") + remoteBranch});
    if(!co.ok) {
      res.error = co.err.isEmpty() ? QStringLiteral("git checkout failed") : co.err;
      return res;
    }
    remoteBundle = readBundleFromDir(workDir);
    hasRemoteData = !remoteBundle.profiles.isEmpty() || !remoteBundle.events.isEmpty();
  } else {
    remoteBranch = QStringLiteral("main");
  }

  const SyncStateBundle baseBundle = readBundleFromDir(baseDir);
  if(hasRemoteData) {
    const BundleMergeResult bm = mergeBundles(baseBundle, local, remoteBundle);
    res.merged = bm.merged;
    res.conflicts = bm.conflicts;
    // Detect if merged differs from local.
    const QByteArray localEv = SyncSerializer::serializeEvents(local.events);
    const QByteArray mergedEv = SyncSerializer::serializeEvents(res.merged.events);
    bool diff = (localEv != mergedEv) || (local.profiles.size() != res.merged.profiles.size());
    if(!diff) {
      for(int i = 0; i < local.profiles.size(); ++i) {
        if(SyncSerializer::serializeProfile(local.profiles[i]) != SyncSerializer::serializeProfile(res.merged.profiles[i])) {
          diff = true;
          break;
        }
      }
    }
    res.changed = diff;
  } else {
    res.merged = local;
  }

  // Write merged state to workDir and commit if anything changed.
  QString writeErr;
  if(!writeBundleToDir(workDir, res.merged, &writeErr)) {
    res.error = writeErr;
    return res;
  }

  runGitCmd(gitExecutable, workDir, {QStringLiteral("add"), QStringLiteral("-A")});
  const ProcOut st = runGitCmd(gitExecutable, workDir, {QStringLiteral("status"), QStringLiteral("--porcelain")});
  const bool hasChangesToCommit = st.ok && !st.out.isEmpty();
  const ProcOut hasHead =
      runGitCmd(gitExecutable, workDir, {QStringLiteral("rev-parse"), QStringLiteral("--verify"), QStringLiteral("HEAD")});
  if(hasChangesToCommit || !hasHead.ok) {
    const QString msg = QStringLiteral("Tabless sync %1").arg(now.toUTC().toString(Qt::ISODate));
    const ProcOut ci =
        runGitCmd(gitExecutable, workDir, {QStringLiteral("commit"), QStringLiteral("--allow-empty"), QStringLiteral("-m"), msg});
    if(!ci.ok) {
      res.error = ci.err.isEmpty() ? QStringLiteral("git commit failed") : ci.err;
      return res;
    }
  }

  const ProcOut push =
      runGitCmd(gitExecutable, workDir, {QStringLiteral("push"), QStringLiteral("-u"), QStringLiteral("origin"), remoteBranch});
  if(!push.ok) {
    res.error = push.err.isEmpty() ? QStringLiteral("git push failed") : push.err;
    return res;
  }
  res.pushed = true;

  // Persist the newly agreed base snapshot for the next 3-way merge.
  writeBundleToDir(baseDir, res.merged);

  res.ok = true;
  return res;
}

}  // namespace heap::sync
