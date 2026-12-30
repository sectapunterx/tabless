#pragma once

#include "storage/AsyncSaver.h"

#include <QPointer>
#include <QTimer>

#include <functional>
#include <memory>

namespace heap::review {

// A durable receipt is a precondition for one external write. A subsequent
// coalesced save may cover ours. Queue the continuation so a synchronous
// flush during shutdown never starts a fresh network request.
inline void persistReceipt(QObject* context,
                           storage::AsyncSaver* saver,
                           QTimer* timer,
                           const quint64& currentGeneration,
                           const std::function<void()>& save,
                           const std::function<void(bool)>& ready) {
  if(!saver) {
    ready(false);
    return;
  }
  const auto generation = currentGeneration + 1;
  const QPointer<QObject> alive(context);
  const auto connection = std::make_shared<QMetaObject::Connection>();
  *connection = QObject::connect(
      saver, &storage::AsyncSaver::finished, context, [context, generation, connection, ready](const storage::SaveOutcome& outcome) {
        if(outcome.generation < generation) {
          return;
        }
        QObject::disconnect(*connection);
        QTimer::singleShot(0, context, [ready, ok = outcome.ok] {
          ready(ok);
        });
      });
  if(timer) {
    timer->stop();
  }
  save();
  if(alive && currentGeneration < generation && QObject::disconnect(*connection)) {
    ready(false);
  }
}

}  // namespace heap::review
