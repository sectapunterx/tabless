import QtQuick
import QtTest
import TodoCpp

// Exercise the real --view and tray startup paths. The view selected
// before closing the app must not be built behind a different launch view.
TestCase {
    id: tc
    name: "LaunchViews"
    when: windowShown
    property var win: null
    property string previous: ""

    function initTestCase() {
        tc.previous = AppController.currentView;
        AppController.markWelcomeSeen();
        AppController.ackWhatsNew();
    }
    function cleanup() {
        if (tc.win) {
            tc.win.destroy();
            tc.win = null;
            wait(0);
        }
        AppController.currentView = tc.previous;
    }
    function createWindow(inTray) {
        AppController.currentView = "board";
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready);
        tc.win = comp.createObject(null, {initialViewAtLaunch: "list", _startHidden: inTray});
        verify(tc.win !== null, comp.errorString());
        compare(AppController.currentView, "list");
        verify(!tc.win._boardItem);
    }
    function test_empty_task_sheet_waits_for_a_visible_task_surface() {
        const draft = AppController.newTaskDraft("todo");
        draft._isNew = true;
        draft.title = "Faster first read";
        verify(AppController.saveTask(draft));
        try {
            createWindow(true);
            const loader = findChild(tc.win.contentItem, "task-document-loader");
            verify(!!loader);
            wait(800);
            verify(!loader.active && !tc.win.taskDoc);
            tc.win.showNormal();
            tc.win.requestActivate();
            tryCompare(loader, "status", Loader.Ready, 10000);
            verify(tc.win.taskDoc && !tc.win.taskDoc.opened);
            const prepared = tc.win.taskDoc;
            tc.win.openTask(draft.id);
            compare(tc.win.taskDoc, prepared);
            verify(tc.win.taskDoc.opened);
            compare(tc.win.taskDoc.taskId, draft.id);
        } finally {
            tc.win?.taskDoc?.close();
            AppController.deleteTask(draft.id);
            AppController.clearPendingUndo();
        }
    }

    function test_immediate_click_takes_over_async_loading() {
        const draft = AppController.newTaskDraft("todo");
        draft._isNew = true;
        draft.title = "An immediate click";
        verify(AppController.saveTask(draft));
        try {
            createWindow(false);
            const loader = findChild(tc.win.contentItem, "task-document-loader");
            verify(!!loader);
            loader.active = true;
            tc.win.openTask(draft.id);
            verify(tc.win.taskDoc.opened);
            compare(tc.win.taskDoc.taskId, draft.id);
            const same = tc.win.taskDoc;
            wait(100);
            compare(tc.win.taskDoc, same);
            compare(same.taskId, draft.id);
        } finally {
            tc.win?.taskDoc?.close();
            AppController.deleteTask(draft.id);
            AppController.clearPendingUndo();
        }
    }

    function test_destination_is_opaque_and_stationary_on_the_first_frame() {
        createWindow(false);
        tryVerify(() => !!tc.win._listItem && tc.win._listItem.visible);
        verify(waitForRendering(tc.win._listItem, 5000));
        for (const id of ["today", "board", "notes", "list", "today"]) {
            AppController.currentView = id;
            const item = tc.win.activeViewItem();
            verify(!!item && item.visible, id);
            for (let surface = item; surface; surface = surface.parent)
                compare(surface.opacity, 1, id + " started behind a fade");
            const page = item.parent;
            const origin = page.mapToItem(page.parent, 0, 0);
            compare(origin.y, page.y, id + " started at a translated position");
            verify(waitForRendering(item, 5000), id);
            compare(page.mapToItem(page.parent, 0, 0).y, origin.y, id + " shifted under the pointer");
        }
    }

    function test_launch_view_takes_precedence() {
        createWindow(false);
        tryVerify(() => !!tc.win._listItem && tc.win._listItem.visible);
        verify(!tc.win._boardItem);
        verify(!tc.win.selectionBar && !tc.win.wsEditBanner);
    }
    function test_hidden_launch_prepares_only_the_first_shown_view() {
        createWindow(true);
        wait(100);
        verify(!tc.win._listItem);
        AppController.currentView = "board";
        verify(!tc.win._boardItem);
        tc.win.showNormal();
        tryVerify(() => !!tc.win._boardItem && tc.win._boardItem.visible);
        verify(!tc.win._listItem);
        const board = tc.win._boardItem;
        tc.win.hide();
        tc.win.showNormal();
        tryCompare(tc.win, "_boardItem", board);
    }
}
