# Tracker integrations

Issues from external trackers sync into Tabless's columns.
[`ProviderRegistry.cpp`](../src/integrations/ProviderRegistry.cpp) describes
the available fields and operations. Most REST trackers use
`RestIssueProvider`. Jira and Trello have separate providers. See
[Add your tracker](ADD_A_TRACKER.md) for a worked example.

Release builds keep access tokens in the **OS keychain** on Windows, macOS
and Linux. A profile launched with `--data-dir` keeps new credentials only
for that session. Credentials are excluded from `state.json` and Git sync.
See [`docs/DATA.md`](DATA.md) for what does get persisted.

## Choosing a profile and connection

The first pull binds a tracker connection to the active profile. Manual and
background sync both follow that choice. To bind it elsewhere, go to
**Settings → Trackers → tracker → Sync → Profile** and confirm the new
destination. Existing tasks and drafts stay in the original profile.

For two accounts or servers in the same profile, open Jira, GitLab or GitHub
under **Trackers** and choose **Add connection**. Give the connection a
distinct name, confirm, then sign in and set its filter. Use **Connection**
to switch back. Only one connection per tracker updates at a time. Cards
from the other connection remain available locally, even when both accounts
use the same URL and issue numbers. Selecting a connection clears its write
permissions. It never submits drafts or queued changes.

The original connection keeps its keychain entries. Each added connection
has its own keys. If the keychain is locked, unlock it and try again.
If the key is missing, choose **Reconnect** for the unavailable account
and confirm opening it signed out. Sign in again to restore access.
Tabless keeps your current account selected until you confirm.
**Remove connection** removes credentials for that connection on this
device. Tasks and drafts remain on disk.

## Confirming changes in a tracker

The switches under **Settings → Trackers → tracker** start off. Enable
only the operations you need. For each change, check the destination and
the proposed action in the confirmation dialog. The tracker still checks
your account's permissions. Changing the server, account, profile or project
requires granting write permissions again.

| Write | Switch | Default |
|-------|--------|---------|
| Change an issue's status when its card moves between columns (GitHub, GitLab, Gitea, Forgejo, Jira) | Settings → Trackers → *tracker* → **Change the status in …** (`integrations.<id>.writeStatus`) | off |
| Edit a Jira issue's title, description, due date, assignee and Smart Checklist from the task (Jira only) | Settings → Trackers → Jira → **Edit the description, checklist and fields** (`integrations.<id>.writeContent`) | off |
| Publish a new comment on a Jira, GitHub or GitLab ticket, PR or MR | Settings → Trackers → *tracker* → **Publish comments** (`integrations.<id>.writeComments`) | off |
| Create a Jira, GitLab or GitHub issue | **Create issues** (`writeCreate`) | off |
| Log a recorded session against a Jira issue | **Log time in Jira** (`writeWorklog`) | off |
| Approve a GitHub PR or GitLab MR, resolve a thread, or request changes on GitHub | **Submit reviews** (`writeReviews`) | off |
| Ask a code owner to review a PR or MR | **Request a code review** (`writeRequestReview`) | off |
| Retry a failed GitHub Actions or GitLab CI job | **Retry failed jobs** (`writeCi`) | off |
| Mark the matching notification as read on GitHub | **Mark notifications as read on GitHub** (`writeReadState`) | off |

### Moving a card

With status changes off, moving a card changes its local column. A later
pull keeps your choice. Cards you have never moved follow the tracker's
status. Check the original status on the tracker badge or in the task.

If a card has a previous unsent move, enable status changes and choose
**Send the status to the tracker** to review that move. Choose **Drop the
unsent status** to forget it. Tabless checks the issue before each change
using `IntegrationProvider::checkIssue`.

- *Still in the filter?* An issue that no longer is — reassigned, unassigned,
  moved out of the JQL — is not written. The card is marked **outside filter**
  and a dialog names the issue, its status in the tracker now and the target;
  **Send anyway** is the only way out, and Cancel is the default.
