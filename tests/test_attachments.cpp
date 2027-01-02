// File attachments: the content-addressed store, the references notes and
// descriptions write, and everything AppController does with them — attach
// and detach as undo steps, profile export/import, the notes folder, the
// cleanup, paste, and the rules for opening a file.

#include "AppController.h"
#include "AttachmentCleanup.h"
#include "Models.h"
#include "StateSerializer.h"

#include "markdown/MdHtml.h"
#include "markdown/TerminalText.h"
#include "platform/Paths.h"
#include "profile/ProfileArchive.h"
#include "storage/AttachmentPages.h"
#include "storage/Attachments.h"
#include "storage/Snapshots.h"
#include "sync/SyncSerializer.h"

#include <QApplication>
#include <QBuffer>
#include <QClipboard>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QEventLoop>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMimeData>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QStringEncoder>
#include <QTemporaryDir>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <gtest/gtest.h>

#include <utility>

namespace att = heap::attachments;

namespace {

// Distinct bytes per call, so a test never finds its file already stored by
// an earlier run (the test profile persists between runs).
QByteArray uniqueBytes(const QByteArray& tag = QByteArray()) {
  return tag + ' ' + QUuid::createUuid().toByteArray();
}

// The store keeps its files read-only; a plain removeRecursively can stall on
// them.
void wipe(const QString& dir) {
  QDirIterator it(dir, QDir::Files | QDir::Hidden | QDir::System, QDirIterator::Subdirectories);
  while(it.hasNext()) {
    const QString f = it.next();
    QFile::setPermissions(f, QFile::ReadOwner | QFile::WriteOwner);
  }
  QDir(dir).removeRecursively();
}

class AttachmentStoreTest : public ::testing::Test {
 protected:
  void SetUp() override {
    ASSERT_TRUE(dir_.isValid());
    store_ = std::make_unique<att::Store>(dir_.path() + QStringLiteral("/attachments"));
  }

  void TearDown() override {
    wipe(dir_.path());
  }

  QString write(const QString& rel, const QByteArray& bytes) const {
    const QString p = dir_.path() + QLatin1Char('/') + rel;
    QDir().mkpath(QFileInfo(p).absolutePath());
    QFile f(p);
    EXPECT_TRUE(f.open(QIODevice::WriteOnly));
    f.write(bytes);
    return p;
  }

  QTemporaryDir dir_;
  std::unique_ptr<att::Store> store_;
};

// ── Ids ──

TEST(AttachmentIds, OnlyTheFixedShapeIsAnId) {
  EXPECT_TRUE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef")));
  EXPECT_TRUE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef.png")));
  EXPECT_TRUE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef.tar7")));
  // Anything that could become a path somewhere else.
  EXPECT_FALSE(att::isValidId(QString()));
  EXPECT_FALSE(att::isValidId(QStringLiteral("../state.json")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef/../../x")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("..\\0123456789abcdef0123456789abcdef")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("0123456789ABCDEF0123456789ABCDEF")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcde")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef.")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef.png.exe")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("0123456789abcdef0123456789abcdef.waytoolongextension")));
  EXPECT_FALSE(att::isValidId(QStringLiteral("C:0123456789abcdef0123456789abcdef")));
}

TEST_F(AttachmentStoreTest, NoPathIsBuiltFromAnInvalidId) {
  EXPECT_TRUE(store_->pathFor(QStringLiteral("../state.json")).isEmpty());
  EXPECT_FALSE(store_->contains(QStringLiteral("../state.json")));
  EXPECT_EQ(store_->sizeOf(QStringLiteral("..")), -1);
  EXPECT_FALSE(store_->remove(QStringLiteral("../state.json")));
}

TEST_F(AttachmentStoreTest, TheIdIsTheContentHashPlusTheExtension) {
  const QByteArray bytes = uniqueBytes("shot");
  const att::AddResult r = store_->addFile(write(QStringLiteral("in/Screen Shot.PNG"), bytes));
  ASSERT_TRUE(r.ok());
  const QString hex = QString::fromLatin1(QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex()).left(32);
  EXPECT_EQ(r.attachment.id, hex + QStringLiteral(".png"));
  EXPECT_EQ(r.attachment.name, QStringLiteral("Screen Shot.PNG"));
  EXPECT_EQ(r.attachment.size, bytes.size());
  EXPECT_FALSE(r.deduplicated);
  QFile stored(store_->pathFor(r.attachment.id));
  ASSERT_TRUE(stored.open(QIODevice::ReadOnly));
  EXPECT_EQ(stored.readAll(), bytes);
  // Immutable on disk: an editor it is opened in cannot change the bytes.
  EXPECT_FALSE(QFileInfo(store_->pathFor(r.attachment.id)).isWritable());
}

TEST_F(AttachmentStoreTest, TheSameBytesAreStoredOnce) {
  const QByteArray bytes = uniqueBytes("dup");
  const att::AddResult a = store_->addFile(write(QStringLiteral("a/report.pdf"), bytes));
  const att::AddResult b = store_->addFile(write(QStringLiteral("b/copy of report.pdf"), bytes));
  ASSERT_TRUE(a.ok());
  ASSERT_TRUE(b.ok());
  EXPECT_EQ(a.attachment.id, b.attachment.id);
  EXPECT_TRUE(b.deduplicated);
  EXPECT_EQ(b.attachment.name, QStringLiteral("copy of report.pdf"));
  EXPECT_EQ(store_->ids().size(), 1);
  // No temp files left behind by either copy.
  EXPECT_EQ(QDir(store_->dir()).entryList(QDir::Files | QDir::Hidden).size(), 1);
}

TEST_F(AttachmentStoreTest, SameLengthDamageCannotBeExportedOrMistakenForTheOriginal) {
  const QByteArray bytes = uniqueBytes("original");
  const auto item = store_->addBytes(bytes, QStringLiteral("trace.log"));
  ASSERT_TRUE(item.ok());
  const QString id = item.attachment.id;
  const QString path = store_->pathFor(id);
  ASSERT_TRUE(QFile::setPermissions(path, QFile::WriteOwner | QFile::ReadOwner));
  QFile damaged(path);
  ASSERT_TRUE(damaged.open(QIODevice::WriteOnly));
  ASSERT_EQ(damaged.write(QByteArray(bytes.size(), 'x')), bytes.size());
  damaged.close();
  const QDir output(dir_.filePath(QStringLiteral("export")));
  EXPECT_FALSE(att::exportVaultAttachment(*store_, output, id));
  EXPECT_FALSE(QFileInfo::exists(output.filePath(QStringLiteral("attachments/") + id)));
  const auto copy = store_->addBytes(bytes, QStringLiteral("trace.log"));
  ASSERT_TRUE(copy.ok());
  EXPECT_FALSE(copy.deduplicated);
  ASSERT_TRUE(att::exportVaultAttachment(*store_, output, id));
  QFile result(output.filePath(QStringLiteral("attachments/") + id));
  ASSERT_TRUE(result.open(QIODevice::ReadOnly));
  EXPECT_EQ(result.readAll(), bytes);
}

TEST_F(AttachmentStoreTest, MarkdownExamplesAreNeverPermissionToCopyAnAttachment) {
  const QDir root(dir_.filePath(QStringLiteral("input")));
  write("input/private.txt", "local example only");
  write("input/file.txt", "real file");
  const QString literal = QStringLiteral(
      "---\nfield: '[link](private.txt)'\n---\n"
      "```log\n[file](private.txt)\n```\n\n"
      "    ![link](private.txt)\n\n"
      "`[link](private.txt)`\n");
  const QString md = literal + QStringLiteral("См. [public](file.txt)\n");
  const auto imports = att::importVaultRefs(md, root, "sample.md", store_.get(), false);
  ASSERT_EQ(imports.attachments.size(), 1);
  EXPECT_EQ(imports.attachments.first().name, QStringLiteral("file.txt"));
  EXPECT_TRUE(imports.text.startsWith(literal));
  const auto id = imports.attachments.first().id;
  const QString ref = QStringLiteral("[file](attachments/") + id + QStringLiteral(")");
  const auto sample = QStringLiteral("~~~md\n") + ref + QStringLiteral("\n~~~\n\n");
  EXPECT_TRUE(att::linkedFilesIn(sample).isEmpty());
  EXPECT_EQ(att::linkedFilesIn(sample + ref), QStringList{id});
  EXPECT_EQ(att::prefixRefLinks(sample + ref, "../"), sample + QStringLiteral("[file](../attachments/") + id + QStringLiteral(")"));
  EXPECT_EQ(att::restoreVaultRefs(sample + imports.text, imports.originals), sample + md);
}

TEST_F(AttachmentStoreTest, OriginalLogPositionSurvivesImportExportAndChangingTheReferencedLine) {
  const QDir root(dir_.filePath(QStringLiteral("input")));
  write("input/run.log", "INFO start\nERROR late event\n");
  const QString md = QStringLiteral("[run.log](run.log#L2C7)");
  const auto imports = att::importVaultRefs(md, root, "postmortem.md", store_.get(), false);
  ASSERT_EQ(imports.attachments.size(), 1);
  const auto id = imports.attachments.first().id;
  const QString target = QStringLiteral("[run.log](attachments/") + id + QStringLiteral("#L2C7)");
  EXPECT_EQ(imports.text, target);
  EXPECT_EQ(att::linkedFilesIn(target), QStringList{id});
  EXPECT_EQ(att::refLabelsIn(target).value(id), QStringLiteral("run.log"));
  EXPECT_EQ(att::prefixRefLinks(target, "../"), QStringLiteral("[run.log](../attachments/") + id + QStringLiteral("#L2C7)"));
  EXPECT_EQ(att::restoreVaultRefs(imports.text, imports.originals), md);
  EXPECT_EQ(att::restoreVaultRefs(QString(target).replace("#L2C7", "#L1C1"), imports.originals), QStringLiteral("[run.log](run.log#L1C1)"));
}

TEST_F(AttachmentStoreTest, BytesFromNoFileAreStoredToo) {
  const QByteArray bytes = uniqueBytes("paste");
  const att::AddResult r = store_->addBytes(bytes, QStringLiteral("pasted.png"), QStringLiteral("image/png"));
  ASSERT_TRUE(r.ok());
  EXPECT_TRUE(r.attachment.id.endsWith(QStringLiteral(".png")));
  EXPECT_EQ(r.attachment.mime, QStringLiteral("image/png"));
  EXPECT_EQ(store_->sizeOf(r.attachment.id), bytes.size());
}

TEST_F(AttachmentStoreTest, RefusesWhatIsNotAPlainFileWithinTheCap) {
  EXPECT_EQ(store_->addFile(dir_.path() + QStringLiteral("/nope.txt")).error, att::AddResult::NotFound);
  QDir().mkpath(dir_.path() + QStringLiteral("/folder"));
  EXPECT_EQ(store_->addFile(dir_.path() + QStringLiteral("/folder")).error, att::AddResult::NotAFile);
  const QString big = write(QStringLiteral("big.bin"), QByteArray(4096, 'x'));
  const att::AddResult r = store_->addFile(big, QString(), 1024);
  EXPECT_EQ(r.error, att::AddResult::TooLarge);
  EXPECT_TRUE(store_->ids().isEmpty());
  EXPECT_EQ(store_->addBytes(QByteArray(4096, 'x'), QStringLiteral("x.bin"), QString(), 1024).error, att::AddResult::TooLarge);
}

