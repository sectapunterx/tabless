import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

// The preflight checks status and filter membership. A locally cached
// assignee may have changed and is not part of that response.
SmallDialog {
    id: root
    objectName: "trackerPushConfirm"
    property string taskId: ""
    property string key: ""
    property string issueTitle: ""
    property string tracker: ""
    property string remoteStatus: ""
    property string target: ""
    property string issueUrl: ""
    property string account: ""
    property string address: ""

    function ask(taskId, key, title, tracker, remoteStatus, target) {
        root.taskId = taskId;
        root.address = AppController.trackerStatusKey(taskId);
        root.key = key;
        root.issueTitle = title;
        root.tracker = tracker;
        root.remoteStatus = remoteStatus;
        root.target = target;
        root.issueUrl = AppController.externalUrlFor(taskId).toString();
        root.open();
    }

    width: Theme.popupWidth(428, Overlay.overlay)
    title: I18n.t("tracker.notMine.outside").arg(root.tracker)
    eyebrow: [root.account, root.issueUrl].filter(Boolean).join("\n")
    fact: I18n.t("tracker.notMine.body").arg(root.key).arg(root.tracker) + "\n"
          + (root.issueTitle ? root.issueTitle + "\n" : "") + root.remoteStatus + " → " + root.target
    Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
    }
    onOpened: keepBtn.forceActiveFocus(Qt.TabFocusReason)
    onAccepted: root.close()

    buttons: [
        PillButton {
            id: keepBtn
            objectName: "trackerPushConfirmCancel"
            text: I18n.t("tracker.notMine.keep")
            primary: true
            solid: Style.fills
            Keys.onReturnPressed: root.close()
            Keys.onEnterPressed: root.close()
            onClicked: root.close()
        },
        PillButton {
            objectName: "trackerPushConfirmSend"
            text: I18n.t("tracker.confirm.send")
            onClicked: {
                if (!root.opened) return;
                root.close();
                AppController.confirmTrackerPush(root.taskId, root.address, true);
            }
        }
    ]
}
