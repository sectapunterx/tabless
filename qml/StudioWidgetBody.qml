pragma ComponentBehavior: Bound
import QtQuick
import "DayPlanRows.js" as DayPlanRows
import "TaskDates.js" as TaskDates
import "WorkspacePresets.js" as WP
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
    property bool activeView: visible
    function requestTimer(taskId: string, allowPause: bool) {
        TaskTimer.request(root.Window.window, taskId, allowPause);
    }
    property bool inViewport: visible
    // Use this revision in the result of each controller query. An unused
    // read does not reliably subscribe a compiled binding to changes.
    property int rev: 0
    property var suppliedSummary
    readonly property var summary: !["gitStatus","pulse","progressRing"].includes(wType) ? ({})
        : suppliedSummary || taskPage({type:"summary"}, 0, 0)
    property real fontScale: 1.0
    property color widgetAccent: Theme.accentStrong

    readonly property var wCfg: root.widget && root.widget.config ? root.widget.config : ({})
    readonly property string wType: String(root.widget && root.widget.type ? root.widget.type : "banner")
    readonly property string wId: String(root.widget && root.widget.id ? root.widget.id : "")

    signal openTaskRequested(string taskId)
    signal openEventRequested(string eventId, var occurrence)
    signal openDayRequested(date day)
    signal openNoteRequested(string noteId, int line)
    signal internalLinkActivated(string kind, string target)
    signal switchProfileRequested(string profileId)
    signal reviewCaptureRequested(var request)
    signal taskCaptured(string title, string taskId)
    signal personEditRequested(string id)
    signal personAddRequested()
    signal newTaskInStatusRequested(string statusId)
    signal runCommandRequested(string cmd)
    signal openCustomPageRequested(string pageId)
    signal revBump()

    function fs(basePx: int) : int {
        return Math.max(10, Math.round(basePx * root.fontScale));
    }

    // Keep an action inside the card even when its translated label needs
    // two lines. Use the same buttons, focus rings and shortcuts as elsewhere.
    component WidgetAction: PillButton {
        id: button
        small: true
        actionHint: text
        Layout.maximumWidth: root.width
        leftPadding: root.width < Theme.px(175) ? Theme.spXs : small ? Theme.spLg : Theme.spXl
        rightPadding: leftPadding
        Binding { target: button.contentItem; property: "wrapMode"; value: Text.Wrap }
        Binding { target: button.contentItem; property: "maximumLineCount"; value: 2 }
        Binding { target: button.contentItem; property: "elide"; value: Text.ElideRight }
    }

    // Instantiate just the selected body. Hidden widgets must not subscribe
    // to model changes, populate repeaters or perform their own queries.
    Loader {
        objectName: "ws-body-loader"
        anchors.fill: parent
        sourceComponent: {
            switch (root.wType) {
            case "statusColumn":
            case "queryList":
            case "inProgress":
            case "deadlines":
                return root.taskListBody;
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

    component TaskHit: ClickArea {
        id: hit
        required property string ticket
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onActivated: root.openTaskRequested(ticket)
        onContextRequested: menu.popup()
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                menu.openMenu();
                event.accepted = true;
            }
        }
        TaskMenuHost {
            id: menu
            taskId: hit.ticket
            anchorItem: hit
            onOpenRequested: root.openTaskRequested(hit.ticket)
        }
    }

    function taskPage(options, offset, limit) {
        if (root.rev < 0 || !AppController.activeProfileId || !AppController.today) return {rows: [], total: 0};
        return AppController.widgetTaskPage(options, offset, limit);
    }

    component DueLine: Text {
        id: deadline
        required property var task
        readonly property int days: task && task.dueAt ? TaskDates.daysFrom(task.dueAt, AppController.today) : 1
        readonly property bool late: !!task && task.category !== "done" && days < 0
        // The dashboard refreshes on activation and each minute. A passed
        // hour today is still part of today's deadlines in the daily count.
        readonly property bool passedToday: days === 0 && task.category !== "done" && !!task.dueHasTime
                                            && Math.floor(task.dueAt.getTime() / 60000) < Math.floor(Date.now() / 60000)
        Layout.fillWidth: true
        visible: root.wCfg.showDue !== false && !!text
        objectName: "studio-due-" + (task ? task.id : "")
        textFormat: Text.PlainText
        text: {
            if (!task || !task.dueAt) return "";
            if (passedToday) return I18n.t("ws.deadline.passed").arg(I18n.fmtTime(task.dueAt));
            const value = TaskDates.cardText(task.dueAt, task.dueHasTime, AppController.today, task.category === "done");
            return late ? value : I18n.t("list.due").arg(value);
        }
        color: late ? Theme.danger : days <= 1 && task && task.category !== "done" ? Theme.warning : Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: root.fs(Theme.fsSm)
        wrapMode: Text.Wrap
    }

    component Pager: RowLayout {
        id: pager
        required property int size
        required property int offset
        required property int total
        signal step(int value)
        readonly property bool compact: width < Theme.px(152)
        Layout.fillWidth: true
        visible: offset > 0 || total > size
        spacing: Theme.spXs
        PillButton {
            small: true
            text: "‹"
            leftPadding: pager.compact ? Theme.spSm : Theme.spLg
            rightPadding: leftPadding
            actionHint: I18n.t("ws.widget.previousPage")
            Accessible.name: actionHint
            enabled: pager.offset > 0
            onClicked: pager.step(Math.max(0, Math.min(pager.offset - pager.size, Math.floor(Math.max(0, pager.total - 1) / pager.size) * pager.size)))
        }
        Text {
            Layout.fillWidth: true
            text: pager.compact ? (Math.floor(pager.offset / pager.size) + 1) + "/" + Math.ceil(pager.total / pager.size)
                  : Math.min(pager.offset + 1, pager.total) + "–" + Math.min(pager.total, pager.offset + pager.size) + " / " + pager.total
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            color: Theme.textMuted
            font.pixelSize: root.fs(Theme.fsXs)
        }
        PillButton {
            small: true
            objectName: "studio-page-next"
            text: "›"
            leftPadding: pager.compact ? Theme.spSm : Theme.spLg
            rightPadding: leftPadding
            actionHint: I18n.t("ws.widget.nextPage")
            Accessible.name: actionHint
            enabled: pager.offset + pager.size < pager.total
            onClicked: pager.step(pager.offset + pager.size)
        }
    }

    // Only the visible slice is materialized, after filtering and ordering.
    readonly property Component taskListBody: QQC.ScrollView {
        id: listScroll
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

        ColumnLayout {
            id: listColumn
            width: listScroll.availableWidth
            spacing: Theme.spXs
            property int offset: 0
            readonly property int cap: Math.max(1, Math.min(100, Number(root.wCfg.maxItems || 12)))
            readonly property var request: ({
                type: root.wType, statusId: String(root.wCfg.statusId || "prog"),
                query: root.wType === "queryList" ? String(root.wCfg.query || "is:open") : "",
                sortBy: String(root.wCfg.sortBy || (root.wType === "deadlines" ? "due" : "manual"))
            })
            onRequestChanged: offset = 0
            readonly property var result: root.taskPage(request, offset, cap)
            readonly property var taskRows: result.rows || []
            onResultChanged: if (offset > 0 && result && offset >= result.total)
                Qt.callLater(listColumn.clampPage)
            function clampPage() {
                if (offset >= result.total) offset = Math.floor(Math.max(0, result.total - 1) / cap) * cap;
            }

            Text {
                Layout.fillWidth: true
                visible: listColumn.taskRows.length === 0
                textFormat: Text.PlainText
                text: listColumn.result.error || I18n.t("ws.widget.emptyTasks")
                color: listColumn.result.error ? Theme.warning : Theme.textDim
                wrapMode: Text.Wrap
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
                    color: tCA.hovered ? Theme.surfaceCardHover : modelData.isTiming && Style.fills ? Theme.workFill : Theme.bg2
                    border.width: 1
                    border.color: tCA.hovered ? Theme.borderStrong : modelData.isTiming && Style.fills ? Theme.workEdge : Theme.border
                    GridLayout {
                        id: tRow
                        readonly property bool compact: tItem.width < Theme.px(172)
                        readonly property bool timer: root.wType === "inProgress" || root.wType === "statusColumn"
                        z: 1
                        anchors.fill: parent
                        anchors.margins: Theme.spSm
                        readonly property int first: compact ? 0 : 1
                        columns: first + (timer ? 2 : 1)
                        columnSpacing: compact ? Theme.spXs : Theme.spSm
                        rowSpacing: 1
                        StatusRing {
                            visible: !tRow.compact
                            Layout.row: 0
                            Layout.column: 0
                            Layout.rowSpan: 3
                            // Software-rendered Shape paths may paint past a
                            // nested clip. Keep the row layout stable at edges.
                            opacity: {
                                const view = listScroll.contentItem as Flickable;
                                const top = tItem.y + tRow.y + y;
                                return !view || (top >= view.contentY && top + height <= view.contentY + view.height) ? 1 : 0;
                            }
                            category: tItem.modelData.category || "todo"
                            subject: tItem.modelData.id
                        }
                        Text {
                            Layout.row: 0
                            Layout.column: tRow.first
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: tItem.modelData.title || ""
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: root.fs(tRow.compact ? Theme.fsSm : Theme.fsMd)
                            font.weight: Theme.fwTitle
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        PillButton {
                            z: 2
                            visible: tRow.timer
                            Layout.row: 0
                            Layout.column: tRow.first + 1
                            Layout.rowSpan: tRow.compact ? 1 : 3
                            small: true
                            leftPadding: tRow.compact ? Theme.spXs : Theme.spLg
                            rightPadding: leftPadding
                            text: tItem.modelData.isTiming ? "⏸" : "▶"
                            actionHint: I18n.t(tItem.modelData.isTiming ? "taskcard.stopTimer" : "taskcard.startTimer")
                            onClicked: {
                                root.requestTimer(tItem.modelData.id, true);
                                root.revBump();
                            }
                        }
                        DueLine {
                            task: tItem.modelData
                            Layout.row: 1
                            Layout.column: tRow.first
                            Layout.columnSpan: tRow.compact ? tRow.columns : 1
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.row: 2
                            Layout.column: tRow.first
                            Layout.columnSpan: tRow.compact ? tRow.columns : 1
                            visible: text.length > 0
                            textFormat: Text.PlainText
                            text: {
                                const p = [];
                                if (root.wCfg.showKey !== false) p.push(String(tItem.modelData.key || tItem.modelData.id));
                                if (root.wCfg.showPriority !== false && tItem.modelData.priority) p.push(tItem.modelData.priority);
                                if (root.wCfg.showChecklist !== false && Number(tItem.modelData.checklistTotal || 0) > 0) {
                                    p.push(tItem.modelData.checklistDone + "/" + tItem.modelData.checklistTotal);
                                }
                                if (root.wCfg.showBranch !== false && tItem.modelData.branch) p.push(tItem.modelData.branch);
                                return p.join(" · ");
                            }
                            color: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: root.fs(Theme.fsXs)
                            elide: Text.ElideRight
                        }
                    }
                    TaskHit {
                        id: tCA
                        ticket: String(tItem.modelData.id)
                        label: tItem.modelData.title || ""
                    }
                }
            }
            Pager {
                size: listColumn.cap
                total: listColumn.result.total || 0
                offset: listColumn.offset
                onStep: (n) => {
                    listColumn.offset = n;
                    listScroll.contentItem.contentY = 0;
                }
            }
        }
    }

    readonly property Component miniBoardBody: QQC.ScrollView {
        id: boardViewport
        anchors.fill: parent
        clip: true
        contentHeight: availableHeight
        QQC.ScrollBar.vertical.policy: QQC.ScrollBar.AlwaysOff
        readonly property var boardCols: WP.boardColumns(root.wCfg.statuses)
        RowLayout {
            width: boardViewport.boardCols.length <= 1 ? boardViewport.availableWidth
                 : Math.max(boardViewport.availableWidth, boardViewport.boardCols.length * Math.min(Theme.px(136), boardViewport.availableWidth)
                            + spacing * (boardViewport.boardCols.length - 1))
            height: boardViewport.availableHeight
            spacing: Theme.spSm
            WidgetAction {
                objectName: "studio-choose-columns"
                visible: boardViewport.boardCols.length === 0
                Layout.maximumWidth: boardViewport.availableWidth
                Layout.alignment: Qt.AlignCenter
                text: I18n.t("ws.studio.chooseColumns")
                onClicked: {
                    const widgetId = root.wId;
                    Workspace.enterEdit();
                    Workspace.selectWidget(widgetId);
                }
            }
            Repeater {
                model: boardViewport.boardCols
                delegate: Rectangle {
                    id: mbCol
                    required property string modelData
                    objectName: "studio-column-" + modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    radius: Theme.radiusMd
                    color: Theme.bg2
                    border.color: Theme.border
                    clip: true
                    property int offset: 0
                    readonly property int cap: Math.max(1, Number(root.wCfg.maxPerCol || 6))
                    readonly property var result: root.taskPage({type: "statusColumn", statusId: modelData}, offset, cap)
                    readonly property var colTasks: result.rows || []
                    onResultChanged: if (offset > 0 && result && offset >= result.total)
                        Qt.callLater(mbCol.clampPage)
                    function clampPage() {
                        if (offset >= result.total) offset = Math.floor(Math.max(0, result.total - 1) / cap) * cap;
                    }
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Theme.spSm
                        spacing: Theme.spXs
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: {
                                if (mbCol.result.error) return mbCol.result.error;
                                const st = AppController.statuses || [];
                                for (let i = 0; i < st.length; i++) {
                                    if (String(st[i].id) === mbCol.modelData)
                                        return String(st[i].name) + " · " + mbCol.result.total;
                                }
                                return mbCol.modelData;
                            }
                            color: mbCol.result.error ? Theme.warning : root.widgetAccent
                            wrapMode: Text.Wrap
                            maximumLineCount: mbCol.result.error ? 4 : 2
                            font.family: Theme.fontUi
                            font.pixelSize: root.fs(Theme.fsSm)
                            font.weight: Theme.fwHeading
                            elide: Text.ElideRight
                        }
                        ListView {
                            id: mbList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: Theme.spXs
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: mbCol.colTasks
                            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
                            delegate: Rectangle {
                                id: mbCard
                                required property var modelData
                                width: mbList.width
                                height: Math.max(Theme.px(42), taskLines.implicitHeight + 2 * Theme.spXs)
                                radius: Theme.radiusSm
                                color: mbCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
                                Column {
                                    id: taskLines
                                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Theme.spXs }
                                    spacing: Theme.sp2xs
                                    Text {
                                        width: parent.width
                                        textFormat: Text.PlainText
                                        text: mbCard.modelData.title || ""
                                        color: Theme.text
                                        maximumLineCount: 2
                                        wrapMode: Text.Wrap
                                        elide: Text.ElideRight
                                        font.family: Theme.fontUi
                                        font.weight: Theme.fwTitle
                                        font.pixelSize: root.fs(mbCard.width > Theme.px(185) ? Theme.fsMd : Theme.fsSm)
                                    }
                                    Text {
                                        width: parent.width
                                        textFormat: Text.PlainText
                                        text: mbCard.modelData.key || mbCard.modelData.id
                                        color: Theme.textMuted
                                        elide: Text.ElideRight
                                        font.family: Theme.fontMono
                                        font.pixelSize: root.fs(Theme.fsXs)
                                    }
                                }
                                TaskHit {
                                    id: mbCA
                                    ticket: String(mbCard.modelData.id)
                                    label: String(mbCard.modelData.key || ticket) + " · " + String(mbCard.modelData.title || "")
                                }
                            }
                        }
                        Pager {
                            size: mbCol.cap
                            total: mbCol.result.total || 0
                            offset: mbCol.offset
                            onStep: (n) => { mbCol.offset = n; mbList.positionViewAtBeginning(); }
                        }
                    }
                }
            }
        }
    }

    // ── 3. Pinned task ──
    readonly property Component pinnedTaskBody: ColumnLayout {
        id: ptCol
        anchors.fill: parent
        spacing: Theme.spSm
        readonly property string tid: String(root.wCfg.taskId || "")
        readonly property var owner: Workspace.pinOwner("pinnedTask", root.wCfg)
        readonly property bool elsewhere: !!owner.profileId && owner.profileId !== AppController.activeProfileId
        readonly property var pt: tid && owner.profileId === AppController.activeProfileId
                                  ? (root.taskPage({taskId: tid}, 0, 1).rows[0] || null) : null
        Text {
            visible: !ptCol.pt && !!ptCol.tid
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: ptCol.elsewhere ? I18n.t("ws.pin.elsewhere").arg(ptCol.owner.name)
                                  : I18n.t("ws.widget.missingTask").arg(ptCol.tid)
            color: Theme.textMuted
            wrapMode: Text.Wrap
            font.pixelSize: root.fs(Theme.fsSm)
        }
        WidgetAction {
            id: pickTask
            objectName: "studio-pin-task"
            Layout.fillWidth: true
            visible: !ptCol.pt
            text: ptCol.elsewhere ? I18n.t("ws.pin.switch") : chooseTask.title
            onClicked: {
                if (ptCol.elsewhere) root.switchProfileRequested(ptCol.owner.profileId);
                else chooseTask.showAt(pickTask);
            }
            WorkItemPicker {
                id: chooseTask
                onPicked: id => Workspace.updateWidget(root.pageId, root.wId, { config: Workspace.pinConfig("pinnedTask", id) })
            }
        }
        Rectangle {
            visible: !!ptCol.pt
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMd
            color: pinHit.hovered ? Theme.surfaceCardHover : Style.fills ? Theme.workFill : Theme.bg2
            border.color: Style.fills ? Theme.workEdge : Theme.border
            TaskHit {
                id: pinHit
                ticket: ptCol.pt ? ptCol.tid : ""
                label: ptCol.pt ? String(ptCol.pt.key) + " · " + String(ptCol.pt.title) : ""
            }
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: Theme.spSm
                spacing: Theme.spXs
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: ptCol.pt ? String(ptCol.pt.key || ptCol.pt.id) : ""
                        elide: Text.ElideMiddle
                        color: root.widgetAccent
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(Theme.fsXs)
                        font.weight: Theme.fwHeading
                    }
                    PillButton {
                        objectName: "studio-pin-timer"
                        visible: root.wCfg.showTimer !== false
                        small: true
                        text: ptCol.pt && ptCol.pt.isTiming ? "⏸" : "▶"
                        actionHint: I18n.t(ptCol.pt && ptCol.pt.isTiming ? "taskcard.stopTimer" : "taskcard.startTimer")
                        onClicked: {
                            if (!ptCol.pt) return;
                            root.requestTimer(ptCol.tid, true);
                            root.revBump();
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                    text: ptCol.pt ? String(ptCol.pt.title || "") : ""
                    color: Theme.text
                    font.pixelSize: root.fs(Theme.fsMd)
                    font.weight: Theme.fwHeading
                }
                DueLine { task: ptCol.pt }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    visible: !!text
                    text: ptCol.pt && root.wCfg.showBranch !== false ? String(ptCol.pt.branch || "") : ""
                    color: Theme.textMuted
                    elide: Text.ElideMiddle
                    font.family: Theme.fontMono
                    font.pixelSize: root.fs(Theme.fsXs)
                }
                CheckStep { task: ptCol.pt }
            }
        }
    }

    component CheckStep: QQC.CheckBox {
        id: step
        required property var task
        Layout.fillWidth: true
        visible: root.wCfg.showChecklist !== false && !!task && task.checklistTotal > 0
        checkable: !!task && !!task.nextStepId
        checked: !!task && task.checklistDone === task.checklistTotal
        nextCheckState: () => checkState
        text: task ? task.checklistDone + "/" + task.checklistTotal + "  " + (task.nextStep || "") : ""
        contentItem: Text {
            leftPadding: step.indicator.width + Theme.spXs
            textFormat: Text.PlainText
            verticalAlignment: Text.AlignVCenter
            text: step.text
            color: Theme.textMuted
            elide: Text.ElideRight
            font.pixelSize: root.fs(Theme.fsXs)
        }
        onClicked: {
            if (!task || !task.nextStepId) return;
            AppController.toggleChecklistItem(task.id, task.nextStepId);
            root.revBump();
        }
    }

    // ── 4. Quick add ──
    readonly property Component quickAddBody: GridLayout {
        id: qa
        anchors.fill: parent
        columns: tight && reading ? 3 : 2
        rowSpacing: Theme.sp2xs
        columnSpacing: Theme.spXs
        readonly property bool tight: height < Theme.px(62) || width < Theme.px(200)
        property bool literal: false
        property string interpreted: ""
        readonly property bool reading: literal || !!interpreted
        property bool submitting: false
        readonly property string address: {
            const owner = AppController.activeProfileId;
            const profile = AppController.profiles.find((p) => p.id === owner);
            return JSON.stringify([owner, profile ? profile.createdAt : "", root.pageId, root.wId]);
        }
        property bool ready: false
        Timer {
            id: readLater
            interval: 110
            onTriggered: {
                if (!qa.ready || !qaField.text || qa.literal) return;
                const raw = qaField.text;
                const parsed = AppController.captureParse(raw, new Date(), [], AppController.activeProfileId);
                qa.interpreted = Array.prototype.map.call(parsed.marks || [], mark =>
                    raw.slice(mark.start, mark.end)).filter(Boolean).join(" · ");
            }
        }
        function storeLine() {
            if (!qa.ready) return;
            if (!qaField.text) qa.literal = false;
            AppController.saveCaptureDraft(AppController.activeProfileId, {text: qaField.text, literal: qa.literal}, qa.address);
            qa.interpreted = "";
            if (qaField.text && !qa.literal) readLater.restart();
            else readLater.stop();
        }
        function toggleReading() {
            qa.literal = !qa.literal;
            qa.storeLine();
            qaField.forceActiveFocus(Qt.OtherFocusReason);
        }
        function restore() {
            qa.ready = false;
            const draft = Workspace.widgetDraft(qa.address);
            qa.literal = !!draft.literal;
            qa.interpreted = "";
            qaField.text = String(draft.text || "");
            qa.ready = true;
            if (qaField.text && !qa.literal) readLater.restart();
        }
        Component.onCompleted: qa.restore()
        onAddressChanged: if (qa.ready) qa.restore()
        Connections {
            target: Workspace
            function onWidgetDraftChanged(address) {
                if (qa.address === address) qa.restore();
            }
        }
        function submit() {
            if (!qaSubmit.enabled || qaField.inputMethodComposing) return;
            const owner = AppController.activeProfileId;
            const saved = Workspace.widgetDraft(qa.address);
            if (saved.text !== qaField.text) {
                AppController.showToast(I18n.t("ws.widget.changedProfile"));
                return;
            }
            const raw = qaField.text;
            const reference = new Date();
            const parsed = AppController.captureParse(raw, reference, [], owner, qa.literal);
            const priority = parsed.priority ? "" : String(root.wCfg.defaultPriority || "");
            // Confirm a different destination in the normal capture window.
            // It owns the profile picker, errors and the eventual change of profile.
            if (saved.review || parsed.profileAmbiguous || (parsed.profileId && parsed.profileId !== owner)) {
                root.reviewCaptureRequested({address: qa.address, owner: owner, text: qaField.text, priority: priority});
                return;
            }
            const draft = AppController.quickTaskDraft(raw, reference, [], qa.literal);
            if (!String(draft.title || "").trim()) {
                AppController.showToast(I18n.t("quick.hint.onlyDate"));
                return;
            }
            draft._profileId = owner;
            const status = String(root.wCfg.defaultStatus || "");
            if (status) {
                if (!Array.prototype.some.call(AppController.statuses, s => String(s.id) === status)) {
                    AppController.showToast(I18n.t("ws.widget.missingColumn").arg(status));
                    return;
                }
                draft.status = status;
            }
            if (priority) draft.priority = priority;
            submitting = true;
            if (AppController.saveCapturedTask(draft, {})) {
                qaField.clear();
                qaField.forceActiveFocus(Qt.OtherFocusReason);
                root.revBump();
                root.taskCaptured(draft.title, draft.id);
            } else {
                AppController.showToast(I18n.t("first.notSaved"));
            }
            submitting = false;
        }
        DesktopField {
            id: qaField
            objectName: "studio-quick-add"
            Layout.fillWidth: true
            implicitHeight: Theme.px(34)
            placeholderText: String(root.wCfg.placeholder || I18n.t("sidebar.newTask"))
            Accessible.name: placeholderText
            color: Theme.text
            placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: root.fs(Theme.fsSm)
            background: FieldFrame {}
            onTextChanged: qa.storeLine()
            Keys.onReturnPressed: (e) => {
                if (qaField.inputMethodComposing) { e.accepted = false; return; }
                if (!e.isAutoRepeat) qa.submit();
            }
            Keys.onEnterPressed: (e) => {
                if (qaField.inputMethodComposing) { e.accepted = false; return; }
                if (!e.isAutoRepeat) qa.submit();
            }
        }
        PillButton {
            objectName: "studio-literal-compact"
            visible: qa.tight && qa.reading
            small: true
            leftPadding: Theme.spXs
            rightPadding: leftPadding
            text: "Aa"
            primary: qa.literal
            actionHint: I18n.t(qa.literal ? "capture.parseText" : "capture.keepText") + (qa.interpreted ? " · " + qa.interpreted : "")
            Accessible.name: actionHint
            onClicked: qa.toggleReading()
        }
        PillButton {
            id: qaSubmit
            enabled: !!qaField.text.trim() && !qa.submitting
            small: qa.width < Theme.px(156)
            leftPadding: small ? Theme.spSm : Theme.spXl
            rightPadding: leftPadding
            primary: true
            solid: Style.fills
            text: "+"
            actionHint: I18n.t("sidebar.newTask")
            onClicked: qa.submit()
        }
        RowLayout {
            visible: !qa.tight && qa.reading
            Layout.columnSpan: 2
            Layout.fillWidth: true
            spacing: Theme.spXs
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: qa.interpreted
                elide: Text.ElideRight
                color: root.widgetAccent
                font.family: Theme.fontUi
                font.pixelSize: root.fs(Theme.fsXs)
            }
            PillButton {
                objectName: "studio-literal"
                small: true
                text: I18n.t(qa.literal ? "capture.parseText" : "capture.keepText")
                onClicked: qa.toggleReading()
            }
        }
    }

    // ── 5. Day plan ──
    readonly property Component dayPlanBody: ListView {
        id: agenda
        objectName: "studio-agenda"
        anchors.fill: parent
        clip: true
        spacing: Theme.spXs
        boundsBehavior: Flickable.StopAtBounds
        QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
        readonly property int offset: Number(root.wCfg.dayOffset || 0)
        readonly property var day: {
            const base = AppController.today;
            return !offset ? base : new Date(base.getFullYear(), base.getMonth(), base.getDate() + offset, 12);
        }
        model: {
            if (root.rev < 0 || !AppController.activeProfileId) return [];
            const d = AppController.todayData(day, false);
            const out = [];
            const meetings = root.wCfg.showMeetings !== false;
            const tasks = root.wCfg.showTasks !== false;
            if (meetings) for (const b of d.allDay || []) out.push({kind:"meeting", start:-2, block:b});
            if (tasks) for (const b of d.dayOnly || []) out.push({kind:"task", start:-1, block:b});
            const timed = [];
            for (const b of d.blocks || []) {
                if (b.kind === "meeting" ? meetings : tasks)
                    timed.push({kind:b.kind, start:b.start, block:b});
            }
            if (root.wCfg.showFreeSlots !== false && offset >= 0) {
                const now = new Date();
                DayPlanRows.addGaps(timed, d.free, offset === 0, now.getHours() + now.getMinutes()/60);
            }
            DayPlanRows.appendTimed(out, timed);
            return out;
        }
        ColumnLayout {
            visible: !agenda.count
            width: parent.width
            spacing: Theme.spSm
            Text {
                Layout.fillWidth: true
                visible: !root.enabled || agenda.height > implicitHeight + openDay.implicitHeight + Theme.spSm
                text: I18n.t("ws.widget.dayEmpty")
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: root.fs(Theme.fsMd)
            }
            WidgetAction {
                id: openDay
                objectName: "studio-plan-open-day"
                visible: root.enabled
                text: I18n.t("ws.widget.openDay")
                onClicked: root.openDayRequested(agenda.day)
            }
        }
        WorkItemPicker {
            id: slotPicker
            property real hour: -1
            unscheduled: true
            title: I18n.t("today.free.plan")
            onPicked: id => {
                if (AppController.placeTaskAt(id, day, hour)) root.revBump();
            }
        }
        delegate: Rectangle {
            id: dRow
            required property var modelData
            readonly property var block: modelData.block || ({})
            readonly property bool free: modelData.kind === "free"
            readonly property bool event: modelData.kind === "meeting"
            readonly property string url: event && root.enabled ? AppController.meetingJoinUrl(block.id) : ""
            objectName: "studio-plan-" + (block.id || "free")
            width: Math.max(1, agenda.width - Theme.spXs)
            height: Math.max(Theme.px(36), fields.implicitHeight + 2 * Theme.spSm)
            radius: Theme.radiusMd
            color: dCA.hovered || taskTouch.hovered ? Theme.surfaceCardHover :
                block.ongoing && Style.fills ? Theme.workFill : event ? Theme.meetingFill : free ? "transparent" : Theme.bg2
            border.color: block.ongoing ? Theme.workEdge : free ? "transparent" : Theme.border
            ClickArea {
                id: dCA
                visible: dRow.event || dRow.free
                label: (stamp.text + " " + subject.text).trim()
                onActivated: {
                    if (dRow.event) root.openEventRequested(dRow.block.id, dRow.block.occurrence || null);
                    else {
                        slotPicker.day = agenda.day;
                        slotPicker.hour = dRow.modelData.start;
                        slotPicker.showAt(dRow);
                    }
                }
            }
            TaskHit {
                id: taskTouch
                visible: !dRow.event && !dRow.free
                ticket: visible ? String(dRow.block.id || "") : ""
                label: (stamp.text + " " + subject.text).trim()
            }
            GridLayout {
                id: fields
                anchors.fill: parent
                anchors.margins: Theme.spSm
                readonly property bool stacked: dRow.width < Theme.px(dRow.url ? 292 : 212)
                columns: stacked ? (dRow.url ? 2 : 1) : 3
                rowSpacing: Theme.sp2xs
                columnSpacing: Theme.spSm
                Text {
                    id: stamp
                    objectName: "studio-plan-time"
                    Layout.row: 0
                    Layout.column: 0
                    Layout.maximumWidth: fields.width
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: dRow.modelData.start >= 0 ? Theme.fmtHour(dRow.modelData.start)
                        : I18n.t(dRow.event ? "today.allDay" : "today.noTime")
                    color: dRow.block.ongoing ? root.widgetAccent : Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: root.fs(Theme.fsSm)
                }
                Text {
                    id: subject
                    Layout.row: fields.stacked ? 1 : 0
                    Layout.column: fields.stacked ? 0 : 1
                    Layout.columnSpan: fields.stacked ? fields.columns : 1
                    objectName: "studio-plan-title"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: dRow.free ? I18n.t("today.free").arg(I18n.fmtMinutes(Math.round((dRow.modelData.end-dRow.modelData.start)*60)))
                                    : String(dRow.block.title || dRow.block.id)
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    color: dRow.free ? Theme.textMuted : Theme.text
                    font.family: Theme.fontUi
                    font.weight: dRow.block.ongoing ? Theme.fwTitle : Theme.fwBody
                    font.pixelSize: root.fs(Theme.fsMd)
                    elide: Text.ElideRight
                }
                WidgetAction {
                    objectName: "studio-join-" + String(dRow.block.id || "")
                    Layout.row: 0
                    Layout.column: fields.columns - 1
                    Layout.alignment: Qt.AlignRight
                    Layout.maximumWidth: fields.stacked ? Math.round(fields.width * 0.53) : fields.width
                    visible: !!dRow.url
                    small: true
                    text: I18n.t("today.join")
                    onClicked: AppController.openExternalLink(dRow.url)
                }
            }
        }
    }

    // ── 6. clock ──
    readonly property Component clockBody: Item {
        id: clockRoot
        anchors.fill: parent
        property date nowDt: new Date()
        Timer {
            // Align with minute boundaries and wake immediately after a pause.
            interval: (root.wCfg.showSeconds ? 1000 : 60000) - clockRoot.nowDt.getTime() % (root.wCfg.showSeconds ? 1000 : 60000)
            repeat: true
            running: clockRoot.visible && root.activeView && root.inViewport && AppController.appActive
            onRunningChanged: if (running) clockRoot.nowDt = new Date()
            onTriggered: clockRoot.nowDt = new Date()
        }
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
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.fsXs
                font.weight: Theme.fwHeading
            }
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                visible: root.wCfg.showDate !== false
                textFormat: Text.PlainText
                text: I18n.fmtDate(clockRoot.nowDt, "weekdayDayMonth")
                elide: Text.ElideRight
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
                elide: Text.ElideRight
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
        property double nowMs: Date.now()
        Timer {
            interval: 1000
            repeat: true
            running: ftCol.visible && ftCol.active && root.activeView && root.inViewport && AppController.appActive
            triggeredOnStart: true
            onTriggered: ftCol.nowMs = Date.now()
        }
        readonly property var rt: root.rev >= 0 ? AppController.runningTimer() : ({})
        readonly property var task: active && rt.profileId === AppController.activeProfileId ? root.taskPage({taskId:rt.id},0,1).rows[0] : null
        readonly property bool active: !!rt.id

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            Rectangle { Layout.preferredWidth: 8; Layout.preferredHeight: 8; radius: 4; color: ftCol.active ? Theme.signalNow : Theme.textDim }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText; elide: Text.ElideRight
                text: ftCol.active ? String(ftCol.rt.title || ftCol.rt.id) + (ftCol.rt.profile ? " · " + ftCol.rt.profile : "") : I18n.t("ws.widget.timerIdle")
                color: Theme.text; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm); font.weight: Theme.fwTitle
            }
        }
        Text {
            visible: ftCol.active
            Layout.fillWidth: true
            textFormat: Text.PlainText
            objectName: "studio-timer-elapsed"
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.fsXs
            text: ftCol.active ? I18n.fmtElapsed(I18n.elapsedAt(ftCol.rt, ftCol.nowMs)) : ""
            color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(22); font.weight: Theme.fwHeading
        }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.spXs
            WidgetAction {
                visible: ftCol.active; small: true; primary: true; solid: Style.fills
                text: I18n.t("traymenu.stopTimer")
                onClicked: { AppController.stopTaskTimer(String(ftCol.rt.id), String(ftCol.rt.profileId || "")); root.revBump(); }
            }
            WidgetAction {
                visible: !ftCol.active && root.wCfg.showIdlePicker !== false; small: true; primary: true; solid: Style.fills
                id: startTimer
                objectName: "studio-start-timer"
                text: I18n.t("taskcard.startTimer") + "…"
                onClicked: timerPicker.showAt(startTimer)
                WorkItemPicker {
                    id: timerPicker
                    openOnly: true
                    onPicked: id => {
                        root.requestTimer(id, false);
                        root.revBump();
                    }
                }
            }
        }
        CheckStep { task: ftCol.task || null }
        Item { Layout.fillHeight: true }
    }

    // ── 8. Week strip ──
    readonly property Component miniCalendarBody: GridLayout {
        id: strip
        anchors.fill: parent
        columns: strip.width < Theme.px(160) ? 4 : 7
        columnSpacing: Theme.sp2xs
        rowSpacing: Theme.sp2xs
        readonly property var weekLoads: {
            if (root.rev < 0) return [];
            const t = AppController.today;
            const back = root.wCfg.mondayFirst === true ? (t.getDay()+6)%7 : 0;
            return AppController.dayLoads(new Date(t.getFullYear(),t.getMonth(),t.getDate()-back,12), 7) || [];
        }
        Repeater {
            model: strip.weekLoads
            delegate: Rectangle {
                id: dayCell
                required property var modelData
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                radius: Theme.radiusMd
                readonly property date day: modelData.date
                readonly property bool isToday: day.toDateString() === AppController.today.toDateString()
                color: dayHit.hovered || isToday ? Theme.accentSoft : Theme.bg2
                border.color: isToday || dayHit.hovered ? root.widgetAccent : Theme.border
                Column {
                    anchors.centerIn: parent
                    width: parent.width
                    spacing: Theme.sp2xs
                    Text {
                        visible: dayCell.height >= Theme.px(62) && dayCell.width >= Theme.px(25)
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: I18n.dayName(dayCell.day.getDay())
                        color: dayCell.isToday ? root.widgetAccent : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: root.fs(Theme.fsXs)
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.fsXs
                        text: dayCell.day.getDate()
                        color: dayCell.isToday ? root.widgetAccent : Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(Theme.fsMd)
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        visible: root.wCfg.showDots !== false && dayCell.height >= Theme.px(40)
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Math.max(10, Theme.fsXs - 3)
                        text: dayCell.modelData.taskCount ? String(dayCell.modelData.taskCount) : "·"
                        elide: Text.ElideRight
                        color: Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(Theme.fsXs)
                    }
                }
                ClickArea {
                    id: dayHit
                    objectName: "studio-week-" + Qt.formatDate(dayCell.day, "yyyy-MM-dd")
                    label: I18n.fmtDate(dayCell.day,"dayMonth") + " · " + I18n.t("ws.widget.plannedCount").arg(dayCell.modelData.taskCount || 0)
                    onActivated: root.openDayRequested(dayCell.day)
                }
            }
        }
    }

    // ── 9. Daily counters ──
    readonly property Component pulseBody: GridLayout {
        id: pulseGrid
        anchors.fill: parent
        readonly property bool compact: width < Theme.px(158)
        columns: compact ? 1 : String(root.wCfg.layoutMode || "grid") === "row" ? Math.max(1, Math.min(5,Math.floor(width/Theme.px(78)))) : 2
        columnSpacing: Theme.spSm
        rowSpacing: compact ? Theme.sp2xs : Theme.spSm
        readonly property var counts: root.summary
        Repeater {
            model: [
                {show:root.wCfg.showProg!==false, key:"active", value:pulseGrid.counts.prog},
                {show:root.wCfg.showOpen!==false, key:"open", value:pulseGrid.counts.open},
                {show:root.wCfg.showDone!==false, key:"done", value:pulseGrid.counts.doneToday},
                {show:root.wCfg.showMins!==false, key:"tracked", value:I18n.fmtMinutes(pulseGrid.counts.mins || 0)},
                {show:!!root.wCfg.showOverdue, key:"overdue", value:pulseGrid.counts.overdue}
            ].filter(v => v.show)
            delegate: Rectangle {
                id: metric
                required property var modelData
                objectName: "studio-metric-" + modelData.key
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                implicitHeight: Theme.px(44)
                radius: Theme.radiusMd
                color: Theme.bg2
                GridLayout {
                    anchors.centerIn: parent
                    width: parent.width - 2 * Theme.spXs
                    columns: pulseGrid.compact ? 2 : 1
                    columnSpacing: Theme.spXs
                    rowSpacing: 0
                    Text {
                        Layout.fillWidth: !pulseGrid.compact
                        Layout.maximumWidth: pulseGrid.compact ? parent.width * 0.47 : parent.width
                        horizontalAlignment: pulseGrid.compact ? Text.AlignLeft : Text.AlignHCenter
                        text: String(metric.modelData.value || 0)
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.fsXs
                        color: metric.modelData.key === "overdue" && Number(metric.modelData.value) > 0 ? Theme.danger : root.widgetAccent
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(pulseGrid.compact ? Theme.fsSm : Theme.fsLg)
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: pulseGrid.compact ? Text.AlignRight : Text.AlignHCenter
                        text: I18n.t("ws.pulse." + metric.modelData.key)
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Math.max(10, Theme.fsXs - 2)
                        color: Theme.textDim
                        font.pixelSize: root.fs(Theme.fsXs)
                    }
                }
            }
        }
    }

    // ── 10. progressRing ──
    readonly property Component progressRingBody: Item {
        id: ringItem
        anchors.fill: parent
        readonly property int currentVal: {
            const metric = String(root.wCfg.metric || "doneToday");
            if (metric === "p0p1Open") return root.summary.urgent || 0;
            return (metric === "focusMins" ? root.summary.mins : root.summary.doneToday) || 0;
        }
        readonly property int targetVal: Math.max(1, Number(root.wCfg.target || 5))
        readonly property real pct: Math.max(0.0, Math.min(1.0, currentVal / targetVal))

        GridLayout {
            anchors.centerIn: parent
            readonly property bool vertical: ringItem.width < Theme.px(184) && ringItem.height >= Theme.px(112)
            columns: vertical ? 1 : 2
            width: Math.min(ringItem.width, Theme.px(240))
            rowSpacing: Theme.spXs
            columnSpacing: Theme.spSm
            Item {
                id: ring
                visible: ringItem.width >= Theme.px(126) || parent.vertical
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Math.min(Theme.px(74), ringItem.height - (parent.vertical ? Theme.px(54) : 0))
                Layout.preferredHeight: Layout.preferredWidth
                readonly property real mid: width / 2
                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: Theme.border; strokeWidth: ring.mid * 0.18; fillColor: "transparent"
                        PathAngleArc { centerX: ring.mid; centerY: ring.mid; radiusX: ring.mid * 0.82; radiusY: ring.mid * 0.82; startAngle: -90; sweepAngle: 360 }
                    }
                    ShapePath {
                        strokeColor: root.widgetAccent; strokeWidth: ring.mid * 0.18; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                        PathAngleArc { centerX: ring.mid; centerY: ring.mid; radiusX: ring.mid * 0.82; radiusY: ring.mid * 0.82; startAngle: -90; sweepAngle: Math.round(360 * ringItem.pct) }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    visible: implicitWidth < ring.width * 0.75
                    text: Math.round(ringItem.pct * 100) + "%"
                    color: Theme.text; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsMd); font.weight: Theme.fwHeading
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: Theme.sp2xs
                Text { Layout.fillWidth: true; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; textFormat: Text.PlainText; text: ringItem.currentVal + " / " + ringItem.targetVal; color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsLg); font.weight: Theme.fwHeading }
                Text { Layout.fillWidth: true; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; textFormat: Text.PlainText; text: String(root.wCfg.subtitle || "") || I18n.t("ws.insp.m." + (String(root.wCfg.metric || "doneToday") === "p0p1Open" ? "p0p1" : String(root.wCfg.metric || "doneToday"))); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
            }
        }
    }

    // ── 11. gitStatus ──
    readonly property Component gitStatusBody: ColumnLayout {
        id: gsCol
        anchors.fill: parent
        spacing: Theme.spSm
        readonly property var st: root.rev >= 0 ? AppController.gitSyncStatus() : ({})
        readonly property int branchTasks: root.summary.branch || 0
        Text {
            Layout.fillWidth: true; textFormat: Text.PlainText; elide: Text.ElideRight
            text: String(gsCol.st.remote || "").length > 0 ? String(gsCol.st.remote) : I18n.t("ws.widget.gitNoRemote")
            color: Theme.text; font.family: Theme.fontMono; font.pixelSize: root.fs(Theme.fsXs)
        }
        Text {
            visible: root.wCfg.showBranchCount !== false
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("ws.widget.gitBranches").arg(gsCol.branchTasks)
            wrapMode: Text.Wrap
            color: root.widgetAccent; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsSm)
        }
        Text {
            Layout.fillWidth: true
            visible: !!text
            textFormat: Text.PlainText
            maximumLineCount: 2
            wrapMode: Text.Wrap
            elide: Text.ElideRight
            text: gsCol.st.syncing ? I18n.t("sidebar.sync.syncing") : String(gsCol.st.lastError || (gsCol.st.autoPaused ? I18n.t("settings.sync.autoPaused") : ""))
            color: gsCol.st.syncing ? Theme.textMuted : Theme.warning
            font.pixelSize: root.fs(Theme.fsXs)
        }
        WidgetAction {
            visible: root.wCfg.showSyncBtn !== false
            small: true
            primary: true
            solid: Style.fills
            enabled: !gsCol.st.syncing || !!gsCol.st.canCancel
            text: I18n.t(gsCol.st.syncing ? "settings.sync.cancel" : !gsCol.st.remote ? "ws.widget.gitSetup"
                         : gsCol.st.conflictCount ? "sync.conflict.open" : "ws.act.gitSync")
            onClicked: {
                if (gsCol.st.syncing) AppController.cancelPersonalGitSync();
                else if (!gsCol.st.remote || gsCol.st.conflictCount) root.runCommandRequested("settings:data");
                else AppController.runPersonalGitSync();
            }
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
                color: Theme.text
                FontMetrics { id: scratchMetrics; font: wScratch.font }
                placeholderText: {
                    const room = root.width - 2 * padding;
                    const first = I18n.t("companion.scratchpad.hint");
                    const hint = scratchMetrics.advanceWidth(first) <= room ? first : I18n.t("companion.scratchpad.short");
                    const example = I18n.t("companion.scratchpad.taskLine");
                    const twoLines = root.height >= 2 * scratchMetrics.lineSpacing + Theme.px(48);
                    return root.wCfg.showExtract !== false && twoLines && scratchMetrics.advanceWidth(example) <= room
                         ? hint + "\n" + example : hint;
                }
                placeholderTextColor: Theme.textDim
                font.family: root.wCfg.monoFont !== false ? Theme.fontMono : Theme.fontUi
                padding: Theme.spSm
                font.pixelSize: root.fs(Theme.fsSm); wrapMode: TextEdit.Wrap; selectByMouse: true
                objectName: "studio-scratchpad-input"
                ScratchpadBinding { id: scratchBinding; editor: wScratch }
                Component.onDestruction: scratchBinding.flush()
            }
        }
        WidgetAction {
            visible: root.wCfg.showExtract !== false && root.enabled
            enabled: !!wScratch.text.trim()
            small: true; text: I18n.t("companion.extractTasks")
            actionHint: I18n.t("companion.extractHint")
            onClicked: scratchBinding.extract()
        }
    }

    // ── 13. Pinned note ──
    readonly property Component noteBody: ColumnLayout {
        id: noteWidgetCol
        anchors.fill: parent
        spacing: Theme.spXs
        readonly property string chosenNoteId: String(root.wCfg.noteId || "")
        readonly property var owner: Workspace.pinOwner("note", root.wCfg)
        readonly property bool elsewhere: !!owner.profileId && owner.profileId !== AppController.activeProfileId
        readonly property int row: {
            return root.rev >= 0 && chosenNoteId && owner.profileId === AppController.activeProfileId
                   ? AppController.notes.indexOfId(chosenNoteId) : -1;
        }
        readonly property string title: {
            if (root.rev < 0 || row < 0) return "";
            const m = AppController.notes;
            return String(m.data(m.index(row,0),m.roleOf("title")) || chosenNoteId);
        }
        readonly property string source: root.inViewport && root.rev >= 0 && row >= 0
                                       ? AppController.noteBody(chosenNoteId) : ""
        readonly property bool repeatsTitle: {
            if (!source.startsWith("# ") && !source.startsWith("#\t")) return false;
            const end = source.indexOf("\n");
            return (end < 0 ? source.slice(2) : source.slice(2, end)).trim() === title.trim();
        }
        Text {
            objectName: "studio-note-title"
            visible: noteWidgetCol.row >= 0 && !noteWidgetCol.repeatsTitle
            Layout.fillWidth: true
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: noteWidgetCol.title
            color: Theme.text
            font.weight: Theme.fwHeading
            font.pixelSize: root.fs(Theme.fsSm)
        }
        Loader {
            objectName: "studio-note-preview-loader"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: noteWidgetCol.row >= 0
            active: visible && root.inViewport
            asynchronous: true
            sourceComponent: Item {
                MdDocument {
                    id: pinnedDoc
                    allowRemoteImages: false
                    imageBaseDir: AppController.dataDir + "/attachments"
                    palette: Theme.mdPalette
                    ticketTitles: AppController.taskTitles
                    text: noteWidgetCol.source
                }
                MdView {
                    id: pinnedView
                    objectName: "studio-note-preview"
                    width: parent.width / scale
                    height: parent.height / scale
                    transformOrigin: Item.TopLeft
                    scale: Math.max(0.1, root.fontScale)
                    document: pinnedDoc
                    headingRules: false
                    scrollCue: true
                    onSourceRequested: line => root.openNoteRequested(noteWidgetCol.chosenNoteId, line)
                    onInternalLinkActivated: (kind, target) => {
                        if (kind === "note" && target.startsWith("#")) {
                            const heading = target.slice(1).split("|")[0];
                            const offset = AppController.noteHeadingOffset(pinnedDoc.text, heading);
                            if (offset >= 0) pinnedView.positionViewAtIndex(
                                pinnedDoc.rowForLine(pinnedDoc.lineForPosition(offset)), ListView.Beginning);
                            else AppController.showToast(I18n.t("notes.link.noNote").arg(target));
                            return;
                        }
                        root.internalLinkActivated(kind, target);
                    }
                }
            }
        }
        QQC.ScrollView {
            id: noteScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            visible: noteWidgetCol.row < 0 && !!noteWidgetCol.chosenNoteId
            contentWidth: availableWidth
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            SelectableText {
                width: noteScroll.availableWidth
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                text: noteWidgetCol.elsewhere ? I18n.t("ws.pin.elsewhere").arg(noteWidgetCol.owner.name)
                                              : I18n.t("ws.widget.missingNote")
                color: Theme.textMuted
                font.pixelSize: root.fs(Theme.fsSm)
            }
        }
        WidgetAction {
            id: pinNote
            objectName: "studio-pin-note"
            small: true
            text: noteWidgetCol.elsewhere ? I18n.t("ws.pin.switch")
                                         : noteWidgetCol.row >= 0 ? I18n.t("companion.openInNotes") : notePicker.title
            onClicked: {
                if (noteWidgetCol.elsewhere) root.switchProfileRequested(noteWidgetCol.owner.profileId);
                else if (noteWidgetCol.row >= 0) root.openNoteRequested(noteWidgetCol.chosenNoteId, -1);
                else notePicker.showAt(pinNote);
            }
            WorkItemPicker {
                id: notePicker
                notes: true
                onPicked: id => Workspace.updateWidget(root.pageId, root.wId, { config: Workspace.pinConfig("note", id) })
            }
        }
    }

    // ── 14. Same review actions and thread viewer as the sidebar ──
    readonly property Component waitsBody: QQC.ScrollView {
        id: waitScroll
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        SidebarWaits {
            width: waitScroll.availableWidth
            inPopover: true
            expandable: true
            showAge: root.wCfg.showAge !== false
            limit: Math.max(1, Number(root.wCfg.maxItems || 8))
            onTaskRequested: id => root.openTaskRequested(id)
        }
    }

    // ── 15. Use the same state transitions and undo as People ──
    readonly property Component peopleBody: QQC.ScrollView {
        id: peopleScroll
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        SidebarPings {
            width: peopleScroll.availableWidth
            inPopover: true
            onlyTodo: String(root.wCfg.filterMode || "todo") === "todo"
            showMove: root.wCfg.showWroteBtn !== false
            onPersonRequested: id => AppController.openPersonCard(id)
            onPersonEditRequested: id => root.personEditRequested(id)
            onPersonAddRequested: root.personAddRequested()
            onTaskRequested: id => root.openTaskRequested(id)
        }
    }

    function follow(target) {
        const info = Workspace.linkInfo(target);
        if (!info) {
            AppController.showToast(I18n.t("ws.links.invalid"));
            return;
        }
        if (info.web) AppController.openExternalLink(info.target);
        else if (info.target.startsWith("page:")) root.openCustomPageRequested(info.target.slice(5));
        else if (info.target.startsWith("view:")) root.runCommandRequested("view." + info.target.slice(5));
    }

    // ── 16. Action ──
    readonly property Component actionButtonBody: Item {
        anchors.fill: parent
        PillButton {
            id: action
            objectName: "studio-action-button"
            anchors.centerIn: parent
            width: Math.min(parent.width, Math.max(Theme.px(110), implicitWidth))
            height: Math.min(implicitHeight, parent.height)
            small: parent.width < Theme.px(158) || parent.height < Theme.px(32)
            leftPadding: small ? Theme.spXs : Theme.spXl
            rightPadding: leftPadding
            readonly property bool iconOnly: width < Theme.px(72)
            Binding { target: action.contentItem; property: "visible"; value: !action.iconOnly }
            Binding { target: action.contentItem; property: "elide"; value: Text.ElideRight }
            Binding { target: action.contentItem; property: "fontSizeMode"; value: Text.HorizontalFit }
            Binding { target: action.contentItem; property: "minimumPixelSize"; value: Theme.fsXs }
            Icon {
                visible: action.iconOnly
                anchors.centerIn: parent
                size: Math.min(Theme.fsLg, action.width, action.height)
                color: action.solid ? Theme.bg : Theme.buttonTextPrimary
                name: action.kind === "task.new" ? "plus" : action.kind === "dailyNote" ? "pen"
                    : action.kind === "openUrl" ? "link" : action.kind === "openView" ? "columns"
                    : action.kind === "sync.git" ? "branch" : action.kind === "theme.toggle" ? "sun" : "info"
            }
            readonly property string kind: String(root.wCfg.action || "task.new")
            readonly property string destination: {
                const raw = String(root.wCfg.target || "").trim();
                if (kind === "openUrl") return WP.webLink(raw) ? raw : "";
                if (kind === "openView") return raw.startsWith("page:") || raw.startsWith("view:") ? raw : "view:" + raw;
                return "";
            }
            readonly property var sync: kind === "sync.git" && root.rev >= 0 ? AppController.gitSyncStatus() : ({})
            readonly property bool valid: ["task.new","dailyNote","theme.toggle","sync.git"].includes(kind)
                                           || !!Workspace.linkInfo(destination)
            primary: root.wCfg.buttonStyle !== "secondary"
            solid: primary && Style.fills
            enabled: valid && !sync.syncing
            actionHint: valid && destination && destination !== text ? text + " · " + destination : text
            text: {
                if (!valid) return I18n.t("ws.links.invalid");
                if (sync.syncing) return I18n.t("sidebar.sync.syncing");
                if (kind === "sync.git" && !sync.remote) return I18n.t("ws.widget.gitSetup");
                if (kind === "sync.git" && sync.conflictCount) return I18n.t("sync.conflict.open");
                if (root.wCfg.label && String(root.wCfg.label).trim()) return String(root.wCfg.label);
                if (kind === "dailyNote") return I18n.t("ws.act.dailyNote");
                if (kind === "sync.git") return I18n.t("ws.act.gitSync");
                if (kind === "theme.toggle") return I18n.t("ws.act.theme");
                if (kind === "openUrl") return I18n.t("ws.act.openUrl");
                if (kind === "openView") return Workspace.linkInfo(destination).label;
                return I18n.t("ws.act.newTask");
            }
            onClicked: {
                if (!enabled) return;
                switch (kind) {
                case "task.new": root.newTaskInStatusRequested(AppController.defaultTaskStatus()); break;
                case "dailyNote": {
                    const nid = AppController.openDailyNote();
                    if (nid) root.openNoteRequested(nid, -1);
                    break;
                }
                case "sync.git":
                    if (!sync.remote || sync.conflictCount) root.runCommandRequested("settings:data");
                    else AppController.runPersonalGitSync();
                    break;
                case "theme.toggle": root.runCommandRequested("theme.toggle"); break;
                case "openUrl":
                case "openView": root.follow(destination); break;
                }
            }
        }
    }

    // ── 17. Links ──
    readonly property Component quickLinksBody: QQC.ScrollView {
        id: linksView
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        Flow {
            width: linksView.availableWidth
            spacing: Theme.spXs
            Repeater {
                model: WP.sequence(root.wCfg.items, [])
                delegate: PillButton {
                    id: linkBtn
                    required property var modelData
                    objectName: "studio-link-" + target
                    readonly property string target: String((modelData && modelData.target) || "")
                    readonly property var destination: Workspace.linkInfo(target)
                    enabled: !!destination
                    width: Math.min(implicitWidth, linksView.availableWidth)
                    small: true
                    text: enabled ? Workspace.linkLabel(modelData) : I18n.t("ws.links.invalid")
                    actionHint: destination && destination.label !== text ? destination.label : ""
                    onClicked: root.follow(target)
                }
            }
        }
    }

    // ── 18. banner ──
    readonly property Component bannerBody: QQC.ScrollView {
        id: bannerScroll
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
        SelectableText {
            objectName: "studio-banner-text"
            width: bannerScroll.availableWidth
            textFormat: TextEdit.PlainText
            text: String(root.wCfg.body || "")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: root.fs(Theme.fsMd)
            wrapMode: TextEdit.Wrap
        }
    }

    // ── 19. imageWidget ──
    readonly property Component imageWidgetBody: Item {
        id: imageHost
        anchors.fill: parent
        readonly property bool circle: !!root.wCfg.circleFrame
        Rectangle {
            anchors.centerIn: parent
            width: imageHost.circle ? Math.min(parent.width, parent.height) : parent.width
            height: imageHost.circle ? width : parent.height
            radius: imageHost.circle ? width / 2 : Theme.radiusMd
            color: Theme.bg2
            clip: true
            Image {
                anchors.fill: parent
                id: artwork
                visible: status === Image.Ready && !imageHost.circle
                source: AppController.workspaceImageSource(String(root.wCfg.imageUrl || ""))
                fillMode: String(root.wCfg.fit || "cover") === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                asynchronous: true
            }
            // Rectangle.clip clips to a box. Draw a circular crop on demand,
            // including with the software renderer used for remote desktops.
            Loader {
                anchors.fill: parent
                active: imageHost.circle && artwork.status === Image.Ready
                sourceComponent: Canvas {
                    id: circle
                    objectName: "studio-round-image"
                    readonly property url source: artwork.source
                    readonly property bool fit: artwork.fillMode === Image.PreserveAspectFit
                    onSourceChanged: if (available && source.toString()) loadImage(source)
                    onAvailableChanged: if (available && source.toString()) loadImage(source)
                    onImageLoaded: requestPaint()
                    onFitChanged: requestPaint()
                    onPaint: {
                        if (!isImageLoaded(source) || width <= 0 || height <= 0) return;
                        const ctx = getContext("2d");
                        const w = artwork.sourceSize.width, h = artwork.sourceSize.height;
                        if (w <= 0 || h <= 0) return;
                        ctx.clearRect(0, 0, width, height);
                        ctx.save();
                        ctx.beginPath();
                        ctx.arc(width / 2, height / 2, width / 2, 0, Math.PI * 2);
                        ctx.clip();
                        const scale = width / (fit ? Math.max(w, h) : Math.min(w, h));
                        ctx.drawImage(source, (width - w * scale) / 2, (height - h * scale) / 2, w * scale, h * scale);
                        ctx.restore();
                    }
                }
            }
            Column {
                visible: artwork.status === Image.Null || artwork.status === Image.Error
                anchors.centerIn: parent; spacing: Theme.spXs
            Icon {
                visible: !imageLabel.visible || imageHost.height >= Theme.px(88)
                anchors.horizontalCenter: parent.horizontalCenter
                name: "sun"
                size: Math.min(Theme.px(24), imageHost.width, imageHost.height)
                color: imageInput.hovered ? Theme.accentStrong : Theme.textDim
            }
            Text {
                id: imageLabel
                visible: imageHost.width >= Theme.px(84) && imageHost.height >= Theme.px(60)
                textFormat: Text.PlainText
                width: Math.max(12, imageHost.width - Theme.spMd)
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                text: I18n.t(artwork.status === Image.Error || !!root.wCfg.imageUrl ? "ws.file.missingWidget" : "ws.widget.pickImageHint")
                color: imageInput.hovered ? Theme.accentStrong : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: root.fs(Theme.fsSm)
            }
            }
            ClickArea {
                id: imageInput
                objectName: "studio-set-image"
                visible: artwork.status === Image.Null || artwork.status === Image.Error
                enabled: !Workspace.fileBusy && !Workspace.editMode
            label: imageLabel.text
            showTip: !imageLabel.visible || imageLabel.truncated
                onActivated: Workspace.chooseImage(root.pageId, root.wId)
            }
            Rectangle {
                visible: String(root.wCfg.caption || "").length > 0
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: capT.implicitHeight + 2 * Theme.spXs
                anchors.leftMargin: imageHost.circle ? parent.width * 0.14 : 0
                anchors.rightMargin: anchors.leftMargin
                anchors.bottomMargin: imageHost.circle ? parent.height * 0.16 : 0
                color: Theme.withAlpha(Theme.scrim, 0.65)
                Text { id: capT; anchors.centerIn: parent; width: Math.max(12, parent.width-Theme.spSm); horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; textFormat: Text.PlainText; text: String(root.wCfg.caption || ""); color: Theme.textOn(Theme.scrim); font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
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
            width: Math.min(parent.width, divLab.implicitWidth + 2 * Theme.spSm)
            implicitHeight: divLab.implicitHeight + 2
            radius: Theme.radiusSm
            color: Theme.panel
            Text { id: divLab; anchors.centerIn: parent; width: Math.max(1,parent.width-2*Theme.spSm); elide: Text.ElideRight; textFormat: Text.PlainText; text: String(root.wCfg.label || ""); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
        }
    }
}
