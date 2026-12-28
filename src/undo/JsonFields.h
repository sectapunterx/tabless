#pragma once

#include <QJsonObject>
#include <QSet>
#include <QString>

#include <utility>

namespace heap::undo {

// Apply only the fields of a map that the recorded operation changed.
// Preflight all maps before changing the first one.
inline QJsonObject rebaseFields(const QJsonObject& now, const QJsonObject& from, const QJsonObject& to, bool* clean) {
  QJsonObject out = now;
  bool ok = true;
  QSet<QString> keys;
  for(auto it = from.constBegin(); it != from.constEnd(); ++it) {
    keys.insert(it.key());
  }
  for(auto it = to.constBegin(); it != to.constEnd(); ++it) {
    keys.insert(it.key());
  }
  for(const QString& k : std::as_const(keys)) {
    const QJsonValue a = from.value(k);
    const QJsonValue b = to.value(k);
    if(a == b) {
      continue;
    }
    ok = ok && now.value(k) == a;
    if(b.isUndefined()) {
      out.remove(k);
    } else {
      out.insert(k, b);
    }
  }
  if(clean != nullptr) {
    *clean = ok;
  }
  return out;
}

}  // namespace heap::undo
