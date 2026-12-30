pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The calculator lives in its own window, including when invoked from
// another application. Read the clipboard only on an explicit paste.
ToolWindow {
    id: root
    objectName: "devtools-window"
    preferredWidth: Math.min(Theme.px(600), Math.max(1, screenWidth - 2 * Theme.spLg))
    preferredHeight: Math.ceil(Math.min(maxHeight, cardCol.implicitHeight + 2 * Theme.spLg))
    title: I18n.t("devtools.title") + " · " + Brand.name

    property real screenWidth: _area.width || Screen.width || Theme.px(1024)
    property real screenHeight: _area.height || Screen.height || Theme.px(720)
    readonly property real maxHeight: Math.min(Theme.px(490), Math.max(1, Math.floor(screenHeight * 0.72)))
    property var results: []
    property string error: ""
    property int selectedIdx: 0
    property bool _wasActive: false
    property real _lastBodyHeight: 0
    signal focusResult(int index)
    signal copied(string text)

    function summon(targetScreen) {
        // Repeating the hotkey while editing should not erase the input.
        if (!root.visible) {
            if (targetScreen && !root.hostWindow) root.screen = targetScreen;
            root.positionForHost(0.17, 0);
            root.visible = true;
            if (!Theme.reducedMotion) {
                cardFrame.opacity = 0;
                openFade.restart();
            } else {
                cardFrame.opacity = 1;
            }
        }
        root.raise();
        root.requestActivate();
        Qt.callLater(() => { if (root.visible) input.forceActiveFocus(); });
    }

    function _evaluateNow() {
        evalTimer.stop();
        if (!root.visible || input.inputMethodComposing) return;
        const rows = AppController.evaluateDevUtils(input.text, true);
        root.error = rows.length && rows[0].kind === "error" ? rows[0].title : "";
        root.results = root.error ? [] : rows;
        root.selectedIdx = 0;
        viewport.contentY = 0;
    }

    function _copySelected() {
        if (input.inputMethodComposing || !root.visible) return;
        if (evalTimer.running) root._evaluateNow();
        if (root.selectedIdx < 0 || root.selectedIdx >= root.results.length) return;
        const val = String(root.results[root.selectedIdx].value || "");
        if (!val.length) return;
        AppController.copyToClipboard(val);
        root.copied(val);
        root.dismissTool();
    }

    function move(step: int) : void {
        if (evalTimer.running) root._evaluateNow();
        if (!root.results.length || input.inputMethodComposing) return;
        root.selectedIdx = (root.selectedIdx + step + root.results.length) % root.results.length;
        const row = rows.itemAt(root.selectedIdx);
        if (!row) return;
        if (!input.activeFocus) root.focusResult(root.selectedIdx);
        viewport.showItem(row);
    }

    Timer {
        id: evalTimer
        interval: 60
        onTriggered: root._evaluateNow()
    }

    onVisibleChanged: {
        if (!visible) {
            openFade.stop();
            evalTimer.stop();
            input.clear();
            root.results = [];
            root.selectedIdx = 0;
            root.error = "";
        }
    }

    onActiveChanged: {
        if (root.active) root._wasActive = true;
        else if (root._wasActive) {
            root._wasActive = false;
            root.visible = false;
        }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.visible = false; }
    }
    Rectangle {
        id: cardFrame
        anchors.fill: parent
        radius: Theme.radiusLg
        color: Theme.panel
        border.color: Theme.border
        border.width: 1
        Keys.onShortcutOverride: event => {
            if (!input.inputMethodComposing && (event.key === Qt.Key_Escape || event.matches(StandardKey.Find)))
                event.accepted = true;
        }
        Keys.onPressed: event => {
            if (input.inputMethodComposing) return;
            if (event.matches(StandardKey.Find)) {
                event.accepted = true;
                input.forceActiveFocus(Qt.ShortcutFocusReason);
                input.selectAll();
                return;
            }
            if (event.modifiers !== Qt.NoModifier) return;
            if (event.key === Qt.Key_Escape) root.dismissTool();
            else if (event.key === Qt.Key_Down) root.move(1);
            else if (event.key === Qt.Key_Up) root.move(-1);
            else if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown)
                viewport.page(event.key === Qt.Key_PageUp ? -1 : 1);
            else return;
            event.accepted = true;
        }
        NumberAnimation {
            id: openFade
            target: cardFrame
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.durPop
            easing.type: Theme.easeEnter
        }
        ColumnLayout {
            id: cardCol
            anchors.fill: parent
            anchors.margins: Theme.spLg
            spacing: Theme.spMd
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.t("devtools.title")
                    Accessible.role: Accessible.Heading
                    Accessible.name: text
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwTitle
                }
                PillButton {
                    objectName: "devtools-paste"
                    text: I18n.t("devtools.paste")
                    small: true
                    onClicked: {
                        input.forceActiveFocus();
                        input.paste();
                    }
                }
                IconButton {
                    objectName: "devtools-close"
                    glyph: "×"
                    label: I18n.t("common.close")
                    Layout.preferredWidth: Theme.px(26)
                    Layout.preferredHeight: Theme.px(26)
                    onActivated: root.dismissTool()
                }
            }

            DesktopField {
                id: input
                objectName: "devtools-input"
                Layout.fillWidth: true
                // The default 32,767 would silently change a pasted payload
                // before the evaluator could report its own length limit.
                maximumLength: 2147483647
                placeholderText: I18n.t("devtools.placeholder")
                Accessible.name: placeholderText
                color: Theme.text
                placeholderTextColor: Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsMd
                padding: Theme.spMd
                rightPadding: resetInput.visible ? resetInput.width + Theme.spMd : Theme.spMd
                background: FieldFrame {}
                IconButton {
                    id: resetInput
                    objectName: "devtools-clear"
                    visible: input.text.length > 0 && !input.inputMethodComposing
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spXs
                    label: I18n.t("devtools.clear")
                    glyph: "×"
                    onActivated: {
                        // Allow Undo to restore an accidentally cleared expression.
                        input.remove(0, input.length);
                        input.forceActiveFocus(Qt.TabFocusReason);
                    }
                }
                onTextChanged: {
                    if (!evalTimer.running) root._lastBodyHeight = viewport.height;
                    root.error = "";
                    root.results = [];
                    root.selectedIdx = 0;
                    viewport.contentY = 0;
                    if (input.text.length && root.visible) evalTimer.restart();
                    else evalTimer.stop();
                }
                onInputMethodComposingChanged: if (!inputMethodComposing && text.length) evalTimer.restart()
                Keys.onReturnPressed: event => {
                    event.accepted = !input.inputMethodComposing;
                    if (event.accepted && !event.isAutoRepeat) root._copySelected();
                }
                Keys.onEnterPressed: event => {
                    event.accepted = !input.inputMethodComposing;
                    if (event.accepted && !event.isAutoRepeat) root._copySelected();
                }
                Keys.onDownPressed: event => {
                    event.accepted = !input.inputMethodComposing;
                    if (event.accepted) root.move(1);
                }
                Keys.onUpPressed: event => {
                    event.accepted = !input.inputMethodComposing;
                    if (event.accepted) root.move(-1);
                }
            }

            Flickable {
                id: viewport
                objectName: "devtools-result-scroll"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                Layout.preferredHeight: Math.max(Theme.px(78), evalTimer.running ? root._lastBodyHeight : body.implicitHeight)
                contentWidth: width
                contentHeight: body.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                QQC.ScrollBar.vertical: ThinScrollBar {}
                function showItem(item: Item): void {
                    if (!item || !item.visible) return;
                    const y = item.mapToItem(body, 0, 0).y;
                    const bottom = Math.max(0, contentHeight - height);
                    contentY = Math.max(0, Math.min(bottom, y, Math.max(contentY, y + item.height - height)));
                }
                function page(step: int): void {
                    if (evalTimer.running) root._evaluateNow();
                    let target = Math.max(0, Math.min(contentHeight - height, contentY + step * height * 0.9));
                    // A long value scrolls in place. For a list of results, keep
                    // the row that Enter will copy fully visible whenever it fits.
                    for (let i = step > 0 ? rows.count - 1 : 0; i >= 0 && i < rows.count; i -= step) {
                        const row = rows.itemAt(i);
                        if (!row || row.y + row.height <= target || row.y >= target + height) continue;
                        if (step > 0 ? row.y > target && row.y + row.height > target + height
                                     : row.y < target && row.y + row.height < target + height) continue;
                        if (row.height <= height) {
                            const aligned = Math.max(row.y + row.height - height, Math.min(row.y, target));
                            if ((aligned - contentY) * step > 0) target = aligned;
                        }
                        if (root.selectedIdx !== i) {
                            root.selectedIdx = i;
                            if (!input.activeFocus) root.focusResult(i);
                        }
                        break;
                    }
                    contentY = target;
                }
                ColumnLayout {
                    id: body
                    width: Math.max(0, viewport.width - Theme.spSm)
                    spacing: Theme.spXs
                    Text {
                        objectName: "devtools-message"
                        Layout.fillWidth: true
                        visible: !root.results.length
                        textFormat: Text.PlainText
                        text: root.error || (!input.text.trim() ? I18n.t("devtools.try")
                            : evalTimer.running ? "" : I18n.t("devtools.noMatch"))
                        color: root.error ? Theme.warning : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        wrapMode: Text.Wrap
                        Accessible.role: root.error ? Accessible.AlertMessage : Accessible.StaticText
                    }
                    Flow {
                        Layout.fillWidth: true
                        visible: !input.text.trim()
                        spacing: Theme.spXs
                        Repeater {
                            model: ["now", "1700000000123 ms", "00:05 - 23:55", "1 MiB", "0xff", "2 * (3 + 4)",
                                    "uuid", "b64 Tabless", "urld a%20b", "formd a+b"]
                            delegate: PillButton {
                                id: example
                                required property int index
                                required property string modelData
                                objectName: "devtools-example-" + index
                                small: true
                                text: modelData
                                onActiveFocusChanged: if (activeFocus) viewport.showItem(example)
                                onClicked: {
                                    if (!visible || input.text.trim() || input.inputMethodComposing) return;
                                    input.text = modelData;
                                    input.forceActiveFocus();
                                    input.selectAll();
                                }
                            }
                        }
                    }
                    Repeater {
                        id: rows
                        model: root.results
                        delegate: Rectangle {
                            id: row
                            required property int index
                            required property var modelData
                            objectName: "devtools-result-" + index
                            readonly property bool chosen: row.index === root.selectedIdx
                            Connections {
                                target: root
                                function onFocusResult(index) {
                                    if (index === row.index) copyAction.forceActiveFocus(Qt.TabFocusReason);
                                }
                            }
                            Layout.fillWidth: true
                            implicitHeight: summary.implicitHeight + 2 * Theme.spMd
                            radius: Theme.radiusSm
                            color: row.chosen || copyAction.hovered ? Theme.workFill : Theme.panel2
                            border.color: row.chosen ? Theme.workEdge : Theme.border
                            border.width: 1
                            ColumnLayout {
                                id: summary
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: Theme.spMd
                                spacing: Theme.spXs
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spSm
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: [row.modelData.title, row.modelData.kind === "uuid" ? "" : row.modelData.subtitle].filter(Boolean).join(" · ")
                                        wrapMode: Text.Wrap
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                        font.weight: row.chosen && root.results.length > 1 ? Theme.fwHeading : Theme.fwBody
                                    }
                                    Icon {
                                        name: "copy"
                                        size: Theme.fsMd
                                        color: row.chosen ? Theme.text : Theme.textMuted
                                    }
                                }
                                Text {
                                    objectName: "devtools-value"
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    text: row.modelData.value || ""
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsMd
                                }
                            }
                            ClickArea {
                                id: copyAction
                                objectName: "devtools-copy-" + row.index
                                activeFocusOnTab: activeFocus || row.chosen
                                label: I18n.t("devtools.copyResult").arg(row.modelData.title || "")
                                Accessible.selected: row.chosen
                                Accessible.description: row.modelData.value || ""
                                showTip: false
                                onActiveFocusChanged: if (activeFocus) {
                                    root.selectedIdx = row.index;
                                    viewport.showItem(row);
                                }
                                onActivated: {
                                    root.selectedIdx = row.index;
                                    root._copySelected();
                                }
                            }
                        }
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t(root.results.length > 1 ? "devtools.hintKeys"
                    : root.results.length ? "devtools.hintCopy" : "devtools.local")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
        }
    }
}
