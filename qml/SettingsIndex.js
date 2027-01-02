// The settings item index (APP-207, APP-210): every setting a search can
// find, with the section it lives in. The command palette uses the same
// destinations. No values from editable fields enter this catalogue.
//
// An entry names a setting by the I18n key of its title, so the text is
// looked up in the current language and in English at search time (people
// search in English in a Russian UI). A key with a "<key>.hint" sibling also
// matches on that hint.
//
// The rows are the source of truth: tests/test_settings_index.cpp reads
// qml/SettingsView.qml and fails when a SettingsRow's or SettingsGroup's
// title key is missing here, sits under another section, or when an entry
// here no longer belongs to any row. Add the row, then the line here.
//
// Kinds: "group" — a SettingsGroup heading; "row" — a SettingsRow (or a row
// derived from it); "card" — a self-drawn card found by its title text.
// Integration cards and their fields come from AppController's catalogue
// at build() time, so a new provider is searchable with no change here.
.pragma library
.import "KeyRules.js" as KeyRules

// Section catalogue, in nav order. SettingsView builds its nav from this.
var SECTIONS = [
    // In the order of the sheets (X-Set-*, DG-091), one page each since
    // dogfood 2026-10-21 (one long page from APP-270 till then):
    // how it looks, the columns, the calendar, notifications, the safety net,
    // the keys, the trackers, git, the data, the language, help, about.
    // Основное first (mockup 5A, dogfood 2026-10-20): the most-changed
    // settings on one screen; each is also in its own section below.
    { id: "general",       icon: "qrc:/brand/icons/heap-11-tweaks.svg" },
    { id: "appearance",    icon: "qrc:/brand/icons/heap-14-appearance.svg" },
    { id: "tasks",         icon: "qrc:/brand/icons/heap-01-board.svg" },
    { id: "calendar",      icon: "qrc:/brand/icons/heap-17-calendar.svg" },
    { id: "notifications", icon: "qrc:/brand/icons/heap-16-notifications.svg" },
    { id: "safety",        icon: "qrc:/brand/icons/heap-11-tweaks.svg" },
    { id: "shortcuts",     icon: "qrc:/brand/icons/heap-10-hotkeys.svg" },
    { id: "integrations",  icon: "qrc:/brand/icons/heap-19-integrations.svg" },
    { id: "git",           icon: "qrc:/brand/icons/heap-07-code-review.svg" },
    { id: "network",       icon: "qrc:/brand/icons/heap-19-integrations.svg" },
    { id: "data",          icon: "qrc:/brand/icons/heap-20-data.svg" },
    { id: "language",      icon: "qrc:/brand/icons/heap-15-language.svg" },
    { id: "help",          icon: "qrc:/brand/icons/heap-21-help.svg" },
    { id: "about",         icon: "qrc:/brand/icons/heap-22-about.svg" }
];

