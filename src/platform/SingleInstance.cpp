#include "platform/Brand.h"
#include "platform/SingleInstance.h"

#include <QCryptographicHash>
#include <QDeadlineTimer>
#include <QDir>
#include <QFileInfo>
#include <QLocalServer>
#include <QLocalSocket>
#include <QLockFile>
#include <QPointer>
#include <QThread>

#include <algorithm>
#include <utility>

#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace heap::platform {

namespace {
// How long a second launch keeps trying to reach the first one. Covers the
// window between the first process taking the lock and its server listening.
constexpr int kForwardWindowMs = 3000;
}  // namespace

SingleInstance::SingleInstance(const QString& dataDir, QObject* parent) : QObject(parent), m_dataDir(QDir(dataDir).absolutePath()) {
}

SingleInstance::~SingleInstance() = default;

QString SingleInstance::serverName(const QString& dataDir) {
  QString key = QDir::cleanPath(QDir(dataDir).absolutePath());
  // One folder by any of its names: an 8.3 short path, a junction or a
  // subst drive named a second instance otherwise (DATA-16).
  const QString canonical = QFileInfo(key).canonicalFilePath();
  if(!canonical.isEmpty()) {
    key = canonical;
  }
#ifdef Q_OS_WIN
  key = key.toLower();  // C:\Users and c:\users are one folder
#endif
  const QByteArray hash = QCryptographicHash::hash(key.toUtf8(), QCryptographicHash::Sha1).toHex().left(16);
  return QLatin1String(heap::brand::kName) + QLatin1Char('-') + QString::fromLatin1(hash);
}

SingleInstance::Result SingleInstance::acquire(const QByteArray& message, bool waitForHandlers) {
  m_waitForHandlers = waitForHandlers;
  QDir().mkpath(m_dataDir);
  m_lock = std::make_unique<QLockFile>(m_dataDir + QLatin1Char('/') + QLatin1String(heap::brand::kLockFile));
  // Never stale by age: a heap left open for a week still owns its data. A
  // lock whose process is gone (a crash) is still detected and taken over.
  m_lock->setStaleLockTime(0);
  if(m_lock->tryLock(0)) {
    listen();
    return Result::Primary;
  }
  if(m_lock->error() != QLockFile::LockFailedError) {
    // No permission to create the lock file (a read-only data dir): nothing to
    // coordinate with, and the storage banner reports the real problem.
    m_lock.reset();
    return Result::Primary;
  }
#ifdef Q_OS_WIN
  // The running instance may only take the foreground if the launching
  // process (which the user just started, so it owns the foreground) lets it.
  AllowSetForegroundWindow(ASFW_ANY);
#endif
  const QDeadlineTimer deadline(kForwardWindowMs);
  while(!deadline.hasExpired()) {
    bool dispatched = false;
    const auto ack = request(m_dataDir, message, kForwardWindowMs, &dispatched);
    if(dispatched) {
      m_lock.reset();
      // A late acknowledgement never justifies a second notification action
      // or a second toggle of the companion window.
      return ack && ack->trimmed() == "ok" ? Result::Forwarded : Result::Busy;
    }
    // A headless `tabless-cli` command holds the lock for a moment and never
    // listens: once it lets go, this is the window (DATA-10).
    if(m_lock->tryLock(0)) {
      listen();
      return Result::Primary;
    }
    QThread::msleep(100);
  }
  m_lock.reset();
  return Result::Busy;
}

bool SingleInstance::forwardOnly(const QString& dataDir, const QByteArray& message) {
#ifdef Q_OS_WIN
  AllowSetForegroundWindow(ASFW_ANY);
#endif
  const QDeadlineTimer deadline(kForwardWindowMs / 2);
  while(!deadline.hasExpired()) {
    bool dispatched = false;
    const auto ack = request(dataDir, message, kForwardWindowMs / 2, &dispatched);
    if(dispatched) {
      return ack && ack->trimmed() == "ok";
    }
    QThread::msleep(100);
  }
  return false;
}

bool SingleInstance::tryLock(bool* unavailable) {
  if(unavailable) {
    *unavailable = false;
  }
  QDir().mkpath(m_dataDir);
  m_lock = std::make_unique<QLockFile>(m_dataDir + QLatin1Char('/') + QLatin1String(heap::brand::kLockFile));
  m_lock->setStaleLockTime(0);
  if(m_lock->tryLock(0)) {
    return true;
  }
  if(unavailable) {
    *unavailable = m_lock->error() != QLockFile::LockFailedError;
  }
  m_lock.reset();
  return false;
}

