<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="design/brand-export/tabless/tabless-wordmark-on-dark.svg">
    <img src="design/brand-export/tabless/tabless-wordmark-on-light.svg" width="268" alt="Tabless">
  </picture>
</p>

<h2 align="center">Offline Kanban for developers</h2>

<p align="center">
  Plan the day on <a href="https://tabless.dev/offline-kanban-board/">your own board</a>. See what’s blocking a task and keep notes on the ticket.<br>
  Start without an account. Bring in Jira, GitLab and GitHub issues when you need them.
</p>

<p align="center">
  <a href="https://tabless.dev/download/"><b>Download Tabless</b></a> ·
  <a href="https://tabless.dev/#try">Try Quick Capture in your browser</a> ·
  <a href="https://tabless.dev/ru/">По-русски</a>
</p>

<p align="center">Windows · macOS · Linux &nbsp; | &nbsp; Native C++20 and Qt 6 · No Electron · Free under MIT</p>

<p align="center">
  Trackers start <b>read-only</b>. Release builds save tokens in the <a href="docs/INTEGRATIONS.md#where-secrets-live">OS credential store</a>.<br>
  <a href="docs/DATA.md#check-network-access">Check network access</a> · <a href="docs/BUILDING.md#measure-windows-startup">Measure startup and memory</a>
</p>

<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: light)" srcset="docs/assets/img/readme/board-porcelain.png">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/img/readme/board.png">
  <img src="docs/assets/img/readme/from-issue-to-plan.gif" width="100%" alt="A sample Jira issue arrives on the board. PAY-211 blocks two tasks. Open the issue, write a personal note, then use Quick Capture to plan a test for Monday at 10.">
</picture>

**20 seconds in Tabless.** Hold **Alt** to see what depends on PAY-211, add a personal note, then press **Ctrl+Shift+Space** to plan a follow-up.
Recorded in the desktop app with a local mock Jira server and sample data. [View a still image](docs/assets/img/readme/board.png).

## Pick up where you left off

You’re halfway through a refund bug when standup starts. You’ve compared the logs.
You still need to send two requests in parallel. Put that step on **PAY-211**.
It’s right there on the board when you get back.

