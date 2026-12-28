pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "ArmGuard.js" as ArmGuard

// Only explicit opening reads posts. The local question is never copied to
// this editor. An unsent draft stays in memory under its own conversation.
Dialog {
    id: root
    objectName: "mattermost-conversation"
    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    Overlay.modal: ModalScrim {}
    width: Theme.popupWidth(680, Overlay.overlay)
    height: Math.min(Theme.px(680), Math.max(Theme.px(200), (parent ? parent.height : 720) - 2 * Theme.spLg))
    padding: Theme.inset
    closePolicy: root.sending ? Popup.NoAutoClose : Popup.CloseOnEscape
    background: ModalSurface {}

    property var target: ({})
    property string thread: ""
    property string account: ""
    property string before: ""
    property string action: ""
    property string replyCode: ""
    property bool ready: false
    property bool pinned: false
    property bool confirm: false
    property double reviewedAt: 0
    onConfirmChanged: reviewedAt = confirm ? Date.now() : 0
    property var posts: []
    property var drafts: ({})
    property string returnPost: ""
    readonly property bool busy: root.action !== ""
    readonly property bool sending: root.action === "direct" || root.action === "send"
    readonly property bool direct: root.target.type === "D"
    readonly property bool create: root.direct && !root.target.channel
    readonly property bool replyable: !root.create && (root.direct || !!root.thread)
    // Two local questions can address the same account and channel.
    readonly property string draftKey: JSON.stringify([root.target.personId, root.target.id, root.thread])
    readonly property string destination: root.direct ? "@" + (root.target.login || "")
        : (root.target.type === "G" ? I18n.t("chat.group") + " " : "#") + (root.target.name || "")
    readonly property string audience: root.destination + (root.thread ? " · " + I18n.t("chat.thread") + " " + root.thread.slice(0, 7) : "")

    function saveDraft() {
        if (!root.target.id) return;
        if (composer.text.length) root.drafts[root.draftKey] = composer.text;
        else delete root.drafts[root.draftKey];
    }
    function showFor(target, thread) {
        if (root.busy || !target.id) return;
        if (root.visible) root.saveDraft();
        root.target = Object.assign({}, target);
        root.returnPost = "";
        root.account = "";
        root.open();
        root.chooseThread(thread || "");
    }
    function openThread(post) {
        if (root.busy || root.thread || !root.ready || !post || !post.root) return;
        root.returnPost = post.id;
        root.saveDraft();
        root.chooseThread(post.root);
        list.forceActiveFocus();
    }
    function backToChannel() {
        if (root.busy || !root.thread) return;
        root.saveDraft();
        root.chooseThread("");
        list.forceActiveFocus();
    }
    function showPost(index) {
        list.currentIndex = index;
        Qt.callLater(() => {
            if (root.visible && list.currentIndex === index && index >= 0)
                list.positionViewAtIndex(index, ListView.Contain);
        });
    }
    function chooseThread(thread) {
        if (root.busy) return;
        root.posts = [];
        root.thread = thread;
        root.before = "";
        root.replyCode = "";
        root.ready = false;
        root.confirm = false;
        root.pinned = (root.target.pins || []).indexOf(thread) >= 0;
        permission.checked = false;
        composer.text = root.drafts[root.draftKey] || "";
        if (!root.create && !root.target.reason) root.request("read");
        else if (root.target.reason) root.replyCode = root.target.reason;
    }
    function request(action) {
        if (root.busy || !root.target.id) return;
        if (action === "send" || action === "direct") {
            if (!permission.checked || !root.confirm || ArmGuard.tooSoon(root.reviewedAt)) return;
            if (action === "send" && (!root.ready || !root.replyable || !composer.text.trim())) return;
        } else {
            permission.checked = false;
        }
        root.action = action;
        root.replyCode = "";
        root.confirm = false;
        AppController.requestMattermost(root.target.personId, root.target.id, action === "older" ? "read" : action, {
            root: root.thread, consent: permission.checked, before: action === "older" ? root.before : "",
            message: action === "send" ? composer.text : ""
        });
    }
    function stage() {
        if (root.busy || (!root.create && (!root.ready || !root.replyable || !composer.text.trim()))) return;
        if (!permission.checked) {
            root.replyCode = "permission";
            permission.forceActiveFocus();
            return;
        }
        if (!root.confirm) root.confirm = true;
        else root.request(root.create ? "direct" : "send");
    }
    function togglePin() {
        if (!AppController.pinMattermostThread(root.target.personId, root.target.id, root.thread, !root.pinned)) return;
        root.pinned = !root.pinned;
        const updated = AppController.mattermostTargets(root.target.personId).find(t => t.id === root.target.id);
        if (updated) root.target = updated;
    }
    function received(id, reply) {
        if (!root.busy || root.target.id !== id) return;
        const action = root.action;
        root.action = "";
        root.confirm = false;
        root.replyCode = reply.code || "invalid";
        if (reply.account) root.account = reply.account;
        if (reply.code === "read") {
            root.ready = true;
            const incoming = reply.posts || [];
            root.before = reply.before || "";
            if (action === "older") {
                const seen = new Set(root.posts.map(p => p.id));
                const earlier = incoming.filter(p => !seen.has(p.id));
                if (!earlier.length) root.before = "";
                root.posts = earlier.concat(root.posts);
                root.showPost(Math.max(0, earlier.length - 1));
            } else {
                const current = root.posts[list.currentIndex];
                const selected = !root.thread && root.returnPost ? root.returnPost : current ? current.id : "";
                root.posts = incoming;
                const index = incoming.findIndex(post => post.id === selected);
                root.showPost(index >= 0 ? index : root.thread && incoming.length ? 0 : incoming.length - 1);
                if (!root.thread) root.returnPost = "";
            }
        } else if (reply.code === "sent") {
            root.posts = root.posts.concat([reply.post]);
            composer.clear();
            root.saveDraft();
            permission.checked = false;
            root.showPost(root.posts.length - 1);
        } else if (reply.code === "opened") {
            permission.checked = false;
            const item = AppController.mattermostTargets(root.target.personId).find(t =>
                t.channel === reply.channel && t.owner === root.target.owner && t.peer === root.target.peer && t.host === root.target.host);
            if (item) { root.target = item; root.chooseThread(""); }
            else root.replyCode = "refresh";
        } else {
            root.saveDraft();
            root.ready = false;
            permission.checked = false;
            if (["auth", "changed", "denied", "gone", "offline"].indexOf(root.replyCode) >= 0) root.posts = [];
        }
    }
    onOpened: {
        if (!root.create) list.forceActiveFocus();
        else if (permission.visible) permission.forceActiveFocus();
    }
    onClosed: {
        root.saveDraft();
        root.action = "";
        root.ready = false;
        root.confirm = false;
        AppController.closeMattermost();
        root.posts = [];
        root.returnPost = "";
        root.target = ({});
        root.thread = "";
        root.account = "";
        composer.clear();
        permission.checked = false;
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
        function onMattermostFinished(id, reply) { root.received(id, reply); }
    }

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Left && event.modifiers === Qt.AltModifier && root.thread) {
                event.accepted = true;
                if (!event.isAutoRepeat) root.backToChannel();
            } else if (event.key === Qt.Key_F5 && !event.modifiers && !root.create && !root.target.reason) {
                event.accepted = true;
                if (!event.isAutoRepeat && !root.busy) root.request("read");
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: "Mattermost · " + root.audience
                font.pixelSize: Theme.typeStep(2)
                font.weight: Theme.fwHeading
                color: Theme.text
                elide: Text.ElideRight
            }
            PillButton {
                text: I18n.t("chat.close")
                enabled: !root.sending
                onClicked: root.close()
            }
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: (root.target.host || "") + (root.account ? " · @" + root.account
                : root.target.owner ? " · " + I18n.t("chat.account").arg(root.target.owner) : "")
                + (root.target.team ? " · " + I18n.t("chat.team") + " " + root.target.team : "")
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
        }
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spXs
            visible: !root.create
            PillButton {
                small: true
                visible: !!root.thread
                text: I18n.t("chat.back")
                keyHint: "Alt+←"
                enabled: !root.busy
                onClicked: root.backToChannel()
            }
            PillButton {
                small: true
                text: I18n.t("chat.reload")
                keyHint: "F5"
                enabled: !root.busy
                objectName: "mattermost-reload"
                onClicked: root.request("read")
            }
            PillButton {
                small: true
                visible: !!root.before
                text: I18n.t("chat.older")
                enabled: !root.busy
                onClicked: root.request("older")
            }
            PillButton {
                small: true
                visible: !!root.thread && (root.ready || root.pinned)
                text: I18n.t(root.pinned ? "chat.unpin" : "chat.pin")
                enabled: !root.busy
                onClicked: root.togglePin()
            }
        }
        ListView {
            id: list
            objectName: "mattermost-posts"
            visible: !root.create
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Theme.spLg
            model: root.posts
            activeFocusOnTab: true
            keyNavigationEnabled: true
            Accessible.role: Accessible.List
            Accessible.name: root.audience
            Keys.onPressed: event => {
                if (event.modifiers || (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return;
                event.accepted = true;
                if (event.isAutoRepeat || root.busy || !root.ready) return;
                if (root.thread && composer.visible) composer.forceActiveFocus();
                else root.openThread(root.posts[list.currentIndex]);
            }
            highlight: Rectangle {
                color: Theme.accentSoft
                radius: Theme.radiusSm
                visible: list.activeFocus
            }
            highlightMoveDuration: 0
            highlightResizeDuration: 0
            ScrollBar.vertical: ScrollBar {}
            delegate: ColumnLayout {
                id: message
                required property var modelData
                width: Math.max(1, list.width - Theme.spMd)
                spacing: Theme.spXs
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsXs
                        text: message.modelData.author + " · " + I18n.fmtDateTime(message.modelData.date, "dayMonthYear")
                        elide: Text.ElideRight
                    }
                    PillButton {
                        small: true
                        visible: !root.thread
                        enabled: root.ready && !root.busy
                        text: I18n.t("chat.thread")
                        onClicked: root.openThread(message.modelData)
                    }
                }
                TextEdit {
                    Layout.fillWidth: true
                    readOnly: true
                    selectByMouse: true
                    textFormat: TextEdit.PlainText
                    text: message.modelData.message
                    color: Theme.text
                    wrapMode: TextEdit.Wrap
                    font.pixelSize: Theme.fsMd
                }
                Text {
                    visible: message.modelData.attachments > 0
                    textFormat: Text.PlainText
                    text: I18n.t("chat.files").arg(message.modelData.attachments)
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsXs
                }
            }
        }
        Item { Layout.fillHeight: true; visible: root.create }
        Text {
            objectName: "mattermost-status"
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root.replyCode === "sent" ? Theme.accent : root.replyCode && root.replyCode !== "read" ? Theme.warning : Theme.textMuted
            font.pixelSize: Theme.fsSm
            text: root.busy ? I18n.t(root.sending ? "chat.sending" : "chat.reading")
                : root.replyCode && root.replyCode !== "read" ? I18n.t("chat." + root.replyCode)
                : root.create ? I18n.t("chat.new")
                : !root.posts.length ? I18n.t("chat.empty")
                : !root.replyable ? I18n.t("chat.choose") : ""
            visible: !!text
        }
        ScrollView {
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.px(86)
            visible: root.replyable && (root.ready || composer.text.length > 0)
            TextArea {
                id: composer
                objectName: "mattermost-composer"
                textFormat: TextEdit.PlainText
                placeholderText: I18n.t("chat.placeholder")
                readOnly: root.sending
                wrapMode: TextEdit.Wrap
                color: Theme.text
                placeholderTextColor: Theme.textDim
                selectByMouse: true
                background: ModalSurface {}
                onTextChanged: {
                    if (text.length && root.replyCode === "sent") root.replyCode = "";
                    root.confirm = false;
                    permission.checked = false;
                }
                Keys.onPressed: event => {
                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                            && (event.modifiers & Qt.ControlModifier)) {
                        event.accepted = true;
                        if (!event.isAutoRepeat) root.stage();
                    }
                }
            }
        }
        CheckBox {
            id: permission
            objectName: "mattermost-permission"
            Layout.fillWidth: true
            visible: (root.create && !root.target.reason) || (root.replyable && root.ready)
            enabled: !root.busy
            text: I18n.t(root.create ? "chat.allowDirect" : root.direct ? "chat.allow" : "chat.allowChannel").arg(root.audience)
            onCheckedChanged: {
                root.confirm = false;
                if (checked && root.replyCode === "permission") root.replyCode = "";
            }
            Keys.onPressed: event => {
                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                        && (event.modifiers & Qt.ControlModifier)) {
                    event.accepted = true;
                    if (!event.isAutoRepeat) root.stage();
                }
            }
            contentItem: Text {
                leftPadding: (permission.indicator ? permission.indicator.width : Theme.px(18)) + Theme.spSm
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                text: permission.text
                color: Theme.text
                font.pixelSize: Theme.fsSm
                verticalAlignment: Text.AlignVCenter
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: permission.visible
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.confirm ? I18n.t("chat.confirm").arg(root.audience) : ""
                wrapMode: Text.Wrap
                color: Theme.warning
                font.pixelSize: Theme.fsSm
            }
            PillButton {
                objectName: "mattermost-send"
                text: I18n.t(root.create ? (root.confirm ? "chat.create" : "chat.openDirect")
                                         : (root.confirm ? "chat.send" : "chat.review"))
                primary: true
                enabled: !root.busy && permission.checked && (root.create || (root.ready && !!composer.text.trim()))
                onClicked: root.stage()
            }
        }
    }
}
