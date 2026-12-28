#include "sync/JsonMerger.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

#include <gtest/gtest.h>

using heap::sync::JsonMerger;
using heap::sync::MergeResult;

namespace {

QJsonObject O(const char* json) {
  return QJsonDocument::fromJson(QByteArray(json)).object();
}

}  // namespace

// ─── scalars ──────────────────────────────────────────────────────────

TEST(JsonMerger, NoChange) {
  const QJsonObject b = O(R"({"a":1,"b":"x"})");
  const MergeResult m = JsonMerger::merge(b, b, b);
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged, b);
}

TEST(JsonMerger, LocalOnlyEditTaken) {
  const QJsonObject b = O(R"({"a":1})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"a":2})"), b);
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("a").toInt(), 2);
}

TEST(JsonMerger, RemoteOnlyEditTaken) {
  const QJsonObject b = O(R"({"a":1})");
  const MergeResult m = JsonMerger::merge(b, b, O(R"({"a":9})"));
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("a").toInt(), 9);
}

TEST(JsonMerger, EditEditConflictKeepsLocal) {
  const QJsonObject b = O(R"({"a":1})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"a":2})"), O(R"({"a":3})"));
  EXPECT_FALSE(m.ok);
  ASSERT_EQ(m.conflicts.size(), 1);
  EXPECT_EQ(m.conflicts.at(0).path, QString("/a"));
  EXPECT_EQ(m.merged.value("a").toInt(), 2);  // local kept
}

TEST(JsonMerger, AddAddSameNoConflict) {
  const QJsonObject b = O(R"({})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"k":"v"})"), O(R"({"k":"v"})"));
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("k").toString(), QString("v"));
}

TEST(JsonMerger, SameDraftAddressRequiresOneWholeVersionEvenWhenDifferentPropertiesChanged) {
  const QJsonObject base = O(R"({"local":{"issueDrafts":{"jira/org":{"body":"A","pending":false}}}})");
  const QJsonObject local = O(R"({"local":{"issueDrafts":{"jira/org":{"body":"B","pending":false},"github":{"body":"unrelated"}}}})");
  const QJsonObject remote = O(R"({"local":{"issueDrafts":{"jira/org":{"body":"A","pending":true,"receipt":"OPS-1"}}}})");
  const auto pending = JsonMerger::merge(base, local, remote);
  ASSERT_FALSE(pending.ok);
  ASSERT_EQ(pending.conflicts.size(), 1);
  const auto conflict = pending.conflicts.first();
  EXPECT_EQ(conflict.path, "/local/issueDrafts/jira~1org");
  EXPECT_EQ(conflict.localValue.toObject().value("body").toString(), "B");
  EXPECT_EQ(conflict.remoteValue.toObject().value("receipt").toString(), "OPS-1");
  const auto keep = JsonMerger::merge(base, local, remote, {{conflict, false}});
  ASSERT_TRUE(keep.ok);
  EXPECT_EQ(keep.merged, local);
  const auto take = JsonMerger::merge(base, local, remote, {{conflict, true}});
  ASSERT_TRUE(take.ok);
  const auto drafts = take.merged.value("local").toObject().value("issueDrafts").toObject();
  EXPECT_EQ(drafts.value("jira/org"), conflict.remoteValue);
  EXPECT_TRUE(drafts.contains("github"));
  const auto next = O(R"({"local":{"issueDrafts":{"jira/org":{"body":"A","pending":true,"receipt":"OPS-2"}}}})");
  EXPECT_FALSE(JsonMerger::merge(base, local, next, {{conflict, true}}).ok);
}