// [section, kind, title key], in page order.
var ITEMS = [
    ["general", "group", "settings.general.workday"],
    ["general", "row", "settings.cal.workHours"],
    ["general", "row", "settings.cal.lunch"],
    ["general", "row", "settings.tasks.archiveDone"],
    ["general", "group", "settings.general.system"],
    ["general", "row", "settings.system.closeToTray"],
    ["general", "row", "settings.system.startAtLogin"],
    ["general", "row", "settings.system.startMinimized"],
    ["general", "row", "settings.language.label"],
    ["general", "row", "settings.language.dateFormat"],
    ["general", "row", "settings.cal.weekStart"],
    ["appearance", "group", "settings.appearance.group.look"],
    ["appearance", "row", "settings.appearance.theme"],
    ["appearance", "row", "settings.appearance.accent"],
    ["appearance", "row", "settings.appearance.density"],
    ["appearance", "row", "settings.appearance.reducedMotion"],
    ["appearance", "group", "settings.appearance.group.style"],
    ["appearance", "row", "settings.appearance.style"],
    ["appearance", "row", "style.flag.urgency"],
    ["appearance", "row", "style.flag.counters"],
    ["appearance", "row", "style.flag.keyHints"],
    ["appearance", "row", "style.flag.chipFill"],
    ["appearance", "row", "style.flag.factsLine"],
    ["appearance", "row", "style.flag.todayExtras"],
    ["appearance", "row", "style.flag.icons"],
    ["appearance", "row", "settings.appearance.scale"],
    ["appearance", "row", "settings.appearance.font"],
    ["appearance", "row", "settings.appearance.contrast"],
    ["appearance", "row", "settings.appearance.cursorColor"],
    ["appearance", "group", "settings.notes.group"],
    ["appearance", "row", "settings.notes.textWidth"],
    ["appearance", "row", "settings.notes.textEdge"],
    ["appearance", "row", "settings.notes.codeWidth"],
    ["appearance", "row", "settings.notes.codeEdge"],
    ["appearance", "group", "settings.appearance.group.themes"],
    ["tasks", "group", "settings.tasks.group.columns"],
    ["tasks", "group", "settings.tasks.group.defaults"],
    ["tasks", "row", "settings.tasks.idPrefix"],
    ["tasks", "row", "settings.tasks.defaultColumn"],
    ["tasks", "row", "settings.tasks.archiveDone"],
    ["tasks", "row", "settings.tasks.renameExisting"],
    ["tasks", "row", "settings.tasks.defaultPriority"],
    ["tasks", "row", "settings.tasks.blockedHi"],
    ["tasks", "row", "settings.tasks.branchOnReview"],
    ["calendar", "group", "settings.cal.group.week"],
    ["calendar", "group", "settings.cal.group.today"],
    ["calendar", "group", "settings.cal.group.subs"],
    ["calendar", "row", "settings.cal.ics"],
    ["calendar", "row", "settings.cal.myAddresses"],
    ["calendar", "row", "settings.cal.hideDeclined"],
    ["calendar", "row", "settings.cal.workDays"],
    ["calendar", "row", "settings.cal.workHours"],
    ["calendar", "row", "settings.cal.lunch"],
    ["calendar", "row", "settings.cal.lunchStart"],
    ["calendar", "row", "settings.cal.lunchEnd"],
    ["calendar", "row", "settings.cal.weekStart"],
    ["calendar", "row", "settings.cal.todayScope"],
    ["calendar", "row", "settings.cal.deadlineHorizon"],
    ["calendar", "row", "settings.cal.showWeekends"],
    ["calendar", "row", "settings.cal.snap"],
    ["calendar", "row", "settings.cal.autoFocus"],
    ["calendar", "row", "settings.cal.focusDuration"],
    ["calendar", "row", "settings.cal.standupTime"],
    ["notifications", "group", "settings.notif.group.what"],
    ["notifications", "group", "settings.notif.group.how"],
    ["notifications", "row", "settings.notif.meetings"],
    ["notifications", "row", "settings.notif.deadlines"],
    ["notifications", "row", "settings.notif.taskBlock"],
    ["notifications", "row", "settings.notif.ciFailed"],
    ["notifications", "row", "settings.notif.ciPassed"],
    ["notifications", "row", "settings.sound.enabled"],
    ["notifications", "row", "settings.notif.quietHours"],
    ["notifications", "row", "settings.notif.desktopNotif"],
    ["notifications", "row", "settings.notif.test"],
    ["notifications", "row", "settings.notif.leadHours"],
    ["notifications", "row", "settings.notif.taskBlockLead"],
    ["notifications", "row", "settings.notif.snoozeShort"],
    ["notifications", "row", "settings.notif.snoozeLong"],
    ["notifications", "row", "settings.notif.standupReminder"],
    ["notifications", "row", "settings.notif.blockedDigest"],
    ["notifications", "row", "settings.notif.weeklyRecap"],
    ["notifications", "row", "settings.sound.volume"],
    ["notifications", "row", "settings.notif.soundOnPing"],
    ["notifications", "row", "settings.sound.meeting"],
    ["notifications", "row", "settings.sound.meetingMinutes"],
    ["safety", "group", "settings.safety.group.history"],
    ["safety", "group", "settings.safety.group.immersion"],
    ["safety", "row", "settings.safety.snapshots"],
    ["safety", "row", "settings.safety.keep"],
    ["safety", "row", "settings.safety.beforeImport"],
    ["safety", "row", "settings.safety.immersion"],
    ["safety", "row", "settings.safety.immersionPassMeetings"],
    ["safety", "row", "settings.safety.endOfDay"],
    ["safety", "row", "settings.safety.endOfDayTime"],
    ["safety", "row", "settings.safety.staleDays"],
    ["safety", "row", "settings.safety.waiting"],
    ["safety", "row", "settings.safety.waitingDays"],
    ["safety", "row", "settings.safety.seen"],
    ["safety", "row", "settings.safety.standup"],
    ["safety", "group", "settings.dev.group"],
    ["safety", "row", "settings.dev.retro"],
    ["safety", "row", "settings.dev.utils"],
    ["safety", "row", "settings.dev.errorMemory"],
    ["safety", "row", "settings.dev.debugLog"],
    ["safety", "row", "settings.dev.wipCycleTime"],
    ["safety", "row", "settings.dev.softWipDefault"],
    ["safety", "row", "settings.dev.breadcrumb"],
    ["safety", "row", "settings.dev.deepWork"],
    ["safety", "row", "settings.dev.branchTodos"],
    ["shortcuts", "group", "settings.keys.group.scheme"],
    ["shortcuts", "group", "settings.shortcuts.group.all"],
    ["shortcuts", "row", "settings.keys.scheme"],
    ["shortcuts", "row", "settings.shortcuts.mouseHints"],
    ["shortcuts", "row", "settings.keys.resetAll"],
    ["integrations", "group", "settings.trk.group.sync"],
    ["integrations", "group", "settings.trk.group.access"],
    ["integrations", "group", "settings.trk.group.cards"],
    ["integrations", "group", "settings.trk.group.reviews"],
    ["integrations", "row", "settings.trk.filter"],
    ["integrations", "row", "settings.trk.profile"],
    ["integrations", "row", "settings.trk.often"],
    ["integrations", "row", "settings.trk.live"],
    ["integrations", "row", "trackerAccount.label"],
    ["integrations", "row", "settings.trk.autoSync"],
    ["integrations", "row", "settings.trk.ci"],
    ["integrations", "row", "settings.trk.images"],
    // The row names its tracker ("%1"); search shows it with a generic word.
    ["integrations", "row", "settings.integrations.writeStatus", "settings.integrations.writeStatus.any"],
    ["integrations", "row", "settings.trk.writeContent"],
    ["integrations", "row", "settings.trk.writeComments"],
    ["integrations", "row", "settings.trk.writeCreate"],
    ["integrations", "row", "settings.trk.writeCi"],
    ["integrations", "row", "settings.trk.writeReviews"],
    ["integrations", "row", "settings.trk.writeReadState"],
    ["integrations", "row", "settings.trk.writeWorklog"],
    ["integrations", "row", "settings.trk.writeRequestReview"],
    ["integrations", "row", "settings.trk.wiki"],
    ["integrations", "row", "settings.trk.outside"],
    ["integrations", "row", "settings.int.review.pull"],
    ["integrations", "row", "settings.int.review.prRoles"],
    ["integrations", "row", "settings.int.review.roles"],
    ["integrations", "row", "settings.int.review.movable"],
    ["integrations", "row", "settings.int.review.fold"],
    ["git", "group", "settings.git.group.repos"],
    ["git", "group", "settings.git.group.cards"],
    ["git", "row", "settings.git.repos"],
    ["git", "row", "settings.git.link"],
    ["git", "row", "settings.git.prState"],
    ["git", "row", "settings.git.line"],
    ["git", "row", "settings.git.autoMove"],
    ["git", "row", "settings.git.autoFocus"],
    ["git", "row", "settings.git.showMove"],
    ["git", "row", "settings.git.codeOwners"],
    ["git", "row", "settings.git.mrThreads"],
    ["git", "row", "settings.git.branchTemplate"],
    ["data", "group", "settings.data.group.backups"],
    ["data", "group", "settings.data.group.transfer"],
    ["data", "group", "settings.sync.group"],
    ["data", "row", "settings.data.backups"],
    ["data", "row", "settings.data.export"],
    ["data", "row", "settings.data.autoBackup"],
    ["data", "row", "settings.data.interval"],
    ["data", "row", "settings.data.importJson"],
    ["data", "row", "settings.sync.remote"],
    ["data", "row", "settings.sync.status"],
    ["data", "row", "settings.sync.files"],
    ["data", "row", "settings.sync.auto"],
    ["data", "row", "att.cleanup.title"],
    ["data", "row", "settings.data.reset"],
    ["data", "row", "settings.data.wipe"],
    ["network", "group", "settings.net.group.proxy"],
    ["network", "row", "settings.net.proxyMode"],
    ["network", "row", "settings.net.proxyType"],
    ["network", "row", "settings.net.proxyHost"],
    ["network", "row", "settings.net.proxyPort"],
    ["network", "row", "settings.net.proxyUser"],
    ["network", "row", "settings.net.proxyPassword"],
    ["network", "row", "settings.net.noProxy"],
    ["network", "group", "settings.net.group.tls"],
    ["network", "row", "settings.net.caFile"],
    ["network", "row", "settings.net.clientCert"],
    ["network", "row", "settings.net.clientCertPassword"],
    ["network", "group", "settings.net.group.trust"],
    ["language", "group", "settings.language.group"],
    ["language", "row", "settings.language.label"],
    ["language", "row", "settings.language.dateFormat"],
    ["language", "row", "settings.language.parsing"],
    ["help", "row", "settings.help.keys"],
    ["help", "row", "settings.help.start"],
    ["help", "row", "settings.help.hintsMode"],
    ["help", "row", "settings.help.hints"],
    ["help", "row", "settings.help.hintsList"],
    ["help", "row", "settings.help.report"],
    ["about", "group", "settings.about.group.updates"],
    ["about", "row", "settings.about.updates"],
    ["about", "row", "settings.about.feature"],
    ["about", "row", "settings.about.whatsNew"],
    ["about", "row", "settings.about.logs"],
    ["about", "row", "settings.about.licenses"],
    ["about", "row", "settings.about.version"],
    ["about", "row", "settings.about.channel"],
    ["about", "row", "settings.about.storage"],
    ["about", "row", "settings.about.engine"],
];

