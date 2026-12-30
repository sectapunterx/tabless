// Profile export / import round-trip for calendar events (HEAP-54).
//
// Events live in a global pool, so profileToJson() could not see them and a
// profile export silently dropped the entire calendar. These tests pin the
// fix: export includes the events attributed to the active profile, and import
// restores them into the global pool re-attributed to the imported profile
// with fresh ids.
//
// Headless via offscreen QPA + AppDataLocation test mode.

#include "AppController.h"
#include "Models.h"

#include "platform/Paths.h"
#include "profile/ProfileArchive.h"

#include <QApplication>
#include <QDate>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QUrl>
#include <QVector>

#include <gtest/gtest.h>

#include <algorithm>
#include <iostream>

namespace {

CalEvent makeEvent(const QString& id, const QString& title, const QString& profileId) {
  CalEvent e;
  e.id = id;
  e.title = title;
  e.type = QStringLiteral("sync");
  e.start = 9.0;
  e.end = 10.0;
  e.date = QDate(2026, 5, 19);
  e.profileId = profileId;
  return e;
}

}  // namespace

class ProfileIoTest : public ::testing::Test {
 protected:
  void SetUp() override {
    ASSERT_TRUE(data_.isValid());
    heap::paths::setDataDir(data_.path());
    app_ = std::make_unique<AppController>();
  }

  QVariantMap review(const QUrl& file) {
    auto* transfer = app_->profileTransfer();
    QSignalSpy ready(transfer, &ProfileTransfer::reviewed);
    EXPECT_TRUE(transfer->preview(file));
    EXPECT_TRUE(transfer->busy());
    EXPECT_FALSE(transfer->apply(true));
    if(!ready.wait(10000)) {
      ADD_FAILURE() << "Preview did not finish";
      return {};
    }
    EXPECT_FALSE(transfer->busy());
    return ready.first().first().toMap();
  }

  QString apply(bool merge) {
    auto* transfer = app_->profileTransfer();
    QSignalSpy done(transfer, &ProfileTransfer::finished);
    EXPECT_TRUE(transfer->apply(merge));
    EXPECT_FALSE(transfer->apply(merge));
    if(done.isEmpty() && !done.wait(10000)) {
      ADD_FAILURE() << "Import did not finish";
      return "timeout";
    }
    EXPECT_FALSE(transfer->busy());
    return done.first().first().toString();
  }

  void TearDown() override {
    app_.reset();
  }

  bool exportTo(const QString& path) {
    auto* transfer = app_->profileTransfer();
    QSignalSpy written(transfer, &ProfileTransfer::exported);
    if(!transfer->exportFile(QUrl::fromLocalFile(path)) || (written.isEmpty() && !written.wait(10000))) {
      ADD_FAILURE() << "Export did not finish";
      return false;
    }
    return written.first().first().toBool();
  }

  QTemporaryDir data_;
  std::unique_ptr<AppController> app_;
};

TEST_F(ProfileIoTest, ExportWorksBeforeTheFirstSave) {
  const QTemporaryDir out;
  ASSERT_TRUE(out.isValid());
  const auto file = out.filePath(QStringLiteral("state.json"));
  ASSERT_FALSE(QFile::exists(data_.filePath(QStringLiteral("state.json"))));
  ASSERT_FALSE(QFile::exists(file));
  ASSERT_TRUE(exportTo(file));
  EXPECT_FALSE(review(QUrl::fromLocalFile(file)).contains(QStringLiteral("error")));
  EXPECT_TRUE(exportTo(data_.filePath(QStringLiteral("profile.json"))));
}

