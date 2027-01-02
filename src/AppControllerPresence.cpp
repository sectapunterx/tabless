// heap staying around: start at login (APP-154) and reminders with buttons
// that put them off or open what they are about (APP-155).
#include "AppController.h"

#include "board/ColumnCategory.h"
#include "cal/EventClamp.h"
#include "cal/Occurrences.h"
#include "cal/OutlookDesktop.h"
#include "cal/Reminders.h"
#include "local/DisplayDates.h"
#include "local/Effective.h"
#include "notify/NotificationCenter.h"
#include "people/PingTime.h"
#include "platform/Autostart.h"
#include "platform/BuildInfo.h"
#include "platform/GlobalHotkey.h"
#include "platform/Paths.h"
#include "text/LocaleFormat.h"

#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QTextBoundaryFinder>

#include <algorithm>

QVariantMap AppController::autostartState() const {
  namespace as = heap::platform::autostart;
  const as::Entry entry = as::read();
  const QVariantMap sys = settingsMap().value(QStringLiteral("system")).toMap();
  QVariantMap out;
  out[QStringLiteral("supported")] = as::supported();
  out[QStringLiteral("enabled")] = entry.enabled;
  out[QStringLiteral("minimized")] = entry.enabled ? entry.minimized : sys.value(QStringLiteral("startMinimized"), false).toBool();
  return out;
}

bool AppController::setAutostart(bool enabled, bool minimized) {
  namespace as = heap::platform::autostart;
  const bool ok = as::write(enabled, minimized);
  if(!ok) {
    emit toast(tr_("settings.system.startAtLogin.failed"), QStringLiteral("error"));
  }

  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject sys = root.value(QStringLiteral("system")).toObject();
  sys[QStringLiteral("startAtLogin")] = as::read().enabled;
  sys[QStringLiteral("startMinimized")] = minimized;
  // A login start is pointless if the first close quits heap again; only an
  // unanswered question is answered here, never the user's own "quit".
  if(enabled && ok && !sys.contains(QStringLiteral("closeToTray"))) {
    sys[QStringLiteral("closeToTray")] = true;
  }
  root[QStringLiteral("system")] = sys;
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  return ok;
}

// ── Reminder buttons (APP-155) ──────────────────────────────────────

namespace {

// A meeting or the standup is an appointment: it has a day to open, not a task.
bool isAppointment(const QString& kind) {
  return kind == QStringLiteral("meeting") || kind == QStringLiteral("standup");
}

// QAction outlives the model snapshot the user saw. Keep a reproducible
// address, including a timer restart on the very same task.
QString timerAction(const QVariantMap& timer) {
  const QJsonArray target{
      timer.value("profileId").toString(), timer.value("id").toString(), timer.value("startedAt").toDateTime().toMSecsSinceEpoch()};
  return QStringLiteral("stopTimer:") + QString::fromUtf8(QJsonDocument(target).toJson(QJsonDocument::Compact));
}

QString dndAction(const QDateTime& until, const QDateTime& now) {
  return until.isValid() && now < until ? QStringLiteral("dnd:off:%1").arg(until.toMSecsSinceEpoch()) : QStringLiteral("dnd:on");
}

QString shortTrayTitle(const QString& raw) {
  QString title = raw.simplified();
  if(title.size() <= 22) {
    return title;
  }
  QTextBoundaryFinder boundary(QTextBoundaryFinder::Grapheme, title);
  for(int n = 0; n < 21; ++n) {
    if(boundary.toNextBoundary() < 0) {
      return title;
    }
  }
  const auto cut = boundary.position();
  const auto next = boundary.toNextBoundary();
  return next >= 0 && next < title.size() ? title.left(cut).trimmed() + QChar(0x2026) : title;
}

}  // namespace

bool AppController::trayAvailable() const {
  return m_notifier && m_notifier->trayAvailable();
}

void AppController::refreshTray() {
  // Notification delivery is independent of whether the desktop has
  // a tray. Do not expand a day's calendar for a menu nobody can open.
  if(!trayAvailable()) {
    return;
  }
  QString tip;
  QVector<heap::notify::NotificationCenter::TrayItem> items;
  for(const QVariant& v : trayItemsAt(QDateTime::currentDateTime(), &tip)) {
    const QVariantMap m = v.toMap();
    items.append({m.value(QStringLiteral("action")).toString(),
                  m.value(QStringLiteral("text")).toString(),
                  m.value(QStringLiteral("hint")).toString(),
                  m.value(QStringLiteral("enabled")).toBool()});
  }
  m_notifier->setTrayMenu(QStringLiteral("Tabless"), items);
  m_notifier->setTrayToolTip(tip);
}

QVariantList AppController::trayMenuItems() {
  return trayItemsAt(QDateTime::currentDateTime(), nullptr);
}

