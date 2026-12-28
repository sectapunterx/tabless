pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Quiet one-line prompt shown when stopping a timer while
// devTools.contextBreadcrumb is enabled (OFF by default in Settings).
QQC.Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "context-breadcrumb-popup"
    modal: true
    QQC.Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    parent: QQC.Overlay.overlay
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(480), QQC.Overlay.overlay)
    padding: Theme.inset
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutside

    property string taskId: ""

    function promptFor(id) {
        root.taskId = id || "";
        const cur = AppController.contextBreadcrumb(root.taskId);
        field.text = cur && cur.note ? String(cur.note) : "";
        root.open();
        Qt.callLater(function () {
            field.forceActiveFocus();
            field.selectAll();
        });
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spMd
        Text {
            textFormat: Text.PlainText
            text: I18n.t("breadcrumb.prompt.title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
        }
        Text {
            textFormat: Text.PlainText
            text: I18n.t("breadcrumb.prompt.hint")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
            Layout.fillWidth: true
        }
        DesktopField {
            id: field
            objectName: "context-breadcrumb-input"
            Layout.fillWidth: true
            placeholderText: I18n.t("breadcrumb.prompt.placeholder")
            color: Theme.text
            placeholderTextColor: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            padding: Theme.spMd
            background: Rectangle {
                radius: Theme.radiusMd
                color: Theme.panel2
                border.color: field.activeFocus ? Theme.accent : Theme.border
                border.width: 1
            }
            onAccepted: {
                AppController.saveContextBreadcrumb(root.taskId, field.text);
                root.close();
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PillButton {
                text: I18n.t("common.cancel")
                onClicked: root.close()
            }
            PillButton {
                primary: true
                text: I18n.t("common.save")
                onClicked: {
                    AppController.saveContextBreadcrumb(root.taskId, field.text);
                    root.close();
                }
            }
        }
    }
}
