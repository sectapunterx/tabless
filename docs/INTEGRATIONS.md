# Tracker integrations

Issues from external trackers sync into Tabless's columns. The provider layer
is **descriptor-driven**: every tracker is one `ProviderDescriptor` in
[`src/integrations/ProviderRegistry.cpp`](../src/integrations/ProviderRegistry.cpp),
executed by the generic `RestIssueProvider`. Adding a REST tracker is a registry
entry — no networking or UI code. Jira and Trello are the two bespoke exceptions.
Step by step, with a worked example: [Add your tracker](ADD_A_TRACKER.md).

Access tokens never go into `state.json`. Builds with QtKeychain (the Windows
release) keep them in the **OS keychain**; the macOS and Linux release builds
keep them in a `secrets.json` that only your user can read (see below).
See [`docs/DATA.md`](DATA.md) for what does get persisted.

## The rule: every external write is opt-in

The app reads from trackers; it writes to one only where the user switched that
write on. **Every write to an external system sits behind its own switch, per
tracker, and the switch is off by default** — on a new install and on an
updated one alike. The available permissions are listed below:

| Write | Switch | Default |
|-------|--------|---------|
| Change an issue's status when its card moves between columns (GitHub, GitLab, Gitea, Forgejo, Jira) | Settings → Integrations → *tracker* → **Change the status in …** (`integrations.<id>.writeStatus`) | off |
| Edit a Jira issue's title, description, due date, assignee and Smart Checklist from the task (Jira only) | Settings → Integrations → Jira → **Edit the description, checklist and fields** (`integrations.<id>.writeContent`) | off |
| Publish a new comment on a Jira, GitHub or GitLab ticket, PR or MR | Settings → Integrations → *tracker* → **Publish comments** (`integrations.<id>.writeComments`) | off |
| Comments | — never sent, there is no switch | — |

A contributor adding any new write (a label, a PR/MR action, an
assignee…) adds a new switch for it, off by default, and an entry in this
table. Being able to write is not permission to: `writesStatus()` in
`ProviderRegistry` says a tracker *can* take a status, `AppController::
trackerWriteEnabled()` says the user *let* it.

**With the switch off** a move is a local one. The card changes column in
Tabless, nothing is sent or queued, and no later pull moves it back: the column
the user picked is theirs (`mergeStatusOnPull(…, localOwnsColumn)`). A card
the user never moved keeps following the tracker. The tracker's own status is
shown where it does not clutter the card — the tracker badge's tooltip, the
card's keyboard tooltip, and **Status in the tracker** in the editor. Moves
queued by an older version while a tracker was away are not sent either: the
card says **not sent**, clicking it (or **Send the status to the tracker** in
the card menu) sends that one move after the check below, and **Drop the
unsent status** forgets it.

**With the switch on**, every status write is preceded by a fresh look at the
issue (`IntegrationProvider::checkIssue`):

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

Pull-only trackers (Trello, Redmine, Todoist, Asana, ClickUp, Sentry,
Bitbucket) have no switch and are never written to. A tracker that cannot be
asked would get no write at all: a blind write is the thing this rule exists to
prevent.

Updating from 0.7.x turns the write off for every tracker, and the first launch
says so once: "The status in … no longer changes by itself".

### Editing a Jira issue from the task

With **Edit the description, checklist and fields** on for a Jira card, the
task document can change the issue's title, description, due date, assignee
and Smart Checklist items. Only an issue — not a merge or pull request — that
is still in the filter, on a connected and switched-on tracker, can be edited.

Every edit first reads the issue as Jira holds it now. If the field is no
longer what the card last saw, nothing is sent and the card shows a conflict
with Jira's value. A description is written block by block: blocks the user
left as they were go back exactly as Jira sent them (mentions, panels, files);
an edit that would turn one of those into plain text is refused with the
reason, so it can be made in Jira instead. The card shows the new value at
once and goes back if Jira does not take it. Comments are still never sent.

## Finding a ticket, answering it and tracking changes

