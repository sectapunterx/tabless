// Developer-focused utilities & personal workflows:
//   Priority 1 (ON by default):
//     - Period retrospective & Brag Document (quarter / half / year / all)
//     - Instant Dev Utilities (Ctrl+K + global hotkey)
//     - Error / stacktrace memory (searchErrorMemory + Post-Mortem note)
//     - Terminal debug log (appendTaskDebugLog)
//     - Soft personal WIP limit & Cycle Time
//   Priority 2 (OFF by default under Settings -> Safety -> Developer tools):
//     - Context breadcrumb ("Where I left off")
//     - Deep Work Budget on Today
//     - Branch TODO / FIXME scanner

#include "AppController.h"

#include "board/ColumnCategory.h"
#include "cal/Occurrences.h"
#include "devtools/CycleTime.h"
#include "devtools/DevUtils.h"
#include "git/BranchTodoScanner.h"
#include "git/GitRunner.h"
#include "git/GitWatcher.h"
#include "git/RemoteRepo.h"
#include "platform/Paths.h"
#include "recap/PeriodRetro.h"
#include "safety/ErrorSignature.h"
#include "text/LocaleFormat.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QTime>

#include <algorithm>
#include <cmath>

namespace {

QString breadcrumbsPath() {
  const QString env = qEnvironmentVariable("HEAP_DATA_DIR").trimmed();
  const QString dir = env.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) : env;
  return QDir(dir).filePath(QStringLiteral("dev_breadcrumbs.json"));
}

QJsonObject loadBreadcrumbsJson() {
  QFile f(breadcrumbsPath());
  if(!f.open(QIODevice::ReadOnly)) {
    return {};
  }
  return QJsonDocument::fromJson(f.readAll()).object();
}

void writeBreadcrumbsJson(const QJsonObject& root) {
  const QString path = breadcrumbsPath();
  QDir().mkpath(QFileInfo(path).absolutePath());
  QSaveFile out(path);
  if(!out.open(QIODevice::WriteOnly)) {
    return;
  }
  out.write(QJsonDocument(root).toJson(QJsonDocument::Compact));
  out.commit();
}

QSet<QString> statusIdsInCategory(const QVariantList& statuses, const QString& want) {
  QSet<QString> out;
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    const QString id = m.value(QStringLiteral("id")).toString();
    const QString cat = m.value(QStringLiteral("category")).toString();
    if(want == QLatin1String("doing")) {
      if(m.value(QStringLiteral("doing")).toBool() || cat == QLatin1String("prog") || cat == QLatin1String("review") ||
         id == QLatin1String("prog") || id == QLatin1String("half") || id == QLatin1String("review")) {
        out.insert(id);
      }
    } else if(cat == want) {
      out.insert(id);
    } else if(cat.isEmpty() && want == QLatin1String("done") && (id == QLatin1String("done") || id == QLatin1String("archived"))) {
      out.insert(id);
    }
  }
  if(want == QLatin1String("done") && out.isEmpty()) {
    out.insert(QStringLiteral("done"));
  }
  if(want == QLatin1String("doing") && out.isEmpty()) {
    out.insert(QStringLiteral("prog"));
  }
  return out;
}

QString fmtHour(double h) {
  const int totalMins = static_cast<int>(std::round(h * 60.0));
  const int hh = std::clamp(totalMins / 60, 0, 24);
  const int mm = std::clamp(totalMins % 60, 0, 59);
  return QStringLiteral("%1:%2").arg(hh, 2, 10, QLatin1Char('0')).arg(mm, 2, 10, QLatin1Char('0'));
}

}  // namespace

