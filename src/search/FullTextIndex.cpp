#include "markdown/MdOutline.h"
#include "search/FullTextIndex.h"

#include <QSet>
#include <QStringList>
#include <QVariantMap>

namespace heap::search {

static QString folded(const QString& text) {
  return text.toLower().replace(QChar(0x0451), QChar(0x0435));
}

FullTextIndex::CachedDoc FullTextIndex::buildDoc(
    const QString& kind, const QString& idKey, const QString& title, const QString& folder, const QString& where, const QString& body) {
  CachedDoc doc;
  doc.title = title;
  doc.folder = folder;
  doc.rawBody = body;
  doc.whereSub = where;
  doc.kind = kind;
  doc.idKey = idKey;

  const QString titlePrefix = title + QStringLiteral(" · ");
  bool any = false;
  for(const heap::md::MdSection& section : heap::md::searchSections(body)) {
    if(section.body.trimmed().isEmpty() && section.title.trimmed().isEmpty()) {
      continue;
    }
    QString sec = section.title;
    if(sec.startsWith(titlePrefix, Qt::CaseInsensitive)) {
      sec = sec.mid(titlePrefix.size());
    }
    const bool isTitle = sec.isEmpty() || sec.compare(title, Qt::CaseInsensitive) == 0;
    const QString label = isTitle ? title : QStringLiteral("%1 › %2").arg(title, sec);
    const auto head = folded(label) + QLatin1Char(' ');
    doc.sections.append(Section{
        .label = label,
        .body = section.body,
        .lowerHaystack = head + folded(section.body),
        .bodyStart = head.size(),
        .line = section.line,
        .bodyLine = section.bodyLine,
    });
    any = true;
  }
  if(!any) {
    doc.sections.append(Section{
        .label = title,
        .body = QString(),
        .lowerHaystack = folded(title),
        .bodyStart = folded(title).size(),
        .line = 0,
    });
  }
  return doc;
}

void FullTextIndex::syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const {
  QHash<QString, CachedDoc>& noteMap = m_notesByProfile[p.id];
  QVector<QString>& noteOrder = m_noteOrder[p.id];
  noteOrder.clear();
  noteOrder.reserve(p.notes.size());

  QSet<QString> seenNotes;
  seenNotes.reserve(p.notes.size());
  for(const Note& n : p.notes) {
    seenNotes.insert(n.id);
    noteOrder.append(n.id);
    const QString where = n.folder.isEmpty() ? QStringLiteral("%1 · %2").arg(p.name, notesLabel)
                                             : QStringLiteral("%1 · %2 / %3").arg(p.name, notesLabel, n.folder);
    auto it = noteMap.find(n.id);
    if(it != noteMap.end() && it->rawBody == n.body && it->title == n.title && it->folder == n.folder && it->whereSub == where) {
      continue;
    }
    noteMap.insert(n.id, buildDoc(QStringLiteral("note"), QStringLiteral("noteId"), n.title, n.folder, where, n.body));
  }
  if(noteMap.size() != seenNotes.size()) {
    for(auto it = noteMap.begin(); it != noteMap.end();) {
      if(!seenNotes.contains(it.key())) {
        it = noteMap.erase(it);
      } else {
        ++it;
      }
    }
  }

  QHash<QString, CachedDoc>& docMap = m_docsByProfile[p.id];
  QVector<QString>& docOrder = m_docOrder[p.id];
  docOrder.clear();
  docOrder.reserve(p.docPages.size());

  QSet<QString> seenDocs;
  seenDocs.reserve(p.docPages.size());
  const QString docWhere = QStringLiteral("%1 · %2").arg(p.name, docsLabel);
  for(const DocPage& d : p.docPages) {
    seenDocs.insert(d.id);
    docOrder.append(d.id);
    auto it = docMap.find(d.id);
    if(it != docMap.end() && it->rawBody == d.body && it->title == d.title && it->whereSub == docWhere) {
      continue;
    }
    docMap.insert(d.id, buildDoc(QStringLiteral("docPage"), QStringLiteral("pageId"), d.title, QString(), docWhere, d.body));
  }
  if(docMap.size() != seenDocs.size()) {
    for(auto it = docMap.begin(); it != docMap.end();) {
      if(!seenDocs.contains(it.key())) {
        it = docMap.erase(it);
      } else {
        ++it;
      }
    }
  }
}

QVariantList FullTextIndex::entriesForProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const {
  syncProfile(p, notesLabel, docsLabel);
  QVariantList out;
  const auto appendDocMap = [&](const QHash<QString, CachedDoc>& map, const QVector<QString>& order) {
    for(const QString& id : order) {
      const auto it = map.constFind(id);
      if(it == map.constEnd()) {
        continue;
      }
      const CachedDoc& doc = it.value();
      for(const Section& s : doc.sections) {
        QVariantMap m;
        m.insert(QStringLiteral("kind"), doc.kind);
        m.insert(QStringLiteral("label"), s.label);
        m.insert(QStringLiteral("sub"), doc.whereSub);
        m.insert(QStringLiteral("body"), s.body);
        m.insert(QStringLiteral("profileId"), p.id);
        m.insert(doc.idKey, id);
        m.insert(QStringLiteral("line"), s.line);
        out.append(std::move(m));
      }
    }
  };
  appendDocMap(m_notesByProfile.value(p.id), m_noteOrder.value(p.id));
  appendDocMap(m_docsByProfile.value(p.id), m_docOrder.value(p.id));
  return out;
}

QVariantList FullTextIndex::search(const QVector<Profile>& profiles,
                                   const QString& query,
                                   int limit,
                                   const QString& notesLabel,
                                   const QString& docsLabel,
                                   bool paletteSnapshot,
                                   int skip,
                                   int* total) const {
  if(total) {
    *total = 0;
  }
  const QStringList terms = folded(query.simplified()).split(QLatin1Char(' '), Qt::SkipEmptyParts);
  QVariantList out;
  if(terms.isEmpty()) {
    return out;
  }

  for(const Profile& p : profiles) {
    syncProfile(p, notesLabel, docsLabel);
    const auto scanMap = [&](const QHash<QString, CachedDoc>& map, const QVector<QString>& order) -> bool {
      for(const QString& id : order) {
        const auto it = map.constFind(id);
        if(it == map.constEnd()) {
          continue;
        }
        const CachedDoc& doc = it.value();
        for(const Section& s : doc.sections) {
          bool all = true;
          qsizetype first = -1;
          const qsizetype start = paletteSnapshot ? s.bodyStart : 0;
          for(const QString& t : terms) {
            const auto offset = s.lowerHaystack.indexOf(t, start);
            if(offset < 0) {
              all = false;
              break;
            }
            if(first < 0) {
              first = offset;
            }
          }
          if(!all) {
            continue;
          }
          if(total) {
            ++*total;
          }
          if(skip > 0) {
            --skip;
            continue;
          }
          if(limit > 0 && out.size() >= limit) {
            continue;  // count all hits without copying more snippets
          }
          QVariantMap m;
          m.insert(QStringLiteral("kind"), doc.kind);
          m.insert(QStringLiteral("label"), s.label);
          m.insert(QStringLiteral("sub"), doc.whereSub);
          // Headings are ranked separately by the palette. Supply just the
          // matching text and enough context for the highlighted fragment.
          m.insert(QStringLiteral("body"),
                   paletteSnapshot ? s.body.mid(qMax<qsizetype>(0, first - s.bodyStart - 40), terms.first().size() + 80) : s.body);
          m.insert(QStringLiteral("profileId"), p.id);
          m.insert(doc.idKey, id);
          m.insert(QStringLiteral("line"), s.line);
          // Keep the heading line as a stable key. The location requested by
          // Enter is the first matching source line within that section.
          const auto matchLine =
              first < s.bodyStart
                  ? s.line
                  : s.bodyLine + static_cast<int>(QStringView(s.lowerHaystack).mid(s.bodyStart, first - s.bodyStart).count(QChar('\n')));
          m.insert(QStringLiteral("matchLine"), matchLine);
          m.insert(QStringLiteral("color"), p.color);
          out.append(std::move(m));
          if(!total && limit > 0 && out.size() >= limit) {
            return true;
          }
        }
      }
      return false;
    };
    if(scanMap(m_notesByProfile.value(p.id), m_noteOrder.value(p.id))) {
      return out;
    }
    if(scanMap(m_docsByProfile.value(p.id), m_docOrder.value(p.id))) {
      return out;
    }
  }
  return out;
}

void FullTextIndex::clear() const {
  m_notesByProfile.clear();
  m_docsByProfile.clear();
  m_noteOrder.clear();
  m_docOrder.clear();
}

}  // namespace heap::search
