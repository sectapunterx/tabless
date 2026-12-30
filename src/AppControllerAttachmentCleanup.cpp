// Attachment cleanup is a review, followed by a fresh validation of the
// approved files. Both passes decode Time Machine snapshots off the UI thread.
#include "AppController.h"
#include "ProfileTransfer.h"

#include "integrations/TrackerImages.h"
#include "storage/AsyncSaver.h"
#include "storage/Attachments.h"
#include "storage/Snapshots.h"

#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QThread>
#include <QTimer>
#include <QUuid>

#include <memory>
#include <utility>

namespace att = heap::attachments;

namespace {

struct Stamp {
  qint64 size = -1;
  QDateTime modified;
  QDateTime changed;

  bool operator==(const Stamp&) const = default;
};

Stamp stamp(const QFileInfo& info) {
  return {info.size(), info.lastModified(), info.metadataChangeTime()};
}

using Files = QMap<QString, Stamp>;

// One pass over decoded strings, including older schemas and references
// inside serialized Markdown or JSON. Never test every id against every file.
void keepReferences(const QJsonValue& value, Files& candidates) {
  if(candidates.isEmpty()) {
    return;
  }
  if(value.isString()) {
    const auto text = value.toString();
    if(text.size() < 32) {
      return;
    }
    static const QRegularExpression id(QStringLiteral("[0-9a-f]{32}(?:\\.[a-z0-9]{1,12})?"));
    auto matches = id.globalMatch(text);
    while(matches.hasNext()) {
      const auto match = matches.next().captured();
      candidates.remove(match);
      // A suffix can be punctuation or the start of some other text.
      if(match.size() > 32) {
        candidates.remove(match.left(32));
      }
    }
  } else if(value.isObject()) {
    const auto object = value.toObject();
    for(auto it = object.constBegin(); it != object.constEnd(); ++it) {
      keepReferences(it.value(), candidates);
    }
  } else if(value.isArray()) {
    for(const auto& item : value.toArray()) {
      keepReferences(item, candidates);
    }
  }
}

struct RecoveryFiles {
  QString state;
  QString backups;
  QString history;

  Files list(QString& unreadable) const {
    Files result;
    const auto add = [&](const QFileInfo& file) {
      if(file.isSymLink() || !file.isFile() || !file.isReadable()) {
        unreadable = file.fileName();
        return;
      }
      result.insert(file.filePath(), stamp(file));
    };
    const QFileInfo current(state);
    if(current.exists() || current.isSymLink()) {
      add(current);
    }
    const auto append = [&](const QString& path, const QString& filter) {
      const QDir folder(path);
      if(!QFileInfo::exists(path)) {
        return;
      }
      if(!folder.exists() || !folder.isReadable() || QFileInfo(path).isSymLink()) {
        unreadable = folder.dirName();
        return;
      }
      const auto entries = folder.entryInfoList({filter}, QDir::Files | QDir::Hidden | QDir::System);
      for(const auto& file : entries) {
        add(file);
      }
    };
    append(backups, QStringLiteral("state-*.json"));
    append(history, QStringLiteral("state-*.json.z"));
    return result;
  }

  static bool protect(const QString& path, Files& candidates) {
    QByteArray bytes;
    if(path.endsWith(QLatin1String(".json.z"))) {
      bytes = heap::history::read(path);
    } else {
      QFile file(path);
      if(!file.open(QIODevice::ReadOnly)) {
        return false;
      }
      bytes = file.readAll();
      if(file.error() != QFileDevice::NoError) {
        return false;
      }
    }
    const auto document = QJsonDocument::fromJson(bytes);
    if(!document.isObject()) {
      return false;
    }
    keepReferences(document.object(), candidates);
    return true;
  }
};

QVariantMap summary(int count, qint64 bytes, bool ru) {
  return {{"busy", false}, {"count", count}, {"bytes", static_cast<double>(bytes)}, {"sizeText", att::formatSize(bytes, ru)}};
}

}  // namespace

struct AppController::AttachmentReview {
  QString token;
  QString owner;
  QString directory;
  Files files;
  qint64 bytes = 0;

