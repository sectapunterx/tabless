// An imported file stays an independent snapshot unless the user enables
// observation for that exact file, on this device. No event writes to disk.
// Writing is a separate, reviewed operation with an atomic local backup.
#include "AppController.h"

#include "notes/MdVault.h"
#include "notes/NoteId.h"
#include "notes/VaultReview.h"
#include "storage/Attachments.h"

#include <QCryptographicHash>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QFutureWatcher>
#include <QMultiHash>
#include <QPromise>
#include <QRegularExpression>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QSettings>
#include <QStringDecoder>
#include <QThread>
#include <QThreadPool>
#include <QUuid>

#include <algorithm>
#include <atomic>
#include <utility>

namespace heap::notes {
namespace {

QString opaqueKey(const QString& profile, const QString& id) {
  return QString::fromLatin1(QCryptographicHash::hash((profile + QChar(0) + id).toUtf8(), QCryptographicHash::Sha256).toHex());
}

bool safeRelative(const QString& path) {
  const QString suffix = QFileInfo(path).suffix().toLower();
  return !path.isEmpty() && !QDir::isAbsolutePath(path) && !path.contains(QLatin1Char(':')) && !path.contains(QLatin1Char('\\')) &&
         QDir::cleanPath(path) == path && !path.startsWith(QLatin1String("../")) && !isIgnoredPath(path) &&
         (suffix == QLatin1String("md") || suffix == QLatin1String("markdown"));
}

bool accessible(const QString& root, const QString& relative) {
  if(!safeRelative(relative) || root.isEmpty() || QFileInfo(root).canonicalFilePath() != root) {
    return false;
  }
  QString next = root;
  for(const QString& part : relative.split(QLatin1Char('/'))) {
    next = QDir(next).filePath(part);
    const QFileInfo info(next);
    if(!info.exists() || info.isSymLink() || info.isJunction() || info.canonicalFilePath() != next) {
      return false;
    }
  }
  return QFileInfo(next).isFile();
}

QByteArray readSource(const QString& file, bool* ok) {
  QFile in(file);
  *ok = false;
  if(!in.open(QIODevice::ReadOnly)) {
    return {};
  }
  const QByteArray bytes = in.read(kMaxVaultFileBytes + 1);
  *ok = in.error() == QFileDevice::NoError && bytes.size() <= kMaxVaultFileBytes;
  return bytes;
}

bool saveBytes(const QString& file, const QByteArray& bytes) {
  QSaveFile out(file);
  return out.open(QIODevice::WriteOnly) && out.write(bytes) == bytes.size() && out.commit();
}

// A normal edit must not serialise another editor's YAML, change aliases
// or add internal IDs. Update only explicitly changed simple metadata.
bool updateField(QString& header, const QString& key, const QString& value) {
  if(header.isEmpty()) {
    header = QStringLiteral("---\n---\n\n");
  }
  QStringList lines = header.split(QLatin1Char('\n'));
  const QRegularExpression field(QStringLiteral("^%1[ \\t]*:").arg(key), QRegularExpression::CaseInsensitiveOption);
  int found = -1;
  for(int i = 1; i < lines.size(); ++i) {
    if(!field.match(lines.at(i)).hasMatch()) {
      continue;
    }
    if(found >= 0) {
      return false;
    }
    const auto rest = lines.at(i).section(QLatin1Char(':'), 1).trimmed();
    if(rest.startsWith(QLatin1Char('|')) || rest.startsWith(QLatin1Char('>')) || rest.contains(QStringLiteral(" #"))) {
      return false;
    }
    found = i;
  }
  const QString line = key + QStringLiteral(": ") + value;
  if(found >= 0) {
    lines[found] = line;
  } else {
    lines.insert(1, line);
  }
  header = lines.join(QLatin1Char('\n'));
  return true;
}

struct FileReview {
  QString request;
  QString action;
  QString profile;
  Note local;
  QString root;
  QString chosenRoot;
  QString relative;
  QString storePath;
  QString backupDir;
  QByteArray expected;
  bool ru = false;

  QByteArray digest;
  QString state;
  Note disk;
  QString backup;
  QStringList warnings;
  VaultReview comparison;
  int additions = 0;

  QString path() const {
    return QDir(root).filePath(relative);
  }

  QVariantMap summary() const {
    return {{"state", state},
            {"path", QDir::toNativeSeparators(path())},
            {"comparison", comparison.page()},
            {"attachments", additions},
            {"warnings", warnings},
            {"backup", QDir::toNativeSeparators(backup)}};
  }

