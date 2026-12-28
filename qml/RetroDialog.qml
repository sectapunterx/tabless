pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Period Retrospective & Brag Document (Quarter / Half-year / Year / All time).
// Purely local analytics over tasks (including archived), tracked time,
// calendar meetings, estimates and cycle times.
QQC.Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "retro-dialog"
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    parent: QQC.Overlay.overlay
    padding: 0
    width: Math.min(Theme.px(880), (root.parent ? root.parent.width : Theme.px(1000)) - Theme.px(48))
    readonly property real bodyMax: Math.max(Theme.px(260), (root.parent ? root.parent.height : Theme.px(760)) - Theme.px(200))
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside

    property string preset: "year"
    property bool allProfiles: false
    property var report: ({})

    signal taskActivated(string id, string profileId)
    signal noteCreated(string noteId)

    function showNow(p) {
        if (p) root.preset = p;
        root.refresh();
        root.open();
    }

    function refresh() {
        root.report = AppController.periodRetrospective(root.preset, "", "", root.allProfiles);
    }

    function _fmtHours(secs) {
        const h = (Number(secs) || 0) / 3600.0;
        const val = h >= 10 ? Math.round(h).toString() : h.toFixed(1);
        return I18n.lang === "ru" ? (val + " ч") : (val + "h");
    }

    function _weekdayName(day) {
        const namesEn = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
        const namesRu = ["", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"];
        const arr = I18n.lang === "ru" ? namesRu : namesEn;
        return arr[day] || "—";
    }

    function _heatColor(level) {
        if (level <= 0) return Theme.withAlpha(Theme.border, 0.45);
        if (level === 1) return Theme.withAlpha(Theme.accent, 0.25);
        if (level === 2) return Theme.withAlpha(Theme.accent, 0.48);
        if (level === 3) return Theme.withAlpha(Theme.accent, 0.72);
        return Theme.accent;
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0

        // Header
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Theme.inset
            Layout.bottomMargin: Theme.spMd
            spacing: Theme.spMd

            ColumnLayout {
                spacing: Theme.sp2xs
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("retro.title")
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXl
                    font.weight: Theme.fwHeading
                }
                Text {
                    textFormat: Text.PlainText
                    text: (root.report.fromDate || "") + " — " + (root.report.toDate || "")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsXs
                }
            }

            Item { Layout.fillWidth: true }

            RowLayout {
                spacing: Theme.spXs
                Repeater {
                    model: [
                        { id: "quarter", label: I18n.t("retro.period.quarter") },
                        { id: "half", label: I18n.t("retro.period.half") },
                        { id: "year", label: I18n.t("retro.period.year") },
                        { id: "all", label: I18n.t("retro.period.all") }
                    ]
                    delegate: PillButton {
                        required property var modelData
                        objectName: "retro-preset-" + modelData.id
                        text: modelData.label
                        selected: root.preset === modelData.id
                        onClicked: {
                            root.preset = modelData.id;
                            root.refresh();
                        }
                    }
                }
            }
        }

        // Scope toggle row
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.inset
            Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.spMd
            visible: (AppController.profiles || []).length > 1
            spacing: Theme.spMd
            QQC.CheckBox {
                id: allProfCheck
                objectName: "retro-all-profiles"
                text: I18n.t("retro.allProfiles")
                checked: root.allProfiles
                onToggled: {
                    root.allProfiles = allProfCheck.checked;
                    root.refresh();
                }
            }
            Item { Layout.fillWidth: true }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.border
        }

        QQC.ScrollView {
            Layout.fillWidth: true
            Layout.maximumHeight: root.bodyMax
            Layout.preferredHeight: Math.min(root.bodyMax, retroBody.implicitHeight + Theme.spXl)
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                id: retroBody
                width: parent.width - 2 * Theme.inset
                x: Theme.inset
                y: Theme.spLg
                spacing: Theme.spLg

                // KPI cards
                GridLayout {
                    Layout.fillWidth: true
                    columns: 4
                    columnSpacing: Theme.spMd
                    rowSpacing: Theme.spMd

                    // Closed
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(78)
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.sp2xs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.closed")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: String(root.report.closedCount || 0)
                                color: Theme.text
                                font.family: Theme.fontDisplay
                                font.pixelSize: Theme.fs2xl
                                font.weight: Theme.fwHeading
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.created").arg(root.report.createdCount || 0)
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                    }

                    // Focus vs Meetings
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(78)
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.sp2xs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.focusVsMeetings")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: root._fmtHours(root.report.focusSeconds) + " / " + root._fmtHours(root.report.meetingSeconds)
                                color: Theme.text
                                font.family: Theme.fontDisplay
                                font.pixelSize: Theme.fsXl
                                font.weight: Theme.fwHeading
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.zeroMeetingDays").arg(root.report.zeroMeetingWorkdays || 0)
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                    }

                    // Cycle time
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(78)
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.sp2xs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.cycleTime")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: root.report.medianCycleLabel || "—"
                                color: Theme.text
                                font.family: Theme.fontDisplay
                                font.pixelSize: Theme.fsXl
                                font.weight: Theme.fwHeading
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.avgCycle").arg(root.report.avgCycleLabel || "—")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                    }

                    // Estimation calibration
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(78)
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.sp2xs
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.calibration")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: (root.report.estimatedCount || 0) > 0
                                      ? (Number(root.report.estimateRatio || 0).toFixed(2) + "x")
                                      : "—"
                                color: Theme.text
                                font.family: Theme.fontDisplay
                                font.pixelSize: Theme.fsXl
                                font.weight: Theme.fwHeading
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.kpi.estimatedTasks").arg(root.report.estimatedCount || 0)
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                    }
                }

                // Heatmap
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: heatCol.implicitHeight + 2 * Theme.spMd
                    radius: Theme.radiusMd
                    color: Theme.panel2
                    border.color: Theme.border
                    border.width: 1

                    ColumnLayout {
                        id: heatCol
                        anchors.fill: parent
                        anchors.margins: Theme.spMd
                        spacing: Theme.spSm

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.heatmap.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.heatmap.stats")
                                      .arg(root.report.activeDays || 0)
                                      .arg(root.report.longestStreak || 0)
                                      .arg(root._weekdayName(root.report.busiestWeekday || 0))
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }

                        Item {
                            id: heatWrap
                            Layout.fillWidth: true
                            readonly property var cells: root.report.heatmap || []
                            readonly property real cellSize: Theme.px(10)
                            readonly property real cellGap: Theme.px(3)
                            readonly property real step: heatWrap.cellSize + heatWrap.cellGap
                            readonly property real labelW: Theme.px(24)
                            readonly property int rows: 7 // Mon (0) .. Sun (6)
                            // Day-of-week index (Mon=0 .. Sun=6) of cells[0]
                            readonly property int startDow: {
                                if (heatWrap.cells.length === 0) return 0;
                                const d = new Date(String(heatWrap.cells[0].date) + "T12:00:00");
                                if (isNaN(d.getTime())) return 0;
                                return (d.getDay() + 6) % 7;
                            }
                            readonly property int totalCols: heatWrap.cells.length > 0
                                                             ? Math.ceil((heatWrap.startDow + heatWrap.cells.length) / 7)
                                                             : 1
                            property int hoveredIdx: -1
                            implicitHeight: heatWrap.rows * heatWrap.cellSize + (heatWrap.rows - 1) * heatWrap.cellGap

                            onCellsChanged: {
                                heatWrap.hoveredIdx = -1;
                                heatCanvas.requestPaint();
                            }
                            onWidthChanged: heatCanvas.requestPaint()

                            Column {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                width: heatWrap.labelW
                                spacing: heatWrap.cellGap
                                Repeater {
                                    model: [1, 2, 3, 4, 5, 6, 7]
                                    delegate: Text {
                                        required property int modelData
                                        height: heatWrap.cellSize
                                        verticalAlignment: Text.AlignVCenter
                                        textFormat: Text.PlainText
                                        text: (modelData === 1 || modelData === 3 || modelData === 5) ? root._weekdayName(modelData) : ""
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Math.max(8, Theme.fsXs - 2)
                                    }
                                }
                            }

                            Flickable {
                                id: heatFlick
                                anchors.left: parent.left
                                anchors.leftMargin: heatWrap.labelW + Theme.spXs
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                clip: true
                                contentWidth: Math.max(width, heatWrap.totalCols * heatWrap.step)
                                boundsBehavior: Flickable.StopAtBounds

                                Canvas {
                                    id: heatCanvas
                                    objectName: "retro-heatmap-canvas"
                                    width: Math.max(heatFlick.width, heatWrap.totalCols * heatWrap.step)
                                    height: heatWrap.implicitHeight
                                    readonly property bool darkMode: Theme.dark
                                    readonly property color accentColor: Theme.accent
                                    readonly property color borderColor: Theme.border
                                    onDarkModeChanged: requestPaint()
                                    onAccentColorChanged: requestPaint()
                                    onBorderColorChanged: requestPaint()
                                    onPaint: {
                                        const ctx = getContext("2d");
                                        ctx.reset();
                                        const cells = heatWrap.cells;
                                        const n = cells.length;
                                        if (n === 0) return;
                                        const sz = heatWrap.cellSize;
                                        const step = heatWrap.step;
                                        const startDow = heatWrap.startDow;
                                        const rad = Math.min(Theme.px(2), sz * 0.25);
                                        const colors = [
                                            root._heatColor(0),
                                            root._heatColor(1),
                                            root._heatColor(2),
                                            root._heatColor(3),
                                            root._heatColor(4)
                                        ];
                                        for (let i = 0; i < n; i++) {
                                            const slot = startDow + i;
                                            const c = Math.floor(slot / 7);
                                            const r = slot % 7;
                                            const x = c * step;
                                            const y = r * step;
                                            const lvl = Math.max(0, Math.min(4, Number(cells[i].level || 0)));
                                            ctx.fillStyle = colors[lvl];
                                            ctx.beginPath();
                                            ctx.roundedRect(x, y, sz, sz, rad, rad);
                                            ctx.fill();
                                        }
                                    }
                                }

                                HoverHandler {
                                    id: heatHover
                                    onPointChanged: {
                                        const col = Math.floor(heatHover.point.position.x / heatWrap.step);
                                        const row = Math.floor(heatHover.point.position.y / heatWrap.step);
                                        const rx = heatHover.point.position.x - col * heatWrap.step;
                                        const ry = heatHover.point.position.y - row * heatWrap.step;
                                        const idx = col * 7 + row - heatWrap.startDow;
                                        if (col >= 0 && row >= 0 && row < 7
                                                && rx <= heatWrap.cellSize && ry <= heatWrap.cellSize
                                                && idx >= 0 && idx < heatWrap.cells.length) {
                                            heatWrap.hoveredIdx = idx;
                                        } else {
                                            heatWrap.hoveredIdx = -1;
                                        }
                                    }
                                    onHoveredChanged: if (!heatHover.hovered) heatWrap.hoveredIdx = -1
                                }
                            }

                            QQC.ToolTip.visible: heatHover.hovered && heatWrap.hoveredIdx >= 0 && heatWrap.hoveredIdx < heatWrap.cells.length
                            QQC.ToolTip.text: {
                                const idx = heatWrap.hoveredIdx;
                                if (idx < 0 || idx >= heatWrap.cells.length) return "";
                                const d = heatWrap.cells[idx];
                                return d.date + " · "
                                       + I18n.t("retro.heatmap.tip")
                                         .arg(d.closedCount || 0)
                                         .arg(d.trackedMinutes || 0);
                            }
                        }
                    }
                }

                // Breakdown & Highlights
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spMd

                    // Priorities & labels
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        implicitHeight: prioCol.implicitHeight + 2 * Theme.spMd
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        ColumnLayout {
                            id: prioCol
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.breakdown.priorities")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                            }
                            RowLayout {
                                spacing: Theme.spMd
                                Repeater {
                                    model: ["P0", "P1", "P2", "P3"]
                                    delegate: Text {
                                        required property string modelData
                                        textFormat: Text.PlainText
                                        text: modelData + ": " + ((root.report.byPriority || {})[modelData] || 0)
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsSm
                                    }
                                }
                            }
                            Text {
                                visible: (root.report.topLabels || []).length > 0
                                Layout.topMargin: Theme.spXs
                                textFormat: Text.PlainText
                                text: I18n.t("retro.breakdown.labels")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                            }
                            Flow {
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                visible: (root.report.topLabels || []).length > 0
                                Repeater {
                                    model: root.report.topLabels || []
                                    delegate: Rectangle {
                                        id: lblChip
                                        required property var modelData
                                        radius: Theme.radiusSm
                                        color: Theme.panel
                                        border.color: Theme.border
                                        border.width: 1
                                        implicitWidth: lblT.implicitWidth + Theme.spMd
                                        implicitHeight: lblT.implicitHeight + Theme.spXs
                                        Text {
                                            id: lblT
                                            anchors.centerIn: parent
                                            textFormat: Text.PlainText
                                            text: "#" + lblChip.modelData.key + " " + lblChip.modelData.count
                                            color: Theme.textMuted
                                            font.family: Theme.fontMono
                                            font.pixelSize: Theme.fsXs
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Highlights & label calibration
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignTop
                        implicitHeight: hiCol.implicitHeight + 2 * Theme.spMd
                        radius: Theme.radiusMd
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        ColumnLayout {
                            id: hiCol
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.highlights.title")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: !!(root.report.longestTask && root.report.longestTask.id)
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                text: I18n.t("retro.highlights.longest")
                                      .arg(root.report.longestTask ? root.report.longestTask.key : "")
                                      .arg(root.report.longestTask ? root.report.longestTask.title : "")
                                      .arg(root.report.longestTask ? root.report.longestTask.cycleLabel : "")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: !!(root.report.fastestP0 && root.report.fastestP0.id)
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                text: I18n.t("retro.highlights.fastestP0")
                                      .arg(root.report.fastestP0 ? root.report.fastestP0.key : "")
                                      .arg(root.report.fastestP0 ? root.report.fastestP0.title : "")
                                      .arg(root.report.fastestP0 ? root.report.fastestP0.cycleLabel : "")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                visible: (root.report.byLabelCalibration || []).length > 0
                                Layout.topMargin: Theme.spXs
                                textFormat: Text.PlainText
                                text: I18n.t("retro.calibration.byLabel")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                            }
                            Repeater {
                                model: root.report.byLabelCalibration || []
                                delegate: Text {
                                    required property var modelData
                                    textFormat: Text.PlainText
                                    text: "#" + modelData.label + ": " + Number(modelData.ratio).toFixed(2) + "x (" + modelData.count + ")"
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            Text {
                                visible: !(root.report.longestTask && root.report.longestTask.id)
                                         && !(root.report.fastestP0 && root.report.fastestP0.id)
                                         && (root.report.byLabelCalibration || []).length === 0
                                textFormat: Text.PlainText
                                text: I18n.t("retro.highlights.empty")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                        }
                    }
                }

                // Closed tasks preview
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    visible: (root.report.closedTasks || []).length > 0
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.t("retro.shipped.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                    }
                    Repeater {
                        model: (root.report.closedTasks || []).slice(0, 12)
                        delegate: Rectangle {
                            id: taskRow
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(32)
                            radius: Theme.radiusSm
                            color: rowMA.hovered ? Theme.panel3 : "transparent"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spSm
                                anchors.rightMargin: Theme.spSm
                                spacing: Theme.spSm
                                Text {
                                    textFormat: Text.PlainText
                                    text: taskRow.modelData.priority || "P2"
                                    color: Theme.textDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: taskRow.modelData.key || taskRow.modelData.id
                                    color: Theme.accent
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    text: taskRow.modelData.title || ""
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                Text {
                                    visible: (taskRow.modelData.cycleLabel || "").length > 0
                                    textFormat: Text.PlainText
                                    text: taskRow.modelData.cycleLabel || ""
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            ClickArea {
                                id: rowMA
                                label: taskRow.modelData.title || ""
                                showTip: false
                                onActivated: {
                                    root.close();
                                    root.taskActivated(taskRow.modelData.id, taskRow.modelData.profileId || "");
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.border
        }

        // Footer
        RowLayout {
            Layout.fillWidth: true
            Layout.margins: Theme.inset
            spacing: Theme.spMd

            PillButton {
                objectName: "retro-copy-brag"
                text: I18n.t("retro.copyBrag")
                primary: true
                onClicked: { AppController.copyToClipboard(root.report.bragMarkdown || ""); AppController.showToast(I18n.t("settings.theme.copied")); }
            }
            PillButton {
                objectName: "retro-save-note"
                text: I18n.t("retro.saveNote")
                onClicked: {
                    const title = I18n.t("retro.noteTitle")
                                  .arg(root.report.fromDate || "")
                                  .arg(root.report.toDate || "");
                    const id = AppController.saveBragDocumentNote(title, root.report.bragMarkdown || "");
                    if (id && id.length > 0) {
                        root.close();
                        root.noteCreated(id);
                    }
                }
            }
            Item { Layout.fillWidth: true }
            PillButton {
                text: I18n.t("common.close")
                onClicked: root.close()
            }
        }
    }
}
