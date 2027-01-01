// Preview and edit the original private task note alongside the list.
// Only an explicit action opens the whole task or creates a separate note.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskNotes"
    when: windowShown

    property var win: null
    property var panel: null
    readonly property var doc: tc.win ? tc.win.taskDoc : null
    property string home: ""
    property string owner: ""
    property string regular: ""
    property string local: ""
    property string jira: ""
    property string other: ""
    readonly property string original: "raw header\r\n" + "log record\r\n".repeat(280) + "before reTryToken after\r\nlast"

    function byTitle(title) {
        const model = AppController.tasks;
        const name = model.roleOf("title"), id = model.roleOf("id");
        for (let i = 0; i < model.rowCount(); ++i) {
            if (model.data(model.index(i, 0), name) === title) return model.data(model.index(i, 0), id);
        }
        fail("Missing " + title);
        return "";
    }

    function initTestCase() {
        tc.home = AppController.activeProfileId;
        const tasks = [
            {id:"TN-1", title:"Auth timeout", desc:"DescriptionOnly", local:{notes:tc.original}},
            {id:"TN-2", title:"Server", externalProvider:"jira", externalId:"PAY-491",
             externalUrl:"https://jira.example.invalid/alpha/browse/PAY-491", desc:"Shared body", local:{notes:"Check the queue"}},
            {id:"TN-3", title:"Server #181 | API/backend", externalProvider:"jira", externalId:"PAY-491",
             externalUrl:"https://jira.example.invalid/beta/browse/PAY-491", desc:"Keep this intact", local:{notes:"Check the runner"}},
            {id:"TN-4", title:"Empty", desc:"not a note", local:{notes:"  \n "}}
        ];
        const profile = { id:"notes-probe", name:"Task notes", color:"#53cc86",
            statuses:[{id:"todo",name:"To Do",color:"#aaaaaa"}, {id:"done",name:"Done",color:"#aaaaaa"}],
            tasks:tasks.map(t => Object.assign({status:"todo",priority:"P2"},t)) };
        compare(AppController.importProfileFromJson(JSON.stringify({profile}), true), "");
        tc.owner = AppController.activeProfileId;
        verify(tc.owner && tc.owner !== tc.home);
        tc.local = byTitle("Auth timeout");
        const model = AppController.tasks;
        for (let i = 0; i < model.rowCount(); ++i) {
            const idx = model.index(i, 0);
            const url = model.data(idx, model.roleOf("externalUrl")) || "";
            if (url.includes("/alpha/")) tc.jira = model.data(idx, model.roleOf("id"));
            if (url.includes("/beta/")) tc.other = model.data(idx, model.roleOf("id"));
        }
        verify(tc.jira && tc.other && tc.jira !== tc.other);
        tc.regular = AppController.newNote("Notebook", "");
        AppController.setNoteBody(tc.regular, "A separate note");
        const component = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(component, "status", Component.Ready, 5000);
        tc.win = component.createObject(null);
        tc.win.width = 1240;
        tc.win.height = 720;
        wait(1100);
        tc.win.requestActivate();
        AppController.currentView = "notes";
        tryVerify(() => !!findChild(tc.win.contentItem, "notes-list-pane"), 4000);
        tc.panel = findChild(tc.win.contentItem, "notes-list-pane");
        verify(tc.panel.visible);
    }

    function init() {
        AppController.activeNoteId = tc.regular;
        AppController.setTaskLocalNotes(tc.local, tc.original);
        AppController.setTaskLocalNotes(tc.jira, "Check the queue");
        AppController.setTaskLocalNotes(tc.other, "Check the runner");
        AppController.setArchived(tc.jira, false);
        tc.panel.setFilter("");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskNoteCount === 3);
        compare(tc.panel.taskRows.length, 0, "the collapsed group has no previews");
    }
    function cleanup() {
        if (tc.doc && tc.doc.opened) tc.doc.close();
        if (tc.panel) {
            tc.panel.leaveTaskNotes();
            tc.panel.setFilter("");
        }
        findChild(tc.win, "toast").clear();
    }
    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
        if (tc.home) AppController.activeProfileId = tc.home;
        if (tc.owner && tc.owner !== tc.home) AppController.deleteProfile(tc.owner);
    }

    // The result signal precedes layout. A copy can also close the task
    // and restore the Notes pane in this same frame. Click the rendered
    // target once, after its containing layout has positioned it.
    function clickInWindow(item, button = Qt.LeftButton) {
        tryVerify(() => item && item.visible && item.enabled && item.width > 0 && item.height > 0);
        waitForPolish(item.parent);
        waitForRendering(item, 350);
        waitForPolish(item.parent);
        const p = item.mapToItem(tc.win.contentItem, item.width / 2, item.height / 2);
        verify(p.x > 0 && p.y > 0 && p.x < tc.win.width && p.y < tc.win.height, item.objectName + " " + p);
        mouseClick(item, item.width / 2, item.height / 2, button);
    }

    function control(name) {
        let item = null;
        tryVerify(() => {
            item = findChild(tc.win.contentItem, name);
            return !!item && item.visible && item.width > 0 && item.height > 0;
        }, 4000, name);
        return item;
    }
    function preview(id) {
        tryCompare(tc.panel, "taskCursor", id);
        const editor = control("task-note-editor");
        tryCompare(editor.source, "text", AppController.taskLocalNotes(id).replace(/\r\n/g, "\n"));
        verify(!tc.win._taskOpen);
        return editor;
    }
    function enterTaskNotes() {
        verify(!tc.panel.taskScope);
        clickInWindow(control("task-notes-toggle"));
        tryVerify(() => tc.panel.taskScope && tc.panel.tasksExpanded && tc.panel.listFocused && !tc.panel.taskSearchBusy);
        compare(tc.panel.displayRows.length, 3);
        verify(tc.panel.displayRows.every(r => r.kind === "taskNote"));
        preview(tc.panel.taskRows[0].id);
        // The scope replaces the notebook heading and takes a wider column.
        // Move the real pointer only after its new rows have been laid out.
        waitForPolish(tc.panel.parent);
        waitForRendering(tc.panel, 500);
        waitForPolish(tc.panel.parent);
    }

    function test_collapsed_count_ignores_blank_notes_and_pending_previews() {
        AppController.setTaskLocalNotes(tc.local, "   \n\t   ");
        AppController.setTaskLocalNotes(tc.jira, "\n   Work in progress   \n");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskNoteCount === 2);
        compare(tc.panel.taskRows.length, 0);
        tc.panel.toggleTaskNotes();
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        verify(tc.panel.taskRows.some(row => row.id === tc.jira));
        verify(!tc.panel.taskRows.some(row => row.id === tc.local));
        tc.panel.leaveTaskNotes();
        tc.panel.toggleTaskNotes();
        tc.panel.leaveTaskNotes();
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskNoteCount === 2);
        compare(tc.panel.taskRows.length, 0);
        compare(tc.panel.taskCursor, "");
        compare(AppController.activeNoteId, tc.regular);
    }

    function test_open_and_step_while_first_previews_are_pending() {
        tc.panel.toggleTaskNotes();
        verify(tc.panel.taskSearchBusy);
        tc.panel.step(1);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskCursor === tc.panel.taskRows[1].id);
        tc.panel.leaveTaskNotes();
        tc.panel.toggleTaskNotes();
        verify(tc.panel.taskSearchBusy);
        tc.panel.openSelected();
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
        tryCompare(preview(tc.panel.taskRows[0].id).editor, "activeFocus", true);
    }

    function test_arrows_preview_enter_edits_and_escape_returns_to_the_notebook() {
        enterTaskNotes();
        const first = tc.panel.taskRows[0].id;
        const second = tc.panel.taskRows[1].id;
        keyClick(Qt.Key_Down);
        preview(second);
        verify(tc.panel.listFocused);
        keyClick(Qt.Key_Up);
        const field = preview(first).editor;
        keyClick(Qt.Key_Return);
        tryCompare(field, "activeFocus", true);
        verify(!tc.win._taskOpen);
        keyClick(Qt.Key_Escape);
        tryVerify(() => tc.panel.listFocused);
        compare(tc.panel.taskCursor, first);
        keyClick(Qt.Key_Escape);
        tryCompare(tc.panel, "taskScope", false);
        compare(tc.panel.taskCursor, "");
        verify(tc.panel.displayRows.some(r => r.kind === "note" && r.note.id === tc.regular));
        compare(AppController.activeNoteId, tc.regular);
        compare(AppController.noteBody(tc.regular), "A separate note");
    }

    function test_scoped_search_stays_scoped_when_nothing_matches() {
        enterTaskNotes();
        tc.panel.focusFilter();
        tc.panel.setFilter("Notebook");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 0);
        compare(tc.panel.displayRows.length, 0);
        verify(tc.panel.taskScope);
        compare(tc.panel.taskCursor, "");
        verify(!tc.panel.reader);
        verify(control("task-notes-no-results").visible);
        compare(tc.panel.deleteTargetKind(), "");
        keyClick(Qt.Key_Escape);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.displayRows.length === 3);
        compare(tc.panel.filter, "");
        verify(tc.panel.taskScope);
        clickInWindow(control("task-notes-toggle"));
        tryCompare(tc.panel, "taskScope", false);
        compare(AppController.activeNoteId, tc.regular);
    }

    function test_search_opens_at_the_matching_word_even_when_enter_is_immediate() {
        const count = AppController.notes.rowCount();
        tc.panel.focusFilter();
        tc.panel.setFilter("timeout retrytoken");
        keyClick(Qt.Key_Enter);
        const notes = preview(tc.local);
        const field = notes.editor;
        tryCompare(field, "selectedText", "reTryToken");
        tryVerify(() => {
            const rect = field.cursorRectangle;
            const top = field.mapToItem(notes, 0, rect.y).y;
            return top >= -1 && top + rect.height <= notes.height + 1;
        });
        keyClick("x");
        keyClick(Qt.Key_Escape);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 0);
        compare(tc.panel.filter, "timeout retrytoken");
        compare(AppController.taskLocalNotes(tc.local), tc.original.replace("reTryToken", "x"));
        compare(AppController.taskById(tc.local).desc, "DescriptionOnly");
        compare(AppController.notes.rowCount(), count);
    }

    function test_linked_tickets_show_the_same_key_and_open_the_chosen_jira() {
        const note = AppController.newNote("Server follow-up", "");
        try {
            AppController.setNoteBody(note, "See PAY-491");
            AppController.activeNoteId = note;
            const first = control("note-task-" + tc.jira);
            const second = control("note-task-" + tc.other);
            verify(first.text.includes("PAY-491") && first.text.includes("jira.example.invalid/alpha"));
            verify(second.text.includes("PAY-491") && second.text.includes("jira.example.invalid/beta"));
            verify(second.tip.startsWith("PAY-491 "));
            clickInWindow(second);
            tryCompare(tc.doc, "taskId", tc.other);
            tryCompare(tc.doc, "opened", true);
        } finally {
            if (tc.doc?.opened) tc.doc.close();
            AppController.activeNoteId = tc.regular;
            AppController.deleteNote(note);
        }
    }

    function test_jira_notes_search_includes_archived_and_opens_exact_instance() {
        AppController.setArchived(tc.jira, true);
        tc.panel.setFilter("PAY-491 Check");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        const a = tc.panel.taskRows.find(r => r.id === tc.jira);
        const b = tc.panel.taskRows.find(r => r.id === tc.other);
        verify(a.archived);
        compare(a.instance, "jira.example.invalid/alpha");
        compare(b.instance, "jira.example.invalid/beta");
        compare(b.excerpt, "Check the runner");
        clickInWindow(control("task-note-row-" + tc.other));
        preview(tc.other);
        clickInWindow(control("task-note-open-task"));
        tryCompare(tc.doc, "taskId", tc.other);
        const field = findChild(tc.doc, "task-doc-notes-editor").editor;
        tryCompare(field, "selectedText", "Check");
        keyClick(Qt.Key_A, Qt.ControlModifier);
        keyClick(Qt.Key_Backspace);
        tc.doc.close();
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 1);
        compare(tc.panel.taskRows[0].id, tc.jira);
        compare(AppController.taskLocalNotes(tc.other), "");
        compare(AppController.taskById(tc.other).desc, "Keep this intact");
        compare(AppController.taskLocalNotes(tc.jira), "Check the queue");
    }

    function test_inline_edits_follow_the_original_task_when_switching_rows_and_returning() {
        enterTaskNotes();
        tc.panel.focusFilter();
        tc.panel.setFilter("PAY-491");
        keyClick(Qt.Key_Return);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        const first = tc.panel.taskRows[0].id, second = tc.panel.taskRows[1].id;
        const before = AppController.taskLocalNotes(first), untouched = AppController.taskLocalNotes(second);
        const field = preview(first).editor;
        tryCompare(field, "activeFocus", true);
        keyClick(Qt.Key_End);
        keyClick("x");
        // Move before the debounce timer fires.
        keyClick(Qt.Key_Escape);
        tryVerify(() => tc.panel.listFocused);
        keyClick(Qt.Key_Down);
        preview(second);
        compare(AppController.taskLocalNotes(first), before + "x");
        compare(AppController.taskLocalNotes(second), untouched);
        clickInWindow(control("task-notes-toggle"));
        tryCompare(tc.panel, "taskScope", false);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskNoteCount === 3);
        compare(tc.panel.taskRows.length, 0);
        enterTaskNotes();
        clickInWindow(control("task-note-row-" + first));
        preview(first);
        compare(AppController.noteBody(tc.regular), "A separate note");
    }

    function test_clipboard_back_and_mixed_results_follow_the_visible_selection() {
        enterTaskNotes();
        tc.panel.focusFilter();
        tc.panel.setFilter("runner");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskCursor === tc.other);
        keyClick(Qt.Key_Down);
        tryVerify(() => tc.panel.listFocused);
        AppController.copyToClipboard("before");
        keyClick(Qt.Key_C, Qt.ControlModifier);
        compare(AppController.clipboardText(), "Check the runner");
        tc.win.mouseNav(-1);
        tryVerify(() => !tc.panel.taskSearchBusy && !tc.panel.filter && tc.panel.taskScope);
        tc.win.mouseNav(-1);
        tryVerify(() => !tc.panel.taskScope && !tc.panel.taskCursor);
        compare(AppController.currentView, "notes");
        // Moving onto the already active ordinary note does not fire
        // activeNoteChanged. The document still has to switch back.
        tc.panel.focusFilter();
        tc.panel.setFilter("a");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length > 0);
        const last = tc.panel.taskRows[tc.panel.taskRows.length - 1];
        tc.panel.showTaskNote(last, false);
        tc.panel.focusList();
        keyClick(Qt.Key_Down);
        tryVerify(() => !tc.panel.taskCursor && !tc.panel.reader);
        compare(AppController.activeNoteId, tc.regular);
        verify(control("notes-document").visible);
    }

    function test_last_deletion_cannot_fall_through_to_an_ordinary_note() {
        AppController.setTaskLocalNotes(tc.local, "");
        AppController.setTaskLocalNotes(tc.jira, "");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskNoteCount === 1);
        compare(tc.panel.taskRows.length, 0);
        clickInWindow(control("task-notes-toggle"));
        preview(tc.other);
        keyClick(Qt.Key_Delete);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskScope && !tc.panel.taskCursor);
        compare(AppController.taskLocalNotes(tc.other), "");
        verify(!tc.panel.listFocused);
        compare(control("task-notes-no-results").title, I18n.t("notes.noTaskNotes"));
        keyClick(Qt.Key_Delete);
        compare(AppController.noteBody(tc.regular), "A separate note");
        compare(AppController.taskById(tc.other).desc, "Keep this intact");
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 1);
        preview(tc.other);
        compare(AppController.taskLocalNotes(tc.other), "Check the runner");
        compare(AppController.noteBody(tc.regular), "A separate note");
    }

    function test_emptying_the_editor_then_escaping_drops_its_old_preview() {
        enterTaskNotes();
        tc.panel.showTaskNote(tc.panel.taskRows.find(r => r.id === tc.other), true);
        const field = preview(tc.other).editor;
        tryCompare(field, "activeFocus", true);
        keyClick(Qt.Key_A, Qt.ControlModifier);
        keyClick(Qt.Key_Backspace);
        tryVerify(() => AppController.taskLocalNotes(tc.other) === "" && !tc.panel.taskSearchBusy);
        verify(field.activeFocus);
        keyClick(Qt.Key_Escape);
        tryVerify(() => tc.panel.listFocused && !tc.panel.taskSearchBusy && !!tc.panel.taskCursor
            && tc.panel.taskCursor !== tc.other && tc.panel.taskRows.length === 2);
        preview(tc.panel.taskCursor);
        compare(AppController.taskById(tc.other).desc, "Keep this intact");
    }

    function test_delete_then_ctrl_z_changes_only_the_selected_task_note() {
        enterTaskNotes();
        const id = tc.panel.taskCursor;
        const before = AppController.taskLocalNotes(id);
        const desc = AppController.taskById(id).desc;
        const count = AppController.tasks.rowCount();
        compare(tc.panel.deleteTargetKind(), "taskNote");
        keyClick(Qt.Key_Delete);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        compare(AppController.taskLocalNotes(id), "");
        compare(AppController.taskById(id).desc, desc);
        compare(AppController.tasks.rowCount(), count);
        compare(AppController.noteBody(tc.regular), "A separate note");
        tryVerify(() => tc.panel.listFocused);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
        compare(AppController.taskLocalNotes(id), before);
        compare(AppController.noteBody(tc.regular), "A separate note");
    }

    function test_toolbar_copies_note_text_and_toast_restores_it_to_the_correct_jira() {
        const count = AppController.notes.rowCount();
        enterTaskNotes();
        clickInWindow(control("task-note-row-" + tc.other));
        preview(tc.other);
        clickInWindow(control("task-note-copy"));
        compare(AppController.clipboardText(), "Check the runner");
        compare(AppController.notes.rowCount(), count);
        const toast = findChild(tc.win, "toast");
        toast.clear();
        clickInWindow(control("task-note-delete"));
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        compare(AppController.taskLocalNotes(tc.other), "");
        compare(AppController.taskLocalNotes(tc.jira), "Check the queue");
        compare(AppController.taskById(tc.other).desc, "Keep this intact");
        compare(AppController.noteBody(tc.regular), "A separate note");
        tryCompare(toast, "actionLabel", I18n.t("undo.action"));
        const stack = findChild(toast, "toast-stack");
        tryVerify(() => !!findChild(stack, "toast-card"));
        const card = findChild(stack, "toast-card");
        tryCompare(card, "opacity", 1);
        clickInWindow(findChild(card, "toast-action"));
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
        compare(AppController.taskLocalNotes(tc.other), "Check the runner");
        compare(AppController.taskLocalNotes(tc.jira), "Check the queue");
        compare(AppController.notes.rowCount(), count);
    }

    function test_one_click_on_hover_removes_only_that_row_and_preserves_the_reader() {
        enterTaskNotes();
        const previous = tc.panel.taskCursor;
        const initial = AppController.taskLocalNotes(previous);
        const id = previous === tc.other ? tc.jira : tc.other;
        const before = AppController.taskLocalNotes(id);
        const taskCount = AppController.tasks.rowCount();
        const row = control("task-note-row-" + id);
        const point = row.mapToItem(tc.win.contentItem, 0, 0);
        const rowHeight = row.height;
        mouseMove(row, row.width / 2, row.height / 2);
        const action = control("task-note-trash-" + id);
        tryCompare(action, "enabled", true);
        mouseMove(action, action.width / 2, action.height / 2);
        waitForPolish(row);
        verify(action.visible);
        compare(row.height, rowHeight);
        compare(row.mapToItem(tc.win.contentItem, 0, 0), point);
        compare(tc.panel.taskCursor, previous);
        mouseClick(action, action.width / 2, action.height / 2);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        compare(AppController.taskLocalNotes(id), "");
        verify(!tc.win._taskOpen);
        compare(AppController.tasks.rowCount(), taskCount);
        compare(AppController.taskLocalNotes(previous), initial);
        compare(AppController.noteBody(tc.regular), "A separate note");
        preview(previous);
        verify(tc.panel.listFocused);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
        compare(AppController.taskLocalNotes(id), before);
        preview(previous);
    }

    function test_delete_neighbor_while_typing_keeps_the_uncommitted_word_and_undo_target() {
        enterTaskNotes();
        clickInWindow(control("task-note-row-" + tc.jira));
        const field = preview(tc.jira).editor;
        const neighbor = control("task-note-row-" + tc.other);
        const initial = AppController.taskLocalNotes(tc.other);
        keyClick(Qt.Key_Return);
        tryCompare(field, "activeFocus", true);
        mouseMove(neighbor, neighbor.width / 2, neighbor.height / 2);
        const action = control("task-note-trash-" + tc.other);
        mouseMove(action, action.width / 2, action.height / 2);
        keyClick(Qt.Key_End);
        keyClick("x");
        // The click comes before the 450 ms autosave. The text belongs to
        // the open note, while the deletion belongs to the other Jira.
        mouseClick(action, action.width / 2, action.height / 2);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        compare(AppController.taskLocalNotes(tc.jira), "Check the queuex");
        compare(AppController.taskLocalNotes(tc.other), "");
        preview(tc.jira);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
        compare(AppController.taskLocalNotes(tc.jira), "Check the queuex");
        compare(AppController.taskLocalNotes(tc.other), initial);
        preview(tc.jira);
    }

    function test_open_then_delete_in_two_clicks_and_double_click_safety() {
        enterTaskNotes();
        const id = tc.panel.taskCursor === tc.other ? tc.jira : tc.other;
        const before = AppController.taskLocalNotes(id);
        clickInWindow(control("task-note-row-" + id));
        preview(id);
        const row = control("task-note-row-" + id);
        mouseMove(row, row.width / 2, row.height / 2);
        const trash = control("task-note-trash-" + id);
        tryCompare(trash, "enabled", true);
        const point = trash.mapToItem(tc.win.contentItem, trash.width / 2, trash.height / 2);
        mouseClick(trash, trash.width / 2, trash.height / 2);
        wait(50);
        mouseClick(tc.win.contentItem, point.x, point.y);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        verify(tc.panel.taskRows.every(row => !!AppController.taskLocalNotes(row.id)));
        compare(AppController.taskLocalNotes(id), "");
        compare(AppController.noteBody(tc.regular), "A separate note");
        verify(!tc.win._taskOpen);
        tc.panel.focusList();
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
        compare(AppController.taskLocalNotes(id), before);
    }

    function test_hover_reads_multiline_text_without_changing_the_open_note() {
        const words = "Check retry after a timeout\n<log>503 & 429</log>\nFollow up with QA";
        AppController.setTaskLocalNotes(tc.other, words);
        tryVerify(() => !tc.panel.taskSearchBusy);
        enterTaskNotes();
        tc.panel.showTaskNote(tc.panel.taskRows.find(r => r.id === tc.jira), false);
        preview(tc.jira);
        const row = control("task-note-row-" + tc.other);
        mouseMove(row, row.width / 2, row.height / 2);
        const tip = findChild(tc.panel, "task-note-peek");
        verify(tip);
        tryCompare(tip, "visible", true);
        compare(tip.text, words);
        verify(tip.task.includes("PAY-491"));
        preview(tc.jira);
        const action = control("task-note-trash-" + tc.other);
        mouseMove(action, action.width / 2, action.height / 2);
        tryCompare(tip, "visible", false);
        compare(AppController.taskLocalNotes(tc.other), words);
        preview(tc.jira);
    }

    function test_context_menu_delete_targets_the_clicked_row() {
        enterTaskNotes();
        const previous = tc.panel.taskCursor;
        const before = AppController.taskLocalNotes(previous);
        const target = previous === tc.other ? tc.jira : tc.other;
        clickInWindow(control("task-note-row-" + target), Qt.RightButton);
        tryVerify(() => tc.win._focusInPopup);
        const onDelete = () => tc.win.activeFocusItem && tc.win.activeFocusItem.objectName === "task-note-menu-delete";
        for (let i = 0; i < 10 && !onDelete(); ++i) keyClick(Qt.Key_Down);
        verify(onDelete());
        keyClick(Qt.Key_Return);
        tryVerify(() => !tc.win._focusInPopup && !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        compare(AppController.taskLocalNotes(target), "");
        compare(AppController.taskLocalNotes(previous), before);
        compare(AppController.noteBody(tc.regular), "A separate note");
        verify(!tc.win._taskOpen);
    }

    function test_stale_removal_never_deletes_new_text_or_creates_an_empty_recovery_copy() {
        const count = AppController.notes.rowCount();
        AppController.setTaskLocalNotes(tc.local, tc.original + "\r\nnewer line");
        const depth = AppController.undoDepth();
        const stale = AppController.saveTaskDocumentText(tc.owner, tc.local,
            {provider:"", externalKey:"", url:"", beforeNotes:tc.original, notes:"", removeNotes:true});
        verify(stale.stale);
        compare(AppController.taskLocalNotes(tc.local), tc.original + "\r\nnewer line");
        const wrongSource = AppController.saveTaskDocumentText(tc.owner, tc.other,
            {provider:"jira", externalKey:"PAY-491", url:AppController.taskById(tc.jira).externalUrl,
             beforeNotes:"Check the runner", notes:"", removeNotes:true});
        verify(wrongSource.stale);
        compare(AppController.taskLocalNotes(tc.other), "Check the runner");
        compare(AppController.undoDepth(), depth);
        compare(AppController.notes.rowCount(), count);
    }

    function test_copy_opens_the_new_note_even_from_a_filtered_task_list() {
        const before = AppController.notes.rowCount();
        tc.panel.focusFilter();
        tc.panel.setFilter("runner");
        keyClick(Qt.Key_Return);
        tryCompare(preview(tc.other).editor, "selectedText", "runner");
        clickInWindow(control("task-note-open-task"));
        tryCompare(tc.doc, "taskId", tc.other);
        const field = findChild(tc.doc, "task-doc-notes-editor").editor;
        tryCompare(field, "selectedText", "runner");
        field.deselect();
        field.insert(field.text.length, " log");
        const copy = findChild(tc.doc, "task-doc-notes-to-note-area");
        clickInWindow(copy);
        tryVerify(() => !tc.doc.opened);
        tryCompare(tc.panel, "filter", "");
        compare(tc.panel.taskCursor, "");
        compare(AppController.notes.rowCount(), before + 1);
        const id = AppController.activeNoteId;
        verify(id && id !== tc.regular);
        verify(AppController.noteBody(id).includes("Server #181 | API/backend"));
        verify(AppController.noteBody(id).includes("Check the runner log"));
        AppController.setNoteBody(id, "Independent copy");
        compare(AppController.taskLocalNotes(tc.other), "Check the runner log");
        compare(AppController.taskById(tc.other).desc, "Keep this intact");
        AppController.activeNoteId = tc.regular;
        AppController.deleteNote(id);
    }

    function test_new_query_and_profile_invalidate_pending_hits() {
        tc.panel.setFilter("retrytoken");
        tc.panel.setFilter("DescriptionOnly");
        tryCompare(tc.panel, "taskSearchBusy", false);
        compare(tc.panel.taskRows.length, 0);
        tc.panel.setFilter("PAY-491");
        tryVerify(() => tc.panel.taskRows.length === 2);
        const stale = tc.panel.taskRows[0];
        tc.panel.setFilter("runner");
        const fresh = AppController.createProfile("Another working set");
        try {
            AppController.activeProfileId = fresh;
            tc.win.openTaskNote(stale.id, stale.profile, stale);
            verify(!tc.doc.opened);
            tryVerify(() => tc.panel.taskRows.every(r => r.profile === fresh));
        } finally {
            AppController.activeProfileId = tc.owner;
            AppController.deleteProfile(fresh);
            AppController.currentView = "notes";
        }
    }

    function test_switching_profile_during_typing_keeps_the_edit_on_its_original_task() {
        tc.panel.focusFilter();
        tc.panel.setFilter("runner");
        keyClick(Qt.Key_Return);
        const field = preview(tc.other).editor;
        tryCompare(field, "selectedText", "runner");
        keyClick("x");
        // createProfile switches immediately. No blur or debounce before the switch.
        const fresh = AppController.createProfile("Separate inbox");
        try {
            verify(fresh && fresh !== tc.owner);
            compare(AppController.activeProfileId, fresh);
            tryCompare(tc.panel, "taskCursor", "");
            const editor = findChild(tc.win.contentItem, "task-note-editor");
            verify(!editor || !editor.visible);
            verify(!tc.doc.opened);
        } finally {
            AppController.activeProfileId = tc.owner;
            if (fresh && fresh !== tc.owner) AppController.deleteProfile(fresh);
            AppController.currentView = "notes";
        }
        compare(AppController.taskLocalNotes(tc.other), "Check the x");
        compare(AppController.taskLocalNotes(tc.jira), "Check the queue");
        compare(AppController.noteBody(tc.regular), "A separate note");
    }
}