// The registry also feeds background sync. Keep the display order local to
// settings so that its priorities never change the order of network requests.
var PRIMARY_PROVIDERS = ["jira", "gitlab", "github", "linear", "gitea", "forgejo", "sentry", "mattermost"];
function otherProvider(id) {
    return PRIMARY_PROVIDERS.indexOf(id) === -1;
}

function visibleProviders(all, showArchived) {
    const shown = all.filter(p => !p.archiveOnly || showArchived);
    const rank = id => otherProvider(id) ? PRIMARY_PROVIDERS.length : PRIMARY_PROVIDERS.indexOf(id);
    return shown.sort((a, b) => rank(a.id) - rank(b.id));
}

// Words people search by that the interface no longer says (never shown):
// the glossary retired "бэкап" for "резервная копия" (A5-26), but a user
// still types it, and the guide used to say it.
var SYNONYMS = {
    "settings.data.backups": ["бэкап", "бекап", "резервная копия", "резервные копии", "резервное копирование", "восстановить", "восстановление", "машина времени", "backup", "backups", "back up", "restore", "time machine"],
    "settings.sync.status": ["синхронизировать", "синхронизировать сейчас", "состояние синхронизации", "sync now", "sync status"],
    "settings.sync.group": ["синхронизировать данные", "синхронизация данных", "синхронизация через git", "git sync", "sync data"],
    "settings.about.updates": ["обновить приложение", "обновить tabless", "обновление приложения", "проверить обновления", "update app", "check for updates"],
    "settings.about.logs": ["диагностика", "запись", "логи", "журнал", "производительность", "тормозит", "зависает",
                            "diagnostics", "recording", "logs", "performance", "slow", "freeze", "trace"],
    "settings.notif.quietHours": ["не беспокоить", "тишина", "do not disturb", "dnd"],
    "settings.notif.desktopNotif": ["уведомление", "напоминание", "напоминания", "reminder", "reminders", "пуш", "push"],
    "settings.cal.ics": ["CalDAV", "Outlook", "ics", "iCalendar", "подписки", "подключить календарь", "Google Calendar", "Google Календарь", "подписка на календарь", "calendar subscription"],
    "settings.cal.autoFocus": ["автоплан", "автопланирование", "планирование", "расписание", "блок времени", "блок фокуса", "фокус-блок автоматически", "автоматически планировать", "auto focus block", "auto schedule", "auto scheduling", "time block", "time blocking", "auto plan"],
    "settings.cal.focusDuration": ["длина блока", "длительность блока", "длительность фокус-блока", "focus duration", "focus block duration", "block duration"],
    "settings.language.parsing": ["разбор дат", "даты в вводе", "русский и английский", "ru + en", "date parsing", "dates in typing", "russian and english"],
    "settings.safety.immersion": ["погружение", "настройки погружения", "настроить погружение", "режим погружения", "включить погружение", "фокус", "режим фокуса", "сосредоточиться", "не отвлекаться", "одна задача", "focus", "focus mode", "focus settings", "immersion", "immersion settings", "distraction free", "помидор", "помодоро", "pomodoro", "таймер фокуса", "focus timer"],
    "settings.safety.immersionPassMeetings": ["пропускать встречи", "встречи в погружении", "не пропустить встречу", "напоминания в погружении", "focus reminders", "meetings in focus", "immersion meetings"],
    "focus.immersion": ["клавиша погружения", "горячая клавиша погружения", "сочетание для погружения", "клавиши фокуса", "focus shortcut", "focus hotkey", "immersion shortcut"],
    "settings.trk.live": ["обновлять задачи", "обновление задач", "события", "живые обновления", "polling", "activity", "live updates", "refresh tasks"],
    "settings.trk.often": ["полная синхронизация по таймеру", "интервал синхронизации", "периодичность синхронизации", "sync interval"],
    "settings.trk.autoSync": ["синхронизировать автоматически", "автосинхронизация", "автообновление", "automatic sync"],
    "settings.trk.images": ["картинки из трекера", "tracker images"],
    "settings.trk.ci": ["ci", "ci у mr", "ci у pr", "пайплайн", "pipeline"],
    "settings.integrations.writeStatus": ["изменение статуса", "смена статуса", "change status", "write status"],
    "settings.trk.group.access": ["права", "доступ", "разрешения", "права записи", "только чтение", "permissions", "write access", "read only"],
    "settings.int.review.roles": ["мои mr", "роли mr", "автор mr", "мои merge requests", "gitlab mr", "gitlab review", "my merge requests", "mr roles", "mr author"],
    "settings.int.review.prRoles": ["мои pr", "роли pr", "автор pr", "мои pull requests", "github pr", "github review", "my pull requests", "pr roles", "pr author"],
    "settings.data.autoBackup": ["бэкап", "backup"],
    "settings.appearance.reducedMotion": ["анимация", "анимации", "плавность", "animation", "animations", "motion", "transition"],
    "settings.appearance.theme": ["тема", "тёмная", "светлая", "тёмная тема", "светлая тема", "сменить тему", "тема как в системе",
                                  "theme", "dark", "light", "dark theme", "light theme", "change theme", "system theme", "palette"],
    "settings.appearance.group.themes": ["цвета", "свои темы", "импорт темы", "экспорт темы", "вставить JSON", "colors", "custom themes", "import theme", "export theme", "theme JSON"],
    "settings.appearance.font": ["шрифт", "шрифты", "font", "mono", "семейство шрифта", "font family"],
    "settings.appearance.scale": ["масштаб", "размер", "zoom", "dpi", "масштаб интерфейса", "увеличить текст", "размер текста", "text size", "interface scale"],
    "settings.system.closeToTray": ["трей", "свернуть", "tray", "background"],
    "settings.system.startAtLogin": ["автозапуск", "старт", "при старте", "при запуске", "запуск", "autostart", "start on login", "startup", "boot"],
    "settings.dev.retro": ["ретро", "ретроспектива", "год", "brag", "статистика", "retro", "year", "heatmap"],
    "settings.dev.utils": ["утилиты", "jwt", "base64", "unix", "uuid", "hex", "калькулятор", "devtools"],
    "settings.dev.errorMemory": ["ошибки", "стектрейс", "память", "грабли", "postmortem", "error", "stacktrace"],
    "settings.dev.debugLog": ["лог", "отладка", "гипотезы", "терминал", "debug", "log", "hyp"],
    "settings.dev.wipCycleTime": ["wip", "лимит", "cycle", "время"],
    "settings.dev.breadcrumb": ["контекст", "крошки", "пауза", "breadcrumb"],
    "settings.dev.deepWork": ["deep work", "фокус", "бюджет", "слоты"],
    "settings.dev.branchTodos": ["todo", "fixme", "diff", "ветка", "git"],
    "settings.keys.scheme": ["хоткеи", "хоткей", "сочетания клавиш", "сочетание клавиш", "shortcuts", "shortcut", "горячие клавиши", "горячая клавиша", "шорткаты", "шорткат", "vim", "classic", "keymap", "hotkeys", "hotkey"],
    "palette.open": ["командная строка", "палитра команд", "command line", "command palette"],
    "quick-capture": ["быстрый ввод", "быстрое создание задачи", "быстрый захват", "quick capture", "quick task", "quick add"],
    "quick-capture-notes": ["быстрая заметка", "quick note", "quick capture note"],
    "settings.net.proxyMode": ["прокси", "proxy", "http", "socks", "vpn"]
};

