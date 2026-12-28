#include "AppController.h"

#include "cli/CliExecutor.h"
#include "cli/CliQuery.h"
#include "platform/Paths.h"
#include "text/LocaleFormat.h"

#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QRegularExpression>
#include <QStringList>
#include <QUrl>

namespace heap::cli {

namespace {

Snapshot snapshotOf(const AppController& c) {
  return snapshotFromProfiles(c.profilesSnapshot(), c.activeProfileId(), c.taskIdPrefix(), c.language());
}

Response failure(int code, const QString& message) {
  Response r;
  r.exitCode = code;
  r.err = QStringLiteral("tabless: ") + message + QChar('\n');
  return r;
}

// What the controller said while refusing something: its toasts carry the
// reason ("ID is taken", "blocked by …").
QString reasons(const QStringList& toasts, const QString& fallback) {
  return toasts.isEmpty() ? fallback : toasts.join(QStringLiteral("; "));
}

// Makes `profileId` the active profile for the lifetime of the scope, and puts
// the one the user had back afterwards.
class ProfileScope {
 public:
  ProfileScope(AppController& c, const QString& profileId, bool restore) :
      m_controller(c), m_previous(c.activeProfileId()), m_restore(restore) {
    if(profileId != m_previous) {
      c.setActiveProfileId(profileId);
    } else {
      m_restore = false;
    }
  }

  ~ProfileScope() {
    if(m_restore) {
      m_controller.setActiveProfileId(m_previous);
    }
  }

  ProfileScope(const ProfileScope&) = delete;
  ProfileScope& operator=(const ProfileScope&) = delete;

