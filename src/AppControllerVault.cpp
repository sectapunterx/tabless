// Markdown vault reads run against an immutable catalogue snapshot.
// Only the short, undoable model update belongs to the controller thread.
#include "AppController.h"

#include "notes/MdVault.h"
#include "notes/MeetingNotes.h"
#include "notes/NoteId.h"
#include "notes/VaultImportSelection.h"
#include "storage/Attachments.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QSettings>
#include <QThread>
#include <QUuid>

#include <atomic>

namespace {

// Every .md under `root`, as paths relative to it. Depth-limited: a vault that
// contains a symlink to its own parent is otherwise a walk that does not end.
constexpr int kMaxVaultDepth = 12;
constexpr int kMaxVaultFiles = 20000;
constexpr qint64 kMaxVaultBytes = 256LL * 1024 * 1024;

// `rootCanonical` is the chosen folder with links resolved. A directory whose
// real location is outside it is somewhere else on the disk — a junction, a
// symlink, a mount — and neither its files nor a loop back through it belong to
// this vault. `seen` stops the same real directory being walked twice.
bool collectMarkdown(const QDir& root,
                     const QString& prefix,
                     int depth,
                     const QString& rootCanonical,
                     QSet<QString>& seen,
                     QStringList& out,
                     QStringList& excluded,
                     const std::atomic_bool& cancelled) {
  if(depth > kMaxVaultDepth) {
    excluded.append(prefix + QLatin1Char('/'));
    return true;
  }
  if(cancelled.load()) {
    return false;
  }
  const QFileInfoList entries = root.entryInfoList(QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot);
  for(const QFileInfo& info : entries) {
    if(cancelled.load()) {
      return false;
    }
    const QString rel = prefix.isEmpty() ? info.fileName() : prefix + QLatin1Char('/') + info.fileName();
    if(heap::notes::isIgnoredPath(rel)) {
      continue;
    }
    // Not through a link: a vault synced from elsewhere may well contain one
    // pointing back at a parent. isSymLink() alone misses NTFS junctions.
    if(info.isSymLink() || info.isJunction()) {
      continue;
    }
    if(info.isDir()) {
      const QString real = info.canonicalFilePath();
      const bool inside = real.startsWith(rootCanonical + QLatin1Char('/'), Qt::CaseInsensitive);
      if(real.isEmpty() || !inside || seen.contains(real)) {
        continue;
      }
      seen.insert(real);
      if(!collectMarkdown(QDir(info.absoluteFilePath()), rel, depth + 1, rootCanonical, seen, out, excluded, cancelled)) {
        return false;
      }
    } else if(info.suffix().compare(QLatin1String("md"), Qt::CaseInsensitive) == 0 ||
              info.suffix().compare(QLatin1String("markdown"), Qt::CaseInsensitive) == 0) {
      if(out.size() >= kMaxVaultFiles) {
        excluded.append(rel);
        continue;
      }
      out << rel;
    }
  }
  return true;
}

}  // namespace

struct heap::notes::VaultWork {
  QUrl folderUrl;
  QString relocatedFrom;
  QString profile;
  QString registry;
  QString attachments;
  QVector<Note> notes;
  bool ru = false;
  QHash<QString, QString> messages;
  QString request;
  std::atomic_bool cancelled{false};
  bool busy = false;
  QByteArray reviewed;
  VaultImportSelection selection;
  QVariantMap summary;
  QVector<VaultPlanItem> plan;

  QString message(const QString& key) const {
    return messages.value(key);
  }

  bool editable(const QString& preview, const QString& owner) const {
    return !busy && request == preview && owner == profile && !cancelled.load() && !reviewed.isEmpty() && !summary.contains("error");
  }

  QVariantMap scan(bool commit);
  QVariantMap exportFolder(const QString& subfolder) const;
  bool exportOne(const QString& id) const;
};

std::shared_ptr<heap::notes::VaultWork> AppController::vaultSnapshot(const QUrl& folderUrl, const QString& relocatedFrom) {
  emit aboutToChangeActiveNote();
  adoptOrphanNotesState();
  syncActiveNoteBody();
  auto job = std::make_shared<heap::notes::VaultWork>();
  job->folderUrl = folderUrl;
  job->relocatedFrom = relocatedFrom;
  job->registry = dataDir() + QStringLiteral("/vault-roots.ini");
  job->attachments = attachmentsDir();
  job->profile = m_activeProfileId;
  job->notes = m_notes.items();
  job->ru = m_language == QStringLiteral("ru");
  for(const char* key : {"badFolder",
                         "tooBig",
                         "binary",
                         "unreadable",
                         "sourceLost",
                         "legacy",
                         "unknown",
                         "conflict",
                         "conflictSuffix",
                         "localError",
                         "changed",
                         "tooMany",
                         "attachmentError"}) {
    const QString full = QStringLiteral("notes.vault.") + QLatin1String(key);
    job->messages.insert(full, tr_(full));
  }
  return job;
}