TEST_F(AttachmentStoreTest, NeverFollowsALink) {
  const QString target = write(QStringLiteral("secret.txt"), uniqueBytes("secret"));
  // A .lnk shortcut on Windows, a symbolic link elsewhere.
  const QString link = dir_.path() + QStringLiteral("/secret-link") +
#ifdef Q_OS_WIN
                       QStringLiteral(".lnk");
#else
                       QString();
#endif
  ASSERT_TRUE(QFile::link(target, link));
  EXPECT_EQ(store_->addFile(link).error, att::AddResult::Link);
  EXPECT_TRUE(store_->ids().isEmpty());
}

TEST_F(AttachmentStoreTest, AMissingFileIsReportedNotAssumed) {
  const att::AddResult r = store_->addBytes(uniqueBytes("gone"), QStringLiteral("gone.txt"));
  ASSERT_TRUE(r.ok()) << r.error;
  ASSERT_TRUE(store_->remove(r.attachment.id));
  EXPECT_FALSE(store_->contains(r.attachment.id));
  EXPECT_EQ(store_->sizeOf(r.attachment.id), -1);
  EXPECT_FALSE(store_->remove(r.attachment.id));
}

TEST_F(AttachmentStoreTest, IgnoresFilesThatAreNotIds) {
  write(QStringLiteral("attachments/notes.txt"), "hand-dropped");
  write(QStringLiteral("attachments/.incoming-abc"), "temp");
  EXPECT_TRUE(store_->ids().isEmpty());
}

// ── Markdown references ──

TEST(AttachmentRefs, ImagesEmbedAndOtherFilesLink) {
  const Attachment png{
      QStringLiteral("0123456789abcdef0123456789abcdef.png"), QStringLiteral("shot [v2].png"), 10, QStringLiteral("image/png")};
  EXPECT_EQ(att::markdownRef(png), QStringLiteral("![shot \\[v2\\].png](attachments/0123456789abcdef0123456789abcdef.png)"));
  const Attachment pdf{
      QStringLiteral("0123456789abcdef0123456789abcdef.pdf"), QStringLiteral("spec.pdf"), 10, QStringLiteral("application/pdf")};
  EXPECT_EQ(att::markdownRef(pdf), QStringLiteral("[spec.pdf](attachments/0123456789abcdef0123456789abcdef.pdf)"));
}

TEST(AttachmentRefs, DraftAttachmentsSurviveCleanupAndSyncWithoutTreatingAddressMetadataAsContent) {
  const QString image = QStringLiteral("0123456789abcdef0123456789abcdef.png");
  const QString file = QStringLiteral("fedcba9876543210fedcba9876543210.pdf");
  const QString text = QStringLiteral("0123456789abcdef0123456789abcdef.txt");
  const QString hidden = QStringLiteral("attachments/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.txt");
  Task t;
  t.local.trackerDrafts.insert(hidden, QJsonObject{{"value", "![image](attachments/" + image + ")"}});
  t.local.reviewDrafts.insert("review", QJsonObject{{"head", hidden}, {"body", "[file](attachments/" + file + ")"}});
  t.local.issueDrafts.insert("jira", QJsonObject{{"values", QJsonObject{{"customfield_1", "[text](attachments/" + text + ")"}}}});
  QSet<QString> ids;
  att::collectTaskRefs(t, &ids);
  EXPECT_EQ(ids, (QSet<QString>{image, file, text}));
  Profile restored;
  restored.tasks = {t};
  const auto replacement = QStringLiteral("cccccccccccccccccccccccccccccccc.txt");
  att::remapProfile(restored, {{image, replacement}, {file, replacement}, {text, replacement}, {hidden.section('/', 1), replacement}});
  const auto& task = restored.tasks.first();
  EXPECT_TRUE(task.local.trackerDrafts.contains(hidden));
  EXPECT_EQ(task.local.reviewDrafts.value("review").toObject().value("head").toString(), hidden);
  ids.clear();
  att::collectTaskRefs(task, &ids);
  EXPECT_EQ(ids, QSet<QString>{replacement});
}

TEST(AttachmentRefs, FindsLabelsAndRemapsIds) {
  const QString a = QStringLiteral("0123456789abcdef0123456789abcdef.png");
  const QString b = QStringLiteral("fedcba9876543210fedcba9876543210");
  const QString md = QStringLiteral(
                         "x ![shot \\[v2\\].png](attachments/%1) and [notes](<attachments/%2>)\nagain attachments/%1\n"
                         "not one: attachments/0123.png")
                         .arg(a, b);
  EXPECT_EQ(att::refsIn(md), QStringList({a, b}));
  const QHash<QString, QString> labels = att::refLabelsIn(md);
  EXPECT_EQ(labels.value(a), QStringLiteral("shot [v2].png"));
  EXPECT_EQ(labels.value(b), QStringLiteral("notes"));
  const QString c = QStringLiteral("11111111111111111111111111111111.png");
  const QString out = att::remapRefs(md, {{a, c}});
  EXPECT_EQ(att::refsIn(out), QStringList({c, b}));
  EXPECT_FALSE(out.contains(QStringLiteral("attachments/") + a + QLatin1Char(')')));
}

// The notes preview and the description preview resolve heap's own
// "attachments/<id>" against the attachments folder (KNOW-25's base dir).
TEST(AttachmentRefs, TheRendererFindsTheStoredFile) {
  const QString base = QStringLiteral("C:/data/attachments");
  EXPECT_EQ(heap::md::resolveImage(QStringLiteral("attachments/0123456789abcdef0123456789abcdef.png"), base).url,
            QStringLiteral("file:///C:/data/attachments/0123456789abcdef0123456789abcdef.png"));
  // A plain relative path still means a path inside the folder.
  EXPECT_EQ(heap::md::resolveImage(QStringLiteral("a/x.png"), base).url, QStringLiteral("file:///C:/data/attachments/a/x.png"));
  // The prefix does not open a way out.
  EXPECT_TRUE(heap::md::resolveImage(QStringLiteral("attachments/../../state.json"), base).url.isEmpty());
}

TEST(AttachmentRefs, RunnableTypesNeedAConfirmation) {
  for(const char* n :
      {"setup.exe", "run.BAT", "x.ps1", "deploy.sh", "a.lnk", "b.js",  "noextension", "console.msc", "help.chm",  "app.jnlp",
       "addin.xll", "x.scf",   "s.wsc", "s.sct",     "q.iqy", "q.slk", "disk.iso",    "disk.vhdx",   "page.html", "macro.docm"}) {
    EXPECT_TRUE(att::needsOpenConfirmation(QString::fromLatin1(n))) << n;
  }
  for(const char* n : {"shot.png", "spec.pdf", "notes.txt", "data.csv", "log.zip", "Plan.DOCX", "demo.mp4"}) {
    EXPECT_FALSE(att::needsOpenConfirmation(QString::fromLatin1(n))) << n;
  }
}

TEST(AttachmentRefs, SizesReadLikeAFileManager) {
  EXPECT_EQ(att::formatSize(512, false), QStringLiteral("512 B"));
  EXPECT_EQ(att::formatSize(1536, false), QStringLiteral("1.5 KB"));
  EXPECT_EQ(att::formatSize(3 * 1024 * 1024, true), QStringLiteral("3.0 МБ"));
  EXPECT_EQ(att::formatSize(250LL * 1024 * 1024, false), QStringLiteral("250 MB"));
}

// ── Task field: both serializers ──

TEST(AttachmentSerialization, TaskAttachmentsSurviveBothSerializers) {
  Task t;
  t.id = QStringLiteral("ATT-1");
  t.statusChangedAt = QDateTime(QDate(2026, 9, 30), QTime(10, 0));
  t.attachments = {Attachment{
      QStringLiteral("0123456789abcdef0123456789abcdef.png"), QStringLiteral("a.png"), 6000000000LL, QStringLiteral("image/png")}};
  EXPECT_EQ(heap::state::taskFromJson(heap::state::taskToJson(t)), t);
  EXPECT_EQ(heap::sync::SyncSerializer::taskFromJson(heap::sync::SyncSerializer::taskToJson(t)), t);
  // A task without files writes no key: files from before this field are
  // unchanged, and no schema bump was needed.
  Task bare = t;
  bare.attachments.clear();
  EXPECT_FALSE(heap::state::taskToJson(bare).contains(QStringLiteral("attachments")));
}

// ── Through AppController ──

class AttachmentAppTest : public ::testing::Test {
 protected:
  void SetUp() override {
    ASSERT_TRUE(dir_.isValid());
    heap::paths::setDataDir(dir_.filePath(QStringLiteral("state")));
    app_ = std::make_unique<AppController>();
    wipe(app_->attachmentsDir());
    app_->notes()->reset({});
    app_->setNotesState(QString());
    app_->docPages()->reset({});
    app_->clearPendingUndo();
    att::setShellForTesting([this](const QString& path, bool reveal) {
      (reveal ? revealed_ : opened_) << path;
      return true;
    });
  }

  void TearDown() override {
    att::setShellForTesting({});
    app_.reset();
  }

  QString write(const QString& rel, const QByteArray& bytes) const {
    const QString p = dir_.path() + QLatin1Char('/') + rel;
    QDir().mkpath(QFileInfo(p).absolutePath());
    QFile f(p);
    EXPECT_TRUE(f.open(QIODevice::WriteOnly));
    f.write(bytes);
    return p;
  }

  QString newTask(const QString& title) {
    QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
    d["title"] = title;
    EXPECT_TRUE(app_->saveTask(d));
    return d.value("id").toString();
  }

  const Task* task(const QString& id) const {
    const int row = app_->tasks()->indexOfId(id);
    return row >= 0 ? &app_->tasks()->items().at(row) : nullptr;
  }

  QVariantList urls(const QStringList& paths) const {
    QVariantList out;
    for(const QString& p : paths) {
      out << QUrl::fromLocalFile(p);
    }
    return out;
  }

  att::Store store() const {
    return att::Store(app_->attachmentsDir());
  }

  QVariantMap openPage(const QString& id, const QVariantMap& options) const {
    QEventLoop loop;
    QTimer timeout;
    timeout.setSingleShot(true);
    QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
    QVariantMap page;
    const auto token = app_->openAttachmentSession(id, options);
    QObject::connect(app_.get(), &AppController::attachmentPageReady, &loop, [&](const QString& name, const QVariantMap& result) {
      if(name == token) {
        page = result;
        loop.quit();
      }
    });
    timeout.start(15000);
    loop.exec();
    app_->closeAttachmentSession(token);
    EXPECT_TRUE(timeout.isActive());
    EXPECT_FALSE(page.contains("error")) << page.value("error").toString().toStdString();
    return page;
  }

  std::unique_ptr<AppController> app_;
  QTemporaryDir dir_;
  QStringList opened_;
  QStringList revealed_;
};

