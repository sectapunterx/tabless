// Meeting -> Note -> Action items (PLAN 7a, 7b).
// Stores meeting-to-note mappings in Profile::extra["meetingNotes"] without
// bumping kSchemaVersion; links survive calendar subscription refreshes.

#include "AppController.h"

#include "cal/Occurrences.h"
#include "cal/OutlookDesktop.h"
#include "notes/MeetingNotes.h"
#include "notes/NoteGraph.h"

#include <QJsonObject>
#include <QScopedValueRollback>

#include <algorithm>

namespace {

using heap::notes::meetingNotesMap;
using heap::notes::writeMeetingNotesMap;

// Read the displayed occurrence (including its DST offset) and key an
// exception by the instance it replaced, even if it moved across midnight.
struct NoteOccurrence {
  CalEvent event;
  QString key;
  QDate sourceDay;
};

NoteOccurrence noteOccurrence(const QVector<CalEvent>& events, int row, QDate date, const QString& sourceDay) {
  const auto& src = events.at(row);
  CalEvent event = heap::cal::localized(src, QTimeZone::systemTimeZone());
  const QString identity = src.masterId.isEmpty() ? src.id : src.masterId;
  QDate original = src.originalDate.isValid() ? src.originalDate : src.date;
  const QDate requested = QDate::fromString(sourceDay, Qt::ISODate);
  if((!sourceDay.isEmpty() && !requested.isValid()) || src.invitation.value("cancelled").toBool()) {
    return {};
  }
  if(!src.rrule.isEmpty()) {
    if(!date.isValid()) {
      return {};
    }
    QVector<CalEvent> series{src};
    for(const auto& item : events) {
      if(item.masterId == src.id) {
        series.append(item);
      }
    }
    bool found = false;
    for(const auto& occ : heap::cal::expandEvents(series, date, date)) {
      if(occ.event.id != src.id || (requested.isValid() && occ.occurrenceDate != requested)) {
        continue;
      }
      if(found) {
        return {};  // A date alone cannot select one of two overnight segments.
      }
      event = occ.event;
      original = occ.occurrenceDate;
      found = true;
    }
    if(!found) {
      return {};
    }
  } else if(!src.masterId.isEmpty() && requested.isValid() && original != requested) {
    return {};
  }
  // A standalone meeting keeps its identity when moved. A recurring
  // occurrence needs the original date as well as the series id.
  const auto keyDate = src.masterId.isEmpty() && src.rrule.isEmpty() ? QDate() : original;
  return {event, heap::notes::meetingNoteKey(identity, {}, keyDate), keyDate};
}

}  // namespace

void AppController::moveSeriesNotes(const CalEvent& master,
                                    const CalEvent& target,
                                    const QDate& from,
                                    const std::function<QDate(const QDate&)>& destination) {
  // A note belongs to its workspace. Even for a global calendar entry
  // each profile keeps its own minutes. Never move a note between owners.
  if(master.profileId != target.profileId || master.id.isEmpty()) {
    return;
  }
  const auto prefix = QStringLiteral("ev:") + master.id + QLatin1Char('@');
  for(auto& profile : m_profiles) {
    if(!master.profileId.isEmpty() && profile.id != master.profileId) {
      continue;
    }
    const auto before = meetingNotesMap(profile);
    auto after = before;
    QJsonObject additions;
    // Remove first, then insert. When a daily series moves by one day,
    // tomorrow's existing note also needs its own move.
    for(auto it = before.constBegin(); it != before.constEnd(); ++it) {
      const auto key = it.key();
      if(!key.startsWith(prefix) || key.size() != prefix.size() + 10) {
        continue;
      }
      const auto day = QDate::fromString(key.mid(prefix.size()), Qt::ISODate);
      if(!day.isValid() || (from.isValid() && day < from) || (!destination && day != from)) {
        continue;
      }
      // An entirely new pattern only has an unambiguous successor for
      // the occurrence being edited. Its other notes stay in the notebook.
      const auto next = destination ? destination(day) : target.date;
      if(!next.isValid()) {
        continue;
      }
      const auto address = heap::notes::meetingNoteKey(target.id, {}, target.rrule.isEmpty() ? QDate() : next);
      if(address != key) {
        after.remove(key);
        additions.insert(address, it.value());
      }
    }
    if(additions.isEmpty()) {
      continue;
    }
    for(auto it = additions.constBegin(); it != additions.constEnd(); ++it) {
      if(!after.contains(it.key())) {
        after.insert(it.key(), it.value());
      }
    }
    if(!m_pendingMeetingLinks.contains(profile.id)) {
      m_pendingMeetingLinks[profile.id].first = before;
    }
    m_pendingMeetingLinks[profile.id].second = after;
    writeMeetingNotesMap(profile, after);
  }
}

