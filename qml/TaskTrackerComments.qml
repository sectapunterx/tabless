pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "ImageGallery.js" as ImageGallery
import "PlainText.js" as MdPlain

// Cache tracker comments for offline reading. TaskCommentDraft handles
// explicit publication, then refreshes this list through the same cache.
ColumnLayout {
    id: root
    objectName: "task-doc-comments"

    property var api: AppController
    property string taskId: ""
    property string trackerName: ""
    // Whether the panel is on screen: only then is the tracker asked.
    property bool active: false
    // The head line; off where a section header above says it.
    property bool showHead: true
    // The count, for a tab or a section bar.
    readonly property int total: root._total

    // How many show folded.
    readonly property int foldAt: 3

    property var _cached: ({})
    property bool _loading: false
    property string _error: ""
    property string _origin: ""
    property string _provider: ""
    property string _ticketUrl: ""
    readonly property bool _inactive: !!root.api && !!root._provider && !!root.taskId && root.api.mrRevision >= 0
        && !!root.configuration && root.api.taskTrackerConnection(root.taskId).active === false
    property int _requestedPage: -1
    property int _failedPage: -1
    property var _seenPages: []
    readonly property var configuration: root.api ? (root.api.appSettings.integrations || {})[root._provider] || ({}) : ({})
    readonly property bool connected: !!root.api && (AppController.providerBadges[root._provider] || {}).readsComments === true
        && root.configuration.connected === true && !root._inactive
        && (!root.configuration.profileId || root.configuration.profileId === root.api.activeProfileId)
        && !(root.api.disabledTrackers || []).includes(root._provider)
    property bool _all: false
    property var _history: []
    property int _next: -1
    readonly property int older: root._next < 0 ? Number(root._cached.older || 0) : root._next
    readonly property var _comments: (root._cached.comments || []).slice().concat(root._history)
    readonly property int _total: Math.max(Number(root._cached.total || 0), root._comments.length)
    readonly property var _shownComments: root._all ? root._comments : root._comments.slice(0, root.foldAt)

    // An actual failure on a connected account needs a retry even before
    // the first successful read. Unconfigured trackers stay quiet.
    readonly property bool hasAny: root.taskId.length > 0 && (root._comments.length > 0 || root._loading
        || root.older > 0 || (root.connected && !!root._error))
    // Folded by a block header above: not drawn, still read and counted.
    property bool folded: false
    visible: root.hasAny && !root.folded
    spacing: 0

    function _valid(d) { return !!(d && d.getTime && !isNaN(d.getTime())); }
    // The circle behind an author's initials while there is no picture:
    // the same quiet grey for everyone («C · тише»: no colour per person).
    function avatarColor(who) { return Theme.panel3; }

    function origin() {
        if (!root.taskId || !root.api) return "";
        const state = root.api.taskInput(root.taskId, "comment");
        return JSON.stringify([root.api.activeProfileId, root.taskId, state.address, state.owner, state.kind]);
    }
    function reload() {
        root._cached = root.api && root.taskId ? root.api.ticketComments(root.taskId) : ({});
    }
    function refresh(force, page) {
        if (!root.active || !root.taskId || !root.connected || root._loading || root._origin !== root.origin()) return;
        if (!force && !root.api.ticketCommentsStale(root.taskId)) return;
        const cursor = Number(page || 0);
        if (cursor && cursor !== root.older) return;
        root._loading = true;
        root._error = "";
        root._requestedPage = cursor;
        root._failedPage = -1;
        root.api.fetchTicketComments(root.taskId, cursor);
    }
    function resetPage() {
        if (root._imageViewer && root._imageViewer.visible) root._imageViewer.close();
        if (root._authorChoice) root._authorChoice.close();
        const task = root.api && root.taskId ? root.api.taskById(root.taskId) : {};
        root._origin = root.origin();
        root._provider = String(task.externalProvider || "");
        root._ticketUrl = String(task.externalUrl || "");
        root._all = false;
        root._history = [];
        root._seenPages = [];
        root._next = -1;
        root._error = "";
        root._loading = false;
        root._requestedPage = -1;
        root._failedPage = -1;
        root.reload();
        root.refresh();
    }
    onTaskIdChanged: root.resetPage()
    onVisibleChanged: if (!visible && root._authorChoice) root._authorChoice.close()
    onActiveChanged: {
        if (root.active && root._origin !== root.origin()) root.resetPage();
        else root.refresh();
    }
    onConnectedChanged: {
        if (!root.connected) {
            root._requestedPage = -1;
            root._loading = false;
        } else if (root.active) Qt.callLater(root.refresh);
    }
    onConfigurationChanged: {
        if (root.api && root.taskId && root._origin && root._origin !== root.origin()) root.resetPage();
    }

    Connections {
        target: root.api
        function onActiveProfileChanged() { root.resetPage(); }
        function onMrRevisionChanged() {
            if (root.active && root.taskId && root._origin !== root.origin()) root.resetPage();
        }
        function onTicketCommentsLoaded(taskId, comments, error) {
            if (taskId !== root.taskId || root._origin !== root.origin()) return;
            root._requestedPage = -1;
            root._failedPage = error ? 0 : -1;
            root._loading = false;
            root._error = error || "";
            if (!error) {
                root._history = [];
                root._seenPages = [];
                root._next = -1;
            }
            root.reload();
        }
        function onTicketCommentPageLoaded(taskId: string, cursor: int, page: var, error: string) {
            if (taskId !== root.taskId || cursor !== root.older || root._requestedPage !== cursor
                || root._origin !== root.origin()) return;
            root._requestedPage = -1;
            root._failedPage = error ? cursor : -1;
            root._loading = false;
            root._error = error || "";
            if (error) return;
            const key = c => c.url && c.url !== root._ticketUrl ? String(c.url)
                : JSON.stringify([c.author, c.login, c.email, c.createdAt, c.body]);
            const known = new Set(root._comments.map(key));
            const next = (page.comments || []).filter(c => {
                const id = key(c);
                if (known.has(id)) return false;
                known.add(id);
                return true;
            });
            root._history = root._history.concat(next);
            root._seenPages = root._seenPages.concat([cursor]);
            root._next = Number(page.older || 0);
            if (root._seenPages.includes(root._next)) {
                root._next = 0;
                root._error = I18n.t("taskdoc.comments.repeatPage");
                root._failedPage = 0;
            }
        }
        // A comment's picture arrived (or failed): drawn again.
        function onTrackerImagesChanged() {
            if (root.taskId.length > 0 && root._comments.length > 0) root.reload();
        }
    }

    // A comment's picture, whole in the viewer with the ticket's others
    // (dogfood 2026-10-21).
    property var _imageViewer: null
    // The ticket's pictures as its texts show them (ImageGallery.ordered),
    // the description's first; the task sets it.
    property var imageOrder: []
    // The pictures the comments show, top to bottom, every comment read
    // (not only the ones unfolded).
    readonly property var imageSrcs: {
        const out = [];
        for (const c of root._comments)
            for (const p of (c.parts || []))
                if (p.image && String(p.src || "").length > 0) out.push(String(p.src));
        return out;
    }
    function openImage(src) {
        const ticket = AppController.trackerImages(root.taskId);
        const order = root.imageOrder.length > 0 ? root.imageOrder : root.imageSrcs;
        const g = ImageGallery.build(src, root.taskId, ticket, [{ src: src, alt: "" }], order);
        if (g.items.length === 0) return;
        if (!root._imageViewer) root._imageViewer = imageViewerComponent.createObject(root);
        root._imageViewer.showImages(g.items, g.index);
    }
    Component {
        id: imageViewerComponent
        FileViewerDialog {}
    }
    // A confirmed identity can open directly. For name-only contacts and
    // legacy logins, show who would open and keep a separate "New" path.
    property var _personEditor: null
    Component {
        id: personEditorComponent
        PersonEditor {}
    }
    function openAuthor(login, email, name) {
        if (!root.api || !root.taskId || root._authorChoice || root._origin !== root.origin()) return;
        const author = {login: String(login || ""), email: String(email || ""), author: String(name || "")};
        const id = root.api.personIdForAuthor(author.login, author.email, author.author, root.taskId);
        if (id) {
            root.api.openPersonCard(id);
            return;
        }
        // An unscoped login or matching name alone is a suggestion. The
        // user can inspect an existing person without merging two records.
        const options = root.authorOptions(author);
        author.scope = String(options.scope || "");
        if (options.choices && options.choices.length) {
            root.chooseContact(options.choices, author);
            return;
        }
        root.addAuthor(author);
    }
    function authorOptions(author) {
        return root.api.trackerAuthorOptions(root.taskId, author.login, author.email, author.author);
    }
    function addAuthor(author) {
        const draft = AppController.newPersonDraft();
        draft.name = author.author || author.login || author.email;
        draft._editorOrigin = root.taskId;
        draft._trackerAuthorScope = author.scope;
        draft.login = author.login;
        draft.email = author.email;
        if (!root._personEditor) root._personEditor = personEditorComponent.createObject(root);
        root._personEditor.showFor(draft);
    }
    function openMention(handle) {
        const h = String(handle || "").trim();
        if (!h || root._authorChoice) return;
        const matches = [];
        const known = new Set();
        for (const c of root._comments) {
            if (String(c.login || "").toLowerCase() !== h.toLowerCase()) continue;
            const key = String(c.email || "").toLowerCase().trim() || String(c.author || "").trim();
            if (known.has(key)) continue;
            known.add(key);
            matches.push(c);
        }
        if (matches.length > 1) {
            root.chooseContact(matches, null);
        } else {
            const match = matches[0] || {};
            root.openAuthor(match.login || h, match.email || "", match.author || h);
        }
    }
    // Most authors resolve directly. Create the picker only for ambiguous
    // names and keep the original ticket address through the closing signal.
    property SmallDialog _authorChoice: null
    function chooseContact(choices, source) {
        if (root._authorChoice || !root.taskId || root._origin !== root.origin()) return;
        root._authorChoice = authorComponent.createObject(root, {
            people: choices, incoming: source, sourceOrigin: root._origin
        }) as SmallDialog;
        if (root._authorChoice) root._authorChoice.open();
    }
    Component {
        id: authorComponent
        SmallDialog {
            id: chooseAuthor
            objectName: "comment-author-choose"
            required property var people
            required property var incoming
            required property string sourceOrigin
            property var afterClose: null
            readonly property bool single: !!incoming && people.length === 1
            preferredWidth: Theme.px(incoming ? 500 : 428)
            title: I18n.t(incoming ? "taskdoc.comments.localContact" : "taskdoc.comments.chooseAuthor")
            fact: incoming ? Array.from(new Set([incoming.author, incoming.email || incoming.login].filter(Boolean))).join(" · ") : ""
            factColor: Theme.textMuted
            function label(p) {
                if (!incoming) return [p.email, p.author || p.login].filter(Boolean).join(" · ");
                return [p.author, p.role, p.email || (p.login !== p.id ? p.login : ""), "@" + p.id].filter(Boolean).join(" · ");
            }
            function finish(create) {
                const owner = sourceOrigin;
                const source = incoming;
                const match = people[person.currentIndex];
                if (!create && !match) return;
                afterClose = () => {
                    if (!root.api || owner !== root.origin()) return;
                    if (!source) {
                        root.openAuthor(match.login, match.email, match.author);
                        return;
                    }
                    const current = root.authorOptions(source);
                    if (current.scope !== source.scope || (!create && !(current.choices || []).some(p =>
                            p.id === match.id && p.author === match.author && p.email === match.email
                            && p.login === match.login && p.role === match.role))) {
                        AppController.showToast(I18n.t("taskdoc.comments.contactChanged"));
                        return;
                    }
                    if (create) root.addAuthor(source);
                    else root.api.openPersonCard(match.id);
                };
                close();
            }
            onOpened: {
                person.currentIndex = single ? 0 : -1;
                (single ? contactCancel : person).forceActiveFocus(Qt.TabFocusReason);
            }
            onClosed: {
                const next = afterClose;
                afterClose = null;
                root._authorChoice = null;
                if (next) next();
                chooseAuthor.destroy();
            }
            AppComboBox {
                id: person
                objectName: "comment-author-list"
                Layout.fillWidth: true
                visible: !chooseAuthor.single
                model: chooseAuthor.people.map(p => chooseAuthor.label(p))
                displayText: currentIndex < 0 ? I18n.t("ticketForm.chooseUser") : currentText
                Accessible.name: chooseAuthor.title
            }
            Text {
                Layout.fillWidth: true
                visible: person.currentIndex >= 0 && (chooseAuthor.single || implicitWidth > person.width - Theme.px(42))
                text: person.currentText
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            buttons: [
                PillButton { id: contactCancel; text: I18n.t("common.cancel"); onClicked: chooseAuthor.close() },
                PillButton {
                    objectName: "comment-author-new"
                    visible: !!chooseAuthor.incoming
                    text: I18n.t("taskdoc.comments.newContact")
                    onClicked: chooseAuthor.finish(true)
                },
                PillButton {
                    objectName: "comment-author-open"
                    text: I18n.t("taskdoc.comments.contact")
                    enabled: person.currentIndex >= 0
                    onClicked: chooseAuthor.finish(false)
                }
            ]
        }
    }
    function followBodyLink(link) {
        const l = String(link || "");
        if (l.indexOf("person:") === 0) {
            let h = l.substring(7);
            try { h = decodeURIComponent(h); } catch (e) {}
            root.openMention(h);
            return;
        }
        if (AppController.isSafeLink(l)) AppController.openExternalLink(l);
    }
    function _imageUrl(src) {
        if (!/^attachments\//.test(src)) return "";
        const dir = String(AppController.dataDir);
        return "file://" + (dir.startsWith("/") ? "" : "/") + dir + "/" + src;
    }
    function _standIn(src) {
        if (!/^tracker-image:/.test(src)) return "";
        const parts = src.substring(14).split("/");
        const dec = (s) => { try { return decodeURIComponent(s || ""); } catch (e) { return String(s || ""); } };
        const name = dec(parts[1]);
        if (parts[0] !== "failed") return I18n.t("notes.image.tracker.loading").arg(name);
        const code = dec(parts[2]);
        const known = code === "missing" || code === "notConnected" || code === "tooBig" || code === "failed";
        return I18n.t("notes.image.tracker.failedTitle").arg(name)
               + (code.length > 0 ? " · " + (known ? I18n.t("notes.image.tracker." + code) : code) : "");
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: Theme.spXs
        visible: root.showHead
        spacing: Theme.spMd
        Text {
            objectName: "task-doc-comments-title"
            textFormat: Text.PlainText
            text: I18n.t("taskdoc.comments.head")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwHeading
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            objectName: "task-doc-comments-count"
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: [root.trackerName, root._total || ""].filter(Boolean).join(" · ")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.features: Theme.tabularNums
        }
    }
    // Reading, or why the last read failed, with when the shown ones were read.
    GridLayout {
        id: readStatus
        readonly property bool canRefresh: root.active && root.connected && root._failedPage <= 0
        visible: statusText.text.length > 0 || canRefresh
        Layout.fillWidth: true
        Layout.bottomMargin: Theme.spXs
        columns: root.width < Theme.px(350) ? 1 : 2
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spSm
        Text {
            id: statusText
            objectName: "task-doc-comments-status"
            visible: text.length > 0
            Layout.fillWidth: true
            text: {
                if (root._loading) return I18n.t("taskdoc.comments.loading");
                const parts = [];
                if (root._error) parts.push(I18n.t("taskdoc.comments.failed").arg(root._error));
                else if (root._comments.length > 1) parts.push(I18n.t("taskdoc.comments.newestFirst"));
                if (root._valid(root._cached.fetchedAt))
                    parts.push(I18n.t("taskdoc.comments.saved").arg(I18n.fmtDateTime(root._cached.fetchedAt, "dayMonth")));
                return parts.join(" · ");
            }
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root._error ? Theme.warning : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        PillButton {
            objectName: "task-doc-comments-refresh"
            visible: readStatus.canRefresh
            enabled: !root._loading
            small: true
            text: I18n.t(root._error ? "taskdoc.comments.retry" : "taskdoc.comments.refresh")
            onClicked: root.refresh(true, 0)
        }
    }

    Repeater {
        model: root.folded ? [] : root._shownComments
        // One comment («C · тише», Redo-Sheet-Quiet): the author's picture
        // (or the initials on a grey circle), "Павел Бабушкин
        // p.babushkin@telco.ru … сегодня 18:04 ↗" — the address, or the
        // @login when there is none — and the text under the name. A hairline
        // between comments, no frames; mine a faint tint. Ctrl+click on the
        // picture or the name opens them as a contact.
        delegate: Rectangle {
            id: comment
            required property var modelData
            required property int index
            objectName: "task-doc-comment-" + index
            readonly property bool mine: !!comment.modelData.mine
            readonly property string author: String(comment.modelData.author || comment.modelData.login || comment.modelData.email || "—")
            readonly property string email: String(comment.modelData.email || "")
            readonly property string login: String(comment.modelData.login || "")
            // The address stands for them (it is mostly the login with a
            // domain); "@login" only where the tracker shows no address.
            readonly property bool showLogin: !comment.email && !!comment.login && comment.author !== comment.login
            readonly property string avatar: String(comment.modelData.avatar || "")
            readonly property var parts: comment.modelData.parts || [{ image: false, text: String(comment.modelData.body || "") }]
            readonly property string longPreview: {
                const bot = /(?:^|[-_.\s\[])bot(?:$|[-_.\s\]])/i.test(comment.login + " " + comment.author);
                const first = String(comment.parts[0]?.text || "");
                if (!first.trim() || first.length < 240 && !bot) return "";
                const limit = bot ? 6 : 16;
                if (first.length < (bot ? 550 : 2000) && first.split("\n", limit + 1).length <= limit) return "";
                return MdPlain.plain(first.slice(0, 900), 210);
            }
            property bool expanded: false
            readonly property color avatarFill: root.avatarColor(comment.login.length > 0 ? comment.login : comment.author)
            Layout.fillWidth: true
            implicitHeight: card.implicitHeight + 2 * Theme.spXl
            radius: comment.mine ? Theme.radiusMd : 0
            // Mine: the faintest tint, to tell "me" from "them".
            color: comment.mine ? Theme.taskCommentMine : "transparent"
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 1
                color: Theme.border
            }
            RowLayout {
                id: card
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: Theme.spXl
                anchors.leftMargin: Theme.spSm
                anchors.rightMargin: Theme.spSm
                spacing: Theme.spLg
                // The avatar is also the keyboard entry to the contact.
                function _ctrlOpen(mouse) {
                    if (mouse.modifiers & Qt.ControlModifier) root.openAuthor(comment.login, comment.email, comment.author);
                }
                AuthorAvatar {
                    id: profileAvatar
                    objectName: "task-doc-comment-avatar"
                    implicitWidth: card.width >= Theme.px(420) ? Theme.px(34) : Theme.px(28)
                    initialsName: "task-doc-comment-initials"
                    personName: comment.author || comment.login
                    picture: root._imageUrl(comment.avatar)
                    surface: comment.mine ? Qt.tint(Theme.bg, Theme.taskCommentMine) : Theme.bg
                    fill: comment.avatarFill
                    Layout.alignment: Qt.AlignTop
                    ClickArea {
                        objectName: "task-doc-comment-avatar-open"
                        label: [I18n.t("taskdoc.comments.contact"), comment.author, comment.email || comment.login].filter(Boolean).join(" · ")
                        onActivated: root.openAuthor(comment.login, comment.email, comment.author)
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.spSm
                    // "Павел Бабушкин  p.babushkin@telco.ru … сегодня 18:04 ↗".
                    GridLayout {
                        id: head
                        Layout.fillWidth: true
                        readonly property bool narrow: card.width < Theme.px(365)
                        columns: narrow ? 1 : 2
                        columnSpacing: Theme.spMd
                        rowSpacing: Theme.sp2xs
                        // What the name and the address (or @login) may take
                        // of the row: the address gives way first, the name
                        // last. Counted from the card (sized by its anchors),
                        // so no width feeds back into the layout.
                        readonly property bool address: card.width >= Theme.px(272)
                                                        && !!comment.email && comment.email !== comment.author
                        readonly property real _free: card.width - profileAvatar.implicitWidth - card.spacing
                            - (head.narrow ? 0 : metadata.implicitWidth + head.columnSpacing)
                            - head.columnSpacing * (comment.showLogin || head.address ? 1 : 0)
                        readonly property real nameW: Math.max(0, Math.min(authorText.implicitWidth,
                                                                           Math.max(head._free * 0.5, head._free - Math.min(comment.showLogin ? loginText.implicitWidth : head.address ? emailText.implicitWidth : 0, Theme.px(96)))))
                        readonly property real _rest: Math.max(0, head._free - head.nameW)
                        readonly property real loginW: comment.showLogin ? Math.min(loginText.implicitWidth, head._rest) : 0
                        readonly property real emailW: comment.email.length > 0 ? Math.min(emailText.implicitWidth, head._rest) : 0
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spMd
                            Text {
                                id: authorText
                                objectName: "task-doc-comment-author"
                                Layout.preferredWidth: head.nameW
                                Layout.maximumWidth: head.nameW
                                text: comment.author
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                font.weight: Theme.fwHeading
                                MouseArea {
                                    id: authorAction
                                    objectName: "task-doc-comment-author-open"
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    QQC.ToolTip.visible: authorAction.containsMouse
                                    QQC.ToolTip.delay: 500
                                    QQC.ToolTip.text: [comment.author, comment.email || comment.login,
                                        I18n.t("taskdoc.comments.authorKey").arg(Qt.platform.os === "osx" ? "⌘" : "Ctrl")].filter(Boolean).join("\n")
                                    onClicked: (mouse) => card._ctrlOpen(mouse)
                                }
                            }
                            // "@nick": the tracker login, in the code face, where
                            // there is no address.
                            Text {
                                id: loginText
                                objectName: "task-doc-comment-login"
                                Layout.preferredWidth: head.loginW
                                Layout.maximumWidth: head.loginW
                                visible: comment.showLogin && head.loginW >= Theme.px(24)
                                text: "@" + comment.login.replace(/^@/, "")
                                textFormat: Text.PlainText
                                HoverHandler { id: loginHover }
                                QQC.ToolTip.visible: loginHover.hovered && loginText.truncated
                                QQC.ToolTip.text: text
                                elide: Text.ElideRight
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                            }
                            // Their address, when the tracker shows it: cut in the
                            // middle, and gone before the name where the row is narrow.
                            Text {
                                id: emailText
                                objectName: "task-doc-comment-email"
                                Layout.preferredWidth: head.emailW
                                Layout.maximumWidth: head.emailW
                                visible: head.address && head.emailW >= Theme.px(48)
                                text: comment.email
                                textFormat: Text.PlainText
                                HoverHandler { id: emailHover }
                                QQC.ToolTip.visible: emailHover.hovered && emailText.truncated
                                QQC.ToolTip.text: text
                                elide: Text.ElideMiddle
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Item { Layout.fillWidth: true }
                        }
                        RowLayout {
                            id: metadata
                            Layout.minimumWidth: 0
                            spacing: Theme.spMd
                            Text {
                                id: dateText
                                objectName: "task-doc-comment-date"
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                visible: root._valid(comment.modelData.createdAt)
                                text: I18n.fmtDateTime(comment.modelData.createdAt, "dayMonth")
                                textFormat: Text.PlainText
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                id: linkText
                                Layout.preferredWidth: Theme.px(24)
                                Layout.preferredHeight: Theme.px(24)
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                objectName: "task-doc-comment-link"
                                visible: !!comment.modelData.url && AppController.isSafeLink(String(comment.modelData.url))
                                textFormat: Text.PlainText
                                text: "↗"
                                color: Theme.accentStrong
                                font.underline: linkCA.hovered || linkCA.keyboardFocused
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                ClickArea {
                                    id: linkCA
                                    role: Accessible.Link
                                    label: I18n.t("ticket.a11y.openComment").arg(comment.author)
                                    tip: I18n.t("ticket.openComment")
                                    onActivated: {
                                        const url = String(comment.modelData.url || "");
                                        if (AppController.isSafeLink(url)) AppController.openExternalLink(url);
                                    }
                                }
                            }
                        }
                    }
                    // Written by whoever commented upstream; made safe in C++
                    // (no markup of its own, no image from a host it names),
                    // then drawn as markdown — a piece with code in it as the
                    // description is, its code in the same muted colours. The
                    // ticket's own pictures in it are drawn between its pieces
                    // and open whole (dogfood 2026-10-21).
                    Repeater {
                        model: comment.longPreview && !comment.expanded ? [] : comment.parts
                        delegate: Loader {
                            id: part
                            required property var modelData
                            required property int index
                            readonly property string text_: String(part.modelData.text || "")
                            readonly property bool code: /(^|\n)\s*(```|~~~)/.test(part.text_)
                            Layout.fillWidth: true
                            sourceComponent: part.modelData.image ? imagePart : part.code ? codePart : textPart
                            Component {
                                id: textPart
                                QQC.TextArea {
                                    id: bodyText
                                    objectName: "task-doc-comment-body"
                                    width: part.width
                                    padding: 0
                                    background: null
                                    readOnly: true
                                    activeFocusOnTab: false
                                    selectByMouse: true
                                    selectByKeyboard: true
                                    text: part.text_
                                    textFormat: TextEdit.MarkdownText
                                    wrapMode: TextEdit.Wrap
                                    color: Theme.text
                                    LinkHighlighter {
                                        target: bodyText.visible ? bodyText.textDocument : null
                                        color: Theme.link
                                    }
                                    selectionColor: Theme.segmentSelected
                                    selectedTextColor: Theme.segmentSelectedText
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    // An @login opens that person; a web link the browser.
                                    onLinkActivated: (link) => root.followBodyLink(link)
                                    QQC.ToolTip.visible: /^https?:/i.test(bodyText.hoveredLink)
                                    QQC.ToolTip.delay: 500
                                    QQC.ToolTip.text: bodyText.hoveredLink
                                    QQC.ContextMenu.menu: TextEditMenu { editor: bodyText }
                                }
                            }
                            Component {
                                id: codePart
                                Item {
                                    objectName: "task-doc-comment-code"
                                    width: part.width
                                    implicitHeight: codeBody.contentHeight
                                    MdBlockEditor {
                                        id: codeBody
                                        objectName: "task-doc-comment-code-body"
                                        x: -Theme.px(24)  // the editor's own gutter
                                        width: parent.width + Theme.px(24)
                                        height: codeBody.contentHeight
                                        scrolls: false
                                        text: part.text_
                                        readOnly: true
                                        quietCode: true
                                        noteType: true
                                        headingRules: false
                                        wholeDocument: true
                                        rich: true
                                        tailRoom: false
                                        menuTitle: root.trackerName
                                    }
                                }
                            }
                            Component {
                                id: imagePart
                                Rectangle {
                                    id: shot
                                    objectName: "task-doc-comment-image"
                                    readonly property string src: String(part.modelData.src || "")
                                    readonly property string standIn: root._standIn(shot.src)
                                    width: part.width
                                    // A small copy, at most its own size; Enter or a
                                    // click opens it whole.
                                    implicitHeight: shot.standIn.length > 0 || pic.status !== Image.Ready
                                                    ? Math.max(Theme.px(44), imageLabel.implicitHeight + 2 * Theme.spSm)
                                                    : Math.min(Theme.px(240), pic.implicitHeight * Math.min(1, (part.width - 2) / Math.max(1, pic.implicitWidth))) + 2
                                    color: Theme.panel
                                    radius: Theme.radiusMd
                                    border.width: openCA.keyboardFocused ? 1 : 0
                                    border.color: Theme.focusRing
                                    clip: true
                                    Image {
                                        id: pic
                                        objectName: "task-doc-comment-image-pic"
                                        anchors.fill: parent
                                        anchors.margins: 1
                                        source: root._imageUrl(shot.src)
                                        fillMode: Image.PreserveAspectFit
                                        horizontalAlignment: Image.AlignLeft
                                        asynchronous: true
                                        sourceSize.width: Math.max(1, Math.ceil(part.width))
                                    }
                                    Text {
                                        id: imageLabel
                                        anchors.fill: parent
                                        anchors.leftMargin: Theme.spLg
                                        anchors.rightMargin: Theme.spLg
                                        visible: shot.standIn.length > 0 || pic.status === Image.Error
                                        verticalAlignment: Text.AlignVCenter
                                        wrapMode: Text.Wrap
                                        textFormat: Text.PlainText
                                        text: shot.standIn.length > 0 ? shot.standIn
                                              : I18n.t("notes.image.missing") + " · " + String(part.modelData.alt || "")
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                    ClickArea {
                                        id: openCA
                                        enabled: pic.status === Image.Ready && !shot.standIn
                                        objectName: "task-doc-comment-image-open"
                                        label: String(part.modelData.alt || "") || I18n.t("notes.image.open")
                                        showTip: false
                                        onActivated: root.openImage(shot.src)
                                    }
                                }
                            }
                        }
                    }
                    Text {
                        visible: !!comment.longPreview && !comment.expanded
                        Layout.fillWidth: true
                        text: comment.longPreview
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        color: Theme.text
                    }
                    PillButton {
                        objectName: "task-doc-comment-expand-" + comment.index
                        visible: !!comment.longPreview
                        small: true
                        text: I18n.t(comment.expanded ? "taskdoc.comments.collapseOne" : "taskdoc.comments.readOne")
                        onClicked: comment.expanded = !comment.expanded
                    }
                }
            }
        }
    }

    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: Theme.spSm
        PillButton {
            objectName: "task-doc-comments-more"
            width: Math.min(implicitWidth, root.width)
            visible: root._comments.length > root.foldAt
            small: true
            text: root._all ? I18n.t("taskdoc.comments.less")
                            : I18n.t("taskdoc.comments.more").arg(root._comments.length - root.foldAt)
            onClicked: root._all = !root._all
        }
        PillButton {
            objectName: "task-doc-comments-older"
            width: Math.min(implicitWidth, root.width)
            visible: root.active && root.connected && root.older > 0 && (root._all || root._comments.length <= root.foldAt)
            enabled: !root._loading
            small: true
            text: I18n.t(root._failedPage > 0 ? "taskdoc.comments.retryOlder" : "taskdoc.comments.older")
            onClicked: {
                root._all = true;
                root.refresh(true, root.older);
            }
        }
    }
    Text {
        visible: (root._all || !root.connected || !root.older) && root._total > root._comments.length
        textFormat: Text.PlainText
        text: I18n.t("taskdoc.comments.ofTotal").arg(root._shownComments.length).arg(root._total)
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
}
