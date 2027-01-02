// Knowledge (APP-269): Docs and Notes in one screen — the reference links,
// pages and snippets in the list beside the notes, the note edited where it
// is drawn, and the side with the tasks in the note and what links here.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "Knowledge"
    when: windowShown
    visible: true
    width: 1300
    height: 800

    Item { id: host; anchors.fill: parent }

    property string _docs: ""
    function initTestCase() {
        // These cases drive the in-place block editor ("live"); notes open
        // split since 0.9.2, so ask for it.
        AppController.appSettingsJson = JSON.stringify(Object.assign({}, JSON.parse(AppController.appSettingsJson || "{}"),
                                                                     { notes: { view: "live" } }));
        _docs = AppController.docsState;
        AppController.docsState = JSON.stringify({
            sections: [{ id: "s", title: "Ref", items: [{ ref: "RFC 9110", title: "HTTP Semantics", url: "https://www.rfc-editor.org/rfc/rfc9110", pinned: true }] }],
            snippets: [{ title: "Run the stand", lang: "sh", code: "make up" }],
            contacts: []
        });
    }
    function cleanupTestCase() { AppController.docsState = tc._docs; }

    function make() {
        const nv = createTemporaryQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host);
        verify(nv !== null);
        return nv;
    }
    function docsOf() {
        const nv = make();
        nv.mode = "docs";
        return nv;
    }
    function rowsOf(nv, kind) {
        const list = findChild(nv, "notes-list-pane");
        list.rebuildNow();
        return list.rows.filter((r) => r.kind === kind);
    }

    function test_clearing_a_task_entry_confirms_the_latest_text_and_keeps_actions_in_view() {
        const task = AppController.newTaskDraft("todo");
        task.title = "Return point";
        task._isNew = true;
        verify(AppController.saveTask(task));
        const owner = AppController.activeProfileId;
        const prompt = createTemporaryQmlObject('import TodoCpp; ContextBreadcrumbPopup {}', host);
        try {
            AppController.saveContextBreadcrumb(task.id, "First message");
            prompt.promptFor(task.id);
            tryCompare(prompt, "opened", true);
            const field = findChild(prompt.contentItem, "context-breadcrumb-input");
            const submit = findChild(prompt.contentItem, "context-breadcrumb-save");
            field.clear();
            verify(submit.danger && submit.text.includes(I18n.t("breadcrumb.prompt.delete")));
            prompt.commit();
            verify(prompt.visible && prompt.warning.includes("First message"));
            compare(AppController.contextBreadcrumb(task.id, owner).note, "First message");
            const longer = "The newer message ".repeat(128).trim();
            AppController.saveContextBreadcrumb(task.id, longer);
            prompt.commit();
            verify(prompt.visible && prompt.warning.includes(longer));
            compare(AppController.contextBreadcrumb(task.id, owner).note, longer);
            const feedback = findChild(prompt.contentItem, "context-breadcrumb-feedback");
            tryVerify(() => feedback.height > 0 && feedback.contentHeight > feedback.height);
            verify(prompt.height < prompt.parent.height);
            prompt.commit();
            tryCompare(prompt, "visible", false);
            verify(!AppController.contextBreadcrumb(task.id, owner).note);
        } finally {
            prompt.close();
            AppController.saveCaptureDraft(owner, {}, "capture/context/" + task.id);
            AppController.saveContextBreadcrumb(task.id, "");
            AppController.deleteTask(task.id);
            AppController.clearPendingUndo();
        }
    }

    function test_selected_snippet_keeps_its_identity_across_delete_edit_undo_and_reorder() {
        const keep = AppController.docsState;
        try {
            const d = {snippets: [
                {title: "Deploy", lang: "sh", code: "echo alpha"},
                {title: "Deploy", lang: "sh", code: "echo beta"},
                {title: "Deploy", lang: "sh", code: "echo gamma"}
            ]};
            AppController.docsState = JSON.stringify(d);
            const nv = docsOf();
            const list = findChild(nv, "notes-list-pane");
            compare(findChild(nv, "docs-item-text"), null);
            const rows = rowsOf(nv, "snippet");
            list.itemShown(rows[1]);
            const code = findChild(nv, "docs-item-text");
            compare(code.text, "echo beta");
            list.deleteItem(rows[0]);
            compare(code.text, "echo beta");
            compare(list.shownKey, "snippet:0");
            AppController.undo();
            compare(list.shownKey, "snippet:1");
            compare(code.text, "echo beta");
            list.saveSnippet(1, "Release", "bash", "echo updated");
            compare(code.text, "echo updated");
            const updated = JSON.parse(AppController.docsState);
            verify(!!updated.snippets[1].id);
            updated.snippets.unshift(updated.snippets.pop());
            AppController.docsState = JSON.stringify(updated);
            compare(code.text, "echo updated");
            compare(list.shownKey, "snippet:2");
            // A stale row from before the edit must not delete its neighbour.
            list.deleteItem(rows[1]);
            compare(rowsOf(nv, "snippet").length, 3);
            list.deleteItem(rowsOf(nv, "snippet")[2]);
            compare(list.shownKey, "");
            verify(!findChild(nv, "docs-item-view").visible);
            AppController.undo();
            compare(code.text, "echo updated");
        } finally {
            AppController.docsState = keep;
            AppController.clearPendingUndo();
        }
    }

    function test_snippet_draft_follows_a_move_but_does_not_replace_a_concurrent_edit() {
        const keep = AppController.docsState;
        try {
            AppController.docsState = JSON.stringify({snippets: [
                {id: "a", title: "Test", lang: "sh", code: "make quick"},
                {id: "b", title: "Test", lang: "sh", code: "make all"}
            ]});
            const nv = docsOf();
            const list = findChild(nv, "notes-list-pane");
            compare(findChild(nv, "knowledge-doc-dialog"), null);
            list.editItem("snippet", rowsOf(nv, "snippet")[1]);
            const dlg = findChild(nv, "knowledge-doc-dialog");
            verify(!!dlg);
            tryCompare(dlg, "opened", true);
            const field = findChild(dlg.contentItem, "knowledge-doc-code");
            field.text = "make local";
            const d = JSON.parse(AppController.docsState);
            d.snippets.reverse();
            AppController.docsState = JSON.stringify(d);
            dlg.commit();
            tryCompare(dlg, "visible", false);
            const after = JSON.parse(AppController.docsState);
            compare(after.snippets.length, 2);
            compare(after.snippets[0].code, "make local");
            compare(after.snippets[1].code, "make quick");
            list.editItem("snippet", rowsOf(nv, "snippet")[0]);
            tryCompare(dlg, "opened", true);
            field.text = "make second";
            after.snippets[0].code = "make upstream";
            AppController.docsState = JSON.stringify(after);
            dlg.commit();
            verify(dlg.opened && dlg.saveCopy);
            compare(JSON.parse(AppController.docsState).snippets.length, 2);
            dlg.commit();
            const result = JSON.parse(AppController.docsState);
            compare(result.snippets.length, 3);
            compare(result.snippets[0].code, "make upstream");
            compare(result.snippets[2].code, "make second");
            verify(result.snippets[2].id && result.snippets[2].id !== "b");
        } finally {
            AppController.docsState = keep;
            AppController.clearPendingUndo();
        }
    }

    function test_catalog_keyboard_uses_the_selected_row_and_undo_preserves_links() {
        const keep = AppController.docsState;
        try {
            const nv = docsOf();
            const pane = findChild(nv, "notes-list-pane");
            const row = rowsOf(nv, "ref")[0];
            pane.pinItem(row);
            verify(!rowsOf(nv, "ref")[0].pinned);
            AppController.undo();
            verify(rowsOf(nv, "ref")[0].pinned);
            pane.saveContact(-1, "Alex", "Maintainer", "@one");
            pane.saveContact(-1, "Alex", "Reviewer", "@two");
            nv.selectDocTab("contact");
            const pick = rowsOf(nv, "contact")[1];
            pane.revealCatalogItem(pick.catalogKey);
            tryVerify(() => pane.listTarget()?.mm === "@two");
            verify(pane.renameFromList());
            const dlg = findChild(nv, "knowledge-doc-dialog");
            tryCompare(dlg, "opened", true);
            compare(findChild(dlg.contentItem, "knowledge-doc-f3").text, "@two");
            dlg.close();
            tryCompare(dlg, "visible", false);
            pane.deleteCurrent();
            const remaining = rowsOf(nv, "contact");
            compare(remaining.length, 1);
            compare(remaining[0].mm, "@one");
            AppController.undo();
            compare(rowsOf(nv, "contact").length, 2);
            AppController.docsState = '{"snippets":{"unknown":"format"}}';
            pane.saveSnippet(-1, "New", "", "echo hi");
            compare(AppController.docsState, '{"snippets":{"unknown":"format"}}');
        } finally {
            AppController.docsState = keep;
            AppController.clearPendingUndo();
        }
    }

    function test_docs_list_the_catalogue() {
        const nv = docsOf();
        const refs = rowsOf(nv, "ref");
        compare(refs.length, 1);
        compare(refs[0].tag, "RFC");
        verify(refs[0].title.indexOf("9110") >= 0);
        compare(rowsOf(nv, "snippet").length, 1);
        // The search finds a reference by its words.
        findChild(nv, "notes-list-pane").filter = "semantics";
        compare(rowsOf(nv, "ref").length, 1);
        compare(rowsOf(nv, "snippet").length, 0);
        findChild(nv, "notes-list-pane").filter = "";
    }

    function test_no_modes_the_note_is_edited_where_it_is_drawn() {
        const nv = make();
        compare(nv.viewMode, "live");
        const live = findChild(nv, "notes-live");
        verify(live.visible);
        verify(!findChild(nv, "notesEditor").visible);
        // The whole source is one switch away and back.
        nv.viewMode = "edit";
        verify(findChild(nv, "notesEditor").visible);
        nv.viewMode = "live";
    }

    function test_a_task_linking_the_note_is_a_backlink() {
        const noteId = AppController.newNote("Knowledge backlink");
        const draft = AppController.quickTaskDraft("linked task", new Date());
        draft.desc = "see [[Knowledge backlink]]";
        AppController.saveTask(draft);
        const nv = make();
        nv.showBacklinks = true;
        nv._refreshLinks();
        verify(nv._taskLinks.some((t) => t.id === draft.id), "the task is not in 'Linked here'");
        // And the note names the task back: "Mentioned in" on the task.
        AppController.setNoteBody(noteId, "about " + draft.id);
        verify(AppController.notesMentioningTask(draft.id).some((n) => n.id === noteId));
        compare(AppController.noteTaskRefs("about " + draft.id)[0].id, draft.id);
        const row = "note-task-" + draft.id;
        tryVerify(() => !!findChild(nv, row));
        let opened = "";
        nv.taskRequested.connect(id => { opened = id; });
        findChild(nv, row).activated();
        compare(opened, draft.id);
        AppController.deleteTask(draft.id);
        AppController.deleteNote(noteId);
    }

    // Both primary actions stay above the two catalogues. Extras have a
    // creation action only when the corresponding tab has been selected.
    function test_docs_header_keeps_both_catalogues_and_creation_in_view() {
        const header = createTemporaryQmlObject("import TodoCpp; DocsHeader { pageCount: 620; linkCount: 125 }", host);
        const names = ["docs-tab-page", "docs-tab-ref", "docs-tab-more", "knowledge-new-page", "knowledge-new-ref"];
        for (const w of [1280, 892, 670, 452, 337]) {
            header.width = w;
            header.shortWindow = w <= 670;
            wait(24);
            const boxes = [];
            for (const key of names) {
                const b = findChild(header, key);
                verify(b && b.visible && b.width > 0 && b.height > 0, key);
                const p = b.mapToItem(header, 0, 0);
                const q = b.mapToItem(header, b.width, b.height);
                verify(p.x >= -1 && p.y >= -1 && q.x <= header.width + 1 && q.y <= header.height + 1,
                    key + " at " + w + " " + [p.x, p.y, q.x, q.y, header.height].join(", "));
                for (const box of boxes)
                    verify(p.x >= box.q.x - 1 || p.y >= box.q.y - 1 || q.x <= box.p.x + 1 || q.y <= box.p.y + 1,
                        key + " overlaps " + box.key + " at " + w);
                boxes.push({key, p, q});
            }
        }
        let next = "";
        header.selected.connect(kind => { next = kind; });
        const first = findChild(header, "docs-tab-page");
        first.keyTarget.forceActiveFocus();
        keyClick(Qt.Key_Right);
        compare(next, "ref");
        tryCompare(findChild(header, "docs-tab-ref").keyTarget, "activeFocus", true);
    }

    function test_link_address_keeps_checkout_ports_and_omits_query_from_the_preview() {
        const pane = findChild(docsOf(), "notes-list-pane");
        compare(pane.linkAddress("wiki:8443/path"), "https://wiki:8443/path");
        compare(pane.linkDetail("https://wiki:8443/path/?ref=current#details", "Reference"), "wiki:8443/path");
        compare(pane.linkDetail("https://wiki.example.invalid/", "wiki.example.invalid"), "");
        compare(pane.linkAddress("file:///C:/project/readme.md"), "");
        compare(pane.linkAddress("https://bad host/path"), "");
        const toasts = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "toast" }', host);
        toasts.target = AppController;
        pane.copyItem({kind:"ref", url:"https://wiki.example.invalid/checkout?ref=build#run"});
        compare(toasts.signalArguments[toasts.count - 1][0], I18n.t("docs.addressCopied"));
    }

    function test_docs_separate_tabs_and_actions() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        compare(findChild(nv, "docs-heading").text, I18n.t("siderail.docs"));
        verify(findChild(nv, "knowledge-new-page").visible);
        verify(findChild(nv, "knowledge-new-ref").visible);
        verify(!findChild(nv, "knowledge-new-contact").visible);
        verify(!findChild(nv, "knowledge-new-snippet").visible);
        compare(nv.docTab, "page");
        verify(pane.displayRows.every(r => r.kind === "page"));
        findChild(nv, "docs-tab-ref").activated();
        compare(nv.docTab, "ref");
        compare(pane.displayRows[0].label, I18n.t("docs.pinGroup"));
        compare(pane.displayRows[1].kind, "ref");
        verify(!findChild(nv, "notes-document").visible);
        for (const k of ["snippet", "contact"]) {
            findChild(nv, "docs-tab-" + k).triggered();
            verify(findChild(nv, "knowledge-new-" + k).visible);
            verify(pane.displayRows.every(r => r.kind === k));
        }
        nv.mode = "notes";
        verify(!findChild(nv, "docs-header").visible);
        compare(findChild(nv, "knowledge-title").text, I18n.t("siderail.notes"));
    }

    function test_new_uses_current_catalogue_and_keeps_link_input() {
        const nv = docsOf();
        compare(findChild(nv, "knowledge-doc-dialog"), null);
        const address = findChild(nv, "docs-link-address");
        nv.selectDocTab("ref");
        nv.runNotesCommand("new");
        tryVerify(() => address.activeFocus);
        address.text = "https://example.invalid/guide";
        nv.runNotesCommand("new");
        compare(address.text, "https://example.invalid/guide");
        for (const kind of ["snippet", "contact"]) {
            nv.selectDocTab(kind);
            nv.runNotesCommand("new");
            const dlg = findChild(nv, "knowledge-doc-dialog");
            verify(!!dlg);
            tryCompare(dlg, "opened", true);
            compare(dlg.kind, kind);
            keyClick(Qt.Key_Escape);
            tryCompare(dlg, "visible", false);
        }
        nv.selectDocTab("ref");
        compare(address.text, "https://example.invalid/guide");
        address.clear();
        nv.selectDocTab("page");
        nv.runNotesCommand("new");
        tryVerify(() => findChild(nv, "docs-page-name").activeFocus);
    }

    function test_first_link_hides_the_idle_filter_and_keeps_search_after_save() {
        const keep = AppController.docsState;
        try {
            AppController.docsState = "{}";
            const nv = docsOf();
            const pane = findChild(nv, "notes-list-pane");
            nv.startLink();
            pane.rebuildNow();
            const address = findChild(nv, "docs-link-address");
            const filter = findChild(nv, "note-filter");
            tryVerify(() => address.activeFocus);
            verify(!filter.visible);
            verify(!findChild(nv, "notes-empty").visible);
            pane.focusFilter();
            verify(address.activeFocus);
            address.text = "https://example.invalid/guides";
            keyClick(Qt.Key_Return);
            tryVerify(() => filter.visible);
            compare(rowsOf(nv, "ref").length, 1);
        } finally {
            AppController.docsState = keep;
            AppController.clearPendingUndo();
        }
    }

    function test_ctrl_enter_from_a_snippet_title_saves_code_verbatim() {
        const keep = AppController.docsState;
        try {
            AppController.docsState = "{}";
            const nv = docsOf();
            nv.selectDocTab("snippet");
            nv.runNotesCommand("new");
            const dlg = findChild(nv, "knowledge-doc-dialog");
            tryCompare(dlg, "opened", true);
            const title = findChild(dlg.contentItem, "knowledge-doc-f1");
            const source = findChild(dlg.contentItem, "knowledge-doc-code");
            const html = "<b>Save tags literally</b>\n   \t<i>Text</i>  \n";
            title.text = "HTML";
            source.text = html;
            title.forceActiveFocus();
            keyClick(Qt.Key_Return, Qt.ControlModifier);
            tryCompare(dlg, "visible", false);
            const data = JSON.parse(AppController.docsState);
            compare(data.snippets.length, 1);
            compare(data.snippets[0].code, html);
        } finally {
            AppController.docsState = keep;
            AppController.clearPendingUndo();
        }
    }

    function test_docs_drafts_belong_to_profile() {
        const nv = docsOf();
        const original = AppController.activeProfileId;
        nv.startPage("", false);
        const title = findChild(nv, "docs-page-name");
        const body = findChild(nv, "docs-page-content");
        const address = findChild(nv, "docs-link-address");
        title.text = "My draft";
        body.text = "Unsaved";
        nv.startLink();
        address.text = "https://example.org/draft";
        const other = AppController.createProfile("Docs draft " + Date.now(), "");
        try {
            verify(other.length > 0);
            AppController.activeProfileId = other;
            verify(nv.docsDirty, "quitting must still guard parked drafts");
            verify(!nv._pagePending);
            let confirmed = 0;
            nv.settleDocs(() => ++confirmed);
            const guard = findChild(nv, "docs-exit-discard");
            tryCompare(guard, "opened", true);
            mouseClick(findChild(guard, "draft-discard"));
            tryCompare(guard, "visible", false);
            compare(confirmed, 1);
            verify(nv.docsDirty, "a later quit guard may still cancel exit");
            nv.startLink();
            compare(address.text, "");
            nv.startPage("", false);
            compare(title.text, "");
            compare(body.text, "");
            AppController.activeProfileId = original;
            compare(nv.docTab, "ref");
            compare(address.text, "https://example.org/draft");
            nv.selectDocTab("page");
            verify(nv.pageDirty);
            compare(title.text, "My draft");
            compare(body.text, "Unsaved");
        } finally {
            AppController.activeProfileId = original;
            if (other) AppController.deleteProfile(other);
        }
    }

    function test_searching_a_catalogue_leaves_both_the_page_and_link_forms_intact() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        nv.startPage("", false);
        const title = findChild(nv, "docs-page-name");
        const body = findChild(nv, "docs-page-content");
        title.text = "Unfinished page";
        body.text = "A paragraph to finish";
        nv.startLink();
        const address = findChild(nv, "docs-link-address");
        address.text = "https://example.invalid/in-progress";
        const snippet = pane.catalog.find(r => r.kind === "snippet");
        verify(!!snippet);
        nv.requestedHit = {profileId:AppController.activeProfileId, kind:"snippet", id:snippet.catalogKey};
        tryCompare(nv, "docTab", "snippet");
        verify(!findChild(nv, "docs-page-discard").visible);
        nv.selectDocTab("ref");
        compare(address.text, "https://example.invalid/in-progress");
        nv.selectDocTab("page");
        verify(nv.pageDirty);
        compare(title.text, "Unfinished page");
        compare(body.text, "A paragraph to finish");
    }

    function test_page_draft_and_nested_search() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        compare(findChild(nv, "docs-page-draft"), null);
        const count = AppController.docPages.rowCount();
        findChild(nv, "knowledge-new-page").activated();
        const title = findChild(nv, "docs-page-name");
        const content = findChild(nv, "docs-page-content");
        tryCompare(title, "activeFocus", true);
        title.text = "Cancelled";
        content.text = "draft";
        content.insert(content.length, " body");
        content.select(6, 10);
        nv.selectDocTab("ref");
        nv.selectDocTab("page");
        nv.mode = "notes";
        nv.mode = "docs";
        verify(findChild(nv, "docs-page-draft").visible);
        compare(findChild(nv, "docs-page-content"), content);
        compare(content.text, "draft body");
        compare(content.selectedText, "body");
        content.undo();
        compare(content.text, "draft");
        content.redo();
        compare(content.text, "draft body");
        title.forceActiveFocus();
        const guard = findChild(nv, "docs-page-discard");
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "opened", true);
        const keep = findChild(guard, "draft-keep");
        const drop = findChild(guard, "draft-discard");
        tryCompare(keep, "activeFocus", true);
        keyClick(Qt.Key_Tab);
        tryCompare(drop, "activeFocus", true);
        keyClick(Qt.Key_Tab);
        tryCompare(keep, "activeFocus", true);
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "visible", false);
        compare(title.text, "Cancelled");
        verify(nv.docsDirty);
        findChild(nv, "docs-page-cancel").clicked();
        tryCompare(guard, "opened", true);
        mouseClick(findChild(guard, "draft-discard"));
        tryVerify(() => !findChild(nv, "docs-page-draft").visible);
        verify(!nv.docsDirty);
        compare(AppController.docPages.rowCount(), count);

        const parent = AppController.newDocPage("Parent probe");
        let child = "";
        try {
            pane.createPageRequested(parent);
            compare(findChild(nv, "docs-page-parent").currentValue, parent);
            title.text = "Child probe";
            keyClick(Qt.Key_Return);
            tryCompare(content, "activeFocus", true);
            compare(AppController.docPages.rowCount(), count + 1);
            content.text = "embedded_search_probe";
            keyClick(Qt.Key_Return, Qt.ControlModifier);
            child = nv.pageId;
            verify(child.length > 0);
            compare(AppController.docPageBody(child), "# Child probe\n\nembedded_search_probe");
            compare(pane.ancestors(child)[0].id, parent);
            verify(findChild(nv, "docs-crumb").text.includes("Parent probe"));
            pane.togglePage(parent);
            verify(!pane.displayRows.some(r => r.id === child));
            pane.setFilter("embedded_search_probe");
            compare(pane.displayRows.length, 1);
            compare(pane.displayRows[0].id, child);
            nv.selectDocTab("ref");
            nv.requestedPage = child;
            compare(nv.docTab, "page");
            compare(nv.pageId, child);
            compare(pane.filter, "");
            verify(pane.displayRows.some(r => r.id === child));
            findChild(nv, "docs-page-edit").clicked();
            const location = findChild(nv, "docs-page-parent");
            verify(location.visible);
            compare(location.currentValue, parent);
            verify(!location.model.some(p => p.id === child));
            location.currentIndex = 0;
            compare(title.text, "Child probe");
            compare(content.text, "embedded_search_probe");
            title.text = "Renamed";
            keyClick(Qt.Key_Return, Qt.ControlModifier);
            compare(AppController.docPageBody(child), "# Renamed\n\nembedded_search_probe");
            pane.rebuildNow();
            compare(pane.ancestors(child).length, 0);
            compare(AppController.docPages.rowCount(), count + 2);
        } finally {
            if (child) AppController.deleteDocPage(child);
            AppController.deleteDocPage(parent);
        }
    }

    function test_page_breadcrumb_opens_its_immediate_parent_without_writing() {
        const nv = docsOf();
        const top = AppController.newDocPage("Reference");
        const parent = AppController.newDocPage("Operations", top);
        const child = AppController.newDocPage("Monitoring", parent);
        try {
            nv.openPage(child);
            const before = AppController.docPageBody(child);
            const up = findChild(nv, "docs-crumb-open");
            tryVerify(() => up && up.visible && up.enabled);
            up.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryCompare(nv, "pageId", parent);
            compare(AppController.docPageBody(child), before);
            tryVerify(() => up.enabled && up.label.includes("Reference"));
            mouseClick(up);
            tryCompare(nv, "pageId", top);
            verify(!up.enabled);
        } finally {
            AppController.deleteDocPage(top);
        }
    }

    function test_page_draft_conflict_keeps_both_versions() {
        const nv = docsOf();
        const id = AppController.newDocPage("Original");
        let copy = "";
        try {
            nv.startPage("", true, id);
            const draft = findChild(nv, "docs-page-draft");
            findChild(nv, "docs-page-content").text = "local";
            AppController.setDocPageBody(id, "remote");
            draft.commit();
            verify(draft.visible && draft.dirty);
            compare(findChild(nv, "docs-page-save").text, I18n.t("docs.saveCopy"));
            draft.commit();
            copy = nv.pageId;
            verify(copy && copy !== id);
            compare(AppController.docPageBody(id), "remote");
            compare(AppController.docPageBody(copy), "# Original\n\nlocal");
        } finally {
            if (copy && copy !== id) AppController.deleteDocPage(copy);
            AppController.deleteDocPage(id);
        }
    }

    function test_link_form_focus_cancel_create_pin_and_search() {
        const keep = AppController.docsState;
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        const create = findChild(nv, "knowledge-new-ref");
        const address = findChild(nv, "docs-link-address");
        try {
            create.activated();
            compare(nv.docTab, "ref");
            tryCompare(address, "activeFocus", true);
            address.text = "https://example.org/cancel";
            nv.selectDocTab("page");
            verify(!findChild(nv, "docs-link-form").visible);
            create.activated();
            compare(address.text, "https://example.org/cancel");
            keyClick(Qt.Key_Escape);
            const guard = findChild(pane, "draft-discard-prompt");
            tryCompare(guard, "opened", true);
            mouseClick(findChild(guard, "draft-discard"));
            tryVerify(() => !findChild(nv, "docs-link-form").visible);
            compare(AppController.docsState, keep);
            create.activated();
            compare(address.text, "");
            address.text = "not an address";
            keyClick(Qt.Key_Return);
            compare(findChild(nv, "docs-link-error").text, I18n.t("docs.addressError"));
            compare(AppController.docsState, keep);
            address.text = "www.example.org/page";
            keyClick(Qt.Key_Return);
            compare(pane.linkCount, 2);
            verify(!findChild(nv, "docs-link-form").visible);
            nv.selectDocTab("page");
            nv.requestedDocKind = "ref";
            nv.requestedFilter = "example.org";
            compare(nv.docTab, "ref");
            compare(pane.displayRows.length, 2);
            const r = pane.displayRows[1];
            compare(r.name, "example.org");
            compare(r.url, "https://www.example.org/page");
            compare(r.pinned, false);
            tryVerify(() => !!findChild(nv, "docs-link-pin"));
            findChild(nv, "docs-link-pin").activated();
            tryVerify(() => pane.displayRows[1].pinned);
            compare(pane.displayRows[0].label, I18n.t("docs.pinGroup"));
        } finally { AppController.docsState = keep; }
    }

    function test_docs_delete_and_f2_follow_the_keyboard_row_not_the_open_subtree() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        const list = findChild(pane, "note-list");
        const parent = AppController.newDocPage("U02 root");
        const child = AppController.newDocPage("U02 child", parent);
        try {
            nv.openPage(parent);
            pane.rebuildNow();
            pane.focusList();
            tryVerify(() => list.activeFocus && pane.listTarget()?.id === parent);
            keyClick(Qt.Key_Down);
            compare(pane.listTarget()?.id, child);
            compare(nv.pageId, parent);
            AppController.renameDocPage(child, "Renamed while browsing");
            tryVerify(() => !pane._rebuildQueued);
            compare(pane.listTarget()?.id, child);
            nv.renameShown();
            const rename = findChild(pane, "knowledge-page-rename");
            tryCompare(rename, "opened", true);
            compare(rename.pageId, child);
            rename.close();
            list.forceActiveFocus();
            verify(list.claimLive("notes.delete"));
            verify(list.runClaimed("notes.delete"));
            compare(AppController.docPages.indexOfId(child), -1);
            verify(AppController.docPages.indexOfId(parent) >= 0);
            pane.setFilter("empty-result-U02-83ca1");
            compare(pane.displayRows.length, 0);
            verify(!list.claimLive("notes.delete"));
            pane.deleteCurrent();
            verify(AppController.docPages.indexOfId(parent) >= 0);
        } finally {
            AppController.deleteDocPage(parent);
        }
    }

    function test_escape_from_a_dirty_docs_footer_asks_once_and_keeps_the_draft() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        pane.editItem("snippet", {idx: -1});
        const dlg = findChild(pane, "knowledge-doc-dialog");
        tryCompare(dlg, "opened", true);
        findChild(dlg.contentItem, "knowledge-doc-f1").text = "retained";
        verify(dlg.dirty);
        const save = findChild(dlg.footer, "knowledge-doc-save");
        save.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Escape);
        const guard = findChild(pane, "draft-discard-prompt");
        tryCompare(guard, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(guard, "visible", false);
        verify(dlg.opened && dlg.dirty);
        dlg.close();
    }

    function test_docs_confirm_the_whole_filtered_subtree_and_refuse_a_different_one() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        const parent = AppController.newDocPage("Hidden descendants 14");
        AppController.setDocPageBody(parent, "# Hidden descendants 14\n\nroot-only-filter");
        const child = AppController.newDocPage("Child 14", parent);
        const grand = AppController.newDocPage("Grandchild 14", child);
        try {
            nv.openPage(parent);
            pane.rebuildNow();
            pane.togglePage(parent);
            pane.setFilter("root-only-filter");
            compare(pane.displayRows.length, 1);
            pane.focusList();
            pane.deleteCurrent();
            const confirm = findChild(pane, "docs-delete-tree");
            verify(confirm !== null);
            tryCompare(confirm, "opened", true);
            const cancel = findChild(confirm.contentItem, "docs-delete-cancel");
            tryVerify(() => cancel.activeFocus);
            compare(confirm.affected.length, 3);
            verify(confirm.title.includes("Hidden descendants 14"));
            verify(confirm.fact.includes("2"));
            keyClick(Qt.Key_Escape);
            tryVerify(() => !confirm.visible);
            verify(AppController.docPages.indexOfId(grand) >= 0);

            pane.askRemovePage(parent);
            tryCompare(confirm, "opened", true);
            const later = AppController.newDocPage("One more child", parent);
            confirm.confirm();
            tryVerify(() => !confirm.visible);
            verify(AppController.docPages.indexOfId(later) >= 0);
            verify(AppController.docPages.indexOfId(grand) >= 0);

            pane.askRemovePage(parent);
            tryCompare(confirm, "opened", true);
            compare(confirm.affected.length, 4);
            const remove = findChild(confirm.contentItem, "docs-delete-accept");
            remove.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Space);
            tryVerify(() => !confirm.visible);
            const tree = [parent, child, grand, later];
            for (const id of tree) compare(AppController.docPages.indexOfId(id), -1);
            AppController.undo();
            for (const id of tree) verify(AppController.docPages.indexOfId(id) >= 0);
            compare(AppController.docPages.subtreeIds(parent).length, 4);
        } finally {
            AppController.deleteDocPage(parent);
        }
    }

    // Docs with no page open says so; Notes draws the note.
    function test_docs_without_a_page_shows_the_empty_line() {
        const nv = docsOf();
        verify(findChild(nv, "docs-no-page").visible);
        verify(!findChild(nv, "notes-live").visible);
        nv.selectDocTab("ref");
        for (const name of ["knowledge-page", "docs-page-draft", "docs-item-text", "docs-snippet-find"])
            compare(findChild(nv, name), null, name + " was created just to browse links");
        nv.selectDocTab("page");
        nv.mode = "notes";
        verify(!findChild(nv, "docs-no-page").visible);
        verify(findChild(nv, "notes-live").visible);
    }

    // Each screen keeps what it had open.
    function test_docs_keeps_its_page_across_notes() {
        const nv = docsOf();
        const id = AppController.newDocPage("Probe page keep");
        nv.openPage(id);
        const page = findChild(nv, "knowledge-page");
        verify(!!page);
        compare(findChild(page, "docpage-preview"), null);
        compare(findChild(nv, "docs-page-draft"), null);
        nv.mode = "notes";
        compare(nv.pageId, "");
        nv.mode = "docs";
        compare(nv.pageId, id);
        compare(findChild(nv, "knowledge-page"), page);
        AppController.deleteDocPage(id);
    }

    function test_links_and_contacts_are_added_edited_and_deleted() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        pane.saveRef(-1, -1, "Probe link", "RFC 1", "https://example.org/probe");
        let r = rowsOf(nv, "ref").filter((x) => x.name === "Probe link");
        compare(r.length, 1);
        pane.saveRef(r[0].sec, r[0].item, "Probe link", "RFC 2", "https://example.org/probe2");
        r = rowsOf(nv, "ref").filter((x) => x.name === "Probe link");
        compare(r[0].url, "https://example.org/probe2");
        pane.deleteRef(r[0].sec, r[0].item);
        compare(rowsOf(nv, "ref").filter((x) => x.name === "Probe link").length, 0);
        compare(rowsOf(nv, "ref").length, 1, "the seeded link stays");

        pane.saveContact(-1, "Probe person", "qa", "@probe");
        let c = rowsOf(nv, "contact").filter((x) => x.name === "Probe person");
        compare(c.length, 1);
        compare(c[0].handle, "@probe");
        pane.saveContact(c[0].idx, "Probe person", "lead", "@probe2");
        c = rowsOf(nv, "contact").filter((x) => x.name === "Probe person");
        compare(c[0].handle, "@probe2");
        pane.deleteContact(c[0].idx);
        compare(rowsOf(nv, "contact").filter((x) => x.name === "Probe person").length, 0);
    }

    function test_a_snippet_is_added_edited_and_deleted() {
        const nv = docsOf();
        const pane = findChild(nv, "notes-list-pane");
        pane.saveSnippet(-1, "Probe snippet", "sql", "select 1");
        let sn = rowsOf(nv, "snippet").filter((r) => r.title === "Probe snippet");
        compare(sn.length, 1);
        compare(sn[0].code, "select 1");
        pane.saveSnippet(sn[0].idx, "Probe snippet", "sql", "select 2");
        sn = rowsOf(nv, "snippet").filter((r) => r.title === "Probe snippet");
        compare(sn.length, 1);
        compare(sn[0].code, "select 2");
        // The seeded snippet and the reference are left as they were.
        compare(rowsOf(nv, "snippet").filter((r) => r.title === "Run the stand").length, 1);
        compare(rowsOf(nv, "ref").length, 1);
        pane.deleteSnippet(sn[0].idx);
        compare(rowsOf(nv, "snippet").filter((r) => r.title === "Probe snippet").length, 0);
        compare(rowsOf(nv, "snippet").length, 1);
    }

    // With no catalogue yet, the first snippet makes one.
    function test_first_snippet_into_an_empty_catalogue() {
        const keep = AppController.docsState;
        AppController.docsState = "";
        const nv = docsOf();
        findChild(nv, "notes-list-pane").saveSnippet(-1, "First", "", "echo hi");
        compare(rowsOf(nv, "snippet").length, 1);
        AppController.docsState = keep;
    }


    // APP-290: a snippet or a link opens in the document to be read — the
    // list only copied the code or opened the address.
    function test_a_snippet_shows_its_code_in_the_document() {
        const nv = docsOf();
        const list = findChild(nv, "notes-list-pane");
        const sn = rowsOf(nv, "snippet")[0];
        list.itemShown(sn);
        const view = findChild(nv, "docs-item-view");
        verify(view.visible, "the snippet is not shown");
        verify(!findChild(nv, "docs-no-page").visible);
        compare(findChild(nv, "docs-item-text").text, "make up");
        compare(list.shownKey, "snippet:" + sn.idx);
        const code = findChild(nv, "docs-item-text");
        code.forceActiveFocus();
        code.select(0, 4);
        nv.focusSearch();
        const find = findChild(nv, "docs-snippet-find");
        verify(find.opened);
        compare(find.query, "make");
        compare(find.matches.length, 1);
        find.close();
        compare(code.selectedText, "make");
        // A page takes the document back.
        nv.openPage("");
        verify(!view.visible);
    }

    function test_snippet_search_reveals_matches_on_long_lines() {
        const keep = AppController.docsState;
        try {
            const d = JSON.parse(keep);
            d.snippets[0].code = "#\n".repeat(150) + "start " + "x".repeat(700) + "end\nstart\n";
            d.snippets.push({ title: "Short", code: "git status", lang: "sh" });
            AppController.docsState = JSON.stringify(d);
            const nv = docsOf();
            findChild(nv, "notes-list-pane").itemShown(rowsOf(nv, "snippet")[0]);
            const code = findChild(nv, "docs-item-text");
            const find = findChild(nv, "docs-snippet-find");
            const scroll = find.flickable;
            tryVerify(() => scroll.width > nv.width / 2 && scroll.contentWidth > scroll.width);
            code.forceActiveFocus();
            code.cursorPosition = 0;
            nv.focusSearch();
            const query = findChild(find, "note-find-field");
            query.text = "end";
            compare(find.totalMatches, 1);
            const at = code.text.indexOf("end");
            const right = code.x + code.positionToRectangle(at + 3).x;
            tryVerify(() => scroll.contentX > 0 && right <= scroll.contentX + scroll.width);
            const bottom = code.y + code.positionToRectangle(at).y + code.positionToRectangle(at).height;
            tryVerify(() => scroll.contentY > 0 && bottom <= scroll.contentY + scroll.height);
            query.text = "start";
            tryCompare(find, "totalMatches", 2);
            tryVerify(() => scroll.contentX <= code.x + code.positionToRectangle(code.text.indexOf("start")).x);
            find.close();
            compare(code.selectedText, "start");
            findChild(nv, "notes-list-pane").itemShown(rowsOf(nv, "snippet")[1]);
            tryCompare(code, "text", "git status");
            tryCompare(scroll, "contentX", 0);
            tryCompare(scroll, "contentY", 0);
        } finally {
            AppController.docsState = keep;
        }
    }

    // A link has nothing inside but its address: a click opens it (after
    // the double-click time), a double click copies it and opens nothing.
    function test_a_link_opens_and_a_double_click_copies() {
        const nv = docsOf();
        nv.selectDocTab("ref");
        const list = findChild(nv, "notes-list-pane");
        list.rebuildNow();
        let row = null;
        tryVerify(function () { row = findChild(nv, "knowledge-ref-row"); return row !== null; }, 2000, "no link row");
        let area = null;
        for (let i = 0; i < row.children.length; i++)
            if (row.children[i].doubleActivated !== undefined) area = row.children[i];
        verify(area !== null);
        const opened = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "refActivated" }', host);
        opened.target = list;
        area.activated();
        verify(!findChild(nv, "docs-item-view").visible, "a link opened in the document");
        tryCompare(opened, "count", 1, 2000);
        area.activated();
        area.doubleActivated();
        wait(Qt.styleHints.mouseDoubleClickInterval + 100);
        compare(opened.count, 1, "a double click opened the link");
    }

    // A double click copies what any row holds; a snippet shown follows its
    // edit and clears when it is deleted.
    function test_every_row_copies_and_a_snippet_follows_its_edit() {
        const nv = docsOf();
        const keep = AppController.docsState;
        const list = findChild(nv, "notes-list-pane");
        const toasts = createTemporaryQmlObject('import QtQuick; import QtTest; SignalSpy { signalName: "toast" }', host);
        toasts.target = AppController;
        for (const kind of ["snippet", "ref"]) {
            const r = rowsOf(nv, kind)[0];
            list.copyItem(r);
            compare(toasts.signalArguments[toasts.count - 1][0],
                    I18n.t("docs.toast.copied").arg(kind === "snippet" ? r.title : r.url), kind);
        }
        list.itemShown(rowsOf(nv, "snippet")[0]);
        const d = JSON.parse(keep);
        d.snippets[0].code = "make down";
        AppController.docsState = JSON.stringify(d);
        compare(findChild(nv, "docs-item-text").text, "make down");
        d.snippets = [];
        AppController.docsState = JSON.stringify(d);
        verify(!findChild(nv, "docs-item-view").visible);
        verify(findChild(nv, "docs-no-page").visible);
        AppController.docsState = keep;
    }
}