QVariantMap AppController::devToolsSettings() const {
  const QVariantMap raw = settingsMap().value(QStringLiteral("devTools")).toMap();
  return {
      // Priority 1: ON by default
      {QStringLiteral("retrospective"), raw.value(QStringLiteral("retrospective"), true).toBool()},
      {QStringLiteral("devUtils"), raw.value(QStringLiteral("devUtils"), true).toBool()},
      {QStringLiteral("errorMemory"), raw.value(QStringLiteral("errorMemory"), true).toBool()},
      {QStringLiteral("debugLog"), raw.value(QStringLiteral("debugLog"), true).toBool()},
      {QStringLiteral("wipCycleTime"), raw.value(QStringLiteral("wipCycleTime"), true).toBool()},
      {QStringLiteral("softWipDefault"), raw.value(QStringLiteral("softWipDefault"), 3).toInt()},
      // Priority 2: OFF by default
      {QStringLiteral("contextBreadcrumb"), raw.value(QStringLiteral("contextBreadcrumb"), false).toBool()},
      {QStringLiteral("deepWorkBudget"), raw.value(QStringLiteral("deepWorkBudget"), false).toBool()},
      {QStringLiteral("branchTodoScan"), raw.value(QStringLiteral("branchTodoScan"), false).toBool()},
  };
}

void AppController::setDevToolSetting(const QString& key, const QVariant& value) {
  QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
  QJsonObject dt = root.value(QStringLiteral("devTools")).toObject();
  const QJsonValue v = QJsonValue::fromVariant(value);
  if(dt.value(key) == v) {
    return;
  }
  dt.insert(key, v);
  root.insert(QStringLiteral("devTools"), dt);
  setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  if(key == QLatin1String("devUtils")) {
    registerGlobalHotkeys();
  }
}

QVariantList AppController::evaluateDevUtils(const QString& input) const {
  if(!devToolsSettings().value(QStringLiteral("devUtils"), true).toBool()) {
    return {};
  }
  QVariantList out;
  for(const heap::devtools::DevUtilResult& r : heap::devtools::evaluate(input)) {
    out.append(QVariantMap{
        {QStringLiteral("kind"), r.kind},
        {QStringLiteral("title"), r.title},
        {QStringLiteral("value"), r.value},
        {QStringLiteral("subtitle"), r.subtitle},
    });
  }
  return out;
}

QVariantMap AppController::periodRetrospective(const QString& preset,
                                               const QString& fromIso,
                                               const QString& toIso,
                                               bool allProfiles) const {
  const_cast<AppController*>(this)->snapshotActiveProfile();
  const QDate today = QDate::currentDate();
  QDate from = QDate::fromString(fromIso, Qt::ISODate);
  QDate to = QDate::fromString(toIso, Qt::ISODate);
  const QString p = preset.isEmpty() ? QStringLiteral("year") : preset;
  if(!from.isValid() || !to.isValid()) {
    to = today;
    if(p == QLatin1String("quarter")) {
      from = today.addDays(-90);
    } else if(p == QLatin1String("half")) {
      from = today.addDays(-182);
    } else if(p == QLatin1String("all")) {
      from = today.addYears(-5);
    } else {
      from = today.addDays(-364);
    }
  }
  const QString cacheKey = QStringLiteral("%1|%2|%3|%4|%5|%6|%7|%8|%9")
                               .arg(p, from.toString(Qt::ISODate), to.toString(Qt::ISODate))
                               .arg(allProfiles ? 1 : 0)
                               .arg(m_activeProfileId, m_language)
                               .arg(m_tasks.rowCount())
                               .arg(m_events.rowCount())
                               .arg(m_saveGeneration);
  if(m_retroCacheKey == cacheKey && !m_retroCacheValue.isEmpty()) {
    return m_retroCacheValue;
  }
  heap::recap::RetroInput in;
  in.profiles = m_profiles;
  in.events = m_events.items();
  in.history = m_history;
  in.fromDate = from;
  in.toDate = to;
  in.allProfiles = allProfiles;
  in.activeProfileId = m_activeProfileId;
  in.preset = p;
  in.ru = (m_language == QLatin1String("ru"));
  m_retroCacheValue = heap::recap::buildRetro(in).toVariantMap();
  m_retroCacheKey = cacheKey;
  return m_retroCacheValue;
}

