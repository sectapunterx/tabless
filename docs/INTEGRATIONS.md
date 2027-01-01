# Tracker integrations

Trackers are optional. Your board, estimates, calendar and notes work
offline without an account. [Start with a local task](TUTORIAL.md).

If you connect a tracker, Tabless starts with read-only access. Choose
the account, project and profile you want to use. Changes to the tracker
require separate permission and explicit confirmation.

## Connecting a tracker (users)

1. Select the destination profile and open **Settings → Trackers**.
   Expand **Others (read-only)** for Redmine, Todoist, Trello, Asana or
   ClickUp.
2. Select **Sign in with browser** if available. GitHub displays a device
   code to enter in the browser. For manual credentials, open **Self-hosted
   or token** or **Connect by hand** if the fields are hidden.
3. Enter the server and scope shown below. For corporate SSO or SAML, use
   an API credential approved by your organization. Keep your account
   password out of tracker token fields.
4. Use **Test connection** to check access. For a manual connection, choose
   **Connect**. Verify the destination and use **Sync now**. Check the
   resulting issues and the last sync time. A successful connection test
   does not confirm that the filter matches any issues or grant write access.

| Tracker | Manual sign-in and scope |
| --- | --- |
| Jira Cloud | Base URL, account email and API token. Blank JQL uses `assignee = currentUser() ORDER BY updated DESC`. |
| Jira Server or Data Center | Full server URL and a personal access token. Leave **Email** empty for a bearer token. See [server setup](#jira-server--data-center). |
| GitLab | Host and access token. Enter a project ID or `group/project`, or leave it blank for assigned issues. The default host is GitLab.com. |
| GitHub | GitHub.com access token. Use `owner/repo` or leave it blank for assigned issues. |
| Gitea or Forgejo | Host and token. A blank repository searches across accessible repositories. |
| Sentry | Sentry.io token, organization slug and project slug. Open an issue to fetch the latest event. A decision or note stays local. |
| Redmine | Host and API key for open issues assigned to you. |
| Todoist | API token for active tasks. |
| Trello | API key and token. Optionally select a board. |
| Asana | Access token and workspace ID. |
| ClickUp | Access token and list ID. |

Existing Bitbucket Issues cards remain available locally. Tabless has no
new connections or sync for that source. For messaging and meetings, see
[Mattermost](#mattermost) and [Calendars](#calendars).

### Jira Server / Data Center

Enter the full site URL, including any context path such as `/jira`.
Tabless checks `/rest/api/2/serverInfo` and falls back to the host name if
the deployment type is unavailable. It uses API v2 on Server and Data
Center and v3 on Cloud. With a username in the email field Tabless uses
HTTP Basic, so check that your organization supports that combination
before using it. Atlassian browser sign-in only grants access to Cloud
sites. After a Cloud sign-in, verify the site selected from the account’s
accessible resources.

### No browser button?

Availability depends on the client registration, server and build.
For self-managed GitLab, Gitea and Forgejo, use a client ID registered on
your instance or connect manually. Redmine uses an API key. For registration
details and the exact callback URLs see [OAuth setup](OAUTH-SETUP.md).

## Choosing a profile and connection

The first pull binds the connection to the active profile before the
request starts. Tabless checks that profile when it processes the answer.
Switch back to the bound profile for manual sync and background updates.
To change the destination, open **Settings → Trackers → tracker → Sync →
Profile** and confirm the new choice. Existing tasks and drafts stay in
the original profile.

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

<a id="the-rule-every-external-write-is-opt-in"></a>

## Confirming changes in a tracker

Under **Settings → Trackers**, open the tracker and enable only the
operations you need. Check the account, destination and proposed change
in each confirmation dialog. The server still checks your permissions.
After changing a server, account, profile or project, review the switches
again. A rejected or interrupted request can leave local work pending.
Check the remote result before repeating a change.

| Permission | Available actions |
| --- | --- |
| Change status in … | Move or complete an issue in Jira, GitHub, GitLab, Gitea or Forgejo |
| Edit the description, checklist and fields | Change a Jira title, description, due date, assignee or Smart Checklist |
| Publish comments | Comment on Jira, GitHub or GitLab, including supported review replies and line comments |
| Create issues | Create a Jira, GitLab or GitHub issue |
| Log time in Jira | Submit a recorded session or part of it |
| Submit reviews | Approve a GitHub PR or GitLab MR, resolve a supported thread or request changes on GitHub |
| Request a code review | Ask a code owner to review a PR or MR |
| Retry failed jobs | Retry a failed GitHub Actions or GitLab CI job |
| Mark notifications as read on GitHub | Update a matching GitHub notification |

### Moving a card

With status changes off, moving an issue changes its local column. These
moves do not queue writes. A later sync can show a different tracker
status alongside your column. A PR or MR card moves only locally and only
when enabled for that provider.

With status changes on, Tabless checks the issue’s current status and
scope before sending a move. For a cross-project search, the issue’s
own repository or project identifies the target. An ambiguous destination
blocks the change.

- If the issue changed status, resolve the conflict first.
- If the check discovers that the issue left your filter, inspect the
  current and target statuses. **Send anyway** requires a separate choice.
  A card already marked outside the filter or gone cannot be dragged to
  issue a remote change.
- If the server is unavailable, the card can show an unsent move. Review
  the move when access returns, or discard the pending status. A retry
  still requires permission and confirmation.
- Jira offers workflow transitions. A known workflow can rule out a column
  before the drop. When several transitions fit, select the intended one
  and fill in the required fields.

### Editing a Jira issue from the task

With **Edit the description, checklist and fields** on for a Jira card, the
task document can change the issue's title, description, due date, assignee
and Smart Checklist items. The issue must still match your filter. Keep the
connection active while you edit.

Leaving the title field or closing the task saves your title and description
drafts locally. Use Enter in the title or Ctrl+Enter in the description to
compare the current and proposed values. You can also use **Save to Jira**.
Confirm the issue URL, account and change. Escape in the confirmation leaves
the draft intact. Cancel in the editor discards it.

Tabless checks the current Jira fields before sending a confirmed edit.
Conflicting changes require review. Untouched structured blocks in a Cloud
description keep their original formatting. Tabless refuses an edit that
would flatten unsupported content such as mentions or panels.

Select **Jira fields** on the task to fetch the current issue with the
field names and values visible to your account. Search by label, field ID
or value. **With values** hides empty rows. These details are read on
demand and do not become properties on your personal board.

### Creating, linking and transitioning issues

From a task’s **Add** menu, look up an existing issue to link it locally
or select a project and create an issue. Jira loads the issue types and
fields on your account’s create screen. To create a sibling issue, open the
parent or epic by its key, even if it is outside your board. Its preview
does not import the parent. Select the action to create a subtask or an
issue in the epic. The available types and parent link depend on the
project, Jira deployment and your permissions.

Fill in fields such as Reporter, Assignee, Target start and Due date when
Jira offers them. Search for a person and select the result. For dates,
use the calendar or press Alt+Down. Choose **Customize fields** to save
selected values as defaults or hide optional fields. Saved defaults apply
only to new issues in the same profile, connection, project and issue type.
They stay on this device. A restored draft keeps your edits. To stop
using a default, clear it in **Customize fields** and save the settings.

Use the field search or expand **Hidden fields** to change a hidden value
for one issue. Hiding a field does not clear it. Check the values on the
confirmation screen before creating the issue. Values assigned by Jira
itself can differ from those shown when the form opened. Missing permissions
or required fields with an unsupported format can block submission. If
the response is lost, check the pending request before trying again.

### Logging time in Jira

Open a completed timer session on a Jira issue or a task linked to one.
Choose the exact issue. Review the Jira account, start time, time zones and
duration before sending. Tabless checks your existing Jira worklogs and
offers the first uncovered interval. If there are several gaps, confirm
each one separately. Refresh after an uncertain result to reconcile the
receipt. The worklog uses `adjustEstimate=leave`. The local plan, estimate
and recorded session stay unchanged.

## Finding a ticket, answering it and tracking changes

Type `status:` in Tasks and choose a personal column or a tracker status.
The picker quotes multi-word values. Use the arrow keys and **Enter** or
**Tab** to accept, **Esc** to close and **Ctrl+Space** to reopen. Click a
filter to edit it. A quick filter applies to every OR group.

- `remote:"On Hold" OR status:"In progress"` combines two alternatives.
- `status = "On Hold" OR status = "In Review"` uses tracker statuses even
  when a personal column has the same name.
- `acme/api#42` or `acme/api #42` narrows a GitHub issue to one repository.

For a new comment, save a local draft, choose **Send…**, check the target
and confirm **Publish**. A GitLab token limited to reading the API cannot
post. A successful response clears the submitted draft and reloads the
discussion. If the result is uncertain, check the discussion before
retrying. Sync never publishes a draft.

### Update timing

With automatic updates enabled for the connection and **Live updates** on,
Tabless polls Jira, GitLab and GitHub for a recently updated issue every
15 seconds while active or 30 seconds in the background or tray. These
checks run in the bound profile. They require no webhook or administrator
access. A change triggers a pull. Waking or regaining connectivity can
trigger a catch-up. The scheduled full sync also catches changes outside
the quick check. Its timer is separate from **Live updates**.

Battery saver can stretch checks to 15 minutes. A failed request, a
server limit or another request in progress can delay updates further.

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

Open Discussions to read replies alongside their code. Select the file
and line to jump to the diff. Esc returns to the conversation. In large
diffs use Ctrl+F (Cmd+F on macOS) to search the loaded change and F7 or
Shift+F7 to step through changes. Provider limits can leave part of a diff
unavailable. The revision picker compares available versions. To test a
change locally, create a separate worktree from a matching repository.
Your current checkout stays on its branch.

Select drafts together to review their text and target before confirming
a batch. Check each outcome before retrying. Some services send separate
requests, so an earlier comment may already have reached the server.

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

## Token refresh

Tabless checks short-lived OAuth credentials before a sync or write.
When a refresh token is available, renewal starts within a minute of
expiry. A rejected grant can require signing in again. A network failure
keeps the session and delays the next attempt. Automatic retries normally
start after five minutes and double up to a day. Check the connection
after reconnecting your VPN.

## Where secrets live

Release builds use the OS keychain on Windows, macOS and Linux. Tracker tokens are excluded from `state.json` and Git sync. Keep the
[local data folder](DATA.md#where-your-data-lives) private.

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

The card shows the source and issue key. Open it for available details
such as assignee, reporter, project, issue type, milestone, labels and
timestamps. The fields depend on the provider. A personal date, priority,
tag or note stays in Tabless’s [local layer](adr/0001-task-local-layer.md)
when the tracker changes.

## When both sides changed something

When title, description or priority changes on both sides, Tabless compares
them with the last known tracker version. A conflict keeps your work for
review. Compare the versions on the card. Choosing the tracker’s title
or description preserves your previous text in the task’s notes.
Keeping your version can raise a new conflict on a later upstream edit.
Personal tags stay separate from the tracker’s labels.

## Changing the filter

Changing the repository, project, host, board or JQL can leave existing
cards outside the new scope. Local work stays available. A missing issue
can also reflect changed visibility or assignment. Check the source before
archiving a card. A partial pull cannot establish that an issue disappeared.

## How much a sync pulls

Paginated issue lists stop after 20 pages at most. Actual page sizes
depend on the provider. A partial pull can update the issues already read.
Check the reported limit or failure before treating the list as complete.

| Tracker | How it says "there is more" |
| --- | --- |
| GitHub, GitLab, Gitea, Forgejo, Sentry | `Link: <…>; rel="next"` header |
| Todoist, Asana | Cursor in the response body |
| Redmine, ClickUp | Offset for Redmine, page number for ClickUp |
| Jira Cloud | `nextPageToken` |
| Jira Server/DC | `startAt` row offset |
| Trello | Single list request |

A throttled source may delay both full pulls and quick
checks. GitLab and GitHub can supply a retry time or a rate-limit reset time.
The CI panel shows when the next check can run. A permissions error may
require signing in again or enabling the relevant action after access is
restored. A retry of a read never authorizes a new write.

For implementation details see [Add a tracker](ADD_A_TRACKER.md) and
[the provider catalogue](../src/integrations/ProviderRegistry.cpp).
