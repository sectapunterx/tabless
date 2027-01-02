// CODEOWNERS hints and repositories on an SSH dev server (dogfood
// 2026-10-19).
//
// GitWatcher reads the CODEOWNERS of an open PR's target branch and says who
// owns what it changes; this file keeps those reports per task and turns the
// owners nobody has asked yet into "Кому написать" rows. Each reviewer
// request needs an explicit write grant and confirmation for this version.
// The SSH half is the settings side: the host list
// from ~/.ssh/config and a one-shot "test connection".

#include "AppController.h"

#include "git/BranchTaskMatcher.h"
#include "git/ForgeApi.h"
#include "git/GitRunner.h"
#include "git/GitWatcher.h"
#include "git/RemoteRepo.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QStandardPaths>
#include <QUrl>

#include <algorithm>

namespace {

// A tracker card's owners are asked again at most this often (the forge gate
// in ForgeApi also holds anything that failed lately). Was a minute, which
// with many MR cards and a failing server read as brute force (2026-10-20).
constexpr qint64 kTrackerOwnersEveryMs = 5 * 60'000;

}  // namespace

void AppController::onCodeOwnersUpdated(const QString& repo, const QString& branch, const QVariantMap& report) {
  const QString key = repo + QChar('\n') + branch;
  // No report: the PR was merged or closed, or there is none any more.
  if(report.isEmpty()) {
    if(m_codeOwners.remove(key) > 0) {
      emit codeOwnersChanged();
    }
    return;
  }
  auto taskId = gitTaskForTree(repo, branch);
  if(m_tasks.indexOfId(taskId) < 0) {
    taskId.clear();
  }
  QVariantMap entry = report;
  entry[QStringLiteral("taskId")] = taskId;
  entry[QStringLiteral("repo")] = repo;
  entry[QStringLiteral("branch")] = branch;
  storeOwnersEntry(key, entry);
}

void AppController::storeOwnersEntry(const QString& key, const QVariantMap& entry) {
  if(m_codeOwners.value(key) == entry) {
    return;
  }
  // Owners that changed are worth a second look: a hidden row comes back
  // when the people still to ask are not the same any more.
  if(m_codeOwners.value(key).value(QStringLiteral("toPing")) != entry.value(QStringLiteral("toPing"))) {
    const QString url = entry.value(QStringLiteral("prUrl")).toString();
    m_dismissedOwnerPings.removeIf([&url](const QString& k) {
      return k.startsWith(url + QChar('|'));
    });
  }
  m_codeOwners.insert(key, entry);
  emit codeOwnersChanged();
}

QVariantList AppController::codeOwnersReports(const QString& taskId) const {
  if(taskId.isEmpty() || m_tasks.indexOfId(taskId) < 0) {
    return {};
  }
  // Keep different PRs on one ticket; suppress only duplicates of the same URL.
  QMap<QString, QVariantMap> unique;
  const auto rank = [](const QVariantMap& row) {
    return (row.contains("found") ? 2 : 0) + (row.value("source").toString() == "tracker" ? 0 : 1);
  };
  for(auto it = m_codeOwners.cbegin(); it != m_codeOwners.cend(); ++it) {
    if(it->value("taskId").toString() != taskId) {
      continue;
    }
    auto row = it.value();
    const auto url = row.value("prUrl").toString();
    const auto key = url.isEmpty() ? it.key() : url;
    if(unique.contains(key) && rank(unique.value(key)) >= rank(row)) {
      continue;
    }
    const auto address = heap::git::parseForgePrUrl(url);
    const auto project = address.valid() ? address.project : row.value("repo").toString();
    const QUrl origin(url);
    const auto host = origin.host() + (origin.port() > 0 ? QLatin1Char(':') + QString::number(origin.port()) : QString());
    row["identity"] = key;
    row["label"] = address.valid() ? host + QLatin1Char('/') + project + (address.glab ? QStringLiteral(" !") : QStringLiteral(" #")) +
                                         QString::number(address.number)
                                   : project;
    unique.insert(key, row);
  }
  QVariantList rows;
  for(const auto& row : std::as_const(unique)) {
    rows.append(row);
  }
  std::stable_sort(rows.begin(), rows.end(), [&rank](const auto& a, const auto& b) {
    return rank(a.toMap()) > rank(b.toMap());
  });
  return rows;
}

