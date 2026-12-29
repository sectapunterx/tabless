// Features paused after failing again and again (owner, 2026-10-21).
//
// net/FeatureGate.h keeps the rule and the records; here is what the app
// does with them: where the records live (feature-pause.json next to
// state.json, so a restart does not start the hammering over), the rows of
// the problems strip, and the strip's three answers — switch the feature off
// (its own setting; a connection is never removed), try once now, hide the
// line. Nothing here switches anything off by itself.

#include "AppController.h"

#include "git/GitWatcher.h"
#include "integrations/IntegrationProvider.h"
#include "integrations/LiveSync.h"
#include "integrations/ProviderRegistry.h"
#include "integrations/TrackerConnections.h"
#include "net/FeatureGate.h"
#include "platform/Paths.h"
#include "sync/GitSyncPolicy.h"
#include "text/LocaleFormat.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>
#include <QUuid>

#include <utility>

namespace {

using heap::net::FeatureGate;

// "sync:jira" → {"sync", "jira"}; "codeowners" → {"codeowners", ""}.
QPair<QString, QString> splitFeature(const QString& id) {
  const qsizetype colon = id.indexOf(QLatin1Char(':'));
  if(colon < 0) {
    return {id, QString()};
  }
  return {id.left(colon), id.mid(colon + 1)};
}

}  // namespace

void AppController::initFeatureGate() {
  FeatureGate& gate = FeatureGate::instance();
  // A test run keeps it in memory: its profile outlives the run, and a
  // pause left by one run would quietly hold the next one's requests.
  gate.setStorePath(QStandardPaths::isTestModeEnabled() ? QString() : heap::paths::dataDir() + QStringLiteral("/feature-pause.json"));
  connect(&gate, &FeatureGate::changed, this, &AppController::pausedFeaturesChanged, Qt::UniqueConnection);
  connect(&gate, &FeatureGate::resumed, this, [this](const QString& feature) {
    const auto [kind, arg] = splitFeature(feature);
    QString name = tr_(QStringLiteral("feature.") + kind);
    if(!arg.isEmpty()) {
      name = name.arg(kind == QLatin1String("calendar") ? arg : providerDisplayName(arg));
    }
    emit toast(tr_("pause.resumed").arg(name), QStringLiteral("success"));
  });
}

QString AppController::featureHostOf(const QString& providerId) const {
  const QVariantMap cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  for(const QString& key : {QStringLiteral("baseUrl"), QStringLiteral("host"), QStringLiteral("url"), QStringLiteral("site")}) {
    const QString v = cfg.value(key).toString().trimmed();
    if(!v.isEmpty()) {
      const QUrl u = QUrl::fromUserInput(v);
      return u.host().isEmpty() ? v : u.host();
    }
  }
  return providerDisplayName(providerId);
}

QVariantList AppController::pausedFeatures() const {
  const FeatureGate& gate = FeatureGate::instance();
  QSet<QString> trackers;
  for(const auto& p : m_syncProviders) {
    trackers.insert(p->id());
  }
  for(auto it = m_directoryClients.constBegin(); it != m_directoryClients.constEnd(); ++it) {
    trackers.insert(it.key());
  }
  QHash<QString, QString> calendars;
  for(const QVariant& v : calendarSubscriptionSettings()) {
    const QVariantMap m = v.toMap();
    calendars.insert(m.value(QStringLiteral("id")).toString(), m.value(QStringLiteral("name")).toString());
  }
  const QDate today = gate.now().date();
  QVariantList out;
  for(const QString& id : gate.pausedFeatures()) {
    const heap::net::FeatureRecord r = gate.record(id);
    const auto [kind, arg] = splitFeature(id);
    QString nameArg;
    if(kind == QLatin1String("sync") || kind == QLatin1String("live") || kind == QLatin1String("ci") || kind == QLatin1String("edit")) {
      if(!trackers.contains(arg)) {
        continue;  // disconnected since: nothing of it asks anything
      }
      nameArg = providerDisplayName(arg);
    } else if(kind == QLatin1String("calendar")) {
      if(!calendars.contains(arg)) {
        continue;
      }
      nameArg = calendars.value(arg);
    }
    const QDateTime since = r.firstFailureAt.isValid() ? r.firstFailureAt : r.pausedAt;
    QVariantMap m;
    m.insert(QStringLiteral("id"), id);
    m.insert(QStringLiteral("feature"), kind);
    m.insert(QStringLiteral("nameArg"), nameArg);
    m.insert(QStringLiteral("kind"), r.pause == heap::net::PauseKind::NoAccess ? QStringLiteral("noAccess") : QStringLiteral("errors"));
    m.insert(QStringLiteral("status"), r.lastStatus);
    m.insert(QStringLiteral("host"), r.host);
    m.insert(QStringLiteral("count"), r.failures);
    m.insert(QStringLiteral("since"),
             since.date() == today ? heap::text::formatTime(since.time(), twelveHourClock())
                                   : heap::text::formatDateTime(since, QStringLiteral("dayMonth"), m_language, twelveHourClock()));
    m.insert(QStringLiteral("sinceMs"), since.toMSecsSinceEpoch());
    m.insert(QStringLiteral("hidden"), r.hidden);
    out.append(m);
  }
  return out;
}

