pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Quiet mouse-first launcher for secondary & developer features (Retrospective,
// Dev Utilities, Weekly Recap, End of Day, Standup Draft, Focus Mode, Companion,
// People, Time Machine, Event Log, Cheat Sheet, Command Palette).
// Every row shows its live shortcut so mouse users discover keys organically.
QQC.Popup {
    PopupArrival { popup: root; dialog: false }
    id: root
    objectName: "tools-popover"
    margins: Theme.spSm
    readonly property bool compact: !!QQC.Overlay.overlay && QQC.Overlay.overlay.height < Theme.px(744)
    width: Theme.popupWidth(Theme.px(compact ? 342 : 392), QQC.Overlay.overlay)
    height: Theme.popupHeight(col.implicitHeight + 2 * (padding + Theme.inset), QQC.Overlay.overlay)
    focus: true
    signal backRequested()
    onAboutToShow: {
        toolsScroll.contentY = 0;
        root.currentTool = null;
    }
    onOpened: if (AppController.keyboardNavigation) root.move(1)
    property Item currentTool: null
    function move(step, edge = false) {
        const rows = [];
        for (const child of col.children)
            if (child instanceof ToolRow && child.visible && child.enabled) rows.push(child);
        if (!rows.length) return;
        const index = rows.indexOf(root.currentTool);
        const first = step > 0 ? 0 : rows.length - 1;
        const next = edge || index < 0 ? first : (index + step + rows.length) % rows.length;
        rows[next].takeFocus();
    }
    padding: Theme.spSm
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
    background: PopupSurface {}

    signal commandActivated(string commandId)

    function openAt(anchor) {
        if (!anchor) return;
        root.parent = anchor;
        const win = anchor.Window.window;
        if (win) {
            const p = anchor.mapToItem(win.contentItem, 0, 0);
            const roomRight = win.width - (p.x + anchor.width);
            if (roomRight >= root.width + Theme.spLg) {
                root.x = anchor.width + Theme.spXs;
            } else {
                root.x = Math.max(-p.x + Theme.spSm, anchor.width - root.width);
            }
            root.y = Math.max(-p.y + Theme.spSm, anchor.height - root.height);
        } else {
            root.x = anchor.width + Theme.spXs;
            root.y = 0;
        }
        root.open();
    }

    function _run(cmdId) {
        root.close();
        Qt.callLater(function () { root.commandActivated(cmdId); });
    }

    function _shortcut(id) {
        if (!id || id.length === 0) return "";
        return I18n.shortcut(id);
    }

    component GroupHead: Text {
        required property string textValue
        Layout.fillWidth: true
        Layout.leftMargin: Theme.spMd
        Layout.rightMargin: Theme.spMd
        Layout.topMargin: Theme.spXs
        Layout.bottomMargin: Theme.sp2xs
        textFormat: Text.PlainText
        text: textValue
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.weight: Theme.fwTitle
    }

    component ToolRow: Item {
        id: tr
        function takeFocus() { trCA.forceActiveFocus(Qt.TabFocusReason); }
        required property string commandId
        required property string iconName
        required property string title
        required property string subtitle
        property string shortcutId: ""
        objectName: "tools-item-" + commandId.replace(/\./g, "-")
        Layout.fillWidth: true
        implicitHeight: Math.max(Theme.px(root.compact ? 34 : 43), innerRow.implicitHeight + 2 * Theme.spXs)

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusMd
            color: trCA.hovered || trCA.keyboardFocused ? Theme.workFill : "transparent"
            border.color: trCA.keyboardFocused ? Theme.workEdge : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        RowLayout {
            id: innerRow
            anchors.fill: parent
            anchors.leftMargin: Theme.spMd
            anchors.rightMargin: Theme.spMd
            spacing: Theme.spMd
            Icon {
                Layout.alignment: Qt.AlignVCenter
                name: tr.iconName
                size: Theme.px(15)
                color: trCA.hovered || trCA.keyboardFocused ? Theme.accentStrong : Theme.textMuted
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: tr.title
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: root.compact ? Theme.fwBody : Theme.fwTitle
                    wrapMode: Text.Wrap
                }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    visible: !root.compact
                    text: tr.subtitle
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    wrapMode: Text.Wrap
                }
            }
            KeyHint {
                Layout.alignment: Qt.AlignVCenter
                visible: keys.length > 0
                always: true
                keys: root._shortcut(tr.shortcutId)
            }
        }
        ClickArea {
            id: trCA
            objectName: "tool-click-" + tr.commandId
            activeFocusOnTab: activeFocus || root.currentTool === tr
            onActiveFocusChanged: {
                if (!activeFocus) return;
                root.currentTool = tr;
                const top = tr.y + col.y - Theme.inset;
                const bottom = top + tr.height + 2 * Theme.inset;
                if (top < toolsScroll.contentY) toolsScroll.contentY = top;
                else if (bottom > toolsScroll.contentY + toolsScroll.height)
                    toolsScroll.contentY = Math.min(top, bottom - toolsScroll.height);
            }
            label: tr.title
            Accessible.description: tr.subtitle
            tip: tr.subtitle
            showTip: root.compact
            onActivated: root._run(tr.commandId)
        }
    }

    contentItem: Flickable {
        id: toolsScroll
        focus: true
        Keys.onShortcutOverride: e => { if (e.key === Qt.Key_Escape) e.accepted = true; }
        Keys.onEscapePressed: root.backRequested()
        Keys.onLeftPressed: root.backRequested()
        Keys.onDownPressed: root.move(1)
        Keys.onUpPressed: root.move(-1)
        Keys.onPressed: event => {
            if (event.key !== Qt.Key_Home && event.key !== Qt.Key_End) return;
            root.move(event.key === Qt.Key_Home ? 1 : -1, true);
            event.accepted = true;
        }
        Keys.onTabPressed: root.move(1)
        Keys.onBacktabPressed: root.move(-1)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: col.implicitHeight + 2 * Theme.inset
        QQC.ScrollBar.vertical: ThinScrollBar {}
        ColumnLayout {
            id: col
            x: Theme.inset
            y: Theme.inset
            width: Math.max(0, toolsScroll.width - 2 * Theme.inset)
            spacing: Theme.sp2xs

            GroupHead { textValue: I18n.t("tools.group.review") }
            ToolRow {
                visible: AppController.devTools.retrospective !== false
                commandId: "retro.open"
                iconName: "calendar"
                title: I18n.t("tools.retro.title")
                subtitle: I18n.t("tools.retro.sub")
                shortcutId: "retro.open"
            }
            ToolRow {
                commandId: "recap.open"
                iconName: "columns"
                title: I18n.t("tools.recap.title")
                subtitle: I18n.t("tools.recap.sub")
                shortcutId: "recap.open"
            }
            ToolRow {
                commandId: "endOfDay.open"
                iconName: "today"
                title: I18n.t("tools.eod.title")
                subtitle: I18n.t("tools.eod.sub")
                shortcutId: "endOfDay.open"
            }
            ToolRow {
                visible: !!(AppController.safety && AppController.safety.standupDraft)
                commandId: "standup.draft"
                iconName: "doc"
                title: I18n.t("tools.standup.title")
                subtitle: I18n.t("tools.standup.sub")
                shortcutId: "standup.draft"
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spSm
                Layout.rightMargin: Theme.spSm
                Layout.topMargin: Theme.spXs
                Layout.bottomMargin: Theme.spXs
                implicitHeight: 1
                color: Theme.border
            }

            GroupHead { textValue: I18n.t("tools.group.dev") }
            ToolRow {
                visible: AppController.devTools.devUtils !== false
                commandId: "devtools.open"
                iconName: "bolt"
                title: I18n.t("tools.devtools.title")
                subtitle: I18n.t("tools.devtools.sub")
                shortcutId: "devtools.open"
            }
            ToolRow {
                visible: !!(AppController.safety && AppController.safety.immersion)
                commandId: "focus.immersion"
                iconName: "clock"
                title: I18n.t("tools.focus.title")
                subtitle: I18n.t("tools.focus.sub")
                shortcutId: "focus.immersion"
            }
            ToolRow {
                commandId: "companion.open"
                iconName: "layout"
                title: I18n.t("tools.companion.title")
                subtitle: I18n.t("tools.companion.sub")
                shortcutId: "companion.open"
            }
            ToolRow {
                commandId: "people.open"
                iconName: "person"
                title: I18n.t("tools.people.title")
                subtitle: I18n.t("tools.people.sub")
                shortcutId: "people.open"
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spSm
                Layout.rightMargin: Theme.spSm
                Layout.topMargin: Theme.spXs
                Layout.bottomMargin: Theme.spXs
                implicitHeight: 1
                color: Theme.border
            }

            GroupHead { textValue: I18n.t("tools.group.system") }
            ToolRow {
                commandId: "timeMachine.open"
                iconName: "undo"
                title: I18n.t("tools.timeMachine.title")
                subtitle: I18n.t("tools.timeMachine.sub")
                shortcutId: "timeMachine.open"
            }
            ToolRow {
                commandId: "log.open"
                iconName: "warning"
                title: I18n.t("tools.log.title")
                subtitle: I18n.t("tools.log.sub")
                shortcutId: "log.open"
            }
            ToolRow {
                commandId: "hotkeys.open"
                iconName: "info"
                title: I18n.t("tools.help.title")
                subtitle: I18n.t("tools.help.sub")
                shortcutId: "hotkeys.open.alt"
            }
            ToolRow {
                commandId: "palette.commands"
                iconName: "search"
                title: I18n.t("tools.palette.title")
                subtitle: I18n.t("tools.palette.sub")
                shortcutId: "palette.open"
            }
        }
    }
}
