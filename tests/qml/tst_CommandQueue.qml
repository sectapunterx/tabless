// Deliver an entire burst without draining the event loop between keys.
// QTest::keyClick pumps events, allowing delayed focus callbacks to mask a
// lost first character when Windows has queued input during a busy frame.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CommandQueue"
    when: windowShown
    property var win: null
    Window { id: other; width: 120; height: 100; visible: false }

    function initTestCase() {
        AppController.markWelcomeSeen();
        AppController.ackWhatsNew();
        AppController.keymapScheme = "classic";
        AppController.currentView = "board";
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        tc.win.width = 1240;
        tc.win.height = 760;
        tc.win.requestActivate();
        tryVerify(() => tc.win.active && !!tc.win.activeViewItem());
    }
    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
        tc.win = null;
        wait(0);
    }
    function init() {
        AppController.currentView = "board";
        tc.win._setNewTaskMode("quick");
        tc.win.requestActivate();
        tryVerify(() => tc.win.active && !tc.win._modalOpen);
        tc.win.focusActiveView();
    }
    function cleanup() {
        other.hide();
        if (tc.win._modalOpen) keyClick(Qt.Key_Escape);
        AppController.currentView = "board";
        AppController.resetShortcut("section.knowledge");
        AppController.saveCaptureDraft(AppController.activeProfileId, {});
        AppController.clearPendingUndo();
    }

    function press(k, mod, t) { KeyTest.press(tc.win, k, mod || 0, t || "", false); }
    function ctrl(k) { tc.press(k, Qt.ControlModifier); }
    function typeSample() {
        tc.press(Qt.Key_G, 0, "g");
        tc.press(Qt.Key_D, 0, "d");
        tc.press(Qt.Key_Backspace);
        tc.press(Qt.Key_Space, 0, " ");
        tc.press(0x041f, 0, "п");
        tc.press(Qt.Key_A, 0, "a");
    }
    function test_01_cold_notes_from_search_then_leave_immediately() {
        tc.win._focusSearch();
        const field = tc.win.activeFocusItem;
        compare(field.objectName, "topbar-search");
        const query = field.text;
        tc.ctrl(Qt.Key_3);
        tc.typeSample();
        compare(AppController.currentView, "notes");
        const note = AppController.activeNoteId;
        const editor = tc.win.activeFocusItem;
        compare(editor.objectName, "notesEditor");
        compare(editor.text, "g пa");
        tc.ctrl(Qt.Key_2);
        compare(AppController.currentSection, "tasks");
        compare(AppController.noteBody(note), "g пa");
        compare(field.text, query);
        tc.ctrl(Qt.Key_3);
        tc.press(Qt.Key_B, 0, "b");
        compare(AppController.activeNoteId, note);
        compare(editor.text, "g пab");
        wait(30);
        compare(editor.text, "g пab");
        verify(editor.activeFocus);
    }

    function test_02_task_after_reactivation_data() {
        return [{tag:"quick", mode:"quick", key:Qt.Key_N, suffix:"q"},
                {tag:"form", mode:"full", key:Qt.Key_N, suffix:"f"},
                {tag:"cyrillic", mode:"quick", key:0x0422, suffix:"r"}];
    }
    function test_02_task_after_reactivation(data) {
        tc.win._setNewTaskMode(data.mode);
        const count = AppController.tasks.rowCount();
        other.show();
        other.requestActivate();
        tryVerify(() => other.active && !tc.win.active);
        tc.win.requestActivate();
        tryVerify(() => tc.win.active);
        tc.ctrl(data.key);
        tc.typeSample();
        tc.press(data.suffix.toUpperCase().charCodeAt(0), 0, data.suffix);
        tc.press(Qt.Key_Return, 0, "\r");
        KeyTest.press(tc.win, Qt.Key_Return, 0, "\r", true);
        compare(AppController.tasks.rowCount(), count + 1);
        const title = "g пa" + data.suffix;
        const found = AppController.matchTasks(title, 10);
        compare(found.filter(t => t.title === title).length, 1);
        tryVerify(() => !tc.win._modalOpen);
        compare(AppController.tasks.rowCount(), count + 1);
        verify(!tc.win._taskOpen);
    }

    function test_03_task_preserves_an_interrupted_capture() {
        const owner = AppController.activeProfileId;
        AppController.saveCaptureDraft(owner, {text:"Keep unfinished work"});
        const count = AppController.tasks.rowCount();
        tc.ctrl(Qt.Key_N);
        tc.typeSample();
        tc.press(Qt.Key_Return, 0, "\r");
        compare(AppController.tasks.rowCount(), count + 1);
        compare(AppController.captureDraftFor(owner).text, "Keep unfinished work");
        compare(AppController.matchTasks("g пa", 10).filter(t => t.title === "g пa").length, 1);
    }

    function test_04_notes_create_chain_and_native_undo() {
        const previous = AppController.newNote("Original");
        const body = AppController.noteBody(previous);
        tc.ctrl(Qt.Key_3);
        tc.ctrl(Qt.Key_N);
        tc.typeSample();
        const first = AppController.activeNoteId;
        verify(first !== previous);
        tc.ctrl(Qt.Key_N);
        tc.press(Qt.Key_X, 0, "x");
        const second = AppController.activeNoteId;
        verify(first !== second);
        const ed = tc.win.activeFocusItem;
        compare(ed.text, "x");
        tc.ctrl(Qt.Key_Z);
        compare(ed.text, "");
        tc.press(Qt.Key_Y, 0, "y");
        tc.ctrl(Qt.Key_1);
        compare(AppController.currentView, "today");
        compare(AppController.noteBody(first), "g пa");
        compare(AppController.noteBody(second), "y");
        compare(AppController.noteBody(previous), body);
    }

    function test_05_remapped_switch_preserves_selected_text() {
        const id = AppController.newNote("Keep this title");
        tc.ctrl(Qt.Key_3);
        const ed = tc.win.activeFocusItem;
        const original = ed.text;
        ed.select(2, 6);
        tc.ctrl(Qt.Key_2);
        verify(AppController.setShortcut("section.knowledge", "Ctrl+Alt+9"));
        tc.press(Qt.Key_9, Qt.ControlModifier | Qt.AltModifier);
        tc.typeSample();
        compare(AppController.activeNoteId, id);
        compare(ed.text, original.slice(0, 6) + "g пa" + original.slice(6));
        wait(30);
        compare(ed.cursorPosition, 10);
    }

    function test_06_modal_keeps_the_burst_in_its_own_field() {
        const count = AppController.tasks.rowCount();
        const prior = AppController.notesState;
        tc.ctrl(Qt.Key_N);
        tc.ctrl(Qt.Key_3);
        tc.typeSample();
        compare(tc.win.activeFocusItem.text, "g пa");
        tc.press(Qt.Key_Escape);
        compare(AppController.currentView, "board");
        compare(AppController.tasks.rowCount(), count);
        compare(AppController.notesState, prior);
    }

    function test_07_direct_switch_from_task_document() {
        const task = AppController.newTaskDraft("todo");
        task._isNew = true;
        task.title = "Return to personal notes";
        verify(AppController.saveTask(task));
        const note = AppController.newNote();
        tc.win.openTask(task.id);
        verify(tc.win._taskOpen);
        tc.ctrl(Qt.Key_3);
        tc.typeSample();
        const field = tc.win.activeFocusItem;
        compare(field.objectName, "notesEditor");
        compare(field.text, "g пa");
        wait(30);
        verify(field.activeFocus);
        compare(field.cursorPosition, 4);
        tc.ctrl(Qt.Key_2);
        compare(AppController.noteBody(note), "g пa");
        compare(AppController.taskById(task.id).title, task.title);
    }

    function test_08_switch_and_create_data() {
        return ["edit", "split", "live", "rich"].map(mode => ({tag:mode, mode:mode}));
    }
    function test_08_switch_and_create(data) {
        AppController.currentView = "notes";
        const v = tc.win.activeViewItem();
        const old = v.viewMode;
        try {
            v.viewMode = data.mode;
            const source = AppController.newNote("Untouched");
            const before = AppController.noteBody(source);
            AppController.currentView = "docs";
            tc.ctrl(Qt.Key_3);
            verify(tc.win._typing, "not ready to type");
            tc.ctrl(Qt.Key_N);
            tc.typeSample();
            const id = AppController.activeNoteId;
            const target = tc.win.activeFocusItem;
            compare(target.text, "g пa");
            wait(30);
            verify(target.activeFocus);
            tc.press(Qt.Key_R, 0, "r");
            tc.ctrl(Qt.Key_2);
            compare(AppController.noteBody(id), "g пar");
            compare(AppController.noteBody(source), before);
        } finally {
            v.viewMode = old;
        }
    }

    function test_09_palette_command_then_create_before_next_frame() {
        AppController.language = "en";
        const count = AppController.tasks.rowCount();
        tc.ctrl(Qt.Key_K);
        compare(tc.win.activeFocusItem.objectName, "cmd-field");
        for (const c of "go to week") tc.press(c.toUpperCase().charCodeAt(0), 0, c);
        tc.press(Qt.Key_Return, 0, "\r");
        tc.ctrl(Qt.Key_N);
        tc.typeSample();
        tc.press(Qt.Key_X, 0, "x");
        tc.press(Qt.Key_Return, 0, "\r");
        compare(AppController.currentView, "week");
        compare(AppController.tasks.rowCount(), count + 1);
        compare(AppController.matchTasks("g пax", 10).filter(t => t.title === "g пax").length, 1);
    }

    function test_10_find_after_switch_does_not_change_the_note() {
        const id = AppController.newNote("Search without editing");
        const original = AppController.noteBody(id);
        tc.ctrl(Qt.Key_3);
        tc.ctrl(Qt.Key_F);
        tc.typeSample();
        const search = tc.win.activeFocusItem;
        compare(search.objectName, "note-find-field");
        compare(search.text, "g пa");
        wait(30);
        verify(search.activeFocus);
        tc.press(Qt.Key_Escape);
        tc.ctrl(Qt.Key_2);
        compare(AppController.noteBody(id), original);
    }

    function test_11_note_switch_is_bound_to_the_source_profile() {
        const owner = AppController.activeProfileId;
        const otherId = AppController.createProfile("Separate notebook", "");
        verify(otherId && otherId !== owner);
        try {
            AppController.activeProfileId = otherId;
            const keep = AppController.newNote("Other profile");
            const original = AppController.noteBody(keep);
            AppController.activeProfileId = owner;
            AppController.currentView = "board";
            tc.ctrl(Qt.Key_3);
            tc.ctrl(Qt.Key_N);
            tc.typeSample();
            const typed = AppController.activeNoteId;
            AppController.activeProfileId = otherId;
            wait(30);
            compare(AppController.noteBody(keep), original);
            compare(AppController.notes.rowCount(), 1);
            AppController.activeProfileId = owner;
            compare(AppController.noteBody(typed), "g пa");
        } finally {
            AppController.activeProfileId = owner;
            AppController.deleteProfile(otherId);
        }
    }
}
