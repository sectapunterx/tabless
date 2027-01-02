// The notes and doc page editors, driven with real keys (audit 2026-09-30).
//
// KNOW-5: formatting keys wrap the selection; Tab and heading cycling act on
// every selected line. KNOW-14: the doc page editor has the same keyboard.
// KNOW-15: the page head follows a rename. KNOW-7: the list is reachable at
// any width and the header names the open note. KNOW-8: the links pane shows
// who links here, and a link to an existing note is not "broken".
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "KnowEditors"
    when: windowShown
    visible: true
    width: 900
    height: 600

    Item { id: host; anchors.fill: parent }

    property var seeded: []
    property var pages: []
    SignalSpy { id: recovered; target: AppController; signalName: "quickNoteSaved" }
    SignalSpy { id: knowledgeMatch; target: AppController; signalName: "openKnowledgeMatchRequested" }

    // Ctrl+Z past a block's history is the app's undo: with the deletes of
    // an earlier cleanup still on it, it brought those notes back.
    function initTestCase() {
        // These cases drive the in-place block editor ("live"); notes open
        // split since 0.9.2, so ask for it.
        AppController.appSettingsJson = JSON.stringify(Object.assign({}, JSON.parse(AppController.appSettingsJson || "{}"),
                                                                     { notes: { view: "live" } }));
    }
    function init() { AppController.clearPendingUndo(); }
    function cleanup() {
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteNote(tc.seeded[i]);
        tc.seeded = [];
        for (let i = 0; i < tc.pages.length; i++) AppController.deleteDocPage(tc.pages[i]);
        tc.pages = [];
        AppController.clearPendingUndo();
    }

    function makeNotes(w) {
        const nv = createTemporaryQmlObject('import TodoCpp; NotesView { width: ' + (w || 900) + '; height: 600 }', host);
        tryVerify(function () { return nv._loadedOnce; });
        return nv;
    }
    function note(title, body) {
        const id = AppController.newNote(title);
        if (body !== undefined) AppController.setNoteBody(id, body);
        tc.seeded.push(id);
        return id;
    }

    function recoveredNote(text) {
        compare(recovered.count, 1);
        const [message, owner, id, line] = recovered.signalArguments[0];
        tc.seeded.push(id);
        compare(owner, AppController.activeProfileId);
        compare(line, -1);
        const notes = AppController.notes;
        const row = notes.indexOfId(id);
        verify(row >= 0);
        verify(notes.data(notes.index(row, 0), notes.roleOf("pinned")));
        verify(message.includes(notes.data(notes.index(row, 0), notes.roleOf("title"))));
        compare(AppController.noteBody(id), text);
        return id;
    }

    function test_concurrent_note_change_recovers_exact_unsaved_text_without_navigation() {
        const n = note("Competing drafts", "# Draft\n\nOriginal");
        const nv = makeNotes();
        nv.viewMode = "edit";
        const ed = findChild(nv, "notesEditor");
        const mine = "# Draft\n\n    A local edit  \n";
        const theirs = "# Draft\n\nExternal change";
        recovered.clear();
        ed.text = mine;
        AppController.setNoteBody(n, theirs);
        const copy = recoveredNote(mine);
        compare(AppController.activeNoteId, n);
        compare(ed.text, theirs);
        nv._flushPending();
        compare(recovered.count, 1);
        compare(AppController.noteBody(n), theirs);
        compare(AppController.noteBody(copy), mine);
        // The same version arriving through another editor needs no copy.
        ed.text = mine;
        AppController.setNoteBody(n, mine);
        nv._flushPending();
        compare(recovered.count, 1);
    }

    function test_concurrent_page_change_recovers_even_before_block_commit() {
        const n = note("Background note", "unchanged");
        const p = AppController.newDocPage("Local page");
        tc.pages.push(p);
        const nv = liveNotes(n);
        nv.openPage(p);
        const live = findChild(findChild(nv, "knowledge-page"), "docpage-live");
        const before = AppController.docPageBody(p);
        recovered.clear();
        live.editLine(0, false);
        verify(live.editor.activeFocus);
        typeStr(" FAST");
        compare(live.editor.text, "# Local page FAST");
        const theirs = "# Local page\n\nSomeone else edited the page";
        AppController.setDocPageBody(p, theirs);
        recoveredNote(before.replace("Local page", "Local page FAST"));
        compare(AppController.activeNoteId, n);
        compare(AppController.noteBody(n), "unchanged");
        compare(nv.pageId, p);
        nv._flushPending();
        compare(recovered.count, 1);
        compare(AppController.docPageBody(p), theirs);
        compare(live.rawText, theirs);
        compare(AppController.preserveEditorDraft("absent-profile", "Other", "Denied"), "");
        compare(recovered.count, 1);
    }

    function test_ctrl_b_wraps_the_selection_in_notes() {
        const id = note("sel probe", "one word here");
        AppController.activeNoteId = id;
        const nv = makeNotes();
        const ed = findChild(nv, "notesEditor");
        ed.forceActiveFocus();
        ed.select(4, 8);
        keyClick(Qt.Key_B, Qt.ControlModifier);
        compare(ed.text, "one **word** here");
        ed.select(0, 3);
        keyClick(Qt.Key_K, Qt.ControlModifier);
        compare(ed.text, "[one]() **word** here");
    }

    function test_tab_indents_every_selected_line() {
        const id = note("tab probe", "- a\n- b\n- c");
        AppController.activeNoteId = id;
        const nv = makeNotes();
        const ed = findChild(nv, "notesEditor");
        ed.forceActiveFocus();
        ed.select(0, ed.length);
        keyClick(Qt.Key_Tab);
        compare(ed.text, "  - a\n  - b\n  - c");
    }

    function test_slash_date_leaves_urls_alone() {
        const id = note("slash probe", "");
        AppController.activeNoteId = id;
        const nv = makeNotes();
        const ed = findChild(nv, "notesEditor");
        ed.forceActiveFocus();
        ed.text = "see http://x.com/now";
        ed.cursorPosition = ed.length;
        keyClick(Qt.Key_Return);
        compare(ed.text, "see http://x.com/now\n", "the URL is kept and Enter still ends the line");
        // A slash word of its own still expands.
        ed.text = "due /today";
        ed.cursorPosition = ed.length;
        keyClick(Qt.Key_Tab);
        verify(/^due \d{4}-\d{2}-\d{2}$/.test(ed.text), ed.text);
    }

    // DG-071: the line above the note says what it is and how fresh; there
    // is no toolbar.
    function test_the_meta_line_says_note_and_when() {
        const id = note("Meta probe");
        AppController.activeNoteId = id;
        const nv = makeNotes();
        const meta = findChild(nv, "notes-meta");
        verify(meta !== null);
        const edited = I18n.t("know.edited").arg(I18n.t("know.ago.now"));
        tryCompare(meta, "text", Style.quiet ? edited : I18n.t("know.kind.note") + " · " + edited);
        compare(findChild(nv, "notes-mode-toggle"), null, "no Source button");
        compare(findChild(nv, "notes-attach"), null, "no attach button");
    }

    function test_ago_reads_minutes_hours_and_days() {
        const nv = makeNotes();
        const now = new Date(2026, 9, 9, 12, 0, 0);
        compare(nv.agoText(new Date(2026, 9, 9, 11, 59, 40), now), I18n.t("know.ago.now"));
        compare(nv.agoText(new Date(2026, 9, 9, 11, 55, 0), now), I18n.t("know.ago.min").arg(5));
        compare(nv.agoText(new Date(2026, 9, 9, 9, 0, 0), now), I18n.t("know.ago.hours").arg(3));
        compare(nv.agoText(new Date(2026, 9, 8, 9, 0, 0), now), I18n.t("know.ago.yesterday"));
        compare(nv.agoText(null, now), "");
    }

    // DG-070: a page of the former Docs catalogue opens in the document.
    function test_a_doc_page_opens_in_the_document() {
        const id = AppController.newDocPage("Page probe");
        tc.pages.push(id);
        const nv = makeNotes(1200);
        nv._switchNoteMode("live");
        verify(findChild(nv, "notes-live").visible);
        compare(findChild(nv, "knowledge-page"), null);
        nv.openPage(id);
        const page = findChild(nv, "knowledge-page");
        verify(page.visible);
        compare(page.pageId, id);
        verify(!findChild(nv, "notes-live").visible, "the note gives way to the page");
        verify(!findChild(nv, "notes-links-pane").visible);
        const n = note("Back probe");
        AppController.activeNoteId = n;
        compare(nv.pageId, "", "opening a note closes the page");
    }

    function test_the_list_is_reachable_when_narrow() {
        const nv = makeNotes(700);
        const list = findChild(nv, "notes-list-pane");
        verify(list.visible, "700 px still has room for the list");
        nv.width = 480;
        verify(!list.visible, "folds away when there is no room");
        nv.toggleList();
        verify(list.visible, "and the toggle brings it back");
    }

    // DG-072: the column beside the note — backlinks, external links.
    function test_links_column_shows_backlinks_and_external_links() {
        const target = note("Link target probe", "# Link target probe\n\n[RFC 6585](https://www.rfc-editor.org/rfc/rfc6585 \"429 Too Many Requests\")");
        const other = note("Link source probe", "see [[Link target probe]]");
        AppController.activeNoteId = target;
        const nv = makeNotes(1200);
        verify(nv.showBacklinks, "shown when there is room");
        tryVerify(function () { return nv._incoming.length === 1; });
        compare(nv._incoming[0].noteId, other);
        tryVerify(function () { return nv._external.length === 1; });
        compare(nv._external[0].label, "RFC 6585");
        compare(nv._external[0].title, "429 Too Many Requests");
        const column = findChild(nv, "notes-links-pane");
        const incoming = "incoming-" + other;
        tryVerify(() => !!findChild(column, incoming));
        nv.width = 700;
        tryVerify(() => !!findChild(nv, "notes-links-inline"));
        const inline = findChild(nv, "notes-links-inline");
        tryVerify(() => !!findChild(inline, incoming));
        tryVerify(() => !findChild(column, incoming), 2000, "the hidden column still built the same link");
        nv.width = 1200;
        tryVerify(() => !!findChild(column, incoming));
        tryVerify(() => !findChild(nv, "notes-links-inline"));
    }

    function test_link_search_reaches_the_last_address_without_listing_code_or_duplicates() {
        const links = [];
        for (let i = 0; i < 75; ++i) links.push("https://docs.example/run/" + i);
        const id = note("Links", links.join("\n\n") + "\n\n```\nhttps://ignore.example/trace\n```\n\n"
            + "[**Named** link][guide]\n\n[guide]: https://docs.example/run/74 \"How to recover\"");
        AppController.activeNoteId = id;
        const nv = makeNotes(1200);
        const index = findChild(nv, "note-web-links");
        tryCompare(index, "total", 75);
        compare(nv._external.length, index.pageSize);
        const next = findChild(nv, "note-web-next");
        verify(next && next.enabled);
        next.activated();
        compare(index.offset, index.pageSize);
        const search = findChild(nv, "note-web-search");
        search.forceActiveFocus(Qt.TabFocusReason);
        for (const c of "recover") keyClick(c);
        tryCompare(index, "matches", 1);
        compare(nv._external[0].label, "Named link");
        compare(nv._external[0].url, "https://docs.example/run/74");
        keyClick(Qt.Key_Escape);
        compare(index.matches, 75);
        compare(index.offset, 0);
        for (const c of "run/70") keyClick(c);
        tryCompare(index, "matches", 1);
        compare(nv._external[0].url, "https://docs.example/run/70");
    }

    function test_link_index_reads_the_whole_note_and_discards_late_results_after_switching_profiles() {
        const index = createTemporaryQmlObject("import TodoCpp; NoteWebLinks {}", host);
        const source = "Deployment log\n".repeat(22000) + "\n[Rollback](https://ops.example/last)";
        index.update("work", "same", source, null);
        tryCompare(index, "busy", false, 5000);
        compare(index.total, 1);
        compare(index.rows[0].url, "https://ops.example/last");
        index.update("work", "same", source + "\n\nhttps://old.example/", null);
        index.update("home", "same", "[Manual](https://home.example/)", null);
        compare(index.total, 0);
        tryCompare(index, "busy", false, 5000);
        compare(index.total, 1);
        compare(index.rows[0].label, "Manual");
        index.update("home", "same", source, null);
        index.clear();
        tryCompare(index, "busy", false, 5000);
        compare(index.total, 0);
    }

    function test_link_scan_keeps_issue_keys_and_urls_in_the_same_revision() {
        const index = createTemporaryQmlObject("import TodoCpp; NoteWebLinks {}", host);
        const body = "APP-1 then [[APP-2|retry]] and #APP-1 `APP-3` [Docs](https://corp.example/guide)";
        index.update("work", "same", body, null);
        tryCompare(index, "busy", false);
        compare(index.taskKeys.join(","), "APP-1,APP-2");
        compare(index.total, 1);
        index.update("work", "same", "Deploying...\n".repeat(1600) + "\n#OLD-4 " + body, null);
        index.update("home", "same", "[[HOME-5]]", null);
        compare(index.taskKeys.length, 0);
        compare(index.total, 0);
        tryCompare(index, "busy", false);
        compare(index.taskKeys.join(","), "HOME-5");
        compare(index.total, 0);
        index.update("home", "same", "nothing linked", null);
        compare(index.taskKeys.length, 0);
        verify(!index.busy);
        index.update("home", "same", body, null);
        index.clear();
        tryCompare(index, "busy", false);
        compare(index.taskKeys.length, 0);
        compare(index.total, 0);
    }

    function test_doc_page_editor_has_the_markdown_keyboard() {
        const id = AppController.newDocPage("Keys probe");
        tc.pages.push(id);
        AppController.setDocPageBody(id, "- first");
        const pane = createTemporaryQmlObject('import TodoCpp; MdEditorPane { width: 800; height: 400 }', host);
        pane.pageId = id;
        const area = findChild(pane, "docpage-text");
        area.forceActiveFocus();
        area.cursorPosition = area.length;
        keyClick(Qt.Key_Return);
        compare(area.text, "- first\n- ");
        area.text = "bold me";
        area.select(0, 4);
        keyClick(Qt.Key_B, Qt.ControlModifier);
        compare(area.text, "**bold** me");
    }

    // Ctrl+Shift+Z within the debounce: the page's last keystrokes go into it
    // before the redo deletes it again, so the next undo brings them back.
    function test_undo_flushes_the_doc_page_editor() {
        const id = AppController.newDocPage("Flush probe");
        tc.pages.push(id);
        const pane = createTemporaryQmlObject('import TodoCpp; MdEditorPane { width: 800; height: 400 }', host);
        pane.pageId = id;
        AppController.deleteDocPage(id);
        AppController.undo();
        compare(AppController.docPageBody(id), "# Flush probe\n\n");
        const area = findChild(pane, "docpage-text");
        area.forceActiveFocus();
        area.cursorPosition = area.length;
        keyClick(Qt.Key_Z);
        verify(pane._dirty, "the keystroke is still only in the editor");
        AppController.redo();
        wait(400);
        AppController.undo();
        compare(AppController.docPageBody(id), "# Flush probe\n\nz");
    }

    function test_doc_page_head_follows_a_rename() {
        const id = AppController.newDocPage("Before probe");
        tc.pages.push(id);
        const pane = createTemporaryQmlObject('import TodoCpp; MdEditorPane { width: 800; height: 400 }', host);
        pane.pageId = id;
        const head = findChild(pane, "docpage-title");
        compare(head.text, "Before probe");
        AppController.renameDocPage(id, "After probe");
        compare(head.text, "After probe");
    }

    // ── 0.8.4 idiot test + functional audit (Knowledge) ──
    function typeStr(t) {
        for (let i = 0; i < t.length; i++) {
            if (t[i] === " ") keyClick(Qt.Key_Space);
            else keyClick(t[i]);
        }
    }
    function liveNotes(id, w) {
        AppController.activeNoteId = id;
        const nv = makeNotes(w || 900);
        nv.viewMode = "live";
        return nv;
    }
    function focusedField() {
        const w = tc.Window.window;
        const f = w ? w.activeFocusItem : null;
        return f && f.objectName === "md-block-field" ? f : null;
    }

    // IDIOT-KNOW-1: words typed in a page block reach the page when another
    // page opens within the 400 ms the block waits.
    function test_page_text_survives_a_quick_switch() {
        const p1 = AppController.newDocPage("Quick one"); tc.pages.push(p1);
        const p2 = AppController.newDocPage("Quick two"); tc.pages.push(p2);
        const nv = makeNotes(1200);
        nv.openPage(p1);
        const live = findChild(findChild(nv, "knowledge-page"), "docpage-live");
        live.editLine(0, false);
        typeStr(" FAST");
        nv.openPage(p2);
        verify(AppController.docPageBody(p1).indexOf("Quick one FAST") >= 0, AppController.docPageBody(p1));
        // A profile switch announces itself the same way.
        live.editLine(0, false);
        typeStr(" PROF");
        AppController.aboutToChangeActiveNote();
        verify(AppController.docPageBody(p2).indexOf("Quick two PROF") >= 0, AppController.docPageBody(p2));
    }

    // IDIOT-KNOW-2: the keyboard goes with the page; nothing typed reaches the
    // hidden note.
    function test_typing_after_opening_a_page_goes_to_the_page() {
        const n = note("Ghost probe", "# Ghost probe\n\n");
        const p = AppController.newDocPage("Ghost page"); tc.pages.push(p);
        const nv = liveNotes(n, 1200);
        nv.openPage(p);
        tryVerify(function () { return focusedField() !== null; });
        typeStr("x");
        nv._flushPending();
        compare(AppController.noteBody(n), "# Ghost probe\n\n");
        verify(AppController.docPageBody(p).indexOf("x") >= 0, AppController.docPageBody(p));
        // Return routed to the view opens the page, not the hidden note.
        keyClick(Qt.Key_Escape);
        nv.openCursor();
        tryVerify(function () { return focusedField() !== null; });
        compare(findChild(nv, "notes-live").editing, false);
    }

    // IDIOT-KNOW-4: no notes keys behind a panel; F2 on a page renames the page.
    function test_notes_keys_stand_down_and_f2_renames_the_page() {
        const n = note("Keys probe", "# Keys probe\n\n");
        const p = AppController.newDocPage("Keys page"); tc.pages.push(p);
        const nv = liveNotes(n, 1200);
        nv.keysLive = false;
        keyClick(Qt.Key_F2);
        compare(findChild(nv, "note-rename"), null, "F2 behind a panel");
        nv.keysLive = true;
        nv.openPage(p);
        keyClick(Qt.Key_F2);
        const pr = findChild(nv, "knowledge-page-rename");
        tryVerify(function () { return pr.opened; });
        compare(findChild(nv, "note-rename"), null);
        pr.close();
    }

    // A4-4: arriving puts the keyboard on the drawn note (the keymap's
    // chords are keys there); IDIOT-KNOW-6: a letter typed on it lands in
    // the text, at the end, not in the title.
    function test_take_focus_and_typing_land_in_the_note() {
        const n = note("Caret probe", "# Caret probe\n\nfirst para");
        const nv = liveNotes(n);
        nv.takeFocus();
        verify(focusedField() === null, "no block opened on arrival");
        verify(findChild(nv, "notes-live").documentFocused, "the drawn note holds the keyboard");
        typeStr("Z");
        verify(focusedField() !== null);
        nv._flushPending();
        compare(AppController.noteBody(n), "# Caret probe\n\nfirst paraZ");
    }

    // Dogfood 2026-10-20 (was IDIOT-KNOW-9 / PERSONA-20): a new note opens
    // empty with the caret in it, and its first line names it; "/" there is
    // the insert menu, and Esc takes the "/" back (IDIOT-KNOW-16).
    function test_new_note_opens_empty_and_its_first_line_names_it() {
        const nv = liveNotes(note("Before new", "# Before new\n\n"));
        nv.newNoteAndEdit();
        const id = AppController.activeNoteId;
        tc.seeded.push(id);
        tryVerify(function () { return focusedField() !== null; });
        compare(AppController.noteBody(id), "");
        typeStr("Standup");
        nv._flushPending();
        compare(AppController.noteBody(id), "Standup");
        tryCompare(nv, "_activeTitle", "Standup");
        // The next new note is empty again, the caret in it.
        nv.newNoteAndEdit();
        tc.seeded.push(AppController.activeNoteId);
        verify(AppController.activeNoteId !== id);
        compare(AppController.notesState, "");
        tryVerify(function () { return focusedField() !== null; });
    }

    // IDIOT-KNOW-10: Ctrl+Z in a block past its own history is the app's: a
    // deleted note comes back.
    function test_ctrl_z_in_a_block_restores_a_deleted_note() {
        const keep = note("Keeper", "# Keeper\n\nbody");
        const gone = note("Goner", "# Goner\n\n");
        const nv = liveNotes(gone);
        AppController.deleteNote(gone);
        // In a block: arriving lands on the drawn note now (A4-4).
        findChild(nv, "notes-live").focusEnd();
        verify(focusedField() !== null);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        verify(AppController.notes.indexOfId(gone) >= 0, "the note is back");
        verify(keep.length > 0);
    }

    // KNOW-1: Ctrl+Z past the block never saves it blank.
    function test_undo_never_blanks_the_block() {
        const n = note("Undo probe", "# Undo probe\n\npara");
        const nv = liveNotes(n);
        const live = findChild(nv, "notes-live");
        live.editLine(2, false);
        typeStr(" abc");
        wait(600);
        keyClick(Qt.Key_Escape);
        live.editLine(2, false);
        for (let i = 0; i < 4; i++) keyClick(Qt.Key_Z, Qt.ControlModifier);
        nv._flushPending();
        compare(AppController.noteBody(n), "# Undo probe\n\npara");
    }

    // KNOW-2: Ctrl+Z after a tick undoes the tick, not something unseen.
    function test_ctrl_z_on_the_drawn_note_undoes_a_tick() {
        const n = note("Tick probe", "- [ ] alpha");
        const nv = liveNotes(n);
        const live = findChild(nv, "notes-live");
        verify(live.document.toggleTask(live.source.textDocument, 0));
        live.forceActiveFocus();
        nv._flushPending();
        compare(AppController.noteBody(n), "- [x] alpha");
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        nv._flushPending();
        compare(AppController.noteBody(n), "- [ ] alpha");
    }

    // KNOW-3: a heading link opens that block; nothing goes to the hidden
    // source field.
    function test_heading_jump_opens_the_block() {
        const n = note("Jump probe", "# Jump probe\n\nsee\n\n## Bottom\n\nend");
        const nv = liveNotes(n);
        nv._followLink("note", "Jump probe#Bottom");
        const f = focusedField();
        verify(f !== null, "the block of the heading is open");
        compare(f.text, "## Bottom");
        verify(!findChild(nv, "notesEditor").activeFocus);
    }

    function test_live_memory_jump_preserves_the_utf16_column_through_crlf() {
        const prefix = "⚙ worker ".repeat(120);
        const id = note("Position probe", "# Header\r\n\r\n" + prefix + "stagingProxy refused");
        const nv = liveNotes(id);
        nv.requestedHit = { profileId: AppController.activeProfileId, kind: "note", id,
                            line: 2, column: prefix.length, anchor: "stagingProxy" };
        tryVerify(() => focusedField() && focusedField().text.includes("stagingProxy"));
        compare(focusedField().cursorPosition, focusedField().text.indexOf("stagingProxy"));
    }

    function test_page_jump_relocates_a_unique_fragment_if_the_line_moved() {
        const id = AppController.newDocPage("Shifted position");
        tc.pages.push(id);
        const body = "first\ninserted\n" + "wrapped ".repeat(95) + "rareFailureSignal";
        AppController.setDocPageBody(id, body);
        const pane = createTemporaryQmlObject('import TodoCpp; MdEditorPane { width: 800; height: 400 }', host);
        pane.pageId = id;
        const area = findChild(pane, "docpage-text");
        tryCompare(area, "text", body);
        pane.revealLine(1, { column: 760, anchor: "rareFailureSignal" });
        compare(area.cursorPosition, body.indexOf("rareFailureSignal"));
    }

    // KNOW-5: a one-letter edit keeps CRLF and no-break spaces elsewhere.
    function test_a_page_edit_keeps_line_endings() {
        const p = AppController.newDocPage("Raw page"); tc.pages.push(p);
        const raw = "# Raw page\r\n\r\nkeep this\r\n\r\nline two";
        AppController.setDocPageBody(p, raw);
        const nv = makeNotes(1200);
        nv.openPage(p);
        const live = findChild(findChild(nv, "knowledge-page"), "docpage-live");
        compare(live.rawText, raw);
        live.editLine(4, false);
        typeStr("Q");
        nv._flushPending();
        compare(AppController.docPageBody(p), "# Raw page\r\n\r\nkeep this\r\n\r\nline twoQ");
    }

    // KNOW-6: the table is a block of its own, the caret in its first cell.
    function test_slash_table_is_its_own_block() {
        const n = note("Table probe", "# Table probe\n\npara");
        const nv = liveNotes(n);
        const live = findChild(nv, "notes-live");
        live.editLine(2, false);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Slash);
        const menu = findChild(live, "md-slash-menu");
        tryVerify(function () { return menu.opened; });
        findChild(live, "md-slash-table").triggered();
        typeStr("cell");
        nv._flushPending();
        compare(AppController.noteBody(n), "# Table probe\n\npara\n\n| cell |  |\n|---|---|\n|  |  |");
    }

    // KNOW-8 / PERSONA-21: [[ in a block offers notes; Enter takes the hit.
    // Enter on a typed task title links the task's id.
    function test_wiki_autocomplete_in_a_block() {
        note("Autocomplete target", "# Autocomplete target\n\n");
        const n = note("Autocomplete probe", "# Autocomplete probe\n\npara");
        const nv = liveNotes(n);
        findChild(nv, "notes-live").editLine(2, false);
        typeStr(" [[Autocomplete ta");
        tryVerify(function () { return nv.acMatches.length > 0; });
        keyClick(Qt.Key_Return);
        nv._flushPending();
        compare(AppController.noteBody(n), "# Autocomplete probe\n\npara [[Autocomplete target]] ");
    }

    function test_wiki_completion_fits_a_short_editor_and_leaves_existing_links_alone() {
        for (let i = 0; i < 9; i++) note("ProbeFolder " + i);
        const n = note("Link entry", "# Link entry\n\nSee [[ProbeFolder 2]]");
        const nv = makeNotes(670);
        nv.height = 274;
        nv._switchNoteMode("edit");
        try {
            const ed = findChild(nv, "notesEditor");
            tryCompare(ed, "activeFocus", true);
            ed.cursorPosition = ed.text.indexOf("ProbeFolder") + 5;
            compare(nv.acMatches.length, 0);
            ed.cursorPosition = ed.length;
            typeStr(" [[ProbeFolder");
            const popup = findChild(nv, "note-completions");
            const list = findChild(popup, "note-completions-list");
            tryCompare(popup, "opened", true);
            tryCompare(list, "count", 8);
            const rect = ed.cursorRectangle;
            const y = ed.mapToItem(nv, rect.x, rect.y).y;
            verify(popup.y + popup.height <= y + 1 || popup.y >= y + rect.height - 1);
            for (let i = 0; i < 7; i++) keyClick(Qt.Key_Down);
            tryCompare(list, "currentIndex", 7);
            tryVerify(() => list.currentItem && list.currentItem.y + list.currentItem.height <= list.contentY + list.height + 1);
            const picked = nv.acMatches[7].label;
            keyClick(Qt.Key_Return);
            tryCompare(popup, "visible", false);
            verify(ed.text.endsWith("[[" + picked + "]] "));
            typeStr("[[Probe");
            tryCompare(popup, "opened", true);
            verify(nv.handleBack());
            tryCompare(popup, "visible", false);
            nv._flushPending();
            verify(AppController.noteBody(n).endsWith("[[Probe"));
        } finally {
            nv._switchNoteMode("live");
        }
    }

    function test_wiki_completion_does_not_offer_the_previous_runbook_in_a_large_log() {
        const n = note("Background runbook", "# Internal escalation path\n\nOwner");
        const nv = makeNotes();
        try {
            nv._switchNoteMode("split");
            tryVerify(() => nv._headingEntries().some(x => x.kind === "heading" && x.label === "Internal escalation path"));
            nv._switchNoteMode("edit");
            const log = "2026-03-19T13:42:00.394Z INFO status=200 elapsed=248ms\n".repeat(3700);
            const active = note("Import log", log);
            tryCompare(nv, "_loadedNoteId", active);
            const choices = nv._headingEntries();
            verify(!choices.some(x => x.kind === "heading" && x.label === "Internal escalation path"));
            verify(choices.some(x => x.kind === "note" && x.id === n));
            const ed = findChild(nv, "notesEditor");
            ed.forceActiveFocus();
            ed.cursorPosition = ed.length;
            ed.insert(ed.length, "[[Background run");
            ed.cursorPosition = ed.length;
            tryVerify(() => nv.acMatches.some(x => x.id === n));
            nv.acSelected = nv.acMatches.findIndex(x => x.id === n);
            AppController.deleteNote(n);
            tc.seeded.splice(tc.seeded.indexOf(n), 1);
            nv._commitAutocomplete();
            compare(ed.text, log + "[[Background run");
        } finally {
            nv._switchNoteMode("live");
        }
    }

    // IDIOT-KNOW-3/13: the rename dialog says why and stays open.
    function test_rename_dialog_refuses_taken_and_empty_names() {
        note("Taken name", "# Taken name\n\n");
        const n = note("Renamed one", "# Renamed one\n\n");
        const nv = liveNotes(n);
        findChild(nv, "notes-list-pane").renameActive();
        const dlg = findChild(nv, "note-rename");
        tryVerify(function () { return dlg.opened; });
        const field = findChild(nv, "note-rename-title");
        field.text = "taken NAME";
        dlg.commit();
        verify(dlg.opened, "a taken name keeps the dialog open");
        verify(findChild(nv, "note-rename-error").visible);
        field.text = "  ";
        dlg.commit();
        verify(dlg.opened, "an empty name keeps it open");
        field.text = "Fresh name";
        dlg.commit();
        verify(!dlg.opened);
    }

    // IDIOT-KNOW-7/8: Esc clears the filter then leaves it; Return opens the
    // first hit; Return on the list opens the note to write in.
    function test_filter_and_list_keys() {
        const a = note("Filter alpha", "# Filter alpha\n\n");
        note("Filter beta", "# Filter beta\n\n");
        const nv = liveNotes(a);
        nv.focusSearch();
        typeStr("Filter beta");
        keyClick(Qt.Key_Return);
        tryVerify(function () { return focusedField() !== null; });
        compare(nv._activeTitle, "Filter beta");
        nv.focusSearch();
        keyClick(Qt.Key_Escape);
        compare(findChild(nv, "note-filter").text, "");
        keyClick(Qt.Key_Escape);
        // Back to the note, drawn: Esc never puts the caret in the text (A4-6).
        tryVerify(function () { return findChild(nv, "notes-live").documentFocused; });
        verify(focusedField() === null);
        findChild(nv, "notes-list-pane").focusList();
        keyClick(Qt.Key_Return);
        tryVerify(function () { return focusedField() !== null; });
    }

    function test_filter_return_opens_body_match_even_when_a_draft_is_active() {
        const body = "# Runbook ETA\n\n" + "prefix\n".repeat(900) + "falconLine\n\ntrailer";
        const n = note("Runbook ETA", body);
        const draft = note("");
        const nv = makeNotes();
        nv.viewMode = "edit";
        const pane = findChild(nv, "notes-list-pane");
        pane.focusFilter();
        pane.setFilter("runbook falconLine");
        keyClick(Qt.Key_Return);
        tryCompare(AppController, "activeNoteId", n);
        const ed = findChild(nv, "notesEditor");
        tryVerify(function () { return ed.activeFocus; });
        compare(ed.cursorPosition, body.indexOf("falconLine"));
        compare(AppController.notes.indexOfId(draft), -1);
    }

    function test_page_link_asks_for_folder_and_keeps_heading_on_enter() {
        const a = note("Ops wiki probe", "# First\n## End");
        AppController.moveNoteToFolder(a, "Billing");
        const b = note("Ops wiki probe", "# Second\n\n## End");
        AppController.moveNoteToFolder(b, "Auth");
        const from = note("Unrelated background note");
        AppController.moveNoteToFolder(from, "Billing");
        const router = createTemporaryQmlObject('import TodoCpp; KnowledgeLinks { fromNote: false }', host);
        const hits = [];
        router.noteFound.connect(hit => hits.push(hit));
        router.follow("Ops wiki probe#End");
        const picker = findChild(router, "note-target-picker");
        tryVerify(() => picker.opened);
        try {
            const choices = findChild(picker, "note-target-choices");
            tryVerify(() => choices && choices.currentItem && choices.activeFocus);
            compare(findChild(choices.currentItem, "note-target-title-0").text, "Ops wiki probe");
            const first = findChild(choices.currentItem, "note-target-location-0").text;
            keyClick(Qt.Key_End);
            compare(choices.currentIndex, 1);
            // ListView may not instantiate the next delegate until it is in view.
            tryVerify(() => choices.currentItem && !!findChild(choices.currentItem, "note-target-location-1"));
            const last = findChild(choices.currentItem, "note-target-location-1").text;
            verify([first, last].includes("Billing") && [first, last].includes("Auth"));
            keyClick(Qt.Key_Home);
            compare(choices.currentIndex, 0);
            compare(hits.length, 0);
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Return);
            tryCompare(hits, "length", 1);
        } finally {
            if (picker.visible) picker.close();
        }
        verify(hits[0].noteId === a || hits[0].noteId === b);
        compare(hits[0].sourceLine, hits[0].noteId === a ? 1 : 2);
        compare(AppController.activeNoteId, from);
    }

    function test_page_ctrl_click_and_keyboard_follow_the_same_link() {
        const p = AppController.newDocPage("Runbook"); tc.pages.push(p);
        AppController.setDocPageBody(p, "# Runbook\n\nSee [[Glossary]]");
        const nv = makeNotes();
        nv.mode = "docs";
        nv.openPage(p);
        const live = findChild(nv, "docpage-live");
        let hits = [];
        live.internalLinkActivated.connect((kind, target) => hits.push(target));
        tryVerify(function () { return !!findChild(live, "mdLinkStop"); });
        const stop = findChild(live, "mdLinkStop");
        mouseClick(stop, stop.width / 2, stop.height / 2, Qt.LeftButton, Qt.ControlModifier);
        tryCompare(hits, "length", 1);
        compare(hits[0], "Glossary");
        const missing = findChild(nv, "missing-link");
        if (missing.visible) {
            missing.close();
            tryVerify(function () { return !missing.visible; });
        }
        stop.forceActiveFocus();
        keyClick(Qt.Key_Return);
        tryCompare(hits, "length", 2);
        compare(hits[1], hits[0]);
    }

    function test_editor_link_actions_use_the_current_document_in_every_source_mode() {
        const file = "0123456789abcdef0123456789abcdef.log";
        const n = note("Link source", "# Link source\n\n[Gateway](https://docs.example.invalid/payments)\n\n[[Destination]]"
            + "\n\n[Trace](attachments/" + file + "#L5C4)");
        const target = note("Destination", "# Destination\n\nBody");
        AppController.activeNoteId = n;
        const nv = makeNotes();
        const ed = findChild(nv, "notesEditor");
        let menu;
        function openOn(word) {
            tryCompare(ed, "visible", true);
            ed.forceActiveFocus();
            const pos = ed.text.indexOf(word) + 2;
            verify(pos >= 2, word);
            ed.cursorPosition = pos;
            waitForRendering(ed);
            const r = ed.positionToRectangle(pos);
            mouseClick(ed, r.x + 1, r.y + r.height / 2, Qt.RightButton);
            menu = ed.ContextMenu.menu;
            tryVerify(() => menu.opened, 1500, nv.viewMode + " right click on " + word);
        }
        function row(name) {
            for (let i = 0; i < menu.count; ++i) if (menu.itemAt(i).objectName === name) return menu.itemAt(i);
            return null;
        }
        for (const mode of ["rich", "edit", "split"]) {
            nv._switchNoteMode(mode);
            openOn("Gateway");
            verify(row("text-edit-open-link").visible);
            verify(row("text-edit-copy-link").visible);
            compare(menu._address, "https://docs.example.invalid/payments");
            keyClick(Qt.Key_Escape);
            tryCompare(menu, "visible", false);
        }
        openOn("Trace");
        compare(menu._target, "attachments/" + file + "#L5C4");
        compare(menu._attachment, file);
        verify(row("text-edit-open-link").visible);
        verify(row("text-edit-reveal").visible);
        verify(row("text-edit-copy-path").visible);
        verify(!row("text-edit-copy-link").visible);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        openOn("Destination");
        compare(menu._address, AppController.noteDeepLink(target));
        const open = row("text-edit-open-link");
        const insert = row("text-edit-task-link");
        const other = note("Replacement", "# Replacement");
        tryCompare(menu, "visible", false);
        open.triggered();
        insert.triggered();
        compare(AppController.activeNoteId, other);
        compare(ed.text, "# Replacement");
        compare(AppController.noteBody(other), "# Replacement");
        nv._switchNoteMode("live");
    }

    function test_doc_link_names_the_profile_even_with_the_same_page_id_elsewhere() {
        const page = AppController.newDocPage("Reference line");
        tc.pages.push(page);
        AppController.setDocPageBody(page, "Original\nSecond line");
        const home = AppController.activeProfileId;
        const link = AppController.docPageDeepLink(page, 1);
        AppController.importProfileFromJson(JSON.stringify({profile:{
            id:"docs-owner-" + Date.now(), name:"Other team",
            statuses:[{id:"todo",name:"To do",color:"#666666"}],
            docPages:[{id:page, title:"Same page id", body:"Another profile"}]}}), true);
        const other = AppController.activeProfileId;
        verify(other !== home);
        try {
            compare(AppController.docPageBody(page), "Another profile");
            knowledgeMatch.clear();
            verify(AppController.handleDeepLink(link));
            compare(knowledgeMatch.count, 1);
            const hit = knowledgeMatch.signalArguments[0][0];
            compare(hit.id, page);
            compare(hit.kind, "docPage");
            compare(hit.line, 1);
            compare(hit.profileId, home);
            compare(AppController.activeProfileId, other);
            verify(AppController.handleDeepLink(link.split("?")[0]));
            compare(knowledgeMatch.count, 1, "an ambiguous address never chooses the first page");
            verify(AppController.handleDeepLink(AppController.docPageDeepLink(page)));
            compare(knowledgeMatch.count, 2);
            compare(knowledgeMatch.signalArguments[1][0].profileId, other);
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_rendered_anchor_uses_actual_characters_and_allows_the_last_link() {
        const page = AppController.newDocPage("References");
        tc.pages.push(page);
        const many = [];
        for (let i = 0; i < 61; ++i) many.push("[Guide](https://references.example.invalid/" + i + ")");
        AppController.setDocPageBody(page, "Guide and " + many.join(" "));
        const nv = makeNotes();
        nv.mode = "docs";
        nv.openPage(page);
        const live = findChild(nv, "docpage-live");
        function links(node, out) {
            if (node.objectName === "mdLinkStop") out.push(node);
            for (const child of node.children || []) links(child, out);
            return out;
        }
        tryVerify(() => links(live, []).length >= many.length);
        const stops = links(live, []);
        const last = stops.find(stop => stop.parent.mdHref.endsWith("/60"));
        const first = stops.find(stop => stop.parent.mdHref.endsWith("/0"));
        const paragraph = findChild(live, "mdParagraph");
        verify(first && last && paragraph);
        verify(first.parent.x >= paragraph.positionToRectangle(9).x, "ordinary text with the same label is not a link");
        last.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        const menu = findChild(live, "md-link-menu");
        verify(!!menu);
        tryCompare(menu, "opened", true);
        compare(menu._address, "https://references.example.invalid/60");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        compare(AppController.docPageBody(page), "Guide and " + many.join(" "));
    }

    function test_page_menu_does_not_close_the_block_under_the_caret() {
        const page = AppController.newDocPage("Reference line");
        tc.pages.push(page);
        const body = "# Header\n\nGo to [Gateway](https://docs.example.invalid/guide)";
        AppController.setDocPageBody(page, body);
        const nv = makeNotes();
        nv.mode = "docs";
        nv.openPage(page);
        const block = findChild(nv, "docpage-live");
        block.editLine(2, false);
        const ed = block.editor;
        tryCompare(ed, "activeFocus", true);
        ed.cursorPosition = ed.text.indexOf("Gateway") + 2;
        const menu = ed.ContextMenu.menu;
        menu.open();
        tryCompare(menu, "opened", true);
        verify(block.editing);
        compare(menu._address, "https://docs.example.invalid/guide");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        tryCompare(ed, "activeFocus", true);
        compare(block.sourceLine(), 2);
        verify(AppController.docPageDeepLink(page, block.sourceLine()).includes("line=3"));
        compare(AppController.docPageBody(page), body);
    }

    // PERSONA-25: the "+" names its key in the tooltip.
    function test_plus_tooltip_names_ctrl_alt_n() {
        const nv = makeNotes();
        const plus = findChild(nv, "notes-new");
        verify(plus._tipText.indexOf(AppController.shortcutText("notes.new")) > 0, plus._tipText);
    }
}