void AppController::disableFeature(const QString& featureId) {
  const auto [kind, arg] = splitFeature(featureId);
  // One key of one settings group, written the way Settings writes it.
  const auto setGroupKey = [this](const QString& group, const QString& key, bool value) {
    QJsonObject root = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object();
    QJsonObject g = root.value(group).toObject();
    g.insert(key, value);
    root.insert(group, g);
    setAppSettingsJson(QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)));
  };
  QString name = tr_(QStringLiteral("feature.") + kind);
  if(kind == QLatin1String("codeowners")) {
    setGroupKey(QStringLiteral("git"), QStringLiteral("codeOwners"), false);
  } else if(kind == QLatin1String("mrThreads")) {
    setGroupKey(QStringLiteral("git"), QStringLiteral("mrThreads"), false);
  } else if(kind == QLatin1String("prFacts")) {
    setGroupKey(QStringLiteral("git"), QStringLiteral("watchPrState"), false);
  } else if(kind == QLatin1String("trackerImages")) {
    setGroupKey(QStringLiteral("integrations"), QStringLiteral("trackerImages"), false);
  } else if(kind == QLatin1String("live")) {
    setGroupKey(QStringLiteral("integrations"), QStringLiteral("liveUpdates"), false);
    name = name.arg(providerDisplayName(arg));
  } else if(kind == QLatin1String("sync")) {
    setTrackerAutoSync(arg, false);
    name = name.arg(providerDisplayName(arg));
  } else if(kind == QLatin1String("ci")) {
    setTrackerCiFacts(arg, false);
    name = name.arg(providerDisplayName(arg));
  } else if(kind == QLatin1String("edit")) {
    setTrackerContentWriteEnabled(arg, false);
    name = name.arg(providerDisplayName(arg));
  } else if(kind == QLatin1String("calendar")) {
    setCalendarSubscriptionAuto(arg, false);
    for(const QVariant& v : calendarSubscriptionSettings()) {
      if(v.toMap().value(QStringLiteral("id")).toString() == arg) {
        name = name.arg(v.toMap().value(QStringLiteral("name")).toString());
      }
    }
  } else {
    return;
  }
  // Off is off: the pause has nothing left to guard, and on again starts clean.
  FeatureGate::instance().forget(featureId);
  qInfo().noquote() << QStringLiteral("feature %1 switched off by the user").arg(featureId);
  emit toast(tr_("pause.switchedOff").arg(name));
}

void AppController::retryFeature(const QString& featureId) {
  FeatureGate& gate = FeatureGate::instance();
  const auto [kind, arg] = splitFeature(featureId);
  if((kind == QLatin1String("sync") || kind == QLatin1String("ci") || kind == QLatin1String("live")) && !trackerInWorkspace(arg)) {
    noteSkippedProfiles({arg});
    return;
  }
  gate.retryOnce(featureId);
  if(kind == QLatin1String("sync") || kind == QLatin1String("ci")) {
    // The CI rides on the pull; a pull by hand lets one request through.
    syncProvider(arg);
  } else if(kind == QLatin1String("live")) {
    heap::integrations::live::ProbeState& s = m_liveProbe[arg];
    s.retryAt = QDateTime();
    s.lastProbe = QDateTime();
    s.inFlight = false;
    liveTickAt(QDateTime::currentDateTime());
  } else if(kind == QLatin1String("codeowners")) {
    refreshTrackerOwnersAll();
    if(m_gitWatcher) {
      m_gitWatcher->refreshPrs();
    }
  } else if(kind == QLatin1String("mrThreads")) {
    syncMrThreads();
  } else if(kind == QLatin1String("prFacts")) {
    if(m_gitWatcher) {
      m_gitWatcher->refreshPrs();
    }
  } else if(kind == QLatin1String("trackerImages")) {
    emit trackerImagesChanged();
  } else if(kind == QLatin1String("calendar")) {
    refreshCalendarSubscription(arg);
  }
}

