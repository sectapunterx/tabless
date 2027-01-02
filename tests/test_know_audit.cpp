// Regressions from the 2026-09-30 audit, notes / docs / markdown area.
//
// Each block names the audit item it pins. The pure halves (vault planning,
// markdown ops) are covered next to their code; these go through a real
// AppController and, for the vault, through the disk.

#include "AppController.h"
#include "CodeHighlighter.h"
#include "Models.h"
#include "StateSerializer.h"

#include "notes/MeetingNotes.h"
#include "notes/NoteGraph.h"
#include "notes/VaultReview.h"
#include "platform/Paths.h"
#include "storage/Attachments.h"

#include <QApplication>
#include <QClipboard>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSaveFile>
#include <QSettings>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <QTextBlock>
#include <QTextDocument>
#include <QTextLayout>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <gtest/gtest.h>

#include <algorithm>
#include <cstdio>

namespace {

class KnowAuditTest : public ::testing::Test {
 protected:
  void SetUp() override {
    app_ = std::make_unique<AppController>();
    app_->notes()->reset({});
    app_->setNotesState(QString());
    // The test profile persists between runs; start from no pages either.
    app_->docPages()->reset({});
    ASSERT_TRUE(dir_.isValid());
  }

  void TearDown() override {
    app_.reset();
  }

  QString path(const QString& rel) const {
    return dir_.path() + QLatin1Char('/') + rel;
  }

  void writeFile(const QString& rel, const QByteArray& bytes) const {
    QDir().mkpath(QFileInfo(path(rel)).absolutePath());
    QFile f(path(rel));
    ASSERT_TRUE(f.open(QIODevice::WriteOnly));
    f.write(bytes);
  }

  QString readFile(const QString& full) const {
    QFile f(full);
    if(!f.open(QIODevice::ReadOnly)) {
      return {};
    }
    return QString::fromUtf8(f.readAll());
  }

  const Note* byTitle(const QString& title) const {
    for(const Note& n : app_->notes()->items()) {
      if(n.title == title) {
        return &n;
      }
    }
    return nullptr;
  }

  QUrl url(const QString& rel = QString()) const {
    return QUrl::fromLocalFile(rel.isEmpty() ? dir_.path() : path(rel));
  }

  QTemporaryDir dir_;

  QVariantMap table(const QVariant& source, const QVariantMap& options = {}, bool commit = false) {
    QSignalSpy ready(app_.get(), &AppController::tableImportReady);
    const auto request = app_->processTableImport(source, options, commit).value("request").toString();
    if(request.isEmpty() || (!ready.count() && !ready.wait(10000))) {
      ADD_FAILURE() << "file conversion must complete asynchronously";
      return {};
    }
    const auto result = ready.takeFirst();
    EXPECT_EQ(result.at(0).toString(), request);
    return result.at(1).toMap();
  }

  QVariantMap review(const QString& id, const QString& op = QStringLiteral("inspect"), const QString& token = {}, const QUrl& path = {}) {
    QSignalSpy ready(app_.get(), &AppController::vaultFileReady);
    const QString req = app_->requestVaultFile(id, op, token, path);
    if(req.isEmpty() || !ready.wait(10000)) {
      ADD_FAILURE() << "no Markdown file review for " << op.toStdString();
      return {};
    }
    const auto event = ready.takeFirst();
    EXPECT_EQ(event.at(0).toString(), req);
    EXPECT_EQ(event.at(1).toString(), id);
    auto summary = event.at(2).toMap();
    summary.insert("token", req);
    return summary;
  }

  void grantImportedFiles(QStringList& ids) const {
    ASSERT_TRUE(heap::paths::dataDirOverridden());
    ASSERT_EQ(app_->dataDir(), heap::paths::dataDir());
    // Populate only this run's throwaway registry, as if the user had
    // approved each imported path. Never grant a real file or profile.
    const auto root = QFileInfo(path("tree")).canonicalFilePath();
    ASSERT_FALSE(root.isEmpty());
    QSettings grants(app_->dataDir() + "/vault-live.ini", QSettings::IniFormat);
    for(const Note& note : app_->notes()->items()) {
      const auto key = (app_->activeProfileId() + QChar(0) + note.id).toUtf8();
      const auto opaque = QString::fromLatin1(QCryptographicHash::hash(key, QCryptographicHash::Sha256).toHex());
      ASSERT_FALSE(grants.contains(opaque));
      grants.setValue(opaque, QStringList{note.vaultSource, QDir(root).filePath(note.vaultPath)});
      ids.append(note.id);
    }
    grants.sync();
    ASSERT_EQ(grants.status(), QSettings::NoError);
  }

  // Dispatch a real fallback read without delivering its queued result.
  // The caller can now revoke access or switch profiles deterministically.
  void beginVaultBatch(const QStringList& ids) {
    auto* timer = app_->findChild<QTimer*>("vaultWatchFallback");
    auto* queue = app_->findChild<QTimer*>("vaultWatchQueue");
    ASSERT_NE(timer, nullptr);
    ASSERT_NE(queue, nullptr);
    auto* watcher = timer->parent()->findChild<QFileSystemWatcher*>();
    ASSERT_NE(watcher, nullptr);
    for(const auto& id : ids) {
      const auto source = QDir::fromNativeSeparators(app_->vaultFileInfo(id).value("path").toString());
      ASSERT_TRUE(watcher->removePath(source));
      QSaveFile file(source);
      const auto bytes = app_->noteBody(id).toUtf8() + " edited";
      ASSERT_TRUE(file.open(QIODevice::WriteOnly));
      ASSERT_EQ(file.write(bytes), bytes.size());
      ASSERT_TRUE(file.commit());
    }
    ASSERT_TRUE(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
    ASSERT_TRUE(queue->isActive());
    queue->stop();
    ASSERT_TRUE(QMetaObject::invokeMethod(queue, "timeout", Qt::DirectConnection));
  }

  std::unique_ptr<AppController> app_;
};

}  // namespace

// ── KNOW-1: a re-import never silently overwrites an edit made in heap ──

TEST_F(KnowAuditTest, Know1_ReimportKeepsANoteEditedInHeap) {
  writeFile(QStringLiteral("vault/Standup.md"), "from disk");
  app_->importNotesFolder(url(QStringLiteral("vault")));
  ASSERT_EQ(app_->notes()->rowCount(), 1);
  const QString id = app_->notes()->items().at(0).id;

  app_->setNoteBody(id, QStringLiteral("edited in heap"));
  const QVariantMap r = app_->importNotesFolder(url(QStringLiteral("vault")));

  EXPECT_EQ(r.value("kept").toInt(), 1);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("edited in heap"));
  EXPECT_EQ(app_->notes()->rowCount(), 1);
}

TEST_F(KnowAuditTest, Know1_EditedOnBothSidesKeepsBothVersions) {
  writeFile(QStringLiteral("vault/Standup.md"), "v1");
  app_->importNotesFolder(url(QStringLiteral("vault")));
  const QString id = app_->notes()->items().at(0).id;

  app_->setNoteBody(id, QStringLiteral("heap side"));
  writeFile(QStringLiteral("vault/Standup.md"), "disk side");
  const QVariantMap r = app_->importNotesFolder(url(QStringLiteral("vault")));

  EXPECT_EQ(r.value("conflicts").toInt(), 1);
  ASSERT_EQ(app_->notes()->rowCount(), 2);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("heap side"));
  bool sawDisk = false;
  for(const Note& n : app_->notes()->items()) {
    sawDisk = sawDisk || n.body == QStringLiteral("disk side");
  }
  EXPECT_TRUE(sawDisk);
}

// The editor debounces: what is typed but not yet written must count as heap's.
TEST_F(KnowAuditTest, Know1_UnflushedTypingCountsAsAnEdit) {
  writeFile(QStringLiteral("vault/Standup.md"), "v1");
  app_->importNotesFolder(url(QStringLiteral("vault")));
  const QString id = app_->notes()->items().at(0).id;
  app_->setActiveNoteId(id);

  // What NotesView does on aboutToChangeActiveNote: flush the text field.
  QObject::connect(app_.get(), &AppController::aboutToChangeActiveNote, app_.get(), [this]() {
    app_->setNotesState(QStringLiteral("typed a moment ago"));
  });
  writeFile(QStringLiteral("vault/Standup.md"), "v2 on disk");
  app_->importNotesFolder(url(QStringLiteral("vault")));

  EXPECT_EQ(app_->noteBody(id), QStringLiteral("typed a moment ago"));
}

TEST_F(KnowAuditTest, Know1_TheWholeImportIsOneUndoStep) {
  writeFile(QStringLiteral("vault/A.md"), "a");
  writeFile(QStringLiteral("vault/B.md"), "b");
  writeFile(QStringLiteral("vault/sub/C.md"), "c");
  const int before = app_->undoDepth();

  app_->importNotesFolder(url(QStringLiteral("vault")));
  ASSERT_EQ(app_->notes()->rowCount(), 3);
  EXPECT_EQ(app_->undoDepth(), before + 1);
  EXPECT_TRUE(app_->hasPendingUndo());

  app_->undo();
  EXPECT_EQ(app_->notes()->rowCount(), 0);
}

TEST_F(KnowAuditTest, Know1_PreviewChangesNothing) {
  writeFile(QStringLiteral("vault/A.md"), "a");
  const QVariantMap r = app_->previewNotesFolder(url(QStringLiteral("vault")));
  EXPECT_EQ(r.value("imported").toInt(), 1);
  EXPECT_EQ(r.value("files").toInt(), 1);
  EXPECT_EQ(app_->notes()->rowCount(), 0);
}

// ── KNOW-2: heap's own export comes back whole ──

TEST_F(KnowAuditTest, IndependentRootsKeepBothCopiesEvenWithTheSameFrontmatterId) {
  const QUrl a = url(QStringLiteral("alpha"));
  const QUrl b = url(QStringLiteral("beta"));
  writeFile(QStringLiteral("alpha/docs/runbook.md"), "---\nid: standard\n---\nalpha");
  writeFile(QStringLiteral("beta/docs/runbook.md"), "---\nid: standard\n---\nbeta");
  app_->importNotesFolder(a);
  const QVariantMap preview = app_->previewNotesFolder(b);
  ASSERT_EQ(preview.value("previousSources").toStringList().size(), 1);
  EXPECT_EQ(preview.value("imported").toInt(), 1);
  EXPECT_EQ(app_->importNotesFolder(b).value("imported").toInt(), 1);
  ASSERT_EQ(app_->notes()->rowCount(), 2);
  EXPECT_EQ(app_->noteBody(QStringLiteral("standard")), QStringLiteral("alpha"));
  EXPECT_EQ(app_->importNotesFolder(a).value("unchanged").toInt(), 1);
  writeFile(QStringLiteral("beta/docs/runbook.md"), "---\nid: standard\n---\nv2");
  EXPECT_EQ(app_->importNotesFolder(b).value("updated").toInt(), 1);
  EXPECT_EQ(app_->noteBody(QStringLiteral("standard")), QStringLiteral("alpha"));
  EXPECT_EQ(app_->notes()->rowCount(), 2);
  for(const Note& n : app_->notes()->items()) {
    EXPECT_FALSE(n.vaultSource.isEmpty());
    EXPECT_FALSE(n.vaultSource.contains(QLatin1Char('/')));
    if(n.id != QLatin1String("standard")) {
      EXPECT_EQ(n.body, QStringLiteral("v2"));
    }
  }
}

TEST_F(KnowAuditTest, RelocationIsExplicitAndCanBeUndone) {
  writeFile(QStringLiteral("old/docs/runbook.md"), "before");
  writeFile(QStringLiteral("new/docs/runbook.md"), "after");
  const QUrl dst = url(QStringLiteral("new"));
  app_->importNotesFolder(url(QStringLiteral("old")));
  const Note original = app_->notes()->items().constFirst();
  EXPECT_EQ(app_->previewNotesFolder(dst).value("imported").toInt(), 1);
  EXPECT_EQ(app_->previewNotesFolder(dst, original.vaultSource).value("updated").toInt(), 1);
  EXPECT_EQ(app_->importNotesFolder(dst, false, original.vaultSource).value("updated").toInt(), 1);
  EXPECT_EQ(app_->noteBody(original.id), QStringLiteral("after"));
  ASSERT_EQ(app_->notes()->rowCount(), 1);
  app_->undo();
  EXPECT_EQ(app_->noteBody(original.id), QStringLiteral("before"));
  EXPECT_EQ(app_->notes()->items().constFirst().vaultSource, original.vaultSource);
}

TEST_F(KnowAuditTest, ExportIsAnIndependentCopyAndMetadataOnlyChangesRoundTrip) {
  const QUrl src = url(QStringLiteral("work"));
  writeFile(QStringLiteral("work/R.md"), "---\nowner: red\ntags: [cat]\n---\nbody");
  app_->importNotesFolder(src);
  const QString id = app_->notes()->items().constFirst().id;
  app_->setNoteBody(id, QStringLiteral("edit"));
  EXPECT_EQ(app_->previewNotesFolder(src).value("kept").toInt(), 1);
  app_->exportNotesFolder(url(), QStringLiteral("archive"));
  EXPECT_EQ(app_->importNotesFolder(src).value("kept").toInt(), 1);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("edit"));
  app_->setNoteBody(id, QStringLiteral("body"));
  writeFile(QStringLiteral("work/R.md"), "---\nowner: blue\ntags: [cat, main]\n---\nbody");
  EXPECT_EQ(app_->importNotesFolder(src).value("updated").toInt(), 1);
  const QString dir = app_->exportNotesFolder(url(), QStringLiteral("copy")).value("folder").toString();
  const QString text = readFile(QDir(dir).filePath(QStringLiteral("R.md")));
  EXPECT_TRUE(text.contains(QStringLiteral("owner: blue\ntags: [cat, main]")));
  EXPECT_FALSE(text.contains(dir_.path()));
  writeFile(QStringLiteral("work/R.md"), "body");
  EXPECT_EQ(app_->importNotesFolder(src).value("updated").toInt(), 1);
  EXPECT_TRUE(app_->notes()->items().constFirst().frontmatter.isEmpty());
}

TEST_F(KnowAuditTest, ExistingShortIdsKeepTheirTextWhenNewFullLengthIdsAreCreated) {
  Note legacy;
  legacy.id = QStringLiteral("note-01234567");
  legacy.title = QStringLiteral("Legacy");
  legacy.body = QStringLiteral("old work");
  app_->notes()->reset({legacy});
  const auto titled = app_->newNote(QStringLiteral("Design"));
  const auto quick = app_->appendNoteEntryAt(QStringLiteral("Follow-up"), {}, QDateTime::currentDateTime(), true);
  const auto blank = app_->newNote({});
  for(const auto& id : {titled, quick, blank}) {
    EXPECT_TRUE(id.startsWith("note-"));
    EXPECT_FALSE(QUuid(id.mid(5)).isNull());
    EXPECT_GE(app_->notes()->indexOfId(id), 0);
  }
  EXPECT_EQ(app_->notes()->rowCount(), 4);
  EXPECT_EQ(app_->noteBody(legacy.id), legacy.body);
}

TEST_F(KnowAuditTest, Know2_DuplicateTitlesSurviveExportAndReimport) {
  const QString a = app_->newNote(QStringLiteral("Meeting"));
  const QString b = app_->newNote(QStringLiteral("Meeting"));
  const QString c = app_->newNote(QStringLiteral("meeting"));
  app_->setNoteBody(a, QStringLiteral("alpha"));
  app_->setNoteBody(b, QStringLiteral("bravo"));
  app_->setNoteBody(c, QStringLiteral("charlie"));

  const QString out = app_->exportNotesFolder(url(), QStringLiteral("export")).value("folder").toString();
  // Into an empty profile: every file becomes its own note again.
  app_->notes()->reset({});
  app_->setNotesState(QString());
  app_->importNotesFolder(QUrl::fromLocalFile(out));
  ASSERT_EQ(app_->notes()->rowCount(), 3);
  EXPECT_EQ(app_->noteBody(a), QStringLiteral("alpha"));
  EXPECT_EQ(app_->noteBody(b), QStringLiteral("bravo"));
  EXPECT_EQ(app_->noteBody(c), QStringLiteral("charlie"));

  // And into the same profile: nothing doubles, nothing is merged.
  const QVariantMap again = app_->importNotesFolder(QUrl::fromLocalFile(out));
  EXPECT_EQ(app_->notes()->rowCount(), 3);
  EXPECT_EQ(again.value("unchanged").toInt(), 3);
}

