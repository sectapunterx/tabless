#include "StateSerializer.h"
#include "ViewNames.h"

#include "board/ColumnCategory.h"
#include "cli/CliCore.h"
#include "git/BranchTaskMatcher.h"
#include "git/BranchTaskResolve.h"
#include "local/DisplayDates.h"
#include "local/Effective.h"
#include "platform/Brand.h"
#include "platform/Paths.h"
#include "safety/StandupInputs.h"
#include "text/LocaleFormat.h"

#include <QCommandLineOption>
#include <QCommandLineParser>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocale>
#include <QRegularExpression>
#include <QVariantMap>

#include <algorithm>
#include <cmath>
#include <limits>

namespace heap::cli {

namespace {

std::optional<Verb> verbFromName(const QString& name) {
  for(const VerbName& n : kVerbNames) {
    if(name == QLatin1String(n.name)) {
      return n.verb;
    }
  }
  return std::nullopt;
}

ParsedArgs fail(const QString& error) {
  ParsedArgs p;
  p.error = error;
  return p;
}

}  // namespace

QString verbName(Verb v) {
  for(const VerbName& n : kVerbNames) {
    if(n.verb == v) {
      return QString::fromLatin1(n.name);
    }
  }
  return QStringLiteral("help");
}

QString helpText() {
  return QStringLiteral(
             "Tabless - a developer's workday in one window: tickets, planning and notes.\n"
             "\n"
             "Usage:\n"
             "  tabless [--view <name>] [--data-dir <dir>] open the window (or bring it forward)\n"
             "  tabless --capture [--data-dir <dir>]       open quick capture without raising the main window\n"
             "  tabless --minimized                        start in the tray or minimized\n"
             "  tabless <command> [options]                answer on the command line\n"
             "\n"
             "Commands:\n"
             "  add \"<text>\" [--profile <p>] [--json]   capture a task, read like quick capture:\n"
             "                                          dates (\"tomorrow 14:00\"), p1 / !!, #label,\n"
             "                                          \"// description\", a tracker key as the id,\n"
             "                                          +Profile to add it to that profile\n"
             "  now [--json] [--format \"<fmt>\"]         the current task: the one with a running\n"
             "                                          timer, else the one the git branch of the\n"
             "                                          current directory names; prints nothing\n"
             "                                          when there is none. Format fields: {id}\n"
             "                                          {key} {title} {status} {priority} {profile}\n"
             "                                          {source} {elapsed}, or \"bar\" preset\n"
             "  status [--json] [--format \"<fmt>\"]      compact status bar line (same as now --format bar)\n"
             "  list [--profile <p>] [--status <s>] [--json]\n"
             "                                          tasks in board order (archived left out)\n"
             "  today [--profile <p>] [--json]          overdue first, then today\n"
             "  standup [--profile <p>] [--json]        previous workday, today and blockers\n"
             "  done <ID>                               complete in Tabless. Tracker updates depend\n"
             "                                          on the permissions for that connection.\n"
             "  open <ID>                               show the task in the window\n"
             "  sched <ID> <when>                       plan work, e.g. \"tomorrow 14:00\", fri,\n"
             "                                          2026-10-12 or 2026-10-12T16:30:00Z\n"
             "  due <ID> <date>                         set a deadline in Tabless using the same\n"
             "                                          formats. The tracker keeps its own date.\n"
             "                                          Use none to clear either date.\n"
             "  est <ID> <time>                         estimate: 2h, 90m, 1h30m; \"none\" clears\n"
             "  someday <ID> [off]                      park it as someday (or take it back)\n"
             "  waits [--json]                          items waiting on you (PRs, threads, tickets)\n"
             "  next [--json]                           next or ongoing meeting today\n"
             "  timer [start <ID>|stop|status] [--profile <p>] [--json]\n"
             "                                          control or inspect the running timer\n"
             "  focus [start [<ID>]|stop|status] [--json]\n"
             "                                          control or inspect immersion focus mode\n"
             "  note \"<text>\" [--new] [--profile <p>] [--json]\n"
             "                                          add to the last quick note within one hour\n"
             "                                          use --new to start a separate note\n"
             "  note --stdin [--title <name>] [--profile <p>] [--json]\n"
             "                                          save stdin as a highlighted log note at EOF\n"
             "  log \"<message>\" [--profile <p>] [--json]\n"
             "                                          append a timestamped debug log line to the active task\n"
             "  seen \"<error>\" [--page N] [--profile <p>] [--json]\n"
             "                                          search past notes, docs and tasks for a similar error\n"
             "  sync [--all-profiles] [--json]          sync all profiles, notes, Docs, drafts and calendar to Git\n"
             "                                          --all-profiles approves records for this run only\n"
             "                                          attachment bytes require prior approval in Settings\n"
             "  help                                    this text\n"
             "\n"
             "<ID> accepts a task ID, full key (org/project#42), tracker URL, or . for the current branch.\n"
             "Ambiguous? Use --profile <id> and id:<local-id>. Focus needs an open Tabless window.\n"
             "\n"
             "Options:\n"
             "  --data-dir <dir>   use the profile kept in <dir> (also HEAP_DATA_DIR)\n"
             "  --profile <p>      a profile name or id instead of the active one\n"
             "  --json             machine-readable output\n"
             "  --view <name>      open <name> instead of the last used view: %1\n"
             "  --smoke            load the UI against a throwaway profile and exit (0 = healthy)\n"
             "  -h, --help         this text\n"
             "  -v, --version      the version\n"
             "\n"
             "With Tabless open on the same data directory, commands go to the window, so\n"
             "a change shows up there at once and can be undone there.\n"
             "\n"
             "Exit codes: 0 ok, 1 usage, 2 not found, 3 data error.\n")
      .arg(heap::views::all().join(QStringLiteral(", ")));
}

ParsedArgs parseArgs(const QStringList& args) {
  QCommandLineParser parser;
  parser.setOptionsAfterPositionalArgumentsMode(QCommandLineParser::ParseAsOptions);
  const QCommandLineOption help({QStringLiteral("h"), QStringLiteral("help"), QStringLiteral("?")}, QString());
  const QCommandLineOption version({QStringLiteral("v"), QStringLiteral("version")}, QString());
  const QCommandLineOption dataDir(QStringLiteral("data-dir"), QString(), QStringLiteral("dir"));
  const QCommandLineOption profile(QStringLiteral("profile"), QString(), QStringLiteral("profile"));
  const QCommandLineOption status(QStringLiteral("status"), QString(), QStringLiteral("status"));
  const QCommandLineOption format(QStringLiteral("format"), QString(), QStringLiteral("format"));
  const QCommandLineOption json(QStringLiteral("json"), QString());
  const QCommandLineOption allProfiles(QStringLiteral("all-profiles"), QString());
  const QCommandLineOption fromPipe(QStringLiteral("stdin"), QString());
  const QCommandLineOption newNote(QStringLiteral("new"), QString());
  const QCommandLineOption title(QStringLiteral("title"), QString(), QStringLiteral("name"));
  const QCommandLineOption page(QStringLiteral("page"), QString(), QStringLiteral("number"));
  // Window switches may accompany help/version. Never let a flag intended
  // to summon the UI silently turn into a command that changes data.
  const QCommandLineOption view(QStringLiteral("view"), QString(), QStringLiteral("name"));
  const QCommandLineOption smoke(QStringLiteral("smoke"), QString());
  const QCommandLineOption perfLog(QStringLiteral("perf-log"), QString());
  const QCommandLineOption capture(QStringLiteral("capture"), QString());
  const QCommandLineOption minimized(QStringLiteral("minimized"), QString());
  parser.addOptions({help,
                     version,
                     dataDir,
                     profile,
                     status,
                     format,
                     json,
                     allProfiles,
                     fromPipe,
                     newNote,
                     title,
                     page,
                     perfLog,
                     capture,
                     minimized,
                     view,
                     smoke});

  QStringList withProgram = args;
  withProgram.prepend(QLatin1String(heap::brand::kName));
  if(!parser.parse(withProgram)) {
    // Qt's parser text can contain entire arguments. Only print known command and option names.
    return fail(parser.unknownOptionNames().isEmpty() ? QStringLiteral("invalid option or missing option value")
                                                      : QStringLiteral("unknown option"));
  }

  ParsedArgs out;
  out.dataDirSet = parser.isSet(dataDir);
  out.dataDir = parser.value(dataDir);
  if(parser.values(dataDir).size() > 1) {
    return fail(QStringLiteral("supply only one --data-dir"));
  }
  // `--data-dir ""` (an unset shell variable) must never mean "the real
  // profile" — keeping a run away from it is what the flag is for (PLAT-22).
  if(out.dataDirSet && out.dataDir.trimmed().isEmpty()) {
    return fail(QStringLiteral("--data-dir needs a directory"));
  }

  QStringList positional = parser.positionalArguments();
  Request& r = out.request;
  if(positional.isEmpty()) {
    if(parser.isSet(version)) {
      r.verb = Verb::Version;
    } else if(parser.isSet(help)) {
      r.verb = Verb::Help;
    } else {
      return fail(QStringLiteral("no command given"));
    }
    out.ok = true;
    return out;
  }

  const std::optional<Verb> verb = verbFromName(positional.takeFirst());
  if(!verb) {
    return fail(QStringLiteral("unknown command"));
  }
  const QString name = verbName(*verb);
  r.verb = parser.isSet(help) ? Verb::Help : *verb;
  // `tabless version` answers like --version.
  if(r.verb == Verb::Help || r.verb == Verb::Version) {
    out.ok = true;
    return out;
  }

  r.json = parser.isSet(json);
  r.profile = parser.value(profile).trimmed();
  if(parser.isSet(profile) && (r.profile.isEmpty() || parser.values(profile).size() != 1)) {
    return fail(QStringLiteral("supply exactly one non-empty --profile"));
  }
  r.status = parser.value(status).trimmed();
  r.format = parser.value(format);

  // Options a command does not use are refused rather than ignored: a typo'd
  // `heap list --stauts done` silently listing everything looks like it worked.
  const auto refuse = [&](const QCommandLineOption& o) -> bool {
    return parser.isSet(o);
  };
  const auto notFor = [&](const QString& option) {
    return fail(QStringLiteral("--%1 is not an option of '%2'").arg(option, name));
  };
  if(refuse(version)) {
    return notFor(QStringLiteral("version"));
  }
  for(const auto* option : {&view, &capture, &minimized, &smoke, &perfLog}) {
    if(refuse(*option)) {
      return notFor(option->names().front());
    }
  }
  if(parser.isSet(allProfiles)) {
    if(r.verb != Verb::Sync) {
      return notFor(QStringLiteral("all-profiles"));
    }
    r.value = QStringLiteral("all-profiles");
  }
  if(parser.isSet(fromPipe) && r.verb != Verb::Note) {
    return notFor(QStringLiteral("stdin"));
  }
  if(parser.isSet(newNote)) {
    if(r.verb != Verb::Note) {
      return notFor(QStringLiteral("new"));
    }
    if(parser.isSet(fromPipe)) {
      return fail(QStringLiteral("note --stdin always creates a separate note. Omit --new."));
    }
    r.newNote = true;
  }
  if(parser.isSet(title) && !parser.isSet(fromPipe)) {
    return fail(QStringLiteral("--title requires note --stdin"));
  }
  if(parser.values(title).size() > 1) {
    return fail(QStringLiteral("supply only one --title"));
  }
  if(parser.isSet(page)) {
    if(r.verb != Verb::Seen) {
      return notFor(QStringLiteral("page"));
    }
    r.incidentPage = parser.value(page).toInt();
    if(parser.values(page).size() != 1 || r.incidentPage <= 0 || r.incidentPage > std::numeric_limits<int>::max() / kIncidentPageSize) {
      return fail(QStringLiteral("--page needs one positive page number"));
    }
  }

  switch(r.verb) {
    case Verb::Add:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      r.text = positional.join(QChar(' ')).trimmed();
      if(r.text.isEmpty()) {
        return fail(QStringLiteral("add needs the text of the task, e.g. tabless add \"fix login tomorrow p1\""));
      }
      break;
    case Verb::Now:
    case Verb::Status:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(!positional.isEmpty()) {
        return fail(QStringLiteral("unexpected argument for %1").arg(name));
      }
      if(r.verb == Verb::Status && r.format.isEmpty()) {
        r.format = QStringLiteral("bar");
      }
      break;
    case Verb::List:
    case Verb::Today:
    case Verb::Standup:
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(r.verb != Verb::List && refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(!positional.isEmpty()) {
        return fail(QStringLiteral("unexpected argument for %1").arg(name));
      }
      break;
    case Verb::Done:
    case Verb::Open:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.size() != 1 || positional.constFirst().trimmed().isEmpty()) {
        return fail(positional.size() <= 1 ? QStringLiteral("%1 needs a task id, e.g. tabless %1 APP-12").arg(name)
                                           : QStringLiteral("unexpected argument. Use tabless %1 <ID>").arg(name));
      }
      r.taskId = positional.constFirst().trimmed();
      break;
    case Verb::Sched:
    case Verb::Due:
    case Verb::Est:
    case Verb::Someday: {
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      const char* example = r.verb == Verb::Sched ? "sched APP-12 tomorrow 14:00"
                            : r.verb == Verb::Due ? "due APP-12 fri"
                            : r.verb == Verb::Est ? "est APP-12 2h"
                                                  : "someday APP-12";
      if(positional.isEmpty() || positional.constFirst().trimmed().isEmpty()) {
        return fail(QStringLiteral("%1 needs a task id, e.g. tabless %2").arg(name, QLatin1String(example)));
      }
      r.taskId = positional.takeFirst().trimmed();
      r.value = positional.join(QChar(' ')).trimmed();
      if(r.verb == Verb::Someday) {
        if(!r.value.isEmpty() && r.value.compare(QLatin1String("off"), Qt::CaseInsensitive) != 0) {
          return fail(QStringLiteral("unexpected argument. Use tabless someday <ID> [off]"));
        }
        r.value = r.value.toLower();
      } else if(r.value.isEmpty()) {
        return fail(QStringLiteral("%1 needs a value after the id, e.g. tabless %2").arg(name, QLatin1String(example)));
      } else if(r.verb == Verb::Est && parseEstimate(r.value) < 0) {
        return fail(QStringLiteral("value is not an estimate. Use 2h, 90m, 1h30m or none"));
      }
      break;
    }
    case Verb::Waits:
    case Verb::Next:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
      }
      if(!positional.isEmpty()) {
        return fail(QStringLiteral("unexpected argument for %1").arg(name));
      }
      break;
    case Verb::Timer: {
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.isEmpty()) {
        r.value = QStringLiteral("status");
      } else {
        const QString sub = positional.takeFirst().trimmed().toLower();
        if(sub == QLatin1String("status") || sub == QLatin1String("stop")) {
          if(!positional.isEmpty()) {
            return fail(QStringLiteral("unexpected argument for %1").arg(name));
          }
          r.value = sub;
        } else if(sub == QLatin1String("start")) {
          if(positional.size() != 1 || positional.constFirst().trimmed().isEmpty()) {
            return fail(QStringLiteral("timer start needs a task id, e.g. tabless timer start APP-12"));
          }
          r.value = sub;
          r.taskId = positional.constFirst().trimmed();
        } else {
          return fail(QStringLiteral("timer expects 'start <ID>', 'stop' or 'status'"));
        }
      }
      break;
    }
    case Verb::Focus: {
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.isEmpty()) {
        r.value = QStringLiteral("status");
      } else {
        const QString sub = positional.takeFirst().trimmed().toLower();
        if(sub == QLatin1String("status") || sub == QLatin1String("stop")) {
          if(!positional.isEmpty()) {
            return fail(QStringLiteral("unexpected argument for %1").arg(name));
          }
          r.value = sub;
        } else if(sub == QLatin1String("start")) {
          if(positional.size() > 1) {
            return fail(QStringLiteral("unexpected argument. Use tabless focus start [<ID>]"));
          }
          r.value = sub;
          if(positional.size() == 1) {
            r.taskId = positional.constFirst().trimmed();
            if(r.taskId.isEmpty()) {
              return fail(QStringLiteral("supply a task id or omit it to start focus without a task"));
            }
          }
        } else {
          return fail(QStringLiteral("focus expects 'start [<ID>]', 'stop' or 'status'"));
        }
      }
      break;
    }
    case Verb::Note:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(parser.isSet(fromPipe)) {
        if(!positional.isEmpty()) {
          return fail(QStringLiteral("note --stdin reads its text from the pipe; use --title for a name"));
        }
        r.stdinLog = true;
        r.text = parser.value(title).simplified();
        if(parser.isSet(title) &&
           (r.text.isEmpty() || r.text.size() > 160 || r.text.contains(QRegularExpression(QStringLiteral("[\\x00-\\x1f\\x7f]"))))) {
          return fail(QStringLiteral("--title needs a name of 1 to 160 printable characters"));
        }
        break;
      }
      r.text = positional.join(QChar(' ')).trimmed();
      if(r.text.isEmpty()) {
        return fail(QStringLiteral("note needs text, e.g. tabless note \"check staging logs\""));
      }
      break;
    case Verb::Log:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      r.text = positional.join(QChar(' ')).trimmed();
      if(r.text.isEmpty()) {
        return fail(QStringLiteral("log needs a message, e.g. tabless log \"checked redis cache\""));
      }
      break;
    case Verb::Seen:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      r.text = positional.join(QChar(' ')).trimmed();
      if(r.text.isEmpty()) {
        return fail(QStringLiteral("seen needs an error string, e.g. tabless seen \"TypeError: undefined\""));
      }
      break;
    case Verb::Sync:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
      }
      if(!positional.isEmpty()) {
        return fail(QStringLiteral("unexpected argument for %1").arg(name));
      }
      break;
    case Verb::Help:
    case Verb::Version:
      break;
  }
  out.ok = true;
  return out;
}

