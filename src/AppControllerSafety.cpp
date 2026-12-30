// The safety net (APP-157…): quiet, opt-in heads-ups.
//
// Each one is off until switched on under settings.safety, says what it
// noticed once, and leaves the data alone — no timer stopped, no card moved,
// no status changed. The rules themselves are pure and live in src/safety/;
// this file is the part that reads the workspace and delivers the notice.

#include "AppController.h"

#include "board/ColumnCategory.h"
#include "cal/Occurrences.h"
#include "cal/Reminders.h"
#include "git/GitWatcher.h"
#include "local/DisplayDates.h"
#include "local/SessionLog.h"
#include "notify/NotificationCenter.h"
#include "people/PingTime.h"
#include "platform/Sound.h"
#include "safety/Immersion.h"
#include "safety/SafetyText.h"
#include "safety/StandupInputs.h"
#include "text/LocaleFormat.h"

#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

#include <algorithm>
#include <utility>

using heap::safety::EndOfDayFacts;
using heap::safety::RepoDirt;

QVariantMap AppController::safetySettings() const {
  return settingsMap().value(QStringLiteral("safety")).toMap();
}

void AppController::setSafetySetting(const QString& key, const QVariant& value) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject safety = root.value(QStringLiteral("safety")).toObject();
  const QJsonValue v = QJsonValue::fromVariant(value);
  if(safety.value(key) == v) {
    return;
  }
  safety.insert(key, v);
  root.insert(QStringLiteral("safety"), safety);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
}

void AppController::safetyNotify(const QString& kind,
                                 const QString& title,
                                 const QString& body,
                                 const QStringList& taskIds,
                                 const QDateTime& now,
                                 const QString& profileId) {
  // Evaluate optional advice again after a quiet period. A frozen text in
  // the notification queue could outlive both its task and its setting.
  if(immersion() || inQuietHours(now)) {
    return;
  }
  const auto owner = profileId.isEmpty() ? m_activeProfileId : profileId;
  const auto caption = owner == m_activeProfileId ? title : profileById(owner).value("name").toString() + QStringLiteral(" · ") + title;
  const QVariantMap notif = settingsMap().value(QStringLiteral("notifications")).toMap();
  const bool appActive = QGuiApplication::applicationState() == Qt::ApplicationActive;
  if(notif.value(QStringLiteral("desktopNotif"), true).toBool() && m_notifier && !appActive) {
    heap::notify::Notification n;
    const auto payload = QJsonDocument(QJsonObject{{"profile", owner}, {"tasks", QJsonArray::fromStringList(taskIds)}})
                             .toJson(QJsonDocument::Compact)
                             .toBase64(QByteArray::Base64UrlEncoding);
    n.id = heap::notify::routingId(kind, QStringLiteral("v2.") + QString::fromLatin1(payload));
    n.title = caption;
    n.body = body;
    n.iconPath = QStringLiteral(":/brand/tabless/tabless-icon.svg");
    n.category = kind;
    m_notifier->post(n);
  }
  if(notif.value(QStringLiteral("soundOnPing"), false).toBool()) {
    playSound_(static_cast<int>(heap::platform::SoundCue::MeetCall), now);
  }
  emit safetyNotice(kind, caption, body, taskIds, owner);
}

// ── APP-157: end of day ──

EndOfDayFacts AppController::endOfDayFacts() const {
  EndOfDayFacts f;
  for(const Task& t : m_tasks.items()) {
    if(t.timerStartedAt.isValid()) {
      f.runningTimerTaskIds << t.id;
    }
    if(t.archived || !isDoingStatus(t.status)) {
      continue;
    }
    f.inProgress.append({.taskId = t.id,
                         .lastActivity = heap::safety::newest(
                             {t.statusChangedAt, t.timerStartedAt, m_lastCommitAt.value(heap::notify::taskRef(m_activeProfileId, t.id))})});
  }
  // A timer left running in another workspace runs all the same.
  for(const Profile& p : m_profiles) {
    if(p.id == m_activeProfileId) {
      continue;
    }
    for(const Task& t : p.tasks) {
      if(t.timerStartedAt.isValid()) {
        f.runningTimerTaskIds << t.id;
      }
    }
  }
  return f;
}

