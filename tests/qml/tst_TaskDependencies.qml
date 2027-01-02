// The same six issues can be scheduled, linked and inspected completely offline.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: test
    name: "TaskDependencies"
    when: windowShown
    property var win: null
    property var board: null
    property var overlay: null
    property var ids: []
    property string home: ""
    property string owner: ""
    function initTestCase() {
        test.home = AppController.activeProfileId;
        AppController.markWelcomeSeen();
        AppController.ackWhatsNew();
        const profile = {
            id:"dependencies", name:"Offline",
            statuses:["backlog", "prog", "review", "done"].map(k => ({id:k, name:k, category:k, color:"#888888"})),
            tasks:[30, 15, 20, 15, 30, 20].map((minutes, i) => ({
                id:"PLAN-" + (i + 1), title:"Retry " + i, status:["backlog", "prog", "review"][Math.floor(i / 2)],
                priority:"P2", estimateMinutes:minutes, rank:10 * i + 1
            }))
        };
        compare(AppController.importProfileFromJson(JSON.stringify({profile}), true), "");
        test.owner = AppController.activeProfileId;
        const m = AppController.tasks;
        test.ids = [""].concat(profile.tasks.map((t, i) => m.data(m.index(i, 0), m.roleOf("id"))));
        AppController.currentView = "board";
        verify(AppController.addBlockLink(ids[3], ids[1], true));
        verify(AppController.addBlockLink(ids[3], ids[5], true));
        verify(AppController.addBlockLink(ids[1], ids[2], true));
        const component = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(component, "status", Component.Ready, 6000);
        test.win = component.createObject(null);
        verify(test.win);
        // Main restores geometry against the screen during construction.
        // Set the test viewport afterwards, including on 800px offscreen CI.
        test.win.width = 1280;
        test.win.height = 710;
        test.win.requestActivate();
        tryCompare(win, "width", 1280);
        tryVerify(() => !!test.win._boardItem, 5000);
        test.board = test.win._boardItem;
        test.overlay = findChild(board, "board-dependencies");
        verify(overlay);
        tryVerify(() => !!board._cardItem(ids[1]));
        const rail = findChild(win.contentItem, "sidebar");
        verify(rail);
        waitForRendering(board);
        tryVerify(() => Math.abs(rail.width - (rail.expanded ? rail.expandedWidth : rail.collapsedWidth)) < 1);
        waitForPolish(rail.parent);
    }
    function cleanupTestCase() {
        if (test.win) test.win.destroy();
        if (test.home) AppController.activeProfileId = test.home;
        if (test.owner && test.owner !== test.home) AppController.deleteProfile(test.owner);
    }
    function cleanup() {
        if (!test.win) return;
        AppController.activeProfileId = test.owner;
        win.searchText = "";
        const doc = findChild(win.contentItem, "task-doc");
        if (doc?.opened) doc.close();
        const popup = findChild(win.contentItem, "schedule-popup");
        if (popup.visible) popup.close();
        if (win._cardEstimate?.visible) win._cardEstimate.close();
        overlay.reset();
        Planning.dismiss();
        board.clearCursor();
        win.focusActiveView();
        wait(140);
    }
    function press(item) {
        tryVerify(() => !!item && item.visible && item.enabled && item.width > 0 && item.height > 0);
        waitForPolish(item.parent);
        tryVerify(() => {
            const point = item.mapToItem(win.contentItem, item.width / 2, item.height / 2);
            return point.x > 0 && point.x < win.width && point.y > 0 && point.y < win.height;
        }, 3000, item.objectName);
        mouseClick(item, item.width / 2, item.height / 2);
    }
    function test_altAndClicks() {
        const card = board._cardItem(ids[1]);
        const action = findChild(card, "tc-dependencies");
        verify(!!action && action.enabled && action.activeFocusOnTab);
        const fourth = () => board._cardItem(ids[4]);
        verify(!!fourth() && !findChild(fourth(), "tc-dependencies"));
        const label = findChild(card, "tc-dependency-caption");
        const tag = label.parent;
        verify(tag.fullText.includes(ids[3]) && tag.fullText.includes(ids[2]), tag.fullText);
        verify(label.text === tag.fullText || label.text === Planning.shortLabel(tag.summary), label.text);
        waitForPolish(card.parent);
        waitForRendering(card, 1000);
        waitForPolish(card.parent);
        const h = card.height;
        mouseMove(card, 18, 12);
        keyPress(Qt.Key_Alt);
        try {
            tryCompare(overlay, "target", ids[1]);
            compare(findChild(card, "tc-dependencies"), action, "Alt must reuse the visible action");
            verify(!findChild(fourth(), "tc-dependencies"), "Alt added an action to an unrelated task");
            compare(board._cardItem(ids[3]).dependencyRole, "before");
            compare(board._cardItem(ids[2]).dependencyRole, "after");
            compare(board._cardItem(ids[3]).dependencyStep, 1);
            compare(card.dependencyStep, 2);
            compare(board._cardItem(ids[5]).dependencyStep, 2);
            compare(board._cardItem(ids[2]).dependencyStep, 3);
            compare(board._cardItem(ids[4]).dependencyStep, 0);
            const map = findChild(overlay, "dependency-map");
            tryVerify(() => map.visible && map.connections.length === 3);
            const lines = map.connections;
            compare(lines[0].from, ids[3]);
            compare(lines[0].to, ids[1]);
            compare(lines[1].from, ids[3]);
            compare(lines[1].to, ids[5]);
            compare(lines[2].from, ids[1]);
            compare(lines[2].to, ids[2]);
            // The middle two nodes share an input. Only one feeds the last task.
            compare(lines[0].y1, lines[1].y1);
            verify(lines[0].y2 !== lines[1].y2);
            compare(lines[0].y2, lines[2].y1);
            compare(card.height, h);
        } finally {
            keyRelease(Qt.Key_Alt);
        }
        tryCompare(overlay, "held", false);
        verify(!overlay.engaged);
        press(findChild(card, "tc-dependencies"));
        tryCompare(overlay, "target", ids[1]);
        compare(overlay.info.chainMinutes, 50);
        press(findChild(overlay, "dependency-holds"));
        tryCompare(overlay, "selecting", true);
        mouseClick(board._cardItem(ids[4]), 25, 16);
        tryCompare(overlay, "selecting", false);
        compare(Planning.summary(ids[4]).first, ids[1]);
        tryVerify(() => !!fourth() && !!findChild(fourth(), "tc-dependencies"));
        tryVerify(() => !!findChild(overlay, "dependency-after-" + ids[4]));
        const row = findChild(overlay, "dependency-after-" + ids[4]);
        waitForPolish(row);
        mouseMove(row, row.width - 12, row.height / 2);
        const unlink = findChild(row, "unlink-" + ids[4]);
        tryCompare(unlink, "shown", true);
        press(unlink);
        tryCompare(overlay, "reviewing", true);
        compare(overlay.after.length, 1);
        tryVerify(() => !findChild(overlay, "dependency-after-" + ids[4]));
        tryVerify(() => !!fourth() && !findChild(fourth(), "tc-dependencies"));
        press(findChild(overlay, "dependency-waits-for"));
        press(findChild(overlay, "dependency-find"));
        const picker = findChild(overlay, "work-item-picker");
        tryCompare(picker, "opened", true);
        verify(!picker.result.rows.some(r => r.id === ids[1]));
        keyClick(Qt.Key_Escape);
        tryCompare(picker, "visible", false);
        verify(overlay.selecting);
        keyClick(Qt.Key_Escape);
        tryCompare(overlay, "selecting", false);
        verify(overlay.reviewing);
        keyClick(Qt.Key_Escape);
        tryCompare(overlay, "engaged", false);
    }
    function test_chainIsAnExplicitGuardedPreviewWithOneUndo() {
        const popup = findChild(win.contentItem, "schedule-popup");
        const start = new Date();
        start.setDate(start.getDate() + 1);
        start.setHours(10, 0, 0, 0);
        function preview() {
            board.showDependencies(ids[2]);
            tryCompare(overlay, "target", ids[2]);
            compare(overlay.info.order.join("|"), [ids[3], ids[1], ids[2]].join("|"));
            press(findChild(overlay, "dependencies-schedule"));
            tryCompare(popup, "opened", true);
            verify(popup.applyDate(start, true));
            compare(popup._minutes, 65);
            verify(!findChild(overlay, "dependencies-tray").visible);
        }
        const work = () => AppController.todayData(start, false).blocks.filter(b => b.kind === "task");
        preview();
        compare(work().length, 0);
        verify(popup.apply());
        tryCompare(popup, "visible", false);
        compare(work().map(b => b.id), [ids[3], ids[1], ids[2]]);
        preview();
        compare(popup.moveCount, 0);
        const later = new Date(start.getTime() + 3600000);
        verify(popup.applyDate(later, true));
        compare(popup.moveCount, 3);
        verify(findChild(popup, "schedule-chain-moves").visible);
        popup.close();
        tryCompare(popup, "visible", false);
        AppController.undo();
        compare(work().length, 0);
        preview();
        verify(AppController.addBlockLink(ids[4], ids[2], true));
        verify(!popup.apply());
        verify(popup._stale);
        compare(work().length, 0);
        AppController.undo();
    }
    function test_altPreviewLinksCanBeFollowedBeforeReleasingAlt() {
        const card = board._cardItem(ids[3]);
        mouseMove(card, 15, 16);
        keyPress(Qt.Key_Alt);
        try {
            tryCompare(overlay, "target", ids[3]);
            const map = findChild(overlay, "dependency-map");
            tryVerify(() => map.visible && map.connections.length === 3);
            waitForPolish(map.parent);
            const node = findChild(overlay, "follow-" + ids[1]);
            verify(node && node.Window.window === win);
            const pos = node.mapToItem(win.contentItem, node.width / 2, node.height / 2);
            verify(pos.y < win.height && pos.x < win.width && pos.x > 0 && pos.y > 0);
            // Cross another card and enter the preview itself.
            mouseMove(board._cardItem(ids[4]), 22, 14, 5, Qt.NoButton, Qt.AltModifier);
            mouseMove(win.contentItem, pos.x, pos.y, 5, Qt.NoButton, Qt.AltModifier);
            wait(250);
            compare(overlay.target, ids[3]);
            tryCompare(map, "hoveredId", ids[1]);
            verify(map.branch.has(ids[3]) && map.branch.has(ids[1]) && map.branch.has(ids[2]));
            verify(!map.branch.has(ids[5]));
            mouseClick(win.contentItem, pos.x, pos.y, Qt.LeftButton, Qt.AltModifier);
            tryCompare(overlay, "target", ids[1]);
            verify(!!overlay.pinned);
        } finally {
            keyRelease(Qt.Key_Alt);
        }
        tryVerify(() => overlay.reviewing && !overlay.held);
        verify(!findChild(win.contentItem, "task-doc")?.visible);
        keyClick(Qt.Key_Escape);
        tryCompare(overlay, "engaged", false);
    }
    function test_completionOnlyOffersTasksReadyNow() {
        AppController.toggleDone([ids[3]]);
        tryVerify(() => overlay.released);
        compare(overlay.rows.map(r => r.id).sort(), [ids[1], ids[5]].sort());
        compare(Planning.summary(ids[2]).first, ids[1]);
        AppController.undo();
        tryVerify(() => !overlay.released);
        compare(Planning.summary(ids[1]).first, ids[3]);
    }
    function test_hiddenTaskOpensWithoutDroppingFilter() {
        win.searchText = "is:blocked";
        tryVerify(() => !board._cardItem(ids[3]));
        board.showDependencies(ids[1]);
        tryVerify(() => !!findChild(overlay, "follow-" + ids[3]));
        press(findChild(overlay, "follow-" + ids[3]));
        tryVerify(() => !!win.taskDoc && win.taskDoc.opened);
        const doc = findChild(win.contentItem, "task-doc");
        compare(doc, win.taskDoc);
        compare(doc.taskId, ids[3]);
        compare(win.searchText, "is:blocked");
    }
    function test_keyboardCursorAndBranch() {
        mouseMove(board._cardItem(ids[5]), 12, 12);
        board.cursorTaskId = ids[2];
        board.cursorVisible = true;
        keyPress(Qt.Key_Alt);
        try {
            tryCompare(overlay, "target", ids[2]);
            tryCompare(overlay, "reviewing", true);
        } finally {
            keyRelease(Qt.Key_Alt);
        }
        tryCompare(overlay, "held", false);
        const button = findChild(board._cardItem(ids[2]), "tc-dependencies");
        button.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        const map = findChild(overlay, "dependency-map");
        tryVerify(() => map.visible && map.connections.length === 3);
        mouseMove(win.contentItem, 12, 12);
        tryCompare(map, "focusedId", ids[2]);
        verify(board.dependencyFocus);
        keyClick(Qt.Key_Left);
        tryCompare(map, "focusedId", ids[1]);
        keyClick(Qt.Key_Down);
        tryCompare(map, "focusedId", ids[5]);
        keyClick(Qt.Key_Right);
        compare(map.focusedId, ids[5]);
        compare(board.cursorTaskId, ids[2]);
        keyClick(Qt.Key_Left);
        tryCompare(map, "focusedId", ids[3]);
        keyClick(Qt.Key_Right);
        tryCompare(map, "focusedId", ids[1]);
        keyClick(Qt.Key_Down);
        tryCompare(map, "focusedId", ids[5]);
        verify(map.branch.has(ids[3]) && map.branch.has(ids[5]));
        verify(!map.branch.has(ids[2]) && !map.branch.has(ids[1]));
        keyClick(Qt.Key_Return);
        tryCompare(overlay, "target", ids[5]);
        tryCompare(map, "focusedId", ids[5]);
        keyClick(Qt.Key_Escape);
        tryCompare(overlay, "engaged", false);
        tryCompare(button, "activeFocus", true);
    }
    function test_noAltWhileEditingAndNoProfileLeak() {
        win.openCardEstimate(ids[4]);
        tryVerify(() => !!win._cardEstimate?.opened);
        keyPress(Qt.Key_Alt);
        wait(260);
        verify(!overlay.held);
        keyRelease(Qt.Key_Alt);
        keyClick(Qt.Key_Escape);
        tryCompare(win._cardEstimate, "visible", false);
        board.showDependencies(ids[1]);
        verify(overlay.reviewing);
        AppController.activeProfileId = test.home;
        tryCompare(overlay, "engaged", false);
        verify(!Planning.summary(ids[1]).waits);
    }
    function test_resizeAndDestroyPinnedBoard() {
        const component = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/KanbanBoard.qml");
        tryCompare(component, "status", Component.Ready);
        const mini = component.createObject(win.contentItem, {objectName:"resize-board", width:1180, height:580});
        verify(!!mini);
        compare(findChild(win.contentItem, "resize-board"), mini);
        const map = findChild(mini, "dependency-map");
        const layer = findChild(mini, "board-dependencies");
        mini.showDependencies(ids[1]);
        tryVerify(() => map.visible && !map.immediate && map.connections.length === 3);
        mini.width = 480;
        tryVerify(() => map.visible && map.immediate && map.connections.length === 2);
        compare(layer.target, ids[1]);
        mini.width = 1180;
        tryVerify(() => !map.immediate && map.connections.length === 3);
        // A final resize can coincide with destruction of the column's
        // parent. No queued layout work may access that board afterwards.
        mini.width = 360;
        mini.destroy();
        wait(0);
        tryVerify(() => !findChild(win.contentItem, "resize-board"));
        verify(!overlay.engaged);
    }
}
