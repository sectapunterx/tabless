# Configure browser sign-in for Tabless

Use this guide if you maintain a build or register a client for your own
server. To connect an account using the existing app or a personal token,
see [Connecting a tracker](INTEGRATIONS.md#connecting-a-tracker-users).

A provider grant controls what the account can do. Tabless still begins
with tracker changes disabled. Publishing a change requires the relevant
switch and confirmation in the app.

## Register the client

Register a desktop client with the provider or ask the owner of your
corporate registration for the client ID. Use the registration for the
server you actually connect to. [ProviderRegistry.cpp](../src/integrations/ProviderRegistry.cpp)
defines the following flows and requested scopes.

| Provider | Client and flow | Requested access |
| --- | --- | --- |
| GitHub.com | Public client, Device Flow, Qt 6.9 or later | `repo` |
| GitLab | Public client, authorization code with PKCE | `api` |
| Gitea and Forgejo | Public client on each instance, PKCE | `read:issue write:issue read:user` |
| Sentry | Public client, PKCE | `org:read project:read event:read` |
| Jira Cloud | Atlassian 3LO, client ID and secret | `read:jira-work write:jira-work read:jira-user offline_access` |
| Asana | Client ID and secret, PKCE | `tasks:read projects:read workspaces:read users:read` |
| Todoist | Client ID and secret | `data:read` |
| ClickUp | Client ID and secret | Tabless sends no scope parameter |
| Trello | App API key, token returned in the URL fragment | `read` |

For authorization codes, register **`http://127.0.0.1:51789/`** including
the trailing slash. Todoist uses **`http://localhost:51789/`**. These
host names must match the registration exactly. GitHub Device Flow uses
the code shown in Tabless. For Trello, allow the origin
`http://127.0.0.1:51789`. The loopback listener runs on the computer where
Tabless is open.

- For self-managed GitLab, enter the full host and the instance’s public
  application ID in the connection fields. The built-in GitLab.com ID
  belongs to GitLab.com. Gitea and Forgejo also need an instance client ID.
- For Jira Cloud, allow the Jira API scopes above. Tabless requests consent
  and checks the sites granted by Atlassian. Verify the selected site before
  syncing. [Jira Server and Data Center](INTEGRATIONS.md#jira-server--data-center)
  use manual credentials.
- Redmine uses an API key in Tabless. Mattermost has a separate
  [sign-in flow](INTEGRATIONS.md#mattermost).

## Choose where to supply the client

To configure just one connection, open **Settings → Trackers**, select the
provider and expand **Self-hosted or token** or **Connect by hand** if
shown. Use the OAuth application fields where available. A client you
enter takes precedence over built-in values. For a confidential client,
supply its matching secret too. The Trello manual fields take an API key
and a user token. Its browser flow requires the app key at build time.

For a distributed build, the public IDs for GitHub, GitLab.com and Sentry
are defined in [OAuthClients.h](../src/integrations/OAuthClients.h).
The following optional CMake inputs enable additional providers.

| Provider | Configure-time environment variables |
| --- | --- |
| Jira Cloud | `HEAP_OAUTH_JIRA_CLIENT_ID`, `HEAP_OAUTH_JIRA_CLIENT_SECRET` |
| Trello | `HEAP_OAUTH_TRELLO_CLIENT_ID` |
| Todoist | `HEAP_OAUTH_TODOIST_CLIENT_ID`, `HEAP_OAUTH_TODOIST_CLIENT_SECRET` |
| Asana | `HEAP_OAUTH_ASANA_CLIENT_ID`, `HEAP_OAUTH_ASANA_CLIENT_SECRET` |
| ClickUp | `HEAP_OAUTH_CLICKUP_CLIENT_ID`, `HEAP_OAUTH_CLICKUP_CLIENT_SECRET` |

[The release workflow](../.github/workflows/release.yml) reads repository
secrets of the same names. For a local build, set the environment before
running `cmake -S . -B build`. [CMakeLists.txt](../CMakeLists.txt) also
accepts the same variable names in an untracked `oauth-clients.local.cmake`
at the repository root. Values defined there take precedence over the
environment. Keep credentials out of source control, build logs and
command-line cache arguments.

Configured values go into `build/generated/OAuthClients.gen.h` and the
application binary. **A desktop binary cannot keep an embedded client
secret confidential.** Distribute only registrations approved for this
use. For providers that require confidentiality, use manual credentials
instead. User tokens are stored separately. See [Where secrets live](INTEGRATIONS.md#where-secrets-live).

## Verify a build

The configure log lists providers with supplied values. A listed name
does not prove that the ID and secret match or that sign-in works.
The [OAuth tests](../tests/test_oauth.cpp) and
[provider tests](../tests/test_rest_providers.cpp) run without private
release credentials.

Use an approved test account and a fresh `--data-dir`. Choose **Sign in
with browser**, complete consent, check the account and destination,
then use **Test connection** and **Sync now**. Supply any required
workspace, list or project first. Verify that only the intended data
arrives. In this test mode, Tabless forgets new credentials when you
quit. The provider may still keep the grant active.

| Symptom | Check |
| --- | --- |
| No browser option | Confirm that the build or the connection supplies the client ID. Check the Qt version for GitHub. |
| Missing client secret | Enter both values for the same registration or use manual sign-in. |
| Redirect rejected or sign-in never returns | Compare the callback host, port and trailing slash. Check that the browser runs on the same machine and the local port is available. |
| Sign-in succeeds but no issues arrive | Verify the site, profile, filter, project and account permissions. Check the last sync result. |
