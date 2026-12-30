pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "TaskDates.js" as TaskDates
import "DesktopKeys.js" as DesktopKeys

// "Кому написать" in full (DG-002, sheet X/N-Oth-Archive-People): the people
// something is pending on, one of them open beside the list. It replaces the
// legacy right panel's people list; Today shows the short version and opens
// this one. Local marks never send. Opening a linked Mattermost conversation
// and confirming a message are separate actions.
Dialog {
    PopupArrival { popup: root }
    id: root
    objectName: "people-dialog"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: root.compact ? Theme.spLg : Theme.inset
    readonly property bool compact: !!parent && (parent.width < Theme.px(1000) || parent.height < Theme.px(660))
    readonly property bool stacked: !list.count || root.availableWidth < Theme.px(678)
    width: Theme.popupWidth(Theme.px(!list.count ? 528 : root.compact ? 862 : 1000), Overlay.overlay)
    height: Theme.popupHeight(Math.min(Math.max(implicitHeight, Theme.px(240)), Theme.px(root.compact ? 560 : 686)), Overlay.overlay)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    signal editRequested(string id)
    signal addRequested()
    signal taskRequested(string id)
    signal meetingRequested(string id, string occurrence)

    property string currentId: ""
    property int _rev: 0
    readonly property var current: root._rev >= 0 && root.currentId.length ? AppController.personById(root.currentId) : ({})

    readonly property var links: root._rev >= 0 && AppController.waitingOn && root.currentId.length
                                 ? AppController.personLinks(root.currentId) : ({})
    readonly property var linkedTasks: root.links.tasks || []
    readonly property var meetings: root.links.meetings || []
    readonly property var history: root.current.history || []
    readonly property var conversations: root.visible && root.currentId && root._rev >= 0
                                         ? AppController.mattermostTargets(root.currentId) : []
    // A disconnected account can have dozens of channels. Give it one
    // explanation and a way to fix it, without collapsing usable routes.
    readonly property var visibleConversations: {
        const blocked = new Set();
        return root.conversations.filter(route => {
            if (!route.reason) return true;
            const key = JSON.stringify([route.profileId, route.host, route.owner, route.peer, route.login, route.reason]);
            if (blocked.has(key)) return false;
            blocked.add(key);
            return true;
        });
    }
    function openMattermostSettings() {
        if (!root.visible || root.current._profileId !== AppController.activeProfileId) return;
        root.close();
        AppController.trackerSettingsRequested("mattermost", "int-connection-mattermost");
    }
    MattermostConversation {
        id: conversation
        onSettingsRequested: root.openMattermostSettings()
    }
    function channelLabel(item) {
        if (item.type === "D") return "@" + item.login;
        const prefix = item.type === "G" ? I18n.t("chat.group") + " " : "#";
        return prefix + item.name + (item.team ? " · " + item.team.slice(0, 7) : "");
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); root.currentId = ""; root._rev++; }
        function onDocsStateChanged() { root._rev++; }
        function onAppSettingsJsonChanged() { if (root.visible) root._rev++; }
    }
    onCurrentIdChanged: details.contentItem.contentY = 0
    // "пт 11:00", "Fri 11:00"; an all-day meeting is the day alone.
    function meetingWhen(m) {
        const d = new Date(m.date);
        const day = I18n.dayName(d.getDay());
        const label = day + " " + I18n.fmtDate(d, "dayMonth");
        return m.allDay ? label : label + " " + Theme.fmtHour(m.start);
    }

    // The row of `id` in the list, or -1.
    function rowOf(id) {
        const m = AppController.activePeople;
        for (let i = 0; i < list.count; ++i) {
            if (m.data(m.index(i, 0), Qt.UserRole + 1) === id) return i;
        }
        return -1;
    }
    // Keep the role on short rows. When names collide the handle needs
    // its own line so the right person can be picked before opening them.
    property var namesakes: new Set()
    function refreshNamesakes() {
        // ListView can create or remove delegates while its proxy updates.
        // Publish the completed set once, outside that layout pass.
        if (!root.visible) return;
        const duplicate = new Set();
        const m = AppController.activePeople;
        const names = new Set();
        for (let i = 0; i < list.count; ++i) {
            const name = String(m.data(m.index(i, 0), Qt.UserRole + 2) || "").trim().toLowerCase();
            if (names.has(name)) duplicate.add(name);
            names.add(name);
        }
        root.namesakes = duplicate;
    }
    // The list excludes idle contacts. Follow the explicit person, even
    // while they have no pending question or another row has disappeared.
    function selectRow(index) {
        if (index < 0 || index >= list.count) return;
        const m = AppController.activePeople;
        root.currentId = m.data(m.index(index, 0), Qt.UserRole + 1);
        list.currentIndex = index;
        list.positionViewAtIndex(index, ListView.Contain);
    }
    function jumpPage(direction) {
        if (!list.count) return;
        const offset = direction > 0 ? Math.max(0, list.height - 2) : 1;
        const at = list.indexAt(1, list.contentY + offset);
        // Spacing between rows may be under the edge. Step a viewport
        // without ever changing the highlight separately from the contact.
        const estimate = Math.max(1, Math.floor(list.height / Math.max(1, list.contentHeight / list.count)));
        const target = at < 0 || at === list.currentIndex ? list.currentIndex + direction * estimate : at;
        root.selectRow(Math.max(0, Math.min(list.count - 1, target)));
    }
    function restoreRow() {
        if (!root.visible) return;
        root.refreshNamesakes();
        if (root.currentId && root.current.id) {
            list.currentIndex = root.rowOf(root.currentId);
            if (list.currentIndex >= 0 && list.activeFocus) list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        }
        else if (list.count) root.selectRow(Math.max(0, list.currentIndex));
        else root.currentId = "";
    }
    function showFor(id) {
        root._rev++;
        if (id && !AppController.personById(id).id) {
            AppController.showToast(I18n.t("person.staleQuestion"));
            return;
        }
        const previous = root.rowOf(root.currentId);
        root.open();
        if (id) root.currentId = id;
        else if (previous < 0) root.currentId = "";
        root.restoreRow();
        if (list.currentIndex >= 0) list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        if (list.count || root.current.id) list.forceActiveFocus();
        else findPerson.forceActiveFocus(Qt.TabFocusReason);
    }

    Connections {
        target: AppController.people
        function onDataChanged() { root._rev++; if (root.opened) Qt.callLater(root.restoreRow); }
        function onRowsRemoved() { root._rev++; Qt.callLater(root.restoreRow); }
        function onRowsInserted() { root._rev++; Qt.callLater(root.restoreRow); }
        function onModelReset() { root._rev++; Qt.callLater(root.restoreRow); }
    }

    // The row's state in the sheet's words (X-Oth-Archive-People, R3-057):
    // "• написать", "жду ответа · вчера", "ответил · вчера". "Написал" is a
    // wait for the reply, never a reply (dogfood 2026-10-20).
    function _stateText(s, at) {
        if (s === "todo") return I18n.t("people.row.todo");
        if (s === "written") return I18n.t("people.written");
        if (s !== "pinged" && s !== "replied") return "";
        const word = I18n.t(s === "pinged" ? "people.row.pinged" : "people.row.replied");
        const dt = at ? new Date(at) : null;
        if (!dt || isNaN(dt.getTime())) return word;
        const days = TaskDates.daysFrom(dt, AppController.today);
        const when = days === 0 ? I18n.t("people.row.today")
                   : days === -1 ? I18n.t("people.row.yesterday")
                   : I18n.fmtDate(dt, "dayMonth");
        return word + " · " + when;
    }
    // The open person's state, in full: "Жду ответа · 2 ч".
    readonly property string currentStateText: {
        const c = root.current;
        if (c.state === "todo" && !c.replyOwed && !c.when) return "";
        if (c.state === "todo") return I18n.t(c.replyOwed ? "people.waitingForYou" : "people.detail.todo") + (c.when ? " · " + c.when : "");
        if (c.state === "pinged") return I18n.t("pings.waitingCap") + (c.ago ? " · " + c.ago : "");
        if (c.state === "replied") return I18n.t("people.gotReply") + (c.ago ? " · " + c.ago : "");
        return "";
    }

    header: DialogHeader {
        text: I18n.t("today.people")
        rightPadding: closeAction.width + 2 * Theme.inset
        Item {
            id: closeAction
            objectName: "people-dialog-close"
            width: Theme.px(26)
            height: width
            anchors.right: parent.right
            anchors.rightMargin: Theme.inset
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: Math.round(Theme.inset / 2)
            Icon {
                anchors.centerIn: parent
                name: "close"
                size: Theme.fsMd
                color: closeClick.hovered ? Theme.text : Theme.textMuted
            }
            ClickArea { id: closeClick; label: I18n.t("common.close"); tip: label + " · Esc"; onActivated: root.close() }
        }
    }
    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spLg
        Keys.onShortcutOverride: event => {
            if (event.matches(StandardKey.Find)) event.accepted = true;
        }
        Keys.onPressed: event => {
            if (!event.matches(StandardKey.Find)) return;
            event.accepted = true;
            if (!event.isAutoRepeat) root.addRequested();
        }

        // Right-click on a row (R2-063); its tasks are already beside the list.
        PersonMenu {
            id: rowMenu
            showLinks: false
            showDone: true
            onEditRequested: (id) => root.editRequested(id)
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: root.stacked ? 1 : 3
            columnSpacing: root.compact ? Theme.spMd : Theme.sp2xl
            rowSpacing: Theme.spSm

            ColumnLayout {
                Layout.preferredWidth: root.stacked ? 1 : Theme.px(374)
                Layout.minimumWidth: root.stacked ? 0 : Theme.px(272)
                Layout.maximumWidth: root.stacked ? -1 : Theme.px(418)
                Layout.fillWidth: true
                Layout.fillHeight: !root.stacked || !root.current.id
                spacing: Theme.spSm

                PillButton {
                    id: findPerson
                    objectName: "people-dialog-add"
                    Layout.fillWidth: true
                    text: I18n.t("people.findOrAdd")
                    actionHint: text + " · " + AppController.keyText("Ctrl+F")
                    Layout.minimumWidth: 0
                    contentItem: RowLayout {
                        spacing: Theme.spSm
                        Icon { name: "search"; size: Theme.fsMd; color: Theme.textMuted }
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: findPerson.text
                            textFormat: Text.PlainText
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            color: Theme.text
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: Style.keyHints && findPerson.width >= Theme.px(251)
                            text: AppController.keyText("Ctrl+F")
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            color: Theme.textMuted
                        }
                    }
                    onClicked: root.addRequested()
                }

                FontMetrics { id: contactType; font.family: Theme.fontUi; font.pixelSize: Theme.fsMd; font.weight: Theme.fwTitle }
                FontMetrics { id: detailType; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm }
                ListView {
                    id: list
                    objectName: "people-dialog-list"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    // Keep the selected person's details reachable below a compact list.
                    Layout.maximumHeight: !list.count && root.current.id ? 0
                                          : root.stacked && root.current.id
                                          ? Math.min(Theme.px(144), Math.max(list.contentHeight, Theme.px(60)))
                                          : Math.max(list.contentHeight, Theme.px(120))
                    Layout.preferredHeight: Layout.maximumHeight
                    clip: true
                    spacing: Theme.spXs
                    model: AppController.activePeople
                    onCountChanged: if (root.visible) Qt.callLater(root.restoreRow)
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: false
                    highlightMoveDuration: 0
                    pixelAligned: true
                    ScrollBar.vertical: ThinScrollBar { cue: true }
                    activeFocusOnTab: true
                    Accessible.role: Accessible.List
                    Accessible.name: I18n.t("today.people")
                    Keys.onShortcutOverride: e => {
                        if (e.matches(StandardKey.Copy) && root.currentId) e.accepted = true;
                    }
                    // The state, by key (dogfood 2026-10-20): Ctrl+Return is
                    // the main move ("Написал", "Ответил" on a wait),
                    // Backspace puts a wait or a reply back on "write";
                    // Return alone edits. One handler: Keys.onReturnPressed
                    // runs before onPressed and would swallow Ctrl+Return.
                    Keys.onPressed: (e) => {
                        const st = root.current.state;
                        if (e.matches(StandardKey.Copy) && root.currentId) {
                            if (!e.isAutoRepeat) rowMenu.copyContact(root.current);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier))) {
                            if (!e.isAutoRepeat && root.currentId) rowMenu.openFor(root.current, list.currentItem || list);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_PageUp || e.key === Qt.Key_PageDown) {
                            root.jumpPage(e.key === Qt.Key_PageDown ? 1 : -1);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Home || e.key === Qt.Key_End) {
                            root.selectRow(e.key === Qt.Key_Home ? 0 : list.count - 1);
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            if (e.isAutoRepeat || !root.currentId.length) {
                                // nothing open
                            } else if (!(e.modifiers & Qt.ControlModifier)) {
                                root.editRequested(root.currentId);
                            } else if (st === "pinged" && root.linkedTasks.length > 1) {
                                const first = linkedRows.itemAt(0) as LinkedTask;
                                if (first) first.answerButton.forceActiveFocus(Qt.TabFocusReason);
                            } else if (st === "pinged" && root.linkedTasks.length === 1) {
                                const task = root.linkedTasks[0];
                                AppController.answerWaitingOn(root.currentId, task.id, task.profileId, task.since);
                            } else if (st === "todo" || st === "pinged") {
                                // A reply is the end: only Backspace moves it.
                                AppController.setPersonState(root.currentId, st === "pinged" ? "replied" : "pinged");
                            }
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Backspace && (st === "pinged" || st === "replied")) {
                            if (!e.isAutoRepeat) AppController.setPersonState(root.currentId, "todo");
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Down || AppController.keyMatches("board.cursorDown", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                            root.selectRow(Math.min(list.count - 1, list.currentIndex + 1));
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Up || AppController.keyMatches("board.cursorUp", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                            root.selectRow(Math.max(0, list.currentIndex - 1));
                            e.accepted = true;
                        }
                    }
                    // Del takes the person off (Undo in the toast) in either
                    // keymap, once per press (dogfood 2026-10-19); the keymap's
                    // own down / up walk the list too (j / k in Vim).
                    Keys.onDeletePressed: (e) => {
                        e.accepted = true;
                        if (!e.isAutoRepeat && root.currentId.length) AppController.donePersonPing(root.currentId);
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: list.count === 0 && !root.current.id
                        textFormat: Text.PlainText
                        text: I18n.t("people.empty")
                        color: Theme.textDim
                        font.pixelSize: Theme.fsSm
                    }

                    delegate: Rectangle {
                        id: row
                        required property int index
                        readonly property string contactId: String(row.model.id || "")
                        required property string name
                        required property string role
                        required property string question
                        required property var model
                        readonly property bool on: row.contactId === root.currentId
                        readonly property bool namesake: root.namesakes.has(row.name.trim().toLowerCase())
                        readonly property bool owed: root._rev >= 0 && row.model.state === "todo" && !!AppController.personById(row.contactId).replyOwed
                        width: ListView.view ? ListView.view.width : 0
                        // The list sizes itself to its content. Do not feed delegate layout or
                        // inherited visibility back into the list during a model reset.
                        readonly property bool hasDetail: row.question.length > 0 || !!row.role || !row.namesake
                        readonly property int detailLines: (row.namesake ? 1 : 0) + (row.hasDetail ? 1 : 0)
                        implicitHeight: Math.max(Theme.px(34), Math.ceil(contactType.height)
                                         + row.detailLines * (Math.ceil(detailType.height) + Theme.sp2xs))
                                      + 2 * (root.compact ? Theme.spSm : Theme.spMd)
                        radius: Theme.radiusMd
                        color: row.on ? Theme.workFill : hov.hovered ? Theme.rowHighlight : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        Accessible.role: Accessible.ListItem
                        Accessible.name: [row.name, row.role, "@" + row.contactId, row.question].filter(Boolean).join(", ")
                        Accessible.selected: row.on
                        border.color: row.on && list.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : row.on ? Theme.workEdge : "transparent"
                        border.width: 1
                        HoverHandler { id: hov }
                        AuthorAvatar {
                            id: face
                            visible: row.width >= Theme.px(274)
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.spMd
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.px(34)
                            height: width
                            personName: row.name
                            surface: row.color
                            fill: row.on ? Theme.workEdge : Theme.panel3
                            ink: Theme.text
                        }
                        ColumnLayout {
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: face.visible ? face.width + 2 * Theme.spMd : Theme.spMd
                            anchors.rightMargin: Theme.spLg
                            spacing: Theme.sp2xs
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spSm
                                Text {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    text: row.name
                                    maximumLineCount: 1
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.weight: Theme.fwTitle
                                    font.pixelSize: Theme.fsMd
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: row.owed ? I18n.t("people.owed") : root._stateText(row.model.state, null)
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: Math.max(0, row.width * 0.36)
                                    color: row.owed || row.model.state === "todo" ? Theme.accentStrong : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                            Text {
                                objectName: "people-dialog-handle"
                                Layout.fillWidth: true
                                visible: row.namesake
                                textFormat: Text.PlainText
                                text: "@" + row.contactId
                                elide: Text.ElideMiddle
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: row.hasDetail
                                textFormat: Text.PlainText
                                text: row.question || row.role || (row.namesake ? "" : "@" + row.contactId)
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                        }
                        ClickArea {
                            activeFocusOnTab: false
                            label: row.Accessible.name
                            tip: [row.name, "@" + row.contactId, row.role].filter(Boolean).join(" · ")
                            onActivated: { root.selectRow(row.index); list.forceActiveFocus(Qt.MouseFocusReason); }
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: { root.selectRow(row.index); rowMenu.openFor(root.current); }
                        }
                    }
                }

                Item { visible: !root.stacked; Layout.fillHeight: true }
            }

            Rectangle {
                visible: !!root.current.id
                Layout.fillWidth: root.stacked
                Layout.fillHeight: !root.stacked
                implicitWidth: 1
                implicitHeight: 1
                color: Theme.border
            }

            ScrollView {
                id: details
                Layout.minimumWidth: 0
                Layout.minimumHeight: 0
                Layout.preferredWidth: root.stacked ? 1 : Theme.px(484)
                Layout.preferredHeight: root.stacked ? Theme.px(280) : implicitHeight
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                visible: !!root.current.id
                contentWidth: availableWidth
                contentHeight: detailColumn.implicitHeight
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical: ThinScrollBar { cue: true }
                function revealAction() {
                    if (root.visible && details.activeFocus)
                        DesktopKeys.revealField(details.contentItem, details.Window.activeFocusItem, Theme.spMd);
                }
                Connections {
                    target: details.Window.window
                    enabled: root.visible
                    function onActiveFocusItemChanged() { Qt.callLater(details.revealAction); }
                }

                ColumnLayout {
                    id: detailColumn
                    width: Math.max(0, details.availableWidth - Theme.spSm)
                    spacing: Theme.spSm

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        AuthorAvatar {
                            visible: detailColumn.width >= Theme.px(318)
                            Layout.preferredWidth: Theme.px(40)
                            Layout.preferredHeight: Theme.px(40)
                            personName: root.current.name || ""
                            surface: Theme.panel
                            fill: Theme.workFill
                            ink: Theme.text
                        }
                        SelectableText {
                            objectName: "people-dialog-name"
                            Layout.fillWidth: true
                            wrapMode: TextEdit.Wrap
                            textFormat: TextEdit.PlainText
                            text: root.current.name || ""
                            color: Theme.text
                            font.pixelSize: Theme.typeStep(2)
                            font.weight: Theme.fwHeading
                        }
                        Item {
                            Layout.preferredWidth: Theme.px(26)
                            Layout.preferredHeight: Theme.px(26)
                            Icon {
                                anchors.centerIn: parent
                                name: "copy"
                                size: Theme.fsMd
                                color: copyContact.hovered ? Theme.text : Theme.textMuted
                            }
                            ClickArea {
                                id: copyContact
                                objectName: "people-dialog-copy"
                                label: rowMenu.copyLabel(root.current)
                                tip: label + " · " + AppController.keyText("Ctrl+C")
                                onActivated: rowMenu.copyContact(root.current)
                            }
                        }
                        Item {
                            Layout.preferredWidth: Theme.px(28)
                            Layout.preferredHeight: Theme.px(28)
                            Icon {
                                anchors.centerIn: parent
                                name: "more"
                                size: Theme.fsLg
                                color: contactMenu.hovered ? Theme.text : Theme.textMuted
                            }
                            ClickArea {
                                id: contactMenu
                                objectName: "people-dialog-more"
                                label: I18n.t("people.contactActions")
                                tip: label
                                onActivated: rowMenu.openFor(root.current, contactMenu)
                            }
                        }
                    }
                    SelectableText {
                        objectName: "people-dialog-identity"
                        Layout.fillWidth: true
                        wrapMode: TextEdit.Wrap
                        visible: text.length > 0
                        textFormat: TextEdit.PlainText
                        text: [root.current.id ? "@" + root.current.id : "", root.current.role].filter(Boolean).join(" · ")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                    }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        objectName: "people-dialog-state"
                        visible: text.length > 0
                        textFormat: Text.PlainText
                        text: root.currentStateText
                        color: Theme.text
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        Layout.topMargin: Theme.spMd
                        visible: (root.current.question || "").length > 0
                        textFormat: Text.PlainText
                        text: I18n.t(root.current.replyOwed ? "person.ownReply" : root.current.state === "todo" ? "people.dialog.ask" : "people.myQuestion")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    SelectableText {
                        objectName: "people-dialog-question"
                        Layout.fillWidth: true
                        visible: text.length > 0
                        textFormat: TextEdit.PlainText
                        text: root.current.question || ""
                        wrapMode: TextEdit.Wrap
                        color: Theme.text
                        font.pixelSize: Theme.fsMd
                    }
                    // What can happen next from where they are (dogfood
                    // 2026-10-20): write → wait for the reply → replied; a wait
                    // or a reply can go back to "write".
                    Flow {
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spMd
                        spacing: Theme.spSm
                        PillButton {
                            objectName: "people-dialog-wrote"
                            visible: root.current.state === "todo"
                            small: true
                            text: I18n.t(root.current.replyOwed ? "people.answered" : "people.localWrite")
                            primary: true
                            actionHint: I18n.t("people.localAction")
                            onClicked: AppController.setPersonState(root.currentId, "pinged")
                        }
                        PillButton {
                            objectName: "people-written-no-reply"
                            small: true
                            visible: root.current.state === "todo" && !root.current.replyOwed
                            text: I18n.t("people.localDone")
                            onClicked: AppController.finishWriting(root.currentId, root.current._profileId)
                        }
                        PillButton {
                            objectName: "people-dialog-replied"
                            small: true
                            visible: root.current.state === "pinged" && !root.linkedTasks.length
                            text: I18n.t("people.gotReply")
                            primary: true
                            onClicked: AppController.setPersonState(root.currentId, "replied")
                        }
                        // Back on "Кому написать" (APP-321).
                        PillButton {
                            objectName: "people-dialog-todo"
                            small: true
                            visible: root.current.state !== "todo"
                            text: I18n.t(root.current.state === "idle" ? "people.detail.todo" : "people.dialog.again")
                            primary: root.current.state !== "pinged"
                            onClicked: AppController.setPersonState(root.currentId, "todo")
                        }
                        PillButton {
                            objectName: "people-dialog-edit"
                            small: true
                            text: I18n.t("people.editContact")
                            actionHint: text + " · Enter"
                            onClicked: root.editRequested(root.currentId)
                        }
                        PillButton {
                            objectName: "people-dialog-dismiss"
                            visible: root.current.state !== "idle"
                            small: true
                            text: I18n.t("people.menu.dismiss")
                            actionHint: text + " · Del"
                            onClicked: AppController.donePersonPing(root.currentId)
                        }
                    }
                    PillButton {
                        objectName: "people-dialog-defer"
                        visible: !!root.current.canDefer
                        small: true
                        text: I18n.t("people.remindNext")
                        onClicked: AppController.deferPing(root.currentId, root.current._profileId)
                    }
                    Text {
                        objectName: "people-dialog-keys"
                        Layout.fillWidth: true
                        visible: Style.keyHints && list.activeFocus && AppController.keyboardNavigation && root.currentId.length > 0
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        text: root.current.state === "pinged" ? I18n.t(root.linkedTasks.length < 2 ? "people.keys.gotReply" : "people.keys.select")
                                                                        .arg(AppController.keyText("Ctrl+Enter"))
                              : root.current.state === "todo" ? I18n.t(root.current.replyOwed ? "people.keys.owe" : "people.keys.ask")
                                                                     .arg(AppController.keyText("Ctrl+Enter"))
                              : I18n.t(root.current.state === "idle" ? "people.keys.idle" : "people.keys.other")
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
                    }
                    Repeater {
                        model: root.visibleConversations
                        delegate: ColumnLayout {
                            id: route
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            SelectableText {
                                Layout.fillWidth: true
                                textFormat: TextEdit.PlainText
                                text: ["Mattermost", route.modelData.reason && route.modelData.login
                                       ? "@" + route.modelData.login : "", route.modelData.host].filter(Boolean).join(" · ")
                                font.pixelSize: Theme.fsXs
                                color: Theme.textDim
                                wrapMode: TextEdit.Wrap
                            }
                            PillButton {
                                id: openChat
                                objectName: "people-open-mattermost"
                                Layout.maximumWidth: detailColumn.width
                                small: true
                                visible: !route.modelData.reason
                                enabled: !route.modelData.reason
                                text: I18n.t("people.openChat") + " · " + root.channelLabel(route.modelData)
                                contentItem: Text {
                                    text: openChat.text
                                    textFormat: Text.PlainText
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.weight: Theme.fwHeading
                                    elide: Text.ElideRight
                                    color: openChat.hovered ? Theme.buttonTextPrimary : Theme.buttonText
                                    verticalAlignment: Text.AlignVCenter
                                }
                                onClicked: conversation.showFor(route.modelData, "")
                            }
                            Text {
                                visible: !!route.modelData.reason
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: visible ? I18n.t("chat." + route.modelData.reason) : ""
                                font.pixelSize: Theme.fsSm
                                color: Theme.textMuted
                                wrapMode: Text.Wrap
                            }
                            Repeater {
                                model: route.modelData.reason ? [] : route.modelData.pins || []
                                delegate: PillButton {
                                    id: pinned
                                    required property string modelData
                                    enabled: !route.modelData.reason
                                    text: I18n.t("chat.thread") + " · " + pinned.modelData.slice(0, 7)
                                    small: true
                                    onClicked: conversation.showFor(route.modelData, pinned.modelData)
                                }
                            }
                        }
                    }
                    PillButton {
                        objectName: "people-chat-settings"
                        visible: root.visibleConversations.some(route => !!route.reason)
                        text: I18n.t("people.mattermostSettings")
                        small: true
                        onClicked: root.openMattermostSettings()
                    }
                    // What Tabless knows links to the person (DG-002): tasks
                    // waiting on them, their next meetings. A block with nothing
                    // in it is not drawn.
                    Text {
                        Layout.topMargin: Theme.spMd
                        visible: root.linkedTasks.length > 0
                        textFormat: Text.PlainText
                        text: I18n.t("people.dialog.tasks")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    Repeater {
                        id: linkedRows
                        model: root.linkedTasks
                        delegate: LinkedTask {}
                        component LinkedTask: RowLayout {
                            id: lt
                            property alias answerButton: answer
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                objectName: "people-dialog-task"
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: (lt.modelData.key ? lt.modelData.key + " · " : "") + lt.modelData.title
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                color: ltCA.hovered ? Theme.accent : Theme.text
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.pixelSize: Theme.fsMd
                                lineHeight: Math.round(font.pixelSize * 1.7)
                                lineHeightMode: Text.FixedHeight
                                ClickArea {
                                    id: ltCA
                                    label: lt.modelData.title
                                tip: parent.truncated ? parent.text : ""
                                    onActivated: { root.close(); root.taskRequested(lt.modelData.id); }
                                }
                            }
                            PillButton {
                                id: answer
                                objectName: "people-answer-" + lt.modelData.id
                                text: I18n.t("people.markAnswer")
                                small: true
                                primary: root.linkedTasks.length === 1 && root.current.state === "pinged"
                                onClicked: AppController.answerWaitingOn(root.currentId, lt.modelData.id, lt.modelData.profileId, lt.modelData.since)
                            }
                        }
                    }
                    Text {
                        Layout.topMargin: Theme.spMd
                        visible: root.meetings.length > 0
                        textFormat: Text.PlainText
                        text: I18n.t("people.dialog.meetings")
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    Repeater {
                        model: root.meetings
                        delegate: Text {
                            id: mt
                            required property var modelData
                            objectName: "people-dialog-meeting"
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: root.meetingWhen(mt.modelData) + " · " + mt.modelData.title
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            color: mtCA.hovered ? Theme.accent : Theme.text
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                            font.pixelSize: Theme.fsMd
                            lineHeight: Math.round(font.pixelSize * 1.7)
                            lineHeightMode: Text.FixedHeight
                            ClickArea {
                                id: mtCA
                                label: mt.modelData.title
                                tip: parent.truncated ? parent.text : ""
                                onActivated: { root.close(); root.meetingRequested(mt.modelData.id, mt.modelData.occurrence); }
                            }
                        }
                    }
                    Text {
                        visible: root.history.length > 0
                        Layout.topMargin: Theme.spMd
                        text: I18n.t("people.history")
                        textFormat: Text.PlainText
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                        font.weight: Theme.fwHeading
                    }
                    Repeater {
                        model: root.history
                        delegate: Text {
                            id: previous
                            required property var modelData
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: modelData.taskId ? Theme.accent : Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            text: I18n.fmtDate(new Date(modelData.at), "dayMonthYear") + " · "
                                + root._stateText(modelData.state, null) + " " + modelData.title
                            ClickArea {
                                enabled: !!previous.modelData.taskId
                                label: previous.modelData.title
                                onActivated: { root.close(); root.taskRequested(previous.modelData.taskId); }
                            }
                        }
                    }
                }
            }
        }
    }
}
