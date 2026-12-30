#include "AppController.h"

#include "integrations/IntegrationProvider.h"
#include "integrations/JiraFieldDefaults.h"
#include "integrations/JiraProvider.h"
#include "integrations/ProviderMessage.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/RestIssueProvider.h"
#include "integrations/TicketForm.h"
#include "integrations/TrackerConnections.h"
#include "net/FeatureGate.h"
#include "storage/AsyncSaver.h"

#include <QJsonDocument>
#include <QTimer>

#include <memory>

namespace {
namespace jiraFields = heap::integrations::jiraFields;
namespace tickets = heap::integrations::tickets;

QString addressOf(const QJsonArray& address) {
  return QString::fromUtf8(QJsonDocument(address).toJson(QJsonDocument::Compact));
}

QJsonObject draftOf(const QVariantMap& input) {
  QJsonObject draft;
  for(const char* key : {"project",
                         "title",
                         "body",
                         "type",
                         "parent",
                         "values",
                         "relation",
                         "epicField",
                         "formScope",
                         "people",
                         "fromBodyTemplate",
                         "fromTitleTemplate"}) {
    const auto name = QLatin1String(key);
    if(input.contains(name)) {
      draft.insert(name, QJsonValue::fromVariant(input.value(name)));
    }
  }
  return draft;
}
}  // namespace

QString AppController::trackerStatusKey(const QString& taskId) const {
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  const auto& t = m_tasks.items().at(row);
  if(t.externalProvider.isEmpty() || t.externalId.isEmpty() || isReviewItem(t)) {
    return {};
  }
  return addressOf(QJsonArray{activeProfileId(),
                              QString::number(m_ciEpoch),
                              QString::number(m_statusUndoRevisions.value(taskId)),
                              taskId,
                              t.externalProvider,
                              t.externalMeta.scope,
                              t.externalMeta.project,
                              t.externalMeta.issueType,
                              t.externalUrl,
                              t.externalId,
                              t.externalMeta.status,
                              t.status});
}

void AppController::prepareJiraTransition(const PendingCheck& check) {
  const auto row = m_tasks.indexOfId(check.taskId);
  if(row < 0 || trackerStatusKey(check.taskId) != check.address) {
    return;
  }
  const auto task = m_tasks.items().at(row);
  const auto id = task.externalId;
  const auto key = pushKey(task.externalProvider, task.externalMeta.project, id);
  markPushHeld(task.id, task.status, {});
  for(const auto& provider : m_syncProviders) {
    auto* jira = qobject_cast<heap::integrations::JiraProvider*>(provider.get());
    if(!jira || task.externalUrl != jira->ticketSite() + QStringLiteral("/browse/") + id) {
      continue;
    }
    m_pendingChecks.insert(key, check);
    jira->transitionForm(id, task.status, [this, task, check, key](const QJsonObject& form, const QString& error) {
      if(m_pendingChecks.value(key).address != check.address) {
        return;
      }
      m_pendingChecks.remove(key);
      if(trackerStatusKey(task.id) != check.address || !trackerWriteEnabled(task.externalProvider)) {
        return;
      }
      if(!error.isEmpty()) {
        const auto reason =
            heap::integrations::providerMessage(*this, error, heap::integrations::RequestStage::Read, QLatin1String("transition."));
        markPushHeld(task.id, task.status, reason);
        emit trackerPushFailed(task.id, tr_("sync.pushFailed").arg(task.externalId, reason));
        return;
      }
      auto offer = form;
      offer.insert(QStringLiteral("address"), check.address);
      offer.insert(QStringLiteral("from"), task.externalMeta.status);
      offer.insert(QStringLiteral("title"), task.title);
      offer.insert(QStringLiteral("url"), task.externalUrl);
      m_jiraTransitions.insert(task.id, offer);
      emit jiraTransitionReady(task.id, check.address, offer.toVariantMap());
    });
    return;
  }
  markPushHeld(task.id, task.status, tr_("ticketForm.changed"));
}

