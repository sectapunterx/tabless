#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

#include <cstdint>
#include <functional>
#include <optional>

// External deep links (PLAN 11a):
//   tabless://task/APP-112
//   tabless://note/<id>?profile=work&line=29
//   tabless://doc/<id>?profile=work&line=29
//   tabless://capture?text=...
//   tabless://companion
//   tabless://today
//
// Also accepts the legacy `heap://` scheme for the same targets (never
// `heap://notify`, which stays with NotificationCenter). Pure parsing and
// hostile-input validation — never executes anything or touches the network.
namespace heap::platform {

struct DeepLink {
  enum class Kind : std::uint8_t { Task, Note, DocPage, Capture, Companion, Today };
  Kind kind = Kind::Today;
  QString target;  // task id / note id / capture text (validated & length-capped)
  QString profile;
  int line = -1;      // Zero-based in the application, one-based in a URL.
  QString section{};  // A task line is relative to description or localNotes.
};

// Maximum accepted target/text length to refuse hostile oversized URIs.
inline constexpr int kMaxDeepLinkTargetLen = 2000;
inline constexpr int kMaxDeepLinkIdLen = 160;

// Parses a `tabless://...` (or legacy `heap://...`, excluding `heap://notify`)
// URI. Returns nullopt for any other scheme, unknown host/route, control
// characters, path traversal or oversized input.
std::optional<DeepLink> parseDeepLink(const QString& rawUri);

// macOS delivers URLs as FileOpen events, including while the first QML
// window is still being built. Other desktops usually pass one on argv.
class DesktopLinks final : public QObject {
 public:
  using Handler = std::function<void(const QString&)>;
  explicit DesktopLinks(QObject* eventTarget = nullptr);
  void setLaunchUri(const QString& uri);
  QString firstPending() const;
  void start(Handler handler, bool firstForwarded = false);

 protected:
  bool eventFilter(QObject* watched, QEvent* event) override;

 private:
  QString m_launch;
  QStringList m_pending;
  Handler m_handler;
};

// Builds canonical `tabless://` URIs for sharing / copying.
QString taskDeepLink(const QString& taskId, const QString& profile = {}, const QString& section = {}, int line = -1);
QString docPageDeepLink(const QString& pageId, const QString& profile, int line = -1);
QString noteDeepLink(const QString& noteId, const QString& profile = {}, int line = -1);
QString captureDeepLink(const QString& text);

// Best-effort per-user OS registration for the `tabless://` URL scheme
// (HKCU\Software\Classes\tabless on Windows; no-op in test mode). Never fails
// fatally; returns true when registration succeeded or is managed by packaging.
bool registerDeepLinkScheme(const QString& exePath);

}  // namespace heap::platform