// ── Wire format ────────────────────────────────────────────────────────────

QByteArray encodeRequest(const Request& r) {
  QJsonObject o;
  o.insert(QStringLiteral("heap"), 1);
  // Older windows must reject a capture instead of appending the title alone.
  QString wireVerb;
  if(r.queryNoteTarget) {
    wireVerb = QStringLiteral("note-target");
  } else if(r.stdinLog) {
    wireVerb = QStringLiteral("note-stdin");
  } else if(r.verb == Verb::Note && r.newNote) {
    // An older window must decline this request instead of appending to an unrelated note.
    wireVerb = QStringLiteral("note-new");
  } else if(r.verb == Verb::Seen && r.incidentPage > 1) {
    wireVerb = QStringLiteral("seen-page");
    o.insert(QStringLiteral("page"), r.incidentPage);
  } else {
    wireVerb = verbName(r.verb);
  }
  o.insert(QStringLiteral("verb"), wireVerb);
  const auto put = [&o](const char* key, const QString& value) {
    if(!value.isEmpty()) {
      o.insert(QLatin1String(key), value);
    }
  };
  put("text", r.text);
  put("id", r.taskId);
  put("value", r.value);
  put("profile", r.profile);
  put("status", r.status);
  put("format", r.format);
  put("branch", r.branch);
  put("worktree", r.worktree);
  put("stdinOwner", r.stdinOwner);
  put("stdinOwnerCreated", r.stdinOwnerCreated);
  put("stdinAttachment", r.stdinAttachment);
  if(r.json) {
    o.insert(QStringLiteral("json"), true);
  }
  // Compact JSON escapes control characters, so the request is one line.
  return QJsonDocument(o).toJson(QJsonDocument::Compact);
}