 private:
  AppController& m_controller;
  QString m_previous;
  bool m_restore;
};

// `key` is a cliText line taking the id and the title.
Response taskResult(const AppController& c, const QString& taskId, const QString& key, bool json, const QDateTime& now) {
  const Snapshot after = snapshotOf(c);
  const TaskRef ref = findTask(after, taskId, findProfile(after, QString()));
  Response r;
  if(!ref.found()) {
    return r;  // nothing more to say than the exit code
  }
  const ProfileData& p = after.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  if(json) {
    r.out = QString::fromUtf8(QJsonDocument(taskJson(p, t, now)).toJson(QJsonDocument::Indented));
  } else {
    r.out = cliText(key, after.language).arg(shownKey(t), t.title) + QChar('\n');
  }
  return r;
}

Response add(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  const int pi = findProfile(before, req.profile);
  if(pi < 0) {
    return failure(kExitNotFound, QStringLiteral("no profile '%1'").arg(req.profile));
  }
  QStringList toasts;
  const QObject guard;
  QObject::connect(&c, &AppController::toast, &guard, [&toasts](const QString& message, const QString&) {
    toasts << message;
  });
  QString id;
  QString note;  // stderr: a "+Name" that --profile overrode
  // "+Globex" in the text sends the task there, as quick capture does
  // (F1-new-2); an explicit --profile wins and says so.
  int target = pi;
  {
    const ProfileScope probe(c, before.profiles.at(pi).id, /*restore=*/true);
    const QString named = c.quickTaskDraft(req.text, now).value(QStringLiteral("_targetProfileId")).toString();
    const int ni = named.isEmpty() ? -1 : findProfile(before, named);
    if(ni >= 0 && ni != pi) {
      if(req.profile.isEmpty()) {
        target = ni;
      } else {
        note = cliText(QStringLiteral("profileWins"), before.language).arg(before.profiles.at(ni).name, before.profiles.at(pi).name) +
               QChar('\n');
      }
    }
  }
  {
    const ProfileScope scope(c, before.profiles.at(target).id, /*restore=*/true);
    QVariantMap draft = c.quickTaskDraft(req.text, now);
    if(draft.value(QStringLiteral("title")).toString().trimmed().isEmpty()) {
      return failure(kExitUsage, QStringLiteral("nothing to add: '%1' has no title besides the date").arg(req.text));
    }
    draft.remove(QStringLiteral("_targetProfileId"));
    id = draft.value(QStringLiteral("id")).toString();
    if(!c.saveTask(draft)) {
      return failure(kExitData, QStringLiteral("could not add the task: %1").arg(reasons(toasts, QStringLiteral("refused"))));
    }
  }
  // The task lives in profile `target`, whichever one is active now.
  const Snapshot after = snapshotOf(c);
  const int api = findProfile(after, before.profiles.at(target).id);
  if(api >= 0) {
    const ProfileData& p = after.profiles.at(api);
    for(const Task& t : p.tasks) {
      if(t.id != id) {
        continue;
      }
      Response r;
      r.err = note;
      if(req.json) {
        r.out = QString::fromUtf8(QJsonDocument(taskJson(p, t, now)).toJson(QJsonDocument::Indented));
      } else if(target != pi) {
        // Not where it would have gone without "+Name": say where it went.
        r.out = cliText(QStringLiteral("addedTo"), after.language).arg(shownKey(t), p.name, t.title) + QChar('\n');
      } else {
        r.out = cliText(QStringLiteral("added"), after.language).arg(shownKey(t), t.title) + QChar('\n');
      }
      return r;
    }
  }
  return failure(kExitData, QStringLiteral("the task was not saved: %1").arg(reasons(toasts, QStringLiteral("unknown reason"))));
}

Response done(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  const QString target = doneStatus(p.statuses);
  if(t.status == target) {
    return taskResult(c, t.id, QStringLiteral("alreadyDone"), req.json, now);
  }
  QStringList toasts;
  const QObject guard;
  QObject::connect(&c, &AppController::toast, &guard, [&toasts](const QString& message, const QString&) {
    toasts << message;
  });
  const QString id = t.id;
  bool moved = false;
  {
    const ProfileScope scope(c, p.id, /*restore=*/true);
    // Not the user's click in the window: no sound (APP-177).
    c.setSoundMuted(true);
    c.moveTask(id, target);
    c.setSoundMuted(false);
    const Snapshot after = snapshotOf(c);
    const TaskRef moved_ref = findTask(after, id, findProfile(after, QString()));
    moved = moved_ref.found() && after.profiles.at(moved_ref.profile).tasks.at(moved_ref.task).status == target;
  }
  if(!moved) {
    return failure(kExitData,
                   QStringLiteral("could not move %1 to %2: %3")
                       .arg(shownKey(t), statusName(p.statuses, target), reasons(toasts, QStringLiteral("refused"))));
  }
  return taskResult(c, id, QStringLiteral("done"), req.json, now);
}

Response open(AppController& c, const Request& req) {
  const Snapshot s = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(s, req.taskId, req.branch, &why);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = s.profiles.at(ref.profile);
  const QString id = p.tasks.at(ref.task).id;
  const QString name = shownKey(p.tasks.at(ref.task));
  // Opening a task of another profile is going there.
  const ProfileScope scope(c, p.id, /*restore=*/false);
  emit c.openTaskRequested(id, p.id);
  Response r;
  r.out = req.json ? QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("id"), id}}).toJson(QJsonDocument::Compact)) + QChar('\n')
                   : cliText(QStringLiteral("opened"), s.language).arg(name) + QChar('\n');
  return r;
}

// One line of fact about the change, or the task as JSON with `changed`.
Response changeResult(const AppController& c, const QString& taskId, const QString& line, bool changed, bool json, const QDateTime& now) {
  Response r;
  if(!json) {
    r.out = line + QChar('\n');
    return r;
  }
  const Snapshot after = snapshotOf(c);
  const TaskRef ref = findTask(after, taskId, findProfile(after, QString()));
  if(!ref.found()) {
    return r;
  }
  QJsonObject o = taskJson(after.profiles.at(ref.profile), after.profiles.at(ref.profile).tasks.at(ref.task), now);
  o.insert(QStringLiteral("changed"), changed);
  o.insert(QStringLiteral("estimateMinutes"), after.profiles.at(ref.profile).tasks.at(ref.task).estimateMinutes);
  o.insert(QStringLiteral("someday"), after.profiles.at(ref.profile).tasks.at(ref.task).someday);
  r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  return r;
}

