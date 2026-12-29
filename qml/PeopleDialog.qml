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
    width: Math.min(Theme.px(720), (parent ? parent.width : 800) - 2 * Theme.sp3xl)
    // As tall as what it shows, up to 520: with four people a fixed 520
    // left a block of nothing under the list (EYES-11).
    height: Math.min(Math.max(implicitHeight, Theme.px(240)), Theme.px(520), (parent ? parent.height : 600) - 2 * Theme.sp3xl)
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
    MattermostConversation { id: conversation }
    function channelLabel(item) {
        if (item.type === "D") return "@" + item.login;
        const prefix = item.type === "G" ? I18n.t("chat.group") + " " : "#";
        return prefix + item.name + (item.team ? " · " + item.team.slice(0, 7) : "");
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
        function onDocsStateChanged() { root._rev++; }
        function onAppSettingsJsonChanged() { if (root.visible) root._rev++; }
    }
    onCurrentIdChanged: details.contentItem.contentY = 0
    // "пт 11:00", "Fri 11:00"; an all-day meeting is the day alone.
    function meetingWhen(m) {
        const d = new Date(m.date);
        const day = I18n.dayName(d.getDay());
        return m.allDay ? day : day + " " + Theme.fmtHour(m.start);
    }

    // The row of `id` in the list, or -1.
    function rowOf(id) {
        const m = AppController.activePeople;
        for (let i = 0; i < list.count; ++i) {
            if (m.data(m.index(i, 0), Qt.UserRole + 1) === id) return i;
        }
        return -1;
    }
    function showFor(id) {
        root.open();
        // An imported contact can be idle and therefore absent from the
        // pending list. Do not select another person in that case.
        const want = id ? root.rowOf(id) : list.count ? 0 : -1;
        list.currentIndex = -1;
        if (want >= 0) list.currentIndex = want;
        const m = AppController.activePeople;
        root.currentId = id || (want >= 0 ? m.data(m.index(want, 0), Qt.UserRole + 1) : "");
        list.forceActiveFocus();
    }

    Connections {
        target: AppController.people
        function onDataChanged() { root._rev++; }
        function onRowsRemoved() { root._rev++; }
        function onModelReset() { root._rev++; }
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
        if (c.state === "todo") return I18n.t(c.replyOwed ? "people.owe" : "people.detail.todo") + (c.when ? " · " + c.when : "");
        if (c.state === "pinged") return I18n.t("pings.waitingCap") + (c.ago ? " · " + c.ago : "");
        if (c.state === "replied") return I18n.t("people.detail.replied") + (c.ago ? " · " + c.ago : "");
        return "";
    }

    header: DialogHeader { text: I18n.t("today.people") }
    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spLg

        // Right-click on a row (R2-063); its tasks are already beside the list.
        PersonMenu {
            id: rowMenu
            showLinks: false
            onEditRequested: (id) => root.editRequested(id)
        }

        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("people.dialog.sub")
            color: Theme.textDim
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Theme.sp2xl

            ColumnLayout {
                Layout.preferredWidth: 1
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: Theme.spSm

                ListView {
                    id: list
                    objectName: "people-dialog-list"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    // "+ человек" follows the last person, not the dialog's
                    // bottom (R4-042); a long list still scrolls.
                    Layout.maximumHeight: Math.max(list.contentHeight, Theme.px(120))
                    Layout.preferredHeight: Math.max(list.contentHeight, Theme.px(120))
                    clip: true
                    spacing: Theme.sp2xs
                    model: AppController.activePeople
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: true
                    activeFocusOnTab: true
                    Accessible.role: Accessible.List
                    // The state, by key (dogfood 2026-10-20): Ctrl+Return is
                    // the main move ("Написал", "Ответил" on a wait),
                    // Backspace puts a wait or a reply back on "write";
                    // Return alone edits. One handler: Keys.onReturnPressed
                    // runs before onPressed and would swallow Ctrl+Return.
                    Keys.onPressed: (e) => {
                        const st = root.current.state;
                        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                            if (e.isAutoRepeat || !root.currentId.length) {
                                // nothing open
                            } else if (!(e.modifiers & Qt.ControlModifier)) {
                                root.editRequested(root.currentId);
                            } else if (st === "todo" || st === "pinged") {
                                // A reply is the end: only Backspace moves it.
                                AppController.setPersonState(root.currentId, st === "pinged" ? "replied" : "pinged");
                            }
                            e.accepted = true;
                        } else if (e.key === Qt.Key_Backspace && (st === "pinged" || st === "replied")) {
                            AppController.setPersonState(root.currentId, "todo");
                            e.accepted = true;
                        } else if (AppController.keyMatches("board.cursorDown", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                            list.incrementCurrentIndex();
                            e.accepted = true;
                        } else if (AppController.keyMatches("board.cursorUp", e.key, e.modifiers, e.text, e.nativeScanCode)) {
                            list.decrementCurrentIndex();
                            e.accepted = true;
                        }
                    }
                    // Del takes the person off (Undo in the toast) in either
                    // keymap, once per press (dogfood 2026-10-19); the keymap's
                    // own down / up walk the list too (j / k in Vim).
                    Keys.onDeletePressed: (e) => {
                        e.accepted = true;
                        if (!e.isAutoRepeat && root.currentId.length) AppController.deletePerson(root.currentId);
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: list.count === 0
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
                        ListView.onIsCurrentItemChanged: if (ListView.isCurrentItem) root.currentId = row.id
                        width: ListView.view ? ListView.view.width : 0
                        implicitHeight: col.implicitHeight + 2 * Theme.spMd
                        radius: Theme.radiusMd
                        color: row.on ? Theme.panel2 : (hov.hovered ? Theme.withAlpha(Theme.text, 0.03) : "transparent")
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        Accessible.role: Accessible.ListItem
                        Accessible.name: row.name + (row.role.length ? ", " + row.role : "")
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
                                    text: row.name
                                    color: Theme.text
                                    font.pixelSize: Theme.fsMd
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: row.role
                                    elide: Text.ElideRight
                                    color: Theme.textDim
                                    font.pixelSize: Theme.fsXs
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: root._stateText(row.model.state, row.model.stateAt)
                                    color: Theme.textDim
                                    font.pixelSize: Theme.fsSm
                                }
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
                            label: row.name
                            onActivated: { list.currentIndex = row.index; root.currentId = row.id; }
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: rowMenu.openFor({ id: row.id })
                        }
                    }
                }

                Text {
                    objectName: "people-dialog-add"
                    textFormat: Text.PlainText
                    readonly property string addKey: Style.keyHints ? I18n.shortcut("person.new") : ""
                    text: I18n.t("people.dialog.add") + (addKey ? " · " + addKey : "")
                    color: Theme.textMuted
                    font.pixelSize: Theme.fsSm
                    ClickArea {
                        label: I18n.t("people.dialog.add")
                        onActivated: root.addRequested()
                    }
                }
                Item { Layout.fillHeight: true }
            }

            Rectangle {
                Layout.fillHeight: true
                implicitWidth: 1
                color: Theme.border
            }

            ScrollView {
                id: details
                Layout.preferredWidth: 1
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

                    Text {
                        textFormat: Text.PlainText
                        text: root.current.name || ""
                        color: Theme.text
                        font.pixelSize: Theme.typeStep(2)
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        visible: text.length > 0
                        textFormat: Text.PlainText
                        text: root.current.role || ""
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsSm
                    }
                    Text {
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
                        text: I18n.t("people.dialog.ask")
                        color: Theme.textDim
                        font.pixelSize: Theme.fsXs
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        textFormat: Text.PlainText
                        text: root.current.question || ""
                        wrapMode: Text.Wrap
                        // The detail values: 13 px, muted, line-height 1.7 (R4-039).
                        color: Theme.textMuted
                        font.pixelSize: Theme.fsMd
                        lineHeight: Math.round(font.pixelSize * 1.7)
                        lineHeightMode: Text.FixedHeight
                    }
                    Repeater {
                        model: root.conversations
                        delegate: ColumnLayout {
                            id: route
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: "Mattermost · " + (route.modelData.host || "")
                                font.pixelSize: Theme.fsXs
                                color: Theme.textDim
                                wrapMode: Text.Wrap
                            }
                            PillButton {
                                objectName: "people-open-mattermost"
                                Layout.maximumWidth: detailColumn.width
                                small: true
                                enabled: !route.modelData.reason
                                text: root.channelLabel(route.modelData)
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
                                model: route.modelData.pins || []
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
                        model: root.linkedTasks
                        delegate: RowLayout {
                            id: lt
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
                            visible: root.current.state !== "pinged" && root.current.state !== "replied"
                            small: true
                            text: I18n.t(root.current.replyOwed ? "people.answered" : "people.menu.wrote")
                            primary: true
                            onClicked: AppController.setPersonState(root.currentId, "pinged")
                        }
                        PillButton {
                            objectName: "people-written-no-reply"
                            small: true
                            visible: root.current.state === "todo" && !root.current.replyOwed
                            text: I18n.t("people.noReply")
                            onClicked: AppController.finishWriting(root.currentId, root.current._profileId)
                        }
                        PillButton {
                            objectName: "people-toggle-owed"
                            small: true
                            visible: root.current.state === "todo"
                            text: I18n.t(root.current.replyOwed ? "people.myQuestion" : "people.owe")
                            onClicked: AppController.setReplyOwed(root.currentId, root.current._profileId, !root.current.replyOwed)
                        }
                        PillButton {
                            objectName: "people-dialog-replied"
                            visible: root.current.state === "pinged" && root.linkedTasks.length < 2
                            text: I18n.t("people.state.replied.tag")
                            primary: true
                            onClicked: AppController.setPersonState(root.currentId, "replied")
                        }
                        // Back on "Кому написать" (APP-321).
                        PillButton {
                            objectName: "people-dialog-todo"
                            visible: root.current.state !== "todo"
                            text: I18n.t("people.dialog.again")
                            onClicked: AppController.setPersonState(root.currentId, "todo")
                        }
                    }
                    PillButton {
                        objectName: "people-dialog-defer"
                        visible: !!root.current.canDefer
                        text: I18n.t("people.defer")
                        onClicked: AppController.deferPing(root.currentId, root.current._profileId)
                    }
                    Text {
                        objectName: "people-dialog-keys"
                        visible: list.activeFocus && root.currentId.length > 0
                        textFormat: Text.PlainText
                        text: root.current.state === "pinged" ? I18n.t("people.keys.waiting")
                            : root.current.state === "todo" ? I18n.t("people.keys.todo") : I18n.t("people.keys.other")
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
                            textFormat: Text.PlainText
                            text: I18n.t("people.menu.dismiss")
                            color: Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            font.underline: true
                            ClickArea { label: I18n.t("people.menu.dismiss"); onActivated: AppController.setPersonState(root.currentId, "idle") }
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
