pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

// The file picker and selection belong to the editor that started the copy.
// Escape cancels insertion while a worker finishes staging the original.
QQC.Dialog {
    id: root
    objectName: "attachment-import"
    property string ticket: ""
    property string owner: ""
    property var deliver: null
    readonly property bool pending: ticket.length > 0

    function read(urls, intoText, asLog, callback) {
        if (root.pending) return 0;
        if (!AppController.deferAttachmentImport(urls)) {
            const files = AppController.importAttachments(urls, intoText, asLog);
            if (files.length > 0 && callback(files) === false) {
                AppController.showToast(I18n.t("att.import.changed"));
                return 0;
            }
            return files.length;
        }
        root.owner = AppController.activeProfileId;
        root.ticket = AppController.requestAttachmentImport(urls, intoText, asLog);
        if (!root.pending) return 0;
        root.deliver = callback;
        root.open();
        return urls.length;
    }
    function clearRequest() {
        root.ticket = "";
        root.owner = "";
        root.deliver = null;
    }
    function receive(request: string, files: var): void {
        if (request !== root.ticket) return;
        const owner = root.owner;
        const callback = root.deliver;
        root.clearRequest();
        root.close();
        if (callback && files.length > 0 && (owner !== AppController.activeProfileId || callback(files) === false))
            AppController.showToast(I18n.t("att.import.changed"));
    }
    Connections {
        target: AppController
        enabled: root.pending
        function onActiveProfileChanged() {
            if (root.owner === AppController.activeProfileId) return;
            root.close();
            AppController.showToast(I18n.t("att.import.changed"));
        }
        function onAttachmentImportReady(request, files) { root.receive(request, files); }
    }

    title: I18n.t("att.import.preparing")
    modal: true
    focus: true
    parent: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    anchors.centerIn: parent
    width: Theme.popupWidth(Theme.px(360), QQC.Overlay.overlay)
    padding: Theme.inset
    closePolicy: QQC.Popup.CloseOnEscape
    onAboutToHide: root.clearRequest()
    background: ModalSurface {}
    contentItem: QQC.ProgressBar {
        indeterminate: root.visible
    }
    footer: DialogFooter {
        PillButton {
            text: I18n.t("common.cancel")
            onClicked: root.reject()
        }
    }
}
