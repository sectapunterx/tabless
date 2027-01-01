// How many card delegates does the board actually build? Nothing measured
// this, and the board's own structure makes the answer surprising: the task
// model is the model of the Repeater inside EVERY status column, and a card
// that belongs elsewhere hides itself with `visible:`. So the count is
// columns × tasks, not tasks.
//
// This is a measurement, not a budget. It prints the numbers and asserts only
// the property that matters — that the board builds a number of delegates
// proportional to the tasks, not to tasks × columns.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/TaskViewport.js" as TaskViewport

TestCase {
    id: tc
    name: "BoardScale"
    when: windowShown
    visible: true
    width: 1200
    height: 800

    Item { id: host; anchors.fill: parent }

    property var seededIds: []

    function seed(n) {
        const statuses = AppController.statuses;
        tc.seededIds = [];
        for (let i = 0; i < n; i++) {
            const d = AppController.newTaskDraft(statuses[i % statuses.length].id);
            d._isNew = true;
            d.id = "PERF-" + i;
            d.title = "task " + i;
            AppController.saveTask(d);
            tc.seededIds.push(d.id);
        }
    }

    function unseed() {
        for (let i = 0; i < tc.seededIds.length; i++) AppController.deleteTask(tc.seededIds[i]);
        AppController.clearPendingUndo();
        tc.seededIds = [];
    }

    function countCards(item, acc) {
        if (!item) return acc;
        // `shown` skips the cards a column keeps pooled for reuse: a pooled
        // card stays a child of the list until a row needs it, and hides
        // itself while it waits. Counting it would make a search that
        // narrowed every column look like it narrowed nothing.
        if (String(item.objectName) === "tc-card" && (!acc.shown || item.visible)) acc.n++;
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) countCards(kids[i], acc);
        return acc;
    }

    function cleanupTestCase() {
        unseed();
    }

    function _longColumn(node) {
        if (node.objectName === "column-list" && node.visible && node.count > 16) return node;
        for (const child of node.children || []) {
            const found = _longColumn(child);
            if (found) return found;
        }
        return null;
    }
    function _place(list) {
        const index = list.indexAt(15, list.contentY + 10);
        const item = index >= 0 ? list.itemAtIndex(index) : null;
        return item ? {id: item.taskId, index, offset: Math.round(item.y - list.contentY)} : {id:"", index:-1, offset:0};
    }
    function test_list_round_trip_reads_only_the_anchor_and_its_neighbours() {
        let visited = 0, bulkReads = 0, positioned = -1;
        const view = {
            count: 10000, height: 300, originY: 0, contentY: 150007, contentHeight: 300000,
            indexAt: (x, y) => Math.floor(y / 30),
            itemAtIndex: i => ({ y: i * 30, height: 30 }),
            cancelFlick: () => {}, forceLayout: () => {},
            positionViewAtIndex: i => { positioned = i; }
        };
        const read = i => { ++visited; return "id-" + i; };
        const keys = () => { ++bulkReads; return ["other", "id-4999", "id-5001"]; };
        const anchor = TaskViewport.capture(view, keys, read);
        compare(visited, 3);
        view.contentY = 0;
        TaskViewport.restore(view, anchor, keys, read);
        compare(visited, 4);
        compare(bulkReads, 0);
        compare(positioned, 5000);
        compare(view.contentY, 150007);

        // The task was removed while away. Prefer the next over the previous.
        view.count = 3;
        TaskViewport.restore(view, anchor, keys, i => i < view.count ? "other" : "");
        compare(bulkReads, 1);
        compare(positioned, 2);
    }
    function test_temporary_search_restores_task_and_offset_in_both_views() {
        seed(140);
        try {
            for (const kind of ["KanbanBoard", "TaskListView"]) {
                const lens = createTemporaryQmlObject("import TodoCpp; " + kind + " { anchors.fill: parent }", host);
                const board = kind === "KanbanBoard";
                if (!board) lens.groupBy = "flat";
                let list = null;
                tryVerify(() => {
                    list = board ? _longColumn(lens) : findChild(lens, "task-list");
                    return list && list.height > 0 && list.count > 16;
                });
                const count = list.count;
                for (const deleted of [false, true]) {
                    // Leave enough cards below the anchor after a deletion, even
                // with a short, single-line card on a tall viewport. At the
                // bottom a view must clamp to its natural end instead.
                list.positionViewAtIndex(4, ListView.Beginning);
                    waitForRendering(list, 250);
                    list.contentY += 7;
                    const place = _place(list);
                    verify(!!place.id && place.index > 0, kind);
                    const next = list.itemAtIndex(place.index + 1).taskId;
                    lens.searchText = "nomatch9870601";
                    tryCompare(list, "count", 0);
                    if (deleted) {
                        AppController.deleteTask(place.id);
                        tc.seededIds.splice(tc.seededIds.indexOf(place.id), 1);
                    }
                    lens.searchText = "";
                    tryCompare(list, "count", count - Number(deleted));
                    tryVerify(() => _place(list).id === (deleted ? next : place.id),
                              2000, kind + " should return to the same task or its neighbour");
                    tryVerify(() => Math.abs(_place(list).offset - place.offset) <= 1, 1000, kind + " keeps its reading position");
                }
                lens.destroy();
                wait(0);
            }
        } finally { unseed(); }
    }

    function test_a_folded_column_counts_and_reveals_selection_before_building_cards() {
        const saved = AppController.appSettingsJson;
        const status = AppController.statuses.find(s => AppController.statusCategory(s.id) !== "done").id;
        const draft = AppController.newTaskDraft(status);
        draft._isNew = true;
        draft.title = "Selection under a folded column";
        verify(AppController.saveTask(draft));
        let board = null;
        try {
            const settings = JSON.parse(saved || "{}");
            settings.boardCollapsed = [status];
            AppController.appSettingsJson = JSON.stringify(settings);
            board = createTemporaryQmlObject('import TodoCpp; KanbanBoard { anchors.fill: parent }', host);
            waitForRendering(board);
            const col = board.columnAt(AppController.statuses.findIndex(s => s.id === status));
            verify(col.folded);
            verify(col.taskFilter.ids().indexOf(draft.id) >= 0);
            compare(countCards(col.taskList, { n: 0 }).n, 0);
            AppController.setSelectedTaskIds([draft.id]);
            tryCompare(board, "foldedCount", 1);
            board.revealSelected();
            tryVerify(() => !col.folded && col.taskList.count === col.taskFilter.count);
            tryVerify(() => !!col.taskList.itemAtIndex(col.taskFilter.ids().indexOf(draft.id)));
            verify(AppController.isTaskSelected(draft.id));
            board.toggleCollapsed(status);
            verify(col.folded);
            compare(col.taskList.count, col.taskFilter.count, "folding again detached the live list");
        } finally {
            if (board) { board.destroy(); wait(0); }
            AppController.clearSelection();
            AppController.appSettingsJson = saved;
            AppController.deleteTask(draft.id);
            AppController.clearPendingUndo();
        }
    }

    function test_the_board_builds_one_delegate_per_task_not_per_column() {
        const n = 300;
        seed(n);

        const board = createTemporaryQmlObject(
            'import TodoCpp; KanbanBoard { anchors.fill: parent }', host);
        verify(board !== null);
        wait(0);   // let the Repeaters populate

        const columns = AppController.statuses.length;
        const acc = countCards(board, { n: 0 });
        console.log("BoardScale: " + n + " tasks, " + columns + " columns -> "
                    + acc.n + " card delegates");

        // The bug, stated as a bound: one card per task, give or take the
        // couple a column may keep around, NOT one per task per column.
        verify(acc.n <= n * 2,
               "the board built " + acc.n + " delegates for " + n + " tasks across "
               + columns + " columns — it is instantiating every task in every column");
        // And the columns are virtualised: a tall column builds what fits on
        // screen, not every card it holds (audit A5).
        verify(acc.n < n / 2,
               "the board built " + acc.n + " delegates for " + n + " tasks — columns are not virtualised");
        // Finish the view lifetime before dropping its entire fixture. A
        // queued ListView incubation can otherwise outlive the source rows.
        board.destroy();
        wait(0);
        unseed();
    }

    // Filtering moved from a per-card JS predicate into the per-column proxy,
    // so the behaviour the user sees has to be re-checked at the board level:
    // each column shows its own status, the counts add up, and a search
    // narrows every column at once.
    function test_each_column_shows_only_its_own_tasks_and_counts_them() {
        seed(40);
        const board = createTemporaryQmlObject(
            'import TodoCpp; KanbanBoard { anchors.fill: parent }', host);
        verify(board !== null);
        wait(0);

        // Every task lands in exactly one column, so the per-status tallies
        // must add back up to the model's row count.
        const total = AppController.tasks.rowCount();
        let summed = 0;
        const seen = {};
        for (let c = 0; c < AppController.statuses.length; c++) {
            const id = AppController.statuses[c].id;
            seen[id] = 0;
        }
        for (let i = 0; i < AppController.tasks.rowCount(); i++) {
            const idx = AppController.tasks.index(i, 0);
            const st = String(AppController.tasks.data(idx, Qt.UserRole + 5));
            if (seen[st] !== undefined) seen[st]++;
        }
        for (const k in seen) summed += seen[k];
        compare(summed, total, "every task belongs to exactly one column");

        // The lists lay their cards out on their next polish, not inside the
        // property write, so every count below waits for the board to settle
        // rather than sampling it after a single event-loop turn — which was
        // whatever the previous run had left in the pool.
        const shown = () => countCards(board, { n: 0, shown: true }).n;
        tryVerify(() => shown() > 0, 2000, "the board shows no cards");
        wait(50);
        const full = shown();

        board.searchText = "task 1";
        const matching = shownIdsAllowed(board);
        verify(matching.count > 0, "a search that matches something must leave something");
        tryVerify(() => shown() < full && shown() > 0, 2000,
                  "a search must narrow the board (" + shown() + " vs " + full + ")");
        // A newly revealed column still owns its old delegates until the
        // first frame. No stale card may make it to that painted frame.
        waitForRendering(board);
        // Every card still on the board is one the columns kept.
        const stray = [];
        forEachShownCard(board, c => { if (!matching.ids[c.taskId]) stray.push(c.taskId); });
        compare(stray.length, 0, "cards the search filtered out are still on the board: " + stray.join(", "));

        board.searchText = "";
        tryVerify(() => shown() >= full, 2000, "clearing the search did not bring the cards back");
    }

    // The ids every column's proxy admits, i.e. what the board may show.
    function shownIdsAllowed(board) {
        const out = { ids: {}, count: 0 };
        function rec(o) {
            if (!o) return;
            if (o.taskFilter !== undefined && o.statusId !== undefined) {
                const ids = o.taskFilter.ids();
                for (let i = 0; i < ids.length; i++) { out.ids[ids[i]] = true; out.count++; }
            }
            const kids = o.children || [];
            for (let i = 0; i < kids.length; i++) rec(kids[i]);
        }
        rec(board);
        return out;
    }

    function forEachShownCard(item, fn) {
        if (!item) return;
        if (String(item.objectName) === "tc-card" && item.visible) fn(item);
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) forEachShownCard(kids[i], fn);
    }
}
