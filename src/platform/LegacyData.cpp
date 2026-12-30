#include "platform/Brand.h"
#include "platform/LegacyData.h"
#include "storage/LocalReset.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QLockFile>
#include <QSaveFile>
#include <QTemporaryDir>

#include <ranges>
#include <utility>

namespace heap::platform::legacy {

namespace {

const QString kState = QStringLiteral("state.json");

bool isLockFile(const QString& name) {
  return name.endsWith(QLatin1String(".lock")) || name.endsWith(QLatin1String(".lock.rmlock"));
}

// True while an old install holds the old folder's lock: copying then could
// catch a state.json half-way through a save, and the old app would go on
// writing to a folder nobody reads any more.
bool legacyRunning(const QString& legacyDir) {
  for(const heap::brand::Legacy& l : heap::brand::kLegacy) {
    QLockFile lock(QDir(legacyDir).filePath(QLatin1String(l.lockFile)));
    lock.setStaleLockTime(0);
    if(lock.tryLock(0)) {
      lock.unlock();
    } else if(lock.error() == QLockFile::LockFailedError) {
      return true;
    }
  }
  return false;
}

bool isMarker(const QString& rel) {
  if(rel == QLatin1String(heap::brand::kMovedMarker)) {
    return true;
  }
  for(const heap::brand::Legacy& l : heap::brand::kLegacy) {
    if(l.movedMarker != nullptr && rel == QLatin1String(l.movedMarker)) {
      return true;
    }
  }
  return false;
}

// Moved once already — to Tabless, or (a heap folder) to lowkey before. A
// new folder losing its state.json later (wiped by hand) is not a reason to
// bring the old one back.
bool alreadyMoved(const QString& legacyDir) {
  const QDir dir(legacyDir);
  if(QFileInfo::exists(dir.filePath(QLatin1String(heap::brand::kMovedMarker)))) {
    return true;
  }
  for(const heap::brand::Legacy& l : heap::brand::kLegacy) {
    if(l.movedMarker != nullptr && QFileInfo::exists(dir.filePath(QLatin1String(l.movedMarker)))) {
      return true;
    }
  }
  return false;
}

// "lowkey" for …/lowkey/lowkey: the folder's own name.
QString nameOf(const QString& legacyDir) {
  return QFileInfo(QDir::cleanPath(legacyDir)).fileName();
}

bool isLink(const QFileInfo& item) {
  return item.isSymLink() || item.isAlias() || item.isShortcut() || item.isJunction();
}

bool alreadyInitialized(const QString& path) {
  const QDir folder(path);
  const QFileInfo identity(folder.filePath(QString::fromLatin1(heap::storage::kCredentialScopeFile)));
  // Losing state.json after an intentional reset is not a request to import
  // an old installation or to adopt the stable channel's credentials again.
  return folder.exists(kState) || identity.exists() || isLink(identity) || !heap::storage::interruptedReset(path).isEmpty();
}

bool fail(MoveResult* result, const QString& path) {
  result->kind = MoveKind::Failed;
  result->error = QStringLiteral("could not safely copy %1").arg(QDir::toNativeSeparators(path));
  return false;
}

bool sameBytes(const QString& first, const QString& second) {
  QFile a(first);
  QFile b(second);
  if(!a.open(QIODevice::ReadOnly) || !b.open(QIODevice::ReadOnly) || a.size() != b.size()) {
    return false;
  }
  while(!a.atEnd()) {
    const auto part = a.read(65536);
    if(part.isEmpty() || b.read(part.size()) != part) {
      return false;
    }
  }
  return b.atEnd() && a.error() == QFile::NoError && b.error() == QFile::NoError;
}

bool copyTree(const QDir& source, const QDir& staging, bool channel, QStringList* files, MoveResult* r) {
  QStringList pending{QString()};
  while(!pending.isEmpty()) {
    const auto parent = pending.takeFirst();
    const QDir dir(source.filePath(parent));
    const auto entries = dir.entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot);
    for(const auto& entry : entries) {
      const auto name = entry.fileName();
      const auto relative = parent.isEmpty() ? name : parent + QLatin1Char('/') + name;
      if((!entry.isDir() && isLockFile(name)) || isMarker(relative) || (channel && relative == QLatin1String("session.open")) ||
         relative.startsWith(QLatin1String(".tabless-residue-"))) {
        continue;
      }
      if(isLink(entry) || !entry.isReadable() || entry.canonicalFilePath() != entry.absoluteFilePath() ||
         relative.startsWith(QLatin1String(".tabless-reset-"))) {
        return fail(r, entry.absoluteFilePath());
      }
      if(entry.isDir()) {
        pending.append(relative);
        continue;
      }
      if(!entry.isFile() || !staging.mkpath(parent.isEmpty() ? QStringLiteral(".") : parent) ||
         !QFile::copy(entry.absoluteFilePath(), staging.filePath(relative))) {
        return fail(r, entry.absoluteFilePath());
      }
      files->append(relative);
      ++r->files;
    }
  }
  const auto scope = QString::fromLatin1(heap::storage::kCredentialScopeFile);
  if(!files->removeOne(kState) || !heap::storage::interruptedReset(source.path()).isEmpty() ||
     source.exists(scope) != staging.exists(scope) ||
     (source.exists(scope) && !sameBytes(source.filePath(scope), staging.filePath(scope)))) {
    return fail(r, source.path());
  }
  if(files->removeOne(scope)) {
    files->append(scope);
  }
  files->append(kState);
  return true;
}

bool safeTarget(const QDir& dest, const QString& relative) {
  if(isLink(QFileInfo(dest.absolutePath())) || dest.canonicalPath() != dest.absolutePath()) {
    return false;
  }
  QDir parent = dest;
  const auto parts = relative.split(QLatin1Char('/'));
  for(qsizetype i = 0; i < parts.size(); ++i) {
    const QFileInfo entry(parent.filePath(parts.at(i)));
    if(isLink(entry)) {
      return false;
    }
    if(!entry.exists()) {
      return true;
    }
    if(entry.canonicalFilePath() != entry.absoluteFilePath()) {
      return false;
    }
    if(i + 1 == parts.size()) {
      return entry.isFile();
    }
    if(!entry.isDir() || !parent.cd(parts.at(i))) {
      return false;
    }
  }
  return false;
}

bool mergeIntoExisting(const QDir& dest, const QDir& staging, const QStringList& files, MoveResult* r) {
  // A prior launch can have written logs. Never overwrite them and never
  // silently bind the old state's attachment IDs to different local files.
  QStringList pending;
  for(const auto& relative : files) {
    if(!safeTarget(dest, relative)) {
      return fail(r, dest.filePath(relative));
    }
    if(!dest.exists(relative)) {
      pending.append(relative);
    } else if(relative == kState ||
              (!relative.startsWith(QLatin1String("logs/")) && !sameBytes(staging.filePath(relative), dest.filePath(relative)))) {
      return fail(r, dest.filePath(relative));
    }
  }
  QStringList installed;
  for(const auto& relative : std::as_const(pending)) {
    const auto path = dest.filePath(relative);
    const bool ready = safeTarget(dest, relative) && QDir().mkpath(QFileInfo(path).absolutePath()) && safeTarget(dest, relative);
    if(!ready || !(relative == kState ? QDir().rename(staging.filePath(relative), path) : QFile::copy(staging.filePath(relative), path))) {
      fail(r, path);
      for(const auto& name : std::views::reverse(std::as_const(installed))) {
        const auto copied = dest.filePath(name);
        if(!safeTarget(dest, name) || !sameBytes(staging.filePath(name), copied) || !QFile::remove(copied)) {
          r->error += QStringLiteral("\nCheck the remaining files in %1").arg(QDir::toNativeSeparators(dest.path()));
          break;
        }
      }
      return false;
    }
    installed.append(relative);
  }
  return true;
}

bool copyInto(const QString& newDir, const QString& fromDir, MoveResult* r, bool channel = false) {
  const QFileInfo source(fromDir);
  const QFileInfo target(newDir);
  if(isLink(source) || !source.isDir() || !source.isReadable() || isLink(target) || isLink(QFileInfo(target.absolutePath())) ||
     !QDir().mkpath(target.absolutePath())) {
    return fail(r, newDir);
  }
  const auto root = source.canonicalFilePath();
  const auto destination = QDir(target.absolutePath()).canonicalPath();
  if(root.isEmpty() || destination.isEmpty() || root == destination || destination.startsWith(root + QLatin1Char('/'))) {
    return fail(r, newDir);
  }
  // An old fixed sibling path ending in ".moving" can belong to the user.
  // Only a directory newly allocated by this invocation may be cleaned up.
  QTemporaryDir staging(target.absoluteFilePath() + QStringLiteral(".moving-XXXXXX"));
  if(!staging.isValid()) {
    return fail(r, target.absolutePath());
  }
  QStringList files;
  if(!copyTree(QDir(root), QDir(staging.path()), channel, &files, r)) {
    return false;
  }
  if(!target.exists()) {
    if(!QDir().rename(staging.path(), target.absoluteFilePath())) {
      return fail(r, newDir);
    }
    staging.setAutoRemove(false);
    return true;
  }
  const QFileInfo existing(newDir);
  if(isLink(existing) || !existing.isDir() || existing.canonicalFilePath().isEmpty() || alreadyInitialized(newDir)) {
    return fail(r, newDir);
  }
  return mergeIntoExisting(QDir(existing.canonicalFilePath()), QDir(staging.path()), files, r);
}

}  // namespace

