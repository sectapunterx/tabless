#include "AppController.h"

#include "git/MrThreads.h"
#include "integrations/ProviderMessage.h"
#include "integrations/RestIssueProvider.h"
#include "net/FeatureGate.h"
#include "platform/Paths.h"

#include <QDir>
#include <QFileInfo>
#include <QThread>
#include <QTimer>
#include <QUuid>

#include <algorithm>
#include <utility>

namespace {

QString inboxPath() {
  return heap::paths::dataDir() + QStringLiteral("/inbox.json");
}

QJsonObject addressed(const QString& profile, const QString& provider, const QString& scope, const QString& subject, const QString& kind) {
  return {{QStringLiteral("profile"), profile},
          {QStringLiteral("provider"), provider},
          {QStringLiteral("scope"), scope},
          {QStringLiteral("subject"), heap::ci::keyOf(subject)},
          {QStringLiteral("kind"), kind}};
}

QString get(const QJsonObject& item, const char* field) {
  return item.value(QLatin1String(field)).toString();
}

void identifyTask(QJsonObject& item, const Task& task) {
  item.insert(QStringLiteral("taskId"), task.id);
  item.insert(QStringLiteral("project"), task.externalMeta.project);
  item.insert(QStringLiteral("title"), task.title);
  item.insert(QStringLiteral("ref"), task.externalId);
  item.insert(QStringLiteral("url"), task.externalUrl);
}

}  // namespace

void AppController::initInbox() {
  m_inboxWriter.setMaxThreadCount(1);
  m_inboxWriter.setThreadPriority(QThread::LowPriority);
  m_inboxWritable = m_inbox.load(inboxPath());
  if(!m_inboxWritable) {
    // Never replace an unreadable or newer inbox with an empty one.
    m_inboxError = tr_("inbox.cannotLoad");
  }
  m_inboxFlush.setSingleShot(true);
  m_inboxFlush.setInterval(250);
  m_inboxWake.setSingleShot(true);
  connect(&m_inboxFlush, &QTimer::timeout, this, &AppController::saveInbox);
  connect(&m_inboxWake, &QTimer::timeout, this, &AppController::updateInbox);
  connect(this, &AppController::activeProfileChanged, this, &AppController::updateInbox);
  connect(this, &AppController::appSettingsJsonChanged, this, &AppController::updateInbox);
  updateInbox();
}

void AppController::scheduleInboxSave() {
  m_inboxChanged = true;
  if(!m_inboxFlush.isActive()) {
    m_inboxFlush.start();
  }
  if(!m_inboxRefreshPending) {
    m_inboxRefreshPending = true;
    QTimer::singleShot(0, this, [this] {
      m_inboxRefreshPending = false;
      updateInbox();
    });
  }
}

void AppController::saveInbox() {
  if(!m_inboxWritable || !m_inboxChanged) {
    return;
  }
  m_inboxChanged = false;
  const auto path = inboxPath();
  m_inboxWriter.start([this, path, snapshot = m_inbox] {
    const bool saved = QDir().mkpath(QFileInfo(path).absolutePath()) && snapshot.save(path);
    QMetaObject::invokeMethod(
        this,
        [this, saved] {
          const auto message = saved ? QString() : tr_("inbox.cannotSave");
          if(!saved) {
            m_inboxChanged = true;
          }
          if(m_inboxError != message) {
            m_inboxError = message;
            emit inboxChanged();
          }
        },
        Qt::QueuedConnection);
  });
}

