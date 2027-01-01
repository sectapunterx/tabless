#include "AppController.h"

#include "git/BranchTaskMatcher.h"
#include "git/BranchTaskResolve.h"
#include "git/BranchTodoScanner.h"
#include "git/GitWatcher.h"

#include <QDir>
#include <QSettings>
#include <QThread>
#include <QUrl>
#include <QUuid>

#include <algorithm>
#include <memory>
#include <utility>

namespace {

bool validBranch(const QString& branch) {
  return !branch.isEmpty() && branch != QLatin1String("(detached HEAD)") && branch != QLatin1String("HEAD");
}

bool sameTask(const Task& t, const QVariantMap& request) {
  return t.id == request.value("taskId").toString() && t.title == request.value("title").toString() &&
         t.branch == request.value("previous").toString() && t.externalUrl == request.value("url").toString();
}

// Both directions belong to one choice and one QSettings atomic sync.
// A failed write must also be rolled back in the process-wide INI cache.
bool replaceLinks(QSettings& links, const QVariantMap& before, const QVariantMap& after) {
  const auto apply = [&links](const QVariantMap& values) {
    for(auto it = values.cbegin(); it != values.cend(); ++it) {
      if(it.value().isValid()) {
        links.setValue(it.key(), it.value());
      } else {
        links.remove(it.key());
      }
    }
    links.sync();
  };
  if(links.status() != QSettings::NoError) {
    return false;
  }
  apply(after);
  if(links.status() == QSettings::NoError) {
    return true;
  }
  apply(before);
  return false;
}

bool bindTree(const QString& dir,
              const QString& owner,
              const QString& id,
              const QString& branch,
              const QString& tree,
              const QString& fingerprint,
              heap::undo::WorktreeChanges* record) {
  QSettings links(dir + QStringLiteral("/git-worktrees.ini"), QSettings::IniFormat);
  const QVariantMap target{{heap::git::worktreeForTaskKey(owner, id, branch), tree},
                           {heap::git::worktreeLinkKey(owner, tree, branch), QStringList{id, fingerprint}}};
  QVariantMap before;
  for(auto it = target.cbegin(); it != target.cend(); ++it) {
    before.insert(it.key(), links.value(it.key()));
  }
  if(before == target) {
    return links.status() == QSettings::NoError;
  }
  if((record && !record->owner.isEmpty() && record->owner != owner) || !replaceLinks(links, before, target)) {
    return false;
  }
  if(record != nullptr) {
    record->owner = owner;
    record->tickets.insert(id, fingerprint);
    for(auto it = target.cbegin(); it != target.cend(); ++it) {
      if(!record->before.contains(it.key())) {
        record->before.insert(it.key(), before.value(it.key()));
      }
      record->after.insert(it.key(), it.value());
    }
  }
  return true;
}

}  // namespace

bool AppController::replayWorktrees(const heap::undo::Entry& entry, bool backward) {
  const auto stale = [this]() {
    emit toast(tr_("undo.changedSince"), QStringLiteral("warning"));
    return false;
  };
  const auto& change = entry.worktrees;
  if(change.owner != m_activeProfileId) {
    return stale();
  }
  for(auto it = change.tickets.cbegin(); it != change.tickets.cend(); ++it) {
    const int row = m_tasks.indexOfId(it.key());
    if(row < 0 || heap::git::worktreeTicketFingerprint(m_tasks.items().at(row)) != it.value()) {
      return stale();
    }
  }
  // A later tracker refresh, timer start or direct edit is not this action.
  for(const auto& edit : entry.tasks) {
    const int row = m_tasks.indexOfId(edit.id);
    if((row >= 0) != (backward ? edit.existsAfter : edit.existedBefore) ||
       (row >= 0 && !(m_tasks.items().at(row) == (backward ? edit.after : edit.before)))) {
      return stale();
    }
  }
  QSettings links(dataDir() + QStringLiteral("/git-worktrees.ini"), QSettings::IniFormat);
  links.sync();
  const auto& expected = backward ? change.after : change.before;
  for(auto it = expected.cbegin(); it != expected.cend(); ++it) {
    if(links.value(it.key()) != it.value()) {
      return stale();
    }
  }
  if(!replaceLinks(links, expected, backward ? change.before : change.after)) {
    emit toast(tr_("git.work.storage"), QStringLiteral("error"));
    return false;
  }
  return true;
}

