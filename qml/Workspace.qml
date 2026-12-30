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

    // Session only. Scrolling should never serialize a layout or mark it dirty.
    readonly property var screenOffsets: ({})
    // Quick-add drafts use the same local profile lifetime as quick notes.
    // They never travel with a shared or exported layout.
    signal widgetDraftChanged(string address)
    function widgetDraft(address) {
        return AppController.captureDraftFor(AppController.activeProfileId, address);
    }
    function saveWidgetReview(request, options) {
        if (!request || !request.text || !AppController.saveCaptureDraft(request.owner, options, request.address, request.text))
            return false;
        ws.widgetDraftChanged(request.address);
        return true;
    }
    function finishWidgetCapture(request) {
        return ws.saveWidgetReview(request, {});
    }
    property bool editMode: false
    signal imageRequested(string page, string widget, bool enteredEdit)
    function chooseImage(pageId, widgetId) {
        const page = ws.customPageById(pageId);
        if (ws.fileBusy || !page || !page.widgets.some(w => w.id === widgetId && w.type === "imageWidget")) return;
        const entered = !ws.editMode;
        if (entered) ws.enterEdit();
        ws.selectWidget(widgetId);
        ws.imageRequested(pageId, widgetId, entered);
    }
    property var _pendingFile: null
    property int _editSession: 0
    // A native picker may finish after a profile change or a new edit.
    readonly property string fileSession: editMode ? _editSession + "/" + AppController.activeProfileId : ""
    readonly property bool fileBusy: _pendingFile !== null
    readonly property Connections fileConnection: Connections {
        target: AppController
        function onWorkspaceFileFinished(operation: string, result: var) {
            const job = ws._pendingFile;
            if (!job || job.kind !== operation) return;
            ws._pendingFile = null;
            if (job.profile !== AppController.activeProfileId) return;
            if (!result.ok) {
                AppController.showToast(I18n.t(result.error || "ws.importErr"));
                return;
            }
            if (operation === "save") {
                AppController.showToast(I18n.t("ws.file.saved").arg(result.images));
                return;
            }
            if (!ws.editMode || ws._editSession !== job.session)
                return;
            if (operation === "open") {
                if (job.before !== JSON.stringify(ws.active)) {
                    AppController.showToast(I18n.t("ws.file.changed"));
                    return;
                }
                if (!ws.importJsonString(result.layout)) AppController.showToast(I18n.t("ws.importErr"));
                else AppController.showToast(I18n.t("ws.file.preview"));
            } else if (operation === "background") {
                if (ws.bgImage === job.before) ws.setBackgroundFromImport(result);
                else AppController.showToast(I18n.t("ws.file.changed"));
            } else {
                const page = ws.customPageById(job.page);
                const widget = page && page.widgets.find(w => w.id === job.widget && w.type === "imageWidget");
                if (!widget || String(widget.config.imageUrl || "") !== job.before) {
                    AppController.showToast(I18n.t("ws.file.changed"));
                    return;
                }
                ws.updateWidget(job.page,job.widget,{config:{imageUrl:result.reference}});
            }
        }
    }
    function processFile(kind, file, pageId, widgetId) {
        if (ws.fileBusy || !ws.editMode) return;
        const job = { kind:kind, page:pageId, widget:widgetId, session:ws._editSession, profile:AppController.activeProfileId };
        if (kind === "asset") {
            const page = ws.customPageById(pageId);
            const widget = page && page.widgets.find(w => w.id === widgetId && w.type === "imageWidget");
            if (!widget) return;
            job.before = String(widget.config.imageUrl || "");
        } else if (kind === "background") job.before = ws.bgImage;
        else if (kind === "open") job.before = JSON.stringify(ws.active);
        if (!AppController.workspaceFile(kind, String(file), kind === "save" ? ws.exportJsonString() : "")) {
            AppController.showToast(I18n.t("ws.file.cannotStart"));
            return;
        }
        ws._pendingFile = job;
    }


    property var _draft: null
    property var _initialLayout: null
    // Theme choices belong to appearance, outside the exported workspace.
    // Keep only the pending choice here so Cancel never writes either setting.
    property var themePreview: null
    property string selectedTarget: ""
    readonly property string selectedWidgetId: ws.selectedTarget.indexOf("widget:") === 0
                                               ? ws.selectedTarget.slice(7) : ""

    readonly property var _persisted: {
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
                                  && (ws.themePreview !== null || JSON.stringify(ws._draft) !== JSON.stringify(ws._initialLayout || ws._persisted))

    readonly property var shell: ws.active.shell
    readonly property bool sidebarRight: ws.shell.sidebarPosition === "right"
    readonly property string cornerStyle: ws.shell.cornerStyle
    readonly property string surfaceStyle: ws.shell.surfaceStyle
    readonly property bool snapEnabled: !!ws.shell.snapEnabled
    readonly property string bgImage: ws.shell.bgImage
    readonly property string bgBlurImage: ws.shell.bgBlurImage
    readonly property bool bgBlur: ws.shell.bgBlur
    readonly property real bgOpacity: ws.shell.bgOpacity
    readonly property real bgDim: ws.shell.bgDim
    readonly property double bgRev: ws.shell.bgRev
    readonly property bool hasBackground: ws.bgImage.length > 0 || ws.bgBlurImage.length > 0
    readonly property string effectiveBgSource: {
        const url = (ws.bgBlur && ws.bgBlurImage.length > 0) ? ws.bgBlurImage : ws.bgImage;
        return url.length ? AppController.workspaceImageSource(url) : "";
    }

    readonly property var sidebarSections: ws.active.sidebar.sections
    readonly property var sidebarBlocks: ws.active.sidebar.blocks
    readonly property string todayLayout: ws.active.today.layout
    readonly property bool todayShowTimeline: ws.active.today.showTimeline
    readonly property bool todayCanvasMode: !!ws.active.today.canvasMode
    readonly property var todayCanvasWidgets: ws.active.today.canvasWidgets || []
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

    function builtinKey(view: string) : string {
        return WP.canvasKey(WP.sectionForView(view));
    }

    function canvasForView(view: string) : string {
        const section = WP.sectionForView(view);
        const screen = ws.active.screens[section];
        const enabled = section === "today" ? ws.todayCanvasMode : !!(screen && screen.enabled);
        return enabled ? WP.canvasKey(section) : "";
    }

    function setBuiltinCanvas(key: string, enabled: bool) : void {
        const id = WP.sectionForCanvas(key);
        if (!id.length) return;
        const d = ws._ensureDraft();
        if (id === "today") d.today.canvasMode = enabled;
        else {
            if (!d.screens[id]) d.screens[id] = { widgets: [] };
            d.screens[id].enabled = enabled;
        }
        ws.clearSelection();
        ws._commitDraftObject(d);
    }

    // Persist stable identities. Human labels follow the current locale.
    readonly property var linkDestinations: {
        const choices = [
            ["today", "sidebar.today"], ["board", "siderail.board"], ["list", "lens.list"],
            ["notes", "siderail.notes"], ["docs", "siderail.docs"], ["calendar", "sidebar.calendar"],
            ["day", "calzoom.day"], ["week", "siderail.week"], ["month", "siderail.month"],
            ["archive", "siderail.archive"], ["settings", "siderail.settings"]
        ].map(v => ({target:"view:" + v[0], label:I18n.t(v[1])}));
        for (const page of ws.customPages || [])
            choices.push({ target:"page:" + page.id, label:page.title });
        return choices;
    }
    function linkTarget(raw) {
        const target = String(raw || "").trim();
        // Timeline was folded into List. Keep old links working without
        // presenting two choices for the same destination.
        return target === "view:timeline" ? "view:list" : target;
    }
    function linkInfo(raw) {
        const target = ws.linkTarget(raw);
        if (WP.webLink(target)) return {target:target, label:target, web:true};
        return ws.linkDestinations.find(entry => entry.target === target) || null;
    }
    function linkLabel(item) {
        const info = ws.linkInfo(item.target);
        const label = String(item.label || "");
        if (!info) return label || I18n.t("ws.links.invalid");
        return label || info.label;
    }

    function customPageById(pageId: string) : var {
        const id = WP.sectionForCanvas(pageId);
        if (id.length) {
            const section = ws.sidebarSections.find(s => s.id === id);
            const icons = { today: "today", tasks: "list", calendar: "calendar", notes: "notebook", docs: "doc" };
            const prefix = id === "notes" || id === "docs" ? "siderail." : "sidebar.";
            const screen = ws.active.screens[id];
            return {
                id: pageId,
                title: (section && section.label) || I18n.t(prefix + id),
                icon: (section && section.icon) || icons[id],
                gridCols: 24,
                builtin: true,
                isBuiltinToday: id === "today",
                widgets: id === "today" ? ws.todayCanvasWidgets : (screen ? screen.widgets : [])
            };
        }
        const pages = ws.customPages || [];
        for (let i = 0; i < pages.length; i++) {
            if (pages[i].id === pageId) return pages[i];
        }
        return null;
    }

    function selectedWidget(pageId: string) : var {
        if (!ws.selectedWidgetId.length) return null;
        const p = ws.customPageById(pageId);
        if (!p || !p.widgets) return null;
        for (let i = 0; i < p.widgets.length; i++) {
            if (p.widgets[i].id === ws.selectedWidgetId) return p.widgets[i];
        }
        return null;
    }

    function selectTarget(target: string) : void {
        const next = String(target || "");
        if (ws.selectedTarget !== next) ws.selectedTarget = next;
    }

    function selectWidget(widgetId: string) : void {
        const wid = String(widgetId || "");
        ws.selectTarget(wid.length > 0 ? ("widget:" + wid) : "");
    }

    function clearSelection() : void {
        ws.selectTarget("");
    }

    function _ensureDraft() : var {
        if (!ws.editMode) ws.editMode = true;
        if (ws._draft === null) ws._draft = WP.cloneObj(ws._persisted);
        // Mutators edit a fresh copy. The previous revision stays immutable.
        return WP.cloneObj(ws._draft);
    }

    // Only keep the current editing session. Dragging commits on release.
    property var _undoLayouts: []
    property var _redoLayouts: []
    readonly property bool canUndo: ws.editMode && ws._undoLayouts.length > 0
    readonly property bool canRedo: ws.editMode && ws._redoLayouts.length > 0
    property string _editKey: ""
    property double _editStamp: 0
    onSelectedTargetChanged: ws._editKey = ""
    onEditModeChanged: {
        ws._initialLayout = ws.editMode ? ws._persisted : null;
        if (!ws.editMode) {
            ++ws._editSession;
            ws._editKey = "";
            ws._undoLayouts = [];
            ws._redoLayouts = [];
        }
    }
    function _snapshot() {
        return { layout: ws._draft || ws._persisted, preview: ws.themePreview };
    }
    function _remember() : void {
        ws._editKey = "";
        ws._undoLayouts = ws._undoLayouts.slice(-23).concat([ws._snapshot()]);
        ws._redoLayouts = [];
    }
    function _restore(state) {
        ws._editKey = "";
        ws.clearSelection();
        ws._draft = state.layout;
        ws.themePreview = state.preview;
    }
    function undoLayout() : void {
        if (!ws.canUndo) return;
        ws._redoLayouts = ws._redoLayouts.concat([ws._snapshot()]);
        const prev = ws._undoLayouts[ws._undoLayouts.length - 1];
        ws._undoLayouts = ws._undoLayouts.slice(0, -1);
        ws._restore(prev);
    }
    function redoLayout() : void {
        if (!ws.canRedo) return;
        ws._undoLayouts = ws._undoLayouts.concat([ws._snapshot()]);
        const next = ws._redoLayouts[ws._redoLayouts.length - 1];
        ws._redoLayouts = ws._redoLayouts.slice(0, -1);
        ws._restore(next);
    }
    function _commitDraftObject(next, preview = ws.themePreview, editKey = "") {
        const layout = WP.normalize(next);
        if (ws._draft && preview === ws.themePreview && JSON.stringify(layout) === JSON.stringify(ws._draft)) return;
        // A typing burst in a single field or one continuous slider gesture
        // should not evict the previous layout from the short undo history.
        const now = Date.now();
        if (!editKey || ws._editKey !== editKey || now - ws._editStamp > 900) ws._remember();
        ws._editKey = editKey;
        ws._editStamp = now;
        ws._draft = layout;
        ws.themePreview = preview;
    }

    function _writePersisted(cfg) {
        let s;
        try {
            const raw = AppController.appSettingsJson || "";
            s = raw.length ? JSON.parse(raw) : {};
            if (!s || typeof s !== "object" || Array.isArray(s)
                    || (s.workspace && (typeof s.workspace !== "object" || Array.isArray(s.workspace)
                        || Number(s.workspace.version) > WP.defaultConfig().version))) throw new Error();
        } catch (e) {
            AppController.showToast(I18n.t("ws.studio.saveError"));
            return false;
        }
        s.workspace = WP.normalize(cfg);
        const preview = ws.themePreview;
        if (preview) {
            const appearance = Object.assign({}, s.appearance || {});
            appearance[preview.base === "light" ? "lightPreset" : "darkPreset"] = preview.id;
            s.appearance = appearance;
        }
        AppController.appSettingsJson = JSON.stringify(s);
        if (preview && AppController.theme !== preview.base) AppController.theme = preview.base;
        return true;
    }

    function enterEdit() : void {
        if (ws.editMode) return;
        ws.themePreview = null;
        ws._draft = WP.cloneObj(ws._persisted);
        ws.selectedTarget = "";
        ws.editMode = true;
    }

    function saveDraft() : bool {
        if (ws.fileBusy) { AppController.showToast(I18n.t("ws.file.wait")); return false; }
        if (ws._draft === null) {
            ws.clearSelection();
            ws.editMode = false;
            return true;
        }
        // Never replace a layout changed by another settings editor while
        // Studio was open. Preserve unrelated settings from the latest JSON.
        if (ws._initialLayout && ws._initialLayout !== ws._persisted
                && !WP.sameLayout(ws._initialLayout, ws._persisted)) {
            if (!ws.dirty) { ws.cancelDraft(); return true; }
            AppController.showToast(I18n.t("ws.studio.changed"));
            return false;
        }
        const saved = WP.normalize(ws._draft);
        for (const page of saved.customPages) {
            if (!page.title.trim()) page.title = I18n.t("ws.tab.screen");
        }
        if (!ws._writePersisted(saved)) return false;
        ws.clearSelection();
        ws.themePreview = null;
        if (!saved.shell.bgImage) {
            AppController.clearWorkspaceBackground();
        }
        ws._draft = null;
        ws.editMode = false;
        return true;
    }

    function cancelDraft() : void {
        ws.themePreview = null;
        ws.selectedTarget = "";
        ws._draft = null;
        ws.editMode = false;
    }

    function resetToDefault(commitNow: bool) : void {
        if (commitNow) ws.themePreview = null;
        ws.selectedTarget = "";
        const def = WP.defaultConfig();
        if (commitNow) {
            if (!ws._writePersisted(def)) return;
            AppController.clearWorkspaceBackground();
            ws._draft = null;
            ws.editMode = false;
        } else {
            ws.editMode = true;
            ws._commitDraftObject(def, null);
        }
    }

    function applyPreset(presetId: string) : string {
        if (!WP.PRESETS.some(item => item.id === presetId)) return "";
        if (presetId === "dashboard")
            return ws.addCustomPage(I18n.t("ws.studio.desk"), "bolt", "dashboard");
        ws._commitDraftObject(WP.applyPresetDraft(presetId, ws._ensureDraft()));
        return "";
    }

    // The widget is portable, a reference into a particular local profile
    // is not. Apply this rule to older files on the way in, too.
    function _portableLayout(layout) {
        function clearPins(widgets) {
            for (const widget of widgets) {
                if (widget.type !== "pinnedTask" && widget.type !== "note") continue;
                widget.config[widget.type === "note" ? "noteId" : "taskId"] = "";
                delete widget.config.pinProfileId;
                delete widget.config.pinCreated;
            }
        }
        clearPins(layout.today.canvasWidgets);
        for (const key of Object.keys(layout.screens)) clearPins(layout.screens[key].widgets);
        for (const page of layout.customPages) clearPins(page.widgets);
        return layout;
    }

    function exportJsonString() : string {
        return JSON.stringify(ws._portableLayout(WP.cloneObj(ws.active)), null, 2);
    }

    function pinConfig(kind, id) {
        const owner = AppController.workspacePinOwner(kind, id, AppController.activeProfileId);
        if (!owner.profileId) return {};
        const config = { pinProfileId: owner.profileId, pinCreated: owner.created };
        config[kind === "note" ? "noteId" : "taskId"] = id;
        return config;
    }

    function pinOwner(kind: string, cfg: var): var {
        if (!cfg) return {};
        const id = String(kind === "note" ? cfg.noteId || "" : cfg.taskId || "");
        if (!id || !AppController.profiles.length) return {};
        const owner = AppController.workspacePinOwner(kind, id, String(cfg.pinProfileId || ""));
        if (!owner.profileId || (cfg.pinCreated && cfg.pinCreated !== owner.created)) return {};
        return owner;
    }

    function importJsonString(rawText: string) : bool {
        try {
            const obj = JSON.parse(String(rawText || ""));
            if (!obj || typeof obj !== "object" || !Number.isInteger(obj.version) || obj.version < 1 || obj.version > 3
                    || !obj.shell || typeof obj.shell !== "object" || Array.isArray(obj.shell)
                    || !obj.sidebar || typeof obj.sidebar !== "object" || Array.isArray(obj.sidebar)
                    || !Array.isArray(obj.customPages)) return false;
            // Validate every screen before touching the in-progress draft.
            const checked = ws._portableLayout(WP.normalize(obj, true));
            ws.editMode = true;
            ws._commitDraftObject(checked);
            return true;
        } catch (e) {
            return false;
        }
    }

    // ── Shell mutators ───────────────────────────────────────────────
    function previewTheme(id: string, base: string) : void {
        if (!ws.editMode || !id.length) return;
        const next = id === Theme.savedPresetId && base === Theme.savedSlot
            ? null : { id: id, base: base === "light" ? "light" : "dark" };
        if (JSON.stringify(next) === JSON.stringify(ws.themePreview)) return;
        ws._remember();
        ws.themePreview = next;
    }

    // Reset only the style drawer. Keep navigation, pages and their widgets.
    function resetLook() : void {
        const d = ws._ensureDraft();
        const defaults = WP.defaultConfig().shell;
        for (const key of ["cornerStyle", "surfaceStyle", "bgImage", "bgBlurImage", "bgRev", "bgBlur", "bgOpacity", "bgDim"])
            d.shell[key] = defaults[key];
        ws._commitDraftObject(d, Theme.savedPresetId === "heap-ink" && Theme.savedSlot === "dark"
                                ? null : { id: "heap-ink", base: "dark" });
    }

    function setShell(key: string, value) : void {
        const d = ws._ensureDraft();
        d.shell[key] = value;
        ws._commitDraftObject(d, ws.themePreview, key === "bgOpacity" || key === "bgDim" ? key : "");
    }

    function setSnapEnabled(on: bool) : void {
        ws.setShell("snapEnabled", !!on);
    }

    function toggleSidebarPosition() : void {
        ws.setShell("sidebarPosition", ws.sidebarRight ? "left" : "right");
    }

    function setBackgroundFromImport(res) : void {
        if (!res || !res.ok) return;
        const d = ws._ensureDraft();
        d.shell.bgImage = String(res.reference || res.imageUrl || "");
        d.shell.bgBlurImage = String(res.blurReference || res.blurUrl || "");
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

    function reorderSection(id: string, newIndex: int) : void {
        const d = ws._ensureDraft();
        const arr = d.sidebar.sections;
        let idx = -1;
        for (let i = 0; i < arr.length; i++) if (arr[i].id === id) { idx = i; break; }
        const target = Math.max(0, Math.min(arr.length - 1, newIndex));
        if (idx < 0 || idx === target) return;
        const item = arr.splice(idx, 1)[0];
        arr.splice(target, 0, item);
        ws._commitDraftObject(d);
    }

    function renameSection(id, label, icon) {
        const d = ws._ensureDraft();
        for (let i = 0; i < d.sidebar.sections.length; i++) {
            if (d.sidebar.sections[i].id === id) {
                if (label !== undefined) d.sidebar.sections[i].label = String(label);
                if (icon !== undefined) d.sidebar.sections[i].icon = String(icon);
                break;
            }
        }
        ws._commitDraftObject(d, ws.themePreview, label !== undefined ? "section:" + id : "");
    }

    function toggleSidebarBlock(key: string) : void {
        const d = ws._ensureDraft();
        d.sidebar.blocks[key] = !d.sidebar.blocks[key];
        ws._commitDraftObject(d);
    }

    // ── Today mutators ───────────────────────────────────────────────
    function setTodayCanvasMode(enabled: bool) : void {
        ws.setBuiltinCanvas("__today__", enabled);
    }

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

    // ── Custom Pages & Free Canvas Widgets (also supports "__today__") ─
    function _pageWidgetList(d, pageId: string) : var {
        if (pageId === "__today__") {
            if (!Array.isArray(d.today.canvasWidgets)) d.today.canvasWidgets = [];
            return d.today.canvasWidgets;
        }
        const id = WP.sectionForCanvas(pageId);
        if (id) return d.screens[id] ? d.screens[id].widgets : null;
        for (let i = 0; i < d.customPages.length; i++) {
            if (d.customPages[i].id === pageId) {
                if (!Array.isArray(d.customPages[i].widgets)) d.customPages[i].widgets = [];
                return d.customPages[i].widgets;
            }
        }
        return null;
    }

    function _setPageWidgetList(d, pageId: string, arr) : void {
        if (pageId === "__today__") {
            d.today.canvasWidgets = arr;
            return;
        }
        const id = WP.sectionForCanvas(pageId);
        if (id) {
            d.screens[id] = { enabled: true, widgets: arr };
            return;
        }
        for (let i = 0; i < d.customPages.length; i++) {
            if (d.customPages[i].id === pageId) {
                d.customPages[i].widgets = arr;
                return;
            }
        }
    }

    // A deleted screen may still be the target of an old link, and an
    // inactive widget may own a quick-add draft. Never recycle their ordinals.
    property double _lastIdentity: 0
    function _newId(prefix, rows) {
        let id;
        do {
            ws._lastIdentity = Math.max(Date.now(), ws._lastIdentity + 1);
            id = prefix + ws._lastIdentity.toString(36);
        } while (rows.some(row => row.id === id));
        return id;
    }

    // Choose useful defaults once, at insertion. A missing saved status
    // must stay missing until its owner deliberately chooses another.
    function _initialWidgetConfig(type, overrides) {
        const cfg = WP.cloneObj(WP.catalogEntry(type).defaultConfig || {});
        if (type === "quickAdd") cfg.defaultStatus = AppController.defaultTaskStatus();
        if (type === "miniBoard" || type === "statusColumn") {
            const statuses = WP.sequence(AppController.statuses, []);
            if (type === "statusColumn") {
                const doing = statuses.find(s => AppController.isDoingStatus(String(s.id)));
                cfg.statusId = doing ? String(doing.id) : AppController.defaultTaskStatus();
            } else if (statuses.length) {
                const open = statuses.filter(s => s.category !== "done");
                cfg.statuses = (open.length ? open : statuses).slice(0, 3).map(s => String(s.id));
            }
        }
        return Object.assign(cfg, overrides || {});
    }

    function _initialTemplate(widgets) {
        for (const widget of widgets)
            if (widget.type === "statusColumn") widget.config = ws._initialWidgetConfig(widget.type);
        return widgets;
    }

    function _appendPage(d, title, icon, templateId) {
        const pid = ws._newId("screen_", d.customPages);
        const ru = I18n.lang === "ru";
        const prefix = ru ? "Экран " : "Screen ";
        let seq = d.customPages.length + 1;
        while (d.customPages.some(page => page.title === prefix + seq)) ++seq;
        let widgets = [];
        if (templateId === "dashboard") widgets = WP.dashboardStarterWidgets(ru);
        else if (templateId === "today") widgets = WP.todayConvertedWidgets();
        d.customPages.push({
            id: pid,
            title: (title && title.trim().length > 0) ? title.trim() : prefix + seq,
            icon: icon || (templateId === "dashboard" ? "bolt" : (templateId === "today" ? "today" : "columns")),
            gridCols: 24,
            widgets: ws._initialTemplate(widgets)
        });
        return pid;
    }
    function addCustomPage(title: string, icon: string, templateId: string) : string {
        const d = ws._ensureDraft();
        const pid = ws._appendPage(d, title, icon, templateId);
        ws.selectedTarget = "";
        ws._commitDraftObject(d);
        return pid;
    }

    function duplicateCustomPage(pageId: string) : string {
        const d = ws._ensureDraft();
        let idx = -1;
        for (let i = 0; i < d.customPages.length; i++) {
            if (d.customPages[i].id === pageId) { idx = i; break; }
        }
        if (idx < 0) return "";
        const clone = WP.cloneObj(d.customPages[idx]);
        const pid = ws._newId("screen_", d.customPages);
        clone.id = pid;
        clone.title = clone.title + (I18n.lang === "ru" ? " (копия)" : " (copy)");
        for (let j = 0; j < clone.widgets.length; j++) {
            clone.widgets[j].id = ws._newId("w_" + clone.widgets[j].type + "_", clone.widgets);
        }
        d.customPages.splice(idx + 1, 0, clone);
        ws.selectedTarget = "";
        ws._commitDraftObject(d);
        return pid;
    }

    function convertTodayToCustomPage() : string {
        // Only the explicit "add six" action seeds a blank canvas.
        const d = ws._ensureDraft();
        d.today.canvasMode = true;
        if (!d.today.canvasWidgets.length) d.today.canvasWidgets = ws._initialTemplate(WP.todayConvertedWidgets());
        ws.clearSelection();
        ws._commitDraftObject(d);
        return "__today__";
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
        ws._commitDraftObject(d, ws.themePreview, patch.title !== undefined ? "page:" + pageId : "");
    }

    function deleteCustomPage(pageId: string) : void {
        ws.selectedTarget = "";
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

    function reorderCustomPage(pageId: string, newIndex: int) : void {
        const d = ws._ensureDraft();
        const arr = d.customPages;
        let idx = -1;
        for (let i = 0; i < arr.length; i++) if (arr[i].id === pageId) { idx = i; break; }
        const target = Math.max(0, Math.min(arr.length - 1, newIndex));
        if (idx < 0 || idx === target) return;
        const item = arr.splice(idx, 1)[0];
        arr.splice(target, 0, item);
        ws._commitDraftObject(d);
    }

    // Picking the first widget is one action, including a change of screen.
    // A single Undo returns to exactly the built-in view that was showing.
    function addElement(canvasId, view, type, dropX, dropY) {
        if (!ws.editMode || WP.catalogEntry(type).type !== type) return null;
        const d = ws._ensureDraft();
        let pageId = canvasId || ws.builtinKey(view);
        const createdPage = !pageId;
        if (createdPage) pageId = ws._appendPage(d, "", "columns", "");
        const widgetId = ws._appendWidget(d, pageId, type, {}, dropX, dropY);
        if (!widgetId) return null;
        ws._commitDraftObject(d);
        return {pageId, widgetId, createdPage};
    }

    function addWidget(pageId: string, type: string, extraConfig, dropX, dropY) : string {
        if (WP.catalogEntry(type).type !== type) return "";
        const d = ws._ensureDraft();
        const id = ws._appendWidget(d, pageId, type, extraConfig, dropX, dropY);
        if (!id) return "";
        ws._commitDraftObject(d);
        ws.selectWidget(id);
        return id;
    }

    function _appendWidget(d, pageId, type, extraConfig, dropX, dropY) {
        const section = WP.sectionForCanvas(pageId);
        if (pageId === "__today__") d.today.canvasMode = true;
        else if (section) {
            if (!d.screens[section]) d.screens[section] = {widgets: []};
            d.screens[section].enabled = true;
        }
        const list = ws._pageWidgetList(d, pageId);
        if (!list) return "";
        const cat = WP.catalogEntry(type);

        let maxZ = 0;
        for (let j = 0; j < list.length; j++) {
            maxZ = Math.max(maxZ, Number(list[j].z || j + 1));
        }
        const defW = WP.defaultWidgetFrac(cat);
        const defH = WP.defaultWidgetPxH(cat);
        const slot = WP.freeSlot(list, defW, defH);
        const startX = (dropX !== undefined && dropX !== null && Number(dropX) >= 0)
                       ? WP._round4(Math.max(0, Math.min(1.0 - defW, Number(dropX))))
                       : slot.x;
        const startY = (dropY !== undefined && dropY !== null && Number(dropY) >= 0)
                       ? Math.round(Math.max(0, Number(dropY)))
                       : slot.y;
        const wid = ws._newId("w_" + type + "_", list);
        const cfg = ws._initialWidgetConfig(type, extraConfig);
        list.push({
            id: wid,
            type: cat.type,
            x: startX,
            y: startY,
            w: defW,
            h: defH,
            z: maxZ + 1,
            config: cfg,
            style: WP.normalizeStyle(null, cfg)
        });
        return wid;
    }

    function updateWidget(pageId: string, widgetId: string, patch) : void {
        const d = ws._ensureDraft();
        const list = ws._pageWidgetList(d, pageId);
        if (!list) return;
        for (let j = 0; j < list.length; j++) {
            const w = list[j];
            if (w.id !== widgetId) continue;
            if (patch.x !== undefined) w.x = patch.x;
            if (patch.y !== undefined) w.y = patch.y;
            if (patch.w !== undefined) w.w = patch.w;
            if (patch.h !== undefined) w.h = patch.h;
            if (patch.z !== undefined) w.z = patch.z;
            if (patch.config && typeof patch.config === "object") {
                w.config = Object.assign({}, w.config || {}, patch.config);
            }
            if (patch.style && typeof patch.style === "object") {
                w.style = Object.assign({}, w.style || WP.normalizeStyle(null, null), patch.style);
            }
            break;
        }
        const options = patch.config || patch.style || {};
        const keys = Object.keys(options);
        const field = keys.length === 1 && ["title","heading","body","query","greeting","label","target","caption","opacity"].includes(keys[0]) ? keys[0] : "";
        ws._commitDraftObject(d, ws.themePreview, field ? JSON.stringify([pageId,widgetId,field]) : "");
    }

    function updateWidgetStyle(pageId: string, widgetId: string, stylePatch) : void {
        ws.updateWidget(pageId, widgetId, { style: stylePatch });
    }

    function duplicateWidget(pageId: string, widgetId: string) : string {
        const d = ws._ensureDraft();
        const list = ws._pageWidgetList(d, pageId);
        if (!list) return "";
        let src = null;
        let maxZ = 0;
        for (let j = 0; j < list.length; j++) {
            if (list[j].id === widgetId) src = list[j];
            maxZ = Math.max(maxZ, Number(list[j].z || j + 1));
        }
        if (!src) return "";
        const clone = WP.cloneObj(src);
        clone.id = ws._newId("w_" + clone.type + "_", list);
        const slot = WP.freeSlot(list, clone.w, clone.h);
        clone.x = slot.x;
        clone.y = slot.y;
        clone.z = maxZ + 1;
        if (clone.style) clone.style.locked = false;
        list.push(clone);
        ws.selectedTarget = "widget:" + clone.id;
        ws._commitDraftObject(d);
        return clone.id;
    }

    function setWidgetLayer(pageId: string, widgetId: string, mode: string) : void {
        const d = ws._ensureDraft();
        const list = ws._pageWidgetList(d, pageId);
        if (!list) return;
        // Qt breaks equal z values by sibling order. Incrementing or
        // clamping to 1 could leave the card on the same side of a neighbour.
        const order = list.map((w, index) => ({ widget: w, index: index }))
                          .sort((a, b) => a.widget.z - b.widget.z || a.index - b.index);
        const from = order.findIndex((entry) => entry.widget.id === widgetId);
        if (from < 0) return;
        const to = mode === "front" ? order.length - 1 : mode === "back" ? 0
                 : mode === "up" ? from + 1 : mode === "down" ? from - 1 : from;
        if (from === to || to < 0 || to >= order.length) return;
        order.splice(to, 0, order.splice(from, 1)[0]);
        for (let i = 0; i < order.length; ++i) order[i].widget.z = i + 1;
        if (order.length > 500) {
            // The schema caps z at 500. Keep the overflow stable by sibling order.
            ws._setPageWidgetList(d, pageId, order.map((entry) => entry.widget));
        }
        ws._commitDraftObject(d);
    }

    function removeWidget(pageId: string, widgetId: string) : void {
        if (ws.selectedWidgetId === widgetId) ws.selectedTarget = "";
        const d = ws._ensureDraft();
        const list = ws._pageWidgetList(d, pageId);
        if (!list) return;
        ws._setPageWidgetList(d, pageId, list.filter(w => w.id !== widgetId));
        ws._commitDraftObject(d);
    }

    function clearPageWidgets(pageId: string) : void {
        ws.selectedTarget = "";
        const d = ws._ensureDraft();
        ws._setPageWidgetList(d, pageId, []);
        ws._commitDraftObject(d);
    }
}
