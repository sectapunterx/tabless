import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

// A distinct approval for each status change. A second move, account
// change or workspace switch invalidates the question on screen.
SmallDialog {
    id: root
    objectName: "trackerWriteAsk"
    property var controller: AppController
    property string taskId: ""
    property string key: ""
    property string issueTitle: ""
    property string tracker: ""
    property bool outside: false
    property string from: ""
    property string to: ""
    property string address: ""
    property string issueUrl: ""
    property string account: ""
    function ask(taskId, key, title, tracker, from, to) {
        root.taskId = taskId;
        root.key = key;
        root.issueTitle = title;
        root.tracker = tracker;
        root.from = from;
        root.to = to;
        root.address = root.controller.trackerStatusKey(taskId);
        root.issueUrl = root.controller.externalUrlFor(taskId).toString();
        root.open();
    }
    function _answer(send) {
        if (!root.opened) return;
        const id = root.taskId;
        const address = root.address;
        root.close();
        if (!address || address !== root.controller.trackerStatusKey(id)) return;
        if (send) root.controller.confirmTrackerPush(id, address, root.outside);
        else root.controller.discardTrackerPush(id);
    }
    Connections {
        target: root.controller
        function onActiveProfileChanged() { root.close(); }
    }

    width: Theme.popupWidth(Theme.px(500), Overlay.overlay)
    title: I18n.t("tracker.ask.title").arg(root.tracker)
    eyebrow: [root.account, root.issueUrl].filter(Boolean).join("\n")
    fact: [root.key, root.issueTitle].filter(Boolean).join(" · ")
          + (root.to ? "\n" + [root.from, root.to].filter(Boolean).join(" → ") : "")
    factColor: Theme.textMuted
    onOpened: keepBtn.forceActiveFocus(Qt.TabFocusReason)
    onAccepted: root._answer(false)

    buttons: [
        PillButton {
            id: keepBtn
            objectName: root.outside ? "trackerPushConfirmCancel" : "trackerWriteAskKeep"
            text: I18n.t(root.outside ? "tracker.notMine.keep" : "tracker.ask.keep")
            primary: root.outside
            solid: primary && Style.fills
            onClicked: root._answer(false)
        },
        PillButton {
            objectName: root.outside ? "trackerPushConfirmSend" : "trackerWriteAskSend"
            text: I18n.t(root.outside ? "tracker.confirm.send" : "tracker.ask.send")
            primary: !root.outside
            solid: primary && Style.fills
            enabled: !!root.address
            onClicked: root._answer(true)
        }
    ]
}