void AppController::submitJiraTransition(const QString& taskId, const QString& address, const QString& id, const QVariantMap& values) {
  auto request = m_jiraTransitions.value(taskId);
  const auto row = m_tasks.indexOfId(taskId);
  const auto current = [this, taskId, address]() {
    const auto& gate = heap::net::FeatureGate::instance();
    const auto jira = QStringLiteral("jira");
    const auto owner = integrationConfig(jira).value(QStringLiteral("profileId")).toString();
    return !address.isEmpty() && trackerStatusKey(taskId) == address && trackerWriteEnabled(jira) && trackerEnabled(jira) &&
           (owner.isEmpty() || owner == activeProfileId()) && !gate.isPaused(heap::net::features::sync(jira)) &&
           !gate.isPaused(heap::net::features::edit(jira));
  };
  if(row < 0 || !current() || tickets::text(request, "address") != address) {
    emit jiraTransitionFinished(taskId, address, tr_("ticketForm.changed"));
    return;
  }
  const Task task = m_tasks.items().at(row);
  const auto key = pushKey(task.externalProvider, task.externalMeta.project, task.externalId);
  if(m_pendingPushes.contains(key)) {
    return;
  }
  if(task.externalProvider != QLatin1String("jira") || task.externalMeta.unsyncedStatus != task.status || id.isEmpty()) {
    emit jiraTransitionFinished(taskId, address, tr_("ticketForm.changed"));
    return;
  }
  request.insert(QStringLiteral("id"), id);
  request.insert(QStringLiteral("values"), QJsonObject::fromVariantMap(values));
  const auto done = [this, task, address, current, key](const QJsonObject& result, const QString& error) {
    if(m_pendingPushes.value(key).address != address) {
      return;
    }
    if(!error.isEmpty() || !current()) {
      m_pendingPushes.remove(key);
      QString message;
      if(error.isEmpty()) {
        message = tr_("transition.unknown");
      } else if(error.startsWith(QStringLiteral("transition.")) || error.startsWith(QStringLiteral("ticketForm."))) {
        message = tr_(error);
      } else {
        message = heap::integrations::providerMessage(*this, error);
      }
      if(current()) {
        markPushHeld(task.id, task.status, message);
      }
      emit jiraTransitionFinished(task.id, address, message);
      return;
    }
    m_jiraTransitions.remove(task.id);
    onTaskPushed(task.externalProvider, task.externalId, task.externalMeta.project, true, {}, tickets::text(result, "status"));
    emit jiraTransitionFinished(task.id, address, {});
    emit toast(tr_("transition.confirmed").arg(task.externalId, tickets::text(result, "status")));
  };
  m_pendingPushes.insert(key, PendingCheck{task.id, task.status, PushMode::Explicit, address, m_statusUndoRevisions.value(task.id)});
  m_tasks.setPushRuntime(task.id, true, {});
  ensureFreshToken(
      task.externalProvider,
      [this, request, current, done]() {
        if(current()) {
          for(const auto& provider : m_syncProviders) {
            if(auto* jira = qobject_cast<heap::integrations::JiraProvider*>(provider.get())) {
              jira->submitTransition(request, current, done);
              return;
            }
          }
        }
        done({}, tickets::changed());
      },
      [done]() {
        done({}, tickets::changed());
      });
}

QVariantMap AppController::sentryTarget(const QString& taskId) const {
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  const auto& t = m_tasks.items().at(row);
  const auto& id = t.externalProvider;
  if(id != QLatin1String("sentry") || t.externalId.isEmpty()) {
    return {};
  }
  const auto cfg = integrationConfig(id);
  const auto& metadata = t.externalMeta;
  const auto group = metadata.details.value(QStringLiteral("sentry")).toObject();
  const auto projectId = tickets::text(group, "projectId");
  const auto seen = metadata.updatedAt.toString(Qt::ISODateWithMs);
  const auto key = addressOf(QJsonArray{activeProfileId(),
                                        QString::number(m_ciEpoch),
                                        taskId,
                                        metadata.scope,
                                        metadata.project,
                                        projectId,
                                        t.externalUrl,
                                        t.externalId,
                                        seen,
                                        tickets::text(group, "count")});
  const bool matches = !projectId.isEmpty() && !metadata.project.isEmpty() && metadata.scope == scopeFingerprintFor(id) &&
                       metadata.project == cfg.value(QStringLiteral("project")).toString() &&
                       cfg.value(QStringLiteral("profileId")).toString() == activeProfileId();
  const auto* provider = reviewProvider(id);
  const bool enabled = matches && provider && provider->isConfigured() && trackerEnabled(id) &&
                       cfg.value(QStringLiteral("connected")).toBool() &&
                       !heap::net::FeatureGate::instance().isPaused(heap::net::features::sync(id));
  auto target = group.toVariantMap();
  target.insert(QStringLiteral("groupId"), t.externalId);
  target.insert(QStringLiteral("project"), metadata.project);
  target.insert(QStringLiteral("seen"), seen);
  target.insert(QStringLiteral("key"), key);
  target.insert(QStringLiteral("enabled"), enabled);
  target.insert(QStringLiteral("busy"), m_ticketActions.contains(key));
  return target;
}

