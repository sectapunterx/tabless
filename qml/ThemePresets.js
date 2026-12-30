.pragma library

// Every colour the app paints with, as named tokens, plus the built-in
// themes that fill them in.
//
// Theme.qml reads the active theme through resolve(); Settings → Appearance
// walks TOKENS to build the editor. A theme is { id, name, base, colors }:
// `base` is "dark" or "light" (which slot it belongs to and how high contrast
// pushes it), `colors` maps a token key to "#rrggbb" or "#aarrggbb".
//
// No `??` in this file: qmlcachegen 6.9.1 (what CI builds with) segfaults on
// the nullish operator in code a singleton resolves.

// The editor lists tokens in this order, grouped under `group`.
var GROUPS = ["surfaces", "lines", "text", "accent", "alerts", "overlay",
              "priority", "status", "events", "syntax",
              "editor", "markdown"];

// Optional surfaces carried through copies and JSON. Older themes without
// these keys derive them in Theme.qml.
var EXTRA_KEYS = ["card", "cardHover", "nav", "meetingBg"];

var TOKENS = [
    { key: "bg",           group: "surfaces" },
    { key: "bg2",          group: "surfaces" },
    { key: "panel",        group: "surfaces" },
    { key: "panel2",       group: "surfaces" },
    { key: "panel3",       group: "surfaces" },

    { key: "border",       group: "lines" },
    { key: "borderStrong", group: "lines" },

    { key: "text",         group: "text" },
    { key: "textMuted",    group: "text" },
    { key: "textDim",      group: "text" },
    { key: "link",         group: "text" },
    { key: "textOnAccent", group: "text" },
    { key: "textOnDanger", group: "text" },
    { key: "textOnBadge",  group: "text" },

    { key: "accent",       group: "accent" },
    { key: "accentStrong", group: "accent" },
    { key: "accentSoft",   group: "accent" },
    { key: "knob",         group: "accent" },

    { key: "danger",       group: "alerts" },
    { key: "warning",      group: "alerts" },
    { key: "success",      group: "alerts" },
    { key: "info",         group: "alerts" },
    { key: "toastBg",      group: "alerts" },
    { key: "toastBorder",  group: "alerts" },
    { key: "toastText",    group: "alerts" },

    { key: "scrim",        group: "overlay" },

    { key: "p0",           group: "priority" },
    { key: "p1",           group: "priority" },
    { key: "p2",           group: "priority" },
    { key: "p3",           group: "priority" },

    { key: "stBacklog",    group: "status" },
    { key: "stTodo",       group: "status" },
    { key: "stProg",       group: "status" },
    { key: "stHalf",       group: "status" },
    { key: "stBlocked",    group: "status" },
    { key: "stReview",     group: "status" },
    { key: "stDone",       group: "status" },

    { key: "mStandup",     group: "events" },
    { key: "mOneone",      group: "events" },
    { key: "mSync",        group: "events" },
    { key: "mFocus",       group: "events" },
    { key: "nowLine",      group: "events" },

    { key: "synKeyword",   group: "syntax" },
    { key: "synString",    group: "syntax" },
    { key: "synNumber",    group: "syntax" },
    { key: "synComment",   group: "syntax" },
    { key: "synType",      group: "syntax" },
    { key: "synBuiltin",   group: "syntax" },

    { key: "codeBg",       group: "editor" },
    { key: "code",         group: "editor" },
    { key: "mention",      group: "editor" },
    { key: "ticket",       group: "editor" },
    { key: "tag",          group: "editor" },
    { key: "math",         group: "editor" },
    { key: "heading",      group: "editor" },
    { key: "highlightBg",  group: "editor" },

    { key: "mdLink",       group: "markdown" },
    { key: "mdCode",       group: "markdown" },
    { key: "mdCodeBg",     group: "markdown" },
    { key: "mdMention",    group: "markdown" },
    { key: "mdTicket",     group: "markdown" },
    { key: "mdTag",        group: "markdown" },
    { key: "mdMath",       group: "markdown" },
    { key: "mdHighlight",  group: "markdown" }
];