TEST(AttachmentPages, ASearchCrossesPageBoundariesAndNeverSplitsSurrogatePairs) {
  att::AttachmentPages pages;
  const auto body = QString(att::AttachmentPages::kChars - 1, QLatin1Char('a')) + QStringLiteral("🎯target\nlast line");
  pages.setText(body, true);
  const auto first = pages.page({});
  const auto last = pages.page({{"page", 1}});
  EXPECT_EQ(first["pages"].toInt(), 2);
  EXPECT_EQ(first["text"].toString() + last["text"].toString(), body);
  EXPECT_TRUE(last["text"].toString().startsWith(QStringLiteral("🎯")));
  const auto across = pages.page({{"query", QStringLiteral("a🎯target")}, {"page", 0}});
  EXPECT_EQ(across["page"].toInt(), 0);
  EXPECT_TRUE(across["text"].toString().endsWith(QStringLiteral("a🎯target")));
  EXPECT_EQ(across["search"].toMap()["total"].toInt(), 1);
  const auto folded = pages.page({{"query", QStringLiteral("A🎯TARGET")}});
  EXPECT_EQ(folded["search"].toMap()["total"].toInt(), 1);
  EXPECT_EQ(folded["search"].toMap()["positions"].toList().value(0).toInt(), att::AttachmentPages::kChars - 2);
  const auto sensitive = pages.page({{"query", QStringLiteral("A🎯TARGET")}, {"sensitive", true}});
  EXPECT_EQ(sensitive["search"].toMap()["total"].toInt(), 0);
  const auto cell = att::AttachmentPages::cellPage(body, 0, att::AttachmentPages::kChars - 1, 8);
  EXPECT_EQ(cell.value("part").toInt(), 1);
  EXPECT_EQ(cell.value("matchStart").toInt(), 0);
  EXPECT_TRUE(cell.value("text").toString().startsWith(QStringLiteral("🎯target")));
  const auto overlap = att::AttachmentPages::cellPage(body, 0, att::AttachmentPages::kChars - 2, 9);
  EXPECT_EQ(overlap.value("part").toInt(), 0);
  EXPECT_TRUE(overlap.value("text").toString().endsWith(QStringLiteral("a🎯target")));
}

TEST(AttachmentPages, CompactTerminalControlsAndLineBreaksPreserveDisplayedText) {
  // Keep the previous display rules as an independent oracle. Exercise
  // every CSI byte class, broken sequences and both OSC terminators.
  const QRegularExpression controls(QStringLiteral(R"(\x1B\[[0-?]*[ -/]*[@-~]|\x1B\][^\x07\x1B\r\n]*(?:\x07|\x1B\\))"));
  ASSERT_TRUE(controls.isValid());
  const QString csi = QStringLiteral("\x1b[");
  const QString osc = QStringLiteral("\x1b]");
  QString corpus = QStringLiteral("🌿 Привет\r\n\r\n\n\r\r\u2028\u2029");
  for(int n = 0; n < 128; ++n) {
    const auto c = QChar(n);
    corpus += csi + c + "m " + csi + "0;31" + c + "x\t" + csi + "?25 " + c + "\n";
    corpus += osc + "8;;" + c + "abc\a名" + osc + "8;;\x1b\\\r\n";
  }
  corpus += osc + "broken" + csi + "32mvisible" + osc + "unfinished\nkeep\a" + csi + "3;\x1b";
  ASSERT_LT(corpus.size(), att::AttachmentPages::kChars);
  const QString source = corpus;
  auto expected = source;
  expected.remove(controls);
  heap::terminal::stripFormatting(corpus);
  EXPECT_EQ(corpus, expected);
  EXPECT_NE(corpus, source);
  expected.replace("\r\n", "\n").replace('\r', '\n').replace(QChar::ParagraphSeparator, '\n').replace(QChar::LineSeparator, '\n');
  att::AttachmentPages pages;
  pages.setText(std::move(corpus), true);
  EXPECT_EQ(pages.info["lineCount"].toInt(), expected.count('\n') + 1);
  EXPECT_EQ(pages.page({})["text"].toString(), expected);
}

TEST(AttachmentPages, SheetSearchLocatesCellsBeyondBothRowsAndColumnsAndPreservesTheFullValue) {
  att::AttachmentPages pages;
  heap::md::XlsxSheet first;
  heap::md::XlsxSheet other;
  first.name = QStringLiteral("First");
  first.rows = {{QStringLiteral("heading")}, {QStringLiteral("target")}};
  other.name = QStringLiteral("Other");
  other.rows.append(QStringList{QStringLiteral("Heading")});
  for(int row = 1; row < 5311; ++row) {
    other.rows.append(QStringList{QString::number(row)});
  }
  QStringList wide;
  for(int col = 0; col < 29; ++col) {
    wide << QString::number(col);
  }
  const auto original = QString(50000, QLatin1Char('z')) + QStringLiteral("TARGET");
  wide.last() = original;
  other.rows.append(wide);
  pages.setTable({first, other});
  const auto hit = pages.page({{"query", "target"}, {"ordinal", 1}});
  EXPECT_EQ(hit["search"].toMap()["total"].toInt(), 2);
  EXPECT_EQ(hit["sheetIndex"].toInt(), 1);
  EXPECT_EQ(hit["focusRow"].toInt() + hit["rowBase"].toInt(), 5311);
  EXPECT_EQ(hit["focusColumn"].toInt() + hit["firstColumn"].toInt(), 28);
  EXPECT_EQ(hit["focusPart"].toInt(), 1);
  const auto details = hit["focusCell"].toMap();
  EXPECT_EQ(details["text"].toString().mid(details["matchStart"].toInt(), details["matchLength"].toInt()), QStringLiteral("TARGET"));
  EXPECT_EQ(pages.cell(1, 5311, 28), original);
  const auto exact = pages.page({{"query", "target"}, {"sensitive", true}});
  EXPECT_EQ(exact["search"].toMap()["total"].toInt(), 1);
}

TEST(AttachmentPages, IncidentPositionHandlesFirstLastAndVeryLongLinesWithoutGuessing) {
  att::AttachmentPages pages;
  const auto longLine = QString(3 * att::AttachmentPages::kChars, QLatin1Char('a'));
  pages.setText(QStringLiteral("α\n") + longLine + QStringLiteral("🪲fail\nend"), true);
  const auto source = pages.selection(2 + static_cast<int>(longLine.size()), QStringLiteral("🪲fail"));
  ASSERT_EQ(source.line, 2);
  ASSERT_EQ(source.column, longLine.size() + 1);
  const auto from = [&](int line, int column) {
    auto result = pages.page({{"line", line}, {"column", column}});
    const int at = result["sourceOffset"].toInt();
    return at < 0 ? QString() : result["text"].toString().mid(at);
  };
  EXPECT_TRUE(from(1, 1).startsWith(QStringLiteral("α")));
  EXPECT_TRUE(from(source.line, source.column).startsWith(QStringLiteral("🪲fail")));
  EXPECT_EQ(from(3, 1), QStringLiteral("end"));
  EXPECT_TRUE(from(source.line, source.column + 1).isEmpty());  // Inside the surrogate pair.
  EXPECT_TRUE(from(1, 3).isEmpty());                            // A column past the line must not wrap.
  EXPECT_TRUE(from(4, 1).isEmpty());
  EXPECT_TRUE(from(0, 0).isEmpty());
}

TEST_F(AttachmentAppTest, DetachingAFileOnlyRemovesParsedLinksAndPreservesExamplesAndParagraphs) {
  const QString id = QStringLiteral("0133456789abcdef0123456789abcdef.log");
  const auto example = QStringLiteral("[wrong label](attachments/%1)").arg(id);
  const auto sample = QStringLiteral("~~~log\n%1\n~~~\n\n`%1`\n[site](https://example.test/) example (attachments/%2)\n").arg(example, id);
  const auto link = QStringLiteral("[b\\[1\\].log](<attachments/%1#L8C2> \"Run\")").arg(id);
  const auto intro = QStringLiteral("🧩 Незакрытая скобка [ остаётся. ");
  const auto suffix = QStringLiteral("tail\n");
  const auto markdown = sample + intro + link + QLatin1Char('\n') + link + QLatin1Char('\n') + suffix;
  EXPECT_TRUE(app_->markdownAttachments(sample).isEmpty());
  EXPECT_TRUE(app_->attachmentRemoval(sample, id).isEmpty());
  const auto chips = app_->markdownAttachments(markdown);
  ASSERT_EQ(chips.size(), 1);
  EXPECT_EQ(chips.at(0).toMap().value("name").toString(), QStringLiteral("b[1].log"));
  const auto edit = app_->attachmentRemoval(markdown, id);
  EXPECT_EQ(edit.value("count").toInt(), 2);
  const auto left = edit.value("from").toInt();
  const auto right = edit.value("to").toInt();
  EXPECT_EQ(markdown.left(left) + edit.value("text").toString() + markdown.mid(right), sample + intro + QLatin1Char('\n') + suffix);
  EXPECT_TRUE(app_->attachmentRemoval(markdown, id.left(32)).isEmpty());
}

TEST_F(AttachmentAppTest, WorkerSearchHitsTheFullTailOfAHundredThousandLineLog) {
  const QByteArray bytes = QByteArray("INFO command finished successfully on project Billing\r\n").repeated(100000) +
                           "ERROR tail marker beyond four megabytes\r\n";
  ASSERT_GT(bytes.size(), 4 * 1024 * 1024);
  const auto stored = app_->importAttachments(urls({write(QStringLiteral("terminal.log"), bytes)}));
  ASSERT_EQ(stored.size(), 1);
  const auto id = stored.first().toMap()["id"].toString();
  QEventLoop loop;
  QTimer timeout;
  timeout.setSingleShot(true);
  QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
  QVariantMap page;
  const auto token = app_->openAttachmentSession(id);
  QObject::connect(app_.get(), &AppController::attachmentPageReady, &loop, [&](const QString& name, const QVariantMap& result) {
    if(name == token) {
      page = result;
      loop.quit();
    }
  });
  const auto wait = [&] {
    timeout.start(15000);
    loop.exec();
    EXPECT_TRUE(timeout.isActive());
  };
  wait();
  EXPECT_GT(page["pages"].toInt(), 100);
  EXPECT_LT(page["text"].toString().size(), 50000);
  EXPECT_EQ(page["firstLine"].toInt(), 1);
  app_->requestAttachmentPage(token, {{"query", "INFO"}, {"ordinal", 10}});
  app_->requestAttachmentPage(token, {{"query", "INFO"}, {"ordinal", 99999}});
  wait();
  EXPECT_EQ(page["search"].toMap()["total"].toInt(), 100000);
  EXPECT_EQ(page["search"].toMap()["ordinal"].toInt(), 99999);
  app_->requestAttachmentPage(token, {{"query", "tail marker"}});
  wait();
  EXPECT_EQ(page["page"].toInt(), page["pages"].toInt() - 1);
  EXPECT_EQ(page["search"].toMap()["total"].toInt(), 1);
  EXPECT_EQ(page["lastLine"].toInt(), 100001);
  EXPECT_TRUE(page["text"].toString().contains("tail marker"));
  const QString marker = QStringLiteral("tail marker");
  const int at = page["offset"].toInt() + static_cast<int>(page["text"].toString().indexOf(marker));
  EXPECT_TRUE(app_->saveAttachmentIncident(token, "terminal.log", at - 1, marker).isEmpty());
  const int depth = app_->undoDepth();
  const auto report = app_->saveAttachmentIncident(token, "terminal.log", at, marker);
  ASSERT_FALSE(report.isEmpty());
  EXPECT_EQ(app_->undoDepth(), depth + 1);
  const auto incident = app_->noteBody(report);
  EXPECT_TRUE(incident.contains(QStringLiteral("[terminal.log](attachments/") + id + QStringLiteral("#L100001C7)")));
  EXPECT_TRUE(incident.contains(marker));
  EXPECT_FALSE(incident.contains("Billing"));
  app_->requestAttachmentPage(token, {{"line", 100001}, {"column", 7}});
  wait();
  EXPECT_EQ(page["offset"].toInt() + page["sourceOffset"].toInt(), at);
  app_->closeAttachmentSession(token);
  EXPECT_TRUE(app_->saveAttachmentIncident(token, "terminal.log", at, marker).isEmpty());
  app_->undo();
  EXPECT_TRUE(app_->noteBody(report).isEmpty());
}

