// Which views survive a view switch.
//
// Every view used to hang off one Loader whose sourceComponent was swapped, so
// switching away destroyed the item: the board lost its scroll position and
// column focus, and the notes editor lost its caret, its scroll and its whole
// undo history. Each workspace now gets built on first use and survives
// subsequent visits. A clean launch should not construct the other screens.
//
// The window itself is instantiated so this tests the real wiring in Main.qml
// rather than a look-alike.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "ViewLifetime"
    when: windowShown

    property var win: null
    property string savedView: ""

    function initTestCase() {
        tc.savedView = AppController.currentView;
        AppController.markWelcomeSeen();
        AppController.ackWhatsNew();
        AppController.currentView = "today";
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        verify(comp.status === Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        const splash = findChild(tc.win, "splash");
        verify(splash && !splash.visible, "returning users can read the first frame");
        tryVerify(() => !!tc.win.activeViewItem() && tc.win.activeViewItem().visible);
        tc.win.requestActivate();
        // Cover the former 1.8 s idle timer. An unopened workspace should
        // still be absent, even after the event loop has been idle.
        wait(2200);
        compare(AppController.currentView, "today");
        verify(!tc.win._boardItem && !tc.win._listItem);
        for (const name of ["task-doc", "event-panel", "ws-element-inspector", "notes-list-pane",
                            "first-run", "ci-popover", "git-context", "git-work-dialog", "person-editor", "person-picker",
                            "profile-editor", "profile-move-dialog", "calendar-export-options"])
            verify(!findChild(tc.win, name), name + " constructed before use");
    }

    function cleanupTestCase() {
        if (tc.win) {
            tc.win.destroy();
            tc.win = null;
        }
        AppController.currentView = tc.savedView;
    }

    function show(view) {
        AppController.currentView = view;
        // The loaders latch on currentViewChanged; give the item a turn to
        // come up before asking for it.
        tryVerify(function () { return tc.win.activeViewItem() !== null; }, 3000,
                  "no item for view " + view);
        return tc.win.activeViewItem();
    }

    function test_00_first_month_does_not_build_a_second_calendar() {
        const month = show("month");
        const cal = findChild(tc.win.contentItem, "calendar-view");
        verify(cal && month);
        compare(cal.zoom, "month");
        verify(!findChild(cal, "week-hour-scroll"));
        show("today");
        compare(cal.zoom, "month");
        verify(!findChild(cal, "week-hour-scroll"));
        verify(show("week") !== month);
        verify(!!findChild(cal, "week-hour-scroll"));
        verify(!findChild(cal, "week-block-menu"));
        compare(show("month"), month);
    }

    function test_tray_pauses_visible_rebuilds_and_coalesces_updates() {
        const today = show("today");
        tryCompare(today, "activeView", true);
        wait(0);
        try {
            tc.win.hide();
            tryCompare(today, "activeView", false);
            const rev = today._rev;
            for (let i = 0; i < 50; ++i) today.requestRefresh();
            wait(0);
            compare(today._rev, rev);
            verify(today._dirtyWhileInactive);
            tc.win.showNormal();
            tryCompare(today, "activeView", true);
            compare(today._rev, rev + 1);
            verify(!today._dirtyWhileInactive);
        } finally {
            tc.win.showNormal();
        }
    }

    function test_the_first_task_opens_synchronously_and_reuses_the_sheet() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "SHEET-1";
        d.title = "Return to the same issue";
        verify(AppController.saveTask(d));
        try {
            tc.win.openTask(d.id);
            const first = findChild(tc.win.contentItem, "task-doc");
            verify(first && first.opened);
            compare(first.taskId, d.id);
            verify(!tc.win.eventEditor);
            first.close();
            tryCompare(first, "opened", false);
            tc.win.openTask(d.id);
            compare(tc.win.taskDoc, first);
            verify(first.opened);
        } finally {
            tc.win.taskDoc?.close();
            AppController.deleteTask(d.id);
        }
    }

    function test_profile_command_owns_its_modal_scope_and_keeps_the_editor() {
        tc.win.runCommand("profile.new");
        const editor = findChild(tc.win, "profile-editor");
        verify(!!editor);
        tryCompare(editor, "opened", true);
        verify(tc.win._contactOrProfileOpen);
        verify(tc.win._modalOpen);
        verify(!findChild(tc.win, "person-editor"));
        editor.close();
        tryCompare(tc.win, "_contactOrProfileOpen", false);
        tc.win.runCommand("profile.new");
        tryCompare(editor, "opened", true);
        compare(findChild(tc.win, "profile-editor"), editor);
        editor.close();
        tryCompare(editor, "visible", false);
    }

    function test_git_requests_load_only_the_requested_form() {
        const request = { owner: AppController.activeProfileId, token: "no-worktree", choices: [] };
        AppController.gitContextRequested(request);
        const context = findChild(tc.win, "git-context");
        verify(!!context);
        tryCompare(context, "opened", true);
        verify(!findChild(tc.win, "git-work-dialog"));
        context.close();
        tryCompare(context, "visible", false);
        AppController.gitWorkRequested(request);
        const work = findChild(tc.win, "git-work-dialog");
        verify(!!work);
        tryCompare(work, "opened", true);
        work.close();
        tryCompare(work, "visible", false);
    }

    // The three that hold state the user would notice losing.
    function test_board_survives_a_round_trip() {
        const first = show("board");
        show("list");
        const second = show("board");
        compare(second, first, "the board must be the same item, not a rebuilt one");
    }

    function test_notes_survives_a_round_trip() {
        const first = show("notes");
        show("board");
        const second = show("notes");
        compare(second, first, "the notes editor must keep its caret, scroll and undo history");
    }

    // Board and Knowledge coexist once visited — one does not replace another.
    function test_the_kept_views_do_not_evict_each_other() {
        const board = show("board");
        const notes = show("notes");
        show("board");

        compare(tc.win.activeViewItem(), board);
        verify(notes !== null);
        verify(board !== notes);
    }

    // Docs is its own screen of Knowledge again, the same NotesView in its
    // docs mode (DG-070, revised).
    function test_docs_is_the_notes_view_in_docs_mode() {
        const notes = show("notes");
        compare(notes.mode, "notes");
        show("board");
        compare(show("docs"), notes);
        compare(AppController.currentView, "docs");
        compare(notes.mode, "docs");
        show("today");
        compare(notes.mode, "docs", "leaving Docs must not switch a hidden editor into Notes");
        compare(show("docs"), notes);
        show("notes");
        compare(notes.mode, "notes");
    }

    // Exactly one view is on screen at a time — keeping three alive must not
    // stack them.
    function test_only_the_current_view_is_visible() {
        show("notes");
        const notes = tc.win.activeViewItem();
        verify(notes.visible || notes.parent.visible, "the current view is shown");

        show("board");
        // The notes item still exists, but its loader is hidden.
        verify(!notes.parent.visible, "a view that is not current must be hidden");
    }

    // Today, List and Calendar are also kept alive (their reactive updates
    // frozen while hidden) so switching tabs never tears down or rebuilds them.
    function test_all_workspace_views_survive_a_round_trip() {
        const listFirst = show("list");
        const todayFirst = show("today");
        const weekFirst = show("week");
        const monthFirst = show("month");
        show("board");
        compare(show("list"), listFirst, "the list view stays alive across tab switches");
        compare(show("today"), todayFirst, "today stays alive across tab switches");
        compare(show("week"), weekFirst, "the week grid stays alive across tab switches and zoom toggles");
        compare(show("month"), monthFirst, "the month grid stays alive across tab switches and zoom toggles");
    }

    function test_rapid_round_trip_across_kept_views_stays_fast() {
        const views = ["today", "board", "list", "week", "month", "notes", "today"];
        for (let i = 0; i < views.length; i++) show(views[i]);

        const t0 = Date.now();
        for (let r = 0; r < 3; r++) {
            for (let i = 0; i < views.length; i++) {
                AppController.currentView = views[i];
                verify(tc.win.activeViewItem() !== null);
            }
        }
        wait(0);
        const elapsedMs = Date.now() - t0;
        verify(elapsedMs < 2000, "3 full 7-step tab round-trips took " + elapsedMs + " ms");
    }
}