// The date words of `sched`/`due` read the way quick capture reads them
// ("tomorrow 14:00", "пт", "next monday 9:30"), or an ISO date. Nothing else
// may be left over: "sched X tomorrow or friday" is refused rather than half
// read.
bool readWhen(const AppController& c, const QString& text, const QDateTime& now, QDateTime* when, bool* hasTime) {
  const QDate iso = QDate::fromString(text.trimmed(), Qt::ISODate);
  if(iso.isValid()) {
    *when = QDateTime(iso, QTime(0, 0));
    *hasTime = false;
    return true;
  }
  const QDateTime isoTime = QDateTime::fromString(text.trimmed(), Qt::ISODate);
  if(isoTime.isValid()) {
    *when = isoTime;
    *hasTime = true;
    return true;
  }
  const QVariantMap p = c.captureParse(text, now, {});
  const QString rest = p.value(QStringLiteral("title")).toString().trimmed();
  QDateTime at = p.value(QStringLiteral("when")).toDateTime();
  bool timed = p.value(QStringLiteral("whenHasTime")).toBool();
  if(!at.isValid()) {
    at = p.value(QStringLiteral("due")).toDateTime();
    timed = p.value(QStringLiteral("dueHasTime")).toBool();
  }
  if(!at.isValid() || !rest.isEmpty()) {
    return false;
  }
  *when = at;
  *hasTime = timed;
  return true;
}

bool isNone(const QString& v) {
  return v.compare(QLatin1String("none"), Qt::CaseInsensitive) == 0 || v == QStringLiteral("нет");
}

// `name` is what the line calls the task: its tracker key when it has one.
Response setDate(AppController& c, const Request& req, const QString& id, const QString& name, const QDateTime& now) {
  const bool due = req.verb == Verb::Due;
  const QString field = due ? QStringLiteral("due") : QStringLiteral("scheduled");
  QDateTime when;
  bool hasTime = false;
  if(!isNone(req.value) && !readWhen(c, req.value, now, &when, &hasTime)) {
    return failure(kExitUsage,
                   QStringLiteral("could not read a date in '%1'; e.g. tomorrow 14:00, fri, 2026-10-12 or none").arg(req.value));
  }
  const QVariantMap before = c.taskById(id);
  const bool tracker = !before.value(QStringLiteral("externalProvider")).toString().isEmpty();
  const QString language = c.language();
  // Not the user's hand in the window: no sound.
  c.setSoundMuted(true);
  const bool changed = c.rescheduleTask(id, field, when, hasTime);
  c.setSoundMuted(false);
  QString line;
  if(!changed) {
    line = cliText(QStringLiteral("unchanged"), language).arg(name);
  } else if(!when.isValid()) {
    line = cliText(due ? QStringLiteral("dueCleared") : QStringLiteral("schedCleared"), language).arg(name);
  } else {
    line =
        cliText(due ? QStringLiteral("due") : QStringLiteral("sched"), language).arg(name, humanDate(when, hasTime, language, now.date()));
  }
  if(changed && due && tracker) {
    line += QStringLiteral(" (") + cliText(QStringLiteral("dueMine"), language) + QChar(')');
  }
  return changeResult(c, id, line, changed, req.json, now);
}

