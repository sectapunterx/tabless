#pragma once

#include "Models.h"

#include "cal/IcsCodec.h"

#include <QHash>
#include <QRegularExpression>
#include <QSet>
#include <QString>
#include <QUrl>
#include <QVector>

// A calendar heap reads from a link (APP-118): Outlook's "Publish calendar"
// ICS URL, or Google's / iCloud's secret address. The calendar there is the
// truth and heap only shows it, so its events are kept apart from the user's
// own by their id — "sub:<subscription>:<uid>" — and every write path refuses
// them. A refresh replaces the subscription's events wholesale: what the feed
// no longer carries was moved or cancelled over there.
namespace heap::cal {

inline QString subscriptionPrefix(const QString& subId) {
  return QStringLiteral("sub:") + subId + QLatin1Char(':');
}

inline bool isSubscriptionEventId(const QString& id) {
  return id.startsWith(QStringLiteral("sub:"));
}

// The subscription an event id belongs to, or empty for the user's own.
inline QString subscriptionOfEventId(const QString& id) {
  if(!isSubscriptionEventId(id)) {
    return {};
  }
  const qsizetype end = id.indexOf(QLatin1Char(':'), 4);
  return end < 0 ? QString() : id.mid(4, end - 4);
}

// webcal:// is how Outlook and Apple hand the link out; it is plain HTTPS.
// Anything that is not then http(s) is not a feed heap fetches.
inline QUrl subscriptionFetchUrl(const QString& link) {
  QString s = link.trimmed();
  if(s.startsWith(QStringLiteral("webcals://"), Qt::CaseInsensitive)) {
    s = QStringLiteral("https://") + s.mid(10);
  } else if(s.startsWith(QStringLiteral("webcal://"), Qt::CaseInsensitive)) {
    s = QStringLiteral("https://") + s.mid(9);
  }
  QUrl url(s, QUrl::StrictMode);
  if(!url.isValid() || url.host().isEmpty() || (url.scheme() != QStringLiteral("https") && url.scheme() != QStringLiteral("http"))) {
    return {};
  }
  return url;
}

// The events a fetched feed stands for, as subscription `subId`'s: ids and
// series links prefixed, the occurrences it cancels in a series it carries
// turned into exdates, and nothing attributed to a profile — a meeting shows
// whichever profile is open.
inline QVector<CalEvent> subscriptionEvents(const IcsImport& parsed, const QString& subId) {
  const QString prefix = subscriptionPrefix(subId);
  QVector<CalEvent> out;
  QHash<QString, qsizetype> masters;
  out.reserve(parsed.events.size());
  for(CalEvent e : parsed.events) {
    e.id = prefix + e.id;
    if(!e.masterId.isEmpty()) {
      e.masterId = prefix + e.masterId;
    } else {
      masters.insert(e.id, out.size());
    }
    e.profileId.clear();
    e.taskId.clear();
    out.append(e);
  }
  for(const IcsImport::Cancelled& c : parsed.cancelled) {
    const auto index = masters.value(prefix + c.masterId, -1);
    if(index < 0) {
      continue;
    }
    CalEvent& e = out[index];
    const auto host = detail::calAddress(detail::parseLine(e.invitation.value("organizer").toString()).value);
    const auto sender = detail::calAddress(detail::parseLine(c.organizer).value);
    if(c.sequence < e.invitation.value("sequence").toInt(-1) || (!host.isEmpty() && !sender.isEmpty() && host != sender)) {
      continue;
    }
    if(!c.date.isValid()) {
      masters.remove(e.id);
    } else if(!e.exdates.contains(c.date)) {
      e.exdates.append(c.date);
    }
  }
  // An override cannot outlive a cancelled or absent master in a feed.
  QVector<CalEvent> kept;
  kept.reserve(out.size());
  for(const CalEvent& e : out) {
    if(masters.contains(e.masterId.isEmpty() ? e.id : e.masterId)) {
      kept.append(e);
    }
  }
  return kept;
}

// My calendar addresses, from Settings → Calendar ("me@corp.local,
// me@old.corp") and, for a CalDAV calendar, its user when that is an address.
// Lower-case, without duplicates.
inline QStringList selfAddresses(const QString& setting, const QString& davUser = QString()) {
  QStringList out;
  const QStringList parts =
      (setting + QLatin1Char(' ') + davUser).split(QRegularExpression(QStringLiteral("[\\s,;]+")), Qt::SkipEmptyParts);
  for(QString p : parts) {
    p = p.trimmed().toLower();
    if(p.startsWith(QStringLiteral("mailto:"))) {
      p = p.mid(7);
    }
    if(p.contains(QLatin1Char('@')) && !out.contains(p)) {
      out << p;
    }
  }
  return out;
}

// A subscription's events without the meetings I declined, when they are
// hidden (Settings → Calendar, on by default): they do not show, ring or
// take a slot on the day.
inline QVector<CalEvent> withoutDeclined(const QVector<CalEvent>& events, bool hide) {
  if(!hide) {
    return events;
  }
  QVector<CalEvent> out;
  out.reserve(events.size());
  QSet<QString> declinedSeries;
  QHash<QString, QList<QDate>> declinedDates;
  for(const CalEvent& e : events) {
    if(e.response != QStringLiteral("declined")) {
      continue;
    }
    if(e.masterId.isEmpty()) {
      declinedSeries.insert(e.id);
    } else if(e.originalDate.isValid()) {
      declinedDates[e.masterId].append(e.originalDate);
    }
  }
  for(const CalEvent& e : events) {
    if(e.response == QStringLiteral("declined")) {
      continue;
    }
    CalEvent kept = e;
    // Removing an override alone would bring the master's occurrence back.
    for(const QDate& date : declinedDates.value(e.id)) {
      if(!kept.exdates.contains(date)) {
        kept.exdates.append(date);
      }
    }
    if(declinedSeries.contains(e.masterId)) {
      if(e.response.isEmpty()) {
        continue;  // no separate answer: inherits the series' decline
      }
      // A separately accepted occurrence must survive its hidden master.
      kept.masterId.clear();
      kept.originalDate = {};
      kept.rrule.clear();
    }
    out.append(kept);
  }
  return out;
}

}  // namespace heap::cal