void AppController::updateInbox() {
  const auto now = QDateTime::currentDateTime();
  const auto profile = activeProfileId();
  const auto github = QStringLiteral("github");
  const auto cfg = integrationConfig(github);
  const bool serverRead = cfg.value(QStringLiteral("connected")).toBool() && trackerEnabled(github) &&
                          cfg.value(QStringLiteral("profileId")).toString() == profile &&
                          cfg.value(QStringLiteral("writeReadState")).toBool();
  QHash<QString, QString> scopes;
  QVariantList rows;
  int unread = 0;
  QDateTime wake;
  for(const auto& item : m_inbox.rows()) {
    if(get(item, "profile") != profile) {
      continue;
    }
    const auto provider = get(item, "provider");
    if(!scopes.contains(provider)) {
      scopes.insert(provider, scopeFingerprintFor(provider));
    }
    if(get(item, "scope") != scopes.value(provider)) {
      continue;
    }
    const bool closed = heap::notify::ActionInbox::closed(item);
    const auto until = QDateTime::fromString(get(item, "until"), Qt::ISODateWithMs);
    const bool later = !closed && until > now;
    if(later && (!wake.isValid() || until < wake)) {
      wake = until;
    }
    const bool read = item.value(QStringLiteral("read")).toBool();
    unread += !closed && !later && !read ? 1 : 0;
    auto row = item.toVariantMap();
    row.insert(QStringLiteral("canReadOnGithub"), serverRead && provider == github && get(item, "kind") != QLatin1String("unsent"));
    row.insert(QStringLiteral("closed"), closed);
    row.insert(QStringLiteral("later"), later);
    row.insert(QStringLiteral("read"), read);
    row.insert(QStringLiteral("until"), until.toLocalTime());
    row.insert(QStringLiteral("at"), QDateTime::fromString(get(item, "at"), Qt::ISODateWithMs).toLocalTime());
    rows.append(row);
  }
  std::sort(rows.begin(), rows.end(), [](const QVariant& a, const QVariant& b) {
    const auto left = a.toMap();
    const auto right = b.toMap();
    const auto at = left.value(QStringLiteral("at")).toDateTime();
    const auto bt = right.value(QStringLiteral("at")).toDateTime();
    return at != bt ? at > bt : left.value(QStringLiteral("id")).toString() < right.value(QStringLiteral("id")).toString();
  });
  m_inboxWake.stop();
  if(wake.isValid()) {
    m_inboxWake.start(static_cast<int>(qBound(qint64{50}, now.msecsTo(wake) + 10, qint64{3600000})));
  }
  if(m_inboxUnread != unread || m_inboxItems != rows) {
    m_inboxUnread = unread;
    m_inboxItems = std::move(rows);
    emit inboxChanged();
  }
}

QVariantMap AppController::inboxAction(const QString& id, const QString& revision, const QString& action) {
  const auto item = m_inbox.rows().value(id);
  const auto provider = get(item, "provider");
  if(item.isEmpty() || get(item, "revision") != revision || get(item, "profile") != activeProfileId() ||
     get(item, "scope") != scopeFingerprintFor(provider)) {
    return {};
  }
  const bool notification = action == QLatin1String("ciNotification");
  if(notification) {
    const auto latest = m_ciSeen.constFind(ciSeenPrefix(provider) + get(item, "subject"));
    if(get(item, "kind") != QLatin1String("ci") || item.value("settled").toBool() ||
       (latest != m_ciSeen.cend() &&
        (latest->state != get(item, "state") || latest->run != get(item, "head") || latest->attempt != get(item, "attempt")))) {
      return {};
    }
  }
  const bool open = action == QLatin1String("open") || notification;
  if(open || action == QLatin1String("validate")) {
    const auto taskId = get(item, "taskId");
    const auto row = m_tasks.indexOfId(taskId);
    if(row < 0) {
      if(!notification) {
        emit toast(tr_("inbox.missing"), QStringLiteral("warning"));
      }
      return {};
    }
    const auto kind = get(item, "kind");
    const auto subject = get(item, "subject");
    const auto& task = m_tasks.items().at(row);
    bool match =
        task.externalProvider == provider && task.externalMeta.scope == get(item, "scope") && heap::ci::keyOf(task.externalUrl) == subject;
    if(kind == QLatin1String("thread") || kind == QLatin1String("review") || kind == QLatin1String("ci")) {
      const auto src = reviewSourceOf(taskId);
      match = src.found && src.provider == provider && src.scope == get(item, "scope") && heap::ci::keyOf(src.url) == subject;
      if(!match) {
        match = selectReviewLink(taskId, provider, get(item, "scope"), subject, open);
      }
      if(open && !match && !src.found && kind == QLatin1String("ci")) {
        match = heap::ci::keyOf(m_tasks.gitFactsFor(taskId).value(QStringLiteral("prUrl")).toString()) == subject;
      }
      if(notification && match) {
        const auto ci = ciOf(taskId);
        match = heap::ci::keyOf(ci.value("requestUrl").toString()) == subject && !ci.value("stale").toBool() &&
                ci.value("state").toString() == get(item, "state");
      }
    }
    if(!match) {
      if(!notification) {
        emit toast(tr_("inbox.missing"), QStringLiteral("warning"));
      }
      return {};
    }
  }
  if(action != QLatin1String("validate") &&
     m_inbox.act(id, revision, open ? QStringLiteral("read") : action, QDateTime::currentDateTime())) {
    scheduleInboxSave();
    updateInbox();
  }
  return item.toVariantMap();
}