QString AppController::knownTaskRepo(const Task& t) const {
  if(!m_gitWatcher) {
    return {};
  }
  const auto state = m_gitWatcher->snapshot();
  const QSettings repos(dataDir() + QStringLiteral("/git-worktrees.ini"), QSettings::IniFormat);
  const auto bound = repos.value(heap::git::worktreeForTaskKey(m_activeProfileId, t.id, t.branch)).toString();
  if(!bound.isEmpty()) {
    return state.contains(bound) && gitTaskForTree(bound, t.branch) == t.id ? bound : QString();
  }
  QString repo;
  for(auto it = state.cbegin(); it != state.cend(); ++it) {
    const auto br = it.value().toMap().value("branch").toString();
    if(br.isEmpty()) {
      continue;
    }
    if((!t.branch.isEmpty() && t.branch != br) || gitTaskForTree(it.key(), br) != t.id) {
      continue;
    }
    if(!repo.isEmpty()) {
      return {};
    }
    repo = it.key();
  }
  return repo;
}

void AppController::requestGitWork(const Task& task, const QString& name) {
  const auto rows = gitRepoChoices();
  if(rows.isEmpty()) {
    emit toast(tr_("git.noRepo"), QStringLiteral("warning"));
    return;
  }
  QString suggested = m_preferredGitTree.isEmpty() ? knownTaskRepo(task) : m_preferredGitTree;
  if(suggested.isEmpty() && rows.size() == 1) {
    suggested = rows.first().toMap().value("repoPath").toString();
  }
  m_gitReview = {{"token", QUuid::createUuid().toString(QUuid::WithoutBraces)},
                 {"owner", m_activeProfileId},
                 {"taskId", task.id},
                 {"binding", heap::git::worktreeTicketFingerprint(task)},
                 {"key", displayKey(task.id)},
                 {"title", task.title},
                 {"url", task.externalUrl},
                 {"previous", task.branch},
                 {"name", name},
                 {"choices", rows},
                 {"suggested", suggested}};
  emit gitWorkRequested(m_gitReview);
}

void AppController::cancelGitWork(const QString& token) {
  if(m_gitReview.value("token").toString() == token) {
    m_gitReview.clear();
  }
}

void AppController::inspectGitWorktree(const QString& token, const QString& path) {
  if(!m_gitWatcher || token.isEmpty() || token != m_gitReview.value("token").toString() ||
     m_activeProfileId != m_gitReview.value("owner").toString() || !m_gitWatcher->watchedRepos().contains(path)) {
    emit gitTreeReviewed(token, path, {});
    return;
  }
  m_gitReview["repo"] = path;
  m_gitReview.remove("tree");
  const auto probe = QUuid::createUuid();
  m_gitReview["probe"] = probe;
  m_gitWatcher->inspectTree(path, [this, token, path, probe](const QVariantMap& tree) {
    if(m_gitReview.value("probe").toUuid() != probe || m_gitReview.value("token").toString() != token) {
      return;
    }
    m_gitReview["tree"] = tree;
    emit gitTreeReviewed(token, path, tree);
  });
}

