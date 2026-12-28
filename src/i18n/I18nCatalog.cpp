#include "i18n/I18nCatalog.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>

namespace heap::i18n {

void Catalog::loadInto(const QString& lang, QHash<QString, QString>& out, bool& loaded) const {
  if(loaded) {
    return;
  }
  loaded = true;
  const QString path = QStringLiteral(":/i18n/%1.json").arg(lang);
  QFile f(path);
  if(!f.open(QIODevice::ReadOnly)) {
    return;
  }
  const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
  if(!doc.isObject()) {
    return;
  }
  const QJsonObject obj = doc.object();
  out.reserve(obj.size());
  for(auto it = obj.constBegin(); it != obj.constEnd(); ++it) {
    out.insert(it.key(), it.value().toString());
  }
}

const QHash<QString, QString>& Catalog::tableFor(const QString& lang) const {
  if(lang == QLatin1String("ru")) {
    loadInto(QStringLiteral("ru"), m_ru, m_ruLoaded);
    return m_ru;
  }
  loadInto(QStringLiteral("en"), m_en, m_enLoaded);
  return m_en;
}

QString Catalog::lookup(const QString& lang, const QString& key) const {
  if(lang == QLatin1String("ru")) {
    loadInto(QStringLiteral("ru"), m_ru, m_ruLoaded);
    if(const auto it = m_ru.constFind(key); it != m_ru.constEnd()) {
      return it.value();
    }
  }
  loadInto(QStringLiteral("en"), m_en, m_enLoaded);
  if(const auto it = m_en.constFind(key); it != m_en.constEnd()) {
    return it.value();
  }
  return key;
}

bool Catalog::hasKey(const QString& lang, const QString& key) const {
  return tableFor(lang).contains(key);
}

QVariantMap Catalog::dictFor(const QString& lang) const {
  if(lang == QLatin1String("ru")) {
    if(!m_ruDictBuilt) {
      loadInto(QStringLiteral("ru"), m_ru, m_ruLoaded);
      for(auto it = m_ru.constBegin(); it != m_ru.constEnd(); ++it) {
        m_ruDict.insert(it.key(), it.value());
      }
      m_ruDictBuilt = true;
    }
    return m_ruDict;
  }
  if(!m_enDictBuilt) {
    loadInto(QStringLiteral("en"), m_en, m_enLoaded);
    for(auto it = m_en.constBegin(); it != m_en.constEnd(); ++it) {
      m_enDict.insert(it.key(), it.value());
    }
    m_enDictBuilt = true;
  }
  return m_enDict;
}

}  // namespace heap::i18n
