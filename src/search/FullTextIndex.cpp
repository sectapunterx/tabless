#include "markdown/MdOutline.h"
#include "search/FullTextIndex.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSet>
#include <QStringList>
#include <QVariantMap>

#include <algorithm>
#include <cmath>

namespace heap::search {

namespace {

QString escapeHtml(const QString& s) {
  QString out;
  out.reserve(s.size() + 16);
  for(const QChar c : s) {
    switch(c.unicode()) {
      case '&':
        out.append(QLatin1String("&amp;"));
        break;
      case '<':
        out.append(QLatin1String("&lt;"));
        break;
      case '>':
        out.append(QLatin1String("&gt;"));
        break;
      case '"':
        out.append(QLatin1String("&quot;"));
        break;
      default:
        out.append(c);
        break;
    }
  }
  return out;
}

void appendJsonText(const QJsonValue& val, QStringList& out, int depth = 0) {
  if(depth > 4) {
    return;
  }
  if(val.isString()) {
    const QString s = val.toString().trimmed();
    if(!s.isEmpty()) {
      out.append(s);
    }
  } else if(val.isArray()) {
    for(const QJsonValue& v : val.toArray()) {
      appendJsonText(v, out, depth + 1);
    }
  } else if(val.isObject()) {
    const QJsonObject obj = val.toObject();
    for(auto it = obj.constBegin(); it != obj.constEnd(); ++it) {
      appendJsonText(it.value(), out, depth + 1);
    }
  }
}

void parseQueryTerms(const QString& query, QStringList& terms, QStringList& phrases) {
  terms.clear();
  phrases.clear();
  QString cur;
  bool inQuote = false;
  for(int i = 0; i < query.size(); ++i) {
    const QChar c = query.at(i);
    if(c == QLatin1Char('"')) {
      if(inQuote) {
        const QString p = FullTextIndex::fold(cur.simplified());
        if(!p.isEmpty()) {
          phrases.append(p);
          for(const QString& w : p.split(QLatin1Char(' '), Qt::SkipEmptyParts)) {
            if(!terms.contains(w)) {
              terms.append(w);
            }
          }
        }
        cur.clear();
        inQuote = false;
      } else {
        if(!cur.trimmed().isEmpty()) {
          const QString t = FullTextIndex::fold(cur.trimmed());
          if(!terms.contains(t)) {
            terms.append(t);
          }
        }
        cur.clear();
        inQuote = true;
      }
      continue;
    }
    if(c.isSpace() && !inQuote) {
      if(!cur.isEmpty()) {
        const QString t = FullTextIndex::fold(cur);
        if(!t.isEmpty() && !terms.contains(t)) {
          terms.append(t);
        }
        cur.clear();
      }
      continue;
    }
    cur.append(c);
  }
  if(!cur.trimmed().isEmpty()) {
    const QString t = FullTextIndex::fold(cur.simplified());
    if(inQuote && t.contains(QLatin1Char(' '))) {
      phrases.append(t);
      for(const QString& w : t.split(QLatin1Char(' '), Qt::SkipEmptyParts)) {
        if(!terms.contains(w)) {
          terms.append(w);
        }
      }
    } else if(!t.isEmpty() && !terms.contains(t)) {
      terms.append(t);
    }
  }
}

void extractTokensAndTrigrams(const QString& folded, QSet<QString>& tokens, QSet<QString>& trigrams) {
  QString cur;
  const auto flush = [&]() {
    if(cur.isEmpty()) {
      return;
    }
    if(cur.size() <= 32) {
      tokens.insert(cur);
    }
    if(cur.size() >= 3) {
      for(qsizetype i = 0; i + 3 <= cur.size(); ++i) {
        trigrams.insert(cur.mid(i, 3));
      }
    }
    cur.clear();
  };
  for(const QChar c : folded) {
    if(c.isLetterOrNumber() || c == QLatin1Char('_') || c == QLatin1Char('-')) {
      cur.append(c);
    } else {
      flush();
    }
  }
  flush();
}

int countOccurrences(const QString& hay, const QString& needle, int cap = 16) {
  if(needle.isEmpty() || hay.isEmpty()) {
    return 0;
  }
  int count = 0;
  qsizetype pos = 0;
  while(count < cap && (pos = hay.indexOf(needle, pos)) >= 0) {
    ++count;
    pos += needle.size();
  }
  return count;
}

QVector<int> intersectSorted(const QVector<int>& a, const QVector<int>& b) {
  QVector<int> out;
  out.reserve(std::min(a.size(), b.size()));
  qsizetype i = 0;
  qsizetype j = 0;
  while(i < a.size() && j < b.size()) {
    const int av = a.at(i);
    const int bv = b.at(j);
    if(av < bv) {
      ++i;
    } else if(bv < av) {
      ++j;
    } else {
      out.append(av);
      ++i;
      ++j;
    }
  }
  return out;
}

double bm25Tf(int tf, double bodyLen, double avgLen, double k1 = 1.2, double b = 0.75) {
  if(tf <= 0) {
    return 0.0;
  }
  const double norm = 1.0 - b + b * (bodyLen / std::max(1.0, avgLen));
  return (tf * (k1 + 1.0)) / (tf + k1 * norm);
}

QString taskExtraText(const Task& t) {
  QStringList parts;
  if(!t.externalMeta.author.isEmpty()) {
    parts.append(t.externalMeta.author);
  }
  if(!t.externalMeta.issueType.isEmpty()) {
    parts.append(t.externalMeta.issueType);
  }
  if(!t.externalMeta.project.isEmpty()) {
    parts.append(t.externalMeta.project);
  }
  if(!t.externalMeta.milestone.isEmpty()) {
    parts.append(t.externalMeta.milestone);
  }
  if(!t.externalMeta.details.isEmpty()) {
    appendJsonText(t.externalMeta.details, parts);
  }
  if(!t.assignee.isEmpty()) {
    parts.append(t.assignee);
  }
  if(!t.branch.isEmpty()) {
    parts.append(t.branch);
  }
  for(const Label& l : t.labels) {
    if(!l.id.isEmpty()) {
      parts.append(l.id);
    }
  }
  for(const Attachment& a : t.attachments) {
    if(!a.name.isEmpty()) {
      parts.append(a.name);
    }
  }
  if(!t.local.notes.isEmpty()) {
    parts.append(t.local.notes);
  }
  if(!t.local.commentDraft.isEmpty()) {
    parts.append(t.local.commentDraft);
  }
  for(const LocalTag& tg : t.local.tags) {
    if(!tg.id.isEmpty()) {
      parts.append(tg.id);
    }
  }
  for(const LocalCheckItem& ci : t.local.checklist) {
    if(!ci.text.isEmpty()) {
      parts.append(ci.text);
    }
  }
  return parts.join(QLatin1Char(' '));
}

QString statusDisplayName(const QVariantList& statuses, const QString& id) {
  for(const QVariant& sv : statuses) {
    const QVariantMap m = sv.toMap();
    if(m.value(QStringLiteral("id")).toString() == id) {
      return m.value(QStringLiteral("name")).toString();
    }
  }
  return id;
}

}  // namespace

QString FullTextIndex::fold(const QString& text) {
  QString out = text.toLower();
  out.replace(QChar(0x0451), QChar(0x0435));  // ё → е
  return out;
}

QString FullTextIndex::makeSnippet(const QString& text, const QStringList& terms, const QStringList& phrases, int maxLen) {
  if(text.isEmpty()) {
    return {};
  }
  const QString flat = text.simplified();
  if(flat.isEmpty()) {
    return {};
  }
  const QString folded = fold(flat);
  qsizetype bestPos = -1;
  qsizetype bestLen = 0;

  for(const QString& p : phrases) {
    const qsizetype at = folded.indexOf(p);
    if(at >= 0) {
      bestPos = at;
      bestLen = p.size();
      break;
    }
  }
  if(bestPos < 0) {
    for(const QString& t : terms) {
      if(t.isEmpty()) {
        continue;
      }
      const qsizetype at = folded.indexOf(t);
      if(at >= 0 && (bestPos < 0 || at < bestPos)) {
        bestPos = at;
        bestLen = t.size();
      }
    }
  }
  if(bestPos < 0) {
    if(flat.size() <= maxLen) {
      return escapeHtml(flat);
    }
    return escapeHtml(flat.left(maxLen)) + QStringLiteral("…");
  }

  const qsizetype ctxBefore = 35;
  const qsizetype ctxAfter = std::max<qsizetype>(55, maxLen - ctxBefore - bestLen);
  qsizetype start = std::max<qsizetype>(0, bestPos - ctxBefore);
  qsizetype end = std::min<qsizetype>(flat.size(), bestPos + bestLen + ctxAfter);
  // Try not to split words on snippet boundaries.
  if(start > 0) {
    const qsizetype sp = flat.indexOf(QLatin1Char(' '), start);
    if(sp >= 0 && sp < bestPos) {
      start = sp + 1;
    }
  }
  if(end < flat.size()) {
    const qsizetype sp = flat.lastIndexOf(QLatin1Char(' '), end);
    if(sp > bestPos + bestLen) {
      end = sp;
    }
  }

  const QString frag = flat.mid(start, end - start);
  const QString fragFolded = fold(frag);

  // Collect highlight intervals inside `frag`.
  struct Span {
    qsizetype a = 0;
    qsizetype b = 0;
  };

  QVector<Span> spans;
  const auto collectNeedle = [&](const QString& n) {
    if(n.isEmpty()) {
      return;
    }
    qsizetype pos = 0;
    while((pos = fragFolded.indexOf(n, pos)) >= 0) {
      spans.append({pos, pos + n.size()});
      pos += n.size();
    }
  };
  for(const QString& p : phrases) {
    collectNeedle(p);
  }
  for(const QString& t : terms) {
    collectNeedle(t);
  }

  QString out;
  if(start > 0) {
    out.append(QStringLiteral("…"));
  }
  if(spans.isEmpty()) {
    out.append(escapeHtml(frag));
  } else {
    std::sort(spans.begin(), spans.end(), [](const Span& x, const Span& y) {
      return x.a != y.a ? x.a < y.a : x.b > y.b;
    });
    QVector<Span> merged;
    merged.append(spans.first());
    for(qsizetype i = 1; i < spans.size(); ++i) {
      if(spans.at(i).a <= merged.last().b) {
        merged.last().b = std::max(merged.last().b, spans.at(i).b);
      } else {
        merged.append(spans.at(i));
      }
    }
    qsizetype cur = 0;
    for(const Span& s : merged) {
      if(s.a > cur) {
        out.append(escapeHtml(frag.mid(cur, s.a - cur)));
      }
      out.append(QStringLiteral("<b>"));
      out.append(escapeHtml(frag.mid(s.a, s.b - s.a)));
      out.append(QStringLiteral("</b>"));
      cur = s.b;
    }
    if(cur < frag.size()) {
      out.append(escapeHtml(frag.mid(cur)));
    }
  }
  if(end < flat.size()) {
    out.append(QStringLiteral("…"));
  }
  return out;
}

FullTextIndex::CachedDoc FullTextIndex::buildMarkdownDoc(const QString& kind,
                                                         const QString& idKey,
                                                         const QString& profileId,
                                                         const QString& color,
                                                         const QString& title,
                                                         const QString& folder,
                                                         const QString& where,
                                                         const QString& body,
                                                         const QString& frontmatter) {
  CachedDoc doc;
  doc.title = title;
  doc.folder = folder;
  doc.rawBody = body;
  doc.rawExtra = frontmatter;
  doc.whereSub = where;
  doc.kind = kind;
  doc.idKey = idKey;
  doc.profileId = profileId;
  doc.color = color;

  const QString foldedTitle = fold(title);
  const QString titlePrefix = title + QStringLiteral(" · ");
  bool any = false;
  // Pass bodyCap = 0 so the entire markdown body is indexed without truncation.
  for(const heap::md::MdSection& section : heap::md::searchSections(body, 0)) {
    if(section.body.trimmed().isEmpty() && section.title.trimmed().isEmpty()) {
      continue;
    }
    QString sec = section.title;
    if(sec.startsWith(titlePrefix, Qt::CaseInsensitive)) {
      sec = sec.mid(titlePrefix.size());
    }
    const bool isTitle = sec.isEmpty() || sec.compare(title, Qt::CaseInsensitive) == 0;
    const QString label = isTitle ? title : QStringLiteral("%1 › %2").arg(title, sec);
    const QString foldedHeading = isTitle ? foldedTitle : fold(sec);
    const QString foldedBody = fold(section.body);
    doc.sections.append(Section{
        .label = label,
        .heading = isTitle ? QString() : sec,
        .body = section.body,
        .foldedTitle = foldedTitle,
        .foldedHeading = foldedHeading,
        .foldedBody = foldedBody,
        .lowerHaystack = fold(label + QLatin1Char(' ') + section.body),
        .line = section.line,
    });
    any = true;
  }
  if(!any) {
    doc.sections.append(Section{
        .label = title,
        .heading = QString(),
        .body = QString(),
        .foldedTitle = foldedTitle,
        .foldedHeading = QString(),
        .foldedBody = QString(),
        .lowerHaystack = foldedTitle,
        .line = 0,
    });
  }
  // Attach note frontmatter to the first section's searchable text without
  // polluting visible heading labels.
  if(!frontmatter.trimmed().isEmpty() && !doc.sections.isEmpty()) {
    const QString fm = frontmatter.simplified();
    Section& first = doc.sections.first();
    first.foldedHeading = (first.foldedHeading + QLatin1Char(' ') + fold(fm)).trimmed();
    first.lowerHaystack.append(QLatin1Char(' '));
    first.lowerHaystack.append(fold(fm));
    if(first.body.isEmpty()) {
      first.body = fm;
      first.foldedBody = fold(fm);
    }
  }
  return doc;
}

FullTextIndex::CachedDoc FullTextIndex::buildSimpleDoc(const QString& kind,
                                                       const QString& idKey,
                                                       const QString& profileId,
                                                       const QString& color,
                                                       const QString& label,
                                                       const QString& heading,
                                                       const QString& where,
                                                       const QString& titleText,
                                                       const QString& bodyText,
                                                       const QString& rawExtra,
                                                       const QString& eventDate,
                                                       const QString& taskKey) {
  CachedDoc doc;
  doc.title = titleText;
  doc.rawBody = bodyText;
  doc.rawExtra = rawExtra;
  doc.whereSub = where;
  doc.kind = kind;
  doc.idKey = idKey;
  doc.profileId = profileId;
  doc.color = color;
  doc.eventDate = eventDate;
  doc.taskKey = taskKey;
  const QString ft = fold(label);
  const QString fh = fold(heading);
  const QString fb = fold(bodyText);
  doc.sections.append(Section{
      .label = label,
      .heading = heading,
      .body = bodyText,
      .foldedTitle = ft,
      .foldedHeading = fh,
      .foldedBody = fb,
      .lowerHaystack = (ft + QLatin1Char(' ') + fh + QLatin1Char(' ') + fb).simplified(),
      .line = 0,
  });
  return doc;
}

bool FullTextIndex::syncProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel, const QString& snippetsLabel) const {
  bool dirty = false;

  // ── Notes ──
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
    if(it != noteMap.end() && it->rawBody == n.body && it->title == n.title && it->folder == n.folder && it->rawExtra == n.frontmatter &&
       it->whereSub == where && it->color == p.color) {
      continue;
    }
    noteMap.insert(
        n.id,
        buildMarkdownDoc(QStringLiteral("note"), QStringLiteral("noteId"), p.id, p.color, n.title, n.folder, where, n.body, n.frontmatter));
    dirty = true;
  }
  if(noteMap.size() != seenNotes.size()) {
    for(auto it = noteMap.begin(); it != noteMap.end();) {
      if(!seenNotes.contains(it.key())) {
        it = noteMap.erase(it);
        dirty = true;
      } else {
        ++it;
      }
    }
  }

  // ── Doc pages ──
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
    if(it != docMap.end() && it->rawBody == d.body && it->title == d.title && it->whereSub == docWhere && it->color == p.color) {
      continue;
    }
    docMap.insert(d.id,
                  buildMarkdownDoc(
                      QStringLiteral("docPage"), QStringLiteral("pageId"), p.id, p.color, d.title, QString(), docWhere, d.body, QString()));
    dirty = true;
  }
  if(docMap.size() != seenDocs.size()) {
    for(auto it = docMap.begin(); it != docMap.end();) {
      if(!seenDocs.contains(it.key())) {
        it = docMap.erase(it);
        dirty = true;
      } else {
        ++it;
      }
    }
  }

  // ── Tasks ──
  QHash<QString, CachedDoc>& taskMap = m_tasksByProfile[p.id];
  QVector<QString>& taskOrder = m_taskOrder[p.id];
  taskOrder.clear();
  taskOrder.reserve(p.tasks.size());

  QSet<QString> seenTasks;
  seenTasks.reserve(p.tasks.size());
  for(const Task& t : p.tasks) {
    seenTasks.insert(t.id);
    taskOrder.append(t.id);
    const QString key = externalKeyOf(t);
    const QString dispKey = key.isEmpty() ? t.id : key;
    const QString label = QStringLiteral("%1 · %2").arg(dispKey, t.title);
    const QString where = QStringLiteral("%1 · %2").arg(p.name, statusDisplayName(p.statuses, t.status));
    const QString extra = taskExtraText(t);
    const QString body = extra.isEmpty() ? t.desc : (t.desc + QLatin1Char('\n') + extra);
    QStringList tagParts;
    for(const Label& l : t.labels) {
      tagParts.append(l.id);
    }
    for(const LocalTag& tg : t.local.tags) {
      tagParts.append(tg.id);
    }
    if(!t.branch.isEmpty()) {
      tagParts.append(t.branch);
    }
    const QString heading = tagParts.join(QLatin1Char(' '));
    auto it = taskMap.find(t.id);
    if(it != taskMap.end() && it->title == label && it->rawBody == body && it->rawExtra == heading && it->whereSub == where &&
       it->color == p.color) {
      continue;
    }
    taskMap.insert(t.id,
                   buildSimpleDoc(QStringLiteral("task"),
                                  QStringLiteral("taskId"),
                                  p.id,
                                  p.color,
                                  label,
                                  heading,
                                  where,
                                  label,
                                  body,
                                  heading,
                                  QString(),
                                  dispKey));
    dirty = true;
  }
  if(taskMap.size() != seenTasks.size()) {
    for(auto it = taskMap.begin(); it != taskMap.end();) {
      if(!seenTasks.contains(it.key())) {
        it = taskMap.erase(it);
        dirty = true;
      } else {
        ++it;
      }
    }
  }

  // ── Snippets (from docsState JSON) ──
  QHash<QString, CachedDoc>& snipMap = m_snippetsByProfile[p.id];
  QVector<QString>& snipOrder = m_snippetOrder[p.id];
  snipOrder.clear();
  QSet<QString> seenSnips;
  if(!p.docsState.isEmpty()) {
    const QJsonDocument d = QJsonDocument::fromJson(p.docsState.toUtf8());
    if(d.isObject()) {
      const QJsonArray arr = d.object().value(QStringLiteral("snippets")).toArray();
      int idx = 0;
      for(const QJsonValue& v : arr) {
        const QJsonObject sn = v.toObject();
        const QString sid = QString::number(idx++);
        const QString title = sn.value(QStringLiteral("title")).toString();
        const QString lang = sn.value(QStringLiteral("lang")).toString();
        const QString code = sn.value(QStringLiteral("code")).toString();
        QStringList tags;
        for(const QJsonValue& tv : sn.value(QStringLiteral("tags")).toArray()) {
          const QString s = tv.toString().trimmed();
          if(!s.isEmpty()) {
            tags.append(s);
          }
        }
        const QString heading = (lang + QLatin1Char(' ') + tags.join(QLatin1Char(' '))).trimmed();
        const QString where = lang.isEmpty() ? QStringLiteral("%1 · %2").arg(p.name, snippetsLabel)
                                             : QStringLiteral("%1 · %2 · %3").arg(p.name, snippetsLabel, lang);
        const QString body = heading.isEmpty() ? code : (heading + QLatin1Char('\n') + code);
        seenSnips.insert(sid);
        snipOrder.append(sid);
        auto it = snipMap.find(sid);
        if(it != snipMap.end() && it->title == title && it->rawBody == body && it->rawExtra == heading && it->whereSub == where &&
           it->color == p.color) {
          continue;
        }
        snipMap.insert(
            sid,
            buildSimpleDoc(QStringLiteral("snippet"), QStringLiteral("idx"), p.id, p.color, title, heading, where, title, body, heading));
        dirty = true;
      }
    }
  }
  if(snipMap.size() != seenSnips.size()) {
    for(auto it = snipMap.begin(); it != snipMap.end();) {
      if(!seenSnips.contains(it.key())) {
        it = snipMap.erase(it);
        dirty = true;
      } else {
        ++it;
      }
    }
  }

  return dirty;
}

