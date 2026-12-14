// Meeting -> Note -> Action items (PLAN 7a, 7b).
// Stores meeting-to-note mappings in Profile::extra["meetingNotes"] without
// bumping kSchemaVersion; links survive calendar subscription refreshes.

#include "AppController.h"

#include "cal/OutlookDesktop.h"
#include "notes/MeetingNotes.h"

#include <QJsonObject>

namespace {

QJsonObject meetingNotesMap(const Profile& p) {
  return p.extra.value(QStringLiteral("meetingNotes")).toObject();
}

void writeMeetingNotesMap(Profile& p, const QJsonObject& map) {
  if(map.isEmpty()) {
    p.extra.remove(QStringLiteral("meetingNotes"));
  } else {
    p.extra.insert(QStringLiteral("meetingNotes"), map);
  }
}

}  // namespace

QString AppController::meetingNoteIdFor(const QString& eventId, const QString& title, const QDate& date) const {
  const int pIdx = profileIndexOf(m_activeProfileId);
  if(pIdx < 0) {
    return {};
  }
  const QJsonObject map = meetingNotesMap(m_profiles.at(pIdx));
  const QString primary = heap::notes::meetingNoteKey(eventId, title, date);
  QString noteId = map.value(primary).toString();
  if(noteId.isEmpty() && !title.trimmed().isEmpty()) {
    const QString fallback = heap::notes::meetingNoteFallbackKey(title, date);
    noteId = map.value(fallback).toString();
  }
  if(!noteId.isEmpty() && m_notes.indexOfId(noteId) >= 0) {
    return noteId;
  }
  return {};
}

QString AppController::openOrCreateMeetingNote(const QString& eventId, const QDate& occurrenceDate) {
  const int eRow = m_events.indexOfId(eventId);
  QString title;
  double startH = 0.0;
  double endH = 0.0;
  QString attendees;
  QString joinUrl;
  QDate day = occurrenceDate.isValid() ? occurrenceDate : m_selectedDate;
  if(eRow >= 0) {
    const CalEvent& ev = m_events.items().at(eRow);
    title = ev.title;
    startH = ev.start;
    endH = ev.end;
    attendees = ev.attendees;
    joinUrl = !ev.url.isEmpty() ? ev.url : heap::cal::firstMeetingUrl(ev.location, ev.notes);
    if(!day.isValid()) {
      day = ev.date;
    }
  }

  QString noteId = meetingNoteIdFor(eventId, title, day);
  if(noteId.isEmpty()) {
    const QString folder = heap::notes::meetingNoteFolder(m_language);
    const QString cleanTitle = title.trimmed().isEmpty()
                                   ? (m_language == QLatin1String("ru") ? QStringLiteral("Встреча") : QStringLiteral("Meeting"))
                                   : title.trimmed();
    const QString noteTitle = day.isValid() ? QStringLiteral("%1 — %2").arg(day.toString(Qt::ISODate), cleanTitle) : cleanTitle;
    noteId = newNote(noteTitle, folder);
    if(!noteId.isEmpty()) {
      const QString body = heap::notes::buildMeetingNoteBody(cleanTitle, day, startH, endH, attendees, joinUrl, m_language);
      setNoteBody(noteId, body);
      const int pIdx = profileIndexOf(m_activeProfileId);
      if(pIdx >= 0) {
        QJsonObject map = meetingNotesMap(m_profiles.at(pIdx));
        map.insert(heap::notes::meetingNoteKey(eventId, cleanTitle, day), noteId);
        map.insert(heap::notes::meetingNoteFallbackKey(cleanTitle, day), noteId);
        writeMeetingNotesMap(m_profiles[pIdx], map);
        saveStateNow();
      }
    }
  }

  if(!noteId.isEmpty()) {
    setActiveNoteId(noteId);
    setCurrentView(QStringLiteral("notes"));
    emit openNoteRequested(noteId);
  }
  return noteId;
}

int AppController::extractNoteActionItems(const QString& noteId) {
  const int row = m_notes.indexOfId(noteId);
  if(row < 0) {
    return 0;
  }
  const Note n = m_notes.items().at(row);
  const QVector<heap::notes::ActionItem> items = heap::notes::extractActionItems(n.body);
  if(items.isEmpty()) {
    return 0;
  }

  QString updatedBody = n.body;
  int created = 0;
  beginUndoGroup(QStringLiteral("meeting-actions"));
  for(const auto& item : items) {
    QVariantMap draft = quickTaskDraft(item.text, QDateTime::currentDateTime());
    if(draft.value(QStringLiteral("title")).toString().trimmed().isEmpty()) {
      draft[QStringLiteral("title")] = item.text;
    }
    const QString existingDesc = draft.value(QStringLiteral("desc")).toString().trimmed();
    const QString backlink = QStringLiteral("[[%1]]").arg(n.title);
    draft[QStringLiteral("desc")] = existingDesc.isEmpty() ? backlink : (existingDesc + QStringLiteral("\n\n") + backlink);
    if(saveTask(draft)) {
      const QString taskId = draft.value(QStringLiteral("id")).toString();
      updatedBody = heap::notes::appendTaskLinkToLine(updatedBody, item.lineIndex, taskId);
      ++created;
    }
  }
  endUndoGroup();

  if(created > 0) {
    setNoteBody(noteId, updatedBody);
  }
  return created;
}
