pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

QQC.Popup {
    id: root
    objectName: "jira-workflow"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    width: Theme.popupWidth(Theme.px(510), QQC.Overlay.overlay)
    height: Math.min(Math.max(Theme.px(260), content.implicitHeight + 2 * padding),
                     (QQC.Overlay.overlay ? QQC.Overlay.overlay.height : Theme.px(720)) - Theme.spXl)
    padding: Theme.inset
    closePolicy: root.sending ? QQC.Popup.NoAutoClose : QQC.Popup.CloseOnEscape
    background: ModalSurface {}
    PopupArrival { popup: root }

    property string taskId: ""
    property string account: ""
    property string address: ""
    property var form: ({})
    property alias batchActions: extraActions.data
    property bool batchVisible: false
    property var values: ({})
    property string error: ""
    property bool sending: false
    readonly property var choices: root.form.choices || []
    readonly property var selected: root.choices[which.currentIndex] || ({})

    function ask(taskId, address, form) {
        root.taskId = taskId;
        root.address = address;
        root.form = form;
        root.values = ({});
        root.sending = false;
        root.error = "";
        which.currentIndex = root.choices.length === 1 ? 0 : -1;
        root.open();
    }
    onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
        function onMrRevisionChanged() {
            if (root.visible && root.sending && AppController.trackerStatusKey(root.taskId) !== root.address)
                root.close();
        }
        function onJiraTransitionFinished(taskId, address, error) {
            if (taskId !== root.taskId || address !== root.address) return;
            root.sending = false;
            root.error = error;
            if (!error) root.close();
        }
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
        id: content
        spacing: Theme.spMd
        Caption {
            objectName: "jira-workflow-source"
            text: [root.account, root.form.url].filter(Boolean).join("\n")
        }
        Caption { font.weight: Theme.fwTitle; color: Theme.text; text: String(root.form.title || "") }
        Caption { text: String(root.form.from || "") + " → " + String(root.selected.status || I18n.t("transition.choose")) }
        AppComboBox {
            id: which
            objectName: "jira-workflow-transition"
            Layout.fillWidth: true
            enabled: !root.sending
            model: root.choices.map(c => c.label + " · " + c.status + " · " + c.id)
            displayText: currentIndex < 0 ? I18n.t("transition.choose") : currentText
            onActivated: root.values = ({})
        }
        QQC.ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: details.implicitHeight
            visible: details.fields.length > 0
            contentWidth: availableWidth
            clip: true
            TrackerFormFields {
                id: details
                width: scroll.availableWidth
                enabled: !root.sending
                fields: root.selected.fields || []
                taskId: root.taskId
                address: root.address
                issue: String(root.form.issue || "")
                values: root.values
                server: !!root.form.server
                onEdited: next => root.values = next
            }
        }
        Caption {
            visible: !!root.error || root.sending
            text: root.sending ? I18n.t("ticketForm.wait") : root.error
            color: root.sending ? Theme.textMuted : Theme.warning
        }
        ColumnLayout {
            id: extraActions
            Layout.fillWidth: true
            visible: root.batchVisible
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                enabled: !root.sending
                onClicked: root.close()
            }
            PillButton {
                text: I18n.t("transition.submit")
                objectName: "jira-workflow-send"
                enabled: !root.sending && !!root.selected.id && details.complete
                primary: true
                onClicked: {
                    root.sending = true;
                    AppController.submitJiraTransition(root.taskId, root.address, root.selected.id, root.values);
                }
            }
        }
    }
}