TEST(JsonMerger, RevisionAndReplyCannotBeCombinedAcrossDevicesOrWithAWorklogReceipt) {
  const auto base = O(
      R"({"local":{"reviewDrafts":{"a":{"head":"old","body":"A"}},"trackerDrafts":{"b":{"version":"1","value":"B"}},"worklogs":{"s":[{"id":"100","seconds":30}]}}})");
  const auto local = O(
      R"({"local":{"reviewDrafts":{"a":{"head":"old","body":"L"}},"trackerDrafts":{"b":{"version":"1","value":"L"}},"worklogs":{"s":[{"id":"100","seconds":90}]}}})");
  const auto remote = O(
      R"({"local":{"reviewDrafts":{"a":{"head":"new","body":"A"}},"trackerDrafts":{"b":{"version":"2","value":"B"}},"worklogs":{"s":[{"id":"100","seconds":30},{"id":"101","seconds":60}]}}})");
  const auto m = JsonMerger::merge(base, local, remote);
  ASSERT_FALSE(m.ok);
  ASSERT_EQ(m.conflicts.size(), 3);
  EXPECT_EQ(m.merged, local);
  bool session = false;
  for(const auto& item : m.conflicts) {
    session = session || (item.path == QLatin1String("/local/worklogs/s") && item.localValue.isArray() && item.remoteValue.isArray());
  }
  EXPECT_TRUE(session);
}

TEST(JsonMerger, AddAddConflict) {
  const QJsonObject b = O(R"({})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"k":"l"})"), O(R"({"k":"r"})"));
  EXPECT_FALSE(m.ok);
  EXPECT_EQ(m.merged.value("k").toString(), QString("l"));
}

TEST(JsonMerger, RemoteDeleteLocalUnchangedDrops) {
  const QJsonObject b = O(R"({"a":1,"b":2})");
  const MergeResult m = JsonMerger::merge(b, b, O(R"({"a":1})"));
  EXPECT_TRUE(m.ok);
  EXPECT_FALSE(m.merged.contains("b"));
}

TEST(JsonMerger, EditDeleteConflictKeepsLocal) {
  const QJsonObject b = O(R"({"a":1,"b":2})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"a":1,"b":5})"), O(R"({"a":1})"));
  EXPECT_FALSE(m.ok);
  EXPECT_EQ(m.merged.value("b").toInt(), 5);
}

TEST(JsonMerger, NestedObjectRecurseMergesBothFields) {
  const QJsonObject b = O(R"({"o":{"x":1,"y":1}})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"o":{"x":2,"y":1}})"), O(R"({"o":{"x":1,"y":3}})"));
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("o").toObject().value("x").toInt(), 2);
  EXPECT_EQ(m.merged.value("o").toObject().value("y").toInt(), 3);
}

TEST(JsonMerger, CreatedAtEarliestWinsNoConflict) {
  const QJsonObject b = O(R"({"createdAt":"2026-05-01T00:00"})");
  const MergeResult m = JsonMerger::merge(b, O(R"({"createdAt":"2026-04-01T00:00"})"), O(R"({"createdAt":"2026-06-01T00:00"})"));
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("createdAt").toString(), QString("2026-04-01T00:00"));
}

// ─── arrays merged by id ──────────────────────────────────────────────

TEST(JsonMerger, ArrayAddOnEachSideMergesById) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"a"},{"id":"T2","t":"b"}]})");
  const QJsonObject r = O(R"({"tasks":[{"id":"T1","t":"a"},{"id":"T3","t":"c"}]})");
  const MergeResult m = JsonMerger::merge(b, l, r);
  EXPECT_TRUE(m.ok);
  const QJsonArray a = m.merged.value("tasks").toArray();
  ASSERT_EQ(a.size(), 3);
  EXPECT_EQ(a.at(0).toObject().value("id").toString(), QString("T1"));
  EXPECT_EQ(a.at(1).toObject().value("id").toString(), QString("T2"));
  EXPECT_EQ(a.at(2).toObject().value("id").toString(), QString("T3"));
}

TEST(JsonMerger, ArrayElementLocalOnlyEdit) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"b"}]})");
  const MergeResult m = JsonMerger::merge(b, l, b);
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("tasks").toArray().at(0).toObject().value("t").toString(), QString("b"));
}

