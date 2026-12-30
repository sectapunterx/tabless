pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// Shared by Settings and Workspace actions. The preview is frozen. Approval
// is accepted only if the destination, file option and profiles still match.
SmallDialog {
    id: root
    objectName: "sync-scope"
    property var preview: ({})
    property bool automatic: false
    preferredWidth: Theme.px(564)
    title: I18n.t(root.automatic ? "settings.sync.scope.auto" : "settings.sync.scope.title")
    factColor: Theme.textMuted
    fact: String(root.preview.remote || "") + "\n"
          + I18n.t("settings.sync.scope.names").arg((root.preview.profileNames || []).join(", ")) + "\n"
          + I18n.t(root.preview.files ? "settings.sync.scope.files" : "settings.sync.scope.noFiles")

    Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("settings.sync.scope.body")
        color: Theme.text
        font.pixelSize: Theme.fsMd
        wrapMode: Text.Wrap
    }
    Text {
        visible: root.automatic
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: I18n.t("settings.sync.auto.hint")
        color: Theme.textMuted
        font.pixelSize: Theme.fsSm
        wrapMode: Text.Wrap
    }
    onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
    onClosed: root.preview = ({})
    // A rename need not change the underlying profile identity, but the
    // names in the consent text must still be the ones the user will send.
    function stillCurrent() {
        if (!root.opened || !root.preview.scope) return false;
        const status = AppController.gitSyncStatus();
        if (status.needsReview && !status.syncing && root.preview.scope === status.scope
                && root.preview.remote === status.remote && !!root.preview.files === !!status.files
                && JSON.stringify(root.preview.profileNames) === JSON.stringify(status.profileNames))
            return true;
        root.close();
        AppController.showToast(I18n.t("settings.sync.scopeChanged"));
        return false;
    }
    Connections {
        target: AppController
        function onGitSyncChanged() { root.stillCurrent(); }
        function onProfilesChanged() { root.stillCurrent(); }
        function onGitSyncReviewRequested(preview, automatic) {
            if (root.visible) return;
            root.preview = preview;
            root.automatic = automatic;
            root.open();
        }
    }
    buttons: [
        PillButton {
            id: cancel
            objectName: "sync-scope-cancel"
            text: I18n.t("common.cancel")
            onClicked: root.close()
        },
        PillButton {
            objectName: "sync-scope-accept"
            enabled: !!root.preview.scope
            text: I18n.t(root.automatic ? "settings.sync.scope.enable" : "settings.sync.scope.start")
            primary: true
            onClicked: {
                if (!root.stillCurrent()) return;
                const scope = root.preview.scope;
                const automatic = root.automatic;
                root.close();
                AppController.approveGitSync(scope, automatic);
            }
        }
    ]
}
