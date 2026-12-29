pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Shared by attachments and the external-open action in the log viewer.
QQC.Dialog {
    PopupArrival { popup: confirm }
    id: confirm
    objectName: "att-open-confirm"
    focus: true
    onOpened: safeCancel.forceActiveFocus(Qt.TabFocusReason)
    property string attId: ""
    property string attName: ""
    function ask(id, name) {
        confirm.attId = id;
        confirm.attName = name;
        confirm.open();
    }
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    parent: QQC.Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(460, (parent ? parent.width : 460) - 2 * Theme.sp3xl)
    padding: Theme.inset
    title: I18n.t("att.confirm.title")
    background: ModalSurface {}
    contentItem: ColumnLayout {
        spacing: Theme.spMd
        Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("att.confirm.body")
            color: Theme.textMuted
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        Text {
            Layout.fillWidth: true
            text: confirm.attName
            textFormat: Text.PlainText
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsMd
            wrapMode: Text.WrapAnywhere
        }
    }
    footer: RowLayout {
        spacing: Theme.spMd
        Item { Layout.fillWidth: true }
        PillButton {
            text: I18n.t("common.cancel")
            id: safeCancel
            onClicked: confirm.close()
        }
        PillButton {
            objectName: "att-open-confirm-open"
            text: I18n.t("att.confirm.open")
            danger: true
            onClicked: {
                confirm.close();
                AppController.openAttachment(confirm.attId, true, true);
            }
        }
        Item { Layout.preferredWidth: Theme.spMd }
    }
}
