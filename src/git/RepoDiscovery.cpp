#include "git/RepoDiscovery.h"

#include <QDir>
#include <QFileInfo>
#include <QSet>
#include <QStandardPaths>

namespace heap::git {

namespace {

bool isGitRoot(const QString& dirPath) {
  const QFileInfo gitEntry(QDir(dirPath).filePath(QStringLiteral(".git")));
  return gitEntry.exists();
}

QString normPath(const QString& p) {
  const QString clean = QDir::cleanPath(QDir::fromNativeSeparators(p));
#ifdef Q_OS_WIN
  return clean.toLower();
#else
  return clean;
#endif
}

bool skipDirName(const QString& name) {
  if(name.isEmpty() || name.startsWith(QLatin1Char('.'))) {
    return true;
  }
  static const QSet<QString> kSkip = {QStringLiteral("node_modules"),
                                      QStringLiteral("build"),
                                      QStringLiteral("dist"),
                                      QStringLiteral("target"),
                                      QStringLiteral("vendor"),
                                      QStringLiteral("venv"),
                                      QStringLiteral("__pycache__")};
  return kSkip.contains(name.toLower());
}

}  // namespace

QStringList defaultDevRoots(const QString& homeDir) {
  if(homeDir.isEmpty()) {
    return {};
  }
  const QDir home(homeDir);
  static const QStringList kCandidates = {QStringLiteral("Projects"),
                                          QStringLiteral("projects"),
                                          QStringLiteral("CLionProjects"),
                                          QStringLiteral("IdeaProjects"),
                                          QStringLiteral("WebstormProjects"),
                                          QStringLiteral("PycharmProjects"),
                                          QStringLiteral("GolandProjects"),
                                          QStringLiteral("RiderProjects"),
                                          QStringLiteral("dev"),
                                          QStringLiteral("Dev"),
                                          QStringLiteral("src"),
                                          QStringLiteral("code"),
                                          QStringLiteral("Code"),
                                          QStringLiteral("repos"),
                                          QStringLiteral("Repos"),
                                          QStringLiteral("workspace"),
                                          QStringLiteral("work"),
                                          QStringLiteral("source/repos")};
  QStringList out;
  QSet<QString> seen;
  for(const QString& rel : kCandidates) {
    const QString full = QDir::cleanPath(home.filePath(rel));
    const QString key = normPath(full);
    if(seen.contains(key)) {
      continue;
    }
    if(QFileInfo(full).isDir()) {
      seen.insert(key);
      out << full;
    }
  }
  return out;
}

QVector<DiscoveredRepo> discoverGitRepos(const QStringList& searchRoots, const QStringList& alreadyWatched, int maxRepos) {
  QVector<DiscoveredRepo> out;
  if(maxRepos <= 0) {
    return out;
  }
  QSet<QString> seen;
  for(const QString& w : alreadyWatched) {
    seen.insert(normPath(w));
  }

  auto record = [&](const QString& path) {
    const QString clean = QDir::cleanPath(path);
    const QString key = normPath(clean);
    if(seen.contains(key)) {
      return;
    }
    seen.insert(key);
    out.append(DiscoveredRepo{clean, QFileInfo(clean).fileName()});
  };

  for(const QString& root : searchRoots) {
    if(out.size() >= maxRepos) {
      break;
    }
    QDir rootDir(root);
    if(!rootDir.exists()) {
      continue;
    }
    if(isGitRoot(root)) {
      record(root);
      continue;
    }
    const QFileInfoList level1 = rootDir.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for(const QFileInfo& fi1 : level1) {
      if(out.size() >= maxRepos) {
        break;
      }
      if(skipDirName(fi1.fileName())) {
        continue;
      }
      if(isGitRoot(fi1.absoluteFilePath())) {
        record(fi1.absoluteFilePath());
        continue;
      }
      // Depth 2 (e.g. ~/code/org/repo)
      const QFileInfoList level2 = QDir(fi1.absoluteFilePath()).entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
      for(const QFileInfo& fi2 : level2) {
        if(out.size() >= maxRepos) {
          break;
        }
        if(skipDirName(fi2.fileName())) {
          continue;
        }
        if(isGitRoot(fi2.absoluteFilePath())) {
          record(fi2.absoluteFilePath());
        }
      }
    }
  }
  return out;
}

EnvironmentProbe probeLocalDevEnvironment(const QStringList& alreadyWatched) {
  EnvironmentProbe probe;
  probe.hasGit = !QStandardPaths::findExecutable(QStringLiteral("git")).isEmpty();
  probe.hasGh = !QStandardPaths::findExecutable(QStringLiteral("gh")).isEmpty();
  probe.hasGlab = !QStandardPaths::findExecutable(QStringLiteral("glab")).isEmpty();
  probe.repos = discoverGitRepos(defaultDevRoots(QDir::homePath()), alreadyWatched);
  return probe;
}

}  // namespace heap::git
