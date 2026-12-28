#pragma once

#include "Models.h"

#include <QHash>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVector>

namespace heap::search {

// Incremental offline in-memory full-text & inverted trigram/token index.
// Covers full note/docPage bodies (uncapped) + frontmatter, tasks across all
// profiles (including local.*, attachments, externalMeta), snippets (lang, tags,
// code), and calendar events (location, notes, url). Unchanged documents skip
// markdown section parsing and re-indexing via O(1) QString COW equality checks.
class FullTextIndex {
 public:
  struct Section {
    QString label;
    QString heading;
    QString body;
    QString foldedTitle;
    QString foldedHeading;
    QString foldedBody;
    QString lowerHaystack;
    int line = 0;
  };

  struct SearchLabels {
    QString notes;
    QString docs;
    QString snippets;
    QString events;
  };

  QVariantList search(const QVector<Profile>& profiles,
                      const QString& query,
                      int limit,
                      const QString& notesLabel,
                      const QString& docsLabel,
                      const QVector<CalEvent>& events = {},
                      const QString& kindFilter = QString(),
                      const QString& activeProfileId = QString(),
                      const QString& snippetsLabel = QStringLiteral("Snippets"),
                      const QString& eventsLabel = QStringLiteral("Calendar")) const;

  QVariantList entriesForProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const;

  QString cachedLowerText(const QString& scopeKey, const QString& id, const QString& title, const QString& body) const;

  void clear() const;

  // Lowercase + ё→е folding shared by indexing and snippet highlighting.
  static QString fold(const QString& text);

  // Build an HTML-escaped context snippet with <b>...</b> around matched terms.
  static QString makeSnippet(const QString& text, const QStringList& terms, const QStringList& phrases, int maxLen = 140);

 private:
  struct CachedDoc {
    QString title;
    QString folder;
    QString rawBody;
    QString rawExtra;  // frontmatter / attachments / externalMeta / tags etc.
    QString whereSub;
    QString kind;
    QString idKey;
    QString profileId;
    QString color;
    QString eventDate;
    QString status;
    QString taskKey;
    QVector<Section> sections;
    int docIdx = -1;
  };

  struct CachedLower {
    QString rawTitle;
    QString rawBody;
    QString lowerCombined;
  };

  struct FlatEntry {
    QString kind;
    QString idKey;
    QString id;
    QString profileId;
    QString color;
    QString label;
    QString heading;
    QString whereSub;
    QString rawBody;
    QString foldedTitle;
    QString foldedHeading;
    QString foldedBody;
    QString eventDate;
    QString taskKey;
    int line = 0;
    int bodyLen = 0;
  };

  bool syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel, const QString& snippetsLabel) const;
  bool syncEvents(const QVector<CalEvent>& events, const QVector<Profile>& profiles, const QString& eventsLabel) const;
  void rebuildInvertedIndex() const;

  static CachedDoc buildMarkdownDoc(const QString& kind,
                                    const QString& idKey,
                                    const QString& profileId,
                                    const QString& color,
                                    const QString& title,
                                    const QString& folder,
                                    const QString& where,
                                    const QString& body,
                                    const QString& frontmatter);

  static CachedDoc buildSimpleDoc(const QString& kind,
                                  const QString& idKey,
                                  const QString& profileId,
                                  const QString& color,
                                  const QString& label,
                                  const QString& heading,
                                  const QString& where,
                                  const QString& titleText,
                                  const QString& bodyText,
                                  const QString& rawExtra,
                                  const QString& eventDate = QString(),
                                  const QString& taskKey = QString());

  mutable QHash<QString, QHash<QString, CachedDoc>> m_notesByProfile;
  mutable QHash<QString, QHash<QString, CachedDoc>> m_docsByProfile;
  mutable QHash<QString, QHash<QString, CachedDoc>> m_tasksByProfile;
  mutable QHash<QString, QHash<QString, CachedDoc>> m_snippetsByProfile;
  mutable QHash<QString, QVector<QString>> m_noteOrder;
  mutable QHash<QString, QVector<QString>> m_docOrder;
  mutable QHash<QString, QVector<QString>> m_taskOrder;
  mutable QHash<QString, QVector<QString>> m_snippetOrder;
  mutable QHash<QString, CachedDoc> m_events;
  mutable QVector<QString> m_eventOrder;
  mutable QVector<QString> m_profileOrder;
  mutable QHash<QString, CachedLower> m_lowerCache;

  // Inverted index over flattened entries (rebuilt lazily when dirty).
  mutable bool m_indexDirty = true;
  mutable QVector<FlatEntry> m_entries;
  mutable double m_avgBodyLen = 1.0;
  mutable QHash<QString, QVector<int>> m_tokenIndex;
  mutable QHash<QString, QVector<int>> m_trigramIndex;
};

}  // namespace heap::search