  // Compare authored fields when the source must be loaded. Skip timestamps
  // and generated IDs, which change even if the user's document did not.
  void compareNotes() {
    if(action != QLatin1String("inspect")) {
      return;
    }
    if(local.title == disk.title && local.folder == disk.folder && local.pinned == disk.pinned && local.frontmatter == disk.frontmatter) {
      comparison.build(disk.body, local.body);
      return;
    }
    const auto text = [](Note note) {
      note.id.clear();
      note.created = {};
      note.updated = {};
      return frontmatterFor(note) + note.body;
    };
    comparison.build(text(disk), text(local));
  }

  void run(const std::atomic_bool* cancelled = nullptr) {
    state = QStringLiteral("missing");
    // Resolve only the alias the user chose at import, never links below
    // the root. Recheck it on the worker both for review and for apply.
    if((!chosenRoot.isEmpty() && QFileInfo(chosenRoot).canonicalFilePath() != root) || !accessible(root, relative)) {
      return;
    }
    bool ok = false;
    const QByteArray bytes = readSource(path(), &ok);
    if(!ok) {
      state = QStringLiteral("unreadable");
      return;
    }
    bool binary = false;
    const QString decoded = decodeVaultBytes(bytes, &binary);
    if(binary) {
      state = QStringLiteral("unreadable");
      return;
    }
    if(cancelled && cancelled->load()) {
      return;
    }
    const auto refs = attachments::importVaultRefs(decoded, QDir(root), relative, nullptr, ru);
    warnings = refs.warnings;
    disk = importFile(relative, refs.text);
    disk.id = local.id;
    disk.vaultSource = local.vaultSource;
    disk.vaultPath = relative;
    disk.vaultHash = contentHash(disk);
    disk.created = local.created;
    disk.updated = QDateTime::currentDateTime();
    // Only the explicit preview/apply pair exchanges a digest. A poll
    // never authorises a write back to the source file.
    if(action != QLatin1String("poll")) {
      QCryptographicHash hash(QCryptographicHash::Sha256);
      hash.addData(bytes);
      hash.addData(disk.vaultHash.toUtf8());
      digest = hash.result();
      if(!expected.isEmpty() && digest != expected) {
        state = QStringLiteral("changed");
        return;
      }
    }

    const QString current = contentHash(local);
    const bool moved = relative != local.vaultPath;
    const bool localChanged = current != local.vaultHash;
    const bool fileChanged = disk.vaultHash != local.vaultHash;
    if(disk.vaultHash == current) {
      state = moved ? QStringLiteral("disk") : QStringLiteral("same");
    } else if(localChanged && (fileChanged || moved)) {
      state = QStringLiteral("conflict");
    } else if(fileChanged || moved) {
      state = QStringLiteral("disk");
    } else {
      state = QStringLiteral("local");
    }

    const attachments::Store store(storePath);
    if(state == QLatin1String("disk") || state == QLatin1String("conflict")) {
      compareNotes();
      const bool copy = action == QLatin1String("both") && state == QLatin1String("conflict");
      const bool read = state == QLatin1String("disk") && (action == QLatin1String("pull") || action == QLatin1String("poll"));
      if(!copy && !read) {
        return;
      }
      if(action == QLatin1String("poll") && (!warnings.isEmpty() || (bytes.isEmpty() && !local.body.isEmpty()))) {
        state = QStringLiteral("review");
        return;
      }
      for(qsizetype i = 0; i < refs.attachments.size(); ++i) {
        const auto& file = refs.attachments.at(i);
        const auto& src = refs.sources.at(i);
        if((cancelled && cancelled->load()) || QFileInfo(src).canonicalFilePath() != src ||
           !store.addFile(src, file.name, attachments::kMaxFileBytes, file.id).ok()) {
          state = QStringLiteral("unreadable");
          return;
        }
      }
      state = copy ? QStringLiteral("copied") : QStringLiteral("pulled");
      return;
    }
    if(state != QLatin1String("local") || action == QLatin1String("poll")) {
      return;
    }

    // Preserve encoding, line endings and the original relative spelling of
    // existing attachment URLs. Refuse an ambiguous rewrite.
    const bool bom = bytes.startsWith("\xEF\xBB\xBF");
    const bool crlf = bytes.contains("\r\n");
    QString normalized = decoded;
    normalized.replace(QStringLiteral("\r\n"), QStringLiteral("\n"));
    if((bom ? bytes.mid(3) : bytes) != decoded.toUtf8() || normalized.contains(QLatin1Char('\r')) ||
       (crlf && bytes.count('\n') != bytes.count("\r\n")) || local.frontmatter != disk.frontmatter || local.folder != disk.folder) {
      state = QStringLiteral("unsupported");
      return;
    }
    const Note unconverted = importFile(relative, normalized);
    QString header = normalized.left(normalized.size() - unconverted.body.size());
    if((local.title != disk.title &&
        !updateField(header, QStringLiteral("title"), QStringLiteral("\"%1\"").arg(detail::escapeYaml(local.title)))) ||
       (local.pinned != disk.pinned &&
        !updateField(header, QStringLiteral("pinned"), local.pinned ? QStringLiteral("true") : QStringLiteral("false")))) {
      state = QStringLiteral("unsupported");
      return;
    }
    const QString restored = attachments::restoreVaultRefs(local.body, refs.originals);
    const QString proposed = header + restored;
    if(contentHash(importFile(relative, header + local.body)) != current) {
      state = QStringLiteral("unsupported");
      return;
    }
    if(action == QLatin1String("inspect")) {
      comparison.build(normalized, proposed);
    }
    const QStringList added = attachments::linkedFilesIn(restored);
    additions = static_cast<int>(added.size());
    if(action != QLatin1String("push")) {
      return;
    }
    QString contents = proposed;
    if(crlf) {
      contents.replace(QStringLiteral("\n"), QStringLiteral("\r\n"));
    }
    const QByteArray output = (bom ? QByteArray("\xEF\xBB\xBF") : QByteArray()) + contents.toUtf8();
    state = QStringLiteral("failed");
    if(output.size() > kMaxVaultFileBytes || !QDir().mkpath(backupDir)) {
      return;
    }
    for(const QString& ref : added) {
      if(!refs.originals.contains(ref) && !attachments::exportVaultAttachment(store, QFileInfo(path()).dir(), ref)) {
        return;
      }
    }
    const QString dest = QDir(backupDir).filePath(QUuid::createUuid().toString(QUuid::WithoutBraces) + QStringLiteral(".md"));
    if(!saveBytes(dest, bytes)) {
      return;
    }
    backup = dest;
    QSaveFile out(path());
    if(!out.open(QIODevice::WriteOnly) || out.write(output) != output.size()) {
      return;
    }
    if(!accessible(root, relative) || readSource(path(), &ok) != bytes || !ok) {
      state = QStringLiteral("changed");
      return;
    }
    if(!out.commit()) {
      return;
    }
    state = QStringLiteral("saved");
  }
};

// Immutable input snapshots are prepared on the model thread. Read them
// serially, releasing unchanged text as we go. Return after the first edit
// so the GUI applies at most one undoable change per event-loop turn.
struct PollBatch {
  static constexpr qsizetype capacity = 64;
  QVector<std::shared_ptr<FileReview>> jobs;
  std::atomic_bool cancelled{false};
  qsizetype completed = 0;

