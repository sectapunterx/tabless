#include "AppController.h"

#include "integrations/JiraProvider.h"
#include "integrations/TicketForm.h"
#include "local/Sessions.h"
#include "net/FeatureGate.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QUuid>

#include <utility>

namespace {

QString worklogWriteBlock(const QVariantMap& config, bool readOnly) {
  if(readOnly) {
    return QStringLiteral("worklog.readOnly");
  }
  if(!config.value(QStringLiteral("writeWorklog")).toBool()) {
    return QStringLiteral("worklog.off");
  }
  if(heap::net::FeatureGate::instance().isPaused(heap::net::features::edit(QStringLiteral("jira")))) {
    return QStringLiteral("worklog.paused");
  }
  return {};
}

QString nonce() {
  return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QString localTimeOf(qint64 seconds) {
  const auto local = QDateTime::fromSecsSinceEpoch(seconds).toLocalTime();
  return local.toOffsetFromUtc(local.offsetFromUtc()).toString(Qt::ISODate);
}

}  // namespace

QVariantList AppController::worklogSources(const QString& taskId) const {
  QVariantList out;
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return out;
  }
  const auto& task = m_tasks.items().at(row);
  QStringList targets;
  if(task.externalProvider == QLatin1String("jira")) {
    targets.append(taskId);
  }
  for(const auto& link : task.local.related) {
    if((link.profileId.isEmpty() || link.profileId == activeProfileId()) && !targets.contains(link.target)) {
      targets.append(link.target);
    }
  }
  if(targets.isEmpty()) {
    return out;
  }
  const auto jira = QStringLiteral("jira");
  const auto cfg = integrationConfig(jira);
  const auto scope = scopeFingerprintFor(jira);
  const auto& gate = heap::net::FeatureGate::instance();
  const bool active = cfg.value(QStringLiteral("connected")).toBool() && trackerEnabled(jira) &&
                      cfg.value(QStringLiteral("profileId")).toString() == activeProfileId() &&
                      !gate.isPaused(heap::net::features::sync(jira));
  const auto blocked = worklogWriteBlock(cfg, m_saveBlocked || m_loading);
  QString site;
  for(const auto& provider : m_syncProviders) {
    if(provider->id() == jira && !provider->retired()) {
      site = provider->ticketSite();
    }
  }
  for(const auto& targetId : std::as_const(targets)) {
    const auto index = m_tasks.indexOfId(targetId);
    if(index < 0) {
      continue;
    }
    const auto& issue = m_tasks.items().at(index);
    if(issue.externalProvider != jira || issue.externalId.isEmpty()) {
      continue;
    }
    const auto& meta = issue.externalMeta;
    const bool match = active && meta.scope == scope && !meta.goneUpstream && !meta.outOfScope && !site.isEmpty() &&
                       issue.externalUrl == site + QStringLiteral("/browse/") + issue.externalId &&
                       heap::integrations::tickets::jiraKey(meta.project, issue.externalId);
    const auto address = QString::fromUtf8(QJsonDocument(QJsonArray{activeProfileId(),
                                                                    QString::number(m_ciEpoch),
                                                                    taskId,
                                                                    targetId,
                                                                    jira,
                                                                    scope,
                                                                    meta.project,
                                                                    issue.externalUrl,
                                                                    issue.externalId})
                                               .toJson(QJsonDocument::Compact));
    out.append(QVariantMap{{QStringLiteral("address"), address},
                           {QStringLiteral("taskId"), targetId},
                           {QStringLiteral("gone"), meta.goneUpstream},
                           {QStringLiteral("outsideFilter"), meta.outOfScope},
                           {QStringLiteral("issue"), issue.externalId},
                           {QStringLiteral("url"), issue.externalUrl},
                           {QStringLiteral("title"), issue.title},
                           {QStringLiteral("project"), meta.project},
                           {QStringLiteral("site"), site},
                           {QStringLiteral("active"), match},
                           {QStringLiteral("write"), match && blocked.isEmpty()},
                           {QStringLiteral("writeBlock"), match ? blocked : QString()}});
  }
  return out;
}

