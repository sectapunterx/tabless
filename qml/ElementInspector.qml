pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// Slide-in universal element characteristics inspector for Workspace Studio Edit Mode.
// Docked to the screen edge opposite the Sidebar (right when sidebar is left,
// left when sidebar is right) and adapts automatically whether a free-canvas
// widget OR a built-in section (Today / Tasks / Sidebar) is selected.
Rectangle {
    id: root
    objectName: "ws-element-inspector"

    property string pageId: ""
    property Component lookPanel: null
    property bool dockRight: !Workspace.sidebarRight
    property int activeTab: 0 // 0=Content, 1=Style & Geometry

    signal openPageRequested(string pageId)

    readonly property string targetId: Workspace.selectedTarget
    readonly property string targetKind: {
        if (root.targetId.indexOf("widget:") === 0) return "widget";
        if (root.targetId.indexOf("today:") === 0) return "today";
        if (root.targetId.indexOf("tasks:") === 0) return "tasks";
        if (root.targetId.indexOf("sidebar:sec:") === 0) return "sidebarSec";
        if (root.targetId.indexOf("sidebar:page:") === 0) return "sidebarPage";
        if (root.targetId === "sidebar") return "sidebarRoot";
        if (root.targetId === "look") return "look";
        return "";
    }
    readonly property string targetSubId: {
        const idx = root.targetId.indexOf(":");
        if (idx < 0) return "";
        if (root.targetKind === "sidebarSec") return root.targetId.slice("sidebar:sec:".length);
        if (root.targetKind === "sidebarPage") return root.targetId.slice("sidebar:page:".length);
        return root.targetId.slice(idx + 1);
    }

    readonly property var widget: (root.targetKind === "widget" && root.pageId.length > 0)
        ? Workspace.selectedWidget(root.pageId)
        : null
    readonly property bool isWidget: root.widget !== null
    readonly property var wData: root.widget || ({})
    readonly property var wCfg: root.wData.config || ({})
    readonly property var wStyle: root.wData.style || WP.DEFAULT_WIDGET_STYLE
    readonly property string wType: String(root.wData.type || "")
    readonly property string wId: String(root.wData.id || "")

    readonly property var customPageObj: root.targetKind === "sidebarPage"
        ? Workspace.customPageById(root.targetSubId)
        : null
    readonly property var sectionObj: {
        if (root.targetKind !== "sidebarSec") return null;
        const arr = Workspace.sidebarSections || [];
        for (let i = 0; i < arr.length; i++) {
            if (arr[i].id === root.targetSubId) return arr[i];
        }
        return null;
    }

    readonly property bool hasValidTarget: Workspace.editMode && (
        root.isWidget
        || root.targetKind === "today"
        || root.targetKind === "tasks"
        || (root.targetKind === "sidebarSec" && root.sectionObj !== null)
        || (root.targetKind === "sidebarPage" && root.customPageObj !== null)
        || root.targetKind === "sidebarRoot"
        || root.targetKind === "look"
    )

    property real availableWidth: parent ? parent.width : 0
    readonly property int drawerWidth: availableWidth > 0
        ? Math.min(availableWidth, Theme.px(availableWidth < Theme.px(720) ? 300 : 338)) : Theme.px(338)
    implicitWidth: root.hasValidTarget ? root.drawerWidth : 0
    visible: width > 0
    clip: true
    color: Theme.panel
    z: 92

    Behavior on width {
        NumberAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter }
    }

    // Side border separating drawer from canvas
    Rectangle {
        anchors.top: parent.top; anchors.bottom: parent.bottom
        anchors.left: root.dockRight ? parent.left : undefined
        anchors.right: root.dockRight ? undefined : parent.right
        width: 1
        color: Theme.borderStrong
    }

    // Absorb pointer events inside the inspector
    MouseArea { anchors.fill: parent; z: -1 }

    Connections {
        target: Workspace
        function onImageRequested(page, widget, enteredEdit) {
            if (page !== root.pageId) return;
            assetDialog.requestedPage = page;
            assetDialog.requestedWidget = widget;
            assetDialog.requestedSession = Workspace.fileSession;
            assetDialog.enteredEdit = enteredEdit;
            assetDialog.open();
        }
    }
    FileDialog {
        id: assetDialog
        fileMode: FileDialog.OpenFile
        nameFilters: [I18n.t("ws.file.images") + " (*.png *.jpg *.jpeg *.webp *.bmp)"]
        property string requestedPage
        property string requestedWidget
        property string requestedSession
        property bool enteredEdit: false
        onAccepted: if (requestedSession && requestedSession === Workspace.fileSession)
            Workspace.processFile("asset", selectedFile, requestedPage, requestedWidget)
        onRejected: if (enteredEdit && requestedSession === Workspace.fileSession && !Workspace.dirty
                        && Workspace.selectedWidgetId === requestedWidget)
            Workspace.cancelDraft()
    }

    function _setCfg(patch) : void {
        if (!root.wId.length) return;
        Workspace.updateWidget(root.pageId, root.wId, { config: patch });
    }

    function _setStyle(patch) : void {
        if (!root.wId.length) return;
        Workspace.updateWidgetStyle(root.pageId, root.wId, patch);
    }

    function _setGeom(patch) : void {
        if (!root.wId.length || root.wStyle.locked) return;
        Workspace.updateWidget(root.pageId, root.wId, patch);
    }

    // The title has room even for "Закреплённая задача". Keep destructive
    // controls separate from the close icon and name them to screen readers.
    component HeaderAction: Rectangle {
        id: action
        required property string iconName
        required property string label
        property bool destructive: false
        signal activated()
        implicitWidth: Theme.px(28)
        implicitHeight: implicitWidth
        radius: Theme.radiusMd
        color: hit.hovered || hit.keyboardFocused ? (destructive ? Theme.withAlpha(Theme.danger, 0.1) : Theme.workFill) : "transparent"
        Icon {
            anchors.centerIn: parent
            name: action.iconName
            size: Theme.fsLg
            color: !hit.hovered && !hit.keyboardFocused ? Theme.textMuted : action.destructive ? Theme.danger : Theme.text
        }
        ClickArea {
            id: hit
            label: action.label
            onActivated: action.activated()
        }
    }

    component ToggleRow: RowLayout {
        id: trRoot
        property string label: ""
        property bool checked: false
        signal toggled(bool next)
        Layout.fillWidth: true
        spacing: Theme.spSm
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            text: trRoot.label
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            TapHandler { onTapped: trRoot.toggled(!trRoot.checked) }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
        }
        AppSwitch {
            Accessible.name: trRoot.label
            checked: trRoot.checked
            onToggled: trRoot.toggled(!trRoot.checked)
        }
    }

    component InspectorLabel: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        Accessible.role: Accessible.Heading
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Theme.fwTitle
        wrapMode: Text.Wrap
    }

    component StepperRow: RowLayout {
        id: srRoot
        property string label: ""
        property int value: 0
        property int minVal: 0
        property int maxVal: 100
        property int step: 1
        property string suffix: ""
        signal stepped(int nextVal)
        Layout.fillWidth: true
        spacing: Theme.spXs
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: srRoot.label
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            small: true
            text: "−"
            actionHint: srRoot.label + " −" + srRoot.step
            enabled: srRoot.value > srRoot.minVal
            onClicked: srRoot.stepped(Math.max(srRoot.minVal, srRoot.value - srRoot.step))
        }
        Text {
            Layout.preferredWidth: Math.max(Theme.px(44), implicitWidth)
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: String(srRoot.value) + srRoot.suffix
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            small: true
            text: "+"
            actionHint: srRoot.label + " +" + srRoot.step
            enabled: srRoot.value < srRoot.maxVal
            onClicked: srRoot.stepped(Math.min(srRoot.maxVal, srRoot.value + srRoot.step))
        }
    }

    ColumnLayout {
        id: inspOuterCol
        x: Theme.spMd
        y: Theme.spMd
        width: root.drawerWidth - 2 * Theme.spMd
        height: root.height - 2 * Theme.spMd
        spacing: Theme.spSm

        // Drawer header bar
        RowLayout {
            id: inspHeader
            Layout.fillWidth: true
            spacing: Theme.spXs

            Icon {
                name: {
                    if (root.isWidget && root.wStyle.locked) return "lock";
                    if (root.isWidget) return String(WP.catalogEntry(root.wType).icon || "columns");
                    if (root.targetKind === "today") return "today";
                    if (root.targetKind === "look") return "sun";
                    if (root.targetKind === "tasks") return "type-task";
                    if (root.targetKind === "sidebarSec" && root.sectionObj) return String(root.sectionObj.icon || "sidebar");
                    if (root.targetKind === "sidebarPage" && root.customPageObj) return String(root.customPageObj.icon || "columns");
                    return "sidebar";
                }
                size: Theme.iconSize
                color: Theme.accentStrong
            }
            Text {
                objectName: "ws-insp-title"
                Accessible.role: Accessible.Heading
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.Wrap
                text: {
                    if (root.isWidget) return I18n.t("ws.widget." + root.wType);
                    if (root.targetKind === "today") return I18n.t(root.targetSubId === "layout" ? "ws.studio.today" : "ws.today.w." + root.targetSubId);
                    if (root.targetKind === "look") return I18n.t("ws.bar.lookPresets");
                    if (root.targetKind === "tasks") return I18n.t("ws.insp.tasksSection");
                    if (root.targetKind === "sidebarSec") return I18n.t("ws.sec." + root.targetSubId);
                    if (root.targetKind === "sidebarPage" && root.customPageObj) return String(root.customPageObj.title || "");
                    if (root.targetKind === "sidebarRoot") return I18n.t("ws.tab.sidebar");
                    return "";
                }
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
            }

            PillButton {
                objectName: "ws-look-reset"
                visible: root.targetKind === "look"
                small: true
                text: I18n.t("ws.look.reset")
                onClicked: Workspace.resetLook()
            }
            HeaderAction {
                objectName: "ws-insp-dup"
                visible: root.isWidget
                iconName: "copy"
                label: I18n.t("ws.insp.dupShort")
                onActivated: Workspace.duplicateWidget(root.pageId, root.wId)
            }
            HeaderAction {
                objectName: "ws-insp-del"
                visible: root.isWidget
                iconName: "trash"
                destructive: true
                label: I18n.t("ws.menu.deleteWidget")
                onActivated: Workspace.removeWidget(root.pageId, root.wId)
            }
            Rectangle {
                visible: root.isWidget
                Layout.preferredWidth: 1
                Layout.preferredHeight: Theme.iconSize
                color: Theme.borderStrong
            }
            HeaderAction {
                objectName: "ws-insp-close"
                iconName: "close"
                label: I18n.t("common.close")
                onActivated: Workspace.clearSelection()
            }
        }

        // 2-tab switcher (only for canvas widgets)
        RowLayout {
            visible: root.isWidget
            Layout.fillWidth: true
            spacing: Theme.sp2xs
            PillButton {
                id: contentTab
                objectName: "ws-insp-tab-content"
                activeFocusOnTab: activeFocus || selected
                Accessible.role: Accessible.PageTab
                Keys.onRightPressed: { root.activeTab = 1; styleTab.forceActiveFocus(Qt.TabFocusReason); }
                Keys.onLeftPressed: { root.activeTab = 1; styleTab.forceActiveFocus(Qt.TabFocusReason); }
                Layout.fillWidth: true
                small: true
                selected: root.activeTab === 0
                Accessible.checkable: true
                Accessible.checked: selected
                text: I18n.t("ws.insp.tab.content")
                onClicked: root.activeTab = 0
            }
            PillButton {
                id: styleTab
                objectName: "ws-insp-tab-style"
                activeFocusOnTab: activeFocus || selected
                Accessible.role: Accessible.PageTab
                Keys.onRightPressed: { root.activeTab = 0; contentTab.forceActiveFocus(Qt.TabFocusReason); }
                Keys.onLeftPressed: { root.activeTab = 0; contentTab.forceActiveFocus(Qt.TabFocusReason); }
                Layout.fillWidth: true
                small: true
                selected: root.activeTab === 1
                Accessible.checkable: true
                Accessible.checked: selected
                text: I18n.t("ws.insp.tab.style")
                onClicked: root.activeTab = 1
            }
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

        // Body
        QQC.ScrollView {
            id: inspectorScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            Connections {
                target: root.Window.window
                enabled: root.visible
                function onActiveFocusItemChanged() {
                    const field = root.Window.window?.activeFocusItem;
                    if (field) DesktopKeys.revealField(inspectorScroll.contentItem, field, Theme.spSm);
                }
            }
            Connections {
                target: root
                function onTargetIdChanged() {
                    root.activeTab = 0;
                    inspectorScroll.contentItem.contentY = 0;
                }
                function onActiveTabChanged() { inspectorScroll.contentItem.contentY = 0; }
            }

            ColumnLayout {
                id: inspBodyCol
                width: root.drawerWidth - 2 * Theme.spMd - Theme.spXs
                spacing: Theme.spMd

                Loader {
                    active: root.targetKind === "look"
                    visible: active
                    Layout.fillWidth: true
                    sourceComponent: root.lookPanel
                }

                // ═══════ BUILT-IN SECTION INSPECTOR: TODAY BLOCK ═══════
                ColumnLayout {
                    visible: root.targetKind === "today"
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    ToggleRow {
                        visible: root.targetSubId === "timeline" || root.targetSubId === "layout"
                        label: I18n.t("ws.today.showTimeline")
                        checked: Workspace.todayShowTimeline
                        onToggled: (n) => Workspace.setTodayShowTimeline(n)
                    }

                    InspectorLabel { text: I18n.t("ws.today.layout") }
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
                                id: tdLayBtn
                                required property var modelData
                                Layout.fillWidth: true; small: true
                                selected: Workspace.todayLayout === tdLayBtn.modelData.id
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: tdLayBtn.modelData.label
                                onClicked: Workspace.setTodayLayout(tdLayBtn.modelData.id)
                            }
                        }
                    }

                    InspectorLabel { text: I18n.t("ws.today.widgets") }
                    Repeater {
                        model: Workspace.todayWidgets.length
                        delegate: RowLayout {
                            id: tdWRow
                            required property int index
                            readonly property var modelData: Workspace.todayWidgets[index] || ({})
                            readonly property string title: I18n.t("ws.today.w." + tdWRow.modelData.id)
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: tdWRow.title
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.weight: root.targetSubId === tdWRow.modelData.id ? Theme.fwHeading : Theme.fwBody
                                font.pixelSize: Theme.fsSm
                                wrapMode: Text.Wrap
                            }
                            PillButton { small: true; enabled: tdWRow.index > 0; text: "↑"; actionHint: I18n.t("ws.insp.moveUp") + " · " + tdWRow.title; onClicked: Workspace.moveTodayWidget(tdWRow.modelData.id, -1) }
                            PillButton { small: true; enabled: tdWRow.index + 1 < Workspace.todayWidgets.length; text: "↓"; actionHint: I18n.t("ws.insp.moveDown") + " · " + tdWRow.title; onClicked: Workspace.moveTodayWidget(tdWRow.modelData.id, 1) }
                            AppSwitch { Accessible.name: tdWRow.title; checked: !!tdWRow.modelData.visible; onToggled: Workspace.toggleTodayWidget(tdWRow.modelData.id) }
                        }
                    }
                    PillButton {
                        objectName: "ws-insp-today-canvas"
                        visible: Workspace.todayCanvasWidgets.length === 0
                        Layout.fillWidth: true
                        text: I18n.t("ws.studio.todayAdd")
                        onClicked: Workspace.convertTodayToCustomPage()
                    }
                }

                // ═══════ BUILT-IN SECTION INSPECTOR: TASKS ═══════
                ColumnLayout {
                    visible: root.targetKind === "tasks"
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    ToggleRow {
                        label: I18n.t("ws.tasks.presetsBar")
                        checked: Workspace.tasksShowPresets
                        onToggled: (n) => Workspace.setTasksShowPresets(n)
                    }

                    InspectorLabel { text: I18n.t("ws.tasks.cardFields") }
                    Repeater {
                        model: WP.CARD_FIELD_KEYS
                        delegate: RowLayout {
                            id: inspCfRow
                            required property string modelData
                            Layout.fillWidth: true
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.cardField." + inspCfRow.modelData); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                            AppSwitch { checked: Workspace.cardField(inspCfRow.modelData); onToggled: Workspace.toggleCardField(inspCfRow.modelData) }
                        }
                    }

                    InspectorLabel { text: I18n.t("ws.tasks.listCols") }
                    Repeater {
                        model: WP.LIST_COL_KEYS
                        delegate: RowLayout {
                            id: inspLcRow
                            required property string modelData
                            Layout.fillWidth: true
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.listCol." + inspLcRow.modelData); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                            AppSwitch { checked: Workspace.listCol(inspLcRow.modelData); onToggled: Workspace.toggleListCol(inspLcRow.modelData) }
                        }
                    }
                }

                // ═══════ BUILT-IN SECTION INSPECTOR: SIDEBAR TAB ═══════
                ColumnLayout {
                    visible: root.targetKind === "sidebarSec" && root.sectionObj !== null
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    InspectorLabel { text: I18n.t("ws.insp.titlePh") }
                    DesktopField {
                        Layout.fillWidth: true; implicitHeight: Theme.px(30)
                        placeholderText: I18n.t("ws.sec.renamePh")
                        text: root.sectionObj ? String(root.sectionObj.label || "") : ""
                        color: Theme.text; placeholderTextColor: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm
                        background: FieldFrame {}
                        onTextEdited: if (root.sectionObj) Workspace.renameSection(root.targetSubId, text, undefined)
                    }
                    ToggleRow {
                        label: I18n.t("ws.insp.visibleBlock")
                        checked: !!(root.sectionObj && root.sectionObj.visible)
                        onToggled: () => Workspace.toggleSection(root.targetSubId)
                    }
                    RowLayout {
                        Layout.fillWidth: true; spacing: Theme.spXs
                        PillButton { Layout.fillWidth: true; small: true; text: "↑ " + I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveSection(root.targetSubId, -1) }
                        PillButton { Layout.fillWidth: true; small: true; text: "↓ " + I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveSection(root.targetSubId, 1) }
                    }
                    Flow {
                        Layout.fillWidth: true; spacing: Theme.sp2xs
                        Repeater {
                            model: WP.ICONS
                            delegate: Rectangle {
                                id: secIc
                                required property string modelData
                                readonly property bool sel: !!(root.sectionObj && String(root.sectionObj.icon || "") === secIc.modelData)
                                width: Theme.px(26); height: Theme.px(26); radius: Theme.radiusSm
                                color: secIc.sel ? Theme.accentSoft : (secIcCA.hovered ? Theme.surfaceCardHover : "transparent")
                                border.width: secIc.sel ? 1 : 0; border.color: Theme.accent
                                Icon { anchors.centerIn: parent; name: secIc.modelData; size: Theme.iconSize; color: secIc.sel ? Theme.accentStrong : Theme.textMuted }
                                ClickArea { id: secIcCA; label: secIc.modelData; onActivated: Workspace.renameSection(root.targetSubId, undefined, secIc.modelData) }
                            }
                        }
                    }
                }

                // ═══════ BUILT-IN SECTION INSPECTOR: CUSTOM PAGE TAB ═══════
                ColumnLayout {
                    visible: root.targetKind === "sidebarPage" && root.customPageObj !== null
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    InspectorLabel { text: I18n.t("ws.screen.name") }
                    DesktopField {
                        Layout.fillWidth: true; implicitHeight: Theme.px(30)
                        text: root.customPageObj ? String(root.customPageObj.title || "") : ""
                        color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm
                        background: FieldFrame {}
                        onTextEdited: if (root.customPageObj) Workspace.updateCustomPage(root.targetSubId, { title: text })
                    }
                    RowLayout {
                        Layout.fillWidth: true; spacing: Theme.spXs
                        PillButton { Layout.fillWidth: true; small: true; primary: true; solid: Style.fills; text: I18n.t("ws.insp.openScreen"); onClicked: root.openPageRequested(root.targetSubId) }
                        PillButton { small: true; text: I18n.t("ws.insp.dupShort"); onClicked: { const dup = Workspace.duplicateCustomPage(root.targetSubId); if (dup.length) root.openPageRequested(dup); } }
                        PillButton { small: true; text: "×"; actionHint: I18n.t("common.delete"); onClicked: Workspace.deleteCustomPage(root.targetSubId) }
                    }
                    RowLayout {
                        Layout.fillWidth: true; spacing: Theme.spXs
                        PillButton { Layout.fillWidth: true; small: true; text: "↑ " + I18n.t("ws.insp.moveUp"); onClicked: Workspace.moveCustomPage(root.targetSubId, -1) }
                        PillButton { Layout.fillWidth: true; small: true; text: "↓ " + I18n.t("ws.insp.moveDown"); onClicked: Workspace.moveCustomPage(root.targetSubId, 1) }
                    }
                    Flow {
                        Layout.fillWidth: true; spacing: Theme.sp2xs
                        Repeater {
                            model: WP.ICONS
                            delegate: Rectangle {
                                id: cpIc
                                required property string modelData
                                readonly property bool sel: !!(root.customPageObj && String(root.customPageObj.icon || "columns") === cpIc.modelData)
                                width: Theme.px(26); height: Theme.px(26); radius: Theme.radiusSm
                                color: cpIc.sel ? Theme.accentSoft : (cpIcCA.hovered ? Theme.surfaceCardHover : "transparent")
                                border.width: cpIc.sel ? 1 : 0; border.color: Theme.accent
                                Icon { anchors.centerIn: parent; name: cpIc.modelData; size: Theme.iconSize; color: cpIc.sel ? Theme.accentStrong : Theme.textMuted }
                                ClickArea { id: cpIcCA; label: cpIc.modelData; onActivated: Workspace.updateCustomPage(root.targetSubId, { icon: cpIc.modelData }) }
                            }
                        }
                    }
                }

                // ═══════ BUILT-IN SECTION INSPECTOR: SIDEBAR ROOT ═══════
                ColumnLayout {
                    visible: root.targetKind === "sidebarRoot"
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    InspectorLabel { text: I18n.t("ws.sidebar.position") }
                    RowLayout {
                        Layout.fillWidth: true; spacing: Theme.spXs
                        PillButton { Layout.fillWidth: true; small: true; selected: !Workspace.sidebarRight; Accessible.checkable: true; Accessible.checked: selected; text: I18n.t("ws.sidebar.left"); onClicked: Workspace.setShell("sidebarPosition", "left") }
                        PillButton { Layout.fillWidth: true; small: true; selected: Workspace.sidebarRight; Accessible.checkable: true; Accessible.checked: selected; text: I18n.t("ws.sidebar.right"); onClicked: Workspace.setShell("sidebarPosition", "right") }
                    }
                    InspectorLabel { text: I18n.t("ws.sidebar.blocks") }
                    Repeater {
                        model: ["newTask", "timer", "views", "waits", "pings"]
                        delegate: RowLayout {
                            id: sbBlkRow
                            required property string modelData
                            Layout.fillWidth: true
                            Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: I18n.t("ws.block." + sbBlkRow.modelData); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                            AppSwitch { checked: !!Workspace.sidebarBlocks[sbBlkRow.modelData]; onToggled: Workspace.toggleSidebarBlock(sbBlkRow.modelData) }
                        }
                    }
                }

                // ═══════ TAB 0: WIDGET CONTENT ═══════
                ColumnLayout {
                    visible: root.isWidget && root.activeTab === 0
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: root.wType !== "divider" && root.wType !== "actionButton"
                        spacing: Theme.spSm
                        // Common header properties
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("ws.insp.headerSection")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        DesktopField {
                            id: customTitleField
                            objectName: "ws-insp-title"
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: I18n.t(root.wType === "banner" ? "ws.widget.banner.headingPh" : "ws.insp.titlePh")
                            Accessible.name: placeholderText
                            text: String(root.wStyle.title || root.wCfg.title || (root.wType === "banner" && root.wCfg.heading) || "")
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: {
                                if (root.wType === "banner")
                                    Workspace.updateWidget(root.pageId, root.wId, {config:{heading:text}, style:{title:""}});
                                else if (root.wCfg.title)
                                    Workspace.updateWidget(root.pageId, root.wId, {config:{title:""}, style:{title:text}});
                                else root._setStyle({title:text});
                            }
                        }
                        ToggleRow {
                            label: I18n.t("ws.insp.showHeader")
                            checked: root.wStyle.showHeader !== false
                            onToggled: (n) => root._setStyle({ showHeader: n })
                        }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: WP.ELEMENT_ICONS
                                delegate: Rectangle {
                                    id: icChip
                                    required property string modelData
                                    readonly property bool sel: String(root.wStyle.icon || "") === icChip.modelData
                                    width: Theme.px(24); height: Theme.px(24)
                                    radius: Theme.radiusSm
                                    color: icChip.sel ? Theme.accentSoft : (icCA.hovered ? Theme.surfaceCardHover : "transparent")
                                    border.width: icChip.sel ? 1 : 0
                                    border.color: Theme.accent
                                    Text {
                                        visible: icChip.modelData.length === 0
                                        anchors.centerIn: parent
                                        textFormat: Text.PlainText
                                        text: "∅"
                                        color: Theme.textDim
                                        font.pixelSize: Theme.fsXs
                                    }
                                    Icon {
                                        visible: icChip.modelData.length > 0
                                        anchors.centerIn: parent
                                        name: icChip.modelData
                                        size: Theme.px(13)
                                        color: icChip.sel ? Theme.accentStrong : Theme.textMuted
                                    }
                                    ClickArea { id: icCA; label: icChip.modelData || I18n.t("ws.studio.noIcon"); onActivated: root._setStyle({ icon: icChip.modelData }) }
                                }
                            }
                        }

                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }
                    }

                    // ── Type-specific characteristics ──
                    // statusColumn
                    ColumnLayout {
                        visible: root.wType === "statusColumn"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        InspectorLabel { text: I18n.t("ws.insp.status") }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: AppController.statuses || []
                                delegate: PillButton {
                                    id: stBtn
                                    required property var modelData
                                    small: true
                                    selected: String(root.wCfg.statusId || "prog") === String(stBtn.modelData.id)
                                    Accessible.checkable: true
                                    Accessible.checked: selected
                                    text: String(stBtn.modelData.name || stBtn.modelData.id)
                                    onClicked: root._setCfg({ statusId: String(stBtn.modelData.id) })
                                }
                            }
                        }
                        InspectorLabel { text: I18n.t("ws.insp.sort") }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: [
                                    { id: "manual",   label: I18n.t("ws.insp.sort.manual") },
                                    { id: "priority", label: I18n.t("ws.insp.sort.priority") },
                                    { id: "due",      label: I18n.t("ws.insp.sort.due") }
                                ]
                                delegate: PillButton {
                                    id: sortP
                                    required property var modelData
                                    Layout.fillWidth: true
                                    small: true
                                    selected: String(root.wCfg.sortBy || "manual") === sortP.modelData.id
                                    Accessible.checkable: true
                                    Accessible.checked: selected
                                    text: sortP.modelData.label
                                    onClicked: root._setCfg({ sortBy: sortP.modelData.id })
                                }
                            }
                        }
                        StepperRow { label: I18n.t("ws.insp.maxItems"); value: Number(root.wCfg.maxItems || 12); minVal: 3; maxVal: 30; onStepped: (n) => root._setCfg({ maxItems: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.key"); checked: root.wCfg.showKey !== false; onToggled: (n) => root._setCfg({ showKey: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.priority"); checked: root.wCfg.showPriority !== false; onToggled: (n) => root._setCfg({ showPriority: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.due"); checked: root.wCfg.showDue !== false; onToggled: (n) => root._setCfg({ showDue: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.branchPr"); checked: root.wCfg.showBranch !== false; onToggled: (n) => root._setCfg({ showBranch: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.checklist"); checked: root.wCfg.showChecklist !== false; onToggled: (n) => root._setCfg({ showChecklist: n }) }
                        ToggleRow { label: I18n.t("ws.insp.showQuickAdd"); checked: root.wCfg.showQuickAdd !== false; onToggled: (n) => root._setCfg({ showQuickAdd: n }) }
                    }

                    // queryList
                    ColumnLayout {
                        visible: root.wType === "queryList"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        InspectorLabel { text: I18n.t("ws.insp.query") }
                        DesktopField {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            text: String(root.wCfg.query || "")
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ query: text })
                        }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: ["is:open", "is:open priority:p0,p1", "due:overdue", "has:branch", "status:blocked"]
                                delegate: PillButton {
                                    id: qpBtn
                                    required property string modelData
                                    small: true
                                    text: qpBtn.modelData
                                    onClicked: root._setCfg({ query: qpBtn.modelData })
                                }
                            }
                        }
                        StepperRow { label: I18n.t("ws.insp.maxItems"); value: Number(root.wCfg.maxItems || 12); minVal: 3; maxVal: 30; onStepped: (n) => root._setCfg({ maxItems: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.key"); checked: root.wCfg.showKey !== false; onToggled: (n) => root._setCfg({ showKey: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.priority"); checked: root.wCfg.showPriority !== false; onToggled: (n) => root._setCfg({ showPriority: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.due"); checked: root.wCfg.showDue !== false; onToggled: (n) => root._setCfg({ showDue: n }) }
                    }

                    // miniBoard
                    ColumnLayout {
                        id: boardSettings
                        visible: root.wType === "miniBoard"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        readonly property var columns: root.wType === "miniBoard" ? WP.boardColumns(root.wCfg.statuses) : []
                        readonly property var missing: columns.filter(id => !Array.prototype.some.call(
                            AppController.statuses, status => String(status.id) === id))
                        InspectorLabel { text: I18n.t("ws.insp.boardCols") }
                        Repeater {
                            model: boardSettings.missing
                            delegate: PillButton {
                                id: absentColumn
                                required property string modelData
                                objectName: "studio-remove-column-" + modelData
                                Layout.fillWidth: true
                                small: true
                                text: I18n.t("ws.studio.removeMissingColumn").arg(modelData)
                                onClicked: root._setCfg({ statuses: boardSettings.columns.filter(id => id !== absentColumn.modelData) })
                            }
                        }
                        Repeater {
                            model: AppController.statuses || []
                            delegate: ToggleRow {
                                id: mbSt
                                required property var modelData
                                objectName: "studio-select-column-" + modelData.id
                                label: String(mbSt.modelData.name || mbSt.modelData.id)
                                checked: boardSettings.columns.includes(String(mbSt.modelData.id))
                                onToggled: (next) => {
                                    const sid = String(mbSt.modelData.id);
                                    let arr = boardSettings.columns.slice();
                                    if (next && arr.indexOf(sid) < 0) arr.push(sid);
                                    else if (!next) arr = arr.filter(x => x !== sid);
                                    root._setCfg({ statuses: arr });
                                }
                            }
                        }
                        StepperRow { label: I18n.t("ws.insp.maxItems"); value: Number(root.wCfg.maxPerCol || 6); minVal: 2; maxVal: 15; onStepped: (n) => root._setCfg({ maxPerCol: n }) }
                    }

                    // pinnedTask
                    ColumnLayout {
                        visible: root.wType === "pinnedTask"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        InspectorLabel { text: I18n.t("ws.insp.pickTask") }
                        PillButton {
                            id: pinTaskButton
                            objectName: "studio-choose-taskId"
                            Layout.fillWidth: true
                            small: true
                            text: pinTask.title
                            onClicked: pinTask.showAt(pinTaskButton)
                            WorkItemPicker {
                                id: pinTask
                                notes: false
                                selectedId: Workspace.pinOwner("pinnedTask", root.wCfg).profileId === AppController.activeProfileId
                                            ? String(root.wCfg.taskId || "") : ""
                                onPicked: id => root._setCfg(Workspace.pinConfig("pinnedTask", id))
                            }
                        }
                        ToggleRow { label: I18n.t("ws.cardField.timer"); checked: root.wCfg.showTimer !== false; onToggled: (n) => root._setCfg({ showTimer: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.checklist"); checked: root.wCfg.showChecklist !== false; onToggled: (n) => root._setCfg({ showChecklist: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.branchPr"); checked: root.wCfg.showBranch !== false; onToggled: (n) => root._setCfg({ showBranch: n }) }
                    }

                    // quickAdd
                    ColumnLayout {
                        visible: root.wType === "quickAdd"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        InspectorLabel { text: I18n.t("ws.insp.defaultStatus") }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: AppController.statuses || []
                                delegate: PillButton {
                                    id: qaSt
                                    required property var modelData
                                    small: true
                                    selected: String(root.wCfg.defaultStatus || "todo") === String(qaSt.modelData.id)
                                    Accessible.checkable: true
                                    Accessible.checked: selected
                                    text: String(qaSt.modelData.name || qaSt.modelData.id)
                                    onClicked: root._setCfg({ defaultStatus: String(qaSt.modelData.id) })
                                }
                            }
                        }
                        InspectorLabel { text: I18n.t("ws.cardField.priority") }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: ["", "P0", "P1", "P2", "P3"]
                                delegate: PillButton {
                                    id: qaPri
                                    required property string modelData
                                    Layout.fillWidth: true
                                    small: true
                                    selected: String(root.wCfg.defaultPriority || "") === qaPri.modelData
                                    Accessible.checkable: true
                                    Accessible.checked: selected
                                    text: qaPri.modelData || "—"
                                    onClicked: root._setCfg({ defaultPriority: qaPri.modelData })
                                }
                            }
                        }
                    }

                    // inProgress / deadlines / waits
                    ColumnLayout {
                        visible: root.wType === "inProgress" || root.wType === "deadlines" || root.wType === "waits"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        StepperRow { label: I18n.t("ws.insp.maxItems"); value: Number(root.wCfg.maxItems || 10); minVal: 3; maxVal: 25; onStepped: (n) => root._setCfg({ maxItems: n }) }
                        ToggleRow { visible: root.wType === "waits"; label: I18n.t("ws.insp.showAge"); checked: root.wCfg.showAge !== false; onToggled: n => root._setCfg({showAge:n}) }
                        ToggleRow { visible: root.wType !== "waits"; label: I18n.t("ws.cardField.key"); checked: root.wCfg.showKey !== false; onToggled: (n) => root._setCfg({ showKey: n }) }
                        ToggleRow { visible: root.wType === "inProgress"; label: I18n.t("ws.cardField.priority"); checked: root.wCfg.showPriority !== false; onToggled: (n) => root._setCfg({ showPriority: n }) }
                        ToggleRow { visible: root.wType === "deadlines"; label: I18n.t("ws.cardField.due"); checked: root.wCfg.showDue !== false; onToggled: (n) => root._setCfg({ showDue: n }) }
                    }

                    // dayPlan
                    ColumnLayout {
                        visible: root.wType === "dayPlan"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                selected: Number(root.wCfg.dayOffset || 0) === 0
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: I18n.t("ws.insp.dayToday")
                                onClicked: root._setCfg({ dayOffset: 0 })
                            }
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                selected: Number(root.wCfg.dayOffset || 0) === 1
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: I18n.t("ws.insp.dayTomorrow")
                                onClicked: root._setCfg({ dayOffset: 1 })
                            }
                        }
                        ToggleRow { label: I18n.t("ws.insp.showMeetings"); checked: root.wCfg.showMeetings !== false; onToggled: (n) => root._setCfg({ showMeetings: n }) }
                        ToggleRow { label: I18n.t("ws.insp.freeSlots"); checked: root.wCfg.showFreeSlots !== false; onToggled: n => root._setCfg({showFreeSlots:n}) }
                        ToggleRow { label: I18n.t("ws.insp.showTasks"); checked: root.wCfg.showTasks !== false; onToggled: (n) => root._setCfg({ showTasks: n }) }
                    }

                    // clock
                    ColumnLayout {
                        visible: root.wType === "clock"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.insp.clock24"); checked: root.wCfg.hour24 !== false; onToggled: (n) => root._setCfg({ hour24: n }) }
                        ToggleRow { label: I18n.t("ws.insp.clockSec"); checked: !!root.wCfg.showSeconds; onToggled: (n) => root._setCfg({ showSeconds: n }) }
                        ToggleRow { label: I18n.t("ws.insp.clockDate"); checked: root.wCfg.showDate !== false; onToggled: (n) => root._setCfg({ showDate: n }) }
                        DesktopField {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: I18n.t("ws.insp.greetingPh")
                            text: String(root.wCfg.greeting || "")
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ greeting: text })
                        }
                    }

                    // focusTimer / miniCalendar / gitStatus
                    ColumnLayout {
                        visible: root.wType === "focusTimer"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.insp.showIdlePicker"); checked: root.wCfg.showIdlePicker !== false; onToggled: (n) => root._setCfg({ showIdlePicker: n }) }
                        ToggleRow { label: I18n.t("ws.cardField.checklist"); checked: root.wCfg.showChecklist !== false; onToggled: n => root._setCfg({ showChecklist: n }) }
                    }
                    ColumnLayout {
                        visible: root.wType === "miniCalendar"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.insp.fromMonday"); checked: root.wCfg.mondayFirst === true; onToggled: n => root._setCfg({mondayFirst:n}) }
                        ToggleRow { label: I18n.t("ws.insp.showDots"); checked: root.wCfg.showDots !== false; onToggled: (n) => root._setCfg({ showDots: n }) }
                    }
                    ColumnLayout {
                        visible: root.wType === "gitStatus"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.insp.showSyncBtn"); checked: root.wCfg.showSyncBtn !== false; onToggled: (n) => root._setCfg({ showSyncBtn: n }) }
                        ToggleRow { label: I18n.t("ws.insp.showBranchCount"); checked: root.wCfg.showBranchCount !== false; onToggled: (n) => root._setCfg({ showBranchCount: n }) }
                    }

                    // pulse
                    ColumnLayout {
                        visible: root.wType === "pulse"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.pulse.active"); checked: root.wCfg.showProg !== false; onToggled: (n) => root._setCfg({ showProg: n }) }
                        ToggleRow { label: I18n.t("ws.pulse.open"); checked: root.wCfg.showOpen !== false; onToggled: (n) => root._setCfg({ showOpen: n }) }
                        ToggleRow { label: I18n.t("ws.pulse.overdue"); checked: !!root.wCfg.showOverdue; onToggled: n => root._setCfg({showOverdue:n}) }
                        ToggleRow { label: I18n.t("ws.pulse.done"); checked: root.wCfg.showDone !== false; onToggled: (n) => root._setCfg({ showDone: n }) }
                        ToggleRow { label: I18n.t("ws.pulse.tracked"); checked: root.wCfg.showMins !== false; onToggled: (n) => root._setCfg({ showMins: n }) }
                    }

                    // progressRing
                    ColumnLayout {
                        visible: root.wType === "progressRing"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        InspectorLabel { text: I18n.t("ws.insp.metric") }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: [
                                    { id: "doneToday",  label: I18n.t("ws.insp.m.doneToday") },
                                    { id: "p0p1Open",   label: I18n.t("ws.insp.m.p0p1") },
                                    { id: "focusMins",  label: I18n.t("ws.insp.m.focusMins") }
                                ]
                                delegate: PillButton {
                                    id: mBtn
                                    required property var modelData
                                    small: true
                                    selected: String(root.wCfg.metric || "doneToday") === mBtn.modelData.id
                                    Accessible.checkable: true
                                    Accessible.checked: selected
                                    text: mBtn.modelData.label
                                    onClicked: root._setCfg({ metric: mBtn.modelData.id })
                                }
                            }
                        }
                        StepperRow { label: I18n.t("ws.insp.target"); value: Number(root.wCfg.target || 5); minVal: 1; maxVal: 240; onStepped: (n) => root._setCfg({ target: n }) }
                    }

                    // scratchpad
                    ColumnLayout {
                        visible: root.wType === "scratchpad"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.insp.monoFont"); checked: root.wCfg.monoFont !== false; onToggled: (n) => root._setCfg({ monoFont: n }) }
                        ToggleRow { label: I18n.t("ws.insp.showExtract"); checked: root.wCfg.showExtract !== false; onToggled: (n) => root._setCfg({ showExtract: n }) }
                    }

                    // note
                    ColumnLayout {
                        visible: root.wType === "note"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        InspectorLabel { text: I18n.t("ws.insp.pickNote") }
                        PillButton {
                            id: pinNoteButton
                            objectName: "studio-choose-noteId"
                            Layout.fillWidth: true
                            small: true
                            text: pinNote.title
                            onClicked: pinNote.showAt(pinNoteButton)
                            WorkItemPicker {
                                id: pinNote
                                notes: true
                                selectedId: Workspace.pinOwner("note", root.wCfg).profileId === AppController.activeProfileId
                                            ? String(root.wCfg.noteId || "") : ""
                                onPicked: id => root._setCfg(Workspace.pinConfig("note", id))
                            }
                        }
                    }

                    // people
                    ColumnLayout {
                        visible: root.wType === "people"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ToggleRow { label: I18n.t("ws.insp.onlyTodo"); checked: String(root.wCfg.filterMode || "todo") === "todo"; onToggled: (n) => root._setCfg({ filterMode: n ? "todo" : "all" }) }
                        ToggleRow { label: I18n.t("ws.insp.showWroteBtn"); checked: root.wCfg.showWroteBtn !== false; onToggled: (n) => root._setCfg({ showWroteBtn: n }) }
                    }

                    // actionButton
                    ColumnLayout {
                        visible: root.wType === "actionButton"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        DesktopField {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: I18n.t("ws.insp.btnLabelPh")
                            text: String(root.wCfg.label || "")
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ label: text })
                        }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: [
                                    { id: "task.new",     label: I18n.t("ws.act.newTask") },
                                    { id: "dailyNote",    label: I18n.t("ws.act.dailyNote") },
                                    { id: "sync.git",     label: I18n.t("ws.act.gitSync") },
                                    { id: "theme.toggle", label: I18n.t("ws.act.theme") },
                                    { id: "openView",     label: I18n.t("ws.act.openView") },
                                    { id: "openUrl",      label: I18n.t("ws.act.openUrl") }
                                ]
                                delegate: PillButton {
                                    id: actPick
                                    required property var modelData
                                    small: true
                                    selected: String(root.wCfg.action || "task.new") === actPick.modelData.id
                                    Accessible.checkable: true
                                    Accessible.checked: selected
                                    text: actPick.modelData.label
                                    onClicked: {
                                        const next = actPick.modelData.id;
                                        const patch = { action: next };
                                        if (next === "openView" && (!root.wCfg.target || WP.webLink(root.wCfg.target))) patch.target = "today";
                                        if (next === "openUrl" && !WP.webLink(root.wCfg.target)) patch.target = "";
                                        root._setCfg(patch);
                                    }
                                }
                            }
                        }
                        AppComboBox {
                            id: actionView
                            visible: root.wType === "actionButton" && root.wCfg.action === "openView"
                            Layout.fillWidth: true
                            model: Workspace.linkDestinations
                            textRole: "label"
                            valueRole: "target"
                            Accessible.name: I18n.t("ws.act.openView")
                            currentIndex: {
                                const raw = String(root.wCfg.target || "");
                                const t = Workspace.linkTarget(raw.includes(":") ? raw : "view:" + raw);
                                return Workspace.linkDestinations.findIndex(entry => entry.target === t);
                            }
                            onActivated: index => root._setCfg({ target: Workspace.linkDestinations[index].target })
                        }
                        DesktopField {
                            visible: root.wType === "actionButton" && root.wCfg.action === "openUrl"
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: "https://…"
                            Accessible.name: I18n.t("ws.act.openUrl")
                            text: visible ? String(root.wCfg.target || "") : ""
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ target: text })
                        }
                        Text {
                            visible: root.wType === "actionButton" &&
                                ((root.wCfg.action === "openUrl" && !WP.webLink(root.wCfg.target))
                                  || (root.wCfg.action === "openView" && actionView.currentIndex < 0))
                            Layout.fillWidth: true
                            text: I18n.t("ws.links.invalid")
                            color: Theme.warning
                            wrapMode: Text.Wrap
                            font.pixelSize: Theme.fsXs
                        }
                    }

                    // Keep the delegate identity stable while the text changes.
                    ColumnLayout {
                        id: shortcuts
                        visible: root.wType === "quickLinks"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        readonly property var links: root.wType === "quickLinks" ? WP.sequence(root.wCfg.items, []) : []
                        readonly property var options: [{target:"url", label:I18n.t("ws.act.openUrl")}].concat(Workspace.linkDestinations)
                        function setLink(index, patch) {
                            if (index < 0 || index > links.length) return;
                            const copy = links.slice();
                            copy[index] = Object.assign({}, copy[index] || {}, patch);
                            root._setCfg({items:copy});
                        }
                        function move(index, delta) {
                            if (index < 0 || index >= links.length) return;
                            const copy = links.slice();
                            const remove = copy.splice(index, 1)[0];
                            if (delta) copy.splice(index+delta,0,remove);
                            root._setCfg({items:copy});
                        }
                        Repeater {
                            model: shortcuts.links.length
                            delegate: ColumnLayout {
                                id: linkEditor
                                required property int index
                                readonly property var entry: shortcuts.links[index] || ({})
                                readonly property string address: String(entry.target || "")
                                readonly property bool web: !address.startsWith("page:") && !address.startsWith("view:")
                                readonly property bool valid: !!Workspace.linkInfo(address)
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        Layout.fillWidth: true
                                        text: I18n.t("ws.links.item").arg(linkEditor.index + 1)
                                        color: Theme.textMuted
                                        font.pixelSize: Theme.fsXs
                                    }
                                    PillButton {
                                        small: true
                                        text: "↑"
                                        enabled: linkEditor.index > 0
                                        actionHint: I18n.t("ws.insp.moveUp")
                                        onClicked: shortcuts.move(linkEditor.index,-1)
                                    }
                                    PillButton {
                                        small: true
                                        text: "↓"
                                        enabled: linkEditor.index < shortcuts.links.length - 1
                                        actionHint: I18n.t("ws.insp.moveDown")
                                        onClicked: shortcuts.move(linkEditor.index,1)
                                    }
                                    PillButton {
                                        small: true
                                        text: "×"
                                        actionHint: I18n.t("common.delete")
                                        onClicked: shortcuts.move(linkEditor.index,0)
                                    }
                                }
                                DesktopField {
                                    objectName: "studio-link-label-" + linkEditor.index
                                    Layout.fillWidth: true
                                    implicitHeight: Theme.px(30)
                                    placeholderText: linkEditor.valid && !linkEditor.web
                                                     ? I18n.t("ws.links.autoName") : I18n.t("ws.insp.btnLabelPh")
                                    Accessible.name: I18n.t("ws.insp.btnLabelPh")
                                    text: String(linkEditor.entry.label || "")
                                    color: Theme.text
                                    font.pixelSize: Theme.fsSm
                                    background: FieldFrame {}
                                    onTextEdited: shortcuts.setLink(linkEditor.index, { label: text, customLabel: !!text })
                                }
                                AppComboBox {
                                    objectName: "studio-link-kind-" + linkEditor.index
                                    Layout.fillWidth: true
                                    model: shortcuts.options
                                    textRole: "label"
                                    valueRole: "target"
                                    Accessible.name: I18n.t("ws.links.destination")
                                    currentIndex: linkEditor.web ? 0 : shortcuts.options.findIndex(entry => entry.target === Workspace.linkTarget(linkEditor.address))
                                    onActivated: i => {
                                        const next = i === 0 ? "" : shortcuts.options[i].target;
                                        shortcuts.setLink(linkEditor.index, { target: next });
                                    }
                                }
                                DesktopField {
                                    objectName: "studio-link-url-" + linkEditor.index
                                    Layout.fillWidth: true
                                    implicitHeight: Theme.px(30)
                                    visible: linkEditor.web
                                    placeholderText: "https://…"
                                    Accessible.name: I18n.t("ws.act.openUrl")
                                    text: visible ? linkEditor.address : ""
                                    color: Theme.text
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                    background: FieldFrame {}
                                    onTextEdited: shortcuts.setLink(linkEditor.index,{target:text})
                                }
                                Text {
                                    visible: !linkEditor.valid
                                    Layout.fillWidth: true
                                    text: I18n.t("ws.links.invalid")
                                    color: Theme.warning
                                    wrapMode: Text.Wrap
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                        }
                        PillButton {
                            objectName: "studio-add-link"
                            Layout.fillWidth: true
                            text: I18n.t("ws.links.add")
                            small: true
                            onClicked: shortcuts.setLink(shortcuts.links.length,{label:"",target:"view:today"})
                        }
                    }

                    // banner
                    ColumnLayout {
                        visible: root.wType === "banner"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(112)
                            radius: Theme.radiusMd
                            color: Theme.bg2
                            border.width: 1
                            border.color: Theme.border
                            QQC.TextArea {
                                selectByMouse: true
                                id: inspectorArea
                                objectName: "ws-banner-body"
                                textFormat: TextEdit.PlainText
                                clip: true
                                Keys.onPressed: (event) => { DesktopKeys.atEdge(inspectorArea, event); }
                                QQC.ContextMenu.menu: TextEditMenu { editor: inspectorArea }
                                anchors.fill: parent
                                anchors.margins: Theme.spXs
                                wrapMode: TextEdit.Wrap
                                placeholderText: I18n.t("ws.widget.banner.bodyPh")
                                text: String(root.wCfg.body || "")
                                color: Theme.text
                                placeholderTextColor: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                background: null
                                onTextChanged: if (activeFocus && visible && root.wType === "banner"
                                        && text !== String(root.wCfg.body || "")) root._setCfg({ body: text })
                            }
                        }
                    }

                    // imageWidget
                    ColumnLayout {
                        visible: root.wType === "imageWidget"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            PillButton {
                                objectName: "ws-choose-image"
                                small: true
                                text: I18n.t("ws.look.pickImage")
                                enabled: !Workspace.fileBusy
                                onClicked: Workspace.chooseImage(root.pageId, root.wId)
                            }
                            PillButton {
                                visible: String(root.wCfg.imageUrl || "").length > 0
                                small: true
                                text: I18n.t("ws.look.clearImage")
                                onClicked: root._setCfg({ imageUrl: "" })
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                selected: String(root.wCfg.fit || "cover") === "cover"
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: I18n.t("ws.studio.cover")
                                onClicked: root._setCfg({ fit: "cover" })
                            }
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                selected: String(root.wCfg.fit || "cover") === "contain"
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: I18n.t("ws.studio.contain")
                                onClicked: root._setCfg({ fit: "contain" })
                            }
                        }
                        ToggleRow { label: I18n.t("ws.insp.circleFrame"); checked: !!root.wCfg.circleFrame; onToggled: (n) => root._setCfg({ circleFrame: n }) }
                        DesktopField {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: I18n.t("ws.insp.captionPh")
                            text: String(root.wCfg.caption || "")
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ caption: text })
                        }
                    }

                    // divider
                    ColumnLayout {
                        visible: root.wType === "divider"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            PillButton {
                                Layout.fillWidth: true; small: true
                                selected: String(root.wCfg.orientation || "horizontal") === "horizontal"
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: I18n.t("ws.insp.horizontal")
                                onClicked: root._setCfg({ orientation: "horizontal" })
                            }
                            PillButton {
                                Layout.fillWidth: true; small: true
                                selected: String(root.wCfg.orientation || "horizontal") === "vertical"
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: I18n.t("ws.insp.vertical")
                                onClicked: root._setCfg({ orientation: "vertical" })
                            }
                        }
                        StepperRow { label: I18n.t("ws.insp.thickness"); value: Number(root.wCfg.thickness || 1); minVal: 1; maxVal: 6; onStepped: (n) => root._setCfg({ thickness: n }) }
                        DesktopField {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: I18n.t("ws.insp.captionPh")
                            text: String(root.wCfg.label || "")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ label: text })
                        }
                    }
                }

                // ═══════ TAB 1: STYLE & GEOMETRY ═══════
                ColumnLayout {
                    visible: root.isWidget && root.activeTab === 1
                    Layout.fillWidth: true
                    spacing: Theme.spMd

                    InspectorLabel { text: I18n.t("ws.insp.surface") }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: [
                                { id: "theme",       label: I18n.t("ws.insp.surf.theme") },
                                { id: "filled",      label: I18n.t("ws.look.surfaces.filled") },
                                { id: "glass",       label: I18n.t("ws.insp.surf.glass") },
                                { id: "outlined",    label: I18n.t("ws.look.surfaces.outlined") },
                                { id: "transparent", label: I18n.t("ws.insp.surf.transparent") }
                            ]
                            delegate: PillButton {
                                id: sfBtn
                                required property var modelData
                                objectName: "ws-insp-surf-" + sfBtn.modelData.id
                                small: true
                                selected: String(root.wStyle.surface || "theme") === sfBtn.modelData.id
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: sfBtn.modelData.label
                                onClicked: root._setStyle({ surface: sfBtn.modelData.id })
                            }
                        }
                    }

                    // Card opacity
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("ws.insp.cardOpacity") + ": " + Math.round(Number(root.wStyle.opacity !== undefined ? root.wStyle.opacity : 1.0) * 100) + "%"
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                        QQC.Slider {
                            Layout.fillWidth: true
                            from: 0.1; to: 1.0; stepSize: 0.05
                            value: Number(root.wStyle.opacity !== undefined ? root.wStyle.opacity : 1.0)
                            onMoved: root._setStyle({ opacity: Math.round(value * 100) / 100 })
                        }
                    }

                    // Accent color swatches + left stripe
                    InspectorLabel { text: I18n.t("ws.insp.accent") }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        Repeater {
                            model: WP.ACCENT_SWATCHES
                            delegate: Rectangle {
                                id: swBox
                                required property string modelData
                                objectName: "ws-insp-swatch-" + (swBox.modelData.length ? swBox.modelData.slice(1) : "none")
                                readonly property bool sel: String(root.wStyle.accentColor || "") === swBox.modelData
                                width: Theme.px(22); height: Theme.px(22)
                                radius: 11
                                color: swBox.modelData.length > 0 ? swBox.modelData : Theme.surfaceCard
                                border.width: swBox.sel ? 2 : 1
                                border.color: swBox.sel ? Theme.text : Theme.borderStrong
                                Text {
                                    visible: swBox.modelData.length === 0
                                    anchors.centerIn: parent
                                    textFormat: Text.PlainText
                                    text: "∅"
                                    color: Theme.textDim
                                    font.pixelSize: Theme.fsXs
                                }
                                ClickArea { id: swCA; label: swBox.modelData || I18n.t("ws.studio.themeColor"); onActivated: root._setStyle({ accentColor: swBox.modelData }) }
                            }
                        }
                    }
                    ToggleRow { label: I18n.t("ws.insp.accentBar"); checked: !!root.wStyle.accentBar; onToggled: (n) => root._setStyle({ accentBar: n }) }

                    // Radius mode & text scale
                    InspectorLabel { text: I18n.t("ws.look.corners") }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: [
                                { id: "theme",  label: I18n.t("ws.insp.surf.theme") },
                                { id: "sharp",  label: I18n.t("ws.look.corners.sharp") },
                                { id: "normal", label: I18n.t("ws.look.corners.normal") },
                                { id: "soft",   label: I18n.t("ws.look.corners.soft") },
                                { id: "pill",   label: I18n.t("ws.studio.pill") }
                            ]
                            delegate: PillButton {
                                id: radBtn
                                required property var modelData
                                small: true
                                selected: String(root.wStyle.radiusMode || "theme") === radBtn.modelData.id
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: radBtn.modelData.label
                                onClicked: root._setStyle({ radiusMode: radBtn.modelData.id })
                            }
                        }
                    }

                    InspectorLabel { text: I18n.t("ws.insp.textScale") }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: ["sm", "md", "lg", "xl"]
                            delegate: PillButton {
                                id: tsBtn
                                required property string modelData
                                Layout.fillWidth: true; small: true
                                selected: String(root.wStyle.textScale || "md") === tsBtn.modelData
                                Accessible.checkable: true
                                Accessible.checked: selected
                                text: tsBtn.modelData.toUpperCase()
                                onClicked: root._setStyle({ textScale: tsBtn.modelData })
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

                    // Exact Free Geometry & Layers
                    InspectorLabel { text: I18n.t("ws.insp.geometry") }
                    StepperRow {
                        label: I18n.t("ws.studio.left")
                        enabled: !root.wStyle.locked
                        value: Math.round(Number(root.wData.x || 0) * 100)
                        minVal: 0
                        maxVal: Math.max(0, 100 - Math.round(Number(root.wData.w || 0.333) * 100))
                        step: 2
                        suffix: "%"
                        onStepped: (n) => root._setGeom({ x: WP._round4(n / 100.0) })
                    }
                    StepperRow {
                        label: I18n.t("ws.studio.top")
                        enabled: !root.wStyle.locked
                        value: Math.round(Number(root.wData.y || 0))
                        minVal: 0
                        maxVal: 16777215
                        step: 16
                        onStepped: (n) => root._setGeom({ y: n })
                    }
                    StepperRow {
                        label: I18n.t("ws.studio.width")
                        enabled: !root.wStyle.locked
                        value: Math.round(Number(root.wData.w || 0.333) * 100)
                        minVal: 8
                        maxVal: 100
                        step: 2
                        suffix: "%"
                        onStepped: (n) => {
                            const nw = WP._round4(n / 100.0);
                            const curX = Number(root.wData.x || 0);
                            const nx = curX + nw > 1.0 ? WP._round4(Math.max(0, 1.0 - nw)) : curX;
                            root._setGeom({ x: nx, w: nw });
                        }
                    }
                    StepperRow {
                        label: I18n.t("ws.studio.height")
                        enabled: !root.wStyle.locked
                        value: Math.round(Number(root.wData.h || 200))
                        minVal: WP.minWidgetPxH(root.wType)
                        maxVal: 1800
                        step: 16
                        onStepped: (n) => root._setGeom({ h: n })
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        PillButton { Layout.fillWidth: true; small: true; text: I18n.t("ws.insp.layerBack"); onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "back") }
                        PillButton { Layout.fillWidth: true; small: true; text: "↓"; actionHint: I18n.t("ws.insp.moveDown"); onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "down") }
                        PillButton { Layout.fillWidth: true; small: true; text: "↑"; actionHint: I18n.t("ws.insp.moveUp"); onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "up") }
                        PillButton { Layout.fillWidth: true; small: true; text: I18n.t("ws.insp.layerFront"); onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "front") }
                    }

                    ToggleRow { label: I18n.t("ws.insp.locked"); checked: !!root.wStyle.locked; onToggled: (n) => root._setStyle({ locked: n }) }
                }
            }
        }
    }
}
