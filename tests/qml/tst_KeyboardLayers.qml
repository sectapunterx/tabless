// A real native tool with two nested Qt Quick popups. The main window
// must never receive the delayed Esc that belongs to a different layer.
import QtQuick
import QtQuick.Controls as QQC
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "KeyboardLayers"
    when: windowShown

    Component {
        id: toolComponent
        ToolWindow {
            id: tool
            preferredWidth: 430
            preferredHeight: 310
            property int escaped: 0
            property alias sheet: layer
            property alias choice: box
            property alias input: editor
            Item {
                id: surface
                anchors.fill: parent
                focus: true
                Keys.onEscapePressed: tool.escaped += 1
                QQC.Popup {
                    id: layer
                    width: 280
                    height: 145
                    x: 25
                    y: 25
                    focus: true
                    modal: true
                    closePolicy: QQC.Popup.CloseOnEscape
                    contentItem: Column {
                        spacing: 10
                        DesktopField { id: editor; width: 220; text: "keep me" }
                        AppComboBox { id: box; width: 220; model: ["One", "Two", "Three"] }
                    }
                }
            }
        }
    }

    function openLayers() {
        const tool = createTemporaryObject(toolComponent, tc);
        verify(!!tool);
        tool.show();
        tool.requestActivate();
        tryCompare(tool, "active", true);
        tool.sheet.open();
        tryCompare(tool.sheet, "opened", true);
        tool.choice.forceActiveFocus(Qt.TabFocusReason);
        tool.choice.popup.open();
        tryCompare(tool.choice.popup, "opened", true);
        return tool;
    }

    function dismiss(tool, useMouse) {
        if (useMouse) mouseClick(tool.contentItem, 40, 40, Qt.BackButton);
        else keyClick(Qt.Key_Escape);
        wait(30);
    }

    function test_dismisses_one_layer_at_a_time_data() {
        return [{tag: "Esc", mouse: false}, {tag: "Mouse4", mouse: true}];
    }

    function test_dismisses_one_layer_at_a_time(data) {
        const tool = openLayers();
        keyClick(Qt.Key_Down);
        dismiss(tool, data.mouse);
        tryCompare(tool.choice.popup, "visible", false);
        compare(tool.choice.currentIndex, 0);
        verify(tool.sheet.opened);
        verify(tool.choice.activeFocus);
        compare(tool.escaped, 0);
        tool.input.forceActiveFocus(Qt.TabFocusReason);
        tool.input.select(0, 4);
        dismiss(tool, data.mouse);
        tryCompare(tool.sheet, "visible", false);
        compare(tool.input.text, "keep me");
        compare(tool.escaped, 0);
        dismiss(tool, data.mouse);
        compare(tool.escaped, 1);
    }

    function test_companion_close_returns_to_the_active_host_data() {
        return [{tag: "Esc", key: Qt.Key_Escape, modifiers: Qt.NoModifier},
            {tag: "Close", key: Qt.Key_W, modifiers: Qt.ControlModifier}];
    }

    function test_companion_close_returns_to_the_active_host(data) {
        const companion = createTemporaryQmlObject("import TodoCpp; CompanionWindow {}", tc);
        const host = createTemporaryQmlObject("import QtQuick; Window { visible: true; width: 640; height: 480 }", tc);
        host.requestActivate();
        tryCompare(host, "active", true);
        companion.hostWindow = host;
        companion.positionForHost(0.14, 0);
        companion.show();
        companion.requestActivate();
        tryCompare(companion, "active", true);
        const field = findChild(companion, "companion-quick-input");
        const previous = field.text;
        try {
            field.forceActiveFocus(Qt.TabFocusReason);
            field.text = "Keep this draft";
            keyClick(data.key, data.modifiers);
            tryCompare(companion, "visible", false);
            tryCompare(host, "active", true);
            compare(field.text, "Keep this draft");
        } finally {
            field.text = previous;
        }
    }

    function test_standalone_note_flushes_before_the_debounce_data() {
        return [{tag: "Esc"}, {tag: "Ctrl+W"}, {tag: "native"}];
    }

    function test_standalone_note_flushes_before_the_debounce(data) {
        const cap = createTemporaryQmlObject("import TodoCpp; CaptureWindow {}", tc);
        let note, field;
        const owner = AppController.activeProfileId;
        const previous = AppController.quickNoteDraft();
        const text = "Keep the whole note\n" + data.tag;
        function open() {
            cap.summon("note");
            verify(!findChild(cap, "capture-task"), "opening a note does not build the task form");
            note = findChild(cap, "capture-note");
            field = findChild(cap, "quicknote-editor");
            verify(!!note && !!field, "the note field is available on the same keystroke");
            tryCompare(cap, "visible", true);
            tryCompare(cap, "active", true);
            tryCompare(note, "opened", true);
            tryCompare(field, "activeFocus", true);
        }
        try {
            open();
            field.text = text;
            note.forceNew = true;
            if (data.tag === "native") cap.close();
            else if (data.tag === "Ctrl+W") keyClick(Qt.Key_W, Qt.ControlModifier);
            else keyClick(Qt.Key_Escape);
            tryCompare(cap, "visible", false);
            tryCompare(note, "visible", false);
            compare(AppController.quickNoteDraft().text, text);
            open();
            compare(field.text, text);
            verify(note.forceNew);
            cap.dismissTool();
            tryCompare(cap, "visible", false);
            tryCompare(note, "visible", false);
        } finally {
            cap.dismissCapture();
            cap.hide();
            AppController.setQuickNoteDraft(previous.text || "", previous.attachId || "", previous.label || "",
                                            owner, !!previous.forceNew, previous.targetId || "");
            tc.Window.window.requestActivate();
        }
    }

    function test_closing_a_standalone_tool_leaves_a_hidden_host_hidden() {
        const hidden = createTemporaryQmlObject("import QtQuick; Window { width: 420; height: 300 }", tc);
        const tool = createTemporaryObject(toolComponent, tc);
        tool.hostWindow = hidden;
        tool.positionForHost(0.14, 0);
        tool.show();
        tool.requestActivate();
        tryCompare(tool, "active", true);
        keyClick(Qt.Key_W, Qt.ControlModifier);
        tryCompare(tool, "visible", false);
        verify(!hidden.visible);
        verify(!hidden.active);
    }

    function test_queued_escape_cannot_jump_to_the_next_focus_target() {
        const tool = openLayers();
        const keys = findChild(tool, "tool-keys");
        verify(!!keys);
        keys.sendEscape();
        tool.choice.popup.close();
        tool.input.forceActiveFocus(Qt.TabFocusReason);
        wait(90);
        verify(tool.sheet.opened);
        verify(tool.input.activeFocus);
        compare(tool.escaped, 0);
    }

    function test_queued_escape_cannot_follow_a_router_to_another_window() {
        const tool = openLayers();
        const keys = findChild(tool, "tool-keys");
        verify(!!keys);
        keys.sendEscape();
        keys.window = tc.Window.window;
        wait(90);
        verify(tool.choice.popup.opened);
        verify(tool.sheet.opened);
        compare(tool.escaped, 0);
    }
}