std::optional<Request> decodeRequest(const QByteArray& line) {
  const QJsonDocument doc = QJsonDocument::fromJson(line.trimmed());
  if(!doc.isObject()) {
    return std::nullopt;
  }
  const QJsonObject o = doc.object();
  if(o.value(QStringLiteral("heap")).toInt() != 1) {
    return std::nullopt;
  }
  const QString wireVerb = o.value(QStringLiteral("verb")).toString();
  const bool stdinLog = wireVerb == QLatin1String("note-stdin");
  const bool newNote = wireVerb == QLatin1String("note-new");
  const bool queryNoteTarget = wireVerb == QLatin1String("note-target");
  const bool paged = wireVerb == QLatin1String("seen-page");
  std::optional<Verb> verb;
  if(stdinLog || queryNoteTarget || newNote) {
    verb = Verb::Note;
  } else {
    verb = paged ? Verb::Seen : verbFromName(wireVerb);
  }
  if(!verb) {
    return std::nullopt;
  }
  Request r;
  r.verb = *verb;
  if(paged) {
    r.incidentPage = o.value(QStringLiteral("page")).toInt();
    if(r.incidentPage < 2 || r.incidentPage > std::numeric_limits<int>::max() / kIncidentPageSize) {
      return std::nullopt;
    }
  }
  r.stdinLog = stdinLog;
  r.newNote = newNote;
  r.queryNoteTarget = queryNoteTarget;
  r.stdinOwner = o.value(QStringLiteral("stdinOwner")).toString();
  r.stdinOwnerCreated = o.value(QStringLiteral("stdinOwnerCreated")).toString();
  r.stdinAttachment = o.value(QStringLiteral("stdinAttachment")).toString();
  r.text = o.value(QStringLiteral("text")).toString();
  r.taskId = o.value(QStringLiteral("id")).toString();
  r.value = o.value(QStringLiteral("value")).toString();
  r.profile = o.value(QStringLiteral("profile")).toString();
  r.status = o.value(QStringLiteral("status")).toString();
  r.format = o.value(QStringLiteral("format")).toString();
  r.branch = o.value(QStringLiteral("branch")).toString();
  r.worktree = o.value(QStringLiteral("worktree")).toString();
  r.json = o.value(QStringLiteral("json")).toBool();
  return r;
}