QVariantMap AppController::codeOwnersOf(const QString& taskId) const {
  return codeOwnersReports(taskId).value(0).toMap();
}

QVariantList AppController::codeOwnerPings() const {
  QVariantList out;
  QSet<QString> listed;  // a PR read both from its repo and its ticket
  for(auto it = m_codeOwners.constBegin(); it != m_codeOwners.constEnd(); ++it) {
    const QVariantMap& r = *it;
    if(m_tasks.indexOfId(r.value("taskId").toString()) < 0) {
      continue;
    }
    const QString url = r.value(QStringLiteral("prUrl")).toString();
    for(const QString& handle : r.value(QStringLiteral("toPing")).toStringList()) {
      const QString key = url + QChar('|') + handle;
      if(m_dismissedOwnerPings.contains(key) || listed.contains(key)) {
        continue;
      }
      listed.insert(key);
      // What of the change they own ("владелец src/sync в !2340"): the
      // folder of the first file of a rule they are on.
      QString area;
      for(const QVariant& rv : r.value(QStringLiteral("requirements")).toList()) {
        const QVariantMap req = rv.toMap();
        bool theirs = false;
        for(const QVariant& ov : req.value(QStringLiteral("owners")).toList()) {
          theirs = theirs || ov.toMap().value(QStringLiteral("handle")).toString().compare(handle, Qt::CaseInsensitive) == 0;
        }
        const QStringList files = req.value(QStringLiteral("files")).toStringList();
        if(theirs && !files.isEmpty()) {
          const QString f = files.first();
          const qsizetype slash = f.lastIndexOf(QLatin1Char('/'));
          area = slash > 0 ? f.left(slash) : f;
          break;
        }
      }
      out.append(QVariantMap{{QStringLiteral("handle"), handle},
                             {QStringLiteral("area"), area},
                             {QStringLiteral("prNumber"), r.value(QStringLiteral("prNumber"))},
                             {QStringLiteral("prUrl"), url},
                             {QStringLiteral("prTitle"), r.value(QStringLiteral("prTitle"))},
                             {QStringLiteral("flavor"), r.value(QStringLiteral("flavor"))},
                             {QStringLiteral("taskId"), r.value(QStringLiteral("taskId"))},
                             {QStringLiteral("key"), key}});
    }
  }
  return out;
}

void AppController::setCodeOwnersReportForTest(const QString& repo, const QString& branch, const QVariantMap& report) {
  if(report.isEmpty()) {
    // A test cleans up after itself: the report goes.
    if(m_codeOwners.remove(repo + QChar('\n') + branch) > 0) {
      emit codeOwnersChanged();
    }
    return;
  }
  onCodeOwnersUpdated(repo, branch, report);
}

void AppController::dropCodeOwnersOutside(const QStringList& repoKeys) {
  const qsizetype before = m_codeOwners.size();
  m_codeOwners.removeIf([&repoKeys](const auto& it) {
    return it.value().value(QStringLiteral("source")).toString() != QLatin1String("tracker") &&
           !repoKeys.contains(it.value().value(QStringLiteral("repo")).toString());
  });
  if(m_codeOwners.size() != before) {
    emit codeOwnersChanged();
  }
}

void AppController::dismissCodeOwnerPing(const QString& key) {
  if(key.isEmpty() || m_dismissedOwnerPings.contains(key)) {
    return;
  }
  m_dismissedOwnerPings.insert(key);
  emit codeOwnersChanged();
}

namespace {

void collectSshHosts(const QString& file, int depth, QStringList& out) {
  QFile f(file);
  if(depth > 3 || !f.open(QIODevice::ReadOnly | QIODevice::Text)) {
    return;
  }
  QStringList includes;
  for(const QString& h : heap::git::parseSshConfigHosts(QString::fromUtf8(f.readAll()), &includes)) {
    if(!out.contains(h)) {
      out << h;
    }
  }
  const QString sshDir = QDir::homePath() + QStringLiteral("/.ssh");
  for(QString inc : includes) {
    if(inc.startsWith(QStringLiteral("~/"))) {
      inc = QDir::homePath() + inc.mid(1);
    } else if(QFileInfo(inc).isRelative()) {
      inc = sshDir + QChar('/') + inc;  // relative Includes are under ~/.ssh
    }
    const QFileInfo fi(inc);
    const QDir dir = fi.dir();
    for(const QString& name : dir.entryList({fi.fileName()}, QDir::Files, QDir::Name)) {
      collectSshHosts(dir.filePath(name), depth + 1, out);
    }
  }
}

}  // namespace

