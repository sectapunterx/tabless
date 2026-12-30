pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp

// Always-on-top slim Focus Pill: stays quietly visible over the developer's IDE
// while focus mode (Immersion) is active, showing task, timer, checklist progress,
// and next meeting countdown.
ToolWindow {
    id: root
    objectName: "focus-pill-window"
    preferredWidth: Math.max(Theme.px(360), Math.min(Theme.px(640), pillRow.implicitWidth + 2 * Theme.spLg))
    preferredHeight: Theme.px(44) + (pillCkCol.visible ? pillCkCol.implicitHeight + Theme.spMd : 0)
                     + (pillStatus.visible ? pillStatus.implicitHeight + Theme.spSm : 0)
    // Main supplies the same session as the full view. The default is
    // used when the floating window is created on its own.
    property FocusState session: FocusState {
        enabled: root.visible && root.visibility !== Window.Minimized
    }
    property bool checklistOpen: false
    signal expandRequested()
    signal exitRequested()

    onToolDismissing: root.exitRequested()
    readonly property var nextMeeting: root.session.meeting
    readonly property bool nextSoon: !!root.nextMeeting && (!!root.nextMeeting.ongoing || Number(root.nextMeeting.inMinutes ?? 999) <= 15)
    readonly property int timeboxMinutes: root.session.timeboxMinutes
    readonly property bool timeboxFinished: root.session.timeboxFinished
    readonly property real timeboxProgress: root.session.timeboxProgress

    readonly property string taskId: root.session.taskId
    readonly property var task: root.session.task
    readonly property bool hasTask: !!root.taskId
    readonly property var checklist: root.session.nextSteps
    readonly property int ckDone: root.checklist.filter(x => !!x.done).length

    function showNearTop() {
        root.positionForHost(0, Theme.spXl);
        root.show();
        root.raise();
    }

    Rectangle {
        anchors.fill: parent
        radius: pillCkCol.visible || pillStatus.visible ? Theme.radiusLg : height / 2
        color: Theme.surfaceCard
        border.width: 1
        border.color: root.timeboxFinished ? Theme.signalNow : Theme.workEdge

        focus: true
        Keys.onPressed: (e) => {
            if (e.isAutoRepeat) return;
            if (e.key === Qt.Key_Escape) {
                if (root.checklistOpen && root.checklist.length > 0) {
                    root.checklistOpen = false;
                    pillCkCA.forceActiveFocus(Qt.TabFocusReason);
                } else root.exitRequested();
            }
            else if (AppController.keyMatches("task.timer", e.key, e.modifiers, e.text, e.nativeScanCode))
                root.session.toggleTimer();
            else if (AppController.keyMatches("task.done", e.key, e.modifiers, e.text, e.nativeScanCode) && root.hasTask)
                root.session.act("done");
            else return;
            e.accepted = true;
        }

        // Draggable pill background
        DragHandler {
            target: null
            onActiveChanged: if (active) root.startSystemMove()
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: Theme.px(42)
                RowLayout {
                    id: pillRow
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spLg
                    anchors.rightMargin: Theme.spMd
                    spacing: Theme.spSm

                    StatusRing { visible: root.hasTask; category: root.task.category || "todo" }

                    Text {
                        id: taskTitle
                        Layout.fillWidth: true
                        Layout.minimumWidth: Theme.px(30)
                        Layout.maximumWidth: Theme.px(230)
                        textFormat: Text.PlainText
                        text: {
                            if (root.hasTask) return (root.task.profileId !== AppController.activeProfileId
                                ? root.task.profile + " · " : "") + (root.task.title || root.task.id);
                            const h = I18n.t("immersion.head");
                            return h.length > 0 ? h.charAt(0).toUpperCase() + h.slice(1) : h;
                        }
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                        font.underline: titleArea.hovered
                        ClickArea {
                            id: titleArea
                            label: I18n.t("focus.expand") + " · " + taskTitle.text
                            showTip: taskTitle.truncated
                            onActivated: root.expandRequested()
                        }
                    }

                    Text {
                        id: pillCkText
                        visible: root.checklist.length > 0
                        textFormat: Text.PlainText
                        text: root.ckDone + "/" + root.checklist.length
                        rightPadding: Theme.fsSm + Theme.spXs
                        Icon {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            name: root.checklistOpen ? "chevron-up" : "chevron-down"
                            color: pillCkText.color
                            size: Theme.fsSm
                        }
                        color: pillCkCA.hovered ? Theme.text : Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        ClickArea {
                            id: pillCkCA
                            label: I18n.t("focus.pill.checklist") + " · " + pillCkText.text
                            checkable: true
                            checked: root.checklistOpen
                            onActivated: root.checklistOpen = !root.checklistOpen
                        }
                    }

                    Text {
                        visible: !!root.nextMeeting && (!root.nextSoon || !root.nextMeeting.url)
                        textFormat: Text.PlainText
                        text: !root.nextMeeting ? "" : root.nextSoon
                            ? root.nextMeeting.time + " · " + (root.nextMeeting.location || root.nextMeeting.title)
                            : I18n.t("focus.pill.nextIn").arg(I18n.fmtMinutes(Number(root.nextMeeting.inMinutes || 0)))
                        Layout.maximumWidth: Theme.px(160)
                        Layout.minimumWidth: 0
                        elide: Text.ElideRight
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }

                    PillButton {
                        visible: root.nextSoon && !!root.nextMeeting && String(root.nextMeeting.url || "").length > 0
                        small: true
                        primary: true
                        text: I18n.t("today.join")
                        actionHint: root.nextMeeting ? root.nextMeeting.title : ""
                        onClicked: root.session.joinMeeting()
                    }

                    Text {
                        objectName: "focus-pill-clock"
                        textFormat: Text.PlainText
                        text: (root.hasTask && !root.task.isTiming ? I18n.t("focus.paused") + " · " : "") + root.session.clockText
                        color: root.hasTask && !root.task.isTiming ? Theme.textMuted : Theme.signalNowText
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsSm
                    }

                    PillButton {
                        objectName: "focus-pill-timer"
                        visible: root.hasTask
                        small: true
                        contentItem: Icon { name: root.task.isTiming ? "pause" : "timer"; size: Theme.fsMd; color: Theme.text }
                        actionHint: I18n.t(root.task.isTiming ? "taskdoc.pause" : "today.startTimer")
                        Accessible.name: actionHint
                        shortcutId: "task.timer"
                        onClicked: root.session.toggleTimer()
                    }

                    PillButton {
                        objectName: "focus-pill-expand"
                        small: true
                        contentItem: Icon { name: "expand"; size: Theme.fsMd; color: Theme.text }
                        actionHint: I18n.t("focus.expand")
                        Accessible.name: actionHint
                        onClicked: root.expandRequested()
                    }

                    PillButton {
                        objectName: "focus-pill-exit"
                        small: true
                        contentItem: Icon { name: "close"; size: Theme.fsMd; color: Theme.text }
                        actionHint: I18n.t("immersion.exit")
                        Accessible.name: actionHint
                        onClicked: root.exitRequested()
                    }
                }
            }

            Text {
                id: pillStatus
                objectName: "focus-pill-status"
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg
                Layout.bottomMargin: Theme.spSm
                visible: root.timeboxFinished || !!root.session.breadcrumb
                text: [root.timeboxFinished ? I18n.t("focus.intervalEnded") : "", root.session.breadcrumb].filter(Boolean).join(" · ")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: root.timeboxFinished ? Theme.signalNow : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            // Optional expandable inline checklist inside floating pill
            ListView {
                id: pillCkCol
                objectName: "focus-pill-checklist"
                visible: root.checklistOpen && count > 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg
                Layout.bottomMargin: Theme.spSm
                implicitHeight: Math.min(count, 5) * Theme.px(26)
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                model: root.checklist
                QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }
                delegate: Item {
                    id: pCk
                    required property var modelData
                    required property int index
                    objectName: "focus-pill-step-" + pCk.modelData.id
                    width: pillCkCol.width - Theme.spSm
                    height: Theme.px(26)
                    RowLayout {
                        anchors.fill: parent
                        spacing: Theme.spSm
                        ChecklistMark { size: Theme.fsXs; done: !!pCk.modelData.done }
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: pCk.modelData.text || pCk.modelData.title || ""
                            elide: Text.ElideRight
                            color: pCk.modelData.done ? Theme.textDim : Theme.text
                            font.strikeout: !!pCk.modelData.done
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                    }
                    ClickArea {
                        label: pCk.modelData.text || ""
                        role: Accessible.CheckBox
                        checkable: true
                        checked: !!pCk.modelData.done
                        onActiveFocusChanged: if (activeFocus) pillCkCol.positionViewAtIndex(pCk.index, ListView.Contain)
                        onActivated: {
                            root.session.act("check", pCk.modelData.id);
                        }
                    }
                }
            }

            // Thin timebox progress bar along the bottom edge of the pill
            Rectangle {
                visible: root.timeboxMinutes > 0
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg
                Layout.preferredHeight: 2
                color: Theme.border
                Rectangle {
                    width: Math.round(parent.width * root.timeboxProgress)
                    height: parent.height
                    color: root.timeboxFinished ? Theme.signalNow : Theme.accent
                }
            }
        }
    }
}
