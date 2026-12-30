// A one-letter fix in a runbook must not create a whole-file diff in Git.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/MarkdownSource.js" as Source

TestCase {
    id: tc
    name: "MarkdownSource"
    when: windowShown
    visible: true
    width: 900
    height: 580

    Item { id: host; anchors.fill: parent }
    readonly property string original: "# Deploy\r\n\r\nkeep\u00a0this\n\nBuild 🚧\r\nLast\r\n"
    property string settings: ""
    property string current: ""
    property string page: ""
    property var made: []
    SignalSpy { id: recovered; target: AppController; signalName: "quickNoteSaved" }

    function init() {
        tc.settings = AppController.appSettingsJson;
        tc.current = AppController.activeNoteId;
        AppController.clearPendingUndo();
        recovered.clear();
    }

    function cleanup() {
        if (tc.page) AppController.deleteDocPage(tc.page);
        tc.page = "";
        for (const id of tc.made) AppController.deleteNote(id);
        tc.made = [];
        if (tc.current) AppController.activeNoteId = tc.current;
        AppController.appSettingsJson = tc.settings;
        AppController.clearPendingUndo();
    }

    function edit(field) {
        field.forceActiveFocus();
        tryCompare(field, "activeFocus", true);
        const word = field.text.indexOf("this");
        verify(word >= 0);
        field.cursorPosition = word + 4;
        keyClick(Qt.Key_X);
        verify(field.text.includes("thisx"));
    }

    function note(mode, body) {
        const id = AppController.newNote("Deploy");
        tc.made.push(id);
        AppController.setNoteBody(id, body || tc.original);
        const nv = createTemporaryQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host);
        nv._switchNoteMode(mode);
        return nv;
    }

    function caretInViewport(field, viewport) {
        const rect = field.cursorRectangle;
        const y = field.mapToItem(viewport, 0, rect.y).y;
        return y >= -1 && y + rect.height <= viewport.height + 1;
    }

    function test_paging_moves_the_caret_and_keeps_selection_data() {
        return ["edit", "split", "rich"].map(mode => ({ tag: mode, mode: mode }));
    }

    function test_paging_moves_the_caret_and_keeps_selection(data) {
        const text = "# Deploy\n\n" + "- [ ] Check the release log\n".repeat(500);
        const nv = tc.note(data.mode, text);
        const field = findChild(nv, "notesEditor");
        let viewport = field.parent;
        while (viewport && viewport.contentY === undefined) viewport = viewport.parent;
        verify(!!viewport);
        field.forceActiveFocus();
        keySequence(StandardKey.MoveToStartOfDocument);
        tryCompare(field, "cursorPosition", 0);
        tryVerify(() => viewport.contentHeight > 3 * viewport.height && tc.caretInViewport(field, viewport));
        keyClick(Qt.Key_PageDown);
        tryVerify(() => viewport.contentY > 0 && field.cursorPosition > 0 && tc.caretInViewport(field, viewport));
        const anchor = field.cursorPosition;
        const from = viewport.contentY;
        keyClick(Qt.Key_PageDown, Qt.ShiftModifier);
        tryVerify(() => viewport.contentY > from && tc.caretInViewport(field, viewport));
        compare(field.selectionStart, anchor);
        verify(field.selectionEnd > anchor);
        const end = field.cursorPosition;
        keyClick(Qt.Key_PageUp, Qt.ShiftModifier);
        tryVerify(() => field.cursorPosition < end && tc.caretInViewport(field, viewport));
        verify(field.selectionStart === anchor || field.selectionEnd === anchor);
        keySequence(StandardKey.MoveToEndOfDocument);
        tryCompare(field, "cursorPosition", field.length);
        tryVerify(() => tc.caretInViewport(field, viewport));
        nv._flushPending();
        compare(AppController.noteBody(tc.made[0]), text);
        // Close the live view before cleanup deletes all of its rows.
        nv.destroy();
        wait(0);
    }

    function test_live_page_crosses_blocks_without_losing_the_pending_edit() {
        const text = "# Deploy\n\n" + "Confirm deployment.\n\n".repeat(100);
        const nv = tc.note("live", text);
        const live = findChild(nv, "notes-live");
        const view = findChild(live, "md-block-view");
        tryVerify(() => view.count > 50);
        live.editLine(0, false);
        tryCompare(live.editor, "activeFocus", true);
        keyClick(Qt.Key_X);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => live.sourceLine() > 2 && tc.caretInViewport(live.editor, view));
        const line = live.sourceLine();
        keyClick(Qt.Key_PageUp);
        tryVerify(() => live.sourceLine() < line && tc.caretInViewport(live.editor, view));
        keyClick(Qt.Key_PageDown, Qt.ShiftModifier);
        tryVerify(() => live.editor.selectedText.includes("\n") && tc.caretInViewport(live.editor, view));
        nv._flushPending();
        compare(AppController.noteBody(tc.made[0]), text.replace("Deploy", "Deployx"));
        nv.destroy();
        wait(0);
    }

    function test_live_document_boundaries_reveal_unloaded_blocks() {
        const text = "# Deploy\n\n" + "Confirm deployment.\n\n".repeat(220) + "Last row";
        const live = createTemporaryQmlObject('import TodoCpp; MdBlockEditor { anchors.fill: parent }', host);
        const view = findChild(live, "md-block-view");
        live.text = text;
        tryVerify(() => view.count > 180);
        live.editLine(0, true);
        tryCompare(live.editor, "activeFocus", true);
        keySequence(StandardKey.MoveToEndOfDocument);
        tryVerify(() => view.contentY > view.height && tc.caretInViewport(live.editor, view));
        compare(live.editor.text, "Last row");
        keySequence(StandardKey.MoveToStartOfDocument);
        tryVerify(() => live.sourceLine() === 0 && tc.caretInViewport(live.editor, view));
        keySequence(StandardKey.SelectEndOfDocument);
        tryCompare(live.editor, "selectedText", text);
        tryVerify(() => tc.caretInViewport(live.editor, view));
        keySequence(StandardKey.SelectStartOfDocument);
        tryVerify(() => live.editor.cursorPosition === 0 && tc.caretInViewport(live.editor, view));
        verify(view.contentHeight < live.editor.height * 2);
    }

    function test_reader_pages_within_a_long_code_block() {
        const reader = createTemporaryQmlObject('import TodoCpp; MdView { anchors.fill: parent; document: MdDocument { palette: Theme.mdPalette } }', host);
        reader.document.text = "~~~log\n" + "INFO check\n".repeat(160) + "~~~";
        reader.document.flush();
        reader.forceActiveFocus();
        tryVerify(() => reader.contentHeight > 3 * reader.height);
        const start = reader.contentY;
        keyClick(Qt.Key_PageDown);
        tryVerify(() => reader.contentY > start && reader.contentY <= start + reader.height);
        keyClick(Qt.Key_PageUp);
        tryVerify(() => Math.abs(reader.contentY - start) < 1);
        keySequence(StandardKey.MoveToEndOfDocument);
        tryVerify(() => reader.atYEnd);
        keySequence(StandardKey.MoveToStartOfDocument);
        tryVerify(() => reader.atYBeginning);
    }

    function test_wiki_targets_do_not_pick_the_wrong_runbook() {
        const nv = tc.note("edit");
        const api = AppController.newNote("Runbook", "API");
        const db = AppController.newNote("Runbook", "DB");
        tc.made.push(api, db);
        const copied = nv._wikiTarget(api, "Runbook", "API", false);
        compare(AppController.resolveNoteLink(copied, false).noteId, api);
        compare(AppController.resolveNoteLink(copied, true).noteId, api);
        const collision = AppController.newNote("Runbook", "API");
        tc.made.push(collision);
        compare(nv._wikiTarget(api, "Runbook", "API", false), "");
        const inserted = nv._wikiTarget(api, "Runbook", "API", true);
        compare(AppController.resolveNoteLink(inserted, true).noteId, api);
        const empty = Source.noteHints(AppController.noteListRows(""), AppController.notes);
        verify(!!empty[api] && !!empty[collision] && empty[api] !== empty[collision]);
        AppController.setNoteBody(api, "# Runbook\n\nPayment service");
        AppController.setNoteBody(collision, "# Runbook\n\nReview service");
        const labelled = Source.noteHints(AppController.noteListRows(""), AppController.notes);
        verify(labelled[api].includes("Payment service"));
        verify(labelled[collision].includes("Review service"));
        compare(labelled[db], undefined);
        AppController.activeNoteId = tc.made[0];
        nv.acTrigger = "[[";
        nv.acFilter = "API/Runbook";
        nv._rebuildMatches();
        const apiMatches = nv.acMatches.filter(row => row.kind === "note" && row.label === "Runbook");
        compare(apiMatches.length, 2);
        verify(apiMatches.every(row => row.sub.startsWith("API")));
        nv.acFilter = "Review service";
        nv._rebuildMatches();
        compare(nv.acMatches[0].id, collision);
    }

    function test_note_edits_and_undo_preserve_untouched_lines_data() {
        return ["edit", "split", "rich", "live"].map(mode => ({ tag: mode, mode: mode }));
    }

    function test_note_edits_and_undo_preserve_untouched_lines(data) {
        const nv = tc.note(data.mode);
        const live = findChild(nv, "notes-live");
        if (data.mode === "live") live.editLine(2, false);
        const field = data.mode === "live" ? live.editor : findChild(nv, "notesEditor");
        tc.edit(field);
        nv._flushPending();
        compare(AppController.noteBody(tc.made[0]), tc.original.replace("this", "thisx"));
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        nv._flushPending();
        compare(AppController.noteBody(tc.made[0]), tc.original);
        wait(30);
        verify(field.canRedo, "a queued text layout removed the edit from history");
        keySequence(StandardKey.Redo);
        nv._flushPending();
        compare(AppController.noteBody(tc.made[0]), tc.original.replace("this", "thisx"));
        compare(field.getText(field.cursorPosition - 1, field.cursorPosition), "x");
        verify(!field.canRedo);
    }

    function test_page_edits_preserve_untouched_lines_data() {
        return ["edit", "split", "live"].map(mode => ({ tag: mode, mode: mode }));
    }

    function test_page_edits_preserve_untouched_lines(data) {
        tc.page = AppController.newDocPage("Deploy");
        AppController.setDocPageBody(tc.page, tc.original);
        const pane = createTemporaryQmlObject('import TodoCpp; MdEditorPane { anchors.fill: parent }', host);
        pane.mode = data.mode;
        pane.pageId = tc.page;
        const live = findChild(pane, "docpage-live");
        if (data.mode === "live") live.editLine(2, false);
        tc.edit(data.mode === "live" ? live.editor : findChild(pane, "docpage-text"));
        pane.flush();
        compare(AppController.docPageBody(tc.page), tc.original.replace("this", "thisx"));
    }

    function test_external_update_keeps_the_recovered_source() {
        const nv = tc.note("rich");
        tc.edit(findChild(nv, "notesEditor"));
        AppController.setNoteBody(tc.made[0], "From the IDE");
        compare(recovered.count, 1);
        const backup = recovered.signalArguments[0][2];
        tc.made.push(backup);
        compare(AppController.noteBody(backup), tc.original.replace("this", "thisx"));
        compare(AppController.noteBody(tc.made[0]), "From the IDE");
    }

    function test_each_crlf_boundary_and_log_append() {
        const original = "\r\nline 1\nline 2\r\n🚀\r\n\r\n";
        const plain = original.replace(/\r\n/g, "\n");
        for (let i = 0, pos = 0; i <= plain.length; ++i) {
            compare(Source.rawOffset(original, plain.length, i), pos);
            pos += original.slice(pos, pos + 2) === "\r\n" ? 2 : 1;
        }
        const log = "2026-01-03T11:40:00Z INFO response=200 elapsed=84ms\r\n".repeat(5000);
        const view = log.replace(/\r\n/g, "\n");
        compare(Source.withEdit(log, view, view + "done\n"), log + "done\r\n");
        compare(Source.withEdit(original, plain, plain.replace("🚀", "🚧")), original.replace("🚀", "🚧"));
        compare(Source.withEdit(original, plain, ""), "");
        compare(Source.withEdit(original, plain, plain), original);
    }
}
