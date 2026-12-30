// The command line (APP-267): "block p0" → the one blocked P0 task → its
// "Mark done" closes it; nothing found offers a task; ">" is commands only;
// Ctrl+K again closes it; Ctrl+Enter shows everything as a list.
//
// Drives the real Main.qml with real key events.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CommandLine"
    when: windowShown

    property var win: null
    property var seeded: []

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
        AppController.currentView = "board";
        tryVerify(function () { return tc.win.activeViewItem() !== null; }, 3000);
        wait(100);
    }

    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
        tc.win = null;
    }

    function add(id, status, priority, title) {
        const d = AppController.newTaskDraft(status);
        d._isNew = true;
        d.id = id;
        d.title = title;
        d.status = status;
        d.priority = priority;
        AppController.saveTask(d);
        tc.seeded.push(id);
    }

    function init() {
        tc.seeded = [];
        add("CMDL-1", "blocked", "P0", "cmdlprobe checkout times out");
        add("CMDL-2", "todo", "P0", "cmdlprobe history");
        add("CMDL-3", "blocked", "P2", "cmdlprobe export");
        closeAll();
    }

    function cleanup() {
        closeAll();
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteTask(tc.seeded[i]);
        tc.seeded = [];
        AppController.clearPendingUndo();
        tc.win.searchText = "";
    }

    function typeName(o) {
        const s = String(o);
        const i = s.indexOf("(");
        return i > 0 ? s.slice(0, i) : s;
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
    function popup(prefix) {
        const ps = popups();
        for (let i = 0; i < ps.length; i++)
            if (typeName(ps[i]).indexOf(prefix) === 0 || ps[i].objectName === prefix) return ps[i];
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
    function byName(root, name) { return find(root, function (it) { return it.objectName === name; }); }
    function closeAll() {
        const ps = popups();
        for (let i = 0; i < ps.length; i++) if (ps[i].opened) ps[i].close();
        wait(150);
        AppController.clearSelection();
        const b = tc.win.activeViewItem();
        if (b && b.clearCursor) b.clearCursor();
        tc.win.focusActiveView();
        wait(20);
    }
    function type(text) {
        for (const ch of text) {
            if (ch === " ") keyClick(Qt.Key_Space);
            else if (ch >= "0" && ch <= "9") keyClick(ch.charCodeAt(0));
            else keyClick(ch.toUpperCase().charCodeAt(0));
        }
    }
    function openLine() {
        const cmd = popup("CommandPalette");
        tc.win.focusActiveView();
        keyClick(Qt.Key_K, Qt.ControlModifier);
        tryCompare(cmd, "opened", true);
        wait(50);
        return cmd;
    }
    function indexOfAction(cmd, action) {
        for (let i = 0; i < cmd._matches.length; i++) if (cmd._matches[i].action === action) return i;
        return -1;
    }

    // The ticket's check: "block p0" → one task → "Mark done" closes it.
    function test_familiar_screen_names_work_with_and_without_the_command_prefix() {
        const cmd = openLine();
        const phrases = [
            ["доска", "view.board"], ["канбан", "view.board"], ["board", "view.board"],
            ["задачи списком", "view.timeline"], ["list", "view.timeline"],
            ["календарь", "section.calendar"], ["calendar", "section.calendar"],
            ["план дня", "section.today"], ["заметка на сегодня", "capture.daily"],
            ["daily note", "capture.daily"], ["итоги года", "retro.open"],
            ["стендап", "standup.draft"], ["standup draft", "standup.draft"],
            ["кому написать", "pings.open"], ["входящие", "inbox.open"],
            ["ждут меня", "waits.open"], ["ревью", "reviews.open"],
            ["горячие клавиши", "hotkeys.open"], ["add event", "event.new"]
        ];
        for (const prefix of ["", "> "]) {
            for (const [q, id] of phrases) {
                cmd.openWith(prefix + q);
                const first = cmd._matches[0];
                verify(!!first, prefix + q);
                compare(first.commandId, id, prefix + q + " → " + first.label);
            }
        }
        compare(cmd._commands().filter(c => c.commandId === "settings:integrations").length, 1);
        cmd.openWith("список");
        keyClick(Qt.Key_Return);
        tryCompare(AppController, "currentView", "list");
        tryCompare(cmd, "opened", false);
        openLine().openWith("канбан");
        keyClick(Qt.Key_Return);
        tryCompare(AppController, "currentView", "board");
        tryCompare(cmd, "opened", false);
    }

    function test_plain_status_offer_does_not_replace_literal_search() {
        const cmd = openLine();
        cmd._statusCatalog = {remote:["On Hold"]};
        cmd.openWith("On Hold");
        const hit = cmd._matches.find(e => e.action === "byStatus");
        verify(!!hit);
        compare(hit.query, 'remote:"On Hold"');
        compare(cmd._fullText(), "On Hold");
        cmd.openWith("на паузе");
        compare(cmd._matches[0].action, "byStatus");
        compare(cmd._matches[0].query, 'remote:"On Hold"');
        compare(cmd._fullText(), "на паузе");
        cmd.openWith('"On Hold"');
        verify(!cmd._matches.some(e => e.action === "byStatus"));
        cmd.openWith('remote:"On Hold"');
        verify(!cmd._matches.some(e => e.action === "byStatus"));
    }

    function test_reminder_search_offers_the_same_untouched_capture() {
        const cmd = openLine();
        for (const q of ["напомни проверить отчёт", "напомни написать завтра в 12:00", "remind me to file a report"]) {
            cmd.openWith(q);
            const first = cmd._matches[0];
            verify(!!first);
            compare(first.action, "create", q);
            compare(first.text, q);
            verify(first.label !== I18n.t("cmd.createRow").arg(q));
        }
        cmd.openWith("напоминание");
        compare(cmd._matches[0].commandId, "capture.reminder");
        cmd.openWith("напомни проверить отчёт");
        keyClick(Qt.Key_Return);
        const capture = popup("QuickCapturePopup");
        tryCompare(capture, "opened", true);
        compare(byName(capture.contentItem, "qc-input").text, "напомни проверить отчёт");
        byName(capture.contentItem, "qc-input").clear();
        capture.close();
    }

    function test_block_p0_finds_one_task_and_enter_completes_only_the_found_set() {
        const cmd = openLine();
        type("block p0 cmdlprobe");
        tryVerify(function () { return cmd.chips.length === 2; }, 1000, "chips: " + JSON.stringify(cmd.chips));
        compare(cmd.chips[0].clause, "status:blocked");
        compare(cmd.chips[1].clause, "priority:P0");
        tryVerify(function () { return cmd._parse.total === 1; }, 1000, "found " + cmd._parse.total);
        compare(cmd._matches[0].kind, "task");
        compare(cmd._matches[0].taskId, "CMDL-1");
        const done = indexOfAction(cmd, "doneFound");
        verify(done > 0, "no Mark done row");
        compare(cmd._matches[done].keys, "", "the board shortcut acts on the selection, not on all matches");
        compare(cmd._matches[done].label, I18n.count(1, "cmd.doneFound"));
        while (cmd._selectedIdx < done) keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryCompare(cmd, "opened", false);
        tryVerify(function () { return AppController.statusCategory(AppController.taskById("CMDL-1").status) === "done"; }, 1000);
        compare(AppController.statusCategory(AppController.taskById("CMDL-3").status), "blocked", "only what was found");
    }

    // Backspace on an empty field takes the last chip back; Tab makes a chip.
    function test_chips_by_tab_and_backspace() {
        const cmd = openLine();
        type("p0");
        compare(cmd.chips.length, 0);
        keyClick(Qt.Key_Tab);
        compare(cmd.chips.length, 1);
        compare(byName(cmd.contentItem, "cmd-field").text, "");
        keyClick(Qt.Key_Backspace);
        compare(cmd.chips.length, 0);
        cmd.close();
    }

    // Nothing found → "create a task" with the words; Enter opens the input.
    function test_nothing_found_offers_a_task() {
        const cmd = openLine();
        type("zzqxw vvkk");
        tryVerify(function () { return cmd._matches.length === 1 && cmd._matches[0].kind === "create"; }, 1000,
                  JSON.stringify(cmd._matches.map(m => m.kind)));
        keyClick(Qt.Key_Return);
        const qc = popup("QuickCapturePopup");
        tryCompare(qc, "opened", true);
        qc.close();
        tryCompare(qc, "opened", false);
    }

    // ">" leaves only the commands.
    function test_greater_than_is_commands_only() {
        const cmd = openLine();
        keyClick(Qt.Key_Greater, Qt.ShiftModifier);
        type("board");
        tryVerify(function () { return cmd._matches.length > 0; }, 1000);
        for (const m of cmd._matches) verify(m.kind === "command" || m.kind === "setting" || m.kind === "action", m.kind);
        verify(cmd._matches.some(m => m.commandId === "view.board"));
        cmd.close();
    }

    // Ctrl+K and letters at once (acceptance 2026-10-20, idiot test): the
    // keys come in before the event loop turns, so the field must hold the
    // keyboard as the palette opens, not a tick later. Nothing reaches the
    // board as Vim keys behind it.
    function test_letters_right_after_ctrl_k_go_to_the_field() {
        AppController.currentView = "board";
        const b = tc.win.activeViewItem();
        b.cursorTaskId = "CMDL-2";
        b.cursorVisible = true;
        const cmd = popup("CommandPalette");
        tc.win.focusActiveView();
        wait(20);
        // No wait between them: one tick.
        keyClick(Qt.Key_K, Qt.ControlModifier);
        keyClick(Qt.Key_J);
        keyClick(Qt.Key_X);
        keyClick(Qt.Key_K);
        verify(cmd.opened, "Ctrl+K did not open the palette");
        compare(byName(cmd.contentItem, "cmd-field").text, "jxk", "the letters missed the field");
        compare(b.cursorTaskId, "CMDL-2", "j / k moved the board's cursor behind the palette");
        cmd.close();
        tryCompare(cmd, "opened", false);
        // QtTest's keyClick turns the event loop, which hid a field focused
        // a tick late (Qt.callLater); key presses already queued behind Ctrl+K (a slow
        // open, a Debug build) are not so patient. The field must hold the
        // keyboard by the time open() returns, before any tick.
        tc.win.focusActiveView();
        wait(20);
        // As on the first Ctrl+K of a session: the palette's scope does not
        // yet remember the field (later ones did, which hid this).
        byName(cmd.contentItem, "cmd-field").focus = false;
        cmd.open();
        verify(byName(cmd.contentItem, "cmd-field").activeFocus,
               "the field had no keyboard as the palette opened: " + tc.win.activeFocusItem);
        const t = AppController.taskById("CMDL-2");
        verify(t && t.id === "CMDL-2", "x deleted the task behind the palette");
        compare(AppController.statusCategory(t.status), "todo", "x acted on the board behind the palette");
        verify(!AppController.isTaskSelected("CMDL-2"), "x selected the task behind the palette");
        cmd.close();
    }

    // Ctrl+K again closes the line.
    function test_ctrl_k_again_closes() {
        const cmd = openLine();
        keyClick(Qt.Key_K, Qt.ControlModifier);
        tryCompare(cmd, "opened", false);
    }

    // Ctrl+Enter: everything found, as a list in Tasks.
    function test_typing_and_pasting_an_alternative_target_the_same_two_cards() {
        const query = "status:blocked checkout or cmdlprobe status:todo";
        const cmd = openLine();
        for (const ch of query) keyClick(ch);
        for (let pass = 0; pass < 2; pass++) {
            if (pass) cmd.openWith(query);
            compare(cmd._parse.query, query);
            compare(cmd._parse.total, 2);
            compare(cmd.chips.length, 0);
            const done = indexOfAction(cmd, "doneFound");
            verify(done >= 0);
            compare(cmd._matches[done].ids.slice().sort().join(","), "CMDL-1,CMDL-2");
            compare(cmd._matches[done].label, I18n.count(2, "cmd.doneFound"));
            verify(indexOfAction(cmd, "saveView") > 0);
        }
        // Local IDs in links are case-sensitive, even inside a group.
        cmd.openWith("id:CMDL-1 or cmdlprobe status:todo");
        compare(cmd._parse.total, 2);
        cmd.openWith("id:cmdl-1 or cmdlprobe status:todo");
        compare(cmd._parse.tasks.map(row => row.id).join(","), "CMDL-2");
    }

    function test_no_bulk_changes_from_a_half_typed_or_empty_quote() {
        const cmd = openLine();
        for (const query of ['"', '""', '"  "', '"cmdlprobe', 'cmdlprobe OR ""']) {
            cmd.openWith(query);
            compare(cmd._parse.total, 0, query);
            compare(indexOfAction(cmd, "doneFound"), -1, query);
            compare(indexOfAction(cmd, "unblock"), -1, query);
        }
    }

    function test_found_action_rechecks_membership_after_a_background_change() {
        const cmd = openLine();
        cmd.openWith("cmdlprobe status:blocked");
        const done = indexOfAction(cmd, "doneFound");
        verify(done >= 0);
        cmd._selectedIdx = done;
        const updated = AppController.taskById("CMDL-3");
        updated.status = "todo";
        AppController.saveTask(updated);
        cmd.activateSelected();
        verify(cmd.opened);
        compare(cmd._parse.total, 1);
        compare(AppController.taskById("CMDL-1").status, "blocked");
        compare(AppController.taskById("CMDL-3").status, "todo");
    }

    function test_opening_the_found_list_leaves_the_previous_priority_view_only_on_accept() {
        const views = byName(tc.win.contentItem, "saved-views-host");
        const id = AppController.saveView("Original P0", {query:"cmdlprobe", priorities:["P0"],
            sort:"manual", archived:false, showDone:false, view:"board"});
        const query = "id:CMDL-3 OR cmdlprobe priority:P3";
        try {
            verify(views.apply(id));
            const cmd = openLine();
            cmd.openWith(query);
            compare(cmd._parse.tasks.map(row => row.id).join(","), "CMDL-3");
            keyClick(Qt.Key_S, Qt.ControlModifier);
            tryCompare(views.nameDialog, "opened", true);
            compare(views.nameDialog.query, query);
            views.nameDialog.close();
            tryCompare(views.nameDialog, "visible", false);
            compare(views.activeId, id);
            verify(tc.win.prioritiesFilter.P0);
            openLine().openWith(query);
            keyClick(Qt.Key_Return, Qt.ControlModifier);
            tryCompare(AppController, "currentView", "list");
            compare(tc.win.searchText, query);
            compare(Object.keys(tc.win.prioritiesFilter).length, 0);
            compare(views.activeId, "");
        } finally {
            views.clear();
            AppController.deleteSavedView(id);
            AppController.currentView = "board";
        }
    }

    function test_ctrl_enter_shows_all_as_a_list() {
        const cmd = openLine();
        type("block ");
        tryVerify(function () { return cmd._parse.total >= 2; }, 1000);
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        tryCompare(cmd, "opened", false);
        tryCompare(AppController, "currentView", "list");
        verify(tc.win.searchText.indexOf("status:blocked") >= 0, tc.win.searchText);
        tc.win.searchText = "";
        AppController.currentView = "board";
    }

    // The task the cursor was on has its own group, on an empty line.
    function test_date_commands_open_the_picker_for_every_selected_task() {
        AppController.currentView = "board";
        const ids = ["CMDL-1", "CMDL-3"];
        for (const action of ["due", "schedule"]) {
            AppController.setSelectedTaskIds(ids);
            const cmd = openLine();
            verify(cmd._contextActions("").every(e => !["timer", "branch", "external"].includes(e.action)));
            const choice = indexOfAction(cmd, action);
            verify(choice >= 0);
            cmd._selectedIdx = choice;
            keyClick(Qt.Key_Return);
            const picker = findChild(tc.win, "schedule-popup");
            tryCompare(picker, "opened", true);
            compare(picker.field, action === "due" ? "due" : "scheduled");
            compare(picker.taskIds.join(","), ids.join(","));
            keyClick(Qt.Key_Escape);
            tryCompare(picker, "visible", false);
            verify(!AppController.taskById("CMDL-1").scheduledHasTime);
        }
    }

    function test_timer_has_one_destination_and_esc_keeps_the_current_run() {
        AppController.currentView = "board";
        AppController.setSelectedTaskIds(["CMDL-1", "CMDL-2"]);
        tc.win.runShortcut("task.timer");
        verify(!AppController.runningTimer().id);
        TaskTimer.request(tc.win, "CMDL-1", true);
        compare(AppController.runningTimer().id, "CMDL-1");
        TaskTimer.request(tc.win, "CMDL-2", true);
        tryVerify(() => TaskTimer.prompt && TaskTimer.prompt.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(TaskTimer.prompt, "visible", false);
        compare(AppController.runningTimer().id, "CMDL-1");
        AppController.stopTaskTimer("CMDL-1", AppController.activeProfileId);
    }

    function test_rename_focuses_the_visible_title() {
        AppController.currentView = "board";
        AppController.setSelectedTaskIds(["CMDL-2"]);
        tc.win.runShortcut("task.rename");
        const title = findChild(tc.win, "task-doc-title");
        tryCompare(title, "activeFocus", true);
        compare(title.cursorPosition, title.length);
        findChild(tc.win, "task-doc").close();
    }

    function test_the_selected_task_has_its_actions() {
        AppController.currentView = "board";
        const b = tc.win.activeViewItem();
        b.cursorTaskId = "CMDL-2";
        b.cursorVisible = true;
        const cmd = openLine();
        verify(cmd._matches.length > 0);
        compare(cmd._matches[0].kind, "action");
        compare(cmd._matches[0].ids[0], "CMDL-2");
        cmd.close();
    }
}
