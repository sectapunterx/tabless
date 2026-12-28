#include "DocsCatalog.h"

#include <QCryptographicHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStringList>
#include <QUuid>

namespace {

QString text(const QJsonObject& item, const char* field) {
  return item.value(QLatin1String(field)).toString();
}

// Catalogue positions are valid for one revision only. A key also goes into
// palette recents, so it must not contain URLs, handles or code. Older rows
// have no id. Match those by their contents and distinguish duplicate copies.
QString entryKey(const QString& kind, const QJsonObject& item) {
  QByteArray bytes = text(item, "id").toUtf8();
  if(bytes.isEmpty()) {
    QJsonObject fields = item;
    fields.remove(QStringLiteral("pinned"));
    bytes = "row:" + QJsonDocument(fields).toJson(QJsonDocument::Compact);
  } else {
    bytes.prepend("id:");
  }
  const auto digest = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
  return kind + QLatin1Char('/') + QString::fromLatin1(digest.toHex());
}

QVariantMap snippet(const QJsonObject& item) {
  QStringList tags;
  for(const auto& tag : item.value("tags").toArray()) {
    if(tag.isString()) {
      tags.append(tag.toString());
    }
  }
  const auto code = text(item, "code");
  auto title = text(item, "title");
  if(title.isEmpty()) {
    title = code.left(60).section(QLatin1Char('\n'), 0, 0).trimmed();
  }
  return {{"kind", QStringLiteral("snippet")},
          {"lang", text(item, "lang")},
          {"title", title},
          {"code", code},
          {"tags", tags.join(QLatin1Char(' '))}};
}

QVariantMap contact(const QJsonObject& item) {
  const auto name = text(item, "name");
  const auto channel = text(item, "channel");
  const auto mattermost = text(item, "mattermost");
  const auto handle = mattermost.isEmpty() ? channel : mattermost;
  return {{"kind", QStringLiteral("contact")},
          {"name", name},
          {"role", text(item, "role")},
          {"channel", channel},
          {"mm", handle},
          {"handle", handle.isEmpty() ? name : handle}};
}

QVariantMap linkRow(const QJsonObject& section, const QJsonObject& item, int sec, int idx) {
  return {{"kind", QStringLiteral("ref")},
          {"sec", sec},
          {"item", idx},
          {"sectionId", text(section, "id")},
          {"sectionTitle", text(section, "title")},
          {"url", text(item, "url")},
          {"refTitle", text(item, "title")},
          {"ref", text(item, "ref")},
          {"desc", text(item, "desc")},
          {"source", text(item, "source")},
          {"pinned", item.value("pinned").toBool()}};
}

}  // namespace

QString DocsCatalog::newItemId() const {
  return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QVariantList DocsCatalog::entries(const QString& state) {
  if(state.isEmpty()) {
    return {};
  }
  const auto catalog = QJsonDocument::fromJson(state.toUtf8()).object();
  QVariantList rows;
  QHash<QString, int> occurrences;
  const auto append = [&](const QJsonObject& item, QVariantMap row) {
    const auto key = entryKey(row.value("kind").toString(), item);
    const int count = ++occurrences[key];
    row.insert(QStringLiteral("catalogKey"), count == 1 ? key : key + QLatin1Char('/') + QString::number(count));
    row.insert(QStringLiteral("itemId"), text(item, "id"));
    rows.append(std::move(row));
  };
  const auto sections = catalog.value("sections").toArray();
  for(int s = 0; s < sections.size(); ++s) {
    const auto section = sections.at(s).toObject();
    const auto links = section.value("items").toArray();
    for(int i = 0; i < links.size(); ++i) {
      const auto item = links.at(i).toObject();
      if(!text(item, "url").isEmpty()) {
        append(item, linkRow(section, item, s, i));
      }
    }
  }
  const auto addList = [&](const char* name, auto makeRow) {
    const auto list = catalog.value(QLatin1String(name)).toArray();
    for(int i = 0; i < list.size(); ++i) {
      if(!list.at(i).isObject()) {
        continue;
      }
      const auto item = list.at(i).toObject();
      auto row = makeRow(item);
      row.insert(QStringLiteral("idx"), i);
      append(item, std::move(row));
    }
  };
  addList("snippets", snippet);
  addList("contacts", contact);
  return rows;
}
