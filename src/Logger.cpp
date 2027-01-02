#include "Logger.h"

#include "diag/JournalPath.h"
#include "platform/Paths.h"

#include <QByteArray>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QList>
#include <QMessageLogger>
#include <QRegularExpression>
#include <QScopedValueRollback>
#include <QThread>

#include <array>
#include <condition_variable>
#include <cstdio>
#include <memory>
#include <mutex>
#include <utility>

namespace {

constexpr qint64 kMaxLogBytes = 1024 * 1024LL;
constexpr int kKeepRotated = 5;
constexpr qsizetype kHistoryBytes = 64 * 1024LL;
// Include the batch currently being written. Never retain a large backing
// allocation from a caller (or borrow a QMessageLogContext across threads).
constexpr qsizetype kMaxBytes = 128 * 1024LL;
constexpr qsizetype kMaxMessages = 1024;
constexpr qsizetype kMaxCodeChars = 96;

struct Entry {
  qint64 at;
  QtMsgType type;
  QString code;

  qsizetype bytes() const {
    return static_cast<qsizetype>(sizeof(Entry)) + (code.size() + 1) * 2;
  }
};

struct Batch {
  QList<Entry> entries;
  qsizetype bytes = 0;
  quint64 dropped = 0;
  qint64 droppedAt = 0;

  bool empty() const {
    return entries.isEmpty() && dropped == 0;
  }
};

struct Journal {
  // Start and stop are serialized separately. The handler never waits for a
  // thread to finish or for a disk operation while taking the mailbox lock.
  std::mutex lifecycle;
  std::mutex mutex;
  std::condition_variable wake;
  std::unique_ptr<QThread> writer;
  bool accepting = false;
  int handlerOwners = 0;
  QtMessageHandler previous = nullptr;
  Batch incoming;
  Batch writing;
  quint64 lost = 0;
  QByteArray committed;

  void stopWriter() {
    {
      const std::lock_guard lock(mutex);
      accepting = false;
    }
    wake.notify_one();
    writer->wait();
    writer.reset();
  }