- *Still in the status Tabless last saw?* If the tracker moved it meanwhile, nothing
  is sent and the card gets a status conflict (the same side-by-side choice as
  a pull conflict).
- A card already **outside filter** or **gone** is read-only: dropping it in
  another column is refused, with **Open in tracker** / **Archive** in the
  toast, and a queued move for it is held as **not sent**.

| Tracker | Status check | Filter check |
|---------|--------------|--------------|
| Jira | `GET /issue/{key}?fields=status` | search `key = "KEY" AND (<your JQL without ORDER BY>)` |
| GitHub | `GET /repos/{repo}/issues/{n}` | repo filter: the issue lives in the configured repo; "my issues": you are among its assignees (`GET /user`) |
| GitLab | `GET /projects/{id}/issues/{iid}` | same, with `GET /user` and `assignees[].username` |
| Gitea / Forgejo | `GET /api/v1/repos/{repo}/issues/{n}` | same, with `GET /api/v1/user` |

Trello, Redmine, Todoist, Asana, ClickUp and Sentry are read-only.
Existing Bitbucket Issues cards are available as a local archive. Tabless
does not sync them or offer new Bitbucket Issues connections.

Updating from 0.7.x turns the write off for every tracker, and the first launch
says so once: "The status in … no longer changes by itself".

### Editing a Jira issue from the task

With **Edit the description, checklist and fields** on for a Jira card, the
task document can change the issue's title, description, due date, assignee
and Smart Checklist items. Only an issue — not a merge or pull request — that
is still in the filter, on a connected and switched-on tracker, can be edited.

Leaving the title field or closing the task saves your title and description
drafts locally. Use Enter in the title or Ctrl+Enter in the description to
compare the current and proposed values. You can also use **Save to Jira**.
Confirm the issue URL, account and change. Escape in the confirmation leaves
the draft intact. Cancel in the editor discards it.

Each confirmed edit first reads the issue as Jira holds it now. If the field is no
longer what the card last saw, nothing is sent and the card shows a conflict
with Jira's value. A description is written block by block: blocks the user
left as they were go back exactly as Jira sent them (mentions, panels, files);
an edit that would turn one of those into plain text is refused with the
reason, so it can be made in Jira instead. The card shows the new value at
once and goes back if Jira does not take it.

### Creating, linking and transitioning issues

From the task's **Add** menu, choose the tracker issue action. Look up an
existing issue to link it locally, or select a project and create one. Jira
loads the issue types and fields available to your account. Choose the parent
for a subtask and fill in the required fields. When a status change has more
than one transition, choose the intended transition and complete the fields
Jira requests. Missing permissions or unsupported required fields can block
submission. An interrupted create remains pending until you check the result,
so a reconnect cannot silently create a duplicate.

### Logging time in Jira

Open a completed timer session on a Jira issue or a task linked to one.
Choose the exact issue. Review the Jira account, start time, time zones and
duration before sending. Tabless checks your existing Jira worklogs and
offers the first uncovered interval. If there are several gaps, confirm
each one separately. Refresh after an uncertain result to reconcile the
receipt. The worklog uses `adjustEstimate=leave`. The local plan, estimate
and recorded session stay unchanged.

## Finding a ticket, answering it and tracking changes

In Tasks, type `status:` and select a column or a tracker status. The suggestions distinguish a local column from a remote status with the same name. Try `remote:"On Hold" OR status:"In progress"`. The picker quotes multi-word values for you. Use the arrow keys and Enter or Tab to accept, Escape to close, and Ctrl+Space to reopen. Click a filter to edit it. A quick filter applies to every OR group.

The task search also accepts Jira-style equality, for example `status = "On Hold" OR status = "In Review"`. Equality always refers to the tracker status. It works even when a personal column has the same name. To find a specific GitHub issue across repositories, type `acme/api#42` or `acme/api #42`.

