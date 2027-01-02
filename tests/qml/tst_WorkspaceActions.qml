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
    Component { id: studioBar; StudioTopBar { height: implicitHeight } }
    Component {
        id: dashboard
        CustomDashboardView {
            width: Theme.px(660)
            height: 480
            onOpenTaskRequested: id => tc.launched.push("task:" + id)
        }
    }
    Component {
        id: renderer
        StudioWidgetBody {
            width: 520
            height: 380
            onRevBump: ++rev
            onNewTaskInStatusRequested: id => tc.launched.push("new:"+id)
            onRunCommandRequested: cmd => tc.launched.push(cmd)
            onOpenTaskRequested: id => tc.launched.push("task:"+id)
            onOpenNoteRequested: (id, line) => tc.launched.push("note:"+id+":"+line)
            onInternalLinkActivated: (kind, target) => tc.launched.push(kind+":"+target)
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
        compare(stats.overdue,0);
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
        const day = AppController.todayData(AppController.today, false);
        const source = day.dayOnly.concat(day.blocks.filter(b => b.kind === "task")).map(b => b.id);
        compare(agenda.model.map(row => row.block.id), source);
        const withGaps = body(widget("dayPlan",{showFreeSlots:true,showMeetings:false}));
        tryVerify(() => withGaps.count >= source.length);
        compare(withGaps.model.filter(row => row.kind === "task").map(row => row.block.id), source);
        compare(AppController.dayLoads(AppController.today,1)[0].taskCount,128);
        const free = AppController.widgetTaskPage({type:"unscheduled",day:AppController.today,query:"is:open"},0,50);
        compare(free.total,1);
        compare(free.rows[0].id,untimed);
    }
    function taskControl(item, id) {
        if (!item || !item.visible) return null;
        if (item.ticket === id && typeof item.activated === "function") return item;
        for (const child of item.children) {
            const hit = taskControl(child, id);
            if (hit) return hit;
        }
        return null;
    }

    function test_02b_open_the_same_card_from_lists_board_pin_and_plan() {
        const cases = [
            ["statusColumn", {statusId:"testing"}, last],
            ["miniBoard", {statuses:["testing"]}, last],
            ["queryList", {query:"is:open",sortBy:"priority"}, important],
            ["inProgress", {}, last],
            ["deadlines", {}, important],
            ["dayPlan", {showFreeSlots:false,showMeetings:false}, untimed],
            ["pinnedTask", {taskId:last}, last]
        ];
        for (const c of cases) {
            const card = widget(c[0], c[1]);
            tryVerify(() => !!taskControl(card, c[2]), 3000, c[0]);
            const control = taskControl(card, c[2]);
            waitForRendering(control);
            control.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            compare(launched.pop(), "task:" + c[2], c[0]);
            mouseClick(control);
            compare(launched.pop(), "task:" + c[2], c[0]);
            card.visible = false;
        }
        compare(launched.length, 0);
    }

    function test_due_row_names_a_passed_hour_without_counting_a_missed_day() {
        const w = widget("pinnedTask", {taskId: important});
        const line = findChild(w, "studio-due-" + important);
        tryVerify(() => line && line.visible);
        compare(line.days, 0);
        verify(!line.late);
        const due = line.task.dueAt;
        const passed = Math.floor(due.getTime() / 60000) < Math.floor(Date.now() / 60000);
        compare(line.passedToday, passed);
        verify(line.text.includes(I18n.fmtTime(due)));
        if (passed) compare(line.text, I18n.t("ws.deadline.passed").arg(I18n.fmtTime(due)));
    }

    function test_narrow_column_keeps_pager_and_day_plan_keeps_subject() {
        const board = widget("miniBoard", {statuses:["todo"], maxPerCol: 5});
        board.width = Theme.px(106);
        const col = findChild(board, "studio-column-todo");
        const next = findChild(board, "studio-page-next");
        tryVerify(() => next && next.visible && next.width > 0 && col.width <= board.width);
        tryVerify(() => next.mapToItem(board, next.width, 0).x <= board.width);
        const first = col.colTasks[0].id;
        mouseClick(next);
        tryCompare(col, "offset", 5);
        verify(col.colTasks[0].id !== first);
        board.visible = false;
        const plan = widget("dayPlan", {showFreeSlots:false, showMeetings:false});
        plan.width = Theme.px(106);
        const firstRow = () => findChild(plan, "studio-plan-" + untimed);
        tryVerify(() => !!firstRow());
        const time = findChild(firstRow(), "studio-plan-time");
        const title = findChild(firstRow(), "studio-plan-title");
        tryVerify(() => title.width > plan.width / 2 && title.y >= time.y + time.height);
        verify(title.y + title.height <= firstRow().height + 1);
        compare(title.text, "Work 126");
    }

    function test_empty_day_plan_opens_the_displayed_day() {
        const plan = widget("dayPlan", {showTasks:false, showMeetings:false, showFreeSlots:false, dayOffset:1});
        const open = findChild(plan, "studio-plan-open-day");
        tryVerify(() => open && open.visible && open.enabled);
        let picked = "";
        plan.openDayRequested.connect(date => picked = Qt.formatDate(date, "yyyy-MM-dd"));
        mouseClick(open);
        const day = AppController.today;
        compare(picked, Qt.formatDate(new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1), "yyyy-MM-dd"));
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
    function test_03aa_new_widget_uses_real_columns_and_missing_column_keeps_the_line() {
        Workspace.enterEdit();
        try {
            const page = Workspace.addCustomPage("Tasks", "columns", "");
            Workspace.addWidget(page, "statusColumn", {});
            Workspace.addWidget(page, "miniBoard", {});
            Workspace.addWidget(page, "quickAdd", {});
            const widgets = Workspace.customPageById(page).widgets;
            compare(widgets[0].config.statusId, "testing");
            verify(widgets[1].config.statuses.includes("testing"));
            verify(!widgets[1].config.statuses.includes("prog"));
            compare(widgets[2].config.defaultStatus, AppController.defaultTaskStatus());
        } finally {
            Workspace.cancelDraft();
        }
        const card = widget("quickAdd", {defaultStatus:"no-such-column"});
        const input = findChild(card, "studio-quick-add");
        const count = AppController.tasks.rowCount();
        input.forceActiveFocus();
        input.text = "Review the trace";
        keyClick(Qt.Key_Return);
        compare(input.text, "Review the trace");
        compare(AppController.tasks.rowCount(), count);
        input.clear();
    }
    function test_03ab_banner_copy_and_normal_focus_exit_do_not_open_studio() {
        const text = "<b>release</b>\n\n  keep   spaces";
        const banner = widget("banner", {body:text});
        const field = findChild(banner,"studio-banner-text");
        verify(field && field.readOnly);
        compare(field.text, text);
        field.forceActiveFocus();
        field.selectAll();
        compare(field.selectedText, text);
        tc.forceActiveFocus();
        verify(!Workspace.editMode && !Workspace.dirty);
    }
    function test_03ac_large_pinned_note_is_a_visible_only_read_only_preview() {
        const noteId = "n32";
        const original = AppController.noteBody(noteId);
        const text = "# Note 32\n\n- [ ] Release\n\n[[Note 31]]\n\n"
                   + "Check the request identifier and response.\n\n".repeat(900)
                   + "## Final step\n\nDone";
        try {
            AppController.setNoteBody(noteId, text);
            const note = widget("note", Workspace.pinConfig("note", noteId));
            const loader = findChild(note, "studio-note-preview-loader");
            verify(loader);
            tryCompare(loader, "status", Loader.Ready);
            const preview = findChild(note, "studio-note-preview");
            verify(preview && !preview.editorDocument);
            verify(!findChild(note, "studio-note-title").visible);
            tryVerify(() => preview.count >= 900);
            compare(preview.document.text, text);
            verify(!preview.document.allowRemoteImages);
            preview._handleLink("heap://note/Note%2031", 4);
            compare(launched.pop(), "note:Note 31");
            preview._handleLink("heap://note/%23Final%20step", 4);
            tryVerify(() => preview.contentY > 0);
            preview.sourceRequested(4);
            compare(launched.pop(), "note:" + noteId + ":4");
            mouseClick(findChild(note, "studio-pin-note"));
            compare(launched.pop(), "note:" + noteId + ":-1");
            note.inViewport = false;
            tryCompare(loader, "status", Loader.Null);
            compare(body(note).source, "");
            compare(AppController.noteBody(noteId), text);
        } finally {
            AppController.setNoteBody(noteId, original);
        }
    }

    function test_03a_profile_bound_pins_never_substitute_a_local_note_or_task() {
        const notePin = Workspace.pinConfig("note", "n1");
        const taskPin = Workspace.pinConfig("pinnedTask", last);
        compare(taskPin.pinProfileId, tc.profileId);
        const note = widget("note", notePin);
        const task = widget("pinnedTask", taskPin);
        verify(body(note).row >= 0);
        const preview = findChild(note, "studio-note-preview-loader");
        tryCompare(preview, "status", Loader.Ready);
        compare(body(task).pt.id, last);
        const other = AppController.duplicateProfile(tc.profileId, "Studio pin copy");
        try {
            compare(AppController.activeProfileId, other);
            verify(AppController.notes.indexOfId("n1") >= 0, "the copy keeps the local note key");
            compare(body(note).row, -1);
            tryCompare(preview, "status", Loader.Null);
            compare(body(task).pt, null);
            verify(body(note).elsewhere && body(task).elsewhere);
            findChild(note, "studio-pin-note").clicked();
            findChild(task, "studio-pin-task").clicked();
            compare(launched, ["profile:" + tc.profileId, "profile:" + tc.profileId]);
            const legacy = widget("note", {noteId:"n1"});
            compare(body(legacy).row, -1, "an older pin with duplicate keys needs a choice");
            const local = widget("note", Workspace.pinConfig("note","n1"));
            verify(body(local).row >= 0);
            const copy = findChild(local, "studio-note-preview-loader");
            tryCompare(copy, "status", Loader.Ready);
            const stale = widget("note", Object.assign({}, Workspace.pinConfig("note","n1"), {pinCreated:"past"}));
            compare(body(stale).row, -1);
            AppController.activeProfileId = tc.profileId;
            verify(body(note).row >= 0);
            tryCompare(copy, "status", Loader.Null);
            tryCompare(preview, "status", Loader.Ready);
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

    function test_03c_automatic_links_change_language_but_explicit_names_survive() {
        const lang = AppController.language;
        const old = ["Today", "Board", "Notes"].map(label => ({label: label, target: "view:" + label.toLowerCase()}));
        function normalized(items) {
            return WP.normalizeWidget({type:"quickLinks", config:{items:items}}, 1, 24).config;
        }
        try {
            AppController.language = "ru";
            const legacy = normalized(old);
            const links = widget("quickLinks", legacy);
            const today = findChild(links,"studio-link-view:today");
            verify(today);
            compare(today.text, I18n.t("sidebar.today"));
            compare(today.Accessible.name, today.text);
            compare(old[0].label, "Today");
            compare(Workspace.linkLabel(normalized([old[0]]).items[0]), "Today");
            compare(Workspace.linkLabel(normalized(old.slice().reverse()).items[0]), "Notes");
            const renamed = old.slice();
            renamed[0] = Object.assign({}, old[0], {customLabel:true});
            const saved = normalized(JSON.parse(JSON.stringify(renamed)));
            compare(Workspace.linkLabel(saved.items[0]), "Today");
            compare(Workspace.linkLabel({label:"Сегодня",target:"view:today"}), "Сегодня");
            AppController.language = "en";
            tryCompare(today, "text", I18n.t("sidebar.today"));
            compare(Workspace.linkLabel({label:"Сегодня",target:"view:today"}), "Сегодня");
            AppController.language = "ru";
            tryCompare(today, "text", I18n.t("sidebar.today"));
            compare(Workspace.linkLabel(saved.items[0]), "Today");
        } finally {
            AppController.language = lang;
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
        verify(!Workspace.linkDestinations.some(entry => entry.target === "view:timeline"));
        links.follow("view:timeline");
        compare(tc.launched.pop(), "view.list");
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
    function test_05_picker_restores_an_existing_choice_after_filtering_and_reopen() {
        const picker = createTemporaryQmlObject("import TodoCpp; WorkItemPicker {}", host);
        const page = AppController.widgetTaskPage(picker.request, 0, 100);
        const target = page.rows[96].id;
        picker.selectedId = target;
        let picked = "";
        picker.picked.connect(id => picked = id);
        picker.showAt(host);
        tryCompare(picker, "opened", true);
        const list = findChild(picker.contentItem, "work-item-choices");
        const input = findChild(picker.contentItem, "work-item-filter");
        compare(list.count, 50);
        compare(list.currentItem.modelData.id, target);
        picker.expand();
        picker.expand();
        compare(list.count, page.total);
        compare(new Set(picker.result.rows.map(r => r.id)).size, page.total);
        input.text = "no such row in the project";
        picker.selectAt(0); // A click before the search debounce fired.
        compare(picked, "");
        tryCompare(list, "count", 0);
        keyClick(Qt.Key_Escape);
        tryCompare(input, "text", "");
        tryCompare(list, "count", 50);
        compare(list.currentItem.modelData.id, target);
        keyClick(Qt.Key_Escape);
        tryCompare(picker, "visible", false);
        picker.showAt(host);
        tryCompare(picker, "opened", true);
        keyClick(Qt.Key_Return);
        tryCompare(picker, "visible", false);
        compare(picked, target);
    }

    function test_edit_keeps_the_right_edge_and_arrows_on_the_selected_widget() {
        Workspace.enterEdit();
        const page = Workspace.addCustomPage("Narrow", "columns", "");
        const clock = Workspace.addWidget(page, "clock", {});
        Workspace.updateWidget(page, clock, {x: 0.92, w: 0.08, y: 0, h: 95});
        Workspace.addWidget(page, "miniBoard", {statuses: ["testing"]}, 0, 180);
        Workspace.addWidget(page, "dayPlan", {}, 0, 680);
        Workspace.addWidget(page, "quickAdd", {}, 0, 1300);
        verify(Workspace.saveDraft());
        const dash = createTemporaryObject(dashboard, host, {pageId: page});
        const scroll = findChild(dash, "ws-grid-scroll").viewport;
        const card = () => findChild(dash, "ws-widget-clock");
        const selector = () => findChild(dash, "ws-card-select-clock");
        const item = () => Workspace.customPageById(page).widgets[0];
        try {
            tryVerify(() => !!card() && scroll.contentHeight > scroll.height + 600);
            verify(Math.abs(card().x + card().width - dash.gridW) <= 1);
            for (const width of [Theme.px(660), Theme.px(420)]) {
                dash.width = width;
                tryVerify(() => dash.singleCol === (width < Theme.px(640)));
                tryVerify(() => scroll.contentHeight > scroll.height + 460);
                waitForRendering(dash);
                scroll.contentY = 460;
                tryVerify(() => Workspace.screenOffsets[dash.scrollKey] === 460);
                Workspace.enterEdit();
                tryVerify(() => !!selector() && selector().visible);
                selector().forceActiveFocus(Qt.TabFocusReason);
                keyClick(Qt.Key_Return);
                tryCompare(Workspace, "selectedWidgetId", clock);
                tryCompare(scroll, "contentY", 0);
                verify(Math.abs(card().x + card().width - dash.gridW) <= 1);
                keyClick(Qt.Key_Down, Qt.ShiftModifier);
                keyClick(Qt.Key_Down, Qt.ShiftModifier);
                compare(item().h, 143);
                compare(item().w, 0.08);
                compare(item().x, 0.92);
                compare(scroll.contentY, 0);
                keyClick(Qt.Key_Left);
                verify(item().x < 0.92);
                compare(item().w, 0.08);
                verify(selector().activeFocus);
                Workspace.cancelDraft();
                tryCompare(scroll, "contentY", 460);
                compare(item().h, 95);
                compare(item().x, 0.92);
            }
        } finally {
            Workspace.cancelDraft();
            Workspace.enterEdit();
            Workspace.deleteCustomPage(page);
            verify(Workspace.saveDraft());
        }
    }

    function test_task_focus_scrolls_inside_its_widget() {
        Workspace.enterEdit();
        const page = Workspace.addCustomPage("My queue", "columns", "");
        const id = Workspace.addWidget(page, "statusColumn", {statusId: "todo", maxItems: 12, sortBy: "manual"});
        Workspace.updateWidget(page, id, {x: 0, w: 0.6, y: 0, h: 220});
        verify(Workspace.saveDraft());
        const dash = createTemporaryObject(dashboard, host, {pageId: page});
        try {
            const tasks = AppController.widgetTaskPage({type: "statusColumn", statusId: "todo", sortBy: "manual"}, 0, 12).rows;
            const end = tasks[tasks.length - 1].id;
            tryVerify(() => !!taskControl(dash, end));
            const panel = findChild(dash, "studio-widget-body");
            const target = taskControl(dash, end);
            tryVerify(() => target.mapToItem(panel, 0, 0).y > panel.height);
            target.forceActiveFocus(Qt.TabFocusReason);
            tryVerify(() => target.mapToItem(panel, 0, 0).y >= 0
                       && target.mapToItem(panel, 0, target.height).y <= panel.height + 1);
            keyClick(Qt.Key_Return);
            compare(launched, ["task:" + end]);
        } finally {
            Workspace.enterEdit();
            Workspace.deleteCustomPage(page);
            verify(Workspace.saveDraft());
        }
    }

    function test_studio_keeps_save_in_view_and_finds_widgets_in_both_languages() {
        Workspace.enterEdit();
        try {
            const page = Workspace.addCustomPage("Monitoring API and failed payments", "columns", "");
            const bar = createTemporaryObject(studioBar, host, {activeCustomPageId: page});
            const save = findChild(bar, "ws-banner-save");
            for (const width of [Theme.px(580), Theme.px(396), Theme.px(540)]) {
                bar.width = width;
                tryVerify(() => save.visible && save.width > 0 && save.mapToItem(bar, save.width, 0).x <= bar.width);
            }
            mouseClick(findChild(bar, "ws-btn-elements"));
            const popup = findChild(bar, "ws-elements-popover");
            tryVerify(() => popup.opened);
            const field = findChild(popup, "ws-elements-search");
            for (const lang of ["ru", "en"]) {
                const title = I18n.tLang(lang, "ws.widget.dayPlan");
                field.text = title.split(" ").reverse().join("   ");
                verify(popup.filteredCatalog.some(item => item.type === "dayPlan"), field.text);
            }
            const clear = findChild(popup, "ws-elements-clear");
            tryVerify(() => clear && clear.visible);
            mouseClick(clear);
            tryVerify(() => field.activeFocus && field.text.length === 0);
            // Repeater delegates live in the popup’s visual tree.
            const all = findChild(popup.contentItem, "ws-cat-all");
            const tasks = findChild(popup.contentItem, "ws-cat-tasks");
            verify(all && all.visible && tasks && tasks.visible);
            all.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Right);
            tryVerify(() => tasks.selected && tasks.activeFocus && !all.selected);
            verify(popup.filteredCatalog.every(item => item.category === "tasks"));
            keyClick(Qt.Key_Up);
            verify(field.activeFocus);
            field.text = "календарь";
            keyClick(Qt.Key_Escape);
            tryCompare(popup, "visible", false);
            verify(Workspace.editMode && Workspace.dirty);
        } finally {
            Workspace.cancelDraft();
        }
    }

    function test_tiny_widgets_keep_drafts_and_navigate_without_changing_the_layout() {
        Workspace.enterEdit();
        const page = Workspace.addCustomPage("Two narrow blocks", "columns", "");
        const quick = Workspace.addWidget(page, "quickAdd", {});
        const board = Workspace.addWidget(page, "miniBoard", {statuses: ["testing"]});
        Workspace.updateWidget(page, quick, {x: 0, w: 0.08, y: 0, h: 108});
        Workspace.updateWidget(page, board, {x: 0.1, w: 0.08, y: 0, h: 250});
        verify(Workspace.saveDraft());
        const before = Workspace.exportJsonString();
        const dash = createTemporaryObject(dashboard, host, {pageId: page});
        const popup = findChild(dash, "ws-widget-popup");
        const button = findChild(dash, "ws-widget-expand-quickAdd");
        try {
            tryVerify(() => button.visible && button.enabled);
            button.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryCompare(popup, "opened", true);
            const field = findChild(popup.contentItem, "studio-quick-add");
            tryVerify(() => field.activeFocus && field.width > button.width);
            field.text = "Check retry after deploy";
            field.cursorPosition = 3;
            keyClick(Qt.Key_Escape);
            tryVerify(() => !popup.visible && button.activeFocus);
            mouseClick(button);
            tryCompare(popup, "opened", true);
            compare(field.text, "Check retry after deploy");
            compare(field.cursorPosition, 3);
            field.clear();
            mouseClick(host, 2, 2);
            tryCompare(popup, "visible", false);
            mouseClick(findChild(dash, "ws-widget-expand-miniBoard"));
            tryCompare(popup, "opened", true);
            tryVerify(() => !!taskControl(popup.contentItem, last));
            mouseClick(taskControl(popup.contentItem, last));
            tryCompare(popup, "visible", false);
            compare(launched, ["task:" + last]);
            verify(!Workspace.editMode && !Workspace.dirty);
            compare(Workspace.exportJsonString(), before);
        } finally {
            popup.close();
            Workspace.enterEdit();
            Workspace.deleteCustomPage(page);
            verify(Workspace.saveDraft());
        }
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
    function test_06_hidden_dashboard_resumes_once_with_its_page_and_draft() {
        Workspace.enterEdit();
        const draft = AppController.newTaskDraft("todo");
        draft.title = "Work added in the tray";
        draft._isNew = true;
        let field = null;
        try {
            const page = Workspace.addCustomPage("Paused dashboard", "columns", "");
            Workspace.addWidget(page, "pulse", {});
            Workspace.addWidget(page, "miniBoard", {statuses: ["todo"], maxPerCol: 5});
            Workspace.addWidget(page, "quickAdd", {});
            const dash = createTemporaryObject(dashboard, host, {pageId: page});
            tryVerify(() => dash.needsSummary && dash.summary.open > 0);
            const col = findChild(dash, "studio-column-todo");
            field = findChild(dash, "studio-quick-add");
            verify(col && field);
            col.offset = 5;
            field.text = "Resume the release checklist";
            field.cursorPosition = 7;
            const open = dash.summary.open;
            const total = col.result.total;
            const rev = dash._rev;

            // Hide during a coalesced refresh. The next edits arrive while
            // the minimized page is still the window's selected workspace.
            verify(AppController.saveTask(draft));
            dash.activeView = false;
            AppController.moveTask(draft.id, "testing");
            AppController.moveTask(draft.id, "todo");
            wait(70);
            compare(dash._rev, rev);
            compare(dash.summary.open, open);
            compare(col.result.total, total);
            dash.activeView = true;
            tryVerify(() => dash.summary.open === open + 1 && col.result.total === total + 1);
            wait(70);
            compare(dash._rev, rev + 1);
            compare(col.offset, 5);
            compare(field.text, "Resume the release checklist");
            compare(field.cursorPosition, 7);
        } finally {
            if (field) field.clear();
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
    function test_06b_priority_can_stay_part_of_literal_title() {
        const w = widget("quickAdd", {defaultPriority:"P2", defaultStatus:"testing"});
        const edit = findChild(w,"studio-quick-add");
        edit.forceActiveFocus();
        const title = "Reproduce  crash p0";
        edit.text = title;
        const toggle = findChild(w,"studio-literal");
        tryVerify(() => !!toggle && toggle.visible && toggle.width > 0);
        waitForRendering(toggle);
        mouseClick(toggle);
        verify(body(w).literal);
        verify(edit.activeFocus);
        compare(edit.text, title);
        verify(Workspace.widgetDraft(body(w).address).literal);
        keyClick(Qt.Key_Return);
        tryCompare(edit,"text","");
        const task = AppController.widgetTaskPage({contains:"Reproduce"},0,2).rows[0];
        compare(task.title, title);
        compare(task.priority, "P2");
        compare(task.status, "testing");
        verify(!body(w).literal);
        AppController.deleteTask(task.id);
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
