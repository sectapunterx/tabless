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
    function test_only_task_type_is_prepared_while_browsing_a_task_surface() {
        const draft = AppController.newTaskDraft("todo");
        draft._isNew = true;
        draft.title = "Faster first read";
        verify(AppController.saveTask(draft));
        try {
            createWindow(true);
            const loader = findChild(tc.win.contentItem, "task-document-loader");
            verify(!!loader);
            wait(800);
            verify(!loader.active && !loader.preparedType && !tc.win.taskDoc);
            tc.win.showNormal();
            tc.win.requestActivate();
            tryVerify(() => !!loader.preparedType, 5000);
            tryCompare(loader.preparedType, "status", Component.Ready, 10000);
            verify(!loader.active && !tc.win.taskDoc);
            tc.win.openTask(draft.id);
            verify(tc.win.taskDoc.opened);
            compare(tc.win.taskDoc.taskId, draft.id);
        } finally {
            tc.win?.taskDoc?.close();
            AppController.deleteTask(draft.id);
            AppController.clearPendingUndo();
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
