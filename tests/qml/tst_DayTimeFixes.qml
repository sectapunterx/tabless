// The 0.9 acceptance fixes for Today, the calendars, end of day and the
// weekly recap (APP-221 batch B3): what each screen says about a day must be
// true, and every item of it reachable.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "DayTimeFixes"
    when: windowShown
    visible: true
    width: 1500
    height: 800

    Item { id: host; anchors.fill: parent }
    property var tasks: []
    property var events: []
    property date savedDate

    function initTestCase() {
        tc.savedDate = AppController.selectedDate;
        AppController.markWelcomeSeen();
    }
    function cleanup() {
        for (const id of tc.tasks) AppController.deleteTask(id);
        for (const id of tc.events) AppController.deleteEvent(id);
        tc.tasks = []; tc.events = [];
        AppController.clearPendingUndo();
        AppController.selectedDate = tc.savedDate;
    }
    // A Wednesday two years ahead: nothing of the demo on it.
    function probeDay() {
        const d = new Date(); d.setFullYear(d.getFullYear() + 2); d.setHours(0, 0, 0, 0);
        while (d.getDay() !== 3) d.setDate(d.getDate() + 1);
        return d;
    }
    function addEvent(title, day, start, end, fields) {
        const ev = AppController.newEventDraft(start, day);
        ev.title = title;
        ev.date = day;
        ev.start = start;
        ev.end = end;
        Object.assign(ev, fields || {});
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        return ev.id;
    }
    function addTask(title, fields) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        Object.assign(d, fields || {});
        verify(AppController.saveTask(d));
        tc.tasks.push(d.id);
        return d.id;
    }
    function today(view) {
        return createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', view || host);
    }

    function test_schedule_keeps_minutes_and_rejects_stale_or_invalid_input() {
        const when = tc.probeDay();
        when.setHours(14, 37);
        const id = tc.addTask("Move me", { scheduledAt: when, scheduledHasTime: true });
        const pop = createTemporaryQmlObject('import TodoCpp; SchedulePopup { }', host);
        let picked = "";
        pop.pickDateRequested.connect((d, timed) => picked = timed ? Qt.formatTime(d, "hh:mm") : "untimed");
        pop.openFor([id], "scheduled");
        tryCompare(pop, "opened", true);
        pop.pickDate();
        compare(picked, "14:37");
        verify(!pop.applyDate(new Date(NaN), false));
        compare(AppController.taskById(id).scheduledAt.getMinutes(), 37);
        const changed = new Date(when.getTime() + 60000);
        verify(AppController.rescheduleTask(id, "scheduled", changed, true));
        verify(!pop.applyDate(when, true));
        compare(AppController.taskById(id).scheduledAt.getMinutes(), 38);
        verify(pop._stale);
        pop.close();
    }

    function test_edit_keeps_relative_alert_and_a_concurrent_alarm_change() {
        const plan = tc.probeDay();
        plan.setHours(16, 45);
        const id = tc.addTask("Review before release", {scheduledAt: plan, scheduledHasTime: true});
        verify(AppController.setTaskReminder(id, "15 min before"));
        const edit = Object.assign({}, AppController.taskById(id), {_originalId: id, priority: "P0"});
        verify(AppController.saveTask(edit));
        const task = AppController.taskById(id);
        compare(task.remindLead, 15);
        compare(task.remindFireAt.getTime(), plan.getTime() - 15 * 60000);
        verify(!task.reminder);
        const stale = Object.assign({}, task, {_originalId: id, priority: "P1"});
        verify(AppController.setTaskReminder(id, "tomorrow 11:15"));
        const alarm = AppController.taskById(id).remindAt;
        verify(AppController.saveTask(stale));
        compare(AppController.taskById(id).remindAt.getTime(), alarm.getTime());
        stale.remindAt = plan;
        verify(!AppController.saveTask(stale));
        compare(AppController.taskById(id).remindAt.getTime(), alarm.getTime());
    }

    function test_rescheduling_a_reminder_never_moves_its_plan_or_deadline() {
        const original = tc.probeDay();
        original.setHours(14, 37);
        const plan = new Date(original.getTime() + 3600000);
        const due = new Date(plan.getTime() + 3600000);
        const id = tc.addTask("Review pipeline", {reminder: true, remindAt: original,
            scheduledAt: plan, scheduledHasTime: true, dueAt: due, dueHasTime: true});
        const ordinary = tc.addTask("Release", {remindAt: original});
        const pop = createTemporaryQmlObject('import TodoCpp; SchedulePopup { }', host);
        let picked = "";
        pop.pickDateRequested.connect((d, timed) => picked = timed ? Qt.formatTime(d, "hh:mm") : "untimed");
        pop.openFor([id], "scheduled");
        tryCompare(pop, "opened", true);
        verify(!!pop.reminder);
        pop.pickDate();
        compare(picked, "14:37");
        const input = findChild(pop.contentItem, "schedule-input");
        input.text = "tomorrow";
        verify(!pop.apply());
        verify(!pop.applyDate(new Date(Date.now() - 60000), true));
        verify(pop.visible);
        compare(AppController.taskById(id).remindAt.getTime(), original.getTime());
        input.text = "tomorrow 16:20";
        verify(pop.parsed.timed);
        const at = pop.parsed.when;
        verify(pop.resultText().includes(I18n.fmtTime(at)));
        compare(pop._clashWith, "");
        verify(pop.apply());
        const changed = AppController.taskById(id);
        compare(changed.remindAt.getTime(), at.getTime());
        compare(changed.scheduledAt.getTime(), plan.getTime());
        compare(changed.dueAt.getTime(), due.getTime());
        AppController.undo();
        compare(AppController.taskById(id).remindAt.getTime(), original.getTime());
        pop.openFor([id], "scheduled");
        verify(AppController.setTaskReminder(id, "tomorrow 11:15"));
        input.text = "no";
        verify(!pop.apply());
        verify(pop._stale);
        compare(AppController.taskById(id).remindAt.getMinutes(), 15);
        pop.close();
        pop.openFor([id], "scheduled");
        input.text = "no";
        verify(pop.apply());
        const cleared = AppController.taskById(id);
        verify(cleared.reminder && (!cleared.remindAt || isNaN(cleared.remindAt.getTime())));
        compare(cleared.scheduledAt.getTime(), plan.getTime());
        pop.openFor([id], "scheduled");
        verify(pop.applyDate(original, true));
        compare(AppController.taskById(id).remindAt.getTime(), original.getTime());
        pop.openFor([id], "due");
        verify(!pop.reminder);
        verify(pop.applyDate(at, true));
        compare(AppController.taskById(id).dueAt.getTime(), at.getTime());
        compare(AppController.taskById(id).remindAt.getTime(), original.getTime());
        pop.openFor([id], "plan");
        verify(!pop.reminder);
        compare(pop.field, "scheduled");
        verify(pop.applyDate(due, true));
        compare(AppController.taskById(id).scheduledAt.getTime(), due.getTime());
        compare(AppController.taskById(id).remindAt.getTime(), original.getTime());
        pop.openFor([ordinary], "scheduled");
        verify(!pop.reminder);
        verify(pop.applyDate(plan, true));
        compare(AppController.taskById(ordinary).scheduledAt.getTime(), plan.getTime());
        compare(AppController.taskById(ordinary).remindAt.getTime(), original.getTime());
        pop.openFor([id, ordinary], "scheduled");
        verify(!pop.reminder && pop.multiple);
        pop.close();
    }

    function test_sequence_shows_each_start_and_conflicts_uses_one_undo_and_shares_deadlines() {
        const day = tc.probeDay();
        day.setHours(10, 0, 0, 0);
        const first = tc.addTask("Review changes", {estimateMinutes: 45});
        const second = tc.addTask("Publish release", {estimateMinutes: 30});
        const meeting = tc.addEvent("Design review", day, 11, 12);
        const pop = createTemporaryQmlObject('import TodoCpp; SchedulePopup { }', host);
        pop.openFor([first, second, first], "scheduled");
        tryCompare(pop, "opened", true);
        verify(pop.applyDate(day, true));
        compare(pop.sequence.length, 2);
        compare(pop.sequence[1].offset, 45);
        compare(pop._minutes, 75);
        verify(pop._clashWith.includes("Design review"));
        verify(!AppController.taskById(first).scheduledHasTime, "preview before changing anything");
        const confirm = findChild(pop.contentItem, "schedule-confirm");
        tryCompare(confirm, "visible", true);
        // The free-time suggestion and plan list both move the button.
        // Hit its visible position after Flow and ColumnLayout have settled.
        waitForPolish(pop.contentItem);
        waitForRendering(confirm);
        verify(confirm.enabled);
        let activated = false;
        confirm.clicked.connect(() => activated = true);
        mouseClick(confirm, confirm.width / 2, confirm.height / 2);
        verify(activated, "the mouse reached the final button position");
        verify(!pop._stale, "the preview still belongs to this task set");
        tryCompare(pop, "visible", false);
        compare(AppController.taskById(first).scheduledAt.getTime(), day.getTime());
        compare(AppController.taskById(second).scheduledAt.getTime(), day.getTime() + 45 * 60000);
        compare(AppController.taskById(second).estimateMinutes, 30);
        compare(AppController.eventById(meeting).start, 11);
        AppController.undo();
        tryVerify(() => !AppController.taskById(first).scheduledHasTime);
        verify(!AppController.taskById(second).scheduledHasTime);
        for (const field of ["due", "scheduled"]) {
            pop.openFor([first, second], field);
            tryCompare(pop, "opened", true);
            verify(pop.applyDate(day, field === "due"));
            const input = findChild(pop.contentItem, "schedule-input");
            compare(input.text, Qt.formatDate(day, "yyyy-MM-dd") + (field === "due" ? " 10:00" : ""));
            const parsed = pop.read(input.text);
            compare(parsed.state, "ok");
            compare(parsed.timed, field === "due");
            if (parsed.timed) compare(parsed.when.getTime(), day.getTime());
            keyClick(Qt.Key_Return);
            tryCompare(pop, "visible", false);
            for (const id of [first, second]) {
                const task = AppController.taskById(id);
                compare(task[field + "At"].getDate(), day.getDate());
                compare(task[field + "HasTime"], field === "due");
                if (field === "due") compare(task.dueAt.getTime(), day.getTime());
            }
        }
    }

    function test_busy_view_includes_other_tasks_but_ignores_the_moving_task() {
        const day = tc.probeDay();
        day.setHours(10, 0);
        const id = tc.addTask("Moving", { scheduledAt: day, scheduledHasTime: true, estimateMinutes: 45 });
        const other = new Date(day);
        other.setHours(11, 0);
        tc.addTask("Reserved", { scheduledAt: other, scheduledHasTime: true, estimateMinutes: 30 });
        const picker = createTemporaryQmlObject('import TodoCpp; DatePickerPopup { withTimes: true }', host);
        picker.excludedTaskIds = [id];
        const hours = picker.hoursOf(day);
        verify(!hours.find(x => x.hour === 10).busy);
        verify(hours.find(x => x.hour === 11).busy);
        const pop = createTemporaryQmlObject('import TodoCpp; SchedulePopup { }', host);
        pop.openFor([id], "scheduled");
        tryCompare(pop, "opened", true);
        compare(pop._clash(day, 45), "");
        compare(pop._clash(other, 30), "Reserved");
        const free = pop.nearestFree(other, 30);
        verify(free && free.getTime() >= other.getTime() + 30 * 60000);
        const late = new Date(other.getTime());
        late.setHours(16, 21);
        const next = pop.nearestFree(other, 30, late);
        verify(!next || next.getTime() >= late.getTime());
        late.setDate(late.getDate() + 1);
        compare(pop.nearestFree(other, 30, late), null);
        pop.close();
    }

    // A1-6, A5-11: the way back names the key bound now, never the timer's T.
    function test_back_to_today_names_the_real_key() {
        const day = tc.probeDay();
        AppController.selectedDate = day;
        const v = tc.today();
        const back = findChild(v, "today-back");
        verify(back.visible);
        verify(back.text.indexOf("(T)") < 0, back.text);
        const key = AppController.shortcutText("cal.today");
        verify(key.length > 0);
        verify(back.text.indexOf(key) > 0, back.text + " does not name " + key);
    }

    // A3-3, A6-3: a meeting across midnight says where it really ends and
    // how long it is, on both days.
    function test_a_meeting_across_midnight_keeps_its_end() {
        const day = tc.probeDay();
        const next = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1);
        tc.addEvent("night release probe", day, 23, 1.5, { endDate: next });
        AppController.selectedDate = day;
        const v = tc.today();
        const it = v._items().filter(x => x.block && x.block.title === "night release probe")[0];
        verify(it, "the row is there");
        const sub = v._sub("meeting", it.block);
        verify(sub.indexOf(Theme.fmtHour(1.5)) >= 0, sub);
        verify(sub.indexOf(Theme.fmtHour(0)) < 0, "no 'until 00:00': " + sub);
        compare(v._rowLen(it.block), I18n.fmtMinutes(150));
        AppController.selectedDate = next;
        const w = tc.today();
        const it2 = w._items().filter(x => x.block && x.block.title === "night release probe")[0];
        verify(it2.block.fromPrevDay);
        verify(w._sub("meeting", it2.block).indexOf(Theme.fmtHour(1.5)) >= 0);
        compare(w._rowLen(it2.block), I18n.fmtMinutes(150));
    }

    // A2-23, A5-18: deadlines are told against the real today.
    function test_deadline_words_are_about_the_real_today() {
        const now = AppController.today;
        const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, 17, 0);
        tc.addTask("due tomorrow probe", { dueAt: tomorrow, dueHasTime: true });
        AppController.selectedDate = new Date(tomorrow.getFullYear(), tomorrow.getMonth(), tomorrow.getDate());
        const v = tc.today();
        const facts = findChild(v, "today-facts").text;
        const n = v.dayData.facts.dueToday;
        verify(n >= 1);
        verify(facts.indexOf(I18n.count(n, "today.n.dueTomorrow")) >= 0, "browsing tomorrow says due tomorrow: " + facts);
        verify(facts.indexOf(I18n.count(n, "today.n.due")) < 0 && facts.indexOf(I18n.count(n, "today.n.dueShort")) < 0, facts);
        compare(v._dueWord(tomorrow), I18n.t("quick.day.tomorrow"));
        const past = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 2);
        verify(v._dueWord(past) !== I18n.t("quick.day.tomorrow"));
        compare(v._dueWord(past), I18n.t("today.dueWasOn").arg(I18n.fmtDate(past, "dayMonth")));
    }

    // A2-33, A3-20: focus time is not counted as a meeting and is named as
    // its editor names it; a meeting's type is the editor's word.
    function test_focus_is_not_a_meeting_and_types_match_the_editor() {
        const day = tc.probeDay();
        tc.addEvent("focus probe", day, 10, 11, { type: "focus" });
        tc.addEvent("sync probe", day, 10, 11, { type: "sync" });
        AppController.selectedDate = day;
        const v = tc.today();
        const facts = findChild(v, "today-facts").text;
        verify(facts.indexOf(I18n.count(1, "today.n.meetings")) >= 0, facts);
        const blocks = v.dayData.blocks;
        const focus = blocks.filter(b => b.title === "focus probe")[0];
        const sync = blocks.filter(b => b.title === "sync probe")[0];
        verify(v._sub("meeting", focus).indexOf(I18n.t("event.type.focus")) >= 0);
        verify(v._sub("meeting", sync).indexOf(I18n.t("event.type.sync")) >= 0);
    }

    // A6-4: a meeting kept in another zone says its hour there.
    function test_a_zoned_meeting_says_its_own_hour() {
        const v = tc.today();
        const sub = v._sub("meeting", { eventType: "none", srcTz: "America/New_York", srcStart: 19, start: 2, end: 2.25 });
        verify(sub.indexOf(Theme.fmtHour(19) + " New York") >= 0, sub);
    }

    // A6-4 (verify): Today opens a single meeting as the week does, from
    // its occurrence, which alone carries the zone it is kept in.
    function test_today_opens_a_single_meeting_as_the_week_does() {
        const day = tc.probeDay();
        const id = tc.addEvent("single meeting probe", day, 15, 16);
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        const win = comp.createObject(null);
        try {
            const o = win._occurrenceOf(id, Qt.formatDate(day, "yyyy-MM-dd"));
            verify(o, "the occurrence of a meeting that does not repeat");
            compare(o.id, id);
            verify(o.srcTz !== undefined, "the zone fields come with it");
            win.openEvent(id, Qt.formatDate(day, "yyyy-MM-dd"));
            const ed = findChild(win.contentItem, "event-zone");
            verify(ed !== null);
            compare(ed.text, I18n.t("event.zone.local"), "a local meeting says it is on local time (A6-7)");
        } finally {
            win.destroy();
        }
    }

    // A3-20 (verify): a meeting titled as its type does not say it twice.
    function test_a_title_that_is_its_type_is_not_repeated() {
        const day = tc.probeDay();
        const word = I18n.t("event.type.sync");
        tc.addEvent(word, day, 10, 11, { type: "sync" });
        AppController.selectedDate = day;
        const v = tc.today();
        const b = v.dayData.blocks.filter(x => x.title === word)[0];
        verify(b);
        const sub = v._sub("meeting", b);
        verify(sub.toLowerCase().indexOf(word.toLowerCase()) < 0, sub);
        // F3-EYES-1: nor its storage id, nor a task's "planned by you".
        verify(sub.indexOf(b.id) < 0, sub);
        verify(sub.indexOf(I18n.t("today.plannedByYou")) < 0, sub);
        // The same for a meeting with no type titled "Meeting", plain or not.
        const kind = I18n.t("event.kind.meeting");
        tc.addEvent(kind, day, 12, 13);
        const v2 = tc.today();
        const m = v2.dayData.blocks.filter(x => x.title === kind)[0];
        verify(m);
        const was = Style.chipFill ? "bold" : "quiet";
        try {
            for (const look of ["bold", "quiet"]) {
                Style.apply(look);
                const s2 = v2._sub("meeting", m);
                verify(s2.indexOf(m.id) < 0, look + ": " + s2);
                verify(s2.indexOf(I18n.t("today.plannedByYou")) < 0, look + ": " + s2);
            }
        } finally {
            Style.apply(was);
        }
        // A task still says its id.
        verify(v2._sub("task", { id: "APP-1", start: 9, end: 10 }).indexOf("APP-1") >= 0);
    }

    // A2-10 (verify): "N more above" has a band of its own, never over the
    // first visible row's title.
    function test_more_above_does_not_cover_a_row() {
        const day = tc.probeDay();
        for (let i = 0; i < 30; i++) tc.addTask("above probe " + i, { scheduledAt: day });
        AppController.selectedDate = day;
        const v = tc.today();
        const list = findChild(v, "today-day");
        tryVerify(() => list.contentHeight > list.height, 2000, "the day scrolls");
        list.contentY = list.originY + 6 * Theme.px(40);
        const cue = findChild(v, "today-more-above");
        tryVerify(() => v.hiddenAbove > 0 && cue.visible, 1000);
        wait(50);
        const cueBottom = cue.mapToItem(v, 0, cue.height).y;
        const listTop = list.mapToItem(v, 0, 0).y;
        verify(cueBottom <= listTop + 0.5, "cue " + cueBottom + " over the rows from " + listTop);
    }

    // A6-17: a multi-day all-day block says which days and which of them.
    function test_a_multi_day_block_says_its_span() {
        const day = tc.probeDay();
        const end = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 3);
        tc.addEvent("conference probe", day, 0, 24, { allDay: true, endDate: end });
        AppController.selectedDate = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1);
        const v = tc.today();
        const b = v.dayData.allDay.filter(x => x.title === "conference probe")[0];
        verify(b);
        verify(v._sub("allday", b).indexOf(I18n.t("today.dayOfSpan").arg(2).arg(4)) >= 0, v._sub("allday", b));
    }

    // A2-26, A6-14, A3-22: the time gutter holds "без времени" whole.
    function test_the_time_gutter_fits_its_words() {
        const v = tc.today();
        const tm = Qt.createQmlObject('import QtQuick; TextMetrics {}', v);
        tm.font.family = Theme.fontUi;
        tm.font.pixelSize = Theme.fsXs;
        tm.text = I18n.t("today.noTime");
        verify(v.timeLabelW >= tm.advanceWidth, v.timeLabelW + " < " + tm.advanceWidth);
    }

    // A2-24: a plan emptied by Done still says what was done.
    function test_a_day_done_keeps_its_count() {
        const now = AppController.today;
        const id = tc.addTask("done today probe", { scheduledAt: new Date(now.getFullYear(), now.getMonth(), now.getDate()) });
        AppController.toggleDone([id]);
        AppController.selectedDate = now;
        const v = tc.today();
        const facts = findChild(v, "today-facts").text;
        verify(facts !== I18n.t("today.nothing") || (AppController.endOfDaySummary().closed || []).length === 0, facts);
    }

    // The first task is a normal cursor target. Only the explicit board
    // action switches views. Enter on the title opens the task in place.
    function test_first_undated_task_opens_here_or_on_the_board() {
        AppController.selectedDate = AppController.today;
        const id = tc.addTask("first undated", {});
        const v = tc.today();
        const here = [];
        const board = [];
        v.taskClicked.connect(key => here.push(key));
        v.taskBoardRequested.connect(key => board.push(key));
        const title = findChild(v, "today-empty-open");
        const button = findChild(v, "today-first-board");
        tryVerify(() => title.visible && button.visible);
        v.moveCursor(0, 0);
        compare(v.cursorTaskId, id);
        v.openCursor();
        compare(here.length, 1);
        compare(here[0], id);
        title.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        compare(here.length, 2);
        compare(here[1], id);
        compare(board.length, 0);
        button.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        compare(board.length, 1);
        compare(board[0], id);
        compare(here.length, 2);
    }

    // A1-2: when several tasks need dates, reach the list past the last row.
    function test_the_cursor_reaches_the_undated_link() {
        tc.addTask("undated probe", {});
        tc.addTask("another undated task", {});
        const v = tc.today();
        const items = v._items();
        compare(items[items.length - 1].kind, "undated");
        let asked = 0;
        v.undatedRequested.connect(() => asked++);
        v.moveCursor(0, 0);
        for (let i = 0; i < items.length + 2; i++) v.moveCursor(0, 1);
        compare(v.cursorKey, "undated");
        v.openCursor();
        compare(asked, 1);
    }

    // A1-10, A2-30, A3-4, A2-31: end of day fits the window, scrolls, and
    // the rows have keys; a carried row says what was done.
    function test_end_of_day_fits_and_has_row_keys() {
        const now = AppController.today;
        const ids = [];
        for (let i = 0; i < 12; i++)
            ids.push(tc.addTask("eod probe " + i, { scheduledAt: new Date(now.getFullYear(), now.getMonth(), now.getDate()) }));
        const d = createTemporaryQmlObject('import TodoCpp; EndOfDayDialog {}', host);
        d.showNow();
        tryCompare(d, "opened", true);
        wait(50);
        verify(d.height <= d.parent.height, "taller than the window: " + d.height + " > " + d.parent.height);
        const flick = findChild(d, "end-of-day-scroll");
        verify(flick.contentHeight > flick.height, "the list scrolls");
        verify(findChild(d, "end-of-day-keys").visible);
        const first = d.carryRows.findIndex(r => ids.indexOf(r.id) >= 0);
        verify(first >= 0);
        d.cursor = first;
        const id = d.carryRows[first].id;
        d.contentItem.forceActiveFocus();
        keyClick(Qt.Key_T);
        verify(d.carried[id] === "tomorrow", "t carried the row under the cursor");
        const t = AppController.taskById(id);
        const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
        compare(new Date(t.scheduledAt).getDate(), tomorrow.getDate());
        // j walks the rows and keeps the current one on the screen.
        d.cursor = 0;
        for (let i = 0; i < d.carryRows.length; i++) keyClick(Qt.Key_J);
        compare(d.cursor, d.carryRows.length - 1);
        verify(flick.contentY > 0, "scrolled to the last row");
        // Enter on a pill Tab reached is that pill, not the cursor row's
        // task opened (B3 verify).
        let opened = 0;
        d.taskActivated.connect(() => opened++);
        d.cursor = 0;
        const other = d.carryRows.findIndex((r, i) => i > 0 && ids.indexOf(r.id) >= 0 && d.carried[r.id] === undefined);
        verify(other > 0);
        const otherId = d.carryRows[other].id;
        findChild(d.contentItem, "end-of-day-select-" + otherId).activated();
        compare(d.cursor, other);
        const pills = [];
        const walk = (it) => {
            if (!it) return;
            if (it.objectName === "end-of-day-carry-tomorrow") pills.push(it);
            for (let i = 0; i < (it.children || []).length; i++) walk(it.children[i]);
        };
        walk(d.contentItem);
        compare(pills.filter(p => p.visible).length, 1, "only the selected row offers actions");
        const pill = pills.filter(p => p.parent && p.parent.objectName === "end-of-day-carry-" + otherId)[0];
        verify(pill, pills.length + " pills");
        pill.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(opened, 0, "no task opened");
        verify(d.opened, "the dialog stays");
        compare(d.carried[otherId], "tomorrow");
        d.close();
    }

    // A2-29: the recap opened on the first day of a week, or on a week with
    // nothing closed yet, shows the week that ended.
    function test_recap_opens_on_the_week_that_ended() {
        const r = createTemporaryQmlObject('import TodoCpp; WeeklyRecapDialog {}', host);
        const far = tc.probeDay();   // nothing closed that week
        const d = r.startDay(far, false);
        compare(Math.round((far - d) / 86400000), 7);
        const prev = findChild(r, "weekly-recap-prev");
        const next = findChild(r, "weekly-recap-next");
        verify(prev && prev.actionHint.includes("["));
        verify(next && next.actionHint.includes("]"));
        r.open();
        tryCompare(r, "opened", true);
        const start = new Date(r.weekDay);
        keyClick(Qt.Key_BracketLeft);
        tryVerify(() => Math.round((start - r.weekDay) / 86400000) === 7);
        keyClick(Qt.Key_BracketRight);
        tryVerify(() => r.weekKey(r.weekDay) === r.weekKey(start));
        r.close();
    }

    // A1-7, A2-12, A6-10, EYES-1, A6-9: four overlapping things in a narrow
    // day do not cascade into slivers; what does not fit is "+N".
    function test_quarter_hour_titles_share_the_grid_with_reminders_but_not_the_lane() {
        failOnWarning(/Binding loop detected/);
        const day = tc.probeDay();
        const at = new Date(day); at.setHours(14, 0);
        const task = tc.addTask("Short task", { scheduledAt: at, scheduledHasTime: true, estimateMinutes: 15 });
        const bell = tc.addTask("Check alerts", { reminder: true, remindAt: at });
        const meeting = tc.addEvent("Check-in", day, 14.25, 14.5);
        AppController.selectedDate = day;
        const grid = createTemporaryQmlObject('import TodoCpp; WeekView { width: 750; height: 465; chrome: false; zoom: "day" }', host);
        tryVerify(() => grid.flatBlocks.some(b => b.id === task)
                      && grid.flatReminders.some(r => r.id === bell)
                      && grid.flatEvents.some(e => e.id === meeting));
        const block = grid.flatBlocks.find(b => b.id === task);
        const alarm = grid.flatReminders.find(r => r.id === bell);
        const event = grid.flatEvents.find(e => e.id === meeting);
        compare(block.end - block.start, 0.25, "display height never extends work time");
        const item = findChild(grid, "week-taskblock-" + task);
        const title = findChild(item, "week-taskblock-title");
        verify(item.height >= title.implicitHeight, "complete line");
        verify(item.height - 2 * item.grip >= Theme.px(12), "can open, not only resize");
        verify(grid.overlaps[block.key].col !== grid.overlaps[event.key].col);
        verify(grid.overlaps[block.key].col !== grid.overlaps[alarm.key].col);
        const index = grid._dayItems(0).findIndex(i => i.id === bell);
        verify(index >= 0);
        grid._place(0, index);
        let opened = "";
        grid.taskClicked.connect(id => opened = id);
        grid.openCursor();
        compare(opened, bell);
        verify(!grid.resizeCursor(1));
        compare(grid.cursorTaskId, "");
    }

    function test_day_overflow_opens_the_remaining_tasks_without_reselecting_the_same_day() {
        const day = tc.probeDay();
        for (let i = 0; i < 7; ++i)
            tc.addTask("Deadline " + i + " for a long project name", { dueAt: day, dueHasTime: false, scheduledAt: null });
        AppController.selectedDate = day;
        const grid = createTemporaryQmlObject('import TodoCpp; WeekView { width: 550; height: 370; chrome: false; zoom: "day" }', host);
        tryVerify(() => grid.days.length && grid.days[0].tasks.length === 7);
        const more = findChild(grid, "week-due-more-0");
        verify(!!more);
        verify(!findChild(grid, "week-more-menu"));
        tryVerify(() => more.visible && more.width > 0);
        const pos = more.mapToItem(grid, more.width, more.height);
        verify(pos.x <= grid.width + 1 && pos.y < grid.height);
        mouseClick(more);
        const menu = findChild(grid, "week-more-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        compare(menu.rows.length, 7 - grid.visibleChipCount);
        compare(menu.rows[0].id, grid.days[0].tasks[grid.visibleChipCount].id);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        tryCompare(grid, "cardMenuOpen", false);
        compare(menu.rows.length, 0);
    }

    function test_month_reminder_has_own_cursor_and_does_not_move_the_plan() {
        const at = tc.probeDay();
        at.setHours(14, 30);
        const id = tc.addTask("Check alerts", { reminder: true, remindAt: at, dueAt: at, dueHasTime: true });
        AppController.selectedDate = at;
        const grid = createTemporaryQmlObject('import TodoCpp; MonthView { width: 900; height: 660 }', host);
        const rows = grid._cellItems(grid._selCell);
        const index = rows.findIndex(it => it.kind === "reminder" && it.id === id);
        verify(index >= 0);
        grid._placeIdx(index);
        compare(grid.cursorTaskId, "");
        verify(!grid.moveKeyTaskByDays(1));
        verify(!grid.moveKeyTaskByTime(1));
        let opened = "";
        grid.taskClicked.connect(taskId => opened = taskId);
        grid.openCursor();
        compare(opened, id);
        compare(AppController.taskById(id).dueAt.getTime(), at.getTime());
    }

    function test_only_all_day_events_keep_a_scrollable_grid_and_a_keyboard_target() {
        const day = tc.probeDay();
        for (let i = 0; i < 10; ++i)
            tc.addEvent("Day " + i, day, 0, 24, {allDay:true});
        AppController.selectedDate = day;
        const grid = createTemporaryQmlObject('import TodoCpp; WeekView { width: 650; height: 390; chrome: false; zoom: "day" }', host);
        const strip = findChild(grid, "allday-strip");
        tryVerify(() => strip.visible && grid.strip.rows >= 10);
        verify(!grid.weekEmpty);
        verify(strip.height < grid.height / 3);
        verify(strip.contentHeight > strip.height);
        const list = grid._dayItems(0);
        grid._place(0, list.length - 1);
        verify(strip.contentY > 0);
        let shown = "";
        grid.eventClicked.connect((id, occ) => shown = id);
        grid.openCursor();
        compare(shown, list[list.length - 1].id);
        verify(!grid.resizeCursor(-1));
    }

    function test_week_folds_lanes_that_do_not_fit() {
        const day = tc.probeDay();
        tc.addEvent("Standup", day, 9, 9.5);
        tc.addEvent("Design review", day, 9, 10);
        tc.addEvent("1:1 Ana", day, 9.25, 9.75);
        tc.addEvent("Ops sync", day, 9.5, 11);
        AppController.selectedDate = day;
        const holder = createTemporaryQmlObject('import QtQuick; Item { width: 900; height: 600 }', host);
        const wv = createTemporaryQmlObject('import TodoCpp; WeekView { anchors.fill: parent }', holder);
        wait(50);
        verify(wv.laneFit < 4, "the probe day is narrow: fit " + wv.laneFit);
        const folds = wv.foldChips.filter(f => wv.isSameDay(wv.days[f.dayIndex].date, day));
        compare(folds.length, 1, JSON.stringify(wv.foldChips));
        const lanes = 4 - folds[0].n;
        compare(lanes, Math.min(wv.laneFit, 3));
        const di = folds[0].dayIndex;
        verify(findChild(wv, "week-fold-" + di) !== null, "+N chip drawn");
    }

    // F2-REG-2/3/4, F3-EYES-8: at 100-150% two lanes stand side by side,
    // none narrower than six letters and an ellipsis; the tray gives way
    // to them; a task title is never cut through a word.
    TextMetrics { id: sixLetters; text: "oooooo…" }
    FontMetrics { id: titleFm }
    function test_week_lanes_keep_six_letters() {
        const saved = AppController.appSettingsJson;
        const day = tc.probeDay();
        tc.addEvent("Standup", day, 9, 9.5);
        tc.addEvent("Design review", day, 9, 10);
        tc.addEvent("1:1 Ana", day, 9.25, 9.75);
        tc.addEvent("Ops sync", day, 9.5, 11);
        tc.addEvent("Синхронизация", day, 14, 15);
        tc.addTask("Обновить pydantic до v2 и прогнать", { scheduledAt: new Date(day.getFullYear(), day.getMonth(), day.getDate(), 14, 0), hasTime: true, estimateMinutes: 60 });
        tc.addTask("tray probe undated");
        AppController.selectedDate = day;
        try {
            // The calendar's width in a 1280-1312px window: the sidebar
            // folds to icons at 150%.
            // The third value: the tray must stay. Those are the calendar's
            // widths in 1280x720 @100/110/125% and 1440x900 @125/150% windows
            // (the sidebar folds to icons from 125%). 1366x768 @150% (1300) is
            // checked by the rules only: whether 90px are left there depends on
            // the platform's font, so the tray may give way on Linux and macOS.
            for (const c of [[1, 1050], [1.1, 1083], [1.25, 1083], [1.5, 1200],
                             [1, 1072, true], [1.1, 1051, true], [1.25, 1218, true],
                             [1.25, 1180, true], [1.5, 1374, true], [1.5, 1300]]) {
                const o = JSON.parse(saved || "{}");
                o.appearance = Object.assign({}, o.appearance || {}, { uiScale: c[0] });
                AppController.appSettingsJson = JSON.stringify(o);
                const holder = createTemporaryQmlObject('import QtQuick; Item { width: ' + c[1] + '; height: 700 }', host);
                const cv = createTemporaryQmlObject('import TodoCpp; CalendarView { anchors.fill: parent; zoom: "week" }', holder);
                cv.setTrayOpen(true);
                tryVerify(() => cv.calendarView && cv.calendarView.days.length === 7, 2000);
                const wv = cv.calendarView;
                wait(50);
                const tag = "scale " + c[0] + " width " + c[1] + ": ";
                sixLetters.font.family = Theme.fontUi;
                sixLetters.font.pixelSize = Theme.fsBlock;
                sixLetters.font.weight = Theme.fwHeading;
                verify(wv.minLaneW >= Math.ceil(sixLetters.advanceWidth), tag + wv.minLaneW);
                verify(wv.laneFit >= 2, tag + "two lanes side by side, fit " + wv.laneFit + " avail " + wv.laneAvail);
                verify(wv.laneAvail / wv.laneFit >= wv.minLaneW - 1e-9, tag + "no lane under the minimum");
                if (cv.trayW >= Theme.px(180)) verify(cv.trayW <= Theme.px(260), tag + cv.trayW);
                // The tray narrows rather than leave: its F6 stop and S stay
                // at these ordinary sizes (the first cut hid it under 180px).
                const trayItem = findChild(cv, "undated-tray");
                verify(trayItem, tag + "tray");
                verify(trayItem.visible, tag + "the tray is accessible even on a narrow grid");
                if (c[2]) verify(!cv.trayBelow, tag + "tray stays beside the grid, " + cv.trayW);
                compare(trayItem.compact, cv.trayBelow || cv.trayW < Theme.px(180), tag + "compact under 180px");
                // Every title drawn shows at least six letters' room.
                const titles = [];
                (function walk(it) {
                    if (!it) return;
                    if (it.objectName === "week-event-title" || it.objectName === "week-taskblock-title") titles.push(it);
                    for (const k of it.children || []) walk(k);
                })(wv);
                verify(titles.length >= 3, tag + titles.length);
                for (const t of titles) {
                    let b = t;
                    while (b && b._lane === undefined) b = b.parent;
                    if (!b || !b.visible) continue;
                    verify(t.width >= Math.ceil(sixLetters.advanceWidth) - 1, tag + t.text + " gets " + t.width);
                    // A word wider than the title is never wrapped through.
                    if (t.timeInline) {
                    const y = t.mapToItem(b, 0, 0).y;
                    verify(t.lineCount <= 2 && y >= 0 && y + t.height <= b.height + 0.5, tag + "partial clock line");
                }
                titleFm.font = t.font;
                    if (!wv.wordsFit(t.text, titleFm, t.width)) {
                        compare(t.wrapMode, Text.NoWrap, tag + t.text);
                        compare(t.elide, Text.ElideRight, tag + t.text);
                    }
                }
                holder.destroy();
                wait(20);
            }
        } finally {
            AppController.appSettingsJson = saved;
        }
        // The word check itself.
        titleFm.font.pixelSize = 12;
        verify(wv_wordsFit("a b", 200));
        verify(!wv_wordsFit("Обновить", 10));
    }
    function wv_wordsFit(text, w) {
        const wv = createTemporaryQmlObject('import TodoCpp; WeekView { width: 400; height: 300 }', host);
        const r = wv.wordsFit(text, titleFm, w);
        wv.destroy();
        return r;
    }

    // A2-13, A6-8: what is above the hours on screen has a chip that says so.
    function test_week_says_what_is_above_the_grid() {
        const day = tc.probeDay();
        tc.addEvent("early sync probe", day, 7, 8);
        AppController.selectedDate = day;
        const holder = createTemporaryQmlObject('import QtQuick; Item { width: 1200; height: 600 }', host);
        const wv = createTemporaryQmlObject('import TodoCpp; WeekView { anchors.fill: parent }', holder);
        const flick = findChild(wv, "week-hour-scroll").contentItem;
        const start = wv.workStart - wv.hoursStart;
        // A quiet midnight opens on work. A call in progress, an early
        // standup or a lone late deployment must still be discoverable.
        compare(wv.workdayFirstHour(0, 10, 1, []), start);
        compare(wv.workdayFirstHour(0, 10, 1, [{dayIndex:1, start:0, end:1}]), 0);
        compare(wv.workdayFirstHour(0, 10, 1, [{dayIndex:1, hour:0.5}]), 0);
        compare(wv.workdayFirstHour(0, 10, 1, [{dayIndex:0, start:7, end:8}, {dayIndex:1, start:11, end:12}]), 7);
        compare(wv.workdayFirstHour(0, 8, -1, [{dayIndex:0, start:21.5, end:22}]), 21);
        compare(wv.workdayFirstHour(14, 12, 1, []), Math.max(0, start));
        const first = wv.workdayFirstHour(17.5, 5, 1, []);
        verify(first <= 17.5 && first + 5 >= 18, "late work stays in view on a short screen");
        compare(wv.workdayFirstHour(17.5, 5, -1, []), start);
        tryVerify(() => wv.scrollToWorkday(), 2000, "the grid is laid out");
        wait(100);   // the opening scroll has stopped trying
        flick.contentY = 9 * wv.hourH;
        const chip = findChild(wv, "week-more-earlier");
        tryVerify(() => chip.visible, 1000);
        verify(chip.items.some(x => x.title === "early sync probe"));
    }

    function test_shared_meeting_and_earlier_focus_never_hide_separate_time_for_work() {
        const day = tc.probeDay();
        AppController.selectedDate = day;
        const start = new Date(day);
        start.setHours(15, 0);
        const id = addTask("implementation", {scheduledAt:start, scheduledHasTime:true});
        addEvent("call", day, 9, 10, {taskId:id});
        addEvent("earlier work", day, 11, 12, {taskId:id, type:"focus"});
        addEvent("shared", day, 15, 16, {taskId:id, type:"focus", profileId:""});
        const week = createTemporaryQmlObject('import TodoCpp; WeekView { anchors.fill: parent; zoom: "day" }', host);
        tryVerify(() => week.days.length && week.days[0].blocks.some(row => row.id === id && row.start === 15));
        addEvent("actual reservation", day, 15, 16, {taskId:id, type:"focus"});
        tryVerify(() => !week.days[0].blocks.some(row => row.id === id));
    }

    // A7-14: the empty day zoom says "this day", not "this week".
    function test_empty_day_zoom_says_day() {
        const saved = AppController.appSettingsJson;
        const lens = AppController.currentView;
        try {
            const wv = createTemporaryQmlObject('import TodoCpp; WeekView { anchors.fill: parent; zoom: "day" }', host);
            AppController.selectedDate = tc.probeDay();
            const e = findChild(wv, "week-empty");
            if (e.visible) compare(e.title, I18n.t("day.empty.title"));
            wv.destroy();
        } finally {
            AppController.appSettingsJson = saved;
            AppController.currentView = lens;
        }
    }
}
