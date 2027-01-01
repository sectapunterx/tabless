# Your first day in Tabless

Plan a code review, prepare a meeting note and bring unfinished work back tomorrow.
You can do this offline with a local profile. No sign-in or tracker connection is required.

These examples use the English interface and the default **Classic** shortcuts on
Windows and Linux. Press `Ctrl+/` for the bindings on your system. To choose
**Vim**, open **Settings** (`Ctrl+,`) and go to **Keys → Keymap**.

## Start with one task

1. Open **Today** (`Ctrl+1`). Under **What’s first?**, type
   `Review login #api p1 tomorrow 10:00`.
2. Check the planned start below the input. Press `Enter`.
   Today switches to the selected date, tomorrow in this example.
3. Open **Tasks** (`Ctrl+2`). Switch between **Board** (`Alt+B`)
   and **List** (`Alt+L`). Select **Review login** and press `Enter` to open it.
4. Check the P1 priority and api label. Set an **Estimate** of 30 minutes.
   Use **Due date** if someone needs the review by a particular time.
   **Planned start** is when you plan to work.

Want to explore first? Press `Ctrl+K` and choose **Open sample profile**.
Choose **Leave sample** on **Today** to switch back and keep your changes.
**Delete sample…** in the profile menu also removes changes you made in that profile.

## Plan work that depends on another task

Suppose **Review login** needs a failing test first. Create a second card
called **Reproduce the login failure**. Right-click **Review login**, choose
**Dependencies → Depends on…** and click the new card. You can also use
**Find a task…** if a filter hides it. These links belong to your profile.
Adding one does not change a connected tracker.

Hold `Alt` over either card to see the order. The lock shows which task has
to wait. Tasks with the same number can be done in parallel once their own
prerequisites are complete. Hover over a task in the map to trace the path
through it. Click the task to follow its links and keep the map open.
Use the left and right arrow keys to follow a link. Up and down select a
task at the same step. Press `Enter` to follow the selected task.
Large groups show the immediate neighbours of the selected task. Press
`Esc` to return to the board.

On **Review login**, choose **Schedule in order…** and select a start
time. Check the preview before saving. Shared prerequisites count once.
The preview shows existing plans that would move and work that would
finish after its due date. One undo restores all affected slots.

Finish **Reproduce the login failure**. If it was the last blocker, the
board offers **Review login**. You decide when to start it. Use
`is:blocked` in the task search to find other work that's still waiting.

## Quick-capture syntax

Press `Ctrl+Shift+Space` for **Quick capture**. Check the destination profile and
the fields Tabless picked up before you press `Enter`. Outside Tabless the shortcut
requires the app to be running and the system to allow global shortcuts.

| Try this line | What to check |
| --- | --- |
| `Check build tomorrow 09:00` | Planned start tomorrow at 09:00 |
| `Write spec due fri` | Due date on Friday |
| `Review patch p1 #api ~30m` | Priority P1, label api and a 30-minute estimate |
| `Check queue every weekday` | A recurring task for Monday through Friday |
| `Read logs +Work` | The destination, if you have a profile named Work |

Use `Shift+Enter` for a description. If a suggestion list is open, `Enter` accepts
the suggestion first. Check the line again before saving.

![Quick capture with a task preview](assets/img/readme/capture.png)

## Move the review

Open **Calendar** (`Ctrl+4`) and choose **Week** (`Alt+Shift+W`).
Use the arrow keys to highlight the 10:00 task block on tomorrow's date.
If you have time to review today, press `Ctrl+Left` to move it a day earlier.
Drag it to a free time and drag its lower edge to reserve more time. Reopen
the task and check that the estimate is still 30 minutes and the due date
is unchanged.

With the task block highlighted, `Ctrl+Shift+Down` lengthens it and
`Ctrl+Shift+Up` shortens it. Use
`Alt+Shift+D` for **Day** or `Alt+Shift+M` for **Month**.

![Task blocks and meetings in the weekly calendar](assets/img/readme/calendar.png)

## Prepare for a meeting

1. In Quick capture, type `Release sync tomorrow 11:30-12:15`. Press
   `Ctrl+M` or select **+ Meeting**. When the button says **Create task and meeting**,
   press `Enter`. Tabless links the task to a local meeting. No invitations are sent.
2. In Calendar, press `Ctrl+Alt+F` and search for `Release sync`.
   Check the date and press `Enter` to open that meeting.
3. Choose **Create note**. Add `- [ ] Send the release checklist` on its
   own line. Choose **Create tasks from checklist** to turn unchecked items into tasks.
4. In the linked note, choose **Open meeting** to return to the occurrence.
   The meeting now offers **Open note**. For a recurring meeting, check the
   date before opening the note for the next occurrence.

![A Markdown note with linked work](assets/img/readme/knowledge.png)

Open **Notes** with `Ctrl+3` and **Docs** with `Ctrl+5`. Inside a Markdown
editor, `Ctrl+K` inserts a link. Use `Ctrl+P` there to open **Search and commands**.

## Find the task again

In **Tasks**, press `Ctrl+F` and try `is:open AND (#api OR priority:p1)`.
This finds open tasks with the api label or P1 priority. Choose **Save as view**
and give the filter a name. You'll find it under **My views** in the sidebar.
`Ctrl+6` through `Ctrl+9` open the first four saved views.

For a single item, open **Search and commands** (`Ctrl+K`), type `Review login`
and check the profile before opening the result. To change profiles, press
`F1` and look for **Switch profile**.

## Pick up where you left off

Open a task and choose **Note** to write down a test result. Close the task,
press `Ctrl+K` and choose **Resume task note**. If the text still matches,
you can continue typing at the same spot.

For a thought that can wait, press `Ctrl+Shift+N`, type it and press `Esc`.
The draft is in **Notes**. Choose the suggested task only if you want to
link it. Press `Ctrl+Enter` when you want to save the entry.

If you opened a linked review from an issue, **Resume reply** returns to
the discussion with the issue underneath. A changed revision can take you
to the saved draft instead. Check the new code before posting. **Since
your last visit** uses changes Tabless has already received. A disconnected
tracker can still have newer information.

## Finish the day

- On the Board, select the review and press `Ctrl+T` to start or stop its timer.
  When the work is finished, press `Ctrl+D` on the selected card to mark it done.
  Use `Ctrl+Z` outside a text field to undo an accidental change.
- To try carrying work over, capture `Check build today` and leave it open.
  Return to today's date in **Today**. Choose **More → End of day**.
  Review running timers and unfinished work. Choose **Plan for tomorrow**
  or **Next free slot** for an item you still need to do. **Remove from plan** clears
  its planned start. Each choice keeps the due date.
- When you return, open Today and check the date. In Tasks you can also
  filter by `scheduled:today` for planned work or `is:overdue` for missed due dates.

See the [glossary](GLOSSARY.md), [shortcut reference](HOTKEYS.md)
and [optional integrations](INTEGRATIONS.md).
