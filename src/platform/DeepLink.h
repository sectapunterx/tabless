#pragma once

#include <QString>

#include <cstdint>
#include <optional>

// External deep links (PLAN 11a):
//   tabless://task/APP-112
//   tabless://note/<id>
//   tabless://capture?text=...
//   tabless://companion
//   tabless://today
//
// Also accepts the legacy `heap://` scheme for the same targets (never
// `heap://notify`, which stays with NotificationCenter). Pure parsing and
// hostile-input validation — never executes anything or touches the network.
namespace heap::platform {

struct DeepLink {
  enum class Kind : std::uint8_t { Task, Note, Capture, Companion, Today };
  Kind kind = Kind::Today;
  QString target;  // task id / note id / capture text (validated & length-capped)
};

// Maximum accepted target/text length to refuse hostile oversized URIs.
inline constexpr int kMaxDeepLinkTargetLen = 2000;
inline constexpr int kMaxDeepLinkIdLen = 160;

// Parses a `tabless://...` (or legacy `heap://...`, excluding `heap://notify`)
// URI. Returns nullopt for any other scheme, unknown host/route, control
// characters, path traversal or oversized input.
std::optional<DeepLink> parseDeepLink(const QString& rawUri);

// Builds canonical `tabless://` URIs for sharing / copying.
QString taskDeepLink(const QString& taskId);
QString noteDeepLink(const QString& noteId);
QString captureDeepLink(const QString& text);

// Best-effort per-user OS registration for the `tabless://` URL scheme
// (HKCU\Software\Classes\tabless on Windows; no-op in test mode). Never fails
// fatally; returns true when registration succeeded or is managed by packaging.
bool registerDeepLinkScheme(const QString& exePath);

}  // namespace heap::platform
