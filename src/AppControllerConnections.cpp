#include "AppController.h"

#include "integrations/ProviderRegistry.h"
#include "integrations/SecretStore.h"
#include "integrations/TrackerConnections.h"

#include <QCryptographicHash>
#include <QJsonDocument>

namespace {
namespace slotsFor = heap::integrations::connections;

QString displayName(const QJsonObject& cfg, const QString& fallback) {
  QStringList parts;
  for(const auto* field : {"connectionName", "account", "email", "login", "username"}) {
    const auto value = cfg.value(QLatin1String(field)).toString().trimmed();
    if(!value.isEmpty()) {
      parts.append(value);
      break;
    }
  }
  for(const auto* field : {"siteUrl", "host", "baseUrl"}) {
    const auto address = cfg.value(QLatin1String(field)).toString().trimmed();
    if(!address.isEmpty()) {
      const auto site = QUrl::fromUserInput(address);
      parts.append(site.toString(QUrl::RemoveUserInfo | QUrl::RemoveQuery | QUrl::RemoveFragment | QUrl::StripTrailingSlash));
      break;
    }
  }
  for(const auto* field : {"repo", "project", "projectId"}) {
    const auto project = cfg.value(QLatin1String(field)).toString().trimmed();
    if(!project.isEmpty()) {
      parts.append(project);
      break;
    }
  }
  return parts.isEmpty() ? fallback : parts.join(QStringLiteral(" · "));
}

QStringList secretFields(const heap::integrations::ProviderDescriptor& d) {
  auto fields = d.secretKeys;
  if(d.oauth.supported) {
    fields.append(QStringLiteral("refreshToken"));
  }
  return fields;
}
}  // namespace

QString AppController::dismissalKey(const QString& id, const QString& url) {
  if(url.isEmpty()) {
    return id;
  }
  const auto canonical = QUrl(url).adjusted(QUrl::StripTrailingSlash | QUrl::RemoveFragment | QUrl::RemoveQuery).toEncoded();
  return id + QChar('\n') + QString::fromLatin1(QCryptographicHash::hash(canonical, QCryptographicHash::Sha256).toHex());
}

void AppController::setExternalTaskDismissed(const Task& task, bool hidden) {
  if(task.externalProvider.isEmpty() || task.externalId.isEmpty()) {
    return;
  }
  const auto id = task.externalProvider;
  if(!slotsFor::supported(id)) {
    if(hidden) {
      dismissExternalTask(id, task.externalId);
    } else {
      restoreExternalTask(id, task.externalId);
    }
    return;
  }
  auto settings = settingsMap();
  auto integrations = settings.value(QStringLiteral("integrations")).toMap();
  auto current = integrations.value(id).toMap();
  auto others = current.value(QStringLiteral("savedConnections")).toMap();
  const auto prefix = slotsFor::scopePrefix(task.externalMeta.scope);
  const auto owner = prefix.isEmpty() ? QStringLiteral("primary") : prefix.chopped(1);
  const bool active = owner == current.value(QStringLiteral("connectionId"), QStringLiteral("primary")).toString();
  if(!active && !others.contains(owner)) {
    return;
  }
  auto cfg = active ? current : others.value(owner).toMap();
  auto byProfile = cfg.value(QStringLiteral("dismissedTasks")).toMap();
  auto ids = byProfile.value(activeProfileId()).toStringList();
  const auto key = dismissalKey(task.externalId, task.externalUrl);
  if(hidden) {
    if(ids.contains(key)) {
      return;
    }
    ids.append(key);
  } else {
    const auto removed = ids.removeAll(key);
    if(ids.removeAll(task.externalId) == 0 && !removed) {
      return;
    }
  }
  byProfile.insert(activeProfileId(), ids);
  if(active) {
    setIntegrationField(id, QStringLiteral("dismissedTasks"), byProfile);
    return;
  }
  // Bookkeeping on an inactive slot must neither select it nor change the
  // active connection's scope, grants, or requests in progress.
  cfg.insert(QStringLiteral("dismissedTasks"), byProfile);
  others.insert(owner, cfg);
  current.insert(QStringLiteral("savedConnections"), others);
  integrations.insert(id, current);
  settings.insert(QStringLiteral("integrations"), integrations);
  m_appSettingsJson = QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(settings)).toJson(QJsonDocument::Compact));
  emit appSettingsJsonChanged();
  scheduleSave();
}