TEST_F(ProfileIoTest, ExportCannotReplaceLocalStateOrFollowALinkToIt) {
  const auto state = data_.filePath(QStringLiteral("state.json"));
  EXPECT_FALSE(exportTo(state));
  ASSERT_FALSE(app_->createProfile(QStringLiteral("Save before export"), QString()).isEmpty());
  app_->flushSave();
  QFile stored(state);
  ASSERT_TRUE(stored.open(QIODevice::ReadOnly));
  const auto saved = stored.readAll();
  stored.close();
  ASSERT_FALSE(saved.isEmpty());
  EXPECT_FALSE(exportTo(state));
#if defined(Q_OS_WIN) || defined(Q_OS_MACOS)
  EXPECT_FALSE(exportTo(data_.filePath(QStringLiteral("STATE.JSON"))));
#endif
#if defined(Q_OS_UNIX)
  const QTemporaryDir links;
  ASSERT_TRUE(links.isValid());
  const auto alias = links.filePath(QStringLiteral("alias.json"));
  const auto parent = links.filePath(QStringLiteral("folder"));
  ASSERT_TRUE(QFile::link(state, alias));
  ASSERT_TRUE(QFile::link(data_.path(), parent));
  EXPECT_FALSE(exportTo(alias));
  EXPECT_FALSE(exportTo(QDir(parent).filePath(QStringLiteral("state.json"))));
  EXPECT_TRUE(exportTo(QDir(parent).filePath(QStringLiteral("export.json"))));
#endif
  ASSERT_TRUE(stored.open(QIODevice::ReadOnly));
  EXPECT_EQ(stored.readAll(), saved);
}

TEST_F(ProfileIoTest, RecoveryReopensOneChosenProfileAndItsDraftsWithoutCrossingOwners) {
  const QTemporaryDir other;
  ASSERT_TRUE(other.isValid());
  const auto file = QUrl::fromLocalFile(other.filePath("recovery.json"));
  const auto source = app_->createProfile("Source", "");
  ASSERT_FALSE(source.isEmpty());
  Task task;
  task.id = "RECOVERY-1";
  task.status = "todo";
  task.title = "Offline work";
  app_->tasks()->reset({task});
  const auto active = app_->createProfile("Active", "");
  ASSERT_FALSE(active.isEmpty());
  ASSERT_NE(source, active);
  const auto before = app_->profiles().size();
  app_->events()->reset({makeEvent("first", "Source review", source), makeEvent("second", "Active planning", active)});
  ASSERT_TRUE(
      app_->saveCaptureDraft(source, {{"text", "offline draft"}, {"previous", QVariantList{QVariantMap{{"text", "older draft"}}}}}));
  ASSERT_TRUE(app_->saveCaptureDraft(active, {{"text", "other profile draft"}}));
  QSignalSpy copy(app_.get(), &AppController::storageRecoveryFinished);
  ASSERT_TRUE(app_->saveStateCopyTo(file));
  ASSERT_TRUE(copy.wait(5000));
  ASSERT_TRUE(QFileInfo::exists(file.toLocalFile()));
  auto* transfer = app_->profileTransfer();
  const auto preview = review(file);
  ASSERT_FALSE(preview.contains("error")) << preview.value("error").toString().toStdString();
  EXPECT_EQ(preview.value("recoveryProfiles").toList().size(), before);
  EXPECT_EQ(preview.value("recoveryId").toString(), active);
  EXPECT_EQ(preview.value("recoveryDrafts").toInt(), 1);
  EXPECT_FALSE(transfer->selectRecoveryProfile("not-in-file"));
  const auto selectSource = [&]() {
    QSignalSpy ready(transfer, &ProfileTransfer::reviewed);
    if(!transfer->selectRecoveryProfile(source) || !ready.wait(5000)) {
      ADD_FAILURE() << "Profile selection did not finish";
      return QVariantMap();
    }
    return ready.first().first().toMap();
  };
  const auto selected = selectSource();
  ASSERT_FALSE(selected.contains("error"));
  EXPECT_EQ(selected.value("recoveryId").toString(), source);
  EXPECT_EQ(selected.value("hash").toString(), preview.value("hash").toString());
  EXPECT_EQ(selected.value("tasks").toInt(), 1);
  EXPECT_EQ(selected.value("events").toInt(), 1);
  EXPECT_EQ(selected.value("recoveryDrafts").toInt(), 2);
  ASSERT_TRUE(apply(false).isEmpty());
  const auto restored = app_->activeProfileId();
  ASSERT_NE(restored, source);
  ASSERT_NE(restored, active);
  EXPECT_EQ(app_->profiles().size(), before + 1);
  ASSERT_EQ(app_->tasks()->rowCount(), 1);
  EXPECT_EQ(app_->tasks()->items().first().title, task.title);
  QStringList recovered;
  for(const auto& note : app_->notes()->items()) {
    recovered.append(note.body);
  }
  EXPECT_TRUE(recovered.contains("offline draft"));
  EXPECT_TRUE(recovered.contains("older draft"));
  EXPECT_FALSE(recovered.contains("other profile draft"));
  QStringList events;
  for(const auto& item : app_->events()->items()) {
    if(item.profileId == restored) {
      events.append(item.title);
    }
  }
  EXPECT_EQ(events, QStringList{"Source review"});

  ASSERT_FALSE(review(file).contains("error"));
  QFile changed(file.toLocalFile());
  ASSERT_TRUE(changed.open(QIODevice::Append));
  ASSERT_EQ(changed.write(" "), 1);
  changed.close();
  EXPECT_TRUE(selectSource().contains("error"));
  EXPECT_FALSE(transfer->apply(false));
  EXPECT_EQ(app_->profiles().size(), before + 1);
}

