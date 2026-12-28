#pragma once

#include "cal/CalDav.h"

#include <QDateTime>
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
  // Why not, for the subscription's status line: "auth" (the server refused
  // the user and password), "plainHttp" (a password over plain http to
  // another host), "crossOrigin" (the server pointed at another host),
  // "notCalDav", "invalidData", "noCalendars", "tooBig", "HTTP <n>" or the network error.
  QString error;
  int httpStatus = 0;  // the last answer's, for the feature gate
  QString host;
  QString user;  // as given, so the caller can read my answer by it
  // The calendars found, to skip discovery next time.
  QList<QUrl> calendars;
  QVector<Response> results;
};

// One read: discovery when `known` is empty, then a calendar-query on each
// calendar. Requests go through heap::net::Network (Settings → Network).
// The password is given to the server only when it asks, only over https or
// to this computer, and only on the origin of `address`: nothing is asked of
// another. Answers `finished` once; deletes nothing.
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
             bool discoverWrites = false);

  // One confirmed action. No redirects, retries or blind replacements.
  void submit(const QUrl& address,
              const QString& user,
              const QString& password,
              const QVariantMap& target,
              const QString& action,
              const QDateTime& localStart);

  static constexpr qint64 kMaxBytes = 20LL * 1024 * 1024;
  static constexpr int kMaxHops = 4;  // address → principal → home → calendars

 signals:
  void finished(const heap::cal::dav::FetchResult& result);

 private:
  using Done = std::function<void(int status, const QByteArray& body, const QUrl& finalUrl)>;
  void send(const QByteArray& verb,
            const QUrl& url,
            int depth,
            const QByteArray& body,
            const Done& done,
            int redirects = 0,
            bool challenged = false,
            bool basic = false);
  void discover(const QUrl& url, int hops);
  void listHome(const QUrl& home);
  void queryNext();
  void discoverScheduling(const QUrl& cal, const QUrl& principal, qsizetype first);
  void finish(bool ok, const QString& error = {});

  QNetworkAccessManager* m_nam = nullptr;
  QUrl m_address;
  QString m_user;
  QString m_password;
  QDateTime m_from;
  QDateTime m_to;
  QList<QUrl> m_pending;
  FetchResult m_result;
  qint64 m_bytes = 0;
  bool m_done = false;
  bool m_discoverWrites = false;
  bool m_autoSchedule = false;
  bool m_writing = false;
  QByteArray m_ifMatch;
  QString m_etag;
};

}  // namespace heap::cal::dav

Q_DECLARE_METATYPE(heap::cal::dav::FetchResult)
