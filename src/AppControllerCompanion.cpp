// Companion mini-panel, smart URL lookup, persistent Scratchpad, explicit
// local Git repo discovery, and `tabless://` deep links.
// Kept out of AppController.cpp so the main controller does not grow.

#include "AppController.h"

#include "board/ColumnCategory.h"
#include "cal/Occurrences.h"
#include "cal/OutlookDesktop.h"
#include "git/BranchTaskMatcher.h"
#include "git/RemoteRepo.h"
#include "git/RepoDiscovery.h"
#include "integrations/Sprints.h"
#include "local/Checklist.h"
#include "local/DisplayDates.h"
#include "local/Effective.h"
#include "local/Sessions.h"
#include "notes/NoteId.h"
#include "platform/DeepLink.h"
#include "query/TaskQuery.h"
#include "text/LocaleFormat.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QThread>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <memory>
#include <utility>

void AppController::focusTaskAction(const QString& action, const QString& id, const QString& profileId, const QString& itemId) {
  const int profile = profileIndexOf(profileId);
  if(profile < 0 || id.isEmpty()) {
    return;
  }
  const auto& tasks = profileId == m_activeProfileId ? m_tasks.items() : m_profiles.at(profile).tasks;
  if(std::none_of(tasks.cbegin(), tasks.cend(), [&](const Task& t) {
       return t.id == id;
     })) {
    return;
  }
  if(action == "open") {
    emit openTaskRequested(id, profileId);
    return;
  }
  if(action == "pause") {
    stopTaskTimer(id, profileId);
    return;
  }
  if(action != "check" && action != "resume" && action != "done") {
    return;
  }
  const QString current = m_activeProfileId;
  setActiveProfileId(profileId);
  if(m_activeProfileId != profileId) {
    return;
  }
  if(action == "check") {
    toggleChecklistItem(id, itemId);
  } else if(action == "resume") {
    startTaskTimer(id);
  } else if(action == "done") {
    const int row = m_tasks.indexOfId(id);
    if(row >= 0 && statusCategory(m_tasks.items().at(row).status) != "done") {
      if(immersion() && id == m_immersionTaskId && profileId == m_immersionProfileId) {
        stopImmersion();
      }
      toggleDone({id});
    }
  }
  setActiveProfileId(current);
}

