#include "AppController.h"

#include "board/ColumnCategory.h"
#include "cli/CliExecutor.h"
#include "cli/CliQuery.h"
#include "local/DisplayDates.h"
#include "markdown/TerminalText.h"
#include "platform/DeepLink.h"

#include <QEventLoop>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QRegularExpression>
#include <QStringList>

#include <algorithm>
#include <memory>

namespace heap::cli {

namespace {

Snapshot snapshotOf(const AppController& c) {
  auto snapshot = snapshotFromProfiles(c.profilesSnapshot(), c.activeProfileId(), c.taskIdPrefix(), c.language());
  snapshot.linkBranches = c.gitLinksBranches();
  return snapshot;
}

Response failure(int code, const QString& message) {
  Response r;
  r.exitCode = code;
  r.err = QStringLiteral("tabless: ") + message + QChar('\n');
  return r;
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

// A local move does not prove that the linked ticket has been closed.
Response doneResult(
    const AppController& c, const QString& taskId, bool alreadyDone, bool json, const QDateTime& now, const QString& profile) {
  const Snapshot after = snapshotOf(c);
  const int pi = findProfile(after, profile);
  const TaskRef ref = pi >= 0 ? findTask(after, QStringLiteral("id:") + taskId, -1, pi) : TaskRef{};
  if(!ref.found() || after.profiles.at(pi).id != profile) {
    return failure(kExitData, cliText(QStringLiteral("resultMissing"), after.language));
  }
  const ProfileData& p = after.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  if(!heap::board::doneColumnIds(p.statuses).contains(t.status)) {
    return failure(kExitData, cliText(QStringLiteral("resultMissing"), after.language));
  }
  Response r;
  if(json) {
    r.out = QString::fromUtf8(QJsonDocument(taskJson(p, t, now)).toJson(QJsonDocument::Indented));
  } else {
    QString key = alreadyDone ? QStringLiteral("alreadyDone") : QStringLiteral("done");
    if(!t.externalProvider.isEmpty() || !t.externalId.isEmpty()) {
      key += QStringLiteral("Tracked");
    } else if(t.local.reminder) {
      key += QStringLiteral("Reminder");
    }
    r.out = cliText(key, after.language).arg(shownKey(t), t.title) + QChar('\n');
  }
  return r;
}

Response add(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  const int pi = findProfile(before, req.profile);
  if(pi < 0) {
    return failure(kExitNotFound, QStringLiteral("unknown or ambiguous profile. Specify --profile <id>"));
  }
  QString id;
  QString note;  // stderr: a "+Name" that --profile overrode
  // "+Globex" in the text sends the task there, as quick capture does
  // (F1-new-2); an explicit --profile wins and says so.
  int target = pi;
  {
    const ProfileScope probe(c, before.profiles.at(pi).id, /*restore=*/true);
    if(c.activeProfileId() != before.profiles.at(pi).id) {
      return failure(kExitData, QStringLiteral("could not activate the selected profile"));
    }
    const QString named = c.quickTaskDraft(req.text, now).value(QStringLiteral("_targetProfileId")).toString();
    const int ni = named.isEmpty() ? -1 : findProfile(before, named);
    if(named.isEmpty()) {
      static const QRegularExpression addressed(QStringLiteral(R"((?:^|\s)\+([\p{L}][\p{L}\d._-]*)(?=\s|$))"));
      const auto hint = addressed.match(req.text);
      if(hint.hasMatch() && findProfile(before, hint.captured(1)) < 0) {
        note = QStringLiteral("tabless: unknown or ambiguous +profile kept in the task text. Check the profile name.\n");
      }
    }
    if(ni >= 0 && ni != pi) {
      if(req.profile.isEmpty()) {
        target = ni;
      } else {
        note = cliText(QStringLiteral("profileWins"), before.language) + QChar('\n');
      }
    }
  }
  {
    const ProfileScope scope(c, before.profiles.at(target).id, /*restore=*/true);
    if(c.activeProfileId() != before.profiles.at(target).id) {
      return failure(kExitData, QStringLiteral("could not activate the selected profile"));
    }
    QVariantMap draft = c.quickTaskDraft(req.text, now);
    if(draft.value(QStringLiteral("title")).toString().trimmed().isEmpty()) {
      return failure(kExitUsage, QStringLiteral("nothing to add. Include a task title as well as a date"));
    }
    draft.remove(QStringLiteral("_targetProfileId"));
    id = draft.value(QStringLiteral("id")).toString();
    if(!c.saveTask(draft)) {
      return failure(kExitData, QStringLiteral("could not add the task. Check the task ID and data folder permissions in Tabless."));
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
  return failure(kExitData, QStringLiteral("could not verify the new task. Check tabless list before retrying."));
}

Response done(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why, req.profile, req.worktree);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const Task& t = p.tasks.at(ref.task);
  // Leave the active editor and its profile in place. No click sound for
  // a background command, including an idempotent retry (APP-177).
  c.setSoundMuted(true);
  const auto result = c.completeTaskInProfile(p.id, t.id);
  c.setSoundMuted(false);
  if(result.value("error").toString() == QLatin1String("noDoneColumn")) {
    return failure(kExitData, cliText(QStringLiteral("noDoneColumn"), before.language));
  }
  const bool already = result.value("alreadyDone").toBool();
  if(!already && result.value("count").toInt() != 1) {
    return failure(kExitData, cliText(QStringLiteral("doneFailed"), before.language));
  }
  return doneResult(c, t.id, already, req.json, now, p.id);
}

Response open(AppController& c, const Request& req) {
  const Snapshot s = snapshotOf(c);
  QString why;
  const TaskRef ref = resolveTaskArg(s, req.taskId, req.branch, &why, req.profile, req.worktree);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = s.profiles.at(ref.profile);
  const QString id = p.tasks.at(ref.task).id;
  const QString name = shownKey(p.tasks.at(ref.task));
  // Opening a task of another profile is going there.
  const ProfileScope scope(c, p.id, /*restore=*/false);
  if(c.activeProfileId() != p.id) {
    return failure(kExitData, QStringLiteral("could not activate the selected profile"));
  }
  emit c.openTaskRequested(id, p.id);
  Response r;
  r.out =
      req.json
          ? QString::fromUtf8(
                QJsonDocument(QJsonObject{{QStringLiteral("id"), id}, {QStringLiteral("profile"), p.id}}).toJson(QJsonDocument::Compact)) +
                QChar('\n')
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
  const TaskRef ref = findTask(after, QStringLiteral("id:") + taskId, -1, findProfile(after, QString()));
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
  const QString input = text.trimmed();
  const QDate iso = input.size() == 10 ? QDate::fromString(input, Qt::ISODate) : QDate();
  if(iso.isValid()) {
    *when = QDateTime(iso, QTime(0, 0));
    *hasTime = false;
    return true;
  }
  const QDateTime isoTime = QDateTime::fromString(input, Qt::ISODate);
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
    return failure(kExitUsage, QStringLiteral("could not read a date. Use tomorrow 14:00, fri, 2026-10-12 or none"));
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
    const auto local = heap::local::displayTaskDate(when, hasTime);
    line =
        cliText(due ? QStringLiteral("due") : QStringLiteral("sched"), language).arg(name, humanDate(local, hasTime, language, now.date()));
  }
  if(changed && due && tracker) {
    line += QStringLiteral(" · ") + cliText(QStringLiteral("dueMine"), language);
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
      return failure(kExitUsage, QStringLiteral("value is not an estimate. Use 2h, 90m, 1h30m or none"));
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
  c.setSoundMuted(true);
  const bool saved = c.saveTask(draft);
  c.setSoundMuted(false);
  if(!saved) {
    return failure(kExitData, QStringLiteral("could not change the task. Check its status and data folder permissions in Tabless."));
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
  const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why, req.profile, req.worktree);
  if(!ref.found()) {
    return failure(kExitNotFound, why);
  }
  const ProfileData& p = before.profiles.at(ref.profile);
  const QString id = p.tasks.at(ref.task).id;
  const QString name = shownKey(p.tasks.at(ref.task));
  const ProfileScope scope(c, p.id, /*restore=*/true);
  if(c.activeProfileId() != p.id) {
    return failure(kExitData, QStringLiteral("could not activate the selected profile"));
  }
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
  const Snapshot state = snapshotOf(c);
  const NowResult timer = resolveNow(state, {}, req.profile);
  const QString owner = timer.ref.found() ? state.profiles.at(timer.ref.profile).id : QString();
  if(req.value == QLatin1String("stop")) {
    const QString id = timer.ref.found() ? state.profiles.at(timer.ref.profile).tasks.at(timer.ref.task).id : QString();
    if(id.isEmpty()) {
      if(req.json) {
        r.out = QStringLiteral("{\"running\":false}\n");
      }
      return r;
    }
    c.stopTaskTimer(id, owner);
    if(resolveNow(snapshotOf(c), {}, owner).ref.found()) {
      return failure(kExitData, QStringLiteral("could not stop task timer"));
    }
    if(req.json) {
      QJsonObject o;
      o.insert(QStringLiteral("running"), false);
      o.insert(QStringLiteral("stoppedId"), id);
      o.insert(QStringLiteral("profile"), owner);
      r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
    } else {
      r.out = QStringLiteral("Stopped %1\n").arg(id);
    }
    return r;
  }
  if(req.value == QLatin1String("start")) {
    const Snapshot before = snapshotOf(c);
    QString why;
    const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why, req.profile, req.worktree);
    if(!ref.found()) {
      return failure(kExitNotFound, why);
    }
    const ProfileData& p = before.profiles.at(ref.profile);
    const QString id = p.tasks.at(ref.task).id;
    const auto other = resolveNow(before, {});
    if(!req.profile.isEmpty() && other.ref.found() && other.ref.profile != ref.profile) {
      return failure(kExitData, QStringLiteral("a timer is running in another profile. Check tabless timer status and stop it first."));
    }
    const ProfileScope scope(c, p.id, /*restore=*/true);
    if(c.activeProfileId() != p.id) {
      return failure(kExitData, QStringLiteral("could not activate the selected profile"));
    }
    c.startTaskTimer(id);
    auto cur = c.runningTimer();
    if(cur.value(QStringLiteral("id")).toString() != id) {
      return failure(kExitData, QStringLiteral("could not start task timer"));
    }
    cur.insert(QStringLiteral("profile"), p.id);
    if(req.json) {
      QJsonObject o = QJsonObject::fromVariantMap(cur);
      o.insert(QStringLiteral("running"), true);
      r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
    } else {
      r.out = QStringLiteral("Started %1\n").arg(id);
    }
    return r;
  }
  QVariantMap cur;
  const bool running = timer.ref.found();
  if(running) {
    const Task& t = state.profiles.at(timer.ref.profile).tasks.at(timer.ref.task);
    cur = {{QStringLiteral("profile"), owner},
           {QStringLiteral("id"), t.id},
           {QStringLiteral("key"), shownKey(t)},
           {QStringLiteral("title"), t.title},
           {QStringLiteral("seconds"), qMax<qint64>(0, t.trackedSeconds + t.timerStartedAt.secsTo(QDateTime::currentDateTime()))}};
  }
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

bool sameCaptureOwner(const Request& req, const ProfileData& profile) {
  // Receivers from older versions and a brand-new data directory can only
  // supply the id. Never substitute a later profile when the stamp is known.
  return (req.stdinOwner.isEmpty() || req.stdinOwner == profile.id) &&
         (req.stdinOwnerCreated.isEmpty() || req.stdinOwnerCreated == profile.createdUtc);
}

QString consoleTitle(QString display) {
  heap::terminal::stripFormatting(display);
  static const QRegularExpression controls(QStringLiteral(R"([\x00-\x1f\x7f-\x9f])"));
  return display.simplified().remove(controls);
}

Response terminalLog(AppController& c, const Request& req, const QString& profileId, const QDateTime& now, const QVariantMap& file) {
  if(file.value("busy").toBool()) {
    return failure(kExitData, QStringLiteral("too many captures in progress, retry when earlier jobs finish"));
  }
  if(file.isEmpty()) {
    return failure(kExitData, QStringLiteral("could not verify or store terminal log, check the source bytes and available disk space"));
  }
  const QString stamp = c.dateTimeLabel(now, QStringLiteral("dayMonth"));
  const QString title = (req.text.isEmpty() ? QStringLiteral("Terminal") : req.text) + QStringLiteral(" · ") + stamp;
  if(!req.stdinAttachment.isEmpty() && file.value("id").toString() != req.stdinAttachment) {
    return failure(kExitData, QStringLiteral("log bytes changed during capture"));
  }
  const QString id = c.saveTerminalLog(profileId, title, file.value(QStringLiteral("ref")).toString(), now);
  if(id.isEmpty()) {
    return failure(kExitData, QStringLiteral("could not save terminal log note"));
  }
  Response r;
  if(req.json) {
    const QJsonObject result{{QStringLiteral("noteId"), id},
                             {QStringLiteral("link"), heap::platform::noteDeepLink(id, profileId)},
                             {QStringLiteral("title"), title},
                             {QStringLiteral("profileId"), profileId},
                             {QStringLiteral("bytes"), file.value("size").toLongLong()},
                             {QStringLiteral("previewClipped"), file.value("previewClipped").toBool()},
                             {QStringLiteral("attachmentId"), file.value(QStringLiteral("id")).toString()}};
    r.out = QString::fromUtf8(QJsonDocument(result).toJson(QJsonDocument::Compact)) + QLatin1Char('\n');
  } else {
    r.out = QStringLiteral("Saved %1  %2\n").arg(consoleTitle(title), heap::platform::noteDeepLink(id, profileId));
    if(file.value("previewClipped").toBool()) {
      r.out += QStringLiteral("Partial preview. The full log is attached.\n");
    }
  }
  return r;
}

Response noteCmd(AppController& c, const Request& req, const QDateTime& now) {
  const Snapshot before = snapshotOf(c);
  const int pi = findProfile(before, req.profile);
  if(pi < 0) {
    return failure(kExitNotFound, QStringLiteral("unknown or ambiguous profile. Specify --profile <id>"));
  }
  if(req.queryNoteTarget) {
    const auto& owner = before.profiles.at(pi);
    return {kExitOk, owner.id, {}, owner.createdUtc};
  }
  if(req.stdinLog) {
    if(!sameCaptureOwner(req, before.profiles.at(pi))) {
      return failure(kExitNotFound, QStringLiteral("the original capture profile no longer exists"));
    }
    return terminalLog(c, req, before.profiles.at(pi).id, now, c.prepareTerminalCapture(req.value, req.stdinAttachment));
  }
  const ProfileScope scope(c, before.profiles.at(pi).id, /*restore=*/true);
  if(c.activeProfileId() != before.profiles.at(pi).id) {
    return failure(kExitData, QStringLiteral("could not activate the selected profile"));
  }
  const QString noteId = c.appendNoteEntryAt(req.text, {}, now, req.newNote);
  const int row = c.notes()->indexOfId(noteId);
  if(noteId.isEmpty() || row < 0) {
    return failure(kExitData, QStringLiteral("could not save the note"));
  }
  const QString title = c.notes()->items().at(row).title;
  const auto link = heap::platform::noteDeepLink(noteId, c.activeProfileId());
  Response r;
  if(req.json) {
    QJsonObject o;
    o.insert(QStringLiteral("noteId"), noteId);
    o.insert(QStringLiteral("link"), link);
    o.insert(QStringLiteral("title"), title);
    o.insert(QStringLiteral("profile"), c.activeProfileId());
    o.insert(QStringLiteral("saved"), true);
    r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  } else {
    r.out = QStringLiteral("Saved to %1  %2\n").arg(consoleTitle(title), link);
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
      const TaskRef ref = resolveTaskArg(before, req.taskId, req.branch, &why, req.profile, req.worktree);
      if(!ref.found()) {
        return failure(kExitNotFound, why);
      }
      const ProfileData& p = before.profiles.at(ref.profile);
      targetId = p.tasks.at(ref.task).id;
      if(p.id != before.activeProfileId) {
        return failure(kExitNotFound, QStringLiteral("open the task profile before starting focus"));
      }
      c.startImmersion(targetId);
    } else {
      c.startImmersion();
    }
    if(!c.immersion() || (!targetId.isEmpty() && c.immersionTaskId() != targetId)) {
      return failure(kExitData, QStringLiteral("could not start focus"));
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
  if(!c.devToolsSettings().value(QStringLiteral("debugLog"), true).toBool()) {
    return failure(kExitData, QStringLiteral("Debug Log is disabled in Settings"));
  }
  const Snapshot snap = snapshotOf(c);
  const NowResult now = resolveNow(snap, req.branch, req.profile, req.worktree);
  if(!now.ref.found()) {
    return failure(kExitNotFound, QStringLiteral("no active task (start a timer or checkout a task branch)"));
  }
  const ProfileData& p = snap.profiles.at(now.ref.profile);
  const Task& t = p.tasks.at(now.ref.task);
  const ProfileScope scope(c, p.id, /*restore=*/true);
  if(c.activeProfileId() != p.id) {
    return failure(kExitData, QStringLiteral("could not activate the selected profile"));
  }
  const int line = c.appendDebugLogAndGetLine(t.id, req.text);
  if(line < 0) {
    return failure(kExitData, QStringLiteral("could not append to the task safely. Check for unclosed Markdown blocks."));
  }
  const QString section = t.externalProvider.isEmpty() ? QStringLiteral("description") : QStringLiteral("localNotes");
  const auto link = heap::platform::taskDeepLink(t.id, p.id, section, line);
  Response r;
  if(req.json) {
    QJsonObject o;
    o.insert(QStringLiteral("taskId"), t.id);
    o.insert(QStringLiteral("key"), shownKey(t));
    o.insert(QStringLiteral("logged"), true);
    o.insert(QStringLiteral("section"), section);
    o.insert(QStringLiteral("line"), line);
    o.insert(QStringLiteral("link"), link);
    o.insert(QStringLiteral("profile"), p.id);
    r.out = QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Indented));
  } else {
    r.out = QStringLiteral("Logged to %1 / %2 / Debug Log\n%3\n")
                .arg(shownKey(t), t.externalProvider.isEmpty() ? QStringLiteral("description") : QStringLiteral("local notes"), link);
  }
  return r;
}

std::optional<Response> seenError(AppController& c, const Request& req, QString& owner) {
  if(!c.devToolsSettings().value(QStringLiteral("errorMemory"), true).toBool()) {
    return failure(kExitData, QStringLiteral("Error Memory is disabled in Settings"));
  }
  if(!req.profile.isEmpty()) {
    const auto snapshot = snapshotOf(c);
    const int pi = findProfile(snapshot, req.profile);
    if(pi < 0) {
      return failure(kExitNotFound, QStringLiteral("unknown or ambiguous profile. Specify --profile <id>"));
    }
    owner = snapshot.profiles.at(pi).id;
  }
  return std::nullopt;
}

Response renderSeen(const QVariantMap& page, int requested, bool json) {
  const int total = page.value("total").toInt();
  const int first = page.value("offset").toInt();
  const int pages = std::max(1, total / kIncidentPageSize + (total % kIncidentPageSize != 0 ? 1 : 0));
  if(requested > pages || requested < 1 || first != (requested - 1) * kIncidentPageSize) {
    return failure(kExitNotFound, QStringLiteral("no such page, %1 results on %2 pages").arg(total).arg(pages));
  }
  auto hits = page.value("rows").toList();
  int position = first;
  for(auto& hit : hits) {
    auto m = hit.toMap();
    m.remove(QStringLiteral("anchor"));  // a local editor hint
    m["total"] = total;
    m["position"] = ++position;
    const auto kind = m.value("kind").toString();
    const auto id = m.value("id").toString();
    const auto profile = m.value("profileId").toString();
    const int line = m.value("line", -1).toInt();
    if(kind == QLatin1String("note")) {
      m["link"] = heap::platform::noteDeepLink(id, profile, line);
    } else if(kind == QLatin1String("docPage")) {
      m["link"] = heap::platform::docPageDeepLink(id, profile, line);
    } else if(kind == QLatin1String("task")) {
      m["link"] = heap::platform::taskDeepLink(id, profile, m.value("section").toString(), line);
    }
    hit = m;
  }
  Response r;
  if(json) {
    r.out = QString::fromUtf8(QJsonDocument(QJsonArray::fromVariantList(hits)).toJson(QJsonDocument::Indented));
    return r;
  }
  if(hits.isEmpty()) {
    r.out = QStringLiteral("No similar past errors found.\n");
    return r;
  }
  QStringList lines;
  if(total > hits.size()) {
    lines << QStringLiteral("%1-%2 of %3").arg(first + 1).arg(first + hits.size()).arg(total);
  }
  for(const QVariant& v : hits) {
    const QVariantMap m = v.toMap();
    const int line = m.value(QStringLiteral("line"), -1).toInt();
    const QString key = m.value(QStringLiteral("id")).toString();
    lines << QStringLiteral("[%1 / %2 / %3%4] %5 (%6)")
                 .arg(m.value(QStringLiteral("profileName")).toString(),
                      m.value(QStringLiteral("kind")).toString(),
                      key,
                      line >= 0 ? QStringLiteral(":") + QString::number(line + 1) : QString(),
                      m.value(QStringLiteral("title")).toString(),
                      m.value(QStringLiteral("date")).toString());
    if(!m.value("location").toString().isEmpty()) {
      lines << QStringLiteral("  ") + m.value("location").toString();
    }
    lines << QStringLiteral("  ") + m.value(QStringLiteral("basis")).toString();
    const auto excerpt = m.value(QStringLiteral("excerpt")).toString();
    if(m.contains("link")) {
      lines << QStringLiteral("  ") + m.value("link").toString();
    }
    if(!excerpt.isEmpty()) {
      lines << QStringLiteral("  ") + excerpt;
    }
  }
  if(requested < pages) {
    lines << QStringLiteral("Next: --page %1").arg(requested + 1);
  }
  for(auto& line : lines) {
    for(auto& ch : line) {
      if(ch.category() == QChar::Other_Control) {
        ch = QLatin1Char(' ');
      }
    }
  }
  r.out = lines.join(QLatin1Char('\n')) + QLatin1Char('\n');
  return r;
}

Response seenCmd(AppController& c, const Request& req) {
  QString owner;
  if(const auto error = seenError(c, req, owner)) {
    return *error;
  }
  const auto page = c.errorMemoryPage(req.text, {}, (req.incidentPage - 1) * kIncidentPageSize, kIncidentPageSize, owner, true);
  return renderSeen(page, req.incidentPage, req.json);
}

// Git errors and UI toasts can include paths, remote output and private task data.
// Use only fixed diagnostics in stderr and the JSON error field.
QString syncFailure(const AppController& controller, const QString& reason) {
  for(const char* key : {"settings.sync.syncing",
                         "settings.sync.empty",
                         "settings.sync.credentials",
                         "settings.sync.cliReview",
                         "settings.sync.saveFailed",
                         "settings.sync.choose",
                         "settings.sync.scopeChanged"}) {
    const QString message = controller.tr_(QString::fromLatin1(key));
    if(!message.isEmpty() && message == reason) {
      return message;
    }
  }
  if(reason.startsWith(QLatin1String("Invalid sync file: profiles/")) ||
     reason.startsWith(QLatin1String("The profile ID does not match "))) {
    return QStringLiteral("Invalid profile in the sync repository. Check the profile files before retrying.");
  }
  return QStringLiteral("Git sync failed. Check repository access and review Tabless → Settings → Git sync.");
}

Response syncResult(const AppController& controller, const QVariantMap& status, bool json, bool attachmentReview) {
  const int conflicts = status.value(QStringLiteral("conflictCount")).toInt();
  const int filesSkipped = status.value(QStringLiteral("filesSkipped")).toInt();
  QString error;
  if(conflicts > 0) {
    error = QStringLiteral("%1 unresolved conflicts. Choose versions in Tabless → Settings → Git sync.").arg(conflicts);
  } else if(!status.value(QStringLiteral("taskCollision")).toMap().isEmpty()) {
    error = QStringLiteral("Two tasks share an ID. Review their profiles and change the local ID in Tabless → Settings → Git sync.");
  } else if(const auto reason = status.value(QStringLiteral("lastError")).toString(); !reason.isEmpty()) {
    error = syncFailure(controller, reason);
  } else if(filesSkipped > 0) {
    error = (attachmentReview ? QStringLiteral("Records synced. Skipped %1 attachment files pending approval in Settings → Git sync.")
                              : QStringLiteral("Records synced. Skipped %1 attachment files because file sync is off."))
                .arg(filesSkipped);
  }
  Response r;
  if(!error.isEmpty()) {
    r = failure(kExitData, error);
  }
  if(json) {
    // Don't print the configured remote, file paths or either side of a conflict.
    QJsonObject result{{QStringLiteral("ok"), error.isEmpty()},
                       {QStringLiteral("conflicts"), conflicts},
                       {QStringLiteral("filesSkipped"), filesSkipped},
                       {QStringLiteral("attachmentReviewRequired"), attachmentReview},
                       {QStringLiteral("lastSyncedAt"), status.value(QStringLiteral("lastSyncedAt")).toString()}};
    if(!error.isEmpty()) {
      result.insert(QStringLiteral("error"), error);
    }
    r.out = QString::fromUtf8(QJsonDocument(result).toJson(QJsonDocument::Indented));
  } else if(error.isEmpty()) {
    r.out = attachmentReview ? QStringLiteral("Records synced. File transfers still need approval in Settings → Git sync.\n")
                             : QStringLiteral("Synced\n");
  }
  return r;
}

}  // namespace

void executeSeen(AppController& controller, const Request& request, std::function<void(Response)> reply) {
  QString owner;
  if(const auto error = seenError(controller, request, owner)) {
    reply(*error);
    return;
  }
  const auto token = controller.requestErrorMemory(
      request.text, {}, (request.incidentPage - 1) * kIncidentPageSize, kIncidentPageSize, true, false, owner);
  if(token.isEmpty()) {
    reply(failure(kExitUsage, QStringLiteral("provide an error message to look up")));
    return;
  }
  const auto connection = std::make_shared<QMetaObject::Connection>();
  *connection = QObject::connect(&controller,
                                 &AppController::errorMemoryReady,
                                 &controller,
                                 [connection, token, requested = request.incidentPage, json = request.json, reply = std::move(reply)](
                                     const QString& id, const QVariantMap& page) {
                                   if(id != token) {
                                     return;
                                   }
                                   QObject::disconnect(*connection);
                                   if(page.value("cancelled").toBool()) {
                                     reply(failure(kExitData, QStringLiteral("search interrupted by a profile or settings change")));
                                   } else {
                                     reply(renderSeen(page, requested, json));
                                   }
                                 });
}

void executeTerminalCapture(AppController& controller, const Request& request, const QDateTime& now, std::function<void(Response)> reply) {
  if(request.verb != Verb::Note || !request.stdinLog || request.queryNoteTarget) {
    reply(failure(kExitUsage, QStringLiteral("expected a terminal log request")));
    return;
  }
  const auto before = snapshotOf(controller);
  const int pi = findProfile(before, request.profile);
  if(pi < 0 || !sameCaptureOwner(request, before.profiles.at(pi))) {
    reply(failure(kExitNotFound, QStringLiteral("the original capture profile no longer exists")));
    return;
  }
  Request capture = request;
  capture.stdinOwner = before.profiles.at(pi).id;
  capture.stdinOwnerCreated = before.profiles.at(pi).createdUtc;
  controller.queueTerminalCapture(
      request.value, request.stdinAttachment, [&controller, capture, now, reply = std::move(reply)](const QVariantMap& file) {
        // A long attachment can finish after a switch, deletion or a new
        // profile reusing the old name. Recheck the address before writing.
        const auto after = snapshotOf(controller);
        const int row = findProfile(after, capture.stdinOwner);
        if(row < 0 || !sameCaptureOwner(capture, after.profiles.at(row))) {
          reply(failure(kExitNotFound, QStringLiteral("the original capture profile no longer exists")));
          return;
        }
        reply(terminalLog(controller, capture, capture.stdinOwner, now, file));
      });
}

void executeSync(AppController& controller, const Request& request, std::function<void(Response)> reply) {
  const bool json = request.json;
  const auto started = controller.startPersonalGitSync(false, request.verb == Verb::Sync && request.value == QLatin1String("all-profiles"));
  const bool attachmentReview = started.value(QStringLiteral("attachmentReviewRequired")).toBool();
  if(!started.value(QStringLiteral("queued")).toBool()) {
    reply(syncResult(controller, {{QStringLiteral("lastError"), started.value(QStringLiteral("error"))}}, json, attachmentReview));
    return;
  }
  const auto connection = std::make_shared<QMetaObject::Connection>();
  *connection = QObject::connect(&controller,
                                 &AppController::gitSyncChanged,
                                 &controller,
                                 [&controller, connection, json, attachmentReview, reply = std::move(reply)] {
                                   const auto status = controller.gitSyncStatus();
                                   if(!status.value(QStringLiteral("syncing")).toBool()) {
                                     QObject::disconnect(*connection);
                                     reply(syncResult(controller, status, json, attachmentReview));
                                   }
                                 });
}

Response execute(AppController& controller, const Request& request, const QDateTime& now) {
  if(!request.profile.isEmpty()) {
    const auto snapshot = snapshotOf(controller);
    const int pi = findProfile(snapshot, request.profile);
    if(pi < 0) {
      return failure(kExitNotFound, QStringLiteral("unknown or ambiguous profile. Specify --profile <id>"));
    }
    if(request.verb == Verb::Focus && snapshot.profiles.at(pi).id != snapshot.activeProfileId) {
      return failure(kExitNotFound, QStringLiteral("switch Tabless to the requested profile before controlling focus"));
    }
    if(request.verb == Verb::Sync || request.verb == Verb::Next || request.verb == Verb::Waits) {
      return failure(kExitUsage, QStringLiteral("this command does not accept a profile"));
    }
  }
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
    case Verb::Sync: {
      if(!AppController::isHeadless()) {
        return failure(kExitData, QStringLiteral("Use the asynchronous sync handler in the window."));
      }
      // Only a headless CLI process owns this loop. It must keep its data
      // directory lock until the worker AND any pending saves have completed.
      QEventLoop loop;
      std::optional<Response> result;
      executeSync(controller, request, [&](Response response) {
        result = std::move(response);
        loop.quit();
      });
      if(!result) {
        loop.exec();
      }
      return result.value_or(failure(kExitData, QStringLiteral("Sync interrupted")));
    }
    case Verb::Now:
    case Verb::Status:
    case Verb::List:
    case Verb::Today:
      return answer(snapshotOf(controller), request, now);
    case Verb::Standup: {
      auto s = snapshotOf(controller);
      s.events = controller.events()->items();
      s.workDays = controller.appSettings().value(QStringLiteral("calendar")).toMap().value(QStringLiteral("workDays")).toList();
      return answer(s, request, now);
    }
    case Verb::Help:
    case Verb::Version:
      break;
  }
  Response r;
  r.out = helpText();
  return r;
}

Response applyHeadless(const Request& request, const QDateTime& now) {
  if(request.verb == Verb::Focus && request.value != QLatin1String("status")) {
    return failure(kExitData, QStringLiteral("open Tabless before starting or stopping a focus session"));
  }
  if(const QString unusable = unusableState(); !unusable.isEmpty()) {
    return failure(kExitData, QStringLiteral("nothing changed: ") + unusable);
  }
  Response r;
  AppController controller;
  if(controller.storageState() != QLatin1String("ok")) {
    r.exitCode = kExitData;
    r.err = QStringLiteral("tabless: nothing changed. Open Tabless to check for storage or recovery errors.\n");
    return r;
  }
  r = execute(controller, request, now);
  if(r.exitCode != kExitOk) {
    return r;
  }
  controller.flushSave();
  if(controller.storageState() != QLatin1String("ok")) {
    r.exitCode = kExitData;
    r.out.clear();
    r.err += QStringLiteral("tabless: the change was not saved. Check free disk space and data folder permissions.\n");
  }
  return r;
}

}  // namespace heap::cli