// Settings that exist on just one provider must never open the last
// visited tracker by accident. Shared rows keep the current selection.
var PROVIDER_FOR = {
    "settings.int.review.pull": "github",
    "settings.int.review.prRoles": "github",
    "settings.int.review.roles": "gitlab",
    "settings.trk.writeReadState": "github",
    "settings.trk.writeWorklog": "jira",
    "settings.trk.wiki": "jira"
};

// Keep the choice of a provider and the availability of its controls in
// sync. A shared result may only point to a provider that actually has it.
function filterField(provider) {
    return (provider.fields || []).find(f => f.key === "jql" || f.key === "filter" || f.key === "query") || null;
}
function supportsSetting(p, key) {
    if (p.archiveOnly) return false;
    if (PROVIDER_FOR[key]) return p.id === PROVIDER_FOR[key];
    switch (key) {
    case "settings.trk.filter": return !!filterField(p);
    case "settings.trk.ci": return !!p.hasCi;
    case "settings.trk.group.access": return !!(p.writesStatus || p.writesComments || p.createsTickets);
    case "settings.integrations.writeStatus": return !!p.writesStatus;
    case "settings.trk.writeComments": return !!p.writesComments;
    case "settings.trk.writeCreate": return !!p.createsTickets;
    case "settings.trk.writeCi":
    case "settings.trk.writeReviews":
    case "settings.trk.writeRequestReview": return p.id === "github" || p.id === "gitlab";
    case "settings.trk.group.reviews":
    case "settings.int.review.movable":
    case "settings.int.review.fold": return p.reviewRolesKey !== undefined;
    case "settings.trk.group.cards":
    case "settings.trk.outside": return !p.directory;
    }
    return true;
}
// Only the set of connected providers with recorded statuses affects the
// index. Editing an unrelated setting must not rebuild hundreds of rows.
function statusProviders(integrations) {
    const found = [];
    for (const id of Object.keys(integrations || {})) {
        const c = integrations[id];
        if (c && c.connected && ((c.seenStatuses || []).length || Object.keys(c.statusMap || {}).length
                   || Object.keys(c.projectStatuses || {}).some(project => (c.projectStatuses[project] || []).length)))
            found.push(id);
    }
    return found.sort().join(" ");
}
// Use the same provider-specific name in the palette, the search list
// and the row itself. Keep the unqualified label for locating the row.
function settingTitle(i18n, key, title, providerName) {
    if (key === "settings.integrations.writeStatus") return i18n.t(key).replace("%1", providerName);
    return title && !title.includes(providerName) ? title + " · " + providerName : title;
}
var PROVIDER_ALIASES = {
    "settings.trk.group.access": ["писать в %1", "запись в %1", "права %1", "доступ %1",
        "write to %1", "write access %1", "%1 permissions", "%1 write access"],
    "settings.integrations.writeStatus": ["изменение статуса %1", "смена статуса %1", "%1 status changes"],
    "settings.trk.ci": ["%1 ci", "ci %1", "пайплайн %1", "%1 pipeline"],
    "settings.trk.writeCi": ["перезапуск CI %1", "retry %1 CI", "restart CI %1", "перезапустить CI %1"],
    "settings.trk.writeComments": ["комментарии %1", "%1 comments", "ответы %1", "comment on %1"],
    "settings.trk.writeCreate": ["создать тикет в %1", "create issue in %1", "создание задач %1", "create tickets %1"]
};

