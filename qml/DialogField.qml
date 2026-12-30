import QtQuick
import QtQuick.Layouts
import TodoCpp

// One field of a small dialog (X-Dlg-Small): a small muted label over an
// outlined input. `mono` for a query or an address.
ColumnLayout {
    id: root
    property string label: ""
    property bool mono: false
    property alias text: input.text
    property alias placeholderText: input.placeholderText
    property alias maximumLength: input.maximumLength
    readonly property alias input: input
    property string fieldName: ""
    signal accepted()

    function focusField() { input.forceActiveFocus(); input.selectAll(); }

    Layout.fillWidth: true
    spacing: Theme.spXs

    Text {
        Layout.fillWidth: true
        visible: root.label.length > 0
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.label
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
    DesktopField {
        id: input
        objectName: root.fieldName
        Layout.fillWidth: true
        implicitHeight: Theme.chipH + Theme.spSm
        leftPadding: Theme.spMd
        rightPadding: Theme.spMd
        color: Theme.text
        placeholderTextColor: Theme.textDim
        font.family: root.mono ? Theme.fontMono : Theme.fontUi
        font.pixelSize: root.mono ? Theme.fsSm : Theme.fsMd
        selectByMouse: true
        Accessible.name: root.label || root.placeholderText
        // The focus ring with the keyboard, like every FieldFrame field: the
        // focused outline was the same 1 px as the rest (EYES-13).
        background: FieldFrame { color: "transparent" }
        onAccepted: root.accepted()
    }
}
