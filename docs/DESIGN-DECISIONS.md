# Desktop design decisions

A developer should be able to pick the next task, see the related work and leave
a useful record for tomorrow. The [first-day walkthrough](TUTORIAL.md) is a
short way to try that sequence. Use the [desktop checklist](DESKTOP_QOL.md)
for changes to windows, input or navigation.

## Keep the plan personal

- **Today** answers what needs attention now. Keep the next meeting, unfinished
  work and the plan for the day easy to scan. A meeting action keeps its place
  under the pointer when secondary controls appear.
- **Tasks** shows one collection on a board and in a list. A card needs a
  readable title, its source and enough context to identify the ticket. Keep
  the next step optional. A compact list should still align dates down a
  column and distinguish a plan from a deadline, even on the same day.
  Keep the issue number visible when shortening a repository path. Copying
  a key must always use the full key.
- **Search** keeps the typed query when the user changes scope. Show the
  filter in words when reading it and the exact expression while editing.
  Preserve alternatives, negation and grouping. Save a view's name and
  filter together so one Undo restores both.
- A subtask can be in a different column from its parent. Show the relationship
  without changing either status. For a parent on the board, a single click
  locates and highlights the card. A double click also opens it. Keep the card
  visible beside the open task when space permits.
- **Calendar** shows time reserved for work. Resizing that block keeps the
  original effort estimate and deadline. When changing a recurring event,
  make the date and scope of the operation visible.
- **Workspace Studio** lets people compose their own views. An empty screen
  is valid. Keep the edit control reachable when there are no widgets.

Use the same effective task fields for search, counts, filters, cards and the
task document. See the [local layer decision](adr/0001-task-local-layer.md)
for the boundary between imported fields and a personal plan.

## Keep the route back

- Keep the originating view, selection and scroll position when a user opens a
  task and returns. If the task disappears during a refresh, a delayed check
  must leave any newer selection open.
- In **Docs**, distinguish an editable page from a link to another resource
  at creation time and in the result. In **Notes**, show the meeting or task
  that gave a note its context. Show a preview before applying external
  Markdown changes that could replace local work.
- Preserve the original file when importing a log. The highlighted display is
  for reading. A user must be able to get back to the original bytes.
- Use motion to show an origin, a destination or the result of a command.
  Preserve the final state with motion reduced. Keep keyboard navigation
  independent of animation completion.

## Show who will see a change

Moving a card on a personal board is a local action by default. Label a local
drop accordingly. Before sending a change, identify the account, target and
action. Keep the draft available on failure and let the user check the result.
A successful save on disk and a successful remote update are separate events.
See [integration permissions](INTEGRATIONS.md#confirming-changes-in-a-tracker).

Use system notifications for OS-level delivery so the desktop can apply its
focus mode and notification history. In-app feedback belongs next to the work.
If a refresh is delayed, report its last known state honestly.

## Controls and settings

- Close the innermost open layer first. A click outside a transient menu
  dismisses it. Return keyboard focus to a usable origin. Keep buttons and
  fields reachable at increased scale and on a second monitor.
- Read shortcuts from the active bindings. An editor owns typing, selection
  and undo while it has focus. Preserve a visible focus ring for keyboard
  users. See [keyboard reference](HOTKEYS.md).
- **Settings (DG-090)** keeps navigation and search separate from the selected
  section. Group common actions first and fold advanced controls. A search
  result should take the user to the matching control, including a folded one.
- Use the active theme's semantic colors for content, surfaces, focus and
  danger. Use text or shape as a second cue for state. Check both dark and
  light backgrounds. [Brand assets](../design/brand-export/README.md) cover
  the logo and app icons.

## Review the whole window

Before adding a control, identify the decision a developer is making and where
that decision is already available. Look at the parent window as well as the
component. A useful local change can repeat a nearby action or obscure a more
important one.

- A ticket identifies the work. Its review entry opens changes, discussions
  and CI directly. Keep the actual discussion in one place. The person, the
  lines they commented on and the reply belong together there.
- Show the signal first. A failed check needs its job and diagnostic. Keep
  polling details and connection addresses available on demand. Before a
  remote write, show the full destination, action and affected version.
- Size each surface for the question it answers. A short CI result should
  leave the task visible around it. A diff or discussion can use the space.
- Check the composed window with zero, one and many results, a long name,
  unavailable data, a stale revision, a failed request and a pending edit.
  Confirm that keyboard focus, notifications and newly visible actions leave
  the primary path usable.

On Windows, include 1920 × 1080 at 125% with the usable height reduced by
the system chrome. Also check a 1366 × 768 laptop at 125%, normal desktop
scale and a live resize across each layout change. Test the actual Qt scale
factor and the app's own text setting, since they affect layout differently.

## Regression checks

The [layout tests](../tests/qml/tst_DesignGaps094Tasks.qml) cover clipped
headers, date columns, local drop targets, key hints, appearance and dangerous
actions. They also check for QML binding loops in the day view, board dialogs
and meeting capture. Keep these tests when changing layout ownership. Let the
layout assign child sizes and avoid making a parent's implicit size depend on
a child bound to that same parent.

Run the affected suites with a narrow window and a long title as well as a
typical desktop layout. Check both interface languages. Keep screenshots
free of personal data and capture the running UI with a disposable profile.