QVariantMap heap::notes::VaultWork::scan(bool commit) {
  QVariantMap out;
  out["imported"] = 0;
  out["updated"] = 0;
  out["unchanged"] = 0;
  out["kept"] = 0;
  out["conflicts"] = 0;
  out["skipped"] = 0;
  out["files"] = 0;
  out["warnings"] = QStringList();

  const QString path = folderUrl.isLocalFile() ? folderUrl.toLocalFile() : folderUrl.toString();
  const QDir root(path);
  if(path.isEmpty() || !root.exists() || !root.isReadable()) {
    out["error"] = message("notes.vault.badFolder");
    return out;
  }
  out["folder"] = QDir::toNativeSeparators(root.absolutePath());

  QStringList relatives;
  QSet<QString> seen;
  const QString rootCanonical = QFileInfo(root.absolutePath()).canonicalFilePath();
  if(rootCanonical.isEmpty()) {
    out["error"] = message("notes.vault.badFolder");
    return out;
  }
  // Never send machine-local folder names in exported or synchronised profiles.
  // Do not infer identity from the same absolute path on a different computer.
  QSettings roots(registry, QSettings::IniFormat);
  QString source;
  for(const QString& key : roots.childKeys()) {
    if(roots.value(key).toString() == rootCanonical) {
      source = key;
      break;
    }
  }
  const bool newRoot = source.isEmpty();
  if(newRoot) {
    source = QUuid::createUuid().toString(QUuid::WithoutBraces);
  }
  seen.insert(rootCanonical);
  QStringList excluded;
  if(!collectMarkdown(root, QString(), 0, rootCanonical, seen, relatives, excluded, cancelled)) {
    return out;
  }
  relatives.sort();

  QStringList warnings;
  int skipped = 0;
  QVector<heap::notes::VaultSource> sources;
  sources.reserve(relatives.size());

  struct FileLinks {
    QStringList ids;
    QStringList warnings;
  };

  QVector<FileLinks> links;
  links.reserve(relatives.size());
  const bool reviewedImport = commit && !reviewed.isEmpty();
  qint64 totalBytes = 0;
  QCryptographicHash fingerprint(QCryptographicHash::Sha256);
  const auto include = [&fingerprint](const QByteArray& bytes) {
    fingerprint.addData(QByteArray::number(bytes.size()) + ':');
    fingerprint.addData(bytes);
  };
  include(rootCanonical.toUtf8());
  include(newRoot ? QByteArray{} : source.toUtf8());
  const heap::attachments::Store attachmentStore(attachments);
  QMap<QString, QPair<QString, ::Attachment>> linkedFiles;
  for(const QString& rel : relatives) {
    if(cancelled.load()) {
      return {};
    }
    include(rel.toUtf8());
    QFile f(root.filePath(rel));
    if(f.size() > heap::notes::kMaxVaultFileBytes) {
      skipped++;
      warnings << message("notes.vault.tooBig").arg(rel).arg(f.size() / (1024LL * 1024));
      continue;
    }
    if(!f.open(QIODevice::ReadOnly)) {
      skipped++;
      warnings << message("notes.vault.unreadable").arg(rel);
      continue;
    }
    const QByteArray bytes = f.read(heap::notes::kMaxVaultFileBytes + 1);
    if(f.error() != QFileDevice::NoError || bytes.size() > heap::notes::kMaxVaultFileBytes) {
      ++skipped;
      warnings << message("notes.vault.unreadable").arg(rel);
      continue;
    }
    if(totalBytes + bytes.size() > kMaxVaultBytes) {
      excluded.append(rel);
      continue;
    }
    totalBytes += bytes.size();
    include(bytes);
    f.close();
    bool binary = false;
    QString text = heap::notes::decodeVaultBytes(bytes, &binary);
    if(binary) {
      skipped++;
      warnings << message("notes.vault.binary").arg(rel);
      continue;
    }
    // Files the note links (images, PDFs) come in as attachments and the link
    // is rewritten to point at the stored copy. A preview only hashes them.
    const heap::attachments::VaultRefResult refs = heap::attachments::importVaultRefs(text, root, rel, nullptr, ru);
    FileLinks fileLinks;
    const bool wanted = !reviewedImport || selection.includes(rel);
    for(qsizetype i = 0; i < refs.attachments.size(); ++i) {
      const auto& file = refs.attachments.at(i);
      include(file.id.toUtf8());
      if(wanted) {
        fileLinks.ids.append(file.id);
        if(commit) {
          linkedFiles.insert(file.id, {refs.sources.at(i), file});
        }
      }
    }
    for(const auto& warning : refs.warnings) {
      include(warning.toUtf8());
    }
    fileLinks.warnings = refs.warnings;
    links.append(fileLinks);
    text = refs.text;
    sources.append({rel, text});
  }

  const QSet<QString> incoming(relatives.cbegin(), relatives.cend());
  QMap<QString, QString> candidates;
  bool linked = false;
  for(const Note& n : notes) {
    if(n.vaultSource == source) {
      linked = true;
      break;
    }
    if(!n.vaultPath.isEmpty() && incoming.contains(n.vaultPath)) {
      const QString key = n.vaultSource.isEmpty() ? QStringLiteral("legacy") : n.vaultSource;
      const QString previous = roots.value(key).toString();
      QString label;
      if(!previous.isEmpty()) {
        label = QDir::toNativeSeparators(previous);
      } else if(key == QLatin1String("legacy")) {
        label = message("notes.vault.legacy");
      } else {
        label = message("notes.vault.unknown") + QStringLiteral(" · ") + key.left(8);
      }
      candidates.insert(key, label);
    }
  }
  if(linked) {
    candidates.clear();
  }
  if(!relocatedFrom.isEmpty() && !candidates.contains(relocatedFrom)) {
    out["error"] = message("notes.vault.sourceLost");
    return out;
  }
  out["previousSources"] = candidates.keys();
  out["previousFolders"] = candidates.values();
  if(!excluded.isEmpty()) {
    warnings.prepend(message("notes.vault.tooMany"));
    warnings.append(excluded);
  }
  for(const QString& warning : warnings) {
    include(warning.toUtf8());
  }
  const QByteArray current = fingerprint.result();
  if(reviewedImport && current != reviewed) {
    out["error"] = message("notes.vault.changed");
    return out;
  }
  if(!commit) {
    reviewed = current;
  }
  if(cancelled.load()) {
    return {};
  }
  const auto chosen = root.absolutePath();
  const auto chosenKey = heap::notes::chosenRootKey(source);
  const bool rememberAlias = chosen != rootCanonical && roots.value(chosenKey).toString() != chosen;
  if(commit && (newRoot || rememberAlias) && !sources.isEmpty()) {
    roots.setValue(source, rootCanonical);
    if(rememberAlias) {
      roots.setValue(chosenKey, chosen);
    }
    roots.sync();
    if(roots.status() != QSettings::NoError) {
      out["error"] = message("notes.vault.localError");
      return out;
    }
  }
  const QVector<heap::notes::VaultPlanItem> items =
      heap::notes::planImport(notes, sources, &heap::notes::newNoteId, message("notes.vault.conflictSuffix"), source, relocatedFrom);
  // Always plan against the full, verified folder. Filtering first could
  // reassign an ID claimed by another file since the preview. Only selected
  // items reach the catalogue, attachment store, checklist creation and Undo.
  VaultImportSelection result;
  for(qsizetype i = 0; i < items.size(); ++i) {
    if(cancelled.load()) {
      return {};
    }
    const auto& it = items.at(i);
    if(reviewedImport && !selection.includes(it.path)) {
      continue;
    }
    auto& file = links[i];
    if(it.action == VaultAction::Conflict) {
      file.warnings << message("notes.vault.conflict").arg(it.path);
    }
    const int open = it.action == VaultAction::Create ? static_cast<int>(extractActionItems(it.note.body).size()) : 0;
    result.append(it.path, it.action, open, file.ids, file.warnings);
    if(commit) {
      plan.append(it);
    }
  }
  if(commit) {
    for(auto it = linkedFiles.cbegin(); it != linkedFiles.cend(); ++it) {
      if(cancelled.load()) {
        return {};
      }
      const auto& [sourcePath, file] = it.value();
      if(QFileInfo(sourcePath).canonicalFilePath() != sourcePath ||
         !attachmentStore.addFile(sourcePath, file.name, heap::attachments::kMaxFileBytes, file.id).ok()) {
        out["error"] = message("notes.vault.attachmentError").arg(file.name);
        return out;
      }
    }
  }
  const auto totals = result.summary();
  out.insert(totals);
  out["skipped"] = skipped;
  out["excluded"] = excluded;
  out["files"] = totals.value("selected").toInt() + skipped;
  out["folderWarnings"] = warnings;
  out["warnings"] = warnings + totals.value("warnings").toStringList();
  if(!commit) {
    selection = std::move(result);
  }
  return out;
}