// ── KNOW-3: export never overwrites ──

TEST_F(KnowAuditTest, Know3_ExportNeverOverwritesAnExistingFile) {
  writeFile(QStringLiteral("team/Meeting.md"), "the team's own notes");
  app_->newNote(QStringLiteral("Meeting"));

  const QVariantMap r = app_->exportNotesFolder(url(QStringLiteral("team")));

  EXPECT_EQ(readFile(path(QStringLiteral("team/Meeting.md"))), QStringLiteral("the team's own notes"));
  EXPECT_EQ(r.value("written").toInt(), 1);
  const QString folder = r.value("folder").toString();
  EXPECT_TRUE(QFile::exists(QDir(folder).filePath(QStringLiteral("Meeting.md"))));
}

TEST_F(KnowAuditTest, Know3_ATakenExportNameGetsASuffix) {
  writeFile(QStringLiteral("out/keep.md"), "keep");
  app_->newNote(QStringLiteral("One"));

  const QString folder = app_->exportNotesFolder(url(), QStringLiteral("out")).value("folder").toString();

  EXPECT_NE(QDir::fromNativeSeparators(folder), path(QStringLiteral("out")));
  EXPECT_EQ(readFile(path(QStringLiteral("out/keep.md"))), QStringLiteral("keep"));
}

// ── KNOW-9 / KNOW-10: what an import refuses ──

TEST_F(KnowAuditTest, Know9_ImportDoesNotFollowAJunctionOutOfTheVault) {
#ifdef Q_OS_WIN
  writeFile(QStringLiteral("vault/Real.md"), "real");
  writeFile(QStringLiteral("elsewhere/Outside.md"), "outside");
  const int rc = QProcess::execute(QStringLiteral("cmd"),
                                   {QStringLiteral("/c"),
                                    QStringLiteral("mklink"),
                                    QStringLiteral("/J"),
                                    QDir::toNativeSeparators(path(QStringLiteral("vault/link"))),
                                    QDir::toNativeSeparators(path(QStringLiteral("elsewhere")))});
  if(rc != 0) {
    GTEST_SKIP() << "could not create a junction";
  }
  // And one pointing back at the vault itself, the loop the audit hit.
  QProcess::execute(QStringLiteral("cmd"),
                    {QStringLiteral("/c"),
                     QStringLiteral("mklink"),
                     QStringLiteral("/J"),
                     QDir::toNativeSeparators(path(QStringLiteral("vault/loop"))),
                     QDir::toNativeSeparators(path(QStringLiteral("vault")))});

  app_->importNotesFolder(url(QStringLiteral("vault")));

  ASSERT_EQ(app_->notes()->rowCount(), 1);
  EXPECT_EQ(app_->notes()->items().at(0).title, QStringLiteral("Real"));
#else
  GTEST_SKIP() << "junctions are Windows-only";
#endif
}

// KNOW-31 (audit 2026-09-30): a picture reached through a junction inside the
// vault is a file outside it and stays a plain link.
TEST_F(KnowAuditTest, Know31_AnImageBehindAJunctionIsNotTaken) {
#ifdef Q_OS_WIN
  writeFile(QStringLiteral("vault/N.md"), "![sec](linked/secret.png)\n");
  writeFile(QStringLiteral("outside/secret.png"), "PNGDATA");
  const int rc = QProcess::execute(QStringLiteral("cmd"),
                                   {QStringLiteral("/c"),
                                    QStringLiteral("mklink"),
                                    QStringLiteral("/J"),
                                    QDir::toNativeSeparators(path(QStringLiteral("vault/linked"))),
                                    QDir::toNativeSeparators(path(QStringLiteral("outside")))});
  if(rc != 0) {
    GTEST_SKIP() << "could not create a junction";
  }

  // The test profile is shared between runs, so judge what the import added.
  const QStringList before = QDir(app_->attachmentsDir()).entryList(QDir::Files);

  app_->importNotesFolder(url(QStringLiteral("vault")));

  ASSERT_EQ(app_->notes()->rowCount(), 1);
  EXPECT_TRUE(app_->notes()->items().at(0).body.contains(QStringLiteral("](linked/secret.png)")))
      << app_->notes()->items().at(0).body.toStdString();
  EXPECT_EQ(QDir(app_->attachmentsDir()).entryList(QDir::Files), before);
#else
  GTEST_SKIP() << "junctions are Windows-only";
#endif
}

TEST_F(KnowAuditTest, VaultShowsTheSkippedSubtreeAndKeepsTheReadableFiles) {
  const QString below = QStringLiteral("x/").repeated(13);
  writeFile(QStringLiteral("vault/Readable.md"), "yes");
  writeFile(QStringLiteral("vault/") + below + QStringLiteral("Deep.md"), "deep");
  const auto summary = app_->previewNotesFolder(url(QStringLiteral("vault")));
  EXPECT_EQ(summary.value("imported").toInt(), 1);
  EXPECT_TRUE(summary.value("excluded").toStringList().contains(below));
  EXPECT_TRUE(summary.value("warnings").toStringList().contains(below));
  EXPECT_EQ(app_->notes()->rowCount(), 0);
}

TEST_F(KnowAuditTest, Know10_BinaryAndHugeFilesAreSkippedWithAWarning) {
  writeFile(QStringLiteral("vault/Real.md"), "real");
  writeFile(QStringLiteral("vault/blob.md"), QByteArray("PK\x03\x04\0\0\0", 7));
  writeFile(QStringLiteral("vault/huge.md"), QByteArray(5 * 1024 * 1024, 'x'));

  const QVariantMap r = app_->importNotesFolder(url(QStringLiteral("vault")));

  EXPECT_EQ(app_->notes()->rowCount(), 1);
  EXPECT_EQ(r.value("skipped").toInt(), 2);
  EXPECT_EQ(r.value("warnings").toStringList().size(), 2);
}

TEST_F(KnowAuditTest, Know10_ObsidianTagsSurviveARoundTrip) {
  writeFile(QStringLiteral("vault/Plan.md"), "---\ntags: [work, q3]\naliases:\n  - Plan B\n---\nbody");
  app_->importNotesFolder(url(QStringLiteral("vault")));
  const QString out = app_->exportNotesFolder(url(), QStringLiteral("back")).value("folder").toString();
  const QString text = readFile(QDir(out).filePath(QStringLiteral("Plan.md")));
  EXPECT_TRUE(text.contains(QStringLiteral("tags: [work, q3]")));
  EXPECT_TRUE(text.contains(QStringLiteral("  - Plan B")));
}

// ── PLAT-21: a profile export carries what was just typed ──

TEST_F(KnowAuditTest, Plat21_ProfileExportIncludesTheLatestNoteAndPageEdits) {
  const QString id = app_->newNote(QStringLiteral("Fresh"));
  app_->setNoteBody(id, QStringLiteral("written a moment ago"));
  const QString page = app_->newDocPage(QStringLiteral("Runbook"));
  app_->setDocPageBody(page, QStringLiteral("page body"));

  // The editors flush on request; model one that still has keystrokes.
  QObject::connect(app_.get(), &AppController::flushEditorsRequested, app_.get(), [this]() {
    app_->setNotesState(QStringLiteral("typed, not yet saved"));
  });

  const QJsonObject root = QJsonDocument::fromJson(app_->exportActiveProfileJson().toUtf8()).object();
  const QJsonObject prof = root.value("profile").toObject();
  bool sawNote = false;
  for(const auto& v : prof.value("notes").toArray()) {
    sawNote = sawNote || v.toObject().value("body").toString() == QStringLiteral("typed, not yet saved");
  }
  bool sawPage = false;
  for(const auto& v : prof.value("docPages").toArray()) {
    sawPage = sawPage || v.toObject().value("body").toString() == QStringLiteral("page body");
  }
  EXPECT_TRUE(sawNote);
  EXPECT_TRUE(sawPage);
}

// ── KNOW-11 / C: rename keeps links, H1 and undo ──

TEST_F(KnowAuditTest, Know11_RenameRewritesLinksAndHeadingAndIsUndoable) {
  const QString target = app_->newNote(QStringLiteral("Plan"));
  const QString other = app_->newNote(QStringLiteral("Diary"));
  app_->setNoteBody(other, QStringLiteral("see [[Plan]] and [[plan#Risks]]"));

  app_->renameNote(target, QStringLiteral("Roadmap"));

  EXPECT_EQ(app_->noteBody(other), QStringLiteral("see [[Roadmap]] and [[Roadmap#Risks]]"));
  EXPECT_TRUE(app_->noteBody(target).startsWith(QStringLiteral("# Roadmap")));
  app_->undo();
  EXPECT_EQ(app_->noteBody(other), QStringLiteral("see [[Plan]] and [[plan#Risks]]"));
  const int row = app_->notes()->indexOfId(target);
  EXPECT_EQ(app_->notes()->items().at(row).title, QStringLiteral("Plan"));
}

// KNOW-7 (audit 2026-09-30): two "Meeting" notes in different folders; a
// rename of one must not repoint links that resolve to the other.
TEST_F(KnowAuditTest, Know7_RenameLeavesLinksToASameTitledNoteElsewhere) {
  const QString a = app_->newNote(QStringLiteral("Meeting"), QStringLiteral("teamA"));
  const QString b = app_->newNote(QStringLiteral("Meeting"), QStringLiteral("teamB"));
  const QString inB = app_->newNote(QStringLiteral("Notes B"), QStringLiteral("teamB"));
  const QString inA = app_->newNote(QStringLiteral("Notes A"), QStringLiteral("teamA"));
  app_->setNoteBody(inB, QStringLiteral("see [[Meeting]] and [[Meeting#Risks]]"));
  app_->setNoteBody(inA, QStringLiteral("see [[Meeting]]"));

  app_->renameNote(a, QStringLiteral("Meeting A renamed"));

  EXPECT_EQ(app_->noteBody(inB), QStringLiteral("see [[Meeting]] and [[Meeting#Risks]]"));
  EXPECT_EQ(app_->noteBody(inA), QStringLiteral("see [[Meeting A renamed]]"));
  EXPECT_EQ(heap::notes::backlinksTo(b, app_->notes()->items()).size(), 1);
}

// KNOW-6 (audit 2026-09-30): a rename to a title with '#' leaves links that
// still find the note, and a link to "C# basics" is a link to that note.
TEST_F(KnowAuditTest, Know6_HashAndBarTitlesLinkAndSurviveRename) {
  const QString target = app_->newNote(QStringLiteral("Plain target"));
  const QString csharp = app_->newNote(QStringLiteral("C# basics"));
  const QString other = app_->newNote(QStringLiteral("Linker"));
  app_->setNoteBody(other, QStringLiteral("[[Plain target]] and [[C\\# basics]]"));

  EXPECT_EQ(app_->resolveNoteLink(QStringLiteral("C\\# basics")).value("noteId").toString(), csharp);
  EXPECT_EQ(app_->resolveNoteLink(QStringLiteral("C# basics")).value("noteId").toString(), csharp);
  EXPECT_EQ(app_->backlinksToNote(csharp).size(), 1);

  app_->renameNote(target, QStringLiteral("Topic #1"));
  EXPECT_EQ(app_->noteBody(other), QStringLiteral("[[Topic \\#1]] and [[C\\# basics]]"));
  EXPECT_EQ(app_->resolveNoteLink(QStringLiteral("Topic \\#1")).value("noteId").toString(), target);
  EXPECT_EQ(app_->backlinksToNote(target).size(), 1);

  // A missing escaped link creates the note under its real name.
  const QString created = app_->createNoteForLink(QStringLiteral("A\\|B options"));
  const int row = app_->notes()->indexOfId(created);
  ASSERT_GE(row, 0);
  EXPECT_EQ(app_->notes()->items().at(row).title, QStringLiteral("A|B options"));
}

// KNOW-17 (audit 2026-09-30): quick capture while the editor still holds
// unflushed keystrokes keeps them.
TEST_F(KnowAuditTest, Know17_QuickCaptureFlushesTheEditorFirst) {
  const QString id = app_->newNote(QStringLiteral("QN target"));
  // The editor's pending text, written to notesState when asked to flush.
  QObject::connect(app_.get(), &AppController::aboutToChangeActiveNote, app_.get(), [this]() {
    if(!app_->notesState().contains(QStringLiteral("typing"))) {
      app_->setNotesState(QStringLiteral("# QN target\n\ntyping"));
    }
  });

  app_->appendNoteEntry(QStringLiteral("from quick capture"));

  // The typing is kept, and the entry goes on after it: the note was made a
  // moment ago, so the capture lands in it (APP-320).
  const QString body = app_->noteBody(id);
  EXPECT_TRUE(body.contains(QStringLiteral("typing"))) << body.toStdString();
  EXPECT_TRUE(body.contains(QStringLiteral("from quick capture"))) << body.toStdString();
  EXPECT_LT(body.indexOf(QStringLiteral("typing")), body.indexOf(QStringLiteral("from quick capture")));
}

TEST_F(KnowAuditTest, KnowC_TitleFollowsTheH1WhileTheyAgree) {
  const QString id = app_->newNote();
  app_->setNotesState(QStringLiteral("# Release checklist\n\nbody"));
  const int row = app_->notes()->indexOfId(id);
  EXPECT_EQ(app_->notes()->items().at(row).title, QStringLiteral("Release checklist"));
}

// APP-116: dropping one note on another merges them — the dropped note's text
// goes below the target's, its heading becomes a section, links to it follow
// it, and one undo puts both notes back.
TEST_F(KnowAuditTest, App116_MergeAppendsTheSourceBelowTheTarget) {
  const QString target = app_->newNote(QStringLiteral("Plan"));
  const QString source = app_->newNote(QStringLiteral("Ideas"));
  const QString other = app_->newNote(QStringLiteral("Diary"));
  app_->setNoteBody(target, QStringLiteral("# Plan\n\nship it\n\n"));
  app_->setNoteBody(source, QStringLiteral("# Ideas\n\ndark mode"));
  app_->setNoteBody(other, QStringLiteral("see [[Ideas]]"));
  app_->setActiveNoteId(source);

  ASSERT_TRUE(app_->mergeNotes(source, target));

  EXPECT_LT(app_->notes()->indexOfId(source), 0);
  EXPECT_EQ(app_->noteBody(target), QStringLiteral("# Plan\n\nship it\n\n## Ideas\n\ndark mode\n"));
  EXPECT_EQ(app_->noteBody(other), QStringLiteral("see [[Plan]]"));
  EXPECT_EQ(app_->activeNoteId(), target);
  EXPECT_EQ(app_->notesState(), app_->noteBody(target));

  app_->undo();
  ASSERT_GE(app_->notes()->indexOfId(source), 0);
  EXPECT_EQ(app_->noteBody(source), QStringLiteral("# Ideas\n\ndark mode"));
  EXPECT_EQ(app_->noteBody(target), QStringLiteral("# Plan\n\nship it\n\n"));
  EXPECT_EQ(app_->noteBody(other), QStringLiteral("see [[Ideas]]"));
}

TEST_F(KnowAuditTest, App116_ASourceWithoutHeadingGetsItsTitleAsOne) {
  const QString target = app_->newNote(QStringLiteral("Plan"));
  const QString source = app_->newNote(QStringLiteral("Loose"));
  app_->setNoteBody(source, QStringLiteral("just text"));
  ASSERT_TRUE(app_->mergeNotes(source, target));
  EXPECT_TRUE(app_->noteBody(target).endsWith(QStringLiteral("\n\n## Loose\n\njust text\n")));
}

