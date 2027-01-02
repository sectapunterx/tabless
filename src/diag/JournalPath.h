#pragma once

#include <QDir>
#include <QFile>
#include <QFileInfo>

#include <filesystem>
#include <initializer_list>
#include <system_error>

// Only application-owned components below the selected data folder are
// checked. macOS /var and redirected home folders may themselves be links.
namespace heap::logging::journalPath {

inline bool linked(const QFileInfo& item) {
  return item.isSymLink() || item.isJunction() || item.isAlias() || item.isShortcut();
}

inline QString directory(const QString& root) {
  if(root.isEmpty() || !QDir().mkpath(root)) {
    return {};
  }
  QDir parent(root);
  for(const auto& part : {QStringLiteral("logs"), QStringLiteral("technical")}) {
    QFileInfo child(parent, part);
    if(!child.exists()) {
      if(linked(child)) {
        return {};
      }
      // Another writer may be creating this directory at the same time.
      static_cast<void>(parent.mkdir(part));
      child.refresh();
    }
    if(linked(child) || !child.isDir()) {
      return {};
    }
    parent.setPath(child.absoluteFilePath());
  }
  return parent.absolutePath();
}

struct File {
  QString path;
  bool exists = false;

  bool openAppend(QFile& file) const {
    if(path.isEmpty()) {
      return false;
    }
    file.setFileName(path);
    return file.open(QIODevice::WriteOnly | QIODevice::Append | (exists ? QIODevice::ExistingOnly : QIODevice::NewOnly));
  }
};

enum class Kind { Application, Recovery };

inline File checked(const QString& dir, Kind kind) {
  if(dir.isEmpty()) {
    return {};
  }
  const QFileInfo target(QDir(dir), kind == Kind::Application ? QStringLiteral("tabless.log") : QStringLiteral("recovery.log"));
  if(linked(target)) {
    return {};
  }
  if(target.exists()) {
    std::error_code error;
    if(!target.isFile() || std::filesystem::hard_link_count(target.filesystemFilePath(), error) != 1 || error) {
      return {};
    }
  }
  return {target.filePath(), target.exists()};
}

}  // namespace heap::logging::journalPath
