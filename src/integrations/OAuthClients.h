#pragma once

// OAuth app credentials baked into a release build.
//
// Tabless uses public OAuth clients where supported. Optional client
// registration data comes from the release environment. CMake generates
// OAuthClients.gen.h locally in the build tree. Do not treat anything
// shipped in a desktop binary as confidential.
//
// Nothing here is required: an empty value simply hides the browser button for
// that provider and the card falls back to a personal access token. That is
// what a local build, a fork's CI and every test target get.

#if __has_include("OAuthClients.gen.h")
#include "OAuthClients.gen.h"
#endif

// Public client IDs, committed. Overridable through the generated header so a
// fork can point at its own OAuth apps.
#ifndef HEAP_OAUTH_GITHUB_CLIENT_ID
// GitHub OAuth App (owner: sectapunterx), Device Flow enabled. The
// client ID is public by design for device flow — safe to ship, no secret.
#define HEAP_OAUTH_GITHUB_CLIENT_ID "Ov23ctU4qrY60Ac7lRy9"
#endif
#ifndef HEAP_OAUTH_GITLAB_CLIENT_ID
// GitLab.com OAuth app (owner: sectapunterx), Confidential=No → PKCE,
// no secret. The Application ID is public by design for PKCE clients.
#define HEAP_OAUTH_GITLAB_CLIENT_ID "70b8f336ebd850a26e629b82e1388fac9464886befaf85674b402c200fbb9c74"
#endif
#ifndef HEAP_OAUTH_SENTRY_CLIENT_ID
// Sentry API application (owner: sectapunterx), client type Public —
// Sentry stores no secret for it at all, and PKCE takes its place. Committing
// the ID is what makes Sentry sign-in work in a local build and in a fork.
#define HEAP_OAUTH_SENTRY_CLIENT_ID "18d5ba57d09c4c278e5d11fbd07c57a7b9a5bd301358a5a2af6021eb696fccd0"
#endif

// Everything below is supplied by CI, empty otherwise.
#ifndef HEAP_OAUTH_GITHUB_CLIENT_SECRET
#define HEAP_OAUTH_GITHUB_CLIENT_SECRET ""
#endif
#ifndef HEAP_OAUTH_GITLAB_CLIENT_SECRET
#define HEAP_OAUTH_GITLAB_CLIENT_SECRET ""
#endif
#ifndef HEAP_OAUTH_JIRA_CLIENT_ID
#define HEAP_OAUTH_JIRA_CLIENT_ID ""
#endif
#ifndef HEAP_OAUTH_JIRA_CLIENT_SECRET
#define HEAP_OAUTH_JIRA_CLIENT_SECRET ""
#endif
#ifndef HEAP_OAUTH_TRELLO_CLIENT_ID
#define HEAP_OAUTH_TRELLO_CLIENT_ID ""
#endif
#ifndef HEAP_OAUTH_TODOIST_CLIENT_ID
#define HEAP_OAUTH_TODOIST_CLIENT_ID ""
#endif
#ifndef HEAP_OAUTH_TODOIST_CLIENT_SECRET
#define HEAP_OAUTH_TODOIST_CLIENT_SECRET ""
#endif
#ifndef HEAP_OAUTH_ASANA_CLIENT_ID
#define HEAP_OAUTH_ASANA_CLIENT_ID ""
#endif
#ifndef HEAP_OAUTH_ASANA_CLIENT_SECRET
#define HEAP_OAUTH_ASANA_CLIENT_SECRET ""
#endif
#ifndef HEAP_OAUTH_CLICKUP_CLIENT_ID
#define HEAP_OAUTH_CLICKUP_CLIENT_ID ""
#endif
#ifndef HEAP_OAUTH_CLICKUP_CLIENT_SECRET
#define HEAP_OAUTH_CLICKUP_CLIENT_SECRET ""
#endif
