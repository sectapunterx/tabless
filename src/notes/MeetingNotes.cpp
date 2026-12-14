#include "notes/MeetingNotes.h"

#include <QRegularExpression>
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
  const QStringList lines = body.split(QLatin1Char('\n'));
  // Open markdown task checkbox: `- [ ] text` or `* [ ] text`.
  static const QRegularExpression itemRx(QStringLiteral(R"(^\s*[-*]\s+\[\s\]\s+(.+?)\s*$)"));
  // Already linked to a task: contains `#ABC-123` or `(#ABC-123)` or `#TASK-1`.
  static const QRegularExpression linkedRx(QStringLiteral(R"(\(#[A-Za-z][A-Za-z0-9_]*-\d+\)|(?<!\S)#[A-Za-z][A-Za-z0-9_]*-\d+\b)"));

  bool inFence = false;
  for(int i = 0; i < lines.size(); ++i) {
    const QString& line = lines[i];
    if(line.trimmed().startsWith(QStringLiteral("```")) || line.trimmed().startsWith(QStringLiteral("~~~"))) {
      inFence = !inFence;
      continue;
    }
    if(inFence) {
      continue;
    }
    const auto m = itemRx.match(line);
    if(!m.hasMatch()) {
      continue;
    }
    const QString text = m.captured(1).trimmed();
    if(text.isEmpty() || linkedRx.match(text).hasMatch()) {
      continue;
    }
    out.append(ActionItem{i, text, line});
  }
  return out;
}

QString appendTaskLinkToLine(const QString& body, int lineIndex, const QString& taskId) {
  if(taskId.trimmed().isEmpty()) {
    return body;
  }
  QStringList lines = body.split(QLatin1Char('\n'));
  if(lineIndex < 0 || lineIndex >= lines.size()) {
    return body;
  }
  const QString tag = QStringLiteral(" (#%1)").arg(taskId.trimmed());
  if(lines[lineIndex].contains(QStringLiteral("#%1").arg(taskId.trimmed()))) {
    return body;
  }
  lines[lineIndex] = lines[lineIndex].trimmed().isEmpty() ? lines[lineIndex] : (lines[lineIndex] + tag);
  return lines.join(QLatin1Char('\n'));
}

}  // namespace heap::notes
