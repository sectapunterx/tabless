#include "integrations/IntegrationI18n.h"
#include "integrations/ProviderMessage.h"

#include <QHash>
#include <QRegularExpression>

namespace heap::integrations {

namespace {

struct Entry {
  const char* en;
  const char* ru;
};

const QHash<QString, Entry>& table() {
  static const QHash<QString, Entry> t = {
      {QStringLiteral("sync.headline"), {"%1: %2", "%1: %2"}},
      {QStringLiteral("sync.outOfScope"),
       {"%1 outside the current filter. Archive these cards in Settings → Trackers.",
        "%1 вне текущего фильтра. Карточки можно убрать в архив в разделе Настройки → Трекеры."}},
      {QStringLiteral("sync.queued"),
       {"%1 · Move saved in Tabless. Confirm the status change when the tracker is available.",
        "%1 · Карточка перемещена в Tabless. Когда трекер станет доступен, подтвердите смену статуса."}},
      {QStringLiteral("sync.queuedDisconnected"),
       {"%1 · Reconnect %2 to confirm the status change.", "%1 · Подключите %2 заново и подтвердите смену статуса."}},
      {QStringLiteral("int.offline"), {"Can’t reach %1. You’re still signed in.", "%1 недоступен. Данные для входа сохранены."}},
      {QStringLiteral("int.backOnline"), {"%1 is reachable again", "%1 снова доступен"}},
      {QStringLiteral("int.transitionRefused"),
       {"%1 · %2 has no transition to “%3”. Available columns — %4.", "%1 · В %2 нет перехода в «%3». Доступные колонки — %4."}},
      {QStringLiteral("int.transitionNone"),
       {"%1 · %2 has no transition to “%3”. Check the status mapping.",
        "%1 · В %2 нет перехода в «%3». Проверьте соответствие статусов и колонок."}},
      {QStringLiteral("int.outOfScopeArchived"),
       {"Cards outside the filter archived in Tabless · %1", "Карточки вне фильтра перенесены в архив Tabless · %1"}},
      // APP-243: writing to a tracker is opt-in, per tracker.
      {QStringLiteral("int.writeOffNotice"),
       {"To change statuses in %1, allow status changes in Settings → Trackers. Confirm each move before sending.",
        "Для смены статуса в %1 включите это разрешение в разделе Настройки → Трекеры. Подтверждайте каждую отправку."}},
      // APP-204: a card outside the filter is read-only for the tracker.
      // APP-242: a merge / pull request card stays in the column of its stage.
      {QStringLiteral("int.reviewFixed"),
       {"%1 · The column follows the review stage in %2. Enable dragging in Settings → Trackers → %2.",
        "%1 · Колонка зависит от этапа ревью в %2. Включите перетаскивание в разделе Настройки → Трекеры → %2."}},
      {QStringLiteral("int.readOnlyOutOfScope"),
       {"%1 is outside your %2 filter. The status was not sent.", "%1 вне фильтра %2. Статус не отправлен."}},
      {QStringLiteral("int.readOnlyGone"),
       {"%1 is unavailable in %2. The status was not sent.", "%1 недоступен в %2. Статус не отправлен."}},
      {QStringLiteral("int.heldOutOfScope"), {"Outside your filter. Status not sent.", "Задача вне фильтра. Статус не отправлен."}},
      {QStringLiteral("int.checkConflict"),
       {"%1 · %2 shows “%3”. Your board shows “%4”. Nothing was sent. Open the card to choose a status.",
        "%1 · В %2 статус «%3», на доске — «%4». Ничего не отправлено. Откройте карточку и выберите статус."}},
      // Owner item 16: editing a ticket's content from Tabless.
      {QStringLiteral("int.edit.off"),
       {"Enable field edits in Settings → Trackers → %1.", "Разрешите правки полей в разделе Настройки → Трекеры → %1."}},
      {QStringLiteral("int.edit.disabled"),
       {"%1 is off. Turn it on before sending changes.", "%1 отключён. Включите подключение перед отправкой изменений."}},
      // Owner item 7: a tracker switched off and on again.
      {QStringLiteral("int.disabledNow"),
       {"%1 is off. Sync and writes are paused. Your cards and sign-in stay in Tabless.",
        "%1 отключён. Синхронизация и отправка изменений остановлены. Карточки и данные входа сохранены."}},
      {QStringLiteral("int.enabledNow"), {"%1 switched on again", "%1 снова включён"}},
      {QStringLiteral("int.disabledSync"), {"Turn on %1 to sync.", "Включите %1 для синхронизации."}},
      {QStringLiteral("int.edit.unsupported"),
       {"Tabless can’t send this type of edit to %1.", "Tabless не поддерживает такую правку в %1."}},
      {QStringLiteral("int.edit.readOnly"), {"%1 is outside your %2 filter. Read-only.", "%1 вне фильтра %2. Доступно только чтение."}},
      {QStringLiteral("int.edit.busy"), {"%1 · Wait for the previous edit to finish.", "%1 · Дождитесь завершения предыдущей правки."}},
      {QStringLiteral("int.edit.rate"),
       {"Too many requests to %1. Try again in a minute.", "Слишком много запросов к %1. Повторите через минуту."}},
      {QStringLiteral("int.edit.paused"),
       {"Requests to %1 are paused. Check the connection and permissions.", "Запросы к %1 приостановлены. Проверьте подключение и права."}},
      {QStringLiteral("int.edit.conflict"),
       {"%1 changed in %2. Nothing was overwritten. Compare the two versions.",
        "%1 изменился в %2. Ничего не перезаписано. Сравните обе версии."}},
      {QStringLiteral("int.edit.failed"), {"%1 · Couldn’t confirm the change in %2. %3", "%1 · Не удалось подтвердить изменение в %2. %3"}},
      {QStringLiteral("int.edit.refused.roundTrip"),
       {"%1 · Formatting would change in %2. Simplify the formatting and try again.",
        "%1 · При отправке в %2 форматирование изменится. Упростите разметку и повторите."}},
      {QStringLiteral("int.edit.refused.lossy"),
       {"%1 · Saving in %2 could remove a mention, attachment or formatting. Keep the original elements and retry.",
        "%1 · При сохранении в %2 можно потерять упоминание, вложение или форматирование. Сохраните исходные элементы и повторите."}},
      {QStringLiteral("int.edit.refused.image"),
       {"%1 · Use a web link for the image or upload the attachment to %2 first.",
        "%1 · Укажите веб-ссылку на изображение или сначала добавьте вложение в %2."}},
      {QStringLiteral("int.edit.refused.title"),
       {"%1 · Enter a title to save the issue in %2.", "%1 · Для сохранения в %2 укажите название задачи."}},
      {QStringLiteral("int.edit.refused.date"),
       {"%1 · Enter a valid date for %2 in YYYY-MM-DD format.", "%1 · Укажите существующую дату для %2 в формате ГГГГ-ММ-ДД."}},
      {QStringLiteral("int.edit.refused.other"),
       {"%1 · Couldn’t send these changes to %2. Check the field values.",
        "%1 · Не удалось отправить изменения в %2. Проверьте значения полей."}},
      {QStringLiteral("task.conflictTookTracker"), {"%1 · Using the tracker’s version", "%1 · Выбрана версия трекера"}},
      {QStringLiteral("task.conflictKeptMine"), {"%1 · Kept your version", "%1 · Сохранена ваша версия"}},
      {QStringLiteral("update.couldNotCheck"), {"Couldn’t check for updates. %1", "Не удалось проверить обновления. %1"}},
      {QStringLiteral("update.rateLimited"),
       {"GitHub has limited requests. Try again later.", "GitHub ограничил число запросов. Повторите позже."}},
      {QStringLiteral("update.offline"), {"Check your internet connection.", "Проверьте подключение к интернету."}},
  };
  return t;
}

// Input sentences are part of existing provider contracts. Treat them as
// keys, not display text. A response body or Qt error may quote the user's
// private host, signed URL, entered values or an entire token.
const QHash<QString, Entry>& reasons() {
  static const QHash<QString, Entry> entries = {
      {QStringLiteral("The code has expired."),
       {"The sign-in code expired. Start sign-in again.", "Срок действия кода истёк. Начните вход заново."}},
      {QStringLiteral("Bad credentials"), {"Check your credentials and sign in again.", "Проверьте данные для входа и войдите заново."}},
      {QStringLiteral("Basic auth with password is not allowed"),
       {"Use an access token instead of a password.", "Для входа нужен токен доступа."}},
      {QStringLiteral("unexpected list response"),
       {"The tracker returned an invalid issue list. Sync again.", "Трекер вернул некорректный список задач. Повторите синхронизацию."}},
      {QStringLiteral("Invalid issue list"),
       {"The tracker returned an invalid issue list. Sync again.", "Трекер вернул некорректный список задач. Повторите синхронизацию."}},
      {QStringLiteral("invalid response"),
       {"Couldn’t read the server’s response. Check the connection.", "Не удалось прочитать ответ сервера. Проверьте подключение."}},
      {QStringLiteral("lookup batch limit reached"),
       {"Some issues still need checking. Sync again to continue.", "Часть задач ещё не проверена. Повторите синхронизацию."}},
      {QStringLiteral("board lists unavailable"),
       {"Couldn’t load the Trello lists. Check access to the board.", "Не удалось загрузить списки Trello. Проверьте доступ к доске."}},
      {QStringLiteral("incomplete review search"),
       {"Some reviews may be missing. Refresh to check again.", "Часть ревью могла не загрузиться. Обновите список."}},
      {QStringLiteral("review page limit reached"),
       {"Only some reviews were loaded. Narrow the import filter.", "Загружена только часть ревью. Сузьте фильтр импорта."}},
      {QStringLiteral("the tracker cannot be checked before a write"),
       {"Couldn’t check the issue before sending. Refresh the issue.", "Не удалось проверить задачу перед отправкой. Обновите задачу."}},
      {QStringLiteral("the tracker's answer did not describe the issue"),
       {"Couldn’t verify the issue. Check the project and issue key.", "Не удалось проверить задачу. Сверьте проект и ключ."}},
      {QStringLiteral("the tracker did not confirm the requested status"),
       {"The tracker didn’t confirm the new status. Refresh the issue before retrying.",
        "Трекер не подтвердил смену статуса. Обновите задачу перед повтором."}},
      {QStringLiteral("could not tell who is signed in"),
       {"Couldn’t verify your account. Sign in again.", "Не удалось проверить учётную запись. Войдите заново."}},
      {QStringLiteral("token refresh failed"),
       {"Couldn’t refresh the token. Check your connection and sign-in.",
        "Не удалось обновить токен. Проверьте подключение и данные входа."}},
      {QStringLiteral("the browser session is no longer valid; sign in again"),
       {"Your browser session expired. Sign in again.", "Сеанс в браузере завершён. Войдите заново."}},
      {QStringLiteral("use an API token from id.atlassian.com, with the email of that same Atlassian account"),
       {"For Jira Cloud, use an API token and email from the same Atlassian account.",
        "Для Jira Cloud укажите токен API и почту одной учётной записи Atlassian."}},
      {QStringLiteral("use an API token from id.atlassian.com, with the email of that same Atlassian account; if this is Jira Server or "
                      "Data Center, clear the email field and use a Personal Access Token"),
       {"Jira Cloud uses an API token and email from the same account. For Server or Data Center, leave the email blank and use a personal "
        "access token.",
        "Для Jira Cloud укажите токен API и почту одной учётной записи. Для Server или Data Center оставьте почту пустой и укажите личный "
        "токен доступа."}},
      {QStringLiteral(
           "use a Personal Access Token from Jira → your avatar → Profile → Personal Access Tokens, and leave the email field empty"),
       {"Use a personal access token from your Jira profile and leave the email blank.",
        "Укажите личный токен доступа из профиля Jira и оставьте поле почты пустым."}},
      {QStringLiteral("Jira browser sign-in is incomplete — sign in again"),
       {"Sign in to Jira through your browser again.", "Повторите вход в Jira через браузер."}},
      {QStringLiteral("Jira URL/email/token not configured"),
       {"Check the Jira server and token. Jira Cloud also needs an email address.",
        "Проверьте адрес Jira и токен. Для Jira Cloud нужна также почта."}},
      {QStringLiteral("Trello key/token not configured"), {"Enter your Trello API key and token.", "Укажите ключ API и токен Trello."}},
      {QStringLiteral("Mattermost server URL or token is missing"),
       {"Enter the Mattermost server address and token.", "Укажите адрес сервера и токен Mattermost."}},
      {QStringLiteral("Mattermost server URL must be https"),
       {"Use an HTTPS address for the Mattermost server.", "Укажите HTTPS-адрес сервера Mattermost."}},
      {QStringLiteral("Mattermost is not configured"),
       {"Connect Mattermost in Settings → Trackers.", "Подключите Mattermost в разделе Настройки → Трекеры."}},
      {QStringLiteral("the server accepted the sign-in but returned no session token"),
       {"The server returned no session token. Try signing in again.", "Сервер не вернул токен сеанса. Повторите вход."}},
      {QStringLiteral("timed out waiting for browser sign-in"),
       {"Browser sign-in timed out. Start sign-in again.", "Время для входа в браузере истекло. Начните вход заново."}},
      {QStringLiteral("timed out waiting for device authorization"),
       {"Device confirmation timed out. Start sign-in again.", "Время для подтверждения устройства истекло. Начните вход заново."}},
      {QStringLiteral("browser sign-in for this provider needs Qt 6.9 or newer — use an access token"),
       {"Browser sign-in is unavailable in this build. Use an access token.",
        "В этой сборке вход через браузер недоступен. Используйте токен доступа."}},
      {QStringLiteral("authorization was denied, expired, or failed"),
       {"Couldn’t confirm access. Start sign-in again.", "Доступ не подтверждён. Начните вход заново."}},
      {QStringLiteral("you declined the authorization request"),
       {"Access was declined. Start sign-in again to connect.", "Доступ отклонён. Чтобы подключиться, начните вход заново."}},
      {QStringLiteral("no access token in the response"),
       {"The server returned no access token. Sign in again.", "Сервер не вернул токен доступа. Войдите заново."}},
      {QStringLiteral("nothing to refresh with"), {"Sign in again to renew access.", "Войдите заново, чтобы продлить доступ."}},
      {QStringLiteral("nothing to exchange"),
       {"Couldn’t complete sign-in. Start again in Tabless.", "Не удалось завершить вход. Начните заново в Tabless."}},
      {QStringLiteral("the issue's repo is unknown — sync it again first"),
       {"The repository is unknown. Sync the issue first.", "Репозиторий задачи неизвестен. Сначала синхронизируйте задачу."}},
      {QStringLiteral("cut off before the tracker answered — check the ticket, then try again"),
       {"No reply from the tracker. Check the issue before retrying.", "Ответ трекера не получен. Проверьте задачу перед повтором."}},
      {QStringLiteral("not configured"),
       {"Check the connection in Settings → Trackers.", "Проверьте подключение в разделе Настройки → Трекеры."}},
      {QStringLiteral("not connected"),
       {"Connect the service in Settings → Trackers.", "Подключите сервис в разделе Настройки → Трекеры."}},
      {QStringLiteral("unsupported"), {"This service doesn’t support that action.", "Сервис не поддерживает это действие."}},
      {QStringLiteral("paused"),
       {"Requests are paused. Check the connection and permissions.", "Запросы приостановлены. Проверьте подключение и права."}},
      {QStringLiteral("empty file"),
       {"The tracker returned an empty file. Check the attachment.", "Трекер вернул пустой файл. Проверьте вложение."}},
      {QStringLiteral("missing"), {"The attachment is unavailable. Refresh the issue.", "Вложение недоступно. Обновите задачу."}},
      {QStringLiteral("Jira answered something that is not an issue"),
       {"Jira returned no issue details. Refresh the issue.", "Jira не вернула данные о задаче. Обновите задачу."}},
      {QStringLiteral("transition requires confirmation"),
       {"Confirm the Jira transition in the task card.", "Подтвердите переход Jira в карточке задачи."}},
      {QStringLiteral("merge requests are read-only"),
       {"Review statuses can’t be changed from the board.", "Статус ревью нельзя изменить с доски."}},
      {QStringLiteral("ticketForm.changed"),
       {"Check the project, issue fields and permissions.", "Проверьте проект, поля задачи и права доступа."}},
      {QStringLiteral("bad request — check the query or filter"),
       {"Check the request and the issue filter.", "Проверьте параметры запроса и фильтр задач."}},
      {QStringLiteral("the network proxy rejected the request"),
       {"Check sign-in details in your proxy settings.", "Проверьте данные для входа в настройках прокси."}},
      {QStringLiteral("unauthorized — check the token"),
       {"The token was rejected. Check your token and sign-in.", "Токен отклонён. Проверьте токен и данные для входа."}},
      {QStringLiteral("the token was rejected — sign in again or paste a new one"),
       {"Sign in again or enter a new access token.", "Войдите заново или укажите новый токен доступа."}},
      {QStringLiteral("the repo or project does not exist, or this token has no access to it"),
       {"Check the project or repository and the token’s access.", "Проверьте проект или репозиторий и права токена."}},
      {QStringLiteral("not found — check the URL, project or repo"),
       {"Check the server address, project and repository.", "Проверьте адрес сервера, проект и репозиторий."}},
      {QStringLiteral("the token lacks access to this, or a required scope"),
       {"Check permissions for this access token.", "Проверьте права токена доступа."}},
      {QStringLiteral("forbidden — the token is missing a required scope"),
       {"Check permissions for this access token.", "Проверьте права токена доступа."}},
      {QStringLiteral("rate limited — try again in a few minutes"),
       {"Too many requests. Try again later.", "Слишком много запросов. Повторите позже."}},
      {QStringLiteral("invalid_client"),
       {"Check the OAuth application ID and its sign-in settings.", "Проверьте ID приложения OAuth и его настройки входа."}},
      {QStringLiteral("invalid_grant"),
       {"Authorization expired or was rejected. Sign in again.", "Разрешение истекло или отклонено. Войдите заново."}},
      {QStringLiteral("invalid_scope"), {"Check which permissions the OAuth application has.", "Проверьте права приложения OAuth."}},
      {QStringLiteral("redirect_uri_mismatch"),
       {"Check the redirect URL in the OAuth app settings.", "Проверьте адрес перенаправления в настройках приложения OAuth."}},
      {QStringLiteral("access_denied"),
       {"Access was denied. Check account permissions.", "Доступ отклонён. Проверьте права учётной записи."}},
      {QStringLiteral("no statuses"),
       {"No statuses returned. Check the project and sync again.",
        "Трекер не вернул статусы. Проверьте проект и повторите синхронизацию."}},
      {QStringLiteral("pull-only"), {"This integration only reads data.", "Для этого подключения доступно только чтение."}},
      {QStringLiteral("no pipeline"),
       {"No CI run yet. Check for a newer commit.", "Запуска CI пока нет. Проверьте, появился ли новый коммит."}},
      {QStringLiteral("Unsafe or excessive log redirect"),
       {"Couldn’t open the log after a redirect. Check the job page.",
        "Не удалось открыть лог после перенаправления. Проверьте страницу задания."}},
  };
  return entries;
}

QString display(const Entry& entry, bool ru) {
  return QString::fromUtf8(ru ? entry.ru : entry.en);
}

QString knownReason(const QString& clause, bool ru) {
  const auto it = reasons().constFind(clause);
  return it == reasons().constEnd() ? QString{} : display(it.value(), ru);
}

// Prefer an exact, locally authored explanation. The Jira login flow appends
// its Cloud/Server instructions after a remote message. ReplyError can append
// a hint after a bare HTTP reason. Never return the preceding untrusted text.
QString serverReason(int status, const QString& reason, bool ru) {
  const auto detail = reason.mid(8).trimmed();
  const auto body = detail.startsWith(QStringLiteral("— ")) ? detail.mid(2) : detail;
  if(const auto exact = knownReason(body, ru); !exact.isEmpty()) {
    return exact;
  }
  if(status == 401) {
    const auto at = body.lastIndexOf(QStringLiteral(" · "));
    if(at >= 0) {
      const auto hint = body.mid(at + 3);
      if(hint.startsWith(QLatin1String("use a"))) {
        if(const auto explanation = knownReason(hint, ru); !explanation.isEmpty()) {
          return explanation;
        }
      }
    }
  }
  if(status == 401 || status == 403 || status == 404) {
    const auto at = body.lastIndexOf(QStringLiteral(": "));
    if(at >= 0) {
      const auto hint = body.mid(at + 2);
      if(hint.startsWith(QLatin1String("the token ")) || hint.startsWith(QLatin1String("the repo "))) {
        if(const auto explanation = knownReason(hint, ru); !explanation.isEmpty()) {
          return explanation;
        }
      }
    }
  }
  if(status == 400 || status == 422) {
    if(body.contains(QLatin1String("JQL"), Qt::CaseInsensitive)) {
      return display({"Check the JQL filter in Settings → Trackers → Jira.", "Проверьте фильтр JQL в разделе Настройки → Трекеры → Jira."},
                     ru);
    }
    return display({"Check the project, filter and required fields.", "Проверьте проект, фильтр и обязательные поля."}, ru);
  }
  if(status == 407) {
    return knownReason(QStringLiteral("the network proxy rejected the request"), ru);
  }
  if(status == 408) {
    return display({"Request timed out. Refresh the data before retrying.", "Время ожидания истекло. Обновите данные перед повтором."}, ru);
  }
  if(status == 409 || status == 412) {
    return display(
        {"The data may have changed. Refresh and check the values.", "Данные могли измениться. Обновите их и проверьте значения."}, ru);
  }
  if(status == 413) {
    return display({"The request is too large. Send less data at a time.", "Запрос слишком большой. Уменьшите объём данных."}, ru);
  }
  const auto kind = classifyFailure(status, reason);
  if(kind != FailureKind::Other && kind != FailureKind::None) {
    return failureText(kind, ru);
  }
  return display({"Check the server address and account permissions.", "Проверьте адрес сервера и права учётной записи."}, ru);
}

QString requestReason(const QString& reason, bool ru) {
  if(const auto status = providerStatus(reason); status > 0) {
    return QStringLiteral("HTTP %1 · %2").arg(status).arg(serverReason(status, reason, ru));
  }
  if(const auto known = knownReason(reason, ru); !known.isEmpty()) {
    return known;
  }
  if(reason.endsWith(QLatin1String(" is not fully configured"))) {
    return knownReason(QStringLiteral("not configured"), ru);
  }
  static const QRegularExpression pageLimit(QStringLiteral(R"(\Astopped at the ([0-9]{1,6})-page limit\z)"));
  if(const auto m = pageLimit.match(reason); m.hasMatch()) {
    return display({"Page limit reached (%1). Narrow the filter.", "Достигнут лимит страниц (%1). Сузьте фильтр."}, ru).arg(m.captured(1));
  }
  static const QRegularExpression portBusy(QStringLiteral(R"(\Aredirect port ([0-9]{1,5}) is busy — close the other app and retry\z)"));
  if(const auto m = portBusy.match(reason); m.hasMatch()) {
    return display({"Browser sign-in needs port %1. Close the other app using it and try again.",
                    "Порт %1 для входа через браузер занят. Закройте приложение, которое его использует, и повторите вход."},
                   ru)
        .arg(m.captured(1));
  }
  if(reason.contains(QLatin1String("SSL"), Qt::CaseInsensitive) || reason.contains(QLatin1String("TLS"), Qt::CaseInsensitive) ||
     reason.contains(QLatin1String("certificate"), Qt::CaseInsensitive)) {
    return display({"Secure connection failed. Check the certificates in Settings → Network.",
                    "Не удалось установить защищённое соединение. Проверьте сертификаты в разделе Настройки → Сеть."},
                   ru);
  }
  if(reason.contains(QLatin1String("proxy"), Qt::CaseInsensitive)) {
    return display({"Check your proxy in Settings → Network.", "Проверьте настройки прокси в разделе Настройки → Сеть."}, ru);
  }
  if(reason.contains(QLatin1String("host not found"), Qt::CaseInsensitive) ||
     reason.contains(QLatin1String("connection refused"), Qt::CaseInsensitive) ||
     reason.contains(QLatin1String("timed out"), Qt::CaseInsensitive) || reason.contains(QLatin1String("network"), Qt::CaseInsensitive)) {
    return failureText(FailureKind::Network, ru);
  }
  return display({"Couldn’t verify the response. Check the connection and refresh before retrying.",
                  "Не удалось проверить ответ. Проверьте подключение и обновите данные перед повтором."},
                 ru);
}

}  // namespace

QString integrationText(const QString& key, bool ru) {
  const auto it = table().constFind(key);
  return it == table().constEnd() ? QString{} : display(it.value(), ru);
}

QString translateProviderReason(const QString& reason, bool ru) {
  if(reason.isEmpty()) {
    return {};
  }
  // Discard the service prefix. Callers already show the selected connection.
  // Never recurse on an arbitrary response returned by a provider.
  const auto text = reason.left(4096).trimmed();
  static const QRegularExpression pagesOnly(QStringLiteral(R"(\A[a-zA-Z]{2,20}: only ([0-9]{1,6}) page\(s\) — (.*)\z)"),
                                            QRegularExpression::DotMatchesEverythingOption);
  if(const auto m = pagesOnly.match(text); m.hasMatch()) {
    return display({"Partial list. Pages loaded · %1. %2", "Список неполный. Получено страниц — %1. %2"}, ru)
        .arg(m.captured(1), requestReason(m.captured(2), ru));
  }
  static const QRegularExpression reviewsOnly(QStringLiteral(R"(\A[a-zA-Z]{2,20}: merge requests — (.*)\z)"),
                                              QRegularExpression::DotMatchesEverythingOption);
  if(const auto m = reviewsOnly.match(text); m.hasMatch()) {
    return display({"Reviews incomplete. %1", "Не все ревью загрузились. %1"}, ru).arg(requestReason(m.captured(1), ru));
  }
  static const QRegularExpression noTransition(QStringLiteral(
      R"(\Athis issue has no transition to a status mapped to '(backlog|todo|progress|review|blocked|done)' — map one in Settings → Integrations\z)"));
  if(const auto m = noTransition.match(text); m.hasMatch()) {
    return display({"No transition to “%1”. Check status mappings in Settings → Trackers.",
                    "Нет перехода в «%1». Проверьте соответствие статусов и колонок в разделе Настройки → Трекеры."},
                   ru)
        .arg(m.captured(1));
  }
  return requestReason(text, ru);
}

}  // namespace heap::integrations
