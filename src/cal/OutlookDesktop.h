#pragma once

#include "Models.h"

#include "cal/EventSpan.h"
#include "cal/IcsSubscription.h"
#include "cal/MeetingLinks.h"
#include "integrations/LiveSync.h"

#include <QDateTime>
#include <QRegularExpression>
#include <QSet>
#include <QString>
#include <QVariantMap>
#include <QVector>

// Read-only by default. Write targets live in memory only, and the COM
// worker rechecks folder, item, occurrence and version before one action.
namespace heap::cal {

// One appointment occurrence, as Outlook reports it. Times are local.
struct OutlookItem {
  // Stable across fetches: the appointment's global id plus the occurrence's
  // start, since every occurrence of a series shares the global id.
  QString key;
  QString subject;
  QDateTime start;
  QDateTime end;
  bool allDay = false;
  QString location;
  QString body;
  // AppointmentItem.ResponseStatus (OlResponseStatus): 0 none, 1 organized,
  // 2 tentative, 3 accepted, 4 declined, 5 not responded.
  int responseStatus = 0;
  QString organizer;
  QString attendees;
  // Never serialized with the event. Invalidated at the next read.
  QVariantMap target;
  // AppointmentItem.BusyStatus describes availability independently of RSVP.
  int busyStatus = -1;
};

// OlResponseStatus as CalEvent::response.
inline QString outlookResponse(int status) {
  switch(status) {
    case 1:
    case 3:
      return QStringLiteral("accepted");
    case 2:
      return QStringLiteral("tentative");
    case 4:
      return QStringLiteral("declined");
    case 5:
      return QStringLiteral("needsAction");
    default:
      return {};
  }
}

inline int outlookResponseCode(const QString& action) {
  if(action == "accepted") {
    return 3;
  }
  if(action == "declined") {
    return 4;
  }
  if(action == "tentative") {
    return 2;
  }
  return 0;
}

inline bool outlookCanChangeAlarm(const QVariantMap& target) {
  const int current = target.value("outlookReminder", CalEvent::kReminderDefault).toInt();
  return (current == CalEvent::kReminderOff || current >= 0) && !target.value("allDay").toBool() && target.value("response").toInt() != 4;
}

inline bool validOutlookAlarm(const QVariantMap& target, int minutes) {
  return outlookCanChangeAlarm(target) && (minutes == CalEvent::kReminderOff || (minutes >= 0 && minutes <= 1440)) &&
         target.value("outlookReminder").toInt() != minutes;
}

inline QStringList outlookAllowedActions(const QVariantMap& target) {
  for(const char* field : {"store", "folder", "entry", "global", "account"}) {
    if(target.value(field).toString().isEmpty()) {
      return {};
    }
  }
  if(!target.value("modified").toDateTime().isValid() || !target.value("start").toDateTime().isValid() ||
     target.value("end").toDateTime() <= target.value("start").toDateTime() ||
     !QSet<int>{0, 2, 3}.contains(target.value("recurrence", -1).toInt())) {
    return {};
  }
  const int status = target.value("status", -1).toInt();
  const int response = target.value("response", -1).toInt();
  if(status == 3 && response >= 2 && response <= 5 && !target.value("organizer").toString().isEmpty()) {
    QStringList options{"accepted", "tentative", "declined"};
    options.removeAll(outlookResponse(response));
    if(outlookCanChangeAlarm(target)) {
      options.append("alarm");
    }
    return options;
  }
  if((status == 0 && response == 0) || (status == 1 && response == 1)) {
    QStringList options{"cancel"};
    if(!target.value("allDay").toBool()) {
      options.prepend("move");
    }
    if(outlookCanChangeAlarm(target)) {
      options.append("alarm");
    }
    return options;
  }
  return {};
}

struct OutlookChange {
  QVariantMap target;
  QString action;
  QDateTime start;
  int alarm = CalEvent::kReminderDefault;
};

struct OutlookRead {
  bool ok = false;
  QVector<OutlookItem> items;
  // Why it failed, for the subscription's status line.
  QString error;
};

// True when a desktop Outlook that answers COM is installed (Windows only).
bool outlookDesktopAvailable();

// The default calendar's occurrences overlapping [from, to), recurring series
// expanded. Blocking — Outlook can take seconds — so call it off the GUI
// thread. Starts Outlook in the background if it is not running.
OutlookRead readOutlookCalendar(const QDateTime& from, const QDateTime& to, const OutlookChange& change = {});

// ── Refresh cadence and live updates (dogfood 2026-10-19, items 13–14) ──
//
// A calendar by link is someone else's server, so it is asked at most every
// five minutes. The Outlook on this computer is a local read and can be
// asked every minute.
inline constexpr int kSubscriptionMinutesDefault = 15;
inline constexpr int kSubscriptionMinutesMax = 24 * 60;
inline constexpr int kLinkMinutesMin = 5;
inline constexpr int kDesktopMinutesMin = 1;
// While Outlook tells heap about every change, the timer is only a safety
// net (ItemAdd, for one, is skipped when Outlook adds many items at once).
inline constexpr int kDesktopLiveSafetyMinutes = 30;
// Outlook announces an edit as a burst — a change per property, an add and a
// change for one new meeting — so heap waits for it to go quiet, but no
// longer than the cap while it keeps going.
inline constexpr int kDesktopQuietMs = 3000;
inline constexpr int kDesktopMaxWaitMs = 15000;

// The cadence a subscription is kept at: the default for none given, then
// within its kind's bounds.
inline int subscriptionMinutes(bool desktop, int minutes) {
  const int wanted = minutes > 0 ? minutes : kSubscriptionMinutesDefault;
  return qBound(desktop ? kDesktopMinutesMin : kLinkMinutesMin, wanted, kSubscriptionMinutesMax);
}

// The cadence the timer actually uses: while Outlook's own events are
// coming, the user's choice stands only if it is longer than the safety net.
inline int effectiveSubscriptionMinutes(bool desktop, int minutes, bool live) {
  const int m = subscriptionMinutes(desktop, minutes);
  return desktop && live ? qMax(m, kDesktopLiveSafetyMinutes) : m;
}

// How long to wait before re-reading, after a change at `now` in a burst
// that began at `firstChange`.
inline int desktopDebounceMs(const QDateTime& firstChange, const QDateTime& now) {
  if(!firstChange.isValid() || firstChange > now) {
    return kDesktopQuietMs;
  }
  const qint64 left = kDesktopMaxWaitMs - firstChange.msecsTo(now);
  return static_cast<int>(heap::integrations::live::boundTo64(0, qMin<qint64>(kDesktopQuietMs, left), kDesktopQuietMs));
}

inline double hourOf(const QDateTime& dt) {
  return dt.time().hour() + (dt.time().minute() / 60.0);
}

// Outlook's occurrences as subscription `subId`'s events. Each is a plain
// event (the series is already expanded), typed as a meeting, with the join
// link pulled out. An all-day appointment ends at the next midnight, which
// heap counts as the day before.
inline QVector<CalEvent> outlookEvents(const QVector<OutlookItem>& items, const QString& subId) {
  const QString prefix = subscriptionPrefix(subId);
  QVector<CalEvent> out;
  out.reserve(items.size());
  for(const OutlookItem& it : items) {
    if(it.key.isEmpty() || !it.start.isValid() || !it.end.isValid()) {
      continue;
    }
    CalEvent e;
    e.id = prefix + it.key;
    e.title = it.subject.trimmed();
    e.type = QStringLiteral("sync");
    e.location = it.location.trimmed();
    e.notes = it.body.trimmed().left(4000);
    e.url = firstMeetingUrl(it.location, it.body);
    e.response = outlookResponse(it.responseStatus);
    // OlBusyStatus. Outlook's merged availability view treats working
    // elsewhere as available. Tentative holds the slot in the day plan.
    switch(it.busyStatus) {
      case 0:  // olFree
      case 4:  // olWorkingElsewhere
        e.transparency = QStringLiteral("TRANSPARENT");
        break;
      case 1:  // olTentative
      case 2:  // olBusy
      case 3:  // olOutOfOffice
        e.transparency = QStringLiteral("OPAQUE");
        break;
      default:
        break;  // A missing or unfamiliar value keeps the calendar defaults.
    }
    e.attendees = it.attendees;
    if(!it.organizer.isEmpty()) {
      e.invitation["organizer"] = QStringLiteral("ORGANIZER:") + it.organizer;
    }
    QDate endDate = it.end.date();
    double end = hourOf(it.end);
    if(it.allDay && endDate > it.start.date() && it.end.time() == QTime(0, 0)) {
      endDate = endDate.addDays(-1);
    } else if(!it.allDay && endDate > it.start.date() && it.end.time() == QTime(0, 0)) {
      end = 24.0;  // "until midnight" is the end of the start's day
      endDate = endDate.addDays(-1);
    }
    const Span span = normalizeSpan(it.start.date(), endDate, hourOf(it.start), end, it.allDay, 5.0 / 60.0);
    e.date = span.date;
    e.endDate = span.endDate == span.date ? QDate() : span.endDate;
    e.start = span.start;
    e.end = span.end;
    e.allDay = span.allDay;
    out.append(e);
  }
  return out;
}

}  // namespace heap::cal
