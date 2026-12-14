.pragma library

// Workspace Studio schema, built-in presets, 23-element categorized catalog and safe normalizer.
// No `??` operator (Qt 6.9 qmlcachegen singleton guard, same as ThemePresets.js).

var DEFAULT_SECTION_IDS = ["today", "tasks", "notes", "calendar", "docs"];

var ICONS = [
    "today", "list", "pen", "calendar", "doc",
    "columns", "bolt", "flag", "branch", "timer",
    "clock", "sun", "archive", "person", "search"
];

var ELEMENT_ICONS = [
    "", "columns", "list", "today", "clock", "timer", "progress",
    "flag", "branch", "pen", "doc", "person", "bolt", "calendar",
    "link", "plus", "bell", "sun"
];

var CARD_FIELD_KEYS = [
    "key", "priority", "due", "timer", "desc",
    "checklist", "nextStep", "branchPr", "labels", "marks"
];

var LIST_COL_KEYS = ["key", "label", "priority", "date"];

var ACCENT_SWATCHES = [
    "", "#6366f1", "#8b5cf6", "#3b82f6", "#06b6d4",
    "#10b981", "#f59e0b", "#ef4444", "#ec4899", "#f8fafc", "#18181b"
];

var WIDGET_CATEGORIES = [
    { id: "all",     titleKey: "ws.cat.all",     icon: "columns" },
    { id: "tasks",   titleKey: "ws.cat.tasks",   icon: "list" },
    { id: "time",    titleKey: "ws.cat.time",    icon: "clock" },
    { id: "metrics", titleKey: "ws.cat.metrics", icon: "progress" },
    { id: "notes",   titleKey: "ws.cat.notes",   icon: "pen" },
    { id: "actions", titleKey: "ws.cat.actions", icon: "bolt" },
    { id: "decor",   titleKey: "ws.cat.decor",   icon: "sun" }
];

var DEFAULT_WIDGET_STYLE = {
    surface: "theme",       // "theme" | "filled" | "glass" | "outlined" | "transparent"
    opacity: 1.0,           // 0.0 .. 1.0
    accentColor: "",        // "" or "#rrggbb"
    accentBar: false,       // subtle left accent stripe
    radiusMode: "theme",    // "theme" | "sharp" | "normal" | "soft" | "pill"
    paddingMode: "normal",  // "compact" | "normal" | "spacious"
    textScale: "md",        // "sm" | "md" | "lg" | "xl"
    showHeader: true,
    title: "",
    icon: "",
    locked: false
};

