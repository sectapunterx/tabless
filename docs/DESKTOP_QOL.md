# Desktop interaction checklist

Use this for a manual pass on a laptop. Record the Tabless version, OS, desktop
session, display scale, window size, language and keymap. Mark each check as
passed, failed or unavailable. Include the reason for any unavailable check.

Start with isolated test data, two local profiles and no connected services.
Give a task in each profile the same title but different descriptions. Add a
long Markdown note, a page in Docs and a timed task with a due date and estimate.
Use the default **Classic** bindings shown here for Windows and Linux.
Check `Ctrl+/` for your bindings on other systems or with a custom keymap.

## Reach and read the controls

- [ ] Narrow the window and increase interface scale with `Ctrl+=`. Open a task,
  Settings and a meeting near the edge of the screen. Check that long labels,
  menus and bottom actions remain reachable by scrolling or keyboard. Reset
  scale with `Ctrl+0`.
- [ ] On a second display with a different scale, move the window, open a menu
  and drag a calendar block. Check that the pointer and drop target agree.
  Disconnect that display and reopen Tabless. The window should be reachable.
- [ ] On the Board, use `F6` and `Shift+F6` to change regions. Select a card and
  open its menu with `Shift+F10`. Compare with a right-click. Check visible focus
  in light and dark themes. `Esc` should dismiss the top layer first.
- [ ] Switch to **Vim** in **Settings → Keys**. Try `g b` outside an editor
  to open the Board. Type the same letters inside a note. Verify the note gets
  the text and the view stays put. Switch back to Classic.

## Interrupt a task

- [ ] Open Quick capture, enter a task and hold `Enter` briefly. Check for one
  new task in the chosen profile. Undo outside a text field and verify the
  other profile is unchanged.
- [ ] Edit a Docs page, begin switching profiles and cancel the switch at
  the prompt. Verify the draft is intact. Save, switch and open the same-named
  task through **Search and commands**. Check which profile owns the result.
- [ ] Save an expression with `remote:"On Hold" OR remote:Review`. Confirm
  that the preview says either status qualifies. Edit the expression before
  saving and check that the board shows that filter immediately. Rename the
  view and change the filter in one edit. Undo once and check both values.
- [ ] Search for a ticket on the board, then switch to global search. Check
  that the text survives both changes of scope. Copy a shortened repository
  key from a narrow card and compare it with the original key.
- [ ] In Calendar week view, drag a task and resize it. Check its planned start,
  reserved time, estimate and due date. Undo the resize and then the move.
  Only the last two edits should be reversed.
- [ ] In Workspace Studio, scroll a screen before editing it. Scrolling alone
  should leave the layout clean. Move a widget, undo and redo. Attempt to leave
  with unsaved edits and check that you can return to editing.

## Close and return

- [ ] Check **Settings → General → Window and startup**. Where a tray is
  available, try **Ask**, choose **Keep in tray** and restore the window.
  Without a tray, closing must leave a reachable exit path.
- [ ] With unsaved Studio changes, use **Quit**. Cancel and check the layout.
  Save, quit and relaunch. Check the saved layout, profile data and window position.
- [ ] After sleep or a day change, return to today's date. Verify the plan
  and any unfinished work against the original tasks. Record any duplicate
  reminder or action that opens the wrong profile.

For a failure, record the starting view, focused control, exact input, expected
result and observed result. Repeat with the mouse and keyboard where possible.
Use **Report an issue** to prepare a report. Review it for private content
before sharing.
