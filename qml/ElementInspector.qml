pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// Floating draggable characteristics inspector for whichever widget is selected
// in Workspace Studio Edit Mode. Docks to the horizontal side opposite the
// selected widget so it never occludes what the user is editing.
Rectangle {
    id: root
    objectName: "ws-element-inspector"

    property string pageId: ""
    property var widget: null
    property int gridCols: 24
    property real anchorCenterX: 0
    property int activeTab: 0 // 0=Content, 1=Style & Geometry

    property bool _manualPos: false
    property real _manualX: Theme.spLg
    property real _manualY: Theme.spLg

    readonly property var wData: root.widget || ({})
    readonly property var wCfg: root.wData.config || ({})
    readonly property var wStyle: root.wData.style || WP.DEFAULT_WIDGET_STYLE
    readonly property string wType: String(root.wData.type || "")
    readonly property string wId: String(root.wData.id || "")

    onWIdChanged: {
        root._manualPos = false;
    }

    visible: Workspace.editMode && root.widget !== null
    width: Math.min(Theme.px(336), parent ? Math.max(Theme.px(260), parent.width * 0.44) : Theme.px(336))
    readonly property int _maxH: Math.min(Theme.px(580), parent ? Math.max(Theme.px(300), parent.height - 2 * Theme.spLg) : Theme.px(580))
    height: Math.min(root._maxH, Math.max(Theme.px(280), inspOuterCol.implicitHeight + 2 * Theme.spMd))
    x: {
        const pw = parent ? parent.width : 1000;
        if (root._manualPos) return Math.max(Theme.spSm, Math.min(pw - width - Theme.spSm, root._manualX));
        return root.anchorCenterX < pw * 0.5 ? (pw - width - Theme.spLg) : Theme.spLg;
    }
    y: {
        const ph = parent ? parent.height : 700;
        if (root._manualPos) return Math.max(Theme.spSm, Math.min(ph - height - Theme.spSm, root._manualY));
        return Math.max(Theme.spLg, Math.round((ph - height) * 0.35));
    }
    z: 700
    radius: Theme.radiusXl
    color: Theme.panel
    border.width: 1
    border.color: Theme.borderStrong
    clip: true

    // Absorb pointer events inside the inspector
    MouseArea { anchors.fill: parent; z: -1 }

    FileDialog {
        id: assetDialog
        fileMode: FileDialog.OpenFile
        nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp)"]
        onAccepted: {
            const res = AppController.importWorkspaceAsset(assetDialog.selectedFile);
            if (res && res.ok) root._setCfg({ imageUrl: String(res.imageUrl || "") });
            else if (res && res.error) AppController.showToast(String(res.error));
        }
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
        if (!root.wId.length) return;
        Workspace.updateWidget(root.pageId, root.wId, patch);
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
            elide: Text.ElideRight
            text: trRoot.label
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        AppSwitch {
            checked: trRoot.checked
            onToggled: trRoot.toggled(!trRoot.checked)
        }
    }

    component StepperRow: RowLayout {
        id: srRoot
        property string label: ""
        property int value: 0
        property int minVal: 0
        property int maxVal: 100
        signal stepped(int nextVal)
        Layout.fillWidth: true
        spacing: Theme.spXs
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: srRoot.label
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            small: true
            text: "−"
            onClicked: srRoot.stepped(Math.max(srRoot.minVal, srRoot.value - 1))
        }
        Text {
            Layout.preferredWidth: Theme.px(32)
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: String(srRoot.value)
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            small: true
            text: "+"
            onClicked: srRoot.stepped(Math.min(srRoot.maxVal, srRoot.value + 1))
        }
    }

    ColumnLayout {
        id: inspOuterCol
        anchors.fill: parent
        anchors.margins: Theme.spMd
        spacing: Theme.spSm

        // Draggable header bar
        RowLayout {
            id: inspHeader
            Layout.fillWidth: true
            spacing: Theme.spXs

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Theme.px(28)
                color: "transparent"
                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.spXs
                    Icon {
                        name: String(WP.catalogEntry(root.wType).icon || "columns")
                        size: Theme.iconSize
                        color: Theme.accentStrong
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        text: root.wType ? I18n.t("ws.widget." + root.wType) : ""
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwHeading
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    property real startX: 0
                    property real startY: 0
                    property real origX: 0
                    property real origY: 0
                    onPressed: (m) => {
                        const pt = mapToItem(root.parent, m.x, m.y);
                        startX = pt.x; startY = pt.y;
                        origX = root.x; origY = root.y;
                    }
                    onPositionChanged: (m) => {
                        if (!pressed) return;
                        const pt = mapToItem(root.parent, m.x, m.y);
                        root._manualX = origX + (pt.x - startX);
                        root._manualY = origY + (pt.y - startY);
                        root._manualPos = true;
                    }
                }
            }

            PillButton {
                objectName: "ws-insp-dup"
                small: true
                text: I18n.t("ws.insp.dupShort")
                onClicked: Workspace.duplicateWidget(root.pageId, root.wId)
            }
            PillButton {
                objectName: "ws-insp-del"
                small: true
                text: "×"
                onClicked: Workspace.removeWidget(root.pageId, root.wId)
            }
            PillButton {
                objectName: "ws-insp-close"
                small: true
                text: "✕"
                onClicked: Workspace.selectWidget("")
            }
        }

        // 2-tab switcher: Content | Style & Size
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.sp2xs
            PillButton {
                objectName: "ws-insp-tab-content"
                Layout.fillWidth: true
                small: true
                primary: root.activeTab === 0
                solid: root.activeTab === 0 && Style.fills
                text: I18n.t("ws.insp.tab.content")
                onClicked: root.activeTab = 0
            }
            PillButton {
                objectName: "ws-insp-tab-style"
                Layout.fillWidth: true
                small: true
                primary: root.activeTab === 1
                solid: root.activeTab === 1 && Style.fills
                text: I18n.t("ws.insp.tab.style")
                onClicked: root.activeTab = 1
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

        // Body
        QQC.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: inspBodyCol.implicitHeight
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

            ColumnLayout {
                id: inspBodyCol
                width: root.width - 2 * Theme.spMd - Theme.spXs
                spacing: Theme.spMd

                // ═══════ TAB 0: CONTENT ═══════
                ColumnLayout {
                    visible: root.activeTab === 0
                    Layout.fillWidth: true
                    spacing: Theme.spSm

                    // Common header properties
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.t("ws.insp.headerSection")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    QQC.TextField {
                        id: customTitleField
                        objectName: "ws-insp-title"
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(30)
                        placeholderText: I18n.t("ws.insp.titlePh")
                        text: String(root.wStyle.title || "")
                        color: Theme.text
                        placeholderTextColor: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        background: FieldFrame {}
                        onTextEdited: root._setStyle({ title: text })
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
                                ClickArea { id: icCA; label: icChip.modelData || "none"; onActivated: root._setStyle({ icon: icChip.modelData }) }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                    // ── Type-specific characteristics ──
                    // statusColumn
                    ColumnLayout {
                        visible: root.wType === "statusColumn"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.status"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: AppController.statuses || []
                                delegate: PillButton {
                                    id: stBtn
                                    required property var modelData
                                    small: true
                                    primary: String(root.wCfg.statusId || "prog") === String(stBtn.modelData.id)
                                    solid: primary && Style.fills
                                    text: String(stBtn.modelData.name || stBtn.modelData.id)
                                    onClicked: root._setCfg({ statusId: String(stBtn.modelData.id) })
                                }
                            }
                        }
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.sort"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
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
                                    primary: String(root.wCfg.sortBy || "manual") === sortP.modelData.id
                                    solid: primary && Style.fills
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
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.query"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        QQC.TextField {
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
                        visible: root.wType === "miniBoard"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.boardCols"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        Repeater {
                            model: AppController.statuses || []
                            delegate: ToggleRow {
                                id: mbSt
                                required property var modelData
                                readonly property var activeList: Array.isArray(root.wCfg.statuses) ? root.wCfg.statuses : ["todo", "prog", "rev"]
                                label: String(mbSt.modelData.name || mbSt.modelData.id)
                                checked: mbSt.activeList.indexOf(String(mbSt.modelData.id)) >= 0
                                onToggled: (next) => {
                                    const sid = String(mbSt.modelData.id);
                                    let arr = mbSt.activeList.slice();
                                    if (next && arr.indexOf(sid) < 0) arr.push(sid);
                                    else if (!next) arr = arr.filter(x => x !== sid);
                                    if (arr.length > 0) root._setCfg({ statuses: arr });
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
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.pickTask"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        Repeater {
                            model: (root.wType === "pinnedTask" && root.visible) ? AppController.queryTasksForWidget("is:open", 10) : []
                            delegate: PillButton {
                                id: ptPick
                                required property var modelData
                                Layout.fillWidth: true
                                small: true
                                primary: String(root.wCfg.taskId || "") === String(ptPick.modelData.id)
                                solid: primary && Style.fills
                                text: String(ptPick.modelData.key) + " · " + String(ptPick.modelData.title)
                                onClicked: root._setCfg({ taskId: String(ptPick.modelData.id) })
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
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.defaultStatus"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        Flow {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Repeater {
                                model: AppController.statuses || []
                                delegate: PillButton {
                                    id: qaSt
                                    required property var modelData
                                    small: true
                                    primary: String(root.wCfg.defaultStatus || "todo") === String(qaSt.modelData.id)
                                    solid: primary && Style.fills
                                    text: String(qaSt.modelData.name || qaSt.modelData.id)
                                    onClicked: root._setCfg({ defaultStatus: String(qaSt.modelData.id) })
                                }
                            }
                        }
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.cardField.priority"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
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
                                    primary: String(root.wCfg.defaultPriority || "") === qaPri.modelData
                                    solid: primary && Style.fills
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
                                primary: Number(root.wCfg.dayOffset || 0) === 0
                                solid: primary && Style.fills
                                text: I18n.t("ws.insp.dayToday")
                                onClicked: root._setCfg({ dayOffset: 0 })
                            }
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                primary: Number(root.wCfg.dayOffset || 0) === 1
                                solid: primary && Style.fills
                                text: I18n.t("ws.insp.dayTomorrow")
                                onClicked: root._setCfg({ dayOffset: 1 })
                            }
                        }
                        ToggleRow { label: I18n.t("ws.insp.showMeetings"); checked: root.wCfg.showMeetings !== false; onToggled: (n) => root._setCfg({ showMeetings: n }) }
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
                        QQC.TextField {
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
                    }
                    ColumnLayout {
                        visible: root.wType === "miniCalendar"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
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
                        ToggleRow { label: I18n.t("ws.pulse.done"); checked: root.wCfg.showDone !== false; onToggled: (n) => root._setCfg({ showDone: n }) }
                        ToggleRow { label: I18n.t("ws.pulse.tracked"); checked: root.wCfg.showMins !== false; onToggled: (n) => root._setCfg({ showMins: n }) }
                    }

                    // progressRing
                    ColumnLayout {
                        visible: root.wType === "progressRing"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.metric"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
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
                                    primary: String(root.wCfg.metric || "doneToday") === mBtn.modelData.id
                                    solid: primary && Style.fills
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
                        Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.pickNote"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                        Repeater {
                            model: (root.wType === "note" && root.visible) ? (AppController.recentNotes(10) || []) : []
                            delegate: PillButton {
                                id: npBtn
                                required property var modelData
                                Layout.fillWidth: true
                                small: true
                                primary: String(root.wCfg.noteId || "") === String(npBtn.modelData.id)
                                solid: primary && Style.fills
                                text: String(npBtn.modelData.title || npBtn.modelData.id)
                                onClicked: root._setCfg({ noteId: String(npBtn.modelData.id) })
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
                        QQC.TextField {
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
                                    { id: "openUrl",      label: I18n.t("ws.act.openUrl") }
                                ]
                                delegate: PillButton {
                                    id: actPick
                                    required property var modelData
                                    small: true
                                    primary: String(root.wCfg.action || "task.new") === actPick.modelData.id
                                    solid: primary && Style.fills
                                    text: actPick.modelData.label
                                    onClicked: root._setCfg({ action: actPick.modelData.id })
                                }
                            }
                        }
                        QQC.TextField {
                            visible: String(root.wCfg.action || "") === "openUrl" || String(root.wCfg.action || "") === "openView"
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: "https://… or board / today"
                            text: String(root.wCfg.target || "")
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ target: text })
                        }
                    }

                    // banner
                    ColumnLayout {
                        visible: root.wType === "banner"
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        QQC.TextField {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            placeholderText: I18n.t("ws.widget.banner.headingPh")
                            text: String(root.wCfg.heading || "")
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            background: FieldFrame {}
                            onTextEdited: root._setCfg({ heading: text })
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(72)
                            radius: Theme.radiusMd
                            color: Theme.bg2
                            border.width: 1
                            border.color: Theme.border
                            QQC.TextArea {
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
                                onTextChanged: { if (text !== String(root.wCfg.body || "")) root._setCfg({ body: text }); }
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
                                small: true
                                text: I18n.t("ws.look.pickImage")
                                onClicked: assetDialog.open()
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
                                primary: String(root.wCfg.fit || "cover") === "cover"
                                solid: primary && Style.fills
                                text: "Cover"
                                onClicked: root._setCfg({ fit: "cover" })
                            }
                            PillButton {
                                Layout.fillWidth: true
                                small: true
                                primary: String(root.wCfg.fit || "cover") === "contain"
                                solid: primary && Style.fills
                                text: "Contain"
                                onClicked: root._setCfg({ fit: "contain" })
                            }
                        }
                        ToggleRow { label: I18n.t("ws.insp.circleFrame"); checked: !!root.wCfg.circleFrame; onToggled: (n) => root._setCfg({ circleFrame: n }) }
                        QQC.TextField {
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
                                primary: String(root.wCfg.orientation || "horizontal") === "horizontal"; solid: primary && Style.fills
                                text: I18n.t("ws.insp.horizontal")
                                onClicked: root._setCfg({ orientation: "horizontal" })
                            }
                            PillButton {
                                Layout.fillWidth: true; small: true
                                primary: String(root.wCfg.orientation || "horizontal") === "vertical"; solid: primary && Style.fills
                                text: I18n.t("ws.insp.vertical")
                                onClicked: root._setCfg({ orientation: "vertical" })
                            }
                        }
                        StepperRow { label: I18n.t("ws.insp.thickness"); value: Number(root.wCfg.thickness || 1); minVal: 1; maxVal: 6; onStepped: (n) => root._setCfg({ thickness: n }) }
                        QQC.TextField {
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
                    visible: root.activeTab === 1
                    Layout.fillWidth: true
                    spacing: Theme.spMd

                    Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.surface"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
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
                                primary: String(root.wStyle.surface || "theme") === sfBtn.modelData.id
                                solid: primary && Style.fills
                                text: sfBtn.modelData.label
                                onClicked: root._setStyle({ surface: sfBtn.modelData.id })
                            }
                        }
                    }

                    // Card opacity
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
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
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.accent"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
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
                                ClickArea { id: swCA; label: swBox.modelData || "default"; onActivated: root._setStyle({ accentColor: swBox.modelData }) }
                            }
                        }
                    }
                    ToggleRow { label: I18n.t("ws.insp.accentBar"); checked: !!root.wStyle.accentBar; onToggled: (n) => root._setStyle({ accentBar: n }) }

                    // Radius mode & text scale
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.look.corners"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: [
                                { id: "theme",  label: I18n.t("ws.insp.surf.theme") },
                                { id: "sharp",  label: I18n.t("ws.look.corners.sharp") },
                                { id: "normal", label: I18n.t("ws.look.corners.normal") },
                                { id: "soft",   label: I18n.t("ws.look.corners.soft") },
                                { id: "pill",   label: "Pill" }
                            ]
                            delegate: PillButton {
                                id: radBtn
                                required property var modelData
                                small: true
                                primary: String(root.wStyle.radiusMode || "theme") === radBtn.modelData.id
                                solid: primary && Style.fills
                                text: radBtn.modelData.label
                                onClicked: root._setStyle({ radiusMode: radBtn.modelData.id })
                            }
                        }
                    }

                    Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.textScale"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        Repeater {
                            model: ["sm", "md", "lg", "xl"]
                            delegate: PillButton {
                                id: tsBtn
                                required property string modelData
                                Layout.fillWidth: true; small: true
                                primary: String(root.wStyle.textScale || "md") === tsBtn.modelData
                                solid: primary && Style.fills
                                text: tsBtn.modelData.toUpperCase()
                                onClicked: root._setStyle({ textScale: tsBtn.modelData })
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

                    // Exact Geometry & Layers
                    Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.geometry"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
                    StepperRow { label: "X (Col)"; value: Number(root.wData.col || 0); minVal: 0; maxVal: Math.max(0, root.gridCols - Number(root.wData.w || 2)); onStepped: (n) => root._setGeom({ col: n }) }
                    StepperRow { label: "Y (Row)"; value: Number(root.wData.row || 0); minVal: 0; maxVal: 120; onStepped: (n) => root._setGeom({ row: n }) }
                    StepperRow { label: "W (Width)"; value: Number(root.wData.w || 4); minVal: 2; maxVal: root.gridCols - Number(root.wData.col || 0); onStepped: (n) => root._setGeom({ w: n }) }
                    StepperRow { label: "H (Height)"; value: Number(root.wData.h || 4); minVal: 1; maxVal: 24; onStepped: (n) => root._setGeom({ h: n }) }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        PillButton { Layout.fillWidth: true; small: true; text: I18n.t("ws.insp.layerBack"); onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "back") }
                        PillButton { Layout.fillWidth: true; small: true; text: "↓"; onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "down") }
                        PillButton { Layout.fillWidth: true; small: true; text: "↑"; onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "up") }
                        PillButton { Layout.fillWidth: true; small: true; text: I18n.t("ws.insp.layerFront"); onClicked: Workspace.setWidgetLayer(root.pageId, root.wId, "front") }
                    }

                    ToggleRow { label: I18n.t("ws.insp.locked"); checked: !!root.wStyle.locked; onToggled: (n) => root._setStyle({ locked: n }) }
                }
            }
        }
    }
}
