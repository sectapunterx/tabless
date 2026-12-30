#include "AppController.h"
#include "ReviewWorktree.h"

#include "git/ForgeApi.h"
#include "git/GitCommand.h"
#include "git/RemoteRepo.h"

#include <QCryptographicHash>
#include <QDesktopServices>
#include <QDir>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QJsonArray>
#include <QJsonDocument>
#include <QPromise>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QThreadPool>
#include <QUrl>

namespace {

QString nativeFolder(const QString& value) {
  if(value.startsWith(QLatin1String("file:"), Qt::CaseInsensitive)) {
    const QUrl url(value);
    return url.isLocalFile() ? url.toLocalFile() : QString();
  }
  return value;
}

QString fromGit(const QString& value) {
#ifdef Q_OS_WIN
  // Git for Windows emits C:/…, MSYS2 emits /c/… for the same checkout.
  if(value.size() > 2 && value[0] == '/' && value[1].isLetter() && value[2] == '/') {
    return value.mid(1, 1).toUpper() + ":" + value.mid(2);
  }
#endif
  return QDir::fromNativeSeparators(value);
}

QString folder(const QString& path) {
  if(!QDir::isAbsolutePath(path) || path.contains(QChar::Null) || path.contains('\n') || path.contains('\r')) {
    return {};
  }
  const QFileInfo dir(path);
  return dir.isDir() ? dir.canonicalFilePath() : QString();
}

bool sameFolder(const QString& a, const QString& b) {
  return !a.isEmpty() && !b.isEmpty() && QFileInfo(a) == QFileInfo(b);
}

QString marker(const heap::git::ReviewTree& tree, const QString& common) {
  const auto json = QJsonDocument(QJsonArray{tree.address, tree.head, common, tree.destination}).toJson(QJsonDocument::Compact);
  return QStringLiteral("created/") + QString::fromLatin1(QCryptographicHash::hash(json, QCryptographicHash::Sha256).toHex());
}

bool belongsTo(const QString& remote, const heap::git::ForgePrRef& ref, const QUrl& expected) {
  const auto origin = heap::git::forgeRepoFromRemoteUrl(remote);
  if(!origin.valid() || origin.host != expected.host().toLower() ||
     origin.path.compare(ref.project, ref.glab ? Qt::CaseSensitive : Qt::CaseInsensitive) != 0) {
    return false;
  }
  if(origin.webRoot.isEmpty()) {
    // SCP or SSH. Compare the project and host, not the SSH port to the web port.
    return !remote.contains("://") || remote.startsWith("ssh://", Qt::CaseInsensitive);
  }
  const QUrl web(origin.webRoot);
  return web.scheme() == expected.scheme() &&
         web.port(web.scheme() == "http" ? 80 : 443) == expected.port(expected.scheme() == "http" ? 80 : 443);
}

QProcessEnvironment worktreeEnvironment() {
  auto env = QProcessEnvironment::systemEnvironment();
  // A launch from another working tree (e.g. an IDE's terminal or a Git
  // hook) must not redirect a command into its index or object store.
  for(const auto* key : {"GIT_DIR",
                         "GIT_WORK_TREE",
                         "GIT_INDEX_FILE",
                         "GIT_COMMON_DIR",
                         "GIT_OBJECT_DIRECTORY",
                         "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                         "GIT_NAMESPACE",
                         "GIT_PREFIX",
                         "GIT_CONFIG_COUNT",
                         "GIT_CONFIG_PARAMETERS"}) {
    env.remove(QString::fromLatin1(key));
  }
  env.insert("LC_ALL", "C");
  env.insert("GIT_OPTIONAL_LOCKS", "0");
  env.insert("GIT_NO_LAZY_FETCH", "1");
  env.insert("GIT_NO_REPLACE_OBJECTS", "1");
  env.insert("GIT_LFS_SKIP_SMUDGE", "1");
  env.insert("GCM_INTERACTIVE", "Never");
  return env;
}

}  // namespace

