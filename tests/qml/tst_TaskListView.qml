// Tasks → List (APP-263): groups by date on seeded tasks, "No date" folded
// with its count, the other groupings, j/k + v + d on a selection, and a
// thousand tasks built as a handful of rows.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskListView"
    when: windowShown
    visible: true
    width: 1100
    height: 700

    Item { id: host; anchors.fill: parent }

    property var made: []

    function day(n) {
        const t = AppController.today;
        return new Date(t.getFullYear(), t.getMonth(), t.getDate() + n);
    }
    function add(fields) {
        const d = AppController.newTaskDraft(fields.status || "todo");
        d._isNew = true;
        for (const k in fields) d[k] = fields[k];
        AppController.saveTask(d);
        tc.made.push(d.id);
        return d.id;
    }
    function cleanup() {
        AppController.clearSelection();
        for (let i = 0; i < tc.made.length; i++) AppController.deleteTask(tc.made[i]);
        AppController.clearPendingUndo();
        tc.made = [];
    }
    function makeList(query, group) {
        const l = createTemporaryQmlObject('import TodoCpp; TaskListView { anchors.fill: parent }', host);
        verify(l !== null);
        l.searchText = query;
        l.groupBy = group || "date";
        l.refresh();
        return l;
    }
    function groups(l) {
        return l._all.filter(r => r.kind === "group").map(r => r.groupId);
    }

    function test_personal_tickets_across_statuses() {
        const home = AppController.activeProfileId;
        const tasks = [
            { id: "TREE-1", title: "Payment", status: "todo", priority: "P1",
              externalId: "PAY-482", externalProvider: "jira", externalUrl: "https://jira.example.invalid/browse/PAY-482" },
            { id: "TREE-2", title: "Provider timeout", status: "prog", priority: "P2",
              externalId: "PAY-484", externalProvider: "jira", externalUrl: "https://jira.example.invalid/browse/PAY-484",
              externalMeta: { remoteDetails: { parent: { key: "PAY-482", summary: "Payment", issueType: "Task" } } } }
        ];
        AppController.importProfileFromJson(JSON.stringify({profile: {
            id: "ticket-tree", name: "Ticket tree", color: "#5cc2dd", tasks: tasks,
            statuses: [{id: "todo", name: "To do", color: "#888888"}, {id: "prog", name: "Doing", color: "#7788bb"}]
        }}), true);
        const imported = AppController.activeProfileId;
        verify(imported !== home);
        try {
            const l = makeList("", "tickets");
            tryCompare(l, "taskCount", 2);
            compare(l._rows[0].key, "PAY-482");
            compare(l._rows[1].key, "PAY-484");
            const parentId = l._rows[0].id, childId = l._rows[1].id;
            const view = findChild(l, "task-list");
            waitForRendering(l);
            const toggle = findChild(view.itemAtIndex(0), "list-fold-parent");
            verify(toggle.visible);
            mouseClick(toggle);
            compare(l._taskIds(), [parentId]);
            l.revealTask(childId);
            compare(l._taskIds(), [parentId, childId]);
            l.groupBy = "flat";
            l.refresh();
            verify(!l._rows.some(r => r.parentId));
            l.groupBy = "status";
            l.refresh();
            compare(groups(l).length, 2);
            l.visible = false;
            const board = createTemporaryQmlObject('import TodoCpp; KanbanBoard { anchors.fill: parent }', host);
            waitForRendering(board);
            const link = findChild(board._cardItem(childId), "tc-parent-link");
            verify(link.visible);
            const opened = [];
            board.taskClicked.connect(id => opened.push(id));
            mouseClick(link);
            compare(board.highlightedParent, parentId);
            compare(opened.length, 0);
            mouseDoubleClickSequence(link);
            compare(opened, [parentId]);
            tryVerify(() => board._cardItem(parentId).parentHighlighted);
            board.clearCursor();
            compare(board.highlightedParent, "");
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(imported);
        }
    }

    function test_groups_by_date_with_no_date_folded() {
        add({ id: "TLV-1", title: "tlv today", scheduledAt: day(0) });
        add({ id: "TLV-2", title: "tlv tomorrow", scheduledAt: day(1) });
        add({ id: "TLV-3", title: "tlv nodate" });
        add({ id: "TLV-4", title: "tlv late", scheduledAt: day(-3) });
        const l = makeList("tlv");
        const g = groups(l);
        compare(g[0], "overdue:", "overdue comes first when there is one");
        verify(g.indexOf("today:") >= 0 && g.indexOf("tomorrow:") >= 0 && g.indexOf("none:") >= 0);
        // Folded: the group is there, its rows are not.
        verify(l.isFolded("none:"));
        verify(!l._rows.some(r => r.kind === "task" && r.id === "TLV-3"));
        compare(l.taskCount, 4);
        l.selectAllVisible();
        compare(AppController.selectionCount, 4);
        compare(l.foldedSelection.rows.length, 1);
        compare(l.foldedSelection.groups["none:"], 1);
        compare(l.foldedSelection.rows[0].id, "TLV-3");
        l.revealSelected();
        compare(l.foldedSelection.rows.length, 0);
        compare(AppController.selectionCount, 4);
        verify(l._rows.some(r => r.kind === "task" && r.id === "TLV-3"));
        l.toggleGroup("none:");
    }

    function test_archived_search_and_keyboard_restore_the_same_set() {
        const a = add({ title: "actledger one", priority: "P1" });
        const b = add({ title: "actledger two", priority: "P1" });
        const c = add({ title: "actledger still open", priority: "P0" });
        AppController.setArchived(a, true);
        AppController.setArchived(b, true);
        const query = "actledger (is:archived OR priority:p0)";
        AppController.setSelectionFilter(query, [], false, false);
        try {
            const l = makeList(query, "status");
            l.showArchived = true;
            l.selectAllVisible();
            compare(AppController.selectedArchivedCount(), 2);
            compare(AppController.selectionCount, 3);
            const narrow = createTemporaryQmlObject("import QtQuick; Item { width: 430; height: 300 }", host);
            const bar = createTemporaryQmlObject("import TodoCpp; SelectionBar { foldedCount: 1 }", narrow);
            tryVerify(() => bar.restoring && bar.archiveTitle.includes("2"));
            const more = findChild(bar, "sel-more");
            verify(more && more.visible && bar.width < narrow.width);
            l.archiveCursor();
            verify(!AppController.taskById(a).archived && !AppController.taskById(b).archived);
            verify(!AppController.taskById(c).archived);
            compare(AppController.selectionCount, 1);
            compare(AppController.selectedTaskIds[0], c);
            tryVerify(() => !bar.restoring);
            AppController.undo();
            verify(AppController.taskById(a).archived && AppController.taskById(b).archived);
            verify(!AppController.taskById(c).archived);
        } finally {
            AppController.setSelectionFilter("", [], false, false);
        }
    }

    // EYE-27: every task done and the default "not done" on — the list says
    // they are hidden and offers them, not "No tasks yet".
    function test_all_done_is_not_no_tasks() {
        const prev = AppController.activeProfileId;
        const pid = AppController.createProfile("eyes-probe-done", "#5cc2dd");
        verify(pid !== "");
        try {
            tryVerify(() => (AppController.statusCounts["_total"] || 0) === 0, 2000);
            const d = AppController.newTaskDraft("done");
            d.title = "all done probe";
            verify(AppController.saveTask(d));
            const l = makeList("is:open");
            compare(l.taskCount, 0);
            compare(l.hiddenByDefault, 1);
            const s = findChild(l, "list-empty");
            compare(s.title, I18n.t("list.empty.allDone"));
            let shown = false;
            l.showDoneRequested.connect(() => shown = true);
            s.lineActivated();
            verify(shown, "the line lets the done tasks in");
            l.searchText = "is:open zzz-nothing";
            l.refresh();
            compare(l.hiddenByDefault, 0, "a search that finds nothing says that instead");
        } finally {
            AppController.deleteProfile(pid);
            AppController.activeProfileId = prev;
        }
    }

    function test_group_by_status_follows_the_columns() {
        add({ id: "TLV-5", title: "tlvs a", status: "review" });
        add({ id: "TLV-6", title: "tlvs b", status: "todo" });
        const l = makeList("tlvs", "status");
        compare(groups(l), ["status:todo", "status:review"]);
    }

    function test_j_k_v_and_done_on_the_selection() {
        add({ id: "TLV-7", title: "tlvk one", scheduledAt: day(0) });
        add({ id: "TLV-8", title: "tlvk two", scheduledAt: day(0) });
        const l = makeList("tlvk");
        l.moveCursor(0, 1);
        compare(l.cursorTaskId, "TLV-7");
        l.toggleCursorSelection();
        l.moveCursor(0, 1);
        compare(l.cursorTaskId, "TLV-8");
        l.toggleCursorSelection();
        compare(AppController.selectionCount, 2);
        AppController.toggleDone(AppController.selectedTaskIds);
        const done = AppController.doneColumn();
        compare(AppController.taskById("TLV-7").status, done);
        compare(AppController.taskById("TLV-8").status, done);
        AppController.undo();
        compare(AppController.taskById("TLV-7").status, "todo");
    }

    function test_a_thousand_tasks_build_a_screenful() {
        for (let i = 0; i < 1000; i++)
            add({ id: "TLVP-" + i, title: "tlvp " + i, scheduledAt: day(i % 20) });
        const t0 = Date.now();
        const l = makeList("tlvp");
        const ms = Date.now() - t0;
        console.log("TaskListView: 1000 tasks -> rows in " + ms + " ms");
        compare(l.taskCount, 1000);
        const view = findChild(l, "task-list");
        verify(view !== null);
        let built = 0;
        const kids = view.contentItem.children;
        for (let i = 0; i < kids.length; i++) if (kids[i].visible) built++;
        verify(built < 120, "the list built " + built + " rows for 1000 tasks");
    }
}
