pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP
import "ThemePresets.js" as Presets

// Built-in top Studio toolbar (Dota-profile style): replaces the v1 right-hand
// drawer so the canvas stays 100% unobstructed while editing. All elements live
// under "+ Elements" -> categorized StudioElementsPopover.
Rectangle {
    id: root
    objectName: "ws-studio-bar"

    property string activeCustomPageId: ""
    readonly property string effectiveCanvasId: root.activeCustomPageId.length > 0
        ? root.activeCustomPageId
        : ((AppController.currentView === "today" && Workspace.todayCanvasMode) ? "__today__" : "")
    readonly property bool onCanvasScreen: root.effectiveCanvasId.length > 0

    signal elementPicked(string elementType, real dropX, real dropY)
    signal customPageCreated(string pageId)
    signal customPageSelected(string pageId)
    signal navigateViewRequested(string viewName)
    signal openAppearanceSettingsRequested()

    property string _importError: ""

    implicitHeight: Math.max(Theme.px(54), barRow.implicitHeight + 2 * Theme.spSm)
    color: Theme.panel
    z: 95

    component TopBarBtn: Rectangle {
        id: tb
        property string iconName: ""
        property string label: ""
        property bool active: false
        property bool accent: false
        property bool compact: false
        property string tip: ""
        signal clicked()

        QQC.ToolTip.visible: tbCA.hovered && tb.tip.length > 0
        QQC.ToolTip.delay: 500
        QQC.ToolTip.text: tb.tip

        implicitHeight: Theme.px(36)
        implicitWidth: tbRow.implicitWidth + (tb.compact ? Theme.spMd : Theme.spLg)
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
                visible: tb.label.length > 0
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
        nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp)"]
        onAccepted: {
            const res = AppController.importWorkspaceBackground(bgFileDialog.selectedFile);
            if (res && res.ok) Workspace.setBackgroundFromImport(res);
            else if (res && res.error) AppController.showToast(String(res.error));
        }
    }

    readonly property var _selWidget: root.onCanvasScreen
        ? Workspace.selectedWidget(root.effectiveCanvasId)
        : null

    function openElementsAt(dropX: real, dropY: real) : void {
        elemPop.dropX = dropX;
        elemPop.dropY = dropY;
        const ov = QQC.Overlay.overlay;
        const pt = elemBtn.mapToItem(ov, 0, elemBtn.height + Theme.spXs);
        elemPop.x = Math.max(Theme.spSm, Math.min((ov ? ov.width : 1200) - elemPop.width - Theme.spSm, pt.x));
        elemPop.y = pt.y;
        elemPop.open();
    }

    function _togglePopup(pop: QQC.Popup, anchorBtn: Item) : void {
        if (pop.opened) { pop.close(); return; }
        if (pop !== elemPop) elemPop.close();
        if (pop !== screenPop) screenPop.close();
        if (pop !== sidebarPop) sidebarPop.close();
        if (pop !== lookPop) lookPop.close();
        if (pop === elemPop) {
            elemPop.dropX = -1;
            elemPop.dropY = -1;
        }
        const ov = QQC.Overlay.overlay;
        const pt = anchorBtn.mapToItem(ov, 0, anchorBtn.height + Theme.spXs);
        pop.x = Math.max(Theme.spSm, Math.min((ov ? ov.width : 1200) - pop.width - Theme.spSm, pt.x));
        pop.y = pt.y;
        pop.open();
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
            accent: true
            onClicked: root._togglePopup(elemPop, elemBtn)
        }
        TopBarBtn {
            id: screenBtn
            objectName: "ws-btn-screen"
            iconName: "columns"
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
            active: lookPop.opened
            onClicked: root._togglePopup(lookPop, lookBtn)
        }

        // Direct in-place Classic <-> Free Canvas switch when on Today tab
        TopBarBtn {
            id: todayCanvasBtn
            objectName: "ws-btn-today-canvas"
            visible: root.activeCustomPageId.length === 0 && AppController.currentView === "today"
            iconName: "today"
            label: Workspace.todayCanvasMode ? I18n.t("ws.bar.freeCanvas") : I18n.t("ws.bar.toCanvas")
            active: Workspace.todayCanvasMode
            onClicked: Workspace.setTodayCanvasMode(!Workspace.todayCanvasMode)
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

        // Context hint / active selection status strip (actions live on the element itself & Inspector)
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.px(32)
            radius: Theme.radiusMd
            color: Workspace.selectedTarget.length > 0 ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.10) : "transparent"
            border.width: Workspace.selectedTarget.length > 0 ? 1 : 0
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
                        if (Workspace.selectedTarget.length > 0) {
                            return I18n.t("ws.bar.selectedBlock") + " • Esc";
                        }
                        return I18n.t("ws.editBanner.hint");
                    }
                    color: Workspace.selectedTarget.length > 0 ? Theme.accentStrong : Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.weight: Workspace.selectedTarget.length > 0 ? Theme.fwTitle : Theme.fwBody
                }
            }
        }

        Rectangle {
            visible: Workspace.dirty
            Layout.preferredWidth: 8; Layout.preferredHeight: 8; radius: 4
            color: Theme.signalNow
        }

        TopBarBtn {
            objectName: "ws-banner-default"
            iconName: "undo"
            compact: true
            label: I18n.t("ws.resetDefault")
            onClicked: Workspace.resetToDefault(false)
        }
        TopBarBtn {
            objectName: "ws-banner-cancel"
            iconName: "close"
            compact: true
            label: I18n.t("common.cancel")
            tip: I18n.t("common.cancel") + " · Esc"
            onClicked: Workspace.cancelDraft()
        }
        TopBarBtn {
            objectName: "ws-banner-save"
            iconName: "check"
            label: I18n.t("common.save")
            accent: true
            onClicked: Workspace.saveDraft()
        }
    }

    // ── 1. + Elements Catalog Popover ──
    StudioElementsPopover {
        id: elemPop
        parent: QQC.Overlay.overlay
        onElementPicked: (elType, dx, dy) => root.elementPicked(elType, dx, dy)
    }

    // ── 2. Screen Settings Popover ──
    QQC.Popup {
        id: screenPop
        objectName: "ws-pop-screen"
        parent: QQC.Overlay.overlay
        width: Theme.px(360)
        height: Math.min(Theme.px(540), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(540))
        padding: Theme.spLg
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent
        PopupArrival { popup: screenPop; dialog: false }
        background: Rectangle { radius: Theme.radiusXl; color: Theme.panel; border.width: 1; border.color: Theme.borderStrong }

        contentItem: QQC.ScrollView {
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

                // Today Canvas controls (when Today is switched in-place to free canvas)
                ColumnLayout {
                    visible: scrCol.onTodayCanvas
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        PillButton {
                            Layout.fillWidth: true; small: true; primary: true; solid: Style.fills
                            text: I18n.t("ws.today.backClassic")
                            onClicked: { Workspace.setTodayCanvasMode(false); screenPop.close(); }
                        }
                        PillButton {
                            small: true
                            text: I18n.t("ws.today.rebuildCanvas")
                            onClicked: Workspace.resetTodayCanvasFromClassic()
                        }
                        PillButton {
                            small: true
                            text: I18n.t("ws.screen.clear")
                            onClicked: Workspace.clearPageWidgets("__today__")
                        }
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
                        QQC.TextField {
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
                    PillButton {
                        objectName: "ws-convert-today"
                        Layout.fillWidth: true
                        primary: true
                        solid: Style.fills
                        text: I18n.t("ws.screen.convertToday")
                        onClicked: {
                            Workspace.setTodayCanvasMode(true);
                            screenPop.close();
                        }
                    }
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
                            PillButton { small: true; text: "↑"; onClicked: Workspace.moveTodayWidget(twRow.modelData.id, -1) }
                            PillButton { small: true; text: "↓"; onClicked: Workspace.moveTodayWidget(twRow.modelData.id, 1) }
                            AppSwitch { checked: !!twRow.modelData.visible; onToggled: Workspace.toggleTodayWidget(twRow.modelData.id) }
                        }
                    }
                }

                // Tasks controls
                ColumnLayout {
                    visible: scrCol.onTasks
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

                Text {
                    visible: !scrCol.activeCustom && !scrCol.onToday && !scrCol.onTasks
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: I18n.t("ws.screen.otherHint")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                // Create new custom screens
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    PillButton {
                        Layout.fillWidth: true; small: true; primary: true; solid: Style.fills
                        text: "+ " + I18n.t("ws.newScreenDash")
                        onClicked: { const pid = Workspace.addCustomPage("", "bolt", "dashboard"); root.customPageCreated(pid); screenPop.close(); }
                    }
                    PillButton {
                        Layout.fillWidth: true; small: true
                        text: "+ " + I18n.t("ws.newScreenEmpty")
                        onClicked: { const pid = Workspace.addCustomPage("", "columns", ""); root.customPageCreated(pid); screenPop.close(); }
                    }
                }
            }
        }
    }

    // ── 3. Sidebar Settings Popover ──
    QQC.Popup {
        id: sidebarPop
        objectName: "ws-pop-sidebar"
        parent: QQC.Overlay.overlay
        width: Theme.px(350)
        height: Math.min(Theme.px(540), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(540))
        padding: Theme.spLg
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent
        PopupArrival { popup: sidebarPop; dialog: false }
        background: Rectangle { radius: Theme.radiusXl; color: Theme.panel; border.width: 1; border.color: Theme.borderStrong }

        contentItem: QQC.ScrollView {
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
                            PillButton { small: true; text: "↑"; onClicked: Workspace.moveSection(secRow.modelData.id, -1) }
                            PillButton { small: true; text: "↓"; onClicked: Workspace.moveSection(secRow.modelData.id, 1) }
                            AppSwitch { checked: !!secRow.modelData.visible; onToggled: Workspace.toggleSection(secRow.modelData.id) }
                        }
                        QQC.TextField {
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
                        PillButton { small: true; text: "↑"; onClicked: Workspace.moveCustomPage(cpRow.modelData.id, -1) }
                        PillButton { small: true; text: "↓"; onClicked: Workspace.moveCustomPage(cpRow.modelData.id, 1) }
                        PillButton { small: true; text: "×"; onClicked: Workspace.deleteCustomPage(cpRow.modelData.id) }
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

    // ── 4. Look, Background Wallpaper & Presets Popover ──
    QQC.Popup {
        id: lookPop
        objectName: "ws-pop-look"
        parent: QQC.Overlay.overlay
        width: Theme.px(380)
        height: Math.min(Theme.px(580), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(580))
        padding: Theme.spLg
        closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent
        PopupArrival { popup: lookPop; dialog: false }
        background: Rectangle { radius: Theme.radiusXl; color: Theme.panel; border.width: 1; border.color: Theme.borderStrong }

        contentItem: QQC.ScrollView {
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            ColumnLayout {
                width: lookPop.width - 2 * Theme.spLg - Theme.spXs
                spacing: Theme.spMd

                Text { textFormat: Text.PlainText; text: I18n.t("ws.look.background"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    PillButton { small: true; text: I18n.t("ws.look.pickImage"); onClicked: bgFileDialog.open() }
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

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                Text { textFormat: Text.PlainText; text: I18n.t("ws.look.corners"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                RowLayout {
                    Layout.fillWidth: true; spacing: Theme.sp2xs
                    Repeater {
                        model: [{ id: "sharp", label: I18n.t("ws.look.corners.sharp") }, { id: "normal", label: I18n.t("ws.look.corners.normal") }, { id: "soft", label: I18n.t("ws.look.corners.soft") }]
                        delegate: PillButton { id: cb; required property var modelData; Layout.fillWidth: true; small: true; primary: Workspace.cornerStyle === cb.modelData.id; solid: primary && Style.fills; text: cb.modelData.label; onClicked: Workspace.setShell("cornerStyle", cb.modelData.id) }
                    }
                }

                Text { textFormat: Text.PlainText; text: I18n.t("ws.look.surfaces"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                RowLayout {
                    Layout.fillWidth: true; spacing: Theme.sp2xs
                    Repeater {
                        model: [{ id: "filled", label: I18n.t("ws.look.surfaces.filled") }, { id: "outlined", label: I18n.t("ws.look.surfaces.outlined") }, { id: "minimal", label: I18n.t("ws.look.surfaces.minimal") }]
                        delegate: PillButton { id: sb; required property var modelData; Layout.fillWidth: true; small: true; primary: Workspace.surfaceStyle === sb.modelData.id; solid: primary && Style.fills; text: sb.modelData.label; onClicked: Workspace.setShell("surfaceStyle", sb.modelData.id) }
                    }
                }

                Text { textFormat: Text.PlainText; text: I18n.t("settings.appearance.group.themes"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    Repeater {
                        model: Presets.PRESETS
                        delegate: Rectangle {
                            id: swTile
                            required property var modelData
                            readonly property bool sel: Theme.activePresetId === swTile.modelData.id
                            width: Theme.px(108); height: Theme.px(44); radius: Theme.radiusSm
                            color: swTile.modelData.colors.bg
                            border.width: swTile.sel ? 2 : 1
                            border.color: swTile.sel ? Theme.accent : (swTileCA.hovered ? Theme.borderStrong : Theme.border)
                            Behavior on border.color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                            QQC.ToolTip.visible: swTileCA.hovered
                            QQC.ToolTip.delay: 450
                            QQC.ToolTip.text: swTile.modelData.name
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: Theme.spXs
                                spacing: Theme.spXs
                                Rectangle {
                                    Layout.preferredWidth: Theme.px(12); Layout.preferredHeight: Theme.px(12)
                                    radius: Theme.px(6)
                                    color: swTile.modelData.colors.accent
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText; elide: Text.ElideRight
                                    text: swTile.modelData.name
                                    color: swTile.modelData.colors.text
                                    font.family: Theme.fontUi; font.pixelSize: Theme.fsXs; font.weight: swTile.sel ? Theme.fwTitle : Theme.fwBody
                                }
                            }
                            ClickArea {
                                id: swTileCA
                                label: swTile.modelData.name
                                onActivated: {
                                    let s = ({});
                                    try { s = JSON.parse(AppController.appSettingsJson || "{}") || ({}); } catch (e) { s = ({}); }
                                    const a = Object.assign({}, s.appearance || {});
                                    const targetBase = swTile.modelData.base === "light" ? "light" : "dark";
                                    a[targetBase === "light" ? "lightPreset" : "darkPreset"] = swTile.modelData.id;
                                    s.appearance = a;
                                    AppController.appSettingsJson = JSON.stringify(s);
                                    AppController.theme = targetBase;
                                }
                            }
                        }
                    }
                }

                PillButton { Layout.fillWidth: true; small: true; text: I18n.t("ws.look.openColors"); onClicked: { lookPop.close(); root.openAppearanceSettingsRequested(); } }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                Text { textFormat: Text.PlainText; text: I18n.t("ws.tab.presets"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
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

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                RowLayout {
                    Layout.fillWidth: true; spacing: Theme.spXs
                    PillButton { small: true; text: I18n.t("ws.exportJson"); onClicked: { AppController.copyToClipboard(Workspace.exportJsonString()); AppController.showToast(I18n.t("ws.exportCopied")); } }
                    PillButton { small: true; text: I18n.t("ws.importJson"); onClicked: { if (Workspace.importJsonString(importBox.text)) { root._importError = ""; importBox.text = ""; } else { root._importError = I18n.t("ws.importErr"); } } }
                }
                QQC.TextField {
                    id: importBox
                    Layout.fillWidth: true; implicitHeight: Theme.px(28)
                    placeholderText: I18n.t("ws.importPh")
                    color: Theme.text; placeholderTextColor: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: Theme.fsXs
                    background: FieldFrame {}
                }
                Text { visible: root._importError.length > 0; textFormat: Text.PlainText; text: root._importError; color: Theme.danger; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
            }
        }
    }
}
