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
    property string providerId: ""
    property bool inactive: false
    property string ticketKey: ""
    property bool sending: false
    property bool confirming: false
    property var preview: ({})
    property string lastError: ""
    readonly property bool writable: root.rev >= 0 && !!AppController.appSettings.integrations
        && root.taskId.length > 0 && AppController.mrRevision >= 0 && AppController.pausedFeatures.length >= 0
        && AppController.canPostTicketComment(root.taskId)
    readonly property bool configurable: ["gitlab", "github", "jira"].indexOf(root.providerId) >= 0
    onWritableChanged: confirming = false

    readonly property var inputState: root.rev >= 0 && root.taskId.length > 0 ? AppController.taskInput(root.taskId, "comment") : ({})
    readonly property string _stored: String(root.inputState.value || "")
    property var _origin: ({})
    property bool _dirty: false
    property bool _loading: false
    property bool _open: false
    readonly property bool _shown: root._open || root._dirty || root._stored.length > 0 || !!root.inputState.conflict

    spacing: Theme.spXs

    function load(current: var) {
        root._loading = true;
        root._dirty = false;
        root._origin = current;
        const text = String(current.value || "");
        if (field.text !== text) field.text = text;
        root._loading = false;
    }
    function flush(): bool {
        saveTimer.stop();
        if (!root.taskId || root.sending) return false;
        if (!root._dirty) {
            if (field.text !== root._stored) root.load(root.inputState);
            return !root.inputState.conflict;
        }
        const ok = AppController.saveTaskInput(root.taskId, root._origin, field.text);
        root.load(AppController.taskInput(root.taskId, "comment"));
        return ok && !root._origin.conflict;
    }
    onTaskIdChanged: {
        saveTimer.stop();
        root.sending = AppController.postingTicketComment(root.taskId);
        root.lastError = "";
        root.preview = ({});
        root.confirming = false;
        root._open = false;
        root.load(AppController.taskInput(root.taskId, "comment"));
    }
    function askToSend() {
        if (!root.writable || root.sending || !field.text.trim() || !root.flush()) return;
        root.preview = AppController.ticketCommentPreview(root.taskId);
        if (!root.preview.key || root.preview.body !== field.text) {
            root.lastError = I18n.t("local.draft.changed");
            root.confirming = false;
            return;
        }
        root.confirming = true;
        root.lastError = "";
        confirmButton.forceActiveFocus();
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root.confirming = false;
            root.preview = ({});
            root.sending = AppController.postingTicketComment(root.taskId);
        }
        function onAboutToChangeActiveNote() { if (saveTimer.running) root.flush(); }
        function onTicketCommentPosted(id, sent, message) {
            if (id !== root.taskId) return;
            root.sending = false;
            root.lastError = sent ? "" : message;
            if (sent) {
                root.load(AppController.taskInput(id, "comment"));
                root._open = field.text.length > 0;
            }
        }
    }
    // Focus does not imply a local edit. A pull or an undo under the
    // cursor must never be written back with a stale value on blur.
    onInputStateChanged: {
        if (!root._dirty && root.inputState.taskId === root.taskId) root.load(root.inputState);
        if (root.inputState.conflict) root.confirming = false;
    }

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
            if (root._loading || root.sending) return;
            root._dirty = field.text !== String(root._origin.value || "");
            if (root._dirty) saveTimer.restart();
            else saveTimer.stop();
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
        text: root.lastError || [I18n.t("local.draft.confirm").arg(root.trackerName).arg(root.ticketKey || root.taskId),
            [root.preview.profile, root.preview.account, root.preview.url, root.preview.head].filter(Boolean).join(" · ")].join("\n")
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
            enabled: !root.sending && !root.inputState.conflict && field.text.trim().length > 0
            text: I18n.t(root.sending ? "local.draft.sending" : root.confirming ? "local.draft.publish" : "local.draft.send")
            Keys.onEscapePressed: { root.confirming = false; field.forceActiveFocus(); }
            onClicked: {
                if (!root.confirming) { root.askToSend(); return; }
                root.confirming = false;
                root.sending = true;
                AppController.postTicketComment(root.taskId, root.preview);
            }
        }
        PillButton {
            objectName: "task-doc-draft-settings"
            visible: root.configurable && !root.writable && !root.sending
            text: I18n.t(root.inactive ? "trackerAccount.select" : "local.draft.settings")
            onClicked: {
                root.flush();
                AppController.trackerSettingsRequested(root.providerId, (root.inactive ? "int-connection-" : "int-write-comments-") + root.providerId);
            }
        }
        PillButton {
            objectName: "task-doc-draft-copy"
            visible: !root.configurable && !root.writable && !root.sending
            text: I18n.t("local.draft.copyOpen")
            enabled: !root.inputState.conflict && field.text.trim().length > 0
            onClicked: {
                if (!root.flush()) return;
                const url = AppController.copyCommentDraft(root.taskId);
                if (url.length > 0) AppController.openExternalLink(url);
            }
        }
        PillButton {
            objectName: "task-doc-draft-clear"
            visible: !root.sending && !root.confirming
            text: I18n.t("local.draft.clear")
            enabled: !root.inputState.conflict && field.text.length > 0
            onClicked: {
                if (!root.flush()) return;
                AppController.clearTaskCommentDraft(root.taskId);
                root.load(AppController.taskInput(root.taskId, "comment"));
                root._open = false;
            }
        }
    }
}