QVariantMap AppController::companionData() const {
  QVariantMap out;
  const QDateTime now = QDateTime::currentDateTime();
  const QDate today = now.date();

  // A paused immersion keeps its own task, even after a profile switch.
  QString activeId;
  QString profileId = m_activeProfileId;
  const auto timer = runningTimer();
  if(!timer.isEmpty()) {
    activeId = timer.value("id").toString();
    profileId = timer.value("profileId").toString();
  } else if(immersion()) {
    activeId = m_immersionTaskId;
    profileId = m_immersionProfileId;
  } else if(!m_focusedTaskId.isEmpty() && m_tasks.indexOfId(m_focusedTaskId) >= 0) {
    activeId = m_focusedTaskId;
  } else {
    for(const Task& t : m_tasks.items()) {
      if(!t.archived && isDoingStatus(t.status)) {
        activeId = t.id;
        break;
      }
    }
  }
  const int profile = profileIndexOf(profileId);
  if(!activeId.isEmpty() && profile >= 0) {
    const auto& p = m_profiles.at(profile);
    const auto& tasks = profileId == m_activeProfileId ? m_tasks.items() : p.tasks;
    for(const Task& t : tasks) {
      if(t.id != activeId) {
        continue;
      }
      const auto category = profileId == m_activeProfileId
                                ? statusCategory(t.status)
                                : heap::board::stageFor(heap::board::columnStages(p.statuses), t.status).category;
      out["activeTask"] = QVariantMap{{"id", t.id},
                                      {"profileId", profileId},
                                      {"profile", p.name},
                                      {"key", externalKeyOf(t).isEmpty() ? t.id : externalKeyOf(t)},
                                      {"title", t.title},
                                      {"status", t.status},
                                      {"category", category},
                                      {"tracked", !t.externalProvider.isEmpty()},
                                      {"branch", t.branch},
                                      {"isTiming", t.timerStartedAt.isValid()},
                                      {"startedAt", t.timerStartedAt},
                                      {"trackedSeconds", t.trackedSeconds},
                                      {"elapsed", timer.isEmpty() ? t.trackedSeconds : timer.value("seconds").toInt()},
                                      {"checklist", taskChecklist(t.id, profileId)}};
      break;
    }
  }

  // 2. Ongoing or next meeting today.
  const auto todayEvents = heap::cal::expandEvents(m_events.items(), today, today);
  const auto zone = QTimeZone::systemTimeZone();
  const CalEvent* bestEvent = nullptr;
  bool bestOngoing = false;
  QDateTime bestStart;
  QDate sourceDay;
  for(const auto& occurrence : todayEvents) {
    const auto& e = occurrence.event;
    if(!heap::cal::isMeeting(e)) {
      continue;
    }
    const auto start = heap::cal::wallInstant(e.date, e.start, zone);
    const auto end = heap::cal::wallInstant(e.endDate.isValid() ? e.endDate : e.date, e.end, zone);
    if(!start.isValid() || !end.isValid() || end <= now) {
      continue;
    }
    if(!bestEvent || start < bestStart) {
      bestEvent = &e;
      bestOngoing = start <= now;
      bestStart = start;
      sourceDay = occurrence.occurrenceDate;
    }
  }
  if(bestEvent != nullptr) {
    QVariantMap nm;
    nm[QStringLiteral("id")] = bestEvent->id;
    nm[QStringLiteral("title")] = bestEvent->title.isEmpty() ? tr_(QStringLiteral("event.newDefault")) : bestEvent->title;
    nm[QStringLiteral("date")] = bestEvent->date;
    nm[QStringLiteral("sourceDay")] = sourceDay.toString(Qt::ISODate);
    nm[QStringLiteral("start")] = bestEvent->start;
    nm[QStringLiteral("end")] = bestEvent->end;
    nm[QStringLiteral("time")] = heap::text::formatTime(heap::cal::hourToTime(bestEvent->start), twelveHourClock());
    nm[QStringLiteral("ongoing")] = bestOngoing;
    nm[QStringLiteral("inMinutes")] =
        bestOngoing ? 0 : qMax(1, static_cast<int>(std::lround(static_cast<double>(now.secsTo(bestStart)) / 60.0)));
    nm[QStringLiteral("url")] = heap::cal::meetingLink(*bestEvent);
    nm[QStringLiteral("location")] = bestEvent->location;
    out[QStringLiteral("nextMeeting")] = nm;
  }

  return out;
}

QVariantMap AppController::findTaskByExternalUrl(const QString& url) const {
  const QString address = url.trimmed();
  const QUrl want(address, QUrl::StrictMode);
  if(!want.isValid() || want.host().isEmpty() || !want.userInfo().isEmpty() || (want.scheme() != "https" && want.scheme() != "http")) {
    return {};
  }
  const auto describe = [](const Task* t) {
    return QVariantMap{{"id", t->id}, {"key", t->externalId.isEmpty() ? t->id : displayTicketKey(*t)}, {"title", t->title}};
  };
  const Task* result = nullptr;
  for(const Task& t : m_tasks.items()) {
    if(t.archived || !matchesTaskAddress(t, address)) {
      continue;
    }
    if(result) {
      return {};
    }
    result = &t;
  }
  if(result) {
    return describe(result);
  }

  // A pasted address can also point to a local investigation. It must
  // match a complete URL in exactly one note, never a prefix of another id.
  static const QRegularExpression link(QStringLiteral(R"(https?://[^\s<>"\x{60}\x{5D}\x{29}]+)"),
                                       QRegularExpression::CaseInsensitiveOption);
  const auto mentions = [&](const QString& text) {
    if(!text.contains(want.host(), Qt::CaseInsensitive)) {
      return false;
    }
    auto addresses = link.globalMatch(text);
    while(addresses.hasNext()) {
      QString raw = addresses.next().captured();
      while(raw.endsWith('.') || raw.endsWith(',')) {
        raw.chop(1);
      }
      const QUrl candidate(raw, QUrl::StrictMode);
      if(candidate.isValid() && want.matches(candidate, QUrl::StripTrailingSlash | QUrl::NormalizePathSegments)) {
        return true;
      }
    }
    return false;
  };
  for(const Task& t : m_tasks.items()) {
    if(t.archived || (!mentions(t.desc) && !mentions(t.local.notes))) {
      continue;
    }
    if(result) {
      return {};
    }
    result = &t;
  }
  return result ? describe(result) : QVariantMap();
}