  void read() {
    QElapsedTimer elapsed;
    elapsed.start();
    for(const auto& job : std::as_const(jobs)) {
      if(cancelled.load()) {
        break;
      }
      job->run(&cancelled);
      ++completed;
      if(job->state == QLatin1String("pulled")) {
        break;
      }
      const auto hash = job->disk.vaultHash;
      job->disk = {};
      job->disk.vaultHash = hash;
      job->warnings.clear();
      if(elapsed.elapsed() >= 32) {
        break;
      }
    }
  }
};

}  // namespace

// The watch list contains local grants, never profile data. A note imported
// from another machine cannot appoint a path for the watcher.
class VaultLinks final : public QObject {
  AppController* app;
  QSettings roots;
  QSettings grants;
  QFileSystemWatcher watcher;
  QTimer changes;
  QTimer restore;
  QTimer registration;
  QStringList detachPaths;
  QStringList attachPaths;
  QTimer fallback;
  QHash<QString, QString> watched;
  QMultiHash<QString, QString> notesByPath;
  QSet<QString> unarmed;
  bool coverageDirty = false;
  QString watchProfile;
  QHash<QString, QString> state;
  QSet<QString> pending;
  std::shared_ptr<FileReview> review;
  std::shared_ptr<PollBatch> polling;
  std::shared_ptr<FileReview> deferred;
  QString inspecting;
  QString applying;
  bool running = false;

  QString key(const QString& id) const {
    return opaqueKey(app->m_activeProfileId, id);
  }

