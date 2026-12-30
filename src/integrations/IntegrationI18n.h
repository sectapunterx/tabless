#pragma once

#include <QString>

// Localized integration messages and safe display of service failures.

namespace heap::integrations {

// Toast text for `key` in the UI language, or a null QString when the key is
// not one of the integration strings.
QString integrationText(const QString& key, bool ru);

// Preserve known explanations, HTTP status and pagination limits in both
// languages. Never display arbitrary provider text or network addresses.
QString translateProviderReason(const QString& reason, bool ru);

}  // namespace heap::integrations
