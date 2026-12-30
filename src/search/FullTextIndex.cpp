#include "DocsCatalog.h"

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

// The same catalogue keys drive the list and the palette. Keep complete source
// text in the native cache. QML receives a short context around a body hit.
void FullTextIndex::syncCatalog(const Profile& p) const {
  auto& cache = m_catalogByProfile[p.id];
  if(cache.state == p.docsState && cache.profileName == p.name) {
    return;
  }
  cache = {};
  cache.state = p.docsState;
  cache.profileName = p.name;
  const auto entries = DocsCatalog::entries(p.docsState);
  cache.order.reserve(entries.size());
  for(const auto& entry : entries) {
    const auto row = entry.toMap();
    const auto field = [&](const char* name) {
      return row.value(QLatin1String(name)).toString();
    };
    const auto key = field("catalogKey");
    CachedDoc doc;
    doc.kind = field("kind");
    doc.idKey = QStringLiteral("catalogKey");
    QString extra;
    QString body;
    if(doc.kind == QLatin1String("snippet")) {
      doc.title = field("title");
      extra = field("lang");
      // A metadata-only match has no source line. A code match starts at 0.
      body = (extra + QLatin1Char(' ') + field("tags")).simplified() + QLatin1Char('\n') + field("code");
    } else if(doc.kind == QLatin1String("contact")) {
      doc.title = field("name").isEmpty() ? field("handle") : field("name");
      extra = field("role");
      body = field("channel");
      if(body != field("mm")) {
        body += QLatin1Char(' ') + field("mm");
      }
    } else {
      doc.kind = QStringLiteral("doc");
      const auto ref = field("ref");
      const auto title = field("refTitle");
      doc.title = title.isEmpty() ? ref : title;
      if(!ref.isEmpty() && !title.isEmpty()) {
        doc.title = ref + QStringLiteral(" · ") + title;
      }
      if(doc.title.isEmpty()) {
        doc.title = field("url");
      }
      extra = field("sectionTitle");
      body = field("url") + QLatin1Char(' ') + field("desc") + QLatin1Char(' ') + field("source");
    }
    doc.whereSub = extra.isEmpty() ? p.name : p.name + QStringLiteral(" · ") + extra;
    const auto head = folded(doc.title + QLatin1Char(' ') + extra) + QLatin1Char(' ');
    doc.sections.append(
        Section{.label = doc.title, .body = body, .lowerHaystack = head + folded(body), .bodyStart = head.size(), .bodyLine = -1});
    cache.order.append(key);
    cache.documents.insert(key, doc);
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
  syncCatalog(p);
  const auto& catalog = m_catalogByProfile[p.id];
  appendDocMap(catalog.documents, catalog.order);
  return out;
}

namespace {
struct TermHit {
  qsizetype start = -1;
  qsizetype length = 0;
};

// Titles are ranked separately. A multi-word query may still span title
// and body. Prefer a source location over a metadata tag when both match.
TermHit matchTerms(const FullTextIndex::Section& s, const QStringList& terms, bool palette, bool snippet) {
  TermHit hit;
  const auto content = snippet ? s.lowerHaystack.indexOf(QLatin1Char('\n'), s.bodyStart) + 1 : s.bodyStart;
  for(const auto& term : terms) {
    auto offset = s.lowerHaystack.indexOf(term, palette ? content : 0);
    if(offset < 0 && palette) {
      // Only the prefix can still contain it. Do not rescan a long body.
      offset = QStringView(s.lowerHaystack).left(content).indexOf(term);
    }
    if(offset < 0) {
      return {};
    }
    if(palette && offset < s.bodyStart) {
      continue;
    }
    if(hit.start < 0 || (hit.start < content && offset >= content)) {
      hit = {offset, term.size()};
    }
  }
  return hit;
}
}  // namespace

QVariantList FullTextIndex::search(const QVector<Profile>& profiles,
                                   const QString& query,
                                   int limit,
                                   const QString& notesLabel,
                                   const QString& docsLabel,
                                   bool paletteSnapshot,
                                   int skip,
                                   int* total,
                                   const PaletteScope* scope) const {
  if(total) {
    *total = 0;
  }
  const QStringList terms = folded(query.simplified()).split(QLatin1Char(' '), Qt::SkipEmptyParts);
  QVariantList out;
  if(terms.isEmpty()) {
    return out;
  }

  const bool within = scope && !scope->id.isEmpty();
  const bool grouped = scope && !within;
  for(const Profile& p : profiles) {
    if(within && p.id != scope->profileId) {
      continue;
    }
    syncProfile(p, notesLabel, docsLabel);
    const auto scanMap = [&](const QHash<QString, CachedDoc>& map, const QVector<QString>& order) -> bool {
      for(const QString& id : order) {
        const auto it = map.constFind(id);
        if(it == map.constEnd()) {
          continue;
        }
        const CachedDoc& doc = it.value();
        if(within && (doc.kind != scope->kind || id != scope->id)) {
          continue;
        }
        int sections = 0;
        const auto before = out.size();
        for(const Section& s : doc.sections) {
          const bool snippet = doc.kind == QLatin1String("snippet");
          const auto hit = matchTerms(s, terms, paletteSnapshot, snippet);
          if(hit.start < 0) {
            continue;
          }
          ++sections;
          if(grouped && sections > 1) {
            continue;
          }
          if(total) {
            ++*total;
          }
          if(skip > 0) {
            --skip;
            if(grouped) {
              break;
            }
            continue;
          }
          if(limit > 0 && out.size() >= limit) {
            if(grouped) {
              break;
            }
            continue;  // count all hits without copying more snippets
          }
          QVariantMap m;
          m.insert(QStringLiteral("kind"), doc.kind);
          m.insert(QStringLiteral("label"), s.label);
          m.insert(QStringLiteral("sub"), doc.whereSub);
          // Headings are ranked separately by the palette. Supply just the
          // matching text and enough context for the highlighted fragment.
          m.insert(QStringLiteral("body"),
                   paletteSnapshot ? s.body.mid(qMax<qsizetype>(0, hit.start - s.bodyStart - 40), hit.length + 80) : s.body);
          if(paletteSnapshot) {
            m.insert(QStringLiteral("matchText"), s.lowerHaystack.mid(hit.start, hit.length));
          }
          m.insert(QStringLiteral("profileId"), p.id);
          m.insert(doc.idKey, id);
          m.insert(QStringLiteral("line"), s.line);
          // Keep the heading line as a stable key. The location requested by
          // Enter is the first matching source line within that section.
          const auto matchLine =
              hit.start < s.bodyStart
                  ? s.line
                  : s.bodyLine +
                        static_cast<int>(QStringView(s.lowerHaystack).mid(s.bodyStart, hit.start - s.bodyStart).count(QChar('\n')));
          m.insert(QStringLiteral("matchLine"), s.bodyLine < 0 && !snippet ? -1 : matchLine);
          if(snippet && matchLine >= 0) {
            const auto code = s.lowerHaystack.indexOf(QLatin1Char('\n'), s.bodyStart) + 1;
            m.insert(QStringLiteral("matchOffset"), hit.start - code);
            m.insert(QStringLiteral("matchLength"), hit.length);
          }
          m.insert(QStringLiteral("color"), p.color);
          out.append(std::move(m));
          if(!total && limit > 0 && out.size() >= limit) {
            return true;
          }
        }
        if(grouped && sections > 1 && out.size() > before) {
          auto first = out.back().toMap();
          first.insert(QStringLiteral("sectionCount"), sections);
          if(!doc.title.isEmpty()) {
            first.insert(QStringLiteral("label"), doc.title);
          }
          out.back() = std::move(first);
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
    // Other callers search Markdown documents only.
    if(paletteSnapshot) {
      syncCatalog(p);
      const auto& catalog = m_catalogByProfile[p.id];
      if(scanMap(catalog.documents, catalog.order)) {
        return out;
      }
    }
  }
  return out;
}

void FullTextIndex::clear() const {
  m_catalogByProfile.clear();
  m_notesByProfile.clear();
  m_docsByProfile.clear();
  m_noteOrder.clear();
  m_docOrder.clear();
}

}  // namespace heap::search