QStringList legacyDirsFor(const QString& newDir) {
  // By the string, not QDir::cdUp(): on a first launch the new folder does
  // not exist yet, and cdUp() refuses to leave a folder that is not there.
  QStringList parts = QDir::cleanPath(QDir(newDir).absolutePath()).split(QLatin1Char('/'));
  if(parts.size() < 3 || parts.at(parts.size() - 1).compare(QLatin1String(heap::brand::kName), Qt::CaseInsensitive) != 0 ||
     parts.at(parts.size() - 2).compare(QLatin1String(heap::brand::kName), Qt::CaseInsensitive) != 0) {
    return {};
  }
  QStringList dirs;
  for(const heap::brand::Legacy& l : heap::brand::kLegacy) {
    parts[parts.size() - 1] = QLatin1String(l.name);
    parts[parts.size() - 2] = QLatin1String(l.name);
    dirs.append(parts.join(QLatin1Char('/')));
  }
  return dirs;
}

MoveResult moveLegacyData(const QString& newDir, const QString& legacyDir) {
  MoveResult r;
  r.from = legacyDir;
  r.to = newDir;
  r.legacyName = nameOf(legacyDir);
  if(legacyDir.isEmpty() || alreadyInitialized(newDir) || !QFileInfo::exists(QDir(legacyDir).filePath(kState))) {
    return r;
  }
  if(alreadyMoved(legacyDir)) {
    return r;
  }
  if(isLink(QFileInfo(legacyDir)) || isLink(QFileInfo(QFileInfo(legacyDir).absolutePath()))) {
    fail(&r, legacyDir);
    return r;
  }
  if(legacyRunning(legacyDir)) {
    r.kind = MoveKind::Busy;
    return r;
  }

  if(!copyInto(newDir, legacyDir, &r)) {
    return r;
  }

  QSaveFile marker(QDir(legacyDir).filePath(QLatin1String(heap::brand::kMovedMarker)));
  if(marker.open(QIODevice::WriteOnly)) {
    marker.write(QStringLiteral("%1 is now Tabless. On %2 everything in this folder was copied to\n%3\n"
                                "and Tabless works from there. This folder is kept as it was; you can delete it once\n"
                                "you no longer need to go back to %1.\n")
                     .arg(r.legacyName, QDateTime::currentDateTime().toString(Qt::ISODate), QDir::toNativeSeparators(newDir))
                     .toUtf8());
    marker.commit();
  }
  r.kind = MoveKind::Moved;
  return r;
}

