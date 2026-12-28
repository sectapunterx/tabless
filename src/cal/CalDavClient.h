#pragma once

#include "cal/CalDav.h"

#include <QDateTime>
#include <QHash>
#include <QList>
#include <QObject>
#include <QString>
#include <QUrl>
#include <QVector>

#include <functional>

class QNetworkAccessManager;
class QNetworkReply;

namespace heap::cal::dav {

// What one read of a CalDAV address gave.
struct FetchResult {
  bool ok = false;
  // Why not, for the subscription's status line: "auth", "plainHttp",
  // "crossOrigin", "notCalDav", "invalidData", "noCalendars", "tooBig",
  // "HTTP <n>" or the network error.
  QString error;
  int httpStatus = 0;
  QString host;
  QString user;
  // The calendars found, to skip discovery next time.
  QList<QUrl> calendars;
  QVector<CalendarInfo> calendarInfos;
  // Updated collection sync tokens (keyed by calendar URL string) for incremental sync.
  QHash<QString, QString> syncTokens;
  // True when `results` only contains deltas since the supplied sync tokens.
  bool incremental = false;
  // Hrefs reported as deleted (404) during an incremental sync-collection.
  QStringList deletedHrefs;
  QVector<Response> results;
};

struct WriteResult {
  bool ok = false;
  int httpStatus = 0;
  QString error;
  QString etag;
  QByteArray body;  // populated for getEvent()
  QUrl url;
};

// One read or write against a CalDAV server.
// Requests go through heap::net::Network (Settings -> Network).
// The password is given to the server only when it asks, only over https or
// to this computer, and only on the origin of `address`.
class CalDavClient : public QObject {
  Q_OBJECT
 public:
  explicit CalDavClient(QObject* parent = nullptr);

  void fetch(const QUrl& address,
             const QString& user,
             const QString& password,
             const QDateTime& from,
             const QDateTime& to,
             const QList<QUrl>& known = {},
             const QHash<QString, QString>& syncTokens = {});

  // Opt-in write-back operations (only call when the user enables write-back).
  void getEvent(const QUrl& origin, const QUrl& eventUrl, const QString& user, const QString& password);
  void putEvent(const QUrl& origin,
                const QUrl& eventUrl,
                const QByteArray& icsBody,
                const QString& etag,
                const QString& user,
                const QString& password);
  void deleteEvent(const QUrl& origin,
                   const QUrl& eventUrl,
                   const QString& etag,
                   const QString& user,
                   const QString& password);

  static constexpr qint64 kMaxBytes = 20LL * 1024 * 1024;
  static constexpr int kMaxHops = 4;  // address -> principal -> home -> calendars

 signals:
  void finished(const heap::cal::dav::FetchResult& result);
  void writeFinished(const heap::cal::dav::WriteResult& result);

 private:
  using Done = std::function<void(int status, const QByteArray& body, const QUrl& finalUrl, const QString& etag)>;
  void send(const QByteArray& verb,
            const QUrl& url,
            int depth,
            const QByteArray& body,
            const Done& done,
            int redirects = 0,
            const QByteArray& contentType = QByteArrayLiteral("application/xml; charset=utf-8"),
            const QString& ifMatch = {});
  void discover(const QUrl& url, int hops);
  void listHome(const QUrl& home);
  void queryNext();
  void queryFull(const QUrl& cal);
  void queryIncremental(const QUrl& cal, const QString& token);
  void finish(bool ok, const QString& error = {});
  void finishWrite(bool ok, int status, const QString& error, const QString& etag = {}, const QByteArray& body = {}, const QUrl& url = {});

  QNetworkAccessManager* m_nam = nullptr;
  QUrl m_address;
  QString m_user;
  QString m_password;
  QDateTime m_from;
  QDateTime m_to;
  QList<QUrl> m_pending;
  QHash<QString, QString> m_inSyncTokens;
  FetchResult m_result;
  qint64 m_bytes = 0;
  bool m_done = false;
  bool m_writeMode = false;
};

}  // namespace heap::cal::dav

Q_DECLARE_METATYPE(heap::cal::dav::FetchResult)
Q_DECLARE_METATYPE(heap::cal::dav::WriteResult)