void AppController::hidePausedFeature(const QString& featureId) {
  FeatureGate::instance().hide(featureId);
}

namespace {

bool clearWriteGrants(QJsonObject& cfg) {
  bool changed = false;
  for(auto it = cfg.begin(); it != cfg.end(); ++it) {
    if(it.key().startsWith(QStringLiteral("write")) && it.value().toVariant().toBool()) {
      it.value() = false;
      changed = true;
    }
  }
  return changed;
}

}  // namespace

void AppController::invalidateTrackerAccess(const QString& providerId) {
  ++m_accessEpoch[providerId];
  m_unavailableTrackerConnections.remove(providerId);
  m_refreshRetryArmed.remove(providerId);
  if(auto* flow = m_browserSignIns.take(providerId)) {
    flow->disconnect(this);
    flow->deleteLater();
    emit oauthDeviceCode(providerId, {}, {});
    emit integrationActionFinished(providerId, QStringLiteral("oauth"), false, tr_("ticketForm.changed"));
  }
}

// Both SettingsView and individual commands change the same settings blob.
// Check the address once at that boundary, before rebuilding any provider.
QString AppController::checkedIntegrationSettings(const QString& settings) {
  const auto previous = QJsonDocument::fromJson(m_appSettingsJson.toUtf8()).object().value(QStringLiteral("integrations")).toObject();
  auto root = QJsonDocument::fromJson(settings.toUtf8()).object();
  bool changed = heap::sync::discardUnsafeRemote(root);
  auto next = root.value(QStringLiteral("integrations")).toObject();
  if(previous == next) {
    return changed ? QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact)) : settings;
  }
  for(const auto& d : heap::integrations::providerCatalog()) {
    if(d.kind == heap::integrations::ProviderKind::Directory) {
      continue;
    }
    const auto old = previous.value(d.id).toObject();
    auto cfg = next.value(d.id).toObject();
    if(heap::integrations::connections::supported(d.id)) {
      const auto saved = QStringLiteral("savedConnections");
      const auto slot = QStringLiteral("connectionId");
      const bool different = old.value(slot) != cfg.value(slot) || old.value(saved) != cfg.value(saved);
      if(different && !cfg.isEmpty() && m_switchingConnections.value(d.id) == cfg) {
        m_switchingConnections.remove(d.id);
        // A selected slot already owns its keychain namespace. Ordinary
        // host changes below must still hold the previous host's token.
        invalidateTrackerAccess(d.id);
        m_liveProbe.remove(d.id);
        m_settlePulls.remove(d.id);
        m_pendingLookups.remove(d.id);
        m_statusTimesAsked.remove(d.id);
        m_offlineProviders.remove(d.id);
        m_retriedAfter401.remove(d.id);
        m_refreshFailures.remove(d.id);
        m_syncHealth.remove(d.id);
        const auto prefix = d.id + QChar('\n');
        m_trackerTransitions.removeIf([&](QHash<QString, QStringList>::iterator it) {
          return it.key().startsWith(prefix);
        });
        m_workflowTransitions.removeIf([&](QHash<QString, QStringList>::iterator it) {
          return it.key().startsWith(prefix);
        });
        continue;
      }
      if(different) {
        // A stale Settings page cannot select a slot or replace its
        // inactive connection list, even if it still has a write grant.
        if(old.isEmpty()) {
          next.remove(d.id);
        } else {
          next.insert(d.id, old);
        }
        changed = true;
        continue;
      }
    }
    if(old == cfg) {
      continue;
    }
    if(cfg.isEmpty()) {
      invalidateTrackerAccess(d.id);
      continue;
    }
    const auto differs = [&old, &cfg](const char* key) {
      return old.value(QLatin1String(key)).toString().trimmed() != cfg.value(QLatin1String(key)).toString().trimmed();
    };
    const bool connected = old.value(QStringLiteral("connected")).toBool();
    const bool switched = !old.value(QStringLiteral("profileId")).toString().isEmpty() && differs("profileId");
    const bool disconnecting = connected && !cfg.value(QStringLiteral("connected")).toBool();
    const bool connecting = old.contains(QStringLiteral("connected")) && !connected && cfg.value(QStringLiteral("connected")).toBool();
    const bool moved = (differs("host") || differs("baseUrl")) && (connected || !old.value(QStringLiteral("host")).toString().isEmpty() ||
                                                                   !old.value(QStringLiteral("baseUrl")).toString().isEmpty());
    bool scope = false;
    for(const char* key :
        {"repo", "projectId", "project", "org", "workspace", "jql", "email", "clientId", "cloudId", "siteUrl", "authMode", "accountId"}) {
      scope = scope || differs(key);
    }
    // Explicitly empty roles mean no review requests. An absent key
    // means the provider's default roles and is a different scope.
    for(const auto& key : {d.reviewEnabledKey, d.reviewRolesKey}) {
      if(!key.isEmpty() &&
         (old.contains(key) != cfg.contains(key) || old.value(key).toVariant().toString() != cfg.value(key).toVariant().toString())) {
        scope = true;
      }
    }
    const bool rebinding = moved || switched || disconnecting || connecting || (connected && scope);
    const bool enabled = cfg.value(QStringLiteral("enabled")).toBool(true);
    if(rebinding || old.value(QStringLiteral("enabled")).toBool(true) != enabled ||
       (!connected && (scope || differs("host") || differs("baseUrl")))) {
      invalidateTrackerAccess(d.id);
      m_offlineProviders.remove(d.id);
      m_retriedAfter401.remove(d.id);
      m_refreshFailures.remove(d.id);
      m_liveProbe.remove(d.id);
      m_settlePulls.remove(d.id);
      m_pendingLookups.remove(d.id);
      m_statusTimesAsked.remove(d.id);
    }
    if(!rebinding) {
      continue;
    }
    bool dirty = clearWriteGrants(cfg);
    if(switched && !disconnecting) {
      // The first pull binds a profile as bookkeeping. An explicit rebind
      // retires any pull which was already in flight for the previous one.
      cfg.insert(QStringLiteral("profileBinding"), QUuid::createUuid().toString(QUuid::WithoutBraces));
      dirty = true;
    }
    if(moved) {
      // Keep the keychain entry until the owner replaces or forgets it,
      // but never authenticate to a different server with that entry.
      QJsonArray held;
      auto secrets = d.secretKeys;
      secrets.append(QStringLiteral("refreshToken"));
      for(const auto& field : std::as_const(secrets)) {
        held.append(field);
      }
      cfg.insert(QStringLiteral("heldSecrets"), held);
      cfg.insert(QStringLiteral("connected"), false);
      cfg.insert(QStringLiteral("enabled"), true);
      cfg.remove(QStringLiteral("authMode"));
      cfg.remove(QStringLiteral("tokenExpiresAt"));
      cfg.remove(QStringLiteral("siteUrl"));
      cfg.remove(QStringLiteral("cloudId"));
      dirty = true;
    }
    if(dirty) {
      changed = true;
      next.insert(d.id, cfg);
      QTimer::singleShot(0, this, [this, id = d.id, moved]() {
        emit integrationSecretsChanged();
        emit toast(tr_(moved ? "trackerGrant.newServer" : "trackerGrant.reset").arg(providerDisplayName(id)), QStringLiteral("warning"));
      });
    }
  }
  if(!changed) {
    return settings;
  }
  root.insert(QStringLiteral("integrations"), next);
  return QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact));
}

