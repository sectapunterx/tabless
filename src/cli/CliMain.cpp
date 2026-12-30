#include "AppController.h"
#include "Logger.h"

#include "cli/CliConsole.h"
#include "cli/CliCore.h"
#include "cli/CliExecutor.h"
#include "cli/CliMain.h"
#include "cli/CliQuery.h"
#include "cli/VerbScan.h"
#include "platform/LegacyData.h"
#include "platform/Paths.h"
#include "platform/SingleInstance.h"
#include "storage/Attachments.h"
#include "storage/LocalReset.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDeadlineTimer>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QTemporaryDir>
#include <QThread>

#include <array>
#include <cstdio>
#include <memory>
#include <optional>
#include <string_view>
#include <vector>

#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <unistd.h>
#endif

namespace heap::cli {

namespace {

// How long a change waits for the data dir: covers a window that holds it but
// is still starting up (its socket not listening yet).
constexpr int kWindowWaitMs = 4000;

// Capture the identity when the pipe opens. A window may change profiles
// many times before EOF, and a renamed profile may take another one's name.
Response noteTarget(const QString& profile) {
  Request probe;
  probe.verb = Verb::Note;
  probe.queryNoteTarget = true;
  probe.profile = profile;
  if(auto result = askWindow(encodeRequest(probe))) {
    return *result;
  }
  QString error;
  const auto snapshot = readSnapshot(&error);
  if(!snapshot) {
    return {kExitData, {}, QStringLiteral("tabless: %1\n").arg(error)};
  }
  if(snapshot->profiles.isEmpty() && (profile.isEmpty() || profile == QLatin1String("default"))) {
    // Same first-run id as the headless AppController.
    return {kExitOk, QStringLiteral("default"), {}};
  }
  const auto index = findProfile(*snapshot, profile);
  if(index < 0) {
    return {kExitNotFound, {}, QStringLiteral("tabless: unknown or ambiguous capture profile\n")};
  }
  const auto& owner = snapshot->profiles.at(index);
  return {kExitOk, owner.id, {}, owner.createdUtc};
}

// Spool before contacting the window or taking the state lock. A long-running
// producer must not block opening Tabless or keep a growing string in RAM.
QString readLog(const QTemporaryDir& staging, QString& attachmentId) {
  QFile file(staging.filePath(QStringLiteral("terminal.log")));
  if(!file.open(QIODevice::WriteOnly | QIODevice::NewOnly | QIODevice::Unbuffered)) {
    return file.errorString();
  }
#ifdef Q_OS_WIN
  HANDLE input = GetStdHandle(STD_INPUT_HANDLE);
  DWORD mode = 0;
  if(input == nullptr || input == INVALID_HANDLE_VALUE || GetConsoleMode(input, &mode) != 0) {
    return QStringLiteral("pipe a log into tabless note --stdin");
  }
#else
  QFile input;
  if(isatty(STDIN_FILENO) != 0 || !input.open(STDIN_FILENO, QIODevice::ReadOnly | QIODevice::Unbuffered)) {
    return QStringLiteral("pipe a log into tabless note --stdin");
  }
#endif
  std::array<char, 64 * 1024> buffer{};
  QCryptographicHash hash(QCryptographicHash::Sha256);
  qint64 size = 0;
  for(;;) {
#ifdef Q_OS_WIN
    DWORD count = 0;
    if(ReadFile(input, buffer.data(), static_cast<DWORD>(buffer.size()), &count, nullptr) == 0) {
      if(GetLastError() == ERROR_BROKEN_PIPE) {
        break;
      }
      return QStringLiteral("cannot read stdin");
    }
#else
    const qint64 count = input.read(buffer.data(), static_cast<qint64>(buffer.size()));
    if(count < 0) {
      return input.errorString();
    }
#endif
    if(count == 0) {
      break;
    }
    size += count;
    if(size > heap::attachments::kMaxFileBytes) {
      file.close();
      file.remove();
      return QStringLiteral("log exceeds the %1 MiB attachment limit; nothing saved").arg(heap::attachments::kMaxFileBytes / 1024 / 1024);
    }
    if(file.write(buffer.data(), count) != count) {
      return file.errorString();
    }
    hash.addData(QByteArray::fromRawData(buffer.data(), static_cast<qsizetype>(count)));
  }
  if(size == 0) {
    return QStringLiteral("stdin was empty; nothing saved");
  }
  if(!file.flush() || file.size() != size) {
    return QStringLiteral("could not finish the log file");
  }
  attachmentId = heap::attachments::idFor(hash.result(), QStringLiteral("terminal.log"));
  return {};
}

Response headless(const Request& request) {
  // The same models and save path as the window, minus everything that
  // reaches outside the data dir (see AppController::setHeadless). The log
  // goes to lowkey.log only: the quiet handler installed first drops the echo.
  heap::logging::installFileLogger();
  qInfo("command line: %s", qPrintable(verbName(request.verb)));
  AppController::setHeadless(true);
  const Response r = applyHeadless(request, QDateTime::currentDateTime());
  heap::logging::closeFileLogger();
  return r;
}

// `heap open` with no window: start one on that task, detached, so the shell
// gets its prompt back.
Response launchOnTask(const Request& request, bool dataDirSet) {
  QString error;
  const std::optional<Snapshot> s = readSnapshot(&error);
  if(!s) {
    return {kExitData, QString(), QStringLiteral("tabless: %1\n").arg(error)};
  }
  QString why;
  const TaskRef ref = resolveTaskArg(*s, request.taskId, request.branch, &why, request.profile, request.worktree);
  if(!ref.found()) {
    return {kExitNotFound, QString(), QStringLiteral("tabless: %1\n").arg(why)};
  }
  const QString id = s->profiles.at(ref.profile).tasks.at(ref.task).id;
  const QString profile = s->profiles.at(ref.profile).id;
  QStringList args;
  if(dataDirSet) {
    args << QStringLiteral("--data-dir") << heap::paths::dataDir();
  }
  args << QStringLiteral("--") + QLatin1String(kOpenTaskOption) << QStringLiteral("id:") + id
       << QStringLiteral("--") + QLatin1String(kOpenProfileOption) << profile;
  // Not on this console's handles: a window holding them would keep a pipe
  // open (`heap open X | cat` would never end) and write into the shell.
#ifdef Q_OS_WIN
  // startDetached hands the null device over by inheritance, which passes on
  // every inheritable handle — this console's, too (heap-cli gave them to us
  // inheritable).
  for(const DWORD which : {STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE}) {
    HANDLE h = GetStdHandle(which);
    if(h != nullptr && h != INVALID_HANDLE_VALUE) {
      SetHandleInformation(h, HANDLE_FLAG_INHERIT, 0);
    }
  }
#endif
  QProcess window;
  window.setProgram(QCoreApplication::applicationFilePath());
  window.setArguments(args);
  window.setStandardInputFile(QProcess::nullDevice());
  window.setStandardOutputFile(QProcess::nullDevice());
  window.setStandardErrorFile(QProcess::nullDevice());
  if(!window.startDetached()) {
    return {kExitData, QString(), QStringLiteral("tabless: could not start Tabless\n")};
  }
  Response r;
  r.out = request.json ? QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("id"), id}, {QStringLiteral("profile"), profile}})
                                               .toJson(QJsonDocument::Compact)) +
                             QChar('\n')
                       : cliText(QStringLiteral("opening"), s->language).arg(id) + QChar('\n');
  return r;
}

}  // namespace

