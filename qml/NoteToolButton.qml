pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

Rectangle {
    id: action
    required property string glyph
    required property string label
    property string shortcutId: ""
    property string caption: ""
    property bool danger: false
    property bool showTip: true
    readonly property bool focused: area.activeFocus
    signal activated()
    implicitWidth: caption ? contents.implicitWidth + 2 * Theme.spMd : Theme.px(32)
    implicitHeight: Theme.px(32)
    radius: Theme.radiusSm
    color: area.hovered ? Theme.panel3 : action.glyph === "plus" && Style.fills ? Theme.workFill : "transparent"
    border.color: area.hovered ? Theme.borderStrong : "transparent"
    Row {
        id: contents
        anchors.centerIn: parent
        spacing: Theme.spSm
        Icon {
            id: symbol
            anchors.verticalCenter: parent.verticalCenter
            name: action.glyph
            size: Theme.px(17)
            color: !action.enabled ? Theme.textDim : action.danger && (area.hovered || area.keyboardFocused)
                ? Theme.danger : action.glyph === "plus" ? Theme.accentStrong : action.danger ? Theme.textMuted : Theme.text
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: action.caption
            visible: !!text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            color: symbol.color
        }
    }
    ClickArea {
        id: area
        label: action.label
        shortcutId: action.shortcutId
        showTip: action.showTip
        onActivated: action.activated()
    }
}