var WIDGET_CATALOG = [
    // ── Tasks ──
    { type: "statusColumn", category: "tasks", icon: "columns", w: 8, h: 10, titleKey: "ws.widget.statusColumn", descKey: "ws.widget.statusColumn.desc",
      defaultConfig: { statusId: "prog", title: "", sortBy: "manual", maxItems: 12, showKey: true, showPriority: true, showDue: true, showBranch: true, showChecklist: true, showQuickAdd: true } },
    { type: "queryList", category: "tasks", icon: "search", w: 10, h: 8, titleKey: "ws.widget.queryList", descKey: "ws.widget.queryList.desc",
      defaultConfig: { query: "is:open priority:p0,p1", title: "", sortBy: "priority", maxItems: 12, showKey: true, showPriority: true, showDue: true, showBranch: true } },
    { type: "miniBoard", category: "tasks", icon: "type-task", w: 16, h: 10, titleKey: "ws.widget.miniBoard", descKey: "ws.widget.miniBoard.desc",
      defaultConfig: { statuses: ["todo", "prog", "rev"], maxPerCol: 6 } },
    { type: "pinnedTask", category: "tasks", icon: "flag", w: 8, h: 5, titleKey: "ws.widget.pinnedTask", descKey: "ws.widget.pinnedTask.desc",
      defaultConfig: { taskId: "", showTimer: true, showChecklist: true, showBranch: true } },
    { type: "quickAdd", category: "tasks", icon: "plus", w: 8, h: 3, titleKey: "ws.widget.quickAdd", descKey: "ws.widget.quickAdd.desc",
      defaultConfig: { defaultStatus: "todo", defaultPriority: "", placeholder: "" } },
    { type: "inProgress", category: "tasks", icon: "bolt", w: 8, h: 7, titleKey: "ws.widget.inProgress", descKey: "ws.widget.inProgress.desc",
      defaultConfig: { maxItems: 10, showKey: true, showPriority: true, showDue: false } },
    { type: "deadlines", category: "tasks", icon: "bell", w: 8, h: 7, titleKey: "ws.widget.deadlines", descKey: "ws.widget.deadlines.desc",
      defaultConfig: { maxItems: 10, showKey: true, showDue: true } },

    // ── Time & Schedule ──
    { type: "dayPlan", category: "time", icon: "today", w: 10, h: 10, titleKey: "ws.widget.dayPlan", descKey: "ws.widget.dayPlan.desc",
      defaultConfig: { title: "", dayOffset: 0, showMeetings: true, showTasks: true, showFreeSlots: true } },
    { type: "clock", category: "time", icon: "clock", w: 6, h: 4, titleKey: "ws.widget.clock", descKey: "ws.widget.clock.desc",
      defaultConfig: { hour24: true, showSeconds: false, showDate: true, greeting: "", align: "left" } },
    { type: "focusTimer", category: "time", icon: "timer", w: 8, h: 5, titleKey: "ws.widget.focusTimer", descKey: "ws.widget.focusTimer.desc",
      defaultConfig: { showChecklist: true, showIdlePicker: true } },
    { type: "miniCalendar", category: "time", icon: "calendar", w: 10, h: 4, titleKey: "ws.widget.miniCalendar", descKey: "ws.widget.miniCalendar.desc",
      defaultConfig: { showDots: true, mondayFirst: true } },

    // ── Metrics & Code ──
    { type: "pulse", category: "metrics", icon: "type-epic", w: 10, h: 4, titleKey: "ws.widget.pulse", descKey: "ws.widget.pulse.desc",
      defaultConfig: { showProg: true, showOpen: true, showDone: true, showOverdue: false, showMins: true, layoutMode: "grid" } },
    { type: "progressRing", category: "metrics", icon: "progress", w: 6, h: 5, titleKey: "ws.widget.progressRing", descKey: "ws.widget.progressRing.desc",
      defaultConfig: { metric: "doneToday", target: 5, subtitle: "" } },
    { type: "gitStatus", category: "metrics", icon: "branch", w: 8, h: 4, titleKey: "ws.widget.gitStatus", descKey: "ws.widget.gitStatus.desc",
      defaultConfig: { showSyncBtn: true, showBranchCount: true } },

    // ── Notes & Comms ──
    { type: "scratchpad", category: "notes", icon: "pen", w: 8, h: 7, titleKey: "ws.widget.scratchpad", descKey: "ws.widget.scratchpad.desc",
      defaultConfig: { monoFont: true, showExtract: true } },
    { type: "note", category: "notes", icon: "doc", w: 10, h: 8, titleKey: "ws.widget.note", descKey: "ws.widget.note.desc",
      defaultConfig: { noteId: "", editable: false } },
    { type: "waits", category: "notes", icon: "clock", w: 8, h: 6, titleKey: "ws.widget.waits", descKey: "ws.widget.waits.desc",
      defaultConfig: { maxItems: 8, showAge: true } },
    { type: "people", category: "notes", icon: "person", w: 8, h: 6, titleKey: "ws.widget.people", descKey: "ws.widget.people.desc",
      defaultConfig: { filterMode: "todo", showWroteBtn: true } },

    // ── Actions ──
    { type: "actionButton", category: "actions", icon: "bolt", w: 5, h: 2, titleKey: "ws.widget.actionButton", descKey: "ws.widget.actionButton.desc",
      defaultConfig: { label: "", action: "task.new", target: "", buttonStyle: "primary" } },
    { type: "quickLinks", category: "actions", icon: "link", w: 8, h: 4, titleKey: "ws.widget.quickLinks", descKey: "ws.widget.quickLinks.desc",
      defaultConfig: { items: [{ label: "Today", target: "view:today" }, { label: "Board", target: "view:board" }, { label: "Notes", target: "view:notes" }] } },

    // ── Decor & Layout ──
    { type: "banner", category: "decor", icon: "type-story", w: 12, h: 3, titleKey: "ws.widget.banner", descKey: "ws.widget.banner.desc",
      defaultConfig: { heading: "Focus", body: "", align: "left" } },
    { type: "imageWidget", category: "decor", icon: "sun", w: 8, h: 6, titleKey: "ws.widget.imageWidget", descKey: "ws.widget.imageWidget.desc",
      defaultConfig: { imageUrl: "", fit: "cover", caption: "", circleFrame: false } },
    { type: "divider", category: "decor", icon: "columns", w: 12, h: 1, titleKey: "ws.widget.divider", descKey: "ws.widget.divider.desc",
      defaultConfig: { orientation: "horizontal", label: "", thickness: 1 } }
];

function cloneObj(o) {
    return JSON.parse(JSON.stringify(o));
}

