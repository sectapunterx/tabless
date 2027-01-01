// The keyboard cheat sheet (APP-272): every catalogue key is on it, the
// search finds rows by action or key (in either layout), and a rebinding
// changes what it shows.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "KeyCheatSheet"
    when: windowShown
    width: 1300
    height: 900

    Component {
        id: sheetComp
        KeyCheatSheet {}
    }

    function make() {
        const s = createTemporaryObject(sheetComp, tc);
        verify(s !== null);
        return s;
    }

    function cleanup() {
        AppController.resetAllShortcuts();
    }

    // The sheet and the catalogue are the same set of actions.
    function test_the_sheet_is_the_catalogue() {
        const s = make();
        const shown = {};
        for (const id of s.allIds()) shown[id] = true;
        const ids = {};
        for (const c of AppController.shortcuts) {
            ids[c.id] = true;
            verify(shown[c.id] === true, c.id + " is not on the sheet");
        }
        for (const id in shown) verify(ids[id] === true, id + " is on the sheet but not in the catalogue");
    }

    function test_the_search_filters_by_action_and_by_key() {
        const s = make();
        const copyId = { ids: ["task.copyId"] };
        const board = { label: "keys.row.goBoard", ids: ["view.board"] };
        const palette = { ids: ["palette.open", "palette.open.alt"] };
        verify(s.matches(copyId, ""));
        verify(s.matches(copyId, AppController.shortcutLabel("task.copyId").slice(0, 4)), "by its name");
        verify(s.matches(copyId, "y y"), "by its key");
        verify(!s.matches(copyId, "g b"));
        verify(s.matches(board, "g b"));
        // macOS writes it ⌘K; the spelled-out search is the Windows/Linux one.
        if (Qt.platform.os !== "osx") verify(s.matches(palette, "ctrl k"), "Ctrl K by its key");
        verify(s.matches(palette, "л"), "л is the K key of ЙЦУКЕН");
        verify(s.matches(palette, "к"), "к is k said in Russian");
        // On screen: a search hides the groups with nothing in it.
        s.open();
        tryCompare(s, "opened", true);
        s.query = "y y";
        wait(50);
        const shownGroups = groups(s.contentItem, []).filter(g => g.visible).length;
        verify(shownGroups >= 1 && shownGroups <= 3, "groups shown for 'y y': " + shownGroups);
        s.close();
    }
    function groups(root, out) {
        if (!root) return out;
        if (String(root.objectName).indexOf("key-sheet-group-") === 0) out.push(root);
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) groups(kids[i], out);
        return out;
    }

    function test_groups_wait_for_first_open_and_survive_an_unchanged_reopen() {
        const s = make();
        const sections = () => groups(s.contentItem, []);
        compare(sections().length, 0);
        verify(AppController.setShortcut("task.copyId", "Ctrl+Alt+I"));
        compare(sections().length, 0);
        s.open();
        tryCompare(s, "opened", true);
        tryVerify(() => sections().length > 0);
        const first = sections()[0];
        const search = findChild(s.contentItem, "key-sheet-search");
        tryCompare(search, "activeFocus", true);
        compare(s.keysOf({ids: ["task.copyId"]}), [AppController.keyText("Ctrl+Alt+I")]);
        s.close();
        tryCompare(s, "visible", false);
        s.open();
        tryCompare(s, "opened", true);
        verify(sections()[0] === first, "reopening the unchanged sheet reuses its groups");
        tryCompare(search, "activeFocus", true);
        AppController.resetShortcut("task.copyId");
        compare(s.keysOf({ids: ["task.copyId"]}), ["y y"]);
        s.close();
    }

    // DG-133: the areas of X-Keys and "Changed in 0.8.0", and nothing else —
    // no area for the rest of the catalogue, no row without a key.
    function test_only_the_sheet_areas_and_no_unbound_rows() {
        const s = make();
        s.open();
        tryCompare(s, "opened", true);
        wait(50);
        const ids = groups(s.contentItem, []).filter(g => g.visible).map(g => String(g.objectName).replace("key-sheet-group-", ""));
        compare(ids.sort(), ["changed", "copy", "find", "go", "move", "moveTask", "select", "task", "view"]);
        // Docs has a key now (g d, A7-10) and its row in "Go to"; the archive
        // still has none.
        let docsRow = false;
        for (const g of s.groups)
            for (const r of g.rows) {
                verify(r.ids.indexOf("view.archive") < 0);
                docsRow = docsRow || r.ids.indexOf("view.docs") >= 0;
            }
        verify(docsRow, "no Docs row in the sheet");
        s.close();
    }

    function test_groups_fill_the_first_available_column_and_search_can_be_cleared() {
        const s = make();
        s.open();
        tryCompare(s, "opened", true);
        const shown = () => groups(s.contentItem, []).filter(g => g.visible);
        function placed() {
            const sections = shown();
            if (sections.length < 6) return false;
            const bottom = {};
            let packed = false;
            for (const section of sections) {
                if (!section.width || !section.height) return false;
                const prev = bottom[section.x];
                if (prev !== undefined) {
                    if (Math.abs(section.y - prev - Theme.sp2xl) > 2) return false;
                    packed = true;
                }
                bottom[section.x] = section.y + section.height;
            }
            return packed;
        }
        tryVerify(placed);
        s.query = "y y";
        const clear = findChild(s.contentItem, "key-sheet-clear");
        tryVerify(() => clear.visible && shown().length < 4);
        mouseClick(clear);
        tryVerify(() => findChild(s.contentItem, "key-sheet-search").activeFocus && s.query === "");
        tryVerify(placed);
        s.width = Theme.px(465);
        tryVerify(() => placed() && shown().every(g => g.x === 0));
        s.close();
    }

    // A rebinding changes the key on the sheet.
    function test_a_rebinding_shows_on_the_sheet() {
        const s = make();
        compare(s.keysOf({ ids: ["task.copyId"] }), ["y y"]);
        verify(AppController.setShortcut("task.copyId", "Ctrl+Alt+I"));
        compare(s.keysOf({ ids: ["task.copyId"] }), [AppController.keyText("Ctrl+Alt+I")]);
        // A run of keys reads as one: "1…4".
        compare(s.keysOf({ range: true, ids: ["task.priority0", "task.priority1", "task.priority2", "task.priority3"] }), ["1…4"]);
    }

    function test_rebinding_the_middle_of_a_range_keeps_the_real_keys_visible() {
        const s = make();
        const priorities = { range: true, ids: ["task.priority0", "task.priority1", "task.priority2", "task.priority3"] };
        verify(AppController.setShortcut("task.priority1", "Ctrl+Alt+I"));
        compare(s.keysOf(priorities), ["1", AppController.keyText("Ctrl+Alt+I"), "3", "4"]);
        verify(s.matches(priorities, "ctrl alt i"));
    }

    function test_filter_finds_modifiers_before_the_last_key_is_typed() {
        const s = make();
        const action = { ids: [], fixed: "Ctrl+Shift+D" };
        for (const q of ["Ctrl+Shift+", "Ctrl + Shift +", "Shift Ctrl", "⌘⇧", "контрл шифт"]) {
            verify(s.matches(action, q), q);
            verify(!s.matches({ids: [], fixed: "Ctrl+D"}, q), q);
        }
        verify(!s.matches(action, "Ctrl++"));
        verify(s.matches({ ids: [], fixed: "Ctrl++" }, "Ctrl++"));
        s.open();
        tryCompare(s, "opened", true);
        s.query = "Ctrl+Shift+";
        tryVerify(() => !s.nothingFound && groups(s.contentItem, []).some(g => g.visible));
        s.close();
    }

    function test_escape_and_back_clear_a_filter_before_closing() {
        const s = make();
        s.open();
        tryCompare(s, "opened", true);
        s.query = "zzqqxx";
        keyClick(Qt.Key_Escape);
        tryCompare(s, "query", "");
        verify(s.opened);
        s.query = "g b";
        verify(s.dismissTop());
        compare(s.query, "");
        verify(s.opened);
        keyClick(Qt.Key_Escape);
        tryCompare(s, "opened", false);
    }

    // PERSONA-12: "статус" finds the column move; a search that finds
    // nothing says so. PERSONA-8: Ctrl+Enter ticks a checklist item, on the
    // sheet. IDIOT-SHELL-15: the key that opens the sheet closes it.
    function test_search_words_nothing_found_and_closing_key() {
        const s = make();
        verify(s.matches({ label: "keys.row.moveColumn", words: "keys.words.moveColumn", ids: ["board.moveLeft"] },
                         I18n.t("keys.words.moveColumn").split(" ")[0]));
        compare(s.keysOf({ label: "keys.row.toggleItem", ids: [], fixed: "Ctrl+Return" }), [AppController.keyText("Ctrl+Return")]);
        s.open();
        tryCompare(s, "opened", true);
        s.query = "zzqqxx";
        wait(50);
        verify(s.nothingFound);
        verify(findChild(s.contentItem, "key-sheet-nothing").visible);
        s.query = "";
        verify(!s.nothingFound);
        const seq = AppController.shortcutFor("hotkeys.open");
        if (seq === "Ctrl+/") {
            keyClick(Qt.Key_Slash, Qt.ControlModifier);
            tryCompare(s, "opened", false);
        } else {
            s.close();
        }
    }

    // A6-13 / EYES-2: after the arrival the sheet stands centred and wholly
    // inside the window; it used to stay 3 % of its size right and down of
    // the centre (placed from its 0.94 arrival size) and ran past the edge.
    function test_the_sheet_is_centred_after_it_arrives() {
        const s = make();
        s.open();
        tryCompare(s, "opened", true);
        wait(Theme.durMove + 200);
        const ov = s.contentItem.parent.parent;  // the overlay, while open
        verify(ov !== null);
        const p = s.contentItem.parent.mapToItem(ov, 0, 0);
        verify(Math.abs(p.x - (ov.width - s.width) / 2) <= 1, "left " + p.x + " width " + s.width + " in " + ov.width);
        verify(Math.abs(p.y - (ov.height - s.height) / 2) <= 1, "top " + p.y + " height " + s.height + " in " + ov.height);
        verify(p.x + s.width <= ov.width && p.y + s.height <= ov.height, "inside the window");
        s.close();
    }
}
