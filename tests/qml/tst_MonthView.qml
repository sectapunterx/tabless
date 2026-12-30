// MonthView: month / custom-range calendar (companion to WeekView).
//
// Covers: load-smoke against the live AppController, the taskClicked /
// eventClicked signal contracts, the pure helpers (isSameDay, priColor,
// passesFilter), grid geometry + step() in both "month" and "weeks" modes,
// and buildCells() picking up real task deadlines and events from the models.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "MonthView"
    when: windowShown
    visible: true
    width: 600
    height: 500

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    // Smoke: the component instantiates against the live singleton and the
    // month grid holds the weeks the month touches (DG-050), 4 to 6.
    function test_monthview_load() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        compare(mv.mode, "month");
        verify(mv.rows >= 4 && mv.rows <= 6, "rows " + mv.rows);
        compare(mv.cells.length, mv.rows * 7);
    }

    function test_tray_drop_uses_its_owner_and_preserves_a_newer_plan() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        const draft = AppController.newTaskDraft("todo");
        draft.title = "Month tray address";
        draft.scheduledAt = null;
        draft.dueAt = new Date(2031, 4, 25);
        draft.dueHasTime = false;
        AppController.saveTask(draft);
        try {
            const day = new Date(2031, 4, 20);
            const source = { taskId: draft.id };
            verify(!mv.dropUndated(source, day));
            source.owner = AppController.activeProfileId + "-elsewhere";
            verify(!mv.dropUndated(source, day));
            source.owner = AppController.activeProfileId;
            verify(mv.dropUndated(source, day));
            verify(!mv.dropUndated(source, new Date(2031, 4, 21)));
            const saved = AppController.taskById(draft.id);
            verify(mv.isSameDay(saved.scheduledAt, day));
            verify(!saved.scheduledHasTime);
            verify(mv.isSameDay(saved.dueAt, draft.dueAt));
        } finally {
            AppController.deleteTask(draft.id);
        }
    }

    // October 2026 starts on a Thursday and fits five weeks: no trailing
    // week of November (DG-050, X-Oth-DayMonth).
    function test_month_has_only_the_weeks_it_touches() {
        const prev = AppController.selectedDate;
        AppController.selectedDate = new Date(2026, 9, 9);
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        if (Theme.weekStart !== "sun") {
            compare(mv.rows, 5);
            compare(mv.cells[0].date.getDate(), 28);
            compare(mv.cells[34].date.getDate(), 1);
        }
        verify(mv.cells[mv.cells.length - 1].date >= new Date(2026, 9, 31), "the 31st is on the grid");
        AppController.selectedDate = prev;
    }

    // Signal contract: taskClicked carries the task id.
    function test_taskclicked_signal_contract() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        let got = "";
        mv.taskClicked.connect(function(id) { got = id; });
        mv.taskClicked("HEAP-mv-task");
        compare(got, "HEAP-mv-task");
    }

    // Signal contract: eventClicked carries the occurrence as well as the id.
    // A repeating event is stored once, so every occurrence of a series shares
    // the master's id and the id alone cannot say which date was clicked.
    function test_eventclicked_signal_contract() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        let got = "";
        let gotDate = null;
        mv.eventClicked.connect(function(id, occurrence) {
            got = id;
            gotDate = occurrence ? occurrence.occurrenceDate : null;
        });
        const when = new Date(2031, 4, 20);
        mv.eventClicked("ev-mv-probe", { id: "ev-mv-probe", occurrenceDate: when });
        compare(got, "ev-mv-probe");
        compare(gotDate.getDate(), when.getDate());
    }

    // isSameDay compares calendar days, ignoring the clock, and rejects junk.
    function test_helpers_is_same_day() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        const a = new Date(2031, 4, 20, 9, 15);
        const b = new Date(2031, 4, 20, 23, 59);
        const c = new Date(2031, 4, 21, 0, 0);
        verify(mv.isSameDay(a, b), "same calendar day must match regardless of time");
        verify(!mv.isSameDay(a, c), "different days must not match");
        verify(!mv.isSameDay(null, b), "null is never the same day");
        verify(!mv.isSameDay(a, "not-a-date"), "non-dates are rejected");
    }

    // priColor maps priority ids onto the Theme palette (P3 is the fallback).
    function test_helpers_pri_color() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        compare(mv.priColor("P0"), Theme.p0);
        compare(mv.priColor("P1"), Theme.p1);
        compare(mv.priColor("P2"), Theme.p2);
        compare(mv.priColor("P3"), Theme.p3);
        compare(mv.priColor("unknown"), Theme.p3);
    }

    // passesFilter: done tasks are always hidden; searchText matches
    // case-insensitively across title/id/desc; the priority filter only kicks
    // in once at least one priority is enabled. Instance-local state only.
    function test_passes_filter_search_and_priority() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        // searchText is the haystack TaskModel builds (HEAP-117): one
        // lowercased string covering title, id, description, ticket key,
        // labels and assignee. buildCells() copies it onto every task.
        const t = { id: "t-1", title: "Alpha task", desc: "", priority: "P2", status: "todo",
                    searchText: "alpha task t-1 #1234 ada" };

        verify(mv.passesFilter(t), "plain todo task must pass the default filter");
        verify(!mv.passesFilter({ id: "t-2", title: "x", desc: "", priority: "P1", status: "done",
                                  searchText: "x t-2" }),
               "done tasks never pass");

        mv.searchText = "ALPHA";
        verify(mv.passesFilter(t), "search must match the title case-insensitively");
        mv.searchText = "#1234";
        verify(mv.passesFilter(t), "a mirrored issue must be findable by its tracker key");
        mv.searchText = "ada";
        verify(mv.passesFilter(t), "a ticket must be findable by its assignee");
        mv.searchText = "zzz-no-match";
        verify(!mv.passesFilter(t), "non-matching search must filter the task out");
        mv.searchText = "";

        mv.prioritiesFilter = { "P1": true };
        verify(!mv.passesFilter(t), "P2 task must fail with only P1 enabled");
        mv.prioritiesFilter = { "P2": true };
        verify(mv.passesFilter(t), "P2 task must pass with P2 enabled");
    }

    // Month mode: 6x7 grid, title is the anchor month, and step() moves the
    // selected date one month (clamped to day 28) in either direction.
    function test_month_mode_grid_and_step() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 452);
        day.setHours(0, 0, 0, 0);
        AppController.selectedDate = day;

        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        verify(mv.rows >= 4 && mv.rows <= 6);
        compare(mv.cells.length, mv.rows * 7);
        compare(mv.rangeTitle(), Qt.formatDate(day, "MMMM yyyy"));

        mv.step(1);
        const fwd = shiftMonth(day, 1);
        verify(mv.isSameDay(AppController.selectedDate, fwd),
               "step(1) must advance the selected date one month");

        mv.step(-1);
        const back = shiftMonth(fwd, -1);
        verify(mv.isSameDay(AppController.selectedDate, back),
               "step(-1) must go back one month");

        AppController.selectedDate = prev;
    }

    // Same rule as MonthView._sameDayNextMonth, spelled out independently.
    function shiftMonth(d, dir) {
        const y = d.getFullYear();
        const m = d.getMonth() + dir;
        const last = new Date(y, m + 1, 0).getDate();
        return new Date(y, m, Math.min(d.getDate(), last));
    }

    // step() used to clamp the day of month to 28 outright. That is safe
    // against JS Date overflow but lossy in one direction: stepping off the
    // 31st landed on the 28th and stayed there, so a month of paging left the
    // selection three days adrift. The day must survive where the target month
    // is long enough to hold it.
    function test_month_step_keeps_the_day_of_month() {
        const prev = AppController.selectedDate;
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');

        // 31 → 30: the case the flat clamp got wrong (it gave April 28).
        AppController.selectedDate = new Date(2027, 2, 31);   // 31 Mar 2027
        mv.step(1);
        const april = AppController.selectedDate;
        compare(april.getMonth(), 3);
        compare(april.getDate(), 30);

        // 31 → February: clamped to the month's real length, not to 28+.
        AppController.selectedDate = new Date(2027, 0, 31);   // 31 Jan 2027
        mv.step(1);
        const feb = AppController.selectedDate;
        compare(feb.getMonth(), 1);
        compare(feb.getDate(), 28);

        // A leap February keeps its 29th.
        AppController.selectedDate = new Date(2028, 0, 31);   // 31 Jan 2028
        mv.step(1);
        const leap = AppController.selectedDate;
        compare(leap.getMonth(), 1);
        compare(leap.getDate(), 29);

        // Stepping back over a year boundary still works.
        AppController.selectedDate = new Date(2027, 0, 15);
        mv.step(-1);
        const dec = AppController.selectedDate;
        compare(dec.getFullYear(), 2026);
        compare(dec.getMonth(), 11);
        compare(dec.getDate(), 15);

        AppController.selectedDate = prev;
    }

    // Weeks mode: N x 7 grid anchored at the week of selectedDate, and step()
    // jumps by the whole visible span (rows * 7 days).
    function test_weeks_mode_grid_and_step() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 455);
        day.setHours(0, 0, 0, 0);
        AppController.selectedDate = day;

        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        mv.mode = "weeks";
        mv.weeksCount = 2;
        compare(mv.rows, 2);
        compare(mv.cells.length, 14);
        verify(mv.isSameDay(mv.cells[0].date, mv.startOfWeek(day)),
               "weeks grid must start at the week containing the anchor");

        mv.step(1);
        const fwd = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 14);
        verify(mv.isSameDay(AppController.selectedDate, fwd),
               "step(1) in weeks mode must jump rows*7 days forward");

        AppController.selectedDate = prev;
    }

    // rows clamps weeksCount into 1..8 without touching the property itself.
    function test_weeks_count_clamped() {
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        mv.mode = "weeks";
        mv.weeksCount = 0;
        compare(mv.rows, 1);
        compare(mv.cells.length, 7);
        mv.weeksCount = 99;
        compare(mv.rows, 8);
        compare(mv.cells.length, 56);
        mv.weeksCount = 3;
        compare(mv.rows, 3);
        compare(mv.cells.length, 21);
    }

    // buildCells places a real task (via DeadlineRole, the QDate of dueAt) into
    // the cell of its deadline day, and the search filter removes it again.
    function test_cells_include_task_deadline() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 453);
        day.setHours(12, 0, 0, 0);

        const draft = AppController.newTaskDraft("todo");
        draft.title = "monthview cell probe";
        draft.scheduledAt = day;
        draft.dueAt = day;
        draft.hasTime = false;
        AppController.saveTask(draft);

        AppController.selectedDate = day;
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');

        let cell = null;
        for (let k = 0; k < mv.cells.length; k++)
            if (mv.isSameDay(mv.cells[k].date, day)) { cell = mv.cells[k]; break; }
        verify(cell !== null, "the grid must contain a cell for the deadline day");

        let found = false;
        for (let i = 0; i < cell.tasks.length; i++)
            if (cell.tasks[i].id === draft.id) found = true;
        verify(found, "the task must land in its deadline day's cell");

        // Non-matching search filters it back out (direct call: no binding dep).
        mv.searchText = "zzz-no-such-task";
        const cells2 = mv.buildCells();
        let stillThere = false;
        for (let k = 0; k < cells2.length; k++) {
            if (!mv.isSameDay(cells2[k].date, day)) continue;
            for (let i = 0; i < cells2[k].tasks.length; i++)
                if (cells2[k].tasks[i].id === draft.id) stillThere = true;
        }
        verify(!stillThere, "a non-matching search must remove the task from the grid");

        AppController.deleteTask(draft.id);
        AppController.selectedDate = prev;
    }

    // buildCells places a real calendar event (DateRole) into its day's cell.
    // The probe day is emptied first: the test-mode profile persists between
    // runs, so leftovers from earlier runs would otherwise pile up.
    function test_cells_include_event() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 454);
        day.setHours(0, 0, 0, 0);

        const evs = AppController.events;
        for (let i = evs.rowCount() - 1; i >= 0; i--) {
            const idx = evs.index(i, 0);
            const d = evs.data(idx, Qt.UserRole + 7);   // date role
            if (d && d.getFullYear
                && d.getFullYear() === day.getFullYear()
                && d.getMonth() === day.getMonth()
                && d.getDate() === day.getDate())
                AppController.deleteEvent(String(evs.data(idx, Qt.UserRole + 1)));
        }

        const ev = AppController.newEventDraft(10, day);
        ev.title = "monthview event probe";
        ev.date = day;
        AppController.saveEvent(ev);

        AppController.selectedDate = day;
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');

        let cell = null;
        for (let k = 0; k < mv.cells.length; k++)
            if (mv.isSameDay(mv.cells[k].date, day)) { cell = mv.cells[k]; break; }
        verify(cell !== null, "the grid must contain a cell for the event day");

        let found = false;
        for (let i = 0; i < cell.events.length; i++)
            if (cell.events[i].id === ev.id) found = true;
        verify(found, "the event must land in its day's cell");

        AppController.deleteEvent(ev.id);
        AppController.selectedDate = prev;
    }

    // Regression (priority-sort falsy-zero): within a day cell, tasks are sorted
    // by priority with P0 the top tier. A `priRank[p] || 9` comparator demoted
    // P0 (rank 0 is falsy) to the unknown-priority rank, sorting the most
    // critical task LAST. Assert P0 precedes P1 in the same deadline cell.
    function test_p0_task_sorts_before_p1_in_cell() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 456);
        day.setHours(12, 0, 0, 0);

        const p1 = AppController.newTaskDraft("todo");
        p1.title = "mv p1 probe"; p1.priority = "P1";
        p1.scheduledAt = day; p1.dueAt = day; p1.hasTime = false;
        AppController.saveTask(p1);

        const p0 = AppController.newTaskDraft("todo");
        p0.title = "mv p0 probe"; p0.priority = "P0";
        p0.scheduledAt = day; p0.dueAt = day; p0.hasTime = false;
        AppController.saveTask(p0);

        AppController.selectedDate = day;
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');

        let cell = null;
        for (let k = 0; k < mv.cells.length; k++)
            if (mv.isSameDay(mv.cells[k].date, day)) { cell = mv.cells[k]; break; }
        verify(cell !== null, "grid must contain the deadline day cell");

        // Robust to leftover tasks on the day: compare the two seeded ids by
        // their position, not absolute index 0.
        let iP0 = -1, iP1 = -1;
        for (let i = 0; i < cell.tasks.length; i++) {
            if (cell.tasks[i].id === p0.id) iP0 = i;
            if (cell.tasks[i].id === p1.id) iP1 = i;
        }
        verify(iP0 >= 0 && iP1 >= 0, "both seeded tasks must be in the cell");
        verify(iP0 < iP1, "P0 must sort before P1 (highest priority first)");

        AppController.deleteTask(p0.id);
        AppController.deleteTask(p1.id);
        AppController.selectedDate = prev;
    }

    function _findAll(root, pred, out) {
        if (!root) return out;
        if (pred(root)) out.push(root);
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) _findAll(kids[i], pred, out);
        return out;
    }

    // VISU-12: the busiest day kept a fixed 3 tasks + 2 events and its clip
    // cut the "+N" off. The chips now fit the cell, and "+N" is inside it and
    // counts exactly what is not shown.
    function test_a_busy_day_keeps_its_more_counter_inside_the_cell() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 461);
        day.setHours(0, 0, 0, 0);
        const taskIds = [], eventIds = [];
        for (let i = 0; i < 3; i++) {
            const t = AppController.newTaskDraft("todo");
            t.title = "month busy probe " + i;
            t.scheduledAt = day; t.dueAt = day; t.hasTime = false;
            AppController.saveTask(t);
            taskIds.push(t.id);
        }
        for (let i = 0; i < 7; i++) {
            const ev = AppController.newEventDraft(8 + i, day);
            ev.title = "month busy probe ev " + i;
            ev.date = day;
            AppController.saveEvent(ev);
            eventIds.push(ev.id);
        }
        AppController.selectedDate = day;
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        wait(0);
        const cells = _findAll(mv, function (it) {
            return it.cell !== undefined && it.cell.date !== undefined && mv.isSameDay(it.cell.date, day);
        }, []);
        compare(cells.length, 1);
        const cell = cells[0];
        verify(cell.cell.tasks.length >= 3 && cell.cell.events.length >= 7);
        const more = _findAll(cell, function (it) { return it.objectName === "month-more"; }, [])[0];
        verify(more.visible, "the busy day shows no +N");
        compare(more.text, "+" + (cell._total - cell._tasksShown - cell._eventsShown));
        const p = more.mapToItem(cell, 0, 0);
        verify(p.y + more.height <= cell.height, "+N is cut off: bottom " + (p.y + more.height) + " of " + cell.height);

        mv.destroy();
        for (const id of taskIds) AppController.deleteTask(id);
        for (const id of eventIds) AppController.deleteEvent(id);
        AppController.clearPendingUndo();
        AppController.selectedDate = prev;
    }

    // F3-EYES-9: in a narrow cell "+3 more · 2 meetings" is not cut at the
    // cell's edge: the meetings part goes, what is left elides.
    function test_the_more_line_fits_a_narrow_cell() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 467);
        day.setHours(0, 0, 0, 0);
        const taskIds = [], eventIds = [];
        for (let i = 0; i < 4; i++) {
            const t = AppController.newTaskDraft("todo");
            t.title = "month narrow probe " + i;
            t.scheduledAt = day; t.dueAt = day; t.hasTime = false;
            AppController.saveTask(t);
            taskIds.push(t.id);
        }
        for (let i = 0; i < 4; i++) {
            const ev = AppController.newEventDraft(8 + i, day);
            ev.title = "month narrow probe ev " + i;
            ev.date = day;
            AppController.saveEvent(ev);
            eventIds.push(ev.id);
        }
        AppController.selectedDate = day;
        try {
            for (const w of [560, 700, 1400]) {
                const holder = createTemporaryQmlObject('import QtQuick; Item { width: ' + w + '; height: 520 }', host);
                const mv = createTemporaryQmlObject('import TodoCpp; MonthView { anchors.fill: parent; chrome: false }', holder);
                wait(0);
                const cell = _findAll(mv, function (it) {
                    return it.cell !== undefined && it.cell.date !== undefined && mv.isSameDay(it.cell.date, day);
                }, [])[0];
                const more = _findAll(cell, function (it) { return it.objectName === "month-more"; }, [])[0];
                verify(more.visible, w + ": the busy day says more");
                const p = more.mapToItem(cell, 0, 0);
                verify(p.x + more.width <= cell.width + 0.5, w + ": the line ends inside the cell");
                verify(more.contentWidth <= more.width + 0.5 || more.truncated, w + ": '" + more.text + "' " + more.contentWidth + " > " + more.width);
                verify(more.text.indexOf(I18n.t("cal.moreN").arg(more._extra)) === 0, more.text);
                holder.destroy();
            }
        } finally {
            for (const id of taskIds) AppController.deleteTask(id);
            for (const id of eventIds) AppController.deleteEvent(id);
            AppController.clearPendingUndo();
            AppController.selectedDate = prev;
        }
    }

    // SHELL-17: the grid is one Tab stop; arrows move the selected day by a
    // day / a week, and the cells carry names for a screen reader.
    function test_the_grid_moves_the_day_from_the_keyboard() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 470);
        day.setHours(0, 0, 0, 0);
        AppController.selectedDate = day;
        const mv = make('import TodoCpp; MonthView { anchors.fill: parent }');
        const grid = findChild(mv, "month-grid");
        verify(grid !== null);
        verify(grid.activeFocusOnTab);
        grid.forceActiveFocus();
        keyClick(Qt.Key_Right);
        verify(mv.isSameDay(AppController.selectedDate, new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1)));
        keyClick(Qt.Key_Down);
        verify(mv.isSameDay(AppController.selectedDate, new Date(day.getFullYear(), day.getMonth(), day.getDate() + 8)));
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Left);
        verify(mv.isSameDay(AppController.selectedDate, day));
        verify(mv.dayLabel(day).length > 0);
        mv.destroy();
        AppController.selectedDate = prev;
    }
}
