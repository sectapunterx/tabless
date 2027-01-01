#pragma once

#include <QHash>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVector>

namespace heap::md {
struct MdAst;
}

namespace heap::notes {

struct WikiSpan {
  // Original escaped spelling, including any heading and label. Offsets
  // exclude both pairs of brackets and refer to the unmodified UTF-16 text.
  qsizetype start;
  qsizetype length;
  int line;
};

QVector<WikiSpan> wikiSpans(const QString& markdown);
// Fast candidate check only. The parsed tree excludes code, links and escapes.
bool mayHaveTaskReferences(const QString& markdown);
QStringList taskReferences(const QString& markdown);
// The caller already parsed this exact, unmodified Markdown for web links.
QStringList taskReferences(const QString& markdown, const md::MdAst& cached);
QString markLinkedChecklists(const QString& markdown, const QStringList& keys, bool done);
QString remapTaskLinks(const QString& markdown, const QHash<QString, QString>& ids);
QString lineFingerprint(QStringView line);

// Parsing is independent of the current selection, title and folder.
// Retain the implicitly shared source for an exact comparison on the next
// read. Resolve the saved spans against the live catalogue, never cache ids.
class ReadCache {
 public:
  QVector<WikiSpan> links(const QString& id, const QString& body);
  QStringList tags(const QString& id, const QString& body);

  void clear() {
    m_entries.clear();
  }

 private:
  struct Entry {
    QString source;
    QVector<WikiSpan> spans;
    QStringList tags;
    bool scannedLinks = false;
    bool scannedTags = false;
  };

  Entry& entry(const QString& id, const QString& body);
  QHash<QString, Entry> m_entries;
};

// Pure note-graph helpers over a single markdown blob (heap. stores all of a
// profile's notes as one string). No QObject, no I/O — unit-tested directly.

// Every markdown heading's text (the part after the leading #'s), in document
// order, de-duplicated. Used to populate [[wiki-link]] autocomplete.
QStringList collectHeadings(const QString& markdown);

// Backlinks: group every [[target]] occurrence by its target. Returns
// [ { "target": <text>, "refs": [ { "line": <1-based>, "text": <trimmed line> }, … ] }, … ]
// sorted by target. `resolved` is true when a heading with that text exists.
QVariantList collectBacklinks(const QString& markdown);

// 0-based character offset of the first heading whose text equals `heading`
// (case-insensitive, trimmed), or -1. Lets the UI jump to a link target.
int headingOffset(const QString& markdown, const QString& heading);

}  // namespace heap::notes
