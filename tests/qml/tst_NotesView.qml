// NotesView (qml/NotesView.qml) persistence.
//
// The view debounces its write to AppController.notesState by 250 ms, and
// Main.qml swaps views through a Loader — so the item is destroyed on every
// view switch. These cases pin the flush that keeps the last keystrokes:
// on destruction, and on quit (where destruction order against the
// AppController singleton is not defined).
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "NotesView"
    when: windowShown
    visible: true
    width: 600
    height: 400

    Item { id: host; anchors.fill: parent }

    // createTemporaryQmlObject() destroys at the end of the test function,
    // which is too late to observe the flush — these cases destroy by hand.
    function make() {
        const nv = Qt.createQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host, "tst_NotesView.make");
        verify(nv !== null);
        // Component.onCompleted loads notesState into the editor and only then
        // arms the persistence path.
        tryVerify(function () { return nv._loadedOnce; });
        return nv;
    }

    function editorOf(nv) {
        const ed = findChild(nv, "notesEditor");
        verify(ed !== null, "notesEditor not found — objectName renamed?");
        return ed;
    }

    function init() {
        // The QML test profile persists between runs, so each case starts from
        // a known canvas rather than whatever the previous one left behind.
        AppController.notesState = "";
    }

    // 2026-09-30 audit, KNOW-6: [[ autocomplete writes a title with "#" or "|"
    // escaped (NoteGraph.h escapeLinkName), or the link names something else.
    function test_link_autocomplete_escapes_hash_and_bar() {
        const nv = make();
        const ed = editorOf(nv);
        compare(nv._escapeLinkName("C# basics"), "C\\# basics");
        compare(nv._escapeLinkName("A|B options"), "A\\|B options");
        compare(nv._escapeLinkName("dir\\"), "dir\\\\");
        compare(nv._escapeLinkName("a\\b"), "a\\b");
        ed.text = "see [[C#";
        ed.cursorPosition = ed.text.length;
        nv.acTrigger = "[[";
        nv.acTriggerPos = 4;
        nv.acFilter = "C#";
        nv.acMatches = [{ kind: "note", id: "", label: "C# basics", sub: "" }];
        nv.acSelected = 0;
        nv._commitAutocomplete();
        compare(ed.text, "see [[C\\# basics]] ");
        nv.destroy();
    }

    function test_person_autocomplete_keeps_the_chosen_namesake() {
        const label = "Namesake Notes";
        const first = "nv.first";
        const other = "nv.other";
        const nv = make();
        try {
            for (const id of [first, other])
                verify(AppController.savePerson({ _isNew: true, id: id, name: label, state: "todo" }));
            const ed = editorOf(nv);
            ed.text = "ask @Names later";
            ed.cursorPosition = 10;
            nv.acTrigger = "@";
            nv.acTriggerPos = 4;
            nv.acFilter = "Names";
            nv.acMatches = nv._peopleEntries("Namesake");
            nv.acSelected = nv.acMatches.findIndex(person => person.id === other);
            verify(nv.acSelected >= 0);
            nv._commitAutocomplete();
            const end = ed.cursorPosition;
            compare(ed.getText(0, 5), "ask @");
            compare(AppController.personIdForHandle(ed.getText(5, end).trim()), other);
            compare(ed.getText(end, ed.length), " later");
            ed.text = "ask @Names";
            ed.cursorPosition = ed.length;
            nv.acTrigger = "@";
            nv.acTriggerPos = 4;
            nv.acFilter = "Names";
            nv.acMatches = nv._peopleEntries("Namesake");
            nv.acSelected = nv.acMatches.findIndex(person => person.id === other);
            verify(nv.acSelected >= 0);
            AppController.deletePerson(other);
            nv._commitAutocomplete();
            compare(ed.text, "ask @Names");
        } finally {
            nv.destroy();
            if (AppController.personById(other).id) AppController.deletePerson(other);
            AppController.deletePerson(first);
        }
    }

    // A keystroke inside the debounce window survives the view switch that
    // destroys the item. Without the flush this is the data-loss bug: the
    // 250 ms timer is destroyed with its view and never fires.
    function test_destruction_flushes_pending_edit() {
        const nv = make();
        const ed = editorOf(nv);

        ed.text = "# pending\n\nnot yet debounced";
        // Precondition: still only in the editor.
        compare(AppController.notesState, "");

        nv.destroy();
        wait(0);
        compare(AppController.notesState, "# pending\n\nnot yet debounced");
    }

    // aboutToQuit flushes the same pending edit while both the view and the
    // AppController singleton are still alive.
    function test_about_to_quit_flushes_pending_edit() {
        const nv = make();
        const ed = editorOf(nv);

        ed.text = "quit while typing";
        compare(AppController.notesState, "");

        // The real signal cannot be emitted from a test without ending the
        // run, so drive the handler the Connections block installs.
        nv._flushPending();
        compare(AppController.notesState, "quit while typing");

        nv.destroy();
        wait(0);
    }

    // The debounced path still works on its own: no destruction, no manual
    // flush, the timer fires and writes.
    function test_debounced_save_still_writes() {
        const nv = make();
        const ed = editorOf(nv);

        ed.text = "debounced";
        tryCompare(AppController, "notesState", "debounced");

        nv.destroy();
        wait(0);
    }

    // A flush with nothing pending must not write — otherwise destroying a
    // freshly opened view would stamp an empty canvas over the real note.
    function test_flush_without_pending_edit_is_a_noop() {
        AppController.notesState = "existing note";
        const nv = make();

        nv._flushPending();
        compare(AppController.notesState, "existing note");

        nv.destroy();
        wait(0);
        compare(AppController.notesState, "existing note");
    }

    // ── The bug report: text written with no note open, then "+" ──
    //
    // Typing straight into the editor, or capturing with Ctrl+Shift+N, left the
    // text in notesState with no note behind it: shown, listed nowhere, gone
    // after a restart. And "+" pressed inside the 250 ms debounce replaced the
    // unsaved draft with the new note's heading.

    function noteHolding(needle) {
        const m = AppController.notes;
        for (let i = 0; i < m.rowCount(); i++) {
            const id = String(m.data(m.index(i, 0), m.roleOf("id")));
            if (AppController.noteBody(id).indexOf(needle) >= 0) return id;
        }
        return "";
    }

    property var madeNotes: []

    function cleanup() {
        for (let i = 0; i < tc.madeNotes.length; i++) AppController.deleteNote(tc.madeNotes[i]);
        tc.madeNotes = [];
    }

    // "+" inside the debounce window: the draft must stay in the note it was
    // typed in, and the new note must not inherit it.
    function test_plus_inside_the_debounce_keeps_the_draft() {
        const first = AppController.newNote("plus-race first");
        tc.madeNotes.push(first);
        const nv = make();
        const ed = editorOf(nv);

        ed.text = "# plus-race first\n\ndraft typed moments ago";
        // Precondition: the debounce has not fired, so it is only in the editor.
        verify(AppController.noteBody(first).indexOf("draft typed moments ago") < 0);

        const second = AppController.newNote("plus-race second");
        tc.madeNotes.push(second);

        verify(AppController.noteBody(first).indexOf("draft typed moments ago") >= 0,
               "the draft has to land in the note it was typed into");
        verify(AppController.noteBody(second).indexOf("draft typed moments ago") < 0,
               "and not in the note that was just made");
        nv.destroy();
        wait(0);
    }

    function test_switching_workspaces_keeps_the_editor_width_until_the_user_hides_the_list() {
        const first = AppController.newNote("before navigation");
        const large = AppController.newNote("after navigation");
        tc.madeNotes.push(first, large);
        const body = "paragraph in a lengthy note\n".repeat(300);
        AppController.setNoteBody(large, body);
        AppController.activeNoteId = first;
        const nv = make();
        nv._listPref = "shown";
        const ed = editorOf(nv);
        tryVerify(() => ed.width > 0 && ed.width < nv.width * 0.8);
        const width = ed.width;
        nv.visible = false;
        AppController.activeNoteId = large;
        wait(50);
        compare(ed.width, width);
        nv.visible = true;
        tryCompare(ed, "text", body);
        compare(ed.width, width);
        nv.toggleList();
        tryVerify(() => ed.width > width);
        nv.toggleList();
        tryCompare(ed, "width", width);
        compare(ed.text, body);
        nv.destroy();
        wait(0);
    }

    function test_switch_to_long_note_keeps_source_caret_and_only_its_own_undo() {
        const first = AppController.newNote("first source");
        const large = AppController.newNote("large document");
        tc.madeNotes.push(first, large);
        const initial = "# Title\n\n" + "Строка, 日本語, e\u0301, 🚀  \n".repeat(300)
                + "\n~~~log\nWARN E12\n~~~\n| Id | Note |\n|---|---|\n| 1 | ok |\n\nlast";
        AppController.setNoteBody(large, initial);
        AppController.activeNoteId = first;
        const nv = make();
        nv._switchNoteMode("rich");
        const ed = editorOf(nv);
        ed.forceActiveFocus();
        ed.insert(ed.length, " still here");
        ed.select(1, 4);
        AppController.activeNoteId = large;
        compare(ed.text, initial);
        compare(ed.selectedText, "");
        verify(!ed.canUndo && !ed.canRedo);
        nv._jumpToLine(initial.split("\n").length, {column: 0});
        compare(ed.cursorPosition, initial.indexOf("last"));
        keyClick(Qt.Key_X);
        tryCompare(ed, "text", initial.slice(0, -4) + "xlast");
        wait(30);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        compare(ed.text, initial);
        AppController.activeNoteId = first;
        verify(ed.text.endsWith(" still here"));
        compare(AppController.noteBody(large), initial);
        AppController.activeNoteId = large;
        compare(ed.text, initial);
        verify(!ed.canUndo && !ed.canRedo);
        nv.destroy();
        wait(0);
    }

    function test_long_documents_preserve_raw_unicode_and_line_endings_after_switches() {
        const first = AppController.newNote("raw first");
        const second = AppController.newNote("raw second");
        tc.madeNotes.push(first, second);
        const firstText = "до\u00a0после\u2028далее\r\n".repeat(310) + "end";
        const secondText = "до после\nдалее\n".repeat(310) + "end";
        AppController.setNoteBody(first, firstText);
        AppController.setNoteBody(second, secondText);
        AppController.activeNoteId = second;
        const nv = make();
        nv._switchNoteMode("rich");
        const ed = editorOf(nv);
        AppController.activeNoteId = first;
        ed.forceActiveFocus();
        ed.cursorPosition = ed.length;
        keyClick(Qt.Key_X);
        verify(ed.canUndo);
        const live = findChild(nv, "md-live-preview");
        verify(live !== null);
        // Reject a load request for a different control before touching Undo.
        verify(!live.highlighter.loadLargeSource(nv, secondText));
        verify(ed.text.endsWith("endx") && ed.canUndo);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        verify(ed.text.endsWith("end"));
        keyClick(Qt.Key_Z, Qt.ControlModifier | Qt.ShiftModifier);
        verify(ed.text.endsWith("endx"));
        AppController.activeNoteId = second;
        verify(ed.text.endsWith("end"));
        compare(AppController.noteBody(first), firstText + "x");
        AppController.activeNoteId = first;
        compare(AppController.noteBody(second), secondText);
        verify(ed.text.endsWith("endx"));
        verify(!ed.canUndo && !ed.canRedo);
        nv.destroy();
        wait(0);
    }

    // No note open at all: typing makes one, and "+" afterwards keeps it.
    function test_typing_with_no_note_open_then_plus_keeps_both() {
        AppController.activeNoteId = "";
        AppController.notesState = "";
        const nv = make();
        const ed = editorOf(nv);

        const needle = "orphan-draft-" + Date.now();
        ed.text = needle;
        const made = AppController.newNote("after-orphan");
        tc.madeNotes.push(made);

        const holder = noteHolding(needle);
        verify(holder.length > 0, "the typed text has to become a note, not vanish");
        verify(holder !== made, "and a note of its own, not the one \"+\" made");
        tc.madeNotes.push(holder);
        nv.destroy();
        wait(0);
    }

    // Quick capture with no note open goes to a listed note.
    function test_quick_capture_with_no_note_open_is_listed() {
        AppController.activeNoteId = "";
        AppController.notesState = "";

        const needle = "captured-" + Date.now();
        AppController.appendNoteEntry(needle);

        const holder = noteHolding(needle);
        verify(holder.length > 0, "a captured note has to be a real note");
        compare(AppController.activeNoteId, holder);
        tc.madeNotes.push(holder);
    }

    // 2026-09-30 audit, KNOW-1: Ctrl+Z in the editor with nothing of its own
    // left to undo takes back the rename, and only the rename: what was typed
    // after it stays, and Ctrl+Shift+Z keeps it too. Typed through the keys,
    // so the editor's debounce and the flush before the undo are both real.
    function test_ctrl_z_of_a_rename_keeps_the_text_typed_after_it() {
        AppController.clearPendingUndo();
        const n = AppController.newNote("know1 draft");
        tc.madeNotes.push(n);
        const other = AppController.newNote("know1 other");
        tc.madeNotes.push(other);
        AppController.activeNoteId = n;
        const nv = make();
        const ed = editorOf(nv);
        AppController.renameNote(n, "know1 final");
        ed.forceActiveFocus();
        ed.cursorPosition = ed.length;
        keyClick("i");
        keyClick("m");
        // Leave and come back: the editor's own history is gone.
        AppController.activeNoteId = other;
        AppController.activeNoteId = n;
        ed.forceActiveFocus();
        verify(!ed.canUndo);

        keyClick(Qt.Key_Z, Qt.ControlModifier);
        compare(AppController.noteBody(n), "# know1 draft\n\nim");
        compare(ed.text, "# know1 draft\n\nim");
        keyClick(Qt.Key_Z, Qt.ControlModifier | Qt.ShiftModifier);
        compare(AppController.noteBody(n), "# know1 final\n\nim");
        nv.destroy();
        wait(0);
    }

    function test_extract_flushes_typing_and_ctrl_z_undoes_the_cards_with_the_links() {
        AppController.clearPendingUndo();
        const n = AppController.newNote("Actions");
        tc.madeNotes.push(n);
        const nv = make();
        const ed = editorOf(nv);
        const before = AppController.tasks.rowCount();
        ed.forceActiveFocus();
        ed.cursorPosition = ed.length;
        ed.insert(ed.length, "- [ ] ship today\n- [ ] run tests");
        const input = ed.text;
        compare(AppController.extractNoteActionItems(n), 2);
        const output = ed.text;
        verify(output.indexOf("[[") !== -1);
        compare(AppController.tasks.rowCount(), before + 2);
        verify(!ed.canUndo);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        compare(ed.text, input);
        compare(AppController.tasks.rowCount(), before);
        keyClick(Qt.Key_Z, Qt.ControlModifier | Qt.ShiftModifier);
        compare(ed.text, output);
        compare(AppController.tasks.rowCount(), before + 2);
        AppController.undo();
        nv.destroy();
        wait(0);
    }

    function test_first_key_in_rich_note_does_not_create_other_editors_or_row_menus() {
        const settings = AppController.appSettingsJson;
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "rich" } });
        const n = AppController.newNote("First visit");
        tc.madeNotes.push(n);
        const nv = make();
        try {
            const ed = editorOf(nv);
            ed.forceActiveFocus();
            ed.cursorPosition = ed.length;
            keyClick("x");
            compare(ed.text, "# First visit\n\nx");
            for (const name of ["notes-live", "notesPreview", "docs-page-draft", "knowledge-page",
                                "docs-item-text", "task-note-pane", "note-row-menu", "notes-slash-menu",
                                "table-import", "incident-share", "note-source-dialog", "knowledge-doc-dialog",
                                "note-rename", "knowledge-page-rename", "note-folder-rename"])
                compare(findChild(nv, name), null, name + " was created behind the active note");

            nv._listPref = "shown";
            const list = findChild(nv, "notes-list-pane");
            tryVerify(() => !!list._activeRowItem());
            const row = list._activeRowItem();
            compare(row.menu, null);
            list.focusList();
            list.openCursorMenu();
            tryVerify(() => !!row.menu && row.menu.opened);
            row.menu.close();
            tryVerify(() => !row.menu.visible);
            nv.mode = "docs";
            verify(!!findChild(nv, "docs-no-page"));
            compare(AppController.noteBody(n), "# First visit\n\nx");
            nv.mode = "notes";
            compare(ed.text, "# First visit\n\nx");
            verify(ed.canUndo);
        } finally {
            nv.destroy();
            wait(0);
            AppController.appSettingsJson = settings;
        }
    }

    function test_live_mode_round_trip_preserves_selection_pending_edit_and_undo() {
        const settings = AppController.appSettingsJson;
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "rich" } });
        const n = AppController.newNote("Round trip");
        tc.madeNotes.push(n);
        const raw = "# Round trip\r\n\r\nfirst line\r\n\r\nlast line";
        AppController.setNoteBody(n, raw);
        const nv = make();
        try {
            const ed = editorOf(nv);
            ed.forceActiveFocus();
            ed.cursorPosition = ed.length;
            keyClick("x");
            const start = ed.text.indexOf("first");
            ed.select(start, start + 5);
            nv._switchNoteMode("live");
            const blocks = findChild(nv, "notes-live");
            verify(!!blocks && blocks.visible);
            compare(blocks.source.text, ed.text);
            nv._switchNoteMode("rich");
            tryCompare(ed, "activeFocus", true);
            compare(ed.selectedText, "first");
            verify(ed.canUndo);
            // The real shortcut skips the highlighter's layout-only edits.
            keyClick(Qt.Key_Z, Qt.ControlModifier);
            compare(ed.text, raw.replace(/\r\n/g, "\n"));

            nv._switchNoteMode("live");
            compare(findChild(nv, "notes-live"), blocks);
            blocks.editLine(2, false);
            tryCompare(blocks.editor, "activeFocus", true);
            keyClick("z");
            nv._switchNoteMode("rich");
            compare(AppController.noteBody(n), raw.replace("first line", "first linez"));
            nv._switchNoteMode("live");
            verify(blocks.undoHere());
            nv._flushPending();
            compare(AppController.noteBody(n), raw);
        } finally {
            nv.destroy();
            wait(0);
            AppController.appSettingsJson = settings;
        }
    }

    function taskBuffer() {
        return createTemporaryQmlObject('import TodoCpp; TaskTextBuffer { anchors.fill: parent; wholeDocument: true; tailRoom: false }', host);
    }

    function test_task_document_paste_and_small_edits_data() {
        return [{ tag: "500 lines", rows: 500 }, { tag: "5000 lines", rows: 5000 },
                { tag: "one long line", rows: 0 }];
    }
    function test_task_document_paste_and_small_edits(data) {
        const buffer = taskBuffer();
        const field = buffer.editor;
        const view = findChild(buffer, "md-block-view");
        const body = data.rows ? "Stage 1 finished\nStage 2 finished\n\n".repeat(Math.floor(data.rows / 3))
                                 + "ok\n".repeat(data.rows % 3) : "a".repeat(32768);
        const pasted = body + "next action";
        buffer.resetText("");
        field.forceActiveFocus();
        field.insert(0, pasted);
        field.cursorPosition = field.length;
        keyClick("x");
        buffer.flush();
        compare(buffer.rawText, pasted + "x");
        verify(buffer.dirty);
        tryVerify(() => view.contentHeight >= Math.floor(field.implicitHeight) && view.contentHeight > view.height);
        buffer.scrollToTop();
        buffer.revealPosition(body.length, 4);
        tryCompare(field, "selectedText", "next");
        tryVerify(() => view.contentY > view.originY, 3000, "the last match must scroll into view");
        keyClick("y");
        buffer.flush();
        compare(buffer.rawText, body + "y actionx");
        for (let i = 0; i < 6; ++i) {
            field.insert(field.length, "!");
            buffer.flush();
        }
        compare(buffer.rawText, body + "y actionx!!!!!!");
        verify(buffer.undoHere());
        compare(buffer.rawText, body + "y actionx!!!!!");
        buffer.source.redo();
        compare(field.text, body + "y actionx!!!!!!");
    }

    function test_rich_task_body_has_one_renderer_and_preserves_mixed_endings() {
        const buffer = taskBuffer();
        const field = buffer.editor;
        const original = "first\r\nёж\u00a0😀\nlast\r\n\r\n";
        buffer.resetText(original);
        const view = findChild(buffer, "md-block-view");
        compare(view.count, 0, "the live field should not hide a second list of rendered blocks");
        verify(!buffer.document.live);
        const start = field.text.indexOf("last");
        buffer.revealPosition(start, 4);
        compare(field.selectedText, "last");
        keyClick("x");
        buffer.flush();
        compare(buffer.rawText, original.replace("last", "x"));
        buffer.editLine(0, true);
        compare(field.cursorPosition, 0);
        verify(field.canUndo, "moving to another line must keep the field's edit history");
        // Use the same command as the user. Native TextEdit.undo() alone can
        // consume only an invisible line-height change from the highlighter.
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        buffer.flush();
        compare(buffer.rawText, original);
        verify(!buffer.dirty);
        keyClick(Qt.Key_Z, Qt.ControlModifier | Qt.ShiftModifier);
        buffer.flush();
        compare(buffer.rawText, original.replace("last", "x"));
        verify(buffer.textHistory(false), "the edit menu uses the same history");
        buffer.flush();
        compare(buffer.rawText, original);
        verify(buffer.textHistory(true));
        buffer.flush();
        compare(buffer.rawText, original.replace("last", "x"));
        buffer.resetText("other task");
        verify(!buffer.canUndoHere && !field.canUndo);
        compare(buffer.rawText, "other task");
    }

    function test_only_an_explicit_line_in_the_active_note_skips_caret_restore() {
        const owner = AppController.activeProfileId;
        const other = AppController.newNote("Other note");
        const id = AppController.newNote("Jump target");
        tc.madeNotes.push(id, other);
        AppController.setNoteBody(id, "go here\n" + "step finished\n".repeat(90) + "old selection");
        const nv = make();
        try {
            nv.jumpConsumed.connect(() => { nv.requestedHit = null; });
            const ed = editorOf(nv);
            const scroll = findChild(nv, "note-source-scroll");
            tryVerify(() => scroll.height > 0 && scroll.contentHeight > scroll.height);
            ed.forceActiveFocus();
            ed.select(ed.text.indexOf("old selection"), ed.length);
            scroll.contentY = scroll.contentHeight - scroll.height;
            const target = { profileId: owner, kind: "note", id: id, line: 0, column: 3, anchor: "here" };
            for (const change of [{profileId: owner + "-other"}, {id: other}, {kind: "docPage"}, {line: -1}]) {
                AppController.activeNoteId = other;
                nv.requestedHit = Object.assign({}, target, change);
                AppController.activeNoteId = id;
                compare(ed.selectedText, "old selection");
                verify(scroll.contentY > 0);
                tryCompare(nv, "requestedHit", null);
            }
            AppController.activeNoteId = other;
            scroll.contentY = 0;
            nv.requestedHit = target;
            AppController.activeNoteId = id;
            // Check before the queued jump, which would mask a visit to the
            // remembered selection at the other end of the document.
            compare(ed.selectedText, "");
            compare(scroll.contentY, 0);
            tryCompare(nv, "requestedHit", null);
            compare(ed.cursorPosition, 3);
            compare(ed.selectedText, "");
        } finally {
            nv.destroy();
            wait(0);
        }
    }

    function test_search_hit_in_large_note_keeps_first_edit_across_switch() {
        const n = AppController.newNote("search source");
        const other = AppController.newNote("search destination");
        tc.madeNotes.push(n, other);
        const untouched = AppController.noteBody(other);
        AppController.activeNoteId = n;
        const prefix = "step finished\r\n".repeat(5000) + "🔎 ";
        AppController.notesState = prefix + "needle";
        const nv = make();
        try {
            nv.viewMode = "rich";
            const ed = editorOf(nv);
            nv.requestedHit = {kind: "note", id: n, profileId: AppController.activeProfileId,
                               line: 5000, column: 3, anchor: "needle"};
            tryCompare(ed, "activeFocus", true);
            tryCompare(ed, "cursorPosition", prefix.length - 5000);
            keyClick("x");
            AppController.activeNoteId = other;
            compare(AppController.noteBody(n), prefix + "xneedle");
            compare(AppController.noteBody(other), untouched);
            AppController.activeNoteId = n;
            compare(ed.text, prefix.replace(/\r\n/g, "\n") + "xneedle");
            verify(!ed.canUndo);
        } finally {
            nv.destroy();
            wait(0);
        }
    }

    function test_backlinks_refresh_after_another_note_changes() {
        const target = AppController.newNote("Backlink target 145");
        const source = AppController.newNote("Backlink source 145");
        tc.madeNotes.push(target, source);
        AppController.setNoteBody(source, "See [[Backlink target 145]]");
        AppController.activeNoteId = target;
        const nv = make();
        try {
            const ed = editorOf(nv);
            verify(nv._incoming.some(link => link.noteId === source));
            ed.insert(ed.length, "local edit");
            nv._flushPending();
            nv._refreshLinks();
            verify(nv._incoming.some(link => link.noteId === source));
            AppController.setNoteBody(source, "Removed link");
            nv._refreshLinks();
            verify(!nv._incoming.some(link => link.noteId === source));
            AppController.setNoteBody(source, "See [[Backlink target 145]] again");
            nv._refreshLinks();
            verify(nv._incoming.some(link => link.noteId === source));
        } finally {
            nv.destroy();
            wait(0);
        }
    }

    function test_unchanged_note_list_keeps_rows_but_rechecks_search_offsets() {
        const n = AppController.newNote("Row offset probe");
        tc.madeNotes.push(n);
        const body = "first line\nperfRowNeedle";
        AppController.setNoteBody(n, body);
        const nv = make();
        try {
            const list = findChild(nv, "notes-list-pane");
            list.setFilter("perfRowNeedle");
            const result = () => list.rows.find(r => r.kind === "note" && r.note.id === n).note;
            compare(result().offset, body.indexOf("perfRowNeedle"));
            const previous = list.rows;
            list.rebuildNow();
            verify(list.rows === previous, "unchanged results should preserve the ListView delegates");
            AppController.setNoteBody(n, "preamble\n" + body);
            list.rebuildNow();
            compare(result().offset, body.indexOf("perfRowNeedle") + "preamble\n".length);
            compare(result().excerpt, "perfRowNeedle");
        } finally {
            nv.destroy();
            wait(0);
        }
    }

    function test_dense_markdown_scroll_keeps_the_viewport_decorated_data() {
        return [{ tag: "short dense note", rows: 240 }, { tag: "long dense note", rows: 500 }];
    }
    function test_dense_markdown_scroll_keeps_the_viewport_decorated(data) {
        const n = AppController.newNote("dense note");
        tc.madeNotes.push(n);
        AppController.activeNoteId = n;
        const nv = make();
        const ed = editorOf(nv);
        const live = findChild(nv, "md-live-preview");
        const scroll = live.flickable;
        const row = "- [ ] **Действие** `значение` [ссылка](https://example.org)\n";
        const text = row.repeat(data.rows);
        ed.forceActiveFocus();
        ed.clear();
        const viewport = live.viewport;
        live.viewport = createTemporaryQmlObject('import QtQuick; Item { height: 0 }', nv);
        ed.insert(0, text);
        wait(0);
        live._refreshDecorations();
        compare(live.decorations.length, 0, "a collapsed pane cannot display the entire document");
        live.viewport = viewport;
        tryVerify(() => live._windowed && live.decorations.length > 0 && scroll.height > 0);
        const has = (kind, at) => live.decorations.some(d => d.kind === kind && d.start === at);
        for (const i of [0, 130, Math.floor(data.rows * .7), data.rows - 1, 12]) {
            const at = i * row.length;
            const y = ed.positionToRectangle(at).y + ed.y;
            scroll.contentY = Math.max(0, Math.min(y - scroll.height / 2, scroll.contentHeight - scroll.height));
            tryVerify(() => has("task", at) && has("link", at) && has("inlineCode", at),
                      3000, "missing markup at row " + i);
            verify(live.decorations.length < 240, "offscreen rows must not create delegates");
            verify(findChild(nv, "md-live-inline-code") !== null);
            verify(findChild(nv, "md-live-link-underline") !== null);
        }
        compare(ed.text, text);
        nv.destroy();
        wait(0);
    }

    function test_large_note_paste_and_navigation_stay_windowed_and_responsive() {
        const n = AppController.newNote("large perf note");
        tc.madeNotes.push(n);
        AppController.activeNoteId = n;
        const nv = make();
        const ed = editorOf(nv);
        const live = findChild(nv, "md-live-preview");
        verify(live !== null);

        const chunk = "## Section\n\nParagraph with **bold**, _italic_, `code`, [link](https://example.com) and [[wiki]].\n\n"
                    + "- [ ] open item\n- [x] done item\n\n| col1 | col2 |\n|---|---|\n| val | 42 |\n\n```cpp\nint x = 1;\n```\n\n";
        let big = "# Large Note\n\n";
        for (let i = 0; i < 250; i++) big += chunk;
        verify(big.length > 40000);

        const t0 = Date.now();
        ed.text = big;
        wait(10);
        verify(ed.lineCount > 2000);
        verify(live._windowed, "large note activates viewport windowing");
        verify(live.decorations.length > 0);
        verify(live.decorations.length < 250, "decorations remain bounded to the viewport slice");

        ed.cursorPosition = 10;
        ed.cursorPosition = 14;
        ed.cursorPosition = Math.floor(ed.length / 2);
        ed.cursorPosition = ed.length - 20;
        ed.cursorPosition = 5;
        wait(0);
        const elapsedMs = Date.now() - t0;
        verify(elapsedMs < 15000, "large note load and cross-file caret jumps took " + elapsedMs + " ms");

        nv.destroy();
        wait(0);
    }
}