namespace heap::git {

ReviewTree reviewTree(ReviewTree tree, TreeAction action, const std::shared_ptr<std::atomic_bool>& cancelled) {
  const auto confirmed = tree;
  tree.error.clear();
  tree.exists = false;
  tree.dirty = false;
  tree.fetch = false;
  const auto reject = [&tree](const QString& code) {
    tree.error = QStringLiteral("review.tree.") + code;
    return tree;
  };
  const auto stopped = [&]() {
    return cancelled && cancelled->load();
  };
  const auto git = QStandardPaths::findExecutable("git");
  if(git.isEmpty()) {
    return reject("noGit");
  }
  static const QRegularExpression oid(QStringLiteral("\\A(?:[0-9a-f]{40}|[0-9a-f]{64})\\z"));
  const QUrl url(tree.url);
  const auto ref = parseForgePrUrl(tree.url);
  if(!ref.valid() || !oid.match(tree.head).hasMatch() || tree.address.isEmpty() || tree.dataDir.isEmpty() ||
     (url.scheme() != "https" && url.scheme() != "http") || !url.userInfo().isEmpty()) {
    return reject("moved");
  }
  tree.repo = folder(nativeFolder(tree.repo));
  if(tree.repo.isEmpty()) {
    return reject("invalid");
  }
  const auto env = worktreeEnvironment();
  const auto run = [&](const QStringList& args, int timeout = 12000, bool altering = false) {
    if(stopped()) {
      return ProcOut{};
    }
    QStringList params{"-c",
                       "core.hooksPath=/dev/null",
                       "-c",
                       "core.fsmonitor=false",
                       "-c",
                       "submodule.recurse=false",
                       "-c",
                       "protocol.file.allow=never",
                       "-c",
                       "protocol.ext.allow=never"};
    params.append(args);
    // Once a local add/remove starts, let Git finish writing its metadata
    // even if the user dismisses the window. No follow-up operation is queued.
    return runGitCmd(git, tree.repo, params, altering ? std::shared_ptr<std::atomic_bool>{} : cancelled, env, timeout);
  };
  const auto top = run({"rev-parse", "--show-toplevel"});
  if(!top.ok || !sameFolder(fromGit(top.out), tree.repo)) {
    return reject("invalid");
  }
  const auto commonDir = run({"rev-parse", "--git-common-dir"});
  const auto common = folder(QDir(tree.repo).absoluteFilePath(fromGit(commonDir.out)));
  if(!commonDir.ok || common.isEmpty()) {
    return reject("invalid");
  }

  // A fork can have its own origin and the MR on upstream. Look at fetch
  // URLs, never pass a URL taken from a ticket to Git or persist it.
  const auto remotes = run({"remote", "-v"});
  if(!remotes.ok) {
    return reject("invalid");
  }
  QStringList matches;
  static const QRegularExpression fetchLine(QStringLiteral("^([a-zA-Z0-9_][a-zA-Z0-9._/-]*)\\s+(.+) \\(fetch\\)$"));
  for(const auto& line : remotes.out.split('\n')) {
    const auto match = fetchLine.match(line.trimmed());
    if(match.hasMatch() && belongsTo(match.captured(2), ref, url)) {
      matches.append(match.captured(1));
    }
  }
  if(matches.isEmpty()) {
    return reject("wrongRepo");
  }
  if(matches.size() != 1) {
    return reject("ambiguous");
  }
  tree.remote = matches.first();
  const auto parent = tree.parent.isEmpty() ? QFileInfo(tree.repo).absolutePath() : nativeFolder(tree.parent);
  tree.parent = folder(parent);
  if(tree.parent.isEmpty()) {
    return reject("parent");
  }
  const auto prefix = QDir(tree.repo).dirName().left(54);
  const auto name =
      QStringLiteral("%1-%2-%3-%4")
          .arg(prefix, ref.glab ? QStringLiteral("mr") : QStringLiteral("pr"), QString::number(ref.number), tree.head.left(10));
  tree.destination = QDir(tree.parent).filePath(name);
  // Nested checkouts put an untracked folder inside the user's project.
  // Linked worktrees can also be nested in another worktree of this repo.
  const auto registry = run({"worktree", "list", "--porcelain", "-z"});
  if(!registry.ok) {
    return reject("invalid");
  }
  bool ours = false;
  bool detached = false;
  bool locked = false;
  QString head;
  for(const auto& row : registry.out.split(QChar::Null)) {
    if(row.startsWith("worktree ")) {
      const auto root = QDir::cleanPath(fromGit(row.mid(9)));
      const auto relative = QDir(root).relativeFilePath(tree.destination);
      if(relative != "." && relative != ".." && !relative.startsWith("../") && !QDir::isAbsolutePath(relative)) {
        return reject("nested");
      }
      ours = relative == ".";
      if(ours) {
        tree.exists = true;
      }
    } else if(ours) {
      if(row.startsWith("HEAD ")) {
        head = row.mid(5);
      }
      if(row == "detached") {
        detached = true;
      }
      if(row.startsWith("locked") || row.startsWith("prunable")) {
        locked = true;
      }
    }
  }

  QSettings created(tree.dataDir + "/review-worktrees.ini", QSettings::IniFormat);
  const auto key = marker(tree, common);
  const QFileInfo target(tree.destination);
  if(target.isSymLink() || target.isJunction() || target.exists() != tree.exists) {
    return reject("occupied");
  }
  if(tree.exists) {
    if(!created.value(key).toBool() || !detached || locked || head != tree.head ||
       !sameFolder(folder(tree.destination), tree.destination)) {
      return reject("occupied");
    }
    const auto gitdir = run({"-C", tree.destination, "rev-parse", "--git-common-dir"});
    if(!gitdir.ok || !sameFolder(folder(QDir(tree.destination).absoluteFilePath(fromGit(gitdir.out))), common)) {
      return reject("occupied");
    }
    const auto status = run(
        {"-C", tree.destination, "status", "--porcelain", "--ignored=matching", "--untracked-files=normal", "--ignore-submodules=none"});
    tree.dirty = !status.ok || !status.out.isEmpty();
  } else {
    const auto available = run({"cat-file", "-t", tree.head});
    if(available.ok && available.out != "commit") {
      return reject("moved");
    }
    tree.fetch = !available.ok;
  }
  if(action == TreeAction::Inspect) {
    return tree;
  }
  if(stopped() || confirmed.repo != tree.repo || confirmed.remote != tree.remote || confirmed.destination != tree.destination ||
     confirmed.exists != tree.exists || (tree.fetch && !confirmed.fetch)) {
    return reject("moved");
  }
  if(action == TreeAction::Remove) {
    if(!tree.exists || confirmed.dirty || tree.dirty) {
      return reject("dirty");
    }
    // Never force removal, delete a branch, or run prune on unrelated trees.
    if(!run({"worktree", "remove", "--", tree.destination}, 120000, true).ok) {
      return reject("removeFailed");
    }
    created.remove(key);
    created.sync();
    tree.exists = false;
    return tree;
  }
  if(tree.exists || action != TreeAction::Create) {
    return reject("occupied");
  }
  if(tree.fetch) {
    const auto reference = QStringLiteral("refs/%1/%2/head").arg(ref.glab ? "merge-requests" : "pull").arg(ref.number);
    // Keep configured tracking branches, tags and FETCH_HEAD untouched.
    if(!run({"fetch",
             "--no-tags",
             "--no-write-fetch-head",
             "--no-recurse-submodules",
             "--no-prune",
             "--no-auto-gc",
             "--refmap=",
             tree.remote,
             reference},
            120000)
            .ok) {
      return reject("fetchFailed");
    }
    const auto type = run({"cat-file", "-t", tree.head});
    if(!type.ok || type.out != "commit") {
      return reject("moved");
    }
    tree.fetch = false;
  }
  if(!run({"worktree", "add", "--quiet", "--detach", "--", tree.destination, tree.head}, 120000, true).ok) {
    return reject("addFailed");
  }
  tree.exists = true;
  created.setValue(key, true);
  created.sync();
  if(created.status() != QSettings::NoError) {
    return reject("recordFailed");
  }
  return tree;
}

}  // namespace heap::git