TEST_F(ProfileIoTest, RecoveryDoesNotGuessBetweenRepeatedProfileIdsOrAnUnknownActiveOwner) {
  const auto url = QUrl::fromLocalFile(data_.filePath("ambiguous.json"));
  const auto write = [&](const QByteArray& json) {
    QFile f(url.toLocalFile());
    ASSERT_TRUE(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
    ASSERT_EQ(f.write(json), json.size());
  };
  write(R"({"kind":"tabless.recovery","activeProfileId":"a","schemaVersion":12,"events":[],
            "profiles":[{"id":"a","name":"One"},{"id":"a","name":"Two"}]})");
  EXPECT_TRUE(review(url).contains("error"));
  EXPECT_FALSE(app_->profileTransfer()->apply(false));
  write(R"({"kind":"tabless.recovery","activeProfileId":"absent","schemaVersion":12,"events":[],
            "profiles":[{"id":"a","name":"One"},{"id":"b","name":"Two"}]})");
  EXPECT_TRUE(review(url).contains("error"));
  EXPECT_FALSE(app_->profileTransfer()->apply(false));
}

TEST_F(ProfileIoTest, ExportIncludesProfileEventsAndImportRestoresThem) {
  const QString active = app_->activeProfileId();
  app_->events()->reset({makeEvent(QStringLiteral("ev-src"), QStringLiteral("Standup XYZ"), active)});

  const QString json = app_->exportActiveProfileJson();
  ASSERT_FALSE(json.isEmpty());
  EXPECT_TRUE(json.contains(QStringLiteral("\"events\"")));
  EXPECT_TRUE(json.contains(QStringLiteral("Standup XYZ")));

  const int before = app_->events()->rowCount();
  const QString err = app_->importProfileFromJson(json, /*activate=*/false);
  EXPECT_TRUE(err.isEmpty()) << err.toStdString();
  EXPECT_GT(app_->events()->rowCount(), before);

  // The imported profile is the newest one; its events are in the global pool,
  // re-attributed to it and given a fresh id (never the source "ev-src").
  const QVariantList profs = app_->profiles();
  ASSERT_FALSE(profs.isEmpty());
  const QString newId = profs.last().toMap().value(QStringLiteral("id")).toString();

  int matched = 0;
  for(const CalEvent& ev : app_->events()->items()) {
    if(ev.title == QStringLiteral("Standup XYZ") && ev.profileId == newId) {
      ++matched;
      EXPECT_NE(ev.id, QStringLiteral("ev-src"));
      EXPECT_TRUE(ev.id.startsWith(QStringLiteral("ev-")));
    }
  }
  EXPECT_EQ(matched, 1);
}

