pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// Focus mode on screen (APP-160, X-Ntf-Focus / DG-132): one task over the
// whole window, everything else waits. Meetings still remind.
//
//   погружение · 3 события подождут                     Esc — выйти
//
//            ◑ APP-101
//            Обход ограничения попыток входа
//            ☑ Нормализовать ключ лимитера
//            ☐ Тест на смешанный регистр и юникод
//
//   0:42  ⏸ T                    следующая встреча через 1 ч 18 мин  Готово D
//
// Esc leaves, T pauses or resumes the timer, D marks the task done (and so
// ends the session). A checklist item is ticked with a click.
FocusScope {
    id: root
    objectName: "immersion-view"
    property bool compactMode: false
    signal compactRequested()
    visible: AppController.immersion && !root.compactMode
    focus: visible

    readonly property alias session: focusState
    FocusState {
        id: focusState
        enabled: AppController.immersion && (root.compactMode || (root.visible && AppController.appActive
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
            : I18n.t("immersion.nextMeeting").arg(I18n.fmtMinutes(meet.inMinutes));
    }
    function toggleTimer() { focusState.toggleTimer(); }
    function done() {
        if (root.hasTask) focusState.act("done");
        else AppController.stopImmersion();
    }

    onVisibleChanged: if (visible) Qt.callLater(root.forceActiveFocus)
    // The keymap's timer and Done keys (t / d in Vim, Ctrl T / Ctrl D in Classic).
    Keys.onPressed: (e) => {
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
        anchors.left: parent.left; anchors.top: parent.top
        anchors.leftMargin: Theme.sp3xl; anchors.topMargin: Theme.sp3xl
        textFormat: Text.PlainText
        text: AppController.immersionHeldCount > 0
              ? I18n.t("immersion.head") + " · " + I18n.count(AppController.immersionHeldCount, "immersion.heldN")
              : I18n.t("immersion.head")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    RowLayout {
        anchors.right: parent.right; anchors.top: parent.top
        anchors.rightMargin: Theme.sp3xl; anchors.topMargin: Theme.sp3xl
        spacing: Theme.spXl
        Text {
            id: compactText
            objectName: "immersion-compact"
            textFormat: Text.PlainText
            text: I18n.t("focuspill.compact")
            color: compactCA.hovered ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            ClickArea { id: compactCA; label: compactText.text; onActivated: root.compactRequested() }
        }
        Text {
            id: exitText
            objectName: "immersion-exit"
            textFormat: Text.PlainText
            text: I18n.t("immersion.escExit")
            color: exitCA.hovered ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            ClickArea { id: exitCA; label: exitText.text; onActivated: AppController.stopImmersion() }
        }
    }

    ColumnLayout {
        anchors.centerIn: parent
        width: Math.min(parent.width - 2 * Theme.sp3xl, Theme.px(640))
        spacing: Theme.spMd

        RowLayout {
            visible: root.hasTask
            spacing: Theme.spSm
            StatusRing {
                category: root.task.category || "todo"
                subject: root.hasTask ? root.task.id : ""
            }
            Text {
                textFormat: Text.PlainText
                text: [root.task.profile, root.taskId].filter(Boolean).join(" · ")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        Text {
            objectName: "immersion-title"
            Layout.fillWidth: true
            text: root.hasTask ? root.task.title : I18n.t("immersion.noTask")
            textFormat: Text.PlainText
            color: root.hasTask ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            // N/X-Ntf-Focus: 30px/500 (R4-014).
            font.pixelSize: Theme.px(30)
            font.weight: Theme.fwTitle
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
            readonly property int lineHeight: Math.max(Theme.fsMd + Theme.spSm, Theme.px(24))
            Layout.preferredHeight: Math.min(steps.lineHeight * count, Math.max(0, root.height * 0.35))
            clip: true
            model: root.checklist
            delegate: Item {
                    id: item
                    required property var modelData
                    objectName: "immersion-check-" + modelData.id
                    width: steps.width
                    height: steps.lineHeight
                    RowLayout {
                    id: checkRow
                    anchors.fill: parent
                    anchors.leftMargin: Math.max(0, (Number(item.modelData.level) || 1) - 1) * Theme.spXl
                    spacing: Theme.spMd
                    // A 13px box, as the sheet's checkboxes (a-35, N/X-Ntf-Focus).
                    Rectangle {
                        objectName: "immersion-check-box"
                        implicitWidth: Theme.px(13); implicitHeight: Theme.px(13)
                        radius: Theme.radiusXs
                        color: item.modelData.done ? Theme.accent : "transparent"
                        border.width: 1
                        border.color: item.modelData.done ? Theme.accent : Theme.borderStrong
                        // The tick, drawn: two strokes.
                        Rectangle {
                            visible: item.modelData.done
                            x: parent.width * 0.22; y: parent.height * 0.5
                            width: parent.width * 0.28; height: 1.5
                            rotation: 45; transformOrigin: Item.Left
                            color: Theme.textOnAccent
                        }
                        Rectangle {
                            visible: item.modelData.done
                            x: parent.width * 0.40; y: parent.height * 0.70
                            width: parent.width * 0.48; height: 1.5
                            rotation: -50; transformOrigin: Item.Left
                            color: Theme.textOnAccent
                        }
                    }
                    Text {
                        text: item.modelData.text
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        color: item.modelData.done ? Theme.textMuted : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.strikeout: item.modelData.done
                    }
                    }
                    ClickArea {
                        label: item.modelData.text
                        role: Accessible.CheckBox
                        onActivated: focusState.act("check", item.modelData.id)
                    }
            }
        }
    }

    // Soft timebox progress line above the footer
    Rectangle {
        visible: root.timeboxMinutes > 0
        anchors.left: parent.left; anchors.right: parent.right
        anchors.bottom: parent.bottom; anchors.bottomMargin: Theme.sp3xl + Theme.px(32)
        anchors.leftMargin: Theme.sp3xl; anchors.rightMargin: Theme.sp3xl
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
    RowLayout {
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        anchors.leftMargin: Theme.sp3xl; anchors.rightMargin: Theme.sp3xl; anchors.bottomMargin: Theme.sp3xl
        spacing: Theme.spLg
        // Bold: a running timer is "● 0:42" in the signal colour (R3-019).
        Row {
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
        Row {
            objectName: "immersion-timebox"
            spacing: Theme.sp2xs
            PillButton {
                small: true
                primary: root.timeboxMinutes === 0
                solid: root.timeboxMinutes === 0 && Style.fills
                text: I18n.t("focus.timebox.free")
                onClicked: focusState.setTimebox(0)
            }
            PillButton {
                small: true
                primary: root.timeboxMinutes === 25
                solid: root.timeboxMinutes === 25 && Style.fills
                text: I18n.t("focus.timebox.25")
                onClicked: focusState.setTimebox(25)
            }
            PillButton {
                small: true
                primary: root.timeboxMinutes === 50
                solid: root.timeboxMinutes === 50 && Style.fills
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
        // Pause / resume, with its key. The glyph is drawn (two bars or a
        // triangle) until the shared Icon component lands.
        Item {
            objectName: "immersion-pause"
            visible: root.hasTask
            implicitWidth: pauseBtn.implicitWidth
            implicitHeight: pauseBtn.implicitHeight
        Row {
            id: pauseBtn
            spacing: Theme.spXs
            Item {
                width: Theme.spMd; height: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                Row {
                    visible: !!root.task.isTiming
                    anchors.centerIn: parent
                    spacing: Theme.sp2xs
                    Rectangle { width: 2; height: Theme.spMd - 2; color: Theme.textMuted }
                    Rectangle { width: 2; height: Theme.spMd - 2; color: Theme.textMuted }
                }
                Canvas {
                    visible: !root.task.isTiming
                    anchors.fill: parent
                    onPaint: {
                        const c = getContext("2d");
                        c.reset();
                        c.fillStyle = Theme.textMuted;
                        c.beginPath(); c.moveTo(2, 1); c.lineTo(width - 1, height / 2); c.lineTo(2, height - 1); c.closePath(); c.fill();
                    }
                }
            }
            KeyHint { keys: AppController.shortcutText("task.timer"); always: true }
        }
            ClickArea {
                label: root.task.isTiming ? I18n.t("taskdoc.pause") : I18n.t("taskcard.startTimer")
                onActivated: root.toggleTimer()
            }
        }
        Item { Layout.fillWidth: true }
        Text {
            objectName: "immersion-next"
            textFormat: Text.PlainText
            text: root.nextMeetingText()
            color: Style.urgency ? Theme.info : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
        }
        Item {
            objectName: "immersion-done"
            // No task: nothing to mark done, so no "Готово D" (A1-24).
            visible: root.taskId.length > 0
            implicitWidth: doneBtn.implicitWidth
            implicitHeight: doneBtn.implicitHeight
        Row {
            id: doneBtn
            spacing: Theme.spXs
            Text {
                textFormat: Text.PlainText
                text: I18n.t("taskmenu.done")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.underline: doneCA.hovered
            }
            // "Готово D": the key in the body font, the same size (R4-015).
            Text {
                // The keymap's Done key, as the scheme writes it.
                textFormat: Text.PlainText
                text: AppController.shortcutText("task.done")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
        }
            ClickArea {
                id: doneCA
                label: I18n.t("taskmenu.done")
                onActivated: root.done()
            }
        }
    }
}
