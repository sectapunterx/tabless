// Companion mini-panel, smart URL lookup, persistent Scratchpad, explicit
// local Git repo discovery, and `tabless://` deep links.
// Kept out of AppController.cpp so the main controller does not grow.

#include "AppController.h"

#include "cal/Occurrences.h"
#include "cal/OutlookDesktop.h"
#include "git/RepoDiscovery.h"
#include "platform/DeepLink.h"
#include "text/LocaleFormat.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

#include <cmath>

namespace {

QString normalizeUrlKey(QString u) {
  u = u.trimmed();
  const int q = u.indexOf(QLatin1Char('?'));
  if(q >= 0) {
    u = u.left(q);
  }
  const int h = u.indexOf(QLatin1Char('#'));
  if(h >= 0) {
    u = u.left(h);
  }
  while(u.endsWith(QLatin1Char('/'))) {
    u.chop(1);
  }
  return u.toLower();
}

}  // namespace

QVariantMap AppController::companionData() const {
  QVariantMap out;
  const QDateTime now = QDateTime::currentDateTime();
  const QDate today = now.date();
  const double nowHour = now.time().hour() + now.time().minute() / 60.0;

  // 1. Active task: running timer first, else git-focused task, else first In Progress task.
  QString activeId;
  const QVariantMap timer = runningTimer();
  if(!timer.value(QStringLiteral("id")).toString().isEmpty()) {
    activeId = timer.value(QStringLiteral("id")).toString();
  } else if(!m_focusedTaskId.isEmpty() && m_tasks.indexOfId(m_focusedTaskId) >= 0) {
    activeId = m_focusedTaskId;
  } else {
    for(const Task& t : m_tasks.items()) {
      if(!t.archived && t.status == QLatin1String("prog")) {
        activeId = t.id;
        break;
      }
    }
  }

  if(!activeId.isEmpty()) {
    const int row = m_tasks.indexOfId(activeId);
    if(row >= 0) {
      const Task& t = m_tasks.items().at(row);
      QVariantMap at;
      at[QStringLiteral("id")] = t.id;
      at[QStringLiteral("key")] = externalKeyOf(t).isEmpty() ? t.id : externalKeyOf(t);
      at[QStringLiteral("title")] = t.title;
      at[QStringLiteral("branch")] = t.branch;
      at[QStringLiteral("isTiming")] = t.timerStartedAt.isValid();
      at[QStringLiteral("elapsed")] = elapsedSecondsFor(t.id);
      at[QStringLiteral("checklist")] = taskChecklist(t.id);
      out[QStringLiteral("activeTask")] = at;
    }
  }

  // 2. Ongoing or next meeting today.
  const QVector<CalEvent> todayEvents = heap::cal::expandedEvents(m_events.items(), today, today);
  const CalEvent* bestEvent = nullptr;
  bool bestOngoing = false;
  double bestStart = 25.0;
  for(const CalEvent& e : todayEvents) {
    if(e.allDay || e.date != today || e.response == QLatin1String("declined") || e.type == QLatin1String("focus")) {
      continue;
    }
    const bool ongoing = (e.start <= nowHour && e.end > nowHour);
    if(ongoing) {
      if(!bestOngoing || e.start < bestStart) {
        bestEvent = &e;
        bestOngoing = true;
        bestStart = e.start;
      }
    } else if(!bestOngoing && e.start > nowHour && e.start < bestStart) {
      bestEvent = &e;
      bestStart = e.start;
    }
  }
  if(bestEvent != nullptr) {
    QVariantMap nm;
    nm[QStringLiteral("id")] = bestEvent->id;
    nm[QStringLiteral("title")] = bestEvent->title.isEmpty() ? tr_(QStringLiteral("event.newDefault")) : bestEvent->title;
    nm[QStringLiteral("date")] = bestEvent->date;
    nm[QStringLiteral("start")] = bestEvent->start;
    nm[QStringLiteral("end")] = bestEvent->end;
    nm[QStringLiteral("time")] = heap::text::formatTime(heap::cal::hourToTime(bestEvent->start), twelveHourClock());
    nm[QStringLiteral("ongoing")] = bestOngoing;
    nm[QStringLiteral("inMinutes")] = bestOngoing ? 0 : qMax(1, static_cast<int>(std::lround((bestEvent->start - nowHour) * 60.0)));
    const QString joinUrl = !bestEvent->url.isEmpty() ? bestEvent->url : heap::cal::firstMeetingUrl(bestEvent->location, bestEvent->notes);
    nm[QStringLiteral("url")] = joinUrl;
    out[QStringLiteral("nextMeeting")] = nm;
  }

  // 3. Top waiting-on-me rows (MR + ticket waits).
  const QVariantList waits = mrWaitRows();
  QVariantList topWaits;
  for(const QVariant& v : waits) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("leaving")).toBool()) {
      continue;
    }
    topWaits.append(m);
    if(topWaits.size() >= 5) {
      break;
    }
  }
  out[QStringLiteral("waits")] = topWaits;
  return out;
}

