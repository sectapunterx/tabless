import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// The one small-dialog template (X-Dlg-Small): a question as the title, one
// line of fact under it, labelled fields, the buttons on the right. Enter is
// the main button (the dialog's `accepted`), Esc cancels.
//
//   SmallDialog {
//       title: I18n.t(...); fact: I18n.t(...)
//       DialogField { ... }
//       buttons: [ PillButton {...}, PillButton {...} ]
//   }
Popup {
    PopupArrival { popup: root }
    id: root
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 0
    margins: Theme.spSm
    width: Theme.popupWidth(428, Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    onAboutToShow: message.contentY = 0
    anchors.centerIn: Overlay.overlay
    Overlay.modal: ModalScrim {}

    // A dim line above the title naming what happened ("Хранилище ключей
    // ОС недоступно", X/N-Err-Storage); none by default.
    property string eyebrow: ""
    property string title: ""
    property string fact: ""
    // The fact is dim; a fact that names the thing acted on (a ticket's key
    // and title) is a step brighter (N-Dlg-Conflict).
    property color factColor: Theme.textDim
    default property alias fields: fieldCol.data
    property alias buttons: btnRow.data
    signal accepted()

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        // A pasted description or a long server URL must never displace
        // Cancel or Confirm. Keep fields and actions outside the scroller.
        Keys.onPressed: event => {
            if (message.contentHeight <= message.height || event.modifiers !== Qt.NoModifier) return;
            if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown) return;
            const y = message.contentY + (event.key === Qt.Key_PageDown ? 1 : -1) * message.height * 0.9;
            message.contentY = Math.max(0, Math.min(message.contentHeight - message.height, y));
            event.accepted = true;
        }
        Flickable {
            id: message
            objectName: "small-dialog-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: messageContent.implicitHeight
            contentWidth: width
            contentHeight: messageContent.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ThinScrollBar {}
            ColumnLayout {
                id: messageContent
                width: message.width
                spacing: 0
                Text {
                    objectName: "small-dialog-eyebrow"
                    visible: root.eyebrow.length > 0
                    Layout.topMargin: Theme.inset
                    Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.eyebrow
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    wrapMode: Text.Wrap
                }
                Text {
                    objectName: "small-dialog-title"
                    Layout.topMargin: root.eyebrow.length > 0 ? Theme.spMd : Theme.inset
                    Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root.title
                    color: Theme.text
                    font.family: Theme.fontDisplay
                    font.pixelSize: Theme.fsLg
                    font.weight: Theme.fwHeading
                    wrapMode: Text.Wrap
                }
                SelectableText {
                    objectName: "small-dialog-fact"
                    visible: root.fact.length > 0
                    Layout.topMargin: Theme.spXs
                    Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                    Layout.fillWidth: true
                    textFormat: TextEdit.PlainText
                    text: root.fact
                    color: root.factColor
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    wrapMode: TextEdit.Wrap
                }
            }
        }
        ColumnLayout {
            id: fieldCol
            // No fields: the buttons follow the fact straight away.
            visible: fieldCol.children.length > 0
            Layout.topMargin: Theme.spXl
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spLg
        }
        RowLayout {
            // X-Dlg-Small: the buttons 16px under the last field or the fact.
            Layout.topMargin: Theme.sp2xl
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spMd
            Item { Layout.fillWidth: true }
            RowLayout {
                id: btnRow
                spacing: Theme.spMd
            }
        }
    }
}
