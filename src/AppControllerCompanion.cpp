// Companion mini-panel, smart URL lookup, persistent Scratchpad, explicit
// local Git repo discovery, and `tabless://` deep links.
// Kept out of AppController.cpp so the main controller does not grow.

#include "AppController.h"

#include "cal/Occurrences.h"
#include "cal/OutlookDesktop.h"
#include "git/RepoDiscovery.h"
#include "local/Checklist.h"
#include "local/Effective.h"
#include "platform/DeepLink.h"
#include "query/TaskQuery.h"
#include "text/LocaleFormat.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrl>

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

namespace {

void boxBlurH(const QRgb* src, QRgb* dst, int w, int h, int radius) {
  const int win = 2 * radius + 1;
  for(int y = 0; y < h; ++y) {
    const QRgb* row = src + y * w;
    QRgb* out = dst + y * w;
    int rSum = 0, gSum = 0, bSum = 0, aSum = 0;
    for(int k = -radius; k <= radius; ++k) {
      const QRgb c = row[qBound(0, k, w - 1)];
      rSum += qRed(c);
      gSum += qGreen(c);
      bSum += qBlue(c);
      aSum += qAlpha(c);
    }
    for(int x = 0; x < w; ++x) {
      out[x] = qRgba(rSum / win, gSum / win, bSum / win, aSum / win);
      const QRgb prev = row[qBound(0, x - radius, w - 1)];
      const QRgb next = row[qBound(0, x + radius + 1, w - 1)];
      rSum += qRed(next) - qRed(prev);
      gSum += qGreen(next) - qGreen(prev);
      bSum += qBlue(next) - qBlue(prev);
      aSum += qAlpha(next) - qAlpha(prev);
    }
  }
}

void boxBlurV(const QRgb* src, QRgb* dst, int w, int h, int radius) {
  const int win = 2 * radius + 1;
  for(int x = 0; x < w; ++x) {
    int rSum = 0, gSum = 0, bSum = 0, aSum = 0;
    for(int k = -radius; k <= radius; ++k) {
      const QRgb c = src[qBound(0, k, h - 1) * w + x];
      rSum += qRed(c);
      gSum += qGreen(c);
      bSum += qBlue(c);
      aSum += qAlpha(c);
    }
    for(int y = 0; y < h; ++y) {
      dst[y * w + x] = qRgba(rSum / win, gSum / win, bSum / win, aSum / win);
      const QRgb prev = src[qBound(0, y - radius, h - 1) * w + x];
      const QRgb next = src[qBound(0, y + radius + 1, h - 1) * w + x];
      rSum += qRed(next) - qRed(prev);
      gSum += qGreen(next) - qGreen(prev);
      bSum += qBlue(next) - qBlue(prev);
      aSum += qAlpha(next) - qAlpha(prev);
    }
  }
}

QImage fastBlurredImage(const QImage& input) {
  if(input.isNull()) {
    return {};
  }
  QImage small = input.width() > 480 ? input.scaledToWidth(480, Qt::SmoothTransformation) : input;
  small = small.convertToFormat(QImage::Format_ARGB32);
  const int w = small.width();
  const int h = small.height();
  if(w <= 0 || h <= 0) {
    return small;
  }
  QImage tmp(w, h, QImage::Format_ARGB32);
  const int radius = 10;
  for(int pass = 0; pass < 3; ++pass) {
    boxBlurH(reinterpret_cast<const QRgb*>(small.constBits()), reinterpret_cast<QRgb*>(tmp.bits()), w, h, radius);
    boxBlurV(reinterpret_cast<const QRgb*>(tmp.constBits()), reinterpret_cast<QRgb*>(small.bits()), w, h, radius);
  }
  return small.scaledToWidth(qMin(1280, qMax(640, input.width())), Qt::SmoothTransformation);
}

bool loadAndScaleWorkspaceImage(const QString& dataDirPath,
                                 const QString& sourceUrlOrPath,
                                 int maxDim,
                                 QImage* outImg,
                                 QDir* outWsDir,
                                 QString* outError) {
  const QString raw = sourceUrlOrPath.trimmed();
  if(raw.isEmpty()) {
    *outError = QStringLiteral("Empty path");
    return false;
  }
  const QUrl url = QUrl::fromUserInput(raw);
  const QString localPath = url.isLocalFile() ? url.toLocalFile() : raw;
  QImage img(localPath);
  if(img.isNull()) {
    *outError = QStringLiteral("Cannot read image");
    return false;
  }
  img = img.convertToFormat(QImage::Format_ARGB32);
  if(img.width() > maxDim || img.height() > maxDim) {
    img = img.scaled(maxDim, maxDim, Qt::KeepAspectRatio, Qt::SmoothTransformation);
  }
  const QDir baseDir(dataDirPath);
  if(!baseDir.mkpath(QStringLiteral("workspace"))) {
    *outError = QStringLiteral("Cannot create workspace directory");
    return false;
  }
  *outImg = img;
  *outWsDir = QDir(baseDir.filePath(QStringLiteral("workspace")));
  return true;
}

}  // namespace