QVariantList AppController::trayItemsAt(const QDateTime& now, QString* tooltip) {
  using Item = heap::notify::NotificationCenter::TrayItem;
  QVector<Item> items;
  const auto hint = [this](int id) {
    return m_globalHotkey && m_globalHotkey->isRegistered(id) ? shortcutText(globalHotkeyAction(id)) : QString();
  };
  const QString captureKey = hint(HotkeyQuickCapture);
  items.append({QStringLiteral("companion"), tr_("tray.companion"), hint(HotkeyCompanion), true});
  items.append({QStringLiteral("capture"), tr_("tray.newTask"), captureKey, true});
  items.append({QStringLiteral("note"), tr_("tray.quickNote"), hint(HotkeyQuickCaptureNotes), true});
  const QVariantMap timer = runningTimer();
  QString timerText;
  if(!timer.isEmpty()) {
    const auto secs = timer.value(QStringLiteral("seconds")).toLongLong();
    timerText = QStringLiteral("%1:%2").arg(secs / 3600).arg((secs / 60) % 60, 2, 10, QLatin1Char('0'));
    QString title = shortTrayTitle(timer.value(QStringLiteral("title")).toString());
    if(!timer.value("profile").toString().isEmpty()) {
      title.prepend(shortTrayTitle(timer.value("profile").toString()) + QStringLiteral(" · "));
    }
    timerText += QStringLiteral("  ") + title;
  }
  // An active meeting takes precedence. Keep the original day of a moved
  // occurrence so the editor opens the chosen instance, not its series.
  QString next;
  QString meetingAction;
  {
    const QDate today = now.date();
    const double h = now.time().hour() + (now.time().minute() / 60.0);
    double best = 25;
    const auto occurrences = heap::cal::expandEvents(m_events.items(), today, today);
    const CalEvent* meeting = nullptr;
    for(const auto& occurrence : occurrences) {
      const auto& e = occurrence.event;
      if(e.date == today && e.end > h && e.start < best && heap::cal::isMeeting(e)) {
        best = e.start;
        meeting = &e;
      }
    }
    if(meeting) {
      const auto& e = *meeting;
      const QString label = heap::text::formatTime(heap::cal::hourToTime(e.start), twelveHourClock()) + QStringLiteral(" · ") +
                            (e.title.trimmed().isEmpty() ? tr_("event.newDefault") : e.title.simplified());
      next = tr_(e.start <= h ? "tray.ongoing" : "tray.next").arg(label);
      const auto day = e.originalDate.isValid() ? e.originalDate : e.date;
      const QJsonArray target{m_activeProfileId, e.id, day.toString(Qt::ISODate)};
      meetingAction = QStringLiteral("next:") + QString::fromUtf8(QJsonDocument(target).toJson(QJsonDocument::Compact));
    }
  }
  if(!timer.isEmpty() || !next.isEmpty()) {
    items.append(Item{});
    if(!timer.isEmpty()) {
      items.append({QStringLiteral("stopTimer"), tr_(QStringLiteral("tray.stopTimer")), timerText, true});
    }
    if(!next.isEmpty()) {
      items.append({meetingAction, next, {}, true});
    }
  }
  items.append(Item{});
  items.append({QStringLiteral("open"), tr_(QStringLiteral("tray.open")), {}, true});
  // One "do not disturb": notifications.dndUntil, the one Settings writes.
  const QDateTime dndUntil = QDateTime::fromString(
      settingsMap().value(QStringLiteral("notifications")).toMap().value(QStringLiteral("dndUntil")).toString(), Qt::ISODate);
  const bool muted = dndUntil.isValid() && now < dndUntil;
  const auto localUntil = dndUntil.toLocalTime();
  QString untilText;
  if(muted) {
    untilText = localUntil.date() == now.date() ? heap::text::formatTime(localUntil.time(), twelveHourClock())
                                                : dateTimeLabel(localUntil, "dayMonth");
  }
  items.append({dndAction(dndUntil, now), muted ? tr_("tray.dndUntil").arg(untilText) : tr_("tray.dnd"), {}, true});
  items.append(Item{});
  items.append({QStringLiteral("quit"), tr_(QStringLiteral("tray.quit")), {}, true});
  if(tooltip) {
    // Idle: the name and the capture key it answers to, as Settings →
    // Hotkeys has it; just the name when that key is cleared.
    if(!timer.isEmpty()) {
      *tooltip = heap::build::productTitle() + QStringLiteral(" · ") + timerText;
    } else if(!captureKey.isEmpty()) {
      *tooltip = tr_(QStringLiteral("tray.tooltip")).arg(captureKey, heap::build::productTitle());
    } else {
      *tooltip = heap::build::productTitle();
    }
  }
  QVariantList out;
  for(const Item& it : items) {
    out.append(QVariantMap{{QStringLiteral("id"), it.id.section(QLatin1Char(':'), 0, 0)},
                           {QStringLiteral("action"), it.id == QLatin1String("stopTimer") ? timerAction(timer) : it.id},
                           {QStringLiteral("text"), it.text},
                           {QStringLiteral("hint"), it.hint},
                           {QStringLiteral("enabled"), it.enabled}});
  }
  return out;
}

