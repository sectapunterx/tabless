// Regressions from the 2026-09-30 audit, tasks area, B tier: quick capture,
// the board's keyboard moves under a sort and the timeline's row cache. Each
// case names the finding it pins.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "AuditTasksB"
    when: windowShown
    visible: true
    width: 1400
    height: 900

    Item { id: host; anchors.fill: parent }

    readonly property string probe: "auditprobeb"
    property var seeded: []

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    function addTask(status, fields) {
        const d = AppController.newTaskDraft(status);
        d._isNew = true;
        d.title = tc.probe + " " + (fields && fields.title ? fields.title : "card");
        for (const k in (fields || {})) if (k !== "title") d[k] = fields[k];
        verify(AppController.saveTask(d), "seed save");
        tc.seeded.push(d.id);
        return d.id;
    }

    function cleanup() {
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteTask(tc.seeded[i]);
        tc.seeded = [];
        AppController.clearPendingUndo();
    }

    // The tasks whose title starts with the probe, by title.
    function probeTasks() {
        const out = {};
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) {
            const t = AppController.taskById(String(m.data(m.index(i, 0), Qt.UserRole + 1)));
            if (String(t.title).indexOf(tc.probe) >= 0) out[t.title] = t;
        }
        return out;
    }

    function capture(text) {
        const before = probeTasks();
        const qc = make('import TodoCpp; QuickCapturePopup { }');
        qc.open();
        tryVerify(() => qc.opened);
        const input = findChild(qc, "qc-input");
        input.forceActiveFocus();
        input.text = text;
        input.cursorPosition = input.text.length;
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        tryVerify(() => !qc.opened);
        const after = probeTasks();
        let made = null;
        for (const k in after) if (!before[k]) made = after[k];
        verify(made !== null, "capture made no task for: " + text);
        tc.seeded.push(made.id);
        return made;
    }

    function test_capture_uses_default_open_column_and_honours_explicit_done() {
        const before = AppController.appSettingsJson;
        const settings = JSON.parse(before || "{}");
        settings.tasks = Object.assign({}, settings.tasks || {}, {defaultStatus: "prog"});
        try {
            AppController.appSettingsJson = JSON.stringify(settings);
            compare(capture(tc.probe + " preferred").status, "prog");
            const qc = make('import TodoCpp; QuickCapturePopup { }');
            qc.openIn("done");
            tryVerify(() => qc.opened);
            compare(qc._status, "done");
            qc.close();
            tryVerify(() => !qc.opened);
            settings.tasks.defaultStatus = "done";
            AppController.appSettingsJson = JSON.stringify(settings);
            const t = capture(tc.probe + " changed workflow");
            verify(AppController.statusCategory(t.status) !== "done");
            compare(t.status, AppController.newTaskDraft("").status);
        } finally {
            AppController.appSettingsJson = before;
        }
    }

    // ── TASKS-7: a link in quick capture stays whole ──
    function test_quick_capture_keeps_a_link_whole() {
        const t = capture(tc.probe + " review https://github.com/sectapunterx/larra/pull/12");
        compare(t.title, tc.probe + " review https://github.com/sectapunterx/larra/pull/12");
        compare(t.desc, "");
        const u = capture(tc.probe + " read docs at http://example.com // later");
        compare(u.title, tc.probe + " read docs at http://example.com");
        compare(u.desc, "later");
    }

    // ── TASKS-8: a version number is not a due date ──
    function test_quick_capture_keeps_a_version_number() {
        const t = capture(tc.probe + " release 1.2.3 notes");
        compare(t.title, tc.probe + " release 1.2.3 notes");
        verify(!(t.dueAt && t.dueAt.getTime && !isNaN(t.dueAt.getTime())), "1.2.3 set a due date: " + t.dueAt);
        const u = capture(tc.probe + " read section 4.2 of the spec");
        compare(u.title, tc.probe + " read section 4.2 of the spec");
    }

    // ── TASKS-22: a ticket key another task holds stays in the title ──
    function test_a_taken_ticket_key_stays_in_the_title() {
        const holder = AppController.newTaskDraft("todo");
        holder._isNew = true;
        holder.id = "QAB-101";
        holder.title = tc.probe + " the ticket";
        verify(AppController.saveTask(holder));
        tc.seeded.push("QAB-101");
        const t = capture("QAB-101 " + tc.probe + " follow up with QA");
        verify(t.id !== "QAB-101", "the holder's id was reused");
        compare(t.title, "QAB-101 " + tc.probe + " follow up with QA");
        compare(AppController.taskById("QAB-101").title, tc.probe + " the ticket");
        // A free key still becomes the id and leaves the title.
        AppController.deleteTask("QAB-102");
        const f = capture("QAB-102 " + tc.probe + " fresh ticket");
        compare(f.id, "QAB-102");
        compare(f.title, tc.probe + " fresh ticket");
    }

    // ── IDIOT-SHELL-3: Esc keeps what was typed for the next open ──
    function test_quick_capture_keeps_its_draft_on_escape() {
        const qc = make('import TodoCpp; QuickCapturePopup { }');
        qc.open();
        tryVerify(() => qc.opened);
        const input = findChild(qc, "qc-input");
        input.forceActiveFocus();
        input.text = tc.probe + " call the bank";
        keyClick(Qt.Key_Escape);
        tryVerify(() => !qc.opened);
        qc.open();
        tryVerify(() => qc.opened);
        compare(input.text, tc.probe + " call the bank");
        // A created task leaves no draft behind.
        input.cursorPosition = input.text.length;
        keyClick(Qt.Key_Return);
        tryVerify(() => !qc.opened);
        const made = probeTasks()[tc.probe + " call the bank"];
        verify(!!made, "Enter made no task");
        tc.seeded.push(made.id);
        qc.open();
        tryVerify(() => qc.opened);
        compare(input.text, "");
        qc.close();
    }

    // ── IDIOT-SHELL-6: the "N lines" question answers to Enter / Shift+Enter ──
    function test_pasted_lines_are_answered_from_the_keyboard() {
        const qc = make('import TodoCpp; QuickCapturePopup { }');
        qc.open();
        tryVerify(() => qc.opened);
        const input = findChild(qc, "qc-input");
        input.forceActiveFocus();
        input.text = tc.probe + " one
" + tc.probe + " two
" + tc.probe + " three";
        input.cursorPosition = input.text.length;
        keyClick(Qt.Key_Return);
        verify(qc._askLines, "the question did not come up");
        keyClick(Qt.Key_Tab);
        verify(qc.opened, "Tab made one task behind the question");
        input.forceActiveFocus();
        keyClick(Qt.Key_Return);
        tryVerify(() => !qc.opened);
        const got = probeTasks();
        for (const w of ["one", "two", "three"]) {
            verify(!!got[tc.probe + " " + w], "no task for line " + w);
            tc.seeded.push(got[tc.probe + " " + w].id);
        }
    }

    // ── IDIOT-SHELL-16: a wall of text is not a title; spaces get a word ──
    function test_quick_capture_caps_the_title_and_hints_on_blank() {
        const qc = make('import TodoCpp; QuickCapturePopup { }');
        qc.open();
        tryVerify(() => qc.opened);
        const input = findChild(qc, "qc-input");
        input.forceActiveFocus();
        input.text = "   ";
        keyClick(Qt.Key_Return);
        verify(qc.opened);
        verify(findChild(qc, "qc-hint").text.length > 0, "Enter on spaces said nothing");
        qc.close();
        tryVerify(() => !qc.opened);
        const t = capture(tc.probe + " " + "x".repeat(400));
        compare(t.title.length, qc.maxTitleLength);
        verify(t.desc.length > 100, "the rest did not go to the description");
    }

    // ── TASKS-1: a keyboard move under a sort leaves the manual order alone ──
    function test_shift_k_under_a_sort_keeps_the_manual_order() {
        const k1 = addTask("todo", { title: "kb one", priority: "P1" });
        const k2 = addTask("todo", { title: "kb two", priority: "P3" });
        const k3 = addTask("todo", { title: "kb three", priority: "P0" });
        const b = make('import TodoCpp; KanbanBoard { anchors.fill: parent }');
        b.searchText = tc.probe + " kb";
        wait(0);
        const todoIds = () => b._visibleByColumn().filter(c => c.statusId === "todo")[0].ids.slice();
        const manual = todoIds();
        compare(manual, [k3, k2, k1], "new cards go on top");
        b.sortMode = "priority";
        wait(0);
        compare(todoIds(), [k3, k1, k2]);
        const notices = make('import QtTest; import TodoCpp; SignalSpy { target: AppController; signalName: "toast" }');
        b.cursorTaskId = k1;
        b.cursorVisible = true;
        b.moveCursorCard(0, -1);
        wait(0);
        compare(notices.count, 1, "the refusal says why");
        b.sortMode = "manual";
        wait(0);
        compare(todoIds(), manual, "Shift+K under a sort rewrote the manual order");
    }

}
