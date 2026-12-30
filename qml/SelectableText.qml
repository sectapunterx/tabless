import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "DesktopKeys.js" as DesktopKeys

// Document content, unlike labels, supports selection and the clipboard.
// Defer menu construction so long previews only pay for the opened menu.
TextEdit {
    id: content
    property var markdown: null
    property var documentActions: null
    readOnly: true
    selectByMouse: true
    selectByKeyboard: true
    Keys.onPressed: e => { DesktopKeys.atEdge(content, e); }
    QQC.ContextMenu.menu: TextEditMenu {
        editor: content
        documentActions: content.documentActions
        markdown: content.markdown
        markdownDocument: content.markdown ? content.markdown.linkDocument : ""
        fromNote: !!content.markdown && content.markdown.fromNote
        onAboutToShow: {
            if (content.markdown) return;
            const point = content.mapFromGlobal(AppController.lastPressGlobalPos());
            const ref = String(content.linkAt(point.x, point.y) || "");
            attachmentId = ref.startsWith("attachments/") ? ref.slice(12) : "";
        }
    }
}
