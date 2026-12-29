# State migration fixtures

Each JSON file is a synthetic `state.json` written by the named release.
Keep these files unchanged so a later build still reads the original format.

| Files | Schema | Coverage |
| --- | --- | --- |
| `v0.4.7.json` | 3 | Early profile format |
| `v0.4.9.json` | 4 | Profile data before rank migration |
| `v0.5.1.json` | 9 | Shared time flag |
| `v0.5.3.json` | 10 | Separate deadline and schedule flags, distinct ranks |
| `v0.5.4.json`, `v0.7.2.json` | 11 | Task attachment references and saved views |
| `v0.8.0.json` | 12 | Local task data and the historical example profile |

[The fixture tests](../../test_state_fixtures.cpp) discover every `*.json`
here. They check task, event and contact IDs and names, attachment IDs and
a note containing `Планёрка` after loading and again after saving and
reopening. The attachment payloads are intentionally absent.
[The upgrade tests](../../test_upgrade_lossless.cpp) also compare schema 11
fields before and after migration.

When [`kSchemaVersion`](../../../src/StateSerializer.h) changes, add a
`v<release>.json` fixture generated with that release’s code. Start
`AppController` in an isolated Qt test data directory. Use one synthetic
profile with tasks, events, contacts and a note containing the marker.
Save, inspect the JSON for the expected schema and copy only that file here.
Keep real profiles, private URLs and credentials out of fixtures.
