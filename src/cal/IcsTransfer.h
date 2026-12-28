#pragma once

#include "cal/IcsSubscription.h"
#include "cal/MeetingLinks.h"
#include "cal/Occurrences.h"
#include "text/LocaleFormat.h"

#include <QHash>
#include <QJsonArray>
#include <QRegularExpression>
#include <QSet>
#include <QUuid>
#include <QVariantMap>

#include <algorithm>

namespace heap::cal {

// Plan against a snapshot. Preview and commit use the same operation. Local
// ids address rows, while a file identifies a series by UID inside a profile.
struct IcsPlan {
  QVector<CalEvent> events;
  int imported = 0;
  int updated = 0;
  int skipped = 0;
  QStringList warnings;
  // A review can describe a changed field without exposing the full notes,
  // email addresses or a bearer link in a warning.
  QList<QPair<QString, QStringList>> changes;
};

inline IcsPlan planIcsImport(const IcsImport& parsed,
                             const QVector<CalEvent>& stored,
                             const QString& profile,
                             const QString& uidDomain,
                             const QString& stale,
                             const QString& ambiguous,
                             const QString& detached,
                             const QString& language = QStringLiteral("en"),
                             bool twelveHour = false) {
  IcsPlan plan{stored, 0, 0, parsed.skipped, parsed.warnings, {}};
  QHash<QString, int> rows;
  QHash<QString, QString> roots;
  QHash<QString, QList<int>> exceptions;
  QSet<QString> removed;
  const auto key = [](const QString& id, const QDate& d) {
    return id + QLatin1Char('|') + d.toString(Qt::ISODate);
  };
  const auto localUid = [&](QString uid) {
    if(uid.endsWith(QLatin1Char('@') + uidDomain, Qt::CaseInsensitive)) {
      uid.chop(uidDomain.size() + 1);
    }
    return uid;
  };
  const auto seq = [](const CalEvent& e) {
    return e.invitation.value("sequence").toInt(-1);
  };
  for(int i = 0; i < stored.size(); ++i) {
    const CalEvent& e = stored.at(i);
    rows.insert(e.id, i);
    if(e.profileId != profile || isSubscriptionEventId(e.id)) {
      continue;
    }
    if(!e.masterId.isEmpty()) {
      exceptions[key(e.masterId, e.originalDate)].append(i);
      continue;
    }
    const QString uid = localUid(e.invitation.value("uid").toString(e.id));
    roots.insert(uid, roots.contains(uid) ? QString() : e.id);
  }
  const auto allocate = [&](const QString& preferred) {
    if(!preferred.isEmpty() && !isSubscriptionEventId(preferred) && !rows.contains(preferred)) {
      return preferred;
    }
    return QStringLiteral("ev-") + QUuid::createUuid().toString(QUuid::WithoutBraces);
  };
  const auto skip = [&](const QString& why, const QString& uid) {
    ++plan.skipped;
    plan.warnings << why.arg(uid);
  };
  // The parser gives duplicate rows unique local IDs. The source identity
  // is still UID plus RECURRENCE-ID. Reject a conflicting revision as a
  // group, before any master or exception has been applied.
  const auto sourceUid = [&localUid](const CalEvent& event) {
    return event.masterId.isEmpty() ? localUid(event.invitation.value("uid").toString(event.id)) : event.masterId;
  };
  const auto organizer = [](const CalEvent& event) {
    return detail::calAddress(detail::parseLine(event.invitation.value("organizer").toString()).value);
  };
  QHash<QString, QString> organizers;
  QHash<QString, qsizetype> revisions;
  QSet<QString> conflicted = parsed.unsafeSeries;
  QSet<qsizetype> redundant;
  for(qsizetype i = 0; i < parsed.events.size(); ++i) {
    const auto& event = parsed.events.at(i);
    const auto uid = sourceUid(event);
    const auto host = organizer(event);
    if(!host.isEmpty()) {
      if(organizers.contains(uid) && organizers.value(uid) != host) {
        conflicted.insert(uid);
      }
      organizers.insert(uid, host);
    }
    const auto identity = key(uid, event.originalDate);
    const auto previous = revisions.value(identity, -1);
    if(previous < 0) {
      revisions.insert(identity, i);
      continue;
    }
    auto prior = parsed.events.at(previous);
    prior.id = event.id;
    if(seq(prior) == seq(event) && prior != event) {
      conflicted.insert(uid);
    } else if(seq(prior) < seq(event)) {
      redundant.insert(previous);
      revisions.insert(identity, i);
    } else {
      redundant.insert(i);
    }
  }
  // Process masters first even if the file puts its exceptions first.
  QSet<QString> ignored;
  for(const bool overrideOnly : {false, true}) {
    for(qsizetype i = 0; i < parsed.events.size(); ++i) {
      auto e = parsed.events.at(i);
      if(overrideOnly != !e.masterId.isEmpty()) {
        continue;
      }
      const QString uid = sourceUid(e);
      if(conflicted.contains(uid)) {
        skip(ambiguous, e.title + " · " + uid);
        continue;
      }
      if(redundant.contains(i)) {
        ++plan.skipped;
        continue;
      }
      int row = -1;
      if(roots.contains(uid) && roots.value(uid).isEmpty()) {
        skip(ambiguous, uid);
        continue;
      }
      if(overrideOnly) {
        if(!roots.contains(uid) || ignored.contains(uid)) {
          skip(ambiguous, uid);
          continue;
        }
        e.masterId = roots.value(uid);
        const CalEvent& master = plan.events.at(rows.value(e.masterId));
        const auto instant = QDateTime::fromString(e.invitation.take("occurrenceUtc").toString(), Qt::ISODate);
        const auto zone = zoneOf(master);
        if(instant.isValid() && zone.isValid()) {
          e.originalDate = instant.toTimeZone(zone).date();
        }
        if(!organizer(master).isEmpty() && !organizer(e).isEmpty() && organizer(master) != organizer(e)) {
          skip(ambiguous, e.title);
          continue;
        }
        if(master.invitation.value("cancelled").toBool() || (master.exdates.contains(e.originalDate) && seq(e) <= seq(master))) {
          skip(stale, e.title);
          continue;
        }
        const QList<int> matches = exceptions.value(key(e.masterId, e.originalDate));
        if(!matches.isEmpty()) {
          row = matches.first();
          // Fold identical historical duplicates only. Never erase two
          // independently edited records to resolve a name collision.
          bool same = true;
          for(const int match : matches) {
            CalEvent other = plan.events.at(match);
            other.id = plan.events.at(row).id;
            if(other != plan.events.at(row)) {
              same = false;
              break;
            }
          }
          if(!same) {
            skip(ambiguous, e.title);
            continue;
          }
          for(const int match : matches) {
            if(match != row) {
              removed.insert(plan.events.at(match).id);
            }
          }
        }
      } else if(roots.contains(uid)) {
        row = rows.value(roots.value(uid));
      }
      if(row >= 0) {
        const CalEvent& old = plan.events.at(row);
        if(!organizer(old).isEmpty() && !organizer(e).isEmpty() && organizer(old) != organizer(e)) {
          skip(ambiguous, e.title);
          ignored.insert(uid);
          continue;
        }
        if(seq(e) < seq(old) || (seq(e) == seq(old) && old.invitation.value("cancelled").toBool())) {
          skip(stale, e.title);
          ignored.insert(uid);
          continue;
        }
        if(old.title != e.title || old.date != e.date || old.start != e.start || old.end != e.end || old.tz != e.tz ||
           old.endDate != e.endDate || old.allDay != e.allDay) {
          const auto display = [&language, twelveHour](const CalEvent& ev) {
            const auto v = localized(ev, QTimeZone::systemTimeZone());
            const auto style = QStringLiteral("dayMonthYear");
            const auto start = heap::text::formatDate(v.date, style, language);
            const auto end = v.endDate > v.date ? heap::text::formatDate(v.endDate, style, language) : QString();
            if(v.allDay) {
              return v.title + " · " + start + (end.isEmpty() ? QString() : "–" + end);
            }
            return v.title + " · " + start + " " + heap::text::formatHour(v.start, twelveHour) + "–" +
                   (end.isEmpty() ? QString() : end + " ") + heap::text::formatHour(v.end, twelveHour);
          };
          plan.warnings << display(old) + " → " + display(e);
        }
        e.id = old.id;
        e.taskId = old.taskId;
        e.extra = old.extra;
        if(e.type == QLatin1String("sync") && !old.type.isEmpty()) {
          e.type = old.type;
        }
        if(e.attendees.isEmpty()) {
          e.attendees = old.attendees;
          for(const QString& field : {QStringLiteral("guests"), QStringLiteral("names")}) {
            if(old.invitation.contains(field)) {
              e.invitation.insert(field, old.invitation.value(field));
            }
          }
        }
        if(!e.invitation.contains("organizer") && old.invitation.contains("organizer")) {
          e.invitation["organizer"] = old.invitation.value("organizer");
        }
        // An updated invitation may move the call from CONFERENCE to a
        // recognized URL in the body. Do not retain a stale higher-priority
        // link when the new invitation names a different room.
        const auto incomingCall = meetingLink(e);
        if(e.context.isEmpty()) {
          e.context = old.context;
        }
        if(e.notes.isEmpty()) {
          e.notes = old.notes;
        }
        if(e.url.isEmpty() && (incomingCall.isEmpty() || firstMeetingUrl(old.url, {}).isEmpty())) {
          e.url = old.url;
        }
        if(e.location.isEmpty()) {
          e.location = old.location;
        }
        if(e.conferenceUrl.isEmpty() && incomingCall.isEmpty()) {
          e.conferenceUrl = old.conferenceUrl;
        } else if(!incomingCall.isEmpty() && meetingLink(e) != incomingCall) {
          e.conferenceUrl = incomingCall;
        }
        if(e.reminderMinutes == CalEvent::kReminderDefault) {
          e.reminderMinutes = old.reminderMinutes;
        }
        if(!e.rrule.isEmpty() && seq(e) == seq(old)) {
          for(const QDate& d : old.exdates) {
            if(!e.exdates.contains(d)) {
              e.exdates.append(d);
            }
          }
        }
        QStringList changed;
        if(old.notes != e.notes || old.context != e.context) {
          changed << "agenda";
        }
        if(old.location != e.location || old.url != e.url || meetingLink(old) != meetingLink(e)) {
          changed << "room";
        }
        if(old.attendees != e.attendees || old.invitation.value("guests") != e.invitation.value("guests") || old.response != e.response ||
           organizer(old) != organizer(e)) {
          changed << "guests";
        }
        if(old.rrule != e.rrule || old.exdates != e.exdates) {
          changed << "repeat";
        }
        if(old.reminderMinutes != e.reminderMinutes || old.transparency != e.transparency) {
          changed << "alert";
        }
        if(!changed.isEmpty()) {
          plan.changes.append(qMakePair(e.title, changed));
        }
        ++plan.updated;
      } else {
        const QString preferred = e.id;
        e.id = allocate(preferred);
        if(e.id != preferred) {
          plan.warnings << detached.arg(e.title);
        }
        row = static_cast<int>(plan.events.size());
        rows.insert(e.id, row);
        plan.events.append(CalEvent{});
        ++plan.imported;
      }
      e.profileId = profile;
      if(overrideOnly) {
        exceptions.insert(key(e.masterId, e.originalDate), {row});
        CalEvent& master = plan.events[rows.value(e.masterId)];
        master.exdates.removeAll(e.originalDate);
      } else {
        roots.insert(uid, e.id);
      }
      plan.events[row] = e;
    }
  }
  for(auto c : parsed.cancelled) {
    if(!c.date.isValid()) {
      // The parser counts cancelled masters as skipped for read-only feeds.
      --plan.skipped;
    }
    const QString id = roots.value(c.masterId);
    if(id.isEmpty() || conflicted.contains(c.masterId)) {
      skip(ambiguous, c.masterId);
      continue;
    }
    CalEvent& master = plan.events[rows.value(id)];
    const auto host = detail::calAddress(detail::parseLine(master.invitation.value("organizer").toString()).value);
    const auto sender = detail::calAddress(detail::parseLine(c.organizer).value);
    if(!host.isEmpty() && !sender.isEmpty() && host != sender) {
      skip(ambiguous, master.title);
      continue;
    }
    const auto zone = zoneOf(master);
    if(c.instant.isValid() && zone.isValid()) {
      c.date = c.instant.toTimeZone(zone).date();
    }
    if(c.sequence < seq(master)) {
      skip(stale, master.title);
      continue;
    }
    const QList<int> affected = exceptions.value(key(id, c.date));
    if(std::any_of(affected.cbegin(), affected.cend(), [&](int i) {
         return seq(plan.events.at(i)) > c.sequence;
       })) {
      skip(stale, master.title);
      continue;
    }
    if(c.sequence >= 0) {
      master.invitation["sequence"] = c.sequence;
    }
    if(!c.date.isValid()) {
      master.invitation["cancelled"] = true;
    } else {
      for(const int i : affected) {
        removed.insert(plan.events.at(i).id);
      }
      if(!master.exdates.contains(c.date)) {
        master.exdates.append(c.date);
        std::sort(master.exdates.begin(), master.exdates.end());
      }
    }
    const auto suffix = c.date.isValid() ? " · " + heap::text::formatDate(c.date, "dayMonthYear", language) : QString();
    plan.changes.append(qMakePair(master.title + suffix, QStringList{"cancel"}));
    ++plan.updated;
  }
  if(!removed.isEmpty()) {
    plan.events.removeIf([&](const CalEvent& e) {
      return removed.contains(e.id);
    });
  }
  return plan;
}

// No dates means the explicit whole-calendar option. A broken or very
// large range never widens the disclosure or silently clips a long series.
inline bool validCalendarRange(const QVariantMap& options) {
  if(!options.contains("from") && !options.contains("to")) {
    return true;
  }
  const auto from = options.value("from").toDate();
  const auto to = options.value("to").toDate();
  return from.isValid() && to.isValid() && from <= to && from.daysTo(to) <= kMaxExpandDays;
}

inline QVector<CalEvent> exportCalendar(const QVector<CalEvent>& stored, const QString& profile, const QVariantMap& options) {
  if(!validCalendarRange(options)) {
    return {};
  }
  const bool local = options.value("local", true).toBool();
  const bool all = options.value("allProfiles").toBool();
  const bool details = options.value("details", options.isEmpty()).toBool();
  const auto selectedIds = options.value("subscriptionIds").toStringList();
  QSet<QString> roots;
  QHash<QString, int> uidCount;
  for(const CalEvent& event : stored) {
    if(!event.masterId.isEmpty() || event.invitation.value("cancelled").toBool()) {
      continue;
    }
    const auto source = subscriptionOfEventId(event.id);
    if(isSubscriptionEventId(event.id) ? (!source.isEmpty() && selectedIds.contains(source))
                                       : (local && (all || event.profileId == profile))) {
      roots.insert(event.id);
      ++uidCount[event.invitation.value("uid").toString(event.id)];
    }
  }
  // UIDs from shared calendars and even override ids can contain a private
  // mailbox or a source path. Redacted snapshots also mask addresses or a
  // pasted join link in the title, not only the dedicated properties.
  static const QRegularExpression link(
      QStringLiteral(R"((?:\b[a-z][a-z0-9+.-]*://|\b(?:mailto:|www\.))\S+|(?<![^\s@<>])[^\s@<>]+@[^\s@<>]+)"),
      QRegularExpression::CaseInsensitiveOption);
  const auto copyId = [](const QString& id) {
    return QStringLiteral("copy-") +
           QString::fromLatin1(QCryptographicHash::hash(id.toUtf8(), QCryptographicHash::Sha256).toHex().left(32));
  };
  QHash<QString, QString> aliases;
  for(const auto& event : stored) {
    if(roots.contains(event.id) &&
       (!details || isSubscriptionEventId(event.id) || uidCount.value(event.invitation.value("uid").toString(event.id)) > 1)) {
      aliases[event.id] = copyId(event.id);
    }
  }

  QVector<CalEvent> picked;
  for(CalEvent event : stored) {
    const auto master = event.masterId.isEmpty() ? event.id : event.masterId;
    if(!roots.contains(master) || event.invitation.value("cancelled").toBool()) {
      continue;
    }
    if(aliases.contains(master)) {
      event.invitation.remove("uid");
      event.id = event.masterId.isEmpty() ? aliases.value(master) : copyId(event.id);
      if(!event.masterId.isEmpty()) {
        event.masterId = aliases.value(master);
      }
    }
    if(!details) {
      event.title.replace(link, QStringLiteral("…"));
      event.attendees.clear();
      event.notes.clear();
      event.location.clear();
      event.context.clear();
      event.url.clear();
      event.conferenceUrl.clear();
      event.invitation = {};
      event.reminderMinutes = CalEvent::kReminderOff;
    }
    picked.append(event);
  }
  if(!options.contains("from")) {
    return picked;
  }

  // A range is a snapshot of individual occurrences. Use the original
  // occurrence key so moving an exception does not duplicate it on reimport.
  QVector<CalEvent> selected;
  for(const auto& occurrence : expandEvents(picked, options.value("from").toDate(), options.value("to").toDate())) {
    CalEvent event = occurrence.event;
    event.id = (event.masterId.isEmpty() ? event.id : event.masterId) + QLatin1Char('-') +
               occurrence.occurrenceDate.toString(QStringLiteral("yyyyMMdd"));
    event.invitation.remove("uid");
    event.rrule.clear();
    event.masterId.clear();
    event.originalDate = {};
    event.exdates.clear();
    selected.append(event);
  }
  return selected;
}

}  // namespace heap::cal
