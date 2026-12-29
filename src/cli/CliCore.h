#pragma once

#include "Models.h"

#include <QByteArray>
#include <QDate>
#include <QDateTime>
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVector>

#include <cstdint>
#include <optional>

// The command line (APP-173): `heap add|now|list|today|done|open|help`.
//
// heap is a helper here as everywhere: these verbs carry a task in or out of
// the terminal and nothing more. Everything in this file is pure — argument
// parsing, the wire format between a `heap` run and the window already open on
// the same data directory, the read-only questions (`now`, `list`, `today`)
// over a snapshot of the profiles, and how answers are printed — so the window
// and a headless run answer from the same code. Mutations go through
// AppController (see CliExecutor.h).
namespace heap::cli {

inline constexpr int kIncidentPageSize = 5;

// Process exit codes of a verb.
inline constexpr int kExitOk = 0;
inline constexpr int kExitUsage = 1;     // the command line is wrong
inline constexpr int kExitNotFound = 2;  // no such task, profile or column
inline constexpr int kExitData = 3;      // state.json unreadable, a save failed, the window did not answer

enum class Verb : std::uint8_t {
  Help,
  Version,
  Add,
  Now,
  Status,
  List,
  Today,
  Standup,
  Done,
  Open,
  Sched,
  Due,
  Est,
  Someday,
  Waits,
  Next,
  Timer,
  Focus,
  Note,
  Log,
  Seen,
  Sync
};

struct Request {
  Verb verb = Verb::Help;
  QString text;     // add: the capture text
  QString taskId;   // done/open/sched/due/est/someday: the task asked for ("." = the branch's)
  QString value;    // sched/due: the date words or "none"; est: "2h" or "none"; someday: "" or "off"
  QString profile;  // --profile: a profile name or id ("" = the active one)
  QString status;   // list --status: a column id or name
  QString format;   // now --format
  bool json = false;
  // now, and any verb given ".": the branch checked out in the caller's
  // working directory. Read by the caller, because the window's own working
  // directory is somewhere else.
  QString branch;
  QString worktree;       // absolute working tree of the caller; never sent to trackers
  bool stdinLog = false;  // note --stdin: text is the title, value is the temporary capture directory name
  bool queryNoteTarget = false;  // internal IPC, before a long capture starts
  QString stdinOwner;            // exact id of the profile at capture time
  QString stdinAttachment;       // content id computed while reading stdin
  int incidentPage = 1;          // seen --page N counts from one
  bool newNote = false;          // note --new starts a separate quick-note chain
};

struct Response {
  int exitCode = kExitOk;
  QString out;  // for stdout, newline-terminated when not empty
  QString err;  // for stderr
};

struct ParsedArgs {
  bool ok = false;
  QString error;  // why not, for "tabless: <error>"
  Request request;
  QString dataDir;
  bool dataDirSet = false;
};

// The word a verb is typed as ("add", "sched", …).
QString verbName(Verb v);

// Parses a verb's command line (`args` without the program name). --data-dir
// is accepted anywhere, as for a window launch.
ParsedArgs parseArgs(const QStringList& args);

// The usage text printed by `heap help` and `heap --help`. ASCII only: it is
// printed straight to consoles whose code page is not guaranteed.
QString helpText();

// ── Wire format ──────────────────────────────────────────────────────────
// One line of compact JSON each way over the single-instance socket. A line
// that does not start with '{' is the older plain "activate …" message.
QByteArray encodeRequest(const Request& r);
std::optional<Request> decodeRequest(const QByteArray& line);
QByteArray encodeResponse(const Response& r);
std::optional<Response> decodeResponse(const QByteArray& line);

// ── Snapshot of the data ─────────────────────────────────────────────────
struct ProfileData {
  QString id;
  QString name;
  QVector<Task> tasks;
  QVariantList statuses;  // [{id, name, doing, …}] in board order
  QVector<StatusChange> statusLog = {};
};

struct Snapshot {
  QVector<ProfileData> profiles;
  QString activeProfileId;
  QString idPrefix = QStringLiteral("TASK");  // settings → tasks → idPrefix, uppercased
  QString language = QStringLiteral("en");    // the app's language: "ru" or "en"
  QVariantList workDays = {};
  QVector<CalEvent> events = {};
  QJsonArray savedEvents = {};  // decoded only for standup, never in the prompt's "now" path
  bool linkBranches = true;
};

Snapshot snapshotFromProfiles(const QVector<Profile>& profiles,
                              const QString& activeProfileId,
                              const QString& idPrefix,
                              const QString& language = QStringLiteral("en"));

// Reads a parsed state.json read-only (an older schema is migrated in memory,
// never written back). Empty when the document has no profiles array — a
// pre-profile state that only the window knows how to upgrade.
std::optional<Snapshot> snapshotFromState(QJsonObject root, QString* error = nullptr);

// ── Questions ────────────────────────────────────────────────────────────
// The profile `wanted` names (id, then name, case-insensitively), or the
// active one when `wanted` is empty. -1 when there is none.
int findProfile(const Snapshot& s, const QString& wanted);

struct TaskRef {
  int profile = -1;
  int task = -1;

