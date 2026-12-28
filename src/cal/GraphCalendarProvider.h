#pragma once

#include "Models.h"

#include <QByteArray>
#include <QDateTime>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimeZone>
#include <QUrl>
#include <QVector>

class QNetworkAccessManager;

namespace heap::cal::graph {

struct CalendarInfo {
  QString id;
  QString name;
  QString color;
  bool isDefault = false;
  bool canEdit = false;
};

struct SyncResult {
  bool ok = false;
  bool fullSyncRequired = false;  // HTTP 410 Gone: discard deltaLink and re-fetch
  int httpStatus = 0;
  QString error;
  QString deltaLink;
  QString nextLink;
  QVector<CalEvent> events;
  QStringList deletedIds;
};

struct WriteResult {
  bool ok = false;
  int httpStatus = 0;
  QString error;
  QString etag;
  QString eventId;
  CalEvent event;
};

// True when MICROSOFT_CLIENT_ID was supplied at build time (oauth-clients.local.cmake
// or environment). When false, the Microsoft Graph OAuth UI stays cleanly hidden.
bool oauthAvailable();

// Pure JSON helpers (unit-tested without network).
QVector<CalendarInfo> parseCalendarList(const QByteArray& json, bool* ok = nullptr);
SyncResult parseEventsDelta(const QByteArray& json,
                            const QString& calendarId,
                            const QString& subId,
                            const QTimeZone& display = QTimeZone::systemTimeZone());
QByteArray eventToGraphJson(const CalEvent& e, const QTimeZone& display = QTimeZone::systemTimeZone());
QString rsvpActionPath(const QString& response);  // "accept" / "tentativelyAccept" / "decline"

class GraphCalendarClient : public QObject {
  Q_OBJECT
 public:
  explicit GraphCalendarClient(QObject* parent = nullptr);

  void setBaseUrl(const QUrl& baseUrl);  // for tests / sovereign cloud / proxy
  void listCalendars(const QString& accessToken);
  void fetchEvents(const QString& accessToken,
                   const QString& calendarId,
                   const QString& subId,
                   const QDateTime& from,
                   const QDateTime& to,
                   const QString& deltaOrNextLink = {});
  void createEvent(const QString& accessToken, const QString& calendarId, const CalEvent& event);
  void updateEvent(const QString& accessToken, const QString& calendarId, const QString& remoteEventId, const CalEvent& event);
  void deleteEvent(const QString& accessToken, const QString& calendarId, const QString& remoteEventId);
  void rsvpEvent(const QString& accessToken,
                 const QString& remoteEventId,
                 const QString& response,
                 const QString& comment = {},
                 bool sendResponse = true);

 signals:
  void calendarsListed(bool ok, const QVector<heap::cal::graph::CalendarInfo>& calendars, const QString& error);
  void eventsFetched(const heap::cal::graph::SyncResult& result);
  void writeFinished(const heap::cal::graph::WriteResult& result);

 private:
  QNetworkAccessManager* m_nam = nullptr;
  QUrl m_baseUrl{QStringLiteral("https://graph.microsoft.com/v1.0")};
};

}  // namespace heap::cal::graph

Q_DECLARE_METATYPE(heap::cal::graph::CalendarInfo)
Q_DECLARE_METATYPE(heap::cal::graph::SyncResult)
Q_DECLARE_METATYPE(heap::cal::graph::WriteResult)