**Publish comments** is separate from changing status and Jira fields. Save a draft locally, choose **Send…**, check the target and confirm **Publish**. The account must have permission to comment. A GitLab token limited to reading the API cannot post. A successful response clears only the submitted draft and reloads the discussion. If confirmation is lost, check the discussion before trying again. Sync never submits a draft. This action adds a new comment, not an inline code review or a thread resolution.

With automatic sync and live updates enabled, Tabless checks Jira, GitLab and GitHub for a recently updated issue every 15 seconds while active and every 30 seconds in the background or tray. These are polling intervals. A change triggers a pull. Coming back online or waking also triggers a catch-up. The regular full sync still catches removals and changes outside the quick probe. Battery saver, server backoff and requests already in progress can delay updates. No webhook receiver or admin privileges are required.

On GitLab every fourth successful check with no issue changes also checks the
most recently updated open MR for one selected role. Roles take turns. With
two roles, each is normally checked every two minutes while active or four
minutes in the tray. A change triggers a refresh. After a network failure,
the first successful check after the retry delay also refreshes the list.

Opening a CI notification takes you to the matching request and its CI in
the original workspace. A summary opens the inbox so you can choose the
request. If a newer run replaced the result, check the current inbox.

### Reviewing a change and investigating CI

Choose the PR or MR roles in **Settings → Trackers → tracker**. Include
**Author** for requests you opened without assigning them to yourself. In
the inbox, filter the review list by role and open a request. One Jira issue
can have several linked requests. Check the project and revision before
switching between files, discussions and CI.

Use **Publish comments** for replies and comments on changed lines. Review
decisions and thread resolution have a separate permission. When the head
changes, compare the draft with the new diff before submitting. Resolve
only a thread you are allowed to resolve. Inbox read state stays local
unless you explicitly confirm an update to a matching GitHub notification.
That operation needs an OAuth grant or a classic token with the appropriate
notifications or repository scope.

For GitLab, enable CI to check one open MR at a time. Running pipelines
and temporarily watched requests get priority. The queue shares the polling
intervals above. Several requests, battery saver or a server limit can make
the wait longer. Check the last observation time in the CI panel. A run can
trigger a notification even when the issue timestamp stays unchanged.
Pipelines outside tracked MRs are outside this check. Focus mode, quiet
hours and notification preferences still apply.

Inspect the failed job and log excerpt. A retry can deploy code. GitHub
Actions may also rerun dependent jobs. Check the revision and job before
confirming. After an uncertain response, refresh the run before retrying.
Tabless discards late results for a different connection, revision or run.

## Connecting a tracker (users)

Open **Settings → Trackers**. Select the tracker to see its connection settings.
There are three ways to authenticate, depending on the provider:

| Method | Providers | What you do |
|--------|-----------|-------------|
| **One-click browser** | GitHub, GitLab, Jira, Trello, Todoist, Asana, ClickUp, Sentry* | Click **Connect with browser**, authorize, done. |
| **Personal access token** | all | Open **Advanced**, fill in the fields, press **Connect**. Fallback everywhere. |
| **Device code** | GitHub | The card shows a short code — enter it on the page that opens. |

\* Only in a build that carries the OAuth app credentials, and Gitea/Forgejo/
self-hosted GitLab only once you register a client ID on your instance. If the
button is missing, see "No browser button?" below — the token path always works.

Asana, ClickUp and Sentry also need a workspace, list or organization/project.
The card names what is missing and opens **Advanced** at it. GitHub, GitLab and
Jira need nothing: leave the repo/project/JQL blank and they pull the issues
**assigned to you**, and Jira picks your Atlassian site by itself.

Once connected, **Sync now** pulls issues and **Test connection** validates the
credentials.

**Sentry shows a bare "403 Forbidden"?** Sentry's website refuses some networks
outright, before any sign-in — the login page itself answers 403. Browser
sign-in goes through that website, and so does creating a token, so neither
works from such a network. Its API usually still answers: create an auth token
once from another network (or ask a teammate to), paste it under **Advanced**,
and syncing works from here.

