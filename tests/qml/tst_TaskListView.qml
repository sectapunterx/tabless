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
    function removeTasks() {
        while (tc.made.length) AppController.deleteTask(tc.made.pop());
    }
    function cleanup() {
        AppController.clearSelection();
        removeTasks();
        AppController.clearPendingUndo();
    }
    function makeList(query, group) {
        const l = createTemporaryQmlObject('import TodoCpp; TaskListView { anchors.fill: parent }', host);
        verify(l !== null);
        l.searchText = query;
        l.groupBy = group || "date";
        l.flushPendingSearch();
        return l;
    }
    function groups(l) {
        return l._allRows().filter(r => r.kind === "group").map(r => r.groupId);
    }

    function test_first_key_and_manual_refresh_use_only_the_bound_query() {
        const first = add({id: "TL-LOAD-1", title: "FirstListProbeOne"});
        const second = add({id: "TL-LOAD-2", title: "FirstListProbeTwo"});
        // Main binds the query and lens after the Loader creates the item.
        const l = createTemporaryQmlObject('import TodoCpp; TaskListView { anchors.fill: parent }', host);
        compare(l._allRows().length, 0, "no unfiltered snapshot before the host binds its query");
        let rebuilt = 0;
        l._rowsChanged.connect(() => { rebuilt++; });
        l.searchText = "FirstListProbeTwo";
        l.groupBy = "tickets";
        l.moveCursor(0, 1);
        compare(l.cursorTaskId, second);
        compare(l._taskIds(), [second]);
        compare(rebuilt, 1);
        compare(Object.keys(l._fresh).length, 0, "the initial results are not arrivals");
        l.searchText = "FirstListProbeOne";
        l.refresh();
        compare(l.cursorTaskId, first);
        compare(l._taskIds(), [first]);
        waitForRendering(l);
        const view = findChild(l, "task-list");
        tryVerify(() => view.itemAtIndex(0)?.taskId === first);
        wait(30);
        compare(rebuilt, 2, "a direct refresh consumed the scheduled one");
    }

    function test_same_size_replacement_updates_the_visible_row_and_actions() {
        const first = add({id: "TL-ROW-1", title: "RowSwapProbe first"});
        const second = add({id: "TL-ROW-2", title: "RowSwapProbe second"});
        const l = makeList("RowSwapProbe first", "flat");
        const view = findChild(l, "task-list");
        compare(view.model, 1);
        verify(!l._foldedSource);
        waitForRendering(l);
        tryVerify(() => view.itemAtIndex(0)?.taskId === first);
        const row = view.itemAtIndex(0);
        const title = findChild(row, "list-row-title");
        const opened = [];
        l.taskClicked.connect(id => opened.push(id));
        mouseMove(row, row.width / 2, row.height / 2);
        tryCompare(l, "hoveredTaskId", first);
        l.searchText = "RowSwapProbe second";
        l.flushPendingSearch();
        compare(view.itemAtIndex(0), row);
        compare(row.taskId, second);
        compare(row.returnKey, "task:" + second);
        compare(title.text, "RowSwapProbe second");
        compare(l.hoveredTaskId, second);
        verify(l._fresh[second]);
        tryCompare(row, "opacity", 1);
        mouseClick(row, row.width / 2, row.height / 2);
        compare(opened, [second]);

        const update = AppController.taskById(second);
        update.title += " revised";
        verify(AppController.saveTask(update));
        l.flushPendingSearch();
        tryCompare(title, "text", update.title);
        compare(row._task.title, update.title);
        verify(!l._fresh[second]);

        // Replace a group header and one task with two tasks and back.
        l.groupBy = "date";
        l.flushPendingSearch();
        tryVerify(() => view.count === 2 && view.itemAtIndex(0)?.isGroup);
        l.searchText = "RowSwapProbe";
        l.groupBy = "flat";
        l.flushPendingSearch();
        tryVerify(() => view.count === 2 && view.itemAtIndex(0)?.taskId === l._rows[0].id);
        l.searchText = "RowSwapProbe second";
        l.groupBy = "date";
        l.flushPendingSearch();
        tryVerify(() => view.itemAtIndex(0)?.isGroup && view.itemAtIndex(1)?.taskId === second);
        l.searchText = "RowSwapProbe absent";
        l.flushPendingSearch();
        tryCompare(view, "count", 0);
        compare(l.hoveredTaskId, "");
        compare(l.cursorTaskId, "");
    }

    function test_hidden_cursor_preserves_navigation_without_stealing_actions() {
        add({id: "TL-HOVER-1", title: "ListHoverProbe first"});
        add({id: "TL-HOVER-2", title: "ListHoverProbe second"});
        const list = makeList("ListHoverProbe", "flat");
        waitForRendering(list);
        const ids = list._taskIds();
        compare(ids.length, 2);
        const opened = [];
        list.taskClicked.connect(id => opened.push(id));
        list.moveCursor(0, 1);
        list.openCursor();
        compare(opened, [ids[0]]);
        compare(list._actionCardId(), ids[0]);
        list.hoveredTaskId = ids[1];
        compare(list._actionCardId(), ids[0]);
        list.cursorVisible = false;
        compare(list._actionCardId(), ids[1]);
        list.hoveredTaskId = "";
        compare(list._actionCardId(), "");
        list.moveCursor(0, 1);
        compare(list._actionCardId(), ids[1]);
    }

    function test_shared_ids_in_the_profile_list_open_only_their_own_card() {
        const owner = AppController.activeProfileId;
        const id = add({id: "SHARED-14", title: "ProfileListProbe Home"});
        const other = AppController.createProfile("Profile list test");
        verify(other && other !== owner);
        try {
            AppController.activeProfileId = other;
            const another = AppController.newTaskDraft("todo");
            another.id = id;
            another.title = "ProfileListProbe Work";
            verify(AppController.saveTask(another));
            AppController.activeProfileId = owner;
            const list = makeList("ProfileListProbe", "profile");
            tryCompare(list, "taskCount", 2);
            const view = findChild(list, "task-list");
            waitForRendering(list);
            const visited = [];
            list.otherProfileTaskClicked.connect((key, profile) => visited.push([key,profile]));
            list.taskClicked.connect(key => visited.push([key,"wrong"]));
            list.moveCursor(0, 1);
            compare(list.cursorTaskId, id);
            list.toggleCursorSelection();
            compare(AppController.selectionCount, 1);
            list.moveCursor(0, 1);
            compare(AppController.selectionCount, 0);
            compare(list.cursorTaskId, "");
            compare(list._actionCardId(), "");
            compare(list._taskIds(), [id]);
            verify(list._other && list._other.profileId === other);
            const row = view.itemAtIndex(list._otherIndex());
            verify(!!row && row.elsewhere);
            verify(!findChild(row, "list-row-actions").visible);
            list.archiveCursor();
            verify(!AppController.taskById(id).archived);
            list.openCursor();
            mouseClick(row, row.width / 2, row.height / 2);
            compare(visited, [[id,other], [id,other]]);
            list.moveCursor(0, -1);
            compare(list.cursorTaskId, id);
            verify(!list._other);
            // Legacy profile-name folds hide the other row, not the
            // equal local id. An explicit id-based preference wins.
            const legacy = { "profile:Profile list test": true };
            list._folds = legacy;
            list._layout();
            compare(list._rows.filter(r => r.kind === "task").map(r => r.profileId), [owner]);
            compare(list.taskCount, 2);
            const explicit = Object.assign({}, legacy);
            explicit["profile:" + other] = false;
            list._folds = explicit;
            list._layout();
            compare(list._rows.filter(r => r.kind === "task").map(r => r.profileId), [owner, other]);
            AppController.activeProfileId = other;
            compare(list.cursorTaskId, "");
            compare(list._actionCardId(), "");
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(other);
        }
    }

    function test_profile_queries_respect_each_board_and_its_blockers() {
        const owner = AppController.activeProfileId;
        add({ id: "SAME-3", title: "WorkflowsProbe home" });
        add({ id: "REVIEW-3", title: "Review" });
        verify(AppController.addBlockLink("SAME-3", "REVIEW-3", false));
        const other = AppController.createProfile("WorkflowsProbe work");
        verify(other && other !== owner);
        try {
            AppController.renameStatus("todo", "Delivered to QA");
            AppController.setStatusCategory("todo", "done");
            compare(AppController.statusCategory("todo"), "done");
            const task = AppController.newTaskDraft("todo");
            task.id = "SAME-3";
            task.title = "WorkflowsProbe work";
            task.dueAt = day(-1);
            verify(AppController.saveTask(task));
            const rows = q => AppController.taskListRows("WorkflowsProbe " + q, [], false, "profile")
                                      .filter(r => r.kind === "task");
            for (const profile of [owner, other]) {
                AppController.activeProfileId = profile;
                compare(rows("is:open").map(r => r.title), ["WorkflowsProbe home"]);
                compare(rows("is:blocked").map(r => r.title), ["WorkflowsProbe home"]);
                compare(!!AppController.matchesElsewhere("WorkflowsProbe is:blocked"), profile === other);
                compare(rows("is:overdue").length, 0);
                const closed = rows("is:done");
                compare(closed.length, 1);
                compare(closed[0].title, "WorkflowsProbe work");
                compare(closed[0].category, "done");
                compare(closed[0].statusName, "Delivered to QA");
                compare(rows('status:"Delivered to QA"').map(r => r.title), ["WorkflowsProbe work"]);
            }
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(other);
        }
    }

    function test_an_offset_changes_the_day_of_a_timed_deadline_but_not_a_plain_date() {
        const home = AppController.activeProfileId;
        const today = day(0);
        const dateOnly = Qt.formatDate(today, "yyyy-MM-dd");
        // Express a local instant as yesterday or tomorrow in a different zone.
        const west = today.getTimezoneOffset() > 0;
        const at = day(0);
        at.setHours(west ? 15 : 10, 30, 0, 0);
        const shifted = new Date(at.getTime() + (west ? 14 : -12) * 3600000);
        const clock = shifted.toISOString().slice(0, 19) + (west ? "+14:00" : "-12:00");
        verify(!clock.startsWith(dateOnly));
        const tasks = [
            { id: "DAY-1", title: "With a clock", status: "todo", dueAt: clock, dueHasTime: true },
            { id: "DAY-2", title: "Date only", status: "todo", dueAt: dateOnly + "T00:00:00+14:00", dueHasTime: false }
        ];
        AppController.importProfileFromJson(JSON.stringify({profile: {
            id: "clock-test", name: "Clock", tasks: tasks,
            statuses: [{id: "todo", name: "To do", color: "#888888"}]
        }}), true);
        const imported = AppController.activeProfileId;
        verify(imported !== home);
        try {
            const list = makeList("", "date");
            compare(groups(list), ["today:"]);
            const board = createTemporaryQmlObject('import TodoCpp; KanbanBoard { anchors.fill: parent }', host);
            tryVerify(() => board._flatVisibleIds().length === 2);
            waitForRendering(board);
            for (const r of list._allRows().filter(r => r.kind === "task")) {
                compare(Qt.formatDate(r.due, "yyyy-MM-dd"), dateOnly);
                if (r.dueHasTime) compare(r.due.getTime(), at.getTime());
                const card = board._cardItem(r.id);
                verify(card !== null);
                compare(Qt.formatDate(card.task.deadline, "yyyy-MM-dd"), dateOnly);
            }
            compare(AppController.filteredCounts("due:today", [], false).total, 2);
            const data = AppController.todayData(AppController.today, false);
            compare(data.facts.dueToday, 2);
            compare(data.deadlines.length, 2);
            compare(AppController.calendarTasks(today, today, false).length, 2);
            compare(AppController.widgetTaskPage({type: "deadlines"}).total, 2);
            verify(data.deadlines.every(r => r.dayOffset === 0));
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(imported);
        }
    }

    function test_standalone_reminder_has_one_local_day_and_an_attached_alert_stays_a_task() {
        const home = AppController.activeProfileId;
        const at = day(2);
        const west = at.getTimezoneOffset() > 0;
        at.setHours(west ? 15 : 10, 37, 0, 0);
        const shifted = new Date(at.getTime() + (west ? 14 : -12) * 3600000);
        const clock = shifted.toISOString().slice(0, 19) + (west ? "+14:00" : "-12:00");
        verify(!clock.startsWith(Qt.formatDate(at, "yyyy-MM-dd")));
        const tasks = [
            {id: "BELL-1", title: "Check the build", status: "todo", local: {reminder: true, remindAt: clock}},
            {id: "BELL-2", title: "Ordinary task", status: "todo", local: {remindAt: clock}}
        ];
        AppController.importProfileFromJson(JSON.stringify({profile: {
            id: "bell-test", name: "Bells", tasks: tasks,
            statuses: [{id: "todo", name: "To do", color: "#888888"}]
        }}), true);
        const imported = AppController.activeProfileId;
        verify(imported !== home);
        try {
            const list = makeList("", "date");
            const alarm = list._allRows().find(r => r.id === "BELL-1");
            const ordinary = list._allRows().find(r => r.id === "BELL-2");
            verify(alarm.reminder && !ordinary.reminder);
            verify(alarm.groupId !== "none:");
            compare(ordinary.groupId, "none:");
            compare(alarm.remindAt.getTime(), at.getTime());
            verify(!alarm.when && !alarm.due);
            for (const compact of [false, true]) {
                const dates = list.rowDates(alarm, compact);
                verify(!dates.due && dates.first.includes(I18n.fmtTime(at)));
                compare(list.rowDates(ordinary, compact), null);
            }
            const board = createTemporaryQmlObject('import TodoCpp; KanbanBoard { anchors.fill: parent }', host);
            tryVerify(() => board._flatVisibleIds().length === 2);
            waitForRendering(board);
            const card = board._cardItem("BELL-1");
            tryVerify(() => !!findChild(card, "tc-reminder-time")?.visible);
            verify(findChild(card, "tc-reminder-time").text.includes(I18n.fmtTime(at)));
            verify(!board._cardItem("BELL-2").task.reminder);
            compare(AppController.filteredCounts("is:undated", [], false).total, 1);
            compare(AppController.filteredCounts("is:overdue", [], false).total, 0);
            const alarms = AppController.todayData(at, false).reminders;
            compare(alarms.length, 1);
            compare(alarms[0].remindAt.getTime(), at.getTime());
            const cal = AppController.calendarTasks(at, at, false);
            compare(cal.length, 1);
            compare(cal[0].remindHour, at.getHours() + at.getMinutes() / 60);
            compare(cal[0].remindDay, 0);
            compare(cal[0].schedDay, -1);
            const elsewhere = day(west ? 3 : 1);
            compare(AppController.todayData(elsewhere, false).reminders.length, 0);
            compare(AppController.calendarTasks(elsewhere, elsewhere, false).length, 0);
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(imported);
        }
    }

    function test_explicit_clock_crosses_midnight_in_both_the_plan_and_the_deadline() {
        const owner = AppController.activeProfileId;
        const project = AppController.createProfile("Across midnight");
        verify(project && project !== owner);
        try {
            const d = AppController.newTaskDraft("todo");
            d.title = "Local date check";
            verify(AppController.saveTask(d));
            for (const raw of ["2026-09-20T23:59:00Z", "2026-09-20T00:00:00+14:00", "2026-09-20T15:00:00-11:00",
                               "2026-10-25T02:30:00+02:00", "2026-10-25T02:30:00+01:00", "2026-09-20"]) {
                const timed = raw.includes("T");
                const at = timed ? new Date(raw) : new Date(2026, 8, 20);
                const date = new Date(at.getFullYear(), at.getMonth(), at.getDate());
                for (const field of ["due", "scheduled"])
                    verify(AppController.rescheduleTask(d.id, field, raw, timed), raw);
                const calendar = AppController.calendarTasks(date, date, false);
                compare(calendar.length, 1, raw);
                const cal = calendar[0];
                compare(cal.dueDay, 0);
                compare(cal.schedDay, 0);
                compare(cal.dueHasTime, timed);
                compare(cal.scheduledHasTime, timed);
                compare(cal.dueAt.getTime(), at.getTime());
                compare(cal.scheduledAt.getTime(), at.getTime());
                compare(cal.schedHour, timed ? at.getHours() + at.getMinutes() / 60 : -1);
                const dayData = AppController.todayData(date, false);
                compare(dayData.facts.dueToday, 1);
                compare(AppController.dayLoads(date, 1)[0].taskCount, 1);
                const row = AppController.taskListRows("", [], false, "flat").find(r => r.kind === "task");
                compare(row.due.getTime(), at.getTime());
                compare(row.when.getTime(), at.getTime());
            }
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(project);
        }
    }

    function test_zone_refresh_updates_date_roles_without_editing_a_task() {
        const id = add({ title: "Flight test", scheduledAt: day(2), dueAt: day(1), dueHasTime: true });
        const dirty = createTemporaryQmlObject('import QtTest; import TodoCpp; SignalSpy { target: AppController.tasks; signalName: "dataChanged" }', host);
        const reset = createTemporaryQmlObject('import QtTest; import TodoCpp; SignalSpy { target: AppController.tasks; signalName: "modelReset" }', host);
        AppController.calendarTimeZoneChanged();
        compare(dirty.count, 1);
        compare(reset.count, 0);
        const task = AppController.taskById(id);
        compare(task.dueAt.getTime(), day(1).getTime());
        compare(task.scheduledAt.getTime(), day(2).getTime());
    }

    function test_summary_and_filters_roll_over_together_even_for_midnight_deadlines() {
        const owner = AppController.activeProfileId;
        const project = AppController.createProfile("Daily counts");
        verify(project && project !== owner);
        try {
            const save = fields => {
                const d = Object.assign(AppController.newTaskDraft("todo"), fields);
                verify(AppController.saveTask(d));
                return d.id;
            };
            save({ title: "At midnight", dueAt: day(0), dueHasTime: true });
            save({ title: "By the end of the day", dueAt: day(0) });
            save({ title: "Replanned", dueAt: day(-1), scheduledAt: day(1) });
            save({ title: "Past plan", scheduledAt: day(-2) });
            const old = save({ title: "Archived", dueAt: day(-2) });
            AppController.setArchived(old, true);
            compare(AppController.widgetTaskPage({type: "summary"}).overdue, 1);
            const today = AppController.todayData(AppController.today, false);
            compare(today.overdue.map(t => t.title), ["Replanned"]);
            compare(today.facts.dueToday, 2);
            for (const q of ["due:overdue", "is:overdue"]) {
                compare(AppController.filteredCounts(q, [], true).total, 1);
                const list = AppController.taskListRows(q, [], true, "date");
                compare(list.filter(r => r.kind === "task").map(r => r.title), ["Replanned"]);
            }
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(project);
        }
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
            l.moveCursor(0, 1);
            compare(l.cursorTaskId, parentId);
            verify(l.canStepTicket(-1));
            l.stepTicket(-1);
            compare(l._taskIds(), [parentId]);
            verify(!l.canStepTicket(-1));
            l.stepTicket(1);
            compare(l._taskIds(), [parentId, childId]);
            compare(l.cursorTaskId, parentId);
            l.stepTicket(1);
            compare(l.cursorTaskId, childId);
            verify(!l.canStepTicket(1));
            l.stepTicket(-1);
            compare(l.cursorTaskId, parentId);
            l.stepTicket(1);
            waitForRendering(l);
            mouseClick(findChild(view.itemAtIndex(0), "list-fold-parent"));
            compare(l._taskIds(), [parentId]);
            compare(l.cursorTaskId, parentId, "folding never sends the cursor to an unrelated sibling");
            l.revealTask(childId);
            compare(l._taskIds(), [parentId, childId]);
            l.searchText = "PAY";
            l.refresh();
            verify(!l.canStepTicket(-1) && !l.canStepTicket(1));
            l.searchText = "Provider timeout";
            l.refresh();
            compare(l._taskIds(), [childId]);
            verify(!l._rows[0].parentId);
            compare(l._rows[0].parentKey, "PAY-482", "a filtered-out parent still has a link");
            l.searchText = "";
            l.groupBy = "flat";
            l.refresh();
            verify(!l.canStepTicket(-1) && !l.canStepTicket(1));
            verify(!l.canToggleCursorColumn());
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
        add({ id: "TLV-4", title: "tlv late", dueAt: day(-3), scheduledAt: day(1) });
        const l = makeList("tlv");
        const g = groups(l);
        compare(g[0], "overdue:", "overdue comes first when there is one");
        compare(l._allRows().find(r => r.id === "TLV-4").groupId, "overdue:");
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

    function test_yesterdays_plan_is_not_an_overdue_task() {
        add({ id: "TLV-PLAN", title: "plannedOnlyProbe", scheduledAt: day(-1) });
        add({ id: "TLV-FUTURE", title: "plannedOnlyProbe", scheduledAt: day(-1), dueAt: day(1) });
        const list = makeList("plannedOnlyProbe");
        compare(list.taskCount, 2);
        compare(groups(list), ["past:"]);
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

    function test_profile_empty_state_accounts_for_other_workspaces() {
        const owner = AppController.activeProfileId;
        const other = AppController.createProfile("Hidden work");
        const task = AppController.newTaskDraft("done");
        task.title = "Closed release";
        verify(AppController.saveTask(task));
        const home = AppController.createProfile("Empty home");
        try {
            const l = makeList("is:open", "profile");
            const empty = findChild(l, "list-empty");
            compare(l.taskCount, 0);
            compare(empty.title, I18n.t("list.empty.allDone"));
            compare(empty.hint, "", "the active profile's count would be misleading");
            let shown = 0, opened = 0;
            l.showDoneRequested.connect(() => shown++);
            l.archiveRequested.connect(() => opened++);
            empty.lineActivated();
            compare(shown, 1);
            l.searchText = "";
            l.refresh();
            compare(l.taskCount, 1);
            AppController.activeProfileId = other;
            AppController.setArchived(task.id, true);
            AppController.activeProfileId = home;
            verify(AppController.matchesElsewhere("is:archived").includes("Hidden work"));
            compare(AppController.matchesElsewhere("is:done"), "");
            l.searchText = "is:open";
            l.refresh();
            compare(empty.title, I18n.t("board.empty.archivedTitle"));
            empty.lineActivated();
            compare(opened, 1);
            l.showArchived = true;
            l.refresh();
            compare(empty.title, I18n.t("board.empty.archivedTitle"));
            l.searchText = "";
            l.refresh();
            compare(l.taskCount, 1);
            l.groupBy = "flat";
            l.refresh();
            compare(empty.title, I18n.t("list.empty"));
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(home);
            AppController.deleteProfile(other);
        }
    }

    function test_other_profile_hint_must_match_the_priority() {
        const owner = AppController.activeProfileId;
        const other = AppController.createProfile("Priority mismatch");
        try {
            const task = AppController.newTaskDraft("todo");
            task.title = "WrongPriorityMarker";
            task.priority = "P2";
            verify(AppController.saveTask(task));
            AppController.activeProfileId = owner;
            const l = makeList("WrongPriorityMarker", "profile");
            compare(l.taskCount, 1);
            l.prioritiesFilter = {P0:true};
            l.refresh();
            compare(l.taskCount, 0);
            const empty = findChild(l, "list-empty");
            compare(empty.hint, "");
            l.groupBy = "flat";
            l.refresh();
            compare(empty.hint, "");
            l.prioritiesFilter = {};
            l.refresh();
            verify(empty.hint.includes("Priority mismatch"));
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(other);
        }
    }

    function test_group_by_status_follows_the_columns() {
        add({ id: "TLV-5", title: "tlvs a", status: "review" });
        add({ id: "TLV-6", title: "tlvs b", status: "todo" });
        const l = makeList("tlvs", "status");
        compare(groups(l), ["status:todo", "status:review"]);
        const view = findChild(l, "task-list");
        waitForRendering(l);
        verify(!findChild(l, "related-issue-dialog"));
        const checkRows = () => {
            for (let i = 0; i < view.count; ++i) {
                const row = view.itemAtIndex(i);
                verify(!!row && row.height > 0);
                compare(!!findChild(row, "list-group-toggle"), row.isGroup);
                compare(!!findChild(row, "list-row"), !row.isGroup);
            }
        };
        checkRows();
        l.groupBy = "flat";
        l.flushPendingSearch();
        tryCompare(view, "count", 2);
        waitForRendering(l);
        checkRows();
        l.groupBy = "status";
        l.flushPendingSearch();
        tryCompare(view, "count", 4);
        waitForRendering(l);
        checkRows();
    }

    function test_list_builds_dependency_actions_only_for_linked_rows() {
        const a = add({ id: "TLV-DEP-1", title: "ListLinkProbe first" });
        const b = add({ id: "TLV-DEP-2", title: "ListLinkProbe second" });
        const c = add({ id: "TLV-DEP-3", title: "ListLinkProbe unrelated" });
        const list = makeList("ListLinkProbe", "flat");
        const view = findChild(list, "task-list");
        const matches = (id, linked) => {
            const row = view.itemAtIndex(list._indexOfTask(id));
            if (!row || row.taskId !== id) return false;
            const action = findChild(row, "list-dependencies");
            return linked ? !!action && action.visible && action.height > 0 : !action;
        };
        tryVerify(() => matches(a, false) && matches(b, false) && matches(c, false));
        verify(AppController.addBlockLink(a, b, true));
        tryVerify(() => matches(a, true) && matches(b, true) && matches(c, false));
        AppController.removeBlockLink(a, b);
        tryVerify(() => matches(a, false) && matches(b, false) && matches(c, false));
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

    function test_modal_edits_flush_once_before_keyboard_navigation() {
        const id = add({ id: "TLV-9", title: "tlvmodal", scheduledAt: day(0) });
        const l = makeList("tlvmodal");
        l.flushPendingSearch();
        compare(l.taskCount, 1);
        let rebuilt = 0;
        l._rowsChanged.connect(() => { rebuilt++; });
        l.deferEdits = true;
        AppController.toggleDone([id]);
        tryVerify(() => l._pendingEdits);
        AppController.toggleDone([id]);
        AppController.toggleDone([id]);
        wait(30);
        compare(rebuilt, 0);
        compare(AppController.taskById(id).status, AppController.doneColumn());
        l.deferEdits = false;
        l.flushPendingSearch();
        compare(l._pendingEdits, false);
        compare(rebuilt, 1);
        wait(30);
        compare(rebuilt, 1);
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
        // Count real delegates after the first frame, then let the same
        // live list finish processing the removals before tearing it down.
        waitForRendering(l);
        tryVerify(() => !!view.itemAtIndex(0));
        let built = 0;
        const kids = view.contentItem.children;
        for (let i = 0; i < kids.length; i++) if (kids[i].visible) built++;
        verify(built > 0 && built < 120, "the list built " + built + " rows for 1000 tasks");
        compare(view.model, l._rows.length);
        const last = view.count - 1;
        view.positionViewAtIndex(last, ListView.End);
        tryVerify(() => view.itemAtIndex(last)?.taskId === l._rows[last].id);
        view.positionViewAtIndex(0, ListView.Beginning);
        tryVerify(() => view.itemAtIndex(0)?.isGroup && view.itemAtIndex(1)?.taskId === l._rows[1].id);
        removeTasks();
        tryCompare(l, "taskCount", 0);
        waitForRendering(l);
    }
}
