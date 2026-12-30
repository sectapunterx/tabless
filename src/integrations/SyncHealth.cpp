#include "integrations/SyncHealth.h"

namespace heap::integrations {

namespace {

QString pick(bool ru, const char* en, const char* rus) {
  return QString::fromUtf8(ru ? rus : en);
}

}  // namespace

FailureKind classifyFailure(int httpStatus, const QString& error) {
  if(httpStatus == 401) {
    return FailureKind::Auth;
  }
  if(httpStatus == 429 || (httpStatus == 403 && error.contains(QStringLiteral("rate limit"), Qt::CaseInsensitive))) {
    return FailureKind::RateLimited;
  }
  if(httpStatus == 403) {
    return FailureKind::Forbidden;
  }
  if(httpStatus == 404) {
    return FailureKind::NotFound;
  }
  if(httpStatus >= 500 && httpStatus <= 599) {
    return FailureKind::Server;
  }
  if(httpStatus <= 0) {
    return error.isEmpty() ? FailureKind::None : FailureKind::Network;
  }
  return FailureKind::Other;
}

QString failureText(FailureKind kind, bool ru) {
  switch(kind) {
    case FailureKind::Auth:
      return pick(ru, "Sign-in failed. Check your credentials", "Не удалось войти. Проверьте данные для входа");
    case FailureKind::Forbidden:
      return pick(ru, "Access denied. Check your account permissions", "Нет доступа. Проверьте права учётной записи");
    case FailureKind::NotFound:
      return pick(ru, "Data unavailable. Check the project and access permissions", "Данные недоступны. Проверьте проект и права доступа");
    case FailureKind::RateLimited:
      return pick(ru, "Too many requests. Try again later", "Слишком много запросов. Повторите позже");
    case FailureKind::Server:
      return pick(ru, "Tracker server error. Try again later", "Ошибка сервера трекера. Повторите позже");
    case FailureKind::Network:
      return pick(ru, "Can’t reach the tracker. Check your connection or VPN", "Нет связи с трекером. Проверьте сеть или VPN");
    case FailureKind::Other:
      return pick(ru, "The last sync failed", "Последняя синхронизация не удалась");
    case FailureKind::None:
      break;
  }
  return {};
}

QString relativeAge(const QDateTime& then, const QDateTime& now, bool ru) {
  if(!then.isValid()) {
    return {};
  }
  const qint64 secs = qMax<qint64>(0, then.secsTo(now));
  if(secs < 60) {
    return pick(ru, "just now", "только что");
  }
  const qint64 mins = secs / 60;
  if(mins < 60) {
    return ru ? QStringLiteral("%1 мин назад").arg(mins) : QStringLiteral("%1 min ago").arg(mins);
  }
  const qint64 hours = mins / 60;
  if(hours < 24) {
    return ru ? QStringLiteral("%1 ч назад").arg(hours) : QStringLiteral("%1 h ago").arg(hours);
  }
  const qint64 days = hours / 24;
  return ru ? QStringLiteral("%1 дн назад").arg(days) : QStringLiteral("%1 d ago").arg(days);
}

QString expiryText(const QDateTime& expires, const QDateTime& now, bool ru) {
  if(!expires.isValid()) {
    return {};
  }
  const qint64 secs = now.secsTo(expires);
  if(secs <= 0) {
    return pick(ru, "the token has expired", "срок токена истёк");
  }
  const qint64 mins = secs / 60;
  if(mins < 60) {
    return ru ? QStringLiteral("токен истекает через %1 мин").arg(qMax<qint64>(1, mins))
              : QStringLiteral("token expires in %1 min").arg(qMax<qint64>(1, mins));
  }
  const qint64 hours = mins / 60;
  if(hours < 48) {
    return ru ? QStringLiteral("токен истекает через %1 ч").arg(hours) : QStringLiteral("token expires in %1 h").arg(hours);
  }
  return ru ? QStringLiteral("токен истекает через %1 дн").arg(hours / 24) : QStringLiteral("token expires in %1 d").arg(hours / 24);
}

void ProviderHealth::recordOk(const QDateTime& at, int items) {
  lastOk = at;
  lastItems = items;
}

void ProviderHealth::recordFailure(const QDateTime& at, int httpStatus, const QString& error) {
  lastFailureAt = at;
  lastFailure = classifyFailure(httpStatus, error);
  if(lastFailure == FailureKind::None) {
    lastFailure = FailureKind::Other;
  }
  lastError = error;
}

bool ProviderHealth::failing() const {
  return lastFailure != FailureKind::None && lastFailureAt.isValid() && (!lastOk.isValid() || lastFailureAt > lastOk);
}

}  // namespace heap::integrations