void AppController::fetchSentryEvent(const QString& taskId, const QString& targetKey) {
  const auto current = [this, taskId, targetKey] {
    const auto now = sentryTarget(taskId);
    return !targetKey.isEmpty() && now.value(QStringLiteral("enabled")).toBool() &&
           now.value(QStringLiteral("key")).toString() == targetKey;
  };
  if(m_ticketActions.contains(targetKey)) {
    return;
  }
  if(!current()) {
    emit sentryEventReady(taskId, targetKey, {}, tr_("sentry.mismatch"));
    return;
  }
  m_ticketActions.insert(targetKey);
  bumpMrRevision();
  const auto done = [this, current, taskId, targetKey](const QJsonValue& value, const QString& error) {
    if(!m_ticketActions.remove(targetKey)) {
      return;
    }
    bumpMrRevision();
    if(!current() || !error.isEmpty()) {
      const auto message = !current() || error == QLatin1String("sentry.mismatch") ? tr_("sentry.mismatch")
                                                                                   : heap::integrations::providerMessage(*this, error);
      emit sentryEventReady(taskId, targetKey, {}, message);
      return;
    }
    auto event = value.toObject().toVariantMap();
    event.insert(QStringLiteral("checked"), QDateTime::currentDateTime().toString(Qt::ISODate));
    emit sentryEventReady(taskId, targetKey, event, {});
  };
  ensureFreshToken(
      QStringLiteral("sentry"),
      [this, current, done, taskId]() {
        if(current()) {
          const auto source = sentryTarget(taskId);
          reviewProvider(QStringLiteral("sentry"))
              ->sentryEvent(source.value(QStringLiteral("groupId")).toString(), source.value(QStringLiteral("projectId")).toString(), done);
          return;
        }
        done({}, QStringLiteral("sentry.mismatch"));
      },
      [done]() {
        done({}, QStringLiteral("not configured"));
      });
}

QVariantList AppController::ticketSources(const QString& taskId) const {
  QVariantList result;
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return result;
  }
  const auto& task = m_tasks.items().at(row);
  const auto& gate = heap::net::FeatureGate::instance();
  for(const auto& provider : m_syncProviders) {
    const auto* descriptor = heap::integrations::findDescriptor(provider->id());
    const auto site = provider->ticketSite();
    if(!descriptor || !descriptor->createsTickets || site.isEmpty() || provider->retired()) {
      continue;
    }
    const auto id = provider->id();
    const auto cfg = integrationConfig(id);
    const auto owner = cfg.value(QStringLiteral("profileId")).toString();
    if(!trackerEnabled(id) || !cfg.value(QStringLiteral("connected")).toBool() || (!owner.isEmpty() && owner != activeProfileId()) ||
       gate.isPaused(heap::net::features::sync(id))) {
      continue;
    }
    const auto scope = scopeFingerprintFor(id);
    const auto pull = addressOf(QJsonArray{activeProfileId(), id, site, scope});
    auto address = addressOf(QJsonArray{activeProfileId(), id, site, heap::integrations::connections::accountScope(id, cfg, scope)});
    // Keep an existing legacy receipt accessible under its exact scope.
    const auto connection = address;
    if(!task.local.issueDrafts.contains(address) && task.local.issueDrafts.contains(pull)) {
      address = pull;
    }
    const auto key = addressOf(QJsonArray{pull, QString::number(m_ciEpoch), taskId, task.externalUrl});
    const auto write = provider->issueCreationEnabled() && cfg.value(QStringLiteral("writeCreate")).toBool() &&
                       !gate.isPaused(heap::net::features::edit(id));
    QString project = cfg.value(id == QLatin1String("gitlab") ? QStringLiteral("projectId") : QStringLiteral("repo")).toString();
    if(!project.contains(QChar('/'))) {
      project.clear();
    }
    QString parent;
    if(task.externalProvider == id && task.externalMeta.scope == scope) {
      project = task.externalMeta.project;
      if(id == QLatin1String("jira")) {
        parent = task.externalId;
      }
    }
    QStringList childRequests;
    for(const auto& active : m_ticketActions) {
      if(active.startsWith(key + QChar('\n'))) {
        childRequests.append(active);
      }
    }
    result.append(QVariantMap{{QStringLiteral("provider"), id},
                              {QStringLiteral("name"), provider->displayName()},
                              {QStringLiteral("account"), trackerConnectionLabel(id)},
                              {QStringLiteral("site"), site},
                              {QStringLiteral("project"), project},
                              {QStringLiteral("parent"), parent},
                              {QStringLiteral("connection"), connection},
                              {QStringLiteral("address"), address},
                              {QStringLiteral("key"), key},
                              {QStringLiteral("write"), write},
                              {QStringLiteral("childRequests"), childRequests},
                              {QStringLiteral("busy"), m_ticketActions.contains(key)}});
  }
  return result;
}