QString AppController::trackerCredentialField(const QString& providerId, const QString& field) const {
  if(providerId.isEmpty() || providerId.contains(QChar('/'))) {
    return {};
  }
  const auto id = slotsFor::supported(providerId) ? settingsMap()
                                                        .value(QStringLiteral("integrations"))
                                                        .toMap()
                                                        .value(providerId)
                                                        .toMap()
                                                        .value(QStringLiteral("connectionId"), QStringLiteral("primary"))
                                                        .toString()
                                                  : QStringLiteral("primary");
  return slotsFor::secret(id, field);
}

QString AppController::trackerConnectionLabel(const QString& providerId) const {
  const auto cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  const auto name = cfg.value(QStringLiteral("connectionName")).toString();
  return !name.isEmpty() || cfg.value(QStringLiteral("savedConnections")).toMap().isEmpty() ? name : tr_("trackerAccount.primary");
}

bool AppController::trackerConnectionBusy(const QString& providerId) const {
  return m_loadingTrackerConnections.contains(providerId);
}

QVariantList AppController::trackerConnections(const QString& providerId) const {
  if(!slotsFor::supported(providerId)) {
    return {};
  }
  const auto* d = heap::integrations::findDescriptor(providerId);
  if(!d) {
    return {};
  }
  const auto cfg = QJsonObject::fromVariantMap(settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap());
  const auto others = cfg.value(QStringLiteral("savedConnections")).toObject();
  if(others.isEmpty() && !cfg.value(QStringLiteral("connected")).toBool() && !hasIntegrationSecret(providerId, QStringLiteral("token"))) {
    return {};
  }
  QVariantList rows;
  const auto add = [&](const QJsonObject& item, bool active) {
    const auto profile = item.value(QStringLiteral("profileId")).toString();
    const auto id = slotsFor::slot(item);
    const auto name = displayName(item, tr_("trackerAccount.primary"));
    rows.append(QVariantMap{{QStringLiteral("id"), id},
                            {QStringLiteral("label"), name},
                            {QStringLiteral("profileId"), profile},
                            {QStringLiteral("profileName"), trackerProfileName(profile)},
                            {QStringLiteral("active"), active}});
  };
  add(cfg, true);
  for(auto it = others.begin(); it != others.end(); ++it) {
    const auto item = slotsFor::saved(*d, it.value().toObject());
    if(!item.isEmpty() && slotsFor::slot(item) == it.key() && it.key() != slotsFor::slot(cfg)) {
      add(item, false);
    }
  }
  return rows;
}

QVariantMap AppController::taskTrackerConnection(const QString& taskId) const {
  const auto row = m_tasks.indexOfId(taskId);
  if(row < 0) {
    return {};
  }
  const auto& task = m_tasks.items().at(row);
  const auto provider = task.externalProvider;
  if(!slotsFor::supported(provider)) {
    return {};
  }
  const auto prefix = slotsFor::scopePrefix(task.externalMeta.scope);
  const auto slot = prefix.isEmpty() ? QStringLiteral("primary") : prefix.chopped(1);
  const auto choices = trackerConnections(provider);
  for(const auto& item : choices) {
    auto choice = item.toMap();
    if(choice.value(QStringLiteral("id")).toString() != slot) {
      continue;
    }
    if(choices.size() < 2 && choice.value(QStringLiteral("active")).toBool()) {
      return {};
    }
    return choice;
  }
  if(slot == integrationConfig(provider).value(QStringLiteral("connectionId"), QStringLiteral("primary")).toString()) {
    return {};
  }
  // A copied profile can refer to an account that never existed on this device.
  // There is no saved slot to select, unlike an inactive but known account.
  return {{QStringLiteral("active"), false},
          {QStringLiteral("missing"), true},
          {QStringLiteral("noSource"), externalUrlFor(taskId).isEmpty()},
          {QStringLiteral("label"), tr_("trackerAccount.removed")}};
}