In Tasks, type `status:` and select a column or a tracker status. The suggestions distinguish a local column from a remote status with the same name. Try `remote:"On Hold" OR status:"In progress"`. The picker quotes multi-word values for you. Use the arrow keys and Enter or Tab to accept, Escape to close, and Ctrl+Space to reopen. Click a filter to edit it. A quick filter applies to every OR group.

The task search also accepts Jira-style equality, for example `status = "On Hold" OR status = "In Review"`. Equality always refers to the tracker status. It works even when a personal column has the same name. To find a specific GitHub issue across repositories, type `acme/api#42` or `acme/api #42`.

**Publish comments** is separate from changing status and Jira fields. Save a draft locally, choose **Send…**, check the target and confirm **Publish**. The account must have permission to comment. A GitLab token limited to reading the API cannot post. A successful response clears only the submitted draft and reloads the discussion. If confirmation is lost, check the discussion before trying again. Sync never submits a draft. This action adds a new comment, not an inline code review or a thread resolution.

With automatic sync and live updates enabled, Tabless checks Jira, GitLab and GitHub for a recently updated issue every 15 seconds while active and every 30 seconds in the background or tray. These are polling intervals. A change triggers a pull. Coming back online or waking also triggers a catch-up. The regular full sync still catches removals and changes outside the quick probe. Battery saver, server backoff and requests already in progress can delay updates. No webhook receiver or admin privileges are required.

For GitLab, include the appropriate merge request roles in Settings → Integrations and enable CI. Include **Author** for MRs you opened without assigning them to yourself. Tabless also checks one of your open MRs at a time, prioritizing running pipelines. A completed run can trigger a notification even when the issue timestamp stays unchanged. With several runs the wait can exceed a single interval. Pipelines with no tracked MR are outside this check. Focus mode, quiet hours and notification preferences still apply.

## Connecting a tracker (users)

Open **Settings → Integrations**. Each card is collapsed; click it to expand.
There are three ways to authenticate, depending on the provider:

| Method | Providers | What you do |
|--------|-----------|-------------|
| **One-click browser** | GitHub, GitLab, Jira, Trello, Todoist, Asana, ClickUp, Sentry, Bitbucket* | Click **Connect with browser**, authorize, done. |
| **Personal access token** | all | Open **Advanced**, fill in the fields, press **Connect**. Fallback everywhere. |
| **Device code** | GitHub | The card shows a short code — enter it on the page that opens. |

\* Only in a build that carries the OAuth app credentials, and Gitea/Forgejo/
self-hosted GitLab only once you register a client ID on your instance. If the
button is missing, see "No browser button?" below — the token path always works.

Signing in tells the tracker who you are, not what to sync. Asana, ClickUp,
Sentry and Bitbucket also need a scope — a workspace, list, org/project or repo;
the card names what is missing and opens **Advanced** at it. GitHub, GitLab and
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
ClickUp, Bitbucket, Sentry) refuse a public client and will not do PKCE-only, so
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

GitHub OAuth Apps can't do PKCE and would need a client secret for the web flow,
which is unsafe to embed. Instead, Tabless uses the **Device Authorization Grant**
(client ID only, no secret). The app is registered:

- OAuth App **heap**, owner `sectapunterx` — <https://github.com/settings/applications/3713650>
- **Enable Device Flow** is checked; scope `repo`.

To recreate: <https://github.com/settings/applications/new> → name `heap`,
homepage `https://github.com/sectapunterx/tabless`, callback `http://127.0.0.1:51789/`,
tick **Enable Device Flow** → Register → copy the **Client ID** into
`HEAP_OAUTH_GITHUB_CLIENT_ID` in `OAuthClients.h`.

### GitLab — done (PKCE, no secret)

Registered on gitlab.com as app **heap** (owner `sectapunterx`), Confidential=No,
scope `api`, callback `http://127.0.0.1:51789/`; the Application ID is committed
as `HEAP_OAUTH_GITLAB_CLIENT_ID`. To recreate:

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

### The confidential five

