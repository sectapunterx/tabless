#pragma once

#include <QDateTime>
#include <QString>
#include <QVector>

namespace heap::devtools {

struct DevUtilResult {
  QString kind;      // "timestamp" | "jwt" | "base64" | "radix" | "diff" | "bytes" | "url" | "uuid" | "math"
  QString title;     // Short label shown on the left (e.g. "Local time", "JWT exp")
  QString value;     // Value copied to clipboard on Enter
  QString subtitle;  // Extra context (e.g. UTC time, relative delta, unit note)

  bool operator==(const DevUtilResult&) const = default;
};

// Pure, offline developer utilities evaluated instantaneously from a command
// line query or global utility popup. Returns empty when the input is ordinary
// prose/search text.
QVector<DevUtilResult> evaluate(const QString& rawInput, const QDateTime& now = QDateTime::currentDateTime());

}  // namespace heap::devtools