  bool matches(const AppController& app) const {
    return owner == app.m_activeProfileId && directory == app.attachmentsDir();
  }
};

struct AppController::AttachmentScan {
  const std::shared_ptr<const AttachmentReview> approved;
  const int attempt;
  const QString directory;
  const RecoveryFiles recovery;
  const QString owner;
  const QVector<Profile> profiles;
  const QVector<::Task> tasks;
  const QVector<Note> notes;
  const QVector<DocPage> pages;
  const QVector<CalEvent> events;
  const QString notesState;
  const QString docsState;
  const heap::undo::UndoStack undo;
  const QHash<QString, heap::undo::UndoStack> parkedUndo;
  const QHash<QString, QString> pictures;
  const QSet<QString> linked;

  Files archives;
  QString unreadable;
  std::shared_ptr<AttachmentReview> review = std::make_shared<AttachmentReview>();
  int removed = 0;
  qint64 freed = 0;
  int failed = 0;

  AttachmentScan(const AppController& app, std::shared_ptr<const AttachmentReview> confirmation, int retry) :
      approved(std::move(confirmation)),
      attempt(retry),
      directory(app.attachmentsDir()),
      recovery{app.stateFilePath(), app.backupDirPath(), app.historyDirPath()},
      owner(app.m_activeProfileId),
      profiles(app.m_profiles),
      tasks(app.m_tasks.items()),
      notes(app.m_notes.items()),
      pages(app.m_docPages.items()),
      events(app.m_events.items()),
      notesState(app.m_notesState),
      docsState(app.m_docsState),
      undo(app.m_undo),
      parkedUndo(app.m_parkedUndo),
      pictures(app.m_trackerImageIds),
      linked(app.m_attachmentsLinkedThisSession) {
  }

  QSet<QString> referencedIds() const;

  void run() {
    const att::Store store(directory);
    const auto files = store.ids();
    if(files.isEmpty()) {
      return;
    }
    const auto used = referencedIds();
    for(const auto& id : files) {
      if(used.contains(id)) {
        continue;
      }
      const auto version = stamp(QFileInfo(store.pathFor(id)));
      if(!approved || approved->files.value(id) == version) {
        review->files.insert(id, version);
      }
    }
    if(review->files.isEmpty()) {
      return;
    }
    archives = recovery.list(unreadable);
    for(auto it = archives.cbegin(); it != archives.cend() && !review->files.isEmpty(); ++it) {
      if(!RecoveryFiles::protect(it.key(), review->files)) {
        unreadable = QFileInfo(it.key()).fileName();
        return;
      }
    }
    for(const auto& version : std::as_const(review->files)) {
      review->bytes += version.size;
    }
  }

  bool stillCurrent(const AppController& app) const {
    if(review->files.isEmpty()) {
      return true;
    }
    QString error;
    return app.m_activeProfileId == owner && app.attachmentsDir() == directory && !app.m_saveBlocked && !app.m_loading &&
           app.m_storageState != QLatin1String("writeFailed") && (!app.m_saver || !app.m_saver->busy()) && !app.m_attachmentImportBusy &&
           !app.m_terminalCaptureBusy && !app.m_workspaceFileBusy && (!app.m_profileTransfer || !app.m_profileTransfer->busy()) &&
           profiles.isSharedWith(app.m_profiles) && tasks.isSharedWith(app.m_tasks.items()) && notes.isSharedWith(app.m_notes.items()) &&
           pages.isSharedWith(app.m_docPages.items()) && events.isSharedWith(app.m_events.items()) && notesState == app.m_notesState &&
           docsState == app.m_docsState && undo.sharesEntries(app.m_undo) && parkedUndo.isSharedWith(app.m_parkedUndo) &&
           pictures.isSharedWith(app.m_trackerImageIds) && linked == app.m_attachmentsLinkedThisSession &&
           archives == recovery.list(error) && error.isEmpty();
  }
};