  QString rootOf(const Note& n) const {
    if(QUuid(n.vaultSource).isNull() || !safeRelative(n.vaultPath)) {
      return {};
    }
    return roots.value(n.vaultSource).toString();
  }

  QString fileOf(const Note& n) const {
    const auto root = rootOf(n);
    return root.isEmpty() ? QString() : QDir(root).filePath(n.vaultPath);
  }

  std::shared_ptr<FileReview> snapshot(const QString& id, const QString& action) {
    const auto owner = app->m_activeProfileId;
    if(id == app->m_activeNoteId) {
      emit app->aboutToChangeActiveNote();
      app->syncActiveNoteBody();
    }
    const int row = app->m_notes.indexOfId(id);
    if(row < 0 || owner != app->m_activeProfileId) {
      return {};
    }
    auto job = std::make_shared<FileReview>();
    job->action = action;
    job->local = app->m_notes.items().at(row);
    job->root = rootOf(job->local);
    job->relative = job->local.vaultPath;
    job->profile = owner;
    if(job->root.isEmpty()) {
      return {};
    }
    if(action == QLatin1String("poll")) {
      const auto path = job->path();
      if(watchProfile != owner || watched.value(id) != path ||
         grants.value(key(id)).toStringList() != QStringList{job->local.vaultSource, path}) {
        return {};
      }
    }
    job->storePath = app->attachmentsDir();
    job->ru = app->m_language == QLatin1String("ru");
    return job;
  }

  void resume() {
    // Debounce actual filesystem events, never every file in an existing
    // backlog. Do not steal a newer event's quiet period.
    if(!running && !pending.isEmpty() && !changes.isActive() && !restore.isActive() && !registration.isActive()) {
      changes.start(0);
    }
  }

  void completePoll() {
    bool updated = false;
    for(qsizetype i = 0; i < polling->jobs.size(); ++i) {
      const auto& job = polling->jobs.at(i);
      const auto& id = job->local.id;
      if(job->profile != app->m_activeProfileId || watched.value(id) != job->path()) {
        continue;
      }
      if(polling->cancelled.load() || i >= polling->completed || pending.contains(id)) {
        // A later atomic save wins over this stale read.
        pending.insert(id);
        continue;
      }
      finish(job);
      updated = true;
    }
    polling.reset();
    running = false;
    if(deferred) {
      auto job = std::exchange(deferred, {});
      const int row = app->m_notes.indexOfId(job->local.id);
      if(!job->state.isEmpty() || job->profile != app->m_activeProfileId || row < 0 || app->m_notes.items().at(row) != job->local ||
         rootOf(job->local) != job->root || (job->action == QLatin1String("inspect") && inspecting != job->request)) {
        job->state = QStringLiteral("changed");
        finish(job);
      } else {
        dispatch(job);
      }
    }
    if(updated) {
      emit app->vaultFileChanged();
    }
    resume();
  }

  void queued() {
    if(running || pending.isEmpty() || restore.isActive() || registration.isActive()) {
      return;
    }
    if(coverageDirty) {
      checkCoverage(false);
      if(registration.isActive()) {
        return;
      }
    }
    running = true;
    auto batch = std::make_shared<PollBatch>();
    // Snapshot IDs first: flushing the current editor can emit model signals.
    QStringList ids;
    auto it = pending.cbegin();
    while(it != pending.cend() && ids.size() < PollBatch::capacity) {
      ids.append(*it);
      it = pending.erase(it);
    }
    for(const auto& id : std::as_const(ids)) {
      if(auto job = snapshot(id, QStringLiteral("poll"))) {
        batch->jobs.append(std::move(job));
      }
    }
    if(batch->jobs.isEmpty()) {
      running = false;
      resume();
      return;
    }
    polling = batch;
    auto promise = std::make_shared<QPromise<void>>();
    auto* done = new QFutureWatcher<void>(this);
    connect(done, &QFutureWatcher<void>::finished, this, [this, done] {
      done->deleteLater();
      completePoll();
    });
    promise->start();
    done->setFuture(promise->future());
    QThreadPool::globalInstance()->start(
        [batch, promise] {
          batch->read();
          promise->finish();
        },
        -1);
  }

