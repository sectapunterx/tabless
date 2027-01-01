import QtQuick
import QtQuick.Shapes
import TodoCpp
import "IconGlyphs.js" as Glyphs

// The one line-icon set of the design sheets (DG-003): 16-unit glyphs,
// 1.4 stroke, round caps, drawn in `color`. Status rings and the meeting
// glyph have their own components (StatusRing, MeetingIcon); this is every
// other glyph. Never use emoji or text characters as icons.
//
//   Icon { name: "search"; color: Theme.textMuted }
//
// Names: search, filter, calendar, flag, chevron-down, chevron-up,
// chevron-left, chevron-right, branch, lock, expand, collapse, info, link,
// attachment, timer, check, plus, close, more, arrow-out, arrow-up,
// arrow-down, arrow-left, arrow-right, today, sun, settings, list, doc, folder, image,
// notebook, compose, pen, person, archive, bolt, undo, sidebar, ring, progress, pending, pause,
// clock, bell, type-task, type-subtask, type-epic, type-bug, type-story,
// type-other.
Item {
    id: root

    property string name: ""
    property color color: Theme.textMuted
    property int size: Theme.iconSize
    // In 16-unit space; the sheets draw 1.4 at 16 px and 1.6 below 13 px.
    property real strokeUnits: size < 13 ? 1.6 : 1.4

    implicitWidth: size
    implicitHeight: size
    Accessible.role: Accessible.Graphic
    Accessible.ignored: true

    readonly property var _g: Glyphs.path(name)

    Shape {
        width: 16
        height: 16
        scale: root.size / 16
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeColor: root._g.s ? root.color : "transparent"
            strokeWidth: root.strokeUnits
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: root._g.s || "" }
        }
        ShapePath {
            strokeColor: "transparent"
            strokeWidth: -1
            fillColor: root._g.f ? root.color : "transparent"
            PathSvg { path: root._g.f || "" }
        }
    }
}
