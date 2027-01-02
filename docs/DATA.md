# Data, backups and moving your work

Tabless keeps your workspace on this computer. You can work without a
Tabless account or server. Choose what you want to recover or transfer.

| Goal | Use |
| --- | --- |
| Recover one item or compare snapshots | [Time machine](#time-machine) |
| Replace the saved workspace and settings | [Automatic backups](#automatic-backups) |
| Transfer one profile | [JSON export and import](#move-one-profile-between-machines) |
| Work with Markdown on disk | [Linked Markdown files](#watch-a-markdown-file) |
| Share all profiles between your devices | [Private Git sync](#sync-all-profiles-with-a-private-git-repository) |

## Where your data lives

Open **Settings → About → Storage** for the current data folder. The
default location uses `QStandardPaths::AppDataLocation`.

| OS | Typical path |
|----|--------------|
| Windows | `%APPDATA%\Tabless\Tabless\state.json` |
| macOS | `~/Library/Application Support/Tabless/Tabless/state.json` |
| Linux | `~/.local/share/Tabless/Tabless/state.json` |

`state.json` holds profiles, tasks, people, columns, Docs, notes, calendar
events and settings. The data folder also contains files such as
`inbox.json`, `ticket-comments.json`, reminder history, backups, logs and
the attachment store. Treat the whole folder as private. Standard release
builds keep new sign-in credentials in the
[system keychain](INTEGRATIONS.md#where-secrets-live).

`work-places.ini` remembers up to 64 places per profile on this device.
It stores item IDs, positions, timestamps and fingerprints used to check
whether a document, review or build has changed. It does not contain a
second copy of note text, replies, diffs or logs. With Tabless closed,
removing this file clears these shortcuts and the comparison with your
last visit. Your documents, drafts and review reading history stay intact.

For a complete local copy, quit Tabless, including its tray process, and
back up the entire data folder. Separately back up original Markdown files
and repositories outside it. You may need to sign in again on another
computer.

On first launch, Tabless can copy a previous installation’s data into
its current location. Close the older app first. Keep the original until
you have checked the copy. A folder selected with `--data-dir` or
`HEAP_DATA_DIR` is used directly.

### Attachments

Tabless stores attached files in `attachments/` beside `state.json`.
Each ID uses the first 32 hex digits of the file’s SHA-256 and its file
extension. Reusing the same ID shares one stored copy. The per-file
limit is 100 MiB. Select the file itself instead of a shortcut or link.

A task can list files in `attachments` with an ID, name, size and MIME
type. Markdown in a note, page or task links a file as
`[trace.log](attachments/<id>)` or `![shot.png](attachments/<id>)`.
Removing a reference leaves the stored copy in place. If the file is
missing, the task can still show its original name and size.

Use **Settings → Data → Unused attachments** to review and confirm
cleanup. Tabless checks profiles, live editors, undo and redo history,
backups and Time Machine snapshots. A file needed for recovery can stay
in use after you remove the last visible link. If work changed during the
scan or a recovery file could not be read, fix the problem and scan again.

**Backups and snapshots contain references only.** Keep `attachments/`
with them. A JSON profile export can include files within the
[export limit](#move-one-profile-between-machines).

### What you keep on top of a tracker issue (`local`)

A tracker refresh preserves your local notes, checklist, personal
priority and deadline, tags, related links, reminders and drafts.
The tracker’s own values stay available on the task. Planning uses your
overrides first. Clearing an override falls back to the tracker’s value.

`Task.local` also carries recorded sessions and worklog receipts.
Taking the tracker’s title or description during conflict resolution
keeps your previous text in the task’s notes. A personal note or draft
can travel in a profile export or Git sync. Sending content to a tracker
requires a separate action. See [ADR 0001](adr/0001-task-local-layer.md).

### Saved views

A profile’s `savedViews` list stores each view’s name, ID, query, priority
filters, sort, archived and completed-item options and destination.
Views travel with the profile. A new personal profile starts without
saved views. The example profile includes sample views.

Tabless also remembers the current search, priorities, sort, list grouping,
archive and timeline toggles and selected saved view separately for each
profile. An older shared filter is assigned to the profile active during
migration. Saved queries are evaluated against the current columns. Review
a query if it refers to a column you removed.

### Reminders and drafts

`reminders.json`, next to `state.json`, records recently delivered reminders
for three days. Removing it can bring reminders back after a restart.
`snoozes.json` holds the destination, title, body and next delivery time of
each snooze. Treat it as private. New entries use UTC so a time zone change
preserves the intended delay. A snoozed task due during quiet hours stays
pending across a restart. Meetings and the scheduled standup can still alert
during quiet hours.

Quick Capture keeps an unfinished draft under the profile where you started
it. When reviewing pasted lines, put the text cursor on a timed task and
press **Ctrl+M** to include a meeting. **Esc** keeps these choices for the
same destinations. Reopen the draft to check the times before saving.

### Calendar data and time blocks

A meeting can use local wall time or store a time zone in `tz`.
For a named zone such as `America/New_York`, Tabless converts each
occurrence on its own date to account for daylight saving time.
A fixed offset such as `UTC-05:00` stays fixed. `reminderMinutes` uses
`-1` for the notification default, `-2` for no alert and other supported
values for minutes before the event.

A task keeps its estimate in `estimateMinutes`. Moving or resizing a calendar
block changes the scheduled time and `scheduledMinutes`. A zero duration on
an older timed task uses the existing estimate or the calendar default until
a duration is set. Logged work comes from the task timer and work sessions.
Removing the block keeps the estimate, the deadline and logged work.

A meeting can contain names, addresses, notes, a location, a conference link,
an organizer and invitation metadata. Treat state files, backups and exports
as private. On ICS import Tabless previews changes for the active profile.
An event UID identifies the series. The original occurrence identifies an
exception, even if it was moved. Tabless retains cancellations and sequence
numbers so an older invitation cannot bring a cancelled date back to life.
Import accepts invitations and cancellations, including a cancellation
identified by the calendar's `METHOD:CANCEL` alone. Responses and counterproposals
cannot replace a meeting. If an occurrence identifier is invalid or requests
a change to this and all future occurrences, the preview flags the series and
leaves it unchanged.

The export dialog starts with local meetings for this profile in the
selected month. A date range exports individual occurrences. To keep repeat
rules and exceptions, select the whole calendar. Other profiles and each
subscription require explicit selection. By default Tabless removes
participants, notes, locations, reminders and links, replaces source IDs and
masks addresses and URLs it recognizes in titles. **Check the titles before
sharing.** They can contain project or customer names. Including details can
also expose invitation addresses and private conference links.

### Connected calendars and reminders

In **Settings → Calendar**, sources are shared across profiles. An ICS feed
URL may grant access to the whole calendar. Tabless keeps it in the secret
store under `calsub/<id>`. For CalDAV, `calendars.subscriptions` contains
the server URL and username. The password goes in the same secret store.
Authentication requires HTTPS or loopback. Discovery stays within the
original scheme, host and port.

Subscription meetings are cached separately from local meetings. The
`calendarReads` entry in `state.json` records the last successful read and,
for bounded sources, its date range. It also stores personal alert overrides
by occurrence on this device. Removing a source clears its cached meetings
and local overrides. Enabling calendar changes lasts for this session and
profile only. See [calendar actions](INTEGRATIONS.md#calendars).
An incomplete download or an invitation message keeps the previous snapshot
and shows a read error. A complete empty calendar clears that source's meetings.

Outlook supplies your response to an invitation. For ICS and CalDAV, enter
your invitation addresses in **Settings → Calendar → My addresses**.
A CalDAV login that is an email address can also match a guest. An event
may carry `response` with `accepted`, `tentative`, `declined` or
`needsAction`. **Hide meetings I declined** is on by default. Declined
meetings take no time in availability and never trigger alerts, even when
visible. Events marked free also leave that time available.

### Network settings

**Settings → Network** configures the app’s network requests, including
tracker and calendar reads and update checks. Changes take effect without
restarting. External programs such as Git and the system browser can use
their own proxy and certificate settings.

- The system proxy is the default. Choose a direct connection or set a
  manual proxy if your organization requires it. Loopback traffic bypasses
  the proxy. The manual exclusion list includes subdomains. An incomplete
  manual proxy blocks other requests until corrected.
- A PEM file adds certificate authorities to the system roots used by
  Tabless. A PKCS#12 bundle supplies a client certificate. The credential
  store holds the proxy and certificate passwords.
- If certificate validation fails, review the host, issuer and SHA-256
  fingerprint with your administrator. A trust exception applies to the
  selected certificate on that host. A replacement needs a new review.

### Disable background update checks

Use `tabless --no-update-check` or set `TABLESS_NO_UPDATE_CHECK=1` before
launching the first window. This also covers the first launch after installing.
A manual check remains available in Settings → About. Opening About by itself
does not fetch preview builds. The flag leaves configured trackers, calendars
and user-initiated network actions available.

### Check network access

1. Start monitoring before launch so you can see short connections. On
   Windows, [TCPView](https://learn.microsoft.com/en-us/sysinternals/downloads/tcpview)
   shows each process and its remote endpoints. A snapshot can miss a short
   request. Use your organisation’s approved network logs for a complete record.
2. Use a new, empty directory you can write to. From the application folder
   on Linux, run `./tabless --data-dir "$HOME/check-offline" --no-update-check`.
   In PowerShell on Windows use
   `.\tabless.exe --data-dir "$env:TEMP\check-offline" --no-update-check`.
   On macOS use the executable inside the app bundle.
   The test copy starts without your accounts. Create a task and write a note.
3. If you want to check the updater, quit that copy and repeat with the same
   directory, omitting `--no-update-check`. The app checks GitHub for a release.
   Compare the destinations before and after each optional connection.
   Include child processes such as Git, `gh` and `glab` when testing repositories.

Tracker permissions start read-only in Tabless. A token can have broader
permissions at its issuer. Check the scopes there too. See
[where secrets live](INTEGRATIONS.md#where-secrets-live) for the OS keychain,
temporary sessions and migration from earlier versions.

### Using a different directory

`--data-dir <dir>` redirects local data such as `state.json`, attachments,
backups and logs. New sign-ins stay in memory until you quit. This run does
not open the regular profile's keychain.

```bash
tabless --data-dir /path/to/throwaway-profile
```

Use `HEAP_DATA_DIR` to redirect a whole shell. The command-line flag
takes precedence. Use a fresh folder when trying a build or reproducing
a problem. Run `tabless --help` for the available options.

`tabless --smoke --data-dir <dir>` uses a temporary folder and attempts
to copy only the supplied `state.json` into it. The source file stays
unchanged. Check stderr and `<dir>/logs/smoke.log` for results. This
checks the application startup path. Verify your attachment files and
external connections separately.

### One running copy per data folder

A folder’s `tabless.lock` protects it from simultaneous application
instances. Launching Tabless again with the same folder normally brings
the existing window to the front. Use a different `--data-dir` to run a
separate workspace alongside it.

### Performance diagnostics and bug reports

If an action feels slow, open **Settings → About → Logs → Diagnostics…**.
Start a recording, repeat the action and stop it from the sidebar or the
same dialog. Check the slowest operations before deciding whether to save
a JSON report. Tabless keeps the last 4,096 events in memory, counts any
earlier events it had to drop and stops automatically after ten minutes.
Clearing a recording or quitting discards the in-memory copy. A file you
saved stays where you put it.

The report contains fixed operation names, elapsed times, counts and
result codes, including HTTP status and Qt network error numbers. It also
identifies the Tabless version, Qt version and operating system family.
It excludes request URLs, headers, response bodies, file paths, project
and account names, ticket IDs, note text and clipboard contents. Recording
is off by default. Tabless never uploads this file or attaches it to an
issue automatically.

**Open logs folder** opens `logs/technical/` under the data folder.
`tabless.log` records technical event codes, severity and UTC time. It
rotates at 1 MiB and retains up to five older files. Under load the
bounded queue reports dropped messages. The issue form can include a
short technical excerpt from this session and the recovery journal.
Review the preview, including anything you type, before opening GitHub.

Logs from older versions outside `logs/technical/` may contain private
information. Do not share the entire data folder. Logs you deliberately
paste, pipe or import into notes are your own documents and stay separate
from diagnostics.

### When state.json can't be used

Check the storage banner before continuing. Recovery details are recorded
in `logs/technical/recovery.log`.

- **Locked or unreadable.** After a short retry period Tabless opens a
  read-only session with the newest usable backup or an empty workspace.
  It retries automatically. You can also choose **Retry**. Changes made in
  this read-only session will disappear on reload.
- **Damaged.** Tabless keeps a copy as `state.corrupt-<time>.json` and
  loads the newest usable backup. Check the recovery message for the files
  involved. Work after that backup may be missing. Without a usable backup,
  Tabless starts with an empty workspace. If it cannot set the damaged
  file aside, the session stays read-only.
- **Newer schema.** Update Tabless to edit the file. The older build
  opens it read-only.
- **Save failed.** Keep the app open. Your latest changes are in memory.
  Check free space and write access, then choose **Retry**. Automatic
  retries start after 2, 5 and 15 seconds and continue at 30-second
  intervals.

## Automatic backups

**Settings → Data → Auto backup** controls copies of `state.json` in
`backups/`. Choose hourly, daily (default) or weekly. On a save when a
backup is due, Tabless copies the previous state. It keeps up to 20
rotating copies and five separate pre-restore copies. Pre-migration copies
are outside this rotation.

To restore a backup, expand the additional options in **Settings → Data**,
check the timestamp and file name, choose **Restore** and confirm. This
replaces the workspace and saved settings. Tabless first saves outstanding
edits and copies the current file to a `-prerestore` backup. If that copy
fails, the restore stops. Undo history does not carry over. Check your
connections and review Git sync before resuming automatic transfers.

## Time machine

Open **Settings → Data → Backups → Time machine** or use **Ctrl+K** and
search for **Time machine**. These compressed snapshots live under
`history/`. Adjust frequency and retention in **Settings → Safety net →
Snapshots**. By default Tabless takes at most one automatic snapshot per
hour after a successful save, keeps hourly history for two days and then
one snapshot per day for up to 30 days. The default size budget is
200 MiB. The newest snapshot and latest pre-restore snapshot are protected.

1. Choose a date and compare it with the current workspace.
2. Select **Review individual records** and search by title, key or
   profile. Restore an available task, note, page, contact or meeting.
   To recover a deleted profile, choose **Restore as copy**.
3. For a full rollback, check the records that will disappear before
   choosing **Restore this version**. A full snapshot restore keeps current
   app settings and saves a recovery snapshot first. It resets the
   approval for automatic Git sync.

A full restore closes archived running timers at the capture time when
available. Restoring a note does not write an older version back to its
linked Markdown file. If the data changed during review, compare it again.

## Move one profile between machines

On the source computer, select the profile, then choose **Settings → Data
→ Export → The profile as JSON**. The file includes this profile’s work,
drafts, local calendar events and eligible attachments. Keep it private.
On the destination computer, select **Settings → Data → Import from JSON**.
Review the destination and omitted files before confirming.

- **As a new profile** keeps the original profile separate.
- **Add to** inserts missing entries in the selected profile. Existing
  entries with matching IDs keep their current contents. Use a new profile
  if you need to compare versions. A changed file or destination requires
  a fresh review.

The preview counts pages, links, snippets, contacts, events and attachments.
The catalogue keeps your local label when the incoming URL already exists.
A running timer in an archive becomes a stopped timer at the export time.
If the archive has no export date, only previously recorded sessions carry over.
Importing a copy does not stop the original timer.

If an existing ID would attach an imported task, page or meeting to a
different local item, the preview offers a separate profile. A moved meeting
whose series is missing in the file becomes a standalone event. Check the
reported count before continuing.

Tabless reassigns conflicting local task IDs from another profile and updates
their references during import. The visible issue key can occur on different
tracker sites. Verify the source and profile when following a key.

The export embeds up to **64 MiB total** of attachment contents before
base64 encoding. If the available files exceed that limit, the JSON still
contains your work and references but omits all file contents. Missing or
damaged files are also reported. Check `attachmentsOmitted` and the import
preview. Transfer the relevant files from `attachments/` separately if
necessary. During import Tabless computes IDs from the file contents and
updates the references.

For notes alone choose **Settings → Data → Export → Notes as Markdown**.
The export creates a new folder and copies linked files under
`attachments/`. Importing that folder resolves supported relative Markdown
links to files inside the folder. Links to other notes, the web or files
outside the folder stay as written.

## Watch a Markdown file

Import a Markdown folder in Notes and review the relative paths. All readable
Markdown files are selected initially. Search by file name or subfolder
(for example, `Work/API/`). Searching only filters the list. Use **Only matches**
to replace your selection, **Add matches** or **Remove matches** to change it,
or toggle individual rows with a click or Space. **Select all** and **Clear all**
apply to the whole folder. Check the selected count on **Import** before confirming.

Tabless imports the checked notes and their linked attachments. Files shared
by several notes count once. Unchecked files stay on disk and previously
imported notes keep their edits. If you ask for checklist tasks, only new
notes contribute tasks. The folder is checked again before import, so changes
on disk can require another review. Undo reverses the import in one step.

If you moved a previously imported folder, choose its old location in the
preview to relink all matching files together. For a separate copy or a subset,
leave **Import as a separate folder** selected. A scan covers up to 12 directory
levels, 20,000 files, 4 MiB per Markdown file and 256 MiB of Markdown in total.
Check the skipped files in the preview.

Open **Linked .md** on an imported note. **Watch file** lets Tabless
reload disk changes. If file notifications are unavailable, it checks
again after a minute. **Save to file** requires confirmation and leaves a
backup. If both versions changed, compare them using **Previous change**
and **Next change**. **Keep both** loads the disk version into the linked
note and puts your local edits in a separate note. The file stays intact.
You can undo a reload. For a file moved within the original folder tree,
use **Locate file**.

## Sync all profiles with a private Git repository

Git sync is optional. Every computer needs Git and access to a dedicated
private repository. Use a destination approved for **all** the data in your
profiles. To transfer a single work profile, use profile export instead.

1. Go to **Settings → Data → Git sync between machines**. Enter an SSH or
   HTTPS address or a local bare repository path. Use SSH or a Git credential
   manager for authentication. Start with an empty repository or an existing
   Tabless sync repository on `main` or `master`.
2. **Test connection** checks remote references. It does not publish your
   profiles or establish that your account can push.
3. Choose whether to sync attachment files. This is off by default. Names
   and references in your content can still appear in Git.
4. Choose **Sync now**. Review the destination, profile list and attachment
   choice before the first transfer. The repository receives one JSON file
   per profile under `profiles/` and an `events.json` calendar. This includes
   tasks, drafts, notes, pages, saved views, contacts and history. Treat
   everything you write or paste into the app as part of this data.
5. On another computer, update Tabless to the same version and repeat setup.
   Keep the first device's local data until you verify the result there.
   **Auto-sync** runs every ten minutes while the app is open.

Running timers stay on the device where you started them. Stop the timer there
and sync to share the completed session. If the other computer removed or
replaced the task, stop the timer before retrying sync. You can then review
the deletion alongside your recorded time.

As of 0.14.1 the complete notebook and Docs are included. Previous automatic
permissions pause until you review this scope. Adding, removing or replacing a
profile, restoring a backup or changing the attachment setting also requires
review. Changing the repository turns off automatic transfers and attachments. A manual sync does not resume a paused
schedule. Turning file sync off leaves existing copies on disk and in Git.

Tabless compares both copies with the last common version. If the same field
changed on both computers, inspect the two values in Settings, choose a
version for each conflict and sync again. When two new local tasks share an
ID, Git sync shows both tasks and their profiles. To keep both, switch to
the indicated profile, choose **Change local ID** and sync again.
If you edit during a sync, keep your changes on this computer and sync again to reconcile them. Check for
missing files on the source device if the result reports skipped attachments.
For scripts see [Git sync from the command line](CLI.md#git-sync).

Two devices can create independent profiles with the same ID. When their
creation dates differ, Git sync asks whether to keep them separate or combine
their records. **Keep separate** keeps local connections on their current
profile. The two profiles can have different IDs on each device. On a new
device, choose **Use Git profile** to replace the empty default with the
existing profile. Review any remaining conflicts, then sync again.

## File format versions

The current `state.json` schema is **12**. When upgrading an older file,
Tabless attempts to keep `backups/state-premigration-v<N>-<time>.json`.
A build can only recognize a newer format by its schema number. Keep a
full backup before switching versions.

| Schema | Introduced in | Change |
| --- | --- | --- |
| 10 | 0.5.3 | Separate time flags for deadlines and scheduled work, plus distinct manual ranks |
| 11 | 0.5.4 | Attachment references on tasks and saved views on profiles |
| 12 | 0.8.0 | Personal task layer, migration of earlier tracker edits and conversion of positive timer totals into undated sessions |

See [the migration decision](adr/0001-task-local-layer.md) and
[release fixtures](../tests/fixtures/state/README.md).
