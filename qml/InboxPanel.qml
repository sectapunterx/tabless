pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "PlainText.js" as MdPlain

// Local actions never call a service. Even opening a notification marks
// only its addressed revision read here.
ColumnLayout {
    id: root
    objectName: "action-inbox"
    spacing: Theme.spMd
    signal openEntry(var item)
    signal configureSource(string provider)
    signal leaveInbox()
    signal showLog()
    signal closeRequested()
    // Size once for the queue. Draining it or typing a filter must not
    // slide the remaining targets under the pointer.
    property int capacity: 0
    readonly property real preferredViewport: Math.max(Theme.px(188), Math.min(Theme.px(720), root.implicitHeight))
    readonly property var notes: !root.reviewing && root.visible && root.items.length > 0 && AppController.mrThreadsRevision >= 0
        ? AppController.inboxThreadContext() : ({})
    property string lastQueue: "active"
    function switchList(choice) {
        if (choice !== "reviews") root.lastQueue = choice;
        root.filter = choice;
        root.focusFirst();
    }
    function stepFilter(group, index, step) {
        const target = group.itemAt((index + step + group.count) % group.count);
        if (!target || !target.visible) return;
        target.clicked();
        target.forceActiveFocus(Qt.TabFocusReason);
    }
    function resume() {
        root.restoreRow();
        if (list.count) list.forceActiveFocus(Qt.TabFocusReason);
        else if (root.query) root.findInPage();
        else root.focusFirst();
    }
    function place() {
        return {filter:root.filter, last:root.lastQueue, role:root.reviewRole, text:reviewSearch.text,
                key:root.chosen, index:root.priorIndex};
    }
    function restorePlace(saved) {
        root.lastQueue = saved.last;
        root.reviewRole = saved.role;
        reviewSearch.text = saved.text;
        root.chosen = saved.key;
        root.priorIndex = saved.index;
        root.restoreRow();
    }
    property var undone: null
    function undoLast() {
        const old = root.undone;
        if (!old) return;
        root.undone = null;
        const live = root.items.find(e => root.keyOf(e) === old.key);
        if (!live || live.settled || (old.snooze ? !live.later : !live.closed)) return;
        const prior = AppController.inboxAction(live.id, live.revision, "restore");
        if (prior.id && old.read) AppController.inboxAction(live.id, live.revision, "read");
        root.chosen = old.key;
        root.resume();
    }
    Timer { id: undoTimer; interval: 8000; onTriggered: root.undone = null }
    function describe(entry) {
        const host = /^https?:\/\/(?:[^/@]+@)?([^/?#]+)/i.exec(String(entry.url || ""));
        const label = String(entry.provider || "").toLowerCase();
        const badge = AppController.providerBadges[label] || {};
        return [badge.name || label, host ? host[1] : "", entry.title, entry.head].filter(Boolean).join(" · ");
    }
    function location(entry) {
        let ref = String(entry.ref || "");
        const project = String(entry.project || "");
        if (!ref && entry.kind === "ci") {
            const m = String(entry.url || "").match(/\/(merge_requests|pull)\/(\d+)/);
            if (m) ref = (m[1] === "pull" ? "#" : "!") + m[2];
        }
        if (project && !ref.startsWith(project)) ref = project + (ref ? " " + ref : "");
        return ref.replace(/(\S)([!#]\d+)$/, "$1 $2");
    }
    function headline(entry, note) {
        if (note.text) return MdPlain.plain(note.text, 210) || entry.title;
        let s = String(entry.title || "");
        const key = root.location(entry).replace(/ ([!#]\d+)$/, "$1");
        if (key && s.startsWith(key + " ")) s = s.slice(key.length).trim();
        return s || (entry.place || root.location(entry));
    }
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
    // A perfectly healthy sync may exclude every PR authored by the
    // person at the keyboard. Explain that only where it affects the result.
    function reviewScope(sources, role) {
        if (!sources.length) return { text:I18n.t("inbox.reviewSetup"), providers:[] };
        const target = role === "all" ? "author" : role === "reviewed" ? "reviewer" : role;
        const missing = sources.filter(s => !s.active || !(s.roles || []).includes(target));
        if (!missing.length) return null;
        const lines = missing.map(s => {
            if (!s.active) return I18n.t("inbox.reviewInactive").arg(s.name);
            if (!(s.roles || []).length) return I18n.t("inbox.reviewNotEnabled").arg(s.name);
            if (target === "author") return I18n.t("inbox.reviewMineOff").arg(s.name);
            return I18n.t("inbox.reviewRoleOff").arg(s.name).arg(I18n.t("settings.int.review.role." + target));
        });
        return { text:lines.join("\n"), providers:missing.map(s => s.provider) };
    }
    readonly property var missingScope: root.reviewing && !root.rows.length && !root.query
        ? root.reviewScope(root.reviews.sources, root.reviewRole) : null
    readonly property string query: reviewSearch.text.trim().toLowerCase()
    readonly property var terms: root.query ? root.query.split(/\s+/) : []
    function matches(item) {
        if (!root.query) return true;
        const note = root.notes[item.id] || {};
        const text = [item.provider, item.url, item.ref, item.title, item.project, item.branch, item.head,
                      note.name, note.login, note.email, note.text,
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
    onRowsChanged: {
        root.capacity = Math.max(root.capacity, Math.min(7, root.rows.length));
        restoreSelection.restart();
    }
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
        else if (!result.id) {
            root.outcome = I18n.t("inbox.oldAction");
            copyNotice.restart();
        } else {
            if (action === "done" || action === "hour" || action === "tomorrow") {
                root.undone = { key:root.keyOf(entry), snooze:action !== "done", read:!!entry.read };
                undoTimer.restart();
            } else if (root.undone && root.undone.key === root.keyOf(entry)) {
                root.undone = null;
            }
            if (!reviewSearch.activeFocus) list.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    Timer {
        id: copyNotice
        interval: 1800
        onTriggered: if (root.outcome === I18n.t("md.link.copied") || root.outcome === I18n.t("inbox.oldAction")) root.outcome = ""
    }
    function checkGithub(entry) {
        root.preview = {};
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
            root.undone = null;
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
              root.remoteDate(root.preview.updated), I18n.t("inbox.wholeThread")].filter(Boolean).join("\n") : ""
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
        if (root.missingScope) sourcePicker.forceActiveFocus(Qt.TabFocusReason);
        else if (!list.count && !root.rows.length) reviewSearch.forceActiveFocus(Qt.TabFocusReason);
        else list.forceActiveFocus(Qt.TabFocusReason);
    }
    function reason(entry) {
        if (entry.kind === "thread") {
            if (entry.reason === "mention") return I18n.t("inbox.mention");
            if (entry.reason === "replied") return I18n.t("inbox.reply");
        }
        if (entry.kind === "ci") return I18n.t(entry.state === "failed" ? "inbox.failed" : "inbox.passed");
        return I18n.t("inbox." + entry.kind);
    }
    function date(value) {
        return value ? I18n.fmtDateTime(new Date(value), "dayMonth") : "";
    }
    function remoteDate(value) {
        const stamp = new Date(value);
        return value && !isNaN(stamp.getTime()) ? I18n.fmtDateTime(stamp, "dayMonthYear") : "";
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
        Layout.minimumWidth: 0
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    // Top-level tabs change what is being read. The lighter controls below
    // filter that list and retain a single Tab stop in each group.
    component Filter: PillButton {
        id: option
        small: true
        activeFocusOnTab: activeFocus || selected
        Accessible.role: Accessible.PageTab
        Accessible.selected: selected
        background: Rectangle {
            radius: Theme.radiusMd
            color: option.selected ? Theme.accentSoft : option.hovered ? Theme.surfaceCardHover : "transparent"
            border.width: option.visualFocus ? 1 : 0
            border.color: Theme.focusRing
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spMd
        Repeater {
            id: tabs
            model: ["queue", "reviews"]
            delegate: PillButton {
                required property string modelData
                id: tab
                required property int index
                readonly property bool requests: modelData === "reviews"
                Layout.minimumWidth: 0
                Layout.maximumWidth: root.width * 0.32
                objectName: "inbox-filter-" + modelData
                selected: requests === root.reviewing
                text: I18n.t(requests ? "inbox.reviews" : "eventLog.tab.inbox")
                padding: Theme.spSm
                leftPadding: Theme.spSm
                rightPadding: Theme.spSm
                activeFocusOnTab: activeFocus || selected
                Accessible.role: Accessible.PageTab
                Accessible.selected: selected
                contentItem: Text {
                    text: tab.text
                    textFormat: Text.PlainText
                    color: tab.selected || tab.hovered ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
                background: Rectangle {
                    color: "transparent"
                    radius: Theme.radiusSm
                    border.width: tab.visualFocus ? 1 : 0
                    border.color: Theme.focusRing
                    Rectangle {
                        visible: tab.selected
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: Theme.px(2)
                        color: Theme.accent
                    }
                }
                onClicked: root.switchList(requests ? "reviews" : root.lastQueue)
                Keys.onLeftPressed: root.stepFilter(tabs, index, -1)
                Keys.onRightPressed: root.stepFilter(tabs, index, 1)
            }
        }
        Caption {
            objectName: "inbox-profile"
            text: AppController.profiles.length > 1
                ? String((AppController.profiles.find(p => p.id === AppController.activeProfileId) || {}).name || "") : ""
            maximumLineCount: 1
            elide: Text.ElideRight
        }
        PillButton {
            objectName: "inbox-log"
            Layout.minimumWidth: Theme.px(32)
            small: true
            text: I18n.t("eventLog.title")
            onClicked: root.showLog()
        }
        IconButton {
            objectName: "inbox-close"
            glyph: "×"
            label: I18n.t("common.close")
            onActivated: root.closeRequested()
        }
    }

    Flow {
        visible: !root.reviewing
        Layout.fillWidth: true
        Layout.preferredHeight: childrenRect.height
        spacing: Theme.spXs
        Repeater {
            id: filters
            model: ["active", "unread", "later", "done"]
            delegate: Filter {
                required property string modelData
                required property int index
                objectName: "inbox-filter-" + modelData
                selected: modelData === root.filter
                width: Math.min(implicitWidth, root.width)
                text: I18n.t("inbox." + modelData)
                onClicked: root.switchList(modelData)
                Keys.onLeftPressed: root.stepFilter(filters, index, -1)
                Keys.onRightPressed: root.stepFilter(filters, index, 1)
            }
        }
    }
    GridLayout {
        visible: root.reviewing
        Layout.fillWidth: true
        columns: root.width < Theme.px(580) ? 1 : 2
        rowSpacing: Theme.spXs
        columnSpacing: Theme.spSm
        Flow {
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.spXs
            Repeater {
                id: roles
                model: ["all", "author", "assignee", "reviewer", "reviewed"]
                delegate: Filter {
                    id: role
                    required property int index
                    required property string modelData
                    objectName: "inbox-role-" + role.modelData
                    width: Math.min(implicitWidth, root.width)
                    selected: role.modelData === root.reviewRole
                    Keys.onLeftPressed: root.stepFilter(roles, role.index, -1)
                    Keys.onRightPressed: root.stepFilter(roles, role.index, 1)
                    text: I18n.t(role.modelData === "all" ? "inbox.topAll" : "settings.int.review.role." + role.modelData)
                    onClicked: { root.reviewRole = role.modelData; root.focusFirst(); }
                }
            }
        }
        PillButton {
            id: sourcePicker
            objectName: "inbox-review-settings"
            Layout.maximumWidth: root.width
            small: true
            text: I18n.t(!root.reviews.sources.length ? "inbox.connectReviews"
                       : root.missingScope && root.missingScope.providers.length === 1
                         && root.reviews.sources.length === 1 && root.reviews.sources[0].active
                       ? "inbox.pickRoles" : "inbox.sources")
            onClicked: {
                const available = root.reviews.sources;
                if (available.length > 1) sourceMenu.popup(sourcePicker, 0, sourcePicker.height);
                else root.configureSource(available.length ? available[0].provider : "");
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
    DesktopField {
        id: reviewSearch
        objectName: "inbox-review-search"
        Layout.fillWidth: true
        placeholderText: I18n.t(root.reviewing ? "inbox.findReview" : "inbox.find")
        leftPadding: searchIcon.x + searchIcon.width + Theme.spSm
        Icon {
            id: searchIcon
            x: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            name: "search"
            size: Theme.iconSize
            color: Theme.textMuted
        }
        rightPadding: clearButton.visible ? clearButton.width + Theme.spSm : Theme.spSm
        Accessible.name: placeholderText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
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
        visible: root.serverBusy || !!root.outcome
        text: root.serverBusy ? I18n.t(root.preview.consent ? "inbox.marking" : "inbox.checking") : root.outcome
        color: Theme.text
    }
    Caption {
        id: emptyMessage
        objectName: "inbox-empty"
        visible: list.count === 0
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        Layout.preferredHeight: Math.max(implicitHeight, Theme.px(78))
        font.pixelSize: Theme.fsMd
        text: root.missingScope ? root.missingScope.text : I18n.t(root.query ? "inbox.noMatches"
            : root.reviewing ? "inbox.emptyReviews" : root.filter === "active" ? "inbox.empty" : "inbox." + root.filter + "Empty")
        color: Theme.text
    }
    ListView {
        id: list
        objectName: "inbox-list"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        Layout.preferredHeight: Math.max(0, Theme.px(80 * Math.max(1, root.capacity))
                - (emptyMessage.visible ? Math.max(emptyMessage.implicitHeight, Theme.px(78)) + root.spacing : 0)
                - (undoRow.visible ? undoRow.implicitHeight + root.spacing : 0))
        model: root.rows
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: true
        pixelAligned: true
        highlightMoveDuration: 0
        QQC.ScrollBar.vertical: ThinScrollBar {}
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.activate(root.rows[currentIndex], "open"); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root.activate(root.rows[currentIndex], "open"); }
        Keys.onLeftPressed: root.reviewing ? root.switchList(root.lastQueue) : root.leaveInbox()
        Keys.onRightPressed: if (!root.reviewing) root.switchList("reviews")
        Keys.onShortcutOverride: event => { if (root.undone && event.matches(StandardKey.Undo)) event.accepted = true; }
        Keys.onPressed: event => {
            if (root.undone && event.matches(StandardKey.Undo)) {
                if (!event.isAutoRepeat) root.undoLast();
                event.accepted = true;
            } else if (root.keyMenu(event, list.currentIndex, list.currentItem)) {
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
            readonly property var note: root.notes[row.entry.id] || ({})
            readonly property bool conversation: !row.review && row.entry.kind === "thread"
            readonly property string titleLine: root.headline(row.entry, row.note)
            readonly property string person: String(row.note.name || row.note.login || row.entry.actor || "")
            readonly property string ref: root.location(row.entry)
            readonly property string contextLine: row.review
                ? [row.ref, root.reviewRole === "all" ? (root.roleLabels(row.entry.roles) || I18n.t("inbox.savedOnly")) : ""]
                     .filter(Boolean).join(" · ")
                : [row.person, root.reason(row.entry)].filter(Boolean).join(" · ")
            readonly property bool failed: row.entry.state === "failed"
            readonly property string attribution: row.review
                ? [row.entry.branch, row.entry.checkFailed ? I18n.t("ci.lastKnown") : ""].filter(Boolean).join(" · ")
                : [row.ref, row.entry.place, row.entry.kind === "ci" && row.entry.head ? row.entry.head.slice(0,8) : ""]
                    .filter(Boolean).join(" · ")
            readonly property string timeLabel: row.review
                ? (row.entry.checked ? root.date(row.entry.checked) : "")
                : root.date(row.note.at || row.entry.at)
            readonly property string quickAction: row.review ? "ci" : row.entry.closed || row.entry.later ? "restore" : "doneHere"
            objectName: "inbox-row-" + index
            width: Math.max(0, list.width - Theme.spSm)
            height: layout.implicitHeight + 2 * Theme.spLg
            color: row.current && list.activeFocus ? Theme.rowHighlight : pointer.containsMouse ? Theme.surfaceCardHover : "transparent"
            radius: Theme.radiusMd
            Accessible.role: Accessible.ListItem
            Accessible.selected: row.current
            Accessible.name: [row.contextLine, row.titleLine, row.attribution].filter(Boolean).join(" ")
            Accessible.description: root.describe(row.entry)
            Rectangle {
                visible: row.index > 0 && !row.current && !pointer.containsMouse
                x: Theme.spMd
                width: Math.max(0, parent.width - 2 * x)
                height: 1
                color: Theme.border
            }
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
                x: Theme.spMd
                y: Theme.spLg
                width: Math.max(0, parent.width - 2 * x)
                spacing: Theme.spLg
                Item {
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: Theme.sp2xs
                    implicitWidth: row.width > Theme.px(460) ? Theme.px(34) : Theme.px(28)
                    implicitHeight: implicitWidth
                    AuthorAvatar {
                        visible: row.conversation && !!row.person
                        anchors.fill: parent
                        surface: row.color.a > 0 ? row.color : Theme.modalFill
                        personName: row.person
                        objectName: "inbox-face-" + row.index
                        picture: visible ? String(row.note.avatar || "") : ""
                        fill: Theme.withAlpha(Theme.accent, 0.18)
                        ink: Theme.text
                    }
                    TicketSource {
                        provider: String(row.entry.provider || "").toLowerCase()
                        visible: !row.conversation || !row.person
                        anchors.centerIn: parent
                        size: Theme.px(20)
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.spXs
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Theme.spSm
                        Rectangle {
                            visible: !row.review && !row.entry.read
                            implicitWidth: Theme.px(6)
                            implicitHeight: implicitWidth
                            radius: width / 2
                            color: row.failed ? Theme.warning : Theme.accent
                        }
                        Caption {
                            objectName: "inbox-context-" + row.index
                            text: row.contextLine
                            color: row.failed && !row.review ? Theme.warning : row.conversation ? Theme.text : Theme.textMuted
                            QQC.ToolTip.visible: truncated && pointer.containsMouse
                            QQC.ToolTip.delay: 600
                            QQC.ToolTip.text: text
                            font.pixelSize: Theme.fsSm
                            font.weight: Theme.fwTitle
                            maximumLineCount: 1
                            elide: Text.ElideRight
                        }
                        Caption {
                            Layout.fillWidth: false
                            Layout.maximumWidth: row.width * 0.24
                            visible: row.timeLabel.length > 0
                            text: row.timeLabel
                            font.pixelSize: Theme.fsXs
                            maximumLineCount: 1
                            elide: Text.ElideRight
                        }
                    }
                    Caption {
                        objectName: "inbox-headline-" + row.index
                        text: row.titleLine
                        color: Theme.text
                        font.pixelSize: Theme.fsMd
                        font.weight: row.entry.read || row.conversation ? Theme.fwBody : Theme.fwHeading
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    RowLayout {
                        visible: row.attribution.length > 0 && row.attribution !== row.titleLine
                        Layout.minimumWidth: 0
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        TicketSource {
                            visible: row.conversation && !!row.person
                            provider: String(row.entry.provider || "").toLowerCase()
                            size: Theme.px(12)
                        }
                        Caption {
                            objectName: "inbox-address-" + row.index
                            text: row.attribution
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.NoWrap
                            elide: Text.ElideMiddle
                        }
                    }
                    Caption {
                        visible: row.entry.later === true
                        text: row.entry.later ? I18n.t("inbox.returns").arg(root.date(row.entry.until)) : ""
                    }
                    Caption {
                        readonly property string updateTime: root.remoteDate(row.entry.remoteRead)
                        visible: !!updateTime
                        text: updateTime ? I18n.t("inbox.githubRead").arg(updateTime) : ""
                    }
                }
                PillButton {
                    objectName: "inbox-" + row.quickAction + "-" + row.index
                    visible: row.width > Theme.px(468) || row.review && row.width > Theme.px(360)
                    Layout.maximumWidth: row.width * 0.26
                    focusPolicy: row.current ? Qt.TabFocus : Qt.NoFocus
                    small: true
                    text: row.review && row.entry.state && row.entry.state !== "unknown"
                        ? I18n.t("ci.state." + row.entry.state) : I18n.t("inbox." + row.quickAction)
                    actionHint: row.review ? root.status(row.entry)
                        : I18n.t(row.quickAction === "restore" ? "inbox.restore" : "inbox.doneHint")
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
                    Accessible.name: actionHint
                    onClicked: {
                        const p = more.mapToItem(root, more.width, more.height);
                        root.menuFor(row.index, p.x, p.y, more.visualFocus);
                    }
                    Keys.onPressed: event => { if (root.keyMenu(event, row.index, more)) event.accepted = true; }
                }
            }
        }
    }
    RowLayout {
        id: undoRow
        visible: !!root.undone
        Layout.fillWidth: true
        Caption {
            text: I18n.t(root.undone && root.undone.snooze ? "inbox.snoozedHere" : "inbox.undoDone")
        }
        PillButton {
            objectName: "inbox-undo"
            small: true
            text: I18n.t("undo.action")
            keyHint: AppController.keyText("Ctrl+Z")
            onClicked: root.undoLast()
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
                note: modelData === "doneHere" ? I18n.t("inbox.menuLocal") : ""
                noteTip: modelData === "copy" && actions.liveEntry ? root.describe(actions.liveEntry)
                    : modelData === "doneHere" ? I18n.t("inbox.local") : ""
                text: modelData === "copy" ? I18n.t("taskcard.copyLink")
                      : modelData === "github" ? I18n.t("inbox.githubAction") : I18n.t("inbox." + modelData)
                onTriggered: root.activate(actions.liveEntry, modelData.replace("Here", ""))
            }
            onObjectAdded: (i, o) => actions.insertItem(i, o)
            onObjectRemoved: (i, o) => actions.removeItem(o)
        }
    }
}