// heap. as it shipped before themes were editable. Derived shades
// (Qt.lighter/darker of the Brand tokens) are baked in byte for byte, with
// these deliberate changes:
// - code was coloured three different ways (snippets, the notes editor,
//   rendered code blocks); all three now use the syn* tokens, which follow
//   what snippets used;
// - colour is kept for what needs attention. P0/P1 keep their red and
//   orange, P2/P3 are greys; statuses are greys except work in progress
//   (blue), blocked (red) and done (green). Seven hues on a board of seven
//   columns told the eye nothing.
// - textMuted sits between text and textDim; it used to be within a few
//   points of textDim, so the app had two text levels, not three.
// Legacy base palette retained internally as fallback for custom themes and
// older imports with partial palettes. Neither appears in the gallery.
var _DARK_BASE = {
    id: "heap-dark", name: "Classic dark", base: "dark", contrast: "high", builtin: true,
    colors: {
        bg: "#0b0e13", bg2: "#11151c", panel: "#14181f", panel2: "#1a1f29", panel3: "#1f2530",
        border: "#262d39", borderStrong: "#313a4a",
        text: "#e5ecf3", textMuted: "#a0aab8", textDim: "#86909f",
        textOnAccent: "#06121a", textOnDanger: "#0b0b0f", textOnBadge: "#ffffff",
        accent: "#3bccdd", accentStrong: "#4aecff", accentSoft: "#2e3bccdd", knob: "#ffffff",
        danger: "#e6624c", warning: "#fe9c3a", success: "#78be7a", info: "#5aa3e6",
        toastBg: "#1f2530", toastBorder: "#313a4a", toastText: "#e5ecf3",
        scrim: "#8c000000",
        p0: "#e6624c", p1: "#fe9c3a", p2: "#a0aab8", p3: "#86909f",
        stBacklog: "#6f7888", stTodo: "#8a94a3", stProg: "#5aa3e6", stHalf: "#5aa3e6",
        stBlocked: "#e6624c", stReview: "#a0aab8", stDone: "#78be7a",
        mStandup: "#5aa3e6", mOneone: "#c07acf", mSync: "#6cc4b8", mFocus: "#7cc492", nowLine: "#e6624c",
        codeBg: "#11151c", code: "#d8c277", synKeyword: "#3bccdd", synString: "#d8c277",
        synNumber: "#7cc492", synComment: "#808a9a", synType: "#6cc4b8", synBuiltin: "#c07acf",
        mention: "#5aa3e6", ticket: "#d8c277", tag: "#c07acf", math: "#c07acf",
        heading: "#b58ad7", highlightBg: "#2e3bccdd",
        mdLink: "#3bccdd", link: "#3bccdd", mdCode: "#e5ecf3", mdCodeBg: "#1a1f29", mdMention: "#32b2e7",
        mdTicket: "#3bccdd", mdTag: "#bf94ec", mdMath: "#d8c277", mdHighlight: "#2e3bccdd"
    }
};

var _LIGHT_BASE = {
    id: "heap-light", name: "Tabless light", base: "light", contrast: "high", builtin: true,
    // heap 2 on light (APP-259, sheet X-Oth-Light): the same roles, the
    // brand's darker lavender, signals darkened to read at AA on white.
    colors: {
        bg: "#f7f8fa", bg2: "#eff1f4", panel: "#ffffff", panel2: "#f2f4f7", panel3: "#e9ecf0",
        border: "#e2e5ea", borderStrong: "#d5d9df",
        text: "#14181d", textMuted: "#2e343c", textDim: "#5b6470",
        textOnAccent: "#ffffff", textOnDanger: "#ffffff", textOnBadge: "#ffffff",
        accent: "#5a4fb3", accentStrong: "#4a40a0", accentSoft: "#1f5a4fb3", knob: "#ffffff",
        danger: "#b23a33", warning: "#8f520f", success: "#286b44", info: "#2f5fb3",
        toastBg: "#ffffff", toastBorder: "#d5d9df", toastText: "#14181d",
        scrim: "#66000000",
        p0: "#b23a33", p1: "#8f520f", p2: "#5b6470", p3: "#5b6470",
        stBacklog: "#7a828e", stTodo: "#5b6470", stProg: "#2e343c", stHalf: "#2e343c",
        stBlocked: "#b23a33", stReview: "#2e343c", stDone: "#286b44",
        mStandup: "#2f5fb3", mOneone: "#2f5fb3", mSync: "#2f5fb3", mFocus: "#2f5fb3", nowLine: "#8f520f",
        synKeyword: "#2f5fb3", synString: "#286b44", synNumber: "#8f520f", synComment: "#5b6470",
        synType: "#2e343c", synBuiltin: "#14181d", codeBg: "#f2f4f7", code: "#2e343c",
        mention: "#2f5fb3", ticket: "#2e343c", tag: "#a3446f", math: "#8f520f", heading: "#2e343c",
        highlightBg: "#33f2a65a",
        mdLink: "#14181d", link: "#2f5fb3", mdCode: "#14181d", mdCodeBg: "#f2f4f7", mdMention: "#2f5fb3",
        mdTicket: "#14181d", mdTag: "#a3446f", mdMath: "#8f520f", mdHighlight: "#33f2a65a",
        card: "#ffffff", cardHover: "#f9fafb", nav: "#eff1f4", meetingBg: "#e8eefb"
    }
};

