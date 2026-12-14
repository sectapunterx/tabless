pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// User-defined screen with a responsive 24-col (or legacy 12-col) free canvas:
// click any widget to select it and edit its characteristics in the floating
// ElementInspector, drag to move, resize with E / S / SE handles, or recover
// cleanly if all widgets were removed.
FocusScope {
    id: root
    objectName: "custom-dashboard-view"

    property string pageId: ""
    property int _rev: 0
    property int _previewCol: 0
    property int _previewRow: 0
    property int _previewW: 6
    property int _previewH: 4
    property bool _dragActive: false

    signal openTaskRequested(string taskId)
    signal openEventRequested(string eventId, var occurrence)
    signal openNoteRequested(string noteId)
    signal openCustomizerRequested()
    signal openSettingsRequested()
    signal newTaskInStatusRequested(string statusId)
    signal runCommandRequested(string cmd)
    signal openCustomPageRequested(string pageId)

    Timer {
        interval: 30000
        repeat: true
        running: root.visible
        onTriggered: root._rev++
    }
    Connections {
        target: AppController.tasks
        function onDataChanged() { root._rev++; }
        function onModelReset() { root._rev++; }
    }
    Connections {
        target: AppController.events
        function onDataChanged() { root._rev++; }
        function onModelReset() { root._rev++; }
    }
    Connections {
        target: AppController.notes
        function onDataChanged() { root._rev++; }
        function onModelReset() { root._rev++; }
    }
    Connections {
        target: AppController
        function onMrThreadsChanged() { root._rev++; }
        function onStatusesChanged() { root._rev++; }
    }

    readonly property var page: Workspace.customPageById(root.pageId)
    readonly property var widgets: root.page && root.page.widgets ? root.page.widgets : []
    readonly property var selectedWidget: Workspace.selectedWidget(root.pageId)
    readonly property int gridCols: root.page && Number(root.page.gridCols) === 12 ? 12 : 24
    readonly property bool singleCol: root.width < Theme.px(680)
    readonly property int gap: root.gridCols >= 24 ? Theme.spSm : Theme.spMd
    readonly property int rowH: root.gridCols >= 24 ? Theme.px(44) : Theme.px(72)
    readonly property int pad: Theme.sp2xl
    readonly property real gridW: Math.max(Theme.px(240), root.width - 2 * root.pad)
    readonly property real colW: root.singleCol ? root.gridW : (root.gridW - (root.gridCols - 1) * root.gap) / root.gridCols

    readonly property int maxRow: {
        let m = Workspace.editMode ? (root.gridCols >= 24 ? 14 : 8) : 6;
        for (let i = 0; i < root.widgets.length; i++) {
            const w = root.widgets[i];
            m = Math.max(m, Number(w.row || 0) + Number(w.h || 4));
        }
        return Workspace.editMode ? m + 3 : m;
    }

    readonly property var sortedWidgets: {
        const arr = root.widgets.slice();
        arr.sort((a, b) => {
            const dr = Number(a.row || 0) - Number(b.row || 0);
            return dr !== 0 ? dr : (Number(a.col || 0) - Number(b.col || 0));
        });
        return arr;
    }

    function _statusName(id: string) : string {
        const st = AppController.statuses || [];
        for (let i = 0; i < st.length; i++) {
            if (String(st[i].id) === id) return String(st[i].name || id);
        }
        return id;
    }

    function _widgetSurfaceColor(st) : color {
        const surf = String(st && st.surface ? st.surface : "theme");
        if (surf === "transparent") return "transparent";
        const alpha = (st && st.opacity !== undefined) ? Number(st.opacity) : 1.0;
        let base;
        if (surf === "glass") {
            base = Theme.surfaceCard;
            return Theme.withAlpha(base, Math.min(alpha, Workspace.hasBackground ? 0.68 : 0.78));
        }
        if (surf === "outlined") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.35 * alpha) : "transparent";
        }
        if (surf === "filled") {
            base = Theme.surfaceCard;
            return alpha < 0.99 || Workspace.hasBackground ? Theme.withAlpha(base, alpha * (Workspace.hasBackground ? 0.9 : 1.0)) : base;
        }
        // "theme": follow global Workspace.surfaceStyle
        if (Workspace.surfaceStyle === "minimal") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.68 * alpha) : "transparent";
        }
        if (Workspace.surfaceStyle === "outlined") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.55 * alpha) : "transparent";
        }
        const tAlpha = alpha * (Workspace.hasBackground ? 0.88 : 1.0);
        return tAlpha < 0.99 ? Theme.withAlpha(Theme.surfaceCard, tAlpha) : Theme.surfaceCard;
    }

    function _widgetBorderWidth(st, isSelected: bool) : int {
        if (isSelected && Workspace.editMode) return 2;
        if (Workspace.editMode) return 1;
        const surf = String(st && st.surface ? st.surface : "theme");
        if (surf === "transparent") return 0;
        if (surf === "outlined" || surf === "glass") return 1;
        if (surf === "filled") return Style.fills ? 0 : 1;
        if (Workspace.surfaceStyle === "outlined") return 1;
        if (Workspace.surfaceStyle === "minimal") return 0;
        return Style.fills ? 0 : 1;
    }

    function _widgetRadius(st) : int {
        const rm = String(st && st.radiusMode ? st.radiusMode : "theme");
        if (rm === "sharp") return 3;
        if (rm === "normal") return 10;
        if (rm === "soft") return 18;
        if (rm === "pill") return 26;
        return Theme.radiusXl;
    }

    function _widgetMargin(st) : int {
        const pm = String(st && st.paddingMode ? st.paddingMode : "normal");
        if (pm === "compact") return Theme.spSm;
        if (pm === "spacious") return Theme.spXl;
        return Theme.spMd;
    }

    function _fontScaleVal(st) : real {
        const ts = String(st && st.textScale ? st.textScale : "md");
        if (ts === "sm") return 0.88;
        if (ts === "lg") return 1.18;
        if (ts === "xl") return 1.4;
        return 1.0;
    }

    function _nudgeSelected(dx: int, dy: int, resizeMode: bool) : void {
        const w = root.selectedWidget;
        if (!w || !Workspace.editMode) return;
        const st = w.style || WP.DEFAULT_WIDGET_STYLE;
        if (st.locked && !resizeMode) return;
        if (resizeMode) {
            const minH = (w.type === "divider" || w.type === "actionButton" || w.type === "banner") ? 1 : 2;
            const nw = Math.max(2, Math.min(root.gridCols - Number(w.col || 0), Number(w.w || 4) + dx));
            const nh = Math.max(minH, Math.min(24, Number(w.h || 4) + dy));
            Workspace.updateWidget(root.pageId, String(w.id), { w: nw, h: nh });
        } else {
            const nc = Math.max(0, Math.min(root.gridCols - Number(w.w || 4), Number(w.col || 0) + dx));
            const nr = Math.max(0, Number(w.row || 0) + dy);
            Workspace.updateWidget(root.pageId, String(w.id), { col: nc, row: nr });
        }
    }

    Keys.onPressed: (e) => {
        if (!Workspace.editMode || !root.selectedWidget) return;
        const shift = (e.modifiers & Qt.ShiftModifier) !== 0;
        const ctrl = (e.modifiers & Qt.ControlModifier) !== 0;
        if (e.key === Qt.Key_Left) { root._nudgeSelected(-1, 0, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Right) { root._nudgeSelected(1, 0, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Up) { root._nudgeSelected(0, -1, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Down) { root._nudgeSelected(0, 1, shift); e.accepted = true; }
        else if (e.key === Qt.Key_Delete || e.key === Qt.Key_Backspace) {
            Workspace.removeWidget(root.pageId, String(root.selectedWidget.id));
            e.accepted = true;
        } else if (ctrl && e.key === Qt.Key_D) {
            Workspace.duplicateWidget(root.pageId, String(root.selectedWidget.id));
            e.accepted = true;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.pad
        spacing: Theme.spLg

        // Screen header
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            Icon {
                name: root.page ? (root.page.icon || "columns") : "columns"
                size: Theme.iconSize + 4
                color: Theme.textMuted
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.page ? (root.page.title || "") : ""
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsScreenTitle
                font.weight: Theme.fwScreenTitle
                elide: Text.ElideRight
            }
            PillButton {
                objectName: "custom-page-customize"
                text: Workspace.editMode ? I18n.t("ws.editing") : I18n.t("ws.customizeBtn")
                primary: Workspace.editMode
                solid: Workspace.editMode && Style.fills
                onClicked: {
                    if (Workspace.editMode) Workspace.cancelDraft();
                    else root.openCustomizerRequested();
                }
            }
        }

        // Empty-screen safe recovery (never locks the user out)
        Item {
            visible: root.widgets.length === 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            Rectangle {
                objectName: "custom-page-empty-recovery"
                anchors.centerIn: parent
                width: Math.min(parent.width - Theme.sp2xl, Theme.px(460))
                implicitHeight: emptyCol.implicitHeight + 2 * Theme.sp2xl
                radius: Theme.radiusXl
                color: root._widgetSurfaceColor(WP.DEFAULT_WIDGET_STYLE)
                border.width: 1
                border.color: Theme.borderStrong
                ColumnLayout {
                    id: emptyCol
                    anchors.fill: parent
                    anchors.margins: Theme.sp2xl
                    spacing: Theme.spMd
                    Text {
                        Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.WordWrap
                        text: I18n.t("ws.empty.title")
                        color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsLg; font.weight: Theme.fwHeading
                    }
                    Text {
                        Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.WordWrap
                        text: I18n.t("ws.empty.desc")
                        color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm
                    }
                    Flow {
                        Layout.fillWidth: true; Layout.topMargin: Theme.spXs; spacing: Theme.spSm
                        PillButton { objectName: "ws-recovery-customize"; primary: true; solid: Style.fills; text: I18n.t("ws.customizeBtn"); onClicked: root.openCustomizerRequested() }
                        PillButton { objectName: "ws-recovery-default"; text: I18n.t("ws.resetDefault"); onClicked: Workspace.resetToDefault(!Workspace.editMode) }
                        PillButton { objectName: "ws-recovery-settings"; text: I18n.t("sidebar.settings"); onClicked: root.openSettingsRequested() }
                    }
                }
            }
        }

        // Scrollable 24-col / 12-col free studio canvas
        QQC.ScrollView {
            id: gridScroll
            visible: root.widgets.length > 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

            Item {
                id: gridCanvas
                width: root.gridW
                height: root.singleCol
                        ? Math.max(gridScroll.height, stackCol.implicitHeight + Theme.sp2xl)
                        : Math.max(gridScroll.height, root.maxRow * (root.rowH + root.gap))

                // Background tap deselects active widget
                MouseArea {
                    anchors.fill: parent
                    z: 0
                    enabled: Workspace.editMode
                    onClicked: {
                        Workspace.selectWidget("");
                        root.forceActiveFocus();
                    }
                }

                // Subtle column guide overlay in Edit Mode
                Row {
                    visible: Workspace.editMode && !root.singleCol
                    anchors.fill: parent
                    spacing: root.gap
                    Repeater {
                        model: root.gridCols
                        delegate: Rectangle {
                            width: root.colW
                            height: gridCanvas.height
                            radius: Theme.radiusXs
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.withAlpha(Theme.border, 0.28)
                        }
                    }
                }

                // Live snap drop/resize highlight with geometry readout
                Rectangle {
                    id: dropPreview
                    visible: root._dragActive && !root.singleCol
                    z: 900
                    x: root._previewCol * (root.colW + root.gap)
                    y: root._previewRow * (root.rowH + root.gap)
                    width: root._previewW * root.colW + (root._previewW - 1) * root.gap
                    height: root._previewH * root.rowH + (root._previewH - 1) * root.gap
                    radius: Theme.radiusXl
                    color: Theme.withAlpha(Theme.accent, 0.14)
                    border.width: 2
                    border.color: Theme.accent
                    Rectangle {
                        anchors.top: parent.top; anchors.right: parent.right; anchors.margins: Theme.spXs
                        implicitWidth: prevT.implicitWidth + Theme.spSm; implicitHeight: prevT.implicitHeight + 4
                        radius: Theme.radiusSm; color: Theme.accent
                        Text {
                            id: prevT; anchors.centerIn: parent; textFormat: Text.PlainText
                            text: root._previewCol + "," + root._previewRow + " · " + root._previewW + "×" + root._previewH
                            color: Theme.textOnAccent; font.family: Theme.fontMono; font.pixelSize: Theme.fsXs
                        }
                    }
                }

                ColumnLayout {
                    id: stackCol
                    visible: root.singleCol
                    width: parent.width
                    spacing: root.gap
                }

                // Placed widgets (free layered placement + selection + E/S/SE resize)
                Repeater {
                    model: root.singleCol ? root.sortedWidgets : root.widgets
                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        required property int index
                        readonly property var wData: card.modelData
                        readonly property var wCfg: card.wData.config || ({})
                        readonly property var wStyle: card.wData.style || WP.DEFAULT_WIDGET_STYLE
                        readonly property bool isSelected: Workspace.editMode && Workspace.selectedWidgetId === String(card.wData.id || "")
                        readonly property int colSpan: Math.max(2, Math.min(root.gridCols, Number(card.wData.w || 6)))
                        readonly property int minH: (card.wData.type === "divider" || card.wData.type === "actionButton" || card.wData.type === "banner") ? 1 : 2
                        readonly property int rowSpan: Math.max(card.minH, Math.min(24, Number(card.wData.h || 4)))
                        readonly property color effAccent: (card.wStyle.accentColor && String(card.wStyle.accentColor).length > 0)
                            ? String(card.wStyle.accentColor) : Theme.accentStrong

                        objectName: "ws-widget-" + card.wData.type
                        parent: root.singleCol ? stackCol : gridCanvas
                        Layout.fillWidth: root.singleCol
                        Layout.preferredHeight: root.singleCol ? Math.max(Theme.px(160), card.rowSpan * Theme.px(36)) : -1
                        x: root.singleCol ? 0 : Number(card.wData.col || 0) * (root.colW + root.gap)
                        y: root.singleCol ? 0 : Number(card.wData.row || 0) * (root.rowH + root.gap)
                        width: root.singleCol ? stackCol.width : (card.colSpan * root.colW + (card.colSpan - 1) * root.gap)
                        height: root.singleCol ? Math.max(Theme.px(160), card.rowSpan * Theme.px(36)) : (card.rowSpan * root.rowH + (card.rowSpan - 1) * root.gap)
                        z: root.singleCol ? 1 : (Number(card.wData.z || (card.index + 1)) + (card.isSelected ? 500 : 0))
                        radius: root._widgetRadius(card.wStyle)
                        color: root._widgetSurfaceColor(card.wStyle)
                        border.width: root._widgetBorderWidth(card.wStyle, card.isSelected)
                        border.color: card.isSelected ? Theme.accent
                            : (Workspace.editMode ? Theme.borderStrong
                            : (card.wStyle.accentColor && String(card.wStyle.accentColor).length > 0 && String(card.wStyle.surface || "") === "outlined"
                                ? String(card.wStyle.accentColor) : Theme.border))
                        clip: false

                        // Subtle accent tint when accentColor set & surface isn't transparent
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            visible: !!(card.wStyle.accentColor && String(card.wStyle.accentColor).length > 0)
                                     && String(card.wStyle.surface || "") !== "transparent"
                            color: card.wStyle.accentColor || "transparent"
                            opacity: 0.08
                        }

                        // Optional left accent stripe
                        Rectangle {
                            visible: !!card.wStyle.accentBar
                            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                            anchors.margins: Theme.px(4)
                            width: Theme.px(3); radius: 2
                            color: card.effAccent
                        }

                        // Floating selection pill bar above selected widget
                        Rectangle {
                            visible: card.isSelected
                            anchors.bottom: parent.top
                            anchors.bottomMargin: Theme.sp2xs
                            anchors.left: parent.left
                            z: 60
                            implicitWidth: selToolRow.implicitWidth + 2 * Theme.spXs
                            implicitHeight: selToolRow.implicitHeight + 4
                            radius: Theme.radiusMd
                            color: Theme.panel
                            border.width: 1
                            border.color: Theme.accent
                            RowLayout {
                                id: selToolRow
                                anchors.centerIn: parent
                                spacing: 2
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.t("ws.widget." + String(card.wData.type)) + (card.wStyle.locked ? " 🔒" : "")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    font.weight: Theme.fwTitle
                                }
                                PillButton { small: true; text: "↑"; onClicked: Workspace.setWidgetLayer(root.pageId, String(card.wData.id), "up") }
                                PillButton { small: true; text: "↓"; onClicked: Workspace.setWidgetLayer(root.pageId, String(card.wData.id), "down") }
                                PillButton { small: true; text: I18n.t("ws.insp.dupShort"); onClicked: Workspace.duplicateWidget(root.pageId, String(card.wData.id)) }
                                PillButton { objectName: "ws-widget-remove"; small: true; text: "×"; onClicked: Workspace.removeWidget(root.pageId, String(card.wData.id)) }
                            }
                        }

                        // Clipped content container
                        Item {
                            anchors.fill: parent
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: root._widgetMargin(card.wStyle)
                                anchors.leftMargin: root._widgetMargin(card.wStyle) + (card.wStyle.accentBar ? Theme.px(6) : 0)
                                spacing: Theme.spSm

                                // Optional widget header
                                RowLayout {
                                    visible: card.wStyle.showHeader !== false && card.wData.type !== "divider" && card.wData.type !== "actionButton"
                                    Layout.fillWidth: true
                                    spacing: Theme.spXs
                                    Icon {
                                        visible: !!(card.wStyle.icon && String(card.wStyle.icon).length > 0)
                                        name: String(card.wStyle.icon || "")
                                        size: Theme.fsMd
                                        color: card.effAccent
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        text: {
                                            if (card.wStyle.title && String(card.wStyle.title).length > 0) return String(card.wStyle.title);
                                            if (card.wCfg.title && String(card.wCfg.title).length > 0) return String(card.wCfg.title);
                                            if (card.wData.type === "statusColumn") return root._statusName(String(card.wCfg.statusId || "prog"));
                                            if (card.wData.type === "banner") return String(card.wCfg.heading || I18n.t("ws.widget.banner"));
                                            return I18n.t("ws.widget." + card.wData.type);
                                        }
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: Math.round(Theme.fsMd * root._fontScaleVal(card.wStyle))
                                        font.weight: Theme.fwHeading
                                    }
                                    PillButton {
                                        visible: !Workspace.editMode && card.wData.type === "statusColumn" && card.wCfg.showQuickAdd !== false
                                        small: true
                                        text: "+"
                                        onClicked: root.newTaskInStatusRequested(String(card.wCfg.statusId || "prog"))
                                    }
                                }

                                StudioWidgetBody {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    pageId: root.pageId
                                    widget: card.wData
                                    rev: root._rev
                                    fontScale: root._fontScaleVal(card.wStyle)
                                    widgetAccent: card.effAccent
                                    onOpenTaskRequested: (tid) => root.openTaskRequested(tid)
                                    onOpenEventRequested: (eid, occ) => root.openEventRequested(eid, occ)
                                    onOpenNoteRequested: (nid) => root.openNoteRequested(nid)
                                    onNewTaskInStatusRequested: (sid) => root.newTaskInStatusRequested(sid)
                                    onRunCommandRequested: (cmd) => root.runCommandRequested(cmd)
                                    onOpenCustomPageRequested: (pid) => root.openCustomPageRequested(pid)
                                    onRevBump: root._rev++
                                }
                            }
                        }

                        // Whole-card Select + Drag overlay in Edit Mode (Dota-style direct canvas manipulation)
                        MouseArea {
                            id: selectDragMA
                            objectName: "ws-card-select-" + card.wData.type
                            anchors.fill: parent
                            z: 20
                            visible: Workspace.editMode
                            cursorShape: card.wStyle.locked ? Qt.PointingHandCursor : (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
                            property real startPxX: 0
                            property real startPxY: 0
                            property int origCol: 0
                            property int origRow: 0
                            property bool moved: false
                            onPressed: (m) => {
                                Workspace.selectWidget(String(card.wData.id || ""));
                                root.forceActiveFocus();
                                const pt = selectDragMA.mapToItem(gridCanvas, m.x, m.y);
                                selectDragMA.startPxX = pt.x;
                                selectDragMA.startPxY = pt.y;
                                selectDragMA.origCol = Number(card.wData.col || 0);
                                selectDragMA.origRow = Number(card.wData.row || 0);
                                selectDragMA.moved = false;
                                if (!card.wStyle.locked && !root.singleCol) {
                                    root._previewCol = selectDragMA.origCol;
                                    root._previewRow = selectDragMA.origRow;
                                    root._previewW = card.colSpan;
                                    root._previewH = card.rowSpan;
                                }
                            }
                            onPositionChanged: (m) => {
                                if (!pressed || card.wStyle.locked || root.singleCol) return;
                                const pt = selectDragMA.mapToItem(gridCanvas, m.x, m.y);
                                const dx = pt.x - selectDragMA.startPxX;
                                const dy = pt.y - selectDragMA.startPxY;
                                if (!selectDragMA.moved && Math.abs(dx) < Theme.px(5) && Math.abs(dy) < Theme.px(5)) return;
                                selectDragMA.moved = true;
                                root._dragActive = true;
                                const dc = Math.round(dx / (root.colW + root.gap));
                                const dr = Math.round(dy / (root.rowH + root.gap));
                                root._previewCol = Math.max(0, Math.min(root.gridCols - card.colSpan, selectDragMA.origCol + dc));
                                root._previewRow = Math.max(0, selectDragMA.origRow + dr);
                            }
                            onReleased: {
                                if (selectDragMA.moved) {
                                    root._dragActive = false;
                                    Workspace.updateWidget(root.pageId, String(card.wData.id), {
                                        col: root._previewCol,
                                        row: root._previewRow
                                    });
                                }
                                selectDragMA.moved = false;
                            }
                            onCanceled: { root._dragActive = false; selectDragMA.moved = false; }
                        }

                        // ── 3 Direct Resize Handles (Right Edge, Bottom Edge, Bottom-Right Corner) ──
                        // East (width)
                        Rectangle {
                            visible: card.isSelected && !root.singleCol && !card.wStyle.locked
                            z: 35
                            anchors.right: parent.right; anchors.rightMargin: -Theme.px(4)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.px(8); height: Math.min(parent.height * 0.5, Theme.px(32)); radius: 4
                            color: eastMA.containsMouse || eastMA.pressed ? Theme.accent : Theme.panel
                            border.width: 1; border.color: Theme.accent
                            MouseArea {
                                id: eastMA; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true; cursorShape: Qt.SizeHorCursor
                                property real sx: 0; property int ow: 6
                                onPressed: (m) => {
                                    sx = eastMA.mapToItem(gridCanvas, m.x, m.y).x; ow = card.colSpan;
                                    root._previewCol = Number(card.wData.col || 0); root._previewRow = Number(card.wData.row || 0);
                                    root._previewW = ow; root._previewH = card.rowSpan; root._dragActive = true;
                                }
                                onPositionChanged: (m) => {
                                    if (!pressed) return;
                                    const dw = Math.round((eastMA.mapToItem(gridCanvas, m.x, m.y).x - sx) / (root.colW + root.gap));
                                    root._previewW = Math.max(2, Math.min(root.gridCols - root._previewCol, ow + dw));
                                }
                                onReleased: { root._dragActive = false; Workspace.updateWidget(root.pageId, String(card.wData.id), { w: root._previewW }); }
                                onCanceled: root._dragActive = false
                            }
                        }
                        // South (height)
                        Rectangle {
                            visible: card.isSelected && !root.singleCol && !card.wStyle.locked
                            z: 35
                            anchors.bottom: parent.bottom; anchors.bottomMargin: -Theme.px(4)
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(parent.width * 0.5, Theme.px(32)); height: Theme.px(8); radius: 4
                            color: southMA.containsMouse || southMA.pressed ? Theme.accent : Theme.panel
                            border.width: 1; border.color: Theme.accent
                            MouseArea {
                                id: southMA; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true; cursorShape: Qt.SizeVerCursor
                                property real sy: 0; property int oh: 4
                                onPressed: (m) => {
                                    sy = southMA.mapToItem(gridCanvas, m.x, m.y).y; oh = card.rowSpan;
                                    root._previewCol = Number(card.wData.col || 0); root._previewRow = Number(card.wData.row || 0);
                                    root._previewW = card.colSpan; root._previewH = oh; root._dragActive = true;
                                }
                                onPositionChanged: (m) => {
                                    if (!pressed) return;
                                    const dh = Math.round((southMA.mapToItem(gridCanvas, m.x, m.y).y - sy) / (root.rowH + root.gap));
                                    root._previewH = Math.max(card.minH, Math.min(24, oh + dh));
                                }
                                onReleased: { root._dragActive = false; Workspace.updateWidget(root.pageId, String(card.wData.id), { h: root._previewH }); }
                                onCanceled: root._dragActive = false
                            }
                        }
                        // South-East corner (width + height)
                        Rectangle {
                            visible: card.isSelected && !root.singleCol && !card.wStyle.locked
                            z: 36
                            anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: -Theme.px(5)
                            width: Theme.px(12); height: Theme.px(12); radius: 6
                            color: seMA.containsMouse || seMA.pressed ? Theme.accent : Theme.panel
                            border.width: 2; border.color: Theme.accent
                            MouseArea {
                                id: seMA; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true; cursorShape: Qt.SizeFDiagCursor
                                property real sx: 0; property real sy: 0; property int ow: 6; property int oh: 4
                                onPressed: (m) => {
                                    const pt = seMA.mapToItem(gridCanvas, m.x, m.y);
                                    sx = pt.x; sy = pt.y; ow = card.colSpan; oh = card.rowSpan;
                                    root._previewCol = Number(card.wData.col || 0); root._previewRow = Number(card.wData.row || 0);
                                    root._previewW = ow; root._previewH = oh; root._dragActive = true;
                                }
                                onPositionChanged: (m) => {
                                    if (!pressed) return;
                                    const pt = seMA.mapToItem(gridCanvas, m.x, m.y);
                                    const dw = Math.round((pt.x - sx) / (root.colW + root.gap));
                                    const dh = Math.round((pt.y - sy) / (root.rowH + root.gap));
                                    root._previewW = Math.max(2, Math.min(root.gridCols - root._previewCol, ow + dw));
                                    root._previewH = Math.max(card.minH, Math.min(24, oh + dh));
                                }
                                onReleased: { root._dragActive = false; Workspace.updateWidget(root.pageId, String(card.wData.id), { w: root._previewW, h: root._previewH }); }
                                onCanceled: root._dragActive = false
                            }
                        }
                    }
                }
            }
        }
    }

    // Floating Characteristics Inspector (appears when user clicks a widget in Edit Mode)
    ElementInspector {
        pageId: root.pageId
        widget: root.selectedWidget
        gridCols: root.gridCols
        anchorCenterX: root.selectedWidget
            ? root.pad + (Number(root.selectedWidget.col || 0) + Number(root.selectedWidget.w || 4) * 0.5) * (root.colW + root.gap)
            : 0
    }
}