TEST_F(KnowAuditTest, App116_MergeRefusesItselfAndUnknownNotes) {
  const QString a = app_->newNote(QStringLiteral("A"));
  EXPECT_FALSE(app_->mergeNotes(a, a));
  EXPECT_FALSE(app_->mergeNotes(a, QStringLiteral("note-missing")));
  EXPECT_FALSE(app_->mergeNotes(QStringLiteral("note-missing"), a));
  EXPECT_GE(app_->notes()->indexOfId(a), 0);
}

// APP-1: a note started by typing into the editor has no heading; it used
// to stay "Untitled note" for good. It takes its first line instead, follows
// it while typing, and stops once the user names it.
TEST_F(KnowAuditTest, App1_AnUntitledNoteIsNamedAfterItsFirstLine) {
  // Typing with no note open adopts the text into a new, unnamed note.
  app_->setActiveNoteId(QString());
  app_->setNotesState(QStringLiteral("S"));
  const QString id = app_->activeNoteId();
  ASSERT_FALSE(id.isEmpty());
  const auto title = [&] {
    return app_->notes()->items().at(app_->notes()->indexOfId(id)).title;
  };
  EXPECT_EQ(title(), QStringLiteral("S"));
  app_->setNotesState(QStringLiteral("Sprint review\nwhat went well"));
  EXPECT_EQ(title(), QStringLiteral("Sprint review"));
  app_->setNotesState(QStringLiteral("- [ ] Sprint review prep\nwhat went well"));
  EXPECT_EQ(title(), QStringLiteral("Sprint review prep"));

  app_->renameNote(id, QStringLiteral("Retro"));
  app_->setNotesState(QStringLiteral("# Retro\n\nAnother line"));
  app_->setNotesState(QStringLiteral("# Retro\n\nAnother line, edited"));
  EXPECT_EQ(title(), QStringLiteral("Retro"));
}

TEST_F(KnowAuditTest, EditingAHeadingKeepsTaskAndDocsLinksUsableWithoutLockingIdOnlyReferences) {
  const auto brief = app_->newNote("Spec", "API");
  Task issue;
  issue.id = "WORK-12";
  issue.title = "Review";
  issue.status = "todo";
  issue.local.notes = "See [[API/Spec#FAQ|details]]";
  app_->tasks()->reset({issue});
  app_->setNotesState("# New heading");
  EXPECT_EQ(app_->resolveNoteLink("API/Spec", false).value("noteId").toString(), brief);
  EXPECT_EQ(app_->tasksLinkingToNote(brief).size(), 1);
  const auto guide = app_->newNote("Guide");
  const auto page = app_->newDocPage("Team");
  app_->setDocPageBody(page, "See [[Guide]]");
  app_->setNotesState("# Reference");
  EXPECT_EQ(app_->resolveNoteLink("Guide", false).value("noteId").toString(), guide);
  const auto stable = app_->newNote("Stable");
  issue.local.notes = QStringLiteral("[[id:%1|Stable]]").arg(stable);
  app_->tasks()->reset({issue});
  app_->setDocPageBody(page, "`[[Stable]]`");
  app_->setNotesState("# Free to rename");
  EXPECT_EQ(app_->resolveNoteLink("Free to rename", false).value("noteId").toString(), stable);
  EXPECT_EQ(app_->tasksLinkingToNote(stable).size(), 1);
}

// PERA-6: retyping a new note's heading from scratch left the title at the
// last fragment saved before the heading was emptied ("Без н"), because the
// empty "# " in between broke the follow.
TEST_F(KnowAuditTest, Pera6_RetypingTheHeadingRenamesTheNote) {
  const QString id = app_->newNote();
  const auto title = [&] {
    return app_->notes()->items().at(app_->notes()->indexOfId(id)).title;
  };
  app_->setNotesState(QStringLiteral("# Untit\n\n"));
  EXPECT_EQ(title(), QStringLiteral("Untit"));
  app_->setNotesState(QStringLiteral("# \n\n"));
  EXPECT_EQ(title(), QStringLiteral("Untit")) << "an empty heading is not a name";
  app_->setNotesState(QStringLiteral("# S\n\n"));
  app_->setNotesState(QStringLiteral("# Standup 30.09\n\n"));
  EXPECT_EQ(title(), QStringLiteral("Standup 30.09"));
}

// Dogfood 2026-10-20: the first line that is text names the note — not a
// table row, a code fence or a rule — without its Markdown marks.
TEST_F(KnowAuditTest, Dogfood1020_TitleSkipsTablesCodeAndRules) {
  const QString id = app_->newNote();
  const auto title = [&] {
    return app_->notes()->items().at(app_->notes()->indexOfId(id)).title;
  };
  EXPECT_TRUE(app_->notesState().isEmpty()) << "a new note opens empty, the caret on its first line";
  app_->setNotesState(QStringLiteral("| a | b |\n|---|---|\n| 1 | 2 |\n\nAfter the table"));
  EXPECT_EQ(title(), QStringLiteral("After the table"));
  app_->setNotesState(QStringLiteral("```cpp\nint main();\n```\n---\n**Build** notes for `cmake`"));
  EXPECT_EQ(title(), QStringLiteral("Build notes for cmake"));
  app_->setNotesState(QStringLiteral("[ ] call Bob\n"));
  EXPECT_EQ(title(), QStringLiteral("call Bob"));
  // It follows the first line while nobody renamed it…
  app_->setNotesState(QStringLiteral("Retro 20.10\n"));
  EXPECT_EQ(title(), QStringLiteral("Retro 20.10"));
  // …and stops once somebody did.
  ASSERT_TRUE(app_->renameNote(id, QStringLiteral("Sprint 42 retro")));
  app_->setNotesState(QStringLiteral("Retro 20.10, edited\n"));
  EXPECT_EQ(title(), QStringLiteral("Sprint 42 retro"));
}

TEST_F(KnowAuditTest, Dogfood1020_ATableOnlyNoteKeepsThePlaceholder) {
  const QString id = app_->newNote();
  app_->setNotesState(QStringLiteral("| a | b |\n|---|---|\n"));
  const QString t = app_->notes()->items().at(app_->notes()->indexOfId(id)).title;
  EXPECT_TRUE(t == QStringLiteral("Untitled note") || t == QStringLiteral("Без названия")) << t.toStdString();
}

// Dogfood 2026-10-20: with the insert menu open on a new note, its first
// line is "/" (then "/таб"): the list named the note "/".
TEST_F(KnowAuditTest, Dogfood1020_ASlashCommandBeingTypedIsNotTheTitle) {
  const QString id = app_->newNote();
  const auto title = [&] {
    return app_->notes()->items().at(app_->notes()->indexOfId(id)).title;
  };
  const QString placeholder = title();
  app_->setNotesState(QStringLiteral("/"));
  EXPECT_EQ(title(), placeholder);
  app_->setNotesState(QStringLiteral("/таб"));
  EXPECT_EQ(title(), placeholder);
  app_->setNotesState(QStringLiteral("/\nPlan for Monday"));
  EXPECT_EQ(title(), QStringLiteral("Plan for Monday"));
  // A line with more than the command is text, slash and all.
  app_->setNotesState(QStringLiteral("/usr/bin is read-only"));
  EXPECT_EQ(title(), QStringLiteral("/usr/bin is read-only"));
}

TEST_F(KnowAuditTest, App1_TitleIsCutToSixtyCharacters) {
  app_->setActiveNoteId(QString());
  app_->setNotesState(QStringLiteral("a"));
  const QString id = app_->activeNoteId();
  app_->setNotesState(QString(80, QLatin1Char('a')));
  EXPECT_EQ(app_->notes()->items().at(app_->notes()->indexOfId(id)).title.size(), 60);
}

TEST_F(KnowAuditTest, KnowC_PinAndMoveAreUndoable) {
  const QString id = app_->newNote(QStringLiteral("N"));
  app_->setNotePinned(id, true);
  app_->moveNoteToFolder(id, QStringLiteral("work"));
  app_->undo();
  EXPECT_TRUE(app_->notes()->items().at(app_->notes()->indexOfId(id)).folder.isEmpty());
  app_->undo();
  EXPECT_FALSE(app_->notes()->items().at(app_->notes()->indexOfId(id)).pinned);
}

TEST_F(KnowAuditTest, RenameAndMoveUsesFinalPathAndPreservesContextInBothDirections) {
  const QString source = app_->newNote(QStringLiteral("Draft"), QStringLiteral("API"));
  app_->newNote(QStringLiteral("Plan"), QStringLiteral("API"));
  app_->newNote(QStringLiteral("Spec"), QStringLiteral("API"));
  app_->newNote(QStringLiteral("Spec"), QStringLiteral("Web"));
  const QString diary = app_->newNote(QStringLiteral("Diary"), QStringLiteral("API"));
  app_->setNoteBody(diary, QStringLiteral("[[Draft#Why|notes]] [[API/Draft]] [[Plan]]\n\n\x60[[Draft]]\x60"));
  app_->setNoteBody(source, QStringLiteral("# Draft\n\n[[Spec]] [[Draft|self]]"));
  ASSERT_FALSE(app_->renameAndMoveNote(source, QStringLiteral("Plan"), QStringLiteral("/API/")));
  ASSERT_TRUE(app_->renameAndMoveNote(source, QStringLiteral("Plan"), QStringLiteral("/Web/")));
  EXPECT_EQ(app_->noteBody(diary), QStringLiteral("[[Web/Plan#Why|notes]] [[Web/Plan]] [[Plan]]\n\n\x60[[Draft]]\x60"));
  EXPECT_EQ(app_->noteBody(source), QStringLiteral("# Plan\n\n[[API/Spec]] [[Plan|self]]"));
  EXPECT_EQ(app_->notesState(), app_->noteBody(diary));
  app_->undo();
  EXPECT_EQ(app_->noteBody(diary), QStringLiteral("[[Draft#Why|notes]] [[API/Draft]] [[Plan]]\n\n\x60[[Draft]]\x60"));
  EXPECT_EQ(app_->noteBody(source), QStringLiteral("# Draft\n\n[[Spec]] [[Draft|self]]"));
  EXPECT_EQ(app_->notes()->items().at(app_->notes()->indexOfId(source)).folder, QStringLiteral("API"));
}

TEST_F(KnowAuditTest, MovingFolderPreservesDocPageLinksAndUsesStableIdIfRootIsAmbiguous) {
  const QString manual = app_->newNote(QStringLiteral("Guide"), QStringLiteral("Infra"));
  app_->newNote(QStringLiteral("Guide"), QStringLiteral("Product"));
  const QString page = app_->newDocPage(QStringLiteral("Index"));
  app_->setDocPageBody(page, QStringLiteral("[[Infra/Guide#Deploy|start]]"));
  ASSERT_EQ(app_->renameNoteFolder(QStringLiteral("Infra"), QStringLiteral("DevOps")), 1);
  EXPECT_EQ(app_->docPageBody(page), QStringLiteral("[[DevOps/Guide#Deploy|start]]"));
  ASSERT_EQ(app_->removeNoteFolder(QStringLiteral("DevOps")), 1);
  EXPECT_EQ(app_->docPageBody(page), QStringLiteral("[[id:%1#Deploy|start]]").arg(manual));
  app_->undo();
  EXPECT_EQ(app_->docPageBody(page), QStringLiteral("[[DevOps/Guide#Deploy|start]]"));
}

TEST_F(KnowAuditTest, MergedNotePreservesSourceFolderMeaningAndRedirectsIdLinks) {
  const QString source = app_->newNote(QStringLiteral("Draft"), QStringLiteral("API"));
  const QString target = app_->newNote(QStringLiteral("Plan"), QStringLiteral("Web"));
  app_->newNote(QStringLiteral("Guide"), QStringLiteral("API"));
  app_->newNote(QStringLiteral("Guide"), QStringLiteral("Web"));
  const QString diary = app_->newNote(QStringLiteral("Diary"));
  app_->setNoteBody(diary, QStringLiteral("[[id:%1|ideas]]").arg(source));
  app_->setNoteBody(source, QStringLiteral("# Draft\n\n[[Guide]]"));
  ASSERT_TRUE(app_->mergeNotes(source, target));
  EXPECT_TRUE(app_->noteBody(target).endsWith(QStringLiteral("\n\n## Draft\n\n[[API/Guide]]\n")));
  EXPECT_EQ(app_->noteBody(diary), QStringLiteral("[[id:%1|ideas]]").arg(target));
  app_->undo();
  EXPECT_EQ(app_->noteBody(diary), QStringLiteral("[[id:%1|ideas]]").arg(source));
}

TEST_F(KnowAuditTest, KnowC_FoldersCanBeRenamedAndRemovedKeepingNotes) {
  const QString a = app_->newNote(QStringLiteral("A"), QStringLiteral("meetings"));
  const QString b = app_->newNote(QStringLiteral("B"), QStringLiteral("meetings/2026"));
  EXPECT_EQ(app_->renameNoteFolder(QStringLiteral("meetings"), QStringLiteral("team")), 2);
  EXPECT_EQ(app_->noteFolders(), (QStringList{QStringLiteral("team"), QStringLiteral("team/2026")}));
  EXPECT_EQ(app_->removeNoteFolder(QStringLiteral("team/2026")), 1);
  EXPECT_EQ(app_->notes()->items().at(app_->notes()->indexOfId(b)).folder, QStringLiteral("team"));
  EXPECT_EQ(app_->notes()->rowCount(), 2);
  EXPECT_EQ(app_->notes()->items().at(app_->notes()->indexOfId(a)).folder, QStringLiteral("team"));
}

// ── KNOW-6 / TASKS-16: search reaches every note and every doc page ──

TEST_F(KnowAuditTest, Know6_PaletteFindsWordsInNotesThatAreNotOpenAndInDocPages) {
  const QString hidden = app_->newNote(QStringLiteral("Hidden"));
  app_->setNoteBody(hidden, QStringLiteral("# Hidden\n\n## Deploy\n\nthe zebracorn rollout"));
  app_->newNote(QStringLiteral("Open one"));  // now the open note
  const QString page = app_->newDocPage(QStringLiteral("Runbook"));
  app_->setDocPageBody(page, QStringLiteral("# Runbook\n\nrestart the quokkafleet"));

  const QVariantList notes = app_->searchFullText(QStringLiteral("zebracorn"));
  ASSERT_EQ(notes.size(), 1);
  EXPECT_EQ(notes.at(0).toMap().value("kind").toString(), QStringLiteral("note"));
  EXPECT_EQ(notes.at(0).toMap().value("noteId").toString(), hidden);
  EXPECT_EQ(notes.at(0).toMap().value("label").toString(), QStringLiteral("Hidden › Deploy"));

  const QVariantList pages = app_->searchFullText(QStringLiteral("quokkafleet"));
  ASSERT_EQ(pages.size(), 1);
  EXPECT_EQ(pages.at(0).toMap().value("kind").toString(), QStringLiteral("docPage"));
  EXPECT_EQ(pages.at(0).toMap().value("pageId").toString(), page);

  // And the palette's own list carries both, in the row shape it knows.
  bool sawNote = false;
  bool sawPage = false;
  for(const QVariant& v : app_->commandPaletteEntries()) {
    const QVariantMap m = v.toMap();
    sawNote = sawNote || (m.value("noteId").toString() == hidden && m.value("body").toString().contains(QStringLiteral("zebracorn")));
    sawPage = sawPage || (m.value("pageId").toString() == page && m.value("body").toString().contains(QStringLiteral("quokkafleet")));
  }
  EXPECT_TRUE(sawNote);
  EXPECT_TRUE(sawPage);
}

TEST_F(KnowAuditTest, Know19_TheNoteFilterMatchesTheWholeBody) {
  const QString a = app_->newNote(QStringLiteral("A"));
  app_->setNoteBody(a, QStringLiteral("# A\n\nline one\n\n") + QString(500, QLatin1Char('x')) + QStringLiteral("\n\nneedle deep inside"));
  app_->newNote(QStringLiteral("B"));
  EXPECT_EQ(app_->notesMatching(QStringLiteral("deep needle")), QStringList{a});
}

