pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import TodoCpp

// Shared by Settings and Workspace actions. The preview is frozen. Approval
// is accepted only if the destination, file option and profiles still match.
SmallDialog {
    id: root
    objectName: "sync-scope"
    property var preview: ({})
    property bool automatic: false
    width: Theme.popupWidth(494, Overlay.overlay)
    title: I18n.t(root.automatic ? "settings.sync.scope.auto" : "settings.sync.scope.title")
    fact: String(root.preview.remote || "") + "\n"
        + I18n.t("settings.sync.scope.names").arg((root.preview.profileNames || []).join(", ")) + "\n\n"
        + I18n.t("settings.sync.scope.body") + " "
        + I18n.t(root.preview.files ? "settings.sync.scope.files" : "settings.sync.scope.noFiles")
        + (root.automatic ? "\n\n" + I18n.t("settings.sync.auto.hint") : "")
    onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
    onClosed: root.preview = ({})
    Connections {
        target: AppController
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
            text: I18n.t(root.automatic ? "settings.sync.scope.enable" : "settings.sync.scope.start")
            primary: true
            onClicked: {
                if (!root.opened || !root.preview.scope) return;
                const scope = root.preview.scope;
                const automatic = root.automatic;
                root.close();
                AppController.approveGitSync(scope, automatic);
            }
        }
    ]
}