void AppController::checkEndOfDayAt(const QDateTime& now) {
  const QVariantMap s = safetySettings();
  if(!s.value(QStringLiteral("endOfDay"), false).toBool() || immersion() || inQuietHours(now) ||
     (m_eodPendingAt.isValid() && m_eodPendingProfile != m_activeProfileId)) {
    m_eodPendingAt = {};
    m_eodPendingRepo.clear();
    m_eodPendingProfile.clear();
    return;
  }
  if(m_eodPendingAt.isValid()) {
    // Waiting on git. A repository that does not answer within a couple of
    // ticks is left out rather than holding the rest of the notice back.
    if(m_eodPendingAt.secsTo(now) >= 120) {
      const QDateTime at = std::exchange(m_eodPendingAt, {});
      m_eodPendingRepo.clear();
      finishEndOfDay(at, {});
    }
    return;
  }
  const QString key = m_activeProfileId + QStringLiteral("/eod:") + now.date().toString(Qt::ISODate);
  const QDate lastFired = reminderSent(key) ? now.date() : QDate();
  const QTime at = heap::cal::clockTime(s.value(QStringLiteral("endOfDayTime"), QStringLiteral("18:00")).toString());
  if(!heap::safety::shouldFireToday(lastFired, now, at.isValid() ? at : QTime(18, 0))) {
    return;
  }
  // The repository of the task the current branch is for, when there is one.
  if(m_gitWatcher && !m_focusedRepo.isEmpty() && !m_focusedTaskId.isEmpty()) {
    m_eodPendingAt = now;
    m_eodPendingRepo = m_focusedRepo;
    m_eodPendingProfile = m_activeProfileId;
    m_gitWatcher->checkWorkingTree(m_focusedRepo);
    return;
  }
  finishEndOfDay(now, {});
}

void AppController::onWorkingTreeChecked(const QString& repo, int changedFiles, int stashes, bool ok) {
  if(!m_eodPendingAt.isValid() || repo != m_eodPendingRepo) {
    return;
  }
  const QDateTime at = std::exchange(m_eodPendingAt, {});
  m_eodPendingRepo.clear();
  if(std::exchange(m_eodPendingProfile, {}) != m_activeProfileId) {
    return;
  }
  RepoDirt dirt;
  if(ok) {
    dirt.repo = QFileInfo(repo).fileName();
    dirt.changedFiles = changedFiles;
    dirt.stashes = stashes;
  }
  finishEndOfDay(at, dirt);
}

void AppController::finishEndOfDay(const QDateTime& now, const RepoDirt& dirt) {
  const QVariantMap s = safetySettings();
  if(!s.value("endOfDay", false).toBool() || immersion() || inQuietHours(now)) {
    return;
  }
  markReminderSent(m_activeProfileId + QStringLiteral("/eod:") + now.date().toString(Qt::ISODate), now);
  EndOfDayFacts facts = endOfDayFacts();
  facts.dirt = dirt;
  heap::safety::EndOfDaySettings settings;
  settings.staleDays = qMax(1, s.value(QStringLiteral("staleDays"), 3).toInt());
  const heap::safety::EndOfDayFindings f = heap::safety::endOfDayFindings(facts, now, settings);
  // The day's summary (APP-190) is said too, so a day with work closed and
  // nothing left behind still gets its calm wrap-up; the toast opens it.
  const heap::safety::DaySummary day = heap::safety::daySummary(dayTasks(), now);
  if(!f.any() && day.empty()) {
    return;
  }
  const bool ru = m_language == QStringLiteral("ru");
  QStringList body;
  for(const QString& part : {heap::safety::daySummaryLine(day, ru), heap::safety::endOfDaySummary(f, settings.staleDays, ru)}) {
    if(!part.isEmpty()) {
      body << part;
    }
  }
  safetyNotify(QStringLiteral("endOfDay"), tr_(QStringLiteral("safety.eod.title")), body.join(QStringLiteral(" · ")), f.taskIds(), now);
}

