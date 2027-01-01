# Keyboard reference

Choose a keymap in **Settings → Keys**.

- **Classic** is the default for new profiles on a fresh install. Use arrows, `Enter`, `Del`,
  `F2`, `Home`, `End` and shortcuts with `Ctrl` or `Alt`. See [Classic keymap](#classic-keymap).
- **Vim** adds `h j k l`, sequences starting with `g`, `y`, `z` or `c` and single-letter actions.
  Existing installations retain their choice. After the Classic table, single-letter sequences
  in this guide refer to the Vim preset unless a section specifies otherwise.

The arrows, `Enter`, `Esc`, `Del` and `Space` work in both. A key you gave an
action yourself stays when you switch; a default of the other keymap that it
holds steps aside, and **Reset** gives back the key of the keymap that is on.

Open the shortcut reference with `?` or `Ctrl+/`. Search by action or key.
Use the arrow keys or `PgUp` and `PgDown` to scroll while the search field
has focus. In Vim, `Ctrl+U` and `Ctrl+D` move half a page.

Open **Settings → Keys** from the foot of the reference. You can also find
an action directly in Settings by its English or Russian name, a key such
as `F2`, a shortcut such as `Ctrl+K` or a sequence such as `g b`.

1. Choose the primary or alternate shortcut and press `Enter`.
2. Press the new key or chord. To record a sequence, press both keys in
   order. There is no time limit between them.
3. Press `Enter` to apply the change. If another action owns this key,
   review its name before confirming the reassignment. You can choose
   another key or press `Esc` to leave the existing bindings intact.

During recording, `Backspace` lets you start over and `Delete` removes the
binding. Reserved keys and conflicting sequence prefixes show the reason
they cannot be used. You can reset one action or confirm **Reset all**.
Menus, shortcut hints and **Search and commands** use the same assignments.

## Classic keymap

| Action | Classic |
|--------|---------|
| Move the cursor | `↑` `↓` `←` `→` (`Down`, `Up`); first / last `Home` / `End`; a page `PgUp` / `PgDown` |
| Open | `Enter` |
| Mark | `Space`; grow the selection `Shift+↑` / `Shift+↓` |
| Done | `Ctrl+D` |
| Rename / open the task | `F2` |
| New task below / above | `Ins` / `Shift+Ins` (or `Ctrl+N`) |
| When / due | `Ctrl+Shift+S` / `Ctrl+Shift+D` |
| Priority P0…P3 | `Alt+1`, `Alt+2`, `Alt+3`, `Alt+4` |
| Timer | `Ctrl+T` |
| Estimate of the open task (in its document) | `Alt+E` |
| Preview dependencies on the board | Hold `Alt` over a card or with the board cursor on it. Click a node to keep the map open, or release `Alt` to hide it. |
| Copy id / branch / link | `Ctrl+Shift+C` / `Ctrl+Shift+G` / `Ctrl+Shift+Y` |
| Create a branch | `Ctrl+Alt+B` |
| The card's failed CI: jobs and the log's end | `Ctrl+Alt+I` |
| Whom the merge request waits on → Who to message | `Ctrl+Alt+P` |
| Move to another profile | `Ctrl+Alt+M` |
| Open in the tracker | `Ctrl+Shift+O` |
| Card menu | `Shift+F10` or `Menu` |
| Archive | `Ctrl+E` |
| Fold the column | `Alt+F` |
| Move the card | `Ctrl+Up`, `Ctrl+Down`, `Ctrl+Left`, `Ctrl+Right` |
| Move the column (on its header) | `Ctrl+Shift+Left` / `Ctrl+Shift+Right` |
| Delete | `Del` (selected tasks or the selected item in Notes or Docs) |
| Delete the block in a document | `Ctrl+Shift+K` |
| Board / List / Calendar / Docs | `Alt+B` / `Alt+L` / `Alt+C` / `Alt+D` |
| Day / week / month | `Alt+Shift+D` / `Alt+Shift+W` / `Alt+Shift+M` |
| Back to today | `Alt+T`; on the Calendar's grid also `T` |
| Previous / next period on the Calendar's grid (as on its ‹ › buttons) | `P` / `N`, or `[` / `]` |
| A day back / forward | `Ctrl+Alt+Left` / `Ctrl+Alt+Right` |
| Go to a date | `Ctrl+G` |
| Block longer / shorter | `Ctrl+Shift+Down` / `Ctrl+Shift+Up` |
| Back / forward | `Alt+Left` / `Alt+Right` |
| Week recap | `Alt+R` |
| Period retrospective & Brag Doc | `Alt+Y` |
| Show all commands | `F1` |
| Redo | `Ctrl+Y` or `Ctrl+Shift+Z` |

Everything else (`Ctrl+K`, `Ctrl+N`, `Ctrl+1`…`Ctrl+9` — Today, Tasks, Notes, Calendar, Docs, then My views — `/`, `?`, `[` / `]`,
`F6`, the profile and zoom keys) is the same in both keymaps.

## How the keys read

- **Single letters act on the task under the cursor**, and only while the
  focus is in the content — never in a text field, a dialog or a menu. Chords
  with `Ctrl` work everywhere outside a modal.
- **Case is Vim's**: `d` and `Shift D` are different keys. A lowercase letter
  is pressed without Shift; Shift is written as a word.
- **Prefixes**: `g` (go), `y` (copy), `z` (view), `c` (create) wait a second
  for their second key; a bar at the bottom shows what can follow, `Esc`
  cancels, and a prefix with nothing after it does nothing.
  A letter that is also the start of a sequence live where you are is only
  that start: `d` in the task document, where `d d` deletes the block, does
  nothing on its own or before another key — a slow `d d` never closes the
  task. Everywhere `d d` means nothing, `d` is Done at once.
- **Physical keys**: keys are read by their place on the keyboard, so they work
  the same in the Russian layout (`g b` is `п и`, `Ctrl+K` is `Ctrl+Л`).
- Not a Vim emulator: no counts, no operators with motions, no registers.
  Pressing `d` twice within half a second (the `dd` habit) does not take Done
  back.

## Who gets a key

Keys go to the innermost thing that holds the keyboard:

- `Esc` closes a menu, dialog, the task document or **Search and commands** first. A
  selection and the board cursor are let go of last. In the filter line `Esc`
  clears the text, and a second `Esc` (or `Enter`) hands the keyboard back to
  the view.
- The view keys (letters, arrows, `Enter`, `Esc`, `Del`, `Ctrl+A`) stand down
  while a text field, dialog, popup, menu or inline rename has focus, and while
  a control outside the view that you reached with `Tab` has it — press `Esc`
  there to give the keyboard back to the view.
- The global shortcuts stand down behind a modal — the task or event editor,
  **Search and commands**, a capture popup, the welcome tour, a confirmation.

## Global

Quick capture, the mini-panel and developer utilities work outside the main window while
Tabless is running and the operating system grants the shortcut. Close to the tray to keep
those bindings active when a tray is available. If another app owns a key, change the
binding in **Settings → Keys**. Other commands in this table work inside Tabless.

| Action | Default |
|--------|---------|
| Search and commands | `Ctrl+K` or `Ctrl+P` |
| Show all commands | `:` |
| Section filter | `/`, `Ctrl+F` or `Ctrl+L` |
| New task (in Notes: a new note) | `Ctrl+N` |
| Quick-capture task | `Ctrl+Shift+Space` |
| Quick-capture note | `Ctrl+Shift+N` |
| Mini-panel | `Ctrl+Alt+Space` |
| Dev utilities | `Ctrl+Alt+U` |
| Quit Tabless, including background capture | `Ctrl+Q` |
| Switch profile (`profile.open`) | Assign a shortcut in Settings → Keys |
| Preview an issue report (`app.report`) | Assign a shortcut in Settings → Keys |
| Undo | `U` or `Ctrl+Z` (not while a dialog is open; in a text field `Ctrl+Z` undoes the typing) |
| Redo | `Ctrl+R` or `Ctrl+Shift+Z` |
| Cheat sheet | `?` or `Ctrl+/` |
| Settings | `Ctrl+,` |
| Toggle light / dark | `Ctrl+Shift+T` |
| Workspace Studio (customize layout) | `Ctrl+Alt+C` |
| New contact | `Ctrl+Shift+U` |
| Event log | `Ctrl+Shift+L` |

## Editing screens

Choose **Edit screens** beside **Screens** or press `Ctrl+Alt+C` to edit the workspace. The **+** button starts a blank screen. You can save it empty or add widgets from the catalog. Each copy of a widget has its own settings.

To change one of the five built-in screens, open it in edit mode and choose **Use widgets**. **Restore original** switches back and keeps the widget layout for later. **Open original** outside edit mode shows the built-in view temporarily. Select the screen in the sidebar to return.

| With a widget selected on the canvas | Key |
|---|---|
| Move | Arrow keys |
| Resize | `Shift` + arrow keys |
| Duplicate | `Ctrl+D` |
| Remove | `Delete` or `Backspace` |
| Drag without snapping | Hold `Alt` |

**Save** applies the changes. **Cancel** discards the workspace draft.

## Go to — g

| Where | Default |
|--------|---------|
| Today | `G, T` or `Ctrl+1` |
| Tasks, on the last lens | `Ctrl+2` |
| Tasks · Board | `G, B` |
| Tasks · List | `G, L` |
| Notes | `G, N` or `Ctrl+3` |
| Calendar (on the zoom left last) | `Ctrl+4` or `G, C` |
| Docs | `Ctrl+5` or `G, D` |
| The week's summary | `G, W` |
| Period retrospective & Brag Doc | `G, Y` |
| My view 1 … 9 | `G, 1` `G, 2` `G, 3` `G, 4` `G, 5` `G, 6` `G, 7` `G, 8` `G, 9`; also `Ctrl+6` `Ctrl+7` `Ctrl+8` `Ctrl+9` for the first four |
| Open the task in its tracker | `G, X` |
| Back / forward through where you have been | `Ctrl+O` / `Ctrl+I` |

The archive has no key of its own (it is the `is:archived` filter) and can be
given one.

## Search and commands

Open **Search and commands** and press `Enter` on a **Continue** result
to resume an edit. Type `drafts` or `черновики` to find unfinished replies
and quick captures in the active profile. Use `has:draft` to filter tasks
with drafts. Opening a result never sends a reply.

`Ctrl+K` opens it, `Ctrl+K` again closes it. What you type is read in the
language quick capture speaks: `p0` … `p3` priority, `until fri` / `до пт`
a due date, `#label`, a column by the start of a word (`block`, `заблок`),
`APP-101` a task by ID, `>` commands only. A finished condition becomes a chip
(`Backspace` on an empty line takes the last one back); `Tab` makes a chip of
the word still being typed. The syntax card beside the results can be hidden.

Use the same field names as in Tasks to combine filters. For example,
`remote:"On Hold" OR (priority:P0 AND due:today)` finds tickets on hold
plus urgent tasks due today. You can also type `status = "On Hold"` for
a tracker status. The complete expression stays editable in one field.
`Ctrl+Enter` shows that query in Tasks without also applying a previous
view's priority filter. `Ctrl+S` lets you save the query without leaving
the current view.

Bulk actions are available only for a complete result set. If a sync
changes the matching tasks, Tabless refreshes the list so you can check
the new selection before acting.

The results include the tasks found (fifty, then "more — show as a list";
archived ones last), what to do with them (*Mark done*, *Unblock*), what to do
with this filter (*Save as view*, *Open as board*, *Open as list*), the task the
cursor was on, the commands, then notes, docs and people. Nothing found offers
to create the task.

| Action | Key |
|---|---|
| Next / previous result | `↓` / `↑` |
| Next / previous page of text or error matches | `Ctrl+PgDown` / `Ctrl+PgUp` |
| Run | `Enter` |
| Everything found as a list in Tasks | `Ctrl+Enter` |
| Save the filter as a view | `Ctrl+S` |
| Take the hint | `Tab` |
| Close | `Esc` |

### Find an earlier incident

Type `seen connection refused` or `было: connection refused`. This searches
notes, Docs pages, task descriptions and personal task notes across profiles.
Use `Enter` on a match to open its profile and jump to the source. A title
match opens the document. The counter covers every matching document or task
section. Each page contains up to 20 results.

Pasting an error into **Search and commands** can also show three suggested
matches. Choose **Show all matches in error memory** to page through the rest.
For log streams and the shell equivalent see [Terminal](CLI.md).

## Task under the cursor

Each task view has a keyboard cursor. It follows the card on the board, the row
in the List, the meeting or task on Today and in the calendar, the note in
Notes. Without one the keys act on the selection or the task under the
pointer.

| Action | Default |
|--------|---------|
| Done; on a done task, back | `D` |
| New task below / above (same column) | `O` / `Shift+O` |
| Rename | `I` |
| Schedule: a small field that reads "fri 15:00", "tomorrow", "no" (on an empty calendar day: go to a date) | `S` |
| Due date, the same way | `Shift+S` |
| Priority P0 … P3 | `1` `2` `3` `4` |
| Timer start / pause | `T` |
| Estimate of the open task: a field under its estimate chip ("1d 2h", "90m", "1.5h"; `Enter` saves, `Esc` cancels). In the document only; on the board `E` stays Archive | `E` |
| Archive | `E` |
| Menu | `M` (or the `Menu` key) |
| Copy ID / branch name / tracker link | `Y, Y` / `Y, B` / `Y, L` |
| Create a git branch | `C, B` |
| The card's failed CI: jobs and the log's end | `C, I` |
| Whom the task's merge request waits on → Who to message (one undo) | `Shift+P` |
| Move to another profile (a list: type to filter, `Enter`; one undo in either profile) | `Shift+M` |
| Delete the selection, or the task under the cursor (undoable) | `Del` |

## Board cursor

Arrow keys work alongside the letters.

| Action | Default |
|--------|---------|
| Next / previous card | `J` / `K` |
| Previous / next column | `H` / `L` |
| First / last card of the column | `G, G` / `Shift+G` |
| Half a screen down / up | `Ctrl+D` / `Ctrl+U` |
| Open the card | `Return` |
| Add to the selection | `Space` or `V` |
| Select a range (then `J` / `K`) | `Shift+V` |
| Move the card (left / right: the selection, when there is one) | `Shift+J` / `Shift+K` / `Shift+H` / `Shift+L`, or `Ctrl+↓` / `Ctrl+↑` / `Ctrl+←` / `Ctrl+→` |
| Grow / shrink the selection down / up | `Shift+Down` / `Shift+Up` |
| Select the whole column, then step left / right | `Shift+Left` / `Shift+Right` |
| Fold / unfold the cursor's column | `Z, A` |

The List lens of Tasks walks with the same keys (`J` / `K`, `Return`,
`Space` or `V` to mark, `M`, `E`, `S`, `1`–`4`, `D`); `Z` folds the group the
cursor is in.

While a card's menu is open its arrows and letters belong to the menu.

**Type to search.** On the board, start typing a letter that is no key of its
own: the filter opens with it and the board narrows as you go.

## Calendar

| Action | Default |
|--------|---------|
| Find a meeting by title, participant, room or date | `Ctrl+Alt+F` |
| Back to today | `0`; on the Calendar's grid also `T` (the timer's `T` stands down there) |
| Previous / next period (a day on Today; a day, week or month in the Calendar, as it shows) | `[` / `]`, `P` / `N` |
| Calendar: day / week / month | `Z, D` / `Z, W` / `Z, M` |
| Day panel: previous / next day | `Alt+Left` / `Alt+Right` |
| New event at the next free slot | `Ctrl+Alt+E` |
| Move the task a day earlier / later | `Ctrl+Left` / `Ctrl+Right` |
| Move the task a week earlier / later | `Ctrl+Shift+Left` / `Ctrl+Shift+Right` |
| Move a timed task a grid step earlier / later | `Ctrl+Up` / `Ctrl+Down` |
| The cursor: next / previous meeting or task of the day | `J` / `K` |
| The cursor: the day before / after | `H` / `L` |
| Open what the cursor is on | `Return` |
| Move it a day / a grid step (a week in Month) | `Shift+H` / `Shift+L`, `Shift+J` / `Shift+K` |
| Its block a grid step longer / shorter | `Ctrl+Shift+J` / `Ctrl+Shift+K`, or `Ctrl+Shift+Down` / `Ctrl+Shift+Up` |