void AppController::onTrayItem(const QString& id) {
  const auto stale = [this]() {
    emit showWindowRequested();
    emit toast(tr_("tray.changed"), QStringLiteral("warning"));
  };
  if(id == QLatin1String("companion")) {
    onGlobalHotkey(HotkeyCompanion);
  } else if(id == QLatin1String("capture")) {
    onGlobalHotkey(HotkeyQuickCapture);
  } else if(id == QLatin1String("note")) {
    onGlobalHotkey(HotkeyQuickCaptureNotes);
  } else if(id.startsWith(QLatin1String("stopTimer:"))) {
    const auto timer = runningTimer();
    const QString taskId = timer.value(QStringLiteral("id")).toString();
    if(!taskId.isEmpty() && id == timerAction(timer)) {
      stopTaskTimer(taskId, timer.value(QStringLiteral("profileId")).toString());
    } else {
      stale();
    }
  } else if(id.startsWith(QLatin1String("next:"))) {
    const auto target = QJsonDocument::fromJson(id.mid(5).toUtf8()).array();
    const auto sourceDay = QDate::fromString(target.at(2).toString(), Qt::ISODate);
    const auto item = target.at(0).toString() == m_activeProfileId && sourceDay.isValid()
                          ? resolveEventOccurrence(target.at(1).toString(), sourceDay)
                          : QVariantMap();
    if(item.isEmpty()) {
      stale();
    } else {
      emit openEventRequested(item.value("id").toString(), item.value("date").toDate(), sourceDay);
    }
  } else if(id.startsWith(QLatin1String("dnd:"))) {
    // The same "do not disturb for an hour" Settings and the app use; a
    // second pick lifts it.
    const QDateTime now = QDateTime::currentDateTime();
    const QDateTime until = QDateTime::fromString(
        settingsMap().value(QStringLiteral("notifications")).toMap().value(QStringLiteral("dndUntil")).toString(), Qt::ISODate);
    if(id == dndAction(until, now)) {
      doNotDisturbFor(until.isValid() && now < until ? 0 : 60, now);
    } else {
      stale();
    }
  }
  refreshTray();
}

namespace {
// A moved override and its original key refer to the same appointment.
// A one-off keeps its reminder when the organizer changes the date.
QString alarmKey(const QString& eventId, const QDate& sourceDate) {
  return sourceDate.toString(Qt::ISODate) + QLatin1Char('/') + eventId;
}

int subscriptionAlarm(const QJsonObject& reads, const CalEvent& event, const QDate& sourceDate) {
  const auto source = heap::cal::subscriptionOfEventId(event.id);
  if(source.isEmpty()) {
    return CalEvent::kReminderDefault;
  }
  const auto alarms = reads.value(source).toObject().value("alarms").toObject();
  if(alarms.isEmpty()) {
    return CalEvent::kReminderDefault;
  }
  const auto& address = event.masterId.isEmpty() ? event.id : event.masterId;
  const auto date = event.masterId.isEmpty() && event.rrule.isEmpty() ? QDate() : sourceDate;
  return alarms.value(alarmKey(address, date)).toInt(CalEvent::kReminderDefault);
}
}  // namespace

int AppController::localCalendarAlarm(const QString& eventId, const QDate& sourceDate) const {
  const int row = m_events.indexOfId(eventId);
  return row < 0 ? CalEvent::kReminderDefault : subscriptionAlarm(m_calendarReads, m_events.items().at(row), sourceDate);
}

bool AppController::setLocalCalendarAlarm(const QString& eventId, const QDate& sourceDate, int minutes) {
  const auto source = heap::cal::subscriptionOfEventId(eventId);
  if(source.isEmpty() || minutes < CalEvent::kReminderOff || minutes > 1440) {
    return false;
  }
  const auto item = resolveEventOccurrence(eventId, sourceDate);
  if(item.value("id").toString() != eventId || item.value("allDay").toBool() || item.value("response").toString() == "declined") {
    emit toast(tr_("remind.stale"), QStringLiteral("warning"));
    return false;
  }
  const auto master = item.value("masterId").toString();
  const auto key = alarmKey(master.isEmpty() ? eventId : master, master.isEmpty() ? QDate() : sourceDate);
  auto snapshot = m_calendarReads.value(source).toObject();
  auto alarms = snapshot.value("alarms").toObject();
  if(minutes == CalEvent::kReminderDefault) {
    alarms.remove(key);
  } else {
    alarms[key] = minutes;
  }
  if(alarms.isEmpty()) {
    snapshot.remove("alarms");
  } else {
    snapshot["alarms"] = alarms;
  }
  if(snapshot.isEmpty()) {
    m_calendarReads.remove(source);
  } else {
    m_calendarReads[source] = snapshot;
  }
  scheduleSave();
  return true;
}

QVector<CalEvent> AppController::reminderOccurrences(const QDate& day) const {
  auto rows = heap::cal::expandedEvents(m_events.items(), day.addDays(-1), day.addDays(1));
  if(!m_calendarReads.isEmpty()) {
    for(auto& row : rows) {
      // Expanded instances already carry the master's ID and source day.
      // Avoid scanning all stored events again for every occurrence.
      const int local = subscriptionAlarm(m_calendarReads, row, row.originalDate);
      if(local != CalEvent::kReminderDefault) {
        row.reminderMinutes = local;
      }
    }
  }
  return rows;
}

QString AppController::meetingJoinUrl(const QString& eventId) const {
  const int row = m_events.indexOfId(eventId);
  return row >= 0 ? heap::cal::meetingLink(m_events.items().at(row)) : QString();
}

QVariantList AppController::reminderOptions(const QString& notificationId) const {
  const auto [kind, ref] = heap::notify::parseRoutingId(notificationId);
  if(ref.isEmpty()) {
    return {};
  }
  const bool join = kind == "meeting" && !meetingJoinUrl(heap::notify::parseMeetingRef(ref).id).isEmpty();
  QVariantList out;
  // Clicking the body of a system notification opens the meeting. In the
  // window that needs an explicit Open button alongside Join.
  if(join) {
    out.append(QVariantMap{{"id", "open"}, {"label", tr_("notify.action.open")}});
  }
  for(const auto& option : reminderActions(kind, join)) {
    out.append(QVariantMap{{"id", option.id}, {"label", option.label}});
  }
  return out;
}

