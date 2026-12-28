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
    readonly property var link: AppController.waitingOn[root.taskId]
    visible: root.available && (root.offerWhenEmpty || !!root.link)
    spacing: Theme.spXs
    function choose() {
        if (!root.available || waitingPicker.visible) return;
        waitingPicker.owner = root.profileId;
        waitingPicker.target = root.taskId;
        waitingPicker.open_();
    }

    Flow {
        Layout.fillWidth: true
        spacing: Theme.spSm
        PillButton {
            objectName: "te-waiting-who"
            visible: !!root.link
            text: root.link ? I18n.t("waiting.label") + " · " + I18n.t("waiting.since").arg(root.link.name).arg(root.link.days) : ""
            onClicked: if (root.link) AppController.openPersonCard(root.link.personId)
        }
        PillButton {
            objectName: "te-waiting-pick"
            text: root.link ? I18n.t("waiting.change") : I18n.t("waiting.pick")
            onClicked: root.choose()
        }
        PillButton {
            objectName: "te-waiting-clear"
            visible: !!root.link
            text: I18n.t("waiting.clear")
            onClicked: if (root.link) AppController.answerWaitingOn(root.link.personId, root.taskId, root.profileId, root.link.since)
        }
        PillButton {
            visible: !!root.link
            text: I18n.t("waiting.stop")
            onClicked: if (root.link && root.visible) AppController.clearWaitingOn(root.taskId)
        }
    }
    PersonPicker {
        id: waitingPicker
        objectName: "te-waiting-picker"
        property string owner
        property string target
        pickOnly: true
        title: I18n.t("waiting.pickTitle")
        onPersonPicked: personId => {
            if (root.available && owner === root.profileId && target === root.taskId) AppController.setWaitingOn(target, personId);
        }
    }
}
