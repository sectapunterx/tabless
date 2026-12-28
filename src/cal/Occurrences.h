#pragma once

#include "EventSpan.h"
#include "EventZone.h"
#include "Models.h"
#include "RRule.h"

#include <QDate>
#include <QHash>
#include <QSet>
#include <QVector>

// Turning stored events into the ones a calendar actually shows.
//
// A repeating meeting is stored once. The event that carries `rrule` is the
// master; the dates it lands on are computed, never written, because writing
// them would mean a row per standup per working day forever and a merge
// conflict for every one of them.
//
// Two things bend a series after the fact, and both are stored on the side
// rather than by materialising it:
//
//   * `exdates` on the master — occurrences the user deleted one at a time.
//   * an override: a whole event carrying `masterId` and `originalDate`, which
//     stands in for the occurrence on that date. "Move just this week's 1:1 to
//     Thursday" writes one of these.
//
// expandEvents() applies both and hands back plain CalEvents with real dates,
// so everything downstream — the views, the overlap layout, the reminders —
// keeps working on the shape it already understands.
namespace heap::cal {

// An expanded occurrence. It is a CalEvent so that callers need no new shape,
// plus the two facts that only make sense after expansion.
struct Occurrence {
  CalEvent event;
  // The date this instance falls on. For a master's occurrence it is the
  // computed date; for an override it is the date it replaces, which is not
  // necessarily the date it now sits on.
  QDate occurrenceDate;
  // True when this came out of a rule rather than being stored as itself.
  bool generated = false;
  // An event kept in another zone (A6-4): the zone and the start on its own
  // clock there, so a view can say "19:00 New York" beside the local hour.
  // Empty for a floating event.
  QString srcTz;
  double srcStart = 0;
  // The zone the event is kept in, said even when it is the viewer's own:
  // an edit handed back must keep it (A6-7). Empty for a floating event.
  QString zone;
};

// An occurrence with where it came from: `src` is the event before it was
// put on the viewer's clock.
inline Occurrence occurrenceOf(const CalEvent& src, const CalEvent& shown, const QDate& day, bool generated, const QTimeZone& display) {
  Occurrence o{shown, day, generated};
  const QTimeZone zone = zoneOf(src);
  if(!src.allDay && zone.isValid()) {
    o.zone = src.tz;
  }
  if(!src.allDay && shown.tz.isEmpty() && zone.isValid() && zone.id() != display.id()) {
    o.srcTz = src.tz;
    o.srcStart = src.start;
  }
  return o;
}

// A range wider than this is a caller's bug — a month view asks for six weeks.
// Expanding a daily rule over a decade would build 3650 delegates.
inline constexpr int kMaxExpandDays = 750;

namespace detail {

inline QString overrideKey(const QString& masterId, const QDate& date) {
  return masterId + QLatin1Char('|') + date.toString(Qt::ISODate);
}

}  // namespace detail

// Every occurrence that touches [from, to], from the stored events.
//
// Ordinary events pass through when their span overlaps the range. A master is
// expanded over it; each occurrence is dropped if the date is in `exdates`,
// replaced if an override claims it, and otherwise dated forward — keeping the
// master's length, so a two-day event repeats as a two-day event.
//
// A master that names a time zone is expanded in that zone's dates and each
// occurrence converted to `display` on its own day, so a New York meeting
// follows New York's DST and a Tuesday-evening one lands on the viewer's
// Wednesday when that is when it is. Exdates and overrides are keyed by the
// source-zone date, which is also what `occurrenceDate` reports.
//
// An override is shown on the date it now sits on, whatever the date it
// replaced: a Friday meeting moved to next Monday is on Monday's page although
// that Friday is not. It is never emitted on its own authority, though: its
// master must still produce the date it replaces (not deleted, not past the
// end), or it would appear as a ghost the user cannot explain.
//
// A range longer than kMaxExpandDays is cut short. `coveredUntil`, when given,
// receives the last day actually expanded, so a caller can tell a quiet stretch
// from one that was never looked at.
inline QVector<Occurrence> expandEvents(const QVector<CalEvent>& stored,
                                        const QDate& from,
                                        const QDate& to,
                                        QDate* coveredUntil = nullptr,
                                        const QTimeZone& display = QTimeZone::systemTimeZone()) {
  QVector<Occurrence> out;
  if(!from.isValid() || !to.isValid() || to < from) {
    if(coveredUntil != nullptr) {
      *coveredUntil = QDate();
    }
    return out;
  }
  const QDate last = from.daysTo(to) > kMaxExpandDays ? from.addDays(kMaxExpandDays) : to;
  if(coveredUntil != nullptr) {
    *coveredUntil = last;
  }

  // Overrides, by the occurrence they replace.
  QHash<QString, const CalEvent*> overrides;
  for(const CalEvent& e : stored) {
    if(!e.masterId.isEmpty() && e.originalDate.isValid()) {
      overrides.insert(detail::overrideKey(e.masterId, e.originalDate), &e);
    }
  }

  const auto overlaps = [&](const CalEvent& e, const QDate& startDate) {
    const QDate endDate = (e.endDate.isValid() && e.endDate > startDate) ? e.endDate : startDate;
    return startDate <= last && endDate >= from;
  };
  // Whether a date the rule produced is still one of the series': not deleted
  // and not past an exact UNTIL instant.
  const auto live = [&](const CalEvent& e, const RRule& rule, const QTimeZone& zone, const QDate& day) {
    if(e.exdates.contains(day)) {
      return false;
    }
    // An exact UNTIL instant ends the series at the occurrence that starts
    // after it, not at the end of that UTC day.
    if(rule.untilAt.isValid() && !e.allDay) {
      return wallInstant(day, e.start, zone.isValid() ? zone : display) <= rule.untilAt;
    }
    return !rule.untilAt.isValid() || day <= rule.untilAt.date();
  };
  // Overrides already met while expanding their master's window.
  QSet<const CalEvent*> handled;

  for(const CalEvent& e : stored) {
    // An override is emitted through its master, so that an occurrence the
    // master no longer has cannot resurrect it.
    if(!e.masterId.isEmpty() || e.invitation.value("cancelled").toBool()) {
      continue;
    }

    const QTimeZone zone = zoneOf(e);
    const RRule rule = parseRRule(e.rrule);
    if(!rule.isValid()) {
      if(!e.date.isValid()) {
        continue;
      }
      const CalEvent shown = zone.isValid() ? localized(e, display) : e;
      if(overlaps(shown, shown.date)) {
        out.append(occurrenceOf(e, shown, shown.date, false, display));
      }
      continue;
    }
    if(!e.date.isValid()) {
      continue;
    }

    // How long one occurrence runs, so a multi-day event repeats as one.
    const qint64 lengthDays = (e.endDate.isValid() && e.endDate > e.date) ? e.date.daysTo(e.endDate) : 0;

    // Widened at the front by the event's own length: an occurrence that
    // started before the range can still reach into it. Across the date
    // line, 00:30 in UTC+14 is 23:30 two calendar days earlier in UTC-11.
    const int slack = zone.isValid() && !e.allDay ? 2 : 0;
    const QDate searchFrom = from.addDays(-lengthDays - slack);
    const QDate searchTo = last.addDays(slack);
    for(const QDate& day : expand(rule, e.date, searchFrom, searchTo)) {
      if(!live(e, rule, zone, day)) {
        continue;
      }
      const auto it = overrides.constFind(detail::overrideKey(e.id, day));
      if(it != overrides.constEnd()) {
        const CalEvent& ov = *it.value();
        handled.insert(&ov);
        const CalEvent shownOv = zoneOf(ov).isValid() ? localized(ov, display) : ov;
        if(shownOv.date.isValid() && overlaps(shownOv, shownOv.date)) {
          out.append(occurrenceOf(ov, shownOv, day, false, display));
        }
        continue;
      }
      CalEvent inst = e;
      inst.date = day;
      inst.endDate = lengthDays > 0 ? day.addDays(lengthDays) : QDate();
      // The instance is not the master: it carries no rule of its own, and it
      // points back at what it came from, so an editor can ask "this one, or
      // all of them?" and a click can find the series again.
      inst.rrule.clear();
      inst.exdates.clear();
      inst.masterId = e.id;
      inst.originalDate = day;
      const CalEvent source = inst;
      if(zone.isValid()) {
        inst = localized(inst, display);
      }
      if(overlaps(inst, inst.date)) {
        out.append(occurrenceOf(source, inst, day, true, display));
      }
    }
  }

  // Overrides moved into the range from a date outside the window expanded
  // above. Each is checked against its master for that one date.
  QHash<QString, const CalEvent*> masters;
  for(const CalEvent* ov : std::as_const(overrides)) {
    if(handled.contains(ov)) {
      continue;
    }
    const CalEvent shownOv = zoneOf(*ov).isValid() ? localized(*ov, display) : *ov;
    if(!shownOv.date.isValid() || !overlaps(shownOv, shownOv.date)) {
      continue;
    }
    if(masters.isEmpty()) {
      for(const CalEvent& e : stored) {
        if(e.masterId.isEmpty() && !e.rrule.isEmpty() && !e.invitation.value("cancelled").toBool()) {
          masters.insert(e.id, &e);
        }
      }
    }
    const CalEvent* master = masters.value(ov->masterId, nullptr);
    if(master == nullptr || !master->date.isValid()) {
      continue;
    }
    const RRule rule = parseRRule(master->rrule);
    const QDate day = ov->originalDate;
    if(!rule.isValid() || !expand(rule, master->date, day, day).contains(day) || !live(*master, rule, zoneOf(*master), day)) {
      continue;
    }
    out.append(occurrenceOf(*ov, shownOv, day, false, display));
  }
  return out;
}

// The stored events an expansion is built from, as plain CalEvents. The views
// want this shape; the two extra facts ride along on the events themselves
// (`masterId` and `originalDate` are set on every generated instance).
inline QVector<CalEvent> expandedEvents(const QVector<CalEvent>& stored,
                                        const QDate& from,
                                        const QDate& to,
                                        const QTimeZone& display = QTimeZone::systemTimeZone()) {
  QVector<CalEvent> out;
  for(const Occurrence& o : expandEvents(stored, from, to, nullptr, display)) {
    out.append(o.event);
  }
  return out;
}

}  // namespace heap::cal
