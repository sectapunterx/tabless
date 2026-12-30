pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "WhatsNew.js" as WhatsNew

// Show the current tour after a major or minor upgrade, or from Settings.
// A fresh profile starts directly with onboarding.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "whats-new"
    modal: true
    focus: true
    padding: 0
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    readonly property bool roomy: !!Overlay.overlay && Overlay.overlay.width >= Theme.px(1280)
        && Overlay.overlay.height >= Theme.px(780)
    property bool afterUpdate: false
    width: Theme.popupWidth(Theme.px(root.roomy ? 650 : 535), Overlay.overlay)
    // Scroll the text between the title and the action, even in a short window.
    height: Theme.popupHeight(Math.min(implicitHeight, Theme.px(root.roomy ? 760 : 610)), Overlay.overlay)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    Overlay.modal: ModalScrim {}
    background: ModalSurface {}

    readonly property var notes: WhatsNew.forVersion(AppController.appVersion)
    readonly property bool available: root.notes !== null
    readonly property string lang: I18n.lang === "ru" ? "ru" : "en"

    // At start: once after an update to a new release line (the controller
    // knows the line this data last ran with). A fresh install never sees it.
    function showIfUpdated() {
        if (!AppController.whatsNewDue) return false;
        AppController.ackWhatsNew();
        if (!root.available) return false;
        root.afterUpdate = true;
        root.open();
        return true;
    }
    function showNow() {
        if (!root.available) return false;
        root.afterUpdate = false;
        AppController.ackWhatsNew();
        root.open();
        return true;
    }
    onOpened: {
        notesFlick.contentY = 0;
        okBtn.forceActiveFocus(Qt.TabFocusReason);
    }

    contentItem: ColumnLayout {
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            spacing: Theme.spLg
            Text {
                objectName: "whats-new-title"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t("whatsnew.title").arg(AppController.appVersion)
                color: Theme.text
                font.family: Theme.fontUi
                // N/X-Ntf-OS: a 15px/600 heading over 13px body (R4-020).
                font.pixelSize: Theme.px(15)
                font.weight: Theme.fwHeading
                wrapMode: Text.Wrap
                Accessible.role: Accessible.Heading
            }
            Text {
                objectName: "whats-new-released"
                visible: text.length > 0
                textFormat: Text.PlainText
                text: I18n.fmtDateTime(AppController.currentReleasedAt, "dayMonthYear")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.features: Theme.tabularNums
            }
        }
        Text {
            visible: root.afterUpdate
            Layout.fillWidth: true
            Layout.topMargin: Theme.spXs
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.bottomMargin: Theme.spSm
            textFormat: Text.PlainText
            text: I18n.t("whatsnew.sub")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        Flickable {
            id: notesFlick
            objectName: "whats-new-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: notesCol.implicitHeight
            Layout.minimumHeight: 0
            contentWidth: width
            contentHeight: notesCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ThinScrollBar {}
            ColumnLayout {
                id: notesCol
                width: notesFlick.width
                spacing: 0
            Repeater {
                model: root.notes ? root.notes.sections : []
                delegate: ColumnLayout {
                    id: sec
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
                    spacing: Theme.sp2xs
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spMd
                        Layout.bottomMargin: Theme.spMd
                        implicitHeight: 1
                        color: Theme.border
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        text: sec.modelData.title[root.lang]
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                        Accessible.role: Accessible.Heading
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: sec.modelData.body[root.lang]
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        lineHeight: 1.2
                        wrapMode: Text.Wrap
                    }
                }
            }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.spLg
            Layout.bottomMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Item { Layout.fillWidth: true }
            PillButton {
                id: okBtn
                objectName: "whats-new-ok"
                text: I18n.t("whatsnew.ok")
                primary: true
                // Filled in bold, outlined in quiet (a-28, N-Ntf-OS).
                solid: Style.fills
                Keys.onPressed: event => {
                    if (event.modifiers !== Qt.NoModifier) return;
                    let y = notesFlick.contentY;
                    const bottom = Math.max(0, notesFlick.contentHeight - notesFlick.height);
                    if (event.key === Qt.Key_PageDown) y += notesFlick.height * 0.9;
                    else if (event.key === Qt.Key_PageUp) y -= notesFlick.height * 0.9;
                    else if (event.key === Qt.Key_Down) y += Theme.px(36);
                    else if (event.key === Qt.Key_Up) y -= Theme.px(36);
                    else if (event.key === Qt.Key_End) y = bottom;
                    else if (event.key === Qt.Key_Home) y = 0;
                    else return;
                    notesFlick.contentY = Math.min(bottom, Math.max(0, y));
                    event.accepted = true;
                }
                Keys.onReturnPressed: root.close()
                Keys.onEnterPressed: root.close()
                onClicked: root.close()
            }
        }
    }
}