QVariantMap AppController::ticketSource(const QString& taskId, const QString& target) const {
  // Base keys are compact JSON (no literal newlines). Keep drafts and pending receipts
  // for each parent separate from each other and from the unrelated "New issue" draft.
  const auto parts = target.split(QChar('\n'));
  for(const auto& value : ticketSources(taskId)) {
    auto item = value.toMap();
    if(target.isEmpty() || item.value(QStringLiteral("key")).toString() != parts.first()) {
      continue;
    }
    if(parts.size() == 1) {
      return item;
    }
    if(parts.size() != 3 || item.value(QStringLiteral("provider")).toString() != QLatin1String("jira") ||
       item.value(QStringLiteral("parent")).toString().isEmpty() ||
       (parts.at(1) != QLatin1String("subtask") && parts.at(1) != QLatin1String("epic")) ||
       !tickets::jiraKey(parts.last().section(QChar('-'), 0, 0), parts.last())) {
      return {};
    }
    item.insert(QStringLiteral("key"), target);
    item.insert(QStringLiteral("address"),
                addressOf(QJsonArray{item.value(QStringLiteral("address")).toString(), parts.at(1), parts.last()}));
    item.insert(QStringLiteral("relation"), parts.at(1));
    item.insert(QStringLiteral("parent"), parts.last());
    item.insert(QStringLiteral("busy"), m_ticketActions.contains(target));
    return item;
  }
  return {};
}

QVariantMap AppController::ticketDraft(const QString& taskId, const QString& target) const {
  const auto address = ticketSource(taskId, target).value(QStringLiteral("address")).toString();
  const auto row = m_tasks.indexOfId(taskId);
  if(address.isEmpty() || row < 0) {
    return {};
  }
  return m_tasks.items().at(row).local.issueDrafts.value(address).toObject().toVariantMap();
}

void AppController::replaceTicketDraft(const QString& taskId, const QString& address, const QJsonObject& draft) {
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0 || address.isEmpty()) {
    return;
  }
  auto task = m_tasks.items().at(row);
  if(task.local.issueDrafts.value(address).toObject() == draft) {
    return;
  }
  if(draft.isEmpty()) {
    task.local.issueDrafts.remove(address);
  } else {
    task.local.issueDrafts.insert(address, draft);
  }
  m_tasks.upsert(task);
  scheduleSave();
}

void AppController::saveTicketDraft(const QString& taskId, const QString& target, const QVariantMap& input) {
  if(m_ticketActions.contains(target) || ticketDraft(taskId, target).value(QStringLiteral("pending")).toBool()) {
    return;
  }
  const auto address = ticketSource(taskId, target).value(QStringLiteral("address")).toString();
  replaceTicketDraft(taskId, address, input.isEmpty() ? QJsonObject{} : draftOf(input));
}