// Estimate and someday go through saveTask with the task's own draft, as the
// editor saves them: same undo step, same "someday files it under Backlog".
Response saveField(AppController& c, const Request& req, const QString& id, const QString& name, const QDateTime& now) {
  QVariantMap draft = c.taskById(id);
  const QString language = c.language();
  QString line;
  bool changed = false;
  if(req.verb == Verb::Est) {
    const int minutes = parseEstimate(req.value);
    if(minutes < 0) {
      return failure(kExitUsage, QStringLiteral("'%1' is not an estimate; e.g. 2h, 90m, 1h30m or none").arg(req.value));
    }
    changed = draft.value(QStringLiteral("estimateMinutes")).toInt() != minutes;
    draft.insert(QStringLiteral("estimateMinutes"), minutes);
    line = minutes == 0 ? cliText(QStringLiteral("estCleared"), language).arg(name)
                        : cliText(QStringLiteral("est"), language).arg(name, humanMinutes(minutes, language));
  } else {
    const bool on = req.value != QLatin1String("off");
    changed = draft.value(QStringLiteral("someday")).toBool() != on;
    draft.insert(QStringLiteral("someday"), on);
    line = cliText(on ? QStringLiteral("someday") : QStringLiteral("somedayOff"), language).arg(name);
  }
  if(!changed) {
    return changeResult(c, id, cliText(QStringLiteral("unchanged"), language).arg(name), false, req.json, now);
  }
  draft.insert(QStringLiteral("_originalId"), id);
  QStringList toasts;
  const QObject guard;
  QObject::connect(&c, &AppController::toast, &guard, [&toasts](const QString& message, const QString&) {
    toasts << message;
  });
  c.setSoundMuted(true);
  const bool saved = c.saveTask(draft);
  c.setSoundMuted(false);
  if(!saved) {
    return failure(kExitData, QStringLiteral("could not change %1: %2").arg(name, reasons(toasts, QStringLiteral("refused"))));
  }
  // Someday files a task under Backlog, and taking it back leaves it there:
  // the line says where it is rather than leave that to be found (A3-18).
  if(req.verb == Verb::Someday) {
    const QString was = draft.value(QStringLiteral("status")).toString();
    const QString is = c.taskById(id).value(QStringLiteral("status")).toString();
    QString name = is;
    for(const QVariant& v : c.statuses()) {
      if(v.toMap().value(QStringLiteral("id")).toString() == is) {
        name = v.toMap().value(QStringLiteral("name")).toString();
      }
    }
    if(is != was) {
      line += cliText(QStringLiteral("column"), language).arg(name);
    } else if(req.value == QLatin1String("off") && is == QLatin1String("backlog")) {
      line += cliText(QStringLiteral("stays"), language).arg(name);
    }
  }
  return changeResult(c, id, line, true, req.json, now);
}

// sched / due / est / someday: the task the argument names (any profile; "."
// the branch's), changed in its own profile.
Response plan(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const QString id = p.tasks.at(ref.task).id;
  const QString name = shownKey(p.tasks.at(ref.task));
  const ProfileScope scope(c, p.id, /*restore=*/true);
  if(req.verb == Verb::Sched || req.verb == Verb::Due) {
    return setDate(c, req, id, name, now);
  }
  return saveField(c, req, id, name, now);
}

Response waitsCmd(const AppController& c, const Request& req) {
  const QVariantList rows = c.mrWaitRows();
  Response r;
  if(req.json) {
    QJsonArray arr;
    for(const QVariant& v : rows) {
      const QVariantMap m = v.toMap();
      if(m.value(QStringLiteral("leaving")).toBool()) {
        continue;
      }
      arr.append(QJsonObject::fromVariantMap(m));
    }
    r.out = QString::fromUtf8(QJsonDocument(arr).toJson(QJsonDocument::Indented));
    return r;
  }
  QStringList lines;
  for(const QVariant& v : rows) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("leaving")).toBool()) {
      continue;
    }
    const QString title = m.value(QStringLiteral("title")).toString();
    const QString age = m.value(QStringLiteral("age")).toString();
    lines << (age.isEmpty() ? title : QStringLiteral("%1 (%2)").arg(title, age));
  }
  if(!lines.isEmpty()) {
    r.out = lines.join(QLatin1Char('\n')) + QLatin1Char('\n');
  }
  return r;
}

Response nextCmd(const AppController& c, const Request& req) {
  const QVariantMap comp = c.companionData();
  const QVariantMap nm = comp.value(QStringLiteral("nextMeeting")).toMap();
  Response r;
  if(req.json) {
    r.out = QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(nm)).toJson(QJsonDocument::Indented));
    return r;
  }
  if(!nm.isEmpty()) {
    const QString time = nm.value(QStringLiteral("time")).toString();
    const QString title = nm.value(QStringLiteral("title")).toString();
    const QString url = nm.value(QStringLiteral("url")).toString();
    r.out = url.isEmpty() ? QStringLiteral("%1 %2\n").arg(time, title) : QStringLiteral("%1 %2 (%3)\n").arg(time, title, url);
  }
  return r;
}

