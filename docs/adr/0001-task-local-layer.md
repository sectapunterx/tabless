# ADR 0001 — The task’s local layer (`Task.local`)

Accepted on 2026-10-08 for 0.8.0. Implemented in schema 12 and still in
effect in Tabless 0.14.1.

## Context

A developer needs a private checklist, notes, tags, links, draft comments
and a personal priority or deadline on a tracker issue. Previously, a
tracker refresh and a personal change could compete for the same field.
The original decision grouped personal data in one structure and introduced
a single migration for the release.

## Decision

Store the developer’s additions in [TaskLocal](../../src/local/TaskLocal.h).
Keep the tracker’s values and last observed metadata on the task. A tracker
pull, a change of filter or a reconnect must preserve personal work.
Taking the tracker’s version of a conflicting title or description preserves
the local text in the task’s notes.

Planning and sorting use `effectivePriority`, `effectiveDueAt` and
`effectiveDueHasTime` from [Effective.h](../../src/local/Effective.h).
A personal override wins until cleared. Its baseline records the value the
tracker had when the developer made the choice. An ordinary local task
uses its own priority and due date directly.

## Migration from schema 11

[StateSerializer.cpp](../../src/StateSerializer.cpp) moves differences into
`local` where a stored tracker baseline allows comparison. It preserves
personal priority and date overrides, extra labels with their colours, and
edited text. The task regains the tracker values for the migrated fields.
A positive timer total without sessions becomes one undated session. The
total remains available to older readers of that field.

The upgrade writes a pre-migration backup. A build reading a newer schema
opens it read-only. Use a backup from the matching version for a downgrade.

## Current implementation

The local layer now also records sessions, reminders, worklog receipts,
linked reviews and drafts addressed to a particular issue or review.
Tracker refreshes do not publish drafts. A user can approve an external
action, after which Tabless records the result against the relevant item.

Local means personal to the developer. Profile export and optional Git sync
between devices include this data. The state writer omits an empty layer.
[SyncSerializer.cpp](../../src/sync/SyncSerializer.cpp) writes an explicit
representation for comparison. [JsonMerger.cpp](../../src/sync/JsonMerger.cpp)
matches records by address or ID where available and reports competing
changes for review.

When adding a field, update the local serializer, equality checks and
field-count guards. Extend the [local-layer tests](../../tests/test_local_layer.cpp),
[upgrade tests](../../tests/test_upgrade_lossless.cpp) and
[sync tests](../../tests/test_sync_serializer.cpp). Include a case where
an older writer omitted the field.