QVector<heap::notify::NotificationAction> AppController::reminderActions(const QString& kind, bool canJoin) const {
  namespace hn = heap::notify;
  const QVariantMap notif = settingsMap().value(QStringLiteral("notifications")).toMap();
  const bool ru = m_language == QStringLiteral("ru");
  const int shortMin = notif.value(QStringLiteral("snoozeShortMin"), hn::kDefaultSnoozeShortMin).toInt();
  const int longMin = notif.value(QStringLiteral("snoozeLongMin"), hn::kDefaultSnoozeLongMin).toInt();
  const QString snoozeShort = QString::fromLatin1(hn::kSnoozeShort);
  const QString snoozeLong = QString::fromLatin1(hn::kSnoozeLong);
  // The start of a task block (APP-256): open it, put it off a quarter of an
  // hour, or move it to the next free window. Done is not offered: being
  // reminded to start is not having finished.
  if(kind == QStringLiteral("taskBlock")) {
    return {{QString::fromLatin1(hn::kOpen), tr_(QStringLiteral("notify.action.open"))},
            {QString::fromLatin1(hn::kSnoozeBlock), tr_(QStringLiteral("notify.action.snooze15"))},
            {QString::fromLatin1(hn::kNextWindow), tr_(QStringLiteral("notify.action.window"))}};
  }
  // N/X-Ntf-OS (R3-025, R3-026): a meeting offers "Подключиться" when it has
  // a link and one snooze; a deadline only opens the task.
  if(kind == QStringLiteral("meeting") || kind == QStringLiteral("standup")) {
    QVector<hn::NotificationAction> out;
    if(canJoin) {
      out.append({QString::fromLatin1(hn::kJoin), tr_(QStringLiteral("notify.action.join"))});
    } else {
      out.append({QString::fromLatin1(hn::kOpen), tr_(QStringLiteral("notify.action.open"))});
    }
    out.append({snoozeShort, hn::snoozeLabel(hn::snoozeMinutesFor(snoozeShort, shortMin, longMin), ru)});
    return out;
  }
  // "Кому написать" at its time (dogfood 2026-10-20): open the person, say
  // it is written, or put it off.
  if(kind == QStringLiteral("ping")) {
    return {{QString::fromLatin1(hn::kOpen), tr_(QStringLiteral("notify.action.open"))},
            {QString::fromLatin1(hn::kWrote), tr_(QStringLiteral("notify.action.wrote"))},
            {snoozeShort, hn::snoozeLabel(hn::snoozeMinutesFor(snoozeShort, shortMin, longMin), ru)}};
  }
  // CI of a merge request (dogfood 2026-10-20): only open it.
  if(kind == QStringLiteral("deadline") || kind == QStringLiteral("ci") || kind == QStringLiteral("ciPassed")) {
    return {{QString::fromLatin1(hn::kOpen), tr_(QStringLiteral("notify.action.open"))}};
  }
  // A reminder to self (dogfood 2026-10-22): it is done, a quarter of an
  // hour later, or the next working day.
  if(kind == QStringLiteral("selfRemind")) {
    return {{QString::fromLatin1(hn::kDone), tr_(QStringLiteral("notify.action.completeReminder"))},
            {QString::fromLatin1(hn::kSnoozeBlock), tr_(QStringLiteral("notify.action.plus15"))},
            {QString::fromLatin1(hn::kTomorrow), tr_(QStringLiteral("notify.action.tomorrow"))}};
  }
  // "Remind me" (APP-319): open the task or put it off. Not Done: being
  // reminded is not having finished.
  if(kind == QStringLiteral("remind")) {
    return {{QString::fromLatin1(hn::kOpen), tr_(QStringLiteral("notify.action.open"))},
            {snoozeShort, hn::snoozeLabel(hn::snoozeMinutesFor(snoozeShort, shortMin, longMin), ru)}};
  }
  QVector<hn::NotificationAction> out{{snoozeShort, hn::snoozeLabel(hn::snoozeMinutesFor(snoozeShort, shortMin, longMin), ru)},
                                      {snoozeLong, hn::snoozeLabel(hn::snoozeMinutesFor(snoozeLong, shortMin, longMin), ru)},
                                      {QString::fromLatin1(hn::kOpen), tr_(QStringLiteral("notify.action.open"))}};
  // A task's reminder can also close it, as the Linux toasts always could.
  if(!isAppointment(kind) && kind != QStringLiteral("test")) {
    out.append({QString::fromLatin1(hn::kDone), tr_(QStringLiteral("notify.action.done"))});
  }
  return out;
}

bool AppController::handleNotificationUri(const QString& uri) {
  return m_notifier && m_notifier->handleActivationUri(uri);
}

void AppController::sendTestNotification() {
  // The button always answers in the app (A7-5): a test that may not show
  // up anywhere has to say what happened and what real reminders will do.
  if(!m_notifier) {
    emit toast(tr_(QStringLiteral("notify.test.noNotifier")));
    return;
  }
  const QJsonObject notif = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object().value(QStringLiteral("notifications")).toObject();
  const bool systemOn = notif.value(QStringLiteral("desktopNotif")).toBool(true);
  heap::notify::Notification n;
  n.id = heap::notify::routingId(QStringLiteral("test"), QStringLiteral("heap"));
  n.title = tr_(QStringLiteral("notify.test.title"));
  n.body = tr_(QStringLiteral("notify.test.body"));
  n.iconPath = QStringLiteral(":/brand/tabless/tabless-icon.svg");
  n.category = QStringLiteral("test");
  if(m_notifier->supportsActions()) {
    n.actions = reminderActions(n.category);
  }
  m_shownReminders.insert(n.id, {n.title, n.body, n.category, QDate()});
  m_notifier->post(n);
  emit toast(tr_(systemOn ? QStringLiteral("notify.test.sent") : QStringLiteral("notify.test.sentSystemOff")));
}

