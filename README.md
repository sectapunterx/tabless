<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="design/brand-export/tabless/tabless-wordmark-on-dark.svg">
    <img src="design/brand-export/tabless/tabless-wordmark-on-light.svg" width="320" alt="Tabless">
  </picture>
</p>

<h3 align="center">Just makes your day easier.</h3>

<p align="center">A developer’s workday in one window. Plan a ticket around meetings and keep your notes with the work.</p>

<p align="center">
  <a href="#install"><b>Install</b></a> ·
  <a href="#first-task">Try one task offline</a> ·
  <a href="#whats-new">What’s new in 0.14.1</a> ·
  <a href="https://tabless.dev/">Tour</a> ·
  <a href="https://tabless.dev/ru/">По-русски</a> ·
  <a href="#docs">Docs</a>
</p>

<p align="center">
  <img src="docs/assets/img/readme/today.png" width="100%" alt="Today in Deepwater with meetings, planned work and upcoming deadlines">
</p>

Tabless is an offline-first desktop app for developers. Start with a personal task, a calendar
and Markdown notes. Connect Jira, GitLab or GitHub when you want to bring in work from your team.
Your board stays personal. You can try it without an account.

## What's new

- **Get back to a review.** Type `has:draft` in the Tasks search to find unfinished replies.
  Check the destination and current revision before sending.
- **Return to a meeting.** Open a meeting from its note, even after moving that occurrence
  of a recurring series. Keep a scheduled block separate from the task deadline.