void AppController::confirmGitWork(const QString& token, const QString& path, const QString& name, bool allowChanges) {
  if(!m_gitWatcher || token.isEmpty() || token != m_gitReview.value("token").toString()) {
    return;
  }
  auto request = std::exchange(m_gitReview, QVariantMap{});
  const auto tree = request.value("tree").toMap();
  const auto scan = request.value("name").toString().isEmpty();
  const int row = m_tasks.indexOfId(request.value("taskId").toString());
  if(row < 0 || !sameTask(m_tasks.items().at(row), request) || m_activeProfileId != request.value("owner").toString() || path.isEmpty() ||
     path != request.value("repo").toString() || !m_gitWatcher->watchedRepos().contains(path) || tree.isEmpty() ||
     name.trimmed().isEmpty() || (!scan && tree.value("dirty").toInt() > 0 && !allowChanges) || m_pendingBranches.contains(path)) {
    emit toast(tr_("git.work.stale"), QStringLiteral("warning"));
    return;
  }
  if(scan) {
    scanReviewedTodos(request, name.trimmed(), allowChanges);
    return;
  }
  request["name"] = name.trimmed();
  m_pendingBranches.insert(path, request);
  // Repeat the read immediately before checkout. Saving the reviewed SHA as
  // the start point also prevents a later moving HEAD becoming the base.
  m_gitWatcher->inspectTree(path, [this, path, token, tree](const QVariantMap& fresh) {
    const auto pending = m_pendingBranches.value(path);
    if(pending.value("token").toString() != token) {
      return;
    }
    const int row = m_tasks.indexOfId(pending.value("taskId").toString());
    if(fresh != tree || row < 0 || !sameTask(m_tasks.items().at(row), pending) || m_activeProfileId != pending.value("owner").toString() ||
       !m_gitWatcher->watchedRepos().contains(path)) {
      m_pendingBranches.remove(path);
      emit toast(tr_("git.work.stale"), QStringLiteral("warning"));
      return;
    }
    m_gitWatcher->createBranch(path, pending.value("name").toString(), nullptr, tree.value("sha").toString());
  });
}

void AppController::finishBranchCreation(const QString& repo, const QString& name, bool ok, const QString& error) {
  if(!m_pendingBranches.contains(repo) || m_pendingBranches.value(repo).value("name").toString() != name) {
    return;
  }
  const auto request = m_pendingBranches.take(repo);
  if(!ok) {
    emit toast(tr_("git.branchFailed").arg(error), QStringLiteral("error"));
    return;
  }
  const QString owner = request.value("owner").toString();
  const QString id = request.value("taskId").toString();
  bool recorded = false;
  if(owner == m_activeProfileId) {
    const int row = m_tasks.indexOfId(id);
    if(row >= 0 && sameTask(m_tasks.items().at(row), request)) {
      auto changed = m_tasks.items().at(row);
      changed.branch = name;
      m_tasks.upsert(changed);
      recorded = true;
    }
  } else {
    for(Profile& p : m_profiles) {
      if(p.id != owner) {
        continue;
      }
      for(Task& task : p.tasks) {
        if(!sameTask(task, request)) {
          continue;
        }
        task.branch = name;
        recorded = true;
        break;
      }
      break;
    }
  }
  const auto label = name + QStringLiteral(" · ") + QDir::toNativeSeparators(repo);
  if(!recorded) {
    emit toast(tr_("git.work.unlinked").arg(label), QStringLiteral("warning"));
    return;
  }
  const bool linked = bindTree(dataDir(), owner, id, name, repo, request.value("binding").toString(), nullptr);
  if(owner == m_activeProfileId) {
    refreshFocusedTaskId();
  }
  scheduleSave();
  if(linked) {
    emit toast(tr_("git.branchCreated").arg(label));
  } else {
    emit toast(tr_("git.branchCreated").arg(label) + QStringLiteral(" · ") + tr_("git.work.storage"), QStringLiteral("warning"));
  }
}

QString AppController::gitTaskForTree(const QString& repo, const QString& branch) const {
  if(!validBranch(branch) || !gitLinksBranches()) {
    return {};
  }
  return heap::git::taskIdForWorktree(dataDir(), m_activeProfileId, repo, branch, taskIdPrefix(), m_tasks.items());
}

void AppController::showGitContext() {
  offerGitContext(m_focusedRepo);
}

void AppController::offerGitContext(const QString& repo, const QString& id, const QString& status) {
  if(!m_gitWatcher) {
    return;
  }
  auto rows = gitRepoChoices();
  if(rows.isEmpty()) {
    emit toast(tr_("git.noRepo"), QStringLiteral("warning"));
    return;
  }
  const int row = m_tasks.indexOfId(id);
  const QString before = row < 0 ? QString() : m_tasks.items().at(row).status;
  m_gitChoice = {{"token", QUuid::createUuid().toString(QUuid::WithoutBraces)},
                 {"owner", m_activeProfileId},
                 {"repo", repo},
                 {"choices", rows},
                 {"link", gitLinksBranches()},
                 {"taskId", id},
                 {"status", status},
                 {"before", before},
                 {"timer", runningTimer()}};
  emit gitContextRequested(m_gitChoice);
}

