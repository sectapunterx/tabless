pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp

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
    onVisibleChanged: {
        if (!root.inPopover) return;
        if (root.visible) root._rev++;
        else {
            openTimer.stop();
            root.detailIndex = -1;
            root.showGone = false;
        }
    }
    // A narrow sidebar (SidebarWidth sheet): each row is its number and
    // reason, "!2342 · ✕ CI · 5 дн"; the title is in the tooltip and the
    // row's spoken name.
    property bool narrow: false
    // Where the row's card goes: beside the sidebar (the sidebar's width).
    property real cardX: root.width + Theme.spSm

    property int _rev: 0
    Connections {
        target: AppController
        function onMrThreadsChanged() { root._rev++; }
        // "✕ CI" follows the card's CI (dogfood 2026-10-22).
        function onMrRevisionChanged() { root._rev++; }
        function onInboxChanged() { root._rev++; }
        function onAppSettingsJsonChanged() { root._rev++; }
        function onLanguageChanged() { root._rev++; }
    }
    // "· 2 ч" ages.
    Timer {
        interval: 60 * 1000
        running: root.visible && AppController.appActive
        repeat: true
        onTriggered: root._rev++
    }
    readonly property var rows: root._rev >= 0 ? AppController.mrWaitRows() : []
    // Unified Tracker Inbox items (persisted inbox.json: Jira, GitLab, GitHub, CI, TicketWaits).
    property string inboxSourceFilter: "all"
    property string inboxKindFilter: "all"
    property int _inboxReplyIndex: -1
    readonly property var inboxRows: root._rev >= 0
        ? AppController.inboxItems(root.inboxSourceFilter, root.inboxKindFilter, false) : []
    readonly property int inboxUnread: root._rev >= 0 ? AppController.inboxUnreadCount : 0
    // What went today ("ушло N"), and the last sync that landed.
    readonly property var gone: root._rev >= 0 ? AppController.mrWaitsGoneToday() : []
    readonly property var syncedAt: root._rev >= 0 ? AppController.mrWaitsSyncedAt() : null
    readonly property bool synced: root.syncedAt instanceof Date && !isNaN(root.syncedAt.getTime())
    property bool showGone: false
    // The header's count: the rows still waiting (not one fading out).
    readonly property int liveCount: root.rows.filter(r => !r.leaving).length
    readonly property bool hasAny: root.rows.length > 0 || root.gone.length > 0 || root.inboxUnread > 0 || root.inboxRows.length > 0
    readonly property var shownRows: root.inPopover && !root.visible ? []
                                    : root.inPopover || root.showAll || root.rows.length <= root.limit ? root.rows : root.rows.slice(0, root.limit)
    visible: root.hasAny

    // "CI · ответить в 3 тредах · просят твоё ревью" without the ✕ (drawn
    // apart) and without the age (on the title's line).
    function reasonText(r) {
        if (r.leaving) return I18n.t("waits.why." + (r.why || "resolved"));
        const parts = [];
        if (r.ci === "failed") parts.push("CI");
        if (r.changesRequested) parts.push(I18n.t("waits.changesRequested"));
        if (r.conflicts) parts.push(I18n.t("waits.conflicts"));
        if ((r.count || 0) === 1) parts.push(I18n.t("waits.thread"));
        else if ((r.count || 0) > 1) parts.push(I18n.count(r.count, "waits.threadsShort"));
        if (r.review) parts.push(I18n.t("waits.reviewYou"));
        if (r.readyToMerge) parts.push(I18n.t("waits.readyToMerge"));
        return parts.join(" · ");
    }
    function hasCard(r) { return String(r.taskId || "").length > 0; }
    function firstThread(r) { return r.threads && r.threads.length > 0 ? r.threads[0] : null; }
    function openThread(r) {
        const t = root.firstThread(r);
        AppController.openMrThread(String(t ? t.url : (r.openUrl || r.url || "")));
    }
    function openCard(r) {
        if (root.hasCard(r)) root.taskRequested(r.taskId);
    }
    // Enter: the task here; a request with no card opens its thread.
    function openRow(r) {
        if (root.hasCard(r)) root.openCard(r);
        else root.openThread(r);
    }
    function ignoreThread(r, index, keepFocus) {
        const t = root.firstThread(r);
        if (!t) return false;
        if (keepFocus) root._focusAfter = index;
        AppController.ignoreMrThread(String(r.url || ""), String(t.id || ""));
        if (keepFocus) Qt.callLater(root._settleFocus);
        return true;
    }
    // "Отложить до завтра": off the list until tomorrow's workday; Undo
    // (the toast, Ctrl+Z) brings it back.
    function snoozeRow(r, index, keepFocus) {
        if (r.leaving) return false;
        if (keepFocus) root._focusAfter = index;
        const ok = AppController.snoozeMrWait(String(r.url || ""));
        if (keepFocus) Qt.callLater(root._settleFocus);
        return ok;
    }
    function openCi(r, anchor) {
        if (r.ci !== "failed" || !root.hasCard(r)) return false;
        ciLoader.active = true;
        (ciLoader.item as CiPopover).openAt(anchor, r.taskId);
        return true;
    }
    signal focusRowRequested(int index)
    property int _focusAfter: -1
    function _settleFocus() {
        if (root._focusAfter < 0) return;
        const at = Math.min(root._focusAfter, rep.count - 1);
        root._focusAfter = -1;
        if (at >= 0) root.focusRowRequested(at);
    }

    // The CI that failed, from the row (the board's c i): the card's own
    // popover, under the row.
    Loader {
        id: ciLoader
        // No place in the column: the popover goes under the row.
        visible: false
        active: false
        sourceComponent: CiPopover {}
    }

    // The row under the pointer or the keyboard, and its card beside the
    // sidebar. The pointer opens it after a moment, the keyboard at once;
    // it goes when neither is on a row.
    property int detailIndex: -1
    readonly property var detailRow: root.detailIndex >= 0 && root.detailIndex < root.shownRows.length
                                     ? root.shownRows[root.detailIndex] : null
    property Item _detailAnchor: null
    // Rows under the pointer or the keyboard right now.
    property int _activeRows: 0
    function rowActive(index: int, anchor: Item, byKeyboard: bool) {
        root._detailAnchor = anchor;
        detail.parent = anchor;
        detail.x = root.cardX - anchor.mapToItem(root, 0, 0).x;
        detail.y = 0;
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
        onTriggered: root.detailIndex = openTimer.pending
    }
    Timer {
        id: closeTimer
        interval: 150
        onTriggered: if (root._activeRows <= 0 && !detail.hovered) root.detailIndex = -1
    }
    onShownRowsChanged: if (root.detailIndex >= root.shownRows.length) root.detailIndex = -1

    WaitDetailCard {
        id: detail
        row: root.detailRow
        visible: root.detailRow !== null && root.visible
        onHoveredChanged: if (hovered) closeTimer.stop(); else if (root._activeRows <= 0) closeTimer.restart()
    }

    // The row's menu (right button, the menu key).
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
            text: I18n.t("waits.menu.thread").arg(rowMenu.target && rowMenu.target.flavor === "github" ? "GitHub" : "GitLab")
            keyText: rowMenu.thread ? "t" : ""
            onTriggered: root.openThread(rowMenu.target)
        }
        AppMenuItem {
            objectName: "sidebar-wait-menu-ci"
            visible: rowMenu.ci
            height: visible ? implicitHeight : 0
            text: I18n.t("waits.menu.ci")
            keyText: AppController.shortcuts.length >= 0 ? AppController.shortcutText("board.ciPopover") : ""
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
            keyText: AppController.shortcuts.length >= 0 ? AppController.shortcutText("task.schedule") : ""
            onTriggered: root.snoozeRow(rowMenu.target, rowMenu.targetIndex, false)
        }
    }
    function openMenu(r, index, anchor, x, y) {
        rowMenu.target = r;
        rowMenu.targetIndex = index;
        rowMenu.anchor = anchor;
        rowMenu.popup(anchor, x, y);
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
            id: refreshBtn
            objectName: "sidebar-waits-refresh"
            anchors.right: waitsCount.left; anchors.rightMargin: Theme.spSm
            anchors.top: parent.top
            textFormat: Text.PlainText
            text: "↻"
            color: refreshCA.hovered || refreshCA.keyboardFocused ? Theme.text : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            ClickArea {
                id: refreshCA
                label: I18n.t("waits.refresh")
                tip: I18n.t("waits.refresh")
                onActivated: {
                    AppController.refreshWaitsNow();
                    AppController.refreshInboxNow();
                }
            }
        }
        Text {
            id: waitsCount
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
        delegate: Rectangle {
            id: row
            required property var modelData
            required property int index
            objectName: "sidebar-wait-" + row.index
            Layout.fillWidth: true
            implicitHeight: rowCol.implicitHeight + 2 * Theme.spMd
            radius: Theme.radiusSm
            color: row.active ? Theme.surfaceCardHover : "transparent"
            readonly property bool active: rowCA.hovered || rowCA.keyboardFocused
            readonly property string sub: root.reasonText(row.modelData)
            // Narrow, the age moves onto this line: the title's is hidden.
            readonly property string line: root.narrow && String(row.modelData.ago || "").length > 0 && !row.leaving
                                           ? (row.sub.length > 0 ? row.sub + " · " : "") + row.modelData.ago : row.sub
            // The request's CI failed: "✕ CI · 1 тред · 5 дн", the ✕ the
            // only colour (dogfood 2026-10-22).
            readonly property bool ciFailed: row.modelData.ci === "failed"
            // Resolved after a sync: struck through, fading, gone in ~2 s.
            readonly property bool leaving: row.modelData.leaving === true
            opacity: row.leaving ? 0.4 : 1
            Behavior on opacity { NumberAnimation { duration: Theme.durMove } }
            // A row rebuilt under the pointer leaves the count as it found it.
            Component.onDestruction: if (row.active) root._activeRows = Math.max(0, root._activeRows - 1)
            onActiveChanged: {
                root._activeRows += row.active ? 1 : -1;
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
                label: row.modelData.ref + " " + row.modelData.title
                tip: row.sub
                showTip: false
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
                Keys.onPressed: (e) => {
                    const bare = e.modifiers === Qt.NoModifier;
                    if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                        if (e.modifiers & Qt.ShiftModifier) root.openCard(row.modelData);
                        else root.openRow(row.modelData);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Down && row.index + 1 < rep.count) {
                        root.focusRowRequested(row.index + 1);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Up && row.index > 0) {
                        root.focusRowRequested(row.index - 1);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_I && (e.modifiers & Qt.ControlModifier) && (e.modifiers & Qt.AltModifier)) {
                        // Classic's CI key, where the board's shortcut
                        // stands down (the keyboard is not on a card).
                        root.openCi(row.modelData, row);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_S && !e.isAutoRepeat
                               && (AppController.keymapScheme === "vim" ? bare
                                   : e.modifiers === (Qt.ControlModifier | Qt.ShiftModifier))) {
                        // Where the scheduling key stands down (no task
                        // under the keyboard): the same, put off.
                        root.snoozeRow(row.modelData, row.index, true);
                        e.accepted = true;
                    } else if (e.key === Qt.Key_T && bare) {
                        root.openThread(row.modelData);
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
                    visible: !root.narrow
                    Layout.fillWidth: true
                    spacing: Theme.spMd
                    Text {
                        objectName: "sidebar-wait-title"
                        Layout.fillWidth: true
                        text: row.modelData.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.strikeout: row.leaving
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                    Text {
                        objectName: "sidebar-wait-age"
                        visible: text.length > 0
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
                        text: row.modelData.ref
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                        font.features: Theme.tabularNums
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
                        font.strikeout: row.leaving
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textDim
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
        visible: !root.inPopover && root.rows.length > root.limit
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
            text: root.synced ? I18n.t("waits.synced").arg(I18n.fmtTime(root.syncedAt)) : ""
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
                    text: goneRow.modelData.ref + " · " + I18n.t("waits.why." + (goneRow.modelData.why || "resolved"))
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
                    onActivated: AppController.returnMrWait(String(goneRow.modelData.url || ""))
                }
            }
        }
    }

    // ── Unified Tracker Inbox (persistent inbox.json) ──
    ColumnLayout {
        id: inboxSection
        objectName: "sidebar-inbox"
        visible: !root.narrow && (root.inboxUnread > 0 || root.inboxRows.length > 0 || root.inboxSourceFilter !== "all" || root.inboxKindFilter !== "all")
        Layout.fillWidth: true
        Layout.topMargin: root.rows.length > 0 ? Theme.spMd : 0
        spacing: Theme.sp2xs

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spMd
            Layout.rightMargin: Theme.spMd
            spacing: Theme.spSm
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("inbox.title") + (root.inboxUnread > 0 ? " · " + root.inboxUnread : "")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.features: Theme.tabularNums
            }
            Text {
                objectName: "sidebar-inbox-mark-all"
                visible: root.inboxUnread > 0
                textFormat: Text.PlainText
                text: I18n.t("inbox.markAllRead")
                color: markAllCA.hovered ? Theme.text : Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: markAllCA
                    label: I18n.t("inbox.markAllRead")
                    onActivated: AppController.markAllInboxRead(root.inboxSourceFilter)
                }
            }
        }

        // Source filter pills.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spMd
            Layout.rightMargin: Theme.spMd
            spacing: Theme.sp2xs
            Repeater {
                model: ["all", "jira", "gitlab", "github", "ci"]
                delegate: Rectangle {
                    id: srcChip
                    required property string modelData
                    readonly property bool active: root.inboxSourceFilter === modelData
                    objectName: "sidebar-inbox-src-" + modelData
                    height: Theme.px(20)
                    width: srcTxt.implicitWidth + Theme.spSm * 2
                    radius: height / 2
                    color: active ? Theme.surfaceCardHover : "transparent"
                    border.width: active ? 1 : 0
                    border.color: Theme.border
                    Text {
                        id: srcTxt
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: I18n.t("inbox.src." + srcChip.modelData)
                        color: srcChip.active ? Theme.text : Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fs2xs
                    }
                    ClickArea {
                        label: srcTxt.text
                        onActivated: root.inboxSourceFilter = srcChip.modelData
                    }
                }
            }
        }

        // Kind filter pills.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.spMd
            Layout.rightMargin: Theme.spMd
            spacing: Theme.sp2xs
            Repeater {
                model: ["all", "mention", "review", "assigned", "ci"]
                delegate: Rectangle {
                    id: kindChip
                    required property string modelData
                    readonly property bool active: root.inboxKindFilter === modelData
                    objectName: "sidebar-inbox-kind-" + modelData
                    height: Theme.px(18)
                    width: kindTxt.implicitWidth + Theme.spSm
                    radius: height / 2
                    color: active ? Theme.panel2 : "transparent"
                    Text {
                        id: kindTxt
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: I18n.t("inbox.kind." + kindChip.modelData)
                        color: kindChip.active ? Theme.text : Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fs2xs
                    }
                    ClickArea {
                        label: kindTxt.text
                        onActivated: root.inboxKindFilter = kindChip.modelData
                    }
                }
            }
        }

        Repeater {
            model: root.inPopover ? root.inboxRows : root.inboxRows.slice(0, 5)
            delegate: Rectangle {
                id: iRow
                required property var modelData
                required property int index
                objectName: "sidebar-inbox-item-" + index
                Layout.fillWidth: true
                implicitHeight: iCol.implicitHeight + Theme.spSm * 2
                radius: Theme.radiusSm
                color: iHover.hovered ? Theme.surfaceCardHover : "transparent"

                HoverHandler { id: iHover }

                ColumnLayout {
                    id: iCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Theme.spMd
                    anchors.rightMargin: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.sp2xs

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: String(iRow.modelData.title || iRow.modelData.externalId || "")
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: String(iRow.modelData.source || "").toUpperCase()
                            color: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fs2xs
                        }
                    }

                    Text {
                        visible: String(iRow.modelData.snippet || "").length > 0
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: String(iRow.modelData.snippet || "")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                        elide: Text.ElideRight
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        Text {
                            objectName: "sidebar-inbox-open-" + iRow.index
                            textFormat: Text.PlainText
                            text: String(iRow.modelData.taskId || "").length > 0
                                  ? I18n.t("inbox.open") : I18n.t("inbox.createTask")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fs2xs
                            ClickArea {
                                label: parent.text
                                onActivated: {
                                    const tid = String(iRow.modelData.taskId || "");
                                    if (tid.length > 0) {
                                        root.taskRequested(tid);
                                    } else {
                                        const created = AppController.createTaskFromInboxItem(String(iRow.modelData.id));
                                        if (created.length > 0) root.taskRequested(created);
                                    }
                                }
                            }
                        }
                        Text {
                            objectName: "sidebar-inbox-reply-toggle-" + iRow.index
                            visible: iRow.modelData.canReply === true
                            textFormat: Text.PlainText
                            text: I18n.t("inbox.reply")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fs2xs
                            ClickArea {
                                label: parent.text
                                onActivated: root._inboxReplyIndex = root._inboxReplyIndex === iRow.index ? -1 : iRow.index
                            }
                        }
                        Text {
                            objectName: "sidebar-inbox-snooze-" + iRow.index
                            textFormat: Text.PlainText
                            text: I18n.t("inbox.snooze")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fs2xs
                            ClickArea {
                                label: parent.text
                                onActivated: AppController.snoozeInboxItem(String(iRow.modelData.id), 16)
                            }
                        }
                        Text {
                            objectName: "sidebar-inbox-done-" + iRow.index
                            textFormat: Text.PlainText
                            text: I18n.t("inbox.done")
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fs2xs
                            ClickArea {
                                label: parent.text
                                onActivated: AppController.markInboxItemRead(String(iRow.modelData.id))
                            }
                        }
                    }

                    RowLayout {
                        visible: root._inboxReplyIndex === iRow.index && iRow.modelData.canReply === true
                        Layout.fillWidth: true
                        spacing: Theme.sp2xs
                        TextInput {
                            id: replyInput
                            objectName: "sidebar-inbox-reply-input-" + iRow.index
                            Layout.fillWidth: true
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            clip: true
                            Keys.onReturnPressed: {
                                if (replyInput.text.trim().length > 0) {
                                    AppController.replyToInboxItem(String(iRow.modelData.id), replyInput.text);
                                    replyInput.text = "";
                                    root._inboxReplyIndex = -1;
                                }
                            }
                        }
                        PillButton {
                            text: I18n.t("local.draft.send")
                            enabled: replyInput.text.trim().length > 0
                            onClicked: {
                                AppController.replyToInboxItem(String(iRow.modelData.id), replyInput.text);
                                replyInput.text = "";
                                root._inboxReplyIndex = -1;
                            }
                        }
                    }
                }
            }
        }
    }
}
