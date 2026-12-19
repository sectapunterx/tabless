#include "update/UpdateInstall.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QStandardPaths>
#include <QStringList>

#include <cstdio>

#ifdef Q_OS_UNIX
#include <sys/stat.h>

#include <unistd.h>
#endif

namespace heap::update {

namespace {

constexpr auto kOutcomeFile = "outcome.txt";
constexpr int kToolTimeoutMs = 2 * 60 * 1000;

QString outcomePath() {
  return QDir(updateWorkDir()).filePath(QLatin1String(kOutcomeFile));
}

bool writeOutcome(const QByteArray& text) {
  QFile f(outcomePath());
  return f.open(QIODevice::WriteOnly | QIODevice::Truncate) && f.write(text) == text.size();
}

// Whether heap could write into `dir`: a real write, since on Windows the
// permission bits QFileInfo reads say little about the folder's ACL.
bool canWriteInto(const QString& dir) {
  QFile probe(QDir(dir).filePath(QStringLiteral(".heap-write-probe-%1").arg(QCoreApplication::applicationPid())));
  if(!probe.open(QIODevice::WriteOnly)) {
    return false;
  }
  probe.close();
  probe.remove();
  return true;
}

// The file about to be installed is still the one that was checked.
bool stillVerified(const QString& file, const QString& sha256, QString& error) {
  if(sha256.isEmpty() || sha256OfFile(file).compare(sha256, Qt::CaseInsensitive) != 0) {
    error = QStringLiteral("the downloaded update changed after it was checked");
    return false;
  }
  return true;
}

// Run a tool to the end. False, and why, if it did not exit cleanly.
bool runTool(const QString& program, const QStringList& args, QString& error) {
  QProcess p;
  p.setProcessChannelMode(QProcess::MergedChannels);
  p.start(program, args);
  if(!p.waitForStarted() || !p.waitForFinished(kToolTimeoutMs)) {
    error = QStringLiteral("%1: %2").arg(program, p.errorString());
    p.kill();
    return false;
  }
  if(p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0) {
    error = QStringLiteral("%1 failed: %2").arg(program, QString::fromUtf8(p.readAll()).trimmed());
    return false;
  }
  return true;
}

// A shell that waits for heap to quit, then runs `then` with "$1"/"$2"
// standing for `a`/`b` — arguments, so no path ever needs quoting.
bool startAfterQuit(const QString& then, const QString& a, const QString& b) {
  const QString script =
      QStringLiteral("while kill -0 %1 2>/dev/null; do sleep 0.2; done; %2").arg(QCoreApplication::applicationPid()).arg(then);
  return QProcess::startDetached(QStringLiteral("/bin/sh"), {QStringLiteral("-c"), script, QStringLiteral("sh"), a, b});
}

bool installWindows(PackageKind kind, const QString& package, const QString& sha256, QString& error) {
  const QString appDir = QCoreApplication::applicationDirPath();
  const QString helper = QDir(appDir).filePath(QStringLiteral("tabless-updater.exe"));
  if(!QFileInfo::exists(helper)) {
    error = QStringLiteral("tabless-updater.exe is missing next to tabless.exe");
    return false;
  }
  // It must not run from the folder it is about to replace.
  const QString copy = QDir(updateWorkDir()).filePath(QStringLiteral("tabless-updater.exe"));
  QFile::remove(copy);
  if(!QFile::copy(helper, copy)) {
    error = QStringLiteral("could not copy tabless-updater.exe to %1").arg(updateWorkDir());
    return false;
  }
  QFile::remove(outcomePath());
  const QStringList args = {
      QStringLiteral("--pid"),
      QString::number(QCoreApplication::applicationPid()),
      QStringLiteral("--mode"),
      kind == PackageKind::WindowsSetup ? QStringLiteral("setup") : QStringLiteral("portable"),
      QStringLiteral("--package"),
      QDir::toNativeSeparators(package),
      QStringLiteral("--target"),
      QDir::toNativeSeparators(appDir),
      QStringLiteral("--exe"),
      QDir::toNativeSeparators(QCoreApplication::applicationFilePath()),
      QStringLiteral("--result"),
      QDir::toNativeSeparators(outcomePath()),
      // The helper locks the package and checks this itself before running it.
      QStringLiteral("--sha256"),
      sha256,
  };
  if(!QProcess::startDetached(copy, args, updateWorkDir())) {
    error = QStringLiteral("could not start tabless-updater.exe");
    return false;
  }
  return true;
}

bool installMac(const QString& package, const QString& sha256, QString& error) {
  if(!stillVerified(package, sha256, error)) {
    return false;
  }
  // .../heap.app/Contents/MacOS → .../heap.app
  const QString bundle = QDir::cleanPath(QCoreApplication::applicationDirPath() + QStringLiteral("/../.."));
  const QString parent = QFileInfo(bundle).absolutePath();
  const QString mount = QDir(updateWorkDir()).filePath(QStringLiteral("mnt"));
  QDir().mkpath(mount);
  if(!runTool(QStringLiteral("hdiutil"),
              {QStringLiteral("attach"),
               QStringLiteral("-nobrowse"),
               QStringLiteral("-readonly"),
               QStringLiteral("-noautoopen"),
               QStringLiteral("-mountpoint"),
               mount,
               package},
              error)) {
    return false;
  }
  const QStringList apps = QDir(mount).entryList({QStringLiteral("*.app")}, QDir::Dirs);
  const QString fresh = QDir(parent).filePath(QStringLiteral(".heap-update-new.app"));
  const QString aside = QDir(parent).filePath(QStringLiteral(".heap-update-old.app"));
  QDir(fresh).removeRecursively();
  QDir(aside).removeRecursively();
  bool copied = false;
  if(apps.isEmpty()) {
    error = QStringLiteral("the disk image holds no app");
  } else {
    // ditto keeps the bundle's signature, symlinks and attributes intact.
    copied = runTool(QStringLiteral("ditto"), {QDir(mount).filePath(apps.first()), fresh}, error);
  }
  QString ignored;
  runTool(QStringLiteral("hdiutil"), {QStringLiteral("detach"), mount, QStringLiteral("-quiet")}, ignored);
  if(!copied) {
    QDir(fresh).removeRecursively();
    return false;
  }
  // The running bundle can be renamed: the process keeps its open files.
  if(!QDir().rename(bundle, aside)) {
    error = QStringLiteral("could not move %1 aside").arg(bundle);
    QDir(fresh).removeRecursively();
    return false;
  }
  // The bundle takes the image's name when the product was renamed
  // (lowkey.app → Tabless.app), unless something else already has it.
  QString target = bundle;
  const QString renamed = QDir(parent).filePath(apps.first());
  if(renamed.compare(bundle, Qt::CaseInsensitive) != 0 && !QFileInfo::exists(renamed)) {
    target = renamed;
  }
  if(!QDir().rename(fresh, target)) {
    error = QStringLiteral("could not put the new Tabless.app in place");
    QDir().rename(aside, bundle);
    QDir(fresh).removeRecursively();
    return false;
  }
  writeOutcome("ok\n");
  if(!startAfterQuit(QStringLiteral("rm -rf \"$1\"; open \"$2\""), aside, target)) {
    error = QStringLiteral("could not schedule the restart");
    return false;
  }
  return true;
}

bool installAppImage(const QString& package, const QString& sha256, QString& error) {
  const QString target = qEnvironmentVariable("APPIMAGE");
  const QString part = QFileInfo(target).absolutePath() + QStringLiteral("/.heap-update.AppImage.part");
  QFile::remove(part);
  if(!QFile::copy(package, part)) {
    error = QStringLiteral("could not write next to %1").arg(target);
    return false;
  }
  QFile::setPermissions(part,
                        QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner | QFileDevice::ReadGroup |
                            QFileDevice::ExeGroup | QFileDevice::ReadOther | QFileDevice::ExeOther);
  // The copy is what gets renamed into place: it is the one checked.
  if(!stillVerified(part, sha256, error)) {
    QFile::remove(part);
    return false;
  }
  // rename(2) replaces the file in one step; the running AppImage keeps its
  // mounted copy of the old one.
  if(std::rename(QFile::encodeName(part).constData(), QFile::encodeName(target).constData()) != 0) {
    error = QStringLiteral("could not replace %1").arg(target);
    QFile::remove(part);
    return false;
  }
  writeOutcome("ok\n");
  if(!startAfterQuit(QStringLiteral("exec \"$1\""), target, QString())) {
    error = QStringLiteral("could not schedule the restart");
    return false;
  }
  return true;
}

}  // namespace

QString updateWorkDir() {
  const QString cache = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
  if(cache.isEmpty()) {
    return {};
  }
  const QString dir = QDir(cache).filePath(QStringLiteral("update"));
  if(!QDir().mkpath(dir)) {
    return {};
  }
  QFile::setPermissions(dir, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
#ifdef Q_OS_UNIX
  // Only a real folder of this user's that nobody else can write into.
  struct stat st{};
  const QByteArray native = QFile::encodeName(dir);
  if(lstat(native.constData(), &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != geteuid() || (st.st_mode & (S_IWGRP | S_IWOTH)) != 0) {
    return {};
  }
#endif
  return dir;
}

PackageEnv currentPackageEnv() {
  PackageEnv env;
  env.appDir = QCoreApplication::applicationDirPath();
#if defined(Q_OS_WIN)
  env.os = QStringLiteral("windows");
  env.hasUninstaller = QFileInfo::exists(QDir(env.appDir).filePath(QStringLiteral("unins000.exe")));
  // heap-portable.txt is what a 0.7.x zip unpacked; an update keeps it.
  env.hasPortableMarker = QFileInfo::exists(QDir(env.appDir).filePath(QStringLiteral("tabless-portable.txt"))) ||
                          QFileInfo::exists(QDir(env.appDir).filePath(QStringLiteral("lowkey-portable.txt"))) ||
                          QFileInfo::exists(QDir(env.appDir).filePath(QStringLiteral("heap-portable.txt")));
  env.writable = canWriteInto(env.appDir);
#elif defined(Q_OS_MACOS)
  env.os = QStringLiteral("macos");
  env.writable = canWriteInto(QDir::cleanPath(env.appDir + QStringLiteral("/../../..")));
#else
  env.os = QStringLiteral("linux");
  env.appImage = qEnvironmentVariable("APPIMAGE");
  env.sandboxed = runningInFlatpak() || qEnvironmentVariableIsSet("SNAP");
  env.writable = !env.appImage.isEmpty() && canWriteInto(QFileInfo(env.appImage).absolutePath());
#endif
  return env;
}

bool startInstall(PackageKind kind, const QString& package, const QString& sha256, QString& error) {
  if(updateWorkDir().isEmpty()) {
    error = QStringLiteral("no private folder for the update");
    return false;
  }
  switch(kind) {
    case PackageKind::WindowsSetup:
    case PackageKind::WindowsPortable:
      return installWindows(kind, package, sha256, error);
    case PackageKind::MacApp:
      return installMac(package, sha256, error);
    case PackageKind::LinuxAppImage:
      return installAppImage(package, sha256, error);
    case PackageKind::None:
      break;
  }
  error = QStringLiteral("this copy of Tabless is not updated from inside the app");
  return false;
}

InstallOutcome parseInstallOutcome(const QByteArray& text) {
  InstallOutcome out;
  const QByteArray t = text.trimmed();
  if(t.isEmpty()) {
    return out;
  }
  out.present = true;
  out.ok = t == "ok";
  if(!out.ok) {
    const qsizetype nl = t.indexOf('\n');
    out.error = nl >= 0 ? QString::fromUtf8(t.mid(nl + 1)).trimmed() : QString::fromUtf8(t);
  }
  return out;
}

InstallOutcome takeInstallOutcome() {
  if(updateWorkDir().isEmpty()) {
    return {};
  }
  QFile f(outcomePath());
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  const InstallOutcome out = parseInstallOutcome(f.readAll());
  f.close();
  f.remove();
  // The package and the helper's copy are spent once heap has restarted.
  const QDir dir(updateWorkDir());
  for(const QFileInfo& fi : dir.entryInfoList(QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot)) {
    if(fi.isDir()) {
      QDir(fi.absoluteFilePath()).removeRecursively();
    } else {
      QFile::remove(fi.absoluteFilePath());
    }
  }
  return out;
}

}  // namespace heap::update