QVariantMap AppController::previewNotesFolder(const QUrl& folderUrl, const QString& relocatedFrom) {
  return vaultSnapshot(folderUrl, relocatedFrom)->scan(false);
}

QVariantMap AppController::importNotesFolder(const QUrl& folderUrl, bool checklistTasks, const QString& relocatedFrom) {
  const auto work = vaultSnapshot(folderUrl, relocatedFrom);
  work->summary = work->scan(true);
  return applyVaultImport(*work, checklistTasks);
}

QString AppController::requestVaultPreview(const QUrl& folderUrl, const QString& relocatedFrom) {
  if(m_vaultRequest) {
    cancelVaultRequest(m_vaultRequest->request);
  }
  m_vaultRequest = vaultSnapshot(folderUrl, relocatedFrom);
  return runVaultRequest(false, false);
}

void AppController::cancelVaultRequest(const QString& id) {
  if(m_vaultRequest && (id.isEmpty() || m_vaultRequest->request == id)) {
    m_vaultRequest->cancelled = true;
    m_vaultRequest.reset();
  }
}

QVariantMap AppController::vaultImportSelection(const QString& preview, const QString& filter, const QString& op, const QString& path) {
  if(!m_vaultRequest || !m_vaultRequest->editable(preview, m_activeProfileId)) {
    return {};
  }
  auto& work = *m_vaultRequest;
  work.selection.edit(filter, work.relocatedFrom.isEmpty() ? op : QString(), path);
  QVariantMap result = work.selection.summary();
  result["warnings"] = work.summary.value("folderWarnings").toStringList() + result.value("warnings").toStringList();
  return result;
}