TEST_F(AttachmentAppTest, ShortLogRowsClipOnlyBeyondTwoThousandLinesWithOrWithoutFinalNewline) {
  const auto head = QByteArray("INFO step\n").repeated(999) + "INFO head edge\n";
  const auto tail = "WARN tail edge\n" + QByteArray("DEBUG next\n").repeated(998) + "ERROR last";
  for(const bool extra : {false, true}) {
    for(const bool newline : {false, true}) {
      const auto bytes = head + (extra ? "omitted line\n" : "") + tail + (newline ? "\n" : "");
      const auto stored = app_->importAttachments(urls({write(QStringLiteral("run.log"), bytes)}), true);
      ASSERT_EQ(stored.size(), 1);
      const auto file = stored.first().toMap();
      const auto preview = file.value("ref").toString();
      EXPECT_EQ(file.value("previewClipped").toBool(), extra);
      EXPECT_EQ(preview.count(QStringLiteral("```log\n")), extra ? 2 : 1);
      EXPECT_TRUE(preview.contains(QString::fromUtf8(head)));
      EXPECT_TRUE(preview.contains(QString::fromUtf8(tail)));
      EXPECT_FALSE(preview.contains("omitted line"));
      QFile saved(app_->attachmentPath(file.value("id").toString()));
      ASSERT_TRUE(saved.open(QIODevice::ReadOnly));
      EXPECT_EQ(saved.readAll(), bytes);
    }
  }
}

TEST_F(AttachmentAppTest, ChunkBoundariesPreserveCodePointsAndUtf16SearchOffsets) {
  constexpr int chunk = 256 * 1024;
  for(const auto codec : {QStringConverter::Utf8,
                          QStringConverter::Utf16LE,
                          QStringConverter::Utf16BE,
                          QStringConverter::Utf32LE,
                          QStringConverter::Utf32BE}) {
    SCOPED_TRACE(static_cast<int>(codec));
    const bool utf32 = codec == QStringConverter::Utf32LE || codec == QStringConverter::Utf32BE;
    const int wideUnit = utf32 ? 4 : 2;
    const int unit = codec == QStringConverter::Utf8 ? 1 : wideUnit;
    const int bom = unit == 1 ? 3 : unit;
    // UTF-8 and UTF-16 split the emoji after two bytes. UTF-32 starts it
    // just inside the next block. Neither the BOM nor a partial character
    // should contribute a spurious position to the search.
    const int prefix = (chunk - bom - (utf32 ? 0 : 2)) / unit;
    const auto query = QStringLiteral("🎯проверка");
    const QString body = QString(prefix, QLatin1Char('a')) + query + QStringLiteral("\r\nERROR end\n");
    QStringEncoder encoder(codec, QStringConverter::Flag::WriteBom);
    const QByteArray bytes = encoder.encode(body);
    const auto stored = app_->importAttachments(urls({write(QStringLiteral("encoding.log"), bytes)}));
    ASSERT_EQ(stored.size(), 1);
    const auto page = openPage(stored.first().toMap().value("id").toString(), {{"query", query}});
    const auto hits = page.value("search").toMap();
    ASSERT_EQ(hits.value("total").toInt(), 1);
    EXPECT_EQ(page.value("offset").toInt() + hits.value("positions").toList().value(0).toInt(), prefix);
    EXPECT_TRUE(page.value("text").toString().endsWith(query + QStringLiteral("\nERROR end\n")));
    EXPECT_FALSE(page.value("text").toString().contains(QChar::ReplacementCharacter));
  }
}

TEST_F(AttachmentAppTest, AutoDetectedLogKeepsAnsiAndCrLfBoundariesOutOfBookmarkOffsets) {
  constexpr int chunk = 256 * 1024;
  auto bytes = QByteArray("INFO start\nDEBUG build\n").leftJustified(chunk - 2, 'x');
  bytes += "\x1b[31mERROR\x1b[0m";
  bytes = bytes.leftJustified(2 * chunk - 1, 'y');
  bytes += "\r\n\x1b]8;;https://example.invalid\x1b\\artifact\x1b]8;;\x1b\\\n";
  const auto stored = app_->importAttachments(urls({write(QStringLiteral("detected.txt"), bytes)}));
  ASSERT_EQ(stored.size(), 1);
  const auto id = stored.first().toMap().value("id").toString();
  const auto page = openPage(id, {{"query", "xERRORy"}});
  EXPECT_EQ(page.value("language").toString(), QStringLiteral("log"));
  EXPECT_EQ(page.value("search").toMap().value("total").toInt(), 1);
  const QVariantMap target{{"line", 4}, {"column", 1}};
  const auto linked = openPage(id, target);
  EXPECT_FALSE(linked.value("sourceChanged").toBool());
  ASSERT_GE(linked.value("sourceOffset").toInt(), 0);
  EXPECT_EQ(linked.value("text").toString().mid(linked.value("sourceOffset").toInt()), QStringLiteral("artifact\n"));
  const auto path = app_->attachmentPath(id);
  ASSERT_TRUE(QFile::setPermissions(path, QFile::WriteOwner | QFile::ReadOwner));
  QFile changed(path);
  ASSERT_TRUE(changed.open(QIODevice::ReadWrite));
  ASSERT_TRUE(changed.seek(chunk + 128));
  ASSERT_EQ(changed.write("x"), 1);
  changed.close();
  const auto stale = openPage(id, target);
  EXPECT_TRUE(stale.value("sourceChanged").toBool());
  EXPECT_EQ(stale.value("sourceOffset").toInt(), -1);
}

TEST_F(AttachmentAppTest, TruncatedUtf8AndIncompleteAnsiHaveTheSameFallbackAtAnySize) {
  const QByteArray tail = QByteArray("ERROR \x1b]unfinished\r\nINFO last ") + QByteArray::fromHex("f09f8e");
  for(const bool bom : {false, true}) {
    const QByteArray mark = bom ? QByteArray::fromHex("efbbbf") : QByteArray();
    const auto small = app_->importAttachments(urls({write("small.log", mark + tail)}));
    ASSERT_EQ(small.size(), 1);
    const auto expected = app_->attachmentPreview(small.first().toMap().value("id").toString()).value("text").toString();
    EXPECT_TRUE(expected.contains(QStringLiteral("ERROR \x1b]unfinished\nINFO last ")));
    const auto large = app_->importAttachments(urls({write("large.log", mark + QByteArray(300LL * 1024, 'x') + "\n" + tail)}));
    ASSERT_EQ(large.size(), 1);
    const auto last = openPage(large.first().toMap().value("id").toString(), {{"page", 1000}});
    EXPECT_TRUE(last.value("text").toString().endsWith(expected));
  }
}

TEST_F(AttachmentAppTest, ExplicitLogImportRecognisesTextTraceAndRotatedFilesAndRetainsBytes) {
  const QByteArray bytes("DEBUG start\nINFO finished\n");
  for(const auto& name :
      {QStringLiteral("trace.txt"), QStringLiteral("run.trace"), QStringLiteral("run.out"), QStringLiteral("server.log.1")}) {
    const auto files = urls({write(name, bytes)});
    const auto result = app_->importAttachments(files, true, name.endsWith(".txt"));
    ASSERT_EQ(result.size(), 1);
    const auto file = result.first().toMap();
    EXPECT_TRUE(file["ref"].toString().startsWith(QStringLiteral("\x60\x60\x60log\nDEBUG")));
    EXPECT_EQ(file["name"].toString(), name);
    EXPECT_EQ(app_->openAttachment(file["id"].toString()), QStringLiteral("view"));
    EXPECT_EQ(app_->attachmentPreview(file["id"].toString()).value("language").toString(), QStringLiteral("log"));
    EXPECT_TRUE(opened_.isEmpty());
    QFile stored(app_->attachmentPath(file["id"].toString()));
    ASSERT_TRUE(stored.open(QIODevice::ReadOnly));
    EXPECT_EQ(stored.readAll(), bytes);
  }
  const auto ordinary = app_->importAttachments(urls({write(QStringLiteral("other.txt"), "plain")}), true);
  ASSERT_EQ(ordinary.size(), 1);
  EXPECT_FALSE(ordinary.first().toMap()["ref"].toString().contains("\x60\x60\x60log"));
}

TEST_F(AttachmentAppTest, WindowsLogEncodingsAndTerminalFormattingAreReadableInTheNoteAndTheViewer) {
  const auto head = QStringLiteral("INFO — окно открыто 🎯\r\n");
  const auto tail = QStringLiteral(
      "\x1b[31mERROR\x1b[0m проверка №1 🧪\r\n"
      "\x1b]8;;https://example.invalid/build\x1b\\Путь\x1b]8;;\x1b\\ к сборке\r\n");
  for(const auto codec : {QStringConverter::Utf8,
                          QStringConverter::Utf16LE,
                          QStringConverter::Utf16BE,
                          QStringConverter::Utf32LE,
                          QStringConverter::Utf32BE}) {
    for(const bool longRun : {false, true}) {
      QStringEncoder encoder(codec, QStringConverter::Flag::WriteBom);
      const auto body = head + (longRun ? QStringLiteral("INFO проверка строки\r\n").repeated(13000) : QString()) + tail;
      const QByteArray bytes = encoder.encode(body);
      const auto result = app_->importAttachments(urls({write(QStringLiteral("console.log"), bytes)}), true);
      ASSERT_EQ(result.size(), 1);
      const auto file = result.first().toMap();
      const auto ref = file.value("ref").toString();
      EXPECT_EQ(file.value("previewClipped").toBool(), longRun);
      EXPECT_TRUE(ref.contains(QStringLiteral("INFO — окно открыто 🎯\n")));
      EXPECT_TRUE(ref.contains(QStringLiteral("ERROR проверка №1 🧪\nПуть к сборке\n")));
      EXPECT_FALSE(ref.contains(QChar(0x1b)));
      EXPECT_FALSE(ref.contains(QChar::ReplacementCharacter));
      const auto id = file.value("id").toString();
      const auto viewer = app_->attachmentPreview(id);
      EXPECT_EQ(viewer.value("language").toString(), QStringLiteral("log"));
      const auto display = viewer.value("text").toString();
      EXPECT_TRUE(display.startsWith(QStringLiteral("INFO — окно открыто 🎯\n")));
      if(!longRun) {
        EXPECT_TRUE(display.contains(QStringLiteral("ERROR проверка №1 🧪\nПуть к сборке\n")));
      }
      QFile stored(app_->attachmentPath(id));
      ASSERT_TRUE(stored.open(QIODevice::ReadOnly));
      EXPECT_EQ(stored.readAll(), bytes);
    }
  }
}

