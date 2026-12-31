pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "PlainText.js" as MdPlain

// One scrolling surface for the whole request. Paging older messages and
// folding very long notes are per conversation and never retarget the editor.
ListView {
    id: feed
    objectName: "review-feed"

    required property var discussions
    required property var waits
    required property var target
    required property var history
    required property string selected
    required property var contextFor
    required property bool fetching
    required property bool locked
    property string jump: ""
    property var expanded: ({})
    property var expandedNotes: ({})
    property var expandedCode: ({})
    property var commentPages: ({})
    readonly property int pageSize: 50
    property bool onlyMine: false
    property string pinnedId: ""
    property bool alongside: false
    property string blockedResolution: ""
    signal compose(string thread)
    signal resolve(string thread)
    signal reopen(string thread)
    signal earlier(string thread, string last, string before)
    signal inspectFile(var thread)

    // The delegate may be recycled as the feed changes. Keep the menu
    // values independent of it and compare the thread snapshot before use.
    function showPerson(anchor, title, handle, email) {
        personMenu.titleText = title;
        personMenu.handle = handle;
        personMenu.email = email;
        personMenu.popup(anchor, 0, anchor.height + Theme.spXs);
    }
    function copyIdentity(value) {
        if (!value) return;
        AppController.copyToClipboard(value);
        AppController.showToast(I18n.t("review.copied"));
    }
    AppMenu {
        id: personMenu
        objectName: "review-person-menu"
        property string titleText: ""
        property string handle: ""
        property string email: ""
        AppMenuHeader { text: personMenu.titleText }
        AppMenuItem {
            objectName: "review-copy-email"
            visible: !!personMenu.email
            height: visible ? implicitHeight : 0
            text: personMenu.email
            note: I18n.t("review.copy")
            onTriggered: feed.copyIdentity(personMenu.email)
        }
        AppMenuItem {
            objectName: "review-copy-user"
            visible: !!personMenu.handle
            height: visible ? implicitHeight : 0
            text: personMenu.handle
            note: I18n.t("review.copy")
            onTriggered: feed.copyIdentity(personMenu.handle)
        }
    }

    function showActions(source, origin, x, y) {
        if (!origin) return;
        actions.origin = origin;
        actions.popup(source, x, y);
    }
    AppMenu {
        id: actions
        objectName: "review-thread-menu"
        property var origin: null
        readonly property bool validOrigin: !!origin && feed.waits.some(t =>
            t.id === origin.id && t.profileId === origin.profileId && t.mrUrl === origin.mrUrl
            && t.scope === origin.scope && t.last === origin.last && !!t.ignored === !!origin.ignored)
        AppMenuItem {
            objectName: "review-thread-copy"
            text: I18n.t("threads.menu.copy")
            enabled: actions.validOrigin && !!actions.origin.url
            onTriggered: if (actions.validOrigin) AppController.copyMrThreadLink(String(actions.origin.url))
        }
        AppMenuItem {
            objectName: "review-thread-ignore"
            text: I18n.t(actions.origin && actions.origin.ignored ? "threads.menu.unignore" : "threads.menu.ignore")
            enabled: actions.validOrigin
            onTriggered: {
                if (!actions.validOrigin) return;
                const origin = actions.origin;
                if (origin.ignored) AppController.unignoreMrThread(origin.mrUrl, origin.id, origin);
                else AppController.ignoreMrThread(origin.mrUrl, origin.id, origin);
            }
        }
    }

    readonly property var pending: {
        const ids = new Set();
        for (const t of feed.waits)
            if (t.wait === "me" && !t.ignored) ids.add(t.id);
        return ids;
    }
    readonly property var ordered: {
        if (feed.pinnedId) return feed.discussions.filter(t => t.id === feed.pinnedId);
        const mine = [], rest = [], closed = [];
        for (const t of feed.discussions) {
            if (t.resolved) closed.push(t);
            else if (feed.pending.has(t.id)) mine.push(t);
            else rest.push(t);
        }
        return feed.onlyMine && mine.length ? mine : mine.concat(rest, closed);
    }
    readonly property bool canFilter: feed.pending.size > 0 && feed.pending.size < feed.discussions.length
    onCanFilterChanged: if (!canFilter) onlyMine = false
    onOnlyMineChanged: {
        currentIndex = 0;
        positionViewAtBeginning();
    }

    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: !feed.alongside || contentHeight > height + 1
    spacing: Theme.spMd
    cacheBuffer: Theme.px(160)
    model: feed.ordered
    keyNavigationEnabled: true
    keyNavigationWraps: false
    activeFocusOnTab: true
    Accessible.name: I18n.t("review.discuss")
    QQC.ScrollBar.vertical: ThinScrollBar {}

    function reset() {
        feed.expanded = {};
        feed.expandedNotes = {};
        feed.expandedCode = {};
        feed.commentPages = {};
        feed.jump = "";
        feed.onlyMine = false;
        feed.currentIndex = 0;
        feed.positionViewAtBeginning();
    }
    function locate(id) {
        if (!id) return;
        if (!feed.pinnedId && feed.onlyMine && !feed.pending.has(id)) feed.onlyMine = false;
        feed.jump = id;
        Qt.callLater(feed.reveal);
    }
    // Keep the discussion header and button under the pointer. In particular,
    // an older history page arriving later must not scroll the entire feed.
    function showPage(thread, page) {
        const state = {last:thread.last, cursor:thread.before, page:page};
        feed.commentPages = Object.assign({}, feed.commentPages, {[thread.id]:state});
    }
    function historyArrived(thread) {
        const i = feed.ordered.findIndex(t => t.id === thread.id);
        const card = i < 0 ? null : feed.itemAtIndex(i) as ThreadCard;
        if (card && card.thread.id === thread.id && card.controlsInView())
            feed.showPage(thread, card.oldestPage);
    }
    function reveal() {
        if (!feed.jump || !feed.visible || !feed.height) return;
        const i = feed.ordered.findIndex(t => t.id === feed.jump);
        if (i < 0 || i >= feed.count) return;
        feed.jump = "";
        feed.currentIndex = i;
        feed.positionViewAtIndex(i, ListView.Beginning);
    }
    onCountChanged: if (jump) Qt.callLater(feed.reveal)
    onVisibleChanged: if (visible && jump) Qt.callLater(feed.reveal)
    function toggle(map, key) {
        const result = Object.assign({}, map);
        result[key] = !map[key];
        return result;
    }
    function mayReply(thread) {
        return thread.reply === true || (feed.target.provider === "github" && thread.id === "conversation");
    }
    function showEditor(event) {
        const thread = feed.ordered[feed.currentIndex];
        if (!thread || !feed.mayReply(thread) || feed.locked || event.isAutoRepeat) return;
        feed.compose(thread.id);
        event.accepted = true;
    }
    Keys.onReturnPressed: event => feed.showEditor(event)
    Keys.onEnterPressed: event => feed.showEditor(event)

    Text {
        anchors.centerIn: parent
        width: Math.max(0, feed.width - Theme.spXl)
        visible: feed.count === 0
        text: feed.pinnedId && !feed.fetching ? I18n.t("review.threadGone")
              : !feed.target.threadsEnabled ? I18n.t("review.threadsOff")
              : feed.target.threadCount === 0 ? I18n.t("review.noThreads")
              : feed.fetching ? I18n.t("review.loading") : I18n.t("review.threadsUnavailable")
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    delegate: ThreadCard {}
    component ThreadCard: Rectangle {
        id: card
        required property int index
        required property var modelData
        readonly property var thread: modelData
        readonly property bool mine: feed.pending.has(thread.id) && !thread.resolved
        readonly property bool current: feed.selected === thread.id || (feed.activeFocus && ListView.isCurrentItem)
        readonly property bool canReply: feed.mayReply(thread)
        readonly property bool canResolve: feed.target.canReview === true && thread.resolve === true && !thread.resolved
        readonly property bool canReopen: feed.target.canReview === true && thread.reopen === true && !!thread.resolved
        readonly property var previous: {
            const h = feed.history[thread.id];
            return h && h.last === thread.last && h.cursor === thread.before ? h : null;
        }
        readonly property var notes: {
            if (!previous) return thread.notes;
            const present = new Set(thread.notes.map(n => n.id));
            return previous.notes.filter(n => !present.has(n.id)).concat(thread.notes);
        }
        readonly property bool allShown: !!feed.expanded[thread.id]
        readonly property var pageState: feed.commentPages[card.thread.id] || null
        // Compute one snapshot. Separate bindings for size and range can
        // briefly give the Repeater the entire conversation during a change.
        // Only this thread is paged. The ListView still shows all discussions.
        readonly property var visibleMessages: {
            const notes = card.notes;
            const n = notes.length;
            const hidden = card.allShown || n <= 4 ? 0 : n - 3;
            const paged = !hidden && n > feed.pageSize;
            const tail = paged ? Math.min(feed.pageSize,card.thread.notes.length) : n;
            const last = Math.ceil((n-tail) / feed.pageSize);
            const state = card.pageState;
            const page = state && state.last === card.thread.last && state.cursor === card.thread.before
                         ? Math.max(0, Math.min(last, state.page)) : 0;
            const end = page ? n - tail - (page - 1) * feed.pageSize : n;
            const begin = Math.max(0, end - (page ? feed.pageSize : tail));
            const rows = hidden ? [notes[0]].concat(notes.slice(-2)) : paged ? notes.slice(begin,end) : notes;
            return {hidden:hidden, paged:paged, page:page, last:last, begin:begin, end:end, rows:rows};
        }
        readonly property int hiddenCount: visibleMessages.hidden
        readonly property bool paged: visibleMessages.paged
        readonly property int oldestPage: visibleMessages.last
        readonly property int page: visibleMessages.page
        readonly property int begin: visibleMessages.begin
        readonly property int end: visibleMessages.end
        readonly property int unloaded: Math.max(0, (card.thread.count || 0) - card.notes.length)
        function controlsInView() {
            const y = historyControls.mapToItem(feed, 0, 0).y;
            return y + historyControls.height >= 0 && y <= feed.height;
        }
        readonly property string before: feed.target.connected && feed.target.provider === "github"
                && !!feed.target.head && !feed.target.moved && !!thread.last
                && (!thread.reviewHead || thread.reviewHead === feed.target.head)
                ? (previous ? previous.before : String(thread.before || "")) : ""
        readonly property bool moreCode: !!feed.expandedCode[thread.id]
        readonly property var context: {
            if (feed.alongside) return {file:-1, lines:[]};
            const resolve = feed.contextFor;
            return thread.path && typeof resolve === "function" ? resolve(thread, card.moreCode) : {file:-1, lines:[]};
        }
        readonly property bool knownFile: (context.file >= 0 || !!context.canLoad) && !feed.fetching
        readonly property var origin: feed.waits.find(t => t.id === thread.id) || null
        objectName: "review-discussion-" + thread.id
        width: Math.max(0, feed.width - (feed.alongside ? Theme.spSm : Theme.spLg))
        height: block.implicitHeight + 2 * Theme.spLg
        color: card.current && !feed.alongside ? Theme.workFill : Theme.surfaceCard
        radius: Theme.radiusLg
        border.color: feed.activeFocus && ListView.isCurrentItem && AppController.keyboardNavigation ? Theme.focusRing
                      : card.current && !feed.alongside ? Theme.workEdge : Theme.border

        ColumnLayout {
            id: block
            x: feed.pinnedId || feed.width < Theme.px(500) ? Theme.spMd : Theme.spXl
            y: Theme.spLg
            width: Math.max(0, card.width - 2 * x)
            spacing: Theme.spSm

            GridLayout {
                Layout.fillWidth: true
                rowSpacing: Theme.spXs
                columnSpacing: Theme.spSm
                columns: block.width >= Theme.px(560) ? 2 : 1
                visible: !feed.pinnedId || !!card.thread.resolved || card.mine || !!card.context.expandable || !!card.origin
                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.spSm
                    visible: !feed.pinnedId || !!card.thread.resolved || card.mine
                    Icon {
                        name: card.mine ? "message" : card.thread.place ? "doc" : "message"
                        size: Theme.px(14)
                        color: card.mine ? Theme.warning : Theme.textMuted
                        Accessible.ignored: true
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: !feed.pinnedId
                        text: card.thread.place || I18n.t("review.general")
                        textFormat: Text.PlainText
                        font.family: card.thread.place ? Theme.fontMono : Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        color: card.knownFile ? Theme.link : Theme.textMuted
                        font.underline: sourceLink.hovered && card.knownFile
                        elide: Text.ElideLeft
                        ClickArea {
                            id: sourceLink
                            objectName: "review-thread-file-" + card.thread.id
                            enabled: card.knownFile
                            label: I18n.t("review.changes") + " · " + parent.text
                            tip: label
                            onActivated: feed.inspectFile(card.thread)
                        }
                    }
                    Text {
                        visible: !!card.thread.resolved || card.mine
                        text: I18n.t(card.mine ? "review.waiting" : feed.pinnedId ? "review.resolved" : "review.closedShort")
                        textFormat: Text.PlainText
                        color: card.mine ? Theme.warning : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                }
                Flow {
                    Layout.fillWidth: parent.columns === 1
                    Layout.preferredWidth: parent.columns === 1 ? block.width : implicitWidth
                    Layout.maximumWidth: block.width
                    Layout.minimumWidth: 0
                    spacing: Theme.spXs
                    visible: !!card.context.expandable || !!card.origin
                    PillButton {
                        objectName: "review-context-" + card.thread.id
                        visible: !!card.context.expandable
                        small: true
                        text: I18n.t(card.moreCode ? "review.lessContext" : "review.codeContext") + (card.moreCode ? " ▴" : " ▾")
                        actionHint: I18n.t(card.moreCode ? "review.lessCode" : "review.moreCode")
                        onClicked: {
                            feed.expandedCode = Object.assign({}, feed.expandedCode, {[card.thread.id]:!card.moreCode});
                            feed.locate(card.thread.id);
                        }
                    }
                    IconButton {
                        id: more
                        objectName: "review-actions-" + card.thread.id
                        label: I18n.t("review.more")
                        visible: !!card.origin
                        glyph: "⋯"
                        onActivated: feed.showActions(more, card.origin, more.width - actions.width, more.height)
                    }
                }
                TapHandler {
                    acceptedButtons: Qt.RightButton
                    enabled: !!card.origin
                    onTapped: (point, button) => feed.showActions(parent, card.origin, point.position.x, point.position.y)
                }
            }

            Column {
                id: codeSnippet
                Layout.fillWidth: true
                visible: card.context.lines.length > 0
                Repeater {
                    model: card.context.lines
                    delegate: Rectangle {
                        id: excerpt
                        required property var modelData
                        required property int index
                        objectName: "review-snippet-" + card.thread.id + "-" + index
                        width: codeSnippet.width
                        height: Math.max(Theme.px(21), fragment.implicitHeight + 2 * Theme.sp2xs)
                        readonly property color tint: modelData.side === "LEFT" ? Theme.danger
                                : modelData.side === "RIGHT" ? Theme.success : Theme.accent
                        color: modelData.marked ? Theme.withAlpha(tint, 0.19)
                             : modelData.side ? Theme.withAlpha(tint, 0.07) : Theme.bg
                        Rectangle {
                            anchors.left: parent.left
                            height: parent.height
                            width: Theme.px(3)
                            visible: excerpt.modelData.marked
                            color: excerpt.tint
                        }
                        Text {
                            id: gutter
                            width: Theme.px(51)
                            rightPadding: Theme.spMd
                            horizontalAlignment: Text.AlignRight
                            anchors.baseline: fragment.baseline
                            color: excerpt.modelData.marked ? Theme.text : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            textFormat: Text.PlainText
                            text: String(excerpt.modelData.number)
                        }
                        Text {
                            id: fragment
                            wrapMode: card.moreCode ? Text.WrapAnywhere : Text.NoWrap
                            maximumLineCount: card.moreCode ? 4 : 1
                            y: Theme.sp2xs
                            x: gutter.width
                            width: Math.max(0, parent.width - x - Theme.spMd)
                            text: excerpt.modelData.text
                            textFormat: Text.PlainText
                            color: excerpt.modelData.marked ? Theme.text : Theme.code
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                visible: !feed.alongside && (card.context.previous || (!!card.thread.line && !feed.fetching
                         && !card.context.lines.length && !card.context.canLoad))
                text: I18n.t(card.context.previous ? "review.previousCode" : "review.noContext")
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                wrapMode: Text.Wrap
            }

            PillButton {
                objectName: "review-find-source-" + card.thread.id
                visible: !!card.context.canLoad && !card.context.lines.length
                small: true
                enabled: !feed.locked
                text: I18n.t("review.lookFurther")
                onClicked: feed.inspectFile(card.thread)
            }
            Flow {
                id: historyControls
                Layout.fillWidth: true
                spacing: Theme.spXs
                visible: !card.hiddenCount && (card.paged || !!card.before)
                PillButton {
                    objectName: "review-history-" + card.thread.id
                    small: true
                    visible: !!card.before || card.begin > 0
                    enabled: !feed.locked
                    text: card.paged ? "←" : I18n.t("review.earlier")
                    actionHint: I18n.t("review.earlier")
                    Accessible.name: actionHint
                    onClicked: {
                        if (card.begin > 0) {
                            feed.showPage(card.thread, card.page + 1);
                        } else if (card.before) {
                            feed.expanded = Object.assign({}, feed.expanded, {[card.thread.id]: true});
                            feed.earlier(card.thread.id, card.thread.last, card.before);
                        }
                    }
                }
                Text {
                    objectName: "review-message-range-" + card.thread.id
                    visible: card.paged
                    text: (card.unloaded + card.begin + 1) + "–" + (card.unloaded + card.end) +
                          " / " + (card.unloaded + card.notes.length)
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    textFormat: Text.PlainText
                    topPadding: Theme.spXs
                }
                PillButton {
                    objectName: "review-newer-" + card.thread.id
                    small: true
                    visible: card.page > 0
                    enabled: !feed.locked
                    text: "→"
                    actionHint: I18n.t("review.newer")
                    Accessible.name: actionHint
                    onClicked: feed.showPage(card.thread, card.page - 1)
                }
                PillButton {
                    objectName: "review-latest-" + card.thread.id
                    small: true
                    visible: card.page > 1
                    enabled: !feed.locked
                    text: I18n.t("review.latest")
                    onClicked: feed.showPage(card.thread, 0)
                }
            }
            Text {
                visible: !card.before && card.thread.count > card.notes.length
                Layout.fillWidth: true
                text: I18n.t("review.partial").arg(card.notes.length).arg(card.thread.count || 0)
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }

            Repeater {
                model: card.visibleMessages.rows
                delegate: ColumnLayout {
                    id: note
                    required property var modelData
                    required property int index
                    readonly property string raw: String(modelData.body || "")
                    readonly property string noteKey: JSON.stringify([card.thread.id, modelData.id])
                    readonly property bool longBody: raw.length > 560 || raw.split("\n", 7).length > 6
                    readonly property bool folded: longBody && !feed.expandedNotes[noteKey]
                    // Windows' bitmap fallback for inline code is illegible at
                    // fractional DPI. Use the same embedded face as card previews
                    // for simple lines, leave full Markdown to the tracker renderer.
                    readonly property bool inlineCode: !folded && raw.length < 3000 && raw.includes("`")
                        && !/[\n\r[<]/.test(raw) && !raw.includes("```") && !/^\s*(#|>|[-*+] |\d+\.)/.test(raw)
                        && !raw.includes("  ")
                    readonly property string who: modelData.author || "—"
                    Layout.fillWidth: true
                    readonly property int faceSize: block.width > Theme.px(435) ? Theme.px(34) : Theme.px(28)
                    Layout.leftMargin: index && !feed.alongside && block.width > Theme.px(435) ? Theme.px(24) : 0
                    Layout.topMargin: index ? Theme.spXs : 0
                    spacing: Theme.spXs
                    PillButton {
                        objectName: note.index === 1 ? "review-more-notes-" + card.thread.id : ""
                        small: true
                        visible: note.index === 1 && card.hiddenCount > 0
                        text: I18n.t("review.moreReplies").arg(card.hiddenCount)
                        onClicked: feed.expanded = feed.toggle(feed.expanded, card.thread.id)
                    }
                    Item {
                        id: byline
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spXs
                        implicitHeight: Math.max(person.implicitHeight, sentAt.implicitHeight)
                        Item {
                            id: person
                            objectName: "review-person-" + String(note.modelData.id)
                            width: Math.min(identity.implicitWidth, Math.max(0, byline.width
                                - (sentAt.visible ? Math.min(sentAt.implicitWidth + Theme.spMd, Theme.px(136)) : 0)))
                            height: byline.height
                            implicitWidth: identity.implicitWidth
                            implicitHeight: identity.implicitHeight
                            readonly property string title: String(note.modelData.displayName || note.who)
                            readonly property string handle: note.modelData.author ? "@" + note.modelData.author : ""
                            readonly property string email: String(note.modelData.email || "")
                            readonly property string hint: [person.title, person.handle, person.email].filter(Boolean).join(" · ")
                            readonly property color tint: {
                                const key = String(note.modelData.author || person.title);
                                let n = 0;
                                for (let i = 0; i < key.length; ++i) n = (n * 31 + key.charCodeAt(i)) % 360;
                                return Style.quiet ? Theme.textMuted : Qt.hsla(n / 360, 0.48, Theme.dark ? 0.78 : 0.33, 1);
                            }
                            RowLayout {
                                id: identity
                                anchors.fill: parent
                                spacing: Theme.spMd
                                AuthorAvatar {
                                    objectName: "review-avatar-" + String(note.modelData.id)
                                    personName: person.title
                                    implicitWidth: note.faceSize
                                    picture: String(note.modelData.avatar || "")
                                    ink: person.tint
                                    fill: Theme.withAlpha(person.tint, Theme.dark ? 0.16 : 0.12)
                                    surface: card.color
                                }
                                Text {
                                    id: fullName
                                    objectName: "review-name-" + String(note.modelData.id)
                                    text: person.title
                                    textFormat: Text.PlainText
                                    color: personClick.hovered ? Theme.link : Theme.textStrong
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    font.weight: Theme.fwHeading
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    elide: Text.ElideRight
                                }
                                Text {
                                    objectName: "review-contact-" + String(note.modelData.id)
                                    visible: !!text && byline.width > Theme.px(345)
                                    text: person.email && byline.width > Theme.px(440) ? person.email
                                            : person.title !== note.who ? person.handle : ""
                                    textFormat: Text.PlainText
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    Layout.maximumWidth: Math.max(0, byline.width * 0.35)
                                    elide: Text.ElideRight
                                }
                            }
                            ClickArea {
                                id: personClick
                                objectName: "review-person-open-" + String(note.modelData.id)
                                label: person.hint
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                enabled: !!person.handle || !!person.email
                                onActivated: feed.showPerson(person, person.title, person.handle, person.email)
                            }
                        }
                        Text {
                            id: sentAt
                            anchors.left: person.right
                            anchors.leftMargin: Theme.spMd
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!note.modelData.at && byline.width > Theme.px(218)
                            color: Theme.textMuted
                            horizontalAlignment: Text.AlignRight
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            text: visible ? I18n.fmtDateTime(new Date(note.modelData.at), "dayMonth") : ""
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                        }
                    }
                    QQC.TextArea {
                        id: body
                        objectName: "review-message-" + String(note.modelData.id)
                        Layout.leftMargin: note.faceSize + Theme.spMd
                        Layout.fillWidth: true
                        padding: 0
                        background: null
                        readOnly: true
                        activeFocusOnTab: false
                        selectByMouse: true
                        selectByKeyboard: true
                        wrapMode: TextEdit.Wrap
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        color: Theme.text
                        selectionColor: Theme.segmentSelected
                        selectedTextColor: Theme.segmentSelectedText
                        // Only the tracker renderer's sanitized string can use
                        // Markdown mode. A partial preview is always plain text.
                        textFormat: note.inlineCode ? TextEdit.RichText
                                    : !note.folded && note.modelData.markdown !== undefined
                                    ? TextEdit.MarkdownText : TextEdit.PlainText
                        text: note.folded ? (MdPlain.plain(note.raw.slice(0, 900), 128) || note.raw.slice(0, 128))
                              : note.inlineCode ? MdPlain.inlineHtml(note.raw, note.raw.length + 1,
                                    {code:Theme.link, mono:Theme.fontMono, link:Theme.link})
                              : note.modelData.markdown !== undefined ? note.modelData.markdown : note.raw
                        onLinkActivated: link => {
                            if (/^https?:\/\//i.test(String(link))) AppController.openExternalLink(link);
                        }
                        QQC.ToolTip.visible: !!hoveredLink
                        QQC.ToolTip.text: hoveredLink
                        QQC.ToolTip.delay: 450
                        QQC.ContextMenu.menu: TextEditMenu { editor: body }
                        LinkHighlighter {
                            target: body.visible && body.textFormat === TextEdit.MarkdownText ? body.textDocument : null
                            color: Theme.link
                        }
                    }
                    PillButton {
                        objectName: "review-expand-note-" + String(note.modelData.id)
                        Layout.leftMargin: note.faceSize + Theme.spMd
                        visible: note.longBody
                        small: true
                        text: I18n.t(note.folded ? "review.showMessage" : "review.foldMessage")
                        onClicked: feed.expandedNotes = feed.toggle(feed.expandedNotes, note.noteKey)
                    }
                }
            }
            PillButton {
                objectName: "review-continue-" + card.thread.id
                visible: card.page > 0
                enabled: !feed.locked
                small: true
                text: I18n.t("review.newer")
                onClicked: {
                    feed.showPage(card.thread, card.page - 1);
                    feed.locate(card.thread.id);
                }
            }

            // Put actions after the conversation they affect. Changing the
            // code excerpt or loading older replies never duplicates them.
            Rectangle {
                visible: actionRow.visible
                Layout.topMargin: Theme.spXs
                Layout.fillWidth: true
                implicitHeight: 1
                color: Theme.border
            }
            GridLayout {
                id: actionRow
                Layout.fillWidth: true
                visible: card.canReply || card.canResolve || card.canReopen
                rowSpacing: Theme.spXs
                columnSpacing: Theme.spSm
                columns: block.width >= Theme.px(370) ? 2 : 1
                PillButton {
                    objectName: "review-compose-" + card.thread.id
                    visible: card.canReply
                    enabled: !feed.locked
                    small: true
                    text: I18n.t(feed.target.canComment ? "review.answer" : "review.replyDraft")
                    actionHint: feed.target.canComment ? "" : I18n.t(feed.target.writeAvailable ? "review.localOnly" : "review.writesUnavailable")
                    onClicked: feed.compose(card.thread.id)
                }
                PillButton {
                    objectName: "review-resolve-" + card.thread.id
                    visible: card.canResolve
                    Layout.alignment: actionRow.columns > 1 ? Qt.AlignRight : Qt.AlignLeft
                    enabled: !feed.locked && feed.blockedResolution !== card.thread.id
                    text: I18n.t("review.resolveShort")
                    actionHint: I18n.t("review.resolve")
                    small: true
                    onClicked: feed.resolve(card.thread.id)
                }
                PillButton {
                    objectName: "review-reopen-" + card.thread.id
                    visible: card.canReopen
                    Layout.alignment: actionRow.columns > 1 ? Qt.AlignRight : Qt.AlignLeft
                    enabled: !feed.locked && feed.blockedResolution !== card.thread.id
                    text: I18n.t("review.reopenShort")
                    actionHint: I18n.t("review.reopen")
                    small: true
                    onClicked: feed.reopen(card.thread.id)
                }
            }
        }
    }
}
