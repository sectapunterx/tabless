#include "StateSerializer.h"

#include "storage/Attachments.h"
#include "storage/LocalReset.h"
#include "storage/Snapshots.h"
#include "storage/StateIO.h"

#include <QCryptographicHash>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <QTemporaryDir>
#include <QUuid>

#include <algorithm>
#include <ranges>
#include <utility>

namespace heap::storage {

namespace {
const auto kState = QStringLiteral("state.json");
const auto kScope = QString::fromLatin1(kCredentialScopeFile);

bool link(const QFileInfo& item) {
  return item.isSymLink() || item.isJunction() || item.isShortcut() || item.isAlias();
}

bool within(const QString& root, const QFileInfo& item) {
  // Check every ancestor again before cleanup. A replaced parent must not
  // turn a reviewed file name into a path outside the data directory.
  if(link(item) || !item.exists()) {
    return false;
  }
  const auto canonical = item.canonicalFilePath();
  return canonical.startsWith(root + QLatin1Char('/')) && canonical == item.absoluteFilePath();
}

QString safeRoot(const QString& path) {
  const auto normalized = QDir::fromNativeSeparators(path);
  const QFileInfo folder(normalized);
  if(!QDir::isAbsolutePath(normalized) || normalized.startsWith(QLatin1String("//")) || normalized.contains(QLatin1String("/../")) ||
     link(folder) || !folder.isDir() || !folder.isReadable() || !folder.isWritable()) {
    return {};
  }
  auto root = folder.canonicalFilePath();
  const auto requested = QDir::cleanPath(folder.absoluteFilePath());
#ifdef Q_OS_WIN
  const bool direct = requested.compare(root, Qt::CaseInsensitive) == 0;
#elif defined(Q_OS_MACOS)
  // Standard macOS temporary roots resolve through /private.
  const bool direct =
      requested == root || ((requested.startsWith("/var/") || requested.startsWith("/tmp/")) && root == "/private" + requested);
#else
  const bool direct = requested == root;
#endif
  if(!direct) {
    return {};
  }
  if(root.isEmpty() || QDir(root).isRoot() || root.startsWith(QLatin1String("//")) || root == QDir::home().canonicalPath()) {
    return {};
  }
  return root;
}

QByteArray readBounded(const QString& path, qint64 limit) {
  QFile file(path);
  if(!file.open(QIODevice::ReadOnly)) {
    return {};
  }
  const auto size = file.size();
  if(size <= 0 || size > limit) {
    return {};
  }
  const auto bytes = file.read(size);
  return file.error() == QFile::NoError && bytes.size() == size && file.atEnd() ? bytes : QByteArray();
}

bool recognized(const QString& name, bool directory) {
  static const QSet<QString> folders{"attachments", "backups", "history", "sync", "vault-backups", "workspace"};
  static const QSet<QString> files{"autosync.json",
                                   "ci-seen.json",
                                   "dev_breadcrumbs.json",
                                   "feature-pause.json",
                                   "git-worktrees.ini",
                                   "inbox.json",
                                   "reminders.json",
                                   "jira-fields.ini",
                                   "review-baselines.ini",
                                   "review-reading.ini",
                                   "review-worktrees.ini",
                                   "snoozes.json",
                                   "ticket-comments.json",
                                   "tracker-images.json",
                                   "vault-live.ini",
                                   "vault-roots.ini",
                                   kScope};
  static const QRegularExpression corrupt(QStringLiteral(R"(^state\.corrupt-\d{8}-\d{6}(?:-\d+)?\.json$)"));
  return directory ? folders.contains(name) : files.contains(name) || corrupt.match(name).hasMatch();
}

bool managedGitEntry(const QString& name, bool folder) {
  // Only Tabless's hashed sync cache. A developer checkout, stale temporary
  // checkout, linked worktree or unrelated file must not be erased.
  static const QRegularExpression directories(QStringLiteral(
      R"(^sync/[0-9a-f]{64}(?:/base|/work(?:/objects\.git(?:/(?:branches|hooks|info|objects(?:/[0-9a-f]{2}|/info|/pack)?|refs(?:/heads|/tags|/remotes(?:/sync(?:/[^/]+)*)?)?|logs(?:/refs(?:/remotes(?:/sync(?:/[^/]+)*)?)?)?))?)?)?$)"));
  static const QRegularExpression contents(QStringLiteral(
      R"(^sync/[0-9a-f]{64}/(?:base/(?:base|pending-profiles)\.json|work/objects\.git/(?:HEAD|config|description|packed-refs|FETCH_HEAD|shallow|info/(?:exclude|refs)|hooks/[\w-]+\.sample|(?:logs/)?refs/remotes/sync/.+|objects/(?:[0-9a-f]{2}/(?:[0-9a-f]{38}|[0-9a-f]{62})|pack/pack-[0-9a-f]+\.(?:pack|idx|rev|bitmap)|info/(?:commit-graph|packs))))$)"));
  return (folder ? directories : contents).match(name).hasMatch();
}

bool ownedChild(const QString& relative, bool folder) {
  const auto first = relative.section(QLatin1Char('/'), 0, 0);
  const auto rest = relative.mid(first.size() + 1);
  if(first == "sync") {
    return managedGitEntry(relative, folder);
  }
  if(first == "vault-backups") {
    const auto parts = rest.split(QLatin1Char('/'));
    if(QUuid(parts.first()).isNull()) {
      return false;
    }
    return folder ? parts.size() == 1 : parts.size() == 2 && parts.last().endsWith(".md") && !QUuid(parts.last().chopped(3)).isNull();
  }
  if(folder || rest.contains(QLatin1Char('/'))) {
    return false;
  }
  if(first == "attachments") {
    return heap::attachments::isValidId(rest);
  }
  if(first == "history") {
    return heap::history::parseName(rest);
  }
  if(first == "backups") {
    static const QRegularExpression rx(QStringLiteral(R"(^state-(?:premigration-v\d+-)?\d{8}-\d{6}(?:-prerestore)?(?:-\d+)?\.json$)"));
    return rx.match(rest).hasMatch();
  }
  static const QRegularExpression asset(QStringLiteral(R"(^(?:asset|bg)_[a-zA-Z0-9-]+(?:_blur)?\.png$)"));
  return first == "workspace" && asset.match(rest).hasMatch();
}

// The ordinary loader is deliberately tolerant of partial older data. An
// irreversible operation needs positive evidence that its collections were
// recognizable. Keep accepting the legacy single-Markdown-note form.
bool intact(const QJsonObject& root) {
  const auto rows = [](const QJsonValue& value) {
    if(value.isUndefined()) {
      return true;
    }
    const auto list = value.toArray();
    return value.isArray() && std::all_of(list.cbegin(), list.cend(), [](const QJsonValue& row) {
             return row.isObject();
           });
  };
  if(!validateShape(root) || root.value("schemaVersion").toInt() != heap::state::kSchemaVersion ||
     (root.contains("settings") && !root.value("settings").isObject()) || !rows(root.value("events"))) {
    return false;
  }
  for(const auto& item : root.value("profiles").toArray()) {
    const auto profile = item.toObject();
    if(profile.value("id").toString().isEmpty() || !profile.contains("tasks") ||
       (profile.contains("docs") && !profile.value("docs").isObject()) ||
       (!profile.value("notes").isString() && !rows(profile.value("notes")))) {
      return false;
    }
    for(const auto* name : {"tasks", "people", "statuses", "docPages", "statusLog", "waitingOn", "savedViews"}) {
      if(!rows(profile.value(QLatin1String(name)))) {
        return false;
      }
    }
  }
  return true;
}

bool sameFolder(const QString& path) {
  return !path.isEmpty() && safeRoot(path) == path;
}

bool moveEntry(const QString& from, const QString& to) {
  const QFileInfo target(to);
  return !link(target) && !target.exists() && QDir().rename(from, to);
}
}  // namespace

bool LocalReset::inspect(QVector<Entry>& entries, QString* obstacle) const {
  if(!sameFolder(m_root) || !interruptedReset(m_root).isEmpty()) {
    *obstacle = m_root;
    return false;
  }
  // Breadth first. Parents precede children so a reverse walk can remove
  // individual verified members and afterwards only empty directories.
  QStringList pending{QString()};
  while(!pending.isEmpty()) {
    const QString relative = pending.takeFirst();
    const QDir folder(relative.isEmpty() ? m_root : QDir(m_root).filePath(relative));
    if(!relative.isEmpty() && !within(m_root, QFileInfo(folder.absolutePath()))) {
      *obstacle = folder.absolutePath();
      return false;
    }
    const auto items = folder.entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot, QDir::Name);
    for(const auto& item : items) {
      const auto name = relative.isEmpty() ? item.fileName() : relative + QLatin1Char('/') + item.fileName();
      if(relative.isEmpty()) {
        if(name == ".git" || name.startsWith(".stdin-") || name.startsWith(".tabless-residue-")) {
          *obstacle = item.absoluteFilePath();
          return false;
        }
        // Unrelated top-level names (including exports, logs and other apps)
        // are never traversed, renamed or included in the cleanup manifest.
        if(!recognized(name, true) && !recognized(name, false)) {
          continue;
        }
      }
      const bool dir = item.isDir();
      if(!within(m_root, item) || !item.isReadable() || (!dir && !item.isFile()) ||
         !(relative.isEmpty() ? recognized(name, dir) : ownedChild(name, dir))) {
        *obstacle = item.absoluteFilePath();
        return false;
      }
      if(name == kScope) {
        const auto id = readBounded(item.absoluteFilePath(), 36);
        const auto parsed = QUuid::fromString(QString::fromLatin1(id));
        if(parsed.isNull() || parsed.toString(QUuid::WithoutBraces).toLatin1() != id) {
          *obstacle = item.absoluteFilePath();
          return false;
        }
      }
      if(dir) {
        if(name.endsWith("/work/objects.git")) {
          const QFileInfo config(QDir(item.absoluteFilePath()).filePath("config"));
          const auto bytes = within(m_root, config) ? readBounded(config.absoluteFilePath(), 65536) : QByteArray();
          if(!bytes.contains("[core]") || !bytes.contains("bare = true") || bytes.contains("[remote ")) {
            *obstacle = item.absoluteFilePath();
            return false;
          }
        }
        pending.append(name);
      }
      entries.append({name, dir ? -1 : item.size(), dir ? QDateTime() : item.lastModified()});
    }
  }
  return true;
}

