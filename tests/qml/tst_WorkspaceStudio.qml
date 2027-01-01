import QtQuick
import QtQuick.Controls.Basic as QQC
import QtTest
import TodoCpp
import "qrc:/qt/qml/TodoCpp/qml/WorkspacePresets.js" as WP

TestCase {
    id: tc
    name: "WorkspaceStudio"
    when: windowShown

    property var win: null
    property string savedSettings: ""

    function initTestCase() {
        tc.savedSettings = AppController.appSettingsJson || "";
        Workspace.resetToDefault(true);
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryVerify(() => comp.status !== Component.Loading, 5000);
        compare(comp.status, Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        wait(900);
        tc.win.width = 1440;
        tc.win.height = 900;
        tc.win.requestActivate();
        AppController.currentView = "today";
        wait(100);
    }

    function cleanupTestCase() {
        Workspace.cancelDraft();
        AppController.appSettingsJson = tc.savedSettings;
        AppController.clearWorkspaceBackground();
        if (tc.win) tc.win.destroy();
    }

    function find(root, pred) {
        if (!root) return null;
        if (pred(root)) return root;
        if (root.contentItem) {
            const cr = find(root.contentItem, pred);
            if (cr) return cr;
        }
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = find(kids[i], pred);
            if (r) return r;
        }
        return null;
    }

    function byName(name) {
        const hit = find(tc.win.contentItem, function (it) { return it.objectName === name; });
        if (hit) return hit;
        if (tc.win && tc.win.QQC && tc.win.QQC.Overlay && tc.win.QQC.Overlay.overlay) {
            return find(tc.win.QQC.Overlay.overlay, function (it) { return it.objectName === name; });
        }
        return find(tc.win.contentItem ? tc.win.contentItem.parent : null, function (it) { return it.objectName === name; });
    }

    function openScreenMenu() {
        const toggle = byName("ws-btn-screen");
        tryVerify(() => toggle.visible && toggle.width > 0);
        waitForRendering(toggle);
        mouseClick(toggle);
        tryVerify(() => !!byName("ws-btn-look") && byName("ws-btn-look").visible);
    }

    function chooseScreenAction(name) {
        openScreenMenu();
        const action = byName(name);
        tryVerify(() => !!action && action.visible && action.enabled && action.width > 0, 2000, name);
        waitForRendering(action);
        mouseClick(action);
        tryVerify(() => !byName("ws-btn-look") || !byName("ws-btn-look").visible);
    }

    function test_01_default_parity_and_larger_topbar() {
        compare(Workspace.editMode, false);
        compare(Workspace.dirty, false);
        compare(Workspace.sidebarRight, false);
        compare(Workspace.snapEnabled, true);
        compare(Workspace.todayCanvasMode, false);
        compare(Workspace.customPages.length, 0);

        const sb = byName("sidebar");
        const mc = byName("main-column");
        const bar = byName("ws-studio-bar");
        verify(sb !== null && mc !== null && bar !== null);
        verify(sb.x < mc.x);
        verify(bar.implicitHeight >= 52);
        verify(!bar.visible);
        verify(byName("customize-drawer") === null);
    }

    function test_02_transactional_cancel_and_sidebar_reorder() {
        Workspace.enterEdit();
        compare(Workspace.editMode, true);
        verify(byName("ws-studio-bar").visible);
        verify(byName("ws-btn-elements").visible);
        verify(byName("sidebar-add-screen").visible);

        // Move and hide a built-in section + dock sidebar right + add a custom page
        const firstId = String(Workspace.sidebarSections[0].id);
        Workspace.moveSection(firstId, 1);
        compare(String(Workspace.sidebarSections[1].id), firstId);
        Workspace.toggleSection("docs");
        Workspace.setShell("sidebarPosition", "right");
        Workspace.setShell("cornerStyle", "soft");
        const pid = Workspace.addCustomPage("Draft Only", "bolt", "");
        verify(pid.length > 0);
        compare(Workspace.dirty, true);
        compare(Workspace.sidebarRight, true);
        tryVerify(function () { return byName("main-column").x < byName("sidebar").x; }, 2000);

        Workspace.cancelDraft();
        compare(Workspace.editMode, false);
        compare(Workspace.dirty, false);
        compare(Workspace.sidebarRight, false);
        compare(String(Workspace.sidebarSections[0].id), firstId);
        compare(Workspace.customPages.length, 0);
    }

    function test_02a_dismiss_only_the_top_layer_and_keep_the_draft() {
        Workspace.enterEdit();
        Workspace.toggleCardField("key");
        try {
            for (const kind of ["elements", "screen", "sidebar"]) {
                const content = kind === "elements" ? "ws-elements-popover-content"
                    : kind === "screen" ? "ws-btn-look" : "ws-sidebar-content";
                if (kind === "sidebar") chooseScreenAction("ws-btn-sidebar");
                else {
                    const btn = byName("ws-btn-" + kind);
                    waitForRendering(btn);
                    mouseClick(btn);
                }
                tryVerify(() => !!byName(content) && byName(content).visible, 2000, kind);
                mouseClick(tc.win.contentItem, tc.win.width - 16, tc.win.height - 18);
                tryVerify(() => !byName(content) || !byName(content).visible, 2000, kind);
                verify(Workspace.editMode && Workspace.dirty);
            }
            mouseClick(byName("ws-btn-elements"));
            tryVerify(() => !!byName("ws-elements-search") && byName("ws-elements-search").activeFocus);
            keyClick(Qt.Key_Down);
            tryVerify(() => !byName("ws-elements-search").activeFocus);
            const first = tc.win.activeFocusItem;
            verify(first.activeFocusOnTab);
            keyClick(Qt.Key_Right);
            tryVerify(() => tc.win.activeFocusItem !== first && tc.win.activeFocusItem.activeFocusOnTab);
            verify(!first.activeFocusOnTab);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !byName("ws-elements-search") || !byName("ws-elements-search").visible);
            verify(Workspace.editMode && Workspace.dirty);
            verify(!byName("layout-keep") || !byName("layout-keep").visible);
            mouseClick(byName("ws-banner-cancel"));
            tryVerify(() => !!byName("layout-keep") && byName("layout-keep").visible);
            mouseClick(byName("layout-keep"));
            tryVerify(() => !byName("layout-keep") || !byName("layout-keep").visible);
            verify(Workspace.editMode && Workspace.dirty);
            mouseClick(byName("ws-banner-cancel"));
            tryVerify(() => !!byName("layout-discard") && byName("layout-discard").visible);
            waitForRendering(byName("layout-discard"));
            mouseClick(byName("layout-discard"));
            tryCompare(Workspace, "editMode", false);
            verify(!Workspace.dirty);
        } finally {
            if (Workspace.editMode) Workspace.cancelDraft();
        }
    }

    function test_02b_exit_guard_can_cancel_and_save() {
        Workspace.enterEdit();
        const before = Workspace.cardField("key");
        Workspace.toggleCardField("key");
        let exited = false;
        tc.win.finishLayout(() => { exited = true; });
        tryVerify(() => !!byName("layout-keep") && byName("layout-keep").activeFocus);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !byName("layout-keep") || !byName("layout-keep").visible);
        verify(!exited && Workspace.dirty && Workspace.editMode);
        tc.win.finishLayout(() => { exited = true; });
        tryVerify(() => !!byName("layout-keep") && byName("layout-keep").activeFocus);
        mouseClick(byName("layout-save"));
        tryVerify(() => exited);
        verify(!Workspace.dirty && !Workspace.editMode);
        compare(Workspace.cardField("key"), !before);
        Workspace.resetToDefault(true);
    }

    function test_02c_pending_file_blocks_exit_even_before_the_first_change() {
        let exited = 0;
        Workspace.enterEdit();
        try {
            verify(!Workspace.dirty);
            Workspace._pendingFile = { kind: "open" };
            tc.win.finishLayout(() => ++exited);
            compare(exited, 0);
            verify(Workspace.editMode);
            Workspace._pendingFile = null;
            Workspace.toggleCardField("key");
            tc.win.finishLayout(() => ++exited);
            tryVerify(() => !!byName("layout-keep") && byName("layout-keep").activeFocus);
            Workspace._pendingFile = { kind: "save" };
            mouseClick(byName("layout-save"));
            verify(Workspace.dirty && Workspace.editMode);
            verify(byName("layout-save").visible);
            compare(exited, 0);
            Workspace._pendingFile = null;
            mouseClick(byName("layout-save"));
            tryCompare(Workspace, "editMode", false);
            tryVerify(() => exited === 1);
        } finally {
            Workspace._pendingFile = null;
            Workspace.resetToDefault(true);
        }
    }

    function test_02d_sidebar_typing_survives_live_preview() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        try {
            Workspace.renameSection("today", undefined, "bolt");
            chooseScreenAction("ws-btn-sidebar");
            tryVerify(() => !!byName("ws-rename-today") && byName("ws-rename-today").visible);
            const input = byName("ws-rename-today");
            mouseClick(input);
            tryVerify(() => input.activeFocus);
            for (const key of [Qt.Key_A, Qt.Key_Space, Qt.Key_B]) keyClick(key);
            verify(input.activeFocus && input === byName("ws-rename-today"));
            const section = Workspace.sidebarSections.find(s => s.id === "today");
            compare(section.label.toLowerCase(), "a b");
            compare(section.icon, "bolt");
            keyClick(Qt.Key_Escape);
            tryVerify(() => !byName("ws-sidebar-content") || !byName("ws-sidebar-content").visible);
            verify(Workspace.dirty && Workspace.editMode);
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_02e_first_pick_is_one_action_and_empty_search_recovers() {
        Workspace.resetToDefault(true);
        AppController.currentView = "board";
        Workspace.enterEdit();
        try {
            const add = byName("ws-btn-elements");
            waitForRendering(add);
            mouseClick(add);
            tryVerify(() => !!byName("ws-elements-search") && byName("ws-elements-search").activeFocus);
            const search = byName("ws-elements-search");
            verify(byName("ws-elements-hint").visible);
            search.text = "no-widget-with-this-name";
            tryVerify(() => byName("ws-elements-reset").visible);
            waitForRendering(byName("ws-elements-reset"));
            mouseClick(byName("ws-elements-reset"));
            tryVerify(() => search.activeFocus && !search.text && !!byName("ws-add-clock"));
            search.text = "clock";
            keyClick(Qt.Key_Return);
            const key = Workspace.builtinKey("board");
            tryCompare(tc.win, "_activeCanvasPageId", key);
            compare(Workspace.customPageById(key).widgets.length, 1);
            compare(Workspace.customPages.length, 0);
            mouseClick(byName("ws-history-undo"));
            tryCompare(tc.win, "_activeCanvasPageId", "");
            verify(!Workspace.canUndo && !Workspace.dirty);
            mouseClick(byName("ws-history-redo"));
            tryCompare(tc.win, "_activeCanvasPageId", key);
            compare(Workspace.customPageById(key).widgets[0].type, "clock");
        } finally {
            Workspace.cancelDraft();
            AppController.currentView = "today";
        }
    }

    function test_02f_blank_today_and_deleted_screen_identity_survive_reentry() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        try {
            Workspace.setTodayCanvasMode(true);
            compare(Workspace.todayCanvasWidgets.length, 0);
            Workspace.setTodayCanvasMode(false);
            Workspace.setTodayCanvasMode(true);
            compare(Workspace.todayCanvasWidgets.length, 0);
            const previous = Workspace.addCustomPage("Same", "columns", "");
            Workspace.deleteCustomPage(previous);
            const fresh = Workspace.addCustomPage("Same", "columns", "");
            verify(fresh.length && fresh !== previous);
            verify(!Workspace.linkInfo("page:" + previous));
            const session = Workspace.fileSession;
            Workspace.cancelDraft();
            Workspace.enterEdit();
            verify(Workspace.fileSession.length && Workspace.fileSession !== session);
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_03_free_canvas_visual_previews_and_legacy_migration() {
        // Legacy 24-col widget migrates seamlessly into normalized x,y,w,h
        const migrated = WP.normalizeWidget({ id: "leg1", type: "clock", col: 12, row: 2, w: 6, h: 4 }, 0, 24);
        compare(migrated.x, 0.5);
        compare(migrated.w, 0.25);
        compare(migrated.y, 88);
        compare(migrated.h, 176);

        // StudioElementsPopover contains a visual miniature preview for all 23 catalog types
        compare(WP.WIDGET_CATALOG.length, 23);
        Workspace.enterEdit();
        const elemBtn = byName("ws-btn-elements");
        tryVerify(() => elemBtn.visible && elemBtn.width > 0 && elemBtn.height > 0);
        waitForRendering(elemBtn);
        mouseClick(elemBtn);
        tryVerify(() => !!byName("ws-elements-popover-content") && byName("ws-elements-popover-content").visible, 2000);
        const popContent = byName("ws-elements-popover-content");
        for (let i = 0; i < WP.WIDGET_CATALOG.length; i++) {
            const t = WP.WIDGET_CATALOG[i].type;
            const pv = find(popContent, function (it) {
                return it.objectName === ("ws-preview-" + t);
            });
            verify(pv !== null, "Missing visual preview for " + t);
        }
        keyClick(Qt.Key_Escape);
        wait(60);

        // Create free canvas screen and place widgets with normalized geometry
        const pid = Workspace.addCustomPage("Ops Desk", "bolt", "dashboard");
        tc.win.activeCustomPageId = pid;
        wait(100);
        verify(byName("custom-dashboard-view") !== null);

        const cId = Workspace.addWidget(pid, "clock", {}, 0.42, 180);
        const rId = Workspace.addWidget(pid, "progressRing", {}, 0.1, 220);
        verify(cId.length > 0 && rId.length > 0);
        compare(Workspace.selectedTarget, "widget:" + rId);
        tryVerify(function () {
            const insp = byName("ws-element-inspector");
            return insp !== null && insp.visible && insp.width > 200;
        }, 2000);

        // Toggle magnetic snap, customize style & duplicate page cleanly
        Workspace.setSnapEnabled(false);
        compare(Workspace.snapEnabled, false);
        Workspace.updateWidgetStyle(pid, cId, { surface: "glass", opacity: 0.75, accentColor: "#6366f1", textScale: "lg", title: "Local Clock" });
        const dupPageId = Workspace.duplicateCustomPage(pid);
        verify(dupPageId.length > 0);
        compare(Workspace.customPages.length, 2);

        Workspace.saveDraft();
        compare(Workspace.editMode, false);
        compare(Workspace.selectedTarget, "");
        const parsed = JSON.parse(AppController.appSettingsJson || "{}");
        verify(!!parsed.workspace);
        compare(parsed.workspace.shell.snapEnabled, false);
        compare(parsed.workspace.customPages.length, 2);
    }

    function test_03a_reject_ambiguous_imports_but_keep_the_original_local_widgets() {
        Workspace.enterEdit();
        try {
            const page = Workspace.addCustomPage("Unsubmitted", "columns", "");
            Workspace.addWidget(page, "clock", {});
            const before = Workspace.exportJsonString();
            const rejected = function (edit) {
                const raw = JSON.parse(before);
                edit(raw);
                verify(!Workspace.importJsonString(JSON.stringify(raw)));
                compare(Workspace.exportJsonString(), before);
                verify(Workspace.dirty && Workspace.editMode);
            };
            const dup = [{id:"same", type:"clock"}, {id:"same", type:"note"}];
            rejected((raw) => raw.customPages[0].widgets = dup);
            rejected((raw) => raw.today.canvasWidgets = dup);
            rejected((raw) => raw.screens.docs = {enabled: true, widgets: dup});
            rejected((raw) => raw.customPages[0].id = "__today__");
            rejected((raw) => raw.customPages.push({id:"A B", widgets:[]}, {id:"A_B", widgets:[]}));
            rejected((raw) => raw.customPages[0].widgets = [{id:"x", type:"unsupported"}]);
            const legacy = WP.normalize({ customPages: [{id:"A B", widgets:dup}, {id:"A_B", widgets:[]}] });
            compare(legacy.customPages.length, 2);
            verify(legacy.customPages[0].id !== legacy.customPages[1].id);
            const widgets = legacy.customPages[0].widgets;
            compare(widgets.length, 2);
            verify(widgets[0].id !== widgets[1].id);
            compare(JSON.stringify(WP.normalize(legacy)), JSON.stringify(legacy));
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_03b_templates_leave_custom_work_and_builtin_replacements_intact() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        try {
            const page = Workspace.addCustomPage("My space", "pen", "");
            const widget = Workspace.addWidget(page, "clock", {}, 0.41, 2048);
            Workspace.addWidget(Workspace.builtinKey("board"), "divider", {}, 0.1, 200);
            Workspace.setTodayCanvasMode(true);
            Workspace.setSnapEnabled(false);
            Workspace.renameSection("notes", "Daily notes", "pen");
            Workspace.toggleCardField("timer");
            const screens = JSON.stringify(Workspace.active.screens);
            const custom = JSON.stringify(Workspace.customPageById(page));
            const newPage = Workspace.applyPreset("dashboard");
            verify(newPage && page !== newPage);
            compare(Workspace.customPages.length, 2);
            compare(Workspace.customPageById(newPage).widgets.length, 4);
            verify(!Workspace.cardField("timer"));
            Workspace.undoLayout();
            compare(Workspace.customPages.length, 1);
            compare(Workspace.customPageById(page).widgets[0].id, widget);
            for (const id of ["ide","zen","lead","default"]) {
                Workspace.applyPreset(id);
                compare(JSON.stringify(Workspace.customPageById(page)), custom);
                compare(JSON.stringify(Workspace.active.screens), screens);
                verify(Workspace.todayCanvasMode && !Workspace.todayCanvasWidgets.length);
                verify(!Workspace.snapEnabled);
                const notes = Workspace.sidebarSections.find(item => item.id === "notes");
                compare(notes.label, "Daily notes");
                compare(notes.icon, "pen");
            }
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_03c_save_does_not_replace_a_concurrently_changed_layout_or_newer_schema() {
        const before = AppController.appSettingsJson;
        try {
            Workspace.resetToDefault(true);
            Workspace.enterEdit();
            const page = Workspace.addCustomPage("In progress", "calendar", "");
            const current = JSON.parse(AppController.appSettingsJson);
            current.workspace.shell.sidebarPosition = "right";
            AppController.appSettingsJson = JSON.stringify(current);
            verify(!Workspace.saveDraft());
            verify(Workspace.editMode && Workspace.dirty && Workspace.customPageById(page));
            compare(JSON.parse(AppController.appSettingsJson).workspace.shell.sidebarPosition, "right");
            Workspace.cancelDraft();
            current.workspace.version = 100;
            AppController.appSettingsJson = JSON.stringify(current);
            Workspace.enterEdit();
            Workspace.toggleCardField("due");
            verify(!Workspace.saveDraft());
            verify(Workspace.dirty && Workspace.editMode);
            compare(JSON.parse(AppController.appSettingsJson).workspace.version, 100);
        } finally {
            Workspace.cancelDraft();
            AppController.appSettingsJson = before;
        }
    }

    function test_03d_one_undo_for_typing_keeps_the_previous_operation() {
        Workspace.enterEdit();
        try {
            const page = Workspace.addCustomPage("Tasks", "columns", "");
            for (const title of ["T", "To", "Tod", "Toda", "Today"])
                Workspace.updateCustomPage(page, {title});
            Workspace.undoLayout();
            compare(Workspace.customPageById(page).title, "Tasks");
            Workspace.redoLayout();
            compare(Workspace.customPageById(page).title, "Today");
            Workspace.updateCustomPage(page, {title:"Now"});
            Workspace.undoLayout();
            compare(Workspace.customPageById(page).title, "Today");
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_04_today_inplace_canvas_zero_autoclone_and_selection() {
        Workspace.resetToDefault(true);
        AppController.markWelcomeSeen();
        tc.win.activeCustomPageId = "";
        AppController.currentView = "today";
        wait(120);

        // Classic Today click-to-select opens universal slide-in inspector without changing tab
        Workspace.enterEdit();
        compare(Workspace.customPages.length, 0);
        Workspace.selectTarget("today:inProgress");
        tryVerify(function () {
            const insp = byName("ws-element-inspector");
            return insp !== null && insp.visible && insp.width > 200;
        }, 2000);

        // First clearSelection() clears target without cancelling Edit Mode
        Workspace.clearSelection();
        compare(Workspace.selectedTarget, "");
        compare(Workspace.editMode, true);
        tryVerify(function () {
            const insp = byName("ws-element-inspector");
            return insp !== null && insp.width === 0;
        }, 1000);

        // Convert Today in-place to free canvas -> edits "__today__" with ZERO duplicate custom tab
        const convId = Workspace.convertTodayToCustomPage();
        compare(convId, "__today__");
        compare(Workspace.todayCanvasMode, true);
        compare(Workspace.customPages.length, 0);
        compare(Workspace.todayCanvasWidgets.length, 6);
        tryVerify(function () {
            const cd = byName("custom-dashboard-view");
            return cd !== null && cd.visible && cd.pageId === "__today__" && cd.width > 0;
        }, 2000);

        // Adding a widget onto "__today__" still creates 0 customPages
        const wid = Workspace.addWidget("__today__", "clock", {}, 0.25, 140);
        verify(wid.length > 0);
        compare(Workspace.todayCanvasWidgets.length, 7);
        compare(Workspace.customPages.length, 0);

        // Picking an element on non-canvas view (e.g. Board) does NOT auto-create a duplicate tab
        AppController.currentView = "board";
        wait(100);
        const beforeCount = Workspace.customPages.length;
        const bar = byName("ws-studio-bar");
        bar.elementPicked("banner", -1, -1);
        compare(Workspace.customPages.length, beforeCount);
        compare(tc.win.activeCustomPageId, "");

        // Switch back to Today & verify empty-screen recovery on Today canvas
        AppController.currentView = "today";
        wait(100);
        Workspace.clearPageWidgets("__today__");
        Workspace.saveDraft();
        tryVerify(() => byName("custom-page-customize").visible);
        verify(!byName("custom-page-empty-recovery").visible);
        mouseClick(byName("custom-page-customize"));
        tryVerify(() => byName("ws-recovery-add").visible);
        openScreenMenu();
        verify(byName("ws-screen-mode").visible);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !byName("ws-btn-look") || !byName("ws-btn-look").visible);
        Workspace.cancelDraft();
        verify(byName("sidebar-more").visible);
        mouseClick(byName("sidebar-more"));
        tryVerify(() => !!byName("sidebar-customize") && byName("sidebar-customize").visible);
        keyClick(Qt.Key_Escape);
    }

    function test_04b_replace_each_section_and_restore_without_losing_widgets() {
        Workspace.resetToDefault(true);
        const views = ["today", "board", "notes", "week", "docs"];
        for (const view of views) {
            AppController.currentView = view;
            compare(tc.win._activeCanvasPageId, "");
            Workspace.enterEdit();
            const key = Workspace.builtinKey(view);
            verify(key.length > 0);
            chooseScreenAction("ws-screen-mode");
            tryCompare(tc.win, "_activeCanvasPageId", key);
            compare(Workspace.customPageById(key).widgets.length, 0);
            byName("ws-studio-bar").elementPicked("clock", -1, -1);
            Workspace.saveDraft();
            compare(Workspace.customPages.length, 0);
            compare(Workspace.customPageById(key).widgets.length, 1);
            tryVerify(() => byName("ws-widget-clock") !== null);
        }
        compare(Workspace.canvasForView("list"), Workspace.builtinKey("board"));
        compare(Workspace.canvasForView("month"), Workspace.builtinKey("day"));
        compare(Workspace.canvasForView("settings"), "");
        tc.win.showOriginal("notes");
        compare(tc.win._activeCanvasPageId, "");
        tc.win.runCommand("view.notes");
        compare(tc.win._activeCanvasPageId, Workspace.builtinKey("notes"));
        Workspace.enterEdit();
        for (const view of views) {
            const key = Workspace.builtinKey(view);
            Workspace.setBuiltinCanvas(key, false);
            compare(Workspace.canvasForView(view), "");
            Workspace.setBuiltinCanvas(key, true);
            compare(Workspace.customPageById(key).widgets[0].type, "clock");
            Workspace.clearPageWidgets(key);
        }
        Workspace.cancelDraft();
        for (const view of views)
            compare(Workspace.customPageById(Workspace.builtinKey(view)).widgets.length, 1);
    }

    function pickWidget(button, type) {
        mouseClick(byName(button));
        tryVerify(() => !!byName("ws-elements-search") && byName("ws-elements-search").activeFocus);
        const search = byName("ws-elements-search");
        search.text = type;
        tryVerify(() => !!byName("ws-add-" + type) && byName("ws-add-" + type).visible);
        const card = byName("ws-add-" + type);
        waitForRendering(card);
        mouseClick(card);
        tryVerify(() => !!byName("ws-widget-" + type));
        tryVerify(() => !byName("ws-elements-popover-content") || !byName("ws-elements-popover-content").visible);
    }

    function test_04c_empty_screen_and_independent_instances() {
        Workspace.resetToDefault(true);
        AppController.currentView = "today";
        const add = byName("sidebar-add-screen");
        tryVerify(() => add.visible);
        waitForRendering(add);
        mouseClick(add);
        tryVerify(() => Workspace.editMode && tc.win.activeCustomPageId.length > 0);
        const pid = tc.win.activeCustomPageId;
        compare(Workspace.customPageById(pid).widgets.length, 0);
        tryVerify(() => !!byName("ws-recovery-add") && byName("ws-recovery-add").visible);
        const title = byName("ws-screen-title");
        title.forceActiveFocus();
        title.selectAll();
        keyClick(Qt.Key_A);
        keyClick(Qt.Key_B);
        Workspace.saveDraft();
        compare(Workspace.customPageById(pid).title.toLowerCase(), "ab");
        compare(Workspace.customPageById(pid).widgets.length, 0);
        verify(!byName("custom-page-empty-recovery").visible);
        mouseClick(byName("sidebar-edit-screens"));
        tryVerify(() => Workspace.editMode);
        pickWidget("ws-recovery-add", "statusColumn");
        pickWidget("ws-btn-elements", "dayPlan");
        pickWidget("ws-btn-elements", "statusColumn");
        const list = Workspace.customPageById(pid).widgets;
        compare(list.length, 3);
        verify(list[0].x + list[0].w <= list[1].x);
        verify(list[0].id !== list[2].id);
        Workspace.updateWidget(pid, list[2].id, { config: { statusId: "todo" } });
        for (const id of WP.DEFAULT_SECTION_IDS) Workspace.toggleSection(id);
        Workspace.saveDraft();
        const saved = Workspace.customPageById(pid);
        compare(saved.widgets[0].config.statusId, "prog");
        compare(saved.widgets[2].config.statusId, "todo");
        verify(byName("sidebar-edit-screens").visible);
        Workspace.enterEdit();
        Workspace.clearPageWidgets(pid);
        Workspace.saveDraft();
        compare(Workspace.customPageById(pid).widgets.length, 0);
        verify(byName("custom-page-customize").visible);
        Workspace.resetToDefault(true);
    }

    function test_04ca_week_strip_opens_an_actual_day_even_when_calendar_is_replaced() {
        Workspace.resetToDefault(true);
        const previous = AppController.selectedDate;
        const view = AppController.currentView;
        try {
            AppController.currentView = "day";
            Workspace.enterEdit();
            Workspace.setBuiltinCanvas(Workspace.builtinKey("day"), true);
            const page = Workspace.addCustomPage("Week", "calendar", "");
            Workspace.addWidget(page, "miniCalendar", {}, 0, 0);
            tc.win.activeCustomPageId = page;
            verify(Workspace.saveDraft());
            const day = new Date(AppController.today);
            day.setDate(day.getDate() + 1);
            const button = "studio-week-" + Qt.formatDate(day, "yyyy-MM-dd");
            tryVerify(() => !!byName(button) && byName(button).visible && byName(button).enabled);
            waitForRendering(byName(button));
            mouseClick(byName(button));
            tryCompare(tc.win, "_activeCanvasPageId", "");
            compare(AppController.currentView, "day");
            compare(Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd"), Qt.formatDate(day, "yyyy-MM-dd"));
            compare(Workspace.canvasForView("day"), Workspace.builtinKey("day"));
        } finally {
            Workspace.resetToDefault(true);
            AppController.currentView = view;
            AppController.selectedDate = previous;
        }
    }

    function test_04cb_screen_link_opens_builtin_lens_and_mouse_back_returns_to_source_canvas() {
        Workspace.resetToDefault(true);
        const view = AppController.currentView;
        try {
            tc.win.runCommand("view.today");
            Workspace.enterEdit();
            const tasks = Workspace.builtinKey("board");
            Workspace.setBuiltinCanvas(tasks, true);
            Workspace.addWidget(tasks, "quickLinks", {items:[{target:"view:list"}]}, 0, 0);
            const page = Workspace.addCustomPage("Planning", "calendar", "");
            Workspace.addWidget(page, "actionButton", {action:"openView",target:"view:board"}, 0, 0);
            tc.win.activeCustomPageId = page;
            verify(Workspace.saveDraft());
            tryVerify(() => !!byName("studio-action-button") && byName("studio-action-button").visible);
            waitForRendering(byName("studio-action-button"));
            mouseClick(byName("studio-action-button"));
            tryCompare(AppController, "currentView", "board");
            tryCompare(tc.win, "_activeCanvasPageId", "");
            tryVerify(() => tc.win._navPlace.original);
            const host = tc.win.contentItem;
            mouseClick(host, host.width / 2, host.height / 2, Qt.BackButton);
            tryCompare(tc.win, "_activeCanvasPageId", page);
            tc.win.runCommand("view.list");
            tryCompare(tc.win, "_activeCanvasPageId", tasks);
            const link = "studio-link-view:list";
            tryVerify(() => !!byName(link) && byName(link).visible);
            waitForRendering(byName(link));
            mouseClick(byName(link));
            tryCompare(tc.win, "_activeCanvasPageId", "");
            tryVerify(() => tc.win._navPlace.original);
            mouseClick(host, host.width / 2, host.height / 2, Qt.BackButton);
            tryCompare(tc.win, "_activeCanvasPageId", tasks);
        } finally {
            Workspace.resetToDefault(true);
            tc.win.runCommand("view." + view);
        }
    }

    function test_04cd_keyboard_entry_and_wheel_position_survive_back_and_forward() {
        const view = AppController.currentView;
        Workspace.resetToDefault(true);
        try {
            AppController.currentView = "board";
            Workspace.enterEdit();
            const blank = Workspace.addCustomPage("Start here", "columns", "");
            const tall = Workspace.addCustomPage("Long page", "columns", "");
            Workspace.addWidget(tall, "clock", {}, 0, 0);
            Workspace.addWidget(tall, "quickAdd", {}, 0, 1650);
            verify(Workspace.saveDraft());
            const host = tc.win.contentItem;
            const back = () => mouseClick(host, 50, 50, Qt.BackButton);
            const focus = name => !!byName(name) && byName(name).activeFocus && byName(name).visible;
            tc.win.activeCustomPageId = blank;
            tryVerify(() => focus("custom-page-customize"));
            keyClick(Qt.Key_Return);
            tryVerify(() => Workspace.editMode && tc.win.activeFocusItem?.parent === byName("ws-btn-elements"));
            keyClick(Qt.Key_Return);
            tryVerify(() => focus("ws-elements-search"));
            back();
            tryVerify(() => !byName("ws-elements-search") || !byName("ws-elements-search").visible);
            verify(Workspace.editMode);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !Workspace.editMode && focus("custom-page-customize"));

            tc.win.activeCustomPageId = tall;
            const scroll = () => byName("ws-grid-scroll")?.viewport;
            tryVerify(() => scroll() && scroll().contentHeight > scroll().height + 450);
            waitForRendering(scroll());
            mouseWheel(scroll(), scroll().width - 48, 80, 0, -840);
            tryVerify(() => scroll().contentY > 50);
            wait(ScrollFeel.duration + 60);
            const y = scroll().contentY;
            keyClick(Qt.Key_C, Qt.ControlModifier | Qt.AltModifier);
            tryCompare(Workspace, "editMode", true);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !Workspace.editMode && tc.win.activeFocusItem?.visible);
            tryCompare(scroll(), "contentY", y);
            back();
            tryCompare(tc.win, "activeCustomPageId", blank);
            tryVerify(() => focus("custom-page-customize"));
            mouseClick(host, 50, 50, Qt.ForwardButton);
            tryCompare(tc.win, "activeCustomPageId", tall);
            tryVerify(() => scroll() && Math.abs(scroll().contentY - y) < 1);
        } finally {
            Workspace.cancelDraft();
            Workspace.resetToDefault(true);
            tc.win.runCommand("view." + view);
        }
    }

    function test_04cc_remove_missing_column_save_an_empty_board_and_choose_again() {
        Workspace.resetToDefault(true);
        try {
            Workspace.enterEdit();
            const page = Workspace.addCustomPage("Planning", "columns", "");
            tc.win.activeCustomPageId = page;
            const id = Workspace.addWidget(page, "miniBoard", {statuses:["missing-studio-column"]}, 0, 0);
            const remove = "studio-remove-column-missing-studio-column";
            tryVerify(() => !!byName(remove) && byName(remove).visible);
            waitForRendering(byName(remove));
            mouseClick(byName(remove));
            tryVerify(() => Workspace.selectedWidget(page).config.statuses.length === 0);
            verify(Workspace.saveDraft());
            tryVerify(() => !!byName("studio-choose-columns") && byName("studio-choose-columns").enabled);
            const choose = byName("studio-choose-columns");
            waitForRendering(choose);
            mouseClick(choose);
            tryVerify(() => Workspace.editMode && Workspace.selectedWidgetId === id);
            const sid = AppController.defaultTaskStatus();
            const row = byName("studio-select-column-" + sid);
            verify(row && row.visible);
            row.toggled(true);
            compare(Workspace.selectedWidget(page).config.statuses[0], sid);
            row.toggled(false);
            compare(Workspace.selectedWidget(page).config.statuses.length, 0);
            Workspace.undoLayout();
            compare(Workspace.customPageById(page).widgets[0].config.statuses[0], sid);
        } finally {
            Workspace.cancelDraft();
            Workspace.resetToDefault(true);
        }
    }

    function test_04d_every_catalog_type_loads() {
        const c = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/StudioWidgetBody.qml");
        compare(c.status, Component.Ready, c.errorString());
        for (const item of WP.WIDGET_CATALOG) {
            const body = c.createObject(tc.win.contentItem, { width: 360, height: 330,
                                        widget: WP.normalizeWidget({ type: item.type }, 1, 24) });
            verify(!!body);
            const loader = find(body, it => it.objectName === "ws-body-loader");
            verify(!!loader && !!loader.item, item.type);
            body.destroy();
        }
    }

    function test_04da_keyboard_selection_context_and_locked_geometry() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        try {
            const pid = Workspace.addCustomPage("Keyboard", "clock", "");
            tc.win.activeCustomPageId = pid;
            const id = Workspace.addWidget(pid, "quickAdd", {}, 0, 0);
            Workspace.updateWidgetStyle(pid, id, {locked:true});
            Workspace.clearSelection();
            tryVerify(() => !!byName("ws-card-select-quickAdd") && !!byName("studio-quick-add"));
            const surface = byName("ws-card-select-quickAdd");
            verify(!byName("studio-quick-add").enabled, "Tab must not reach a live action behind the selection layer");
            verify(surface.activeFocusOnTab);
            surface.forceActiveFocus(Qt.TabFocusReason);
            tryCompare(surface, "activeFocus", true);
            compare(Workspace.selectedWidgetId, "");
            keyClick(Qt.Key_Return);
            tryCompare(Workspace, "selectedWidgetId", id);
            const before = Workspace.exportJsonString();
            surface.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Right, Qt.ShiftModifier);
            compare(Workspace.exportJsonString(), before, "locked geometry cannot resize by key either");
            keyClick(Qt.Key_F10, Qt.ShiftModifier);
            const menu = findChild(tc.win.activeViewItem(), "ws-widget-context-menu");
            tryCompare(menu, "opened", true);
            compare(menu.targetWidget.id, id);
            keyClick(Qt.Key_Escape);
            tryCompare(menu, "visible", false);
            compare(Workspace.selectedWidgetId, id);
        } finally {
            Workspace.resetToDefault(true);
        }
    }

    function test_04db_send_to_back_and_single_steps_are_not_z_ties() {
        Workspace.enterEdit();
        try {
            const pid = Workspace.addCustomPage("Overlap", "clock", "");
            const a = Workspace.addWidget(pid, "clock", {}, 0, 0);
            const b = Workspace.addWidget(pid, "clock", {}, 0, 0);
            const c = Workspace.addWidget(pid, "clock", {}, 0, 0);
            const order = () => Workspace.customPageById(pid).widgets.slice().sort((x,y) => x.z-y.z).map(x => x.id);
            Workspace.setWidgetLayer(pid, c, "back");
            compare(order(), [c,a,b]);
            Workspace.setWidgetLayer(pid, c, "up");
            compare(order(), [a,c,b]);
            Workspace.setWidgetLayer(pid, b, "down");
            compare(order(), [a,b,c]);
            Workspace.undoLayout();
            compare(order(), [a,c,b]);
        } finally {
            Workspace.resetToDefault(true);
        }
    }

    function test_04e_drag_and_resize_keep_layout() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        const pid = Workspace.addCustomPage("Anywhere", "clock", "");
        tc.win.activeCustomPageId = pid;
        Workspace.addWidget(pid, "clock", {}, 0, 0);
        Workspace.clearSelection();
        tryVerify(() => !!byName("ws-card-select-clock"));
        const surface = byName("ws-card-select-clock");
        verify(!find(byName("ws-widget-clock"), it => it.edge === "se"), "an idle card has no resize targets");
        waitForRendering(surface);
        const dash = byName("custom-dashboard-view");
        const original = JSON.stringify(Workspace.customPageById(pid).widgets[0]);
        mousePress(surface, 40, 40, Qt.LeftButton);
        mouseMove(surface, 78, 70);
        tryVerify(() => dash._dragActive);
        keyClick(Qt.Key_Escape);
        mouseRelease(surface, 78, 70, Qt.LeftButton);
        verify(!dash._dragActive && Workspace.editMode);
        compare(JSON.stringify(Workspace.customPageById(pid).widgets[0]), original);
        mouseDrag(surface, 40, 40, 80, 90);
        tryVerify(() => Workspace.customPageById(pid).widgets[0].y > 40);
        compare(Workspace.selectedWidgetId, "");
        const card = byName("ws-widget-clock");
        mouseClick(card);
        const inspector = byName("ws-element-inspector");
        tryVerify(() => inspector.width === inspector.drawerWidth);
        const handle = find(card, it => it.edge === "se");
        verify(!!handle && handle.visible);
        const before = WP.cloneObj(Workspace.customPageById(pid).widgets[0]);
        mouseDrag(handle, handle.width / 2, handle.height / 2, 60, 60);
        const after = Workspace.customPageById(pid).widgets[0];
        verify(after.w > before.w && after.h > before.h);
        Workspace.saveDraft();
        compare(Workspace.customPageById(pid).widgets[0].h, after.h);
        Workspace.resetToDefault(true);
    }

    function test_04f_growing_screen() {
        const list = [];
        for (let i = 0; i < 32; ++i) {
            const slot = WP.freeSlot(list, 1, 420);
            const w = WP.normalizeWidget({ type: "clock", x: slot.x, y: slot.y, w: 1, h: 420 }, i, 24);
            if (i) verify(w.y >= list[i - 1].y + 420);
            list.push(w);
        }
    }

    function test_04g_scroll_stays_with_its_screen() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        const a = Workspace.addCustomPage("Tall A", "bolt", "");
        const b = Workspace.addCustomPage("Tall B", "bolt", "");
        for (const id of [a, b]) Workspace.addWidget(id, "clock", {}, 0, 1700);
        Workspace.saveDraft();
        tc.win.activeCustomPageId = a;
        tryVerify(() => !!byName("ws-grid-scroll") && byName("ws-grid-scroll").visible);
        const scroll = byName("ws-grid-scroll").viewport;
        tryVerify(() => scroll.contentHeight > scroll.height + 350);
        waitForRendering(scroll);
        scroll.contentY = 320;
        scroll.movementEnded();
        tc.win.activeCustomPageId = b;
        tryVerify(() => byName("ws-grid-scroll").viewport.contentY === 0);
        tc.win.activeCustomPageId = a;
        tryVerify(() => byName("ws-grid-scroll").viewport.contentY === 320);
        verify(!Workspace.dirty);
        tc.win.activeCustomPageId = "";
    }

    function test_04h_layout_undo_is_local_and_preserves_earlier_edits() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        const page = Workspace.addCustomPage("Temp", "bolt", "");
        const widget = Workspace.addWidget(page, "clock", {}, 0, 0);
        tc.win.activeCustomPageId = page;
        tryVerify(() => !!byName("ws-widget-clock"));
        Workspace.removeWidget(page, widget);
        compare(Workspace.customPageById(page).widgets.length, 0);
        byName("custom-dashboard-view").forceActiveFocus();
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(() => Workspace.customPageById(page).widgets.length === 1);
        compare(Workspace.customPageById(page).widgets[0].id, widget);
        verify(Workspace.canRedo);
        mouseClick(byName("ws-history-redo"));
        tryVerify(() => Workspace.customPageById(page).widgets.length === 0);
        Workspace.undoLayout();
        Workspace.deleteCustomPage(page);
        verify(!Workspace.customPageById(page));
        Workspace.undoLayout();
        compare(Workspace.customPageById(page).widgets[0].id, widget);
        Workspace.toggleCardField("key");
        verify(!Workspace.canRedo);
        Workspace.cancelDraft();
        verify(!Workspace.canUndo && !Workspace.canRedo);
        tc.win.activeCustomPageId = "";
    }

    function test_05_card_fields_and_json_roundtrip() {
        Workspace.resetToDefault(true);
        Workspace.enterEdit();
        Workspace.toggleCardField("key");
        Workspace.toggleListCol("date");
        compare(Workspace.cardField("key"), false);
        compare(Workspace.listCol("date"), false);

        const exported = Workspace.exportJsonString();
        verify(exported.length > 20);
        Workspace.cancelDraft();
        compare(Workspace.cardField("key"), true);

        verify(Workspace.importJsonString(exported));
        compare(Workspace.editMode, true);
        compare(Workspace.cardField("key"), false);
        compare(Workspace.listCol("date"), false);
        Workspace.resetToDefault(true);
    }

    function test_06_style_dock_previews_and_cancels_without_writes() {
        const before = AppController.appSettingsJson;
        const mode = AppController.theme;
        const initial = Theme.activePresetId;
        Workspace.enterEdit();
        chooseScreenAction("ws-btn-look");
        const inspector = byName("ws-element-inspector");
        tryVerify(() => inspector.width === inspector.drawerWidth && byName("ws-look-panel") !== null);
        verify(!byName("ws-look-other").expanded);
        verify(!byName("ws-look-transfer").expanded);
        const next = initial === "linen" ? "deepwater" : "linen";
        const tile = byName("ws-theme-" + next);
        tryVerify(() => tile.visible && tile.width > 0);
        mouseClick(tile);
        compare(Theme.activePresetId, next);
        verify(Workspace.dirty, "a theme-only change must be saveable");
        compare(AppController.theme, mode);
        compare(AppController.appSettingsJson, before);
        Workspace.setShell("cornerStyle", "soft");
        Workspace.setShell("surfaceStyle", "outlined");
        Workspace.clearSelection();
        compare(Theme.activePresetId, next, "closing the panel lost the preview");
        Workspace.cancelDraft();
        compare(Theme.activePresetId, initial);
        compare(AppController.theme, mode);
        compare(AppController.appSettingsJson, before);
        compare(Workspace.cornerStyle, "normal");
        compare(Workspace.surfaceStyle, "filled");
    }

    function test_compact_bar_keeps_style_and_save_in_the_window() {
        const w = tc.win.width;
        Workspace.enterEdit();
        try {
            tc.win.width = 480;
            const bar = byName("ws-studio-bar");
            const save = byName("ws-banner-save");
            tryVerify(() => bar.compactBar && save.visible && save.width > 0);
            tryVerify(() => save.mapToItem(tc.win.contentItem, save.width, 0).x <= tc.win.width);
            verify(byName("ws-banner-cancel").visible && bar.visible);
            chooseScreenAction("ws-btn-look");
            tryVerify(() => Workspace.selectedTarget === "look" && !!byName("ws-look-panel"));
            verify(save.visible && save.enabled);
        } finally {
            tc.win.width = w;
            Workspace.cancelDraft();
        }
    }

    function test_07_style_saves_only_the_last_choice_and_keeps_other_settings() {
        const before = AppController.appSettingsJson;
        const mode = AppController.theme;
        try {
            AppController.theme = "system";
            Workspace.enterEdit();
            Workspace.setShell("sidebarPosition", "right");
            Workspace.setShell("cornerStyle", "soft");
            Workspace.resetLook();
            compare(Workspace.cornerStyle, "normal");
            verify(Workspace.sidebarRight);
            Workspace.previewTheme("deepwater", "dark");
            Workspace.previewTheme("linen", "light");
            const existing = JSON.parse(before);
            const originalDark = (existing.appearance || {}).darkPreset;
            const extra = Object.assign({}, existing, { unrelated: 42 });
            AppController.appSettingsJson = JSON.stringify(extra);
            Workspace.saveDraft();
            const saved = JSON.parse(AppController.appSettingsJson);
            compare(saved.appearance.lightPreset, "linen");
            compare(saved.appearance.darkPreset, originalDark);
            compare(saved.unrelated, 42);
            compare(AppController.theme, "light");
            compare(Theme.activePresetId, "linen");
            compare(Workspace.themePreview, null);
            verify(!Workspace.dirty);
        } finally {
            Workspace.cancelDraft();
            AppController.appSettingsJson = before;
            AppController.theme = mode;
        }
    }
}
