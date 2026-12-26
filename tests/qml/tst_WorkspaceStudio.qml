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
            return cd !== null && cd.visible && cd.pageId === "__today__";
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
        tryVerify(function () {
            const rec = byName("custom-page-empty-recovery");
            return rec !== null && rec.visible;
        }, 2000);
        verify(byName("ws-recovery-add").visible);
        verify(byName("ws-recovery-default").visible);
        verify(byName("sidebar-more").visible);
        mouseClick(byName("sidebar-more"));
        tryVerify(() => !!byName("sidebar-customize") && byName("sidebar-customize").visible);
        keyClick(Qt.Key_Escape);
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
        const btn = byName("ws-btn-look");
        tryVerify(() => btn.visible && btn.width > 0);
        waitForRendering(btn);
        mouseClick(btn);
        const inspector = byName("ws-element-inspector");
        tryVerify(() => inspector.width === inspector.drawerWidth && byName("ws-look-panel") !== null);
        verify(!byName("ws-look-other").expanded);
        verify(!byName("ws-look-transfer").expanded);
        const next = initial === "paper-warm" ? "tokyo-night" : "paper-warm";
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
            const look = byName("ws-btn-look");
            tryVerify(() => look.iconOnly && save.iconOnly);
            tryVerify(() => save.mapToItem(tc.win.contentItem, save.width, 0).x <= tc.win.width);
            verify(look.visible && byName("ws-banner-cancel").visible && bar.visible);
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
            Workspace.previewTheme("tokyo-night", "dark");
            Workspace.previewTheme("paper-warm", "light");
            const existing = JSON.parse(before);
            const originalDark = (existing.appearance || {}).darkPreset;
            const extra = Object.assign({}, existing, { unrelated: 42 });
            AppController.appSettingsJson = JSON.stringify(extra);
            Workspace.saveDraft();
            const saved = JSON.parse(AppController.appSettingsJson);
            compare(saved.appearance.lightPreset, "paper-warm");
            compare(saved.appearance.darkPreset, originalDark);
            compare(saved.unrelated, 42);
            compare(AppController.theme, "light");
            compare(Theme.activePresetId, "paper-warm");
            compare(Workspace.themePreview, null);
            verify(!Workspace.dirty);
        } finally {
            Workspace.cancelDraft();
            AppController.appSettingsJson = before;
            AppController.theme = mode;
        }
    }
}