A meeting that repeats asks "only this one / all" before it moves, as a drag
does. Today walks with the same keys. `Del` on a meeting deletes it (Undo in the toast); on
one that repeats, or a read-only one from a calendar by link, it opens the
meeting's menu in the week and says why, and what to press instead, on
Today and in the month.

To go to a date, type it in **Search and commands**: `:` then the date.

The Calendar is its own place in the sidebar (`Ctrl+4`). Its ‹ Today › buttons
and the Day / Week / Month tabs show their key only under the pointer or with
the keyboard on them. **Layers** under the sidebar's places choose what the
grid shows: meetings, tasks with a time, reminders, due dates.

The task moves are the keyboard side of drag-to-reschedule, live in Week,
Month and Timeline only (on the board `Ctrl`+arrows move cards). Each move is
one undo step, with an undo toast. While dragging a task the target date is
shown at the pointer, and `Esc` cancels the drag.

In the date picker: arrows move the day (↑/↓ a week), `PgUp`/`PgDn` a month
(`Shift` a year), `Home`/`End` the month's ends, `T` today, `Enter` picks,
`Esc` closes. In the event editor, `Ctrl+Enter` saves; with unsaved changes
the first `Esc` warns and the second discards.

## Menus and drop-downs

A list opened from a menu row (Priority ›, Column ›) starts with "‹ back";
`←` or `Esc` goes back to the menu, a second `Esc` closes it. Each row shows
its key from the catalog; in Priority `1`–`4` pick, in Column the column's
number. Typing letters finds a row by the start of its name (a pause of a
second starts over); in a drop-down the letters open the list on the match and
`Enter` takes it.

