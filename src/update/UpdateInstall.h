#pragma once

#include "update/Updater.h"

#include <QString>

#include <functional>

// Putting a downloaded, checksum-verified update in place (APP-125).
//
// Windows: Tabless copies tabless-updater.exe to its work folder and starts it. It
//   waits for Tabless to quit, runs the installer silently (setup) or unpacks
//   the zip over the folder (portable), and starts Tabless again.
// macOS: a detached copy of this process prepares and swaps the bundles
//   after exit. The new GUI confirms its launch before the old copy is removed.
// Linux: replace the AppImage and restart it after the process quits.
//
// The caller quits right after InstallPlan::start returns true.
namespace heap::update {

// The running copy of Tabless, as detectPackageKind() needs it.
PackageEnv currentPackageEnv();

// Where downloads and the outcome file live: <cache>/update, this user's own
// (0700 where modes mean something). Empty when it cannot be made safe — a
// symlink, someone else's, open to others: nothing is downloaded then. It
// used to be <temp>/heap-update, which on Linux is the shared /tmp: anyone on
// the machine could make it first and swap the AppImage after the check.
QString updateWorkDir();

// Preparing and verifying hundreds of MiB runs on a worker before the final
// workspace save. Only call start on a successful save. Discarding the plan
// releases any private staging area.
struct InstallPlan {
  std::function<bool(QString&)> start;
  QString error;
  bool mismatch = false;
};

InstallPlan prepareInstall(PackageKind kind, const QString& package, const QString& sha256, const QString& appImage);

#ifdef Q_OS_MACOS
// Called before the single-instance lock. A regular start records its
// bundle identity and returns -1. No command-line update entry point.
int runMacUpgradeIfRequested(int& argc, char** argv);
#endif

// What the install a previous run started came to. Read once: the outcome
// file is removed, so the next start does not report it again.
struct InstallOutcome {
  bool present = false;
  bool ok = false;
  QString error;
};

InstallOutcome takeInstallOutcome();

#ifdef Q_OS_WIN
// Only the redirector from the official 0.13.10 portable ZIP is eligible.
bool retirePortableLauncher(const QString& appDir);
#endif

// Parse an outcome file's text ("ok" / "error\n<why>"). Pure — unit-tested.
InstallOutcome parseInstallOutcome(const QByteArray& text);

}  // namespace heap::update