ReviewWorktree::~ReviewWorktree() {
  if(m_cancelled) {
    m_cancelled->store(true);
  }
}

bool ReviewWorktree::busy() const {
  return m_cancelled != nullptr;
}

QVariantMap ReviewWorktree::plan() const {
  return {{"repo", m_tree.repo},
          {"destination", m_tree.destination},
          {"remote", m_tree.remote},
          {"error", m_tree.error},
          {"fetch", m_tree.fetch},
          {"exists", m_tree.exists},
          {"dirty", m_tree.dirty}};
}

void ReviewWorktree::clear() {
  if(m_cancelled) {
    m_cancelled->store(true);
  }
  m_cancelled.reset();
  m_controller.clear();
  m_tree = {};
  m_id.clear();
  m_key.clear();
  emit changed();
}

bool ReviewWorktree::current() const {
  if(!m_controller || m_key.isEmpty() || m_tree.address.isEmpty() || m_tree.head.isEmpty()) {
    return false;
  }
  const auto target = m_controller->reviewTarget(m_id);
  return target.value("key") == m_key && target.value("returnAddress") == m_tree.address && target.value("url") == m_tree.url &&
         target.value("head") == m_tree.head && !target.value("moved").toBool() && target.value("open").toBool();
}

void ReviewWorktree::inspect(
    QObject* controller, const QString& id, const QString& key, const QString& head, const QString& repo, const QString& parent) {
  if(busy()) {
    return;
  }
  m_controller = qobject_cast<AppController*>(controller);
  m_id = id;
  m_key = key;
  m_tree = {};
  if(!m_controller) {
    emit changed();
    return;
  }
  const auto target = m_controller->reviewTarget(m_id);
  m_tree.repo = repo;
  m_tree.parent = parent;
  m_tree.url = target.value("url").toString();
  m_tree.head = head;
  m_tree.address = target.value("returnAddress").toString();
  m_tree.dataDir = m_controller->dataDir();
  launch(heap::git::TreeAction::Inspect);
}