QStringList AppController::sshHosts() const {
  QStringList out;
  collectSshHosts(QDir::homePath() + QStringLiteral("/.ssh/config"), 0, out);
  return out;
}

bool AppController::isRemoteRepo(const QString& entry) const {
  return heap::git::isRemoteRepoSpec(entry);
}

QString AppController::normalizeRepoEntry(const QString& entry) const {
  if(heap::git::isCloneAddress(entry)) {
    return {};
  }
  if(const auto spec = heap::git::parseRemoteSpec(entry)) {
    return spec->canonical();
  }
  return entry.trimmed();
}

QVariantMap AppController::remoteRepoForm(const QString& host, const QString& path) const {
  const heap::git::RemoteFormCheck c = heap::git::checkRemoteForm(host, path);
  return {{QStringLiteral("entry"), c.entry}, {QStringLiteral("problem"), c.problem}};
}

void AppController::testRemoteRepo(const QString& entry) {
  const auto spec = heap::git::parseRemoteSpec(entry);
  if(!spec || heap::git::isCloneAddress(entry)) {
    emit remoteRepoTested(entry, QStringLiteral("other"), QString(), QString());
    return;
  }
  heap::git::testRemoteRepo(QStandardPaths::findExecutable(QStringLiteral("ssh")),
                            *spec,
                            this,
                            [this, entry](const QString& failure, const QString& detail, const QString& branch) {
                              emit remoteRepoTested(entry, failure, detail, branch);
                            });
}

QVariantMap AppController::remoteRepoStatus(const QString& entry) const {
  if(!m_gitWatcher || !heap::git::isRemoteRepoSpec(entry)) {
    return {};
  }
  const QVariantMap st = m_gitWatcher->snapshot().value(heap::git::GitWatcher::repoKey(entry)).toMap();
  if(st.isEmpty()) {
    return {};
  }
  return QVariantMap{{QStringLiteral("remote"), true},
                     {QStringLiteral("branch"), st.value(QStringLiteral("branch"))},
                     {QStringLiteral("error"), st.value(QStringLiteral("error"))}};
}

// ---- CODEOWNERS of tracker PR / MR tickets ----

heap::git::ForgeApi* AppController::forgeApi() {
  if(m_forgeApi == nullptr) {
    m_forgeApi = new heap::git::ForgeApi(this);
  }
  return m_forgeApi;
}

QList<heap::git::ForgeAuth> AppController::forgeCredentials() const {
  QList<heap::git::ForgeAuth> out;
  for(const QString& id : {QStringLiteral("gitlab"), QStringLiteral("github")}) {
    const heap::integrations::ProviderDescriptor* d = heap::integrations::findDescriptor(id);
    if(d == nullptr || !trackerInWorkspace(id)) {
      continue;
    }
    const QVariantMap cfg = integrationConfig(id);
    if(!cfg.value(QStringLiteral("connected")).toBool() || !cfg.value(QStringLiteral("enabled"), true).toBool() ||
       cfg.value(d->tokenKey).toString().trimmed().isEmpty()) {
      continue;
    }
    heap::git::ForgeAuth a;
    a.glab = id == QLatin1String("gitlab");
    a.providerId = id;
    // GitLab's host field (gitlab.com when blank); GitHub is github.com, or
    // an Enterprise server when a host is set.
    QString web = cfg.value(QStringLiteral("host")).toString().trimmed();
    if(web.isEmpty()) {
      web = a.glab ? QStringLiteral("https://gitlab.com") : QStringLiteral("https://github.com");
    }
    a.apiBase = heap::git::forgeApiBase(a.glab, web);
    a.host = heap::git::forgeHostOf(web);
    a.headers = heap::integrations::authHeaders(*d, cfg);
    out.append(a);
  }
  return out;
}

