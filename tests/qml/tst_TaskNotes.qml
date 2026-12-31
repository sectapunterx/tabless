// The list shows the note on the original task. A result never becomes
// a duplicate document, or a delete target for the regular note behind it.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskNotes"
    when: windowShown

    property var win: null
    property var panel: null
    property var doc: null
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
             externalUrl:"https://first.example.invalid/browse/PAY-491", desc:"Shared body", local:{notes:"Check the queue"}},
            {id:"TN-3", title:"Server #181 | API/backend", externalProvider:"jira", externalId:"PAY-491",
             externalUrl:"https://second.example.invalid/browse/PAY-491", desc:"Keep this intact", local:{notes:"Check the runner"}},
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
            if (url.includes("first.example")) tc.jira = model.data(idx, model.roleOf("id"));
            if (url.includes("second.example")) tc.other = model.data(idx, model.roleOf("id"));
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
        tc.doc = findChild(tc.win.contentItem, "task-doc");
        verify(tc.doc && tc.panel.visible);
    }

    function init() {
        AppController.setTaskLocalNotes(tc.local, tc.original);
        AppController.setTaskLocalNotes(tc.jira, "Check the queue");
        AppController.setTaskLocalNotes(tc.other, "Check the runner");
        AppController.setArchived(tc.jira, false);
        tc.panel.setFilter("");
        tc.panel.taskChoice = -1;
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 3);
    }
    function cleanup() {
        if (tc.doc && tc.doc.opened) tc.doc.close();
        if (tc.panel) tc.panel.setFilter("");
    }
    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
        if (tc.home) AppController.activeProfileId = tc.home;
        if (tc.owner && tc.owner !== tc.home) AppController.deleteProfile(tc.owner);
    }

    // The result signal precedes layout. A copy can also close the task
    // and restore the Notes pane in this same frame. Click the rendered
    // target once, after its containing layout has positioned it.
    function clickInWindow(item) {
        tryVerify(() => item && item.visible && item.enabled && item.width > 0 && item.height > 0);
        waitForPolish(item.parent);
        waitForRendering(item, 350);
        waitForPolish(item.parent);
        const p = item.mapToItem(tc.win.contentItem, item.width / 2, item.height / 2);
        verify(p.x > 0 && p.y > 0 && p.x < tc.win.width && p.y < tc.win.height, item.objectName + " " + p);
        mouseClick(item, item.width / 2, item.height / 2);
    }

    function test_disclosure_shows_existing_notes_and_keyboard_cannot_delete_regular_note() {
        const group = findChild(tc.panel, "task-notes-toggle");
        tryVerify(() => group && group.visible && !tc.panel.tasksExpanded);
        clickInWindow(group);
        tryVerify(() => tc.panel.tasksExpanded);
        tc.panel.enterResults(false);
        tryVerify(() => tc.panel.listFocused && !!tc.panel.taskCursor);
        const first = tc.panel.taskCursor;
        keyClick(Qt.Key_Down);
        tryVerify(() => !!tc.panel.taskCursor && tc.panel.taskCursor !== first);
        compare(tc.panel.deleteTargetKind(), "");
        keyClick(Qt.Key_Delete);
        compare(AppController.noteBody(tc.regular), "A separate note");
        compare(tc.panel.taskRows.length, 3);
        keyClick(Qt.Key_Up);
        compare(tc.panel.taskCursor, first);
        keyClick(Qt.Key_Return);
        tryCompare(tc.doc, "taskId", first);
        tc.doc.close();
        tryVerify(() => tc.panel.listFocused);
        compare(tc.panel.taskCursor, first);
    }

    function test_search_opens_at_the_matching_word_even_when_enter_is_immediate() {
        const count = AppController.notes.rowCount();
        tc.panel.focusFilter();
        tc.panel.setFilter("timeout retrytoken");
        keyClick(Qt.Key_Enter);
        tryCompare(tc.doc, "taskId", tc.local, 4000);
        const notes = findChild(tc.doc, "task-doc-notes-editor");
        const field = notes.editor;
        tryCompare(field, "selectedText", "reTryToken");
        const scroll = findChild(tc.doc, "task-doc-scroll");
        tryVerify(() => {
            const rect = field.cursorRectangle;
            const top = field.mapToItem(scroll, 0, rect.y).y;
            return top >= -1 && top + rect.height <= scroll.height + 1;
        });
        keyClick("x");
        tc.doc.close();
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 0);
        compare(tc.panel.filter, "timeout retrytoken");
        compare(AppController.taskLocalNotes(tc.local), tc.original.replace("reTryToken", "x"));
        compare(AppController.taskById(tc.local).desc, "DescriptionOnly");
        compare(AppController.notes.rowCount(), count);
    }

    function test_jira_notes_search_includes_archived_and_opens_exact_instance() {
        AppController.setArchived(tc.jira, true);
        tc.panel.setFilter("PAY-491 Check");
        tryVerify(() => !tc.panel.taskSearchBusy && tc.panel.taskRows.length === 2);
        const a = tc.panel.taskRows.find(r => r.id === tc.jira);
        const b = tc.panel.taskRows.find(r => r.id === tc.other);
        verify(a.archived);
        compare(a.instance, "first.example.invalid");
        compare(b.instance, "second.example.invalid");
        compare(b.excerpt, "Check the runner");
        const row = findChild(tc.panel, "task-note-row-" + tc.other);
        clickInWindow(row);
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

    function test_copy_opens_the_new_note_even_from_a_filtered_task_list() {
        const before = AppController.notes.rowCount();
        tc.panel.focusFilter();
        tc.panel.setFilter("runner");
        keyClick(Qt.Key_Return);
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
}