- **See what can start.** [Link the tasks](docs/TUTORIAL.md#plan-work-that-depends-on-another-task) and preview the work in order. If a meeting runs over, move the time block. The ticket’s due date stays put.
- **Resume a review.** Leave a reply half written before a call. Pick **Resume reply** on **Today** to get back to the conversation. Check the code and decide when to send it.
- **Keep your plan personal.** Move a card or add a private checklist. Tracker connections start read-only. You choose which actions to enable and confirm changes before they go out.

[See Today](docs/assets/img/readme/today.png) · [Open the task](docs/assets/img/readme/task.png) · [Read the investigation notes](docs/assets/img/readme/knowledge.png)

## Try it with one task

[Install Tabless](#install) and start with a local task. You can leave your work accounts disconnected.

1. Press **Ctrl+Shift+Space** with Tabless running. Type `Review the refund fix #api p1 tomorrow 10:00` and check the preview.
2. Press **Enter** to save. Open **Calendar** to see where the review fits.
3. Press **Ctrl+K**, type `refund` and open the task. Add your first checklist item.

Global shortcuts depend on desktop permissions. You can also start a task from **Today**.
On macOS, use the bindings shown in **Settings → Keys**.

<details>
<summary>See the Quick Capture preview</summary>

![Quick Capture in Aurora showing a scheduled review with a priority and label](docs/assets/img/readme/capture.png)

</details>

Prefer to look around first? Press **Ctrl+K** and choose **Open sample profile**.
To return to your own tasks, choose **Leave sample** on **Today**.

## Terminal

Keep a failed run with your investigation. Pipe both output streams into a log note.

```sh
./my_app --debug 2>&1 | tabless note --stdin --title "Refund retry"
```

When the command finishes, Tabless saves the original stream as `terminal.log` and shows a highlighted preview.
Search for the error to jump to the matching line. To start a separate note without a log,
run `tabless note --new "Investigate the refund bug"`. On Windows, use `tabless-cli.exe`.

[Terminal examples and limits](docs/CLI.md#capture-a-terminal-log) · [All CLI commands](docs/CLI.md)

## Make it yours

Start with Today, Tasks, Notes, Calendar and Docs. Next to **Screens**, choose
**Edit screens** to rearrange them or **+** to create a blank screen.
Add the widgets you want now or save the empty screen for later.

The board above shows **Tabless Default** in dark mode and **Porcelain** in light mode.
[Compare all seven themes](https://tabless.dev/#styles) and choose yours in **Settings → Appearance**.

<details>
<summary>See the calendar, notes and search in the desktop app</summary>

![Tasks and meetings in the week calendar in Porcelain](docs/assets/img/readme/calendar.png)

![A Markdown note about retrying a refund in Ember](docs/assets/img/readme/knowledge.png)

![Search results and a task preview in Aurora](docs/assets/img/readme/command.png)

![Today in Linen](docs/assets/img/readme/quiet.png)

</details>

<details>
<summary>Use the keyboard with Classic or Vim bindings</summary>

Choose a preset or change shortcuts in **Settings → Keys**. New installs use Classic.

| Action | Classic | Vim |
| --- | --- | --- |
| Open Today, Tasks, Notes, Calendar or Docs | `Ctrl+1` … `Ctrl+5` | `Ctrl+1` … `Ctrl+5` |
| Switch between board and list | `Alt+B` or `Alt+L` | `G B` or `G L` |
| Move down or up the board | `↓` or `↑` | `J` or `K` |
| Mark a selected task done | `Ctrl+D` | `D` |
| Schedule a task | `Ctrl+Shift+S` | `S` |
| Copy a task ID | `Ctrl+Shift+C` | `Y Y` |
| Find a task or command | `Ctrl+K` | `Ctrl+K` |
| Filter tasks | `Ctrl+F` | `Ctrl+F` |
| Show your bindings | `Ctrl+/` | `Ctrl+/` |

[Keyboard guide](docs/HOTKEYS.md)

</details>

## Connect your tools

| Bring in | What you can do |
| --- | --- |
| [Jira, GitLab and GitHub](docs/INTEGRATIONS.md) | Connect in **Settings → Trackers**. Use `remote:"On Hold" OR due:today` to see tickets on hold alongside work due today. Save the view for tomorrow. |
| [Code reviews and CI](docs/INTEGRATIONS.md#reviewing-a-change-and-investigating-ci) | Check what needs your review and inspect a failed job from Inbox. Send replies or retry a job with the appropriate permission. |
| Git repositories | Add a repository in **Settings → Git**. A branch like `PAY-211-refunds` can bring the matching task back into view. |
| [Calendars](docs/INTEGRATIONS.md#calendars) | Link an ICS feed for reading. Supported CalDAV calendars and classic Outlook on Windows also let you respond to invitations. |
| [Mattermost](docs/INTEGRATIONS.md#mattermost) | Keep a private reminder about who to ask and open the conversation when you’re ready. |

You can check for updates on self-managed Jira and GitLab without setting up webhooks. Your server’s policies and account permissions apply.
[Background checks](docs/INTEGRATIONS.md#update-timing) use polling, so delivery times vary.

## Data and privacy

Work locally without a Tabless account. Your tasks and notes live in `state.json`, with files
in `attachments/`. Tabless sends no analytics. It checks GitHub for updates unless you
[disable automatic checks](docs/DATA.md#disable-background-update-checks).
Connected accounts, remote repositories and calendar subscriptions can refresh in the background.

- **Credentials.** Tracker tokens stay out of `state.json` and Git Sync. Check [where tokens live](docs/INTEGRATIONS.md#where-secrets-live) if you’re upgrading or using a temporary profile.
- **Moving computers.** Export a profile from **Settings → Data** and check its attachments before switching machines.
- **Optional Git Sync.** Review the private repository and file settings before sending [all profiles and calendar data](docs/DATA.md#sync-all-profiles-with-a-private-git-repository).

## Install

Choose your platform on the [download page](https://tabless.dev/download/).
The [latest stable release](https://github.com/sectapunterx/tabless/releases/latest) lists all files and their signing status.

| System | Download | Before opening |
| --- | --- | --- |
| Windows x64 | `windows-setup.exe` or `windows-portable.zip` | Windows packages are unsigned. Extract the complete ZIP before starting `tabless.exe`. |
| macOS 12+ on Apple silicon | `macos.dmg` | The app lacks Apple notarization. If your policy allows it, drag Tabless to Applications. |
| Linux x86_64 | `linux-x86_64.AppImage` | Allow execution in file properties and launch the AppImage. Qt is bundled. |

Use the `SHA256SUMS` from the same release to [verify your download](docs/DISTRIBUTION.md).
If your organization blocks installation, ask IT for an approved build.

## Docs

[First day](docs/TUTORIAL.md) · [Keyboard](docs/HOTKEYS.md) · [Interface glossary](docs/GLOSSARY.md) ·
[Integrations](docs/INTEGRATIONS.md) · [Data and recovery](docs/DATA.md) · [CLI](docs/CLI.md)

[Build from source](docs/BUILDING.md) · [Contribute](CONTRIBUTING.md) · [Add a tracker](docs/ADD_A_TRACKER.md) ·
[Ask a question](https://github.com/sectapunterx/tabless/discussions/categories/q-a)

To report a problem, open **Settings → Help → Report a problem**. Review the report and remove private information before sharing it.

[MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
