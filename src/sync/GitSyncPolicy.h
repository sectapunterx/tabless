#pragma once

#include "Models.h"

#include <QDir>
#include <QJsonArray>
#include <QJsonObject>
#include <QUrl>
#include <QUuid>

namespace heap::sync {

// Git addresses are stored in the workspace and shown in previews. Keep
// credentials in Git's credential manager, even when a paste put the token
// in the username rather than the password. SCP-style SSH and local paths
// are not HTTP URLs.
inline bool allowedRemote(const QString& address) {
  const auto text = address.trimmed();
  if(text.isEmpty() || text.startsWith('-') || text.contains(QChar::Null) || text.contains('\r') || text.contains('\n')) {
    return false;
  }
  const bool http = text.startsWith("http:", Qt::CaseInsensitive) || text.startsWith("https:", Qt::CaseInsensitive);
  if(!http && !text.contains("://")) {
    return QDir::isAbsolutePath(text) || (!text.contains('?') && !text.contains('#'));
  }
  const QUrl url(text, QUrl::StrictMode);
  if(!url.isValid() || url.hasQuery() || url.hasFragment() || !url.password().isEmpty()) {
    return false;
  }
  return !http || (!url.host().isEmpty() && url.userInfo().isEmpty() && !url.authority().contains('@'));
}

inline bool discardUnsafeRemote(QJsonObject& app) {
  const auto remote = app.value("gitSync").toObject().value("remote").toString();
  if(remote.isEmpty() || allowedRemote(remote)) {
    return false;
  }
  app.remove("gitSync");
  return true;
}

// The human-readable profile slug can be reused. Creation times distinguish
// independent copies on different devices. A local revision also distinguishes
// remove/create round trips within the same millisecond, including while the
// confirmation dialog is open. It is not part of a portable profile.
inline QJsonObject profileInstances(const QVector<Profile>& profiles) {
  QJsonObject instances;
  for(const Profile& profile : profiles) {
    instances.insert(profile.id, QJsonArray{profile.name, profile.createdAt.toMSecsSinceEpoch()});
  }
  return instances;
}

inline void renewScope(QJsonObject& settings) {
  settings.insert(QStringLiteral("gitSyncRevision"), QUuid::createUuid().toString(QUuid::WithoutBraces));
}

// A recovered document can help locate the user's repository. Its old
// permission to upload profiles or run in the background is not portable.
inline void resetRestoredScope(QJsonObject& state) {
  auto settings = state.value("settings").toObject();
  auto app = settings.value("app").toObject();
  if(discardUnsafeRemote(app)) {
    settings.insert("app", app);
  }
  auto sync = app.value("gitSync").toObject();
  if(!sync.isEmpty()) {
    sync.remove("approvedScope");
    sync.remove("autoSync");
    app.insert("gitSync", sync);
    settings.insert("app", app);
  }
  if(!settings.isEmpty()) {
    renewScope(settings);
    state.insert("settings", settings);
  }
}

}  // namespace heap::sync