QSet<QString> AppController::AttachmentScan::referencedIds() const {
  QSet<QString> ids = linked;
  for(const Profile& p : profiles) {
    if(p.id != owner) {
      att::collectProfileRefs(p, &ids);
    }
  }
  // The active profile lives in the models, which are ahead of its snapshot.
  for(const ::Task& t : tasks) {
    att::collectTaskRefs(t, &ids);
  }
  // A ticket's pictures fetched from its tracker (dogfood 2026-10-20), while
  // the ticket is here and still has the file.
  const auto keepPictures = [this, &ids](const QString& profile, const QVector<::Task>& tickets) {
    for(const ::Task& t : tickets) {
      if(t.externalProvider.isEmpty()) {
        continue;
      }
      for(const heap::integrations::TrackerAttachment& f : heap::integrations::trackerAttachments(t.externalMeta.details)) {
        // Keep legacy files while referenced, but never display an
        // unscoped image as belonging to a newly selected account.
        for(const auto& key : {trackerAssetKey(profile, t, f.id), t.externalProvider + QChar('\n') + f.id}) {
          const auto local = pictures.value(key);
          if(!local.isEmpty()) {
            ids.insert(local);
          }
        }
      }
    }
  };
  keepPictures(owner, tasks);
  for(const auto& p : profiles) {
    if(p.id != owner) {
      keepPictures(p.id, p.tasks);
    }
  }
  // Comment authors' pictures (dogfood 2026-10-23): a few kilobytes each,
  // kept while they are known, so the cleanup does not make them fetched
  // again.
  const QString avatarMark = QStringLiteral("\navatar\n");
  for(auto it = pictures.constBegin(); it != pictures.constEnd(); ++it) {
    if(it.key().contains(avatarMark)) {
      ids.insert(it.value());
    }
  }
  for(const Note& n : notes) {
    att::collectTextRefs(n.body, &ids);
  }
  for(const DocPage& d : pages) {
    att::collectTextRefs(d.body, &ids);
  }
  for(const CalEvent& event : events) {
    att::collectTextRefs(event.notes, &ids);
  }
  att::collectTextRefs(notesState, &ids);
  att::collectTextRefs(docsState, &ids);
  // Undo and redo can bring back anything they hold, the other profiles'
  // parked stacks included (A3-14).
  const auto collectEntry = [&](const heap::undo::Entry& e) {
    for(const auto& x : e.tasks) {
      att::collectTaskRefs(x.before, &ids);
      att::collectTaskRefs(x.after, &ids);
    }
    for(const auto& x : e.events) {
      att::collectTextRefs(x.before.notes, &ids);
      att::collectTextRefs(x.after.notes, &ids);
    }
    for(const auto& event : e.capturedEvents) {
      att::collectTextRefs(event.notes, &ids);
    }
    for(const auto& captured : e.capturedTasks) {
      for(const auto& task : captured) {
        att::collectTaskRefs(task, &ids);
      }
    }
    for(const auto& x : e.notes) {
      att::collectTextRefs(x.before.body, &ids);
      att::collectTextRefs(x.after.body, &ids);
    }
    for(const auto& x : e.docPages) {
      att::collectTextRefs(x.before.body, &ids);
      att::collectTextRefs(x.after.body, &ids);
    }
    att::collectTextRefs(e.docsStateBefore, &ids);
    att::collectTextRefs(e.docsStateAfter, &ids);
    if(e.profileRemoved) {
      att::collectProfileRefs(e.profile, &ids);
    }
  };
  undo.forEachEntry(collectEntry);
  for(const heap::undo::UndoStack& parked : std::as_const(parkedUndo)) {
    parked.forEachEntry(collectEntry);
  }
  return ids;
}

bool AppController::scanUnusedAttachments() {
  if(m_attachmentCleanup.value("busy").toBool()) {
    return false;
  }
  startAttachmentScan({}, 0);
  return true;
}

bool AppController::cleanUpUnusedAttachments(const QString& review) {
  if(m_attachmentCleanup.value("busy").toBool() || !m_attachmentReview || review.isEmpty() || m_attachmentReview->token != review ||
     !m_attachmentReview->matches(*this)) {
    return false;
  }
  const auto approved = m_attachmentReview;
  startAttachmentScan(approved, 0);
  return true;
}