void AppController::snoozeReminderAt(const QString& notificationId, int minutes, const QDateTime& now) {
  const auto [kind, ref] = heap::notify::parseRoutingId(notificationId);
  if(ref.isEmpty()) {
    return;
  }
  ShownReminder shown = m_shownReminders.value(notificationId);
  // Shown before a restart: the words are gone, the task's title is not.
  if(shown.title.isEmpty() && kind == QStringLiteral("meeting")) {
    const auto target = heap::notify::parseMeetingRef(ref);
    if(!currentTaskSignal(kind, ref)) {
      return;
    }
    shown.title = eventById(target.id).value("title").toString();
    shown.body = dateTimeLabel(target.start, "weekdayDay");
    shown.kind = kind;
  } else if(shown.title.isEmpty() && kind == QStringLiteral("ping")) {
    const auto [profile, person] = reminderPerson(ref);
    if(profile.isEmpty()) {
      return;
    }
    shown.title = tr_(QStringLiteral("ping.notifyTitle")).arg(person.name);
    shown.body = person.question;
    shown.kind = kind;
  } else if(shown.title.isEmpty()) {
    shown.title = tr_(QStringLiteral("notify.reminderTitle"));
    shown.body = reminderTask(ref).task.title;
  }
  heap::notify::SnoozedReminder s;
  s.id = notificationId;
  s.title = shown.title;
  s.body = shown.body;
  s.kind = shown.kind.isEmpty() ? kind : shown.kind;
  s.fireAt = heap::notify::snoozeUntil(now, minutes);
  heap::notify::upsertSnooze(m_snoozed, s);
  saveSnoozes();
  if(m_notifier) {
    m_notifier->dismiss(notificationId);
  }
  const auto when = now.date() == s.fireAt.date()
                        ? heap::text::formatTime(s.fireAt.time(), twelveHourClock())
                        : heap::text::formatDateTime(s.fireAt, QStringLiteral("dayMonth"), m_language, twelveHourClock());
  emit toast(tr_(QStringLiteral("notify.snoozedUntil")).arg(when));
}

void AppController::fireDueSnoozes(const QDateTime& now) {
  auto due = heap::notify::takeDueSnoozes(m_snoozed, now);
  if(!due.isEmpty() && inQuietHours(now)) {
    // Keep an explicit snooze durable until it may actually fire. Sending it
    // to the transient quiet queue would lose it on a restart overnight.
    due.removeIf([this](const heap::notify::SnoozedReminder& s) {
      if(isAppointment(heap::notify::parseRoutingId(s.id).first)) {
        return false;
      }
      m_snoozed.append(s);
      return true;
    });
  }
  if(due.isEmpty()) {
    return;
  }
  saveSnoozes();
  // A task finished or deleted since the snooze has nothing left to say. Any
  // profile: reminders cover them all.
  const auto stillOpen = [this](const QString& ref) {
    const ReminderTask r = reminderTask(ref);
    if(r.profileId.isEmpty() || r.task.archived) {
      return false;
    }
    // Done is a kind of column on that task's own board (IDIOT-CAL-4).
    const int p = profileIndexOf(r.profileId);
    const QVariantList& statuses = r.profileId == m_activeProfileId || p < 0 ? m_statuses : m_profiles.at(p).statuses;
    return !heap::board::doneColumnIds(statuses).contains(r.task.status);
  };
  for(const heap::notify::SnoozedReminder& s : due) {
    const auto [kind, ref] = heap::notify::parseRoutingId(s.id);
    if(kind == QStringLiteral("ping")) {
      notifyTaskAt(ref, s.title, s.body, kind, now);
      continue;
    }
    if(isAppointment(kind) || kind == QStringLiteral("test")) {
      if((kind == "meeting" && !settingsMap().value("notifications").toMap().value("meetingReminders", true).toBool()) ||
         !currentTaskSignal(kind, ref)) {
        continue;
      }
      emit notification(s.title, s.body, s.kind, s.id);
    } else if(stillOpen(ref)) {
      notifyTaskAt(ref, s.title, s.body, kind, now);
    }
  }
}

