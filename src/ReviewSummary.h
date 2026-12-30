#pragma once

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStringList>

#include <algorithm>

namespace heap::review::summary {

// A GitHub review body is a separate local draft. The outer draft address
// already owns the profile, account and PR URL. This part identifies only
// the diff revision and the exact set of inline threads, independent of order.
inline bool isSummary(const QString& thread) {
  return thread.startsWith(QLatin1String("summary:"));
}

inline QJsonArray address(const QString& thread) {
  if(!isSummary(thread)) {
    return {};
  }
  const auto data = QJsonDocument::fromJson(thread.mid(8).toUtf8()).array();
  if(data.size() != 5 || data.at(0).toString().isEmpty() || data.at(1).toString().isEmpty() || !data.at(2).isString() ||
     data.at(3).toString().isEmpty() || data.at(4).toArray().isEmpty()) {
    return {};
  }
  QString previous;
  const auto lines = data.at(4).toArray();
  for(const auto& item : lines) {
    const auto line = item.toString();
    if(!line.startsWith(QLatin1String("line:")) || line <= previous) {
      return {};
    }
    previous = line;
  }
  return data;
}

inline bool sameVersion(const QJsonArray& group, const QJsonObject& row) {
  return group.size() == 5 && group.at(0) == row.value("head") && group.at(1) == row.value("base") &&
         group.at(2).toString() == row.value("start").toString() && group.at(3) == row.value("target");
}

inline bool matches(const QString& thread, const QJsonObject& version, QStringList members) {
  const auto group = address(thread);
  members.sort(Qt::CaseSensitive);
  return sameVersion(group, version) && group.at(4).toArray() == QJsonArray::fromStringList(members);
}

inline QString normalized(QString text) {
  return text.replace(QStringLiteral("\r\n"), QStringLiteral("\n")).trimmed();
}

inline QString digest(const QString& text) {
  return QString::fromLatin1(QCryptographicHash::hash(normalized(text).toUtf8(), QCryptographicHash::Sha256).toHex());
}

// A delayed acknowledgement may arrive after the dialog closed, via a
// separate GET, or after a manual verification of exactly one lost receipt.
// Advance only the original summary. Keep newer text even if it is identical.
inline void acknowledge(QJsonObject& drafts, const QJsonArray& owner, const QJsonObject& receipt) {
  const auto id = receipt.value("summaryId").toString();
  const auto group = receipt.value("group").toString();
  const auto line = receipt.value("thread").toString();
  if(id.isEmpty() || group.isEmpty() || owner.size() != 3 || line.isEmpty()) {
    return;
  }
  for(auto it = drafts.constBegin(); it != drafts.constEnd(); ++it) {
    if(!it.key().contains(QLatin1String("summary:"))) {
      continue;
    }
    auto saved = it.value().toObject();
    if(saved.value("summaryId") != id) {
      continue;
    }
    const auto key = it.key();
    auto actor = QJsonDocument::fromJson(key.toUtf8()).array();
    if(actor.size() != 4) {
      continue;
    }
    const auto selection = address(actor.takeAt(3).toString());
    if(actor != owner || !sameVersion(selection, receipt) || saved.value("head") != receipt.value("head") ||
       digest(saved.value("body").toString()) != receipt.value("summaryDigest").toString()) {
      continue;
    }
    const auto members = selection.at(4).toArray();
    if(!members.contains(line)) {
      continue;
    }
    auto found = saved.value("confirmedGroup") == group ? saved.value("confirmedLines").toArray() : QJsonArray{};
    if(!found.contains(line)) {
      found.append(line);
    }
    if(found.size() == members.size() && std::all_of(members.constBegin(), members.constEnd(), [&](const auto& member) {
         return found.contains(member);
       })) {
      drafts.remove(key);
    } else {
      saved.insert("confirmedGroup", group);
      saved.insert("confirmedLines", found);
      drafts.insert(key, saved);
    }
    return;
  }
}

}  // namespace heap::review::summary