void AppController::pushForgeCredentials() {
  if(m_gitWatcher) {
    QSet<QString> disabled;
    const auto auths = forgeCredentials();
    const auto integrations = settingsMap().value(QStringLiteral("integrations")).toMap();
    for(const auto& id : {QStringLiteral("gitlab"), QStringLiteral("github")}) {
      disabled.unite(heap::git::inactiveForgeHosts(id, integrations.value(id).toMap(), trackerInWorkspace(id), auths));
    }
    if(auths != m_gitWatcher->forgeCredentials()) {
      m_forgeLogins.clear();
      m_trackerOwnersAt.clear();
      const auto before = m_codeOwners.size();
      m_codeOwners.removeIf([](const auto& entry) {
        return entry.key().startsWith(QLatin1String("tracker:"));
      });
      if(before != m_codeOwners.size()) {
        emit codeOwnersChanged();
      }
    }
    m_gitWatcher->setForgeCredentials(auths, disabled);
  }
}

namespace {

// The PR / MR a ticket stands for: a card the tracker made for it, or an
// issue a review was folded into (its "PR #n" link).
struct TicketPr {
  heap::git::ForgePrRef ref;
  QString providerId;  // the tracker the card came from, "" for a folded link
  QString branch;
  QString url;
};

TicketPr ticketPrOf(const Task& t, const QVariantMap& gitFacts) {
  TicketPr out;
  if(isReviewItem(t) && (t.externalProvider == QLatin1String("gitlab") || t.externalProvider == QLatin1String("github"))) {
    out.providerId = t.externalProvider;
    out.branch = t.externalMeta.details.value(QStringLiteral("sourceBranch")).toString();
    out.url = t.externalUrl;
    out.ref = heap::git::parseForgePrUrl(out.url);
    // The card knows its project and number even when the URL says little.
    out.ref.glab = t.externalProvider == QLatin1String("gitlab");
    if(!t.externalMeta.project.isEmpty()) {
      out.ref.project = t.externalMeta.project;
    }
    out.ref.number = QString(t.externalId).remove(QChar('!')).toInt();
    if(out.ref.host.isEmpty()) {
      out.ref.host = heap::git::forgeHostOf(t.externalUrl);
    }
    return out;
  }
  out.url = gitFacts.value(QStringLiteral("prUrl")).toString();
  out.ref = heap::git::parseForgePrUrl(out.url);
  return out;
}

}  // namespace