TEST_F(ProfileIoTest, ExportExcludesOtherProfilesEvents) {
  const QString active = app_->activeProfileId();
  app_->events()->reset({
      makeEvent(QStringLiteral("ev-mine"), QStringLiteral("MineEvent"), active),
      makeEvent(QStringLiteral("ev-other"), QStringLiteral("OtherEvent"), QStringLiteral("some-other-profile")),
  });

  const QString json = app_->exportActiveProfileJson();
  EXPECT_TRUE(json.contains(QStringLiteral("MineEvent")));
  EXPECT_FALSE(json.contains(QStringLiteral("OtherEvent")));
}

// R3-080: the import shows what a file holds before anything is written, and
// "merge" adds only what the active profile does not have — a task whose id
// is already here is never overwritten.
TEST_F(ProfileIoTest, PreviewThenMergeKeepsMatchingIds) {
  Task a;
  a.id = QStringLiteral("MRG-1");
  a.title = QStringLiteral("kept as it is");
  a.status = QStringLiteral("todo");
  Task b = a;
  b.id = QStringLiteral("MRG-2");
  b.title = QStringLiteral("comes back");
  app_->tasks()->reset({a, b});
  QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const QUrl url = QUrl::fromLocalFile(dir.filePath(QStringLiteral("profile-work.json")));
  auto* transfer = app_->profileTransfer();
  QSignalSpy written(transfer, &ProfileTransfer::exported);
  ASSERT_TRUE(transfer->exportFile(url));
  ASSERT_TRUE(written.wait(10000));
  ASSERT_TRUE(written.first().first().toBool());

  const QVariantMap pv = review(url);
  EXPECT_FALSE(pv.contains(QStringLiteral("error")));
  EXPECT_EQ(pv.value(QStringLiteral("file")).toString(), QStringLiteral("profile-work.json"));
  EXPECT_EQ(pv.value(QStringLiteral("tasks")).toInt(), 2);
  EXPECT_FALSE(pv.value(QStringLiteral("version")).toString().isEmpty());
  EXPECT_GE(pv.value("kept").toInt(), 2);
  EXPECT_EQ(pv.value("activeId").toString(), app_->activeProfileId());
  EXPECT_FALSE(pv.value("hash").toString().isEmpty());

  // The local copy of MRG-1 changed since; MRG-2 was deleted.
  a.title = QStringLiteral("edited here");
  app_->tasks()->reset({a});
  const int profiles = static_cast<int>(app_->profiles().size());
  EXPECT_FALSE(apply(true).isEmpty());
  EXPECT_EQ(app_->tasks()->items().size(), 1);
  EXPECT_EQ(review(url).value("kept").toInt(), pv.value("kept").toInt() - 1);
  EXPECT_TRUE(apply(true).isEmpty());
  EXPECT_EQ(static_cast<int>(app_->profiles().size()), profiles) << "a merge makes no new profile";
  QHash<QString, QString> titles;
  for(const Task& t : app_->tasks()->items()) {
    titles.insert(t.id, t.title);
  }
  EXPECT_EQ(titles.value(QStringLiteral("MRG-1")), QStringLiteral("edited here"));
  EXPECT_EQ(titles.value(QStringLiteral("MRG-2")), QStringLiteral("comes back"));

  const QVariantMap bad = review(QUrl::fromLocalFile(dir.filePath(QStringLiteral("missing.json"))));
  EXPECT_TRUE(bad.contains(QStringLiteral("error")));
}