  // QFileSystemWatcher can drop a watch on replacement or deletion. Take
  // one snapshot per burst, not a linear files().contains() for each note.
  void checkCoverage(bool fallbackTick) {
    const auto files = watcher.files();
    const QSet<QString> present(files.cbegin(), files.cend());
    coverageDirty = false;
    unarmed.clear();
    QSet<QString> rearm;
    for(auto it = watched.cbegin(); it != watched.cend(); ++it) {
      if(!present.contains(it.value())) {
        unarmed.insert(it.value());
        if(fallbackTick) {
          pending.insert(it.key());
        } else if(pending.contains(it.key())) {
          rearm.insert(it.value());
        }
      }
    }
    if(!rearm.isEmpty()) {
      // Reattach the whole batch of atomic saves before reading the first
      // file. Unavailable paths still get another try after their review.
      registerPaths({}, rearm.values());
    }
  }

  // QFileSystemWatcher::addPaths performs synchronous OS work per path.
  // Keep the common case immediate, but yield between groups when restoring
  // a vault. Start the first read only after observation is in place.
  static constexpr qsizetype pathsPerTurn = 24;

  void applyPaths() {
    const auto take = [](QStringList& queue, qsizetype limit) {
      QStringList paths;
      paths.reserve(limit);
      while(!queue.isEmpty() && paths.size() < limit) {
        paths.append(queue.takeLast());
      }
      return paths;
    };
    qsizetype room = pathsPerTurn;
    if(!detachPaths.isEmpty()) {
      const auto removed = take(detachPaths, room);
      watcher.removePaths(removed);
      room -= removed.size();
    }
    if(room && !attachPaths.isEmpty()) {
      const auto paths = take(attachPaths, room);
      for(const auto& path : paths) {
        unarmed.remove(path);
      }
      const auto failed = watcher.addPaths(paths);
      unarmed.unite(QSet<QString>(failed.cbegin(), failed.cend()));
    }
    if(!detachPaths.isEmpty() || !attachPaths.isEmpty()) {
      registration.start();
    }
  }

  void registerPaths(QStringList removed, QStringList added) {
    // arm() takes a fresh snapshot of actual OS watches, including any
    // work already done for a previous profile or a now revoked grant.
    registration.stop();
    detachPaths = std::move(removed);
    attachPaths = std::move(added);
    if(detachPaths.size() + attachPaths.size() > pathsPerTurn) {
      // A file can be saved before its turn, including a new grant
      // added while an earlier batch is still being restored.
      for(const auto& path : std::as_const(attachPaths)) {
        const auto [first, end] = std::as_const(notesByPath).equal_range(path);
        for(auto it = first; it != end; ++it) {
          pending.insert(it.value());
        }
      }
      registration.start();
    } else {
      applyPaths();
    }
  }

  void arm() {
    const QStringList files = watcher.files();
    const QSet<QString> present(files.cbegin(), files.cend());
    QSet<QString> wanted;
    notesByPath.clear();
    notesByPath.reserve(watched.size());
    for(auto it = watched.cbegin(); it != watched.cend(); ++it) {
      wanted.insert(it.value());
      notesByPath.insert(it.value(), it.key());
    }
    coverageDirty = false;
    unarmed.clear();
    registerPaths((present - wanted).values(), (wanted - present).values());
    // Fallback for missing files, replacement by rename and watch limits.
    if(wanted.isEmpty()) {
      fallback.stop();
    } else if(!fallback.isActive()) {
      fallback.start();
    }
  }

  void load() {
    roots.sync();
    grants.sync();
    const bool switching = watchProfile != app->m_activeProfileId;
    watchProfile = app->m_activeProfileId;
    const auto previous = switching ? QHash<QString, QString>{} : watched;
    watched.clear();
    if(switching) {
      state.clear();
      pending.clear();
      inspecting.clear();
      review.reset();
    }
    if(!grants.allKeys().isEmpty()) {
      for(const auto& note : app->m_notes.items()) {
        if(note.vaultSource.isEmpty()) {
          continue;
        }
        const QString path = fileOf(note);
        const auto grant = grants.value(key(note.id)).toStringList();
        if(!path.isEmpty() && grant == QStringList{note.vaultSource, path}) {
          watched.insert(note.id, path);
          if(previous.value(note.id) != path) {
            pending.insert(note.id);
          }
        }
      }
    }
    arm();
    if(pending.isEmpty()) {
      changes.stop();
    } else {
      resume();
    }
    emit app->vaultFileChanged();
  }

