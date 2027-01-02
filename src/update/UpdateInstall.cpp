#include "update/MacUpgrade.h"
#include "update/UpdateInstall.h"
#include "updater/InstallNotice.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>
#include <QTemporaryDir>
#ifdef Q_OS_WIN
#include <QThreadPool>
#endif
#ifdef Q_OS_MACOS
#include "platform/Brand.h"
#include "platform/Paths.h"

#include <QElapsedTimer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
#include <QProcessEnvironment>
#include <QThread>
#include <QUuid>

#include <cerrno>

#include <signal.h>
#include <stdio.h>
#endif

#include <cstdio>
#include <memory>

#ifdef Q_OS_UNIX
#include <sys/stat.h>

#include <unistd.h>
#endif

namespace heap::update {

namespace notice = heap::updater::notice;

namespace mac {

namespace {
QString pendingLaunch(const QString& work, const QString& identity) {
  return QDir(work).filePath(QStringLiteral("launch-") + identity);
}
}  // namespace

bool confirmLaunch(const QString& work, const QString& started, const QString& current) {
  if(work.isEmpty() || started != current || !isPlainAssetName(started)) {
    return false;
  }
  const auto pending = pendingLaunch(work, started);
  const QFileInfo marker(pending);
  return marker.isFile() && !marker.isSymLink() && QFile::rename(pending, pending + QStringLiteral(".ok"));
}

Launch finishLaunch(const QString& work, const QString& identity, bool stillRunning) {
  if(work.isEmpty() || !isPlainAssetName(identity)) {
    return Launch::Pending;
  }
  // Race the GUI's rename with removal. Never roll back a claimed launch.
  const auto pending = pendingLaunch(work, identity);
  if(!QFile::remove(pending)) {
    return QFile::remove(pending + QStringLiteral(".ok")) ? Launch::Ready : Launch::Pending;
  }
  return stillRunning ? Launch::Pending : Launch::Exited;
}

QStringList launchArguments(const QString& bundle, const QString& dataDir, bool skipUpdates, bool wait) {
  QStringList args{QStringLiteral("-n")};
  if(wait) {
    args << QStringLiteral("-W");
  }
  args << bundle;
  if(!dataDir.isEmpty() || skipUpdates) {
    args << QStringLiteral("--args");
    if(!dataDir.isEmpty()) {
      args << QStringLiteral("--data-dir") << dataDir;
    }
    if(skipUpdates) {
      args << QStringLiteral("--no-update-check");
    }
  }
  return args;
}

QString replace(const QString& installed, const QString& staged, const QString& original, const Operations& ops) {
  const QString incoming = ops.identity(staged);
  if(original.isEmpty() || incoming.isEmpty() || original == incoming || original != ops.identity(installed)) {
    return QString::fromLatin1(notice::changedBefore);
  }
  if(!ops.exchange(installed, staged)) {
    if(ops.identity(installed) != original || ops.identity(staged) != incoming) {
      return QString::fromLatin1(notice::changedDuring);
    }
    QDir(staged).removeRecursively();
    return QString::fromLatin1(notice::replaceFailed);
  }
  const auto stillOurs = [&] {
    return ops.identity(installed) == incoming && ops.identity(staged) == original;
  };
  const auto uncertain = QString::fromLatin1(notice::launchUnconfirmed);
  if(!stillOurs()) {
    return uncertain;
  }
  const auto result = ops.launch(installed, incoming);
  if(result == Launch::Pending || !stillOurs()) {
    // Never exchange a running but unconfirmed copy, or remove a bundle
    // that was changed by another installation while Launch Services ran.
    return uncertain;
  }
  if(result == Launch::Ready) {
    QDir(staged).removeRecursively();
    return {};
  }
  if(!ops.exchange(installed, staged) || ops.identity(installed) != original || ops.identity(staged) != incoming) {
    return QString::fromLatin1(notice::recoveryFailed);
  }
  QDir(staged).removeRecursively();
  return QString::fromLatin1(notice::launchRestored);
}

#ifdef Q_OS_MACOS
bool exchangeBundles(const QString& left, const QString& right) {
  // Both names always exist, even if power is lost during the exchange.
  return ::renamex_np(QFile::encodeName(left).constData(), QFile::encodeName(right).constData(), RENAME_SWAP) == 0;
}
#endif

}  // namespace mac

namespace {

constexpr auto kOutcomeFile = "outcome.txt";

QString outcomePath() {
  const auto work = updateWorkDir();
  return work.isEmpty() ? QString() : QDir(work).filePath(QLatin1String(kOutcomeFile));
}

bool writeOutcome(const QString& error) {
  const auto path = outcomePath();
  if(path.isEmpty() || QFileInfo(path).isSymLink()) {
    return false;
  }
  const auto bytes = QByteArray::fromStdString(notice::encode(error.toStdString()));
  QSaveFile f(path);
  f.setDirectWriteFallback(false);
  return f.open(QIODevice::WriteOnly) && f.write(bytes) == bytes.size() && f.commit();
}

// Detached helpers can otherwise print tool diagnostics and their full
// arguments to the terminal that launched Tabless.
bool startQuietly(QProcess& process, qint64* pid = nullptr) {
  process.setStandardErrorFile(QProcess::nullDevice());
  process.setStandardOutputFile(QProcess::nullDevice());
  return process.startDetached(pid);
}

// Whether Tabless could write into `dir`. On Windows the
// permission bits QFileInfo reads say little about the folder's ACL.
bool canWriteInto(const QString& dir) {
  QFile probe(QDir(dir).filePath(QStringLiteral(".tabless-write-probe-%1").arg(QCoreApplication::applicationPid())));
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
    error = QString::fromLatin1(notice::packageChanged);
    return false;
  }
  return true;
}

#ifdef Q_OS_MACOS
// Only called from the detached installer, never on the running GUI.
bool runTool(const QString& program, const QStringList& args, QString& error) {
  constexpr int kToolTimeoutMs = 2 * 60 * 1000;
  QProcess p;
  p.setStandardErrorFile(QProcess::nullDevice());
  p.setStandardOutputFile(QProcess::nullDevice());
  p.start(program, args);
  if(!p.waitForStarted() || !p.waitForFinished(kToolTimeoutMs) || p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0) {
    if(p.state() != QProcess::NotRunning) {
      p.kill();
    }
    error = QString::fromLatin1(program == QLatin1String("/usr/bin/ditto") ? notice::copyFailed : notice::imageFailed);
    return false;
  }
  return true;
}
#endif

// A shell that waits for Tabless to quit, then runs `then` with "$1"/"$2"
// standing for `a`/`b` — arguments, so no path ever needs quoting.
bool startAfterQuit(const QString& then, const QString& a, const QString& b) {
  const QString script =
      QStringLiteral("while kill -0 %1 2>/dev/null; do sleep 0.2; done; %2").arg(QCoreApplication::applicationPid()).arg(then);
  QProcess launcher;
  launcher.setProgram(QStringLiteral("/bin/sh"));
  launcher.setArguments({QStringLiteral("-c"), script, QStringLiteral("sh"), a, b});
  return startQuietly(launcher);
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
    error = QString::fromLatin1(notice::stagingFailed);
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

#ifdef Q_OS_MACOS

constexpr auto kInstallJob = "TABLESS_MAC_INSTALL_JOB";

QString currentBundle() {
  return QDir::cleanPath(QCoreApplication::applicationDirPath() + QStringLiteral("/../.."));
}

QString& startedBundleIdentity() {
  static QString identity;
  return identity;
}

QString bundleIdentity(const QString& path) {
  // Match the bundle and its actual executable. Neither a different copy
  // with the same version nor a replacement at the same path can confirm.
  struct stat dir {};

  struct stat exe {};

  const auto bin = QDir(path).filePath(QStringLiteral("Contents/MacOS/Tabless"));
  if(::lstat(QFile::encodeName(path).constData(), &dir) != 0 || !S_ISDIR(dir.st_mode) ||
     ::lstat(QFile::encodeName(bin).constData(), &exe) != 0 || !S_ISREG(exe.st_mode) || !QFileInfo(bin).isExecutable()) {
    return {};
  }
  return QStringLiteral("%1-%2-%3-%4").arg(dir.st_dev).arg(dir.st_ino).arg(exe.st_dev).arg(exe.st_ino);
}

bool validDmgName(const QString& name) {
  const auto prefix = QStringLiteral("tabless-");
  const auto suffix = QStringLiteral("-macos.dmg");
  return isPlainAssetName(name) && name.startsWith(prefix) && name.endsWith(suffix) &&
         isReleaseTag(name.mid(prefix.size(), name.size() - prefix.size() - suffix.size()));
}

bool alive(qint64 pid) {
  return pid > 1 && (::kill(static_cast<pid_t>(pid), 0) == 0 || errno != ESRCH);
}

bool openBundle(const QString& bundle, const QString& work, qint64* pid = nullptr) {
  const auto args = mac::launchArguments(
      bundle, qEnvironmentVariable("HEAP_DATA_DIR"), qEnvironmentVariable("TABLESS_NO_UPDATE_CHECK") == QLatin1String("1"), pid != nullptr);
  QProcess launcher;
  launcher.setProgram(QStringLiteral("/usr/bin/open"));
  launcher.setArguments(args);
  launcher.setWorkingDirectory(work);
  return startQuietly(launcher, pid);
}

mac::Launch waitForLaunch(const QString& work, const QString& bundle, const QString& identity) {
  const auto pending = mac::pendingLaunch(work, identity);
  const auto ready = pending + QStringLiteral(".ok");
  QFile marker(pending);
  if(QFileInfo::exists(ready) || !marker.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
    return mac::Launch::Exited;
  }
  marker.close();
  // Launch Services still handles macOS policy and the user's decision.
  // -W keeps the launcher alive until the app exits, including early exits
  // before the event loop could confirm this exact bundle.
  qint64 pid = 0;
  const bool started = openBundle(bundle, work, &pid);
  QElapsedTimer elapsed;
  elapsed.start();
  while(started && elapsed.elapsed() < 90000 && (pid <= 1 || alive(pid)) && !QFileInfo::exists(ready)) {
    QThread::msleep(200);
  }
  return mac::finishLaunch(work, identity, started && (pid <= 1 || alive(pid)));
}

QString prepareBundle(const QString& package, const QString& sha256, const QString& stage, const QString& work) {
  QString error;
  if(QFileInfo(package).isSymLink() || !QFileInfo(package).isFile() || !stillVerified(package, sha256, error)) {
    return error.isEmpty() ? QString::fromLatin1(notice::packageMissing) : error;
  }
  QTemporaryDir volume(QDir(work).filePath(QStringLiteral("mount-XXXXXX")));
  if(!volume.isValid()) {
    return QString::fromLatin1(notice::stagingFailed);
  }
  // The mount might still be in use. Never recursively remove a mount point.
  volume.setAutoRemove(false);
  const auto mount = volume.path();
  const auto utility = QStringLiteral("/usr/bin/hdiutil");
  if(!runTool(utility, {"attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount, package}, error)) {
    QDir().rmdir(mount);
    return error;
  }
  const auto source = QDir(mount).filePath(QStringLiteral("Tabless.app"));
  if(bundleIdentity(source).isEmpty()) {
    error = QString::fromLatin1(notice::imageInvalid);
  } else {
    runTool(QStringLiteral("/usr/bin/ditto"), {source, stage}, error);
  }
  QString detachError;
  if(runTool(utility, {"detach", mount, "-quiet"}, detachError)) {
    QDir().rmdir(mount);
  }
  if(error.isEmpty() && bundleIdentity(stage).isEmpty()) {
    error = QString::fromLatin1(notice::copyFailed);
  }
  return error;
}

bool installMac(const QString& package, const QString& sha256, QString& error) {
  const auto work = updateWorkDir();
  const auto original = bundleIdentity(currentBundle());
  const QFileInfo file(package);
  if(work.isEmpty() || original.isEmpty() || file.absolutePath() != work || !validDmgName(file.fileName()) || sha256.size() != 64) {
    error = QStringLiteral("Cannot identify the application or update package.");
    return false;
  }
  // The product has no command-line option or link accepting a package.
  // Hand the detached copy one short-lived ticket in our private cache.
  const auto ticket = QUuid::createUuid().toString(QUuid::Id128);
  const auto path = QDir(work).filePath(QStringLiteral("install-") + ticket);
  const auto bytes = QJsonDocument(QJsonObject{{"parent", QString::number(QCoreApplication::applicationPid())},
                                               {"original", original},
                                               {"package", file.fileName()},
                                               {"sha256", sha256}})
                         .toJson(QJsonDocument::Compact);
  QFile plan(path);
  if(!plan.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
    error = QString::fromLatin1(notice::stagingFailed);
    return false;
  }
  if(plan.write(bytes) != bytes.size() || !plan.flush()) {
    error = QString::fromLatin1(notice::stagingFailed);
    plan.remove();
    return false;
  }
  plan.close();
  QProcess installer;
  auto env = QProcessEnvironment::systemEnvironment();
  if(heap::paths::dataDirOverridden()) {
    env.insert(QStringLiteral("HEAP_DATA_DIR"), heap::paths::dataDir());
  }
  env.insert(QLatin1String(kInstallJob), ticket);
  installer.setProcessEnvironment(env);
  installer.setWorkingDirectory(work);
  installer.setProgram(QCoreApplication::applicationFilePath());
  if(!startQuietly(installer)) {
    plan.remove();
    error = QString::fromLatin1(notice::installerStart);
    return false;
  }
  return true;
}

#endif

// Check the names we intend to exchange again after the last workspace
// snapshot. If another installer replaced either file, leave its work alone.
struct ImageVersion {
  qint64 size = -1;
  QDateTime modified;
  QDateTime changed;
#ifdef Q_OS_UNIX
  dev_t device = 0;
  ino_t inode = 0;
#endif

  bool operator==(const ImageVersion&) const = default;
};

ImageVersion imageVersion(const QString& path) {
  const QFileInfo f(path);
  if(!f.isAbsolute() || !f.isFile() || f.isSymLink()) {
    return {};
  }
  ImageVersion version{f.size(), f.lastModified(), f.metadataChangeTime()};
#ifdef Q_OS_UNIX
  struct stat st {};

  if(::lstat(QFile::encodeName(path).constData(), &st) != 0 || !S_ISREG(st.st_mode)) {
    return {};
  }
  version.device = st.st_dev;
  version.inode = st.st_ino;
#endif
  return version;
}

InstallPlan stageAppImage(const QString& target, const QString& package, const QString& sha256) {
  const auto current = imageVersion(target);
  if(current.size < 0 || target == package) {
    return {{}, QStringLiteral("Cannot identify the running AppImage.")};
  }
  const auto area = std::make_shared<QTemporaryDir>(QFileInfo(target).absoluteDir().filePath(QStringLiteral(".tabless-upgrade-XXXXXX")));
  if(!area->isValid()) {
    return {{}, QString::fromLatin1(notice::stagingFailed)};
  }
  const auto part = area->filePath(QStringLiteral("Tabless.AppImage"));
  const auto permissions = QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner | QFileDevice::ReadGroup |
                           QFileDevice::ExeGroup | QFileDevice::ReadOther | QFileDevice::ExeOther;
  if(!QFile::copy(package, part) || !QFile::setPermissions(part, permissions)) {
    return {{}, QString::fromLatin1(notice::copyFailed)};
  }
  QString why;
  const auto staged = imageVersion(part);
  if(staged.size < 0 || !stillVerified(part, sha256, why)) {
    return {{}, why.isEmpty() ? QStringLiteral("The staged AppImage is missing.") : why};
  }
  // The staged file is private, on the same volume and already checked.
  // Dropping the plan on an aborted exit discards it without touching the app.
  return {[area, staged, current, target](QString& error) {
    const auto source = area->filePath(QStringLiteral("Tabless.AppImage"));
    if(current != imageVersion(target) || staged != imageVersion(source)) {
      error = QString::fromLatin1(notice::changedBefore);
      return false;
    }
    if(updateWorkDir().isEmpty()) {
      error = QStringLiteral("No private folder for the update.");
      return false;
    }
    // rename(2) replaces the file in one step. The running AppImage keeps
    // its mounted copy of the old one.
    if(std::rename(QFile::encodeName(source).constData(), QFile::encodeName(target).constData()) != 0) {
      error = QString::fromLatin1(notice::replaceFailed);
      return false;
    }
    if(!startAfterQuit(QStringLiteral("exec \"$1\""), target, QString())) {
      error = QStringLiteral("The update was installed. Restart the AppImage manually.");
      return false;
    }
    writeOutcome({});
    return true;
  }};
}

}  // namespace

#ifdef Q_OS_MACOS
int runMacUpgradeIfRequested(int& argc, char** argv) {
  const QString ticket = qEnvironmentVariable(kInstallJob);
  if(ticket.isEmpty() || argc != 1) {
    // A user could manually start the old app during preparation. Its
    // delayed GUI callback must not claim the new copy now at that path.
    if(argc > 0 && argv[0]) {
      const auto bin = QFileInfo(QString::fromLocal8Bit(argv[0])).absolutePath();
      startedBundleIdentity() = bundleIdentity(QDir::cleanPath(bin + QStringLiteral("/../..")));
    }
    return -1;
  }
  qunsetenv(kInstallJob);
  QCoreApplication updater(argc, argv);
  QCoreApplication::setOrganizationName(QLatin1String(heap::brand::kName));
  QCoreApplication::setOrganizationDomain(QStringLiteral("tabless.local"));
  QCoreApplication::setApplicationName(heap::brand::appName());
  const auto work = updateWorkDir();
  if(work.isEmpty() || ticket.size() != 32 || !isPlainAssetName(ticket)) {
    return 1;
  }
  const auto path = QDir(work).filePath(QStringLiteral("install-") + ticket);
  QFile plan(path);
  if(!QFileInfo(path).isFile() || QFileInfo(path).isSymLink() || !plan.open(QIODevice::ReadOnly)) {
    return 1;
  }
  const auto job = QJsonDocument::fromJson(plan.read(4096)).object();
  if(!plan.remove()) {
    return 1;
  }
  const auto installed = currentBundle();
  const auto original = job.value("original").toString();
  const auto parent = job.value("parent").toString().toInt();
  const auto name = job.value("package").toString();
  const auto sha256 = job.value("sha256").toString();
  if(original.isEmpty() || bundleIdentity(installed) != original || !validDmgName(name) || parent <= 1 || sha256.size() != 64) {
    return 1;
  }
  QLockFile lock(QDir(work).filePath(QStringLiteral("upgrade.lock")));
  if(!lock.tryLock(0)) {
    return 1;
  }
  QElapsedTimer wait;
  wait.start();
  while(alive(parent) && wait.elapsed() < 90000) {
    QThread::msleep(200);
  }
  if(alive(parent)) {
    writeOutcome(QString::fromLatin1(notice::quitFailed));
    return 1;
  }
  const auto package = QDir(work).filePath(name);
  const auto parentDir = QFileInfo(installed).absoluteDir();
  QTemporaryDir area(parentDir.filePath(QStringLiteral(".tabless-upgrade-XXXXXX")));
  const auto staged = area.isValid() ? area.filePath(QStringLiteral("Tabless.app")) : QString();
  QString error = staged.isEmpty() ? QString::fromLatin1(notice::stagingFailed) : prepareBundle(package, sha256, staged, work);
  bool launched = false;
  if(error.isEmpty()) {
    // From here the staging area may contain the only working copy.
    area.setAutoRemove(false);
    const mac::Operations ops{bundleIdentity, mac::exchangeBundles, [&](const QString& target, const QString& identity) {
                                launched = true;
                                return waitForLaunch(work, target, identity);
                              }};
    error = mac::replace(installed, staged, original, ops);
    QDir().rmdir(area.path());  // empty only
  }
  if(!error.isEmpty()) {
    writeOutcome(error);
    // If macOS declined the launch or the user closed it, do not prompt
    // again. The working version reports what happened on its next start.
    if(!launched && bundleIdentity(installed) == original) {
      openBundle(installed, work);
    }
    return 1;
  }
  if(!QFileInfo(package).isSymLink() && stillVerified(package, sha256, error)) {
    QFile::remove(package);
  }
  return 0;
}
#endif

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
  // An older installation can still carry its original portable marker.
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

InstallPlan prepareInstall(PackageKind kind, const QString& package, const QString& sha256, const QString& appImage) {
  if(sha256.isEmpty() || QFileInfo(package).isSymLink() || sha256OfFile(package) != sha256) {
    return {{}, {}, true};
  }
  if(kind == PackageKind::LinuxAppImage) {
    return stageAppImage(appImage, package, sha256);
  }
  return {[kind, package, sha256](QString& error) {
    if(updateWorkDir().isEmpty()) {
      error = QStringLiteral("no private folder for the update");
      return false;
    }
    if(kind == PackageKind::WindowsSetup || kind == PackageKind::WindowsPortable) {
      return installWindows(kind, package, sha256, error);
    }
#ifdef Q_OS_MACOS
    if(kind == PackageKind::MacApp) {
      return installMac(package, sha256, error);
    }
#endif
    error = QStringLiteral("this copy of Tabless is not updated from inside the app");
    return false;
  }};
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
    const auto reason = nl >= 0 ? t.mid(nl + 1).trimmed() : t;
    out.error = QString::fromLatin1(notice::safeReason(reason.toStdString()));
  }
  return out;
}

#ifdef Q_OS_WIN
bool retirePortableLauncher(const QString& appDir) {
  // The previous updater only overwrites files present in the new archive.
  // Never identify a file in a portable folder by its name alone.
  constexpr auto publishedSha256 = "5a841d57d48c52b5a95b77f1bf400e0305a6f9b655cd4ba086287f6b4397cdc5";
  const QDir app(appDir);
  const QFileInfo old(app, QStringLiteral("lowkey.exe"));
  if(!app.isAbsolute() || !old.isFile() || old.isSymLink() || old.size() != 679952 || !app.exists(QStringLiteral("tabless-portable.txt")) ||
     app.exists(QStringLiteral("unins000.exe"))) {
    return false;
  }
  return sha256OfFile(old.filePath()) == QLatin1String(publishedSha256) && QFile::remove(old.filePath());
}
#endif

InstallOutcome takeInstallOutcome() {
  const auto work = updateWorkDir();
  if(work.isEmpty()) {
    return {};
  }
#ifdef Q_OS_MACOS
  // Called on the GUI's event loop only after the new application started.
  // Older installers left outcome.txt instead. Keep reading that format.
  if(mac::confirmLaunch(work, startedBundleIdentity(), bundleIdentity(currentBundle()))) {
    return {true, true, {}};
  }
#endif
  QFile f(outcomePath());
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  const InstallOutcome out = parseInstallOutcome(f.readAll());
  f.close();
  f.remove();
#ifndef Q_OS_MACOS
  // The package and the helper's copy are spent once Tabless has restarted.
  const QDir dir(updateWorkDir());
  for(const QFileInfo& fi : dir.entryInfoList(QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot)) {
    if(fi.isDir()) {
      QDir(fi.absoluteFilePath()).removeRecursively();
    } else {
      QFile::remove(fi.absoluteFilePath());
    }
  }
#endif
#ifdef Q_OS_WIN
  if(out.ok) {
    QThreadPool::globalInstance()->start([dir = QCoreApplication::applicationDirPath()]() {
      retirePortableLauncher(dir);
    });
  }
#endif
  return out;
}

}  // namespace heap::update
