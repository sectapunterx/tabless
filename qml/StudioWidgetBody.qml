pragma ComponentBehavior: Bound
import QtQuick
import "DayPlanRows.js" as DayPlanRows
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
    signal openNoteRequested(string noteId)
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

    component Pager: RowLayout {
        id: pager
        required property int size
        required property int offset
        required property int total
        signal step(int value)
        Layout.fillWidth: true
        visible: offset > 0 || total > size
        spacing: Theme.spXs
        PillButton {
            small: true
            text: "‹"
            actionHint: I18n.t("ws.widget.previousPage")
            Accessible.name: actionHint
            enabled: pager.offset > 0
            onClicked: pager.step(Math.max(0, Math.min(pager.offset - pager.size, Math.floor(Math.max(0, pager.total - 1) / pager.size) * pager.size)))
        }
        Text {
            Layout.fillWidth: true
            text: Math.min(pager.offset + 1, pager.total) + "–" + Math.min(pager.total, pager.offset + pager.size) + " / " + pager.total
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            color: Theme.textMuted
            font.pixelSize: root.fs(Theme.fsXs)
        }
        PillButton {
            small: true
            text: "›"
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
                    color: tCA.hovered ? Theme.surfaceCardHover : Theme.bg2
                    border.width: 1
                    border.color: tCA.hovered ? Theme.borderStrong : Theme.border
                    RowLayout {
                        id: tRow
                        z: 1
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
                            actionHint: I18n.t(tItem.modelData.isTiming ? "taskcard.stopTimer" : "taskcard.startTimer")
                            onClicked: {
                                if (tItem.modelData.isTiming) AppController.stopTaskTimer(tItem.modelData.id);
                                else AppController.startTaskTimer(tItem.modelData.id);
                                root.revBump();
                            }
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
        readonly property var boardCols: WP.sequence(root.wCfg.statuses, ["todo", "prog", "rev"])
        RowLayout {
            width: Math.max(boardViewport.availableWidth, boardViewport.boardCols.length * Theme.px(136))
            height: boardViewport.availableHeight
            spacing: Theme.spSm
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
                            font.pixelSize: root.fs(Theme.fsXs)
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
                            QQC.ScrollBar.vertical: QQC.ScrollBar {}
                            delegate: Rectangle {
                                id: mbCard
                                required property var modelData
                                width: mbList.width
                                height: Theme.px(42)
                                radius: Theme.radiusSm
                                color: mbCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
                                Column {
                                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Theme.spXs }
                                    Text {
                                        width: parent.width
                                        textFormat: Text.PlainText
                                        text: mbCard.modelData.key || mbCard.modelData.id
                                        color: Theme.textMuted
                                        elide: Text.ElideRight
                                        font.pixelSize: root.fs(Theme.fsXs)
                                    }
                                    Text {
                                        width: parent.width
                                        textFormat: Text.PlainText
                                        text: mbCard.modelData.title || ""
                                        color: Theme.text
                                        elide: Text.ElideRight
                                        font.pixelSize: root.fs(Theme.fsSm)
                                    }
                                }
                                TaskHit {
                                    id: mbCA
                                    ticket: String(mbCard.modelData.id)
                                    label: ticket + " · " + String(mbCard.modelData.title || "")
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
        PillButton {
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
            color: pinHit.hovered ? Theme.surfaceCardHover : Theme.bg2
            border.color: Theme.border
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
                            if (ptCol.pt.isTiming) AppController.stopTaskTimer(ptCol.tid);
                            else AppController.startTaskTimer(ptCol.tid);
                            root.revBump();
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    elide: Text.ElideRight
                    text: ptCol.pt ? String(ptCol.pt.title || "") : ""
                    color: Theme.text
                    font.pixelSize: root.fs(Theme.fsMd)
                    font.weight: Theme.fwHeading
                }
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
    readonly property Component quickAddBody: RowLayout {
        id: qa
        anchors.fill: parent
        spacing: Theme.spSm
        property bool submitting: false
        readonly property string address: {
            const owner = AppController.activeProfileId;
            const profile = AppController.profiles.find((p) => p.id === owner);
            return JSON.stringify([owner, profile ? profile.createdAt : "", root.pageId, root.wId]);
        }
        property bool ready: false
        function restore() {
            qa.ready = false;
            qaField.text = String(Workspace.widgetDraft(qa.address).text || "");
            qa.ready = true;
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
            const raw = qaField.text.trim();
            const reference = new Date();
            const parsed = AppController.captureParse(raw, reference, []);
            const priority = parsed.priority ? "" : String(root.wCfg.defaultPriority || "");
            // Confirm a different destination in the normal capture window.
            // It owns the profile picker, errors and the eventual change of profile.
            if (saved.review || parsed.profileAmbiguous || (parsed.profileId && parsed.profileId !== owner)) {
                root.reviewCaptureRequested({address: qa.address, owner: owner, text: qaField.text, priority: priority});
                return;
            }
            const draft = AppController.quickTaskDraft(raw, reference, []);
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
            onTextChanged: {
                if (!qa.ready) return;
                AppController.saveCaptureDraft(AppController.activeProfileId, {text: text}, qa.address);
            }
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
            id: qaSubmit
            enabled: !!qaField.text.trim() && !qa.submitting
            primary: true
            solid: Style.fills
            text: "+"
            actionHint: I18n.t("sidebar.newTask")
            onClicked: qa.submit()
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
        QQC.ScrollBar.vertical: QQC.ScrollBar {}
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
            for (const b of d.blocks || []) {
                if (b.kind === "meeting" ? meetings : tasks)
                    out.push({kind:b.kind, start:b.start, block:b});
            }
            if (root.wCfg.showFreeSlots !== false && offset >= 0) {
                const now = new Date();
                DayPlanRows.addGaps(out, d.free, offset === 0, now.getHours() + now.getMinutes()/60);
            }
            return out.sort((a,b) => a.start-b.start);
        }
        Text {
            visible: !agenda.count
            width: parent.width
            text: I18n.t("ws.widget.dayEmpty")
            wrapMode: Text.Wrap
            color: Theme.textDim
            font.pixelSize: root.fs(Theme.fsSm)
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
            readonly property string url: event ? AppController.meetingJoinUrl(block.id) : ""
            objectName: "studio-plan-" + (block.id || "free")
            width: agenda.width
            height: Math.max(Theme.px(36), fields.implicitHeight + 2 * Theme.spXs)
            radius: Theme.radiusMd
            color: dCA.hovered ? Theme.surfaceCardHover : event ? Theme.meetingFill : free ? "transparent" : Theme.bg2
            border.color: free ? "transparent" : Theme.border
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
                visible: !dRow.event && !dRow.free
                ticket: visible ? String(dRow.block.id || "") : ""
                label: (stamp.text + " " + subject.text).trim()
            }
            RowLayout {
                id: fields
                anchors.fill: parent
                anchors.leftMargin: Theme.spSm
                anchors.rightMargin: Theme.spSm
                spacing: Theme.spSm
                Text {
                    id: stamp
                    textFormat: Text.PlainText
                    text: dRow.modelData.start >= 0 ? Theme.fmtHour(dRow.modelData.start)
                        : I18n.t(dRow.event ? "today.allDay" : "today.noTime")
                    color: Theme.textMuted
                    font.family: Theme.fontMono
                    font.pixelSize: root.fs(Theme.fsXs)
                }
                Text {
                    id: subject
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: dRow.free ? I18n.t("today.free").arg(I18n.fmtMinutes(Math.round((dRow.modelData.end-dRow.modelData.start)*60)))
                                    : String(dRow.block.title || dRow.block.id)
                    color: dRow.free ? Theme.textMuted : Theme.text
                    font.pixelSize: root.fs(Theme.fsSm)
                    elide: Text.ElideRight
                }
                PillButton {
                    objectName: "studio-join-" + String(dRow.block.id || "")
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
        property double nowMs: Date.now()
        Timer {
            interval: 1000
            repeat: true
            running: ftCol.visible && ftCol.active && AppController.appActive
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
            textFormat: Text.PlainText
            objectName: "studio-timer-elapsed"
            text: ftCol.active ? I18n.fmtElapsed(I18n.elapsedAt(ftCol.rt, ftCol.nowMs)) : ""
            color: root.widgetAccent; font.family: Theme.fontMono; font.pixelSize: root.fs(22); font.weight: Theme.fwHeading
        }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.spXs
            PillButton {
                visible: ftCol.active; small: true; primary: true; solid: Style.fills
                text: I18n.t("traymenu.stopTimer")
                onClicked: { AppController.stopTaskTimer(String(ftCol.rt.id), String(ftCol.rt.profileId || "")); root.revBump(); }
            }
            PillButton {
                visible: !ftCol.active && root.wCfg.showIdlePicker !== false; small: true; primary: true; solid: Style.fills
                id: startTimer
                objectName: "studio-start-timer"
                text: I18n.t("taskcard.startTimer") + "…"
                onClicked: timerPicker.showAt(startTimer)
                WorkItemPicker {
                    id: timerPicker
                    openOnly: true
                    onPicked: id => {
                        AppController.startTaskTimer(id);
                        root.revBump();
                    }
                }
            }
        }
        CheckStep { task: ftCol.task || null }
        Item { Layout.fillHeight: true }
    }

    // ── 8. Week strip ──
    readonly property Component miniCalendarBody: RowLayout {
        id: strip
        anchors.fill: parent
        spacing: Theme.sp2xs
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
                    spacing: Theme.sp2xs
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: dayCell.day.getDate()
                        color: dayCell.isToday ? root.widgetAccent : Theme.text
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(Theme.fsMd)
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        visible: root.wCfg.showDots !== false
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: dayCell.modelData.taskCount || "·"
                        color: Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(Theme.fsXs)
                    }
                }
                ClickArea {
                    id: dayHit
                    objectName: "studio-week-" + Qt.formatDate(dayCell.day, "yyyy-MM-dd")
                    label: I18n.fmtDate(dayCell.day,"dayMonth") + " · " + I18n.t("ws.widget.plannedCount").arg(dayCell.modelData.taskCount || 0)
                    onActivated: {
                        AppController.selectedDate = dayCell.day;
                        AppController.currentView = "day";
                    }
                }
            }
        }
    }

    // ── 9. Daily counters ──
    readonly property Component pulseBody: GridLayout {
        id: pulseGrid
        anchors.fill: parent
        columns: String(root.wCfg.layoutMode || "grid") === "row" ? Math.max(1, Math.min(5,Math.floor(width/Theme.px(78)))) : 2
        columnSpacing: Theme.spSm
        rowSpacing: Theme.spSm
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
                Column {
                    anchors.centerIn: parent
                    width: parent.width - Theme.spXs
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: String(metric.modelData.value || 0)
                        elide: Text.ElideRight
                        color: metric.modelData.key === "overdue" && Number(metric.modelData.value) > 0 ? Theme.danger : root.widgetAccent
                        font.family: Theme.fontMono
                        font.pixelSize: root.fs(Theme.fsLg)
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: I18n.t("ws.pulse." + metric.modelData.key)
                        elide: Text.ElideRight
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
        readonly property var st: root.rev >= 0 ? AppController.gitSyncStatus() : ({})
        readonly property int branchTasks: root.summary.branch || 0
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
        PillButton {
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
                color: Theme.text; placeholderText: I18n.t("companion.scratchpad.hint"); placeholderTextColor: Theme.textDim
                font.family: root.wCfg.monoFont !== false ? Theme.fontMono : Theme.fontUi
                font.pixelSize: root.fs(Theme.fsXs); wrapMode: TextEdit.Wrap; selectByMouse: true
                objectName: "studio-scratchpad-input"
                ScratchpadBinding { id: scratchBinding; editor: wScratch }
                Component.onDestruction: scratchBinding.flush()
            }
        }
        PillButton {
            visible: root.wCfg.showExtract !== false
            small: true; text: I18n.t("companion.extractTasks")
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
        Text {
            visible: noteWidgetCol.row >= 0
            Layout.fillWidth: true
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: noteWidgetCol.title
            color: Theme.text
            font.weight: Theme.fwHeading
            font.pixelSize: root.fs(Theme.fsSm)
        }
        QQC.ScrollView {
            id: noteScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            visible: noteWidgetCol.row >= 0 || !!noteWidgetCol.chosenNoteId
            contentWidth: availableWidth
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            SelectableText {
                width: noteScroll.availableWidth
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                text: {
                    return root.rev >= 0 && noteWidgetCol.row >= 0 ? AppController.noteBody(noteWidgetCol.chosenNoteId)
                         : noteWidgetCol.elsewhere ? I18n.t("ws.pin.elsewhere").arg(noteWidgetCol.owner.name)
                                                   : I18n.t("ws.widget.missingNote");
                }
                color: Theme.textMuted
                font.pixelSize: root.fs(Theme.fsSm)
            }
        }
        PillButton {
            id: pinNote
            objectName: "studio-pin-note"
            small: true
            text: noteWidgetCol.elsewhere ? I18n.t("ws.pin.switch")
                                         : noteWidgetCol.row >= 0 ? I18n.t("companion.openInNotes") : notePicker.title
            onClicked: {
                if (noteWidgetCol.elsewhere) root.switchProfileRequested(noteWidgetCol.owner.profileId);
                else if (noteWidgetCol.row >= 0) root.openNoteRequested(noteWidgetCol.chosenNoteId);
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
        ColumnLayout {
            width: waitScroll.availableWidth
            Text {
                Layout.fillWidth: true
                visible: !waits.hasAny
                text: I18n.t("waits.empty")
                wrapMode: Text.Wrap
                color: Theme.textDim
                font.pixelSize: root.fs(Theme.fsSm)
            }
            SidebarWaits {
                id: waits
                Layout.fillWidth: true
                inPopover: true
                expandable: true
                showAge: root.wCfg.showAge !== false
                limit: Math.max(1, Number(root.wCfg.maxItems || 8))
                onTaskRequested: id => root.openTaskRequested(id)
            }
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
            actionHint: valid ? destination || text : I18n.t("ws.links.invalid")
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
                case "task.new": root.newTaskInStatusRequested("todo"); break;
                case "dailyNote": {
                    const nid = AppController.openDailyNote();
                    if (nid) root.openNoteRequested(nid);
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
                    enabled: !!Workspace.linkInfo(target)
                    width: Math.min(implicitWidth, linksView.availableWidth)
                    small: true
                    text: enabled ? Workspace.linkLabel(modelData) : I18n.t("ws.links.invalid")
                    actionHint: enabled ? target : I18n.t("ws.links.invalid")
                    onClicked: root.follow(target)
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
                id: artwork
                visible: status === Image.Ready
                source: AppController.workspaceImageSource(String(root.wCfg.imageUrl || ""))
                fillMode: String(root.wCfg.fit || "cover") === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                asynchronous: true
            }
            Column {
                visible: artwork.status === Image.Null || artwork.status === Image.Error
                anchors.centerIn: parent; spacing: Theme.spXs
                Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "sun"; size: Theme.px(24); color: Theme.textDim }
                Text { textFormat: Text.PlainText; width: Math.max(12, parent.parent.width-Theme.spMd); wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; text: I18n.t(artwork.status === Image.Error ? "ws.file.missingWidget" : "ws.widget.pickImageHint"); color: Theme.textDim; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
            }
            Rectangle {
                visible: String(root.wCfg.caption || "").length > 0
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: capT.implicitHeight + 2 * Theme.spXs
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
            implicitWidth: divLab.implicitWidth + 2 * Theme.spSm
            implicitHeight: divLab.implicitHeight + 2
            radius: Theme.radiusSm
            color: Theme.panel
            Text { id: divLab; anchors.centerIn: parent; textFormat: Text.PlainText; text: String(root.wCfg.label || ""); color: Theme.textMuted; font.family: Theme.fontUi; font.pixelSize: root.fs(Theme.fsXs) }
        }
    }
}
