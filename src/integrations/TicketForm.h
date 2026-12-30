#pragma once

#include "integrations/JiraContentWrite.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>

#include <cmath>

namespace heap::integrations::tickets {

inline QString text(const QJsonObject& o, const char* key) {
  return o.value(QLatin1String(key)).toVariant().toString().trimmed();
}

inline bool validProject(const QString& project, bool gitlab) {
  const auto parts = project.split(QChar('/'));
  if(parts.size() < 2 || (!gitlab && parts.size() != 2)) {
    return false;
  }
  static const QRegularExpression slug(QStringLiteral("^[a-zA-Z0-9._-]+$"));
  for(const auto& part : parts) {
    if(part == QLatin1String(".") || part == QLatin1String("..") || !slug.match(part).hasMatch()) {
      return false;
    }
  }
  return true;
}

inline bool jiraKey(const QString& project, const QString& key) {
  static const QRegularExpression issues(QStringLiteral("^([A-Z][A-Z0-9_]+)-([1-9][0-9]*)$"));
  const auto match = issues.match(key);
  return match.hasMatch() && match.captured(1) == project;
}

inline bool isEpicField(const QJsonObject& field) {
  return text(field.value(QStringLiteral("schema")).toObject(), "custom") == QLatin1String("com.pyxis.greenhopper.jira:gh-epic-link");
}

inline bool jiraEpic(const QJsonObject& type) {
  const auto name = text(type, "name").toLower();
  return type.contains(QStringLiteral("hierarchyLevel")) ? type.value(QStringLiteral("hierarchyLevel")).toInt(-1) == 1
                                                         : name == QLatin1String("epic") || name == QStringLiteral("эпик");
}

inline QString stamp(const QJsonObject& form) {
  return QString::fromLatin1(
      QCryptographicHash::hash(QJsonDocument(form).toJson(QJsonDocument::Compact), QCryptographicHash::Sha256).toHex());
}

inline QJsonObject stamped(QJsonObject form) {
  form.insert(QStringLiteral("stamp"), stamp(form));
  return form;
}

inline QString changed() {
  return QStringLiteral("ticketForm.changed");
}

inline QString unknown() {
  return QStringLiteral("ticketForm.unknown");
}

inline QString invalid() {
  return QStringLiteral("ticketForm.invalid");
}

inline QString jiraDateTime(const QDateTime& dt) {
  const int offset = dt.offsetFromUtc();
  const int minutes = qAbs(offset) / 60;
  return dt.toString(QStringLiteral("yyyy-MM-dd'T'HH:mm:ss.zzz")) + (offset < 0 ? QChar('-') : QChar('+')) +
         QStringLiteral("%1%2").arg(minutes / 60, 2, 10, QChar('0')).arg(minutes % 60, 2, 10, QChar('0'));
}

// Jira uses a map in transitions and older create endpoints, an array in
// newer create endpoints. Keep only the options the user can actually send.

inline QString fieldLabel(const QJsonValue& value, int depth = 0) {
  if(depth > 5) {
    return {};
  }
  if(value.isUndefined() || value.isNull()) {
    return {};
  }
  if(value.isArray()) {
    QStringList pieces;
    for(const auto& item : value.toArray()) {
      const auto part = fieldLabel(item, depth + 1);
      if(!part.isEmpty()) {
        pieces.append(part);
      }
    }
    return pieces.join(QStringLiteral(", "));
  }
  if(!value.isObject()) {
    return value.toVariant().toString();
  }
  const auto item = value.toObject();
  const auto title = text(item.value(QStringLiteral("fields")).toObject(), "summary");
  if(!title.isEmpty()) {
    return text(item, "key") + QStringLiteral(" · ") + title;
  }
  for(const char* label : {"displayName", "filename", "value", "name", "summary", "key", "accountId"}) {
    const auto child = item.value(QLatin1String(label));
    if((child.isString() || child.isDouble()) && !text(item, label).isEmpty()) {
      const auto caption = text(item, label);
      const auto sub = depth < 5 ? fieldLabel(item.value(QStringLiteral("child")), depth + 1) : QString();
      return sub.isEmpty() ? caption : caption + QStringLiteral(" → ") + sub;
    }
  }
  if(item.contains(QStringLiteral("total"))) {
    return text(item, "total");
  }
  if(depth >= 5) {
    return text(item, "id");
  }
  QStringList parts;
  for(auto it = item.begin(); it != item.end(); ++it) {
    if(it.key() == QLatin1String("self") || it.key() == QLatin1String("avatarUrls") || it.key() == QLatin1String("iconUrl")) {
      continue;
    }
    const auto part = fieldLabel(it.value(), depth + 1);
    if(!part.isEmpty()) {
      parts.append(it.key() + QStringLiteral(" · ") + part);
    }
  }
  return parts.join(QChar('\n'));
}

inline QString fieldType(const QString& key, const QJsonObject& schema) {
  const auto type = text(schema, "type");
  const auto custom = text(schema, "custom");
  if((type.isEmpty() || type == QLatin1String("any") || type == QLatin1String("string")) &&
     (key == QLatin1String("duedate") || custom.endsWith(QLatin1String(":datepicker")) ||
      custom.endsWith(QLatin1String(":jpo-custom-field-baseline-start")) ||
      custom.endsWith(QLatin1String(":jpo-custom-field-baseline-end")))) {
    return QStringLiteral("date");
  }
  if(type.isEmpty() && (key == QLatin1String("reporter") || key == QLatin1String("assignee"))) {
    return QStringLiteral("user");
  }
  return type;
}

inline QJsonArray fields(const QJsonValue& value, bool creating, bool server) {
  QJsonArray raw = value.toArray();
  const auto byId = value.toObject();
  for(auto it = byId.constBegin(); it != byId.constEnd(); ++it) {
    auto field = it.value().toObject();
    field.insert(QStringLiteral("key"), it.key());
    raw.append(field);
  }
  QJsonArray result;
  for(const auto& item : raw) {
    const auto f = item.toObject();
    auto key = text(f, "fieldId");
    if(key.isEmpty()) {
      key = text(f, "key");
    }
    if(key.isEmpty()) {
      key = text(f, "id");
    }
    if(creating && (key == QLatin1String("project") || key == QLatin1String("issuetype") || key == QLatin1String("parent") ||
                    key == QLatin1String("summary") || key == QLatin1String("description"))) {
      continue;
    }
    const bool required = f.value(QStringLiteral("required")).toBool() && !f.value(QStringLiteral("hasDefaultValue")).toBool();
    const auto schema = f.value(QStringLiteral("schema")).toObject();
    const auto type = fieldType(key, schema);
    const auto itemType = type == QLatin1String("array") ? text(schema, "items") : type;
    const bool user = itemType == QLatin1String("user");
    const auto identity = server ? QStringLiteral("name") : QStringLiteral("accountId");
    QJsonArray options;
    for(const auto& choice : f.value(QStringLiteral("allowedValues")).toArray()) {
      const auto option = choice.toObject();
      if(option.value(QStringLiteral("disabled")).toBool() || !option.value(QStringLiteral("active")).toBool(true)) {
        continue;
      }
      auto name = user ? text(option, "displayName") : text(option, "name");
      if(name.isEmpty()) {
        name = text(option, "value");
      }
      const auto id = user ? option.value(identity).toString() : text(option, "id");
      if(user && name.isEmpty()) {
        name = id;
      }
      if(!id.isEmpty() && !name.isEmpty()) {
        const QJsonObject payload{{user ? identity : QStringLiteral("id"), id}};
        options.append(QJsonObject{{QStringLiteral("label"), name}, {QStringLiteral("id"), id}, {QStringLiteral("value"), payload}});
        for(const auto& childValue : option.value(QStringLiteral("children")).toArray()) {
          const auto child = childValue.toObject();
          const auto childId = text(child, "id");
          const auto childName = text(child, "value");
          if(childId.isEmpty() || childName.isEmpty() || child.value(QStringLiteral("disabled")).toBool()) {
            continue;
          }
          auto nested = payload;
          nested.insert(QStringLiteral("child"), QJsonObject{{QStringLiteral("id"), childId}});
          options.append(QJsonObject{{QStringLiteral("label"), name + QStringLiteral(" → ") + childName},
                                     {QStringLiteral("id"), id + QChar('/') + childId},
                                     {QStringLiteral("value"), nested}});
        }
      }
    }
    QString kind;
    if(!options.isEmpty()) {
      kind = type == QLatin1String("array") ? QStringLiteral("many") : QStringLiteral("choice");
    } else if((text(schema, "custom").endsWith(QLatin1String(":textarea")) || key == QLatin1String("description") ||
               key == QLatin1String("environment")) &&
              type == QLatin1String("string")) {
      kind = QStringLiteral("textarea");
    } else if(type == QLatin1String("date") || type == QLatin1String("datetime") || type == QLatin1String("number") ||
              type == QLatin1String("string") || type == QLatin1String("user")) {
      kind = type;
    } else if(type == QLatin1String("array") && user) {
      kind = QStringLiteral("users");
    } else if(type == QLatin1String("array") && text(schema, "items") == QLatin1String("string")) {
      kind = QStringLiteral("strings");
    } else if(schema.isEmpty() && key.startsWith(QStringLiteral("customfield_"))) {
      kind = QStringLiteral("string");
    }
    if(key.isEmpty() || (user && !f.value(QStringLiteral("allowedValues")).toArray().isEmpty() && options.isEmpty()) ||
       (f.contains(QStringLiteral("operations")) && !f.value(QStringLiteral("operations")).toArray().contains(QStringLiteral("set")))) {
      kind.clear();
    }
    if(!creating && !required && kind.isEmpty()) {
      continue;
    }
    result.append(QJsonObject{{QStringLiteral("key"), key},
                              {QStringLiteral("label"), text(f, "name").isEmpty() ? key : text(f, "name")},
                              {QStringLiteral("defaultLabel"), fieldLabel(f.value(QStringLiteral("defaultValue")))},
                              {QStringLiteral("mandatory"), f.value(QStringLiteral("required")).toBool()},
                              {QStringLiteral("schemaType"), text(schema, "custom")},
                              {QStringLiteral("kind"), kind},
                              {QStringLiteral("required"), required},
                              {QStringLiteral("options"), options}});
  }
  return result;
}

inline bool fillFields(QJsonObject& payload, const QJsonArray& fields, const QJsonObject& values, bool server) {
  for(const auto& field : fields) {
    const auto f = field.toObject();
    const auto key = text(f, "key");
    const auto value = values.value(key).toString().trimmed();
    const auto kind = text(f, "kind");
    if(value.isEmpty() && !f.value(QStringLiteral("required")).toBool()) {
      continue;
    }
    if(value.isEmpty() || key.isEmpty() || kind.isEmpty() || payload.contains(key)) {
      return false;
    }
    if(kind == QLatin1String("choice") || kind == QLatin1String("many")) {
      QJsonArray selections;
      QSet<QString> seen;
      for(const auto& part : value.split(QChar(','))) {
        if(part.isEmpty() || seen.contains(part)) {
          return false;
        }
        seen.insert(part);
        QJsonObject selected;
        for(const auto& option : f.value(QStringLiteral("options")).toArray()) {
          if(text(option.toObject(), "id") != part) {
            continue;
          }
          if(!selected.isEmpty()) {
            return false;
          }
          selected = option.toObject().value(QStringLiteral("value")).toObject();
        }
        if(selected.isEmpty()) {
          return false;
        }
        selections.append(selected);
      }
      if(kind == QLatin1String("choice") && selections.size() != 1) {
        return false;
      }
      payload.insert(key, kind == QLatin1String("many") ? QJsonValue(selections) : selections.first());
    } else if(kind == QLatin1String("strings")) {
      QJsonArray words;
      for(const auto& part : value.split(QChar(','))) {
        if(part.trimmed().isEmpty()) {
          return false;
        }
        words.append(part.trimmed());
      }
      payload.insert(key, words);
    } else if(kind == QLatin1String("user") || kind == QLatin1String("users")) {
      QJsonArray users;
      QSet<QString> seen;
      for(const auto& part : value.split(QChar(','))) {
        const auto id = part.trimmed();
        if(id.isEmpty() || seen.contains(id)) {
          return false;
        }
        seen.insert(id);
        users.append(QJsonObject{{server ? QStringLiteral("name") : QStringLiteral("accountId"), id}});
      }
      if(kind == QLatin1String("user") && users.size() != 1) {
        return false;
      }
      payload.insert(key, kind == QLatin1String("user") ? users.first() : QJsonValue(users));
    } else if(kind == QLatin1String("textarea")) {
      const auto body = values.value(key).toString();
      const auto encoded = server ? jiraDescriptionForServer(body, {}) : jiraDescriptionForCloud(body, {});
      if(!encoded.ok || encoded.value.isNull() || encoded.value.isUndefined()) {
        return false;
      }
      payload.insert(key, encoded.value);
    } else if(kind == QLatin1String("number")) {
      bool ok = false;
      const auto n = value.toDouble(&ok);
      if(!ok || !std::isfinite(n)) {
        return false;
      }
      payload.insert(key, n);
    } else if(kind == QLatin1String("datetime")) {
      const auto dt = QDateTime::fromString(value, Qt::ISODate);
      if(!dt.isValid() || dt.timeSpec() == Qt::LocalTime) {
        return false;
      }
      payload.insert(key, jiraDateTime(dt));
    } else if(kind == QLatin1String("date")) {
      if(!QDate::fromString(value, Qt::ISODate).isValid()) {
        return false;
      }
      payload.insert(key, value);
    } else if(kind == QLatin1String("string")) {
      payload.insert(key, value);
    } else {
      return false;
    }
  }
  return true;
}

}  // namespace heap::integrations::tickets
