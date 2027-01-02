#pragma once

#include <QString>

// Only fixed technical codes and validated performance counters leave the
// Qt message handler. User text and message context never enter the journal.
namespace heap::logging {

// Install before QApplication and release after it. This keeps Qt's console
// output filtered during startup and teardown even when no file is open.
class ScopedMessageFilter {
 public:
  ScopedMessageFilter();
  ~ScopedMessageFilter();
  ScopedMessageFilter(const ScopedMessageFilter&) = delete;
  ScopedMessageFilter& operator=(const ScopedMessageFilter&) = delete;
};

// Start after the data directory is set. Both operations are idempotent.
// Closing drains accepted messages before releasing the file.
void installFileLogger();
void closeFileLogger();

// Newly written technical logs live separately from older, free-form files.
QString logDirPath();
QString logFilePath();

// Number of messages dropped by backpressure or a failed write this session.
quint64 droppedMessageCount();

// The latest whole lines of this session, including pending records. No
// disk access and no history from earlier processes or other data folders.
QString logTail(int maxBytes = 3000);

}  // namespace heap::logging
