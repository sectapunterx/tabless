#include "git/GitCommand.h"

#include <QElapsedTimer>
#include <QProcess>

namespace heap::git {

ProcOut runGitCmd(const QString& gitExe,
                  const QString& workDir,
                  const QStringList& args,
                  const std::shared_ptr<std::atomic_bool>& cancelled,
                  QProcessEnvironment env,
                  int timeoutMs) {
  ProcOut r;
  if(gitExe.isEmpty()) {
    r.err = QStringLiteral("git not found");
    return r;
  }
  QProcess proc;
  if(!workDir.isEmpty()) {
    proc.setWorkingDirectory(workDir);
  }
  // Never hang waiting for interactive credentials in a GUI app.
  proc.setStandardInputFile(QProcess::nullDevice());
  env.insert(QStringLiteral("GIT_TERMINAL_PROMPT"), QStringLiteral("0"));
  proc.setProcessEnvironment(env);
  proc.start(gitExe, args);
  if(!proc.waitForStarted(5000)) {
    r.err = proc.errorString();
    return r;
  }
  QElapsedTimer timer;
  timer.start();
  while(!proc.waitForFinished(150) && proc.state() != QProcess::NotRunning) {
    if(timer.elapsed() < timeoutMs && !(cancelled && cancelled->load())) {
      continue;
    }
    proc.kill();
    proc.waitForFinished(1000);
    r.err = cancelled && cancelled->load() ? QStringLiteral("Sync cancelled") : QStringLiteral("git timed out");
    return r;
  }
  r.exitCode = proc.exitCode();
  r.out = QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
  r.err = QString::fromUtf8(proc.readAllStandardError()).trimmed();
  r.ok = (proc.exitStatus() == QProcess::NormalExit && r.exitCode == 0);
  return r;
}

}  // namespace heap::git