  void finish(const std::shared_ptr<FileReview>& job) {
    const bool poll = job->action == QLatin1String("poll");
    const bool missing = job->state == QLatin1String("missing");
    const auto source = job->path();
    const bool inspect = job->action == QLatin1String("inspect");
    const bool discarded = inspect && inspecting != job->request;
    // Closing a comparison can abandon an inspection. An explicitly
    // authorised write, on the other hand, may already be on disk.
    const bool notify = !inspect && !poll && applying != job->request;
    applying.clear();
    if(inspect) {
      inspecting.clear();
    }
    const auto& id = job->local.id;
    const bool retarget =
        job->state == QLatin1String("copied") ||
        (job->state == QLatin1String("pulled") && (job->disk.title != job->local.title || job->disk.folder != job->local.folder));
    if(retarget && app->m_activeProfileId == job->profile) {
      emit app->flushEditorsRequested();
    }
    if(app->m_activeProfileId == job->profile && (retarget || id == app->m_activeNoteId)) {
      emit app->aboutToChangeActiveNote();
      app->syncActiveNoteBody();
    }
    const bool active = app->m_activeProfileId == job->profile;
    const int row = app->m_notes.indexOfId(id);
    const bool current = active && row >= 0 && app->m_notes.items().at(row) == job->local && (!poll || watched.value(id) == source);
    if(!current || discarded) {
      job->state = job->state == QLatin1String("saved") ? QStringLiteral("savedEarlier") : QStringLiteral("changed");
      if(active && watched.contains(id)) {
        pending.insert(id);
      }
    } else {
      const QString previous = state.value(id);
      if((poll || job->action == QLatin1String("watch")) && job->state == QLatin1String("same") &&
         job->local.vaultHash != job->disk.vaultHash) {
        // A recovered note may have no trusted base. An exact match under
        // an active watch lets the next external edit be recognised again.
        Note synced = job->local;
        synced.vaultHash = job->disk.vaultHash;
        app->m_notes.upsert(synced);
        app->scheduleSave();
      }
      if(job->action == QLatin1String("inspect")) {
        review = job;
      } else if(job->state == QLatin1String("saved") || job->state == QLatin1String("pulled") || job->state == QLatin1String("copied")) {
        const QScopedValueRollback<bool> appUndo(app->m_noteAppHistory, true);
        if(job->state == QLatin1String("saved")) {
          // Undo belongs to the text edit, not this acknowledgement.
          Note synced = job->local;
          synced.vaultHash = contentHash(synced);
          app->m_notes.upsert(synced);
        } else {
          const AppController::UndoScope scope(app, app->tr_("notes.vault.undo"));
          const auto before = app->m_notes.items();
          QSet<QString> replacedBodies{id};
          if(job->state == QLatin1String("copied")) {
            Note copy = job->local;
            copy.id = heap::notes::unusedNoteId(app->m_notes.items());
            copy.title += job->ru ? QStringLiteral(" (локальная копия)") : QStringLiteral(" (local copy)");
            copy.vaultPath.clear();
            copy.vaultSource.clear();
            copy.vaultHash.clear();
            replacedBodies.insert(copy.id);
            app->m_notes.upsert(copy);
          }
          if(job->disk.vaultPath != job->local.vaultPath) {
            stop(id);
          }
          app->m_notes.upsert(job->disk);
          if(retarget) {
            app->refreshNoteLinks(before, {}, {}, replacedBodies);
          }
          if(retarget || app->m_activeNoteId == id) {
            app->reconcileActiveNote();
          }
        }
        app->scheduleSave();
      } else if(job->action == QLatin1String("watch") && (job->state == QLatin1String("same") || job->state == QLatin1String("local"))) {
        grants.setValue(key(id), QStringList{job->local.vaultSource, source});
        grants.sync();
        if(grants.status() != QSettings::NoError) {
          job->state = QStringLiteral("failed");
        } else {
          watched.insert(id, source);
          job->state = QStringLiteral("watching");
        }
      }
      state[id] = job->state;
      if(poll && previous != job->state &&
         (job->state == QLatin1String("conflict") || job->state == QLatin1String("missing") || job->state == QLatin1String("review") ||
          job->state == QLatin1String("unreadable"))) {
        emit app->toast(app->tr_("notes.vault.attention").arg(job->local.title));
      }
    }
    if(!poll) {
      arm();
    } else if(active && !missing && unarmed.contains(source) && watched.value(id) == source) {
      // Only retry this path once the worker can reach it again. A missing
      // network volume must not cause another lookup here on the UI thread.
      if(watcher.addPath(source)) {
        unarmed.remove(source);
        // Cover a save between the fallback read and attaching the watch.
        pending.insert(id);
      }
    }
    if(poll && polling) {
      return;  // completePoll notifies once after settling this batch.
    }
    running = false;
    emit app->vaultFileChanged();
    if(!poll) {
      emit app->vaultFileReady(job->request, id, job->summary());
    }
    if(notify) {
      QString subject = app->tr_("notes.file.title");
      if(active && !job->local.title.isEmpty()) {
        subject = job->local.title;
      } else {
        for(const auto& profile : std::as_const(app->m_profiles)) {
          if(profile.id == job->profile) {
            subject += QStringLiteral(" · ") + profile.name;
            break;
          }
        }
      }
      const auto outcome = job->state == QLatin1String("saved") ? QStringLiteral("savedInBackground") : job->state;
      emit app->toast(subject + QStringLiteral(" · ") + app->tr_(QStringLiteral("notes.file.") + outcome));
    }
    resume();
  }