TEST_F(ProfileIoTest, FileRevisionTargetAndMissingFilesAreVisibleBeforeApplying) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const auto url = QUrl::fromLocalFile(dir.filePath("import.json"));
  const auto write = [&](const QByteArray& data) {
    QFile f(url.toLocalFile());
    ASSERT_TRUE(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
    ASSERT_EQ(f.write(data), data.size());
  };
  write(R"({"profile":{"id":"import","name":"Work","docPages":[{"id":"guide","title":"Guide","body":"Details"}],
            "people":[{"id":"123","name":"Ada"}]},"attachmentsOmitted":3})");
  const auto preview = review(url);
  ASSERT_FALSE(preview.contains("error"));
  EXPECT_EQ(preview.value("people").toInt(), 1);
  EXPECT_EQ(preview.value("docs").toInt(), 1);
  EXPECT_EQ(preview.value("omitted").toInt(), 3);
  ASSERT_FALSE(preview.value("hash").toString().isEmpty());
  const auto before = app_->profiles().size();
  const auto oldId = app_->activeProfileId();
  ASSERT_FALSE(app_->createProfile("Another target", "#246688").isEmpty());
  EXPECT_FALSE(apply(true).isEmpty());
  app_->setActiveProfileId(oldId);
  ASSERT_FALSE(review(url).contains("error"));
  write(R"({"profile":{"id":"import","name":"Different"}})");
  EXPECT_FALSE(apply(false).isEmpty());
  EXPECT_EQ(app_->profiles().size(), before + 1);
  ASSERT_FALSE(review(url).contains("error"));
  write(R"({"profile":{"id":"import","name":"Work","tasks":[{"id":"T-1"},{"id":"T-1"}]}})");
  EXPECT_FALSE(apply(true).isEmpty());
  EXPECT_TRUE(review(url).contains("error"));
  EXPECT_FALSE(app_->profileTransfer()->apply(false));
  EXPECT_EQ(app_->profiles().size(), before + 1);
}

TEST_F(ProfileIoTest, MergeAddsDocsCatalogueAndKeepsLocalLinkNames) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const auto url = QUrl::fromLocalFile(dir.filePath("catalogue.json"));
  QFile f(url.toLocalFile());
  ASSERT_TRUE(f.open(QIODevice::WriteOnly));
  const QByteArray data = R"({"profile":{"id":"we","name":"Work","docs":{
    "sections":[{"id":"refs","items":[{"url":"https://host/one","title":"incoming"},{"url":"https://host/two"}]}],
    "snippets":[{"title":"Build","code":"make"}],"contacts":[{"name":"Sam","channel":"@sam"}]}}})";
  ASSERT_EQ(f.write(data), data.size());
  f.close();
  app_->setDocsState(R"({"sections":[{"id":"refs","items":[{"url":"https://host/one","title":"original"}]}]})");
  const auto p = review(url);
  EXPECT_EQ(p.value("links").toInt(), 2);
  EXPECT_EQ(p.value("snippets").toInt(), 1);
  EXPECT_EQ(p.value("contacts").toInt(), 1);
  EXPECT_EQ(p.value("kept").toInt(), 1);
  ASSERT_TRUE(apply(true).isEmpty());
  const auto docs = QJsonDocument::fromJson(app_->docsState().toUtf8()).object();
  const auto items = docs.value("sections").toArray().first().toObject().value("items").toArray();
  ASSERT_EQ(items.size(), 2);
  EXPECT_EQ(items.first().toObject().value("title").toString(), "original");
  EXPECT_EQ(items.last().toObject().value("url").toString(), "https://host/two");
  EXPECT_EQ(docs.value("snippets").toArray().size(), 1);
  EXPECT_EQ(docs.value("contacts").toArray().size(), 1);
  // A repeated transfer must not duplicate links, snippets or contacts.
  const auto again = review(url);
  EXPECT_EQ(again.value("kept").toInt(), 4);
  EXPECT_TRUE(apply(true).isEmpty());
  EXPECT_EQ(QJsonDocument::fromJson(app_->docsState().toUtf8()).object(), docs);
}

