pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP
import "ThemePresets.js" as Presets

// The toolbar owns the studio commands. Appearance stays docked in the
// inspector so edits are visible on the working screen as they are made.
Rectangle {
    id: root
    objectName: "ws-studio-bar"

    property string activeCustomPageId: ""
    readonly property string effectiveCanvasId: root.activeCustomPageId.length > 0
        ? root.activeCustomPageId
        : Workspace.canvasForView(AppController.currentView)
    readonly property string builtinKey: root.activeCustomPageId.length ? "" : Workspace.builtinKey(AppController.currentView)
    readonly property bool onCanvasScreen: root.effectiveCanvasId.length > 0

    signal cancelRequested()
    signal elementPicked(string elementType, real dropX, real dropY)
    signal customPageCreated(string pageId)
    signal customPageSelected(string pageId)
    signal navigateViewRequested(string viewName)
    signal openAppearanceSettingsRequested()

    readonly property bool shortWindow: visible && !!Window.window && Window.window.height < Theme.px(640)
    implicitHeight: Math.max(Theme.px(shortWindow ? 44 : 54), barRow.implicitHeight + 2 * (shortWindow ? Theme.spXs : Theme.spSm))
    color: Theme.panel
    z: 95
    readonly property bool compactBar: width < Theme.px(570)
    readonly property bool historyInMenu: width < Theme.px(395)
    readonly property bool menuVisible: elemPop.visible || screenMenu.visible || sidebarPop.visible
    readonly property var page: Workspace.customPageById(root.effectiveCanvasId || root.builtinKey)
    readonly property bool custom: !!root.page && !root.page.builtin
    readonly property string title: root.page && root.page.title || I18n.t("ws.tab.screen")
    onVisibleChanged: if (!visible && elemPop && screenMenu && sidebarPop) {
        elemPop.close();
        screenMenu.close();
        sidebarPop.close();
    }

    component TopBarBtn: Rectangle {
        id: tb
        property string iconName: ""
        property string label: ""
        property bool active: false
        property bool accent: false
        property bool compact: false
        property string tip: ""
        signal clicked()

        property bool iconOnly: false
        property bool dropdown: false
        function focusButton() { tbCA.forceActiveFocus(Qt.OtherFocusReason); }

        implicitHeight: Theme.px(root.shortWindow ? 32 : 36)
        implicitWidth: tb.iconOnly ? Theme.px(32) : tbRow.implicitWidth + 2 * (tb.compact ? Theme.spSm : Theme.spMd)
        radius: Theme.radiusMd
        color: tb.accent ? Theme.accent
             : (tb.active ? Theme.workFill
             : (tbCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard))
        border.width: 1
        border.color: tb.accent ? Theme.accent
                    : (tb.active ? Theme.workEdge : (tbCA.hovered ? Theme.borderStrong : Theme.border))
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        Behavior on border.color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }

        RowLayout {
            id: tbRow
            anchors.centerIn: parent
            width: Math.max(1, tb.width - 2 * (tb.compact ? Theme.spSm : Theme.spMd))
            spacing: Theme.spXs
            Icon {
                visible: tb.iconName.length > 0
                name: tb.iconName
                size: Theme.iconSize
                color: tb.accent ? Theme.bg : (tb.active ? Theme.accentStrong : Theme.textMuted)
            }
            Text {
                visible: tb.label.length > 0 && !tb.iconOnly
                Layout.fillWidth: true
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: tb.label
                color: tb.accent ? Theme.bg : (tb.active ? Theme.accentStrong : Theme.text)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: (tb.accent || tb.active) ? Theme.fwTitle : Theme.fwBody
            }
            Icon {
                visible: tb.dropdown && !tb.iconOnly
                name: "chevron-down"
                color: Theme.textMuted
                size: Theme.iconSize
            }
        }
        ClickArea {
            id: tbCA
            label: tb.dropdown ? I18n.t("ws.studio.menu").arg(root.title) : tb.label
            tip: tb.tip
            showTip: tb.enabled && !root.menuVisible && (tb.iconOnly || tb.tip.length > 0)
            onActivated: { tb.focusButton(); tb.clicked(); }
        }
    }

    Rectangle {
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        height: 1
        color: Theme.borderStrong
    }

    component StudioFileDialog: FileDialog {
        required property string operation
        property string requestedSession
        function choose() {
            requestedSession = Workspace.fileSession;
            if (requestedSession) open();
        }
        onAccepted: if (requestedSession && requestedSession === Workspace.fileSession)
            Workspace.processFile(operation, selectedFile)
    }
    StudioFileDialog {
        id: bgFileDialog
        operation: "background"
        fileMode: FileDialog.OpenFile
        nameFilters: [I18n.t("ws.file.images") + " (*.png *.jpg *.jpeg *.webp *.bmp)"]
    }
    StudioFileDialog {
        id: saveLayout
        operation: "save"
        fileMode: FileDialog.SaveFile
        defaultSuffix: "tabless-layout"
        nameFilters: ["Tabless (*.tabless-layout)"]
    }
    StudioFileDialog {
        id: openLayout
        operation: "open"
        fileMode: FileDialog.OpenFile
        nameFilters: ["Tabless (*.tabless-layout)"]
    }

    function _openSidebar() {
        if (root.visible) root._showPopup(sidebarPop, screenBtn);
    }

    function focusWidgets() : void { elemBtn.focusButton(); }

    function openElementsAt(dropX: real, dropY: real) : void {
        elemPop.dropX = dropX;
        elemPop.dropY = dropY;
        root._showPopup(elemPop, elemBtn);
    }

    // Anchor to the actual toggle and clamp both edges to the window.
    function _showPopup(pop: QQC.Popup, anchorBtn: Item) : void {
        if (pop !== elemPop) elemPop.close();
        screenMenu.close();
        if (pop !== sidebarPop) sidebarPop.close();
        const ov = QQC.Overlay.overlay;
        if (!ov) return;
        const pt = anchorBtn.mapToItem(ov, 0, 0);
        const gap = Theme.spSm;
        const below = pt.y + anchorBtn.height + Theme.spXs;
        // Filtered results may have left the catalogue short on the previous visit.
        const h = pop === elemPop ? elemPop.maxHeight : pop.height;
        const above = pt.y - Theme.spXs - h;
        const target = below + h + gap > ov.height && above >= gap ? above : below;
        pop.x = Math.max(gap, Math.min(ov.width - pop.width - gap, pt.x)) - pt.x;
        pop.y = Math.max(gap, Math.min(ov.height - h - gap, target)) - pt.y;
        pop.open();
    }

    function _togglePopup(pop: QQC.Popup, anchorBtn: Item) : void {
        if (pop.visible) { pop.close(); return; }
        if (pop === elemPop) {
            elemPop.dropX = -1;
            elemPop.dropY = -1;
        }
        root._showPopup(pop, anchorBtn);
    }

    RowLayout {
        id: barRow
        anchors.fill: parent
        anchors.leftMargin: root.compactBar ? Theme.spMd : Theme.spLg
        anchors.rightMargin: anchors.leftMargin
        spacing: Theme.spSm

        // The current screen is the entry point to its settings and to
        // workspace-wide actions. Custom names are editable in place.
        TopBarBtn {
            id: screenBtn
            objectName: "ws-btn-screen"
            Layout.preferredWidth: iconOnly ? implicitWidth : Math.min(implicitWidth, Theme.px(root.compactBar ? 106 : 225))
            Layout.minimumWidth: Theme.px(iconOnly ? 32 : 82)
            Layout.fillWidth: !iconOnly
            Layout.maximumWidth: Math.max(Layout.minimumWidth, Layout.preferredWidth)
            compact: true
            dropdown: true
            iconOnly: root.custom || root.width < Theme.px(295)
            iconName: iconOnly ? "settings" : (root.compactBar ? "" : (root.page && root.page.icon || "layout"))
            label: root.title
            active: screenMenu.visible || sidebarPop.visible
            onClicked: screenMenu.popup(screenBtn, 0, screenBtn.height + Theme.spXs)
        }
        DesktopField {
            id: nameField
            objectName: "ws-screen-title"
            visible: root.custom && root.width >= Theme.px(295)
            Layout.preferredWidth: Theme.px(root.compactBar ? 106 : 195)
            Layout.minimumWidth: Theme.px(68)
            // Let the name shrink before Save can be pushed out of view.
            Layout.fillWidth: true
            Layout.maximumWidth: Layout.preferredWidth
            implicitHeight: screenBtn.implicitHeight
            text: root.custom ? root.page.title : ""
            placeholderText: I18n.t("ws.screen.name")
            Accessible.name: placeholderText
            selectByMouse: true
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwHeading
            background: FieldFrame {}
            onTextChanged: if (!activeFocus) cursorPosition = 0
            onActiveFocusChanged: if (!activeFocus) cursorPosition = 0
            onTextEdited: if (visible && root.custom) Workspace.updateCustomPage(root.activeCustomPageId, { title: text })
            onAccepted: screenBtn.focusButton()
            Keys.onEscapePressed: event => { event.accepted = true; screenBtn.focusButton(); }
        }
        TopBarBtn {
            id: elemBtn
            objectName: "ws-btn-elements"
            iconName: "plus"
            label: I18n.t("ws.studio.add")
            tip: I18n.t("ws.addWidget")
            iconOnly: root.compactBar
            active: elemPop.visible
            onClicked: root._togglePopup(elemPop, elemBtn)
        }
        Item { Layout.fillWidth: true }
        Text {
            visible: !root.compactBar && (Workspace.fileBusy || (Workspace.dirty && root.width >= Theme.px(760)))
            Layout.maximumWidth: Theme.px(170)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            text: I18n.t(Workspace.fileBusy ? "ws.file.busy" : "ws.look.unsaved")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }

        Repeater {
            model: ["undo", "redo"]
            delegate: Item {
                id: historyButton
                required property string modelData
                readonly property bool undo: modelData === "undo"
                objectName: "ws-history-" + modelData
                visible: !root.historyInMenu
                implicitWidth: Theme.px(30)
                implicitHeight: Theme.px(32)
                enabled: undo ? Workspace.canUndo : Workspace.canRedo
                opacity: enabled ? 1 : 0.4
                Icon {
                    anchors.centerIn: parent
                    name: "undo"
                    transform: Scale { origin.x: Theme.iconSize / 2; xScale: historyButton.undo ? 1 : -1 }
                    size: Theme.iconSize
                    color: historyArea.hovered ? Theme.accent : Theme.textMuted
                }
                ClickArea {
                    id: historyArea
                    label: I18n.t(historyButton.undo ? "undo.action" : "undo.redoAction")
                    showTip: historyButton.enabled && !root.menuVisible
                    shortcutId: historyButton.modelData
                    onActivated: historyButton.undo ? Workspace.undoLayout() : Workspace.redoLayout()
                }
            }
        }

        Rectangle {
            visible: Workspace.dirty && root.width < Theme.px(760)
            Layout.preferredWidth: Theme.px(6)
            Layout.preferredHeight: width
            radius: width / 2
            color: Theme.accent
        }

        TopBarBtn {
            objectName: "ws-banner-cancel"
            iconOnly: root.compactBar
            iconName: "close"
            compact: true
            label: I18n.t("common.cancel")
            tip: I18n.t("common.cancel") + " · Esc"
            onClicked: root.cancelRequested()
        }
        TopBarBtn {
            objectName: "ws-banner-save"
            iconOnly: root.width < Theme.px(395)
            enabled: !Workspace.fileBusy
            iconName: "check"
            label: I18n.t("common.save")
            accent: true
            onClicked: Workspace.saveDraft()
        }
    }

    // ── 1. + Elements Catalog Popover ──
    StudioElementsPopover {
        id: elemPop
        parent: elemBtn
        hint: root.onCanvasScreen ? "" : root.builtinKey ? I18n.t("ws.studio.first").arg(root.title) : I18n.t("ws.studio.firstBlank")
        onElementPicked: (elType, dx, dy) => root.elementPicked(elType, dx, dy)
    }

    // One menu for the current screen, the navigation panel and the style.
    // The full sets of switches live in the inspector, not in two editors.
    component MenuAction: AppMenuItem {
        height: visible ? implicitHeight : 0
    }

    AppMenu {
        id: screenMenu
        objectName: "ws-pop-screen"
        modal: true
        dim: false
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
        readonly property string section: WP.sectionForCanvas(root.builtinKey)
        readonly property bool canConfigure: !root.onCanvasScreen && (section === "today" || section === "tasks")

        MenuAction {
            objectName: "ws-menu-undo"
            visible: root.historyInMenu
            enabled: Workspace.canUndo
            glyph: "↶"
            text: I18n.t("undo.action")
            shortcutId: "undo"
            onTriggered: Workspace.undoLayout()
        }
        MenuAction {
            objectName: "ws-menu-redo"
            glyph: "↷"
            visible: root.historyInMenu
            enabled: Workspace.canRedo
            text: I18n.t("undo.redoAction")
            shortcutId: "redo"
            onTriggered: Workspace.redoLayout()
        }
        AppMenuSeparator { visible: root.historyInMenu }
        MenuAction {
            objectName: "ws-screen-configure"
            visible: screenMenu.canConfigure || root.custom
            text: I18n.t(root.custom ? "ws.studio.page" : screenMenu.section === "today" ? "ws.studio.today" : "ws.studio.fields")
            onTriggered: {
                const target = root.custom ? "sidebar:page:" + root.activeCustomPageId
                    : screenMenu.section === "today" ? "today:layout" : "tasks:" + AppController.currentView;
                Workspace.selectTarget(target);
            }
        }
        MenuAction {
            objectName: "ws-screen-mode"
            visible: !!root.builtinKey
            text: I18n.t(root.onCanvasScreen ? "ws.original" : "ws.studio.view")
            onTriggered: Workspace.setBuiltinCanvas(root.builtinKey, !root.onCanvasScreen)
        }
        MenuAction {
            objectName: "ws-btn-snap"
            visible: root.onCanvasScreen
            marked: Workspace.snapEnabled
            text: I18n.t(Workspace.snapEnabled ? "ws.menu.snapDisable" : "ws.menu.snapEnable")
            onTriggered: Workspace.setSnapEnabled(!Workspace.snapEnabled)
        }
        MenuAction {
            objectName: "ws-screen-copy"
            visible: root.custom
            text: I18n.t("ws.studio.copy")
            onTriggered: {
                const copy = Workspace.duplicateCustomPage(root.activeCustomPageId);
                if (copy) root.customPageSelected(copy);
            }
        }
        MenuAction {
            objectName: "ws-add-page"
            glyph: "+"
            text: I18n.t("ws.studio.new")
            onTriggered: {
                root.customPageCreated(Workspace.addCustomPage("", "columns", ""));
                if (nameField.visible) { nameField.forceActiveFocus(); nameField.selectAll(); }
            }
        }
        AppMenuSeparator {}
        MenuAction {
            objectName: "ws-btn-sidebar"
            text: I18n.t("ws.studio.sidebar")
            onTriggered: Qt.callLater(root._openSidebar)
        }
        MenuAction {
            objectName: "ws-btn-look"
            text: I18n.t("ws.bar.lookPresets")
            onTriggered: Workspace.selectTarget("look")
        }
        AppMenuSeparator { visible: root.custom || (root.onCanvasScreen && root.page && root.page.widgets.length > 0) }
        MenuAction {
            objectName: "ws-screen-clear"
            visible: root.onCanvasScreen && !!root.page && root.page.widgets.length > 0
            danger: true
            text: I18n.t("ws.screen.clear")
            onTriggered: Workspace.clearPageWidgets(root.effectiveCanvasId)
        }
        MenuAction {
            objectName: "ws-screen-remove"
            visible: root.custom
            danger: true
            text: I18n.t("ws.studio.remove")
            onTriggered: Workspace.deleteCustomPage(root.activeCustomPageId)
        }
    }

    QQC.Popup {
        id: sidebarPop
        objectName: "ws-pop-sidebar"
        parent: screenBtn
        focus: true
        modal: true
        dim: false
        margins: Theme.spSm
        width: Math.min(Theme.px(350), QQC.Overlay.overlay ? QQC.Overlay.overlay.width - 2 * Theme.spSm : Theme.px(350))
        height: Math.min(Theme.px(540), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(540))
        padding: Theme.spLg
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside
        onOpened: {
            if (sidebarList.contentItem) sidebarList.contentItem.contentY = 0;
            (Workspace.sidebarRight ? sideRight : sideLeft).forceActiveFocus();
        }
        PopupArrival { popup: sidebarPop; dialog: false }
        background: Rectangle { radius: Theme.radiusXl; color: Theme.panel; border.width: 1; border.color: Theme.borderStrong }

        contentItem: QQC.ScrollView {
            id: sidebarList
            objectName: "ws-sidebar-content"
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            ColumnLayout {
                width: sidebarPop.width - 2 * Theme.spLg - Theme.spXs
                spacing: Theme.spMd

                Text { textFormat: Text.PlainText; text: I18n.t("ws.sidebar.position"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    PillButton { id: sideLeft; Layout.fillWidth: true; small: true; selected: !Workspace.sidebarRight; Accessible.checkable: true; Accessible.checked: selected; text: I18n.t("ws.sidebar.left"); onClicked: Workspace.setShell("sidebarPosition", "left") }
                    PillButton { id: sideRight; Layout.fillWidth: true; small: true; selected: Workspace.sidebarRight; Accessible.checkable: true; Accessible.checked: selected; text: I18n.t("ws.sidebar.right"); onClicked: Workspace.setShell("sidebarPosition", "right") }
                }

                Text { textFormat: Text.PlainText; text: I18n.t("ws.sidebar.sections"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                Repeater {
                    // Keep the text editor and its selection alive while typing.
                    model: Workspace.sidebarSections.length
                    delegate: ColumnLayout {
                        id: secRow
                        required property int index
                        readonly property var modelData: Workspace.sidebarSections[secRow.index] || ({})
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.sec." + secRow.modelData.id); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm; font.weight: Theme.fwTitle }
                            PillButton { small: true; enabled: secRow.index > 0; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveSection(secRow.modelData.id, -1) }
                            PillButton { small: true; enabled: secRow.index + 1 < Workspace.sidebarSections.length; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveSection(secRow.modelData.id, 1) }
                            AppSwitch { Accessible.name: I18n.t("ws.sec." + secRow.modelData.id); checked: !!secRow.modelData.visible; onToggled: Workspace.toggleSection(secRow.modelData.id) }
                        }
                        DesktopField {
                            objectName: "ws-rename-" + secRow.modelData.id
                            Accessible.name: I18n.t("ws.sec." + secRow.modelData.id)
                            Layout.fillWidth: true; implicitHeight: Theme.px(26)
                            placeholderText: I18n.t("ws.sec.renamePh")
                            text: secRow.modelData.label || ""
                            color: Theme.text; placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi; font.pixelSize: Theme.fsXs
                            background: FieldFrame {}
                            onTextEdited: Workspace.renameSection(secRow.modelData.id, text, undefined)
                        }
                    }
                }

                Text { visible: Workspace.customPages.length > 0; textFormat: Text.PlainText; text: I18n.t("ws.sidebar.customPages"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                Repeater {
                    model: Workspace.customPages
                    delegate: RowLayout {
                        id: cpRow
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        PillButton {
                            Layout.fillWidth: true; small: true
                            selected: root.activeCustomPageId === cpRow.modelData.id
                            Accessible.checkable: true
                            Accessible.checked: selected
                            text: cpRow.modelData.title
                            onClicked: {
                                sidebarPop.close();
                                root.customPageSelected(cpRow.modelData.id);
                            }
                        }
                        PillButton { small: true; enabled: cpRow.index > 0; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveCustomPage(cpRow.modelData.id, -1) }
                        PillButton { small: true; enabled: cpRow.index + 1 < Workspace.customPages.length; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveCustomPage(cpRow.modelData.id, 1) }
                        PillButton { small: true; text: "×"; actionHint: I18n.t("common.delete"); onClicked: Workspace.deleteCustomPage(cpRow.modelData.id) }
                    }
                }

                Text { textFormat: Text.PlainText; text: I18n.t("ws.sidebar.blocks"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                Repeater {
                    model: ["newTask", "timer", "views", "waits", "pings"]
                    delegate: RowLayout {
                        id: blkRow
                        required property string modelData
                        Layout.fillWidth: true
                        Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.block." + blkRow.modelData); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                        AppSwitch { checked: !!Workspace.sidebarBlocks[blkRow.modelData]; onToggled: Workspace.toggleSidebarBlock(blkRow.modelData) }
                    }
                }
            }
        }
    }

    component LookTitle: Text {
        Layout.fillWidth: true
        Layout.topMargin: Theme.spSm
        textFormat: Text.PlainText
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Theme.fwHeading
    }

    component LookFold: Rectangle {
        id: fold
        required property string title
        property bool expanded: false
        Layout.fillWidth: true
        implicitHeight: Theme.px(34)
        color: foldAction.hovered ? Theme.panel2 : "transparent"
        radius: Theme.radiusMd
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spXs
            spacing: Theme.spSm
            Icon {
                name: fold.expanded ? "chevron-down" : "chevron-right"
                color: Theme.textDim
                size: Theme.px(14)
            }
            Text {
                Layout.fillWidth: true
                text: fold.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
        }
        ClickArea {
            id: foldAction
            label: fold.title
            showTip: false
            checkable: true
            checked: fold.expanded
            onActivated: fold.expanded = !fold.expanded
        }
    }

    component LookThemes: GridLayout {
        id: grid
        required property var themes
        Layout.fillWidth: true
        columns: 2
        columnSpacing: Theme.spSm
        rowSpacing: Theme.spSm
        Repeater {
            id: tileItems
            model: grid.themes
            delegate: FocusScope {
                id: tile
                required property int index
                required property var modelData
                objectName: "ws-theme-" + tile.modelData.id
                readonly property bool chosen: Theme.activePresetId === tile.modelData.id
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitHeight: Theme.px(56)
                Rectangle {
                    anchors.fill: parent
                    color: tile.chosen ? Theme.accentSoft : (pick.hovered ? Theme.panel3 : Theme.panel2)
                    border.width: 1
                    border.color: tile.chosen ? Theme.accent : Theme.border
                    radius: Theme.radiusMd
                }
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.spSm
                    spacing: Theme.spXs
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.radiusSm
                        color: tile.modelData.colors.bg
                        border.color: tile.modelData.colors.border
                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spSm
                            spacing: Theme.spXs
                            Rectangle {
                                color: tile.modelData.colors.accent
                                width: Theme.px(14); height: Theme.px(5); radius: 2
                            }
                            Rectangle {
                                color: tile.modelData.colors.text
                                width: Theme.px(29); height: Theme.px(5); radius: 2
                            }
                        }
                        Icon {
                            visible: tile.chosen
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.spXs
                            anchors.verticalCenter: parent.verticalCenter
                            name: "check"
                            color: tile.modelData.colors.text
                            size: Theme.px(14)
                        }
                    }
                    Text {
                        id: presetName
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        text: tile.modelData.name
                        color: tile.chosen ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        font.weight: tile.chosen ? Theme.fwHeading : Theme.fwBody
                    }
                }
                ClickArea {
                    id: pick
                    focus: true
                    label: presetName.text
                    showTip: presetName.truncated
                    role: Accessible.RadioButton
                    checkable: true
                    checked: tile.chosen
                    activeFocusOnTab: tile.chosen || (tile.index === 0 && !grid.themes.some(t => t.id === Theme.activePresetId))
                    Keys.onPressed: event => {
                        let next = tile.index;
                        switch (event.key) {
                        case Qt.Key_Left: --next; break;
                        case Qt.Key_Right: ++next; break;
                        case Qt.Key_Up: next -= grid.columns; break;
                        case Qt.Key_Down: next += grid.columns; break;
                        case Qt.Key_Home: next = 0; break;
                        case Qt.Key_End: next = tileItems.count-1; break;
                        default: return;
                        }
                        event.accepted = true;
                        const item = tileItems.itemAt(next);
                        if (!item) return;
                        const theme = grid.themes[next];
                        Workspace.previewTheme(theme.id, theme.base);
                        item.forceActiveFocus(Qt.TabFocusReason);
                    }
                    onActivated: Workspace.previewTheme(tile.modelData.id, tile.modelData.base)
                }
            }
        }
    }

    component LookOptions: RowLayout {
        id: options
        required property string setting
        required property string labelKey
        required property var values
        Layout.fillWidth: true
        spacing: Theme.spXs
        Repeater {
            model: options.values
            delegate: PillButton {
                id: choice
                required property string modelData
                objectName: "ws-look-" + options.setting + "-" + choice.modelData
                Layout.fillWidth: true
                small: true
                selected: Workspace.shell[options.setting] === choice.modelData
                Accessible.checkable: true
                Accessible.checked: selected
                text: I18n.t(options.labelKey + "." + choice.modelData)
                onClicked: Workspace.setShell(options.setting, choice.modelData)
            }
        }
    }

    // Created on demand by the same dock as the element inspector.
    readonly property Component lookPanel: Component {
        ColumnLayout {
            id: look
            objectName: "ws-look-panel"
            spacing: Theme.spMd
            readonly property var featured: Presets.PRESETS
            readonly property var extraThemes: Theme.customThemes.map(t => Presets.resolve(t.id, Theme.customThemes, t.base))

            LookTitle { text: I18n.t("settings.appearance.theme") }
            LookThemes { themes: look.featured }

            LookTitle { text: I18n.t("ws.look.corners") }
            LookOptions {
                setting: "cornerStyle"
                labelKey: "ws.look.corners"
                values: ["sharp", "normal", "soft"]
            }

            LookTitle { text: I18n.t("ws.look.surfaces") }
            LookOptions {
                setting: "surfaceStyle"
                labelKey: "ws.look.surfaces"
                values: ["filled", "outlined", "minimal"]
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; Layout.topMargin: Theme.spSm; color: Theme.border }

            LookFold {
                id: other
                objectName: "ws-look-other"
                title: I18n.t("ws.look.other")
            }
            ColumnLayout {
                visible: other.expanded
                Layout.fillWidth: true
                spacing: Theme.spMd
                LookThemes { themes: look.extraThemes }
                PillButton {
                    Layout.fillWidth: true
                    small: true
                    text: I18n.t("ws.look.openColors")
                    onClicked: {
                        Workspace.clearSelection();
                        root.openAppearanceSettingsRequested();
                    }
                }
                Text { textFormat: Text.PlainText; text: I18n.t("ws.look.background"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    PillButton { small: true; enabled: !Workspace.fileBusy; text: I18n.t("ws.look.pickImage"); onClicked: bgFileDialog.choose() }
                    PillButton { visible: Workspace.hasBackground; small: true; text: I18n.t("ws.look.clearImage"); onClicked: Workspace.clearBackground() }
                }
                RowLayout {
                    visible: Workspace.hasBackground
                    Layout.fillWidth: true
                    Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.look.blur"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                    AppSwitch { checked: Workspace.bgBlur; onToggled: Workspace.setShell("bgBlur", !Workspace.bgBlur) }
                }
                ColumnLayout {
                    visible: Workspace.hasBackground
                    Layout.fillWidth: true; spacing: Theme.sp2xs
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.look.opacity") + ": " + Math.round(Workspace.bgOpacity * 100) + "%"; color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    QQC.Slider { Layout.fillWidth: true; from: 0.05; to: 1.0; stepSize: 0.05; value: Workspace.bgOpacity; onMoved: Workspace.setShell("bgOpacity", Math.round(value * 100) / 100) }
                }
                ColumnLayout {
                    visible: Workspace.hasBackground
                    Layout.fillWidth: true; spacing: Theme.sp2xs
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.look.dim") + ": " + Math.round(Workspace.bgDim * 100) + "%"; color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    QQC.Slider { Layout.fillWidth: true; from: 0.0; to: 0.85; stepSize: 0.05; value: Workspace.bgDim; onMoved: Workspace.setShell("bgDim", Math.round(value * 100) / 100) }
                }
            }

            LookFold {
                id: layouts
                objectName: "ws-look-layouts"
                title: I18n.t("ws.tab.presets")
            }
            ColumnLayout {
                visible: layouts.expanded
                Layout.fillWidth: true
                spacing: Theme.spSm
                Repeater {
                    model: WP.PRESETS
                    delegate: Rectangle {
                        id: pCard
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: pCol.implicitHeight + 2 * Theme.spSm
                        radius: Theme.radiusMd; color: pCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard; border.width: 1; border.color: Theme.border
                        ColumnLayout {
                            id: pCol
                            anchors.fill: parent; anchors.margins: Theme.spSm; spacing: Theme.sp2xs
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t(pCard.modelData.titleKey); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm; font.weight: Theme.fwTitle }
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.WordWrap; text: I18n.t(pCard.modelData.descKey); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        }
                        ClickArea {
                            id: pCA
                            label: I18n.t(pCard.modelData.titleKey)
                            showTip: false
                            onActivated: {
                                const id = Workspace.applyPreset(pCard.modelData.id);
                                if (id) root.customPageCreated(id);
                            }
                        }
                    }
                }
            }

            LookFold {
                id: transfer
                objectName: "ws-look-transfer"
                title: I18n.t("ws.look.transfer")
            }
            ColumnLayout {
                visible: transfer.expanded
                Layout.fillWidth: true
                spacing: Theme.spSm
                Text {
                    Layout.fillWidth: true
                    text: I18n.t("ws.file.hint")
                    color: Theme.textMuted
                    wrapMode: Text.Wrap
                    font.pixelSize: Theme.fsXs
                }
                PillButton {
                    objectName: "studio-save-layout"
                    Layout.fillWidth: true
                    small: true
                    enabled: !Workspace.fileBusy
                    text: I18n.t("ws.file.save")
                    onClicked: saveLayout.choose()
                }
                PillButton {
                    objectName: "studio-open-layout"
                    Layout.fillWidth: true
                    small: true
                    enabled: !Workspace.fileBusy
                    text: I18n.t("ws.file.open")
                    onClicked: openLayout.choose()
                }
                PillButton {
                    Layout.fillWidth: true
                    small: true
                    text: I18n.t("ws.exportJson")
                    onClicked: {
                        AppController.copyToClipboard(Workspace.exportJsonString());
                        AppController.showToast(I18n.t("ws.exportCopied"));
                    }
                }
                DesktopField {
                    id: importBox
                    objectName: "ws-look-import"
                    Layout.fillWidth: true
                    implicitHeight: Theme.px(32)
                    placeholderText: I18n.t("ws.importPh")
                    Accessible.name: placeholderText
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsXs
                    background: FieldFrame {}
                    onTextChanged: importError.visible = false
                }
                Text {
                    id: importError
                    Layout.fillWidth: true
                    visible: false
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: I18n.t("ws.importErr")
                    color: Theme.danger
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
                PillButton {
                    Layout.fillWidth: true
                    small: true
                    enabled: !Workspace.fileBusy && importBox.text.trim().length > 0
                    text: I18n.t("ws.importJson")
                    onClicked: {
                        if (Workspace.importJsonString(importBox.text)) importBox.clear();
                        else importError.visible = true;
                    }
                }
            }
        }
    }
}
