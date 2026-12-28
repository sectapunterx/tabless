#include "board/ColumnCategory.h"
#include "cal/MeetingLinks.h"
#include "devtools/CycleTime.h"
#include "integrations/TrackerEstimate.h"
#include "local/Effective.h"
#include "platform/DeepLink.h"
#include "recap/PeriodRetro.h"
#include "recap/ReportCalendar.h"

#include <QHash>
#include <QSet>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <limits>

namespace heap::recap {

namespace {

QString displayKeyOf(const Task& t) {
  if(!t.externalProvider.isEmpty()) {
    const QString project = t.externalMeta.project.trimmed();
    if(t.externalProvider == QLatin1String("jira") && !t.externalId.isEmpty()) {
      return t.externalId;
    }
    if(!project.isEmpty() && !t.externalId.isEmpty()) {
      return QStringLiteral("%1#%2").arg(project, t.externalId);
    }
    if(!t.externalId.isEmpty()) {
      return QStringLiteral("#%1").arg(t.externalId);
    }
  }
  return t.id;
}

QSet<QString> cycleStartColumns(const QVariantList& statuses) {
  QSet<QString> out;
  for(const QVariant& v : statuses) {
    const auto m = v.toMap();
    const auto id = m.value(QStringLiteral("id")).toString();
    const auto raw = m.value(QStringLiteral("category")).toString();
    const auto category = heap::board::isColumnCategory(raw) ? raw : heap::board::defaultCategoryFor(id);
    if(m.value(QStringLiteral("doing")).toBool() || raw == QLatin1String("doing") || category == QLatin1String("prog") ||
       category == QLatin1String("review") || category == QLatin1String("half")) {
      out.insert(id);
    }
  }
  if(out.isEmpty()) {
    out.insert(QStringLiteral("prog"));
  }
  return out;
}

QVector<RetroCount> sortedTop(const QHash<QString, int>& counts, int limit) {
  QVector<RetroCount> out;
  out.reserve(counts.size());
  for(auto it = counts.constBegin(); it != counts.constEnd(); ++it) {
    out.append({.key = it.key(), .count = it.value()});
  }
  std::sort(out.begin(), out.end(), [](const RetroCount& a, const RetroCount& b) {
    return a.count != b.count ? a.count > b.count : a.key < b.key;
  });
  if(limit > 0 && out.size() > limit) {
    out.resize(limit);
  }
  return out;
}

int computeDeepWindowMinutes(QVector<QPair<double, double>> busy, double kStart, double kEnd) {
  if(busy.isEmpty()) {
    return static_cast<int>((kEnd - kStart) * 60.0);
  }
  std::sort(busy.begin(), busy.end());
  double cursor = kStart;
  double best = 0.0;
  for(const auto& slot : busy) {
    const double s = std::clamp(slot.first, kStart, kEnd);
    const double e = std::clamp(slot.second, kStart, kEnd);
    if(s > cursor) {
      best = std::max(best, s - cursor);
    }
    cursor = std::max(cursor, e);
  }
  if(kEnd > cursor) {
    best = std::max(best, kEnd - cursor);
  }
  return static_cast<int>(std::round(best * 60.0));
}

QString fmtHours(qint64 seconds, bool ru) {
  const auto minutes = seconds / 60;
  if(minutes == 0 && seconds > 0) {
    return ru ? QStringLiteral("<1 мин") : QStringLiteral("<1 min");
  }
  if(minutes < 60) {
    return (ru ? QStringLiteral("%1 мин") : QStringLiteral("%1 min")).arg(minutes);
  }
  const auto hours = (ru ? QStringLiteral("%1 ч") : QStringLiteral("%1 h")).arg(minutes / 60);
  return minutes % 60 ? hours + (ru ? QStringLiteral(" %1 мин") : QStringLiteral(" %1 min")).arg(minutes % 60) : hours;
}

// Keep pasted titles from creating links or additional report rows.
QString plain(QString text) {
  text = text.simplified();
  text.replace(QLatin1Char('\\'), QStringLiteral("\\\\"));
  for(const QChar ch : QStringLiteral("[]*_<>\x60")) {
    text.replace(ch, QString(QLatin1Char('\\')) + ch);
  }
  return text;
}

QString resultLink(const QString& source) {
  const auto link = heap::cal::webMeetingUrl(source);
  if(link.isEmpty()) {
    return {};
  }
  const QUrl url(link);
  return QString::fromUtf8(url.toEncoded(QUrl::RemoveQuery | QUrl::RemoveFragment))
      .replace(QLatin1Char('('), QStringLiteral("%28"))
      .replace(QLatin1Char(')'), QStringLiteral("%29"));
}

// "All" follows the data of the selected profiles. Never let a private
// appointment change the bounds (or reveal its date) in a team report.
QDate earliestRecord(const RetroInput& input, const QDate& last) {
  QDate first = last;
  auto see = [&first](const QDate& day) {
    if(day.isValid() && day.year() >= 1 && day < first) {
      first = day;
    }
  };
  for(const auto& p : input.profiles) {
    if(!input.allProfiles && p.id != input.activeProfileId) {
      continue;
    }
    for(const auto& t : p.tasks) {
      see(t.externalMeta.createdAt.toLocalTime().date());
      see(t.statusChangedAt.toLocalTime().date());
      see(t.timerStartedAt.toLocalTime().date());
      if(t.scheduledHasTime) {
        see(t.scheduledAt.toLocalTime().date());
      }
      for(const auto& session : t.local.sessions) {
        see(session.start.toLocalTime().date());
      }
      for(const auto& entry : input.history.events(p.id, t.id)) {
        see(entry.at.toLocalTime().date());
      }
    }
  }
  for(const auto& event : input.events) {
    if(!input.allProfiles && (event.profileId.isEmpty() || event.profileId != input.activeProfileId)) {
      continue;
    }
    if(event.allDay || event.response == QLatin1String("declined") ||
       event.transparency.compare(QLatin1String("TRANSPARENT"), Qt::CaseInsensitive) == 0) {
      continue;
    }
    const auto zone = QTimeZone(event.tz.toUtf8());
    see(heap::cal::wallInstant(event.date, event.start, zone.isValid() ? zone : QTimeZone::systemTimeZone()).toLocalTime().date());
  }
  return first;
}

QVariantMap taskItemToMap(const RetroTaskItem& t) {
  return {
      {QStringLiteral("id"), t.id},
      {QStringLiteral("key"), t.key},
      {QStringLiteral("title"), t.title},
      {QStringLiteral("priority"), t.priority},
      {QStringLiteral("issueType"), t.issueType},
      {QStringLiteral("externalUrl"), t.externalUrl},
      {QStringLiteral("profileId"), t.profileId},
      {QStringLiteral("profileName"), t.profileName},
      {QStringLiteral("closedDate"), t.closedDate.isValid() ? t.closedDate.toString(Qt::ISODate) : QString()},
      {QStringLiteral("trackedSeconds"), t.trackedSeconds},
      {QStringLiteral("estimateMinutes"), t.estimateMinutes},
      {QStringLiteral("cycleSeconds"), t.cycleSeconds},
      {QStringLiteral("cycleLabel"), t.cycleLabel},
  };
}

}  // namespace

RetroReport buildRetro(const RetroInput& input) {
  RetroReport rep;
  rep.preset = input.preset;
  rep.allProfiles = input.allProfiles;
  rep.ru = input.ru;
  rep.fromDate = input.fromDate;
  rep.toDate = input.toDate;
  if(rep.preset == QLatin1String("all") && !rep.fromDate.isValid() && rep.toDate.isValid()) {
    rep.fromDate = earliestRecord(input, rep.toDate);
  }
  if(!rep.fromDate.isValid() || !rep.toDate.isValid() || rep.fromDate > rep.toDate) {
    rep.toDate = QDate::currentDate();
    rep.fromDate = rep.toDate.addDays(-364);
  }

  for(const QString& p : {QStringLiteral("P0"), QStringLiteral("P1"), QStringLiteral("P2"), QStringLiteral("P3")}) {
    rep.byPriority.insert(p, 0);
  }

  QHash<QString, int> typeCounts;
  QHash<QString, int> labelCounts;
  QHash<QString, int> profileCounts;
  QHash<QString, int> peopleCounts;
  QHash<QDate, int> closedByDay;
  QHash<QDate, qint64> trackedSecsByDay;
  QHash<QDate, QVector<QPair<double, double>>> busyByDay;
  int weekdayCount[8] = {};

  struct LabelEstAcc {
    int count = 0;
    double estSecs = 0.0;
    double actSecs = 0.0;
  };

  QHash<QString, LabelEstAcc> estByLabel;
  double totalEstSecs = 0.0;
  double totalActForEstSecs = 0.0;
  QVector<int> cycleSamples;

  const auto from = rep.fromDate.startOfDay();
  const auto until = rep.toDate.addDays(1).startOfDay();
  const auto now = input.now.isValid() ? input.now.toLocalTime() : QDateTime::currentDateTime();
  QHash<QString, QString> names;
  QHash<QString, int> nameCount;
  for(const auto& p : input.profiles) {
    ++nameCount[p.name];
  }
  for(const auto& p : input.profiles) {
    auto name = p.name.isEmpty() ? p.id : p.name;
    if(!p.name.isEmpty() && nameCount.value(p.name) > 1) {
      name += QStringLiteral(" · ") + p.id;
    }
    names.insert(p.id, name);
  }
  if(input.allProfiles) {
    rep.scope = rep.ru ? QStringLiteral("Все профили и общие календари") : QStringLiteral("All profiles and shared calendars");
  } else {
    rep.scope = names.value(input.activeProfileId, input.activeProfileId);
  }
  QHash<QPair<QDate, int>, QSet<QPair<QString, QString>>> linked;
  QSet<QDate> recorded;
  // Split sessions at local midnights. The elapsed seconds may differ from
  // wall clock subtraction across a DST transition.
  auto account = [&](QDateTime start,
                     QDateTime end,
                     const QString& kind,
                     const QString& id,
                     const QString& owner,
                     const QString& title,
                     const QDate& occurrence = {},
                     bool running = false) -> qint64 {
    if(!start.isValid() || !end.isValid() || end <= start || end <= from || start >= until) {
      return 0;
    }
    start = qMax(from, start.toLocalTime());
    end = qMin(until, end.toLocalTime());
    qint64 total = 0;
    while(start < end) {
      const auto day = start.date();
      auto stop = qMin(end, day.addDays(1).startOfDay());
      if(!stop.isValid() || stop <= start) {
        break;
      }
      const auto seconds = start.secsTo(stop);
      if(seconds > 0) {
        total += seconds;
        recorded.insert(day);
        if(kind == QLatin1String("timer")) {
          trackedSecsByDay[day] += seconds;
          rep.focusSeconds += seconds;
        } else if(kind == QLatin1String("meeting")) {
          busyByDay[day].append({start.time().msecsSinceStartOfDay() / 3600000.0,
                                 stop.date() == day ? stop.time().msecsSinceStartOfDay() / 3600000.0 : 24.0});
          rep.meetingSeconds += seconds;
        } else {
          rep.plannedSeconds += seconds;
        }
        rep.details.append(QVariantMap{{QStringLiteral("kind"), kind},
                                       {QStringLiteral("profileId"), owner},
                                       {QStringLiteral("profileName"), names.value(owner, owner)},
                                       {QStringLiteral("id"), id},
                                       {QStringLiteral("title"), title},
                                       {QStringLiteral("start"), start},
                                       {QStringLiteral("end"), stop},
                                       {QStringLiteral("date"), day.toString(Qt::ISODate)},
                                       {QStringLiteral("occurrence"), occurrence},
                                       {QStringLiteral("seconds"), seconds},
                                       {QStringLiteral("running"), running}});
      }
      start = stop;
    }
    return total;
  };

  for(const auto& slot : reportCalendar(input.events, rep.fromDate, rep.toDate, input.activeProfileId, false, input.allProfiles)) {
    const auto& ev = slot.event;
    const bool meeting = heap::cal::isMeeting(ev);
    account(slot.start,
            slot.end,
            meeting ? QStringLiteral("meeting") : QStringLiteral("focus"),
            ev.id,
            ev.profileId,
            ev.title,
            slot.occurrence);
    if(heap::cal::representsTaskSlot(ev)) {
      linked[{ev.date, qRound(ev.start * 60)}].insert({ev.profileId, ev.taskId});
    }
    if(meeting) {
      ++rep.meetingCount;
      for(const auto& raw : ev.attendees.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        const auto person = raw.trimmed();
        if(!person.isEmpty()) {
          ++peopleCounts[person];
        }
      }
    }
  }

  for(const Profile& prof : input.profiles) {
    if(!input.allProfiles && prof.id != input.activeProfileId) {
      continue;
    }
    const QSet<QString> doneIds = heap::board::doneColumnIds(prof.statuses);
    const QSet<QString> doingIds = cycleStartColumns(prof.statuses);

    for(const Task& t : prof.tasks) {
      const auto events = input.history.events(prof.id, t.id);

      // Created in range
      QDateTime createdAt = t.externalMeta.createdAt;
      if(!createdAt.isValid()) {
        for(const auto& e : events) {
          if(e.kind == QLatin1String("created") && e.at.isValid()) {
            createdAt = e.at;
            break;
          }
        }
      }
      if(createdAt.isValid()) {
        const QDate cd = createdAt.toLocalTime().date();
        if(cd >= rep.fromDate && cd <= rep.toDate) {
          ++rep.createdCount;
        }
      }

      qint64 tracked = 0;
      qint64 datedLifetime = 0;
      qint64 undated = 0;
      for(const auto& session : t.local.sessions) {
        if(!session.start.isValid()) {
          undated += qMax(0, session.seconds);
          continue;
        }
        if(!session.end.isValid() || session.end <= session.start) {
          continue;
        }
        datedLifetime += session.start.secsTo(session.end);
        tracked += account(session.start, session.end, QStringLiteral("timer"), t.id, prof.id, t.title);
      }
      rep.undatedSeconds += qMax(undated, static_cast<qint64>(t.trackedSeconds) - datedLifetime);
      if(t.timerStartedAt.isValid()) {
        tracked += account(t.timerStartedAt, now, QStringLiteral("timer"), t.id, prof.id, t.title, {}, true);
      }
      // A linked calendar block already accounts for this scheduled task.
      const auto at = t.scheduledAt.toLocalTime();
      if(t.scheduledHasTime && at.isValid() &&
         !linked.value({at.date(), at.time().msecsSinceStartOfDay() / 60000}).contains({prof.id, t.id})) {
        const int minutes = heap::integrations::planMinutes(t);
        account(at, at.addSecs(60LL * (minutes > 0 ? minutes : input.blockMinutes)), QStringLiteral("scheduled"), t.id, prof.id, t.title);
      }
      if(!doneIds.contains(t.status)) {
        continue;
      }
      const QDate closedDate = t.statusChangedAt.isValid() ? t.statusChangedAt.toLocalTime().date() : QDate();
      if(!closedDate.isValid() || closedDate < rep.fromDate || closedDate > rep.toDate) {
        continue;
      }

      const int cyc = heap::devtools::cycleTimeSeconds(t, events, doingIds, doneIds);
      const QString cycLabel = heap::devtools::formatCycleTime(cyc, rep.ru);
      auto prio = heap::local::effectivePriority(t);
      if(prio.isEmpty()) {
        prio = QStringLiteral("P2");
      }
      const QString issueType = t.externalMeta.issueType.isEmpty() ? QStringLiteral("local") : t.externalMeta.issueType;

      RetroTaskItem item;
      item.id = t.id;
      item.key = displayKeyOf(t);
      item.title = t.title;
      item.priority = prio;
      item.issueType = issueType;
      item.externalUrl = resultLink(t.externalUrl);
      item.profileId = prof.id;
      item.profileName = names.value(prof.id);
      item.closedDate = closedDate;
      item.trackedSeconds = static_cast<int>(qMin<qint64>(tracked, std::numeric_limits<int>::max()));
      item.estimateMinutes = t.estimateMinutes;
      item.cycleSeconds = cyc;
      item.cycleLabel = cycLabel;
      rep.closedTasks.append(item);

      ++rep.closedCount;
      rep.byPriority[prio] = rep.byPriority.value(prio) + 1;
      typeCounts[issueType] += 1;
      profileCounts[item.profileName] += 1;
      closedByDay[closedDate] += 1;
      recorded.insert(closedDate);
      weekdayCount[closedDate.dayOfWeek()] += 1;

      for(const Label& lbl : t.labels) {
        if(!lbl.id.isEmpty()) {
          labelCounts[lbl.id] += 1;
        }
      }

      if(t.estimateMinutes > 0 && t.trackedSeconds > 0) {
        ++rep.estimatedCount;
        const double estS = t.estimateMinutes * 60.0;
        totalEstSecs += estS;
        totalActForEstSecs += t.trackedSeconds;
        for(const Label& lbl : t.labels) {
          if(!lbl.id.isEmpty()) {
            LabelEstAcc& acc = estByLabel[lbl.id];
            ++acc.count;
            acc.estSecs += estS;
            acc.actSecs += t.trackedSeconds;
          }
        }
      }

      if(cyc >= 0) {
        cycleSamples.append(cyc);
        if(rep.longestTask.id.isEmpty() || cyc > rep.longestTask.cycleSeconds) {
          rep.longestTask = item;
        }
        if(prio == QLatin1String("P0") && (rep.fastestP0.id.isEmpty() || cyc < rep.fastestP0.cycleSeconds)) {
          rep.fastestP0 = item;
        }
      }
    }
  }

  std::stable_sort(rep.details.begin(), rep.details.end(), [](const QVariant& a, const QVariant& b) {
    return a.toMap().value(QStringLiteral("start")).toDateTime() > b.toMap().value(QStringLiteral("start")).toDateTime();
  });

  std::sort(rep.closedTasks.begin(), rep.closedTasks.end(), [](const RetroTaskItem& a, const RetroTaskItem& b) {
    if(a.priority != b.priority) {
      return a.priority < b.priority;
    }
    return a.closedDate > b.closedDate;
  });

  rep.byType = sortedTop(typeCounts, 6);
  rep.topLabels = sortedTop(labelCounts, 8);
  rep.byProfile = sortedTop(profileCounts, 8);
  rep.topPeople = sortedTop(peopleCounts, 5);

  if(totalEstSecs > 0.0) {
    rep.estimateRatio = totalActForEstSecs / totalEstSecs;
  }
  for(auto it = estByLabel.constBegin(); it != estByLabel.constEnd(); ++it) {
    if(it.value().count >= 2 && it.value().estSecs > 0.0) {
      rep.byLabelCalibration.append({.label = it.key(), .count = it.value().count, .ratio = it.value().actSecs / it.value().estSecs});
    }
  }
  std::sort(rep.byLabelCalibration.begin(), rep.byLabelCalibration.end(), [](const RetroLabelCalib& a, const RetroLabelCalib& b) {
    return std::abs(a.ratio - 1.0) > std::abs(b.ratio - 1.0);
  });
  if(rep.byLabelCalibration.size() > 4) {
    rep.byLabelCalibration.resize(4);
  }

  if(!cycleSamples.isEmpty()) {
    std::sort(cycleSamples.begin(), cycleSamples.end());
    rep.medianCycleSeconds = cycleSamples.at(cycleSamples.size() / 2);
    qint64 sum = 0;
    for(int v : cycleSamples) {
      sum += v;
    }
    rep.avgCycleSeconds = static_cast<int>(sum / cycleSamples.size());
  }

  int maxWk = 0;
  for(int w = 1; w <= 7; ++w) {
    if(weekdayCount[w] > maxWk) {
      maxWk = weekdayCount[w];
      rep.busiestWeekday = w;
    }
  }

  // Count every dated record, including those older than the chart.
  // Empty dates cannot tell us whether the calendar was connected.
  auto days = recorded.values();
  std::sort(days.begin(), days.end());
  QDate previous;
  int streak = 0;
  qint64 totalDeepMins = 0;
  for(const auto& day : days) {
    if(closedByDay.value(day) > 0 || trackedSecsByDay.value(day) > 0) {
      ++rep.activeDays;
      streak = previous.isValid() && previous.daysTo(day) == 1 ? streak + 1 : 1;
      previous = day;
      rep.longestStreak = std::max(rep.longestStreak, streak);
    }
    const auto workday = input.workDays.isEmpty() ? day.dayOfWeek() <= 5 : input.workDays.contains(day.dayOfWeek());
    if(workday) {
      ++rep.recordedWorkdays;
      const auto dayBusy = busyByDay.value(day);
      if(dayBusy.isEmpty()) {
        ++rep.zeroMeetingWorkdays;
      }
      totalDeepMins += computeDeepWindowMinutes(dayBusy, input.startHour, input.endHour);
    }
  }
  if(rep.recordedWorkdays > 0) {
    rep.avgDeepWindowMinutes = static_cast<int>(totalDeepMins / rep.recordedWorkdays);
  }
  const auto heatStart = qMax(rep.fromDate, rep.toDate.addDays(-370));
  int maxDayScore = 0;
  for(QDate day = heatStart; day <= rep.toDate; day = day.addDays(1)) {
    const auto count = closedByDay.value(day);
    const auto seconds = trackedSecsByDay.value(day);
    maxDayScore = qMax(maxDayScore, count + (seconds > 0 ? 1 : 0));
    rep.heatmap.append({.date = day,
                        .closedCount = count,
                        .trackedMinutes = static_cast<int>(seconds / 60),
                        .recorded = recorded.contains(day),
                        .level = 0});
  }
  for(RetroDay& hd : rep.heatmap) {
    const int score = hd.closedCount + (trackedSecsByDay.value(hd.date) > 0 ? 1 : 0);
    if(score <= 0 || maxDayScore <= 0) {
      hd.level = 0;
    } else if(score * 4 >= maxDayScore * 3) {
      hd.level = 4;
    } else if(score * 2 >= maxDayScore) {
      hd.level = 3;
    } else if(score * 4 >= maxDayScore) {
      hd.level = 2;
    } else {
      hd.level = 1;
    }
  }

  rep.bragMarkdown = buildBragDocument(rep, rep.ru);
  return rep;
}

QString buildBragDocument(const RetroReport& report, bool ru) {
  QStringList lines;
  lines << (ru ? QStringLiteral("# Итоги периода (%1 — %2)").arg(report.fromDate.toString(Qt::ISODate), report.toDate.toString(Qt::ISODate))
               : QStringLiteral("# Period Retrospective (%1 – %2)")
                     .arg(report.fromDate.toString(Qt::ISODate), report.toDate.toString(Qt::ISODate)));
  if(!report.scope.isEmpty()) {
    lines << plain(report.scope);
  }
  lines << QString();
  lines << (ru ? QStringLiteral("## Ключевые цифры") : QStringLiteral("## Summary"));
  lines << (ru ? QStringLiteral("- **Закрыто задач:** %1 (создано: %2)").arg(report.closedCount).arg(report.createdCount)
               : QStringLiteral("- **Closed tasks:** %1 (created: %2)").arg(report.closedCount).arg(report.createdCount));
  lines << (ru ? QStringLiteral("- **Приоритеты:** P0: %1 · P1: %2 · P2: %3 · P3: %4")
               : QStringLiteral("- **Priorities:** P0: %1 · P1: %2 · P2: %3 · P3: %4"))
               .arg(report.byPriority.value(QStringLiteral("P0")))
               .arg(report.byPriority.value(QStringLiteral("P1")))
               .arg(report.byPriority.value(QStringLiteral("P2")))
               .arg(report.byPriority.value(QStringLiteral("P3")));
  lines << (ru ? QStringLiteral("- **По таймеру:** %1 · запланировано работы: %2 · встреч в календаре: %3 (%4)")
               : QStringLiteral("- **Tracked:** %1 · planned work: %2 · meetings on calendar: %3 (%4)"))
               .arg(fmtHours(report.focusSeconds, ru), fmtHours(report.plannedSeconds, ru))
               .arg(report.meetingCount)
               .arg(fmtHours(report.meetingSeconds, ru));
  if(report.recordedWorkdays) {
    lines << (ru ? QStringLiteral("- Рабочие дни без записанных встреч: %1 из %2 с данными")
                 : QStringLiteral("- Workdays with no meetings recorded: %1 out of %2 with data"))
                 .arg(report.zeroMeetingWorkdays)
                 .arg(report.recordedWorkdays);
  }
  if(report.medianCycleSeconds >= 0) {
    lines << (ru ? QStringLiteral("- **Медианный Cycle Time:** %1") : QStringLiteral("- **Median Cycle Time:** %1"))
                 .arg(heap::devtools::formatCycleTime(report.medianCycleSeconds, ru));
  }
  if(report.estimatedCount > 0) {
    lines << (ru ? QStringLiteral("- **Полное время / оценка:** %1x (по %2 закрытым задачам)")
                 : QStringLiteral("- **Lifetime tracked / estimate:** %1x (%2 closed tasks)"))
                 .arg(QString::number(report.estimateRatio, 'f', 2))
                 .arg(report.estimatedCount);
  }
  if(report.longestStreak > 0) {
    lines << (ru ? QStringLiteral("- **Активных дней:** %1 · лучшая серия: %2 дн.")
                 : QStringLiteral("- **Active days:** %1 · longest streak: %2d"))
                 .arg(report.activeDays)
                 .arg(report.longestStreak);
  }

  if(!report.longestTask.id.isEmpty() || !report.fastestP0.id.isEmpty()) {
    lines << QString();
    lines << (ru ? QStringLiteral("## Выделяющиеся задачи") : QStringLiteral("## Highlights"));
    if(!report.longestTask.id.isEmpty()) {
      lines << (ru ? QStringLiteral("- **Самая долгая:** %1 — %2 (%3)") : QStringLiteral("- **Longest task:** %1 — %2 (%3)"))
                   .arg(plain(report.longestTask.key), plain(report.longestTask.title), report.longestTask.cycleLabel);
    }
    if(!report.fastestP0.id.isEmpty()) {
      lines << (ru ? QStringLiteral("- **Самый быстрый P0:** %1 — %2 (%3)") : QStringLiteral("- **Fastest P0:** %1 — %2 (%3)"))
                   .arg(plain(report.fastestP0.key), plain(report.fastestP0.title), report.fastestP0.cycleLabel);
    }
  }

  lines << QString();
  lines << (ru ? QStringLiteral("## Значимые закрытые задачи (Brag List)") : QStringLiteral("## High-Impact Shipped Work"));
  int shown = 0;
  for(const RetroTaskItem& t : report.closedTasks) {
    if(shown >= 40) {
      lines << (ru ? QStringLiteral("- … и ещё %1").arg(report.closedTasks.size() - shown)
                   : QStringLiteral("- … and %1 more").arg(report.closedTasks.size() - shown));
      break;
    }
    const auto link = t.externalUrl.isEmpty() ? heap::platform::taskDeepLink(t.id, t.profileId) : t.externalUrl;
    const auto label = QStringLiteral("[%1](%2)").arg(plain(t.key), link);
    QString extra;
    if(!t.cycleLabel.isEmpty()) {
      extra = QStringLiteral(" · %1").arg(t.cycleLabel);
    }
    if(report.allProfiles) {
      extra += QStringLiteral(" · ") + plain(t.profileName);
    }
    lines << QStringLiteral("- `[%1]` **%2** — %3%4 · %5")
                 .arg(plain(t.priority), label, plain(t.title), extra, t.closedDate.toString(Qt::ISODate));
    ++shown;
  }
  if(shown == 0) {
    lines << (ru ? QStringLiteral("- (за этот период нет закрытых задач)") : QStringLiteral("- (no closed tasks in this period)"));
  }
  return lines.join(QLatin1Char('\n')) + QLatin1Char('\n');
}

QVariantMap RetroReport::toVariantMap() const {
  QVariantMap prioMap;
  for(auto it = byPriority.constBegin(); it != byPriority.constEnd(); ++it) {
    prioMap.insert(it.key(), it.value());
  }
  const auto countsToList = [](const QVector<RetroCount>& vec) {
    QVariantList list;
    for(const RetroCount& c : vec) {
      list.append(QVariantMap{{QStringLiteral("key"), c.key}, {QStringLiteral("count"), c.count}});
    }
    return list;
  };
  QVariantList heatList;
  heatList.reserve(heatmap.size());
  for(const RetroDay& d : heatmap) {
    heatList.append(QVariantMap{{QStringLiteral("date"), d.date.toString(Qt::ISODate)},
                                {QStringLiteral("closedCount"), d.closedCount},
                                {QStringLiteral("trackedMinutes"), d.trackedMinutes},
                                {QStringLiteral("recorded"), d.recorded},
                                {QStringLiteral("level"), d.level}});
  }
  QVariantList calibList;
  for(const RetroLabelCalib& c : byLabelCalibration) {
    calibList.append(
        QVariantMap{{QStringLiteral("label"), c.label}, {QStringLiteral("count"), c.count}, {QStringLiteral("ratio"), c.ratio}});
  }
  QVariantList taskList;
  for(const RetroTaskItem& t : closedTasks) {
    taskList.append(taskItemToMap(t));
  }
  return {
      {QStringLiteral("preset"), preset},
      {QStringLiteral("fromDate"), fromDate.toString(Qt::ISODate)},
      {QStringLiteral("toDate"), toDate.toString(Qt::ISODate)},
      {QStringLiteral("allProfiles"), allProfiles},
      {QStringLiteral("closedCount"), closedCount},
      {QStringLiteral("createdCount"), createdCount},
      {QStringLiteral("byPriority"), prioMap},
      {QStringLiteral("byType"), countsToList(byType)},
      {QStringLiteral("topLabels"), countsToList(topLabels)},
      {QStringLiteral("byProfile"), countsToList(byProfile)},
      {QStringLiteral("heatmap"), heatList},
      {QStringLiteral("activeDays"), activeDays},
      {QStringLiteral("longestStreak"), longestStreak},
      {QStringLiteral("busiestWeekday"), busiestWeekday},
      {QStringLiteral("scope"), scope},
      {QStringLiteral("details"), details},
      {QStringLiteral("focusSeconds"), focusSeconds},
      {QStringLiteral("plannedSeconds"), plannedSeconds},
      {QStringLiteral("undatedSeconds"), undatedSeconds},
      {QStringLiteral("recordedWorkdays"), recordedWorkdays},
      {QStringLiteral("meetingSeconds"), meetingSeconds},
      {QStringLiteral("meetingCount"), meetingCount},
      {QStringLiteral("zeroMeetingWorkdays"), zeroMeetingWorkdays},
      {QStringLiteral("avgDeepWindowMinutes"), avgDeepWindowMinutes},
      {QStringLiteral("estimatedCount"), estimatedCount},
      {QStringLiteral("estimateRatio"), estimateRatio},
      {QStringLiteral("byLabelCalibration"), calibList},
      {QStringLiteral("medianCycleSeconds"), medianCycleSeconds},
      {QStringLiteral("avgCycleSeconds"), avgCycleSeconds},
      {QStringLiteral("medianCycleLabel"), heap::devtools::formatCycleTime(medianCycleSeconds, ru)},
      {QStringLiteral("avgCycleLabel"), heap::devtools::formatCycleTime(avgCycleSeconds, ru)},
      {QStringLiteral("longestTask"), longestTask.id.isEmpty() ? QVariantMap() : taskItemToMap(longestTask)},
      {QStringLiteral("fastestP0"), fastestP0.id.isEmpty() ? QVariantMap() : taskItemToMap(fastestP0)},
      {QStringLiteral("topPeople"), countsToList(topPeople)},
      {QStringLiteral("closedTasks"), taskList},
      {QStringLiteral("bragMarkdown"), bragMarkdown},
  };
}

}  // namespace heap::recap