bool isCommandLine(int argc, char** argv) {
  std::vector<std::string_view> args;
  for(int i = 1; i < argc; ++i) {
    args.emplace_back(argv[i]);
  }
  return classify<char>(args) == Invocation::Command;
}

int run(int argc, char** argv) {
  attachConsole();
  qInstallMessageHandler(quietMessages);

  const QCoreApplication app(argc, argv);
  setApplicationIdentity();

  const ParsedArgs parsed = parseArgs(QCoreApplication::arguments().mid(1));
  if(!parsed.ok) {
    return usage(parsed.error);
  }
  Request request = parsed.request;
  heap::paths::setDataDir(parsed.dataDirSet ? parsed.dataDir : qEnvironmentVariable("HEAP_DATA_DIR"));
  if(const auto problem = heap::storage::interruptedResetMessage(heap::paths::dataDir()); !problem.isEmpty()) {
    if(request.verb == Verb::Help || request.verb == Verb::Version) {
      return runQuery(request).value_or(kExitData);
    }
    return report({kExitData, QString(), problem});
  }
  // The first tabless command after an upgrade may come before the window
  // ever opened: it moves lowkey's or heap's data over the same way.
  if(!heap::paths::dataDirOverridden()) {
    using heap::platform::legacy::MoveKind;
    const auto moved = heap::platform::legacy::moveLegacyData(heap::paths::dataDir());
    if(moved.kind == MoveKind::Busy) {
      return report({kExitData,
                     QString(),
                     QStringLiteral("tabless: %1 is still running; close it so its data can move to Tabless\n").arg(moved.legacyName)});
    }
    if(moved.kind == MoveKind::Failed) {
      return report({kExitData, QString(), QStringLiteral("tabless: could not move %1's data: %2\n").arg(moved.legacyName, moved.error)});
    }
  }

  if(const std::optional<int> answered = runQuery(request)) {
    return *answered;
  }

  std::unique_ptr<QTemporaryDir> staging;
  const auto finish = [&](Response response) {
    if(staging && staging->isValid() && response.exitCode != kExitOk) {
      const auto path = staging->filePath(QStringLiteral("terminal.log"));
      if(QFileInfo(path).size() > 0) {
        staging->setAutoRemove(false);
        response.err +=
            request.stdinAttachment.isEmpty()
                ? QStringLiteral("tabless: incomplete capture, only the received bytes remain at %1\n").arg(QDir::toNativeSeparators(path))
                : QStringLiteral(
                      "tabless: log kept at %1. If missing in Tabless, retry with note --stdin --profile %2 using this file as input. "
                      "Delete it after recovery.\n")
                      .arg(QDir::toNativeSeparators(path), request.stdinOwner);
      }
    }
    return report(response);
  };
  if(request.stdinLog) {
    const auto target = noteTarget(request.profile);
    if(target.exitCode != kExitOk) {
      return report(target);
    }
    if(target.out.isEmpty()) {
      return report({kExitData, {}, QStringLiteral("tabless: cannot identify the capture profile\n")});
    }
    request.stdinOwner = request.profile = target.out;
    request.stdinOwnerCreated = target.stdinOwnerCreated;
    const QDir data(heap::paths::dataDir());
    if(!data.mkpath(QStringLiteral("."))) {
      return report({kExitData, {}, QStringLiteral("tabless: cannot create data directory\n")});
    }
    staging = std::make_unique<QTemporaryDir>(data.filePath(QStringLiteral(".stdin-XXXXXX")));
    const QString error = staging->isValid() ? readLog(*staging, request.stdinAttachment) : staging->errorString();
    if(!error.isEmpty()) {
      return finish({kExitData, {}, QStringLiteral("tabless: %1\n").arg(error)});
    }
    request.value = QDir(staging->path()).dirName();
    if(request.text.isEmpty()) {
      request.text = QDir::current().dirName().simplified().left(160);
    }
  }

  // "." is the task of the branch checked out here (APP-254): read where the
  // command runs, as for `now`.
  if(request.taskId == QLatin1String(".") || request.verb == Verb::Log) {
    request.branch = branchAt(QDir::currentPath(), &request.worktree);
  }

#ifdef Q_OS_WIN
  if(request.verb == Verb::Open) {
    // The window may only take the foreground if the process the user just
    // ran (which owns it) lets it.
    AllowSetForegroundWindow(ASFW_ANY);
  }
#endif

  // Changes go through the window when it is open; otherwise this process
  // holds the data dir (a window started meanwhile waits for it) and applies
  // them itself.
  const QByteArray line = encodeRequest(request);
  const QDeadlineTimer deadline(request.stdinLog ? 30000 : kWindowWaitMs);
  for(;;) {
    if(const std::optional<Response> r = askWindow(line, request.verb == Verb::Sync || request.stdinLog)) {
      return finish(*r);
    }
    if(request.verb == Verb::Open) {
      // The window about to start takes the lock itself: only look, then let go.
      bool free = false;
      {
        heap::platform::SingleInstance probe(heap::paths::dataDir());
        free = probe.tryLock();
      }
      if(free) {
        return report(launchOnTask(request, parsed.dataDirSet));
      }
    } else {
      heap::platform::SingleInstance owner(heap::paths::dataDir());
      bool unavailable = false;
      if(owner.tryLock(&unavailable)) {
        return finish(headless(request));
      }
      if(unavailable) {
        return finish({kExitData, {}, QStringLiteral("tabless: cannot lock this data directory for writing\n")});
      }
    }
    if(deadline.hasExpired()) {
      return finish(
          {kExitData, QString(), QStringLiteral("tabless: another Tabless is using this data directory and is not responding\n")});
    }
    QThread::msleep(100);
  }
}

}  // namespace heap::cli