QVariantMap AppController::scratchpadDocument() const {
  const int profile = profileIndexOf(m_activeProfileId);
  if(profile < 0) {
    return {};
  }
  const auto id = m_profiles.at(profile).extra.value("scratchpadNoteId").toString();
  const bool exists = !id.isEmpty() && m_notes.indexOfId(id) >= 0;
  QVariantMap doc{{"profileId", m_activeProfileId}, {"noteId", exists ? id : QString()}, {"text", QString()}};
  if(exists) {
    doc["text"] = id == m_activeNoteId ? m_notesState : noteBody(id);
  }
  // Legacy scratchpads have no marker. An ordinary pinned note could
  // have exactly the same title, so only offer an explicit choice.
  if(id.isEmpty()) {
    for(const auto& note : m_notes.items()) {
      if(!note.pinned || !note.folder.isEmpty() || !note.vaultPath.isEmpty() ||
         (note.title != QStringLiteral("Scratchpad") && note.title != QStringLiteral("Черновик"))) {
        continue;
      }
      if(doc.contains("candidateId")) {
        doc.remove("candidateId");
        doc.remove("candidateTitle");
        break;
      }
      doc["candidateId"] = note.id;
      doc["candidateTitle"] = note.title;
    }
  }
  return doc;
}

bool AppController::usePinnedScratchpad(const QVariantMap& original) {
  const auto doc = scratchpadDocument();
  const auto id = original.value("candidateId").toString();
  const int profile = profileIndexOf(m_activeProfileId);
  if(profile < 0 || id.isEmpty() || doc != original) {
    return false;
  }
  m_profiles[profile].extra["scratchpadNoteId"] = id;
  scheduleSave();
  emit profilesChanged();
  return true;
}

QString AppController::createScratchpadNote(const QString& text, bool recovered) {
  const auto title = m_language == QLatin1String("ru") ? QStringLiteral("Черновик") : QStringLiteral("Scratchpad");
  const QString id = storeTextNote(title, text, !recovered);
  if(recovered) {
    const int row = m_notes.indexOfId(id);
    if(row >= 0) {
      emit toast(tr_("scratch.conflict").arg(m_notes.items().at(row).title), QStringLiteral("warning"));
    }
  }
  return id;
}

QString AppController::storeTextNote(const QString& title, const QString& text, bool asScratchpad) {
  const int profile = profileIndexOf(m_activeProfileId);
  if(profile < 0) {
    return {};
  }
  Note n;
  n.id = heap::notes::unusedNoteId(m_notes.items());
  n.title = title;
  for(int suffix = 2; noteTitleTaken(n.title, {}, {}); ++suffix) {
    n.title = QStringLiteral("%1 (%2)").arg(title).arg(suffix);
  }
  n.body = text;
  n.created = n.updated = QDateTime::currentDateTime();
  n.pinned = true;
  if(asScratchpad) {
    m_profiles[profile].extra["scratchpadNoteId"] = n.id;
  }
  // Writing in a small widget must not navigate Notes or change the note
  // to which a subsequent quick capture is appended.
  m_notes.upsert(n);
  scheduleSave();
  return n.id;
}

