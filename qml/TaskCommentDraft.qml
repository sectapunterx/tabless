pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Saving an answer locally is independent of permission to post it.
ColumnLayout {
    id: root
    objectName: "task-doc-draft"

    property var api: AppController
    property string taskId: ""
    property int rev: 0
    property string trackerName: ""
    property string providerId: ""
    property var account: ({})
    readonly property bool inactive: root.account.active === false
    property bool review: false
    property bool gone: false
    property bool outsideFilter: false
    property bool closedReview: false
    readonly property bool unavailable: root.gone || root.outsideFilter || root.closedReview
    property string ticketKey: ""
    // The full-size ticket can host this action beside the comments heading.
    property Item entryHost: null
    property bool sending: false
    property var preview: ({})
    property string lastError: ""
    readonly property alias editor: field
    property SmallDialog _confirmation: null
    readonly property bool confirming: !!root._confirmation && root._confirmation.visible
    readonly property bool writable: !!root.api && root.rev >= 0 && !!root.api.appSettings.integrations
        && root.taskId.length > 0 && root.api.mrRevision >= 0 && root.api.pausedFeatures.length >= 0
        && !root.inactive && !root.unavailable && root.api.canPostTicketComment(root.taskId)
    readonly property bool configurable: (AppController.providerBadges[root.providerId] || {}).writesComments === true
    readonly property var _config: root.api ? (root.api.appSettings.integrations || {})[root.providerId] || ({}) : ({})
    readonly property string _connectionRow: root.api && root.providerId && root.configurable && !root.writable
        ? IntegrationActivity.sourceRow(root.api, root.providerId, root.account) : ""
    readonly property var _pause: root.api && root.taskId && root.configurable && !root.writable
        && !root.unavailable && !root.inactive && !root._connectionRow
        ? IntegrationActivity.postingPause(root.api, root.providerId, root.review) : null
    // A grant cannot turn a saved copy into the original or reopen a review.
    readonly property string _settingsRow: {
        if (!root.configurable || !root.api || root.writable || root.sending || root.account.missing || root.unavailable) return "";
        if (root._connectionRow) return root._connectionRow;
        if (root._pause) return "int-card-" + root.providerId;
        return root._config.writeComments === true ? "" : "int-write-comments-" + root.providerId;
    }
    readonly property bool _canSetPosting: root._settingsRow.startsWith("int-write-")
    readonly property string _accessMessage: {
        if (!root.configurable) return I18n.t("local.draft.unsupported").arg(root.trackerName);
        if (root.closedReview) return I18n.t("local.draft.closedReview");
        if (root.account.missing) return I18n.t(root.account.noSource ? "local.draft.noSource" : "local.draft.copy").arg(root.trackerName);
        if (root.gone) return I18n.t("taskcard.gone.tip");
        if (root.outsideFilter) return I18n.t("local.draft.outsideFilter").arg(root.trackerName);
        if (root._connectionRow) return IntegrationActivity.connectionReason(root._connectionRow, root.trackerName)
            + " " + I18n.t("local.draft.stays");
        if (root._pause) return IntegrationActivity.postingPauseText(root._pause, root.trackerName);
        if (root._canSetPosting) return I18n.t("local.draft.never").arg(root.trackerName).arg(I18n.t("settings.trk.writeComments"));
        return I18n.t("local.draft.unavailable").arg(root.trackerName);
    }
    readonly property var inputState: root.api && root.rev >= 0 && root.taskId.length > 0 && root.api.mrRevision >= 0
        ? root.api.taskInput(root.taskId, "comment") : ({})
    readonly property string _stored: String(root.inputState.value || "")
    property string _owner: ""
    property var _origin: ({})
    property bool _dirty: false
    property bool _loading: false
    property bool _open: false
    readonly property bool _shown: root._open || root._dirty || root._stored.length > 0 || !!root.inputState.conflict || root.sending

    spacing: Theme.spMd

    function continueDraft() {
        if (!root._shown && !startCA.visible) return;
        root._open = true;
        field.forceActiveFocus(Qt.TabFocusReason);
        field.cursorPosition = field.length;
    }
    function load(current: var) {
        root._loading = true;
        root._dirty = false;
        root._origin = current;
        const text = String(current.value || "");
        if (field.text !== text) field.text = text;
        root._loading = false;
    }
    function flush(): bool {
        if (!root.api || !root.taskId || root.sending || root._owner !== root.api.activeProfileId) return false;
        // A task switch or quit can arrive before an IME delivers its final text.
        if (field.activeFocus && field.inputMethodComposing) InputMethod.commit();
        saveTimer.stop();
        if (!root._dirty) {
            const fresh = root.api.taskInput(root.taskId, "comment");
            // A clear, copy or submit click belongs to the text on screen.
            if (field.text !== String(fresh.value || "") || fresh.address !== root._origin.address
                || fresh.owner !== root._origin.owner || fresh.kind !== root._origin.kind) {
                root.load(fresh);
                root.lastError = I18n.t("local.draft.changed");
                return false;
            }
            return !fresh.conflict;
        }
        const ok = root.api.saveTaskInput(root.taskId, root._origin, field.text);
        const current = root.api.taskInput(root.taskId, "comment");
        if (!ok && !current.conflict && current.owner === root._origin.owner) {
            root.lastError = I18n.t("local.input.changed");
            return false;
        }
        root.load(current);
        return ok && !current.conflict;
    }
    function bindTask() {
        if (field.activeFocus && field.inputMethodComposing) InputMethod.commit();
        saveTimer.stop();
        if (root._dirty && root._origin.taskId && root._owner === root.api.activeProfileId)
            root.api.saveTaskInput(root._origin.taskId, root._origin, field.text);
        root._owner = root.api.activeProfileId;
        root.sending = root.api.postingTicketComment(root.taskId);
        root.lastError = "";
        root.preview = ({});
        if (root.confirming) root._confirmation.close();
        root._open = false;
        root.load(root.api.taskInput(root.taskId, "comment"));
        // A popup can return focus to the previous task's editor on close.
        // Never let the next keystroke start a reply on another ticket.
        field.focus = false;
    }
    onTaskIdChanged: root.bindTask()
    onVisibleChanged: if (!visible && root.confirming) root._confirmation.close()
    onWritableChanged: if (!writable && root.confirming) root.changed()
    function changed() {
        root.lastError = I18n.t("local.draft.changed");
        root._confirmation.close();
    }
    function matches() {
        if (!root.writable || root.sending || root.inputState.conflict || !root.preview.key
            || root._owner !== root.api.activeProfileId || root.preview.body !== field.text) return false;
        const now = root.api.ticketCommentPreview(root.taskId);
        return ["key", "body", "profile", "account", "url", "head"].every(k => now[k] === root.preview[k]);
    }
    function askToSend() {
        if (!root.writable || root.sending || root._confirmation || !field.text.trim()
            || field.inputMethodComposing || !root.flush()) return;
        root.preview = root.api.ticketCommentPreview(root.taskId);
        if (!root.matches()) {
            root.lastError = I18n.t("local.draft.changed");
            return;
        }
        root.lastError = "";
        root._confirmation = confirmComponent.createObject(root, {
            task: root.taskId, profile: root._owner
        }) as SmallDialog;
        if (root._confirmation) root._confirmation.open();
    }
    function publish() {
        if (!root._confirmation || !root._confirmation.opened) return;
        if (!root.matches()) { root.changed(); return; }
        const reviewed = root.preview;
        root.sending = true;
        root._confirmation.close();
        root.api.postTicketComment(root.taskId, reviewed);
    }
    // Clearing the last text can unload the action row immediately. Keep
    // focus restoration here, on the editor that survives that change.
    function clearDraft() {
        if (!root.flush()) return;
        root.api.clearTaskCommentDraft(root.taskId);
        root.load(root.api.taskInput(root.taskId, "comment"));
        root._open = false;
        root.lastError = "";
        if (startCA.visible) startCA.forceActiveFocus(Qt.TabFocusReason);
    }
    Connections {
        target: root.api
        function onActiveProfileChanged() { root.bindTask(); }
        function onAboutToChangeActiveNote() { if (root._dirty || field.inputMethodComposing) root.flush(); }
        function onTicketCommentPosted(id, sent, message) {
            if (id !== root.taskId || !root.sending || root._owner !== root.api.activeProfileId) return;
            root.sending = false;
            root.lastError = sent ? "" : message;
            if (sent) {
                root.load(root.api.taskInput(id, "comment"));
                root._open = field.text.length > 0;
            } else root._open = true;
        }
    }

    // A pull or an undo under the cursor must never be written back with a
    // stale value on blur. The document's InputChoice owns conflict recovery.
    onInputStateChanged: {
        if (root.confirming && !root.matches()) root.changed();
        if (!root._dirty && !field.inputMethodComposing && root.inputState.taskId === root.taskId)
            root.load(root.inputState);
    }
    PillButton {
        id: startCA
        parent: root.entryHost || root
        objectName: "task-doc-draft-start"
        visible: root.visible && !root._shown && (root.configurable || root.writable)
        Layout.maximumWidth: root.entryHost ? root.width * 0.48 : root.width
        text: I18n.t(root.writable ? "local.draft.start" : "local.draft.writeLocal")
        small: true
        onClicked: root.continueDraft()
    }

    Loader {
        id: access
        active: !!root.taskId && (root.configurable || root._shown)
        visible: active && !root.writable && !root.sending
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        sourceComponent: WriteAccessHint {
            objectName: "task-doc-comment-access"
            message: root._accessMessage
            actionName: "task-doc-draft-settings"
            actionText: !root._settingsRow ? "" : root._canSetPosting ? I18n.t("local.draft.settings")
                : IntegrationActivity.connectionAction(root._settingsRow)
            actionEnabled: !root.inputState.conflict
            onConfigure: {
                if (!root.flush() || !root._settingsRow) return;
                root.api.trackerSettingsRequested(root.providerId, root._settingsRow);
            }
        }
    }
    GridLayout {
        visible: root._shown && !access.visible
        Layout.fillWidth: true
        columns: root.width >= Theme.px(450) ? 2 : 1
        columnSpacing: Theme.spMd
        rowSpacing: Theme.sp2xs
        Text {
            textFormat: Text.PlainText
            text: I18n.t("local.draft.title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("local.draft.manual").arg(root.trackerName)
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
    }
    QQC.TextArea {
        id: field
        objectName: "task-doc-draft-field"
        readOnly: root.sending || (!root.configurable && !root.writable) || !!root.inputState.conflict
        Accessible.name: I18n.t("local.draft.title")
        Accessible.description: access.visible ? root._accessMessage : ""
        visible: root._shown
        Layout.fillWidth: true
        Layout.minimumHeight: Theme.chipH * 3
        padding: Theme.spXl
        wrapMode: TextEdit.Wrap
        textFormat: TextEdit.PlainText
        selectByMouse: true
        placeholderText: I18n.t(access.visible ? "review.draft" : "local.draft.ph")
        placeholderTextColor: Theme.textDim
        color: Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        background: FieldFrame {}
        QQC.ContextMenu.menu: TextEditMenu { editor: field }
        Keys.onShortcutOverride: event => { if (event.key === Qt.Key_Escape) event.accepted = true; }
        Keys.onPressed: event => {
            if (field.inputMethodComposing) return;
            if (root.writable && (event.modifiers & Qt.ControlModifier)
                && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                event.accepted = true;
                if (!event.isAutoRepeat) root.askToSend();
                return;
            }
            if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
                && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                const forward = event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier);
                field.nextItemInFocusChain(forward).forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
                event.accepted = true;
                return;
            }
            DesktopKeys.atEdge(field, event);
        }
        onTextChanged: {
            if (root._loading || root.sending) return;
            if (root.confirming) root.changed();
            else root.lastError = "";
            root._dirty = field.text !== String(root._origin.value || "");
            if (root._dirty) saveTimer.restart();
            else saveTimer.stop();
        }
        onInputMethodComposingChanged: if (!inputMethodComposing && root._dirty) saveTimer.restart()
        onActiveFocusChanged: if (!activeFocus) root.flush()
        Keys.onEscapePressed: event => {
            if (field.inputMethodComposing) { event.accepted = false; return; }
            if (event.isAutoRepeat) return;
            root.flush();
            if (!field.text && !root.inputState.conflict) root._open = false;
            const hint = access.item as WriteAccessHint;
            const actions = tools.item as DraftActions;
            if (startCA.visible) startCA.forceActiveFocus(Qt.TabFocusReason);
            else if (hint && hint.button.visible && hint.button.enabled) hint.button.forceActiveFocus(Qt.TabFocusReason);
            else if (actions && actions.sendButton.visible && actions.sendButton.enabled)
                actions.sendButton.forceActiveFocus(Qt.TabFocusReason);
            else field.focus = false;
        }
    }
    Timer { id: saveTimer; interval: 400; onTriggered: if (!field.inputMethodComposing) root.flush() }
    Connections {
        target: Qt.application
        function onAboutToQuit() { root.flush(); }
    }

    Text {
        objectName: "task-doc-draft-error"
        visible: root._shown && !!root.lastError
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: root.lastError
        color: Theme.warning
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    // The editor itself also owns pending input and the return caret.
    // The action row only needs to exist while a draft is showing.
    Loader {
        id: tools
        active: root._shown
        visible: active
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        sourceComponent: DraftActions {}
    }
    component DraftActions: Flow {
        readonly property alias sendButton: send
        spacing: Theme.spMd
        PillButton {
            id: send
            objectName: "task-doc-draft-send"
            visible: root.writable || root.sending
            enabled: !root.sending && !root.inputState.conflict && !!field.text.trim()
            width: Math.min(implicitWidth, root.width)
            primary: true
            text: I18n.t(root.sending ? "local.draft.sending" : "local.draft.send")
            readonly property string sendKeys: Qt.platform.os === "osx" ? "⌘↵" : "Ctrl+Enter"
            keyHint: !root.sending && root.width >= Theme.px(405) ? sendKeys : ""
            actionHint: text + "  " + sendKeys
            onClicked: root.askToSend()
        }
        // Keep drafts from a provider that no longer supports publishing.
        // This is a local copy, never a request to the tracker.
        PillButton {
            objectName: "task-doc-draft-copy"
            width: Math.min(implicitWidth, root.width)
            visible: !root.configurable && !root.writable && !root.sending
            text: I18n.t("local.draft.copy")
            enabled: !root.inputState.conflict && !!field.text.trim()
            onClicked: if (root.flush()) root.api.copyCommentDraft(root.taskId)
        }
        PillButton {
            objectName: "task-doc-draft-clear"
            width: Math.min(implicitWidth, root.width)
            visible: !root.sending && !!field.text
            text: I18n.t("local.draft.clear")
            enabled: !root.inputState.conflict
            onClicked: root.clearDraft()
        }
    }

    Component {
        id: confirmComponent
        SmallDialog {
            id: confirmation
            required property string task
            required property string profile
            objectName: "task-doc-draft-confirm"
            preferredWidth: Theme.px(612)
            eyebrow: [root.preview.profile, root.preview.account, root.preview.url, root.preview.head].filter(Boolean).join(" · ")
            title: I18n.t("local.draft.confirmTitle").arg(root.trackerName).arg(root.ticketKey || root.taskId)
            fact: I18n.t("local.draft.audience") + "\n\n" + String(root.preview.body || "")
            factColor: Theme.textMuted
            onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
            onAccepted: confirmation.close()
            onClosed: {
                root._confirmation = null;
                root.preview = ({});
                if (task === root.taskId && profile === root._owner && root.visible && !root.sending
                        && field.visible && field.enabled)
                    field.forceActiveFocus(Qt.TabFocusReason);
                else if (field.activeFocus && (task !== root.taskId || profile !== root._owner))
                    field.focus = false;
                confirmation.destroy();
            }
            buttons: [
                PillButton {
                    id: cancel
                    text: I18n.t("common.cancel")
                    onClicked: confirmation.close()
                },
                PillButton {
                    objectName: "task-doc-draft-publish"
                    primary: true
                    text: I18n.t("local.draft.publish")
                    enabled: confirmation.opened && root.writable && !root.sending && !root.inputState.conflict
                    onClicked: root.publish()
                }
            ]
        }
    }
}
