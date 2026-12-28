pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp

// Unified Calendar Planning Drawer: 3 tabs (`dueThisWeek`, `overdue`, `undated`),
// draggable onto both WeekView and TodayView. Replaces the separate
// UnscheduledRail and UndatedTray components.
Rectangle {
    id: root
    objectName: "undated-tray"

    property string searchText: ""
    property bool compact: false
    property string armedId: ""
    // Optional visible date range (for "Due this week" tab).
    property var days: []
    property int taskRev: 0
    property int eventRev: 0
    // "week" | "overdue" | "undated"
    property string activeTab: "undated"

    signal taskOpened(string id)
    signal taskClicked(string id)
    signal scheduleRequested(string id)

    color: Theme.bg
    implicitWidth: Theme.px(260)

    property bool hostVisible: true
    ChangeTick { id: taskTick; active: root.hostVisible }
    Connections {
        target: AppController.tasks
        function onDataChanged() { taskTick.bump() }
        function onRowsInserted() { taskTick.bump() }
        function onRowsRemoved() { taskTick.bump() }
        function onModelReset() { taskTick.bump() }
    }

    readonly property var _range: {
        if (!root.days || root.days.length === 0) return { from: new Date(NaN), to: new Date(NaN) };
        return { from: root.days[0], to: root.days[root.days.length - 1] };
    }
    readonly property var _planning: (taskTick.rev >= 0 && root.taskRev >= 0 && root.eventRev >= 0)
                                     ? AppController.calendarPlanningItems(root._range.from, root._range.to, root.searchText)
                                     : ({ dueThisWeek: [], overdue: [], undated: [] })
    readonly property var weekItems: root._planning.dueThisWeek || []
    readonly property var overdueItems: root._planning.overdue || []
    readonly property var undatedItems: root._planning.undated || []

    readonly property var items: root.activeTab === "week" ? root.weekItems
                               : root.activeTab === "overdue" ? root.overdueItems
                               : root.undatedItems
    readonly property int count: root.undatedItems.length
    readonly property int totalCount: root.weekItems.length + root.overdueItems.length + root.undatedItems.length
    readonly property bool findable: root.items.length > 12
    readonly property var shown: {
        const needle = findField.text.trim().toLowerCase();
        if (!root.findable || needle.length === 0) return root.items;
        return root.items.filter(t => (t.id + " " + t.title).toLowerCase().indexOf(needle) >= 0);
    }
    onItemsChanged: if (root.armedId && !root.items.some(t => t.id === root.armedId)) root.armedId = ""

    signal rowFocusRequested(int index)
    function focusRow(i: int): bool {
        if (i < 0 || i >= list.count) return false;
        list.positionViewAtIndex(i, ListView.Contain);
        root.rowFocusRequested(i);
        return true;
    }

    function rowItem(id: string): Item {
        const i = root.shown.findIndex(t => t.id === id);
        return i >= 0 ? list.itemAtIndex(i) : null;
    }

    function scheduleArmed() {
        if (!root.armedId) return false;
        AppController.scheduleTaskAtNextFreeSlot(root.armedId, AppController.selectedDate);
        root.armedId = "";
        return true;
    }

    readonly property bool plain: Style.plainRows

    Rectangle {
        visible: !root.plain
        anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
        width: 1
        color: Theme.border
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: root.compact ? Theme.spSm : Theme.spXl
        anchors.rightMargin: root.compact ? Theme.spXs : Theme.spLg
        anchors.topMargin: Theme.spLg
        spacing: Theme.spXs

        // 3-tab selector: Due this week / Overdue / Undated
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spXs
            PillButton {
                objectName: "tray-tab-week"
                visible: root.days && root.days.length > 0
                small: true
                solid: root.activeTab === "week"
                text: I18n.t("tray.tab.week") + " (" + root.weekItems.length + ")"
                onClicked: root.activeTab = "week"
            }
            PillButton {
                objectName: "tray-tab-overdue"
                visible: root.overdueItems.length > 0 || root.activeTab === "overdue"
                small: true
                solid: root.activeTab === "overdue"
                text: I18n.t("tray.tab.overdue") + " (" + root.overdueItems.length + ")"
                onClicked: root.activeTab = "overdue"
            }
            PillButton {
                objectName: "tray-tab-undated"
                small: true
                solid: root.activeTab === "undated"
                text: I18n.t("tray.tab.undated") + " (" + root.undatedItems.length + ")"
                onClicked: root.activeTab = "undated"
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spXs
            Text {
                objectName: "undated-tray-title"
                Layout.fillWidth: true
                Layout.maximumWidth: implicitWidth
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: (root.activeTab === "week" ? I18n.t("rail.unscheduled")
                       : root.activeTab === "overdue" ? I18n.t("tray.tab.overdue")
                       : I18n.t("tray.title")) + (root.plain ? " · " + root.items.length : "")
                color: root.plain ? Theme.textDim : Theme.text
                font.pixelSize: Theme.fsMd
                font.weight: root.plain ? Theme.fwBody : Theme.fwHeading
                font.features: Theme.tabularNums
            }
            Text {
                objectName: "undated-tray-count"
                visible: !root.plain
                textFormat: Text.PlainText
                text: root.items.length
                color: Theme.textDim
                font.pixelSize: Theme.fsMd
                font.features: Theme.tabularNums
            }
        }
        Text {
            visible: !root.plain && !root.compact
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("tray.hint")
            color: Theme.textDim
            font.pixelSize: Theme.fsXs
            wrapMode: Text.Wrap
        }
        DesktopField {
            id: findField
            objectName: "undated-tray-find"
            visible: root.findable
            Layout.fillWidth: true
            placeholderText: I18n.t("tray.find")
            color: Theme.text
            placeholderTextColor: Theme.textDim
            font.pixelSize: Theme.fsSm
            background: FieldFrame {}
        }

        Text {
            visible: root.items.length === 0
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            textFormat: Text.PlainText
            text: root.activeTab === "week" ? I18n.t("rail.allBlocked") : I18n.t("tray.empty")
            color: Theme.textDim
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }

        ListView {
            id: list
            objectName: "undated-tray-list"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: Theme.spSm
            clip: true
            model: root.shown
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationEnabled: false
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                objectName: "undated-" + row.modelData.id
                width: list.width
                height: Theme.px(38)
                readonly property bool armed: root.armedId === row.modelData.id
                Connections {
                    target: root
                    function onRowFocusRequested(i: int) {
                        if (i === row.index) rowKey.forceActiveFocus(Qt.TabFocusReason);
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSm
                    color: row.armed ? Theme.accentSoft : rowArea.containsMouse ? Theme.panel2 : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    border.color: row.armed ? Theme.accent : "transparent"
                    border.width: row.armed ? 1 : 0
                }
                Rectangle {
                    visible: !root.plain
                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                    height: 1
                    color: Theme.border
                    opacity: 0.5
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spXs
                    anchors.rightMargin: Theme.spXs
                    spacing: Theme.spSm
                    StatusRing {
                        category: row.modelData.category || "todo"
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            text: row.modelData.title
                            textFormat: Text.PlainText
                            color: Theme.text
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: row.modelData.estimateMinutes > 0 || !!row.modelData.deadline
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: {
                                const parts = [];
                                if (row.modelData.priority) parts.push(row.modelData.priority);
                                if (row.modelData.estimateMinutes > 0) parts.push("~" + I18n.fmtMinutes(row.modelData.estimateMinutes));
                                if (row.modelData.deadline && row.modelData.deadline.getFullYear) {
                                    parts.push(I18n.fmtDate(row.modelData.deadline, "weekdayDay"));
                                }
                                return parts.join(" · ");
                            }
                            color: root.activeTab === "overdue" ? Theme.signalUrgent : Theme.textDim
                            font.pixelSize: Theme.fsXs
                            font.features: Theme.tabularNums
                            elide: Text.ElideRight
                        }
                    }
                }
                ClickArea {
                    id: rowKey
                    objectName: "undated-key-" + row.modelData.id
                    label: row.modelData.title
                    showTip: false
                    acceptedButtons: Qt.NoButton
                    onActivated: root.armedId = row.armed ? "" : row.modelData.id
                    Keys.onPressed: (event) => {
                        const km = (id) => AppController.keyMatches(id, event.key, event.modifiers, event.text, event.nativeScanCode);
                        if (km("task.schedule")) {
                            root.scheduleRequested(row.modelData.id);
                            event.accepted = true;
                            return;
                        }
                        if (km("task.rename")) {
                            root.taskOpened(row.modelData.id);
                            root.taskClicked(row.modelData.id);
                            event.accepted = true;
                            return;
                        }
                        const plain = event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier;
                        if ((plain && event.key === Qt.Key_Down) || km("board.cursorDown")) {
                            root.focusRow(row.index + 1);
                            event.accepted = true;
                        } else if ((plain && event.key === Qt.Key_Up) || km("board.cursorUp")) {
                            root.focusRow(row.index - 1);
                            event.accepted = true;
                        } else if (event.modifiers !== Qt.NoModifier || AppController.keymapScheme !== "vim") {
                            return;
                        } else if (event.key === Qt.Key_S) {
                            root.scheduleRequested(row.modelData.id);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_O) {
                            root.taskOpened(row.modelData.id);
                            root.taskClicked(row.modelData.id);
                            event.accepted = true;
                        }
                    }
                }
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    drag.target: ghost
                    drag.threshold: 6
                    onPressed: (mouse) => {
                        const p = rowArea.mapToItem(root, mouse.x, mouse.y);
                        ghost.taskId = row.modelData.id;
                        ghost.title = row.modelData.title;
                        ghost.x = p.x - Theme.spMd;
                        ghost.y = p.y - ghost.height / 2;
                    }
                    onReleased: if (ghost.Drag.active) ghost.Drag.drop()
                    onClicked: root.armedId = row.armed ? "" : row.modelData.id
                    onDoubleClicked: {
                        root.taskOpened(row.modelData.id);
                        root.taskClicked(row.modelData.id);
                    }
                    Binding {
                        target: root
                        property: "_dragging"
                        value: rowArea.drag.active
                        when: rowArea.pressed
                        restoreMode: Binding.RestoreValue
                    }
                }
            }
        }
    }

    property bool _dragging: false
    Rectangle {
        id: ghost
        objectName: "undated-ghost"
        property string taskId: ""
        property string title: ""
        readonly property bool plainSchedule: true
        visible: ghost.Drag.active
        z: 100
        width: Math.min(Theme.px(220), ghostText.implicitWidth + 2 * Theme.spMd)
        height: Theme.px(26)
        radius: Theme.radiusSm
        color: Theme.panel2
        border.color: Theme.accent
        border.width: 1
        Drag.active: root._dragging
        Drag.source: ghost
        Drag.hotSpot.x: Theme.spMd
        Drag.hotSpot.y: ghost.height / 2
        Text {
            id: ghostText
            anchors.verticalCenter: parent.verticalCenter
            x: Theme.spMd
            width: ghost.width - 2 * Theme.spMd
            textFormat: Text.PlainText
            text: ghost.title
            color: Theme.text
            font.pixelSize: Theme.fsSm
            elide: Text.ElideRight
        }
    }
}