void ReviewWorktree::execute(bool remove) {
  if(busy() || !m_tree.error.isEmpty() || m_tree.destination.isEmpty() || remove != m_tree.exists) {
    return;
  }
  launch(remove ? heap::git::TreeAction::Remove : heap::git::TreeAction::Create);
}

void ReviewWorktree::launch(heap::git::TreeAction action) {
  using namespace heap::git;
  if(!current()) {
    m_tree.error = "review.tree.moved";
    emit changed();
    return;
  }
  const auto token = std::make_shared<std::atomic_bool>(false);
  m_cancelled = token;
  auto* work = new QFutureWatcher<ReviewTree>(this);
  connect(work, &QFutureWatcher<ReviewTree>::finished, this, [this, work, token, action] {
    work->deleteLater();
    if(token != m_cancelled) {
      return;
    }
    m_cancelled.reset();
    if(!current()) {
      clear();
      return;
    }
    m_tree = work->result();
    const auto done = m_tree.error.isEmpty();
    emit changed();
    if(done) {
      const char* const change = action == TreeAction::Create ? "create" : "remove";
      emit finished(action == TreeAction::Inspect ? "inspect" : change);
    }
  });
  const auto promise = std::make_shared<QPromise<ReviewTree>>();
  promise->start();
  work->setFuture(promise->future());
  QThreadPool::globalInstance()->start(
      [promise, tree = m_tree, action, token] {
        promise->addResult(reviewTree(tree, action, token));
        promise->finish();
      },
      -1);
  emit changed();
}

bool ReviewWorktree::reveal() {
  return !busy() && current() && m_tree.exists && m_tree.error.isEmpty() &&
         QDesktopServices::openUrl(QUrl::fromLocalFile(m_tree.destination));
}
