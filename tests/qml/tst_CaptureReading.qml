// Quick capture reads the line before Enter, and says so (APP-221 batch B2):
// a repeat has its chip (A2-21), the end of a range is in the "when" chip, and
// "also a meeting" answers to Ctrl+M, the hint line naming it and Tab
// (A2-14).
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "CaptureReading"
    when: windowShown
    visible: true
    width: 1000
    height: 700

    Item { id: host; anchors.fill: parent }

    function open() {
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup { }', host);
        verify(qc !== null);
        qc.open();
        tryVerify(() => qc.opened);
        const input = findChild(qc, "qc-input");
        input.forceActiveFocus();
        return qc;
    }

    function test_first_key_and_nested_choices_without_preparing_the_menus() {
        const owner = AppController.activeProfileId;
        const previous = AppController.captureDraftFor(owner);
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup { standalone: true }', host);
        const input = findChild(qc, "qc-input");
        verify(!!input);
        try {
            AppController.saveCaptureDraft(owner, {});
            qc.open();
            tryCompare(qc, "opened", true);
            verify(input.activeFocus);
            keyClick(Qt.Key_X);
            compare(input.text, "x");
            for (const name of ["qc-column-menu", "qc-profile-menu", "qc-pri-menu", "qc-preview-lines", "qc-when", "qc-repeat"])
                compare(findChild(qc, name), null, name + " was created for plain text");

            type(qc, "Check header p1 tomorrow 10:00");
            const priority = findChild(qc, "qc-priority");
            tryVerify(() => priority && priority.visible && priority.width > 0);
            compare(findChild(qc, "qc-pri-menu"), null);
            waitForRendering(priority);
            mouseClick(priority);
            const menu = findChild(qc, "qc-pri-menu");
            tryCompare(menu, "opened", true);
            mouseClick(menu.itemAt(2));
            tryCompare(qc, "_overridePriority", "P2");
            compare(priority.value, "P2");

            const column = findChild(qc, "qc-column");
            mouseClick(column);
            const choices = findChild(qc, "qc-column-menu");
            tryCompare(choices, "opened", true);
            verify(choices.count > 0);
            keyClick(Qt.Key_Escape);
            tryCompare(choices, "visible", false);
            verify(qc.opened);
            compare(input.text, "Check header p1 tomorrow 10:00");
            qc.close();
            tryCompare(qc, "visible", false);
            tryVerify(() => !findChild(qc, "qc-column-menu") && !findChild(qc, "qc-pri-menu"));
            qc.open();
            tryCompare(qc, "opened", true);
            verify(input.activeFocus);
            compare(qc._overridePriority, "P2");
        } finally {
            qc.close();
            tryCompare(qc, "visible", false);
            AppController.saveCaptureDraft(owner, previous);
        }
    }

    function test_activating_an_import_keeps_the_open_capture_and_last_note_edit_in_the_source_team() {
        const owner = AppController.activeProfileId;
        const previous = AppController.captureDraftFor(owner);
        const settings = AppController.appSettingsJson;
        const note = AppController.newNote("Import in progress");
        const source = "# Import in progress\n\nLocal edit";
        const capture = "Follow up with the API team";
        let other = "";
        let qc = null;
        try {
            const config = JSON.parse(settings || "{}");
            config.data = Object.assign({}, config.data || {}, { snapshotBeforeImport: false });
            AppController.appSettingsJson = JSON.stringify(config);
            AppController.saveCaptureDraft(owner, {});
            AppController.setNoteBody(note, source);
            const nv = createTemporaryQmlObject('import TodoCpp; NotesView { anchors.fill: parent }', host);
            nv._switchNoteMode("live");
            const live = findChild(nv, "notes-live");
            live.editLine(2, false);
            tryCompare(live.editor, "activeFocus", true);
            keyClick(Qt.Key_X);
            const typed = live.editor.text;
            compare(typed.toLowerCase(), "local editx");
            qc = tc.open();
            const input = findChild(qc, "qc-input");
            input.text = capture;
            compare(AppController.importProfileFromJson(JSON.stringify({profile:{
                id:"import-notes-" + Date.now(), name:"Imported notebook",
                notes:[{id:note, title:"Remote", body:"Incoming note"}], activeNoteId:note
            }}), true), "");
            other = AppController.activeProfileId;
            verify(other !== owner);
            tryCompare(qc, "visible", false);
            compare(AppController.captureDraftFor(other).text || "", "");
            compare(AppController.noteBody(note), "Incoming note");
            AppController.activeProfileId = owner;
            compare(AppController.noteBody(note), "# Import in progress\n\n" + typed);
            qc.open();
            tryCompare(qc, "opened", true);
            compare(input.text, capture);
        } finally {
            if (qc && qc.visible) {
                qc.close();
                tryCompare(qc, "visible", false);
            }
            AppController.activeProfileId = owner;
            if (other && other !== owner) AppController.deleteProfile(other);
            AppController.deleteNote(note);
            AppController.saveCaptureDraft(owner, previous);
            AppController.appSettingsJson = settings;
        }
    }

    function test_title_limit_keeps_whole_characters_and_the_description() {
        const now = new Date();
        const limit = AppController.captureParse("Probe", now).titleLimit;
        verify(limit > 0);
        for (const token of ["😀", "е\u0308", "👩‍💻", "   "]) {
            const title = "x".repeat(limit - 1) + token + "tail";
            const desc = "    ping()  ";
            const draft = AppController.quickTaskDraft(title + "\n" + desc, now, [], true);
            verify(draft.title.length < limit);
            compare(draft.title + draft.desc, title + "\n\n" + desc);
        }
    }

    function test_reserving_focus_is_optional_shows_the_actual_slot_and_can_be_skipped_for_just_one_card() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const oldSettings = AppController.appSettingsJson;
        const anchor = createTemporaryQmlObject('import QtQuick; Item { width: 215; y: 120; height: 510 }', host);
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup {}', host);
        const ids = [];
        qc.captured.connect((title, body, id) => ids.push(id));
        try {
            AppController.saveCaptureDraft(owner, {});
            AppController.appSettingsJson = "{}";
            qc.openIn("prog", anchor);
            tryCompare(qc, "opened", true);
            const offer = findChild(qc, "qc-focus-offer");
            const input = findChild(qc, "qc-input");
            input.text = "Review header";
            verify(!offer.visible);
            keyClick(Qt.Key_Return);
            tryCompare(input, "text", "");
            function plan(id) { return AppController.taskById(id).scheduledAt; }
            verify(!plan(ids[0]) || isNaN(plan(ids[0]).getTime()));
            qc.close();
            tryCompare(qc, "visible", false);

            AppController.appSettingsJson = JSON.stringify({calendar:{autoFocusBlock:true, focusBlockDuration:30}});
            qc.openIn("prog", anchor);
            tryCompare(qc, "opened", true);
            input.text = "Benchmark filter";
            tryCompare(offer, "visible", true);
            compare(offer.offer.minutes, 30);
            verify(offer.checked && offer.text.includes(I18n.fmtTime(offer.offer.start)));
            const shown = offer.offer.start.getTime();
            keyClick(Qt.Key_Return);
            tryCompare(input, "text", "");
            compare(ids.length, 2);
            compare(plan(ids[1]).getTime(), shown);
            tryVerify(() => offer.visible && offer.offer.start.getTime() !== shown);
            type(qc, "See replies tomorrow at 11:30");
            tryCompare(offer, "visible", false);
            type(qc, "Polish menu");
            tryCompare(offer, "visible", true);
            mouseClick(offer);
            verify(!offer.checked);
            let mode;
            qc.switchToFullRequested.connect((raw, status, profile, options) => { mode = {raw, status, profile, options}; });
            qc._requestSwitchToFull();
            verify(mode.options.skipFocus);
            const te = createTemporaryQmlObject("import TodoCpp; TaskEditor {}", host);
            const d = AppController.newTaskDraft(mode.status);
            d.title = mode.raw;
            te.showFor(d, mode.profile, mode.options);
            tryCompare(te, "opened", true);
            const full = findChild(te, "te-focus-offer");
            tryCompare(full, "visible", true);
            verify(!full.checked);
            verify(te._save(), te._error);
            ids.push(d.id);
            verify(!plan(d.id) || isNaN(plan(d.id).getTime()));
            te.close();
        } finally {
            qc.close();
            for (const id of ids) AppController.deleteTask(id);
            AppController.saveCaptureDraft(owner, old);
            AppController.appSettingsJson = oldSettings;
            AppController.clearPendingUndo();
        }
    }

    function test_insert_keeps_the_neighbour_on_resume_and_does_not_take_over_a_global_draft() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const first = AppController.newTaskDraft("todo");
        first.title = "Review header";
        verify(AppController.saveTask(first));
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup { }', host);
        const field = findChild(qc, "qc-input");
        const ids = [];
        qc.captured.connect((title, body, id) => ids.push(id));
        try {
            AppController.saveCaptureDraft(owner, {text:"Other idea", status:"todo"});
            qc.openBeside(first, true, true);
            tryCompare(qc, "opened", true);
            compare(field.text, "");
            verify(qc.inserting);
            const caption = findChild(qc, "qc-insertion");
            verify(caption.visible && caption.text.includes(first.id));
            field.text = "Follow-up line";
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            const draft = AppController.captureDraftFor(owner);
            compare(draft.beside.id, first.id);
            verify(draft.beside.below);
            compare(draft.previous.length, 1);
            qc.openBeside(first, true, true);
            tryCompare(qc, "opened", true);
            compare(field.text, "Follow-up line");
            keyClick(Qt.Key_Return);
            tryCompare(qc, "visible", false);
            compare(ids.length, 1);
            compare(AppController.taskById(ids[0]).status, "todo");
            compare(AppController.captureDraftFor(owner).text, "Other idea");
        } finally {
            qc.close();
            for (const id of ids) AppController.deleteTask(id);
            AppController.deleteTask(first.id);
            AppController.saveCaptureDraft(owner, old);
            AppController.clearPendingUndo();
        }
    }

    function test_column_entry_adds_in_place_and_does_not_consume_another_column_draft() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const box = createTemporaryQmlObject('import QtQuick; Item { width: 223; x: 700; y: 170; height: 410 }', host);
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup { }', host);
        const field = findChild(qc, "qc-input");
        const ids = [];
        qc.captured.connect((title, body, id) => ids.push(id));
        try {
            AppController.saveCaptureDraft(owner, {text:"First draft", status:"done", priority:"P3"});
            qc.openIn("todo", box);
            tryCompare(qc, "opened", true);
            compare(qc._status, "todo");
            compare(field.text, "");
            verify(qc.x + qc.width <= host.width);
            verify(qc.y >= box.y - 1);
            verify(findChild(qc, "qc-column-full").visible);
            for (let i = 0; i < 3; ++i) {
                field.text = "Review retry policy " + i;
                keyClick(Qt.Key_Return);
                tryCompare(field, "text", "");
                tryCompare(field, "activeFocus", true);
                compare(ids.length, i + 1);
                const task = AppController.taskById(ids[i]);
                compare(task.status, "todo");
                compare(task.title, "Review retry policy " + i);
            }
            field.text = "Fourth draft";
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            qc.openIn("todo", box);
            tryCompare(qc, "opened", true);
            compare(field.text, "Fourth draft");
            field.clear();
            qc.close();
            tryCompare(qc, "visible", false);
            qc.open();
            tryCompare(qc, "opened", true);
            compare(field.text, "First draft");
            compare(qc._overridePriority, "P3");
            verify(!qc.inColumn);
        } finally {
            qc.close();
            for (const id of ids) AppController.deleteTask(id);
            AppController.saveCaptureDraft(owner, old);
            AppController.clearPendingUndo();
        }
    }

    function test_repeated_prefill_keeps_the_current_column_draft_and_older_entries_in_order() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const anchor = createTemporaryQmlObject("import QtQuick; Item { width: 290; height: 250 }", host);
        const qc = createTemporaryQmlObject("import TodoCpp; QuickCapturePopup {}", host);
        const input = findChild(qc, "qc-input");
        try {
            AppController.saveCaptureDraft(owner, {text:"Earlier", status:"done"});
            qc.openIn("todo", anchor);
            tryCompare(qc, "opened", true);
            verify(qc.inColumn);
            input.text = "Column draft";
            qc._literal = true;
            qc.openWithText("From Companion");
            tryCompare(input, "text", "From Companion");
            verify(!qc.inColumn);
            verify(!qc.widgetRequest);
            compare(qc._previousDrafts.map(d => d.text).join("|"), "Column draft|Earlier");
            compare(qc._previousDrafts[0].status, "todo");
            verify(qc._previousDrafts[0].literal);
            qc._overridePriority = "P3";
            qc.openWithText(input.text);
            compare(qc._overridePriority, "P3");
            compare(qc._previousDrafts.map(d => d.text).join("|"), "Column draft|Earlier");
            qc.openWithCarry("Transferred", "done", "", {literal:true});
            tryCompare(input, "text", "Transferred");
            compare(qc._status, "done");
            verify(qc._literal);
            compare(qc._previousDrafts.map(d => d.text).join("|"), "From Companion|Column draft|Earlier");
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            const saved = AppController.captureDraftFor(owner);
            compare(saved.text, "Transferred");
            compare(saved.previous[0].priority, "P3");
        } finally {
            qc.close();
            AppController.saveCaptureDraft(owner, old);
        }
    }

    function test_palette_draft_resumes_before_the_interrupted_task() {
        const owner = AppController.activeProfileId;
        const old = AppController.captureDraftFor(owner);
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup { }', host);
        const field = findChild(qc, "qc-input");
        let taskId = "";
        qc.captured.connect((title, body, id) => { taskId = id; });
        try {
            AppController.saveCaptureDraft(owner, {text: "Keep error context", priority: "P3", literal: true});
            qc.openWithText("Check replay");
            tryCompare(qc, "opened", true);
            field.text = "Check replay once";
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            compare(AppController.captureDraftFor(owner).text, field.text);
            qc.open();
            tryCompare(qc, "opened", true);
            compare(field.text, "Check replay once");
            keyClick(Qt.Key_Return);
            tryVerify(() => !!taskId);
            tryCompare(qc, "visible", false);
            qc.open();
            tryCompare(qc, "opened", true);
            compare(field.text, "Keep error context");
            compare(qc._overridePriority, "P3");
            verify(qc._literal);
        } finally {
            qc.close();
            if (taskId) AppController.deleteTask(taskId);
            AppController.saveCaptureDraft(owner, old);
            AppController.clearPendingUndo();
        }
    }

    function test_key_alone_is_a_local_title_and_never_replaces_an_existing_task() {
        const key = "CXQ-739201";
        const fresh = AppController.quickTaskDraft(key);
        compare(fresh.title, key);
        verify(fresh.id && fresh.id !== key);
        const original = AppController.newTaskDraft("todo");
        original.id = key;
        original.title = "Existing task";
        verify(AppController.saveTask(original));
        try {
            const parsed = AppController.captureParse(key);
            compare(parsed.title, key);
            compare(parsed.ticketMatches.length, 1);
            compare(parsed.ticketMatches[0].id, key);
            const other = AppController.quickTaskDraft(key);
            verify(other.id !== key);
            compare(other.title, key);
            compare(AppController.taskById(key).title, original.title);
        } finally {
            AppController.deleteTask(key);
            AppController.clearPendingUndo();
        }
    }

    function test_literal_stays_local_across_escape_and_form_switch() {
        const owner = AppController.activeProfileId;
        const keep = AppController.captureDraftFor(owner);
        const other = AppController.createProfile("ElsewhereLiteral", "");
        const text = "remind me timeout 15m PAY-291701 #ops p0 +ElsewhereLiteral // build";
        let taskId = "";
        try {
            AppController.activeProfileId = owner;
            AppController.saveCaptureDraft(owner, {});
            const qc = open();
            type(qc, text);
            const literal = findChild(qc, "qc-literal");
            tryVerify(() => literal.visible);
            mouseClick(literal);
            tryCompare(qc, "_literal", true);
            compare(qc._title, text);
            compare(qc._targetId, owner);
            compare(qc._parsed.marks.length, 0);
            verify(!findChild(qc, "reminder-capture").active);
            keyClick(Qt.Key_Escape);
            tryCompare(qc, "visible", false);
            const resumed = open();
            compare(resumed._title, text);
            verify(resumed._literal);
            let carried;
            resumed.switchToFullRequested.connect((raw, status, profile, options) => { carried = {raw, status, profile, options}; });
            resumed._requestSwitchToFull();
            verify(!!carried && carried.options.literal && carried.raw === text);
            const te = createTemporaryQmlObject("import TodoCpp; TaskEditor {}", host);
            const draft = AppController.newTaskDraft(carried.status);
            draft.title = carried.raw;
            te.showFor(draft, carried.profile, carried.options);
            tryCompare(te, "opened", true);
            verify(te.isDirty(), "quick input needs saving before another character is typed");
            te.requestClose();
            const prompt = findChild(te, "te-discard-prompt");
            tryCompare(prompt, "opened", true);
            prompt.dismissTop();
            tryCompare(prompt, "visible", false);
            compare(findChild(te, "te-title").text, text);
            compare(te._titleChips.length, 0);
            compare(te._targetProfileId, owner);
            verify(te._save(), te._error);
            taskId = draft.id;
            const t = AppController.taskById(taskId);
            compare(t.title, text);
            verify(!t.reminder && !t.estimateMinutes && !t.labels.length);
            verify(t.priority !== "P0");
            compare(AppController.activeProfileId, owner);
        } finally {
            AppController.activeProfileId = owner;
            if (taskId) AppController.deleteTask(taskId);
            if (other) AppController.deleteProfile(other);
            AppController.saveCaptureDraft(owner, keep);
            AppController.clearPendingUndo();
        }
    }

    function test_full_only_fields_require_consent_to_switch() {
        const te = createTemporaryQmlObject("import TodoCpp; TaskEditor { canSwitchToQuick: true }", host);
        const draft = AppController.newTaskDraft("");
        draft.title = "Check retry";
        draft.desc = "    run()\n";
        te.showFor(draft);
        tryCompare(te, "opened", true);
        const due = findChild(te, "te-deadline");
        due.text = "tomorrow";
        let carried = "";
        te.switchToQuickRequested.connect((raw, status, profile, options) => { carried = raw; });
        te._requestSwitchToQuick();
        const prompt = findChild(te, "te-discard-prompt");
        tryCompare(prompt, "opened", true);
        verify(prompt.switching);
        verify(!findChild(te, "te-dirty-save").visible);
        prompt.dismissTop();
        tryCompare(prompt, "visible", false);
        compare(carried, "");
        compare(due.text, "tomorrow");
        verify(te.opened);
        te._requestSwitchToQuick();
        tryCompare(prompt, "opened", true);
        findChild(te, "te-dirty-discard").clicked();
        tryCompare(te, "visible", false);
        compare(carried, "Check retry\n    run()\n");
    }

    function test_checklist_alone_is_dirty_and_save_keeps_the_unfinished_line() {
        const te = createTemporaryQmlObject("import TodoCpp; TaskEditor { canSwitchToQuick: true }", host);
        const draft = AppController.newTaskDraft("");
        draft.title = "Read logs";
        te.showFor(draft);
        tryCompare(te, "opened", true);
        const field = findChild(te, "te-checklist-add");
        field.text = "Verify timestamps";
        verify(te.isDirty());
        te._requestSwitchToQuick();
        const prompt = findChild(te, "te-discard-prompt");
        tryCompare(prompt, "opened", true);
        prompt.dismissTop();
        tryCompare(prompt, "visible", false);
        try {
            keyClick(Qt.Key_Return, Qt.ControlModifier);
            tryCompare(te, "visible", false);
            compare(AppController.taskChecklistText(draft.id), "- Verify timestamps");
        } finally {
            if (AppController.taskById(draft.id).id) AppController.deleteTask(draft.id);
            AppController.clearPendingUndo();
        }
    }

    function test_quick_task_literal_paste_preview_and_click_share_the_same_text() {
        const owner = AppController.activeProfileId;
        const keep = AppController.captureDraftFor(owner);
        const raw = "timeout 15m #ops // measured\n    retry()  ";
        let taskId = "";
        try {
            AppController.saveCaptureDraft(owner, {});
            const qc = open();
            type(qc, raw);
            qc.captured.connect((title, body, id) => taskId = id);
            findChild(qc, "qc-literal").clicked();
            compare(qc._title, raw.split("\n")[0]);
            compare(qc._parsed.desc, "    retry()  ");
            const save = findChild(qc, "qc-submit");
            waitForRendering(save);
            mouseClick(save);
            tryVerify(() => qc._askLines);
            verify(qc._batchRows.every(row => row.literal && row.kind === "task" && !row.canBook));
            const one = findChild(qc, "qc-lines-one");
            waitForRendering(one);
            mouseClick(one);
            tryVerify(() => !!taskId);
            const t = AppController.taskById(taskId);
            compare(t.title, raw.split("\n")[0]);
            compare(t.desc, "    retry()  ");
            verify(!t.labels.length);
        } finally {
            if (taskId) AppController.deleteTask(taskId);
            AppController.saveCaptureDraft(owner, keep);
            AppController.clearPendingUndo();
        }
    }

    function test_add_and_continue_recovers_the_destination_profiles_parked_draft() {
        const home = AppController.activeProfileId;
        const saved = AppController.captureDraftFor(home);
        const other = AppController.createProfile("ContinueProfile");
        let qc = null;
        try {
            verify(AppController.saveCaptureDraft(other, {text:"Follow up with QA", priority:"P3"}));
            AppController.activeProfileId = home;
            verify(AppController.saveCaptureDraft(home, {}));
            qc = tc.open();
            tc.type(qc, "Check deployment stats +ContinueProfile");
            compare(qc._targetId, other);
            keyClick(Qt.Key_Return, Qt.ControlModifier | Qt.ShiftModifier);
            tryCompare(AppController, "activeProfileId", other);
            const input = findChild(qc, "qc-input");
            tryCompare(input, "text", "Follow up with QA");
            compare(qc._overridePriority, "P3");
            qc.close();
            tryCompare(qc, "visible", false);
            compare(AppController.captureDraftFor(other).text, "Follow up with QA");
            compare(AppController.captureDraftFor(other).priority, "P3");
        } finally {
            if (qc) qc.close();
            AppController.activeProfileId = home;
            AppController.saveCaptureDraft(home, saved);
            AppController.deleteProfile(other);
        }
    }
    function type(qc, text) {
        const input = findChild(qc, "qc-input");
        input.text = text;
        input.cursorPosition = text.length;
        qc._refreshPreview();
    }
    function hints(qc) {
        const out = [];
        (function walk(it) {
            if (!it) return;
            if (it.objectName === "qc-keys-hint") {
                for (const c of it.children) if (c.text !== undefined) out.push(c.text);
                return;
            }
            for (const k of it.children || []) walk(k);
        })(qc.contentItem);
        return out;
    }

    function test_scheduled_task_with_label_and_priority_takes_one_enter_data() {
        return [
            { tag: "en", title: "Review the refund fix", when: "tomorrow" },
            { tag: "ru", title: "Проверить возврат", when: "завтра" }
        ];
    }

    function test_scheduled_task_with_label_and_priority_takes_one_enter(data) {
        const owner = AppController.activeProfileId;
        const keep = AppController.captureDraftFor(owner);
        let id = "";
        try {
            AppController.saveCaptureDraft(owner, {});
            const qc = open();
            qc.captured.connect((title, body, taskId) => id = taskId);
            const target = new Date();
            target.setDate(target.getDate() + 1);
            target.setHours(10, 0, 0, 0);
            type(qc, data.title + " #api p1 " + data.when + " 10:00");
            tryCompare(qc, "_title", data.title);
            keyClick(Qt.Key_Return);
            tryVerify(() => !!id);
            const saved = AppController.taskById(id);
            compare(saved.title, data.title);
            compare(saved.priority, "P1");
            compare(saved.labels.length, 1);
            compare(saved.labels[0].id, "api");
            verify(saved.scheduledHasTime);
            compare(saved.scheduledAt.getTime(), target.getTime());
        } finally {
            if (id) AppController.deleteTask(id);
            AppController.saveCaptureDraft(owner, keep);
            AppController.clearPendingUndo();
        }
    }

    function test_a_repeat_has_its_chip_before_enter() {
        const qc = open();
        type(qc, "Отчёт каждый понедельник");
        const chip = findChild(qc.contentItem, "qc-repeat");
        verify(chip !== null);
        verify(chip.visible, "no repeat chip");
        verify(chip.value.length > 0);
        type(qc, "Отчёт в понедельник");
        verify(!chip.visible, "a one-off is not a repeat");
        qc.close();
    }

    function test_the_when_chip_keeps_the_end_of_a_range() {
        const qc = open();
        type(qc, "release tomorrow 23:00-01:00");
        const chip = findChild(qc.contentItem, "qc-when");
        verify(chip.visible);
        verify(chip.value.indexOf("–") >= 0, "the end is dropped: " + chip.value);
        qc.close();
    }

    function test_tab_never_turns_a_meeting_or_multi_line_paste_into_a_plain_task() {
        const qc = open();
        const field = findChild(qc, "qc-input");
        const before = AppController.tasks.rowCount();
        type(qc, "release candidate tomorrow 9:00-10:00");
        keyClick(Qt.Key_M, Qt.ControlModifier);
        verify(findChild(qc, "qc-meeting").checked);
        compare(findChild(qc, "qc-submit").text, I18n.t("capture.addMeeting"));
        tryVerify(() => !hints(qc).includes(I18n.t("capture.hint.tab")));
        keyClick(Qt.Key_Tab);
        verify(qc.visible);
        compare(AppController.tasks.rowCount(), before);
        field.forceActiveFocus();
        keyClick(Qt.Key_M, Qt.ControlModifier);
        type(qc,"first record\nsecond record");
        qc._pastedLines = true;
        keyClick(Qt.Key_Tab);
        verify(qc.visible);
        compare(field.text,"first record\nsecond record");
        compare(AppController.tasks.rowCount(), before);
        field.clear();
        qc.close();
    }

    function test_ctrl_m_makes_it_a_meeting() {
        const qc = open();
        type(qc, "call with anna capturereading tomorrow 9:00-10:00");
        const box = findChild(qc.contentItem, "qc-meeting");
        verify(box.visible);
        verify(!box.checked);
        verify(box.checkable);
        compare(box.icon, "plus");
        const action = findChild(qc, "qc-submit");
        compare(action.text, I18n.t("capture.addTask"));
        verify(hints(qc).indexOf(I18n.t("capture.hint.meeting").arg(AppController.keyText("Ctrl+M"))) >= 0,
               "the hint line does not name the meeting key");
        verify(hints(qc).indexOf(I18n.t("capture.hint.tab")) >= 0, "the hint line does not name Tab");
        keyClick(Qt.Key_M, Qt.ControlModifier);
        verify(box.checked, "Ctrl M did not tick the meeting");
        compare(box.icon, "check");
        compare(action.text, I18n.t("capture.addMeeting"));
        keyClick(Qt.Key_M, Qt.ControlModifier);
        verify(!box.checked, "Ctrl M did not untick it");
        compare(action.text, I18n.t("capture.addTask"));
        compare(findChild(qc, "qc-input").text, "call with anna capturereading tomorrow 9:00-10:00", "Ctrl M typed into the line");
        // With no time there is no meeting: Ctrl M says why.
        type(qc, "capturereading no time");
        keyClick(Qt.Key_M, Qt.ControlModifier);
        verify(!box.visible);
        compare(qc._hint, I18n.t("capture.meeting.needTime"));
        qc.close();
    }

    function test_shift_up_selects_the_line_while_a_suggestion_is_visible() {
        const owner = AppController.activeProfileId;
        const taskDraft = AppController.captureDraftFor(owner);
        const noteDraft = AppController.quickNoteDraft();
        const raw = "Review @samprobe";
        let dialog = null;
        try {
            AppController.saveCaptureDraft(owner, {});
            AppController.setQuickNoteDraft("", "", "", owner);
            for (const note of [false, true]) {
                dialog = createTemporaryQmlObject(note ? 'import TodoCpp; QuickCaptureNotesPopup {}'
                                                        : 'import TodoCpp; QuickCapturePopup {}', host);
                dialog.open();
                tryCompare(dialog, "opened", true);
                const field = findChild(dialog, note ? "quicknote-editor" : "qc-input");
                const suggestions = findChild(dialog, "mention-autocomplete");
                field.forceActiveFocus();
                field.text = raw;
                field.cursorPosition = raw.length;
                tryVerify(() => suggestions.isOpen);
                keyClick(Qt.Key_Up, Qt.ShiftModifier);
                compare(field.selectedText, raw);
                compare(field.text, raw);
                dialog.close();
                tryCompare(dialog, "visible", false);
            }
        } finally {
            if (dialog) dialog.close();
            AppController.saveCaptureDraft(owner, taskDraft);
            AppController.setQuickNoteDraft(noteDraft.text || "", noteDraft.attachId || "", noteDraft.label || "",
                                            owner, !!noteDraft.forceNew, noteDraft.targetId || "");
        }
    }

    function test_ctrl_tab_keeps_a_partial_mention_when_switching_to_the_form() {
        const owner = AppController.activeProfileId;
        const previous = AppController.captureDraftFor(owner);
        const draft = AppController.newPersonDraft();
        draft.name = "Viktorcapswitch";
        draft.id = AppController.suggestPersonId(draft.name);
        draft.state = "idle";
        verify(AppController.savePerson(draft));
        let qc = null;
        try {
            AppController.saveCaptureDraft(owner, {});
            qc = open();
            const typed = "Ask @viktorcapsw";
            const before = AppController.tasks.rowCount();
            const suggestions = findChild(qc, "mention-autocomplete");
            const switched = [];
            qc.switchToFullRequested.connect(text => switched.push(text));
            type(qc, typed);
            tryVerify(() => suggestions.isOpen);
            tryVerify(() => hints(qc).includes(I18n.t("capture.hint.pickSuggestion")));
            verify(!hints(qc).includes(I18n.t("capture.hint.tab")));
            keyClick(Qt.Key_Tab, Qt.ControlModifier);
            tryCompare(qc, "visible", false);
            compare(switched.length, 1);
            compare(switched[0], typed);
            compare(AppController.tasks.rowCount(), before);
        } finally {
            if (qc) qc.close();
            AppController.deletePerson(draft.id);
            AppController.saveCaptureDraft(owner, previous);
        }
    }

    // Dogfood 2026-10-16: Enter on "@vik" with Viktor in the list picks
    // Viktor, as in a messenger, and the line stays open; it created the
    // task with the half-typed name.
    function test_enter_picks_the_person() {
        const draft = AppController.newPersonDraft();
        draft.name = "Viktorcapread";
        draft.id = AppController.suggestPersonId(draft.name);
        draft.state = "idle";
        verify(AppController.savePerson(draft));
        const qc = open();
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "captured" }', host);
        spy.target = qc;
        try {
            const input = findChild(qc, "qc-input");
            type(qc, "write @viktorcapr");
            tryVerify(() => input.text.length > 0);
            keyClick(Qt.Key_Return);
            wait(50);
            compare(spy.count, 0, "Enter created the task with a half-typed name");
            verify(qc.opened);
            verify(input.text.indexOf("@" + draft.id + " ") >= 0, input.text);
        } finally {
            qc.close();
            AppController.deletePerson(draft.id);
        }
    }

    // APP-319: "напомни в 15:00" shows its own chip before Enter. Since the
    // reminder to self (dogfood 2026-10-22) "remind me" makes the line one,
    // and its preview says when; "reminder at 3pm" keeps the task's chip.
    function test_a_reminder_has_its_chip() {
        const qc = open();
        type(qc, "call the bank remind me at 3pm");
        const rc = findChild(qc, "reminder-capture");
        tryVerify(() => rc.visible, 1000, "no reminder preview");
        verify(findChild(rc, "reminder-chip-text").text.indexOf(I18n.fmtTime(new Date(2026, 0, 1, 15, 0))) >= 0);
        type(qc, "call the bank reminder at 3pm");
        const chip = findChild(qc, "qc-remind");
        verify(chip !== null);
        tryVerify(() => chip.visible, 1000, "no remind chip");
        qc.close();
    }

    function test_ctrl_m_books_the_cursor_line_and_escape_keeps_the_review() {
        const qc = open();
        const tasks = AppController.tasks.rowCount();
        const meetings = AppController.events.rowCount();
        const lines = "First tomorrow 09:00\n\nSecond tomorrow 11:00\nThird tomorrow 15:00";
        type(qc, lines);
        const input = findChild(qc, "qc-input");
        input.cursorPosition = lines.indexOf("Second") + 3;
        input.forceActiveFocus();
        keyClick(Qt.Key_Return);
        tryVerify(() => qc._askLines);
        compare(qc._batchCursor, 1);
        keyClick(Qt.Key_M, Qt.ControlModifier);
        compare(qc._batchRows.length, 3);
        verify(!qc._batchRows[0].book && qc._batchRows[1].book && !qc._batchRows[2].book);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !qc.visible);
        compare(AppController.tasks.rowCount(), tasks);
        compare(AppController.events.rowCount(), meetings);
        const reopened = open();
        tryVerify(() => reopened._askLines);
        compare(findChild(reopened, "qc-input").text, lines);
        verify(!reopened._batchRows[0].book && reopened._batchRows[1].book && !reopened._batchRows[2].book);
        keyClick(Qt.Key_Return);
        tryVerify(() => !reopened.visible);
        compare(AppController.tasks.rowCount(), tasks + 3);
        compare(AppController.events.rowCount(), meetings + 1);
        verify(!AppController.captureDraftFor(AppController.activeProfileId).text);
        AppController.undo();
    }

    function test_an_overnight_preview_is_reviewed_before_saving_tasks_or_meetings() {
        const qc = open();
        const baseline = AppController.events.rowCount();
        const taskCount = AppController.tasks.rowCount();
        type(qc, "Check build tomorrow 09:00\nRelease sync tomorrow 11:30-12:15");
        qc._submitFromKey(false);
        verify(qc._askLines);
        const yesterday = new Date();
        yesterday.setDate(yesterday.getDate() - 1);
        qc._prepareBatch(yesterday);
        qc._batchRows[1].book = true;
        const first = qc._batchRows[1].at;
        qc._submitEachLine();
        compare(AppController.tasks.rowCount(), taskCount);
        compare(AppController.events.rowCount(), baseline);
        verify(qc._askLines && qc._batchRows[1].book);
        verify(first.getTime() < qc._batchRows[1].at.getTime());
        compare(qc._hint, I18n.t("capture.reviewChanges"));
        qc._submitEachLine();
        tryVerify(() => !qc.visible);
        compare(AppController.tasks.rowCount(), taskCount + 2);
        compare(AppController.events.rowCount(), baseline + 1);
        AppController.undo();
    }

    function test_a_mixed_paste_can_book_one_chosen_row_without_booking_the_other_times() {
        const qc = open();
        const baseline = AppController.events.rowCount();
        const taskCount = AppController.tasks.rowCount();
        type(qc, "Check build tomorrow 09:00\nRelease sync tomorrow 11:30-12:15\nSend notes tomorrow 17:15");
        qc._submitFromKey(false);
        tryVerify(() => qc._askLines);
        const rows = findChild(qc, "qc-preview-lines");
        tryVerify(() => rows.visible && rows.itemAtIndex(1) !== null);
        const box = findChild(rows.itemAtIndex(1), "qc-line-meeting-1");
        tryVerify(() => !!box && box.visible && box.width > 0);
        waitForRendering(box);
        mouseClick(box);
        verify(qc._batchRows[1].book);
        qc._submitEachLine();
        tryVerify(() => !qc.visible);
        compare(AppController.tasks.rowCount(), taskCount + 3);
        compare(AppController.events.rowCount(), baseline + 1);
        AppController.undo();
        compare(AppController.tasks.rowCount(), taskCount);
        compare(AppController.events.rowCount(), baseline);
    }

    function test_ctrl_m_then_enter_books_the_meeting() {
        const qc = open();
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "captured" }', host);
        spy.target = qc;
        const owner = AppController.activeProfileId;
        const day = new Date();
        day.setDate(day.getDate() + 1);
        type(qc, "sync capturereading tomorrow 9:00-10:00");
        keyClick(Qt.Key_M, Qt.ControlModifier);
        keyClick(Qt.Key_Return);
        tryVerify(() => spy.count === 1);
        const title = String(spy.signalArguments[0][0]);
        const taskId = String(spy.signalArguments[0][2]);
        const events = AppController.eventOccurrences(day, day).filter(o => o.taskId === taskId);
        try {
            compare(AppController.activeProfileId, owner);
            compare(AppController.taskById(taskId).id, taskId);
            compare(events.length, 1, title);
            const booked = AppController.eventById(events[0].masterId || events[0].id);
            compare(booked.profileId, owner);
            compare(booked.start, 9);
            compare(booked.end, 10);
            compare(title, AppController.profileById(owner).name + " · " + I18n.t("quick.done.meeting." + booked.type));
        } finally {
            for (const event of events) AppController.deleteEvent(event.masterId || event.id);
            AppController.deleteTask(taskId);
        }
    }

    // F1-new-4: a repeating capture made a meeting too books a repeating
    // meeting, the rule of its task, not one on the first day only.
    function test_a_repeating_meeting_repeats() {
        const qc = open();
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "captured" }', host);
        spy.target = qc;
        type(qc, "capreading sync every 2 weeks on mon 15:00");
        keyClick(Qt.Key_M, Qt.ControlModifier);
        keyClick(Qt.Key_Return);
        tryVerify(() => spy.count === 1);
        const taskId = String(spy.signalArguments[0][2]);
        compare(AppController.taskById(taskId).recurrence, "every:2:week");
        const from = new Date();
        const to = new Date(from.getFullYear(), from.getMonth(), from.getDate() + 40);
        const occ = AppController.eventOccurrences(from, to).filter(o => o.taskId === taskId);
        verify(occ.length >= 2, "the meeting is booked once: " + occ.length);
        const master = AppController.eventById(occ[0].masterId || occ[0].id);
        compare(master.rrule, "FREQ=WEEKLY;INTERVAL=2");
        AppController.deleteEvent(master.id);
        AppController.deleteTask(taskId);
    }

    // A6-6: "UTC-5" is a zone said with the time, not a ticket key; the
    // whole app path (meta first, then the date) moves 15:00 there to here.
    function test_a_zone_offset_is_read_with_the_time() {
        const ref = new Date(2026, 9, 12, 10, 0);
        for (const zone of ["UTC-5", "GMT-5", "UTC-05:00"]) {
            const p = AppController.captureParse("call tue 15:00 " + zone, ref, []);
            compare(p.ticketKey, "", zone + " is not a ticket");
            compare(p.title, "call", zone);
            verify(p.whenHasTime, zone);
            const utc = new Date(Date.UTC(2026, 9, 13, 20, 0));
            compare(p.when.getTime(), utc.getTime(), zone + " is 20:00 UTC");
        }
        const et = AppController.captureParse("review tue 3pm ET", ref, []);
        compare(et.title, "review");
        compare(et.when.getTime(), new Date(Date.UTC(2026, 9, 13, 19, 0)).getTime(), "3pm EDT is 19:00 UTC");
    }

    // REG-1: lengths and "daily" inside an ordinary title stay in it.
    function test_title_words_are_not_lengths_or_repeats() {
        const ref = new Date(2026, 9, 12, 10, 0);
        for (const text of ["Fix 2h timeout", "Increase 30 min cache TTL", "Fix daily standup bot"]) {
            const p = AppController.captureParse(text, ref, []);
            compare(p.title, text);
            compare(p.estimateMinutes, 0, text);
            compare(p.recurrence, "", text);
        }
    }
}