bool FullTextIndex::syncEvents(const QVector<CalEvent>& events, const QVector<Profile>& profiles, const QString& eventsLabel) const {
  bool dirty = false;
  QHash<QString, QPair<QString, QString>> profMeta;
  for(const Profile& p : profiles) {
    profMeta.insert(p.id, {p.name, p.color});
  }
  m_eventOrder.clear();
  m_eventOrder.reserve(events.size());
  QSet<QString> seen;
  seen.reserve(events.size());
  for(const CalEvent& e : events) {
    if(e.id.isEmpty()) {
      continue;
    }
    seen.insert(e.id);
    m_eventOrder.append(e.id);
    const auto pm = profMeta.value(e.profileId);
    const QString dateStr = e.date.isValid() ? e.date.toString(Qt::ISODate) : QString();
    const QString where = pm.first.isEmpty() ? eventsLabel : QStringLiteral("%1 · %2").arg(pm.first, eventsLabel);
    QStringList bodyParts;
    if(!e.location.isEmpty()) {
      bodyParts.append(e.location);
    }
    if(!e.notes.isEmpty()) {
      bodyParts.append(e.notes);
    }
    if(!e.url.isEmpty()) {
      bodyParts.append(e.url);
    }
    if(!e.attendees.isEmpty()) {
      bodyParts.append(e.attendees);
    }
    if(!e.context.isEmpty()) {
      bodyParts.append(e.context);
    }
    const QString body = bodyParts.join(QLatin1Char(' '));
    const QString heading = (e.context + QLatin1Char(' ') + e.location).trimmed();
    auto it = m_events.find(e.id);
    if(it != m_events.end() && it->title == e.title && it->rawBody == body && it->rawExtra == heading && it->whereSub == where &&
       it->eventDate == dateStr && it->color == pm.second) {
      continue;
    }
    m_events.insert(e.id,
                    buildSimpleDoc(QStringLiteral("event"),
                                   QStringLiteral("eventId"),
                                   e.profileId,
                                   pm.second,
                                   e.title,
                                   heading,
                                   where,
                                   e.title,
                                   body,
                                   heading,
                                   dateStr));
    dirty = true;
  }
  if(m_events.size() != seen.size()) {
    for(auto it = m_events.begin(); it != m_events.end();) {
      if(!seen.contains(it.key())) {
        it = m_events.erase(it);
        dirty = true;
      } else {
        ++it;
      }
    }
  }
  return dirty;
}

