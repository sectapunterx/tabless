// "Удалить профиль «…»?" (DG-151, sheet X/N-Dlg-Small): how many tasks and
// notes go, that a snapshot stays in the Time Machine, and the profile's
// name typed to confirm. A whole profile is too big for one click; Ctrl Z
// still brings it back after.
import QtQuick
import TodoCpp

SmallDialog {
    id: root
    objectName: "profile-delete-dialog"

    property string profileId: ""
    property string profileName: ""
    property string ownerId: ""
    property string createdAt: ""
    property int taskCount: 0
    property int noteCount: 0
    property int pageCount: 0
    property int contactCount: 0
    readonly property bool confirmed: root.profileName.trim().length > 0
                                      && confirmField.text.trim() === root.profileName.trim()

    preferredWidth: Theme.px(510)
    factColor: Theme.textMuted
    title: I18n.t("profile.delete.title").arg(root.profileName)
    fact: {
        const extra = [];
        if (pageCount) extra.push(I18n.count(pageCount, "profileImport.docs"));
        if (contactCount) extra.push(I18n.count(contactCount, "profileImport.people"));
        const counts = [];
        if (taskCount || (!noteCount && !extra.length)) counts.push(I18n.count(taskCount, "profile.delete.tasks"));
        if (noteCount) counts.push(I18n.count(noteCount, "profile.delete.notes"));
        counts.push(...extra);
        return I18n.t("profile.delete.fact").arg(counts.join(" · "));
    }

    function openFor(id) {
        const p = (AppController.profiles || []).find(x => x.id === id);
        if (!p) return;
        root.profileId = p.id;
        root.ownerId = AppController.activeProfileId;
        root.createdAt = String(p.createdAt || "");
        root.profileName = p.name || "";
        root.taskCount = p.tasks || 0;
        root.noteCount = p.notes || 0;
        root.pageCount = p.docs || 0;
        root.contactCount = p.people || 0;
        confirmField.text = "";
        open();
        confirmField.focusField();
    }

    function submit() {
        if (!root.opened || !root.confirmed) return;
        const all = AppController.profiles;
        const p = all.find((item) => item.id === root.profileId);
        if (all.length < 2 || !p || root.ownerId !== AppController.activeProfileId
                || p.name !== root.profileName || String(p.createdAt || "") !== root.createdAt
                || p.tasks !== root.taskCount || p.notes !== root.noteCount
                || p.docs !== root.pageCount || p.people !== root.contactCount) {
            root.close();
            AppController.showToast(I18n.t("profile.err.changed"));
            return;
        }
        root.close();
        AppController.deleteProfile(root.profileId);
    }
    onAccepted: root.submit()

    DialogField {
        id: confirmField
        fieldName: "profile-delete-confirm"
        label: I18n.t("profile.delete.confirm")
        placeholderText: root.profileName
        onAccepted: root.submit()
    }

    buttons: [
        PillButton {
            objectName: "profile-delete-cancel"
            text: I18n.t("common.cancel")
            onClicked: root.close()
        },
        PillButton {
            objectName: "profile-delete-ok"
            danger: true
            enabled: root.confirmed
            text: I18n.t("profile.delete.ok")
            onClicked: root.submit()
        }
    ]
}
