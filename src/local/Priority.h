#pragma once

#include <QString>

namespace heap::local {

// P0 sorts first, missing and unrecognized values sort last. Older
// imports can contain lowercase labels.
inline int priorityRank(const QString& priority) {
  if(priority.size() == 2 && priority.at(0).toUpper() == QLatin1Char('P') && priority.at(1) >= QLatin1Char('0') &&
     priority.at(1) <= QLatin1Char('3')) {
    return priority.at(1).digitValue();
  }
  return 9;
}

}  // namespace heap::local
