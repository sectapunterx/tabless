#pragma once

#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>

namespace heap::integrations {

// Request-local metadata. A GraphQL query and a mutation share a POST
// endpoint. Only the latter should revoke write grants on a 403, even if a
// background tracker pull happens to be running at the same time.
inline constexpr auto readOnlyQueryAttribute = QNetworkRequest::User;

inline bool deniedWriteOrPull(const QNetworkReply& reply, bool pulling) {
  const auto operation = reply.operation();
  if(operation == QNetworkAccessManager::GetOperation || operation == QNetworkAccessManager::HeadOperation) {
    return pulling;
  }
  return !reply.request().attribute(readOnlyQueryAttribute).toBool();
}

}  // namespace heap::integrations
