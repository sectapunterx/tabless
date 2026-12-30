#pragma once

#include "integrations/SyncHealth.h"

#include <QString>
#include <QStringView>

namespace heap::integrations {

// Describe what actually happened. A failed GET before a POST and a lost
// acknowledgement after it call for very different recovery actions.
enum class RequestStage { Read, BeforeSend, Write, Verify };

// ReplyError may contain a private host, response text or a user's own
// input. Consume the status for classification, never echo the detail.
inline int providerStatus(const QString& reason) {
  if(!reason.startsWith(QLatin1String("HTTP ")) || reason.size() < 8 || (reason.size() > 8 && !reason.at(8).isSpace())) {
    return 0;
  }
  const int status = QStringView(reason).mid(5, 3).toInt();
  return status >= 100 && status < 600 ? status : 0;
}

inline QString providerHintKey(int status, const QString& reason) {
  if(reason == QLatin1String("not connected") || reason == QLatin1String("not configured")) {
    return QStringLiteral("provider.failure.connection");
  }
  if(reason == QLatin1String("unsupported")) {
    return QStringLiteral("provider.failure.unsupported");
  }
  if(reason == QLatin1String("paused")) {
    return QStringLiteral("provider.failure.paused");
  }
  if(reason == QLatin1String("ci.invalid")) {
    return QStringLiteral("provider.failure.incomplete");
  }
  if(reason == QLatin1String("token refresh failed")) {
    return QStringLiteral("provider.failure.signIn");
  }
  switch(classifyFailure(status, reason)) {
    case FailureKind::Auth:
      return QStringLiteral("provider.failure.signIn");
    case FailureKind::Forbidden:
      return QStringLiteral("provider.failure.access");
    case FailureKind::NotFound:
      return QStringLiteral("provider.failure.notFound");
    case FailureKind::RateLimited:
      return QStringLiteral("provider.failure.limit");
    case FailureKind::Server:
      return QStringLiteral("provider.failure.server");
    case FailureKind::Network:
      return QStringLiteral("provider.failure.network");
    case FailureKind::Other:
    case FailureKind::None:
      break;
  }
  if(status == 407) {
    return QStringLiteral("provider.failure.proxy");
  }
  if(status == 409 || status == 412) {
    return QStringLiteral("provider.failure.conflict");
  }
  if(status == 413) {
    return QStringLiteral("provider.failure.size");
  }
  return QStringLiteral("provider.failure.request");
}

template<class Catalog>
QString providerMessage(const Catalog& app, const QString& reason, RequestStage stage = RequestStage::Read, QLatin1String family = {}) {
  if(reason.isEmpty()) {
    return {};
  }
  if(reason == QLatin1String("ci.unconfirmed")) {
    return app.tr_(QStringLiteral("ci.unconfirmed"));
  }
  // Internal domain messages already describe the outcome and next step.
  // A missing translation falls through. It never becomes a visible key.
  if(!family.isEmpty() && reason.startsWith(family)) {
    const auto text = app.tr_(reason);
    if(text != reason && !text.isEmpty()) {
      return text;
    }
  }
  const auto status = providerStatus(reason);
  if(reason == QLatin1String("paused") && stage == RequestStage::Write) {
    stage = RequestStage::BeforeSend;
  }
  if(stage == RequestStage::Write && (status < 400 || status == 408 || status >= 500)) {
    return app.tr_(QStringLiteral("ci.unconfirmed"));
  }
  const auto hint = app.tr_(providerHintKey(status, reason));
  switch(stage) {
    case RequestStage::BeforeSend:
      return app.tr_(QStringLiteral("provider.failure.notSent")).arg(hint);
    case RequestStage::Write:
      return app.tr_(QStringLiteral("provider.failure.rejected")).arg(hint);
    case RequestStage::Verify:
      return app.tr_(QStringLiteral("provider.failure.unverified")).arg(hint);
    case RequestStage::Read:
      return hint;
  }
  return hint;
}

}  // namespace heap::integrations