TEST_F(KnowAuditTest, Know12_MentionsResolveToPeopleInAnyScript) {
  app_->people()->reset({});
  Person p;
  p.id = QStringLiteral("p-oleg");
  p.name = QStringLiteral("Олег Т.");
  app_->people()->upsert(p);
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@Олег_Т.")), QStringLiteral("p-oleg"));
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("олег")), QStringLiteral("p-oleg"));
}

// A login derived from the name ("@r.losev") names the one person it fits;
// an exact id always wins, and a login two people share names neither.
TEST_F(KnowAuditTest, MentionByLoginDerivedFromTheName) {
  app_->people()->reset({});
  Person roman;
  roman.id = QStringLiteral("p-roman");
  roman.name = QStringLiteral("Роман Лосев");
  app_->people()->upsert(roman);
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@r.losev")), QStringLiteral("p-roman"));
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@roman.losev")), QStringLiteral("p-roman"));
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@r.lo")), QString());  // a prefix names no one

  Person ruslan;
  ruslan.id = QStringLiteral("p-ruslan");
  ruslan.name = QStringLiteral("Руслан Лосев");
  app_->people()->upsert(ruslan);
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@r.losev")), QString());
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@roman.losev")), QStringLiteral("p-roman"));

  Person holder;
  holder.id = QStringLiteral("r.losev");
  holder.name = QStringLiteral("Someone Else");
  app_->people()->upsert(holder);
  EXPECT_EQ(app_->personIdForHandle(QStringLiteral("@r.losev")), QStringLiteral("r.losev"));

  // matchPeople: both Losevs for the shared login, the id holder first.
  const QVariantList hits = app_->matchPeople(QStringLiteral("r.losev"), 8);
  ASSERT_EQ(hits.size(), 3);
  EXPECT_EQ(hits.first().toMap().value("id").toString(), QStringLiteral("r.losev"));
  const QVariantList romanOnly = app_->matchPeople(QStringLiteral("roman losev"), 8);
  ASSERT_EQ(romanOnly.size(), 1);
  EXPECT_EQ(romanOnly.first().toMap().value("name").toString(), QStringLiteral("Роман Лосев"));
}

// ── KNOW-20: copy as Markdown takes every note and every doc page ──

TEST_F(KnowAuditTest, Know20_CopyAsMarkdownHasAllNotesAndPages) {
  const QString a = app_->newNote(QStringLiteral("Alpha"));
  app_->setNoteBody(a, QStringLiteral("# Alpha\n\nalpha body"));
  const QString b = app_->newNote(QStringLiteral("Bravo"));
  app_->setNoteBody(b, QStringLiteral("bravo body"));
  const QString parent = app_->newDocPage(QStringLiteral("Runbook"));
  app_->setDocPageBody(parent, QStringLiteral("page body"));
  app_->newDocPage(QStringLiteral("Child"), parent);

  app_->copyActiveProfileMarkdownToClipboard();
  const QString md = QGuiApplication::clipboard()->text();

  EXPECT_TRUE(md.contains(QStringLiteral("### Alpha\n\nalpha body"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("bravo body")));
  EXPECT_TRUE(md.contains(QStringLiteral("## Docs")));
  EXPECT_TRUE(md.contains(QStringLiteral("### Runbook")));
  EXPECT_TRUE(md.contains(QStringLiteral("### › Child")));
}

// ── KNOW-16: deleting a page tree says so and can be undone ──

TEST_F(KnowAuditTest, Know16_DeletingAPageTreeOffersUndo) {
  const QString parent = app_->newDocPage(QStringLiteral("Parent"));
  app_->newDocPage(QStringLiteral("Kid"), parent);
  QSignalSpy toast(app_.get(), &AppController::undoableToast);

  app_->deleteDocPage(parent);

  ASSERT_EQ(toast.count(), 1);
  EXPECT_TRUE(toast.at(0).at(0).toString().contains(QStringLiteral("Parent")));
  EXPECT_EQ(app_->docPages()->rowCount(), 0);
  app_->undo();
  EXPECT_EQ(app_->docPages()->rowCount(), 2);
}

TEST_F(KnowAuditTest, KnowC_ExcerptsReadAsPlainText) {
  const QString id = app_->newNote(QStringLiteral("Plain"));
  app_->setNoteBody(id, QStringLiteral("# Plain\n\n- [ ] **Ship** the [build](http://x) and [[Other|the other]]"));
  const QModelIndex idx = app_->notes()->index(app_->notes()->indexOfId(id), 0);
  EXPECT_EQ(app_->notes()->data(idx, NoteModel::ExcerptRole).toString(), QStringLiteral("Ship the build and the other"));
}

TEST_F(KnowAuditTest, LongRecentNoteKeepsItsFirstMeaningfulLineAndFullSearch) {
  const auto id = app_->newNote(QStringLiteral("Diagnostics"));
  const auto body = QStringLiteral("---\r\nservice: api\r\n---\r\n# Diagnostics\r\n\r\n```log\n") +
                    QStringLiteral("INFO response includes ``` in the middle\n").repeated(500) +
                    QStringLiteral("  ```\n\n> ### **Retry** the request\n\n") + QString(24000, QLatin1Char('a')) +
                    QStringLiteral(" persistentneedle");
  app_->setNoteBody(id, body);
  const QModelIndex idx = app_->notes()->index(app_->notes()->indexOfId(id), 0);
  EXPECT_EQ(app_->notes()->data(idx, NoteModel::ExcerptRole).toString(), QStringLiteral("Retry the request"));
  EXPECT_EQ(app_->noteBody(id), body);
  EXPECT_TRUE(app_->notesMatching(QStringLiteral("persistentneedle")).contains(id));
}

TEST_F(KnowAuditTest, ExcerptsDoNotSplitEmojiOrCombiningMarks) {
  NoteModel model;
  Note note;
  const auto prefix = QString(119, QLatin1Char('a'));
  for(const auto& character : {QStringLiteral("\U0001F603"), QStringLiteral("e\u0301"), QStringLiteral("\U0001F469\u200D\U0001F4BB")}) {
    note.body = QString(12000, QLatin1Char('#')) + prefix + character + QString(30000, QLatin1Char('b'));
    model.reset({note});
    EXPECT_EQ(model.data(model.index(0, 0), NoteModel::ExcerptRole).toString(), prefix);
  }
  note.body = prefix + QStringLiteral("X\U0001F603");
  model.reset({note});
  EXPECT_EQ(model.data(model.index(0, 0), NoteModel::ExcerptRole).toString(), prefix + QLatin1Char('X'));
}

// ── 2026-09-30 audit, KNOW-1: undoing a rename, pin or move keeps the typing ──
//
// Typing into a note is not an undo step, and the entry for a rename used to
// put the whole note back: everything typed after the rename went with it,
// and redo did not bring it back either.

TEST_F(KnowAuditTest, Audit0930Know1_UndoRenameKeepsTextTypedSince) {
  app_->clearPendingUndo();
  const QString id = app_->newNote(QStringLiteral("Draft"));
  const QString other = app_->newNote(QStringLiteral("Other"));
  app_->setActiveNoteId(id);
  app_->renameNote(id, QStringLiteral("Final"));
  app_->setNotesState(QStringLiteral("# Final\n\nimportant"));
  app_->setActiveNoteId(other);
  app_->setActiveNoteId(id);

  app_->undo();
  const Note* n = byTitle(QStringLiteral("Draft"));
  ASSERT_NE(n, nullptr);
  EXPECT_EQ(n->body, QStringLiteral("# Draft\n\nimportant")) << "only the rename is taken back";
  EXPECT_EQ(app_->notesState(), n->body);

  app_->redo();
  n = byTitle(QStringLiteral("Final"));
  ASSERT_NE(n, nullptr);
  EXPECT_EQ(n->body, QStringLiteral("# Final\n\nimportant")) << "and redo keeps it too";
  EXPECT_EQ(app_->notesState(), n->body);
}

TEST_F(KnowAuditTest, Audit0930Know1_UndoPinAndMoveKeepTextTypedSince) {
  app_->clearPendingUndo();
  const QString id = app_->newNote(QStringLiteral("Pinme"));
  app_->setNotePinned(id, true);
  app_->setNotesState(QStringLiteral("# Pinme\n\nafter the pin"));
  app_->moveNoteToFolder(id, QStringLiteral("work"));
  app_->setNotesState(QStringLiteral("# Pinme\n\nafter the pin\nafter the move"));
  const auto note = [&]() {
    return app_->notes()->items().at(app_->notes()->indexOfId(id));
  };

  app_->undo();
  EXPECT_TRUE(note().folder.isEmpty());
  EXPECT_EQ(note().body, QStringLiteral("# Pinme\n\nafter the pin\nafter the move"));
  app_->undo();
  EXPECT_FALSE(note().pinned);
  EXPECT_EQ(note().body, QStringLiteral("# Pinme\n\nafter the pin\nafter the move"));
  app_->redo();
  app_->redo();
  EXPECT_TRUE(note().pinned);
  EXPECT_EQ(note().folder, QStringLiteral("work"));
  EXPECT_EQ(note().body, QStringLiteral("# Pinme\n\nafter the pin\nafter the move"));
}

// The toast's Undo, out of order: typing since is no longer a reason to refuse,
// and is not lost either.
TEST_F(KnowAuditTest, Audit0930Know1_ToastUndoOfARenameKeepsTheTyping) {
  app_->clearPendingUndo();
  const QString id = app_->newNote(QStringLiteral("Draft"));
  const QString other = app_->newNote(QStringLiteral("Other"));
  app_->setActiveNoteId(id);
  app_->renameNote(id, QStringLiteral("Final"));
  const double serial = app_->undoSerialForToast();
  app_->setNotePinned(other, true);
  app_->setNotesState(QStringLiteral("# Final\n\nimportant"));

  EXPECT_TRUE(app_->undoEntry(serial));
  const Note* n = byTitle(QStringLiteral("Draft"));
  ASSERT_NE(n, nullptr);
  EXPECT_EQ(n->body, QStringLiteral("# Draft\n\nimportant"));
  EXPECT_TRUE(app_->notes()->items().at(app_->notes()->indexOfId(other)).pinned) << "the later entry stays";
}

// Keystrokes still in the editor's debounce belong to the note before the undo
// reloads it.
TEST_F(KnowAuditTest, Audit0930Know1_UndoFlushesTheEditorFirst) {
  app_->clearPendingUndo();
  const QString id = app_->newNote(QStringLiteral("Draft"));
  app_->renameNote(id, QStringLiteral("Final"));
  const auto conn = QObject::connect(app_.get(), &AppController::aboutToChangeActiveNote, app_.get(), [this]() {
    app_->setNotesState(QStringLiteral("# Final\n\nstill in the editor"));
  });
  app_->undo();
  QObject::disconnect(conn);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("# Draft\n\nstill in the editor"));
}

// Delete, undo, type, redo, undo: the note comes back with what was typed into
// it while it was restored, not as it was when first deleted.
TEST_F(KnowAuditTest, Audit0930Know1_RedoneDeleteBringsBackTheLatestText) {
  app_->clearPendingUndo();
  const QString id = app_->newNote(QStringLiteral("Gone"));
  app_->deleteNote(id);
  app_->undo();
  app_->setNoteBody(id, QStringLiteral("# Gone\n\ntyped while restored"));
  app_->redo();
  EXPECT_LT(app_->notes()->indexOfId(id), 0);
  app_->undo();
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("# Gone\n\ntyped while restored"));
}

// ── 2026-09-30 audit, KNOW-2: undoing a Docs deletion keeps later edits ──

namespace {

QJsonObject docEntry(const QString& id, const QString& title) {
  return QJsonObject{{QStringLiteral("id"), id}, {QStringLiteral("title"), title}};
}

QString docsBlob(const QJsonArray& items, const QJsonArray& snippets) {
  const QJsonObject section{{QStringLiteral("id"), QStringLiteral("web-standards")},
                            {QStringLiteral("title"), QStringLiteral("Web")},
                            {QStringLiteral("items"), items}};
  const QJsonObject root{{QStringLiteral("sections"), QJsonArray{section}},
                         {QStringLiteral("snippets"), snippets},
                         {QStringLiteral("contacts"), QJsonArray{}}};
  return QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact));
}

QJsonArray docItems(const QString& blob) {
  return QJsonDocument::fromJson(blob.toUtf8()).object().value("sections").toArray().at(0).toObject().value("items").toArray();
}

QJsonArray docSnippets(const QString& blob) {
  return QJsonDocument::fromJson(blob.toUtf8()).object().value("snippets").toArray();
}

}  // namespace

TEST_F(KnowAuditTest, Audit0930Know2_UndoDeleteKeepsAnotherEntrysLaterEdit) {
  app_->clearPendingUndo();
  const QJsonObject http = docEntry(QStringLiteral("e1"), QStringLiteral("HTTP Semantics"));
  const QJsonObject json = docEntry(QStringLiteral("e2"), QStringLiteral("The JSON Data Interchange Format"));
  const QJsonObject edited = docEntry(QStringLiteral("e2"), QStringLiteral("EDITED AFTER DELETE"));
  app_->setDocsState(docsBlob({http, json}, {}));
  app_->setDocsStateUndoable(docsBlob({json}, {}), QStringLiteral("Restored"));
  app_->setDocsState(docsBlob({edited}, {}));  // saveDoc: not an undo step

  app_->undo();
  EXPECT_EQ(docItems(app_->docsState()), (QJsonArray{http, edited})) << app_->docsState().toStdString();
  app_->redo();
  EXPECT_EQ(docItems(app_->docsState()), (QJsonArray{edited})) << app_->docsState().toStdString();
  app_->undo();
  EXPECT_EQ(docItems(app_->docsState()), (QJsonArray{http, edited}));
}

TEST_F(KnowAuditTest, Audit0930Know2_UndoSnippetDeleteKeepsTheOthersEdits) {
  app_->clearPendingUndo();
  const QJsonObject a{{QStringLiteral("title"), QStringLiteral("a")}};
  const QJsonObject b{{QStringLiteral("title"), QStringLiteral("b")}};
  const QJsonObject c{{QStringLiteral("title"), QStringLiteral("c")}};
  const QJsonObject c2{{QStringLiteral("title"), QStringLiteral("c, edited")}};
  const QJsonObject item = docEntry(QStringLiteral("e1"), QStringLiteral("x"));
  const QJsonObject item2 = docEntry(QStringLiteral("e1"), QStringLiteral("x, edited"));
  app_->setDocsState(docsBlob({item}, {a, b, c}));
  app_->setDocsStateUndoable(docsBlob({item}, {a, c}), QStringLiteral("Restored"));
  app_->setDocsState(docsBlob({item2}, {a, c2}));

  app_->undo();
  EXPECT_EQ(docSnippets(app_->docsState()), (QJsonArray{a, b, c2}));
  EXPECT_EQ(docItems(app_->docsState()), (QJsonArray{item2}));
}

// The toast's Undo, out of order, used to refuse because the blob had changed
// at all; an edit to another entry is no reason to.
TEST_F(KnowAuditTest, Audit0930Know2_ToastUndoAfterAnotherEditPutsTheEntryBack) {
  app_->clearPendingUndo();
  const QJsonObject http = docEntry(QStringLiteral("e1"), QStringLiteral("HTTP"));
  const QJsonObject json = docEntry(QStringLiteral("e2"), QStringLiteral("JSON"));
  const QJsonObject edited = docEntry(QStringLiteral("e2"), QStringLiteral("JSON, edited"));
  app_->setDocsState(docsBlob({http, json}, {}));
  app_->setDocsStateUndoable(docsBlob({json}, {}), QStringLiteral("Restored"));
  const double serial = app_->undoSerialForToast();
  const QString n = app_->newNote(QStringLiteral("Unrelated"));
  app_->setNotePinned(n, true);
  app_->setDocsState(docsBlob({edited}, {}));

  EXPECT_TRUE(app_->undoEntry(serial));
  EXPECT_EQ(docItems(app_->docsState()), (QJsonArray{http, edited}));
}

// ── C: code highlighting in the preview ──