// The standard dark workspace. Keep the accent tied to the Tabless mark.
// Cards and navigation use separate levels even with all borders turned off.
var HEAP_INK = {
    id: "heap-ink", name: "Tabless Default", base: "dark", contrast: "high", builtin: true,
    colors: {
        bg: "#17171b", bg2: "#1d1d23", panel: "#202026", panel2: "#25252b", panel3: "#34323e",
        border: "#34343c", borderStrong: "#4a4955",
        text: "#f7f6fa", textMuted: "#d9d8e2", textDim: "#aaa9b7",
        textOnAccent: "#211b36", textOnDanger: "#111111", textOnBadge: "#111111",
        accent: "#b1a7f0", accentStrong: "#c5b3fc", accentSoft: "#29b1a7f0", knob: "#f7f6fa",
        danger: "#ff8982", warning: "#ffc080", success: "#6fcf97", info: "#7aa7ff",
        toastBg: "#282830", toastBorder: "#4a4955", toastText: "#f7f6fa",
        scrim: "#99000000",
        p0: "#ff8982", p1: "#f2a65a", p2: "#bfbbcd", p3: "#afaebe",
        stBacklog: "#aaa9b7", stTodo: "#a6bcfa", stProg: "#c5b3fc", stHalf: "#c8c8c8",
        stBlocked: "#ff8982", stReview: "#f2be8b", stDone: "#6fcf97",
        mStandup: "#7aa7ff", mOneone: "#7aa7ff", mSync: "#7aa7ff", mFocus: "#7aa7ff", nowLine: "#f2a65a",
        synKeyword: "#c5b3fc", synString: "#94d9b8", synNumber: "#f2a65a", synComment: "#aaa9b7",
        synType: "#ffd097", synBuiltin: "#9fbef6", codeBg: "#17171b", code: "#dad9e2",
        mention: "#7aa7ff", ticket: "#c8c8c8", tag: "#de8fbd", math: "#f2a65a", heading: "#f7f6fa",
        highlightBg: "#4df2a65a",
        mdLink: "#a9c5fa", link: "#9fbef6", mdCode: "#d8cafa", mdCodeBg: "#292735", mdMention: "#7aa7ff",
        mdTicket: "#ececec", mdTag: "#de8fbd", mdMath: "#f2a65a", mdHighlight: "#4df2a65a",
        card: "#25252b", cardHover: "#303037", nav: "#1d1d23", meetingBg: "#212834"
    }
};

// The colours the user can give a column, a label, a person or a profile.
// They are stored as data (a column keeps its colour whatever the theme), so
// every picker offers the same ten: one hue per family, then two greys. The
// first is what a new column, person or profile starts with.
var SWATCHES = ["#5cc2dd", "#5aa9e6", "#a4a4d6", "#c07acf", "#e6624c",
                "#e69854", "#dcb86b", "#6ec18a", "#9aa3b4", "#8a8e98"];
// A profile's colour (N/X-Dlg-Small "Новый профиль", R3-075): eight muted
// tones, so the sidebar dot reads as a label, not a signal.
var PROFILE_SWATCHES = ["#8aa4c2", "#7fae9a", "#b49cc8", "#c2a27a",
                        "#c48e8a", "#9aa4b1", "#6f8fa8", "#a3a86e"];

// The same role always means the same thing. Neutral card and navigation
// surfaces provide the hierarchy. Keep actions distinct from warning and error
// states and use a separate hue for review and mentions.
function _palette(id, name, base, density, p) {
    var dark = base === "dark";
    var accentSoft = (dark ? "#26" : "#1a") + p.accent.slice(1);
    var on = dark ? p.bg : "#ffffff";
    return { id: id, name: name, base: base, contrast: density, builtin: true, colors: {
        bg: p.bg, bg2: p.nav, panel: p.panel, panel2: p.panel2, panel3: p.panel3,
        border: p.border, borderStrong: p.line,
        text: p.text, textMuted: p.muted, textDim: p.dim,
        textOnAccent: on, textOnDanger: on, textOnBadge: on,
        accent: p.accent, accentStrong: p.strong, accentSoft: accentSoft, knob: dark ? p.text : "#ffffff",
        danger: p.red, warning: p.amber, success: p.green, info: p.blue,
        toastBg: p.panel, toastBorder: p.line, toastText: p.text,
        scrim: dark ? "#9e05070d" : "#550d1728",
        p0: p.red, p1: p.amber, p2: p.muted, p3: p.dim,
        stBacklog: p.dim, stTodo: p.muted, stProg: p.accent, stHalf: p.blue,
        stBlocked: p.red, stReview: p.violet, stDone: p.green,
        mStandup: p.blue, mOneone: p.violet, mSync: p.teal, mFocus: p.accent, nowLine: p.red,
        synKeyword: p.violet, synString: p.green, synNumber: p.amber, synComment: p.dim,
        synType: p.teal, synBuiltin: p.blue, codeBg: p.code, code: p.muted,
        mention: p.violet, ticket: p.reference || p.accent, tag: p.teal, math: p.amber, heading: p.text,
        highlightBg: p.highlight, mdLink: p.blue, link: p.blue, mdCode: p.text, mdCodeBg: p.code,
        mdMention: p.violet, mdTicket: p.reference || p.accent, mdTag: p.teal, mdMath: p.amber, mdHighlight: p.highlight,
        card: p.card, cardHover: p.hover, nav: p.nav, meetingBg: p.meeting
    }};
}