QVector<heap::safety::DayTask> AppController::dayTasks() const {
  QVector<heap::safety::DayTask> out;
  // A "Shipped" column of the Done kind closes work as "Done" does
  // (IDIOT-CAL-13); End of day offered to carry such a card over.
  const QSet<QString> doneIds = heap::board::doneColumnIds(m_statuses);
  const auto add = [&out, &doneIds](const Task& t, bool active) {
    if(!active && !t.timerStartedAt.isValid()) {
      return;  // another workspace only counts for its running timers
    }
    const bool done = doneIds.contains(t.status);
    out.append({.id = t.id,
                .done = done && active,
                .archived = t.archived || !active,
                .closedAt = done ? t.statusChangedAt : QDateTime(),
                .scheduledAt = heap::local::displayScheduledAt(t),
                .dueAt = heap::local::displayDueAt(t),
                .timerStartedAt = t.timerStartedAt});
  };
  for(const Task& t : m_tasks.items()) {
    add(t, true);
  }
  for(const Profile& p : m_profiles) {
    if(p.id != m_activeProfileId) {
      for(const Task& t : p.tasks) {
        add(t, false);
      }
    }
  }
  return out;
}

QVariantMap AppController::endOfDaySummary() const {
  return endOfDaySummaryAt(QDateTime::currentDateTime());
}

QVariantMap AppController::endOfDaySummaryAt(const QDateTime& now) const {
  const heap::safety::DaySummary s = heap::safety::daySummary(dayTasks(), now);
  QHash<QString, const Task*> byId;
  QVariantList timers;
  for(const auto& profile : m_profiles) {
    const auto& tasks = profile.id == m_activeProfileId ? m_tasks.items() : profile.tasks;
    for(const auto& t : tasks) {
      if(profile.id == m_activeProfileId) {
        byId.insert(t.id, &t);
      }
      if(t.timerStartedAt.isValid()) {
        timers << QVariantMap{
            {"id", t.id}, {"title", t.title}, {"since", t.timerStartedAt}, {"profile", profile.name}, {"profileId", profile.id}};
      }
    }
  }
  const auto rows = [&byId](const QStringList& ids) {
    QVariantList out;
    for(const QString& id : ids) {
      const Task* t = byId.value(id);
      if(!t) {
        continue;
      }
      QVariantMap m{{QStringLiteral("id"), t->id}, {QStringLiteral("title"), t->title}};
      out << m;
    }
    return out;
  };
  const auto journal = heap::local::sessions::journal(m_tasks.items(), now, now.date());
  QVariantList overlaps;
  for(const auto& interval : journal.intervals) {
    if(interval.overlaps) {
      overlaps.append(QVariantMap{{"id", interval.taskId},
                                  {"sessionId", interval.sessionId},
                                  {"title", interval.title},
                                  {"start", interval.start},
                                  {"end", interval.end}});
    }
  }
  return {{QStringLiteral("date"), now.date()},
          {QStringLiteral("trackedSeconds"), journal.logged},
          {QStringLiteral("elapsedSeconds"), journal.elapsed},
          {QStringLiteral("overlaps"), overlaps},
          {QStringLiteral("closed"), rows(s.closedTaskIds)},
          {QStringLiteral("carryOver"), rows(s.carryOverTaskIds)},
          {QStringLiteral("timers"), timers}};
}

// ── APP-158: waiting on a reply ──

QVariantMap AppController::waitingOnMap() const {
  QVariantMap out;
  for(const WaitingOn& w : m_waitingOn) {
    const int row = m_people.indexOfId(w.personId);
    if(row < 0 || m_tasks.indexOfId(w.taskId) < 0) {
      continue;
    }
    const Person& p = m_people.items().at(row);
    out.insert(w.taskId,
               QVariantMap{{QStringLiteral("personId"), p.id},
                           {QStringLiteral("name"), p.name},
                           {QStringLiteral("color"), p.color},
                           {QStringLiteral("since"), w.since},
                           {QStringLiteral("days"), heap::safety::waitingDays(w.since, m_today)}});
  }
  return out;
}