void FullTextIndex::rebuildInvertedIndex() const {
  m_entries.clear();
  m_tokenIndex.clear();
  m_trigramIndex.clear();
  double totalBodyLen = 0.0;

  const auto pushMap = [&](const QHash<QString, CachedDoc>& map, const QVector<QString>& order) {
    for(const QString& id : order) {
      const auto it = map.constFind(id);
      if(it == map.constEnd()) {
        continue;
      }
      const CachedDoc& doc = it.value();
      for(const Section& s : doc.sections) {
        const int idx = static_cast<int>(m_entries.size());
        FlatEntry fe;
        fe.kind = doc.kind;
        fe.idKey = doc.idKey;
        fe.id = id;
        fe.profileId = doc.profileId;
        fe.color = doc.color;
        fe.label = s.label;
        fe.heading = s.heading;
        fe.whereSub = doc.whereSub;
        fe.rawBody = s.body;
        fe.foldedTitle = s.foldedTitle;
        fe.foldedHeading = s.foldedHeading;
        fe.foldedBody = s.foldedBody;
        fe.eventDate = doc.eventDate;
        fe.taskKey = doc.taskKey;
        fe.line = s.line;
        fe.bodyLen = static_cast<int>(s.foldedBody.size());
        totalBodyLen += static_cast<double>(fe.bodyLen);
        m_entries.append(std::move(fe));

        QSet<QString> tokens;
        QSet<QString> trigrams;
        extractTokensAndTrigrams(s.foldedTitle, tokens, trigrams);
        extractTokensAndTrigrams(s.foldedHeading, tokens, trigrams);
        extractTokensAndTrigrams(s.foldedBody, tokens, trigrams);
        for(const QString& tok : std::as_const(tokens)) {
          m_tokenIndex[tok].append(idx);
        }
        for(const QString& tri : std::as_const(trigrams)) {
          m_trigramIndex[tri].append(idx);
        }
      }
    }
  };

  for(const QString& pid : std::as_const(m_profileOrder)) {
    pushMap(m_notesByProfile.value(pid), m_noteOrder.value(pid));
    pushMap(m_docsByProfile.value(pid), m_docOrder.value(pid));
    pushMap(m_tasksByProfile.value(pid), m_taskOrder.value(pid));
    pushMap(m_snippetsByProfile.value(pid), m_snippetOrder.value(pid));
  }
  pushMap(m_events, m_eventOrder);

  m_avgBodyLen = m_entries.isEmpty() ? 1.0 : std::max(1.0, totalBodyLen / static_cast<double>(m_entries.size()));
  m_indexDirty = false;
}

