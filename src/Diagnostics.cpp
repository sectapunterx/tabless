#include "Diagnostics.h"

#include "diag/IssueReport.h"
#include "diag/Trace.h"

#include <QDateTime>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QMutex>
#include <QPromise>
#include <QSaveFile>
#include <QThreadPool>
#include <QTimer>

#include <algorithm>
#include <array>
#include <utility>

namespace heap::trace {

const char* name(Step step) noexcept {
  switch(step) {
    case Step::NetworkRead:
      return "http.read";
    case Step::NetworkSend:
      return "http.write";
    case Step::NetworkOther:
      return "http.request";
    case Step::TrackerMerge:
      return "tracker.merge";
    case Step::CalendarApply:
      return "calendar.apply";
    case Step::Automation:
      return "automation.tick";
    case Step::StatePrepare:
      return "state.prepare";
    case Step::StateSave:
      return "state.save";
    case Step::ProfileRead:
      return "profile.read";
    case Step::ProfileWrite:
      return "profile.write";
    case Step::GitRefresh:
      return "git.refresh";
    case Step::GitSync:
      return "git.sync";
    case Step::NotesSearch:
      return "notes.search";
    case Step::NoteLinks:
      return "notes.links";
    case Step::Paste:
      return "notes.paste";
    case Step::MarkdownLayout:
      return "markdown.layout";
    case Step::Today:
      return "view.today";
    case Step::Board:
      return "view.board";
    case Step::List:
      return "view.list";
    case Step::Notes:
      return "view.notes";
    case Step::Calendar:
      return "view.calendar";
    case Step::Docs:
      return "view.docs";
    case Step::Workspace:
      return "view.workspace";
    case Step::Task:
      return "task.open";
    case Step::QuickCapture:
      return "capture.task";
    case Step::QuickNote:
      return "capture.note";
    case Step::FrameDelay:
      return "ui.timer.late";
  }
  return "unknown";
}

}  // namespace heap::trace

namespace {

using heap::trace::Record;
using heap::trace::Result;
using heap::trace::Step;
using heap::trace::detail::now;
constexpr auto kLimit = std::chrono::minutes(10);
constexpr int kTickMs = 250;
constexpr qint64 kMs = 1'000'000;
constexpr size_t kCapacity = 4096;

const char* resultName(Result result) {
  switch(result) {
    case Result::Completed:
      return "completed";
    case Result::Failed:
      return "failed";
    case Result::Timeout:
      return "timeout";
    case Result::Cancelled:
      return "cancelled";
  }
  return "unknown";
}

// The producer only assigns one fixed-size record. No QString conversions,
// file I/O, queued signals per event or references to objects in the scene.
QMutex registry;
DiagnosticRecording* current = nullptr;

}  // namespace

struct DiagnosticRecording {
  std::array<Record, kCapacity> data{};
  size_t total = 0;
  qint64 beginNs = 0;
  qint64 endNs = 0;
  qint64 wallDeadlineMs = 0;
  qint64 nextTickNs = 0;

  size_t first() const {
    return total > kCapacity ? total - kCapacity : 0;
  }

  static void append(const Record& event) noexcept {
    const QMutexLocker lock(&registry);
    // On systems where steady_clock pauses during sleep, a worker can
    // resume before the first GUI tick and outlive the recording deadline.
    if(!current || event.startNs < current->beginNs || event.startNs + event.elapsedNs > current->endNs ||
       QDateTime::currentMSecsSinceEpoch() >= current->wallDeadlineMs) {
      return;
    }
    current->data[current->total++ % kCapacity] = event;
  }

  // The recorder is immutable from stop() onwards. No GUI or producer
  // lock is held during JSON formatting, saving or rendering the summary.
  QVariantMap summary() const {
    struct Stats {
      int count = 0;
      int failures = 0;
      qint64 maxNs = 0;
      qint64 totalNs = 0;
    };

    QMap<Step, Stats> stats;
    for(size_t i = first(); i < total; ++i) {
      const auto& item = data[i % kCapacity];
      auto& agg = stats[item.step];
      ++agg.count;
      if(item.result == Result::Failed || item.result == Result::Timeout) {
        ++agg.failures;
      }
      agg.maxNs = std::max(agg.maxNs, item.elapsedNs);
      agg.totalNs += item.elapsedNs;
    }
    QVariantList ops;
    for(auto it = stats.cbegin(); it != stats.cend(); ++it) {
      ops.append(QVariantMap{{"name", QString::fromLatin1(heap::trace::name(it.key()))},
                             {"count", it->count},
                             {"failures", it->failures},
                             {"maxMs", static_cast<double>(it->maxNs) / kMs},
                             {"totalMs", static_cast<double>(it->totalNs) / kMs}});
    }
    std::stable_sort(ops.begin(), ops.end(), [](const QVariant& a, const QVariant& b) {
      return a.toMap().value(QStringLiteral("maxMs")).toDouble() > b.toMap().value(QStringLiteral("maxMs")).toDouble();
    });
    return {{"durationMs", (endNs - beginNs) / kMs},
            {"count", static_cast<int>(total - first())},
            {"dropped", static_cast<qint64>(first())},
            {"operations", ops}};
  }

