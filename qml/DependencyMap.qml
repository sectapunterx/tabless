pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp

// The lanes are work order, not board columns. Each gap is reserved for
// links so no stroke can cross a title or a click target. A narrow or
// busy board still shows both ends without moving its real cards.
Item {
    id: map
    objectName: "dependency-map"
    required property var lanes
    required property bool immediate
    required property bool pinned
    required property real availableHeight
    signal followed(string taskId)
    signal unlinked(var entry)
    readonly property int columns: lanes.length
    readonly property int gutter: width < columns * Theme.px(180) ? Theme.px(32) : Theme.px(52)
    readonly property int tileW: Math.floor((width - (columns - 1) * gutter) / Math.max(columns, 1))
    readonly property int rowH: Math.max(Theme.px(62), 2 * Theme.fsSm + Theme.spLg * 2 + Theme.spSm)
    readonly property int largest: lanes.reduce((n, lane) => Math.max(n, lane.length), 0)
    implicitHeight: Math.min(largest, Math.max(1, Math.min(3, Math.floor(availableHeight / rowH)))) * rowH
    readonly property bool slim: tileW < Theme.px(146)
    clip: true

    // Only draw the visible slice of a fan-out. Recompute on geometry
    // changes and scrolling, never on a frame timer.
    property var connections: []
    function refresh() { Qt.callLater(map.draw); }
    function draw() {
        const paths = [];
        for (let col = 1; col < map.columns; ++col) {
            const left = views.itemAt(col - 1) as ListView;
            const right = views.itemAt(col) as ListView;
            if (!left || !right) continue;
            const sourceY = left.y + left.originY - left.contentY + map.rowH / 2;
            const targetY = right.y + right.originY - right.contentY + map.rowH / 2;
            const x1 = left.x + left.width;
            const x2 = right.x;
            const link = (i, j) => {
                const y1 = sourceY + map.rowH * i;
                const y2 = targetY + map.rowH * j;
                if (y1 < 0 || y2 < 0 || y1 > map.height || y2 > map.height) return;
                paths.push({x1, x2, y1, y2, first: !paths.some(p => p.x1 === x1 && p.y1 === y1),
                            last: !paths.some(p => p.x2 === x2 && p.y2 === y2)});
            };
            const first = y => Math.max(0, Math.ceil(-y / map.rowH));
            const end = (lane, y) => Math.min(map.lanes[lane].length, Math.floor((map.height - y) / map.rowH) + 1);
            if (map.immediate && map.lanes[col][0].group === "focus") {
                for (let i = first(sourceY); i < end(col - 1, sourceY); ++i) link(i, 0);
            } else {
                for (let j = first(targetY); j < end(col, targetY); ++j) {
                    if (map.immediate) link(0, j);
                    else for (const i of map.lanes[col][j].inputs) link(i, j);
                }
            }
        }
        map.connections = paths;
    }
    onWidthChanged: refresh()
    onHeightChanged: refresh()
    onLanesChanged: refresh()
    onImmediateChanged: refresh()
    Component.onCompleted: refresh()

    Repeater {
        id: views
        model: map.lanes
        onItemAdded: map.refresh()
        delegate: ListView {
            id: lane
            required property int index
            required property var modelData
            x: index * (map.tileW + map.gutter)
            y: Math.round((map.height - height) / 2)
            width: Math.max(1, map.tileW)
            height: Math.min(count * map.rowH, map.height)
            model: lane.modelData
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: map.pinned && contentHeight > height
            onContentYChanged: map.refresh()
            onOriginYChanged: map.refresh()
            onYChanged: map.refresh()
            onXChanged: map.refresh()
            onWidthChanged: map.refresh()
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                readonly property var entry: tile.modelData
                readonly property bool main: entry.group === "focus"
                readonly property bool direct: entry.group === "before" || entry.group === "after"
                readonly property bool locked: !!entry.waits || !!entry.held
                readonly property string relation: main || !direct ? "" : I18n.t("plan." + entry.group)
                readonly property string duration: entry.minutes ? I18n.fmtMinutes(entry.minutes) : ""
                readonly property string status: entry.someday ? I18n.t("editor.someday") : entry.held ? I18n.t("editor.state.blocked")
                    : entry.group === "after" && entry.waits > 1 ? I18n.t("plan.others").arg(entry.waits - 1) : ""
                objectName: "dependency-" + entry.group + "-" + entry.id
                width: lane.width
                height: map.rowH
                Rectangle {
                    id: surface
                    anchors.fill: parent
                    anchors.topMargin: Theme.spXs
                    anchors.bottomMargin: Theme.spXs
                    radius: Theme.radiusMd
                    color: go.hovered || go.keyboardFocused ? Theme.panel3
                        : tile.main ? Qt.tint(Theme.panel2, Theme.withAlpha(Theme.accent, 0.13)) : Theme.panel2
                    border.color: tile.main || go.keyboardFocused ? Theme.accentStrong : Theme.borderStrong
                    border.width: tile.main || go.keyboardFocused ? 2 : 1
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.spMd
                        anchors.rightMargin: Theme.spMd
                        spacing: Theme.spMd
                        DependencyStep {
                            step: tile.entry.step || 0
                            locked: tile.locked
                            ink: tile.main ? Theme.accentStrong : Theme.textMuted
                            visible: step > 0 && !map.slim
                        }
                        ColumnLayout {
                            spacing: Theme.spXs
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.rightMargin: unlink.shown && unlink.visible ? unlink.width : 0
                                elide: Text.ElideRight
                                text: [tile.entry.key || tile.entry.id, tile.entry.imported ? "Jira" : "", tile.duration]
                                    .filter(Boolean).join(" · ")
                                textFormat: Text.PlainText
                                color: tile.main ? Theme.accentStrong : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                font.features: Theme.tabularNums
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: tile.entry.title
                                textFormat: Text.PlainText
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: tile.main ? Theme.fwHeading : Theme.fwBody
                            }
                        }
                    }
                    HoverHandler { id: tileHover }
                    ClickArea {
                        id: go
                        objectName: "follow-" + tile.entry.id
                        anchors.rightMargin: unlink.shown && unlink.visible ? unlink.width + Theme.spXs : 0
                        label: [tile.relation, Planning.title(tile.entry), tile.status, tile.duration].filter(Boolean).join(" · ")
                        tip: label
                        activeFocusOnTab: map.pinned
                        onKeyboardFocusedChanged: if (keyboardFocused) lane.positionViewAtIndex(tile.index, ListView.Contain)
                        onActivated: map.followed(tile.entry.id)
                    }
                    IconButton {
                        id: unlink
                        visible: map.pinned && tile.direct && !tile.entry.imported
                        objectName: "unlink-" + tile.entry.id
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.spXs
                        anchors.top: parent.top
                        anchors.topMargin: Theme.spXs
                        glyph: "−"
                        revealed: tileHover.hovered || go.keyboardFocused
                        label: I18n.t("local.link.remove") + " · " + Planning.title(tile.entry)
                        restColor: surface.color
                        onActivated: map.unlinked(tile.entry)
                    }
                }
            }
        }
    }

    Repeater {
        model: map.connections
        delegate: Item {
            id: edge
            objectName: "dependency-wire"
            required property var modelData
            readonly property color ink: Theme.highContrast ? Theme.text : Theme.accentStrong
            readonly property int lockSize: Math.min(Theme.fsSm + Theme.spXs, map.gutter / 2)
            x: modelData.x1
            width: modelData.x2 - x
            height: map.height
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeWidth: Theme.highContrast ? 2.5 : 1.75
                    strokeColor: edge.ink
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    startX: 0
                    startY: edge.modelData.y1
                    PathCubic {
                        x: edge.width - edge.lockSize
                        y: edge.modelData.y2
                        control1X: x * 0.62
                        control1Y: edge.modelData.y1
                        control2X: x * 0.38
                        control2Y: y
                    }
                }
            }
            Rectangle {
                visible: edge.modelData.first
                width: Theme.px(6)
                height: width
                radius: width / 2
                x: -width / 2
                y: edge.modelData.y1 - height / 2
                color: edge.ink
            }
            Icon {
                visible: edge.modelData.last
                name: "lock"
                size: edge.lockSize
                x: edge.width - width
                y: edge.modelData.y2 - height / 2
                color: edge.ink
            }
        }
    }
}