QVariantMap AppController::findTaskByExternalUrl(const QString& url) const {
  const QString want = normalizeUrlKey(url);
  if(want.isEmpty()) {
    return {};
  }
  for(const Task& t : m_tasks.items()) {
    if(t.archived) {
      continue;
    }
    bool match = (!t.externalUrl.isEmpty() && normalizeUrlKey(t.externalUrl) == want);
    if(!match && !t.desc.isEmpty() && t.desc.toLower().contains(want)) {
      match = true;
    }
    if(!match && !t.local.notes.isEmpty() && t.local.notes.toLower().contains(want)) {
      match = true;
    }
    if(match) {
      QVariantMap m;
      m[QStringLiteral("id")] = t.id;
      m[QStringLiteral("key")] = externalKeyOf(t).isEmpty() ? t.id : externalKeyOf(t);
      m[QStringLiteral("title")] = t.title;
      return m;
    }
  }
  return {};
}

QString AppController::scratchpadNoteId() {
  const QString ruTitle = QStringLiteral("Черновик");
  const QString enTitle = QStringLiteral("Scratchpad");
  for(const Note& n : m_notes.items()) {
    if(n.folder.isEmpty() && (n.title == enTitle || n.title == ruTitle)) {
      return n.id;
    }
  }
  const QString title = (m_language == QLatin1String("ru")) ? ruTitle : enTitle;
  const QString id = newNote(title, QString());
  if(!id.isEmpty()) {
    setNotePinned(id, true);
  }
  return id;
}

QString AppController::scratchpadText() const {
  const QString ruTitle = QStringLiteral("Черновик");
  const QString enTitle = QStringLiteral("Scratchpad");
  for(const Note& n : m_notes.items()) {
    if(n.folder.isEmpty() && (n.title == enTitle || n.title == ruTitle)) {
      return n.body;
    }
  }
  return {};
}

void AppController::setScratchpadText(const QString& text) {
  const QString id = scratchpadNoteId();
  if(!id.isEmpty()) {
    setNoteBody(id, text);
  }
}

QVariantMap AppController::discoverLocalRepos() const {
  const QStringList existing = settingsMap().value(QStringLiteral("git")).toMap().value(QStringLiteral("repos")).toStringList();
  const heap::git::EnvironmentProbe probe = heap::git::probeLocalDevEnvironment(existing);
  QVariantList list;
  for(const auto& r : probe.repos) {
    QVariantMap m;
    m[QStringLiteral("path")] = r.path;
    m[QStringLiteral("name")] = r.name;
    list.append(m);
  }
  QVariantMap out;
  out[QStringLiteral("repos")] = list;
  out[QStringLiteral("hasGit")] = probe.hasGit;
  out[QStringLiteral("hasGh")] = probe.hasGh;
  out[QStringLiteral("hasGlab")] = probe.hasGlab;
  return out;
}

