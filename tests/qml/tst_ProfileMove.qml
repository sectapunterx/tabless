// Profiles in 0.9 (A5-14, A5-21, A1-17), through the real Main.qml: a task
// moved to another profile from the picker, with one undo that works from
// either profile; the picker reached from the selection bar and the command
// key; "+Profile name" in quick capture and in the Ctrl N editor; Today with
// every profile's tasks, another profile's row opening in its own profile.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ProfileMove"
    when: windowShown

    property var win: null
    property string pA: ""
    property var made: []
    property string settingsBefore: ""

    function initTestCase() {
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        tc.win.width = 1400;
        tc.win.height = 900;
        tc.win.show();
        wait(1200);
        tc.pA = AppController.activeProfileId;
        tc.settingsBefore = AppController.appSettingsJson;
    }
    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
    }
    function cleanup() {
        const dlg = findChild(tc.win, "profile-move-dialog");
        if (dlg && dlg.opened) dlg.close();
        const ed = findChild(tc.win, "task-editor");
        if (ed && ed.opened) ed.close();
        const doc = findChild(tc.win, "task-doc");
        if (doc && doc.opened) doc.close();
        AppController.appSettingsJson = tc.settingsBefore;
        AppController.activeProfileId = tc.pA;
        AppController.clearSelection();
        for (let i = 0; i < tc.made.length; i++) AppController.deleteProfile(tc.made[i]);
        tc.made = [];
        AppController.clearPendingUndo();
    }

    function test_file_choices_expire_on_a_profile_round_trip() {
        function nativeChild(name) {
            const child = Array.from(tc.win.contentData).find(d => d && d.objectName === name) || findChild(tc.win, name);
            verify(!!child, name);
            return child;
        }
        const pickers = ["profile-export-file", "profile-import-file", "calendar-export-file", "calendar-import-file"]
            .map(nativeChild);
        const preview = nativeChild("calendar-transfer");
        preview.beginExport();
        tryCompare(preview, "opened", true);
        const start = findChild(preview.contentItem, "calendar-export-from");
        start.clicked();
        const day = findChild(preview.contentItem, "date-picker-today");
        verify(!!day);
        tryCompare(day, "visible", true);
        // Model the pending native results without opening a system panel.
        let accepted = 0;
        for (const picker of pickers) {
            picker.fileChosen.connect(() => ++accepted);
            picker.ownerId = tc.pA;
        }
        compare(pickers[0].suggestedName, tc.pA + ".todocpp.json");
        const other = AppController.createProfile("Transfer owner " + Date.now(), "");
        verify(other.length > 0);
        tc.made.push(other);
        AppController.activeProfileId = other;
        tryCompare(preview, "visible", false);
        tryCompare(day, "visible", false);
        AppController.activeProfileId = tc.pA;
        for (const picker of pickers) {
            compare(picker.ownerId, "");
            picker.accepted();
            picker.ownerId = tc.pA;
            picker.rejected();
            compare(picker.ownerId, "");
        }
        compare(accepted, 0);
        verify(!AppController.profileTransfer.busy);
    }

    function test_recovery_selection_honours_the_reviewed_profile() {
        const dialog = createTemporaryQmlObject("import TodoCpp; ProfileImportDialog {}", tc.win.contentItem);
        dialog.openFor(Qt.resolvedUrl("data/recovery-copy.json"));
        tryCompare(dialog, "opened", true);
        tryCompare(dialog, "reading", false);
        verify(dialog.canApply, JSON.stringify(dialog.preview));
        const source = findChild(dialog.contentItem, "profile-import-source");
        tryVerify(() => source.visible && source.activeFocus);
        compare(source.count, 2);
        compare(source.currentValue, "alpha");
        verify(source.textAt(0) !== source.textAt(1));
        compare(dialog.preview.tasks, 1);
        source.popup.open();
        tryVerify(() => source.popup.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(source.popup, "visible", false);
        verify(dialog.opened);
        compare(dialog.preview.recoveryId, "alpha");
        source.popup.open();
        tryVerify(() => source.popup.opened);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryVerify(() => dialog.canApply && dialog.preview.recoveryId === "beta");
        compare(source.currentValue, "beta");
        compare(dialog.preview.tasks, 2);
        compare(dialog.preview.recoveryDrafts, 1);
        const confirm = findChild(dialog.contentItem, "profile-import-go");
        mouseClick(confirm);
        tryCompare(dialog, "visible", false, 10000);
        const imported = AppController.activeProfileId;
        verify(imported !== tc.pA);
        tc.made.push(imported);
        compare(AppController.tasks.rowCount(), 2);
        compare(AppController.notes.rowCount(), 1);
        verify(!AppController.profileTransfer.busy);
    }

    function test_json_transfer_keyboard_cancel_and_apply() {
        const profile = AppController.createProfile("Transfer " + Date.now(), "");
        verify(profile.length > 0);
        tc.made.push(profile);
        tc.mk("Profile file probe");
        const path = String(AppController.dataDir).replace(/\\/g, "/");
        const url = "file://" + (path.startsWith("/") ? "" : "/") + path + "/profile-transfer-probe.json";
        const transfer = AppController.profileTransfer;
        verify(transfer.exportFile(url));
        tryCompare(transfer, "busy", false, 10000);
        const dlg = createTemporaryQmlObject("import TodoCpp; ProfileImportDialog {}", tc.win.contentItem);
        verify(dlg !== null);
        dlg.openFor(url);
        tryCompare(dlg, "opened", true);
        tryCompare(dlg, "reading", false);
        verify(dlg.canApply, JSON.stringify(dlg.preview));
        compare(dlg.preview.tasks, 1);
        const choices = findChild(dlg.contentItem, "profile-import-choices");
        tryVerify(() => choices.activeFocus);
        const scope = findChild(dlg.contentItem, "profile-import-consequence");
        const accept = findChild(dlg.contentItem, "profile-import-go");
        verify(dlg.hasNamesake && !dlg.targetChanged);
        verify(scope.visible && accept.enabled);
        compare(scope.text, I18n.t("profileImport.numberedCopy"));
        compare(accept.text, I18n.t("profile.createAndOpen"));
        keyClick(Qt.Key_Down);
        compare(dlg.choice, "merge");
        verify(dlg.preview.kept > 0);
        compare(scope.text, I18n.t("profileImport.kept").arg(dlg.preview.kept));
        compare(accept.text, I18n.t("profileImport.mergeAction"));
        keyClick(Qt.Key_Escape);
        tryCompare(dlg, "visible", false);
        verify(!transfer.apply(true));
        compare(AppController.activeProfileId, profile);

        dlg.openFor(url);
        tryCompare(dlg, "opened", true);
        tryVerify(() => dlg.canApply && choices.activeFocus);
        compare(dlg.choice, "new");
        keyClick(Qt.Key_Return);
        tryCompare(dlg, "visible", false, 10000);
        const imported = AppController.activeProfileId;
        verify(imported !== profile);
        tc.made.push(imported);
        compare(AppController.tasks.rowCount(), 1);
        verify(!transfer.busy);
    }

    function mk(title) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = title;
        verify(AppController.saveTask(d), "seed save");
        return d.id;
    }
    // A second profile, the window back on the first.
    function other(name) {
        const id = AppController.createProfile(name + " " + Date.now(), "");
        verify(id.length > 0);
        tc.made.push(id);
        AppController.activeProfileId = tc.pA;
        return id;
    }
    function nameOf(id) {
        return AppController.profileById(id).name;
    }
    function inProfile(profileId, taskId) {
        const keep = AppController.activeProfileId;
        AppController.activeProfileId = profileId;
        const found = !!AppController.taskById(taskId).id;
        AppController.activeProfileId = keep;
        return found;
    }

    // The profile signal precedes layout of the new Today view. The
    // confirmation also needs its first frame after reopening in Russian.
    // Wait for the rendered target, then verify the actual pointer click.
    function clickVisibleButton(button) {
        tryVerify(() => button && button.visible && button.enabled && button.width > 0 && button.height > 0);
        waitForPolish(button.parent);
        waitForRendering(button, 350);
        waitForPolish(button.parent);
        tryVerify(() => {
            const p = button.mapToItem(tc.win.contentItem, button.width / 2, button.height / 2);
            return p.x > 0 && p.y > 0 && p.x < tc.win.width && p.y < tc.win.height;
        });
        let clicks = 0;
        function countClick() { ++clicks; }
        button.clicked.connect(countClick);
        mouseClick(button, button.width / 2, button.height / 2);
        button.clicked.disconnect(countClick);
        compare(clicks, 1);
    }

    function test_example_exit_returns_to_the_origin_and_removal_always_asks() {
        const origin = tc.other("Example origin");
        const before = AppController.selectedDate;
        const dialog = findChild(tc.win, "remove-example-dialog");
        verify(dialog !== null);
        try {
            AppController.activeProfileId = origin;
            const day = new Date(2026, 8, 24);
            AppController.selectedDate = day;
            tc.win.openExample();
            tryCompare(AppController, "activeProfileId", "tabless-example");
            verify(AppController.hasExample());
            const leave = findChild(tc.win, "today-leave-example");
            clickVisibleButton(leave);
            tryCompare(AppController, "activeProfileId", origin);
            compare(AppController.selectedDate.toDateString(), day.toDateString());
            verify(AppController.hasExample(), "leaving must preserve the example");

            tc.win.openExample();
            tryCompare(AppController, "activeProfileId", "tabless-example");
            tc.win.removeExample();
            tryVerify(() => dialog.opened, 3000, "an apparently untouched sample still needs confirmation");
            keyClick(Qt.Key_Escape);
            tryVerify(() => !dialog.opened);
            verify(AppController.hasExample());
            const task = tc.mk("My changes in the example");
            tc.win.removeExample();
            tryVerify(() => dialog.opened);
            clickVisibleButton(findChild(dialog, "remove-example-confirm"));
            tryVerify(() => !AppController.hasExample());
            AppController.undo();
            tryCompare(AppController, "activeProfileId", "tabless-example");
            compare(AppController.taskById(task).title, "My changes in the example");
        } finally {
            if (dialog.opened) dialog.close();
            if (AppController.hasExample()) AppController.removeExample();
            AppController.selectedDate = before;
        }
    }

    function test_workspace_filters_survive_quick_switch_and_settings_reload() {
        const original = tc.win.searchText;
        const b = other("qa");
        const filter = 'source:jira AND (priority:p0 OR remote:"On Hold") is:open';
        tc.win.searchText = filter;
        tc.win.boardSortMode = "due-desc";
        tc.win.prioritiesFilter = { P0: true, P1: true };
        tc.win.setListGroupBy("flat");
        // Switch before either debounce timer can fire.
        AppController.activeProfileId = b;
        compare(tc.win.searchText, "is:open");
        compare(tc.win.boardSortMode, "manual");
        compare(tc.win.listGroupBy, "tickets");
        tc.win.searchText = "source:local p2";
        tc.win.setListGroupBy("status");
        AppController.activeProfileId = tc.pA;
        compare(tc.win.searchText, filter);
        compare(tc.win.listGroupBy, "flat");
        verify(tc.win.prioritiesFilter.P0 && tc.win.prioritiesFilter.P1);
        compare(tc.win.boardSortMode, "due-desc");
        tc.win._restoreFilters();
        compare(tc.win.searchText, filter);
        AppController.activeProfileId = b;
        compare(tc.win.searchText, "source:local p2");
        compare(tc.win.listGroupBy, "status");
        AppController.activeProfileId = tc.pA;
        tc.win.searchText = original;
        tc.win._flushFilters();
    }

    function test_profile_shortcut_and_command_reuse_the_picker_and_expire_on_switch() {
        const next = tc.other("Choose profile");
        const rail = findChild(tc.win.contentItem, "sidebar");
        const previous = AppController.shortcutFor("profile.open");
        let picker = null;
        try {
            verify(AppController.setShortcut("profile.open", "Ctrl+F8"));
            tc.win.requestActivate();
            tc.win.focusActiveView();
            tryCompare(tc.win, "_globalKeysOn", true);
            tryVerify(() => tc.win._kbd("profile.open").length > 0);
            keySequence(tc.win._kbd("profile.open"));
            tryVerify(() => !!findChild(rail.profileSwitcher, "sidebar-profile-picker"));
            picker = findChild(rail.profileSwitcher, "sidebar-profile-picker");
            tryCompare(picker, "opened", true);
            const search = findChild(picker.contentItem, "sidebar-profile-search");
            tryCompare(search, "activeFocus", true);
            keyClick(Qt.Key_Q);
            tryCompare(search, "text", "q");
            keyClick(Qt.Key_Escape);
            tryCompare(picker, "visible", false);
            tc.win.runCommand("profile.open");
            tryCompare(picker, "opened", true);
            compare(search.text, "");
            AppController.activeProfileId = next;
            tryCompare(picker, "visible", false);
            picker.choose(0);
            compare(AppController.activeProfileId, next);
        } finally {
            if (picker) picker.close();
            AppController.setShortcut("profile.open", previous);
        }
    }

    function test_long_profile_choices_page_while_empty_and_keep_text_navigation() {
        for (let i = 0; i < 6; ++i)
            tc.other("Move team with a long shared prefix " + i);
        const id = tc.mk("Choose a profile");
        const sw = createTemporaryQmlObject('import TodoCpp; ProfileSwitcher { width: 180 }', tc.win.contentItem);
        const dlg = createTemporaryQmlObject('import TodoCpp; ProfileMoveDialog {}', tc.win.contentItem);
        let picker = null;
        function checkNavigation(list, search) {
            tryVerify(() => search.activeFocus && list.count > 2);
            keyClick(Qt.Key_Home);
            tryCompare(list, "currentIndex", 0);
            keyClick(Qt.Key_PageDown);
            tryVerify(() => list.currentIndex > 0);
            keyClick(Qt.Key_End);
            tryCompare(list, "currentIndex", list.count - 1);
            tryVerify(() => list.currentItem && list.currentItem.y - list.contentY >= -1
                          && list.currentItem.y - list.contentY + list.currentItem.height <= list.height + 1);
            keyClick(Qt.Key_PageUp);
            tryVerify(() => list.currentIndex < list.count - 1);
            keyClick(Qt.Key_M);
            keyClick(Qt.Key_O);
            tryCompare(search, "text", "mo");
            keyClick(Qt.Key_Home);
            compare(search.cursorPosition, 0);
            keyClick(Qt.Key_End);
            compare(search.cursorPosition, 2);
            compare(list.currentIndex, 0);
            keyClick(Qt.Key_Escape);
        }
        try {
            verify(!findChild(sw, "sidebar-profile-picker"));
            sw.openMenu();
            picker = findChild(sw, "sidebar-profile-picker");
            verify(!!picker);
            tryCompare(picker, "opened", true);
            verify(!findChild(sw, "profile-delete-dialog"));
            checkNavigation(findChild(picker.contentItem, "sidebar-profile-list"),
                            findChild(picker.contentItem, "sidebar-profile-search"));
            tryCompare(picker, "visible", false);
            dlg.openFor([id]);
            tryCompare(dlg, "opened", true);
            checkNavigation(findChild(dlg.contentItem, "profile-move-list"),
                            findChild(dlg.contentItem, "profile-move-filter"));
            tryCompare(dlg, "visible", false);
            verify(!!AppController.taskById(id).id);
        } finally {
            if (picker) picker.close();
            dlg.close();
            AppController.deleteTask(id);
        }
    }

    function test_move_counts_only_local_tasks_and_marks_omitted_tracker_keys() {
        const dialog = createTemporaryQmlObject('import TodoCpp; ProfileMoveDialog {}', tc.win.contentItem);
        dialog.taskIds = ["local-1", "local-2", "A-1", "A-2", "A-3", "A-4", "A-5"];
        dialog._trackerKeys = dialog.taskIds.slice(2);
        compare(dialog.fact, I18n.count(2, "moveProfile.count"));
        const note = findChild(dialog, "profile-move-tracker");
        compare(note.text, I18n.t("moveProfile.trackerNote").arg("A-1, A-2, A-3 +2"));
        dialog._trackerKeys = dialog.taskIds.slice(2, 5);
        compare(note.text, I18n.t("moveProfile.trackerNote").arg("A-1, A-2, A-3"));
    }

    function test_move_refuses_to_submit_a_partial_selection_after_a_deletion() {
        const target = tc.other("Partial move guard");
        const first = tc.mk("Must stay " + Date.now());
        const second = tc.mk("About to be removed " + Date.now());
        const dialog = createTemporaryQmlObject('import TodoCpp; ProfileMoveDialog {}', tc.win.contentItem);
        try {
            dialog.openFor([first, second]);
            tryCompare(dialog, "opened", true);
            dialog.select(dialog.choices.findIndex(p => p.id === target));
            compare(dialog.destination.id, target);
            AppController.deleteTask(second);
            dialog.submit();
            tryCompare(dialog, "visible", false);
            verify(!!AppController.taskById(first).id);
            verify(!tc.inProfile(target, first));
        } finally {
            dialog.close();
            AppController.deleteTask(first);
            if (AppController.taskById(second).id) AppController.deleteTask(second);
        }
    }

    function test_move_cannot_retarget_after_the_destination_changes() {
        const target = tc.other("Move guard");
        const other = tc.other("Move neighbor");
        const id = tc.mk("Guarded move " + Date.now());
        try {
            tc.win.moveToProfile([id]);
            const dlg = findChild(tc.win, "profile-move-dialog");
            tryVerify(() => dlg.opened);
            const filter = findChild(dlg, "profile-move-filter");
            filter.text = "Move";
            dlg.select(dlg.choices.findIndex(p => p.id === target));
            compare(dlg.destination.id, target);
            AppController.renameProfile(target, "Renamed " + Date.now());
            tryCompare(dlg, "current", -1);
            verify(dlg.choices.some(p => p.id === other));
            verify(!findChild(dlg, "profile-move-ok").enabled);
            dlg.submit();
            verify(dlg.opened);
            verify(!!AppController.taskById(id).id);
            filter.forceActiveFocus();
            keyClick(Qt.Key_Down);
            compare(dlg.current, 0);
            keyClick(Qt.Key_Escape);
            tryVerify(() => !dlg.opened);
        } finally {
            AppController.deleteTask(id);
        }
    }

    function test_picker_moves_and_one_undo_from_the_target_brings_it_back() {
        const pB = tc.other("Move target");
        const id = tc.mk("move me " + Date.now());
        tc.win.moveToProfile([id]);
        const dlg = findChild(tc.win, "profile-move-dialog");
        tryVerify(() => dlg.opened);
        // Type to filter, Enter moves.
        const field = findChild(dlg, "profile-move-filter");
        field.forceActiveFocus();
        keyClick(Qt.Key_M);
        keyClick(Qt.Key_O);
        keyClick(Qt.Key_V);
        compare(dlg.choices.length >= 1, true);
        compare(dlg.choices[dlg.current].id, pB);
        keyClick(Qt.Key_Return);
        tryVerify(() => !dlg.opened);
        verify(!AppController.taskById(id).id, "the task left the source");
        verify(tc.inProfile(pB, id), "the task is in the target");
        // u in the target takes it back.
        AppController.activeProfileId = pB;
        verify(AppController.hasPendingUndo);
        AppController.undo();
        verify(!AppController.taskById(id).id);
        AppController.activeProfileId = tc.pA;
        verify(!!AppController.taskById(id).id, "back in the source");
        AppController.deleteTask(id);
    }

    function test_the_selection_bar_and_the_key_open_the_picker_for_the_selection() {
        tc.other("Bar target");
        const a = tc.mk("bar one " + Date.now());
        const b = tc.mk("bar two " + Date.now());
        AppController.openSection("tasks");
        AppController.toggleTaskSelection(a);
        AppController.toggleTaskSelection(b);
        const action = findChild(tc.win, "sel-profile");
        verify(action !== null);
        tryVerify(() => action.visible);
        tc.win.runCommand("task.moveProfile");
        const dlg = findChild(tc.win, "profile-move-dialog");
        tryVerify(() => dlg.opened);
        compare(dlg.taskIds.length, 2);
        verify(dlg.fact.indexOf("2") >= 0, dlg.fact);
        dlg.close();
        tryVerify(() => !dlg.opened);
        // Shift M, the same.
        tc.win.runShortcut("task.moveProfile");
        tryVerify(() => dlg.opened);
        compare(dlg.taskIds.length, 2);
        dlg.close();
        AppController.clearSelection();
        AppController.deleteTask(a);
        AppController.deleteTask(b);
    }

    // F1-new-6: Shift M on a tracker card says at once that it stays, with no
    // picker whose Move cannot happen.
    function test_shift_m_on_a_tracker_card_says_why_without_the_picker() {
        const json = JSON.stringify({ profile: {
            id: "pm-tracker", name: "PM tracker " + Date.now(), color: "#5cc2dd",
            statuses: [{ id: "todo", name: "To Do", color: "#888888" }],
            tasks: [{ id: "TL-6", title: "pm tracker card", status: "todo", priority: "P2",
                      externalId: "GH-6", externalProvider: "github",
                      externalUrl: "https://example.invalid/issues/6" }] } });
        AppController.importProfileFromJson(json, true);
        const imported = AppController.activeProfileId;
        verify(imported !== tc.pA, "the import did not open its profile");
        tc.made.push(imported);
        let id = "";
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++)
            if (m.data(m.index(i, 0), m.roleOf("title")) === "pm tracker card") id = m.data(m.index(i, 0), m.roleOf("id"));
        verify(id.length > 0);
        const spy = createTemporaryQmlObject('import QtTest; SignalSpy { signalName: "toast" }', tc);
        spy.target = AppController;
        tc.win.moveToProfile([id]);
        const dlg = findChild(tc.win, "profile-move-dialog");
        verify(!dlg.opened, "the picker opened for a card that cannot move");
        compare(spy.count, 1, "nothing said why");
        verify(String(spy.signalArguments[0][0]).length > 0, "an empty toast");
        verify(!!AppController.taskById(id).id, "the card stayed");
    }

    function test_one_profile_says_why() {
        // Only meaningful with a single profile: then the picker never opens.
        if ((AppController.profiles || []).length > 1) skip("the test profile has several profiles");
        const id = tc.mk("lonely " + Date.now());
        tc.win.moveToProfile([id]);
        verify(!findChild(tc.win, "profile-move-dialog")?.opened);
        AppController.deleteTask(id);
    }

    function distinctBoard() {
        const p = tc.other("Mobile");
        AppController.activeProfileId = p;
        AppController.setStatusCategory("todo", "done");
        AppController.setStatusCategory("prog", "todo");
        AppController.renameStatus("prog", "Ready on mobile");
        AppController.moveStatus("prog", 0);
        compare(AppController.defaultTaskStatus(), "prog");
        AppController.activeProfileId = tc.pA;
        compare(AppController.defaultTaskStatus(), "todo");
        return p;
    }

    function test_profile_pick_previews_the_destination_column_and_reports_the_saved_one() {
        const p = tc.distinctBoard();
        const qc = createTemporaryQmlObject("import TodoCpp; QuickCapturePopup {}", tc.win.contentItem);
        qc.open();
        tryVerify(() => qc.opened);
        const field = findChild(qc, "qc-input");
        const chip = findChild(qc, "qc-column");
        field.text = "Follow up with QA";
        qc._pickProfile(p);
        compare(qc._status, "prog");
        compare(chip.value, "Ready on mobile");
        compare(AppController.activeProfileId, tc.pA);
        let receipt = null;
        qc.captured.connect((title, body, id) => { receipt = {title, id}; });
        qc._submit();
        verify(receipt);
        verify(receipt.title.includes("Ready on mobile"), receipt.title);
        compare(AppController.activeProfileId, p);
        compare(AppController.taskById(receipt.id).status, "prog");
    }

    function test_switching_profile_in_full_editor_keeps_the_chosen_column_by_id() {
        const p = tc.distinctBoard();
        tc.win.newTaskFull("");
        const ed = findChild(tc.win, "task-editor");
        tryVerify(() => ed.opened);
        const title = findChild(ed, "te-title");
        const box = findChild(ed, "te-status");
        title.text = "Fix login +" + tc.nameOf(p);
        ed._refreshTitleChips();
        tryCompare(box, "currentText", "Ready on mobile");
        compare(AppController.activeProfileId, tc.pA);
        ed._chooseProfile(tc.pA);
        compare(title.text.trim(), "Fix login");
        compare(ed._targetProfileId, tc.pA);
        ed._chooseProfile(p);
        tryCompare(box, "currentText", "Ready on mobile");
        const picked = ed.statusList().indexOf("review");
        verify(picked >= 0);
        box.currentIndex = picked;
        box.activated(picked);
        const id = ed.draft.id;
        verify(ed._save(), ed._error);
        compare(AppController.activeProfileId, p);
        compare(AppController.taskById(id).status, "review");
        compare(AppController.taskById(id).title, "Fix login");
    }

    function test_closed_only_board_needs_an_explicit_destination() {
        const p = tc.other("Archive");
        AppController.activeProfileId = p;
        for (const id of AppController.statuses.map(s => s.id)) AppController.setStatusCategory(id, "done");
        compare(AppController.defaultTaskStatus(), "");
        const draft = AppController.newTaskDraft("");
        draft.title = "Incident notes";
        const ed = createTemporaryQmlObject("import TodoCpp; TaskEditor {}", tc.win.contentItem);
        ed.showFor(draft);
        tryVerify(() => ed.opened);
        const box = findChild(ed, "te-status");
        compare(box.currentIndex, -1);
        compare(box.displayText, I18n.t("column.pick"));
        verify(!ed._save());
        verify(ed.opened);
        compare(ed._error, I18n.t("column.pick"));
        compare(AppController.tasks.rowCount(), 0);
        const done = ed.statusList().indexOf("done");
        verify(done >= 0);
        box.currentIndex = done;
        box.activated(done);
        verify(ed._save(), ed._error);
        compare(AppController.taskById(draft.id).status, "done");

        const qc = createTemporaryQmlObject("import TodoCpp; QuickCapturePopup {}", tc.win.contentItem);
        qc.open();
        tryVerify(() => qc.opened);
        const field = findChild(qc, "qc-input");
        field.text = "Follow up";
        qc._submit();
        verify(qc.opened);
        compare(field.text, "Follow up");
        compare(qc._hint, I18n.t("column.pick"));
        compare(AppController.tasks.rowCount(), 1);
        qc.close();
    }

    function test_a_mixed_paste_does_not_close_a_task_on_another_board() {
        const p = tc.distinctBoard();
        const qc = createTemporaryQmlObject("import TodoCpp; QuickCapturePopup {}", tc.win.contentItem);
        qc.open();
        tryVerify(() => qc.opened);
        const field = findChild(qc, "qc-input");
        field.text = "Review API\nVerify client +" + tc.nameOf(p);
        qc._pastedLines = true;
        qc._submit();
        compare(qc._batchRows.length, 2);
        compare(qc._batchRows[0].column, "todo");
        compare(qc._batchRows[1].column, "prog");
        verify(qc._batchRows[1].label.includes("Ready on mobile"));
        qc._submitEachLine();
        tryVerify(() => !qc.opened);
        compare(AppController.activeProfileId, tc.pA);
        const last = AppController.tasks.rowCount() - 1;
        const id = String(AppController.tasks.data(AppController.tasks.index(last, 0), Qt.UserRole + 1));
        compare(AppController.taskById(id).title, "Review API");
        compare(AppController.taskById(id).status, "todo");
        AppController.activeProfileId = p;
        const other = String(AppController.tasks.data(AppController.tasks.index(0, 0), Qt.UserRole + 1));
        compare(AppController.taskById(other).status, "prog");
        AppController.activeProfileId = tc.pA;
        AppController.deleteTask(id);
    }

    function test_quick_capture_plus_name_saves_into_that_profile() {
        const pB = tc.other("Side project");
        const title = "sigil capture " + Date.now();
        tc.win.runCommand("quick-capture");
        const input = findChild(tc.win, "qc-input");
        tryVerify(() => input && input.visible);
        input.forceActiveFocus();
        input.text = title + " +" + tc.nameOf(pB).toLowerCase();
        input.cursorPosition = input.text.length;
        // The text is read 80 ms after typing pauses (previewTimer); a fixed
        // 150 ms ran out on the macOS runner.
        const chip = findChild(tc.win, "qc-profile-chip");
        tryVerify(() => chip.visible, 2000, "the profile shows as a chip");
        compare(chip.value, tc.nameOf(pB));
        keyClick(Qt.Key_Return, Qt.ControlModifier);
        tryCompare(AppController, "activeProfileId", pB);
        let found = "";
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) {
            const t = AppController.taskById(String(m.data(m.index(i, 0), Qt.UserRole + 1)));
            if (t.title === title) found = t.id;
        }
        verify(found.length > 0, "the task is in the named profile, its title without the sigil");
    }

    // F1-new-7: the header's "in … v" picker only remembers the target;
    // Esc leaves the app where it was, Enter saves there and goes there.
    function test_the_capture_profile_picker_waits_for_submit() {
        const pB = tc.other("Picker target");
        tc.win.runCommand("quick-capture");
        const input = findChild(tc.win, "qc-input");
        tryVerify(() => input && input.visible);
        const qc = findChild(tc.win, "quick-capture-popup");
        verify(qc, "no capture popup");
        // The menu pick must replace a typed destination, including when
        // the picker is used before the 80 ms preview has caught up.
        input.text = "+" + tc.nameOf(tc.pA);
        qc._pickProfile(pB);
        compare(input.text, "");
        compare(qc._targetName, tc.nameOf(pB), "the header names the picked profile");
        compare(AppController.activeProfileId, tc.pA, "a pick alone switched the app");
        keyClick(Qt.Key_Escape);
        tryVerify(() => !input.visible);
        compare(AppController.activeProfileId, tc.pA, "Esc left the app in the picked profile");
        // Picked, then Enter: saved there, the app follows.
        tc.win.runCommand("quick-capture");
        tryVerify(() => input.visible);
        compare(qc._pickedProfileId, "", "the pick outlived its capture");
        const title = "picked capture " + Date.now();
        input.forceActiveFocus();
        input.text = title + " +" + tc.nameOf(tc.pA);
        qc._pickProfile(pB);
        compare(input.text.trim(), title);
        compare(qc._targetId, pB);
        input.cursorPosition = input.text.length;
        keyClick(Qt.Key_Return);
        tryCompare(AppController, "activeProfileId", pB);
        let found = false;
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++)
            if (AppController.taskById(String(m.data(m.index(i, 0), Qt.UserRole + 1))).title === title) found = true;
        verify(found, "the task is not in the picked profile");
    }

    // F1-new-8: Enter with the "+Profile" completion open takes the offered
    // profile (a partial "+Pr" is never one) and creates the task there.
    function test_enter_with_the_profile_completion_takes_it() {
        const pB = tc.other("Prcomplete");
        const name = tc.nameOf(pB);
        tc.win.runCommand("quick-capture");
        const input = findChild(tc.win, "qc-input");
        tryVerify(() => input && input.visible);
        input.forceActiveFocus();
        input.text = "";
        const title = "partial sigil " + Date.now();
        input.insert(0, title + " +Prcompl");
        input.cursorPosition = input.text.length;
        wait(150);
        keyClick(Qt.Key_Return);
        tryCompare(AppController, "activeProfileId", pB);
        let found = "";
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) {
            const t = AppController.taskById(String(m.data(m.index(i, 0), Qt.UserRole + 1)));
            if (String(t.title).indexOf("partial sigil") === 0) found = t.title;
        }
        compare(found, title, "the task went elsewhere or kept '+Prcompl' in its title (" + name + ")");
    }

    function test_the_editor_names_its_profile_and_takes_another() {
        const pB = tc.other("Editor target");
        tc.win.newTaskFull("");
        const ed = findChild(tc.win, "task-editor");
        tryVerify(() => ed.opened);
        const label = findChild(ed, "te-profile-name");
        verify(label.text.indexOf(tc.nameOf(tc.pA)) >= 0, label.text);
        const title = "editor sigil " + Date.now();
        findChild(ed, "te-title").text = title + " +" + tc.nameOf(pB);
        ed._refreshTitleChips();
        verify(label.text.indexOf(tc.nameOf(pB)) >= 0, "the header follows the +name: " + label.text);
        verify(ed._save(), "saved");
        tryCompare(AppController, "activeProfileId", pB);
        let found = false;
        const m = AppController.tasks;
        for (let i = 0; i < m.rowCount(); i++) {
            const t = AppController.taskById(String(m.data(m.index(i, 0), Qt.UserRole + 1)));
            if (t.title === title) found = true;
        }
        verify(found, "saved in the named profile under the title without the sigil");
    }

    function test_today_with_every_profile_labels_and_opens_in_place() {
        const pB = tc.other("Today other");
        AppController.activeProfileId = pB;
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.title = "other profile today " + Date.now();
        const now = new Date();
        d.scheduledAt = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        d.scheduledHasTime = false;
        verify(AppController.saveTask(d));
        AppController.activeProfileId = tc.pA;

        const s = JSON.parse(AppController.appSettingsJson || "{}");
        s.calendar = Object.assign({}, s.calendar || {}, { todayScope: "all" });
        AppController.appSettingsJson = JSON.stringify(s);
        AppController.selectedDate = new Date();
        AppController.openSection("today");
        const today = findChild(tc.win, "today-view");
        tryVerify(() => today && today.visible);
        tryVerify(() => today.allProfiles);
        const rows = (today.dayData.dayOnly || []).filter(r => r.id === d.id);
        compare(rows.length, 1, "another profile's task is on Today");
        compare(rows[0].profileId, pB);
        compare(rows[0].profileName, tc.nameOf(pB));
        verify(today._sub("task", rows[0]).indexOf(tc.nameOf(pB)) >= 0, "the row names its profile");
        // Read-only here: the task keys do not reach it.
        const otherRow = today._items().findIndex(it => it.kind === "task" && it.id === d.id && it.block.profileId === pB);
        verify(otherRow >= 0);
        today._placeIdx(otherRow);
        compare(today._cursorItem().block.profileId, pB);
        compare(today.cursorTaskId, "");
        compare(today._actionCardId(), "");
        // Enter opens it in its own profile.
        today.openCursor();
        tryCompare(AppController, "activeProfileId", pB);
        const doc = findChild(tc.win, "task-doc");
        tryVerify(() => doc.opened && doc.taskId === d.id);
    }
    function collect(item, name, out) {
        if (!item) return out;
        if (item.objectName === name) out.push(item);
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) collect(kids[i], name, out);
        return out;
    }
    function test_today_in_progress_names_another_profiles_task() {
        const pB = tc.other("Progress other");
        AppController.activeProfileId = pB;
        const d = AppController.newTaskDraft("prog");
        d._isNew = true;
        d.title = "other profile in progress " + Date.now();
        verify(AppController.saveTask(d));
        AppController.activeProfileId = tc.pA;

        const s = JSON.parse(AppController.appSettingsJson || "{}");
        s.calendar = Object.assign({}, s.calendar || {}, { todayScope: "all" });
        AppController.appSettingsJson = JSON.stringify(s);
        AppController.selectedDate = new Date();
        AppController.openSection("today");
        const today = findChild(tc.win, "today-view");
        tryVerify(() => today && today.visible && today.allProfiles);
        const rows = (today.dayData.inProgress || []).filter(r => r.id === d.id);
        compare(rows.length, 1, "another profile's task is in progress on Today");
        // Other tests leave tasks in progress too; the list shows the first
        // few and folds the rest under "+N more" - unfold it so the row is drawn.
        today._ipAll = true;
        const name = tc.nameOf(pB);
        tryVerify(() => {
            const labels = tc.collect(today, "today-inprogress-profile", []).concat(tc.collect(today, "today-lead-profile", []));
            return labels.some(l => l.visible && l.text === name);
        }, 3000, "the in-progress row names its profile");
        // This profile's rows carry no name.
        const own = tc.collect(today, "today-inprogress-profile", []).filter(l => l.visible && l.text.length === 0);
        compare(own.length, 0);
    }
}