void AppController::openReminder(const QString& notificationId) {
  const auto [kind, ref] = heap::notify::parseRoutingId(notificationId);
  if(kind == "ci" || kind == "ciPassed") {
    if(!ref.startsWith("v2.")) {
      // Older notifications named a task, which may stand for several MRs.
      const auto profile = heap::notify::parseTaskRef(ref).first;
      if(!profile.isEmpty() && profileIndexOf(profile) >= 0) {
        emit ciInboxRequested(profile, {}, {});
      } else {
        emit showWindowRequested();
      }
      return;
    }
    const auto route = QJsonDocument::fromJson(QByteArray::fromBase64(ref.mid(3).toLatin1(), QByteArray::Base64UrlEncoding)).array();
    const auto profile = route.size() == 3 ? route.at(0).toString() : QString();
    const auto id = route.size() == 3 ? route.at(1).toString() : QString();
    const auto revision = route.size() == 3 ? route.at(2).toString() : QString();
    const auto item = m_inbox.rows().value(id);
    if(profile.isEmpty() || profileIndexOf(profile) < 0 || id.isEmpty() != revision.isEmpty() ||
       (!id.isEmpty() && (item.value("kind") != QLatin1String("ci") || item.value("profile") != profile ||
                          item.value("revision") != revision || item.value("settled").toBool()))) {
      emit showWindowRequested();
      emit toast(tr_("remind.stale"), QStringLiteral("warning"));
      return;
    }
    // Main settles unsaved edits before switching profiles. Revalidate the
    // same revision there once the requested profile is active.
    emit ciInboxRequested(profile, id, revision);
    return;
  }
  if(kind == QLatin1String("quickNote")) {
    const auto [profileId, location] = heap::notify::parseTaskRef(ref);
    const qsizetype slash = location.lastIndexOf(QLatin1Char('/'));
    bool ok = false;
    const int line = location.mid(slash + 1).toInt(&ok);
    if(!profileId.isEmpty() && slash > 0 && ok && line >= 0) {
      emit openQuickNoteRequested(profileId, location.left(slash), line);
    }
    return;
  }
  if(!currentTaskSignal(kind, ref)) {
    emit showWindowRequested();
    emit toast(tr_("remind.stale"), QStringLiteral("warning"));
    return;
  }
  if(kind == QLatin1String("terminalLog")) {
    const auto [profileId, noteId] = heap::notify::parseTaskRef(ref);
    emit openTerminalLogRequested(profileId, noteId);
    return;
  }
  if(kind == QStringLiteral("ping")) {
    emit showWindowRequested();
    const auto [profile, person] = reminderPerson(ref);
    if(profile.isEmpty()) {
      emit toast(tr_("person.staleQuestion"));
    } else {
      emit pingOpenRequested(person.id, profile);
    }
    return;
  }
  if(isAppointment(kind)) {
    if(kind == QLatin1String("meeting")) {
      const auto target = heap::notify::parseMeetingRef(ref);
      if(target.sourceDay.isValid()) {
        const auto item = resolveEventOccurrence(target.id, target.sourceDay);
        if(item.isEmpty()) {
          emit showWindowRequested();
          emit toast(tr_("remind.stale"), QStringLiteral("warning"));
        } else {
          emit openEventRequested(item.value("id").toString(), item.value("date").toDate(), target.sourceDay);
        }
        return;
      }
    }
    if(kind == QLatin1String("standup")) {
      const auto [address, stamp] = heap::notify::splitOccurrence(ref);
      if(!stamp.isEmpty()) {
        const auto owner = heap::notify::parseTaskRef(address).first;
        const auto day = QDateTime::fromMSecsSinceEpoch(stamp.toLongLong()).date();
        if(day != today()) {
          emit toast(tr_("remind.stale"), QStringLiteral("warning"));
        } else if(safetySettings().value("standupDraft").toBool()) {
          emit safetyOpenTasksRequested({}, owner, kind);
        } else {
          emit openEventRequested({}, day);
        }
        return;
      }
    }
    const QDate date = m_shownReminders.value(notificationId).date;
    emit openEventRequested(kind == QStringLiteral("meeting") ? ref : QString(), date.isValid() ? date : today());
    return;
  }
  // Reminders cover every profile; opening one goes to the workspace it is in.
  // The window switches there itself, once an open editor's edits are settled
  // (PRES-1): switching here came first and left that editor saving into the
  // other profile.
  const ReminderTask target = reminderTask(ref);
  if(!target.profileId.isEmpty()) {
    emit openTaskRequested(target.task.id, target.profileId);
  } else {
    emit showWindowRequested();
  }
}

std::pair<QString, Person> AppController::reminderPerson(const QString& ref) const {
  const auto [address, stamp] = heap::notify::splitOccurrence(ref);
  const auto [owner, id] = heap::notify::parseTaskRef(address);
  std::pair<QString, Person> found;
  for(const Profile& profile : m_profiles) {
    if(!owner.isEmpty() && profile.id != owner) {
      continue;
    }
    const auto& people = profile.id == m_activeProfileId ? m_people.items() : profile.people;
    const auto it = std::ranges::find(people, id, &Person::id);
    if(it != people.cend()) {
      if(!found.first.isEmpty()) {
        return {};  // Unscoped legacy route with two possible recipients.
      }
      found = {profile.id, *it};
    }
  }
  const auto& p = found.second;
  if(p.state != QLatin1String("todo") || !p.remindAt.isValid() || !p.remindHasTime ||
     (!stamp.isEmpty() && stamp != heap::people::questionStamp(p.remindAt, p.extra.value("askGeneration").toString()))) {
    return {};
  }
  return found;
}