QVariantMap AppController::vaultImportRow(const QString& preview, int index) const {
  if(!m_vaultRequest || !m_vaultRequest->editable(preview, m_activeProfileId)) {
    return {};
  }
  return m_vaultRequest->selection.row(index);
}

QString AppController::confirmVaultImport(const QString& preview, bool checklistTasks) {
  if(!m_vaultRequest || !m_vaultRequest->editable(preview, m_activeProfileId) || m_vaultRequest->selection.empty()) {
    return {};
  }
  emit aboutToChangeActiveNote();
  syncActiveNoteBody();
  if(!m_vaultRequest || !m_vaultRequest->editable(preview, m_activeProfileId) || m_vaultRequest->selection.empty() ||
     m_vaultRequest->notes != m_notes.items()) {
    cancelVaultRequest(preview);
    return {};
  }
  return runVaultRequest(true, checklistTasks);
}

QString AppController::runVaultRequest(bool commit, bool checklistTasks) {
  const auto work = m_vaultRequest;
  work->request = QUuid::createUuid().toString(QUuid::WithoutBraces);
  work->busy = true;
  QThread* worker = QThread::create([work, commit]() {
    work->summary = work->scan(commit);
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, work, commit, checklistTasks]() {
    if(m_vaultRequest != work) {
      return;
    }
    work->busy = false;
    if(commit) {
      m_vaultRequest.reset();
    }
    QVariantMap result = work->summary;
    if(work->profile != m_activeProfileId) {
      result["error"] = tr_("notes.vault.changed");
    } else if(commit) {
      emit aboutToChangeActiveNote();
      syncActiveNoteBody();
      result = applyVaultImport(*work, checklistTasks);
    }
    emit vaultRequestReady(work->request, result);
  });
  worker->start(QThread::LowPriority);
  return work->request;
}

