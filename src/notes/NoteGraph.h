#pragma once

#include "Models.h"

#include "notes/NoteLinks.h"

#include <QRegularExpression>
#include <QString>
#include <QVector>

#include <optional>

// Links between notes.
//
// `[[Target]]` already worked, for one meaning of "target": a heading inside
// the single blob a profile's notes used to be. Now that a profile holds many
// notes, the thing a reader means by [[Standup]] is almost always the note
// called Standup — and following it has to cross from one document to another,
// which the old resolver had no concept of.
//
// Resolution order is note, then heading, then nothing. A note wins because it
// is the coarser and more deliberate thing: somebody who named a note Standup
// meant it, where a heading called Standup may be one of several.
//
// NoteLinks.h stays as it was and still answers the within-one-document
// questions; this answers the across-notes ones.
namespace heap::notes {

struct LinkTarget {
  enum Kind { Missing, NoteRef, HeadingRef, Ambiguous };

  Kind kind = Missing;
  // The note to open, for NoteRef.
  QString noteId;
  // The heading text, for HeadingRef — the caller already has the document and
  // can find the offset with NoteLinks::headingOffset().
  QString heading;
  QStringList candidates{};
};

// One note linking to another.
struct Backlink {
  QString noteId;
  QString noteTitle;
  int line = 0;  // 1-based, in the linking note
  QString text;  // the line it appeared on, trimmed
};

namespace detail {

inline QString normalise(const QString& s) {
  return s.trimmed().toLower();
}

// md4c's rule, so the editor and the preview agree: a backslash before ASCII
// punctuation makes it literal. "[[C\# basics]]" names the note "C# basics"
// rather than the heading "basics" of a note called "C".
inline bool isEscapable(QChar c) {
  const char16_t u = c.unicode();
  return (u >= '!' && u <= '/') || (u >= ':' && u <= '@') || (u >= '[' && u <= '`') || (u >= '{' && u <= '~');
}

inline QString unescapeLink(const QString& s) {
  QString out;
  out.reserve(s.size());
  for(qsizetype i = 0; i < s.size(); ++i) {
    if(s.at(i) == QLatin1Char('\\') && i + 1 < s.size() && isEscapable(s.at(i + 1))) {
      ++i;
    }
    out += s.at(i);
  }
  return out;
}

// Where `ch` appears in `s` other than escaped.
inline QVector<qsizetype> unescapedAt(const QString& s, QChar ch) {
  QVector<qsizetype> out;
  for(qsizetype i = 0; i < s.size(); ++i) {
    if(s.at(i) == QLatin1Char('\\') && i + 1 < s.size() && isEscapable(s.at(i + 1))) {
      ++i;
    } else if(s.at(i) == ch) {
      out << i;
    }
  }
  return out;
}

// One way to read the text between [[ and ]]: the note it names, the heading
// after '#', and where the name ends in that text.
struct NameSplit {
  QString name;
  QString heading;
  qsizetype nameEnd = 0;
};

// Every reading of a link target, most literal first.
//
// The whole text comes first, so a note whose title has a '#' or '|' in it is
// found by its title: "[[C# basics]]" typed by hand, and the preview's target,
// which md4c hands over already unescaped. Then the text before each '|' (the
// rest is a label), and within that each '#' (the rest is a heading). The
// caller takes the first reading that names a note.
inline QVector<NameSplit> nameSplits(const QString& inner) {
  QVector<NameSplit> out;
  out.append({unescapeLink(inner).trimmed(), QString(), inner.size()});
  QVector<qsizetype> ends = unescapedAt(inner, QLatin1Char('|'));
  ends << inner.size();
  for(const qsizetype end : ends) {
    const QString pre = inner.left(end);
    if(end != inner.size()) {
      out.append({unescapeLink(pre).trimmed(), QString(), end});
    }
    for(const qsizetype hash : unescapedAt(pre, QLatin1Char('#'))) {
      out.append({unescapeLink(pre.left(hash)).trimmed(), unescapeLink(pre.mid(hash + 1)).trimmed(), hash});
    }
  }
  return out;
}

}  // namespace detail

// A title as it is written inside [[ ]]. '#' and '|' would otherwise start a
// heading and a label, and a backslash before punctuation (or before the
// closing brackets) would escape it, so all three are escaped.
inline QString escapeLinkName(const QString& title) {
  QString out;
  out.reserve(title.size() + 4);
  for(qsizetype i = 0; i < title.size(); ++i) {
    const QChar c = title.at(i);
    if(c == QLatin1Char('#') || c == QLatin1Char('|') ||
       (c == QLatin1Char('\\') && (i + 1 == title.size() || detail::isEscapable(title.at(i + 1))))) {
      out += QLatin1Char('\\');
    }
    out += c;
  }
  return out;
}

// Every [[target]] in `markdown`, in document order, de-duplicated by the text
// between the brackets.
inline QStringList linkTargetsIn(const QString& markdown) {
  QStringList out;
  QSet<QString> seen;
  for(const WikiSpan& span : wikiSpans(markdown)) {
    const QString target = markdown.mid(span.start, span.length).trimmed();
    if(target.isEmpty()) {
      continue;
    }
    const QString key = detail::normalise(target);
    if(!seen.contains(key)) {
      seen.insert(key);
      out << target;
    }
  }
  return out;
}

// The part of a link target that names a note: "Standup#Risks" and
// "Standup|the daily one" both name Standup. An escaped "\#" or "\|" is part
// of the name.
inline QString noteNameOf(const QString& target) {
  QString t = target;
  const QVector<qsizetype> bars = detail::unescapedAt(t, QLatin1Char('|'));
  if(!bars.isEmpty()) {
    t = t.left(bars.first());
  }
  const QVector<qsizetype> hashes = detail::unescapedAt(t, QLatin1Char('#'));
  if(!hashes.isEmpty()) {
    t = t.left(hashes.first());
  }
  return detail::unescapeLink(t).trimmed();
}

// The heading part of "Note#Heading", or empty.
inline QString headingPartOf(const QString& target) {
  QString t = target;
  const QVector<qsizetype> bars = detail::unescapedAt(t, QLatin1Char('|'));
  if(!bars.isEmpty()) {
    t = t.left(bars.first());
  }
  const QVector<qsizetype> hashes = detail::unescapedAt(t, QLatin1Char('#'));
  return hashes.isEmpty() ? QString() : detail::unescapeLink(t.mid(hashes.first() + 1)).trimmed();
}

// The ATX headings of a note, skipping fenced code. A line that merely starts
// with '#' is not a heading: "# comment" inside a ```bash fence is code, and
// "#HEAP-12 is blocked" is a ticket — both used to answer [[comment]] links.
inline QStringList headingsOf(const QString& body) {
  static const QRegularExpression heading(QStringLiteral(R"(^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$)"));
  QStringList out;
  QString fence;
  for(const QString& raw : body.split(QLatin1Char('\n'))) {
    const QString line = raw.endsWith(QLatin1Char('\r')) ? raw.chopped(1) : raw;
    const QString trimmed = line.trimmed();
    if(fence.isEmpty()) {
      if(trimmed.startsWith(QStringLiteral("```")) || trimmed.startsWith(QStringLiteral("~~~"))) {
        fence = trimmed.left(3);
        continue;
      }
    } else {
      if(trimmed.startsWith(fence)) {
        fence.clear();
      }
      continue;
    }
    const auto m = heading.match(line);
    if(m.hasMatch() && !m.captured(1).trimmed().isEmpty()) {
      out << m.captured(1).trimmed();
    }
  }
  return out;
}

// Batch queries need the addressed note, never the offset of a heading.
// Retain duplicate names in catalogue order so a click and a backlink
// always use the same ambiguity rules.
struct BacklinkIndex {
  QHash<QString, QVector<int>> names;
  QHash<QString, int> byId;