TEST_F(ProfileIoTest, LargeExportHoldsTheSelectedProfileAndAllowsEventsBeforeCompletion) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const auto file = QUrl::fromLocalFile(dir.filePath("big.json"));
  QVector<Task> tasks;
  for(int i = 1; i <= 10000; ++i) {
    Task t;
    t.id = "X-" + QString::number(i);
    t.title = "Ticket " + QString::number(i);
    t.status = "todo";
    tasks.append(t);
  }
  app_->tasks()->reset(tasks);
  auto* transfer = app_->profileTransfer();
  QSignalSpy written(transfer, &ProfileTransfer::exported);
  bool serviced = false;
  QTimer::singleShot(0, transfer, [&]() {
    serviced = transfer->busy();
  });
  QElapsedTimer clock;
  clock.start();
  ASSERT_TRUE(transfer->exportFile(file));
  const auto launch = clock.elapsed();
  EXPECT_FALSE(transfer->exportFile(file));
  app_->tasks()->reset({});
  ASSERT_TRUE(written.wait(30000));
  EXPECT_TRUE(written.first().first().toBool());
  EXPECT_TRUE(serviced);
  std::cout << "10k profile export, UI dispatch and total (ms) " << launch << " " << clock.elapsed() << std::endl;
  auto* io = app_->profileTransfer();
  const auto p = review(file);
  EXPECT_EQ(p.value("tasks").toInt(), 10000);
  io->dismiss();
  EXPECT_FALSE(io->apply(true));
  EXPECT_TRUE(app_->tasks()->items().isEmpty());
  // Every id collides. The existing profile keeps its ids. Its copy must
  // allocate in one pass, retain task links and leave 20,000 distinct ids.
  app_->tasks()->reset(tasks);
  const auto original = app_->activeProfileId();
  clock.restart();
  const auto copied = app_->duplicateProfile(original, "Ten thousand duplicate ids");
  std::cout << "10k profile with all ids already used, duplicate (ms) " << clock.elapsed() << std::endl;
  ASSERT_FALSE(copied.isEmpty());
  EXPECT_NE(copied, original);
  const auto& local = app_->tasks()->items();
  ASSERT_EQ(local.size(), 10000);
  QSet<QString> seen;
  for(const auto& task : tasks) {
    seen.insert(task.id);
  }
  for(const auto& task : local) {
    seen.insert(task.id);
  }
  EXPECT_EQ(seen.size(), 20000);
  EXPECT_EQ(app_->nextTaskIdFor(QStringLiteral("X")), "X-20001");
}

TEST_F(ProfileIoTest, RenumberedHistoryAndWaitingLinksFollowTheImportedTask) {
  Task source;
  source.id = "TASKCOPY-24";
  source.title = "Original";
  source.status = "todo";
  app_->tasks()->reset({source});
  const auto data = QStringLiteral(R"({"profile":{"id":"import-related","name":"Context",
    "tasks":[{"id":"TASKCOPY-24","title":"Imported task","status":"todo"}],
    "statusLog":[{"task":"TASKCOPY-24","from":"prog","to":"todo","at":"2026-03-01T10:00:00Z"}],
    "people":[{"id":"friend","name":"Sam"}],
    "waitingOn":[{"task":"TASKCOPY-24","person":"friend","since":"2026-03-01T11:00:00Z"}]}})");
  ASSERT_TRUE(app_->importProfileFromJson(data, true).isEmpty());
  const auto& rows = app_->tasks()->items();
  ASSERT_EQ(rows.size(), 1);
  const auto id = rows.first().id;
  EXPECT_NE(id, source.id);
  const auto profile = QJsonDocument::fromJson(app_->exportActiveProfileJson().toUtf8()).object().value("profile").toObject();
  for(const auto* field : {"waitingOn", "statusLog"}) {
    const auto history = profile.value(field).toArray();
    ASSERT_EQ(history.size(), 1);
    EXPECT_EQ(history.first().toObject().value("task").toString(), id);
  }
}