QJsonObject AppController::worklogRequest(const QString& taskId, const QString& sessionId, const QString& address, bool write) const {
  const int row = m_tasks.indexOfId(taskId);
  if(row < 0 || sessionId.isEmpty() || address.isEmpty() || (write && (m_saveBlocked || m_loading))) {
    return {};
  }
  const auto& task = m_tasks.items().at(row);
  const TimerSession* selected = nullptr;
  for(const auto& session : task.local.sessions) {
    if(session.id == sessionId) {
      if(selected) {
        return {};
      }
      selected = &session;
    }
  }
  if(!selected || !selected->start.isValid() || !selected->end.isValid() || selected->end > QDateTime::currentDateTime() ||
     heap::local::sessions::lengthOf(*selected) <= 0) {
    return {};
  }
  const auto sources = worklogSources(taskId);
  for(const auto& item : sources) {
    const auto source = item.toMap();
    if(source.value(QStringLiteral("address")).toString() != address || !source.value(QStringLiteral("active")).toBool() ||
       (write && !source.value(QStringLiteral("write")).toBool())) {
      continue;
    }
    const auto history = task.local.worklogs.value(sessionId);
    if(!history.isUndefined() && !history.isArray()) {
      return {};
    }
    return {{QStringLiteral("site"), source.value(QStringLiteral("site")).toString()},
            {QStringLiteral("project"), source.value(QStringLiteral("project")).toString()},
            {QStringLiteral("key"), source.value(QStringLiteral("issue")).toString()},
            {QStringLiteral("from"), selected->start.toSecsSinceEpoch()},
            {QStringLiteral("duration"), heap::local::sessions::lengthOf(*selected)},
            {QStringLiteral("history"), history.toArray()}};
  }
  return {};
}

void AppController::keepWorklogs(const QString& task, const QString& session, const QJsonArray& history) {
  const auto row = m_tasks.indexOfId(task);
  if(row < 0) {
    return;
  }
  auto updated = m_tasks.items().at(row);
  if(updated.local.worklogs.value(session).toArray() == history) {
    return;
  }
  if(history.isEmpty()) {
    updated.local.worklogs.remove(session);
  } else {
    updated.local.worklogs.insert(session, history);
  }
  m_tasks.upsert(updated);
  scheduleSave();
}

void AppController::cancelWorklog() {
  const auto operation = m_worklog;
  m_worklog = {};
  if(!operation.running.isEmpty() || !operation.consent.isEmpty()) {
    emit worklogResult(operation.task, operation.session, operation.address, {}, tr_("worklog.changed"));
  }
}

