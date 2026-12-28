pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import TodoCpp

// Floating offline Dev Utilities launcher summoned from anywhere by the global
// OS hotkey (Ctrl+Alt+U). Converts timestamps, JWT, base64, hex/dec/bin, time
// and date diffs, byte sizes, URL encodings, UUIDs and safe math expressions.
Window {
    id: root
    objectName: "devtools-window"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    transientParent: null
    color: "transparent"
    width: Theme.px(560)
    height: Math.min(Theme.px(420), cardCol.implicitHeight + Theme.spXl)
    visible: false
    title: Brand.name

    property var results: []
    property string error: ""
    property int selectedIdx: 0
    property bool _wasActive: false

    signal copied(string text)

    function summon(targetScreen) {
        if (targetScreen) {
            root.x = Math.round(targetScreen.virtualX + (targetScreen.width - root.width) / 2);
            root.y = Math.round(targetScreen.virtualY + targetScreen.height * 0.22);
        }
        evalTimer.stop();
        // A global shortcut is also used during screen sharing. Never
        // read or display the clipboard unless the user chooses Paste.
        input.clear();
        root.results = [];
        root.selectedIdx = 0;
        root.error = "";
        root.visible = true;
        root.raise();
        root.requestActivate();
        if (!Theme.reducedMotion) {
            cardFrame.opacity = 0;
            openFade.restart();
        } else {
            cardFrame.opacity = 1;
        }
        Qt.callLater(function () {
            input.forceActiveFocus();
        });
    }

    function _evaluateNow() {
        evalTimer.stop();
        const rows = AppController.evaluateDevUtils(input.text, true);
        root.error = rows.length && rows[0].kind === "error" ? rows[0].title : "";
        root.results = root.error ? [] : rows;
        root.selectedIdx = 0;
    }

    function _copySelected() {
        if (evalTimer.running) root._evaluateNow();
        if (root.selectedIdx < 0 || root.selectedIdx >= root.results.length) return;
        const val = String(root.results[root.selectedIdx].value || "");
        if (val.length === 0) return;
        AppController.copyToClipboard(val);
        root.copied(val);
        root.visible = false;
    }

    Timer {
        id: evalTimer
        interval: 60
        repeat: false
        onTriggered: root._evaluateNow()
    }

    onVisibleChanged: {
        if (!visible) {
            evalTimer.stop();
            input.clear();
            root.results = [];
            root.error = "";
        }
    }

    onActiveChanged: {
        if (root.active) {
            root._wasActive = true;
        } else if (root._wasActive) {
            root._wasActive = false;
            root.visible = false;
        }
    }

    Rectangle {
        id: cardFrame
        anchors.fill: parent
        radius: Theme.radiusLg
        color: Theme.panel
        border.color: Theme.border
        border.width: 1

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
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.spLg
            spacing: Theme.spMd

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("devtools.title")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.weight: Theme.fwTitle
                }
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "devtools-paste"
                    text: I18n.t("devtools.paste")
                    small: true
                    onClicked: {
                        input.forceActiveFocus();
                        input.paste();
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("devtools.hintKeys")
                    color: Theme.textDim
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsXs
                }
            }

            DesktopField {
                id: input
                objectName: "devtools-input"
                Layout.fillWidth: true
                placeholderText: I18n.t("devtools.placeholder")
                color: Theme.text
                placeholderTextColor: Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsMd
                padding: Theme.spMd
                background: Rectangle {
                    radius: Theme.radiusMd
                    color: Theme.panel2
                    border.color: input.activeFocus ? Theme.accent : Theme.border
                    border.width: 1
                }
                onTextChanged: {
                    root.error = "";
                    if (input.text.length === 0) {
                        evalTimer.stop();
                        root.results = [];
                        root.selectedIdx = 0;
                    } else {
                        root.results = [];
                        evalTimer.restart();
                    }
                }
                Keys.onEscapePressed: root.visible = false
                Keys.onReturnPressed: root._copySelected()
                Keys.onEnterPressed: root._copySelected()
                Keys.onDownPressed: {
                    if (evalTimer.running) root._evaluateNow();
                    if (root.results.length > 0) root.selectedIdx = (root.selectedIdx + 1) % root.results.length;
                }
                Keys.onUpPressed: {
                    if (evalTimer.running) root._evaluateNow();
                    if (root.results.length > 0) root.selectedIdx = (root.selectedIdx - 1 + root.results.length) % root.results.length;
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.results.length === 0
                textFormat: Text.PlainText
                text: root.error || (!input.text.trim() || evalTimer.running ? I18n.t("devtools.examples") : I18n.t("devtools.noMatch"))
                color: root.error ? Theme.warning : Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
                wrapMode: Text.Wrap
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.results.length > 0
                spacing: Theme.spXs

                Repeater {
                    model: root.results
                    delegate: Rectangle {
                        id: row
                        required property int index
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(44)
                        radius: Theme.radiusSm
                        color: row.index === root.selectedIdx ? Theme.panel3 : Theme.panel2
                        border.color: row.index === root.selectedIdx ? Theme.accent : Theme.border
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spMd
                            anchors.rightMargin: Theme.spMd
                            spacing: Theme.spMd

                            Text {
                                textFormat: Text.PlainText
                                text: row.modelData.title || ""
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                text: row.modelData.value || ""
                                color: Theme.text
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                textFormat: Text.PlainText
                                Layout.maximumWidth: row.width * 0.39
                                elide: Text.ElideRight
                                text: row.modelData.subtitle || ""
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }

                        ClickArea {
                            label: row.modelData.value || ""
                            showTip: false
                            onActivated: {
                                root.selectedIdx = row.index;
                                root._copySelected();
                            }
                        }
                    }
                }
            }
        }
    }
}
