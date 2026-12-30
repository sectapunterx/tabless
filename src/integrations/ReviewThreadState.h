#pragma once

#include <QCryptographicHash>
#include <QJsonObject>

namespace heap::review::threads {

// Ids survive edits. Compare the body seen by the reviewer as well, without
// passing the entire last comment back through the confirmation dialog.
inline QString stamp(const QString& body) {
  return body.isEmpty() ? QString() : QString::fromLatin1(QCryptographicHash::hash(body.toUtf8(), QCryptographicHash::Sha256).toHex());
}

struct GitlabState {
  bool any = false;
  bool complete = true;
  bool allClosed = true;
  bool allOpen = true;

  void observe(const QJsonObject& note) {
    if(note.value("system").toBool() || !note.value("resolvable").toBool()) {
      return;
    }
    any = true;
    const auto state = note.value("resolved");
    complete = complete && state.isBool();
    allClosed = allClosed && state.toBool();
    allOpen = allOpen && !state.toBool();
  }

  bool canResolve() const {
    return any && complete && !allClosed;
  }

  bool canReopen() const {
    return any && complete && allClosed;
  }

  // A missing flag or a mixed response cannot confirm that ALL the
  // resolvable notes reached the requested state.
  QJsonValue confirmedState() const {
    if(!any || !complete || (!allOpen && !allClosed)) {
      return QJsonValue::Null;
    }
    return allClosed;
  }
};

}  // namespace heap::review::threads