QVariantMap AppController::applyVaultImport(const heap::notes::VaultWork& work, bool checklistTasks) {
  QVariantMap out = work.summary;
  if(out.contains("error")) {
    return out;
  }
  emit flushEditorsRequested();
  syncActiveNoteBody();
  if(work.profile != m_activeProfileId || work.notes != m_notes.items()) {
    out["error"] = tr_("notes.vault.changed");
    return out;
  }
  const auto& plan = work.plan;
  const QScopedValueRollback<bool> appUndo(m_noteAppHistory, true);
  bool changed = false;
  {
    // One undo step for the whole folder: importing the wrong vault is taken
    // back with one Ctrl+Z, not one per file.
    const UndoScope scope(this, tr_("notes.vault.undo"));
    // One catalogue update, even for thousands of new documents.
    QVector<Note> next = m_notes.items();
    bool retarget = false;
    QSet<QString> replacedBodies;
    QHash<QString, int> rows;
    for(int row = 0; row < next.size(); ++row) {
      rows.insert(next.at(row).id, row);
    }
    for(const auto& it : plan) {
      const int row = rows.value(it.note.id, -1);
      if(row < 0) {
        retarget = true;
        replacedBodies.insert(it.note.id);
        next.append(it.note);
        changed = true;
      } else if(!(next.at(row) == it.note)) {
        const Note& old = next.at(row);
        retarget = retarget || old.title != it.note.title || old.folder != it.note.folder || old.vaultSource != it.note.vaultSource;
        if(old.body != it.note.body) {
          replacedBodies.insert(it.note.id);
        }
        next[row] = it.note;
        changed = true;
      }
      if(it.action == heap::notes::VaultAction::Conflict) {
        retarget = true;
        replacedBodies.insert(it.copy.id);
        next.append(it.copy);
        changed = true;
      }
    }
    if(changed) {
      m_notes.reset(std::move(next));
      if(retarget) {
        refreshNoteLinks(work.notes, {}, {}, replacedBodies);
      }
    }
    // Asked for in the dialog: each open "- [ ]" of a new note becomes a
    // task in the first column, in the same undo step.
    int made = 0;
    if(checklistTasks) {
      for(const heap::notes::VaultPlanItem& it : plan) {
        if(it.action != heap::notes::VaultAction::Create) {
          continue;
        }
        made += extractNoteActionItems(it.note.id);
      }
    }
    out["tasksMade"] = made;
  }

  if(changed) {
    // The open note may have just been rewritten from disk.
    const int row = m_notes.indexOfId(m_activeNoteId);
    if(row >= 0) {
      if(m_notes.items().at(row).body != m_notesState) {
        m_notesState = m_notes.items().at(row).body;
        emit notesStateChanged();
      }
    } else if(!m_notes.items().isEmpty()) {
      m_activeNoteId = m_notes.items().first().id;
      m_notesState = m_notes.items().first().body;
      emit activeNoteChanged();
      emit notesStateChanged();
    }
    scheduleSave();
  }
  return out;
}

bool AppController::exportNoteToFile(const QString& id, const QUrl& fileUrl) {
  return vaultSnapshot(fileUrl, {})->exportOne(id);
}

QVariantMap AppController::exportNotesFolder(const QUrl& folderUrl, const QString& subfolder) {
  const auto job = vaultSnapshot(folderUrl, {});
  if(freshNoteUntouched()) {
    job->notes.removeAt(m_notes.indexOfId(m_freshNoteId));
  }
  return job->exportFolder(subfolder);
}

void AppController::requestNotesExport(const QUrl& url, const QString& subfolder, const QString& noteId) {
  if(m_vaultExportActive) {
    emit toast(tr_("notes.vault.busy"));
    return;
  }
  m_vaultExportActive = true;
  const auto job = vaultSnapshot(url, {});
  if(noteId.isEmpty() && freshNoteUntouched()) {
    job->notes.removeAt(m_notes.indexOfId(m_freshNoteId));
  }
  QThread* worker = QThread::create([job, subfolder, noteId]() {
    if(noteId.isEmpty()) {
      job->summary = job->exportFolder(subfolder);
    } else {
      job->summary["ok"] = job->exportOne(noteId);
    }
  });
  connect(worker, &QThread::finished, worker, &QObject::deleteLater);
  connect(worker, &QThread::finished, this, [this, job]() {
    m_vaultExportActive = false;
    job->summary["profileId"] = job->profile;
    emit notesExportReady(job->summary);
  });
  worker->start(QThread::LowPriority);
}

