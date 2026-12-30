#include "cli/CliConsole.h"
#include "cli/CliQuery.h"
#include "platform/Paths.h"
#include "platform/SingleInstance.h"
#include "storage/LocalReset.h"
#include "storage/StateIO.h"

#include <QDateTime>
#include <QDir>
#include <QJsonDocument>

#ifndef HEAP_VERSION
#define HEAP_VERSION "0.0.0-dev"
#endif

namespace heap::cli {

namespace {
// How long a command waits for the window to answer (a big list, a slow save).
constexpr int kRequestTimeoutMs = 10000;
}  // namespace

bool changesData(Verb v) {
  return v == Verb::Add || v == Verb::Done || v == Verb::Sched || v == Verb::Due || v == Verb::Est || v == Verb::Someday ||
         v == Verb::Timer || v == Verb::Focus || v == Verb::Note || v == Verb::Log || v == Verb::Sync;
}

std::optional<Snapshot> readSnapshot(QString* error) {
  const QString path = QDir(heap::paths::dataDir()).filePath(QStringLiteral("state.json"));
  const heap::storage::ReadResult read = heap::storage::readWithRetry(path, {100, 300});
  if(read.kind == heap::storage::ReadResult::Missing) {
    return Snapshot{};  // nothing written yet: no tasks
  }
  if(read.kind == heap::storage::ReadResult::Unreadable) {
    *error = QStringLiteral("cannot read %1: %2").arg(QDir::toNativeSeparators(path), read.error);
    return std::nullopt;
  }
  QJsonParseError parseError{};
  const QJsonDocument doc = QJsonDocument::fromJson(read.bytes, &parseError);
  if(!doc.isObject()) {
    *error = QStringLiteral("%1 is damaged (%2); open Tabless to recover it").arg(QDir::toNativeSeparators(path), parseError.errorString());
    return std::nullopt;
  }
  return snapshotFromState(doc.object(), error);
}

QString unusableState() {
  const QString path = QDir(heap::paths::dataDir()).filePath(QStringLiteral("state.json"));
  const heap::storage::ReadResult read = heap::storage::readWithRetry(path, {100, 300});
  if(read.kind == heap::storage::ReadResult::Missing) {
    return {};
  }
  if(read.kind == heap::storage::ReadResult::Unreadable) {
    return QStringLiteral("cannot read %1: %2").arg(QDir::toNativeSeparators(path), read.error);
  }
  // The same test the window's load applies before it recovers.
  QJsonParseError parseError{};
  const QJsonDocument doc = QJsonDocument::fromJson(read.bytes, &parseError);
  QString reason = parseError.errorString();
  if(doc.isObject() && heap::storage::validateShape(doc.object(), &reason)) {
    return {};
  }
  return QStringLiteral("%1 is damaged (%2); open Tabless to recover it").arg(QDir::toNativeSeparators(path), reason);
}

std::optional<Response> askWindow(const QByteArray& requestLine, bool waitForSync) {
  bool dispatched = false;
  const std::optional<QByteArray> reply =
      heap::platform::SingleInstance::request(heap::paths::dataDir(), requestLine, waitForSync ? 240000 : kRequestTimeoutMs, &dispatched);
  if(!reply) {
    // The window might already have committed a mutation. Retrying through
    // another socket or a new headless controller would replay it.
    if(dispatched) {
      return Response{
          kExitData, {}, QStringLiteral("tabless: sent to the window but no confirmation received. Check Tabless before retrying.\n")};
    }
    return std::nullopt;
  }
  if(reply->isEmpty()) {
    return Response{
        kExitData, QString(), QStringLiteral("tabless: connection lost while waiting for the result. Check the window before retrying.\n")};
  }
  if(const std::optional<Response> r = decodeResponse(*reply)) {
    return r;
  }
  // A heap from before APP-173 answers "ok" to anything and only comes forward.
  Response old;
  old.exitCode = kExitData;
  old.err = QStringLiteral("tabless: the Tabless window open on this data directory is too old for commands; restart it\n");
  return old;
}

std::optional<int> runQuery(Request request) {
  if(request.verb == Verb::Help) {
    write(false, helpText());
    return kExitOk;
  }
  if(request.verb == Verb::Version) {
    write(false, QStringLiteral("tabless %1\n").arg(QStringLiteral(HEAP_VERSION)));
    return kExitOk;
  }
  // Only commands implemented by answer() can run from a snapshot. All
  // others (including read-only error history) need the full controller.
  if(request.verb != Verb::Now && request.verb != Verb::Status && request.verb != Verb::List && request.verb != Verb::Today &&
     request.verb != Verb::Standup) {
    return std::nullopt;
  }
  if(const auto problem = heap::storage::interruptedResetMessage(heap::paths::dataDir()); !problem.isEmpty()) {
    return report({kExitData, QString(), problem});
  }
  if(request.verb == Verb::Now || request.verb == Verb::Status) {
    // Read where the command runs: the window's own working directory is
    // somewhere else.
    request.branch = branchAt(QDir::currentPath(), &request.worktree);
  }
  // The window's live models when it is open, else state.json.
  if(const std::optional<Response> r = askWindow(encodeRequest(request))) {
    return report(*r);
  }
  QString error;
  const std::optional<Snapshot> s = readSnapshot(&error);
  if(!s) {
    return report({kExitData, QString(), QStringLiteral("tabless: %1\n").arg(error)});
  }
  return report(answer(*s, request, QDateTime::currentDateTime()));
}

}  // namespace heap::cli
