// Editing a ticket's content from the task (owner item 16, Checklist
// sheet), on the document alone with a stand-in for the controller's edit
// calls: writes off is today's read-only look and one quiet hint; a
// switched-off tracker says so; writes on, "Править e" opens the
// description in an editor (Ctrl+Enter previews, Esc leaves with nothing
// sent), a checklist chip opens the project's statuses (s, digits), an
// item's text and a new item require confirmation, the title comes back
// on Esc, the due date and the assignee have chips of their own, and a
// conflict shows both versions with the right buttons.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TrackerEditUi"
    when: windowShown
    visible: true
    width: 1400
    height: 900

    Item { id: host; width: 1400; height: 900 }

    // The controller's edit half, as TaskDocument calls it.
    QtObject {
        id: api
        property var disabledTrackers: []
        property var appSettings: ({integrations:{jira:{connected:true}}})
        property var pausedFeatures: []
        property bool can: false
        property bool writeOn: false
        property var calls: []
        signal trackerEditFinished(string taskId, string field, string outcome, string message, var detail)
        signal trackerAssigneesFound(string taskId, string query, var users, string error)
        function canEditTrackerContent(id) { return api.can && api.writeOn && api.disabledTrackers.indexOf("jira") < 0; }
        function trackerCanEditContent(p) { return p === "jira"; }
        function trackerContentWriteEnabled(p) { return api.writeOn; }
        function trackerDescriptionSource(id) { return "Source **text** of the ticket"; }
        function smartChecklistStatuses(id) {
            return [{ name: "To Do", category: "open", builtin: true },
                    { name: "In Progress", category: "in-progress", builtin: true },
                    { name: "IN QA", category: "in-progress", builtin: false },
                    { name: "Done", category: "done", builtin: true }];
        }
        function _call(c) { api.calls = api.calls.concat([c]); }
        function editTrackerDescription(id, text) { api._call({ fn: "description", id: id, text: text }); }
        function editTrackerField(id, field, value) { api._call({ fn: "field", id: id, field: field, value: value }); }
        function setTrackerChecklistItemStatus(id, index, name) { api._call({ fn: "status", id: id, index: index, name: name }); }
        function setTrackerChecklistItemText(id, index, text) { api._call({ fn: "text", id: id, index: index, text: text }); }
        function addTrackerChecklistItem(id, text) { api._call({ fn: "add", id: id, text: text }); }
        function overwriteTrackerEdit(id, field) { api._call({ fn: "overwrite", id: id, field: field }); }
        function discardTrackerEdit(id, field) { api._call({ fn: "discard", id: id, field: field }); }
        function searchTrackerAssignees(id, q) { api._call({ fn: "search", id: id, query: q }); }
    }

    property string homeProfile: ""
    property var imported: []
    property string savedSettings: ""

    function initTestCase() { tc.savedSettings = AppController.appSettingsJson; }
    function init() {
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        delete s.taskBlocksFolded;
        delete s.taskDocColumns;
        AppController.appSettingsJson = JSON.stringify(s);
        api.disabledTrackers = [];
        api.can = false;
        api.writeOn = false;
        api.calls = [];
    }
    function cleanup() {
        if (tc.imported.length > 0) {
            AppController.activeProfileId = tc.homeProfile;
            for (const p of tc.imported) AppController.deleteProfile(p);
            tc.imported = [];
        }
        AppController.clearPendingUndo();
    }
    function cleanupTestCase() { AppController.appSettingsJson = tc.savedSettings; }

    function find(root, pred) {
        if (!root) return null;
        if (pred(root)) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) { const r = find(kids[i], pred); if (r) return r; }
        return null;
    }
    function byName(name, root) { return find(root, function (it) { return it.objectName === name; }); }
    function shown(name, root) { const it = byName(name, root); return !!it && it.visible; }
    // A Jira ticket with a description and a checklist whose first line is
    // a header (so the items' indices start at 1).
    function ticket(tag) {
        if (tc.imported.length === 0) tc.homeProfile = AppController.activeProfileId;
        const cl = [{ text: "Group", state: "header" },
                    { text: "First item", state: "todo" },
                    { text: "Second item", state: "progress" },
                    { text: "Third item", state: "done" }];
        AppController.importProfileFromJson(JSON.stringify({ profile: {
            id: "edit-" + tag, name: "Edit " + tag, color: "#5cc2dd",
            statuses: [{ id: "todo", name: "To Do", color: "#888888" }, { id: "done", name: "Done", color: "#888888" }],
            tasks: [{ id: "TE-1", title: "edit " + tag, status: "todo", priority: "P2", desc: "The ticket's text.",
                      externalId: "EDT-1", externalProvider: "jira",
                      externalUrl: "https://jira.example.invalid/browse/EDT-1",
                      externalMeta: { remoteDetails: { smartChecklist: cl } } }] } }), true);
        tc.imported.push(AppController.activeProfileId);
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++)
            if (m.data(m.index(i, 0), m.roleOf("title")) === "edit " + tag) return m.data(m.index(i, 0), m.roleOf("id"));
        fail("the ticket was not imported");
        return "";
    }
    function mkDoc(id) {
        const d = createTemporaryQmlObject('import TodoCpp; TaskDocument { anchors.fill: parent }', host);
        verify(d !== null);
        d.windowWidth = 1600 * Theme.scale;
        d.trackerApi = api;
        d.open(id);
        tryCompare(d, "opened", true);
        // The panel's slide in, done: a click lands where the button is.
        wait(Theme.durMove + 100);
        return d;
    }
    function callsOf(fn) { return api.calls.filter(c => c.fn === fn); }
    function confirm(d, field, fn, before = 0) {
        const dialog = d.trackerConfirmation;
        tryCompare(dialog, "opened", true);
        compare(callsOf(fn).length, before, "sent before confirmation");
        compare(dialog.plan.field, field);
        compare(dialog.target.url, "https://jira.example.invalid/browse/EDT-1");
        const button = byName("task-doc-confirm-send", dialog.contentItem);
        verify(button && button.enabled);
        button.clicked();
        tryCompare(dialog, "visible", false);
        compare(callsOf(fn).length, before + 1, "did not send exactly once");
    }

    // ── writes off: today's look, one hint ──

    function test_writes_off_has_no_edit_controls() {
        const id = ticket("off");
        const d = mkDoc(id);
        verify(!d._canEdit);
        verify(shown("task-doc-tracker-why", d), "the read-only mark is gone");
        verify(!shown("task-doc-desc-edit", d), "an edit button with writes off");
        verify(!shown("task-doc-tracker-due", d));
        verify(!shown("task-doc-tracker-assignee", d));
        byName("task-doc-tracker-due", d).clicked();
        byName("task-doc-tracker-assignee", d).clicked();
        verify(!d.trackerDuePicker && !d.assigneePicker);
        verify(!shown("smart-cl-add", d), "+ item with writes off");
        const chip = byName("smart-cl-state-1", d);
        verify(chip.text.indexOf("▾") < 0, "a chip with a caret: " + chip.text);
        byName("smart-cl-item-1", d).forceActiveFocus();
        verify(!byName("checklist-status-caret", byName("smart-cl-chip-1", d)).visible, "a caret with writes off");
        const note = byName("task-doc-edit-note", d);
        verify(note.visible);
        compare(note.text, I18n.t("taskdoc.edit.hint"));
        // e and a do nothing; the title saves as a local title, as before.
        d.focusDocument();
        keyClick(Qt.Key_E);
        keyClick(Qt.Key_A);
        verify(!d.descEditing);
        verify(!byName("task-doc-desc-editor", d).visible);
        compare(api.calls.length, 0);
        d.destroy();
    }

    function test_switched_off_tracker_says_so() {
        const id = ticket("disabled");
        api.writeOn = true;
        api.can = true;
        api.disabledTrackers = ["jira"];
        const d = mkDoc(id);
        verify(d._trackerOff);
        verify(!d._canEdit);
        verify(shown("task-doc-tracker-off", d), "no word that Jira is off");
        compare(byName("task-doc-tracker-off", d).text, I18n.t("taskdoc.edit.trackerOff").arg("Jira"));
        verify(!shown("task-doc-tracker-why", d));
        verify(!shown("task-doc-desc-edit", d));
        verify(!shown("smart-cl-add", d));
        verify(!shown("task-doc-tracker-due", d));
        // The hint to switch writing on is not this case's.
        verify(!shown("task-doc-edit-note", d));
        d.destroy();
    }

    // ── writes on ──

    function test_description_edit_and_save() {
        const id = ticket("desc");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        verify(d._canEdit);
        verify(shown("task-doc-desc-edit", d), "no «Править e»");
        verify(!shown("task-doc-tracker-why", d));
        compare(byName("task-doc-edit-note", d).text, I18n.t("taskdoc.edit.goesTo").arg("Jira"));
        d.focusDocument();
        keyClick(Qt.Key_E);
        tryCompare(d, "descEditing", true);
        verify(byName("task-doc-desc-editor", d).visible);
        const ed = byName("task-doc-desc-editor-body", d);
        compare(ed.source.text, "Source **text** of the ticket");
        verify(shown("task-doc-desc-line", d), "no «Описание · правка» over the editor");
        // Ctrl+Enter offers exactly what is in the editor.
        tryVerify(() => ed.editor.activeFocus, 1000, "the caret is not in the editor");
        ed.editor.cursorPosition = ed.editor.length;
        keyClick(Qt.Key_Exclam);
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        confirm(d, "description", "description");
        tryCompare(d, "descEditing", false);
        const sent = callsOf("description");
        compare(sent.length, 1);
        compare(sent[0].id, id);
        compare(sent[0].text, "Source **text** of the ticket!");
        compare(byName("task-doc-edit-note", d).text, I18n.t("taskdoc.edit.sending").arg("Jira"));
        // ok: a quiet word, and the draft is gone.
        api.trackerEditFinished(id, "description", "ok", "", {});
        compare(byName("task-doc-edit-note", d).text, I18n.t("taskdoc.edit.saved").arg("Jira"));
        compare(d._descDraft, "");
        d.destroy();
    }

    function test_esc_leaves_the_edit_without_saving() {
        const id = ticket("esc");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        verify(d.startDescEdit());
        const ed = byName("task-doc-desc-editor-body", d);
        tryVerify(() => ed.editor.activeFocus, 1000);
        keyClick(Qt.Key_X);
        keyClick(Qt.Key_Escape);
        tryCompare(d, "descEditing", false);
        compare(callsOf("description").length, 0, "Esc sent the description");
        verify(d.opened, "the first Esc closed the task");
        // The keyboard is back in the document: the next Esc closes it.
        tryVerify(() => d.activeFocus || (d.Window.activeFocusItem && find(d, it => it === d.Window.activeFocusItem)), 1000);
        keyClick(Qt.Key_Escape);
        tryCompare(d, "opened", false);
        // Opened again: the tracker's text, not the abandoned one.
        d.open(id);
        verify(d.startDescEdit());
        compare(byName("task-doc-desc-editor-body", d).source.text, "Source **text** of the ticket");
        // As in mkDoc(), wait for the second entrance and the editor layout
        // before aiming the mouse. The first Esc above runs without that wait.
        const cancel = byName("task-doc-desc-cancel", d);
        tryCompare(d, "opacity", 1);
        tryVerify(() => ed.editor.activeFocus && cancel.visible && cancel.enabled && cancel.width > 0);
        const point = cancel.mapToItem(host, cancel.width / 2, cancel.height / 2);
        verify(point.x > 0 && point.x < host.width && point.y > 0 && point.y < host.height);
        mouseClick(cancel);
        tryCompare(d, "descEditing", false);
        compare(callsOf("description").length, 0);
        d.destroy();
    }

    // The Vim keymap reads e as the estimate's key: the document takes it
    // only on a ticket that can be edited; anywhere else the estimate opens.
    function test_e_from_the_keymap() {
        const id = ticket("vim");
        const d = mkDoc(id);
        verify(d.claimedKeys.indexOf("task.estimate") >= 0);
        verify(!d.runClaimed("task.estimate"), "writes off took the estimate's key");
        api.can = true;
        api.writeOn = true;
        const bare = String(AppController.shortcutFor("task.estimate")).toUpperCase() === "E";
        compare(d.runClaimed("task.estimate"), bare);
        compare(d.descEditing, bare);
        d.cancelDescEdit();
        verify(!d.runClaimed("task.done"));
        d.destroy();
    }

    function test_refused_description_comes_back_in_the_editor() {
        const id = ticket("refused");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        verify(d.startDescEdit());
        mouseClick(byName("task-doc-desc-save", d));
        confirm(d, "description", "description");
        tryCompare(d, "descEditing", false);
        compare(callsOf("description").length, 1);
        api.trackerEditFinished(id, "description", "error", "Jira did not take it", { httpStatus: 500 });
        compare(byName("task-doc-edit-note", d).text, "Jira did not take it");
        verify(d.descEditing, "the typed text is gone");
        compare(byName("task-doc-desc-editor-body", d).source.text, "Source **text** of the ticket");
        // Busy and the like: said, nothing else.
        d.cancelDescEdit();
        api.trackerEditFinished(id, "title", "busy", "", {});
        compare(byName("task-doc-edit-note", d).text, I18n.t("taskdoc.edit.notSent").arg("Jira"));
        verify(!d._conflict);
        d.destroy();
    }

    function test_checklist_status_menu_digits_and_index() {
        const id = ticket("status");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const list = byName("task-doc-smart-checklist", d);
        verify(list.editable);
        compare(list.statuses.length, 4);
        // Row 0 is the header; the first item is row 1, index 1 in the list.
        // The status is a soft chip (owner pick «Мягкие чипы»), "IN QA"
        // not shouted; with the keyboard on its row a quiet ▾ says it opens.
        const chip = byName("smart-cl-state-1", d);
        verify(chip.text.length > 0 && chip.text.indexOf("▾") < 0, chip.text);
        const caret = byName("checklist-status-caret", byName("smart-cl-chip-1", d));
        verify(!caret.visible, "a caret before the keyboard is on the row");
        const row = byName("smart-cl-item-1", d);
        row.forceActiveFocus();
        verify(row.activeFocus);
        verify(caret.visible, "no ▾ on the chip of the row the keyboard is on");
        verify(!list.statusMenu);
        keyClick(Qt.Key_S);
        const menu = list.statusMenu;
        tryCompare(menu, "opened", true);
        // The digits are written in the menu and pick.
        compare(menu.count, 4);
        keyClick(Qt.Key_3);
        tryCompare(menu, "opened", false);
        confirm(d, "checklist", "status");
        const sent = callsOf("status");
        compare(sent.length, 1);
        compare(sent[0].index, 1);
        compare(sent[0].name, "IN QA");
        // A click on a chip opens it too; Esc closes it with nothing sent.
        tryVerify(() => !menu.visible, 2000);
        waitForRendering(d);
        mouseClick(byName("smart-cl-chip-button-2", d));
        tryCompare(menu, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(menu, "opened", false);
        compare(callsOf("status").length, 1);
        d.destroy();
    }

    function test_focused_comment_tracks_remote_changes_and_preserves_a_competing_edit() {
        const id = ticket("draftmerge");
        AppController.setTaskCommentDraft(id, "base");
        const d = mkDoc(id);
        const field = byName("task-doc-draft-field", d);
        field.forceActiveFocus();
        tryVerify(() => field.activeFocus);
        AppController.setTaskCommentDraft(id, "new response");
        tryCompare(field, "text", "new response");
        d.flush();
        compare(AppController.taskCommentDraft(id), "new response");
        field.text = "mine";
        AppController.setTaskCommentDraft(id, "other device");
        d.flush();
        compare(AppController.taskCommentDraft(id), "other device");
        const choice = byName("task-doc-comment-recovery", d);
        tryVerify(() => choice.visible);
        compare(choice.inputState.other, "mine");
        byName("task-doc-comment-recovery-use", d).clicked();
        tryCompare(field, "text", "mine");
        compare(AppController.taskCommentDraft(id), "mine");
        verify(!choice.visible);
        d.destroy();
    }

    function test_a_checklist_edit_cannot_target_a_reordered_row_or_another_card() {
        const id = ticket("checkorigin");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const list = byName("task-doc-smart-checklist", d);
        list.startEdit(2);
        const field = byName("smart-cl-edit-2", d);
        tryVerify(() => field.activeFocus);
        field.text = "edit of the second item";
        list.items = [list.items[0], list.items[2], list.items[1], list.items[3]];
        tryCompare(list, "editingIndex", -1);
        verify(!d.trackerConfirmation?.visible);
        compare(callsOf("text").length, 0);
        list.startEdit(1);
        tryCompare(byName("smart-cl-edit-1", d), "text", "edit of the second item");
        verify(d.handleInputBack());
        compare(list.editingIndex, -1);
        verify(!d.handleInputBack());
        list.startEdit(2);
        tryCompare(byName("smart-cl-edit-2", d), "text", "First item");
        keyClick(Qt.Key_Escape);
        list.startAdd();
        const add = byName("smart-cl-add-field", d);
        tryVerify(() => add.activeFocus);
        add.text = "only belongs to the first ticket";
        const other = AppController.newTaskDraft("todo");
        other._isNew = true;
        other.title = "another local task";
        verify(AppController.saveTask(other));
        d.openOther(other.id);
        compare(list.adding, false);
        compare(add.text, "");
        verify(!d.trackerConfirmation?.visible);
        compare(callsOf("add").length, 0);
        d.openOther(id);
        list.startAdd();
        tryCompare(add, "text", "only belongs to the first ticket");
        compare(callsOf("add").length, 0);
        d.destroy();
    }

    function test_checklist_keeps_newer_draft_when_the_older_request_finishes() {
        const id = ticket("checkreply");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const list = byName("task-doc-smart-checklist", d);
        const field = byName("smart-cl-add-field", d);
        list.startAdd();
        tryCompare(field, "activeFocus", true);
        field.text = "reviewed line";
        keyClick(Qt.Key_Enter);
        confirm(d, "checklist", "add");
        compare(callsOf("add")[0].text, "reviewed line");
        list.startAdd();
        tryCompare(field, "activeFocus", true);
        field.text = "new text while waiting";
        api.trackerEditFinished(id, "checklist", "ok", "", {});
        compare(field.text, "new text while waiting");
        keyClick(Qt.Key_Escape);
        verify(!list.adding && d.opened);
        list.startAdd();
        tryCompare(field, "activeFocus", true);
        compare(field.text, "new text while waiting");
        keyClick(Qt.Key_Return);
        tryCompare(d.trackerConfirmation, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(d.trackerConfirmation, "visible", false);
        list.startAdd();
        tryCompare(field, "activeFocus", true);
        compare(field.text, "new text while waiting");
        keyClick(Qt.Key_Return);
        confirm(d, "checklist", "add", 1);
        api.trackerEditFinished(id, "checklist", "ok", "", {});
        list.startAdd();
        compare(field.text, "");
        compare(callsOf("add").length, 2);
        d.destroy();
    }

    function test_checklist_duplicate_rows_recover_separately_and_never_target_a_different_row() {
        const id = ticket("checkduplicate");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const list = byName("task-doc-smart-checklist", d);
        list.items = [{text:"Same",state:"todo"},{text:"Same",state:"todo"}];
        for (let i = 0; i < 2; ++i) {
            list.startEdit(i);
            const field = byName("smart-cl-edit-" + i, d);
            tryCompare(field, "activeFocus", true);
            compare(field.text, "Same");
            field.text = "draft " + i;
            keyClick(Qt.Key_Escape);
        }
        list.startAdd();
        const add = byName("smart-cl-add-field", d);
        tryCompare(add, "activeFocus", true);
        add.text = "additional draft";
        keyClick(Qt.Key_Escape);
        list.items = [{text:"Same",state:"todo"}];
        tryVerify(() => list.detached.length === 2);
        list.startEdit(0);
        const only = byName("smart-cl-edit-0", d);
        tryCompare(only, "activeFocus", true);
        compare(only.text, "Same");
        keyClick(Qt.Key_Escape);
        list.items = [];
        tryVerify(() => list.visible && shown("smart-cl-recovered", d));
        byName("smart-cl-as-new", d).clicked();
        tryCompare(add, "activeFocus", true);
        compare(add.text, "draft 0");
        keyClick(Qt.Key_Return);
        confirm(d, "checklist", "add");
        api.trackerEditFinished(id, "checklist", "ok", "", {});
        tryVerify(() => list.detached.length === 1);
        compare(list.detached[0].text, "draft 1");
        byName("smart-cl-drop", d).clicked();
        tryVerify(() => list.detached.length === 0);
        list.startAdd();
        tryCompare(add, "activeFocus", true);
        compare(add.text, "additional draft");
        compare(callsOf("text").length, 0);
        compare(callsOf("add").length, 1);
        compare(callsOf("add")[0].text, "draft 0");
        d.destroy();
    }

    function test_checklist_unfinished_link_finds_the_first_open_item_in_read_only_mode() {
        const id = ticket("checkreadonly");
        api.can = false;
        api.writeOn = false;
        const doc = mkDoc(id);
        const list = byName("task-doc-smart-checklist", doc);
        verify(!list.editable);
        compare(AppController.unfinishedSteps(id), 2);
        doc.showUnfinished();
        tryCompare(byName("smart-cl-item-1", doc), "activeFocus", true);
        keyClick(Qt.Key_Down);
        tryCompare(byName("smart-cl-item-2", doc), "activeFocus", true);
        compare(list.editingIndex, -1);
        doc.destroy();
    }

    function test_checklist_preserves_focus_when_the_controller_republishes_the_same_rows() {
        const id = ticket("checkrows");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const list = byName("task-doc-smart-checklist", d);
        list.startEdit(2);
        const field = byName("smart-cl-edit-2", d);
        tryCompare(field, "activeFocus", true);
        field.text = "middle of the field";
        field.cursorPosition = 7;
        list.items = JSON.parse(JSON.stringify(list.items));
        compare(field, byName("smart-cl-edit-2", d));
        verify(field.activeFocus);
        compare(field.cursorPosition, 7);
        compare(field.text, "middle of the field");
        api.writeOn = false;
        tryCompare(list, "editingIndex", -1);
        api.writeOn = true;
        tryCompare(list, "editable", true);
        list.startEdit(2);
        tryCompare(field, "activeFocus", true);
        compare(field.text, "middle of the field");
        compare(callsOf("text").length, 0);
        d.destroy();
    }

    function test_checklist_text_and_new_item() {
        const id = ticket("text");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const row = byName("smart-cl-item-2", d);
        row.forceActiveFocus();
        keyClick(Qt.Key_Return);
        const field = byName("smart-cl-edit-2", d);
        tryVerify(() => field.visible && field.activeFocus, 1000);
        compare(field.text, "Second item");
        // Esc: nothing sent, the row keeps the keyboard.
        keyClick(Qt.Key_Z);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !field.visible);
        compare(callsOf("text").length, 0);
        verify(row.activeFocus, "the row lost the keyboard");
        // Enter sends the new text by the item's index in the list.
        keyClick(Qt.Key_F2);
        tryVerify(() => field.activeFocus, 1000);
        field.selectAll();
        keyClick(Qt.Key_N);
        keyClick(Qt.Key_Return);
        tryVerify(() => !field.visible);
        confirm(d, "checklist", "text");
        api.trackerEditFinished(id, "checklist", "ok", "", {});
        const sent = callsOf("text");
        compare(sent.length, 1);
        compare(sent[0].index, 2);
        compare(sent[0].text, "n");
        // a: a new item at the end.
        row.forceActiveFocus();
        keyClick(Qt.Key_A);
        const add = byName("smart-cl-add-field", d);
        tryVerify(() => add.visible && add.activeFocus, 1000);
        keyClick(Qt.Key_Q);
        keyClick(Qt.Key_Return);
        tryVerify(() => !add.visible);
        confirm(d, "checklist", "add");
        api.trackerEditFinished(id, "checklist", "ok", "", {});
        compare(callsOf("add").length, 1);
        compare(callsOf("add")[0].text, "q");
        // Esc on a new one sends nothing.
        mouseClick(byName("smart-cl-add-button", d));
        tryVerify(() => add.activeFocus, 1000);
        keyClick(Qt.Key_W);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !add.visible);
        compare(callsOf("add").length, 1);
        d.destroy();
    }

    function test_title_goes_on_enter_and_back_on_esc() {
        const id = ticket("title");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const title = byName("task-doc-title", d);
        title.forceActiveFocus();
        title.cursorPosition = title.length;
        keyClick(Qt.Key_X);
        compare(byName("task-doc-edit-note", d).text, I18n.t("taskdoc.edit.titleKeys").arg("Jira"));
        keyClick(Qt.Key_Escape);
        compare(title.text, "edit title");
        verify(d.opened, "Esc on an edited title closed the task");
        compare(callsOf("field").length, 0);
        title.forceActiveFocus();
        title.cursorPosition = title.length;
        keyClick(Qt.Key_Y);
        keyClick(Qt.Key_Return);
        confirm(d, "title", "field");
        const sent = callsOf("field");
        compare(sent.length, 1);
        compare(sent[0].field, "title");
        compare(sent[0].value, "edit titley");
        // Not saved as a local title meanwhile: the controller shows it.
        wait(800);
        compare(AppController.taskById(id).title, "edit title");
        d.destroy();
    }

    function test_discarded_field_can_be_restored_without_posting() {
        const id = ticket("recover");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const title = byName("task-doc-title", d);
        const saved = byName("task-doc-saved", d);
        const first = title.text;
        title.forceActiveFocus();
        title.cursorPosition = title.length;
        keyClick(Qt.Key_X);
        // Cancel before the delayed save. The action must never undo a
        // different edit, announce remote success or publish the text.
        compare(byName("task-doc-title-send", d).text, I18n.t("taskdoc.edit.review"));
        compare(saved.text, I18n.t("taskdoc.saving"));
        keyClick(Qt.Key_Escape);
        compare(title.text, first);
        const serial = AppController.pendingUndoSerial;
        verify(serial > 0);
        verify(AppController.undoEntry(serial));
        tryCompare(title, "text", first + "x");
        compare(saved.text, I18n.t("taskdoc.fieldDraft"));
        compare(AppController.taskById(id).title, first);
        AppController.redoEntry(serial);
        tryCompare(title, "text", first);
        verify(d.startDescEdit());
        const ed = byName("task-doc-desc-editor-body", d);
        tryVerify(() => ed.editor.activeFocus);
        ed.editor.cursorPosition = ed.editor.length;
        keyClick(Qt.Key_Z);
        keyClick(Qt.Key_Escape);
        tryCompare(d, "descEditing", false);
        verify(AppController.undoEntry(AppController.pendingUndoSerial));
        tryCompare(d, "_hasDescDraft", true);
        verify(d.startDescEdit());
        compare(ed.source.text, "Source **text** of the ticketz");
        compare(callsOf("description").length + callsOf("field").length, 0);
        d.destroy();
    }

    function test_drafts_survive_blur_cancel_flush_and_reopen_without_sending() {
        const id = ticket("draft");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const title = byName("task-doc-title", d);
        title.forceActiveFocus();
        title.cursorPosition = title.length;
        keyClick(Qt.Key_X);
        d.focusDocument();
        d.flush();
        compare(callsOf("field").length, 0);
        compare(AppController.taskById(id).title, "edit draft");
        verify(!d.trackerConfirmation?.visible);
        verify(d.startDescEdit());
        const ed = byName("task-doc-desc-editor-body", d);
        tryVerify(() => ed.editor.activeFocus);
        ed.editor.cursorPosition = ed.editor.length;
        keyClick(Qt.Key_Z);
        d.close();
        d.open(id);
        compare(title.text, "edit draftx");
        verify(d.startDescEdit());
        compare(ed.source.text, "Source **text** of the ticketz");
        d.saveDescEdit();
        tryCompare(d.trackerConfirmation, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(d.trackerConfirmation, "visible", false);
        compare(api.calls.length, 0);
        verify(d.descEditing);
        d.cancelDescEdit();
        d.revertTitle();
        d.close();
        d.open(id);
        compare(title.text, "edit draft");
        verify(d.startDescEdit());
        compare(ed.source.text, "Source **text** of the ticket");
        d.destroy();
    }

    function test_revoking_write_access_flushes_the_last_keystroke_and_preserves_line_endings() {
        failOnWarning(/Binding loop detected/);
        const id = ticket("pause");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        verify(d.startDescEdit());
        const ed = byName("task-doc-desc-editor-body", d);
        tryVerify(() => ed.editor.activeFocus);
        ed.load("jira\u00a0text\r\nline");
        ed.editor.cursorPosition = ed.editor.length;
        keyClick(Qt.Key_Z);
        api.writeOn = false;
        tryCompare(d, "descEditing", false);
        compare(AppController.trackerEditPreview(id, "description").draft.value, "jira\u00a0text\r\nlinez");
        api.writeOn = true;
        tryCompare(d, "_hasDescDraft", true);
        verify(d.startDescEdit());
        compare(ed.rawText, "jira\u00a0text\r\nlinez");
        compare(api.calls.length, 0);
        d.destroy();
    }

    function test_a_late_success_does_not_discard_a_replacement_draft() {
        const id = ticket("later");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        verify(d.startDescEdit());
        d.saveDescEdit();
        confirm(d, "description", "description");
        const submitted = AppController.trackerEditPreview(id, "description");
        verify(AppController.saveTrackerFieldDraft(id, submitted, "newer draft", false));
        api.trackerEditFinished(id, "description", "ok", "", { draftPreserved: true });
        compare(AppController.trackerEditPreview(id, "description").draft.value, "newer draft");
        verify(d.startDescEdit());
        compare(byName("task-doc-desc-editor-body", d).rawText, "newer draft");
        d.destroy();
    }

    function test_pending_confirmation_is_dropped_when_write_permission_changes() {
        const id = ticket("revoke");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        d.editTrackerDue("2026-03-30");
        tryCompare(d.trackerConfirmation, "opened", true);
        api.writeOn = false;
        tryCompare(d.trackerConfirmation, "visible", false);
        compare(api.calls.length, 0);
        d.destroy();
    }

    function test_due_and_assignee_chips() {
        const id = ticket("fields");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const due = byName("task-doc-tracker-due", d);
        verify(due.visible);
        verify(!d.trackerDuePicker && !d.assigneePicker);
        due.clicked();
        const picker = d.trackerDuePicker;
        verify(picker && !d.assigneePicker);
        tryCompare(picker, "opened", true);
        picker.picked(new Date(2026, 10, 3));
        picker.close();
        confirm(d, "due", "field");
        api.trackerEditFinished(id, "due", "ok", "", {});
        compare(callsOf("field")[0].field, "due");
        compare(callsOf("field")[0].value, "2026-11-03");
        due.clicked();
        compare(d.trackerDuePicker, picker);
        tryCompare(picker, "opened", true);
        picker.cleared();
        picker.close();
        confirm(d, "due", "field", 1);
        api.trackerEditFinished(id, "due", "ok", "", {});
        compare(callsOf("field")[1].value, "");
        // The assignee: the tracker is asked, a person picked.
        const chip = byName("task-doc-tracker-assignee", d);
        verify(chip.visible);
        chip.clicked();
        const ap = d.assigneePicker;
        tryCompare(ap, "opened", true);
        keyClick(Qt.Key_A);
        keyClick(Qt.Key_N);
        tryVerify(() => callsOf("search").length === 1, 2000, "nobody was asked");
        compare(callsOf("search")[0].query, "an");
        api.trackerAssigneesFound(id, "an", [{ id: "u1", name: "Anna", email: "anna@example.invalid" }], "");
        compare(ap.rows.length, 1);
        keyClick(Qt.Key_Return);
        tryCompare(ap, "opened", false);
        confirm(d, "assignee", "field", 2);
        const set = callsOf("field").filter(c => c.field === "assignee");
        compare(set.length, 1);
        compare(set[0].value.id, "u1");
        compare(set[0].value.name, "Anna");
        d.destroy();
    }

    function test_picker_cancellation_revoke_and_navigation_never_propose_an_edit_on_another_card() {
        const id = ticket("pick-guards");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const due = byName("task-doc-tracker-due", d);
        const assignee = byName("task-doc-tracker-assignee", d);
        due.clicked();
        const calendar = d.trackerDuePicker;
        tryCompare(calendar, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(calendar, "visible", false);
        verify(d.opened && !d.trackerConfirmation);

        due.clicked();
        tryCompare(calendar, "opened", true);
        api.writeOn = false;
        tryCompare(calendar, "visible", false);
        api.writeOn = true;
        tryCompare(assignee, "visible", true);
        calendar.picked(new Date(2026, 10, 4));
        verify(!d.trackerConfirmation);

        assignee.clicked();
        const picker = d.assigneePicker;
        tryCompare(picker, "opened", true);
        const field = findChild(picker, "tracker-assignee-field");
        tryCompare(field, "activeFocus", true);
        field.text = "an";
        keyClick(Qt.Key_Return);
        compare(callsOf("search").length, 1);
        const other = AppController.newTaskDraft("todo");
        other._isNew = true;
        other.title = "other task";
        verify(AppController.saveTask(other));
        d.open(other.id, true);
        tryCompare(picker, "visible", false);
        api.trackerAssigneesFound(id, "an", [{id:"u1", name:"Anna"}], "");
        compare(picker.users.length, 0);
        tryCompare(byName("task-doc-title", d), "activeFocus", true);
        d.open(id);
        picker.picked({id:"u1", name:"Anna"});
        verify(!d.trackerConfirmation);
        assignee.clicked();
        tryCompare(picker, "opened", true);
        api.can = false;
        tryCompare(picker, "visible", false);
        api.can = true;
        tryCompare(due, "visible", true);
        due.clicked();
        tryCompare(calendar, "opened", true);
        AppController.activeProfileId = tc.homeProfile;
        tryCompare(d, "opened", false);
        tryCompare(calendar, "visible", false);
        calendar.cleared();
        verify(!d.trackerConfirmation);
        compare(callsOf("field").length, 0);
        d.destroy();
    }

    function test_assignee_does_not_unassign_or_select_an_old_answer_while_searching() {
        const id = ticket("pick");
        const picker = createTemporaryQmlObject("import TodoCpp; TrackerAssigneePicker {}", host);
        const anchor = createTemporaryQmlObject("import QtQuick; Item { width:80; height:32; x:1280; y:862 }", host);
        picker.api = api;
        picker.taskId = id;
        picker.current = "Sam";
        const picks = [];
        picker.picked.connect(who => picks.push(who));
        picker.openAt(anchor);
        tryCompare(picker, "opened", true);
        const field = findChild(picker, "tracker-assignee-field");
        tryCompare(field, "activeFocus", true);
        compare(picker.rows.length, 1);
        verify(picker.rows[0].unassign);
        field.text = "an";
        keyClick(Qt.Key_Return);
        compare(picker.rows.length, 0);
        compare(picks.length, 0);
        compare(callsOf("search").length, 1);
        field.text = "ann";
        api.trackerAssigneesFound(id, "an", [{id:"old",name:"Anna"}], "");
        compare(picker.rows.length, 0);
        keyClick(Qt.Key_Return);
        const list = [];
        for (let n = 0; n < 36; ++n)
            list.push({id:"work-" + n, name:"Anna Summers", email:"shared@example.invalid"});
        api.trackerAssigneesFound(id, "ann", list, "");
        compare(picker.rows.length, 36);
        const results = findChild(picker, "tracker-assignee-results");
        tryVerify(() => results.contentHeight > results.height && results.height > 0);
        tryVerify(() => !!results.itemAtIndex(0));
        verify(results.itemAtIndex(0).identity.includes("work-0"));
        const point = results.mapToItem(host, 0, 0);
        verify(point.y >= 0 && point.y + results.height <= host.height);
        const boundary = results.indexAt(1, results.contentY + results.height - 1);
        verify(boundary > 0);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => results.contentY > 0 && picker.currentIndex > 0);
        compare(picker.currentIndex, boundary);
        const chosen = picker.currentIndex;
        keyClick(Qt.Key_Return);
        tryCompare(picker, "visible", false);
        compare(picks.length, 1);
        compare(picks[0].id, "work-" + chosen);
        picker.openAt(anchor);
        tryCompare(picker, "opened", true);
        field.text = "anna";
        keyClick(Qt.Key_Escape);
        tryCompare(picker, "visible", false);
        wait(400);
        compare(callsOf("search").length, 2);
        compare(picks.length, 1);
    }

    function test_conflict_panel_buttons() {
        const id = ticket("conflict");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        verify(!byName("tracker-edit-conflict", d));
        api.trackerEditFinished("someone-else", "description", "conflict", "x", { mine: "A", theirs: "B" });
        verify(!byName("tracker-edit-conflict", d));
        api.trackerEditFinished(id, "description", "conflict", "changed", { mine: "my text", theirs: "their text" });
        const panel = byName("tracker-edit-conflict", d);
        verify(panel);
        tryVerify(() => panel.visible);
        // Laid out under the chips first: the button is where it is drawn.
        waitForRendering(d);
        compare(byName("tracker-edit-conflict-mine-text", panel).text, "my text");
        compare(byName("tracker-edit-conflict-theirs-text", panel).text, "their text");
        verify(byName("tracker-edit-conflict-keep", panel).visible);
        verify(byName("tracker-edit-conflict-take", panel).visible);
        verify(!byName("tracker-edit-conflict-ok", panel).visible);
        mouseClick(byName("tracker-edit-conflict-keep", panel));
        confirm(d, "description", "overwrite");
        tryVerify(() => !panel.visible);
        compare(callsOf("overwrite").length, 1);
        compare(callsOf("overwrite")[0].field, "description");
        // Again, and take theirs.
        api.trackerEditFinished(id, "title", "conflict", "changed", { mine: "A", theirs: "B" });
        tryVerify(() => panel.visible);
        waitForRendering(d);
        mouseClick(byName("tracker-edit-conflict-take", panel));
        const version = findChild(panel, "tracker-edit-compare");
        tryCompare(version, "opened", true);
        keyClick(Qt.Key_Return);
        tryCompare(version, "visible", false);
        verify(panel.visible);
        compare(callsOf("discard").length, 0);
        byName("tracker-edit-conflict-take", panel).clicked();
        tryCompare(version, "opened", true);
        findChild(version, "tracker-edit-confirm-take").clicked();
        tryVerify(() => !panel.visible);
        compare(callsOf("discard").length, 1);
        compare(callsOf("discard")[0].field, "title");
        compare(callsOf("overwrite").length, 1);
        // A checklist has no overwrite: shown, then dropped.
        api.trackerEditFinished(id, "checklist", "conflict", "changed",
                                { mine: [{ text: "One", state: "done" }], theirs: [{ text: "One", state: "todo" }] });
        tryVerify(() => panel.visible);
        waitForRendering(d);
        verify(!byName("tracker-edit-conflict-keep", panel).visible);
        verify(!byName("tracker-edit-conflict-take", panel).visible);
        verify(byName("tracker-edit-conflict-ok", panel).visible);
        verify(byName("tracker-edit-conflict-mine-text", panel).text.indexOf("One") >= 0);
        mouseClick(byName("tracker-edit-conflict-ok", panel));
        tryVerify(() => !panel.visible);
        compare(callsOf("overwrite").length, 1);
        compare(callsOf("discard").length, 2);
        // Another task's answer is not this one's.
        api.trackerEditFinished("someone-else", "title", "conflict", "x", { mine: "A", theirs: "B" });
        verify(!panel.visible);
        d.destroy();
    }

    function test_tracker_conflict_cannot_steal_focus_or_a_choice_on_navigation() {
        const id = ticket("conflict-nav");
        api.can = true;
        api.writeOn = true;
        const d = mkDoc(id);
        const other = AppController.newTaskDraft("todo");
        other._isNew = true;
        other.title = "unrelated task";
        verify(AppController.saveTask(other));
        api.trackerEditFinished(id, "title", "conflict", "changed", { mine: "A", theirs: "B" });
        const panel = byName("tracker-edit-conflict", d);
        verify(panel && panel.visible);
        // Jump before the queued focus request can run.
        d.open(other.id, true);
        wait(0);
        verify(!panel.visible);
        tryCompare(byName("task-doc-title", d), "activeFocus", true);
        d.open(id);
        api.trackerEditFinished(id, "title", "conflict", "changed", { mine: "C", theirs: "D" });
        tryCompare(panel, "visible", true);
        byName("tracker-edit-conflict-take", panel).clicked();
        const dialog = findChild(panel, "tracker-edit-compare");
        tryCompare(dialog, "opened", true);
        d.open(other.id, true);
        tryCompare(dialog, "visible", false);
        verify(!panel.visible);
        compare(callsOf("discard").length, 0);
        compare(callsOf("overwrite").length, 0);
        d.destroy();
    }

    function test_conflict_shows_both_complete_versions_and_rejects_replaced_text() {
        const panel = createTemporaryQmlObject("import TodoCpp; TrackerEditConflict { width:300 }", host);
        panel.mine = "long body line\n".repeat(75) + "LAST LOCAL";
        panel.theirs = "tracker\n".repeat(85) + "LAST REMOTE";
        panel.trackerName = "Jira";
        panel.fieldLabel = "Description";
        let accepted = false;
        panel.takeTheirs.connect(() => { accepted = true; });
        const view = findChild(panel, "tracker-edit-full");
        const version = findChild(panel, "tracker-edit-compare");
        tryCompare(view, "visible", true);
        verify(panel.narrow);
        view.clicked();
        tryCompare(version, "opened", true);
        const mine = findChild(version.contentItem, "tracker-edit-full-mine-value");
        const theirs = findChild(version.contentItem, "tracker-edit-full-theirs-value");
        verify(mine.visible && theirs.visible);
        compare(mine.text, panel.mine);
        compare(theirs.text, panel.theirs);
        verify(mine.text.endsWith("LAST LOCAL") && theirs.text.endsWith("LAST REMOTE"));
        verify(mine.selectByMouse && theirs.selectByMouse);
        verify(!findChild(version, "tracker-edit-confirm-take").visible);
        keyClick(Qt.Key_Escape);
        tryCompare(version, "visible", false);
        findChild(panel, "tracker-edit-conflict-take").clicked();
        tryCompare(version, "opened", true);
        panel.theirs = "Newer";
        tryCompare(version, "visible", false);
        verify(!accepted);
    }
}