QString AppController::saveBragDocumentNote(const QString& title, const QString& markdown) {
  const QString noteTitle = title.trimmed().isEmpty() ? (m_language == QLatin1String("ru") ? QStringLiteral("Ретроспектива и достижения")
                                                                                           : QStringLiteral("Period Retrospective"))
                                                      : title.trimmed();
  const QString id = newNote(noteTitle);
  if(!id.isEmpty()) {
    setNoteBody(id, markdown);
    setActiveNoteId(id);
  }
  return id;
}

QVariantList AppController::searchErrorMemory(const QString& text, const QString& excludeTaskId, int limit) {
  if(!devToolsSettings().value(QStringLiteral("errorMemory"), true).toBool()) {
    return {};
  }
  constexpr qsizetype kMaxChars = 20000;
  const QString head = text.left(kMaxChars);
  if(!heap::safety::looksLikeError(head)) {
    return {};
  }
  const heap::safety::ErrorSignature sig = heap::safety::signatureOf(head);
  if(sig.isEmpty()) {
    return {};
  }
  snapshotActiveProfile();

  struct Hit {
    double score = 0.0;
    heap::safety::SeenCandidate c;
  };

  QVector<Hit> hits;
  const auto consider = [&](const QString& scopeKey, const heap::safety::SeenCandidate& c) {
    const QString lowerHay = m_fullTextIndex.cachedLowerText(scopeKey, c.id, c.title, c.text);
    const double s = heap::safety::matchScore(sig, lowerHay);
    if(s >= 0.45) {
      hits.append({.score = s, .c = c});
    }
  };
  for(const Profile& p : m_profiles) {
    for(const Note& n : p.notes) {
      consider(QStringLiteral("en:") + p.id,
               {.kind = QStringLiteral("note"), .id = n.id, .title = n.title, .profileId = p.id, .when = n.updated, .text = n.body});
    }
    for(const DocPage& d : p.docPages) {
      consider(QStringLiteral("ed:") + p.id,
               {.kind = QStringLiteral("docPage"), .id = d.id, .title = d.title, .profileId = p.id, .when = d.updated, .text = d.body});
    }
    for(const Task& t : p.tasks) {
      if(t.id == excludeTaskId) {
        continue;
      }
      QString taskText = t.desc;
      if(!t.local.notes.isEmpty()) {
        taskText.append(QLatin1Char('\n'));
        taskText.append(t.local.notes);
      }
      if(!t.local.commentDraft.isEmpty()) {
        taskText.append(QLatin1Char('\n'));
        taskText.append(t.local.commentDraft);
      }
      consider(
          QStringLiteral("et:") + p.id,
          {.kind = QStringLiteral("task"), .id = t.id, .title = t.title, .profileId = p.id, .when = t.statusChangedAt, .text = taskText});
    }
  }
  std::sort(hits.begin(), hits.end(), [](const Hit& a, const Hit& b) {
    if(std::abs(a.score - b.score) > 0.01) {
      return a.score > b.score;
    }
    return a.c.when > b.c.when;
  });
  const qsizetype cap = std::max(1, limit);
  if(hits.size() > cap) {
    hits.resize(cap);
  }
  QVariantList out;
  for(const Hit& h : hits) {
    out.append(QVariantMap{
        {QStringLiteral("kind"), h.c.kind},
        {QStringLiteral("id"), h.c.id},
        {QStringLiteral("title"), h.c.title.isEmpty() ? h.c.id : h.c.title},
        {QStringLiteral("profileId"), h.c.profileId},
        {QStringLiteral("date"), h.c.when.isValid() ? h.c.when.date().toString(Qt::ISODate) : QString()},
        {QStringLiteral("score"), h.score},
    });
  }
  return out;
}

