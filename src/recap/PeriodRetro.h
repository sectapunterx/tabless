#pragma once

#include "Models.h"

#include "history/TaskHistory.h"

#include <QDate>
#include <QMap>
#include <QString>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

namespace heap::recap {

struct RetroInput {
  QVector<Profile> profiles;
  QVector<CalEvent> events;
  heap::history::TaskHistory history;
  QDate fromDate;
  QDate toDate;
  bool allProfiles = false;
  QString activeProfileId;
  QString preset;  // "quarter" | "half" | "year" | "all"
  bool ru = false;
  QDateTime now;
  QVector<int> workDays;
  int startHour = 9;
  int endHour = 18;
  int blockMinutes = 90;
};

struct RetroTaskItem {
  QString id;
  QString key;
  QString title;
  QString priority;
  QString issueType;
  QString externalUrl;
  QString profileId;
  QString profileName;
  QDate closedDate;
  int trackedSeconds = 0;
  int estimateMinutes = 0;
  int cycleSeconds = -1;
  QString cycleLabel;
};

struct RetroDay {
  QDate date;
  int closedCount = 0;
  int trackedMinutes = 0;
  bool recorded = false;
  int level = 0;  // 0..4
};

struct RetroLabelCalib {
  QString label;
  int count = 0;
  double ratio = 1.0;  // actual / estimate
};

struct RetroCount {
  QString key;
  int count = 0;
};

struct RetroReport {
  QString preset;
  QDate fromDate;
  QDate toDate;
  bool allProfiles = false;
  bool ru = false;

  int closedCount = 0;
  int createdCount = 0;
  QMap<QString, int> byPriority;
  QVector<RetroCount> byType;
  QVector<RetroCount> topLabels;
  QVector<RetroCount> byProfile;

  QVector<RetroDay> heatmap;
  int activeDays = 0;
  int longestStreak = 0;
  int busiestWeekday = 0;  // 1..7 (Qt::DayOfWeek), 0 if none

  QString scope;
  QVariantList details;
  qint64 focusSeconds = 0;  // Dated sessions, independent of status
  qint64 plannedSeconds = 0;
  qint64 undatedSeconds = 0;
  int recordedWorkdays = 0;
  qint64 meetingSeconds = 0;
  int meetingCount = 0;
  int zeroMeetingWorkdays = 0;
  int avgDeepWindowMinutes = 0;

  int estimatedCount = 0;
  double estimateRatio = 0.0;
  QVector<RetroLabelCalib> byLabelCalibration;

  int medianCycleSeconds = -1;
  int avgCycleSeconds = -1;
  RetroTaskItem longestTask;
  RetroTaskItem fastestP0;
  QVector<RetroCount> topPeople;
  QVector<RetroTaskItem> closedTasks;

  QString bragMarkdown;

  QVariantMap toVariantMap() const;
};

RetroReport buildRetro(const RetroInput& input);
QString buildBragDocument(const RetroReport& report, bool ru);

}  // namespace heap::recap