QVariantMap AppController::importWorkspaceBackground(const QString& sourceUrlOrPath) {
  QVariantMap out{{QStringLiteral("ok"), false}};
  QImage img;
  QDir wsDir;
  QString err;
  if(!loadAndScaleWorkspaceImage(dataDir(), sourceUrlOrPath, 2560, &img, &wsDir, &err)) {
    out[QStringLiteral("error")] = err;
    return out;
  }
  const qint64 rev = QDateTime::currentMSecsSinceEpoch();
  const QString bgPath = wsDir.filePath(QStringLiteral("bg_%1.png").arg(rev));
  const QString blurPath = wsDir.filePath(QStringLiteral("bg_%1_blur.png").arg(rev));
  if(!img.save(bgPath, "PNG")) {
    out[QStringLiteral("error")] = QStringLiteral("Failed to write background image");
    return out;
  }
  const QImage blurred = fastBlurredImage(img);
  if(!blurred.save(blurPath, "PNG")) {
    out[QStringLiteral("error")] = QStringLiteral("Failed to write blurred background image");
    return out;
  }
  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("imageUrl")] = QUrl::fromLocalFile(bgPath).toString();
  out[QStringLiteral("blurUrl")] = QUrl::fromLocalFile(blurPath).toString();
  out[QStringLiteral("rev")] = rev;
  return out;
}

QVariantMap AppController::importWorkspaceAsset(const QString& sourceUrlOrPath) {
  QVariantMap out{{QStringLiteral("ok"), false}};
  QImage img;
  QDir wsDir;
  QString err;
  if(!loadAndScaleWorkspaceImage(dataDir(), sourceUrlOrPath, 1600, &img, &wsDir, &err)) {
    out[QStringLiteral("error")] = err;
    return out;
  }
  const qint64 rev = QDateTime::currentMSecsSinceEpoch();
  const QString assetPath = wsDir.filePath(QStringLiteral("asset_%1.png").arg(rev));
  if(!img.save(assetPath, "PNG")) {
    out[QStringLiteral("error")] = QStringLiteral("Failed to write workspace asset");
    return out;
  }
  out[QStringLiteral("ok")] = true;
  out[QStringLiteral("imageUrl")] = QUrl::fromLocalFile(assetPath).toString();
  out[QStringLiteral("rev")] = rev;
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

QVariantList AppController::queryTasksForWidget(const QString& query, int limit) const {
  QVariantList out;
  const int cap = qBound(1, limit, 100);
  const QString eff = query.trimmed().isEmpty() ? QStringLiteral("is:open") : query.trimmed();
  const heap::query::TaskQuery q = compileTaskQuery_(eff);
  const QString free = q.freeText();
  const QVector<Task>& items = m_tasks.items();
  for(int row = 0; row < items.size(); ++row) {
    const Task& t = items.at(row);
    if(t.archived) {
      continue;
    }
    const QString hay = m_tasks.searchTextAt(row);
    if(!free.isEmpty() && !heap::query::textMatches(hay, free)) {
      continue;
    }
    if(q.isQuery() && !q.matches(t, hay)) {
      continue;
    }
    QVariantMap m;
    const QString key = externalKeyOf(t);
    const auto prog = heap::local::checklist::progress(t.local.checklist);
    const int nextIdx = heap::local::checklist::nextStep(t.local.checklist);
    m[QStringLiteral("id")] = t.id;
    m[QStringLiteral("key")] = key.isEmpty() ? t.id : key;
    m[QStringLiteral("title")] = t.title;
    m[QStringLiteral("status")] = t.status;
    m[QStringLiteral("category")] = statusCategory(t.status);
    m[QStringLiteral("priority")] = heap::local::effectivePriority(t);
    m[QStringLiteral("branch")] = t.branch;
    m[QStringLiteral("dueAt")] = heap::local::effectiveDueAt(t);
    m[QStringLiteral("dueHasTime")] = heap::local::effectiveDueHasTime(t);
    m[QStringLiteral("scheduledAt")] = t.scheduledAt;
    m[QStringLiteral("scheduledHasTime")] = t.scheduledHasTime;
    m[QStringLiteral("isTiming")] = t.timerStartedAt.isValid();
    m[QStringLiteral("checklistDone")] = prog.done;
    m[QStringLiteral("checklistTotal")] = prog.total;
    m[QStringLiteral("nextStep")] = nextIdx >= 0 ? t.local.checklist.at(nextIdx).text : QString();
    m[QStringLiteral("nextStepId")] = nextIdx >= 0 ? t.local.checklist.at(nextIdx).id : QString();
    out.append(m);
    if(out.size() >= cap) {
      break;
    }
  }
  return out;
}
