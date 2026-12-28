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

namespace heap::cal::google {

struct CalendarInfo {
  QString id;
  QString summary;
  QString backgroundColor;
  bool primary = false;
  bool writable = false;
};

struct SyncResult {
  bool ok = false;
  bool fullSyncRequired = false;  // HTTP 410 Gone: discard syncToken and re-fetch
  int httpStatus = 0;
  QString error;
  QString nextSyncToken;
  QString nextPageToken;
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

// True when GOOGLE_CLIENT_ID was supplied at build time (oauth-clients.local.cmake
// or environment). When false, the Google Calendar OAuth UI stays cleanly hidden.
bool oauthAvailable();

// Pure JSON helpers (unit-tested without network).
QVector<CalendarInfo> parseCalendarList(const QByteArray& json, bool* ok = nullptr);
SyncResult parseEventsPage(const QByteArray& json,
                           const QString& calendarId,
                           const QString& subId,
                           const QTimeZone& display = QTimeZone::systemTimeZone());
QByteArray eventToGoogleJson(const CalEvent& e, const QTimeZone& display = QTimeZone::systemTimeZone());
QByteArray rsvpPatchJson(const QString& selfEmail, const QString& response, const QVector<Attendee>& existing);

class GoogleCalendarClient : public QObject {
  Q_OBJECT
 public:
  explicit GoogleCalendarClient(QObject* parent = nullptr);

  void setBaseUrl(const QUrl& baseUrl);  // for tests / corporate proxy
  void listCalendars(const QString& accessToken);
  void fetchEvents(const QString& accessToken,
                   const QString& calendarId,
                   const QString& subId,
                   const QDateTime& from,
                   const QDateTime& to,
                   const QString& syncToken = {},
                   const QString& pageToken = {});
  void createEvent(const QString& accessToken, const QString& calendarId, const CalEvent& event);
  void updateEvent(const QString& accessToken, const QString& calendarId, const QString& remoteEventId, const CalEvent& event);
  void deleteEvent(const QString& accessToken, const QString& calendarId, const QString& remoteEventId, const QString& etag = {});
  void rsvpEvent(const QString& accessToken,
                 const QString& calendarId,
                 const QString& remoteEventId,
                 const QString& selfEmail,
                 const QString& response,
                 const QVector<Attendee>& existing);

 signals:
  void calendarsListed(bool ok, const QVector<heap::cal::google::CalendarInfo>& calendars, const QString& error);
  void eventsFetched(const heap::cal::google::SyncResult& result);
  void writeFinished(const heap::cal::google::WriteResult& result);

 private:
  QNetworkAccessManager* m_nam = nullptr;
  QUrl m_baseUrl{QStringLiteral("https://www.googleapis.com/calendar/v3")};
};

}  // namespace heap::cal::google

Q_DECLARE_METATYPE(heap::cal::google::CalendarInfo)
Q_DECLARE_METATYPE(heap::cal::google::SyncResult)
Q_DECLARE_METATYPE(heap::cal::google::WriteResult)