// Midnight navy, cool blue focus and restrained cyan for secondary actions.
var DEEPWATER = _palette("deepwater", "Deepwater", "dark", "high", {
    bg: "#101824", nav: "#0d141e", panel: "#172333", panel2: "#1d2b3c", panel3: "#243448",
    card: "#182333", hover: "#213247", code: "#0d151f", meeting: "#172e48",
    border: "#29394c", line: "#41556e", text: "#ebf2fc", muted: "#bfcede", dim: "#9dadc3",
    accent: "#8ebeff", strong: "#b2d3ff", red: "#ff9087", amber: "#f5bd72", green: "#7cd9ad",
    blue: "#92c7ff", teal: "#6ddad8", violet: "#cdadff", highlight: "#42578dda"
});

// Warm graphite, soft apricot and a muted rose. Designed for evening work.
var EMBER = _palette("ember", "Ember", "dark", "low", {
    bg: "#261f20", nav: "#211b1c", panel: "#302729", panel2: "#372e2f", panel3: "#413536",
    card: "#31272a", hover: "#403436", code: "#211b1c", meeting: "#3d302b",
    border: "#46393b", line: "#635052", text: "#e5d7cf", muted: "#d0bdb5", dim: "#bdaba2",
    accent: "#ffb783", strong: "#ffd1aa", red: "#ff938d", amber: "#f1c96e", green: "#a6d69e",
    blue: "#a4cafa", teal: "#8cd8cd", violet: "#eab2d3", highlight: "#4aaf6644"
});

// Near black, mint focus. Only selected surfaces receive the saturated ink.
var AURORA = _palette("aurora", "Aurora", "dark", "high", {
    bg: "#060d0e", nav: "#091112", panel: "#101c1d", panel2: "#172526", panel3: "#1e3031",
    card: "#0f191b", hover: "#192b2d", code: "#091314", meeting: "#11302c",
    border: "#213637", line: "#385354", text: "#e3f6f0", muted: "#b9d1cc", dim: "#93afa9",
    accent: "#66e3bf", strong: "#9cf5db", red: "#ff8e97", amber: "#ffc179", green: "#96df8a",
    blue: "#8fc7ff", teal: "#6fe0e8", violet: "#c5afff", highlight: "#4239b8a2"
});

// Warm black and muted carmine. Errors use coral to stand apart from the accent.
var ORCHID = _palette("orchid", "Orchid", "dark", "high", {
    bg: "#110f11", nav: "#0c0b0d", panel: "#1c181b", panel2: "#251e22", panel3: "#30262b",
    card: "#1c181b", hover: "#2c2126", code: "#0e0c0e", meeting: "#331e25",
    border: "#382c31", line: "#57434b", text: "#eee6e7", muted: "#cebec2", dim: "#af9ea4",
    accent: "#f47079", strong: "#ff9399", reference: "#ea9da5", red: "#ffa281", amber: "#eac071", green: "#91ceaa",
    blue: "#9cbde2", teal: "#82c9c6", violet: "#cfabe0", highlight: "#52bd3a50"
});

// Cool paper, a mineral blue frame and the light wordmark's lavender bar.
var PORCELAIN = _palette("porcelain", "Porcelain", "light", "high", {
    bg: "#f3f6fb", nav: "#e9eef6", panel: "#ffffff", panel2: "#edf2fa", panel3: "#e0e8f4",
    card: "#ffffff", hover: "#f9fbff", code: "#ebf0f7", meeting: "#e2ebff",
    border: "#d5ddea", line: "#a8b7ce", text: "#18243b", muted: "#384a63", dim: "#53637b",
    accent: _LIGHT_BASE.colors.accent, strong: _LIGHT_BASE.colors.accentStrong,
    red: "#ac2f46", amber: "#87470c", green: "#21633d",
    blue: "#1e54a5", teal: "#026268", violet: "#773c9f", highlight: "#5fffce58"
});