QString AppController::savePostMortemNote(const QString& taskId, const QString& symptom, const QString& cause, const QString& fix) {
  const bool ru = (m_language == QLatin1String("ru"));
  QString title;
  QString desc;
  const int row = m_tasks.indexOfId(taskId);
  if(row >= 0) {
    title = m_tasks.items().at(row).title;
    desc = m_tasks.items().at(row).desc;
  }
  const QString noteTitle = ru ? QStringLiteral("Грабли: %1").arg(title.isEmpty() ? taskId : title)
                               : QStringLiteral("Post-Mortem: %1").arg(title.isEmpty() ? taskId : title);
  const QString id = newNote(noteTitle);
  if(id.isEmpty()) {
    return {};
  }
  const QString sym = symptom.trimmed().isEmpty() ? desc.left(400).trimmed() : symptom.trimmed();
  const QString causeTxt = cause.trimmed().isEmpty()
                               ? (ru ? QStringLiteral("_описать корневую причину_") : QStringLiteral("_describe root cause_"))
                               : cause.trimmed();
  const QString fixTxt =
      fix.trimmed().isEmpty() ? (ru ? QStringLiteral("_описать решение / PR_") : QStringLiteral("_describe fix / PR_")) : fix.trimmed();
  QStringList lines;
  lines << QStringLiteral("# %1").arg(noteTitle);
  if(!taskId.isEmpty()) {
    lines << QStringLiteral("#%1 · %2").arg(taskId, QDate::currentDate().toString(Qt::ISODate));
  }
  lines << QString();
  lines << (ru ? QStringLiteral("## Симптом / Ошибка") : QStringLiteral("## Symptom / Error"));
  lines << (sym.isEmpty() ? QStringLiteral("—") : sym);
  lines << QString();
  lines << (ru ? QStringLiteral("## Причина") : QStringLiteral("## Root Cause"));
  lines << causeTxt;
  lines << QString();
  lines << (ru ? QStringLiteral("## Фикс") : QStringLiteral("## Fix"));
  lines << fixTxt;
  lines << QString();
  lines << QStringLiteral("#postmortem #error-memory");
  setNoteBody(id, lines.join(QLatin1Char('\n')) + QLatin1Char('\n'));
  setActiveNoteId(id);
  noteFeatureUsed(QStringLiteral("errorMemory"));
  emit openNoteRequested(id);
  return id;
}

bool AppController::appendTaskDebugLog(const QString& taskId, const QString& message) {
  const QString msg = message.trimmed();
  if(taskId.isEmpty() || msg.isEmpty()) {
    return false;
  }
  const QVariantMap existing = taskById(taskId);
  if(existing.isEmpty()) {
    return false;
  }
  QVariantMap draft = existing;
  QString desc = draft.value(QStringLiteral("desc")).toString();
  const QString stamp = heap::text::formatTime(QTime::currentTime(), false);
  const QString entry = QStringLiteral("- **%1** — %2").arg(stamp, msg);
  const QString heading = QStringLiteral("## Debug Log");
  if(!desc.contains(heading)) {
    if(!desc.isEmpty() && !desc.endsWith(QLatin1Char('\n'))) {
      desc += QLatin1Char('\n');
    }
    if(!desc.isEmpty()) {
      desc += QLatin1Char('\n');
    }
    desc += heading + QLatin1Char('\n');
  } else if(!desc.endsWith(QLatin1Char('\n'))) {
    desc += QLatin1Char('\n');
  }
  desc += entry + QLatin1Char('\n');
  draft.insert(QStringLiteral("desc"), desc);
  const bool ok = saveTask(draft);
  if(ok) {
    noteFeatureUsed(QStringLiteral("debugLog"));
  }
  return ok;
}

QString AppController::taskCycleTimeLabel(const QString& taskId) const {
  if(!devToolsSettings().value(QStringLiteral("wipCycleTime"), true).toBool()) {
    return {};
  }
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  const Task& t = m_tasks.items().at(row);
  const QSet<QString> doingIds = statusIdsInCategory(m_statuses, QStringLiteral("doing"));
  const QSet<QString> doneIds = statusIdsInCategory(m_statuses, QStringLiteral("done"));
  const int secs = heap::devtools::cycleTimeSeconds(t, m_history.events(m_activeProfileId, taskId), doingIds, doneIds);
  return heap::devtools::formatCycleTime(secs, m_language == QLatin1String("ru"));
}

