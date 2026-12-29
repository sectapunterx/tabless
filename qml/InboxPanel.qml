pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// Local actions never call a service. Even opening a notification marks
// only its addressed revision read here.
ColumnLayout {
    id: root
    objectName: "action-inbox"
    spacing: Theme.spSm
    signal openEntry(var item)
    signal configureSource(string provider)
    signal leaveInbox()
    property string filter: "active"
    property string serverId: ""
    property string serverRevision: ""
    property var preview: ({})
    property bool serverBusy: false
    property string outcome: ""
    readonly property bool reviewing: root.filter === "reviews"
    property string reviewRole: "all"
    readonly property var reviews: root.reviewing && root.visible
        && AppController.mrRevision >= 0 && AppController.mrThreadsRevision >= 0
        && AppController.reviewPollingRevision >= 0 && AppController.activeProfileId.length >= 0
        && AppController.appSettingsJson.length >= 0
        ? AppController.inboxReviews() : ({rows:[], sources:[]})
    property var items: AppController.inboxItems
    readonly property string query: reviewSearch.text.trim().toLowerCase()
    readonly property var terms: root.query ? root.query.split(/\s+/) : []
    function matches(item) {
        if (!root.query) return true;
        const text = [item.provider, item.url, item.ref, item.title, item.project, item.branch, item.head,
                      item.actor, item.place, item.state, item.kind, item.taskId, item.pipeline,
                      item.roles ? root.roleLabels(item.roles) : root.reason(item)].filter(Boolean).join(" ").toLowerCase();
        return root.terms.every(term => text.includes(term));
    }
    readonly property var rows: root.reviewing
        ? root.reviews.rows.filter(item => (root.reviewRole === "all" || item.roles.indexOf(root.reviewRole) >= 0)
                                 && root.matches(item))
        : root.items.filter(item => (root.filter === "done" ? item.closed : root.filter === "later" ? item.later :
                              !item.closed && !item.later && (root.filter !== "unread" || !item.read)) && root.matches(item))
    function findInPage() {
        reviewSearch.forceActiveFocus(Qt.ShortcutFocusReason);
        reviewSearch.selectAll();
    }
    function clearFind() {
        if (!reviewSearch.text.length) return false;
        reviewSearch.clear();
        root.findInPage();
        return true;
    }
    onReviewingChanged: {
        reviewSearch.clear();
        root.outcome = "";
    }
    function keyOf(item) {
        return item ? JSON.stringify([item.id, item.revision || ""]) : "";
    }
    // A refresh may reorder the list while someone is reading a notification.
    // The menu keeps an immutable address and actions revalidate it on use.
    property string chosen: ""
    property int priorIndex: 0
    function choose(index) {
        list.currentIndex = Math.max(-1, Math.min(index, list.count - 1));
        root.chosen = root.keyOf(root.rows[list.currentIndex]);
        root.priorIndex = Math.max(0, list.currentIndex);
        if (list.currentIndex >= 0) list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }
    // The host can replace the panel in the same event that updates its
    // rows. A timer owned by this panel cannot outlive the list it restores.
    Timer { id: restoreSelection; interval: 0; onTriggered: root.restoreRow() }
    onRowsChanged: restoreSelection.restart()
    function restoreRow() {
        const pos = root.chosen ? root.rows.findIndex(row => root.keyOf(row) === root.chosen) : -1;
        root.choose(pos >= 0 ? pos : root.priorIndex);
        if (actions.visible && !actions.liveEntry) actions.close();
    }
    function menuFor(index, x, y, keyboard) {
        const item = root.rows[index];
        if (!item || confirmRead.visible || actions.visible) return;
        root.choose(index);
        list.forceActiveFocus(keyboard ? Qt.TabFocusReason : Qt.MouseFocusReason);
        actions.itemKey = root.keyOf(item);
        actions.popup(root, x, y);
        if (keyboard) actions.currentIndex = 0;
    }
    function keyMenu(event: var, index: int, anchor: Item): bool {
        if (event.key !== Qt.Key_Menu && !(event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) return false;
        if (!anchor || index < 0) return false;
        const p = anchor.mapToItem(root, Math.min(anchor.width * 0.6, Theme.px(350)), anchor.height / 2);
        root.menuFor(index, p.x, p.y, true);
        return true;
    }
    function activate(entry, action) {
        if (!entry || !entry.id) return;
        if (action === "copy") {
            if (entry.url) {
                AppController.copyToClipboard(entry.url);
                root.outcome = I18n.t("md.link.copied");
                copyNotice.restart();
            }
            return;
        }
        if (action === "github") {
            if (entry.canReadOnGithub && !root.serverBusy) root.checkGithub(entry);
            return;
        }
        if (root.reviewing) {
            if (!entry.roles || (action !== "open" && action !== "ci")) return;
            const review = AppController.openInboxReview(entry.id, action === "ci" ? "ci" : "review");
            if (review.id) root.openEntry(review);
            return;
        }
        const result = AppController.inboxAction(entry.id, entry.revision, action);
        if (action === "open" && result.id) root.openEntry(result);
        else if (action !== "open" && !reviewSearch.activeFocus) list.forceActiveFocus(Qt.TabFocusReason);
    }
    Timer {
        id: copyNotice
        interval: 1800
        onTriggered: if (root.outcome === I18n.t("md.link.copied")) root.outcome = ""
    }
    function checkGithub(entry) {
        root.serverId = entry.id;
        root.serverRevision = entry.revision;
        root.serverBusy = true;
        root.outcome = "";
        AppController.inboxNotification(root.serverId, root.serverRevision, "");
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            confirmRead.close();
            root.serverId = "";
            root.serverBusy = false;
            root.outcome = "";
            reviewSearch.clear();
        }
        function onInboxNotificationResult(id: string, revision: string, preview: var, message: string) {
            if (id !== root.serverId || revision !== root.serverRevision) return;
            root.serverBusy = false;
            root.preview = preview;
            root.outcome = message;
            if (preview.consent && root.visible) confirmRead.open();
        }
    }
    SmallDialog {
        id: confirmRead
        objectName: "inbox-github-confirm"
        title: I18n.t("inbox.confirmRead")
        eyebrow: String(root.preview.subject || "")
        fact: root.preview.consent ? [root.preview.title, "GitHub #" + root.preview.thread,
                                     root.preview.updated, I18n.t("inbox.wholeThread")].join("\n") : ""
        onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: confirmRead.close()
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                primary: true
                onClicked: confirmRead.close()
            },
            PillButton {
                objectName: "inbox-github-send"
                text: I18n.t("inbox.markRead")
                enabled: !root.serverBusy && !!root.preview.consent && AppController.inboxItems.some(e =>
                    e.id === root.serverId && e.revision === root.serverRevision && e.canReadOnGithub)
                onClicked: {
                    confirmRead.close();
                    root.serverBusy = true;
                    AppController.inboxNotification(root.serverId, root.serverRevision, root.preview.consent);
                }
            }
        ]
    }
    function focusFirst() {
        root.choose(0);
        list.forceActiveFocus(Qt.TabFocusReason);
    }
    function reason(entry) {
        if (entry.kind === "thread") {
            if (entry.reason === "mention") return I18n.t("inbox.mention");
            if (entry.reason === "replied") return I18n.t("inbox.reply");
        }
        if (entry.kind === "ci") return I18n.t(entry.state === "failed" ? "inbox.failed" : "inbox.passed");
        return I18n.t("inbox." + entry.kind);
    }
    function sourceName(entry) {
        const url = String(entry.url || "");
        const host = /^https?:\/\/(?:[^/@]+@)?([^/?#]+)/i.exec(url);
        const provider = String(entry.provider || "").toLowerCase();
        const badge = AppController.providerBadges[provider] || {};
        return [host ? host[1] : badge.name || provider, entry.project].filter(Boolean).join("  /  ");
    }
    function date(value) {
        return value ? I18n.fmtDateTime(new Date(value), "dayMonth") : "";
    }
    function roleLabels(roles) {
        return Array.from(roles || []).map(role => I18n.t("settings.int.review.role." + role)).join(" · ");
    }
    function status(entry) {
        const checked = entry.checked && !isNaN(new Date(entry.checked).getTime())
            ? I18n.t("ci.checked").arg(root.date(entry.checked)) : I18n.t("ci.saved");
        const age = Date.now() - new Date(entry.checked).getTime();
        const cached = entry.checkFailed || !entry.checked || !isFinite(age) || age < 0 || age > 300000;
        return [entry.branch, cached ? I18n.t("ci.lastKnown") : "", I18n.t("ci.state." + (entry.state || "unknown")),
                entry.pipeline ? "#" + entry.pipeline : "", checked].filter(Boolean).join(" · ");
    }
    component Caption: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    Flow {
        Layout.fillWidth: true
        Layout.preferredHeight: childrenRect.height
        spacing: Theme.spXs
        Repeater {
            model: ["active", "unread", "later", "done", "reviews"]
            delegate: PillButton {
                required property string modelData
                objectName: "inbox-filter-" + modelData
                small: true
                selected: modelData === root.filter
                text: I18n.t("inbox." + modelData)
                onClicked: { root.filter = modelData; root.focusFirst(); }
            }
        }
    }
    RowLayout {
        visible: root.reviewing
        Layout.fillWidth: true
        Caption {
            objectName: "inbox-profile"
            color: Theme.text
            text: root.reviewing ? I18n.t("inbox.openReviews").arg(root.reviews.name || root.reviews.profile) : ""
            maximumLineCount: 1
            elide: Text.ElideRight
        }
        PillButton {
            id: sourcePicker
            objectName: "inbox-review-settings"
            small: true
            text: I18n.t("inbox.sources")
            onClicked: {
                if (root.reviews.sources.length) sourceMenu.popup(sourcePicker, 0, sourcePicker.height);
                else root.configureSource("");
            }
        }
        AppMenu {
            id: sourceMenu
            Instantiator {
                model: root.reviews.sources
                delegate: AppMenuItem {
                    required property var modelData
                    objectName: "inbox-review-settings-" + modelData.provider
                    text: [modelData.name, modelData.project].filter(Boolean).join(" · ")
                    note: modelData.active ? (root.roleLabels(modelData.roles) || I18n.t("settings.off")) : I18n.t("inbox.savedOnly")
                    noteTip: [modelData.site, I18n.t("inbox.reviewScope").arg(modelData.name)].filter(Boolean).join(" · ")
                    onTriggered: root.configureSource(modelData.provider)
                }
                onObjectAdded: (i, o) => sourceMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => sourceMenu.removeItem(o)
            }
        }
    }
    Flow {
        visible: root.reviewing
        Layout.fillWidth: true
        Layout.preferredHeight: childrenRect.height
        spacing: Theme.spXs
        Repeater {
            model: ["all", "author", "assignee", "reviewer", "reviewed"]
            delegate: PillButton {
                id: role
                required property string modelData
                objectName: "inbox-role-" + role.modelData
                small: true
                selected: role.modelData === root.reviewRole
                text: I18n.t(role.modelData === "all" ? "eventLog.tab.all" : "settings.int.review.role." + role.modelData)
                onClicked: { root.reviewRole = role.modelData; root.focusFirst(); }
            }
        }
    }
    DesktopField {
        id: reviewSearch
        objectName: "inbox-review-search"
        Layout.fillWidth: true
        placeholderText: I18n.t(root.reviewing ? "inbox.findReview" : "inbox.find")
        rightPadding: clearButton.visible ? clearButton.width + Theme.spSm : Theme.spSm
        Accessible.name: placeholderText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.text
        placeholderTextColor: Theme.textMuted
        background: FieldFrame { color: "transparent" }
        onAccepted: root.activate(root.rows[0], "open")
        onTextChanged: {
            root.chosen = "";
            root.priorIndex = 0;
        }
        Keys.onDownPressed: root.focusFirst()
        PillButton {
            id: clearButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            small: true
            visible: reviewSearch.text.length > 0
            text: "×"
            actionHint: I18n.t("docs.search.clear")
            onClicked: root.clearFind()
        }
    }
    Caption {
        visible: !!AppController.inboxError
        text: AppController.inboxError
        color: Theme.warning
    }
    Caption {
        visible: !root.reviewing
        text: I18n.t("inbox.local")
    }
    Caption {
        visible: root.serverBusy || !!root.outcome
        text: root.serverBusy ? I18n.t("inbox.checking") : root.outcome
        color: Theme.text
    }
    Caption {
        objectName: "inbox-empty"
        visible: list.count === 0
        text: I18n.t(root.query ? "inbox.noMatches" : "inbox.empty")
        color: Theme.text
    }
    ListView {
        id: list
        objectName: "inbox-list"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        Layout.preferredHeight: Theme.px(root.reviewing ? 282 : 365)
        model: root.rows
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: true
        highlightMoveDuration: 0
        QQC.ScrollBar.vertical: ThinScrollBar {}
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.activate(root.rows[currentIndex], "open"); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root.activate(root.rows[currentIndex], "open"); }
        Keys.onLeftPressed: root.leaveInbox()
        Keys.onPressed: event => {
            if (root.keyMenu(event, list.currentIndex, list.currentItem)) {
                event.accepted = true;
            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down
                       || event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                if (event.key === Qt.Key_Up && currentIndex <= 0) root.findInPage();
                else root.choose(event.key === Qt.Key_Home ? 0 : event.key === Qt.Key_End ? count - 1
                               : currentIndex + (event.key === Qt.Key_Up ? -1 : 1));
                event.accepted = true;
            }
        }
        delegate: Rectangle {
            id: row
            required property var modelData
            required property int index
            readonly property var entry: row.modelData
            readonly property bool review: !!row.entry.roles
            readonly property bool current: ListView.isCurrentItem
            readonly property string titleLine: [row.entry.ref, row.entry.title, row.entry.head ? row.entry.head.slice(0,12) : ""]
                                                .filter(Boolean).join(" · ")
            readonly property string contextLine: row.review
                ? (root.roleLabels(row.entry.roles) || I18n.t("inbox.savedOnly"))
                : [row.entry.read ? "" : "●", root.reason(row.entry), row.entry.actor,
                   row.entry.place, root.date(row.entry.at)].filter(Boolean).join(" · ")
            readonly property string quickAction: row.review ? "ci" : row.entry.closed || row.entry.later ? "restore" : "doneHere"
            objectName: "inbox-row-" + index
            width: list.width - Theme.spSm
            height: layout.implicitHeight + 2 * Theme.spSm
            color: row.current && list.activeFocus ? Theme.rowHighlight : pointer.containsMouse ? Theme.surfaceCardHover : "transparent"
            radius: Theme.radiusSm
            Accessible.role: Accessible.ListItem
            Accessible.name: row.contextLine + " " + row.titleLine
            Accessible.onPressAction: root.activate(row.entry, "open")
            MouseArea {
                id: pointer
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton) {
                        const p = pointer.mapToItem(root, mouse.x, mouse.y);
                        root.menuFor(row.index, p.x, p.y, false);
                    } else {
                        root.choose(row.index);
                        root.activate(row.entry, "open");
                    }
                }
            }
            RowLayout {
                id: layout
                x: Theme.spSm
                y: Theme.spSm
                width: parent.width - 2 * Theme.spSm
                spacing: Theme.spMd
                TicketSource {
                    provider: String(row.entry.provider || "").toLowerCase()
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: Theme.sp2xs
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.sp2xs
                    Caption {
                        text: row.contextLine
                        color: row.entry.read ? Theme.textMuted : Theme.accent
                        font.pixelSize: Theme.fsXs
                        font.weight: Theme.fwTitle
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    Caption {
                        text: row.titleLine
                        color: Theme.text
                        font.pixelSize: Theme.fsMd
                        font.weight: row.entry.read ? Theme.fwBody : Theme.fwTitle
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    Caption {
                        text: root.sourceName(row.entry)
                        visible: text.length > 0
                        font.pixelSize: Theme.fsXs
                        wrapMode: Text.NoWrap
                        elide: Text.ElideMiddle
                    }
                    Caption {
                        visible: row.review
                        text: row.review ? root.status(row.entry) : ""
                        color: row.entry.state === "failed" ? Theme.warning : Theme.textMuted
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    Caption {
                        visible: row.entry.later === true
                        text: row.entry.later ? I18n.t("inbox.returns").arg(root.date(row.entry.until)) : ""
                    }
                    Caption {
                        visible: !!row.entry.remoteRead
                        text: row.entry.remoteRead ? I18n.t("inbox.githubRead").arg(row.entry.remoteRead) : ""
                    }
                }
                PillButton {
                    objectName: "inbox-" + row.quickAction + "-" + row.index
                    visible: row.width > Theme.px(468)
                    focusPolicy: row.current ? Qt.TabFocus : Qt.NoFocus
                    small: true
                    text: I18n.t("inbox." + row.quickAction)
                    onClicked: {
                        root.choose(row.index);
                        root.activate(row.entry, row.quickAction.replace("Here", ""));
                    }
                }
                PillButton {
                    id: more
                    objectName: "inbox-more-" + row.index
                    focusPolicy: row.current ? Qt.TabFocus : Qt.NoFocus
                    small: true
                    contentItem: Icon { name: "more"; color: more.hovered ? Theme.text : Theme.textMuted; size: Theme.px(14) }
                    actionHint: I18n.t("inbox.actions")
                    onClicked: {
                        const p = more.mapToItem(root, more.width, more.height);
                        root.menuFor(row.index, p.x, p.y, more.visualFocus);
                    }
                    Keys.onPressed: event => { if (root.keyMenu(event, row.index, more)) event.accepted = true; }
                }
            }
        }
    }
    AppMenu {
        id: actions
        objectName: "inbox-actions"
        property string itemKey
        readonly property var liveEntry: itemKey ? root.rows.find(row => root.keyOf(row) === actions.itemKey) || null : null
        readonly property bool triage: !!liveEntry && !root.reviewing && !liveEntry.closed && !liveEntry.later
        onClosed: itemKey = ""
        Instantiator {
            model: ["open", "ci", "readHere", "unreadHere", "hour", "tomorrow", "doneHere", "restore", "copy", "github"]
            delegate: AppMenuItem {
                required property string modelData
                objectName: "inbox-action-" + modelData
                visible: {
                    const e = actions.liveEntry;
                    if (!e) return false;
                    if (modelData === "open") return true;
                    if (modelData === "copy") return !!e.url;
                    if (modelData === "ci") return root.reviewing;
                    if (modelData === "github") return !root.reviewing && e.canReadOnGithub === true;
                    if (modelData === "restore") return !root.reviewing && !actions.triage;
                    if (modelData === "unreadHere") return actions.triage && !!e.read;
                    if (modelData === "readHere") return actions.triage && !e.read;
                    return actions.triage;
                }
                height: visible ? implicitHeight : 0
                enabled: modelData !== "github" || !root.serverBusy
                keyText: modelData === "open" ? "Enter" : ""
                text: modelData === "copy" ? I18n.t("taskcard.copyLink")
                      : modelData === "github" ? I18n.t("inbox.githubAction") : I18n.t("inbox." + modelData)
                onTriggered: root.activate(actions.liveEntry, modelData.replace("Here", ""))
            }
            onObjectAdded: (i, o) => actions.insertItem(i, o)
            onObjectRemoved: (i, o) => actions.removeItem(o)
        }
    }
}