void AppController::markReminderWritten(const QString& ref) {
  const auto [owner, person] = reminderPerson(ref);
  if(owner.isEmpty()) {
    return;
  }
  if(owner == m_activeProfileId) {
    setPersonState(person.id, QStringLiteral("pinged"));
    return;
  }
  // Another profile's toast must not swap the workspace under an open editor.
  auto& profile = m_profiles[profileIndexOf(owner)];
  auto it = std::ranges::find(profile.people, person.id, &Person::id);
  if(it == profile.people.end()) {
    return;
  }
  const int row = static_cast<int>(it - profile.people.begin());
  const auto now = QDateTime::currentDateTime();
  const bool owed = person.extra.value("replyOwed").toBool();
  if(owed) {
    *it = finishedWriting(person, profile.waitingOn, now);
  } else {
    it->state = QStringLiteral("pinged");
    it->stateAt = now;
    it->remindAt = {};
    it->remindHasTime = false;
  }
  heap::undo::Entry undo;
  undo.serial = ++m_undoSerialCounter;
  undo.label = tr_("person.stateUndone").arg(person.name);
  undo.at = now;
  undo.people.append({person.id, row, row, true, true, person, *it});
  m_parkedUndo[owner].push(std::move(undo));
  scheduleSave();
  emit toast(profile.name + QStringLiteral(" · ") + tr_(owed ? "person.written" : "person.pinged").arg(person.name));
}

bool AppController::currentTaskSignal(const QString& kind, const QString& ref) const {
  if(kind == QLatin1String("meeting")) {
    const auto target = heap::notify::parseMeetingRef(ref);
    if(!target.sourceDay.isValid()) {
      return !target.id.isEmpty();
    }
    if(!settingsMap().value("notifications").toMap().value("meetingReminders", true).toBool()) {
      return false;
    }
    const auto item = resolveEventOccurrence(target.id, target.sourceDay);
    if(item.value("id").toString() != target.id || item.value("response").toString() == "declined" || item.value("allDay").toBool() ||
       heap::notify::meetingLinkTag(item.value("joinUrl").toString()) != target.linkTag) {
      return false;
    }
    const auto start = QDateTime(item.value("date").toDate(), heap::cal::hourToTime(item.value("start").toDouble()));
    const int local = localCalendarAlarm(target.id, target.sourceDay);
    const int lead = local == CalEvent::kReminderDefault ? item.value("reminderMinutes").toInt() : local;
    return start == target.start && lead != CalEvent::kReminderOff;
  }
  if(kind == QLatin1String("ping")) {
    return !reminderPerson(ref).first.isEmpty();
  }
  if(kind != "deadline" && kind != "taskBlock" && kind != "remind" && kind != "selfRemind" && kind != "standup") {
    return true;
  }
  const auto [address, stamp] = heap::notify::splitOccurrence(ref);
  if(stamp.isEmpty()) {
    return true;  // legacy payload
  }
  if(kind == QLatin1String("standup")) {
    const auto [owner, id] = heap::notify::parseTaskRef(address);
    const auto when = QDateTime::fromMSecsSinceEpoch(stamp.toLongLong());
    const auto settings = settingsMap();
    return id == "standup" && profileIndexOf(owner) >= 0 && isWorkDay(when.date()) &&
           settings.value("notifications").toMap().value("standupReminder", true).toBool() &&
           heap::cal::clockTime(settings.value("calendar").toMap().value("standupTime", "10:00").toString()) == when.time();
  }
  const auto target = reminderTask(address);
  const int p = profileIndexOf(target.profileId);
  if(p < 0 || target.task.archived) {
    return false;
  }
  const auto& statuses = target.profileId == m_activeProfileId ? m_statuses : m_profiles.at(p).statuses;
  const auto& t = target.task;
  if(heap::board::doneColumnIds(statuses).contains(t.status)) {
    return false;
  }
  QDateTime when;
  if(kind == QLatin1String("remind") || kind == QLatin1String("selfRemind")) {
    if(t.local.reminder != (kind == QLatin1String("selfRemind"))) {
      return false;
    }
    when = heap::cal::taskReminderFireAt(t.local.remindAt,
                                         t.local.remindLead,
                                         t.scheduledAt,
                                         t.scheduledHasTime,
                                         heap::local::effectiveDueAt(t),
                                         heap::local::effectiveDueHasTime(t));
  } else if(kind == QLatin1String("taskBlock")) {
    if(!settingsMap().value("notifications").toMap().value("taskBlockReminders", false).toBool() || !t.scheduledHasTime) {
      return false;
    }
    when = t.scheduledAt;
  } else if(kind == QLatin1String("deadline")) {
    if(!settingsMap().value("notifications").toMap().value("deadlineReminders", true).toBool()) {
      return false;
    }
    when = heap::local::displayDueAt(t);
    if(when.isValid() && !heap::local::effectiveDueHasTime(t)) {
      when.setTime(QTime(23, 59));
    }
  } else {
    return true;
  }
  return when.isValid() && QString::number(when.toMSecsSinceEpoch()) == stamp;
}

AppController::ReminderTask AppController::reminderTask(const QString& route) const {
  const auto ref = heap::notify::splitOccurrence(route).first;
  const auto inProfile = [this](const QString& profileId, const QString& taskId) -> ReminderTask {
    if(profileId == m_activeProfileId) {
      const int row = m_tasks.indexOfId(taskId);
      return row >= 0 ? ReminderTask{profileId, m_tasks.items().at(row)} : ReminderTask{};
    }
    const int p = profileIndexOf(profileId);
    if(p < 0) {
      return {};
    }
    for(const Task& t : m_profiles.at(p).tasks) {
      if(t.id == taskId) {
        return {profileId, t};
      }
    }
    return {};
  };
  if(ref.isEmpty()) {
    return {};
  }
  // The profile it names, and no other: a namesake elsewhere is another task
  // (PRES-2).
  const auto [profileId, taskId] = heap::notify::parseTaskRef(ref);
  if(!profileId.isEmpty()) {
    return inProfile(profileId, taskId);
  }
  // A legacy notification without a profile may only address one task.
  ReminderTask found;
  for(const Profile& p : m_profiles) {
    auto candidate = inProfile(p.id, ref);
    if(candidate.profileId.isEmpty()) {
      continue;
    }
    if(!found.profileId.isEmpty()) {
      return {};
    }
    found = std::move(candidate);
  }
  return found;
}

