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
  static constexpr int kCommandPreviewLimit = 8000;

  struct Section {
    QString label;
    // Share the original document across sections. The folded text is
    // only for matching, never for reconstructing the original excerpt.
    QString source;
    QString lowerHaystack;
    qsizetype sourceStart = 0;
    qsizetype sourceLength = 0;
    qsizetype bodyStart = 0;
    int line = 0;
    int bodyLine = 0;

    QString bodyText(qsizetype offset = 0, qsizetype length = -1) const;
  };

  // Page the palette by document. Within one document, page by matching
  // section instead. The raw index API still returns all section hits.
  struct PaletteScope {
    QString profileId;
    QString kind;
    QString id;
    qsizetype firstProfile = 0;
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

  QVariantList entriesForProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel, qsizetype previewLimit = -1) const;

  void removeProfile(const QString& id) const;
  void clear() const;

 private:
  struct CachedDoc {
    QString id;
    QString title;
    QString folder;
    QString rawBody;
    QString whereSub;
    QString kind;
    QString idKey;
    QVector<Section> sections;
  };

  struct CachedProfile {
    QString notesPrefix;
    QString docsPrefix;
    QVector<CachedDoc> notes;
    QVector<CachedDoc> pages;
    QString catalogState;
    QString catalogProfileName;
    QVector<CachedDoc> catalog;
  };

  static void syncCatalog(const Profile& p, CachedProfile& cache);
  CachedProfile& syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const;
  static void buildSections(CachedDoc& doc);

  mutable QHash<QString, CachedProfile> m_profiles;
};

}  // namespace heap::search
