#pragma once

#include "integrations/TrackerEstimate.h"

namespace heap::plan {

// An estimate, time already logged and a reservation answer three different
// questions. Never shrink a reservation while its timer is running. A tracker
// can already report *remaining* time, so don't subtract a timer from it again.
struct WorkLeft {
  int estimate = 0;
  int logged = 0;

  static WorkLeft forTask(const Task& task) {
    if(task.estimateMinutes > 0) {
      return {task.estimateMinutes, qMax(0, task.trackedSeconds / 60)};
    }
    return {integrations::trackerEstimateMinutes(task), 0};
  }

  int remaining() const {
    return qMax(0, estimate - logged);
  }

  bool exhausted() const {
    return estimate > 0 && logged >= estimate;
  }
};

inline int reservationMinutes(const Task& task) {
  if(task.scheduledMinutes > 0 || (task.scheduledHasTime && task.scheduledAt.isValid())) {
    return integrations::planMinutes(task);
  }
  return WorkLeft::forTask(task).remaining();
}

}  // namespace heap::plan