void AppController::revokeTrackerWrites(const QString& providerId) {
  auto cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  auto json = QJsonObject::fromVariantMap(cfg);
  if(!clearWriteGrants(json)) {
    return;
  }
  QVariantMap fields;
  for(auto it = json.constBegin(); it != json.constEnd(); ++it) {
    if(it.key().startsWith(QStringLiteral("write")) && cfg.value(it.key()).toBool()) {
      fields.insert(it.key(), false);
    }
  }
  setIntegrationFields(providerId, fields);
  emit toast(tr_("trackerGrant.denied").arg(providerDisplayName(providerId)), QStringLiteral("warning"));
}

bool AppController::trackerInWorkspace(const QString& providerId) const {
  const auto cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  const QString bound = cfg.value(QStringLiteral("profileId")).toString();
  return bound.isEmpty() || bound == activeProfileId();
}

bool AppController::trackerLiveHere(const QString& providerId) const {
  return trackerInWorkspace(providerId) && trackerEnabled(providerId) && trackerAutoSync(providerId) && liveUpdatesEnabled() &&
         !FeatureGate::instance().isPaused(heap::net::features::sync(providerId));
}

// Pin the first pull *before* asking the server. A profile switch during
// token renewal or a delayed response must never redirect it.
bool AppController::bindTrackerHere(const QString& providerId) {
  const auto cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  const auto profile = activeProfileId();
  if(!cfg.value(QStringLiteral("connected")).toBool() || !trackerEnabled(providerId) || profile.isEmpty()) {
    return false;
  }
  const auto bound = cfg.value(QStringLiteral("profileId")).toString();
  if(!bound.isEmpty()) {
    return bound == profile;
  }
  setIntegrationField(providerId, QStringLiteral("profileId"), profile);
  return profile == activeProfileId() && trackerInWorkspace(providerId);
}