## Interface scale

| Action | Default |
|--------|---------|
| Zoom in | `Ctrl+=` (also the fixed aliases `Ctrl++`, `Ctrl+Shift+=`, numpad `Ctrl++`) |
| Zoom out | `Ctrl+-` (also numpad `Ctrl+-`) |
| Back to 100 % | `Ctrl+0` (also numpad `Ctrl+0`) |

## Saved views

A saved view is a named set of filters plus the view it opens in. They are
listed in the sidebar under *My views*, numbered; `G, 1` … `G, 9` and
`Ctrl+6` … `Ctrl+9` (the first four) apply them. In the sidebar list (`Tab` to it):

| Action | Key |
|---|---|
| Previous / next view | `↑` / `↓` |
| Apply | `Enter` |
| Move the view up / down | `Ctrl+↑` / `Ctrl+↓` |
| Rename | `F2` |
| Delete (Undo in the toast, or `Ctrl+Z`) | `Del` |
| Menu | `Menu` or `Shift+F10`, or right click |

## Profiles

| Action | Default |
|--------|---------|
| Next profile | `Ctrl+]` |
| Previous profile | `Ctrl+[` |
| New profile | `Ctrl+Shift+P` |
| Export active profile to Markdown (clipboard) | `Ctrl+Shift+E` |
| Weekly shipped report (clipboard) | `Ctrl+Shift+W` |
| Sync every tracker now | `Ctrl+Shift+R` |

