// The local layer in the task document and on the card (APP-236…241, 251):
// the checklist from the keyboard, its two tick marks, links by search, the
// comment draft, my tags with completion, and the card's small marks.
import QtQuick
import QtQuick.Controls as QQC
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskLocal"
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
    function mkTask(title) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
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
    function itemRow(doc, i) { return findChild(doc, "cl-item-" + i); }

    function test_local_task_does_not_create_tracker_dialogs() {
        const doc = make();
        const id = mkTask("local only");
        for (let i = 0; i < 2; ++i) {
            doc.open(id);
            tryCompare(doc, "opened", true);
            verify(!findChild(doc, "related-issue-dialog"));
            verify(!doc.trackerConfirmation && !doc.trackerDuePicker && !doc.assigneePicker);
            verify(!doc.estimatePopup && !findChild(doc, "estimate-popup"));
            verify(!findChild(doc, "task-doc-tags-editor"));
            verify(!findChild(doc, "tracker-edit-conflict"));
            for (const kind of ["plan", "step", "comment"]) {
                const choice = findChild(doc, "task-doc-" + kind + "-recovery");
                verify(choice && !choice.item && !choice.visible);
            }
            doc.close();
        }
    }

    function test_checklist_from_the_keyboard() {
        const id = mkTask("plan probe");
        const doc = make();
        doc.open(id);
        // The plan is hidden while empty; "+ свойство → План" starts it (DG-062).
        tryVerify(() => findChild(doc, "cl-add") !== null, 1000, "no plan in the body's tail");
        const add = findChild(doc, "cl-add");
        verify(!findChild(doc, "task-doc-checklist").visible, "an empty plan is drawn at rest");
        doc.startPlan();
        tryVerify(() => add.visible && add.activeFocus, 1000, "the plan did not start");
        typeText("repro");
        keyClick(Qt.Key_Return);
        tryCompare(AppController.taskChecklist(id), "length", 1);
        typeText("fix");
        keyClick(Qt.Key_Return);
        tryVerify(() => AppController.taskChecklist(id).length === 2, 1000);
        // Up from the empty field lands on the last item; Alt+→ nests it
        // (Tab moves on from a row, A1-11).
        keyClick(Qt.Key_Up);
        tryVerify(() => itemRow(doc, 1) && itemRow(doc, 1).activeFocus, 1000, "the last item did not get the keyboard");
        keyClick(Qt.Key_Right, Qt.AltModifier);
        tryVerify(() => AppController.taskChecklist(id)[1].level === 2, 1000, "Alt+Right did not nest the item");
        // Space ticks it: the only child done closes the parent, automatically.
        tryVerify(() => itemRow(doc, 1) && itemRow(doc, 1).activeFocus, 1000, "the keyboard was lost after Tab");
        keyClick(Qt.Key_Space);
        tryVerify(() => AppController.taskChecklist(id)[1].done, 1000, "Space did not tick");
        const items = AppController.taskChecklist(id);
        verify(items[0].done && items[0].autoDone, "the parent was not closed automatically");
        tryVerify(() => findChild(itemRow(doc, 0), "cl-check-auto") !== null, 1000, "no auto mark on the parent");
        verify(findChild(itemRow(doc, 1), "cl-check-manual") !== null, "no manual mark on the child");
        compare(AppController.taskChecklistText(id), "- [x] repro\n-- [x] fix");
        // Alt+Up on the parent cannot move it (first), Delete removes it all.
        itemRow(doc, 0).forceActiveFocus();
        keyClick(Qt.Key_Delete);
        tryCompare(AppController.taskChecklist(id), "length", 0);
    }

    function test_a_pasted_list_keeps_levels() {
        const id = mkTask("paste probe");
        const doc = make();
        doc.open(id);
        tryVerify(() => findChild(doc, "cl-add") !== null, 1000);
        const add = findChild(doc, "cl-add");
        doc.startPlan();
        tryVerify(() => add.activeFocus, 1000);
        add.text = "- a\n-- [x] b\n--- c";
        keyClick(Qt.Key_Return);
        tryVerify(() => AppController.taskChecklist(id).length === 3, 1000);
        const items = AppController.taskChecklist(id);
        compare(items.map(i => i.level), [1, 2, 3]);
    }

    function test_plan_text_and_pending_step_stay_with_their_own_card() {
        const first = mkTask("original plan");
        const second = mkTask("second plan");
        AppController.setTaskChecklistText(first, "- first");
        AppController.setTaskChecklistText(second, "- second");
        const doc = make();
        doc.open(first);
        tryVerify(() => !!doc._plan);
        doc._plan.startText();
        const editor = findChild(doc, "cl-text");
        tryVerify(() => editor.activeFocus);
        editor.text = "- revised";
        doc.openOther(second);
        compare(AppController.taskChecklistText(first), "- revised");
        compare(AppController.taskChecklistText(second), "- second");
        verify(!doc._plan.textMode);
        doc.startPlan();
        const add = findChild(doc, "cl-add");
        tryVerify(() => add.activeFocus);
        add.text = "pending second step";
        doc.openOther(first);
        compare(findChild(doc, "cl-add").text, "");
        compare(AppController.taskChecklist(second).length, 1);
        doc.close();
        doc.open(second);
        tryVerify(() => findChild(doc, "cl-add").text === "pending second step");
        findChild(doc, "cl-add").submit();
        compare(AppController.taskChecklistText(second), "- second\n- pending second step");
        compare(AppController.taskInput(second, "step").value, "");
    }

    function test_editing_one_step_survives_a_refresh_and_preserves_a_competing_edit() {
        const id = mkTask("edit a single step");
        AppController.setTaskChecklistText(id, "- first\n- second");
        const doc = make();
        doc.open(id);
        tryVerify(() => !!itemRow(doc, 0));
        const step = AppController.taskChecklist(id)[0].id;
        itemRow(doc, 0).forceActiveFocus();
        keyClick(Qt.Key_F2);
        const field = findChild(itemRow(doc, 0), "cl-edit");
        tryVerify(() => field.activeFocus);
        field.text = "mine";
        AppController.setTaskCommentDraft(id, "unrelated");
        compare(field.text, "mine");
        verify(field.activeFocus);
        AppController.editChecklistItem(id, step, "remote");
        compare(field.text, "mine");
        doc.flush();
        compare(AppController.taskChecklistText(id), "- remote\n- second");
        const choice = findChild(doc, "task-doc-plan-recovery");
        tryCompare(choice, "visible", true);
        compare(choice.inputState.other, "- mine\n- second");
        findChild(doc, "task-doc-plan-recovery-use").clicked();
        compare(AppController.taskChecklistText(id), "- mine\n- second");
        compare(AppController.taskChecklist(id)[0].id, step);
    }

    function test_plan_changes_while_open_keep_both_versions_until_a_choice() {
        const id = mkTask("competing plan");
        AppController.setTaskChecklistText(id, "- first");
        const doc = make();
        doc.open(id);
        tryVerify(() => !!doc._plan);
        doc._plan.startText();
        const editor = findChild(doc, "cl-text");
        tryVerify(() => editor.activeFocus);
        editor.text = "- local";
        AppController.setTaskChecklistText(id, "- updated");
        doc.flush();
        compare(AppController.taskChecklistText(id), "- updated");
        const recovery = findChild(doc, "task-doc-plan-recovery");
        tryCompare(recovery, "visible", true);
        compare(recovery.inputState.other, "- local");
        findChild(doc, "task-doc-plan-recovery-use").clicked();
        tryCompare(recovery, "visible", false);
        verify(!recovery.item);
        compare(AppController.taskChecklistText(id), "- local");
    }

    function test_plan_and_step_choices_survive_navigation_and_resolve_independently() {
        const id = mkTask("recover two fields");
        const other = mkTask("no conflicts");
        const plan = AppController.taskInput(id, "plan");
        const step = AppController.taskInput(id, "step");
        verify(AppController.saveTaskInput(id, plan, "- current plan"));
        verify(AppController.saveTaskInput(id, step, "current step"));
        verify(!AppController.saveTaskInput(id, plan, "- other plan"));
        verify(!AppController.saveTaskInput(id, step, "other step"));
        const doc = make();
        doc.open(id);
        const planChoice = findChild(doc, "task-doc-plan-recovery");
        const stepChoice = findChild(doc, "task-doc-step-recovery");
        tryVerify(() => !!planChoice.item && !!stepChoice.item);
        doc.open(other);
        verify(!planChoice.item && !stepChoice.item);
        doc.open(id);
        tryVerify(() => !!planChoice.item && !!stepChoice.item);
        findChild(planChoice.item, "task-doc-plan-recovery-use").clicked();
        compare(AppController.taskChecklistText(id), "- other plan");
        verify(!planChoice.item && !!stepChoice.item);
        compare(stepChoice.inputState.other, "other step");
        findChild(stepChoice.item, "task-doc-step-recovery-use").clicked();
        compare(AppController.taskInput(id, "step").value, "other step");
        verify(!stepChoice.item);
        compare(AppController.taskInput(other, "step").value, "");
        compare(AppController.taskChecklistText(other), "");
    }

    function test_a_pending_link_belongs_to_the_original_task() {
        const first = mkTask("link source");
        const second = mkTask("different owner");
        const doc = make();
        doc.open(first);
        doc.startLink("related");
        const field = findChild(doc, "task-doc-link-field");
        field.text = "https://gitlab.example/a/-/merge_requests/17";
        doc.openOther(second);
        tryVerify(() => !field.visible && !field.activeFocus);
        compare(field.text, "");
        field.accepted();
        compare(AppController.taskRelations(second).length, 0);
        doc.openOther(first);
        doc.startLink("related");
        tryCompare(field, "activeFocus", true);
        compare(field.text, "https://gitlab.example/a/-/merge_requests/17");
        verify(doc.handleInputBack());
        verify(doc.opened);
        verify(!doc.handleInputBack());
        doc.startLink("blocks");
        compare(field.text, "");
        doc.startLink("related");
        compare(field.text, "https://gitlab.example/a/-/merge_requests/17");
        field.accepted();
        compare(AppController.taskRelations(first).length, 1);
        doc.startLink("related");
        compare(field.text, "");
    }

    function test_pending_link_survives_title_edit_and_an_imported_id_collision() {
        const id = mkTask("Shared number in different boards");
        const home = AppController.activeProfileId;
        const doc = make();
        doc.open(id);
        doc.startLink("related");
        const input = findChild(doc, "task-doc-link-field");
        tryCompare(input, "activeFocus", true);
        input.text = "https://gitlab.example/first/-/merge_requests/17";
        const renamed = AppController.taskById(id);
        renamed._originalId = id;
        renamed.title = "Renamed during editing";
        verify(AppController.saveTask(renamed));
        compare(AppController.importProfileFromJson(JSON.stringify({profile:{
            id:"ticket-address-" + Date.now(), name:"Other team",
            statuses:[{id:"todo",name:"To do",color:"#666666"}],
            tasks:[{id:id, title:"Same local id", status:"todo", priority:"P2"}]}}), true), "");
        const other = AppController.activeProfileId;
        verify(other !== home);
        try {
            tryCompare(input, "text", "");
            tryCompare(input, "activeFocus", false);
            // A collision during import can reissue the local id. Use the
            // task actually installed in the new team, as the board does.
            const tasks = AppController.tasks;
            compare(tasks.rowCount(), 1);
            const otherId = tasks.data(tasks.index(0, 0), tasks.roleOf("id"));
            compare(AppController.taskById(otherId).title, "Same local id");
            doc.close();
            doc.open(otherId);
            doc.startLink("related");
            tryCompare(input, "activeFocus", true);
            compare(input.text, "");
            input.text = "https://gitlab.example/second/-/merge_requests/17";
            AppController.activeProfileId = home;
            tryVerify(() => !input.activeFocus);
            doc.close();
            doc.open(id);
            doc.startLink("related");
            tryCompare(input, "activeFocus", true);
            compare(input.text, "https://gitlab.example/first/-/merge_requests/17");
            keyClick(Qt.Key_Return);
            tryCompare(AppController.taskRelations(id), "length", 1);
            doc.close();
            AppController.activeProfileId = other;
            compare(AppController.taskRelations(otherId).length, 0);
            doc.open(otherId);
            doc.startLink("related");
            tryCompare(input, "activeFocus", true);
            compare(input.text, "https://gitlab.example/second/-/merge_requests/17");
        } finally {
            doc.close();
            AppController.activeProfileId = home;
            AppController.deleteProfile(other);
        }
    }

    function test_plan_escape_and_back_keep_the_step_without_creating_a_second_one() {
        const id = mkTask("nested plan");
        AppController.setTaskChecklistText(id, "- first\n-- second");
        const doc = make();
        doc.open(id);
        tryVerify(() => !!itemRow(doc, 1));
        doc.startPlan();
        const add = findChild(doc, "cl-add");
        tryCompare(add, "activeFocus", true);
        add.text = "not ready yet";
        keyClick(Qt.Key_Escape);
        tryVerify(() => doc.opened && !add.activeFocus);
        compare(AppController.taskInput(id, "step").value, "not ready yet");
        compare(AppController.taskChecklist(id).length, 2);
        verify(!doc.handleInputBack());
        itemRow(doc, 1).forceActiveFocus();
        keyClick(Qt.Key_F2);
        let edit = findChild(itemRow(doc, 1), "cl-edit");
        tryCompare(edit, "activeFocus", true);
        edit.text = "edited second";
        verify(doc.handleInputBack());
        compare(AppController.taskChecklist(id)[1].text, "second");
        tryVerify(() => itemRow(doc, 1) && itemRow(doc, 1).activeFocus);
        keyClick(Qt.Key_F2);
        edit = findChild(itemRow(doc, 1), "cl-edit");
        tryCompare(edit, "activeFocus", true);
        compare(edit.text, "edited second");
        keyClick(Qt.Key_Backtab, Qt.ShiftModifier);
        tryVerify(() => AppController.taskChecklist(id)[1].level === 1);
        compare(AppController.taskChecklist(id)[1].text, "edited second");
        compare(AppController.taskInput(id, "step").value, "not ready yet");
    }

    function test_link_form_is_separate_from_capture_and_keeps_credentials_out_of_settings() {
        const id = mkTask("link memory only");
        const doc = make();
        doc.open(id);
        const links = findChild(doc, "task-doc-links");
        doc.startLink("related");
        const field = findChild(doc, "task-doc-link-field");
        tryCompare(field, "activeFocus", true);
        const owner = AppController.activeProfileId;
        const before = AppController.captureDraftFor(owner).text;
        const line = "https://example.invalid/tickets/28?token=test-only";
        const key = links._form.key;
        field.text = line;
        keyClick(Qt.Key_Escape);
        verify(doc.opened);
        compare(AppController.captureDraftFor(owner, key).text, undefined);
        compare(AppController.captureDraftFor(owner).text, before);
        doc.startLink("related");
        tryCompare(field, "activeFocus", true);
        compare(field.text, line);
        findChild(doc, "task-doc-link-cancel").clicked();
        doc.startLink("related");
        compare(field.text, "");
    }

    function test_link_by_search() {
        const a = mkTask("link probe alpha");
        const b = mkTask("zebrafish target");
        const doc = make();
        doc.open(a);
        // No links: the section is not drawn; "+ свойство → Связь" starts one.
        verify(!findChild(doc, "task-doc-links").visible, "an empty links section is drawn");
        doc.startLink("related");
        const field = findChild(doc, "task-doc-link-field");
        tryVerify(() => field.visible, 1000, "the field did not show");
        tryVerify(() => field.activeFocus, 1000, "the field has no keyboard");
        typeText("zebrafish");
        tryVerify(() => findChild(doc, "task-doc-link-match-0") !== null, 1000, "no search match shown");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryVerify(() => AppController.taskRelations(a).length === 1, 1000, "the link was not added");
        compare(AppController.taskRelations(a)[0].target, b);
        compare(AppController.taskRelations(b).length, 1, "a related link is two-sided");
    }

    function test_link_by_url() {
        const a = mkTask("url probe");
        const doc = make();
        doc.open(a);
        doc.startLink("related");
        const field = findChild(doc, "task-doc-link-field");
        tryVerify(() => field.activeFocus, 1000);
        typeText("https://gitlab.example/a/-/merge_requests/17");
        keyClick(Qt.Key_Return);
        tryVerify(() => AppController.taskRelations(a).length === 1, 1000);
        verify(!AppController.taskRelations(a)[0].isTask);
    }

    function test_tags_with_completion() {
        const a = mkTask("tag source");
        AppController.setTaskLocalTags(a, ["after-release"]);
        const b = mkTask("tag probe");
        const doc = make();
        doc.open(b);
        verify(!findChild(doc, "task-doc-tags-editor"));
        findChild(doc, "task-doc-add").focusChip();
        keyClick(Qt.Key_Return);
        const menu = findChild(doc, "task-doc-add-menu");
        tryCompare(menu, "opened", true);
        for (let i = 0; i < menu.count; ++i)
            if (menu.itemAt(i)?.objectName === "task-doc-add-tags") menu.currentIndex = i;
        compare(menu.itemAt(menu.currentIndex).objectName, "task-doc-add-tags");
        keyClick(Qt.Key_Return);
        const field = findChild(doc, "task-doc-tags-field");
        tryVerify(() => field.activeFocus, 1000);
        typeText("#aft");
        tryVerify(() => findChild(doc, "task-doc-tags-match-0") !== null, 1000, "no completion");
        keyClick(Qt.Key_Tab);
        compare(field.text.trim(), "#after-release");
        keyClick(Qt.Key_Return);
        tryVerify(() => AppController.taskById(b).localTags.length === 1, 1000);
        compare(AppController.taskById(b).localTags[0].id, "after-release");
        compare(AppController.compileSearch("#after-release").ids.length, 2);
    }

    function test_tag_completion_respects_commas_and_keeps_other_changes() {
        const seed = mkTask("catalogue");
        const id = mkTask("tag changes");
        AppController.setTaskLocalTags(seed, ["after-release"]);
        AppController.setTaskLocalTags(id, ["before", "keep"]);
        const doc = make();
        doc.open(id);
        const chip = findChild(doc, "task-doc-tags");
        chip.clicked();
        const editor = findChild(doc, "task-doc-tags-editor");
        const field = findChild(doc, "task-doc-tags-field");
        tryCompare(field, "activeFocus", true);
        field.text = "#before,#aft,#keep";
        chip.clicked();
        compare(field.text, "#before,#aft,#keep", "a second click reset the unsaved input");
        field.cursorPosition = field.text.indexOf(",#keep");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Enter);
        compare(field.text, "#before,#after-release,#keep");
        verify(field.canUndo);
        keyClick(Qt.Key_Escape);
        tryCompare(editor, "visible", false);
        verify(doc.opened);
        AppController.setTaskLocalTags(id, ["keep", "concurrent"]);
        compare(editor.catalog.length, 0);
        chip.clicked();
        tryCompare(field, "activeFocus", true);
        compare(field.text, "#before,#after-release,#keep");
        keyClick(Qt.Key_Return);
        const tags = AppController.taskById(id).localTags.map(t => t.id);
        compare(tags, ["after-release", "keep", "concurrent"]);
        chip.clicked();
        tryCompare(field, "activeFocus", true);
        const names = field.text;
        keyClick(Qt.Key_Tab);
        compare(field.text, names);
        verify(!field.activeFocus);
    }

    function test_tags_keep_uncommitted_input_on_the_original_card_only() {
        const first = mkTask("tag draft");
        const second = mkTask("another tag owner");
        AppController.setTaskLocalTags(first, ["original"]);
        AppController.setTaskLocalTags(second, ["other"]);
        const doc = make();
        doc.open(first);
        const chip = findChild(doc, "task-doc-tags");
        chip.clicked();
        const field = findChild(doc, "task-doc-tags-field");
        tryCompare(field, "activeFocus", true);
        field.text = "#draft";
        doc.open(second);
        verify(!field.visible);
        chip.clicked();
        tryCompare(field, "activeFocus", true);
        compare(field.text.trim(), "#other");
        verify(doc.handleInputBack());
        verify(!field.visible && doc.opened);
        doc.open(first);
        chip.clicked();
        tryCompare(field, "activeFocus", true);
        compare(field.text, "#draft");
        findChild(doc, "task-doc-tags-cancel").clicked();
        chip.clicked();
        compare(field.text.trim(), "#original");
        compare(AppController.taskById(second).localTags[0].id, "other");
    }

    function test_profile_wide_tag_removal_needs_confirmation_and_is_not_resurrected() {
        const first = mkTask("profile tags one");
        const second = mkTask("profile tags two");
        const tag = "test-draft-" + Date.now();
        AppController.setTaskLocalTags(first, [tag]);
        AppController.setTaskLocalTags(second, [tag]);
        const doc = make();
        doc.open(first);
        findChild(doc, "task-doc-tags").clicked();
        const editor = findChild(doc, "task-doc-tags-editor");
        const entry = editor.catalog.find(t => t.id === tag);
        editor.askChange(entry, null);
        const confirm = findChild(editor, "task-doc-tag-confirm");
        tryCompare(confirm, "opened", true);
        compare(confirm.count, 2);
        keyClick(Qt.Key_Escape);
        tryCompare(confirm, "visible", false);
        compare(AppController.taskById(second).localTags.length, 1);
        editor.askChange(entry, null);
        tryCompare(confirm, "opened", true);
        findChild(confirm, "task-doc-tag-confirm-action").clicked();
        tryCompare(confirm, "visible", false);
        editor.commit();
        compare(AppController.taskById(first).localTags.length, 0);
        compare(AppController.taskById(second).localTags.length, 0);
    }

    function test_time_input_survives_refresh_and_changed_session_is_kept_separate() {
        const id = mkTask("session conflict");
        const other = mkTask("another session");
        const journal = createTemporaryQmlObject('import TodoCpp; TaskSessions { width: 285 }', host);
        verify(AppController.addTaskSession(id, new Date(2026, 9, 8, 8, 0, 5), new Date(2026, 9, 8, 9, 0, 23)));
        journal.taskId = id;
        const key = journal.sessions[0].id;
        journal.beginEdit(key);
        const field = findChild(journal, "task-doc-session-edit");
        tryCompare(field, "activeFocus", true);
        journal.submit();
        compare(AppController.taskSessions(id)[0].seconds, 3618);
        journal.beginEdit(key);
        field.text = "2026-10-08 10:00–10:37";
        journal.rev++;
        compare(field.text, "2026-10-08 10:00–10:37");
        verify(field.activeFocus);
        verify(AppController.updateTaskSession(id, key, new Date(2026, 9, 8, 8, 15), new Date(2026, 9, 8, 9, 0)));
        journal.rev++;
        verify(journal._changed);
        keyClick(Qt.Key_Return);
        compare(AppController.taskSessions(id).length, 1);
        compare(AppController.taskSessions(id)[0].seconds, 2700);
        keyClick(Qt.Key_Escape);
        verify(!journal._editId);
        journal.taskId = other;
        journal.beginEdit("new");
        compare(field.text, "");
        journal.taskId = id;
        journal.beginEdit(key);
        compare(field.text, "2026-10-08 10:00–10:37");
        verify(journal._changed);
        findChild(journal, "task-session-submit").clicked();
        compare(AppController.taskSessions(id).length, 2);
        compare(AppController.taskSessions(id)[0].seconds, 2220);
        journal.beginEdit(key);
        verify(!journal._changed);
        verify(field.text !== "2026-10-08 10:00–10:37");
    }

    function test_worklog_settings_open_the_missing_permission_without_enabling_it() {
        const dialog = createTemporaryQmlObject("import TodoCpp; WorklogDialog {}", host);
        const settings = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "trackerSettingsRequested" }', host);
        settings.target = AppController;
        const row = {id:"session", start:new Date(2026, 9, 8, 8, 0), end:new Date(2026, 9, 8, 9, 0), seconds:3600};
        const source = {issue:"TEAM-2", title:"Example", address:"first", active:true, write:false};
        compare(dialog.localInterval(row.start, row.end), I18n.fmtDateTime(row.start, "dayMonthYear") + "–" + I18n.fmtTime(row.end));
        const overnight = new Date(2026, 9, 9, 0, 0, 42);
        const label = dialog.localInterval(row.start, overnight);
        verify(label.includes(I18n.fmtDate(overnight, "dayMonthYear")) && label.includes(":42"), label);
        const id = mkTask("local session only");
        const saved = AppController.appSettingsJson;
        for (const [active, block, target] of [
            [true, "worklog.off", "int-write-worklog-jira"],
            [true, "worklog.paused", "int-card-jira"],
            [false, "", "int-card-jira"]
        ]) {
            settings.clear();
            dialog.show(id, row, [Object.assign({}, source, {active:active, writeBlock:block})]);
            tryCompare(dialog, "opened", true);
            const button = findChild(dialog, "worklog-settings");
            verify(button.visible && !dialog.canSend);
            if (block) compare(dialog.feedback, I18n.t(block));
            waitForRendering(dialog.contentItem);
            mouseClick(button);
            tryCompare(dialog, "visible", false);
            compare(settings.count, 1);
            compare(settings.signalArguments[0][0], "jira");
            compare(settings.signalArguments[0][1], target);
            compare(AppController.appSettingsJson, saved);
        }
        for (const [problem, message] of [["outsideFilter", "worklog.outside"], ["gone", "taskcard.gone.tip"]]) {
            const issue = Object.assign({}, source, {active:false});
            issue[problem] = true;
            dialog.show(id, row, [issue]);
            tryCompare(dialog, "opened", true);
            compare(dialog.feedback, I18n.t(message));
            verify(!findChild(dialog, "worklog-settings").visible && !dialog.canSend);
            dialog.close();
            tryCompare(dialog, "visible", false);
        }
        dialog.show(id, row, [Object.assign({}, source, {writeBlock:"worklog.readOnly"})]);
        tryCompare(dialog, "opened", true);
        verify(!findChild(dialog, "worklog-settings").visible && !dialog.canSend);
        compare(dialog.feedback, I18n.t("worklog.readOnly"));
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
    }

    function test_worklog_requires_explicit_target_and_ignores_late_results_after_close() {
        const id = mkTask("choose worklog source");
        const dialog = createTemporaryQmlObject("import TodoCpp; WorklogDialog {}", host);
        const row = {id:"session", start:new Date(2026, 9, 8, 8, 0), end:new Date(2026, 9, 8, 9, 0), seconds:3600};
        const a = {issue:"TEAM-2", title:"First project", url:"https://first.example.invalid/browse/TEAM-2",
                   address:"first", active:false, write:false};
        const b = {issue:"TEAM-2", title:"Second project", url:"https://second.example.invalid/browse/TEAM-2",
                   address:"second", active:false, write:false};
        dialog.show(id, row, [a, b]);
        tryCompare(dialog, "opened", true);
        const options = findChild(dialog, "worklog-source");
        compare(options.currentIndex, -1);
        verify(options.textAt(1).includes("second.example.invalid"));
        verify(!dialog.source.address && !dialog.canSend);
        options.activated(1);
        compare(dialog.source.address, "second");
        verify(!dialog.canSend && findChild(dialog, "worklog-settings").visible);
        dialog.busy = true;
        AppController.worklogResult(id, row.id, "first", {consent:"stale"}, "wrong destination");
        verify(!dialog.preview.consent);
        keyClick(Qt.Key_Escape);
        tryCompare(dialog, "visible", false);
        AppController.worklogResult(id, row.id, "second", {consent:"late"}, "late arrival");
        verify(!dialog.preview.consent && !dialog.canSend && !dialog.owner);
        verify(!dialog.session.id && !dialog.source.address);
    }

    SignalSpy { id: repeated; target: AppController; signalName: "openTaskRequested" }
    function test_repeat_keeps_a_long_title_and_rechecks_selected_content() {
        const id = mkTask("repeat title");
        const menu = createTemporaryQmlObject("import TodoCpp; TaskMenuHost {}", host);
        menu.taskId = id;
        repeated.clear();
        const overlay = tc.QQC.Overlay.overlay;
        const titleInput = () => findChild(overlay, "repeat-task-title");
        menu.repeatPlan();
        tryVerify(() => !!titleInput() && titleInput().activeFocus);
        const title = "Review ".repeat(100) + "🔍 End";
        let field = titleInput();
        field.text = title;
        compare(field.text, title);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !titleInput());
        menu.repeatPlan();
        tryVerify(() => !!titleInput() && titleInput().activeFocus);
        field = titleInput();
        compare(field.text, title);
        const source = AppController.taskById(id);
        source.title = "Renamed by another window";
        verify(AppController.saveTask(source));
        keyClick(Qt.Key_Return);
        compare(repeated.count, 0);
        verify(findChild(overlay, "repeat-task-problem").visible);
        compare(field.text, title);
        keyClick(Qt.Key_Return);
        tryCompare(repeated, "count", 1);
        const copy = repeated.signalArguments[0][0];
        tc.made.push(copy);
        compare(AppController.taskById(copy).title, title);
        compare(AppController.taskById(id).title, source.title);
    }

    function test_empty_journal_allows_a_year_boundary_and_rejects_normalised_clock_errors() {
        const id = mkTask("Cross-year work");
        const journal = createTemporaryQmlObject('import TodoCpp; TaskSessions { width: 420 }', host);
        journal.taskId = id;
        const add = findChild(journal, "task-doc-session-add");
        tryVerify(() => add.visible && add.width > 0);
        waitForPolish(journal);
        mouseClick(add);
        tryCompare(journal, "_editId", "new");
        verify(!journal._save("2026-02-31 08:00-10:00", "new"));
        verify(!journal._save("25:10-27:40", "new"));
        verify(!journal._save("13:10pm-01:40pm", "new"));
        verify(!journal._save("00:10am-1:20am", "new"));
        verify(!journal._save("23:55-23:55", "new"));
        verify(journal._save("2026-12-31 23:45-00:15", "new"));
        journal.rev++;
        compare(journal.sessions.length, 1);
        const entry = journal.sessions[0];
        compare(journal._span(entry), "2026-12-31 23:45–2027-01-01 00:15");
        compare(journal._labelSpan(entry), I18n.fmtDateTime(entry.start, "dayMonthYear") + "–"
            + I18n.fmtDateTime(entry.end, "dayMonthYear"));
        verify(journal._save("11:45pm-12:05 AM", entry.id));
        journal.rev++;
        compare(journal._span(journal.sessions[0]), "2026-12-31 23:45–2027-01-01 00:05");
        compare(journal.sessions[0].seconds, 1200);
    }

    function test_session_added_by_hand() {
        const id = mkTask("session probe");
        verify(AppController.addTaskSession(id, new Date(2026, 9, 8, 9, 0), new Date(2026, 9, 8, 10, 30)));
        const doc = make();
        doc.open(id);
        // Время may be folded (dogfood 2026-10-23): open it, and let the
        // panel slide in.
        doc.openBlock("time");
        wait(Theme.durMove + 100);
        const toggle = findChild(doc, "task-doc-sessions-toggle");
        tryVerify(() => toggle.visible, 1000);
        mouseClick(toggle);
        tryVerify(() => findChild(doc, "task-doc-session-0") !== null, 1000);
        compare(AppController.taskById(id).trackedSeconds, 5400);
    }

    function test_card_marks() {
        const card = createTemporaryQmlObject('import TodoCpp; TaskCardLocal { width: 300 }', host);
        verify(!card.hasContent, "an empty layer drew something");
        card.task = { checklist: { next: "write header", done: 1, total: 3 },
                      local: { notes: true, draft: true, tags: [{ id: "quick", color: "" }], trackerChanged: false },
                      estimateMinutes: 120, trackedSeconds: 12000 };
        verify(card.hasContent);
        compare(findChild(card, "tc-next-step").text, "→ write header");
        verify(findChild(card, "tc-has-notes").visible);
        verify(findChild(card, "tc-has-draft").visible);
        verify(!findChild(card, "tc-tracker-changed").visible);
        verify(card.tip.length > 0, "estimate vs spent missing from the tip");
        card.task = { checklist: { next: "", done: 3, total: 3 }, local: {} };
        verify(!card.hasContent, "all done and nothing local still drew");
    }

    function test_long_local_labels_and_keyboard_step_fit_a_narrow_card() {
        const id = mkTask("Small design review");
        const doc = make();
        doc.open(id);
        doc.startPlan();
        const input = findChild(doc, "cl-add");
        tryCompare(input, "activeFocus", true);
        input.text = "Check retry status";
        keyClick(Qt.Key_Return);
        tryCompare(AppController.taskChecklist(id), "length", 1);
        const step = AppController.taskChecklist(id)[0];
        doc.close();
        const card = createTemporaryQmlObject('import TodoCpp; TaskCardLocal { width: 168 }', host);
        card.task = { id: id, checklist: { next: step.text, nextId: step.id },
            local: { tags: [{id:"review-with-a-very-long-identifier-and-no-break-points"}] } };
        waitForRendering(card);
        const tag = findChild(card, "tc-local-tag-caption");
        tryCompare(tag, "truncated", true);
        verify(tag.mapToItem(card, tag.width, 0).x <= card.width + 1);
        const action = findChild(card, "tc-next-step-action");
        action.forceActiveFocus(Qt.TabFocusReason);
        tryCompare(action, "activeFocus", true);
        keyClick(Qt.Key_Space);
        tryVerify(() => AppController.taskChecklist(id)[0].done);
        AppController.undo();
        tryVerify(() => !AppController.taskChecklist(id)[0].done);
    }

}
