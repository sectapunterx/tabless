// WeekView: regression for the priority-sort falsy-zero bug. Within a day's
// task chips P0 (top tier) must sort before P1; `priRank[p] || 9` demoted P0's
// rank 0 to the unknown-priority fallback, sorting the most critical task last
// (and, on days with >4 tasks, out of the visible slice(0,4) entirely).
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "WeekView"
    when: windowShown
    visible: true
    width: 700
    height: 500

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    FontMetrics { id: slotFont; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm; font.weight: Theme.fwHeading }

    function test_short_slots_share_the_clock_line_only_when_it_saves_title_space() {
        const w = make('import TodoCpp; WeekView { width: 1100; height: 640; chrome: false }');
        const title = "Review and test the refund flow";
        const width = Math.ceil(slotFont.advanceWidth("00:00 Review and"));
        const height = 2 * Math.ceil(slotFont.lineSpacing) + 2;
        verify(w.inlineStart(title, slotFont, width, height));
        verify(!w.inlineStart("Review", slotFont, width, height));
        verify(!w.inlineStart(title, slotFont, width, height - 2));
        verify(!w.inlineStart(title, slotFont, width, height * 2));
        verify(!w.inlineStart("Review WEBHOOK_RETRY_LIMIT_EXCEEDED", slotFont, width, height));
        w.zoom = "day";
        verify(!w.inlineStart(title, slotFont, width, height));
    }

    function test_drop_belongs_to_the_active_profile_and_original_plan() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "WV-OWNER";
        d.title = "Week owner probe";
        d.dueAt = null;
        d.scheduledAt = null;
        verify(AppController.saveTask(d));
        try {
            const w = make('import TodoCpp; WeekView { anchors.fill: parent; chrome: false }');
            const day = new Date(2031, 2, 12);
            const source = { taskId: d.id };
            verify(!w.dropTask(source, day, 9));
            source.owner = "other";
            verify(!w.dropTask(source, day, 9));
            source.owner = AppController.activeProfileId;
            source.planVersion = "outdated";
            verify(!w.dropTask(source, day, 9));
            source.planVersion = "";
            verify(w.dropTask(source, day, 10));
            verify(!w.dropTask(source, day, 11), "a new plan wins over the previous drag");
            compare(AppController.taskById(d.id).scheduledAt.getHours(), 10);
        } finally {
            AppController.deleteTask(d.id);
            AppController.clearPendingUndo();
        }
    }

    function test_resizing_a_block_from_an_old_menu_never_moves_a_newer_plan() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "WV-LENGTH";
        d.title = "Original slot";
        d.scheduledAt = new Date(2031, 2, 12, 14, 0);
        d.scheduledHasTime = true;
        d.estimateMinutes = 45;
        verify(AppController.saveTask(d));
        const w = make('import TodoCpp; WeekView { anchors.fill: parent; chrome: false }');
        let menu = null;
        let choices = null;
        const b = { id: d.id, title: d.title, start: 14, end: 14.75 };
        try {
            w.openBlockMenu(Object.assign({}, b, {start: 13}), d.scheduledAt);
            verify(!findChild(w, "week-block-menu"), "a stale block cannot open a menu");
            w.openBlockMenu(b, d.scheduledAt);
            menu = findChild(w, "week-block-menu");
            verify(!!menu);
            verify(!findChild(w, "week-block-menu-lengths"));
            tryCompare(menu, "opened", true);
            verify(w.cardMenuOpen);
            const origin = findChild(menu, "week-block-menu-length");
            origin.click();
            tryVerify(() => !!findChild(w, "week-block-menu-lengths"));
            choices = findChild(w, "week-block-menu-lengths");
            tryCompare(choices, "opened", true);
            tryCompare(choices, "currentIndex", 2);
            verify(w.cardMenuOpen);
            keyClick(Qt.Key_Left);
            tryVerify(() => !choices.visible && menu.opened && origin.activeFocus);
            keyClick(Qt.Key_Return);
            tryCompare(choices, "opened", true);
            compare(findChild(w, "week-block-menu-lengths"), choices);
            const next = new Date(2031, 2, 12, 16, 0);
            verify(AppController.rescheduleTask(d.id, "scheduled", next, true));
            choices.itemAt(0).click();
            tryCompare(choices, "visible", false);
            const now = AppController.taskById(d.id);
            compare(Number(now.scheduledAt), Number(next));
            compare(now.estimateMinutes, 45);
            compare(now.blockMinutes, 45);
        } finally {
            if (choices) choices.close();
            if (menu) menu.close();
            AppController.deleteTask(d.id);
            AppController.clearPendingUndo();
        }
    }

    function test_smoke_load() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        verify(wv !== null);
        for (const name of ["week-block-menu", "week-block-menu-lengths", "week-slot-menu",
                           "week-slot-menu-undated-list", "week-more-menu"])
            verify(!findChild(wv, name), name + " constructed before use");
    }

    function test_slot_actions_belong_to_the_visible_grid() {
        const w = make('import TodoCpp; WeekView { anchors.fill: parent; chrome: false; activeView: false }');
        const day = new Date(2031, 2, 12);
        w.openSlotMenu(day, 9);
        verify(!findChild(w, "week-slot-menu"));
        w.activeView = true;
        w.openSlotMenu(day, 9);
        const menu = findChild(w, "week-slot-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        verify(w.cardMenuOpen);
        const old = w.menuSlot;
        w.activeView = false;
        tryVerify(() => !w.cardMenuOpen && !menu.visible);
        w.activeView = true;
        w.openSlotMenu(day, 13);
        tryCompare(menu, "opened", true);
        compare(findChild(w, "week-slot-menu"), menu);
        w.chooseUndated(old);
        verify(!findChild(w, "week-slot-menu-undated-list"), "a deferred action cannot use the previous slot");
        let picked = -1;
        w.createRequested.connect(hour => picked = hour);
        findChild(menu, "week-slot-menu-meeting").click();
        compare(picked, 13);
        tryVerify(() => !w.cardMenuOpen);
    }

    // Two tasks share one deadline day; the P0 must precede the P1 in that day's
    // sorted task list. Robust to leftover tasks (persistent qttest profile):
    // compares the two seeded ids by position, not absolute index.
    function test_p0_task_sorts_before_p1_in_day() {
        const prev = AppController.selectedDate;
        const day = new Date();
        day.setDate(day.getDate() + 592);
        day.setHours(0, 0, 0, 0);

        const p1 = AppController.newTaskDraft("todo");
        p1.title = "wv p1 probe"; p1.priority = "P1";
        p1.dueAt = day; p1.scheduledAt = day; p1.hasTime = false;
        AppController.saveTask(p1);

        const p0 = AppController.newTaskDraft("todo");
        p0.title = "wv p0 probe"; p0.priority = "P0";
        p0.dueAt = day; p0.scheduledAt = day; p0.hasTime = false;
        AppController.saveTask(p0);

        AppController.selectedDate = day;
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');

        // Pure builder called directly — no binding-timing dependency.
        const days = wv.buildDays();
        let dayTasks = null;
        for (let k = 0; k < days.length; k++)
            if (wv.isSameDay(days[k].date, day)) { dayTasks = days[k].tasks; break; }
        verify(dayTasks !== null, "the visible week must contain the deadline day");

        let iP0 = -1, iP1 = -1;
        for (let i = 0; i < dayTasks.length; i++) {
            if (dayTasks[i].id === p0.id) iP0 = i;
            if (dayTasks[i].id === p1.id) iP1 = i;
        }
        verify(iP0 >= 0 && iP1 >= 0, "both seeded tasks must land in the day");
        verify(iP0 < iP1, "P0 must sort before P1 (highest priority first)");

        AppController.deleteTask(p0.id);
        AppController.deleteTask(p1.id);
        AppController.selectedDate = prev;
    }

    // Weekend shading tracks the real day-of-week, not the column position. The
    // old `index >= 5` tinted Friday and missed Sunday under weekStart="sun";
    // isWeekendDate keys off the date. Jan 2026: 1st=Thu, so 2nd=Fri, 3rd=Sat,
    // 4th=Sun.
    function test_weekend_tracks_real_day_not_column() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        verify(!wv.isWeekendDate(new Date(2026, 0, 2)), "Friday is not a weekend");
        verify(wv.isWeekendDate(new Date(2026, 0, 3)),  "Saturday is a weekend");
        verify(wv.isWeekendDate(new Date(2026, 0, 4)),  "Sunday is a weekend");
        verify(!wv.isWeekendDate(null), "null is not a weekend");
    }

    // ── parity with the day grid ──────────────────────────────────────
    // The week clipped to the working day exactly as the day grid used to, so
    // an 07:00 standup or a 21:00 call was laid out off-grid: reachable in
    // neither view.

    function test_the_week_grid_spans_the_whole_day() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        compare(wv.hoursStart, 0);
        compare(wv.hoursEnd, 24);
    }

    function test_working_hours_are_reported_separately() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        compare(wv.workStart, AppController.workdayStart);
        compare(wv.workEnd, AppController.workdayEnd);
    }

    function test_off_hours_cover_exactly_the_time_outside_work() {
        const w = make('import TodoCpp; WeekView { anchors.fill: parent; chrome: false }');
        const savedStart = AppController.workdayStart;
        const savedEnd = AppController.workdayEnd;
        function check(day, start, end) {
            const area = findChild(w, "week-create-" + day);
            verify(!!area);
            const before = findChild(area.parent, "week-before-work");
            const after = findChild(area.parent, "week-after-work");
            verify(!!before && !!after);
            compare(before.y, 0);
            compare(before.height, start * w.hourH);
            compare(after.y, end * w.hourH);
            compare(after.y + after.height, 24 * w.hourH);
            compare(area.height, 24 * w.hourH);
            compare(findChild(w, "week-drop-" + day).height, area.height);
            for (const band of [before, after]) {
                compare(band.width, area.width);
                compare(band.color, Theme.bg2);
                fuzzyCompare(band.opacity, 0.55, 0.001);
                compare(band.visible, band.height > 0);
            }
        }
        try {
            tryVerify(() => !!findChild(w, "week-create-6"));
            AppController.workdayStart = 0;
            AppController.workdayEnd = 24;
            check(0, 0, 24);
            AppController.workdayStart = 8;
            AppController.workdayEnd = 17;
            check(6, 8, 17);
            w.zoom = "day";
            AppController.workdayEnd = 24;
            AppController.workdayStart = 23;
            check(0, 23, 24);
        } finally {
            AppController.workdayStart = 0;
            AppController.workdayEnd = savedEnd;
            AppController.workdayStart = savedStart;
        }
    }

    function test_clamp_and_convert_cover_the_whole_day() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        compare(wv.clampHour(-5), 0);
        compare(wv.clampHour(30), 24);
        fuzzyCompare(wv.yToHour(0), 0, 0.001);
    }

    // A click on an empty slot asks the shell to open the editor rather than
    // saving an untitled event, so cancelling leaves nothing behind.
    function test_create_requested_carries_the_hour_and_day() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        let gotHour = -1;
        let gotDay = null;
        wv.createRequested.connect(function (hour, day) { gotHour = hour; gotDay = day; });

        const when = new Date();
        wv.createRequested(14.5, when);

        compare(gotHour, 14.5);
        verify(gotDay !== null);
    }

    // Every day column accepts a dropped card, which is what time-blocking a
    // week looks like.
    function test_every_day_column_accepts_a_drop() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        wait(0);
        for (let i = 0; i < wv.days.length; i++) {
            verify(findChild(wv, "week-drop-" + i) !== null,
                   "day column " + i + " has no drop target");
        }
    }

    // Overlapping events are laid out side by side rather than on top of each
    // other. The map is keyed by event id.
    function test_overlaps_are_computed_for_the_week() {
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        verify(wv.overlaps !== undefined, "the week computes an overlap map");
    }

    function _probeDay(offset) {
        const d = new Date();
        d.setDate(d.getDate() + offset);
        d.setHours(0, 0, 0, 0);
        return d;
    }
    // Events this file seeded and a run that died left behind (the QML test
    // profile is never wiped).
    function _purge(prefix) {
        const evs = AppController.events;
        for (let i = evs.rowCount() - 1; i >= 0; i--) {
            const idx = evs.index(i, 0);
            if (String(evs.data(idx, Qt.UserRole + 2)).indexOf(prefix) === 0)
                AppController.deleteEvent(String(evs.data(idx, Qt.UserRole + 1)));
        }
    }

    // TIME-18: a week of a few hundred occurrences. Cutting them into day
    // pieces asked Segments.js about every occurrence on every day — ~2 s for
    // 420 occurrences — and a week step evaluated it twice. The bound is
    // generous (the fix measures ~10 ms for this; the old code ~700 ms).
    // Also checks the pieces of an overnight event are the same as before.
    function test_week_build_is_fast_and_cuts_overnight_pieces() {
        const prefix = "wv perf probe";
        _purge(prefix);
        const prev = AppController.selectedDate;
        const base = _probeDay(1500);
        const ids = [];
        for (let i = 0; i < 30; i++) {
            const ev = AppController.newEventDraft(8 + (i % 10), base);
            ev.title = prefix + " " + i;
            ev.end = ev.start + 1;
            ev.date = base;
            ev.rrule = "FREQ=DAILY";
            AppController.saveEvent(ev);
            ids.push(ev.id);
        }
        // 22:00 to 02:00 the next day, mid-week.
        const night = AppController.newEventDraft(22, _probeDay(1510));
        night.title = prefix + " night";
        night.date = _probeDay(1510);
        night.endDate = _probeDay(1511);
        night.start = 22;
        night.end = 2;
        AppController.saveEvent(night);
        ids.push(night.id);

        AppController.selectedDate = _probeDay(1510);
        const wv = make('import TodoCpp; WeekView { anchors.fill: parent }');
        verify(wv.flatEvents.length >= 30 * 5, "the series did not reach the week: " + wv.flatEvents.length);

        const t0 = Date.now();
        for (let k = 0; k < 5; k++) wv.buildEventDays();
        const perBuild = (Date.now() - t0) / 5;
        verify(perBuild < 250, "cutting a week of occurrences took " + perBuild + " ms");

        const pieces = [];
        const days = wv.eventDays.days;
        for (let k = 0; k < days.length; k++)
            for (let j = 0; j < days[k].events.length; j++)
                if (days[k].events[j].id === night.id) pieces.push({ day: days[k].date, e: days[k].events[j] });
        if (pieces.length === 2) {
            verify(wv.isSameDay(pieces[0].day, _probeDay(1510)));
            compare(pieces[0].e.start, 22); compare(pieces[0].e.end, 24);
            verify(pieces[0].e.segFirst); verify(!pieces[0].e.segLast);
            compare(pieces[1].e.start, 0); compare(pieces[1].e.end, 2);
            verify(!pieces[1].e.segFirst); verify(pieces[1].e.segLast);
        } else {
            // The night ends past the week's last column: one piece, its start.
            compare(pieces.length, 1, "overnight event pieces: " + pieces.length);
            compare(pieces[0].e.start, 22);
            verify(pieces[0].e.segFirst);
        }

        wv.destroy();
        wait(0);
        for (let i = 0; i < ids.length; i++) AppController.deleteEvent(ids[i]);
        AppController.clearPendingUndo();
        AppController.selectedDate = prev;
    }

}
