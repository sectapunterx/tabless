pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp
import "KeyRules.js" as KeyRules

// The multi-select bar along the bottom (X-Menus-Task, DG-026): "3 выбрано",
// then each bulk action as a word with its key — Готово d, Запланировать s,
// Приоритет 1–4, Переместить Shift H / L, В архив e, Удалить Del, Снять Esc.
// The label and carry-on actions the bar used to hold stay in the command
// line while a selection exists (Ctrl K: "Метка для выбранных…",
// "Перенести выбранные…").
Rectangle {
    id: bar
    objectName: "selection-bar"
    property int foldedCount: 0
    signal revealSelected()
    readonly property int room: parent && parent.width > 0 ? parent.width : Theme.px(1200)
    readonly property bool compact: bar.room < Theme.px(bar.foldedCount ? 936 : 816)
    readonly property bool tiny: bar.room < Theme.px(bar.foldedCount ? 604 : 494)
    readonly property bool showHints: Style.keyHints && bar.room >= Theme.px(bar.foldedCount ? 1420 : 1280)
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
    property int _archiveRevision: 0
    readonly property int archivedCount: bar._archiveRevision >= 0 && AppController.selectedTaskIds.length > 0
                                         ? AppController.selectedArchivedCount() : 0
    readonly property bool restoring: bar.archivedCount > 0
    readonly property string archiveTitle: bar.restoring
        ? I18n.t("selection.bar.unarchive") + (bar.archivedCount !== AppController.selectionCount ? " · " + bar.archivedCount : "")
        : I18n.t("selection.bar.archive")
    function refreshArchiveCount() { ++bar._archiveRevision; }
    Connections {
        target: AppController.tasks
        enabled: bar.visible
        function onDataChanged() { Qt.callLater(bar.refreshArchiveCount); }
        function onModelReset() { Qt.callLater(bar.refreshArchiveCount); }
    }
    // Done and Schedule run the window's own commands, as d and s do.
    signal commandRequested(string id)
    visible: AppController.selectionCount > 0
    // Carries the selection on (APP-248): "tomorrow", "window", "someday", "clear".
    function carry(mode) { AppController.carryTasks(AppController.selectedTaskIds, mode); }
    function openCarry() { carryMenu.popup(bar, 0, -carryMenu.implicitHeight - Theme.spSm); }
    function openLabel() { labelPopup.open(); }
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
    implicitWidth: row.implicitWidth + 2 * (bar.compact ? Theme.spMd : Theme.spXl)

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: bar.compact ? Theme.spMd : Theme.spXl
        anchors.rightMargin: anchors.leftMargin
        spacing: bar.showHints ? Theme.spXl : Theme.spMd

        Text {
            objectName: "selection-count"
            textFormat: Text.PlainText
            text: I18n.t("selection.bar.count").replace("%1", AppController.selectionCount)
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwTitle
        }
        BarAction {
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
            readonly property var sum: AppController.selectionCount > 0
                ? AppController.estimateSummary(AppController.selectedTaskIds) : ({ minutes: 0, without: 0 })
            visible: bar.foldedCount === 0 && bar.room >= Theme.px(1120) && estSum.sum.minutes > 0
            textFormat: Text.PlainText
            text: "~" + I18n.fmtMinutes(estSum.sum.minutes)
                + (estSum.sum.without > 0 ? " · " + I18n.count(estSum.sum.without, "estimate.without") : "")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsSm
        }
        BarAction {
            objectName: "sel-done"
            visible: !bar.tiny
            text: I18n.t("selection.bar.done")
            keys: bar.hint("task.done")
            onActivated: bar.commandRequested("task.done")
        }
        BarAction {
            objectName: "sel-schedule"
            visible: !bar.tiny
            text: I18n.t("selection.bar.schedule")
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
            onActivated: priorityMenu.popup(priBtn, 0, -priorityMenu.implicitHeight - Theme.spSm)
        }
        BarAction {
            id: moveBtn
            objectName: "sel-move"
            visible: !bar.compact
            text: I18n.t("selection.bar.move")
            keys: [bar.hint("board.moveLeft"), bar.hint("board.moveRight")].filter(Boolean).join(" / ")
            onActivated: moveMenu.popup(moveBtn, 0, -moveMenu.implicitHeight - Theme.spSm)
        }
        // To another profile (A5-14); with one profile there is nowhere to go.
        BarAction {
            objectName: "sel-profile"
            visible: !bar.compact && (AppController.profiles || []).length > 1
            text: I18n.t("selection.bar.profile")
            keys: bar.hint("task.moveProfile")
            onActivated: bar.commandRequested("task.moveProfile")
        }
        BarAction {
            // The archive holds already-archived tasks — the bulk action
            // there restores them.
            objectName: "sel-archive"
            visible: !bar.tiny
            text: bar.archiveTitle
            keys: bar.hint("board.archive")
            onActivated: AppController.setSelectedTasksArchived(!bar.restoring)
        }
        BarAction {
            objectName: "sel-delete"
            visible: !bar.tiny
            text: I18n.t("selection.bar.delete")
            keys: bar.hint("selection.deleteSel")
            onActivated: bar.commandRequested("selection.deleteSel")
        }
        BarAction {
            id: more
            objectName: "sel-more"
            visible: bar.compact
            text: I18n.t("sidebar.more")
            onActivated: overflow.popup(more, 0, -overflow.implicitHeight - Theme.spSm)
        }
        BarAction {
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
        signal activated()
        Layout.alignment: Qt.AlignVCenter
        implicitWidth: actRow.implicitWidth
        implicitHeight: actRow.implicitHeight
        Row {
        id: actRow
        spacing: Theme.spSm
        Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: act.text
            color: actArea.hovered ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwTitle
        }
        Text {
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
            anchors.margins: -Theme.spXs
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
        AppMenuItem {
            visible: bar.tiny
            height: visible ? implicitHeight : 0
            text: I18n.t("selection.bar.done")
            shortcutId: "task.done"
            onTriggered: bar.commandRequested("task.done")
        }
        AppMenuItem {
            visible: bar.tiny
            height: visible ? implicitHeight : 0
            text: I18n.t("selection.bar.schedule")
            shortcutId: "task.schedule"
            onTriggered: bar.commandRequested("task.schedule")
        }
        AppMenuItem {
            text: I18n.t("selection.bar.priority")
            listProvider: () => priorityMenu
        }
        AppMenuItem {
            text: I18n.t("selection.bar.move")
            listProvider: () => moveMenu
        }
        AppMenuItem {
            visible: (AppController.profiles || []).length > 1
            height: visible ? implicitHeight : 0
            text: I18n.t("selection.bar.profile")
            shortcutId: "task.moveProfile"
            onTriggered: bar.commandRequested("task.moveProfile")
        }
        AppMenuItem {
            visible: bar.tiny
            height: visible ? implicitHeight : 0
            text: bar.archiveTitle
            shortcutId: "board.archive"
            onTriggered: AppController.setSelectedTasksArchived(!bar.restoring)
        }
        AppMenuItem {
            visible: bar.tiny
            height: visible ? implicitHeight : 0
            text: I18n.t("selection.bar.delete")
            shortcutId: "selection.deleteSel"
            danger: true
            onTriggered: bar.commandRequested("selection.deleteSel")
        }
    }

    AppMenu {
        id: priorityMenu
        objectName: "sel-priority-menu"
        Repeater {
            model: ["P0", "P1", "P2", "P3"]
            AppMenuItem {
                required property string modelData
                required property int index
                text: modelData
                shortcutId: "task.priority" + index
                number: index + 1
                onTriggered: AppController.setSelectedTasksPriority(modelData)
            }
        }
    }

    AppMenu {
        id: carryMenu
        objectName: "sel-carry-menu"
        Repeater {
            // "Снять срок" by name: carrying moves the plan date only, and
            // overdue tasks stayed overdue with no way here to say so (A5-8).
            model: ["tomorrow", "window", "someday", "clear", "clearDue"]
            AppMenuItem {
                required property string modelData
                objectName: "sel-carry-" + modelData
                text: I18n.t("carry." + modelData)
                onTriggered: bar.carry(modelData)
            }
        }
    }

    // Type a label: Enter adds it to every selected card, Shift+Enter takes
    // it off them.
    Popup {
        PopupArrival { popup: labelPopup; dialog: false }
        id: labelPopup
        objectName: "sel-label-popup"
        parent: bar
        y: -height - Theme.spSm
        padding: Theme.spMd
        focus: true
        margins: Theme.spSm
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: PopupSurface {}
        onOpened: { labelField.text = ""; labelField.forceActiveFocus(); }
        function apply(present) {
            const name = labelField.text.trim();
            if (name.length === 0) return;
            AppController.setSelectedTasksLabel(name, present);
            labelPopup.close();
        }
        contentItem: ColumnLayout {
            spacing: Theme.spSm
            TextField {
                id: labelField
                ContextMenu.menu: TextEditMenu { editor: labelField }
                objectName: "sel-label-field"
                Layout.preferredWidth: 220
                placeholderText: I18n.t("selection.bar.labelPh")
                color: Theme.text
                placeholderTextColor: Theme.textDim
                background: FieldFrame {}
                Keys.onReturnPressed: (e) => labelPopup.apply((e.modifiers & Qt.ShiftModifier) === 0)
                Keys.onEnterPressed: (e) => labelPopup.apply((e.modifiers & Qt.ShiftModifier) === 0)
            }
            Text {
                textFormat: Text.PlainText
                text: I18n.t("selection.bar.labelHint")
                color: Theme.textDim
                font.pixelSize: Theme.fsXs
            }
        }
    }

    AppMenu {
        id: moveMenu
        objectName: "sel-move-menu"
        Repeater {
            model: AppController.statuses
            AppMenuItem {
                required property var modelData
                text: modelData.name
                onTriggered: AppController.moveSelectedTasksToStatus(modelData.id)
            }
        }
    }
}