void AppController::worklogAction(const QString& taskId, const QString& sessionId, const QString& address, const QString& consent) {
  const bool write = !consent.isEmpty();
  const auto request = worklogRequest(taskId, sessionId, address, write);
  if(request.isEmpty() || !m_worklog.running.isEmpty() ||
     (write && (m_worklog.consent != consent || m_worklog.task != taskId || m_worklog.session != sessionId ||
                m_worklog.address != address || m_worklog.request != request || m_worklog.preview.isEmpty()))) {
    emit worklogResult(taskId, sessionId, address, {}, tr_("worklog.changed"));
    return;
  }
  const auto preview = m_worklog.preview;
  const auto serial = nonce();
  m_worklog = {};
  m_worklog.task = taskId;
  m_worklog.session = sessionId;
  m_worklog.address = address;
  m_worklog.running = serial;
  auto expected = request;
  if(write) {
    auto history = request.value(QStringLiteral("history")).toArray();
    history.append(preview.value(QStringLiteral("reservation")));
    expected.insert(QStringLiteral("history"), history);
  }
  const auto current = [this, serial, taskId, sessionId, address, write, expected] {
    return m_worklog.running == serial && worklogRequest(taskId, sessionId, address, write) == expected;
  };
  const auto done = [this, serial, taskId, sessionId, address, write, current, request](const QJsonObject& form, const QString& error) {
    if(m_worklog.running != serial) {
      return;
    }
    const bool valid = current();
    m_worklog.running.clear();
    if(!valid || !error.isEmpty()) {
      if(valid && write && !form.value(QStringLiteral("uncertain")).toBool()) {
        keepWorklogs(taskId, sessionId, request.value(QStringLiteral("history")).toArray());
      }
      QString message;
      if(!valid) {
        message = tr_("worklog.changed");
      } else {
        message = error.startsWith(QStringLiteral("worklog.")) ? tr_(error) : providerReason(error);
      }
      emit worklogResult(taskId, sessionId, address, {}, message);
      if(write) {
        emit toast(message, QStringLiteral("warning"));
      }
      return;
    }
    const auto history = form.value(QStringLiteral("history")).toArray();
    keepWorklogs(taskId, sessionId, history);
    auto result = form.toVariantMap();
    result.remove(QStringLiteral("reservation"));
    result.remove(QStringLiteral("history"));
    const auto duration = form.value(QStringLiteral("seconds")).toInt();
    const auto at = form.value(QStringLiteral("at")).toInteger();
    if(duration > 0) {
      result.insert(QStringLiteral("localStart"), localTimeOf(at));
      result.insert(QStringLiteral("localEnd"), localTimeOf(at + duration));
    }
    QString message;
    if(write) {
      const auto id = history.last().toObject().value(QStringLiteral("id")).toString();
      message = tr_("worklog.saved").arg(form.value(QStringLiteral("key")).toString(), id);
      emit toast(message, QStringLiteral("success"));
    } else if(!duration) {
      message = tr_("worklog.covered");
    } else if(!form.value(QStringLiteral("allowed")).toBool()) {
      message = tr_("worklog.denied");
    } else if(worklogRequest(taskId, sessionId, address, true).isEmpty()) {
      const auto blocked = worklogWriteBlock(integrationConfig(QStringLiteral("jira")), m_saveBlocked || m_loading);
      message = tr_(blocked.isEmpty() ? QStringLiteral("worklog.changed") : blocked);
    } else {
      m_worklog.consent = nonce();
      m_worklog.request = request;
      m_worklog.request.insert(QStringLiteral("history"), history);
      m_worklog.preview = form;
      result.insert(QStringLiteral("consent"), m_worklog.consent);
    }
    emit worklogResult(taskId, sessionId, address, result, message);
  };
  const auto readOrSubmit = [this, write, current, request, preview, done] {
    if(!current()) {
      done({}, QStringLiteral("worklog.changed"));
      return;
    }
    ensureFreshToken(
        QStringLiteral("jira"),
        [this, write, current, request, preview, done] {
          if(current()) {
            for(const auto& provider : m_syncProviders) {
              auto* jira = qobject_cast<heap::integrations::JiraProvider*>(provider.get());
              if(!jira || jira->retired()) {
                continue;
              }
              if(write) {
                jira->submitWorklog(request, preview, current, done);
              } else {
                jira->worklogForm(request, current, done);
              }
              return;
            }
          }
          done({}, QStringLiteral("worklog.changed"));
        },
        [done] {
          done({}, QStringLiteral("token refresh failed"));
        });
  };
  if(!write) {
    readOrSubmit();
    return;
  }

  // Persist the exact interval first. AsyncSaver may coalesce our generation
  // with a newer one. Only dispatch after a successful save containing the
  // reservation, and only if this session and its grant still match.
  keepWorklogs(taskId, sessionId, expected.value(QStringLiteral("history")).toArray());
  saveBeforeTrackerWrite([this, serial, readOrSubmit, done](bool saved) {
    if(m_worklog.running != serial) {
      return;
    }
    if(saved) {
      readOrSubmit();
    } else {
      done({}, QStringLiteral("worklog.storage"));
    }
  });
}
