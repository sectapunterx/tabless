// The floating calculator has a separate tab chain from Main. Keep tests
// local and synthetic. No clipboard access or global shortcuts are needed.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "DevToolsWindow"
    when: windowShown
    visible: true
    width: 900
    height: 600

    Component { id: launcher; DevToolsWindow {} }

    // Repeater delegates belong to the visual tree. A QObject search from
    // the separate Window only sees the static objects on Qt 6.11.
    function findIn(node, name) {
        if (!node) return null;
        if (node.objectName === name) return node;
        for (const child of node.children || []) {
            const result = findIn(child, name);
            if (result) return result;
        }
        return null;
    }

    function openTools() {
        const w = createTemporaryObject(launcher, null);
        verify(!!w);
        w.summon(null);
        const field = findChild(w, "devtools-input");
        tryVerify(() => w.visible && field.activeFocus);
        return w;
    }

    function test_existing_input_is_preserved_until_dismissed() {
        const w = openTools();
        const field = findChild(w, "devtools-input");
        compare(field.text, "");
        field.text = "2 * (3 + 4)";
        tryVerify(() => w.results.length > 0);
        compare(w.results[0].value, "14");
        w.summon(null);
        compare(field.text, "2 * (3 + 4)");
        findChild(w, "devtools-paste").forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Escape);
        tryCompare(w, "visible", false);
        compare(field.text, "");
        compare(w.results.length, 0);
    }

    function test_clear_stays_in_the_tool_and_undo_restores_the_input() {
        const w = openTools();
        const field = findChild(w, "devtools-input");
        const clear = findChild(w, "devtools-clear");
        verify(clear && !clear.visible);
        field.text = "2 * (3 + 4)";
        tryVerify(() => clear.visible && w.results.length > 0);
        mouseClick(clear);
        tryVerify(() => field.activeFocus && !field.text && !clear.visible && w.visible);
        compare(w.results.length, 0);
        verify(field.canUndo);
        field.undo();
        compare(field.text, "2 * (3 + 4)");
        tryVerify(() => w.results.length > 0);
        compare(w.results[0].value, "14");
        keyClick(Qt.Key_Escape);
        tryCompare(w, "visible", false);
    }

    function test_mouse_back_dismisses_one_layer_at_a_time() {
        const w = openTools();
        const keys = findChild(w, "tool-keys");
        const field = findChild(w, "devtools-input");
        field.text = "123 * 42";
        const popup = createTemporaryQmlObject('import QtQuick.Controls.Basic; Popup { focus: true; width: 120; height: 65 }', w.contentItem);
        popup.open();
        tryCompare(popup, "opened", true);
        keys.navButton(-1);
        tryCompare(popup, "visible", false);
        compare(w.visible, true);
        compare(field.text, "123 * 42");
        tryVerify(() => field.activeFocus);
        keys.navButton(-1);
        tryCompare(w, "visible", false);
        compare(field.text, "");
    }

    function test_find_and_close_are_local_to_the_utility() {
        const source = createTemporaryQmlObject('import QtQuick; Window { visible:true; width:640; height:480 }', tc);
        source.requestActivate();
        tryCompare(source, "active", true);
        const w = createTemporaryObject(launcher, null);
        w.hostWindow = source;
        w.summon(null);
        const field = findChild(w, "devtools-input");
        tryVerify(() => w.visible && field.activeFocus);
        field.text = "123 * 42";
        findChild(w, "devtools-paste").forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        tryVerify(() => field.activeFocus);
        compare(field.text, "123 * 42");
        keyClick(Qt.Key_W, Qt.ControlModifier);
        tryCompare(w, "visible", false);
        verify(source.visible);
        tryCompare(source, "active", true);
        source.hide();
        compare(field.text, "");
    }

    function test_tools_menu_can_jump_to_its_first_and_last_command() {
        const tools = createTemporaryQmlObject('import TodoCpp; ToolsPopover {}', tc);
        tools.openAt(tc);
        tryCompare(tools, "opened", true);
        keyClick(Qt.Key_Home);
        tryVerify(() => !!tools.currentTool);
        const first = tools.currentTool;
        keyClick(Qt.Key_End);
        tryVerify(() => tools.currentTool !== first);
        compare(tools.currentTool.commandId, "palette.commands");
        keyClick(Qt.Key_Home);
        tryCompare(tools, "currentTool", first);
        tools.close();
    }

    function test_examples_work_and_leave_the_text_ready_to_replace() {
        const w = openTools();
        const field = findChild(w, "devtools-input");
        for (let i = 0; i < 10; ++i) {
            const button = findIn(w.contentItem, "devtools-example-" + i);
            verify(button && button.visible, "example " + i);
            button.forceActiveFocus(Qt.TabFocusReason);
            keyClick(Qt.Key_Return);
            tryVerify(() => w.results.length > 0 && !w.error, 2000, button.text);
            verify(field.activeFocus);
            compare(field.selectedText, button.text);
            field.clear();
        }
        w.visible = false;
    }

    function test_input_limit_is_reported_instead_of_truncating_the_expression() {
        const w = openTools();
        const field = findChild(w, "devtools-input");
        const text = "b64 " + "x".repeat(65533);
        field.text = text;
        compare(field.text.length, text.length);
        tryCompare(w, "error", I18n.t("devtools.error.long"));
        compare(w.results.length, 0);
        field.text = "1 / 0";
        tryCompare(w, "error", I18n.t("devtools.error.math"));
        field.text = "b64 Tabless";
        tryVerify(() => w.results.length === 1 && !w.error);
        compare(w.results[0].value, "VGFibGVzcw==");
        w.visible = false;
    }

    function test_paging_keeps_the_result_that_enter_would_copy_visible() {
        const w = openTools();
        const field = findChild(w, "devtools-input");
        const area = findChild(w, "devtools-result-scroll");
        w.screenHeight = 290;
        field.text = "1 MiB";
        tryVerify(() => w.results.length >= 2 && area.contentHeight > area.height);
        // At some scales the last result is still below the next page.
        // Check the row Enter would copy on *each* page in both directions.
        function page(key) {
            const previous = area.contentY;
            keyClick(key);
            tryVerify(() => key === Qt.Key_PageDown ? area.contentY > previous : area.contentY < previous);
            const row = findIn(w.contentItem, "devtools-result-" + w.selectedIdx);
            tryVerify(() => row && row.mapToItem(area, 0, 0).y >= -1
                          && row.mapToItem(area, 0, row.height).y <= area.height + 1);
        }
        for (let i = 0; i < w.results.length && area.contentY + area.height < area.contentHeight; ++i)
            page(Qt.Key_PageDown);
        tryCompare(w, "selectedIdx", w.results.length - 1);
        findIn(w.contentItem, "devtools-copy-" + w.selectedIdx).forceActiveFocus(Qt.TabFocusReason);
        for (let i = 0; i < w.results.length && area.contentY > 0; ++i)
            page(Qt.Key_PageUp);
        tryCompare(w, "selectedIdx", 0);
        tryVerify(() => findIn(w.contentItem, "devtools-copy-0").activeFocus);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        tryCompare(field, "selectedText", "1 MiB");
        w.visible = false;
    }

    function test_long_results_and_keyboard_selection_stay_reachable() {
        const w = openTools();
        const field = findChild(w, "devtools-input");
        const area = findChild(w, "devtools-result-scroll");
        w.screenHeight = 430;
        field.text = "b64 " + "Tabless".repeat(240);
        tryVerify(() => w.results.length && area.contentHeight > area.height);
        compare(findIn(w.contentItem, "devtools-value").text, w.results[0].value);
        verify(w.height <= w.maxHeight);
        keyClick(Qt.Key_PageDown);
        tryVerify(() => area.contentY > 0);
        field.text = "1 MiB";
        tryVerify(() => w.results.length >= 2 && !w.error);
        keyClick(Qt.Key_Up);
        compare(w.selectedIdx, w.results.length - 1);
        const last = findIn(w.contentItem, "devtools-copy-" + w.selectedIdx);
        last.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Down);
        compare(w.selectedIdx, 0);
        tryVerify(() => findIn(w.contentItem, "devtools-copy-0").activeFocus);
        keyClick(Qt.Key_Escape);
        tryCompare(w, "visible", false);
    }
}
