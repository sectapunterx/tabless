pragma ComponentBehavior: Bound

import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp

// The standup draft (APP-170, X-Dlg-Recap): "Yesterday / Today / Blockers",
// built by AppController.standupDraft() from what Tabless already knows, in a
// field the person edits before copying it. Nothing is sent anywhere, and the
// text is not kept: closing drops it, opening builds a fresh one.
Popup {
    PopupArrival { popup: root }
    id: root
    objectName: "standup-draft"
    modal: true
    Overlay.modal: ModalScrim {}
    focus: true
    anchors.centerIn: Overlay.overlay
    parent: Overlay.overlay
    padding: 0
    width: Math.min(Theme.px(620), parent ? parent.width - 2 * Theme.spLg : Theme.px(620))
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    property string format: "plain" // "plain" | "markdown" | "slack"
    property date targetDay: new Date()

    function _refreshDraft() {
        draftField.text = AppController.standupDraftFormatted(root.targetDay, root.format);
        draftField.cursorPosition = 0;
        draftScroll.contentItem.contentY = 0;
    }
    function _shiftDay(delta) {
        const d = new Date(root.targetDay.getFullYear(), root.targetDay.getMonth(), root.targetDay.getDate() + delta);
        root.targetDay = d;
        root._refreshDraft();
    }
    function showNow() {
        root.targetDay = new Date();
        root._refreshDraft();
        root.open();
    }
    function copy() {
        AppController.copyToClipboard(draftField.text);
        AppController.toast(I18n.t("standup.copied"));
        root.close();
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: 0
        Text {
            Layout.topMargin: Theme.inset
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("standup.title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
        }
        Text {
            Layout.topMargin: Theme.spXs
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: I18n.t("standup.note")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
        }
        RowLayout {
            Layout.topMargin: Theme.spMd
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spSm
            Repeater {
                model: [
                    { id: "plain", label: I18n.t("standup.format.plain") },
                    { id: "markdown", label: I18n.t("standup.format.markdown") },
                    { id: "slack", label: I18n.t("standup.format.slack") }
                ]
                delegate: PillButton {
                    required property var modelData
                    objectName: "standup-fmt-" + modelData.id
                    small: true
                    selected: root.format === modelData.id
                    text: modelData.label
                    onClicked: {
                        root.format = modelData.id;
                        root._refreshDraft();
                    }
                }
            }
            Item { Layout.fillWidth: true }
            PillButton {
                objectName: "standup-day-prev"
                small: true
                text: "←"
                ToolTip.visible: hovered
                ToolTip.text: I18n.t("standup.day.prev")
                onClicked: root._shiftDay(-1)
            }
            Text {
                objectName: "standup-day-label"
                textFormat: Text.PlainText
                text: I18n.fmtDate(root.targetDay, "weekdayDay")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            PillButton {
                objectName: "standup-day-next"
                small: true
                text: "→"
                ToolTip.visible: hovered
                ToolTip.text: I18n.t("standup.day.next")
                onClicked: root._shiftDay(1)
            }
        }
        ScrollView {
            id: draftScroll
            Layout.topMargin: Theme.spLg
            Layout.leftMargin: Theme.inset; Layout.rightMargin: Theme.inset
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.px(520), draftField.implicitHeight + 2,
                                             root.parent ? root.parent.height * 0.55 : Theme.px(520))
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            clip: true
            TextArea {
                id: draftField
                ContextMenu.menu: TextEditMenu { editor: draftField }
                objectName: "standup-draft-text"
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                color: Theme.text
                selectByMouse: true
                // 12/14 padding, 22px lines (N-Dlg-Recap, R4-059).
                topPadding: Theme.spXl; bottomPadding: Theme.spXl
                leftPadding: Theme.px(14); rightPadding: Theme.px(14)
                TextLeading { target: draftField.textDocument; lineHeight: Math.round(draftField.font.pixelSize * 1.7) }
                background: Rectangle {
                    radius: Theme.radiusMd
                    color: "transparent"
                    border.width: 1
                    border.color: draftField.activeFocus ? Theme.borderStrong : Theme.fieldBorder
                }
                Keys.onPressed: (e) => {
                    if (DesktopKeys.atEdge(draftField, e)) return;
                    if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier)) {
                        if (!e.isAutoRepeat) root.copy();
                        e.accepted = true;
                    }
                }
            }
        }
        RowLayout {
            Layout.margins: Theme.inset
            Layout.fillWidth: true
            spacing: Theme.spMd
            PillButton {
                id: copyBtn
                objectName: "standup-draft-copy"
                text: I18n.t("standup.copy")
                primary: true
                // Filled in bold, as the other dialogs' main button (b-08).
                solid: Style.fills
                onClicked: root.copy()
            }
            PillButton {
                objectName: "standup-draft-close"
                text: I18n.t("common.close")
                onClicked: root.close()
            }
            Item { Layout.fillWidth: true }
        }
    }
    onOpened: draftField.forceActiveFocus()
}