function _en(i18n, key) {
    if (!i18n.hasLang("en", key)) return "";
    return String(i18n.tLang("en", key));
}
// The provider registry owns field names and examples. Localise only
// presentation here, with identical labels in search and in the form.
function fieldText(i18n, provider, field, placeholder, language) {
    const key = "settings.field." + field.key + (placeholder ? ".example" : "");
    const specific = key + "." + provider;
    const chosen = i18n.hasLang("en", specific) ? specific : key;
    if (!i18n.hasLang("en", chosen)) return String((placeholder ? field.placeholder : field.label) || "");
    return language ? i18n.tLang(language, chosen) : i18n.t(chosen);
}

// The same row as Settings → Keys, including its alternate shortcuts.
function shortcutAliases(id) {
    return SYNONYMS[id] || [];
}

function shortcutItems(shortcuts) {
    return KeyRules.shortcutRows(shortcuts).map(a => ({
        id: "shortcuts:key:" + a.id, section: "shortcuts", kind: "key", key: "",
        objectName: "settings-key-" + a.id,
        title: a.label, titleEn: a.labelEn, hint: a.description, hintEn: "", keys: a.keys,
        aliases: shortcutAliases(a.id), also: shortcutAliases(a.id).join(" ")
    }));
}

function serverAliases(prov) {
    const aliases = ["свой сервер", "адрес сервера", "self-hosted", "server URL", prov.name + " URL"];
    if (["jira", "gitlab", "github"].indexOf(prov.id) >= 0)
        aliases.push("SSO", "SAML", prov.name + " SSO", prov.name + " SAML", "SSO " + prov.name);
    return aliases;
}

