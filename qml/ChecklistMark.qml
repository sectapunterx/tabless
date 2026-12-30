pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Shared checklist mark. Glyph availability and baseline vary by platform.
// A round tick is an automatic completion via the item's children.
Rectangle {
    id: mark
    property bool done: false
    property bool auto: false
    property int size: Theme.iconSize

    implicitWidth: mark.size
    implicitHeight: mark.size
    radius: mark.auto ? width / 2 : Math.max(1, Theme.radiusSm - 1)
    color: mark.done ? Theme.accent : "transparent"
    border.width: mark.done ? 0 : 1
    border.color: Theme.borderStrong

    Loader {
        anchors.centerIn: parent
        active: mark.done
        sourceComponent: Icon {
            name: "check"
            size: mark.size
            color: Theme.bg
        }
    }
}