QByteArray encodeResponse(const Response& r) {
  QJsonObject o;
  o.insert(QStringLiteral("exit"), r.exitCode);
  o.insert(QStringLiteral("out"), r.out);
  o.insert(QStringLiteral("err"), r.err);
  if(!r.stdinOwnerCreated.isEmpty()) {
    o.insert(QStringLiteral("stdinOwnerCreated"), r.stdinOwnerCreated);
  }
  return QJsonDocument(o).toJson(QJsonDocument::Compact);
}

std::optional<Response> decodeResponse(const QByteArray& line) {
  const QJsonDocument doc = QJsonDocument::fromJson(line.trimmed());
  if(!doc.isObject() || !doc.object().value(QStringLiteral("exit")).isDouble()) {
    return std::nullopt;
  }
  const QJsonObject o = doc.object();
  Response r;
  r.exitCode = o.value(QStringLiteral("exit")).toInt();
  r.out = o.value(QStringLiteral("out")).toString();
  r.err = o.value(QStringLiteral("err")).toString();
  r.stdinOwnerCreated = o.value(QStringLiteral("stdinOwnerCreated")).toString();
  return r;
}

// ── Snapshot ───────────────────────────────────────────────────────────────

Snapshot snapshotFromProfiles(const QVector<Profile>& profiles,
                              const QString& activeProfileId,
                              const QString& idPrefix,
                              const QString& language) {
  Snapshot s;
  s.activeProfileId = activeProfileId;
  s.idPrefix = idPrefix;
  s.language = language == QLatin1String("ru") ? language : QStringLiteral("en");
  s.profiles.reserve(profiles.size());
  for(const Profile& p : profiles) {
    s.profiles.append({p.id, p.name, p.tasks, p.statuses, p.statusLog, p.createdAt.toUTC().toString(Qt::ISODateWithMs)});
  }
  return s;
}

std::optional<Snapshot> snapshotFromState(QJsonObject root, QString* error) {
  const int schema = root.value(QStringLiteral("schemaVersion")).toInt(1);
  if(schema < 2 || !root.value(QStringLiteral("profiles")).isArray()) {
    if(error != nullptr) {
      *error = QStringLiteral("state.json has no profiles (an old format): open Tabless once to upgrade it");
    }
    return std::nullopt;
  }
  if(schema < heap::state::kSchemaVersion) {
    heap::state::migrateState(root, schema);  // in memory only
  }
  Snapshot s;
  const QJsonArray profiles = root.value(QStringLiteral("profiles")).toArray();
  for(const QJsonValueConstRef v : profiles) {
    if(!v.isObject()) {
      continue;
    }
    const Profile p = heap::state::profileFromJson(v.toObject());
    s.profiles.append({p.id, p.name, p.tasks, p.statuses, p.statusLog, p.createdAt.toUTC().toString(Qt::ISODateWithMs)});
  }
  s.activeProfileId = root.value(QStringLiteral("activeProfileId")).toString();
  const bool activeExists = std::any_of(s.profiles.cbegin(), s.profiles.cend(), [&s](const ProfileData& p) {
    return p.id == s.activeProfileId;
  });
  if(!activeExists && !s.profiles.isEmpty()) {
    s.activeProfileId = s.profiles.constFirst().id;
  }
  s.savedEvents = root.value(QStringLiteral("events")).toArray();
  s.workDays = root.value(QStringLiteral("settings"))
                   .toObject()
                   .value(QStringLiteral("app"))
                   .toObject()
                   .value(QStringLiteral("calendar"))
                   .toObject()
                   .value(QStringLiteral("workDays"))
                   .toArray()
                   .toVariantList();
  s.linkBranches = root.value(QStringLiteral("settings"))
                       .toObject()
                       .value(QStringLiteral("app"))
                       .toObject()
                       .value(QStringLiteral("git"))
                       .toObject()
                       .value(QStringLiteral("linkBranches"))
                       .toBool(true);
  const QString prefix = root.value(QStringLiteral("settings"))
                             .toObject()
                             .value(QStringLiteral("app"))
                             .toObject()
                             .value(QStringLiteral("tasks"))
                             .toObject()
                             .value(QStringLiteral("idPrefix"))
                             .toString(QStringLiteral("TASK"));
  s.idPrefix = prefix.trimmed().toUpper();
  const QString language = root.value(QStringLiteral("settings")).toObject().value(QStringLiteral("language")).toString();
  s.language = language == QLatin1String("ru") ? language : QStringLiteral("en");
  return s;
}

// ── Questions ──────────────────────────────────────────────────────────────

int findProfile(const Snapshot& s, const QString& wanted) {
  const QString key = wanted.trimmed();
  if(key.isEmpty()) {
    for(qsizetype i = 0; i < s.profiles.size(); ++i) {
      if(s.profiles.at(i).id == s.activeProfileId) {
        return static_cast<int>(i);
      }
    }
    return s.profiles.isEmpty() ? -1 : 0;
  }
  for(qsizetype i = 0; i < s.profiles.size(); ++i) {
    if(s.profiles.at(i).id == key) {
      return static_cast<int>(i);
    }
  }
  int found = -1;
  for(qsizetype i = 0; i < s.profiles.size(); ++i) {
    const ProfileData& p = s.profiles.at(i);
    if(p.name.trimmed().compare(key, Qt::CaseInsensitive) == 0 || p.id.compare(key, Qt::CaseInsensitive) == 0) {
      if(found >= 0) {
        return -1;
      }
      found = static_cast<int>(i);
    }
  }
  return found;
}

TaskRef findTask(const Snapshot& s, const QString& query, int /*preferred*/, int onlyProfile, QString* error) {
  const QString key = query.trimmed();
  const bool byId = key.startsWith(QStringLiteral("id:"));
  const QString local = byId ? key.mid(3) : QString();
  TaskRef result;
  int matches = 0;
  for(int pi = 0; pi < s.profiles.size(); ++pi) {
    if(onlyProfile >= 0 && onlyProfile != pi) {
      continue;
    }
    const auto& p = s.profiles.at(pi);
    for(int ti = 0; ti < p.tasks.size(); ++ti) {
      const auto& t = p.tasks.at(ti);
      if(byId ? local != t.id : !matchesTaskAddress(t, key)) {
        continue;
      }
      ++matches;
      result = {pi, ti};
    }
  }
  if(matches == 1) {
    return result;
  }
  if(error != nullptr) {
    *error = matches == 0 ? QStringLiteral("no matching task. Check the ID with tabless list --json")
                          : QStringLiteral(
                                "ambiguous task (%1 matches). Run tabless list --profile <id> --json, "
                                "then use --profile <id> id:<local-id>")
                                .arg(matches);
  }
  return {};
}