TEST_F(ProfileIoTest, ImportCannotAttachAnOverrideOrTaskLinkToAnUnrelatedLocalRecord) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const auto file = QUrl::fromLocalFile(dir.filePath("peer.json"));
  const auto write = [&](const QByteArray& data) {
    QFile f(file.toLocalFile());
    ASSERT_TRUE(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
    ASSERT_EQ(f.write(data), data.size());
  };
  auto local = makeEvent("meeting", "Personal", app_->activeProfileId());
  local.rrule = "FREQ=WEEKLY";
  app_->events()->reset({local});
  write(R"({"profile":{"name":"Office","id":"peer","events":[
     {"id":"meeting","title":"Standup","rrule":"FREQ=DAILY","date":"2026-05-19","start":9,"end":10},
     {"id":"change","title":"Moved","masterId":"meeting","originalDate":"2026-05-19","date":"2026-05-20","start":11,"end":12}]}})");
  const auto data = review(file);
  EXPECT_EQ(data.value("mergeConflict").toString(), "meeting");
  EXPECT_FALSE(app_->profileTransfer()->apply(true));
  EXPECT_EQ(app_->events()->items().size(), 1);
  ASSERT_TRUE(apply(false).isEmpty());
  const auto events = app_->events()->items();
  ASSERT_EQ(events.size(), 3);
  const auto series = std::find_if(events.cbegin(), events.cend(), [](const auto& event) {
    return event.title == "Standup";
  });
  const auto moved = std::find_if(events.cbegin(), events.cend(), [](const auto& event) {
    return event.title == "Moved";
  });
  ASSERT_NE(series, events.cend());
  ASSERT_NE(moved, events.cend());
  EXPECT_NE(series->id, local.id);
  EXPECT_EQ(moved->masterId, series->id);

  Task localTask;
  localTask.id = "SAME-1";
  localTask.title = "Local task";
  localTask.status = "todo";
  app_->tasks()->reset({localTask});
  write(R"({"profile":{"name":"Other","id":"other","tasks":[
    {"id":"SAME-1","title":"External task"},{"id":"SAME-2","title":"Follow up","links":[{"type":"blocks","targetId":"SAME-1"}]}],
    "events":[{"id":"orphan","title":"Orphan","masterId":"meeting","taskId":"SAME-1","originalDate":"2026-05-19","date":"2026-05-20"}]}})");
  const auto taskPreview = review(file);
  EXPECT_EQ(taskPreview.value("standalone").toInt(), 1);
  EXPECT_EQ(taskPreview.value("mergeConflict").toString(), "SAME-1");
  EXPECT_FALSE(app_->profileTransfer()->apply(true));
  EXPECT_EQ(app_->tasks()->items().size(), 1);
  ASSERT_TRUE(apply(false).isEmpty());
  const auto imported = app_->events()->items();
  const auto orphan = std::find_if(imported.cbegin(), imported.cend(), [](const auto& event) {
    return event.title == "Orphan";
  });
  ASSERT_NE(orphan, imported.cend());
  EXPECT_TRUE(orphan->masterId.isEmpty());
  EXPECT_FALSE(orphan->originalDate.isValid());
  EXPECT_NE(orphan->taskId, localTask.id);
  EXPECT_GE(app_->tasks()->indexOfId(orphan->taskId), 0);
}

TEST_F(ProfileIoTest, CopiedAndImportedMeetingsKeepTheNoteForTheOriginalOccurrence) {
  const auto original = app_->activeProfileId();
  auto series = makeEvent("meeting@host", "Daily", original);
  series.rrule = "FREQ=WEEKLY";
  auto moved = makeEvent("moved", "Daily moved", original);
  moved.masterId = series.id;
  moved.originalDate = series.date;
  moved.date = series.date.addDays(1);
  auto one = makeEvent("single@host", "Handover", original);
  app_->events()->reset({series, moved, one});
  const auto minutes = app_->openOrCreateMeetingNote(moved.id, moved.date);
  const auto handover = app_->openOrCreateMeetingNote(one.id, one.date);
  ASSERT_FALSE(minutes.isEmpty());
  ASSERT_FALSE(handover.isEmpty());
  ASSERT_NE(minutes, handover);
  const auto archive = app_->exportActiveProfileJson();
  const auto check = [&]() {
    const auto owner = app_->activeProfileId();
    EXPECT_NE(owner, original);
    const auto count = app_->notes()->rowCount();
    int checked = 0;
    // The operation may trigger live calendar bindings, so iterate a snapshot.
    const auto events = app_->events()->items();
    for(const auto& item : events) {
      if(item.profileId != owner || item.title == series.title) {
        continue;
      }
      EXPECT_NE(item.id, one.id);
      EXPECT_NE(item.id, moved.id);
      EXPECT_EQ(app_->openOrCreateMeetingNote(item.id, item.date), item.title == one.title ? handover : minutes);
      ++checked;
    }
    EXPECT_EQ(checked, 2);
    EXPECT_EQ(app_->notes()->rowCount(), count);
  };
  ASSERT_FALSE(app_->duplicateProfile(original, "Copy with calendar").isEmpty());
  check();
  ASSERT_TRUE(app_->importProfileFromJson(archive, true).isEmpty());
  check();
}

