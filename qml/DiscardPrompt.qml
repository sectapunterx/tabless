import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

// Closing this prompt always keeps the editor alive. Only the explicit
// destructive action runs the pending continuation, and only once.
SmallDialog {
    id: prompt
    parent: QQC.Overlay.overlay
    objectName: "draft-discard-prompt"
    title: I18n.t("editor.dirty.title")
    fact: I18n.t("docs.discardDraft")
    property var pending: null
    function ask(after) {
        if (prompt.visible) return;
        prompt.pending = after;
        prompt.open();
    }
    onOpened: keep.forceActiveFocus(Qt.TabFocusReason)
    onClosed: prompt.pending = null
    buttons: [
        PillButton {
            objectName: "draft-discard"
            danger: true
            text: I18n.t("editor.dirty.discard")
            onClicked: {
                const next = prompt.pending;
                prompt.pending = null;
                prompt.close();
                if (next) next();
            }
        },
        PillButton {
            id: keep
            objectName: "draft-keep"
            primary: true
            text: I18n.t("editor.dirty.keep")
            onClicked: prompt.close()
        }
    ]
}