QVariantMap AppController::trackerConnectionChange(const QString& providerId, const QString& destination, const QString& name) const {
  const bool recovering = destination == QLatin1String("recover");
  const auto unavailable = m_unavailableTrackerConnections.value(providerId);
  if(recovering && (unavailable.first != activeProfileId() || unavailable.second.isEmpty() || !m_secretStore ||
                    m_secretStore->has(providerId, slotsFor::secret(unavailable.second, QStringLiteral("token"))))) {
    return {};
  }
  const auto choices = trackerConnections(providerId);
  if(choices.isEmpty() || activeProfileId().isEmpty()) {
    return {};
  }
  const auto cfg = QJsonObject::fromVariantMap(settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap());
  const auto current = choices.first().toMap();
  const bool adding = destination == QLatin1String("add");
  const bool removing = destination == QLatin1String("remove");
  const auto clean = name.simplified();
  auto target = recovering ? unavailable.second : destination;
  QString to;
  QString owner;
  if(adding) {
    if(clean.isEmpty() || clean.size() > 64 || clean.contains(QStringLiteral("://")) || !cfg.value(QStringLiteral("connected")).toBool()) {
      return {};
    }
    const auto others = cfg.value(QStringLiteral("savedConnections")).toObject();
    for(const auto& entry : choices) {
      const auto option = entry.toMap();
      const auto other =
          option.value(QStringLiteral("active")).toBool() ? cfg : others.value(option.value(QStringLiteral("id")).toString()).toObject();
      if(other.value(QStringLiteral("connectionName")).toString().compare(clean, Qt::CaseInsensitive) == 0 ||
         option.value(QStringLiteral("label")).toString().compare(clean, Qt::CaseInsensitive) == 0) {
        return {};
      }
    }
    owner = activeProfileId();
    to = clean;
  } else {
    if(!clean.isEmpty()) {
      return {};
    }
    for(const auto& entry : choices) {
      const auto option = entry.toMap();
      if(option.value(QStringLiteral("active")).toBool()) {
        continue;
      }
      const auto id = option.value(QStringLiteral("id")).toString();
      if(!removing && target != id) {
        continue;
      }
      const auto profile = option.value(QStringLiteral("profileId")).toString();
      if(!removing && !profile.isEmpty() && profile != activeProfileId() && profileIndexOf(profile) >= 0) {
        continue;
      }
      to = option.value(QStringLiteral("label")).toString();
      owner = profile;
      target = id;
      if(profile == activeProfileId() || !removing) {
        break;
      }
    }
    if(to.isEmpty()) {
      return {};
    }
  }
  const QJsonArray tuple{providerId, activeProfileId(), destination, target, clean, QString::number(m_accessEpoch.value(providerId)), cfg};
  const auto key = QString::fromLatin1(
      QCryptographicHash::hash(QJsonDocument(tuple).toJson(QJsonDocument::Compact), QCryptographicHash::Sha256).toHex());
  return {{QStringLiteral("key"), key},
          {QStringLiteral("id"), target},
          {QStringLiteral("destination"), destination},
          {QStringLiteral("from"), current.value(QStringLiteral("label"))},
          {QStringLiteral("to"), to},
          {QStringLiteral("profile"), trackerProfileName(owner)},
          {QStringLiteral("name"), clean}};
}

