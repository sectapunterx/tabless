#pragma once

#include "integrations/ReplyError.h"

#include <QNetworkAccessManager>
#include <QNetworkRequest>

namespace heap::integrations {

// Bound inactivity, not the duration of a large transfer. Keep the policy
// on each read: the same manager also submits irreversible writes.
inline void limitReadTimeout(QNetworkRequest& request, const QNetworkAccessManager* manager) {
  constexpr int idleMs = 30000;
  const int configured = manager->transferTimeout();
  request.setTransferTimeout(configured > 0 ? qMin(configured, idleMs) : idleMs);
}

inline int readStatus(QNetworkReply* reply) {
  const int status = replyHttpStatus(reply);
  // An idle timeout after a 200 header is still a failed read.
  return reply->error() != QNetworkReply::NoError && status < 400 ? 0 : status;
}

}  // namespace heap::integrations