void AppController::startAttachmentScan(const std::shared_ptr<const AttachmentReview>& approved, int attempt) {
  if(attempt == 0) {
    m_attachmentReview.reset();
    m_attachmentCleanup = {{"busy", true}, {"removing", static_cast<bool>(approved)}};
    emit attachmentCleanupChanged();
  }
  if(approved) {
    // An editor may still have the only reference in its debounce timer.
    emit flushEditorsRequested();
    syncActiveNoteBody();
    // A profile may change while flushing an editor or between retries.
    if(!approved->matches(*this)) {
      m_attachmentCleanup = {{"busy", false}, {"error", tr_("att.cleanup.changed")}};
      emit attachmentCleanupChanged();
      return;
    }
  }
  loadTrackerImages();
  const auto scan = std::make_shared<AttachmentScan>(*this, approved, attempt);
  auto* worker = QThread::create([scan] {
    scan->run();
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, scan] {
    finishAttachmentScan(scan);
  });
  worker->start(QThread::LowPriority);
}

void AppController::finishAttachmentScan(const std::shared_ptr<AttachmentScan>& scan) {
  const bool ru = m_language == QStringLiteral("ru");
  auto& review = *scan->review;
  if(!scan->unreadable.isEmpty()) {
    m_attachmentCleanup = {{"busy", false}, {"error", tr_("att.cleanup.unreadable").arg(scan->unreadable)}};
  } else if(!scan->stillCurrent(*this)) {
    // Let an ordinary in-flight save settle. Never retry a partial removal
    // silently, or start a second deletion after a new review.
    // Opening Settings can overlap a debounced save and its history write.
    // Back off on read-only previews. A changed owner invalidates the grant.
    const int retries = scan->approved ? 2 : 3;
    if(scan->attempt < retries && scan->removed == 0 && scan->failed == 0 && (!scan->approved || scan->approved->matches(*this))) {
      QTimer::singleShot(150 * (scan->attempt + 1), this, [this, scan] {
        startAttachmentScan(scan->approved, scan->attempt + 1);
      });
      return;
    }
    m_attachmentCleanup = {{"busy", false}, {"error", tr_("att.cleanup.changed")}, {"removed", scan->removed}};
  } else if(!scan->approved) {
    m_attachmentCleanup = summary(static_cast<int>(review.files.size()), review.bytes, ru);
    if(!review.files.isEmpty()) {
      review.owner = scan->owner;
      review.directory = scan->directory;
      review.token = QUuid::createUuid().toString(QUuid::WithoutBraces);
      m_attachmentCleanup.insert(QStringLiteral("review"), review.token);
      m_attachmentReview = scan->review;
    }
  } else {
    // The models cannot change inside a batch. Yield between short batches
    // and repeat the guards, including the recovery-file manifest, each time.
    const att::Store store(scan->directory);
    QElapsedTimer elapsed;
    elapsed.start();
    while(!review.files.isEmpty()) {
      auto it = review.files.begin();
      const auto version = it.value();
      if(stamp(QFileInfo(store.pathFor(it.key()))) == version && store.remove(it.key())) {
        ++scan->removed;
        scan->freed += version.size;
      } else {
        ++scan->failed;
      }
      review.files.erase(it);
      if(!review.files.isEmpty() && elapsed.elapsed() >= 4) {
        QTimer::singleShot(0, this, [this, scan] {
          finishAttachmentScan(scan);
        });
        return;
      }
    }
    m_attachmentCleanup = summary(scan->removed, scan->freed, ru);
    m_attachmentCleanup.insert(QStringLiteral("removed"), scan->removed);
    if(scan->failed > 0) {
      m_attachmentCleanup.insert(QStringLiteral("error"), tr_("att.cleanup.incomplete").arg(scan->removed).arg(scan->failed));
    } else {
      emit toast(scan->removed > 0 ? attText("cleanup.done").arg(scan->removed).arg(m_attachmentCleanup.value("sizeText").toString())
                                   : attText("cleanup.none"));
    }
  }
  emit attachmentCleanupChanged();
}