namespace {

// The format the highlighter left at `pos` in the first block.
QTextCharFormat formatAt(QTextDocument& doc, int pos) {
  const QTextBlock block = doc.firstBlock();
  for(const QTextLayout::FormatRange& r : block.layout()->formats()) {
    if(pos >= r.start && pos < r.start + r.length) {
      return r.format;
    }
  }
  return {};
}

}  // namespace

TEST(KnowCodeHighlight, AHashInsideABashStringIsNotAComment) {
  QTextDocument doc;
  CodeHighlighter h;
  h.setLanguage(QStringLiteral("Bash"));  // any case
  h.setDocument(&doc);
  doc.setPlainText(QStringLiteral("echo \"#1 not a comment\" # a comment"));
  h.rehighlight();
  EXPECT_FALSE(formatAt(doc, 7).fontItalic()) << "inside the string";
  EXPECT_TRUE(formatAt(doc, 27).fontItalic()) << "the real comment";
}

TEST(KnowCodeHighlight, LiteralAndCommentSpansKeepEarlierRuleOrderingAndOffsets) {
  // Golden spans from the original left-to-right scanner. An earlier opener masks
  // the other rules, and a comment after a string keeps its original lookbehind.
  using Kind = CodeHighlighter::Kind;
  const auto check = [](const QString& language, const QString& text, const QStringList& expected) {
    SCOPED_TRACE(language.toStdString());
    QStringList actual;
    qsizetype last = 0;
    for(const auto& span : CodeHighlighter::spans(text, language)) {
      if(span.kind != Kind::String && span.kind != Kind::Comment) {
        continue;
      }
      EXPECT_GE(span.start, last);
      last = span.start + span.length;
      const auto part = text.mid(span.start, span.length);
      actual.append((span.kind == Kind::String ? QStringLiteral("S:") : QStringLiteral("C:")) + part);
    }
    EXPECT_EQ(actual, expected);
  };
  check("sh", R"x(echo a#not "#data" # comment 'x')x", {R"x(S:"#data")x", "C:# comment 'x'"});
  check("sh", R"x("a"#not 'b' # end)x", {R"x(S:"a")x", "S:'b'", "C:# end"});
  check("cpp", "/* \"a\"\n// b */ \"// ok\" // 'c'", {"C:/* \"a\"\n// b */", "S:\"// ok\"", "C:// 'c'"});
  check("python", "'''#x\ny''' 'z' # \"w\"", {"S:'''#x\ny'''", "S:'z'", "C:# \"w\""});
  check("sql", "'It''s -- OK' -- tail", {"S:'It''s -- OK'", "C:-- tail"});
  check("js", R"x("a\"//b" 'c' /* x */ // tail)x", {R"x(S:"a\"//b")x", "S:'c'", "C:/* x */", "C:// tail"});
  check("json", R"x({"path":"/* text */"})x", {R"x(S:"path")x", R"x(S:"/* text */")x"});
  check("unknown", "'abc' // xyz", {});
}

TEST(KnowCodeHighlight, MinifiedCodeKeepsEveryTokenIncludingTheFinalComment) {
  constexpr int count = 10000;
  const auto code = QStringLiteral("'ab',").repeated(count) + QStringLiteral("// done");
  const auto spans = CodeHighlighter::spans(code, QStringLiteral("js"));
  ASSERT_EQ(spans.size(), count + 1);
  for(int n = 0; n < count; ++n) {
    EXPECT_EQ(spans.at(n).start, n * 5);
    EXPECT_EQ(spans.at(n).length, 4);
    EXPECT_EQ(spans.at(n).kind, CodeHighlighter::Kind::String);
  }
  EXPECT_EQ(spans.last().start, count * 5);
  EXPECT_EQ(spans.last().kind, CodeHighlighter::Kind::Comment);
  for(int row = 0; row < 2000; ++row) {
    const auto data = CodeHighlighter::spans(QStringLiteral("'ab' // x"), QStringLiteral("js"));
    ASSERT_EQ(data.size(), 2);
    EXPECT_EQ(data.front().kind, CodeHighlighter::Kind::String);
    EXPECT_EQ(data.back().start, 5);
    EXPECT_EQ(data.back().kind, CodeHighlighter::Kind::Comment);
  }
}

TEST(KnowCodeHighlight, PanDenseUnwrappedCodeKeepsTheWholeTextAndTheCorrectTokens) {
  QTextDocument doc;
  CodeHighlighter highlighter;
  highlighter.setLanguage(QStringLiteral("js"));
  highlighter.setUnwrappedViewport(QRectF(0, 0, 500, 1));
  highlighter.setDocument(&doc);
  const auto text = QStringLiteral("'ab',").repeated(2000) + QStringLiteral("// final");
  doc.setPlainText(text);
  highlighter.rehighlight();
  EXPECT_LT(doc.firstBlock().layout()->formats().size(), 256);
  EXPECT_FALSE(formatAt(doc, text.size() - 1).fontItalic());
  QTextLayout layout(text, doc.defaultFont());
  layout.beginLayout();
  auto line = layout.createLine();
  ASSERT_TRUE(line.isValid());
  line.setNumColumns(static_cast<int>(text.size()));
  layout.endLayout();
  const auto end = line.cursorToX(static_cast<int>(text.size()));
  highlighter.setUnwrappedViewport(QRectF(end - 500, 0, 500, 1));
  QCoreApplication::processEvents();
  EXPECT_TRUE(formatAt(doc, text.size() - 1).fontItalic());
  EXPECT_LT(doc.firstBlock().layout()->formats().size(), 256);
  EXPECT_EQ(doc.toPlainText(), text);
  highlighter.setUnwrappedViewport({});
  QCoreApplication::processEvents();
  EXPECT_GE(doc.firstBlock().layout()->formats().size(), 2000);
}

TEST(KnowCodeHighlight, LanguageNamesAreCaseInsensitiveWithAliases) {
  EXPECT_EQ(CodeHighlighter::canonicalLanguage(QStringLiteral("C++")), QStringLiteral("cpp"));
  EXPECT_EQ(CodeHighlighter::canonicalLanguage(QStringLiteral("YML")), QStringLiteral("yaml"));
  EXPECT_EQ(CodeHighlighter::canonicalLanguage(QStringLiteral("Golang")), QStringLiteral("go"));
  EXPECT_EQ(CodeHighlighter::canonicalLanguage(QStringLiteral("zsh")), QStringLiteral("sh"));
  // And the languages beyond the original five get colour at all.
  for(const char* lang : {"go", "rust", "java", "sql", "json", "css", "xml", "powershell", "lua"}) {
    QTextDocument doc;
    CodeHighlighter h;
    h.setLanguage(QString::fromLatin1(lang));
    h.setDocument(&doc);
    doc.setPlainText(QStringLiteral("select \"s\" + 1 // x -- y # z <a b=\"c\"> +add"));
    h.rehighlight();
    EXPECT_FALSE(doc.firstBlock().layout()->formats().isEmpty()) << lang;
  }
}

// ── R2-070: open checklist items of new notes become tasks, on request ──

TEST(ChecklistItems, OpenItemsOnlyOutsideFences) {
  const auto items =
      heap::notes::extractActionItems(QStringLiteral("# T\n- [ ] one\n- [x] done\n  * [ ]  two \n- [ ] \n```\n- [ ] code\n```\n"));
  ASSERT_EQ(items.size(), 2);
  EXPECT_EQ(items[0].text, QStringLiteral("one"));
  EXPECT_EQ(items[1].text, QStringLiteral("two"));
}

TEST_F(KnowAuditTest, ClosingMarkdownReviewReportsCompletedWritesAndNeverLosesANewerEdit) {
  const QString md = QStringLiteral("tree/incident.md");
  writeFile(md, "initial\n");
  app_->importNotesFolder(url(QStringLiteral("tree")));
  const QString id = app_->activeNoteId();
  ASSERT_FALSE(id.isEmpty());
  QSignalSpy ready(app_.get(), &AppController::vaultFileReady);
  QSignalSpy feedback(app_.get(), &AppController::toast);
  for(const bool edited : {false, true}) {
    const QString approved = edited ? QStringLiteral("second version\n") : QStringLiteral("first version\n");
    app_->setNotesState(approved);
    const auto info = review(id);
    ASSERT_EQ(info.value("state").toString(), QStringLiteral("local"));
    ready.clear();
    feedback.clear();
    const auto req = app_->requestVaultFile(id, QStringLiteral("push"), info.value("token").toString());
    ASSERT_FALSE(req.isEmpty());
    app_->releaseVaultReview(req);
    if(edited) {
      app_->setNotesState(QStringLiteral("typed after approval\n"));
    }
    ASSERT_TRUE(ready.wait(10000));
    const auto message = ready.takeFirst();
    EXPECT_EQ(message.at(0).toString(), req);
    EXPECT_EQ(message.at(2).toMap().value("state").toString(), edited ? QStringLiteral("savedEarlier") : QStringLiteral("saved"));
    EXPECT_EQ(readFile(path(md)), approved);
    EXPECT_EQ(app_->notesState(), edited ? QStringLiteral("typed after approval\n") : approved);
    ASSERT_FALSE(feedback.isEmpty());
    EXPECT_TRUE(
        feedback.last().first().toString().contains(app_->tr_(edited ? "notes.file.savedEarlier" : "notes.file.savedInBackground")));
  }
}

TEST_F(KnowAuditTest, LiveMarkdownWritesOnlyReviewedEditsAndKeepsOriginalYamlLinksAndNewlines) {
  const QString md = QStringLiteral("tree/docs/run.md");
  const QByteArray initial = "\xef\xbb\xbf---\r\naliases:\r\n  - incident\r\n---\r\n\r\n[log](<trace log.txt>)\r\n";
  writeFile(md, initial);
  writeFile(QStringLiteral("tree/docs/trace log.txt"), "test sample");
  app_->importNotesFolder(url(QStringLiteral("tree")));
  const QString id = app_->activeNoteId();
  ASSERT_FALSE(id.isEmpty());
  ASSERT_TRUE(app_->notesState().contains(QStringLiteral("attachments/")));
  EXPECT_FALSE(app_->vaultFileInfo(id).value("watching").toBool());
  app_->setNotesState(app_->notesState() + QStringLiteral("updated\n"));
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("push"), {}).isEmpty());
  const auto info = review(id);
  ASSERT_EQ(info.value("state").toString(), QStringLiteral("local"));
  const auto result = review(id, QStringLiteral("push"), info.value("token").toString());
  ASSERT_EQ(result.value("state").toString(), QStringLiteral("saved"));
  QFile old(result.value("backup").toString());
  ASSERT_TRUE(old.open(QIODevice::ReadOnly));
  EXPECT_EQ(old.readAll(), initial);
  QFile changed(path(md));
  ASSERT_TRUE(changed.open(QIODevice::ReadOnly));
  EXPECT_EQ(changed.readAll(), initial + "updated\r\n");
  EXPECT_EQ(review(id).value("state").toString(), QStringLiteral("same"));
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("push"), info.value("token").toString()).isEmpty());
}

TEST(VaultReviewTest, EveryPageIsBoundedAndBothSidesReassembleIncludingLongUnicodeLines) {
  const QString longLine = QStringLiteral("команда 🧪").repeated(35000);
  const QString start = QStringLiteral("start\n");
  const QString context = QStringLiteral("middle\n").repeated(350);
  const QString disk = start + QStringLiteral("disk\n") + context + longLine + QStringLiteral("\nend\n");
  const QString local = start + QStringLiteral("local\n") + context + longLine + QStringLiteral("\nadded\nend\n");
  heap::notes::VaultReview compare;
  compare.build(disk, local);
  const auto first = compare.page();
  ASSERT_EQ(first.value("changes").toInt(), 2);
  EXPECT_EQ(first.value("before").toString(), QStringLiteral("disk\n"));
  EXPECT_EQ(first.value("after").toString(), QStringLiteral("local\n"));
  EXPECT_EQ(first.value("beforeLine").toInt(), 2);
  EXPECT_EQ(first.value("prevChange").toInt(), 0);
  EXPECT_EQ(first.value("trailing").toString(), QStringLiteral("middle\n"));
  const auto second = compare.page(first.value("nextChange").toInt());
  EXPECT_EQ(second.value("change").toInt(), 2);
  EXPECT_EQ(second.value("prevChange").toInt(), first.value("page").toInt());
  EXPECT_EQ(second.value("nextChange").toInt(), 0);
  EXPECT_TRUE(second.value("before").toString().isEmpty());
  EXPECT_EQ(second.value("after").toString(), QStringLiteral("added\n"));
  const int count = first.value("pages").toInt();
  ASSERT_GT(count, 20);
  QString a;
  QString b;
  for(int n = 1; n <= count; ++n) {
    const auto page = compare.page(n);
    for(const auto& key : {QStringLiteral("before"), QStringLiteral("after")}) {
      const auto text = page.value(key).toString();
      EXPECT_LE(text.size(), 4096);
      EXPECT_EQ(QString::fromUtf8(text.toUtf8()), text);
      (key == QLatin1String("before") ? a : b) += text;
    }
  }
  EXPECT_EQ(a, disk);
  EXPECT_EQ(b, local);
  EXPECT_TRUE(compare.page(count + 1).isEmpty());
  EXPECT_TRUE(compare.page(-1).isEmpty());
}

TEST_F(KnowAuditTest, LiveMarkdownRejectsStaleConsentAndKeepsBothChangesAsOneUndoStep) {
  const QString md = QStringLiteral("tree/guide.md");
  writeFile(md, "base");
  app_->importNotesFolder(url(QStringLiteral("tree")));
  const auto id = app_->activeNoteId();
  app_->setNotesState(QStringLiteral("local"));
  const auto dismissed = review(id).value("token").toString();
  app_->releaseVaultReview(dismissed);
  EXPECT_TRUE(app_->vaultReviewPage(dismissed, 1).isEmpty());
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("push"), dismissed).isEmpty());
  auto info = review(id);
  ASSERT_EQ(info.value("state").toString(), QStringLiteral("local"));
  writeFile(md, "upstream");
  EXPECT_EQ(review(id, QStringLiteral("push"), info.value("token").toString()).value("state").toString(), QStringLiteral("changed"));
  EXPECT_EQ(readFile(path(md)), QStringLiteral("upstream"));
  info = review(id);
  ASSERT_EQ(info.value("state").toString(), QStringLiteral("conflict"));
  const auto token = info.value("token").toString();
  const auto page = app_->vaultReviewPage(token, 1);
  EXPECT_EQ(page, info.value("comparison").toMap());
  EXPECT_EQ(page.value("before").toString(), QStringLiteral("upstream"));
  EXPECT_EQ(page.value("after").toString(), QStringLiteral("local"));
  EXPECT_TRUE(app_->vaultReviewPage(QStringLiteral("other token"), 1).isEmpty());
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("push"), info.value("token").toString()).isEmpty());
  EXPECT_EQ(review(id, QStringLiteral("both"), info.value("token").toString()).value("state").toString(), QStringLiteral("copied"));
  EXPECT_TRUE(app_->vaultReviewPage(token, 1).isEmpty());
  ASSERT_EQ(app_->notes()->rowCount(), 2);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("upstream"));
  EXPECT_EQ(app_->notes()->items().last().body, QStringLiteral("local"));
  app_->undo();
  ASSERT_EQ(app_->notes()->rowCount(), 1);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("local"));
  EXPECT_EQ(readFile(path(md)), QStringLiteral("upstream"));
}

