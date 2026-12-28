import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import TodoCpp

// A distinct approval for each status change. A second move, account
// change or workspace switch invalidates the question on screen.
SmallDialog {
    id: root
    objectName: "trackerWriteAsk"
    property string taskId: ""
    property string key: ""
    property string issueTitle: ""
    property string tracker: ""
    property string providerId: ""
    property string from: ""
    property string to: ""
    property string address: ""
    property string issueUrl: ""
    property string account: ""
    function ask(taskId, key, title, tracker, providerId, from, to) {
        root.taskId = taskId;
        root.key = key;
        root.issueTitle = title;
        root.tracker = tracker;
        root.providerId = providerId;
        root.from = from;
        root.to = to;
        root.address = AppController.trackerStatusKey(taskId);
        root.issueUrl = AppController.externalUrlFor(taskId).toString();
        root.open();
    }
    function _answer(send) {
        if (!root.opened) return;
        const id = root.taskId;
        root.close();
        if (send) AppController.confirmTrackerPush(id, root.address, false);
        else if (root.address === AppController.trackerStatusKey(id)) AppController.discardTrackerPush(id);
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
    }

    width: Theme.popupWidth(428, Overlay.overlay)
    title: I18n.t("tracker.ask.title").arg(root.tracker)
    eyebrow: [root.account, root.issueUrl].filter(Boolean).join("\n")
    fact: root.key + " · " + root.issueTitle
    factColor: Theme.textMuted
    onOpened: keepBtn.forceActiveFocus(Qt.TabFocusReason)
    onAccepted: root._answer(false)

    Text {
        objectName: "trackerWriteAskMove"
        Layout.fillWidth: true
        visible: root.to.length > 0
        textFormat: Text.PlainText
        text: (root.from.length > 0 ? root.from + " → " : "") + root.to
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        elide: Text.ElideRight
    }
    buttons: [
        PillButton {
            id: keepBtn
            objectName: "trackerWriteAskKeep"
            text: I18n.t("tracker.ask.keep")
            onClicked: root._answer(false)
        },
        PillButton {
            id: sendBtn
            objectName: "trackerWriteAskSend"
            text: I18n.t("tracker.ask.send")
            primary: true
            solid: Style.fills
            Keys.onReturnPressed: root._answer(true)
            Keys.onEnterPressed: root._answer(true)
            onClicked: root._answer(true)
        }
    ]
}
