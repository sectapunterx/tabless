import QtQuick
import QtTest
import TodoCpp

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
        tryCompare(comp, "status", Component.Ready, 5000);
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
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = find(kids[i], pred);
            if (r) return r;
        }
        return null;
    }

    function byName(name) {
        return find(tc.win.contentItem, function (it) { return it.objectName === name; });
    }

    function test_01_default_parity_and_topbar_hidden() {
        compare(Workspace.editMode, false);
        compare(Workspace.dirty, false);
        compare(Workspace.sidebarRight, false);
        compare(Workspace.cornerStyle, "normal");
        compare(Workspace.surfaceStyle, "filled");
        compare(Workspace.todayShowTimeline, true);
        compare(Workspace.tasksShowPresets, true);
        compare(Workspace.customPages.length, 0);

        const sb = byName("sidebar");
        const mc = byName("main-column");
        verify(sb !== null && mc !== null);
        verify(sb.x < mc.x);
        verify(byName("sidebar-customize") !== null);
        verify(byName("sidebar-section-settings") !== null);
        verify(byName("ws-studio-bar") !== null);
        verify(!byName("ws-studio-bar").visible);
        verify(byName("customize-drawer") === null);
    }

    function test_02_transactional_cancel_reverts_cleanly() {
        Workspace.enterEdit();
        compare(Workspace.editMode, true);
        verify(byName("ws-studio-bar").visible);
        verify(byName("ws-btn-elements").visible);

        Workspace.setShell("sidebarPosition", "right");
        Workspace.setShell("cornerStyle", "soft");
        const pid = Workspace.addCustomPage("Draft Only", "bolt", "");
        verify(pid.length > 0);
        compare(Workspace.dirty, true);
        compare(Workspace.sidebarRight, true);
        compare(Workspace.cornerStyle, "soft");
        tryVerify(function () { return byName("main-column").x < byName("sidebar").x; }, 2000);

        Workspace.cancelDraft();
        compare(Workspace.editMode, false);
        compare(Workspace.dirty, false);
        compare(Workspace.sidebarRight, false);
        compare(Workspace.cornerStyle, "normal");
        compare(Workspace.customPages.length, 0);
        tryVerify(function () { return byName("sidebar").x < byName("main-column").x; }, 2000);
    }

    function test_03_elements_inspector_styles_layers_and_save() {
        Workspace.enterEdit();
        const pid = Workspace.addCustomPage("Ops Desk", "bolt", "dashboard");
        tc.win.activeCustomPageId = pid;
        wait(100);
        verify(byName("custom-dashboard-view") !== null);
        verify(!byName("custom-page-empty-recovery").visible);

        // Add rich elements: clock + progressRing + actionButton + imageWidget
        const cId = Workspace.addWidget(pid, "clock", {});
        const rId = Workspace.addWidget(pid, "progressRing", {});
        const aId = Workspace.addWidget(pid, "actionButton", {});
        const iId = Workspace.addWidget(pid, "imageWidget", {});
        verify(cId.length > 0 && rId.length > 0 && aId.length > 0 && iId.length > 0);

        // Adding a widget auto-selects it and opens ElementInspector without occluding the canvas
        compare(Workspace.selectedWidgetId, iId);
        tryVerify(function () {
            const insp = byName("ws-element-inspector");
            return insp !== null && insp.visible;
        }, 2000);

        // Customize deep style & layers
        Workspace.selectWidget(cId);
        compare(Workspace.selectedWidgetId, cId);
        Workspace.updateWidgetStyle(pid, cId, {
            surface: "glass",
            opacity: 0.75,
            accentColor: "#6366f1",
            accentBar: true,
            radiusMode: "soft",
            textScale: "lg",
            title: "Local Clock"
        });
        Workspace.setWidgetLayer(pid, cId, "front");
        const dupId = Workspace.duplicateWidget(pid, cId);
        verify(dupId.length > 0);
        compare(Workspace.selectedWidgetId, dupId);

        // Test 12 <-> 24 grid scaling
        Workspace.setPageGridCols(pid, 12);
        compare(Number(Workspace.customPageById(pid).gridCols), 12);
        Workspace.setPageGridCols(pid, 24);
        compare(Number(Workspace.customPageById(pid).gridCols), 24);

        Workspace.setShell("bgBlur", false);
        Workspace.setShell("bgDim", 0.6);
        Workspace.saveDraft();

        compare(Workspace.editMode, false);
        compare(Workspace.dirty, false);
        compare(Workspace.selectedWidgetId, "");
        compare(Workspace.customPages.length, 1);
        compare(Workspace.customPages[0].widgets.length, 9);
        compare(Workspace.bgBlur, false);
        compare(Workspace.bgDim, 0.6);

        const parsed = JSON.parse(AppController.appSettingsJson || "{}");
        verify(!!parsed.workspace);
        compare(parsed.workspace.customPages[0].title, "Ops Desk");
        compare(parsed.workspace.customPages[0].widgets.length, 9);
    }

    function test_04_convert_today_and_empty_recovery_never_lock_out() {
        Workspace.enterEdit();
        const convId = Workspace.convertTodayToCustomPage();
        verify(convId.length > 0);
        const convPage = Workspace.customPageById(convId);
        verify(convPage !== null && convPage.widgets.length === 6);
        tc.win.activeCustomPageId = convId;
        Workspace.saveDraft();
        wait(80);

        Workspace.enterEdit();
        Workspace.clearPageWidgets(convId);
        Workspace.saveDraft();
        wait(80);

        const rec = byName("custom-page-empty-recovery");
        verify(rec !== null);
        tryVerify(function () { return rec.visible; }, 2000);
        verify(byName("ws-recovery-customize").visible);
        verify(byName("ws-recovery-default").visible);
        verify(byName("ws-recovery-settings").visible);
        verify(byName("sidebar-customize").visible);
        verify(byName("sidebar-section-settings").visible);

        // Today empty-screen recovery when user hides timeline and all Today widgets
        AppController.markWelcomeSeen();
        tc.win.activeCustomPageId = "";
        AppController.currentView = "today";
        wait(100);
        Workspace.enterEdit();
        Workspace.setTodayShowTimeline(false);
        const tws = Workspace.todayWidgets.slice();
        for (let i = 0; i < tws.length; i++) {
            if (tws[i].visible) Workspace.toggleTodayWidget(tws[i].id);
        }
        Workspace.saveDraft();
        tryVerify(function () {
            const tr = byName("today-empty-recovery");
            return tr !== null && tr.visible;
        }, 2000);
        verify(byName("today-recovery-customize").visible);
        verify(byName("today-recovery-default").visible);
        verify(byName("today-recovery-settings").visible);

        // One-click Reset to Default restores everything
        Workspace.resetToDefault(true);
        compare(Workspace.todayShowTimeline, true);
        compare(Workspace.customPages.length, 0);
        tryVerify(function () {
            const tr = byName("today-empty-recovery");
            return tr !== null && !tr.visible;
        }, 2000);
    }

    function test_05_card_fields_and_json_roundtrip() {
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
}