bool AppController::offerReviewLink(const Task& task, const QString& status) {
  if(!m_gitWatcher || task.archived || !gitLinksBranches()) {
    return false;
  }
  const auto repo = knownTaskRepo(task);
  if(repo.isEmpty()) {
    return false;
  }
  const auto state = m_gitWatcher->snapshot().value(repo).toMap();
  const auto br = state.value("branch").toString();
  if(!state.value("error").toString().isEmpty() || gitTaskForTree(repo, br) != task.id) {
    return false;
  }
  offerGitContext(repo, task.id, status);
  return true;
}

QVariantList AppController::gitTaskOptions(const QString& token, const QString& path, const QString& query, int limit) {
  QVariantList rows;
  if(!m_gitWatcher || token.isEmpty() || token != m_gitChoice.value("token").toString() ||
     m_activeProfileId != m_gitChoice.value("owner").toString()) {
    return rows;
  }
  QVariantMap state;
  for(const auto& item : m_gitChoice.value("choices").toList()) {
    if(item.toMap().value("repoPath").toString() == path) {
      state = item.toMap();
      break;
    }
  }
  if(state.isEmpty()) {
    return rows;
  }
  const auto br = state.value("branch").toString();
  const auto fixedId = m_gitChoice.value("taskId").toString();
  const auto current = gitTaskForTree(path, br);
  auto keys = heap::git::BranchTaskMatcher(collectPrefixes()).explicitKeys(br);
  if(!current.isEmpty() && !keys.contains(current)) {
    keys << current;
  }
  const auto search = query.trimmed();
  const bool address = search.contains(QStringLiteral("://"));
  const qsizetype cap = search.isEmpty() ? m_tasks.items().size() : std::max(1, limit);
  int total = 0;
  int exactCount = 0;
  QVariantList partial;
  QVariantMap snapshots;
  for(const auto& task : m_tasks.items()) {
    if(!fixedId.isEmpty() && task.id != fixedId) {
      continue;
    }
    if(task.archived && task.id != current) {
      continue;
    }
    const bool match =
        task.id == current || (validBranch(br) && task.branch == br) || std::any_of(keys.cbegin(), keys.cend(), [&task](const auto& key) {
          return matchesTaskAddress(task, key);
        });
    if(search.isEmpty() && fixedId.isEmpty() && !match) {
      continue;
    }
    // Search all tasks before limiting visible rows. An exact key (even an
    // ambiguous one) ranks ahead of title fragments and longer key prefixes.
    const bool exact = !search.isEmpty() && matchesTaskAddress(task, search);
    if(address && !exact) {
      continue;
    }
    const auto ticket = displayTicketKey(task);
    const auto key = ticket.isEmpty() ? task.id : ticket;
    const QUrl url(task.externalUrl);
    const auto domain = url.host() + (url.port() > 0 ? QLatin1Char(':') + QString::number(url.port()) : QString{});
    const auto label = QStringList{key, task.title, task.externalMeta.project, domain}.join(QStringLiteral("  ")).trimmed();
    if(!search.isEmpty() && !exact && !label.contains(search, Qt::CaseInsensitive) && !task.id.contains(search, Qt::CaseInsensitive)) {
      continue;
    }
    ++total;
    if(exact) {
      ++exactCount;
    }
    auto& ranked = exact ? rows : partial;
    if(ranked.size() >= cap) {
      continue;
    }
    const QVariantMap option{{"id", task.id},
                             {"label", label},
                             {"title", task.title},
                             {"key", key},
                             {"domain", domain},
                             {"project", task.externalMeta.project},
                             {"branch", task.branch},
                             {"exact", exact},
                             {"current", task.id == current},
                             {"match", match}};
    if(task.id == current) {
      ranked.prepend(option);
    } else {
      ranked.append(option);
    }
    snapshots.insert(task.id,
                     QVariantMap{{"taskId", task.id}, {"title", task.title}, {"url", task.externalUrl}, {"previous", task.branch}});
  }
  while(rows.size() + partial.size() > cap) {
    snapshots.remove(partial.takeLast().toMap().value("id").toString());
  }
  rows += partial;
  if(!rows.isEmpty()) {
    auto first = rows.first().toMap();
    first["total"] = total;
    first["exactCount"] = exactCount;
    rows.first() = first;
  }
  m_gitChoice["snapshot"] = snapshots;
  m_gitChoice["state"] = state;
  return rows;
}