QVariantList FullTextIndex::entriesForProfile(const Profile& p, const QString& notesLabel, const QString& docsLabel) const {
  if(syncProfile(p, notesLabel, docsLabel, QStringLiteral("Snippets"))) {
    m_indexDirty = true;
  }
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
                                   const QVector<CalEvent>& events,
                                   const QString& kindFilter,
                                   const QString& activeProfileId,
                                   const QString& snippetsLabel,
                                   const QString& eventsLabel) const {
  QStringList terms;
  QStringList phrases;
  parseQueryTerms(query, terms, phrases);
  QVariantList out;
  if(terms.isEmpty() && phrases.isEmpty()) {
    return out;
  }

  // Sync profiles and drop deleted ones.
  bool dirty = false;
  QVector<QString> newOrder;
  newOrder.reserve(profiles.size());
  QSet<QString> seenProfiles;
  for(const Profile& p : profiles) {
    newOrder.append(p.id);
    seenProfiles.insert(p.id);
    if(syncProfile(p, notesLabel, docsLabel, snippetsLabel)) {
      dirty = true;
    }
  }
  if(newOrder != m_profileOrder) {
    m_profileOrder = newOrder;
    dirty = true;
  }
  const auto pruneProfiles = [&](QHash<QString, QHash<QString, CachedDoc>>& byProf, QHash<QString, QVector<QString>>& orderMap) {
    for(auto it = byProf.begin(); it != byProf.end();) {
      if(!seenProfiles.contains(it.key())) {
        orderMap.remove(it.key());
        it = byProf.erase(it);
        dirty = true;
      } else {
        ++it;
      }
    }
  };
  pruneProfiles(m_notesByProfile, m_noteOrder);
  pruneProfiles(m_docsByProfile, m_docOrder);
  pruneProfiles(m_tasksByProfile, m_taskOrder);
  pruneProfiles(m_snippetsByProfile, m_snippetOrder);
  if(syncEvents(events, profiles, eventsLabel)) {
    dirty = true;
  }
  if(dirty || m_indexDirty) {
    rebuildInvertedIndex();
  }
  if(m_entries.isEmpty()) {
    return out;
  }

  // Gather candidate postings via trigram intersection (for terms >= 3 chars)
  // or token lookup (for short terms). Early-exit immediately on empty hit!
  bool haveCandidates = false;
  QVector<int> candidates;
  const auto narrowWith = [&](const QVector<int>& posting) -> bool {
    if(posting.isEmpty()) {
      return false;
    }
    if(!haveCandidates) {
      candidates = posting;
      haveCandidates = true;
    } else {
      candidates = intersectSorted(candidates, posting);
    }
    return !candidates.isEmpty();
  };

  // Prefer rarer posting lists first (cheapest intersections).
  QVector<const QVector<int>*> lists;
  for(const QString& term : terms) {
    if(term.size() >= 3) {
      // Split on non-token boundaries inside term if any.
      QSet<QString> tokSet;
      QSet<QString> triSet;
      extractTokensAndTrigrams(term, tokSet, triSet);
      for(const QString& tri : std::as_const(triSet)) {
        const auto it = m_trigramIndex.constFind(tri);
        if(it == m_trigramIndex.constEnd()) {
          return out;  // guaranteed zero matches!
        }
        lists.append(&it.value());
      }
    } else {
      const auto it = m_tokenIndex.constFind(term);
      if(it != m_tokenIndex.constEnd()) {
        lists.append(&it.value());
      }
    }
  }
  std::sort(lists.begin(), lists.end(), [](const QVector<int>* a, const QVector<int>* b) {
    return a->size() < b->size();
  });
  for(const QVector<int>* list : lists) {
    if(!narrowWith(*list)) {
      return out;
    }
  }

  struct Scored {
    int entryIdx = -1;
    double score = 0.0;
  };

  QVector<Scored> scored;
  const int nDocs = static_cast<int>(m_entries.size());
  const double totalCandidates = haveCandidates ? static_cast<double>(candidates.size()) : static_cast<double>(nDocs);
  const auto idf = [&](double df) {
    return std::log(1.0 + (static_cast<double>(nDocs) - df + 0.5) / (df + 0.5));
  };
  const double approxIdf = std::max(0.1, idf(std::min(static_cast<double>(nDocs), totalCandidates)));

  const auto evaluate = [&](int idx) {
    const FlatEntry& fe = m_entries.at(idx);
    if(!kindFilter.isEmpty() && fe.kind != kindFilter) {
      return;
    }
    const QString titleHay = fe.foldedTitle;
    const QString headHay = fe.foldedHeading;
    const QString bodyHay = fe.foldedBody;
    for(const QString& p : phrases) {
      if(!titleHay.contains(p) && !headHay.contains(p) && !bodyHay.contains(p)) {
        return;
      }
    }
    double score = 0.0;
    for(const QString& term : terms) {
      const int tfTitle = countOccurrences(titleHay, term, 6);
      const int tfHead = countOccurrences(headHay, term, 6);
      const int tfBody = countOccurrences(bodyHay, term, 16);
      if(tfTitle == 0 && tfHead == 0 && tfBody == 0) {
        return;
      }
      // Weight title/key > heading/tags > body.
      const double weightedTf = 3.5 * static_cast<double>(tfTitle) + 2.0 * static_cast<double>(tfHead) + static_cast<double>(tfBody);
      score += approxIdf * bm25Tf(static_cast<int>(std::ceil(weightedTf)), static_cast<double>(fe.bodyLen), m_avgBodyLen);
      if(!fe.taskKey.isEmpty() && fold(fe.taskKey) == term) {
        score += 10.0;  // exact ticket key match always ranks first
      }
      if(titleHay == term || titleHay.startsWith(term)) {
        score += 3.0;
      }
    }
    for(const QString& p : phrases) {
      if(titleHay.contains(p)) {
        score += 6.0;
      } else if(headHay.contains(p)) {
        score += 4.0;
      } else {
        score += 2.0;
      }
    }
    if(!activeProfileId.isEmpty() && fe.profileId == activeProfileId) {
      score += 0.25;
    }
    scored.append({idx, score});
  };

  if(haveCandidates) {
    for(int idx : candidates) {
      evaluate(idx);
    }
  } else {
    for(int idx = 0; idx < nDocs; ++idx) {
      evaluate(idx);
    }
  }

  std::sort(scored.begin(), scored.end(), [](const Scored& a, const Scored& b) {
    if(std::abs(a.score - b.score) > 1e-6) {
      return a.score > b.score;
    }
    return a.entryIdx < b.entryIdx;
  });

  const int maxOut = (limit > 0) ? std::min(limit, static_cast<int>(scored.size())) : static_cast<int>(scored.size());
  out.reserve(maxOut);
  for(int i = 0; i < maxOut; ++i) {
    const FlatEntry& fe = m_entries.at(scored.at(i).entryIdx);
    QVariantMap m;
    m.insert(QStringLiteral("kind"), fe.kind);
    m.insert(QStringLiteral("label"), fe.label);
    m.insert(QStringLiteral("section"), fe.heading);
    m.insert(QStringLiteral("sub"), fe.whereSub);
    m.insert(QStringLiteral("body"), fe.rawBody);
    m.insert(QStringLiteral("snippet"), makeSnippet(fe.rawBody, terms, phrases));
    m.insert(QStringLiteral("profileId"), fe.profileId);
    if(fe.idKey == QLatin1String("idx")) {
      m.insert(fe.idKey, fe.id.toInt());
    } else {
      m.insert(fe.idKey, fe.id);
    }
    m.insert(QStringLiteral("line"), fe.line);
    m.insert(QStringLiteral("color"), fe.color);
    m.insert(QStringLiteral("score"), scored.at(i).score);
    if(!fe.eventDate.isEmpty()) {
      m.insert(QStringLiteral("eventDate"), fe.eventDate);
    }
    out.append(std::move(m));
  }
  return out;
}

