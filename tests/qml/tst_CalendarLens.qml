// The Calendar lens (APP-264, APP-247): Day / Week / Month as one zoom, each
// thing once, the "Without a date" tray onto the grid and onto a month day,
// and the day's load in the header matching dayLoads().
//
// Runs against the live AppController, whose test profile persists between
// runs: every task here has its own id, is deleted before it is made and
// again at the end, and the dates are far from today.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CalendarLens"
    when: windowShown
    visible: true
    width: 1400
    height: 900

    Item { id: host; anchors.fill: parent }

    // A Wednesday far from today.
    readonly property var wed: new Date(2031, 2, 12)

    function sameDay(a, b) {
        return !!a && !!b && a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }
    function seed(id, fields) {
        AppController.deleteTask(id);
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = id;
        d.title = id + " probe";
        for (const k in fields) d[k] = fields[k];
        verify(AppController.saveTask(d), "seeding " + id);
        tc._made.push(id);
    }
    function task(id) { return AppController.taskById(id); }

    property var _savedDate: null
    property string _savedSettings: ""
    property var _made: []
    function init() {
        tc._savedDate = AppController.selectedDate;
        tc._savedSettings = AppController.appSettingsJson;
        tc._made = [];
        AppController.selectedDate = tc.wed;
    }
    function cleanup() {
        if (AppController.appSettingsJson !== tc._savedSettings)
            AppController.appSettingsJson = tc._savedSettings;
        for (let i = 0; i < tc._made.length; i++) AppController.deleteTask(tc._made[i]);
        AppController.clearPendingUndo();
        AppController.selectedDate = tc._savedDate;
    }
    function makeLens(zoom) {
        const o = createTemporaryQmlObject('import TodoCpp; CalendarView { anchors.fill: parent; zoom: "' + zoom + '" }', host);
        verify(o !== null);
        tryVerify(() => o.calendarView !== null, 2000);
        return o;
    }

    // The grid scrolls to the working day on the first laid-out frame.
    // Put the requested hour in view regardless of the runner's local time.
    function clickHour(grid, hour, button) {
        const scroll = findChild(grid, "week-hour-scroll");
        const area = findChild(grid, "week-create-0");
        verify(scroll && area);
        const flick = scroll.contentItem;
        tryVerify(() => area.width > 0 && flick.height > 0 && flick.contentHeight > 0
                  && (grid._workdayScrolledOnce || flick.contentHeight <= flick.height));
        const y = (hour - grid.hoursStart) * grid.hourH + 2;
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, y - flick.height / 2));
        tryVerify(() => {
            const p = area.mapToItem(scroll, area.width / 2, y);
            return p.x > 0 && p.x < scroll.width && p.y > 0 && p.y < scroll.height;
        }, 2000, "the requested slot is visible");
        mouseClick(area, area.width / 2, y, button);
    }

    function test_prewarmed_week_sleeps_until_shown() {
        const lens = createTemporaryQmlObject('import TodoCpp; CalendarView { anchors.fill: parent; zoom: "week"; activeView: false }', host);
        tryVerify(() => lens.calendarView !== null);
        const grid = lens.calendarView;
        const timer = findChild(grid, "week-workday-scroll");
        verify(timer !== null);
        compare(timer.running, false);
        compare(grid._workdayScrolledOnce, false);
        lens.activeView = true;
        tryCompare(grid, "_workdayScrolledOnce", true);
        compare(timer.running, false);
        lens.activeView = false;
        lens.activeView = true;
        compare(timer.running, false);
    }

    function test_only_the_grid_in_use_follows_dates_and_filters() {
        const lens = makeLens("day");
        const grid = lens.calendarView;
        const dayRows = grid.days;
        lens.zoom = "month";
        const month = lens.calendarView;
        verify(month && month !== grid);
        const later = new Date(2031, 5, 18);
        AppController.selectedDate = later;
        lens.searchText = "api";
        lens.showArchived = true;
        verify(sameDay(month.anchorDate, later));
        compare(month.searchText, "api");
        compare(grid.zoom, "day");
        compare(grid.searchText, "");
        verify(grid.days === dayRows, "the hidden day never expanded to a week");

        const monthRows = month.cells;
        const next = new Date(2031, 5, 19);
        AppController.selectedDate = next;
        verify(sameDay(month.anchorDate, next));
        verify(month.cells === monthRows, "moving within a month reuses its cells");
        AppController.selectedDate = later;
        lens.zoom = "week";
        compare(lens.calendarView, grid);
        verify(grid.days.some(d => sameDay(d.date, later)));
        compare(grid.searchText, "api");
        verify(grid.showArchived);
        const spans = grid.spans;
        const eventDays = grid.eventDays;
        const weekRows = grid.days;
        AppController.selectedDate = next;
        verify(sameDay(grid.anchorDate, next));
        verify(grid.spans === spans, "moving within a week skips occurrence expansion");
        verify(grid.eventDays === eventDays, "moving within a week keeps its event columns");
        verify(grid.days === weekRows, "moving within a week reuses its events");
        AppController.selectedDate = tc.wed;
        verify(grid.spans !== spans, "moving to a different week expands the new range");
        lens.searchText = "";
        verify(grid.days.some(d => sameDay(d.date, tc.wed)));
        verify(month.cells === monthRows);
        compare(month.searchText, "api");

        lens.activeView = false;
        const previous = grid.days;
        AppController.selectedDate = AppController.today;
        lens.zoom = "month";
        lens.showArchived = false;
        verify(grid.days === previous);
        verify(month.cells === monthRows);
        lens.activeView = true;
        compare(lens.calendarView, month);
        verify(sameDay(month.anchorDate, AppController.today));
        verify(month.cells.some(c => sameDay(c.date, AppController.today)));
        compare(month.searchText, "");
        verify(!month.showArchived);
    }

    function test_the_zoom_is_one_grid_at_one_or_seven_days() {
        const lens = makeLens("day");
        compare(lens.calendarView.days.length, 1, "the day zoom is the selected day alone");
        verify(sameDay(lens.calendarView.days[0].date, tc.wed));
        lens.zoom = "week";
        tryVerify(() => lens.calendarView.days.length >= 5, 2000, "the week zoom is the week");
        lens.zoom = "month";
        tryVerify(() => lens.calendarView && lens.calendarView.cells !== undefined, 2000, "the month zoom is the month grid");
    }

    function test_a_task_with_a_time_is_not_also_a_flag() {
        seed("CAL-DUP", { dueAt: new Date(2031, 2, 12), dueHasTime: false,
                          scheduledAt: new Date(2031, 2, 12, 14, 0), scheduledHasTime: true });
        const lens = makeLens("day");
        const d = lens.calendarView.days[0];
        verify(d.blocks.some(b => b.id === "CAL-DUP"), "its block is on the grid");
        verify(!d.tasks.some(t => t.id === "CAL-DUP"), "and not also in the deadline row");
    }

    function test_the_day_header_load_matches_dayLoads() {
        seed("CAL-LOAD", { scheduledAt: new Date(2031, 2, 12, 10, 0), scheduledHasTime: true, estimateMinutes: 90 });
        const lens = makeLens("day");
        const l = AppController.dayLoads(tc.wed, 1)[0];
        verify(l.tasks >= 90, "the planned block counts");
        const label = findChild(lens, "week-load-0");
        verify(label !== null);
        // The sheets draw no load on the columns (DG-041): it is the day
        // name's tooltip.
        compare(label.loadText, lens.calendarView.loadLong(l));
        verify(label.loadText.indexOf(I18n.fmtMinutes(l.free)) >= 0, "the free time is said");
        // A new block on the day refreshes the header.
        seed("CAL-LOAD2", { scheduledAt: new Date(2031, 2, 12, 14, 0), scheduledHasTime: true, estimateMinutes: 60 });
        const l2 = AppController.dayLoads(tc.wed, 1)[0];
        verify(l2.tasks > l.tasks);
        // The header row is rebuilt with the day: look the label up again.
        tryVerify(() => {
            const now = findChild(lens, "week-load-0");
            return !!now && now.loadText === lens.calendarView.loadLong(l2);
        }, 2000, "the load refreshes");
    }

    function test_undated_toggle_restores_and_cancels_the_armed_task_on_close() {
        const saved = AppController.appSettingsJson;
        seed("CAL-TOGGLE", { scheduledAt: null, dueAt: null });
        const lens = makeLens("week");
        const tray = findChild(lens, "undated-tray");
        const toggle = findChild(lens, "calendar-tray-toggle");
        try {
            lens.setTrayOpen(false);
            tryVerify(() => toggle.visible && toggle.width > 0 && !tray.visible);
            tryCompare(lens.calendarView, "width", lens.width);
            mouseClick(toggle);
            tryVerify(() => tray.visible);
            tryVerify(() => lens.calendarView.width + tray.width === lens.width);
            tray.armedId = "CAL-TOGGLE";
            mouseClick(toggle);
            tryVerify(() => !tray.visible);
            tryCompare(lens.calendarView, "width", lens.width);
            compare(tray.armedId, "");
            verify(!JSON.parse(AppController.appSettingsJson).calendar.showUndated);
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    function test_a_tray_task_is_planned_at_the_clicked_hour() {
        seed("CAL-TRAY", { scheduledAt: null, dueAt: null });
        const lens = makeLens("day");
        const tray = findChild(lens, "undated-tray");
        lens.setTrayOpen(true);
        tryVerify(() => tray.visible && tray.items.some(t => t.id === "CAL-TRAY"), 2000, "the undated task is in the tray");
        const list = findChild(tray, "undated-tray-list");
        tryVerify(() => list.width > 0 && list.height > 0);
        const idx = tray.shown.findIndex(t => t.id === "CAL-TRAY");
        verify(idx >= 0);
        list.positionViewAtIndex(idx, ListView.Contain);
        tryVerify(() => {
            const row = list.itemAtIndex(idx);
            return !!row && row.width > 0 && row.y >= list.contentY
                && row.y + row.height <= list.contentY + list.height;
        });
        mouseClick(list.itemAtIndex(idx));
        const grid = lens.calendarView;
        compare(grid.armedTaskId, "CAL-TRAY");
        clickHour(grid, 15, Qt.LeftButton);
        const t = task("CAL-TRAY");
        verify(t.scheduledHasTime, "it has a time now");
        compare(t.scheduledAt.getHours(), 15);
        verify(sameDay(t.scheduledAt, tc.wed));
        compare(tray.armedId, "", "the pick is used up");
        tryVerify(() => !tray.items.some(x => x.id === "CAL-TRAY"), 2000, "and it leaves the tray");
    }

    function test_compact_week_keeps_seven_dates_and_distinct_actions_at_maximum_scale() {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.appearance = Object.assign({}, settings.appearance || {}, { uiScale: 1.5 });
        AppController.appSettingsJson = JSON.stringify(settings);
        seed("CAL-EDGE-TASK", { dueAt: null, scheduledAt: null });
        const lens = createTemporaryQmlObject('import TodoCpp; CalendarView { width: 340; height: 410; zoom: "week" }', host);
        lens.setTrayOpen(false);
        const names = ["calendar-find-meeting", "calendar-layers", "calendar-tray-toggle", "calendar-new-event"];
        const language = AppController.language;
        try {
            for (const lang of ["en", "ru"]) {
                AppController.language = lang;
                tryVerify(() => {
                    const actions = names.map(name => findChild(lens, name));
                    const boxes = [];
                    for (const action of actions) {
                        if (!action || !action.visible || action.width < 18 || action.height < 18) return false;
                        const p = action.mapToItem(lens, 0, 0);
                        const right = p.x + action.width, bottom = p.y + action.height;
                        if (p.x < 0 || p.y < 0 || right > lens.width + 0.5 || bottom > lens.height) return false;
                        if (boxes.some(b => p.x < b.right && right > b.x && p.y < b.bottom && bottom > b.y)) return false;
                        boxes.push({x:p.x, y:p.y, right, bottom});
                    }
                    for (let i = 0; i < 7; ++i) {
                        const head = findChild(lens, "week-head-" + i);
                        const label = head && findChild(head, "week-head-dow");
                        const area = findChild(lens, "week-load-" + i);
                        if (!area || !label || !label.visible || label.lineCount !== 2) return false;
                        const p = label.mapToItem(area, 0, 0);
                        if (p.x < -0.5 || p.y < -0.5 || p.x + label.width > area.width + 0.5
                                || p.y + label.height > area.height + 0.5 || label.truncated
                                || area.mapToItem(lens, area.width, 0).x > lens.width + 0.5) return false;
                    }
                    return true;
                }, 2000, lang + " seven weekday and date headings must fit below the controls");
            }
        } finally {
            AppController.language = language;
        }
    }

    function test_short_month_keeps_the_hidden_items_action_beside_the_date() {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.appearance = Object.assign({}, settings.appearance || {}, { uiScale: 1.5 });
        AppController.appSettingsJson = JSON.stringify(settings);
        for (let i = 0; i < 4; ++i)
            seed("CAL-SHORT-" + i, { scheduledAt: tc.wed, scheduledHasTime: false });
        const month = createTemporaryQmlObject('import TodoCpp; MonthView { width: 340; height: 300; chrome: false }', host);
        const i = month.cells.findIndex(c => sameDay(c.date, tc.wed));
        verify(i >= 0);
        const cell = findChild(month, "month-cell-" + i);
        const number = findChild(cell, "month-day-number");
        const more = findChild(cell, "month-more");
        tryVerify(() => {
            if (!(cell.width > 20 && more.visible && more.width > 0 && more._extra >= 4)) return false;
            const a = number.mapToItem(cell, 0, 0);
            const b = more.mapToItem(cell, 0, 0);
            return a.x >= 0 && a.y >= 0 && b.x >= a.x + number.width && b.x + more.width <= cell.width + .5
                && b.y >= 0 && b.y + more.height <= cell.height && !more.truncated;
        }, 2000, "a short month still names the date and offers its remaining entries");
        let selected = null;
        month.dayRequested.connect(day => selected = day);
        mouseClick(more);
        tryVerify(() => sameDay(selected, tc.wed));
    }

    function test_short_week_keeps_room_for_hours_and_the_planning_list() {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.appearance = Object.assign({}, settings.appearance || {}, { uiScale: 1.5 });
        AppController.appSettingsJson = JSON.stringify(settings);
        for (let i = 0; i < 16; ++i)
            seed("CAL-FIT-" + i, { dueAt: tc.wed, scheduledAt: null, estimateMinutes: 45 });
        seed("CAL-FIT-LOOSE", { dueAt: null, scheduledAt: null });
        const lens = createTemporaryQmlObject('import TodoCpp; CalendarView { width: 1026; height: 454; zoom: "week" }', host);
        lens.searchText = "is:open CAL-FIT";
        lens.setTrayOpen(true);
        const tray = findChild(lens, "undated-tray");
        const group = findChild(tray, "tray-group");
        const list = findChild(tray, "undated-tray-list");
        const hours = findChild(lens, "week-hour-scroll");
        tryVerify(() => tray.visible && tray.across && group.visible && list.width > 0);
        group.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Down);
        tryVerify(() => tray.focusMode && tray.findable && !!list.itemAtIndex(0));
        tryVerify(() => hours.height >= 2 * lens.calendarView.hourH, 1500, "time slots are still visible");
        const filter = findChild(tray, "undated-tray-find");
        tryVerify(() => filter.visible && filter.mapToItem(list, filter.width, 0).x <= 0);
        verify(list.height >= list.itemAtIndex(0).height * 2);
    }

    function test_one_tray_for_undated_work_and_focus_before_a_deadline() {
        const deadline = new Date(2031, 2, 12, 17, 0);
        const focusId = "CAL-PAIR-DUE";
        seed(focusId, { scheduledAt: null, dueAt: deadline, dueHasTime: true, estimateMinutes: 45 });
        seed("CAL-PAIR-LOOSE", { scheduledAt: null, dueAt: null });
        const lens = makeLens("day");
        lens.searchText = "is:open CAL-PAIR";
        lens.setTrayOpen(true);
        const tray = findChild(lens, "undated-tray");
        const group = findChild(tray, "tray-group");
        const slots = () => AppController.eventOccurrences(tc.wed, tc.wed).filter(e => e.taskId === focusId);
        try {
            tryVerify(() => tray.visible && group.visible && tray.totalCount === 2);
            compare(tray.items[0].id, "CAL-PAIR-LOOSE");
            tray.armedId = "CAL-PAIR-LOOSE";
            group.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Down);
            tryVerify(() => tray.focusMode && tray.items[0].id === focusId);
            compare(tray.armedId, "");
            tryVerify(() => !!tray.rowItem(focusId));
            mouseClick(tray.rowItem(focusId));
            compare(lens.calendarView.armedTaskId, focusId);
            clickHour(lens.calendarView, 15, Qt.LeftButton);
            const t = tc.task(focusId);
            verify(t.scheduledHasTime && t.dueHasTime);
            compare(t.scheduledAt.getHours(), 15);
            compare(Number(t.dueAt), Number(deadline));
            compare(t.estimateMinutes, 45);
            compare(slots().length, 1);
            verify(slots()[0].taskSlot);
            tryVerify(() => tray.totalCount === 1 && !group.visible && !tray.focusMode);
            AppController.undo();
            tryVerify(() => slots().length === 0 && tray.totalCount === 2);
            compare(Number(tc.task(focusId).dueAt), Number(deadline));
            lens.zoom = "month";
            tryVerify(() => tray.totalCount === 1 && !group.visible && !tray.focusMode);
        } finally {
            for (const e of slots()) AppController.deleteEvent(e.id);
        }
    }

    function test_tray_search_and_keyboard_keep_the_task_and_filter_separate() {
        const tray = createTemporaryQmlObject('import TodoCpp; UndatedTray { width: 240; height: 360; includeUndated: false }', host);
        const rows = [];
        for (let i = 0; i < 25; ++i)
            rows.push({ id: "CAL-ROW-" + i, title: "Расчёт суммы заказа " + i, category: "todo" });
        tray.deadlineItems = rows;
        const filter = findChild(tray, "undated-tray-find");
        const list = findChild(tray, "undated-tray-list");
        tryVerify(() => filter.visible && filter.width > 0 && list.height > 100 && list.count === rows.length);
        tray.focusSearch();
        filter.text = "заказа РАСЧЕТ CAL-ROW-12";
        tryCompare(list, "count", 1);
        keyClick(Qt.Key_Down);
        tryVerify(() => list.activeFocus && list.currentIndex === 0);
        keyClick(Qt.Key_Return);
        tryCompare(tray, "armedId", "CAL-ROW-12");
        keyClick(Qt.Key_Escape);
        compare(tray.armedId, "");
        compare(list.count, 1);
        keyClick(Qt.Key_Up);
        tryVerify(() => filter.activeFocus && filter.selectedText === filter.text);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Escape);
        tryVerify(() => filter.activeFocus && !filter.text.length && list.count === rows.length);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_End);
        tryCompare(list, "currentIndex", rows.length - 1);
        keyClick(Qt.Key_PageUp);
        tryVerify(() => list.currentIndex > 0 && list.currentIndex < rows.length - 1);
        keyClick(Qt.Key_Home);
        tryCompare(list, "currentIndex", 0);
    }

    function test_slot_picker_goes_past_twelve_without_including_tasks_that_already_have_a_deadline() {
        for (let i = 0; i < 16; ++i) tc.seed("CAL-OPEN-" + i, { scheduledAt: null, dueAt: null });
        tc.seed("CAL-DATED", { scheduledAt: null, dueAt: tc.wed });
        const lens = tc.makeLens("day");
        lens.setTrayOpen(true);
        const tray = findChild(lens, "undated-tray");
        tryVerify(() => tray.findable && tray.visible);
        const filter = findChild(tray, "undated-tray-find");
        tray.armedId = "CAL-OPEN-12";
        filter.text = "CAL-OPEN-15";
        tryCompare(tray, "armedId", "");
        compare(tray.shown.length, 1);
        filter.text = "no results for this phrase";
        tryCompare(findChild(tray, "undated-clear-search"), "visible", true);
        filter.forceActiveFocus();
        keyClick(Qt.Key_Escape);
        compare(filter.text, "");
        const grid = lens.calendarView;
        verify(!findChild(grid, "week-slot-menu"));
        grid.openSlotMenu(tc.wed, 14);
        const menu = findChild(grid, "week-slot-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        verify(!findChild(grid, "week-slot-menu-undated-list"));
        const choose = findChild(menu, "week-slot-menu-undated");
        verify(choose && choose.enabled);
        choose.click();
        tryVerify(() => !!findChild(grid, "week-slot-menu-undated-list"));
        const picker = findChild(grid, "week-slot-menu-undated-list");
        tryCompare(picker, "opened", true);
        verify(grid.cardMenuOpen);
        const search = findChild(picker, "work-item-filter");
        tryVerify(() => search.activeFocus);
        search.text = "CAL-OPEN-no-such-task";
        picker.filterNow();
        compare(picker.result.rows.length, 0);
        picker.close();
        tryVerify(() => !grid.cardMenuOpen && !picker.visible);
        grid.openSlotMenu(tc.wed, 14);
        tryCompare(menu, "opened", true);
        verify(choose.enabled, "a previous empty search must not disable the next opening");
        choose.click();
        tryCompare(picker, "opened", true);
        compare(search.text, "");
        verify(!picker.result.rows.some(t => t.id === "CAL-DATED"));
        const target = picker.result.rows.findIndex(t => t.id === "CAL-OPEN-15");
        verify(target >= 0);
        picker.selectAt(target);
        tryVerify(() => tc.task("CAL-OPEN-15").scheduledHasTime);
        compare(tc.task("CAL-OPEN-15").scheduledAt.getHours(), 14);
        verify(tc.sameDay(tc.task("CAL-DATED").dueAt, tc.wed));
    }

    function test_pointer_drag_can_cancel_and_then_plan_a_real_task() {
        const id = "CAL-DRAG-ROW";
        seed(id, { scheduledAt: null, dueAt: null, estimateMinutes: 45 });
        const lens = makeLens("day");
        lens.searchText = id;
        lens.setTrayOpen(true);
        const tray = findChild(lens, "undated-tray");
        const grid = lens.calendarView;
        const scroll = findChild(grid, "week-hour-scroll");
        const target = findChild(grid, "week-drop-0");
        const flick = scroll.contentItem;
        tryVerify(() => !!tray.rowItem(id) && target.width > 0 && (grid._workdayScrolledOnce || flick.contentHeight <= flick.height));
        const y = (15 - grid.hoursStart) * grid.hourH;
        flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, y - flick.height / 2));
        tryVerify(() => {
            const point = target.mapToItem(scroll, target.width / 2, y);
            return point.x > 0 && point.x < scroll.width && point.y > 0 && point.y < scroll.height;
        });
        for (const cancel of [true, false]) {
            const row = tray.rowItem(id);
            const from = row.mapToItem(lens, row.width / 2, row.height / 2);
            const to = target.mapToItem(lens, target.width / 2, y);
            mousePress(row, row.width / 2, row.height / 2);
            for (let i = 1; i <= 12; ++i)
                mouseMove(lens, from.x + (to.x - from.x) * i / 12, from.y + (to.y - from.y) * i / 12);
            tryVerify(() => Math.abs(target.hoverY - y) <= 1, 1500, "the preview follows the pointer");
            if (cancel) keyClick(Qt.Key_Escape);
            mouseRelease(lens, to.x, to.y);
            const updated = task(id);
            if (cancel) verify(!updated.scheduledHasTime);
            else {
                verify(updated.scheduledHasTime);
                compare(updated.scheduledAt.getHours(), 15);
                compare(updated.scheduledAt.getMinutes(), 0);
            }
        }
    }

    function test_a_tray_task_lands_on_a_month_day() {
        seed("CAL-MON", { scheduledAt: null, dueAt: null });
        const lens = makeLens("month");
        const tray = findChild(lens, "undated-tray");
        tryVerify(() => tray.items.some(t => t.id === "CAL-MON"), 2000);
        tray.armedId = "CAL-MON";
        const mv = lens.calendarView;
        let idx = -1;
        for (let i = 0; i < mv.cells.length; i++) if (sameDay(mv.cells[i].date, new Date(2031, 2, 20))) idx = i;
        verify(idx >= 0);
        const cell = findChild(mv, "month-cell-" + idx);
        // Wait for the first polished grid before calculating pointer coordinates.
        tryVerify(() => mv.height > 0 && cell.width >= Theme.px(44) && cell.height >= Theme.px(44),
                  2000, "the month cell has its final hit area, not the initial 1 × 1 placeholder");
        mouseClick(cell, cell.width / 2, cell.height - 4);
        const t = task("CAL-MON");
        verify(sameDay(t.scheduledAt, new Date(2031, 2, 20)), "planned for that day");
        verify(!t.scheduledHasTime, "as a date");
        verify(!t.dueAt || isNaN(t.dueAt.getTime()), "the deadline stays empty");
    }

    function test_the_nav_steps_by_the_zoom() {
        const nav = createTemporaryQmlObject('import TodoCpp; CalendarNav { zoom: "day" }', host);
        nav.step(1);
        verify(sameDay(AppController.selectedDate, new Date(2031, 2, 13)));
        nav.zoom = "week";
        nav.step(-1);
        verify(sameDay(AppController.selectedDate, new Date(2031, 2, 6)));
        AppController.selectedDate = new Date(2031, 0, 31);
        nav.zoom = "month";
        nav.step(1);
        verify(sameDay(AppController.selectedDate, new Date(2031, 1, 28)), "31 Jan → 28 Feb");
    }

    function test_more_than_three_in_a_month_day_says_more() {
        for (let i = 0; i < 5; i++)
            seed("CAL-M" + i, { scheduledAt: new Date(2031, 2, 18), scheduledHasTime: false });
        const lens = makeLens("month");
        const mv = lens.calendarView;
        let idx = -1;
        for (let i = 0; i < mv.cells.length; i++) if (sameDay(mv.cells[i].date, new Date(2031, 2, 18))) idx = i;
        const cell = findChild(mv, "month-cell-" + idx);
        tryVerify(() => mv.height > 0 && cell.width >= Theme.px(44) && cell.height >= Theme.px(44),
                  2000, "the month cell has its final hit area, not the initial 1 × 1 placeholder");
        const more = findChild(cell, "month-more");
        verify(more.visible, "+N more");
        compare(more._extra, mv.cells[idx].tasks.length + mv.cells[idx].events.length - 3);
    }

    function test_meeting_menu_waits_for_a_live_occurrence() {
        const lens = makeLens("month");
        const grid = lens.calendarView;
        const actions = grid.meetingMenu;
        const ev = AppController.newEventDraft(10, tc.wed);
        ev.title = "Month menu";
        AppController.saveEvent(ev);
        try {
            const key = { key: Qt.Key_Shift, modifiers: Qt.ShiftModifier, text: "", nativeScanCode: 0,
                          isAutoRepeat: false, accepted: false };
            actions.handleKey(key, ev.id, tc.wed, grid);
            verify(!key.accepted);
            key.key = Qt.Key_Menu;
            key.isAutoRepeat = true;
            actions.handleKey(key, ev.id, tc.wed, grid);
            verify(key.accepted);
            lens.activeView = false;
            verify(!actions.showFor(ev.id, tc.wed));
            compare(actions.popup, null);
            lens.activeView = true;
            verify(actions.showFor(ev.id, tc.wed));
            const menu = actions.popup;
            tryCompare(menu, "opened", true);
            verify(grid.cardMenuOpen);
            const pending = menu.target;
            lens.activeView = false;
            tryCompare(menu, "visible", false);
            compare(menu.target, null);
            verify(!grid.cardMenuOpen);
            menu.removeEvent(pending, false);
            compare(AppController.eventById(ev.id).id, ev.id);
        } finally {
            AppController.deleteEvent(ev.id);
        }
    }

    function test_duration_choices_are_anchored_and_return_to_the_same_action_data() {
        return [{ tag: "animated", reducedMotion: false }, { tag: "instant", reducedMotion: true }];
    }

    function test_duration_choices_are_anchored_and_return_to_the_same_action(data) {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.appearance = Object.assign({}, settings.appearance || {}, { reducedMotion: data.reducedMotion });
        AppController.appSettingsJson = JSON.stringify(settings);
        const lens = makeLens("day");
        const grid = lens.calendarView;
        const ev = AppController.newEventDraft(10, tc.wed);
        ev.title = "Duration from the keyboard";
        ev.end = 10.75;
        AppController.saveEvent(ev);
        const actions = grid.meetingMenu;
        try {
            const anchor = createTemporaryQmlObject('import QtQuick; Item { x: 360; y: 120; width: 30; height: 24 }', grid);
            // Loader.item exists before the header and day grid have been laid out.
            // An instant popup can open on an 18 x 0 grid, before its anchor is on screen.
            tryVerify(() => grid.width >= anchor.x + anchor.width && grid.height >= anchor.y + anchor.height,
                      2000, "the anchor must be inside the day grid");
            compare(actions.popup, null);
            verify(actions.showFor(ev.id, null, anchor));
            const menu = actions.popup;
            const choices = menu.lengthsMenu;
            tryCompare(menu, "opened", true);
            const origin = findChild(menu, "week-event-menu-length");
            let index = 0;
            while (index < menu.count && menu.itemAt(index) !== origin) ++index;
            verify(index < menu.count);
            menu.currentIndex = index;
            tryVerify(() => origin.activeFocus);
            waitForPolish(menu.contentItem);
            const p = menu.parent.mapToItem(tc, menu.x, menu.y);
            const expected = anchor.mapToItem(tc, 0, Math.min(anchor.height, Theme.chipH));
            verify(Math.abs(p.x - expected.x) <= 1 && Math.abs(p.y - expected.y) <= 1,
                   "the menu should open below its anchor: " + p + " vs " + expected);
            keyClick(Qt.Key_Right);
            tryCompare(choices, "opened", true);
            tryCompare(choices, "currentIndex", 2);
            waitForPolish(choices.contentItem);
            const q = choices.parent.mapToItem(tc, choices.x, choices.y);
            verify(Math.abs(p.x - q.x) <= 1 && Math.abs(p.y - q.y) <= 1,
                   "the replacement stays at the menu, not at the pointer: " + q + " vs " + p);
            keyClick(Qt.Key_Left);
            tryVerify(() => !choices.visible && menu.opened && origin.activeFocus);
            compare(menu.currentIndex, index);
            keyClick(Qt.Key_Return);
            tryCompare(choices, "opened", true);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !choices.visible && menu.opened && origin.activeFocus);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !choices.visible && !menu.visible);
            compare(AppController.eventById(ev.id).end, 10.75);
        } finally {
            if (actions.popup) actions.popup.invalidate();
            AppController.deleteEvent(ev.id);
        }
    }

    // DG-045 (X-Menus-Column): a right click on an empty slot opens the
    // slot's menu at that hour; on a meeting, the meeting's menu.
    function test_slot_and_meeting_have_their_menus() {
        const lens = makeLens("day");
        const grid = lens.calendarView;
        clickHour(grid, 14, Qt.RightButton);
        verify(grid.menuSlot !== null, "the slot menu took the click");
        compare(grid.menuSlot.hour, 14);
        verify(sameDay(grid.menuSlot.date, tc.wed));
        // Nothing was made by the right click.
        compare(AppController.eventOccurrences(tc.wed, tc.wed).length, grid.days[0].events.length);

        const ev = AppController.newEventDraft(10, tc.wed);
        ev.title = "menu probe";
        AppController.saveEvent(ev);
        try {
            let opens = [];
            tryVerify(() => (opens = grid.flatEvents.filter(e => e.id === ev.id)).length === 1, 2000, "the meeting is on the grid");
            findChild(grid, "week-slot-menu").close();
            const actions = grid.meetingMenu;
            compare(actions.popup, null, "an empty slot does not build the meeting menu");
            verify(actions.showFor(ev.id, opens[0].occ.occurrenceDate));
            const menu = actions.popup;
            compare(menu.occurrence.id, ev.id);
            verify(!menu.series, "a single meeting is not a series");
            const pending = menu.target;
            // Duration from the menu: the same as stretching its edge.
            menu.setLength(0.5);
            tryVerify(() => Math.abs(AppController.eventById(ev.id).end - 10.5) < 1e-6, 2000, "the meeting is half an hour");
            // Changes to the meeting invalidate a queued destructive action.
            menu.removeEvent(pending, false);
            compare(AppController.eventById(ev.id).id, ev.id);
            tryCompare(menu, "visible", false);
            // Duplicate: one more meeting with the same title and time.
            verify(actions.showFor(ev.id, tc.wed));
            compare(actions.popup, menu);
            menu.duplicate(menu.target);
            menu.close();
            const same = AppController.eventOccurrences(tc.wed, tc.wed).filter(e => e.title === "menu probe");
            compare(same.length, 2);
            verify(same.every(e => Math.abs(e.end - 10.5) < 1e-6));
            for (const e of same) if (e.id !== ev.id) AppController.deleteEvent(e.id);
        } finally {
            AppController.deleteEvent(ev.id);
            AppController.clearPendingUndo();
        }
    }

    // DG-051: the day zoom's header says the facts, the deadlines follow.
    function test_the_day_header_line_says_the_facts() {
        seed("CAL-FACT", { dueAt: new Date(2031, 2, 12), dueHasTime: false, scheduledAt: null });
        const lens = makeLens("day");
        const grid = lens.calendarView;
        tryVerify(() => grid.days[0].tasks.some(t => t.id === "CAL-FACT"), 2000);
        verify(grid.dayFacts(grid.days[0]).indexOf(I18n.t("cal.dueColon")) >= 0, "the deadline is announced");
        verify(findChild(grid, "week-due-CAL-FACT") !== null, "and follows as a link");
    }
}