  bool write(const QString& path) const {
    if(QFileInfo(path).isSymLink()) {
      return false;
    }
    QSaveFile file(path);
    file.setDirectWriteFallback(false);
    if(!file.open(QIODevice::WriteOnly)) {
      return false;
    }
    QJsonArray rows;
    for(size_t i = first(); i < total; ++i) {
      const auto& item = data[i % kCapacity];
      QJsonObject row{{"operation", QString::fromLatin1(heap::trace::name(item.step))},
                      {"result", QString::fromLatin1(resultName(item.result))},
                      {"startUs", (item.startNs - beginNs) / 1000},
                      {"durationUs", item.elapsedNs / 1000}};
      if(item.count >= 0) {
        row["count"] = static_cast<qint64>(item.count);
      }
      if(item.httpStatus > 0) {
        row["httpStatus"] = item.httpStatus;
      }
      if(item.networkError != 0) {
        row["networkError"] = item.networkError;
      }
      rows.append(row);
    }
    const QJsonObject root{{"format", QStringLiteral("tabless-diagnostics-1")},
                           {"version", QStringLiteral(HEAP_VERSION)},
                           {"qt", QString::fromLatin1(qVersion())},
                           {"platform", heap::diag::platformFamily()},
                           {"summary", QJsonObject::fromVariantMap(summary())},
                           {"events", rows}};
    const auto bytes = QJsonDocument(root).toJson(QJsonDocument::Compact);
    return file.write(bytes) == bytes.size() && file.commit();
  }
};

Diagnostics::Diagnostics(QObject* parent) : QObject(parent) {
}

Diagnostics::~Diagnostics() {
  if(recording()) {
    const QMutexLocker lock(&registry);
    heap::trace::detail::sink.store(nullptr, std::memory_order_release);
    current = nullptr;
  }
}

bool Diagnostics::recording() const {
  return m_timer != nullptr && m_timer->isActive();
}

bool Diagnostics::hasData() const {
  return static_cast<bool>(m_session);
}

bool Diagnostics::saving() const {
  return m_saving;
}

int Diagnostics::remainingSeconds() const {
  return m_seconds;
}

bool Diagnostics::start() {
  return startFor(kLimit);
}

bool Diagnostics::startFor(std::chrono::milliseconds duration) {
  const qint64 length = duration.count();
  if(hasData() || length <= 0 || duration > kLimit) {
    return false;
  }
  if(m_timer == nullptr) {
    m_timer = new QTimer(this);
    m_timer->setTimerType(Qt::PreciseTimer);
    connect(m_timer, &QTimer::timeout, this, &Diagnostics::tick);
  }
  const int interval = std::min(kTickMs, static_cast<int>(length));
  {
    const QMutexLocker lock(&registry);
    if(current) {
      return false;
    }
    m_session = std::make_shared<DiagnosticRecording>();
    current = m_session.get();
    current->beginNs = now();
    current->endNs = current->beginNs + length * kMs;
    current->wallDeadlineMs = QDateTime::currentMSecsSinceEpoch() + length;
    current->nextTickNs = current->beginNs + interval * kMs;
    heap::trace::detail::sink.store(&DiagnosticRecording::append, std::memory_order_release);
  }
  m_seconds = static_cast<int>((length + 999) / 1000);
  m_timer->start(interval);
  emit hasDataChanged();
  emit remainingSecondsChanged();
  emit recordingChanged();
  return true;
}

void Diagnostics::tick() {
  if(!recording()) {
    return;
  }
  const auto t = now();
  const auto left = std::min((m_session->endNs - t) / kMs, m_session->wallDeadlineMs - QDateTime::currentMSecsSinceEpoch());
  if(left <= 0) {
    stop();
    return;
  }
  // Record only lateness beyond the scheduled tick, never count idle
  // time itself as jank. This timer exists only during an explicit capture.
  const auto expected = m_session->nextTickNs;
  m_session->nextTickNs = t + kTickMs * kMs;
  if(t - expected >= 50 * kMs) {
    DiagnosticRecording::append({Step::FrameDelay, Result::Completed, expected, t - expected});
  }
  const int seconds = static_cast<int>((left + 999) / 1000);
  if(m_seconds != seconds) {
    m_seconds = seconds;
    emit remainingSecondsChanged();
  }
}

void Diagnostics::stop() {
  if(!recording()) {
    return;
  }
  m_timer->stop();
  {
    const QMutexLocker lock(&registry);
    heap::trace::detail::sink.store(nullptr, std::memory_order_release);
    current = nullptr;
    m_session->endNs = std::min(m_session->endNs, now());
  }
  m_seconds = 0;
  emit remainingSecondsChanged();
  emit recordingChanged();
}

void Diagnostics::clear() {
  if(recording() || saving() || !hasData()) {
    return;
  }
  m_session.reset();
  emit hasDataChanged();
}

QVariantMap Diagnostics::summary() const {
  return hasData() && !recording() ? m_session->summary() : QVariantMap{};
}

bool Diagnostics::save(const QUrl& file) {
  if(!hasData() || recording() || saving() || !file.isLocalFile() || !file.host().isEmpty() || file.hasQuery() || file.hasFragment() ||
     !file.toLocalFile().endsWith(QLatin1String(".json"), Qt::CaseInsensitive)) {
    return false;
  }
  m_saving = true;
  auto promise = std::make_shared<QPromise<bool>>();
  auto* watcher = new QFutureWatcher<bool>(this);
  connect(watcher, &QFutureWatcher<bool>::finished, this, [this, watcher] {
    watcher->deleteLater();
    const bool success = watcher->result();
    m_saving = false;
    emit savingChanged();
    emit saved(success);
  });
  promise->start();
  watcher->setFuture(promise->future());
  QThreadPool::globalInstance()->start([promise, recording = m_session, path = file.toLocalFile()] {
    promise->addResult(recording->write(path));
    promise->finish();
  });
  emit savingChanged();
  return true;
}
