#include "sync/JsonMerger.h"

#include <QHash>
#include <QJsonArray>
#include <QSet>
#include <QStringList>

#include <algorithm>
#include <utility>

namespace heap::sync {

namespace {

const QLatin1String kId("id");
const QLatin1String kUpdatedAt("updatedAt");
const QLatin1String kCreatedAt("createdAt");

QString joinPath(const QString& prefix, const QString& key) {
  QString part = key;
  part.replace('~', QStringLiteral("~0")).replace('/', QStringLiteral("~1"));
  return prefix + QLatin1Char('/') + part;
}

QString idOf(const QJsonValue& v) {
  return v.isObject() ? v.toObject().value(kId).toString() : QString();
}

bool isIdObject(const QJsonValue& v) {
  return v.isObject() && !v.toObject().value(kId).toString().isEmpty();
}

struct Decisions {
  QVector<MergeConflict>& unresolved;
  const QVector<MergeChoice>& choices;

  QJsonValue choose(
      const QString& path, const QJsonValue& base, const QJsonValue& local, const QJsonValue& remote, const QJsonValue& fallback) {
    for(const auto& [conflict, useRemote] : choices) {
      if(conflict.path == path && conflict.localValue == local && conflict.remoteValue == remote && conflict.baseValue == base) {
        return useRemote ? remote : local;
      }
    }
    unresolved.append({path, base, local, remote});
    return fallback;
  }
};

// Forward decls for the mutual recursion.
QJsonObject mergeObject(
    const QJsonObject& base, const QJsonObject& local, const QJsonObject& remote, const QString& path, Decisions& conflicts);
QJsonArray mergeArray(const QJsonArray& base, const QJsonArray& local, const QJsonArray& remote, const QString& path, Decisions& conflicts);

// Resolve one value slot. Returns the chosen value; if the slot should be
// absent from the parent (both sides deleted, or delete-vs-unchanged), returns
// Undefined. `key` is the leaf name (for the createdAt special-case).
QJsonValue mergeValue(const QString& key,
                      const QString& path,
                      const QJsonValue& b,
                      const QJsonValue& l,
                      const QJsonValue& r,
                      Decisions& conflicts,
                      bool wholeRecord) {
  if(l == r) {
    return l;  // both agree (Undefined == Undefined → key dropped)
  }
  if(l == b) {
    return r;  // only remote changed (incl. remote deletion → Undefined)
  }
  if(r == b) {
    return l;  // only local changed
  }

  // Both diverged from base and from each other.
  if(wholeRecord) {
    // The address, version, text and any pending receipt describe one
    // operation. A field-wise merge could silently confirm the wrong body.
    return conflicts.choose(path, b, l, r, l);
  }
  if((key == QLatin1String("updated") || key == kUpdatedAt) && l.isString() && r.isString()) {
    return l.toString() > r.toString() ? l : r;
  }
  if(key == kCreatedAt && l.isString() && r.isString()) {
    return l.toString() <= r.toString() ? l : r;  // earlier timestamp wins
  }
  if(l.isObject() && r.isObject()) {
    return mergeObject(b.isObject() ? b.toObject() : QJsonObject(), l.toObject(), r.toObject(), path, conflicts);
  }
  if(l.isArray() && r.isArray()) {
    return mergeArray(b.isArray() ? b.toArray() : QJsonArray(), l.toArray(), r.toArray(), path, conflicts);
  }
  return conflicts.choose(path, b, l, r, l);  // keep local; conflict recorded
}

QJsonObject mergeObject(
    const QJsonObject& base, const QJsonObject& local, const QJsonObject& remote, const QString& path, Decisions& conflicts) {
  QStringList keys;
  for(const QString& k : base.keys()) {
    keys << k;
  }
  for(const QString& k : local.keys()) {
    if(!keys.contains(k)) {
      keys << k;
    }
  }
  for(const QString& k : remote.keys()) {
    if(!keys.contains(k)) {
      keys << k;
    }
  }

  // Distinct draft addresses and work sessions are independent. Two
  // changes to the same one need a decision about the complete record.
  const bool byAddress = path.endsWith(QLatin1String("/local/issueDrafts")) || path.endsWith(QLatin1String("/local/reviewDrafts")) ||
                         path.endsWith(QLatin1String("/local/trackerDrafts")) || path.endsWith(QLatin1String("/local/worklogs")) ||
                         path.endsWith(QLatin1String("/local/reviewLinks"));
  QJsonObject out;
  for(const QString& k : keys) {
    const QJsonValue merged = mergeValue(k, joinPath(path, k), base.value(k), local.value(k), remote.value(k), conflicts, byAddress);
    if(!merged.isUndefined()) {
      out.insert(k, merged);
    }
  }
  return out;
}

// Element-level LWW for a task/person/event that both sides edited differently.
QJsonValue mergeElement(const QString& path, const QJsonValue& b, const QJsonValue& l, const QJsonValue& r, Decisions& conflicts) {
  // Clocks describe freshness, not intent. Preserve edits to independent
  // fields and ask about changes to the same content even across clock skew.
  if(b.isObject() && l.isObject() && r.isObject()) {
    return mergeObject(b.toObject(), l.toObject(), r.toObject(), path, conflicts);
  }
  return conflicts.choose(path, b, l, r, l);
}

QJsonArray mergeArray(
    const QJsonArray& base, const QJsonArray& local, const QJsonArray& remote, const QString& path, Decisions& conflicts) {
  // If any element isn't an id-carrying object, treat the whole array as opaque.
  auto allIdObjects = [](const QJsonArray& a) {
    QSet<QString> seen;
    for(const QJsonValue& v : a) {
      if(!isIdObject(v) || seen.contains(idOf(v))) {
        return false;
      }
      seen.insert(idOf(v));
    }
    return true;
  };
  if(!allIdObjects(base) || !allIdObjects(local) || !allIdObjects(remote)) {
    // Fall back to scalar-style resolution on the array as a whole.
    if(local == remote) {
      return local;
    }
    if(local == base) {
      return remote;
    }
    if(remote == base) {
      return local;
    }
    return conflicts.choose(path, base, local, remote, local).toArray();
  }

  auto byId = [](const QJsonArray& a) {
    QHash<QString, QJsonValue> m;
    for(const QJsonValue& v : a) {
      m.insert(idOf(v), v);
    }
    return m;
  };
  const QHash<QString, QJsonValue> bm = byId(base);
  const QHash<QString, QJsonValue> lm = byId(local);
  const QHash<QString, QJsonValue> rm = byId(remote);

  QSet<QString> ids;
  for(const QString& id : lm.keys()) {
    ids.insert(id);
  }
  for(const QString& id : rm.keys()) {
    ids.insert(id);
  }

  QVector<QJsonValue> kept;
  auto sortedIds = ids.values();
  std::sort(sortedIds.begin(), sortedIds.end());
  for(const QString& id : std::as_const(sortedIds)) {
    const bool hb = bm.contains(id);
    const bool hl = lm.contains(id);
    const bool hr = rm.contains(id);
    const QJsonValue b = hb ? bm.value(id) : QJsonValue(QJsonValue::Undefined);
    const QJsonValue l = hl ? lm.value(id) : QJsonValue(QJsonValue::Undefined);
    const QJsonValue r = hr ? rm.value(id) : QJsonValue(QJsonValue::Undefined);
    const QString elemPath = joinPath(path, id);

    if(hl && hr) {
      if(l == r) {
        kept.append(l);
      } else if(hb && l == b) {
        kept.append(r);  // only remote edited
      } else if(hb && r == b) {
        kept.append(l);  // only local edited
      } else if(path.endsWith("/local/sessions")) {
        // Taking a start from one correction and an end from the other
        // could create an interval nobody recorded.
        kept.append(conflicts.choose(elemPath, b, l, r, l));
      } else {
        kept.append(mergeElement(elemPath, b, l, r, conflicts));  // both edited / both added
      }
    } else if(hl && !hr) {
      if(!hb) {
        kept.append(l);  // local add
      } else if(l == b) {
        // remote deleted, local unchanged → drop
      } else {
        kept.append(conflicts.choose(elemPath, b, l, r, l));
      }
    } else if(!hl && hr) {
      if(!hb) {
        kept.append(r);  // remote add
      } else if(r == b) {
        // local deleted, remote unchanged → drop
      } else {
        kept.append(conflicts.choose(elemPath, b, l, r, r));
      }
    }
  }

  // Some arrays are ordered by the user. Keep that order when the other
  // device only edited item fields. Two incompatible reorders require a choice.
  if(path.endsWith("/statuses") || path.endsWith("/savedViews") || path.endsWith("/notes") || path.endsWith("/checklist")) {
    const auto order = [](const QJsonArray& list) {
      QStringList result;
      for(const auto& row : list) {
        result.append(idOf(row));
      }
      return result;
    };
    const QStringList lo = order(local);
    const QStringList ro = order(remote);
    const QStringList bo = order(base);
    // Compare the relative order of shared items. An insert or delete on a
    // different machine must not mask a reorder or discard field edits.
    QSet<QString> shared(lo.cbegin(), lo.cend());
    shared.intersect(QSet<QString>(ro.cbegin(), ro.cend()));
    shared.intersect(QSet<QString>(bo.cbegin(), bo.cend()));
    const auto common = [&](const QStringList& list) {
      QStringList result;
      for(const auto& id : list) {
        if(shared.contains(id)) {
          result.append(id);
        }
      }
      return result;
    };
    const auto lb = common(lo);
    const auto rb = common(ro);
    const auto bb = common(bo);
    bool useRemote = lb == bb && rb != bb;
    if(lb != rb && lb != bb && rb != bb) {
      const auto left = QJsonArray::fromStringList(lo);
      const auto right = QJsonArray::fromStringList(ro);
      useRemote = conflicts.choose(joinPath(path, QStringLiteral("@order")), QJsonArray::fromStringList(bo), left, right, left) == right;
    }
    const auto& primary = useRemote ? ro : lo;
    const auto& other = useRemote ? lo : ro;
    const QSet<QString> primaryIds(primary.cbegin(), primary.cend());
    QHash<QString, QStringList> inserts;
    QStringList pending;
    for(const auto& id : other) {
      if(!primaryIds.contains(id)) {
        pending.append(id);
      } else if(!pending.isEmpty()) {
        inserts.insert(id, pending);
        pending.clear();
      }
    }
    QHash<QString, int> position;
    const auto record = [&](const QString& id) {
      position.insert(id, static_cast<int>(position.size()));
    };
    for(const auto& id : primary) {
      for(const auto& extra : inserts.value(id)) {
        record(extra);
      }
      record(id);
    }
    for(const auto& id : pending) {
      record(id);
    }
    std::sort(kept.begin(), kept.end(), [&](const QJsonValue& a, const QJsonValue& b) {
      return position.value(idOf(a), -1) < position.value(idOf(b), -1);
    });
  } else {
    std::sort(kept.begin(), kept.end(), [](const QJsonValue& a, const QJsonValue& b) {
      return idOf(a) < idOf(b);
    });
  }
  QJsonArray out;
  for(const QJsonValue& v : kept) {
    if(!v.isUndefined()) {
      out.append(v);
    }
  }
  return out;
}

}  // namespace

MergeResult JsonMerger::merge(const QJsonObject& base,
                              const QJsonObject& local,
                              const QJsonObject& remote,
                              const QVector<MergeChoice>& choices,
                              const QString& rootPath) {
  MergeResult res;
  Decisions decisions{res.conflicts, choices};
  res.merged = mergeObject(base, local, remote, rootPath, decisions);
  res.ok = res.conflicts.isEmpty();
  return res;
}

}  // namespace heap::sync