TEST_F(KnowAuditTest, AFileRenameUpdatesLocalLinksButKeepsBothVersionsOfAConflictIntact) {
  const QString md = QStringLiteral("tree/guide.md");
  writeFile(md, "---\ntitle: Spec\n---\nfirst");
  app_->importNotesFolder(url(QStringLiteral("tree")));
  const auto id = app_->activeNoteId();
  app_->setNoteBody(id, "my edit [[Spec]]");
  const auto diary = app_->newNote("Diary");
  app_->setNotesState("See [[Spec|here]]");
  const auto page = app_->newDocPage("Runbook");
  app_->setDocPageBody(page, "See [[Spec]]");
  writeFile(md, "---\ntitle: Plan\n---\nfile edit [[Spec]]");
  const auto info = review(id);
  ASSERT_EQ(info.value("state").toString(), "conflict");
  const auto flush = QObject::connect(app_.get(), &AppController::flushEditorsRequested, app_.get(), [this] {
    app_->setNotesState("See [[Spec|here]] + draft");
  });
  const auto result = review(id, "both", info.value("token").toString());
  QObject::disconnect(flush);
  ASSERT_EQ(result.value("state").toString(), "copied");
  EXPECT_EQ(app_->noteBody(id), "file edit [[Spec]]");
  EXPECT_EQ(app_->activeNoteId(), diary);
  EXPECT_EQ(app_->notesState(), "See [[Plan|here]] + draft");
  EXPECT_EQ(app_->docPageBody(page), "See [[Plan]]");
  bool kept = false;
  for(const Note& n : app_->notes()->items()) {
    kept = kept || n.body == "my edit [[Spec]]";
  }
  EXPECT_TRUE(kept);
  app_->undo();
  EXPECT_EQ(app_->noteBody(id), "my edit [[Spec]]");
  EXPECT_EQ(app_->notesState(), "See [[Spec|here]] + draft");
  EXPECT_EQ(app_->docPageBody(page), "See [[Spec]]");
}

TEST_F(KnowAuditTest, FolderReimportRetargetsLocalLinksAndPreservesIncomingFileText) {
  const auto folder = url(QStringLiteral("tree"));
  const QString md = QStringLiteral("tree/guide.md");
  writeFile(md, "---\ntitle: Spec\n---\nfirst");
  app_->importNotesFolder(folder);
  const auto id = app_->activeNoteId();
  app_->newNote("Journal");
  app_->setNotesState("See [[Spec#FAQ]]");
  writeFile(md, "---\ntitle: Plan\n---\nnew file text [[Spec]]");
  ASSERT_EQ(app_->importNotesFolder(folder).value("updated").toInt(), 1);
  EXPECT_EQ(app_->noteBody(id), "new file text [[Spec]]");
  EXPECT_EQ(app_->notesState(), "See [[Plan#FAQ]]");
  app_->undo();
  EXPECT_EQ(app_->noteBody(id), "first");
  EXPECT_EQ(app_->notesState(), "See [[Spec#FAQ]]");
}

TEST_F(KnowAuditTest, RetargetingUsesTheChosenRootAliasButNeverItsSiblings) {
  writeFile(QStringLiteral("real/tree/guide.md"), "one");
  writeFile(QStringLiteral("real/other/guide.md"), "unrelated");
  const auto alias = path(QStringLiteral("chosen"));
  const auto target = path(QStringLiteral("real"));
#ifdef Q_OS_WIN
  const auto status = QProcess::execute(QStringLiteral("cmd"),
                                        {QStringLiteral("/c"),
                                         QStringLiteral("mklink"),
                                         QStringLiteral("/J"),
                                         QDir::toNativeSeparators(alias),
                                         QDir::toNativeSeparators(target)});
  ASSERT_EQ(status, 0);
#else
  ASSERT_TRUE(QFile::link(target, alias));
#endif
  const auto result = app_->importNotesFolder(url(QStringLiteral("chosen/tree")));
  ASSERT_EQ(result.value("imported").toInt(), 1);
  const auto id = app_->activeNoteId();
  ASSERT_TRUE(QFile::rename(path(QStringLiteral("real/tree/guide.md")), path(QStringLiteral("real/tree/new.md"))));
  const auto outside = url(QStringLiteral("chosen/other/guide.md"));
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("inspect"), {}, outside).isEmpty());
  const auto info = review(id, QStringLiteral("inspect"), {}, url(QStringLiteral("chosen/tree/new.md")));
  ASSERT_EQ(info.value("state").toString(), QStringLiteral("disk"));
  ASSERT_EQ(review(id, QStringLiteral("pull"), info.value("token").toString()).value("state").toString(), QStringLiteral("pulled"));
  EXPECT_EQ(app_->notes()->items().first().vaultPath, QStringLiteral("new.md"));
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("one"));
}

TEST_F(KnowAuditTest, VaultReviewAndExportStayWithTheOriginalTeam) {
  const QString owner = app_->activeProfileId();
  writeFile(QStringLiteral("vault/Team.md"), "Source document");
  app_->importNotesFolder(url(QStringLiteral("vault")));
  ASSERT_EQ(app_->notes()->rowCount(), 1);
  const QString id = app_->notes()->items().first().id;
  app_->setActiveNoteId(id);
  const auto inspected = review(id);
  ASSERT_EQ(inspected.value("state").toString(), QStringLiteral("same"));
  const auto token = inspected.value("token").toString();
  ASSERT_EQ(review(id, QStringLiteral("watch"), token).value("state").toString(), QStringLiteral("watching"));
  const auto next = review(id).value("token").toString();
  QSignalSpy exported(app_.get(), &AppController::notesExportReady);
  app_->requestNotesExport(url(), QStringLiteral("team-copy"), {});
  const QString other = app_->duplicateProfile(owner, QStringLiteral("Other notebook"));
  ASSERT_FALSE(other.isEmpty());
  ASSERT_NE(other, owner);
  ASSERT_EQ(app_->activeProfileId(), other);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("Source document"));
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("watch"), next).isEmpty());
  EXPECT_TRUE(app_->vaultReviewPage(next, 1).isEmpty());
  app_->setNoteBody(id, QStringLiteral("Other team's document"));
  ASSERT_TRUE(!exported.isEmpty() || exported.wait(10000));
  const auto summary = exported.takeFirst().at(0).toMap();
  EXPECT_EQ(summary.value("profileId").toString(), owner);
  ASSERT_EQ(summary.value("written").toInt(), 1);
  const QDir output(summary.value("folder").toString());
  const auto files = output.entryList({QStringLiteral("*.md")}, QDir::Files);
  ASSERT_EQ(files.size(), 1);
  EXPECT_TRUE(readFile(output.filePath(files.first())).contains(QStringLiteral("Source document")));
  ASSERT_TRUE(QTest::qWaitFor([&] {
    return app_->vaultFileInfo(id).contains("watching");
  }));
  EXPECT_FALSE(app_->vaultFileInfo(id).value("watching").toBool());
  writeFile(QStringLiteral("vault/Team.md"), "Edited in the IDE");
  app_->setActiveProfileId(owner);
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->noteBody(id) == QStringLiteral("Edited in the IDE");
      },
      10000));
  app_->stopVaultWatch(id);
  app_->setActiveProfileId(other);
  EXPECT_EQ(app_->noteBody(id), QStringLiteral("Other team's document"));
  app_->setActiveProfileId(owner);
  app_->deleteProfile(other);
}

// Manual profile on local storage. Use the same test file in both builds.
// 10000 covers a real folder import with one explicitly linked file.
// 10000-watch additionally restores a large set of existing local grants.
TEST_F(KnowAuditTest, LiveVaultTenThousandFiles) {
  const auto mode = qEnvironmentVariable("TABLESS_VAULT_PROFILE");
  if(mode != "10000" && mode != "10000-watch") {
    GTEST_SKIP() << "Set TABLESS_VAULT_PROFILE=10000 or 10000-watch for the isolated disk benchmark";
  }
  ASSERT_TRUE(heap::paths::dataDirOverridden());
  ASSERT_EQ(app_->dataDir(), heap::paths::dataDir());
  constexpr int files = 10000;
  for(int folder = 0; folder < 100; ++folder) {
    const auto here = path(QStringLiteral("tree/project-%1").arg(folder));
    ASSERT_TRUE(QDir().mkpath(here));
    for(int n = 0; n < 100; ++n) {
      const auto number = folder * 100 + n;
      QFile f(here + QStringLiteral("/Entry-%1.md").arg(number));
      const auto bytes = QByteArray("# Entry-") + QByteArray::number(number) +
                         "\n\n## Release checklist\n\n- [ ] Run tests\n- [x] Review changes\n\n`git status`\n";
      ASSERT_TRUE(f.open(QIODevice::WriteOnly));
      ASSERT_EQ(f.write(bytes), bytes.size());
    }
  }

  QElapsedTimer phase;
  qint64 last = 0;
  qint64 worstGap = 0;
  int ticks = 0;
  QTimer beat;
  beat.setTimerType(Qt::PreciseTimer);
  beat.setInterval(10);
  const auto sample = [&] {
    const auto now = phase.elapsed();
    worstGap = std::max(worstGap, now - last);
    last = now;
  };
  QObject::connect(&beat, &QTimer::timeout, &beat, [&] {
    sample();
    ++ticks;
  });
  const auto begin = [&] {
    last = worstGap = 0;
    ticks = 0;
    phase.start();
    beat.start();
  };
  const auto report = [&](const char* name) {
    beat.stop();
    sample();  // Include synchronous calls and the final UI-side apply.
    std::printf("[vault] files=%d phase=%s ms=%lld max_event_gap_ms=%lld ticks=%d\n",
                files,
                name,
                static_cast<long long>(last),
                static_cast<long long>(worstGap),
                ticks);
    EXPECT_EQ(std::fflush(stdout), 0);
  };
  QSignalSpy resets(app_->notes(), &QAbstractItemModel::modelReset);
  QSignalSpy ready(app_.get(), &AppController::vaultRequestReady);
  const auto folder = url("tree");
  const auto scan = [&](bool first) {
    begin();
    const auto preview = app_->requestVaultPreview(folder, {});
    ASSERT_FALSE(preview.isEmpty());
    ASSERT_TRUE(ready.wait(180000));
    report(first ? "preview" : "rescan_preview");
    const auto planned = ready.takeFirst();
    ASSERT_EQ(planned.at(0).toString(), preview);
    ASSERT_EQ(planned.at(1).toMap().value(first ? "imported" : "unchanged").toInt(), files);
    begin();
    const auto request = app_->confirmVaultImport(preview, false);
    ASSERT_FALSE(request.isEmpty());
    ASSERT_TRUE(ready.wait(180000));
    report(first ? "commit" : "rescan_commit");
    const auto accepted = ready.takeFirst();
    ASSERT_EQ(accepted.at(0).toString(), request);
    const auto result = accepted.at(1).toMap();
    ASSERT_FALSE(result.contains("error"));
    ASSERT_EQ(result.value(first ? "imported" : "unchanged").toInt(), files);
    ASSERT_EQ(app_->notes()->rowCount(), files);
    ASSERT_EQ(resets.count(), first ? 1 : 0);
    resets.clear();
  };
  ASSERT_NO_FATAL_FAILURE(scan(true));
  const auto* entry = byTitle("Entry-5173");
  ASSERT_NE(entry, nullptr);
  const QString id = entry->id;
  const auto editedPath = path("tree/" + entry->vaultPath);
  const auto token = review(id).value("token").toString();
  ASSERT_EQ(review(id, "watch", token).value("state").toString(), "watching");
  const auto externalEdit = [&](const QByteArray& bytes, const char* name) {
    QSaveFile file(editedPath);
    ASSERT_TRUE(file.open(QIODevice::WriteOnly));
    ASSERT_EQ(file.write(bytes), bytes.size());
    begin();
    ASSERT_TRUE(file.commit());
    ASSERT_TRUE(QTest::qWaitFor(
        [&] {
          return app_->noteBody(id) == QString::fromUtf8(bytes);
        },
        90000));
    report(name);
    EXPECT_EQ(readFile(editedPath), QString::fromUtf8(bytes));
    EXPECT_EQ(resets.count(), 0);
  };
  ASSERT_NO_FATAL_FAILURE(externalEdit("# Entry-5173\n\nEdited outside Tabless.\n", "external_edit"));
  ASSERT_NO_FATAL_FAILURE(scan(false));
  app_->stopVaultWatch(id);
  if(mode != "10000-watch") {
    return;
  }

  QStringList ids;
  ASSERT_NO_FATAL_FAILURE(grantImportedFiles(ids));
  int notices = 0;
  QObject::connect(app_.get(), &AppController::vaultFileChanged, &beat, [&notices] {
    ++notices;
  });
  begin();
  app_->notes()->reset(app_->notes()->items());
  qsizetype checked = 0;
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        while(checked < ids.size() && app_->vaultFileInfo(ids.at(checked)).value("status").toString() == "same") {
          ++checked;
        }
        return checked == ids.size();
      },
      180000));
  report("restore_watches");
  std::printf("[vault] profile_notifications=%d\n", notices);
  ASSERT_EQ(resets.count(), 1);
  resets.clear();
  ASSERT_NO_FATAL_FAILURE(externalEdit("# Entry-5173\n\nSecond external save.\n", "external_edit_after_restore"));
}

TEST_F(KnowAuditTest, WatchingReceivesEditsAndRenamedFilesRequireAnExplicitLocation) {
  const QString md = QStringLiteral("tree/guide.md");
  writeFile(md, "one");
  app_->importNotesFolder(url(QStringLiteral("tree")));
  const auto id = app_->activeNoteId();
  const auto token = review(id).value("token").toString();
  ASSERT_EQ(review(id, QStringLiteral("watch"), token).value("state").toString(), QStringLiteral("watching"));
  ASSERT_TRUE(app_->vaultFileInfo(id).value("watching").toBool());
  writeFile(md, "two");
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->noteBody(id) == QStringLiteral("two");
      },
      10000));
  app_->stopVaultWatch(id);
  const QString moved = QStringLiteral("tree/guide-new.md");
  ASSERT_TRUE(QFile::rename(path(md), path(moved)));
  ASSERT_EQ(review(id).value("state").toString(), QStringLiteral("missing"));
  writeFile(QStringLiteral("outside.md"), "not this file");
  EXPECT_TRUE(app_->requestVaultFile(id, QStringLiteral("inspect"), {}, url(QStringLiteral("outside.md"))).isEmpty());
  const auto movedInfo = review(id, QStringLiteral("inspect"), {}, url(moved));
  ASSERT_EQ(movedInfo.value("state").toString(), QStringLiteral("disk"));
  ASSERT_EQ(review(id, QStringLiteral("pull"), movedInfo.value("token").toString()).value("state").toString(), QStringLiteral("pulled"));
  EXPECT_EQ(app_->notes()->items().first().vaultPath, QStringLiteral("guide-new.md"));
  EXPECT_FALSE(app_->vaultFileInfo(id).value("watching").toBool());
}

TEST_F(KnowAuditTest, AtomicVaultSavesRearmTheBatchAndKeepLocalConflicts) {
  writeFile("tree/A.md", "A");
  writeFile("tree/B.md", "B");
  app_->importNotesFolder(url("tree"));
  ASSERT_NE(byTitle("A"), nullptr);
  ASSERT_NE(byTitle("B"), nullptr);
  const auto a = byTitle("A")->id;
  const auto b = byTitle("B")->id;
  for(const auto& id : {a, b}) {
    const auto token = review(id).value("token").toString();
    ASSERT_EQ(review(id, "watch", token).value("state").toString(), "watching");
  }
  const auto replace = [this](const QString& name, const QByteArray& text) {
    QSaveFile file(path(name));
    return file.open(QIODevice::WriteOnly) && file.write(text) == text.size() && file.commit();
  };
  ASSERT_TRUE(replace("tree/A.md", "A1"));
  ASSERT_TRUE(replace("tree/B.md", "B1"));
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->noteBody(a) == "A1" && app_->noteBody(b) == "B1";
      },
      10000));
  app_->setNoteBody(a, "my edit");
  ASSERT_TRUE(replace("tree/B.md", "B2"));
  ASSERT_TRUE(replace("tree/A.md", "A2"));
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->vaultFileInfo(a).value("status").toString() == "conflict" && app_->noteBody(b) == "B2";
      },
      10000));
  EXPECT_EQ(app_->noteBody(a), "my edit");
  EXPECT_EQ(readFile(path("tree/A.md")), "A2");
  app_->stopVaultWatch(a);
  app_->stopVaultWatch(b);
}

