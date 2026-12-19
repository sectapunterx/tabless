#pragma once

#include "update/Updater.h"

#include <QString>

// Putting a downloaded, checksum-verified update in place (APP-125).
//
// Windows: heap copies heap-updater.exe to its work folder and starts it; it
//   waits for heap to quit, runs the new installer silently (setup) or unpacks
//   the zip over the folder (portable), and starts heap again.
// macOS / Linux: a running program's files can be replaced there, so heap
//   swaps heap.app (from the dmg) or the AppImage itself, then leaves a shell
//   waiting for it to quit to start the new one.
//
// Either way the caller quits right after startInstall() returns true.
namespace heap::update {

// The running copy of heap, as detectPackageKind() needs it.
PackageEnv currentPackageEnv();

// Where downloads and the outcome file live: <cache>/update, this user's own
// (0700 where modes mean something). Empty when it cannot be made safe — a
// symlink, someone else's, open to others: nothing is downloaded then. It
// used to be <temp>/heap-update, which on Linux is the shared /tmp: anyone on
// the machine could make it first and swap the AppImage after the check.
QString updateWorkDir();

// Start installing `package`, whose SHA-256 was checked against SHA256SUMS
// and came to `sha256` (hex). The installing side checks it again on the file
// it installs: the Windows helper on the handle it keeps the file locked
// with, the AppImage on the copy it renames into place, the dmg right before
// it is mounted. Returns false, and why, if nothing was started; heap keeps
// running then.
bool startInstall(PackageKind kind, const QString& package, const QString& sha256, QString& error);

// What the install a previous run started came to. Read once: the outcome
// file is removed, so the next start does not report it again.
struct InstallOutcome {
  bool present = false;
  bool ok = false;
  QString error;
};

InstallOutcome takeInstallOutcome();

// Parse an outcome file's text ("ok" / "error\n<why>"). Pure — unit-tested.
InstallOutcome parseInstallOutcome(const QByteArray& text);

}  // namespace heap::update
