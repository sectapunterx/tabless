#include "board/ColumnCategory.h"
#include "devtools/CycleTime.h"
#include "local/Effective.h"
#include "local/Sessions.h"
#include "recap/PeriodRetro.h"

#include <QHash>
#include <QSet>

#include <algorithm>
#include <cmath>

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

QSet<QString> columnCategoryIds(const QVariantList& statuses, const QString& want) {
  QSet<QString> out;
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    const QString id = m.value(QStringLiteral("id")).toString();
    const QString cat = m.value(QStringLiteral("category")).toString();
    if(want == QLatin1String("doing")) {
      if(m.value(QStringLiteral("doing")).toBool() || cat == QLatin1String("doing") || cat == QLatin1String("prog") ||
         cat == QLatin1String("review") || id == QLatin1String("prog") || id == QLatin1String("half") || id == QLatin1String("review")) {
        out.insert(id);
      }
    } else if(cat == want) {
      out.insert(id);
    } else if(cat.isEmpty() && want == QLatin1String("done") && (id == QLatin1String("done") || id == QLatin1String("archived"))) {
      out.insert(id);
    }
  }
  if(want == QLatin1String("done") && out.isEmpty()) {
    out.insert(QStringLiteral("done"));
  }
  if(want == QLatin1String("doing") && out.isEmpty()) {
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

int computeDeepWindowMinutes(QVector<QPair<double, double>> busy) {
  constexpr double kStart = 9.0;
  constexpr double kEnd = 19.0;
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

QString fmtHours(int seconds, bool ru) {
  const double h = seconds / 3600.0;
  return ru ? QStringLiteral("%1 ч").arg(QString::number(h, 'f', h >= 10.0 ? 0 : 1))
            : QStringLiteral("%1h").arg(QString::number(h, 'f', h >= 10.0 ? 0 : 1));
}

QVariantMap taskItemToMap(const RetroTaskItem& t) {
  return {
      {QStringLiteral("id"), t.id},
      {QStringLiteral("profileId"), t.profileId},
      {QStringLiteral("key"), t.key},
      {QStringLiteral("title"), t.title},
      {QStringLiteral("priority"), t.priority},
      {QStringLiteral("issueType"), t.issueType},
      {QStringLiteral("externalUrl"), t.externalUrl},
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
  QHash<QDate, int> trackedSecsByDay;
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

  for(const Profile& prof : input.profiles) {
    if(!input.allProfiles && !input.activeProfileId.isEmpty() && prof.id != input.activeProfileId) {
      continue;
    }
    const QSet<QString> doneIds = columnCategoryIds(prof.statuses, QStringLiteral("done"));
    const QSet<QString> doingIds = columnCategoryIds(prof.statuses, QStringLiteral("doing"));

    for(const Task& t : prof.tasks) {
      const auto events = input.history.events(prof.id, t.id);

      // Tracked session time aggregated onto the actual dates sessions ran.
      qint64 datedTotalSecs = 0;
      for(const TimerSession& s : t.local.sessions) {
        if(!s.start.isValid() || !s.end.isValid() || s.end <= s.start) {
          continue;
        }
        datedTotalSecs += heap::local::sessions::lengthOf(s);
        const QDate sFirst = qMax(s.start.toLocalTime().date(), rep.fromDate);
        const QDate sLast = qMin(s.end.toLocalTime().date(), rep.toDate);
        for(QDate d = sFirst; d <= sLast; d = d.addDays(1)) {
          const int daySecs = static_cast<int>(heap::local::sessions::overlapOn(s.start.toLocalTime(), s.end.toLocalTime(), d));
          if(daySecs > 0) {
            trackedSecsByDay[d] += daySecs;
            rep.focusSeconds += daySecs;
          }
        }
      }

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

      if(!doneIds.contains(t.status)) {
        continue;
      }
      const QDate closedDate = t.statusChangedAt.isValid() ? t.statusChangedAt.toLocalTime().date() : QDate();
      if(!closedDate.isValid() || closedDate < rep.fromDate || closedDate > rep.toDate) {
        continue;
      }

      // Legacy undated seconds (before timer sessions existed) fall back to closedDate.
      const int undatedSecs = static_cast<int>(qMax<qint64>(0, static_cast<qint64>(t.trackedSeconds) - datedTotalSecs));
      if(undatedSecs > 0) {
        trackedSecsByDay[closedDate] += undatedSecs;
        rep.focusSeconds += undatedSecs;
      }

      const int cyc = heap::devtools::cycleTimeSeconds(t, events, doingIds, doneIds);
      const QString cycLabel = heap::devtools::formatCycleTime(cyc, rep.ru);
      const QString effPrio = heap::local::effectivePriority(t);
      const QString prio = effPrio.isEmpty() ? QStringLiteral("P2") : effPrio;
      const QString issueType = t.externalMeta.issueType.isEmpty() ? QStringLiteral("local") : t.externalMeta.issueType;

      RetroTaskItem item;
      item.id = t.id;
      item.profileId = prof.id;
      item.key = displayKeyOf(t);
      item.title = t.title;
      item.priority = prio;
      item.issueType = issueType;
      item.externalUrl = t.externalUrl;
      item.profileName = prof.name;
      item.closedDate = closedDate;
      item.trackedSeconds = t.trackedSeconds;
      item.estimateMinutes = t.estimateMinutes;
      item.cycleSeconds = cyc;
      item.cycleLabel = cycLabel;
      rep.closedTasks.append(item);

      ++rep.closedCount;
      rep.byPriority[prio] = rep.byPriority.value(prio) + 1;
      typeCounts[issueType] += 1;
      profileCounts[prof.name] += 1;
      closedByDay[closedDate] += 1;
      weekdayCount[closedDate.dayOfWeek()] += 1;

      QSet<QString> seenLabels;
      for(const Label& lbl : t.labels) {
        if(!lbl.id.isEmpty() && !seenLabels.contains(lbl.id)) {
          seenLabels.insert(lbl.id);
          labelCounts[lbl.id] += 1;
        }
      }
      for(const LocalTag& tag : t.local.tags) {
        if(!tag.id.isEmpty() && !seenLabels.contains(tag.id)) {
          seenLabels.insert(tag.id);
          labelCounts[tag.id] += 1;
        }
      }

      if(t.estimateMinutes > 0 && t.trackedSeconds > 0) {
        ++rep.estimatedCount;
        const double estS = t.estimateMinutes * 60.0;
        totalEstSecs += estS;
        totalActForEstSecs += t.trackedSeconds;
        for(const QString& lid : seenLabels) {
          LabelEstAcc& acc = estByLabel[lid];
          ++acc.count;
          acc.estSecs += estS;
          acc.actSecs += t.trackedSeconds;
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

  // Calendar meetings & focus blocks
  for(const CalEvent& ev : input.events) {
    if(!input.allProfiles && !ev.profileId.isEmpty() && !input.activeProfileId.isEmpty() && ev.profileId != input.activeProfileId) {
      continue;
    }
    if(!ev.date.isValid() || ev.date < rep.fromDate || ev.date > rep.toDate || ev.allDay) {
      continue;
    }
    const double durHours = std::max(0.0, ev.end - ev.start);
    const int durSecs = static_cast<int>(std::round(durHours * 3600.0));
    if(ev.type == QLatin1String("focus")) {
      rep.focusSeconds += durSecs;
    } else {
      ++rep.meetingCount;
      rep.meetingSeconds += durSecs;
      busyByDay[ev.date].append({ev.start, ev.end});
      if(!ev.attendees.trimmed().isEmpty()) {
        for(const QString& raw : ev.attendees.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
          const QString person = raw.trimmed();
          if(!person.isEmpty()) {
            peopleCounts[person] += 1;
          }
        }
      }
    }
  }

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

  // Heatmap (cap displayed window to last 371 days if preset is "all")
  const QDate heatStart = rep.fromDate.daysTo(rep.toDate) > 370 ? rep.toDate.addDays(-370) : rep.fromDate;
  int maxDayScore = 0;
  int streak = 0;
  qint64 totalDeepMins = 0;
  int workdays = 0;
  for(QDate d = heatStart; d <= rep.toDate; d = d.addDays(1)) {
    const int cc = closedByDay.value(d);
    const int tm = trackedSecsByDay.value(d) / 60;
    const int score = cc + (tm >= 60 ? 1 : 0);
    maxDayScore = std::max(maxDayScore, score);
    if(score > 0) {
      ++rep.activeDays;
      ++streak;
      rep.longestStreak = std::max(rep.longestStreak, streak);
    } else {
      streak = 0;
    }
    if(d.dayOfWeek() <= 5) {
      ++workdays;
      const auto& dayBusy = busyByDay.value(d);
      if(dayBusy.isEmpty()) {
        ++rep.zeroMeetingWorkdays;
      }
      totalDeepMins += computeDeepWindowMinutes(dayBusy);
    }
    rep.heatmap.append({.date = d, .closedCount = cc, .trackedMinutes = tm, .level = 0});
  }
  if(workdays > 0) {
    rep.avgDeepWindowMinutes = static_cast<int>(totalDeepMins / workdays);
  }
  for(RetroDay& hd : rep.heatmap) {
    const int score = hd.closedCount + (hd.trackedMinutes >= 60 ? 1 : 0);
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
  lines << (ru ? QStringLiteral("- **Баланс времени:** фокус %1 · встречи %2 (%3 шт., дней без созвонов: %4)")
               : QStringLiteral("- **Time balance:** focus %1 · meetings %2 (%3 total, zero-meeting days: %4)"))
               .arg(fmtHours(report.focusSeconds, ru), fmtHours(report.meetingSeconds, ru))
               .arg(report.meetingCount)
               .arg(report.zeroMeetingWorkdays);
  if(report.medianCycleSeconds >= 0) {
    lines << (ru ? QStringLiteral("- **Медианный Cycle Time:** %1") : QStringLiteral("- **Median Cycle Time:** %1"))
                 .arg(heap::devtools::formatCycleTime(report.medianCycleSeconds, ru));
  }
  if(report.estimatedCount > 0) {
    lines << (ru ? QStringLiteral("- **Точность оценок:** %1x (по %2 задачам)")
                 : QStringLiteral("- **Estimate calibration:** %1x (%2 tasks)"))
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
                   .arg(report.longestTask.key, report.longestTask.title, report.longestTask.cycleLabel);
    }
    if(!report.fastestP0.id.isEmpty()) {
      lines << (ru ? QStringLiteral("- **Самый быстрый P0:** %1 — %2 (%3)") : QStringLiteral("- **Fastest P0:** %1 — %2 (%3)"))
                   .arg(report.fastestP0.key, report.fastestP0.title, report.fastestP0.cycleLabel);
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
    const QString label = t.externalUrl.isEmpty() ? t.key : QStringLiteral("[%1](%2)").arg(t.key, t.externalUrl);
    QString extra;
    if(!t.cycleLabel.isEmpty()) {
      extra = QStringLiteral(" · %1").arg(t.cycleLabel);
    }
    lines << QStringLiteral("- `[%1]` **%2** — %3%4").arg(t.priority, label, t.title, extra);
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
      {QStringLiteral("focusSeconds"), focusSeconds},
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