TEST_F(AttachmentAppTest, ExplicitLogImportKeepsTheFileNameAndFormatOnReopenEvenWithOneLine) {
  const auto result = app_->importAttachments(urls({write(QStringLiteral("crash.txt"), "HTTP failure")}), true, true);
  ASSERT_EQ(result.size(), 1);
  const auto file = result.first().toMap();
  const auto id = file.value("id").toString();
  EXPECT_EQ(file.value("name").toString(), QStringLiteral("crash.txt"));
  EXPECT_EQ(app_->openAttachment(id), QStringLiteral("view"));
  EXPECT_EQ(app_->attachmentPreview(id).value("language").toString(), QStringLiteral("log"));
  const auto trace = app_->importAttachments(urls({write(QStringLiteral("program.out"), "one line")}));
  ASSERT_EQ(trace.size(), 1);
  const auto out = trace.first().toMap().value("id").toString();
  EXPECT_EQ(app_->openAttachment(out), QStringLiteral("view"));
  EXPECT_EQ(app_->openAttachment(out, false, true), QStringLiteral("confirm"));
  EXPECT_TRUE(opened_.isEmpty());
  EXPECT_EQ(app_->openAttachment(out, true, true), QStringLiteral("opened"));
  EXPECT_EQ(opened_.size(), 1);
  att::setShellForTesting([](const QString&, bool) {
    return false;
  });
  EXPECT_EQ(app_->openAttachment(out, true, true), QStringLiteral("failed"));
  EXPECT_FALSE(app_->revealAttachment(out));
}

TEST_F(AttachmentAppTest, LargeAsyncImportsDoNotOverwriteTheNextTaskOrTheNextProfile) {
  const QByteArray bytes = "INFO start\n" + QByteArray(300LL * 1024, 'x') + "\nERROR last\n";
  const auto input = urls({write(QStringLiteral("build.txt"), bytes)});
  ASSERT_TRUE(app_->deferAttachmentImport(input));
  QEventLoop loop;
  QString returned;
  QVariantList files;
  QObject::connect(app_.get(), &AppController::attachmentImportReady, &loop, [&](const QString& id, const QVariantList& list) {
    returned = id;
    files = list;
    loop.quit();
  });
  const auto wait = [&] {
    QTimer timeout;
    timeout.setSingleShot(true);
    QObject::connect(&timeout, &QTimer::timeout, &loop, &QEventLoop::quit);
    timeout.start(10000);
    loop.exec();
    EXPECT_TRUE(timeout.isActive());
  };
  auto token = app_->requestAttachmentImport(input, true, true);
  ASSERT_FALSE(token.isEmpty());
  EXPECT_TRUE(returned.isEmpty()) << "the GUI must not wait for hashing";
  EXPECT_TRUE(app_->requestAttachmentImport(input, true, true).isEmpty()) << "no double submit";
  wait();
  ASSERT_EQ(returned, token);
  ASSERT_EQ(files.size(), 1);
  const auto preview = files.first().toMap();
  EXPECT_TRUE(preview["previewClipped"].toBool());
  EXPECT_TRUE(preview["ref"].toString().contains("ERROR last"));

  const auto id = newTask(QStringLiteral("First"));
  token = app_->requestAttachmentImport(input, false, false, id);
  ASSERT_FALSE(token.isEmpty());
  const auto owner = app_->activeProfileId();
  const auto profile = app_->createProfile(QStringLiteral("Other"));
  app_->setActiveProfileId(profile);
  wait();
  EXPECT_EQ(returned, token);
  EXPECT_TRUE(files.isEmpty());
  app_->setActiveProfileId(owner);
  EXPECT_TRUE(app_->taskAttachments(id).isEmpty());
}

TEST_F(AttachmentAppTest, MarkdownPreviewPreservesLongCellsWithinItsBudget) {
  const QByteArray column = QByteArray(600, 'x') + "__end";
  const auto input = urls({write(QStringLiteral("build.csv"), "name,result\ncompile," + column + "\n")});
  auto files = app_->importAttachments(input, true);
  ASSERT_EQ(files.size(), 1);
  EXPECT_TRUE(files.first().toMap()["ref"].toString().contains(QString::fromLatin1(column)));
}

TEST_F(AttachmentAppTest, AttachIsOneUndoStepAndDetachKeepsTheFile) {
  const QString id = newTask(QStringLiteral("attach probe"));
  const QString a = write(QStringLiteral("a.txt"), uniqueBytes("a"));
  const QString b = write(QStringLiteral("b.pdf"), uniqueBytes("b"));
  const int depth = app_->undoDepth();
  QStringList toasts;
  QObject::connect(app_.get(), &AppController::toast, [&](const QString& m, const QString&) {
    toasts << m;
  });

  EXPECT_EQ(app_->attachFilesToTask(id, urls({a, b})), 2) << toasts.join(QStringLiteral(" | ")).toStdString();
  ASSERT_EQ(task(id)->attachments.size(), 2);
  EXPECT_EQ(app_->undoDepth(), depth + 1);
  EXPECT_EQ(app_->tasks()->data(app_->tasks()->index(app_->tasks()->indexOfId(id)), TaskModel::AttachmentCountRole).toInt(), 2);
  const QString first = task(id)->attachments.at(0).id;
  EXPECT_EQ(task(id)->attachments.at(0).name, QStringLiteral("a.txt"));

  // Attaching the same file again adds nothing and records nothing.
  EXPECT_EQ(app_->attachFilesToTask(id, urls({a})), 1);
  EXPECT_EQ(task(id)->attachments.size(), 2);
  EXPECT_EQ(app_->undoDepth(), depth + 1);

  app_->undo();
  EXPECT_TRUE(task(id)->attachments.isEmpty());
  app_->redo();
  EXPECT_EQ(task(id)->attachments.size(), 2);

  ASSERT_TRUE(app_->removeTaskAttachment(id, first));
  EXPECT_EQ(task(id)->attachments.size(), 1);
  EXPECT_EQ(app_->undoDepth(), depth + 2);
  EXPECT_TRUE(store().contains(first)) << "detaching must not delete the file";
  app_->undo();
  EXPECT_EQ(task(id)->attachments.size(), 2);
  EXPECT_FALSE(app_->removeTaskAttachment(id, QStringLiteral("0123456789abcdef0123456789abcdef")));
}

TEST_F(AttachmentAppTest, TooLargeAndLinkedFilesAreRefusedWithAToast) {
  const QString id = newTask(QStringLiteral("refuse probe"));
  const QString target = write(QStringLiteral("real.txt"), uniqueBytes("real"));
  const QString link = dir_.path() + QStringLiteral("/real-link.lnk");
  ASSERT_TRUE(QFile::link(target, link));
  QStringList toasts;
  QObject::connect(app_.get(), &AppController::toast, [&](const QString& m, const QString&) {
    toasts << m;
  });
  EXPECT_EQ(app_->attachFilesToTask(id, urls({link, dir_.path() + QStringLiteral("/missing.txt")})), 0);
  EXPECT_TRUE(task(id)->attachments.isEmpty());
  EXPECT_EQ(toasts.size(), 2);
}

TEST_F(AttachmentAppTest, ANewTaskTakesItsFilesFromTheDraftAndAnEditKeepsThem) {
  const QVariantList stored = app_->importAttachments(urls({write(QStringLiteral("draft.md.txt"), uniqueBytes("d"))}));
  ASSERT_EQ(stored.size(), 1);
  QVariantMap d = app_->newTaskDraft(QStringLiteral("todo"));
  d["title"] = QStringLiteral("draft probe");
  d["attachments"] = stored;
  ASSERT_TRUE(app_->saveTask(d));
  const QString id = d.value("id").toString();
  ASSERT_EQ(task(id)->attachments.size(), 1);

  // The editor saves an existing task without the list; the files stay.
  QVariantMap edit = app_->taskById(id);
  edit["title"] = QStringLiteral("draft probe, renamed");
  ASSERT_TRUE(app_->saveTask(edit));
  EXPECT_EQ(task(id)->attachments.size(), 1);
}

TEST_F(AttachmentAppTest, AMissingFileShowsAsBroken) {
  const QString id = newTask(QStringLiteral("missing probe"));
  app_->attachFilesToTask(id, urls({write(QStringLiteral("m.txt"), uniqueBytes("m"))}));
  const QString attId = task(id)->attachments.at(0).id;
  ASSERT_TRUE(store().remove(attId));
  const QVariantList chips = app_->taskAttachments(id);
  ASSERT_EQ(chips.size(), 1);
  EXPECT_FALSE(chips.at(0).toMap().value("exists").toBool());
  EXPECT_EQ(chips.at(0).toMap().value("name").toString(), QStringLiteral("m.txt"));
  EXPECT_EQ(app_->openAttachment(attId), QStringLiteral("missing"));
  EXPECT_FALSE(app_->revealAttachment(attId));
  EXPECT_TRUE(opened_.isEmpty());
  const auto transfer = QJsonDocument::fromJson(app_->exportActiveProfileJson().toUtf8()).object();
  EXPECT_GE(transfer.value("attachmentsOmitted").toInt(), 1);
  const auto files = transfer.value("attachments").toArray();
  for(const auto& file : files) {
    EXPECT_NE(file.toObject().value("id").toString(), attId);
  }
}

TEST_F(AttachmentAppTest, OpeningFollowsTheSafeOpenRules) {
  const QVariantList txt = app_->importAttachments(urls({write(QStringLiteral("readme.pdf"), uniqueBytes("t"))}));
  const QVariantList log = app_->importAttachments(urls({write(QStringLiteral("run.log"), uniqueBytes("l"))}));
  // A table or a text file is shown in the app (APP-315), never handed out.
  EXPECT_EQ(app_->openAttachment(log.at(0).toMap().value("id").toString()), QStringLiteral("view"));
  EXPECT_TRUE(opened_.isEmpty());
  const QVariantList sh = app_->importAttachments(urls({write(QStringLiteral("deploy.sh"), uniqueBytes("s"))}));
  const QString txtId = txt.at(0).toMap().value("id").toString();
  const QString shId = sh.at(0).toMap().value("id").toString();
  EXPECT_EQ(app_->openAttachment(QStringLiteral("../state.json")), QStringLiteral("invalid"));
  EXPECT_EQ(app_->openAttachment(txtId), QStringLiteral("opened"));
  EXPECT_EQ(app_->openAttachment(shId), QStringLiteral("confirm"));
  EXPECT_EQ(opened_.size(), 1) << "a script is not handed to the shell before the user confirms";
  EXPECT_EQ(app_->openAttachment(shId, true), QStringLiteral("opened"));
  EXPECT_EQ(opened_.size(), 2);
  EXPECT_TRUE(app_->revealAttachment(txtId));
  EXPECT_EQ(revealed_.size(), 1);
}

