// The local layer as the UI works it (APP-236…241, 246, 250, 251): what the
// AppController API does with Task.local, end to end through the model. The
// "no sync path writes local" matrix lives in test_local_layer.cpp; this file
// covers each feature's own behaviour, plus the pull cases that feature adds.

#include "AppController.h"
#include "Models.h"
#include "StateSerializer.h"
#include "TaskPlanIndex.h"

#include "integrations/IntegrationTypes.h"
#include "local/Effective.h"
#include "local/Sessions.h"

#include <QApplication>
#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMimeData>
#include <QSignalSpy>
#include <QStandardPaths>

#include <gtest/gtest.h>

#include <memory>

using heap::integrations::ExternalTask;

namespace {

class LocalFeatures : public ::testing::Test {
 protected:
  void SetUp() override {
    // CI runs seen by an earlier test (or run) are not this one's.
    QFile::remove(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/ci-seen.json"));
    app_ = std::make_unique<::AppController>();
    app_->tasks()->reset({});
    app_->setLanguage(QStringLiteral("en"));
    app_->setAppSettingsJson(QStringLiteral("{}"));
    QJsonObject settings;
    settings.insert(QStringLiteral("integrations"),
                    QJsonObject{{QStringLiteral("github"), QJsonObject{{QStringLiteral("repo"), QStringLiteral("acme/app")}}}});
    app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  }

  void TearDown() override {
    app_->setAppSettingsJson(QStringLiteral("{}"));
    app_.reset();
  }

  static ExternalTask issue(const QString& number, const QString& priority = QStringLiteral("medium")) {
    ExternalTask e;
    e.providerId = QStringLiteral("github");
    e.externalId = number;
    e.url = QStringLiteral("https://github.com/acme/app/issues/") + number;
    e.title = QStringLiteral("issue ") + number;
    e.body = QStringLiteral("body");
    e.status = QStringLiteral("open");
    e.project = QStringLiteral("acme/app");
    e.priority = priority;
    return e;
  }

  void merge(const QVector<ExternalTask>& issues) {
    app_->mergeExternalTasks(QStringLiteral("github"), QStringLiteral("gh-"), issues, true);
  }

  QString addLocal(const QString& id, const QString& title = QStringLiteral("local task")) {
    Task t;
    t.id = id;
    t.title = title;
    t.status = QStringLiteral("todo");
    t.priority = QStringLiteral("P2");
    t.statusChangedAt = QDateTime::currentDateTime();
    app_->tasks()->upsert(t);
    return id;
  }

  const Task* task(const QString& id) const {
    const int row = app_->tasks()->indexOfId(id);
    return row >= 0 ? &app_->tasks()->items().at(row) : nullptr;
  }

  QStringList searchIds(const QString& text) const {
    return app_->compileSearch(text).value(QStringLiteral("ids")).toStringList();
  }

  std::unique_ptr<::AppController> app_;
};

}  // namespace

// ── APP-238: my priority and due over the tracker's ──

TEST_F(LocalFeatures, ProfileListDistinguishesTheSameTaskIdInTwoWorkspaces) {
  const auto home = app_->activeProfileId();
  Task task;
  task.id = "SAME-42";
  task.title = "Local";
  task.status = "todo";
  app_->tasks()->upsert(task);
  const auto work = app_->createProfile("Daily list");
  ASSERT_FALSE(work.isEmpty());
  app_->setActiveProfileId(work);
  task.title = "Another owner";
  app_->tasks()->upsert(task);
  app_->setActiveProfileId(home);
  QHash<QString, QString> titles;
  for(const auto& item : app_->taskListRows({}, {}, false, "profile")) {
    const auto row = item.toMap();
    if(row.value("id") != task.id) {
      continue;
    }
    const auto owner = row.value("profileId").toString();
    EXPECT_EQ(row.value("own").toBool(), owner == home);
    EXPECT_EQ(row.value("groupId").toString(), "profile:" + owner);
    titles.insert(owner, row.value("title").toString());
  }
  EXPECT_EQ(titles.value(home), "Local");
  EXPECT_EQ(titles.value(work), "Another owner");
  app_->deleteProfile(work);
}

TEST_F(LocalFeatures, MyPriorityStaysThroughAPullAndTheChangeIsShown) {
  merge({issue("1", QStringLiteral("medium"))});
  app_->setTaskPriority(QStringLiteral("gh-1"), QStringLiteral("P0"));
  EXPECT_EQ(task("gh-1")->priority, QString("P2")) << "the tracker's field stays the tracker's";
  EXPECT_EQ(heap::local::effectivePriority(*task("gh-1")), QString("P0"));
  EXPECT_FALSE(app_->trackerValues(QStringLiteral("gh-1")).value(QStringLiteral("priorityChanged")).toBool());

  merge({issue("1", QStringLiteral("low"))});
  EXPECT_EQ(task("gh-1")->priority, QString("P3"));
  EXPECT_EQ(heap::local::effectivePriority(*task("gh-1")), QString("P0")) << "a pull never takes mine";
  EXPECT_TRUE(app_->trackerValues(QStringLiteral("gh-1")).value(QStringLiteral("priorityChanged")).toBool());
  EXPECT_TRUE(app_->tasks()
                  ->data(app_->tasks()->index(app_->tasks()->indexOfId(QStringLiteral("gh-1")), 0), TaskModel::LocalRole)
                  .toMap()
                  .value(QStringLiteral("trackerChanged"))
                  .toBool());

  app_->acknowledgeTrackerChange(QStringLiteral("gh-1"));
  EXPECT_FALSE(app_->trackerValues(QStringLiteral("gh-1")).value(QStringLiteral("priorityChanged")).toBool());
  EXPECT_EQ(heap::local::effectivePriority(*task("gh-1")), QString("P0"));

  app_->resetToTracker(QStringLiteral("gh-1"));
  EXPECT_EQ(heap::local::effectivePriority(*task("gh-1")), QString("P3"));
  EXPECT_TRUE(task("gh-1")->local.myPriority.isEmpty());
  app_->undo();
  EXPECT_EQ(heap::local::effectivePriority(*task("gh-1")), QString("P0")) << "reset is one undo step";
}

TEST_F(LocalFeatures, SearchAndSortReadMyPriority) {
  merge({issue("1", QStringLiteral("low")), issue("2", QStringLiteral("high"))});
  app_->setTaskPriority(QStringLiteral("gh-1"), QStringLiteral("P0"));
  EXPECT_EQ(searchIds(QStringLiteral("priority:P0")), QStringList{QStringLiteral("gh-1")});
  EXPECT_TRUE(searchIds(QStringLiteral("priority:P3")).isEmpty());
}

// ── APP-237: the notepad ──

TEST_F(LocalFeatures, TheNotepadIsSearchableAndCopiesIntoANoteThatNamesTheTask) {
  merge({issue("1")});
  app_->setTaskLocalNotes(QStringLiteral("gh-1"), QStringLiteral("tried a smaller pool: zanzibar"));
  const int row = app_->tasks()->indexOfId(QStringLiteral("gh-1"));
  EXPECT_TRUE(app_->tasks()->searchTextAt(row).contains(QStringLiteral("zanzibar")));
  EXPECT_EQ(searchIds(QStringLiteral("has:notes")), QStringList{QStringLiteral("gh-1")});

  const QString title = app_->copyTaskNotesToNote(QStringLiteral("gh-1"));
  ASSERT_FALSE(title.isEmpty());
  const QVariantList mentions = app_->notesMentioningTask(QStringLiteral("gh-1"));
  ASSERT_EQ(mentions.size(), 1);
  EXPECT_EQ(mentions.first().toMap().value(QStringLiteral("title")).toString(), title);
  EXPECT_EQ(task("gh-1")->local.notes, QString("tried a smaller pool: zanzibar")) << "a copy, not a move";
  EXPECT_NE(app_->copyTaskNotesToNote(QStringLiteral("gh-1")), title) << "a second copy gets its own title";
}

// ── APP-236: the checklist ──

TEST_F(LocalFeatures, APastedListKeepsLevelsAndTicksAndTheNextStepFollows) {
  addLocal(QStringLiteral("T-1"));
  app_->addChecklistItems(QStringLiteral("T-1"), QString(), QStringLiteral("- [x] repro\n- fix\n-- parser\n-- tests\n- ship"));
  const QVariantList items = app_->taskChecklist(QStringLiteral("T-1"));
  ASSERT_EQ(items.size(), 5);
  EXPECT_EQ(items.at(2).toMap().value(QStringLiteral("level")).toInt(), 2);
  const auto role = [&]() {
    return app_->tasks()->data(app_->tasks()->index(app_->tasks()->indexOfId(QStringLiteral("T-1")), 0), TaskModel::ChecklistRole).toMap();
  };
  EXPECT_EQ(role().value(QStringLiteral("next")).toString(), QString("parser"));
  EXPECT_EQ(role().value(QStringLiteral("total")).toInt(), 5);
  EXPECT_EQ(role().value(QStringLiteral("done")).toInt(), 1);

  const QString parser = items.at(2).toMap().value(QStringLiteral("id")).toString();
  const QString tests = items.at(3).toMap().value(QStringLiteral("id")).toString();
  app_->toggleChecklistItem(QStringLiteral("T-1"), parser);
  app_->toggleChecklistItem(QStringLiteral("T-1"), tests);
  const QVariantMap fix = app_->taskChecklist(QStringLiteral("T-1")).at(1).toMap();
  EXPECT_TRUE(fix.value(QStringLiteral("done")).toBool());
  EXPECT_TRUE(fix.value(QStringLiteral("autoDone")).toBool()) << "closed because its children are";
  EXPECT_EQ(role().value(QStringLiteral("next")).toString(), QString("ship"));
  EXPECT_EQ(app_->taskChecklistText(QStringLiteral("T-1")), QString("- [x] repro\n- [x] fix\n-- [x] parser\n-- [x] tests\n- ship"));
}

TEST_F(LocalFeatures, AnItemBecomesACardThatTicksWithItsDone) {
  addLocal(QStringLiteral("T-1"));
  app_->addChecklistItems(QStringLiteral("T-1"), QString(), QStringLiteral("- migrate\n-- dump\n--- verify\n- deploy"));
  const QString itemId = app_->taskChecklist(QStringLiteral("T-1")).at(0).toMap().value(QStringLiteral("id")).toString();
  const QString cardId = app_->checklistItemToCard(QStringLiteral("T-1"), itemId);
  ASSERT_FALSE(cardId.isEmpty());
  const Task* card = task(cardId);
  ASSERT_NE(card, nullptr);
  EXPECT_EQ(card->title, QString("migrate"));
  ASSERT_EQ(card->local.checklist.size(), 2) << "the sub-items moved with it";
  EXPECT_EQ(card->local.checklist.at(0).level, 1);
  EXPECT_EQ(card->local.checklist.at(1).level, 2);
  ASSERT_EQ(card->local.related.size(), 1);
  EXPECT_EQ(card->local.related.first().kind, QString("partOf"));
  EXPECT_EQ(task("T-1")->local.checklist.size(), 2);
  EXPECT_EQ(task("T-1")->local.checklist.first().cardId, cardId);

  app_->toggleDone({cardId});
  EXPECT_TRUE(task("T-1")->local.checklist.first().done) << "the card's Done ticks the item";
  app_->toggleChecklistItem(QStringLiteral("T-1"), itemId);
  EXPECT_FALSE(task("T-1")->local.checklist.first().done);
  EXPECT_NE(app_->statusCategory(task(cardId)->status), QString("done")) << "unticking the item reopens the card";

  EXPECT_TRUE(app_->checklistCardBack(QStringLiteral("T-1"), itemId));
  EXPECT_EQ(task(cardId), nullptr);
  EXPECT_EQ(app_->taskChecklistText(QStringLiteral("T-1")), QString("- migrate\n-- dump\n--- verify\n- deploy"));
}

TEST_F(LocalFeatures, BackToListKeepsWhatWasWrittenOnTheCard) {
  // IDIOT-TASKS-4: "Back to list" deleted the card's text without a word.
  addLocal(QStringLiteral("T-1"));
  app_->addChecklistItems(QStringLiteral("T-1"), QString(), QStringLiteral("- migrate"));
  const QString itemId = app_->taskChecklist(QStringLiteral("T-1")).at(0).toMap().value(QStringLiteral("id")).toString();
  const QString cardId = app_->checklistItemToCard(QStringLiteral("T-1"), itemId);
  ASSERT_FALSE(cardId.isEmpty());
  Task card = *task(cardId);
  card.desc = QStringLiteral("Important design notes");
  app_->tasks()->upsert(card);
  QSignalSpy toasts(app_.get(), &AppController::toast);
  EXPECT_FALSE(app_->checklistCardBack(QStringLiteral("T-1"), itemId));
  EXPECT_NE(task(cardId), nullptr) << "the card and its text stay";
  EXPECT_EQ(toasts.count(), 1) << "and the refusal is said";

  // An unverified create must stay attached to this exact card, too.
  card.desc.clear();
  card.local.issueDrafts.insert("account", QJsonObject{{"pending", true}, {"body", "preservemarker"}});
  app_->tasks()->upsert(card);
  EXPECT_FALSE(app_->checklistCardBack(QStringLiteral("T-1"), itemId));
  EXPECT_EQ(searchIds(QStringLiteral("has:draft")), QStringList{cardId});
  EXPECT_TRUE(app_->tasks()->searchTextAt(app_->tasks()->indexOfId(cardId)).contains(QStringLiteral("preservemarker")));
  // A card with nothing but a new title goes back under that title.
  card.local.issueDrafts = {};
  card.title = QStringLiteral("migrate the db");
  app_->tasks()->upsert(card);
  EXPECT_TRUE(app_->checklistCardBack(QStringLiteral("T-1"), itemId));
  EXPECT_EQ(task(cardId), nullptr);
  EXPECT_EQ(app_->taskChecklistText(QStringLiteral("T-1")), QString("- migrate the db"));
}

TEST_F(LocalFeatures, AChecklistOnATrackerCardSurvivesAPullThatRewritesTheBody) {
  merge({issue("1")});
  app_->addChecklistItems(QStringLiteral("gh-1"), QString(), QStringLiteral("- one\n- two"));
  ExternalTask e = issue("1");
  e.body = QStringLiteral("- [ ] tracker item");
  merge({e});
  EXPECT_EQ(task("gh-1")->local.checklist.size(), 2);
  const QVariantMap cl =
      app_->tasks()->data(app_->tasks()->index(app_->tasks()->indexOfId(QStringLiteral("gh-1")), 0), TaskModel::ChecklistRole).toMap();
  EXPECT_EQ(cl.value(QStringLiteral("localTotal")).toInt(), 2);
  EXPECT_EQ(cl.value(QStringLiteral("descTotal")).toInt(), 1);
  EXPECT_EQ(cl.value(QStringLiteral("next")).toString(), QString("one")) << "mine first";
}

// ── APP-239: my tags ──

TEST_F(LocalFeatures, TagsAreSharedRenamedMergedAndFilteredAcrossTrackers) {
  merge({issue("1")});
  addLocal(QStringLiteral("T-1"));
  app_->setTaskLocalTags(QStringLiteral("gh-1"), {QVariantMap{{"id", "after-release"}, {"color", "#5cc2dd"}}});
  app_->setTaskLocalTags(QStringLiteral("T-1"), {QStringLiteral("#After-Release"), QStringLiteral("quick")});
  EXPECT_EQ(task("T-1")->local.tags.at(0).id, QString("after-release")) << "a known tag keeps its spelling";
  EXPECT_EQ(task("T-1")->local.tags.at(0).color, QString("#5cc2dd")) << "and its colour";
  QStringList hit = searchIds(QStringLiteral("#after-release"));
  hit.sort();
  EXPECT_EQ(hit, (QStringList{"T-1", "gh-1"}));

  app_->renameLocalTag(QStringLiteral("quick"), QStringLiteral("after-release"));  // a merge
  EXPECT_EQ(task("T-1")->local.tags.size(), 1);
  const QVariantList catalog = app_->localTagCatalog();
  ASSERT_EQ(catalog.size(), 1);
  EXPECT_EQ(catalog.first().toMap().value(QStringLiteral("count")).toInt(), 2);

  merge({issue("1")});
  EXPECT_EQ(task("gh-1")->local.tags.size(), 1) << "a pull does not touch my tags";
  EXPECT_TRUE(task("gh-1")->labels.isEmpty()) << "and they never become the tracker's labels";

  app_->deleteLocalTag(QStringLiteral("after-release"));
  EXPECT_TRUE(task("gh-1")->local.tags.isEmpty());
  EXPECT_TRUE(task("T-1")->local.tags.isEmpty());
}

// ── APP-240: links drawn by hand ──

// ── dogfood 2026-10-30 #12: the tracker's own links, read only ──

TEST_F(LocalFeatures, IdenticalNumbersFromDifferentRepositoriesAreDistinctAndSearchable) {
  for(const QString& repo : {QStringLiteral("acme/api"), QStringLiteral("acme/web")}) {
    Task t;
    t.id = repo + QStringLiteral("-42");
    t.title = QStringLiteral("Fix cache");
    t.status = QStringLiteral("todo");
    t.externalProvider = QStringLiteral("github");
    t.externalId = QStringLiteral("42");
    t.externalMeta.project = repo;
    t.externalMeta.status = QStringLiteral("Open");
    app_->tasks()->upsert(t);
    EXPECT_EQ(app_->displayKey(t.id), repo + QStringLiteral("#42"));
  }
  EXPECT_EQ(app_->taskListRows(QStringLiteral("#42"), {}, false, QStringLiteral("flat")).size(), 2);
  for(const QString& query : {QStringLiteral("acme/api#42"), QStringLiteral("acme/api #42")}) {
    const auto list = app_->taskListRows(query, {}, false, QStringLiteral("flat"));
    ASSERT_EQ(list.size(), 1);
    EXPECT_EQ(list.first().toMap().value(QStringLiteral("key")).toString(), QStringLiteral("acme/api#42"));
    EXPECT_EQ(list.first().toMap().value(QStringLiteral("remoteStatus")).toString(), QStringLiteral("Open"));
  }
}

TEST_F(LocalFeatures, ParentAndLinksStayOnTheCorrectJiraInstance) {
  const auto put = [this](const QString& id, const QString& site, const QString& key, const QString& parent = {}) {
    Task t;
    t.id = id;
    t.title = id;
    t.externalProvider = "jira";
    t.externalId = key;
    t.externalUrl = site + "/browse/" + key;
    t.status = "todo";
    if(!parent.isEmpty()) {
      t.externalMeta.details.insert("parent", QJsonObject{{"key", parent}, {"issueType", "Task"}, {"url", site + "/browse/" + parent}});
    }
    app_->tasks()->upsert(t);
  };
  put("A11", "https://jira.example/team", "PAY-11");
  put("A12", "https://jira.example/team", "PAY-12", "PAY-11");
  put("B11", "https://jira.example/other", "PAY-11");
  put("C11", "https://other.example/team", "PAY-11");
  put("C12", "https://other.example/team", "PAY-12", "PAY-11");
  put("D12", "https://other.example:8443/team", "PAY-12", "PAY-11");
  const auto parentId = [this](const QString& child) {
    return app_->trackerRelations(child).value("parent").toMap().value("localId").toString();
  };
  EXPECT_EQ(parentId("A12"), "A11");
  EXPECT_EQ(parentId("C12"), "C11");
  EXPECT_TRUE(parentId("D12").isEmpty());
  const auto rows = app_->taskListRows({}, {}, false, "tickets");
  QHash<QString, QString> parents;
  for(const auto& item : rows) {
    const auto row = item.toMap();
    if(row.contains("parentId")) {
      parents.insert(row["id"].toString(), row["parentId"].toString());
    }
  }
  EXPECT_EQ(parents.size(), 2);
  EXPECT_EQ(parents.value("A12"), "A11");
  EXPECT_EQ(parents.value("C12"), "C11");
  EXPECT_FALSE(app_->addRelatedLink("A12", "PAY-11"));
  EXPECT_FALSE(app_->addBlockLink("A12", "PAY-11", true));
  EXPECT_TRUE(app_->taskRelations("A12").isEmpty());
  EXPECT_TRUE(app_->addRelatedLink("A12", "https://jira.example/other/browse/PAY-11?selected=work#activity"));
  const auto relations = app_->taskRelations("A12");
  ASSERT_EQ(relations.size(), 1);
  EXPECT_EQ(relations.first().toMap()["target"].toString(), "B11");
  put("Duplicate", "https://jira.example/team", "PAY-11");
  EXPECT_TRUE(parentId("A12").isEmpty());
  EXPECT_TRUE(app_->findTaskByExternalUrl("https://jira.example/team/browse/PAY-11").isEmpty());
}

TEST_F(LocalFeatures, CaptureMatchesWholeUrlsAndPrefersAnActualTicketToItsMentions) {
  Task note;
  note.id = "note";
  note.status = "todo";
  note.desc = "See https://git.example/group/app/issues/1230";
  app_->tasks()->upsert(note);
  const QString url = "https://git.example/group/app/issues/123";
  EXPECT_TRUE(app_->findTaskByExternalUrl(url).isEmpty());
  note.local.notes = "[report](" + url + ")";
  app_->tasks()->upsert(note);
  EXPECT_EQ(app_->findTaskByExternalUrl(url)["id"].toString(), "note");
  Task second = note;
  second.id = "second";
  app_->tasks()->upsert(second);
  EXPECT_TRUE(app_->findTaskByExternalUrl(url).isEmpty());
  Task ticket;
  ticket.id = "ticket";
  ticket.status = "todo";
  ticket.externalId = "123";
  ticket.externalProvider = "gitlab";
  ticket.externalUrl = url;
  app_->tasks()->upsert(ticket);
  EXPECT_EQ(app_->findTaskByExternalUrl(url)["id"].toString(), "ticket");
}

TEST_F(LocalFeatures, TrackerRelationsReadTheIssuesAroundATicket) {
  const auto issue = [](const QString& key, const QString& type, const QString& category = QStringLiteral("new")) {
    return QJsonObject{{QStringLiteral("key"), key},
                       {QStringLiteral("summary"), key + QStringLiteral(" summary")},
                       {QStringLiteral("status"), QStringLiteral("Some status")},
                       {QStringLiteral("statusCategory"), category},
                       {QStringLiteral("issueType"), type},
                       {QStringLiteral("url"), QStringLiteral("https://acme.atlassian.net/browse/") + key}};
  };
  const auto jira = [this](const QString& key, const QString& type, const QJsonObject& details) {
    Task t;
    t.id = QStringLiteral("jira-") + key;
    t.title = key + QStringLiteral(" title");
    t.status = QStringLiteral("todo");
    t.priority = QStringLiteral("P2");
    t.externalProvider = QStringLiteral("jira");
    t.externalId = key;
    t.externalUrl = QStringLiteral("https://acme.atlassian.net/browse/") + key;
    t.externalMeta.issueType = type;
    t.externalMeta.details = details;
    app_->tasks()->upsert(t);
  };
  // An epic, a task in it with two sub-tasks, one of them here and blocked
  // by an issue that is not.
  jira(QStringLiteral("TEL-1"), QStringLiteral("Epic"), {});
  jira(QStringLiteral("TEL-2"),
       QStringLiteral("Task"),
       {{QStringLiteral("parent"), issue(QStringLiteral("TEL-1"), QStringLiteral("Epic"))},
        {QStringLiteral("subtasks"),
         QJsonArray{issue(QStringLiteral("TEL-3"), QStringLiteral("Sub-task"), QStringLiteral("done")),
                    issue(QStringLiteral("TEL-4"), QStringLiteral("Sub-task"))}}});
  QJsonObject blocker = issue(QStringLiteral("SRV-5"), QStringLiteral("Story"));
  blocker.insert(QStringLiteral("label"), QStringLiteral("is blocked by"));
  jira(
      QStringLiteral("TEL-3"),
      QStringLiteral("Sub-task"),
      {{QStringLiteral("parent"), issue(QStringLiteral("TEL-2"), QStringLiteral("Task"))}, {QStringLiteral("links"), QJsonArray{blocker}}});
  addLocal(QStringLiteral("T-1"));

  const QVariantMap sub = app_->trackerRelations(QStringLiteral("jira-TEL-3"));
  const auto nested = app_->taskListRows(QString(), {}, false, QStringLiteral("tickets"));
  const auto flat = app_->taskListRows(QString(), {}, false, QStringLiteral("flat"));
  ASSERT_EQ(nested.size(), flat.size());
  int parentRow = -1;
  for(int i = 0; i < nested.size(); ++i) {
    const auto row = nested.at(i).toMap();
    EXPECT_EQ(row.value(QStringLiteral("kind")), QStringLiteral("task"));
    EXPECT_FALSE(flat.at(i).toMap().contains(QStringLiteral("parentId")));
    if(row.value(QStringLiteral("id")) == QStringLiteral("jira-TEL-2")) {
      parentRow = i;
      EXPECT_FALSE(row.contains(QStringLiteral("parentId"))) << "an epic is not a subtask parent";
      EXPECT_EQ(row.value(QStringLiteral("childCount")).toInt(), 1) << "only mirrored children";
    }
  }
  ASSERT_GE(parentRow, 0);
  ASSERT_LT(parentRow + 1, nested.size());
  EXPECT_EQ(nested.at(parentRow + 1).toMap().value(QStringLiteral("parentId")), QStringLiteral("jira-TEL-2"));
  const auto filtered = app_->taskListRows(QStringLiteral("TEL-3"), {}, false, QStringLiteral("tickets"));
  ASSERT_EQ(filtered.size(), 1);
  EXPECT_FALSE(filtered.front().toMap().contains(QStringLiteral("parentId")));
  EXPECT_EQ(filtered.front().toMap().value(QStringLiteral("parentKey")), QStringLiteral("TEL-2"));
  EXPECT_EQ(sub.value(QStringLiteral("parent")).toMap().value(QStringLiteral("localId")).toString(), QStringLiteral("jira-TEL-2"))
      << "a parent that is a card here opens here";
  EXPECT_EQ(sub.value(QStringLiteral("epic")).toMap().value(QStringLiteral("key")).toString(), QStringLiteral("TEL-1"))
      << "the epic, through the parent";
  const QVariantList siblings = sub.value(QStringLiteral("siblings")).toList();
  ASSERT_EQ(siblings.size(), 2);
  EXPECT_TRUE(siblings.first().toMap().value(QStringLiteral("self")).toBool());
  EXPECT_EQ(sub.value(QStringLiteral("siblingsDone")).toInt(), 1);
  const QVariantList groups = sub.value(QStringLiteral("linkGroups")).toList();
  ASSERT_EQ(groups.size(), 1);
  EXPECT_EQ(groups.first().toMap().value(QStringLiteral("label")).toString(), QStringLiteral("is blocked by"));
  const QVariantMap other = groups.first().toMap().value(QStringLiteral("items")).toList().first().toMap();
  EXPECT_TRUE(other.value(QStringLiteral("localId")).toString().isEmpty()) << "not here: it opens in the tracker";
  EXPECT_EQ(other.value(QStringLiteral("url")).toString(), QStringLiteral("https://acme.atlassian.net/browse/SRV-5"));
  EXPECT_EQ(sub.value(QStringLiteral("count")).toInt(), 3);

  const QVariantMap task = app_->trackerRelations(QStringLiteral("jira-TEL-2"));
  EXPECT_FALSE(task.contains(QStringLiteral("parent"))) << "a parent that is an epic is the epic";
  EXPECT_EQ(task.value(QStringLiteral("epic")).toMap().value(QStringLiteral("key")).toString(), QStringLiteral("TEL-1"));
  EXPECT_EQ(task.value(QStringLiteral("subtasks")).toList().size(), 2);
  EXPECT_EQ(task.value(QStringLiteral("subtasksDone")).toInt(), 1);

  const QVariantMap epic = app_->trackerRelations(QStringLiteral("jira-TEL-1"));
  EXPECT_EQ(epic.value(QStringLiteral("epicTotal")).toInt(), 1) << "the cards here whose parent it is";
  EXPECT_EQ(epic.value(QStringLiteral("epicIssues")).toList().first().toMap().value(QStringLiteral("localId")).toString(),
            QStringLiteral("jira-TEL-2"));

  EXPECT_TRUE(app_->trackerRelations(QStringLiteral("T-1")).isEmpty()) << "a local task has none";
  EXPECT_EQ(app_->taskRelations(QStringLiteral("jira-TEL-3")).size(), 0) << "the hand-drawn list is untouched";
}

TEST_F(LocalFeatures, ARelatedLinkIsTwoSidedByKeyOrUrlAndSurvivesItsTargetGoing) {
  merge({issue("40")});
  addLocal(QStringLiteral("T-1"));
  ASSERT_TRUE(app_->addRelatedLink(QStringLiteral("T-1"), QStringLiteral("#40")));
  QVariantList rel = app_->taskRelations(QStringLiteral("gh-40"));
  ASSERT_EQ(rel.size(), 1);
  EXPECT_EQ(rel.first().toMap().value(QStringLiteral("target")).toString(), QString("T-1"));
  EXPECT_TRUE(app_->addRelatedLink(QStringLiteral("T-1"), QStringLiteral("https://gitlab.example/a/-/merge_requests/17")));
  EXPECT_FALSE(app_->addRelatedLink(QStringLiteral("T-1"), QStringLiteral("no such thing")));
  EXPECT_EQ(app_->taskRelations(QStringLiteral("T-1")).size(), 2);
  EXPECT_EQ(searchIds(QStringLiteral("has:links")).size(), 2);

  // The linked card leaves; the link only shows it is gone.
  app_->tasks()->removeById(QStringLiteral("gh-40"));
  rel = app_->taskRelations(QStringLiteral("T-1"));
  ASSERT_EQ(rel.size(), 2);
  EXPECT_FALSE(rel.first().toMap().value(QStringLiteral("exists")).toBool());

  const QString linkId = rel.first().toMap().value(QStringLiteral("linkId")).toString();
  app_->removeRelatedLink(QStringLiteral("T-1"), linkId);
  EXPECT_EQ(app_->taskRelations(QStringLiteral("T-1")).size(), 1);
}

TEST_F(LocalFeatures, BlocksDrawnByHandFeedIsBlocked) {
  addLocal(QStringLiteral("T-1"), QStringLiteral("blocker"));
  addLocal(QStringLiteral("T-2"), QStringLiteral("waits"));
  ASSERT_TRUE(app_->addBlockLink(QStringLiteral("T-2"), QStringLiteral("T-1"), /*blocksOther=*/false));
  EXPECT_EQ(searchIds(QStringLiteral("is:blocked")), QStringList{QStringLiteral("T-2")});
  QVariantList rel = app_->taskRelations(QStringLiteral("T-2"));
  ASSERT_EQ(rel.size(), 1);
  EXPECT_EQ(rel.first().toMap().value(QStringLiteral("kind")).toString(), QString("blockedBy"));
  app_->toggleDone({QStringLiteral("T-1")});
  EXPECT_TRUE(searchIds(QStringLiteral("is:blocked")).isEmpty()) << "a done blocker blocks nothing";
  app_->removeBlockLink(QStringLiteral("T-1"), QStringLiteral("T-2"));
  EXPECT_TRUE(app_->taskRelations(QStringLiteral("T-2")).isEmpty());
}

TEST_F(LocalFeatures, DependencyChainCountsSharedWorkOnceAndNeverProposesACycle) {
  TaskPlanIndex plan;
  plan.setController(app_.get());
  for(const auto& id : {"A-1", "B-1", "C-1", "D-1"}) {
    addLocal(id);
    auto copy = *task(id);
    copy.estimateMinutes = 20;
    app_->tasks()->upsert(copy);
  }
  ASSERT_TRUE(app_->addBlockLink("A-1", "B-1", true));
  ASSERT_TRUE(app_->addBlockLink("A-1", "C-1", true));
  ASSERT_TRUE(app_->addBlockLink("D-1", "B-1", false));
  ASSERT_TRUE(app_->addBlockLink("D-1", "C-1", false));
  const auto flow = plan.inspect("D-1");
  EXPECT_EQ(flow.value("chainSize").toInt(), 4);
  EXPECT_EQ(flow.value("chainMinutes").toInt(), 80);
  EXPECT_EQ(flow.value("first").toList().size(), 1);
  const auto diagram = flow.value("diagram").toList();
  ASSERT_EQ(diagram.size(), 3);
  EXPECT_EQ(diagram.at(0).toList().size(), 1);
  EXPECT_EQ(diagram.at(1).toList().size(), 2);
  ASSERT_EQ(diagram.at(2).toList().size(), 1);
  EXPECT_EQ(diagram.at(2).toList().first().toMap().value("inputs").toList().size(), 2);
  EXPECT_EQ(plan.inspect("B-1").value("step").toInt(), 2);
  EXPECT_EQ(plan.inspect("C-1").value("step").toInt(), 2);
  EXPECT_EQ(flow.value("step").toInt(), 3);
  EXPECT_EQ(flow.value("order").toStringList(), (QStringList{"A-1", "B-1", "C-1", "D-1"}));
  EXPECT_FALSE(app_->addBlockLink("D-1", "A-1", true));
  app_->toggleDone({"A-1"});
  EXPECT_EQ(plan.inspect("B-1").value("step").toInt(), 1);
  EXPECT_EQ(plan.inspect("D-1").value("step").toInt(), 2);
  EXPECT_EQ(plan.released({"A-1"}).size(), 2);
  app_->toggleDone({"B-1"});
  EXPECT_TRUE(plan.released({"B-1"}).isEmpty());
  EXPECT_EQ(plan.inspect("D-1").value("chainMinutes").toInt(), 40);
  app_->toggleDone({"C-1"});
  EXPECT_EQ(plan.released({"C-1"}).size(), 1);
  app_->undo();
  EXPECT_TRUE(plan.released({"C-1"}).isEmpty());
  auto imported = *task("D-1");
  imported.links.append(TaskLink{"blocks", "C-1"});
  app_->tasks()->upsert(imported);
  EXPECT_TRUE(plan.inspect("D-1").value("order").toStringList().isEmpty());
  EXPECT_EQ(plan.inspect("D-1").value("chainSize").toInt(), 2);
  EXPECT_TRUE(plan.inspect("D-1").value("diagram").toList().isEmpty());
  EXPECT_EQ(plan.inspect("D-1").value("step").toInt(), 0);
}

TEST_F(LocalFeatures, TheMapUsesTheLongestBranchAndBoundsLargeGroupsWithoutLosingLinks) {
  TaskPlanIndex plan;
  plan.setController(app_.get());
  constexpr auto size = 3000;
  QVector<Task> tasks(size);
  for(int i = 0; i < size; ++i) {
    auto& t = tasks[i];
    t.id = "X-" + QString::number(i);
    t.status = "todo";
    t.title = t.id;
    t.estimateMinutes = 5;
    if(i > 0) {
      tasks[i - 1].links.append(TaskLink{"blocks", t.id});
    }
  }
  tasks[0].links.append(TaskLink{"blocks", tasks.last().id});
  app_->tasks()->reset(tasks);
  const auto last = plan.inspect(tasks.last().id);
  EXPECT_EQ(last.value("step").toInt(), size);
  EXPECT_EQ(last.value("chainMinutes").toInt(), 5 * size);
  EXPECT_EQ(last.value("order").toStringList().size(), size);
  EXPECT_TRUE(last.value("diagram").toList().isEmpty());
  EXPECT_EQ(last.value("before").toList().size(), 2);
  EXPECT_EQ(plan.inspect(tasks[0].id).value("after").toList().size(), 2);
  for(int i = 1; i < size; ++i) {
    tasks[i].links.clear();
    tasks[0].links.append(TaskLink{"blocks", tasks.at(i).id});
  }
  app_->tasks()->reset(tasks);
  const auto hub = plan.inspect(tasks[0].id);
  EXPECT_TRUE(hub.value("diagram").toList().isEmpty());
  EXPECT_EQ(hub.value("after").toList().size(), size - 1);
  EXPECT_EQ(plan.inspect(tasks.last().id).value("step").toInt(), 2);
}

TEST_F(LocalFeatures, JiraBlocksAreReadOnlyAcrossTheSameSiteAndCanBePartOfALocalChain) {
  TaskPlanIndex plan;
  plan.setController(app_.get());
  const auto ticket = [](const QString& id, const QString& key) {
    Task t;
    t.id = id;
    t.title = key;
    t.status = "todo";
    t.externalProvider = "jira";
    t.externalUrl = "https://jira.example/east/browse/" + key;
    t.externalId = key;
    return t;
  };
  Task a = ticket("jira-A", "RUN-3");
  Task b = ticket("jira-B", "RUN-4");
  const QJsonObject forward{{"type", "Blocks"}, {"direction", "outward"}, {"label", "blocks"}, {"key", "RUN-4"}};
  const QJsonObject inverse{{"type", "Blocks"}, {"direction", "inward"}, {"label", "is blocked by"}, {"key", "RUN-3"}};
  b.externalMeta.details["links"] = QJsonArray{inverse};
  app_->tasks()->reset({a, b});
  EXPECT_EQ(plan.summary(a.id).value("blocks").toInt(), 1);
  EXPECT_EQ(searchIds("is:blocked"), QStringList{b.id});
  a.externalMeta.details["links"] = QJsonArray{forward};
  app_->tasks()->upsert(a);
  ASSERT_EQ(plan.inspect(b.id).value("before").toList().size(), 1);
  EXPECT_TRUE(plan.inspect(b.id).value("before").toList().first().toMap().value("imported").toBool());
  EXPECT_TRUE(app_->addBlockLink(a.id, b.id, true));
  EXPECT_TRUE(task(a.id)->links.isEmpty());
  addLocal("T-1");
  EXPECT_TRUE(app_->addBlockLink(b.id, "T-1", true));
  QSignalSpy toasts(app_.get(), &AppController::toast);
  EXPECT_FALSE(app_->addBlockLink("T-1", a.id, true));
  ASSERT_EQ(toasts.count(), 1);
  const auto warning = toasts.takeFirst().first().toString();
  EXPECT_TRUE(warning.contains("T-1"));
  EXPECT_TRUE(warning.contains("RUN-3"));
  EXPECT_FALSE(warning.contains(a.id));
  EXPECT_EQ(plan.inspect("T-1").value("chainSize").toInt(), 3);
  EXPECT_EQ(task(a.id)->externalMeta.details, a.externalMeta.details);
  EXPECT_EQ(task(b.id)->externalMeta.details, b.externalMeta.details);
  auto duplicate = ticket("jira-X", "RUN-3");
  app_->tasks()->reset({a, b, duplicate});
  EXPECT_TRUE(plan.summary(b.id).isEmpty());
  duplicate.externalUrl = "https://jira.example/west/browse/RUN-3";
  app_->tasks()->reset({a, b, duplicate});
  EXPECT_EQ(plan.summary(b.id).value("first").toString(), a.id);
  EXPECT_TRUE(plan.summary(duplicate.id).isEmpty());
  EXPECT_TRUE(app_->addBlockLink(a.id, duplicate.id, true));
  toasts.clear();
  EXPECT_FALSE(app_->addBlockLink(duplicate.id, a.id, true));
  ASSERT_EQ(toasts.count(), 1);
  const auto sameKey = toasts.takeFirst().first().toString();
  EXPECT_FALSE(sameKey.isEmpty());
  EXPECT_FALSE(sameKey.contains("RUN-3"));
  EXPECT_FALSE(sameKey.contains(a.id));
  EXPECT_FALSE(sameKey.contains(duplicate.id));
  b.externalMeta.scope = "other-connection";
  app_->tasks()->reset({a, b});
  EXPECT_TRUE(plan.summary(b.id).isEmpty());
  b.externalMeta.scope.clear();
  b.externalMeta.details = QJsonObject{{"parent", inverse}};
  a.externalMeta.details["links"] = QJsonArray{QJsonObject{{"type", "Relates"}, {"direction", "outward"}, {"key", "RUN-4"}}};
  app_->tasks()->reset({a, b});
  EXPECT_TRUE(plan.summary(b.id).isEmpty());
  EXPECT_TRUE(searchIds("is:blocked").isEmpty());
}

// ── APP-241: the comment draft ──

TEST_F(LocalFeatures, TheDraftIsCopiedNotSentAndClearedOnlyByHandWithUndo) {
  merge({issue("1")});
  app_->setTaskCommentDraft(QStringLiteral("gh-1"), QStringLiteral("Reproduced:\n\n- step one\n- step two"));
  merge({issue("1")});
  EXPECT_FALSE(task("gh-1")->local.commentDraft.isEmpty()) << "a pull keeps the draft";
  EXPECT_EQ(searchIds(QStringLiteral("has:draft")), QStringList{QStringLiteral("gh-1")});

  const QString url = app_->copyCommentDraft(QStringLiteral("gh-1"));
  EXPECT_EQ(url, QString("https://github.com/acme/app/issues/1"));
  const QMimeData* mime = QGuiApplication::clipboard()->mimeData();
  ASSERT_NE(mime, nullptr);
  EXPECT_TRUE(mime->text().contains(QStringLiteral("- step one")));
  EXPECT_TRUE(mime->hasHtml());
  EXPECT_FALSE(task("gh-1")->local.commentDraft.isEmpty()) << "copying does not clear it";

  app_->clearTaskCommentDraft(QStringLiteral("gh-1"));
  EXPECT_TRUE(task("gh-1")->local.commentDraft.isEmpty());
  app_->undo();
  EXPECT_FALSE(task("gh-1")->local.commentDraft.isEmpty());
}

// ── APP-246: estimates ──

TEST_F(LocalFeatures, EstimateSumsCountTheTasksWithoutOneApart) {
  addLocal(QStringLiteral("T-1"));
  addLocal(QStringLiteral("T-2"));
  addLocal(QStringLiteral("T-3"));
  Task t = *task(QStringLiteral("T-1"));
  t.estimateMinutes = 90;
  app_->tasks()->upsert(t);
  t = *task(QStringLiteral("T-2"));
  t.estimateMinutes = 30;
  app_->tasks()->upsert(t);
  const QVariantMap s =
      app_->estimateSummary({QStringLiteral("T-1"), QStringLiteral("T-2"), QStringLiteral("T-3"), QStringLiteral("nope")});
  EXPECT_EQ(s.value(QStringLiteral("count")).toInt(), 3);
  EXPECT_EQ(s.value(QStringLiteral("minutes")).toInt(), 120);
  EXPECT_EQ(s.value(QStringLiteral("without")).toInt(), 1);
  EXPECT_EQ(searchIds(QStringLiteral("estimate:none")), QStringList{QStringLiteral("T-3")});
  EXPECT_EQ(searchIds(QStringLiteral("estimate:>1h")), QStringList{QStringLiteral("T-1")});
}

TEST_F(LocalFeatures, SummarySeparatesMyEstimateTrackerRemainingAndResizedBlocks) {
  addLocal(QStringLiteral("A"));
  addLocal(QStringLiteral("B"));
  Task a = *task(QStringLiteral("A"));
  a.estimateMinutes = 90;
  a.scheduledMinutes = 15;
  a.priority = QStringLiteral("P1");
  app_->tasks()->upsert(a);
  Task b = *task(QStringLiteral("B"));
  b.externalProvider = QStringLiteral("jira");
  b.externalMeta.details.insert(QStringLiteral("estimate"), QJsonObject{{"remaining", 1200}, {"original", 3600}});
  b.archived = true;
  b.priority = QStringLiteral("P1");
  b.status = app_->doneColumn();
  app_->tasks()->upsert(b);
  const auto summary = app_->estimateSummary({a.id, b.id});
  EXPECT_EQ(summary.value("minutes").toInt(), 110);
  EXPECT_EQ(summary.value("fromTracker").toInt(), 1);
  EXPECT_EQ(summary.value("without").toInt(), 0);
  EXPECT_EQ(summary.value("tracked").toInt(), 1);
  EXPECT_EQ(summary.value("archived").toInt(), 1);
  EXPECT_EQ(summary.value("done").toInt(), 1);
  EXPECT_EQ(summary.value("priority").toString(), QStringLiteral("P1"));
  EXPECT_TRUE(summary.value("status").toString().isEmpty());
}

// ── APP-251: timer sessions ──

TEST_F(LocalFeatures, SessionsReplaceTheTotalAndEditsRecomputeIt) {
  addLocal(QStringLiteral("T-1"));
  Task t = *task(QStringLiteral("T-1"));
  t.trackedSeconds = 600;  // tracked before sessions
  app_->tasks()->upsert(t);
  const QDateTime start(QDate::currentDate(), QTime(9, 0));
  ASSERT_TRUE(app_->addTaskSession(QStringLiteral("T-1"), start, start.addSecs(1800)));
  EXPECT_EQ(task("T-1")->trackedSeconds, 2400) << "the old total is kept as an undated session";
  QVariantList ss = app_->taskSessions(QStringLiteral("T-1"));
  ASSERT_EQ(ss.size(), 2);
  EXPECT_TRUE(ss.last().toMap().value(QStringLiteral("undated")).toBool());
  EXPECT_EQ(app_->trackedSecondsOn(QDate::currentDate()), 1800);

  const QString sid = ss.first().toMap().value(QStringLiteral("id")).toString();
  ASSERT_TRUE(app_->updateTaskSession(QStringLiteral("T-1"), sid, start, start.addSecs(3600)));
  EXPECT_EQ(task("T-1")->trackedSeconds, 4200);
  app_->removeTaskSession(QStringLiteral("T-1"), sid);
  EXPECT_EQ(task("T-1")->trackedSeconds, 600);
  EXPECT_FALSE(app_->addTaskSession(QStringLiteral("T-1"), start, start)) << "an empty session is refused";
}

TEST_F(LocalFeatures, MidnightOverlapShowsBothEntriesAndASeparateElapsedTotal) {
  addLocal("T-1");
  addLocal("T-2");
  const QDateTime start(QDate(2026, 12, 31), QTime(23, 45));
  const auto midnight = start.addSecs(900);
  const auto morning = midnight.addSecs(3600);
  ASSERT_TRUE(app_->addTaskSession("T-1", start, midnight.addSecs(900)));
  ASSERT_TRUE(app_->addTaskSession("T-2", midnight, midnight.addSecs(900)));
  auto summary = app_->endOfDaySummaryAt(morning);
  EXPECT_EQ(summary.value("trackedSeconds").toInt(), 1800);
  EXPECT_EQ(summary.value("elapsedSeconds").toInt(), 900);
  EXPECT_EQ(summary.value("overlaps").toList().size(), 2);
  const auto entry = app_->taskSessions("T-1", true).first().toMap();
  EXPECT_TRUE(entry.value("overlaps").toBool());
  EXPECT_EQ(app_->trackedSecondsOn(start.date()), 900);
  ASSERT_TRUE(app_->updateTaskSession("T-1", entry.value("id").toString(), start, midnight.addSecs(300)));
  summary = app_->endOfDaySummaryAt(morning);
  EXPECT_EQ(summary.value("trackedSeconds").toInt(), 1200);
  EXPECT_EQ(summary.value("elapsedSeconds").toInt(), 900);
  app_->undo();
  EXPECT_EQ(app_->endOfDaySummaryAt(morning).value("trackedSeconds").toInt(), 1800);
  ASSERT_TRUE(app_->updateTaskSession("T-1", entry.value("id").toString(), start, midnight));
  EXPECT_TRUE(app_->endOfDaySummaryAt(morning).value("overlaps").toList().isEmpty());
}

TEST_F(LocalFeatures, AnUndatedTimerHasOneStableEditableAddress) {
  addLocal("T-1");
  auto t = *task("T-1");
  t.trackedSeconds = 600;
  app_->tasks()->upsert(t);
  const auto entry = app_->taskSessions("T-1").first().toMap();
  EXPECT_EQ(app_->taskSessions("T-1").first().toMap(), entry);
  app_->removeTaskSession("T-1", entry.value("id").toString());
  EXPECT_EQ(task("T-1")->trackedSeconds, 0);
  app_->undo();
  EXPECT_EQ(task("T-1")->trackedSeconds, 600);
}

TEST_F(LocalFeatures, StoppingTheTimerRecordsASession) {
  addLocal(QStringLiteral("T-1"));
  Task t = *task(QStringLiteral("T-1"));
  t.timerStartedAt = QDateTime::currentDateTime().addSecs(-120);
  app_->tasks()->upsert(t);
  app_->stopTaskTimer(QStringLiteral("T-1"));
  ASSERT_EQ(task("T-1")->local.sessions.size(), 1);
  EXPECT_GE(task("T-1")->trackedSeconds, 119);
  EXPECT_EQ(task("T-1")->trackedSeconds, heap::local::sessions::total(task("T-1")->local.sessions));
}

TEST(LocalMigration, AV11TimerTotalBecomesOneUndatedSession) {
  QJsonObject task{{QStringLiteral("id"), QStringLiteral("T-1")},
                   {QStringLiteral("title"), QStringLiteral("x")},
                   {QStringLiteral("status"), QStringLiteral("todo")},
                   {QStringLiteral("trackedSeconds"), 5400}};
  QJsonObject root{{QStringLiteral("schemaVersion"), 11},
                   {QStringLiteral("profiles"),
                    QJsonArray{QJsonObject{{QStringLiteral("id"), QStringLiteral("p")}, {QStringLiteral("tasks"), QJsonArray{task}}}}}};
  ASSERT_TRUE(heap::state::migrateState(root, 11));
  const QJsonObject migrated =
      root[QStringLiteral("profiles")].toArray().at(0).toObject()[QStringLiteral("tasks")].toArray().at(0).toObject();
  const Task t = heap::state::taskFromJson(migrated);
  EXPECT_EQ(t.trackedSeconds, 5400);
  ASSERT_EQ(t.local.sessions.size(), 1);
  EXPECT_FALSE(t.local.sessions.first().start.isValid());
  EXPECT_EQ(heap::local::sessions::total(t.local.sessions), 5400);
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QApplication qapp(argc, argv);
  const QString appData = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
  if(!appData.isEmpty()) {
    QFile::remove(appData + QStringLiteral("/state.json"));
  }
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}

TEST_F(LocalFeatures, ABlockingLoopIsRefused) {
  // IDIOT-TASKS-14.
  addLocal(QStringLiteral("B-1"));
  addLocal(QStringLiteral("B-2"));
  addLocal(QStringLiteral("B-3"));
  ASSERT_TRUE(app_->addBlockLink(QStringLiteral("B-1"), QStringLiteral("B-2"), true));
  ASSERT_TRUE(app_->addBlockLink(QStringLiteral("B-2"), QStringLiteral("B-3"), true));
  QSignalSpy toasts(app_.get(), &AppController::toast);
  EXPECT_FALSE(app_->addBlockLink(QStringLiteral("B-3"), QStringLiteral("B-1"), true));
  EXPECT_EQ(toasts.count(), 1);
  EXPECT_TRUE(task("B-3")->links.isEmpty());
}

// ── APP-318: my merge request's CI went red ──

TEST_F(LocalFeatures, CiTurningRedIsANotificationOnce) {
  ExternalTask mr = issue("7");
  mr.externalId = QStringLiteral("!7");
  mr.title = QStringLiteral("cache the build");
  mr.status = QStringLiteral("MR open");
  QJsonObject d;
  d.insert(QStringLiteral("kind"), QStringLiteral("mr"));
  d.insert(QStringLiteral("state"), QStringLiteral("opened"));
  d.insert(QStringLiteral("pipeline"), QStringLiteral("running"));
  mr.details = d;
  QStringList said;
  QObject::connect(app_.get(),
                   &AppController::notification,
                   app_.get(),
                   [&](const QString& title, const QString& body, const QString& kind, const QString&) {
                     if(kind == QLatin1String("ci")) {
                       said << title + QStringLiteral(" | ") + body;
                     }
                   });
  merge({mr});
  EXPECT_TRUE(said.isEmpty()) << "a first sync is not news";
  d.insert(QStringLiteral("pipeline"), QStringLiteral("failed"));
  mr.details = d;
  merge({mr});
  ASSERT_EQ(said.size(), 1);
  EXPECT_TRUE(said.first().contains(QStringLiteral("cache the build")));
  merge({mr});
  EXPECT_EQ(said.size(), 1) << "failed again is not news";
  // The card and the document read it.
  const QString id = app_->tasks()->items().last().id;
  EXPECT_EQ(app_->ciOf(id).value(QStringLiteral("state")).toString(), QStringLiteral("failed"));
}

// Dogfood 2026-10-22: a PR only the git watcher reads (`gh pr view`) said
// "CI failed · Open" and nothing of what failed. Its checks are asked of
// `gh pr checks` by the PR's URL, once a run, through the same ciOf /
// fetchCiJobs the tracker's runs go by.
TEST_F(LocalFeatures, AWatcherPrsFailedChecksComeFromGh) {
  const QString id = addLocal(QStringLiteral("W-1"));
  const QString url = QStringLiteral("https://github.com/acme/app/pull/4");
  app_->setGitInfoForTest(id,
                          {{QStringLiteral("prState"), QStringLiteral("OPEN")},
                           {QStringLiteral("prNumber"), 4},
                           {QStringLiteral("prUrl"), url},
                           {QStringLiteral("prChecks"), QStringLiteral("failing")},
                           {QStringLiteral("prChecksHead"), QStringLiteral("abc1234")},
                           {QStringLiteral("prHeadSha"), QStringLiteral("abc1234")},
                           {QStringLiteral("prSeenAt"), QDateTime::currentDateTime()}});
  // No gh: nothing to ask, only the run's page.
  app_->setForgeProgramsForTest(QString(), QString());
  QVariantMap ci = app_->ciOf(id);
  ASSERT_EQ(ci.value(QStringLiteral("state")).toString(), QStringLiteral("failed"));
  EXPECT_FALSE(ci.value(QStringLiteral("hasRef")).toBool());
  EXPECT_EQ(ci.value(QStringLiteral("url")).toString(), url + QStringLiteral("/checks"));
  // With gh: the checks are asked, keyed by the request, the commit, the end.
  const QString gh = QDir::temp().filePath(QStringLiteral("no-such-gh-for-heap-tests.exe"));
  app_->setForgeProgramsForTest(gh, QString());
  ci = app_->ciOf(id);
  EXPECT_TRUE(ci.value(QStringLiteral("hasRef")).toBool());
  EXPECT_EQ(ci.value(QStringLiteral("provider")).toString(), QStringLiteral("gh-cli"));
  EXPECT_EQ(ci.value(QStringLiteral("requestUrl")).toString(), url);
  EXPECT_TRUE(ci.value(QStringLiteral("key")).toString().contains(QStringLiteral("abc1234")));
  // A gh that does not answer: an error, kept a while (no hammering).
  QSignalSpy loaded(app_.get(), &AppController::ciJobsLoaded);
  app_->fetchCiJobs(id);
  ASSERT_TRUE(loaded.count() == 1 || loaded.wait(10000));
  EXPECT_FALSE(loaded.takeFirst().at(2).toString().isEmpty());
  app_->fetchCiJobs(id);
  ASSERT_EQ(loaded.count(), 1) << "the failed read is not kept: gh asked again at once";
  EXPECT_FALSE(loaded.takeFirst().at(2).toString().isEmpty());
}

// ── dogfood 2026-10-20: CI notifications that actually come ──

namespace {

struct CiSaid {
  QString title;
  QString body;
  QString kind;
  QString route;
};

QVector<CiSaid>* listenCi(AppController* app, QVector<CiSaid>* out) {
  QObject::connect(
      app, &AppController::notification, app, [out](const QString& title, const QString& body, const QString& kind, const QString& route) {
        if(kind.startsWith(QLatin1String("ci"))) {
          out->append({title, body, kind, route});
        }
      });
  return out;
}

ExternalTask myMr(const QString& number, const QString& pipeline, const QString& sha = QStringLiteral("abc")) {
  ExternalTask mr;
  mr.providerId = QStringLiteral("github");
  mr.externalId = QStringLiteral("!") + number;
  mr.url = QStringLiteral("https://github.com/acme/app/pull/") + number;
  mr.title = QStringLiteral("change ") + number;
  mr.status = QStringLiteral("MR open");
  mr.project = QStringLiteral("acme/app");
  QJsonObject d;
  d.insert(QStringLiteral("kind"), QStringLiteral("mr"));
  d.insert(QStringLiteral("state"), QStringLiteral("opened"));
  d.insert(QStringLiteral("pipeline"), pipeline);
  d.insert(QStringLiteral("ciSha"), sha);
  mr.details = d;
  return mr;
}

}  // namespace

TEST_F(LocalFeatures, CiPassingAfterARunIsAQuietNotification) {
  QVector<CiSaid> said;
  listenCi(app_.get(), &said);
  merge({myMr("7", "running")});
  merge({myMr("7", "success")});
  ASSERT_EQ(said.size(), 1);
  EXPECT_EQ(said.first().kind, QStringLiteral("ciPassed")) << "no sound for good news";
  EXPECT_EQ(said.first().title, QStringLiteral("CI passed"));
  EXPECT_TRUE(said.first().route.startsWith(QStringLiteral("ciPassed:"))) << "a click opens the card";
  // Off in Settings: quiet.
  QJsonObject settings = QJsonDocument::fromJson(app_->appSettingsJson().toUtf8()).object();
  settings.insert(QStringLiteral("notifications"), QJsonObject{{QStringLiteral("ciPassed"), false}});
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  merge({myMr("7", "running", QStringLiteral("def"))});
  merge({myMr("7", "success", QStringLiteral("def"))});
  EXPECT_EQ(said.size(), 1);
}

TEST_F(LocalFeatures, CiIsAnnouncedOnceAcrossARestart) {
  QVector<CiSaid> said;
  listenCi(app_.get(), &said);
  merge({myMr("7", "running"), myMr("8", "running")});
  merge({myMr("7", "failed"), myMr("8", "running")});
  ASSERT_EQ(said.size(), 1);
  QString taskId;
  for(const auto& current : app_->tasks()->items()) {
    if(current.externalId == QStringLiteral("!7")) {
      taskId = current.id;
    }
  }
  ASSERT_FALSE(taskId.isEmpty());
  const auto history = app_->ciHistory(taskId);
  ASSERT_EQ(history.size(), 1);
  EXPECT_EQ(history.first().toMap().value(QStringLiteral("state")).toString(), QStringLiteral("running"));
  // A restart: the same failed run is not news again.
  app_.reset();
  app_ = std::make_unique<::AppController>();
  app_->setLanguage(QStringLiteral("en"));
  QJsonObject settings;
  settings.insert(QStringLiteral("integrations"),
                  QJsonObject{{QStringLiteral("github"), QJsonObject{{QStringLiteral("repo"), QStringLiteral("acme/app")}}}});
  app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
  said.clear();
  listenCi(app_.get(), &said);
  // Meanwhile, while the app was closed, !8 failed and !9 passed a new run.
  merge({myMr("7", "failed"), myMr("8", "failed"), myMr("9", "running")});
  EXPECT_EQ(app_->ciHistory(taskId), history);
  ASSERT_EQ(said.size(), 1) << "one for the run that finished while closed";
  EXPECT_TRUE(said.first().body.contains(QStringLiteral("!8")));
  EXPECT_FALSE(said.first().body.contains(QStringLiteral("!7")));
  said.clear();
  merge({myMr("7", "failed"), myMr("8", "failed"), myMr("9", "running")});
  EXPECT_TRUE(said.isEmpty()) << "and nothing twice";
}

TEST_F(LocalFeatures, ASecondAccountDoesNotInheritTheFirstAccountsCiHistoryOrPendingRun) {
  const auto update = [this](const QString& account) {
    QJsonObject settings;
    settings.insert("integrations", QJsonObject{{"github", QJsonObject{{"repo", "acme/app"}, {"accountId", account}}}});
    app_->setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson()));
  };
  QVector<CiSaid> said;
  listenCi(app_.get(), &said);
  update("one");
  merge({myMr("17", "running")});
  merge({myMr("17", "failed")});
  ASSERT_EQ(said.size(), 1);
  QString first;
  for(const auto& current : app_->tasks()->items()) {
    if(current.externalId == QStringLiteral("!17")) {
      first = current.id;
    }
  }
  ASSERT_FALSE(first.isEmpty());
  ASSERT_EQ(app_->ciHistory(first).size(), 1);
  said.clear();
  update("two");
  EXPECT_TRUE(app_->ciHistory(first).isEmpty());
  merge({myMr("17", "success")});
  EXPECT_TRUE(said.isEmpty());
  update("one");
  merge({myMr("17", "failed")});
  EXPECT_TRUE(said.isEmpty());
  EXPECT_EQ(app_->ciHistory(first).size(), 1);
}

