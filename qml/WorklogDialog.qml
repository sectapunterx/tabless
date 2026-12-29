pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

QQC.Popup {
    id: root
    objectName: "worklog-dialog"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    width: Theme.popupWidth(Theme.px(530), QQC.Overlay.overlay)
    height: Math.min(Theme.px(500), (QQC.Overlay.overlay ? QQC.Overlay.overlay.height : Theme.px(560)) - Theme.spXl)
    padding: Theme.inset
    closePolicy: QQC.Popup.CloseOnEscape
    background: ModalSurface {}
    PopupArrival { popup: root }

    property string taskId: ""
    property var session: ({})
    property var sources: []
    property var source: ({})
    property var preview: ({})
    property string feedback: ""
    property bool busy: false
    readonly property string actor: String(root.preview.actor || "") + " · " + String(root.preview.viewer || "")
    readonly property string interval: String(root.preview.localStart || "") + " – " + String(root.preview.localEnd || "")
    readonly property string start: "Jira · " + String(root.preview.started || "") + " " + String(root.preview.zone || "")
    readonly property bool canSend: !root.busy && !!root.source.active && !!root.source.write
                                       && !!root.preview.consent && root.preview.seconds > 0
    function duration(seconds) {
        const d = Number(seconds || 0);
        const pad = x => String(x).padStart(2, "0");
        return pad(Math.floor(d / 3600)) + ":" + pad(Math.floor(d / 60) % 60) + ":" + pad(d % 60);
    }
    function show(task: string, row: var, options: var) {
        if (!task || !row || !row.id || !options || !options.length || root.visible) return;
        root.taskId = task;
        root.session = row;
        root.sources = Array.from(options);
        root.busy = false;
        root.selectSource(Math.max(0, root.sources.findIndex(item => item.active)));
        root.open();
    }
    function selectSource(index) {
        root.source = root.sources[index];
        sourceBox.currentIndex = index;
        root.preview = ({});
        root.feedback = !root.source.active ? I18n.t("worklog.changed")
            : root.session.worklogPending ? I18n.t("worklog.pending") : "";
    }
    function request(consent) {
        if (root.busy || !root.source.active || (consent && !root.canSend)) return;
        root.busy = true;
        root.preview = ({});
        root.feedback = "";
        AppController.worklogAction(root.taskId, root.session.id, root.source.address, consent);
    }
    onClosed: confirmation.close()
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onWorklogResult(task, sessionId, address, preview, message) {
            if (task !== root.taskId || sessionId !== root.session.id || address !== root.source.address) return;
            confirmation.close();
            root.busy = false;
            root.preview = preview;
            root.feedback = message;
            const current = AppController.taskSessions(root.taskId).find(row => row.id === sessionId);
            if (current) root.session = current;
        }
    }

    SmallDialog {
        id: confirmation
        objectName: "worklog-confirm"
        title: I18n.t("worklog.confirm").arg(root.duration(root.preview.seconds)).arg(root.source.issue || "")
        eyebrow: String(root.source.url || "")
        fact: root.actor + "\n" + root.interval + "\n" + root.start + "\n" + I18n.t("worklog.leave")
        onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: confirmation.close()
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                primary: true
                onClicked: confirmation.close()
            },
            PillButton {
                objectName: "worklog-confirm-send"
                text: I18n.t("worklog.send")
                enabled: root.canSend
                onClicked: {
                    confirmation.close();
                    root.request(root.preview.consent);
                }
            }
        ]
    }
    component Caption: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    contentItem: ColumnLayout {
        spacing: Theme.spMd
        RowLayout {
            Layout.fillWidth: true
            Caption { text: I18n.t("worklog.title"); font.weight: Theme.fwTitle; color: Theme.text }
            PillButton { small: true; text: I18n.t("review.close"); onClicked: root.close() }
        }
        AppComboBox {
            id: sourceBox
            Layout.fillWidth: true
            enabled: !root.busy
            model: root.sources.map(s => s.issue + " · " + s.title)
            onActivated: index => { if (index >= 0) root.selectSource(index); }
        }
        QQC.ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ColumnLayout {
                width: scroll.availableWidth
                spacing: Theme.spSm
                Caption { text: String(root.source.url || "") }
                Caption {
                    color: Theme.text
                    text: !root.session.id ? "" : I18n.t("worklog.session").arg(root.duration(root.session.seconds))
                          + "\n" + Qt.formatDateTime(root.session.start, "yyyy-MM-dd HH:mm:ss")
                          + " – " + Qt.formatDateTime(root.session.end, "yyyy-MM-dd HH:mm:ss")
                }
                Caption {
                    visible: root.session.worklogSeconds > 0
                    text: !visible ? "" : I18n.t("worklog.receipts").arg(root.duration(root.session.worklogSeconds))
                        .arg(root.session.worklogIds.join(", "))
                }
                Caption {
                    visible: !!root.preview.viewer
                    text: !visible ? "" : root.actor + "\n" + I18n.t("worklog.balance")
                          .arg(root.duration(root.preview.duration - root.preview.uncovered))
                          .arg(root.duration(root.preview.uncovered))
                }
                Caption {
                    visible: root.preview.seconds > 0
                    color: Theme.text
                    text: I18n.t("worklog.next").arg(root.duration(root.preview.seconds))
                        + "\n" + root.interval + "\n" + root.start
                }
                Caption { text: I18n.t("worklog.leave") }
                Caption {
                    objectName: "worklog-feedback"
                    visible: root.feedback.length > 0
                    color: Theme.text
                    text: root.feedback
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PillButton {
                objectName: "worklog-check"
                text: I18n.t(root.busy ? "worklog.checking" : "worklog.check")
                enabled: !root.busy && !!root.source.active
                onClicked: root.request("")
            }
            PillButton {
                objectName: "worklog-send"
                text: I18n.t("worklog.send") + "…"
                primary: true
                visible: root.canSend
                onClicked: confirmation.open()
            }
        }
    }
}
