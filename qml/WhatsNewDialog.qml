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
    signal actionRequested(string command)
    property string pendingCommand: ""
    function visit(command) {
        if (!root.opened || root.pendingCommand
                || !["view.board", "view.today", "reviews.open", "settings:appearance", "view.week"].includes(command)) return;
        root.pendingCommand = command;
        root.close();
    }
    onClosed: {
        const command = root.pendingCommand;
        root.pendingCommand = "";
        if (command) Qt.callLater(() => root.actionRequested(command));
    }
    width: Theme.popupWidth(Theme.px(root.roomy ? 710 : 622), Overlay.overlay)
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
                font.family: Theme.fontDisplay
                font.pixelSize: root.width < Theme.px(540) ? Theme.fsXl : Theme.fs2xl
                font.weight: Theme.fwHeading
                wrapMode: Text.Wrap
                Accessible.role: Accessible.Heading
            }
            Text {
                objectName: "whats-new-released"
                visible: text.length > 0 && root.width >= Theme.px(454)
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
            ScrollBar.vertical: ThinScrollBar { cue: true }
            ColumnLayout {
                id: notesCol
                width: notesFlick.width
                spacing: Theme.spXs
                Repeater {
                    model: root.notes ? root.notes.sections : []
                    delegate: Rectangle {
                        id: sec
                        required property var modelData
                        required property int index
                        objectName: "whats-new-section-" + sec.modelData.command
                        Layout.fillWidth: true
                        Layout.leftMargin: Theme.inset
                        Layout.rightMargin: Theme.inset
                        Layout.topMargin: !sec.index ? Theme.spLg : 0
                        Layout.bottomMargin: sec.index === root.notes.sections.length - 1 ? Theme.spXs : 0
                        implicitHeight: changeLine.implicitHeight + 2 * Theme.spLg
                        radius: Theme.radiusLg
                        color: go.hovered ? Theme.surfaceCardHover : !sec.index && Style.fills ? Theme.workFill : "transparent"
                        border.width: !sec.index && Style.fills ? 1 : 0
                        border.color: Theme.workEdge
                        RowLayout {
                            id: changeLine
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: Theme.spLg
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.spMd
                            Icon {
                                visible: sec.width >= Theme.px(370)
                                name: sec.modelData.icon
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: Theme.sp2xs
                                size: Theme.fsLg
                                color: sec.index ? Theme.textMuted : Theme.accent
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: Theme.spXs
                                Text {
                                    id: changeTitle
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    text: sec.modelData.title[root.lang]
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsLg
                                    font.weight: Theme.fwHeading
                                    Accessible.role: Accessible.Heading
                                }
                                Text {
                                    id: changeBody
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: sec.modelData.body[root.lang]
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    lineHeight: 1.18
                                    wrapMode: Text.Wrap
                                }
                            }
                            Icon { name: "chevron-right"; size: Theme.fsMd; color: go.hovered ? Theme.text : Theme.textMuted }
                        }
                        ClickArea {
                            id: go
                            objectName: "whats-new-visit-" + sec.modelData.command
                            label: changeTitle.text
                            Accessible.description: changeBody.text
                            showTip: false
                            onActivated: root.visit(sec.modelData.command)
                            onActiveFocusChanged: if (activeFocus) {
                                if (sec.y < notesFlick.contentY) notesFlick.contentY = sec.y;
                                else if (sec.y + sec.height > notesFlick.contentY + notesFlick.height)
                                    notesFlick.contentY = Math.min(sec.y, sec.y + sec.height - notesFlick.height);
                            }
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