void AppController::refreshTrackerOwners(const QString& taskId, bool force) {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return;
  }
  const Task& t = m_tasks.items().at(row);
  const TicketPr ticket = ticketPrOf(t, m_tasks.gitFactsFor(taskId));
  const heap::git::ForgePrRef ref = ticket.ref;
  if(ref.number <= 0 || !ref.project.contains(QLatin1Char('/'))) {
    return;  // no PR: nothing to say
  }
  const QString key = QStringLiteral("tracker:") + taskId;
  const bool changedPr = m_codeOwners.contains(key) && m_codeOwners.value(key).value("prUrl").toString() != ticket.url;
  const auto settings = settingsMap().value("git").toMap();
  const bool enabled = settings.value("codeOwners", true).toBool() && settings.value("watchPrState", true).toBool();
  // On window activation the current reports are still fresh in most cases.
  // Skip the scan for a matching checkout only if neither the PR nor access changed.
  if(enabled && !force && !changedPr) {
    const auto asked = m_trackerOwnersAt.value(taskId);
    if(asked.isValid() && asked.elapsed() < kTrackerOwnersEveryMs) {
      return;
    }
  }
  // A watched repo already reads this PR's owners.
  for(auto it = m_codeOwners.constBegin(); it != m_codeOwners.constEnd(); ++it) {
    if(it.key() != key && it->value(QStringLiteral("taskId")).toString() == taskId && it->value("prUrl").toString() == ticket.url &&
       it->contains(QStringLiteral("found"))) {
      return;
    }
  }
  heap::git::PrInfo known;
  known.number = ref.number;
  known.url = ticket.url;
  if(changedPr) {
    m_trackerOwnersAt.remove(taskId);
    m_codeOwners.remove(key);
    emit codeOwnersChanged();
  }
  const auto store = [this, key, taskId, branch = ticket.branch](QVariantMap report) {
    if(report.isEmpty()) {
      if(m_codeOwners.remove(key) > 0) {
        emit codeOwnersChanged();
      }
      return;
    }
    report[QStringLiteral("taskId")] = taskId;
    report[QStringLiteral("source")] = QStringLiteral("tracker");
    report[QStringLiteral("repo")] = QString();
    report[QStringLiteral("branch")] = branch;
    storeOwnersEntry(key, report);
  };
  if(!enabled) {
    store(heap::git::ownersReasonVariant(QStringLiteral("off"), ref.host, ref.glab, known));
    return;
  }
  m_trackerOwnersAt[taskId].start();

  const QList<heap::git::ForgeAuth> creds = forgeCredentials();
  const heap::git::ForgeAuth* auth = nullptr;
  for(const heap::git::ForgeAuth& a : creds) {
    if(a.glab != ref.glab || !heap::git::forgeHostMatches(a, ref.host) || !heap::git::forgeMatchesWebUrl(a, ticket.url) ||
       (!ticket.providerId.isEmpty() && a.providerId != ticket.providerId)) {
      continue;
    }
    if(auth) {
      auth = nullptr;  // more than one eligible account, no safe target
      break;
    }
    auth = &a;
  }
  if(auth == nullptr) {
    store(heap::git::ownersReasonVariant(QStringLiteral("noAccess"), ref.host, ref.glab, known));
    return;
  }
  // Through FeatureGate as CODEOWNERS: nothing goes while it is paused.
  const heap::git::ForgeAuth a = auth->withFeature(heap::net::features::codeOwners());
  const auto address = heap::git::parseForgePrUrl(ticket.url);
  const QString project = heap::git::forgeProjectAt(a, ticket.url, address.project);
  if(!address.valid() || project.isEmpty() || address.number != ref.number || address.glab != a.glab ||
     (!ticket.providerId.isEmpty() && project != ref.project && address.project != ref.project)) {
    store(heap::git::ownersReasonVariant(QStringLiteral("noAccess"), ref.host, ref.glab, known));
    return;
  }
  const auto current = [this, owner = activeProfileId(), id = taskId, url = ticket.url, ref, creds = *auth]() {
    if(owner != activeProfileId() || !forgeCredentials().contains(creds)) {
      return false;
    }
    const auto settings = settingsMap().value("git").toMap();
    if(!settings.value("codeOwners", true).toBool() || !settings.value("watchPrState", true).toBool()) {
      return false;
    }
    const auto row = m_tasks.indexOfId(id);
    if(row < 0) {
      return false;
    }
    const auto target = ticketPrOf(m_tasks.items().at(row), m_tasks.gitFactsFor(id));
    if(target.url != url) {
      return false;
    }
    const auto now = target.ref;
    return now.host == ref.host && now.number == ref.number && now.project == ref.project && now.glab == ref.glab;
  };
  const auto withPr = [this, a, key, project, ref, known, store, current](const QString& login) {
    if(!current()) {
      return;
    }
    forgeApi()->fetchPr(
        a, project, ref.number, [this, a, key, project, login, known, store, current](const heap::git::PrInfo& pr, int status) {
          if(!current()) {
            return;
          }
          const QString host = heap::git::forgeHostOf(a.host);
          if(status < 200 || status >= 300) {
            const QString reason = heap::git::ownersReasonForStatus(status);
            // Offline for a moment: the last report stays.
            if((reason == QLatin1String("unreachable") || reason == QLatin1String("serverError")) &&
               m_codeOwners.value(key).contains(QStringLiteral("found"))) {
              return;
            }
            store(heap::git::ownersReasonVariant(reason, host, a.glab, known));
            return;
          }
          const auto returned = heap::git::parseForgePrUrl(pr.url);
          if(pr.number != known.number ||
             (!pr.url.isEmpty() && (!returned.valid() || returned.number != pr.number || returned.glab != a.glab ||
                                    heap::git::forgeProjectAt(a, pr.url, returned.project) != project))) {
            store(heap::git::ownersReasonVariant(QStringLiteral("noAccess"), host, a.glab, known));
            return;
          }
          if(pr.state != QLatin1String("open")) {
            store({});  // merged or closed: nobody left to ping
            return;
          }
          if(!pr.author.isEmpty() && pr.author.compare(login, Qt::CaseInsensitive) != 0) {
            store(heap::git::ownersReasonVariant(QStringLiteral("notMine"), host, a.glab, pr));
            return;
          }
          forgeApi()->fetchOwnersReport(a, project, pr, [store, current](const QVariantMap& report) {
            if(current()) {
              store(report);
            }
          });
        });
  };
  const QString login = m_forgeLogins.value(a.apiBase);
  if(!login.isEmpty()) {
    withPr(login);
    return;
  }
  forgeApi()->fetchLogin(a, [this, a, withPr, store, ref, known, current](const QString& me, int status) {
    if(!current()) {
      return;
    }
    if(me.isEmpty()) {
      const QString reason = heap::git::ownersReasonForStatus(status);
      store(heap::git::ownersReasonVariant(
          reason.isEmpty() ? QStringLiteral("denied") : reason, heap::git::forgeHostOf(a.host), a.glab, known));
      return;
    }
    m_forgeLogins.insert(a.apiBase, me);
    withPr(me);
  });
}

