#pragma once

#include <QString>
#include <QStringList>
#include <QVector>

// Explicit, on-demand local Git repository discovery for zero-config onboarding.
// Never scans on startup without user action. Scans a bounded set of common
// developer project roots up to depth 2 and reports repositories not yet added,
// plus whether `gh` / `glab` CLIs are found on PATH.
namespace heap::git {

struct DiscoveredRepo {
  QString path;  // canonical clean path to repo worktree
  QString name;  // directory basename
};

struct EnvironmentProbe {
  QVector<DiscoveredRepo> repos;
  bool hasGit = false;
  bool hasGh = false;
  bool hasGlab = false;
};

// Scans `searchRoots` (depth 1..2, capped at `maxRepos`) for directories
// containing a `.git` folder or file (worktrees/submodules). Skips paths in
// `alreadyWatched`.
QVector<DiscoveredRepo> discoverGitRepos(const QStringList& searchRoots, const QStringList& alreadyWatched = {}, int maxRepos = 24);

// Returns standard developer project roots under `homeDir` that exist on disk.
QStringList defaultDevRoots(const QString& homeDir);

// Runs a bounded discovery under default roots + checks git/gh/glab on PATH.
EnvironmentProbe probeLocalDevEnvironment(const QStringList& alreadyWatched = {});

}  // namespace heap::git
