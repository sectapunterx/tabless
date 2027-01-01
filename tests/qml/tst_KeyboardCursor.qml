// One keyboard cursor in every view (APP-276), regions on F6 (APP-277) and
// a keyboard path for every drag (APP-278): the week, the month and Today
// walk tasks and meetings with j / k / h / l, move and stretch them, and
// every change takes one Ctrl+Z. Drives the real Main.qml with real keys.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "KeyboardCursor"
    when: windowShown

    property var win: null
    property var tasks: []
    property var events: []
    property date day: new Date()
    property date prevDate: new Date()

    function initTestCase() {
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        verify(comp.status === Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        tc.win.width = 1456;
        tc.win.height = 939;
        AppController.resetAllShortcuts();
        wait(1200);   // splash
        tc.win.requestActivate();
        tc.prevDate = AppController.selectedDate;
    }

    function cleanupTestCase() {
        AppController.selectedDate = tc.prevDate;
        if (tc.win) tc.win.destroy();
        tc.win = null;
    }

    // A far day with one task at 10:00 and one meeting at 12:00, nothing else.
    function init() {
        const d = new Date();
        d.setDate(d.getDate() + 777);
        d.setHours(0, 0, 0, 0);
        // A Wednesday, so a day either side stays in the same week.
        while (d.getDay() !== 3) d.setDate(d.getDate() + 1);
        tc.day = d;
        const t = AppController.newTaskDraft("todo");
        t._isNew = true;
        t.id = "KCUR-1";
        t.title = "kcur probe task";
        t.scheduledAt = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 10, 0);
        t.scheduledHasTime = true;
        AppController.saveTask(t);
        tc.tasks = ["KCUR-1"];
        const ev = AppController.newEventDraft(12, d);
        ev.title = "kcur probe meeting";
        ev.date = d;
        ev.start = 12;
        ev.end = 13;
        AppController.saveEvent(ev);
        tc.events = [ev.id];
        AppController.selectedDate = d;
        closeAll();
    }

    function cleanup() {
        closeAll();
        for (let i = 0; i < tc.tasks.length; i++) AppController.deleteTask(tc.tasks[i]);
        for (let i = 0; i < tc.events.length; i++) AppController.deleteEvent(tc.events[i]);
        tc.tasks = [];
        tc.events = [];
        AppController.clearPendingUndo();
        AppController.resetAllShortcuts();
    }

    function typeName(o) {
        const s = String(o);
        const i = s.indexOf("(");
        return i > 0 ? s.slice(0, i) : s;
    }
    function popup(prefix) {
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (!o || o.opened === undefined || o.open === undefined) continue;
            if (typeName(o).indexOf(prefix) === 0 || o.objectName === prefix) return o;
        }
        return null;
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
    function byName(name, root) {
        return find(root || tc.win.contentItem, function (it) { return it.objectName === name; });
    }
    function closeAll() {
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened === true && typeof o.close === "function") o.close();
        }
        const doc = byName("task-doc");
        if (doc && doc.opened && typeof doc.close === "function") doc.close();
        wait(120);
        AppController.clearSelection();
        const v = tc.win.activeViewItem();
        if (v && v.clearCursor) v.clearCursor();
        tc.win.focusActiveView();
        wait(20);
    }
    function openView(name) {
        AppController.currentView = name;
        tryVerify(function () { const v = tc.win.activeViewItem(); return v && typeof v.moveCursor === "function"; }, 3000);
        AppController.selectedDate = tc.day;
        wait(60);
        tc.win.focusActiveView();
        wait(20);
        return tc.win.activeViewItem();
    }
    function task() { return AppController.taskById("KCUR-1"); }
    function sameDay(a, b) {
        return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }

    function test_classic_calendar_has_one_owner_for_each_ctrl_arrow_data() {
        return ["day", "week", "month"].map(view => ({ tag: view, view: view }));
    }

    function test_classic_calendar_has_one_owner_for_each_ctrl_arrow(data) {
        const scheme = AppController.keymapScheme;
        try {
            AppController.keymapScheme = "classic";
            const v = openView(data.view);
            v.clearCursor();
            keyClick(Qt.Key_Down);
            tryCompare(v, "cursorTaskId", "KCUR-1");
            verify(!tc.win._keyLive("board.moveDown"));
            verify(tc.win._keyLive("cal.taskTimeLater"));
            const initial = task().scheduledAt.getTime();
            keyClick(Qt.Key_Down, Qt.ControlModifier);
            tryVerify(() => task().scheduledAt.getTime() === initial + Theme.snapMinutes * 60000);
            keyClick(Qt.Key_Up, Qt.ControlModifier);
            tryVerify(() => task().scheduledAt.getTime() === initial);
            const nextDay = new Date(initial);
            nextDay.setDate(nextDay.getDate() + 1);
            keyClick(Qt.Key_Right, Qt.ControlModifier);
            tryVerify(() => task().scheduledAt.getTime() === nextDay.getTime());
            tryCompare(v, "cursorTaskId", "KCUR-1");
            keyClick(Qt.Key_Left, Qt.ControlModifier);
            tryVerify(() => task().scheduledAt.getTime() === initial);
            AppController.keymapScheme = "vim";
            verify(tc.win._keyLive("board.moveDown"), "Shift+J remains separate from Ctrl+Down");
        } finally {
            AppController.keymapScheme = scheme;
        }
    }

    function test_classic_cursor_can_open_the_tracker_and_archive_on_today() {
        const scheme = AppController.keymapScheme;
        try {
            AppController.keymapScheme = "classic";
            const view = openView("today");
            view.clearCursor();
            keyClick(Qt.Key_Down);
            tryCompare(view, "cursorTaskId", "KCUR-1");
            // This local task deliberately has no URL. A dispatch reaches
            // the no-link receipt without asking the OS to open a browser.
            verify(!task().externalUrl && !(task().ticket && task().ticket.url));
            const toast = byName("toast");
            // Keep the keymap-change notices from queueing the command's
            // message behind earlier cases. This key is native, not QML.
            toast.clear();
            keyClick(Qt.Key_O, Qt.ControlModifier | Qt.ShiftModifier);
            tryCompare(toast, "message", AppController.tr_("ticket.noLink"));
            keyClick(Qt.Key_E, Qt.ControlModifier);
            tryVerify(() => task().archived === true);
        } finally {
            AppController.keymapScheme = scheme;
        }
    }

    function test_classic_f2_edits_the_checklist_row_before_the_document_title() {
        const scheme = AppController.keymapScheme;
        try {
            AppController.keymapScheme = "classic";
            const id = AppController.addChecklistItems("KCUR-1", "", "Check the pipeline");
            verify(id.length > 0);
            tc.win.openTask("KCUR-1");
            const doc = byName("task-doc");
            tryVerify(() => !!byName("cl-item-0", doc));
            const row = byName("cl-item-0", doc);
            row.forceActiveFocus(Qt.TabFocusReason);
            tryCompare(row, "activeFocus", true);
            keyClick(Qt.Key_F2);
            const input = byName("cl-edit", row);
            tryCompare(input, "activeFocus", true);
            compare(input.text, "Check the pipeline");
            keyClick(Qt.Key_Escape);
            verify(doc.opened);
            compare(task().title, "kcur probe task");
        } finally {
            AppController.keymapScheme = scheme;
        }
    }

    function test_shift_arrows_and_range_bindings_require_a_supporting_view() {
        const list = openView("list");
        verify(tc.win._keyLive("board.selectDown"));
        verify(!tc.win._keyLive("board.selectColumnLeft"));
        verify(!tc.win._keyLive("board.cursorRight"));
        const grid = openView("week");
        verify(!tc.win._keyLive("selection.range"));
        verify(!tc.win._keyLive("board.selectDown"));
        verify(!tc.win._keyLive("board.collapseColumn"));
        verify(tc.win._keyLive("board.cursorRight"));
        verify(tc.win._keyLive("board.cardMenu"));
    }

    // Week: j reaches the task, then the meeting (in the Russian layout too),
    // Enter opens what it is on, Shift L moves the task a day and the cursor
    // follows it, Ctrl Shift J stretches, Del deletes — each one Ctrl+Z.
    function test_week_cursor_walks_tasks_and_meetings() {
        const v = openView("week");
        keyClick(Qt.Key_J);
        verify(v.cursorVisible, "j shows the cursor in the week");
        compare(v.cursorTaskId, "KCUR-1");
        verify(find(tc.win.contentItem, function (it) { return it.objectName === "week-cursor" && it.visible; }) !== null,
               "the cursor is drawn");
        // о — j in the Russian layout. Windows only: the router reads the
        // native key there, and QTest on Linux aborts on a non-ASCII key.
        if (Qt.platform.os === "windows") keyClick(0x43E);
        else keyClick(Qt.Key_J);
        verify(v.cursorKey.indexOf("event:") === 0, "j goes on to the meeting");
        keyClick(Qt.Key_Return);
        // The meeting opens in the panel on the right (DG-120).
        const panel = find(tc.win.contentItem, function (it) { return it.objectName === "event-panel"; });
        tryVerify(function () { return panel && panel.opened; }, 2000);
        panel.close();
        closeAll();
        v.moveCursor(0, 0);
        v.moveCursor(0, 1);
        verify(v.cursorKey.indexOf("event:") === 0);

        // The meeting a grid step longer, and back.
        const before = AppController.eventById(tc.events[0]).end;
        keyClick(Qt.Key_J, Qt.ControlModifier | Qt.ShiftModifier);
        tryVerify(function () { return AppController.eventById(tc.events[0]).end > before; }, 2000);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return Math.abs(AppController.eventById(tc.events[0]).end - before) < 1e-6; }, 2000);

        // The task a day later; the cursor stays on it.
        v.moveCursor(0, -1);
        compare(v.cursorTaskId, "KCUR-1");
        keyClick(Qt.Key_L, Qt.ShiftModifier);
        tryVerify(function () { return task().scheduledAt.getDate() !== tc.day.getDate(); }, 2000);
        verify(sameDay(task().scheduledAt, new Date(tc.day.getFullYear(), tc.day.getMonth(), tc.day.getDate() + 1)));
        tryCompare(v, "cursorTaskId", "KCUR-1");
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return sameDay(task().scheduledAt, tc.day); }, 2000);

        // Its block longer, and back.
        AppController.selectedDate = tc.day;
        wait(50);
        v.moveCursor(0, 0);
        v.moveCursor(0, -100000);
        compare(v.cursorTaskId, "KCUR-1");
        const len = AppController.taskBlockMinutes("KCUR-1");
        keyClick(Qt.Key_J, Qt.ControlModifier | Qt.ShiftModifier);
        tryVerify(function () { return AppController.taskBlockMinutes("KCUR-1") > len; }, 2000);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return AppController.taskBlockMinutes("KCUR-1") === len; }, 2000);

        // Del on the cursor, no selection needed; Ctrl+Z brings it back.
        keyClick(Qt.Key_Delete);
        tryVerify(function () { return !task() || !task().id; }, 2000);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return task() && task().id === "KCUR-1"; }, 2000);
    }

    // h / l go to the day beside it; Esc lets go of the cursor.
    function test_week_h_l_and_esc() {
        const v = openView("week");
        keyClick(Qt.Key_J);
        compare(v.cursorTaskId, "KCUR-1");
        keyClick(Qt.Key_L);
        verify(sameDay(AppController.selectedDate, new Date(tc.day.getFullYear(), tc.day.getMonth(), tc.day.getDate() + 1)));
        compare(v.cursorKey, "", "the next day has nothing on it");
        keyClick(Qt.Key_H);
        verify(sameDay(AppController.selectedDate, tc.day));
        keyClick(Qt.Key_Escape);
        verify(!v.cursorVisible, "Esc lets go of the cursor");
    }

    // Month: the cursor on the day's items, the task moved a day with Shift L.
    function test_month_cursor() {
        const v = openView("month");
        keyClick(Qt.Key_J);
        verify(v.cursorVisible);
        compare(v.cursorTaskId, "KCUR-1");
        keyClick(Qt.Key_J);
        verify(v.cursorKey.indexOf("event:") === 0, "j goes on to the meeting");
        keyClick(Qt.Key_K);
        keyClick(Qt.Key_L, Qt.ShiftModifier);
        tryVerify(function () { return !sameDay(task().scheduledAt, tc.day); }, 2000);
        tryCompare(v, "cursorTaskId", "KCUR-1");
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return sameDay(task().scheduledAt, tc.day); }, 2000);
    }

    // Today: j reaches the task, Enter opens its document, 1 sets priority.
    function test_today_cursor() {
        const v = openView("today");
        keyClick(Qt.Key_J);
        verify(v.cursorVisible);
        compare(v.cursorTaskId, "KCUR-1");
        verify(find(v, function (it) { return it.objectName === "today-cursor" && it.visible; }) !== null);
        keyClick(Qt.Key_2);
        tryVerify(function () { return task().priority === "P1"; }, 2000);
        keyClick(Qt.Key_J);
        verify(v.cursorKey.indexOf("event:") === 0);
        keyClick(Qt.Key_K);
        keyClick(Qt.Key_Return);
        tryVerify(function () { const d = byName("task-doc"); return d && d.opened; }, 2000);
    }

    // s: the small field reads a date like the quick input; Enter sets it,
    // Ctrl+Z takes it back; Shift S "no" takes a deadline off.
    function test_s_schedules_from_a_typed_date() {
        const v = openView("week");
        keyClick(Qt.Key_J);
        compare(v.cursorTaskId, "KCUR-1");
        keyClick(Qt.Key_S);
        tryVerify(function () { const p = popup("SchedulePopup"); return p && p.opened; }, 2000);
        const pop = popup("SchedulePopup");
        verify(pop.read("tomorrow 15:00").state === "ok");
        compare(pop.read("после релиза xyz").state, "unknown");
        compare(pop.read("нет").state, "clear");
        keyClick(Qt.Key_Escape);
        tryVerify(function () { return !pop.opened; }, 2000);
        verify(sameDay(task().scheduledAt, tc.day), "Esc changes nothing");

        pop.openFor(["KCUR-1"], "scheduled");
        const input = byName("schedule-input", pop.contentItem);
        input.text = "tomorrow 15:00";
        verify(pop.parsed.state === "ok");
        const want = pop.parsed.when;
        keyClick(Qt.Key_Return);
        tryVerify(function () { return !pop.opened; }, 2000);
        tryVerify(function () { return task().scheduledAt.getHours() === 15 && sameDay(task().scheduledAt, want); }, 2000);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return sameDay(task().scheduledAt, tc.day) && task().scheduledAt.getHours() === 10; }, 2000);

        // The deadline, then off again.
        pop.openFor(["KCUR-1"], "due");
        byName("schedule-input", pop.contentItem).text = "tomorrow";
        verify(pop.apply());
        tryVerify(function () { const t = task(); return t.dueAt && !isNaN(t.dueAt.getTime()); }, 2000);
        pop.openFor(["KCUR-1"], "due");
        byName("schedule-input", pop.contentItem).text = "no";
        verify(pop.apply());
        tryVerify(function () { const t = task(); return !t.dueAt || isNaN(t.dueAt.getTime()); }, 2000);
    }

    function test_the_bell_edits_one_alarm_and_returns_to_the_initiating_view() {
        const draft = AppController.reminderDraft("remind me to inspect the KCURALARM report", new Date(), "none");
        const at = new Date(tc.day);
        at.setHours(14, 37, 0, 0);
        draft.remindAt = at;
        verify(AppController.saveTask(draft));
        tc.tasks.push(draft.id);
        const oldSearch = tc.win.searchText;
        const oldGroup = tc.win.listGroupBy;
        const pop = popup("schedule-popup");
        const picker = popup("schedule-date");
        const input = byName("schedule-input", pop.contentItem);
        function click(item) {
            tryVerify(() => !!item && item.visible && item.width > 0 && item.height > 0);
            waitForRendering(item);
            mouseClick(item, item.width / 2, item.height / 2);
        }
        try {
            const b = openView("board");
            tc.win.searchText = "KCURALARM";
            tryVerify(() => !!b._cardItem(draft.id));
            const card = b._cardItem(draft.id);
            waitForRendering(card);
            const bell = byName("tc-reminder-edit", card);
            verify(bell && bell.label.includes(I18n.fmtTime(at)));
            click(bell);
            tryCompare(pop, "opened", true);
            verify(!!pop.reminder);
            compare(pop.reminder.id, draft.id);
            keyClick(Qt.Key_Tab);
            tryCompare(picker, "opened", true);
            verify(picker.requireTime);
            compare(picker.hour, 14);
            compare(picker.minute, 37);
            keyClick(Qt.Key_Escape);
            tryCompare(picker, "visible", false);
            tryCompare(input, "activeFocus", true);
            mouseClick(tc.win.contentItem, 40, 40, Qt.BackButton);
            tryCompare(pop, "visible", false);
            compare(AppController.currentView, "board");
            compare(AppController.taskById(draft.id).remindAt.getTime(), at.getTime());
            tryVerify(() => !tc.win._focusInPopup);
            tc.win.focusActiveView();
            keyClick(Qt.Key_Down);
            tryVerify(() => tc.win._cursorTaskId() === draft.id);
            keyClick(Qt.Key_S);
            tryCompare(pop, "opened", true);
            input.text = "tomorrow 20:11";
            keyClick(Qt.Key_Return);
            tryCompare(pop, "visible", false);
            tryVerify(() => AppController.taskById(draft.id).remindAt.getMinutes() === 11);
            tryVerify(() => byName("tc-reminder-time", b._cardItem(draft.id)).text.includes(
                I18n.fmtTime(AppController.taskById(draft.id).remindAt)));
            const task = AppController.taskById(draft.id);
            verify(!task.scheduledHasTime && (!task.dueAt || isNaN(task.dueAt.getTime())));
            tc.win.showTask(task);
            const doc = byName("task-doc");
            tryCompare(doc, "opened", true);
            const chip = byName("task-doc-remind", doc);
            wait(Theme.durMove + 30);
            click(chip);
            tryCompare(pop, "opened", true);
            compare(pop.reminder.id, draft.id);
            mouseClick(tc.win.contentItem, 40, 40, Qt.BackButton);
            tryCompare(pop, "visible", false);
            tryVerify(() => tc.win.activeFocusItem && tc.win.activeFocusItem.parent === chip);
            verify(doc.opened);
            keyClick(Qt.Key_Escape);
            tryCompare(doc, "opened", false);
            tc.win.listGroupBy = "flat";
            const list = openView("list");
            const rowBell = () => find(list, item => item.visible && item.objectName === "list-row-reminder-edit");
            tryVerify(() => !!rowBell());
            click(rowBell());
            tryCompare(pop, "opened", true);
            compare(pop.reminder.id, draft.id);
            keyClick(Qt.Key_Escape);
            tryCompare(pop, "visible", false);
            compare(AppController.currentView, "list");
        } finally {
            tc.win.searchText = oldSearch;
            tc.win.listGroupBy = oldGroup;
        }
    }

    // Column order from the keyboard: Ctrl Shift L / H on a column header.
    function test_column_order_from_the_keyboard() {
        const v = openView("board");
        const ids = function () { return AppController.statuses.map(function (s) { return s.id; }).join(","); };
        const before = ids();
        const add = byName("column-add", v);
        verify(add !== null);
        add.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_L, Qt.ControlModifier | Qt.ShiftModifier);
        tryVerify(function () { return ids() !== before; }, 2000);
        verify(!popup("EventLogDialog") || !popup("EventLogDialog").opened, "the key moved the column, not the log");
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () { return ids() === before; }, 2000);
    }

    // F6 goes round the regions and comes back; the region is framed.
    function test_f6_walks_the_regions() {
        openView("board");
        compare(tc.win._regionOf(tc.win.activeFocusItem), "content");
        const seen = [];
        for (let i = 0; i < 6; i++) {
            keyClick(Qt.Key_F6);
            const r = tc.win._regionOf(tc.win.activeFocusItem);
            seen.push(r);
            verify(byName("region-frame").visible, "the region is framed");
            if (r === "content") break;
        }
        verify(seen.indexOf("sidebar") >= 0, "F6 reaches the sidebar: " + seen);
        verify(seen.indexOf("header") >= 0, "F6 reaches the header: " + seen);
        compare(seen[seen.length - 1], "content", "F6 comes back to the content");
        keyClick(Qt.Key_F6, Qt.ShiftModifier);
        verify(tc.win._regionOf(tc.win.activeFocusItem) !== "content", "Shift F6 goes the other way");
        tc.win.focusActiveView();
        verify(!byName("region-frame").visible, "the frame goes with the focus");
    }

    // In the sidebar ↓ walks the rows; Enter on a section puts the keyboard
    // in the content, not in the header.
    function test_sidebar_arrows_and_section_focus() {
        openView("board");
        keyClick(Qt.Key_F6, Qt.ShiftModifier);
        compare(tc.win._regionOf(tc.win.activeFocusItem), "sidebar");
        const tasksRow = byName("sidebar-section-tasks");
        verify(find(tasksRow, function (it) { return it.activeFocus; }) !== null, "F6 lands on the open section");
        keyClick(Qt.Key_Up);
        const todayRow = byName("sidebar-section-today");
        verify(find(todayRow, function (it) { return it.activeFocus; }) !== null, "↑ walks the sidebar");
        keyClick(Qt.Key_Return);
        tryCompare(AppController, "currentSection", "today");
        tryVerify(function () { return tc.win._regionOf(tc.win.activeFocusItem) === "content"; }, 2000);
    }

    // From the start, the first card is at most two keys away.
    function test_first_card_is_near() {
        openView("board");
        const b = tc.win.activeViewItem();
        b.clearCursor();
        keyClick(Qt.Key_J);
        verify(b.cursorVisible && b.cursorTaskId.length > 0, "j puts the cursor on a card");
    }

    // IDIOT-CAL-3: z d zooms the week to the day, as z w and z m switch.
    function test_z_d_zooms_to_the_day() {
        openView("week");
        keyClick(Qt.Key_Z);
        keyClick(Qt.Key_D);
        tryCompare(AppController, "currentView", "day");
    }

    // IDIOT-TASKS-3: 1 on a selection is one bulk edit, one Ctrl+Z.
    function test_priority_on_a_selection_is_one_undo() {
        for (const id of ["KCUR-2", "KCUR-3"]) {
            const t = AppController.newTaskDraft("todo");
            t._isNew = true;
            t.id = id;
            t.title = "kcur bulk " + id;
            t.priority = "P3";
            AppController.saveTask(t);
            tc.tasks.push(id);
        }
        openView("board");
        AppController.clearSelection();
        AppController.toggleTaskSelection("KCUR-2");
        AppController.toggleTaskSelection("KCUR-3");
        keyClick(Qt.Key_1);
        tryVerify(function () {
            return AppController.taskById("KCUR-2").priority === "P0" && AppController.taskById("KCUR-3").priority === "P0";
        }, 2000);
        AppController.clearSelection();
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(function () {
            return AppController.taskById("KCUR-2").priority === "P3" && AppController.taskById("KCUR-3").priority === "P3";
        }, 2000);
    }

    // IDIOT-CAL-14: Shift L on a series occurrence moves the cursor only once
    // the scope is answered; Esc leaves it where it was.
    function test_moving_a_series_occurrence_waits_for_the_scope() {
        const ev = AppController.newEventDraft(15, tc.day);
        ev.title = "kcur series";
        ev.date = tc.day;
        ev.start = 15;
        ev.end = 16;
        ev.rrule = "FREQ=DAILY;COUNT=4";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        const v = openView("week");
        keyClick(Qt.Key_J);
        const items = v._dayItems(v.cursorDay);
        const at = items.findIndex(it => it.ev && it.ev.occ && it.ev.occ.title === "kcur series");
        verify(at >= 0);
        v.cursorKey = items[at].key;
        v._cursorIdx = at;
        const key = v.cursorKey;
        keyClick(Qt.Key_L, Qt.ShiftModifier);
        tryVerify(function () { return v.scopePrompt.opened; }, 2000);
        verify(sameDay(AppController.selectedDate, tc.day), "the day waits for the answer");
        keyClick(Qt.Key_Escape);
        tryVerify(function () { return !v.scopePrompt.opened; }, 2000);
        verify(sameDay(AppController.selectedDate, tc.day));
        compare(v.cursorKey, key, "the cursor stays on the occurrence");
    }

    // The following day already has its regular 14:00 call. Moving today's
    // exception at 15:00 must not send Return to the regular one by title.
    function test_move_keeps_the_exact_exception_beside_tomorrows_call() {
        const ev = AppController.newEventDraft(14, tc.day);
        ev.title = "kcur handoff";
        ev.rrule = "FREQ=DAILY;COUNT=4";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        const first = AppController.resolveEventOccurrence(ev.id, tc.day);
        const moved = AppController.moveOccurrence(first, 1, "this");
        verify(!!moved && moved !== ev.id);
        const v = openView("week");
        v.revealEvent(moved);
        tryVerify(() => v._cursorItem() && v._cursorItem().id === moved);
        tc.win._moveViewTask(1, 0);
        tryVerify(() => v.scopePrompt.opened);
        v.scopePrompt.answer("this");
        const tomorrow = new Date(tc.day.getFullYear(), tc.day.getMonth(), tc.day.getDate() + 1);
        tryVerify(() => v._cursorItem() && v._cursorItem().id === moved
            && sameDay(v._cursorItem().ev.date, tomorrow));
        tryCompare(v.scopePrompt, "visible", false);
        v.openCursor();
        const panel = byName("event-panel");
        tryVerify(() => panel && panel.opened);
        try {
            compare(panel.eventId, moved);
            verify(sameDay(panel.originalDate, tc.day));
            compare(panel.startHour, 15);
            compare(AppController.resolveEventOccurrence(ev.id, tomorrow).start, 14);
        } finally {
            panel.close();
        }
    }

    function test_cursor_follows_the_new_id_after_a_split() {
        const prior = new Date(tc.day.getFullYear(), tc.day.getMonth(), tc.day.getDate() - 1);
        const ev = AppController.newEventDraft(15, prior);
        ev.title = "kcur split";
        ev.rrule = "FREQ=DAILY;COUNT=4";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        const v = openView("week");
        v.revealEvent(ev.id);
        tryVerify(() => v._cursorItem() && v._cursorItem().id === ev.id);
        tc.win._moveViewTask(1, 0);
        tryVerify(() => v.scopePrompt.opened);
        v.scopePrompt.answer("following");
        const tomorrow = new Date(tc.day.getFullYear(), tc.day.getMonth(), tc.day.getDate() + 1);
        const tail = AppController.eventOccurrences(tomorrow, tomorrow).filter(o => o.title === ev.title);
        compare(tail.length, 1);
        verify(tail[0].id !== ev.id);
        tc.events.push(tail[0].id);
        tryVerify(() => v._cursorItem() && v._cursorItem().id === tail[0].id);
        verify(sameDay(v._cursorItem().ev.date, tomorrow));
    }

    function test_meeting_note_returns_to_its_moved_exception_without_changing_the_note() {
        const ev = AppController.newEventDraft(14, tc.day);
        ev.title = "kcur meeting link";
        ev.rrule = "FREQ=DAILY;COUNT=4";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        const previous = AppController.activeNoteId;
        const notes = [];
        try {
            const tomorrow = new Date(tc.day.getFullYear(), tc.day.getMonth(), tc.day.getDate() + 1);
            const regular = AppController.openOrCreateMeetingNote(ev.id, tomorrow);
            notes.push(regular);
            const minutes = AppController.openOrCreateMeetingNote(ev.id, tc.day);
            notes.push(minutes);
            verify(!!regular && !!minutes && regular !== minutes);
            tryVerify(() => !!byName("notes-action-meeting") && byName("notes-action-meeting").visible);
            const action = byName("notes-action-meeting");
            const text = byName("notesEditor");
            const body = "# Updated notes\n\nNo meeting URL needed";
            text.text = body;
            const moved = AppController.moveOccurrence(AppController.resolveEventOccurrence(ev.id, tc.day), 25, "this");
            verify(!!moved && moved !== ev.id);
            tryVerify(() => action.label.includes(AppController.eventHourLabel(15)));
            action.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            const panel = byName("event-panel");
            tryVerify(() => panel && panel.opened);
            compare(panel.eventId, moved);
            verify(sameDay(panel.originalDate, tc.day));
            compare(panel.startHour, 15);
            panel.close();
            compare(AppController.currentView, "notes");
            compare(AppController.activeNoteId, minutes);
            compare(AppController.notesState, body);
            AppController.deleteOccurrence(ev.id, tc.day, "this");
            tryCompare(action, "visible", false);
            AppController.activeNoteId = regular;
            tryVerify(() => action.visible && action.label.includes(AppController.eventHourLabel(14)));
            const plain = AppController.newNote("kcur meeting link");
            notes.push(plain);
            AppController.notesState = body;
            tryCompare(action, "visible", false);
        } finally {
            const panel = byName("event-panel");
            if (panel && panel.opened) panel.close();
            if (previous) AppController.activeNoteId = previous;
            for (const id of notes) if (id) AppController.deleteNote(id);
        }
    }

    function test_event_menu_moves_focus_to_the_requested_field_data() {
        return [
            {tag: "time", view: "today", item: "move", field: "event-when"},
            {tag: "link", view: "month", item: "link", field: "event-task-input"}
        ];
    }

    function test_event_menu_moves_focus_to_the_requested_field(data) {
        const scheme = AppController.keymapScheme;
        try {
            AppController.keymapScheme = "classic";
            const v = openView(data.view);
            v.clearCursor();
            for (let i = 0; i < 8 && tc.win._cursorEventId() !== tc.events[0]; ++i) v.moveCursor(0, 1);
            compare(tc.win._cursorEventId(), tc.events[0]);
            keyClick(Qt.Key_F10, Qt.ShiftModifier);
            const menu = v.meetingMenu.popup;
            verify(!!menu);
            tryCompare(menu, "opened", true);
            const action = findChild(menu, menu.objectName + "-" + data.item);
            verify(!!action && action.visible);
            action.click();
            const panel = byName("event-panel");
            tryCompare(panel, "opened", true);
            compare(panel.eventId, tc.events[0]);
            tryCompare(byName(data.field, panel), "activeFocus", true);
        } finally {
            const panel = byName("event-panel");
            if (panel && panel.opened) panel.close();
            AppController.keymapScheme = scheme;
        }
    }

    // Del and the context key offer the same occurrence actions in every
    // calendar, even when the row is clipped in a month cell.
    function test_repeating_meeting_menu_keeps_the_occurrence_in_every_view() {
        const ev = AppController.newEventDraft(15, tc.day);
        ev.title = "kcur del series";
        ev.date = tc.day;
        ev.start = 15;
        ev.end = 16;
        ev.rrule = "FREQ=DAILY;COUNT=4";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        const onSeries = function () {
            const id = tc.win._cursorEventId();
            const e = id ? AppController.eventById(id) : null;
            return !!e && e.title === "kcur del series";
        };
        for (const view of ["today", "day", "week", "month"]) {
            const v = openView(view);
            v.clearCursor();
            for (let i = 0; i < 8 && !onSeries(); i++) keyClick(Qt.Key_J);
            verify(onSeries(), view + ": the cursor reached the series");
            for (const key of [Qt.Key_Delete, Qt.Key_Menu, Qt.Key_M]) {
                keyClick(key);
                const menu = v.meetingMenu.popup;
                verify(!!menu);
                tryCompare(menu, "opened", true);
                compare(menu.occurrence.id, ev.id);
                verify(sameDay(menu.occurrence.occurrenceDate, tc.day));
                verify(menu.series);
                keyClick(Qt.Key_Escape);
                tryCompare(menu, "visible", false);
                verify(onSeries(), view + ": dismissing the top menu keeps the cursor");
            }
            verify(AppController.eventById(ev.id).id === ev.id, view + ": the series is still there");
            closeAll();
        }
    }
}