// Cream ground, forest green actions and fig accents. Avoid pure white panels.
var LINEN = _palette("linen", "Linen", "light", "low", {
    bg: "#f5f1e7", nav: "#ebe7db", panel: "#fcfaf3", panel2: "#efebdf", panel3: "#e4e0d1",
    card: "#fffdf6", hover: "#f8f6ea", code: "#ede9db", meeting: "#deebde",
    border: "#dad5c6", line: "#b8b2a1", text: "#2a362f", muted: "#455047", dim: "#5a6259",
    accent: "#23604e", strong: "#104435", red: "#a12f35", amber: "#804307", green: "#306037",
    blue: "#23558b", teal: "#0d5f60", violet: "#813e71", highlight: "#66edc563"
});

var PRESETS = [HEAP_INK, DEEPWATER, EMBER, AURORA, ORCHID, PORCELAIN, LINEN];
var DEFAULT_DARK = "heap-ink";
var DEFAULT_LIGHT = "porcelain";

// Old slot IDs resolve straight to the closest current palette. A custom
// theme, including one previously saved under a retired ID, always wins.
var RETIRED = {
    "heap-dark": "heap-ink", "tabless-blue": "deepwater", "heap-light": "porcelain",
    "tokyo-night": "deepwater", "paper-warm": "linen", "alabaster-mono": "linen",
    "oled-pitch": "aurora", "obsidian-amber": "ember", "carbon-emerald": "aurora",
    "noir-rose": "orchid", "gruvbox-warm": "ember", "everforest-dark": "aurora",
    "catppuccin-mocha": "ember", "nord-frost": "deepwater", "catppuccin-latte": "linen",
    "nord-snow": "porcelain", "crimson": "orchid", "graphite": "heap-ink",
    "ochre": "ember", "fjord": "deepwater", "dusk": "ember", "minimal-dark": "heap-ink",
    "minimal-light": "porcelain", "ash": "heap-ink", "stone": "ember", "slate": "deepwater",
    "sage": "aurora", "muted-mauve": "ember", "moss-mono": "aurora", "nocturne": "deepwater"
};

var _HEX = /^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/;

function isHex(s) {
    return typeof s === "string" && _HEX.test(s);
}

function isToken(key) {
    for (var i = 0; i < TOKENS.length; i++)
        if (TOKENS[i].key === key) return true;
    return false;
}

function builtin(id) {
    for (var i = 0; i < PRESETS.length; i++)
        if (PRESETS[i].id === id) return PRESETS[i];
    return null;
}

// The custom themes as a real array. The list travels through `var`
// properties and signal arguments; under Qt 6.12 every custom theme vanished
// from the picker and the active slot fell back to the default, most likely
// because the list arrived as a sequence object that Array.isArray rejects.
// Anything with a length is taken as the list.
function list(x) {
    if (Array.isArray(x)) return x;
    if (x && typeof x === "object" && typeof x.length === "number") return Array.prototype.slice.call(x);
    return [];
}

function _custom(id, customThemes) {
    customThemes = list(customThemes);
    for (var i = 0; i < customThemes.length; i++) {
        var t = customThemes[i];
        if (t && t.id === id) return t;
    }
    return null;
}

// Describe a palette to assistive technology. A built-in says so; a custom theme takes its
// source's group while it has one, else is measured: body text under 13:1 on
// the ground reads as low contrast.
function category(t, customThemes) {
    var seen = {};
    while (t && t.contrast !== "high" && t.contrast !== "low" && t.from && !seen[t.from]) {
        seen[t.from] = true;
        var from = builtin(t.from) || _custom(t.from, customThemes) || builtin(RETIRED[t.from]);
        if (!from) break;
        t = from;
    }
    if (!t) return "high";
    if (t.contrast === "high" || t.contrast === "low") return t.contrast;
    var c = t.colors || {};
    if (!isHex(c.text) || !isHex(c.bg)) return "high";
    return contrast(c.text, c.bg) >= 13 ? "high" : "low";
}

// Every theme the user can pick: built-ins first, then their own.
function all(customThemes) {
    var out = PRESETS.slice();
    var customs = list(customThemes);
    for (var i = 0; i < customs.length; i++) {
        var t = customs[i];
        if (t && typeof t.id === "string" && !builtin(t.id)) out.push(t);
    }
    return out;
}