function defaultConfig() {
    return {
        version: 2,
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

function normalizeStyle(rawStyle, legacyCfg) {
    const s = Object.assign({}, DEFAULT_WIDGET_STYLE, (rawStyle && typeof rawStyle === "object") ? rawStyle : {});
    if (["theme", "filled", "glass", "outlined", "transparent"].indexOf(s.surface) < 0) s.surface = "theme";
    s.opacity = _num(s.opacity, 1.0, 0.0, 1.0);
    s.accentColor = _str(s.accentColor, "");
    s.accentBar = _bool(s.accentBar, false);
    if (["theme", "sharp", "normal", "soft", "pill"].indexOf(s.radiusMode) < 0) s.radiusMode = "theme";
    if (["compact", "normal", "spacious"].indexOf(s.paddingMode) < 0) s.paddingMode = "normal";
    if (["sm", "md", "lg", "xl"].indexOf(s.textScale) < 0) s.textScale = "md";
    s.showHeader = _bool(s.showHeader, true);
    s.title = _str(s.title, (legacyCfg && typeof legacyCfg.title === "string") ? legacyCfg.title : "");
    s.icon = _str(s.icon, "");
    s.locked = _bool(s.locked, false);
    return s;
}

function normalizeWidget(raw, idx, gridCols) {
    const cols = gridCols === 12 ? 12 : 24;
    const type = _str(raw && raw.type, "banner");
    const cat = catalogEntry(type);
    const id = _str(raw && raw.id, "w_" + type + "_" + idx);
    const col = Math.round(_num(raw && raw.col, 0, 0, cols - 1));
    const minH = (cat.type === "divider" || cat.type === "actionButton" || cat.type === "banner") ? 1 : 2;
    const w = Math.round(_num(raw && raw.w, cat.w, 2, cols));
    const clampedCol = Math.min(col, Math.max(0, cols - w));
    const row = Math.max(0, Math.round(_num(raw && raw.row, 0, 0, 140)));
    const h = Math.round(_num(raw && raw.h, cat.h, minH, 24));
    const z = Math.round(_num(raw && raw.z, idx + 1, 1, 500));
    const cfg = cloneObj(cat.defaultConfig || {});
    if (raw && raw.config && typeof raw.config === "object") {
        for (const k in raw.config) cfg[k] = raw.config[k];
    }
    const style = normalizeStyle(raw && raw.style, cfg);
    return {
        id: id,
        type: cat.type,
        col: clampedCol,
        row: row,
        w: w,
        h: h,
        z: z,
        config: cfg,
        style: style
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
            let cols = (p.gridCols === 12 || p.gridCols === 24) ? p.gridCols : 24;
            if (p.gridCols === undefined && Array.isArray(p.widgets) && p.widgets.length > 0) {
                let maxSpan = 0;
                for (let j = 0; j < p.widgets.length; j++) {
                    const rw = p.widgets[j];
                    if (rw) maxSpan = Math.max(maxSpan, Number(rw.col || 0) + Number(rw.w || 4));
                }
                if (maxSpan <= 12) cols = 12;
            }
            const ws = [];
            if (Array.isArray(p.widgets)) {
                for (let j = 0; j < p.widgets.length; j++) {
                    if (p.widgets[j] && typeof p.widgets[j] === "object") {
                        ws.push(normalizeWidget(p.widgets[j], j + 1, cols));
                    }
                }
            }
            def.customPages.push({
                id: pid,
                title: _str(p.title, "Screen"),
                icon: ICONS.indexOf(_str(p.icon, "columns")) >= 0 ? _str(p.icon, "columns") : "columns",
                gridCols: cols,
                widgets: ws
            });
        }
    }

    return def;
}

function dashboardStarterWidgets(ru) {
    return [
        { id: "w_prog",  type: "statusColumn", col: 0,  row: 0, w: 8,  h: 11, z: 1, config: { statusId: "prog" }, style: { surface: "theme" } },
        { id: "w_day",   type: "dayPlan",      col: 8,  row: 0, w: 10, h: 11, z: 2, config: {}, style: { surface: "theme" } },
        { id: "w_clock", type: "clock",        col: 18, row: 0, w: 6,  h: 4,  z: 3, config: { hour24: true, showDate: true }, style: { surface: "glass" } },
        { id: "w_note",  type: "scratchpad",   col: 18, row: 4, w: 6,  h: 7,  z: 4, config: {}, style: { surface: "theme" } }
    ];
}

function todayConvertedWidgets() {
    return [
        { id: "w_td_day",   type: "dayPlan",      col: 0,  row: 0, w: 12, h: 12, z: 1, config: {} },
        { id: "w_td_prog",  type: "statusColumn", col: 12, row: 0, w: 6,  h: 7,  z: 2, config: { statusId: "prog" } },
        { id: "w_td_due",   type: "deadlines",    col: 18, row: 0, w: 6,  h: 7,  z: 3, config: {} },
        { id: "w_td_clock", type: "clock",        col: 12, row: 7, w: 6,  h: 5,  z: 4, config: { hour24: true, showDate: true } },
        { id: "w_td_ppl",   type: "people",       col: 18, row: 7, w: 6,  h: 5,  z: 5, config: {} },
        { id: "w_td_pulse", type: "pulse",        col: 0,  row: 12, w: 12, h: 4, z: 6, config: {} }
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
            gridCols: 24,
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
