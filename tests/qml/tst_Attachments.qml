// File attachments in the UI: the task editor's chips (mouse and keyboard),
// a new task's draft list, a drop on a card, the notes editor's links and
// chips, the renderer finding a stored image, and the Settings cleanup that
// asks before it deletes.
//
// The files attached are ones the repository already has (this test itself,
// a packaging script), so nothing has to be written from QML. Nothing here
// opens a file in another program: the one open that is driven is a script,
// which stops at the confirmation.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "Attachments"
    when: windowShown
    visible: true
    width: 900
    height: 700

    Item { id: host; anchors.fill: parent }

    readonly property url plainFile: Qt.resolvedUrl("tst_Attachments.qml")
    readonly property url scriptFile: Qt.resolvedUrl("../../packaging/windows/copy-deps.sh")
    readonly property url hashFile: Qt.resolvedUrl("tst_NotesView.qml")

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    function newTask(title) {
        const d = AppController.newTaskDraft("todo");
        d.title = title;
        verify(AppController.saveTask(d));
        return d.id;
    }

    function chipsIn(item) {
        const out = [];
        function walk(it) {
            if (!it) return;
            if (String(it.objectName).indexOf("att-chip-") === 0 && it.visible) out.push(it);
            const kids = it.children || [];
            for (let i = 0; i < kids.length; ++i) walk(kids[i]);
        }
        walk(item);
        return out;
    }

    function cleanup() {
        AppController.clearPendingUndo();
    }

    // ── Task editor ──────────────────────────────────────────────────

    function test_editor_attach_shows_a_chip_and_delete_key_detaches() {
        const id = newTask("att editor probe");
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.taskById(id));
        compare(te._attachments.length, 0);

        // The drop handler and the file dialog both end here.
        compare(te.attachUrls([tc.plainFile]), 1);
        compare(AppController.taskAttachments(id).length, 1, "attached to the stored task at once");
        const chips = findChild(te, "te-attachment-chips");
        verify(chips !== null);
        tryVerify(function () { return chipsIn(chips).length === 1; }, 2000);
        const chip = chipsIn(chips)[0];
        compare(findChild(chip, "att-name").text, "tst_Attachments.qml");
        verify(chip.activeFocusOnTab, "a chip is a Tab stop");
        verify(!te.isDirty(), "attaching to an existing task is saved, not a pending edit");

        tryVerify(() => chip.visible && chip.width > 0);
        waitForRendering(chip);
        mouseClick(chip, chip.width / 2, chip.height / 2, Qt.RightButton);
        const menu = chip.ContextMenu.menu;
        tryCompare(menu, "opened", true);
        verify(findChild(menu, "attachment-menu-reveal").enabled);
        verify(findChild(menu, "attachment-menu-path").enabled);
        compare(menu.localPath, AppController.attachmentPath(chip.attId));
        compare(AppController.attachmentPath("../missing"), "");
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);
        verify(te.visible);
        chip.forceActiveFocus();
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "visible", false);

        chip.forceActiveFocus();
        keyClick(Qt.Key_Delete);
        tryVerify(function () { return AppController.taskAttachments(id).length === 0; }, 2000);
        tryVerify(function () { return chipsIn(chips).length === 0; }, 2000);

        // Undo from the toast puts it back, and the editor follows.
        AppController.undo();
        tryVerify(function () { return te._attachments.length === 1; }, 2000);
        te.close();
        AppController.deleteTask(id);
    }

    function test_find_reaches_the_last_result_beyond_five_thousand_and_wraps() {
        const viewer = make('import TodoCpp; FileViewerDialog {}');
        viewer.preview = { kind: "text", text: "İ → " + "go ".repeat(5120) + "GO", language: "" };
        viewer.open();
        tryCompare(viewer, "opened", true);
        const area = findChild(viewer.contentItem, "file-viewer-text");
        const bar = findChild(viewer.contentItem, "file-find-bar");
        area.cursorPosition = 0;
        area.forceActiveFocus();
        keyClick(Qt.Key_F, Qt.ControlModifier);
        const field = findChild(bar, "note-find-field");
        tryCompare(field, "activeFocus", true);
        field.text = "go";
        tryCompare(bar, "totalMatches", 5121);
        compare(bar.ordinal, 0);
        keyClick(Qt.Key_Return, Qt.ShiftModifier);
        compare(bar.ordinal, 5120);
        keyClick(Qt.Key_Escape);
        tryCompare(area, "selectedText", "GO");
        viewer.close();
    }

    function test_file_target_includes_icon_and_padding_and_stays_with_its_profile() {
        const file = AppController.importAttachments([Qt.resolvedUrl("data/run.log")], false)[0];
        const chips = make('import TodoCpp; AttachmentChips { width: 400 }');
        chips.model = AppController.markdownAttachments("[run.log](attachments/" + file.id + ")");
        const chip = chips.chipFor(file.id);
        tryVerify(() => chip && chip.visible && chip.width > 0);
        waitForRendering(chip);
        const menu = chip.ContextMenu.menu;
        const y = Math.round(chip.height / 2);
        for (const x of [1, Theme.spMd + 6, Math.floor(chip.width / 2)]) {
            mouseClick(chip, x, y, Qt.RightButton);
            tryCompare(menu, "opened", true);
            compare(menu.attachmentId, file.id);
            verify(findChild(menu, "attachment-menu-reveal").enabled);
            keyClick(Qt.Key_Escape);
            tryCompare(menu, "visible", false);
            mouseClick(chip, x, y);
            tryVerify(() => !!chips._viewer && chips._viewer.opened);
            tryCompare(chips._viewer, "reading", false);
            compare(chips._viewer.displayName, "run.log");
            keyClick(Qt.Key_Escape);
            tryCompare(chips._viewer, "visible", false);
        }
        let removed = "";
        chips.removeRequested.connect(id => { removed = id; });
        mouseClick(findChild(chip, "att-remove"));
        compare(removed, file.id);
        verify(!chips._viewer.visible);

        const home = AppController.activeProfileId;
        const other = AppController.createProfile("Attachment switch", "");
        verify(!!other);
        try {
            AppController.activeProfileId = home;
            mousePress(chip, 2, y);
            AppController.activeProfileId = other;
            mouseRelease(chip, 2, y);
            verify(!chips._viewer.visible);
            AppController.activeProfileId = home;
            mouseClick(chip, 2, y, Qt.RightButton);
            tryCompare(menu, "opened", true);
            AppController.activeProfileId = other;
            tryCompare(menu, "visible", false);
            AppController.activeProfileId = home;
            mouseClick(chip, 2, y);
            tryCompare(chips._viewer, "opened", true);
            AppController.activeProfileId = other;
            tryCompare(chips._viewer, "visible", false);
            compare(chips._viewer.session, "");
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_log_palette_change_keeps_the_caret_and_current_find_result() {
        const viewer = make('import TodoCpp; FileViewerDialog {}');
        const old = AppController.theme;
        const marker = "PaymentTrace";
        const log = "2026-01-03T11:40:00Z INFO response=200 elapsed=84ms\n".repeat(500) + "ERROR " + marker;
        try {
            viewer.preview = { kind: "text", text: log, language: "log" };
            viewer.open();
            tryCompare(viewer, "opened", true);
            const area = findChild(viewer.contentItem, "file-viewer-text");
            const bar = findChild(viewer.contentItem, "file-find-bar");
            const query = findChild(bar, "note-find-field");
            area.forceActiveFocus();
            keySequence(StandardKey.MoveToStartOfDocument);
            keyClick(Qt.Key_PageDown);
            tryVerify(() => area.cursorPosition > 0 && area.cursorPosition < area.length);
            const start = area.cursorPosition;
            keyClick(Qt.Key_PageDown, Qt.ShiftModifier);
            compare(area.selectionStart, start);
            verify(area.selectionEnd > start);
            keySequence(StandardKey.MoveToStartOfDocument);
            keyClick(Qt.Key_F, Qt.ControlModifier);
            tryCompare(query, "activeFocus", true);
            query.text = marker;
            tryCompare(bar, "totalMatches", 1);
            const at = log.indexOf(marker);
            compare(bar.matches[bar.current], at);
            area.select(at, at + marker.length);
            const pos = area.cursorPosition;
            AppController.theme = old === "dark" ? "light" : "dark";
            wait(0);
            compare(query.activeFocus, true);
            compare(query.text, marker);
            compare(bar.matches[bar.current], at);
            compare(area.cursorPosition, pos);
            compare(area.selectedText, marker);
            keyClick(Qt.Key_Escape);
            tryCompare(area, "activeFocus", true);
            compare(area.selectedText, marker);
            viewer.preview = { kind: "text", text: "const x = 1;", language: "js" };
            compare(area.text, "const x = 1;");
        } finally {
            viewer.close();
            AppController.theme = old;
        }
    }

    function test_log_find_and_visual_caret_boundaries() {
        const viewer = make('import TodoCpp; FileViewerDialog {}');
        viewer.preview = { kind: "text", text: "first line\nsecond line\nlast line", language: "log" };
        viewer.open();
        tryCompare(viewer, "opened", true);
        const area = findChild(viewer.contentItem, "file-viewer-text");
        area.forceActiveFocus();
        area.cursorPosition = area.length - 4;
        keyClick(Qt.Key_Down, Qt.ShiftModifier);
        compare(area.selectedText, "line");
        area.cursorPosition = area.length - 3;
        keyClick(Qt.Key_Down);
        compare(area.cursorPosition, area.length);
        area.cursorPosition = 3;
        keyClick(Qt.Key_Up);
        compare(area.cursorPosition, 0);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        const bar = findChild(viewer.contentItem, "file-find-bar");
        tryCompare(bar, "visible", true);
        const field = findChild(bar, "note-find-field");
        tryCompare(field, "activeFocus", true);
        field.text = "line";
        tryVerify(() => bar.matches.length === 3);
        field.deselect();
        keyClick(Qt.Key_F, Qt.ControlModifier);
        tryCompare(field, "selectedText", "line");
        keyClick(Qt.Key_Escape);
        tryCompare(bar, "visible", false);
        verify(viewer.opened);
        tryCompare(area, "activeFocus", true);
        viewer.close();
    }

    function test_trace_previews_locally_and_escape_cancels_only_the_outside_open() {
        const files = AppController.importAttachments([Qt.resolvedUrl("../fixtures/attachments/build.trace")]);
        compare(files.length, 1);
        const file = files[0];
        compare(AppController.openAttachment(file.id), "view");
        const viewer = make('import TodoCpp; FileViewerDialog {}');
        viewer.show(file.id, file.name, {});
        tryCompare(viewer, "opened", true);
        tryVerify(() => !viewer.reading);
        compare(viewer.preview.language, "log");
        verify(viewer.preview.text.includes("ERROR compiler"));
        const outside = findChild(viewer.header, "file-viewer-outside");
        verify(outside && outside.visible);
        outside.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => viewer._openPrompt && viewer._openPrompt.opened);
        compare(viewer._openPrompt.attId, file.id);
        keyClick(Qt.Key_Escape);
        tryCompare(viewer._openPrompt, "visible", false);
        verify(viewer.opened);
        viewer.openOutside();
        tryCompare(viewer._openPrompt, "opened", true);
        viewer.close();
        tryCompare(viewer._openPrompt, "visible", false);
    }

    function test_editor_script_asks_before_opening() {
        const id = newTask("att script probe");
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.taskById(id));
        compare(te.attachUrls([tc.scriptFile]), 1);
        const chips = findChild(te, "te-attachment-chips");
        tryVerify(function () { return chipsIn(chips).length === 1; }, 2000);
        const chip = chipsIn(chips)[0];
        chip.forceActiveFocus();
        keyClick(Qt.Key_Return);
        const dlg = findChild(chips, "att-open-confirm");
        verify(dlg !== null);
        tryVerify(function () { return dlg.opened; }, 2000, "a script is confirmed first");
        dlg.close();
        te.close();
        AppController.deleteTask(id);
    }

    function test_new_task_keeps_files_in_the_draft_until_create() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.newTaskDraft("todo"));
        verify(te.isNew);
        compare(te.attachUrls([tc.plainFile, tc.plainFile]), 1);
        compare(te._attachments.length, 1, "the same file twice is one attachment");
        verify(te.isDirty(), "a new task's files are part of the unsaved draft");
        // Title, then Create.
        const title = findChild(te, "te-title");
        verify(title !== null);
        title.text = "att draft probe";
        verify(te._commit());
        let savedId = "";
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) {
            if (String(m.data(m.index(i, 0), Qt.UserRole + 2)) === "att draft probe") savedId = String(m.data(m.index(i, 0), Qt.UserRole + 1));
        }
        verify(savedId.length > 0);
        compare(AppController.taskAttachments(savedId).length, 1);
        te.close();
        AppController.deleteTask(savedId);
    }

    // ── Card ─────────────────────────────────────────────────────────

    Component {
        id: cardComp
        TaskCard { width: 360 }
    }

    function test_drop_on_a_card_attaches_and_the_card_counts() {
        const id = newTask("att card probe");
        // Cursored: the count is a detail under the cursor (APP-179).
        const card = cardComp.createObject(host, { cursored: true,
                                                   task: { id: id, title: "att card probe", status: "todo", priority: "P2",
                                                           attachmentCount: 0 } });
        verify(card !== null);
        const chip = findChild(card, "tc-attachments");
        verify(chip !== null);
        verify(!chip.visible);
        compare(card.attachDroppedFiles([tc.plainFile, tc.scriptFile]), 2);
        compare(AppController.taskAttachments(id).length, 2);
        // The model role the board binds (TaskModel::AttachmentCountRole —
        // QML reads roles by their offset from Qt.UserRole, like the views do).
        const m = AppController.tasks;
        let count = -1;
        for (let i = 0; i < m.rowCount(); i++) {
            const idx = m.index(i, 0);
            if (String(m.data(idx, Qt.UserRole + 1)) === id) count = m.data(idx, Qt.UserRole + 38);
        }
        compare(count, 2);
        card.task = { id: id, title: "att card probe", status: "todo", priority: "P2", attachmentCount: count };
        tryVerify(function () { return chip.visible; }, 2000);
        verify(String(chip.text).indexOf("2") >= 0);
        // One drop, one undo step.
        AppController.undo();
        compare(AppController.taskAttachments(id).length, 0);
        card.destroy();
        AppController.deleteTask(id);
    }

    // ── Notes ────────────────────────────────────────────────────────

    function test_docs_drop_never_writes_to_a_hidden_note_or_page() {
        const nv = make('import TodoCpp; NotesView { anchors.fill: parent }');
        nv.mode = "docs";
        const before = AppController.notesState;
        const pages = AppController.docPages.rowCount();
        const drop = findChild(nv, "notes-file-drop");
        for (const kind of ["ref", "contact", "snippet"]) {
            nv.selectDocTab(kind);
            verify(!drop.enabled);
            compare(nv.attachUrls([tc.plainFile]), 0);
        }
        nv.startPage("", false);
        const draft = findChild(nv, "docs-page-content");
        verify(drop.enabled);
        draft.text = "Review\n";
        draft.cursorPosition = draft.length;
        compare(nv.attachUrls([tc.plainFile]), 1);
        tryVerify(() => draft.text.includes("](attachments/"));
        compare(AppController.notesState, before);
        compare(AppController.docPages.rowCount(), pages);
        draft.undo();
        compare(draft.text, "Review\n");
    }

    function test_many_note_files_keep_the_editor_visible_and_reveal_keyboard_focus() {
        const nv = make('import TodoCpp; NotesView { width: 750; height: 478 }');
        tryVerify(() => nv._loadedOnce);
        const area = findChild(nv, "notes-attachments");
        const chips = findChild(nv, "notes-attachment-chips");
        const scroll = findChild(nv, "note-source-scroll");
        const model = Array.from({length: 24}, (_, i) => ({
            id:"file-" + i, name:"test-results-2026-10-" + i + ".log", sizeText:"1 KB", exists:true
        }));
        nv._noteAttachments = model;
        tryVerify(() => area.visible && area.contentHeight > area.height && area.height > 0);
        verify(area.height <= nv.height / 4);
        verify(scroll.height > nv.height / 2);
        const last = chips.chipFor("file-23");
        last.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => area.contentY > 0);
        verify(last.mapToItem(area,0,last.height).y <= area.height + 1);
        const first = chips.chipFor("file-0");
        first.forceActiveFocus(Qt.BacktabFocusReason);
        tryCompare(area,"contentY",0);
    }

    function test_notes_attach_inserts_a_link_and_chip_removes_it() {
        AppController.notesState = "";
        const nv = Qt.createQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host, "tst_Attachments.notes");
        tryVerify(function () { return nv._loadedOnce; });
        const editor = findChild(nv, "notesEditor");
        verify(editor !== null);
        editor.text = "Intro line";
        editor.cursorPosition = editor.text.length;
        compare(nv.attachUrls([tc.plainFile]), 1);
        verify(editor.text.indexOf("](attachments/") > 0, editor.text);
        // Its own paragraph, so an image would render as an image.
        verify(editor.text.indexOf("Intro line\n\n[") === 0 || editor.text.indexOf("Intro line\n\n![") === 0, editor.text);
        compare(nv._noteAttachments.length, 1);
        const strip = findChild(nv, "notes-attachment-chips");
        tryVerify(function () { return chipsIn(strip).length === 1; }, 2000);

        compare(nv.removeAttachmentRefs(nv._noteAttachments[0].id), 1);
        verify(editor.text.indexOf("attachments/") < 0, editor.text);
        compare(nv._noteAttachments.length, 0);
        // The removal was an ordinary edit: the editor's undo brings it back.
        editor.undo();
        verify(editor.text.indexOf("attachments/") > 0, "Ctrl+Z restores the link");
        nv.destroy();
        AppController.notesState = "";
    }

    // 2026-09-30 audit, KNOW-4: a label with escaped brackets (a[1].png) is
    // removed whole, not cut at the "\[" inside it.
    function test_notes_remove_takes_a_bracketed_label_whole() {
        AppController.notesState = "";
        const nv = Qt.createQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host, "tst_Attachments.notesBrackets");
        tryVerify(function () { return nv._loadedOnce; });
        const editor = findChild(nv, "notesEditor");
        const id = "0123456789abcdef0123456789abcdef.png";
        editor.text = "Intro\n\n![a\\[1\\].png](attachments/" + id + ")\nkeep [x\\]](attachments/" + id + ") tail\n";
        editor.cursorPosition = editor.text.indexOf("png]");
        const linkMenu = editor.ContextMenu.menu;
        linkMenu.aboutToShow();
        compare(linkMenu.attachmentId, id);
        editor.cursorPosition = 0;
        linkMenu.aboutToShow();
        compare(linkMenu.attachmentId, "");
        compare(nv.removeAttachmentRefs(id), 2);
        compare(editor.text, "Intro\n\nkeep  tail\n");
        nv.destroy();
        AppController.notesState = "";
    }

    function test_detaching_repeated_links_keeps_code_and_undo_restores_both_at_once() {
        AppController.notesState = "";
        const nv = make('import TodoCpp; NotesView { anchors.fill: parent }');
        tryVerify(() => nv._loadedOnce);
        const editor = findChild(nv, "notesEditor");
        const id = "0123456789abcdef0123456789abcdef.log";
        const sample = "~~~log\n[example](attachments/" + id + ")\n~~~\n\n";
        const ref = "[trace](attachments/" + id + "#L17C4)";
        const before = sample + ref + "\nkeep " + ref + "\nnext";
        editor.text = before;
        compare(nv.removeAttachmentRefs(id), 2);
        compare(editor.text, sample + "keep \nnext");
        compare(nv._noteAttachments.length, 0);
        editor.undo();
        compare(editor.text, before);
        AppController.notesState = "";
    }

    // 2026-09-30 audit, KNOW-3: the cleanup between the chip's Remove and the
    // editor's Ctrl+Z used to delete the file the restored link points at.
    function test_notes_cleanup_spares_a_link_the_editor_can_undo() {
        AppController.notesState = "";
        const nv = Qt.createQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host, "tst_Attachments.notesUndo");
        tryVerify(function () { return nv._loadedOnce; });
        const editor = findChild(nv, "notesEditor");
        editor.text = "Intro";
        editor.cursorPosition = editor.text.length;
        compare(nv.attachUrls([tc.hashFile]), 1);
        const id = nv._noteAttachments[0].id;
        compare(nv.removeAttachmentRefs(id), 1);
        AppController.clearPendingUndo();

        verify(AppController.scanUnusedAttachments());
        tryVerify(() => !AppController.attachmentCleanup.busy);
        verify(!AppController.attachmentCleanup.error);
        const approval = AppController.attachmentCleanup.review;
        if (approval) {
            verify(AppController.cleanUpUnusedAttachments(approval));
            tryVerify(() => !AppController.attachmentCleanup.busy);
            verify(!AppController.attachmentCleanup.error);
        }
        verify(String(AppController.attachmentUrl(id)).length > 0, "the file is still there");
        editor.forceActiveFocus();
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        verify(editor.text.indexOf("attachments/" + id) > 0, editor.text);
        tryVerify(function () { return nv._noteAttachments.length === 1 && nv._noteAttachments[0].exists; }, 2000);
        nv.destroy();
        AppController.notesState = "";
    }

    // ── Rendering ────────────────────────────────────────────────────

    MdDocument {
        id: doc
        imageBaseDir: AppController.dataDir + "/attachments"
    }

    function test_a_stored_image_renders_from_the_attachments_folder() {
        const stored = AppController.importAttachments([Qt.resolvedUrl("../../design/brand-export/icon/heap-icon.svg")]);
        if (stored.length === 0) skip("no icon in this checkout");
        const a = stored[0];
        verify(a.isImage, "an SVG is an image");
        verify(a.ref.indexOf("![") === 0, a.ref);
        doc.text = a.ref + "\n";
        tryVerify(function () { return doc.model && doc.model.rowCount() > 0; });
        // A previous parse can already have an empty row. Wait for this
        // source to be rendered before checking MdBlockModel::ImageSourceRole.
        const rendered = () => String(doc.model.data(doc.model.index(0, 0), Qt.UserRole + 17));
        const expected = String(AppController.attachmentUrl(a.id));
        verify(expected.length > 0);
        tryVerify(() => rendered() === expected, 3000, "the image row did not reference its stored attachment");
    }

    // ── Settings → Data ──────────────────────────────────────────────

    function test_cleanup_asks_first_then_deletes() {
        // Something nothing refers to.
        const stored = AppController.importAttachments([tc.scriptFile]);
        compare(stored.length, 1);
        // Make sure nothing still refers to it from an earlier test's undo.
        AppController.clearPendingUndo();
        let refs = 0;
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) {
            const tid = String(m.data(m.index(i, 0), Qt.UserRole + 1));
            if (AppController.taskAttachments(tid).some(x => x.id === stored[0].id)) refs++;
        }
        if (refs > 0) skip("a task in the persisted test profile still uses the file");
        const sv = make('import TodoCpp; SettingsView { anchors.fill: parent }');
        sv.activeSection = "data";
        tryVerify(function () { return findChild(sv, "att-cleanup-button") !== null; }, 3000);
        const btn = findChild(sv, "att-cleanup-button");
        // Under the Data section's "more" line (DG-090).
        findChild(findChild(sv, "settings-block-data"), "settings-more-toggle").parent.userOpen = true;
        tryVerify(function () { return btn.visible; }, 3000);
        verify(!!AppController.attachmentCleanup.review, AppController.attachmentCleanup.error || "missing preview");
        compare(String(btn.text), I18n.t("att.cleanup.button"));
        btn.activated();
        verify(AppController.attachmentUrl(stored[0].id).toString().length > 0, "the first press only asks");
        verify(String(btn.text).indexOf(I18n.t("att.cleanup.button")) < 0, "the button now says what it will delete");
        // A double-click is not a second decision (IDIOT-SHELL-5).
        btn.activated();
        verify(AppController.attachmentUrl(stored[0].id).toString().length > 0, "a double-click deleted the files");
        wait(650);
        btn.activated();
        tryVerify(() => !AppController.attachmentCleanup.busy, 5000);
        verify(!AppController.attachmentCleanup.error);
        compare(String(AppController.attachmentUrl(stored[0].id)), "", "the second press deletes");
        verify(AppController.attachmentCleanup.removed > 0);
        verify(AppController.scanUnusedAttachments());
        tryVerify(() => !AppController.attachmentCleanup.busy, 5000);
        compare(AppController.attachmentCleanup.count, 0);
    }
}
