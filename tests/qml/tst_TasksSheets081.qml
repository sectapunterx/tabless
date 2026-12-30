// The Tasks screens against their 0.8.1 sheets (H2-Board / Q-Board, H2-List,
// X-Menus-*): the default "не готово" condition and its chip, the quiet
// conditions row, the selection bar's words and keys, the menus' context
// lines, the text field menu's task link.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TasksSheets081"
    when: windowShown
    visible: true
    width: 1200
    height: 800

    Item { id: host; anchors.fill: parent }

    function find(root, name) {
        if (!root) return null;
        if (root.objectName === name) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const f = find(kids[i], name);
            if (f) return f;
        }
        return null;
    }
    function findIn(menu, name) {
        for (let i = 0; i < menu.count; i++) {
            const it = menu.itemAt(i);
            if (it && it.objectName === name) return it;
        }
        return null;
    }
    property string _style: ""
    function initTestCase() { tc._style = Style.base; }
    function cleanup() {
        Style.apply(tc._style || "bold");
        AppController.clearSelection();
    }

    // Open tasks may be in several local columns and tracker statuses.
    // The chip names the task set without suggesting a status change.
    function test_default_condition_names_open_tasks_and_the_profile() {
        Style.apply("bold");
        const bar = createTemporaryQmlObject('import TodoCpp; TopBar { width: 1100; section: "tasks"; view: "board"; profileName: "Example" }', host);
        bar.searchText = "is:open";
        waitForRendering(bar);
        compare(bar.conditions.length, 1);
        compare(bar.conditions[0].key, I18n.t("query.key.is"));
        compare(bar.conditions[0].value, I18n.t("query.is.open"));
        const prof = find(bar, "query-chip-profile");
        verify(prof && prof.visible, "the board shows its profile");
        verify(find(bar, "query-save-view").visible, "Save as view is always there");
        const field = find(bar, "topbar-search");
        verify(find(bar, "task-search-scope").visible);
        compare(field.placeholderText, I18n.t(field.width > Theme.px(164) ? "query.titleOrKey" : "query.placeholder"));
        bar.view = "list";
        verify(!find(bar, "query-chip-profile").visible, "the list has no profile chip (H2-List)");
        // The calendar has no query line while only the default is set.
        bar.view = "week";
        verify(!bar.queryShown);
        bar.searchText = "is:open p1";
        verify(bar.queryShown, "a real filter is never out of sight");
    }

    // DG-021: quiet draws the conditions as plain chips plus "изменить
    // фильтр", which opens the field.
    function test_quiet_row_opens_the_field() {
        Style.apply("quiet");
        const bar = createTemporaryQmlObject('import TodoCpp; TopBar { width: 1100; section: "tasks"; view: "board"; profileName: "Example" }', host);
        bar.searchText = "is:open";
        waitForRendering(bar);
        verify(find(bar, "view-header-query-quiet").visible);
        verify(!find(bar, "view-header-query").visible, "no box at rest");
        bar.focusEnd();
        tryVerify(() => find(bar, "view-header-query").visible, 1000);
        tryVerify(() => find(bar, "topbar-search").activeFocus, 1000);
        bar.leaveRequested();
        tryVerify(() => !find(bar, "view-header-query").visible, 1000, "folds back when the keyboard leaves");
    }

    // DG-030: a start begins from "не готово"; a saved status query is kept.
    function test_default_query_on_start() {
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        verify(comp.status === Component.Ready, comp.errorString());
        const win = comp.createObject(null);
        verify(win !== null);
        compare(win.defaultQuery("", false), "is:open");
        compare(win.defaultQuery("p1", false), "is:open p1");
        compare(win.defaultQuery("status:blocked", false), "status:blocked");
        compare(win.defaultQuery("", true), "", "filters saved since 0.8.1 stay as they are");
        win.destroy();
    }

    // DG-026: words with their keys; Done and Schedule run the window's d / s.
    function test_selection_bar_words_and_keys() {
        Style.apply("bold");
        AppController.deleteTask("SHEET-1");
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "SHEET-1";
        d.title = "sheet probe";
        verify(AppController.saveTask(d));
        AppController.setSelectedTaskIds(["SHEET-1"]);
        const bar = createTemporaryQmlObject('import TodoCpp; SelectionBar { property string ran: ""; onCommandRequested: (id) => ran = id }', host);
        waitForRendering(bar);
        for (const n of ["sel-done", "sel-schedule", "sel-priority", "sel-move", "sel-archive", "sel-delete", "sel-clear"])
            verify(find(bar, n) !== null, n);
        const done = find(bar, "sel-done");
        const doneKey = AppController.shortcutText("task.done");
        compare(done.keys, doneKey);
        const action = done.children.find(c => c.tip !== undefined);
        verify(!!action && action._tipText.endsWith(doneKey));
        compare(action.showTip, !bar.showHints && !!doneKey);
        find(bar, "sel-schedule").activated();
        compare(bar.ran, "task.schedule");
        AppController.clearSelection();
        AppController.deleteTask("SHEET-1");
        AppController.clearPendingUndo();
    }

    function selectionTask(title) {
        const draft = AppController.newTaskDraft("todo");
        draft.title = title;
        draft._isNew = true;
        verify(AppController.saveTask(draft));
        return draft.id;
    }

    function test_narrow_bar_exposes_labels_and_never_redirects_a_draft_to_a_changed_selection() {
        const ids = [selectionTask("Label first"), selectionTask("Label second"), selectionTask("Replacement")];
        try {
            AppController.setSelectedTaskIds(ids.slice(0, 2));
            const box = createTemporaryQmlObject('import QtQuick; Item { width: 370; height: 560 }', host);
            const bar = createTemporaryQmlObject('import TodoCpp; SelectionBar { anchors.bottom: parent.bottom }', box);
            waitForRendering(bar);
            const more = findChild(bar, "sel-more");
            verify(more.visible && bar.width < box.width);
            mouseClick(more, more.width / 2, more.height / 2);
            const menu = findChild(bar, "selection-overflow");
            tryCompare(menu, "opened", true);
            const label = findIn(menu, "sel-more-label");
            verify(label && label.visible);
            mouseClick(label, label.width / 2, label.height / 2);
            const popup = findChild(bar, "sel-label-popup");
            tryCompare(popup, "opened", true);
            const field = findChild(popup.contentItem, "sel-label-field");
            tryCompare(field, "activeFocus", true);
            field.text = "#ReLeAse";
            AppController.setSelectedTaskIds([ids[0], ids[2]]);
            tryCompare(popup, "visible", false);
            bar.openLabel();
            tryCompare(popup, "opened", true);
            compare(field.text, "");
            keyClick(Qt.Key_Escape);
            tryCompare(popup, "visible", false);
            AppController.setSelectedTaskIds([ids[1], ids[0]]);
            bar.openLabel();
            tryCompare(popup, "opened", true);
            compare(field.text, "#ReLeAse");
            const button = findChild(popup.contentItem, "sel-label-add");
            mouseClick(button, button.width / 2, button.height / 2);
            tryCompare(popup, "visible", false);
            function has(id) { return AppController.taskById(id).labels.some(t => t.id === "ReLeAse"); }
            verify(has(ids[0]) && has(ids[1]) && !has(ids[2]));
            bar.openLabel();
            tryCompare(popup, "opened", true);
            compare(field.text, "");
            field.text = "release";
            keyClick(Qt.Key_Return, Qt.ShiftModifier);
            tryCompare(popup, "visible", false);
            verify(!has(ids[0]) && !has(ids[1]));
            AppController.undo();
            tryVerify(() => has(ids[0]) && has(ids[1]));
        } finally {
            AppController.clearSelection();
            for (const id of ids) AppController.deleteTask(id);
            AppController.clearPendingUndo();
        }
    }

    function test_more_submenus_open_on_the_keyboard_and_go_back_to_the_same_action() {
        const id = selectionTask("Check menus");
        try {
            AppController.setSelectedTaskIds([id]);
            const box = createTemporaryQmlObject('import QtQuick; Item { width: 380; height: 570 }', host);
            const bar = createTemporaryQmlObject('import TodoCpp; SelectionBar { anchors.bottom: parent.bottom }', box);
            waitForRendering(bar);
            const more = findChild(bar, "sel-more");
            const menu = findChild(bar, "selection-overflow");
            mouseClick(more, more.width / 2, more.height / 2);
            tryCompare(menu, "opened", true);
            for (const action of ["priority", "move", "carry"]) {
                const row = findIn(menu, "sel-more-" + action);
                verify(!!row && row.visible);
                for (let i = 0; i < menu.count; ++i) if (menu.itemAt(i) === row) menu.currentIndex = i;
                keyClick(Qt.Key_Right);
                const sub = findChild(bar, "sel-" + action + "-menu");
                tryCompare(sub, "opened", true);
                keyClick(Qt.Key_Escape);
                tryCompare(menu, "opened", true);
                compare(menu.itemAt(menu.currentIndex), row);
            }
            keyClick(Qt.Key_Escape);
            tryCompare(menu, "visible", false);
            compare(AppController.selectionCount, 1);
        } finally {
            AppController.clearSelection();
            AppController.deleteTask(id);
            AppController.clearPendingUndo();
        }
    }
}
