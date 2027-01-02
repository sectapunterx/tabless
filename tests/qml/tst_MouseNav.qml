// The mouse's Back / Forward buttons (dogfood 2026-10-21 #6) in the real
// Main.qml: they step through the views like Ctrl+O / Ctrl+I, Back closes
// what is open over the screen first (like Esc) and never moves the view
// behind it, and a middle-click autoscroll still only ends on them.
import QtQuick
import QtQuick.Controls as QQC
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "MouseNav"
    when: windowShown

    property var win: null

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

    function init() {
        const log = tc.win._eventLog;
        if (log && log.opened) log.close();
        tryVerify(function () { return !tc.win._layerOpen; }, 2000);
        AppController.currentView = "board";
        tc.win._navBack = [];
        tc.win._navFwd = [];
        tc.win._navCur = "board";
        tc.win.focusActiveView();
        wait(20);
    }

    function typeName(o) {
        const s = String(o);
        const i = s.indexOf("(");
        return i > 0 ? s.slice(0, i) : s;
    }
    function popup(prefix) {
        if (prefix === "EventLogDialog") return tc.win.ensureEventLog();
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened !== undefined && o.open !== undefined && typeName(o).indexOf(prefix) === 0) return o;
        }
        return null;
    }
    // A click of a mouse button in the middle of the window.
    function button(b) {
        const item = tc.win.contentItem;
        mouseClick(item, item.width / 2, item.height / 2, b);
        wait(30);
    }

    function test_companion_typing_does_not_change_the_main_view_underneath() {
        const companion = createTemporaryQmlObject("import TodoCpp; CompanionWindow {}", tc);
        companion.hostWindow = tc.win;
        const field = findChild(companion, "companion-quick-input");
        verify(!!field);
        const draft = field.text;
        try {
            companion.activeTab = "now";
            tryCompare(tc.win, "active", true);
            companion.positionForHost(0.14, 0);
            companion.show();
            companion.requestActivate();
            tryCompare(companion, "active", true);
            field.forceActiveFocus(Qt.TabFocusReason);
            tryCompare(field, "activeFocus", true);
            field.text = "Investigate the CI job";
            field.select(12, 15);
            keyClick(Qt.Key_1, Qt.ControlModifier);
            wait(30);
            compare(AppController.currentView, "board");
            verify(companion.visible);
            compare(field.text, "Investigate the CI job");
            compare(field.selectedText, "the");
            keyClick(Qt.Key_F, Qt.ControlModifier);
            wait(30);
            verify(field.activeFocus);
            verify(!tc.win._typing);
            mouseClick(field, 3, 3, Qt.BackButton);
            tryCompare(companion, "visible", false);
            compare(AppController.currentView, "board");
            tryCompare(tc.win, "active", true);
            keyClick(Qt.Key_1, Qt.ControlModifier);
            tryCompare(AppController, "currentView", AppController.sectionView("today"));
        } finally {
            field.text = draft;
            companion.hide();
            tc.win.requestActivate();
            AppController.currentView = "board";
        }
    }

    function test_focus_pill_owns_escape_and_ctrl_w_over_the_main_window() {
        const draft = AppController.newTaskDraft("prog");
        draft._isNew = true;
        draft.title = "Check compiler output";
        verify(AppController.saveTask(draft));
        AppController.setTaskChecklistText(draft.id, "- [ ] Read the log");
        AppController.startImmersion(draft.id);
        const pill = createTemporaryQmlObject("import TodoCpp; FocusPillWindow { checklistOpen: true }", tc);
        try {
            pill.hostWindow = tc.win;
            pill.positionForHost(0, 0);
            pill.show();
            pill.requestActivate();
            tryCompare(pill, "active", true);
            tryVerify(() => pill.checklist.length > 0);
            let exits = 0;
            pill.exitRequested.connect(() => { ++exits; });
            keyClick(Qt.Key_Escape);
            tryCompare(pill, "checklistOpen", false);
            verify(AppController.immersion, "Esc must collapse steps before leaving focus");
            compare(exits, 0);
            keyClick(Qt.Key_W, Qt.ControlModifier);
            tryCompare(pill, "visible", false);
            compare(exits, 1);
        } finally {
            pill.hide();
            AppController.stopImmersion();
            AppController.deleteTask(draft.id);
            tc.win.requestActivate();
        }
    }

    function test_mouse_back_cancels_only_shortcut_recording() {
        const previous = AppController.shortcutFor("theme.toggle");
        tc.win.runCommand("hotkeys.edit");
        tryCompare(AppController, "currentView", "settings");
        let chip = null;
        tryVerify(() => {
            chip = findChild(tc.win.contentItem, "hotkey-chip-theme.toggle");
            return !!chip && chip.visible;
        }, 5000);
        const settings = tc.win.activeViewItem();
        try {
            chip.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryCompare(tc.win, "shortcutRecording", true);
            button(Qt.ForwardButton);
            verify(tc.win.shortcutRecording);
            button(Qt.BackButton);
            tryCompare(tc.win, "shortcutRecording", false);
            compare(AppController.currentView, "settings");
            compare(AppController.shortcutFor("theme.toggle"), previous);
            verify(chip.activeFocus);
            keyClick(Qt.Key_Return);
            tryCompare(tc.win, "shortcutRecording", true);
            keyClick(Qt.Key_Escape);
            tryCompare(tc.win, "shortcutRecording", false);
            compare(AppController.currentView, "settings");
            compare(AppController.shortcutFor("theme.toggle"), previous);
        } finally {
            if (tc.win.shortcutRecording) settings.handleBack();
            AppController.currentView = "board";
        }
    }

    function test_capture_has_one_receipt_and_undo_retires_its_open_button() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const qc = popup("QuickCapturePopup");
        const toast = findChild(tc.win, "toast");
        let id = "";
        const saved = (title, body, taskId) => { id = taskId; };
        qc.captured.connect(saved);
        try {
            AppController.saveCaptureDraft(owner, {});
            qc.openIn("todo", null);
            tryCompare(qc, "opened", true);
            const entry = findChild(qc, "qc-input");
            entry.text = "zqv one receipt only";
            toast.clear();
            const before = toast._seq;
            keyClick(Qt.Key_Return);
            tryCompare(qc, "visible", false);
            verify(id.length > 0);
            compare(toast._seq, before + 1);
            compare(toast._queue.length, 0);
            compare(toast.count, 1);
            verify(toast.message.includes(id), toast.message);
            const name = qc._statusName("todo");
            compare(toast.message.split(name).length, 2, toast.message);
            const receipt = toast._items[0];
            verify(!receipt.burst);
            compare(receipt.actionLabel, I18n.t("capture.open"));
            compare(receipt.action2Label, I18n.t("undo.action"));
            compare(receipt.serial, Number(AppController.undoSerialForToast()));
            verify(receipt.serial > 0);
            AppController.undo();
            tryVerify(() => !AppController.taskById(id).id);
            tryVerify(() => !toast._items.concat(toast._queue).some(it => it.id === receipt.id));
        } finally {
            qc.captured.disconnect(saved);
            qc.close();
            if (id && AppController.taskById(id).id) AppController.deleteTask(id);
            AppController.saveCaptureDraft(owner, old);
            toast.clear();
        }
    }

    function test_search_and_write_open_directly_and_resume_unsaved_text_without_losing_the_queue() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const note = AppController.quickNoteDraft();
        const cmd = popup("CommandPalette");
        const qc = popup("QuickCapturePopup");
        const qn = popup("QuickCaptureNotesPopup");
        verify(!!cmd && !!qc && !!qn);
        const field = findChild(cmd, "cmd-field");
        const begin = function (word) {
            mouseClick(findChild(tc.win, "sidebar-find"));
            tryCompare(cmd, "opened", true);
            compare(field.text, "");
            field.text = word;
            tryVerify(() => cmd._matches.some(row => row.action === "resumeDraft"));
            cmd._selectedIdx = cmd._matches.findIndex(row => row.action === "resumeDraft");
            keyClick(Qt.Key_Return);
        };
        try {
            AppController.setQuickNoteDraft("", "");
            AppController.saveCaptureDraft(owner, {text:"Present", status:"todo",
                previous:[{text:"zqvprior draft", literal:true, status:"prog"}]});
            const write = findChild(tc.win, "sidebar-quick-note");
            mouseMove(write);
            tryVerify(() => write.QQC.ToolTip.visible);
            mouseClick(write);
            tryCompare(qn, "opened", true);
            verify(!write.QQC.ToolTip.visible, "the opener's help must not cover the editor");
            const editor = findChild(qn, "quicknote-editor");
            tryCompare(editor, "activeFocus", true);
            editor.text = "zqvquicknote <test>\n - do not lose this";
            button(Qt.BackButton);
            tryCompare(qn, "visible", false);
            begin("zqvquicknote");
            tryCompare(qn, "opened", true);
            compare(editor.text, "zqvquicknote <test>\n - do not lose this");
            keyClick(Qt.Key_Escape);
            tryCompare(qn, "visible", false);
            begin("zqvprior");
            tryCompare(qc, "opened", true);
            compare(findChild(qc, "qc-input").text, "zqvprior draft");
            compare(qc._status, "prog");
            verify(qc._literal);
            compare(qc._previousDrafts.length, 1);
            compare(qc._previousDrafts[0].text, "Present");
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            compare(AppController.captureDraftFor(owner).previous[0].text, "Present");
            tryCompare(cmd, "visible", false);
            compare(cmd._drafts.length, 0);
        } finally {
            cmd.close(); qc.close(); qn.close();
            AppController.setQuickNoteDraft(note.text || "", note.attachId || "", note.label || "", owner,
                                            !!note.forceNew, note.targetId || "");
            AppController.saveCaptureDraft(owner, old);
        }
    }

    function test_list_survives_switching_views_including_changes_out_of_sight() {
        const created = [];
        const group = tc.win.listGroupBy;
        try {
            for (let i = 0; i < 56; i++) {
                const d = AppController.newTaskDraft("todo");
                d.title = "Return to list " + i;
                d.id = "PLACE-" + i;
                verify(AppController.saveTask(d));
                created.push(d.id);
            }
            tc.win.listGroupBy = "flat";
            AppController.currentView = "list";
            const list = findChild(tc.win, "task-list");
            tryVerify(() => list && list.visible && list.count >= 56);
            list.positionViewAtIndex(17, ListView.Beginning);
            waitForRendering(list, 250);
            list.contentY += 9;
            function here() { return list.itemAtIndex(list.indexAt(15, list.contentY+3)); }
            verify(!!here());
            const id = here().taskId;
            for (const lens of ["notes", "board"]) {
                AppController.currentView = lens;
                wait(40);
                if (lens === "board") {
                    const d = AppController.newTaskDraft("todo");
                    d.title = "Incoming while hidden";
                    d.id = "PLACE-OTHER";
                    verify(AppController.saveTask(d));
                    created.push(d.id);
                }
                AppController.currentView = "list";
                waitForRendering(list, 250);
                tryVerify(() => !!here() && here().taskId === id);
                fuzzyCompare(here().y - list.contentY, -9, 1);
            }
        } finally {
            AppController.currentView = "board";
            tc.win.listGroupBy = group;
            for (const id of created) AppController.deleteTask(id);
            AppController.clearPendingUndo();
        }
    }

    function test_back_and_forward_step_through_the_views() {
        AppController.currentView = "list";
        AppController.currentView = "settings";
        wait(50);
        button(Qt.BackButton);
        compare(AppController.currentView, "list");
        button(Qt.BackButton);
        compare(AppController.currentView, "board");
        button(Qt.ForwardButton);
        compare(AppController.currentView, "list");
        button(Qt.ForwardButton);
        compare(AppController.currentView, "settings");
        // Nothing further: Forward at the end does nothing.
        button(Qt.ForwardButton);
        compare(AppController.currentView, "settings");
    }

    function test_linked_cards_go_back_in_the_sheet_before_leaving_the_board() {
        let doc;
        const cards = ["MOUSE-1", "MOUSE-2", "MOUSE-3"];
        try {
            for (const id of cards) {
                const t = AppController.newTaskDraft("todo");
                t._isNew = true;
                t.id = id;
                t.title = "Linked " + id;
                verify(AppController.saveTask(t));
            }
            tc.win.openTask(cards[0]);
            doc = findChild(tc.win, "task-doc");
            tryCompare(doc, "opened", true);
            doc.metaOpen = true;
            doc.full = true;
            doc.openOther(cards[1]);
            doc.openOther(cards[2]);
            tryCompare(doc, "taskId", cards[2]);
            button(Qt.BackButton);
            compare(doc.taskId, cards[1]);
            button(Qt.BackButton);
            compare(doc.taskId, cards[0]);
            verify(doc.full && doc.metaOpen);
            button(Qt.ForwardButton);
            compare(doc.taskId, cards[1]);
            doc.openOther(cards[0]);
            button(Qt.ForwardButton);
            compare(doc.taskId, cards[0], "a new link replaces the forward trail");
            keyClick(Qt.Key_Escape);
            tryCompare(doc, "opened", false);
            compare(AppController.currentView, "board");
        } finally {
            if (doc?.opened) doc.close();
            for (const id of cards) AppController.deleteTask(id);
            AppController.clearPendingUndo();
        }
    }

    function test_back_and_forward_return_to_empty_notebook_without_restoring_a_dropped_draft() {
        AppController.currentView = "notes";
        try {
            tryVerify(() => AppController.isFreshNote(AppController.activeNoteId));
            const blank = AppController.activeNoteId;
            button(Qt.BackButton);
            compare(AppController.currentView, "board");
            compare(AppController.notes.indexOfId(blank), -1);
            button(Qt.ForwardButton);
            compare(AppController.currentView, "notes");
            verify(AppController.isFreshNote(AppController.activeNoteId));
            button(Qt.BackButton);
            compare(AppController.currentView, "board");
            button(Qt.ForwardButton);
            compare(AppController.currentView, "notes");
        } finally {
            AppController.currentView = "board";
        }
    }

    function test_back_understands_notes_and_skips_a_deleted_note() {
        const a = AppController.newNote("First saved note");
        const b = AppController.newNote("Second saved note");
        const c = AppController.newNote("Third saved note");
        try {
            AppController.activeNoteId = a;
            AppController.currentView = "notes";
            wait(100);
            AppController.activeNoteId = b;
            AppController.activeNoteId = c;
            button(Qt.BackButton);
            compare(AppController.activeNoteId, b);
            button(Qt.ForwardButton);
            compare(AppController.activeNoteId, c);
            AppController.deleteNote(b);
            button(Qt.BackButton);
            compare(AppController.activeNoteId, a);
            button(Qt.BackButton);
            compare(AppController.currentView, "board");
            button(Qt.ForwardButton);
            compare(AppController.currentView, "notes");
            compare(AppController.activeNoteId, a);
        } finally {
            AppController.currentView = "board";
            if (AppController.notes.indexOfId(b) >= 0) AppController.deleteNote(b);
            AppController.deleteNote(c);
            AppController.deleteNote(a);
            AppController.clearPendingUndo();
        }
    }

    function test_back_closes_an_open_dialog_first() {
        AppController.currentView = "list";
        wait(50);
        const log = popup("EventLogDialog");
        verify(log !== null);
        log.open();
        tryCompare(log, "opened", true);
        verify(tc.win._layerOpen);

        // Forward never acts behind it.
        button(Qt.ForwardButton);
        verify(log.opened);
        compare(AppController.currentView, "list");

        // Back closes it, like Esc, and the view stays.
        button(Qt.BackButton);
        tryCompare(log, "opened", false, 2000);
        compare(AppController.currentView, "list");

        // Then Back goes back.
        tryVerify(function () { return !tc.win._layerOpen; }, 2000);
        button(Qt.BackButton);
        compare(AppController.currentView, "board");
    }

    Component {
        id: longList
        ListView {
            width: 300
            height: 300
            model: 500
            delegate: Rectangle {
                required property int index
                width: 300
                height: 30
            }
        }
    }

    function test_autoscroll_still_ends_on_them() {
        AppController.currentView = "list";
        wait(50);
        const list = createTemporaryObject(longList, tc.win.contentItem, { z: 10000 });
        verify(list !== null);
        wait(30);
        mouseClick(list, 150, 150, Qt.MiddleButton);
        verify(ScrollFeel.autoscrolling, "a middle click over a list did not start autoscroll");
        mouseClick(list, 150, 150, Qt.BackButton);
        verify(!ScrollFeel.autoscrolling, "Back did not end autoscroll");
        compare(AppController.currentView, "list", "the click that ends autoscroll does nothing else");
    }
}
