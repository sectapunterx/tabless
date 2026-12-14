.pragma library

// Workspace Studio schema, built-in presets, widget catalog and safe normalizer.
// No `??` operator (Qt 6.9 qmlcachegen singleton guard, same as ThemePresets.js).

var DEFAULT_SECTION_IDS = ["today", "tasks", "notes", "calendar", "docs"];

var ICONS = [
    "today", "list", "pen", "calendar", "doc",
    "columns", "bolt", "flag", "branch", "timer",
    "clock", "sun", "archive", "person", "search"
];

var CARD_FIELD_KEYS = [
    "key", "priority", "due", "timer", "desc",
    "checklist", "nextStep", "branchPr", "labels", "marks"
];

var LIST_COL_KEYS = ["key", "label", "priority", "date"];

var WIDGET_CATALOG = [
    { type: "statusColumn", w: 4, h: 6, titleKey: "ws.widget.statusColumn", descKey: "ws.widget.statusColumn.desc", defaultConfig: { statusId: "prog", title: "" } },
    { type: "dayPlan",      w: 6, h: 6, titleKey: "ws.widget.dayPlan",      descKey: "ws.widget.dayPlan.desc",      defaultConfig: { title: "" } },
    { type: "inProgress",   w: 4, h: 4, titleKey: "ws.widget.inProgress",   descKey: "ws.widget.inProgress.desc",   defaultConfig: {} },
    { type: "deadlines",    w: 4, h: 4, titleKey: "ws.widget.deadlines",    descKey: "ws.widget.deadlines.desc",    defaultConfig: {} },
    { type: "queryList",    w: 6, h: 4, titleKey: "ws.widget.queryList",    descKey: "ws.widget.queryList.desc",    defaultConfig: { query: "is:open priority:p0,p1", title: "" } },
    { type: "scratchpad",   w: 4, h: 4, titleKey: "ws.widget.scratchpad",   descKey: "ws.widget.scratchpad.desc",   defaultConfig: {} },
    { type: "note",         w: 6, h: 5, titleKey: "ws.widget.note",         descKey: "ws.widget.note.desc",         defaultConfig: { noteId: "" } },
    { type: "waits",        w: 4, h: 4, titleKey: "ws.widget.waits",        descKey: "ws.widget.waits.desc",        defaultConfig: {} },
    { type: "people",       w: 4, h: 3, titleKey: "ws.widget.people",       descKey: "ws.widget.people.desc",       defaultConfig: {} },
    { type: "pulse",        w: 4, h: 3, titleKey: "ws.widget.pulse",        descKey: "ws.widget.pulse.desc",        defaultConfig: {} },
    { type: "banner",       w: 6, h: 2, titleKey: "ws.widget.banner",       descKey: "ws.widget.banner.desc",       defaultConfig: { heading: "Focus", body: "" } }
];

function cloneObj(o) {
    return JSON.parse(JSON.stringify(o));
}

function defaultConfig() {
    return {
        version: 1,
        shell: {
            sidebarPosition: "left",
            cornerStyle: "normal",
            surfaceStyle: "filled",
            bgImage: "",
            bgBlurImage: "",
            bgBlur: true,
            bgOpacity: 0.35,
            bgDim: 0.45,
            bgRev: 0
        },
        sidebar: {
            sections: [
                { id: "today",    visible: true, label: "", icon: "" },
                { id: "tasks",    visible: true, label: "", icon: "" },
                { id: "notes",    visible: true, label: "", icon: "" },
                { id: "calendar", visible: true, label: "", icon: "" },
                { id: "docs",     visible: true, label: "", icon: "" }
            ],
            blocks: {
                newTask: true,
                timer: true,
                views: true,
                waits: true,
                pings: true
            }
        },
        today: {
            layout: "split",
            showTimeline: true,
            widgets: [
                { id: "inProgress", visible: true },
                { id: "deadlines",  visible: true },
                { id: "people",     visible: true },
                { id: "undated",    visible: true },
                { id: "scratchpad", visible: false },
                { id: "waits",      visible: false },
                { id: "pulse",      visible: false }
            ]
        },
        tasks: {
            showPresets: true,
            cardFields: {
                key: true,
                priority: true,
                due: true,
                timer: true,
                desc: true,
                checklist: true,
                nextStep: true,
                branchPr: true,
                labels: true,
                marks: true
            },
            listCols: {
                key: true,
                label: true,
                priority: true,
                date: true
            }
        },
        customPages: []
    };
}

function _bool(v, defVal) {
    return v === undefined || v === null ? defVal : !!v;
}

function _str(v, defVal) {
    return typeof v === "string" ? v : defVal;
}

function _num(v, defVal, lo, hi) {
    const n = Number(v);
    if (v === undefined || v === null || !isFinite(n)) return defVal;
    return Math.max(lo, Math.min(hi, n));
}

