#pragma once

#include <QtGlobal>

#include <atomic>
#include <chrono>

// A diagnostic record cannot carry a title, message, host, URL, path or ID.
// The same hooks also compile into standalone provider/CLI targets. They don't
// need a Qt Quick engine or a logging dependency to do their normal work.
namespace heap::trace {

enum class Step : quint8 {
  NetworkRead,
  NetworkSend,
  NetworkOther,
  TrackerMerge,
  CalendarApply,
  Automation,
  StateSave,
  ProfileRead,
  ProfileWrite,
  GitRefresh,
  GitSync,
  NotesSearch,
  NoteLinks,
  Paste,
  MarkdownLayout,
  Today,
  Board,
  List,
  Notes,
  Calendar,
  Docs,
  Workspace,
  Task,
  QuickCapture,
  QuickNote,
  FrameDelay,
  StatePrepare
};
enum class Result : quint8 { Completed, Failed, Cancelled, Timeout };
const char* name(Step step) noexcept;

struct Record {
  Step step;
  Result result;
  qint64 startNs;
  qint64 elapsedNs;
  // Counts, never object identifiers. A negative count means not measured.
  qsizetype count = -1;
  int httpStatus = 0;
  int networkError = 0;
};

namespace detail {
using Sink = void (*)(const Record&) noexcept;
inline std::atomic<Sink> sink = nullptr;

inline qint64 now() noexcept {
  using namespace std::chrono;
  return duration_cast<nanoseconds>(steady_clock::now().time_since_epoch()).count();
}
}  // namespace detail

// Cheap to copy into an asynchronous callback. The receiver rejects starts
// outside its recording window, even if a different session is now active.
class Timer {
 public:
  Timer() noexcept : m_started(detail::sink.load(std::memory_order_relaxed) ? detail::now() : 0) {
  }

  bool active() const noexcept {
    return m_started != 0;
  }

  void finish(Step step, Result result = Result::Completed, qsizetype count = -1, int status = 0, int error = 0) const noexcept {
    if(!active()) {
      return;
    }
    if(const auto write = detail::sink.load(std::memory_order_acquire)) {
      write({step, result, m_started, detail::now() - m_started, count, status, error});
    }
  }

 private:
  qint64 m_started;
};

class Span {
 public:
  explicit Span(Step step, qsizetype count = -1) noexcept : m_step(step), m_count(count) {
  }

  ~Span() {
    m_timer.finish(m_step, m_result, m_count);
  }

  Span(const Span&) = delete;
  Span& operator=(const Span&) = delete;
  Span(Span&&) = delete;
  Span& operator=(Span&&) = delete;

  void failed() noexcept {
    m_result = Result::Failed;
  }

 private:
  Timer m_timer;
  Step m_step;
  qsizetype m_count;
  Result m_result = Result::Completed;
};

}  // namespace heap::trace