NowResult resolveNow(const Snapshot& s, const QString& branch, const QString& profile, const QString& worktree) {
  const int active = findProfile(s, profile);
  if(!profile.isEmpty() && active < 0) {
    return {};
  }
  QVector<int> order;
  if(active >= 0) {
    order << active;
  }
  for(int i = 0; i < s.profiles.size(); ++i) {
    if(profile.isEmpty() && i != active) {
      order << i;
    }
  }
  // 1. A running timer says it outright.
  for(const int pi : order) {
    const QVector<Task>& tasks = s.profiles.at(pi).tasks;
    int best = -1;
    for(qsizetype ti = 0; ti < tasks.size(); ++ti) {
      const Task& t = tasks.at(ti);
      if(t.archived || !t.timerStartedAt.isValid()) {
        continue;
      }
      if(best < 0 || t.timerStartedAt > tasks.at(best).timerStartedAt) {
        best = static_cast<int>(ti);
      }
    }
    if(best >= 0) {
      return {{pi, best}, QStringLiteral("timer")};
    }
  }
  // 2. The branch checked out where the command runs, as the git banner reads it.
  if(active >= 0 && !branch.isEmpty() && s.linkBranches) {
    const ProfileData& p = s.profiles.at(active);
    const QString id = heap::git::taskIdForWorktree(heap::paths::dataDir(), p.id, worktree, branch, s.idPrefix, p.tasks);
    for(qsizetype ti = 0; ti < p.tasks.size() && !id.isEmpty(); ++ti) {
      if(p.tasks.at(ti).id == id && !p.tasks.at(ti).archived) {
        return {{active, static_cast<int>(ti)}, QStringLiteral("branch")};
      }
    }
  }
  return {};
}

TaskRef resolveTaskArg(
    const Snapshot& s, const QString& arg, const QString& branch, QString* error, const QString& profile, const QString& worktree) {
  const auto why = [error](const QString& text) {
    if(error != nullptr) {
      *error = text;
    }
  };
  const int active = findProfile(s, profile);
  if(!profile.isEmpty() && active < 0) {
    why(QStringLiteral("unknown or ambiguous profile. Specify --profile <id>"));
    return {};
  }
  if(arg.trimmed() != QLatin1String(".")) {
    return findTask(s, arg, active, profile.isEmpty() ? -1 : active, error);
  }
  if(!s.linkBranches) {
    why(QStringLiteral("branch links are disabled; use an explicit task ID"));
    return {};
  }
  if(branch.isEmpty()) {
    why(QStringLiteral("'.' is the task of the current git branch, and this directory is not on one"));
    return {};
  }
  if(active >= 0) {
    const ProfileData& p = s.profiles.at(active);
    const QString id = heap::git::taskIdForWorktree(heap::paths::dataDir(), p.id, worktree, branch, s.idPrefix, p.tasks);
    for(qsizetype ti = 0; ti < p.tasks.size() && !id.isEmpty(); ++ti) {
      if(p.tasks.at(ti).id == id) {
        return {active, static_cast<int>(ti)};
      }
    }
  }
  why(QStringLiteral("the current branch does not identify a unique task. Use --profile <id> id:<local-id>"));
  return {};
}

QString statusName(const QVariantList& statuses, const QString& statusId) {
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("id")).toString() == statusId) {
      const QString name = m.value(QStringLiteral("name")).toString();
      return name.isEmpty() ? statusId : name;
    }
  }
  return statusId;
}

QString findStatus(const QVariantList& statuses, const QString& wanted) {
  const QString key = wanted.trimmed();
  for(const QVariant& v : statuses) {
    const QString id = v.toMap().value(QStringLiteral("id")).toString();
    if(id == key) {
      return id;
    }
  }
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    const QString id = m.value(QStringLiteral("id")).toString();
    if(id.compare(key, Qt::CaseInsensitive) == 0 ||
       m.value(QStringLiteral("name")).toString().trimmed().compare(key, Qt::CaseInsensitive) == 0) {
      return id;
    }
  }
  return {};
}

namespace {

qsizetype columnIndex(const QVariantList& statuses, const QString& statusId) {
  for(qsizetype i = 0; i < statuses.size(); ++i) {
    if(statuses.at(i).toMap().value(QStringLiteral("id")).toString() == statusId) {
      return i;
    }
  }
  return statuses.size();  // an unknown column sorts last
}

void sortBoardOrder(const ProfileData& p, QVector<int>& rows) {
  std::stable_sort(rows.begin(), rows.end(), [&p](int a, int b) {
    const Task& ta = p.tasks.at(a);
    const Task& tb = p.tasks.at(b);
    const qsizetype ca = columnIndex(p.statuses, ta.status);
    const qsizetype cb = columnIndex(p.statuses, tb.status);
    if(ca != cb) {
      return ca < cb;
    }
    return ta.rank < tb.rank;
  });
}

QString isoOrEmpty(const QDateTime& dt, bool hasTime) {
  if(!dt.isValid()) {
    return {};
  }
  return hasTime ? dt.toString(Qt::ISODate) : dt.date().toString(Qt::ISODate);
}

QString humanWhen(const QDateTime& dt, bool hasTime) {
  if(!dt.isValid()) {
    return {};
  }
  return hasTime ? dt.toString(QStringLiteral("yyyy-MM-dd HH:mm")) : dt.date().toString(Qt::ISODate);
}

qint64 trackedSecondsAt(const Task& t, const QDateTime& now) {
  qint64 secs = t.trackedSeconds;
  if(t.timerStartedAt.isValid() && now.isValid()) {
    secs += std::max<qint64>(0, t.timerStartedAt.secsTo(now));
  }
  return secs;
}

QString humanDuration(qint64 secs) {
  const qint64 minutes = secs / 60;
  if(minutes < 60) {
    return QStringLiteral("%1m").arg(minutes);
  }
  return QStringLiteral("%1h %2m").arg(minutes / 60).arg(minutes % 60, 2, 10, QChar('0'));
}

}  // namespace

QVector<int> listTasks(const ProfileData& p, const QString& statusId) {
  QVector<int> rows;
  for(qsizetype i = 0; i < p.tasks.size(); ++i) {
    const Task& t = p.tasks.at(i);
    if(t.archived || (!statusId.isEmpty() && t.status != statusId)) {
      continue;
    }
    rows << static_cast<int>(i);
  }
  sortBoardOrder(p, rows);
  return rows;
}

QVector<int> overdueTasks(const ProfileData& p, const QDate& today) {
  const auto done = heap::board::doneColumnIds(p.statuses);
  QVector<int> rows;
  for(qsizetype i = 0; i < p.tasks.size(); ++i) {
    const Task& t = p.tasks.at(i);
    if(heap::local::overdueOn(t, today, done.contains(t.status))) {
      rows << static_cast<int>(i);
    }
  }
  sortBoardOrder(p, rows);
  return rows;
}