TEST_F(KnowAuditTest, VaultBatchRevocationKeepsOtherReadsAndLocalEdits) {
  writeFile("tree/A.md", "A");
  writeFile("tree/B.md", "B");
  writeFile("tree/C.md", "C");
  app_->importNotesFolder(url("tree"));
  ASSERT_EQ(app_->notes()->rowCount(), 3);
  QStringList ids;
  for(const auto& title : {"A", "B", "C"}) {
    ASSERT_NE(byTitle(title), nullptr);
    const auto id = byTitle(title)->id;
    ids.append(id);
    const auto token = review(id).value("token").toString();
    ASSERT_EQ(review(id, "watch", token).value("state").toString(), "watching");
  }
  ASSERT_NO_FATAL_FAILURE(beginVaultBatch(ids));
  app_->stopVaultWatch(ids.at(0));
  app_->setNoteBody(ids.at(1), "my text");
  // An explicit inspection takes priority, then pending changes resume.
  const auto inspected = review(ids.at(2));
  EXPECT_EQ(inspected.value("state").toString(), "disk");
  app_->releaseVaultReview(inspected.value("token").toString());
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->vaultFileInfo(ids.at(1)).value("status").toString() == "conflict" && app_->noteBody(ids.at(2)) == "C edited";
      },
      10000));
  EXPECT_FALSE(app_->vaultFileInfo(ids.at(0)).value("watching").toBool());
  EXPECT_EQ(app_->noteBody(ids.at(0)), "A");
  EXPECT_EQ(app_->noteBody(ids.at(1)), "my text");
  EXPECT_EQ(readFile(path("tree/A.md")), "A edited");
  EXPECT_EQ(readFile(path("tree/B.md")), "B edited");
  app_->stopVaultWatch(ids.at(1));
  app_->stopVaultWatch(ids.at(2));
}

TEST_F(KnowAuditTest, VaultBatchNeverAppliesAnOldGrantToTheSameIdInAnotherProfile) {
  const auto owner = app_->activeProfileId();
  writeFile("tree/A.md", "A");
  app_->importNotesFolder(url("tree"));
  const auto id = app_->activeNoteId();
  const auto token = review(id).value("token").toString();
  ASSERT_EQ(review(id, "watch", token).value("state").toString(), "watching");
  ASSERT_NO_FATAL_FAILURE(beginVaultBatch({id}));
  QSignalSpy ready(app_.get(), &AppController::vaultFileReady);
  const auto pending = app_->requestVaultFile(id, "inspect", {});
  ASSERT_FALSE(pending.isEmpty());
  const auto other = app_->duplicateProfile(owner, "No local grants");
  ASSERT_FALSE(other.isEmpty());
  ASSERT_EQ(app_->activeProfileId(), other);
  ASSERT_TRUE(!ready.isEmpty() || ready.wait(10000));
  const auto result = ready.takeFirst();
  EXPECT_EQ(result.at(0).toString(), pending);
  EXPECT_EQ(result.at(2).toMap().value("state").toString(), "changed");
  EXPECT_TRUE(app_->vaultReviewPage(pending, 1).isEmpty());
  ASSERT_TRUE(QTest::qWaitFor([&] {
    return app_->vaultFileInfo(id).contains("watching");
  }));
  EXPECT_FALSE(app_->vaultFileInfo(id).value("watching").toBool());
  EXPECT_EQ(app_->noteBody(id), "A");
  app_->setActiveProfileId(owner);
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->noteBody(id) == "A edited";
      },
      10000));
  app_->stopVaultWatch(id);
  app_->setActiveProfileId(other);
  EXPECT_EQ(app_->noteBody(id), "A");
  app_->setActiveProfileId(owner);
  app_->deleteProfile(other);
}

TEST_F(KnowAuditTest, PendingWatchRegistrationHonorsRevocationAndProfileChanges) {
  constexpr int count = 80;
  for(int n = 0; n < count; ++n) {
    writeFile(QStringLiteral("tree/File%1.md").arg(n), "original");
  }
  app_->importNotesFolder(url("tree"));
  ASSERT_EQ(app_->notes()->rowCount(), count);
  ASSERT_NE(byTitle("File0"), nullptr);
  ASSERT_NE(byTitle("File1"), nullptr);
  const auto revoked = byTitle("File0")->id;
  const auto kept = byTitle("File1")->id;
  const auto owner = app_->activeProfileId();
  const auto other = app_->duplicateProfile(owner, "No watch permission");
  ASSERT_FALSE(other.isEmpty());
  app_->setActiveProfileId(owner);

  // Drive one real batch without racing a 1 ms timer on the CI runner.
  auto* timer = app_->findChild<QTimer*>("vaultWatchRegistration");
  ASSERT_NE(timer, nullptr);
  auto* watcher = timer->parent()->findChild<QFileSystemWatcher*>();
  ASSERT_NE(watcher, nullptr);
  const auto interval = timer->interval();
  timer->setInterval(30000);
  QStringList ids;
  ASSERT_NO_FATAL_FAILURE(grantImportedFiles(ids));
  app_->notes()->reset(app_->notes()->items());
  ASSERT_TRUE(QTest::qWaitFor([&] {
    return timer->isActive();
  }));
  timer->stop();
  ASSERT_TRUE(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
  ASSERT_TRUE(timer->isActive());
  EXPECT_GT(watcher->files().size(), 0);
  EXPECT_LT(watcher->files().size(), count);

  app_->stopVaultWatch(revoked);
  app_->setActiveProfileId(other);
  timer->setInterval(interval);
  ASSERT_TRUE(QTest::qWaitFor([&] {
    return app_->vaultFileInfo(kept).contains("watching") && !timer->isActive() && watcher->files().isEmpty();
  }));
  EXPECT_FALSE(app_->vaultFileInfo(kept).value("watching").toBool());
  EXPECT_EQ(app_->noteBody(kept), "original");

  timer->setInterval(30000);
  app_->setActiveProfileId(owner);
  ASSERT_TRUE(QTest::qWaitFor([&] {
    return timer->isActive();
  }));
  writeFile("tree/File0.md", "unapproved");
  writeFile("tree/File1.md", "saved while attaching");
  timer->setInterval(interval);
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->noteBody(kept) == "saved while attaching";
      },
      10000));
  EXPECT_FALSE(timer->isActive());
  EXPECT_EQ(app_->noteBody(revoked), "original");
  EXPECT_FALSE(app_->vaultFileInfo(revoked).value("watching").toBool());
  EXPECT_FALSE(watcher->files().contains(QFileInfo(path("tree/File0.md")).canonicalFilePath()));
  for(const auto& id : std::as_const(ids)) {
    app_->stopVaultWatch(id);
  }
  app_->setActiveProfileId(other);
  EXPECT_EQ(app_->noteBody(kept), "original");
  app_->setActiveProfileId(owner);
  app_->deleteProfile(other);
}

TEST_F(KnowAuditTest, VaultFallbackRecoversALostWatchAndStopsWithTheLastGrant) {
  const QString md = QStringLiteral("tree/sub/Guide.md");
  writeFile(md, "one");
  app_->importNotesFolder(url("tree"));
  const auto id = app_->activeNoteId();
  const auto token = review(id).value("token").toString();
  ASSERT_EQ(review(id, "watch", token).value("state").toString(), "watching");
  auto* timer = app_->findChild<QTimer*>("vaultWatchFallback");
  ASSERT_NE(timer, nullptr);
  ASSERT_TRUE(timer->isActive());
  auto* watcher = timer->parent()->findChild<QFileSystemWatcher*>();
  ASSERT_NE(watcher, nullptr);
  // Simulate a lost OS watch without a fileChanged signal, e.g. after a
  // disconnected volume. Exercise the real fallback without waiting a minute.
  const QString watched = QDir::fromNativeSeparators(app_->vaultFileInfo(id).value("path").toString());
  ASSERT_TRUE(watcher->removePath(watched));
  ASSERT_TRUE(QFile::remove(path(md)));
  ASSERT_TRUE(QDir().rmdir(path("tree/sub")));
  ASSERT_TRUE(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->vaultFileInfo(id).value("status").toString() == "missing";
      },
      10000));
  EXPECT_EQ(app_->noteBody(id), "one");
  EXPECT_TRUE(app_->vaultFileInfo(id).value("fallback").toBool());
  writeFile(md, "back online");
  ASSERT_TRUE(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
  ASSERT_TRUE(QTest::qWaitFor(
      [&] {
        return app_->noteBody(id) == "back online" && watcher->files().contains(watched);
      },
      10000));
  EXPECT_FALSE(app_->vaultFileInfo(id).value("fallback").toBool());
  app_->stopVaultWatch(id);
  EXPECT_FALSE(timer->isActive());
  EXPECT_FALSE(watcher->files().contains(watched));
}

TEST_F(KnowAuditTest, ReviewedImportRejectsAChangedChecklistOrAttachmentAndCommitsOnlyOnce) {
  const QUrl folder = url(QStringLiteral("review"));
  const QString md = QStringLiteral("review/Runbook.md");
  const QString log = QStringLiteral("review/log.txt");
  writeFile(md, "- [ ] check [log](log.txt)\n");
  writeFile(log, "one");
  QSignalSpy ready(app_.get(), &AppController::vaultRequestReady);
  const int before = app_->tasks()->rowCount();
  for(int attempt = 0; attempt < 3; ++attempt) {
    const QString preview = app_->requestVaultPreview(folder, {});
    ASSERT_TRUE(ready.wait(10000));
    const auto event = ready.takeFirst();
    ASSERT_EQ(event.at(0).toString(), preview);
    const auto result = event.at(1).toMap();
    ASSERT_EQ(result.value("attachments").toInt(), 1);
    ASSERT_EQ(result.value("checklistItems").toInt(), 1);
    if(attempt == 0) {
      writeFile(log, "two");
    }
    if(attempt == 1) {
      writeFile(md, "- [ ] fix [log](log.txt)\n");
    }
    const QString confirm = app_->confirmVaultImport(preview, true);
    ASSERT_FALSE(confirm.isEmpty());
    EXPECT_TRUE(app_->confirmVaultImport(preview, true).isEmpty());
    ASSERT_TRUE(ready.wait(10000));
    const auto completed = ready.takeFirst();
    ASSERT_EQ(completed.at(0).toString(), confirm);
    const auto summary = completed.at(1).toMap();
    if(attempt < 2) {
      EXPECT_TRUE(summary.contains("error"));
      EXPECT_EQ(app_->notes()->rowCount(), 0);
      EXPECT_EQ(app_->tasks()->rowCount(), before);
    } else {
      EXPECT_FALSE(summary.contains("error"));
      EXPECT_EQ(summary.value("tasksMade").toInt(), 1);
      EXPECT_EQ(app_->tasks()->rowCount(), before + 1);
      EXPECT_EQ(app_->notes()->rowCount(), 1);
      EXPECT_TRUE(app_->notesState().contains(QStringLiteral("attachments/")));
    }
  }
  app_->undo();
  EXPECT_EQ(app_->notes()->rowCount(), 0);
  EXPECT_EQ(app_->tasks()->rowCount(), before);
}

TEST_F(KnowAuditTest, OnlyCheckedMarkdownItsTasksAndDistinctAttachmentsReachTheImport) {
  const QUrl folder = url("company");
  writeFile("company/Work/Run.md", "- [ ] run [trace](trace.log)\n");
  writeFile("company/Work/Notes.md", "also [trace](trace.log)\n");
  writeFile("company/Work/trace.log", "public");
  const QString privateBody = QStringLiteral("- [ ] review [trace](trace.log)\n");
  writeFile("company/Private/Run.md", privateBody.toUtf8());
  writeFile("company/Private/trace.log", dir_.path().toUtf8());
  const auto refs = heap::attachments::importVaultRefs(privateBody, QDir(folder.toLocalFile()), "Private/Run.md", nullptr, false);
  ASSERT_EQ(refs.attachments.size(), 1);
  const auto privateFile = QDir(app_->attachmentsDir()).filePath(refs.attachments.first().id);
  ASSERT_FALSE(QFileInfo::exists(privateFile));
  const auto before = app_->tasks()->rowCount();
  QSignalSpy ready(app_.get(), &AppController::vaultRequestReady);
  const auto preview = app_->requestVaultPreview(folder, {});
  ASSERT_TRUE(ready.wait(10000));
  const auto all = ready.takeFirst().at(1).toMap();
  ASSERT_EQ(all.value("selected").toInt(), 3);
  EXPECT_EQ(all.value("attachments").toInt(), 2);
  EXPECT_EQ(all.value("checklistItems").toInt(), 2);
  EXPECT_TRUE(app_->vaultImportSelection("expired", {}, "none", {}).isEmpty());
  EXPECT_TRUE(app_->vaultImportRow("expired", 0).isEmpty());
  EXPECT_EQ(app_->vaultImportSelection(preview, {}, "none", {}).value("selected").toInt(), 0);
  EXPECT_TRUE(app_->confirmVaultImport(preview, true).isEmpty());
  EXPECT_EQ(app_->vaultImportSelection(preview, {}, "check", "../Run.md").value("selected").toInt(), 0);
  const auto work = app_->vaultImportSelection(preview, "work\\", "only", {});
  EXPECT_EQ(work.value("selected").toInt(), 2);
  EXPECT_EQ(work.value("imported").toInt(), 2);
  EXPECT_EQ(work.value("attachments").toInt(), 1);
  EXPECT_EQ(work.value("checklistItems").toInt(), 1);
  EXPECT_EQ(app_->vaultImportRow(preview, 1).value("path").toString(), "Work/Run.md");
  EXPECT_TRUE(app_->vaultImportRow(preview, 1).value("checked").toBool());
  EXPECT_EQ(app_->vaultImportSelection(preview, {}, "uncheck", "Work/Run.md").value("checklistItems").toInt(), 0);
  EXPECT_EQ(app_->vaultImportSelection(preview, {}, "check", "Work/Run.md").value("selected").toInt(), 2);
  const auto confirm = app_->confirmVaultImport(preview, true);
  ASSERT_FALSE(confirm.isEmpty());
  EXPECT_TRUE(app_->vaultImportSelection(preview, {}, "all", {}).isEmpty());
  EXPECT_TRUE(app_->vaultImportSelection(confirm, {}, "all", {}).isEmpty());
  ASSERT_TRUE(ready.wait(10000));
  const auto result = ready.takeFirst().at(1).toMap();
  ASSERT_FALSE(result.contains("error"));
  EXPECT_EQ(result.value("files").toInt(), 2);
  EXPECT_EQ(result.value("attachments").toInt(), 1);
  EXPECT_EQ(result.value("tasksMade").toInt(), 1);
  EXPECT_EQ(app_->tasks()->rowCount(), before + 1);
  ASSERT_EQ(app_->notes()->rowCount(), 2);
  for(const auto& note : app_->notes()->items()) {
    EXPECT_TRUE(note.vaultPath.startsWith("Work/"));
    EXPECT_TRUE(note.body.contains("attachments/"));
  }
  EXPECT_FALSE(QFileInfo::exists(privateFile));
  app_->undo();
  EXPECT_EQ(app_->tasks()->rowCount(), before);
  EXPECT_EQ(app_->notes()->rowCount(), 0);
}

