pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import TodoCpp

// Always-on-top slim Focus Pill: stays quietly visible over the developer's IDE
// while focus mode (Immersion) is active, showing task, timer, checklist progress,
// and next meeting countdown.
Window {
    id: root
    objectName: "focus-pill-window"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    transientParent: null
    color: "transparent"
    width: Math.max(Theme.px(360), Math.min(Theme.px(640), pillRow.implicitWidth + 2 * Theme.spLg))
    height: root.checklistOpen && root.checklist.length > 0
            ? Theme.px(44) + pillCkCol.implicitHeight + Theme.spMd
            : Theme.px(44)
    visible: false
    title: Brand.name

    property var hostScreen: null
    property int _tick: 0
    property int timeboxMinutes: 0
    property double timeboxStartedMs: 0
    property bool timeboxAlerted: false
    property bool checklistOpen: false
    signal expandRequested()
    signal exitRequested()

    Timer {
        interval: 1000; repeat: true; running: root.visible
        onTriggered: {
            root._tick++;
            if (root.timeboxFinished && !root.timeboxAlerted) {
                root.timeboxAlerted = true;
                AppController.showToast(I18n.t("focus.timebox.done"));
            }
        }
    }

    readonly property var _comp: {
        void(root._tick);
        return root.visible ? AppController.companionData() : ({});
    }
    readonly property var nextMeeting: root._comp.nextMeeting || null
    readonly property bool nextSoon: !!root.nextMeeting && (!!root.nextMeeting.ongoing || Number(root.nextMeeting.inMinutes || 999) <= 15)
    readonly property int timeboxElapsedSec: {
        void(root._tick);
        if (root.timeboxMinutes <= 0 || root.timeboxStartedMs <= 0) return 0;
        return Math.max(0, Math.round((Date.now() - root.timeboxStartedMs) / 1000));
    }
    readonly property real timeboxProgress: root.timeboxMinutes > 0
                                            ? Math.min(1.0, Math.max(0.0, root.timeboxElapsedSec / (root.timeboxMinutes * 60.0)))
                                            : 0.0
    readonly property bool timeboxFinished: root.timeboxMinutes > 0 && root.timeboxElapsedSec >= root.timeboxMinutes * 60

    readonly property string taskId: {
        root._tick;
        const imm = String(AppController.immersionTaskId || "");
        if (imm.length > 0) return imm;
        const rt = AppController.runningTimer();
        return rt && rt.id ? String(rt.id) : "";
    }
    readonly property var task: root._tick >= 0 && root.taskId.length > 0 ? AppController.taskById(root.taskId) : ({})
    readonly property bool hasTask: !!(root.task && root.task.id)
    readonly property var checklist: root._tick >= 0 && root.hasTask ? AppController.taskChecklist(root.taskId) : []
    readonly property int ckDone: root.checklist.filter(x => !!x.done).length

    function elapsedText() {
        root._tick;
        let secs = 0;
        if (root.hasTask) {
            secs = Number(AppController.elapsedSecondsFor(root.taskId)) || 0;
        } else if (AppController.immersionStartedAt && AppController.immersionStartedAt.getTime) {
            const ms = AppController.immersionStartedAt.getTime();
            if (isFinite(ms)) secs = Math.max(0, Math.round((Date.now() - ms) / 1000));
        }
        secs = Math.max(0, Math.floor(secs));
        const h = Math.floor(secs / 3600), m = Math.floor((secs % 3600) / 60), s = secs % 60;
        const p2 = (n) => (n < 10 ? "0" : "") + n;
        return h > 0 ? h + ":" + p2(m) + ":" + p2(s) : m + ":" + p2(s);
    }

    function showNearTop() {
        let g = Qt.rect(Screen.virtualX, Screen.virtualY, Screen.width, Screen.height);
        if (root.hostScreen && root.hostScreen.availableGeometry) {
            root.screen = root.hostScreen;
            g = root.hostScreen.availableGeometry;
        }
        root.x = g.x + Math.round((g.width - root.width) / 2);
        root.y = g.y + Theme.spXl;
        root.show();
        root.raise();
    }

    Rectangle {
        anchors.fill: parent
        radius: root.checklistOpen && root.checklist.length > 0 ? Theme.radiusLg : height / 2
        color: Theme.bg
        border.width: 1
        border.color: root.timeboxFinished ? Theme.signalNow : Theme.borderStrong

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
                    spacing: Theme.spMd

                    StatusRing { category: "prog" }

                    Text {
                        Layout.maximumWidth: Theme.px(200)
                        textFormat: Text.PlainText
                        text: {
                            if (root.hasTask) return root.task.title || root.task.id;
                            const h = I18n.t("immersion.head");
                            return h.length > 0 ? h.charAt(0).toUpperCase() + h.slice(1) : h;
                        }
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwTitle
                    }

                    Text {
                        id: pillCkText
                        visible: root.checklist.length > 0
                        textFormat: Text.PlainText
                        text: root.ckDone + "/" + root.checklist.length
                        color: pillCkCA.hovered ? Theme.text : Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        ClickArea {
                            id: pillCkCA
                            label: I18n.t("focus.pill.checklist")
                            onActivated: root.checklistOpen = !root.checklistOpen
                        }
                    }

                    Text {
                        visible: !!root.nextMeeting && !root.nextSoon
                        textFormat: Text.PlainText
                        text: root.nextMeeting ? I18n.t("focus.pill.nextIn").arg(I18n.fmtMinutes(Number(root.nextMeeting.inMinutes || 0))) : ""
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }

                    PillButton {
                        visible: root.nextSoon && !!root.nextMeeting && String(root.nextMeeting.url || "").length > 0
                        small: true
                        primary: true
                        solid: Style.fills
                        text: I18n.t("today.join")
                        onClicked: if (root.nextMeeting && root.nextMeeting.url) AppController.openExternalLink(root.nextMeeting.url)
                    }

                    Text {
                        objectName: "focus-pill-clock"
                        textFormat: Text.PlainText
                        text: root.elapsedText()
                        color: Theme.signalNow
                        font.family: Theme.fontMono
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsSm
                    }

                    PillButton {
                        objectName: "focus-pill-timer"
                        visible: root.hasTask
                        text: root.task.isTiming ? "⏸" : "▶"
                        onClicked: {
                            if (!root.hasTask) return;
                            if (root.task.isTiming) AppController.stopTaskTimer(root.taskId);
                            else AppController.startTaskTimer(root.taskId);
                            root._tick++;
                        }
                    }

                    PillButton {
                        objectName: "focus-pill-expand"
                        text: "⤢"
                        onClicked: root.expandRequested()
                    }

                    PillButton {
                        objectName: "focus-pill-exit"
                        text: "×"
                        onClicked: root.exitRequested()
                    }
                }
            }

            // Optional expandable inline checklist inside floating pill
            ColumnLayout {
                id: pillCkCol
                visible: root.checklistOpen && root.checklist.length > 0
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spLg; Layout.rightMargin: Theme.spLg
                Layout.bottomMargin: Theme.spSm
                spacing: Theme.sp2xs
                Repeater {
                    model: root.checklist.slice(0, 5)
                    delegate: Item {
                        id: pCk
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(22)
                        RowLayout {
                            anchors.fill: parent
                            spacing: Theme.spSm
                            Text {
                                textFormat: Text.PlainText
                                text: pCk.modelData.done ? "☑" : "☐"
                                color: pCk.modelData.done ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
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
                            onActivated: {
                                AppController.toggleChecklistItem(root.taskId, pCk.modelData.id);
                                root._tick++;
                            }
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
