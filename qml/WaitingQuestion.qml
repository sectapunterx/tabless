pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// The local relationship exists even when automatic nudges are disabled.
ColumnLayout {
    id: root
    objectName: "te-waiting"
    required property string taskId
    required property string profileId
    property bool offerWhenEmpty: true
    readonly property bool available: !!root.taskId && root.profileId === AppController.activeProfileId
    readonly property var link: root.available ? AppController.waitingOn[root.taskId] : null
    visible: root.available && (root.offerWhenEmpty || !!root.link)
    spacing: Theme.spXs
    function choose() {
        if (!root.available || picker.visible) return;
        const waitingPicker = picker.obtain();
        waitingPicker.owner = root.profileId;
        waitingPicker.target = root.taskId;
        waitingPicker.open_();
    }
    function cancelPick() {
        const waitingPicker = picker.instance;
        if (!waitingPicker) return;
        waitingPicker.owner = "";
        waitingPicker.target = "";
        waitingPicker.close();
    }
    onTaskIdChanged: root.cancelPick()
    onProfileIdChanged: root.cancelPick()
    onAvailableChanged: if (!available) root.cancelPick()

    Flow {
        Layout.fillWidth: true
        spacing: Theme.spSm
        PillButton {
            id: who
            objectName: "te-waiting-who"
            visible: !!root.link
            width: Math.min(implicitWidth, parent.width)
            small: true
            actionHint: who.text
            text: root.link ? I18n.t("waiting.label") + " · " + (root.link.days > 0
                ? I18n.t("waiting.since").arg(root.link.name).arg(root.link.days)
                : root.link.name + " · " + I18n.t("task.due.today")) : ""
            contentItem: Text {
                text: who.text
                textFormat: Text.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                color: who.hovered ? Theme.buttonTextPrimary : Theme.buttonText
            }
            onClicked: if (root.visible && root.link) AppController.openPersonCard(root.link.personId)
        }
        PillButton {
            objectName: "te-waiting-pick"
            small: true
            text: root.link ? I18n.t("waiting.change") : I18n.t("waiting.pick")
            onClicked: root.choose()
        }
        PillButton {
            objectName: "te-waiting-clear"
            small: true
            visible: !!root.link
            text: I18n.t("waiting.clear")
            actionHint: I18n.t("waiting.clearHint")
            onClicked: if (root.visible && root.link) AppController.answerWaitingOn(root.link.personId, root.taskId, root.profileId, root.link.since)
        }
        PillButton {
            objectName: "te-waiting-stop"
            small: true
            visible: !!root.link
            text: I18n.t("waiting.stop")
            actionHint: I18n.t("waiting.stopHint")
            onClicked: if (root.link && root.visible) AppController.clearWaitingOn(root.taskId)
        }
    }
    PopupSlot {
        id: picker
        host: root
        factory: PersonPicker {
            id: waitingPicker
            objectName: "te-waiting-picker"
            property string owner
            property string target
            pickOnly: true
            title: I18n.t("waiting.pickTitle")
            onPersonPicked: personId => {
                if (root.available && owner === root.profileId && target === root.taskId)
                    AppController.setWaitingOn(target, personId);
                root.cancelPick();
            }
            // PersonPicker closes before emitting personPicked, even without
            // motion. Invalidate an abandoned picker after that synchronous turn.
            onClosed: forgetOwner.restart()
            Timer { id: forgetOwner; interval: 0; onTriggered: if (!waitingPicker.visible) root.cancelPick() }
        }
    }
}