int AppController::effectiveWipLimit(const QString& statusId) const {
  for(const QVariant& v : m_statuses) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("id")).toString() == statusId) {
      const int explicitWip = m.value(QStringLiteral("wip")).toInt();
      if(explicitWip > 0) {
        return explicitWip;
      }
      break;
    }
  }
  const QVariantMap dt = devToolsSettings();
  if(!dt.value(QStringLiteral("wipCycleTime"), true).toBool()) {
    return 0;
  }
  if(isDoingStatus(statusId)) {
    return qMax(0, dt.value(QStringLiteral("softWipDefault"), 3).toInt());
  }
  return 0;
}

// ── Priority 2 (OFF by default in Settings) ────────────────────────────────

QVariantMap AppController::contextBreadcrumb(const QString& taskId) const {
  if(taskId.isEmpty()) {
    return {};
  }
  const int row = m_tasks.indexOfId(taskId);
  if(row >= 0) {
    const QJsonObject rec = m_tasks.items().at(row).local.extra.value(QStringLiteral("breadcrumb")).toObject();
    if(!rec.isEmpty()) {
      return rec.toVariantMap();
    }
  }
  // Backward-compat fallback read from legacy unsynced dev_breadcrumbs.json.
  const QJsonObject root = loadBreadcrumbsJson();
  const QJsonObject profObj = root.value(m_activeProfileId).toObject();
  const QJsonObject rec = profObj.value(taskId).toObject();
  if(rec.isEmpty()) {
    return {};
  }
  return rec.toVariantMap();
}

void AppController::saveContextBreadcrumb(const QString& taskId, const QString& note) {
  if(taskId.isEmpty()) {
    return;
  }
  const QString trimmed = note.trimmed();
  const int row = m_tasks.indexOfId(taskId);
  if(row >= 0) {
    Task t = m_tasks.items().at(row);
    if(trimmed.isEmpty()) {
      t.local.extra.remove(QStringLiteral("breadcrumb"));
    } else {
      QJsonObject rec;
      rec.insert(QStringLiteral("note"), trimmed);
      rec.insert(QStringLiteral("branch"), !t.branch.isEmpty() ? t.branch : m_focusedBranch);
      rec.insert(QStringLiteral("at"), QDateTime::currentDateTime().toString(Qt::ISODate));
      t.local.extra.insert(QStringLiteral("breadcrumb"), rec);
    }
    m_tasks.upsert(t);
    scheduleSave();
  }
  // Clean up any migrated legacy entry in dev_breadcrumbs.json.
  QJsonObject root = loadBreadcrumbsJson();
  if(root.contains(m_activeProfileId)) {
    QJsonObject profObj = root.value(m_activeProfileId).toObject();
    if(profObj.contains(taskId)) {
      profObj.remove(taskId);
      if(profObj.isEmpty()) {
        root.remove(m_activeProfileId);
      } else {
        root.insert(m_activeProfileId, profObj);
      }
      writeBreadcrumbsJson(root);
    }
  }
  emit contextBreadcrumbChanged(taskId);
}

