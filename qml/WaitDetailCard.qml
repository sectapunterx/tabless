pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// The preview keeps the row's keyboard focus. Its buttons run the same
// guarded actions as the context menu and keyboard.
QQC.Popup {
    id: root
    objectName: "sidebar-wait-detail"
    // A row of AppController.mrWaitRows(); null hides the card.
    property var row: null
    required property var placement
    x: root.placement ? root.placement.x : 0
    y: root.placement ? root.placement.y : 0
    padding: Theme.spLg
    margins: Theme.spSm
    readonly property bool compact: !QQC.Overlay.overlay || QQC.Overlay.overlay.width < Theme.px(940)
    width: Theme.popupWidth(Theme.px(root.compact ? 330 : 392), QQC.Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, QQC.Overlay.overlay)
    focus: false
    modal: false
    closePolicy: QQC.Popup.NoAutoClose
    background: PopupSurface {}

    readonly property bool hasCard: root.row !== null && String(root.row.taskId || "").length > 0
    readonly property bool ciFailed: root.row !== null && root.row.ci === "failed"
    readonly property var threads: root.row !== null && root.row.threads ? root.row.threads : []

    function threadLine(t) {
        const who = String(t.who || "");
        if (t.reason === "mention" && who.length > 0) return I18n.t("waits.detail.mention").arg(who);
        if (t.reason === "started" || who.length === 0) return I18n.t("waits.started");
        return I18n.t("waits.detail.replied").arg(who);
    }
    // [{text, ago, failed}]
    readonly property var reasons: {
        const out = [];
        if (root.row === null) return out;
        if (root.ciFailed) {
            const jobs = String(root.row.ciFailed || "");
            out.push({ text: jobs.length > 0 ? I18n.t("waits.detail.ciJobs").arg(jobs) : I18n.t("waits.detail.ci"),
                       ago: String(root.row.ciAgo || ""), failed: true });
        }
        for (let i = 0; i < root.threads.length; i++)
            out.push({ text: root.threadLine(root.threads[i]), ago: String(root.threads[i].ago || ""), failed: false });
        if (root.row.review) out.push({ text: I18n.t("waits.reviewYou"), ago: String(root.row.reviewAgo || ""), failed: false });
        return out;
    }
    readonly property int reasonLimit: QQC.Overlay.overlay && QQC.Overlay.overlay.height < Theme.px(580) ? 2 : 4
    readonly property bool pointed: hover.hovered
    property string source: ""
    signal actionRequested(string action)

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        HoverHandler { id: hover; margin: Theme.spLg }
        Text {
            objectName: "sidebar-wait-detail-ref"
            Layout.fillWidth: true
            text: !root.row ? "" : [root.row.ref, root.source, root.row.ticket].filter(Boolean).join(" · ")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideMiddle
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: root.compact ? Theme.fsXs : Theme.fsSm
            font.features: Theme.tabularNums
        }
        Text {
            objectName: "sidebar-wait-detail-title"
            Layout.fillWidth: true
            text: root.row === null ? "" : String(root.row.title || "")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: root.compact ? Theme.fsMd : Theme.fsLg
            font.weight: Theme.fwHeading
        }
        Repeater {
            model: root.reasons.slice(0, root.reasonLimit)
            delegate: RowLayout {
                id: reason
                required property var modelData
                Layout.fillWidth: true
                spacing: Theme.spSm
                Text {
                    visible: !!reason.modelData.failed
                    textFormat: Text.PlainText
                    text: "✕"
                    color: Theme.danger
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Text {
                    objectName: "sidebar-wait-detail-reason"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    wrapMode: Text.Wrap
                    maximumLineCount: root.compact ? 1 : 2
                    text: reason.modelData.text
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Text {
                    visible: text.length > 0
                    text: reason.modelData.ago
                    textFormat: Text.PlainText
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    font.features: Theme.tabularNums
                }
            }
        }
        Text {
            visible: root.reasons.length > root.reasonLimit
            text: I18n.t("waits.more").arg(root.reasons.length - root.reasonLimit)
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            implicitHeight: 1
            color: Theme.border
        }
        Flow {
            objectName: "sidebar-wait-detail-actions"
            Layout.fillWidth: true
            spacing: Theme.spSm
            PillButton {
                objectName: "wait-action-task"
                visible: root.hasCard
                primary: true
                small: true
                text: I18n.t("waits.menu.task")
                keyHint: Style.keyHints ? "Enter" : ""
                focusPolicy: Qt.NoFocus
                onClicked: root.actionRequested("task")
            }
            PillButton {
                objectName: "wait-action-thread"
                small: true
                text: I18n.t(root.threads.length ? "waits.discuss" : "waits.request")
                keyHint: !Style.keyHints ? "" : root.hasCard ? "T" : "Enter"
                primary: !root.hasCard
                focusPolicy: Qt.NoFocus
                onClicked: root.actionRequested("thread")
            }
            PillButton {
                objectName: "wait-action-ci"
                small: true
                visible: root.ciFailed && root.hasCard
                text: I18n.t("waits.ci")
                shortcutId: "board.ciPopover"
                focusPolicy: Qt.NoFocus
                onClicked: root.actionRequested("ci")
            }
            PillButton {
                objectName: "wait-action-snooze"
                small: true
                visible: !!root.row && !root.row.leaving
                text: I18n.t("waits.later")
                actionHint: I18n.t("waits.menu.snooze")
                shortcutId: "task.schedule"
                focusPolicy: Qt.NoFocus
                onClicked: root.actionRequested("snooze")
            }
        }
    }
}