QString AppController::meetingNoteIdFor(const QString& eventId, const QString& title, const QDate& date, const QString& sourceDay) const {
  const int row = m_events.indexOfId(eventId);
  if(row < 0) {
    return {};
  }
  const auto& owner = m_events.items().at(row).profileId;
  const int pIdx = profileIndexOf(owner.isEmpty() ? m_activeProfileId : owner);
  if(pIdx < 0) {
    return {};
  }
  const QJsonObject map = meetingNotesMap(m_profiles.at(pIdx));
  const auto occurrence = noteOccurrence(m_events.items(), row, date, sourceDay);
  if(occurrence.key.isEmpty()) {
    return {};
  }
  QString noteId = map.value(occurrence.key).toString();
  const auto& event = m_events.items().at(row);
  // Older versions used the viewer's date. A weekly meeting may have
  // shifted to the next day locally, but for a daily series that key
  // already belongs to another occurrence. Include deleted days too.
  const auto legacyDateIsSafe = [&]() {
    return event.rrule.isEmpty() || date == occurrence.sourceDay ||
           heap::cal::expand(heap::cal::parseRRule(event.rrule), event.date, date, date).isEmpty();
  };
  if(noteId.isEmpty()) {
    // Before resource-scoped CalDAV ids, links were sub:<source>:<uid>.
    // Use that exact mapping only when the UID belongs to one calendar.
    const auto sub = heap::cal::subscriptionOfEventId(eventId);
    const auto uid = event.invitation.value("uid").toString();
    const auto prefix = heap::cal::subscriptionPrefix(sub);
    if(!sub.isEmpty() && eventId.startsWith(prefix + "dav-") && !uid.isEmpty()) {
      int matches = 0;
      for(const auto& other : m_events.items()) {
        if(other.masterId.isEmpty() && other.id.startsWith(prefix) && other.invitation.value("uid").toString() == uid) {
          ++matches;
        }
      }
      if(matches == 1) {
        const auto day = occurrence.sourceDay.isValid() ? occurrence.sourceDay : date;
        noteId = map.value(heap::notes::meetingNoteKey(prefix + uid, title, day)).toString();
        if(noteId.isEmpty() && day != date && legacyDateIsSafe()) {
          noteId = map.value(heap::notes::meetingNoteKey(prefix + uid, title, date)).toString();
        }
      }
    }
  }
  const auto legacy = heap::notes::meetingNoteKey(eventId, title, date);
  if(noteId.isEmpty() && map.contains(legacy) && legacyDateIsSafe()) {
    noteId = map.value(legacy).toString();
  }
  if(noteId.isEmpty() && event.masterId.isEmpty() && event.rrule.isEmpty()) {
    // Older versions used the previous day of a moved one-off. A single
    // exact id is recoverable, a former series with many notes is not.
    const auto prefix = QStringLiteral("ev:") + event.id + QLatin1Char('@');
    for(auto it = map.constBegin(); it != map.constEnd(); ++it) {
      if(it.key().size() != prefix.size() + 10 || !it.key().startsWith(prefix) ||
         !QDate::fromString(it.key().mid(prefix.size()), Qt::ISODate).isValid()) {
        continue;
      }
      if(!noteId.isEmpty() && noteId != it.value().toString()) {
        return {};
      }
      noteId = it.value().toString();
    }
  }
  const auto& notes = owner.isEmpty() || owner == m_activeProfileId ? m_notes.items() : m_profiles.at(pIdx).notes;
  if(!noteId.isEmpty() && std::ranges::find(notes, noteId, &Note::id) != notes.cend()) {
    return noteId;
  }
  return {};
}

QVariantMap AppController::meetingForNote(const QString& noteId) const {
  const int profile = profileIndexOf(m_activeProfileId);
  if(profile < 0 || noteId.isEmpty() || m_notes.indexOfId(noteId) < 0) {
    return {};
  }
  const auto links = meetingNotesMap(m_profiles.at(profile));
  QString key;
  for(auto it = links.constBegin(); it != links.constEnd(); ++it) {
    if(it.value().toString() == noteId) {
      if(!key.isEmpty()) {
        return {};
      }
      key = it.key();
    }
  }
  // Do not infer the destination from the heading, a join URL or a legacy
  // title key. The date in a series key is the slot before any moves.
  const QString id = heap::notes::eventIdFromMeetingNoteKey(key);
  const int row = m_events.indexOfId(id);
  if(id.isEmpty() || row < 0) {
    return {};
  }
  const auto& event = m_events.items().at(row);
  if(!event.profileId.isEmpty() && event.profileId != m_activeProfileId) {
    return {};
  }
  const auto slot = key.mid(key.lastIndexOf(QLatin1Char('@')) + 1);
  const bool standalone = event.rrule.isEmpty() && event.masterId.isEmpty();
  if(standalone != (slot == QLatin1String("undated"))) {
    return {};
  }
  const auto day = standalone ? heap::cal::localized(event, QTimeZone::systemTimeZone()).date : QDate::fromString(slot, Qt::ISODate);
  auto target = resolveEventOccurrence(id, day);
  const auto owner = target.value("profileId").toString();
  if(!owner.isEmpty() && owner != m_activeProfileId) {
    return {};
  }
  return target;
}

