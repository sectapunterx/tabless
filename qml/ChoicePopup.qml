pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp

// Keep the menu open while combining conditions or switching calendar layers.
Popup {
    id: root
    required property var choices
    required property var selectedIds
    property string resetLabel: ""
    signal picked(string id)
    signal resetRequested()

    width: Math.min(Theme.px(238), (Overlay.overlay ? Overlay.overlay.width : Theme.px(300)) - Theme.spLg)
    y: parent ? parent.height + Theme.spXs : 0
    margins: Theme.spSm
    padding: Theme.spSm
    focus: true
    background: PopupSurface {}
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
    onOpened: focusRow(0)
    function focusRow(index) {
        const row = rows.itemAt(index) as ChoiceRow;
        if (row) row.focusControl();
    }

    contentItem: ColumnLayout {
        spacing: Theme.sp2xs
        Repeater {
            id: rows
            model: root.choices
            delegate: ChoiceRow {}
            component ChoiceRow: Rectangle {
                id: row
                required property var modelData
                required property int index
                objectName: root.objectName + "-" + modelData.id
                readonly property bool on: root.selectedIds.indexOf(modelData.id) >= 0
                readonly property color ink: modelData.ink || Theme.accent
                Layout.fillWidth: true
                implicitHeight: Math.max(Theme.chipH, label.implicitHeight + 2 * Theme.spSm)
                color: ca.hovered || ca.keyboardFocused ? Theme.panel2 : "transparent"
                radius: Theme.radiusMd
                function focusControl() { ca.forceActiveFocus(Qt.TabFocusReason); }
                Rectangle {
                    id: box
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(15)
                    height: width
                    radius: Theme.radiusXs
                    color: row.on ? row.ink : "transparent"
                    border.color: row.on ? row.ink : Theme.borderStrong
                    Icon {
                        visible: row.on
                        anchors.centerIn: parent
                        name: "check"
                        size: Theme.px(11)
                        color: Theme.bg
                    }
                }
                Text {
                    id: label
                    anchors.left: box.right
                    anchors.leftMargin: Theme.spMd
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spSm
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: row.modelData.label
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                }
                ClickArea {
                    id: ca
                    label: row.modelData.label
                    role: Accessible.CheckBox
                    checkable: true
                    checked: row.on
                    showTip: false
                    onActivated: root.picked(row.modelData.id)
                    Keys.onDownPressed: root.focusRow((row.index + 1) % rows.count)
                    Keys.onUpPressed: root.focusRow((row.index + rows.count - 1) % rows.count)
                }
            }
        }
        RowLayout {
            Layout.topMargin: Theme.spSm
            Layout.fillWidth: true
            PillButton {
                objectName: root.objectName + "-reset"
                visible: root.resetLabel.length > 0
                enabled: root.selectedIds.length > 0
                small: true
                text: root.resetLabel
                onClicked: root.resetRequested()
            }
            Item { Layout.fillWidth: true }
            PillButton {
                objectName: root.objectName + "-done"
                small: true
                text: I18n.t("selection.bar.done")
                onClicked: root.close()
            }
        }
    }
}
