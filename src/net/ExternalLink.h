#pragma once

#include <QString>
#include <QUrl>

// Which links the app hands to the system to open. Every link that leaves the
// app goes through AppController::openExternalLink, which asks this first.
//
// A link from a calendar invitation, a tracker or a CI answer is written by
// someone else. The shell opens any scheme it knows: file://host/share/x.exe
// runs a program from a share, smb:// and file://host leak the Windows login
// hash, ms-settings:, search-ms: and the like start handlers with the sender's
// arguments. So only the web and mail open: https/http with a host and no
// user:password@, and mailto.

namespace heap::net {

inline bool isOpenableExternalLink(const QUrl& url) {
  if(!url.isValid()) {
    return false;
  }
  const QString scheme = url.scheme().toLower();
  if(scheme == QLatin1String("mailto")) {
    return !url.path().isEmpty();
  }
  if(scheme != QLatin1String("https") && scheme != QLatin1String("http")) {
    return false;
  }
  return !url.host().isEmpty() && url.userInfo().isEmpty();
}

inline bool isOpenableExternalLink(const QString& url) {
  return isOpenableExternalLink(QUrl(url.trimmed(), QUrl::StrictMode));
}

}  // namespace heap::net
