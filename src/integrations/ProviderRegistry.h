#pragma once

#include "integrations/IntegrationProvider.h"
#include "integrations/ProviderDescriptor.h"

#include <QVariantMap>
#include <QVector>

#include <memory>

class QObject;

namespace heap::integrations {

// The complete catalogue of tracker integrations — the single source of truth
// for both the C++ build loop (AppController::applyIntegrationSettings) and the
// QML Settings cards (AppController::integrationCatalog). Generic providers are
// driven by RestIssueProvider; entries with `bespoke = true` (Jira, Trello) are
// built via makeBespokeProvider.
const QVector<ProviderDescriptor>& providerCatalog();

// Look up one descriptor by id (or instanceId like "jira@work"); returns nullptr if unknown.
const ProviderDescriptor* findDescriptor(const QString& id);

// Extract base provider type from a legacy id ("jira") or multi-instance id ("jira@work").
QString providerTypeOf(const QString& instanceId);

// Whether heap can change an issue's status in this tracker at all (APP-243).
// Only these trackers get a "change the status in …" switch, and the switch is
// off until the user turns it on: being able to write is not permission to.
bool writesStatus(const ProviderDescriptor& d);
bool writesStatus(const QString& id);

// Construct and configure a bespoke provider (Jira, Trello) from a merged config
// map (non-secret settings + keychain secrets). Returns nullptr for an unknown
// id or when required fields are missing.
std::unique_ptr<IntegrationProvider> makeBespokeProvider(const QString& id, const QVariantMap& cfg, QObject* parent);

}  // namespace heap::integrations