  ~Journal();
};

Journal& journal() {
  static Journal instance;
  return instance;
}

// A Qt warning from opening or writing the log must not feed the queue again.
thread_local bool onWriter = false;
thread_local bool forwarding = false;

const char* levelName(QtMsgType type) {
  switch(type) {
    case QtDebugMsg:
      return "DEBUG";
    case QtInfoMsg:
      return "INFO ";
    case QtWarningMsg:
      return "WARN ";
    case QtCriticalMsg:
      return "CRIT ";
    case QtFatalMsg:
      return "FATAL";
  }
  return "LOG  ";
}

heap::logging::journalPath::File applicationLog(const QString& profile) {
  namespace path = heap::logging::journalPath;
  return path::checked(path::directory(profile), path::Kind::Application);
}

// Qt warnings can contain complete documents, project-specific object names,
// paths and server responses. Nothing from a context or a free-form message
// crosses the boundary to the queue, the previous handler or stderr.
QString technicalCode(QtMsgType type, const QMessageLogContext& ctx, const QString& text) {
  const auto* category = ctx.category;
  if(category && qstrcmp(category, "default") != 0) {
    if(qstrcmp(category, "qml") == 0 || qstrcmp(category, "qt.qml") == 0) {
      return QStringLiteral("qt.qml");
    }
    if(qstrcmp(category, "qt.network.ssl") == 0) {
      return QStringLiteral("qt.network.ssl");
    }
    if(qstrcmp(category, "qt.quick") == 0) {
      return QStringLiteral("qt.quick");
    }
    return QStringLiteral("qt.message");
  }
  if(text.size() <= kMaxCodeChars) {
    if(type == QtWarningMsg) {
      static const std::array warnings = {QStringLiteral("tracker.push-failed"),
                                          QStringLiteral("tracker.refresh-failed"),
                                          QStringLiteral("storage.quarantine-failed"),
                                          QStringLiteral("storage.read-failed"),
                                          QStringLiteral("storage.restore-failed"),
                                          QStringLiteral("storage.unwritable"),
                                          QStringLiteral("update.check-failed"),
                                          QStringLiteral("update.download-failed"),
                                          QStringLiteral("calendar.range-limited"),
                                          QStringLiteral("calendar.export-failed"),
                                          QStringLiteral("update.install-failed"),
                                          QStringLiteral("storage.write-failed"),
                                          QStringLiteral("storage.schema-newer"),
                                          QStringLiteral("instance.listen-failed"),
                                          QStringLiteral("fonts.register-failed"),
                                          QStringLiteral("shortcut.handler-error"),
                                          QStringLiteral("scroll.marker-error"),
                                          QStringLiteral("guide.unknown"),
                                          QStringLiteral("fonts.missing"),
                                          QStringLiteral("notification.toast-failed"),
                                          QStringLiteral("secrets.read-failed"),
                                          QStringLiteral("sync.paused-command"),
                                          QStringLiteral("sync.paused-network"),
                                          QStringLiteral("Tabless: HEAP_FRAME_LOG requires a new writable file")};
      for(const auto& warning : warnings) {
        if(text == warning) {
          return warning;
        }
      }
      static const QRegularExpression paused(QStringLiteral(R"(\Async\.paused-http-[1-5][0-9]{2}\z)"));
      if(paused.match(text).hasMatch()) {
        return QString(text.constData(), text.size());
      }
      return QStringLiteral("qt.message");
    }
    if(type == QtInfoMsg && text.startsWith(QLatin1String("perf: "))) {
      // The packaged smoke and startup probes consume these exact records.
      // Anchors also reject trailing newlines, embedded NULs and extra fields.
      static const QRegularExpression perf(
          QStringLiteral(R"(\Aperf: (?:(?:startup (?:qml-loaded|first-frame)|capture(?:-notes)?|companion|devtools) [0-9]{1,9} ms)"
                         R"(|smoke view (?:board|list|today|week|month|day|notes|docs|settings), [0-9]{1,9} tasks)\z)"));
      if(perf.match(text).hasMatch()) {
        return QString(text.constData(), text.size());
      }
    } else if(text.startsWith(QLatin1String("smoke: "))) {
      static const QRegularExpression smoke(
          QStringLiteral(R"(\Asmoke: (?:(?:OK|FAILED) \([0-9]{1,9} problem\(s\)\)|no-window|qml-warning|missing-svg)"
                         R"(|missing-icon|missing-font|storage-error)\z)"));
      if(smoke.match(text).hasMatch()) {
        return QString(text.constData(), text.size());
      }
    } else if(type == QtInfoMsg) {
      static const std::array events = {QStringLiteral("app.start"),
                                        QStringLiteral("cli.headless"),
                                        QStringLiteral("storage.legacy-moved"),
                                        QStringLiteral("git.tool-missing"),
                                        QStringLiteral("git.checkout-missing"),
                                        QStringLiteral("git.refresh-failed"),
                                        QStringLiteral("sync.disabled"),
                                        QStringLiteral("sync.probe"),
                                        QStringLiteral("sync.still-paused"),
                                        QStringLiteral("sync.resumed")};
      for(const auto& event : events) {
        if(text == event) {
          return event;
        }
      }
    }
  }
  return QStringLiteral("qt.message");
}

QByteArray line(const Entry& entry) {
  const auto stamp = QDateTime::fromMSecsSinceEpoch(entry.at).toUTC().toString(Qt::ISODateWithMs);
  return (stamp + QLatin1Char(' ') + QLatin1String(levelName(entry.type)) + QLatin1Char(' ') + entry.code + QLatin1Char('\n')).toUtf8();
}

QByteArray lossLine(const Batch& batch) {
  if(!batch.dropped) {
    return {};
  }
  return line({batch.droppedAt, QtWarningMsg, QStringLiteral("logger.dropped %1").arg(batch.dropped)});
}

QByteArray render(const Batch& batch) {
  QByteArray out;
  for(const Entry& e : batch.entries) {
    out += line(e);
  }
  out += lossLine(batch);
  return out;
}

// Only the writer touches the file or the directory. Millisecond timestamps
// alone can collide in a burst, so never overwrite a previous generation.
bool rotate(QFile& file, const QString& profile) {
  const QString path = file.fileName();
  file.close();
  if(applicationLog(profile).path != path) {
    return false;
  }
  const QString stamp = path + QLatin1Char('.') + QDateTime::currentDateTimeUtc().toString(QStringLiteral("yyyyMMdd-HHmmsszzz"));
  QString rolled = stamp;
  for(int i = 1; QFile::exists(rolled); ++i) {
    rolled = stamp + QLatin1Char('-') + QString::number(i);
  }
  if(!QFile::rename(path, rolled)) {
    return false;
  }
  const auto next = applicationLog(profile);
  if(next.exists || !next.openAppend(file)) {
    return false;
  }
  QDir dir = QFileInfo(path).dir();
  const auto old = dir.entryList({QStringLiteral("tabless.log.*")}, QDir::Files | QDir::NoSymLinks, QDir::Time);
  // A user may keep a backup or export under the same prefix. Only prune
  // names we can generate, and keep this roll even if file times are tied.
  const QRegularExpression generation(QStringLiteral(R"(\Atabless\.log\.([0-9]{8})-([0-9]{9})(?:-[1-9][0-9]*)?\z)"));
  const auto newest = QFileInfo(rolled).fileName();
  int retained = 1;
  for(const auto& name : old) {
    if(name == newest) {
      continue;
    }
    const auto match = generation.match(name);
    if(!match.hasMatch() || !QDate::fromString(match.captured(1), QStringLiteral("yyyyMMdd")).isValid() ||
       !QTime::fromString(match.captured(2), QStringLiteral("HHmmsszzz")).isValid()) {
      continue;
    }
    if(retained < kKeepRotated) {
      ++retained;
    } else {
      dir.remove(name);
    }
  }
  return true;
}

void writeJournal(const QString& profile) {
  onWriter = true;
  auto& s = journal();
  QFile file;
  bool writable = applicationLog(profile).openAppend(file);
  if(!writable) {
    static_cast<void>(std::fputs("tabless: cannot open tabless.log\n", stderr));
  }

  for(;;) {
    {
      std::unique_lock lock(s.mutex);
      s.wake.wait(lock, [&] {
        return !s.accepting || !s.incoming.empty();
      });
      if(s.incoming.empty()) {
        break;
      }
      s.writing = std::exchange(s.incoming, Batch{});
    }

    const auto bytes = writable ? render(s.writing) : QByteArray();
    const bool roll = writable && file.size() + bytes.size() > kMaxLogBytes;
    if(writable && ((roll && !rotate(file, profile)) || file.write(bytes) != bytes.size() || !file.flush())) {
      writable = false;
      static_cast<void>(std::fputs("tabless: cannot write tabless.log\n", stderr));
    }

    Batch finished;
    {
      const std::lock_guard lock(s.mutex);
      // The report covers this process, even across a file rotation.
      if(writable) {
        s.committed.append(bytes);
        if(s.committed.size() > kHistoryBytes) {
          const auto cut = s.committed.indexOf('\n', s.committed.size() - kHistoryBytes - 1);
          s.committed.remove(0, cut + 1);
        }
      } else {
        s.lost += s.writing.entries.size();
      }
      std::swap(finished, s.writing);
    }
    // Release message storage after unlocking the mailbox.
  }
  file.close();
  onWriter = false;
}

void messageHandler(QtMsgType type, const QMessageLogContext& ctx, const QString& msg) {
  if(forwarding) {
    return;
  }
  auto& s = journal();
  const bool fatal = type == QtFatalMsg;
  const QString code = technicalCode(type, ctx, msg);
  Entry event{QDateTime::currentMSecsSinceEpoch(), type, code};
  QtMessageHandler previous = nullptr;
  bool wake = false;
  {
    const std::lock_guard lock(s.mutex);
    previous = s.previous;
    if(s.accepting && !onWriter) {
      auto& queue = s.incoming;
      wake = queue.empty();
      // Reserve room for one fatal record even when ordinary output floods
      // the queue. Only bounded technical codes can enter this mailbox.
      constexpr qsizetype reserved = sizeof(Entry) + (kMaxCodeChars + 1) * sizeof(QChar);
      const auto count = queue.entries.size() + s.writing.entries.size();
      const auto used = queue.bytes + s.writing.bytes;
      const bool full = count >= kMaxMessages - (fatal ? 0 : 1) || used + event.bytes() > kMaxBytes - (fatal ? 0 : reserved);
      if(full) {
        ++s.lost;
        ++queue.dropped;
        queue.droppedAt = event.at;
      } else {
        queue.bytes += event.bytes();
        queue.entries.append(std::move(event));
      }
    }
  }
  if(wake) {
    s.wake.notify_one();
  }
  if(fatal && !onWriter) {
    // Qt terminates immediately after dispatching a fatal message. The
    // previous handler may also terminate, so drain before forwarding it.
    heap::logging::closeFileLogger();
  }

  // Context fields can contain a user-provided category, source file,
  // function or QML location. Forward a new, application-owned context.
  if(previous) {
    const QScopedValueRollback<bool> guard(forwarding, true);
    const QMessageLogContext clean(nullptr, 0, nullptr, "tabless");
    previous(type, clean, code);
  } else {
    static_cast<void>(std::fprintf(stderr, "%s\n", code.toUtf8().constData()));
  }
}

// The console guard outlives QApplication. A file logger may also be used
// alone by a test or a tool. Both users share one Qt handler.
void retainHandler(Journal& s) {
  if(s.handlerOwners++ == 0) {
    s.previous = qInstallMessageHandler(messageHandler);
  }
}

void releaseHandler(Journal& s) {
  if(--s.handlerOwners == 0) {
    const auto current = qInstallMessageHandler(s.previous);
    if(current != messageHandler) {
      qInstallMessageHandler(current);
    }
  }
}

Journal::~Journal() {
  // std::exit can skip the application's local guards. Unblock the worker
  // before QThread's destructor waits for it, then detach the Qt handler.
  if(writer) {
    stopWriter();
  }
  if(handlerOwners > 0) {
    handlerOwners = 1;
    releaseHandler(*this);
  }
}

// Include queued records in an immediate bug report without waiting for the
// worker. Render only as many whole lines as can appear in that report.
void prependRecent(QByteArray& out, const Batch& batch, qsizetype maxBytes) {
  if(out.size() < maxBytes) {
    out.prepend(lossLine(batch));
  }
  for(auto it = batch.entries.crbegin(); it != batch.entries.crend() && out.size() < maxBytes; ++it) {
    out.prepend(line(*it));
  }
}

}  // namespace

