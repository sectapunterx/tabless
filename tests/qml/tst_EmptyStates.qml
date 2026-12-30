// APP-191: every view has an EmptyState for when it has nothing to show —
// what appears there and what to press next — and a search that matches
// nothing says so instead of calling the view empty.
//
// The QML test profile persists between runs and may hold tasks, so "empty"
// is made by moving to a far-off date or searching for nothing.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "EmptyStates"
    when: windowShown
    visible: true
    width: 1000
    height: 700

    Item { id: host; anchors.fill: parent }

    readonly property string nothing: "zzqx-no-such-thing-7f1"
    property date savedDate

    function initTestCase() { tc.savedDate = AppController.selectedDate; }
    function cleanup() { AppController.selectedDate = tc.savedDate; }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    // An EmptyState that is up, with a title and a next step.
    function verifyState(item, what) {
        verify(item !== null, what + ": no empty state");
        tryVerify(() => item.visible, 2000, what + " empty state not shown");
        verify(item.title.length > 0, what + ": no title");
        verify(item.title.indexOf(".") !== 0 && item.title.indexOf("empty.") < 0, what + ": raw key " + item.title);
    }

    function activate(state, byMouse) {
        verify(state.lineLink, state.line);
        const link = findChild(state, "empty-state-link");
        tryVerify(() => link && link.visible && link.width > 0 && link.height > 0);
        if (byMouse) {
            tryVerify(() => state.opacity > 0.9);
            waitForRendering(link);
            mouseClick(link, link.width / 2, link.height / 2, Qt.LeftButton);
            return;
        }
        link.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => link.activeFocus);
        keyClick(Qt.Key_Return);
    }

    function task(id, priority) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = id;
        d.title = "Handle " + id;
        d.priority = priority;
        verify(AppController.saveTask(d));
    }

    function test_board_and_list_distinguish_new_profile_from_archived_work() {
        const prev = AppController.activeProfileId;
        const pid = AppController.createProfile("empty-tasks", "#5cc2dd");
        verify(pid !== "");
        const saved = AppController.shortcutFor("task.new");
        try {
            const b = make('import TodoCpp; KanbanBoard { anchors.fill: parent }');
            const board = findChild(b, "board-empty-state");
            verifyState(board, "board");
            verify(AppController.setShortcut("task.new", ""));
            compare(board.line, I18n.t("keys.row.newTask"));
            compare(board.keyHint, "");
            verify(board.primaryAction);
            let created = [];
            let archived = 0;
            b.createInStatus.connect(status => created.push("board-" + status));
            b.archiveRequested.connect(() => ++archived);
            activate(board, true);
            b.visible = false;
            const l = make('import TodoCpp; TaskListView { anchors.fill: parent }');
            const list = findChild(l, "list-empty");
            verifyState(list, "list");
            compare(list.line, I18n.t("keys.row.newTask"));
            l.createRequested.connect(() => created.push("list"));
            l.archiveRequested.connect(() => ++archived);
            activate(list);
            compare(created.join(","), "board-,list");
            task("EMPTY-A", "P1");
            tryVerify(() => !list.visible && l.taskCount === 1);
            AppController.setArchived("EMPTY-A", true);
            verifyState(list, "archived list");
            compare(list.title, I18n.t("board.empty.archivedTitle"));
            activate(list, true);
            l.visible = false;
            b.visible = true;
            verifyState(board, "archived board");
            compare(board.title, list.title);
            activate(board);
            compare(archived, 2);
            compare(created.length, 2);
            b.showArchived = true;
            tryVerify(() => !board.visible, 2000, "archive overlay obscures a visible card");
            b.searchText = "is:archived";
            tryVerify(() => !board.visible);
            l.showArchived = true;
            l.searchText = "is:archived";
            l.visible = true;
            tryVerify(() => !list.visible && l.taskCount === 1);
        } finally {
            AppController.setShortcut("task.new", saved);
            AppController.clearPendingUndo();
            AppController.deleteProfile(pid);
            AppController.activeProfileId = prev;
        }
    }

    function test_calendar_acts_on_the_empty_period_and_the_whole_task_filter() {
        const prev = AppController.activeProfileId;
        const pid = AppController.createProfile("empty-period", "#5cc2dd");
        verify(pid !== "");
        const settings = AppController.appSettingsJson;
        const saved = AppController.shortcutFor("cal.newEvent");
        try {
            AppController.selectedDate = new Date(2099, 5, 15);
            const cal = make('import TodoCpp; CalendarView { anchors.fill: parent }');
            cal.setTrayOpen(false);
            let meetings = 0;
            let cleared = 0;
            cal.newMeetingRequested.connect(() => ++meetings);
            cal.resetFilterRequested.connect(() => ++cleared);
            tryVerify(() => !!findChild(cal, "week-empty"));
            const state = findChild(cal, "week-empty");
            const tray = findChild(cal, "undated-tray");
            verifyState(state, "new calendar");
            const plus = findChild(cal, "calendar-new-event");
            compare(plus.shortcutHint, AppController.shortcutText("cal.newEvent"));
            compare(state.line, I18n.t("calendar.empty.new").arg(plus.shortcutHint));
            verify(AppController.setShortcut("cal.newEvent", ""));
            tryCompare(state, "line", I18n.t("calendar.empty.newNoKey"));
            activate(state, true);
            compare(meetings, 1);
            task("EMPTY-PLANNED", "P2");
            task("EMPTY-LATER", "P1");
            tryCompare(tray, "count", 2);
            const day = new Date(2099, 6, 12, 12, 30);
            AppController.rescheduleTask("EMPTY-PLANNED", "scheduled", day, true);
            tryCompare(tray, "count", 1);
            cal.searchText = "priority:p1 OR priority:p2";
            compare(tray.count, 1, "an OR branch cannot bring scheduled tasks into the tray");
            compare(tray.items[0].id, "EMPTY-LATER");
            cal.searchText = "";
            cal.prioritiesFilter = { P2: true };
            tryCompare(tray, "count", 0);
            tryCompare(state, "line", I18n.t("view.empty.resetFilter"));
            activate(state);
            compare(cleared, 1);
            cal.prioritiesFilter = {};
            tryCompare(state, "line", I18n.t("calendar.empty.undated").arg(1));
            activate(state);
            tryVerify(() => tray.visible && cal.trayOpen);
            tryVerify(() => {
                const key = findChild(tray, "undated-key-EMPTY-LATER");
                return key && key.activeFocus;
            }, 2000, "opening from the calendar puts the keyboard on the first task");
            keyClick(Qt.Key_Return);
            compare(tray.armedId, "EMPTY-LATER");
            compare(meetings, 1);
        } finally {
            AppController.setShortcut("cal.newEvent", saved);
            AppController.appSettingsJson = settings;
            AppController.clearPendingUndo();
            AppController.deleteProfile(pid);
            AppController.activeProfileId = prev;
        }
    }

    function test_calendar_tray_refresh_keeps_the_task_or_the_search_field_focused() {
        const tray = make('import TodoCpp; UndatedTray { anchors.fill: parent; includeUndated: false }');
        const rows = [];
        for (let i = 0; i < 42; ++i)
            rows.push({ id: "TRAY-" + i, title: "Handle item " + i, category: "todo" });
        tray.deadlineItems = rows;
        const field = findChild(tray, "undated-tray-find");
        tryVerify(() => field.visible && field.width > 0);
        verify(tray.focusRow(2));
        tray.deadlineItems = rows.slice().reverse();
        const list = findChild(tray, "undated-tray-list");
        tryVerify(() => {
            const row = list.currentItem;
            if (!row || row.taskId !== "TRAY-2" || list.height < row.height) return false;
            const y = row.mapToItem(list, 0, 0).y;
            return y >= -1 && y + row.height <= list.height + 1;
        }, 2000, "the current task should be visible after the first layout");
        keyClick(Qt.Key_Return);
        compare(tray.armedId, "TRAY-2", "Enter must act on the original task after a reorder");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(tray.armedId, "TRAY-1", "Down follows the new row order");

        field.forceActiveFocus();
        tray.deadlineItems = rows;
        waitForRendering(tray);
        verify(field.activeFocus, "a refreshed list cannot take focus out of search");
    }

    function test_board() {
        const b = make('import TodoCpp; KanbanBoard { anchors.fill: parent }');
        const s = findChild(b, "board-empty-state");
        verify(s !== null);
        verify(s.title.length > 0 && s.line.length > 0, "the whole-board state says what to press");
        compare(s.keyHint, AppController.shortcutText(s.shortcutId));
    }

    // EYE-4: a board with no cards says so once. Every column used to add
    // its own "Nothing here yet" under the board's state: eight at once.
    function test_empty_board_has_one_empty_state() {
        const prev = AppController.activeProfileId;
        const pid = AppController.createProfile("eyes-probe-empty", "#5cc2dd");
        verify(pid !== "");
        try {
            tryVerify(() => (AppController.statusCounts["_total"] || 0) === 0, 2000, "the new profile is not empty");
            const b = make('import TodoCpp; KanbanBoard { anchors.fill: parent }');
            const s = findChild(b, "board-empty-state");
            verifyState(s, "empty board");
            const shown = [];
            let cols = 0;
            (function walk(it) {
                if (!it) return;
                if (it.objectName === "column-empty") cols++;
                if (it.objectName === "column-empty" && it.visible && it.parent.visible) shown.push(it);
                const kids = it.children || [];
                for (let i = 0; i < kids.length; i++) walk(kids[i]);
            })(b);
            verify(cols > 0, "no columns on the board");
            const open = AppController.statuses.filter(st => !b.isDoneColumn(st.id) && !b.collapsed[st.id]);
            verify(open.length > 0);
            tryVerify(() => open.every(st => !b.isFolded(st.id)), 2000, "a blank board has only vertical labels");
            verify(!b.isAutoStrip(open[0].id), "the first column should remain available for the first task");
            compare(shown.length, 0, "columns still say they are empty under the board's state");
        } finally {
            AppController.deleteProfile(pid);
            AppController.activeProfileId = prev;
        }
    }

    function test_board_empty_state_reads_the_actual_column_filters() {
        const owner = AppController.activeProfileId;
        const blank = AppController.createProfile("Empty filter");
        const pid = AppController.createProfile("Filtered done");
        try {
            const task = AppController.newTaskDraft("done");
            task.title = "Closed release";
            task.priority = "P0";
            verify(AppController.saveTask(task));
            const b = make('import TodoCpp; KanbanBoard { anchors.fill: parent }');
            b.searchText = "is:open";
            b.prioritiesFilter = {P0:true};
            const empty = findChild(b, "board-empty-state");
            const done = () => {
                for (let i = 0; i < AppController.statuses.length; ++i) {
                    const col = b.columnAt(i);
                    if (col && col.isDone && col.visibleCount > 0) return col;
                }
                return null;
            };
            tryVerify(() => !!done());
            compare(b.nothingFound, false);
            verify(!empty.visible);
            b.searchText = "is:open Closed";
            tryVerify(() => b.nothingFound && empty.visible);
            b.searchText = "is:done";
            tryVerify(() => !b.nothingFound && !!done());
            b.prioritiesFilter = {P1:true};
            tryVerify(() => b.nothingFound);
            b.prioritiesFilter = {};
            tryVerify(() => !b.nothingFound);
            AppController.activeProfileId = blank;
            tryVerify(() => b.nothingFound);
            AppController.activeProfileId = pid;
            tryVerify(() => !b.nothingFound && !!done());
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(pid);
            AppController.deleteProfile(blank);
        }
    }

    // FUNC-1: a search that hides every card says so once, for the board,
    // like the other views — not "Nothing here yet" in every column, nor an
    // invitation to drag a card into a column the search emptied.
    function test_long_filter_leaves_reset_reachable_in_both_task_views() {
        for (const kind of ["KanbanBoard", "TaskListView"]) {
            const v = make("import TodoCpp; " + kind + " { width: 355; height: 292 }");
            v.searchText = tc.nothing.repeat(90);
            const s = findChild(v, kind === "KanbanBoard" ? "board-empty-state" : "list-empty");
            verifyState(s, kind);
            const title = findChild(s, "empty-state-title");
            tryVerify(() => title.truncated && title.lineCount <= 3);
            const button = findChild(s, "empty-state-link");
            tryVerify(() => button && button.visible && button.height > 0);
            compare(button.keyHint, "Esc");
            const pt = button.mapToItem(v, 0, 0);
            verify(pt.x >= 0 && pt.y >= 0 && pt.x + button.width <= v.width + 1
                   && pt.y + button.height <= v.height + 1, kind + " clipped its reset button");
            let resets = 0;
            v.resetFilterRequested.connect(() => ++resets);
            activate(s, kind === "KanbanBoard");
            compare(resets, 1);
            v.visible = false;
        }
    }

    function test_board_search_finds_nothing() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true; d.id = "EMPTY-FUNC1"; d.title = "func1 probe";
        verify(AppController.saveTask(d));
        try {
            const b = make('import TodoCpp; KanbanBoard { anchors.fill: parent }');
            const s = findChild(b, "board-empty-state");
            tryVerify(() => !s.visible, 2000, "the board has a task but says it is empty");
            b.searchText = tc.nothing;
            verifyState(s, "board search");
            // DG-160: one plain line naming the filter, and the way back.
            compare(s.title, I18n.t("view.empty.noMatchFor").arg(tc.nothing));
            compare(s.line, I18n.t("query.resetFilters"));
            compare(s.keyHint, "Esc");
            verify(b.nothingFound);
            verify(!findChild(b, "board-empty"), "no card behind the empty state (R3-131)");
            const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "resetFilterRequested" }', b);
            spy.target = b;
            s.lineActivated();
            compare(spy.count, 1);
            const cols = [];
            (function walk(it) {
                if (!it) return;
                if (it.objectName === "column-empty") cols.push(it);
                const kids = it.children || [];
                for (let i = 0; i < kids.length; i++) walk(kids[i]);
            })(b);
            verify(cols.length > 0);
            for (const c of cols) verify(!c.parent.visible, "a column still says it is empty");
            // The column counts already say zero. No repeated empty messages
            // under every other column while one matching card is visible.
            b.searchText = "func1 probe";
            tryVerify(() => !s.visible, 2000);
            for (const c of cols) verify(!c.parent.visible, "repeated empty result in a filtered column");
        } finally {
            AppController.deleteTask("EMPTY-FUNC1");
            AppController.clearPendingUndo();
        }
    }

    function test_week() {
        AppController.selectedDate = new Date(2099, 5, 15);
        const v = make('import TodoCpp; WeekView { anchors.fill: parent }');
        const s = findChild(v, "week-empty");
        verifyState(s, "week");
        compare(s.title, I18n.t("week.empty.title"));
        // "S на задаче — поставить на день" (R3-133).
        verify(s.line.indexOf(AppController.shortcutText("task.schedule")) >= 0, s.line);
        v.searchText = tc.nothing;
        // "Ничего под «…»" + "сбросить фильтр · Esc", as on the board (R4-100).
        tryCompare(s, "line", I18n.t("view.empty.resetFilter"));
        verify(s.lineLink);
        verify(s.title !== I18n.t("week.empty.title"), s.title);
    }

    function test_month() {
        AppController.selectedDate = new Date(2099, 5, 15);
        const v = make('import TodoCpp; MonthView { anchors.fill: parent }');
        verify(v.monthEmpty);
        const card = findChild(v, "month-empty");
        verify(card !== null && card.visible);
        const state = findChild(card, "month-empty-state");
        verifyState(state, "month");
        compare(state.title, I18n.t("month.empty.title"));
        v.searchText = tc.nothing;
        tryCompare(state, "line", I18n.t("view.empty.resetFilter"));
        verify(state.lineLink);
        verify(state.title !== I18n.t("month.empty.title"), state.title);
    }

    function test_notes_list() {
        const p = make('import TodoCpp; NotesListPane { width: 240; height: 600 }');
        p.setFilter(tc.nothing);
        const state = findChild(p, "notes-empty");
        verifyState(state, "notes");
        compare(state.line, I18n.t("notes.noMatches.hint"));
        activate(state, true);
        compare(p.filter, "");
    }

    function test_docs_page_pane() {
        const p = make('import TodoCpp; MdEditorPane { width: 600; height: 400; pageId: ""; emptyText: "pick" }');
        verifyState(findChild(p, "md-editor-empty"), "doc page");
    }

    function test_palette_search_finds_nothing() {
        const cp = make('import TodoCpp; CommandPalette { }');
        cp.open();
        tryVerify(() => cp.opened);
        const empties = [];
        const walk = (it) => {
            if (!it) return;
            if (it.title !== undefined && it.line !== undefined && it.compact !== undefined) empties.push(it);
            for (let i = 0; i < (it.children || []).length; i++) walk(it.children[i]);
        };
        walk(cp.contentItem);
        verify(empties.length > 0, "the palette has an empty state");
        cp.close();
    }
}
