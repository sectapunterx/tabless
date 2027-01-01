#pragma once

#include <QString>
#include <QVariantList>
#include <QVariantMap>

// Local recovery diagnostics (HEAP-156). Each JSON line contains a known
// event code, UTC time, numeric release version and permitted measurements.
// File names and explanations for the user belong in the local storage banner.
namespace heap::recovery {

// Unknown kinds are ignored on both write and read.
inline constexpr auto kQuarantined = "quarantined";      // state.json was damaged and moved aside
inline constexpr auto kRecovered = "recovered";          // a backup was promoted to live state
inline constexpr auto kUnrecovered = "unrecovered";      // damaged, and no usable backup existed
inline constexpr auto kWriteFailed = "write-failed";     // a save could not be committed
inline constexpr auto kMigrated = "migrated";            // the schema ladder upgraded the file
inline constexpr auto kPreMigration = "premigration";    // a pre-migration copy was retained
inline constexpr auto kSchemaTooNew = "schema-too-new";  // written by a newer build; saving disabled
inline constexpr auto kUnreadable = "unreadable";        // state.json could not be opened; read-only session
inline constexpr auto kQuarantineFailed = "quarantine-failed";  // damaged, and could not be set aside

QString recoveryLogPath();

// Only pass the fields relevant to the event: copied (boolean), bytes, or
// schema numbers (schema, from/to, onDisk/supported). No free-form strings.
// Logging is best-effort and must never block recovery of the actual data.
void append(const QString& kind, const QVariantMap& details = {});

// Technical fields only, oldest first. Legacy files are never rewritten.
QVariantList entries();

// Atomically exports sanitized records. No valid records or any I/O failure
// leaves the destination untouched and returns false.
bool exportTo(const QString& destPath);

// Sanitized whole lines from the last `maxBytes` for the bug-report body.
QString tail(int maxBytes = 2000);

}  // namespace heap::recovery