QString AppController::openOrCreateMeetingNote(const QString& eventId, const QDate& occurrenceDate, const QString& sourceDay) {
  const int eRow = m_events.indexOfId(eventId);
  if(eRow < 0) {
    return {};
  }
  const QDate viewerDay = occurrenceDate.isValid() ? occurrenceDate : m_selectedDate;
  const auto occurrence = noteOccurrence(m_events.items(), eRow, viewerDay, sourceDay);
  if(occurrence.key.isEmpty()) {
    emit toast(tr_("event.noteOccurrence"), QStringLiteral("warning"));
    return {};
  }
  const auto owner = m_events.items().at(eRow).profileId;
  if(!owner.isEmpty() && owner != m_activeProfileId) {
    // Use the ordinary draft guards in Main before switching workspaces.
    emit meetingNoteProfileRequested(eventId, viewerDay, owner, occurrence.sourceDay.toString(Qt::ISODate));
    return {};
  }
  const CalEvent& ev = occurrence.event;
  const QString title = ev.title;
  const QDate day = ev.date;
  QString noteId = meetingNoteIdFor(eventId, title, viewerDay, sourceDay);
  if(noteId.isEmpty()) {
    const QString folder = heap::notes::meetingNoteFolder(m_language);
    const QString cleanTitle = title.trimmed().isEmpty()
                                   ? (m_language == QLatin1String("ru") ? QStringLiteral("Встреча") : QStringLiteral("Meeting"))
                                   : title.trimmed();
    const QString noteTitle = day.isValid() ? QStringLiteral("%1 — %2").arg(day.toString(Qt::ISODate), cleanTitle) : cleanTitle;
    noteId = newNote(noteTitle, folder);
    if(!noteId.isEmpty()) {
      const QString body =
          heap::notes::buildMeetingNoteBody(cleanTitle, day, ev.start, ev.end, ev.attendees, heap::cal::meetingLink(ev), m_language);
      setNoteBody(noteId, body);
      const int pIdx = profileIndexOf(m_activeProfileId);
      if(pIdx >= 0) {
        QJsonObject map = meetingNotesMap(m_profiles.at(pIdx));
        map.insert(occurrence.key, noteId);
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
  if(noteId == m_activeNoteId) {
    emit aboutToChangeActiveNote();
    syncActiveNoteBody();
  }
  const int row = m_notes.indexOfId(noteId);
  if(row < 0) {
    return 0;
  }
  const Note n = m_notes.items().at(row);
  auto items = heap::notes::extractActionItems(n.body);
  if(items.isEmpty()) {
    return 0;
  }

  const UndoScope scope(this, tr_("notes.actions.undo"));
  // The target stays unambiguous if two folders contain "Standup", or
  // someone renames this note after the extraction.
  const QString label =
      heap::notes::escapeLinkName(n.title).replace(QLatin1Char(']'), QChar(u'］')).replace(QLatin1Char('['), QChar(u'［'));
  const QString backlink = label.isEmpty() ? QStringLiteral("[[id:%1]]").arg(n.id) : QStringLiteral("[[id:%1|%2]]").arg(n.id, label);
  const QDateTime now = QDateTime::currentDateTime();
  int created = 0;
  for(auto& item : items) {
    // Preserve the literal title in imported instructions. A '+name' there
    // must not redirect a task to another profile or turn into a date.
    const bool literal = !n.vaultPath.isEmpty() || profileSigilIn(item.text).index >= 0;
    QVariantMap draft = literal ? newTaskDraft(QString()) : quickTaskDraft(item.text, now);
    if(literal || draft.value("title").toString().trimmed().isEmpty()) {
      draft["title"] = item.text;
    }
    const QString existingDesc = draft.value("desc").toString().trimmed();
    draft["desc"] = existingDesc.isEmpty() ? backlink : (existingDesc + QStringLiteral("\n\n") + backlink);
    if(saveTask(draft)) {
      item.taskId = draft.value("id").toString();
      ++created;
    }
  }
  if(created > 0) {
    const QScopedValueRollback<bool> appUndo(m_noteAppHistory, true);
    setNoteBody(noteId, heap::notes::linkActionItems(n.body, items));
  }
  return created;
}