Response timerCmd(AppController& c, const Request& req) {
  Response r;
  if(req.value == QLatin1String("stop")) {
    const QVariantMap cur = c.runningTimer();
    const QString id = cur.value(QStringLiteral("id")).toString();
    if(id.isEmpty()) {
      if(req.json) {
        r.out = QStringLiteral("{\"running\":false}\n");
      }
      return r;
    }
    c.stopTaskTimer(id);
    if(req.json) {
      QJsonObject o;
      o.insert(QStringLiteral("running"), false);
      o.insert(QStringLiteral("stoppedId"), id);
      r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
    } else {
      r.out = QStringLiteral("Stopped %1\n").arg(id);
    }
    return r;
  }
  if(req.value == QLatin1String("start")) {
    const Snapshot before = snapshotOf(c);
    QString why;
    const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
    if(!ref.found()) {
      return failure(kExitNotFound, why);
    }
    const ProfileData& p = before.profiles.at(ref.profile);
    const QString id = p.tasks.at(ref.task).id;
    const ProfileScope scope(c, p.id, /*restore=*/true);
    c.startTaskTimer(id);
    const QVariantMap cur = c.runningTimer();
    if(req.json) {
      QJsonObject o = QJsonObject::fromVariantMap(cur);
      o.insert(QStringLiteral("running"), true);
      r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
    } else {
      r.out = QStringLiteral("Started %1\n").arg(id);
    }
    return r;
  }
  const QVariantMap cur = c.runningTimer();
  const bool running = !cur.value(QStringLiteral("id")).toString().isEmpty();
  if(req.json) {
    QJsonObject o = QJsonObject::fromVariantMap(cur);
    o.insert(QStringLiteral("running"), running);
    r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  } else if(running) {
    const int secs = cur.value(QStringLiteral("seconds")).toInt();
    r.out = QStringLiteral("%1 %2 (%3m)\n")
                .arg(cur.value(QStringLiteral("id")).toString(), cur.value(QStringLiteral("title")).toString())
                .arg(secs / 60);
  }
  return r;
}

Response terminalLog(AppController& c, const Request& req, const QString& profileId, const QDateTime& now) {
  // Only accept the private spool created by CliMain, never an arbitrary path
  // supplied over the socket.
  static const QRegularExpression token(QStringLiteral("\\A\\.stdin-[A-Za-z0-9]{6}\\z"));
  const QDir folder(QDir(heap::paths::dataDir()).filePath(req.value));
  const QFileInfo log(folder.filePath(QStringLiteral("terminal.log")));
  if(!token.match(req.value).hasMatch() || QFileInfo(folder.path()).isSymLink() || log.isSymLink() || !log.isFile() || log.size() <= 0) {
    return failure(kExitData, QStringLiteral("missing or invalid terminal log"));
  }
  const QVariantList files = c.importAttachments({QUrl::fromLocalFile(log.filePath())}, true);
  if(files.isEmpty()) {
    return failure(kExitData, QStringLiteral("could not store terminal log"));
  }
  const QString stamp = heap::text::formatDateTime(now, QStringLiteral("dayMonth"), c.language(), false);
  const QString title = (req.text.isEmpty() ? QStringLiteral("Terminal") : req.text) + QStringLiteral(" · ") + stamp;
  const QVariantMap file = files.first().toMap();
  const QString id = c.saveTerminalLog(profileId, title, file.value(QStringLiteral("ref")).toString(), now);
  if(id.isEmpty()) {
    return failure(kExitData, QStringLiteral("could not save terminal log note"));
  }
  Response r;
  if(req.json) {
    const QJsonObject result{{QStringLiteral("noteId"), id},
                             {QStringLiteral("title"), title},
                             {QStringLiteral("profileId"), profileId},
                             {QStringLiteral("bytes"), log.size()},
                             {QStringLiteral("attachmentId"), file.value(QStringLiteral("id")).toString()}};
    r.out = QString::fromUtf8(QJsonDocument(result).toJson(QJsonDocument::Compact)) + QLatin1Char('\n');
  } else {
    r.out = QStringLiteral("Saved %1  tabless://note/%2\n").arg(title, id);
  }
  return r;
}

Response noteCmd(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  const int pi = findProfile(before, req.profile);
  if(pi < 0) {
    return failure(kExitNotFound, QStringLiteral("no profile '%1'").arg(req.profile));
  }
  if(req.stdinLog) {
    return terminalLog(c, req, before.profiles.at(pi).id, now);
  }
  const ProfileScope scope(c, before.profiles.at(pi).id, /*restore=*/true);
  const QString noteId = c.appendNoteEntry(req.text);
  Response r;
  if(req.json) {
    QJsonObject o;
    o.insert(QStringLiteral("noteId"), noteId);
    o.insert(QStringLiteral("text"), req.text);
    r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  } else {
    r.out = QStringLiteral("Added to note %1\n").arg(noteId);
  }
  return r;
}