QVariantMap AppController::deepWorkSummary(const QDate& date) const {
  const QDate day = date.isValid() ? date : QDate::currentDate();
  const double startHour = static_cast<double>(std::clamp(m_workdayStart, 0, 23));
  const double endHour = static_cast<double>(std::clamp(m_workdayEnd, static_cast<int>(startHour) + 1, 24));
  constexpr double kMinSlotHours = 1.5;  // 90 min
  QVector<QPair<double, double>> busy;
  for(const CalEvent& ev : heap::cal::expandedEvents(m_events.items(), day, day)) {
    if(ev.allDay || ev.type == QLatin1String("focus")) {
      continue;
    }
    const double s = std::clamp(ev.start, startHour, endHour);
    const double e = std::clamp(ev.end, startHour, endHour);
    if(e > s) {
      busy.append({s, e});
    }
  }
  std::sort(busy.begin(), busy.end());
  QVariantList slotsOut;
  double cursor = startHour;
  double bestMinutes = 0.0;
  double bestStart = 0.0;
  double bestEnd = 0.0;
  const auto pushIfDeep = [&](double s, double e) {
    if(e - s >= kMinSlotHours) {
      const int mins = static_cast<int>(std::round((e - s) * 60.0));
      slotsOut.append(QVariantMap{
          {QStringLiteral("start"), s},
          {QStringLiteral("end"), e},
          {QStringLiteral("minutes"), mins},
          {QStringLiteral("label"), QStringLiteral("%1–%2").arg(fmtHour(s), fmtHour(e))},
      });
      if(mins > bestMinutes) {
        bestMinutes = mins;
        bestStart = s;
        bestEnd = e;
      }
    }
  };
  for(const auto& b : busy) {
    if(b.first > cursor) {
      pushIfDeep(cursor, b.first);
    }
    cursor = std::max(cursor, b.second);
  }
  if(endHour > cursor) {
    pushIfDeep(cursor, endHour);
  }
  return {
      {QStringLiteral("count"), static_cast<int>(slotsOut.size())},
      {QStringLiteral("slots"), slotsOut},
      {QStringLiteral("bestMinutes"), static_cast<int>(bestMinutes)},
      {QStringLiteral("bestStart"), bestStart},
      {QStringLiteral("bestEnd"), bestEnd},
      {QStringLiteral("bestLabel"), bestMinutes > 0 ? QStringLiteral("%1–%2").arg(fmtHour(bestStart), fmtHour(bestEnd)) : QString()},
  };
}

bool AppController::protectFocusBlock(const QDate& date, double startHour, double endHour, const QString& taskId) {
  const QDate day = date.isValid() ? date : QDate::currentDate();
  if(endHour <= startHour) {
    return false;
  }
  const double cappedEnd = std::min(endHour, startHour + 2.0);
  QString title = m_language == QLatin1String("ru") ? QStringLiteral("Фокус-блок") : QStringLiteral("Focus block");
  if(!taskId.isEmpty()) {
    const int row = m_tasks.indexOfId(taskId);
    if(row >= 0) {
      title = m_tasks.items().at(row).title;
    }
  }
  QVariantMap draft;
  draft.insert(QStringLiteral("_isNew"), true);
  draft.insert(QStringLiteral("title"), title);
  draft.insert(QStringLiteral("type"), QStringLiteral("focus"));
  draft.insert(QStringLiteral("date"), day);
  draft.insert(QStringLiteral("start"), startHour);
  draft.insert(QStringLiteral("end"), cappedEnd);
  if(!taskId.isEmpty()) {
    draft.insert(QStringLiteral("taskId"), taskId);
  }
  saveEvent(draft);
  return true;
}