void AppController::refreshTrackerOwnersAll() {
  QStringList ids;
  for(auto it = m_codeOwners.constBegin(); it != m_codeOwners.constEnd(); ++it) {
    if(it->value(QStringLiteral("source")).toString() == QLatin1String("tracker")) {
      ids << it->value(QStringLiteral("taskId")).toString();
    }
  }
  // My open PR / MR cards, once the login on their forge is known: the
  // sidebar's "who to ping" without opening each of them.
  if(!m_forgeLogins.isEmpty()) {
    QSet<QString> mine;
    for(const QString& login : std::as_const(m_forgeLogins)) {
      mine.insert(login.toLower());
    }
    QSet<QString> seen(ids.cbegin(), ids.cend());
    int budget = 20;
    for(const Task& t : m_tasks.items()) {
      if(t.archived || !isReviewItem(t) || seen.contains(t.id) ||
         t.externalMeta.details.value(QStringLiteral("state")).toString() != QLatin1String("open") ||
         !mine.contains(t.externalMeta.author.toLower())) {
        continue;
      }
      seen.insert(t.id);
      ids << t.id;
      if(--budget == 0) {
        break;
      }
    }
  }
  for(const QString& id : std::as_const(ids)) {
    refreshTrackerOwners(id, false);
  }
}

namespace {

heap::integrations::ExternalTask watchedReview(const QString& url, const QString& head, const QList<heap::git::ForgeAuth>& auths) {
  const auto ref = heap::git::parseForgePrUrl(url);
  heap::integrations::ExternalTask review;
  if(!ref.valid()) {
    return review;
  }
  review.providerId = ref.glab ? QStringLiteral("gitlab") : QStringLiteral("github");
  review.url = url;
  for(const auto& auth : auths) {
    if(auth.providerId != review.providerId) {
      continue;
    }
    const auto project = heap::git::forgeProjectAt(auth, url, ref.project);
    if(project.isEmpty()) {
      continue;
    }
    if(!review.project.isEmpty()) {
      return {};
    }
    review.project = project;
  }
  if(review.project.isEmpty()) {
    return {};
  }
  review.externalId = (ref.glab ? QStringLiteral("!") : QString()) + QString::number(ref.number);
  review.details = {{"kind", ref.glab ? QStringLiteral("mr") : QStringLiteral("pr")}, {"headSha", head}};
  return review;
}

}  // namespace

