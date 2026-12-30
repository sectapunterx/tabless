// TaskEditor: regressions for two edit-path bugs.
//  (1) Delete keyed off the live editable idField instead of the stable
//      open-time id, so editing the id then hitting Delete was a silent no-op
//      (deleteTask misses, popup closes as if it worked).
//  (2) The recurrence dropdown lacked every:sat / every:sun, so a weekend
//      recurrence (which the chrono parser emits) mapped to "None" on open and
//      was overwritten to "" on save — silent data loss on edit.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TaskEditor"
    when: windowShown
    visible: true
    width: 520
    height: 640

    Item { id: host; anchors.fill: parent }

    function make(qml) {
        const o = createTemporaryQmlObject(qml, host);
        verify(o !== null);
        return o;
    }

    function taskExists(id) {
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++)
            if (String(m.data(m.index(i, 0), Qt.UserRole + 1)) === id) return true;
        return false;
    }

    // Delete must target root._originalId (the id captured when the editor
    // opened), not idField.text which the user can edit. Reproduces the silent
    // no-op: edit the id field, delete, and the ORIGINAL row must still be gone.
    function test_delete_uses_original_id_not_edited_field() {
        const draft = AppController.newTaskDraft("todo");
        draft.title = "te delete probe";
        AppController.saveTask(draft);
        const origId = draft.id;
        verify(taskExists(origId), "seed task must exist before delete");

        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.taskById(origId));   // opens as an existing task

        const idField = findChild(te, "te-id");
        verify(idField !== null, "te-id not found");
        idField.text = "ZZZ-999";                     // user edits the id, no Save

        const del = findChild(te, "te-delete");
        verify(del !== null, "te-delete not found");
        // Emit the button's clicked() — runs the exact onClicked handler a real
        // click would, deterministically (avoids offscreen Popup hit-testing).
        del.clicked();

        verify(!taskExists(origId),
               "Delete must remove the opened task by its original id");

        // Cleanup in case the fix regressed and the row survived.
        if (taskExists(origId)) AppController.deleteTask(origId);
    }

    // A task opened with a weekend recurrence must round-trip: the value Save
    // would write (recurBox._vals[currentIndex]) equals the opened recurrence,
    // not "" (which the missing sat/sun options collapsed it to).
    function test_recurrence_weekend_roundtrips() {
        const te = make('import TodoCpp; TaskEditor { }');
        const rec = findChild(te, "te-recurrence");
        verify(rec !== null, "te-recurrence not found");
        verify(rec._vals.indexOf("every:sat") >= 0, "every:sat must be an option");
        verify(rec._vals.indexOf("every:sun") >= 0, "every:sun must be an option");

        te.showFor({ id: "", title: "sat probe", recurrence: "every:sat", _isNew: true });
        compare(rec._vals[rec.currentIndex], "every:sat",
                "Saturday recurrence must survive open->save round-trip");

        te.showFor({ id: "", title: "sun probe", recurrence: "every:sun", _isNew: true });
        compare(rec._vals[rec.currentIndex], "every:sun",
                "Sunday recurrence must survive open->save round-trip");
        te.close();
    }

    // A synced ticket's id is lowercase by construction ("github-1234", built
    // from the provider id). The field used to uppercase it on open, so simply
    // opening a ticket and pressing Save re-keyed the row to GITHUB-1234 — a
    // rename the user never asked for, and a data loss if that id was taken.
    function test_opening_a_synced_ticket_does_not_rewrite_its_id() {
        const te = make('import TodoCpp; TaskEditor { }');
        const idField = findChild(te, "te-id");
        verify(idField !== null, "te-id not found");

        te.showFor({ id: "github-1234", title: "Fix the crash", _isNew: false });
        compare(idField.text, "github-1234", "the editor rewrote a synced ticket's id on open");
        te.close();
    }

    // …while a hand-typed new id still gets canonicalised.
    function test_a_new_id_is_still_uppercased_as_the_user_types() {
        const te = make('import TodoCpp; TaskEditor { }');
        const idField = findChild(te, "te-id");
        te.showFor({ id: "", title: "fresh", _isNew: true });
        idField.text = "lte-9000";
        compare(idField.text, "LTE-9000");
        te.close();
    }

    // Existing issues open in TaskDocument. Serve a real imported task
    // locally, without connecting an account or writing to the tracker.
    function test_tracker_details_follow_the_document_and_profile() {
        const original = AppController.activeProfileId;
        const settings = AppController.appSettingsJson;
        const doc = make('import TodoCpp; TaskDocument { width: parent.width; height: parent.height }');
        doc.windowWidth = host.width;
        let imported = "";
        try {
            const s = JSON.parse(settings || "{}");
            delete s.taskBlocksFolded;
            AppController.appSettingsJson = JSON.stringify(s);
            const project = "tracker-details";
            AppController.importProfileFromJson(JSON.stringify({profile:{
                id: project, name: "Tracker details", color: "#5cc2dd",
                statuses:[{id:"todo",name:"To Do",color:"#888888"},{id:"done",name:"Done",color:"#888888"}],
                tasks:[{id:"TE-1", title:"Source facts", status:"todo", priority:"P2",
                        externalId:"EDT-1", externalProvider:"jira",
                        externalUrl:"https://jira.example.invalid/browse/EDT-1",
                        externalMeta:{author:"Grace Hopper", issueType:"Bug", milestone:"v2", commentCount:4,
                                      remoteCreatedAt:"2026-03-01T10:20:00Z", remoteUpdatedAt:"2026-03-02T10:20:00Z"}},
                       {id:"TE-2", title:"Sparse facts", status:"todo", priority:"P2",
                        externalId:"EDT-2", externalProvider:"jira",
                        externalMeta:{author:"Fred", commentCount:-1}}]
            }}), true);
            verify(AppController.activeProfileId !== original);
            imported = AppController.activeProfileId;
            const m = AppController.tasks;
            const idOf = title => {
                for (let i = 0; i < m.rowCount(); ++i)
                    if (m.data(m.index(i, 0), m.roleOf("title")) === title)
                        return m.data(m.index(i, 0), m.roleOf("id"));
                return "";
            };
            const first = idOf("Source facts");
            const second = idOf("Sparse facts");
            verify(!!first && !!second);
            doc.open(first);
            const source = findChild(doc, "task-doc-origin");
            verify(!!source && !source.open && !source.visible);
            doc.toggleMeta();
            tryCompare(source, "visible", true);
            verify(doc._trackerLabel.includes("EDT-1"));
            verify(!findChild(doc, "task-doc-origin-author"));
            // Type, status and comment count already have a place.
            compare(source.facts.map(f => f.field).join(), "author,milestone,created,updated");
            doc.openBlock("origin");
            tryVerify(() => !!findChild(doc, "task-doc-origin-author"));
            verify(findChild(doc, "task-doc-origin-author").visible);
            compare(findChild(doc, "task-doc-origin-author").text, "Grace Hopper");
            compare(findChild(doc, "task-doc-origin-milestone").text, "v2");
            verify(findChild(doc, "task-doc-origin-created").text.length > 0);
            verify(findChild(doc, "task-doc-origin-updated").text.length > 0);
            doc.width = 1600 * Theme.scale;
            doc.windowWidth = doc.width;
            doc.open(second);
            tryCompare(source, "visible", true);
            tryCompare(source, "open", true);
            compare(source.facts.map(f => f.field).join(), "author");
            tryVerify(() => !findChild(doc, "task-doc-origin-milestone"));
            compare(findChild(doc, "task-doc-origin-author").text, "Fred");
            AppController.activeProfileId = original;
            tryCompare(doc, "opened", false);
            compare(source.facts.length, 0);
            verify(!source.visible);
        } finally {
            if (doc.opened) doc.close();
            AppController.activeProfileId = original;
            if (imported) AppController.deleteProfile(imported);
            AppController.appSettingsJson = settings;
        }
    }

    // A mirrored issue is known by its tracker key, not the id the merge made.
    function test_header_shows_the_tracker_key() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor({
            id: "github-1234", title: "t", _isNew: false,
            ticket: { provider: "github", key: "#1234", url: "https://x.invalid/1234" }
        });
        compare(te._ticket.key, "#1234");
        verify(te._isTicket);
        te.close();
    }

    // A long description used to sit in a fixed 70px box; now the field grows
    // with the text up to a cap and scrolls past it, and the dialog never gets
    // taller than the window, whatever the text or Details hold.
    function test_long_description_grows_to_a_cap_and_the_dialog_fits() {
        const te = make('import TodoCpp; TaskEditor { }');
        const lines = [];
        for (let i = 0; i < 80; i++) lines.push("line " + i + " of a long description");
        te.showFor({ id: "LTE-3100", title: "long", desc: lines.join("\n"), _isNew: false, ticket: ({}) });
        const field = findChild(te, "te-desc");
        verify(field !== null, "te-desc not found");
        const box = field.parent.parent;   // the ScrollView around the field
        tryVerify(() => field.implicitHeight > te._descMaxH, 2000, "the probe text is not long enough");
        tryCompare(box, "height", te._descMaxH, 2000, "the description box did not stop at its cap");
        verify(te.height <= te._maxH + 0.5, "the dialog grew past the window");

        te.detailsOpen = true;
        wait(0);
        verify(te.height <= te._maxH + 0.5, "Details pushed the dialog past the window");

        const shortCap = te._descMaxH;
        te.descExpanded = true;
        verify(te._descMaxH >= shortCap, "expanding lowered the description's cap");
        te.descExpanded = false;
        te.detailsOpen = false;
        te.close();
    }

    // ── TASKS-10: what Save does to the title ──
    // An existing task's title is saved as typed. Save used to run it through
    // the quick-add parser and throw away what that took out: "Critical",
    // "blocker", "p1", ticket keys, "#labels", "task:", and everything after the
    // "//" of a URL.
    function test_saving_an_existing_task_keeps_its_title() {
        const titles = ["Critical crash on login", "Remove blocker for release p1 plan",
                        "See https://example.com/a/b for details", "Follow-up on APP-104 regression",
                        "Support C# and #ops tooling", "task: write migration",
                        "Critical: crash, see https://example.com/issue/7 // not a note"];
        const te = make('import TodoCpp; TaskEditor { }');
        for (const t of titles) {
            const d = AppController.newTaskDraft("todo");
            d.title = t;
            d.priority = "P2";
            verify(AppController.saveTask(d));
            te.showFor(AppController.taskById(d.id));
            verify(te._save(), "save refused for " + t);
            const after = AppController.taskById(d.id);
            compare(after.title, t);
            compare(after.priority, "P2");
            compare(after.desc || "", "");
            // Twice, since each save used to cut a bit more.
            te.showFor(AppController.taskById(d.id));
            verify(te._save());
            compare(AppController.taskById(d.id).title, t);
            AppController.deleteTask(d.id);
        }
    }

    function newFrom(te, title) {
        te.showFor(AppController.newTaskDraft("todo"));
        findChild(te, "te-title").text = title;
        const before = {};
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) before[m.data(m.index(i, 0), Qt.UserRole + 1)] = 1;
        verify(te._save(), "save refused for " + title);
        for (let i = 0; i < m.rowCount(); i++) {
            const id = m.data(m.index(i, 0), Qt.UserRole + 1);
            if (!before[id]) return AppController.taskById(id);
        }
        fail("no task created for " + title);
        return null;
    }

    // A new task reads the title the way quick-add does: the tokens are applied,
    // never just dropped.
    function test_a_new_task_applies_what_its_title_says() {
        const te = make('import TodoCpp; TaskEditor { }');
        const a = newFrom(te, "p0 hotfix payments #billing tomorrow 9am");
        // The date is read too, as quick capture reads it (A1-4, A5-1).
        compare(a.title, "hotfix payments");
        compare(a.priority, "P0");
        compare(a.labels.map(l => l.id).join(","), "billing");
        const tomorrow = new Date();
        tomorrow.setDate(tomorrow.getDate() + 1);
        compare(Qt.formatDate(a.scheduledAt, "yyyy-MM-dd"), Qt.formatDate(tomorrow, "yyyy-MM-dd"));
        compare(a.scheduledAt.getHours(), 9);
        verify(a.scheduledHasTime);
        AppController.deleteTask(a.id);

        const b = newFrom(te, "See https://example.com/a/b // check the docs");
        compare(b.title, "See https://example.com/a/b");
        compare(b.desc, "check the docs");
        AppController.deleteTask(b.id);

        const key = "TEQA-4711";
        AppController.deleteTask(key);   // the test profile persists
        const c = newFrom(te, "hotfix " + key + " regression");
        compare(c.id, key);
        compare(c.title, "hotfix regression");
        AppController.deleteTask(c.id);
    }

    // …and when a token cannot be applied, the title keeps all of them.
    function test_a_new_task_keeps_tokens_it_cannot_apply() {
        const te = make('import TodoCpp; TaskEditor { }');
        // The key is taken: the new task cannot have that id.
        const held = AppController.newTaskDraft("todo");
        held.title = "holder";
        verify(AppController.saveTask(held));
        const a = newFrom(te, "Follow-up on " + held.id + " regression #ops");
        compare(a.title, "Follow-up on " + held.id + " regression #ops");
        verify(a.id !== held.id);
        compare(AppController.taskById(held.id).title, "holder");
        AppController.deleteTask(a.id);
        AppController.deleteTask(held.id);

        // A priority picked in the box that disagrees with the title's.
        const title = "urgent: rotate keys " + Date.now();
        te.showFor(AppController.newTaskDraft("todo"));
        findChild(te, "te-title").text = title;
        const pri = findChild(te, "te-priority");
        verify(pri !== null, "te-priority not found");
        pri.currentIndex = 3;   // P3
        verify(te._save());
        const m = AppController.tasks;
        let made = null;
        for (let i = 0; i < m.rowCount(); i++) {
            const t = AppController.taskById(m.data(m.index(i, 0), Qt.UserRole + 1));
            if (t.title === title) made = t;
        }
        verify(made !== null, "the title was not kept as typed");
        compare(made.priority, "P3");
        AppController.deleteTask(made.id);
    }

    // Ctrl N reads a date, a length and a repeat from the title the way quick
    // capture does, shows it as chips while typing, and Enter creates the
    // task (A1-4, A5-1, A3-19, A2-11, A5-2).
    function test_footer_cancel_keeps_the_same_draft_guard_as_escape() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.newTaskDraft("todo"));
        te.open();
        tryCompare(te, "opened", true);
        const title = findChild(te, "te-title");
        title.text = "Review the failing checkout";
        verify(te.isDirty());
        findChild(te, "te-cancel").clicked();
        const guard = findChild(te, "te-discard-prompt");
        tryCompare(guard, "opened", true);
        guard.keep();
        compare(title.text, "Review the failing checkout");
        verify(te.opened);
        te.close();
        te.destroy();
    }

    function test_ctrl_n_reads_the_whole_line_and_enter_creates() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.newTaskDraft("todo"));
        te.open();
        const title = findChild(te, "te-title");
        title.forceActiveFocus();
        const stamp = "bank" + Date.now();
        title.text = "Call " + stamp + " tomorrow 3pm p1 #personal 25 min";
        te._refreshTitleChips();
        verify(findChild(te, "te-title-read").visible, "the editor says what it read");
        const kinds = te._titleChips.map(c => c.kind).join(",");
        compare(kinds, "when,estimate,priority,label");
        const before = {};
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) before[m.data(m.index(i, 0), Qt.UserRole + 1)] = 1;
        keyClick(Qt.Key_Return);
        tryVerify(() => !te.opened, 2000, "Enter in a new task's title creates it");
        let made = null;
        for (let i = 0; i < m.rowCount(); i++) {
            const id = m.data(m.index(i, 0), Qt.UserRole + 1);
            if (!before[id]) made = AppController.taskById(id);
        }
        verify(made !== null, "no task was created");
        compare(made.title, "Call " + stamp);
        compare(made.priority, "P1");
        compare(made.estimateMinutes, 25);
        const tomorrow = new Date();
        tomorrow.setDate(tomorrow.getDate() + 1);
        compare(Qt.formatDate(made.scheduledAt, "yyyy-MM-dd"), Qt.formatDate(tomorrow, "yyyy-MM-dd"));
        compare(made.scheduledAt.getHours(), 15);
        AppController.deleteTask(made.id);
    }

    function test_form_keeps_lower_controls_reachable_and_priority_is_one_tab_stop() {
        // Force overflow even with compact controls and small system fonts.
        const te = make('import TodoCpp; TaskEditor { height: Math.min(_maxH, 430) }');
        te.showFor(AppController.newTaskDraft("todo"));
        tryVerify(() => te.opened);
        const area = findChild(te, "te-body");
        const visibleInForm = it => {
            const at = it.mapToItem(area, 0, 0);
            return at.y >= -1 && at.y + it.height <= area.height + 1;
        };
        const status = findChild(te, "te-status");
        const priority = findChild(te, "te-priority");
        verify(status && priority);
        const focusName = () => (host.Window.activeFocusItem || {}).objectName;
        status.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Tab);
        tryCompare(priority, "displayText", "P2");
        tryVerify(() => focusName() === "te-priority-P2");
        keyClick(Qt.Key_Left);
        compare(priority.currentText, "P1");
        compare(focusName(), "te-priority-P1");
        keyClick(Qt.Key_Tab);
        tryVerify(() => findChild(te, "te-deadline").activeFocus);
        const details = findChild(te, "te-details-toggle");
        te.detailsOpen = true;
        waitForRendering(area);
        tryVerify(() => area.contentItem.contentHeight > area.height);
        const id = findChild(te, "te-id");
        details.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => visibleInForm(details));
        keyClick(Qt.Key_Tab);
        tryVerify(() => id.activeFocus && visibleInForm(id));
        tryVerify(() => area.contentItem.contentY > 0 && visibleInForm(id));
        const title = findChild(te, "te-title");
        title.forceActiveFocus(Qt.BacktabFocusReason);
        tryVerify(() => visibleInForm(title));
        te.close();
    }

    // A pick by hand wins, even if it matches the box's default.
    function test_the_priority_box_follows_the_title() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.newTaskDraft("todo"));
        const pri = findChild(te, "te-priority");
        compare(pri.displayText, "P2");
        findChild(te, "te-title").text = "Write the report p1";
        te._refreshTitleChips();
        compare(pri.displayText, "P1");
        pri.activated(2);   // P2 picked by hand, the box's own value
        compare(pri.displayText, "P2");
        verify(!te._titleChips.some(c => c.kind === "priority"), "the title's p1 is text now");
        te.showFor(AppController.newTaskDraft("todo"));
        findChild(te, "te-title").text = "Again p0";
        te._refreshTitleChips();
        compare(pri.displayText, "P0", "a new draft forgets the pick");
        te.close();
    }

    // A deadline typed below wins over a date in the title: the title's
    // date words stay words. A deadline alone says it also plans (A5-23).
    function test_a_typed_deadline_keeps_the_title_date_as_words() {
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.newTaskDraft("todo"));
        const stamp = "rent" + Date.now();
        findChild(te, "te-title").text = "Pay " + stamp + " by friday";
        const deadline = findChild(te, "te-deadline");
        verify(deadline !== null, "te-deadline not found");
        deadline.text = "tomorrow 15:00";
        te._refreshDeadlinePreview();
        const read = findChild(te, "te-deadline-read");
        verify(read.text.indexOf(I18n.t("editor.deadline.alsoPlanned")) >= 0,
               "the deadline says it plans the task too: " + read.text);
        const before = {};
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) before[m.data(m.index(i, 0), Qt.UserRole + 1)] = 1;
        verify(te._save());
        let made = null;
        for (let i = 0; i < m.rowCount(); i++) {
            const id = m.data(m.index(i, 0), Qt.UserRole + 1);
            if (!before[id]) made = AppController.taskById(id);
        }
        verify(made !== null);
        compare(made.title, "Pay " + stamp + " by friday");
        compare(made.dueAt.getHours(), 15);
        compare(made.scheduledAt.getTime(), made.dueAt.getTime());
        AppController.deleteTask(made.id);
    }

    function test_explicit_deadline_only_and_separate_plan_survive_editing() {
        const te = make('import TodoCpp; TaskEditor { }');
        const draft = AppController.newTaskDraft("todo");
        draft.title = "Plan independently";
        te.showFor(draft);
        const link = findChild(te, "te-link-dates");
        const plan = findChild(te, "te-scheduled");
        tryVerify(() => te.opened && link.visible && plan.visible);
        verify(!te.detailsOpen);
        findChild(te, "te-deadline").text = "tomorrow 15:00";
        verify(link.checked);
        link.checked = false;
        verify(te._save());
        try {
            let t = AppController.taskById(draft.id);
            compare(t.dueAt.getHours(), 15);
            verify(!t.scheduledAt || isNaN(t.scheduledAt.getTime()));
            te.showFor(t);
            verify(!link.checked);
            plan.text = "today 10:00";
            verify(te._save());
            t = AppController.taskById(draft.id);
            compare(t.dueAt.getHours(), 15);
            compare(t.scheduledAt.getHours(), 10);
            te.showFor(t);
            te._setPlan("");
            verify(te._save());
            t = AppController.taskById(draft.id);
            verify(!t.scheduledAt || isNaN(t.scheduledAt.getTime()));
            compare(t.dueAt.getHours(), 15);
        } finally {
            AppController.deleteTask(draft.id);
            te.close();
        }
    }

    // An existing task's title is a name: Enter does not save it and dates stay.
    function test_an_existing_title_is_not_read() {
        const d = AppController.newTaskDraft("todo");
        d.title = "Ship v2 tomorrow 3pm";
        verify(AppController.saveTask(d));
        const te = make('import TodoCpp; TaskEditor { }');
        te.showFor(AppController.taskById(d.id));
        te._refreshTitleChips();
        compare(te._titleChips.length, 0);
        verify(te._save());
        compare(AppController.taskById(d.id).title, "Ship v2 tomorrow 3pm");
        AppController.deleteTask(d.id);
    }
}
