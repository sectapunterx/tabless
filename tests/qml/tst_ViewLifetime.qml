// Which views survive a view switch.
//
// Every view used to hang off one Loader whose sourceComponent was swapped, so
// switching away destroyed the item: the board lost its scroll position and
// column focus, and the notes editor lost its caret, its scroll and its whole
// undo history. Board, Notes and Docs are kept alive now; the cheap views are
// still rebuilt on demand.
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
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        verify(comp.status === Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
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