  explicit BacklinkIndex(const QVector<Note>& notes) {
    for(int i = 0; i < notes.size(); ++i) {
      const auto& n = notes.at(i);
      byId.insert(n.id, i);
      const auto add = [&](const QString& name) {
        auto& candidates = names[detail::normalise(name)];
        if(candidates.isEmpty() || candidates.last() != i) {
          candidates.append(i);
        }
      };
      add(n.title);
      add(QStringLiteral("id:") + n.id);
      if(!n.folder.isEmpty()) {
        add(n.folder + QLatin1Char('/') + n.title);
      }
    }
  }
};

// What `target` points at, given every note there is.
//
// `fromNoteId` is the note the link was written in: a bare heading only
// resolves within it, because "see [[Risks]]" in one note should not silently
// jump to a section of an unrelated one. "[[Other#Risks]]" names the note, so
// that one crosses.
//
// Exact paths and explicit IDs are supported. A duplicate title can be
// resolved within its own source/folder; otherwise the user chooses.
inline LinkTarget resolveLink(const QString& target,
                              const QVector<Note>& notes,
                              const QString& fromNoteId,
                              const BacklinkIndex* index = nullptr) {
  const QString name = detail::normalise(noteNameOf(target));
  const QString headingPart = headingPartOf(target);
  if(name.isEmpty() && headingPart.isEmpty()) {
    return {};
  }

  const Note* from = nullptr;
  if(index != nullptr) {
    const int row = index->byId.value(fromNoteId, -1);
    if(row >= 0) {
      from = &notes.at(row);
    }
  } else {
    for(const Note& n : notes) {
      if(n.id == fromNoteId) {
        from = &n;
        break;
      }
    }
  }

  const auto headingIn = [](const Note& n, const QString& wanted) -> QString {
    const QString needle = detail::normalise(wanted);
    for(const QString& h : headingsOf(n.body)) {
      if(detail::normalise(h) == needle) {
        return h;
      }
    }
    return {};
  };

  // A note, by title. Exact-but-case-insensitive only: a prefix match would
  // make renaming one note silently repoint links that named another. Each
  // reading of the target in turn, so "C# basics" is the note of that name
  // before it is a heading of a note called "C".
  for(const detail::NameSplit& split : detail::nameSplits(target)) {
    const QString wanted = detail::normalise(split.name);
    if(wanted.isEmpty()) {
      continue;
    }
    const Note* hit = nullptr;
    QStringList candidates;
    int best = -1;
    const auto consider = [&](const Note& n) {
      const bool idMatch = split.name == QStringLiteral("id:") + n.id;
      const bool matchesPath =
          !n.folder.isEmpty() && wanted.contains(QLatin1Char('/')) && detail::normalise(n.folder + QLatin1Char('/') + n.title) == wanted;
      if(!idMatch && !matchesPath && detail::normalise(n.title) != wanted) {
        return;
      }
      int rank = idMatch ? 10 : (matchesPath ? 4 : 0);
      if(from != nullptr && !from->vaultSource.isEmpty() && n.vaultSource == from->vaultSource) {
        rank += 2;
      }
      if(from != nullptr && n.folder == from->folder) {
        ++rank;
      }
      if(rank > best) {
        candidates.clear();
        hit = &n;
        best = rank;
      }
      if(rank == best) {
        candidates.append(n.id);
      }
    };
    if(index) {
      for(int row : index->names.value(wanted)) {
        consider(notes.at(row));
      }
    } else {
      for(const Note& n : notes) {
        consider(n);
      }
    }
    if(candidates.size() > 1) {
      return {LinkTarget::Ambiguous, {}, split.heading, candidates};
    }
    if(hit != nullptr) {
      if(index == nullptr && !split.heading.isEmpty()) {
        const QString h = headingIn(*hit, split.heading);
        if(!h.isEmpty()) {
          return {LinkTarget::HeadingRef, hit->id, h};
        }
      }
      return {LinkTarget::NoteRef, hit->id, QString()};
    }
  }

  // Failing that, a heading in the note the link was written in — the whole
  // target for [[Risks]] (and for [[C# notes]]), the part after '#' for
  // [[#Risks]].
  if(index == nullptr && from != nullptr) {
    const QString whole = detail::unescapeLink(target).trimmed();
    if(!whole.isEmpty()) {
      const QString h = headingIn(*from, whole);
      if(!h.isEmpty()) {
        return {LinkTarget::HeadingRef, from->id, h};
      }
    }
    const QString wanted = name.isEmpty() ? headingPart : noteNameOf(target);
    if(name.isEmpty() || headingPart.isEmpty()) {
      const QString h = headingIn(*from, wanted);
      if(!h.isEmpty()) {
        return {LinkTarget::HeadingRef, from->id, h};
      }
    }
  }

  return {};
}

// Which notes link to `noteId`, and where.
//
// A note does not count as linking to itself: the backlinks panel exists to
// answer "what else refers to this", and listing the note you are reading is
// noise. [[Title#heading]] and [[Title|label]] are links to the note too.
inline QVector<Backlink> backlinksTo(const QString& noteId, const QVector<Note>& notes, ReadCache* cache = nullptr) {
  QVector<Backlink> out;
  QString title;
  for(const Note& n : notes) {
    if(n.id == noteId) {
      title = n.title;
      break;
    }
  }
  if(title.trimmed().isEmpty()) {
    return out;
  }
  std::optional<BacklinkIndex> index;
  for(const Note& n : notes) {
    if(n.id == noteId) {
      continue;
    }
    int previous = -1;
    const auto spans = cache ? cache->links(n.id, n.body) : wikiSpans(n.body);
    for(const WikiSpan& span : spans) {
      if(span.line == previous) {
        continue;
      }
      const QString inner = n.body.mid(span.start, span.length);
      if(!index) {
        index.emplace(notes);
      }
      const auto target = resolveLink(inner, notes, n.id, &*index);
      if(target.noteId != noteId) {
        continue;
      }
      previous = span.line;
      const qsizetype start = n.body.lastIndexOf(QLatin1Char('\n'), span.start) + 1;
      const qsizetype end = n.body.indexOf(QLatin1Char('\n'), span.start);
      out.append({n.id, n.title, span.line + 1, n.body.mid(start, end < 0 ? -1 : end - start).trimmed()});
    }
  }
  return out;
}

// Resolve against the catalogue before a change, then verify every replacement
// against the new catalogue. A move can change the meaning of a link at BOTH
// ends (the addressed note and the folder of the writer). The two indexes are
// shared for the entire edit, including links on tasks and in Docs.
class NoteAddressChange {
 public:
  NoteAddressChange(const QVector<Note>& before,
                    const QVector<Note>& after,
                    const QString& mergedFrom = {},
                    const QString& mergedInto = {}) :
      m_before(before), m_after(after), m_old(before), m_new(after), m_from(mergedFrom), m_into(mergedInto) {
  }

