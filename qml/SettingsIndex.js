// The settings item index (APP-207, APP-210): every setting a search can
// find, with the section it lives in. Settings search and the Tweaks panel
// search read this one list — there is no second index.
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
    ["appearance", "group", "settings.appearance.group.window"],
    ["appearance", "row", "settings.system.closeToTray"],
    ["appearance", "row", "settings.system.startAtLogin"],
    ["appearance", "row", "settings.system.startMinimized"],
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
    ["data", "row", "settings.sync.now"],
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
    ["about", "row", "settings.about.licenses"],
    ["about", "row", "settings.about.version"],
    ["about", "row", "settings.about.channel"],
    ["about", "row", "settings.about.storage"],
    ["about", "row", "settings.about.engine"],
    ["about", "row", "settings.about.logs"],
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
    "settings.data.backups": ["бэкап", "бекап", "резервная копия", "восстановить", "backup", "restore"],
    "settings.notif.quietHours": ["не беспокоить", "тишина", "do not disturb", "dnd"],
    "settings.notif.desktopNotif": ["напоминания", "reminders", "пуш", "push"],
    "settings.cal.ics": ["CalDAV", "Outlook", "ics", "iCalendar", "подписки", "подключить календарь", "Google Calendar"],
    "settings.trk.live": ["обновления", "события", "polling", "activity", "live updates"],
    "settings.data.autoBackup": ["бэкап", "backup"],
    "settings.appearance.reducedMotion": ["анимация", "анимации", "плавность", "animation", "animations", "motion", "transition"],
    "settings.appearance.theme": ["тёмная", "темная", "светлая", "dark", "light", "palette"],
    "settings.appearance.font": ["шрифт", "шрифты", "font", "mono"],
    "settings.appearance.scale": ["масштаб", "размер", "zoom", "dpi"],
    "settings.system.closeToTray": ["трей", "свернуть", "tray", "background"],
    "settings.system.startAtLogin": ["автозапуск", "старт", "autostart", "boot"],
    "settings.dev.retro": ["ретро", "ретроспектива", "год", "brag", "статистика", "retro", "year", "heatmap"],
    "settings.dev.utils": ["утилиты", "jwt", "base64", "unix", "uuid", "hex", "калькулятор", "devtools"],
    "settings.dev.errorMemory": ["ошибки", "стектрейс", "память", "грабли", "postmortem", "error", "stacktrace"],
    "settings.dev.debugLog": ["лог", "отладка", "гипотезы", "терминал", "debug", "log", "hyp"],
    "settings.dev.wipCycleTime": ["wip", "лимит", "cycle", "время"],
    "settings.dev.breadcrumb": ["контекст", "крошки", "пауза", "breadcrumb"],
    "settings.dev.deepWork": ["deep work", "фокус", "бюджет", "слоты"],
    "settings.dev.branchTodos": ["todo", "fixme", "diff", "ветка", "git"],
    "settings.keys.scheme": ["хоткеи", "хоткей", "сочетания клавиш", "shortcuts", "горячие клавиши", "шорткаты", "vim", "classic", "keymap", "hotkeys"],
    "settings.net.proxyMode": ["прокси", "proxy", "http", "socks", "vpn"]
};

function _en(i18n, key) {
    if (!i18n.hasLang("en", key)) return "";
    return String(i18n.tLang("en", key));
}

// One entry per row of Settings → Keys (dogfood 2026-10-19): found by the
// action's name in either language, or by any of its keys typed as keys
// ("ctrl+k", "g b", "F2", "del"); `keys` are the catalogue sequences of the
// action and its second keys, in the scheme that is on. The rows are the
// Keys section's own (one per name, SettingsView keysRoot.rows).
function shortcutItems(shortcuts) {
    const out = [];
    const byName = {};
    const list = shortcuts || [];
    for (let i = 0; i < list.length; i++) {
        const a = list[i];
        const name = String(a.label || a.id);
        const seq = String(a.sequence || "");
        if ((a.id === "view.docs" || a.id === "view.notes") && seq.length === 0) continue;
        let it = byName[name];
        if (!it) {
            it = {
                id: "shortcuts:key:" + a.id, section: "shortcuts", kind: "key", key: "",
                objectName: "settings-key-" + a.id,
                title: name, titleEn: String(a.labelEn || ""),
                hint: String(a.description || ""), hintEn: "", also: "", keys: []
            };
            byName[name] = it;
            out.push(it);
        }
        if (seq.length > 0) it.keys.push(seq);
    }
    return out;
}

function serverAliases(prov) {
    const aliases = ["свой сервер", "адрес сервера", "self-hosted", "server URL", prov.name + " URL"];
    if (["jira", "gitlab", "github"].indexOf(prov.id) >= 0)
        aliases.push("SSO", "SAML", prov.name + " SSO", prov.name + " SAML", "SSO " + prov.name);
    return aliases;
}

