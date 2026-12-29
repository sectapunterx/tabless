# Tabless from the terminal

Use `tabless` on macOS and Linux, or `tabless-cli.exe` on Windows.
To create a separate note, run `tabless note --new "Investigate build 42"`.
To [keep a log from a command](#capture-a-terminal-log), pipe its output to `tabless note --stdin`.

Note a task or check the current one without leaving the terminal. With Tabless open on the same data
directory, changes go through the running window. With it closed, Tabless reads and saves `state.json`
itself. Local queries read your own data.
[Git sync](#git-sync) contacts your configured remote. Focus sessions require a running window.

```sh
tabless add "fix login tomorrow 14:00 p1 #backend // check the refresh token"   # read like quick capture
tabless add "call vendor +Globex"   # +Profile adds it there (an explicit --profile wins)
tabless now                    # the task with a running timer, else the one your git branch names
tabless list --status prog     # also --profile <name>, --json
tabless today                  # overdue first, then in progress, scheduled or due today
tabless done APP-12
tabless open APP-12            # show it in the window (starts Tabless if it is closed)
tabless sched . tomorrow 14:00 # plan it for a day ("." = the task your git branch names); "none" clears
tabless due APP-12 fri         # its due date; on a tracker card it is your own date, the tracker keeps its own
tabless est . 1h30m            # the estimate; "none" clears
tabless someday APP-12         # park it (and "someday APP-12 off" to take it back)
tabless waits --json           # items waiting on you (PRs, threads, tickets)
tabless next --json            # next or ongoing meeting today (with join URL)
tabless timer start APP-12     # start / stop / status for the running timer
tabless est 'org/api#42' 30m --profile Team
tabless done id:PAY-81 --profile Team
tabless focus start APP-12     # run this with Tabless open
tabless log "Verified the fix" --profile Team   # appends to the active task
tabless seen "Redis timeout" --profile Team    # searches error signatures and literal text
tabless seen "Redis timeout" --profile Team --page 2 --json
tabless note "check staging"   # continue a recent note or start one
tabless note --new "Investigate build 42" --profile Work --json
tabless help
```

`now`, `status` and `log` prefer a running timer. If there is no timer, they
resolve the current branch in the profile and worktree from which you ran
the command. A task argument of `.` always uses that branch. The link you
chose in Tabless takes priority over a ticket key in the branch name.
If the link no longer matches the task or worktree, use an explicit ID.

## Choose the right checkout

Add your local working trees in **Settings → Git**. In the branch menu,
choose the checkout and look up a task by key, server, project or title.
**Select tree** changes the displayed context. **Link and open** records a
choice for this profile, working tree and branch on this machine. `Ctrl+Z`
can undo the link. A running timer keeps tracking its original task until you
stop it. Opening a repository or restarting the app does not move a ticket.

To create a branch, select a task and press `Ctrl+Alt+B` in Classic or
`C, B` in Vim. Check the working
tree, current branch, starting commit and proposed name. If the working tree
has local edits, review the warning before confirming. Cancelling leaves the
checkout as it was. Once Git has switched branches, use Git to switch back.

## Address a task or find an incident

Use `--profile` to restrict a command to a single profile. An unknown profile or
ambiguous task is an error (exit 2). Specify the full ticket key, tracker URL or
`id:<local-id>` from the candidate list. A scoped timer command cannot stop a timer
in another profile. The `seen` JSON field `line` counts from zero, with `-1` for
a title match. Human-readable line numbers count from one. The `basis` field
explains each match. Search is local, including personal notes on tracker cards.
The first page shows up to five matches. Use `--page N` to read the next
page with the same search and profile. Each JSON result includes its one-based
`position`, the total number of matches in `total` and the document location
in `location`. A page beyond the last result returns exit code 2.

`log` adds a timestamped entry to **Debug Log** on the active task. For tracker
cards it uses personal notes and leaves the server description unchanged.
`log --json` returns `logged: true` with the task, profile, section and link.
For long output, use `note --stdin` to keep a separate file.

## Choose the destination for a quick note

Within an hour of creating an unfiled note or adding a quick entry, `note`
can continue that note in the same profile, even when a different editor is
open. The note must still match the quick entry's label. Each new entry
renews the hour. Use `note --new "text"` to start a separate note and direct
subsequent entries there. Both commands print the saved title and link.
With `--json` the fields are `noteId`, `title`, `profile`, `link` and `saved`.

On Windows, run `tabless-cli.exe note --new "text"`. The separate
`note --stdin` command always creates its own log note and attachment.

## Capture a terminal log

```sh
./my_app --debug 2>&1 | tabless note --stdin --title my_app
tabless note --stdin --profile Work --json < build.log
```

`2>&1` includes stderr. When the input stream closes, Tabless saves one new note
such as `my_app · Oct 6, 15:15`. Without `--title` it uses the current directory
name. On Windows use `tabless-cli.exe`. A running window keeps the current
editor open. Click the save notification to open the note. With the window
closed, the terminal confirms the save and Linux can also show a desktop
notification. Notification preferences and quiet hours apply.

The complete stream is attached as `terminal.log`. The highlighted preview
uses up to 2,000 lines within 256 KiB. For longer runs it keeps both the start
and the final diagnostics. Very long lines are shortened in the preview.
`previewClipped` in the JSON reply indicates a partial or unavailable preview. Empty input and
streams over 100 MiB fail without creating a note. Logs can include secrets,
so filter sensitive output before capture. `--json` returns the note ID,
profile ID, title, byte count and attachment ID without echoing log contents.

The profile is selected when capture starts. Concurrent commands keep
separate streams even if you switch profiles before the run finishes.
If saving fails after capture, look for the path to `terminal.log` in the
error message. Check the target profile before retrying an unconfirmed save.
Use that file as input to `note --stdin --profile <id>` and delete the recovery
copy after verification. Killing the process before EOF can leave partial
bytes under `.stdin-*/terminal.log` in the data directory. They are never imported
automatically. A pipe reaching EOF cannot tell Tabless whether the producer
succeeded. Check the producer's exit status separately.

Prefer the returned links. For example, `tabless://task/APP-112?profile=work`
or `tabless://note/<id>?profile=work&line=517`. Link line numbers count from one.
`seen` opens Docs results at `tabless://doc/<id>?profile=work&line=3`.
Task links from `seen` and `log` identify the matching field, for example
`tabless://task/APP-112?profile=work&section=localNotes&line=9`. Lines are
relative to that field (`description` or `localNotes`).
An ambiguous legacy link without a profile cannot select a destination.
`tabless://capture?text=...`, `tabless://companion` and `tabless://today`
also open in the running window.

## Show the current task in a shell prompt

`tabless now` prints nothing and exits 0 when there is no current task, so it fits a shell prompt.
`--format` takes `{id} {key} {title} {status} {priority} {profile} {source} {elapsed}`:

```toml
# starship.toml
[custom.tabless]
command = "tabless now --format '{id} {title}'"
when = true
format = "[$output]($style) "
```

```sh
# bash / zsh
PS1='$(tabless now --format "[{id}] ")'"$PS1"
```

More prompts, all reading the same line. Each one shows nothing when there is no current task.

```fish
# fish — ~/.config/fish/functions/fish_right_prompt.fish
function fish_right_prompt
    tabless now --format '{id} {title}'
end
```

```zsh
# powerlevel10k — in ~/.p10k.zsh, then add `tabless` to POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS
function prompt_tabless() {
  local t=$(tabless now --format '{id} {title}')
  [[ -n $t ]] && p10k segment -f 208 -t "$t"
}
```

```json
// oh-my-posh — a segment in your theme's blocks
{
  "type": "command",
  "style": "plain",
  "foreground": "#f2a65a",
  "properties": {
    "shell": "bash",
    "command": "tabless now --format '{id} {title}'"
  }
}
```

```tmux
# tmux — the status bar, refreshed every 15 s
set -g status-interval 15
set -g status-right '#(tabless now --format "{id} {title}") %H:%M'
```

```powershell
# PowerShell — in $PROFILE; tabless-cli answers `now` itself, fast enough for every prompt
function prompt {
  $t = tabless-cli now --format '[{id}] '
  "$t" + "PS $($executionContext.SessionState.Path.CurrentLocation)> "
}
```

`{title}` can be long in a prompt; `{id}` alone is the short form.

Exit codes are `0` for success, `1` for invalid arguments, `2` for a missing or ambiguous
target or result page, and `3` for a data or communication error. `--data-dir` and
`HEAP_DATA_DIR` work as for the app.

**Windows:** in cmd and PowerShell use `tabless-cli` (it sits next to `tabless.exe`): the app itself is a
windowed program, so those shells neither wait for it nor see its output. `tabless-cli` answers `now`,
`list` and `today` itself, fast enough for a prompt, and passes the rest to `tabless.exe`. Add the install
folder to `PATH`, and `Set-Alias tabless tabless-cli` in your PowerShell profile if you like the short name.
In git-bash plain `tabless` works too.


## Git sync

`tabless sync` waits for the configured private Git sync to finish. It covers
**all profiles**, notes, Docs, drafts, contacts, calendar data and optionally
attachment files. The command rejects `--profile`. Check the repository and
attachment setting in **Settings → Data → Git sync between machines**.

If the scope still needs review, the command stops before starting a transfer.
Review it in the app, or run `tabless sync --all-profiles` to approve all
profile records and calendar entries **for that invocation only**. Records
include file names and references. Transferring the files themselves requires
prior approval in Settings for this repository and these profiles.
The option leaves automatic sync unchanged. A script that supplies the flag on every run will also
authorize newly created profiles. Use plain `tabless sync --json` to have
the script stop and request a new review after a change.

Conflicts require a choice in the app before the next sync. Skipped files
produce exit code 3 even when the records synced. With `--json`, check
`filesSkipped` and `attachmentReviewRequired` to see how many files were
skipped and whether file access still needs approval.
See the [data guide](DATA.md#sync-all-profiles-with-a-private-git-repository).