void AppController::setWaitingOn(const QString& taskId, const QString& personId) {
  if(m_tasks.indexOfId(taskId) < 0 || m_people.indexOfId(personId) < 0) {
    return;
  }
  const UndoScope scope(this, tr_("person.linkUndone"));
  const Person& person = m_people.items().at(m_people.indexOfId(personId));
  if(person.state == QLatin1String("idle") || person.state == QLatin1String("replied") ||
     (person.state == QLatin1String("todo") && person.question.isEmpty() && !person.remindAt.isValid() &&
      !person.extra.value("replyOwed").toBool())) {
    m_people.setState(personId, QStringLiteral("pinged"));
  }
  const WaitingOn link{.taskId = taskId, .personId = personId, .since = QDateTime::currentDateTime(), .remindedAt = {}};
  bool replaced = false;
  for(WaitingOn& w : m_waitingOn) {
    if(w.taskId == taskId) {
      w = link;
      replaced = true;
    }
  }
  if(!replaced) {
    m_waitingOn.append(link);
  }
  emit waitingOnChanged();
  scheduleSave();
}

void AppController::clearWaitingOn(const QString& taskId) {
  const UndoScope scope(this, tr_("person.linkUndone"));
  const qsizetype removed = m_waitingOn.removeIf([&taskId](const WaitingOn& w) {
    return w.taskId == taskId;
  });
  if(removed > 0) {
    emit waitingOnChanged();
    scheduleSave();
  }
}

bool AppController::chooseWaitingQuestion(const QString& personId) {
  if(std::ranges::count(m_waitingOn, personId, &WaitingOn::personId) <= 1) {
    return false;
  }
  emit pingOpenRequested(personId);
  emit toast(tr_("person.chooseQuestion"));
  return true;
}

bool AppController::answerWaitingOn(const QString& personId, const QString& taskId, const QString& profileId, const QDateTime& since) {
  const int row = m_people.indexOfId(personId);
  const int taskRow = m_tasks.indexOfId(taskId);
  const auto it = std::ranges::find(std::as_const(m_waitingOn), taskId, &WaitingOn::taskId);
  if(profileId != m_activeProfileId || row < 0 || taskRow < 0 || it == m_waitingOn.cend() || it->personId != personId ||
     it->since != since) {
    emit toast(tr_("person.staleQuestion"));
    return false;
  }
  const bool standalone = m_undoScopeDepth == 0;
  Person person = m_people.items().at(row);
  const Task& task = m_tasks.items().at(taskRow);
  const UndoScope scope(this, tr_("person.linkUndone"));
  const auto now = QDateTime::currentDateTime();
  auto history = person.extra.value("questionHistory").toArray();
  history.prepend(QJsonObject{{"taskId", taskId},
                              {"title", task.title},
                              {"since", since.toString(Qt::ISODateWithMs)},
                              {"state", "replied"},
                              {"at", now.toString(Qt::ISODateWithMs)}});
  person.extra.insert("questionHistory", history);
  m_waitingOn.removeAt(it - m_waitingOn.cbegin());
  // A separate reminder to write is independent of the reply on a task.
  if(person.state == QLatin1String("pinged") && std::ranges::find(m_waitingOn, personId, &WaitingOn::personId) == m_waitingOn.end()) {
    person.state = QStringLiteral("replied");
    person.stateAt = now;
  }
  m_people.upsert(person);
  emit waitingOnChanged();
  if(standalone) {
    emit undoableToast(tr_("person.replied").arg(person.name), 6);
  }
  scheduleSave();
  return true;
}

void AppController::personStateMoved(const QString& personId, const QString& before) {
  const int row = m_people.indexOfId(personId);
  if(row >= 0) {
    if(heap::safety::replyEndsWaiting(before, m_people.items().at(row).state)) {
      const auto it = std::ranges::find(m_waitingOn, personId, &WaitingOn::personId);
      if(it != m_waitingOn.end() && !chooseWaitingQuestion(personId)) {
        const WaitingOn question = *it;
        answerWaitingOn(personId, question.taskId, m_activeProfileId, question.since);
      }
    }
    return;
  }
  if(m_waitingOn.removeIf([&personId](const WaitingOn& w) {
       return w.personId == personId;
     }) > 0) {
    emit waitingOnChanged();
  }
}