void AppController::cancelInboxNotification() {
  m_inboxConsent.clear();
  m_inboxPreview = {};
  if(!m_inboxRequest.isEmpty()) {
    m_inboxRequest.clear();
    emit inboxNotificationResult(m_inboxRequestId, m_inboxRequestRevision, {}, tr_("inbox.unknown"));
  }
}

void AppController::inboxNotification(const QString& id, const QString& revision, const QString& consent) {
  const auto provider = QStringLiteral("github");
  const auto item = m_inbox.rows().value(id);
  const auto subject = get(item, "subject");
  const bool write = !consent.isEmpty();
  const auto preview = m_inboxPreview;
  const auto request = QUuid::createUuid().toString(QUuid::WithoutBraces);
  const auto current = [this, provider, id, revision, request, subject] {
    if(m_inboxRequest != request) {
      return false;
    }
    const auto now = m_inbox.rows().value(id);
    const auto cfg = integrationConfig(provider);
    const auto* forge = reviewProvider(provider);
    auto& gate = heap::net::FeatureGate::instance();
    return forge && forge->isConfigured() && trackerEnabled(provider) && cfg.value(QStringLiteral("connected")).toBool() &&
           cfg.value(QStringLiteral("profileId")).toString() == activeProfileId() && cfg.value(QStringLiteral("writeReadState")).toBool() &&
           !gate.isPaused(heap::net::features::sync(provider)) && !gate.isPaused(heap::net::features::edit(provider)) &&
           get(now, "provider") == provider && get(now, "subject") == subject && get(now, "kind") != QLatin1String("unsent") &&
           !inboxAction(id, revision, QStringLiteral("validate")).isEmpty();
  };
  if(!m_inboxRequest.isEmpty() ||
     (write && (consent != m_inboxConsent || preview.isEmpty() || id != m_inboxRequestId || revision != m_inboxRequestRevision))) {
    emit inboxNotificationResult(id, revision, {}, tr_("inbox.changed"));
    return;
  }
  m_inboxConsent.clear();
  m_inboxPreview = {};
  m_inboxRequest = request;
  m_inboxRequestId = id;
  m_inboxRequestRevision = revision;
  const auto done = [this, id, revision, request, current, subject, write](const QJsonValue& value, const QString& error) {
    if(m_inboxRequest != request) {
      return;
    }
    const bool valid = current();
    m_inboxRequest.clear();
    if(!valid || !error.isEmpty() || value.toObject().isEmpty()) {
      QString message;
      if(error.isEmpty()) {
        message = write ? tr_("inbox.unknown") : tr_("inbox.changed");
      } else {
        message = heap::integrations::providerMessage(*this, error, heap::integrations::RequestStage::Read, QLatin1String("inbox."));
      }
      emit inboxNotificationResult(id, revision, {}, message);
      if(write) {
        emit toast(message, QStringLiteral("warning"));
      }
      return;
    }
    if(write) {
      if(m_inbox.confirmRemoteRead(id, revision, get(value.toObject(), "updated"))) {
        scheduleInboxSave();
      }
      emit inboxNotificationResult(id, revision, {}, tr_("inbox.readConfirmed"));
      emit toast(tr_("inbox.readConfirmed"));
      return;
    }
    m_inboxPreview = value.toObject();
    m_inboxConsent = QUuid::createUuid().toString(QUuid::WithoutBraces);
    auto answer = m_inboxPreview.toVariantMap();
    answer.remove(QStringLiteral("latest"));
    answer.insert(QStringLiteral("subject"), subject);
    answer.insert(QStringLiteral("consent"), m_inboxConsent);
    emit inboxNotificationResult(id, revision, answer, {});
  };
  if(!current()) {
    done({}, QStringLiteral("inbox.changed"));
    return;
  }
  ensureFreshToken(
      provider,
      [this, provider, subject, preview, write, current, done] {
        if(!current()) {
          done({}, QStringLiteral("inbox.changed"));
        } else if(write) {
          reviewProvider(provider)->readGithubNotification(subject, preview, current, done);
        } else {
          reviewProvider(provider)->githubNotification(subject, current, done);
        }
      },
      [done] {
        done({}, QStringLiteral("token refresh failed"));
      });
}

