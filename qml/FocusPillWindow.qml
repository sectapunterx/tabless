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
    width: Math.max(Theme.px(320), Math.min(Theme.px(560), pillRow.implicitWidth + 2 * Theme.spLg))
    height: Theme.px(44)
    visible: false
    title: Brand.name

    property var hostScreen: null
    property int _tick: 0
    signal expandRequested()
    signal exitRequested()

    Timer { interval: 1000; repeat: true; running: root.visible; onTriggered: root._tick++ }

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
        radius: height / 2
        color: Theme.bg
        border.width: 1
        border.color: Theme.borderStrong

        // Draggable pill background
        DragHandler {
            target: null
            onActiveChanged: if (active) root.startSystemMove()
        }

        RowLayout {
            id: pillRow
            anchors.fill: parent
            anchors.leftMargin: Theme.spLg
            anchors.rightMargin: Theme.spMd
            spacing: Theme.spMd

            StatusRing { category: "prog" }

            Text {
                Layout.maximumWidth: Theme.px(220)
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
                visible: root.checklist.length > 0
                textFormat: Text.PlainText
                text: root.ckDone + "/" + root.checklist.length
                color: Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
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
}
