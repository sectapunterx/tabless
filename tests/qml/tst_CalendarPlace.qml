// The Calendar as a place of its own (dogfood 2026-10-22, sheet
// "Календарь"): Ctrl+4 opens it and Ctrl+5 Docs; its header is the range,
// ‹ Сегодня › and Day / Week / Month; p / t / n step the period in both
// keymaps; the keys on those buttons show only with the keyboard (or the
// pointer) on them; Layers in the calendar choose what the grid shows.
// Drives the real Main.qml.
//
// The test profile persists between runs: every task and event here has its
// own id, is deleted before it is made and again at the end, the dates are
// far from today, and the layers and the keymap are put back.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CalendarPlace"
    when: windowShown

    property var win: null
    property string savedScheme: ""
    property var savedDate: null
    property var made: []
    property var events: []
    // A Wednesday far from today.
    readonly property var wed: new Date(2031, 2, 12)

    function initTestCase() {
        tc.savedScheme = AppController.keymapScheme;
        tc.savedDate = AppController.selectedDate;
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        wait(1200);
        const ps = popups();
        for (let i = 0; i < ps.length; i++) if (ps[i].opened) ps[i].close();
        tc.win.width = 1440;
        tc.win.height = 900;
        AppController.currentView = "board";
    }
    function cleanupTestCase() {
        for (const k of ["meetings", "timed", "reminders", "deadlines"]) Theme.setCalendarLayer(k, true);
        AppController.keymapScheme = tc.savedScheme;
        AppController.selectedDate = tc.savedDate;
        if (tc.win) tc.win.destroy();
    }
    function cleanup() {
        for (let i = 0; i < tc.made.length; i++) AppController.deleteTask(tc.made[i]);
        for (let i = 0; i < tc.events.length; i++) AppController.deleteEvent(tc.events[i]);
        tc.made = [];
        tc.events = [];
        AppController.clearPendingUndo();
        for (const k of ["meetings", "timed", "reminders", "deadlines"]) Theme.setCalendarLayer(k, true);
    }

    function popups() {
        const out = [];
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened !== undefined && o.open !== undefined) out.push(o);
        }
        return out;
    }
    function find(root, pred) {
        if (!root) return null;
        if (pred(root)) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) { const r = find(kids[i], pred); if (r) return r; }
        return null;
    }
    function byName(name) { return find(tc.win.contentItem, function (it) { return it.objectName === name; }); }
    // The ClickArea inside a drawn button: the item that takes the keyboard.
    function clickAreaOf(item) {
        return find(item, function (it) { return it !== item && it.keyboardFocused !== undefined && it.activated !== undefined; });
    }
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
        tc.made.push(id);
    }
    function openCalendar() {
        tc.win.requestActivate();
        AppController.currentView = "board";
        wait(50);
        keyClick(Qt.Key_4, Qt.ControlModifier);
        tryCompare(AppController, "currentSection", "calendar");
        tryVerify(() => !!tc.win.activeViewItem() && tc.win.activeViewItem().step !== undefined, 3000, "the grid is up");
    }

    function test_calendar_export_tabs_through_the_clipped_preview_without_changing_consent() {
        const dialog = popups().find(p => p.objectName === "calendar-transfer");
        const originalSettings = AppController.appSettingsJson;
        const width = tc.win.width;
        const height = tc.win.height;
        try {
            const settings = JSON.parse(originalSettings || "{}");
            settings.appearance = Object.assign({}, settings.appearance || {}, {uiScale: 1.5});
            AppController.appSettingsJson = JSON.stringify(settings);
            tc.win.width = 920;
            tc.win.height = 502;
            tc.win.requestActivate();
            tryCompare(Theme, "scale", 1.5);
            dialog.beginExport();
            tryCompare(dialog, "opened", true);
            const prior = dialog.options();
            const scroll = findChild(dialog.contentItem, "calendar-transfer-scroll");
            verify(!!scroll);
            compare(dialog.width, Theme.popupWidth(Theme.px(490), tc.win.contentItem));
            const path = ["range", "from", "to", "local", "everyone", "details"];
            for (let i = 0; i < path.length; ++i) {
                const row = findChild(dialog.contentItem, "calendar-export-" + path[i]);
                verify(!!row, path[i]);
                if (i) keyClick(Qt.Key_Tab);
                tryCompare(row, "activeFocus", true, 1500, path[i]);
                tryVerify(() => {
                    const y = row.mapToItem(scroll, 0, 0).y;
                    return y >= -1 && y + row.height <= scroll.height + 1;
                }, 1000, path[i]);
            }
            compare(dialog.options(), prior);
            const from = findChild(dialog.contentItem, "calendar-export-from");
            from.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            const grid = findChild(dialog.contentItem, "date-picker-grid");
            verify(!!grid);
            tryCompare(grid, "visible", true);
            keyClick(Qt.Key_PageDown);
            mouseClick(tc.win.contentItem, 8, 8, Qt.BackButton);
            tryCompare(grid, "visible", false);
            tryCompare(from, "activeFocus", true);
            verify(dialog.opened);
            compare(dialog.options(), prior);
            keyClick(Qt.Key_Escape);
            tryCompare(dialog, "visible", false);
        } finally {
            if (dialog.visible) dialog.close();
            AppController.appSettingsJson = originalSettings;
            tc.win.width = width;
            tc.win.height = height;
        }
    }

    function test_sharing_calendar_defaults_to_one_month_and_forgets_consent() {
        AppController.selectedDate = tc.wed;
        const dialog = popups().find(p => p.objectName === "calendar-transfer");
        verify(!!dialog);
        dialog.beginExport();
        tryCompare(dialog, "opened", true);
        const initial = dialog.options();
        compare(initial.from, "2031-03-01");
        compare(initial.to, "2031-03-31");
        compare(initial.local, true);
        compare(initial.allProfiles, false);
        compare(initial.details, false);
        compare(initial.subscriptionIds.length, 0);
        const everyone = findChild(dialog.contentItem, "calendar-export-everyone");
        const details = findChild(dialog.contentItem, "calendar-export-details");
        const range = findChild(dialog.contentItem, "calendar-export-range");
        const from = findChild(dialog.contentItem, "calendar-export-from");
        const to = findChild(dialog.contentItem, "calendar-export-to");
        verify(from.text.includes(I18n.fmtDate(new Date(2031, 2, 1), "dayMonthYear")));
        verify(to.text.includes(I18n.fmtDate(new Date(2031, 2, 31), "dayMonthYear")));
        // The popup is shown in the window overlay, outside its visual
        // content tree. Follow the owning sheet so other date pickers
        // elsewhere in Main cannot satisfy this assertion.
        from.clicked();
        const today = findChild(dialog.contentItem, "date-picker-today");
        verify(!!today);
        tryCompare(today, "visible", true);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Return);
        tryVerify(() => dialog.options().from === "2031-03-02");
        compare(dialog.options().to, "2031-03-31");
        tryCompare(today, "visible", false);
        to.clicked();
        tryCompare(today, "visible", true);
        keyClick(Qt.Key_Left);
        keyClick(Qt.Key_Escape);
        tryCompare(today, "visible", false);
        verify(dialog.opened);
        compare(dialog.options().to, "2031-03-31");
        everyone.checked = true;
        details.checked = true;
        range.checked = false;
        verify(dialog.options().details && dialog.options().allProfiles && !dialog.options().from);
        dialog.close();
        tryCompare(dialog, "visible", false);
        dialog.beginExport();
        tryCompare(dialog, "opened", true);
        verify(!dialog.options().details && !dialog.options().allProfiles);
        compare(dialog.options().from, "2031-03-01");
        dialog.close();
        tryCompare(dialog, "visible", false);
    }

    function test_series_from_calendar_and_palette_opens_the_chosen_date() {
        openCalendar();
        AppController.selectedDate = tc.wed;
        AppController.currentView = "week";
        const ev = AppController.newEventDraft(10, tc.wed);
        ev.title = "Jasper search probe";
        ev.location = "Conference 481";
        ev.rrule = "FREQ=WEEKLY;COUNT=3";
        AppController.saveEvent(ev);
        const search = popups().find(p => p.objectName === "calendar-meetings");
        let panel;
        const findButton = byName("calendar-find-meeting");
        verify(!!search && !!findButton);
        try {
            findButton.clicked();
            tryCompare(search, "opened", true);
            const field = findChild(search.contentItem, "calendar-meeting-query");
            field.text = "481 19.03.2031 jasper";
            tryVerify(() => search.matches.length === 1);
            const clear = findChild(search.contentItem, "calendar-meeting-clear");
            tryVerify(() => clear.visible);
            mouseClick(clear);
            tryVerify(() => !field.text && field.activeFocus && search.opened);
            field.text = "no meeting with this title";
            keyClick(Qt.Key_Escape);
            tryVerify(() => !field.text && field.activeFocus && search.opened);
            field.text = "jasper 481";
            field.forceActiveFocus();
            tryVerify(() => search.matches.length === 3);
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Return);
            tryVerify(() => tc.win._eventOpen);
            panel = byName("event-panel");
            tryCompare(panel, "opened", true);
            compare(panel.masterId, ev.id);
            verify(sameDay(panel.originalDate, new Date(2031, 2, 19)));
            verify(sameDay(AppController.selectedDate, panel.pickedDate));
            panel.close();
            tryCompare(panel, "opened", false);
            const palette = popups().find(p => p.objectName === "command-line");
            verify(!!palette);
            palette.openWith("jasper");
            tryVerify(() => palette.opened && palette._matches.some(row => row.eventId === ev.id));
            palette._activate(palette._matches.find(row => row.eventId === ev.id));
            tryCompare(search, "opened", true);
            compare(search.seriesId, ev.id);
            field.forceActiveFocus();
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Return);
            tryCompare(panel, "opened", true);
            compare(panel.masterId, ev.id);
            verify(sameDay(panel.originalDate, new Date(2031, 2, 26)));
        } finally {
            search.close();
            panel?.close();
            AppController.deleteOccurrence(ev.id, tc.wed, "all");
        }
    }

    function test_snapshot_coverage_is_exclusive_and_detects_sleep_or_a_cached_copy() {
        const c = createTemporaryQmlObject("import TodoCpp; CalendarCoverage {}", tc);
        const first = new Date(2026, 11, 24);
        const until = new Date(2026, 11, 30);
        const at = new Date(2026, 11, 27, 21, 0);
        const source = { name: "Team", kind: "caldav", effectiveMinutes: 15, lastSync: at.toISOString(),
                         coverageFrom: first.toISOString(), coverageUntil: until.toISOString() };
        c.active = true;
        c.now = at;
        c.sources = [source];
        c.fromDay = first;
        c.lastDay = new Date(2026, 11, 29);
        verify(!c.notice);
        c.lastDay = until;
        verify(!!c.notice && !c.notice.canRefresh);
        c.lastDay = first;
        c.now = new Date(2026, 11, 27, 21, 20);
        verify(!!c.notice && c.notice.canRefresh);
        c.now = at;
        c.sources = [Object.assign({}, source, {cached: true})];
        verify(!!c.notice && c.notice.text.includes("Team"));
    }

    function test_meeting_quick_create_stays_in_grid_or_opens_on_request() {
        openCalendar();
        AppController.selectedDate = tc.wed;
        AppController.currentView = "week";
        const cap = popups().find(p => p.objectName === "event-capture");
        const plus = byName("calendar-new-event");
        verify(!!plus && !!cap);
        const record = (id) => tc.events.push(id);
        cap.created.connect(record);
        try {
            for (const edit of [false, true]) {
                mouseClick(plus);
                tryVerify(() => cap.opened);
                const field = findChild(cap.contentItem, "event-capture-input");
                field.text = edit ? "Meeting details 14:00" : "Meeting quick 10:00";
                field.forceActiveFocus();
                keyClick(Qt.Key_Return, edit ? Qt.ControlModifier : Qt.NoModifier);
                tryVerify(() => !cap.visible);
                compare(tc.events.length, edit ? 2 : 1);
                const id = tc.events[tc.events.length - 1];
                compare(AppController.currentView, "week");
                tryCompare(tc.win, "_eventOpen", edit);
                if (edit) {
                    const panel = byName("event-panel");
                    compare(panel.eventId, id);
                    verify(sameDay(panel.pickedDate, tc.wed));
                    const note = findChild(panel, "event-meeting-note");
                    compare(note.hasNote, false);
                    panel.close();
                } else {
                    tryVerify(() => tc.win.activeViewItem().cursorKey === "event:" + id);
                }
            }
        } finally {
            cap.created.disconnect(record);
            tc.win.eventEditor?.close();
            cap.close();
        }
    }

    // Ctrl+4 is the Calendar in both keymaps, a sidebar row after Notes;
    // Ctrl+5 is Docs; g c (the old lens key) still opens the Calendar.
    function test_ctrl4_opens_the_calendar_and_ctrl5_docs() {
        for (const scheme of ["vim", "classic"]) {
            AppController.keymapScheme = scheme;
            compare(AppController.shortcutFor("section.calendar"), "Ctrl+4", scheme);
            compare(AppController.shortcutFor("view.docs"), "Ctrl+5", scheme);
            openCalendar();
            verify(["day", "week", "month"].indexOf(AppController.currentView) >= 0, AppController.currentView);
            const row = byName("sidebar-section-calendar");
            verify(row !== null, "a Calendar row in the sidebar");
            verify(row.active, "and it is the lit one");
            const tasks = byName("sidebar-section-tasks");
            const notes = byName("sidebar-section-knowledge");
            const docs = byName("sidebar-section-docs");
            verify(tasks.y < notes.y && notes.y < row.y && row.y < docs.y, "after Notes, matching Ctrl+1..Ctrl+5");
            compare(byName("view-header-title").text, byName("calendar-nav").title, "the title is the range");
            keyClick(Qt.Key_5, Qt.ControlModifier);
            tryCompare(AppController, "currentView", "docs");
            tc.win.runCommand("view.calendar");
            tryCompare(AppController, "currentSection", "calendar");
        }
        // Tasks has no calendar tab any more: board and list.
        AppController.currentView = "board";
        const lenses = byName("view-header-lenses");
        verify(lenses !== null);
        compare(byName("view-header").lenses.map(l => l.id).join(","), "board,list");
    }

    // p / t / n: a period back, today, a period on — a day, a week or a
    // month as the zoom shows — in both keymaps.
    function test_p_t_n_step_the_period() {
        for (const scheme of ["vim", "classic"]) {
            AppController.keymapScheme = scheme;
            openCalendar();
            AppController.currentView = "week";
            AppController.selectedDate = tc.wed;
            tc.win.focusActiveView();
            wait(50);
            // The week grid pages from its first day: n lands on the next
            // week's Monday, p on this week's.
            const weekOf = () => tc.win.activeViewItem().weekStart;
            tryVerify(() => sameDay(weekOf(), new Date(2031, 2, 10)), 2000);
            keyClick(Qt.Key_N);
            tryVerify(() => sameDay(weekOf(), new Date(2031, 2, 17)), 2000, scheme + ": n is a week on");
            keyClick(Qt.Key_P);
            tryVerify(() => sameDay(weekOf(), new Date(2031, 2, 10)), 2000, scheme + ": p is a week back");
            AppController.currentView = "day";
            AppController.selectedDate = tc.wed;
            tryVerify(() => !!tc.win.activeViewItem() && tc.win.activeViewItem().dayZoom === true, 2000);
            tc.win.focusActiveView();
            wait(50);
            keyClick(Qt.Key_N);
            tryVerify(() => sameDay(AppController.selectedDate, new Date(2031, 2, 13)), 2000, scheme + ": n is a day on the day zoom");
            AppController.currentView = "month";
            tryVerify(() => !!tc.win.activeViewItem() && tc.win.activeViewItem().cells !== undefined, 2000);
            tc.win.focusActiveView();
            wait(50);
            keyClick(Qt.Key_P);
            tryVerify(() => AppController.selectedDate.getMonth() === 1 && AppController.selectedDate.getFullYear() === 2031,
                      2000, scheme + ": p is a month back on the month zoom");
            keyClick(Qt.Key_T);
            tryVerify(() => sameDay(AppController.selectedDate, AppController.today), 2000, scheme + ": t is today");
            AppController.currentView = "week";
        }
    }

    // In Vim t is the timer of the task under the cursor: on the Calendar's
    // grid the Calendar's t goes first, anywhere else the timer keeps it.
    function test_t_is_today_on_the_grid_and_the_timer_elsewhere() {
        AppController.keymapScheme = "vim";
        openCalendar();
        verify(tc.win._keyLive("cal.today.alt"), "t is live on the grid");
        AppController.currentView = "board";
        wait(50);
        verify(!tc.win._keyLive("cal.today.alt"), "and nowhere else");
        verify(!tc.win._calendarKeyTaken("task.timer"), "the timer keeps t off the grid");
        AppController.currentView = "week";
        wait(50);
        verify(tc.win._calendarKeyTaken("task.timer"), "on the grid the timer stands down");
    }

    // The keys on ‹ Сегодня › and on Day / Week / Month are hidden until the
    // keyboard is on the button (the pointer too; offscreen has no hover).
    function test_key_letters_show_only_with_the_keyboard_on_the_button() {
        AppController.keymapScheme = "vim";
        openCalendar();
        AppController.currentView = "week";
        wait(50);
        const checks = [["calendar-prev", "calendar-prev-key-after", "p"],
                        ["calendar-today", "calendar-today-key-after", "t"],
                        ["calendar-next", "calendar-next-key", "n"],
                        ["zoom-day", "zoom-day-key", "z d"],
                        ["zoom-week", "zoom-week-key", "z w"],
                        ["zoom-month", "zoom-month-key", "z m"]];
        for (const c of checks) {
            const btn = byName(c[0]);
            verify(btn !== null, c[0]);
            const hint = byName(c[1]);
            verify(hint !== null, c[1]);
            compare(hint.keys, c[2], c[0] + " says its key");
            verify(!hint.visible, c[0] + ": the key is hidden at rest");
            const ca = clickAreaOf(btn);
            verify(ca !== null, c[0] + " has a click area");
            const initialX = btn.mapToItem(tc.win.contentItem, 0, 0).x;
            const initialWidth = btn.width;
            ca.forceActiveFocus(Qt.TabFocusReason);
            tryVerify(() => hint.visible, 1000, c[0] + ": the key shows with the keyboard on it");
            wait(24);
            compare(btn.width, initialWidth, "Hints must never change a hit area");
            compare(btn.mapToItem(tc.win.contentItem, 0, 0).x, initialX, "Navigation moved under the pointer");
            tc.win.focusActiveView();
            tryVerify(() => !hint.visible, 1000, c[0] + ": and hides again when it leaves");
        }
        // The buttons do what their keys do.
        AppController.selectedDate = tc.wed;
        mouseClick(byName("calendar-next"));
        tryVerify(() => sameDay(AppController.selectedDate, new Date(2031, 2, 19)), 1000, "› is a week on");
        mouseClick(byName("calendar-today"));
        tryVerify(() => sameDay(AppController.selectedDate, AppController.today), 1000, "Сегодня is today");
        mouseClick(byName("zoom-month"));
        tryCompare(AppController, "currentView", "month");
        mouseClick(byName("zoom-week"));
        tryCompare(AppController, "currentView", "week");
    }

    // The Layers: meetings, tasks with a time, reminders, deadlines — each
    // a box in the sidebar, kept in the settings, and the grid follows.
    function test_layers_choose_what_the_grid_shows() {
        AppController.keymapScheme = "vim";
        seed("CALP-TIMED", { scheduledAt: new Date(2031, 2, 12, 14, 0), scheduledHasTime: true });
        seed("CALP-DUE", { dueAt: new Date(2031, 2, 13), dueHasTime: false });
        seed("CALP-REM", { reminder: true, remindAt: new Date(2031, 2, 11, 15, 0) });
        const ev = AppController.newEventDraft(10, tc.wed);
        ev.title = "CALP meeting";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        openCalendar();
        AppController.currentView = "week";
        AppController.selectedDate = tc.wed;
        const grid = () => tc.win.activeViewItem();
        const has = (list, id) => list.some(x => x.id === id);
        const dues = () => grid().days.reduce((a, d) => a.concat(d.tasks), []);
        tryVerify(() => has(grid().flatEvents, ev.id), 2000, "the meeting is on the grid");
        verify(has(grid().flatBlocks, "CALP-TIMED"), "the timed task is a block");
        verify(has(grid().flatReminders, "CALP-REM"), "the reminder is on its day");
        verify(has(dues(), "CALP-DUE"), "the deadline is a flag");
        verify(byName("week-reminder-CALP-REM") !== null, "the reminder is drawn with its bell");

        const layers = byName("calendar-layers");
        verify(layers !== null && layers.visible, "the Layers are in the Calendar");
        compare(byName("sidebar-calendar-layers"), null);
        const menu = findChild(layers, "calendar-layer");
        waitForRendering(layers, 200);
        mouseClick(layers);
        tryCompare(menu, "opened", true);
        const rows = [["meetings", () => has(grid().flatEvents, ev.id)],
                      ["timed", () => has(grid().flatBlocks, "CALP-TIMED")],
                      ["reminders", () => has(grid().flatReminders, "CALP-REM")],
                      ["deadlines", () => has(dues(), "CALP-DUE")]];
        for (const r of rows) {
            const row = findChild(menu.contentItem, "calendar-layer-" + r[0]);
            verify(row !== null, r[0]);
            verify(row.on, r[0] + " is on by default");
            mouseClick(row);
            tryVerify(() => !Theme.calendarLayers[r[0]], 1000, r[0] + " is switched off");
            tryVerify(() => !r[1](), 2000, r[0] + " leaves the grid");
            verify(JSON.parse(AppController.appSettingsJson).calendar.layers[r[0]] === false, r[0] + " is kept");
            // The others stay.
            for (const o of rows) if (o !== r) verify(o[1](), o[0] + " stays while " + r[0] + " is off");
            mouseClick(row);
            tryVerify(() => r[1](), 2000, r[0] + " is back");
        }
        mouseClick(findChild(menu.contentItem, "calendar-layer-done"));
        tryCompare(menu, "visible", false);
        // The month follows the same layers.
        AppController.currentView = "month";
        tryVerify(() => grid().cells !== undefined, 2000);
        const monthHas = (id) => grid().cells.some(c => c.tasks.some(t => t.id === id));
        tryVerify(() => monthHas("CALP-REM"), 2000, "the reminder is in its month day");
        Theme.setCalendarLayer("reminders", false);
        tryVerify(() => !monthHas("CALP-REM"), 2000, "and leaves it with its layer");
        AppController.currentView = "board";
        wait(50);
        verify(!layers.visible, "the Layers go with the Calendar");
    }
}