 public:
  ~VaultLinks() override {
    if(polling) {
      polling->cancelled.store(true);
    }
  }

  bool busy() const {
    return running || !pending.isEmpty() || changes.isActive() || registration.isActive();
  }

  explicit VaultLinks(AppController* owner) :
      QObject(owner),
      app(owner),
      roots(owner->dataDir() + QStringLiteral("/vault-roots.ini"), QSettings::IniFormat),
      grants(owner->dataDir() + QStringLiteral("/vault-live.ini"), QSettings::IniFormat),
      watcher(this),
      changes(this),
      registration(this),
      fallback(this) {
    changes.setSingleShot(true);
    changes.setObjectName(QStringLiteral("vaultWatchQueue"));
    restore.setSingleShot(true);
    restore.setInterval(0);
    registration.setObjectName(QStringLiteral("vaultWatchRegistration"));
    registration.setSingleShot(true);
    registration.setInterval(1);
    connect(&registration, &QTimer::timeout, this, [this] {
      applyPaths();
      if(!registration.isActive()) {
        emit app->vaultFileChanged();
        resume();
      }
    });
    fallback.setObjectName(QStringLiteral("vaultWatchFallback"));
    fallback.setInterval(60000);
    connect(&watcher, &QFileSystemWatcher::fileChanged, this, [this](const QString& file) {
      const auto [first, end] = std::as_const(notesByPath).equal_range(file);
      if(first == end) {
        return;
      }
      coverageDirty = true;
      for(auto it = first; it != end; ++it) {
        pending.insert(it.value());
      }
      changes.start(300);
    });
    connect(&changes, &QTimer::timeout, this, [this]() {
      queued();
    });
    connect(&restore, &QTimer::timeout, this, [this]() {
      load();
    });
    connect(&fallback, &QTimer::timeout, this, [this]() {
      // Keep checking, even if the previous snapshot was fully covered.
      checkCoverage(true);
      resume();
    });
    const auto reset = [this]() {
      registration.stop();
      if(polling) {
        polling->cancelled.store(true);
      }
      restore.start();
    };
    connect(&app->m_notes, &QAbstractItemModel::modelReset, this, reset);
    connect(&app->m_notes, &QAbstractItemModel::rowsRemoved, this, reset);
    connect(&app->m_notes, &QAbstractItemModel::rowsInserted, this, reset);
    connect(app, &AppController::activeProfileChanged, this, [this, reset] {
      // Even if the user goes A -> B -> A within one event-loop turn,
      // re-read the grants instead of keeping a cancelled A batch.
      watchProfile.clear();
      if(deferred) {
        deferred->state = QStringLiteral("changed");
      }
      reset();
    });
    load();
  }

  QVariantMap info(const QString& id) const {
    const int i = app->m_notes.indexOfId(id);
    if(i < 0) {
      return {};
    }
    const auto& note = app->m_notes.items().at(i);
    const QString path = fileOf(note);
    if(path.isEmpty() || watchProfile != app->m_activeProfileId) {
      return {};
    }
    return {{"path", QDir::toNativeSeparators(path)},
            {"watching", watched.value(id) == path},
            {"status", state.value(id)},
            {"fallback", watched.value(id) == path && unarmed.contains(path)}};
  }

  QVariantMap reviewPage(const QString& token, int number) const {
    if(!review || review->request != token || review->profile != app->m_activeProfileId) {
      return {};
    }
    return review->comparison.page(number);
  }

  void releaseReview(const QString& token) {
    if(applying == token) {
      applying.clear();
    }
    if(inspecting == token) {
      inspecting.clear();
    }
    if(review && review->request == token) {
      review.reset();
    }
  }