bool AppController::changeTrackerConnection(const QString& providerId,
                                            const QString& destination,
                                            const QString& name,
                                            const QString& key) {
  const auto* d = heap::integrations::findDescriptor(providerId);
  const auto choice = trackerConnectionChange(providerId, destination, name);
  if(!d || !m_secretStore || key.isEmpty() || choice.value(QStringLiteral("key")).toString() != key) {
    emit toast(tr_("ticketForm.changed"), QStringLiteral("warning"));
    return false;
  }
  if(trackerConnectionBusy(providerId) || m_refreshing.contains(providerId)) {
    emit toast(tr_("trackerProfile.busy"), QStringLiteral("warning"));
    return false;
  }
  const auto cfg = QJsonObject::fromVariantMap(settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap());
  auto others = cfg.value(QStringLiteral("savedConnections")).toObject();
  const auto previous = slotsFor::slot(cfg);
  const auto target = choice.value(QStringLiteral("id")).toString();
  const bool adding = destination == QLatin1String("add");
  const bool removing = destination == QLatin1String("remove");
  const bool recovering = destination == QLatin1String("recover");
  QJsonObject next;
  if(adding) {
    next.insert(QStringLiteral("connectionId"), QUuid::createUuid().toString(QUuid::WithoutBraces));
    next.insert(QStringLiteral("connectionName"), choice.value(QStringLiteral("name")).toString());
    next.insert(QStringLiteral("profileId"), activeProfileId());
    next.insert(QStringLiteral("connected"), false);
  } else {
    next = slotsFor::saved(*d, others.take(target).toObject());
    if(next.isEmpty() || slotsFor::slot(next) != target) {
      return false;
    }
  }
  if(!removing) {
    const auto saved = slotsFor::saved(*d, cfg);
    if(saved.isEmpty()) {
      emit toast(tr_("trackerAccount.invalid"), QStringLiteral("warning"));
      return false;
    }
    others.insert(previous, saved);
  }
  if(!others.isEmpty()) {
    next.insert(QStringLiteral("savedConnections"), others);
  }

  // Load only the requested slot. All other fields and connections stay
  // in the system store. A stale completion cannot change the active slot.
  QVector<QPair<QString, QString>> read;
  const auto fields = secretFields(*d);
  if(recovering) {
    // Switching into a disconnected slot must never erase a key that may
    // just be locked, or start using it if the keychain later unlocks.
    next.insert(QStringLiteral("connected"), false);
    next.insert(QStringLiteral("heldSecrets"), QJsonArray::fromStringList(fields));
    next.insert(QStringLiteral("accountId"), QUuid::createUuid().toString(QUuid::WithoutBraces));
    next.remove(QStringLiteral("authMode"));
    next.remove(QStringLiteral("tokenExpiresAt"));
    next.remove(QStringLiteral("cloudId"));
    next.remove(QStringLiteral("siteUrl"));
  } else if(!adding) {
    for(const auto& f : fields) {
      const auto storageKey = slotsFor::secret(target, f);
      if(!m_secretStore->has(providerId, storageKey)) {
        read.append({providerId, storageKey});
      }
    }
  }
  m_loadingTrackerConnections.insert(providerId);
  emit integrationSecretsChanged();
  m_secretStore->load(read, [this, providerId, destination, name, key, previous, target, removing, recovering, fields, next]() {
    m_loadingTrackerConnections.remove(providerId);
    if(m_refreshing.contains(providerId) ||
       trackerConnectionChange(providerId, destination, name).value(QStringLiteral("key")).toString() != key) {
      emit integrationSecretsChanged();
      emit toast(tr_("ticketForm.changed"), QStringLiteral("warning"));
      return;
    }
    if(next.value(QStringLiteral("connected")).toBool() &&
       !m_secretStore->has(providerId, slotsFor::secret(target, QStringLiteral("token")))) {
      m_unavailableTrackerConnections.insert(providerId, qMakePair(activeProfileId(), target));
      emit integrationSecretsChanged();
      emit toast(tr_("trackerAccount.locked"), QStringLiteral("warning"));
      return;
    }
    auto settings = QJsonObject::fromVariantMap(settingsMap());
    auto integrations = settings.value(QStringLiteral("integrations")).toObject();
    integrations.insert(providerId, next);
    settings.insert(QStringLiteral("integrations"), integrations);
    m_switchingConnections.insert(providerId, next);
    const auto epoch = m_ciEpoch;
    setAppSettingsJson(QString::fromUtf8(QJsonDocument(settings).toJson(QJsonDocument::Compact)));
    m_switchingConnections.remove(providerId);
    if(epoch == m_ciEpoch) {
      resetCiReads();
    }
    if(removing) {
      for(const auto& f : fields) {
        m_secretStore->remove(providerId, slotsFor::secret(previous, f));
      }
    }
    // A folded card has a cached projection too. Remove only the outgoing
    // projection, not the saved links, notes, or a separately watched branch.
    for(auto it = m_foldedReviews.begin(); it != m_foldedReviews.end();) {
      if(providerId != QLatin1String("jira") && it->provider != providerId) {
        ++it;
        continue;
      }
      if(m_tasks.gitFactsFor(it.key()).value(QStringLiteral("prUrl")).toString() == it->url) {
        m_tasks.setGitInfoForId(it.key(), reviewGitFacts({}, {}, {}, {}));
      }
      it = m_foldedReviews.erase(it);
    }
    if(foldReviewCardsIntoIssues() > 0) {
      scheduleSave();
    }
    updateInbox();
    bumpMrRevision();
    emit integrationSecretsChanged();
    emit integrationStatesChanged();
    emit toast(tr_(recovering ? "trackerAccount.recovered" : "trackerAccount.selected"), QStringLiteral("success"));
  });
  return true;
}
