pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp

// Focus mode on screen (APP-160, X-Ntf-Focus / DG-132): one task over the
// whole window, everything else waits. Meetings still remind.
//
// Esc leaves, T pauses or resumes the timer, D marks the task done (and so
// ends the session). A checklist item is ticked with a click.
FocusScope {
    id: root
    objectName: "immersion-view"
    property bool compactMode: false
    readonly property bool tight: width < Theme.px(930)
    readonly property int inset: tight || height < Theme.px(520) ? Theme.spLg : Theme.sp3xl
    signal compactRequested()
    visible: AppController.immersion && !root.compactMode
    focus: visible

    readonly property alias session: focusState
    FocusState {
        id: focusState
        enabled: AppController.immersion && (root.compactMode || (root.visible
            && (!root.Window.window || (root.Window.window.visible && root.Window.window.visibility !== Window.Minimized))))
    }
    Connections {
        target: AppController
        function onImmersionChanged() {
            if (!AppController.immersion) root.compactMode = false;
        }
    }
    readonly property string taskId: focusState.taskId
    readonly property var task: focusState.task
    readonly property bool hasTask: !!root.taskId
    readonly property var checklist: focusState.nextSteps

    readonly property int timeboxMinutes: focusState.timeboxMinutes
    readonly property bool timeboxFinished: focusState.timeboxFinished
    readonly property real timeboxProgress: focusState.timeboxProgress

    // "следующая встреча через 1 ч 18 мин", or nothing when none is left today.
    function nextMeetingText() {
        const meet = focusState.meeting;
        if (!meet) return "";
        return meet.ongoing ? meet.time + " · " + meet.title
            : I18n.t("immersion.nextMeeting").arg(I18n.fmtMinutes(meet.inMinutes)) + " · " + meet.title;
    }
    function toggleTimer() { focusState.toggleTimer(); }
    function done() {
        if (root.hasTask) focusState.act("done");
        else AppController.stopImmersion();
    }

    onVisibleChanged: if (visible) Qt.callLater(() => {
        if (root.visible) { focusBody.contentY = 0; root.forceActiveFocus(); }
    })
    // The keymap's timer and Done keys (t / d in Vim, Ctrl T / Ctrl D in Classic).
    Keys.onPressed: (e) => {
        if (e.key === Qt.Key_PageDown || e.key === Qt.Key_PageUp) {
            const delta = e.key === Qt.Key_PageDown ? 1 : -1;
            focusBody.contentY = Math.max(0, Math.min(focusBody.contentHeight - focusBody.height,
                focusBody.contentY + delta * focusBody.height * 0.9));
            e.accepted = true;
            return;
        }
        if (e.isAutoRepeat) return;
        if (AppController.keyMatches("task.timer", e.key, e.modifiers, e.text, e.nativeScanCode)) { root.toggleTimer(); e.accepted = true; return; }
        if (AppController.keyMatches("task.done", e.key, e.modifiers, e.text, e.nativeScanCode)) { root.done(); e.accepted = true; return; }
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        if (e.key === Qt.Key_Escape) { AppController.stopImmersion(); e.accepted = true; }
    }

    Rectangle { anchors.fill: parent; color: Theme.bg }
    // Nothing behind is reachable while it is up.
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onWheel: (w) => w.accepted = true }

    Text {
        objectName: "immersion-head"
        anchors.left: parent.left; anchors.verticalCenter: headActions.verticalCenter
        anchors.right: headActions.left
        anchors.leftMargin: root.inset; anchors.rightMargin: Theme.spMd
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: AppController.immersionHeldCount > 0
              ? I18n.t("immersion.on") + " · " + I18n.count(AppController.immersionHeldCount, "immersion.heldN")
              : I18n.t("immersion.on")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    RowLayout {
        id: headActions
        anchors.right: parent.right; anchors.top: parent.top
        anchors.rightMargin: root.inset; anchors.topMargin: root.inset
        spacing: Theme.spMd
        PillButton {
            objectName: "immersion-compact"
            small: true
            text: I18n.t("focuspill.compact")
            onClicked: root.compactRequested()
        }
        PillButton {
            objectName: "immersion-exit"
            small: true
            text: I18n.t("immersion.escExit")
            actionHint: I18n.t("immersion.exit")
            onClicked: AppController.stopImmersion()
        }
    }

    Flickable {
        id: focusBody
        objectName: "immersion-body"
        anchors.top: headActions.bottom
        anchors.bottom: progress.top
        anchors.topMargin: Theme.spMd
        anchors.bottomMargin: Theme.spMd
        anchors.left: parent.left
        anchors.right: parent.right
        contentWidth: width
        contentHeight: Math.max(height, focusContent.implicitHeight)
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }
        function reveal(node) {
            const y = node.mapToItem(focusBody.contentItem, 0, 0).y;
            if (y < contentY) contentY = Math.max(0, y);
            else if (y + node.height > contentY + height)
                contentY = Math.min(contentHeight - height, y + node.height - height);
        }
        ColumnLayout {
            id: focusContent
            x: (focusBody.width - width) / 2
            y: Math.max(0, (focusBody.height - implicitHeight) / 2)
            width: Math.min(focusBody.width - 2 * root.inset, Theme.px(688))
            spacing: root.tight ? Theme.spMd : Theme.spLg

            RowLayout {
                Layout.fillWidth: true
                visible: root.hasTask
                spacing: Theme.spSm
                StatusRing {
                    category: root.task.category || "todo"
                    subject: root.taskId
                }
                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: [root.task.profile, root.task.key || root.taskId].filter(Boolean).join(" · ")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
            Text {
                objectName: "immersion-title"
                Layout.fillWidth: true
                text: root.hasTask ? (root.task.title || root.taskId) : I18n.t("immersion.noTask")
                textFormat: Text.PlainText
                color: root.hasTask ? Theme.text : Theme.textMuted
                font.family: Theme.fontDisplay
                font.pixelSize: root.tight ? Theme.fsDayTitleSmall : Theme.fsDayTitle
                font.weight: Theme.fwHeading
                Accessible.role: Accessible.Heading
                wrapMode: Text.Wrap
            }
            Text {
                objectName: "immersion-resume"
                Layout.fillWidth: true
                visible: text.length > 0
                text: [root.timeboxFinished ? I18n.t("focus.intervalEnded") : "",
                    root.hasTask && !root.task.isTiming ? I18n.t("focus.paused") : "",
                    focusState.breadcrumb].filter(Boolean).join(" · ")
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }
            ListView {
                id: steps
                Layout.fillWidth: true
                Layout.topMargin: Theme.spSm
                readonly property int lineHeight: Math.max(Theme.fsLg + Theme.spMd, Theme.px(34))
                Layout.preferredHeight: Math.min(steps.lineHeight * count, Math.max(0, root.height * 0.35))
                visible: count > 0
                boundsBehavior: Flickable.StopAtBounds
                QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }
                clip: true
                model: root.checklist
                delegate: Item {
                    id: item
                    required property var modelData
                    required property int index
                    objectName: "immersion-check-" + modelData.id
                    width: steps.width
                    height: steps.lineHeight
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Math.min(steps.width * 0.4, Math.max(0, (Number(item.modelData.level) || 1) - 1) * Theme.spXl)
                        anchors.rightMargin: Theme.spMd
                        spacing: Theme.spMd
                        ChecklistMark {
                            objectName: "immersion-check-box"
                            size: Theme.px(13)
                            done: !!item.modelData.done
                        }
                        Text {
                            id: stepText
                            text: item.modelData.text
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            color: item.modelData.done ? Theme.textMuted : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsLg
                            font.strikeout: item.modelData.done
                        }
                    }
                    ClickArea {
                        label: item.modelData.text
                        showTip: stepText.truncated
                        role: Accessible.CheckBox
                        checkable: true
                        checked: !!item.modelData.done
                        onActiveFocusChanged: if (activeFocus) {
                            steps.positionViewAtIndex(item.index, ListView.Contain);
                            focusBody.reveal(item);
                        }
                        onActivated: focusState.act("check", item.modelData.id)
                    }
                }
            }
        }
    }

    // Soft timebox progress line above the footer
    Rectangle {
        id: progress
        visible: root.timeboxMinutes > 0
        anchors.left: parent.left; anchors.right: parent.right
        anchors.bottom: footer.top; anchors.bottomMargin: Theme.spMd
        anchors.leftMargin: root.inset; anchors.rightMargin: root.inset
        height: 2
        radius: 1
        color: Theme.border
        Rectangle {
            width: Math.round(parent.width * root.timeboxProgress)
            height: parent.height
            radius: 1
            color: root.timeboxFinished ? Theme.signalNow : Theme.accent
        }
    }

    // ── the foot: the clock and the way out ──
    GridLayout {
        id: footer
        columns: root.tight ? 3 : 5
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        anchors.leftMargin: root.inset; anchors.rightMargin: root.inset; anchors.bottomMargin: root.inset
        columnSpacing: root.tight ? Theme.spSm : Theme.spLg
        rowSpacing: Theme.spSm
        // Bold: a running timer is "● 0:42" in the signal colour (R3-019).
        Row {
            Layout.row: 0
            Layout.column: 0
            spacing: Theme.spSm
            Rectangle {
                objectName: "immersion-timer-dot"
                visible: Style.urgency && !!root.task.isTiming
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.spSm; height: width; radius: width / 2
                color: Theme.signalNow
            }
            Text {
                objectName: "immersion-timer"
                textFormat: Text.PlainText
                text: focusState.clockText
                color: root.timeboxFinished ? Theme.signalNow
                     : (Style.urgency && !!root.task.isTiming ? Theme.signalNow : Theme.text)
                font.family: Theme.fontMono
                font.pixelSize: Theme.px(15)
            }
        }
        // Soft Pomodoro / timebox selector: Free | 25m | 50m (+10m when finished)
        Flow {
            Layout.row: root.tight ? 1 : 0
            Layout.column: root.tight ? 0 : 1
            Layout.columnSpan: root.tight ? 3 : 1
            Layout.fillWidth: root.tight
            objectName: "immersion-timebox"
            spacing: Theme.sp2xs
            PillButton {
                small: true
                selected: root.timeboxMinutes === 0
                text: I18n.t("focus.timebox.free")
                onClicked: focusState.setTimebox(0)
            }
            PillButton {
                small: true
                selected: root.timeboxMinutes === 25
                text: I18n.t("focus.timebox.25")
                onClicked: focusState.setTimebox(25)
            }
            PillButton {
                small: true
                selected: root.timeboxMinutes === 50
                text: I18n.t("focus.timebox.50")
                onClicked: focusState.setTimebox(50)
            }
            PillButton {
                visible: root.timeboxFinished
                small: true
                text: I18n.t("focus.timebox.extend")
                onClicked: focusState.extendTimebox(10)
            }
        }
        // The timer key follows the active keyboard scheme.
        PillButton {
            objectName: "immersion-pause"
            visible: root.hasTask
            Layout.row: 0
            Layout.column: root.tight ? 1 : 2
            small: true
            shortcutId: "task.timer"
            keyHint: !root.tight ? I18n.shortcut("task.timer") : ""
            text: root.task.isTiming ? I18n.t("taskdoc.pause") : I18n.t("taskcard.startTimer")
            onClicked: root.toggleTimer()
        }
        RowLayout {
            Layout.row: root.tight ? 2 : 0
            Layout.column: root.tight ? 0 : 3
            Layout.columnSpan: root.tight ? 3 : 1
            Layout.fillWidth: true
            visible: !root.tight || !!focusState.meeting
            spacing: Theme.spSm
            Text {
                objectName: "immersion-next"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                horizontalAlignment: root.tight ? Text.AlignLeft : Text.AlignRight
                textFormat: Text.PlainText
                text: root.nextMeetingText()
                color: Style.urgency ? Theme.info : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                elide: Text.ElideRight
            }
            PillButton {
                objectName: "immersion-join"
                visible: !!focusState.meeting && !!focusState.meeting.url
                    && (focusState.meeting.ongoing || focusState.meeting.inMinutes <= 15)
                small: true
                text: I18n.t("today.join")
                actionHint: focusState.meeting ? focusState.meeting.title : ""
                onClicked: focusState.joinMeeting()
            }
        }
        PillButton {
            objectName: "immersion-done"
            Layout.row: 0
            Layout.column: root.tight ? 2 : 4
            Layout.alignment: Qt.AlignRight
            visible: root.hasTask && root.task.category !== "done"
            small: true
            primary: true
            text: I18n.t(IntegrationActivity.taskCompletionKey(root.task, false, true))
            actionHint: I18n.t(IntegrationActivity.taskCompletionKey(root.task, false, false))
            shortcutId: "task.done"
            keyHint: !root.tight ? I18n.shortcut("task.done") : ""
            onClicked: root.done()
        }
    }
}