void AppController::checkWaitingAt(const QDateTime& now) {
  const QVariantMap s = safetySettings();
  if(!s.value(QStringLiteral("waitingOn"), false).toBool() || inQuietHours(now) || immersion()) {
    return;
  }
  const int days = qMax(1, s.value(QStringLiteral("waitingDays"), 2).toInt());
  // One profile's links against that profile's tasks and people; the active
  // one's live in the models, the others' in m_profiles (PLAT-9).
  const auto remind = [&](const QString& profileId,
                          QVector<WaitingOn>& links,
                          const QVector<Task>& tasks,
                          const QVector<Person>& people,
                          const QVariantList& statuses) {
    const QSet<QString> doneIds = heap::board::doneColumnIds(statuses);
    bool changed = false;
    for(WaitingOn& w : links) {
      if(!heap::safety::waitingReminderDue(w, now, days)) {
        continue;
      }
      const auto task = std::ranges::find_if(tasks, [&w](const Task& t) {
        return t.id == w.taskId;
      });
      const auto person = std::ranges::find_if(people, [&w](const Person& p) {
        return p.id == w.personId;
      });
      // Finished or archived work is not waiting on anyone any more.
      if(task == tasks.cend() || person == people.cend() || task->archived || task->someday ||
         heap::local::displayScheduledAt(*task).date() > now.date() || doneIds.contains(task->status)) {
        continue;
      }
      w.remindedAt = now;
      changed = true;
      const int ago = heap::safety::waitingDays(w.since, now.date());
      safetyNotify(
          QStringLiteral("waiting"),
          tr_(QStringLiteral("safety.waiting.title")),
          // One multi-arg call: a name or title holding "%2" is
          // not substituted into.
          tr_(QStringLiteral("safety.waiting.body"))
              .arg(person->name, QString::number(ago), heap::safety::plural(ago, tr_(QStringLiteral("safety.dayForms"))), task->title),
          {task->id},
          now,
          profileId);
    }
    return changed;
  };
  bool changed = remind(m_activeProfileId, m_waitingOn, m_tasks.items(), m_people.items(), m_statuses);
  if(changed) {
    emit waitingOnChanged();
  }
  for(Profile& p : m_profiles) {
    if(p.id != m_activeProfileId) {
      changed = remind(p.id, p.waitingOn, p.tasks, p.people, p.statuses) || changed;
    }
  }
  if(changed) {
    scheduleSave();
  }
}

// ── "Кому написать" in time (dogfood 2026-10-20) ──

bool AppController::setReplyOwed(const QString& personId, const QString& profileId, bool owed) {
  const int row = m_people.indexOfId(personId);
  if(row < 0 || profileId != m_activeProfileId) {
    return false;
  }
  auto person = m_people.items().at(row);
  if(person.state != QLatin1String("todo") || owed == person.extra.value("replyOwed").toBool()) {
    return false;
  }
  const UndoScope scope(this, tr_("person.stateUndone").arg(person.name));
  if(owed) {
    person.extra.insert("replyOwed", true);
  } else {
    person.extra.remove("replyOwed");
  }
  m_people.upsert(person);
  scheduleSave();
  emit undoableToast(tr_(owed ? "person.owe" : "person.backToTodo").arg(person.name), 6);
  return true;
}

Person AppController::finishedWriting(Person person, const QVector<WaitingOn>& links, const QDateTime& now) {
  auto history = person.extra.value("questionHistory").toArray();
  history.prepend(QJsonObject{{"title", person.question}, {"state", "written"}, {"at", now.toString(Qt::ISODateWithMs)}});
  person.extra.insert("questionHistory", history);
  person.extra.remove("replyOwed");
  person.question.clear();
  person.stateAt = now;
  person.remindAt = {};
  person.remindHasTime = false;
  // Answering someone is independent of the answers I still need from them.
  person.state =
      std::ranges::find(links, person.id, &WaitingOn::personId) != links.cend() ? QStringLiteral("pinged") : QStringLiteral("idle");
  return person;
}

bool AppController::finishWriting(const QString& personId, const QString& profileId) {
  const int row = m_people.indexOfId(personId);
  if(row < 0 || profileId != m_activeProfileId || m_people.items().at(row).state != QLatin1String("todo")) {
    return false;
  }
  const auto person = m_people.items().at(row);
  const UndoScope scope(this, tr_("person.stateUndone").arg(person.name));
  m_people.upsert(finishedWriting(person, m_waitingOn, QDateTime::currentDateTime()));
  scheduleSave();
  emit undoableToast(tr_("person.written").arg(person.name), 6);
  return true;
}