void AppController::inboxTicket(const Task& task, const QString& kind, const QString& revision) {
  auto item = addressed(activeProfileId(), task.externalProvider, task.externalMeta.scope, task.externalUrl, kind);
  identifyTask(item, task);
  if(kind == QLatin1String("ticket")) {
    item.insert(QStringLiteral("actor"), task.externalMeta.author);
  }
  item.insert(QStringLiteral("revision"), revision);
  if(m_inbox.observe(item, QDateTime::currentDateTime())) {
    scheduleInboxSave();
  }
}

void AppController::inboxWrite(const Task& task, bool failed) {
  const auto scope = scopeFingerprintFor(task.externalProvider);
  auto item = addressed(activeProfileId(), task.externalProvider, scope, task.externalUrl, QStringLiteral("unsent"));
  identifyTask(item, task);
  item.insert(QStringLiteral("revision"), task.status);
  if(failed ? m_inbox.observe(item, QDateTime::currentDateTime()) : m_inbox.settle(heap::notify::ActionInbox::keyFor(item))) {
    scheduleInboxSave();
  }
}

QString AppController::inboxCi(const heap::ci::Observation& observation, const heap::ci::Seen& latest, const QDateTime& now) {
  if(observation.taskId.isEmpty()) {
    return {};
  }
  const auto src = reviewSourceOf(observation.taskId);
  const bool tracked = src.found && heap::ci::keyOf(src.url) == observation.key;
  auto provider = src.provider;
  if(!tracked) {
    provider = observation.key.contains(QStringLiteral("/-/merge_requests/")) ? QStringLiteral("gitlab") : QStringLiteral("github");
  }
  auto item = addressed(activeProfileId(), provider, scopeFingerprintFor(provider), observation.key, QStringLiteral("ci"));
  if(latest.state != QLatin1String("failed") && latest.state != QLatin1String("success")) {
    if(m_inbox.settle(heap::notify::ActionInbox::keyFor(item))) {
      scheduleInboxSave();
    }
    return {};
  }
  auto url = tracked ? src.url : m_tasks.gitFactsFor(observation.taskId).value(QStringLiteral("prUrl")).toString();
  auto project = tracked ? src.project : QString();
  if(heap::ci::keyOf(url) != observation.key) {
    url = observation.key;
    const int row = m_tasks.indexOfId(observation.taskId);
    if(row >= 0) {
      const auto& issue = m_tasks.items().at(row);
      for(auto it = issue.local.reviewLinks.constBegin(); it != issue.local.reviewLinks.constEnd(); ++it) {
        const auto r = linkedReview(issue, it.key());
        if(heap::ci::keyOf(r.url) == observation.key && r.provider == provider && r.scope == get(item, "scope")) {
          url = r.url;
          project = r.project;
          break;
        }
      }
    }
  }
  item.insert(QStringLiteral("url"), url);
  item.insert(QStringLiteral("taskId"), observation.taskId);
  item.insert(QStringLiteral("title"), observation.title);
  item.insert(QStringLiteral("state"), latest.state);
  item.insert(QStringLiteral("project"), project);
  item.insert(QStringLiteral("head"), latest.run);
  item.insert(QStringLiteral("attempt"), latest.attempt);
  item.insert(QStringLiteral("revision"), latest.run + QChar('/') + latest.attempt + QChar('/') + latest.state);
  if(m_inbox.observe(item, now)) {
    scheduleInboxSave();
  }
  return heap::notify::ActionInbox::keyFor(item);
}