TEST_F(AttachmentAppTest, NoteReferencesBecomeChips) {
  const QVariantList stored = app_->importAttachments(urls({write(QStringLiteral("diagram.png"), uniqueBytes("png"))}));
  const QString ref = stored.at(0).toMap().value("ref").toString();
  EXPECT_TRUE(ref.startsWith(QStringLiteral("![diagram.png](attachments/"))) << ref.toStdString();
  const QVariantList chips = app_->markdownAttachments(QStringLiteral("text\n\n") + ref + QStringLiteral("\n"));
  ASSERT_EQ(chips.size(), 1);
  EXPECT_EQ(chips.at(0).toMap().value("name").toString(), QStringLiteral("diagram.png"));
  EXPECT_TRUE(chips.at(0).toMap().value("exists").toBool());
}

TEST_F(AttachmentAppTest, PasteSavesABareImageAsPngAndLeavesTextAlone) {
  QImage img(8, 8, QImage::Format_ARGB32);
  img.fill(Qt::red);
  QGuiApplication::clipboard()->setImage(img);
  ASSERT_TRUE(app_->clipboardHasAttachment());
  const QVariantList added = app_->importClipboardAttachments();
  ASSERT_EQ(added.size(), 1);
  const QVariantMap a = added.at(0).toMap();
  EXPECT_TRUE(a.value("id").toString().endsWith(QStringLiteral(".png")));
  EXPECT_EQ(a.value("mime").toString(), QStringLiteral("image/png"));
  EXPECT_TRUE(a.value("ref").toString().startsWith(QStringLiteral("![")));
  EXPECT_TRUE(QImage(store().pathFor(a.value("id").toString())).size() == QSize(8, 8));

  // A picture with its address beside it (a browser, a messenger) is still
  // the picture (dogfood 2026-10-30).
  auto* withUrl = new QMimeData;
  withUrl->setImageData(img);
  withUrl->setText(QStringLiteral("https://files.example/s/9f2c1/image.png"));
  withUrl->setHtml(QStringLiteral("<img src=\"https://files.example/s/9f2c1/image.png\">"));
  QGuiApplication::clipboard()->setMimeData(withUrl);
  EXPECT_TRUE(app_->clipboardHasAttachment());
  EXPECT_EQ(app_->importClipboardAttachments().size(), 1);

  // A spreadsheet's cells come with a picture of themselves: the cells win.
  auto* cells = new QMimeData;
  cells->setImageData(img);
  cells->setText(QStringLiteral("A1\tB1\nA2\tB2"));
  QGuiApplication::clipboard()->setMimeData(cells);
  EXPECT_FALSE(app_->clipboardHasAttachment());
  EXPECT_TRUE(app_->importClipboardAttachments().isEmpty());
  auto* cell = new QMimeData;
  cell->setImageData(img);
  cell->setText(QStringLiteral("42"));
  cell->setHtml(QStringLiteral("<html xmlns:x=\"urn:schemas-microsoft-com:office:excel\"><table><tr><td>42</td></tr></table></html>"));
  QGuiApplication::clipboard()->setMimeData(cell);
  EXPECT_FALSE(app_->clipboardHasAttachment());

  // Files copied in a file manager are stored as they are.
  auto* files = new QMimeData;
  files->setUrls({QUrl::fromLocalFile(write(QStringLiteral("copied.log"), uniqueBytes("log")))});
  QGuiApplication::clipboard()->setMimeData(files);
  ASSERT_TRUE(app_->clipboardHasAttachment());
  const QVariantList copied = app_->importClipboardAttachments();
  ASSERT_EQ(copied.size(), 1);
  EXPECT_EQ(copied.at(0).toMap().value("name").toString(), QStringLiteral("copied.log"));
  QGuiApplication::clipboard()->clear();
}

TEST_F(AttachmentAppTest, ProfileExportCarriesTheFilesAndImportBringsThemBack) {
  const QString id = newTask(QStringLiteral("export probe"));
  const QByteArray taskBytes = uniqueBytes("task file");
  app_->attachFilesToTask(id, urls({write(QStringLiteral("spec.pdf"), taskBytes)}));
  const QString taskAtt = task(id)->attachments.at(0).id;
  const QByteArray noteBytes = uniqueBytes("note file");
  const QVariantList noteAtt = app_->importAttachments(urls({write(QStringLiteral("note.txt"), noteBytes)}));
  const QString noteAttId = noteAtt.at(0).toMap().value("id").toString();
  const QString noteId = app_->newNote(QStringLiteral("Export note"));
  app_->setNoteBody(noteId, QStringLiteral("see ") + noteAtt.at(0).toMap().value("ref").toString());

  const QString json = app_->exportActiveProfileJson();
  const QJsonObject root = QJsonDocument::fromJson(json.toUtf8()).object();
  const QJsonArray files = root.value("attachments").toArray();
  ASSERT_EQ(files.size(), 2);

  // Another machine: none of the files are there.
  ASSERT_TRUE(store().remove(taskAtt));
  ASSERT_TRUE(store().remove(noteAttId));
  ASSERT_TRUE(app_->importProfileFromJson(json, true).isEmpty());
  EXPECT_TRUE(store().contains(taskAtt));
  EXPECT_TRUE(store().contains(noteAttId));
  QFile f(store().pathFor(taskAtt));
  ASSERT_TRUE(f.open(QIODevice::ReadOnly));
  EXPECT_EQ(f.readAll(), taskBytes);
  // The import is a profile beside the exported one, so its copy of the task
  // has an id of its own (PLAT-9): find it by what it carries.
  const Task* imported = nullptr;
  for(const Task& t : app_->tasks()->items()) {
    if(t.title == QStringLiteral("export probe") && !t.attachments.isEmpty() && t.attachments.at(0).id == taskAtt) {
      imported = &t;
    }
  }
  ASSERT_NE(imported, nullptr);
  EXPECT_NE(imported->id, id);
  ASSERT_EQ(imported->attachments.size(), 1);
  EXPECT_EQ(imported->attachments.at(0).id, taskAtt);
  EXPECT_EQ(imported->attachments.at(0).name, QStringLiteral("spec.pdf"));
}

TEST_F(AttachmentAppTest, AMeetingIsEnoughToKeepAndTransferAFileWithItsExactLogLine) {
  const auto linked = app_->importAttachments(urls({write(QStringLiteral("ci.log"), uniqueBytes("ci"))}));
  const auto other = app_->importAttachments(urls({write(QStringLiteral("other.log"), uniqueBytes("other"))}));
  ASSERT_EQ(linked.size(), 1);
  ASSERT_EQ(other.size(), 1);
  const auto id = linked.first().toMap().value("id").toString();
  const auto foreign = other.first().toMap().value("id").toString();

  CalEvent event;
  event.id = "incident";
  event.date = QDate(2026, 12, 14);
  event.title = "Incident";
  event.profileId = app_->activeProfileId();
  event.notes = "[CI trace](attachments/" + id + "#L9C2)";
  auto peer = event;
  peer.id = "unrelated";
  peer.profileId = "other-team";
  peer.notes.replace(id, foreign);
  app_->events()->reset({event, peer});

  heap::test::confirmCleanup(*app_);
  ASSERT_TRUE(store().contains(id));
  ASSERT_TRUE(store().contains(foreign));
  auto incoming = heap::profiles::parse(app_->exportActiveProfileJson().toUtf8());
  ASSERT_TRUE(incoming.errorKey.isEmpty());
  ASSERT_EQ(incoming.events.size(), 1);
  EXPECT_EQ(incoming.events.first().notes, event.notes);
  QJsonArray modified;
  bool found = false;
  for(const auto& file : std::as_const(incoming.files)) {
    auto row = file.toObject();
    EXPECT_NE(row.value("id").toString(), foreign);
    if(row.value("id").toString() == id) {
      EXPECT_EQ(row.value("name").toString(), "CI trace");
      const auto bytes = uniqueBytes("imported trace");
      row["data"] = QString::fromLatin1(bytes.toBase64());
      row["size"] = static_cast<double>(bytes.size());
      modified.append(row);
      found = true;
    }
  }
  ASSERT_TRUE(found);
  incoming.files = modified;
  const QDir output(dir_.filePath("recovered"));
  EXPECT_TRUE(heap::profiles::unpack(incoming, output.path(), false).isEmpty());
  const auto remapped = att::Store(output.path()).ids();
  ASSERT_EQ(remapped.size(), 1);
  EXPECT_NE(remapped.first(), id);
  EXPECT_EQ(incoming.events.first().notes, "[CI trace](attachments/" + remapped.first() + "#L9C2)");
}

TEST_F(AttachmentAppTest, ImportedBytesThatDoNotMatchTheirIdAreRekeyed) {
  const QString claimed = QStringLiteral("0123456789abcdef0123456789abcdef.txt");
  QJsonObject task;
  task["id"] = QStringLiteral("REKEY-1");
  task["title"] = QStringLiteral("rekey");
  task["status"] = QStringLiteral("todo");
  task["priority"] = QStringLiteral("P2");
  task["desc"] = QStringLiteral("[f](attachments/%1)").arg(claimed);
  QJsonObject a;
  a["id"] = claimed;
  a["name"] = QStringLiteral("f.txt");
  a["size"] = 3;
  a["mime"] = QStringLiteral("text/plain");
  task["attachments"] = QJsonArray({a});
  QJsonObject profile;
  profile["id"] = QStringLiteral("rekey");
  profile["name"] = QStringLiteral("Rekey");
  profile["tasks"] = QJsonArray({task});
  const QByteArray bytes = uniqueBytes("real bytes");
  QJsonObject blob;
  blob["id"] = claimed;
  blob["name"] = QStringLiteral("../../f.txt");  // a name is never a path
  blob["data"] = QString::fromLatin1(bytes.toBase64());
  QJsonObject bad;
  bad["id"] = QStringLiteral("../../evil");
  bad["data"] = QStringLiteral("!!!not base64!!!");
  QJsonObject root;
  root["profile"] = profile;
  root["attachments"] = QJsonArray({blob, bad});
  ASSERT_TRUE(app_->importProfileFromJson(QString::fromUtf8(QJsonDocument(root).toJson()), true).isEmpty());

  // REKEY-1 unless an earlier run of this suite left one in the profile, in
  // which case the import gets the next id (PLAT-9).
  const Task* t = nullptr;
  for(const Task& x : app_->tasks()->items()) {
    if(x.title == QStringLiteral("rekey")) {
      t = &x;
    }
  }
  ASSERT_NE(t, nullptr);
  ASSERT_EQ(t->attachments.size(), 1);
  const QString real = t->attachments.at(0).id;
  EXPECT_NE(real, claimed);
  EXPECT_TRUE(store().contains(real));
  EXPECT_FALSE(store().contains(claimed));
  EXPECT_TRUE(t->desc.contains(real));
  // Nothing escaped the folder.
  EXPECT_FALSE(QFileInfo::exists(QDir(app_->attachmentsDir()).filePath(QStringLiteral("../../evil"))));
  EXPECT_FALSE(QFileInfo::exists(QDir(app_->attachmentsDir()).filePath(QStringLiteral("../../f.txt"))));
}