  void stop(const QString& id) {
    if(polling) {
      polling->cancelled.store(true);
    }
    if(deferred && deferred->local.id == id) {
      deferred->state = QStringLiteral("changed");
    }
    watched.remove(id);
    pending.remove(id);
    if(pending.isEmpty()) {
      changes.stop();
    }
    state.remove(id);
    grants.remove(key(id));
    grants.sync();
    arm();
    emit app->vaultFileChanged();
  }

  QString request(const QString& id, const QString& action, const QString& previous, const QUrl& picked) {
    if(id.isEmpty() || (running && (!polling || deferred))) {
      return {};
    }
    auto job = snapshot(id, action);
    if(!job) {
      return {};
    }
    if(action == QLatin1String("inspect")) {
      review.reset();
      if(!picked.isEmpty()) {
        if(!picked.isLocalFile()) {
          return {};
        }
        const auto file = picked.toLocalFile();
        job->relative = QDir(job->root).relativeFilePath(file);
        if(!safeRelative(job->relative)) {
          job->chosenRoot = roots.value(chosenRootKey(job->local.vaultSource)).toString();
          if(job->chosenRoot.isEmpty()) {
            return {};
          }
          job->relative = QDir(job->chosenRoot).relativeFilePath(file);
          if(!safeRelative(job->relative)) {
            return {};
          }
        }
        for(const auto& other : app->m_notes.items()) {
          if(other.id != id && other.vaultSource == job->local.vaultSource && other.vaultPath == job->relative) {
            return {};
          }
        }
      }
    } else if(action != QLatin1String("poll")) {
      if(!review || review->request != previous || review->local != job->local || review->profile != job->profile ||
         review->root != job->root || review->digest.isEmpty()) {
        return {};
      }
      const auto& status = review->state;
      if(!((action == QLatin1String("push") && status == QLatin1String("local")) ||
           (action == QLatin1String("pull") && status == QLatin1String("disk")) ||
           (action == QLatin1String("both") && status == QLatin1String("conflict")) ||
           (action == QLatin1String("watch") && (status == QLatin1String("same") || status == QLatin1String("local"))))) {
        return {};
      }
      job->expected = review->digest;
      job->relative = review->relative;
      job->chosenRoot = review->chosenRoot;
      review.reset();
    }
    job->request = QUuid::createUuid().toString(QUuid::WithoutBraces);
    if(action == QLatin1String("inspect")) {
      inspecting = job->request;
    } else if(action != QLatin1String("poll")) {
      applying = job->request;
    }
    job->backupDir = app->dataDir() + QStringLiteral("/vault-backups/") + job->local.vaultSource;
    if(polling) {
      // An explicit review should not wait behind thousands of restored
      // files. Its claim is validated again after the interrupted batch.
      deferred = job;
      polling->cancelled.store(true);
    } else {
      dispatch(job);
    }
    return job->request;
  }

 private:
  void dispatch(const std::shared_ptr<FileReview>& job) {
    running = true;
    QThread* worker = QThread::create([job]() {
      job->run();
    });
    connect(worker, &QThread::finished, worker, &QObject::deleteLater);
    connect(worker, &QThread::finished, this, [this, job]() {
      finish(job);
    });
    worker->start(QThread::LowPriority);
  }
};

}  // namespace heap::notes

bool AppController::vaultBusyForReset() const {
  return m_vaultLinks && m_vaultLinks->busy();
}

void AppController::initVaultLinks() {
  if(!m_vaultLinks) {
    m_vaultLinks = new heap::notes::VaultLinks(this);
  }
}

QVariantMap AppController::vaultFileInfo(const QString& noteId) const {
  return m_vaultLinks ? m_vaultLinks->info(noteId) : QVariantMap();
}

QString AppController::requestVaultFile(const QString& noteId, const QString& action, const QString& review, const QUrl& picked) {
  initVaultLinks();
  return m_vaultLinks->request(noteId, action, review, picked);
}

QVariantMap AppController::vaultReviewPage(const QString& token, int number) const {
  return m_vaultLinks ? m_vaultLinks->reviewPage(token, number) : QVariantMap();
}

void AppController::releaseVaultReview(const QString& token) {
  if(m_vaultLinks) {
    m_vaultLinks->releaseReview(token);
  }
}

void AppController::stopVaultWatch(const QString& noteId) {
  if(m_vaultLinks) {
    m_vaultLinks->stop(noteId);
  }
}
