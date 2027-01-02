// Docs pages in the view.
//
// test_doc_pages.cpp covers the tree itself — parenting, ordering, deleting a
// subtree. These cover what the pane does with it: which rows it draws, what a
// closed parent hides, and the flush that keeps an edit from being dropped when
// the open page changes.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "DocsPages"
    when: windowShown
    visible: true
    width: 1000
    height: 700

    Item { id: host; anchors.fill: parent }

    property var seeded: []

    function page(title, parentId) {
        const id = AppController.newDocPage(title, parentId || "");
        tc.seeded.push(id);
        return id;
    }

    function cleanup() {
        // Deleting a root takes its subtree, so ids already gone are no-ops.
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteDocPage(tc.seeded[i]);
        tc.seeded = [];
        AppController.clearPendingUndo();
    }


    // ── The editor ──

    function makeEditor(pageId) {
        const e = createTemporaryQmlObject(
            'import TodoCpp; MdEditorPane { width: 600; height: 400 }', host);
        verify(e !== null);
        e.pageId = pageId;
        return e;
    }

    function test_the_editor_loads_the_page_body() {
        const id = page("Runbook");
        AppController.setDocPageBody(id, "# Runbook\n\nthe steps");

        const ed = makeEditor(id);

        const area = findChild(ed, "docpage-text");
        verify(area !== null);
        compare(area.text, "# Runbook\n\nthe steps");
    }

    function test_only_the_visible_split_parses_changes_and_the_editor_keeps_undo() {
        const id = page("Split");
        const original = "# Runbook\n\nthe steps";
        AppController.setDocPageBody(id, original);
        const ed = createTemporaryQmlObject(
            'import TodoCpp; MdEditorPane { width: 800; height: 500; mode: "edit" }', host);
        ed.pageId = id;
        const area = findChild(ed, "docpage-text");
        ed.revealLine(2, {column: 4, anchor: "steps"});
        compare(area.cursorPosition, original.indexOf("steps"));
        compare(findChild(ed, "docpage-preview"), null);

        ed.mode = "split";
        const preview = findChild(ed, "docpage-preview");
        tryVerify(() => preview.visible && preview.document.live && preview.count > 0);
        const count = preview.count;
        ed.mode = "edit";
        verify(!preview.document.live);
        area.insert(area.length, "\n\n## Next");
        area.select(area.length - 4, area.length);
        compare(preview.count, count);
        ed.mode = "split";
        compare(findChild(ed, "docpage-preview"), preview);
        tryVerify(() => preview.count > count);
        compare(preview.document.text, area.text);
        compare(area.selectedText, "Next");
        verify(area.activeFocus);
        verify(area.canUndo);
        area.undo();
        compare(area.text, original);
        tryCompare(preview, "count", count);

        ed.visible = false;
        verify(!preview.document.live);
        area.redo();
        compare(preview.count, count);
        ed.visible = true;
        tryVerify(() => preview.count > count);
        ed.flush();
        compare(AppController.docPageBody(id), original + "\n\n## Next");
    }

    // The debounce means the last keystrokes are only in the text field; a
    // caller that switches pages has to flush or they are dropped.
    function test_flushing_writes_what_was_typed() {
        const id = page("Runbook");
        const ed = makeEditor(id);
        const area = findChild(ed, "docpage-text");

        area.text = "typed but not yet saved";
        ed.flush();

        compare(AppController.docPageBody(id), "typed but not yet saved");
    }

    function test_changing_the_page_loads_the_other_body() {
        const a = page("A");
        const b = page("B");
        AppController.setDocPageBody(a, "body A");
        AppController.setDocPageBody(b, "body B");

        const ed = makeEditor(a);
        const area = findChild(ed, "docpage-text");
        compare(area.text, "body A");

        ed.pageId = b;

        compare(area.text, "body B");
    }

    function test_reopen_a_page_and_restore_its_caret_only_for_the_original_team() {
        const home = AppController.activeProfileId;
        const a = page("Runbook");
        const b = page("Release checklist");
        AppController.setDocPageBody(a, "# Runbook\n\nExact position\n\nEnd");
        AppController.activeDocPageId = a;
        const nv = createTemporaryQmlObject('import TodoCpp; NotesView { width: 900; height: 600; mode: "docs" }', host);
        tryCompare(nv, "pageId", a);
        const live = findChild(nv, "docpage-live");
        live.editLine(2, false);
        const field = live.editor;
        tryCompare(field, "activeFocus", true);
        field.cursorPosition = 5;
        keyClick(Qt.Key_X);
        const typed = field.text;
        const at = field.cursorPosition;
        compare(typed.toLowerCase(), "exactx position");
        nv.openPage(b);
        nv.openPage(a);
        live.focusEnd();
        tryCompare(field, "activeFocus", true);
        compare(field.text, typed);
        compare(field.cursorPosition, at);
        verify(AppController.docPageBody(a).includes(typed));
        const other = AppController.duplicateProfile(home, "Another runbook");
        verify(other && other !== home);
        try {
            tryCompare(nv, "pageId", a);
            live.focusEnd();
            tryCompare(field, "activeFocus", true);
            compare(field.text, "End");
            live.editLine(2, false);
            field.cursorPosition = 2;
            keyClick(Qt.Key_Y);
            AppController.activeProfileId = home;
            tryCompare(nv, "pageId", a);
            live.focusEnd();
            tryCompare(field, "activeFocus", true);
            compare(field.text, typed);
            compare(field.cursorPosition, at);
            nv.selectDocTab("ref");
            nv.mode = "notes";
            nv.mode = "docs";
            compare(nv.docTab, "ref");
            compare(nv.pageId, "");
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_no_page_shows_the_placeholder() {
        const ed = makeEditor("");

        const area = findChild(ed, "docpage-text");
        compare(area.text, "");
    }

    // Flushing with nothing open must not write to a page that is not there.
    function test_flushing_with_no_page_is_harmless() {
        const ed = makeEditor("");
        ed.flush();
        verify(true);
    }

    // "+" inside the debounce window used to write the previous page's draft
    // into the page being opened, and lose it from the page it was typed in.
    // Every change of pageId now flushes to the page the text field holds.
    function test_changing_page_without_a_flush_keeps_the_draft_where_it_was_typed() {
        const a = page("Draft A");
        const b = page("Draft B");
        AppController.setDocPageBody(a, "body A");
        AppController.setDocPageBody(b, "body B");
        const ed = makeEditor(a);
        const area = findChild(ed, "docpage-text");

        area.text = "unsaved draft for A";
        ed.pageId = b;   // no explicit flush — the way "+" changes it

        compare(AppController.docPageBody(a), "unsaved draft for A");
        compare(AppController.docPageBody(b), "body B");
        compare(area.text, "body B");
    }

    function test_equal_document_text_never_inherits_undo_or_redo() {
        const a = page("Private");
        const b = page("Shared");
        const c = page("Copy");
        AppController.setDocPageBody(a, "text");
        AppController.setDocPageBody(b, "text!");
        AppController.setDocPageBody(c, "text!");
        const ed = makeEditor(a);
        const area = findChild(ed, "docpage-text");
        area.insert(area.length, "!");
        verify(area.canUndo);
        ed.pageId = b;
        compare(area.text, "text!");
        verify(!area.canUndo);
        area.insert(area.length, " private");
        area.undo();
        verify(area.canRedo);
        ed.pageId = c;
        compare(area.text, "text!");
        verify(!area.canRedo);
        compare(AppController.docPageBody(a), "text!");
        compare(AppController.docPageBody(b), "text!");
    }

    // ── Moving pages (KNOW-20) ──
    // moveDocPage existed with no way to reach it: a page made in the wrong
    // place stayed there. The row menu and Ctrl+arrows on the tree move it.

    function childIds(parentId) {
        const kids = AppController.docPageChildren(parentId);
        const out = [];
        for (let i = 0; i < kids.length; i++) out.push(kids[i].id);
        return out;
    }

    // KNOW-18: "Load images" was a switch on the editor's one document, so it
    // stayed on for every page opened after the one it was pressed on.
    function test_remote_images_are_allowed_for_one_page_only() {
        const a = page("Trusted");
        const b = page("Imported");
        const ed = makeEditor(a);
        const doc = findChild(ed, "docpage-preview").document;
        const live = findChild(ed, "docpage-live").document;
        doc.allowRemoteImages = true;
        live.allowRemoteImages = true;

        ed.pageId = b;

        verify(!doc.allowRemoteImages);
        verify(!live.allowRemoteImages);
    }
}