## Panels

| Action | Default |
|--------|---------|
| Expand / collapse the sidebar | `Ctrl+Shift+B` |
| Focus mode on / off (once turned on in Settings → Safety net; `Esc` also leaves it) | `Ctrl+Shift+F` |

## Selection

| Action | Default |
|--------|---------|
| Select all visible tasks | `Ctrl+A` |
| Clear selection | `Esc` |
| Delete selection (undoable 5 s) | `Del` |

On a selection `D`, `S`, `1`–`4` and `T` act on every selected task; on the board `E` too.

## Task editor

Fixed keys, live while the editor is open.

| Action | Key |
|---|---|
| Save | `Ctrl+Enter` |
| Close without saving | `Esc` |
| Next / previous field (leaves the description too) | `Tab` / `Shift+Tab` |
| Indent / outdent a list line in the description | `Tab` / `Shift+Tab` on that line |
| Insert indentation anywhere in the description | `Ctrl+Tab` |
| Open / close Details, switch edit ↔ preview | `Tab` to it, then `Space` / `Enter` |
| Attach files (file dialog, several at once) | `Ctrl+Shift+A` |
| On an attachment chip: open / show in folder / detach | `Enter` / `Shift+Enter` / `Del` |
| Paste a screenshot or copied files into the description (stored, linked at the cursor) | `Ctrl+V` |

