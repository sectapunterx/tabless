// Today (APP-260): the day by the hours, facts with only the non-zero parts,
// plurals through I18n, the side sections hidden when empty.
import QtQuick
import QtQuick.Shapes
import QtTest
import TodoCpp
import "../../qml/DayPlanRows.js" as DayPlanRows

TestCase {
    id: tc
    name: "TodayView"
    when: windowShown
    visible: true
    // Wider than the small layout (Theme.compactWindowWidth).
    width: 1500
    height: 800

    Item { id: host; anchors.fill: parent }
    property var tasks: []
    property var events: []
    property date savedDate
    function initTestCase() {
        tc.savedDate = AppController.selectedDate;
        // A fresh test profile is the first run (FirstRunHero); these tests
        // look at the day itself.
        AppController.markWelcomeSeen();
    }
    function cleanup() {
        for (const id of tc.tasks) AppController.deleteTask(id);
        for (const id of tc.events) AppController.deleteEvent(id);
        tc.tasks = []; tc.events = [];
        AppController.clearPendingUndo();
        AppController.selectedDate = tc.savedDate;
    }
    // A Wednesday a year ahead: nothing of the demo on it.
    function probeDay() {
        const d = new Date(); d.setFullYear(d.getFullYear() + 1); d.setHours(0, 0, 0, 0);
        while (d.getDay() !== 3) d.setDate(d.getDate() + 1);
        return d;
    }

    function test_plurals() {
        if (I18n.lang === "ru") {
            compare(I18n.count(1, "today.n.meetings"), "1 встреча");
            compare(I18n.count(3, "today.n.meetings"), "3 встречи");
            compare(I18n.count(5, "today.n.meetings"), "5 встреч");
            compare(I18n.count(11, "today.n.meetings"), "11 встреч");
            compare(I18n.count(21, "today.n.meetings"), "21 встреча");
        } else {
            compare(I18n.count(1, "today.n.meetings"), "1 meeting");
            compare(I18n.count(2, "today.n.meetings"), "2 meetings");
        }
    }

    function test_header_keeps_navigation_and_groups_tools() {
        AppController.selectedDate = AppController.today;
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1400; height: 800 }', host);
        const note = findChild(v, "today-daily-note");
        const more = findChild(v, "today-more");
        const menu = findChild(v, "today-more-menu");
        verify(more.visible);
        if (!v.stacked) verify(note.visible);
        verify(!menu.opened);
        let week = 0, year = 0, daily = 0;
        v.recapRequested.connect(() => week++);
        v.retroRequested.connect(() => year++);
        v.dailyNoteRequested.connect(() => daily++);
        more.clicked();
        tryCompare(menu, "opened", true);
        verify(findChild(menu, "today-standup-btn").visible);
        verify(findChild(menu, "today-eod-btn").visible);
        compare(findChild(menu, "today-daily-note-item").visible, v.stacked);
        findChild(menu, "today-weekly-recap-btn").triggered();
        compare(week, 1);
        if (AppController.devTools.retrospective !== false) {
            findChild(menu, "today-retro-btn").triggered();
            compare(year, 1);
        }
        menu.close();
        tryCompare(menu, "visible", false);
        v.width = 420;
        tryCompare(note, "visible", false);
        waitForRendering(more, 200);
        verify(more.visible);
        more.clicked();
        tryCompare(menu, "opened", true);
        const noteItem = findChild(menu, "today-daily-note-item");
        verify(noteItem.visible);
        noteItem.triggered();
        compare(daily, 1);
        menu.close();
        tryCompare(menu, "opened", false);
        for (const name of ["today-date", "today-prev", "today-next"])
            verify(findChild(v, name).visible, name);
        findChild(v, "today-next").activated();
        verify(!v.isToday);
        verify(findChild(v, "today-back").visible);
        findChild(v, "today-prev").activated();
        verify(v.isToday);
    }

    function test_short_opening_can_reserve_part_of_a_large_estimate() {
        const day = probeDay();
        AppController.selectedDate = day;
        const draft = AppController.newTaskDraft("todo");
        draft.title = "Block only the opening";
        draft.priority = "P0";
        draft.scheduledAt = day;
        draft.scheduledHasTime = false;
        draft.estimateMinutes = 90;
        verify(AppController.saveTask(draft));
        tc.tasks.push(draft.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1400; height: 800 }', host);
        v.openFreeSlotMenu(findChild(v, "today-more"), 10, 10.5);
        const menu = findChild(v, "today-free-menu");
        tryCompare(menu, "opened", true);
        const index = menu.result.rows.findIndex(row => row.id === draft.id);
        verify(index >= 0);
        const choice = menu.result.rows[index];
        compare(menu.slotLabel(choice), I18n.t("today.free.part").arg(I18n.fmtMinutes(30)).arg(I18n.fmtMinutes(90)));
        menu.selectAt(index);
        const saved = AppController.taskById(draft.id);
        compare(saved.blockMinutes, 30);
        compare(saved.estimateMinutes, 90);
        compare(saved.scheduledAt.getHours(), 10);
        AppController.undo();
        verify(!AppController.taskById(draft.id).scheduledHasTime);
    }

    function test_missed_plan_keeps_its_date_until_explicitly_carried() {
        const today = AppController.today;
        AppController.selectedDate = today;
        const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1, 16, 0);
        const d = AppController.newTaskDraft("todo");
        d.title = "Missed deployment";
        d.scheduledAt = yesterday;
        d.scheduledHasTime = true;
        d.estimateMinutes = 90;
        verify(AppController.saveTask(d));
        tc.tasks.push(d.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const missed = v.unfinished.find(b => b.id === d.id);
        verify(!!missed);
        compare(AppController.taskById(d.id).scheduledAt.getTime(), yesterday.getTime());
        verify(!v.dayData.overdue.some(b => b.id === d.id));
        v.planToday(missed);
        tryVerify(() => !v.unfinished.some(b => b.id === d.id));
        verify(v.dayData.dayOnly.some(b => b.id === d.id));
        compare(AppController.taskById(d.id).estimateMinutes, 90);
        AppController.undo();
        tryVerify(() => v.unfinished.some(b => b.id === d.id));
        compare(AppController.taskById(d.id).scheduledAt.getTime(), yesterday.getTime());
    }

    function test_all_day_has_a_fact_even_when_the_clock_is_empty() {
        AppController.selectedDate = tc.probeDay();
        const d = AppController.newEventDraft(10, AppController.selectedDate);
        d.title = "Migration day";
        d.allDay = true;
        AppController.saveEvent(d);
        tc.events.push(d.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        compare(findChild(v, "today-facts").text, I18n.count(1, "today.n.allDay"));
    }

    function test_overlap_titles_follow_day_order_and_not_ticket_identity() {
        const day = tc.probeDay();
        for (const [title, hour, minute, estimate] of [["deploy", 9, 0, 90], ["first", 9, 15, 60],
                                                     ["second", 9, 15, 60], ["task", 10, 0, 45], ["next", 10, 15, 45]]) {
            const d = AppController.newTaskDraft("todo");
            d._isNew = true;
            d.title = title;
            d.scheduledAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), hour, minute);
            d.scheduledHasTime = true;
            d.estimateMinutes = estimate;
            AppController.saveTask(d);
            tc.tasks.push(d.id);
        }
        const blocks = AppController.todayData(day, false).blocks;
        compare(blocks.length, 5);
        // Equal starts and durations keep the order of the loaded profile.
        const first = blocks[1].title, second = blocks[2].title;
        compare(DayPlanRows.overlapTitles(blocks[0], blocks), [first, second, "task", "next"]);
        compare(DayPlanRows.overlapTitles(blocks[1], blocks), ["deploy", second, "task"]);
        compare(DayPlanRows.overlapTitles(blocks[2], blocks), ["deploy", first, "task"]);
        compare(DayPlanRows.overlapTitles(blocks[3], blocks), ["deploy", first, second, "next"]);
        compare(DayPlanRows.overlapTitles(blocks[4], blocks), ["deploy", "task"]);
        const duplicateIds = [
            {blockIndex: 0, id: "DEV-1", start: 9, end: 12, busy: true, conflict: true, title: "work"},
            {blockIndex: 1, id: "DEV-1", start: 9, end: 13, busy: true, conflict: true, title: "personal"},
            {blockIndex: 2, id: "other", start: 9, end: 10, busy: false, conflict: false, title: "optional"}
        ];
        compare(DayPlanRows.overlapTitles(duplicateIds[0], duplicateIds), ["personal"]);
    }

    function test_the_day_shows_blocks_free_time_and_facts() {
        const day = tc.probeDay();
        AppController.selectedDate = day;
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "today probe";
        d.scheduledAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 14, 0);
        d.scheduledHasTime = true;
        d.estimateMinutes = 90;
        AppController.saveTask(d);
        tc.tasks.push(d.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const kinds = v.rows.map(r => r.kind);
        verify(kinds.indexOf("task") >= 0, kinds);
        verify(kinds.indexOf("free") >= 0, "no free window: " + kinds);
        verify(kinds.indexOf("end") >= 0, "no end of the working day");
        verify(kinds.indexOf("now") < 0, "a day to come has no now line");
        const facts = findChild(v, "today-facts").text;
        compare(facts, I18n.count(1, "today.n.planned"), "only the non-zero parts");
        verify(findChild(v, "today-back").visible, "another day offers the way back");
        compare(v.dayData.load.tasks, 90);
        // a-19 (H2-Today): the free window hangs on a dashed rule.
        const rule = findChild(v, "today-free-rule");
        verify(rule !== null, "no rule beside the free window");
        compare(rule.data[0].strokeStyle, ShapePath.DashLine);
    }

    function test_clock_and_new_tasks_keep_the_plan_in_source_order() {
        AppController.selectedDate = AppController.today;
        const view = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const hour = view.nowHour;
        const tasks = [];
        for (let i = 0; i < 6; ++i) tasks.push({id: "untimed-" + i, title: "Day " + i});
        const show = withClock => {
            view._cachedDayData = {
                blocks: [], dayOnly: tasks.slice(), workday: true, workEnd: 24,
                fromHour: withClock ? 0 : hour + 0.1, toHour: 24,
                free: [{start: 0, end: 24}]
            };
            compare(view.rows.some(row => row.kind === "now"), withClock);
            compare(view.rows.filter(row => row.kind === "task").map(row => row.block.id),
                    tasks.map(task => task.id));
        };
        show(false);
        show(true);
        tasks.push({id: "new", title: "Added today"});
        show(true);
        show(false);
    }

    function test_equal_time_blocks_and_someday_reminders_keep_their_order() {
        AppController.selectedDate = AppController.today;
        const view = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const blocks = [];
        const reminders = [{id: "alarm", title: "Alarm", start: 9}];
        for (let i = 0; i < 8; ++i) {
            blocks.push({kind: "task", id: "slot-" + i, title: "Slot " + i, start: 9, end: 10});
            reminders.push({id: "later-" + i, title: "Later " + i, someday: true});
        }
        view._cachedDayData = {blocks: blocks, reminders: reminders, workday: true, workEnd: 18,
                               fromHour: 0, toHour: 24, free: [{start: 10, end: 18}]};
        const shown = view.rows.filter(row => row.kind === "task").map(row => row.block);
        compare(shown.map(b => b.id), blocks.concat(reminders).map(b => b.id));
        compare(shown.filter(b => b.somedayFirst).map(b => b.id), ["later-0"]);
        verify(!reminders[1].somedayFirst);
    }

    function test_large_plan_preserves_equal_slots_when_filling_a_gap() {
        const timed = [];
        for (let i = 0; i < 5000; ++i)
            timed.push({kind: "task", start: 10, block: {id: i}});
        DayPlanRows.addGaps(timed, [{start: 9, end: 10}], true, 9.5);
        timed.push({kind: "now", start: 9.5});
        const rows = [{kind: "allday", start: -1}];
        DayPlanRows.appendTimed(rows, timed);
        compare(rows.length, 5003);
        compare(rows.slice(0, 3).map(row => row.kind), ["allday", "now", "free"]);
        verify(rows.slice(3).every((row, i) => row.block.id === i));
    }

    function test_exact_quarter_hour_left_is_a_real_slot() {
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        AppController.selectedDate = AppController.today;
        const hour = v.nowHour;
        v._cachedDayData = {blocks: [], fromHour: 0, toHour: 24, workEnd: 24, free: [
            {start: hour - 1, end: hour + 0.25}
        ]};
        const slot = v.rows.find(r => r.kind === "free");
        verify(!!slot);
        compare(slot.start, hour);
        compare(slot.end, hour + 0.25);
        verify(v.rows.indexOf(slot) > v.rows.findIndex(r => r.kind === "now"));
    }

    function test_inline_add_drafts_follow_the_selected_day() {
        const day = tc.probeDay();
        const next = new Date(day);
        next.setDate(next.getDate() + 1);
        AppController.selectedDate = day;
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const edit = findChild(v, "today-inline-add");
        try {
            edit.forceActiveFocus();
            edit.text = "Review the schema";
            keyClick(Qt.Key_Escape);
            tryVerify(() => !edit.activeFocus);
            AppController.selectedDate = next;
            tryCompare(edit, "text", "");
            edit.text = "Roll out";
            AppController.selectedDate = day;
            tryCompare(edit, "text", "Review the schema");
            AppController.selectedDate = next;
            tryCompare(edit, "text", "Roll out");
        } finally {
            edit.text = "";
            AppController.selectedDate = day;
            edit.text = "";
        }
    }

    // R3-001: a task due today that also has a block in the day is still
    // listed under the deadlines, as the facts line counts it.
    function test_a_planned_deadline_is_still_listed() {
        const day = tc.probeDay();
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "planned and due probe";
        d.scheduledAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 11, 0);
        d.scheduledHasTime = true;
        d.dueAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 18, 0);
        d.dueHasTime = true;
        verify(AppController.saveTask(d));
        tc.tasks.push(d.id);
        const data = AppController.todayData(day, false);
        verify(data.blocks.some(b => b.id === d.id), "the task has a block in the day");
        verify(data.deadlines.some(t => t.id === d.id), "and is listed under the deadlines");
        verify(data.facts.dueToday >= 1);
    }

    function test_an_empty_day_says_so_in_one_line() {
        AppController.selectedDate = tc.probeDay();
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        compare(findChild(v, "today-facts").text, I18n.t("today.nothing"));
        // DG-010: no second "load" line under the facts.
        compare(findChild(v, "today-load"), null);
    }

    // Dogfood 2026-10-22: "Nothing planned" over a reminder at 01:09.
    function test_reminders_count_in_the_facts() {
        const day = tc.probeDay();
        AppController.selectedDate = day;
        const r = AppController.reminderDraft("напомни мне todayfacts probe", new Date(), "none");
        r.remindAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 1, 9);
        verify(AppController.saveTask(r));
        tc.tasks.push(r.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        compare((v.dayData.reminders || []).length, 1, "the reminder is not on its day");
        compare(findChild(v, "today-facts").text, I18n.count(1, "today.n.reminders"));
        if (I18n.lang === "ru") {
            compare(I18n.count(1, "today.n.reminders"), "1 напоминание");
            compare(I18n.count(2, "today.n.reminders"), "2 напоминания");
            compare(I18n.count(5, "today.n.reminders"), "5 напоминаний");
        }
    }

    function test_move_keys_change_the_alarm_and_never_schedule_or_resize_a_task() {
        const day = tc.probeDay();
        AppController.selectedDate = day;
        const draft = AppController.reminderDraft("напомни проверить релиз", new Date(), "none");
        const when = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 16, 20);
        draft.remindAt = when;
        verify(AppController.saveTask(draft));
        tc.tasks.push(draft.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const index = v._items().findIndex(it => it.id === draft.id && it.block.reminder);
        verify(index >= 0);
        v._placeIdx(index);
        verify(!v.resizeCursor(1));
        v.moveSelectionOrCard(1);
        const next = new Date(when.getFullYear(), when.getMonth(), when.getDate() + 1, 16, 20);
        compare(AppController.taskById(draft.id).remindAt.getTime(), next.getTime());
        tryVerify(() => v._sameDay(v.day, next));
        tryVerify(() => v._cursorItem() && v._cursorItem().block.reminder);
        verify(!v.dayData.dayOnly.some(b => b.id === draft.id));
        v.moveCursorCard(0, 1);
        compare(AppController.taskById(draft.id).remindAt.getTime(), next.getTime() + Theme.snapMinutes * 60000);
        AppController.undo();
        compare(AppController.taskById(draft.id).remindAt.getTime(), next.getTime());
        AppController.undo();
        compare(AppController.taskById(draft.id).remindAt.getTime(), when.getTime());
    }

    function test_an_untimed_reminder_asks_for_an_hour_and_escape_does_not_change_it() {
        AppController.selectedDate = AppController.today;
        const draft = AppController.reminderDraft("напомни уточнить версию", new Date(), "none");
        delete draft.remindAt;
        verify(AppController.saveTask(draft));
        tc.tasks.push(draft.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const index = v._items().findIndex(it => it.id === draft.id && it.block.reminder);
        verify(index >= 0);
        v._placeIdx(index);
        v.moveSelectionOrCard(1);
        const picker = findChild(v, "today-reminder-picker");
        tryVerify(() => picker.opened);
        verify(picker.requireTime);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !picker.opened);
        verify(v._cursorItem().block.someday);
        v.moveSelectionOrCard(1);
        tryVerify(() => picker.opened);
        const chosen = picker.selected;
        picker._pickHour(14);
        const saved = AppController.taskById(draft.id);
        verify(v._sameDay(saved.remindAt, chosen));
        compare(saved.remindAt.getHours(), 14);
        verify(!saved.scheduledHasTime);
    }

    // "Кому написать" stays with nobody on it, and its "+" asks for a
    // new person: Today was a dead end for adding someone.
    function test_people_block_offers_add_even_when_empty() {
        AppController.selectedDate = tc.probeDay();
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
        const add = findChild(v, "today-person-add");
        verify(add !== null);
        if (v.people.length === 0) verify(findChild(v, "today-people").visible, "the block hides when nobody is on it");
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "personAddRequested" }', host);
        spy.target = v;
        v.personAddRequested();
        compare(spy.count, 1);
    }

    function test_today_contact_menu_is_created_only_for_the_focused_person() {
        const person = AppController.newPersonDraft();
        person.name = "Today keyboard contact";
        person.id = AppController.suggestPersonId(person.name);
        person.question = "Can we release?";
        verify(AppController.savePerson(person));
        try {
            const view = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            view._cachedDayData = Object.assign({}, view.dayData, { people: [AppController.personById(person.id)] });
            findChild(view, "today-people").open = true;
            const link = findChild(view, "today-person-open");
            verify(!!link);
            link.forceActiveFocus();
            tryVerify(() => link.activeFocus);
            verify(!findChild(view, "person-menu"));
            compare(view.meetingMenu.popup, null);
            keyClick(Qt.Key_F10, Qt.ShiftModifier);
            const menu = findChild(view, "person-menu");
            verify(!!menu);
            tryCompare(menu, "opened", true);
            compare(menu.person.id, person.id);
            compare(view.meetingMenu.popup, null);
            verify(view.cardMenuOpen);
            keyClick(Qt.Key_Escape);
            tryCompare(view, "cardMenuOpen", false);
        } finally {
            AppController.deletePerson(person.id);
        }
    }

    function test_people_tells_me_when_i_owe_a_reply_and_preserves_literal_questions() {
        const view = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
        view._cachedDayData = Object.assign({}, view.dayData, { people: [
            { id: "anna.dev", name: "Anna", question: "review <build> & verify", replyOwed: true },
            { id: "anna.qa", name: "Anna", question: "check logs", replyOwed: true }
        ] });
        findChild(view, "today-people").open = true;
        const link = findChild(view, "today-person-open");
        verify(!!link);
        verify(link.label.includes("@anna."));
        compare(findChild(view, "today-wrote").text, I18n.t("people.answered"));
        compare(findChild(view, "today-wrote-link").text, I18n.t("people.answered"));
        if (link.label.includes("@anna.dev"))
            verify(link.parent.text.includes(view.cards ? "&lt;build&gt; &amp;" : "<build> &"));
    }

    function probeMeeting(day) {
        const ev = AppController.newEventDraft(10, day);
        ev.title = "today probe sync";
        ev.type = "sync";
        ev.end = 10.5;
        ev.date = day;
        ev.attendees = "Zoom";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
    }

    // DG-012: quiet draws plain rows with an icon and a lowercase caption,
    // bold the cards with "Встреча"; the arrows are boxed only in bold.
    function test_quiet_and_bold_draw_the_day_their_own_way() {
        const saved = AppController.appSettingsJson;
        try {
            const day = tc.probeDay();
            AppController.selectedDate = day;
            tc.probeMeeting(day);
            Style.apply("quiet");
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            verify(v.plain, "quiet is not plain");
            // a-24 (H2-Today-Calm): 36px under the header, not 16.
            const head = findChild(v, "today-header");
            const dayRows = findChild(v, "today-day");
            waitForRendering(v);
            if (!v.stacked && !findChild(v, "today-more-above").visible && !findChild(v, "today-empty").visible)
                fuzzyCompare(dayRows.mapToItem(v, 0, 0).y - head.mapToItem(v, 0, head.height).y, Theme.sp3xl + Theme.spXl, 1);
            const m = v.rows.filter(r => r.kind === "meeting")[0];
            verify(!!m, "no meeting row");
            // The type in the editor's words (A3-20): "team sync", not "meeting".
            compare(v._sub("meeting", m.block), [v._typeName(m.block, true), I18n.fmtMinutes(30), "Zoom"].join(" · "));
            compare(findChild(v, "today-prev").border.width, 0, "quiet arrows are boxed");
            Style.apply("bold");
            verify(!v.plain);
            compare(v._sub("meeting", m.block), [v._typeName(m.block, false), "Zoom"].join(" · "));
            compare(findChild(v, "today-prev").border.width, 1);
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    // DG-014: bold shows one in-progress card; the rest are lines.
    function test_one_card_for_what_is_in_progress() {
        const saved = AppController.appSettingsJson;
        try {
            Style.apply("bold");
            for (const n of ["a", "b"]) {
                const d = AppController.newTaskDraft("prog");
                d._isNew = true;
                d.title = "in progress probe " + n;
                AppController.saveTask(d);
                tc.tasks.push(d.id);
            }
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            verify(v.inProgress.length >= 2, "fewer than two in progress");
            verify(findChild(v, "today-lead").visible);
            compare(v.otherInProgress.length, v.inProgress.length - 1);
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    function test_workday_has_one_copy_of_the_current_task_and_a_live_next_step() {
        const saved = AppController.appSettingsJson;
        const day = AppController.today;
        const task = AppController.newTaskDraft("prog");
        try {
            Style.apply("bold");
            AppController.selectedDate = day;
            task._isNew = true;
            task.title = "Retry a payment";
            task.scheduledAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 11, 0);
            task.scheduledHasTime = true;
            task.dueAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 17, 0);
            task.dueHasTime = true;
            verify(AppController.saveTask(task));
            tc.tasks.push(task.id);
            AppController.addChecklistItems(task.id, "", "Compare keys\nSimulate timeout");
            AppController.startTaskTimer(task.id);
            const view = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            tryVerify(() => view.workday && !!view.leadPlan);
            compare(view.lead.id, task.id);
            compare(view.leadDeadline.id, task.id);
            verify(!view.planRows.some(r => r.block.id === task.id));
            verify(!view.agendaRows.some(r => r.kind === "task" && r.block.id === task.id));
            verify(!view.dlRows.some(r => r.kind === "task" && r.task.id === task.id));
            compare(view._items().filter(it => it.id === task.id).length, 1);
            view.moveCursor(0, 0);
            compare(view.cursorTaskId, task.id);
            compare(view._cursorItem().block.start, 11);
            const next = findChild(view, "today-lead-step");
            tryCompare(next, "text", "Compare keys");
            findChild(view, "today-lead-step-check").activated();
            tryCompare(next, "text", "Simulate timeout");
            verify(AppController.taskChecklist(task.id)[0].done);
            const opened = [];
            view.taskNoteRequested.connect((id, profile) => opened.push([id, profile]));
            findChild(view, "today-lead-note").clicked();
            compare(opened.length, 1);
            compare(opened[0][0], task.id);
            compare(opened[0][1], AppController.activeProfileId);
            // A narrower work area uses one chronological list. Switching
            // layouts must never lose a pending capture or a scheduled block.
            const input = findChild(view, "today-inline-add");
            const before = input.text;
            try {
                input.text = "Follow up on the timeout";
                view.width = Theme.px(790);
                tryCompare(view, "workday", false);
                tryVerify(() => view.agendaRows.some(r => r.kind === "task" && r.block.id === task.id));
                tryVerify(() => {
                    const edit = findChild(view, "today-inline-add");
                    return edit && edit.visible && edit.text === "Follow up on the timeout";
                });
            } finally {
                const restored = findChild(view, "today-inline-add");
                if (restored) restored.text = before;
            }
        } finally {
            AppController.stopTaskTimer(task.id);
            AppController.appSettingsJson = saved;
        }
    }

    function test_workday_inbox_filters_by_owner_and_state_without_opening_stale_items() {
        const saved = AppController.appSettingsJson;
        try {
            Style.apply("bold");
            AppController.selectedDate = AppController.today;
            const task = AppController.newTaskDraft("prog");
            task.title = "Payment retry";
            verify(AppController.saveTask(task));
            tc.tasks.push(task.id);
            const view = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1200; height: 630 }', host);
            const entry = { id: "inbox-probe", revision: "missing", profile: AppController.activeProfileId,
                kind: "thread", title: "Check retries", taskId: task.id };
            view.inboxEvents = [ Object.assign({}, entry, { id: "foreign", profile: "other-profile" }),
                Object.assign({}, entry, { id: "later", later: true }),
                Object.assign({}, entry, { id: "read", read: true }),
                Object.assign({}, entry, { id: "closed", closed: true }),
                entry, Object.assign({}, entry, { id: "pipeline", kind: "ci", state: "failed" }),
                Object.assign({}, entry, { id: "third" }) ];
            tryVerify(() => view.dayInbox.length === 2);
            compare(view.dayInbox[0].id, entry.id);
            compare(view.dayInbox[1].id, "pipeline");
            let inbox = 0, opened = 0;
            view.inboxRequested.connect(() => inbox++);
            view.inboxEntryRequested.connect(() => opened++);
            view.openDayEntry(view.inboxEvents[0]);
            compare(inbox, 0);
            view.openDayEntry(view.dayInbox[0]);
            compare(opened, 0);
            compare(inbox, 1);
            view.activeView = false;
            compare(view.dayInbox.length, 0);
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    // a-18 (H2-Today): the in-progress card reads ID · PR · CI · timer; the
    // branch name is never on it, PR or not (no branch on cards).
    function test_the_lead_card_never_names_the_branch() {
        const saved = AppController.appSettingsJson;
        try {
            Style.apply("bold");
            const d = AppController.newTaskDraft("prog");
            d._isNew = true;
            d.title = "branch probe";
            d.branch = "fix/branch-probe-a18";
            AppController.saveTask(d);
            tc.tasks.push(d.id);
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            const lead = findChild(v, "today-lead");
            verify(lead.visible);
            const texts = [];
            (function walk(it) {
                if (it.text !== undefined && it.visible) texts.push(String(it.text));
                for (const c of it.children) walk(c);
            })(lead);
            verify(texts.every(s => s.indexOf("branch-probe-a18") < 0), texts.join(" | "));
        } finally {
            AppController.appSettingsJson = saved;
        }
    }

    function test_wrote_is_past_tense() {
        if (I18n.lang === "ru") compare(I18n.t("today.wrote"), "Я написал");
        else compare(I18n.t("today.wrote"), "I sent a message");
    }

    // The weekly recap is offered on the week's last working day only
    // (Mon-Fri by default: Friday yes, Thursday and Saturday no).
    function test_the_recap_line_is_on_the_last_working_day() {
        compare(AppController.todayData(new Date(2026, 9, 9), false).recapDay, true, "Friday");
        compare(AppController.todayData(new Date(2026, 9, 8), false).recapDay, false, "Thursday");
        compare(AppController.todayData(new Date(2026, 9, 10), false).recapDay, false, "Saturday");
    }

    // IDIOT-CAL-1: Return on a meeting of a series hands its day's occurrence
    // up, not null (which opened the whole series on its first day).
    function test_a_series_meeting_opens_its_occurrence() {
        const day = tc.probeDay();
        const first = new Date(day); first.setDate(first.getDate() - 3);
        const ev = AppController.newEventDraft(8, first);
        ev.title = "today series probe";
        ev.end = 8.5;
        ev.date = first;
        ev.rrule = "FREQ=DAILY";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        AppController.selectedDate = day;
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "eventClicked" }', host);
        spy.target = v;
        v.moveCursor(0, 0);
        const items = v._items();
        const at = items.findIndex(it => it.id === ev.id);
        verify(at >= 0, "the meeting is a cursor stop");
        v._placeIdx(at);
        v.openCursor();
        compare(spy.count, 1);
        compare(spy.signalArguments[0][1], Qt.formatDate(day, "yyyy-MM-dd"));
    }

    // A meeting going on (dogfood 2026-10-30) is "now" itself: no separate
    // now-line, the facts say so, the card says how much is left. On whole
    // hours, which saveEvent keeps as they are; DayPlan's tests pin the edges.
    function test_a_meeting_going_on_is_now() {
        const n = new Date();
        const today = AppController.today;
        const ev = AppController.newEventDraft(n.getHours(), today);
        ev.title = "ongoing probe";
        ev.url = "https://talk.example.com/j/123";
        ev.start = n.getHours();
        // Keep the join target test live on evening CI runs as well.
        ev.end = Math.min(24, n.getHours() + 2);
        ev.date = today;
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        AppController.selectedDate = today;
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const row = v.rows.find(r => r.kind === "meeting" && r.block.id === ev.id);
        verify(row, "the meeting is on the day");
        verify(row.block.ongoing, "it is going on");
        verify(v.meetingOn);
        compare(v.rows.filter(r => r.kind === "now").length, 0, "no separate now-line");
        verify(v._facts().indexOf(I18n.t("today.meetingOn")) === 0, v._facts());
        compare(v._onLeft(row.block), I18n.t("today.ongoingLeft").arg(I18n.fmtMinutes(Math.max(1, Math.round((ev.end - v.nowHour) * 60)))));
        verify(v._onDone(row.block) >= 0 && v._onDone(row.block) < 1);
        if (!v.plain) {
            const list = findChild(v, "today-day");
            const index = v.rows.indexOf(row);
            list.positionViewAtIndex(index, ListView.Center);
            tryVerify(() => list.itemAtIndex(index) !== null);
            const card = list.itemAtIndex(index);
            const clock = findChild(card, "today-time");
            const since = findChild(card, "today-ongoing-since");
            verify(clock.height >= clock.implicitHeight);
            verify(since.y >= clock.y + clock.implicitHeight);
            verify(since.y + since.height <= card.height + 1);
            const join = findChild(card, "today-row-join");
            const note = findChild(card, "today-row-note");
            mouseMove(v, 1, 1);
            tryVerify(() => join.visible && join.width > 0 && !note.enabled);
            waitForPolish(v);
            const before = join.mapToItem(v, 0, 0);
            mouseMove(join, join.width / 2, join.height / 2);
            tryVerify(() => note.enabled && note.visible);
            waitForPolish(v);
            compare(join.mapToItem(v, 0, 0).x, before.x);
            verify(note.mapToItem(v, note.width, 0).x <= before.x);
        }
        verify(v._sub("meeting", row.block).indexOf(I18n.t("today.untilNext").arg(v._hm(ev.end))) >= 0);
        // Another day: the same hours are not going on.
        AppController.selectedDate = tc.probeDay();
        verify(!v.meetingOn);
    }

    // IDIOT-CAL-7: the two parts of an overnight meeting are two cursor stops;
    // j walks down to the evening part and stops there.
    function test_j_reaches_the_evening_part_of_an_overnight_meeting() {
        const day = tc.probeDay();
        const first = new Date(day); first.setDate(first.getDate() - 3);
        const ev = AppController.newEventDraft(23, first);
        ev.title = "overnight probe";
        ev.start = 23;
        ev.end = 1;
        ev.date = first;
        ev.endDate = new Date(first.getFullYear(), first.getMonth(), first.getDate() + 1);
        ev.rrule = "FREQ=DAILY";
        AppController.saveEvent(ev);
        tc.events.push(ev.id);
        AppController.selectedDate = day;
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        const parts = v._items().filter(it => it.id === ev.id);
        compare(parts.length, 2, "the 00:00 part and the 23:00 one");
        verify(parts[0].key !== parts[1].key);
        v.moveCursor(0, 0);
        for (let i = 0; i < v._items().length + 2; i++) v.moveCursor(0, 1);
        compare(v.cursorKey, v._items()[v._items().length - 1].key, "the walk ends on the last row");
    }

    // IDIOT-CAL-10: a task planned for the day without a time is on that
    // day's Today, as on the week's column, and the cursor reaches it.
    function test_a_date_only_task_is_on_its_day() {
        const day = tc.probeDay();
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "date only probe";
        d.scheduledAt = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 0, 0);
        d.scheduledHasTime = false;
        verify(AppController.saveTask(d));
        tc.tasks.push(d.id);
        const data = AppController.todayData(day, false);
        verify((data.dayOnly || []).some(t => t.id === d.id), "listed for the day");
        compare(data.facts.planned, 1);
        AppController.selectedDate = day;
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { anchors.fill: parent }', host);
        verify(!v.dayEmpty);
        verify(v._items().some(it => it.kind === "task" && it.id === d.id), "a cursor stop");
    }


    // APP-287: "N overdue" under Deadlines opened the list filtered to
    // tasks without a date.
    function test_overdue_link_asks_for_overdue_not_undated() {
        AppController.selectedDate = new Date();
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "today overdue probe";
        const y = new Date(); y.setDate(y.getDate() - 2); y.setHours(0, 0, 0, 0);
        d.dueAt = y;
        AppController.saveTask(d);
        tc.tasks.push(d.id);
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
        const link = findChild(v, "today-overdue");
        tryVerify(function () { return link.visible; }, 2000, "no overdue link");
        const od = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "overdueRequested" }', host);
        const un = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "undatedRequested" }', host);
        od.target = v; un.target = v;
        let area = null;
        for (let i = 0; i < link.children.length; i++)
            if (link.children[i].activated !== undefined) area = link.children[i];
        verify(area !== null);
        area.activated();
        compare(od.count, 1);
        compare(un.count, 0);
    }

    // ── "Ближайшие" (dogfood 2026-10-19) ─────────────────────────────
    // The calendar settings these tests set; put back as they were.
    function _withCalendar(values, fn) {
        const saved = AppController.appSettingsJson;
        let s = {};
        try { s = JSON.parse(saved || "{}") || {}; } catch (e) { s = {}; }
        s.calendar = Object.assign({}, s.calendar || {}, values);
        AppController.appSettingsJson = JSON.stringify(s);
        try { fn(); } finally { AppController.appSettingsJson = saved; }
    }
    function _dueProbe(title, day, offset, hour) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        d.dueAt = new Date(day.getFullYear(), day.getMonth(), day.getDate() + offset, hour >= 0 ? hour : 0, 0);
        d.dueHasTime = hour >= 0;
        verify(AppController.saveTask(d));
        tc.tasks.push(d.id);
        return d.id;
    }

    function test_upcoming_deadlines_reach_the_horizon_by_day() {
        const day = tc.probeDay();
        const a = tc._dueProbe("upcoming probe d0", day, 0, -1);
        const b = tc._dueProbe("upcoming probe d2", day, 2, 10);
        const c = tc._dueProbe("upcoming probe d5", day, 5, -1);
        const far = tc._dueProbe("upcoming probe d9", day, 9, -1);
        tc._withCalendar({ deadlineHorizon: 7 }, function () {
            compare(AppController.deadlineHorizon(), 7);
            const data = AppController.todayData(day, false);
            compare(data.deadlineHorizon, 7);
            const ids = data.deadlines.map(t => t.id);
            verify(ids.indexOf(a) >= 0 && ids.indexOf(b) >= 0 && ids.indexOf(c) >= 0, ids);
            verify(ids.indexOf(far) < 0, "nine days ahead is past a 7-day horizon");
            verify(ids.indexOf(a) < ids.indexOf(b) && ids.indexOf(b) < ids.indexOf(c), "by day");
            // Each day says where it starts in the flat list.
            for (const g of data.deadlineDays) {
                for (let i = g.first; i < g.first + g.count; i++) {
                    const due = new Date(data.deadlines[i].due);
                    const gd = new Date(g.date);
                    compare(due.toDateString(), gd.toDateString(), "a row under another day's heading");
                }
            }
        });
        tc._withCalendar({ deadlineHorizon: 14 }, function () {
            verify(AppController.todayData(day, false).deadlines.some(t => t.id === far), "a 14-day horizon reaches it");
        });
        tc._withCalendar({ deadlineHorizon: 1 }, function () {
            const ids = AppController.todayData(day, false).deadlines.map(t => t.id);
            verify(ids.indexOf(a) >= 0 && ids.indexOf(b) < 0, "1 = through tomorrow, as before");
        });
    }

    function test_horizon_setting_snaps_to_a_choice() {
        tc._withCalendar({ deadlineHorizon: 10 }, function () { compare(AppController.deadlineHorizon(), 7); });
        tc._withCalendar({ deadlineHorizon: "banana" }, function () { compare(AppController.deadlineHorizon(), 7); });
        tc._withCalendar({ deadlineHorizon: 30 }, function () { compare(AppController.deadlineHorizon(), 30); });
        const choices = AppController.deadlineHorizonChoices();
        verify(choices.indexOf(7) >= 0, choices);
    }

    function test_tabs_split_today_from_upcoming() {
        const day = tc.probeDay();
        const a = tc._dueProbe("tab probe today", day, 0, 9);
        const b = tc._dueProbe("tab probe later", day, 3, -1);
        AppController.selectedDate = day;
        tc._withCalendar({ deadlineHorizon: 7, deadlinesTab: "upcoming" }, function () {
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            compare(v.dlTab, "upcoming");
            const kinds = v.dlRows.map(r => r.kind);
            compare(kinds[0], "day", "a day's heading first");
            const taskIds = v.dlRows.filter(r => r.kind === "task").map(r => r.task.id);
            verify(taskIds.indexOf(a) >= 0 && taskIds.indexOf(b) >= 0, taskIds);
            compare(v.dlRows.filter(r => r.kind === "day").length, 2);
            verify(findChild(v, "today-deadlines-horizon").visible, "the horizon beside the tabs");
            // The other tab: the shown day's only, no day headings.
            v.setDeadlinesTab("today");
            tryCompare(v, "dlTab", "today");
            const todayIds = v.dlRows.map(r => r.kind === "task" ? r.task.id : "day");
            compare(todayIds.indexOf("day"), -1);
            verify(todayIds.indexOf(a) >= 0 && todayIds.indexOf(b) < 0, todayIds);
            verify(!findChild(v, "today-deadlines-horizon").visible);
            compare(v.deadlinesQuery().indexOf("due:<="), -1, "today's list is that day's");
            // Picking a horizon goes back to "Ближайшие" and rebuilds.
            v.setDeadlineHorizon(3);
            tryCompare(v, "dlTab", "upcoming");
            tryCompare(v, "dlHorizon", 3);
        });
    }

    function test_day_headings_name_the_day() {
        const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
        const t = AppController.today;
        const at = (n) => new Date(t.getFullYear(), t.getMonth(), t.getDate() + n);
        compare(v.dueDayTitle({ kind: "today", date: at(0) }), I18n.t("common.today"));
        compare(v.dueDayTitle({ kind: "tomorrow", date: at(1) }), I18n.t("common.tomorrow"));
        const w = v.dueDayTitle({ kind: "weekday", date: at(3) });
        compare(w.charAt(0), w.charAt(0).toUpperCase(), "a weekday is capitalised");
        compare(w.toLowerCase(), I18n.locale.standaloneDayName(at(3).getDay(), Locale.LongFormat).toLowerCase());
        compare(v.dueDayTitle({ kind: "date", date: at(9) }), I18n.fmtDate(at(9), "dayMonth"));
        compare(v.horizonLabel(1), I18n.t("today.horizon.tomorrow"));
        compare(v.horizonLabel(7), I18n.count(7, "today.horizon.days"));
    }

    // "ещё N" opens Tasks · List with every deadline the tab holds.
    function test_more_opens_the_list_with_all_of_them() {
        const day = tc.probeDay();
        const ids = [];
        for (let i = 0; i < 10; i++) ids.push(tc._dueProbe("more probe " + i, day, i % 4, -1));
        AppController.selectedDate = day;
        tc._withCalendar({ deadlineHorizon: 7, deadlinesTab: "upcoming" }, function () {
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            compare(v.dlRows.filter(r => r.kind === "task").length, v._dlCap);
            verify(v.dlHidden >= 2, v.dlHidden);
            const more = findChild(v, "today-deadlines-more");
            verify(more.visible);
            const spy = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "deadlinesRequested" }', host);
            spy.target = v;
            let area = null;
            for (let i = 0; i < more.children.length; i++)
                if (more.children[i].activated !== undefined) area = more.children[i];
            verify(area !== null);
            area.activated();
            compare(spy.count, 1);
            const q = spy.signalArguments[0][0];
            verify(q.indexOf("due:<=") >= 0, q);
            const listed = AppController.taskListRows(q, [], false, "date").filter(r => r.kind === "task").map(r => r.id);
            for (const id of ids) verify(listed.indexOf(id) >= 0, "missing from the list: " + id + " for " + q);
        });
    }

    // Review 2026-10-19: the list "ещё N" opens holds what N counts (the
    // shown day through the horizon), not the days before it as well — on
    // both tabs.
    function test_more_lists_exactly_what_it_counts() {
        const day = tc.probeDay();
        const ids = [];
        for (let i = 0; i < 10; i++) ids.push(tc._dueProbe("exact probe " + i, day, i % 3, -1));
        const before = tc._dueProbe("exact probe before", day, -2, -1);
        const after = tc._dueProbe("exact probe after", day, 9, -1);
        AppController.selectedDate = day;
        tc._withCalendar({ deadlineHorizon: 7, deadlinesTab: "upcoming" }, function () {
            const v = createTemporaryQmlObject('import TodoCpp; TodayView { width: 1300; height: 800 }', host);
            const shown = v.dlRows.filter(r => r.kind === "task").length;
            verify(v.dlHidden > 0);
            const listed = AppController.taskListRows(v.deadlinesQuery(), [], false, "date").filter(r => r.kind === "task").map(r => r.id);
            for (const id of ids) verify(listed.indexOf(id) >= 0, "missing: " + id);
            compare(listed.indexOf(before), -1, "a day before the shown one is in the list: " + v.deadlinesQuery());
            compare(listed.indexOf(after), -1, "a day past the horizon is in the list");
            compare(listed.length, v.dlHidden + shown, "the list is not N + the shown rows");

            v.setDeadlinesTab("today");
            tryCompare(v, "dlTab", "today");
            const todayListed = AppController.taskListRows(v.deadlinesQuery(), [], false, "date").filter(r => r.kind === "task").map(r => r.id);
            compare(todayListed.length, v.deadlines.length, "the today tab's list is not what it counts");
            for (let i = 0; i < ids.length; i++)
                compare(todayListed.indexOf(ids[i]) >= 0, i % 3 === 0, ids[i]);
            compare(todayListed.indexOf(before), -1);
        });
    }
}