// A debounced note or Docs edit met a different version of its source.
// Creating the copy must never navigate, flush an editor again, publish to
// a Vault, or redirect the next quick note to the recovery copy.
QString AppController::preserveEditorDraft(const QString& profileId, const QString& title, const QString& text) {
  if(profileId.isEmpty() || profileId != m_activeProfileId) {
    return {};
  }
  const QString caption = tr_("task.recoveredEdit").arg(title.isEmpty() ? tr_("notes.untitled") : title);
  const QString id = storeTextNote(caption, text, false);
  const int row = m_notes.indexOfId(id);
  if(row < 0) {
    return {};
  }
  const auto message = tr_("notes.recoveredEdit").arg(m_notes.items().at(row).title);
  emit quickNoteSaved(message, profileId, id, -1);
  return id;
}

QString AppController::scratchpadNoteId() {
  const auto id = scratchpadDocument().value("noteId").toString();
  return id.isEmpty() ? createScratchpadNote({}, false) : id;
}

QString AppController::scratchpadText() const {
  return scratchpadDocument().value("text").toString();
}

void AppController::setScratchpadText(const QString& text) {
  saveScratchpad(scratchpadDocument(), text);
}

bool AppController::saveScratchpad(const QVariantMap& original, const QString& text) {
  const auto profile = original.value("profileId").toString();
  if(profile.isEmpty() || profile != m_activeProfileId) {
    return false;
  }
  const auto id = original.value("noteId").toString();
  if(!id.isEmpty() && id == m_activeNoteId) {
    emit aboutToChangeActiveNote();
    syncActiveNoteBody();
  }
  const auto now = scratchpadDocument();
  if(now.value("profileId").toString() != profile) {
    return false;
  }
  if(now.value("noteId").toString() != id || now.value("text") != original.value("text")) {
    if(now.value("text").toString() == text && now.value("noteId").toString() == id) {
      return true;
    }
    createScratchpadNote(text, true);
    return false;
  }
  if(now.value("text").toString() == text) {
    return true;
  }
  if(id.isEmpty()) {
    return !createScratchpadNote(text, false).isEmpty();
  }
  setNoteBody(id, text);
  return true;
}

void AppController::discoverLocalRepos() {
  const auto git = settingsMap().value(QStringLiteral("git")).toMap();
  const auto watched = git.value(QStringLiteral("watchedRepos")).toStringList();
  const auto legacy = git.value(QStringLiteral("repos")).toStringList();
  const auto choices = std::make_shared<QVariantList>();
  auto* scan = QThread::create([watched, legacy, choices] {
    QStringList paths = legacy;
    for(const auto& repo : heap::git::probeLocalDevEnvironment(watched).repos) {
      paths.append(repo.path);
    }
    QSet<QString> seen;
    for(const auto& path : watched) {
      seen.insert(QDir::cleanPath(path));
    }
    for(const auto& name : std::as_const(paths)) {
      if(!QDir::isAbsolutePath(name)) {
        continue;
      }
      const QString path = QDir::cleanPath(name);
      if(seen.contains(path)) {
        continue;
      }
      const auto dir = heap::git::BranchTaskMatcher::resolveGitDir(path);
      if(dir.isEmpty()) {
        continue;
      }
      QFile head(QDir(dir).filePath(QStringLiteral("HEAD")));
      if(!head.open(QIODevice::ReadOnly)) {
        continue;
      }
      QString branch = QString::fromUtf8(head.readLine(512)).trimmed();
      if(branch.startsWith(QStringLiteral("ref: refs/heads/"))) {
        branch.remove(0, 16);
      } else {
        branch = QStringLiteral("HEAD ") + branch.left(10);
      }
      choices->append(QVariantMap{{"path", path}, {"branch", branch}});
      seen.insert(path);
    }
  });
  connect(scan, &QThread::finished, this, [this, choices] {
    emit localReposFound(*choices);
  });
  connect(scan, &QThread::finished, scan, &QObject::deleteLater);
  scan->start(QThread::LowPriority);
}

bool AppController::addLocalRepoFolder(const QUrl& folder) {
  return folder.isLocalFile() && addDiscoveredRepos({folder.toLocalFile()}) > 0;
}

