#pragma once

#include "cal/MeetingLinks.h"
#include "cal/Occurrences.h"

#include <algorithm>

namespace heap::recap {

// Reports have a narrower scope than the personal calendar. A shared
// subscription or a meeting with no owner requires separate opt-in.
struct ReportSlot {
  CalEvent event;
  QDate occurrence;
  QDateTime start;
  QDateTime end;
};

inline QVector<ReportSlot> reportCalendar(const QVector<CalEvent>& stored,
                                          const QDate& from,
                                          const QDate& to,
                                          const QString& owner,
                                          bool includeUnassigned = false,
                                          bool allProfiles = false) {
  QVector<ReportSlot> out;
  if(!from.isValid() || !to.isValid() || to < from || (!allProfiles && owner.isEmpty())) {
    return out;
  }
  QVector<CalEvent> scoped;
  for(const auto& event : stored) {
    if(allProfiles || (event.profileId.isEmpty() ? includeUnassigned : event.profileId == owner)) {
      scoped.append(event);
    }
  }
  if(scoped.isEmpty()) {
    return out;
  }
  const auto zone = QTimeZone::systemTimeZone();
  const auto begin = from.startOfDay(zone);
  const auto until = to.addDays(1).startOfDay(zone);
  // Calendar expansion serves a bounded viewport. A long report consumes
  // adjacent slices. A cross-boundary appointment belongs to its first slice.
  for(QDate day = from; day.isValid() && day <= to; day = day.addDays(heap::cal::kMaxExpandDays + 1)) {
    const auto last = qMin(to, day.addDays(heap::cal::kMaxExpandDays));
    for(const auto& item : heap::cal::expandEvents(scoped, day, last, nullptr, zone)) {
      const auto& event = item.event;
      if((day != from && event.date < day) || event.allDay || event.response == QLatin1String("declined") ||
         event.transparency.compare(QLatin1String("TRANSPARENT"), Qt::CaseInsensitive) == 0) {
        continue;
      }
      const auto endDay = event.endDate.isValid() ? event.endDate : event.date;
      const auto start = qMax(begin, heap::cal::wallInstant(event.date, event.start, zone));
      const auto end = qMin(until, heap::cal::wallInstant(endDay, event.end, zone));
      if(start < end) {
        out.append({event, item.occurrenceDate, start, end});
      }
    }
  }
  std::stable_sort(out.begin(), out.end(), [](const auto& a, const auto& b) {
    return a.start < b.start;
  });
  return out;
}
}  // namespace heap::recap
