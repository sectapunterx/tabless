pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp
import "KeyRules.js" as KeyRules

// Keep the count, common actions and an exit in reach. Less frequent
// actions move into More together with labels and changes to the plan.
Rectangle {
    id: bar
    objectName: "selection-bar"
    property int foldedCount: 0
    signal revealSelected()
    property real availableWidth: parent && parent.width > 0 ? parent.width : Theme.px(1200)
    readonly property real room: Math.max(0, bar.availableWidth - 2 * Theme.spSm)
    // Measure the actual translations and bindings. An unusually long
    // rebound shortcut must never push the clear button off the window.
    function needed(level, keys, estimate) {
        let w = count.implicitWidth + Theme.spMd * 2;
        const actions = [more, clear];
        if (bar.foldedCount) actions.push(reveal);
        if (level >= 1) actions.push(done, schedule);
        if (level >= 2) actions.push(priBtn, moveBtn);
        if (level >= 3) {
            if (bar.canChangeProfile) actions.push(profile);
            actions.push(archive, remove);
        }
        for (const action of actions)
            w += Theme.spSm + action.wordWidth + (keys ? action.keyWidth : 0);
        if (estimate) w += Theme.spSm + estSum.implicitWidth;
        return Math.ceil(w);
    }
    readonly property bool tiny: bar.room < bar.needed(1, false, false)
    readonly property bool compact: bar.room < bar.needed(2, false, false)
    readonly property bool full: bar.room >= bar.needed(3, false, false)
    readonly property bool showEstimate: bar.full && !bar.foldedCount && bar.summary.minutes > 0
        && bar.room >= bar.needed(3, false, true)
    readonly property bool showHints: Style.keyHints && bar.full && bar.room >= bar.needed(3, true, bar.showEstimate)
    // Narrow bars put the same current shortcut in the tooltip.
    readonly property var bindings: bar.visible ? KeyRules.preferredBindings(AppController.shortcuts) : ({})
    function hint(action) {
        return AppController.keyText(bar.bindings[action] || "");
    }
    function priorityKeys() {
        const keys = [0, 1, 2, 3].map(p => bar.hint("task.priority" + p));
        if (keys.some(key => !key)) return "";
        // A remapped key in the middle makes a numeric range misleading.
        if (keys.every((key, i) => /^\d$/.test(key) && Number(key) === Number(keys[0]) + i))
            return keys[0] + "–" + keys[3];
        return keys.join(" ").length < 13 ? keys.join(" ") : "";
    }
    property int _revision: 0
    readonly property var summary: bar.visible && bar._revision >= 0
        ? AppController.estimateSummary(AppController.selectedTaskIds) : ({})
    readonly property int archivedCount: bar.summary.archived || 0
    readonly property bool canChangeProfile: (AppController.profiles || []).length > 1 && bar.summary.tracked < bar.summary.count
    readonly property bool allTracked: !!bar.summary.count && bar.summary.count === bar.summary.tracked
    readonly property string doneTitle: I18n.t(IntegrationActivity.taskCompletionKey(bar.summary,
                                                        !!bar.summary.count && bar.summary.done === bar.summary.count, true))
    readonly property string scheduleTitle: I18n.t(bar.summary.reminder ? "taskmenu.reminderTime" : "selection.bar.schedule")
    readonly property string deleteTitle: I18n.t(bar.allTracked ? "taskmenu.hide" : "selection.bar.delete")
    readonly property bool restoring: bar.archivedCount > 0
    readonly property string archiveTitle: bar.restoring
        ? I18n.t("selection.bar.unarchive") + (bar.archivedCount !== AppController.selectionCount ? " · " + bar.archivedCount : "")
        : I18n.t("selection.bar.archive")
    function refreshSummary() { if (bar.visible) ++bar._revision; }
    Connections {
        target: AppController.tasks
        enabled: bar.visible
        function onDataChanged() { Qt.callLater(bar.refreshSummary); }
        function onModelReset() { bar.dismissMenus(); Qt.callLater(bar.refreshSummary); }
    }
    Connections {
        target: AppController
        function onSelectedTaskIdsChanged() { bar.dismissMenus(); }
        function onActiveProfileChanged() { bar.dismissMenus(); }
        function onStatusesChanged() { Qt.callLater(bar.refreshSummary); }
    }
    // Done and Schedule run the window's own commands, as d and s do.
    signal commandRequested(string id)
    visible: AppController.selectionCount > 0
    // Carries the selection on (APP-248): "tomorrow", "window", "someday", "clear".
    function carry(mode) { AppController.carryTasks(AppController.selectedTaskIds, mode); }
    function selectionKey() {
        // Only on explicit opening and submit. Sorting the ids lets the
        // same set recover its text after a new board order. Include the
        // tracker address even if a replacement kept the old display id.
        const ids = Array.from(AppController.selectedTaskIds).sort();
        const rows = AppController.taskScheduleSequence(ids);
        if (rows.length === 0 || rows.length !== ids.length) return "";
        return Qt.md5(JSON.stringify([AppController.activeProfileId, rows.map(row => [row.id, row.address, row.kind])]));
    }
    function dismissMenus() {
        bar._branch = "";
        overflow.next = "";
        for (const menu of [overflow, priorityMenu, moveMenu, carryMenu, labelPopup])
            if (menu.visible) menu.close();
    }
    function popupAt(menu, button) {
        if (!bar.visible) return;
        menu.popup(button, button.width - menu.width, -menu.height - Theme.spSm);
    }
    property string _branch: ""
    function openCarry(fromMore) {
        bar._branch = fromMore ? "carry" : "";
        bar.popupAt(carryMenu, more);
        carryMenu.currentIndex = 0;
    }
    function openLabel() { if (bar.visible && !labelPopup.visible) labelPopup.open(); }
    function openPriority(fromMore) {
        bar._branch = fromMore ? "priority" : "";
        bar.popupAt(priorityMenu, priBtn.visible ? priBtn : more);
        priorityMenu.currentIndex = Math.max(0, ["P0","P1","P2","P3"].indexOf(bar.summary.priority));
    }
    function openMove(fromMore) {
        bar._branch = fromMore ? "move" : "";
        bar.popupAt(moveMenu, moveBtn.visible ? moveBtn : more);
        moveMenu.currentIndex = Math.max(0, AppController.statuses.findIndex(s => s.id === bar.summary.status));
    }
    function returnToMore() {
        const row = "sel-more-" + bar._branch;
        bar._branch = "";
        bar.popupAt(overflow, more);
        for (let i = 0; i < overflow.count; ++i) {
            if (overflow.itemAt(i).objectName === row) {
                overflow.currentIndex = i;
                break;
            }
        }
    }
    opacity: visible ? 1 : 0
    Behavior on opacity {
        NumberAnimation {
            duration: Theme.durPop; easing.type: Theme.easeEnter
        }
    }
    radius: Theme.radiusLg
    color: Theme.panel
    border.color: Theme.border
    border.width: 1
    implicitHeight: Theme.px(42)
    implicitWidth: Math.min(bar.room, row.implicitWidth + 2 * Theme.spMd)

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: Theme.spMd
        anchors.rightMargin: anchors.leftMargin
        spacing: Theme.spSm

        Text {
            id: count
            objectName: "selection-count"
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: I18n.t("selection.bar.count").replace("%1", AppController.selectionCount)
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwTitle
        }
        BarAction {
            id: reveal
            objectName: "sel-reveal"
            visible: bar.foldedCount > 0
            text: I18n.t("selection.hidden").arg(bar.foldedCount)
            onActivated: bar.revealSelected()
        }
        // The selection's estimates added up (APP-246): "~6 h · 3 without
        // an estimate". A fact; nothing is asked for.
        Text {
            id: estSum
            objectName: "selection-estimate"
            readonly property var sum: bar.summary
            visible: bar.showEstimate
            textFormat: Text.PlainText
            text: "~" + I18n.fmtMinutes(estSum.sum.minutes || 0)
                + (estSum.sum.without > 0 ? " · " + I18n.count(estSum.sum.without, "estimate.without") : "")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsSm
            HoverHandler { id: estimateHover }
            ToolTip.visible: estimateHover.hovered && estSum.sum.fromTracker > 0
            ToolTip.text: I18n.t("selection.estimateTracker").arg(estSum.sum.fromTracker || 0)
            Accessible.description: estSum.sum.fromTracker ? ToolTip.text : ""
        }
        BarAction {
            id: done
            objectName: "sel-done"
            visible: !bar.tiny
            text: bar.doneTitle
            keys: bar.hint("task.done")
            onActivated: bar.commandRequested("task.done")
        }
        BarAction {
            id: schedule
            objectName: "sel-schedule"
            visible: !bar.tiny
            text: bar.scheduleTitle
            keys: bar.hint("task.schedule")
            onActivated: bar.commandRequested("task.schedule")
        }
        // Priority for the whole selection (TASKS-32): 1–4 on the keyboard.
        BarAction {
            id: priBtn
            objectName: "sel-priority"
            visible: !bar.compact
            text: I18n.t("selection.bar.priority")
            keys: bar.priorityKeys()
            onActivated: bar.openPriority()
        }
        BarAction {
            id: moveBtn
            objectName: "sel-move"
            visible: !bar.compact
            text: I18n.t("taskmenu.column")
            keys: [bar.hint("board.moveLeft"), bar.hint("board.moveRight")].filter(Boolean).join(" / ")
            onActivated: bar.openMove()
        }
        // To another profile (A5-14); with one profile there is nowhere to go.
        BarAction {
            id: profile
            objectName: "sel-profile"
            visible: bar.full && bar.canChangeProfile
            text: I18n.t("selection.bar.profile")
            keys: bar.hint("task.moveProfile")
            onActivated: bar.commandRequested("task.moveProfile")
        }
        BarAction {
            id: archive
            // The archive holds already-archived tasks — the bulk action
            // there restores them.
            objectName: "sel-archive"
            visible: bar.full
            text: bar.archiveTitle
            keys: bar.hint("board.archive")
            onActivated: AppController.setSelectedTasksArchived(!bar.restoring)
        }
        BarAction {
            id: remove
            objectName: "sel-delete"
            visible: bar.full
            text: bar.deleteTitle
            danger: true
            keys: bar.hint("selection.deleteSel")
            onActivated: bar.commandRequested("selection.deleteSel")
        }
        BarAction {
            id: more
            objectName: "sel-more"
            text: I18n.t("sidebar.more")
            onActivated: bar.popupAt(overflow, more)
        }
        BarAction {
            id: clear
            objectName: "sel-clear"
            text: I18n.t("selection.bar.clear")
            keys: bar.hint("selection.clearSel")
            onActivated: AppController.clearSelection()
        }
    }

    // A word and its key: the bar's one kind of button.
    component BarAction: Item {
        id: act
        property string text: ""
        property string keys: ""
        property bool danger: false
        readonly property real wordWidth: Math.ceil(caption.implicitWidth) + 2 * Theme.spSm
        readonly property real keyWidth: keys.length > 0 ? Math.ceil(hintText.implicitWidth) + Theme.spSm : 0
        signal activated()
        Layout.alignment: Qt.AlignVCenter
        implicitWidth: act.wordWidth + (bar.showHints ? act.keyWidth : 0)
        implicitHeight: Theme.px(32)
        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSm
            color: Theme.panel3
            visible: actArea.hovered || actArea.keyboardFocused
        }
        Row {
            id: actRow
            anchors.centerIn: parent
            spacing: Theme.spSm
            Text {
                id: caption
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: act.text
                color: actArea.hovered || actArea.keyboardFocused ? (act.danger ? Theme.danger : Theme.text) : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.weight: Theme.fwTitle
            }
            Text {
                id: hintText
                anchors.verticalCenter: parent.verticalCenter
                visible: bar.showHints && act.keys.length > 0
                textFormat: Text.PlainText
                text: act.keys
                color: Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
            }
        }
        ClickArea {
            id: actArea
            anchors.fill: parent
            label: act.text
            tip: act.text + "  " + act.keys
            showTip: !bar.showHints && act.keys.length > 0
            Accessible.description: act.keys
            onActivated: act.activated()
        }
    }

    AppMenu {
        id: overflow
        objectName: "selection-overflow"
        property string next: ""
        onAboutToShow: bar._branch = ""
        onClosed: {
            const action = next;
            next = "";
            if (action === "priority") bar.openPriority(true);
            else if (action === "move") bar.openMove(true);
            else if (action === "carry") bar.openCarry(true);
            else if (action === "label") bar.openLabel();
            else if (action) bar.commandRequested(action);
        }
        AppMenuItem {
            visible: bar.tiny
            height: visible ? implicitHeight : 0
            text: bar.doneTitle
            shortcutId: "task.done"
            onTriggered: overflow.next = "task.done"
        }
        AppMenuItem {
            visible: bar.tiny
            height: visible ? implicitHeight : 0
            text: bar.scheduleTitle
            shortcutId: "task.schedule"
            onTriggered: overflow.next = "task.schedule"
        }
        AppMenuItem {
            objectName: "sel-more-due"
            text: I18n.t("selection.due")
            shortcutId: "task.due"
            onTriggered: overflow.next = "task.due"
        }
        AppMenuItem {
            objectName: "sel-more-carry"
            text: I18n.t("selection.plan")
            listProvider: () => carryMenu
            onTriggered: overflow.next = "carry"
        }
        AppMenuItem {
            objectName: "sel-more-label"
            text: I18n.t("selection.bar.label") + "…"
            onTriggered: overflow.next = "label"
        }
        AppMenuItem {
            objectName: "sel-more-priority"
            visible: bar.compact
            height: visible ? implicitHeight : 0
            text: I18n.t("selection.bar.priority")
            listProvider: () => priorityMenu
            onTriggered: overflow.next = "priority"
        }
        AppMenuItem {
            objectName: "sel-more-move"
            visible: bar.compact
            height: visible ? implicitHeight : 0
            text: I18n.t("taskmenu.move")
            listProvider: () => moveMenu
            onTriggered: overflow.next = "move"
        }
        AppMenuItem {
            visible: !bar.full && bar.canChangeProfile
            height: visible ? implicitHeight : 0
            text: I18n.t("selection.bar.profile")
            shortcutId: "task.moveProfile"
            onTriggered: overflow.next = "task.moveProfile"
        }
        AppMenuItem {
            visible: !bar.full
            height: visible ? implicitHeight : 0
            text: bar.archiveTitle
            shortcutId: "board.archive"
            onTriggered: AppController.setSelectedTasksArchived(!bar.restoring)
        }
        AppMenuItem {
            visible: !bar.full
            height: visible ? implicitHeight : 0
            text: bar.deleteTitle
            shortcutId: "selection.deleteSel"
            danger: true
            onTriggered: overflow.next = "selection.deleteSel"
        }
    }

    AppMenu {
        id: priorityMenu
        objectName: "sel-priority-menu"
        backOnLeft: bar._branch === "priority"
        onBack: bar.returnToMore()
        Repeater {
            model: ["P0", "P1", "P2", "P3"]
            AppMenuItem {
                required property string modelData
                required property int index
                objectName: "sel-priority-" + modelData
                text: modelData === "P0" ? "P0 · " + I18n.t("taskmenu.urgent") : modelData
                marked: modelData === bar.summary.priority
                shortcutId: "task.priority" + index
                number: index + 1
                onTriggered: AppController.setSelectedTasksPriority(modelData)
            }
        }
    }

    AppMenu {
        id: carryMenu
        objectName: "sel-carry-menu"
        backOnLeft: bar._branch === "carry"
        onBack: bar.returnToMore()
        Repeater {
            // "Снять срок" by name: carrying moves the plan date only, and
            // overdue tasks stayed overdue with no way here to say so (A5-8).
            model: ["tomorrow", "window", "someday", "clear", "clearDue"]
            AppMenuItem {
                required property string modelData
                objectName: "sel-carry-" + modelData
                text: modelData === "clear" ? I18n.t("eod.clear") : I18n.t("carry." + modelData)
                onTriggered: bar.carry(modelData)
            }
        }
    }

    // Unfinished labels stay in memory with the original profile and set
    // of addresses. A search or a changed selection closes the field.
    Popup {
        PopupArrival { popup: labelPopup; dialog: false }
        id: labelPopup
        objectName: "sel-label-popup"
        parent: bar
        x: Math.max(0, bar.width - width)
        y: -height - Theme.spSm
        padding: Theme.spLg
        width: Theme.popupWidth(Theme.px(334), Overlay.overlay)
        focus: true
        margins: Theme.spSm
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: PopupSurface {}
        readonly property var drafts: new Map()
        property string key: ""
        property bool submitted: false
        readonly property string name: labelField.text.trim().replace(/^#+/, "").trim()
        onAboutToShow: {
            key = bar.selectionKey();
            submitted = false;
            labelField.text = drafts.get(key) || "";
        }
        onOpened: {
            labelField.forceActiveFocus();
            labelField.cursorPosition = labelField.length;
        }
        onAboutToHide: {
            if (!submitted && labelField.text) drafts.set(key, labelField.text);
            else drafts.delete(key);
            labelField.clear();
        }
        function apply(present) {
            if (!labelPopup.opened || !labelPopup.name || labelField.inputMethodComposing || labelPopup.submitted) return;
            if (!labelPopup.key || labelPopup.key !== bar.selectionKey()) { labelPopup.close(); return; }
            labelPopup.submitted = true;
            AppController.setSelectedTasksLabel(labelPopup.name, present);
            labelPopup.close();
        }
        contentItem: ColumnLayout {
            spacing: Theme.spMd
            Text {
                id: labelTitle
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.count(AppController.selectionCount, "selection.labelFor")
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.weight: Theme.fwTitle
            }
            DesktopField {
                id: labelField
                objectName: "sel-label-field"
                Layout.fillWidth: true
                placeholderText: I18n.t("selection.bar.labelPh")
                Accessible.name: labelTitle.text
                color: Theme.text
                placeholderTextColor: Theme.textDim
                background: FieldFrame {}
                Keys.onReturnPressed: (e) => labelPopup.apply((e.modifiers & Qt.ShiftModifier) === 0)
                Keys.onEnterPressed: (e) => labelPopup.apply((e.modifiers & Qt.ShiftModifier) === 0)
            }
            Flow {
                Layout.fillWidth: true
                spacing: Theme.spSm
                PillButton {
                    objectName: "sel-label-add"
                    small: true
                    primary: true
                    enabled: !!labelPopup.name
                    text: I18n.t("selection.addLabel")
                    keyHint: "↵"
                    onClicked: labelPopup.apply(true)
                }
                PillButton {
                    objectName: "sel-label-remove"
                    small: true
                    enabled: !!labelPopup.name
                    text: I18n.t("selection.removeLabel")
                    keyHint: "Shift ↵"
                    onClicked: labelPopup.apply(false)
                }
            }
        }
    }

    AppMenu {
        id: moveMenu
        objectName: "sel-move-menu"
        backOnLeft: bar._branch === "move"
        onBack: bar.returnToMore()
        Repeater {
            model: AppController.statuses
            AppMenuItem {
                required property var modelData
                text: modelData.name
                marked: modelData.id === bar.summary.status
                onTriggered: AppController.moveSelectedTasksToStatus(modelData.id)
            }
        }
    }
}