// The theme `id` names, with every token filled in. A custom theme is laid
// over the built-in of its base, so a theme saved before a token existed, or
// one with a broken value, still paints that token instead of leaving it
// black. A retired built-in resolves to its replacement (RETIRED); any other
// unknown id falls back to the slot's default.
function resolve(id, customThemes, slot) {
    var fallback = builtin(slot === "light" ? DEFAULT_LIGHT : DEFAULT_DARK);
    var t = builtin(id) || _custom(id, customThemes) || builtin(RETIRED[id]);
    if (!t) return fallback;
    var base = t.base === "light" ? _LIGHT_BASE : _DARK_BASE;
    var colors = {};
    for (var i = 0; i < TOKENS.length; i++) {
        var k = TOKENS[i].key;
        var v = t.colors ? t.colors[k] : undefined;
        colors[k] = isHex(v) ? v : base.colors[k];
    }
    // Keep an omitted surface undefined so Theme can derive it.
    for (var j = 0; j < EXTRA_KEYS.length; j++) {
        var x = t.colors ? t.colors[EXTRA_KEYS[j]] : undefined;
        if (isHex(x)) colors[EXTRA_KEYS[j]] = x;
    }
    return { id: t.id, name: t.name || t.id, nameKey: t.nameKey || "", base: base.base, builtin: !!t.builtin, colors: colors };
}

// A theme from outside (pasted JSON) cut down to what resolve() accepts:
// known tokens with valid hex values. Returns null when nothing usable is
// left, so the caller can say so instead of adding an empty theme.
function validateTheme(obj) {
    if (!obj || typeof obj !== "object") return null;
    var src = obj.colors && typeof obj.colors === "object" ? obj.colors : obj;
    var colors = {};
    var n = 0;
    for (var i = 0; i < TOKENS.length; i++) {
        var k = TOKENS[i].key;
        if (isHex(src[k])) { colors[k] = src[k].toLowerCase(); n++; }
    }
    // exportJson includes the card, navigation and meeting colours even
    // though the editor only lists the main tokens.
    for (var j = 0; j < EXTRA_KEYS.length; j++) {
        var extra = EXTRA_KEYS[j];
        if (isHex(src[extra])) { colors[extra] = src[extra].toLowerCase(); n++; }
    }
    if (n === 0) return null;
    var name = typeof obj.name === "string" && obj.name.trim().length ? obj.name.trim().slice(0, 60) : "";
    return { name: name, base: obj.base === "light" ? "light" : "dark", colors: colors };
}

// A fresh id no existing custom theme uses.
function newId(customThemes) {
    var n = 1;
    while (_custom("custom-" + n, customThemes)) n++;
    return "custom-" + n;
}

// `name`, or "name (2)", "name (3)"… when a theme in the picker already
// has it, so a copy, an import or a kept theme never shares a name with
// another one (APP-127).
function uniqueName(name, customThemes) {
    var taken = {};
    var list = all(customThemes);
    for (var i = 0; i < list.length; i++)
        if (list[i] && typeof list[i].name === "string") taken[list[i].name.toLowerCase()] = true;
    if (!taken[name.toLowerCase()]) return name;
    var n = 2;
    while (taken[(name + " (" + n + ")").toLowerCase()]) n++;
    return name + " (" + n + ")";
}

// Do not turn old defaults into extra cards. A saved user palette keeps
// its exact colors, name, id and source. migrate only unmodified built-ins.
function adoptRetired(appearance) {
    if (!appearance || typeof appearance !== "object") return null;
    var customs = list(appearance.customThemes);
    var next = null;
    var slots = ["darkPreset", "lightPreset"];
    for (var i = 0; i < slots.length; i++) {
        var key = slots[i];
        var id = appearance[key];
        if (typeof id !== "string" || !builtin(RETIRED[id]) || _custom(id, customs)) continue;
        if (!next) next = Object.assign({}, appearance);
        next[key] = RETIRED[id];
    }
    return next;
}

// What export writes: the full resolved palette, so the JSON is complete
// even for a custom theme that relied on its base for some tokens.
function exportJson(id, customThemes, slot) {
    var t = resolve(id, customThemes, slot);
    return JSON.stringify({ name: t.name, base: t.base, colors: t.colors }, null, 2);
}

// ── Soft contrast ───────────────────────────────────────────────────────
// Settings → Appearance → Contrast → Soft, over any theme: borders fade to
// hairlines, the raised panels close in on the panel, and every coloured
// token loses a third of its saturation, so colour still tells things apart
// but nothing shouts. Text is left alone — its contrast is what keeps the
// app readable, and textDim stays at WCAG AA.

function _parse(s) {
    var h = s.charAt(0) === "#" ? s.slice(1) : s;
    var a = 255;
    if (h.length === 8) { a = parseInt(h.slice(0, 2), 16); h = h.slice(2); }
    return { a: a, r: parseInt(h.slice(0, 2), 16), g: parseInt(h.slice(2, 4), 16), b: parseInt(h.slice(4, 6), 16) };
}