// A settings row supplies the live values for placeholders when it opens.
// The search index is also used before the row exists, including from Ctrl+K.
function searchHint(i18n, key, language) {
    const read = suffix => language ? i18n.tLang(language, key + suffix) : i18n.t(key + suffix);
    const hint = read(".hint");
    if (!/%[1-9]/.test(hint)) return hint;
    return i18n.hasLang("en", key + ".noKey") ? read(".noKey") : "";
}

// The searchable list. `lang` is only there so a binding that calls this
// re-runs when the language flips; `catalog` is
// AppController.integrationCatalog(), `shortcuts` AppController.shortcuts
// (optional: the hotkey rows).
function build(i18n, lang, catalog, shortcuts, statusSources = "", trayAvailable = true) {
    const out = [];
    for (let i = 0; i < ITEMS.length; i++) {
        const it = ITEMS[i];
        const key = it[2];
        if (key === "settings.system.closeToTray" && !trayAvailable) continue;
        const hasHint = i18n.hasLang("en", key + ".hint");
        // A title with a "%1" gets the word named by the entry's 4th field.
        const argKey = it.length > 3 ? it[3] : "";
        const fill = (s, lang) => argKey === "" ? s : s.replace("%1", lang ? i18n.tLang(lang, argKey) : i18n.t(argKey));
        const aliases = (SYNONYMS[key] || []).slice();
        if (lang !== "ru" && i18n.hasLang("ru", key))
            aliases.push(fill(i18n.tLang("ru", key), "ru"));
        // Keep the words in a dynamic hint searchable even though it
        // cannot be rendered before opening its page.
        const hintTerms = hasHint ? ["en", "ru"]
            .filter(l => i18n.hasLang(l, key + ".hint"))
            .map(l => i18n.tLang(l, key + ".hint"))
            .filter(h => /%[1-9]/.test(h)).join(" ").replace(/%[1-9]/g, " ") : "";
        const qualified = {};
        if (PROVIDER_ALIASES[key]) {
            const patterns = PROVIDER_ALIASES[key].slice();
            if (argKey) patterns.push(i18n.tLang("ru", key), _en(i18n, key));
            for (const p of catalog || []) {
                if (!supportsSetting(p, key)) continue;
                const target = {id: p.id, title: settingTitle(i18n, key, i18n.t(key), p.name)};
                for (const pattern of patterns) {
                    const phrase = pattern.replace("%1", p.name);
                    qualified[norm(phrase)] = target;
                    aliases.push(phrase);
                }
            }
        }
        out.push({
            id: it[0] + ":" + key,
            section: it[0],
            kind: it[1],
            key: key,
            provider: PROVIDER_FOR[key] || "",
            objectName: "",
            title: fill(i18n.t(key), ""),
            titleEn: fill(_en(i18n, key), "en"),
            hint: hasHint ? searchHint(i18n, key, "") : "",
            hintEn: hasHint ? searchHint(i18n, key, "en") : "",
            hintTerms, qualified,
            aliases, also: aliases.join(" ")
        });
    }
    // These controls live in the shell. Show the real action before
    // shortcut bindings or help text that happen to name it.
    for (const [command, label, words] of [
        ["profile.open", "settings.jump.profiles", "palette.kw.profiles"],
        ["workspace.customize", "ws.cmd.customize", "palette.kw.workspace"],
        ["app.report", "settings.jump.report", "palette.kw.report"]
    ]) {
        const also = i18n.t(words);
        // Diagnostics has a dedicated setting. Keep issue reporting as a
        // secondary match for that keyword, as in the command palette.
        const actions = also.split(" ").filter(word => command !== "app.report" ||
                                               !SYNONYMS["settings.about.logs"].includes(word));
        out.push({id: "action:" + command, command, kind: "action", key: "",
                  section: "general", title: i18n.t(label), titleEn: _en(i18n, label),
                  hint: "", hintEn: "", aliases: actions.concat(
                    command === "workspace.customize" ? ["рабочее пространство", "workspace studio"] : []),
                  also});
    }
    const providers = catalog || [];
    for (let p = 0; p < providers.length; p++) {
        const prov = providers[p];
        const fields = (prov.fields || []).concat(prov.loginFields || []);
        const host = fields.find(f => f.key === "baseUrl" || f.key === "host");
        const aliases = host ? [prov.name + " " + host.label, prov.name + " server", prov.name + " сервер"] : [];
        if (prov.id === "jira") aliases.push("джира", "джира сервер", "Jira Data Center", "Jira Server", "Jira DC");
        if (prov.id === "gitlab") aliases.push("гитлаб", "GitLab self-hosted", "GitLab self-managed");
        if (prov.id === "github") aliases.push("гитхаб");
        if (!prov.archiveOnly) {
            const names = [prov.name];
            if (norm(prov.id) !== norm(prov.name)) names.push(prov.id);
            const local = { jira: "джира", github: "гитхаб", gitlab: "гитлаб" }[prov.id];
            if (local) names.push(local);
            for (const name of names) aliases.push("подключить " + name, "connect " + name);
        }
        if (["jira", "gitlab", "github"].indexOf(prov.id) >= 0)
            aliases.push(prov.name + " account", prov.name + " connection", prov.name + " аккаунт",
                         prov.name + " подключение", prov.name + " учётная запись");
        out.push({
            id: "integrations:" + prov.id, section: "integrations", kind: "card", key: "",
            objectName: "int-card-" + prov.id, provider: prov.id,
            aliases: aliases, also: aliases.join(" "),
            title: String(prov.name), titleEn: "", hint: "", hintEn: ""
        });
        if (prov.archiveOnly) continue;
        if (!prov.directory && statusSources.split(" ").includes(prov.id)) {
            const titleKey = "settings.trk.statusMap";
            const words = ["сопоставление статусов", "колонки по статусам", "статусы " + prov.name,
                           "status mapping", "status map", prov.name + " statuses", prov.name + " status mapping"];
            out.push({
                id: "integrations:" + prov.id + ":statusMap", section: "integrations", kind: "card", key: "",
                objectName: "status-map-" + prov.id, provider: prov.id,
                aliases: words, also: words.join(" "),
                title: i18n.t(titleKey).replace("%1", prov.name),
                titleEn: _en(i18n, titleKey).replace("%1", prov.name), hint: "", hintEn: ""
            });
        }
        for (let f = 0; f < fields.length; f++) {
            // Qt 6.9 can wrap the same QVariantMap anew on each fields[i] read.
            const field = fields[f];
            const terms = host && host.key === field.key ? serverAliases(prov) : [];
            const title = String(prov.name) + ": ";
            terms.push(title + field.label, title + fieldText(i18n, prov.id, field, false, "ru"));
            out.push({
                id: "integrations:" + prov.id + ":" + field.key, section: "integrations", kind: "card",
                key: "", objectName: "int-card-" + prov.id, provider: prov.id, fieldKey: field.key,
                aliases: terms, also: terms.join(" "),
                title: title + fieldText(i18n, prov.id, field, false, ""),
                titleEn: title + fieldText(i18n, prov.id, field, false, "en"), hint: "", hintEn: ""
            });
        }
    }
    const keyRows = shortcutItems(shortcuts);
    for (let k = 0; k < keyRows.length; k++) out.push(keyRows[k]);
    // Nav order, so the provider cards sit with the rest of Integrations.
    const rank = {};
    for (let s = 0; s < SECTIONS.length; s++) rank[SECTIONS[s].id] = s;
    return out.map((it, i) => ({ it: it, i: i }))
              .sort((a, b) => (rank[a.it.section] - rank[b.it.section]) || (a.i - b.i))
              .map((x) => x.it);
}