int AppController::addDiscoveredRepos(const QStringList& paths) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject gitObj = root.value(QStringLiteral("git")).toObject();
  QJsonArray arr = gitObj.value(QStringLiteral("watchedRepos")).toArray();
  const auto key = [](const QString& path) {
#ifdef Q_OS_WIN
    return QDir::cleanPath(path).toCaseFolded();
#else
    return QDir::cleanPath(path);
#endif
  };
  QSet<QString> existing;
  for(const QJsonValue& v : arr) {
    existing.insert(key(v.toString()));
  }
  int added = 0;
  for(const QString& raw : paths) {
    const QString clean = QDir::cleanPath(raw.trimmed());
    if(existing.contains(key(clean))) {
      continue;
    }
    const auto dir =
        QDir::isAbsolutePath(clean) && !heap::git::isCloneAddress(raw) ? heap::git::BranchTaskMatcher::resolveGitDir(clean) : QString();
    if(dir.isEmpty() || !QFileInfo(QDir(dir).filePath(QStringLiteral("HEAD"))).isFile()) {
      emit toast(tr_("git.repo.invalid").arg(raw), QStringLiteral("warning"));
      continue;
    }
    arr.append(clean);
    existing.insert(key(clean));
    ++added;
  }
  if(added > 0) {
    gitObj[QStringLiteral("watchedRepos")] = arr;
    root[QStringLiteral("git")] = gitObj;
    setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  }
  return added;
}

QString AppController::taskDeepLink(const QString& taskId) const {
  return heap::platform::taskDeepLink(taskId, m_activeProfileId);
}

QString AppController::noteDeepLink(const QString& noteId, int line) const {
  return heap::platform::noteDeepLink(noteId, m_activeProfileId, line);
}

QString AppController::docPageDeepLink(const QString& pageId, int line) const {
  return heap::platform::docPageDeepLink(pageId, m_activeProfileId, line);
}

