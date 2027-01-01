pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

Text {
    id: qb
    property string areaName: ""
    property string actionTip: ""
    signal activated()
    color: qbCA.hovered || qbCA.keyboardFocused ? Theme.text : Theme.textMuted
    font.family: Theme.fontUi
    font.pixelSize: Theme.fsSm
    font.underline: qbCA.hovered
    ClickArea {
        id: qbCA
        objectName: qb.areaName
        label: qb.text
        showTip: !!qb.actionTip
        tip: qb.actionTip
        onActivated: qb.activated()
    }
}