bool SingleInstance::ownsLock() const {
  return m_lock && m_lock->isLocked();
}

void SingleInstance::declineRequests(QByteArray response) {
  m_declining = true;
  setRequestHandler([response = std::move(response)](const QByteArray&, const Reply& send) {
    send(response);
  });
}

void SingleInstance::setRequestHandler(RequestHandler handler) {
  m_requestHandler = std::move(handler);
  m_waitForHandlers = false;
  acceptPending();
}

std::optional<QByteArray> SingleInstance::request(const QString& dataDir, const QByteArray& line, int timeoutMs, bool* dispatched) {
  if(dispatched) {
    *dispatched = false;
  }
  QLocalSocket socket;
  socket.connectToServer(serverName(dataDir));
  if(!socket.waitForConnected(std::min(timeoutMs, 500))) {
    return std::nullopt;
  }
  QByteArray out = line;
  out.replace('\n', ' ');
  if(socket.write(out + '\n') != out.size() + 1) {
    return std::nullopt;
  }
  if(dispatched) {
    *dispatched = true;
  }
  if(socket.bytesToWrite() > 0 && !socket.waitForBytesWritten(timeoutMs)) {
    return std::nullopt;
  }
  const QDeadlineTimer deadline(timeoutMs);
  QByteArray reply;
  while(!reply.contains('\n') && !deadline.hasExpired()) {
    if(socket.bytesAvailable() == 0) {
      const int wait = static_cast<int>(std::max<qint64>(1, deadline.remainingTime()));
      if(!socket.waitForReadyRead(wait)) {
        // The window disconnects right after writing; what arrived first counts.
        reply += socket.readAll();
        break;
      }
    }
    reply += socket.readAll();
  }
  const qsizetype end = reply.indexOf('\n');
  if(end < 0) {
    return QByteArray();
  }
  return reply.left(end);
}

bool SingleInstance::listen() {
  const QString name = serverName(m_dataDir);
  // A crashed owner can leave its socket file behind on Unix. We hold the
  // lock, so whatever is listening under this name is not a live heap.
  QLocalServer::removeServer(name);
  m_server = new QLocalServer(this);
  m_server->setSocketOptions(QLocalServer::UserAccessOption);
  if(!m_server->listen(name)) {
    qWarning("single instance: cannot listen on %s: %s", qUtf8Printable(name), qUtf8Printable(m_server->errorString()));
    return false;
  }
  connect(m_server, &QLocalServer::newConnection, this, &SingleInstance::acceptPending);
  return true;
}

void SingleInstance::acceptPending() {
  // The server is listening while QML is still loading. Leave connections
  // queued until both handlers exist: a premature "ok" would lose a capture
  // or make a current client conclude that this is a pre-CLI window.
  if(!m_server || m_waitForHandlers) {
    return;
  }
  while(QLocalSocket* socket = m_server->nextPendingConnection()) {
    if(socket->state() != QLocalSocket::ConnectedState) {
      socket->deleteLater();
      continue;
    }
    connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
    const auto receive = [this, socket]() {
      if(!socket->canReadLine()) {
        return;
      }
      const QByteArray line = socket->readLine().trimmed();
      if((m_declining || line.startsWith('{')) && m_requestHandler) {
        // One command per connection. The CLI may exit before a background job finishes.
        disconnect(socket, &QLocalSocket::readyRead, this, nullptr);
        m_requestHandler(line, [peer = QPointer<QLocalSocket>(socket)](QByteArray reply) {
          if(!peer || peer->state() != QLocalSocket::ConnectedState) {
            return;
          }
          reply.replace('\n', ' ');
          peer->write(reply + '\n');
          peer->flush();
          peer->disconnectFromServer();
        });
        return;
      }
      socket->write("ok\n");
      socket->flush();
      socket->disconnectFromServer();
      emit messageReceived(line);
    };
    connect(socket, &QLocalSocket::readyRead, this, receive);
    receive();  // A line may already have arrived while the socket waited.
  }
}

}  // namespace heap::platform
