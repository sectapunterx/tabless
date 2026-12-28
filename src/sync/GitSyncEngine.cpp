#include "storage/Attachments.h"
#include "sync/GitSyncEngine.h"
#include "sync/SyncSerializer.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QProcess>
#include <QRegularExpression>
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

void resolveGitAuthor(const QString& gitExe,
                      const QString& workDir,
                      const QString& overrideName,
                      const QString& overrideEmail) {
  QString name = overrideName.trimmed();
  QString email = overrideEmail.trimmed();
  if(name.isEmpty()) {
    const ProcOut cfg = runGitCmd(gitExe, workDir, {QStringLiteral("config"), QStringLiteral("--get"), QStringLiteral("user.name")});
    if(cfg.ok && !cfg.out.isEmpty()) {
      name = cfg.out;
    }
  }
  if(email.isEmpty()) {
    const ProcOut cfg = runGitCmd(gitExe, workDir, {QStringLiteral("config"), QStringLiteral("--get"), QStringLiteral("user.email")});
    if(cfg.ok && !cfg.out.isEmpty()) {
      email = cfg.out;
    }
  }
  if(name.isEmpty()) {
    name = QStringLiteral("Tabless User");
  }
  if(email.isEmpty()) {
    email = QStringLiteral("noreply@localhost");
  }
  runGitCmd(gitExe, workDir, {QStringLiteral("config"), QStringLiteral("user.name"), name});
  runGitCmd(gitExe, workDir, {QStringLiteral("config"), QStringLiteral("user.email"), email});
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

QByteArray serializeMeta(const QHash<QString, int>& taskSeq) {
  QJsonObject seqObj;
  QStringList keys = taskSeq.keys();
  std::sort(keys.begin(), keys.end());
  for(const QString& k : keys) {
    seqObj.insert(k, taskSeq.value(k));
  }
  QJsonObject root;
  root.insert(QStringLiteral("taskSeq"), seqObj);
  return QJsonDocument(root).toJson(QJsonDocument::Indented);
}

QHash<QString, int> deserializeMeta(const QByteArray& bytes) {
  QHash<QString, int> out;
  const QJsonObject root = toJsonObj(bytes);
  const QJsonObject seq = root.value(QStringLiteral("taskSeq")).toObject();
  for(auto it = seq.constBegin(); it != seq.constEnd(); ++it) {
    if(it.value().toInt() > 0) {
      out.insert(it.key(), it.value().toInt());
    }
  }
  return out;
}

bool splitTaskId(const QString& id, QString& stem, int& num) {
  static const QRegularExpression rx(QStringLiteral("^(.+)-([0-9]+)$"));
  const QRegularExpressionMatch m = rx.match(id);
  if(!m.hasMatch()) {
    return false;
  }
  bool ok = false;
  const int n = m.captured(2).toInt(&ok);
  if(!ok || n <= 0) {
    return false;
  }
  stem = m.captured(1);
  num = n;
  return true;
}

void bumpSeqFromId(QHash<QString, int>& seq, const QString& id) {
  QString stem;
  int num = 0;
  if(splitTaskId(id, stem, num) && num + 1 > seq.value(stem, 1)) {
    seq.insert(stem, num + 1);
  }
}

QString allocateFreeTaskId(const QString& origId, QSet<QString>& usedIds, QHash<QString, int>& seq) {
  QString stem;
  int num = 0;
  if(splitTaskId(origId, stem, num)) {
    int next = qMax(num + 1, seq.value(stem, 1));
    QString candidate = QStringLiteral("%1-%2").arg(stem).arg(next);
    while(usedIds.contains(candidate)) {
      ++next;
      candidate = QStringLiteral("%1-%2").arg(stem).arg(next);
    }
    usedIds.insert(candidate);
    seq.insert(stem, next + 1);
    return candidate;
  }
  int suffix = 2;
  QString candidate = QStringLiteral("%1-%2").arg(origId).arg(suffix);
  while(usedIds.contains(candidate)) {
    ++suffix;
    candidate = QStringLiteral("%1-%2").arg(origId).arg(suffix);
  }
  usedIds.insert(candidate);
  return candidate;
}

// Detects offline ID collisions (same task id, different non-empty uuids)
// across local and remote profiles. Renumbers the colliding remote task so
// BOTH records are preserved in the merged profile, and records a conflict.
void resolveTaskCollisions(const QString& profileId,
                           QJsonObject& localProfile,
                           QJsonObject& remoteProfile,
                           QHash<QString, int>& taskSeq,
                           QVector<MergeConflict>& conflicts) {
  const QJsonArray localTasks = localProfile.value(QStringLiteral("tasks")).toArray();
  const QJsonArray remoteTasks = remoteProfile.value(QStringLiteral("tasks")).toArray();

  QSet<QString> usedIds;
  QHash<QString, QString> localUuidById;
  for(const QJsonValue& v : localTasks) {
    const QJsonObject t = v.toObject();
    const QString id = t.value(QStringLiteral("id")).toString();
    if(!id.isEmpty()) {
      usedIds.insert(id);
      bumpSeqFromId(taskSeq, id);
      const QString uuid = t.value(QStringLiteral("uuid")).toString();
      if(!uuid.isEmpty()) {
        localUuidById.insert(id, uuid);
      }
    }
  }
  for(const QJsonValue& v : remoteTasks) {
    const QString id = v.toObject().value(QStringLiteral("id")).toString();
    if(!id.isEmpty()) {
      usedIds.insert(id);
      bumpSeqFromId(taskSeq, id);
    }
  }

  QJsonArray updatedRemote;
  bool changed = false;
  for(const QJsonValue& v : remoteTasks) {
    QJsonObject t = v.toObject();
    const QString id = t.value(QStringLiteral("id")).toString();
    const QString rUuid = t.value(QStringLiteral("uuid")).toString();
    const QString lUuid = localUuidById.value(id);
    if(!id.isEmpty() && !rUuid.isEmpty() && !lUuid.isEmpty() && lUuid != rUuid) {
      const QString newId = allocateFreeTaskId(id, usedIds, taskSeq);
      t.insert(QStringLiteral("id"), newId);
      changed = true;
      conflicts.append(MergeConflict{QStringLiteral("/profiles/%1/tasks/%2/id").arg(profileId, id),
                                     QJsonValue::Undefined,
                                     QJsonValue(id),
                                     QJsonValue(newId)});
    }
    updatedRemote.append(t);
  }
  if(changed) {
    remoteProfile.insert(QStringLiteral("tasks"), SyncSerializer::sortedById(updatedRemote));
  }
}

bool copyAttachmentsDir(const QString& fromDir, const QString& toDir) {
  if(fromDir.isEmpty() || toDir.isEmpty()) {
    return false;
  }
  QDir src(fromDir);
  if(!src.exists()) {
    return false;
  }
  bool copiedAny = false;
  const QFileInfoList entries = src.entryInfoList(QDir::Files | QDir::NoSymLinks | QDir::NoDotAndDotDot);
  for(const QFileInfo& fi : entries) {
    const QString name = fi.fileName();
    if(!heap::attachments::isValidId(name)) {
      continue;
    }
    const QString dstPath = QDir(toDir).filePath(name);
    if(QFileInfo::exists(dstPath)) {
      continue;  // Content-addressed: identical name means identical bytes.
    }
    if(!QDir().mkpath(toDir)) {
      break;
    }
    if(QFile::copy(fi.absoluteFilePath(), dstPath)) {
      copiedAny = true;
    }
  }
  return copiedAny;
}

void setJsonValueAtPath(QJsonObject& root, const QStringList& segments, const QJsonValue& value) {
  if(segments.isEmpty()) {
    return;
  }
  const QString& key = segments.first();
  if(segments.size() == 1) {
    if(value.isUndefined()) {
      root.remove(key);
    } else {
      root.insert(key, value);
    }
    return;
  }
  const QJsonValue cur = root.value(key);
  if(cur.isArray()) {
    // Array keyed by "id": next segment is the element id.
    QJsonArray arr = cur.toArray();
    const QString& elemId = segments.at(1);
    for(int i = 0; i < arr.size(); ++i) {
      if(!arr.at(i).isObject()) {
        continue;
      }
      QJsonObject obj = arr.at(i).toObject();
      if(obj.value(QStringLiteral("id")).toString() == elemId) {
        if(segments.size() == 2) {
          if(value.isUndefined()) {
            arr.removeAt(i);
          } else {
            arr.replace(i, value);
          }
        } else {
          setJsonValueAtPath(obj, segments.mid(2), value);
          arr.replace(i, obj);
        }
        root.insert(key, arr);
        return;
      }
    }
    if(segments.size() == 2 && value.isObject()) {
      arr.append(value);
      root.insert(key, SyncSerializer::sortedById(arr));
    }
    return;
  }
  QJsonObject child = cur.isObject() ? cur.toObject() : QJsonObject{};
  setJsonValueAtPath(child, segments.mid(1), value);
  root.insert(key, child);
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
  if(!writeFileAtomic(root.filePath(QStringLiteral("events.json")), evBytes, error)) {
    return false;
  }
  const QByteArray metaBytes = serializeMeta(bundle.taskSeq);
  return writeFileAtomic(root.filePath(QStringLiteral("meta.json")), metaBytes, error);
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
  const QByteArray metaRaw = readFileBytes(root.filePath(QStringLiteral("meta.json")));
  if(!metaRaw.isEmpty()) {
    out.taskSeq = deserializeMeta(metaRaw);
  }
  return out;
}

BundleMergeResult mergeBundles(const SyncStateBundle& base, const SyncStateBundle& local, const SyncStateBundle& remote) {
  BundleMergeResult out;

  // High-water mark merge for task sequence counters.
  for(auto it = base.taskSeq.constBegin(); it != base.taskSeq.constEnd(); ++it) {
    out.merged.taskSeq.insert(it.key(), qMax(out.merged.taskSeq.value(it.key(), 1), it.value()));
  }
  for(auto it = local.taskSeq.constBegin(); it != local.taskSeq.constEnd(); ++it) {
    out.merged.taskSeq.insert(it.key(), qMax(out.merged.taskSeq.value(it.key(), 1), it.value()));
  }
  for(auto it = remote.taskSeq.constBegin(); it != remote.taskSeq.constEnd(); ++it) {
    out.merged.taskSeq.insert(it.key(), qMax(out.merged.taskSeq.value(it.key(), 1), it.value()));
  }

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
      QJsonObject lObj = localP.value(id);
      QJsonObject rObj = remoteP.value(id);
      resolveTaskCollisions(id, lObj, rObj, out.merged.taskSeq, out.conflicts);
      const MergeResult mr = JsonMerger::merge(baseP.value(id), lObj, rObj);
      mergedObj = mr.merged;
      for(MergeConflict c : mr.conflicts) {
        c.path = QStringLiteral("/profiles/%1%2").arg(id, c.path);
        out.conflicts.append(std::move(c));
      }
    } else {
      continue;
    }
    if(auto p = SyncSerializer::deserializeProfile(QJsonDocument(mergedObj).toJson(QJsonDocument::Compact))) {
      for(const Task& t : p->tasks) {
        bumpSeqFromId(out.merged.taskSeq, t.id);
      }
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

SyncStateBundle applyConflictChoices(const SyncStateBundle& base,
                                     const SyncStateBundle& local,
                                     const SyncStateBundle& remote,
                                     const QHash<QString, QString>& choices) {
  BundleMergeResult bm = mergeBundles(base, local, remote);
  if(choices.isEmpty()) {
    return bm.merged;
  }

  // Index merged/local/remote profiles & events as JSON objects for targeted patching.
  QHash<QString, QJsonObject> mergedP, remoteP;
  for(const Profile& p : bm.merged.profiles) {
    mergedP.insert(p.id, toJsonObj(SyncSerializer::serializeProfile(p)));
  }
  for(const Profile& p : remote.profiles) {
    remoteP.insert(p.id, toJsonObj(SyncSerializer::serializeProfile(p)));
  }
  QJsonObject mergedEv = toJsonObj(SyncSerializer::serializeEvents(bm.merged.events));
  const QJsonObject remoteEv = toJsonObj(SyncSerializer::serializeEvents(remote.events));

  for(const MergeConflict& c : bm.conflicts) {
    const QString side = choices.value(c.path, QStringLiteral("local"));
    if(side == QLatin1String("local") || c.path.endsWith(QLatin1String("/id"))) {
      continue;  // local already kept, and ID collisions already preserved both records
    }
    const QStringList segs = c.path.split(QLatin1Char('/'), Qt::SkipEmptyParts);
    if(segs.size() >= 3 && segs.at(0) == QLatin1String("profiles")) {
      const QString pid = segs.at(1);
      QJsonObject obj = mergedP.value(pid);
      const QStringList rel = segs.mid(2);
      if(side == QLatin1String("remote")) {
        setJsonValueAtPath(obj, rel, c.remoteValue);
      } else if(side == QLatin1String("both")) {
        if(c.localValue.isString() && c.remoteValue.isString()) {
          setJsonValueAtPath(obj, rel, c.localValue.toString() + QStringLiteral("\n---\n") + c.remoteValue.toString());
        } else if(rel.size() == 2 && c.remoteValue.isObject()) {
          // Keep both elements (e.g. edit-vs-delete or incompatible objects).
          QJsonObject clone = c.remoteValue.toObject();
          const QString oldId = clone.value(QStringLiteral("id")).toString();
          QSet<QString> existing;
          for(const QJsonValue& ev : obj.value(rel.at(0)).toArray()) {
            existing.insert(ev.toObject().value(QStringLiteral("id")).toString());
          }
          const QString newId = allocateFreeTaskId(oldId, existing, bm.merged.taskSeq);
          clone.insert(QStringLiteral("id"), newId);
          QJsonArray arr = obj.value(rel.at(0)).toArray();
          arr.append(clone);
          obj.insert(rel.at(0), SyncSerializer::sortedById(arr));
        }
      }
      mergedP.insert(pid, obj);
    } else if(segs.size() >= 2 && segs.at(0) == QLatin1String("events")) {
      const QStringList rel = segs.mid(1);
      if(side == QLatin1String("remote")) {
        setJsonValueAtPath(mergedEv, rel, c.remoteValue);
      } else if(side == QLatin1String("both") && c.localValue.isString() && c.remoteValue.isString()) {
        setJsonValueAtPath(mergedEv, rel, c.localValue.toString() + QStringLiteral("\n---\n") + c.remoteValue.toString());
      }
    }
    Q_UNUSED(remoteP);
    Q_UNUSED(remoteEv);
  }

  SyncStateBundle out;
  out.taskSeq = bm.merged.taskSeq;
  QStringList pids = mergedP.keys();
  std::sort(pids.begin(), pids.end());
  for(const QString& pid : pids) {
    if(auto p = SyncSerializer::deserializeProfile(QJsonDocument(mergedP.value(pid)).toJson(QJsonDocument::Compact))) {
      out.profiles.append(std::move(*p));
    }
  }
  out.events = SyncSerializer::deserializeEvents(QJsonDocument(mergedEv).toJson(QJsonDocument::Compact));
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
                         const QDateTime& now,
                         const QString& attachmentsDir,
                         bool forcePush,
                         const QString& authorName,
                         const QString& authorEmail) {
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
    resolveGitAuthor(gitExecutable, workDir, authorName, authorEmail);
    runGitCmd(gitExecutable, workDir, {QStringLiteral("remote"), QStringLiteral("add"), QStringLiteral("origin"), url});
  } else {
    // Keep git author aligned with user config / explicit setting.
    resolveGitAuthor(gitExecutable, workDir, authorName, authorEmail);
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

  const QString workAttachments = QDir(workDir).filePath(QStringLiteral("attachments"));
  const bool pulledAttachments = !attachmentsDir.isEmpty() && copyAttachmentsDir(workAttachments, attachmentsDir);

  const SyncStateBundle baseBundle = readBundleFromDir(baseDir);
  if(hasRemoteData && !forcePush) {
    const BundleMergeResult bm = mergeBundles(baseBundle, local, remoteBundle);
    res.merged = bm.merged;
    res.conflicts = bm.conflicts;
    // Detect if merged differs from local.
    const QByteArray localEv = SyncSerializer::serializeEvents(local.events);
    const QByteArray mergedEv = SyncSerializer::serializeEvents(res.merged.events);
    bool diff = (localEv != mergedEv) || (local.profiles.size() != res.merged.profiles.size()) || (local.taskSeq != res.merged.taskSeq) ||
                pulledAttachments;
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
    res.changed = pulledAttachments;
  }

  // When unresolved conflicts remain and the caller did not explicitly force
  // a push, stop BEFORE pushing over the remote or advancing baseDir.
  if(!res.conflicts.isEmpty() && !forcePush) {
    res.pushed = false;
    res.ok = true;
    res.summary = QStringLiteral("Conflicts detected (%1) — resolve before pushing").arg(res.conflicts.size());
    return res;
  }

  // Write merged state and push local attachments into workDir.
  QString writeErr;
  if(!writeBundleToDir(workDir, res.merged, &writeErr)) {
    res.error = writeErr;
    return res;
  }
  if(!attachmentsDir.isEmpty()) {
    copyAttachmentsDir(attachmentsDir, workAttachments);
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
