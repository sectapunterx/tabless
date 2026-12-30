// Floating windows take system keyboard focus. Keep them out of the
// Main-window keyboard tests, including under the offscreen platform.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ProfileCompanion"
    when: windowShown

    property var win: null
    property string pA: ""
    property var made: []
    property string settingsBefore: ""

    function initTestCase() {
        tc.win = tc;
        tc.pA = AppController.activeProfileId;
        tc.settingsBefore = AppController.appSettingsJson;
    }
    function cleanup() {
        AppController.appSettingsJson = tc.settingsBefore;
        AppController.activeProfileId = tc.pA;
        AppController.clearSelection();
        for (let i = 0; i < tc.made.length; i++) AppController.deleteProfile(tc.made[i]);
        tc.made = [];
        AppController.clearPendingUndo();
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

    function test_compact_focus_shows_the_sixth_open_step_and_the_breadcrumb() {
        const id = tc.mk("Resume the build");
        AppController.setTaskChecklistText(id, "- [x] A\n- [x] B\n- [x] C\n- [x] D\n- [x] E\n- [ ] F");
        AppController.saveContextBreadcrumb(id, "check artifacts");
        AppController.startImmersion(id);
        const pill = createTemporaryQmlObject('import TodoCpp; FocusPillWindow { visible: true; checklistOpen: true }', tc.win);
        try {
            tryCompare(pill, "taskId", id);
            compare(pill.checklist.length, 6);
            compare(pill.checklist[0].text, "F");
            compare(pill.ckDone, 5);
            compare(findChild(pill, "focus-pill-status").text, "check artifacts");
            AppController.saveContextBreadcrumb(id, "reopen deployment");
            tryCompare(findChild(pill, "focus-pill-status"), "text", "reopen deployment");
            // The state is filled synchronously. The floating window can
            // still be waiting for its own first layout and expose event.
            const timer = findChild(pill, "focus-pill-timer");
            verify(!!timer);
            pill.requestActivate();
            waitForRendering(timer);
            tryVerify(() => timer.visible && timer.enabled && timer.width > 0 && timer.height > 0);
            const list = findChild(pill, "focus-pill-checklist");
            verify(!!list);
            tryCompare(list, "count", 6);
            tryVerify(() => list.height > 0 && list.contentHeight > list.height);
            list.positionViewAtEnd();
            tryVerify(() => list.contentY > 0);
            const nav = findChild(pill, "tool-keys");
            verify(!!nav);
            nav.navButton(-1);
            tryCompare(pill, "checklistOpen", false);
            verify(pill.task.isTiming, "immersion did not start the timer");
            let clicks = 0;
            timer.clicked.connect(() => ++clicks);
            mouseClick(timer, timer.width / 2, timer.height / 2);
            compare(clicks, 1, "the timer button did not receive the click");
            tryVerify(() => !AppController.taskById(id).isTiming, 3000, "the task kept running");
            tryVerify(() => !pill.task.isTiming, 3000, "the pill missed the pause");
            verify(AppController.immersion);
            verify(!pill.session.seconds.running, "a paused clock still wakes every second");
            pill.session.setTimebox(25);
            verify(pill.session.seconds.running);
            verify(pill.session.deadline.running);
        } finally {
            AppController.stopImmersion();
            AppController.saveContextBreadcrumb(id, "");
            AppController.deleteTask(id);
        }
    }

    function test_compact_focus_does_not_carry_timebox_to_the_next_session() {
        const id = tc.mk("Short review");
        AppController.startImmersion(id);
        const view = createTemporaryQmlObject('import TodoCpp; ImmersionView { width: 900; height: 660 }', tc.win);
        try {
            view.session.setTimebox(25);
            view.compactMode = true;
            const start = view.session.timeboxStartedMs;
            compare(view.session.timeboxMinutes, 25);
            verify(start > 0);
            view.session.extendTimebox(10);
            compare(view.session.timeboxMinutes, 35);
            compare(view.session.timeboxStartedMs, start);
            view.session.timeboxStartedMs = Date.now() - 50 * 60000;
            verify(view.session.timeboxFinished);
            view.session.extendTimebox(10);
            verify(!view.session.timeboxFinished);
            verify(view.session.endsAt > Date.now() + 9 * 60000, "a late break still grants ten minutes");
            AppController.stopImmersion();
            tryCompare(view, "compactMode", false);
            compare(view.session.timeboxMinutes, 0);
            verify(!view.session.deadline.running);
            verify(!view.session.seconds.running);
            AppController.startImmersion(id);
            verify(!view.compactMode && !view.timeboxFinished);
            compare(view.session.timeboxStartedMs, 0);
        } finally {
            AppController.stopImmersion();
            AppController.deleteTask(id);
        }
    }

    function test_quick_input_belongs_to_the_original_profile() {
        const a = tc.other("Quick owner A");
        const b = tc.other("Quick owner B");
        AppController.activeProfileId = a;
        const companion = createTemporaryQmlObject('import TodoCpp; CompanionWindow {}', tc.win);
        const field = findChild(companion, "companion-quick-input");
        verify(!!field);
        field.text = "sanity check A";
        AppController.activeProfileId = b;
        compare(field.text, "");
        field.text = "sanity check B";
        AppController.activeProfileId = a;
        compare(field.text, "sanity check A");
        AppController.activeProfileId = b;
        compare(field.text, "sanity check B");
    }

    function test_switch_requires_the_timer_that_was_shown() {
        const first = tc.mk("Started");
        const target = tc.mk("Requested");
        const replacement = tc.mk("From the other window");
        const companion = createTemporaryQmlObject('import TodoCpp; CompanionWindow { visible: true }', tc.win);
        try {
            const dialog = findChild(companion, "companion-switch-timer");
            verify(!!dialog);
            AppController.startTaskTimer(first);
            dialog.start(target, false);
            tryCompare(dialog, "opened", true);
            AppController.startTaskTimer(replacement);
            dialog.confirm();
            compare(dialog.stale, true);
            compare(AppController.runningTimer().id, replacement);
            dialog.close();
            tryCompare(dialog, "visible", false);
            dialog.start(target, false);
            tryCompare(dialog, "opened", true);
            dialog.confirm();
            compare(AppController.runningTimer().id, target);
        } finally {
            for (const id of [first, target, replacement]) AppController.deleteTask(id);
        }
    }

    function test_display_duration_uses_absolute_times() {
        compare(I18n.fmtElapsed(61), "1:01");
        compare(I18n.fmtElapsed(3607), "1:00:07");
        compare(I18n.fmtElapsed(-5), "0:00");
        const t = {trackedSeconds: 7, startedAt: new Date(5000)};
        compare(I18n.elapsedAt(t, 4000), 7);
        compare(I18n.elapsedAt(t, 185999), 187);
        compare(I18n.elapsedAt({trackedSeconds: 9}, 4500), 9);
    }

    function test_companion_saves_to_its_original_document_inside_debounce() {
        const a = tc.other("Scratch owner");
        const b = tc.other("Personal");
        AppController.activeProfileId = b;
        const privateId = AppController.newNote("Scratchpad", "");
        AppController.setNoteBody(privateId, "personal note");
        AppController.setNotePinned(privateId, true);
        AppController.activeProfileId = a;
        const companion = createTemporaryQmlObject('import TodoCpp; CompanionWindow { activeTab: "scratchpad" }', tc.win);
        verify(companion);
        const field = findChild(companion, "companion-scratchpad-input");
        verify(field);
        field.text = "release checklist";
        // Same turn, before the editor's debounce timer can fire.
        AppController.activeProfileId = b;
        wait(470);
        compare(AppController.noteBody(privateId), "personal note");
        compare(field.text, "");
        field.text = "home checklist";
        AppController.activeProfileId = a;
        compare(field.text, "release checklist");
        const id = AppController.scratchpadNoteId();
        verify(AppController.renameNote(id, "Renamed staging note"));
        compare(AppController.scratchpadNoteId(), id);
        AppController.activeProfileId = b;
        compare(field.text, "home checklist");
        compare(AppController.noteBody(privateId), "personal note");
        verify(AppController.scratchpadNoteId() !== privateId);
    }
}