TEST_F(LocalFeatures, TheFirstSyncAfterLaunchIsOneSummary) {
  // Seen before (ci-seen.json from an earlier session), finished meanwhile.
  QVector<heap::ci::Observation> before;
  for(const QString& n : {QStringLiteral("7"), QStringLiteral("8"), QStringLiteral("9")}) {
    heap::ci::Observation o;
    o.key = heap::ci::keyOf(QStringLiteral("https://github.com/acme/app/pull/") + n);
    o.run = QStringLiteral("abc");
    o.state = QStringLiteral("running");
    before.append(o);
  }
  app_->observeCiAt(before, QStringLiteral("earlier"), QDateTime::currentDateTime());
  QVector<CiSaid> said;
  listenCi(app_.get(), &said);
  merge({myMr("7", "failed"), myMr("8", "failed"), myMr("9", "success")});
  ASSERT_EQ(said.size(), 1) << "no storm";
  EXPECT_EQ(said.first().title, QStringLiteral("CI while you were away · 2 failed, 1 passed"));
  EXPECT_EQ(said.first().kind, QStringLiteral("ci"));
  QSignalSpy opened(app_.get(), &AppController::ciInboxRequested);
  app_->reminderAction(said.first().route, QStringLiteral("open"));
  ASSERT_EQ(opened.count(), 1);
  EXPECT_EQ(opened.first().at(0).toString(), app_->activeProfileId());
  EXPECT_TRUE(opened.first().at(1).toString().isEmpty()) << "open the inbox, not an arbitrary task";
}

