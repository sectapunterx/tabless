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
#include "devtools/CycleTime.h"
#include "devtools/DevUtils.h"
#include "git/GitWatcher.h"
#include "markdown/LogSyntax.h"
#include "markdown/MdHtml.h"
#include "markdown/MdParser.h"
#include "markdown/MdSourceMap.h"
#include "notes/NoteLinks.h"
#include "platform/Paths.h"
#include "recap/PeriodRetro.h"
#include "safety/ErrorSignature.h"
#include "text/LocaleFormat.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStringTokenizer>
#include <QThread>
#include <QTime>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <cmath>
#include <utility>

namespace {

QString breadcrumbsPath() {
  return QDir(heap::paths::dataDir()).filePath(QStringLiteral("dev_breadcrumbs.json"));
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

QVariantList AppController::evaluateDevUtils(const QString& input, bool window) const {
  if(!devToolsSettings().value(QStringLiteral("devUtils"), true).toBool()) {
    return {};
  }
  // In the palette a day belongs to calendar navigation and a partial
  // expression is ordinary search input. Errors belong to the utility window.
  static const QRegularExpression date(QStringLiteral(R"(^\d{4}-\d{2}-\d{2}$)"));
  const auto text = input.trimmed();
  if(!window && (date.match(text).hasMatch() || text == "0")) {
    return {};
  }
  static const QHash<QString, QString> labels{{"Local time", "local"},
                                              {"Across midnight", "midnight"},
                                              {"Date diff", "dateDiff"},
                                              {"Time diff", "timeDiff"},
                                              {"Bytes", "bytes"},
                                              {"Size (IEC)", "iec"},
                                              {"Size (SI)", "si"},
                                              {"Result", "result"},
                                              {"Base64 decode", "b64d"},
                                              {"Base64 encode", "b64"},
                                              {"URL encode", "url"},
                                              {"URL decode", "urld"},
                                              {"Form encode", "form"},
                                              {"Form decode", "formd"},
                                              {"Decimal", "decimal"},
                                              {"Binary", "binary"},
                                              {"JWT payload (unverified)", "claims"},
                                              {"JWT exp", "expiry"}};
  QVariantList out;
  for(const auto& row : heap::devtools::evaluate(input)) {
    const bool error = row.kind == "error";
    if(!window && error) {
      continue;
    }
    auto title = row.title;
    if(error) {
      title = tr_(row.title);
    } else if(labels.contains(row.title)) {
      title = tr_("devtools.label." + labels.value(row.title));
    }
    auto detail = row.subtitle;
    if(row.kind == "jwt") {
      detail = tr_("devtools.unverified");
    } else if(row.kind == "uuid") {
      detail = tr_("devtools.enter");
    } else if(row.kind == "math" && detail == QStringLiteral("≈")) {
      title.prepend(QStringLiteral("≈ "));
      detail.clear();
    } else if(row.kind == "base64" && detail.endsWith(" chars")) {
      detail.clear();
    } else if(row.kind == "timestamp" && detail.endsWith(" epoch")) {
      detail = detail.section(' ', 0, 0);
    } else if(row.kind == "radix" && detail.startsWith("from ")) {
      detail = detail.mid(5);
    } else if(row.kind == "base64" && detail.endsWith(" bytes")) {
      detail = detail.section(' ', 0, 0) + " B";
    } else if(row.kind == "base64" && detail == "auto-detected") {
      detail = QStringLiteral("UTF-8");
    }
    out.append(QVariantMap{{"kind", row.kind}, {"title", title}, {"value", row.value}, {"subtitle", detail}});
  }
  return out;
}

QVariantMap AppController::periodRetrospective(const QString& preset,
                                               const QString& fromIso,
                                               const QString& toIso,
                                               bool allProfiles) const {
  const auto now = QDateTime::currentDateTime();
  const QDate today = now.date();
  QDate from = QDate::fromString(fromIso, Qt::ISODate);
  QDate to = QDate::fromString(toIso, Qt::ISODate);
  const QString p = preset.isEmpty() ? QStringLiteral("year") : preset;
  if(!from.isValid() || !to.isValid()) {
    to = today;
    if(p == QLatin1String("quarter")) {
      from = today.addMonths(-3).addDays(1);
    } else if(p == QLatin1String("half")) {
      from = today.addMonths(-6).addDays(1);
    } else if(p == QLatin1String("all")) {
      from = {};  // buildRetro finds the oldest scoped record
    } else {
      from = today.addYears(-1).addDays(1);
    }
  }
  // This is a user-requested snapshot. A save generation cannot tell us
  // whether the running timer or a session edited in place changed.
  heap::recap::RetroInput in;
  in.profiles = profilesSnapshot();
  in.now = now;
  const auto work = workHours();
  in.workDays = work.workDays;
  in.startHour = work.startHour;
  in.endHour = work.endHour;
  in.blockMinutes = taskBlockMinutes(QString());
  in.events = m_events.items();
  in.history = m_history;
  in.fromDate = from;
  in.toDate = to;
  in.allProfiles = allProfiles;
  in.activeProfileId = m_activeProfileId;
  in.preset = p;
  in.ru = (m_language == QLatin1String("ru"));
  return heap::recap::buildRetro(in).toVariantMap();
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

namespace heap::safety {

namespace {

// Resolve only the page being returned. Folder names are user content.
// Device-specific vault roots, URL credentials and query strings stay local.
QString incidentLocation(const Profile& profile, const SeenCandidate& candidate, const QHash<QString, const DocPage*>& pages) {
  if(candidate.kind == QLatin1String("docPage")) {
    const DocPage* page = pages.value(candidate.id);
    QSet<QString> seen{candidate.id};
    QStringList path;
    while(page && !page->parentId.isEmpty() && !seen.contains(page->parentId)) {
      seen.insert(page->parentId);
      page = pages.value(page->parentId);
      if(page) {
        path.prepend(page->title);
      }
    }
    return path.join(QStringLiteral(" / "));
  }
  if(candidate.kind == QLatin1String("note")) {
    for(const auto& note : profile.notes) {
      if(note.id == candidate.id) {
        return note.folder;
      }
    }
    return {};
  }
  for(const auto& task : profile.tasks) {
    if(task.id == candidate.id) {
      const QUrl url(task.externalUrl);
      const auto server = url.host() + (url.port() > 0 ? QLatin1Char(':') + QString::number(url.port()) : QString{});
      const auto key = displayTicketKey(task);
      QStringList path{server, task.externalProvider};
      if(!key.startsWith(task.externalMeta.project)) {
        path << task.externalMeta.project;
      }
      path << (key.isEmpty() ? task.id : key);
      path.removeAll(QString());
      return path.join(QStringLiteral(" / "));
    }
  }
  return {};
}

}  // namespace

// The typed query, documents and labels are captured together. The worker
// has no reference to a model or a controller and produces one bounded page.
struct ErrorLookup {
  QString token, owner, profile, excludeTaskId, text;
  QString exact, sameType, words, typeWords, localNotes;
  bool literal = false, hint = false;
  int offset = 0, limit = 0;
  QVector<Profile> profiles;
  std::atomic_bool cancelled{false};
  QVariantMap page;

  void run() {
    const auto query = text.trimmed();
    const auto sig = signatureOf(query);
    if(cancelled.load() || query.isEmpty() || (sig.isEmpty() && !literal) || (hint && sig.words.isEmpty())) {
      return;
    }
    QVector<SeenCandidate> candidates;
    QHash<QString, const Profile*> owners;
    QHash<QString, QHash<QString, const DocPage*>> pages;
    for(const Profile& p : std::as_const(profiles)) {
      if((!profile.isEmpty() && profile != p.id) || cancelled.load()) {
        continue;
      }
      owners.insert(p.id, &p);
      for(const Note& n : p.notes) {
        candidates.append(
            {.kind = QStringLiteral("note"), .id = n.id, .title = n.title, .profileId = p.id, .when = n.updated, .text = n.body});
      }
      for(const DocPage& d : p.docPages) {
        pages[p.id].insert(d.id, &d);
        candidates.append(
            {.kind = QStringLiteral("docPage"), .id = d.id, .title = d.title, .profileId = p.id, .when = d.updated, .text = d.body});
      }
      for(const Task& t : p.tasks) {
        if(p.id == owner && t.id == excludeTaskId) {
          continue;
        }
        candidates.append({.kind = QStringLiteral("task"),
                           .id = t.id,
                           .title = t.title,
                           .profileId = p.id,
                           .when = t.statusChangedAt,
                           .text = t.desc,
                           .section = QStringLiteral("description")});
        if(!t.local.notes.isEmpty()) {
          candidates.append({.kind = QStringLiteral("task"),
                             .id = t.id,
                             .title = t.title,
                             .profileId = p.id,
                             .when = t.statusChangedAt,
                             .text = t.local.notes,
                             .section = QStringLiteral("localNotes")});
        }
      }
    }
    const auto hits = rankIncidents(sig, query, candidates, hint, &cancelled);
    const int total = static_cast<int>(hits.size());
    const int first = offset < total ? std::max(0, offset) : 0;
    const int count = std::min(total - first, std::max(1, limit));
    QVariantList out;
    for(int i = first; i < first + count; ++i) {
      if(cancelled.load()) {
        return;
      }
      const auto& h = hits.at(i);
      const auto& c = candidates.at(h.candidate);
      // Same 0-based line as MdDocument::positionForLine. A title-only match has
      // no body location. Rank repeated exceptions by the message on that line.
      int line = -1;
      int column = -1;
      QString anchor;
      QString excerpt;
      if(h.offset >= 0) {
        const QStringView body(c.text);
        const auto before = body.left(h.offset);
        line = static_cast<int>(std::count(before.cbegin(), before.cend(), QLatin1Char('\n')));
        const qsizetype start = before.lastIndexOf(QLatin1Char('\n')) + 1;
        column = static_cast<int>(h.offset - start);
        auto prefix = body.mid(h.offset, 32);
        const auto breakAt = prefix.indexOf(QLatin1Char('\n'));
        if(breakAt >= 0) {
          prefix = prefix.left(breakAt);
        }
        if(!prefix.isEmpty() && (prefix.back() == QLatin1Char('\r') || prefix.back().isHighSurrogate())) {
          prefix = prefix.chopped(1);
        }
        anchor = prefix.toString();
        auto left = std::max(start, h.offset - 54);
        if(left > start && body.at(left).isLowSurrogate()) {
          --left;
        }
        auto slice = body.mid(left, 160);
        if(!slice.isEmpty() && slice.back().isHighSurrogate()) {
          slice = slice.chopped(1);
        }
        const auto end = slice.indexOf(QLatin1Char('\n'));
        excerpt = (end < 0 ? slice : slice.left(end)).trimmed().toString();
        if(left > start) {
          excerpt.prepend(QChar(0x2026));
        }
        if(end < 0 && left + slice.size() < body.size()) {
          excerpt.append(QChar(0x2026));
        }
      }
      QString basis;
      if(h.exact) {
        basis = exact;
      } else if(sig.words.isEmpty()) {
        basis = sameType;
      } else {
        basis = (sig.type.isEmpty() ? words : typeWords).arg(h.words).arg(sig.words.size());
      }
      if(c.section == QLatin1String("localNotes")) {
        basis = localNotes.arg(basis);
      }
      out.append(QVariantMap{
          {QStringLiteral("kind"), c.kind},
          {QStringLiteral("id"), c.id},
          {QStringLiteral("title"), c.title.isEmpty() ? c.id : c.title},
          {QStringLiteral("profileId"), c.profileId},
          {QStringLiteral("profileName"), owners.value(c.profileId)->name},
          {QStringLiteral("location"), incidentLocation(*owners.value(c.profileId), c, pages.value(c.profileId))},
          {QStringLiteral("line"), line},
          {QStringLiteral("offset"), static_cast<int>(h.offset)},
          {QStringLiteral("column"), column},
          {QStringLiteral("anchor"), anchor},
          {QStringLiteral("excerpt"), excerpt},
          {QStringLiteral("basis"), basis},
          {QStringLiteral("section"), c.section},
          {QStringLiteral("date"),
           hint ? QVariant(c.when.date()) : QVariant(c.when.isValid() ? c.when.date().toString(Qt::ISODate) : QString())},
          {QStringLiteral("score"), h.score},
      });
    }

    page = {{"total", total}, {"offset", first}, {"rows", out}};
  }
};

}  // namespace heap::safety

std::shared_ptr<heap::safety::ErrorLookup> AppController::memoryLookup(
    const QString& text, const QString& excludeTaskId, int offset, int limit, bool allowLiteral, bool hintMode) {
  const bool enabled = hintMode ? safetySettings().value(QStringLiteral("seenBefore"), false).toBool()
                                : devToolsSettings().value(QStringLiteral("errorMemory"), true).toBool();
  if(!enabled || text.isEmpty()) {
    return {};
  }
  auto lookup = std::make_shared<heap::safety::ErrorLookup>();
  lookup->owner = m_activeProfileId;
  lookup->text = text;
  lookup->excludeTaskId = excludeTaskId;
  lookup->offset = offset;
  lookup->limit = limit;
  lookup->hint = hintMode;
  lookup->literal = allowLiteral && !hintMode;
  lookup->exact = tr_("devtools.exact");
  lookup->sameType = tr_("devtools.sameType");
  lookup->words = tr_("devtools.words");
  lookup->typeWords = tr_("devtools.typeWords");
  lookup->localNotes = tr_("devtools.localNotes");
  // Read the active editor without creating a note or switching profiles.
  lookup->profiles = m_profiles;
  const int index = profileIndexOf(m_activeProfileId);
  if(index >= 0) {
    auto& p = lookup->profiles[index];
    p.tasks = m_tasks.items();
    p.docPages = m_docPages.items();
    p.notes = m_notes.items();
    const int current = m_notes.indexOfId(m_activeNoteId);
    if(current >= 0 && p.notes.at(current).body != m_notesState) {
      p.notes[current].body = m_notesState;
    }
  }
  return lookup;
}

QVariantList AppController::searchErrorMemory(
    const QString& text, const QString& excludeTaskId, int limit, const QString& profile, bool allowLiteral) {
  return errorMemoryPage(text, excludeTaskId, 0, limit, profile, allowLiteral).value("rows").toList();
}

QVariantMap AppController::errorMemoryPage(
    const QString& text, const QString& excludeTaskId, int offset, int limit, const QString& profile, bool allowLiteral) {
  const auto job = memoryLookup(text, excludeTaskId, offset, limit, allowLiteral, false);
  if(!job) {
    return {};
  }
  job->profile = profile;
  job->run();
  return job->page;
}

QVariantMap AppController::seenBefore(const QString& text, const QString& excludeTaskId) {
  const auto job = memoryLookup(text, excludeTaskId, 0, 1, false, true);
  if(!job) {
    return {};
  }
  job->run();
  return job->page.value("rows").toList().value(0).toMap();
}

QString AppController::requestErrorMemory(
    const QString& text, const QString& excludeTaskId, int offset, int limit, bool allowLiteral, bool hintMode, const QString& profile) {
  const auto job = memoryLookup(text, excludeTaskId, offset, std::clamp(limit, 1, 100), allowLiteral, hintMode);
  if(!job) {
    return {};
  }
  job->profile = profile;
  job->token = QUuid::createUuid().toString(QUuid::WithoutBraces);
  m_memoryQueue.append(job);
  runNextMemoryLookup();
  return job->token;
}

void AppController::cancelErrorMemory(const QString& request) {
  if(m_runningLookup && m_runningLookup->token == request) {
    m_runningLookup->cancelled.store(true);
  }
  m_memoryQueue.removeIf([&request](const auto& pending) {
    return pending->token == request;
  });
}

// Never run a stack of obsolete full-corpus scans in parallel while typing.
void AppController::runNextMemoryLookup() {
  if(m_runningLookup || m_memoryQueue.isEmpty()) {
    return;
  }
  const auto job = m_memoryQueue.takeFirst();
  m_runningLookup = job;
  QThread* worker = QThread::create([job]() {
    job->run();
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, job]() {
    m_runningLookup.reset();
    if(!job->cancelled.load()) {
      const bool enabled = job->hint ? safetySettings().value(QStringLiteral("seenBefore"), false).toBool()
                                     : devToolsSettings().value(QStringLiteral("errorMemory"), true).toBool();
      emit errorMemoryReady(job->token, enabled && job->owner == m_activeProfileId ? job->page : QVariantMap{{"cancelled", true}});
    }
    runNextMemoryLookup();
  });
  worker->start(QThread::LowPriority);
}

QString AppController::savePostMortemNote(
    const QString& taskId, const QString& symptom, const QString& cause, const QString& fix, const QString& sourceId, int sourceOffset) {
  QString title;
  QString desc;
  const int row = m_tasks.indexOfId(taskId);
  if((sourceId.isEmpty() && taskId.isEmpty()) || (!taskId.isEmpty() && row < 0)) {
    return {};
  }
  if(row >= 0) {
    title = m_tasks.items().at(row).title;
    desc = m_tasks.items().at(row).desc;
  }
  QString sourceLink;
  QString folder;
  if(!sourceId.isEmpty()) {
    const int sourceRow = m_notes.indexOfId(sourceId);
    if(sourceRow < 0 || sourceOffset < 0 || symptom.trimmed().isEmpty()) {
      return {};
    }
    const Note& source = m_notes.items().at(sourceRow);
    const QStringView body(source.body);
    if(sourceOffset >= body.size() || body.mid(sourceOffset, symptom.size()) != symptom) {
      return {};
    }
    const qsizetype start = sourceOffset + body.mid(sourceOffset, symptom.size()).indexOf(symptom.trimmed());
    const int line = static_cast<int>(body.left(start).count(QLatin1Char('\n'))) + 1;
    const qsizetype begin = start == 0 ? 0 : body.lastIndexOf(QLatin1Char('\n'), start - 1) + 1;
    const qsizetype end = body.indexOf(QLatin1Char('\n'), start);
    const auto hash = heap::notes::lineFingerprint(body.mid(begin, end < 0 ? -1 : end - begin));
    const QString label =
        QString(source.title).replace(QRegularExpression(QStringLiteral(R"([\[\]|\r\n\\])")), QStringLiteral(" ")).simplified();
    sourceLink = QStringLiteral("[[id:%1#L%2-%3|%4 · L%2]]").arg(sourceId, QString::number(line), hash, label);
    folder = source.folder;
    if(title.isEmpty()) {
      title = source.title;
    }
  }
  const QString sym = symptom.trimmed().isEmpty() ? desc.left(400).trimmed() : symptom.trimmed();
  return recordIncident(title, folder, taskId, sourceLink, sym, cause, fix);
}

QString AppController::recordIncident(const QString& title,
                                      const QString& folder,
                                      const QString& taskId,
                                      const QString& sourceLink,
                                      const QString& sym,
                                      const QString& cause,
                                      const QString& fix) {
  const bool ru = (m_language == QLatin1String("ru"));
  const QString noteTitle = ru ? QStringLiteral("Разбор инцидента · %1").arg(title.isEmpty() ? taskId : title)
                               : QStringLiteral("Incident review · %1").arg(title.isEmpty() ? taskId : title);
  const UndoScope scope(this, noteTitle);
  const QString id = newNote(noteTitle, folder);
  if(id.isEmpty()) {
    return {};
  }
  const QString causeTxt = cause.trimmed().isEmpty()
                               ? (ru ? QStringLiteral("_описать корневую причину_") : QStringLiteral("_describe root cause_"))
                               : cause.trimmed();
  const QString fixTxt =
      fix.trimmed().isEmpty() ? (ru ? QStringLiteral("_описать решение / PR_") : QStringLiteral("_describe fix / PR_")) : fix.trimmed();
  QStringList lines;
  lines << QStringLiteral("# %1").arg(noteTitle);
  QStringList refs;
  if(!taskId.isEmpty()) {
    refs << QStringLiteral("[[%1]]").arg(taskId);
  }
  if(!sourceLink.isEmpty()) {
    refs << sourceLink;
  }
  refs << QDate::currentDate().toString(Qt::ISODate);
  lines << refs.join(QStringLiteral(" · "));
  lines << QString();
  lines << (ru ? QStringLiteral("## Что произошло") : QStringLiteral("## What happened"));
  if(sym.isEmpty()) {
    lines << QStringLiteral("—");
  } else {
    int longest = 2;
    int run = 0;
    for(const QChar c : sym) {
      run = c == QLatin1Char('`') ? run + 1 : 0;
      longest = std::max(longest, run);
    }
    const QString fence(longest + 1, QLatin1Char('`'));
    lines << fence + QStringLiteral("log") << sym << fence;
  }
  lines << QString();
  lines << (ru ? QStringLiteral("## Причина") : QStringLiteral("## Root Cause"));
  lines << causeTxt;
  lines << QString();
  lines << (ru ? QStringLiteral("## Фикс") : QStringLiteral("## Fix"));
  lines << fixTxt;
  lines << QString();
  lines << QStringLiteral("#postmortem #error-memory");
  setNoteBody(id, lines.join(QLatin1Char('\n')) + QLatin1Char('\n'));
  if(!taskId.isEmpty()) {
    QString local = taskLocalNotes(taskId);
    if(!local.isEmpty() && !local.endsWith(QLatin1Char('\n'))) {
      local += QLatin1Char('\n');
    }
    setTaskLocalNotes(taskId,
                      local + QStringLiteral("[[id:%1|%2]]").arg(id, ru ? QStringLiteral("Разбор ошибки") : QStringLiteral("Post-mortem")));
  }
  setActiveNoteId(id);
  noteFeatureUsed(QStringLiteral("errorMemory"));
  emit openNoteRequested(id);
  return id;
}

QString AppController::incidentPreview(const QString& body) const {
  // An allow-list prevents a pasted trace or a quoted heading inside it
  // leaking into the preview. Require the template's final pair of sections.
  const int tag = static_cast<int>(body.lastIndexOf(QStringLiteral("\n#postmortem #error-memory")));
  if(tag < 0) {
    return {};
  }
  const auto content = body.left(tag);
  const auto cause =
      std::max(content.lastIndexOf(QStringLiteral("\n## Root Cause\n")), content.lastIndexOf(QStringLiteral("\n## Причина\n")));
  const auto fix = std::max(content.lastIndexOf(QStringLiteral("\n## Fix\n")), content.lastIndexOf(QStringLiteral("\n## Фикс\n")));
  if(cause < 0 || fix <= cause || content.indexOf(QStringLiteral("```"), cause) >= 0) {
    return {};
  }
  static const QRegularExpression local(
      QStringLiteral(R"((?:\[\[|attachment:|file:|tabless:|://|(?:^|[\s(\x60])(?:[a-z]:[\\/]|\\\\|~/|/)))"),
      QRegularExpression::CaseInsensitiveOption);
  const auto section = [](const QString& text) {
    QStringList parts = text.split(QLatin1Char('\n'));
    const QString heading = parts.takeFirst();
    QStringList safe;
    for(const QString& part : std::as_const(parts)) {
      if(!local.match(part).hasMatch()) {
        safe << part;
      }
    }
    const QString result = safe.join(QLatin1Char('\n')).trimmed();
    if(result.isEmpty() || result.startsWith(QStringLiteral("_describe ")) || result.startsWith(QStringLiteral("_описать "))) {
      return QString();
    }
    return heading + QLatin1Char('\n') + result;
  };
  const QString problem = section(content.mid(cause + 1, fix - cause - 1));
  const QString solution = section(content.mid(fix + 1));
  return problem.isEmpty() || solution.isEmpty() ? QString() : problem + QStringLiteral("\n\n") + solution;
}

bool AppController::appendTaskDebugLog(const QString& taskId, const QString& message) {
  return appendDebugLogAndGetLine(taskId, message) >= 0;
}

int AppController::appendDebugLogAndGetLine(const QString& taskId, const QString& message) {
  const QString msg = message.trimmed();
  if(taskId.isEmpty() || msg.isEmpty() || !devToolsSettings().value(QStringLiteral("debugLog"), true).toBool()) {
    return -1;
  }
  // An IPC request can arrive between typing a character and either of
  // the editor's debounce timers. Take the live text before locating the
  // insertion, and look the task up again after the synchronous flush.
  const QString owner = m_activeProfileId;
  emit flushEditorsRequested();
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || owner != m_activeProfileId) {
    return -1;
  }
  Task task = m_tasks.items().at(row);
  const bool localNotes = !task.externalProvider.isEmpty();
  QString& body = localNotes ? task.local.notes : task.desc;
  const QString newline = body.contains(QStringLiteral("\r\n")) ? QStringLiteral("\r\n") : QStringLiteral("\n");
  const heap::md::MdSourceMap source(body);
  const auto ast = heap::md::parse(source);
  if(!ast.isValid() && !body.isEmpty()) {
    return -1;
  }
  int heading = -1;
  qsizetype insertion = body.size();
  if(ast.isValid()) {
    for(const int index : ast.blocks.at(ast.root).children) {
      const auto& block = ast.blocks.at(index);
      if(block.type != heap::md::BlockType::Heading || !block.span.isValid()) {
        continue;
      }
      if(heading >= 0) {
        insertion = source.byteToUtf16(source.lineStartByte(block.span.firstLine));
        break;
      }
      if(block.headingLevel == 2 &&
         heap::md::inlinePlainText(ast, block).trimmed().compare(QStringLiteral("Debug Log"), Qt::CaseInsensitive) == 0) {
        heading = block.span.firstLine;
      }
    }
  }

  // Keep even multi-line payloads inside a literal log block. Wiki links,
  // task references, headings and user-supplied fences are content here.
  const QString payload = heap::md::logMarkdown(msg, true).replace(QLatin1Char('\n'), newline);
  if(payload.isEmpty()) {
    return -1;
  }
  QString entry;
  if(insertion > 0) {
    if(body.at(insertion - 1) != QLatin1Char('\n')) {
      entry += newline;
    }
    entry += newline;
  }
  if(heading < 0) {
    entry += QStringLiteral("## Debug Log") + newline;
  }
  entry += QStringLiteral("**") + QDateTime::currentDateTime().toString(Qt::ISODateWithMs) + QStringLiteral("**") + newline + newline;
  const auto fenceStart = insertion + entry.size();
  entry += payload + newline;
  if(insertion < body.size()) {
    entry += newline;
  }
  body.insert(insertion, entry);

  // An unclosed fence or HTML block in the old text must not silently eat
  // the entry. Only confirm a top-level log block at the expected position.
  const heap::md::MdSourceMap next(body);
  const auto checked = heap::md::parse(next);
  if(!checked.isValid()) {
    return -1;
  }
  const auto& children = checked.blocks.at(checked.root).children;
  if(!std::any_of(children.cbegin(), children.cend(), [&](int index) {
       const auto& block = checked.blocks.at(index);
       return block.type == heap::md::BlockType::CodeBlock && block.fenced && block.span.isValid() &&
              next.byteToUtf16(next.lineStartByte(block.span.firstLine)) == fenceStart;
     })) {
    return -1;
  }

  if(localNotes) {
    setTaskLocalNotes(taskId, body);
  } else {
    const UndoScope scope(this, tr_("task.editUndone").arg(displayKey(taskId)));
    m_tasks.upsert(task);
    scheduleSave();
  }
  noteFeatureUsed(QStringLiteral("debugLog"));
  // The payload begins on the line immediately after the opening fence.
  return static_cast<int>(QStringView(body).first(fenceStart).count(QLatin1Char('\n'))) + 1;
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
  const auto doneIds = heap::board::doneColumnIds(m_statuses);
  QSet<QString> doingIds;
  for(const auto& status : m_statuses) {
    const auto id = status.toMap().value("id").toString();
    const auto category = statusCategory(id);
    if(isDoingStatus(id) || category == "review" || category == "half") {
      doingIds.insert(id);
    }
  }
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

QVariantMap AppController::contextBreadcrumb(const QString& taskId, const QString& profileId) const {
  if(taskId.isEmpty()) {
    return {};
  }
  const QJsonObject root = loadBreadcrumbsJson();
  const QJsonObject profObj = root.value(profileId.isEmpty() ? m_activeProfileId : profileId).toObject();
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
  QJsonObject root = loadBreadcrumbsJson();
  QJsonObject profObj = root.value(m_activeProfileId).toObject();
  const QString trimmed = note.trimmed();
  if(trimmed.isEmpty()) {
    profObj.remove(taskId);
  } else {
    QJsonObject rec;
    rec.insert(QStringLiteral("note"), trimmed);
    rec.insert(QStringLiteral("branch"), m_focusedBranch);
    rec.insert(QStringLiteral("at"), QDateTime::currentDateTime().toString(Qt::ISODate));
    profObj.insert(taskId, rec);
  }
  root.insert(m_activeProfileId, profObj);
  writeBreadcrumbsJson(root);
  emit contextBreadcrumbChanged(taskId);
}

namespace {

// The interval offered to the user must be the one reserved on click.
double focusEnd(double start, double end) {
  return std::min(end, start + 2.0);
}

}  // namespace

QVariantMap AppController::deepWorkSummary(const QDate& date) const {
  const QDate day = date.isValid() ? date : QDate::currentDate();
  // The actual occurrences, workweek, lunch, tasks and existing reservations
  // are the ones Today shows, including the selected profile scope.
  const bool all = settingsMap().value("calendar").toMap().value("todayScope").toString() == QLatin1String("all");
  const QVariantList gaps = todayData(day, all).value("free").toList();
  const QDateTime now = QDateTime::currentDateTime();
  const double earliest = day == now.date() ? now.time().msecsSinceStartOfDay() / 3600000.0 : 0.0;
  const double step = snapStepHours();
  constexpr double kMinSlotHours = 1.5;
  QVariantList slotsOut;
  double bestMinutes = 0.0;
  double bestStart = 0.0;
  double bestEnd = 0.0;
  const auto pushIfDeep = [&](double s, double e) {
    if(e - s >= kMinSlotHours) {
      const int mins = static_cast<int>(std::round((e - s) * 60.0));
      slotsOut.append(QVariantMap{
          {QStringLiteral("start"), s},
          {QStringLiteral("end"), e},
          {QStringLiteral("reserveEnd"), focusEnd(s, e)},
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
  for(const QVariant& v : gaps) {
    const auto gap = v.toMap();
    const double from = std::max(earliest, gap.value("start").toDouble());
    const double to = gap.value("end").toDouble();
    pushIfDeep(std::ceil(from / step - 1e-8) * step, std::floor(to / step + 1e-8) * step);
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
  if(!std::isfinite(startHour) || !std::isfinite(endHour) || startHour < 0 || endHour > 24 || endHour <= startHour ||
     day < QDate::currentDate() || (!taskId.isEmpty() && m_tasks.indexOfId(taskId) < 0)) {
    return false;
  }
  const double step = snapStepHours();
  startHour = std::round(startHour / step) * step;
  const double cappedEnd = focusEnd(startHour, std::round(endHour / step) * step);
  // Recheck at click time. A sync or another click may have filled the gap.
  const QVariantList gaps = deepWorkSummary(day).value("slots").toList();
  if(cappedEnd <= startHour || std::none_of(gaps.cbegin(), gaps.cend(), [&](const QVariant& v) {
       const auto gap = v.toMap();
       return startHour + 1e-8 >= gap.value("start").toDouble() && cappedEnd <= gap.value("end").toDouble() + 1e-8;
     })) {
    emit toast(tr_("calendar.slotTaken"), QStringLiteral("warning"));
    return false;
  }
  QString title = m_language == QLatin1String("ru") ? QStringLiteral("Фокус-блок") : QStringLiteral("Focus block");
  if(!taskId.isEmpty()) {
    const int row = m_tasks.indexOfId(taskId);
    if(row >= 0) {
      title = m_tasks.items().at(row).title;
    }
  }
  QVariantMap draft = newEventDraft(startHour, day);
  draft.insert(QStringLiteral("title"), title);
  draft.insert(QStringLiteral("type"), QStringLiteral("focus"));
  draft.insert(QStringLiteral("date"), day);
  draft.insert(QStringLiteral("start"), startHour);
  draft.insert(QStringLiteral("end"), cappedEnd);
  if(!taskId.isEmpty()) {
    draft.insert(QStringLiteral("taskId"), taskId);
  }
  saveEvent(draft);
  return m_events.indexOfId(draft.value("id").toString()) >= 0;
}
