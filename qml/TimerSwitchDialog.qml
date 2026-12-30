pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import TodoCpp

// The active timer can belong to another profile. The confirmation applies
// to one specific run and a destination in the currently selected profile.
SmallDialog {
    id: root
    parent: Overlay.overlay
    property string owner: ""
    property var current: ({})
    property var next: ({})
    signal changed()
    property bool stale: false

    function start(id, allowPause) {
        if (!id || root.visible) return;
        const task = AppController.taskById(id);
        if (!task.id || task.archived) return;
        const running = AppController.runningTimer();
        const profile = AppController.activeProfileId;
        if (!running.id) {
            AppController.startTaskTimer(task.id);
            root.changed();
        } else if (running.id === task.id && running.profileId === profile) {
            if (allowPause) {
                AppController.stopTaskTimer(task.id, profile);
                root.changed();
            }
        } else {
            root.owner = profile;
            root.current = running;
            root.next = task;
            root.stale = false;
            root.open();
        }
    }
    function confirm() {
        if (!root.opened || root.owner !== AppController.activeProfileId || root.stale) return;
        const running = AppController.runningTimer();
        const task = AppController.taskById(next.id);
        if (running.id !== current.id || running.profileId !== current.profileId
                || Number(running.startedAt) !== Number(current.startedAt)
                || !task.id || task.archived || task.title !== next.title || task.status !== next.status) {
            root.stale = true;
            cancelBtn.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        root.close();
        AppController.startTaskTimer(task.id);
        root.changed();
    }
    readonly property Connections ownerGuard: Connections {
        target: AppController
        function onActiveProfileChanged() { root.close(); }
    }
    title: I18n.t("today.switchTimer")
    fact: root.stale ? I18n.t("today.timerChanged") : I18n.t("today.switchFact")
        .arg((AppController.profileById(current.profileId || "").name || current.profileId || "")
             + " · " + (current.title || current.id || ""))
        .arg((AppController.profileById(owner).name || owner) + " · " + (next.title || next.id || ""))
    onOpened: switchBtn.forceActiveFocus(Qt.TabFocusReason)
    buttons: [
        PillButton { id: cancelBtn; text: I18n.t("common.cancel"); onClicked: root.close() },
        PillButton {
            id: switchBtn
            objectName: "today-switch-confirm"
            primary: true
            visible: !root.stale
            text: I18n.t("today.switchConfirm")
            onClicked: root.confirm()
        }
    ]
}