void AppController::checkPingsAt(const QDateTime& now) {
  if(inQuietHours(now)) {
    return;
  }
  const bool ru = m_language == QStringLiteral("ru");
  const QVariantMap safety = safetySettings();
  const bool nudges = safety.value(QStringLiteral("waitingOn"), false).toBool() && !immersion();
  const int days = qMax(1, safety.value(QStringLiteral("waitingDays"), 2).toInt());
  for(const Profile& profile : std::as_const(m_profiles)) {
    const bool active = profile.id == m_activeProfileId;
    const auto& people = active ? m_people.items() : profile.people;
    const auto& links = active ? std::as_const(m_waitingOn) : profile.waitingOn;
    for(const Person& p : people) {
      if(p.state == QLatin1String("todo") && p.remindHasTime && p.remindAt.isValid()) {
        const auto address = heap::notify::taskRef(profile.id, p.id);
        const auto generation = p.extra.value("askGeneration").toString();
        const auto call = heap::people::pingReminder(address, p.state, p.remindAt, p.remindHasTime, now);
        const auto key = generation.isEmpty() ? call.key : call.key + QLatin1Char('.') + generation;
        if(!call.due || reminderSent(key)) {
          continue;
        }
        const QString at = heap::text::formatTime(p.remindAt.time(), twelveHourClock());
        const QString when = call.late ? tr_("notify.remindLate").arg(at) : tr_("notify.remindBody").arg(at);
        const QString question = p.question.trimmed();
        const QString ref = address + QStringLiteral("/@") + heap::people::questionStamp(p.remindAt, generation);
        notifyTaskAt(ref,
                     profile.name + QStringLiteral(" · ") + tr_("ping.notifyTitle").arg(p.name),
                     question.isEmpty() ? when : question + QStringLiteral(" · ") + when,
                     QStringLiteral("ping"),
                     now);
      } else if(nudges && heap::people::waitingNudgeDue(p.state, p.stateAt, now, days) &&
                std::ranges::find(links, p.id, &WaitingOn::personId) == links.cend()) {
        // A linked question already has its own nudge and route to the task.
        const QString key = heap::people::waitingNudgeKey(heap::notify::taskRef(profile.id, p.id), p.stateAt);
        if(!reminderSent(key)) {
          markReminderSent(key, now);
          safetyNotify(QStringLiteral("waiting"),
                       tr_("ping.nudgeTitle"),
                       tr_("ping.nudgeBody").arg(p.name, heap::people::agoShort(p.stateAt, now, ru)),
                       {},
                       now,
                       profile.id);
        }
      }
    }
  }
}

// ── APP-160: focus mode ──

bool AppController::holdForImmersion(const HeldNotification& n) {
  const bool passMeetings = safetySettings().value(QStringLiteral("immersionPassMeetings"), true).toBool();
  if(heap::safety::immersionDelivery(n.kind, immersion(), passMeetings) == heap::safety::Delivery::Deliver) {
    return false;
  }
  // One of each is enough, and a long session keeps the newest.
  for(const HeldNotification& h : m_immersionHeld) {
    if(h.title == n.title && h.body == n.body && h.kind == n.kind && h.taskId == n.taskId && h.routeId == n.routeId) {
      return true;
    }
  }
  constexpr qsizetype kMaxHeld = 50;
  if(m_immersionHeld.size() >= kMaxHeld) {
    m_immersionHeld.removeFirst();
  }
  m_immersionHeld.append(n);
  emit immersionChanged();
  return true;
}