bool LocalReset::matchesState(const QByteArray& state) const {
  return !state.isEmpty() && QCryptographicHash::hash(state, QCryptographicHash::Sha256) == m_digest;
}

std::shared_ptr<const LocalReset> LocalReset::prepare(
    const QString& directory, const QStringList& profiles, const QString& active, const QByteArray& replacement, QString* obstacle) {
  auto plan = std::shared_ptr<LocalReset>(new LocalReset);
  plan->m_root = safeRoot(directory);
  *obstacle = directory;
  if(plan->m_root.isEmpty() || profiles.isEmpty() || active.isEmpty() || !plan->inspect(plan->m_entries, obstacle)) {
    return {};
  }
  const QFileInfo state(QDir(plan->m_root).filePath(kState));
  *obstacle = state.absoluteFilePath();
  if(!within(plan->m_root, state) || !state.isFile() || !state.isReadable() || !state.isWritable()) {
    return {};
  }
  const auto bytes = readBounded(state.absoluteFilePath(), history::kMaxSnapshotBytes);
  const auto current = QJsonDocument::fromJson(bytes).object();
  const auto fresh = QJsonDocument::fromJson(replacement).object();
  if(!intact(current) || !intact(fresh) || current.value("activeProfileId").toString() != active ||
     fresh.value("profiles").toArray().size() != 1 || fresh.value("activeProfileId").toString() != "default" ||
     fresh.value("profiles").toArray().first().toObject().value("id").toString() != "default") {
    return {};
  }
  QStringList ids;
  for(const auto& row : current.value("profiles").toArray()) {
    ids.append(row.toObject().value("id").toString());
  }
  if(ids != profiles || !ids.contains(active) || ids.contains(QString()) || ids.removeDuplicates() != 0) {
    return {};
  }
  plan->m_digest = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
  plan->m_replacement = replacement;
  obstacle->clear();
  return plan;
}

