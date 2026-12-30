pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// The lens switch of "Tasks" (APP-259/261): Board / List / Calendar. The
// current lens is marked by the 2 px lavender underline (APP-280 motif);
// the bold style also sets the group on a panel. Keys per keymap.md
// (g b / g l / g c) show beside each label when Style.keyHints is on.
Item {
    id: root

    // [{ id, label, keys }]
    property var model: []
    property string current: ""
    property bool showSymbols: false
    signal selected(string id)

    implicitHeight: Theme.chipH + (Style.chipFill ? Theme.spXs : 0)
    // Q-Board: the tabs sit on the title's baseline (R3-032).
    baselineOffset: height / 2 + (lensFm.ascent - lensFm.descent) / 2
    // Q-Board: 14px tabs, inactive in the dim ink; bold keeps the panel.
    readonly property int _fs: Style.chipFill ? Theme.fsMd : Theme.px(14)
    FontMetrics {
        id: lensFm
        font.family: Theme.fontUi
        font.pixelSize: root._fs
    }
    implicitWidth: row.implicitWidth + (Style.chipFill ? 2 * Theme.spXs : 0)

    Rectangle {
        anchors.fill: parent
        visible: Style.chipFill
        radius: Theme.radiusLg
        color: Theme.panel
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
    }

    Rectangle {
        id: slidePill
        visible: Style.chipFill && row.activeTab !== null
        x: row.x + (row.activeTab ? row.activeTab.x : 0)
        y: row.y + (row.activeTab ? row.activeTab.y : 0)
        width: row.activeTab ? row.activeTab.width : 0
        height: row.activeTab ? row.activeTab.height : 0
        radius: Theme.radiusMd
        color: Theme.panel3
        z: 1
        Behavior on x { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        Behavior on width { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
    }

    Row {
        id: row
        z: 2
        anchors.centerIn: parent
        spacing: Style.chipFill ? Theme.sp2xs : Theme.px(20)
        property Item activeTab: null
        Repeater {
            model: root.model
            delegate: Item {
                id: tab
                required property var modelData
                readonly property bool on: tab.modelData.id === root.current
                onOnChanged: if (on) row.activeTab = tab
                Component.onCompleted: if (on) row.activeTab = tab
                width: tabRow.implicitWidth + (Style.chipFill ? 2 * Theme.spLg : 0)
                height: Theme.chipH
                z: 1
                objectName: "lens-" + tab.modelData.id

                Rectangle {
                    anchors.fill: parent
                    visible: Style.chipFill && !tab.on
                    radius: Theme.radiusMd
                    color: tabCA.hovered ? Theme.surfaceCardHover : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                }
                Row {
                    id: tabRow
                    anchors.centerIn: parent
                    spacing: Theme.spSm
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.showSymbols && (tab.modelData.id === "board" || tab.modelData.id === "list")
                        name: tab.modelData.id === "board" ? "columns" : "list"
                        size: Theme.fsLg
                        color: tab.on ? Theme.text : Theme.textDim
                    }
                    Text {
                        id: label
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: tab.modelData.label
                        color: tab.on ? Theme.text : (tabCA.hovered ? Theme.text : (Style.chipFill ? Theme.textMuted : Theme.textDim))
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        font.family: Theme.fontUi
                        font.pixelSize: root._fs
                        font.weight: tab.on ? Theme.fwTitle : Theme.fwBody
                    }
                }
                CursorBar {
                    anchors.horizontalCenter: Style.chipFill ? parent.horizontalCenter : undefined
                    anchors.left: Style.chipFill ? undefined : tabRow.left
                    anchors.bottom: parent.bottom
                    full: true
                    target: Style.chipFill ? tab : label
                    shown: tab.on && (!Style.chipFill || Theme.highContrast)
                }
                // The key moved to the tip (APP-314): "g b" beside every tab
                // was one more speck in a row the eye reads at every visit.
                ClickArea {
                    id: tabCA
                    label: tab.modelData.label
                    tip: tab.modelData.keys ? tab.modelData.label + " · " + tab.modelData.keys : ""
                    role: Accessible.PageTab
                    checkable: true
                    checked: tab.on
                    onActivated: root.selected(tab.modelData.id)
                }
            }
        }
    }
}