QVector<int> todayTasks(const ProfileData& p, const QDate& today) {
  const auto stages = heap::board::columnStages(p.statuses);
  QVector<int> rows;
  for(qsizetype i = 0; i < p.tasks.size(); ++i) {
    const Task& t = p.tasks.at(i);
    const auto stage = heap::board::stageFor(stages, t.status);
    if(t.archived || stage.category == QLatin1String("done")) {
      continue;
    }
    const auto due = heap::local::displayDueAt(t);
    if(due.isValid() && due.date() < today) {
      continue;  // already in the overdue group
    }
    const bool planned = !t.someday && (heap::local::displayScheduledAt(t).date() == today || (due.isValid() && due.date() == today));
    if(stage.doing || planned || heap::local::displayReminderAt(t).date() == today) {
      rows << static_cast<int>(i);
    }
  }
  sortBoardOrder(p, rows);
  return rows;
}

// ── Output ─────────────────────────────────────────────────────────────────

QString shownKey(const Task& t) {
  const QString key = displayTicketKey(t);
  return key.isEmpty() ? t.id : key;
}

QJsonObject taskJson(const ProfileData& p, const Task& t, const QDateTime& now) {
  QJsonObject o;
  o.insert(QStringLiteral("id"), t.id);
  o.insert(QStringLiteral("key"), shownKey(t));
  o.insert(QStringLiteral("title"), t.title);
  o.insert(QStringLiteral("status"), t.status);
  o.insert(QStringLiteral("statusName"), statusName(p.statuses, t.status));
  o.insert(QStringLiteral("priority"), heap::local::effectivePriority(t));
  o.insert(QStringLiteral("profile"), p.id);
  o.insert(QStringLiteral("profileName"), p.name);
  const QString scheduled = isoOrEmpty(t.scheduledAt, t.scheduledHasTime);
  const QString due = isoOrEmpty(heap::local::effectiveDueAt(t), heap::local::effectiveDueHasTime(t));
  o.insert(QStringLiteral("scheduledAt"), scheduled.isEmpty() ? QJsonValue() : QJsonValue(scheduled));
  o.insert(QStringLiteral("dueAt"), due.isEmpty() ? QJsonValue() : QJsonValue(due));
  if(t.local.reminder) {
    o.insert(QStringLiteral("reminder"), true);
    const auto at = isoOrEmpty(t.local.remindAt, true);
    o.insert(QStringLiteral("remindAt"), at.isEmpty() ? QJsonValue() : QJsonValue(at));
  }
  QJsonArray labels;
  for(const Label& l : t.labels) {
    labels.append(l.id);
  }
  o.insert(QStringLiteral("labels"), labels);
  if(!t.desc.isEmpty()) {
    o.insert(QStringLiteral("desc"), t.desc);
  }
  if(!t.branch.isEmpty()) {
    o.insert(QStringLiteral("branch"), t.branch);
  }
  if(!t.externalUrl.isEmpty()) {
    o.insert(QStringLiteral("url"), t.externalUrl);
  }
  o.insert(QStringLiteral("trackedSeconds"), static_cast<double>(trackedSecondsAt(t, now)));
  o.insert(QStringLiteral("timerRunning"), t.timerStartedAt.isValid());
  return o;
}

QString taskLines(const ProfileData& p, const QVector<int>& rows, const QString& language, qsizetype overdueCount) {
  qsizetype idWidth = 0;
  qsizetype statusWidth = 0;
  for(const int r : rows) {
    idWidth = std::max(idWidth, shownKey(p.tasks.at(r)).size());
    statusWidth = std::max(statusWidth, statusName(p.statuses, p.tasks.at(r).status).size() + 2);
  }
  QString out;
  if(overdueCount > 0) {
    out = cliText(QStringLiteral("overdue"), language) + QChar('\n');
  }
  for(qsizetype i = 0; i < rows.size(); ++i) {
    if(overdueCount > 0 && i == overdueCount) {
      out += QChar('\n') + cliText(QStringLiteral("today"), language) + QChar('\n');
    }
    const Task& t = p.tasks.at(rows.at(i));
    QString line = shownKey(t).leftJustified(idWidth) + QStringLiteral("  ") +
                   (QChar('[') + statusName(p.statuses, t.status) + QChar(']')).leftJustified(statusWidth) + QStringLiteral("  ") +
                   heap::local::effectivePriority(t).leftJustified(2) + QStringLiteral("  ") + t.title;
    // Imported titles can contain line breaks. A task still owns one
    // line, and never spills into the next group. JSON keeps the source.
    line.replace(QStringLiteral("\r\n"), QStringLiteral(" ")).replace(QChar('\n'), QChar(' ')).replace(QChar('\r'), QChar(' '));
    if(t.local.reminder) {
      const auto at = heap::local::displayReminderAt(t);
      line += at.isValid() ? cliText(QStringLiteral("listReminder"), language).arg(humanWhen(at, true))
                           : cliText(QStringLiteral("listReminderUntimed"), language);
    }
    const auto plan = heap::local::displayScheduledAt(t);
    const auto due = heap::local::displayDueAt(t);
    const bool dueTimed = heap::local::effectiveDueHasTime(t);
    if(plan.isValid() && plan == due && t.scheduledHasTime == dueTimed) {
      line += cliText(QStringLiteral("listBoth"), language).arg(humanWhen(due, dueTimed));
    } else {
      if(plan.isValid()) {
        line += cliText(QStringLiteral("listPlan"), language).arg(humanWhen(plan, t.scheduledHasTime));
      }
      if(due.isValid()) {
        line += cliText(QStringLiteral("listDue"), language).arg(humanWhen(due, dueTimed));
      }
    }
    out += line + QChar('\n');
  }
  return out;
}

QString formatNow(const QString& format, const ProfileData& p, const Task& t, const QString& source, const QDateTime& now) {
  if(format == QLatin1String("bar")) {
    const qint64 secs = trackedSecondsAt(t, now);
    const QString marker = t.timerStartedAt.isValid() ? QStringLiteral("* ") : QString();
    return QStringLiteral("%1%2 %3 (%4)").arg(marker, shownKey(t), t.title, humanDuration(secs));
  }
  const QString out = format.isEmpty() ? QStringLiteral("{id} {title}") : format;
  // One pass, left to right, so a title containing "{id}" stays as typed.
  const QVector<QPair<QString, QString>> fields = {
      {QStringLiteral("{id}"), t.id},
      {QStringLiteral("{key}"), shownKey(t)},
      {QStringLiteral("{title}"), t.title},
      {QStringLiteral("{status}"), statusName(p.statuses, t.status)},
      {QStringLiteral("{priority}"), heap::local::effectivePriority(t)},
      {QStringLiteral("{profile}"), p.name.isEmpty() ? p.id : p.name},
      {QStringLiteral("{source}"), source},
      {QStringLiteral("{elapsed}"), humanDuration(trackedSecondsAt(t, now))},
  };
  QString result;
  qsizetype i = 0;
  while(i < out.size()) {
    bool replaced = false;
    if(out.at(i) == QChar('{')) {
      for(const auto& [key, value] : fields) {
        if(QStringView(out).mid(i).startsWith(key)) {
          result += value;
          i += key.size();
          replaced = true;
          break;
        }
      }
    }
    if(!replaced) {
      result += out.at(i);
      ++i;
    }
  }
  // Escapes a prompt string may want.
  result.replace(QStringLiteral("\\n"), QStringLiteral("\n")).replace(QStringLiteral("\\t"), QStringLiteral("\t"));
  return result;
}

