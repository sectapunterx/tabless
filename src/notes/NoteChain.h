#pragma once

#include <QDateTime>
#include <QRegularExpression>
#include <QString>
#include <QStringList>

// Quick notes that run on (APP-320): a capture made within an hour of the
// last note goes on in that note; after a longer pause, or under another
// label, it starts a new one. Pure functions of what they are handed and
// `now`, so the rule is tested without a clock.
namespace heap::notes {

inline constexpr int kChainMinutes = 60;

// Labels compare as tags do: without the "#", case-insensitively.
inline QString normLabel(const QString& label) {
  QString l = label.trimmed();
  while(l.startsWith(QLatin1Char('#'))) {
    l.remove(0, 1);
  }
  return l.toLower();
}

// Whether a capture labelled `label` at `now` goes on in the note last
// written at `lastAt` under `lastLabel`.
inline bool chainAppends(const QDateTime& lastAt, const QString& lastLabel, const QString& label, const QDateTime& now) {
  if(!lastAt.isValid() || !now.isValid() || now < lastAt) {
    return false;
  }
  return lastAt.secsTo(now) < 60LL * kChainMinutes && normLabel(lastLabel) == normLabel(label);
}

// Extract tags from YAML frontmatter text (lines like "tags: [a, b]",
// "tags: a, b", or "tags:\n  - a\n  - b"). Returned lower-cased, unique, in
// order.
inline QStringList frontmatterTags(const QString& yaml) {
  if(yaml.isEmpty()) {
    return {};
  }
  QStringList out;
  const auto pushTag = [&](QString raw) {
    raw = raw.trimmed();
    if((raw.size() >= 2 && raw.startsWith(QLatin1Char('"')) && raw.endsWith(QLatin1Char('"'))) ||
       (raw.size() >= 2 && raw.startsWith(QLatin1Char('\'')) && raw.endsWith(QLatin1Char('\'')))) {
      raw = raw.mid(1, raw.size() - 2).trimmed();
    }
    while(raw.startsWith(QLatin1Char('#'))) {
      raw.remove(0, 1);
    }
    const QString t = raw.toLower();
    if(!t.isEmpty() && !out.contains(t)) {
      out << t;
    }
  };
  bool inTagsList = false;
  for(const QString& rawLine : yaml.split(QLatin1Char('\n'))) {
    const QString line = rawLine.endsWith(QLatin1Char('\r')) ? rawLine.chopped(1) : rawLine;
    if(inTagsList) {
      const QString trimmed = line.trimmed();
      if(trimmed.startsWith(QStringLiteral("- "))) {
        pushTag(trimmed.mid(2));
        continue;
      }
      if(!trimmed.isEmpty() && (line.at(0).isSpace() || trimmed.startsWith(QLatin1Char('-')))) {
        if(trimmed.startsWith(QLatin1Char('-'))) {
          pushTag(trimmed.mid(1));
        }
        continue;
      }
      inTagsList = false;
    }
    static const QRegularExpression kTagsKey(QStringLiteral(R"(^\s*tags\s*:\s*(.*)$)"), QRegularExpression::CaseInsensitiveOption);
    const auto m = kTagsKey.match(line);
    if(!m.hasMatch()) {
      continue;
    }
    QString val = m.captured(1).trimmed();
    if(val.isEmpty()) {
      inTagsList = true;
      continue;
    }
    if(val.startsWith(QLatin1Char('[')) && val.endsWith(QLatin1Char(']'))) {
      val = val.mid(1, val.size() - 2);
      for(const QString& part : val.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        pushTag(part);
      }
    } else if(val.contains(QLatin1Char(','))) {
      for(const QString& part : val.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        pushTag(part);
      }
    } else {
      for(const QString& part : val.split(QRegularExpression(QStringLiteral(R"(\s+)")), Qt::SkipEmptyParts)) {
        pushTag(part);
      }
    }
  }
  return out;
}

// The #tags of a note's text (including YAML frontmatter `tags:`), as the
// editor draws them (MdHtml): lower case, each once, in order. "#HEAP-12" is a
// ticket, not a tag.
inline QStringList noteTags(const QString& body, const QString& extraFrontmatter = QString()) {
  static const QRegularExpression kTicket(QStringLiteral(R"((?<![A-Za-z0-9_])#[A-Z][A-Z0-9]*-\d+)"));
  static const QRegularExpression kTag(QStringLiteral(R"((?<![\p{L}\p{N}_])#([\p{L}][\p{L}\p{N}_/-]*))"),
                                       QRegularExpression::UseUnicodePropertiesOption);
  QStringList out;
  for(const QString& t : frontmatterTags(extraFrontmatter)) {
    if(!out.contains(t)) {
      out << t;
    }
  }
  QString text = body;
  // Parse inline YAML frontmatter at the very start of the note body if present.
  if(text.startsWith(QStringLiteral("---\n")) || text.startsWith(QStringLiteral("---\r\n"))) {
    const qsizetype fenceStart = text.startsWith(QStringLiteral("---\r\n")) ? 5 : 4;
    const qsizetype end = text.indexOf(QStringLiteral("\n---"), fenceStart - 1);
    if(end > 0) {
      const QString yaml = text.mid(fenceStart, end - fenceStart);
      for(const QString& t : frontmatterTags(yaml)) {
        if(!out.contains(t)) {
          out << t;
        }
      }
      qsizetype after = end + 4;
      while(after < text.size() && text.at(after) != QLatin1Char('\n')) {
        ++after;
      }
      text = text.mid(qMin(after + 1, text.size()));
    }
  }
  text.replace(kTicket, QStringLiteral(" "));
  for(auto it = kTag.globalMatch(text); it.hasNext();) {
    const QString t = it.next().captured(1).toLower();
    if(!out.contains(t)) {
      out << t;
    }
  }
  return out;
}

// A new note's title from the first words written into it: the first line
// with text, without list or heading marks and tags, at most `max` letters,
// cut at a word.
inline QString titleFromEntry(const QString& text, int max = 60) {
  static const QRegularExpression kMarks(QStringLiteral(R"(^\s*(?:#{1,6}\s+|[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+|>\s*)*)"));
  static const QRegularExpression kTags(QStringLiteral(R"((?<![\p{L}\p{N}_])#[\p{L}][\p{L}\p{N}_/-]*)"),
                                        QRegularExpression::UseUnicodePropertiesOption);
  for(QString line : text.split(QLatin1Char('\n'))) {
    line.remove(kMarks);
    line.remove(kTags);
    line = line.simplified();
    if(line.isEmpty()) {
      continue;
    }
    if(line.size() <= max) {
      return line;
    }
    const int cut = line.lastIndexOf(QLatin1Char(' '), max);
    return line.left(cut > max / 2 ? cut : max).trimmed() + QStringLiteral("…");
  }
  return {};
}

}  // namespace heap::notes
