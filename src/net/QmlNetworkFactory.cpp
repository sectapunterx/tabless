#include "net/Network.h"
#include "net/QmlNetworkFactory.h"

namespace heap::net {

QNetworkAccessManager* QmlNetworkFactory::create(QObject* parent) {
  return Network::instance().createManager(parent);
}

}  // namespace heap::net
