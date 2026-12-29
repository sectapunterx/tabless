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

// The same label feeds QML chips, saved views and the command line.
inline QString priorityLabel(const QString& priority) {
  return priority.startsWith(QLatin1Char('p')) && priorityRank(priority) <= 3 ? priority.toUpper() : priority;
}

}  // namespace heap::local
