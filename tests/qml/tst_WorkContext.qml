// A developer pauses, switches tasks and returns without a timer or a
// hand-written summary. These tests run against an isolated profile.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "WorkContext"
    when: windowShown
    property var win: null
    property var doc: null
    property string home: ""
    property string owner: ""
    property string first: ""
    property string second: ""
    property string regular: ""
    property string original: "one\ntwo\nthree\nfour"
    readonly property WorkHistory reloaded: WorkHistory { controller: AppController }
    function popup(name) {
        for (const o of tc.win.contentData)
            if (o && o.opened !== undefined && String(o).indexOf(name) === 0) return o;
        return null;
    }
    function initTestCase() {
        tc.home = AppController.activeProfileId;
        AppController.markWelcomeSeen();
        AppController.ackWhatsNew();
        const profile = {
            id:"resume-test", name:"Work", color:"#53cc86",
            statuses:[{id:"prog",category:"prog",name:"In progress",color:"#aaaaaa"},
                      {id:"done",category:"done",name:"Done",color:"#aaaaaa"}],
            tasks:["alpha", "beta"].map((site, i) => ({id:"WC-" + (i + 1), status:"prog", priority:"P2",
                title:site, externalProvider:"jira", externalId:"API-101", desc:"Investigate timeout",
                externalUrl:"https://" + site + ".example.invalid/browse/API-101",
                externalMeta:{remoteStatus:"In Progress", commentCount:3}, local:{notes:tc.original}}))
        };
        compare(AppController.importProfileFromJson(JSON.stringify({profile}), true), "");
        tc.owner = AppController.activeProfileId;
        const m = AppController.tasks;
        const id = row => m.data(m.index(row, 0), m.roleOf("id"));
        tc.first = id(0);
        tc.second = id(1);
        verify(tc.first && tc.second && tc.first !== tc.second);
        tc.regular = AppController.newNote("Network", "");
        AppController.setNoteBody(tc.regular, tc.original);
        const component = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(component, "status", Component.Ready, 5000);
        tc.win = component.createObject(null, {width:1240, height:710});
        verify(!!tc.win);
        wait(1000);
        tc.win.requestActivate();
        tc.doc = findChild(tc.win.contentItem, "task-doc");
        verify(!!tc.doc);
    }
    function init() {
        AppController.activeProfileId = tc.owner;
        AppController.currentView = "board";
        AppController.setQuickNoteDraft("", "");
        for (const ref of WorkContext.history.recent(64)) WorkContext.history.forget(ref);
        AppController.setTaskLocalNotes(tc.first, tc.original);
        AppController.setTaskLocalNotes(tc.second, tc.original);
    }
    function cleanup() {
        AppController.activeProfileId = tc.owner;
        for (const name of ["CommandPalette", "QuickCaptureNotesPopup"]) {
            const o = tc.popup(name);
            if (o && o.visible) o.close();
        }
        if (tc.doc.opened) tc.doc.close();
        AppController.clearTaskCommentDraft(tc.first);
        AppController.stopTaskTimer(tc.first);
        AppController.setQuickNoteDraft("", "");
        wait(30);
    }
    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
        if (tc.home) AppController.activeProfileId = tc.home;
        if (tc.owner && tc.owner !== tc.home) AppController.deleteProfile(tc.owner);
    }
    function click(item) {
        tryVerify(() => !!item && item.visible && item.enabled && item.width > 0 && item.height > 0);
        waitForPolish(item.parent);
        waitForRendering(item, 300);
        const p = item.mapToItem(tc.win.contentItem, item.width / 2, item.height / 2);
        verify(p.x > 0 && p.y > 0 && p.x < tc.win.width && p.y < tc.win.height, item.objectName + " " + p);
        mouseClick(item, item.width / 2, item.height / 2);
    }
    function test_address_and_device_storage() {
        const ref = WorkContext.history.identify("task", tc.first);
        const other = WorkContext.history.identify("task", tc.second);
        verify(ref.address && ref.address !== other.address);
        const foreign = Object.assign({}, ref, {id:tc.second});
        verify(!WorkContext.history.valid(foreign));
        verify(!WorkContext.history.remember(foreign, {section:"notes"}));
        verify(WorkContext.history.remember(ref, {section:"notes", caret:2, body:"private", file:"sensitive.cpp", thread:"participant"}));
        const loc = tc.reloaded.read("task", tc.first);
        compare(loc.position.caret, 2);
        compare(loc.position.body, undefined);
        compare(loc.position.thread, undefined);
        compare(loc.position.file, undefined);
        const note = WorkContext.history.identify("note", tc.regular);
        verify(WorkContext.history.remember(note, {line:2,blocks:true}));
        compare(WorkContext.destinations(3, false)[0].ref.id, tc.regular);
        compare(WorkContext.preferred(tc.first).ref.id, tc.first);
        AppController.activeProfileId = tc.home;
        verify(!WorkContext.history.valid(ref));
        verify(!WorkContext.history.remember(ref, {section:"comments"}));
        verify(!WorkContext.current(WorkContext.make(ref, "personal")));
        AppController.activeProfileId = tc.owner;
        compare(WorkContext.history.read("task", tc.first).position.caret, 2);
        AppController.setArchived(tc.first, true);
        verify(!WorkContext.destinations(3, false).some(p => p.ref.id === tc.first));
        verify(!WorkContext.current(WorkContext.make(ref, "personal")));
        AppController.setArchived(tc.first, false);
    }
    function test_draft_from_notes_and_explicit_attachment() {
        tc.win.openTask(tc.first);
        tryVerify(() => tc.doc.opened);
        const qn = popup("QuickCaptureNotesPopup");
        verify(!!qn);
        qn.open();
        tryCompare(qn, "opened", true);
        const ed = findChild(qn, "quicknote-editor");
        tryCompare(ed, "activeFocus", true);
        compare(qn.attachId, "");
        compare(qn.suggestion.id, tc.first);
        click(findChild(qn, "quick-note-suggest"));
        compare(qn.attachId, tc.first);
        ed.text = "timeout while draining queue";
        ed.cursorPosition = 7;
        keyClick(Qt.Key_Escape);
        tryCompare(qn, "opened", false);
        compare(AppController.quickNoteDraft().text, ed.text);
        compare(WorkContext.destinations(1, false)[0].action, "quick");
        // A new window after a restart has no copy of the previous text.
        ed.clear();
        verify(!ed.text);
        tc.doc.close();
        AppController.currentView = "notes";
        tryVerify(() => !!findChild(tc.win.contentItem, "notes-list-pane"));
        const pane = findChild(tc.win.contentItem, "notes-list-pane");
        pane.setFilter("DRAINING");
        tryVerify(() => pane.draftMatches);
        click(findChild(pane, "quick-note-continue"));
        tryCompare(qn, "opened", true);
        compare(ed.text, "timeout while draining queue");
        compare(ed.cursorPosition, 7);
        compare(qn.attachId, tc.first);
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        tryCompare(qn, "opened", false);
        tryVerify(() => !pane.draftMatches);
        verify(!AppController.quickNoteDraft().text);
        verify(!WorkContext.destinations(3, false).some(p => p.action === "quick"));
        pane.setFilter("");
    }
    function test_profile_switch_before_debounce_keeps_quick_note_in_its_original_profile() {
        tc.win.openTask(tc.first);
        const quick = popup("QuickCaptureNotesPopup");
        quick.open();
        tryCompare(quick, "opened", true);
        const field = findChild(quick, "quicknote-editor");
        field.text = "try again after reconnect";
        field.cursorPosition = 3;
        AppController.activeProfileId = tc.home;
        tryCompare(quick, "opened", false);
        verify(!WorkContext.visibleTask);
        verify(!AppController.quickNoteDraft().text);
        verify(!WorkContext.history.read("quick", "").address);
        AppController.activeProfileId = tc.owner;
        const point = WorkContext.destinations(3, true).find(p => p.action === "quick");
        verify(!!point);
        compare(point.ref.position.caret, 3);
        WorkContext.open(point);
        tryCompare(quick, "opened", true);
        tryCompare(field, "activeFocus", true);
        compare(field.text, "try again after reconnect");
        compare(field.cursorPosition, 3);
        verify(!quick.attachId);
    }
    function test_personal_note_to_palette_and_back() {
        tc.win.openTask(tc.first);
        tryVerify(() => tc.doc.opened);
        const field = findChild(tc.doc, "task-doc-notes-editor").editor;
        click(findChild(tc.doc, "task-doc-jump-note-area"));
        tryCompare(field, "activeFocus", true);
        field.cursorPosition = 6;
        keyClick(Qt.Key_Z);
        const caret = field.cursorPosition;
        compare(WorkContext.suggestedTask().id, tc.first);
        tc.doc.close();
        verify(!WorkContext.visibleTask);
        verify(!WorkContext.suggestedTask());
        compare(WorkContext.forTask(tc.first).action, "personal");
        compare(WorkContext.history.read("task", tc.first).position.caret, caret);
        tc.win.openTask(tc.second);
        tc.doc.close();
        compare(WorkContext.destinations(1, false)[0].ref.id, tc.first);
        const cmd = popup("CommandPalette");
        cmd.open();
        tryCompare(cmd, "opened", true);
        const at = cmd._matches.findIndex(row => row.action === "continueWork" && row.point.ref.id === tc.first);
        verify(at >= 0);
        compare(cmd._selectedIdx, at);
        keyClick(Qt.Key_Return);
        tryCompare(tc.doc, "taskId", tc.first);
        tryCompare(field, "activeFocus", true);
        compare(field.cursorPosition, caret);
        compare(AppController.taskLocalNotes(tc.second), tc.original);
        compare(AppController.taskById(tc.first).desc, "Investigate timeout");
    }
    function test_return_to_unsent_comment_without_posting() {
        AppController.setTaskCommentDraft(tc.first, "needs a new run");
        const point = WorkContext.draftFor(tc.first);
        verify(!!point);
        compare(point.action, "comment");
        const cmd = popup("CommandPalette");
        for (const query of ["draft", "черновики", "has:draft"]) {
            cmd.openWith(query);
            tryCompare(cmd, "opened", true);
            tryVerify(() => cmd._matches.some(row => row.action === "continueWork" && row.point.ref.id === tc.first),
                      1000, "Draft missing for " + query);
        }
        keyClick(Qt.Key_Return);
        tryCompare(tc.doc, "taskId", tc.first);
        const field = findChild(tc.doc, "task-doc-draft-field");
        tryCompare(field, "activeFocus", true);
        field.cursorPosition = 5;
        tc.doc.close();
        compare(WorkContext.forTask(tc.first).action, "comment");
        WorkContext.open(WorkContext.forTask(tc.first));
        tryCompare(field, "activeFocus", true);
        compare(field.cursorPosition, 5);
        compare(field.text, "needs a new run");
        compare(AppController.taskCommentDraft(tc.first), field.text);
    }
    function test_first_step_then_resume_a_draft_and_the_selected_row() {
        tc.win.openTask(tc.second);
        tryVerify(() => tc.doc.opened);
        click(findChild(tc.doc, "task-doc-first-step"));
        const add = findChild(tc.doc, "cl-add");
        tryCompare(add, "activeFocus", true);
        add.text = "try with long response";
        add.cursorPosition = 9;
        tc.doc.close();
        const point = WorkContext.forTask(tc.second);
        compare(point.action, "finishStep");
        compare(AppController.taskChecklist(tc.second).length, 0);
        WorkContext.open(point);
        tryCompare(add, "activeFocus", true);
        compare(add.text, "try with long response");
        compare(add.cursorPosition, 9);
        keyClick(Qt.Key_Return);
        tryCompare(add, "text", "");
        add.text = "second step";
        keyClick(Qt.Key_Return);
        tryVerify(() => AppController.taskChecklist(tc.second).length === 2);
        const row = findChild(tc.doc, "cl-item-1");
        row.forceActiveFocus();
        tryCompare(row, "activeFocus", true);
        tc.doc.close();
        const next = WorkContext.forTask(tc.second);
        compare(next.action, "steps");
        compare(next.step.text, "second step");
        WorkContext.open(next);
        tryVerify(() => tc.doc.opened && !!findChild(tc.doc, "cl-item-1"));
        tryCompare(findChild(tc.doc, "cl-item-1"), "activeFocus", true);
        tc.doc.close();
        AppController.toggleChecklistItem(tc.second, next.step.id);
        const after = WorkContext.forTask(tc.second);
        verify(!after.step || after.step.id !== next.step.id);
        AppController.setTaskChecklistText(tc.second, "");
    }

    function test_passive_visit_establishes_a_baseline_without_reordering_work() {
        const note = WorkContext.history.identify("note", tc.regular);
        WorkContext.history.remember(note, {caret:3});
        tc.win.openTask(tc.second);
        tc.doc.close();
        const visit = WorkContext.history.read("task", tc.second);
        verify(visit.seenAt > 0);
        compare(visit.at, 0);
        compare(WorkContext.changesFor(tc.second).length, 0);
        compare(WorkContext.destinations(1, false)[0].ref.id, tc.regular);
        compare(WorkContext.forTask(tc.second), null);
        const other = Object.assign({}, visit, {owner:tc.home});
        compare(WorkContext.changes(other).length, 0);
    }

    function test_only_an_actual_reply_names_a_responder() {
        const event = {kind:"thread", actor:"Anna", reason:"started"};
        compare(WorkContext.inboxReason(event, true), I18n.t("inbox.thread"));
        compare(WorkContext.inboxReason(event, false), I18n.t("inbox.thread"));
        event.reason = "mention";
        compare(WorkContext.inboxReason(event, true), I18n.t("work.mentioned"));
        compare(WorkContext.inboxReason(event, false), I18n.t("inbox.mention"));
        event.reason = "replied";
        compare(WorkContext.inboxReason(event, true), I18n.t("work.replyFrom").arg("Anna"));
        compare(WorkContext.inboxReason(event, false), I18n.t("inbox.reply"));
        event.actor = "";
        compare(WorkContext.inboxReason(event, true), I18n.t("work.newReply"));
    }

    function test_updates_are_actionable_and_scoped_to_the_same_issue() {
        const address = WorkContext.history.identify("task", tc.first);
        WorkContext.history.observe(address);
        const visit = WorkContext.history.read("task", tc.first);
        compare(visit.facts.comments, 3);
        verify(!!visit.facts.status);
        verify(!!visit.facts.subject);
        compare(WorkContext.changes(visit).length, 0);
        const before = Object.assign({}, visit, {facts:{comments:1, status:WorkContext.hash("Open")}});
        const updates = WorkContext.changes(before);
        compare(updates.map(item => item.kind).join(","), "comments,status");
        verify(updates[1].text.includes("In Progress"));
        verify(WorkContext.changeCurrent(updates[1]));
        verify(!WorkContext.changeCurrent(Object.assign({}, updates[1], {status:before.facts.status})));
        const swapped = Object.assign({}, updates[0], {task:Object.assign({}, address, {id:tc.second})});
        verify(!WorkContext.changeCurrent(swapped));
        const unknown = Object.assign({}, visit, {facts:{comments:-1}});
        compare(WorkContext.changes(unknown).length, 0);
        WorkContext.openChange(updates[0]);
        tryCompare(tc.doc, "taskId", tc.first);
        tryVerify(() => !tc.doc._loading);
        compare(AppController.taskCommentDraft(tc.first), "");
        tc.doc.close();
        AppController.activeProfileId = tc.home;
        verify(!WorkContext.changeCurrent(updates[0]));
    }

    function test_note_caret_survives_recreating_the_view_cache() {
        AppController.activeNoteId = tc.regular;
        AppController.currentView = "notes";
        tryVerify(() => tc.win.activeViewItem() && tc.win.activeViewItem()._noteShown);
        const notes = tc.win.activeViewItem();
        const field = notes._acField;
        notes._focusEditor(true);
        tryCompare(field, "activeFocus", true);
        field.cursorPosition = 7;
        keyClick(Qt.Key_Y);
        const caret = field.cursorPosition;
        AppController.currentView = "board";
        tryVerify(() => !!WorkContext.history.read("note", tc.regular).position);
        const point = WorkContext.destinations(1, false)[0];
        compare(point.ref.id, tc.regular);
        compare(point.ref.position.caret, caret);
        notes._caretByNote = {};
        field.cursorPosition = 0;
        field.hasLocation = false;
        WorkContext.open(point);
        tryCompare(field, "activeFocus", true);
        tryCompare(field, "cursorPosition", caret);
        compare(field.selectionStart, field.selectionEnd);
    }
    function test_scroll_restores_but_explicit_destination_wins() {
        AppController.setTaskLocalNotes(tc.first, "timeout trace\n".repeat(150));
        tc.win.openTask(tc.first);
        const scroll = findChild(tc.doc, "task-doc-scroll");
        tryVerify(() => scroll.contentHeight > 1200);
        tc.doc.setScrollPos(630);
        scroll.movementEnded();
        tc.doc.close();
        tc.win.openTask(tc.first);
        tryVerify(() => tc.doc.scrollPos() > 560);
        tc.doc.close();
        tc.win.openTaskNote(tc.first, tc.owner, {provider:"jira", url:AppController.taskById(tc.first).externalUrl, line:0, column:0});
        const field = findChild(tc.doc, "task-doc-notes-editor").editor;
        tryCompare(field, "cursorPosition", 0);
    }
}