QString AppController::snoozesFilePath() const {
  return heap::paths::dataDir() + QStringLiteral("/snoozes.json");
}

void AppController::loadSnoozes() {
  m_snoozed.clear();
  QFile f(snoozesFilePath());
  if(!f.open(QIODevice::ReadOnly)) {
    return;
  }
  const QJsonArray arr = QJsonDocument::fromJson(f.readAll()).array();
  QHash<QString, qsizetype> rowByRoute;
  for(const auto& v : arr) {
    const QJsonObject o = v.toObject();
    heap::notify::SnoozedReminder s;
    s.id = o.value(QStringLiteral("id")).toString();
    s.title = o.value(QStringLiteral("title")).toString();
    s.body = o.value(QStringLiteral("body")).toString();
    s.kind = o.value(QStringLiteral("kind")).toString();
    // Legacy timestamps without an offset remain local. New ones represent
    // the same instant across a DST repeat, a restart or a time-zone move.
    s.fireAt = QDateTime::fromString(o.value(QStringLiteral("fireAt")).toString(), Qt::ISODate).toLocalTime();
    if(!s.id.isEmpty() && s.fireAt.isValid()) {
      const auto i = rowByRoute.value(s.id, -1);
      if(i < 0) {
        rowByRoute.insert(s.id, m_snoozed.size());
        m_snoozed.append(s);
      } else {
        m_snoozed[i] = s;
      }
    }
  }
}

void AppController::saveSnoozes() const {
  QJsonArray arr;
  for(const heap::notify::SnoozedReminder& s : m_snoozed) {
    arr.append(QJsonObject{{QStringLiteral("id"), s.id},
                           {QStringLiteral("title"), s.title},
                           {QStringLiteral("body"), s.body},
                           {QStringLiteral("kind"), s.kind},
                           {QStringLiteral("fireAt"), s.fireAt.toUTC().toString(Qt::ISODateWithMs)}});
  }
  QDir().mkpath(heap::paths::dataDir());
  QSaveFile f(snoozesFilePath());
  if(f.open(QIODevice::WriteOnly)) {
    f.write(QJsonDocument(arr).toJson(QJsonDocument::Compact));
    f.commit();
  }
}

bool AppController::setTaskReminder(const QString& taskId, const QString& text) {
  return setTaskReminderAt(taskId, text, QDateTime::currentDateTime());
}

bool AppController::setTaskReminderAt(const QString& taskId, const QString& text, const QDateTime& now) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return false;
  }
  Task t = m_tasks.items().at(row);
  const QString said = text.trimmed();
  QDateTime at;
  int lead = -1;
  if(!said.isEmpty()) {
    lead = heap::cal::reminderLeadMinutes(said);
    if(lead >= 0) {
      // A lead counts from the task's own time; without one it means nothing.
      if(!heap::cal::taskReminderFireAt(
              {}, lead, t.scheduledAt, t.scheduledHasTime, heap::local::effectiveDueAt(t), heap::local::effectiveDueHasTime(t))
              .isValid()) {
        emit toast(tr_(QStringLiteral("remind.noTime")).arg(t.title), QStringLiteral("warning"));
        return false;
      }
    } else {
      const QVariantMap r = parseDateTime(said, now);
      if(!r.value(QStringLiteral("ok")).toBool() || !r.value(QStringLiteral("hasTime")).toBool()) {
        emit toast(tr_(QStringLiteral("remind.unknown")).arg(said), QStringLiteral("warning"));
        return false;
      }
      at = r.value(QStringLiteral("start")).toDateTime();
    }
  }
  const auto fire = heap::cal::taskReminderFireAt(
      at, lead, t.scheduledAt, t.scheduledHasTime, heap::local::effectiveDueAt(t), heap::local::effectiveDueHasTime(t));
  if(fire.isValid() && fire.secsTo(now) > heap::cal::kTaskReminderLateHours * 3600LL) {
    emit toast(tr_("remind.expired"), QStringLiteral("warning"));
    return false;
  }
  if(t.local.remindAt == at && t.local.remindLead == lead) {
    return true;
  }
  {
    const UndoScope scope(this, tr_(QStringLiteral("undo.remind")).arg(taskId));
    t.local.remindAt = at;
    t.local.remindLead = lead;
    m_tasks.upsert(t);
  }
  scheduleSave();
  if(at.isValid()) {
    const QString when = at.date() == now.date()
                             ? heap::text::formatTime(at.time(), twelveHourClock())
                             : heap::text::formatDateTime(at, QStringLiteral("dayMonth"), m_language, twelveHourClock());
    emit toast(tr_(QStringLiteral("remind.set")).arg(when));
  } else if(lead >= 0) {
    emit toast(tr_(QStringLiteral("remind.setLead")).arg(lead));
  } else {
    emit toast(tr_(QStringLiteral("remind.cleared")));
  }
  return true;
}