TEST_F(LocalFeatures, CiOfAReviewFoldedIntoItsIssueIsNewsToo) {
  // Jira + GitLab: the merge request shows on its Jira issue (APP-293), and
  // the CI notification used to stop at the fold.
  Task issue;
  issue.id = QStringLiteral("J-1");
  issue.title = QStringLiteral("the issue");
  issue.status = QStringLiteral("todo");
  issue.priority = QStringLiteral("P2");
  issue.externalProvider = QStringLiteral("jira");
  issue.externalId = QStringLiteral("PROJ-1");
  app_->tasks()->upsert(issue);
  QVector<CiSaid> said;
  listenCi(app_.get(), &said);
  ExternalTask mr = myMr("7", "running");
  mr.details.insert(QStringLiteral("sourceBranch"), QStringLiteral("PROJ-1-cache"));
  merge({mr});
  mr.details.insert(QStringLiteral("pipeline"), QStringLiteral("failed"));
  merge({mr});
  ASSERT_EQ(said.size(), 1);
  EXPECT_EQ(said.first().kind, QStringLiteral("ci"));
  QSignalSpy opened(app_.get(), &AppController::ciInboxRequested);
  app_->reminderAction(said.first().route, QStringLiteral("open"));
  ASSERT_EQ(opened.count(), 1);
  const auto entry = app_->inboxAction(opened.first().at(1).toString(), opened.first().at(2).toString(), QStringLiteral("ciNotification"));
  EXPECT_EQ(entry.value("taskId").toString(), issue.id);
  EXPECT_EQ(entry.value("url").toString(), mr.url);
}

TEST_F(LocalFeatures, CiOfAMergeRequestIOnlyReviewIsQuiet) {
  QVector<CiSaid> said;
  listenCi(app_.get(), &said);
  ExternalTask mr = myMr("7", "running");
  mr.details.insert(QStringLiteral("mine"), false);
  merge({mr});
  mr.details.insert(QStringLiteral("pipeline"), QStringLiteral("failed"));
  merge({mr});
  EXPECT_TRUE(said.isEmpty());
}