function _fmt(c) {
    function h2(n) { n = Math.max(0, Math.min(255, Math.round(n))); return (n < 16 ? "0" : "") + n.toString(16); }
    return "#" + (c.a < 255 ? h2(c.a) : "") + h2(c.r) + h2(c.g) + h2(c.b);
}

// Toward `to` by t, alpha included.
function mix(from, to, t) {
    var a = _parse(from), b = _parse(to);
    return _fmt({ a: a.a + (b.a - a.a) * t, r: a.r + (b.r - a.r) * t,
                  g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t });
}

// Scale HSL saturation by k, keeping hue, lightness and alpha.
function desaturate(s, k) {
    var c = _parse(s);
    var r = c.r / 255, g = c.g / 255, b = c.b / 255;
    var max = Math.max(r, g, b), min = Math.min(r, g, b);
    var l = (max + min) / 2, d = max - min;
    if (d === 0) return s;
    var sat = d / (1 - Math.abs(2 * l - 1));
    var h;
    if (max === r) h = ((g - b) / d) % 6;
    else if (max === g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;
    h *= 60;
    // JS `%` keeps the sign: magenta (#ff00ff) came out at -60°, fell into the
    // red branch below and softened to #d2002d.
    if (h < 0) h += 360;
    sat *= k;
    var C = (1 - Math.abs(2 * l - 1)) * sat, X = C * (1 - Math.abs((h / 60) % 2 - 1)), m = l - C / 2;
    var rgb = h < 60 ? [C, X, 0] : h < 120 ? [X, C, 0] : h < 180 ? [0, C, X]
            : h < 240 ? [0, X, C] : h < 300 ? [X, 0, C] : [C, 0, X];
    return _fmt({ a: c.a, r: (rgb[0] + m) * 255, g: (rgb[1] + m) * 255, b: (rgb[2] + m) * 255 });
}

function _scaleAlpha(s, k) {
    var c = _parse(s);
    c.a = c.a * k;
    return _fmt(c);
}

// Tokens that carry a colour for meaning, not structure.
var _COLOURED = ["accent", "accentStrong", "danger", "warning", "success", "info",
                 "p0", "p1", "p2", "p3",
                 "stBacklog", "stTodo", "stProg", "stHalf", "stBlocked", "stReview", "stDone",
                 "mStandup", "mOneone", "mSync", "mFocus", "nowLine",
                 "synKeyword", "synString", "synNumber", "synType", "synBuiltin",
                 "code", "mention", "ticket", "tag", "math", "heading",
                 "mdLink", "link", "mdMention", "mdTicket", "mdTag", "mdMath"];

// Closer to `bg` by t. A translucent colour already lets the surface through,
// so it fades by alpha; mixing it with an opaque colour would raise it.
function _fade(s, bg, t) {
    return _parse(s).a < 255 ? _scaleAlpha(s, 1 - t) : mix(s, bg, t);
}

// ── Lightness (CIE L*) ──────────────────────────────────────────────────

function _lin(v) { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }
function _gam(v) { v = v <= 0.0031308 ? 12.92 * v : 1.055 * Math.pow(v, 1 / 2.4) - 0.055; return v * 255; }

// CIE L* (0..100) of an opaque colour.
function lightness(s) {
    var c = _parse(s);
    var y = 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);
    return y > 216 / 24389 ? 116 * Math.cbrt(y) - 16 : y * 24389 / 27;
}

// `s` with its L* moved by dL, hue and chroma kept (scaling linear RGB by
// the luminance ratio keeps the chromaticity). How far a surface sits
// above the ground is a difference in L*, not in hex.
function lift(s, dL) {
    var c = _parse(s);
    var l0 = lightness(s);
    var l1 = Math.max(0, Math.min(100, l0 + dL));
    function y(l) { return l > 8 ? Math.pow((l + 16) / 116, 3) : l * 27 / 24389; }
    var y0 = y(l0), y1 = y(l1);
    var r = _lin(c.r), g = _lin(c.g), b = _lin(c.b);
    if (y0 <= 0) { r = g = b = y1; }
    else { var k = y1 / y0; r *= k; g *= k; b *= k; }
    return _fmt({ a: c.a, r: _gam(Math.min(1, r)), g: _gam(Math.min(1, g)), b: _gam(Math.min(1, b)) });
}

// ── Contrast (WCAG 2.x) ─────────────────────────────────────────────────

// A colour laid over an opaque surface, as the eye sees it.
function _over(fg, bg) {
    var f = _parse(fg), b = _parse(bg), a = f.a / 255;
    return { a: 255, r: f.r * a + b.r * (1 - a), g: f.g * a + b.g * (1 - a), b: f.b * a + b.b * (1 - a) };
}

