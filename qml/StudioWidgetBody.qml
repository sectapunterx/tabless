pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Live body renderer for all 23 Workspace Studio element types.
Item {
    id: root
    objectName: "studio-widget-body"

    property string pageId: ""
    property var widget: ({})
    property int rev: 0
    property real fontScale: 1.0
    property color widgetAccent: Theme.accentStrong

    readonly property var wCfg: root.widget && root.widget.config ? root.widget.config : ({})
    readonly property string wType: String(root.widget && root.widget.type ? root.widget.type : "banner")
    readonly property string wId: String(root.widget && root.widget.id ? root.widget.id : "")

    signal openTaskRequested(string taskId)
    signal openEventRequested(string eventId, var occurrence)
    signal openNoteRequested(string noteId)
    signal newTaskInStatusRequested(string statusId)
    signal runCommandRequested(string cmd)
    signal openCustomPageRequested(string pageId)
    signal revBump()

    function fs(basePx: int) : int {
        return Math.max(10, Math.round(basePx * root.fontScale));
    }

    // Instantiate just the selected body. Hidden widgets must not subscribe
    // to model changes, populate repeaters or perform their own queries.
    Loader {
        objectName: "ws-body-loader"
        anchors.fill: parent
        sourceComponent: {
            if (root._isTaskList) return root.taskListBody;
            switch (root.wType) {
            case "miniBoard": return root.miniBoardBody;
            case "pinnedTask": return root.pinnedTaskBody;
            case "quickAdd": return root.quickAddBody;
            case "dayPlan": return root.dayPlanBody;
            case "clock": return root.clockBody;
            case "focusTimer": return root.focusTimerBody;
            case "miniCalendar": return root.miniCalendarBody;
            case "pulse": return root.pulseBody;
            case "progressRing": return root.progressRingBody;
            case "gitStatus": return root.gitStatusBody;
            case "scratchpad": return root.scratchpadBody;
            case "note": return root.noteBody;
            case "waits": return root.waitsBody;
            case "people": return root.peopleBody;
            case "actionButton": return root.actionButtonBody;
            case "quickLinks": return root.quickLinksBody;
            case "banner": return root.bannerBody;
            case "imageWidget": return root.imageWidgetBody;
            case "divider": return root.dividerBody;
            default: return null;
            }
        }
    }

    function statusTasks(id: string, limit: int) : var {
        const query = 'status:"' + id.replace(/"/g, "") + '"';
        return AppController.queryTasksForWidget(query, limit).filter(t => t.status === id);
    }

    // ── 1. Task lists: statusColumn, queryList, inProgress, deadlines ──
    readonly property bool _isTaskList: wType === "statusColumn" || wType === "queryList"
                                     || wType === "inProgress" || wType === "deadlines"
    readonly property Component taskListBody: QQC.ScrollView {
        anchors.fill: parent
        clip: true
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

        ColumnLayout {
            width: parent.width
            spacing: Theme.spXs

            readonly property var taskRows: {
                void(root.rev);
                const cap = Math.max(2, Math.min(30, Number(root.wCfg.maxItems || 12)));
                let rows = [];
                if (root.wType === "statusColumn") {
                    const stId = String(root.wCfg.statusId || "prog");
                    rows = root.statusTasks(stId, 100);
                    const sb = String(root.wCfg.sortBy || "manual");
                    if (sb === "priority") {
                        const rank = { "P0": 0, "P1": 1, "P2": 2, "P3": 3 };
                        rows.sort((a, b) => ((rank[a.priority] !== undefined ? rank[a.priority] : 9) - (rank[b.priority] !== undefined ? rank[b.priority] : 9)));
                    } else if (sb === "due") {
                        rows.sort((a, b) => (a.dueAt ? new Date(a.dueAt).getTime() : 9e15) - (b.dueAt ? new Date(b.dueAt).getTime() : 9e15));
                    }
                    return rows.slice(0, cap);
                }
                if (root.wType === "inProgress") return AppController.queryTasksForWidget("is:open status:prog", cap);
                if (root.wType === "deadlines") {
                    return AppController.queryTasksForWidget("is:open due:overdue", cap)
                        .concat(AppController.queryTasksForWidget("is:open due:today", cap)).slice(0, cap);
                }
                return AppController.queryTasksForWidget(String(root.wCfg.query || "is:open"), cap);
            }

            Text {
                visible: parent.taskRows.length === 0
                textFormat: Text.PlainText
                text: I18n.t("ws.widget.emptyTasks")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: root.fs(Theme.fsSm)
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
                                font.pixelSize: root.fs(Theme.fsSm)
                                font.weight: Theme.fwTitle
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: text.length > 0
                                textFormat: Text.PlainText
                                text: {
                                    const p = [];
                                    if (root.wCfg.showKey !== false) p.push(String(tItem.modelData.key || tItem.modelData.id));
                                    if (root.wCfg.showPriority !== false && tItem.modelData.priority) p.push(tItem.modelData.priority);
                                    if (root.wCfg.showBranch !== false && tItem.modelData.branch) p.push(tItem.modelData.branch);
                                    if (root.wCfg.showDue !== false && tItem.modelData.dueAt) p.push(I18n.fmtDate(new Date(tItem.modelData.dueAt), "dayMonth"));
                                    if (root.wCfg.showChecklist !== false && Number(tItem.modelData.checklistTotal || 0) > 0) {
                                        p.push(tItem.modelData.checklistDone + "/" + tItem.modelData.checklistTotal);
                                    }
                                    return p.join(" · ");
                                }
                                color: Theme.textDim
                                font.family: Theme.fontMono
                                font.pixelSize: root.fs(Theme.fsXs)
                                elide: Text.ElideRight
                            }
                        }
                        PillButton {
                            z: 2
                            visible: root.wType === "inProgress" || root.wType === "statusColumn"
                            small: true
                            text: tItem.modelData.isTiming ? "⏸" : "▶"
                            onClicked: {
                                if (tItem.modelData.isTiming) AppController.stopTaskTimer(tItem.modelData.id);
                                else AppController.startTaskTimer(tItem.modelData.id);
                                root.revBump();
                            }
                        }
                    }
                    ClickArea {
                        id: tCA
                        label: tItem.modelData.title || ""
                        onActivated: root.openTaskRequested(String(tItem.modelData.id))
                    }
                }
            }
        }
    }

    // ── 2. miniBoard ──
    readonly property Component miniBoardBody: RowLayout {
        anchors.fill: parent
        spacing: Theme.spSm
        readonly property var boardCols: Array.isArray(root.wCfg.statuses) ? root.wCfg.statuses : ["todo", "prog", "rev"]

        Repeater {
            model: parent.boardCols
            delegate: Rectangle {
                id: mbCol
                required property string modelData
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.radiusMd
                color: Theme.bg2
                border.width: 1
                border.color: Theme.border
                clip: true

                readonly property var colTasks: {
                    void(root.rev);
                    const cap = Math.max(2, Number(root.wCfg.maxPerCol || 6));
                    return root.statusTasks(String(mbCol.modelData), cap);
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.spSm
                    spacing: Theme.spXs
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: {
                            const st = AppController.statuses || [];
                            for (let i = 0; i < st.length; i++) if (String(st[i].id) === mbCol.modelData) return String(st[i].name);
                            return mbCol.modelData;
                        }
                        color: root.widgetAccent
                        font.family: Theme.fontUi
                        font.pixelSize: root.fs(Theme.fsXs)
                        font.weight: Theme.fwHeading
                        elide: Text.ElideRight
                    }
                    Repeater {
                        model: mbCol.colTasks
                        delegate: Rectangle {
                            id: mbCard
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: Theme.px(30)
                            radius: Theme.radiusSm
                            color: mbCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
                            Text {
                                anchors.fill: parent; anchors.leftMargin: Theme.spXs; anchors.rightMargin: Theme.spXs
                                verticalAlignment: Text.AlignVCenter
                                textFormat: Text.PlainText; elide: Text.ElideRight
                                text: String(mbCard.modelData.title || "")
                                color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs)
                            }
                            ClickArea { id: mbCA; label: String(mbCard.modelData.title || ""); onActivated: root.openTaskRequested(String(mbCard.modelData.id)) }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // ── 3. pinnedTask ──
    readonly property Component pinnedTaskBody: ColumnLayout {
        id: ptCol
        anchors.fill: parent
        spacing: Theme.spSm
        readonly property var pt: {
            void(root.rev);
            const tid = String(root.wCfg.taskId || "");
            if (tid.length > 0) {
                const found = AppController.taskById(tid);
                if (found && found.id) return found;
            }
            const first = AppController.queryTasksForWidget("is:open", 1);
            return first.length > 0 ? first[0] : null;
        }
        Text {
            visible: !ptCol.pt
            textFormat: Text.PlainText
            text: I18n.t("ws.widget.emptyTasks")
            color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm)
        }
        Rectangle {
            visible: !!ptCol.pt
            Layout.fillWidth: true; Layout.fillHeight: true
            radius: Theme.radiusMd; color: Theme.bg2; border.width: 1; border.color: Theme.border
            ColumnLayout {
                anchors.fill: parent; anchors.margins: Theme.spMd; spacing: Theme.spXs
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        textFormat: Text.PlainText
                        text: ptCol.pt ? String(ptCol.pt.id || ptCol.pt.key || "") : ""
                        color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsXs); font.weight: Theme.fwHeading
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        z: 2; visible: root.wCfg.showTimer !== false
                        small: true; text: "▶"
                        onClicked: {
                            const t = ptCol.pt;
                            if (t && t.id) AppController.startTaskTimer(String(t.id));
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    textFormat: Text.PlainText; wrapMode: Text.WordWrap; elide: Text.ElideRight
                    text: ptCol.pt ? String(ptCol.pt.title || "") : ""
                    color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsMd); font.weight: Theme.fwHeading
                }
            }
            ClickArea {
                label: "pinned task"
                onActivated: {
                    const t = ptCol.pt;
                    if (t && t.id) root.openTaskRequested(String(t.id));
                }
            }
        }
    }

    // ── 4. quickAdd ──
    readonly property Component quickAddBody: RowLayout {
        anchors.fill: parent
        spacing: Theme.spSm
        DesktopField {
            id: qaField
            Layout.fillWidth: true
            implicitHeight: Theme.px(34)
            placeholderText: String(root.wCfg.placeholder || I18n.t("sidebar.newTask"))
            color: Theme.text; placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm)
            background: FieldFrame {}
            Keys.onReturnPressed: qaSubmit.clicked()
            Keys.onEnterPressed: qaSubmit.clicked()
        }
        PillButton {
            id: qaSubmit
            primary: true; solid: Style.fills
            text: "+"
            onClicked: {
                const title = qaField.text.trim();
                if (!title.length) return;
                const d = AppController.newTaskDraft(String(root.wCfg.defaultStatus || "todo"));
                d.title = title;
                if (root.wCfg.defaultPriority) d.priority = String(root.wCfg.defaultPriority);
                AppController.saveTask(d);
                qaField.text = "";
                root.revBump();
            }
        }
    }

    // ── 5. dayPlan ──
    readonly property Component dayPlanBody: QQC.ScrollView {
        anchors.fill: parent
        clip: true
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        ColumnLayout {
            width: parent.width
            spacing: Theme.spXs
            readonly property var blocks: {
                void(root.rev);
                const off = Number(root.wCfg.dayOffset || 0);
                const base = AppController.today;
                const day = off === 0 ? base : new Date(base.getFullYear(), base.getMonth(), base.getDate() + off);
                const out = [];
                if (root.wCfg.showMeetings !== false) {
                    const evs = AppController.eventOccurrences(day, day) || [];
                    for (let i = 0; i < evs.length; i++) {
                        const e = evs[i];
                        if (e.allDay) continue;
                        out.push({ kind: "event", id: e.id, occ: e.occurrenceDate || null, start: Number(e.start || 0), title: e.title || "", url: AppController.meetingJoinUrl(e.id) });
                    }
                }
                if (root.wCfg.showTasks !== false) {
                    const q = off === 1 ? "is:open scheduled:tomorrow" : "is:open scheduled:today";
                    const tasks = AppController.queryTasksForWidget(q, 20);
                    for (let j = 0; j < tasks.length; j++) {
                        const t = tasks[j];
                        const dt = t.scheduledAt ? new Date(t.scheduledAt) : null;
                        const hr = (dt && t.scheduledHasTime) ? (dt.getHours() + dt.getMinutes() / 60.0) : 24.0;
                        out.push({ kind: "task", id: t.id, occ: null, start: hr, title: t.title || t.id, url: "" });
                    }
                }
                out.sort((a, b) => a.start - b.start);
                return out;
            }
            Text { visible: parent.blocks.length === 0; textFormat: Text.PlainText; text: I18n.t("ws.widget.dayEmpty"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm) }
            Repeater {
                model: parent.blocks
                delegate: Rectangle {
                    id: dRow
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: Theme.px(34)
                    radius: Theme.radiusMd
                    color: dRow.modelData.kind === "event" ? Theme.meetingFill : (dCA.hovered ? Theme.surfaceCardHover : Theme.bg2)
                    border.width: 1; border.color: Theme.border
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: Theme.spSm; anchors.rightMargin: Theme.spSm; spacing: Theme.spSm
                        Text { textFormat: Text.PlainText; text: dRow.modelData.start < 24.0 ? Theme.fmtHour(dRow.modelData.start) : "—"; color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsXs) }
                        Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: dRow.modelData.title; color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm); elide: Text.ElideRight }
                        PillButton { z: 2; visible: dRow.modelData.kind === "event" && String(dRow.modelData.url || "").length > 0; small: true; text: I18n.t("today.join"); onClicked: AppController.openExternalLink(dRow.modelData.url) }
                    }
                    ClickArea { id: dCA; label: dRow.modelData.title; onActivated: { if (dRow.modelData.kind === "event") root.openEventRequested(dRow.modelData.id, dRow.modelData.occ); else root.openTaskRequested(dRow.modelData.id); } }
                }
            }
        }
    }

    // ── 6. clock ──
    readonly property Component clockBody: Item {
        id: clockRoot
        anchors.fill: parent
        property date nowDt: new Date()
        Timer { interval: root.wCfg.showSeconds ? 1000 : 15000; repeat: true; running: clockRoot.visible && AppController.appActive; onTriggered: clockRoot.nowDt = new Date() }
        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width
            spacing: Theme.sp2xs
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                textFormat: Text.PlainText
                text: {
                    const d = clockRoot.nowDt;
                    let h = d.getHours();
                    const m = ("0" + d.getMinutes()).slice(-2);
                    const s = root.wCfg.showSeconds ? (":" + ("0" + d.getSeconds()).slice(-2)) : "";
                    if (root.wCfg.hour24 === false) {
                        const ap = h >= 12 ? " PM" : " AM";
                        h = h % 12; if (h === 0) h = 12;
                        return h + ":" + m + s + ap;
                    }
                    return ("0" + h).slice(-2) + ":" + m + s;
                }
                color: root.widgetAccent
                font.family: Theme.fontMono
                font.pixelSize: root.fs(28)
                font.weight: Theme.fwHeading
            }
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                visible: root.wCfg.showDate !== false
                textFormat: Text.PlainText
                text: I18n.fmtDate(clockRoot.nowDt, "weekdayDayMonth")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: root.fs(Theme.fsSm)
            }
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                visible: String(root.wCfg.greeting || "").length > 0
                textFormat: Text.PlainText
                text: String(root.wCfg.greeting || "")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: root.fs(Theme.fsXs)
            }
        }
    }

    // ── 7. focusTimer ──
    readonly property Component focusTimerBody: ColumnLayout {
        id: ftCol
        anchors.fill: parent
        spacing: Theme.spSm
        property int tick: 0
        Timer {
            interval: 1000
            repeat: true
            running: ftCol.visible && ftCol.active && AppController.appActive
            onTriggered: ftCol.tick++
        }
        Connections {
            target: AppController.tasks
            function onDataChanged() { ftCol.tick++; }
            function onModelReset() { ftCol.tick++; }
        }
        readonly property var rt: { void(ftCol.tick); void(root.rev); return AppController.runningTimer() || ({}); }
        readonly property bool active: !!rt.id

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            Rectangle { Layout.preferredWidth: 8; Layout.preferredHeight: 8; radius: 4; color: ftCol.active ? Theme.signalNow : Theme.textDim }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText; elide: Text.ElideRight
                text: ftCol.active ? String(ftCol.rt.title || ftCol.rt.id) : I18n.t("ws.widget.timerIdle")
                color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm); font.weight: Theme.fwTitle
            }
        }
        Text {
            visible: ftCol.active
            textFormat: Text.PlainText
            text: {
                void(ftCol.tick);
                const secs = ftCol.active ? AppController.elapsedSecondsFor(String(ftCol.rt.id)) : 0;
                const h = Math.floor(secs / 3600);
                const m = Math.floor((secs % 3600) / 60);
                const s = secs % 60;
                return (h > 0 ? (h + ":") : "") + ("0" + m).slice(-2) + ":" + ("0" + s).slice(-2);
            }
            color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(22); font.weight: Theme.fwHeading
        }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.spXs
            PillButton {
                visible: ftCol.active; small: true; primary: true; solid: Style.fills
                text: I18n.t("traymenu.stopTimer")
                onClicked: { AppController.stopTaskTimer(String(ftCol.rt.id)); root.revBump(); }
            }
            PillButton {
                visible: !ftCol.active && root.wCfg.showIdlePicker !== false; small: true; primary: true; solid: Style.fills
                text: "▶ " + I18n.t("ws.widget.startTopTask")
                onClicked: {
                    const hits = AppController.queryTasksForWidget("is:open", 1);
                    if (hits.length > 0) { AppController.startTaskTimer(String(hits[0].id)); root.revBump(); }
                }
            }
        }
        Item { Layout.fillHeight: true }
    }

    // ── 8. miniCalendar (7-day strip) ──
    readonly property Component miniCalendarBody: RowLayout {
        anchors.fill: parent
        spacing: Theme.spXs
        readonly property var weekLoads: {
            void(root.rev);
            const t = AppController.today;
            return AppController.dayLoads(t, 7) || [];
        }
        Repeater {
            model: parent.weekLoads
            delegate: Rectangle {
                id: dayCell
                required property var modelData
                required property int index
                Layout.fillWidth: true; Layout.fillHeight: true
                radius: Theme.radiusMd
                readonly property bool isToday: dayCell.index === 0
                color: dayCell.isToday ? Theme.accentSoft : Theme.bg2
                border.width: 1
                border.color: dayCell.isToday ? root.widgetAccent : Theme.border
                Column {
                    anchors.centerIn: parent; spacing: Theme.sp2xs
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        textFormat: Text.PlainText
                        text: {
                            const b = AppController.today;
                            const d = new Date(b.getFullYear(), b.getMonth(), b.getDate() + dayCell.index);
                            return String(d.getDate());
                        }
                        color: dayCell.isToday ? root.widgetAccent : Theme.text
                        font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsMd); font.weight: Theme.fwHeading
                    }
                    Text {
                        visible: root.wCfg.showDots !== false
                        anchors.horizontalCenter: parent.horizontalCenter
                        textFormat: Text.PlainText
                        text: Number(dayCell.modelData.taskCount || 0) > 0 ? (String(dayCell.modelData.taskCount) + "t") : "·"
                        color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsXs)
                    }
                }
            }
        }
    }

    // ── 9. pulse ──
    readonly property Component pulseBody: GridLayout {
        id: pulseGrid
        anchors.fill: parent
        columns: String(root.wCfg.layoutMode || "grid") === "row" ? 4 : 2
        columnSpacing: Theme.spSm; rowSpacing: Theme.spSm
        readonly property var summary: {
            void(root.rev);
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
        Rectangle { visible: root.wCfg.showProg !== false; Layout.fillWidth: true; Layout.fillHeight: true; implicitHeight: Theme.px(44); radius: Theme.radiusMd; color: Theme.bg2; Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: String(pulseGrid.summary.prog); color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsLg); font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.active"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) } } }
        Rectangle { visible: root.wCfg.showOpen !== false; Layout.fillWidth: true; Layout.fillHeight: true; implicitHeight: Theme.px(44); radius: Theme.radiusMd; color: Theme.bg2; Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: String(pulseGrid.summary.open); color: Theme.text; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsLg); font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.open"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) } } }
        Rectangle { visible: root.wCfg.showDone !== false; Layout.fillWidth: true; Layout.fillHeight: true; implicitHeight: Theme.px(44); radius: Theme.radiusMd; color: Theme.bg2; Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: String(pulseGrid.summary.done); color: Theme.success; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsLg); font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.done"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) } } }
        Rectangle { visible: root.wCfg.showMins !== false; Layout.fillWidth: true; Layout.fillHeight: true; implicitHeight: Theme.px(44); radius: Theme.radiusMd; color: Theme.bg2; Column { anchors.centerIn: parent; Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.fmtMinutes(pulseGrid.summary.mins); color: Theme.signalNow; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsLg); font.weight: Theme.fwHeading } Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: I18n.t("ws.pulse.tracked"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) } } }
    }

    // ── 10. progressRing ──
    readonly property Component progressRingBody: Item {
        id: ringItem
        anchors.fill: parent
        readonly property int currentVal: {
            void(root.rev);
            const metric = String(root.wCfg.metric || "doneToday");
            if (metric === "p0p1Open") return AppController.queryTasksForWidget("is:open priority:p0,p1", 100).length;
            const m = AppController.tasks;
            const rCat = m.roleOf("category"), rArch = m.roleOf("archived"), rTime = m.roleOf("trackedSeconds");
            let done = 0, secs = 0;
            for (let i = 0; i < m.rowCount(); i++) {
                const idx = m.index(i, 0);
                if (m.data(idx, rArch)) continue;
                if (String(m.data(idx, rCat) || "") === "done") done++;
                secs += Number(m.data(idx, rTime) || 0);
            }
            return metric === "focusMins" ? Math.round(secs / 60) : done;
        }
        readonly property int targetVal: Math.max(1, Number(root.wCfg.target || 5))
        readonly property real pct: Math.max(0.0, Math.min(1.0, currentVal / targetVal))

        RowLayout {
            anchors.centerIn: parent
            spacing: Theme.spMd
            Item {
                Layout.preferredWidth: Theme.px(74); Layout.preferredHeight: Theme.px(74)
                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: Theme.border; strokeWidth: 7; fillColor: "transparent"
                        PathAngleArc { centerX: 37; centerY: 37; radiusX: 30; radiusY: 30; startAngle: -90; sweepAngle: 360 }
                    }
                    ShapePath {
                        strokeColor: root.widgetAccent; strokeWidth: 7; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                        PathAngleArc { centerX: 37; centerY: 37; radiusX: 30; radiusY: 30; startAngle: -90; sweepAngle: Math.round(360 * ringItem.pct) }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: Math.round(ringItem.pct * 100) + "%"
                    color: Theme.text; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsMd); font.weight: Theme.fwHeading
                }
            }
            ColumnLayout {
                spacing: Theme.sp2xs
                Text { textFormat: Text.PlainText; text: ringItem.currentVal + " / " + ringItem.targetVal; color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsLg); font.weight: Theme.fwHeading }
                Text { textFormat: Text.PlainText; text: I18n.t("ws.insp.m." + (String(root.wCfg.metric || "doneToday") === "p0p1Open" ? "p0p1" : String(root.wCfg.metric || "doneToday"))); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
            }
        }
    }

    // ── 11. gitStatus ──
    readonly property Component gitStatusBody: ColumnLayout {
        id: gsCol
        anchors.fill: parent
        spacing: Theme.spSm
        readonly property var st: { void(root.rev); return AppController.gitSyncStatus() || ({}); }
        readonly property int branchTasks: { void(root.rev); return AppController.queryTasksForWidget("is:open has:branch", 100).length; }
        Text {
            Layout.fillWidth: true; textFormat: Text.PlainText; elide: Text.ElideRight
            text: String(gsCol.st.remote || "").length > 0 ? String(gsCol.st.remote) : I18n.t("ws.widget.gitNoRemote")
            color: Theme.text; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsXs)
        }
        Text {
            visible: root.wCfg.showBranchCount !== false
            textFormat: Text.PlainText
            text: I18n.t("ws.widget.gitBranches").arg(gsCol.branchTasks)
            color: root.widgetAccent; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm)
        }
        PillButton {
            visible: root.wCfg.showSyncBtn !== false && String(gsCol.st.remote || "").length > 0
            small: true; primary: true; solid: Style.fills
            text: I18n.t("ws.act.gitSync")
            onClicked: AppController.runPersonalGitSync()
        }
        Item { Layout.fillHeight: true }
    }

    // ── 12. scratchpad ──
    readonly property Component scratchpadBody: ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spXs
        QQC.ScrollView {
            Layout.fillWidth: true; Layout.fillHeight: true; clip: true
            QQC.TextArea {
                id: wScratch
                Keys.onPressed: (event) => { DesktopKeys.atEdge(wScratch, event); }
                QQC.ContextMenu.menu: TextEditMenu { editor: wScratch }
                background: Rectangle { radius: Theme.radiusMd; color: Theme.bg2; border.width: 1; border.color: Theme.border }
                color: Theme.text; placeholderText: I18n.t("companion.scratchpad.hint"); placeholderTextColor: Theme.textDim
                font.family: root.wCfg.monoFont !== false ? Theme.fontMono : Theme.fontUi
                font.pixelSize: root.fs(Theme.fsXs); wrapMode: TextEdit.Wrap; selectByMouse: true
                property bool ready: false
                Component.onCompleted: {
                    wScratch.text = AppController.scratchpadText();
                    wScratch.ready = true;
                }
                onTextChanged: if (wScratch.ready) wScratchSave.restart()
                Component.onDestruction: if (wScratchSave.running) AppController.setScratchpadText(wScratch.text)
                Timer { id: wScratchSave; interval: 450; onTriggered: AppController.setScratchpadText(wScratch.text) }
            }
        }
        PillButton {
            visible: root.wCfg.showExtract !== false
            small: true; text: I18n.t("companion.extractTasks")
            onClicked: {
                AppController.setScratchpadText(wScratch.text);
                const n = AppController.extractNoteActionItems(AppController.scratchpadNoteId());
                wScratch.text = AppController.scratchpadText();
                AppController.showToast(n > 0 ? I18n.t("companion.extracted").arg(n) : I18n.t("companion.extractNone"));
            }
        }
    }

    // ── 13. note ──
    readonly property Component noteBody: ColumnLayout {
        id: noteWidgetCol
        anchors.fill: parent
        spacing: Theme.spXs
        readonly property string chosenNoteId: {
            void(root.rev);
            if (root.wCfg.noteId && String(root.wCfg.noteId).length > 0) return String(root.wCfg.noteId);
            const rec = AppController.recentNotes(1);
            return rec && rec.length > 0 ? String(rec[0].id || "") : "";
        }
        QQC.ScrollView {
            Layout.fillWidth: true; Layout.fillHeight: true; clip: true
            Text {
                width: noteWidgetCol.width
                textFormat: Text.PlainText; wrapMode: Text.WordWrap
                text: { void(root.rev); const nid = noteWidgetCol.chosenNoteId; return nid ? AppController.noteBody(nid) : I18n.t("ws.widget.noNote"); }
                color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm)
            }
        }
        PillButton { visible: noteWidgetCol.chosenNoteId.length > 0; small: true; text: I18n.t("companion.openInNotes"); onClicked: root.openNoteRequested(noteWidgetCol.chosenNoteId) }
    }

    // ── 14. waits ──
    readonly property Component waitsBody: QQC.ScrollView {
        anchors.fill: parent
        clip: true
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        ColumnLayout {
            width: parent.width; spacing: Theme.spXs
            readonly property var rows: { void(root.rev); return (AppController.mrWaitRows() || []).slice(0, Number(root.wCfg.maxItems || 8)); }
            Text { visible: parent.rows.length === 0; textFormat: Text.PlainText; text: I18n.t("waits.empty"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm) }
            Repeater {
                model: parent.rows
                delegate: Rectangle {
                    id: wr; required property var modelData
                    Layout.fillWidth: true; implicitHeight: Theme.px(32); radius: Theme.radiusMd
                    color: wrCA.hovered ? Theme.surfaceCardHover : Theme.bg2; border.width: 1; border.color: Theme.border
                    RowLayout {
                        anchors.fill: parent; anchors.margins: Theme.spSm
                        Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: String(wr.modelData.title || ""); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs); elide: Text.ElideRight }
                        Text { visible: root.wCfg.showAge !== false; textFormat: Text.PlainText; text: String(wr.modelData.age || ""); color: Theme.textDim; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsXs) }
                    }
                    ClickArea { id: wrCA; label: String(wr.modelData.title || ""); onActivated: { if (wr.modelData.taskId) root.openTaskRequested(String(wr.modelData.taskId)); else if (wr.modelData.url) AppController.openExternalLink(String(wr.modelData.url)); } }
                }
            }
        }
    }

    // ── 15. people ──
    readonly property Component peopleBody: QQC.ScrollView {
        anchors.fill: parent
        clip: true
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        ColumnLayout {
            width: parent.width; spacing: Theme.spXs
            readonly property var peopleRows: {
                void(root.rev);
                const m = AppController.people;
                const onlyTodo = String(root.wCfg.filterMode || "todo") === "todo";
                const out = [];
                for (let i = 0; i < m.rowCount(); i++) {
                    const idx = m.index(i, 0);
                    const id = String(m.data(idx, Qt.UserRole + 1) || "");
                    const nm = String(m.data(idx, Qt.UserRole + 2) || "");
                    const q = String(m.data(idx, Qt.UserRole + 5) || "");
                    const st = String(m.data(idx, Qt.UserRole + 6) || "");
                    if (!onlyTodo || st === "todo") out.push({ id: id, name: nm, question: q });
                }
                return out;
            }
            Text { visible: parent.peopleRows.length === 0; textFormat: Text.PlainText; text: I18n.t("ws.widget.noPings"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm) }
            Repeater {
                model: parent.peopleRows
                delegate: RowLayout {
                    id: prRow; required property var modelData
                    Layout.fillWidth: true; spacing: Theme.spSm
                    Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: prRow.modelData.name + (prRow.modelData.question ? " — " + prRow.modelData.question : ""); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs); elide: Text.ElideRight }
                    PillButton {
                        visible: root.wCfg.showWroteBtn !== false
                        small: true; text: I18n.t("today.wrote")
                        onClicked: { const d = AppController.personById(prRow.modelData.id); if (d && d.id) { d.state = "idle"; AppController.savePerson(d); root.revBump(); } }
                    }
                }
            }
        }
    }

    // ── 16. actionButton ──
    readonly property Component actionButtonBody: Item {
        anchors.fill: parent
        PillButton {
            anchors.centerIn: parent
            width: Math.min(parent.width, Math.max(Theme.px(110), implicitWidth))
            primary: true; solid: Style.fills
            text: {
                if (root.wCfg.label && String(root.wCfg.label).length > 0) return String(root.wCfg.label);
                const a = String(root.wCfg.action || "task.new");
                if (a === "dailyNote") return I18n.t("ws.act.dailyNote");
                if (a === "sync.git") return I18n.t("ws.act.gitSync");
                if (a === "theme.toggle") return I18n.t("ws.act.theme");
                if (a === "openUrl") return I18n.t("ws.act.openUrl");
                return I18n.t("ws.act.newTask");
            }
            onClicked: {
                const a = String(root.wCfg.action || "task.new");
                if (a === "dailyNote") {
                    const nid = AppController.openDailyNote();
                    if (nid) root.openNoteRequested(nid);
                } else if (a === "sync.git") AppController.runPersonalGitSync();
                else if (a === "theme.toggle") root.runCommandRequested("theme.toggle");
                else if (a === "openUrl" && String(root.wCfg.target || "").length > 0) AppController.openExternalLink(String(root.wCfg.target));
                else if (a === "openView" && String(root.wCfg.target || "").length > 0) root.runCommandRequested("view." + String(root.wCfg.target));
                else root.newTaskInStatusRequested("todo");
            }
        }
    }

    // ── 17. quickLinks ──
    readonly property Component quickLinksBody: Flow {
        anchors.fill: parent
        spacing: Theme.spXs
        Repeater {
            model: Array.isArray(root.wCfg.items) ? root.wCfg.items : []
            delegate: PillButton {
                id: qlBtn; required property var modelData
                small: true
                text: String(qlBtn.modelData.label || "Link")
                onClicked: {
                    const tgt = String(qlBtn.modelData.target || "");
                    if (tgt.indexOf("view:") === 0) root.runCommandRequested("view." + tgt.slice(5));
                    else if (tgt.indexOf("page:") === 0) root.openCustomPageRequested(tgt.slice(5));
                    else if (tgt.length > 0) AppController.openExternalLink(tgt);
                }
            }
        }
    }

    // ── 18. banner ──
    readonly property Component bannerBody: QQC.TextArea {
        id: bannerBodyField
        Keys.onPressed: (event) => { DesktopKeys.atEdge(bannerBodyField, event); }
        QQC.ContextMenu.menu: TextEditMenu { editor: bannerBodyField }
        anchors.fill: parent
        readOnly: !Workspace.editMode
        text: String(root.wCfg.body || "")
        placeholderText: Workspace.editMode ? I18n.t("ws.widget.banner.bodyPh") : ""
        placeholderTextColor: Theme.textDim
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: root.fs(Theme.fsMd)
        wrapMode: TextEdit.Wrap
        background: Item {}
        onEditingFinished: Workspace.updateWidget(root.pageId, root.wId, { config: { body: bannerBodyField.text } })
    }

    // ── 19. imageWidget ──
    readonly property Component imageWidgetBody: Item {
        anchors.fill: parent
        Rectangle {
            anchors.fill: parent
            radius: root.wCfg.circleFrame ? Math.min(width, height) / 2 : Theme.radiusMd
            color: Theme.bg2
            clip: true
            Image {
                anchors.fill: parent
                visible: String(root.wCfg.imageUrl || "").length > 0
                source: String(root.wCfg.imageUrl || "")
                fillMode: String(root.wCfg.fit || "cover") === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                asynchronous: true
            }
            Column {
                visible: String(root.wCfg.imageUrl || "").length === 0
                anchors.centerIn: parent; spacing: Theme.spXs
                Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "sun"; size: Theme.px(24); color: Theme.textDim }
                Text { textFormat: Text.PlainText; text: I18n.t("ws.widget.pickImageHint"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
            }
            Rectangle {
                visible: String(root.wCfg.caption || "").length > 0
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: capT.implicitHeight + 2 * Theme.spXs
                color: Theme.withAlpha(Theme.scrim, 0.65)
                Text { id: capT; anchors.centerIn: parent; textFormat: Text.PlainText; text: String(root.wCfg.caption || ""); color: Theme.textOn(Theme.scrim); font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
            }
        }
    }

    // ── 20. divider ──
    readonly property Component dividerBody: Item {
        anchors.fill: parent
        readonly property bool vert: String(root.wCfg.orientation || "horizontal") === "vertical"
        Rectangle {
            anchors.centerIn: parent
            width: parent.vert ? Math.max(1, Number(root.wCfg.thickness || 1)) : parent.width
            height: parent.vert ? parent.height : Math.max(1, Number(root.wCfg.thickness || 1))
            color: root.widgetAccent
            opacity: 0.65
        }
        Rectangle {
            visible: String(root.wCfg.label || "").length > 0
            anchors.centerIn: parent
            implicitWidth: divLab.implicitWidth + 2 * Theme.spSm
            implicitHeight: divLab.implicitHeight + 2
            radius: Theme.radiusSm
            color: Theme.panel
            Text { id: divLab; anchors.centerIn: parent; textFormat: Text.PlainText; text: String(root.wCfg.label || ""); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
        }
    }
}
