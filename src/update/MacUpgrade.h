#pragma once

#include <QString>
#include <QStringList>

#include <functional>

namespace heap::update::mac {

// The launcher's acceptance alone says nothing about whether the UI started.
enum class Launch { Ready, Exited, Pending };

struct Operations {
  std::function<QString(const QString&)> identity;
  std::function<bool(const QString&, const QString&)> exchange;
  std::function<Launch(const QString&, const QString&)> launch;
};

// Both bundles are on one volume. On an uncertain result the original
// stays in the private staging folder. Explain how to find it without disclosing the path.
QString replace(const QString& installed, const QString& staged, const QString& original, const Operations& ops);

// The new UI claims the pending launch once, by the identity of the bundle
// actually running. A different copy cannot acknowledge this installation.
bool confirmLaunch(const QString& work, const QString& started, const QString& current);
Launch finishLaunch(const QString& work, const QString& identity, bool stillRunning);

// Preserve the explicitly selected data directory, never the original
// invocation's other arguments (including notification or deep-link URLs).
QStringList launchArguments(const QString& bundle, const QString& dataDir, bool skipUpdates, bool wait);

#ifdef Q_OS_MACOS
bool exchangeBundles(const QString& left, const QString& right);
#endif

}  // namespace heap::update::mac