namespace heap::logging {

ScopedMessageFilter::ScopedMessageFilter() {
  auto& s = journal();
  const std::lock_guard lock(s.mutex);
  retainHandler(s);
}

ScopedMessageFilter::~ScopedMessageFilter() {
  auto& s = journal();
  const std::lock_guard lock(s.mutex);
  releaseHandler(s);
}

QString logDirPath() {
  const auto dir = journalPath::directory(heap::paths::dataDir());
  // The folder action must not suggest sharing a link to a personal file.
  if(journalPath::checked(dir, journalPath::Kind::Application).path.isEmpty() ||
     journalPath::checked(dir, journalPath::Kind::Recovery).path.isEmpty()) {
    return {};
  }
  return dir;
}

QString logFilePath() {
  return applicationLog(heap::paths::dataDir()).path;
}

void installFileLogger() {
  auto& s = journal();
  const std::lock_guard owner(s.lifecycle);
  if(s.writer) {
    return;
  }
  // Resolve the configured profile now. The worker must not re-read a
  // different data directory after a smoke run or during reinstallation.
  const QString profile = heap::paths::dataDir();
  s.writer.reset(QThread::create([profile] {
    writeJournal(profile);
  }));
  {
    const std::lock_guard lock(s.mutex);
    s.committed.clear();
    s.lost = 0;
    s.accepting = true;
    retainHandler(s);
  }
  s.writer->start(QThread::LowPriority);
}

void closeFileLogger() {
  auto& s = journal();
  const std::lock_guard owner(s.lifecycle);
  if(!s.writer) {
    return;
  }
  // Also filter warnings emitted by a failed file close or by QThread.
  s.stopWriter();
  const std::lock_guard lock(s.mutex);
  // If the OS could not start a thread at all, its mailbox was never
  // consumed. Account for it here instead of replaying it on reinstall.
  if(!s.incoming.empty()) {
    s.lost += s.incoming.entries.size();
    s.incoming = Batch{};
  }
  releaseHandler(s);
}

quint64 droppedMessageCount() {
  auto& s = journal();
  const std::lock_guard lock(s.mutex);
  return s.lost;
}

QString logTail(int maxBytes) {
  if(maxBytes <= 0) {
    return {};
  }
  auto& s = journal();
  Batch queued;
  Batch writing;
  QByteArray history;
  {
    const std::lock_guard lock(s.mutex);
    queued = s.incoming;
    writing = s.writing;
    history = s.committed.right(qMin<qsizetype>(maxBytes, kHistoryBytes) + 1);
  }
  QByteArray out;
  prependRecent(out, queued, maxBytes);
  prependRecent(out, writing, maxBytes);
  if(out.size() < maxBytes) {
    out.prepend(history);
  }
  if(out.size() > maxBytes) {
    const auto cut = out.indexOf('\n', out.size() - maxBytes - 1);
    if(cut < 0) {
      return {};
    }
    out.remove(0, cut + 1);
  }
  return QString::fromUtf8(out);
}

}  // namespace heap::logging