bool heap::notes::VaultWork::exportOne(const QString& id) const {
  int row = -1;
  for(int i = 0; i < notes.size(); ++i) {
    if(notes.at(i).id == id) {
      row = i;
      break;
    }
  }
  const QString path = folderUrl.isLocalFile() ? folderUrl.toLocalFile() : folderUrl.toString();
  if(row < 0 || path.isEmpty()) {
    return false;
  }
  // The same file a folder export writes for this note (title, front matter).
  const QVector<heap::notes::VaultFile> files = heap::notes::exportVault({notes.at(row)});
  if(files.isEmpty()) {
    return false;
  }
  const heap::attachments::Store store(attachments);
  for(const QString& ref : heap::attachments::linkedFilesIn(notes.at(row).body)) {
    if(!heap::attachments::exportVaultAttachment(store, QFileInfo(path).dir(), ref)) {
      return false;
    }
  }
  QSaveFile f(path);
  if(!f.open(QIODevice::WriteOnly)) {
    return false;
  }
  const QByteArray bytes = files.first().contents.toUtf8();
  return f.write(bytes) == bytes.size() && f.commit();
}

QVariantMap heap::notes::VaultWork::exportFolder(const QString& subfolder) const {
  QVariantMap out{{"written", 0}, {"skipped", 0}};
  const QString path = folderUrl.isLocalFile() ? folderUrl.toLocalFile() : folderUrl.toString();
  const QDir parent(path);
  if(path.isEmpty() || !parent.exists()) {
    out["error"] = message("notes.vault.badFolder");
    return out;
  }

  // Never into files that are already there. An export goes into a folder of
  // its own — the name typed into the dialog, or a dated one — and when that
  // name is taken it gets a suffix rather than a merge: the user's own
  // team/Meeting.md must not turn into heap's Meeting.md.
  QString name = subfolder.trimmed();
  if(name.endsWith(QStringLiteral(".md"), Qt::CaseInsensitive)) {
    name.chop(3);
  }
  name = name.trimmed().isEmpty()
             ? QStringLiteral("tabless-notes-%1").arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd-HHmm")))
             : heap::notes::detail::sanitiseFileName(name);
  QString target = name;
  for(int n = 2; parent.exists(target); ++n) {
    target = QStringLiteral("%1 %2").arg(name).arg(n);
  }
  if(!parent.mkpath(target)) {
    out["error"] = message("notes.vault.badFolder");
    return out;
  }
  const QDir root(parent.filePath(target));

  int written = 0;
  QStringList skipped;
  QHash<QString, QString> pathOf;
  for(const heap::notes::VaultFile& file : heap::notes::exportVault(notes)) {
    const QString full = root.filePath(file.path);
    QDir().mkpath(QFileInfo(full).absolutePath());
    // The folder is new, so nothing should be here. If something is — two
    // names the filesystem folds together — skip rather than overwrite.
    if(QFileInfo::exists(full)) {
      skipped.append(file.path);
      continue;
    }
    // QSaveFile, like every other write in this app: a half-written note is
    // worse than one that was not exported.
    QSaveFile f(full);
    if(!f.open(QIODevice::WriteOnly)) {
      skipped.append(file.path);
      continue;
    }
    // attachments/ sits at the root of the export, so a note in team/ links
    // its files as ../attachments/<id>: relative to the file, which is how
    // every other editor resolves it. Import reads it back.
    const QString up = QStringLiteral("../").repeated(static_cast<int>(file.path.count(QLatin1Char('/'))));
    const QByteArray bytes = heap::attachments::prefixRefLinks(file.contents, up).toUtf8();
    if(f.write(bytes) == bytes.size() && f.commit()) {
      written++;
      pathOf.insert(file.noteId, file.path);
    } else {
      skipped.append(file.path);
    }
  }

  // Export is an independent copy. It must not move any source binding
  // or make a local edit look identical to the last file read.
  QSet<QString> attachmentIds;
  for(const Note& n : notes) {
    if(pathOf.contains(n.id)) {
      for(const QString& id : heap::attachments::linkedFilesIn(n.body)) {
        attachmentIds.insert(id);
      }
    }
  }
  QStringList missing;
  const heap::attachments::Store store(attachments);
  for(const QString& id : attachmentIds) {
    if(!heap::attachments::exportVaultAttachment(store, root, id)) {
      missing.append(id);
    }
  }
  out["missing"] = missing;
  out["missingCount"] = static_cast<int>(missing.size());
  const int files = static_cast<int>(attachmentIds.size() - missing.size());

  out["written"] = written;
  out["skippedFiles"] = skipped;
  out["skipped"] = static_cast<int>(skipped.size());
  out["attachments"] = files;
  out["folder"] = QDir::toNativeSeparators(root.absolutePath());
  return out;
}
