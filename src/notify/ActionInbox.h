#pragma once

#include <QCryptographicHash>
#include <QDateTime>
#include <QFile>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSet>
#include <QString>

#include <utility>

namespace heap::notify {

// One local decision for one reason at one address. A new comment or CI
// attempt is a new revision of that decision, never another copy of it.
class ActionInbox {
 public:
  static QString keyFor(const QJsonObject& item) {
    QJsonArray tuple;
    for(const char* key : {"profile", "provider", "scope", "subject", "kind", "thread"}) {
      tuple.append(item.value(QLatin1String(key)).toString());
    }
    return QString::fromLatin1(
        QCryptographicHash::hash(QJsonDocument(tuple).toJson(QJsonDocument::Compact), QCryptographicHash::Sha256).toHex());
  }

  static bool deferred(const QJsonObject& item, const QDateTime& now) {
    return QDateTime::fromString(item.value(QStringLiteral("until")).toString(), Qt::ISODateWithMs) > now;
  }

  static bool closed(const QJsonObject& item) {
    return item.value(QStringLiteral("done")).toBool() || item.value(QStringLiteral("settled")).toBool();
  }

  bool observe(QJsonObject item, const QDateTime& now) {
    if(!valid(item) || !now.isValid()) {
      return false;
    }
    const auto key = keyFor(item);
    const auto old = m_rows.value(key);
    // The branch watcher can report a result before the matching tracker
    // job ids arrive. Attaching those ids must not wake a snoozed alert.
    const bool enriched =
        item.value(QStringLiteral("kind")) == QLatin1String("ci") && !old.isEmpty() && !old.value(QStringLiteral("settled")).toBool() &&
        old.value(QStringLiteral("state")) == item.value(QStringLiteral("state")) &&
        old.value(QStringLiteral("head")) == item.value(QStringLiteral("head")) &&
        old.value(QStringLiteral("attempt")).toString().isEmpty() && !item.value(QStringLiteral("attempt")).toString().isEmpty();
    const bool same = enriched || old.value(QStringLiteral("revision")) == item.value(QStringLiteral("revision"));
    const auto at = QStringLiteral("at");
    item.insert(QStringLiteral("id"), key);
    item.insert(at, same ? old.value(at) : QJsonValue(now.toUTC().toString(Qt::ISODateWithMs)));
    if(same) {
      for(const char* property : {"read", "until", "done", "remoteRead"}) {
        const auto name = QLatin1String(property);
        if(!item.contains(name) && old.contains(name)) {
          item.insert(name, old.value(name));
        }
      }
    }
    if(item == old) {
      return false;
    }
    m_rows.insert(key, item);
    return true;
  }

  // Settle only a reason the source actually answered for. A timeout, a
  // changed filter or a partial list cannot clear yesterday's queue.
  bool settle(const QString& key) {
    auto it = m_rows.find(key);
    if(it == m_rows.end() || it->value(QStringLiteral("settled")).toBool()) {
      return false;
    }
    it->insert(QStringLiteral("settled"), true);
    it->insert(QStringLiteral("read"), true);
    it->remove(QStringLiteral("until"));
    return true;
  }

  bool act(const QString& key, const QString& revision, const QString& command, const QDateTime& now) {
    auto it = m_rows.find(key);
    if(it == m_rows.end() || revision != it->value(QStringLiteral("revision")).toString() || !now.isValid()) {
      return false;
    }
    const auto before = *it;
    if(command == QLatin1String("read") || command == QLatin1String("unread")) {
      it->insert(QStringLiteral("read"), command == QLatin1String("read"));
    } else if(command == QLatin1String("done") || command == QLatin1String("restore")) {
      const bool done = command == QLatin1String("done");
      it->insert(QStringLiteral("done"), done);
      it->insert(QStringLiteral("read"), done);
      it->remove(QStringLiteral("until"));
      if(!done) {
        it->remove(QStringLiteral("settled"));
      }
    } else if(!closed(*it) && (command == QLatin1String("hour") || command == QLatin1String("tomorrow"))) {
      const auto returnAt = command == QLatin1String("hour") ? now.addSecs(3600) : QDateTime(now.date().addDays(1), QTime(9, 0));
      it->insert(QStringLiteral("until"), returnAt.toUTC().toString(Qt::ISODateWithMs));
      it->insert(QStringLiteral("read"), false);
    } else {
      return false;
    }
    return *it != before;
  }

  const QHash<QString, QJsonObject>& rows() const {
    return m_rows;
  }

  bool confirmRemoteRead(const QString& key, const QString& revision, const QString& checkedVersion) {
    auto it = m_rows.find(key);
    if(it == m_rows.end() || checkedVersion.isEmpty() || it->value(QStringLiteral("revision")).toString() != revision) {
      return false;
    }
    it->insert(QStringLiteral("remoteRead"), checkedVersion);
    return true;
  }

  bool load(const QString& path) {
    QFile f(path);
    if(!f.exists()) {
      return true;
    }
    if(!f.open(QIODevice::ReadOnly)) {
      return false;
    }
    const auto root = QJsonDocument::fromJson(f.readAll()).object();
    if(root.value(QStringLiteral("version")).toInt() != 1 || !root.value(QStringLiteral("items")).isArray()) {
      return false;
    }
    QHash<QString, QJsonObject> next;
    const auto items = root.value(QStringLiteral("items")).toArray();
    for(const auto& value : items) {
      const auto item = value.toObject();
      const auto key = item.value(QStringLiteral("id")).toString();
      if(!valid(item) || key != keyFor(item) || next.contains(key)) {
        return false;
      }
      next.insert(key, item);
    }
    m_rows = std::move(next);
    return true;
  }

  bool save(const QString& path) const {
    QJsonArray items;
    for(const auto& item : m_rows) {
      items.append(item);
    }
    const auto data =
        QJsonDocument(QJsonObject{{QStringLiteral("version"), 1}, {QStringLiteral("items"), items}}).toJson(QJsonDocument::Compact);
    QSaveFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(data) == data.size() && file.commit();
  }

 private:
  static bool valid(const QJsonObject& item) {
    for(const char* field : {"profile", "provider", "scope", "subject", "kind", "revision"}) {
      if(item.value(QLatin1String(field)).toString().isEmpty()) {
        return false;
      }
    }
    return true;
  }

  QHash<QString, QJsonObject> m_rows;
};

}  // namespace heap::notify
