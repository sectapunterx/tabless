// How a note opens. Stable 0.9.2 opens it split (the source beside the drawn
// note); feature opens it rich: one editor, the markup hidden away from the
// caret (Obsidian's live preview). A "live" stored by 0.9.1 under notes.mode
// keeps nobody in the in-place block editor.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "NotesSplit"
    when: windowShown
    visible: true
    width: 1100
    height: 700

    Item { id: host; anchors.fill: parent }
    property var seeded: []

    function cleanup() {
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteNote(tc.seeded[i]);
        tc.seeded = [];
    }
    function find(root, name) {
        if (!root) return null;
        if (root.objectName === name) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const f = find(kids[i], name);
            if (f) return f;
        }
        return null;
    }
    function open(body) {
        const id = AppController.newNote("view probe");
        tc.seeded.push(id);
        AppController.setNoteBody(id, body);
        AppController.activeNoteId = id;
        const nv = createTemporaryQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host);
        tryVerify(() => nv._loadedOnce);
        return nv;
    }

    function test_a_note_opens_rich_even_after_a_stored_live() {
        AppController.appSettingsJson = JSON.stringify({ notes: { mode: "live" } });
        const nv = open("# Probe\n\nSome **bold** text.\n");
        compare(nv.viewMode, "rich");
        const source = find(nv, "notesEditor");
        verify(source.visible, "the note's text is not shown");
        compare(find(nv, "notes-live"), null, "rich should not construct a second editor");
        compare(find(nv, "notesPreview"), null, "the split renderer is only needed on request");
        // Ctrl+A takes the note's text but not its title; again, everything.
        source.forceActiveFocus();
        keySequence(StandardKey.SelectAll);
        compare(source.selectedText, "Some **bold** text.\n");
        keySequence(StandardKey.SelectAll);
        compare(source.selectedText.indexOf("# Probe"), 0);
        // Shift+Down runs on from line to line: the note is one text.
        source.cursorPosition = 0;
        keyClick(Qt.Key_Down, Qt.ShiftModifier);
        keyClick(Qt.Key_Down, Qt.ShiftModifier);
        verify(source.selectedText.indexOf("# Probe") === 0 && source.selectedText.length > "# Probe".length,
               JSON.stringify(source.selectedText));
    }

    function test_search_button_and_empty_context_leave_room_for_the_note() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "rich" } });
        const nv = open("# Editable\n\nOnly this paragraph.");
        const pane = find(nv, "notes-links-pane");
        const ed = find(nv, "notesEditor");
        const button = find(nv, "notes-find-here");
        tryCompare(pane, "visible", false);
        verify(button.visible);
        ed.forceActiveFocus();
        ed.select(12, 16);
        const selected = ed.selectedText;
        mouseClick(button);
        const bar = findChild(nv, "note-find-bar");
        tryCompare(bar, "visible", true);
        compare(bar.query, selected);
        keyClick(Qt.Key_Escape);
        tryCompare(ed, "activeFocus", true);
        compare(ed.text, "# Editable\n\nOnly this paragraph.");
    }

    function test_fresh_template_is_one_undoable_native_edit() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "rich" } });
        const nv = open("# Keep\n\nPrevious text.");
        const previous = AppController.activeNoteId;
        nv.newNoteAndEdit();
        const draft = AppController.activeNoteId;
        verify(draft && draft !== previous);
        tc.seeded.push(draft);
        const button = find(nv, "notes-tpl-bug");
        const ed = find(nv, "notesEditor");
        tryVerify(() => !!button && button.visible && button.width > 0);
        mouseClick(button);
        tryCompare(ed, "text", I18n.t("notes.tpl.bugBody"));
        verify(ed.cursorPosition > ed.text.indexOf("\n- "));
        verify(ed.canUndo);
        ed.undo();
        compare(ed.text, "");
        compare(AppController.noteBody(previous), "# Keep\n\nPrevious text.");
    }

    function test_split_shows_two_halves() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "split" } });
        const nv = open("# Split probe\n\n| a | b |\n|---|---|\n| 1 | 2 |\n");
        compare(nv.viewMode, "split");
        const preview = find(nv, "notesPreview");
        const source = find(nv, "notesEditor");
        tryVerify(() => preview.visible, 1000, "the drawn note is not beside the source");
        verify(source.visible);
        tryVerify(() => preview.width > 0 && Math.abs(preview.width - source.width) < nv.width * 0.2, 1000,
                  "preview " + preview.width + " vs source " + source.width);
    }

    function test_find_reveals_the_same_long_document_section_in_both_panes() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "edit" } });
        const body = "# Context\n\n" + "## Detail\n\n- [ ] Check the gateway\n\n".repeat(75)
            + "## Outcome\n\nFinalReference";
        const nv = open(body);
        const source = find(nv, "notesEditor");
        compare(find(nv, "notesPreview"), null);
        source.forceActiveFocus();
        source.cursorPosition = source.length;
        waitForRendering(source);
        nv._switchNoteMode("split");
        const preview = find(nv, "notesPreview");
        verify(preview !== null);
        tryVerify(() => preview.visible && preview.count > 30);
        source.forceActiveFocus();
        nv.focusSearch();
        const bar = findChild(nv, "note-find-bar");
        const field = findChild(bar, "note-find-field");
        field.text = "FinalReference";
        tryCompare(bar, "totalMatches", 1);
        const last = preview.count - 1;
        tryVerify(() => {
            const item = preview.itemAtIndex(last);
            if (!item) return false;
            const p = item.mapToItem(preview, 0, 0);
            return p.y >= -1 && p.y < preview.height;
        });
        field.text = "Context";
        tryVerify(() => preview.atYBeginning);
        compare(source.text, body);
        verify(nv.handleBack());
        tryCompare(source, "selectedText", "Context");
    }

    function test_modes_are_reachable_with_the_pointer_and_keep_unsaved_input() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "rich" } });
        const nv = open("# First\n");
        const source = find(nv, "notesEditor");
        const actions = find(nv, "notes-actions");
        const menu = findChild(nv, "notes-actions-menu");
        source.insert(source.length, "Pending change");
        for (const mode of ["split", "edit", "rich"]) {
            mouseClick(actions);
            tryCompare(menu, "opened", true);
            const item = findChild(menu, "notes-mode-" + mode);
            tryVerify(() => !!item && item.visible && item.width > 0);
            mouseClick(item);
            tryCompare(menu, "visible", false);
            compare(nv.viewMode, mode);
            compare(source.text, "# First\nPending change");
            compare(AppController.notesState, source.text);
        }
    }

    function test_find_close_and_back_restore_the_match_to_the_editor() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "edit" } });
        const nv = open("# Find\nA unique needle.\n");
        const source = find(nv, "notesEditor");
        source.forceActiveFocus();
        for (const mouse of [true, false]) {
            // Main routes Ctrl+F to this method. The isolated view has no key router.
            nv.focusSearch();
            const bar = findChild(nv, "note-find-bar");
            tryCompare(bar, "visible", true);
            const field = findChild(bar, "note-find-field");
            field.text = "needle";
            tryVerify(() => bar.current >= 0);
            if (mouse) mouseClick(findChild(bar, "note-find-close"));
            else verify(nv.handleBack());
            tryCompare(bar, "visible", false);
            tryCompare(source, "activeFocus", true);
            compare(source.selectedText, "needle");
        }
    }

    function test_ctrl_shift_m_steps_rich_split_edit() {
        AppController.appSettingsJson = JSON.stringify({ notes: { view: "rich" } });
        const nv = open("text");
        compare(nv.viewMode, "rich");
        nv.forceActiveFocus();
        keyClick(Qt.Key_M, Qt.ControlModifier | Qt.ShiftModifier);
        compare(nv.viewMode, "split");
        keyClick(Qt.Key_M, Qt.ControlModifier | Qt.ShiftModifier);
        compare(nv.viewMode, "edit");
        keyClick(Qt.Key_M, Qt.ControlModifier | Qt.ShiftModifier);
        compare(nv.viewMode, "rich");
        compare(JSON.parse(AppController.appSettingsJson).notes.view, "rich");
    }
}
