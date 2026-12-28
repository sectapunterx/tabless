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

    implicitHeight: Math.max(Theme.px(54), barRow.implicitHeight + 2 * Theme.spSm)
    color: Theme.panel
    z: 95
    // Keep Save and Cancel reachable when the canvas shrinks.
    readonly property bool compactBar: width < Theme.px(root.onCanvasScreen ? 1030 : 920)

    component TopBarBtn: Rectangle {
        id: tb
        property string iconName: ""
        property string label: ""
        property bool active: false
        property bool accent: false
        property bool compact: false
        property string tip: ""
        signal clicked()

        readonly property bool iconOnly: root.compactBar && tb.iconName.length > 0
            && (root.width < Theme.px(580) || (!tb.accent && tb !== lookBtn && tb.iconName !== "close"))

        implicitHeight: Theme.px(36)
        implicitWidth: tb.iconOnly ? Theme.px(28) : tbRow.implicitWidth + (tb.compact ? Theme.spMd : Theme.spLg)
        radius: Theme.radiusMd
        color: tb.accent ? Theme.accent
             : (tb.active ? Theme.accentSoft
             : (tbCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard))
        border.width: 1
        border.color: tb.accent ? Theme.accent
                    : (tb.active ? Theme.accent : (tbCA.hovered ? Theme.borderStrong : Theme.border))
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        Behavior on border.color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }

        RowLayout {
            id: tbRow
            anchors.centerIn: parent
            spacing: Theme.spXs
            Icon {
                visible: tb.iconName.length > 0
                name: tb.iconName
                size: Theme.iconSize
                color: tb.accent ? Theme.bg : (tb.active ? Theme.accentStrong : Theme.textMuted)
            }
            Text {
                visible: tb.label.length > 0 && !tb.iconOnly
                textFormat: Text.PlainText
                text: tb.label
                color: tb.accent ? Theme.bg : (tb.active ? Theme.accentStrong : Theme.text)
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: (tb.accent || tb.active) ? Theme.fwTitle : Theme.fwBody
            }
        }
        ClickArea {
            id: tbCA
            label: tb.label
            tip: tb.tip
            showTip: tb.iconOnly || tb.tip.length > 0
            onActivated: tb.clicked()
        }
    }

    Rectangle {
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        height: 1
        color: Theme.borderStrong
    }

    FileDialog {
        id: bgFileDialog
        fileMode: FileDialog.OpenFile
        nameFilters: [I18n.t("ws.file.images") + " (*.png *.jpg *.jpeg *.webp *.bmp)"]
        onAccepted: Workspace.processFile("background",selectedFile)
    }
    FileDialog {
        id: saveLayout
        fileMode: FileDialog.SaveFile
        defaultSuffix: "tabless-layout"
        nameFilters: ["Tabless (*.tabless-layout)"]
        onAccepted: Workspace.processFile("save",selectedFile)
    }
    FileDialog {
        id: openLayout
        fileMode: FileDialog.OpenFile
        nameFilters: ["Tabless (*.tabless-layout)"]
        onAccepted: Workspace.processFile("open",selectedFile)
    }

    readonly property var _selWidget: root.onCanvasScreen
        ? Workspace.selectedWidget(root.effectiveCanvasId)
        : null

    function openElementsAt(dropX: real, dropY: real) : void {
        elemPop.dropX = dropX;
        elemPop.dropY = dropY;
        root._showPopup(elemPop, elemBtn);
    }

    // Parent to the actual toggle. The overlay spans the entire window,
    // so "outside parent" would never match a press on the canvas.
    function _showPopup(pop: QQC.Popup, anchorBtn: Item) : void {
        if (pop !== elemPop) elemPop.close();
        if (pop !== screenPop) screenPop.close();
        if (pop !== sidebarPop) sidebarPop.close();
        const ov = QQC.Overlay.overlay;
        if (!ov) return;
        const pt = anchorBtn.mapToItem(ov, 0, 0);
        const gap = Theme.spSm;
        const below = pt.y + anchorBtn.height + Theme.spXs;
        const above = pt.y - Theme.spXs - pop.height;
        const target = below + pop.height + gap > ov.height && above >= gap ? above : below;
        pop.x = Math.max(gap, Math.min(ov.width - pop.width - gap, pt.x)) - pt.x;
        pop.y = Math.max(gap, Math.min(ov.height - pop.height - gap, target)) - pt.y;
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
        anchors.leftMargin: Theme.spLg
        anchors.rightMargin: Theme.spLg
        spacing: Theme.spSm

        TopBarBtn {
            id: elemBtn
            objectName: "ws-btn-elements"
            iconName: "plus"
            label: I18n.t("ws.bar.elements")
            accent: root.onCanvasScreen
            tip: root.builtinKey.length && !root.onCanvasScreen ? I18n.t("ws.replaceHint") : ""
            onClicked: root._togglePopup(elemPop, elemBtn)
        }
        TopBarBtn {
            id: screenBtn
            objectName: "ws-btn-screen"
            iconName: "layout"
            label: I18n.t("ws.tab.screen")
            active: screenPop.opened
            onClicked: root._togglePopup(screenPop, screenBtn)
        }
        TopBarBtn {
            id: sidebarBtn
            objectName: "ws-btn-sidebar"
            iconName: "sidebar"
            label: I18n.t("ws.tab.sidebar")
            active: sidebarPop.opened
            onClicked: root._togglePopup(sidebarPop, sidebarBtn)
        }
        TopBarBtn {
            id: lookBtn
            objectName: "ws-btn-look"
            iconName: "sun"
            label: I18n.t("ws.bar.lookPresets")
            active: Workspace.selectedTarget === "look"
            onClicked: Workspace.selectTarget(lookBtn.active ? "" : "look")
        }

        TopBarBtn {
            id: modeBtn
            objectName: "ws-screen-mode"
            visible: root.builtinKey.length > 0
            iconName: root.onCanvasScreen ? "undo" : "columns"
            label: I18n.t(root.onCanvasScreen ? "ws.original" : "ws.replace")
            tip: I18n.t(root.onCanvasScreen ? "ws.originalHint" : "ws.replaceHint")
            accent: !root.onCanvasScreen
            onClicked: Workspace.setBuiltinCanvas(root.builtinKey, !root.onCanvasScreen)
        }

        // Magnetic smart-guide snap toggle on free canvas
        TopBarBtn {
            id: snapBtn
            objectName: "ws-btn-snap"
            visible: root.onCanvasScreen
            iconName: "expand"
            compact: true
            label: Workspace.snapEnabled ? I18n.t("ws.bar.snapOn") : I18n.t("ws.bar.snapOff")
            tip: I18n.t("ws.bar.snapTip")
            active: Workspace.snapEnabled
            onClicked: Workspace.setSnapEnabled(!Workspace.snapEnabled)
        }

        Repeater {
            model: ["undo", "redo"]
            delegate: Item {
                id: historyButton
                required property string modelData
                readonly property bool undo: modelData === "undo"
                objectName: "ws-history-" + modelData
                visible: root.width >= Theme.px(700)
                implicitWidth: Theme.px(26)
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
                    shortcutId: historyButton.modelData
                    onActivated: historyButton.undo ? Workspace.undoLayout() : Workspace.redoLayout()
                }
            }
        }

        // Context hint / active selection status strip (actions live on the element itself & Inspector)
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.px(32)
            radius: Theme.radiusMd
            readonly property bool inspecting: Workspace.selectedTarget.length > 0 && Workspace.selectedTarget !== "look"
            id: selectionStatus
            color: inspecting ? Theme.accentSoft : "transparent"
            border.width: inspecting ? 1 : 0
            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spSm
                anchors.rightMargin: Theme.spSm
                spacing: Theme.spXs
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    text: {
                        if (root._selWidget) {
                            return I18n.t("ws.bar.selected") + ": " + I18n.t("ws.widget." + String(root._selWidget.type)) + " • Esc";
                        }
                        if (Workspace.fileBusy) return I18n.t("ws.file.busy");
                        if (selectionStatus.inspecting) {
                            return I18n.t("ws.bar.selectedBlock") + " • Esc";
                        }
                        return Workspace.dirty ? I18n.t("ws.look.unsaved") : I18n.t("ws.look.preview");
                    }
                    color: selectionStatus.inspecting ? Theme.accentStrong : Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.weight: Workspace.selectedTarget.length > 0 ? Theme.fwTitle : Theme.fwBody
                }
            }
        }

        Rectangle {
            visible: Workspace.dirty
            Layout.preferredWidth: 8; Layout.preferredHeight: 8; radius: 4
            color: Theme.accent
        }

        TopBarBtn {
            objectName: "ws-banner-cancel"
            iconName: "close"
            compact: true
            label: I18n.t("common.cancel")
            tip: I18n.t("common.cancel") + " · Esc"
            onClicked: root.cancelRequested()
        }
        TopBarBtn {
            objectName: "ws-banner-save"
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
        onElementPicked: (elType, dx, dy) => root.elementPicked(elType, dx, dy)
    }

    // ── 2. Screen Settings Popover ──
    QQC.Popup {
        id: screenPop
        objectName: "ws-pop-screen"
        parent: screenBtn
        focus: true
        margins: Theme.spSm
        width: Math.min(Theme.px(360), QQC.Overlay.overlay ? QQC.Overlay.overlay.width - 2 * Theme.spSm : Theme.px(360))
        height: Math.min(Theme.px(540), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(540))
        padding: Theme.spLg
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent
        PopupArrival { popup: screenPop; dialog: false }
        background: Rectangle { radius: Theme.radiusXl; color: Theme.panel; border.width: 1; border.color: Theme.borderStrong }

        contentItem: QQC.ScrollView {
            objectName: "ws-screen-content"
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            ColumnLayout {
                id: scrCol
                width: screenPop.width - 2 * Theme.spLg - Theme.spXs
                spacing: Theme.spMd
                readonly property var activeCustom: root.activeCustomPageId.length > 0 ? Workspace.customPageById(root.activeCustomPageId) : null
                readonly property bool onTodayCanvas: !activeCustom && AppController.currentView === "today" && Workspace.todayCanvasMode
                readonly property bool onToday: !activeCustom && AppController.currentView === "today"
                readonly property bool onTasks: !activeCustom && (AppController.currentView === "board" || AppController.currentView === "list")

                RowLayout {
                    visible: root.builtinKey.length > 0
                    Layout.fillWidth: true
                    PillButton {
                        Layout.fillWidth: true
                        text: modeBtn.label
                        onClicked: { modeBtn.clicked(); screenPop.close(); }
                    }
                    PillButton {
                        visible: root.onCanvasScreen
                        text: I18n.t("ws.screen.clear")
                        onClicked: { Workspace.clearPageWidgets(root.effectiveCanvasId); screenPop.close(); }
                    }
                }

                // Custom screen controls
                ColumnLayout {
                    visible: !!scrCol.activeCustom
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.screen.name"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        DesktopField {
                            id: customTitleField
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            text: scrCol.activeCustom ? scrCol.activeCustom.title : ""
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: {
                                if (root.activeCustomPageId.length > 0)
                                    Workspace.updateCustomPage(root.activeCustomPageId, { title: text });
                            }
                        }
                        PillButton { small: true; text: I18n.t("ws.insp.dupShort"); onClicked: { const dup = Workspace.duplicateCustomPage(root.activeCustomPageId); if (dup.length) root.customPageSelected(dup); screenPop.close(); } }
                        PillButton { small: true; text: I18n.t("ws.screen.clear"); onClicked: Workspace.clearPageWidgets(root.activeCustomPageId) }
                        PillButton { small: true; text: I18n.t("common.delete"); onClicked: Workspace.deleteCustomPage(root.activeCustomPageId) }
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: WP.ICONS
                            delegate: Rectangle {
                                id: icBox
                                required property string modelData
                                readonly property bool sel: !!(scrCol.activeCustom && scrCol.activeCustom.icon === icBox.modelData)
                                width: Theme.px(26); height: Theme.px(26)
                                radius: Theme.radiusSm
                                color: icBox.sel ? Theme.accentSoft : (icCA.hovered ? Theme.surfaceCardHover : "transparent")
                                border.width: icBox.sel ? 1 : 0; border.color: Theme.accent
                                Icon { anchors.centerIn: parent; name: icBox.modelData; size: Theme.iconSize; color: icBox.sel ? Theme.accentStrong : Theme.textMuted }
                                ClickArea { id: icCA; label: icBox.modelData; onActivated: Workspace.updateCustomPage(root.activeCustomPageId, { icon: icBox.modelData }) }
                            }
                        }
                    }
                }

                // Today Classic controls
                ColumnLayout {
                    visible: scrCol.onToday && !scrCol.onTodayCanvas
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.today.layout"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: [
                                { id: "split", label: I18n.t("ws.today.layout.split") },
                                { id: "splitReversed", label: I18n.t("ws.today.layout.reversed") },
                                { id: "single", label: I18n.t("ws.today.layout.single") }
                            ]
                            delegate: PillButton {
                                id: layB
                                required property var modelData
                                Layout.fillWidth: true; small: true
                                primary: Workspace.todayLayout === layB.modelData.id
                                solid: primary && Style.fills
                                text: layB.modelData.label
                                onClicked: Workspace.setTodayLayout(layB.modelData.id)
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.today.showTimeline"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                        AppSwitch { checked: Workspace.todayShowTimeline; onToggled: Workspace.setTodayShowTimeline(!Workspace.todayShowTimeline) }
                    }
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.today.widgets"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    Repeater {
                        model: Workspace.todayWidgets
                        delegate: RowLayout {
                            id: twRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.today.w." + twRow.modelData.id); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                            PillButton { small: true; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveTodayWidget(twRow.modelData.id, -1) }
                            PillButton { small: true; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveTodayWidget(twRow.modelData.id, 1) }
                            AppSwitch { checked: !!twRow.modelData.visible; onToggled: Workspace.toggleTodayWidget(twRow.modelData.id) }
                        }
                    }
                }

                // Tasks controls
                ColumnLayout {
                    visible: scrCol.onTasks && !root.onCanvasScreen
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    RowLayout {
                        Layout.fillWidth: true
                        Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.tasks.presetsBar"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                        AppSwitch { checked: Workspace.tasksShowPresets; onToggled: Workspace.setTasksShowPresets(!Workspace.tasksShowPresets) }
                    }
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.tasks.cardFields"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    Repeater {
                        model: WP.CARD_FIELD_KEYS
                        delegate: RowLayout {
                            id: cfRow
                            required property string modelData
                            Layout.fillWidth: true
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.cardField." + cfRow.modelData); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                            AppSwitch { checked: Workspace.cardField(cfRow.modelData); onToggled: Workspace.toggleCardField(cfRow.modelData) }
                        }
                    }
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.tasks.listCols"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    Repeater {
                        model: WP.LIST_COL_KEYS
                        delegate: RowLayout {
                            id: lcRow
                            required property string modelData
                            Layout.fillWidth: true
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.listCol." + lcRow.modelData); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                            AppSwitch { checked: Workspace.listCol(lcRow.modelData); onToggled: Workspace.toggleListCol(lcRow.modelData) }
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }
                PillButton {
                    Layout.fillWidth: true
                    text: "+ " + I18n.t("ws.newScreenEmpty")
                    onClicked: {
                        root.customPageCreated(Workspace.addCustomPage("", "columns", ""));
                        screenPop.close();
                    }
                }
            }
        }
    }

    QQC.Popup {
        id: sidebarPop
        objectName: "ws-pop-sidebar"
        parent: sidebarBtn
        focus: true
        margins: Theme.spSm
        width: Math.min(Theme.px(350), QQC.Overlay.overlay ? QQC.Overlay.overlay.width - 2 * Theme.spSm : Theme.px(350))
        height: Math.min(Theme.px(540), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(540))
        padding: Theme.spLg
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent
        PopupArrival { popup: sidebarPop; dialog: false }
        background: Rectangle { radius: Theme.radiusXl; color: Theme.panel; border.width: 1; border.color: Theme.borderStrong }

        contentItem: QQC.ScrollView {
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
                    PillButton { Layout.fillWidth: true; small: true; primary: !Workspace.sidebarRight; solid: !Workspace.sidebarRight && Style.fills; text: I18n.t("ws.sidebar.left"); onClicked: Workspace.setShell("sidebarPosition", "left") }
                    PillButton { Layout.fillWidth: true; small: true; primary: Workspace.sidebarRight; solid: Workspace.sidebarRight && Style.fills; text: I18n.t("ws.sidebar.right"); onClicked: Workspace.setShell("sidebarPosition", "right") }
                }

                Text { textFormat: Text.PlainText; text: I18n.t("ws.sidebar.sections"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                Repeater {
                    model: Workspace.sidebarSections
                    delegate: ColumnLayout {
                        id: secRow
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.sec." + secRow.modelData.id); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm; font.weight: Theme.fwTitle }
                            PillButton { small: true; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveSection(secRow.modelData.id, -1) }
                            PillButton { small: true; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveSection(secRow.modelData.id, 1) }
                            AppSwitch { checked: !!secRow.modelData.visible; onToggled: Workspace.toggleSection(secRow.modelData.id) }
                        }
                        DesktopField {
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

                Text { textFormat: Text.PlainText; text: I18n.t("ws.sidebar.customPages"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                Repeater {
                    model: Workspace.customPages
                    delegate: RowLayout {
                        id: cpRow
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        PillButton { Layout.fillWidth: true; small: true; primary: root.activeCustomPageId === cpRow.modelData.id; solid: primary && Style.fills; text: cpRow.modelData.title; onClicked: root.customPageSelected(cpRow.modelData.id) }
                        PillButton { small: true; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveCustomPage(cpRow.modelData.id, -1) }
                        PillButton { small: true; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveCustomPage(cpRow.modelData.id, 1) }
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
                primary: Workspace.shell[options.setting] === choice.modelData
                solid: primary && Style.fills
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
                    PillButton { small: true; enabled: !Workspace.fileBusy; text: I18n.t("ws.look.pickImage"); onClicked: bgFileDialog.open() }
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
                            onActivated: {
                                Workspace.applyPreset(pCard.modelData.id);
                                if (pCard.modelData.id === "dashboard" && Workspace.customPages.length > 0)
                                    root.customPageCreated(Workspace.customPages[0].id);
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
                    onClicked: saveLayout.open()
                }
                PillButton {
                    objectName: "studio-open-layout"
                    Layout.fillWidth: true
                    small: true
                    enabled: !Workspace.fileBusy
                    text: I18n.t("ws.file.open")
                    onClicked: openLayout.open()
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