  bool found() const {
    return profile >= 0 && task >= 0;
  }
};

// Every ambiguous task address, including an exact ID shared between profiles,
// requires a profile or an explicitly qualified address. preferred affects
// candidate order only. onlyProfile restricts the search to one profile.
TaskRef findTask(const Snapshot& s, const QString& query, int preferred, int onlyProfile = -1, QString* error = nullptr);

// What `heap now` reports, in this order: the task whose timer is running
// (the active profile first, then the others; the most recently started
// wins), else the task the checked-out `branch` names in the active profile,
// else nothing. Archived tasks never count.
struct NowResult {
  TaskRef ref;
  QString source;  // "timer" | "branch" | "" (nothing)
};

NowResult resolveNow(const Snapshot& s, const QString& branch, const QString& profile = QString(), const QString& worktree = {});

// The task a verb's id argument names. "." is the task the checked-out
// `branch` names in the active profile (APP-254), as `now` reads it; anything
// else goes through findTask. `error` says why nothing was found.
TaskRef resolveTaskArg(const Snapshot& s,
                       const QString& arg,
                       const QString& branch,
                       QString* error = nullptr,
                       const QString& profile = QString(),
                       const QString& worktree = {});

// A column's display name, or the id when the column is unknown.
QString statusName(const QVariantList& statuses, const QString& statusId);
// In Progress, or a column the user marked as "doing".
bool isDoingStatus(const QVariantList& statuses, const QString& statusId);
// The column `wanted` names (id, then name, case-insensitively), or "".
QString findStatus(const QVariantList& statuses, const QString& wanted);
// The column a finished task goes to: "done" when the board has it, else the
// last column.
QString doneStatus(const QVariantList& statuses);

// Unarchived tasks of `p` (only column `statusId` when given), in board order:
// by column, then by the manual rank within it.
QVector<int> listTasks(const ProfileData& p, const QString& statusId);
// What is on today's plate: unarchived, not done, and either in a "doing"
// column or scheduled or due on `today`. Overdue tasks are not among them.
QVector<int> todayTasks(const ProfileData& p, const QDate& today);
// Unarchived, not done, with a deadline (the effective one, APP-244) before
// `today`: shown above today's tasks (APP-254). Board order.
QVector<int> overdueTasks(const ProfileData& p, const QDate& today);

// ── Text ─────────────────────────────────────────────────────────────────
// A command line answer in the app's language (`ru` or English). `key` is one
// of the cli strings ("overdue", "today", "added", "sched", …); the key
// itself when unknown.
QString cliText(const QString& key, const QString& language);
// A date as the answers print it: "Mon 12 Oct" / "пн 12 окт.", with the time
// when it has one, and the year when it is not the year of `today`.
QString humanDate(const QDateTime& dt, bool hasTime, const QString& language, const QDate& today);
// Minutes as "2h", "1h 30m", "45m" (ru: "2ч", "1ч 30м", "45м").
QString humanMinutes(int minutes, const QString& language);
// Minutes in an estimate argument: "2h", "90m", "90", "1.5h", "1h30m", "~2ч"; 0 for
// "none"/"0"; -1 when it is not an estimate.
int parseEstimate(const QString& text);

// ── Output ───────────────────────────────────────────────────────────────
// The name the app shows a task by: a tracker card's key, else its id (A3-10).
QString shownKey(const Task& t);
QJsonObject taskJson(const ProfileData& p, const Task& t, const QDateTime& now);
// Aligned "ID  [Column]  P1  title  (due …)" lines, one per task.
QString taskLines(const ProfileData& p, const QVector<int>& rows);
// Expands {id} {title} {status} {priority} {profile} {source} {elapsed} in
// `format`; "{id} {title}" when `format` is empty.
QString formatNow(const QString& format, const ProfileData& p, const Task& t, const QString& source, const QDateTime& now);

// Answers a read-only verb (now, list, today) from `s`.
Response answer(const Snapshot& s, const Request& r, const QDateTime& now);

// The branch checked out in the git work tree containing `dir`: HEAD read
// straight from the repository (no git process — `heap now` runs in a shell
// prompt). "" outside a repository or on a detached HEAD.
QString branchAt(const QString& dir, QString* worktree = nullptr);

}  // namespace heap::cli