function catalogEntry(type) {
    for (let i = 0; i < WIDGET_CATALOG.length; i++) {
        if (WIDGET_CATALOG[i].type === type) return WIDGET_CATALOG[i];
    }
    return WIDGET_CATALOG[0];
}

function normalizeWidget(raw, idx) {
    const type = _str(raw && raw.type, "banner");
    const cat = catalogEntry(type);
    const id = _str(raw && raw.id, "w_" + type + "_" + idx);
    const col = Math.round(_num(raw && raw.col, 0, 0, 11));
    const w = Math.round(_num(raw && raw.w, cat.w, 2, 12));
    const clampedCol = Math.min(col, Math.max(0, 12 - w));
    const row = Math.max(0, Math.round(_num(raw && raw.row, 0, 0, 100)));
    const h = Math.round(_num(raw && raw.h, cat.h, 2, 12));
    const cfg = Object.assign({}, cat.defaultConfig || {}, (raw && raw.config && typeof raw.config === "object") ? raw.config : {});
    return {
        id: id,
        type: cat.type,
        col: clampedCol,
        row: row,
        w: w,
        h: h,
        config: cfg
    };
}

function normalize(raw) {
    const def = defaultConfig();
    if (!raw || typeof raw !== "object") return def;

    const sh = raw.shell || ({});
    def.shell.sidebarPosition = sh.sidebarPosition === "right" ? "right" : "left";
    def.shell.cornerStyle = (sh.cornerStyle === "sharp" || sh.cornerStyle === "soft") ? sh.cornerStyle : "normal";
    def.shell.surfaceStyle = (sh.surfaceStyle === "outlined" || sh.surfaceStyle === "minimal") ? sh.surfaceStyle : "filled";
    def.shell.bgImage = _str(sh.bgImage, "");
    def.shell.bgBlurImage = _str(sh.bgBlurImage, "");
    def.shell.bgBlur = _bool(sh.bgBlur, true);
    def.shell.bgOpacity = _num(sh.bgOpacity, 0.35, 0.05, 1.0);
    def.shell.bgDim = _num(sh.bgDim, 0.45, 0.0, 0.9);
    def.shell.bgRev = Math.round(_num(sh.bgRev, 0, 0, 9999999999999));

    const sb = raw.sidebar || ({});
    if (Array.isArray(sb.sections)) {
        const seen = {};
        const normSecs = [];
        for (let i = 0; i < sb.sections.length; i++) {
            const s = sb.sections[i];
            if (!s || DEFAULT_SECTION_IDS.indexOf(s.id) < 0 || seen[s.id]) continue;
            seen[s.id] = true;
            normSecs.push({
                id: s.id,
                visible: _bool(s.visible, true),
                label: _str(s.label, ""),
                icon: _str(s.icon, "")
            });
        }
        for (let j = 0; j < DEFAULT_SECTION_IDS.length; j++) {
            const miss = DEFAULT_SECTION_IDS[j];
            if (!seen[miss]) normSecs.push({ id: miss, visible: true, label: "", icon: "" });
        }
        def.sidebar.sections = normSecs;
    }
    if (sb.blocks && typeof sb.blocks === "object") {
        for (const k in def.sidebar.blocks) {
            def.sidebar.blocks[k] = _bool(sb.blocks[k], def.sidebar.blocks[k]);
        }
    }

    const td = raw.today || ({});
    def.today.layout = (td.layout === "splitReversed" || td.layout === "single") ? td.layout : "split";
    def.today.showTimeline = _bool(td.showTimeline, true);
    if (Array.isArray(td.widgets)) {
        const defaultWidgetIds = def.today.widgets.map(x => x.id);
        const wSeen = {};
        const normW = [];
        for (let i = 0; i < td.widgets.length; i++) {
            const w = td.widgets[i];
            if (!w || defaultWidgetIds.indexOf(w.id) < 0 || wSeen[w.id]) continue;
            wSeen[w.id] = true;
            normW.push({ id: w.id, visible: _bool(w.visible, false) });
        }
        for (let j = 0; j < def.today.widgets.length; j++) {
            const dw = def.today.widgets[j];
            if (!wSeen[dw.id]) normW.push({ id: dw.id, visible: dw.visible });
        }
        def.today.widgets = normW;
    }

    const tk = raw.tasks || ({});
    def.tasks.showPresets = _bool(tk.showPresets, true);
    if (tk.cardFields && typeof tk.cardFields === "object") {
        for (let i = 0; i < CARD_FIELD_KEYS.length; i++) {
            const k = CARD_FIELD_KEYS[i];
            def.tasks.cardFields[k] = _bool(tk.cardFields[k], true);
        }
    }
    if (tk.listCols && typeof tk.listCols === "object") {
        for (let i = 0; i < LIST_COL_KEYS.length; i++) {
            const k = LIST_COL_KEYS[i];
            def.tasks.listCols[k] = _bool(tk.listCols[k], true);
        }
    }

    if (Array.isArray(raw.customPages)) {
        const pSeen = {};
        for (let i = 0; i < raw.customPages.length; i++) {
            const p = raw.customPages[i];
            if (!p || typeof p !== "object") continue;
            const pid = _str(p.id, "page_" + (i + 1)).replace(/[^A-Za-z0-9_-]/g, "_");
            if (!pid.length || pSeen[pid]) continue;
            pSeen[pid] = true;
            const ws = [];
            if (Array.isArray(p.widgets)) {
                for (let j = 0; j < p.widgets.length; j++) {
                    if (p.widgets[j] && typeof p.widgets[j] === "object") {
                        ws.push(normalizeWidget(p.widgets[j], j + 1));
                    }
                }
            }
            def.customPages.push({
                id: pid,
                title: _str(p.title, "Screen"),
                icon: ICONS.indexOf(_str(p.icon, "columns")) >= 0 ? _str(p.icon, "columns") : "columns",
                widgets: ws
            });
        }
    }

    return def;
}