function _lum(c) {
    function ch(v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

// Contrast ratio of `fg` drawn on `bg` (both "#rrggbb" / "#aarrggbb"; a
// translucent bg is taken over black, a translucent fg over bg).
function contrast(fg, bg) {
    var b = _over(bg, "#000000");
    var f = _over(fg, _fmt(b));
    var la = _lum(f), lb = _lum(b);
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

function _minContrast(fg, surfaces) {
    var m = Infinity;
    for (var i = 0; i < surfaces.length; i++) m = Math.min(m, contrast(fg, surfaces[i]));
    return m;
}

// `fg`, moved toward white on a dark surface or black on a light one just
// far enough to reach `min` against every surface. A colour that already
// passes comes back unchanged, so this only ever repairs.
function ensureContrast(fg, surfaces, min) {
    if (!surfaces.length || _minContrast(fg, surfaces) >= min) return fg;
    var darkSurface = _lum(_over(surfaces[0], "#000000")) < 0.18;
    var target = darkSurface ? "#ffffff" : "#000000";
    var solid = _fmt(_over(fg, surfaces[0]));
    for (var t = 0.05; t <= 1.0001; t += 0.05) {
        var c = mix(solid, target, t);
        if (_minContrast(c, surfaces) >= min) return c;
    }
    return target;
}

// Tokens drawn as text on bg / panel / panel2, which WCAG AA holds to 4.5:1.
var TEXT_ROLES = ["textMuted", "textDim", "p0", "p1", "p2", "p3",
                  "danger", "warning", "success", "info", "accentStrong", "heading",
                  "mention", "ticket", "tag", "math",
                  "mdLink", "mdMention", "mdTicket", "mdTag", "mdMath"];
// Tokens drawn as text on codeBg.
var CODE_ROLES = ["synKeyword", "synString", "synNumber", "synComment", "synType", "synBuiltin", "code"];

// Every text-role token of `colors` brought up to AA where it falls short.
// panel3 is a surface too: it is the highlighted menu / palette row
// (Theme.rowHighlight) and hover fills, and textDim, P3 and headings sat at
// 4.1–4.4:1 on it in every dark theme.
function ensureTextContrast(colors) {
    var c = {};
    for (var k in colors) c[k] = colors[k];
    var surf = [colors.bg, _fmt(_over(colors.panel, colors.bg)), _fmt(_over(colors.panel2, colors.bg)),
                _fmt(_over(colors.panel3, colors.bg))];
    for (var i = 0; i < TEXT_ROLES.length; i++)
        c[TEXT_ROLES[i]] = ensureContrast(colors[TEXT_ROLES[i]], surf, 4.5);
    var code = [_fmt(_over(colors.codeBg, colors.bg))];
    for (var j = 0; j < CODE_ROLES.length; j++)
        c[CODE_ROLES[j]] = ensureContrast(colors[CODE_ROLES[j]], code, 4.5);
    return c;
}

// The theme's own label colour for `fill` while it reads at AA there, else
// black or white, whichever reads better.
function _labelOn(fill, bg, pref) {
    var f = _fmt(_over(fill, bg));
    if (contrast(pref, f) >= 4.5) return pref;
    return contrast("#000000", f) >= contrast("#ffffff", f) ? "#000000" : "#ffffff";
}

function soften(colors) {
    var c = {};
    for (var k in colors) c[k] = colors[k];
    c.border = _fade(colors.border, colors.bg, 0.5);
    c.borderStrong = _fade(colors.borderStrong, colors.bg, 0.4);
    c.toastBorder = _fade(colors.toastBorder, colors.toastBg, 0.5);
    c.panel2 = _fade(colors.panel2, colors.panel, 0.4);
    c.panel3 = _fade(colors.panel3, colors.panel, 0.3);
    c.accentSoft = _scaleAlpha(colors.accentSoft, 0.7);
    c.highlightBg = _scaleAlpha(colors.highlightBg, 0.7);
    c.mdHighlight = _scaleAlpha(colors.mdHighlight, 0.7);
    c.scrim = _scaleAlpha(colors.scrim, 0.8);
    for (var i = 0; i < _COLOURED.length; i++)
        c[_COLOURED[i]] = desaturate(colors[_COLOURED[i]], 0.65);
    // Losing saturation moves luminance too; a softened P1 or link must still
    // read at AA on the panels it sits on, and a button label on its fill
    // (heap. light's softened accent left textOnAccent at 3.9:1).
    c.textOnAccent = _labelOn(c.accent, c.bg, colors.textOnAccent);
    c.textOnDanger = _labelOn(c.danger, c.bg, colors.textOnDanger);
    return ensureTextContrast(c);
}