void AppController::searchJiraFormPeople(const QString& taskId,
                                         const QString& address,
                                         const QString& project,
                                         const QString& issue,
                                         const QString& field,
                                         const QString& query,
                                         const QString& request) {
  const auto current = [this, taskId, address, project, issue] {
    if(address.isEmpty() || taskId.isEmpty()) {
      return false;
    }
    const auto id = QStringLiteral("jira");
    if(issue.isEmpty()) {
      const auto source = ticketSource(taskId, address);
      return source.value(QStringLiteral("provider")).toString() == id && source.value(QStringLiteral("write")).toBool() &&
             tickets::jiraKey(project, project + QStringLiteral("-1"));
    }
    const auto transition = m_jiraTransitions.value(taskId);
    const auto& gate = heap::net::FeatureGate::instance();
    return project.isEmpty() && tickets::text(transition, "address") == address && tickets::text(transition, "issue") == issue &&
           trackerStatusKey(taskId) == address && trackerWriteEnabled(id) && trackerEnabled(id) &&
           !gate.isPaused(heap::net::features::sync(id)) && !gate.isPaused(heap::net::features::edit(id));
  };
  const auto done = [this, current, request](const QVariantList& users, const QString& error) {
    if(!current() || error == tickets::changed()) {
      emit jiraFormPeopleFound(request, {}, tr_("ticketForm.changed"));
      return;
    }
    if(!error.isEmpty()) {
      emit jiraFormPeopleFound(request, {}, heap::integrations::providerMessage(*this, error));
      return;
    }
    QVariantList list;
    for(const auto& item : users) {
      const auto user = item.toMap();
      list.append(QVariantMap{{QStringLiteral("id"), user.value(QStringLiteral("id"))},
                              {QStringLiteral("name"), user.value(QStringLiteral("name"))}});
    }
    emit jiraFormPeopleFound(request, list, {});
  };
  if(request.isEmpty() || field.isEmpty() || query.trimmed().size() < 2 || query.size() > 128 || !current()) {
    done({}, tickets::changed());
    return;
  }
  ensureFreshToken(
      QStringLiteral("jira"),
      [this, current, project, issue, field, query, done] {
        if(current()) {
          for(const auto& provider : m_syncProviders) {
            if(auto* jira = qobject_cast<heap::integrations::JiraProvider*>(provider.get())) {
              jira->searchTicketUsers(project, issue, field == QLatin1String("assignee"), query, done);
              return;
            }
          }
        }
        done({}, tickets::changed());
      },
      [done] {
        done({}, QStringLiteral("token refresh failed"));
      });
}

void AppController::saveBeforeTrackerWrite(const std::function<void(bool)>& ready) {
  // AsyncSaver can collapse a pending snapshot into a newer generation.
  // Only release the request after a confirmed save containing its lock.
  // Its caller checks the exact draft or interval again before dispatch.
  const auto generation = m_saveGeneration + 1;
  auto connection = std::make_shared<QMetaObject::Connection>();
  *connection = connect(m_saver.get(),
                        &heap::storage::AsyncSaver::finished,
                        this,
                        [this, connection, generation, ready](const heap::storage::SaveOutcome& outcome) {
                          if(outcome.generation < generation || !*connection) {
                            return;
                          }
                          disconnect(*connection);
                          *connection = {};
                          QTimer::singleShot(0, this, [ready, ok = outcome.ok] {
                            ready(ok);
                          });
                        });
  saveStateNow();
  if(m_saveGeneration < generation) {
    disconnect(*connection);
    *connection = {};
    ready(false);
  }
}