void AppController::startImmersion(const QString& preferredTaskId) {
  if(immersion()) {
    return;
  }
  // The task in front of the user: the one asked for, the one selected, the
  // one the current branch is for. None is fine: then it is only quiet.
  QString taskId;
  if(!preferredTaskId.isEmpty() && m_tasks.indexOfId(preferredTaskId) >= 0) {
    taskId = preferredTaskId;
  } else if(m_selectedTaskIdsList.size() == 1 && m_tasks.indexOfId(m_selectedTaskIdsList.constFirst()) >= 0) {
    taskId = m_selectedTaskIdsList.constFirst();
  }
  m_immersionProfileId = m_activeProfileId;
  const auto timer = runningTimer();
  if(taskId.isEmpty() && !timer.isEmpty()) {
    taskId = timer.value("id").toString();
    m_immersionProfileId = timer.value("profileId").toString();
  } else if(taskId.isEmpty() && !m_focusedTaskId.isEmpty() && m_tasks.indexOfId(m_focusedTaskId) >= 0) {
    taskId = m_focusedTaskId;
  }
  // The user may have started a second session before opening the first
  // session's digest. Keep it until they explicitly request delivery.
  m_immersionStartedAt = QDateTime::currentDateTime();
  m_immersionTaskId = taskId;
  m_immersionStartedTimer = false;
  if(!taskId.isEmpty() && m_immersionProfileId == m_activeProfileId &&
     !m_tasks.items().at(m_tasks.indexOfId(taskId)).timerStartedAt.isValid()) {
    startTaskTimer(taskId);
    m_immersionStartedTimer = true;
  }
  emit immersionChanged();
}

void AppController::stopImmersion() {
  if(!immersion()) {
    return;
  }
  const int minutes = heap::safety::immersionMinutes(m_immersionStartedAt.secsTo(QDateTime::currentDateTime()));
  // Only the timer focus mode started; one the user had running stays on.
  if(m_immersionStartedTimer) {
    const auto timer = runningTimer();
    if(timer.value("profileId").toString() == m_immersionProfileId && timer.value("id").toString() == m_immersionTaskId) {
      stopTaskTimer(m_immersionTaskId, m_immersionProfileId);
    }
  }
  m_immersionStartedAt = {};
  m_immersionTaskId.clear();
  m_immersionProfileId.clear();
  m_immersionStartedTimer = false;
  emit immersionChanged();
  emit immersionEnded(static_cast<int>(m_immersionHeld.size()), minutes);
}

void AppController::toggleImmersion(const QString& preferredTaskId) {
  if(immersion()) {
    stopImmersion();
  } else {
    startImmersion(preferredTaskId);
  }
}

int AppController::releaseImmersionHeld() {
  // A previous session's actionable toast can still be on screen.
  if(immersion() || m_immersionHeld.isEmpty()) {
    return 0;
  }
  const QVector<HeldNotification> held = std::exchange(m_immersionHeld, {});
  emit immersionChanged();
  const QDateTime now = QDateTime::currentDateTime();
  for(const HeldNotification& h : held) {
    if(h.taskId.isEmpty()) {
      if(h.routeId.isEmpty() || currentTaskSignal(h.kind, heap::notify::parseRoutingId(h.routeId).second)) {
        emit notification(h.title, h.body, h.kind, h.routeId);
      }
    } else {
      notifyTaskAt(h.taskId, h.title, h.body, h.kind, now);
    }
  }
  return static_cast<int>(held.size());
}

// ── APP-170: standup draft ──

QString AppController::standupDraft() {
  return standupDraftFor(QDate::currentDate());
}

QString AppController::standupDraftFor(const QDate& today) {
  const auto days = settingsMap().value(QStringLiteral("calendar")).toMap().value(QStringLiteral("workDays")).toList();
  auto f = heap::safety::standupInputs(m_tasks.items(), m_statuses, m_statusLog, m_events.items(), m_activeProfileId, today, days);
  // Branch matching gives us a short task key. Avoid attributing it to a
  // different workspace when that same key is in multiple profiles.
  QSet<QString> otherIds;
  for(const auto& p : m_profiles) {
    if(p.id != m_activeProfileId) {
      for(const auto& task : p.tasks) {
        otherIds.insert(task.id);
      }
    }
  }
  for(const auto& t : f.tasks) {
    if(otherIds.contains(t.id)) {
      continue;
    }
    for(const auto& c : m_taskCommits.value(heap::notify::taskRef(m_activeProfileId, t.id))) {
      const auto cm = c.toMap();
      f.commits.append({.taskId = t.id,
                        .subject = cm.value(QStringLiteral("subject")).toString(),
                        .at = cm.value(QStringLiteral("at")).toDateTime().toLocalTime()});
    }
  }
  return heap::safety::buildStandup(f, m_language == QStringLiteral("ru"));
}