Todoist, Asana, ClickUp, Sentry and Bitbucket all refuse a public client, so each
needs both halves in `HEAP_OAUTH_<PROVIDER>_CLIENT_ID` / `_CLIENT_SECRET`.
Register at:

| Provider | Where | Notes |
|---|---|---|
| Todoist | <https://developer.todoist.com/appconsole.html> | Scope `data:read`; the token never expires |
| Asana | <https://app.asana.com/0/my-apps> | PKCE *and* a secret; 1h token + refresh |
| ClickUp | Workspace **Settings → Apps** | Scopes are picked on ClickUp's consent screen, not in the URL; token exchange is JSON |
| Sentry | **Settings → Developer Settings → New Public Integration** | Scopes `org:read project:read event:read` |
| Bitbucket | Workspace **Settings → OAuth consumers** | Client credentials go in an HTTP Basic header; tick the `issue` permission; 2h token + refresh |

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

## Mattermost — people, not issues

The one integration that imports **contacts** instead of tasks. Its descriptor
is a `Directory` kind: no issues to pull, no status to map to a column, nothing
to push back.

**Signing in.** Most corporate servers switch personal access tokens off and
leave the OAuth provider disabled (both are System Console settings), so the
primary path is the same credentials you use in the Mattermost app. The password
is sent once to `POST /api/v4/users/login` and never stored — only the session
token it returns, which is stored like any other token. Unless the server URL is
`https` (or loopback), Tabless refuses to send it at all. A personal access
token works too, where your admin allows them.

**What is imported.** Everyone you have a direct-message conversation with, plus
the members of your group DMs, plus the members of any channels you name in
**Also import members of**. Ordinary channels are opt-in on purpose: one
company-wide channel would otherwise import the entire company. Bots,
deactivated accounts and you are skipped, and a channel is read at most 1000
members deep.

**Where they land.** Docs → Contacts, with the person's name, job title (or the
role their permissions imply), handle and where you met them. People you have
DM'd also get an entry in the People rail with the state `idle` — so
`@their.handle` autocompletes, and the rail's pending badge keeps meaning
"people you owe an answer to".

**Your edits win.** Each imported contact remembers what the server last said.
A field still matching that follows the server; a field you changed is yours and
stays. Deleting an imported contact is remembered, so the next sync does not
bring it back — undo reverses that too. Nothing is ever deleted by a sync: a
colleague who leaves simply stops being updated.

**One workspace.** The card binds to the profile it was first synced in, so a
background sync cannot pour your colleagues into an unrelated workspace. A
manual **Sync now** rebinds it to wherever you are.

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

The OS keychain, service `tabless.integrations`, key `<provider>/<field>`
(`github/token`, `gitlab/refreshToken`). Values over ~2 KB (Windows Credential
Manager caps a blob at 2560 bytes) are split across `<key>#0`, `<key>#1`, … .
Tokens a lowkey (`lowkey.integrations`) or heap (`heap.integrations`) install left
in the keychain are moved over on the first start, so there is no signing in again.
A run that must not touch your real data — `--data-dir` / `HEAP_DATA_DIR`, or
the test suites — never opens the keychain: it keeps a `secrets.json` next to its
own `state.json` instead. Builds without QtKeychain always use that file — today
that is the macOS and Linux release builds; the file is readable only by your user.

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
is disconnected or unreachable no longer vanishes: the card shows **not
synced**, and the move is sent after the next successful pull (and its check).
A move made in the tracker in the meantime is a conflict, not an overwrite. On Jira,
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
| Bitbucket | `next` URL in the body |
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

**Rate limits.** A `429` or a `5xx` is retried up to three times, waiting as
long as the server's `Retry-After` header asks (in either the seconds or the
HTTP-date form) and otherwise backing off 1s, 2s, 4s, capped at 30s. A rate
limit that clears this way is not reported — nothing went wrong. A `401`,
`403` or `404` is not retried: it will answer the same however long you wait,
and retrying only delays the message telling you what to fix.