TEST_F(AttachmentAppTest, AnExportOverTheCapKeepsTheDataAndSaysWhatItLeftOut) {
  const QString id = newTask(QStringLiteral("cap probe"));
  QByteArray big(static_cast<int>(att::kMaxExportBytes) + 1024, 'z');
  big.append(uniqueBytes());
  app_->attachFilesToTask(id, urls({write(QStringLiteral("big.bin"), big)}));
  ASSERT_EQ(task(id)->attachments.size(), 1);
  QStringList warnings;
  QObject::connect(app_.get(), &AppController::toast, [&](const QString& m, const QString& kind) {
    if(kind == QStringLiteral("warning")) {
      warnings << m;
    }
  });
  const QJsonObject root = QJsonDocument::fromJson(app_->exportActiveProfileJson().toUtf8()).object();
  EXPECT_FALSE(root.contains(QStringLiteral("attachments")));
  EXPECT_EQ(root.value("attachmentsOmitted").toInt(), 1);
  EXPECT_EQ(warnings.size(), 1);
  // The task still says which file it had.
  bool found = false;
  for(const QJsonValue& v : root.value("profile").toObject().value("tasks").toArray()) {
    if(v.toObject().value("id").toString() == id) {
      found = v.toObject().value("attachments").toArray().size() == 1;
    }
  }
  EXPECT_TRUE(found);
}

TEST_F(AttachmentAppTest, AStandaloneMarkdownExportCarriesAttachmentsWithoutOverwritingOtherFiles) {
  const QByteArray bytes = uniqueBytes("standalone table");
  const QVariantList stored = app_->importAttachments(urls({write(QStringLiteral("src/table.csv"), bytes)}));
  ASSERT_EQ(stored.size(), 1);
  const QString attId = stored.at(0).toMap().value("id").toString();
  const QString noteId = app_->newNote(QStringLiteral("Table"));
  app_->setNoteBody(noteId, stored.at(0).toMap().value("ref").toString());
  QDir().mkpath(dir_.path() + QStringLiteral("/out"));
  const QUrl url = QUrl::fromLocalFile(dir_.path() + QStringLiteral("/out/Readme.md"));
  ASSERT_TRUE(app_->exportNoteToFile(noteId, url));
  EXPECT_TRUE(app_->exportNoteToFile(noteId, url));
  const QString dest = dir_.path() + QStringLiteral("/out/attachments/") + attId;
  QFile copy(dest);
  ASSERT_TRUE(copy.open(QIODevice::ReadOnly));
  EXPECT_EQ(copy.readAll(), bytes);
  copy.close();
  ASSERT_TRUE(copy.open(QIODevice::WriteOnly));
  copy.write("user file");
  copy.close();
  EXPECT_FALSE(app_->exportNoteToFile(noteId, url));
  ASSERT_TRUE(copy.open(QIODevice::ReadOnly));
  EXPECT_EQ(copy.readAll(), QByteArray("user file"));
}

TEST_F(AttachmentAppTest, TheNotesFolderCarriesItsFilesBothWays) {
  const QByteArray bytes = uniqueBytes("vault image");
  const QVariantList stored = app_->importAttachments(urls({write(QStringLiteral("src/pic.png"), bytes)}));
  const QString attId = stored.at(0).toMap().value("id").toString();
  const QString noteId = app_->newNote(QStringLiteral("Vault note"));
  app_->setNoteBody(noteId, QStringLiteral("look: ") + stored.at(0).toMap().value("ref").toString());

  QDir().mkpath(dir_.path() + QStringLiteral("/out"));
  const QVariantMap r = app_->exportNotesFolder(QUrl::fromLocalFile(dir_.path() + QStringLiteral("/out")), QStringLiteral("vault"));
  ASSERT_FALSE(r.contains("error"));
  EXPECT_EQ(r.value("attachments").toInt(), 1);
  const QString copy = dir_.path() + QStringLiteral("/out/vault/attachments/") + attId;
  ASSERT_TRUE(QFileInfo::exists(copy));
  EXPECT_TRUE(QFileInfo(copy).isWritable()) << "the exported copy belongs to the user";

  // Somewhere else: the store is empty, the folder brings the file back.
  app_->notes()->reset({});
  app_->setNotesState(QString());
  ASSERT_TRUE(store().remove(attId));
  const QVariantMap in = app_->importNotesFolder(QUrl::fromLocalFile(dir_.path() + QStringLiteral("/out/vault")));
  ASSERT_FALSE(in.contains("error"));
  EXPECT_EQ(in.value("attachments").toInt(), 1);
  EXPECT_TRUE(store().contains(attId));
  ASSERT_EQ(app_->notes()->rowCount(), 1);
  EXPECT_TRUE(app_->notes()->items().at(0).body.contains(QStringLiteral("attachments/") + attId));
}

// KNOW-10 (audit 2026-09-30): a note in a subfolder links its files relative
// to itself, so the export opens with pictures in any other editor, and the
// folder still comes back into heap unchanged.
TEST_F(AttachmentAppTest, Know10_ANoteInASubfolderLinksUpToTheAttachments) {
  const QByteArray bytes = uniqueBytes("nested vault image");
  const QVariantList stored = app_->importAttachments(urls({write(QStringLiteral("src/up.png"), bytes)}));
  const QString attId = stored.at(0).toMap().value("id").toString();
  const QString ref = stored.at(0).toMap().value("ref").toString();
  const QString rootNote = app_->newNote(QStringLiteral("Root"));
  app_->setNoteBody(rootNote, QStringLiteral("top ") + ref);
  const QString nested = app_->newNote(QStringLiteral("Relative"), QStringLiteral("team/deep"));
  app_->setNoteBody(nested, QStringLiteral("nested ") + ref + QStringLiteral("\nmentioned: attachments/") + attId);

  QDir().mkpath(dir_.path() + QStringLiteral("/out"));
  const QVariantMap r = app_->exportNotesFolder(QUrl::fromLocalFile(dir_.path() + QStringLiteral("/out")), QStringLiteral("vault"));
  ASSERT_FALSE(r.contains("error"));
  const QString vault = dir_.path() + QStringLiteral("/out/vault/");
  const auto read = [](const QString& p) {
    QFile f(p);
    return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
  };
  const QString top = read(vault + QStringLiteral("Root.md"));
  const QString deep = read(vault + QStringLiteral("team/deep/Relative.md"));
  EXPECT_TRUE(top.contains(QStringLiteral("](attachments/") + attId + QLatin1Char(')'))) << top.toStdString();
  EXPECT_TRUE(deep.contains(QStringLiteral("](../../attachments/") + attId + QLatin1Char(')'))) << deep.toStdString();
  // Text that is not a link is not a path; it stays as written.
  EXPECT_TRUE(deep.contains(QStringLiteral("mentioned: attachments/") + attId)) << deep.toStdString();
  // Relative to the file, the link names the exported copy.
  EXPECT_TRUE(QFileInfo::exists(vault + QStringLiteral("team/deep/../../attachments/") + attId));

  // Imported back over the same notes: nothing changed on either side.
  const QVariantMap again = app_->importNotesFolder(QUrl::fromLocalFile(vault));
  EXPECT_EQ(again.value("unchanged").toInt(), 2) << again.value("conflicts").toInt();
  EXPECT_EQ(app_->noteBody(nested), QStringLiteral("nested ") + ref + QStringLiteral("\nmentioned: attachments/") + attId);
}

TEST_F(AttachmentAppTest, AnotherEditorsVaultLinksBecomeAttachments) {
  const QByteArray img = uniqueBytes("obsidian image");
  write(QStringLiteral("vault/assets/shot 1.png"), img);
  write(QStringLiteral("vault/outside-target.txt"), "x");
  write(QStringLiteral("elsewhere/secret.txt"), uniqueBytes("secret"));
  write(QStringLiteral("vault/team/Plan.md"),
        "![shot](../assets/shot%201.png)\n\n[other](Other.md) [out](../../elsewhere/secret.txt) [web](https://example.com/a.png)\n");
  const QVariantMap preview = app_->previewNotesFolder(QUrl::fromLocalFile(dir_.path() + QStringLiteral("/vault")));
  EXPECT_EQ(preview.value("attachments").toInt(), 1);
  EXPECT_TRUE(store().ids().isEmpty()) << "a preview stores nothing";

  app_->importNotesFolder(QUrl::fromLocalFile(dir_.path() + QStringLiteral("/vault")));
  ASSERT_EQ(app_->notes()->rowCount(), 1);
  const QString body = app_->notes()->items().at(0).body;
  const QStringList refs = att::refsIn(body);
  ASSERT_EQ(refs.size(), 1) << body.toStdString();
  EXPECT_TRUE(refs.at(0).endsWith(QStringLiteral(".png")));
  EXPECT_TRUE(store().contains(refs.at(0)));
  // Other notes, the web and anything outside the folder are left as written.
  EXPECT_TRUE(body.contains(QStringLiteral("(Other.md)")));
  EXPECT_TRUE(body.contains(QStringLiteral("(../../elsewhere/secret.txt)")));
  EXPECT_TRUE(body.contains(QStringLiteral("(https://example.com/a.png)")));
  EXPECT_EQ(store().ids().size(), 1);
}

TEST_F(AttachmentAppTest, CleanupDeletesOnlyWhatNothingPointsAt) {
  const QString id = newTask(QStringLiteral("cleanup probe"));
  const QString kept = write(QStringLiteral("kept.txt"), uniqueBytes("kept"));
  const QString detached = write(QStringLiteral("detached.txt"), uniqueBytes("detached"));
  const QString inNote = write(QStringLiteral("in-note.txt"), uniqueBytes("note"));
  app_->attachFilesToTask(id, urls({kept, detached}));
  const QString detachedId = task(id)->attachments.at(1).id;
  const QVariantList noteAtt = app_->importAttachments(urls({inNote}));
  const QString noteId = app_->newNote(QStringLiteral("Cleanup note"));
  app_->setNoteBody(noteId, noteAtt.at(0).toMap().value("ref").toString());
  const QVariantList orphan = app_->importAttachments(urls({write(QStringLiteral("orphan.bin"), uniqueBytes("orphan"))}));
  const QString orphanId = orphan.at(0).toMap().value("id").toString();

  app_->removeTaskAttachment(id, detachedId);
  // Undo can still bring the detached file back, so it is in use.
  QVariantMap unused = heap::test::inspectAttachments(*app_);
  EXPECT_EQ(unused.value("count").toInt(), 1);
  EXPECT_EQ(static_cast<qint64>(unused.value("bytes").toDouble()), store().sizeOf(orphanId));

  app_->clearPendingUndo();
  unused = heap::test::inspectAttachments(*app_);
  EXPECT_EQ(unused.value("count").toInt(), 2);
  const QVariantMap done = heap::test::confirmCleanup(*app_);
  EXPECT_EQ(done.value("count").toInt(), 2);
  EXPECT_FALSE(store().contains(orphanId));
  EXPECT_FALSE(store().contains(detachedId));
  EXPECT_TRUE(store().contains(task(id)->attachments.at(0).id));
  EXPECT_TRUE(store().contains(noteAtt.at(0).toMap().value("id").toString()));
  EXPECT_EQ(heap::test::inspectAttachments(*app_).value("count").toInt(), 0);
}