// The searchable list. `lang` is only there so a binding that calls this
// re-runs when the language flips; `catalog` is
// AppController.integrationCatalog(), `shortcuts` AppController.shortcuts
// (optional: the hotkey rows).
function build(i18n, lang, catalog, shortcuts) {
    const out = [];
    for (let i = 0; i < ITEMS.length; i++) {
        const it = ITEMS[i];
        const key = it[2];
        const hasHint = i18n.hasLang("en", key + ".hint");
        // A title with a "%1" gets the word named by the entry's 4th field.
        const argKey = it.length > 3 ? it[3] : "";
        const fill = (s, lang) => argKey === "" ? s : s.replace("%1", lang === "en" ? _en(i18n, argKey) : i18n.t(argKey));
        out.push({
            id: it[0] + ":" + key,
            section: it[0],
            kind: it[1],
            key: key,
            objectName: "",
            title: fill(i18n.t(key), ""),
            titleEn: fill(_en(i18n, key), "en"),
            hint: hasHint ? i18n.t(key + ".hint") : "",
            hintEn: hasHint ? _en(i18n, key + ".hint") : "",
            aliases: SYNONYMS[key] || [], also: (SYNONYMS[key] || []).join(" ")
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
        out.push({id: "action:" + command, command, kind: "action", key: "",
                  section: "general", title: i18n.t(label), titleEn: _en(i18n, label),
                  hint: "", hintEn: "", aliases: also.split(" ").concat(
                    command === "workspace.customize" ? ["рабочее пространство", "workspace studio"] : []),
                  also});
    }
    const providers = catalog || [];
    for (let p = 0; p < providers.length; p++) {
        const prov = providers[p];
        const host = (prov.fields || []).find(f => f.key === "baseUrl" || f.key === "host");
        const aliases = host ? [prov.name + " " + host.label, prov.name + " server", prov.name + " сервер"] : [];
        if (prov.id === "jira") aliases.push("джира", "джира сервер", "Jira Data Center", "Jira Server", "Jira DC");
        if (prov.id === "gitlab") aliases.push("гитлаб", "GitLab self-hosted", "GitLab self-managed");
        if (prov.id === "github") aliases.push("гитхаб");
        if (["jira", "gitlab", "github"].indexOf(prov.id) >= 0)
            aliases.push(prov.name + " account", prov.name + " connection", prov.name + " аккаунт",
                         prov.name + " подключение", prov.name + " учётная запись");
        out.push({
            id: "integrations:" + prov.id, section: "integrations", kind: "card", key: "",
            objectName: "int-card-" + prov.id, provider: prov.id,
            aliases: aliases, also: aliases.join(" "),
            title: String(prov.name), titleEn: "", hint: "", hintEn: ""
        });
        const fields = prov.archiveOnly ? [] : (prov.fields || []);
        for (let f = 0; f < fields.length; f++) {
            out.push({
                id: "integrations:" + prov.id + ":" + fields[f].key, section: "integrations", kind: "card",
                key: "", objectName: "int-card-" + prov.id, provider: prov.id, fieldKey: fields[f].key,
                aliases: host === fields[f] ? serverAliases(prov) : [],
                also: host === fields[f] ? serverAliases(prov).join(" ") : "",
                title: String(prov.name) + ": " + String(fields[f].label), titleEn: "", hint: "", hintEn: ""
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
    return String(q || "").toLowerCase().trim();
}

function _has(s, q) {
    return s.length > 0 && s.toLowerCase().indexOf(q) >= 0;
}

// Does `text` (in either language) contain the normalised query `q`?
function textMatches(q, a, b) {
    return _has(String(a || ""), q) || _has(String(b || ""), q);
}

// A hotkey row whose key is what was typed ("ctrl k", "g b").
function keyMatches(item, query) {
    return !!item.keys && item.keys.length > 0 && KeyRules.keyQueryMatches(query, item.keys);
}

function itemMatches(item, q) {
    if (q.length === 0) return false;
    return textMatches(q, item.title, item.titleEn) || textMatches(q, item.hint, item.hintEn)
        || textMatches(q, item.also, "") || keyMatches(item, q);
}

// Ctrl+K reuses the same catalogue, but should not turn every casual
// mention in a setting's help text into a command above a matching task.
function destinations(items, query) {
    const q = norm(query);
    if (q.length < 3 || q.length > 100) return [];
    const seen = {};
    const out = [];
    for (const item of search(items, query)) {
        const key = item.key || item.id;
        if (seen[key] || item.kind === "action" || item.kind === "key" || item.kind === "group") continue;
        // The palette already offers the Time Machine by name.
        if (key === "settings.data.backups" || key === "settings.data.autoBackup") continue;
        const names = [item.title, item.titleEn].concat(item.aliases || []).map(x => norm(x));
        const exact = names.indexOf(q) >= 0;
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
    const exact = [];
    const byTitle = [];
    const byHint = [];
    for (let i = 0; i < items.length; i++) {
        const it = items[i];
        if (norm(it.title) === q || norm(it.titleEn) === q || (it.aliases || []).some(a => norm(a) === q)) exact.push(it);
        else if (textMatches(q, it.title, it.titleEn) || textMatches(q, it.also, "") || keyMatches(it, query)) byTitle.push(it);
        else if (textMatches(q, it.hint, it.hintEn)) byHint.push(it);
    }
    return exact.concat(byTitle, byHint);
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