QString AppController::trackerProfileName(const QString& id) const {
  if(id.isEmpty()) {
    return tr_("trackerProfile.first");
  }
  const QString name = profileById(id).value(QStringLiteral("name")).toString();
  return name.isEmpty() ? tr_("trackerProfile.missing") : name;
}

void AppController::noteSkippedProfiles(const QStringList& providers) {
  if(providers.isEmpty()) {
    return;
  }
  const auto integrations = settingsMap().value(QStringLiteral("integrations")).toMap();
  QStringList skipped;
  for(const auto& id : providers) {
    const auto bound = integrations.value(id).toMap().value(QStringLiteral("profileId")).toString();
    skipped << providerDisplayName(id) + QStringLiteral(" · ") + trackerProfileName(bound);
  }
  const QString message = tr_("trackerProfile.skipped").arg(skipped.join(QStringLiteral(", ")));
  logEvent(QStringLiteral("sync"), message, {}, QStringLiteral("settings:integrations"));
  emit trackerProfileNotice(providers.first(), message);
}

QVariantMap AppController::trackerProfileChange(const QString& providerId, const QString& destination) const {
  const auto* descriptor = heap::integrations::findDescriptor(providerId);
  const auto cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  const auto bound = cfg.value(QStringLiteral("profileId")).toString();
  if(!descriptor || descriptor->archiveOnly || !cfg.value(QStringLiteral("connected")).toBool() || destination == bound ||
     destination.isEmpty() || profileIndexOf(destination) < 0) {
    return {};
  }
  QString site;
  for(const auto* field : {"siteUrl", "host", "baseUrl"}) {
    const auto address = cfg.value(QLatin1String(field)).toString().trimmed();
    if(!address.isEmpty()) {
      site = QUrl::fromUserInput(address).toString(QUrl::RemoveUserInfo | QUrl::RemoveQuery | QUrl::RemoveFragment);
      break;
    }
  }
  QString project;
  for(const auto* field : {"repo", "project", "projectId", "org", "workspace"}) {
    project = cfg.value(QLatin1String(field)).toString().trimmed();
    if(!project.isEmpty()) {
      break;
    }
  }
  const auto from = trackerProfileName(bound);
  const auto to = trackerProfileName(destination);
  const QJsonArray proof{providerId,
                         activeProfileId(),
                         bound,
                         destination,
                         from,
                         to,
                         site,
                         project,
                         scopeFingerprintFor(providerId),
                         QString::number(m_accessEpoch.value(providerId)),
                         cfg.value(QStringLiteral("profileBinding")).toString()};
  return {{QStringLiteral("key"), QString::fromUtf8(QJsonDocument(proof).toJson(QJsonDocument::Compact))},
          {QStringLiteral("destination"), destination},
          {QStringLiteral("from"), from},
          {QStringLiteral("to"), to},
          {QStringLiteral("site"), site},
          {QStringLiteral("project"), project}};
}

