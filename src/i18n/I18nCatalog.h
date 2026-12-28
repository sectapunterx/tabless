#pragma once

#include <QHash>
#include <QString>
#include <QVariantMap>

namespace heap::i18n {

// Lazily loads :/i18n/<lang>.json into an O(1) QHash on first access per
// language, so QML startup does not parse 550 KB of JS object literals and
// only the active language occupies memory during normal use.
class Catalog {
 public:
  QString lookup(const QString& lang, const QString& key) const;
  bool hasKey(const QString& lang, const QString& key) const;
  QVariantMap dictFor(const QString& lang) const;

 private:
  const QHash<QString, QString>& tableFor(const QString& lang) const;
  void loadInto(const QString& lang, QHash<QString, QString>& out, bool& loaded) const;

  mutable QHash<QString, QString> m_en;
  mutable QHash<QString, QString> m_ru;
  mutable bool m_enLoaded = false;
  mutable bool m_ruLoaded = false;
  mutable QVariantMap m_enDict;
  mutable QVariantMap m_ruDict;
  mutable bool m_enDictBuilt = false;
  mutable bool m_ruDictBuilt = false;
};

}  // namespace heap::i18n
