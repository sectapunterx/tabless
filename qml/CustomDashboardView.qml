pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// User-defined screen with a responsive 12-column Bento grid: drag widgets
// anywhere on the grid, resize their span in Edit Mode, or recover cleanly
// if all widgets were removed.
Item {
    id: root
    objectName: "custom-dashboard-view"

    property string pageId: ""
    property int _rev: 0
    property int _dragWidgetIdx: -1
    property int _previewCol: 0
    property int _previewRow: 0
    property int _previewW: 4
    property int _previewH: 4
    property bool _dragActive: false

    signal openTaskRequested(string taskId)
    signal openEventRequested(string eventId, var occurrence)
    signal openNoteRequested(string noteId)
    signal openCustomizerRequested()
    signal openSettingsRequested()
    signal newTaskInStatusRequested(string statusId)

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
    readonly property bool singleCol: root.width < Theme.px(700)
    readonly property int gap: Theme.spMd
    readonly property int rowH: Theme.px(72)
    readonly property int pad: Theme.sp2xl
    readonly property real gridW: Math.max(Theme.px(240), root.width - 2 * root.pad)
    readonly property real colW: root.singleCol ? root.gridW : (root.gridW - 11 * root.gap) / 12.0

    readonly property int maxRow: {
        let m = Workspace.editMode ? 8 : 4;
        for (let i = 0; i < root.widgets.length; i++) {
            const w = root.widgets[i];
            m = Math.max(m, Number(w.row || 0) + Number(w.h || 4));
        }
        return Workspace.editMode ? m + 2 : m;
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

    function _surfaceColor() : color {
        if (Workspace.surfaceStyle === "minimal") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.72) : "transparent";
        }
        if (Workspace.surfaceStyle === "outlined") {
            return Workspace.hasBackground ? Theme.withAlpha(Theme.bg, 0.78) : "transparent";
        }
        return Workspace.hasBackground ? Theme.withAlpha(Theme.surfaceCard, 0.88) : Theme.surfaceCard;
    }

    function _borderWidth() : int {
        if (Workspace.editMode) return 1;
        if (Workspace.surfaceStyle === "outlined") return 1;
        if (Workspace.surfaceStyle === "minimal") return 0;
        return Style.fills ? 0 : 1;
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
                onClicked: root.openCustomizerRequested()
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
                color: root._surfaceColor()
                border.width: 1
                border.color: Theme.border
                ColumnLayout {
                    id: emptyCol
                    anchors.fill: parent
                    anchors.margins: Theme.sp2xl
                    spacing: Theme.spMd
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: I18n.t("ws.empty.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsLg
                        font.weight: Theme.fwHeading
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: I18n.t("ws.empty.desc")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        wrapMode: Text.WordWrap
                    }
                    Flow {
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spXs
                        spacing: Theme.spSm
                        PillButton {
                            objectName: "ws-recovery-customize"
                            primary: true
                            solid: Style.fills
                            text: I18n.t("ws.customizeBtn")
                            onClicked: root.openCustomizerRequested()
                        }
                        PillButton {
                            objectName: "ws-recovery-default"
                            text: I18n.t("ws.resetDefault")
                            onClicked: Workspace.resetToDefault(!Workspace.editMode)
                        }
                        PillButton {
                            objectName: "ws-recovery-settings"
                            text: I18n.t("sidebar.settings")
                            onClicked: root.openSettingsRequested()
                        }
                    }
                }
            }
        }

        // Scrollable 12-col grid (or stacked column on narrow windows)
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

                // Subtle 12-column guide overlay in Edit Mode
                Row {
                    visible: Workspace.editMode && !root.singleCol
                    anchors.fill: parent
                    spacing: root.gap
                    Repeater {
                        model: 12
                        delegate: Rectangle {
                            width: root.colW
                            height: gridCanvas.height
                            radius: Theme.radiusSm
                            color: "transparent"
                            border.width: 1
                            border.color: Theme.withAlpha(Theme.border, 0.35)
                        }
                    }
                }

                // Live snap drop/resize highlight
                Rectangle {
                    id: dropPreview
                    visible: root._dragActive && !root.singleCol
                    z: 20
                    x: root._previewCol * (root.colW + root.gap)
                    y: root._previewRow * (root.rowH + root.gap)
                    width: root._previewW * root.colW + (root._previewW - 1) * root.gap
                    height: root._previewH * root.rowH + (root._previewH - 1) * root.gap
                    radius: Theme.radiusXl
                    color: Theme.withAlpha(Theme.accent, 0.14)
                    border.width: 2
                    border.color: Theme.accent
                }

                // Narrow fallback stack
                ColumnLayout {
                    id: stackCol
                    visible: root.singleCol
                    width: parent.width
                    spacing: root.gap
                }

                // Placed widgets
                Repeater {
                    model: root.singleCol ? root.sortedWidgets : root.widgets
                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        required property int index
                        readonly property var wData: card.modelData
                        readonly property var wCfg: card.wData.config || ({})
                        readonly property int colSpan: Math.max(2, Math.min(12, Number(card.wData.w || 4)))
                        readonly property int rowSpan: Math.max(2, Math.min(12, Number(card.wData.h || 4)))

                        objectName: "ws-widget-" + card.wData.type
                        parent: root.singleCol ? stackCol : gridCanvas
                        Layout.fillWidth: root.singleCol
                        Layout.preferredHeight: root.singleCol ? Math.max(Theme.px(200), card.rowSpan * root.rowH) : -1
                        x: root.singleCol ? 0 : Number(card.wData.col || 0) * (root.colW + root.gap)
                        y: root.singleCol ? 0 : Number(card.wData.row || 0) * (root.rowH + root.gap)
                        width: root.singleCol ? stackCol.width : (card.colSpan * root.colW + (card.colSpan - 1) * root.gap)
                        height: root.singleCol ? Math.max(Theme.px(200), card.rowSpan * root.rowH) : (card.rowSpan * root.rowH + (card.rowSpan - 1) * root.gap)
                        radius: Theme.radiusXl
                        color: root._surfaceColor()
                        border.width: Workspace.editMode ? 1 : root._borderWidth()
                        border.color: Workspace.editMode ? Theme.borderStrong : Theme.border
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Theme.spLg
                            spacing: Theme.spSm

                            // Widget header (always shows title; in Edit Mode also drag handle + config + remove)
                            RowLayout {
                                id: wHead
                                Layout.fillWidth: true
                                spacing: Theme.spSm

                                Item {
                                    id: dragGrip
                                    visible: Workspace.editMode && !root.singleCol
                                    implicitWidth: Theme.px(20)
                                    implicitHeight: Theme.px(20)
                                    Text {
                                        anchors.centerIn: parent
                                        textFormat: Text.PlainText
                                        text: "⋮⋮"
                                        color: dragMA.containsMouse || dragMA.pressed ? Theme.accent : Theme.textDim
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsSm
                                    }
                                    MouseArea {
                                        id: dragMA
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                        property real startPxX: 0
                                        property real startPxY: 0
                                        property int origCol: 0
                                        property int origRow: 0
                                        onPressed: (m) => {
                                            const pt = dragMA.mapToItem(gridCanvas, m.x, m.y);
                                            dragMA.startPxX = pt.x;
                                            dragMA.startPxY = pt.y;
                                            dragMA.origCol = Number(card.wData.col || 0);
                                            dragMA.origRow = Number(card.wData.row || 0);
                                            root._previewCol = dragMA.origCol;
                                            root._previewRow = dragMA.origRow;
                                            root._previewW = card.colSpan;
                                            root._previewH = card.rowSpan;
                                            root._dragActive = true;
                                        }
                                        onPositionChanged: (m) => {
                                            if (!pressed) return;
                                            const pt = dragMA.mapToItem(gridCanvas, m.x, m.y);
                                            const dx = pt.x - dragMA.startPxX;
                                            const dy = pt.y - dragMA.startPxY;
                                            const dc = Math.round(dx / (root.colW + root.gap));
                                            const dr = Math.round(dy / (root.rowH + root.gap));
                                            root._previewCol = Math.max(0, Math.min(12 - card.colSpan, dragMA.origCol + dc));
                                            root._previewRow = Math.max(0, dragMA.origRow + dr);
                                        }
                                        onReleased: {
                                            root._dragActive = false;
                                            Workspace.updateWidget(root.pageId, card.wData.id, {
                                                col: root._previewCol,
                                                row: root._previewRow
                                            });
                                        }
                                        onCanceled: root._dragActive = false
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    text: {
                                        if (card.wCfg.title && String(card.wCfg.title).length > 0) return String(card.wCfg.title);
                                        if (card.wData.type === "statusColumn") return root._statusName(String(card.wCfg.statusId || "prog"));
                                        if (card.wData.type === "banner") return String(card.wCfg.heading || I18n.t("ws.widget.banner"));
                                        return I18n.t("ws.widget." + card.wData.type);
                                    }
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    font.weight: Theme.fwHeading
                                }

                                // Status picker in Edit Mode for statusColumn
                                PillButton {
                                    visible: Workspace.editMode && card.wData.type === "statusColumn"
                                    small: true
                                    text: I18n.t("ws.widget.cycleStatus")
                                    onClicked: {
                                        const st = AppController.statuses || [];
                                        if (st.length === 0) return;
                                        const cur = String(card.wCfg.statusId || "prog");
                                        let idx = 0;
                                        for (let i = 0; i < st.length; i++) {
                                            if (String(st[i].id) === cur) { idx = (i + 1) % st.length; break; }
                                        }
                                        Workspace.updateWidget(root.pageId, card.wData.id, { config: { statusId: String(st[idx].id) } });
                                    }
                                }

                                // Add task shortcut in live mode for statusColumn
                                PillButton {
                                    visible: !Workspace.editMode && card.wData.type === "statusColumn"
                                    small: true
                                    text: "+"
                                    onClicked: root.newTaskInStatusRequested(String(card.wCfg.statusId || "prog"))
                                }

                                PillButton {
                                    visible: Workspace.editMode
                                    objectName: "ws-widget-remove"
                                    small: true
                                    text: "×"
                                    onClicked: Workspace.removeWidget(root.pageId, card.wData.id)
                                }
                            }

                            // Inline config row in Edit Mode for queryList / banner
                            RowLayout {
                                visible: Workspace.editMode && (card.wData.type === "queryList" || card.wData.type === "banner")
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                QQC.TextField {
                                    id: cfgField
                                    Layout.fillWidth: true
                                    implicitHeight: Theme.px(28)
                                    text: card.wData.type === "queryList"
                                          ? String(card.wCfg.query || "")
                                          : String(card.wCfg.heading || "")
                                    placeholderText: card.wData.type === "queryList" ? "is:open priority:p0,p1" : I18n.t("ws.widget.banner.headingPh")
                                    color: Theme.text
                                    placeholderTextColor: Theme.textDim
                                    font.family: card.wData.type === "queryList" ? Theme.fontMono : Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    background: FieldFrame {}
                                    onEditingFinished: {
                                        if (card.wData.type === "queryList") {
                                            Workspace.updateWidget(root.pageId, card.wData.id, { config: { query: cfgField.text } });
                                        } else {
                                            Workspace.updateWidget(root.pageId, card.wData.id, { config: { heading: cfgField.text } });
                                        }
                                    }
                                }
                            }

                            // ── 1. statusColumn & 5. queryList & 3. inProgress & 4. deadlines ──
                            QQC.ScrollView {
                                visible: card.wData.type === "statusColumn"
                                         || card.wData.type === "queryList"
                                         || card.wData.type === "inProgress"
                                         || card.wData.type === "deadlines"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                ColumnLayout {
                                    width: parent.width
                                    spacing: Theme.spXs
                                    readonly property var taskRows: {
                                        void(root._rev);
                                        if (card.wData.type === "statusColumn") {
                                            return AppController.queryTasksForWidget("is:open status:" + String(card.wCfg.statusId || "prog"), 30);
                                        }
                                        if (card.wData.type === "inProgress") {
                                            return AppController.queryTasksForWidget("is:open status:prog", 15);
                                        }
                                        if (card.wData.type === "deadlines") {
                                            return AppController.queryTasksForWidget("is:open due:overdue", 12)
                                                .concat(AppController.queryTasksForWidget("is:open due:today", 12));
                                        }
                                        return AppController.queryTasksForWidget(String(card.wCfg.query || "is:open"), 30);
                                    }
                                    Text {
                                        visible: parent.taskRows.length === 0
                                        textFormat: Text.PlainText
                                        text: I18n.t("ws.widget.emptyTasks")
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                    Repeater {
                                        model: parent.taskRows
                                        delegate: Rectangle {
                                            id: tItem
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: tRow.implicitHeight + 2 * Theme.spSm
                                            radius: Theme.radiusMd
                                            color: tCA.hovered ? Theme.surfaceCardHover : Theme.bg2
                                            border.width: 1
                                            border.color: tCA.hovered ? Theme.borderStrong : Theme.border
                                            RowLayout {
                                                id: tRow
                                                anchors.fill: parent
                                                anchors.margins: Theme.spSm
                                                spacing: Theme.spSm
                                                StatusRing {
                                                    category: tItem.modelData.category || "todo"
                                                    subject: tItem.modelData.id
                                                }
                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 1
                                                    Text {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: tItem.modelData.title || ""
                                                        color: Theme.text
                                                        font.family: Theme.fontUi
                                                        font.pixelSize: Theme.fsSm
                                                        font.weight: Theme.fwTitle
                                                        elide: Text.ElideRight
                                                    }
                                                    Text {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: {
                                                            const p = [String(tItem.modelData.key || tItem.modelData.id)];
                                                            if (tItem.modelData.priority) p.push(tItem.modelData.priority);
                                                            if (tItem.modelData.branch) p.push(tItem.modelData.branch);
                                                            if (Number(tItem.modelData.checklistTotal || 0) > 0) {
                                                                p.push(tItem.modelData.checklistDone + "/" + tItem.modelData.checklistTotal);
                                                            }
                                                            return p.join(" · ");
                                                        }
                                                        color: Theme.textDim
                                                        font.family: Theme.fontMono
                                                        font.pixelSize: Theme.fsXs
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                                PillButton {
                                                    z: 2
                                                    visible: card.wData.type === "inProgress"
                                                    small: true
                                                    text: tItem.modelData.isTiming ? "⏸" : "▶"
                                                    onClicked: {
                                                        if (tItem.modelData.isTiming) AppController.stopTaskTimer(tItem.modelData.id);
                                                        else AppController.startTaskTimer(tItem.modelData.id);
                                                        root._rev++;
                                                    }
                                                }
                                            }
                                            ClickArea {
                                                id: tCA
                                                label: tItem.modelData.title || ""
                                                onActivated: root.openTaskRequested(tItem.modelData.id)
                                            }
                                        }
                                    }
                                }
                            }

                            // ── 2. dayPlan ──
                            QQC.ScrollView {
                                visible: card.wData.type === "dayPlan"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                ColumnLayout {
                                    width: parent.width
                                    spacing: Theme.spXs
                                    readonly property var blocks: {
                                        void(root._rev);
                                        const day = AppController.today;
                                        const evs = AppController.eventOccurrences(day, day) || [];
                                        const out = [];
                                        for (let i = 0; i < evs.length; i++) {
                                            const e = evs[i];
                                            if (e.allDay) continue;
                                            out.push({
                                                kind: "event",
                                                id: e.id,
                                                occ: e.occurrence || null,
                                                start: Number(e.start || 0),
                                                title: e.title || "",
                                                url: AppController.meetingJoinUrl(e.id),
                                                cat: "prog"
                                            });
                                        }
                                        const tasks = AppController.queryTasksForWidget("is:open scheduled:today", 20);
                                        for (let j = 0; j < tasks.length; j++) {
                                            const t = tasks[j];
                                            const dt = t.scheduledAt ? new Date(t.scheduledAt) : null;
                                            const hr = (dt && t.scheduledHasTime) ? (dt.getHours() + dt.getMinutes() / 60.0) : 24.0;
                                            out.push({
                                                kind: "task",
                                                id: t.id,
                                                occ: null,
                                                start: hr,
                                                title: t.title || t.id,
                                                url: "",
                                                cat: t.category || "todo"
                                            });
                                        }
                                        out.sort((a, b) => a.start - b.start);
                                        return out;
                                    }
                                    Text {
                                        visible: parent.blocks.length === 0
                                        textFormat: Text.PlainText
                                        text: I18n.t("ws.widget.dayEmpty")
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                    Repeater {
                                        model: parent.blocks
                                        delegate: Rectangle {
                                            id: dRow
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: Theme.px(36)
                                            radius: Theme.radiusMd
                                            color: dRow.modelData.kind === "event" ? Theme.meetingFill : (dCA.hovered ? Theme.surfaceCardHover : Theme.bg2)
                                            border.width: 1
                                            border.color: Theme.border
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spSm
                                                spacing: Theme.spSm
                                                Text {
                                                    textFormat: Text.PlainText
                                                    text: dRow.modelData.start < 24.0 ? Theme.fmtHour(dRow.modelData.start) : "—"
                                                    color: Theme.textDim
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: Theme.fsXs
                                                }
                                                Text {
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    text: dRow.modelData.title
                                                    color: Theme.text
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: Theme.fsSm
                                                    elide: Text.ElideRight
                                                }
                                                PillButton {
                                                    z: 2
                                                    visible: dRow.modelData.kind === "event" && String(dRow.modelData.url || "").length > 0
                                                    small: true
                                                    text: I18n.t("today.join")
                                                    onClicked: AppController.openExternalLink(dRow.modelData.url)
                                                }
                                            }
                                            ClickArea {
                                                id: dCA
                                                label: dRow.modelData.title
                                                onActivated: {
                                                    if (dRow.modelData.kind === "event") root.openEventRequested(dRow.modelData.id, dRow.modelData.occ);
                                                    else root.openTaskRequested(dRow.modelData.id);
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // ── 6. scratchpad ──
                            ColumnLayout {
                                visible: card.wData.type === "scratchpad"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: Theme.spXs
                                QQC.ScrollView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    QQC.TextArea {
                                        id: wScratch
                                        background: Rectangle { radius: Theme.radiusMd; color: Theme.bg2; border.width: 1; border.color: Theme.border }
                                        color: Theme.text
                                        placeholderText: I18n.t("companion.scratchpad.hint")
                                        placeholderTextColor: Theme.textDim
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsXs
                                        wrapMode: TextEdit.Wrap
                                        selectByMouse: true
                                        Component.onCompleted: wScratch.text = AppController.scratchpadText()
                                        onTextChanged: wScratchSave.restart()
                                        Timer {
                                            id: wScratchSave
                                            interval: 450
                                            onTriggered: AppController.setScratchpadText(wScratch.text)
                                        }
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    PillButton {
                                        small: true
                                        text: I18n.t("companion.extractTasks")
                                        onClicked: {
                                            AppController.setScratchpadText(wScratch.text);
                                            const nid = AppController.scratchpadNoteId();
                                            const n = AppController.extractNoteActionItems(nid);
                                            wScratch.text = AppController.scratchpadText();
                                            AppController.showToast(n > 0 ? I18n.t("companion.extracted").arg(n) : I18n.t("companion.extractNone"));
                                        }
                                    }
                                }
                            }

                            // ── 7. note ──
                            ColumnLayout {
                                id: noteWidgetCol
                                visible: card.wData.type === "note"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: Theme.spXs
                                readonly property string targetNoteId: String(card.wCfg.noteId || AppController.activeNoteId || "")
                                QQC.ScrollView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    Text {
                                        width: parent.width
                                        textFormat: Text.PlainText
                                        wrapMode: Text.Wrap
                                        text: {
                                            void(root._rev);
                                            const nid = noteWidgetCol.targetNoteId;
                                            return nid ? AppController.noteBody(nid) : I18n.t("ws.widget.noNote");
                                        }
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                }
                                PillButton {
                                    small: true
                                    text: I18n.t("companion.openInNotes")
                                    onClicked: {
                                        const nid = String(card.wCfg.noteId || AppController.activeNoteId || "");
                                        if (nid) root.openNoteRequested(nid);
                                    }
                                }
                            }

                            // ── 8. waits ──
                            QQC.ScrollView {
                                visible: card.wData.type === "waits"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                ColumnLayout {
                                    width: parent.width
                                    spacing: Theme.spXs
                                    readonly property var rows: {
                                        void(root._rev);
                                        return (AppController.mrWaitRows() || []).slice(0, 8);
                                    }
                                    Text {
                                        visible: parent.rows.length === 0
                                        textFormat: Text.PlainText
                                        text: I18n.t("waits.empty")
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                    Repeater {
                                        model: parent.rows
                                        delegate: Rectangle {
                                            id: wr
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: Theme.px(32)
                                            radius: Theme.radiusMd
                                            color: wrCA.hovered ? Theme.surfaceCardHover : Theme.bg2
                                            border.width: 1
                                            border.color: Theme.border
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.margins: Theme.spSm
                                                Text {
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    text: String(wr.modelData.title || "")
                                                    color: Theme.text
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: Theme.fsXs
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    textFormat: Text.PlainText
                                                    text: String(wr.modelData.age || "")
                                                    color: Theme.textDim
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: Theme.fsXs
                                                }
                                            }
                                            ClickArea {
                                                id: wrCA
                                                label: String(wr.modelData.title || "")
                                                onActivated: {
                                                    const tid = String(wr.modelData.taskId || "");
                                                    const url = String(wr.modelData.url || "");
                                                    if (tid) root.openTaskRequested(tid);
                                                    else if (url) AppController.openExternalLink(url);
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // ── 9. people ──
                            QQC.ScrollView {
                                visible: card.wData.type === "people"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                ColumnLayout {
                                    width: parent.width
                                    spacing: Theme.spXs
                                    readonly property var peopleRows: {
                                        void(root._rev);
                                        const m = AppController.people;
                                        const out = [];
                                        for (let i = 0; i < m.rowCount(); i++) {
                                            const idx = m.index(i, 0);
                                            const id = String(m.data(idx, Qt.UserRole + 1) || "");
                                            const nm = String(m.data(idx, Qt.UserRole + 2) || "");
                                            const q = String(m.data(idx, Qt.UserRole + 5) || "");
                                            const st = String(m.data(idx, Qt.UserRole + 6) || "");
                                            if (st === "todo") out.push({ id: id, name: nm, question: q });
                                        }
                                        return out;
                                    }
                                    Text {
                                        visible: parent.peopleRows.length === 0
                                        textFormat: Text.PlainText
                                        text: I18n.t("ws.widget.noPings")
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                    Repeater {
                                        model: parent.peopleRows
                                        delegate: RowLayout {
                                            id: prRow
                                            required property var modelData
                                            Layout.fillWidth: true
                                            spacing: Theme.spSm
                                            Text {
                                                Layout.fillWidth: true
                                                textFormat: Text.PlainText
                                                text: prRow.modelData.name + (prRow.modelData.question ? " — " + prRow.modelData.question : "")
                                                color: Theme.text
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsXs
                                                elide: Text.ElideRight
                                            }
                                            PillButton {
                                                small: true
                                                text: I18n.t("today.wrote")
                                                onClicked: {
                                                    const d = AppController.personById(prRow.modelData.id);
                                                    if (d && d.id) {
                                                        d.state = "idle";
                                                        AppController.savePerson(d);
                                                        root._rev++;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // ── 10. pulse ──
                            GridLayout {
                                id: pulseGrid
                                visible: card.wData.type === "pulse"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                columns: 2
                                columnSpacing: Theme.spMd
                                rowSpacing: Theme.spSm
                                readonly property var summary: {
                                    void(root._rev);
                                    const m = AppController.tasks;
                                    const rCat = m.roleOf("category"), rArch = m.roleOf("archived"), rTime = m.roleOf("trackedSeconds");
                                    let open = 0, prog = 0, done = 0, secs = 0;
                                    for (let i = 0; i < m.rowCount(); i++) {
                                        const idx = m.index(i, 0);
                                        if (m.data(idx, rArch)) continue;
                                        const c = String(m.data(idx, rCat) || "");
                                        if (c === "done") done++;
                                        else { open++; if (c === "doing") prog++; }
                                        secs += Number(m.data(idx, rTime) || 0);
                                    }
                                    return { open: open, prog: prog, done: done, mins: Math.round(secs / 60) };
                                }
                                Rectangle {
                                    Layout.fillWidth: true; implicitHeight: Theme.px(48); radius: Theme.radiusMd; color: Theme.bg2
                                    Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: String(pulseGrid.summary.prog); color: Theme.accentStrong; font.family: Theme.fontMono; font.pixelSize: Theme.fsLg; font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.active"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs } }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; implicitHeight: Theme.px(48); radius: Theme.radiusMd; color: Theme.bg2
                                    Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: String(pulseGrid.summary.open); color: Theme.text; font.family: Theme.fontMono; font.pixelSize: Theme.fsLg; font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.open"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs } }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; implicitHeight: Theme.px(48); radius: Theme.radiusMd; color: Theme.bg2
                                    Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: String(pulseGrid.summary.done); color: Theme.success; font.family: Theme.fontMono; font.pixelSize: Theme.fsLg; font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.done"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs } }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; implicitHeight: Theme.px(48); radius: Theme.radiusMd; color: Theme.bg2
                                    Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.fmtMinutes(pulseGrid.summary.mins); color: Theme.signalNow; font.family: Theme.fontMono; font.pixelSize: Theme.fsLg; font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.tracked"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: Theme.fsXs } }
                                }
                            }

                            // ── 11. banner ──
                            ColumnLayout {
                                visible: card.wData.type === "banner"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                QQC.TextArea {
                                    id: bannerBodyField
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    readOnly: !Workspace.editMode
                                    text: String(card.wCfg.body || "")
                                    placeholderText: Workspace.editMode ? I18n.t("ws.widget.banner.bodyPh") : ""
                                    placeholderTextColor: Theme.textDim
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    wrapMode: TextEdit.Wrap
                                    background: Item {}
                                    onEditingFinished: Workspace.updateWidget(root.pageId, card.wData.id, { config: { body: bannerBodyField.text } })
                                }
                            }
                        }

                        // Bottom-right corner resize grip (Edit Mode)
                        Rectangle {
                            id: resizeGrip
                            visible: Workspace.editMode && !root.singleCol
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: Theme.spXs
                            width: Theme.px(16)
                            height: Theme.px(16)
                            radius: Theme.radiusXs
                            color: resizeMA.containsMouse || resizeMA.pressed ? Theme.accentSoft : "transparent"
                            Text {
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: "◢"
                                color: resizeMA.containsMouse || resizeMA.pressed ? Theme.accent : Theme.textDim
                                font.pixelSize: Theme.fsXs
                            }
                            MouseArea {
                                id: resizeMA
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.SizeFDiagCursor
                                property real startPxX: 0
                                property real startPxY: 0
                                property int origW: 4
                                property int origH: 4
                                onPressed: (m) => {
                                    const pt = resizeMA.mapToItem(gridCanvas, m.x, m.y);
                                    resizeMA.startPxX = pt.x;
                                    resizeMA.startPxY = pt.y;
                                    resizeMA.origW = card.colSpan;
                                    resizeMA.origH = card.rowSpan;
                                    root._previewCol = Number(card.wData.col || 0);
                                    root._previewRow = Number(card.wData.row || 0);
                                    root._previewW = resizeMA.origW;
                                    root._previewH = resizeMA.origH;
                                    root._dragActive = true;
                                }
                                onPositionChanged: (m) => {
                                    if (!pressed) return;
                                    const pt = resizeMA.mapToItem(gridCanvas, m.x, m.y);
                                    const dw = Math.round((pt.x - resizeMA.startPxX) / (root.colW + root.gap));
                                    const dh = Math.round((pt.y - resizeMA.startPxY) / (root.rowH + root.gap));
                                    root._previewW = Math.max(2, Math.min(12 - root._previewCol, resizeMA.origW + dw));
                                    root._previewH = Math.max(2, Math.min(12, resizeMA.origH + dh));
                                }
                                onReleased: {
                                    root._dragActive = false;
                                    Workspace.updateWidget(root.pageId, card.wData.id, {
                                        w: root._previewW,
                                        h: root._previewH
                                    });
                                }
                                onCanceled: root._dragActive = false
                            }
                        }
                    }
                }
            }
        }
    }
}