## Enabling one-click OAuth (maintainers)

> Step-by-step registration for every provider — where to click, which scopes,
> which loopback literal — lives in **[OAUTH-SETUP.md](OAUTH-SETUP.md)**. This
> section is the mechanism behind it.

One-click needs an **OAuth app registered with the provider**. Where those
credentials come from depends on what the provider accepts.

A `client_id` is **public by design** (it ships in every binary — the GitHub CLI
does the same), so the ones for public clients are committed in
[`OAuthClients.h`](../src/integrations/OAuthClients.h). A **client secret is
not**, and is never committed. But several providers (Atlassian, Todoist,
ClickUp, Sentry) refuse a public client and will not do PKCE-only, so
for those the choice is "ship a secret" or "no browser sign-in at all". Release
builds take them from CI:

```bash
HEAP_OAUTH_JIRA_CLIENT_ID=… HEAP_OAUTH_JIRA_CLIENT_SECRET=… cmake -S . -B build
```

CMake reads `HEAP_OAUTH_*` from the **environment** and generates
`build/generated/OAuthClients.gen.h`. Deliberately not a `-D`: CI uploads the
whole `build/` tree as an artifact, and a cache variable would leak through
`CMakeCache.txt` and `compile_commands.json`. The configure log prints provider
names only, never values. `release.yml` passes them from repository secrets of
the same name.

Locally, an untracked `oauth-clients.local.cmake` at the repo root works too:

```cmake
set(HEAP_OAUTH_JIRA_CLIENT_ID "…")
set(HEAP_OAUTH_JIRA_CLIENT_SECRET "…")
```

This is **not real secrecy** — `strings tabless.exe` finds an embedded secret, the
same as for any desktop OAuth client. It means an attacker has to extract it
rather than read it in the repo, and it lets the credential be rotated without a
commit.

**Nothing here is required.** An unset variable is an empty value: that
provider's browser button is hidden and the card falls back to a personal access
token. That is what a local build, a fork's CI and every test target get — see
"No browser button?" below.

The loopback redirect URI every OAuth app must register is
**`http://127.0.0.1:51789/`** (`OAuthManager::redirectUri()`; device flow ignores it).

### GitHub — done (Device Flow)