Response answer(const Snapshot& s, const Request& r, const QDateTime& now) {
  Response resp;
  const auto jsonText = [](const QJsonDocument& doc) {
    return QString::fromUtf8(doc.toJson(QJsonDocument::Indented));
  };

  if(!r.profile.isEmpty() && findProfile(s, r.profile) < 0) {
    return {kExitNotFound, {}, QStringLiteral("tabless: unknown or ambiguous profile. Specify --profile <id>\n")};
  }
  if(r.verb == Verb::Now || r.verb == Verb::Status) {
    const NowResult hit = resolveNow(s, r.branch, r.profile, r.worktree);
    if(!hit.ref.found()) {
      // Nothing current is not an error: a prompt calls this on every line.
      if(r.json) {
        resp.out = QStringLiteral("null\n");
      }
      return resp;
    }
    const ProfileData& p = s.profiles.at(hit.ref.profile);
    const Task& t = p.tasks.at(hit.ref.task);
    if(r.json) {
      QJsonObject o = taskJson(p, t, now);
      o.insert(QStringLiteral("source"), hit.source);
      resp.out = jsonText(QJsonDocument(o));
    } else {
      const QString fmt = (r.verb == Verb::Status && r.format.isEmpty()) ? QStringLiteral("bar") : r.format;
      resp.out = formatNow(fmt, p, t, hit.source, now) + QChar('\n');
    }
    return resp;
  }

  if(r.verb == Verb::Standup) {
    if(s.profiles.isEmpty()) {
      resp.out = r.json ? QStringLiteral("{\"done\":[],\"active\":[],\"blocked\":[]}\n") : QString();
      return resp;
    }
    const int pi = findProfile(s, r.profile);
    if(pi < 0) {
      resp.exitCode = kExitNotFound;
      resp.err = QStringLiteral("tabless: no active profile. Open Tabless and select a profile.\n");
      return resp;
    }
    const ProfileData& p = s.profiles.at(pi);
    const auto facts = heap::safety::standupInputs(p.tasks,
                                                   p.statuses,
                                                   p.statusLog,
                                                   s.savedEvents.isEmpty() ? s.events : heap::state::eventsFromJson(s.savedEvents),
                                                   p.id,
                                                   now.date(),
                                                   s.workDays);
    const auto draft = heap::safety::buildStandup(facts, s.language == QLatin1String("ru"));
    QVector<int> doneRows, activeRows, blockedRows;
    for(const auto& t : facts.tasks) {
      if(t.closed == facts.today || t.closed == facts.previousDay) {
        doneRows << t.row;
      } else if(t.blocked) {
        blockedRows << t.row;
      } else if(heap::safety::activeToday(t, facts.today)) {
        activeRows << t.row;
      }
    }
    sortBoardOrder(p, doneRows);
    sortBoardOrder(p, activeRows);
    sortBoardOrder(p, blockedRows);
    if(r.json) {
      const auto toArr = [&](const QVector<int>& rows) {
        QJsonArray arr;
        for(const int row : rows) {
          arr.append(taskJson(p, p.tasks.at(row), now));
        }
        return arr;
      };
      QJsonObject rootObj;
      rootObj.insert(QStringLiteral("profileId"), p.id);
      rootObj.insert(QStringLiteral("previousDay"), facts.previousDay.toString(Qt::ISODate));
      rootObj.insert(QStringLiteral("today"), facts.today.toString(Qt::ISODate));
      rootObj.insert(QStringLiteral("draft"), draft);
      rootObj.insert(QStringLiteral("done"), toArr(doneRows));
      rootObj.insert(QStringLiteral("active"), toArr(activeRows));
      rootObj.insert(QStringLiteral("blocked"), toArr(blockedRows));
      resp.out = jsonText(QJsonDocument(rootObj));
    } else {
      resp.out = draft + QLatin1Char('\n');
    }
    return resp;
  }

  if(r.verb == Verb::List || r.verb == Verb::Today) {
    if(s.profiles.isEmpty()) {
      resp.out = r.json ? QStringLiteral("[]\n") : QString();
      return resp;
    }
    const int pi = findProfile(s, r.profile);
    if(pi < 0) {
      resp.exitCode = kExitNotFound;
      resp.err = QStringLiteral("tabless: no active profile. Open Tabless and select a profile.\n");
      return resp;
    }
    const ProfileData& p = s.profiles.at(pi);
    QString statusId;
    if(!r.status.isEmpty()) {
      statusId = findStatus(p.statuses, r.status);
      if(statusId.isEmpty()) {
        resp.exitCode = kExitNotFound;
        resp.err = QStringLiteral("tabless: no matching column. Check --status against the columns in the selected profile.\n");
        return resp;
      }
    }
    const QVector<int> rows = r.verb == Verb::List ? listTasks(p, statusId) : todayTasks(p, now.date());
    const QVector<int> overdue = r.verb == Verb::Today ? overdueTasks(p, now.date()) : QVector<int>();
    if(r.json) {
      // Still one array, overdue first; `today` marks which is which.
      QJsonArray arr;
      for(const int row : overdue) {
        QJsonObject o = taskJson(p, p.tasks.at(row), now);
        o.insert(QStringLiteral("overdue"), true);
        arr.append(o);
      }
      for(const int row : rows) {
        QJsonObject o = taskJson(p, p.tasks.at(row), now);
        if(r.verb == Verb::Today) {
          o.insert(QStringLiteral("overdue"), false);
        }
        arr.append(o);
      }
      resp.out = jsonText(QJsonDocument(arr));
    } else if(overdue.isEmpty()) {
      resp.out = taskLines(p, rows, s.language);
    } else {
      // Two groups, each under its heading; the columns line up across both.
      QVector<int> all = overdue;
      all += rows;
      resp.out = taskLines(p, all, s.language, overdue.size());
    }
    return resp;
  }

  resp.exitCode = kExitUsage;
  resp.err = QStringLiteral("tabless: '%1' changes data and cannot be answered from a snapshot\n").arg(verbName(r.verb));
  return resp;
}

// ── Text ───────────────────────────────────────────────────────────────────