bool AppController::chooseGitTask(const QString& token, const QString& path, const QString& id, bool createBranch) {
  if(!m_gitWatcher || token.isEmpty() || token != m_gitChoice.value("token").toString()) {
    return false;
  }
  const auto request = std::exchange(m_gitChoice, QVariantMap{});
  const auto stale = [this]() {
    emit toast(tr_("git.work.stale"), QStringLiteral("warning"));
    return false;
  };
  const auto before = request.value("state").toMap();
  const auto now = m_gitWatcher->snapshot().value(path).toMap();
  const auto branch = now.value("branch").toString();
  const auto target = request.value("status").toString();
  if(request.value("owner").toString() != m_activeProfileId || now.isEmpty() || before.value("repoPath").toString() != path ||
     now.value("branch") != before.value("branch") || now.value("headSha") != before.value("headSha") ||
     !now.value("error").toString().isEmpty()) {
    return stale();
  }
  if(id.isEmpty() && !createBranch && target.isEmpty()) {
    return selectGitRepo(path);
  }
  const int row = m_tasks.indexOfId(id);
  if(row < 0) {
    return stale();
  }
  auto task = m_tasks.items().at(row);
  if(!sameTask(task, request.value("snapshot").toMap().value(id).toMap())) {
    return stale();
  }
  if(!target.isEmpty() &&
     (request.value("taskId").toString() != id || task.status != request.value("before").toString() || !task.branch.isEmpty() ||
      request.value("repo").toString() != path || gitTaskForTree(path, branch) != id || statusIndexOf(target) < 0 || createBranch)) {
    return stale();
  }
  if(createBranch) {
    m_preferredGitTree = path;
    createBranchForTask(id);
    m_preferredGitTree.clear();
    return true;
  }
  if(!validBranch(branch) || !gitLinksBranches()) {
    return stale();
  }
  {
    const UndoScope changes(this, tr_("task.editUndone").arg(displayKey(id)));
    if(!bindTree(dataDir(), m_activeProfileId, id, branch, path, heap::git::worktreeTicketFingerprint(task), &m_pendingWorktrees)) {
      emit toast(tr_("git.work.storage"), QStringLiteral("error"));
      return false;
    }
    if(task.branch != branch) {
      task.branch = branch;
      m_tasks.upsert(task);
      scheduleSave();
    }
    selectGitRepo(path);
    if(!target.isEmpty()) {
      moveTask(id, target);
    }
  }
  if(target.isEmpty()) {
    openFocusedTask();
  }
  return true;
}

void AppController::scanBranchTodos(const QString& taskId) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || !devToolsSettings().value("branchTodoScan").toBool()) {
    return;
  }
  requestGitWork(m_tasks.items().at(row), {});
}

bool AppController::validTodoScan(const QVariantMap& request) const {
  const auto id = request.value("taskId").toString();
  const int row = m_tasks.indexOfId(id);
  const auto repo = request.value("repo").toString();
  if(!m_gitWatcher || row < 0 || request.value("owner").toString() != m_activeProfileId || !m_gitWatcher->watchedRepos().contains(repo) ||
     !devToolsSettings().value("branchTodoScan").toBool()) {
    return false;
  }
  const auto& task = m_tasks.items().at(row);
  const auto branch = request.value("tree").toMap().value("branch").toString();
  const auto state = m_gitWatcher->snapshot().value(repo).toMap();
  if(!sameTask(task, request) || !validBranch(branch) || !state.value("error").toString().isEmpty() ||
     state.value("branch").toString() != branch || state.value("headSha") != request.value("tree").toMap().value("sha") ||
     (!task.branch.isEmpty() && task.branch != branch)) {
    return false;
  }
  const auto linked = gitTaskForTree(repo, branch);
  if(!linked.isEmpty()) {
    return linked == task.id;
  }
  return !gitLinksBranches() && task.branch == branch;
}