function dashboardStarterWidgets(ru) {
    return [
        { id: "w_prog", type: "statusColumn", col: 0, row: 0, w: 4, h: 7, config: { statusId: "prog", title: "" } },
        { id: "w_day",  type: "dayPlan",      col: 4, row: 0, w: 5, h: 7, config: { title: "" } },
        { id: "w_due",  type: "deadlines",    col: 9, row: 0, w: 3, h: 4, config: {} },
        { id: "w_note", type: "scratchpad",   col: 9, row: 4, w: 3, h: 3, config: {} }
    ];
}

function buildPreset(presetId, ru) {
    const cfg = defaultConfig();
    if (presetId === "zen") {
        cfg.shell.cornerStyle = "soft";
        cfg.shell.surfaceStyle = "minimal";
        cfg.sidebar.sections = [
            { id: "today",    visible: true,  label: "", icon: "" },
            { id: "notes",    visible: true,  label: "", icon: "" },
            { id: "tasks",    visible: true,  label: "", icon: "" },
            { id: "calendar", visible: false, label: "", icon: "" },
            { id: "docs",     visible: false, label: "", icon: "" }
        ];
        cfg.sidebar.blocks = { newTask: true, timer: true, views: false, waits: false, pings: false };
        cfg.today.layout = "split";
        cfg.today.widgets = [
            { id: "inProgress", visible: true },
            { id: "deadlines",  visible: true },
            { id: "people",     visible: false },
            { id: "undated",    visible: false },
            { id: "scratchpad", visible: true },
            { id: "waits",      visible: false },
            { id: "pulse",      visible: false }
        ];
        cfg.tasks.showPresets = false;
        cfg.tasks.cardFields.desc = false;
        cfg.tasks.cardFields.labels = false;
        cfg.tasks.cardFields.marks = false;
        return cfg;
    }
    if (presetId === "ide") {
        cfg.shell.cornerStyle = "sharp";
        cfg.today.layout = "single";
        cfg.today.widgets = [
            { id: "inProgress", visible: true },
            { id: "scratchpad", visible: true },
            { id: "deadlines",  visible: true },
            { id: "people",     visible: false },
            { id: "undated",    visible: false },
            { id: "waits",      visible: false },
            { id: "pulse",      visible: false }
        ];
        cfg.sidebar.blocks.views = false;
        cfg.tasks.listCols.label = false;
        return cfg;
    }
    if (presetId === "lead") {
        cfg.today.widgets = [
            { id: "inProgress", visible: true },
            { id: "waits",      visible: true },
            { id: "people",     visible: true },
            { id: "deadlines",  visible: true },
            { id: "pulse",      visible: true },
            { id: "undated",    visible: false },
            { id: "scratchpad", visible: false }
        ];
        return cfg;
    }
    if (presetId === "dashboard") {
        cfg.customPages = [{
            id: "focus-desk",
            title: ru ? "Рабочий пульт" : "Focus Desk",
            icon: "bolt",
            widgets: dashboardStarterWidgets(ru)
        }];
        return cfg;
    }
    return cfg;
}

var PRESETS = [
    { id: "default",   titleKey: "ws.preset.default",   descKey: "ws.preset.default.desc" },
    { id: "dashboard", titleKey: "ws.preset.dashboard", descKey: "ws.preset.dashboard.desc" },
    { id: "zen",       titleKey: "ws.preset.zen",       descKey: "ws.preset.zen.desc" },
    { id: "ide",       titleKey: "ws.preset.ide",       descKey: "ws.preset.ide.desc" },
    { id: "lead",      titleKey: "ws.preset.lead",      descKey: "ws.preset.lead.desc" }
];
