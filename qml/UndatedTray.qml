pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp
import "Reschedule.js" as Resched

// The same tray handles tasks without a date and tasks due in the visible
// grid. The former need a plan, the latter a focus block. Keep one keyboard,
// pointer and drag implementation for both routes into the calendar.
Rectangle {
    id: root
    objectName: "undated-tray"

    property bool includeUndated: true
    property var deadlineItems: []
    property string searchText: ""
    property var prioritiesFilter: ({})
    // Narrow beside a tight grid: slimmer margins, the hint left out, so
    // the rows keep their titles (F2-REG-2..4 left it under 180px).
    property bool compact: false
    // The task picked for a click on the grid; "" when none.
    property string armedId: ""
    signal taskOpened(string id)
    // s on a row: the window opens the "when" field for it (A1-19).
    signal scheduleRequested(string id)

    color: Theme.bg
    implicitWidth: Theme.px(260)

    property bool hostVisible: true
    ChangeTick { id: taskTick; active: root.hostVisible && root.includeUndated }
    Connections {
        target: AppController.tasks
        function onDataChanged() { taskTick.bump() }
        function onRowsInserted() { taskTick.bump() }
        function onRowsRemoved() { taskTick.bump() }
        function onModelReset() { taskTick.bump() }
    }
    // The revision is read in the expression itself: an unused local that
    // only reads it is dropped by the compiler, and with it the dependency.
    readonly property var queried: root.includeUndated && taskTick.rev >= 0 ? AppController.undatedTasks(root.searchText) : []
    readonly property var undatedItems: Object.keys(root.prioritiesFilter).some(k => root.prioritiesFilter[k])
        ? root.queried.filter(t => root.prioritiesFilter[t.priority]) : root.queried
    property bool _wantsFocus: false
    readonly property bool both: root.undatedItems.length > 0 && root.deadlineItems.length > 0
    readonly property bool focusMode: root.deadlineItems.length > 0 && (root._wantsFocus || !root.undatedItems.length)
    readonly property var items: root.focusMode ? root.deadlineItems : root.undatedItems
    readonly property int count: root.items.length
    readonly property int totalCount: root.undatedItems.length + root.deadlineItems.length
    onFocusModeChanged: {
        root.armedId = "";
        root.cancelDrag();
        if (findField) findField.clear();
    }
    // A long tray gets its own find field (100+ tasks are a scroll otherwise).
    readonly property bool findable: root.count > 12 || findField.text.length > 0
    function normalize(value: string): string {
        return value.toLowerCase().replace(/ё/g, "е");
    }
    readonly property var shown: {
        const needle = findField.text.trim();
        if (!root.findable || !needle) return root.items;
        const words = root.normalize(needle).split(/\s+/);
        return root.items.filter(t => {
            const haystack = root.normalize(t.id + " " + t.title);
            return words.every(word => haystack.includes(word));
        });
    }
    onShownChanged: {
        if (root.armedId && !root.shown.some(t => t.id === root.armedId)) root.armedId = "";
        if (root._dragging && !root.shown.some(t => t.id === ghost.taskId)) root.cancelDrag();
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root.cancelDrag();
            root.armedId = "";
            root._wantsFocus = false;
            findField.clear();
            taskTick.bump();
        }
    }
    onVisibleChanged: {
        if (!visible) { root.cancelDrag(); root.armedId = ""; }
    }
    function focusSearch() {
        if (root.findable) { findField.forceActiveFocus(); findField.selectAll(); }
        else root.focusRow(0);
    }
    function cancelDrag() {
        if (!root._dragging || root._dropping || root._cancelled) return false;
        ghost.Drag.cancel();
        root._cancelled = true;
        return true;
    }
    Keys.onShortcutOverride: e => {
        if (e.key === Qt.Key_Escape && (root._dragging || root.armedId || findField.text.length)
                && !findField.inputMethodComposing) e.accepted = true;
    }
    Keys.onEscapePressed: e => {
        if (root.cancelDrag()) e.accepted = true;
        else if (root.armedId) { root.armedId = ""; e.accepted = true; }
        else if (findField.text.length && !findField.inputMethodComposing) {
            findField.clear();
            root.focusSearch();
            e.accepted = true;
        } else e.accepted = false;
    }

    // ListView owns the current delegate even before the first layout. Its
    // focus scope passes the keys on to the task whenever that delegate is built.
    function focusRow(i: int): bool {
        if (!list.visible || i < 0 || i >= list.count) return false;
        list.currentIndex = i;
        list.positionViewAtIndex(i, ListView.Contain);
        list.forceActiveFocus(Qt.TabFocusReason);
        return true;
    }

    // The row of task `id` on screen, or null: the window's "when" field
    // opens under it (F2-NEW-3).
    function rowItem(id: string): Item {
        const i = root.shown.findIndex(t => t.id === id);
        return i >= 0 ? list.itemAtIndex(i) : null;
    }

    // Quiet (Q-Calendar, R2-011): no divider, no hint, the title in grey
    // as "Без даты · 3"; bold keeps the panel line, the bold title and the hint.
    readonly property bool plain: Style.plainRows

    Rectangle {
        visible: !root.plain
        anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
        width: 1
        color: Theme.border
    }

    readonly property bool across: root.compact && root.width >= Theme.px(430)
    GridLayout {
        columns: root.across ? 2 : 1
        anchors.fill: parent
        anchors.leftMargin: root.compact ? Theme.spSm : Theme.spXl
        anchors.rightMargin: root.compact ? Theme.spXs : Theme.spLg
        anchors.topMargin: root.compact ? Theme.spXs : Theme.spLg
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spLg

        ColumnLayout {
            Layout.fillWidth: !root.across
            Layout.preferredWidth: root.across ? Math.min(Theme.px(198), root.width * 0.35) : -1
            Layout.alignment: Qt.AlignTop
            spacing: Theme.spXs
            // A compact tray elides its title before the count goes off the edge.
            AppComboBox {
                objectName: "tray-group"
                visible: root.both
                compact: true
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                model: [I18n.t("tray.title") + " · " + root.undatedItems.length,
                        I18n.t("tray.withDue") + " · " + root.deadlineItems.length]
                currentIndex: model.length > 1 && root.focusMode ? 1 : 0
                onActivated: index => {
                    root._wantsFocus = index === 1;
                    Qt.callLater(() => { if (root.visible) root.focusRow(0); });
                }
            }
            RowLayout {
                visible: !root.both
                Layout.fillWidth: true
                spacing: Theme.spXs
                Text {
                    objectName: "undated-tray-title"
                    Layout.fillWidth: true
                    Layout.maximumWidth: implicitWidth
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                text: I18n.t(root.focusMode ? "tray.withDue" : "tray.title") + (root.plain ? " · " + root.shown.length : "")
                    color: root.plain ? Theme.textDim : Theme.text
                    font.pixelSize: Theme.fsMd
                    font.weight: root.plain ? Theme.fwBody : Theme.fwHeading
                    font.features: Theme.tabularNums
                }
                Text {
                    objectName: "undated-tray-count"
                    visible: !root.plain
                    textFormat: Text.PlainText
                text: root.shown.length
                    color: Theme.textDim
                    font.pixelSize: Theme.fsMd
                    font.features: Theme.tabularNums
                }
            }
            Text {
                visible: !root.plain && !root.compact
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.focusMode ? I18n.t("tray.focus")
                                     : I18n.keyHint("task.schedule", "tray.hint", "tray.hint.drag")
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
                Accessible.name: placeholderText
                rightPadding: clearButton.visible ? clearButton.width + Theme.spSm : Theme.spMd
                IconButton {
                    id: clearButton
                    objectName: "undated-clear-filter"
                    visible: findField.text.length > 0 && root.shown.length > 0
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.spXs
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "×"
                    label: I18n.t("settings.search.clear")
                    restColor: "transparent"
                    onActivated: { findField.clear(); root.focusSearch(); }
                }
                Keys.onDownPressed: e => e.accepted = !inputMethodComposing && root.focusRow(0)
                onAccepted: root.focusRow(0)
                color: Theme.text
                placeholderTextColor: Theme.textDim
                font.pixelSize: Theme.fsSm
                background: FieldFrame {}
            }
        }
        PillButton {
            id: clearSearch
            objectName: "undated-clear-search"
            visible: root.findable && root.shown.length === 0
            text: I18n.t("docs.a11y.clearSearch")
            small: true
            Layout.maximumWidth: parent.width
            Layout.alignment: Qt.AlignTop
            onClicked: { findField.clear(); root.focusSearch(); }
        }

        ChoiceList {
            id: list
            objectName: "undated-tray-list"
            visible: !clearSearch.visible
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: root.compact ? 0 : Theme.spSm
            // Replacing a JS snapshot rebuilds the delegates and resets the
            // current row. Keep the same task across reordering, without moving
            // keyboard focus away from the search field or another control.
            readonly property var rows: root.shown
            onRowsChanged: {
                const previousId = list.activeFocus ? list.model?.[list.currentIndex]?.id : "";
                list.model = list.rows;
                if (previousId) {
                    const index = list.rows.findIndex(t => t.id === previousId);
                    if (index >= 0) list.currentIndex = index;
                }
            }
            keyNavigationEnabled: false
            delegate: FocusScope {
                id: row
                required property var modelData
                required property int index
                readonly property string taskId: row.modelData.id
                readonly property string deadline: root.focusMode && row.modelData.deadline
                    ? I18n.fmtDate(row.modelData.deadline, "weekdayDay")
                        + (row.modelData.dueHasTime ? " " + I18n.fmtTime(row.modelData.dueAt) : "") : ""
                objectName: (root.focusMode ? "unscheduled-" : "undated-") + row.taskId
                width: list.width
                readonly property bool wide: root.across && row.width >= Theme.px(360)
                height: Theme.px(root.focusMode && !row.wide ? 50 : 34)
                readonly property bool armed: root.armedId === row.modelData.id

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSm
                    color: row.armed ? Theme.workFill : rowArea.containsMouse ? Theme.panel2 : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    border.color: row.armed ? Theme.workEdge : "transparent"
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
                        visible: !row.armed
                        category: row.modelData.category || AppController.statusCategory(row.modelData.status)
                    }
                    Icon {
                        visible: row.armed
                        name: "check"
                        size: Theme.fsMd
                        color: Theme.accentStrong
                    }
                    GridLayout {
                        columns: row.wide ? 2 : 1
                        Layout.fillWidth: true
                        rowSpacing: 0
                        columnSpacing: Theme.spSm
                        Text {
                            Layout.fillWidth: true
                            text: row.modelData.title
                            textFormat: Text.PlainText
                            color: Theme.text
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: !row.wide
                            Layout.maximumWidth: row.wide ? row.width * 0.5 : Infinity
                            visible: !!row.deadline
                            text: row.deadline ? I18n.t("cal.dueColon") + " " + row.deadline + " · "
                                               + I18n.fmtMinutes(row.modelData.blockMinutes) : ""
                            textFormat: Text.PlainText
                            color: Theme.textDim
                            font.pixelSize: Theme.fsXs
                            elide: Text.ElideRight
                        }
                    }
                }
                // The focused row owns both single keys and rebound chords.
                // No other calendar cursor should handle the same press.
                ClickArea {
                    id: rowKey
                    focus: true
                    onActiveFocusChanged: {
                        // Mouse and Tab can reach a row without using focusRow().
                        if (activeFocus && row.index >= 0 && row.index !== list.currentIndex)
                            list.currentIndex = row.index;
                    }
                    objectName: "undated-key-" + row.modelData.id
                    label: row.modelData.title + (row.deadline ? " · " + I18n.t("cal.dueColon") + " " + row.deadline : "")
                    showTip: false
                    acceptedButtons: Qt.NoButton
                    onActivated: root.armedId = row.armed ? "" : row.modelData.id
                    readonly property var claimedKeys: ["task.schedule", "task.rename", "board.cursorDown", "board.cursorUp"]
                    function runClaimed(id: string): bool {
                        if (id === "task.schedule") root.scheduleRequested(row.modelData.id);
                        else if (id === "task.rename") root.taskOpened(row.modelData.id);
                        else if (id === "board.cursorDown") root.focusRow(row.index + 1);
                        else if (id === "board.cursorUp" && !row.index && findField.text.length) root.focusSearch();
                        else if (id === "board.cursorUp") root.focusRow(row.index - 1);
                        else return false;
                        return true;
                    }
                    function actionFor(event) {
                        const plain = event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier;
                        if (plain && event.key === Qt.Key_Down) return "board.cursorDown";
                        if (plain && event.key === Qt.Key_Up) return "board.cursorUp";
                        for (const id of rowKey.claimedKeys) {
                            if (AppController.keyMatches(id, event.key, event.modifiers, event.text, event.nativeScanCode)) return id;
                        }
                        if (plain && AppController.keymapScheme === "vim" && event.key === Qt.Key_O) return "task.rename";
                        if (plain && [Qt.Key_Home, Qt.Key_End, Qt.Key_PageUp, Qt.Key_PageDown].includes(event.key)) return "tray.jump";
                        return "";
                    }
                    Keys.onShortcutOverride: event => {
                        if (rowKey.actionFor(event)) event.accepted = true;
                    }
                    Keys.onPressed: event => {
                        const action = rowKey.actionFor(event);
                        if (!action) return;
                        event.accepted = true;
                        if (action === "tray.jump") root.focusRow(list.destination(event.key));
                        else if (!event.isAutoRepeat || action.startsWith("board.cursor")) rowKey.runClaimed(action);
                    }
                }
                // A click picks it (and a second one lets go), a double click
                // opens it, a drag carries it onto the grid.
                MouseArea {
                    id: rowArea
                    ToolTip.visible: containsMouse && !pressed && !root._dragging
                    ToolTip.delay: 450
                    ToolTip.text: row.taskId + " · " + rowKey.label
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    drag.target: ghost
                    drag.threshold: 6
                    function moveGhost(mouse) {
                        const p = rowArea.mapToItem(root, mouse.x, mouse.y);
                        ghost.x = p.x - ghost.Drag.hotSpot.x;
                        ghost.y = p.y - ghost.Drag.hotSpot.y;
                    }
                    onPressed: (mouse) => {
                        rowKey.forceActiveFocus(Qt.MouseFocusReason);
                        root._cancelled = false;
                        ghost.owner = AppController.activeProfileId;
                        ghost.bookFocus = root.focusMode;
                        ghost.planVersion = Resched.planStamp(AppController.taskById(row.taskId));
                        ghost.taskId = row.modelData.id;
                        ghost.title = row.modelData.title;
                        rowArea.moveGhost(mouse);
                    }
                    // MouseArea anchors its drag to the point where the threshold
                    // was crossed. A fast pointer can move an entire slot by then.
                    onPositionChanged: mouse => {
                        if (rowArea.drag.active && !root._cancelled) rowArea.moveGhost(mouse);
                    }
                    onCanceled: root.cancelDrag()
                    onReleased: mouse => {
                        if (root._cancelled || !ghost.Drag.active) return;
                        rowArea.moveGhost(mouse);
                        // Committing a plan removes this row while drop() runs.
                        root._dropping = true;
                        try { ghost.Drag.drop(); } finally { root._dropping = false; }
                    }
                    onClicked: {
                        if (root._cancelled) return;
                        rowKey.forceActiveFocus(Qt.MouseFocusReason);
                        rowKey.activated();
                    }
                    onDoubleClicked: {
                        root.armedId = "";
                        root.taskOpened(row.modelData.id);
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

    // What a drag carries: the grid's DropArea reads `taskId`, and
    // Freeze the intent and plan at mouse-down, before the tray can change.
    property bool _dragging: false
    property bool _cancelled: false
    property bool _dropping: false
    Rectangle {
        id: ghost
        objectName: "undated-ghost"
        property string taskId: ""
        property string owner: ""
        property string title: ""
        property bool bookFocus: false
        property string planVersion: ""
        visible: ghost.Drag.active
        z: 100
        width: Math.min(Theme.px(220), ghostText.implicitWidth + 2 * Theme.spMd)
        height: Theme.px(26)
        radius: Theme.radiusSm
        color: Theme.panel2
        border.color: Theme.accent
        border.width: 1
        Drag.active: root._dragging && !root._cancelled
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
