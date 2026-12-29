import QtQuick
import QtTest
import TodoCpp
import "qrc:/qt/qml/TodoCpp/qml/WorkspacePresets.js" as WP

TestCase {
    id: tc
    name: "WorkspaceActions"
    when: windowShown
    visible: true
    width: 900
    height: 640
    property string previous
    property string profileId
    property string important
    property string last
    property string untimed
    property var launched: []
    Item { id: host; anchors.fill: parent }
    Component {
        id: renderer
        StudioWidgetBody {
            width: 520
            height: 380
            onRevBump: ++rev
            onNewTaskInStatusRequested: id => tc.launched.push("new:"+id)
            onRunCommandRequested: cmd => tc.launched.push(cmd)
            onOpenTaskRequested: id => tc.launched.push("task:"+id)
            onSwitchProfileRequested: id => tc.launched.push("profile:"+id)
        }
    }
    function initTestCase() {
        previous = AppController.activeProfileId;
        const profile = { id:"studio-qa", name:"Planning", color:"#589dce",
            statuses:[{id:"todo",name:"To do",color:"#808080"},
                      {id:"testing",name:"On Hold",category:"prog",doing:true,color:"#808080"},
                      {id:"done",name:"Done",color:"#2ad179"}], tasks:[], notes:[] };
        for (let i=1; i<=128; ++i) {
            const dt = new Date();
            dt.setHours(i===127?7:15,i%60,0,0);
            profile.tasks.push({id:"APP-"+i,title:"Work "+i,status:i===128?"testing":"todo",priority:i===127?"P0":"P1",
                scheduledAt:dt.toISOString(),scheduledHasTime:i!==126,dueAt:dt.toISOString(),dueHasTime:true,branch:"test/pr-"+i});
        }
        profile.tasks.push({id:"APP-D",title:"Old task",status:"done",trackedSeconds:5400,doneAt:"2025-01-03T08:00:00Z"});
        for (let j=1; j<=36; ++j) profile.notes.push({id:"n"+j,title:"Note "+j,body:"Paragraph "+j});
        compare(AppController.importProfileFromJson(JSON.stringify({profile:profile}),true),"");
        profileId = AppController.activeProfileId;
        verify(profileId !== previous);
        const page = AppController.widgetTaskPage({type:"queryList",query:"is:open"},0,200);
        compare(page.total,128);
        important = page.rows.find(t=>t.title==="Work 127").id;
        last = page.rows.find(t=>t.title==="Work 128").id;
        untimed = page.rows.find(t=>t.title==="Work 126").id;
    }
    function cleanupTestCase() {
        Workspace.cancelDraft();
        AppController.activeProfileId = previous;
        if (profileId && previous !== profileId) AppController.deleteProfile(profileId);
    }
    function init() {
        launched = [];
    }
    function widget(type, config) {
        const w = createTemporaryObject(renderer, host, {widget:{type:type,id:"demo",config:config}});
        verify(w);
        const loader = findChild(w,"ws-body-loader");
        verify(loader);
        tryCompare(loader,"status",Loader.Ready);
        verify(loader.item);
        return w;
    }
    function body(w) { return findChild(w,"ws-body-loader").item; }
    function test_01_pages_sort_before_limiting_and_totals_are_real() {
        const page = AppController.widgetTaskPage({type:"statusColumn",statusId:"todo",sortBy:"priority"},0,3);
        compare(page.rows.length,3);
        compare(page.rows[0].id,important);
        compare(page.total,127);
        verify(page.more);
        const end = AppController.widgetTaskPage({type:"statusColumn",statusId:"todo"},126,3);
        compare(end.rows.length,1);
        verify(!end.more);
        const column = AppController.widgetTaskPage({type:"statusColumn",statusId:"testing"},0,3);
        compare(column.rows.length,1);
        compare(column.rows[0].id,last);
        verify(AppController.widgetTaskPage({type:"statusColumn",statusId:"gone"},0,4).error.length);
        const stats = AppController.widgetTaskPage({type:"summary"},0,0);
        compare(stats.branch,128);
        compare(stats.urgent,128);
        compare(stats.doneToday,0);
        compare(stats.mins,0);
        const card = widget("progressRing",{metric:"p0p1Open"});
        compare(body(card).currentVal,128);
        const list = widget("queryList",{query:"is:open",sortBy:"priority",maxItems:3});
        verify(body(list).visible);
    }
    function test_02_plan_and_week_have_all_items_including_day_only() {
        const agenda = body(widget("dayPlan",{showFreeSlots:false,showMeetings:false}));
        tryCompare(agenda,"count",128);
        compare(agenda.model[0].block.id,untimed);
        compare(agenda.model[1].block.id,important);
        compare(AppController.dayLoads(AppController.today,1)[0].taskCount,128);
        const free = AppController.widgetTaskPage({type:"unscheduled",day:AppController.today,query:"is:open"},0,50);
        compare(free.total,1);
        compare(free.rows[0].id,untimed);
    }
    function test_03_single_column_and_addresses_survive_loading() {
        const w = widget("miniBoard",{statuses:["testing"]});
        verify(!!findChild(w,"studio-column-testing"));
        verify(!findChild(w,"studio-column-todo"));
        const missing = body(widget("pinnedTask",{taskId:"definitely-not-present"}));
        compare(missing.pt,null);
        const exact = body(widget("pinnedTask",{taskId:last}));
        compare(exact.pt.id,last);
        const note = body(widget("note",{noteId:"not-a-note"}));
        compare(note.row,-1);
        compare(note.chosenNoteId,"not-a-note");
    }
    function test_03a_profile_bound_pins_never_substitute_a_local_note_or_task() {
        const notePin = Workspace.pinConfig("note", "n1");
        const taskPin = Workspace.pinConfig("pinnedTask", last);
        compare(taskPin.pinProfileId, tc.profileId);
        const note = widget("note", notePin);
        const task = widget("pinnedTask", taskPin);
        verify(body(note).row >= 0);
        compare(body(task).pt.id, last);
        const other = AppController.duplicateProfile(tc.profileId, "Studio pin copy");
        try {
            compare(AppController.activeProfileId, other);
            verify(AppController.notes.indexOfId("n1") >= 0, "the copy keeps the local note key");
            compare(body(note).row, -1);
            compare(body(task).pt, null);
            verify(body(note).elsewhere && body(task).elsewhere);
            findChild(note, "studio-pin-note").clicked();
            findChild(task, "studio-pin-task").clicked();
            compare(launched, ["profile:" + tc.profileId, "profile:" + tc.profileId]);
            const legacy = widget("note", {noteId:"n1"});
            compare(body(legacy).row, -1, "an older pin with duplicate keys needs a choice");
            const local = widget("note", Workspace.pinConfig("note","n1"));
            verify(body(local).row >= 0);
            const stale = widget("note", Object.assign({}, Workspace.pinConfig("note","n1"), {pinCreated:"past"}));
            compare(body(stale).row, -1);
            AppController.activeProfileId = tc.profileId;
            verify(body(note).row >= 0);
            compare(body(task).pt.id, last);
        } finally {
            AppController.activeProfileId = tc.profileId;
            if (other) AppController.deleteProfile(other);
        }
    }

    function test_03b_portable_layout_preserves_the_widgets_and_needs_local_selection() {
        Workspace.enterEdit();
        try {
            const id = Workspace.addCustomPage("Portable", "columns", "");
            Workspace.addWidget(id, "note", Workspace.pinConfig("note","n1"));
            Workspace.addWidget(id, "pinnedTask", Workspace.pinConfig("pinnedTask",last));
            const local = Workspace.customPageById(id);
            const example = JSON.stringify(Workspace.active);
            const exported = JSON.parse(Workspace.exportJsonString());
            const shared = exported.customPages.find((p) => p.id === id);
            compare(shared.widgets.length, 2);
            compare(shared.widgets[0].config.noteId, "");
            compare(shared.widgets[1].config.taskId, "");
            verify(!shared.widgets[1].config.pinProfileId);
            compare(local.widgets[0].config.noteId, "n1");
            compare(local.widgets[1].config.taskId, last);
            verify(Workspace.importJsonString(example));
            compare(Workspace.customPageById(id).widgets[0].config.noteId, "");
            Workspace.undoLayout();
            compare(Workspace.customPageById(id).widgets[0].config.noteId, "n1");
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_04_invalid_commands_never_create_tasks() {
        for(const config of [{action:"openUrl",target:""},{action:"openView",target:"missing"},
                            {action:"unknown"},{action:"openUrl",target:"file:///a"}]) {
            const w = widget("actionButton",config);
            const button = findChild(w,"studio-action-button");
            verify(!button.enabled);
            button.clicked();
            compare(launched.length,0);
        }
        const links = widget("quickLinks",{items:[{target:"view:today"},{target:"view:notes"},{target:"view:board"}]});
        for (const view of ["today","board","notes"]) {
            const b = findChild(links,"studio-link-view:"+view);
            verify(!!b);
            b.clicked();
            compare(tc.launched.pop(),"view."+view);
        }
        verify(!Workspace.importJsonString("{}"));
        verify(!Workspace.importJsonString("[]"));
        verify(!Workspace.importJsonString('{"version":99,"shell":{},"sidebar":{},"customPages":[]}'));
        verify(!Workspace.editMode);
    }
    function test_05_keyboard_picker_looks_beyond_first_page() {
        const w = widget("focusTimer",{showIdlePicker:true});
        const start = findChild(w,"studio-start-timer");
        verify(start.visible);
        const picker = findChild(w,"work-item-picker");
        verify(!!picker);
        mouseClick(start);
        tryVerify(()=>picker.opened);
        const input = findChild(picker.contentItem,"work-item-filter");
        tryVerify(()=>input.activeFocus);
        compare(picker.result.total,128);
        input.text="Work 128";
        keyClick(Qt.Key_Return);
        tryVerify(()=>!picker.visible);
        compare(AppController.runningTimer().id,last);
        try {
            compare(body(w).rt.id, last);
            verify(body(w).active && !start.visible);
            const clock = findChild(w, "studio-timer-elapsed");
            const before = clock.text;
            verify(clock.visible && before.length > 0);
            body(w).nowMs += 65000;
            verify(clock.text !== before);
        } finally {
            AppController.stopTaskTimer(last);
            w.revBump();
        }
        verify(!body(w).active && start.visible);
    }
    function test_06_dashboard_updates_while_open() {
        Workspace.enterEdit();
        const draft = AppController.newTaskDraft("todo");
        draft.title = "Count this task immediately";
        draft._isNew = true;
        try {
            const id = Workspace.addCustomPage("Dashboard", "columns", "");
            Workspace.addWidget(id, "pulse", {});
            const dash = createTemporaryQmlObject('import TodoCpp; CustomDashboardView { width:900; height:600 }', host);
            dash.pageId = id;
            tryVerify(() => dash.needsSummary && dash.summary.open > 0);
            const count = dash.summary.open;
            verify(AppController.saveTask(draft));
            tryVerify(() => dash.summary.open === count + 1);
            AppController.moveTask(draft.id, "done");
            tryVerify(() => dash.summary.open === count);
        } finally {
            if (AppController.taskById(draft.id).id) AppController.deleteTask(draft.id);
            Workspace.cancelDraft();
        }
    }
    function test_06a_both_sync_widgets_follow_the_configured_destination() {
        const card = widget("gitStatus", {});
        const shortcut = widget("actionButton", {action:"sync.git"});
        const button = findChild(shortcut, "studio-action-button");
        const remote = "https://example.invalid/team/tabless.git";
        compare(body(card).st.remote, "");
        compare(button.sync.remote, "");
        try {
            AppController.setGitSyncRemote(remote);
            card.revBump();
            shortcut.revBump();
            compare(body(card).st.remote, remote);
            compare(button.sync.remote, remote);
        } finally {
            AppController.setGitSyncRemote("");
        }
        card.revBump();
        shortcut.revBump();
        compare(body(card).st.remote, "");
        compare(button.sync.remote, "");
    }
    function test_07_widget_review_keeps_drafts_in_their_profiles_and_clears_only_the_saved_line() {
        const w = widget("quickAdd", {defaultPriority:"P1"});
        const edit = findChild(w,"studio-quick-add");
        let request = null;
        w.reviewCaptureRequested.connect((r) => request = r);
        const before = AppController.tasks.rowCount();
        const other = AppController.createProfile("StudioReview");
        try {
            AppController.activeProfileId = tc.profileId;
            edit.text = "Review budget +StudioReview";
            edit.forceActiveFocus();
            keyClick(Qt.Key_Return);
            verify(request !== null);
            compare(request.priority,"P1");
            compare(request.owner,tc.profileId);
            compare(request.text,edit.text);
            compare(AppController.tasks.rowCount(), before);
            compare(AppController.activeProfileId, tc.profileId);
            AppController.activeProfileId = other;
            compare(edit.text,"");
            edit.text = "Private draft";
            AppController.activeProfileId = tc.profileId;
            compare(edit.text,request.text);
            edit.text = "Newer draft";
            Workspace.finishWidgetCapture(request);
            compare(edit.text,"Newer draft");
            edit.text = request.text;
            AppController.activeProfileId = other;
            Workspace.finishWidgetCapture(request);
            compare(edit.text,"Private draft");
            edit.text = "";
            AppController.activeProfileId = tc.profileId;
            compare(edit.text,"");
        } finally {
            AppController.activeProfileId = tc.profileId;
            AppController.deleteProfile(other);
        }
    }

    function test_08_closing_a_review_keeps_the_edited_line_out_of_the_hotkey_draft() {
        const owner = AppController.activeProfileId;
        const w = widget("quickAdd", {defaultPriority:"P1"});
        const edit = findChild(w, "studio-quick-add");
        const qc = createTemporaryQmlObject('import TodoCpp; QuickCapturePopup {}', host);
        const main = AppController.captureDraftFor(owner);
        let request = null;
        w.reviewCaptureRequested.connect(r => request = r);
        const other = AppController.createProfile("StudioDraftOther");
        try {
            AppController.activeProfileId = owner;
            edit.text = "Review budget +StudioDraftOther";
            // Identical text can still refer to two independently edited drafts.
            verify(AppController.saveCaptureDraft(owner, {text:edit.text, priority:"P3"}));
            edit.forceActiveFocus();
            keyClick(Qt.Key_Return);
            verify(request !== null);
            qc.widgetRequest = request;
            qc.openWithCarry(request.text, "", "", {priority:request.priority});
            tryCompare(qc, "opened", true);
            const input = findChild(qc, "qc-input");
            verify(input);
            input.text = "Follow up with QA";
            qc.close();
            tryCompare(qc, "visible", false);
            compare(edit.text, "Follow up with QA");
            compare(AppController.captureDraftFor(owner).text, "Review budget +StudioDraftOther");
            compare(AppController.captureDraftFor(owner).priority, "P3");
            const saved = Workspace.widgetDraft(request.address);
            compare(saved.priority, "P1");
            compare(saved.review, true);
            request = null;
            edit.forceActiveFocus();
            keyClick(Qt.Key_Return);
            verify(request !== null, "reopen the paused review even after the profile tag was edited");
            compare(request.text, "Follow up with QA");
            verify(Workspace.finishWidgetCapture(request));
            compare(edit.text, "");
            compare(AppController.captureDraftFor(owner).priority, "P3");
        } finally {
            qc.close();
            AppController.activeProfileId = owner;
            edit.text = "";
            AppController.saveCaptureDraft(owner, main);
            AppController.deleteProfile(other);
        }
    }
    function test_06_priority_in_typed_capture_beats_the_widget_default() {
        const w = widget("quickAdd",{defaultPriority:"P2",defaultStatus:"testing"});
        const edit = findChild(w,"studio-quick-add");
        edit.forceActiveFocus();
        const n = AppController.tasks.rowCount();
        edit.text="Investigate crash p0";
        keyClick(Qt.Key_Return);
        tryCompare(edit,"text","");
        compare(AppController.tasks.rowCount(),n+1);
        const t = AppController.widgetTaskPage({contains:"Investigate crash"},0,2).rows[0];
        compare(t.title,"Investigate crash");
        compare(t.priority,"P0");
        compare(t.status,"testing");
    }
}
