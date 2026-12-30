#pragma once

#include "Models.h"

#include <QHash>
#include <QString>
#include <QVariantList>
#include <QVector>

namespace heap::search {

// Incremental per-document cache for full-text search (Ctrl+K) and error/
// stacktrace memory matching. Unchanged documents skip markdown section
// parsing and lowercasing via O(1) QString COW equality checks.
class FullTextIndex {
 public:
  struct Section {
    QString label;
    QString body;
    QString lowerHaystack;
    qsizetype bodyStart = 0;
    int line = 0;
    int bodyLine = 0;
  };

  // Page the palette by document. Within one document, page by matching
  // section instead. The raw index API still returns all section hits.
  struct PaletteScope {
    QString profileId;
    QString kind;
    QString id;
  };

  QVariantList search(const QVector<Profile>& profiles,
                      const QString& query,
                      int limit,
                      const QString& notesLabel,
                      const QString& docsLabel,
                      bool paletteSnapshot = false,
                      int offset = 0,
                      int* total = nullptr,
                      const PaletteScope* scope = nullptr) const;

  QVariantList entriesForProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const;

  void clear() const;

 private:
  struct CachedDoc {
    QString title;
    QString folder;
    QString rawBody;
    QString whereSub;
    QString kind;
    QString idKey;
    QVector<Section> sections;
  };

  struct CachedCatalog {
    QString state;
    QString profileName;
    QHash<QString, CachedDoc> documents;
    QVector<QString> order;
  };

  void syncCatalog(const Profile& p) const;
  void syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const;
  static CachedDoc buildDoc(
      const QString& kind, const QString& idKey, const QString& title, const QString& folder, const QString& where, const QString& body);

  mutable QHash<QString, CachedCatalog> m_catalogByProfile;
  mutable QHash<QString, QHash<QString, CachedDoc>> m_notesByProfile;
  mutable QHash<QString, QHash<QString, CachedDoc>> m_docsByProfile;
  mutable QHash<QString, QVector<QString>> m_noteOrder;
  mutable QHash<QString, QVector<QString>> m_docOrder;
};

}  // namespace heap::search
