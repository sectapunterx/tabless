import QtQuick
import TodoCpp

// File operations always resolve the local store id, never a path from Markdown.
AppMenu {
    id: menu
    objectName: "attachment-menu"
    required property string attachmentId
    required property string fileName
    property bool removable: false
    property bool external: false
    property string localPath: ""
    signal openRequested()
    signal removeRequested()
    onAboutToShow: menu.localPath = AppController.attachmentPath(menu.attachmentId)

    AppMenuItem {
        objectName: "attachment-menu-open"
        text: I18n.t(menu.external ? "viewer.openOutside" : "att.confirm.open")
        enabled: menu.localPath.length > 0
        onTriggered: {
            if (menu.external) AppController.openAttachmentExternally(menu.attachmentId);
            else menu.openRequested();
        }
    }
    AppMenuItem {
        objectName: "attachment-menu-reveal"
        text: I18n.t(Qt.platform.os === "windows" ? "att.explorer" : Qt.platform.os === "osx" ? "att.finder" : "att.chip.reveal")
        keyText: menu.external ? "" : AppController.keyText("Shift+Enter")
        enabled: menu.localPath.length > 0
        onTriggered: AppController.revealAttachment(menu.attachmentId)
    }
    AppMenuSeparator {}
    AppMenuItem {
        objectName: "attachment-menu-name"
        text: I18n.t("att.copyName")
        enabled: menu.fileName.length > 0
        onTriggered: {
            AppController.copyToClipboard(menu.fileName);
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "attachment-menu-path"
        text: I18n.t("att.copyPath")
        enabled: menu.localPath.length > 0
        onTriggered: {
            AppController.copyToClipboard(menu.localPath);
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuSeparator { visible: menu.removable; height: visible ? implicitHeight : 0 }
    AppMenuItem {
        objectName: "attachment-menu-remove"
        text: I18n.t("att.detach")
        visible: menu.removable
        height: visible ? implicitHeight : 0
        danger: true
        onTriggered: menu.removeRequested()
    }
}