TEST_F(ProfileIoTest, MergedMeetingsNeverAssumeASubscriptionOrAnUnrelatedNote) {
  const QTemporaryDir dir;
  ASSERT_TRUE(dir.isValid());
  const auto file = QUrl::fromLocalFile(dir.filePath("team.json"));
  const auto write = [&](const QByteArray& data) {
    QFile f(file.toLocalFile());
    ASSERT_TRUE(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
    ASSERT_EQ(f.write(data), data.size());
  };
  write(R"({"profile":{"id":"other","name":"Other",
    "notes":[{"id":"minutes014","title":"Review","body":"release"}],
    "events":[{"id":"sub:x:user@host","title":"Review","date":"2026-05-19","start":9,"end":10}],
    "meetingNotes":{"ev:sub:x:user@host@undated":"minutes014"}}})");
  ASSERT_TRUE(review(file).value("mergeConflict").toString().isEmpty());
  ASSERT_TRUE(apply(true).isEmpty());
  int matches = 0;
  for(const auto& event : app_->events()->items()) {
    if(event.title == "Review" && event.profileId == app_->activeProfileId()) {
      EXPECT_FALSE(app_->isSubscriptionEvent(event.id));
      EXPECT_EQ(app_->meetingNoteIdFor(event.id, event.title, event.date), "minutes014");
      ++matches;
    }
  }
  EXPECT_EQ(matches, 1);
  write(R"({"profile":{"id":"third","name":"Third",
    "notes":[{"id":"minutes014","title":"Private","body":"another team"}],
    "events":[{"id":"other-event014","title":"Planning","date":"2026-05-21"}],
    "meetingNotes":{"ev:other-event014@undated":"minutes014"}}})");
  EXPECT_EQ(review(file).value("mergeConflict").toString(), "minutes014");
  EXPECT_FALSE(app_->profileTransfer()->apply(true));
}

TEST_F(ProfileIoTest, OldNotesSurviveAndExportedTimerDoesNotCountTimeOnDisk) {
  const auto archived = heap::profiles::parse(R"({"schemaVersion":7,"profile":{"name":"Old","id":"v7","notes":"# From 2019\nOriginal"}})");
  ASSERT_TRUE(archived.errorKey.isEmpty());
  ASSERT_EQ(archived.profile.notes.size(), 1);
  EXPECT_TRUE(archived.profile.notes.first().body.contains("Original"));

  Task task;
  task.id = "XTIME-22";
  task.timerStartedAt = QDateTime(QDate(2025, 6, 12), QTime(13, 30));
  task.title = "Old timer";
  task.status = "prog";
  app_->tasks()->reset({task});
  auto archive = QJsonDocument::fromJson(app_->exportActiveProfileJson().toUtf8()).object();
  archive["exportedAt"] = task.timerStartedAt.addSecs(127).toString(Qt::ISODate);
  const auto imported = heap::profiles::parse(QJsonDocument(archive).toJson());
  ASSERT_TRUE(imported.errorKey.isEmpty());
  ASSERT_EQ(imported.profile.tasks.size(), 1);
  const auto& copy = imported.profile.tasks.first();
  EXPECT_FALSE(copy.timerStartedAt.isValid());
  EXPECT_EQ(copy.trackedSeconds, 127);
  EXPECT_EQ(copy.local.sessions.size(), 1);
  EXPECT_EQ(imported.summary.value("timers").toInt(), 1);
  EXPECT_EQ(app_->tasks()->items().first().timerStartedAt, task.timerStartedAt);
}

int main(int argc, char** argv) {
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QStandardPaths::setTestModeEnabled(true);
  QTemporaryDir scratch;
  scratch.setAutoRemove(true);
  qputenv("XDG_CONFIG_HOME", scratch.path().toUtf8());
  qputenv("XDG_DATA_HOME", scratch.path().toUtf8());

  QApplication qapp(argc, argv);

  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
