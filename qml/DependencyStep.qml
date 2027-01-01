pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Use the very same marker on the card and in the map. A filled station
// is available now, an outline still needs something to finish first.
Rectangle {
    id: marker
    required property int step
    required property bool locked
    property color ink: Theme.accentStrong
    property int size: Theme.fsSm + Theme.spSm
    height: marker.size
    width: Math.max(height, number.implicitWidth + Theme.spSm)
    radius: height / 2
    border.color: marker.ink
    border.width: marker.locked ? (Theme.highContrast ? 2 : 1) : 0
    color: marker.locked ? "transparent" : Theme.accent
    Text {
        id: number
        anchors.centerIn: parent
        text: marker.step
        color: marker.locked ? marker.ink : Theme.textOnAccent
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.weight: Theme.fwHeading
        font.features: Theme.tabularNums
    }
}
