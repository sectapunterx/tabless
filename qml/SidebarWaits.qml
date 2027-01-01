pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp
import "ReviewAddress.js" as ReviewAddress

// "Ждут меня  5" in the sidebar (dogfood 2026-10-21 item 2, the look of
// 2026-10-22), above "Кому написать": the merge / pull requests where
// someone waits for me — a review asked, a thread whose last word is not
// mine, an @mention — the longest wait first. A row: the title with how
// long on its right ("5 дн", the oldest reason's), then in grey the number
// and why ("!2342 · ✕ CI · ответить в 3 тредах", the ✕ the only colour).
// Three rows, then "+ ещё 2".
//
// Under the pointer or the keyboard a row shows its card beside the
// sidebar: the request and its ticket, each reason with its age, and the
// keys. Enter (or a click) opens the task here — the thread when the
// request has no card; Shift+Enter the card too; t the waiting thread on
// the forge; c i the CI that failed; i or the middle button sets the
// waiting thread aside (it comes back when someone writes in it); the right
// button or the menu key is the menu; s (Classic Ctrl+Shift+S, the keys
// that schedule a task) puts the row off until tomorrow's workday, Undo
// brings it back. Up / Down walk the rows. Nothing is ever sent to the
// forge.
//
// The list cleans itself (dogfood 2026-10-22, Hints.dc.html): after a
// successful sync a row whose every reason resolved is struck through,
// fades and goes; "ушло 2 сегодня · показать" under the rows lists what
// went today, dimmed, each with "вернуть"; "синх 14:32" is the last sync
// that landed. A request that could not be read keeps its row.
ColumnLayout {
    id: root
    objectName: "sidebar-waits"
    spacing: Theme.sp2xs

    // The request's card in Tabless (a task id).
    signal taskRequested(string id)

    // Three rows until "показать"; all of them in the folded sidebar's popover.
    property int limit: 3
    property bool showAll: false
    // The flyout supplies its own heading and scrolls the complete list.
    property bool inPopover: false
    property bool expandable: !inPopover
    property bool showAge: true
    onVisibleChanged: {
        if (!root.visible) {
            root.hidePreview();
            if (root._menuVisible) root._menu.close();
            root.showGone = false;
            // The open list already supplied the badge for this revision.
            if (root.inPopover) root._details = null;
        } else if (root.inPopover) {
            root.refresh();
        }
    }
    // A narrow sidebar (SidebarWidth sheet): each row is its number and
    // reason, "!2342 · ✕ CI · 5 дн"; the title is in the tooltip and the
    // row's spoken name.
    property bool narrow: false
    // Where the row's card goes: beside the sidebar (the sidebar's width).
    property real cardX: root.width + Theme.spSm

    // The collapsed sidebar decides whether to show the section from
    // hasAny, including when there's only history. Keep that value
    // independent of the visible binding that controls the rows.
    property bool _ready: false
    property var _details: null
    property int liveCount: 0
    property bool hasAny: false
    readonly property var rows: root._details ? root._details.rows : []
    readonly property var gone: root._details ? root._details.gone : []
    readonly property var syncedAt: root._details ? root._details.syncedAt : null
    function refresh() {
        if (!root._ready) return;
        if (root.inPopover && !root.visible) {
            root._details = null;
            const summary = AppController.mrWaitSummary();
            root.liveCount = summary.liveCount;
            root.hasAny = summary.hasAny;
            return;
        }
        const current = AppController.mrWaitRows();
        const history = AppController.mrWaitsGoneToday();
        root._details = { rows: current, gone: history, syncedAt: AppController.mrWaitsSyncedAt() };
        root.liveCount = current.filter(r => !r.leaving).length;
        root.hasAny = current.length > 0 || history.length > 0;
    }
    Component.onCompleted: {
        root._ready = true;
        root.refresh();
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root.hidePreview();
            if (root._menuVisible) root._menu.close();
            root.showGone = false;
            root._focusAfter = -1;
            root.refresh();
        }
        function onMrThreadsChanged() { root.refresh(); }
        // CI and translated ages affect the card, never the badge.
        function onMrRevisionChanged() { if (root.visible && root.rows.length) root.refresh(); }
        function onAppSettingsJsonChanged() { root.refresh(); }
        function onLanguageChanged() { if (root._details) root.refresh(); }
    }
    // "· 2 ч" ages.
    Timer {
        interval: 60 * 1000
        running: root.visible && AppController.appActive
        repeat: true
        onTriggered: root.refresh()
    }
    function source(r) { return ReviewAddress.project(r); }
    function fullSource(r) { return ReviewAddress.fullSource(r); }
    function matches(a, b) {
        return !!a && !!b && a.profileId === b.profileId && a.scope === b.scope
            && a.provider === b.provider && a.url === b.url && a.taskId === b.taskId;
    }
    function valid(r, thread) {
        const live = root.rows.filter(current => root.matches(current, r));
        const fits = live.length === 1 && (!r.profileId || r.profileId === AppController.activeProfileId)
            && (!thread || (live[0].threads || []).some(t => t.id === thread.id && t.last === thread.last));
        root.hidePreview();
        if (!fits) AppController.showToast(I18n.t("waits.changed"));
        return fits;
    }
    readonly property bool synced: root.syncedAt instanceof Date && !isNaN(root.syncedAt.getTime())
    property bool showGone: false
    readonly property var shownRows: !root.expandable || root.showAll || root.rows.length <= root.limit
                                     ? root.rows : root.rows.slice(0, root.limit)
    visible: root.inPopover || root.hasAny

    // "CI · ответить в 3 тредах · просят твоё ревью" without the ✕ (drawn
    // apart) and without the age (on the title's line).
    function reasonText(r) {
        if (r.leaving) return I18n.t("waits.why." + (r.why || "resolved"));
        const parts = [];
        if (r.ci === "failed") parts.push("CI");
        if ((r.count || 0) === 1) parts.push(I18n.t("waits.thread"));
        else if ((r.count || 0) > 1) parts.push(I18n.count(r.count, "waits.threadsShort"));
        if (r.review) parts.push(I18n.t("waits.reviewYou"));
        return parts.join(" · ");
    }
    function hasCard(r) { return String(r.taskId || "").length > 0; }
    function firstThread(r) { return r.threads && r.threads.length > 0 ? r.threads[0] : null; }
    property var viewer: null
    Component { id: viewerComponent; ReviewDialog {} }
    function selectReview(r) {
        return ReviewAddress.select(AppController, r);
    }
    function openThread(r) {
        const t = root.firstThread(r);
        if (root.valid(r, t) && !ReviewAddress.open(AppController, r, root, viewerComponent, t, false))
            AppController.showToast(I18n.t("waits.changed"));
    }
    function copyLink(r) {
        const thread = root.firstThread(r);
        if (!root.valid(r, thread)) return;
        const live = root.rows.find(row => root.matches(row, r));
        const note = thread && live.threads.find(t => t.id === thread.id && t.last === thread.last);
        const link = String(note ? note.url : live.url).replace(/^(https?:\/\/)[^/?#]*@/i, "$1");
        if (!ReviewAddress.host({url: link}) || (note && !AppController.copyMrThreadLink(link))) {
            AppController.showToast(I18n.t("waits.changed"));
            return;
        }
        if (!note) {
            AppController.copyToClipboard(link);
            AppController.showToast(I18n.t("md.link.copied"));
        }
    }
    function openCard(r) {
        if (root.valid(r) && root.selectReview(r)) root.taskRequested(r.taskId);
    }
    // Enter: the task here; a request with no card opens its thread.
    function openRow(r) {
        if (root.hasCard(r)) root.openCard(r);
        else root.openThread(r);
    }
    function ignoreThread(r, index, keepFocus) {
        const t = root.firstThread(r);
        if (!t || !root.valid(r, t)) return false;
        if (keepFocus) root._focusAfter = index;
        const ok = AppController.ignoreMrThread(String(r.url || ""), String(t.id || ""), {
            url: r.url, profileId: r.profileId, provider: r.provider, scope: r.scope, id: t.id, last: t.last
        });
        if (keepFocus) Qt.callLater(root._settleFocus);
        return ok;
    }
    // "Отложить до завтра": off the list until tomorrow's workday; Undo
    // (the toast, Ctrl+Z) brings it back.
    function snoozeRow(r, index, keepFocus) {
        if (r.leaving || !root.valid(r)) return false;
        if (keepFocus) root._focusAfter = index;
        const ok = AppController.snoozeMrWait(String(r.url || ""), r);
        if (keepFocus) Qt.callLater(root._settleFocus);
        return ok;
    }
    function openCi(r, anchor) {
        if (r.ci !== "failed" || !root.valid(r) || !root.selectReview(r)) return false;
        return ciLoader.openAt(anchor, r.taskId);
    }
    signal focusRowRequested(int index)
    property int _focusAfter: -1
    function _settleFocus() {
        if (root._focusAfter < 0) return;
        const at = Math.min(root._focusAfter, rep.count - 1);
        root._focusAfter = -1;
        if (root.visible && at >= 0) root.focusRowRequested(at);
    }

    // The CI that failed, from the row (the board's c i): the card's own
    // popover, under the row.
    CiPopoverHost { id: ciLoader }

    // The row under the pointer or the keyboard, and its card beside the
    // sidebar. The pointer opens it after a moment, the keyboard at once;
    // it goes when neither is on a row.
    property int detailIndex: -1
    readonly property var detailRow: root.detailIndex >= 0 && root._detailAnchor
        && root.matches(root._detailAnchor.modelData, root.shownRows[root.detailIndex])
        ? root.shownRows[root.detailIndex] : null
    property WaitRow _detailAnchor: null
    // Rows under the pointer or the keyboard right now.
    // Prefer the side of the list facing the workspace. On a narrow screen
    // use the space below or above the row, leaving the action under the pointer.
    function previewPosition(anchor: Item, w: real, h: real): var {
        if (!anchor || !anchor.Window.window || w <= 0 || h <= 0) return null;
        const p = anchor.mapToItem(null, 0, 0);
        const margin = Theme.spSm;
        const x = root.cardX - anchor.mapToItem(root, 0, 0).x;
        const right = anchor.Window.width - margin - p.x - w;
        const left = margin - p.x;
        if (x >= left && x <= right && (x >= anchor.width || x + w <= 0)) return Qt.point(x, 0);
        if (anchor.width + margin <= right) return Qt.point(anchor.width + margin, 0);
        if (-w - margin >= left) return Qt.point(-w - margin, 0);
        const within = Math.max(left, Math.min(0, right));
        if (p.y + anchor.height + h + 2 * margin <= anchor.Window.height)
            return Qt.point(within, anchor.height + margin);
        if (p.y - h >= 2 * margin) return Qt.point(within, -h - margin);
        return null;
    }
    function rowActive(index: int, anchor: Item, byKeyboard: bool) {
        if (!root.visible || root._menuVisible || !anchor) return;
        root._detailAnchor = anchor;
        closeTimer.stop();
        if (byKeyboard) {
            openTimer.stop();
            root.detailIndex = index;
        } else {
            openTimer.pending = index;
            if (root.detailIndex >= 0) root.detailIndex = index;
            else openTimer.restart();
        }
    }
    function rowIdle(index) {
        if (openTimer.pending === index) openTimer.stop();
        closeTimer.restart();
    }
    Timer {
        id: openTimer
        property int pending: -1
        interval: 400
        onTriggered: if (!root._menuVisible && root._detailAnchor && root._detailAnchor.active)
            root.detailIndex = openTimer.pending
    }
    Timer {
        id: closeTimer
        interval: 150
        onTriggered: if ((!root._detail || !root._detail.pointed) && (!root._detailAnchor || !root._detailAnchor.active))
            root.hidePreview()
    }
    function hidePreview() {
        openTimer.stop();
        closeTimer.stop();
        root.detailIndex = -1;
        root._detailAnchor = null;
    }
    onShownRowsChanged: {
        if (root.detailIndex >= 0 && !root.matches(root._detailAnchor && root._detailAnchor.modelData, root.shownRows[root.detailIndex]))
            root.hidePreview();
        if (root._menuVisible && !root.shownRows.some(r => root.matches(r, root._menu.target))) root._menu.close();
    }

    // Keep counters live without building previews for hidden lists or
    // for rows the pointer just passes over on its way to another control.
    property WaitDetailCard _detail: null
    onDetailRowChanged: {
        if (root.detailRow && !root._detail)
            root._detail = detailFactory.createObject(root) as WaitDetailCard;
    }
    Component {
        id: detailFactory
        WaitDetailCard {
            parent: root._detailAnchor || root
            row: root.detailRow
            placement: row ? root.previewPosition(root._detailAnchor, width, height) : null
            source: root.fullSource(root.detailRow)
            visible: root.visible && !!placement && !root._menuVisible
            onPointedChanged: {
                if (pointed) closeTimer.stop();
                else if (!root._detailAnchor || !root._detailAnchor.active) closeTimer.restart();
            }
            onActionRequested: action => {
                const target = root.detailRow, at = root.detailIndex, anchor = root._detailAnchor;
                if (!target || !anchor || root._menuVisible) return;
                if (action === "task") root.openCard(target);
                else if (action === "thread") root.openThread(target);
                else if (action === "ci") root.openCi(target, anchor);
                else if (action === "snooze") root.snoozeRow(target, at, true);
            }
        }
    }

    // The row's menu (right button, the menu key).
    property var _menu: null
    readonly property bool _menuVisible: !!root._menu && root._menu.visible
    Component {
        id: menuFactory
        AppMenu {
            id: rowMenu
            objectName: "sidebar-wait-menu"
            property var target: null
            property int targetIndex: -1
            property Item anchor: null
            readonly property bool card: rowMenu.target !== null && root.hasCard(rowMenu.target)
            readonly property bool thread: rowMenu.target !== null && root.firstThread(rowMenu.target) !== null
            readonly property bool ci: rowMenu.target !== null && rowMenu.card && rowMenu.target.ci === "failed"
            readonly property bool snoozable: rowMenu.target !== null && !rowMenu.target.leaving
            AppMenuHeader {
                text: rowMenu.target ? [rowMenu.target.ref, root.fullSource(rowMenu.target)].filter(Boolean).join(" · ") : ""
            }
            AppMenuItem {
                objectName: "sidebar-wait-menu-task"
                visible: rowMenu.card
                height: visible ? implicitHeight : 0
                text: I18n.t("waits.menu.task")
                keyText: "Enter"
                onTriggered: root.openCard(rowMenu.target)
            }
            AppMenuItem {
                objectName: "sidebar-wait-menu-thread"
                text: rowMenu.thread ? I18n.t("waits.discuss") : I18n.t("waits.request")
                keyText: rowMenu.thread ? "t" : ""
                onTriggered: root.openThread(rowMenu.target)
            }
            AppMenuItem {
                objectName: "sidebar-wait-menu-copy"
                text: rowMenu.thread ? I18n.t("waits.copyThread") : I18n.t("waits.copyRequest")
                keyText: AppController.keyText("Ctrl+C")
                onTriggered: root.copyLink(rowMenu.target)
            }
            AppMenuItem {
                objectName: "sidebar-wait-menu-ci"
                visible: rowMenu.ci
                height: visible ? implicitHeight : 0
                text: I18n.t("waits.menu.ci")
                keyText: I18n.shortcut("board.ciPopover")
                onTriggered: root.openCi(rowMenu.target, rowMenu.anchor)
            }
            AppMenuSeparator { visible: rowMenu.thread; height: visible ? implicitHeight : 0 }
            AppMenuItem {
                objectName: "sidebar-wait-menu-ignore"
                visible: rowMenu.thread
                height: visible ? implicitHeight : 0
                text: I18n.t("threads.menu.ignore")
                keyText: I18n.t("threads.ignoreKeys")
                onTriggered: root.ignoreThread(rowMenu.target, rowMenu.targetIndex, false)
            }
            AppMenuItem {
                objectName: "sidebar-wait-menu-snooze"
                visible: rowMenu.snoozable
                height: visible ? implicitHeight : 0
                text: I18n.t("waits.menu.snooze")
                keyText: I18n.shortcut("task.schedule")
                onTriggered: root.snoozeRow(rowMenu.target, rowMenu.targetIndex, false)
            }
        }
    }
    function openMenu(r, index, anchor, x, y) {
        root.hidePreview();
        if (!root._menu) root._menu = menuFactory.createObject(root);
        if (!root._menu) return;
        root._menu.target = r;
        root._menu.targetIndex = index;
        root._menu.anchor = anchor;
        root._menu.popup(anchor, x, y);
    }

    Text {
        objectName: "sidebar-waits-empty"
        visible: root.inPopover && root.rows.length === 0
        Layout.fillWidth: true
        Layout.margins: Theme.spMd
        text: I18n.t("sidebar.waitsEmpty")
        wrapMode: Text.Wrap
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }

    // "Ждут меня   5"
    Item {
        objectName: "sidebar-waits-head"
        visible: !root.inPopover
        Layout.fillWidth: true
        implicitHeight: waitsHead.implicitHeight + Theme.spMd
        Text {
            id: waitsHead
            anchors.left: parent.left; anchors.leftMargin: Theme.spMd
            anchors.top: parent.top
            textFormat: Text.PlainText
            text: I18n.t("waits.title")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            objectName: "sidebar-waits-count"
            anchors.right: parent.right; anchors.rightMargin: Theme.spMd
            anchors.top: parent.top
            textFormat: Text.PlainText
            text: root.liveCount
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            font.features: Theme.tabularNums
        }
    }

    Repeater {
        id: rep
        model: root.shownRows
        delegate: WaitRow {}
        component WaitRow: Rectangle {
            id: row
            required property var modelData
            required property int index
            objectName: "sidebar-wait-" + row.index
            Layout.fillWidth: true
            implicitHeight: rowCol.implicitHeight + 2 * Theme.spMd
            radius: Theme.radiusMd
            color: row.active ? Theme.workFill : "transparent"
            border.color: row.active ? Theme.workEdge : "transparent"
            readonly property bool compact: root.narrow || row.width < Theme.px(236)
            readonly property bool active: rowCA.hovered || rowCA.keyboardFocused
            readonly property string source: root.source(row.modelData)
            readonly property string sub: root.reasonText(row.modelData)
            // Keep the subject in view. On a narrow card the age shares the context line.
            readonly property string line: root.showAge && row.compact && String(row.modelData.ago || "").length > 0 && !row.leaving
                                           ? (row.sub.length > 0 ? row.sub + " · " : "") + row.modelData.ago : row.sub
            // The request's CI failed: "✕ CI · 1 тред · 5 дн", the ✕ the
            // only colour (dogfood 2026-10-22).
            readonly property bool ciFailed: row.modelData.ci === "failed"
            // Resolved after a sync: struck through, fading, gone in ~2 s.
            readonly property bool leaving: row.modelData.leaving === true
            opacity: row.leaving ? 0.4 : 1
            Behavior on opacity { NumberAnimation { duration: Theme.durMove } }
            onActiveChanged: {
                if (row.active) root.rowActive(row.index, row, rowCA.keyboardFocused);
                else root.rowIdle(row.index);
            }
            Connections {
                target: root
                function onFocusRowRequested(index) { if (index === row.index) rowCA.forceActiveFocus(); }
            }

            ClickArea {
                id: rowCA
                objectName: "sidebar-wait-open"
                anchors.margins: root.inPopover && rowCA.keyboardFocused && AppController.keyboardNavigation ? 4 : 0
                label: [row.modelData.ref, root.fullSource(row.modelData), row.modelData.title, row.line].filter(Boolean).join(" · ")
                tip: label
                showTip: rowCA.hovered && !root._menuVisible && root.detailIndex === row.index
                         && (!root._detail || !root._detail.visible)
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                returnActivates: false
                onActivated: root.openRow(row.modelData)
                onMiddleRequested: root.ignoreThread(row.modelData, row.index, false)
                onContextRequested: (x, y) => root.openMenu(row.modelData, row.index, row, x, y)
                onKeyboardFocusedChanged: if (rowCA.keyboardFocused) root.rowActive(row.index, row, true)
                // The keymap's keys that mean the row here (Main asks here
                // first): c i the CI that failed; Vim's i sets the thread
                // aside and t opens it (elsewhere the task's rename and
                // timer).
                readonly property var claimedKeys: ["board.ciPopover", "task.rename", "task.timer", "task.schedule"]
                function runClaimed(id) {
                    if (id === "board.ciPopover") return root.openCi(row.modelData, row);
                    // The keys that schedule a task put the row off (s,
                    // Classic Ctrl+Shift+S).
                    if (id === "task.schedule") {
                        root.snoozeRow(row.modelData, row.index, true);
                        return true;
                    }
                    if (AppController.keymapScheme !== "vim") return false;
                    if (id === "task.rename") return root.ignoreThread(row.modelData, row.index, true);
                    if (id === "task.timer") {
                        root.openThread(row.modelData);
                        return true;
                    }
                    return false;
                }
                Keys.onShortcutOverride: e => {
                    if (e.matches(StandardKey.Copy)) e.accepted = true;
                }
                Keys.onPressed: (e) => {
                    const bare = e.modifiers === Qt.NoModifier;
                    // A preview shown automatically as the user arrows through a
                    // popover belongs to that popover. Escape leaves it in one step.
                    if (e.key === Qt.Key_Escape && root._detail && root._detail.visible && (!root.inPopover || root._detail.pointed)) {
                        root.hidePreview();
                        e.accepted = true;
                    } else if (e.matches(StandardKey.Copy)) {
                        if (!e.isAutoRepeat) root.copyLink(row.modelData);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Home || e.key === Qt.Key_End) {
                        root.focusRowRequested(e.key === Qt.Key_Home ? 0 : rep.count - 1);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                        if (e.isAutoRepeat) { e.accepted = true; return; }
                        if (e.modifiers & Qt.ShiftModifier) root.openCard(row.modelData);
                        else root.openRow(row.modelData);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Down && row.index + 1 < rep.count) {
                        root.focusRowRequested(row.index + 1);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Up && row.index > 0) {
                        root.focusRowRequested(row.index - 1);
                        e.accepted = true;
                    } else if (AppController.keyMatches("board.ciPopover", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                        if (!e.isAutoRepeat) root.openCi(row.modelData, row);
                        e.accepted = true;
                    } else if (AppController.keyMatches("task.schedule", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                        if (!e.isAutoRepeat) root.snoozeRow(row.modelData, row.index, true);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_T && bare) {
                        if (!e.isAutoRepeat) root.openThread(row.modelData);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_I && bare) {
                        if (!e.isAutoRepeat) root.ignoreThread(row.modelData, row.index, true);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier))) {
                        root.openMenu(row.modelData, row.index, row, 0, row.height);
                        e.accepted = true;
                    }
                }
            }

            ColumnLayout {
                id: rowCol
                anchors.left: parent.left; anchors.right: parent.right
                anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spXs
                // The title, and on its right how long the oldest reason
                // has waited ("5 дн"), never cut.
                RowLayout {
                    objectName: "sidebar-wait-title-row"
                    visible: !!row.modelData.title
                    Layout.fillWidth: true
                    spacing: Theme.spMd
                    Text {
                        objectName: "sidebar-wait-title"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        wrapMode: Text.Wrap
                        maximumLineCount: root.inPopover ? 2 : 1
                        text: row.modelData.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.strikeout: row.leaving
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: row.compact ? Theme.fsSm : Theme.fsMd
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        objectName: "sidebar-wait-age"
                        visible: root.showAge && !row.compact && text.length > 0
                        text: String(row.modelData.ago || "")
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        font.features: Theme.tabularNums
                    }
                }
                // "!2342 · ✕ CI · тред · 5 дн": the number in mono, the ✕
                // the only colour.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Text {
                        objectName: "sidebar-wait-ref"
                        Layout.maximumWidth: Math.max(0, rowCol.width * 0.4)
                        elide: Text.ElideMiddle
                        text: row.modelData.ref
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        font.features: Theme.tabularNums
                    }
                    Text {
                        objectName: "sidebar-wait-project"
                        visible: row.source.length > 0
                        Layout.maximumWidth: Math.max(0, Math.min(rowCol.width * 0.35, Theme.px(row.compact ? 88 : 144)))
                        text: row.source.length ? " · " + row.source : ""
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Text {
                        visible: row.line.length > 0
                        textFormat: Text.PlainText
                        text: " · "
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                    Text {
                        objectName: "sidebar-wait-ci"
                        visible: row.ciFailed && !row.leaving
                        textFormat: Text.PlainText
                        text: "✕ "
                        color: Theme.danger
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        Accessible.name: I18n.t("ci.state.failed")
                    }
                    Text {
                        objectName: "sidebar-wait-sub"
                        Layout.fillWidth: true
                        text: row.line
                        Layout.minimumWidth: 0
                        font.strikeout: row.leaving
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        font.features: Theme.tabularNums
                    }
                }
            }
        }
    }

    // "+ ещё 2"
    Text {
        id: moreText
        objectName: "sidebar-waits-more"
        visible: root.expandable && root.rows.length > root.limit
        Layout.leftMargin: Theme.spMd
        Layout.topMargin: Theme.sp2xs
        textFormat: Text.PlainText
        text: root.showAll ? I18n.t("waits.less")
                           : I18n.t("waits.more").arg(root.rows.length - root.limit)
        color: moreCA.hovered || moreCA.keyboardFocused ? Theme.text : Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.features: Theme.tabularNums
        ClickArea {
            id: moreCA
            objectName: "sidebar-waits-more-btn"
            label: moreText.text
            onActivated: root.showAll = !root.showAll
        }
    }

    // "ушло 2 сегодня · показать"            "синх 14:32"
    Item {
        id: footer
        objectName: "sidebar-waits-footer"
        visible: root.gone.length > 0 || root.synced
        Layout.fillWidth: true
        Layout.topMargin: Theme.sp2xs
        implicitHeight: Math.max(goneText.implicitHeight, syncText.implicitHeight) + Theme.spXs
        Text {
            id: goneText
            objectName: "sidebar-waits-gone"
            visible: root.gone.length > 0
            anchors.left: parent.left; anchors.leftMargin: Theme.spMd
            anchors.right: syncText.left; anchors.rightMargin: Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: I18n.t("waits.gone").arg(root.gone.length) + " · "
                  + I18n.t(root.showGone ? "waits.gone.hide" : "waits.gone.show")
            elide: Text.ElideRight
            color: goneCA.hovered || goneCA.keyboardFocused ? Theme.text : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            font.features: Theme.tabularNums
            ClickArea {
                id: goneCA
                objectName: "sidebar-waits-gone-toggle"
                label: goneText.text
                checkable: true
                checked: root.showGone
                onActivated: root.showGone = !root.showGone
            }
        }
        Text {
            id: syncText
            objectName: "sidebar-waits-synced"
            visible: text.length > 0
            anchors.right: parent.right; anchors.rightMargin: Theme.spMd
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.synced ? I18n.t("waits.synced").arg(
                Qt.formatDate(root.syncedAt, "yyyy-MM-dd") === Qt.formatDate(AppController.today, "yyyy-MM-dd")
                ? I18n.fmtTime(root.syncedAt) : I18n.fmtDateTime(root.syncedAt, "dayMonth")) : ""
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            font.features: Theme.tabularNums
        }
    }
    onGoneChanged: if (root.gone.length === 0) root.showGone = false

    // What went today, dimmed, each with "вернуть" (shown again till midnight).
    Repeater {
        id: goneRep
        model: root.showGone ? root.gone : []
        delegate: Item {
            id: goneRow
            required property var modelData
            required property int index
            objectName: "sidebar-waits-gone-" + goneRow.index
            Layout.fillWidth: true
            implicitHeight: goneCol.implicitHeight + Theme.spMd
            ColumnLayout {
                id: goneCol
                anchors.left: parent.left; anchors.right: backText.left
                anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spSm
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.sp2xs
                opacity: 0.55
                Text {
                    objectName: "sidebar-waits-gone-title"
                    Layout.fillWidth: true
                    text: goneRow.modelData.title
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Text {
                    objectName: "sidebar-waits-gone-why"
                    Layout.fillWidth: true
                    text: [goneRow.modelData.ref, root.source(goneRow.modelData),
                           I18n.t("waits.why." + (goneRow.modelData.why || "resolved"))].filter(Boolean).join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
            }
            Text {
                id: backText
                objectName: "sidebar-waits-gone-back"
                anchors.right: parent.right; anchors.rightMargin: Theme.spMd
                anchors.top: goneCol.top
                textFormat: Text.PlainText
                text: I18n.t("waits.gone.back")
                color: backCA.hovered || backCA.keyboardFocused ? Theme.text : Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: backCA
                    objectName: "sidebar-waits-gone-back-btn"
                    label: I18n.t("waits.gone.back") + " " + goneRow.modelData.title
                    onActivated: {
                        const row = goneRow.modelData;
                        if (row && (!row.profileId || row.profileId === AppController.activeProfileId)
                                && root.gone.some(item => item.url === row.url && item.scope === row.scope))
                            AppController.returnMrWait(String(row.url || ""));
                    }
                }
            }
        }
    }
}
