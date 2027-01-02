// What the command line finds (0.9 acceptance, APP-221 B4): the time machine
// by what a panicked user types, a command by its own name even when the words
// read as a date, a word that is only inside notes, text typed in the wrong
// keyboard layout, and another profile's tasks under a header of their own.
//
// Drives the real Main.qml with real key events.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "PaletteFinds"
    when: windowShown

    property var win: null
    property var seeded: []
    property var notes: []

    function initTestCase() {
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        verify(comp.status === Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        tc.win.width = 1456;
        tc.win.height = 939;
        AppController.resetAllShortcuts();
        AppController.language = "en";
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

    function cleanup() {
        closeAll();
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteTask(tc.seeded[i]);
        for (let j = 0; j < tc.notes.length; j++) AppController.deleteNote(tc.notes[j]);
        tc.seeded = [];
        tc.notes = [];
        AppController.clearPendingUndo();
        AppController.currentView = "board";
    }

    function add(title) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        AppController.saveTask(d);
        tc.seeded.push(d.id);
        return d.id;
    }
    function typeName(o) {
        const s = String(o);
        const i = s.indexOf("(");
        return i > 0 ? s.slice(0, i) : s;
    }
    function popup(prefix) {
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened !== undefined && o.open !== undefined && typeName(o).indexOf(prefix) === 0) return o;
        }
        return null;
    }
    function closeAll() {
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened === true && o.close !== undefined) o.close();
        }
        wait(150);
        tc.win.focusActiveView();
        wait(20);
    }
    function openWith(text) {
        const cmd = popup("CommandPalette");
        tc.win.requestActivate();
        cmd.openWith(text);
        tryCompare(cmd, "opened", true);
        wait(80);
        return cmd;
    }
    function headers(cmd) {
        return cmd._rows.filter(r => r.header).map(r => r.label);
    }

    // A5-5: восстановить / backup / restore find the time machine.
    function test_recovery_words_find_the_time_machine() {
        for (const w of ["восстановить", "backup", "restore", "снимок", "откатить", "undo"]) {
            const cmd = openWith(w);
            tryVerify(function () { return cmd._matches.some(m => m.commandId === "timeMachine.open"); }, 1000,
                      w + ": " + JSON.stringify(cmd._matches.map(m => m.label)));
            verify(!cmd._matches.some(m => m.kind === "create"), w + " offered a junk task");
            cmd.close();
            tryCompare(cmd, "opened", false);
        }
    }

    function test_backup_finds_the_copies_and_restore_opens_history() {
        for (const word of ["бэкап", "резервное копирование", "backup", "restore", "восстановить"]) {
            const cmd = openWith(word);
            const recovery = word === "restore" || word === "восстановить";
            tryVerify(() => cmd._matches.length > 0);
            const first = cmd._matches[0];
            if (recovery) compare(first.commandId, "timeMachine.open", word);
            else compare((first.settingsItem || {}).key, "settings.data.backups", word);
            cmd.close();
            tryCompare(cmd, "opened", false);
        }
    }

    // A2-32: "end of day" is the command, not "due today".
    function test_a_command_is_found_by_its_own_name() {
        const cmd = openWith("end of day");
        tryVerify(function () { return cmd._matches.length > 0; }, 1000);
        compare(cmd._matches[0].commandId, "endOfDay.open", JSON.stringify(cmd._matches.map(m => m.label)));
        cmd.close();
    }

    function test_parentheses_and_quoted_phrases_find_the_original_code_in_notes() {
        const id = AppController.newNote("Socket failure");
        tc.notes.push(id);
        AppController.setNoteBody(id, "check zqvhandler()\nthen retry zqvcontroller now");
        for (const text of ["zqvhandler()", '"retry zqvcontroller"']) {
            const cmd = openWith(text);
            tryVerify(() => cmd._matches.some(row => row.kind === "note" && row.noteId === id), 2000, text);
            verify(!cmd._parse.expression, text);
        }
    }

    function test_multiple_sections_share_a_result_and_keyboard_can_open_each_exact_line() {
        const id = AppController.newNote("Queued changes");
        tc.notes.push(id);
        const text = [];
        for (let i = 0; i < 7; ++i) text.push("## Part " + i + "\n\nerrstamp result " + i);
        AppController.setNoteBody(id, text.join("\n"));
        const cmd = openWith("errstamp");
        const matches = () => cmd._matches.filter(m => m.noteId === id);
        tryVerify(() => matches().length === 1 && matches()[0].sectionCount === 7);
        compare(cmd.textTotal, 1);
        cmd._selectedIdx = cmd._matches.indexOf(matches()[0]);
        keyClick(Qt.Key_Right);
        tryVerify(() => matches().length === 5);
        compare(cmd.textTotal, 7);
        keyClick(Qt.Key_Escape);
        tryVerify(() => cmd.opened && !cmd._withinDocument);
        compare(cmd._selectedEntry.noteId, id);
        const view = findChild(cmd, "cmd-results");
        const selected = view.itemAtIndex(cmd._rows.indexOf(cmd._selectedEntry));
        const count = findChild(selected, "cmd-matching-sections");
        verify(count && count.visible);
        mouseClick(count);
        tryVerify(() => matches().length === 5);
        keyClick(Qt.Key_PageDown, Qt.ControlModifier);
        tryCompare(cmd, "textOffset", 5);
        compare(matches().length, 2);
        keyClick(Qt.Key_Down);
        compare(cmd._selectedEntry.matchLine, 20);
        keyClick(Qt.Key_Return);
        tryCompare(cmd, "visible", false);
        tryCompare(AppController, "currentView", "notes");
        tryCompare(AppController, "activeNoteId", id);
    }

    function test_search_hits_survive_a_matching_task_and_page_with_the_keyboard() {
        add("zqvscanissue");
        for (let i = 0; i < 12; ++i) {
            const id = AppController.newNote("Report " + i);
            tc.notes.push(id);
            AppController.setNoteBody(id, "output\n\nzqvscanissue in request " + i);
        }
        const cmd = openWith("zqvscanissue");
        tryCompare(cmd, "textTotal", 12);
        compare(cmd._matches.filter(m => m.kind === "note" && m.matchLine === 2).length, 5);
        verify(cmd._matches.some(m => m.kind === "task"));
        verify(cmd._matches.some(m => m.kind === "note" && m._snippet.includes("request")));
        keyClick(Qt.Key_PageDown, Qt.ControlModifier);
        tryCompare(cmd, "textOffset", 5);
        keyClick(Qt.Key_PageDown, Qt.ControlModifier);
        tryCompare(cmd, "textOffset", 10);
        compare(cmd._matches.filter(m => m.kind === "note" && m.matchLine === 2).length, 2);
        keyClick(Qt.Key_PageUp, Qt.ControlModifier);
        tryCompare(cmd, "textOffset", 5);
        cmd.close();
    }

    function test_catalog_hits_use_the_exact_entry_and_reveal_deep_code_in_another_profile() {
        const home = AppController.activeProfileId;
        const other = AppController.createProfile("Catalog owner", "");
        verify(!!other);
        try {
            AppController.activeProfileId = other;
            const needle = "zqvfarsnippet";
            const prefix = "echo checking\n".repeat(900) + "x".repeat(520) + " ";
            const code = prefix + needle;
            const data = {snippets: [
                {title: "Release", lang: "sh", code: "echo wrong"},
                {title: "Release", lang: "sh", code}
            ]};
            AppController.docsState = JSON.stringify(data);
            AppController.activeProfileId = home;
            AppController.currentView = "board";
            const cmd = openWith(needle);
            tryVerify(() => cmd._matches.some(m => m.kind === "snippet" && m.matchLine === 900));
            const i = cmd._matches.findIndex(m => m.kind === "snippet" && m.matchLine === 900);
            const hit = cmd._matches[i];
            compare(hit.profileId, other);
            verify(hit.body.includes(needle) && hit.body.length < 200);
            compare(hit.matchOffset, prefix.length);
            cmd._selectedIdx = i;
            keyClick(Qt.Key_Return);
            tryCompare(AppController, "activeProfileId", other);
            tryCompare(AppController, "currentView", "docs");
            tryVerify(() => !!findChild(tc.win.contentItem, "docs-item-text")?.visible);
            const editor = findChild(tc.win.contentItem, "docs-item-text");
            tryCompare(editor, "text", code);
            tryCompare(editor, "selectedText", needle);
            const scroll = findChild(tc.win.contentItem, "docs-snippet-find").flickable;
            tryVerify(() => scroll.contentY > 0 && scroll.contentX > 0);
            const recents = JSON.parse(AppController.appSettingsJson).paletteRecents || [];
            verify(recents.some(k => k.includes(hit.catalogKey) && k.includes(other)));
            verify(!recents.some(k => k.includes(needle)));
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_catalog_links_and_contacts_focus_the_selected_result_without_opening_it() {
        const keep = AppController.docsState;
        try {
            const url = "https://example.invalid/zqvexactref";
            AppController.docsState = JSON.stringify({
                sections: [{items: [{title: "Ops", url: "https://other.invalid"}, {title: "Ops", url}]}],
                contacts: [{name: "Sam", mattermost: "@one"}, {name: "Sam", mattermost: "@zqvexactuser"}]
            });
            for (const [q, kind, key, value] of [["zqvexactref", "doc", "url", url],
                    ["zqvexactuser", "contact", "mm", "@zqvexactuser"]]) {
                const cmd = openWith(q);
                tryVerify(() => cmd._matches.some(m => m.kind === kind && m.catalogKey));
                cmd._selectedIdx = cmd._matches.findIndex(m => m.kind === kind);
                keyClick(Qt.Key_Return);
                tryCompare(AppController, "currentView", "docs");
                tryVerify(() => findChild(tc.win.contentItem, "notes-list-pane")?.listTarget()?.[key] === value);
                tryVerify(() => findChild(tc.win.contentItem, "note-list").activeFocus);
            }
        } finally {
            AppController.docsState = keep;
        }
    }

    function test_body_hit_in_another_profile_opens_the_real_document_and_line() {
        const home = AppController.activeProfileId;
        const other = AppController.createProfile("Palette target", "");
        verify(other.length > 0);
        try {
            AppController.activeProfileId = other;
            const id = AppController.newNote("Service run");
            const text = "# service\n\n" + "INFO request finished\n".repeat(497) + "ERROR zqvfindat500";
            AppController.setNoteBody(id, text);
            AppController.currentView = "notes";
            tryVerify(() => tc.win.activeViewItem() && tc.win.activeViewItem().viewMode !== undefined);
            tc.win.activeViewItem().viewMode = "edit";
            const editor = findChild(tc.win.contentItem, "notesEditor");
            verify(!!editor);
            editor.forceActiveFocus();
            editor.select(2, 9);
            compare(editor.selectedText, "service");
            AppController.activeProfileId = home;
            AppController.currentView = "board";
            const cmd = openWith("zqvfindat500");
            tryVerify(() => cmd._matches.some(m => m.noteId === id && m.matchLine === 499));
            const i = cmd._matches.findIndex(m => m.noteId === id && m.matchLine === 499);
            cmd._selectedIdx = i;
            // Switching profiles already loads the destination's last note.
            // Watch that first load as well as the final caret position.
            let revisited = false;
            const track = () => { if (editor.selectedText === "service") revisited = true; };
            editor.selectedTextChanged.connect(track);
            try {
                keyClick(Qt.Key_Return);
                tryCompare(AppController, "activeProfileId", other);
                tryCompare(AppController, "currentView", "notes");
                tryCompare(AppController, "activeNoteId", id);
                tryCompare(editor, "text", text);
                tryCompare(editor, "cursorPosition", text.indexOf("ERROR"));
                verify(!revisited, "the jump briefly restored the previous selection");
            } finally {
                editor.selectedTextChanged.disconnect(track);
            }
        } finally {
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_latest_hit_opens_the_active_note_behind_task_notes() {
        const owner = AppController.activeProfileId;
        const id = AppController.newNote("Search destination");
        tc.notes.push(id);
        const text = "first result\n\nlast result";
        AppController.setNoteBody(id, text);
        AppController.setTaskLocalNotes(add("Task with private text"), "unrelated task note");
        tc.win.showOriginal("notes");
        const nv = tc.win.activeViewItem();
        const list = findChild(nv, "notes-list-pane");
        const editor = findChild(nv, "notesEditor");
        tryVerify(() => list.taskNoteCount > 0);
        list.toggleTaskNotes();
        tryVerify(() => !!list.taskCursor && !nv._noteShown);
        compare(AppController.activeNoteId, id);
        tc.win.openKnowledgeAt(owner, "note", id, 0);
        tc.win.openKnowledgeAt(owner, "note", id, 2, {column: 5, anchor: "result"});
        tryVerify(() => nv._noteShown && !list.taskScope && editor.activeFocus);
        tryCompare(editor, "cursorPosition", text.lastIndexOf("result"));
        compare(editor.text, text);
    }

    function test_saved_view_named_for_a_weekday_beats_a_partial_date() {
        const name = "Review this Friday";
        const id = AppController.saveView(name, {query: "source:jira", view: "list", sort: "due-desc"});
        verify(id.length > 0);
        try {
            const cmd = openWith(">" + name);
            tryVerify(() => cmd._matches.length > 0);
            compare(cmd._matches[0].commandId, "savedview:" + id);
            keyClick(Qt.Key_Return);
            tryCompare(AppController, "currentView", "list");
            tryCompare(tc.win, "searchText", "source:jira");
        } finally {
            tc.win.resetTaskFilter();
            AppController.deleteSavedView(id);
        }
    }

    function test_find_a_late_error_in_an_unsectioned_log() {
        const id = AppController.newNote("service capture");
        tc.notes.push(id);
        AppController.setNoteBody(id, "# service capture\n\n" + ("INFO " + "x".repeat(275) + "\n").repeat(514)
                                  + "ERROR deadlinegarnetxqv расчёт");
        verify(AppController.searchFullText("deadlinegarnetxqv расчет").some(x => x.noteId === id));
        const cmd = openWith("deadlinegarnetxqv");
        tryVerify(function () { return cmd._matches.some(m => m.action === "searchNotes"); }, 1000);
        compare(cmd._matches[0].noteId, id);
        compare(cmd._matches[0].matchLine, 516);
        const hit = cmd._filterAndScore("deadlinegarnetxqv").find(m => m.noteId === id);
        verify(hit && hit._snippet.includes("ERROR") && hit._snippet.length < 256);
        cmd.close();
    }

    function test_search_an_error_goes_to_the_exact_task_and_line_in_its_profile() {
        const home = AppController.activeProfileId;
        const other = AppController.createProfile("Support 02", "");
        verify(other.length > 0);
        let doc;
        try {
            AppController.activeProfileId = other;
            const d = AppController.newTaskDraft("todo");
            d._isNew = true;
            d.title = "Incident notes";
            d.desc = "request sample\n".repeat(145) + "wrapped ".repeat(120) + "zqvretrycode p0";
            verify(AppController.saveTask(d));
            AppController.activeProfileId = home;
            const cmd = openWith("было: zqvretrycode p0");
            verify(cmd.memoryMode);
            compare(cmd.chips.length, 0);
            compare(cmd._parse.query, "");
            tryVerify(() => !cmd.memoryBusy && cmd._matches.length > 0 && cmd._matches.every(e => e.kind === "seen"));
            const entry = cmd._selectedEntry;
            compare(entry.hit.id, d.id);
            compare(entry.hit.profileId, other);
            compare(entry.line, 145);
            compare(entry.hit.column, 960);
            verify(entry.hit.basis && entry.sub.includes(entry.hit.basis));
            keyClick(Qt.Key_Return);
            tryCompare(AppController, "activeProfileId", other);
            tryVerify(() => tc.win._taskOpen);
            doc = findChild(tc.win.contentItem, "task-doc");
            tryCompare(doc, "taskId", d.id);
            const body = findChild(doc, "task-doc-body");
            tryCompare(body.editor, "cursorPosition", d.desc.indexOf("zqv"));
            const scroll = findChild(doc, "task-doc-scroll");
            // Formatting a long wrapped line can increase the editor height
            // after the initial jump. A non-zero scroll is not sufficient.
            const matchVisible = function () {
                const rect = body.editor.cursorRectangle;
                const y = body.editor.mapToItem(scroll, 0, rect.y).y;
                return y >= -1 && y + rect.height <= scroll.height + 1;
            };
            waitForRendering(body);
            tryVerify(matchVisible, 3000, "the search match must be visible after rich layout");
            verify(doc.scrollPos() > 0);
            compare(AppController.taskById(d.id).desc, d.desc);
        } finally {
            if (doc && doc.opened) doc.close();
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_missing_error_does_not_create_or_save_a_task_query() {
        const cmd = openWith("seen qzxnopriorentry");
        verify(cmd.memoryMode);
        tryVerify(() => !cmd.memoryBusy);
        compare(cmd._matches.length, 0);
        compare(cmd._parse.query, "");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_S, Qt.ControlModifier);
        verify(cmd.opened);
        cmd.close();
    }

    function test_memory_search_uses_all_pages_and_drops_the_old_request() {
        const query = "zzmemorypagemarker";
        for (let i = 0; i < 23; ++i) {
            const id = AppController.newNote("Incident probe " + i);
            tc.notes.push(id);
            AppController.setNoteBody(id, "Intro\n" + query + " " + i);
        }
        const cmd = openWith("seen " + query);
        tryCompare(cmd, "memoryTotal", 23);
        compare(cmd._matches.filter(entry => entry.kind === "seen").length, cmd.memoryPageSize);
        keyClick(Qt.Key_PageDown, Qt.ControlModifier);
        tryCompare(cmd, "memoryOffset", cmd.memoryPageSize);
        compare(cmd._matches.filter(entry => entry.kind === "seen").length, 3);
        keyClick(Qt.Key_PageUp, Qt.ControlModifier);
        tryCompare(cmd, "memoryOffset", 0);
        cmd.openWith("seen " + query);
        cmd.openWith("seen qzxuniquemissing");
        tryVerify(() => !cmd.memoryBusy);
        compare(cmd.memoryTotal, 0);
        compare(cmd._matches.length, 0);
        cmd.close();
    }

    function test_search_and_switching_profiles_preserve_unrelated_docs_drafts() {
        const owner = AppController.activeProfileId;
        const other = AppController.createProfile("Docs target", "");
        verify(!!other);
        AppController.activeProfileId = owner;
        const dest = AppController.newDocPage("Destination");
        const previous = AppController.newDocPage("Previous");
        let docs;
        try {
            tc.win.showOriginal("docs");
            tryVerify(() => !!tc.win.activeViewItem()?.startPage);
            docs = tc.win.activeViewItem();
            docs.openPage(previous);
            docs.startPage("", false);
            const title = findChild(docs, "docs-page-name");
            tryVerify(() => title.visible);
            title.text = "In progress";
            verify(docs.pageDirty);
            tc.win.routeProfile(other, null);
            tryCompare(AppController, "activeProfileId", other);
            verify(docs.docsDirty && !docs.pageDirty);
            const note = AppController.newNote("For the other profile");
            tc.win.openKnowledgeAt(other, "note", note, -1);
            tryCompare(AppController, "currentView", "notes");
            verify(docs.docsDirty);
            tc.win.routeProfile(owner, () => tc.win.showOriginal("docs"));
            tryCompare(AppController, "activeProfileId", owner);
            tryVerify(() => title.visible);
            compare(title.text, "In progress");

            tc.win.openKnowledgeAt(owner, "docPage", dest, -1);
            const ask = findChild(docs, "docs-page-discard");
            tryCompare(ask, "opened", true);
            compare(AppController.activeDocPageId, previous);
            keyClick(Qt.Key_Escape);
            tryCompare(ask, "visible", false);
            compare(title.text, "In progress");
            tc.win.openKnowledgeAt(owner, "docPage", dest, -1);
            tryCompare(ask, "opened", true);
            mouseClick(findChild(ask, "draft-discard"));
            tryCompare(AppController, "activeDocPageId", dest);
            tryCompare(docs, "pageId", dest);
            verify(!docs.docsDirty);
        } finally {
            AppController.activeProfileId = owner;
            if (docs && docs.pageDirty) docs._pagePending = false;
            AppController.deleteDocPage(previous);
            AppController.deleteDocPage(dest);
            AppController.deleteProfile(other);
        }
    }

    function test_profile_switch_is_cancelable_while_the_screen_layout_is_dirty() {
        const home = AppController.activeProfileId;
        const other = AppController.createProfile("Studio target", "");
        verify(other.length > 0);
        AppController.activeProfileId = home;
        let switched = false;
        try {
            AppController.currentView = "today";
            Workspace.enterEdit();
            verify(Workspace.editMode);
            Workspace.addWidget("__today__", "clock", {}, 0.25, 140);
            verify(Workspace.dirty);
            tc.win.routeProfile(other, () => { switched = true; });
            tryVerify(() => Array.from(tc.win.contentData).some(p => p && p.objectName === "layout-exit-dialog" && p.opened));
            keyClick(Qt.Key_Escape);
            tryVerify(() => !Array.from(tc.win.contentData).some(p => p && p.objectName === "layout-exit-dialog" && p.visible));
            compare(AppController.activeProfileId, home);
            verify(!switched);
            verify(Workspace.dirty);
        } finally {
            if (Workspace.editMode) Workspace.cancelDraft();
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    // A4-8: a word only in a note's body offers the notes search, not a task.
    function test_a_word_only_in_notes_offers_the_notes_search() {
        const id = AppController.newNote("b4 palette note");
        tc.notes.push(id);
        AppController.setNoteBody(id, "# b4 palette note\n\nselect zqvbodyword from t");
        const cmd = openWith("zqvbodyword");
        tryVerify(function () { return cmd._matches.some(m => m.action === "searchNotes"); }, 1000,
                  JSON.stringify(cmd._matches.map(m => m.label)));
        compare(cmd._matches[0].noteId, id, "Enter goes directly to the matching note");
        keyClick(Qt.Key_Return);
        tryCompare(cmd, "opened", false);
        tryCompare(AppController, "currentView", "notes");
    }

    // A4-20: "gjxbybnm" is "починить" typed in the English layout.
    function test_the_other_layout_is_tried_before_a_task_is_offered() {
        add("починить кран b4");
        const cmd = openWith("gjxbybnm");
        tryVerify(function () { return cmd._matches.some(m => m.kind === "task" && m.label.indexOf("починить") >= 0); }, 1000,
                  JSON.stringify(cmd._matches.map(m => m.label)));
        verify(headers(cmd).some(h => h.indexOf("починить") >= 0), JSON.stringify(headers(cmd)));
        compare(cmd._matches[0].kind, "task");
        cmd.close();
    }

    // A1-16: another profile's task sits under "From other profiles".
    function test_another_profiles_tasks_have_their_own_header() {
        const home = AppController.activeProfileId;
        const other = AppController.createProfile("B4 elsewhere", "");
        verify(other.length > 0);
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "zqvelsewhere taxes";
        AppController.saveTask(d);
        AppController.activeProfileId = home;
        const cmd = openWith("zqvelsewhere");
        tryVerify(function () { return headers(cmd).indexOf(I18n.t("cmd.group.otherProfiles")) >= 0; }, 1000,
                  JSON.stringify(headers(cmd)));
        verify(headers(cmd).indexOf(I18n.t("cmd.group.other")) < 0, "the task is not a note, doc or person");
        cmd.close();
        AppController.deleteProfile(other);
        AppController.activeProfileId = home;
    }

    // Regression of A4-8: a note found by name and the notes search share one
    // "Notes, docs, people" header.
    function test_note_by_name_and_notes_search_share_one_header() {
        const a = AppController.newNote("zqvsql cheatsheet");
        tc.notes.push(a);
        const b = AppController.newNote("b4 other note");
        tc.notes.push(b);
        AppController.setNoteBody(b, "# b4 other note\n\nrun zqvsql on prod");
        const cmd = openWith("zqvsql");
        tryVerify(function () { return cmd._matches.some(m => m.action === "searchNotes"); }, 1000,
                  JSON.stringify(cmd._rows.map(r => r.header ? "[" + r.label + "]" : (r.action || r.kind))));
        const other = headers(cmd).filter(h => h === I18n.t("cmd.group.other"));
        compare(other.length, 1, JSON.stringify(headers(cmd)));
        cmd.close();
    }

    function savedHost() {
        const find = function (it) {
            if (!it) return null;
            if (it.objectName === "saved-views-host") return it;
            const kids = it.children || [];
            for (let i = 0; i < kids.length; i++) { const r = find(kids[i]); if (r) return r; }
            return null;
        };
        return find(tc.win.contentItem);
    }
    function dropViews(before) {
        const list = AppController.savedViews;
        for (let i = 0; i < list.length; i++)
            if (before.indexOf(list[i].id) < 0) AppController.deleteSavedView(list[i].id);
    }

    // A3-15: Ctrl S from the line on the board saves what the line says,
    // stays on the board and leaves the board's filter alone — cancelled or
    // saved.
    function test_save_from_the_line_keeps_the_board_and_its_filter() {
        const before = AppController.savedViews.map(v => v.id);
        AppController.currentView = "board";
        wait(100);
        tc.win.searchText = "status:blocked p0";
        let cmd = openWith("p1 ");
        tryVerify(function () { return cmd._parse.query.length > 0; }, 1000);
        const q = cmd._parse.query;
        keyClick(Qt.Key_S, Qt.ControlModifier);
        tryCompare(cmd, "opened", false);
        const dlg = savedHost().nameDialog;
        tryCompare(dlg, "opened", true);
        compare(dlg.query, q, "the dialog says what will be saved");
        compare(tc.win.searchText, "status:blocked p0", "opening the dialog changed the filter");
        keyClick(Qt.Key_Escape);
        tryCompare(dlg, "opened", false);
        compare(tc.win.searchText, "status:blocked p0", "Esc lost the filter");
        compare(AppController.savedViews.length, before.length, "Esc saved a view");

        cmd = openWith("p1 ");
        tryVerify(function () { return cmd._parse.query.length > 0; }, 1000);
        keyClick(Qt.Key_S, Qt.ControlModifier);
        tryCompare(dlg, "opened", true);
        keyClick(Qt.Key_Return);
        tryCompare(dlg, "opened", false);
        compare(AppController.savedViews.length, before.length + 1);
        const v = AppController.savedViews[AppController.savedViews.length - 1];
        compare(v.query, q);
        compare(v.view, "board");
        compare(AppController.currentView, "board");
        compare(tc.win.searchText, "status:blocked p0", "saving replaced the filter");
        dropViews(before);
        tc.win.searchText = "";
    }

    // A6-24: the save dialog names the keys a view really gets, not Alt.
    function test_save_dialog_names_the_real_keys() {
        const dlg = savedHost().nameDialog;
        dlg.openFor("save", "x", "p0", 1);
        tryCompare(dlg, "opened", true);
        verify(dlg.fact.indexOf("Alt") < 0, dlg.fact);
        verify(dlg.fact.indexOf(AppController.shortcutText("savedView.1")) >= 0, dlg.fact);
        verify(dlg.fact.indexOf(AppController.shortcutText("savedView.1.alt")) >= 0, dlg.fact);
        dlg.close();
        tryCompare(dlg, "opened", false);
    }

    // A6-24: a view's key on a view whose filters were changed since brings
    // it back; only on the view as it was does it turn it off.
    function test_view_key_restores_a_changed_view() {
        const before = AppController.savedViews.map(v => v.id);
        AppController.currentView = "list";
        wait(100);
        const host = savedHost();
        const id = AppController.saveView("b4 key view", { query: "is:open priority:p0", priorities: [], sort: "manual",
                                                           archived: false, showDone: false, view: "list" });
        verify(id.length > 0);
        const n = AppController.savedViews.map(v => v.id).indexOf(id) + 1;
        verify(host.apply(id));
        compare(tc.win.searchText, "is:open priority:p0");
        tc.win.searchText = "is:open";
        verify(host.modified);
        host.applyAt(n);
        compare(tc.win.searchText, "is:open priority:p0", "the key cleared a changed view instead of restoring it");
        compare(host.activeId, id);
        host.applyAt(n);
        compare(host.activeId, "", "pressed again on the view as it is, it turns off");
        dropViews(before);
        tc.win.searchText = "";
    }
}