TEST(JsonMerger, ClocksNeverOverwriteConflictingEdits) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a","updatedAt":"2026-01-01T00:00"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"local","updatedAt":"2026-07-01T10:00"}]})");
  const QJsonObject r = O(R"({"tasks":[{"id":"T1","t":"remote","updatedAt":"2026-07-02T10:00"}]})");
  const MergeResult m = JsonMerger::merge(b, l, r);
  ASSERT_EQ(m.conflicts.size(), 1);
  EXPECT_EQ(m.conflicts.first().path, "/tasks/T1/t");
  const auto picked = JsonMerger::merge(b, l, r, {{m.conflicts.first(), true}});
  EXPECT_TRUE(picked.ok);
  EXPECT_EQ(picked.merged, r);
  const auto newer = O(R"({"tasks":[{"id":"T1","t":"remote again","updatedAt":"2026-07-03T10:00"}]})");
  EXPECT_FALSE(JsonMerger::merge(b, l, newer, {{m.conflicts.first(), true}}).ok);
}

// A tracker's own timestamps are stored nested and under `remote*` names on
// purpose (HEAP-117): a top-level `updatedAt` is heap's last-write clock, and
// `createdAt` gets "earlier wins" at any depth. Named naively, a device that
// merely re-pulled an issue would outrank one that actually edited the task.
TEST(JsonMerger, NestedTrackerTimestampsDoNotDriveElementLww) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a","externalMeta":{"remoteUpdatedAt":"2026-01-01T00:00"}}]})");
  // Local edited the task later by heap's clock; remote only re-pulled, so its
  // tracker timestamp is newer but its own edit is older.
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"local","updatedAt":"2026-07-02T10:00",
                                        "externalMeta":{"remoteUpdatedAt":"2026-01-01T00:00"}}]})");
  const QJsonObject r = O(R"({"tasks":[{"id":"T1","t":"remote","updatedAt":"2026-07-01T10:00",
                                        "externalMeta":{"remoteUpdatedAt":"2026-07-09T10:00"}}]})");
  const MergeResult m = JsonMerger::merge(b, l, r);
  ASSERT_EQ(m.conflicts.size(), 1);
  EXPECT_EQ(m.merged.value("tasks").toArray().at(0).toObject().value("t").toString(), QString("local"));
  EXPECT_EQ(m.merged.value("tasks").toArray().at(0).toObject().value("externalMeta").toObject().value("remoteUpdatedAt"),
            QString("2026-07-09T10:00"));
}

TEST(JsonMerger, ArrayElementBothEditNoTimestampConflict) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"local"}]})");
  const QJsonObject r = O(R"({"tasks":[{"id":"T1","t":"remote"}]})");
  const MergeResult m = JsonMerger::merge(b, l, r);
  EXPECT_FALSE(m.ok);
  ASSERT_EQ(m.conflicts.size(), 1);
  // Without a clock the element merges field by field (APP-244), so the
  // conflict is the one field both sides changed.
  EXPECT_EQ(m.conflicts.at(0).path, QString("/tasks/T1/t"));
  EXPECT_EQ(m.merged.value("tasks").toArray().at(0).toObject().value("t").toString(), QString("local"));
}

// Two devices editing different fields of one element both land.
TEST(JsonMerger, ArrayElementBothEditDifferentFieldsMerges) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a","n":"x"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"a","n":"my notes"}]})");
  const QJsonObject r = O(R"({"tasks":[{"id":"T1","t":"renamed","n":"x"}]})");
  const MergeResult m = JsonMerger::merge(b, l, r);
  EXPECT_TRUE(m.ok);
  const QJsonObject t = m.merged.value("tasks").toArray().at(0).toObject();
  EXPECT_EQ(t.value("t").toString(), QString("renamed"));
  EXPECT_EQ(t.value("n").toString(), QString("my notes"));
}

