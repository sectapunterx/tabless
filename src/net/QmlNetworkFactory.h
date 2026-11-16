#pragma once

#include <QQmlNetworkAccessManagerFactory>

namespace heap::net {

// QQmlEngine's managers (pictures in notes, remote images) come from
// heap::net::Network too, so they follow Settings → Network.
class QmlNetworkFactory : public QQmlNetworkAccessManagerFactory {
 public:
  QNetworkAccessManager* create(QObject* parent) override;
};

}  // namespace heap::net
