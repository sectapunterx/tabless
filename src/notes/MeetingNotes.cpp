#include "markdown/MdParser.h"
#include "notes/MeetingNotes.h"

#include <QRegularExpression>
#include <QSet>
#include <QStringList>

#include <cmath>

namespace heap::notes {

namespace {

QString formatClock(double hour) {
  const int totalMin = qBound(0, static_cast<int>(std::lround(hour * 60.0)), 24 * 60);
  const int h = totalMin / 60;
  const int m = totalMin % 60;
  return QStringLiteral("%1:%2").arg(h, 2, 10, QLatin1Char('0')).arg(m, 2, 10, QLatin1Char('0'));
}

QString normalizeTitle(const QString& title) {
  QString t = title.trimmed().toLower();
  static const QRegularExpression ws(QStringLiteral(R"(\s+)"));
  t.replace(ws, QStringLiteral(" "));
  return t;
}

}  // namespace

QJsonObject meetingNotesMap(const Profile& profile) {
  return profile.extra.value(QStringLiteral("meetingNotes")).toObject();
}

void writeMeetingNotesMap(Profile& profile, const QJsonObject& map) {
  if(map.isEmpty()) {
    profile.extra.remove(QStringLiteral("meetingNotes"));
  } else {
    profile.extra.insert(QStringLiteral("meetingNotes"), map);
  }
}

QString eventIdFromMeetingNoteKey(const QString& key) {
  // Resource UIDs can contain '@'. Only the final separator introduces the
  // occurrence date. Legacy title-only keys cannot identify a copied series.
  const auto separator = key.lastIndexOf(QLatin1Char('@'));
  if(!key.startsWith(QLatin1String("ev:")) || separator <= 3) {
    return {};
  }
  const auto occurrence = key.mid(separator + 1);
  if(occurrence != QLatin1String("undated") && !QDate::fromString(occurrence, Qt::ISODate).isValid()) {
    return {};
  }
  return key.mid(3, separator - 3);
}

void transferMeetingNotes(Profile& target, const Profile& source, const QHash<QString, QString>& eventIds) {
  const auto old = meetingNotesMap(source);
  if(old.isEmpty()) {
    return;
  }
  auto moved = &source == &target ? QJsonObject{} : meetingNotesMap(target);
  QSet<QString> notes;
  for(const auto& note : source.notes) {
    notes.insert(note.id);
  }
  for(auto it = old.constBegin(); it != old.constEnd(); ++it) {
    const auto key = it.key();
    const auto id = eventIdFromMeetingNoteKey(key);
    const auto mapped = eventIds.value(id);
    if(id.isEmpty() || mapped.isEmpty() || !notes.contains(it.value().toString())) {
      continue;
    }
    const auto next = QStringLiteral("ev:") + mapped + key.mid(3 + id.size());
    if(!moved.contains(next)) {
      moved.insert(next, it.value());
    }
  }
  writeMeetingNotesMap(target, moved);
}

QString meetingNoteKey(const QString& eventId, const QString& title, const QDate& occurrenceDate) {
  const QString iso = occurrenceDate.isValid() ? occurrenceDate.toString(Qt::ISODate) : QStringLiteral("undated");
  const QString id = eventId.trimmed();
  if(!id.isEmpty()) {
    return QStringLiteral("ev:") + id + QLatin1Char('@') + iso;
  }
  return meetingNoteFallbackKey(title, occurrenceDate);
}

QString meetingNoteFallbackKey(const QString& title, const QDate& occurrenceDate) {
  const QString iso = occurrenceDate.isValid() ? occurrenceDate.toString(Qt::ISODate) : QStringLiteral("undated");
  return QStringLiteral("title:") + normalizeTitle(title) + QLatin1Char('@') + iso;
}

QString meetingNoteFolder(const QString& language) {
  return language == QLatin1String("ru") ? QStringLiteral("Встречи") : QStringLiteral("Meetings");
}

QString buildMeetingNoteBody(const QString& title,
                             const QDate& occurrenceDate,
                             double startHour,
                             double endHour,
                             const QString& attendees,
                             const QString& joinUrl,
                             const QString& language) {
  const bool ru = language == QLatin1String("ru");
  const QString heading = title.trimmed().isEmpty() ? (ru ? QStringLiteral("Встреча") : QStringLiteral("Meeting")) : title.trimmed();
  QStringList lines;
  lines << QStringLiteral("# %1").arg(heading);
  lines << QString();

  QStringList meta;
  if(occurrenceDate.isValid()) {
    QString when = occurrenceDate.toString(Qt::ISODate);
    if(endHour > startHour && startHour >= 0.0) {
      when += QStringLiteral(" · %1–%2").arg(formatClock(startHour), formatClock(endHour));
    }
    meta << (ru ? QStringLiteral("**Дата:** %1").arg(when) : QStringLiteral("**Date:** %1").arg(when));
  }
  if(!attendees.trimmed().isEmpty()) {
    meta << (ru ? QStringLiteral("**Участники:** %1").arg(attendees.trimmed())
                : QStringLiteral("**Attendees:** %1").arg(attendees.trimmed()));
  }
  if(!joinUrl.trimmed().isEmpty()) {
    meta << (ru ? QStringLiteral("**Ссылка:** %1").arg(joinUrl.trimmed()) : QStringLiteral("**Link:** %1").arg(joinUrl.trimmed()));
  }
  if(!meta.isEmpty()) {
    lines << meta.join(QStringLiteral("\n"));
    lines << QString();
  }

  lines << (ru ? QStringLiteral("## Заметки") : QStringLiteral("## Notes"));
  lines << QString();
  lines << QStringLiteral("- ");
  lines << QString();
  lines << (ru ? QStringLiteral("## Договорённости") : QStringLiteral("## Action items"));
  lines << QString();
  lines << QStringLiteral("- [ ] ");
  return lines.join(QLatin1Char('\n'));
}

QVector<ActionItem> extractActionItems(const QString& body) {
  QVector<ActionItem> out;
  if(!body.contains(QLatin1String("[ ]"))) {
    return out;
  }
  // Ask the editor's Markdown parser which checkboxes are real. Regex-only
  // fence tracking extracted examples from long fences and indented code.
  const md::MdSourceMap src(body);
  const md::MdAst ast = md::parse(src);
  // Accept both the old (#APP-42) spelling and clickable wiki links.
  static const QRegularExpression linkedRx(QStringLiteral(R"((?<![\w-])#[\w-]+-\d+\b|\[\[\s*[^\s\[\]|]+-\d+\s*(?:\|[^\]\r\n]*)?\]\])"));
  for(const md::MdBlock& block : ast.blocks) {
    if(block.type != md::BlockType::ListItem || !block.isTask || block.taskMark != QChar(u' ') || block.taskMarkByte < 0) {
      continue;
    }
    const int line = src.lineOfByte(block.taskMarkByte);
    const int start = src.byteToUtf16(block.taskMarkByte) + 2;
    int end = src.byteToUtf16(src.lineEndByte(line));
    while(end > start && body.at(end - 1).isSpace()) {
      --end;
    }
    if(end <= start) {
      continue;
    }
    const QString text = body.mid(start, end - start).trimmed();
    if(!text.isEmpty() && !linkedRx.match(text).hasMatch()) {
      out.append(ActionItem{line, text, end, {}});
    }
  }
  return out;
}

QString linkActionItems(const QString& body, const QVector<ActionItem>& items) {
  // A single pass including for a long checklist. Keep multiline formatting,
  // hard breaks, and the original CR/LF sequences byte for byte.
  QString linked;
  linked.reserve(body.size());
  int from = 0;
  for(const auto& item : items) {
    if(item.taskId.isEmpty() || item.endOffset <= from || item.endOffset > body.size()) {
      continue;
    }
    linked += QStringView(body).mid(from, item.endOffset - from);
    linked += QStringLiteral(" [[%1]]").arg(item.taskId);
    from = item.endOffset;
  }
  linked += QStringView(body).mid(from);
  return linked;
}

}  // namespace heap::notes
