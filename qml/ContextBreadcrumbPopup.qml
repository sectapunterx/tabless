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
    property string owner: ""
    property string original: ""
    property string taskName: ""
    property string warning: ""
    property var reviewed: undefined
    readonly property string slot: "capture/context/" + root.taskId
    readonly property bool changed: field.text.trim() !== root.original

    function keepDraft() {
        if (!root.owner || !root.taskId) return;
        AppController.saveCaptureDraft(root.owner, root.changed ? { text: field.text, original: root.original } : {}, root.slot);
    }

    function commit() {
        if (!root.visible || !root.owner || root.owner !== AppController.activeProfileId || field.inputMethodComposing) return;
        const current = AppController.contextBreadcrumb(root.taskId, root.owner).note || "";
        if (!AppController.taskById(root.taskId).id) {
            root.warning = I18n.t("breadcrumb.prompt.missing");
            return;
        }
        if (root.changed && current !== root.original && current !== field.text.trim() && current !== root.reviewed) {
            root.reviewed = current;
            root.warning = I18n.t("breadcrumb.prompt.changed").arg(current);
            return;
        }
        if (root.changed && current !== field.text.trim()) {
            AppController.saveContextBreadcrumb(root.taskId, field.text);
            if ((AppController.contextBreadcrumb(root.taskId, root.owner).note || "") !== field.text.trim()) {
                root.warning = I18n.t("breadcrumb.prompt.failed");
                return;
            }
        }
        AppController.saveCaptureDraft(root.owner, {}, root.slot);
        root.owner = "";
        root.close();
    }
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { if (root.owner !== AppController.activeProfileId) root.close(); }
        function onFlushEditorsRequested() { root.keepDraft(); }
    }
    onAboutToHide: root.keepDraft()

    function promptFor(id) {
        if (root.visible) root.keepDraft();
        root.owner = AppController.activeProfileId;
        root.taskId = id || "";
        const task = AppController.taskById(root.taskId);
        root.taskName = [task.externalKey || root.taskId, task.title].filter(Boolean).join(" · ");
        const cur = AppController.contextBreadcrumb(root.taskId, root.owner);
        const draft = AppController.captureDraftFor(root.owner, root.slot);
        root.original = draft.text ? String(draft.original || "") : String(cur.note || "");
        root.reviewed = undefined;
        root.warning = "";
        field.text = draft.text || root.original;
        root.open();
        const owner = root.owner;
        Qt.callLater(function () {
            if (!root.visible || owner !== root.owner || root.taskId !== id) return;
            field.forceActiveFocus();
            if (draft.text) field.cursorPosition = field.length;
            else field.selectAll();
        });
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spMd
        Text {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: I18n.t("breadcrumb.prompt.title")
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
        }
        Text {
            textFormat: Text.PlainText
            text: root.taskName
            maximumLineCount: 2
            elide: Text.ElideRight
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
            Accessible.name: I18n.t("breadcrumb.prompt.title")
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
            Keys.onPressed: event => {
                if (field.inputMethodComposing || (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return;
                event.accepted = true;
                if (!event.isAutoRepeat) root.commit();
            }
        }
        Text {
            Layout.fillWidth: true
            visible: !!text
            textFormat: Text.PlainText
            text: root.warning || (root.changed && field.text.trim() ? I18n.t("quickNote.hintEsc") : "")
            wrapMode: Text.Wrap
            color: root.warning ? Theme.warning : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PillButton {
                text: I18n.t("common.close")
                onClicked: root.close()
            }
            PillButton {
                primary: true
                objectName: "context-breadcrumb-save"
                text: I18n.t("common.save")
                onClicked: root.commit()
            }
        }
    }
}
