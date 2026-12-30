pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// A soft drop shadow under a PopupSurface or ModalSurface (APP-182): rings
// of faint shadow colour, each one pixel wider, stack into a falloff, so
// the edge blurs instead of ending as a solid offset slab. Cheap: a few
// plain rectangles, no effect pass. Fills its parent and sits under it.
Item {
    id: sh
    // How far the light seems to come from above, and how far it spreads.
    property int offset: 0
    property int depth: 6
    property color color: "transparent"
    property real radius: 0
    anchors.fill: parent
    z: -1
    // Keep the same delegates while a panel grows or shrinks.
    readonly property color ringColor: Theme.withAlpha(sh.color, sh.color.a / Math.max(1, sh.depth))
    Repeater {
        model: Math.max(0, sh.depth)
        Rectangle {
            required property int index
            readonly property real spread: index + 1
            x: -spread
            y: sh.offset - spread
            width: sh.width + 2 * spread
            height: sh.height + 2 * spread
            radius: sh.radius + spread
            color: sh.ringColor
        }
    }
}