Response focusCmd(AppController& c, const Request& req) {
  Response r;
  if(req.value == QLatin1String("stop")) {
    c.stopImmersion();
    if(req.json) {
      r.out = QStringLiteral("{\"active\":false}\n");
    } else {
      r.out = QStringLiteral("Focus stopped\n");
    }
    return r;
  }
  if(req.value == QLatin1String("start")) {
    const Snapshot before = snapshotOf(c);
    QString targetId;
    if(!req.taskId.isEmpty()) {
      QString why;
      const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
      if(!ref.found()) {
        return failure(kExitNotFound, why);
      }
      const ProfileData& p = before.profiles.at(ref.profile);
      targetId = p.tasks.at(ref.task).id;
      const ProfileScope scope(c, p.id, /*restore=*/true);
      c.startImmersion(targetId);
    } else {
      c.startImmersion();
    }
    if(req.json) {
      QJsonObject o;
      o.insert(QStringLiteral("active"), c.immersion());
      o.insert(QStringLiteral("taskId"), c.immersionTaskId());
      r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
    } else {
      r.out = c.immersionTaskId().isEmpty() ? QStringLiteral("Focus started\n")
                                            : QStringLiteral("Focus started on %1\n").arg(c.immersionTaskId());
    }
    return r;
  }
  if(req.json) {
    QJsonObject o;
    o.insert(QStringLiteral("active"), c.immersion());
    o.insert(QStringLiteral("taskId"), c.immersionTaskId());
    r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  } else if(c.immersion()) {
    r.out =
        c.immersionTaskId().isEmpty() ? QStringLiteral("Focus active\n") : QStringLiteral("Focus active: %1\n").arg(c.immersionTaskId());
  }
  return r;
}

Response logCmd(AppController& c, const Request& req) {
  const Snapshot snap = snapshotOf(c);
  const NowResult now = resolveNow(snap, req.branch);
  if(!now.ref.found()) {
    return failure(kExitNotFound, QStringLiteral("no active task (start a timer or checkout a task branch)"));
  }
  const ProfileData& p = snap.profiles.at(now.ref.profile);
  const Task& t = p.tasks.at(now.ref.task);
  const ProfileScope scope(c, p.id, /*restore=*/true);
  if(!c.appendTaskDebugLog(t.id, req.text)) {
    return failure(kExitData, QStringLiteral("could not append debug log to %1").arg(t.id));
  }
  Response r;
  if(req.json) {
    QJsonObject o;
    o.insert(QStringLiteral("taskId"), t.id);
    o.insert(QStringLiteral("key"), shownKey(t));
    o.insert(QStringLiteral("logged"), req.text);
    r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  } else {
    r.out = QStringLiteral("Logged to %1: %2\n").arg(shownKey(t), req.text);
  }
  return r;
}

Response seenCmd(AppController& c, const Request& req) {
  const QVariantList hits = c.searchErrorMemory(req.text, QString(), 5);
  Response r;
  if(req.json) {
    r.out = QString::fromUtf8(QJsonDocument(QJsonArray::fromVariantList(hits)).toJson(QJsonDocument::Indented));
    return r;
  }
  if(hits.isEmpty()) {
    r.out = QStringLiteral("No similar past errors found.\n");
    return r;
  }
  QStringList lines;
  for(const QVariant& v : hits) {
    const QVariantMap m = v.toMap();
    lines << QStringLiteral("[%1] %2 (%3)")
                 .arg(m.value(QStringLiteral("kind")).toString(),
                      m.value(QStringLiteral("title")).toString(),
                      m.value(QStringLiteral("date")).toString());
  }
  r.out = lines.join(QLatin1Char('\n')) + QLatin1Char('\n');
  return r;
}