- **Investigate a failed build.** Open the failed job from Inbox or [capture a local log](#terminal).
  Search takes you to the matching line. You can still open the original file.
- **Pick a theme.** [Compare all seven on one board](https://tabless.dev/#styles).
  Orchid pairs a near-black background with muted red accents.

[0.14.1 release notes and upgrade guidance](docs/releases/v0.14.1.md) ·
[Что изменилось на русском](https://tabless.dev/ru/#changes)

## Install

Choose a package from [the latest stable release by sectapunterx](https://github.com/sectapunterx/tabless/releases/latest).
Check the version in the filename against the release tag. The workflows below describe **0.14.1**.
If the release page shows an earlier version, check its notes for available features.

> **Updating from 0.13.10?** If Tabless reports a save error, keep it open. Retry saving
> or export the changes to a writable folder and check the copy before restarting.

| System | Choose | Before opening |
| --- | --- | --- |
| Windows x64 | `windows-setup.exe` or `windows-portable.zip` | Windows packages are unsigned. Extract the entire ZIP before starting `tabless.exe`. |
| macOS 12+ on Apple silicon | `macos.dmg` | The app lacks Apple notarization. If your policy allows it, drag Tabless to Applications. |
| Linux x86_64 | `linux-x86_64.AppImage` | Allow execution in file properties and launch the AppImage. Qt is bundled. |

**On a managed machine**, check with IT before installing. If a security policy blocks the package,
stop and request an approved build. [Build instructions](docs/BUILDING.md) cover Qt 6.9+ and C++20.

Compare the SHA-256 of your download with its entry in `SHA256SUMS` from the **same release**.
Use [Get-FileHash](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/get-filehash)
on Windows, `shasum -a 256` on macOS or `sha256sum` on Linux, followed by the filename. A mismatch
means you should discard the download. Your organization's publisher requirements still apply.

For a first launch without the automatic GitHub update check, pass `--no-update-check` to the app
or set `TABLESS_NO_UPDATE_CHECK=1` before starting it. [This option](docs/DATA.md#disable-background-update-checks)
affects automatic update checks only. [Network options](docs/DATA.md#network-settings) cover proxy
and certificate setup.

## First task

1. On **Today**, type `Review login tomorrow 10:00 p1 #api` in the first task field and press **Enter**.
   In an existing profile, start a new task with **Ctrl+N**.
2. Check the scheduled day and time. Open the task to adjust its plan and add a checklist item,
   such as “Reproduce with an expired session”. Scheduling time and setting a deadline are separate.
3. Switch away and return. Press **Ctrl+K**, search for `Review login`, and open the result.
   The same task is on the board and in the calendar. No tracker or calendar connection is needed.

To explore sample data in a separate profile, select **Open the example** on the welcome screen.
To return to your own work, use **Ctrl+K → Switch profile** and select your profile.

## Make the workspace yours

Use the pencil beside **Screens** to rearrange the five starting views. To build your own,
select **+ → Blank screen** and open **Widgets**. You can leave a screen empty and edit it later.

Choose a palette in **Settings → Appearance**. The screenshots below show all seven built-in themes,
from Tabless Default to Orchid with its muted red accents.

<details>
<summary><b>See Quick capture with a scheduled task</b></summary>

<p align="center">
  <img src="docs/assets/img/readme/capture.png" width="100%" alt="Quick capture in Aurora with a date, time, priority and a tag">
</p>

[Try entering a task in your browser](https://tabless.dev/#try). This example resets on reload.
</details>

## Keyboard

Use **Settings → Keys** to choose Classic or Vim and check custom bindings. An existing installation
can keep its previous keymap. The table shows the default desktop shortcuts. On macOS, use the
Command key for the Ctrl shortcuts shown by the app as ⌘.

| Action | Classic (default) | Vim |
| --- | --- | --- |
| Today, Tasks, Notes, Calendar, Docs | `Ctrl+1` … `Ctrl+5` | `Ctrl+1` … `Ctrl+5` |
| Board or list | `Alt+B` or `Alt+L` | `G B` or `G L` |
| Move down or up the board | `↓` or `↑` | `J` or `K` |
| Mark a selected task done | `Ctrl+D` | `D` |
| Schedule the task | `Ctrl+Shift+S` | `S` |
| Copy its ID | `Ctrl+Shift+C` | `Y Y` |
| Find a task or command | `Ctrl+K` | `Ctrl+K` |
| Filter tasks | `Ctrl+F` | `Ctrl+F` |
| Show bindings | `Ctrl+/` | `Ctrl+/` |
| Quit Tabless | `Ctrl+Q` | `Ctrl+Q` |

For capture outside the window, try **Ctrl+Shift+Space** for a task or **Ctrl+Shift+N** for a note.
Tabless must be running and your desktop must allow the shortcut. You can still capture in the app.
Closing the window can leave Tabless in the tray. Quit the app to stop background work.

## Add a work source

- **Tracker.** In Settings → Trackers choose your provider. For a self-hosted GitLab or Jira,
  check the server address first. Select an authentication method available for that server,
  review the account and scope, and sync. Keep writes off for a first read. A token can allow
  more than you enable in Tabless.
- **Calendar.** In Settings → Calendar, an ICS URL adds a read-only feed. CalDAV and classic Outlook
  on Windows support selected changes with permission. Check the last successful refresh, the
  selected calendar and the recipient before confirming a response.
- **Mattermost.** Sync contacts and open a conversation from **Who to message**. Your private
  question and a message to the channel are separate. Review the destination before sending.
- **Git.** Add a repository in Settings → Git. A matching branch such as `APP-112-fix-login` can
  bring its task back into view. If prompted, review the proposed local move before accepting.
  PR checks require access to the relevant repository and an authenticated tool or connection.

Read access is the default for tracker issues. Available writes vary by provider and account.
For example, Jira fields and publishing a comment have separate controls. A local change or pending
request can still be refused by the server. Check the result in the task.
[Integration guide](docs/INTEGRATIONS.md) · [Calendar actions](docs/INTEGRATIONS.md#calendars)

## Data and privacy

- Your tasks and notes live in `state.json`. File contents live separately in `attachments/`. Your
  system credential store holds integration secrets when available. For session-only access,
  sign in again after quitting. Treat exported work as private.
- To move a profile use **Settings → Data**. Check any missing files and the size limit before
  importing on the second computer. Open a file there to verify it. Copying `state.json` alone
  leaves the attachments behind. [Git Sync](docs/DATA.md#sync-all-profiles-with-a-private-git-repository)
  sends **all profiles and calendar data** to a private repository you choose. Review the
  destination and file option before syncing.
- Tabless sends no analytics. The automatic update check contacts GitHub unless disabled. Configured
  accounts, remote repositories and calendar subscriptions can refresh in the background.
  Inspect feedback and remove confidential details before sharing it.

<details>
<summary><b>Explore the desktop views</b></summary>

<p align="center">
  <img src="docs/assets/img/readme/calendar.png" width="100%" alt="Tasks and meetings on the weekly calendar in Porcelain">
</p>

<p align="center">
  <img src="docs/assets/img/readme/board.png" width="100%" alt="Personal board in Orchid with tasks grouped by status">
</p>

<p align="center">
  <img src="docs/assets/img/readme/task.png" width="100%" alt="A Jira ticket, private notes and checklist in Tabless Default">
</p>

<p align="center">
  <img src="docs/assets/img/readme/knowledge.png" width="100%" alt="Markdown note linked to a task in Ember">
</p>

<p align="center">
  <img src="docs/assets/img/readme/quiet.png" width="100%" alt="Today in Linen">
</p>

<p align="center">
  <img src="docs/assets/img/readme/command.png" width="100%" alt="Command palette and search results in Aurora">
</p>

</details>

## Terminal

Use `tabless today` for the plan or `tabless now` for the current task.
Start a separate note or pipe a command’s output into a searchable log.

```sh
tabless note --new "Investigate build 42"
./my_app --debug 2>&1 | tabless note --stdin --title "Build 42"
```

On Windows use `tabless-cli.exe`. The app and the CLI share the same local profiles.
For PowerShell examples and details about the original bytes, see [capturing a terminal log](docs/CLI.md#capture-a-terminal-log).

## Docs

- [First day](docs/TUTORIAL.md) · [Interface glossary](docs/GLOSSARY.md)
- [Keyboard](docs/HOTKEYS.md) — presets and custom bindings
- [Integrations](docs/INTEGRATIONS.md) — connections, read access and optional writes ·
  [Add your tracker](docs/ADD_A_TRACKER.md)
- [Data and backups](docs/DATA.md) — where files live, restores, moving between machines
- [Command line](docs/CLI.md) · [Desktop packages](docs/DISTRIBUTION.md)
- [Building from source](docs/BUILDING.md) — Qt 6.9+, C++20 · [Contributing](CONTRIBUTING.md)

Open **Ctrl+K → Report an issue** to prepare a report. Include the app version, operating system
and steps to reproduce. Review the report and share only redacted log excerpts.

MIT — see [LICENSE](LICENSE). Bundled fonts (Inter, Golos Text, JetBrains Mono) are under the SIL OFL 1.1, see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
