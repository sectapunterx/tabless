pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "TaskDates.js" as TaskDates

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
    padding: Theme.inset
    readonly property bool compact: !!parent && (parent.width < Theme.px(1000) || parent.height < Theme.px(660))
    readonly property bool stacked: !list.count || root.availableWidth < Theme.px(620)
    width: Theme.popupWidth(Theme.px(!list.count ? 492 : root.compact ? 770 : 896), Overlay.overlay)
    height: Theme.popupHeight(Math.min(Math.max(implicitHeight, Theme.px(240)), Theme.px(root.compact ? 510 : 660)), Overlay.overlay)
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
    readonly property var namesakes: {
        const duplicate = new Set();
        if (!root.visible || root._rev < 0) return duplicate;
        const m = AppController.activePeople;
        const names = new Set();
        for (let i = 0; i < list.count; ++i) {
            const name = m.data(m.index(i, 0), Qt.UserRole + 2);
            if (names.has(name)) duplicate.add(name);
            names.add(name);
        }
        return duplicate;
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
    function restoreRow() {
        if (!root.visible) return;
        if (root.currentId && root.current.id) list.currentIndex = root.rowOf(root.currentId);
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
        function onDataChanged() { root._rev++; }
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
            ClickArea { id: closeClick; label: I18n.t("common.close"); onActivated: root.close() }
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
            onEditRequested: (id) => root.editRequested(id)
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: root.stacked ? 1 : 3
            columnSpacing: root.compact ? Theme.spMd : Theme.sp2xl
            rowSpacing: Theme.spSm

            ColumnLayout {
                Layout.preferredWidth: 1
                Layout.fillWidth: true
                Layout.fillHeight: !root.stacked || !root.current.id
                spacing: Theme.spSm

                PillButton {
                    id: findPerson
                    objectName: "people-dialog-add"
                    Layout.fillWidth: true
                    text: I18n.t("people.findOrAdd")
                    keyHint: AppController.keyText("Ctrl+F")
                    onClicked: root.addRequested()
                }

                ListView {
                    id: list
                    objectName: "people-dialog-list"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    // "+ человек" follows the last person, not the dialog's
                    // bottom (R4-042); a long list still scrolls.
                    Layout.maximumHeight: !list.count && root.current.id ? 0
                                          : root.stacked && root.current.id
                                          ? Math.min(Theme.px(144), Math.max(list.contentHeight, Theme.px(60)))
                                          : Math.max(list.contentHeight, Theme.px(120))
                    Layout.preferredHeight: Layout.maximumHeight
                    clip: true
                    spacing: Theme.sp2xs
                    model: AppController.activePeople
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: true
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
                        required property string id
                        required property string name
                        required property string role
                        required property string question
                        required property var model
                        readonly property bool on: row.id === root.currentId
                        readonly property bool namesake: root.namesakes.has(row.name)
                        readonly property bool owed: root._rev >= 0 && row.model.state === "todo" && !!AppController.personById(row.id).replyOwed
                        width: ListView.view ? ListView.view.width : 0
                        implicitHeight: col.implicitHeight + 2 * (root.compact ? Theme.spSm : Theme.spMd)
                        radius: Theme.radiusMd
                        color: row.on ? Theme.panel2 : (hov.hovered ? Theme.withAlpha(Theme.text, 0.03) : "transparent")
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        Accessible.role: Accessible.ListItem
                        Accessible.name: [row.name, row.role, "@" + row.id, row.question].filter(Boolean).join(", ")
                        border.color: row.on && list.activeFocus ? Theme.accent : "transparent"
                        border.width: 1
                        HoverHandler { id: hov }
                        ColumnLayout {
                            id: col
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: Theme.spLg; anchors.rightMargin: Theme.spLg
                            spacing: Theme.sp2xs
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spSm
                                // Names in body weight (R4-040).
                                Text {
                                    textFormat: Text.PlainText
                                    Layout.maximumWidth: Theme.px(root.compact ? 132 : 188)
                                    elide: Text.ElideRight
                                    text: row.name
                                    color: Theme.text
                                    font.pixelSize: Theme.fsMd
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: row.role || (row.namesake ? "" : "@" + row.id)
                                    elide: Text.ElideRight
                                    color: Theme.textDim
                                    font.pixelSize: Theme.fsXs
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: row.owed ? I18n.t("people.owed") : root._stateText(row.model.state, root.compact ? null : row.model.stateAt)
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: Theme.px(root.compact ? 115 : 164)
                                    color: Theme.textDim
                                    font.pixelSize: Theme.fsSm
                                }
                            }
                            Text {
                                objectName: "people-dialog-handle"
                                Layout.fillWidth: true
                                visible: row.namesake
                                textFormat: Text.PlainText
                                text: "@" + row.id
                                elide: Text.ElideMiddle
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsSm
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: row.question.length > 0
                                textFormat: Text.PlainText
                                text: row.question
                                elide: Text.ElideRight
                                // N-Oth-Archive-People: 13 px, dim (R4-039).
                                color: Theme.textDim
                                font.pixelSize: Theme.fsMd
                            }
                        }
                        ClickArea {
                            activeFocusOnTab: false
                            label: row.Accessible.name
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
                Layout.preferredWidth: 1
                Layout.preferredHeight: root.stacked ? Theme.px(280) : implicitHeight
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                visible: !!root.current.id
                contentWidth: availableWidth
                contentHeight: detailColumn.implicitHeight
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                ColumnLayout {
                    id: detailColumn
                    width: details.availableWidth - Theme.spSm
                    spacing: Theme.spSm

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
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
                        color: root.current.state === "pinged" ? Theme.textMuted : Theme.text
                        font.pixelSize: Theme.fsSm
                    }
                    Text {
                        Layout.topMargin: Theme.spMd
                        visible: (root.current.question || "").length > 0
                        textFormat: Text.PlainText
                        text: I18n.t(root.current.replyOwed ? "person.ownReply" : root.current.state === "todo" ? "people.dialog.ask" : "people.myQuestion")
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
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
                                objectName: "people-open-mattermost"
                                Layout.maximumWidth: detailColumn.width
                                small: true
                                visible: !route.modelData.reason
                                enabled: !route.modelData.reason
                                text: I18n.t("people.openChat") + " · " + root.channelLabel(route.modelData)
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
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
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
                                elide: Text.ElideRight
                                color: ltCA.hovered ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.pixelSize: Theme.fsMd
                                lineHeight: Math.round(font.pixelSize * 1.7)
                                lineHeightMode: Text.FixedHeight
                                ClickArea {
                                    id: ltCA
                                    label: lt.modelData.title
                                    onActivated: { root.close(); root.taskRequested(lt.modelData.id); }
                                }
                            }
                            PillButton {
                                id: answer
                                objectName: "people-answer-" + lt.modelData.id
                                text: I18n.t("waiting.clear")
                                onClicked: AppController.answerWaitingOn(root.currentId, lt.modelData.id, lt.modelData.profileId, lt.modelData.since)
                            }
                        }
                    }
                    Text {
                        Layout.topMargin: Theme.spMd
                        visible: root.meetings.length > 0
                        textFormat: Text.PlainText
                        text: I18n.t("people.dialog.meetings")
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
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
                            elide: Text.ElideRight
                            color: mtCA.hovered ? Theme.text : Theme.textMuted
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                            font.pixelSize: Theme.fsMd
                            lineHeight: Math.round(font.pixelSize * 1.7)
                            lineHeightMode: Text.FixedHeight
                            ClickArea {
                                id: mtCA
                                label: mt.modelData.title
                                onActivated: { root.close(); root.meetingRequested(mt.modelData.id, mt.modelData.occurrence); }
                            }
                        }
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
                            objectName: "people-toggle-owed"
                            small: true
                            visible: root.current.state === "todo"
                            text: I18n.t(root.current.replyOwed ? "people.markQuestion" : "people.markOwed")
                            onClicked: AppController.setReplyOwed(root.currentId, root.current._profileId, !root.current.replyOwed)
                        }
                        PillButton {
                            objectName: "people-dialog-replied"
                            visible: root.current.state === "pinged" && root.linkedTasks.length < 2
                            text: I18n.t("people.gotReply")
                            primary: true
                            onClicked: AppController.setPersonState(root.currentId, "replied")
                        }
                        // Back on "Кому написать" (APP-321).
                        PillButton {
                            objectName: "people-dialog-todo"
                            visible: root.current.state !== "todo"
                            text: I18n.t(root.current.state === "idle" ? "people.detail.todo" : "people.dialog.again")
                            onClicked: AppController.setPersonState(root.currentId, "todo")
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
                        visible: Style.keyHints && list.activeFocus && root.currentId.length > 0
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
                    RowLayout {
                        Layout.topMargin: Theme.spSm
                        spacing: Theme.spLg
                        Text {
                            objectName: "people-dialog-edit"
                            textFormat: Text.PlainText
                            text: I18n.t("people.menu.edit")
                            color: Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            font.underline: true
                            ClickArea { label: I18n.t("people.menu.edit"); onActivated: root.editRequested(root.currentId) }
                        }
                        Text {
                            objectName: "people-dialog-dismiss"
                            visible: root.current.state !== "idle"
                            textFormat: Text.PlainText
                            text: I18n.t("people.menu.dismiss")
                            color: Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            font.underline: true
                            ClickArea { label: I18n.t("people.menu.dismiss"); onActivated: AppController.donePersonPing(root.currentId) }
                        }
                    }
                    Text {
                        visible: root.history.length > 0
                        Layout.topMargin: Theme.spMd
                        text: I18n.t("people.history")
                        textFormat: Text.PlainText
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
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