void AppController::ticketAction(const QString& taskId, const QString& target, const QString& action, const QVariantMap& input) {
  const auto source = ticketSource(taskId, target);
  if(action == QLatin1String("defaults")) {
    const auto project = input.value(QStringLiteral("project")).toString();
    const auto type = input.value(QStringLiteral("type")).toString();
    const auto key = jiraFields::scope(source.value(QStringLiteral("connection")).toString(), project, type);
    const auto before = QJsonObject::fromVariantMap(input.value(QStringLiteral("before")).toMap());
    const auto after = QJsonObject::fromVariantMap(input.value(QStringLiteral("after")).toMap());
    const auto valid = source.value(QStringLiteral("provider")).toString() == QLatin1String("jira") &&
                       source.value(QStringLiteral("write")).toBool() && !m_ticketActions.contains(target) &&
                       key == input.value(QStringLiteral("formScope")).toString() &&
                       tickets::jiraKey(project, project + QStringLiteral("-1")) && type.toULongLong() > 0;
    if(!valid || !jiraFields::write(dataDir(), key, before, after)) {
      emit ticketActionFinished(taskId, target, {}, tr_("ticketForm.settingsFailed"));
      return;
    }
    emit ticketActionFinished(taskId, target, {{QStringLiteral("preferences"), after.toVariantMap()}}, {});
    return;
  }
  if(action == QLatin1String("preview")) {
    // A read must never trigger the normal lookup path, which adds cards and links.
    const auto key = input.value(QStringLiteral("lookup")).toString().trimmed().toUpper();
    const auto project = key.section(QChar('-'), 0, 0);
    const auto response = target + QStringLiteral("\nview:") + input.value(QStringLiteral("request")).toString();
    const auto current = [this, taskId, target] {
      const auto now = ticketSource(taskId, target);
      return now.value(QStringLiteral("provider")).toString() == QLatin1String("jira") &&
             !now.value(QStringLiteral("parent")).toString().isEmpty() && !now.contains(QStringLiteral("relation")) &&
             m_ticketActions.contains(target);
    };
    const auto fail = [this, taskId, response](const QString& error) {
      const auto message =
          heap::integrations::providerMessage(*this, error, heap::integrations::RequestStage::Read, QLatin1String("ticketForm."));
      emit ticketActionFinished(taskId, response, {}, message);
    };
    if(source.isEmpty() || !tickets::jiraKey(project, key) || m_ticketActions.contains(target)) {
      fail(tickets::changed());
      return;
    }
    m_ticketActions.insert(target);
    const auto done = [this, taskId, target, key, response, current, fail](
                          const heap::integrations::ExternalTask& issue, const QString& returned, const QString& error) {
      const bool valid = current();
      if(!m_ticketActions.remove(target)) {
        return;
      }
      if(!valid || !error.isEmpty() || returned != key || issue.providerId != QLatin1String("jira") || issue.externalId != key) {
        fail(valid && !error.isEmpty() ? error : tickets::changed());
        return;
      }
      emit ticketActionFinished(taskId,
                                response,
                                {{QStringLiteral("key"), key},
                                 {QStringLiteral("summary"), issue.title},
                                 {QStringLiteral("body"), issue.body},
                                 {QStringLiteral("status"), issue.status},
                                 {QStringLiteral("assignee"), issue.assignee},
                                 {QStringLiteral("issueType"), issue.issueType},
                                 {QStringLiteral("url"), issue.url},
                                 {QStringLiteral("details"), issue.details.toVariantMap()}},
                                {});
    };
    const auto stop = [done] {
      done({}, {}, tickets::changed());
    };
    ensureFreshToken(
        QStringLiteral("jira"),
        [this, current, key, project, done, stop] {
          if(current()) {
            for(const auto& provider : m_syncProviders) {
              if(provider->id() == QLatin1String("jira")) {
                provider->lookupTicket(
                    {{QStringLiteral("project"), project}, {QStringLiteral("lookup"), key}, {QStringLiteral("preview"), true}}, done);
                return;
              }
            }
          }
          stop();
        },
        stop);
    return;
  }
  const bool form = action == QLatin1String("form");
  const bool create = action == QLatin1String("create");
  const bool verify = action == QLatin1String("verify");
  const bool find = action == QLatin1String("find");
  const bool lookup = action == QLatin1String("lookup");
  const auto previous = ticketDraft(taskId, target);
  const auto pending = previous.value(QStringLiteral("pending")).toBool();
  const auto address = source.value(QStringLiteral("address")).toString();
  const auto providerId = source.value(QStringLiteral("provider")).toString();
  const auto key = input.value(QStringLiteral("lookup")).toString().trimmed();
  const auto localChoice = input.value(QStringLiteral("localChoice")).toString();
  const auto receipt = previous.value(QStringLiteral("receipt")).toString();
  const auto fail = [this, taskId, target](const QString& error) {
    const auto message =
        heap::integrations::providerMessage(*this, error, heap::integrations::RequestStage::Read, QLatin1String("ticketForm."));
    emit ticketActionFinished(taskId, target, {}, message);
  };
  const auto relation = source.value(QStringLiteral("relation")).toString();
  const bool related = !relation.isEmpty();
  const auto& checked = pending ? previous : input;
  if((related && (lookup || checked.value(QStringLiteral("parent")) != source.value(QStringLiteral("parent")))) ||
     checked.value(QStringLiteral("relation")).toString() != relation) {
    fail(tickets::changed());
    return;
  }
  if(source.isEmpty() || m_ticketActions.contains(target) || !(form || create || verify || lookup || find) ||
     ((form || create) && !source.value(QStringLiteral("write")).toBool()) || pending != (verify || find) ||
     ((lookup || verify) && key.isEmpty()) || (!receipt.isEmpty() && (find || key != receipt)) ||
     (!localChoice.isEmpty() && !lookup && !verify) ||
     (create && (input.value(QStringLiteral("stamp")).toString().isEmpty() || draftOf(input) != draftOf(previous)))) {
    fail(tickets::changed());
    return;
  }
  auto payload = QJsonObject::fromVariantMap(pending ? previous : input);
  payload.remove(QStringLiteral("localChoice"));
  if(lookup || verify) {
    payload.insert(QStringLiteral("lookup"), key);
  }
  if(find) {
    payload.remove(QStringLiteral("lookup"));
  }
  m_ticketActions.insert(target);
  if(create) {
    // Persist the uncertainty before dispatch. A profile change, disconnect
    // or lost reply cannot turn an unresolved creation into a fresh draft.
    auto lock = draftOf(input);
    lock.insert(QStringLiteral("pending"), true);
    replaceTicketDraft(taskId, address, lock);
  }
  const auto current = [this, target, taskId, create, form, input]() {
    const auto now = ticketSource(taskId, target);
    if(create) {
      const auto draft = ticketDraft(taskId, target);
      if(!draft.value(QStringLiteral("pending")).toBool() || draftOf(draft) != draftOf(input)) {
        return false;
      }
    }
    return m_ticketActions.contains(target) && !now.isEmpty() && (!(create || form) || now.value(QStringLiteral("write")).toBool());
  };
  const auto prepared = [this, current, taskId, target, fail, source](const QJsonObject& result, const QString& error) {
    const bool valid = current();
    if(!m_ticketActions.remove(target)) {
      return;
    }
    if(!valid || !error.isEmpty()) {
      fail(error.isEmpty() ? tickets::changed() : error);
      return;
    }
    auto formData = result.toVariantMap();
    if(source.value(QStringLiteral("provider")).toString() == QLatin1String("jira")) {
      const auto key = jiraFields::scope(
          source.value(QStringLiteral("connection")).toString(), tickets::text(result, "project"), tickets::text(result, "type"));
      formData.insert(QStringLiteral("formScope"), key);
      formData.insert(QStringLiteral("preferences"), jiraFields::read(dataDir(), key).toVariantMap());
    }
    emit ticketActionFinished(taskId, target, formData, {});
  };
  const auto done = [this, current, taskId, target, address, create, verify, find, providerId, input, fail, previous, localChoice](
                        const heap::integrations::ExternalTask& issue, const QString& returned, const QString& error) {
    const bool valid = current();
    if(!m_ticketActions.remove(target)) {
      return;
    }
    if(!valid) {
      fail(create ? tickets::unknown() : tickets::changed());
      return;
    }
    if(!error.isEmpty()) {
      if(create) {
        auto draft = draftOf(input);
        if(error == tickets::unknown()) {
          draft.insert(QStringLiteral("pending"), true);
          draft.insert(QStringLiteral("receipt"), returned);
        }
        replaceTicketDraft(taskId, address, draft);
      } else if(find && error == QLatin1String("ticketForm.notFound")) {
        replaceTicketDraft(taskId, address, draftOf(previous));
      }
      fail(error);
      return;
    }
    if(find) {
      const auto matches = issue.details.value(QStringLiteral("candidates")).toArray();
      if(matches.size() > 1) {
        emit ticketActionFinished(taskId, target, {{QStringLiteral("candidates"), matches.toVariantList()}}, {});
      } else {
        const auto candidate = matches.isEmpty() ? returned : tickets::text(matches.first().toObject(), "key");
        emit ticketActionFinished(taskId, target, {{QStringLiteral("candidate"), candidate}}, {});
      }
      return;
    }
    if(issue.providerId != providerId || issue.externalId != returned || issue.url.isEmpty() ||
       (verify && issue.title.trimmed() != previous.value(QStringLiteral("title")).toString().trimmed())) {
      fail(create ? tickets::unknown() : tickets::changed());
      return;
    }
    // Imported copies may have the same provider URL. Do not merge into
    // the first copy or make a relation until the user picks a local card.
    const auto choices = [&]() {
      QVariantList rows;
      for(const auto& t : m_tasks.items()) {
        if(t.externalProvider != providerId || t.externalUrl != issue.url || t.externalId != returned || isReviewItem(t) ||
           !trackerMatchesScope(providerId, t.externalMeta.scope)) {
          continue;
        }
        const auto identity = addressOf(QJsonArray{target,
                                                   t.id,
                                                   t.externalUrl,
                                                   t.externalMeta.scope,
                                                   t.externalMeta.project,
                                                   t.externalMeta.details.value(QStringLiteral("kind")).toString(),
                                                   t.title,
                                                   t.status,
                                                   t.archived});
        rows.append(QVariantMap{{QStringLiteral("choice"), identity},
                                {QStringLiteral("id"), t.id},
                                {QStringLiteral("title"), t.title},
                                {QStringLiteral("column"), columnDisplayName(t.status)},
                                {QStringLiteral("archived"), t.archived}});
      }
      return rows;
    };
    auto rows = choices();
    if(rows.size() < 2 && localChoice.isEmpty()) {
      mergeExternalTasks(providerId, providerId + QChar('-'), {issue}, false);
      rows = choices();
    }
    QString linked;
    if(localChoice.isEmpty() && rows.size() == 1) {
      linked = rows.first().toMap().value(QStringLiteral("id")).toString();
    } else if(!localChoice.isEmpty()) {
      for(const auto& row : std::as_const(rows)) {
        if(row.toMap().value(QStringLiteral("choice")).toString() == localChoice) {
          linked = row.toMap().value(QStringLiteral("id")).toString();
          break;
        }
      }
    }
    // The verified local id can itself look like an ambiguous tracker key.
    // Only free-form references should go through resolveTaskRef_.
    // Siblings share their real Jira parent. Do not invent a local dependency between them.
    const bool child = !(create ? input : previous).value(QStringLiteral("relation")).toString().isEmpty();
    if(linked.isEmpty() || (!child && linked != taskId && !addResolvedRelatedLink_(taskId, linked, true))) {
      if(create || verify) {
        auto draft = draftOf(create ? input : previous);
        draft.insert(QStringLiteral("pending"), true);
        draft.insert(QStringLiteral("receipt"), returned);
        replaceTicketDraft(taskId, address, draft);
      }
      if(linked.isEmpty() && !rows.isEmpty()) {
        emit ticketActionFinished(taskId,
                                  target,
                                  {{QStringLiteral("localChoices"), rows},
                                   {QStringLiteral("key"), returned},
                                   {QStringLiteral("url"), issue.url},
                                   {QStringLiteral("title"), issue.title}},
                                  {});
      } else {
        fail(QStringLiteral("ticketForm.linkFailed"));
      }
      return;
    }
    if(create || verify) {
      replaceTicketDraft(taskId, address, {});
    }
    emit ticketActionFinished(taskId,
                              target,
                              {{QStringLiteral("linked"), linked},
                               {QStringLiteral("url"), issue.url},
                               {QStringLiteral("title"), issue.title},
                               {QStringLiteral("key"), returned}},
                              {});
  };
  const auto stop = [form, prepared, done]() {
    if(form) {
      prepared({}, tickets::changed());
    } else {
      done({}, {}, tickets::changed());
    }
  };
  const auto dispatch = [this, providerId, current, payload, form, create, prepared, done, stop](bool saved) {
    if(!saved) {
      done({}, {}, QStringLiteral("ticketForm.storage"));
      return;
    }
    if(!current()) {
      stop();
      return;
    }
    ensureFreshToken(
        providerId,
        [this, providerId, current, payload, form, create, prepared, done, stop]() {
          if(current()) {
            for(const auto& provider : m_syncProviders) {
              if(provider->id() != providerId) {
                continue;
              }
              if(form) {
                provider->ticketForm(payload, prepared);
              } else if(create) {
                provider->createTicket(payload, current, done);
              } else {
                provider->lookupTicket(payload, done);
              }
              return;
            }
          }
          stop();
        },
        stop);
  };
  if(create) {
    saveBeforeTrackerWrite(dispatch);
  } else {
    dispatch(true);
  }
}