QString FullTextIndex::cachedLowerText(const QString& scopeKey, const QString& id, const QString& title, const QString& body) const {
  const QString key = scopeKey + QLatin1Char('\x1f') + id;
  auto it = m_lowerCache.find(key);
  if(it != m_lowerCache.end() && it->rawTitle == title && it->rawBody == body) {
    return it->lowerCombined;
  }
  QString combined;
  combined.reserve(title.size() + 1 + body.size());
  combined.append(title);
  combined.append(QLatin1Char('\n'));
  combined.append(body);
  QString lower = fold(combined);
  m_lowerCache.insert(key, CachedLower{.rawTitle = title, .rawBody = body, .lowerCombined = lower});
  return lower;
}

void FullTextIndex::clear() const {
  m_notesByProfile.clear();
  m_docsByProfile.clear();
  m_tasksByProfile.clear();
  m_snippetsByProfile.clear();
  m_noteOrder.clear();
  m_docOrder.clear();
  m_taskOrder.clear();
  m_snippetOrder.clear();
  m_events.clear();
  m_eventOrder.clear();
  m_profileOrder.clear();
  m_lowerCache.clear();
  m_entries.clear();
  m_tokenIndex.clear();
  m_trigramIndex.clear();
  m_avgBodyLen = 1.0;
  m_indexDirty = true;
}

}  // namespace heap::search
