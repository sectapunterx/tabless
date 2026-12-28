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
  };

  QVariantList search(const QVector<Profile>& profiles,
                      const QString& query,
                      int limit,
                      const QString& notesLabel,
                      const QString& docsLabel,
                      bool paletteSnapshot = false) const;

  QVariantList entriesForProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const;

  QString cachedLowerText(const QString& scopeKey, const QString& id, const QString& title, const QString& body) const;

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

  struct CachedLower {
    QString rawTitle;
    QString rawBody;
    QString lowerCombined;
  };

  void syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const;
  static CachedDoc buildDoc(
      const QString& kind, const QString& idKey, const QString& title, const QString& folder, const QString& where, const QString& body);

  mutable QHash<QString, QHash<QString, CachedDoc>> m_notesByProfile;
  mutable QHash<QString, QHash<QString, CachedDoc>> m_docsByProfile;
  mutable QHash<QString, QVector<QString>> m_noteOrder;
  mutable QHash<QString, QVector<QString>> m_docOrder;
  mutable QHash<QString, CachedLower> m_lowerCache;
};

}  // namespace heap::search