MoveResult moveLegacyData(const QString& newDir) {
  for(const QString& dir : legacyDirsFor(newDir)) {
    MoveResult r = moveLegacyData(newDir, dir);
    if(r.kind != MoveKind::NothingToDo) {
      return r;
    }
  }
  MoveResult none;
  none.to = newDir;
  return none;
}

QString stableDirFor(const QString& channelDir) {
  QStringList parts = QDir::cleanPath(QDir(channelDir).absolutePath()).split(QLatin1Char('/'));
  const QString prefix = QLatin1String(heap::brand::kName) + QLatin1Char('-');
  if(parts.size() < 3 || !parts.at(parts.size() - 1).startsWith(prefix, Qt::CaseInsensitive) ||
     parts.at(parts.size() - 2).compare(QLatin1String(heap::brand::kName), Qt::CaseInsensitive) != 0) {
    return {};
  }
  parts[parts.size() - 1] = QLatin1String(heap::brand::kName);
  return parts.join(QLatin1Char('/'));
}

MoveResult copyStableData(const QString& channelDir) {
  MoveResult r;
  r.from = stableDirFor(channelDir);
  r.to = channelDir;
  r.legacyName = QLatin1String(heap::brand::kName);
  if(r.from.isEmpty() || alreadyInitialized(channelDir) || !QFileInfo::exists(QDir(r.from).filePath(kState))) {
    return r;
  }
  if(!copyInto(channelDir, r.from, &r, true)) {
    return r;
  }
  r.kind = MoveKind::Moved;
  return r;
}

}  // namespace heap::platform::legacy
