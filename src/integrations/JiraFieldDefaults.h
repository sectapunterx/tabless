#pragma once

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSettings>

// Local form preferences, independent of a draft, its parent and the current search filter.
// The connection address includes the profile, site and account. Never store a token.
namespace heap::integrations::jiraFields {

inline QString fileName(const QString& dir) {
  return dir + QStringLiteral("/jira-fields.ini");
}

inline QString scope(const QString& connection, const QString& project, const QString& type) {
  const auto data = QJsonDocument(QJsonArray{connection, project, type}).toJson(QJsonDocument::Compact);
  return QString::fromLatin1(QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
}

inline QJsonObject read(const QString& dir, const QString& key) {
  QSettings store(fileName(dir), QSettings::IniFormat);
  const auto data = store.value(key).toByteArray();
  return QJsonDocument::fromJson(data).object();
}

inline bool write(const QString& dir, const QString& key, const QJsonObject& before, const QJsonObject& after) {
  QSettings store(fileName(dir), QSettings::IniFormat);
  const auto original = store.value(key).toByteArray();
  const auto parsed = QJsonDocument::fromJson(original);
  if(store.status() != QSettings::NoError || (!original.isEmpty() && !parsed.isObject()) || parsed.object() != before) {
    return false;
  }
  if(after.isEmpty()) {
    store.remove(key);
  } else {
    const auto bytes = QJsonDocument(after).toJson(QJsonDocument::Compact);
    if(bytes.size() > 256 * 1024) {
      return false;
    }
    store.setValue(key, bytes);
  }
  store.sync();
  return store.status() == QSettings::NoError;
}

}  // namespace heap::integrations::jiraFields
