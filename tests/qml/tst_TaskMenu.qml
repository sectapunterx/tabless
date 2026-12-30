// One task menu in every view (APP-268): the board's card and a view's own
// host build the same rows; "Done" is in it, with its key.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskMenu"
    when: windowShown
    visible: true
    width: 600
    height: 600

    Item { id: host; anchors.fill: parent }
    property var made: []
    function cleanup() {
        for (const id of tc.made) AppController.deleteTask(id);
        tc.made = [];
        AppController.clearPendingUndo();
    }
    function mkTask(title) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        AppController.saveTask(d);
        tc.made.push(d.id);
        return d.id;
    }
    function rows(menu) {
        const out = [];
        for (let i = 0; i < menu.count; i++) {
            const it = menu.itemAt(i);
            if (it && it.objectName) out.push(it.objectName);
        }
        return out;
    }

    function test_every_view_builds_the_same_menu() {
        const id = mkTask("menu probe");
        const card = createTemporaryQmlObject('import TodoCpp; TaskCard { width: 240 }', host);
        card.task = AppController.taskById(id);
        const viewHost = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        viewHost.anchorItem = host;
        viewHost.taskId = id;
        const a = rows(card.contextMenu());
        const b = rows(viewHost.contextMenu());
        compare(a, b);
        verify(a.indexOf("tc-menu-done") >= 0, "no Done row: " + a);
        verify(a.indexOf("tc-menu-delete") > a.indexOf("tc-menu-archive"), "Delete is last");
    }

    // R3-046: a tracker's task shows the sheet's rows, in its order.
    function test_tracker_menu_is_the_sheets() {
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.task = { id: "github-1", title: "t", status: "todo", priority: "P2",
                   ticket: { provider: "github", key: "#1", displayKey: "team/sdk#1", url: "https://example.com/1" } };
        const m = h.contextMenu();
        m.popup(host, 0, 0);
        tryVerify(() => m.opened, 1000);
        const shown = [];
        for (let i = 0; i < m.count; i++) {
            const it = m.itemAt(i);
            if (it && it.objectName && it.visible && it.height > 0 && String(it.objectName).indexOf("Sep") < 0) shown.push(it.objectName);
        }
        compare(shown, ["tc-menu-edit", "tc-menu-open", "tc-menu-done", "tc-menu-priority", "tc-menu-due",
                        "tc-menu-schedule", "tc-menu-status", "tc-menu-timer", "tc-menu-copyid", "tc-menu-copylink", "tc-menu-refresh",
                        "tc-menu-branch", "tc-menu-copybranch", "tc-menu-repeat", "tc-menu-delete"]);
        let copy = null;
        for (let i = 0; i < m.count; i++) if (m.itemAt(i).objectName === "tc-menu-copyid") copy = m.itemAt(i);
        verify(copy && copy.enabled);
        compare(copy.hint, AppController.shortcutText("task.copyId"));
        compare(h.copyKey, "team/sdk#1");
        verify(h.headerKey().endsWith(h.copyKey));
        const hide = m.itemAt(m.count - 1);
        compare(hide.text, I18n.t("taskmenu.hide"));
        compare(hide.noteTip, I18n.t("taskmenu.why.trackerDelete"));
        m.close();
    }
    function test_issue_keeps_personal_moves_and_read_only_reviews_show_the_reason() {
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.task = { id: "corp-1", title: "Check CI", status: "todo", priority: "P2",
            ticket: { provider: "jira", key: "CORP-1", remoteStatus: "On Hold" } };
        const menu = h.contextMenu();
        const items = Array.from({ length: menu.count }, (_, i) => menu.itemAt(i));
        const move = items.find(it => it && it.objectName === "tc-menu-status");
        const timer = items.find(it => it && it.objectName === "tc-menu-timer");
        verify(move.enabled);
        verify(timer.enabled);
        compare(move.text, I18n.t("ticket.myColumn"));
        compare(move.note, I18n.t("taskmenu.localOnly"));
        verify(move.noteTip.indexOf("On Hold") >= 0);
        h.task = { id: "pr-1", title: "Review", status: "todo",
            ticket: { provider: "github", key: "#1", review: true } };
        verify(!move.enabled);
        compare(move.noteTip, I18n.t("ticket.lockReview"));
        verify(timer.enabled);
    }
    // R3-044: the Done-stage column is last, after a separator, with d.
    function test_status_list_puts_done_last() {
        const id = mkTask("status probe");
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.taskId = id;
        const s = h.statusMenu();
        const last = s.itemAt(s.count - 1);
        compare(AppController.statusCategory(last.modelData.id), "done");
        compare(s.itemAt(s.count - 2).objectName, "tc-status-doneSep");
        compare(last.hint, AppController.shortcutText("task.done"));
        compare(s.itemAt(1).hint, "", "no number keys drawn");
    }

    function test_done_row_runs_done_and_shows_its_key() {
        const id = mkTask("done probe");
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.taskId = id;
        const m = h.contextMenu();
        let done = null;
        for (let i = 0; i < m.count; i++) if (m.itemAt(i).objectName === "tc-menu-done") done = m.itemAt(i);
        verify(done !== null);
        compare(done.hint, AppController.shortcutText("task.done"));
        done.triggered();
        tryVerify(() => AppController.taskById(id).status === AppController.doneColumn());
        h.contextMenu();
        done.triggered();
        tryVerify(() => AppController.taskById(id).status === "todo", 1000, "a second Done puts it back");
    }

    function test_a_missing_branch_says_why() {
        const id = mkTask("branch probe");
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.taskId = id;
        const m = h.contextMenu();
        for (let i = 0; i < m.count; i++) {
            const it = m.itemAt(i);
            if (it.objectName !== "tc-menu-copybranch") continue;
            verify(!it.enabled);
            compare(it.note, I18n.t("taskmenu.why.noBranch"));
            return;
        }
        fail("no copy-branch row");
    }

    function test_recycling_the_delegate_cannot_complete_its_replacement() {
        const first = mkTask("Open invoice");
        const next = mkTask("Review invoice");
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.taskId = first;
        h.openMenu();
        tryCompare(h.menu, "opened", true);
        const action = findChild(h.menu.contentItem, "tc-menu-done");
        verify(!!action);
        action.triggered();
        h.taskId = next;
        tryVerify(() => AppController.taskById(first).status === AppController.doneColumn());
        compare(AppController.taskById(next).status, "todo");
    }

    function test_status_enter_on_current_column_does_not_reorder_the_card() {
        const id = mkTask("Keep my place");
        mkTask("Card after mine");
        const h = createTemporaryQmlObject('import TodoCpp; TaskMenuHost {}', host);
        h.anchorItem = host;
        h.taskId = id;
        let moves = 0;
        h.statusPicked.connect(() => ++moves);
        h.openSubMenu("status");
        tryCompare(h.statusList, "opened", true);
        keyClick(Qt.Key_Return);
        tryCompare(h.statusList, "opened", false);
        compare(moves, 0);
    }

    function test_existing_done_name_never_reassigns_an_unrelated_column() {
        const owner = AppController.activeProfileId;
        const profile = AppController.createProfile("Missing stage " + Date.now(), "");
        verify(profile && profile !== owner);
        try {
            tryCompare(AppController, "activeProfileId", profile);
            const dlg = createTemporaryQmlObject('import TodoCpp; DoneColumnDialog {}', host);
            const choices = createTemporaryQmlObject('import TodoCpp; TaskColumns { watching: false; profileId: "" }', host);
            const original = AppController.doneColumn();
            verify(!!original);
            AppController.setStatusCategory(original, "todo");
            AppController.renameStatus(original, dlg.name.toUpperCase());
            AppController.addStatus("Finance review", "");
            const count = AppController.statuses.length;
            verify(!AppController.doneColumn());
            verify(!choices.names.includes("Finance review"), "the hidden picker does not watch every edit");
            choices.watching = true;
            tryVerify(() => choices.names.includes("Finance review"));

            let picked = 0;
            dlg.pickStageRequested.connect(() => ++picked);
            dlg.open();
            tryCompare(dlg, "opened", true);
            verify(dlg.duplicate);
            verify(!dlg.buttons[0].visible);
            verify(dlg.buttons[1].activeFocus);
            keyClick(Qt.Key_Return);
            tryCompare(dlg, "visible", false);
            compare(picked, 1);
            compare(AppController.statuses.length, count);
            verify(!AppController.doneColumn());

            AppController.renameStatus(original, "Needs verification");
            dlg.open();
            tryCompare(dlg, "opened", true);
            verify(dlg.buttons[0].activeFocus);
            AppController.activeProfileId = owner;
            tryCompare(dlg, "visible", false);
            dlg.create();
            AppController.activeProfileId = profile;
            tryCompare(AppController, "activeProfileId", profile);
            compare(AppController.statuses.length, count);
            verify(!AppController.doneColumn());

            dlg.open();
            tryCompare(dlg, "opened", true);
            keyClick(Qt.Key_Return);
            tryCompare(dlg, "visible", false);
            verify(!!AppController.doneColumn());
            compare(AppController.statuses.length, count + 1);
            AppController.undo();
            tryVerify(() => !AppController.doneColumn());
            compare(AppController.statuses.length, count);
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(profile);
        }
    }
}