QString cliText(const QString& key, const QString& language) {
  struct Pair {
    const char* en;
    const char* ru;
  };

  static const QHash<QString, Pair> kTable = {
      {QStringLiteral("overdue"), {"Overdue", "Просрочено"}},
      {QStringLiteral("today"), {"Today", "Сегодня"}},
      {QStringLiteral("added"), {"Added %1: %2", "Добавлено %1: %2"}},
      {QStringLiteral("addedTo"), {"Added %1 to %2: %3", "Добавлено %1 в «%2»: %3"}},
      {QStringLiteral("profileWins"),
       {"Used --profile instead of the +profile in the task text", "Задача добавлена в профиль из --profile. Профиль в тексте не учтён."}},
      {QStringLiteral("done"), {"Done %1 · %2", "Задача %1 выполнена · %2"}},
      {QStringLiteral("doneTracked"), {"Done %1 in Tabless · %2", "Задача %1 выполнена в Tabless · %2"}},
      {QStringLiteral("alreadyDone"), {"Already done %1 · %2", "Задача %1 уже выполнена · %2"}},
      {QStringLiteral("alreadyDoneTracked"), {"Already done %1 in Tabless · %2", "Задача %1 уже выполнена в Tabless · %2"}},
      {QStringLiteral("doneReminder"), {"Completed reminder %1 · %2", "Напоминание %1 завершено · %2"}},
      {QStringLiteral("alreadyDoneReminder"), {"Reminder %1 already completed · %2", "Напоминание %1 уже завершено · %2"}},
      {QStringLiteral("doneFailed"),
       {"Could not complete the task. Check its status in Tabless.", "Не удалось завершить задачу. Проверьте её статус в Tabless."}},
      {QStringLiteral("resultMissing"),
       {"Could not verify the task status. Check it in Tabless before retrying.",
        "Не удалось проверить статус задачи. Проверьте его в Tabless перед повторной попыткой."}},
      {QStringLiteral("noDoneColumn"),
       {"Set a column to the Done stage on this board before completing a task.",
        "Чтобы завершить задачу, назначьте одной из колонок этой доски этап «Готово»."}},
      {QStringLiteral("opened"), {"Opened %1", "Открыто %1"}},
      {QStringLiteral("opening"), {"Opening %1", "Открываю %1"}},
      {QStringLiteral("listPlan"), {"  (planned %1)", "  (план %1)"}},
      {QStringLiteral("listReminder"), {"  (reminder %1)", "  (напоминание %1)"}},
      {QStringLiteral("listReminderUntimed"), {"  (reminder without a time)", "  (напоминание без времени)"}},
      {QStringLiteral("listDue"), {"  (due %1)", "  (срок %1)"}},
      {QStringLiteral("listBoth"), {"  (planned and due %1)", "  (план и срок %1)"}},
      {QStringLiteral("sched"), {"%1: Planned for %2", "%1: В плане на %2"}},
      {QStringLiteral("schedCleared"), {"%1: Removed the planned date", "%1: Дата в плане снята"}},
      {QStringLiteral("due"), {"%1: Due %2", "%1: Срок — %2"}},
      {QStringLiteral("dueCleared"), {"%1: Due date removed", "%1: Срок снят"}},
      {QStringLiteral("dueMine"), {"in Tabless only", "только в Tabless"}},
      {QStringLiteral("est"), {"%1: estimate %2", "%1: оценка %2"}},
      {QStringLiteral("estCleared"), {"%1: estimate removed", "%1: оценка снята"}},
      {QStringLiteral("someday"), {"%1: someday", "%1: когда-нибудь"}},
      {QStringLiteral("somedayOff"), {"%1: no longer someday", "%1: больше не «когда-нибудь»"}},
      {QStringLiteral("column"), {" → %1", " → %1"}},
      {QStringLiteral("stays"), {" (stays in %1)", " (остаётся в «%1»)"}},
      {QStringLiteral("unchanged"), {"%1: No changes", "%1: Без изменений"}},
  };
  const auto it = kTable.constFind(key);
  if(it == kTable.constEnd()) {
    return key;
  }
  return QString::fromUtf8(language == QLatin1String("ru") ? it->ru : it->en);
}

QString humanDate(const QDateTime& dt, bool hasTime, const QString& language, const QDate& today) {
  if(!dt.isValid()) {
    return {};
  }
  const QString style = dt.date().year() != today.year() ? QStringLiteral("weekdayDayYear") : QStringLiteral("weekdayDay");
  return hasTime ? heap::text::formatDateTime(dt, style, language, /*twelveHour=*/false)
                 : heap::text::formatDate(dt.date(), style, language);
}

QString humanMinutes(int minutes, const QString& language) {
  const bool ru = language == QLatin1String("ru");
  const QString h = ru ? QStringLiteral("ч") : QStringLiteral("h");
  const QString m = ru ? QStringLiteral("м") : QStringLiteral("m");
  if(minutes < 60) {
    return QString::number(minutes) + m;
  }
  if(minutes % 60 == 0) {
    return QString::number(minutes / 60) + h;
  }
  return QString::number(minutes / 60) + h + QChar(' ') + QString::number(minutes % 60) + m;
}

int parseEstimate(const QString& text) {
  QString t = text.trimmed().toLower();
  if(t == QLatin1String("none") || t == QLatin1String("0") || t == QLatin1String("off")) {
    return 0;
  }
  if(t.startsWith(QChar('~'))) {
    t.remove(0, 1);
  }
  t.remove(QChar(' '));
  static const QRegularExpression kHours(QStringLiteral(R"(^(\d+(?:[.,]\d+)?)(?:h|ч|час|часа|часов)(?:(\d+)(?:m|м|мин|min))?$)"));
  // A bare number is minutes, the commonest way to say it (A4-19).
  static const QRegularExpression kMinutes(QStringLiteral(R"(^(\d+)(?:m|м|мин|min)?$)"));
  if(const QRegularExpressionMatch m = kHours.match(t); m.hasMatch()) {
    QString hours = m.captured(1);
    hours.replace(QChar(','), QChar('.'));
    const int minutes = static_cast<int>(std::lround(hours.toDouble() * 60.0)) + (m.hasCaptured(2) ? m.captured(2).toInt() : 0);
    return minutes > 0 && minutes <= 24 * 60 * 7 ? minutes : -1;
  }
  if(const QRegularExpressionMatch m = kMinutes.match(t); m.hasMatch()) {
    const int minutes = m.captured(1).toInt();
    return minutes > 0 && minutes <= 24 * 60 * 7 ? minutes : -1;
  }
  return -1;
}

QString branchAt(const QString& dir, QString* worktree) {
  if(worktree != nullptr) {
    worktree->clear();
  }
  QDir d(dir.isEmpty() ? QDir::currentPath() : dir);
  // Walk up to the work tree's root, as git does.
  for(int depth = 0; depth < 64; ++depth) {
    const QString gitDir = heap::git::BranchTaskMatcher::resolveGitDir(d.absolutePath());
    if(!gitDir.isEmpty()) {
      QFile head(QDir(gitDir).filePath(QStringLiteral("HEAD")));
      if(!head.open(QIODevice::ReadOnly)) {
        return {};
      }
      if(worktree != nullptr) {
        *worktree = d.absolutePath();
      }
      const QString branch = heap::git::BranchTaskMatcher::branchFromHeadText(QString::fromUtf8(head.read(4096)));
      return branch == QLatin1String("(detached HEAD)") ? QString() : branch;
    }
    if(!d.cdUp()) {
      break;
    }
  }
  return {};
}

}  // namespace heap::cli