function norm(q) {
    return String(q || "").toLowerCase().replace(/ё/g, "е").trim().replace(/\s+/g, " ");
}

function _has(s, q) {
    return s.length > 0 && norm(s).indexOf(q) >= 0;
}

// Search words may come in a different order ("token GitLab", "GitLab
// перезапуск CI"). Test each alias independently so a field or permission
// for one provider never borrows a different provider's name.
function terms(q) {
    if (q.length > 100 || q.indexOf(" ") < 0) return [];
    const words = q.split(" ").filter(w => w.length > 1);
    return words.length > 1 && words.length <= 8 ? words : [];
}

function sameTerms(label, words) {
    if (!words.length || !label) return false;
    const tokens = terms(norm(label).replace(/:/g, ""));
    return tokens.length === words.length && tokens.every(w => words.includes(w))
        && words.every(w => tokens.includes(w));
}

function hasTerms(label, words) {
    if (!label || !words.length) return false;
    const value = norm(label);
    return words.every(w => value.indexOf(w) >= 0);
}

function termMatch(item, words) {
    if (!words.length) return null;
    const aliases = item.aliases || [];
    let addressed;
    for (const alias of aliases) {
        if (!hasTerms(alias, words)) continue;
        const provider = item.qualified && item.qualified[norm(alias)];
        if (!provider) return item;
        if (addressed && addressed.id !== provider.id) return null;
        addressed = provider;
    }
    if (addressed)
        return Object.assign({}, item, {provider: addressed.id, addressedTitle: addressed.title});
    return hasTerms(item.title, words) || hasTerms(item.titleEn, words) ? item : null;
}

// Does `text` (in either language) contain the normalised query `q`?
function textMatches(q, a, b) {
    return _has(String(a || ""), q) || _has(String(b || ""), q);
}

// A hotkey row whose key is what was typed ("ctrl k", "g b").
function keyMatches(item, query, filter = undefined) {
    return !!item.keys && item.keys.length > 0
        && KeyRules.filterMatches(filter === undefined ? KeyRules.keyFilter(query) : filter, item.keys);
}

function itemMatches(item, q) {
    if (q.length === 0) return false;
    return textMatches(q, item.title, item.titleEn) || textMatches(q, item.hint, item.hintEn)
        || textMatches(q, item.also, item.hintTerms) || keyMatches(item, q) || !!termMatch(item, terms(q));
}