  QString rewrite(const QString& body, const QString& author = {}) const {
    if(!body.contains(QStringLiteral("[["))) {
      return body;
    }
    const QString destination = redirect(author);
    QString changed;
    qsizetype start = 0;
    for(const WikiSpan& span : wikiSpans(body)) {
      const QString inner = body.mid(span.start, span.length);
      const QString prevId = resolveLink(inner, m_before, author, &m_old).noteId;
      if(prevId.isEmpty()) {
        continue;  // Ambiguous before the edit: there is no safe target to infer.
      }
      const QString id = redirect(prevId);
      const int row = m_new.byId.value(id, -1);
      if(row < 0) {
        continue;
      }
      const Note& prev = m_before.at(m_old.byId.value(prevId));
      const Note& next = m_after.at(row);
      const auto works = [&](const QString& candidate) {
        return resolveLink(candidate, m_after, destination, &m_new).noteId == id;
      };
      if(prev.title == next.title && works(inner)) {
        continue;
      }
      QString replacement;
      for(const auto& split : detail::nameSplits(inner)) {
        const QString name = detail::normalise(split.name);
        const bool path = !prev.folder.isEmpty() && name == detail::normalise(prev.folder + QLatin1Char('/') + prev.title);
        const bool byId = split.name == QStringLiteral("id:") + prev.id;
        if(!path && !byId && name != detail::normalise(prev.title)) {
          continue;
        }
        const QString suffix = inner.mid(split.nameEnd);
        if(!byId) {
          const QString shortName = escapeLinkName(next.title) + suffix;
          const QString fullName = escapeLinkName(next.folder) + QLatin1Char('/') + shortName;
          if(path && !next.folder.isEmpty() && works(fullName)) {
            replacement = fullName;
          } else if(works(shortName)) {
            replacement = shortName;
          } else if(!next.folder.isEmpty() && works(fullName)) {
            replacement = fullName;
          }
        }
        if(replacement.isEmpty()) {
          replacement = QStringLiteral("id:") + id + suffix;
          if(!byId && detail::unescapedAt(suffix, QLatin1Char('|')).isEmpty()) {
            replacement += QLatin1Char('|') + escapeLinkName(next.title);
          }
        }
        break;
      }
      if(!replacement.isEmpty() && replacement != inner) {
        changed += body.mid(start, span.start - start);
        changed += replacement;
        start = span.start + span.length;
      }
    }
    return start == 0 ? body : changed + body.mid(start);
  }

 private:
  QString redirect(const QString& id) const {
    return !m_from.isEmpty() && id == m_from ? m_into : id;
  }

  QVector<Note> m_before, m_after;
  BacklinkIndex m_old, m_new;
  QString m_from, m_into;
};

// Targets in `markdown` that no note and no heading answers to.
//
// Worth surfacing rather than leaving as dead text: in a linked set of notes a
// broken link is usually a note somebody meant to write.
inline QStringList unresolvedLinksIn(const QString& markdown, const QVector<Note>& notes, const QString& fromNoteId) {
  QStringList out;
  for(const QString& target : linkTargetsIn(markdown)) {
    if(resolveLink(target, notes, fromNoteId).kind == LinkTarget::Missing) {
      out << target;
    }
  }
  return out;
}

}  // namespace heap::notes