void AppController::scanBranchTodos(const QString& taskId) {
  if(!devToolsSettings().value(QStringLiteral("branchTodoScan"), false).toBool()) {
    emit branchTodosReady(taskId, {});
    return;
  }
  QString repo = m_focusedRepo;
  if(repo.isEmpty() && m_gitWatcher) {
    const QStringList repos = m_gitWatcher->watchedRepos();
    if(!repos.isEmpty()) {
      repo = repos.first();
    }
  }
  if(repo.isEmpty()) {
    emit branchTodosReady(taskId, {});
    return;
  }
  // Support both local and SSH remote repositories.
  heap::git::GitRunner* runner = nullptr;
  if(const auto spec = heap::git::parseRemoteSpec(repo)) {
    const QString sshPath = QStandardPaths::findExecutable(QStringLiteral("ssh"));
    if(sshPath.isEmpty()) {
      emit branchTodosReady(taskId, {});
      return;
    }
    runner = new heap::git::SshGitRunner(sshPath, *spec, heap::git::defaultSshOptions(), this);
  } else {
    const QString gitPath = QStandardPaths::findExecutable(QStringLiteral("git"));
    if(gitPath.isEmpty()) {
      emit branchTodosReady(taskId, {});
      return;
    }
    runner = new heap::git::LocalGitRunner(gitPath, repo, this);
  }
  // Determine head ref (works even when task.branch was not created inside Tabless)
  // and PR baseRef (targetBranch / CODEOWNERS baseRef -> origin/HEAD -> main -> master).
  QString headRef = QStringLiteral("HEAD");
  QString prBase;
  const int row = taskId.isEmpty() ? -1 : m_tasks.indexOfId(taskId);
  if(row >= 0) {
    const Task& t = m_tasks.items().at(row);
    if(!t.branch.isEmpty()) {
      headRef = t.branch;
    } else if(taskId == m_focusedTaskId && !m_focusedBranch.isEmpty() && m_focusedBranch != QLatin1String("(detached HEAD)")) {
      headRef = m_focusedBranch;
    }
    prBase = t.externalMeta.details.value(QStringLiteral("targetBranch")).toString().trimmed();
  }
  if(prBase.isEmpty() && !taskId.isEmpty()) {
    prBase = codeOwnersOf(taskId).value(QStringLiteral("baseRef")).toString().trimmed();
  }
  QList<QStringList> baseCmds;
  if(!prBase.isEmpty()) {
    baseCmds.append({QStringLiteral("merge-base"), headRef, QStringLiteral("origin/") + prBase});
    baseCmds.append({QStringLiteral("merge-base"), headRef, prBase});
  }
  baseCmds.append({QStringLiteral("merge-base"), headRef, QStringLiteral("origin/HEAD")});
  baseCmds.append({QStringLiteral("merge-base"), headRef, QStringLiteral("main")});
  baseCmds.append({QStringLiteral("merge-base"), headRef, QStringLiteral("master")});
  const int timeoutMs = runner->isRemote() ? 15000 : 5000;
  runner->runBatch(baseCmds,
                   timeoutMs,
                   [this, runner, taskId, headRef, timeoutMs](const QList<heap::git::GitResult>& baseResults, const heap::git::GitResult&) {
                     QString baseRef = headRef + QStringLiteral("~1");
                     for(const heap::git::GitResult& br : baseResults) {
                       const QString sha = QString::fromUtf8(br.out).trimmed();
                       if(br.code == 0 && !sha.isEmpty()) {
                         baseRef = sha;
                         break;
                       }
                     }
                     // Include committed branch diff, staged diff, and unstaged working-tree diff.
                     const QList<QStringList> cmds = {
                         {QStringLiteral("diff"), QStringLiteral("--unified=0"), baseRef + QStringLiteral("..") + headRef},
                         {QStringLiteral("diff"), QStringLiteral("--cached"), QStringLiteral("--unified=0")},
                         {QStringLiteral("diff"), QStringLiteral("--unified=0")},
                     };
                     runner->runBatch(cmds,
                                      timeoutMs + 5000,
                                      [this, runner, taskId](const QList<heap::git::GitResult>& results, const heap::git::GitResult&) {
                                        QVariantList list;
                                        QSet<QString> seen;
                                        for(const heap::git::GitResult& res : results) {
                                          if(res.code != 0) {
                                            continue;
                                          }
                                          const auto found = heap::git::parseAddedTodosFromDiff(QString::fromUtf8(res.out));
                                          for(const heap::git::BranchTodo& todo : found) {
                                            const QString key = QStringLiteral("%1:%2").arg(todo.file).arg(todo.line);
                                            if(seen.contains(key)) {
                                              continue;
                                            }
                                            seen.insert(key);
                                            list.append(QVariantMap{
                                                {QStringLiteral("file"), todo.file},
                                                {QStringLiteral("line"), todo.line},
                                                {QStringLiteral("tag"), todo.tag},
                                                {QStringLiteral("text"), todo.text},
                                            });
                                          }
                                        }
                                        emit branchTodosReady(taskId, list);
                                        runner->deleteLater();
                                      });
                   });
}
