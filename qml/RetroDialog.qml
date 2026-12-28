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

    property string owner: ""
    readonly property alias draft: reviewDialog
    property string detailKind: ""
    property string detailDate: ""
    readonly property var detailRows: {
        if (!root.detailKind) return [];
        const rows = root.report.details || [];
        if (root.detailKind === "date") return rows.filter(x => x.date === root.detailDate);
        if (root.detailKind === "plan") return rows.filter(x => x.kind === "focus" || x.kind === "scheduled");
        return rows.filter(x => x.kind === root.detailKind);
    }
    readonly property var closedRows: {
        const rows = root.report.closedTasks || [];
        if (root.detailKind === "date") return rows.filter(x => x.closedDate === root.detailDate);
        return rows;
    }
    signal taskActivated(string id, string profileId)
    signal eventActivated(var occurrence)
    signal noteCreated(string noteId)

    function showNow(p) {
        if (p) root.preset = p;
        root.allProfiles = false;
        root.owner = AppController.activeProfileId;
        root.refresh();
        root.open();
    }

    function refresh() {
        root.detailKind = "";
        root.detailDate = "";
        root.report = AppController.periodRetrospective(root.preset, "", "", root.allProfiles);
        detailsScroll.contentItem.contentY = 0;
    }

    function _fmtHours(secs) {
        const total = Math.floor(Number(secs || 0) / 60);
        const h = Math.floor(total / 60);
        const m = total % 60;
        const ru = I18n.lang === "ru";
        if (!total && secs > 0) return ru ? "<1 мин" : "<1m";
        return (h > 0 ? h + (ru ? " ч" : "h") : "")
                + (m > 0 || !h ? (h > 0 ? " " : "") + m + (ru ? " мин" : "m") : "");
    }

    function showDay(iso) {
        root.detailDate = iso;
        root.detailKind = "date";
    }

    function openRow(row) {
        if (!row || !row.id || root.owner !== AppController.activeProfileId) return;
        if (row.kind === "meeting" || row.kind === "focus") {
            const matches = AppController.eventOccurrences(row.start, row.start).filter(o =>
                o.id === row.id && (o.profileId || "") === (row.profileId || "")
                && Qt.formatDate(o.occurrenceDate, "yyyy-MM-dd") === Qt.formatDate(row.occurrence, "yyyy-MM-dd"));
            if (matches.length !== 1) {
                AppController.showToast(I18n.t("retro.missing"));
                root.refresh();
                return;
            }
            root.close();
            root.eventActivated(matches[0]);
        } else if (row.profileId && AppController.profileById(row.profileId).id) {
            root.close();
            root.taskActivated(row.id, row.profileId);
        } else {
            AppController.showToast(I18n.t("retro.missing"));
            root.refresh();
        }
    }

    function review() {
        if (root.owner !== AppController.activeProfileId) return;
        const title = I18n.t("retro.noteTitle").arg(root.report.fromDate || "").arg(root.report.toDate || "");
        reviewDialog.showReport(title, root.report.bragMarkdown || "", root.owner, false, title);
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.visible) root.close(); }
    }
    StandupDraftDialog {
        id: reviewDialog
        objectName: "retro-draft"
        onNoteCreated: (id) => {
            root.close();
            root.noteCreated(id);
        }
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
            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root.report.scope || ""
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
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
            PillButton {
                objectName: "retro-refresh"
                small: true
                text: I18n.t("retro.refresh")
                onClicked: root.refresh()
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Theme.border
        }

        QQC.ScrollView {
            id: detailsScroll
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
                    columns: width < Theme.px(715) ? 2 : 4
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

                    // Timer and scheduled work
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
                                text: root._fmtHours(root.report.focusSeconds)
                                Layout.fillWidth: true
                                minimumPixelSize: Theme.fsMd
                                fontSizeMode: Text.HorizontalFit
                                color: Theme.text
                                font.family: Theme.fontDisplay
                                font.pixelSize: Theme.fsXl
                                font.weight: Theme.fwHeading
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: I18n.t("retro.plan").arg(root._fmtHours(root.report.plannedSeconds))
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
                                text: I18n.t("retro.heatmap.title") + ((root.report.heatmap || []).length
                                      && root.report.heatmap[0].date !== root.report.fromDate
                                      ? " · " + I18n.t("retro.from").arg(root.report.heatmap[0].date) : "")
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
                            readonly property int cols: Math.max(1, Math.floor((heatWrap.width + heatWrap.cellGap) / heatWrap.step))
                            readonly property int rows: Math.max(1, Math.ceil(heatWrap.cells.length / heatWrap.cols))
                            property int hoveredIdx: -1
                            implicitHeight: heatWrap.cells.length > 0
                                            ? heatWrap.rows * heatWrap.cellSize + (heatWrap.rows - 1) * heatWrap.cellGap
                                            : heatWrap.cellSize

                            onCellsChanged: {
                                heatWrap.hoveredIdx = -1;
                                heatCanvas.requestPaint();
                            }
                            onWidthChanged: heatCanvas.requestPaint()

                            Canvas {
                                id: heatCanvas
                                objectName: "retro-heatmap-canvas"
                                anchors.fill: parent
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
                                    const cols = heatWrap.cols;
                                    const rad = Math.min(Theme.px(2), sz * 0.25);
                                    const colors = [
                                        root._heatColor(0),
                                        root._heatColor(1),
                                        root._heatColor(2),
                                        root._heatColor(3),
                                        root._heatColor(4)
                                    ];
                                    for (let i = 0; i < n; i++) {
                                        const c = i % cols;
                                        const r = Math.floor(i / cols);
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
                                    const idx = row * heatWrap.cols + col;
                                    if (col >= 0 && col < heatWrap.cols && row >= 0
                                            && rx <= heatWrap.cellSize && ry <= heatWrap.cellSize
                                            && idx >= 0 && idx < heatWrap.cells.length) {
                                        heatWrap.hoveredIdx = idx;
                                    } else {
                                        heatWrap.hoveredIdx = -1;
                                    }
                                }
                                onHoveredChanged: if (!heatHover.hovered) heatWrap.hoveredIdx = -1
                            }

                            TapHandler {
                                onTapped: (point) => {
                                    const col = Math.floor(point.position.x / heatWrap.step);
                                    const row = Math.floor(point.position.y / heatWrap.step);
                                    const idx = row * heatWrap.cols + col;
                                    if (idx >= 0 && idx < heatWrap.cells.length && col < heatWrap.cols)
                                        root.showDay(heatWrap.cells[idx].date);
                                }
                            }
                            QQC.ToolTip.visible: heatHover.hovered && heatWrap.hoveredIdx >= 0 && heatWrap.hoveredIdx < heatWrap.cells.length
                            QQC.ToolTip.text: {
                                const idx = heatWrap.hoveredIdx;
                                if (idx < 0 || idx >= heatWrap.cells.length) return "";
                                const d = heatWrap.cells[idx];
                                if (!d.recorded) return d.date + " · " + I18n.t("retro.noData");
                                return d.date + " · "
                                       + I18n.t("retro.heatmap.tip")
                                         .arg(d.closedCount || 0)
                                         .arg(d.trackedMinutes || 0);
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Repeater {
                            model: [
                                {kind: "timer", label: I18n.t("retro.timer").arg(root._fmtHours(root.report.focusSeconds))},
                                {kind: "plan", label: I18n.t("retro.plan").arg(root._fmtHours(root.report.plannedSeconds))},
                                {kind: "meeting", label: I18n.t("retro.meetings").arg(root.report.meetingCount || 0)
                                                                    .arg(root._fmtHours(root.report.meetingSeconds))}
                            ]
                            delegate: PillButton {
                                required property var modelData
                                objectName: "retro-detail-" + modelData.kind
                                text: modelData.label
                                selected: root.detailKind === modelData.kind
                                onClicked: root.detailKind = selected ? "" : modelData.kind
                            }
                        }
                        PillButton {
                            visible: root.detailKind === "date"
                            text: root.detailDate + " ×"
                            selected: true
                            onClicked: root.detailKind = ""
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        text: (root.report.recordedWorkdays > 0
                               ? I18n.t("retro.kpi.zeroMeetingDays").arg(root.report.zeroMeetingWorkdays || 0)
                                                                     .arg(root.report.recordedWorkdays)
                               : I18n.t("retro.noWorkdays"))
                              + (root.report.undatedSeconds > 0 ? " · " + I18n.t("retro.undated")
                                  .arg(root._fmtHours(root.report.undatedSeconds)) : "")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Text {
                        visible: root.detailKind.length > 0 && !root.detailRows.length
                                && (root.detailKind !== "date" || !root.closedRows.length)
                        text: I18n.t("retro.noData")
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    ListView {
                        id: detailList
                        objectName: "retro-details"
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(count, 5) * Theme.px(38)
                        visible: count > 0
                        clip: true
                        model: root.detailRows
                        QQC.ScrollBar.vertical: QQC.ScrollBar {}
                        delegate: Rectangle {
                            id: entry
                            required property var modelData
                            width: detailList.width
                            height: Theme.px(38)
                            radius: Theme.radiusSm
                            color: detailClick.hovered || activeFocus ? Theme.panel3 : "transparent"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spSm
                                anchors.rightMargin: Theme.spLg
                                spacing: Theme.spSm
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.fmtDateTime(entry.modelData.start, "dayMonthYear")
                                          + "–" + (entry.modelData.running ? I18n.t("retro.running")
                                              : Qt.formatDate(entry.modelData.end, "yyyy-MM-dd") === entry.modelData.date
                                                ? I18n.fmtTime(entry.modelData.end) : Theme.fmtHour(24))
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.fsXs
                                }
                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: (root.allProfiles ? (entry.modelData.profileName || I18n.t("retro.shared")) + " · " : "")
                                          + (entry.modelData.title || entry.modelData.id)
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.t(entry.modelData.kind === "meeting" ? "retro.meeting"
                                                   : entry.modelData.kind === "timer" ? "retro.tracked" : "retro.planned")
                                          + " · " + root._fmtHours(entry.modelData.seconds)
                                    color: Theme.accent
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            ClickArea {
                                id: detailClick
                                label: entry.modelData.title || entry.modelData.id
                                onActivated: root.openRow(entry.modelData)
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
                    visible: root.closedRows.length > 0
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.t("retro.shipped.title") + " · " + root.closedRows.length
                              + (root.detailKind === "date" ? " · " + root.detailDate : "")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                    }
                    ListView {
                        id: closedList
                        objectName: "retro-closed"
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(count, 12) * Theme.px(32)
                        clip: true
                        QQC.ScrollBar.vertical: QQC.ScrollBar {}
                        model: root.closedRows
                        delegate: Rectangle {
                            id: taskRow
                            required property var modelData
                            width: closedList.width
                            height: Theme.px(32)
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
                                    text: (root.allProfiles ? (taskRow.modelData.profileName || "") + " · " : "")
                                          + (taskRow.modelData.title || "")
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
                                onActivated: root.openRow(taskRow.modelData)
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
                objectName: "retro-review"
                text: I18n.t("retro.review")
                primary: true
                enabled: root.owner === AppController.activeProfileId
                onClicked: root.review()
            }
            Item { Layout.fillWidth: true }
            PillButton {
                text: I18n.t("common.close")
                onClicked: root.close()
            }
        }
    }
}
