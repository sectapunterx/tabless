pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// Live Workspace Studio drawer: edits the transactional draft in `Workspace`
// with immediate preview across the window. Nothing persists until the user
// presses Save; Cancel / Esc restores the previous workspace in 1 click.
Rectangle {
    id: root
    objectName: "customize-drawer"
    implicitWidth: Theme.px(360)
    width: implicitWidth

    property string activeCustomPageId: ""
    property int activeTab: 0 // 0=screen, 1=sidebar, 2=look, 3=presets
    property string _importError: ""

    signal customPageCreated(string pageId)
    signal customPageSelected(string pageId)
    signal navigateViewRequested(string viewName)
    signal openAppearanceSettingsRequested()

    color: Theme.panel
    border.width: 1
    border.color: Theme.borderStrong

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

    // Consume background clicks so they do not interact with dimmed canvas edges unintentionally.
    MouseArea { anchors.fill: parent; z: -1 }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.spLg
        spacing: Theme.spMd

        // ── Transactional Header: Save | Cancel | Reset ──
        ColumnLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                Icon { name: "bolt"; size: Theme.iconSize; color: Theme.accent }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: I18n.t("ws.title")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                }
                Rectangle {
                    visible: Workspace.dirty
                    width: 7; height: 7; radius: 4
                    color: Theme.signalNow
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spXs
                PillButton {
                    objectName: "ws-save"
                    primary: true
                    solid: Style.fills
                    text: I18n.t("common.save")
                    onClicked: Workspace.saveDraft()
                }
                PillButton {
                    objectName: "ws-cancel"
                    text: I18n.t("common.cancel")
                    onClicked: Workspace.cancelDraft()
                }
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "ws-default"
                    text: I18n.t("ws.resetDefault")
                    onClicked: Workspace.resetToDefault(false)
                }
            }
        }

        // ── Studio Section Tabs ──
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.sp2xs
            Repeater {
                model: [
                    { idx: 0, label: I18n.t("ws.tab.screen") },
                    { idx: 1, label: I18n.t("ws.tab.sidebar") },
                    { idx: 2, label: I18n.t("ws.tab.look") },
                    { idx: 3, label: I18n.t("ws.tab.presets") }
                ]
                delegate: PillButton {
                    id: tabBtn
                    required property var modelData
                    Layout.fillWidth: true
                    small: true
                    primary: root.activeTab === tabBtn.modelData.idx
                    solid: root.activeTab === tabBtn.modelData.idx && Style.fills
                    text: tabBtn.modelData.label
                    onClicked: root.activeTab = tabBtn.modelData.idx
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

        // ── Body ──
        QQC.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

            ColumnLayout {
                width: root.width - 2 * Theme.spLg
                spacing: Theme.spMd

                // ═══════════════════════════════════════════════════════
                // TAB 0: SCREEN (Custom Page | Today | Tasks | Other)
                // ═══════════════════════════════════════════════════════
                ColumnLayout {
                    id: tabScreenCol
                    visible: root.activeTab === 0
                    Layout.fillWidth: true
                    spacing: Theme.spMd

                    // A) Custom Page Inspector + 11-widget catalog
                    readonly property var activeCustom: root.activeCustomPageId.length > 0 ? Workspace.customPageById(root.activeCustomPageId) : null
                    readonly property bool onToday: !activeCustom && AppController.currentView === "today"
                    readonly property bool onTasks: !activeCustom && (AppController.currentView === "board" || AppController.currentView === "list")

                    ColumnLayout {
                        visible: !!tabScreenCol.activeCustom
                        Layout.fillWidth: true
                        spacing: Theme.spSm

                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("ws.screen.name")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            QQC.TextField {
                                id: customTitleField
                                Layout.fillWidth: true
                                implicitHeight: Theme.px(30)
                                text: tabScreenCol.activeCustom ? tabScreenCol.activeCustom.title : ""
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                background: FieldFrame {}
                                onEditingFinished: {
                                    if (root.activeCustomPageId.length > 0)
                                        Workspace.updateCustomPage(root.activeCustomPageId, { title: customTitleField.text });
                                }
                            }
                            PillButton {
                                small: true
                                text: I18n.t("ws.screen.clear")
                                onClicked: Workspace.clearPageWidgets(root.activeCustomPageId)
                            }
                            PillButton {
                                small: true
                                text: I18n.t("common.delete")
                                onClicked: Workspace.deleteCustomPage(root.activeCustomPageId)
                            }
                        }

                        // Icon selector
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: WP.ICONS
                                delegate: Rectangle {
                                    id: icBox
                                    required property string modelData
                                    readonly property bool sel: root.activeCustomPageId.length > 0
                                                                && Workspace.customPageById(root.activeCustomPageId)
                                                                && Workspace.customPageById(root.activeCustomPageId).icon === icBox.modelData
                                    width: Theme.px(26); height: Theme.px(26)
                                    radius: Theme.radiusSm
                                    color: icBox.sel ? Theme.accentSoft : (icCA.hovered ? Theme.surfaceCardHover : "transparent")
                                    border.width: icBox.sel ? 1 : 0
                                    border.color: Theme.accent
                                    Icon {
                                        anchors.centerIn: parent
                                        name: icBox.modelData
                                        size: Theme.iconSize
                                        color: icBox.sel ? Theme.accentStrong : Theme.textMuted
                                    }
                                    ClickArea {
                                        id: icCA
                                        label: icBox.modelData
                                        onActivated: Workspace.updateCustomPage(root.activeCustomPageId, { icon: icBox.modelData })
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.topMargin: Theme.spXs
                            textFormat: Text.PlainText
                            text: I18n.t("ws.widgets.addTitle")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Repeater {
                            model: WP.WIDGET_CATALOG
                            delegate: Rectangle {
                                id: wCat
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: wCatCol.implicitHeight + 2 * Theme.spSm
                                radius: Theme.radiusMd
                                color: wCatCA.hovered ? Theme.surfaceCardHover : Theme.bg2
                                border.width: 1
                                border.color: Theme.border
                                ColumnLayout {
                                    id: wCatCol
                                    anchors.fill: parent
                                    anchors.margins: Theme.spSm
                                    spacing: 1
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: "+ " + I18n.t(wCat.modelData.titleKey)
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                            font.weight: Theme.fwTitle
                                        }
                                        Text {
                                            textFormat: Text.PlainText
                                            text: wCat.modelData.w + "×" + wCat.modelData.h
                                            color: Theme.textDim
                                            font.family: Theme.fontMono
                                            font.pixelSize: Theme.fsXs
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: I18n.t(wCat.modelData.descKey)
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsXs
                                        wrapMode: Text.WordWrap
                                    }
                                }
                                ClickArea {
                                    id: wCatCA
                                    label: I18n.t(wCat.modelData.titleKey)
                                    onActivated: Workspace.addWidget(root.activeCustomPageId, wCat.modelData.type, {})
                                }
                            }
                        }
                    }

                    // B) Today screen customizer
                    ColumnLayout {
                        visible: tabScreenCol.onToday
                        Layout.fillWidth: true
                        spacing: Theme.spSm

                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("ws.today.layout")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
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
                                    id: layBtn
                                    required property var modelData
                                    Layout.fillWidth: true
                                    small: true
                                    primary: Workspace.todayLayout === layBtn.modelData.id
                                    solid: Workspace.todayLayout === layBtn.modelData.id && Style.fills
                                    text: layBtn.modelData.label
                                    onClicked: Workspace.setTodayLayout(layBtn.modelData.id)
                                }
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: I18n.t("ws.today.showTimeline")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            AppSwitch {
                                checked: Workspace.todayShowTimeline
                                onToggled: (on) => Workspace.setTodayShowTimeline(on)
                            }
                        }

                        Text {
                            Layout.topMargin: Theme.spXs
                            textFormat: Text.PlainText
                            text: I18n.t("ws.today.widgets")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Repeater {
                            model: Workspace.todayWidgets
                            delegate: RowLayout {
                                id: twRow
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: I18n.t("ws.today.w." + twRow.modelData.id)
                                    color: twRow.modelData.visible ? Theme.text : Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                PillButton { small: true; text: "↑"; onClicked: Workspace.moveTodayWidget(twRow.modelData.id, -1) }
                                PillButton { small: true; text: "↓"; onClicked: Workspace.moveTodayWidget(twRow.modelData.id, 1) }
                                AppSwitch {
                                    checked: !!twRow.modelData.visible
                                    onToggled: Workspace.toggleTodayWidget(twRow.modelData.id)
                                }
                            }
                        }
                    }

                    // C) Tasks (Board & List) customizer
                    ColumnLayout {
                        visible: tabScreenCol.onTasks
                        Layout.fillWidth: true
                        spacing: Theme.spSm

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: I18n.t("ws.tasks.presetsBar")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            AppSwitch {
                                checked: Workspace.tasksShowPresets
                                onToggled: (on) => Workspace.setTasksShowPresets(on)
                            }
                        }
                        Text {
                            Layout.topMargin: Theme.spXs
                            textFormat: Text.PlainText
                            text: I18n.t("ws.tasks.cardFields")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Repeater {
                            model: WP.CARD_FIELD_KEYS
                            delegate: RowLayout {
                                id: cfRow
                                required property string modelData
                                Layout.fillWidth: true
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: I18n.t("ws.cardField." + cfRow.modelData)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                AppSwitch {
                                    checked: Workspace.cardField(cfRow.modelData)
                                    onToggled: Workspace.toggleCardField(cfRow.modelData)
                                }
                            }
                        }
                        Text {
                            Layout.topMargin: Theme.spXs
                            textFormat: Text.PlainText
                            text: I18n.t("ws.tasks.listCols")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        Repeater {
                            model: WP.LIST_COL_KEYS
                            delegate: RowLayout {
                                id: lcRow
                                required property string modelData
                                Layout.fillWidth: true
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: I18n.t("ws.listCol." + lcRow.modelData)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                AppSwitch {
                                    checked: Workspace.listCol(lcRow.modelData)
                                    onToggled: Workspace.toggleListCol(lcRow.modelData)
                                }
                            }
                        }
                    }

                    // D) Other screens quick jumps + new screen creator
                    ColumnLayout {
                        visible: !tabScreenCol.activeCustom && !tabScreenCol.onToday && !tabScreenCol.onTasks
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: I18n.t("ws.screen.otherHint")
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.WordWrap
                        }
                    }

                    Rectangle { visible: !tabScreenCol.activeCustom; Layout.fillWidth: true; height: 1; color: Theme.border }
                    RowLayout {
                        visible: !tabScreenCol.activeCustom
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        PillButton {
                            Layout.fillWidth: true
                            primary: true
                            solid: Style.fills
                            text: "+ " + I18n.t("ws.newScreenDash")
                            onClicked: {
                                const pid = Workspace.addCustomPage("", "bolt", "dashboard");
                                root.customPageCreated(pid);
                            }
                        }
                        PillButton {
                            Layout.fillWidth: true
                            text: "+ " + I18n.t("ws.newScreenEmpty")
                            onClicked: {
                                const pid = Workspace.addCustomPage("", "columns", "empty");
                                root.customPageCreated(pid);
                            }
                        }
                    }
                }

                // ═══════════════════════════════════════════════════════
                // TAB 1: SIDEBAR & CUSTOM PAGES
                // ═══════════════════════════════════════════════════════
                ColumnLayout {
                    visible: root.activeTab === 1
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    Text {
                        textFormat: Text.PlainText
                        text: I18n.t("ws.sidebar.position")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        PillButton {
                            Layout.fillWidth: true
                            small: true
                            primary: !Workspace.sidebarRight
                            solid: !Workspace.sidebarRight && Style.fills
                            text: I18n.t("ws.sidebar.left")
                            onClicked: Workspace.setShell("sidebarPosition", "left")
                        }
                        PillButton {
                            Layout.fillWidth: true
                            small: true
                            primary: Workspace.sidebarRight
                            solid: Workspace.sidebarRight && Style.fills
                            text: I18n.t("ws.sidebar.right")
                            onClicked: Workspace.setShell("sidebarPosition", "right")
                        }
                    }

                    Text {
                        Layout.topMargin: Theme.spXs
                        textFormat: Text.PlainText
                        text: I18n.t("ws.sidebar.sections")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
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
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: I18n.t("ws.sec." + secRow.modelData.id)
                                    color: secRow.modelData.visible ? Theme.text : Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                PillButton { small: true; text: "↑"; onClicked: Workspace.moveSection(secRow.modelData.id, -1) }
                                PillButton { small: true; text: "↓"; onClicked: Workspace.moveSection(secRow.modelData.id, 1) }
                                AppSwitch {
                                    checked: !!secRow.modelData.visible
                                    onToggled: Workspace.toggleSection(secRow.modelData.id)
                                }
                            }
                            QQC.TextField {
                                id: secNameField
                                Layout.fillWidth: true
                                implicitHeight: Theme.px(26)
                                text: String(secRow.modelData.label || "")
                                placeholderText: I18n.t("ws.sec.renamePh")
                                color: Theme.text
                                placeholderTextColor: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                background: FieldFrame {}
                                onEditingFinished: Workspace.renameSection(secRow.modelData.id, secNameField.text, undefined)
                            }
                        }
                    }

                    Text {
                        Layout.topMargin: Theme.spXs
                        textFormat: Text.PlainText
                        text: I18n.t("ws.sidebar.customPages")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Repeater {
                        model: Workspace.customPages
                        delegate: RowLayout {
                            id: cpRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                text: cpRow.modelData.title
                                onClicked: {
                                    root.customPageSelected(cpRow.modelData.id);
                                    root.activeTab = 0;
                                }
                            }
                            PillButton { small: true; text: "↑"; onClicked: Workspace.moveCustomPage(cpRow.modelData.id, -1) }
                            PillButton { small: true; text: "↓"; onClicked: Workspace.moveCustomPage(cpRow.modelData.id, 1) }
                            PillButton { small: true; text: "×"; onClicked: Workspace.deleteCustomPage(cpRow.modelData.id) }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        PillButton {
                            Layout.fillWidth: true
                            small: true
                            text: "+ " + I18n.t("ws.newScreenDash")
                            onClicked: {
                                const pid = Workspace.addCustomPage("", "bolt", "dashboard");
                                root.customPageCreated(pid);
                                root.activeTab = 0;
                            }
                        }
                        PillButton {
                            Layout.fillWidth: true
                            small: true
                            text: "+ " + I18n.t("ws.newScreenEmpty")
                            onClicked: {
                                const pid = Workspace.addCustomPage("", "columns", "empty");
                                root.customPageCreated(pid);
                                root.activeTab = 0;
                            }
                        }
                    }

                    Text {
                        Layout.topMargin: Theme.spXs
                        textFormat: Text.PlainText
                        text: I18n.t("ws.sidebar.blocks")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Repeater {
                        model: ["newTask", "timer", "views", "waits", "pings"]
                        delegate: RowLayout {
                            id: blkRow
                            required property string modelData
                            Layout.fillWidth: true
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: I18n.t("ws.block." + blkRow.modelData)
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            AppSwitch {
                                checked: !!Workspace.sidebarBlocks[blkRow.modelData]
                                onToggled: Workspace.toggleSidebarBlock(blkRow.modelData)
                            }
                        }
                    }
                }

                // ═══════════════════════════════════════════════════════
                // TAB 2: LOOK (Wallpaper + Blur + Corners + Surfaces)
                // ═══════════════════════════════════════════════════════
                ColumnLayout {
                    visible: root.activeTab === 2
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    Text {
                        textFormat: Text.PlainText
                        text: I18n.t("ws.look.background")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        PillButton {
                            Layout.fillWidth: true
                            objectName: "ws-bg-pick"
                            text: I18n.t("ws.look.pickImage")
                            onClicked: bgFileDialog.open()
                        }
                        PillButton {
                            visible: Workspace.hasBackground
                            objectName: "ws-bg-clear"
                            text: I18n.t("ws.look.clearImage")
                            onClicked: Workspace.clearBackground()
                        }
                    }
                    RowLayout {
                        visible: Workspace.hasBackground
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: I18n.t("ws.look.blur")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        AppSwitch {
                            objectName: "ws-bg-blur"
                            checked: Workspace.bgBlur
                            onToggled: (on) => Workspace.setShell("bgBlur", on)
                        }
                    }
                    ColumnLayout {
                        visible: Workspace.hasBackground
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("ws.look.opacity") + ": " + Math.round(Workspace.bgOpacity * 100) + "%"
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: [0.15, 0.35, 0.55, 0.80]
                                delegate: PillButton {
                                    id: opBtn
                                    required property real modelData
                                    Layout.fillWidth: true
                                    small: true
                                    primary: Math.abs(Workspace.bgOpacity - opBtn.modelData) < 0.06
                                    solid: opBtn.primary && Style.fills
                                    text: Math.round(opBtn.modelData * 100) + "%"
                                    onClicked: Workspace.setShell("bgOpacity", opBtn.modelData)
                                }
                            }
                        }
                    }
                    ColumnLayout {
                        visible: Workspace.hasBackground
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("ws.look.dim") + ": " + Math.round(Workspace.bgDim * 100) + "%"
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: [0.20, 0.45, 0.65, 0.85]
                                delegate: PillButton {
                                    id: dimBtn
                                    required property real modelData
                                    Layout.fillWidth: true
                                    small: true
                                    primary: Math.abs(Workspace.bgDim - dimBtn.modelData) < 0.06
                                    solid: dimBtn.primary && Style.fills
                                    text: Math.round(dimBtn.modelData * 100) + "%"
                                    onClicked: Workspace.setShell("bgDim", dimBtn.modelData)
                                }
                            }
                        }
                    }

                    Text {
                        Layout.topMargin: Theme.spXs
                        textFormat: Text.PlainText
                        text: I18n.t("ws.look.corners")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: [
                                { id: "sharp", label: I18n.t("ws.look.corners.sharp") },
                                { id: "normal", label: I18n.t("ws.look.corners.normal") },
                                { id: "soft", label: I18n.t("ws.look.corners.soft") }
                            ]
                            delegate: PillButton {
                                id: cBtn
                                required property var modelData
                                Layout.fillWidth: true
                                small: true
                                primary: Workspace.cornerStyle === cBtn.modelData.id
                                solid: cBtn.primary && Style.fills
                                text: cBtn.modelData.label
                                onClicked: Workspace.setShell("cornerStyle", cBtn.modelData.id)
                            }
                        }
                    }

                    Text {
                        Layout.topMargin: Theme.spXs
                        textFormat: Text.PlainText
                        text: I18n.t("ws.look.surfaces")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: [
                                { id: "filled", label: I18n.t("ws.look.surfaces.filled") },
                                { id: "outlined", label: I18n.t("ws.look.surfaces.outlined") },
                                { id: "minimal", label: I18n.t("ws.look.surfaces.minimal") }
                            ]
                            delegate: PillButton {
                                id: sBtn
                                required property var modelData
                                Layout.fillWidth: true
                                small: true
                                primary: Workspace.surfaceStyle === sBtn.modelData.id
                                solid: sBtn.primary && Style.fills
                                text: sBtn.modelData.label
                                onClicked: Workspace.setShell("surfaceStyle", sBtn.modelData.id)
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border; Layout.topMargin: Theme.spXs }
                    PillButton {
                        Layout.fillWidth: true
                        text: I18n.t("ws.look.openColors")
                        onClicked: root.openAppearanceSettingsRequested()
                    }
                }

                // ═══════════════════════════════════════════════════════
                // TAB 3: PRESETS & IMPORT/EXPORT
                // ═══════════════════════════════════════════════════════
                ColumnLayout {
                    visible: root.activeTab === 3
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    Repeater {
                        model: WP.PRESETS
                        delegate: Rectangle {
                            id: pCard
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: pCol.implicitHeight + 2 * Theme.spSm
                            radius: Theme.radiusMd
                            color: pCA.hovered ? Theme.surfaceCardHover : Theme.bg2
                            border.width: 1
                            border.color: Theme.border
                            ColumnLayout {
                                id: pCol
                                anchors.fill: parent
                                anchors.margins: Theme.spSm
                                spacing: 2
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.t(pCard.modelData.titleKey)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.weight: Theme.fwHeading
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: I18n.t(pCard.modelData.descKey)
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    wrapMode: Text.WordWrap
                                }
                            }
                            ClickArea {
                                id: pCA
                                label: I18n.t(pCard.modelData.titleKey)
                                onActivated: {
                                    Workspace.applyPreset(pCard.modelData.id);
                                    if (pCard.modelData.id === "dashboard" && Workspace.customPages.length > 0) {
                                        root.customPageSelected(Workspace.customPages[0].id);
                                    }
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border; Layout.topMargin: Theme.spXs }
                    PillButton {
                        Layout.fillWidth: true
                        text: I18n.t("ws.exportJson")
                        onClicked: {
                            AppController.copyToClipboard(Workspace.exportJsonString());
                            AppController.showToast(I18n.t("ws.exportCopied"));
                        }
                    }
                    QQC.TextField {
                        id: importField
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(30)
                        placeholderText: I18n.t("ws.importPh")
                        color: Theme.text
                        placeholderTextColor: Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        background: FieldFrame {}
                    }
                    PillButton {
                        Layout.fillWidth: true
                        text: I18n.t("ws.importJson")
                        onClicked: {
                            if (Workspace.importJsonString(importField.text)) {
                                root._importError = "";
                                importField.text = "";
                            } else {
                                root._importError = I18n.t("ws.importErr");
                            }
                        }
                    }
                    Text {
                        visible: root._importError.length > 0
                        textFormat: Text.PlainText
                        text: root._importError
                        color: Theme.danger
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                }
            }
        }
    }
}
