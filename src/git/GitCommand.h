#pragma once

#include <QProcessEnvironment>
#include <QStringList>

#include <atomic>
#include <memory>

namespace heap::git {

// Blocking helper for workers only. GUI objects use GitRunner directly.
struct ProcOut {
  bool ok = false;
  int exitCode = -1;
  QString out;
  QString err;
};

ProcOut runGitCmd(const QString& gitExe,
                  const QString& workDir,
                  const QStringList& args,
                  const std::shared_ptr<std::atomic_bool>& cancelled = {},
                  QProcessEnvironment env = QProcessEnvironment::systemEnvironment(),
                  int timeoutMs = 20000);

}  // namespace heap::git