A new task's editor opens with the cursor in the title.

## Moving around without a mouse

| Where | Keys |
|---|---|
| Regions: sidebar → content → task panel / right panel → header | `F6` / `Shift+F6` (also out of a text field) |
| Sidebar | `↑` / `↓` walk the rows, `Enter` opens (the keyboard goes into the content) |
| Board column header | `Ctrl+Shift+H` / `Ctrl+Shift+L` move the column (as its menu's Move left / right) |
| Filter bar (P0–P3, Clear, Sort, Archived) | `Tab` to a chip, `Space` / `Enter`; `↓` opens Sort |
| Profile pill, breadcrumbs | `Tab`, then `Enter` (menu / edit; `F2` edits a crumb) |
| Mini week | `←` / `→` a day, `PgUp` / `PgDn` a week, `Home` today |
| Day panel | `←` / `→` a day, `Home` today, `↑` / `↓` walk the events, `Enter` opens one |
| People list | `↑` / `↓`, `Enter` edits, `Menu` or `Shift+F10` for actions |
| Sidebar "Waiting on me" row | `S` (Vim) / `Ctrl+Shift+S` (Classic) puts it off until tomorrow's workday; Undo brings it back |
| Sidebar "Who to message" row | `Del` — done with my own ask (Undo brings it back) |
| Settings | `Enter` in the search opens the first match, `↓` into the sections, `↑` / `↓` move between them; switches `Space`, segmented rows `←` / `→`, sliders `←` / `→` |
| Tweaks, Hotkeys panels, cheat sheet | `Tab` through every control; `Esc` closes |

## Notes view

Rebindable in Settings → Keys; live only while Notes is on screen.

| Action | Shortcut |
|---|---|
| New note (cursor goes in) | `Ctrl+Alt+N`, or `Ctrl+N` while in Notes |
| Back to the note opened before (tap again to come back) | `Ctrl+Tab` |
| Further back through recent notes | hold `Ctrl`, press `Tab` again (`Shift+Tab` steps back); let go of `Ctrl` to open, `Esc` keeps the note |
| Recent notes from the oldest | `Ctrl+Shift+Tab` |
| Close the note (back to the one before) | `Ctrl+W` |
| Next / previous note in the list | `Ctrl+PgDown` / `Ctrl+PgUp`, or `Alt+Down` / `Alt+Up` (from the note's text too) |
| Rename or re-file the open note | `F2` |
| Show / hide the list of notes | `Ctrl+Alt+L` |
| Filter the notes (title, folder and body) | `Ctrl+F` |
| Delete the open note or doc page (keyboard on the list; Undo brings it back) | Vim `D, D` or `Del`, Classic `Del` |

Arriving in Notes (`G, N`, `Ctrl+3`, a click on the sidebar) opens a new,
empty note with the cursor in it; the first line of text you type names it
(tables, code and rules are skipped) until you rename it with `F2`. Leave it
empty and it is gone again — nothing piles up. The note you had open is one
`Ctrl+Tab` away. Following a link or choosing a note in **Search and commands**
opens that note directly.

In the drawn (live) mode the keyboard lands on the note as drawn, not in its
text: the keymap's chords work there and the line above the title says
`Enter — write`. `Return` (or
any letter that is no key) opens the text; `Esc` steps out — text → note →
list, and stays on the list. `F6` walks the list, the note and its links
before it leaves the screen. `Tab` reaches every link in the note, `Return`
follows it. `U` on the note takes back the note's own last edit, then only
what was done to notes and pages; a change made on another screen is
`Ctrl+Z`'s.

### Task notes

Open **Notes → Task notes** to search by text, title or ticket ID. Use
`↑` and `↓` to read notes without leaving the list. `Enter` edits the
selected note. When searching, it jumps to the matching words.
`Esc` returns to the list, clears an active search, then returns to all notes.

Hover a row to read a longer preview. Its trash button removes just that
note without opening the task. Right-click for more actions. With the
list focused, `Ctrl+C` copies the selected note and `Delete` removes it.
Use **Undo** to restore it. Choose
**Open task** for the description, checklist and other task details.

## Notes and doc page editor

With the cursor in a Markdown editor, `Ctrl+K` inserts a link. Use `Ctrl+P`
to open **Search and commands** while editing a note or Docs page. With text
selected, the formatting keys wrap the selection, and `Tab`, `Shift+Tab` and
the heading key act on every selected line. `Ctrl+Z` with nothing left to undo
in the text undoes the last app action (a deleted note or page, an import).

| Action | Shortcut |
|---|---|
| Bold | `Ctrl+B` |
| Italic | `Ctrl+I` |
| Inline code | `Ctrl+E` |
| Link | `Ctrl+K` |
| Find in the open document | `Ctrl+F` |
| Next / previous match while typing the search | `Enter` / `Shift+Enter` or `↓` / `↑` |
| Return to the selected match | `Esc` |
| Strikethrough | `Ctrl+Shift+X` |
| Highlight (`==text==`) | `Ctrl+Shift+H` |
| Heading level — cycles none → H1 … H6 → none | `Ctrl+Shift+L` |
| Indent / outdent list line | `Tab` / `Shift+Tab` |
| Tick the checkbox on this line | `Ctrl+Enter` |
| Delete the block (the paragraph, list or code block; Undo brings it back) | Classic `Ctrl+Shift+K` while typing; Vim `D, D` on the drawn document, for the block last edited |
| Cycle edit → split → preview | `Ctrl+Shift+M` |
| Attach files to the note (linked at the cursor) | `Ctrl+Shift+A` (notes editor) |
| Paste a screenshot or copied files as attachments | `Ctrl+V` (notes editor; text pastes as text) |
| Paste a copied table (web page, spreadsheet, spec) as a markdown table | `Ctrl+V` (notes editor) |
| Paste as plain text (no table, no attachment) | `Ctrl+Shift+V` (notes editor) |

Use `[[Support/Runbook#Rollback]]` to link to a heading in a particular
folder. If several documents or tracker tickets share the same name or key,
use `↑`, `↓` and `Enter` to choose the destination. `Esc` closes the chooser.

### Original Markdown files and attachments

After importing a folder, open **Markdown file** on an imported note. Compare
the two texts with `F7` for the next change and `Shift+F7` for the previous one.
**Watch file** enables automatic reloads for this particular file on this
device. Without file notifications, Tabless checks again after a minute.
**Save to file** requires confirmation and saves a backup. If both copies
changed, **Keep both** puts local edits in a separate note and loads the file
into the original note. `Ctrl+Z` can undo a reload.

An attachment opens in a separate viewer. Use `Ctrl+F` to search the entire
text or workbook. `Ctrl+PgDown` and `Ctrl+PgUp` move between text pages or
groups of rows. In a table, the arrow keys move between cells, including
across page boundaries. The selected cell's full value appears below the grid.

For an incident outside a log preview, open the attached file, find the event
with `Ctrl+F` and press `Esc` to keep the selection. Right-click it and choose
**Create post-mortem from selection**. The report includes the selected text
and a link back to its line and column. The original log stays attached, so
check an export for private data before sharing it. **Preview for sharing**
uses the completed cause and fix sections only.

### Markdown table editing

When importing a table, check the worksheet, header and any skipped lines in
the preview. You can step through all skipped lines in groups of 100. Long
values appear as excerpts. The inserted table uses the complete values with
in-cell line breaks converted to spaces. Keep the original file alongside the
table to preserve line breaks and other sheets. For a large workbook you can
also choose **Attach the original without converting**.

In a table of the notes editor (rebindable in Settings → Keys; also in the
right-click menu, **Search and commands**, and the `/` menu in an empty cell or on
the line under a table):

| Action | Shortcut |
|---|---|
| Add row above / below | `Ctrl+Alt+Up` / `Ctrl+Alt+Down` |
| Add column left / right | `Ctrl+Alt+Shift+Left` / `Ctrl+Alt+Shift+Right` |
| Delete row | `Ctrl+Alt+Backspace` |
| Delete column | `Ctrl+Alt+Shift+Backspace` |

The right edge of the note's text column is drawn as a line; drag it to make
the column wider or narrower, double-click it to go back to the default. Code
blocks and tables have a second, fainter edge of their own. Both are numbers
in Settings → Appearance → Notes too.

`Enter` continues whatever the line is: another bullet, the next number,
another unticked checkbox, another quote marker. On an empty item it removes
the marker instead, which is how you end a list. Inside a fenced code block
`Enter` keeps the indentation and `Tab` inserts spaces.

Pasting a URL over selected text turns it into a link.

Every one of these is a single undo step.

## Notes

- **Quick-capture** opens a popup that parses your text as you type
  — see [TUTORIAL.md](TUTORIAL.md#quick-capture-syntax) for the syntax.
  `Return` (or `Ctrl+Return`) adds and closes, `Ctrl+Shift+Return` adds and
  stays open for the next item; `Shift+Return` starts a new line (the lines
  after the first are the description). `Ctrl+M` makes a task with a time a
  calendar meeting too. `Tab` opens what was typed in the task document; while
  suggestions are open, `Tab` (or the arrows, then `Return`) takes one. The
  quick note: `Ctrl+Return` saves, `Return` is a new line, `Esc` closes it and
  keeps the text as a draft for next time. From
  another app it comes up on its own, without the main window, and a
  notification confirms what was created.
- **Task editor:** `Ctrl+Return` saves; in a new task's title `Return` creates
  it. `Esc` (or a click on the backdrop) closes
  a task with no changes; with changes it asks — `Return` saves, `Ctrl+D` discards,
  `Esc` keeps editing.
