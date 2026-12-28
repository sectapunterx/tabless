// Cached search, I18n catalog lookup, and clipboard read helpers for QML.

#include "AppController.h"

#include <QClipboard>
#include <QGuiApplication>

QString AppController::i18nLookup(const QString& lang, const QString& key) const {
  return m_i18n.lookup(lang, key);
}

bool AppController::i18nHas(const QString& lang, const QString& key) const {
  return m_i18n.hasKey(lang, key);
}

QVariantMap AppController::i18nDict(const QString& lang) const {
  return m_i18n.dictFor(lang);
}

QString AppController::clipboardText() const {
  if(const auto* cb = QGuiApplication::clipboard()) {
    return cb->text();
  }
  return {};
}

QVariantList AppController::fullTextEntries(const Profile& p) const {
  return m_fullTextIndex.entriesForProfile(p, tr_("search.notes"), tr_("search.docs"));
}

QVariantList AppController::searchFullText(const QString& query, int limit, bool paletteSnapshot) const {
  if(query.trimmed().isEmpty()) {
    return {};
  }
  // The palette flushed the editors on open. Do not write to the model for
  // every keystroke or ship whole log files back to JavaScript.
  if(!paletteSnapshot) {
    emit const_cast<AppController*>(this)->flushEditorsRequested();
    const_cast<AppController*>(this)->snapshotActiveProfile();
  }
  return m_fullTextIndex.search(m_profiles, query, limit, tr_("search.notes"), tr_("search.docs"), paletteSnapshot);
}