bool AppController::changeTrackerProfile(const QString& providerId, const QString& destination, const QString& key) {
  const auto change = trackerProfileChange(providerId, destination);
  if(key.isEmpty() || change.value(QStringLiteral("key")).toString() != key) {
    emit toast(tr_("ticketForm.changed"), QStringLiteral("warning"));
    return false;
  }
  if(m_syncInFlight.contains(providerId) || m_refreshing.contains(providerId)) {
    emit toast(tr_("trackerProfile.busy"), QStringLiteral("warning"));
    return false;
  }
  const auto cfg = settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap();
  QVariantMap fields{{QStringLiteral("profileId"), destination}};
  // Explicit selection also covers an unbound connection or a directory.
  for(auto it = cfg.cbegin(); it != cfg.cend(); ++it) {
    if(it.key().startsWith(QStringLiteral("write")) && it.value().toBool()) {
      fields.insert(it.key(), false);
    }
  }
  setIntegrationFields(providerId, fields);
  m_syncHealth.remove(providerId);
  emit integrationHealthChanged();
  emit toast(tr_("trackerProfile.changed").arg(providerDisplayName(providerId), change.value(QStringLiteral("to")).toString()),
             QStringLiteral("success"));
  return true;
}

bool AppController::trackerAutoSync(const QString& providerId) const {
  return settingsMap()
      .value(QStringLiteral("integrations"))
      .toMap()
      .value(providerId)
      .toMap()
      .value(QStringLiteral("autoSync"), true)
      .toBool();
}

void AppController::setTrackerAutoSync(const QString& providerId, bool on) {
  if(trackerAutoSync(providerId) == on) {
    return;
  }
  setIntegrationField(providerId, QStringLiteral("autoSync"), on);
}

void AppController::setTrackerCiFacts(const QString& providerId, bool on) {
  const bool now =
      settingsMap().value(QStringLiteral("integrations")).toMap().value(providerId).toMap().value(QStringLiteral("ciFacts"), true).toBool();
  if(now != on) {
    setIntegrationField(providerId, QStringLiteral("ciFacts"), on);
  }
}

bool AppController::trackerEnabled(const QString& providerId) const {
  // On unless the user switched it off: an install without the key is on.
  return settingsMap()
      .value(QStringLiteral("integrations"))
      .toMap()
      .value(providerId)
      .toMap()
      .value(QStringLiteral("enabled"), true)
      .toBool();
}

QStringList AppController::disabledTrackers() const {
  QStringList out;
  const QVariantMap integrations = settingsMap().value(QStringLiteral("integrations")).toMap();
  for(auto it = integrations.constBegin(); it != integrations.constEnd(); ++it) {
    const QVariantMap cfg = it.value().toMap();
    if(cfg.value(QStringLiteral("connected")).toBool() && !cfg.value(QStringLiteral("enabled"), true).toBool()) {
      out.append(it.key());
    }
  }
  out.sort();
  return out;
}

void AppController::setTrackerEnabled(const QString& providerId, bool enabled) {
  if(providerId.isEmpty() || trackerEnabled(providerId) == enabled) {
    return;
  }
  // Only the switch: the connection, the token in the keychain and every
  // other setting stay, so on again is the tracker as it was. The write
  // rebuilds the providers (applyIntegrationSettings), which leaves a
  // switched-off one out — nothing of it asks anything from then on.
  setIntegrationField(providerId, QStringLiteral("enabled"), enabled);
  const QString name = providerDisplayName(providerId);
  if(!enabled) {
    // Nothing waits on it any more: the problems strip forgets it, the
    // "offline" line too.
    for(const QString& feature : {heap::net::features::sync(providerId),
                                  heap::net::features::live(providerId),
                                  heap::net::features::ci(providerId),
                                  heap::net::features::edit(providerId)}) {
      FeatureGate::instance().forget(feature);
    }
    m_offlineProviders.remove(providerId);
    emit integrationHealthChanged();
    emit toast(tr_("int.disabledNow").arg(name));
    return;
  }
  emit toast(tr_("int.enabledNow").arg(name), QStringLiteral("success"));
  // The user's click: one pull now brings the cards up to date.
  QTimer::singleShot(0, this, [this, providerId, profile = activeProfileId()]() {
    if(trackerEnabled(providerId) && activeProfileId() == profile) {
      syncProvider(providerId);
    }
  });
}