bool AppController::handleDeepLink(const QString& rawUri) {
  const auto parsed = heap::platform::parseDeepLink(rawUri);
  if(!parsed) {
    return false;
  }
  switch(parsed->kind) {
    case heap::platform::DeepLink::Kind::Task:
    case heap::platform::DeepLink::Kind::DocPage:
    case heap::platform::DeepLink::Kind::Note: {
      emit flushEditorsRequested();
      const bool note = parsed->kind == heap::platform::DeepLink::Kind::Note;
      const bool page = parsed->kind == heap::platform::DeepLink::Kind::DocPage;
      QString owner;
      QString id;
      int count = 0;
      bool lineMissing = false;
      const auto profiles = profilesSnapshot();
      for(const auto& p : profiles) {
        if(!parsed->profile.isEmpty() && parsed->profile != p.id) {
          continue;
        }
        const auto record = [&](const QString& resolved, const QString& body) {
          owner = p.id;
          id = resolved;
          ++count;
          lineMissing = parsed->line >= 0 && parsed->line > body.count(QLatin1Char('\n'));
        };
        if(note || page) {
          const auto match = [&](const auto& items) {
            for(const auto& item : items) {
              if(item.id == parsed->target) {
                record(item.id, item.body);
              }
            }
          };
          if(note) {
            match(p.id == m_activeProfileId ? m_notes.items() : p.notes);
          } else {
            match(p.id == m_activeProfileId ? m_docPages.items() : p.docPages);
          }
        } else {
          for(const auto& task : p.tasks) {
            if(matchesTaskAddress(task, parsed->target)) {
              record(task.id, parsed->section == QLatin1String("localNotes") ? task.local.notes : task.desc);
            }
          }
        }
      }
      if(count != 1) {
        emit deepLinkShowWindowRequested();
        const auto* missing = note ? "notes.link.noNote" : "notes.link.noTask";
        const auto* key = page ? "deepLink.noPage" : missing;
        emit toast(tr_(count > 1 ? "deepLink.ambiguous" : key).arg(parsed->target), QStringLiteral("warning"));
        return true;
      }
      // Main resolves an open draft before changing profile or replacing the
      // current document, and rechecks the owner once that decision completes.
      const int line = lineMissing ? -1 : parsed->line;
      if(note) {
        emit openQuickNoteRequested(owner, id, line);
      } else if(page || line >= 0) {
        emit openKnowledgeMatchRequested(QVariantMap{{"id", id},
                                                     {"kind", page ? QStringLiteral("docPage") : QStringLiteral("task")},
                                                     {"profileId", owner},
                                                     {"section", parsed->section},
                                                     {"line", line}});
      } else {
        emit openTaskRequested(id, owner);
      }
      if(lineMissing) {
        emit toast(tr_("notes.incident.moved"), QStringLiteral("warning"));
      }
      return true;
    }
    case heap::platform::DeepLink::Kind::Capture:
      emit deepLinkCaptureRequested(parsed->target);
      return true;
    case heap::platform::DeepLink::Kind::Companion:
      emit companionRequested();
      return true;
    case heap::platform::DeepLink::Kind::Today:
      setSelectedDate(today());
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

void AppController::clearWorkspaceBackground() {
  const QDir wsDir(QDir(dataDir()).filePath(QStringLiteral("workspace")));
  if(!wsDir.exists()) {
    return;
  }
  const QStringList files = wsDir.entryList({QStringLiteral("bg*.png")}, QDir::Files);
  for(const QString& f : files) {
    QFile::remove(wsDir.filePath(f));
  }
}

// A widget filters and sorts the same task set as the main window. Only
// materialize the visible page, so a count never depends on the page size.
QVariantMap AppController::widgetTaskPage(const QVariantMap& options, int offset, int limit) const {
  const QString type = options.value("type").toString();
  const QString status = options.value("statusId").toString();
  const QString pinned = options.value("taskId").toString();
  const QString sprintKey = options.value("sprintKey").toString();
  const QString query = options.value("query").toString().trimmed();
  const QString order = options.value("sortBy", type == "deadlines" ? "due" : "manual").toString();
  const bool summary = type == "summary";
  const auto contains = options.value("contains").toString().trimmed();
  const auto planDate = options.value("day").toDate();
  const auto& items = m_tasks.items();
  const auto& today = m_today;
  const auto now = QDateTime::currentDateTime();
  if(summary) {
    QSet<QString> closed;
    for(const auto& change : m_statusLog) {
      if(change.at.toLocalTime().date() == today && statusCategory(change.to) == "done" && statusCategory(change.from) != "done") {
        closed.insert(change.taskId);
      }
    }
    int open = 0;
    int doing = 0;
    int done = 0;
    int doneToday = 0;
    int urgent = 0;
    int overdue = 0;
    int branch = 0;
    qint64 seconds = 0;
    for(const auto& t : items) {
      seconds += heap::local::sessions::secondsOn(t.local.sessions, today, t.timerStartedAt, now);
      const bool complete = statusCategory(t.status) == "done";
      if(complete && closed.contains(t.id)) {
        ++doneToday;
      }
      if(t.archived) {
        continue;
      }
      if(complete) {
        ++done;
        continue;
      }
      ++open;
      if(isDoingStatus(t.status)) {
        ++doing;
      }
      const auto priority = heap::local::effectivePriority(t);
      if(priority == "P0" || priority == "P1") {
        ++urgent;
      }
      if(heap::local::overdueOn(t, today, complete)) {
        ++overdue;
      }
      if(!t.branch.trimmed().isEmpty()) {
        ++branch;
      }
    }
    return {{"open", open},
            {"prog", doing},
            {"done", done},
            {"doneToday", doneToday},
            {"mins", qRound(static_cast<double>(seconds) / 60.0)},
            {"urgent", urgent},
            {"overdue", overdue},
            {"branch", branch}};
  }

  if(type == "statusColumn" && (status.isEmpty() || statusIndexOf(status) < 0)) {
    return {{"error", tr_("ws.widget.missingColumn").arg(status)}, {"rows", QVariantList{}}, {"total", 0}};
  }
  const auto parsed = compileTaskQuery_(query);
  if(!parsed.unknownClauses().isEmpty()) {
    return {{"error", tr_("ws.widget.badFilter").arg(parsed.unknownClauses().join(", "))}, {"rows", QVariantList{}}, {"total", 0}};
  }
  const auto free = parsed.freeText();
  QVector<const Task*> matches;
  for(int row = 0; row < items.size(); ++row) {
    const auto& t = items.at(row);
    if((!pinned.isEmpty() && t.id != pinned) || (t.archived && !parsed.asksArchived())) {
      continue;
    }
    if(!sprintKey.isEmpty() && heap::integrations::sprintOf(t).key != sprintKey) {
      continue;
    }
    if(type == "unscheduled" && t.scheduledAt.isValid() && (t.scheduledHasTime || t.scheduledAt.date() != planDate)) {
      continue;
    }
    if(!contains.isEmpty() && !t.id.contains(contains, Qt::CaseInsensitive) && !t.title.contains(contains, Qt::CaseInsensitive) &&
       !displayTicketKey(t).contains(contains, Qt::CaseInsensitive) && !t.branch.contains(contains, Qt::CaseInsensitive)) {
      continue;
    }
    if(type == "statusColumn" && t.status != status) {
      continue;
    }
    if(type == "inProgress" && (!isDoingStatus(t.status) || statusCategory(t.status) == "done")) {
      continue;
    }
    if(type == "deadlines") {
      const auto due = heap::local::displayDueAt(t);
      if(!due.isValid() || due.date() > today || statusCategory(t.status) == "done") {
        continue;
      }
    }
    if(!query.isEmpty()) {
      const auto hay = m_tasks.searchTextAt(row);
      if((!free.isEmpty() && !heap::query::textMatches(hay, free)) || (parsed.isQuery() && !parsed.matches(t, hay))) {
        continue;
      }
    }
    matches.append(&t);
  }

  const int count = static_cast<int>(matches.size());
  const int from = qBound(0, offset, count);
  const int end = from + qBound(0, limit, count - from);
  const auto before = [&](const Task* a, const Task* b) {
    if(order == "priority") {
      const auto pa = heap::local::effectivePriority(*a);
      const auto pb = heap::local::effectivePriority(*b);
      if(pa != pb) {
        return !pa.isEmpty() && (pb.isEmpty() || pa < pb);
      }
    } else if(order == "due") {
      const auto da = heap::local::displayDueAt(*a);
      const auto db = heap::local::displayDueAt(*b);
      if(da != db) {
        return da.isValid() && (!db.isValid() || da < db);
      }
    }
    return a->rank == b->rank ? a->id < b->id : a->rank < b->rank;
  };
  if(end > from) {
    std::partial_sort(matches.begin(), matches.begin() + end, matches.end(), before);
  }
  QVariantList rows;
  rows.reserve(end - from);
  for(int index = from; index < end; ++index) {
    const Task& t = *matches.at(index);
    const auto progress = heap::local::checklist::progress(t.local.checklist);
    const int next = heap::local::checklist::nextStep(t.local.checklist);
    const auto key = displayTicketKey(t);
    const auto due = heap::local::displayDueAt(t);
    rows.append(QVariantMap{{"id", t.id},
                            {"key", key.isEmpty() ? t.id : key},
                            {"title", t.title},
                            {"status", t.status},
                            {"category", statusCategory(t.status)},
                            {"priority", heap::local::effectivePriority(t)},
                            {"branch", t.branch},
                            {"dueAt", due.isValid() ? QVariant(due) : QVariant()},
                            {"dueHasTime", heap::local::effectiveDueHasTime(t)},
                            {"scheduledAt", heap::local::displayScheduledAt(t)},
                            {"scheduledHasTime", t.scheduledHasTime},
                            {"isTiming", t.timerStartedAt.isValid()},
                            {"checklistDone", progress.done},
                            {"checklistTotal", progress.total},
                            {"nextStep", next >= 0 ? t.local.checklist.at(next).text : QString()},
                            {"nextStepId", next >= 0 ? t.local.checklist.at(next).id : QString()}});
  }
  return {{"rows", rows}, {"total", count}, {"more", end < count}};
}

QVariantList AppController::queryTasksForWidget(const QString& query, int limit) const {
  const auto text = query.trimmed();
  return widgetTaskPage({{"query", text.isEmpty() ? QStringLiteral("is:open") : text}}, 0, limit).value("rows").toList();
}
