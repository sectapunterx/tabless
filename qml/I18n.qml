// Runtime UI string lookup. Singleton — bind every text/label/hint to
// `I18n.t("some.key")` and flipping `AppController.language` will repaint
// every dependent binding automatically.
//
// Translation tables live in resources/i18n/{en,ru}.json and are loaded
// lazily into an O(1) C++ QHash by heap::i18n::Catalog, so QML startup does
// not parse 550 KB of JS object literals and only the active language sits
// in memory during normal use.
pragma Singleton
import QtQuick
import TodoCpp
import "Pseudo.js" as Pseudo

QtObject {
    // HEAP_LANG=pseudo (APP-189): English, stretched and accented by
    // Pseudo.js, to find text that is cut short or never translated.
    readonly property bool pseudo: AppController.pseudoLocale
    readonly property string lang: pseudo ? "en" : (AppController.language || "en")

    // Lazy dictionary accessor kept for compatibility with tests and tooling.
    // Runtime code should call I18n.t(key) or I18n.tLang(code, key) so the
    // full QVariantMap is never materialized during normal sessions.
    readonly property var dict: ({
        get en() { return AppController.i18nDict("en"); },
        get ru() { return AppController.i18nDict("ru"); }
    })

    function t(key) {
        const v = AppController.i18nLookup(lang, String(key));
        return pseudo ? Pseudo.pseudo(v) : v;
    }

    function tLang(code, key) {
        return AppController.i18nLookup(String(code), String(key));
    }

    // Buttons, tooltips and menus stay alive when the keymap changes.
    // Index their native display strings once per change. Calling an
    // invokable per label both loses the dependency and scans the catalogue.
    // Keep alternative bindings separate so an unbound key stays blank.
    readonly property var _shortcutLabels: {
        const labels = Object.create(null);
        for (const binding of AppController.shortcuts) {
            if (binding.sequence) labels[binding.id] = AppController.keyText(binding.sequence);
        }
        return labels;
    }

    function shortcut(id: string): string {
        return _shortcutLabels[id] || "";
    }

    function keyHint(id: string, label: string, unbound: string): string {
        const key = shortcut(id);
        return key ? t(label).arg(key) : t(unbound);
    }

    function hasLang(code, key) {
        return AppController.i18nHas(String(code), String(key));
    }

    // ── Counts ───────────────────────────────────────────────────────
    function _plural(n, one, few, many) {
        const abs = Math.abs(n);
        if (lang === "ru") {
            const n10 = abs % 10, n100 = abs % 100;
            if (n10 === 1 && n100 !== 11) return one;
            if (n10 >= 2 && n10 <= 4 && (n100 < 12 || n100 > 14)) return few;
            return many;
        }
        return abs === 1 ? one : many;
    }
    function tasks(n)     { return n + " " + _plural(n, t("plural.task.one"),     t("plural.task.few"),     t("plural.task.many")); }
    function events(n)    { return n + " " + _plural(n, t("plural.event.one"),    t("plural.event.few"),    t("plural.event.many")); }
    function deadlines(n) { return n + " " + _plural(n, t("plural.deadline.one"), t("plural.deadline.few"), t("plural.deadline.many")); }
    function docsCounts(entries, snippets, contacts) {
        return [entries + " " + _plural(entries, t("plural.entry.one"), t("plural.entry.few"), t("plural.entry.many")),
                snippets + " " + _plural(snippets, t("plural.snippet.one"), t("plural.snippet.few"), t("plural.snippet.many")),
                contacts + " " + _plural(contacts, t("plural.contact.one"), t("plural.contact.few"), t("plural.contact.many"))].join(" · ");
    }

    // ── Dates ────────────────────────────────────────────────────────
    readonly property var locale: Qt.locale(lang === "ru" ? "ru_RU" : "en_US")

    function relang(s) { return lang === "ru" ? s : String(s); }

    function fmtDate(d, style) {
        if (!d || !d.getTime || isNaN(d.getTime())) return "";
        const out = d.toLocaleDateString(locale, AppController.datePattern(style || "dayMonth", lang));
        return lang === "ru" ? out.replace(/([а-яё]{3,4})\.(?=$|[\s,])/g, "$1") : out;
    }
    function fmtTime(d) {
        if (!d || !d.getTime || isNaN(d.getTime())) return "";
        return Theme.fmtHour(d.getHours() + d.getMinutes() / 60);
    }
    function count(n, key) {
        const forms = t(key).split("|");
        let i;
        if (lang === "ru") {
            const m10 = n % 10, m100 = n % 100;
            i = m10 === 1 && m100 !== 11 ? 0 : (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) ? 1 : 2;
        } else {
            i = n === 1 ? 0 : 1;
        }
        return forms[Math.min(i, forms.length - 1)].replace("%1", n);
    }
    // One elapsed duration format for the sidebar, task, day and focus
    // surfaces. Timings are absolute so a suspended window catches up.
    function elapsedAt(task: var, nowMs: real) : real {
        const base = Number(task.trackedSeconds || 0);
        const start = task.startedAt && task.startedAt.getTime ? task.startedAt.getTime() : NaN;
        return base + (Number.isFinite(start) ? Math.max(0, Math.floor((nowMs - start) / 1000)) : 0);
    }
    function fmtMilliseconds(value: real) : string {
        const n = Math.max(0, Number(value));
        const precision = n > 0 && n < 1 ? 2 : n < 100 && !Number.isInteger(n) ? 1 : 0;
        const text = (n > 0 ? Math.max(n, 0.01) : 0).toLocaleString(locale, "f", precision);
        return t("diagnostics.ms").arg(n > 0 && n < 0.01 ? "<" + text : text);
    }
    function fmtElapsed(value: real) : string {
        const s = Math.max(0, Math.floor(value || 0));
        const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60);
        const pad = n => String(n).padStart(2, "0");
        return (h > 0 ? h + ":" + pad(m) : String(m)) + ":" + pad(s % 60);
    }
    function fmtMinutes(m) {
        const n = Math.max(0, Math.round(Number(m) || 0));
        const h = Math.floor(n / 60), r = n % 60;
        const H = lang === "ru" ? "ч" : "h", M = lang === "ru" ? "мин" : "min";
        if (h === 0) return r + " " + M;
        return r === 0 ? h + " " + H : h + " " + H + " " + r + " " + M;
    }
    function fmtDateTime(d, style) {
        const day = fmtDate(d, style);
        return day.length > 0 ? day + ", " + fmtTime(d) : "";
    }
    // Calendar rows and Git status must date the last successful copy, even
    // across a midnight, year boundary or sleep with a popup left open.
    function syncStamp(iso) {
        const at = new Date(iso);
        return iso && isFinite(at.getTime()) ? fmtDateTime(at, "dayMonthYear") : "";
    }
    function gitSyncInfo(s, sidebar) {
        if (s.syncing) return { state: "busy", text: t("settings.sync.syncing") };
        if (s.lastError) return { state: "error", text: t("settings.sync.failed").arg(s.lastError) };
        if (s.conflictCount > 0) return { state: "warning", text: t("settings.sync.conflicts").arg(s.conflictCount) };
        if (s.filesSkipped > 0) return { state: "warning", text: t("settings.sync.incomplete").arg(s.filesSkipped) };
        // Settings already explains the pause at the switch needed to resume.
        if (s.autoPaused && sidebar) return { state: "warning", text: t("settings.sync.autoPaused") };
        if (s.needsReview && !s.autoPaused) return { state: "warning", text: t("settings.sync.pending") };
        const at = syncStamp(s.lastSyncedAt);
        return at ? { state: "ok", text: t("settings.sync.last").arg(at) }
                  : { state: "never", text: t("settings.sync.never") };
    }
    function monthName(month) {
        return locale.standaloneMonthName(month, Locale.LongFormat);
    }
    function dayName(jsDow) {
        return locale.standaloneDayName(jsDow, Locale.ShortFormat);
    }
}