LocalReset::Result LocalReset::apply(const Check& check) const {
  const QDir root(m_root);
  const auto current = root.filePath(kState);
  const auto scope = root.filePath(kScope);
  const auto allowed = [&check](Step step, const QString& name) {
    return !check || check(step, name);
  };
  const auto unchanged = [&] {
    return sameFolder(m_root) && within(m_root, QFileInfo(current)) && matchesState(readBounded(current, history::kMaxSnapshotBytes));
  };
  QVector<Entry> fresh;
  QString obstacle;
  if(!inspect(fresh, &obstacle) || fresh != m_entries || !unchanged()) {
    return {Status::Refused, obstacle.isEmpty() ? m_root : obstacle};
  }

  QTemporaryDir holding(root.filePath(".tabless-reset-XXXXXX"));
  holding.setAutoRemove(false);
  if(!holding.isValid() || !within(m_root, QFileInfo(holding.path()))) {
    return {Status::Refused, m_root};
  }
  const auto stage = holding.path();
  const auto oldState = holding.filePath(kState);
  const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces).toLatin1();
  QStringList moved;
  bool newScope = false;
  const auto rollback = [&]() -> Result {
    if(!sameFolder(stage) || !sameFolder(m_root)) {
      return {Status::Incomplete, stage};
    }
    bool ok = true;
    if(newScope) {
      ok = within(m_root, QFileInfo(scope)) && readBounded(scope, 64) == id && QFile::remove(scope);
    }
    for(const auto& name : std::views::reverse(std::as_const(moved))) {
      const auto original = holding.filePath(name);
      if(!allowed(Step::Rollback, name) || !within(stage, QFileInfo(original)) || !moveEntry(original, root.filePath(name))) {
        ok = false;
      }
    }
    if(!ok || !unchanged()) {
      return {Status::Incomplete, stage};
    }
    if(QFileInfo::exists(oldState) && within(stage, QFileInfo(oldState))) {
      QFile::remove(oldState);
    }
    return QDir().rmdir(stage) ? Result{Status::RolledBack, m_root} : Result{Status::Incomplete, stage};
  };

  // state.json stays live until all participants have moved and an exact
  // rollback copy exists. Nothing here follows an exported file or a link.
  if(!QFile::copy(current, oldState) || !matchesState(readBounded(oldState, history::kMaxSnapshotBytes))) {
    return rollback();
  }
  for(const auto& item : m_entries) {
    if(item.name.contains(QLatin1Char('/'))) {
      continue;
    }
    const auto source = root.filePath(item.name);
    if(!allowed(Step::Stage, item.name) || !within(m_root, QFileInfo(source)) || !sameFolder(stage) ||
       !moveEntry(source, holding.filePath(item.name))) {
      return rollback();
    }
    moved.append(item.name);
  }

  LocalReset quarantined;
  quarantined.m_root = stage;
  QVector<Entry> arrived;
  if(!quarantined.inspect(arrived, &obstacle) || arrived != m_entries || !unchanged() || QFileInfo::exists(scope) ||
     link(QFileInfo(scope)) || !writeAtomically(scope, id)) {
    return rollback();
  }
  newScope = true;
  const auto isolated = [&] {
    if(!within(m_root, QFileInfo(scope)) || readBounded(scope, 64) != id) {
      return false;
    }
    // A file that appeared after staging must never be attached to a fresh
    // profile with the same default ID. Check both sides of the commit.
    const auto entries = QDir(m_root).entryList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot);
    return std::ranges::none_of(entries, [](const QString& name) {
      return name != kScope && (recognized(name, true) || recognized(name, false) || name.startsWith(".stdin-") || name == ".git");
    });
  };
  if(!allowed(Step::Replace, kState) || !isolated() || !unchanged() || !writeAtomically(current, m_replacement)) {
    return rollback();
  }
  if(!isolated() || !within(m_root, QFileInfo(current)) || readBounded(current, history::kMaxSnapshotBytes) != m_replacement ||
     !sameFolder(stage)) {
    return {Status::Incomplete, stage};
  }

  // Commit is complete. A cleanup failure from here on must never bring back
  // the old workspace or authorize a later launch to erase the remaining files.
  const auto residue = root.filePath(".tabless-residue-" + QUuid::createUuid().toString(QUuid::Id128));
  if(!moveEntry(stage, residue) || !sameFolder(residue)) {
    return {Status::Incomplete, stage};
  }
  const QDir old(residue);
  for(const auto& entry : std::views::reverse(std::as_const(m_entries))) {
    const auto path = old.filePath(entry.name);
    const QFileInfo original(path);
    if(!allowed(Step::Cleanup, entry.name) || !within(residue, original)) {
      return {Status::Residue, residue};
    }
    if(entry.size < 0) {
      if(!original.isDir() || !QDir().rmdir(path)) {
        return {Status::Residue, residue};
      }
    } else if(!original.isFile() || original.size() != entry.size || original.lastModified() != entry.modified || !QFile::remove(path)) {
      return {Status::Residue, residue};
    }
  }
  const auto copy = old.filePath(kState);
  if(!within(residue, QFileInfo(copy)) || !matchesState(readBounded(copy, history::kMaxSnapshotBytes)) || !QFile::remove(copy) ||
     !QDir().rmdir(residue)) {
    return {Status::Residue, residue};
  }
  return {Status::Clean, m_root};
}
}  // namespace heap::storage