Response syncCmd(AppController& c, const Request& req) {
  QVariantMap res;
  const bool ok = c.runPersonalGitSyncBlocking(&res);
  if(!ok) {
    return failure(kExitData, res.value(QStringLiteral("error")).toString());
  }
  Response r;
  if(req.json) {
    r.out = QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(res)).toJson(QJsonDocument::Indented));
  } else {
    const int conflicts = res.value(QStringLiteral("conflicts")).toInt();
    r.out = conflicts > 0 ? QStringLiteral("Synced (%1 conflicts)\n").arg(conflicts) : QStringLiteral("Synced\n");
  }
  return r;
}

Response moveCmd(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  const QString target = findStatus(p.statuses, req.value);
  if(target.isEmpty()) {
    return failure(kExitNotFound, QStringLiteral("no column '%1' in profile '%2'").arg(req.value, p.name));
  }
  const QString id = t.id;
  QStringList toasts;
  const QObject guard;
  QObject::connect(&c, &AppController::toast, &guard, [&toasts](const QString& message, const QString&) {
    toasts << message;
  });
  bool moved = false;
  {
    const ProfileScope scope(c, p.id, /*restore=*/true);
    c.setSoundMuted(true);
    c.moveTask(id, target);
    c.setSoundMuted(false);
    const Snapshot after = snapshotOf(c);
    const TaskRef movedRef = findTask(after, id, findProfile(after, QString()));
    moved = movedRef.found() && after.profiles.at(movedRef.profile).tasks.at(movedRef.task).status == target;
  }
  if(!moved) {
    return failure(kExitData,
                   QStringLiteral("could not move %1 to %2: %3")
                       .arg(shownKey(t), statusName(p.statuses, target), reasons(toasts, QStringLiteral("refused"))));
  }
  return changeResult(c, id, QStringLiteral("Moved %1 → %2").arg(shownKey(t), statusName(p.statuses, target)), true, req.json, now);
}

Response editCmd(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  const QString id = t.id;
  const QString name = shownKey(t);
  const ProfileScope scope(c, p.id, /*restore=*/true);

  if(req.hasEditTitle || req.hasEditPriority || req.hasEditDesc) {
    QVariantMap draft = c.taskById(id);
    if(req.hasEditTitle) {
      if(req.editTitle.trimmed().isEmpty()) {
        return failure(kExitUsage, QStringLiteral("--title cannot be empty"));
      }
      draft.insert(QStringLiteral("title"), req.editTitle.trimmed());
    }
    if(req.hasEditPriority) {
      const QString pr = req.editPriority.toUpper();
      if(pr != QLatin1String("P0") && pr != QLatin1String("P1") && pr != QLatin1String("P2") && pr != QLatin1String("P3")) {
        return failure(kExitUsage, QStringLiteral("priority must be P0, P1, P2 or P3, not '%1'").arg(req.editPriority));
      }
      draft.insert(QStringLiteral("priority"), pr);
    }
    if(req.hasEditDesc) {
      draft.insert(QStringLiteral("desc"), req.editDesc);
    }
    draft.insert(QStringLiteral("_originalId"), id);
    QStringList toasts;
    const QObject guard;
    QObject::connect(&c, &AppController::toast, &guard, [&toasts](const QString& message, const QString&) {
      toasts << message;
    });
    c.setSoundMuted(true);
    const bool saved = c.saveTask(draft);
    c.setSoundMuted(false);
    if(!saved) {
      return failure(kExitData, QStringLiteral("could not edit %1: %2").arg(name, reasons(toasts, QStringLiteral("refused"))));
    }
  }
  if(req.hasEditDue) {
    QDateTime when;
    bool hasTime = false;
    if(!isNone(req.editDue) && !readWhen(c, req.editDue, now, &when, &hasTime)) {
      return failure(kExitUsage, QStringLiteral("could not read due date '%1'").arg(req.editDue));
    }
    c.setSoundMuted(true);
    c.rescheduleTask(id, QStringLiteral("due"), when, hasTime);
    c.setSoundMuted(false);
  }
  if(req.hasEditScheduled) {
    QDateTime when;
    bool hasTime = false;
    if(!isNone(req.editScheduled) && !readWhen(c, req.editScheduled, now, &when, &hasTime)) {
      return failure(kExitUsage, QStringLiteral("could not read scheduled date '%1'").arg(req.editScheduled));
    }
    c.setSoundMuted(true);
    c.rescheduleTask(id, QStringLiteral("scheduled"), when, hasTime);
    c.setSoundMuted(false);
  }
  return changeResult(c, id, QStringLiteral("Updated %1").arg(name), true, req.json, now);
}