void AppController::scanReviewedTodos(const QVariantMap& request, const QString& base, bool includeUntracked) {
  const auto taskId = request.value("taskId").toString();
  const auto path = request.value("repo").toString();
  const auto token = request.value("token").toString();
  m_todoScans.insert(taskId, request);
  const auto fail = [this, taskId, token](const QString& why) {
    if(m_todoScans.value(taskId).value("token").toString() != token) {
      return;
    }
    m_todoScans.remove(taskId);
    emit branchTodosReady(taskId, {}, tr_(why), true);
  };
  if(!validTodoScan(request)) {
    fail(QStringLiteral("branchTodos.mismatch"));
    return;
  }
  emit branchTodosReady(taskId, {}, tr_("git.work.reading"), false);
  m_gitWatcher->readBranchDiff(
      path,
      base,
      includeUntracked,
      [this, request, taskId, path, base, includeUntracked, token, fail](
          const QByteArray& diff, const QByteArray& files, const QString& error) {
        if(m_todoScans.value(taskId).value("token").toString() != token) {
          return;
        }
        if(!error.isEmpty()) {
          fail(error);
          return;
        }
        struct Batch {
          QVariantList rows;
          QStringList skipped;
          QStringList allowed;
        };
        const auto batch = std::make_shared<Batch>();
        auto* job = QThread::create([batch, diff, files, path, token] {
          auto found = heap::git::parseAddedTodosFromDiff(QString::fromUtf8(diff));
          if(!files.isEmpty()) {
            found += heap::git::untrackedTodos(path, files, &batch->skipped);
          }
          for(const auto& todo : std::as_const(found)) {
            const auto text = (todo.tag + " " + todo.file + ":" + QString::number(todo.line) + " " + todo.text).trimmed();
            batch->allowed.append(text);
            batch->rows.append(QVariantMap{{"item", text}, {"token", token}});
          }
        });
        connect(job, &QThread::finished, job, &QObject::deleteLater);
        connect(job, &QThread::finished, this, [this, batch, request, taskId, token, path, base, includeUntracked, fail]() {
          if(m_todoScans.value(taskId).value("token").toString() != token) {
            return;
          }
          if(!validTodoScan(request)) {
            fail(QStringLiteral("git.work.stale"));
            return;
          }
          m_gitWatcher->inspectTree(
              path, [this, batch, request, taskId, token, path, base, includeUntracked, fail](const QVariantMap& tree) {
                if(m_todoScans.value(taskId).value("token").toString() != token) {
                  return;
                }
                if(!validTodoScan(request) || tree != request.value("tree").toMap()) {
                  fail(QStringLiteral("git.work.stale"));
                  return;
                }
                m_todoScans[taskId]["items"] = batch->allowed;
                auto message = path + QStringLiteral("  ·  ") + tree.value("branch").toString() + QStringLiteral(" ↔ ") + base +
                               QStringLiteral("  ·  ") + tr_(includeUntracked ? "branchTodos.all" : "branchTodos.tracked") +
                               QStringLiteral("  ·  ") + tr_("branchTodos.found").arg(batch->rows.size());
                if(!batch->skipped.isEmpty()) {
                  message += "\n" + tr_("branchTodos.skipped").arg(batch->skipped.size()) + "  " + batch->skipped.join(", ");
                }
                emit branchTodosReady(taskId, batch->rows, message, false);
              });
        });
        job->start(QThread::LowPriority);
      });
}

bool AppController::addBranchTodo(const QString& taskId, const QString& token, const QString& item) {
  const auto request = m_todoScans.value(taskId);
  if(token.isEmpty() || request.value("token").toString() != token || !validTodoScan(request) ||
     !request.value("items").toStringList().contains(item) || item.contains('\n')) {
    emit toast(tr_("git.work.stale"), QStringLiteral("warning"));
    return false;
  }
  const auto& items = m_tasks.items().at(m_tasks.indexOfId(taskId)).local.checklist;
  if(std::any_of(items.cbegin(), items.cend(), [&item](const auto& entry) {
       return entry.text == item;
     })) {
    emit toast(tr_("branchTodos.exists"));
    return true;
  }
  return !addChecklistItems(taskId, {}, item, 1).isEmpty();
}