TEST_F(KnowAuditTest, PartialRefreshRetainsUncheckedLocalAndDiskVersionsAndWholeFolderRelocationCannotBeSplit) {
  const auto folder = url("tree");
  writeFile("tree/A.md", "A");
  writeFile("tree/B.md", "B");
  ASSERT_EQ(app_->importNotesFolder(folder).value("imported").toInt(), 2);
  ASSERT_NE(byTitle("B"), nullptr);
  const auto id = byTitle("B")->id;
  const auto source = byTitle("B")->vaultSource;
  app_->setNoteBody(id, "local edit");
  const auto original = *byTitle("B");
  writeFile("tree/A.md", "A2");
  writeFile("tree/B.md", "B2");
  QSignalSpy ready(app_.get(), &AppController::vaultRequestReady);
  for(int attempt = 0; attempt < 2; ++attempt) {
    const auto preview = app_->requestVaultPreview(folder, {});
    ASSERT_TRUE(ready.wait(10000));
    ASSERT_EQ(ready.takeFirst().at(1).toMap().value("conflicts").toInt(), 1);
    const auto checked = app_->vaultImportSelection(preview, "A.md", "only", {});
    EXPECT_EQ(checked.value("conflicts").toInt(), 0);
    EXPECT_TRUE(checked.value("warnings").toStringList().isEmpty());
    EXPECT_EQ(checked.value("updated").toInt(), 1);
    if(attempt == 0) {
      writeFile("tree/A.md", "A3");
    }
    ASSERT_FALSE(app_->confirmVaultImport(preview, false).isEmpty());
    ASSERT_TRUE(ready.wait(10000));
    const auto result = ready.takeFirst().at(1).toMap();
    ASSERT_EQ(result.contains("error"), attempt == 0);
    ASSERT_EQ(app_->notes()->rowCount(), 2);
    ASSERT_NE(byTitle("A"), nullptr);
    EXPECT_EQ(byTitle("A")->body, attempt == 0 ? "A" : "A3");
    ASSERT_NE(byTitle("B"), nullptr);
    EXPECT_TRUE(*byTitle("B") == original);
  }
  const auto full = app_->importNotesFolder(folder);
  EXPECT_EQ(full.value("conflicts").toInt(), 1);
  EXPECT_EQ(full.value("unchanged").toInt(), 1);
  EXPECT_EQ(app_->notes()->rowCount(), 3);
  ASSERT_TRUE(QDir().rename(path("tree"), path("moved")));
  const auto moved = app_->requestVaultPreview(url("moved"), source);
  ASSERT_TRUE(ready.wait(10000));
  ASSERT_FALSE(ready.takeFirst().at(1).toMap().contains("error"));
  const auto locked = app_->vaultImportSelection(moved, "A.md", "only", {});
  EXPECT_EQ(locked.value("matches").toInt(), 1);
  EXPECT_EQ(locked.value("selected").toInt(), 2);
  EXPECT_EQ(app_->vaultImportSelection(moved, {}, "none", {}).value("selected").toInt(), 2);
  ASSERT_FALSE(app_->confirmVaultImport(moved, false).isEmpty());
  ASSERT_TRUE(ready.wait(10000));
  ASSERT_FALSE(ready.takeFirst().at(1).toMap().contains("error"));
  EXPECT_EQ(app_->notes()->rowCount(), 3);
  ASSERT_NE(byTitle("A"), nullptr);
  ASSERT_NE(byTitle("B"), nullptr);
  EXPECT_NE(byTitle("B")->vaultSource, source);
  EXPECT_EQ(byTitle("B")->vaultSource, byTitle("A")->vaultSource);
  EXPECT_EQ(app_->noteBody(id), "local edit");
}

TEST_F(KnowAuditTest, AbandonedOrLocallyStaleVaultPreviewCannotBeCommitted) {
  const QUrl folder = url(QStringLiteral("review"));
  writeFile(QStringLiteral("review/A.md"), "some content");
  QSignalSpy ready(app_.get(), &AppController::vaultRequestReady);
  QString preview = app_->requestVaultPreview(folder, {});
  ASSERT_TRUE(ready.wait(10000));
  app_->cancelVaultRequest(preview);
  EXPECT_TRUE(app_->confirmVaultImport(preview, false).isEmpty());
  preview = app_->requestVaultPreview(folder, {});
  ASSERT_TRUE(ready.wait(10000));
  app_->newNote(QStringLiteral("Local edit"), QString());
  EXPECT_TRUE(app_->confirmVaultImport(preview, false).isEmpty());
  EXPECT_EQ(app_->notes()->rowCount(), 1);

  QSignalSpy exported(app_.get(), &AppController::notesExportReady);
  app_->requestNotesExport(url(), QStringLiteral("snapshot"), {});
  app_->setNotesState(QStringLiteral("Later edit"));
  ASSERT_TRUE(exported.wait(10000));
  const auto summary = exported.takeFirst().at(0).toMap();
  ASSERT_EQ(summary.value("written").toInt(), 1);
  const QDir output(summary.value("folder").toString());
  const auto files = output.entryList({QStringLiteral("*.md")}, QDir::Files);
  ASSERT_EQ(files.size(), 1);
  const auto text = readFile(output.filePath(files.first()));
  EXPECT_TRUE(text.contains(QStringLiteral("Local edit")));
  EXPECT_FALSE(text.contains(QStringLiteral("Later edit")));
}

TEST_F(KnowAuditTest, R2_070_ChecklistItemsBecomeTasksOnlyWhenAsked) {
  // A replaced catalogue can leave a nonempty id that no longer resolves.
  const QString stale = app_->newNote(QStringLiteral("Before reset"), QString());
  app_->notes()->reset({});
  app_->setNotesState(QString());
  writeFile(QStringLiteral("vault/Plan.md"), "- [ ] write the parser\n- [ ] test it\n- [x] old\n");
  const QVariantMap preview = app_->previewNotesFolder(url(QStringLiteral("vault")));
  EXPECT_EQ(preview.value("checklists").toInt(), 1);
  EXPECT_EQ(preview.value("checklistItems").toInt(), 2);

  const int before = app_->tasks()->rowCount();
  const QVariantMap r = app_->importNotesFolder(url(QStringLiteral("vault")), true);
  EXPECT_EQ(r.value("tasksMade").toInt(), 2);
  EXPECT_EQ(app_->tasks()->rowCount(), before + 2);
  const QString id = app_->activeNoteId();
  ASSERT_NE(id, stale);
  ASSERT_NE(app_->notes()->indexOfId(id), -1);
  EXPECT_EQ(app_->tasksLinkingToNote(id).size(), 2);
  EXPECT_EQ(app_->extractNoteActionItems(id), 0);
  EXPECT_EQ(app_->noteTaskRefs(app_->noteBody(id)).size(), 2);

  // A re-import touches no new notes, so it makes no tasks again.
  const QVariantMap again = app_->importNotesFolder(url(QStringLiteral("vault")), true);
  EXPECT_EQ(again.value("tasksMade").toInt(), 0);
  EXPECT_EQ(app_->tasks()->rowCount(), before + 2);
}

TEST_F(KnowAuditTest, UndoAndRedoOwnBothCardsAndLinks) {
  const QString first = app_->newNote(QStringLiteral("Sync #1"), QStringLiteral("A"));
  const QString second = app_->newNote(QStringLiteral("Sync #1"), QStringLiteral("B"));
  const QString body = QStringLiteral("# Sync #1\r\n- [ ] API 📊  \r\n+ [ ] DB\r\n- [x] Docs\r\n");
  app_->setNoteBody(second, body);
  const int before = app_->tasks()->rowCount();
  ASSERT_EQ(app_->extractNoteActionItems(second), 2);
  const QString linked = app_->noteBody(second);
  EXPECT_TRUE(linked.contains(QStringLiteral("]]  \r\n")));
  EXPECT_EQ(app_->tasksLinkingToNote(second).size(), 2);
  EXPECT_TRUE(app_->tasksLinkingToNote(first).isEmpty());
  EXPECT_EQ(app_->extractNoteActionItems(second), 0);
  app_->undo();
  EXPECT_EQ(app_->noteBody(second), body);
  EXPECT_EQ(app_->tasks()->rowCount(), before);
  app_->redo();
  EXPECT_EQ(app_->noteBody(second), linked);
  EXPECT_EQ(app_->tasks()->rowCount(), before + 2);
  app_->undo();
  EXPECT_EQ(app_->extractNoteActionItems(second), 2);
}

TEST(ChecklistItems, IgnoreLinkedItemsAndExamplesInNestedFences) {
  const QString body = QStringLiteral(
      "    - [ ] indented code\n\n~~~~\n~~~\n- [ ] sample\n~~~~\n"
      "- [ ] linked [[APP-2|Deploy]]\n- [ ] old (#APP-42)\n+ [ ] New");
  const auto items = heap::notes::extractActionItems(body);
  ASSERT_EQ(items.size(), 1);
  EXPECT_EQ(items.first().text, QStringLiteral("New"));
}

TEST_F(KnowAuditTest, WorkbookErrorsFollowTheUiLanguageAndKeepTheOriginalAttachment) {
  const auto language = app_->language();
  const QString name = QStringLiteral("results.xlsx");
  const QByteArray original = "name,value\nlocal,42\n";
  writeFile(name, original);
  app_->setLanguage(QStringLiteral("ru"));
  const auto preview = table(url(name));
  const QString ru = preview.value("error").toString();
  EXPECT_TRUE(ru.contains(QStringLiteral("распознать книгу XLSX")));
  EXPECT_TRUE(preview.value("canAttach").toBool());
  const auto snapshot = preview.value("snapshot");
  ASSERT_TRUE(snapshot.isValid());
  writeFile(name, "later text");
  app_->setLanguage(QStringLiteral("en"));
  const auto en = table(snapshot).value("error").toString();
  EXPECT_TRUE(en.contains(QStringLiteral("XLSX workbook")));
  EXPECT_FALSE(en.contains(QStringLiteral("zip archive")));
  const auto attachment = table(snapshot, {{"fileOnly", true}}, true);
  const auto id = attachment.value("attachmentId").toString();
  ASSERT_FALSE(id.isEmpty());
  EXPECT_EQ(readFile(app_->attachmentPath(id)).toUtf8(), original);
  EXPECT_EQ(app_->attachmentPreview(id).value("error").toString(), en);
  app_->setLanguage(QStringLiteral("ru"));
  EXPECT_EQ(app_->attachmentPreview(id).value("error").toString(), ru);

  // An empty ZIP has no workbook and yields no reader diagnostic.
  writeFile(name, QByteArray("PK\x05\x06") + QByteArray(18, '\0'));
  EXPECT_TRUE(table(url(name)).value("error").toString().contains(QStringLiteral("листов")));
  app_->setLanguage(language);
}

TEST_F(KnowAuditTest, TablePreviewMatchesMarkdownAndOriginalAttachment) {
  const QString name = QStringLiteral("stats.csv");
  const QByteArray first = "id,text,empty,tag\r\n001,\"wrap\r\nhere\",,\"a|b\"\r\n";
  writeFile(name, first);
  const QVariantMap preview = table(url(name));
  ASSERT_TRUE(preview.value("isTable").toBool());
  EXPECT_EQ(preview.value("multiline").toInt(), 1);
  EXPECT_EQ(preview.value("example").toString(), QStringLiteral("wrap here"));
  const auto rows = preview.value("rows").toList();
  ASSERT_EQ(rows.size(), 2);
  EXPECT_EQ(rows[1].toStringList(), (QStringList{"001", "wrap here", "", "a|b"}));
  // The dialog stays open while a tool overwrites its output file.
  writeFile(name, "id,text\n999,other\n");
  const auto src = preview.value("snapshot");
  const auto plain = table(src, {}, true).value("markdown").toString();
  ASSERT_FALSE(plain.isEmpty());
  EXPECT_TRUE(heap::attachments::refsIn(plain).isEmpty());
  const QString md = table(src, {{"keepOriginal", true}}, true).value("markdown").toString();
  EXPECT_TRUE(md.contains(QStringLiteral("001 | wrap here |  | a\\|b")));
  const auto refs = heap::attachments::refsIn(md);
  ASSERT_EQ(refs.size(), 1);
  EXPECT_EQ(readFile(QDir(app_->attachmentsDir()).filePath(refs.first())).toUtf8(), first);
}

TEST_F(KnowAuditTest, LargeTableReviewRetainsAllSkippedLinesAndCanAttachTheUnchangedSourceAlone) {
  const QString name = QStringLiteral("timings.txt");
  QByteArray input = "column;duration\n";
  input += QByteArray("01;57\n").repeated(5000);
  for(int n = 0; n < 257; ++n) {
    input += "unmatched " + QByteArray::number(n) + "\n";
  }
  writeFile(name, input);
  const auto preview = table(url(name), {{"separator", "semicolon"}});
  EXPECT_EQ(preview.value("total").toInt(), 5000);
  EXPECT_EQ(preview.value("skipped").toInt(), 257);
  EXPECT_EQ(preview.value("skippedPages").toInt(), 3);
  const auto snapshot = preview.value("snapshot");
  EXPECT_EQ(app_->skippedTableLines(snapshot, 2).value(56), QStringLiteral("unmatched 256"));
  EXPECT_TRUE(app_->skippedTableLines(snapshot, 3).isEmpty());
  writeFile(name, "later text");
  const auto attached = table(snapshot, {{"fileOnly", true}}, true);
  EXPECT_FALSE(attached.value("markdown").toString().contains("duration"));
  const auto ids = heap::attachments::refsIn(attached.value("markdown").toString());
  ASSERT_EQ(ids.size(), 1);
  EXPECT_EQ(readFile(QDir(app_->attachmentsDir()).filePath(ids.first())).toUtf8(), input);
  EXPECT_TRUE(table(snapshot, {}, true).value("markdown").toString().contains("01 | 57"));
}

TEST_F(KnowAuditTest, AnAccidentallyWideRecordCannotMultiplyANarrowInputIntoAMassiveEditorAllocation) {
  const QString name = QStringLiteral("sparse.txt");
  const QByteArray input = QByteArray("a;b\n").repeated(4000) + QByteArray("x;").repeated(7000);
  writeFile(name, input);
  const auto preview = table(url(name), {{"separator", "semicolon"}});
  EXPECT_FALSE(preview.value("error").toString().isEmpty());
  EXPECT_FALSE(preview.value("isTable").toBool());
  EXPECT_TRUE(preview.value("canAttach").toBool());
  const auto src = preview.value("snapshot");
  EXPECT_TRUE(table(src, {{"separator", "semicolon"}}, true).value("markdown").toString().isEmpty());
  EXPECT_EQ(table(src, {{"asText", true}}, true).value("markdown").toString(), QString::fromUtf8(input));
}

TEST_F(KnowAuditTest, UntouchedDraftIsNotAnExportFile) {
  app_->newNote(QStringLiteral("Kept"));
  const QString draft = app_->newNote(QString());
  ASSERT_TRUE(app_->isFreshNote(draft));
  EXPECT_EQ(app_->exportNotesFolder(url(), QStringLiteral("out")).value("written").toInt(), 1);
  app_->setNoteBody(draft, QStringLiteral("Actual text"));
  EXPECT_EQ(app_->exportNotesFolder(url(), QStringLiteral("out")).value("written").toInt(), 2);
}

TEST(VaultSource, ProfilesOnlyCarryAnOpaqueId) {
  Note n;
  n.vaultSource = QStringLiteral("49474834-288b-4ce0-be73-93e16e89c98c");
  auto json = heap::state::noteToJson(n);
  EXPECT_EQ(heap::state::noteFromJson(json).vaultSource, n.vaultSource);
  json["vaultSource"] = QStringLiteral("/home/dev/vault");
  EXPECT_TRUE(heap::state::noteFromJson(json).vaultSource.isEmpty());
  n.vaultSource = QStringLiteral("C:/dev/vault");
  EXPECT_FALSE(heap::state::noteToJson(n).contains("vaultSource"));
}

TEST_F(KnowAuditTest, R2_062_ExportOneNoteToAFile) {
  const QString id = app_->newNote(QStringLiteral("Rate limit"));
  app_->setNoteBody(id, QStringLiteral("Retry-After in seconds"));
  const QString path = dir_.path() + QStringLiteral("/one.md");
  ASSERT_TRUE(app_->exportNoteToFile(id, QUrl::fromLocalFile(path)));
  QFile f(path);
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  EXPECT_TRUE(QString::fromUtf8(f.readAll()).contains(QStringLiteral("Retry-After in seconds")));
  EXPECT_FALSE(app_->exportNoteToFile(QStringLiteral("nope"), QUrl::fromLocalFile(path)));
}

int main(int argc, char** argv) {
  QStandardPaths::setTestModeEnabled(true);
  qputenv("QT_QPA_PLATFORM", "offscreen");
  const QTemporaryDir vaultState;
  if(!vaultState.isValid()) {
    return 1;
  }
  heap::paths::setDataDir(vaultState.path());
  QApplication app(argc, argv);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
