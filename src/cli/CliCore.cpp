#include "StateSerializer.h"
#include "ViewNames.h"

#include "cli/CliCore.h"
#include "git/BranchTaskMatcher.h"
#include "git/BranchTaskResolve.h"
#include "local/Effective.h"
#include "platform/Brand.h"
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

namespace heap::cli {

namespace {

struct VerbName {
  const char* name;
  Verb verb;
};

constexpr VerbName kVerbNames[] = {
    {"add", Verb::Add},         {"now", Verb::Now},         {"status", Verb::Status}, {"list", Verb::List},     {"today", Verb::Today},
    {"standup", Verb::Standup}, {"done", Verb::Done},       {"open", Verb::Open},     {"sched", Verb::Sched},   {"due", Verb::Due},
    {"est", Verb::Est},         {"someday", Verb::Someday}, {"waits", Verb::Waits},   {"next", Verb::Next},     {"timer", Verb::Timer},
    {"focus", Verb::Focus},     {"note", Verb::Note},       {"log", Verb::Log},       {"seen", Verb::Seen},     {"sync", Verb::Sync},
    {"show", Verb::Show},       {"move", Verb::Move},       {"edit", Verb::Edit},     {"delete", Verb::Delete}, {"search", Verb::Search},
    {"profile", Verb::Profile}, {"help", Verb::Help},
};

std::optional<Verb> verbFromName(const QString& name) {
  for(const VerbName& n : kVerbNames) {
    if(name == QLatin1String(n.name)) {
      return n.verb;
    }
  }
  if(name == QLatin1String("version")) {
    return Verb::Version;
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
  return v == Verb::Version ? QStringLiteral("version") : QStringLiteral("help");
}

QString helpText() {
  return QStringLiteral(
             "Tabless - a developer's workday in one window: tickets, planning and notes.\n"
             "\n"
             "Usage:\n"
             "  tabless [--view <name>] [--data-dir <dir>] open the window (or bring it forward)\n"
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
             "  standup [--profile <p>] [--json]        recent done, active, and blocked summary\n"
             "  done <ID>                               move a task to Done\n"
             "  open <ID>                               show the task in the window\n"
             "  sched <ID> <when>                       plan it for a day: \"tomorrow 14:00\",\n"
             "                                          \"fri\", \"2026-10-12\"; \"none\" takes it off\n"
             "  due <ID> <date>                         its due date (a tracker card's: your own\n"
             "                                          date, the tracker keeps its own); \"none\"\n"
             "  est <ID> <time>                         estimate: 2h, 90m, 1h30m; \"none\" clears\n"
             "  someday <ID> [off]                      park it as someday (or take it back)\n"
             "  waits [--json]                          items waiting on you (PRs, threads, tickets)\n"
             "  next [--json]                           next or ongoing meeting today\n"
             "  timer [start <ID>|stop|status] [--json] control or inspect the running timer\n"
             "  focus [start [<ID>]|stop|status] [--json]\n"
             "                                          control or inspect immersion focus mode\n"
             "  note \"<text>\" [--json]                  append a quick note to Inbox\n"
             "  note --stdin [--title <name>] [--profile <p>] [--json]\n"
             "                                          save stdin as a highlighted log note at EOF\n"
             "  log \"<message>\" [--profile <p>] [--json]\n"
             "                                          append a timestamped debug log line to the active task\n"
             "  seen \"<error>\" [--json]                 search past notes, docs and tasks for a similar error\n"
             "  show <ID> [--json]                      show full details for a task\n"
             "  move <ID> <status> [--json]             move a task to a column id or name\n"
             "  edit <ID> [--title <t>] [--priority <p>] [--due <d>] [--scheduled <d>] [--desc <d>] [--json]\n"
             "                                          edit task fields\n"
             "  delete <ID> [--archive|--yes] [--json]  archive a task (or permanently delete with --yes)\n"
             "  search \"<query>\" [--profile <p>] [--json]\n"
             "                                          search tasks across title, desc, id, branch, labels\n"
             "  profile list [--json]                   list available profiles\n"
             "  profile switch <name> [--json]          switch the active profile\n"
             "  sync [--json]                           run personal Git state sync\n"
             "  help                                    this text\n"
             "\n"
             "<ID> is a task id or tracker key; \".\" is the task the git branch of the\n"
             "current directory names.\n"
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
  const QCommandLineOption fromPipe(QStringLiteral("stdin"), QString());
  const QCommandLineOption title(QStringLiteral("title"), QString(), QStringLiteral("name"));
  const QCommandLineOption priorityOpt(QStringLiteral("priority"), QString(), QStringLiteral("priority"));
  const QCommandLineOption dueOpt(QStringLiteral("due"), QString(), QStringLiteral("due"));
  const QCommandLineOption scheduledOpt(QStringLiteral("scheduled"), QString(), QStringLiteral("scheduled"));
  const QCommandLineOption descOpt(QStringLiteral("desc"), QString(), QStringLiteral("desc"));
  const QCommandLineOption yesOpt(QStringLiteral("yes"), QString());
  const QCommandLineOption archiveOpt(QStringLiteral("archive"), QString());
  // Window-launch switches that may ride along with --help/--version; known
  // here so they are not refused, and otherwise ignored.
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
                     fromPipe,
                     title,
                     priorityOpt,
                     dueOpt,
                     scheduledOpt,
                     descOpt,
                     yesOpt,
                     archiveOpt,
                     perfLog,
                     capture,
                     minimized});

  QStringList withProgram = args;
  withProgram.prepend(QLatin1String(heap::brand::kName));
  if(!parser.parse(withProgram)) {
    return fail(parser.errorText());
  }

  ParsedArgs out;
  out.dataDirSet = parser.isSet(dataDir);
  out.dataDir = parser.value(dataDir);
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

  const QString name = positional.takeFirst();
  const std::optional<Verb> verb = verbFromName(name);
  if(!verb) {
    return fail(QStringLiteral("unknown command '%1'").arg(name));
  }
  r.verb = parser.isSet(help) ? Verb::Help : *verb;
  // `tabless version` answers like --version.
  if(r.verb == Verb::Help || r.verb == Verb::Version) {
    out.ok = true;
    return out;
  }

  r.json = parser.isSet(json);
  r.profile = parser.value(profile).trimmed();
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
  if(parser.isSet(fromPipe) && r.verb != Verb::Note) {
    return notFor(QStringLiteral("stdin"));
  }
  if(parser.isSet(title) && !parser.isSet(fromPipe) && r.verb != Verb::Edit) {
    return fail(QStringLiteral("--title requires note --stdin or edit <ID>"));
  }
  if((parser.isSet(priorityOpt) || parser.isSet(dueOpt) || parser.isSet(scheduledOpt) || parser.isSet(descOpt)) && r.verb != Verb::Edit) {
    return fail(QStringLiteral("--priority/--due/--scheduled/--desc are options of 'edit'"));
  }
  if((parser.isSet(yesOpt) || parser.isSet(archiveOpt)) && r.verb != Verb::Delete) {
    return fail(QStringLiteral("--yes/--archive are options of 'delete'"));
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
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
      }
      if(!positional.isEmpty()) {
        return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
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
        return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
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
        return fail(positional.isEmpty() ? QStringLiteral("%1 needs a task id, e.g. tabless %1 APP-12").arg(name)
                                         : QStringLiteral("unexpected argument '%1'").arg(positional.at(1)));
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
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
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
          return fail(QStringLiteral("unexpected argument '%1'").arg(r.value));
        }
        r.value = r.value.toLower();
      } else if(r.value.isEmpty()) {
        return fail(QStringLiteral("%1 needs a value after the id, e.g. tabless %2").arg(name, QLatin1String(example)));
      } else if(r.verb == Verb::Est && parseEstimate(r.value) < 0) {
        return fail(QStringLiteral("'%1' is not an estimate; e.g. 2h, 90m, 1h30m or none").arg(r.value));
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
        return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
      }
      break;
    case Verb::Timer: {
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
      }
      if(positional.isEmpty()) {
        r.value = QStringLiteral("status");
      } else {
        const QString sub = positional.takeFirst().trimmed().toLower();
        if(sub == QLatin1String("status") || sub == QLatin1String("stop")) {
          if(!positional.isEmpty()) {
            return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
          }
          r.value = sub;
        } else if(sub == QLatin1String("start")) {
          if(positional.size() != 1 || positional.constFirst().trimmed().isEmpty()) {
            return fail(QStringLiteral("timer start needs a task id, e.g. tabless timer start APP-12"));
          }
          r.value = sub;
          r.taskId = positional.constFirst().trimmed();
        } else {
          return fail(QStringLiteral("timer expects 'start <ID>', 'stop' or 'status', not '%1'").arg(sub));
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
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
      }
      if(positional.isEmpty()) {
        r.value = QStringLiteral("status");
      } else {
        const QString sub = positional.takeFirst().trimmed().toLower();
        if(sub == QLatin1String("status") || sub == QLatin1String("stop")) {
          if(!positional.isEmpty()) {
            return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
          }
          r.value = sub;
        } else if(sub == QLatin1String("start")) {
          if(positional.size() > 1) {
            return fail(QStringLiteral("unexpected argument '%1'").arg(positional.at(1)));
          }
          r.value = sub;
          if(positional.size() == 1) {
            r.taskId = positional.constFirst().trimmed();
          }
        } else {
          return fail(QStringLiteral("focus expects 'start [<ID>]', 'stop' or 'status', not '%1'").arg(sub));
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
        return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
      }
      break;
    case Verb::Show:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.size() != 1 || positional.constFirst().trimmed().isEmpty()) {
        return fail(QStringLiteral("show needs a task id, e.g. tabless show APP-12"));
      }
      r.taskId = positional.constFirst().trimmed();
      break;
    case Verb::Move:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.size() < 2 || positional.at(0).trimmed().isEmpty() || positional.at(1).trimmed().isEmpty()) {
        return fail(QStringLiteral("move needs a task id and status, e.g. tabless move APP-12 done"));
      }
      r.taskId = positional.takeFirst().trimmed();
      r.value = positional.join(QChar(' ')).trimmed();
      break;
    case Verb::Edit:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.size() != 1 || positional.constFirst().trimmed().isEmpty()) {
        return fail(QStringLiteral("edit needs a task id, e.g. tabless edit APP-12 --title \"New title\""));
      }
      r.taskId = positional.constFirst().trimmed();
      r.hasEditTitle = parser.isSet(title);
      r.editTitle = parser.value(title);
      r.hasEditPriority = parser.isSet(priorityOpt);
      r.editPriority = parser.value(priorityOpt).trimmed();
      r.hasEditDue = parser.isSet(dueOpt);
      r.editDue = parser.value(dueOpt).trimmed();
      r.hasEditScheduled = parser.isSet(scheduledOpt);
      r.editScheduled = parser.value(scheduledOpt).trimmed();
      r.hasEditDesc = parser.isSet(descOpt);
      r.editDesc = parser.value(descOpt);
      if(!r.hasEditTitle && !r.hasEditPriority && !r.hasEditDue && !r.hasEditScheduled && !r.hasEditDesc) {
        return fail(QStringLiteral("edit needs at least one of --title, --priority, --due, --scheduled, --desc"));
      }
      break;
    case Verb::Delete:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(positional.size() != 1 || positional.constFirst().trimmed().isEmpty()) {
        return fail(QStringLiteral("delete needs a task id, e.g. tabless delete APP-12 --yes (or --archive)"));
      }
      r.taskId = positional.constFirst().trimmed();
      r.confirmDelete = parser.isSet(yesOpt);
      r.archiveOnly = parser.isSet(archiveOpt);
      break;
    case Verb::Search:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      r.text = positional.join(QChar(' ')).trimmed();
      if(r.text.isEmpty()) {
        return fail(QStringLiteral("search needs a query, e.g. tabless search \"login\""));
      }
      break;
    case Verb::Profile:
      if(refuse(status)) {
        return notFor(QStringLiteral("status"));
      }
      if(refuse(format)) {
        return notFor(QStringLiteral("format"));
      }
      if(refuse(profile)) {
        return notFor(QStringLiteral("profile"));
      }
      if(positional.isEmpty()) {
        r.value = QStringLiteral("list");
      } else {
        const QString sub = positional.takeFirst().trimmed().toLower();
        if(sub == QLatin1String("list")) {
          if(!positional.isEmpty()) {
            return fail(QStringLiteral("unexpected argument '%1'").arg(positional.constFirst()));
          }
          r.value = sub;
        } else if(sub == QLatin1String("switch")) {
          const QString target = positional.join(QChar(' ')).trimmed();
          if(target.isEmpty()) {
            return fail(QStringLiteral("profile switch needs a profile name or id"));
          }
          r.value = sub;
          r.text = target;
        } else {
          return fail(QStringLiteral("profile expects 'list' or 'switch <name>', not '%1'").arg(sub));
        }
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
  o.insert(QStringLiteral("verb"), r.stdinLog ? QStringLiteral("note-stdin") : verbName(r.verb));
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
  if(r.json) {
    o.insert(QStringLiteral("json"), true);
  }
  if(r.hasEditTitle) {
    o.insert(QStringLiteral("editTitle"), r.editTitle);
  }
  if(r.hasEditPriority) {
    o.insert(QStringLiteral("editPriority"), r.editPriority);
  }
  if(r.hasEditDue) {
    o.insert(QStringLiteral("editDue"), r.editDue);
  }
  if(r.hasEditScheduled) {
    o.insert(QStringLiteral("editScheduled"), r.editScheduled);
  }
  if(r.hasEditDesc) {
    o.insert(QStringLiteral("editDesc"), r.editDesc);
  }
  if(r.confirmDelete) {
    o.insert(QStringLiteral("confirmDelete"), true);
  }
  if(r.archiveOnly) {
    o.insert(QStringLiteral("archiveOnly"), true);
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
  const std::optional<Verb> verb = stdinLog ? Verb::Note : verbFromName(wireVerb);
  if(!verb) {
    return std::nullopt;
  }
  Request r;
  r.verb = *verb;
  r.stdinLog = stdinLog;
  r.text = o.value(QStringLiteral("text")).toString();
  r.taskId = o.value(QStringLiteral("id")).toString();
  r.value = o.value(QStringLiteral("value")).toString();
  r.profile = o.value(QStringLiteral("profile")).toString();
  r.status = o.value(QStringLiteral("status")).toString();
  r.format = o.value(QStringLiteral("format")).toString();
  r.branch = o.value(QStringLiteral("branch")).toString();
  r.json = o.value(QStringLiteral("json")).toBool();
  if(o.contains(QStringLiteral("editTitle"))) {
    r.hasEditTitle = true;
    r.editTitle = o.value(QStringLiteral("editTitle")).toString();
  }
  if(o.contains(QStringLiteral("editPriority"))) {
    r.hasEditPriority = true;
    r.editPriority = o.value(QStringLiteral("editPriority")).toString();
  }
  if(o.contains(QStringLiteral("editDue"))) {
    r.hasEditDue = true;
    r.editDue = o.value(QStringLiteral("editDue")).toString();
  }
  if(o.contains(QStringLiteral("editScheduled"))) {
    r.hasEditScheduled = true;
    r.editScheduled = o.value(QStringLiteral("editScheduled")).toString();
  }
  if(o.contains(QStringLiteral("editDesc"))) {
    r.hasEditDesc = true;
    r.editDesc = o.value(QStringLiteral("editDesc")).toString();
  }
  r.confirmDelete = o.value(QStringLiteral("confirmDelete")).toBool();
  r.archiveOnly = o.value(QStringLiteral("archiveOnly")).toBool();
  return r;
}

QByteArray encodeResponse(const Response& r) {
  QJsonObject o;
  o.insert(QStringLiteral("exit"), r.exitCode);
  o.insert(QStringLiteral("out"), r.out);
  o.insert(QStringLiteral("err"), r.err);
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
    s.profiles.append({p.id, p.name, p.tasks, p.statuses});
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
    s.profiles.append({p.id, p.name, p.tasks, p.statuses});
  }
  s.activeProfileId = root.value(QStringLiteral("activeProfileId")).toString();
  const bool activeExists = std::any_of(s.profiles.cbegin(), s.profiles.cend(), [&s](const ProfileData& p) {
    return p.id == s.activeProfileId;
  });
  if(!activeExists && !s.profiles.isEmpty()) {
    s.activeProfileId = s.profiles.constFirst().id;
  }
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
  for(qsizetype i = 0; i < s.profiles.size(); ++i) {
    const ProfileData& p = s.profiles.at(i);
    if(p.name.trimmed().compare(key, Qt::CaseInsensitive) == 0 || p.id.compare(key, Qt::CaseInsensitive) == 0) {
      return static_cast<int>(i);
    }
  }
  return -1;
}

TaskRef findTask(const Snapshot& s, const QString& query, int preferred) {
  const QString q = query.trimmed();
  if(q.isEmpty()) {
    return {};
  }
  QVector<int> order;
  if(preferred >= 0 && preferred < s.profiles.size()) {
    order << preferred;
  }
  for(int i = 0; i < s.profiles.size(); ++i) {
    if(i != preferred) {
      order << i;
    }
  }
  // Exact id beats any-case id beats tracker key, across all profiles: a
  // precise answer elsewhere is better than a loose one here.
  const auto search = [&](const auto& matches) -> TaskRef {
    for(const int pi : order) {
      const QVector<Task>& tasks = s.profiles.at(pi).tasks;
      for(qsizetype ti = 0; ti < tasks.size(); ++ti) {
        if(matches(tasks.at(ti))) {
          return {pi, static_cast<int>(ti)};
        }
      }
    }
    return {};
  };
  TaskRef hit = search([&q](const Task& t) {
    return t.id == q;
  });
  if(!hit.found()) {
    hit = search([&q](const Task& t) {
      return t.id.compare(q, Qt::CaseInsensitive) == 0;
    });
  }
  if(!hit.found()) {
    hit = search([&q](const Task& t) {
      return !t.externalId.isEmpty() && externalKeyOf(t).compare(q, Qt::CaseInsensitive) == 0;
    });
  }
  return hit;
}

NowResult resolveNow(const Snapshot& s, const QString& branch) {
  const int active = findProfile(s, QString());
  QVector<int> order;
  if(active >= 0) {
    order << active;
  }
  for(int i = 0; i < s.profiles.size(); ++i) {
    if(i != active) {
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
  if(active >= 0 && !branch.isEmpty()) {
    const ProfileData& p = s.profiles.at(active);
    const QString id = heap::git::taskIdForBranch(branch, s.idPrefix, p.tasks);
    for(qsizetype ti = 0; ti < p.tasks.size() && !id.isEmpty(); ++ti) {
      if(p.tasks.at(ti).id == id && !p.tasks.at(ti).archived) {
        return {{active, static_cast<int>(ti)}, QStringLiteral("branch")};
      }
    }
  }
  return {};
}

TaskRef resolveTaskArg(const Snapshot& s, const QString& arg, const QString& branch, QString* error) {
  const auto why = [error](const QString& text) {
    if(error != nullptr) {
      *error = text;
    }
  };
  const int active = findProfile(s, QString());
  if(arg.trimmed() != QLatin1String(".")) {
    const TaskRef hit = findTask(s, arg, active);
    if(!hit.found()) {
      why(QStringLiteral("no task '%1'").arg(arg.trimmed()));
    }
    return hit;
  }
  if(branch.isEmpty()) {
    why(QStringLiteral("'.' is the task of the current git branch, and this directory is not on one"));
    return {};
  }
  if(active >= 0) {
    const ProfileData& p = s.profiles.at(active);
    const QString id = heap::git::taskIdForBranch(branch, s.idPrefix, p.tasks);
    for(qsizetype ti = 0; ti < p.tasks.size() && !id.isEmpty(); ++ti) {
      if(p.tasks.at(ti).id == id) {
        return {active, static_cast<int>(ti)};
      }
    }
  }
  why(QStringLiteral("branch '%1' names no task").arg(branch));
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

bool isDoingStatus(const QVariantList& statuses, const QString& statusId) {
  if(statusId == QLatin1String("prog")) {
    return true;
  }
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("id")).toString() == statusId) {
      return m.value(QStringLiteral("doing")).toBool();
    }
  }
  return false;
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

QString doneStatus(const QVariantList& statuses) {
  if(!findStatus(statuses, QStringLiteral("done")).isEmpty() || statuses.isEmpty()) {
    return QStringLiteral("done");
  }
  // Else a column of the "done" kind, whatever its id (DATA-6).
  for(const QVariant& v : statuses) {
    const QVariantMap m = v.toMap();
    if(m.value(QStringLiteral("category")).toString() == QLatin1String("done")) {
      return m.value(QStringLiteral("id")).toString();
    }
  }
  return statuses.constLast().toMap().value(QStringLiteral("id")).toString();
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

namespace {

bool isOverdue(const Task& t, const QDate& today) {
  const QDateTime due = heap::local::effectiveDueAt(t);
  return due.isValid() && due.date() < today;
}

}  // namespace

QVector<int> overdueTasks(const ProfileData& p, const QDate& today) {
  const QString done = doneStatus(p.statuses);
  QVector<int> rows;
  for(qsizetype i = 0; i < p.tasks.size(); ++i) {
    const Task& t = p.tasks.at(i);
    if(t.archived || t.status == done || t.status == QLatin1String("done")) {
      continue;
    }
    if(isOverdue(t, today)) {
      rows << static_cast<int>(i);
    }
  }
  sortBoardOrder(p, rows);
  return rows;
}

QVector<int> todayTasks(const ProfileData& p, const QDate& today) {
  const QString done = doneStatus(p.statuses);
  QVector<int> rows;
  for(qsizetype i = 0; i < p.tasks.size(); ++i) {
    const Task& t = p.tasks.at(i);
    if(t.archived || t.status == done || t.status == QLatin1String("done") || isOverdue(t, today)) {
      continue;
    }
    const bool doing = isDoingStatus(p.statuses, t.status);
    const bool planned = !t.someday && ((t.scheduledAt.isValid() && t.scheduledAt.date() == today) ||
                                        (heap::local::effectiveDueAt(t).isValid() && heap::local::effectiveDueAt(t).date() == today));
    if(doing || planned) {
      rows << static_cast<int>(i);
    }
  }
  sortBoardOrder(p, rows);
  return rows;
}

// ── Output ─────────────────────────────────────────────────────────────────

QString shownKey(const Task& t) {
  const QString key = externalKeyOf(t);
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

QString taskLines(const ProfileData& p, const QVector<int>& rows) {
  qsizetype idWidth = 0;
  qsizetype statusWidth = 0;
  for(const int r : rows) {
    idWidth = std::max(idWidth, shownKey(p.tasks.at(r)).size());
    statusWidth = std::max(statusWidth, statusName(p.statuses, p.tasks.at(r).status).size() + 2);
  }
  QString out;
  for(const int r : rows) {
    const Task& t = p.tasks.at(r);
    QString line = shownKey(t).leftJustified(idWidth) + QStringLiteral("  ") +
                   (QChar('[') + statusName(p.statuses, t.status) + QChar(']')).leftJustified(statusWidth) + QStringLiteral("  ") +
                   heap::local::effectivePriority(t).leftJustified(2) + QStringLiteral("  ") + t.title;
    if(heap::local::effectiveDueAt(t).isValid()) {
      line += QStringLiteral("  (due %1)").arg(humanWhen(heap::local::effectiveDueAt(t), heap::local::effectiveDueHasTime(t)));
    } else if(t.scheduledAt.isValid()) {
      line += QStringLiteral("  (%1)").arg(humanWhen(t.scheduledAt, t.scheduledHasTime));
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

  if(r.verb == Verb::Now || r.verb == Verb::Status) {
    const NowResult hit = resolveNow(s, r.branch);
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
      resp.err = QStringLiteral("tabless: no profile '%1'\n").arg(r.profile);
      return resp;
    }
    const ProfileData& p = s.profiles.at(pi);
    const QDate since = now.date().addDays(-1);
    const QString doneCol = doneStatus(p.statuses);
    const auto statusCat = [&p, &doneCol](const QString& sid) -> QString {
      for(const QVariant& v : p.statuses) {
        const QVariantMap m = v.toMap();
        if(m.value(QStringLiteral("id")).toString() == sid) {
          const QString cat = m.value(QStringLiteral("category")).toString();
          if(!cat.isEmpty()) {
            return cat;
          }
          if(m.value(QStringLiteral("doing")).toBool()) {
            return QStringLiteral("doing");
          }
          break;
        }
      }
      if(sid == doneCol || sid == QLatin1String("done")) {
        return QStringLiteral("done");
      }
      if(sid == QLatin1String("prog")) {
        return QStringLiteral("doing");
      }
      if(sid == QLatin1String("blocked")) {
        return QStringLiteral("blocked");
      }
      return {};
    };
    QVector<int> doneRows, activeRows, blockedRows;
    for(qsizetype i = 0; i < p.tasks.size(); ++i) {
      const Task& t = p.tasks.at(i);
      if(t.archived) {
        continue;
      }
      const QString cat = statusCat(t.status);
      if(cat == QLatin1String("done")) {
        if(!t.statusChangedAt.isValid() || t.statusChangedAt.date() >= since) {
          doneRows << static_cast<int>(i);
        }
      } else if(cat == QLatin1String("doing") || isDoingStatus(p.statuses, t.status)) {
        activeRows << static_cast<int>(i);
      } else if(cat == QLatin1String("blocked") || t.status == QLatin1String("blocked")) {
        blockedRows << static_cast<int>(i);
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
      rootObj.insert(QStringLiteral("done"), toArr(doneRows));
      rootObj.insert(QStringLiteral("active"), toArr(activeRows));
      rootObj.insert(QStringLiteral("blocked"), toArr(blockedRows));
      resp.out = jsonText(QJsonDocument(rootObj));
    } else {
      const auto appendGroup = [&](const QString& heading, const QVector<int>& rows) {
        if(rows.isEmpty()) {
          return;
        }
        if(!resp.out.isEmpty()) {
          resp.out += QChar('\n');
        }
        resp.out += heading + QStringLiteral(":\n");
        for(const int row : rows) {
          const Task& t = p.tasks.at(row);
          resp.out += QStringLiteral("- %1 %2\n").arg(shownKey(t), t.title);
        }
      };
      appendGroup(QStringLiteral("Done"), doneRows);
      appendGroup(QStringLiteral("Active"), activeRows);
      appendGroup(QStringLiteral("Blocked"), blockedRows);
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
      resp.err = QStringLiteral("tabless: no profile '%1'\n").arg(r.profile);
      return resp;
    }
    const ProfileData& p = s.profiles.at(pi);
    QString statusId;
    if(!r.status.isEmpty()) {
      statusId = findStatus(p.statuses, r.status);
      if(statusId.isEmpty()) {
        resp.exitCode = kExitNotFound;
        resp.err = QStringLiteral("tabless: no column '%1' in profile '%2'\n").arg(r.status, p.name);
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
      resp.out = taskLines(p, rows);
    } else {
      // Two groups, each under its heading; the columns line up across both.
      QVector<int> all = overdue;
      all += rows;
      const QStringList lines = taskLines(p, all).split(QChar('\n'), Qt::SkipEmptyParts);
      resp.out = cliText(QStringLiteral("overdue"), s.language) + QChar('\n');
      for(qsizetype i = 0; i < overdue.size(); ++i) {
        resp.out += lines.at(i) + QChar('\n');
      }
      if(!rows.isEmpty()) {
        resp.out += QChar('\n') + cliText(QStringLiteral("today"), s.language) + QChar('\n');
        for(qsizetype i = overdue.size(); i < lines.size(); ++i) {
          resp.out += lines.at(i) + QChar('\n');
        }
      }
    }
    return resp;
  }

  if(r.verb == Verb::Show) {
    QString why;
    const TaskRef ref = resolveTaskArg(s, r.taskId, r.branch, &why);
    if(!ref.found()) {
      resp.exitCode = kExitNotFound;
      resp.err = QStringLiteral("tabless: %1\n").arg(why);
      return resp;
    }
    const ProfileData& p = s.profiles.at(ref.profile);
    const Task& t = p.tasks.at(ref.task);
    if(r.json) {
      resp.out = jsonText(QJsonDocument(taskJson(p, t, now)));
    } else {
      QStringList lines;
      lines << QStringLiteral("%1  %2").arg(shownKey(t), t.title);
      lines << QStringLiteral("Status:   %1").arg(statusName(p.statuses, t.status));
      lines << QStringLiteral("Priority: %1").arg(heap::local::effectivePriority(t));
      lines << QStringLiteral("Profile:  %1").arg(p.name.isEmpty() ? p.id : p.name);
      if(t.scheduledAt.isValid()) {
        lines << QStringLiteral("Planned:  %1").arg(humanWhen(t.scheduledAt, t.scheduledHasTime));
      }
      if(heap::local::effectiveDueAt(t).isValid()) {
        lines << QStringLiteral("Due:      %1").arg(humanWhen(heap::local::effectiveDueAt(t), heap::local::effectiveDueHasTime(t)));
      }
      if(!t.branch.isEmpty()) {
        lines << QStringLiteral("Branch:   %1").arg(t.branch);
      }
      if(!t.labels.isEmpty()) {
        QStringList lbls;
        for(const Label& l : t.labels) {
          lbls << l.id;
        }
        lines << QStringLiteral("Labels:   %1").arg(lbls.join(QStringLiteral(", ")));
      }
      if(!t.externalUrl.isEmpty()) {
        lines << QStringLiteral("URL:      %1").arg(t.externalUrl);
      }
      if(t.estimateMinutes > 0) {
        lines << QStringLiteral("Estimate: %1").arg(humanMinutes(t.estimateMinutes, s.language));
      }
      if(t.archived) {
        lines << QStringLiteral("Archived: yes");
      }
      if(!t.desc.isEmpty()) {
        lines << QString() << t.desc;
      }
      resp.out = lines.join(QChar('\n')) + QChar('\n');
    }
    return resp;
  }

  if(r.verb == Verb::Search) {
    if(s.profiles.isEmpty()) {
      resp.out = r.json ? QStringLiteral("[]\n") : QString();
      return resp;
    }
    const QString needle = r.text.trimmed().toLower();
    QVector<int> searchProfiles;
    if(!r.profile.isEmpty()) {
      const int pi = findProfile(s, r.profile);
      if(pi < 0) {
        resp.exitCode = kExitNotFound;
        resp.err = QStringLiteral("tabless: no profile '%1'\n").arg(r.profile);
        return resp;
      }
      searchProfiles << pi;
    } else {
      for(int i = 0; i < s.profiles.size(); ++i) {
        searchProfiles << i;
      }
    }
    QJsonArray arr;
    QString out;
    for(const int pi : searchProfiles) {
      const ProfileData& p = s.profiles.at(pi);
      QVector<int> hits;
      for(qsizetype ti = 0; ti < p.tasks.size(); ++ti) {
        const Task& t = p.tasks.at(ti);
        if(t.archived) {
          continue;
        }
        bool match = t.id.toLower().contains(needle) || shownKey(t).toLower().contains(needle) || t.title.toLower().contains(needle) ||
                     t.desc.toLower().contains(needle) || t.branch.toLower().contains(needle);
        if(!match) {
          for(const Label& l : t.labels) {
            if(l.id.toLower().contains(needle)) {
              match = true;
              break;
            }
          }
        }
        if(match) {
          hits << static_cast<int>(ti);
        }
      }
      sortBoardOrder(p, hits);
      if(r.json) {
        for(const int row : hits) {
          arr.append(taskJson(p, p.tasks.at(row), now));
        }
      } else if(!hits.isEmpty()) {
        out += taskLines(p, hits);
      }
    }
    resp.out = r.json ? jsonText(QJsonDocument(arr)) : out;
    return resp;
  }

  if(r.verb == Verb::Profile && r.value == QLatin1String("list")) {
    if(r.json) {
      QJsonArray arr;
      for(const ProfileData& p : s.profiles) {
        QJsonObject o;
        o.insert(QStringLiteral("id"), p.id);
        o.insert(QStringLiteral("name"), p.name);
        o.insert(QStringLiteral("active"), p.id == s.activeProfileId);
        o.insert(QStringLiteral("taskCount"), static_cast<int>(p.tasks.size()));
        arr.append(o);
      }
      resp.out = jsonText(QJsonDocument(arr));
    } else {
      for(const ProfileData& p : s.profiles) {
        const QString mark = p.id == s.activeProfileId ? QStringLiteral("* ") : QStringLiteral("  ");
        resp.out += QStringLiteral("%1%2  (%3)\n").arg(mark, p.name.isEmpty() ? p.id : p.name, p.id);
      }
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
      {QStringLiteral("profileWins"), {"+%1 not followed: --profile %2 was given", "+%1 не учтён: указан --profile %2"}},
      {QStringLiteral("done"), {"Done %1: %2", "Готово %1: %2"}},
      {QStringLiteral("alreadyDone"), {"Already done %1: %2", "Уже готово %1: %2"}},
      {QStringLiteral("opened"), {"Opened %1", "Открыто %1"}},
      {QStringLiteral("opening"), {"Opening %1", "Открываю %1"}},
      {QStringLiteral("sched"), {"%1: when → %2", "%1: когда → %2"}},
      {QStringLiteral("schedCleared"), {"%1: no longer planned for a day", "%1: больше не запланировано на день"}},
      {QStringLiteral("due"), {"%1: due → %2", "%1: срок → %2"}},
      {QStringLiteral("dueCleared"), {"%1: due date removed", "%1: срок снят"}},
      {QStringLiteral("dueMine"), {"your date; the tracker keeps its own", "ваш срок; в трекере остаётся свой"}},
      {QStringLiteral("est"), {"%1: estimate %2", "%1: оценка %2"}},
      {QStringLiteral("estCleared"), {"%1: estimate removed", "%1: оценка снята"}},
      {QStringLiteral("someday"), {"%1: someday", "%1: когда-нибудь"}},
      {QStringLiteral("somedayOff"), {"%1: no longer someday", "%1: больше не «когда-нибудь»"}},
      {QStringLiteral("column"), {" → %1", " → %1"}},
      {QStringLiteral("stays"), {" (stays in %1)", " (остаётся в «%1»)"}},
      {QStringLiteral("unchanged"), {"%1: already so", "%1: уже так"}},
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

QString branchAt(const QString& dir) {
  QDir d(dir.isEmpty() ? QDir::currentPath() : dir);
  // Walk up to the work tree's root, as git does.
  for(int depth = 0; depth < 64; ++depth) {
    const QString gitDir = heap::git::BranchTaskMatcher::resolveGitDir(d.absolutePath());
    if(!gitDir.isEmpty()) {
      QFile head(QDir(gitDir).filePath(QStringLiteral("HEAD")));
      if(!head.open(QIODevice::ReadOnly)) {
        return {};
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