void AppController::settleInboxReview(const ThreadMr& mr) {
  const auto item = addressed(mr.profileId, mr.provider, mr.scope, mr.url, QStringLiteral("review"));
  if(m_inbox.settle(heap::notify::ActionInbox::keyFor(item))) {
    scheduleInboxSave();
  }
}

void AppController::inboxWaits(const ThreadMr& mr, const heap::git::MrWaits& waits, const QString& taskId, const QDateTime& now) {
  if(mr.profileId != activeProfileId() || taskId.isEmpty() || mr.scope.isEmpty()) {
    return;
  }
  auto item = addressed(mr.profileId, mr.provider, mr.scope, mr.url, QStringLiteral("review"));
  item.insert(QStringLiteral("title"), mr.title);
  item.insert(QStringLiteral("taskId"), taskId);
  item.insert(QStringLiteral("project"), mr.project);
  item.insert(QStringLiteral("ref"), (mr.provider == QLatin1String("gitlab") ? QChar('!') : QChar('#')) + QString::number(mr.number));
  item.insert(QStringLiteral("actor"), mr.author);
  item.insert(QStringLiteral("url"), mr.url);
  item.insert(QStringLiteral("revision"), QString::number(waits.reviewSince.toMSecsSinceEpoch()));
  if(waits.review ? m_inbox.observe(item, now) : m_inbox.settle(heap::notify::ActionInbox::keyFor(item))) {
    scheduleInboxSave();
  }
  item.insert(QStringLiteral("kind"), QStringLiteral("thread"));
  const auto facts = m_threadWatch ? m_threadWatch->factsFor(mr.url) : heap::git::MrThreadFacts{};
  QSet<QString> active;
  for(const auto& entry : waits.items) {
    if(entry.thread.notes.isEmpty()) {
      continue;
    }
    item.insert(QStringLiteral("thread"), entry.thread.id);
    active.insert(entry.thread.id);
    item.insert(QStringLiteral("revision"), entry.thread.notes.last().id);
    item.insert(QStringLiteral("actor"), entry.verdict.who);
    item.insert(QStringLiteral("reason"), entry.verdict.reason);
    item.insert(QStringLiteral("url"), entry.verdict.url.isEmpty() ? mr.url : entry.verdict.url);
    item.insert(QStringLiteral("place"),
                entry.thread.path + (entry.thread.line > 0 ? QChar(':') + QString::number(entry.thread.line) : QString()));
    if(entry.verdict.wait == heap::git::ThreadWait::OnMe ? m_inbox.observe(item, now)
                                                         : m_inbox.settle(heap::notify::ActionInbox::keyFor(item))) {
      scheduleInboxSave();
    }
  }
  if(facts.ok) {
    for(const auto& thread : facts.threads) {
      if(!active.contains(thread.id)) {
        item.insert(QStringLiteral("thread"), thread.id);
        if(m_inbox.settle(heap::notify::ActionInbox::keyFor(item))) {
          scheduleInboxSave();
        }
      }
    }
  }
}
