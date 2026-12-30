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
    readonly property bool clearing: !!root.original && !field.text.trim()
    readonly property bool confirming: root.reviewed !== undefined && root.changed && root.reviewed !== field.text.trim()
    onWarningChanged: if (feedback) feedback.contentY = 0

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
        // Clearing the field deletes the saved entry. Offer the text first
        // and confirm again if another editor changes it before submission.
        if (root.changed && current !== field.text.trim() && current !== root.reviewed
                && (root.clearing || current !== root.original)) {
            root.reviewed = current;
            root.warning = root.clearing ? I18n.t("breadcrumb.prompt.confirmDelete").arg(current)
                : current ? I18n.t("breadcrumb.prompt.changed").arg(current) : I18n.t("breadcrumb.prompt.removed");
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
            background: FieldFrame {}
            onTextChanged: {
                root.reviewed = undefined;
                root.warning = "";
            }
            Keys.onPressed: event => {
                if (field.inputMethodComposing || (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)) return;
                event.accepted = true;
                if (!event.isAutoRepeat) root.commit();
            }
        }
        Flickable {
            id: feedback
            objectName: "context-breadcrumb-feedback"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: Math.min(
                Math.max(2 * Theme.fsMd, Math.min(Theme.px(140), root.parent ? root.parent.height * 0.25 : Theme.px(110))),
                feedbackText.implicitHeight)
            visible: !!feedbackText.text
            clip: true
            contentWidth: width
            contentHeight: feedbackText.implicitHeight
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            SelectableText {
                id: feedbackText
                width: Math.max(1, root.availableWidth - Theme.spMd)
                textFormat: TextEdit.PlainText
                text: root.warning || (root.changed && field.text.trim() ? I18n.t("quickNote.hintEsc") : "")
                wrapMode: TextEdit.Wrap
                color: root.warning ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            PillButton {
                text: I18n.t("common.close")
                onClicked: root.close()
            }
            PillButton {
                primary: !root.clearing
                danger: root.clearing
                objectName: "context-breadcrumb-save"
                text: root.clearing ? I18n.t("breadcrumb.prompt.delete") + (root.confirming ? "" : "…")
                    : I18n.t(root.confirming && root.reviewed ? "breadcrumb.prompt.replace" : "common.save")
                onClicked: root.commit()
            }
        }
    }
}
