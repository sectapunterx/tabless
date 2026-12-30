pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "PopupStack.js" as PopupStack

QQC.Popup {
    id: root
    objectName: "jira-workflow"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    readonly property bool compact: !QQC.Overlay.overlay || QQC.Overlay.overlay.width < Theme.px(930)
                                    || QQC.Overlay.overlay.height < Theme.px(660)
    width: Theme.popupWidth(Theme.px(root.compact ? 580 : 700), QQC.Overlay.overlay)
    height: Theme.popupHeight(Math.max(Theme.px(226), content.implicitHeight + 2 * padding), QQC.Overlay.overlay)
    padding: root.compact ? Theme.spLg : Theme.inset
    closePolicy: QQC.Popup.NoAutoClose
    QQC.Overlay.onPressed: if (PopupStack.isTopmost(root, QQC.Overlay.overlay)
        && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.dismissTop()
    background: ModalSurface {}
    PopupArrival { popup: root }

    property var controller: AppController
    property string taskId: ""
    property string account: ""
    property string address: ""
    property var form: ({})
    property alias batchActions: extraActions.data
    property bool batchVisible: false
    property var values: ({})
    property var drafts: ({})
    property string error: ""
    property bool sending: false
    property bool awaitingLateReply: false
    property bool stale: false
    readonly property var choices: root.form.choices || []
    readonly property var selected: root.choices[which.currentIndex] || ({})
    readonly property bool dirty: Object.keys(root.drafts).some(k => Object.keys(root.drafts[k]).length > 0)
    readonly property bool canSend: !root.sending && !root.stale && !!root.address && !!root.selected.id && details.complete

    function ask(taskId, address, form) {
        root.taskId = taskId;
        root.address = address;
        root.form = form;
        root.values = ({});
        root.drafts = ({});
        root.sending = false;
        root.awaitingLateReply = false;
        root.stale = false;
        root.error = "";
        which.currentIndex = root.choices.length === 1 ? 0 : -1;
        root.open();
    }
    function edit(next) {
        if (root.sending || root.stale || !root.selected.id) return;
        const kept = Object.assign({}, root.drafts);
        kept["." + root.selected.id] = next;
        root.drafts = kept;
        root.values = next;
        root.error = "";
    }
    function invalidate() {
        if (root.stale) return;
        if (!root.dirty && !root.sending) {
            root.close();
            return;
        }
        // A connection switch retires pending requests. Keep the entered
        // values readable if no answer comes. A successful transition can
        // also change the address immediately before its reply is emitted.
        root.awaitingLateReply = root.sending;
        root.sending = false;
        root.stale = true;
        root.error = I18n.t(root.awaitingLateReply ? "transition.unknown" : "transition.stale");
        discard.close();
        scroll.contentItem.contentY = 0;
        cancel.forceActiveFocus(Qt.TabFocusReason);
    }
    function submit() {
        if (!root.opened || !root.canSend || discard.visible) return;
        if (root.controller.trackerStatusKey(root.taskId) !== root.address) {
            root.invalidate();
            return;
        }
        root.sending = true;
        root.controller.submitJiraTransition(root.taskId, root.address, root.selected.id, root.values);
    }
    function dismissTop() {
        if (!root.opened || discard.visible) return false;
        if (root.dirty || root.sending) discard.open();
        else root.close();
        return true;
    }
    onOpened: {
        scroll.contentItem.contentY = 0;
        if (root.choices.length > 1) which.forceActiveFocus(Qt.TabFocusReason);
        else if (details.focusKey) details.focusProblem();
        else cancel.forceActiveFocus(Qt.TabFocusReason);
    }
    onAboutToHide: discard.close()
    onClosed: {
        root.awaitingLateReply = false;
        root.drafts = ({});
        root.values = ({});
    }
    Connections {
        target: root.controller
        function onActiveProfileChanged() { root.close(); }
        function onJiraTransitionFinished(taskId, address, error) {
            if ((!root.sending && !root.awaitingLateReply) || taskId !== root.taskId || address !== root.address) return;
            root.sending = false;
            root.awaitingLateReply = false;
            root.error = error;
            if (error) scroll.contentItem.contentY = 0;
            discard.close();
            if (!error) root.close();
            else {
                scroll.contentItem.contentY = 0;
                cancel.forceActiveFocus(Qt.TabFocusReason);
            }
        }
    }

    SmallDialog {
        id: discard
        objectName: "jira-workflow-discard"
        title: I18n.t(root.sending ? "transition.leave" : "transition.discard")
        fact: root.sending ? I18n.t("transition.sent") : String(root.form.issue || root.form.title || "")
        onOpened: stay.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: discard.close()
        buttons: [
            PillButton { id: stay; text: I18n.t("common.cancel"); onClicked: discard.close() },
            PillButton {
                objectName: "jira-workflow-leave"
                text: I18n.t(root.sending ? "review.close" : "editor.dirty.discard")
                danger: !root.sending
                onClicked: if (discard.opened) { discard.close(); root.close(); }
            }
        ]
    }
    component Caption: Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    contentItem: ColumnLayout {
        id: content
        spacing: root.compact ? Theme.spSm : Theme.spMd
        Keys.onShortcutOverride: event => { if (event.key === Qt.Key_Escape) event.accepted = true; }
        Keys.onEscapePressed: event => { if (!event.isAutoRepeat) root.dismissTop(); }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            TicketSource { provider: "jira" }
            Caption {
                Layout.minimumWidth: 0
                text: [root.form.issue, root.form.title].filter(Boolean).join(" · ")
                font.weight: Theme.fwHeading
                font.pixelSize: root.compact ? Theme.fsMd : Theme.fsLg
                color: Theme.text
                maximumLineCount: 2
                elide: Text.ElideRight
                HoverHandler { id: titleHover }
                QQC.ToolTip.visible: titleHover.hovered && truncated
                QQC.ToolTip.text: text
            }
        }
        Caption {
            objectName: "jira-workflow-source"
            Layout.minimumWidth: 0
            visible: text.length > 0
            text: [root.account, root.form.url].filter(Boolean).join(" · ")
            maximumLineCount: 1
            elide: Text.ElideMiddle
            wrapMode: Text.NoWrap
            HoverHandler { id: addressHover }
            QQC.ToolTip.visible: addressHover.hovered && truncated
            QQC.ToolTip.text: text
        }
        QQC.ScrollView {
            id: scroll
            objectName: "jira-workflow-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: sheet.implicitHeight + 2 * Theme.spSm
            contentHeight: sheet.implicitHeight + 2 * Theme.spSm
            contentWidth: availableWidth
            clip: true
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            ColumnLayout {
                id: sheet
                y: Theme.spSm
                x: Theme.spSm
                width: Math.max(1, scroll.availableWidth - 2 * Theme.spSm)
                spacing: root.compact ? Theme.spSm : Theme.spMd
                Caption {
                    objectName: "jira-workflow-error"
                    visible: !!root.error
                    text: root.error
                    color: Theme.warning
                }
                AppComboBox {
                    id: which
                    objectName: "jira-workflow-transition"
                    Layout.fillWidth: true
                    Accessible.name: I18n.t("transition.choose")
                    visible: !root.stale && root.choices.length > 1
                    enabled: !root.sending && !root.stale
                    model: root.choices.map(c => {
                        const words = [c.label];
                        if (c.status && c.status !== c.label) words.push(c.status);
                        if (root.choices.some(other => other.id !== c.id && other.label === c.label && other.status === c.status))
                            words.unshift(c.id);
                        return words.join(" · ");
                    })
                    displayText: currentIndex < 0 ? I18n.t("transition.choose") : currentText
                    onActivated: {
                        root.values = root.drafts["." + root.selected.id] || {};
                        root.error = "";
                        Qt.callLater(details.reveal);
                    }
                }
                Caption {
                    visible: !root.stale && (!!root.selected.id || !root.choices.length)
                    text: !root.choices.length ? I18n.t("transition.missing")
                        : [root.form.from, root.selected.status].filter(Boolean).join(" → ")
                          + (!which.visible && root.selected.label && root.selected.label !== root.selected.status
                             ? " · " + root.selected.label : "")
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                    color: !root.choices.length ? Theme.warning : Theme.text
                }
                SelectableText {
                    objectName: "jira-workflow-unsent"
                    visible: root.stale
                    Layout.fillWidth: true
                    textFormat: TextEdit.PlainText
                    text: root.stale ? root.choices.map(c => {
                        const fields = details.summaryFor(c.fields || [], root.drafts["." + c.id] || {});
                        return fields ? c.label + "\n" + fields : "";
                    }).filter(Boolean).join("\n\n") : ""
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                TrackerFormFields {
                    id: details
                    objectName: "jira-workflow-fields"
                    Layout.fillWidth: true
                    scroller: scroll
                    controller: root.controller
                    visible: !root.stale && (fields.length > 0 || unknownKeys.length > 0)
                    enabled: !root.sending && !root.stale
                    fields: root.selected.fields || []
                    taskId: root.taskId
                    address: root.address
                    issue: String(root.form.issue || "")
                    values: root.values
                    server: !!root.form.server
                    onEdited: next => root.edit(next)
                }
            }
        }
        Caption {
            visible: !root.stale && (root.sending || !!details.feedback)
            text: root.sending ? I18n.t("ticketForm.wait") : details.feedback
            readonly property bool canFocus: !root.sending && !root.stale && !!details.focusKey
            color: canFocus ? Theme.link : Theme.textMuted
            font.underline: jump.hovered || jump.keyboardFocused
            ClickArea {
                id: jump
                objectName: "jira-workflow-focus-problem"
                enabled: parent.canFocus
                label: parent.text
                tip: label
                onActivated: details.focusProblem()
            }
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        ColumnLayout {
            id: extraActions
            Layout.fillWidth: true
            visible: root.batchVisible
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PillButton {
                id: cancel
                objectName: "jira-workflow-cancel"
                text: I18n.t(root.sending || root.stale ? "review.close" : "common.cancel")
                onClicked: root.dismissTop()
            }
            PillButton {
                text: I18n.t("transition.submit")
                objectName: "jira-workflow-send"
                visible: !root.stale
                enabled: root.canSend
                primary: true
                onClicked: root.submit()
            }
        }
    }
}
