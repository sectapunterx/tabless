#include "DocsCatalog.h"

#include "markdown/MdOutline.h"
#include "search/FullTextIndex.h"

#include <QStringList>
#include <QVariantMap>

#include <algorithm>
#include <utility>

namespace heap::search {

static QString folded(QString text) {
  auto lower = std::move(text).toLower();
  lower.replace(QChar(0x0451), QChar(0x0435));
  return lower;
}

QString FullTextIndex::Section::bodyText(qsizetype offset, qsizetype length) const {
  if(offset < 0 || offset >= sourceLength) {
    return {};
  }
  const auto available = sourceLength - offset;
  return source.mid(sourceStart + offset, length < 0 ? available : qMin(length, available));
}

void FullTextIndex::buildSections(CachedDoc& doc) {
  // Drop the previous folded text before allocating the new Markdown tree.
  doc.sections = {};
  auto sections = heap::md::searchSections(doc.rawBody);
  doc.sections.reserve(sections.size());
  const QString titlePrefix = doc.title + QStringLiteral(" · ");
  qsizetype next = 0;
  for(auto& section : sections) {
    if(QStringView(section.body).trimmed().isEmpty() && QStringView(section.title).trimmed().isEmpty()) {
      continue;
    }
    QString sec = section.title;
    if(sec.startsWith(titlePrefix, Qt::CaseInsensitive)) {
      sec = sec.mid(titlePrefix.size());
    }
    const bool isTitle = sec.isEmpty() || sec.compare(doc.title, Qt::CaseInsensitive) == 0;
    const QString label = isTitle ? doc.title : QStringLiteral("%1 › %2").arg(doc.title, sec);
    const auto head = folded(label) + QLatin1Char(' ');

    // Search sections follow the original source in order, without the
    // last line terminator. Keep a slice only when the text matches exactly
    // (e.g. invalid UTF-16 may have changed on the Markdown UTF-8 round trip).
    const auto size = section.body.size();
    const auto at = QStringView(doc.rawBody).mid(next, size) == section.body ? next : doc.rawBody.indexOf(section.body, next);
    if(at >= 0) {
      next = at + size;
      if(next < doc.rawBody.size() && doc.rawBody.at(next) == QLatin1Char('\r')) {
        ++next;
      }
      if(next < doc.rawBody.size() && doc.rawBody.at(next) == QLatin1Char('\n')) {
        ++next;
      }
    }
    Section indexed{
        .label = label,
        .source = at >= 0 ? doc.rawBody : section.body,
        .sourceStart = at >= 0 ? at : 0,
        .sourceLength = size,
        .bodyStart = head.size(),
        .line = section.line,
        .bodyLine = section.bodyLine,
    };
    indexed.lowerHaystack.reserve(head.size() + size);
    indexed.lowerHaystack.append(head).append(folded(std::move(section.body)));
    doc.sections.append(std::move(indexed));
  }
  if(doc.sections.isEmpty()) {
    const auto title = folded(doc.title);
    doc.sections.append(Section{.label = doc.title, .lowerHaystack = title, .bodyStart = title.size()});
  }
}

FullTextIndex::CachedProfile& FullTextIndex::syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const {
  auto& cache = m_profiles[p.id];
  // Most queries see the same order. Only allocate an ID lookup if an
  // insertion, removal or move actually displaced a cached document.
  const auto realign = [](QVector<CachedDoc>& docs, const auto& rows, qsizetype from) {
    QHash<QString, qsizetype> positions;
    positions.reserve(docs.size() - from);
    for(qsizetype i = from; i < docs.size(); ++i) {
      positions.insert(docs.at(i).id, i);
    }
    QVector<CachedDoc> ordered;
    ordered.reserve(rows.size());
    for(qsizetype i = 0; i < rows.size(); ++i) {
      const auto& id = rows.at(i).id;
      const auto old = i < from ? i : positions.value(id, -1);
      if(old >= 0) {
        ordered.append(std::move(docs[old]));
      } else {
        ordered.append(CachedDoc{});
      }
      ordered.last().id = id;
    }
    docs.swap(ordered);
  };
  const auto sync = [&](QVector<CachedDoc>& docs,
                        const auto& rows,
                        QString& prefix,
                        const QString& label,
                        const QString& kind,
                        const QString& idKey,
                        auto folderOf) {
    const auto current = QStringLiteral("%1 · %2").arg(p.name, label);
    const bool renamed = current != prefix;
    if(renamed) {
      prefix = current;
    }
    for(qsizetype i = 0; i < rows.size(); ++i) {
      const auto& row = rows.at(i);
      if(i == docs.size()) {
        if(i == docs.capacity()) {
          docs.reserve(rows.size());
        }
        docs.append(CachedDoc{});
        docs.last().id = row.id;
      } else if(docs.at(i).id != row.id) {
        realign(docs, rows, i);
      }
      auto& doc = docs[i];
      const auto& folder = folderOf(row);
      if(renamed || doc.whereSub.isEmpty() || doc.folder != folder) {
        doc.folder = folder;
        doc.whereSub = folder.isEmpty() ? prefix : prefix + QStringLiteral(" / ") + folder;
      }
      if(doc.sections.isEmpty() || doc.rawBody != row.body || doc.title != row.title) {
        doc.title = row.title;
        doc.rawBody = row.body;
        doc.kind = kind;
        doc.idKey = idKey;
        buildSections(doc);
      }
    }
    if(docs.size() > rows.size()) {
      docs.resize(rows.size());
      if(docs.size() < docs.capacity() / 2) {
        docs.squeeze();
      }
    }
  };
  sync(cache.notes,
       p.notes,
       cache.notesPrefix,
       notesLabel,
       QStringLiteral("note"),
       QStringLiteral("noteId"),
       [](const Note& note) -> const QString& {
         return note.folder;
       });
  sync(cache.pages, p.docPages, cache.docsPrefix, docsLabel, QStringLiteral("docPage"), QStringLiteral("pageId"), [](const DocPage&) {
    return QString();
  });
  return cache;
}

// The same catalogue keys drive the list and the palette. Keep complete source
// text in the native cache. QML receives a short context around a body hit.
void FullTextIndex::syncCatalog(const Profile& p, CachedProfile& cache) {
  if(cache.catalogState == p.docsState && cache.catalogProfileName == p.name) {
    return;
  }
  cache.catalog = {};
  cache.catalogState = p.docsState;
  cache.catalogProfileName = p.name;
  const auto entries = DocsCatalog::entries(p.docsState);
  cache.catalog.reserve(entries.size());
  for(const auto& entry : entries) {
    const auto row = entry.toMap();
    const auto field = [&](const char* name) {
      return row.value(QLatin1String(name)).toString();
    };
    CachedDoc doc;
    doc.id = field("catalogKey");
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
    doc.sections.append(Section{.label = doc.title,
                                .source = body,
                                .lowerHaystack = head + folded(body),
                                .sourceLength = body.size(),
                                .bodyStart = head.size(),
                                .bodyLine = -1});
    cache.catalog.append(std::move(doc));
  }
}

QVariantList FullTextIndex::entriesForProfile(const Profile& p,
                                              const QString& notesLabel,
                                              const QString& docsLabel,
                                              qsizetype previewLimit) const {
  auto& cache = syncProfile(p, notesLabel, docsLabel);
  syncCatalog(p, cache);
  QVariantList out;
  out.reserve(cache.notes.size() + cache.pages.size() + cache.catalog.size());
  const auto appendDocuments = [&](const QVector<CachedDoc>& documents) {
    for(const auto& doc : documents) {
      for(const Section& s : doc.sections) {
        QVariantMap m;
        m.insert(QStringLiteral("kind"), doc.kind);
        m.insert(QStringLiteral("label"), s.label);
        m.insert(QStringLiteral("sub"), doc.whereSub);
        m.insert(QStringLiteral("body"), s.bodyText(0, previewLimit));
        m.insert(QStringLiteral("profileId"), p.id);
        m.insert(doc.idKey, doc.id);
        m.insert(QStringLiteral("line"), s.line);
        out.append(std::move(m));
      }
    }
  };
  appendDocuments(cache.notes);
  appendDocuments(cache.pages);
  appendDocuments(cache.catalog);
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
  // Imports and restores can replace the profile set without individually
  // deleting each profile. Never retain their documents after a new snapshot.
  m_profiles.removeIf([&](QHash<QString, CachedProfile>::iterator it) {
    return std::none_of(profiles.cbegin(), profiles.cend(), [&](const Profile& p) {
      return p.id == it.key();
    });
  });
  const QStringList terms = folded(query.simplified()).split(QLatin1Char(' '), Qt::SkipEmptyParts);
  QVariantList out;
  if(terms.isEmpty()) {
    return out;
  }

  const bool within = scope && !scope->id.isEmpty();
  const bool grouped = scope && !within;
  const auto first = scope && scope->firstProfile > 0 && scope->firstProfile < profiles.size() ? scope->firstProfile : 0;
  for(qsizetype pos = 0; pos < profiles.size(); ++pos) {
    // Visit the active profile first without detaching the profile vector.
    const auto remaining = pos <= first ? pos - 1 : pos;
    const auto& p = profiles.at(pos == 0 ? first : remaining);
    if(within && p.id != scope->profileId) {
      continue;
    }
    auto& cache = syncProfile(p, notesLabel, docsLabel);
    const auto scan = [&](const QVector<CachedDoc>& documents) -> bool {
      for(const auto& doc : documents) {
        if(within && (doc.kind != scope->kind || doc.id != scope->id)) {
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
                   paletteSnapshot ? s.bodyText(qMax<qsizetype>(0, hit.start - s.bodyStart - 40), hit.length + 80) : s.bodyText());
          if(paletteSnapshot) {
            m.insert(QStringLiteral("matchText"), s.lowerHaystack.mid(hit.start, hit.length));
          }
          m.insert(QStringLiteral("profileId"), p.id);
          m.insert(doc.idKey, doc.id);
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
          out.back() = first;
        }
      }
      return false;
    };
    if(scan(cache.notes) || scan(cache.pages)) {
      return out;
    }
    // Other callers search Markdown documents only.
    if(paletteSnapshot) {
      syncCatalog(p, cache);
      if(scan(cache.catalog)) {
        return out;
      }
    }
  }
  return out;
}

void FullTextIndex::removeProfile(const QString& id) const {
  m_profiles.remove(id);
}

void FullTextIndex::clear() const {
  m_profiles.clear();
}

}  // namespace heap::search
