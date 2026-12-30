// Where the keyboard is after the window changes under it: a view switch, a
// dialog closing, the tour going away — and which keys stand down meanwhile.
//
// After Ctrl+7 focus stayed on the hidden board, so nothing typed reached the
// note and Tab walked the top bar (PERA-5). After a dialog opened from a
// button, focus went back to the empty header search, which drew its syntax
// hint over the view and ate the next click (PERO-1). The day keys (T, G,
// Alt+arrows) fired from the header search and over menus and confirm dialogs
// (SHELL-3).
//
// Drives the real Main.qml with real key events.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "FocusFlow"
    when: windowShown

    property var win: null
    property var seeded: []

    function initTestCase() {
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        verify(comp.status === Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        tc.win.width = 1456;
        tc.win.height = 939;
        AppController.resetAllShortcuts();
        wait(1200);   // splash
        tc.win.requestActivate();
        AppController.currentView = "board";
        tryVerify(function () { return tc.win.activeViewItem() !== null; }, 3000);
        wait(100);
    }

    function cleanupTestCase() {
        if (tc.win) tc.win.destroy();
        tc.win = null;
    }

    function cleanup() {
        const ps = popups();
        for (let i = 0; i < ps.length; i++) if (ps[i].opened) ps[i].close();
        wait(150);
        for (let i = 0; i < tc.seeded.length; i++) AppController.deleteTask(tc.seeded[i]);
        tc.seeded = [];
        AppController.clearPendingUndo();
        tc.win.searchText = "";
        const s = search();
        if (s) s.text = "";
        AppController.currentView = "board";
        wait(50);
        tc.win.focusActiveView();
    }

    function typeName(o) {
        const s = String(o);
        const i = s.indexOf("(");
        return i > 0 ? s.slice(0, i) : s;
    }
    function popups() {
        const out = [];
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened !== undefined && o.open !== undefined) out.push(o);
        }
        return out;
    }
    function popup(prefix) {
        const ps = popups();
        for (let i = 0; i < ps.length; i++)
            if (typeName(ps[i]).indexOf(prefix) === 0 || ps[i].objectName === prefix) return ps[i];
        return null;
    }
    function find(root, pred) {
        if (!root) return null;
        if (pred(root)) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = find(kids[i], pred);
            if (r) return r;
        }
        return null;
    }
    function search() {
        return find(tc.win.contentItem, function (it) { return it.objectName === "topbar-search"; });
    }
    function focusIsInView() {
        const v = tc.win.activeViewItem();
        for (let p = tc.win.activeFocusItem; p; p = p.parent) if (p === v) return true;
        return false;
    }
    function switchTo(view) {
        AppController.currentView = view;
        tryVerify(function () { return tc.win.activeViewItem() !== null && tc.win.activeViewItem().visible; }, 3000);
        wait(50);
    }

    // PERA-5: Notes takes the keyboard into the note (onto the drawn note,
    // where the keymap works, A4-4, or into the text of an empty one); back
    // on the board it is the board's.
    function test_view_switch_hands_the_keyboard_to_the_view() {
        tc.win.focusActiveView();
        switchTo("notes");
        tryVerify(focusIsInView, 2000, "focus after switching to Notes: " + typeName(tc.win.activeFocusItem));
        switchTo("board");
        tryVerify(focusIsInView, 2000, "focus after switching to the board: " + typeName(tc.win.activeFocusItem));
        switchTo("week");
        tryVerify(focusIsInView, 2000, "focus after switching to the week: " + typeName(tc.win.activeFocusItem));
    }

    function test_escape_on_a_notification_resumes_the_query_instead_of_clearing_it() {
        const field = search();
        field.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Q);
        const typed = field.text;
        verify(typed.length > 0);
        const notify = findChild(tc.win.contentItem, "toast");
        verify(!!notify);
        notify.clear();
        let ran = false;
        notify.showWithAction("Try again later", "Retry", 20, () => { ran = true; }, "warning");
        const close = findChild(notify.cardsItem, "toast-dismiss");
        verify(!!close && close.visible);
        close.forceActiveFocus(Qt.TabFocusReason);
        tryVerify(() => close.activeFocus);
        keyClick(Qt.Key_Escape);
        tryCompare(notify, "count", 0);
        tryVerify(() => field.activeFocus);
        compare(field.text, typed);
        verify(!ran);
    }

    // A view change should not drop a query that is still being typed.
    function test_view_switch_leaves_a_typed_query_alone() {
        const s = search();
        s.forceActiveFocus();
        keyClick(Qt.Key_Q);
        switchTo("month");
        verify(s.activeFocus, "the switch took the keyboard out of the search");
    }

    // PERO-1: a dialog opened while the header search held focus with nothing
    // in it gives the keyboard to the view when it closes.
    function test_closing_a_dialog_skips_the_idle_header_search() {
        const s = search();
        s.forceActiveFocus();
        verify(s.activeFocus);
        const go = popup("go-to-date");
        go.openAt(AppController.selectedDate, tc.win.contentItem);
        tryCompare(go, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(go, "opened", false);
        tryVerify(focusIsInView, 2000, "focus after the dialog: " + typeName(tc.win.activeFocusItem));
        verify(!s.activeFocus);
    }


    // SHELL-3: the day keys wait while a text field or a dialog has the
    // keyboard, and work from the view.
    function test_day_keys_stand_down_in_fields_and_dialogs() {
        const day = new Date(2031, 4, 14);
        AppController.selectedDate = day;
        const s = search();
        s.forceActiveFocus();
        keyClick(Qt.Key_Left, Qt.AltModifier);
        verify(Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd") === "2031-05-14",
               "Alt+Left in the header search moved the day");
        s.text = "";

        const b = tc.win.activeViewItem();
        const confirm = (function () {
            const d = b.data || [];
            for (let i = 0; i < d.length; i++) if (d[i] && d[i].objectName === "confirm-delete-column") return d[i];
            return null;
        })();
        verify(confirm !== null);
        tc.win.focusActiveView();
        confirm.open();
        tryCompare(confirm, "opened", true);
        keyClick(Qt.Key_G);
        wait(50);
        compare(popup("go-to-date").opened, false, "G opened go-to-date over a confirm dialog");
        keyClick(Qt.Key_Left, Qt.AltModifier);
        verify(Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd") === "2031-05-14",
               "Alt+Left moved the day under a confirm dialog");
        confirm.close();
        tryCompare(confirm, "opened", false);
        tryVerify(function () { return !tc.win._dimmerShown; }, 2000);

        tc.win.focusActiveView();
        tryVerify(function () { return !tc.win._viewKeysBlocked; }, 2000);
        // The next independent keystroke works immediately after closing the popup.
        keyClick(Qt.Key_Left, Qt.AltModifier);
        compare(Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd"), "2031-05-13", "Alt+Left from the view");
    }


    // IDIOT-KNOW-12: the Alt of Alt+Left closes an open card menu by itself;
    // the Left that follows does not page the day behind it.
    function test_alt_left_over_a_card_menu_keeps_the_day_data() {
        return [{tag: "popup", row: false}, {tag: "focused menu item", row: true}];
    }
    function test_alt_left_over_a_card_menu_keeps_the_day(data) {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "FOCUSFLOW-1";
        d.title = "focusflow menu probe";
        AppController.saveTask(d);
        const td = AppController.today;
        AppController.rescheduleTask(d.id, "scheduled", new Date(td.getFullYear(), td.getMonth(), td.getDate(), 15, 0), true);
        AppController.selectedDate = td;
        switchTo("today");
        tc.win.focusActiveView();
        const v = tc.win.activeViewItem();
        for (let i = 0; i < 20 && String(v.cursorKey) !== "task:" + d.id; i++) keyClick(Qt.Key_J);
        compare(String(v.cursorKey), "task:" + d.id);
        keyClick(Qt.Key_M);
        tryVerify(function () { return tc.win._focusInPopup; }, 2000, "the card menu has the keyboard");
        if (data.row) {
            keyClick(Qt.Key_Down);
            tryVerify(() => tc.win.activeFocusItem && tc.win.activeFocusItem.objectName === "tc-menu-edit");
        }
        keyPress(Qt.Key_Alt, Qt.AltModifier);
        if (data.row) wait(470);
        keyPress(Qt.Key_Left, Qt.AltModifier);
        keyRelease(Qt.Key_Left, Qt.AltModifier);
        keyRelease(Qt.Key_Alt);
        compare(Qt.formatDate(AppController.selectedDate, "yyyy-MM-dd"), Qt.formatDate(td, "yyyy-MM-dd"));
        verify(!tc.win._popupAltHeld, "releasing Alt ends the menu gesture");
        AppController.deleteTask(d.id);
        AppController.clearPendingUndo();
    }
}