TEST(JsonMerger, ArrayDeleteVsUnchangedDrops) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1"},{"id":"T2"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1"}]})");  // local dropped T2
  const MergeResult m = JsonMerger::merge(b, l, b);       // remote unchanged
  EXPECT_TRUE(m.ok);
  const QJsonArray a = m.merged.value("tasks").toArray();
  ASSERT_EQ(a.size(), 1);
  EXPECT_EQ(a.at(0).toObject().value("id").toString(), QString("T1"));
}

TEST(JsonMerger, ArrayEditVsDeleteConflict) {
  const QJsonObject b = O(R"({"tasks":[{"id":"T1","t":"a"}]})");
  const QJsonObject l = O(R"({"tasks":[{"id":"T1","t":"edited"}]})");  // local edits
  const QJsonObject r = O(R"({"tasks":[]})");                          // remote deletes
  const MergeResult m = JsonMerger::merge(b, l, r);
  EXPECT_FALSE(m.ok);
  ASSERT_EQ(m.conflicts.size(), 1);
  EXPECT_EQ(m.merged.value("tasks").toArray().size(), 1);  // local kept
  const auto deleted = JsonMerger::merge(b, l, r, {{m.conflicts.first(), true}});
  EXPECT_TRUE(deleted.ok);
  EXPECT_EQ(deleted.merged, r);
}

// ─── opaque (non-id) arrays ───────────────────────────────────────────

TEST(JsonMerger, OpaqueArrayLocalOnlyChange) {
  const QJsonObject b = O(R"({"labels":["a","b"]})");
  const QJsonObject l = O(R"({"labels":["a","b","c"]})");
  const MergeResult m = JsonMerger::merge(b, l, b);
  EXPECT_TRUE(m.ok);
  EXPECT_EQ(m.merged.value("labels").toArray().size(), 3);
}

TEST(JsonMerger, OpaqueArrayBothChangeConflict) {
  const QJsonObject b = O(R"({"labels":["a"]})");
  const QJsonObject l = O(R"({"labels":["a","l"]})");
  const QJsonObject r = O(R"({"labels":["a","r"]})");
  const MergeResult m = JsonMerger::merge(b, l, r);
  EXPECT_FALSE(m.ok);
  EXPECT_EQ(m.merged.value("labels").toArray().size(), 2);  // local kept
}

TEST(JsonMerger, ReorderResolutionKeepsBothEdits) {
  const auto base = O(R"({"statuses":[{"id":"a"},{"id":"b"},{"id":"c"}]})");
  const auto local = O(R"({"statuses":[{"id":"b"},{"id":"a","text":"edited"},{"id":"c"}]})");
  const auto remote = O(R"({"statuses":[{"id":"c"},{"id":"b","color":"green"},{"id":"a"}]})");
  const auto preview = JsonMerger::merge(base, local, remote);
  ASSERT_EQ(preview.conflicts.size(), 1);
  EXPECT_EQ(preview.conflicts.first().path, "/statuses/@order");
  const auto picked = JsonMerger::merge(base, local, remote, {{preview.conflicts.first(), true}});
  EXPECT_TRUE(picked.ok);
  EXPECT_EQ(picked.merged, O(R"({"statuses":[{"id":"c"},{"id":"b","color":"green"},{"id":"a","text":"edited"}]})"));
}

TEST(JsonMerger, RemoteReorderHonoursConcurrentInsertBeforeAnAnchor) {
  const auto base = O(R"({"statuses":[{"id":"a"},{"id":"b"},{"id":"c"}]})");
  const auto local = O(R"({"statuses":[{"id":"a"},{"id":"x"},{"id":"b"},{"id":"c"}]})");
  const auto remote = O(R"({"statuses":[{"id":"c"},{"id":"b"},{"id":"a","text":"edited"}]})");
  const auto merged = JsonMerger::merge(base, local, remote);
  ASSERT_TRUE(merged.ok);
  EXPECT_EQ(merged.merged, O(R"({"statuses":[{"id":"c"},{"id":"x"},{"id":"b"},{"id":"a","text":"edited"}]})"));
}