Response deleteCmd(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  const QString id = t.id;
  const QString name = shownKey(t);
  const ProfileScope scope(c, p.id, /*restore=*/true);

  if(req.confirmDelete && !req.archiveOnly) {
    c.setSoundMuted(true);
    c.deleteTask(id);
    c.setSoundMuted(false);
    Response r;
    if(req.json) {
      r.out =
          QString::fromUtf8(
              QJsonDocument(QJsonObject{{QStringLiteral("id"), id}, {QStringLiteral("deleted"), true}}).toJson(QJsonDocument::Compact)) +
          QChar('\n');
    } else {
      r.out = QStringLiteral("Deleted %1\n").arg(name);
    }
    return r;
  }
  c.setSoundMuted(true);
  c.setArchived(id, true);
  c.setSoundMuted(false);
  return changeResult(c, id, QStringLiteral("Archived %1 (pass --yes to permanently delete)").arg(name), true, req.json, now);
}

Response profileCmd(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot s = snapshotOf(c);
  if(req.value == QLatin1String("switch")) {
    const int pi = findProfile(s, req.text);
    if(pi < 0) {
      return failure(kExitNotFound, QStringLiteral("no profile '%1'").arg(req.text));
    }
    const ProfileData& target = s.profiles.at(pi);
    c.setActiveProfileId(target.id);
    Response r;
    if(req.json) {
      r.out = QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("id"), target.id}, {QStringLiteral("name"), target.name}})
                                    .toJson(QJsonDocument::Compact)) +
              QChar('\n');
    } else {
      r.out = QStringLiteral("Switched to %1 (%2)\n").arg(target.name.isEmpty() ? target.id : target.name, target.id);
    }
    return r;
  }
  return answer(s, req, now);
}

}  // namespace

Response execute(AppController& controller, const Request& request, const QDateTime& now) {
  switch(request.verb) {
    case Verb::Add:
      return add(controller, request, now);
    case Verb::Done:
      return done(controller, request, now);
    case Verb::Open:
      return open(controller, request);
    case Verb::Sched:
    case Verb::Due:
    case Verb::Est:
    case Verb::Someday:
      return plan(controller, request, now);
    case Verb::Waits:
      return waitsCmd(controller, request);
    case Verb::Next:
      return nextCmd(controller, request);
    case Verb::Timer:
      return timerCmd(controller, request);
    case Verb::Focus:
      return focusCmd(controller, request);
    case Verb::Note:
      return noteCmd(controller, request, now);
    case Verb::Log:
      return logCmd(controller, request);
    case Verb::Seen:
      return seenCmd(controller, request);
    case Verb::Sync:
      return syncCmd(controller, request);
    case Verb::Move:
      return moveCmd(controller, request, now);
    case Verb::Edit:
      return editCmd(controller, request, now);
    case Verb::Delete:
      return deleteCmd(controller, request, now);
    case Verb::Profile:
      return profileCmd(controller, request, now);
    case Verb::Now:
    case Verb::Status:
    case Verb::List:
    case Verb::Today:
    case Verb::Standup:
    case Verb::Show:
    case Verb::Search:
      return answer(snapshotOf(controller), request, now);
    case Verb::Help:
    case Verb::Version:
      break;
  }
  Response r;
  r.out = helpText();
  return r;
}

Response applyHeadless(const Request& request, const QDateTime& now) {
  if(const QString unusable = unusableState(); !unusable.isEmpty()) {
    return failure(kExitData, QStringLiteral("nothing changed: ") + unusable);
  }
  Response r;
  AppController controller;
  if(controller.storageState() != QLatin1String("ok")) {
    r.exitCode = kExitData;
    r.err = QStringLiteral("tabless: nothing changed: %1\n").arg(controller.storageMessage());
    return r;
  }
  r = execute(controller, request, now);
  controller.flushSave();
  if(controller.storageState() != QLatin1String("ok")) {
    r.exitCode = kExitData;
    r.err += QStringLiteral("tabless: the change was not saved: %1\n").arg(controller.storageMessage());
  }
  return r;
}

}  // namespace heap::cli
