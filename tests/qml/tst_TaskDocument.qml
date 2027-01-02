// The task as a document (APP-265): edited from the keyboard, saved by
// itself, Esc back; the body edited block by block where it is drawn.
import QtQuick
import QtQuick.Controls.Basic
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskDocument"
    when: windowShown
    visible: true
    width: 1100
    height: 760

    Item { id: host; anchors.fill: parent }
    property var made: []
    function cleanup() {
        for (const id of tc.made) AppController.deleteTask(id);
        tc.made = [];
        AppController.clearPendingUndo();
    }
    function mkTask(title, desc) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        d.desc = desc || "";
        AppController.saveTask(d);
        tc.made.push(d.id);
        return d.id;
    }
    function make() {
        const doc = createTemporaryQmlObject('import TodoCpp; TaskDocument { anchors.fill: parent }', host);
        verify(doc !== null);
        return doc;
    }
    function typeText(s) { for (let i = 0; i < s.length; i++) keyClick(s[i]); }

    SignalSpy { id: requested; target: AppController; signalName: "openTaskRequested" }
    function test_repeat_action_confirms_one_new_local_task_and_keeps_private_content() {
        const id = mkTask("Support pass", "Store this only on the original");
        const menu = createTemporaryQmlObject("import TodoCpp; TaskMenuHost {}", host);
        menu.taskId = id;
        requested.clear();
        menu.repeatPlan();
        const overlay = tc.Overlay.overlay;
        tryVerify(() => !!findChild(overlay, "repeat-task-title"));
        const field = findChild(overlay, "repeat-task-title");
        tryCompare(field, "activeFocus", true);
        compare(field.text, "Support pass");
        const description = findChild(overlay, "repeat-task-description");
        verify(description && description.visible && !description.checked);
        field.text = "Support next";
        keyClick(Qt.Key_Return);
        tryCompare(requested, "count", 1);
        const created = requested.signalArguments[0][0];
        tc.made.push(created);
        verify(created && created !== id);
        compare(AppController.taskById(created).title, "Support next");
        compare(AppController.taskById(created).desc, "");
        compare(AppController.taskById(id).desc, "Store this only on the original");
        AppController.undo();
        verify(!AppController.taskById(created).id);
        compare(AppController.taskById(id).title, "Support pass");
    }

    function test_title_saves_by_itself() {
        const id = mkTask("doc probe");
        const doc = make();
        doc.open(id);
        verify(doc.opened);
        const title = findChild(doc, "task-doc-title");
        // A task with a title opens on the document, where its keys work
        // (d, /, i); i or a click puts the caret in the title.
        tryVerify(() => doc.activeFocus && !title.activeFocus, 1000, "the document did not get the keyboard");
        doc.focusTitle();
        tryVerify(() => title.activeFocus, 1000, "the title did not get the keyboard");
        typeText(" two");
        tryVerify(() => AppController.taskById(id).title === "doc probe two", 3000, "the title was not saved");
        doc.close();
        verify(!doc.opened);
    }

    function test_closed_card_releases_only_saved_text_and_keeps_a_fast_reopen() {
        const original = "build 42\r\nstep 2\n".repeat(75);
        const first = mkTask("release local text", original);
        const second = mkTask("second", "keep this");
        const doc = make();
        doc.open(first);
        const body = findChild(doc, "task-doc-body");
        const notes = findChild(doc, "task-doc-notes-editor");
        verify(!findChild(doc, "task-doc-tracker-body"));
        verify(!findChild(doc, "task-doc-desc-editor-body"));
        notes.focusEditor();
        tryVerify(() => notes.editor.activeFocus);
        typeText("preserve me");
        notes.releaseSavedText();
        compare(notes.editor.text, "preserve me", "a pending keystroke must survive");
        doc.close();
        tryCompare(body, "savedText", "");
        tryCompare(notes, "savedText", "");
        compare(body.editor.length, 0);
        compare(notes.source.length, 0);
        verify(!notes.editor.canUndo && !notes.source.canUndo);
        compare(AppController.taskLocalNotes(first), "preserve me");
        doc.open(first);
        compare(body.rawText, original);
        compare(notes.editor.text, "preserve me");
        doc.close();
        doc.open(second);
        waitForRendering(doc, 500);
        compare(body.rawText, "keep this");
        compare(notes.editor.length, 0);
        doc.close();
    }

    function test_live_debug_entry_preserves_both_sides_of_the_next_keystroke() {
        const id = mkTask("debug race", "in flight");
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        const field = body.editor;
        tryVerify(() => field.activeFocus);
        field.cursorPosition = field.length;
        typeText(" before");
        verify(AppController.appendTaskDebugLog(id, "server replied"));
        compare(field.cursorPosition, "in flight before".length);
        typeText(" after");
        tryVerify(() => String(AppController.taskById(id).desc).includes("in flight before after"), 2200);
        const saved = AppController.taskById(id).desc;
        compare(saved.split("server replied").length, 2);
        verify(saved.startsWith("in flight before after\n\n## Debug Log"));
        compare(field.text, saved);
        doc.close();
        doc.open(id);
        compare(field.text, saved);
        doc.close();
    }

    function test_live_debug_entry_reanchors_a_selection_after_an_existing_log_section() {
        const original = "## Debug Log\r\nprior evidence\r\n\r\n## Next\r\nLeave\u00a0this alone";
        const id = mkTask("debug before selection", original);
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        const field = body.editor;
        tryVerify(() => field.activeFocus);
        field.select(field.text.indexOf("alone"), field.length);
        compare(field.selectedText, "alone");
        verify(AppController.appendTaskDebugLog(id, "worker finished"));
        compare(field.selectedText, "alone");
        verify(field.activeFocus);
        typeText("intact");
        doc.flush();
        const saved = AppController.taskById(id).desc;
        compare(saved.split("worker finished").length, 2);
        verify(saved.indexOf("worker finished") < saved.indexOf("## Next"));
        verify(saved.endsWith("## Next\r\nLeave\u00a0this intact"), JSON.stringify(saved));
        doc.close();
    }

    function test_concurrent_local_body_updates_keep_a_separate_exact_draft() {
        const id = mkTask("two writers", "one");
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        tryVerify(() => body.editor.activeFocus);
        typeText(" two");
        const prior = AppController.activeNoteId;
        const notes = AppController.recentNoteIds();
        const other = AppController.taskById(id);
        other._originalId = id;
        other.desc = "three";
        verify(AppController.saveTask(other));
        doc.flush();
        compare(AppController.taskById(id).desc, "three");
        const copies = AppController.recentNoteIds().filter(note => notes.indexOf(note) < 0);
        compare(copies.length, 1);
        try {
            compare(AppController.noteBody(copies[0]), "one two");
            compare(AppController.activeNoteId, prior);
            compare(body.editor.text, "three");
            verify(doc._recoveredNote.length > 0);
            doc.flush();
            doc.close();
            compare(AppController.recentNoteIds().filter(note => notes.indexOf(note) < 0).length, 1);
        } finally {
            AppController.deleteNote(copies[0]);
        }
    }

    function test_body_is_edited_where_it_is_drawn() {
        const id = mkTask("body probe", "first line\n\n- [ ] item");
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        const field = findChild(body, "md-block-field");
        tryVerify(() => field.visible && field.activeFocus, 1000, "no block open for editing");
        // The whole text opens, not a block of it (0.8.2).
        compare(field.text, "first line\n\n- [ ] item");
        // It opens with the caret at the end of the text (dogfood 2026-10-16).
        compare(field.cursorPosition, field.length);
        keyClick(Qt.Key_Home, Qt.ControlModifier);
        keyClick(Qt.Key_End);
        typeText(" more");
        doc.flush();
        compare(AppController.taskById(id).desc, "first line more\n\n- [ ] item");
        // First Esc leaves the text, the second the document. The text stays
        // drawn in place (rich, APP-313): the field is there, without the keyboard.
        keyClick(Qt.Key_Escape);
        verify(!field.activeFocus);
        verify(body.documentFocused);
        verify(doc.opened);
    }

    // One click on the drawn text opens all of it for typing: the row's
    // read-only text took the press and nothing opened (0.8.2).
    function test_a_click_on_the_text_opens_it() {
        const id = mkTask("click probe", "first line here\n\nsecond para");
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-body");
        const field = findChild(body, "md-block-field");
        waitForRendering(doc);
        const p = body.mapToItem(doc, 40, 20);
        mouseClick(doc, p.x, p.y);
        tryVerify(() => field.visible && field.activeFocus, 1000, "the click did not open the text");
        compare(field.text, "first line here\n\nsecond para");
    }

    function test_click_below_steps_writes_a_personal_note_and_keeps_description() {
        const original = "Do not change this description";
        const id = mkTask("local ticket", original);
        AppController.setTaskChecklistText(id, "- [x] implement\n- [ ] test");
        const doc = make();
        doc.open(id);
        const description = findChild(doc, "task-doc-body");
        const notes = findChild(doc, "task-doc-notes-editor");
        const steps = findChild(doc, "task-doc-personal-steps");
        const field = notes.editor;
        tryVerify(() => steps.visible && notes.visible && field.visible && field.width > 0);
        verify(findChild(doc, "task-doc-mynotes-head").visible);
        compare(field.placeholderText, I18n.t("taskdoc.notesPh"));
        // The text field can have a width before the column has laid
        // out the newly populated checklist. Check the rendered card.
        waitForPolish(steps.parent);
        waitForRendering(doc, 350);
        tryVerify(() => description.height > 0 && steps.height > 0 && notes.height > 0
                  && description.mapToItem(steps, 0, description.height).y <= 1
                  && steps.mapToItem(notes, 0, steps.height).y <= 1);
        wait(Theme.durMove + 100);
        mouseClick(field, 12, Math.floor(field.height / 2));
        tryCompare(field, "activeFocus", true);
        typeText("first note");
        keyClick(Qt.Key_Return);
        typeText("second line");
        tryVerify(() => AppController.taskLocalNotes(id) === "first note\nsecond line", 3000);
        compare(AppController.taskById(id).desc, original);
        compare(AppController.unfinishedSteps(id), 1);
        doc.close();
        doc.open(id);
        compare(field.text, "first note\nsecond line");
        compare(description.editor.text, original);
        waitForPolish(steps.parent);
        waitForRendering(notes, 350);
        mouseClick(notes, 70, notes.height - 4);
        tryCompare(field, "activeFocus", true);
        compare(field.cursorPosition, field.length);
        typeText(" updated");
        keyClick(Qt.Key_Escape);
        verify(doc.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(doc, "opened", false);
        compare(AppController.taskLocalNotes(id), "first note\nsecond line updated");
        compare(AppController.taskById(id).desc, original);
    }

    function test_description_and_notes_are_separate_tab_stops_and_flush_together() {
        const id = mkTask("two fields");
        const next = mkTask("another card");
        const doc = make();
        doc.open(id);
        const description = findChild(doc, "task-doc-body");
        const notes = findChild(doc, "task-doc-notes-editor");
        compare(description.editor.placeholderText, I18n.t("taskdoc.edit.descPh"));
        description.focusEditor();
        tryCompare(description.editor, "activeFocus", true);
        typeText("work");
        keyClick(Qt.Key_Tab);
        tryCompare(notes.editor, "activeFocus", true);
        keyClick(Qt.Key_Backtab, Qt.ShiftModifier);
        tryCompare(description.editor, "activeFocus", true);
        doc.focusPersonalNote();
        tryCompare(notes.editor, "activeFocus", true);
        typeText("private");
        doc.open(next);
        compare(notes.editor.text, "");
        compare(description.editor.text, "");
        compare(AppController.taskById(id).desc, "work");
        compare(AppController.taskLocalNotes(id), "private");
        verify(doc.stepCard(-1));
        compare(notes.editor.text, "private");
        compare(description.editor.text, "work");
        doc.focusPersonalNote();
        keyClick(Qt.Key_A, Qt.ControlModifier);
        keyClick(Qt.Key_Backspace);
        doc.close();
        compare(AppController.taskLocalNotes(id), "");
        compare(AppController.taskById(id).desc, "work");
        compare(AppController.taskLocalNotes(next), "");
    }

    function test_concurrent_note_change_recovers_only_the_conflict() {
        const id = mkTask("concurrent", "start");
        const doc = make();
        doc.open(id);
        const prior = AppController.recentNoteIds();
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        typeText(" changed");
        doc.focusPersonalNote();
        typeText("my edit");
        AppController.setTaskLocalNotes(id, "other edit");
        doc.flush();
        const copies = AppController.recentNoteIds().filter(note => prior.indexOf(note) < 0);
        try {
            compare(AppController.taskById(id).desc, "start changed");
            compare(AppController.taskLocalNotes(id), "other edit");
            compare(copies.length, 1);
            compare(AppController.noteBody(copies[0]), "my edit");
            compare(findChild(doc, "task-doc-notes-editor").editor.text, "other edit");
        } finally {
            doc.close();
            for (const copy of copies) AppController.deleteNote(copy);
        }
    }

    function test_task_notes_survive_live_log_entries_and_keep_their_own_undo() {
        const id = mkTask("log and note", "debug");
        const doc = make();
        doc.open(id);
        doc.focusPersonalNote();
        const field = findChild(doc, "task-doc-notes-editor").editor;
        tryCompare(field, "activeFocus", true);
        typeText("context");
        verify(AppController.appendTaskDebugLog(id, "console output"));
        verify(field.activeFocus);
        compare(field.text, "context");
        typeText(" more");
        doc.flush();
        compare(AppController.taskLocalNotes(id), "context more");
        const log = AppController.taskById(id).desc;
        verify(log.includes("console output"));
        keyClick(Qt.Key_Escape);
        doc.undo();
        doc.flush();
        compare(AppController.taskLocalNotes(id), "context");
        compare(AppController.taskById(id).desc, log);
        doc.close();
    }

    function test_multiline_note_paste_keeps_surrounding_text_caret_and_undo() {
        const id = mkTask("replace the selection", "separate description");
        const doc = make();
        doc.open(id);
        doc.focusPersonalNote();
        const field = findChild(doc, "task-doc-notes-editor").editor;
        tryCompare(field, "activeFocus", true);
        const before = "start|", after = "|end";
        const original = before + "old" + after;
        field.insert(0, original);
        field.select(before.length, before.length + 3);
        const lines = "данные Δ\r\nnext sample\r\n".repeat(256);
        const inserted = lines.replace(/\r\n/g, "\n");
        AppController.copyToClipboard(lines);
        keyClick(Qt.Key_V, Qt.ControlModifier);
        compare(field.text, before + inserted + after);
        compare(field.cursorPosition, before.length + inserted.length);
        keyClick("x");
        compare(field.text, before + inserted + "x" + after);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        compare(field.text, before + inserted + after);
        keyClick(Qt.Key_Z, Qt.ControlModifier);
        compare(field.text, original);
        keyClick(Qt.Key_Z, Qt.ControlModifier | Qt.ShiftModifier);
        compare(field.text, before + inserted + after);
        doc.flush();
        compare(AppController.taskLocalNotes(id), before + inserted + after);
        compare(AppController.taskById(id).desc, "separate description");
        doc.close();
    }

    function test_task_scroll_tracks_markup_in_nested_note() {
        const id = mkTask("shared scroll", "a paragraph above the note\n".repeat(12));
        const doc = make();
        doc.open(id);
        doc.focusPersonalNote();
        const pane = findChild(doc, "task-doc-notes-editor");
        const field = pane.editor;
        const live = findChild(pane, "md-live-preview");
        const scroll = findChild(doc, "task-doc-scroll");
        tryCompare(field, "activeFocus", true);
        const row = "- [ ] verify `value`\n";
        const text = row.repeat(450);
        AppController.copyToClipboard(text);
        keyClick(Qt.Key_V, Qt.ControlModifier);
        tryVerify(() => scroll.contentHeight > 10 * scroll.height && live.decorations.length > 0);
        verify(!pane.clip && scroll.clip);
        verify(live._winHeight < pane.height / 2);
        for (const i of [449, 220, 0, 360, 12]) {
            const at = i * row.length;
            field.cursorPosition = at;
            const y = field.mapToItem(scroll.contentItem, 0, field.positionToRectangle(at).y).y;
            scroll.contentY = Math.max(0, Math.min(y - scroll.height / 2, scroll.contentHeight - scroll.height));
            tryVerify(() => live.decorations.some(d => d.kind === "task" && d.start === at),
                      3000, "missing checkbox on row " + i);
            verify(live.decorations.length < 230, "offscreen rows created markup");
        }
        compare(field.text, text);
        doc.close();
        compare(AppController.taskLocalNotes(id), text);
    }

    function test_empty_properties_are_not_shown() {
        const id = mkTask("chips probe");
        const doc = make();
        doc.open(id);
        verify(!findChild(doc, "task-doc-due").visible, "an empty due date was shown");
        verify(!findChild(doc, "task-doc-estimate").visible);
        verify(!findChild(doc, "te-waiting").visible);
        verify(findChild(doc, "task-doc-add").visible, "no + property");
        verify(findChild(doc, "task-doc-status").visible);
    }

    function test_request_a_reply_from_the_properties_menu_and_dismiss_without_changes_data() {
        return [{tag: "animated", reduced: false}, {tag: "reduced motion", reduced: true}];
    }
    function test_request_a_reply_from_the_properties_menu_and_dismiss_without_changes(row) {
        const original = AppController.appSettingsJson;
        const settings = JSON.parse(original || "{}");
        settings.appearance = Object.assign({}, settings.appearance, {reducedMotion: row.reduced});
        try {
            AppController.appSettingsJson = JSON.stringify(settings);
            checkReplyMenu();
        } finally {
            AppController.appSettingsJson = original;
        }
    }

    function checkReplyMenu() {
        const id = mkTask("reply probe");
        const doc = make();
        doc.open(id);
        const add = findChild(doc, "task-doc-add");
        // The Flow has valid implicit sizes before its first frame, while
        // the chips are still at their unlaid-out positions. In reduced
        // motion opacity is already 1, so it cannot be a layout barrier.
        waitForRendering(doc, 1000);
        tryCompare(doc, "opacity", 1);
        tryVerify(() => add.visible && add.enabled && add.width > 0 && add.height > 0);
        const clicked = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "clicked" }', host);
        clicked.target = add;
        mouseClick(add);
        tryCompare(clicked, "count", 1, 2000, "Add property did not receive the click");
        const menu = findChild(doc, "task-doc-add-menu");
        tryVerify(() => menu.opened);
        const entry = findChild(menu, "task-doc-add-waiting");
        verify(!!entry);
        tryVerify(() => entry.visible && entry.enabled && entry.width > 0 && entry.height > 0);
        // A zero-duration popup can be open before its list has positioned
        // the delegates. Click the real row after it has painted.
        waitForRendering(entry, 1000);
        const activated = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "triggered" }', host);
        activated.target = entry;
        mouseClick(entry);
        tryCompare(activated, "count", 1);
        tryVerify(() => !menu.visible);
        // The picker is created on the next event turn, after the menu closes.
        tryVerify(() => !!findChild(doc, "te-waiting-picker")?.opened);
        const picker = findChild(doc, "te-waiting-picker");
        compare(picker.target, id);
        compare(picker.owner, AppController.activeProfileId);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !picker.visible);
        verify(doc.opened);
        verify(!findChild(doc, "te-waiting").visible);
        verify(!AppController.waitingOn[id]);
    }

    function test_a_deleted_task_closes_the_document() {
        const id = mkTask("gone probe");
        const doc = make();
        doc.open(id);
        AppController.deleteTask(id);
        tryVerify(() => !doc.opened, 1000, "the document stayed on a deleted task");
    }

    function test_deleted_task_check_does_not_close_the_next_document() {
        const old = mkTask("gone before the next event");
        const next = mkTask("keep this one open");
        const doc = make();
        doc.open(old);
        AppController.deleteTask(old);
        // The missing-row check is deferred across model resets.
        doc.open(next);
        waitForRendering(doc);
        compare(doc.taskId, next);
        verify(doc.opened);
        compare(doc.task.title, "keep this one open");
    }

    function test_slash_offers_blocks() {
        const id = mkTask("slash probe");
        const doc = make();
        doc.open(id);
        const body = findChild(doc, "task-doc-body");
        body.focusEditor();
        const field = findChild(body, "md-block-field");
        tryVerify(() => field.activeFocus, 1000);
        keyClick(Qt.Key_Slash);
        const menu = findChild(body, "md-slash-menu");
        tryVerify(() => menu.opened, 1000, "/ did not open the insert menu");
        menu.itemAt(0).triggered();
        compare(field.text, "- [ ] ");
    }

    // IDIOT-DOC-15: an emptied title is not "Saved", the stored one stays and
    // comes back when the field is left.
    function test_an_empty_title_is_not_saved() {
        const id = mkTask("keep me");
        const doc = make();
        doc.open(id);
        const title = findChild(doc, "task-doc-title");
        doc.focusTitle();
        tryVerify(() => title.activeFocus);
        title.text = "  ";
        wait(800);
        compare(AppController.taskById(id).title, "keep me");
        const saved = findChild(doc, "task-doc-saved");
        compare(saved.text, I18n.t("taskdoc.needsTitle"));
        findChild(doc, "task-doc-body").focusEditor();
        tryVerify(() => !title.activeFocus);
        tryCompare(title, "text", "keep me");
        doc.close();
    }

    // IDIOT-DOC-17: undo in the document never takes back the step that made
    // the open task.
    function test_undo_in_the_document_keeps_the_task() {
        AppController.clearPendingUndo();
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "undo probe";
        AppController.saveTask(d);
        tc.made.push(d.id);
        verify(AppController.undoWouldRemoveTask(d.id));
        const doc = make();
        doc.open(d.id);
        doc.undo();
        compare(AppController.taskById(d.id).id, d.id, "undo in the document deleted the open task");
        verify(doc.opened);
        doc.close();
    }
}
