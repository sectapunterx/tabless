pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// A comment being written for the ticket (APP-241). Saved here as it is
// typed. Sending is a separate, explicit action gated by tracker permission.
ColumnLayout {
    id: root
    objectName: "task-doc-draft"

    property string taskId: ""
    property int rev: 0
    property string trackerName: ""
    property string ticketKey: ""
    property bool sending: false
    property bool confirming: false
    property string lastError: ""
    readonly property bool writable: root.rev >= 0 && !!AppController.appSettings.integrations
        && root.taskId.length > 0 && AppController.canPostTicketComment(root.taskId)
    onWritableChanged: confirming = false

    readonly property string _stored: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskCommentDraft(root.taskId) : ""
    property bool _open: false
    readonly property bool _shown: root._open || root._stored.length > 0

    spacing: Theme.spXs

    function flush() {
        saveTimer.stop();
        if (field.text !== root._stored) AppController.setTaskCommentDraft(root.taskId, field.text);
    }
    onTaskIdChanged: {
        saveTimer.stop();
        root.sending = AppController.postingTicketComment(root.taskId);
        root.lastError = "";
        root.confirming = false;
        root._open = false;
        field.text = root._stored;
    }
    function askToSend() {
        if (!root.writable || root.sending || !field.text.trim()) return;
        root.flush();
        root.confirming = true;
        root.lastError = "";
        confirmButton.forceActiveFocus();
    }
    Connections {
        target: AppController
        function onTicketCommentPosted(id, sent, message) {
            if (id !== root.taskId) return;
            root.sending = false;
            root.lastError = sent ? "" : message;
            if (sent) {
                field.text = AppController.taskCommentDraft(id);
                root._open = field.text.length > 0;
            }
        }
    }
    on_StoredChanged: if (!field.activeFocus && field.text !== root._stored) field.text = root._stored

    Text {
        objectName: "task-doc-draft-start"
        visible: !root._shown
        textFormat: Text.PlainText
        text: "+ " + I18n.t("local.draft.start")
        color: startCA.hovered ? Theme.text : Theme.textDim
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        ClickArea {
            id: startCA
            label: parent.text
            onActivated: { root._open = true; field.forceActiveFocus(); }
        }
    }

    RowLayout {
        visible: root._shown
        Layout.fillWidth: true
        spacing: Theme.spMd
        Text {
            textFormat: Text.PlainText
            text: I18n.t("local.draft.title")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t(root.writable ? "local.draft.manual" : "local.draft.never").arg(root.trackerName)
            elide: Text.ElideRight
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
    }
    QQC.TextArea {
        id: field
        readOnly: root.sending
        Keys.onPressed: (event) => {
            if (root.writable && (event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                event.accepted = true;
                if (!event.isAutoRepeat) root.askToSend();
                return;
            }
            DesktopKeys.atEdge(field, event);
        }
        QQC.ContextMenu.menu: TextEditMenu { editor: field }
        objectName: "task-doc-draft-field"
        visible: root._shown
        Layout.fillWidth: true
        Layout.minimumHeight: Theme.chipH * 2
        wrapMode: TextEdit.Wrap
        textFormat: TextEdit.PlainText
        selectByMouse: true
        placeholderText: I18n.t("local.draft.ph")
        placeholderTextColor: Theme.textDim
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        background: Rectangle {
            radius: Theme.radiusMd
            color: Theme.panel2
            border.width: 1
            border.color: field.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
        }
        onTextChanged: {
            root.confirming = false;
            if (field.activeFocus && !root.sending) saveTimer.restart();
        }
        onActiveFocusChanged: if (!activeFocus) root.flush()
        Keys.onEscapePressed: { root.flush(); field.focus = false; }
    }
    Timer { id: saveTimer; interval: 400; onTriggered: root.flush() }
    Connections {
        target: Qt.application
        function onAboutToQuit() { root.flush(); }
    }

    Text {
        visible: root._shown && (root.lastError.length > 0 || root.confirming)
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.lastError || I18n.t("local.draft.confirm").arg(root.trackerName).arg(root.ticketKey || root.taskId)
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    RowLayout {
        visible: root._shown
        spacing: Theme.spMd
        // Move Publish away from the first press so a double click cannot
        // inadvertently confirm a public comment.
        PillButton {
            visible: root.confirming
            text: I18n.t("common.cancel")
            onClicked: { root.confirming = false; field.forceActiveFocus(); }
        }
        PillButton {
            id: confirmButton
            objectName: "task-doc-draft-send"
            visible: root.writable || root.sending
            enabled: !root.sending && field.text.trim().length > 0
            text: I18n.t(root.sending ? "local.draft.sending" : root.confirming ? "local.draft.publish" : "local.draft.send")
            Keys.onEscapePressed: { root.confirming = false; field.forceActiveFocus(); }
            onClicked: {
                if (!root.confirming) { root.askToSend(); return; }
                root.confirming = false;
                root.sending = true;
                AppController.postTicketComment(root.taskId);
            }
        }
        PillButton {
            objectName: "task-doc-draft-copy"
            visible: !root.writable && !root.sending
            text: I18n.t("local.draft.copyOpen")
            enabled: field.text.trim().length > 0
            onClicked: {
                root.flush();
                const url = AppController.copyCommentDraft(root.taskId);
                if (url.length > 0) AppController.openExternalLink(url);
            }
        }
        PillButton {
            objectName: "task-doc-draft-clear"
            visible: !root.sending && !root.confirming
            text: I18n.t("local.draft.clear")
            enabled: field.text.length > 0
            onClicked: {
                saveTimer.stop();
                AppController.setTaskCommentDraft(root.taskId, field.text);
                AppController.clearTaskCommentDraft(root.taskId);
                field.text = "";
                root._open = false;
            }
        }
    }
}
