#pragma once

#include "Models.h"

#include <QDate>
#include <QString>
#include <QVector>

// Meeting -> Note -> Action items (PLAN 7a, 7b).
//
// A subscription refresh replaces CalEvent rows wholesale, so a meeting-to-note
// link cannot rely on an ephemeral row index. Stable identity uses the event's
// persistent id (or masterId for recurring occurrences) plus the occurrence
// date, falling back to normalized title + date for events whose subscription
// regenerates ids.
namespace heap::notes {

// Stable lookup key for a meeting occurrence so links survive .ics/CalDAV sync.
QString meetingNoteKey(const QString& eventId, const QString& title, const QDate& occurrenceDate);

// Secondary fallback key (normalized title + ISO date) used when a calendar
// feed rewrites the event id on refresh.
QString meetingNoteFallbackKey(const QString& title, const QDate& occurrenceDate);

QJsonObject meetingNotesMap(const Profile& profile);
void writeMeetingNotesMap(Profile& profile, const QJsonObject& map);
QString eventIdFromMeetingNoteKey(const QString& key);
// For a duplicate pass the copy as both arguments. Only links for events
// and notes that travelled together follow it to the new workspace.
void transferMeetingNotes(Profile& target, const Profile& source, const QHash<QString, QString>& eventIds);

// Builds the initial markdown body for a newly created meeting note in the
// chosen UI language ("ru" or "en").
QString buildMeetingNoteBody(const QString& title,
                             const QDate& occurrenceDate,
                             double startHour,
                             double endHour,
                             const QString& attendees,
                             const QString& joinUrl,
                             const QString& language);

// Folder path for meeting notes ("Meetings" or "Встречи").
QString meetingNoteFolder(const QString& language);

// An unchecked markdown task item (`- [ ] ...` or `* [ ] ...`) in a note that
// does not already carry a task link (`#ID`).
struct ActionItem {
  int lineIndex = -1;  // 0-based line index in note body
  QString text;        // cleaned task text
  int endOffset = -1;  // UTF-16 insertion point before trailing spaces
  QString taskId;      // set only after saving the associated task
};

// Finds all open, unlinked action items (`- [ ] ...`) in `body`.
QVector<ActionItem> extractActionItems(const QString& body);

// Inserts links only for the tasks created, in document order.
QString linkActionItems(const QString& body, const QVector<ActionItem>& items);

}  // namespace heap::notes
