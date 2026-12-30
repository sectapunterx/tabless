pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "ArmGuard.js" as ArmGuard
import "PopupStack.js" as PopupStack

// Only explicit opening reads posts. The local question is never copied to
// this editor. An unsent draft stays in memory under its own conversation.
Dialog {
    id: root
    objectName: "mattermost-conversation"
    signal settingsRequested()
    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    Overlay.modal: ModalScrim {}
    readonly property bool compact: !!parent && (parent.width < Theme.px(860) || parent.height < Theme.px(630))
    width: Theme.popupWidth(Theme.px(root.compact ? 676 : 812), Overlay.overlay)
    height: Theme.popupHeight(Math.max(Theme.px(245),
                              Math.min(implicitHeight, Theme.px(root.compact ? 640 : 752))), Overlay.overlay)
    padding: root.compact ? Theme.spLg : Theme.inset
    closePolicy: Popup.NoAutoClose
    Overlay.onPressed: if (PopupStack.isTopmost(root, Overlay.overlay)
            && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.dismissTop()
    Shortcut {
        sequence: "Escape"
        autoRepeat: false
        enabled: root.opened && !composer.inputMethodComposing && !finder.hasKeys
                 && PopupStack.isTopmost(root, root.Overlay.overlay)
        onActivated: root.dismissTop()
    }
    function dismissTop() {
        if (root.sending) return;
        if (root.confirm) {
            permission.checked = false;
            root.confirm = false;
            if (composer.visible) {
                composer.forceActiveFocus();
                composer.cursorPosition = Math.min(composer.length, root.reviewPosition);
            }
            else permission.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        if (finder.visible) { finder.close(); return; }
        // A thread entered from this list has a place to return to. A
        // pinned thread opened from People goes straight back to People.
        if (root.thread && root.returnPost) { root.backToChannel(); return; }
        root.close();
    }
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
    property int reviewPosition: 0
    onConfirmChanged: reviewedAt = confirm ? Date.now() : 0
    property var posts: []
    property var drafts: ({})
    property string returnPost: ""
    // Keep the loaded channel pages only while visiting a thread. A fresh
    // channel read is still required before displaying them or sending.
    property var channelPlace: null
    readonly property bool busy: root.action !== ""
    readonly property bool sending: root.action === "direct" || root.action === "send"
    onSendingChanged: {
        // Qt moves the insertion point when the editor becomes writable.
        // A failed send must return to the exact place being edited.
        const position = composer.cursorPosition;
        composer.readOnly = root.sending;
        composer.cursorPosition = Math.min(position, composer.length);
    }
    readonly property bool direct: root.target.type === "D"
    readonly property bool create: root.direct && !root.target.channel
    readonly property bool replyable: !root.create && (root.direct || !!root.thread)
    // Two local questions can address the same account and channel.
    // Only session memory. A profile change can close the dialog after
    // activeProfileId has already changed, so retain the original address.
    property string _profile: ""
    property bool uncertain: false
    readonly property string draftKey: JSON.stringify([root._profile, root.target.personId, root.target.id,
        root.target.host, root.target.owner, root.target.peer, root.target.team, root.target.type,
        root.target.channel, root.thread])
    readonly property string destination: root.direct ? "@" + (root.target.login || "")
        : (root.target.type === "G" ? I18n.t("chat.group") + " " : "#") + (root.target.name || "")
    // A user can recognise a conversation by its opening words. Addressing
    // and draft ownership always keep the complete server thread ID.
    readonly property string threadSummary: {
        if (!root.thread) return "";
        const first = root.posts.find(post => post.id === root.thread);
        if (!first) return I18n.t("chat.thread");
        const words = String(first.message || "").trim().replace(/\s+/g, " ");
        if (!words) return [I18n.t("chat.thread"), first.author, I18n.fmtTime(first.date)].filter(Boolean).join(" · ");
        const points = Array.from(words.slice(0, 128));
        return I18n.t("chat.thread") + " · " + points.slice(0, 46).join("") + (points.length > 46 ? "…" : "");
    }
    readonly property string audience: [root.destination, root.threadSummary].filter(Boolean).join(" · ")

    readonly property string peerName: {
        if (!root.visible || root._profile !== AppController.activeProfileId || !root.target.personId) return "";
        const peer = AppController.personById(root.target.personId);
        return peer && peer.id && peer._profileId === root._profile ? peer.name || "" : "";
    }
    function dateLabel(date) {
        const today = AppController.today;
        return date && date.getTime && date.getDate() === today.getDate()
            && date.getMonth() === today.getMonth() && date.getFullYear() === today.getFullYear()
            ? I18n.fmtTime(date) : I18n.fmtDateTime(date, "dayMonthYear");
    }
    function authorName(handle) {
        if (root.account && handle === "@" + root.account) return I18n.t("chat.you");
        if (root.target.login && root.peerName && handle === "@" + root.target.login
                && root.peerName !== handle && root.peerName !== root.target.login)
            return root.peerName;
        return handle;
    }

    function saveDraft() {
        if (!root.target.id) return;
        if (composer.text.length) root.drafts[root.draftKey] = { text: composer.text, position: composer.cursorPosition,
            uncertain: root.uncertain || root.action === "send" };
        else delete root.drafts[root.draftKey];
    }
    function showFor(target, thread) {
        if (root.busy || !target || !target.id) return;
        if (target.profileId && target.profileId !== AppController.activeProfileId) {
            AppController.showToast(I18n.t("chat.changed"));
            return;
        }
        if (root.visible) root.saveDraft();
        root._profile = AppController.activeProfileId;
        root.target = Object.assign({}, target);
        root.returnPost = "";
        root.channelPlace = null;
        root.account = "";
        root.open();
        root.chooseThread(thread || "");
    }
    function openThread(post) {
        if (root.busy || root.thread || !root.ready || !post || !post.root) return;
        root.returnPost = post.id;
        const index = root.posts.findIndex(p => p.id === post.id);
        const item = index < 0 ? null : list.itemAtIndex(index);
        const offset = item && item.y < list.contentY + list.height && item.y + item.height > list.contentY
            ? item.y - list.contentY : null;
        root.channelPlace = { key: root.draftKey, account: root.account, posts: root.posts, before: root.before, offset };
        root.saveDraft();
        root.chooseThread(post.root);
        list.forceActiveFocus();
    }
    function backToChannel() {
        if (root.sending || !root.thread) return;
        if (root.confirm || finder.visible) { root.dismissTop(); return; }
        if (root.busy) {
            // Invalidate a slow read before starting a new one for the same
            // target. A pending write must always finish on its own.
            root.action = "";
            AppController.closeMattermost();
        }
        root.saveDraft();
        root.chooseThread("");
        list.forceActiveFocus();
    }
    function showPost(index, offset = null) {
        list.currentIndex = index;
        const id = root.posts[index] && root.posts[index].id;
        Qt.callLater(() => {
            if (!root.visible || index < 0 || list.currentIndex !== index || root.posts[index]?.id !== id) return;
            list.positionViewAtIndex(index, ListView.Contain);
            if (offset === null) return;
            list.forceLayout();
            const item = list.itemAtIndex(index);
            if (!item) return;
            const dy = Math.max(1 - item.height, Math.min(offset, list.height - 1));
            list.contentY = Math.max(list.originY, Math.min(list.originY + list.contentHeight - list.height, item.y - dy));
        });
    }
    function chooseThread(thread) {
        if (root.busy) return;
        finder.dismiss();
        root.posts = [];
        root.thread = thread;
        root.before = "";
        root.replyCode = "";
        root.ready = false;
        root.confirm = false;
        root.pinned = (root.target.pins || []).indexOf(thread) >= 0;
        permission.checked = false;
        const saved = root.drafts[root.draftKey];
        composer.text = saved ? saved.text : "";
        composer.cursorPosition = Math.min(composer.length, saved ? saved.position : 0);
        root.uncertain = !!(saved && saved.uncertain);
        if (!root.create && !root.target.reason) root.request("read");
        else if (root.target.reason) root.replyCode = root.target.reason;
    }
    function request(action) {
        if (root.busy || !root.target.id || root._profile !== AppController.activeProfileId) return;
        if (action === "send" || action === "direct") {
            if (!permission.checked || !root.confirm || ArmGuard.tooSoon(root.reviewedAt)) return;
            if (action === "direct" && (!root.create || root.target.reason)) return;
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
        if (root.busy || root._profile !== AppController.activeProfileId || (root.create && root.target.reason)
                || (!root.create && (!root.ready || !root.replyable || !composer.text.trim()))) return;
        finder.dismiss();
        if (!permission.checked) {
            root.replyCode = "permission";
            permission.forceActiveFocus();
            return;
        }
        if (!root.confirm) {
            root.reviewPosition = composer.cursorPosition;
            root.confirm = true;
        }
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
        if (root.replyCode === "uncertain" && action === "send") root.uncertain = true;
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
                const place = !root.thread && root.channelPlace && root.channelPlace.key === root.draftKey
                    && reply.account && root.channelPlace.account === reply.account ? root.channelPlace : null;
                // Only join overlapping pages. The new page wins for edits
                // and removals. Never silently bridge a gap in history.
                const start = place && root.before && incoming.length
                    ? place.posts.findIndex(p => p.id === incoming[0].id) : -1;
                if (start > 0) {
                    const seen = new Set(incoming.map(p => p.id));
                    root.posts = place.posts.slice(0, start).filter(p => !seen.has(p.id)).concat(incoming);
                    root.before = place.before;
                } else root.posts = incoming;
                const index = root.posts.findIndex(post => post.id === selected);
                root.showPost(index >= 0 ? index : root.thread && incoming.length ? 0 : root.posts.length - 1,
                              place && index >= 0 ? place.offset : null);
                if (!root.thread) { root.returnPost = ""; root.channelPlace = null; }
                if (!incoming.length && root.replyable && list.activeFocus)
                    composer.forceActiveFocus();
            }
        } else if (reply.code === "sent") {
            root.uncertain = false;
            root.posts = root.posts.concat([reply.post]);
            composer.clear();
            root.saveDraft();
            permission.checked = false;
            root.showPost(root.posts.length - 1);
        } else if (reply.code === "opened") {
            permission.checked = false;
            const routes = AppController.mattermostTargets(root.target.personId).filter(t =>
                t.channel === reply.channel && t.owner === root.target.owner && t.peer === root.target.peer
                && t.host === root.target.host && t.type === "D" && t.profileId === root._profile);
            if (routes.length === 1) { root.target = routes[0]; root.chooseThread(""); }
            else root.replyCode = "refresh";
        } else {
            root.saveDraft();
            root.ready = false;
            permission.checked = false;
            if (["auth", "changed", "denied", "gone", "offline"].indexOf(root.replyCode) >= 0) {
                root.posts = [];
                root.channelPlace = null;
            }
        }
    }
    onOpened: {
        if (root.ready && root.replyable && !root.posts.length) composer.forceActiveFocus();
        else if (!root.create) list.forceActiveFocus();
        else if (permission.visible) permission.forceActiveFocus();
    }
    onAboutToHide: root.saveDraft()
    onClosed: {
        finder.dismiss();
        root.action = "";
        root.ready = false;
        root.confirm = false;
        AppController.closeMattermost();
        root.posts = [];
        root.returnPost = "";
        root.channelPlace = null;
        root.target = ({});
        root.thread = "";
        root.account = "";
        root._profile = "";
        root.uncertain = false;
        composer.clear();
        permission.checked = false;
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
        function onMattermostFinished(id, reply) { root.received(id, reply); }
    }

    function copyPost(post) {
        if (!post || !post.message || root._profile !== AppController.activeProfileId
                || !root.posts.some(p => p.id === post.id && p.message === post.message)) return;
        AppController.copyToClipboard(post.message);
        AppController.showToast(I18n.t("chat.copiedPost"));
    }

    readonly property bool canFind: root.posts.length > 0 && !root.confirm && !root.sending
    // Build an index only while searching. Neither the local question nor
    // the reply draft belongs in it. Loading older posts changes the offsets.
    readonly property var page: {
        if (!finder.visible) return null;
        const offsets = [], messages = [];
        let next = 0;
        for (const post of root.posts) {
            const body = String(post.message || "");
            offsets.push(next);
            messages.push(body);
            next += body.length + 1;
        }
        return {offsets: offsets, text: messages.join("\n")};
    }
    property TextEdit markedPost: null
    property bool fromComposer: false
    function findInPosts() {
        if (!root.canFind) return;
        if (!finder.visible) root.fromComposer = composer.activeFocus;
        finder.open();
    }
    function clearMatch() {
        if (root.markedPost) root.markedPost.deselect();
        root.markedPost = null;
    }
    function showMatch(offset) {
        root.clearMatch();
        const page = root.page;
        if (!page || offset < 0 || !page.offsets.length) return;
        let index = page.offsets.length - 1;
        while (index > 0 && page.offsets[index] > offset) --index;
        const at = offset - page.offsets[index];
        list.currentIndex = index;
        list.positionViewAtIndex(index, ListView.Contain);
        Qt.callLater(() => {
            if (root.page !== page || list.currentIndex !== index || finder.matches[finder.current] !== offset) return;
            list.forceLayout();
            const item = list.itemAtIndex(index) as PostRow;
            if (!item) return;
            const body = item.body;
            root.markedPost = body;
            body.select(at, at + finder.query.length);
            // One pasted log can be taller than the viewport.
            const hit = body.positionToRectangle(at);
            const y = body.mapToItem(list.contentItem, 0, hit.y).y;
            if (y < list.contentY || y + hit.height > list.contentY + list.height)
                list.contentY = Math.max(list.originY, Math.min(list.originY + list.contentHeight - list.height,
                                                              y - list.height / 3));
        });
    }
    onPostsChanged: {
        if (!finder.visible) return;
        if (!root.posts.length) finder.dismiss();
        else Qt.callLater(() => {
            if (finder.visible && root.page && finder.query)
                finder.present(AppController.findTextWindow(root.page.text, finder.query, finder.caseSensitive,
                                                            root.page.offsets[list.currentIndex] || 0, -1));
        });
    }

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Keys.onShortcutOverride: event => {
            if (root.canFind && event.matches(StandardKey.Find)) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (root.canFind && event.matches(StandardKey.Find)) {
                event.accepted = true;
                if (!event.isAutoRepeat) root.findInPosts();
            } else if (event.key === Qt.Key_Left && event.modifiers === Qt.AltModifier && root.thread) {
                event.accepted = true;
                if (!event.isAutoRepeat) root.backToChannel();
            } else if (event.key === Qt.Key_F5 && !event.modifiers && !root.create && !root.target.reason) {
                event.accepted = true;
                if (!event.isAutoRepeat && !root.busy) root.request("read");
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            Text {
                id: heading
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.direct && root.peerName && root.peerName !== root.destination && root.peerName !== root.target.login
                    ? root.peerName + "  " + root.audience : root.audience
                font.family: Theme.fontDisplay
                font.pixelSize: root.compact ? Theme.fsLg : Theme.typeStep(2)
                font.weight: Theme.fwHeading
                color: Theme.text
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                HoverHandler { id: headingHover }
                ToolTip.visible: headingHover.hovered && heading.truncated
                ToolTip.text: heading.text
            }
            PillButton {
                objectName: "mattermost-find"
                visible: root.posts.length > 0
                enabled: root.canFind
                text: I18n.t("sidebar.find")
                keyHint: Style.keyHints && root.availableWidth >= Theme.px(500) ? AppController.keyText("Ctrl+F") : ""
                actionHint: keyHint ? text : text + " · " + AppController.keyText("Ctrl+F")
                onClicked: root.findInPosts()
            }
            PillButton {
                text: I18n.t(root.confirm ? "common.cancel" : "chat.close")
                enabled: !root.sending
                onClicked: root.confirm ? root.dismissTop() : root.close()
            }
        }
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: "Mattermost · " + (root.target.host || "").replace(/^https?:\/\//i, "") + (root.account ? " · @" + root.account
                : root.target.owner ? " · " + I18n.t("chat.account").arg(root.target.owner) : "")
                + (root.target.team ? " · " + I18n.t("chat.team") + " " + root.target.team : "")
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.pixelSize: Theme.fsSm
        }
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spXs
            visible: !root.create && (!root.target.reason || !!root.thread || root.ready)
            PillButton {
                small: true
                visible: !!root.thread
                text: I18n.t("chat.back")
                keyHint: Style.keyHints && !root.compact ? "Alt+←" : ""
                enabled: !root.sending
                onClicked: root.backToChannel()
            }
            PillButton {
                small: true
                visible: !root.target.reason
                text: I18n.t("chat.reload")
                keyHint: Style.keyHints && !root.compact ? "F5" : ""
                enabled: !root.busy && !root.target.reason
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
        // The finder works against the displayed post or an empty editor
        // while delegates load. It never uses the private reply as a query.
        TextEdit { id: emptySource; visible: false; readOnly: true }
        NoteFindBar {
            id: finder
            objectName: "mattermost-find-bar"
            Layout.alignment: Qt.AlignRight
            maxWidth: root.availableWidth
            editor: (list.currentItem as PostRow)?.body || emptySource
            flickable: list
            virtualRows: true
            externalSearch: true
            windowStart: root.page ? root.page.offsets[list.currentIndex] || 0 : 0
            placeholder: I18n.t("chat.findPosts")
            onSearchRequested: (query, sensitive, anchor, ordinal) => {
                if (root.page) finder.present(AppController.findTextWindow(root.page.text, query, sensitive, anchor, ordinal));
            }
            onRevealMatch: offset => root.showMatch(offset)
            onVisibleChanged: if (!visible) root.clearMatch()
            onReturnToMatch: {
                if (root.fromComposer && composer.visible) composer.forceActiveFocus();
                else list.forceActiveFocus();
            }
        }
        ListView {
            id: list
            objectName: "mattermost-posts"
            visible: !root.create
            Layout.fillWidth: true
            Layout.fillHeight: true
            // A short conversation should keep the reply near its context.
            Layout.preferredHeight: root.posts.length ? Math.max(Theme.px(88), list.contentHeight)
                                                      : root.busy ? Theme.px(60) : 0
            clip: true
            Layout.minimumHeight: root.posts.length ? Theme.px(62) : 0
            Layout.topMargin: root.posts.length ? Theme.spXs : 0
            Layout.bottomMargin: root.posts.length ? Theme.spXs : 0
            spacing: Theme.spXs
            model: root.posts
            activeFocusOnTab: true
            keyNavigationEnabled: true
            Accessible.role: Accessible.List
            Accessible.name: root.audience
            Keys.onShortcutOverride: event => {
                if (event.matches(StandardKey.Copy) && list.activeFocus) event.accepted = true;
            }
            Keys.onPressed: event => {
                if (event.matches(StandardKey.Copy) && list.activeFocus) {
                    if (!event.isAutoRepeat) root.copyPost(root.posts[list.currentIndex]);
                    event.accepted = true;
                    return;
                }
                if (!event.modifiers && list.count) {
                    if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                        event.accepted = true;
                        list.currentIndex = event.key === Qt.Key_Home ? 0 : list.count - 1;
                        if (event.key === Qt.Key_Home) list.positionViewAtBeginning();
                        else list.positionViewAtEnd();
                        return;
                    }
                    if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
                        event.accepted = true;
                        const dir = event.key === Qt.Key_PageDown ? 1 : -1;
                        const page = Math.max(1, list.height - Theme.px(32));
                        const top = Math.max(list.originY, Math.min(list.originY + list.contentHeight - list.height,
                                                                   list.contentY + dir * page));
                        const index = list.indexAt(1, top + (dir > 0 ? 1 : Math.max(1, list.height - 1)));
                        if (index >= 0) list.currentIndex = index;
                        list.contentY = top;
                        return;
                    }
                }
                if (event.modifiers || (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return;
                event.accepted = true;
                if (event.isAutoRepeat || root.busy || !root.ready) return;
                if (root.thread && composer.visible) composer.forceActiveFocus();
                else root.openThread(root.posts[list.currentIndex]);
            }
            highlight: Rectangle {
                color: Theme.workFill
                radius: Theme.radiusMd
                border.color: list.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.workEdge
                visible: list.activeFocus
            }
            highlightMoveDuration: 0
            highlightResizeDuration: 0
            ScrollBar.vertical: ThinScrollBar { cue: true }
            delegate: PostRow {}
            component PostRow: ColumnLayout {
                id: message
                required property var modelData
                readonly property alias body: postBody
                width: Math.max(1, list.width - Theme.spMd)
                readonly property string handle: String(message.modelData.author || "")
                readonly property string author: root.authorName(message.handle)
                readonly property int indent: avatar.visible ? Theme.px(32) + Theme.spSm : 0
                spacing: Theme.sp2xs
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.spSm
                    Layout.rightMargin: Theme.spSm
                    Layout.topMargin: Theme.spSm
                    spacing: Theme.spSm
                    AuthorAvatar {
                        id: avatar
                        visible: message.width >= Theme.px(430)
                        Layout.preferredWidth: Theme.px(32)
                        Layout.preferredHeight: Theme.px(32)
                        personName: message.author.replace(/^@/, "")
                        surface: Theme.panel
                        fill: (message.ListView.isCurrentItem && list.activeFocus) || (root.account && message.handle === "@" + root.account) ? Theme.workEdge : Theme.panel3
                        ink: Theme.text
                    }
                    Text {
                        id: postAuthor
                        objectName: "mattermost-post-author"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        textFormat: Text.PlainText
                        color: Theme.text
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwHeading
                        text: message.author + (!root.direct && message.author !== message.handle ? "  " + message.handle : "")
                        elide: Text.ElideRight
                        HoverHandler { id: authorHover }
                        ToolTip.visible: authorHover.hovered
                        ToolTip.delay: 450
                        ToolTip.text: [message.author, message.author !== message.handle ? message.handle : "",
                                       I18n.fmtDateTime(message.modelData.date, "dayMonthYear")].filter(Boolean).join(" · ")
                    }
                    Text {
                        id: postDate
                        visible: message.width >= Theme.px(430)
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                        text: root.dateLabel(message.modelData.date)
                    }
                    Item {
                        visible: !!message.modelData.message
                        Layout.preferredWidth: Theme.px(26)
                        Layout.preferredHeight: Theme.px(26)
                        Icon {
                            anchors.centerIn: parent
                            name: "copy"
                            size: Theme.fsSm
                            color: copyPost.hovered ? Theme.text : Theme.textMuted
                        }
                        ClickArea {
                            id: copyPost
                            objectName: "mattermost-copy-post"
                            label: I18n.t("chat.copyPost")
                            tip: label + " · " + AppController.keyText("Ctrl+C")
                            onActivated: root.copyPost(message.modelData)
                        }
                    }
                    PillButton {
                        small: true
                        visible: !root.thread && !!message.modelData.root
                        enabled: root.ready && !root.busy
                        text: I18n.t("chat.openThread")
                        onClicked: root.openThread(message.modelData)
                    }
                }
                SelectableText {
                    id: postBody
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.spSm + message.indent
                    Layout.rightMargin: Theme.spSm
                    Layout.bottomMargin: message.modelData.attachments > 0 ? 0 : Theme.spSm
                    persistentSelection: finder.visible
                    textFormat: TextEdit.PlainText
                    text: message.modelData.message
                    color: Theme.text
                    selectionColor: root.markedPost === postBody ? Theme.accent : Theme.accentSoft
                    selectedTextColor: root.markedPost === postBody ? Theme.textOn(selectionColor) : Theme.text
                    wrapMode: TextEdit.Wrap
                    font.pixelSize: Theme.fsMd
                }
                Text {
                    visible: message.modelData.attachments > 0
                    Layout.leftMargin: Theme.spSm + message.indent
                    Layout.rightMargin: Theme.spSm
                    Layout.bottomMargin: Theme.spSm
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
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
            color: root.replyCode === "sent" ? Theme.accent : root.uncertain || (root.replyCode && root.replyCode !== "read") ? Theme.warning : Theme.textMuted
            font.pixelSize: Theme.fsSm
            text: root.busy ? I18n.t(root.sending ? "chat.sending" : "chat.reading")
                : root.replyCode && root.replyCode !== "read" ? I18n.t("chat." + root.replyCode)
                : root.uncertain ? I18n.t("chat.uncertain")
                : root.create ? I18n.t("chat.new")
                : !root.posts.length ? I18n.t("chat.empty")
                : !root.replyable ? I18n.t("chat.choose") : ""
            visible: !!text
        }
        PillButton {
            objectName: "mattermost-settings"
            visible: !root.busy && !root.ready && ["auth", "offline", "refresh", "changed"].includes(root.replyCode)
            small: true
            text: I18n.t("people.mattermostSettings")
            onClicked: {
                root.close();
                root.settingsRequested();
            }
        }
        ScrollView {
            Layout.fillWidth: true
            Layout.minimumHeight: Theme.px(48)
            Layout.preferredHeight: Theme.px(root.compact ? 72 : 94)
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            visible: root.replyable && (root.ready || composer.text.length > 0)
            TextArea {
                id: composer
                objectName: "mattermost-composer"
                ContextMenu.menu: TextEditMenu { editor: composer }
                textFormat: TextEdit.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                placeholderText: I18n.t(root.thread ? "chat.replyPlaceholder" : "chat.placeholder")
                Accessible.name: placeholderText + " · " + root.audience
                padding: Theme.spMd
                wrapMode: TextEdit.Wrap
                color: Theme.text
                placeholderTextColor: Theme.textDim
                selectByMouse: true
                selectionColor: Theme.accentSoft
                selectedTextColor: Theme.text
                background: FieldFrame {
                    control: composer
                    color: root.confirm ? Theme.workFill : Theme.bg2
                }
                onTextChanged: {
                    if (text.length && root.replyCode === "sent") root.replyCode = "";
                    root.confirm = false;
                    permission.checked = false;
                }
                Keys.onPressed: event => {
                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                            && (event.modifiers & Qt.ControlModifier)) {
                        event.accepted = true;
                        if (!event.isAutoRepeat && !composer.inputMethodComposing) root.stage();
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
            text: I18n.t(root.create ? "chat.allowDirect" : root.direct ? "chat.allow" : "chat.allowChannel").arg(root.destination)
            Accessible.name: permission.text
            HoverHandler { enabled: permission.enabled; cursorShape: Qt.PointingHandCursor }
            indicator: Rectangle {
                implicitWidth: Theme.px(18)
                implicitHeight: implicitWidth
                x: permission.leftPadding
                y: (permission.height - height) / 2
                radius: Theme.radiusSm
                color: permission.checked ? Theme.accent : Theme.panel
                border.color: permission.visualFocus ? Theme.focusRing : permission.checked ? Theme.accent : Theme.textMuted
                border.width: permission.visualFocus ? 2 : 1
                Icon {
                    anchors.centerIn: parent
                    visible: permission.checked
                    name: "check"
                    size: Theme.fsMd
                    color: Theme.textOnAccent
                }
            }
            onCheckedChanged: {
                root.confirm = false;
                if (checked && root.replyCode === "permission") root.replyCode = "";
                // An acknowledged warning is still an unconfirmed delivery. Keep it until the server confirms.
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
                text: root.confirm ? I18n.t("chat.confirm").arg(root.audience)
                    : composer.text.length && !root.sending && !root.compact ? I18n.t("chat.draftScope") : ""
                wrapMode: Text.Wrap
                color: root.confirm ? Theme.warning : Theme.textMuted
                font.pixelSize: Theme.fsSm
            }
            PillButton {
                objectName: "mattermost-send"
                text: I18n.t(root.create ? (root.confirm ? "chat.create" : "chat.openDirect")
                                         : (root.confirm ? "chat.send" : "chat.review"))
                keyHint: !root.create && !root.confirm && Style.keyHints && root.availableWidth >= Theme.px(540)
                         ? AppController.keyText("Ctrl+Enter") : ""
                actionHint: !permission.checked ? I18n.t("chat.permission") : text
                primary: true
                enabled: !root.busy && permission.checked && (root.create || (root.ready && !!composer.text.trim()))
                onClicked: root.stage()
            }
        }
    }
}