Tabless uses the **Device Authorization Grant** with its public client ID.
The registered client is managed by `sectapunterx` in
[GitHub developer settings](https://github.com/settings/applications/3713650).
It uses Device Flow and the `repo` scope.

To register a new client, use [GitHub OAuth Apps](https://github.com/settings/applications/new)
with the name `Tabless`,
homepage `https://github.com/sectapunterx/tabless`, callback `http://127.0.0.1:51789/`,
tick **Enable Device Flow** → Register → copy the **Client ID** into
`HEAP_OAUTH_GITHUB_CLIENT_ID` in `OAuthClients.h`.

### GitLab — done (PKCE, no secret)

The GitLab.com client uses PKCE and the `api` scope. Its public ID is
`HEAP_OAUTH_GITLAB_CLIENT_ID`. Use the following steps to register a separate client named `Tabless`.

1. <https://gitlab.com/-/user_settings/applications>
2. **Redirect URI:** `http://127.0.0.1:51789/`
3. Uncheck **Confidential** (native/PKCE client).
4. **Scopes:** `api`
5. Save → copy the **Application ID** into `HEAP_OAUTH_GITLAB_CLIENT_ID`.

Self-hosted GitLab: users register the same under their instance and paste the
Application ID under **Advanced** (the host field points the flow at their server).

### Gitea / Forgejo (per-instance)

These are self-hosted, so there is no single client ID to ship. Users create an
OAuth2 application under **Settings → Applications** on their instance
(redirect `http://127.0.0.1:51789/`) and paste the client ID under **Advanced**.

### Providers requiring an application secret

Todoist, Asana, ClickUp and Sentry all refuse a public client, so each
needs both halves in `HEAP_OAUTH_<PROVIDER>_CLIENT_ID` / `_CLIENT_SECRET`.
Register at:

| Provider | Where | Notes |
|---|---|---|
| Todoist | <https://developer.todoist.com/appconsole.html> | Scope `data:read`; the token never expires |
| Asana | <https://app.asana.com/0/my-apps> | PKCE *and* a secret; 1h token + refresh |
| ClickUp | Workspace **Settings → Apps** | Scopes are picked on ClickUp's consent screen, not in the URL; token exchange is JSON |
| Sentry | **Settings → Developer Settings → New Public Integration** | Scopes `org:read project:read event:read` |

### Jira — Atlassian 3LO

<https://developer.atlassian.com/console/myapps/> → **Create → OAuth 2.0
integration**, add the **Jira API** permission with scopes
`read:jira-work write:jira-work read:jira-user offline_access`, and set the
callback to `http://127.0.0.1:51789/`.

Two Atlassian-specific details the flow handles:

- The authorize URL carries `audience=api.atlassian.com` and `prompt=consent`.
  Without `prompt=consent` Atlassian issues no refresh token, and the session
  would die an hour later.
- **A 3LO token is not bound to a site.** It is only accepted at
  `https://api.atlassian.com/ex/jira/{cloudId}`, never at `acme.atlassian.net`.
  After sign-in Tabless calls `/oauth/token/accessible-resources`, picks the site
  (keeping the one the card already names, so a second site can't silently
  repoint synced issues) and caches `cloudId` + `siteUrl` in the card's config.

Atlassian has no PKCE-only mode, so this needs a client secret. Browser sign-in
is **Cloud only**; Server/DC uses a Personal Access Token (below).

### Jira Server / Data Center

A different product behind the same name, and Tabless detects which one it is
rather than asking: it reads `deploymentType` from `{site}/rest/api/2/serverInfo`
on the first request, falling back to the URL (`*.atlassian.net` is Cloud,
anything else self-hosted is Server/DC) when the instance refuses anonymous
reads.

| | Cloud | Server / Data Center |
|---|---|---|
| API | `/rest/api/3` | `/rest/api/2` |
| Credential | account email **+** API token, sent as HTTP Basic | Personal Access Token, sent as `Bearer` |
| Search | `POST /search/jql` | `POST /search` |
| Description | ADF, flattened to text | already plain text |
| Browser sign-in | yes (3LO) | no |

On Server/DC, **leave the Email field empty** and paste a Personal Access Token
from **your avatar → Profile → Personal Access Tokens**. An instance too old for
PATs still works: fill in your username and it falls back to HTTP Basic.

Either way this is the **Advanced** path, not the browser one: open Advanced,
fill in **Base URL** (your own host, prefix and all) and the token, then press
**Connect**. Atlassian's browser sign-in only ever grants Cloud sites, so on a
self-hosted instance it signs in and reaches nothing — the card says so and
points here.

### Trello — token in the fragment

<https://trello.com/power-ups/admin> → your Power-Up → **API key**. Trello has
no authorization-code grant at all: `/1/authorize` returns the token in the URL
**fragment**, which a browser never puts on the wire. The loopback listener
serves a page whose script posts the token back and then scrubs the address bar.

No secret is involved — the app key is public, it appears in every authorize
URL — but the key's **allowed origins must include `http://127.0.0.1:51789`**
or Trello refuses the redirect. Only `HEAP_OAUTH_TRELLO_CLIENT_ID` is needed.

### Redmine — no OAuth

Redmine ships no OAuth 2.0 provider at all. The REST API only takes an API key
(**My account → API access key**), sent as `X-Redmine-API-Key`. This is not a
gap in Tabless and will not change until Redmine itself changes.

## No browser button?

The card offers **Connect with browser** only when this build can run the flow
with no help from you. It is hidden when any of these is true:

| Reason | What to do |
|--------|------------|
| You built Tabless yourself, and the provider needs a client secret | Register your own OAuth app and pass `HEAP_OAUTH_<PROVIDER>_CLIENT_ID/_SECRET` at configure time, or paste a client ID under **Advanced** |
| Self-hosted provider (Gitea, Forgejo, self-managed GitLab) | There is no single app to ship — register one on your instance and paste its client ID under **Advanced** |
| The provider has no OAuth at all (Redmine) | Use the API key; this is not going to change |
| GitHub on a build against Qt < 6.9 | The device grant needs Qt 6.9 (`OAuthManager::deviceFlowAvailable()`); use a token |

In every case the personal-access-token path under **Advanced** is fully
supported — it is not a degraded mode. It is also there on cards that *do* show
the browser button: open **Advanced** and the **Connect** button appears beside
**Test connection**, which is how you reach a self-hosted instance the vendor's
OAuth gateway has never heard of.

## Mattermost

In **Settings → Trackers → Mattermost**, enter your server address and
sign in with your Mattermost credentials. Tabless sends the password to
`POST /api/v4/users/login` over HTTPS or loopback. It stores only the session
token the server returns. A personal access token also works where your
administrator permits one.

The local directory includes your direct message contacts, members of group
DMs and members of channels you name in **Also import members of**. A channel
read covers up to 1000 members. Tabless skips bots, deactivated accounts and
your own account. It keeps names, roles, handles and channels. Direct message
contacts start in People as `idle` so they appear in completion without
adding to the pending count.

A sync follows server changes to fields you have left untouched. Your own
edits stay in place. A colleague who leaves stays in the local directory.
Deleting an imported contact prevents the next sync from bringing them back.
Undo restores that link.

The first sync binds this connection to a profile. Check the profile under
the integration’s sync settings before importing contacts. Moving the
connection to a different profile requires confirmation.

### Read a conversation and reply

Open **Who to message**, choose a person and the conversation on their card.
For a colleague imported from a channel, select **Mattermost** in the contact
picker or press **Ctrl+Enter** to open their card without creating a pending
question. Check the server and account if two people share a name.
A missing direct channel requires separate permission to open. Opening it
sends no message. Imported group and team channels allow thread replies
visible to that channel. Open the thread to see the audience.

Use **↑** and **↓** in the message list, then **Enter** to open a thread.
**Alt+←** returns to the channel and **F5** refreshes the conversation.
Tabless shows attachment counts. Posts stay in memory while the conversation
is open. Unsent drafts stay in memory separately for each local question
and conversation thread. A local pin records the thread ID. Your local
question, reminder and reply status stay independent of the conversation.

Allow that message and press **Ctrl+Enter** to review. Check the recipient
or channel, account, thread and text, then confirm **Send**. Tabless checks
the account, membership, recipient and thread again. It reports success
only after Mattermost returns the new post with a matching destination and
author. If your session expires, sign in again. For a changed thread, a
network failure or an uncertain result, refresh and check the latest posts
before trying again. Tabless never automatically retries a message.

## Calendars

Open **Settings → Calendar → Calendar sources**. Use **Refresh now** to check
a source after connecting or after resuming your VPN. Check the last
successful refresh before relying on a gap in Today. The refresh interval
is a polling interval. The server may publish changes later.

| Source | Reading | Changes you can confirm |
| --- | --- | --- |
| ICS link | The feed supplies the dates. Polling starts at 5 minutes. | Personal alerts in Tabless only. |
| CalDAV | Enter a DAV root, principal, calendar home or calendar URL. Tabless discovers event collections on that server. Polling starts at 5 minutes. | Move a timed appointment, reschedule as organizer or answer a supported invitation. |
| Classic Outlook on Windows | The default calendar of the local desktop app. Polling starts at 1 minute. When Outlook reports changes, a safety poll runs every 30 minutes or longer. | Change your Outlook reminder, move or delete a personal appointment, reschedule or cancel as organizer, or answer an invitation. |

CalDAV and Outlook read from midnight 14 days ago up to midnight 92 days
ahead. The end is exclusive. A personal alert in Tabless applies only to
the selected occurrence on this device. Meeting data, response matching and
export settings are described in [Calendar data](DATA.md#calendar-data-and-time-blocks).

If your CalDAV password expires, use **Update password** next to the source.
Check the account and address, then retry. Tabless tries the replacement
once and keeps the previous credential until a complete read succeeds.
Your personal reminders and local meeting links stay in place. Calendar
changes return to read-only mode.

### Respond or reschedule

Open the meeting, verify the account and choose **Allow changes this
session**. The permission belongs to this source and profile. Each change
has its own confirmation with its scope and who may receive a message.
**Switch to read only** revokes permission. Restarting also clears it.

* Outlook checks the appointment again before acting. A response submitted
  to desktop Outlook can still await delivery. A reminder change saves your
  own alert without sending a meeting update.
* CalDAV requires verified write access and a strong ETag. Sending an
  invitation update or response also requires automatic scheduling,
  matching ownership or a unique guest, and the corresponding scheduling
  permission. A reply to a simple series applies to the whole series.
  Events with unsupported exceptions remain read-only. Tabless checks the
  current version, writes conditionally with `If-Match` and reads the event
  back to verify it. A saved response does not prove delivery to an inbox.

If the event changed, the server refused access or the result is uncertain,
refresh the source and inspect the current meeting before deciding whether
to confirm a new change. A calendar that only publishes an ICS feed cannot
accept an RSVP. You can still change its reminder in Tabless.

## How auth is applied

`RestIssueProvider::buildRequest` sends the token per the descriptor's `AuthRecipe`
(GitHub `token `, GitLab `PRIVATE-TOKEN`, …). An **OAuth** access token is always
sent as `Authorization: Bearer` regardless — the config carries `authMode=oauth`,
set when a browser sign-in succeeds. PAT and OAuth therefore coexist on one card.

## Token refresh

Short-lived OAuth tokens (GitLab ~2 h) are renewed automatically. Before a sync
or a status write-back, `AppController::ensureFreshToken` checks the stored
`tokenExpiresAt`; within a minute of expiry it spends the refresh token
(`OAuthRefresh.h`, a plain form POST that also works on Qt 6.4). A session with
no recorded expiry gets one refresh-and-retry on its first `401`. Providers
rotate the refresh token, so the new one is stored **before** the new access
token. Only the token endpoint refusing the grant itself — `invalid_grant` and
friends, or a `400`/`401` — drops the card back to disconnected and asks you to
sign in again. No answer at all (offline, DNS, a 30 s timeout, a captive
portal), a `5xx` or a `429` keeps you signed in: the card says **offline**, the
refresh is retried after 15 s, 30 s, 1 min … up to every 15 minutes, and the
next successful pull clears it. `tokenExpiresAt` is stored in UTC with its
offset (`…Z`); a value written by 0.5.2 or older, without an offset, is read as
the local time it was. GitHub device-flow tokens don't expire, so there is
nothing to refresh.

## Where secrets live

The keychain service is `tabless.integrations`. Each field has a separate
entry such as `github/token` or `gitlab/refreshToken`. Long values are stored
in parts. Tabless publishes the new set after all parts have been written.
Older entries are still readable.

On upgrade, Tabless migrates each usable entry from an existing
`secrets.json` and checks the value read back from the keychain before
removing that entry from the file. If the keychain is locked, unlock it and
retry. The old file can still contain unencrypted credentials until this
succeeds. Keep it private and out of shared folders and backups.

A redirected data folder (`--data-dir` or `HEAP_DATA_DIR`), Qt test profile
or developer build without QtKeychain keeps new credentials only in memory.
These configurations cannot migrate a previous credentials file. To rotate
credentials for that folder, forget the old connection, then sign in again
for this session.

## What a pulled issue brings with it

A mirrored issue becomes an ordinary task carrying the tracker's own view of
it: assignee, reporter, issue type, project, milestone, comment count, due
date, label colours, and the created/updated timestamps. The card shows a
provider badge and the tracker's key (`#1234`, `PROJ-123`); `O` opens the
issue in your browser; the editor lists the rest in a read-only strip.

Not every provider exposes every field, and two are skipped on purpose:
Jira's comment count (asking for it inlines every comment body of all 100
issues in the search response) and Redmine's (it needs a per-issue request).
Asana's tags are not requested either — `tags:read` is not among the scopes
the card asks for, and an unscoped field fails the whole request.

The tracker owns a task's due date only while you have not touched it. Edit
or snooze the deadline and it becomes yours: later syncs leave it alone, and
a due date removed upstream no longer clears it.

## When both sides changed something

Title, description and priority merge three-way against what the tracker sent
last time: a field you edited here survives a sync that did not touch it, and
a field only the tracker changed follows the tracker. When **both** changed,
your version is kept, the card carries a **conflict** chip, the sync toast names
it, and the editor shows the tracker's version with **Use tracker version** /
**Keep mine**. Keeping yours re-flags the card the next time the tracker changes
that field again. Labels merge the same way by name: a label removed in the
tracker is removed here, one you added or removed here stays that way.

## Changing the filter

A sync that no longer returns an issue only means "gone" when the card's filter
(repo, project, JQL, board, host…) is the one the card was last pulled under.
Switch a card from a repo to "my issues", or edit the JQL, and the cards the new
filter does not cover are marked **outside filter** instead — still live issues,
kept as they are. The integration card offers to archive them in one go.

## Moves while a tracker is away

With **Change the status in …** on, moving a mirrored card while its tracker
is disconnected or unreachable leaves the move on the card. Once the tracker
is available, check the current status and confirm the move. If the status
changed upstream, resolve the conflict first. On Jira,
where the workflow decides which moves exist, each pull also asks for every
issue's available transitions; a drop into a column none of them maps to is
refused on the spot, with a toast naming the columns the issue can go to.

## Writing back from "my issues" mode

With repo/project blank, a sync pulls the issues assigned to you across every
repo, so there is no single repo to write to. Each such issue remembers the repo
it came from, and moving its card writes to **that** repo — never to the
configured one, where the same number is a different issue. An issue whose repo
the tracker did not name stays read-only. All of this only applies with the
tracker's write switch on.

## How much a sync pulls

Every tracker caps a list response — 100 issues for GitHub and GitLab, 50 for
Gitea and Sentry, 100 for Jira. The sync follows the continuation the API offers
until the tracker says there is no more, or until it has read **20 pages**,
whichever comes first. One sync therefore mirrors at most a couple of thousand
issues and always terminates, even against a server that keeps claiming another
page.

| Tracker | How it says "there is more" |
| --- | --- |
| GitHub, GitLab, Gitea, Forgejo, Sentry | `Link: <…>; rel="next"` header |
| Todoist, Asana | a cursor in the body, handed back as a query parameter |
| Redmine, ClickUp | neither — the offset is stepped until a page comes back short |
| Jira Cloud | `nextPageToken` |
| Jira Server/DC | `startAt` row offset |
| Trello | one request returns everything |

A next link is followed only when it points at the same host and scheme as the
request that produced it. The link is server-supplied and the request carries
your token; following it off-origin would hand the token to whoever wrote it.

If a page fails part-way through a walk, the pages already read are still
merged and a second toast says how far it got — losing 100 real issues because
page 3 timed out would be the worse answer. Hitting the 20-page cap reports the
same way, so a truncated sync is never silent.

**Rate limits.** A throttled source may delay both full pulls and quick
checks. GitLab and GitHub can supply a retry time or a rate-limit reset time.
The CI panel shows when the next check can run. A permissions error may
require signing in again or enabling the relevant action after access is
restored. A retry of a read never authorizes a new write.
