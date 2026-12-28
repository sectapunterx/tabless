#pragma once

#include "ProviderDescriptor.h"

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrl>
#include <QUuid>
#include <QVariantMap>

namespace heap::integrations::connections {

inline bool supported(const QString& provider) {
  return provider == QLatin1String("jira") || provider == QLatin1String("gitlab") || provider == QLatin1String("github");
}

// The original connection retains all of its storage keys. Named slots
// have opaque ids. Neither a renamed label nor a changed URL is a key.
inline QString slot(const QJsonObject& cfg) {
  return cfg.contains(QStringLiteral("connectionId")) ? cfg.value(QStringLiteral("connectionId")).toString() : QStringLiteral("primary");
}

inline bool valid(const QString& id) {
  const QUuid uuid(id);
  return id == QLatin1String("primary") || (!uuid.isNull() && id == uuid.toString(QUuid::WithoutBraces));
}

inline QString secret(const QString& id, const QString& field) {
  if(!valid(id) || field.isEmpty() || field.contains(QChar('/')) || field.startsWith(QStringLiteral("connection."))) {
    return {};
  }
  return id == QLatin1String("primary") ? field : QStringLiteral("connection.") + id + QChar('.') + field;
}

// Scope still changes with the filter, but a different filter on the same
// connection must find a previous card and its local notes. Old 12-hex
// fingerprints and pre-scope cards belong to the original connection.
inline QString scopePrefix(const QString& scope) {
  const auto separator = scope.indexOf(QChar(':'));
  return separator < 0 ? QString() : scope.left(separator + 1);
}

inline bool sameSlot(const QString& left, const QString& right) {
  return scopePrefix(left) == scopePrefix(right);
}

// A local draft or uncertain receipt follows the account, not the query.
// A filter edit cannot justify resending an issue creation or CI retry.
// Keep this separate from the full pull scope used to approve a write.
inline QString accountScope(const QString& provider, const QVariantMap& cfg, const QString& pullScope) {
  if(pullScope.isEmpty() || !supported(provider)) {
    return pullScope;
  }
  QJsonArray owner{provider};
  for(const auto* field : {"connectionId", "accountId", "host", "baseUrl", "siteUrl", "cloudId", "email"}) {
    owner.append(cfg.value(QLatin1String(field)).toString().trimmed());
  }
  const auto bytes = QJsonDocument(owner).toJson(QJsonDocument::Compact);
  return QStringLiteral("draft:") + QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex());
}

inline QString reviewKey(const QString& url, const QString& scope) {
  const auto prefix = scopePrefix(scope);
  return prefix.isEmpty() ? url : prefix + QChar('\n') + url;
}

// Project a card into an inactive slot. Never copy write grants, tokens,
// nested slots, login forms, errors, server responses or provider caches.
inline QJsonObject saved(const ProviderDescriptor& descriptor, const QJsonObject& cfg) {
  const auto id = slot(cfg);
  if(!supported(descriptor.id) || !valid(id)) {
    return {};
  }
  QJsonObject result;
  const auto copy = [&](const QString& name) {
    if(name.isEmpty() || name.startsWith(QStringLiteral("write")) || name == QLatin1String("refreshToken") ||
       descriptor.secretKeys.contains(name)) {
      return;
    }
    const auto value = cfg.value(name);
    if(value.isString() || value.isBool() || value.isDouble()) {
      result.insert(name, value);
    }
  };
  for(const auto& field : descriptor.uiFields) {
    if(!field.secret) {
      copy(field.key);
    }
  }
  for(const auto* name : {"connectionId",
                          "connectionName",
                          "profileId",
                          "profileBinding",
                          "accountId",
                          "account",
                          "login",
                          "username",
                          "clientId",
                          "authMode",
                          "cloudId",
                          "siteUrl",
                          "tokenExpiresAt",
                          "connected",
                          "enabled",
                          "autoSync",
                          "ciFacts",
                          "reviewFold",
                          "reviewMovable"}) {
    copy(QLatin1String(name));
  }
  copy(descriptor.reviewEnabledKey);
  copy(descriptor.reviewRolesKey);
  // A URL containing embedded credentials cannot be safely remembered
  // or normalized into a different authentication destination.
  for(const auto* field : {"siteUrl", "host", "baseUrl"}) {
    const auto address = result.value(QLatin1String(field)).toString().trimmed();
    if(address.isEmpty()) {
      continue;
    }
    const auto url = QUrl::fromUserInput(address);
    if(!url.isValid() || !url.userInfo().isEmpty() || url.hasQuery() || url.hasFragment() ||
       (url.scheme() != QLatin1String("http") && url.scheme() != QLatin1String("https"))) {
      return {};
    }
  }
  QJsonArray held;
  for(const auto& value : cfg.value(QStringLiteral("heldSecrets")).toArray()) {
    const auto name = value.toString();
    if(descriptor.secretKeys.contains(name) || name == QLatin1String("refreshToken")) {
      held.append(name);
    }
  }
  if(!held.isEmpty()) {
    result.insert(QStringLiteral("heldSecrets"), held);
  }
  // The user's explicit status mapping is part of their connection.
  QJsonObject map;
  const auto statuses = cfg.value(QStringLiteral("statusMap")).toObject();
  for(auto it = statuses.begin(); it != statuses.end(); ++it) {
    if(it.value().isString()) {
      map.insert(it.key(), it.value());
    }
  }
  if(!map.isEmpty()) {
    result.insert(QStringLiteral("statusMap"), map);
  }
  QJsonObject dismissed;
  const auto byProfile = cfg.value(QStringLiteral("dismissedTasks")).toObject();
  for(auto it = byProfile.begin(); it != byProfile.end(); ++it) {
    QJsonArray ids;
    for(const auto& item : it.value().toArray()) {
      if(item.isString()) {
        ids.append(item);
      }
    }
    if(!ids.isEmpty()) {
      dismissed.insert(it.key(), ids);
    }
  }
  if(!dismissed.isEmpty()) {
    result.insert(QStringLiteral("dismissedTasks"), dismissed);
  }
  return result;
}

}  // namespace heap::integrations::connections
