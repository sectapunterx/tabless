.pragma library

// Workspace Studio schema, built-in presets, 23-element categorized catalog and safe normalizer.
// No `??` operator (Qt 6.9 qmlcachegen singleton guard, same as ThemePresets.js).

var DEFAULT_SECTION_IDS = ["today", "tasks", "notes", "calendar", "docs"];

var ICONS = [
    "today", "list", "notebook", "pen", "calendar", "doc",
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
      defaultConfig: { showDots: true, mondayFirst: false } },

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
      defaultConfig: { noteId: "" } },
    { type: "waits", category: "notes", icon: "clock", w: 8, h: 6, titleKey: "ws.widget.waits", descKey: "ws.widget.waits.desc",
      defaultConfig: { maxItems: 8, showAge: true } },
    { type: "people", category: "notes", icon: "person", w: 8, h: 6, titleKey: "ws.widget.people", descKey: "ws.widget.people.desc",
      defaultConfig: { filterMode: "todo", showWroteBtn: true } },

    // ── Actions ──
    { type: "actionButton", category: "actions", icon: "bolt", w: 5, h: 2, titleKey: "ws.widget.actionButton", descKey: "ws.widget.actionButton.desc",
      defaultConfig: { label: "", action: "task.new", target: "", buttonStyle: "primary" } },
    { type: "quickLinks", category: "actions", icon: "link", w: 8, h: 4, titleKey: "ws.widget.quickLinks", descKey: "ws.widget.quickLinks.desc",
      defaultConfig: { items: [{ target: "view:today" }, { target: "view:board" }, { target: "view:notes" }] } },

    // ── Decor & Layout ──
    { type: "banner", category: "decor", icon: "type-story", w: 12, h: 3, titleKey: "ws.widget.banner", descKey: "ws.widget.banner.desc",
      defaultConfig: { heading: "", body: "", align: "left" } },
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
        version: 3,
        shell: {
            sidebarPosition: "left",
            cornerStyle: "normal",
            surfaceStyle: "filled",
            snapEnabled: true,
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
            canvasMode: false,
            canvasWidgets: [],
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
        screens: {},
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

function _round4(v) {
    return Math.round(Number(v) * 10000) / 10000;
}

function defaultWidgetFrac(cat) {
    return _round4(_num((cat && cat.w ? cat.w : 8) / 24, 0.3333, 0.08, 1.0));
}

function defaultWidgetPxH(cat) {
    const t = cat ? cat.type : "";
    if (t === "divider") return 44;
    if (t === "actionButton") return 68;
    if (t === "banner") return 116;
    if (t === "quickAdd") return 108;
    return Math.max(96, Math.round(Number(cat && cat.h ? cat.h : 6) * 44));
}

function minWidgetPxH(type) {
    if (type === "divider") return 36;
    if (type === "actionButton" || type === "banner") return 54;
    if (type === "quickAdd") return 76;
    return 88;
}

function normalizeWidget(raw, idx, gridCols) {
    const cols = gridCols === 12 ? 12 : 24;
    const type = _str(raw && raw.type, "banner");
    const cat = catalogEntry(type);
    const id = _str(raw && raw.id, "w_" + type + "_" + idx);
    const minH = minWidgetPxH(cat.type);
    const defW = defaultWidgetFrac(cat);
    const defH = defaultWidgetPxH(cat);

    let x = 0;
    let y = 0;
    let w = defW;
    let h = defH;
    if (raw && raw.x !== undefined && raw.y !== undefined) {
        w = _round4(_num(raw.w, defW, 0.08, 1.0));
        x = _round4(_num(raw.x, 0, 0, Math.max(0, 1.0 - w)));
        y = Math.round(_num(raw.y, 0, 0, 16777215));
        h = Math.round(_num(raw.h, defH, minH, 1800));
    } else {
        // Auto-migrate legacy 12/24 column grid coordinates to free normalized canvas.
        const rawW = _num(raw && raw.w, cat.w, 1, cols);
        const rawCol = _num(raw && raw.col, 0, 0, Math.max(0, cols - 1));
        const rawRow = _num(raw && raw.row, 0, 0, 200);
        const rawH = _num(raw && raw.h, cat.h, 1, 48);
        w = _round4(_num(rawW / cols, defW, 0.08, 1.0));
        x = _round4(_num(rawCol / cols, 0, 0, Math.max(0, 1.0 - w)));
        const rowPx = cols === 12 ? 72 : 44;
        y = Math.round(_num(rawRow * rowPx, 0, 0, 6000));
        h = Math.round(_num(rawH * rowPx, defH, minH, 1800));
    }
    const z = Math.round(_num(raw && raw.z, idx + 1, 1, 500));
    const cfg = cloneObj(cat.defaultConfig || {});
    if (raw && raw.config && typeof raw.config === "object") {
        for (const k in raw.config) cfg[k] = raw.config[k];
    }
    if (cat.type === "imageWidget") cfg.imageUrl = managedImage(cfg.imageUrl);
    // Older builds stored the three English labels with the initial set.
    // Match the exact shipped set only. A single Today, a reordered set or
    // a name explicitly typed in the inspector is the user's text.
    if (cat.type === "quickLinks" && cfg.items && cfg.items.length === 3
            && ["Today", "Board", "Notes"].every((name, i) => {
                const item = cfg.items[i];
                return item && item.label === name && item.target === "view:" + name.toLowerCase()
                    && Object.keys(item).length === 2;
            })) cfg.items = cloneObj(cat.defaultConfig.items);
    const style = normalizeStyle(raw && raw.style, cfg);
    return {
        id: id,
        type: cat.type,
        x: x,
        y: y,
        w: w,
        h: h,
        z: z,
        config: cfg,
        style: style
    };
}

// Qt exposes QVariantList values as array-like sequences before the next
// JSON round trip. Copy both representations before editing the layout.
function sequence(value, fallback) {
    if (!value || typeof value !== "object" || !Number.isInteger(value.length) || value.length < 0)
        return fallback;
    return Array.prototype.slice.call(value);
}

// Older mini-boards may omit the field. An explicit [] is a deliberate
// empty board, and a missing status must remain addressable in settings.
function boardColumns(value) {
    const ids = sequence(value, catalogEntry("miniBoard").defaultConfig.statuses);
    const unique = new Set();
    return ids.filter(id => {
        if (typeof id !== "string" || !id.length || unique.has(id)) return false;
        unique.add(id);
        return true;
    });
}

// The C++ URL policy still checks the complete address before launch.
function webLink(raw) {
    return /^https?:\/\/[^\s\\/?#@]+(?:[/?#][^\s\\]*)?$/i.test(String(raw || "").trim());
}

// Older versions stored the full path of a managed image. Only the
// filename travels with a layout. Imported URLs never fetch remote images.
function managedImage(raw) {
    const name = String(raw || "").replace(/\\/g,"/").split("/").pop().replace(/^workspace:/,"");
    return /^(asset|bg)_[a-zA-Z0-9-]+(_blur)?\.png$/.test(name) ? "workspace:"+name : "";
}

// A page/widget id is the address used by the inspector, context menus
// and deferred file operations. Never merge two editable objects by id.
// Fresh imports fail as a whole; old local layouts keep both objects.
function uniqueId(base, used, importing) {
    let id = base;
    let n = 1;
    if (importing && used.has(id)) throw new Error("duplicate workspace id");
    while (used.has(id)) id = base + "_" + (++n);
    used.add(id);
    return id;
}

function normalizedWidgets(input, cols, importing) {
    if (importing && !Array.isArray(input)) throw new Error("invalid widget list");
    const list = sequence(input, []);
    const used = new Set();
    const output = [];
    for (let i = 0; i < list.length; i++) {
        const w = list[i];
        if (!w || typeof w !== "object" || Array.isArray(w)) {
            if (importing) throw new Error("invalid widget");
            continue;
        }
        const normalized = normalizeWidget(w, i + 1, cols);
        if (importing && (normalized.type !== w.type
                || (w.id !== undefined && (typeof w.id !== "string" || !w.id.trim()))))
            throw new Error("unknown widget or empty id");
        const base = normalized.id.trim() ? normalized.id : "w_" + normalized.type + "_" + (i + 1);
        normalized.id = uniqueId(base, used, importing);
        output.push(normalized);
    }
    return output;
}

function normalize(raw, importing) {
    const def = defaultConfig();
    if (!raw || typeof raw !== "object") return def;
    if (importing) {
        if (raw.screens !== undefined && (!raw.screens || Array.isArray(raw.screens)
                || typeof raw.screens !== "object" || Object.keys(raw.screens).some(id =>
                    id === "today" || DEFAULT_SECTION_IDS.indexOf(id) < 0 || !raw.screens[id])))
            throw new Error("invalid workspace screens");
        if (raw.today !== undefined && (!raw.today || Array.isArray(raw.today) || typeof raw.today !== "object"))
            throw new Error("invalid Today layout");
    }

    const sh = raw.shell || ({});
    def.shell.sidebarPosition = sh.sidebarPosition === "right" ? "right" : "left";
    def.shell.cornerStyle = (sh.cornerStyle === "sharp" || sh.cornerStyle === "soft") ? sh.cornerStyle : "normal";
    def.shell.surfaceStyle = (sh.surfaceStyle === "outlined" || sh.surfaceStyle === "minimal") ? sh.surfaceStyle : "filled";
    def.shell.snapEnabled = _bool(sh.snapEnabled, true);
    def.shell.bgImage = managedImage(sh.bgImage);
    def.shell.bgBlurImage = managedImage(sh.bgBlurImage);
    def.shell.bgBlur = _bool(sh.bgBlur, true);
    def.shell.bgOpacity = _num(sh.bgOpacity, 0.35, 0.05, 1.0);
    def.shell.bgDim = _num(sh.bgDim, 0.45, 0.0, 0.9);
    def.shell.bgRev = Math.round(_num(sh.bgRev, 0, 0, 9999999999999));

    const sb = raw.sidebar || ({});
    if (sequence(sb.sections)) {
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

    // A missing screen uses the original view. Keep the saved widgets when
    // switching back to it. Today retains its pre-0.13.8 storage keys.
    for (const id of DEFAULT_SECTION_IDS) {
        const screen = raw.screens && raw.screens[id];
        if (id === "today" || !screen) continue;
        def.screens[id] = {
            enabled: _bool(screen.enabled, false),
            widgets: normalizedWidgets(screen.widgets, 24, importing)
        };
    }

    const td = raw.today || ({});
    def.today.canvasMode = _bool(td.canvasMode, false);
    if (td.canvasWidgets !== undefined)
        def.today.canvasWidgets = normalizedWidgets(td.canvasWidgets, 24, importing);
    def.today.layout = (td.layout === "splitReversed" || td.layout === "single") ? td.layout : "split";
    def.today.showTimeline = _bool(td.showTimeline, true);
    if (sequence(td.widgets)) {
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

    if (sequence(raw.customPages)) {
        const pSeen = new Set(["__today__"]);
        for (let i = 0; i < raw.customPages.length; i++) {
            const p = raw.customPages[i];
            if (importing && (!p || typeof p.id !== "string" || !p.id.trim()))
                throw new Error("invalid workspace page");
            if (!p || typeof p !== "object") continue;
            const canonical = _str(p.id, "").replace(/[^A-Za-z0-9_-]/g, "_");
            if (importing && canonical !== p.id) throw new Error("invalid page id");
            const pid = uniqueId(canonical || "page_" + (i + 1), pSeen, importing);
            let cols = (p.gridCols === 12 || p.gridCols === 24) ? p.gridCols : 24;
            if (p.gridCols === undefined && sequence(p.widgets) && p.widgets.length > 0) {
                let maxSpan = 0;
                for (let j = 0; j < p.widgets.length; j++) {
                    const rw = p.widgets[j];
                    if (rw) maxSpan = Math.max(maxSpan, Number(rw.col || 0) + Number(rw.w || 4));
                }
                if (maxSpan <= 12) cols = 12;
            }
            const ws = normalizedWidgets(p.widgets, cols, importing);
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

function sectionForView(view) {
    if (view === "list" || view === "board") return "tasks";
    if (view === "day" || view === "week" || view === "month") return "calendar";
    return DEFAULT_SECTION_IDS.indexOf(view) >= 0 ? view : "";
}

function canvasKey(section) {
    if (section === "today") return "__today__";
    return DEFAULT_SECTION_IDS.indexOf(section) >= 0 ? "builtin:" + section : "";
}

function sectionForCanvas(key) {
    if (key === "__today__") return "today";
    return key.indexOf("builtin:") === 0 && DEFAULT_SECTION_IDS.indexOf(key.slice(8)) >= 0
        ? key.slice(8) : "";
}

// Try the free space next to existing cards before growing the page.
function freeSlot(list, width, height) {
    const sorted = list.slice().sort((a, b) => a.x - b.x);
    const ys = [0].concat(list.map(w => w.y + w.h + 14)).sort((a, b) => a - b);
    for (const y of ys) {
        let x = 0;
        for (const w of sorted) {
            if (y >= w.y + w.h || y + height <= w.y) continue;
            if (x + width <= w.x) break;
            x = Math.max(x, _round4(w.x + w.w + 0.016));
        }
        if (x + width <= 1) return { x: x, y: y };
    }
    return { x: 0, y: ys[ys.length - 1] };
}

function dashboardStarterWidgets(ru) {
    return [
        { id: "w_prog",  type: "statusColumn", x: 0.0,    y: 0,   w: 0.333, h: 460, z: 1, config: { statusId: "prog" }, style: { surface: "theme" } },
        { id: "w_day",   type: "dayPlan",      x: 0.348,  y: 0,   w: 0.382, h: 460, z: 2, config: {}, style: { surface: "theme" } },
        { id: "w_clock", type: "clock",        x: 0.745,  y: 0,   w: 0.255, h: 164, z: 3, config: { hour24: true, showDate: true }, style: { surface: "glass" } },
        { id: "w_note",  type: "scratchpad",   x: 0.745,  y: 176, w: 0.255, h: 284, z: 4, config: {}, style: { surface: "theme" } }
    ];
}

function todayConvertedWidgets() {
    return [
        { id: "w_td_day",   type: "dayPlan",      x: 0.0,   y: 0,   w: 0.49,  h: 496, z: 1, config: {} },
        { id: "w_td_prog",  type: "statusColumn", x: 0.505, y: 0,   w: 0.242, h: 276, z: 2, config: { statusId: "prog" } },
        { id: "w_td_due",   type: "deadlines",    x: 0.758, y: 0,   w: 0.242, h: 276, z: 3, config: {} },
        { id: "w_td_clock", type: "clock",        x: 0.505, y: 288, w: 0.242, h: 208, z: 4, config: { hour24: true, showDate: true } },
        { id: "w_td_ppl",   type: "people",       x: 0.758, y: 288, w: 0.242, h: 208, z: 5, config: {} },
        { id: "w_td_pulse", type: "pulse",        x: 0.0,   y: 508, w: 0.49,  h: 156, z: 6, config: {} }
    ];
}

// A settings rewrite can sort object keys without changing a single option.
function sameLayout(a, b) {
    if (a === b) return true;
    if (!a || !b || typeof a !== "object" || typeof b !== "object"
            || Array.isArray(a) !== Array.isArray(b)) return false;
    const keys = Object.keys(a);
    return keys.length === Object.keys(b).length && keys.every(key => sameLayout(a[key], b[key]));
}

// Apply only the built-in options described by each choice. Never replace
// a personal screen, an intentionally blank canvas, or an assigned icon.
function applyPresetDraft(presetId, cfg) {
    if (presetId === "default") {
        const defaults = defaultConfig();
        cfg.shell.cornerStyle = defaults.shell.cornerStyle;
        cfg.shell.surfaceStyle = defaults.shell.surfaceStyle;
        cfg.sidebar.sections = DEFAULT_SECTION_IDS.map(id =>
            Object.assign({}, cfg.sidebar.sections.find(s => s.id === id), {visible:true}));
        cfg.sidebar.blocks = defaults.sidebar.blocks;
        cfg.today.layout = defaults.today.layout;
        cfg.today.widgets = defaults.today.widgets;
        cfg.today.showTimeline = defaults.today.showTimeline;
        cfg.tasks = defaults.tasks;
        return cfg;
    }
    if (presetId === "zen") {
        cfg.shell.cornerStyle = "soft";
        cfg.shell.surfaceStyle = "minimal";
        for (const section of cfg.sidebar.sections)
            section.visible = ["today","notes","tasks"].includes(section.id);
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
    return cfg;
}

var PRESETS = [
    { id: "default",   titleKey: "ws.preset.default",   descKey: "ws.preset.default.desc" },
    { id: "dashboard", titleKey: "ws.preset.dashboard", descKey: "ws.preset.dashboard.desc" },
    { id: "zen",       titleKey: "ws.preset.zen",       descKey: "ws.preset.zen.desc" },
    { id: "ide",       titleKey: "ws.preset.ide",       descKey: "ws.preset.ide.desc" },
    { id: "lead",      titleKey: "ws.preset.lead",      descKey: "ws.preset.lead.desc" }
];