int AppController::addDiscoveredRepos(const QStringList& paths) {
  if(paths.isEmpty()) {
    return 0;
  }
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject gitObj = root.value(QStringLiteral("git")).toObject();
  QJsonArray arr = gitObj.value(QStringLiteral("repos")).toArray();
  QSet<QString> existing;
  for(const QJsonValue& v : arr) {
    existing.insert(v.toString().toLower());
  }
  int added = 0;
  for(const QString& raw : paths) {
    const QString clean = raw.trimmed();
    if(clean.isEmpty() || existing.contains(clean.toLower())) {
      continue;
    }
    arr.append(clean);
    existing.insert(clean.toLower());
    ++added;
  }
  if(added > 0) {
    gitObj[QStringLiteral("repos")] = arr;
    root[QStringLiteral("git")] = gitObj;
    setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  }
  return added;
}

QString AppController::taskDeepLink(const QString& taskId) const {
  return heap::platform::taskDeepLink(taskId);
}

QString AppController::noteDeepLink(const QString& noteId) const {
  return heap::platform::noteDeepLink(noteId);
}

bool AppController::handleDeepLink(const QString& rawUri) {
  const auto parsed = heap::platform::parseDeepLink(rawUri);
  if(!parsed) {
    return false;
  }
  switch(parsed->kind) {
    case heap::platform::DeepLink::Kind::Task: {
      // Search active profile first, then others by id or tracker key.
      QString resolved = taskIdForBranchMatch(parsed->target);
      if(!resolved.isEmpty() && m_tasks.indexOfId(resolved) >= 0) {
        emit openTaskRequested(resolved, m_activeProfileId);
        return true;
      }
      for(const Profile& p : m_profiles) {
        for(const Task& t : p.tasks) {
          if(t.id.compare(parsed->target, Qt::CaseInsensitive) == 0 || externalKeyOf(t).compare(parsed->target, Qt::CaseInsensitive) == 0) {
            emit openTaskRequested(t.id, p.id);
            return true;
          }
        }
      }
      emit toast(tr_(QStringLiteral("notes.link.noTask")).arg(parsed->target), QStringLiteral("warning"));
      return true;
    }
    case heap::platform::DeepLink::Kind::Note: {
      if(m_notes.indexOfId(parsed->target) >= 0) {
        setActiveNoteId(parsed->target);
        setCurrentView(QStringLiteral("notes"));
        emit openNoteRequested(parsed->target);
        return true;
      }
      emit toast(tr_(QStringLiteral("notes.link.noNote")).arg(parsed->target), QStringLiteral("warning"));
      return true;
    }
    case heap::platform::DeepLink::Kind::Capture:
      emit deepLinkCaptureRequested(parsed->target);
      return true;
    case heap::platform::DeepLink::Kind::Companion:
      emit companionRequested();
      return true;
    case heap::platform::DeepLink::Kind::Today:
      setCurrentView(QStringLiteral("today"));
      emit deepLinkShowWindowRequested();
      return true;
  }
  return false;
}

QString AppController::expandSnippet(const QString& text) const {
  QString out = text;
  if(!out.contains(QStringLiteral("{{"))) {
    return out;
  }
  QString taskId = runningTimer().value(QStringLiteral("id")).toString();
  if(taskId.isEmpty() && !m_focusedTaskId.isEmpty() && m_tasks.indexOfId(m_focusedTaskId) >= 0) {
    taskId = m_focusedTaskId;
  }
  if(!taskId.isEmpty()) {
    const int row = m_tasks.indexOfId(taskId);
    if(row >= 0) {
      const Task& t = m_tasks.items().at(row);
      const QString ext = externalKeyOf(t);
      const QString shown = ext.isEmpty() ? t.id : ext;
      out.replace(QStringLiteral("{{task_id}}"), shown);
    }
  }
  if(!m_focusedBranch.isEmpty()) {
    out.replace(QStringLiteral("{{branch}}"), m_focusedBranch);
  }
  out.replace(QStringLiteral("{{today}}"), QDate::currentDate().toString(Qt::ISODate));
  return out;
}
