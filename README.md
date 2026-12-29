<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="design/brand-export/tabless/tabless-wordmark-on-dark.svg">
    <img src="design/brand-export/tabless/tabless-wordmark-on-light.svg" width="268" alt="Tabless">
  </picture>
</p>

<h3 align="center">Just makes your day easier.</h3>

<p align="center">
  <b>A personal desktop planner for developers.</b><br>
  Bring your Jira, GitLab and GitHub issues onto one board.<br>
  Plan work around meetings and keep your next step on the card.
</p>

<p align="center">
  <a href="https://tabless.dev/download/"><b>Download Tabless</b></a> ·
  <a href="https://tabless.dev/#try">Try Quick Capture in your browser</a> ·
  <a href="#whats-new">What’s new in 0.14.1</a> ·
  <a href="https://tabless.dev/ru/">По-русски</a>
</p>

<p align="center">Windows · macOS · Linux &nbsp; | &nbsp; Free and open source · Works offline without an account</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/img/readme/board.png">
  <img src="docs/assets/img/readme/board-porcelain.png" width="100%" alt="Personal board with Jira, GitLab and GitHub issues. PAY-211 shows the next step, Send two requests in parallel.">
</picture>

## Pick up where you left off

You’re halfway through a refund bug when standup starts. You’ve compared the logs.
You still need to send two requests in parallel. Put that step on **PAY-211**.
It’s right there on the board when you get back.

- **Make room for the fix.** Block 45 minutes on your calendar. Move the block if a meeting runs over. The ticket’s deadline stays put.
- **Resume a review.** Save a reply before the call. Search Tasks for `has:draft` to find it again, check the thread and decide when to send it.
- **Keep your plan personal.** Move a card or add a private checklist. Tracker connections start read-only. You choose which actions to enable and confirm changes before they go out.

[See Today](docs/assets/img/readme/today.png) · [Open the task](docs/assets/img/readme/task.png) · [Read the investigation notes](docs/assets/img/readme/knowledge.png)

## Try it with one task

[Download a stable build](https://github.com/sectapunterx/tabless/releases/latest) and check the [installation notes](#install).
You can leave your work accounts disconnected.

1. Press **Ctrl+Shift+Space** with Tabless running. Type `Review the refund fix tomorrow 10:00 p1 #api` and check the preview.
2. Press **Enter** to save. Open **Calendar** to see where the review fits.
3. Press **Ctrl+K**, type `refund` and open the task. Add your first checklist item.

Global shortcuts depend on desktop permissions. You can also start a task from **Today**.
On macOS, use the bindings shown in **Settings → Keys**.

<details>
<summary>See the Quick Capture preview</summary>

![Quick Capture in Aurora showing a scheduled review with a priority and label](docs/assets/img/readme/capture.png)

</details>

Prefer to look around first? Choose **Open the example** on the welcome screen.
The sample has its own profile. Use **Ctrl+K → Switch profile** to return to yours.

## Terminal

Keep a failed run with your investigation. Pipe both output streams into a log note.

```sh
./my_app --debug 2>&1 | tabless note --stdin --title "Refund retry"
```

When the command finishes, Tabless saves the original stream as `terminal.log` and shows a highlighted preview.
Search for the error to jump to the matching line. Use `tabless-cli.exe` on Windows.

[Terminal examples and limits](docs/CLI.md#capture-a-terminal-log) · [All CLI commands](docs/CLI.md)

## Make it yours

Start with Today, Tasks, Notes, Calendar and Docs. Use the pencil beside **Screens**
to rearrange them, or pick **+ → Blank screen** and add the widgets you want.
An empty screen stays editable.

[Compare all seven themes](https://tabless.dev/#styles) on the same board, including
the near-black and muted red **Orchid**. Choose yours in **Settings → Appearance**.

<details>
<summary>See the calendar, notes and search in the desktop app</summary>

![Tasks and meetings in the week calendar in Porcelain](docs/assets/img/readme/calendar.png)

![A Markdown note about retrying a refund in Ember](docs/assets/img/readme/knowledge.png)

![Command palette with search results in Aurora](docs/assets/img/readme/command.png)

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

- **Credentials.** Tabless uses the system credential store for saved secrets. For session-only access, sign in again after quitting.
- **Moving computers.** Export a profile from **Settings → Data** and check its attachments before switching machines.
- **Optional Git Sync.** Review the private repository and file settings before sending [all profiles and calendar data](docs/DATA.md#sync-all-profiles-with-a-private-git-repository).

## What's new

Tabless 0.14.1 brings back unfinished replies with `has:draft`. Open a rescheduled meeting
from its note, or paste a long log into Notes and jump to a matching line from search.
From the terminal, `tabless note --new "Investigate build 42"` starts a separate note.

[Read the release notes](docs/releases/v0.14.1.md) · [Что изменилось на русском](https://tabless.dev/ru/#changes)

## Install

Choose a file from the [latest stable release](https://github.com/sectapunterx/tabless/releases/latest).
This page describes **0.14.1**. If GitHub shows another version, check the notes for that tag.

> **Updating from 0.13.10?** If Tabless reports a save error, keep it open. Retry saving
> or export the changes to a writable folder and check the copy before restarting.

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
