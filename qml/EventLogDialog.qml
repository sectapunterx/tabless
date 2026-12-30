pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// The event log (APP-187, X-Dlg-Log-Import "Журнал"): what the toasts said
// this session, newest first, so a missed one can be read again. Tabs filter
// it — all / errors / sync / reminders. A row is time · source · text, and
// the action it allows on the right: "open" for an entry about tasks or a
// place, "undo" on the newest undoable step. ↑/↓ walk the list, Return runs
// the row's action, ←/→ switch tabs, Esc closes. AppController.eventLog
// keeps the last 100, this session only.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "event-log"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    margins: Theme.spSm
    // Switching between the inbox and the journal keeps the search and
    // close targets aligned at the same width.
    width: Theme.popupWidth(Math.max(640, Theme.px(780)), Overlay.overlay)
    height: Theme.popupHeight(root.currentInbox ? root.currentInbox.preferredViewport + 2 * Theme.inset
                                               : Theme.px(Math.max(235, Math.min(645, 182 + root.allEntries.length * 52))), Overlay.overlay)
    closePolicy: root.reader && root.reader.visible ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside

    readonly property var tabs: ["all", "errors", "sync", "reminders", "inbox"]
    property string tab: "all"
    // QVariantList elements can be live references to their position. Capture
    // the event itself so a new notification cannot retarget an action.
    readonly property var allEntries: root.visible && root.tab !== "inbox"
        ? AppController.eventLog.map(e => Object.assign({}, e, { taskIds: e.taskIds.slice() })) : []
    readonly property string query: logSearch.text.trim().toLowerCase()
    readonly property var entries: root.allEntries.filter(e => {
        if (!root.inTab(e, root.tab)) return false;
        if (!root.query) return true;
        const action = root.actionOf(e);
        const label = action ? I18n.t("eventLog.action." + action) : "";
        return [e.message, root.sourceOf(e), e.kind, action, label].some(value =>
            String(value || "").toLowerCase().includes(root.query));
    })
    readonly property int count: root.entries.length

    // An entry was picked; Main takes the person to what it is about.
    signal entryActivated(var entry)
    signal inboxActivated(var entry)

    // Reviewing a notification is a single detour. Keep the queue alive
    // under it, including its scope, query and keyboard selection. A local
    // task or an unavailable integration still uses the normal task sheet.
    property ReviewDialog reader: null
    Component {
        id: readReview
        ReviewDialog {
            onClosed: if (root.opened && root.currentInbox) root.currentInbox.resume()
        }
    }
    function visit(entry) {
        const ci = entry.kind === "ci";
        if ((ci || entry.kind === "review" || entry.kind === "thread") && entry.taskId
                && (!entry.profile || entry.profile === AppController.activeProfileId)) {
            const target = AppController.reviewTarget(entry.taskId);
            const address = String(target.url || "").trim().replace(/\/+$/, "").toLowerCase();
            const same = entry.roles ? target.url === entry.url : !!address && address === entry.subject;
            if (same && target.connected && target.open && (!ci || target.canReadCi)) {
                if (!root.reader) root.reader = readReview.createObject(root.contentItem);
                if (root.reader) {
                    root.reader.start(entry.taskId, String(entry.thread || ""), ci, false);
                    if (root.reader.visible) return;
                }
            }
        }
        root.close();
        root.inboxActivated(entry);
    }
    onClosed: {
        root.resumeQueue = null;
        if (root.reader && root.reader.visible) root.reader.close();
    }

    function showNow() {
        logSearch.clear();
        root.tab = "all";
        root.open();
    }
    // The animation can finish after the list has been rebuilt. Restore
    // its place once, after opening, instead of selecting the first row.
    property var resumeQueue: null
    function showInbox(filter, place) {
        const alreadyInInbox = root.opened && root.tab === "inbox";
        root.resumeQueue = place ? { profile: AppController.activeProfileId, place: place } : null;
        root.tab = "inbox";
        root.open();
        if (root.currentInbox) {
            root.currentInbox.filter = filter || "active";
            if (alreadyInInbox) root.focusInbox();
        }
    }
    function focusInbox() {
        const saved = root.resumeQueue;
        root.resumeQueue = null;
        if (!root.currentInbox) return;
        if (saved && saved.profile === AppController.activeProfileId) {
            root.currentInbox.filter = saved.place.filter;
            root.currentInbox.restorePlace(saved.place);
            if (!root.reader || !root.reader.visible) root.currentInbox.resume();
        } else root.currentInbox.focusFirst();
    }
    readonly property InboxPanel currentInbox: inbox.item as InboxPanel
    onTabChanged: {
        if (root.tab === "inbox") {
            if (root.opened) Qt.callLater(() => { if (root.currentInbox) root.focusInbox(); });
        }
        else list.forceActiveFocus();
    }
    function inTab(e, tab) {
        if (!e) return false;
        if (tab === "errors") return e.kind === "error" || e.kind === "warning";
        if (tab === "sync") return e.kind === "sync" || String(e.route || "").indexOf("settings:integrations") === 0;
        if (tab === "reminders") return e.kind === "reminder";
        return true;
    }
    // Where an entry came from, in a word.
    function sourceOf(e) {
        if (!e) return "";
        if (e.kind === "reminder") return I18n.t("eventLog.src.reminder");
        if (e.kind === "sync" || String(e.route || "").indexOf("settings:integrations") === 0) return I18n.t("eventLog.src.sync");
        if (e.kind === "undo" || (e.taskIds || []).length > 0) return I18n.t("eventLog.src.tasks");
        if (String(e.route || "").indexOf("settings:data") === 0) return I18n.t("eventLog.src.data");
        return Brand.name;
    }

    // The source column is as wide as the widest of its five words in the
    // current language, with room for the warning mark: "Напоминание" was
    // cut to "Напомина…" in a fixed 80 px (b-21, owner's call).
    FontMetrics {
        id: srcFm
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    readonly property int sourceColumnWidth: {
        const words = [I18n.t("eventLog.src.reminder"), I18n.t("eventLog.src.sync"), I18n.t("eventLog.src.tasks"),
                       I18n.t("eventLog.src.data"), Brand.name];
        let w = 0;
        for (const word of words) w = Math.max(w, srcFm.advanceWidth(word));
        return Math.ceil(w) + Theme.px(11) + Theme.spXs;
    }

    // Whether an entry leads anywhere.
    function hasTarget(entry) {
        return !!entry && ((entry.taskIds || []).length > 0 || String(entry.route || "").length > 0);
    }
    // A settings reset has its own inverse. A task action is only offered
    // while the matching operation is still the next one Ctrl+Z will undo.
    function actionOf(entry) {
        if (!entry || (entry.profileId && entry.profileId !== AppController.activeProfileId)) return "";
        const serial = Number(entry.undoSerial || 0);
        if (entry.kind === "undo" && serial > 0 && (serial === AppController.pendingUndoSerial
                || serial === AppController.settingsUndoSerial)) return "undo";
        return root.hasTarget(entry) ? "open" : "";
    }
    function activate(index) {
        activateEntry(root.entries[index]);
    }
    function activateEntry(e) {
        const a = root.actionOf(e);
        if (a === "undo") {
            if (e.undoSerial === AppController.settingsUndoSerial) AppController.undoSettingsReset(e.undoSerial);
            else AppController.undoEntry(e.undoSerial);
            return;
        }
        if (a !== "open") return;
        root.close();
        root.entryActivated(e);
    }
    function stepTab(d) {
        const i = root.tabs.indexOf(root.tab);
        root.tab = root.tabs[(i + d + root.tabs.length) % root.tabs.length];
        list.currentIndex = 0;
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        Keys.onShortcutOverride: event => { if (event.matches(StandardKey.Find)) event.accepted = true; }
        Keys.onPressed: event => {
            if (event.matches(StandardKey.Find)) {
                if (root.currentInbox) root.currentInbox.findInPage();
                else {
                    logSearch.forceActiveFocus(Qt.ShortcutFocusReason);
                    logSearch.selectAll();
                }
                event.accepted = true;
            } else if (event.key === Qt.Key_Escape) {
                if (root.currentInbox) event.accepted = root.currentInbox.clearFind();
                else if (logSearch.text.length) {
                    logSearch.clear();
                    logSearch.forceActiveFocus(Qt.ShortcutFocusReason);
                    event.accepted = true;
                }
            }
        }

        RowLayout {
            visible: !inbox.active
            Layout.fillWidth: true
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset
            Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.spMd
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: I18n.t("eventLog.title")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.typeStep(2)
                font.weight: Theme.fwHeading
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            IconButton {
                objectName: "event-log-close"
                glyph: "×"
                label: I18n.t("common.close")
                onActivated: root.close()
            }
        }
        Flow {
            visible: !inbox.active
            Layout.leftMargin: Theme.inset
            Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.spMd
            Layout.fillWidth: true
            Layout.preferredHeight: childrenRect.height
            spacing: Theme.spLg
            Repeater {
                model: root.tabs
                delegate: Text {
                    id: tabText
                    required property string modelData
                    readonly property bool on: root.tab === tabText.modelData
                    objectName: "event-log-tab-" + modelData
                    textFormat: Text.PlainText
                    text: I18n.t("eventLog.tab." + tabText.modelData)
                    color: tabText.on || tabAction.hovered ? Theme.text : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                    topPadding: Theme.spSm
                    bottomPadding: Theme.spSm
                    leftPadding: Theme.spXs
                    rightPadding: Theme.spXs
                    font.underline: tabAction.keyboardFocused
                    Rectangle {
                        visible: tabText.on
                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                        height: 2
                        color: Theme.accent
                    }
                    ClickArea {
                        id: tabAction
                        label: tabText.text
                        role: Accessible.PageTab
                        activeFocusOnTab: tabText.on
                        Keys.onLeftPressed: root.stepTab(-1)
                        Keys.onRightPressed: root.stepTab(1)
                        onActivated: { root.tab = tabText.modelData; list.currentIndex = 0; }
                    }
                }
            }
        }

        Loader {
            id: inbox
            active: root.visible && root.tab === "inbox"
            visible: active
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.inset
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            sourceComponent: InboxPanel {
                onConfigureSource: provider => {
                    const queue = root.currentInbox.place();
                    root.close();
                    const item = provider ? { section: "integrations", provider: provider, kind: "row",
                        key: provider === "github" ? "settings.int.review.prRoles" : "settings.int.review.roles" }
                        : { section: "integrations", kind: "section" };
                    root.entryActivated({ settingsItem: item, queue: queue });
                }
                onOpenEntry: entry => root.visit(entry)
                onShowLog: root.tab = "all"
                onCloseRequested: root.close()
                onLeaveInbox: root.stepTab(-1)
            }
        }
        DesktopField {
            id: logSearch
            objectName: "event-log-search"
            visible: !inbox.active
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.spMd
            Layout.fillWidth: true
            rightPadding: clearLog.visible ? clearLog.width + Theme.spSm : Theme.spSm
            placeholderText: I18n.t("eventLog.find")
            leftPadding: searchIcon.x + searchIcon.width + Theme.spSm
            Icon {
                id: searchIcon
                x: Theme.spMd
                name: "search"
                size: Theme.iconSize
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.textMuted
            }
            Accessible.name: placeholderText
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            color: Theme.text
            placeholderTextColor: Theme.textMuted
            background: FieldFrame { color: "transparent" }
            onAccepted: if (root.count) root.activate(0)
            Keys.onDownPressed: if (root.count) { list.currentIndex = 0; list.forceActiveFocus(Qt.TabFocusReason); }
            PillButton {
                id: clearLog
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: logSearch.text.length > 0
                small: true
                text: "×"
                actionHint: I18n.t("docs.search.clear")
                onClicked: { logSearch.clear(); logSearch.forceActiveFocus(); }
            }
        }
        Text {
            objectName: "event-log-empty"
            visible: !inbox.active && root.count === 0
            Layout.fillHeight: true
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.query ? I18n.t("inbox.noMatches")
                             : root.allEntries.length === 0 ? I18n.t("eventLog.empty") : I18n.t("eventLog.emptyTab")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }

        ListView {
            id: list
            objectName: "event-log-list"
            visible: !inbox.active && root.count > 0
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.inset
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            clip: true
            focus: true
            boundsBehavior: Flickable.StopAtBounds
            pixelAligned: true
            keyNavigationEnabled: true
            highlightMoveDuration: 0
            readonly property var results: root.entries
            onResultsChanged: {
                const previousId = model && list.activeFocus && root.opened && model[currentIndex]
                    ? Number(model[currentIndex].id) : 0;
                const index = previousId ? results.findIndex(e => e.id === previousId) : 0;
                model = results;
                currentIndex = results.length ? index : -1;
                if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain);
            }
            ScrollBar.vertical: ThinScrollBar {}
            Keys.onReturnPressed: event => { if (!event.isAutoRepeat) root.activate(list.currentIndex); }
            Keys.onEnterPressed: event => { if (!event.isAutoRepeat) root.activate(list.currentIndex); }
            Keys.onLeftPressed: root.stepTab(-1)
            Keys.onRightPressed: root.stepTab(1)
            Keys.onUpPressed: event => {
                if (list.currentIndex <= 0) logSearch.forceActiveFocus(Qt.TabFocusReason);
                else event.accepted = false;
            }

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool current: ListView.isCurrentItem && list.activeFocus
                readonly property string action: root.actionOf(row.modelData)
                objectName: "event-log-row-" + index
                width: ListView.view.width
                implicitHeight: Math.max(Theme.chipH + Theme.spSm, line.implicitHeight + Theme.spLg * 2)
                readonly property bool stacked: row.width < Theme.px(535)

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSm
                    color: row.current ? Theme.rowHighlight : "transparent"
                }
                Rectangle {
                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                    height: 1
                    color: Theme.border
                }
                GridLayout {
                    id: line
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.leftMargin: Theme.spMd
                    anchors.rightMargin: Theme.spLg
                    anchors.verticalCenter: parent.verticalCenter
                    columns: row.stacked ? 3 : 4
                    rowSpacing: Theme.spSm
                    columnSpacing: Theme.spMd
                    Text {
                        Layout.row: 0
                        Layout.column: 0
                        Layout.preferredWidth: Math.max(Theme.px(45), implicitWidth)
                        textFormat: Text.PlainText
                        text: I18n.fmtTime(row.modelData.at)
                        color: Theme.textDim
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.fsXs
                    }
                    // The source; a failed line carries a warning mark
                    // after it (N-Dlg-Log-Import, R4-065).
                    RowLayout {
                        Layout.row: 0
                        Layout.column: 1
                        Layout.fillWidth: row.stacked
                        Layout.preferredWidth: root.sourceColumnWidth
                        Layout.minimumWidth: 0
                        spacing: Theme.spXs
                        Text {
                            objectName: "event-log-source"
                            Layout.minimumWidth: 0
                            Layout.fillWidth: !srcMark.visible
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: root.sourceOf(row.modelData)
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        Icon {
                            id: srcMark
                            objectName: "event-log-error-mark"
                            visible: row.modelData.kind === "error" || row.modelData.kind === "warning"
                            name: "warning"
                            size: Theme.px(11)
                            color: row.modelData.kind === "error" ? Theme.dangerInk : Theme.warning
                        }
                        Item { Layout.fillWidth: srcMark.visible }
                    }
                    SelectableText {
                        objectName: "event-log-message"
                        Layout.row: row.stacked ? 1 : 0
                        Layout.column: row.stacked ? 0 : 2
                        Layout.columnSpan: row.stacked ? 3 : 1
                        Layout.minimumWidth: 0
                        Layout.fillWidth: true
                        activeFocusOnTab: false
                        text: row.modelData.message + (row.modelData.count > 1 ? "  ×" + row.modelData.count : "")
                        textFormat: TextEdit.PlainText
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        wrapMode: TextEdit.Wrap
                    }
                    Text {
                        id: actionText
                        Layout.row: 0
                        Layout.column: row.stacked ? 2 : 3
                        Layout.minimumHeight: Theme.px(26)
                        verticalAlignment: Text.AlignVCenter
                        objectName: "event-log-action-" + row.index
                        visible: row.action.length > 0
                        textFormat: Text.PlainText
                        text: row.action.length > 0 ? I18n.t("eventLog.action." + row.action) : ""
                        color: actionMA.hovered ? Theme.text : Theme.link
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.underline: actionMA.hovered
                        ClickArea {
                            id: actionMA
                            objectName: "event-log-row-area-" + row.index
                            activeFocusOnTab: false
                            label: actionText.text + ": " + row.modelData.message
                            showTip: false
                            onActivated: root.activateEntry(row.modelData)
                        }
                    }
                }
            }
        }
    }

    onOpened: {
        list.currentIndex = 0;
        if (root.currentInbox) root.focusInbox();
        else list.forceActiveFocus();
    }
}