// A single-word destination must start with the typed text. Keep page
// order and each item's qualified aliases, but only visit relevant settings
// as the user types. A multi-word intent can start with any of its terms.
function destinationIndex(items) {
    const prefixes = new Map();
    for (const item of items) {
        for (const name of [item.title, item.titleEn].concat(item.aliases || [])) {
            const prefix = norm(name).slice(0, 3);
            if (prefix.length < 3) continue;
            const bucket = prefixes.get(prefix);
            if (!bucket) prefixes.set(prefix, [item]);
            else if (bucket[bucket.length - 1] !== item) bucket.push(item);
        }
    }
    return {items, prefixes};
}

function indexedDestinations(index, query) {
    const q = norm(query);
    const candidates = terms(q).length ? index.items : index.prefixes.get(q.slice(0, 3));
    return candidates ? destinations(candidates, query) : [];
}

// Ctrl+K reuses the same catalogue, but should not turn every casual
// mention in a setting's help text into a command above a matching task.
function destinations(items, query) {
    const q = norm(query);
    if (q.length < 3 || q.length > 100) return [];
    const seen = {};
    const out = [];
    const words = terms(q);
    for (const item of search(items, query)) {
        const key = item.key || item.id;
        // A provider-qualified permission request has a single destination
        // even though it opens the provider's access group.
        if (seen[key] || item.kind === "action" || item.kind === "key"
                || (item.kind === "group" && !item.provider)) continue;
        // Backups includes the folder, individual copies and restore. Keep
        // explicit recovery verbs on Time Machine, and automation separate.
        if (key === "settings.data.backups"
            && ["восстановить", "восстановление", "машина времени", "restore", "time machine"].includes(q)) continue;
        if (key === "settings.data.autoBackup" && ["бэкап", "backup"].includes(q)) continue;
        const names = [item.title, item.titleEn].concat(item.aliases || []).map(x => norm(x));
        const exact = names.indexOf(q) >= 0 || (words.length > 0 && names.some(x => sameTerms(x, words)));
        if (!exact && out.length && out[0].exact) break;
        if (!exact && !names.some(x => x.startsWith(q))) continue;
        if (item.provider && item.fieldKey && seen["integrations:" + item.provider]) continue;
        seen[key] = true;
        out.push({item, exact});
        if (out.length === 4) break;
    }
    return out;
}

// A provider's own name must win over settings mentioning that provider.
// Preserve page order within exact matches, partial titles and hints.
function search(items, query) {
    const q = norm(query);
    if (q.length === 0) return [];
    const filter = KeyRules.keyFilter(query);
    const words = terms(q);
    const exact = [];
    const reordered = [];
    const byTitle = [];
    const byWords = [];
    const byHint = [];
    for (let i = 0; i < items.length; i++) {
        const it = items[i];
        if (norm(it.title) === q || norm(it.titleEn) === q || (it.aliases || []).some(a => norm(a) === q)) {
            const provider = it.qualified && it.qualified[q];
            if (provider && provider.id) {
                exact.push(Object.assign({}, it, {provider: provider.id, addressedTitle: provider.title}));
                continue;
            }
            exact.push(it);
        }
        else {
            const hit = termMatch(it, words);
            if (hit && [it.title, it.titleEn].concat(it.aliases || []).some(x => sameTerms(x, words))) reordered.push(hit);
            // Do not match the tail of one provider alias followed by the
            // head of the next. A scoped hit must identify one provider.
            else if (textMatches(q, it.title, it.titleEn) || ((!words.length || !it.qualified || hit)
                    && textMatches(q, it.also, "")) || keyMatches(it, query, filter)) byTitle.push(hit || it);
            else if (hit) byWords.push(hit);
            else if (textMatches(q, it.hint, it.hintEn) || _has(it.hintTerms || "", q)) byHint.push(it);
        }
    }
    const ranked = exact.concat(reordered, byTitle, byWords, byHint);
    // The title "Focus" and its one switch are the same destination.
    return ranked.some(it => it.key === "settings.safety.immersion")
        ? ranked.filter(it => it.key !== "settings.safety.group.immersion") : ranked;
}

// The General page repeats controls from other sections. Show a setting
// once, but keep distinct provider fields and shortcut actions by ID.
// Keep the ranking from search() inside each group. A section title is
// still searchable, including sections without any indexed settings.
function groupedSearch(items, query, sections) {
    const q = norm(query);
    if (!q) return [];
    const groups = {};
    const seen = {};
    const order = [];
    for (const hit of search(items, query)) {
        const key = hit.key || hit.id;
        if (seen[key]) continue;
        seen[key] = true;
        if (!groups[hit.section]) {
            groups[hit.section] = [];
            order.push(hit.section);
        }
        groups[hit.section].push(hit);
    }
    for (const sec of sections) {
        const exact = norm(sec.title) === q || norm(sec.titleEn) === q;
        if (!groups[sec.id] && (textMatches(q, sec.title, sec.titleEn) || textMatches(q, sec.sub, sec.subEn))) {
            groups[sec.id] = [{ id: "section:" + sec.id, section: sec.id, kind: "section",
                                title: sec.title, hint: sec.sub }];
            order.push(sec.id);
        }
        if (exact) {
            order.splice(order.indexOf(sec.id), 1);
            order.unshift(sec.id);
        }
    }
    const out = [];
    for (const id of order) {
        for (const hit of groups[id]) out.push(hit);
    }
    return out;
}

// section id → number of matched items.
function counts(matches) {
    const out = {};
    for (let i = 0; i < matches.length; i++)
        out[matches[i].section] = (out[matches[i].section] || 0) + 1;
    return out;
}
