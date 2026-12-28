#pragma once

#include "Models.h"

#include <QDate>
#include <QString>
#include <QVariantList>
#include <QVector>

// Deterministic synthetic data for the optional "Debug" test profile.
// Supports a small workspace (Light) and a stress-test workspace (Heavy)
// spanning 365 days of completed work so Retrospective heatmaps, Error Memory,
// Debug Logs, Soft WIP limits, and large-document editing can all be exercised
// without touching real user profiles. Every task is strictly local
// (externalProvider empty), so sync/push paths never fire on Debug data.
namespace DebugSeedData {

enum class Scale { Light, Heavy };
enum class Lang { En, Ru };

struct Payload {
  QVector<Task> tasks;
  QVector<CalEvent> events;
  QVector<Person> people;
  QVector<QVariantMap> statuses;
  QVector<Note> notes;
  QVector<WaitingOn> waitingOn;
  QVector<heap::savedviews::SavedView> savedViews;
  QString docsState;
};

Payload build(Scale scale, const QDate& today, Lang lang = Lang::En);

}  // namespace DebugSeedData
