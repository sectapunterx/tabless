pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// Keep the explanation next to the writing surface. Opening a setting
// must never grant a permission or submit the draft.
Rectangle {
    id: root
    required property string message
    required property string actionName
    property string actionText: ""
    property bool actionEnabled: true
    readonly property alias button: change
    signal configure()

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    implicitHeight: content.implicitHeight + 2 * Theme.spSm
    color: Theme.workFill
    radius: Theme.radiusMd
    border.color: Theme.workEdge
    border.width: Theme.highContrast ? 1 : 0

    GridLayout {
        id: content
        x: Theme.spMd
        y: Theme.spSm
        width: Math.max(0, root.width - 2 * x)
        columns: !change.visible || width >= Theme.px(210) + change.implicitWidth + columnSpacing ? 2 : 1
        rowSpacing: Theme.spSm
        columnSpacing: Theme.spMd
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spSm
            Icon {
                name: "lock"
                color: Theme.text
                size: Theme.fsMd
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: root.message
            }
        }
        PillButton {
            id: change
            objectName: root.actionName
            visible: !!root.actionText
            enabled: root.actionEnabled && visible
            small: true
            Layout.maximumWidth: content.width
            Layout.alignment: content.columns === 1 ? Qt.AlignLeft : Qt.AlignRight
            text: root.actionText
            Accessible.description: root.message
            onClicked: if (visible && enabled) root.configure()
        }
    }
}
