pragma Singleton
import QtQuick
import TodoCpp
import "WorkspacePresets.js" as WP

// Transactional Workspace Studio configuration singleton.
// All mutations happen against an in-memory `_draft` while `editMode` is true
// so changes preview live and only persist when `saveDraft()` is called.
// `cancelDraft()` reverts 100% cleanly without touching settings.
QtObject {
    id: ws

    property bool editMode: false
    property var _draft: null
    property int _rev: 0

    readonly property var _persisted: {
        void(ws._rev);
        const raw = AppController.appSettingsJson || "";
        if (!raw.length) return WP.defaultConfig();
        try {
            const parsed = JSON.parse(raw);
            return WP.normalize(parsed && parsed.workspace ? parsed.workspace : null);
        } catch (e) {
            return WP.defaultConfig();
        }
    }

    readonly property var active: (ws.editMode && ws._draft !== null) ? ws._draft : ws._persisted
    readonly property bool dirty: ws.editMode && ws._draft !== null
                                  && JSON.stringify(ws._draft) !== JSON.stringify(ws._persisted)

    readonly property var shell: ws.active.shell
    readonly property bool sidebarRight: ws.shell.sidebarPosition === "right"
    readonly property string cornerStyle: ws.shell.cornerStyle
    readonly property string surfaceStyle: ws.shell.surfaceStyle
    readonly property string bgImage: ws.shell.bgImage
    readonly property string bgBlurImage: ws.shell.bgBlurImage
    readonly property bool bgBlur: ws.shell.bgBlur
    readonly property real bgOpacity: ws.shell.bgOpacity
    readonly property real bgDim: ws.shell.bgDim
    readonly property int bgRev: ws.shell.bgRev
    readonly property bool hasBackground: ws.bgImage.length > 0 || ws.bgBlurImage.length > 0
    readonly property string effectiveBgSource: {
        const url = (ws.bgBlur && ws.bgBlurImage.length > 0) ? ws.bgBlurImage : ws.bgImage;
        if (!url.length) return "";
        return url;
    }

    readonly property var sidebarSections: ws.active.sidebar.sections
    readonly property var sidebarBlocks: ws.active.sidebar.blocks
    readonly property string todayLayout: ws.active.today.layout
    readonly property bool todayShowTimeline: ws.active.today.showTimeline
    readonly property var todayWidgets: ws.active.today.widgets
    readonly property bool tasksShowPresets: ws.active.tasks.showPresets
    readonly property var customPages: ws.active.customPages

    function sidebarBlock(key: string) : bool {
        const sb = ws.sidebarBlocks;
        if (!sb || sb[key] === undefined) return true;
        return !!sb[key];
    }

    function cardField(key: string) : bool {
        const cf = ws.active.tasks && ws.active.tasks.cardFields;
        if (!cf || cf[key] === undefined) return true;
        return !!cf[key];
    }

    function listCol(key: string) : bool {
        const lc = ws.active.tasks && ws.active.tasks.listCols;
        if (!lc || lc[key] === undefined) return true;
        return !!lc[key];
    }

    function todayWidgetVisible(id: string) : bool {
        const list = ws.todayWidgets || [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === id) return !!list[i].visible;
        }
        return false;
    }

    function todayWidgetOrder(id: string) : int {
        const list = ws.todayWidgets || [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === id) return i;
        }
        return 99;
    }

    function customPageById(pageId: string) : var {
        const pages = ws.customPages || [];
        for (let i = 0; i < pages.length; i++) {
            if (pages[i].id === pageId) return pages[i];
        }
        return null;
    }

    function _ensureDraft() : var {
        if (!ws.editMode) ws.editMode = true;
        if (ws._draft === null) ws._draft = WP.cloneObj(ws._persisted);
        return ws._draft;
    }

    function _commitDraftObject(next) {
        ws._draft = WP.normalize(next);
        ws._rev++;
    }

    function _writePersisted(cfg) {
        let s = {};
        try {
            const raw = AppController.appSettingsJson || "";
            s = raw.length ? (JSON.parse(raw) || {}) : {};
        } catch (e) {
            s = {};
        }
        s.workspace = WP.normalize(cfg);
        AppController.appSettingsJson = JSON.stringify(s);
        ws._rev++;
    }

    function enterEdit() : void {
        ws._draft = WP.cloneObj(ws._persisted);
        ws.editMode = true;
        ws._rev++;
    }

    function saveDraft() : void {
        if (ws._draft === null) {
            ws.editMode = false;
            return;
        }
        const saved = WP.normalize(ws._draft);
        ws._writePersisted(saved);
        if (!saved.shell.bgImage) {
            AppController.clearWorkspaceBackground();
        }
        ws._draft = null;
        ws.editMode = false;
        ws._rev++;
    }

    function cancelDraft() : void {
        ws._draft = null;
        ws.editMode = false;
        ws._rev++;
    }

    function resetToDefault(commitNow: bool) : void {
        const def = WP.defaultConfig();
        if (commitNow) {
            AppController.clearWorkspaceBackground();
            ws._writePersisted(def);
            ws._draft = null;
            ws.editMode = false;
        } else {
            ws.editMode = true;
            ws._commitDraftObject(def);
        }
    }

    function applyPreset(presetId: string) : void {
        const d = ws._ensureDraft();
        const p = WP.buildPreset(presetId, I18n.lang === "ru");
        // Keep background image if user already set one unless applying "default" explicitly from reset.
        p.shell.bgImage = d.shell.bgImage;
        p.shell.bgBlurImage = d.shell.bgBlurImage;
        p.shell.bgBlur = d.shell.bgBlur;
        p.shell.bgOpacity = d.shell.bgOpacity;
        p.shell.bgDim = d.shell.bgDim;
        p.shell.bgRev = d.shell.bgRev;
        ws._commitDraftObject(p);
    }

    function exportJsonString() : string {
        return JSON.stringify(ws.active, null, 2);
    }

    function importJsonString(rawText: string) : bool {
        try {
            const obj = JSON.parse(String(rawText || ""));
            if (!obj || typeof obj !== "object") return false;
            ws.editMode = true;
            ws._commitDraftObject(obj);
            return true;
        } catch (e) {
            return false;
        }
    }

    // ── Shell mutators ───────────────────────────────────────────────
    function setShell(key: string, value) : void {
        const d = ws._ensureDraft();
        d.shell[key] = value;
        ws._commitDraftObject(d);
    }

    function setBackgroundFromImport(res) : void {
        if (!res || !res.ok) return;
        const d = ws._ensureDraft();
        d.shell.bgImage = String(res.imageUrl || "");
        d.shell.bgBlurImage = String(res.blurUrl || "");
        d.shell.bgRev = Number(res.rev || Date.now());
        ws._commitDraftObject(d);
    }

    function clearBackground() : void {
        const d = ws._ensureDraft();
        d.shell.bgImage = "";
        d.shell.bgBlurImage = "";
        d.shell.bgRev = 0;
        ws._commitDraftObject(d);
    }

    // ── Sidebar mutators ─────────────────────────────────────────────
    function toggleSection(id: string) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.sidebar.sections.length; i++) {
            if (d.sidebar.sections[i].id === id) {
                d.sidebar.sections[i].visible = !d.sidebar.sections[i].visible;
                break;
            }
        }
        ws._commitDraftObject(d);
    }

    function moveSection(id: string, delta: int) : void {
        const d = ws._ensureDraft();
        const arr = d.sidebar.sections;
        let idx = -1;
        for (let i = 0; i < arr.length; i++) if (arr[i].id === id) { idx = i; break; }
        const target = idx + delta;
        if (idx < 0 || target < 0 || target >= arr.length) return;
        const tmp = arr[idx];
        arr[idx] = arr[target];
        arr[target] = tmp;
        ws._commitDraftObject(d);
    }

    function renameSection(id: string, label: string, icon: string) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.sidebar.sections.length; i++) {
            if (d.sidebar.sections[i].id === id) {
                if (label !== undefined) d.sidebar.sections[i].label = String(label).trim();
                if (icon !== undefined) d.sidebar.sections[i].icon = String(icon);
                break;
            }
        }
        ws._commitDraftObject(d);
    }

    function toggleSidebarBlock(key: string) : void {
        const d = ws._ensureDraft();
        d.sidebar.blocks[key] = !d.sidebar.blocks[key];
        ws._commitDraftObject(d);
    }

    // ── Today mutators ───────────────────────────────────────────────
    function setTodayLayout(layout: string) : void {
        const d = ws._ensureDraft();
        d.today.layout = layout;
        ws._commitDraftObject(d);
    }

    function setTodayShowTimeline(on: bool) : void {
        const d = ws._ensureDraft();
        d.today.showTimeline = !!on;
        ws._commitDraftObject(d);
    }

    function toggleTodayWidget(id: string) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.today.widgets.length; i++) {
            if (d.today.widgets[i].id === id) {
                d.today.widgets[i].visible = !d.today.widgets[i].visible;
                break;
            }
        }
        ws._commitDraftObject(d);
    }

    function moveTodayWidget(id: string, delta: int) : void {
        const d = ws._ensureDraft();
        const arr = d.today.widgets;
        let idx = -1;
        for (let i = 0; i < arr.length; i++) if (arr[i].id === id) { idx = i; break; }
        const target = idx + delta;
        if (idx < 0 || target < 0 || target >= arr.length) return;
        const tmp = arr[idx];
        arr[idx] = arr[target];
        arr[target] = tmp;
        ws._commitDraftObject(d);
    }

    // ── Tasks view mutators ──────────────────────────────────────────
    function toggleCardField(key: string) : void {
        const d = ws._ensureDraft();
        d.tasks.cardFields[key] = !d.tasks.cardFields[key];
        ws._commitDraftObject(d);
    }

    function toggleListCol(key: string) : void {
        const d = ws._ensureDraft();
        d.tasks.listCols[key] = !d.tasks.listCols[key];
        ws._commitDraftObject(d);
    }

    function setTasksShowPresets(on: bool) : void {
        const d = ws._ensureDraft();
        d.tasks.showPresets = !!on;
        ws._commitDraftObject(d);
    }

    // ── Custom Pages & 12-col Grid Widgets ───────────────────────────
    function addCustomPage(title: string, icon: string, templateId: string) : string {
        const d = ws._ensureDraft();
        let seq = d.customPages.length + 1;
        let pid = "screen_" + seq;
        const has = (id) => d.customPages.some(p => p.id === id);
        while (has(pid)) { seq++; pid = "screen_" + seq; }
        const ru = I18n.lang === "ru";
        const widgets = templateId === "dashboard" ? WP.dashboardStarterWidgets(ru) : [];
        d.customPages.push({
            id: pid,
            title: (title && title.trim().length > 0) ? title.trim() : (ru ? ("Экран " + seq) : ("Screen " + seq)),
            icon: icon || (templateId === "dashboard" ? "bolt" : "columns"),
            widgets: widgets
        });
        ws._commitDraftObject(d);
        return pid;
    }

    function updateCustomPage(pageId: string, patch) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.customPages.length; i++) {
            if (d.customPages[i].id === pageId) {
                if (patch.title !== undefined) d.customPages[i].title = String(patch.title);
                if (patch.icon !== undefined) d.customPages[i].icon = String(patch.icon);
                break;
            }
        }
        ws._commitDraftObject(d);
    }

    function deleteCustomPage(pageId: string) : void {
        const d = ws._ensureDraft();
        d.customPages = d.customPages.filter(p => p.id !== pageId);
        ws._commitDraftObject(d);
    }

    function moveCustomPage(pageId: string, delta: int) : void {
        const d = ws._ensureDraft();
        const arr = d.customPages;
        let idx = -1;
        for (let i = 0; i < arr.length; i++) if (arr[i].id === pageId) { idx = i; break; }
        const target = idx + delta;
        if (idx < 0 || target < 0 || target >= arr.length) return;
        const tmp = arr[idx];
        arr[idx] = arr[target];
        arr[target] = tmp;
        ws._commitDraftObject(d);
    }

    function addWidget(pageId: string, type: string, extraConfig) : string {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.customPages.length; i++) {
            const p = d.customPages[i];
            if (p.id !== pageId) continue;
            const cat = WP.catalogEntry(type);
            let maxRow = 0;
            for (let j = 0; j < p.widgets.length; j++) {
                maxRow = Math.max(maxRow, Number(p.widgets[j].row || 0) + Number(p.widgets[j].h || 4));
            }
            const wid = "w_" + type + "_" + Date.now() + "_" + (p.widgets.length + 1);
            const cfg = Object.assign({}, cat.defaultConfig || {}, extraConfig || {});
            p.widgets.push({
                id: wid,
                type: cat.type,
                col: 0,
                row: maxRow,
                w: cat.w,
                h: cat.h,
                config: cfg
            });
            ws._commitDraftObject(d);
            return wid;
        }
        return "";
    }

    function updateWidget(pageId: string, widgetId: string, patch) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.customPages.length; i++) {
            const p = d.customPages[i];
            if (p.id !== pageId) continue;
            for (let j = 0; j < p.widgets.length; j++) {
                const w = p.widgets[j];
                if (w.id !== widgetId) continue;
                if (patch.col !== undefined) w.col = patch.col;
                if (patch.row !== undefined) w.row = patch.row;
                if (patch.w !== undefined) w.w = patch.w;
                if (patch.h !== undefined) w.h = patch.h;
                if (patch.config && typeof patch.config === "object") {
                    w.config = Object.assign({}, w.config || {}, patch.config);
                }
                break;
            }
            break;
        }
        ws._commitDraftObject(d);
    }

    function removeWidget(pageId: string, widgetId: string) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.customPages.length; i++) {
            if (d.customPages[i].id === pageId) {
                d.customPages[i].widgets = d.customPages[i].widgets.filter(w => w.id !== widgetId);
                break;
            }
        }
        ws._commitDraftObject(d);
    }

    function clearPageWidgets(pageId: string) : void {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.customPages.length; i++) {
            if (d.customPages[i].id === pageId) {
                d.customPages[i].widgets = [];
                break;
            }
        }
        ws._commitDraftObject(d);
    }
}
