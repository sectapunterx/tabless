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

    property string owner: ""
    property string heading: ""
    property bool weekly: false
    property string noteTitle: ""
    signal noteCreated(string id)
    Connections {
        target: AppController
        function onActiveProfileChanged() { if (root.visible) root.close(); }
    }
    function showNow() {
        root.showReport(I18n.t("standup.title"), AppController.standupDraft(), AppController.activeProfileId, false);
    }
    function showReport(title, markdown, profile, weekly = true, noteTitle = "") {
        if (!profile || profile !== AppController.activeProfileId) return;
        root.owner = profile;
        root.heading = title + " · " + (AppController.profileById(profile).name || "");
        root.weekly = weekly;
        root.noteTitle = noteTitle;
        draftField.text = markdown;
        draftField.cursorPosition = 0;
        draftScroll.contentItem.contentY = 0;
        root.open();
    }
    function copy() {
        if (!root.owner || root.owner !== AppController.activeProfileId || !draftField.text.trim()) return;
        AppController.copyToClipboard(draftField.text);
        AppController.toast(I18n.t(root.noteTitle ? "settings.theme.copied" : (root.weekly ? "recap.copied" : "standup.copied")));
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
            text: root.heading
            elide: Text.ElideRight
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
            text: root.noteTitle ? I18n.t("retro.noteTarget").arg(AppController.profileById(root.owner).name || root.owner)
                                 : I18n.t(root.weekly ? "recap.draft" : "standup.note")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            wrapMode: Text.Wrap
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
                text: I18n.t(root.noteTitle ? "retro.copyBrag" : (root.weekly ? "recap.copyMarkdown" : "standup.copy"))
                enabled: draftField.text.trim().length > 0 && root.owner === AppController.activeProfileId
                primary: true
                // Filled in bold, as the other dialogs' main button (b-08).
                solid: Style.fills
                onClicked: root.copy()
            }
            PillButton {
                objectName: "retro-save-note"
                text: I18n.t("retro.saveNote")
                visible: root.noteTitle.length > 0
                enabled: copyBtn.enabled && visible
                onClicked: {
                    if (!enabled) return;
                    const id = AppController.saveBragDocumentNote(root.noteTitle, draftField.text);
                    if (id) {
                        root.close();
                        root.noteCreated(id);
                    }
                }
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