TEST_F(AttachmentAppTest, AFileHeldOnlyByTimeMachineSurvivesCleanupAndAnItemRestore) {
  const auto id = newTask(QStringLiteral("reproduce the outage"));
  const auto file = write(QStringLiteral("trace.log"), uniqueBytes("incident"));
  ASSERT_EQ(app_->attachFilesToTask(id, urls({file})), 1);
  const auto attachment = task(id)->attachments.first().id;
  const auto profile = app_->activeProfileId();
  const auto name = app_->takeSnapshotNow(QStringLiteral("manual"));
  ASSERT_FALSE(name.isEmpty());
  app_->deleteTask(id);
  app_->flushSave();
  app_.reset();
  const QDir backups(dir_.filePath(QStringLiteral("state/backups")));
  for(const auto& copy : backups.entryList({QStringLiteral("state-*.json")}, QDir::Files)) {
    ASSERT_TRUE(QFile::remove(backups.filePath(copy)));
  }
  const QDir history(dir_.filePath(QStringLiteral("state/history")));
  for(const auto& copy : history.entryList({QStringLiteral("state-*.json.z")}, QDir::Files)) {
    if(copy != name) {
      ASSERT_TRUE(QFile::remove(history.filePath(copy)));
    }
  }
  ASSERT_TRUE(heap::history::read(history.filePath(name)).contains(attachment.toUtf8()));
  app_ = std::make_unique<AppController>();
  ASSERT_EQ(task(id), nullptr);
  app_->clearPendingUndo();
  const auto orphan = app_->importAttachments(urls({write(QStringLiteral("unused.bin"), uniqueBytes())}));
  const auto extra = orphan.first().toMap().value("id").toString();
  ASSERT_TRUE(store().contains(extra));
  EXPECT_EQ(heap::test::confirmCleanup(*app_).value("removed").toInt(), 1);
  EXPECT_FALSE(store().contains(extra));
  ASSERT_TRUE(store().contains(attachment));
  ASSERT_TRUE(app_->restoreSnapshotItem(name, "task", profile, id));
  ASSERT_NE(task(id), nullptr);
  ASSERT_EQ(task(id)->attachments.size(), 1);
  EXPECT_EQ(task(id)->attachments.first().id, attachment);
  EXPECT_FALSE(app_->attachmentUrl(attachment).isEmpty());
}

TEST_F(AttachmentAppTest, ChangingProfileInvalidatesAttachmentCleanupApproval) {
  const auto original = app_->activeProfileId();
  const auto other = app_->createProfile(QStringLiteral("Other"));
  app_->setActiveProfileId(original);
  ASSERT_NE(original, other);
  const auto file = app_->importAttachments(urls({write("a.txt", uniqueBytes("approval"))}));
  ASSERT_EQ(file.size(), 1);
  const auto id = file.first().toMap().value("id").toString();
  const auto review = heap::test::inspectAttachments(*app_).value("review").toString();
  ASSERT_FALSE(review.isEmpty());
  app_->setActiveProfileId(other);
  EXPECT_FALSE(app_->cleanUpUnusedAttachments(review));
  EXPECT_TRUE(store().contains(id));

  const auto next = heap::test::inspectAttachments(*app_).value("review").toString();
  ASSERT_FALSE(next.isEmpty());
  ASSERT_TRUE(app_->cleanUpUnusedAttachments(next));
  app_->setActiveProfileId(original);
  const auto result = heap::test::awaitCleanup(*app_);
  EXPECT_FALSE(result.value("error").toString().isEmpty());
  EXPECT_TRUE(store().contains(id));
}

TEST_F(AttachmentAppTest, AReviewCannotDeleteAnUnseenFileOrOutliveANewSnapshot) {
  const auto initial = app_->importAttachments(urls({write("a.txt", uniqueBytes("first")), write("b.txt", uniqueBytes("second"))}));
  ASSERT_EQ(initial.size(), 2);
  const auto protectedId = initial.first().toMap().value("id").toString();
  const auto removeId = initial.last().toMap().value("id").toString();
  const auto old = heap::test::inspectAttachments(*app_).value("review").toString();
  const auto approval = heap::test::inspectAttachments(*app_).value("review").toString();
  EXPECT_FALSE(app_->cleanUpUnusedAttachments(old));
  const auto late = app_->importAttachments(urls({write("c.txt", uniqueBytes("later"))})).first().toMap().value("id").toString();
  const auto json = QJsonDocument(QJsonObject{{"body", "attachments/" + protectedId + "#L17"}}).toJson();
  ASSERT_FALSE(heap::history::write(app_->historyDirPath(), json, {}, QDateTime::currentDateTime()).isEmpty());
  ASSERT_TRUE(app_->cleanUpUnusedAttachments(approval));
  EXPECT_FALSE(app_->scanUnusedAttachments());
  EXPECT_FALSE(app_->cleanUpUnusedAttachments(approval));
  EXPECT_EQ(heap::test::awaitCleanup(*app_).value("removed").toInt(), 1);
  EXPECT_FALSE(app_->cleanUpUnusedAttachments(approval));
  EXPECT_TRUE(store().contains(protectedId));
  EXPECT_TRUE(store().contains(late));
  EXPECT_FALSE(store().contains(removeId));
}

TEST_F(AttachmentAppTest, ACorruptSnapshotOrBackupBlocksDestructiveCleanupAndCanBeRetried) {
  const auto initial = app_->importAttachments(urls({write("a.txt", uniqueBytes())}));
  const auto id = initial.first().toMap().value("id").toString();
  for(const auto* name : {"state/history/state-20261220-0715-manual.json.z", "state/backups/state-20261220-071500.json"}) {
    const auto approval = heap::test::inspectAttachments(*app_).value("review").toString();
    const auto path = write(QString::fromLatin1(name), QByteArray("truncated"));
    ASSERT_TRUE(app_->cleanUpUnusedAttachments(approval));
    const auto result = heap::test::awaitCleanup(*app_);
    EXPECT_TRUE(result.value("error").toString().contains(QFileInfo(path).fileName()));
    EXPECT_FALSE(result.contains("review"));
    EXPECT_TRUE(store().contains(id));
    ASSERT_TRUE(QFile::remove(path));
  }
  EXPECT_EQ(heap::test::confirmCleanup(*app_).value("removed").toInt(), 1);
  EXPECT_FALSE(store().contains(id));
}

// 2026-09-30 audit, TASKS-16: a backup holds only state.json, so the cleanup
// used to delete a file only a backup still named, and restoring that backup
// brought the attachment back broken.
TEST_F(AttachmentAppTest, Audit0930Tasks16_CleanupKeepsAFileABackupNames) {
  const QString id = newTask(QStringLiteral("backup probe"));
  app_->attachFilesToTask(id, urls({write(QStringLiteral("Shot.PNG"), uniqueBytes("shot"))}));
  const QString attId = task(id)->attachments.at(0).id;
  app_->flushSave();
  const QString backups = app_->dataDir() + QStringLiteral("/backups");
  QDir().mkpath(backups);
  ASSERT_TRUE(QFile::copy(app_->dataDir() + QStringLiteral("/state.json"), backups + QStringLiteral("/state-20260101-000000.json")));

  app_->removeTaskAttachment(id, attId);
  app_->clearPendingUndo();

  EXPECT_EQ(heap::test::inspectAttachments(*app_).value("count").toInt(), 0);
  heap::test::confirmCleanup(*app_);
  EXPECT_TRUE(store().contains(attId));
  QFile::remove(backups + QStringLiteral("/state-20260101-000000.json"));
}

// 2026-09-30 audit, KNOW-3: a link taken out of a note can come back with the
// editor's own Ctrl+Z, which the app's undo stack knows nothing about. The
// cleanup used to delete the file in between, and the link came back to
// nothing — for a pasted screenshot, the only copy there was.
TEST_F(AttachmentAppTest, Audit0930Know3_CleanupKeepsAFileUnlinkedFromTextThisSession) {
  const QVariantList added = app_->importAttachments(urls({write(QStringLiteral("plain.png"), uniqueBytes("png"))}), true);
  ASSERT_EQ(added.size(), 1);
  const QString attId = added.at(0).toMap().value("id").toString();
  const QString ref = added.at(0).toMap().value("ref").toString();
  app_->newNote(QStringLiteral("Att"));
  app_->setNotesState(QStringLiteral("# Att\n\nIntro\n\n") + ref + QStringLiteral("\n"));
  app_->setNotesState(QStringLiteral("# Att\n\nIntro\n\n"));  // the chip's Remove, an editor edit
  app_->clearPendingUndo();

  EXPECT_EQ(heap::test::inspectAttachments(*app_).value("count").toInt(), 0);
  heap::test::confirmCleanup(*app_);
  EXPECT_TRUE(store().contains(attId));
  // What the editor's Ctrl+Z puts back still finds its file.
  app_->setNotesState(QStringLiteral("# Att\n\nIntro\n\n") + ref + QStringLiteral("\n"));
  EXPECT_FALSE(app_->attachmentUrl(attId).isEmpty());
  const QVariantList chips = app_->markdownAttachments(app_->notesState());
  ASSERT_EQ(chips.size(), 1);
  EXPECT_TRUE(chips.at(0).toMap().value("exists").toBool());
}

// Linked and unlinked before the editor handed its text over: the app never
// saw the link, but the file was stored for the text, so it is kept as well.
TEST_F(AttachmentAppTest, Audit0930Know3_AFileStoredForTextIsKeptEvenIfTheLinkNeverArrived) {
  const QVariantList added = app_->importAttachments(urls({write(QStringLiteral("quick.png"), uniqueBytes("quick"))}), true);
  ASSERT_EQ(added.size(), 1);
  const QString attId = added.at(0).toMap().value("id").toString();
  heap::test::confirmCleanup(*app_);
  EXPECT_TRUE(store().contains(attId));
}

// The next start has no editor history to protect: such a file is cleaned up
// then, like any other orphan.
TEST_F(AttachmentAppTest, Audit0930Know3_TheNextSessionCleansItUp) {
  const QVariantList added = app_->importAttachments(urls({write(QStringLiteral("later.png"), uniqueBytes("later"))}), true);
  ASSERT_EQ(added.size(), 1);
  const QString attId = added.at(0).toMap().value("id").toString();
  const QString ref = added.at(0).toMap().value("ref").toString();
  app_->newNote(QStringLiteral("Later"));
  app_->setNotesState(QStringLiteral("# Later\n\n") + ref + QStringLiteral("\n"));
  app_->setNotesState(QStringLiteral("# Later\n\n"));
  app_->flushSave();
  app_.reset();

  app_ = std::make_unique<AppController>();
  app_->clearPendingUndo();
  ASSERT_TRUE(store().contains(attId));
  const QVariantMap done = heap::test::confirmCleanup(*app_);
  EXPECT_FALSE(store().contains(attId)) << "count " << done.value("count").toInt();
}

}  // namespace

int main(int argc, char** argv) {
  QStandardPaths::setTestModeEnabled(true);
  qputenv("QT_QPA_PLATFORM", "offscreen");
  QApplication app(argc, argv);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
