# Add a tracker

Start with the task a developer wants to complete. For example, a Redmine user
wants to see open issues assigned to them, open the correct issue from a card
and keep private notes across refreshes. Use a test account with ordinary read
access and synthetic responses in tests.

## Choose a provider

[ProviderRegistry.cpp](../src/integrations/ProviderRegistry.cpp) defines the
catalogue. A [REST descriptor](../src/integrations/ProviderDescriptor.h) fits
a GET endpoint returning a JSON array at the root or under one key. The
request can use an authorization header or a named token header. Check how
the server identifies an issue, its repository or project and the next page.

Use a custom parser when the transport fits but the JSON needs extra work.
GitHub and GitLab use this approach. For a different request flow, follow
`JiraProvider` or `TrelloProvider`, declare `bespoke` and register the factory
in `makeBespokeProvider`.

## Map one endpoint

Use `redmine()` as a working example. Its descriptor reads open issues for
the signed-in user from `GET /issues.json?assigned_to_id=me&status_id=open&limit=100`.

| Descriptor fields | Redmine example |
| --- | --- |
| `id`, `displayName`, `descKey` | Stable ID `redmine`, label `Redmine`, translation key `settings.int.redmine.desc` |
| `uiFields`, `requiredKeys` | Host and API key, both required |
| `secretKeys` | `token` goes through the credential store |
| `baseUrlTemplate`, `auth` | `{host}` and `X-Redmine-API-Key` |
| `fields.arrayPointer`, `fields.id` | `issues`, then `id` within each object |
| `fields.title`, `fields.body`, `fields.status` | `subject`, `description`, `status.name` |
| `fields.project`, `fields.urlTemplate` | `project.name` and `{baseUrl}/issues/{id}` |
| `paging` | `PageStyle::Offset`, `offsetParam = "offset"`, `pageSize = 100` |

Map the timestamps, priority and assignee where available. Field paths can
index arrays (`assignees.0.login`) and use a fallback (`a|b`). For boolean
completion see `boolStatusField`. Check how native statuses map to personal
columns in [StatusMap.cpp](../src/integrations/StatusMap.cpp).

Other endpoints may use `LinkHeader` or `BodyNext`. For a page number use
`offsetStep = 1`. For an optional project filter, set `scopeKey` and
`selfListPathTemplate` only if the server provides an appropriate unscoped
list. Check two projects with the same issue number. The card must retain
enough context to open the right issue after the filter changes.

## Register and label it

Append the descriptor to `providerCatalog()`. Preserve existing IDs and
ordering. [SettingsIndex.js](../qml/SettingsIndex.js) controls display order
separately. New providers appear under **Others (read-only)** by default.

Add the description to [en.json](../resources/i18n/en.json) and
[ru.json](../resources/i18n/ru.json). Set `icon` for the text fallback.
An optional SVG also needs a resource entry and a `providerLogos` mapping in
[SettingsView.qml](../qml/SettingsView.qml). Check the connection fields
and Settings search in both languages.

Keep the initial integration read-only. A later write needs a separate
permission, an explicit confirmation of the target and change, and a way
to verify the result. See [Confirming changes](INTEGRATIONS.md#confirming-changes-in-a-tracker).

## Test it

Use the helper in [test_rest_providers.cpp](../tests/test_rest_providers.cpp).
For example, the following check uses synthetic JSON and no network.

```cpp
TEST(FieldMapParse, RedmineProject) {
  const QByteArray json = R"({"issues":[{"id":42,"subject":"Review trace","project":{"name":"API"}}]})";
  const auto tasks = parseVia(QStringLiteral("redmine"), json, QStringLiteral("https://redmine.example"));
  ASSERT_EQ(tasks.size(), 1);
  EXPECT_EQ(tasks[0].externalId, QStringLiteral("42"));
  EXPECT_EQ(tasks[0].project, QStringLiteral("API"));
  EXPECT_EQ(tasks[0].url, QStringLiteral("https://redmine.example/issues/42"));
}
```

Also test missing fields, a second page, an interrupted pull and a second
sync with no changes. Verify that a partial result leaves existing cards
and local edits intact. From a configured test build, run
`ctest --test-dir build/tests -R rest_providers --output-on-failure`.

For an authorized manual check, start `tabless --data-dir <empty-directory>`,
then open **Settings → Trackers**. New credentials in this mode last only
until exit. Verify the destination profile, connect and sync twice. Edit a
local note between pulls and check that it survives. Include the supported
scope, limits and tests in the pull request. Update the
[integration guide](INTEGRATIONS.md) and follow [Contributing](../CONTRIBUTING.md).