QVariantMap AppController::ownerReviewTarget(const QString& taskId, const QString& url, const QString& head) const {
  if(head.isEmpty() || url.isEmpty()) {
    return {};
  }
  QVariantMap report;
  for(const auto& item : codeOwnersReports(taskId)) {
    const auto row = item.toMap();
    if(row.value("prUrl").toString() == url && row.value("headSha").toString() == head && row.value("found").toBool()) {
      report = row;
      break;
    }
  }
  if(report.isEmpty()) {
    return {};
  }
  const auto target = reviewTarget(taskId);
  const bool primary = target.value("url").toString() == url;
  const auto review = primary ? reviewTask(reviewSourceOf(taskId)) : watchedReview(url, head, forgeCredentials());
  const auto provider = review.providerId;
  const auto config = integrationConfig(provider);
  const auto* forge = reviewProvider(provider);
  const auto& gate = heap::net::FeatureGate::instance();
  if(!forge || !trackerEnabled(provider) || !forge->matchesReview(review) || config.value("profileId").toString() != activeProfileId() ||
     !config.value("writeRequestReview").toBool() || gate.isPaused(heap::net::features::sync(provider)) ||
     gate.isPaused(heap::net::features::mrThreads()) || gate.isPaused(heap::net::features::edit(provider))) {
    return {};
  }
  auto key = target.value("key").toString();
  if(primary) {
    if(key.isEmpty() || !target.value("connected").toBool() || !target.value("open").toBool() || target.value("moved").toBool() ||
       target.value("head").toString() != head) {
      return {};
    }
  } else {
    // One ticket can also span another watched project. Only a live, bound
    // checkout may supply such a second address.
    const auto repo = report.value("repo").toString();
    const auto branch = report.value("branch").toString();
    const auto state = m_gitWatcher ? m_gitWatcher->snapshot().value(repo).toMap() : QVariantMap{};
    const auto pr = state.value("pr").toMap();
    const auto scope = scopeFingerprintFor(provider);
    if(scope.isEmpty() || repo.isEmpty() || branch.isEmpty() || state.value("branch").toString() != branch ||
       !state.value("error").toString().isEmpty() || gitTaskForTree(repo, branch) != taskId || pr.value("url").toString() != url ||
       pr.value("state").toString() != "open" || pr.value("headSha").toString() != head) {
      return {};
    }
    const QJsonArray address{activeProfileId(), QString::number(m_ciEpoch), scope, provider, url, review.project, review.externalId};
    key = QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact));
  }
  return {{"key", key},
          {"provider", provider},
          {"primary", primary},
          {"busy", m_reviewActions.contains(key)},
          {"people", report.value("toPing")}};
}

void AppController::requestOwnerReview(
    const QString& taskId, const QString& key, const QString& url, const QString& head, const QString& handle) {
  const auto current = [this, taskId, key, url, head, handle] {
    const auto target = ownerReviewTarget(taskId, url, head);
    return !key.isEmpty() && target.value("key").toString() == key && target.value("people").toStringList().contains(handle);
  };
  if(!current() || m_reviewActions.contains(key)) {
    emit toast(tr_("review.changed"), QStringLiteral("warning"));
    return;
  }
  const auto target = ownerReviewTarget(taskId, url, head);
  const auto provider = target.value("provider").toString();
  const bool primary = target.value("primary").toBool();
  m_reviewActions.insert(key);
  bumpMrRevision();
  const auto done = [this, current, key, url, head, handle](const QJsonValue&, const QString& error) {
    if(!m_reviewActions.remove(key)) {
      return;
    }
    bumpMrRevision();
    if(!error.isEmpty() || !current()) {
      const auto message = error.isEmpty() ? tr_("ci.unconfirmed") : providerReason(error);
      emit toast(message, QStringLiteral("warning"));
      return;
    }
    for(auto& report : m_codeOwners) {
      if(report.value("prUrl").toString() != url || report.value("headSha").toString() != head) {
        continue;
      }
      auto people = report.value("toPing").toStringList();
      people.removeAll(handle);
      report["toPing"] = people;
      auto needs = report.value("requirements").toList();
      for(auto& item : needs) {
        auto need = item.toMap();
        auto owners = need.value("owners").toList();
        for(auto& value : owners) {
          auto owner = value.toMap();
          if(owner.value("handle").toString() == handle && owner.value("state").toString() == "missing") {
            owner["state"] = QStringLiteral("requested");
            value = owner;
          }
        }
        need["owners"] = owners;
        item = need;
      }
      report["requirements"] = needs;
    }
    emit codeOwnersChanged();
    emit toast(tr_("owners.sent").arg(handle));
  };
  ensureFreshToken(
      provider,
      [this, current, done, provider, primary, taskId, url, head, handle]() {
        auto* forge = reviewProvider(provider);
        if(!forge || !current()) {
          done({}, QStringLiteral("review.changed"));
          return;
        }
        forge->requestCodeOwner(
            primary ? reviewTask(reviewSourceOf(taskId)) : watchedReview(url, head, forgeCredentials()), handle, current, done);
      },
      [done] {
        done({}, QStringLiteral("token refresh failed"));
      });
}
