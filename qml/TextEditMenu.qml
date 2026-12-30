import QtQuick
import TodoCpp

// The right-click menu of a text field or text area, in the app's own menu
// and language (X-Menus-Other, DG-152): an optional context line ("Описание
// задачи"), Undo / Redo, Cut / Copy / Paste / Paste as plain text, "Link to
// a task… [[" where the field takes Markdown links, Select all — each with
// its key on the right. Attach with
//     ContextMenu.menu: TextEditMenu { editor: myField }
// on a TextField or TextArea; ContextMenu.menu is deferred, so the menu is
// only built on the first right-click.
AppMenu {
    id: menu
    objectName: "text-edit-menu"
    // A TextField, TextArea, TextInput or TextEdit. var, not Item: the
    // editing API (cut, canPaste, selectedText …) is not an Item member.
    required property var editor
    // A windowed reader may hold only part of its document in the editor.
    property var documentActions: null
    // What the field is, for the context line; none when empty.
    property string context: ""
    property string attachmentId: ""
    // The existing Markdown renderer owns navigation and the file/link
    // confirmation. A rendered link has no editable field.
    property var markdown: null
    property string markdownDocument: ""
    property bool fromNote: false
    property string renderedLink: ""
    property string _origin: ""
    property string _linkOwner: ""
    property bool _sourceCurrent: false
    property string _sourceText: ""
    property string _link: ""
    property string _address: ""
    readonly property string _attachment: menu._link
        ? (menu._link.startsWith("attachments/") ? menu._link.slice(12).split("#")[0] : "")
        : menu.attachmentId
    readonly property string _target: menu._link || (menu.markdown && menu.attachmentId ? "attachments/" + menu.attachmentId : "")
    readonly property bool _sameDocument: !menu.markdown
        || (menu._sourceCurrent && menu._linkOwner === AppController.activeProfileId && menu._origin === menu.markdownDocument)
    function invalidateSource() {
        menu._sourceCurrent = false;
        if (menu.visible) menu.close();
    }
    onMarkdownDocumentChanged: if (menu.markdown && menu._origin !== menu.markdownDocument) menu.invalidateSource()
    // Never hand the private rendering scheme to the clipboard. Emit a
    // stable address only when the referenced document is unambiguous.
    function linkAddress(link) {
        if (/^(https?:\/\/|mailto:|tabless:\/\/(?:doc|task|note)\/)/i.test(link)) return link;
        const parts = /^heap:\/\/(task|ticket|note)\/(.+)$/.exec(link);
        if (!parts) return "";
        let target;
        try { target = decodeURIComponent(parts[2]); } catch (e) { return ""; }
        if (parts[1] === "note") {
            const hit = AppController.resolveNoteLink(target, menu.fromNote);
            if (hit.noteId && (hit.kind === "note" || (hit.kind === "heading" && hit.sourceLine >= 0)))
                return AppController.noteDeepLink(hit.noteId, hit.sourceLine ?? -1);
            if (hit.kind !== "missing") return "";
        }
        const tasks = AppController.noteTaskTargets([target]);
        return tasks.length === 1 && tasks[0].profileId === AppController.activeProfileId
            ? AppController.taskDeepLink(tasks[0].id) : "";
    }
    readonly property Connections sourceChanges: Connections {
        target: menu.markdown && menu.visible ? menu.editor : null
        // Moving focus to the menu rehighlights the current block. Qt may
        // report that as a text change even though the source is identical.
        function onTextChanged() {
            if (menu.editor && menu._sourceText !== menu.editor.text) menu.invalidateSource();
        }
        function onVisibleChanged() { if (menu.editor && !menu.editor.visible) menu.invalidateSource(); }
    }
    readonly property Connections ownerChanges: Connections {
        target: menu.markdown && menu.visible ? AppController : null
        function onActiveProfileChanged() { menu.invalidateSource(); }
    }
    property bool canReport: false
    property bool canShareReport: false
    signal reportRequested()
    signal previewReportRequested()
    // The field reads "[[" as the start of a link to a task or a note.
    property bool taskLink: false
    // Paste goes to the host as pasteRequested() (a note pastes a file as a
    // link and a table as a pipe table, else the text). "Paste as plain
    // text" never does.
    property bool interceptPaste: false
    signal pasteRequested()
    // Set by the host as the menu opens (onAboutToShow): the caret is in a
    // markdown table. The menu then has the table's rows and columns, sent
    // back as tableAction(op).
    property bool inTable: false
    signal tableAction(string op)
    readonly property bool _inTable: menu.inTable && menu._editable
    readonly property bool _editable: !!menu.editor && !menu.editor.readOnly
    // Avoid materializing a very large selection just to enable Copy.
    readonly property bool _hasSelection: !!menu.editor && menu.editor.selectionEnd > menu.editor.selectionStart
    property bool _hasAttachment: false
    onAboutToShow: {
        menu._hasAttachment = menu.interceptPaste && menu._editable && !menu._secret
            && !menu.editor.canPaste && AppController.clipboardHasAttachment();
        if (menu.markdown && !menu._secret) {
            menu._linkOwner = AppController.activeProfileId;
            menu._origin = menu.markdownDocument;
            menu._sourceText = menu.editor ? menu.editor.text : "";
            menu._sourceCurrent = true;
            let pos = menu.editor ? menu.editor.cursorPosition : -1;
            if (menu._hasSelection && !AppController.keyboardNavigation) {
                const at = menu.editor.mapFromGlobal(AppController.lastPressGlobalPos());
                pos = menu.editor.positionAt(at.x, at.y);
            }
            menu._link = menu.renderedLink || (menu.editor
                ? menu.markdown.linkAtPosition(pos, menu.editor) : "");
            menu._address = menu.linkAddress(menu._link);
        }
    }
    onClosed: {
        menu._hasAttachment = false;
        menu._sourceText = "";
    }
    readonly property bool _secret: !!menu.editor && menu.editor.echoMode !== undefined && menu.editor.echoMode !== TextInput.Normal

    AppMenuHeader {
        visible: menu.context.length > 0
        height: visible ? implicitHeight : 0
        text: menu.context
    }
    AppMenuItem {
        objectName: "text-edit-open-link"
        visible: !!menu.markdown && !!menu._target && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t(menu._attachment ? "att.confirm.open"
            : /^(?:heap|tabless):\/\/task\//i.test(menu._target) ? "event.task.open" : "event.a11y.openLink")
        onTriggered: if (menu.markdown && menu._sameDocument && menu._target && !menu._secret)
            menu.markdown.openMarkdownTarget(menu._target)
    }
    AppMenuItem {
        objectName: "text-edit-copy-link"
        visible: !!menu.markdown && !!menu._address && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("taskdoc.copyLink")
        onTriggered: {
            if (!menu._sameDocument || menu._secret || !menu._address || menu._address !== menu.linkAddress(menu._link)) return;
            AppController.copyToClipboard(menu._address);
            AppController.showToast(I18n.t("taskdoc.linkCopied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-reveal"
        visible: menu._attachment.length > 0 && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t(Qt.platform.os === "windows" ? "att.explorer" : Qt.platform.os === "osx" ? "att.finder" : "att.chip.reveal")
        onTriggered: if (menu._sameDocument) AppController.revealAttachment(menu._attachment)
    }
    AppMenuItem {
        objectName: "text-edit-copy-path"
        visible: menu._attachment.length > 0 && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("att.copyPath")
        onTriggered: {
            if (!menu._sameDocument) return;
            const path = AppController.attachmentPath(menu._attachment);
            if (!path) return;
            AppController.copyToClipboard(path);
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-undo"
        visible: menu._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.undo")
        keyText: AppController.keyText("Ctrl+Z")
        enabled: menu._editable && !!menu.editor.canUndo
        onTriggered: if (menu._sameDocument && enabled) menu.editHistory(false)
    }
    AppMenuItem {
        objectName: "text-edit-redo"
        visible: menu._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.redo")
        keyText: AppController.keyText("Ctrl+Shift+Z")
        enabled: menu._editable && !!menu.editor.canRedo
        onTriggered: if (menu._sameDocument && enabled) menu.editHistory(true)
    }
    AppMenuSeparator { visible: menu._editable; height: visible ? implicitHeight : 0 }
    function editHistory(redo: bool) {
        if (menu.markdown && typeof menu.markdown.textHistory === "function" && menu.markdown.textHistory(redo)) return;
        if (redo) menu.editor.redo();
        else menu.editor.undo();
    }
    AppMenuItem {
        objectName: "text-edit-cut"
        visible: menu._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.cut")
        keyText: AppController.keyText("Ctrl+X")
        enabled: menu._editable && menu._hasSelection && !menu._secret
        onTriggered: if (menu._sameDocument && enabled) menu.editor.cut()
    }
    AppMenuItem {
        objectName: "text-edit-copy"
        visible: !!menu.editor
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.copy")
        keyText: AppController.keyText("Ctrl+C")
        enabled: menu._hasSelection && !menu._secret
        onTriggered: {
            if (!menu._sameDocument || !enabled) return;
            if (menu.documentActions) menu.documentActions.copySelection();
            else menu.editor.copy();
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-report"
        visible: menu.canReport && menu._hasSelection && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.incident.create")
        onTriggered: if (menu._sameDocument) menu.reportRequested()
    }
    AppMenuItem {
        objectName: "text-edit-share-report"
        visible: menu.canShareReport && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.incident.preview")
        onTriggered: if (menu._sameDocument) menu.previewReportRequested()
    }
    AppMenuItem {
        objectName: "text-edit-copy-all"
        text: I18n.t("textmenu.copyAll")
        visible: !!menu.editor && !menu._editable && !menu._secret
        height: visible ? implicitHeight : 0
        enabled: visible && !!menu.editor && menu.editor.length > 0
        onTriggered: {
            if (!menu._sameDocument || !enabled) return;
            if (menu.documentActions) menu.documentActions.copyDocument();
            else AppController.copyToClipboard(menu.editor.getText(0, menu.editor.length));
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-paste"
        visible: menu._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.paste")
        keyText: AppController.keyText("Ctrl+V")
        enabled: menu._editable && (!!menu.editor.canPaste || menu._hasAttachment)
        onTriggered: {
            if (!menu._sameDocument || !menu._editable) return;
            if (menu.interceptPaste) menu.pasteRequested();
            else menu.editor.paste();
        }
    }
    // Every field here keeps plain text or Markdown, so a paste never brings
    // formatting in; the row says so where a rich editor would differ.
    AppMenuItem {
        objectName: "text-edit-paste-plain"
        visible: menu._editable && menu.interceptPaste
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.pastePlain")
        keyText: AppController.keyText("Ctrl+Shift+V")
        enabled: menu._editable && !!menu.editor.canPaste
        onTriggered: if (menu._sameDocument && enabled) menu.editor.paste()
    }
    AppMenuSeparator { visible: menu.taskLink && !menu._secret }
    AppMenuItem {
        objectName: "text-edit-task-link"
        visible: menu.taskLink && !menu._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.taskLink")
        keyText: "[["
        enabled: menu._editable && !menu.editor.inputMethodComposing
            && (menu.editor.maximumLength === undefined || menu.editor.length + 2 <= menu.editor.maximumLength)
        onTriggered: {
            if (!menu._sameDocument || !enabled) return;
            const e = menu.editor;
            const end = e.selectionEnd;
            // Keep the text as the initial lookup. Opening the list must
            // never delete what the author selected.
            const singleLine = menu._hasSelection && end - e.selectionStart < 160
                && !/[\r\n\[\]]/.test(e.selectedText);
            e.insert(singleLine ? e.selectionStart : end, "[[");
            e.cursorPosition = Math.min(e.length, end + 2);
            e.forceActiveFocus();
        }
    }
    // A table's rows and columns, where the caret is (notes).
    AppMenuSeparator { visible: menu._inTable; height: visible ? implicitHeight : 0 }
    AppMenuItem {
        objectName: "text-edit-table-rowAbove"
        visible: menu._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.rowAbove")
        keyText: I18n.shortcut("notes.table.rowAbove")
        danger: false
        onTriggered: if (menu._sameDocument && menu._inTable) menu.tableAction("rowAbove")
    }
    AppMenuItem {
        objectName: "text-edit-table-rowBelow"
        visible: menu._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.rowBelow")
        keyText: I18n.shortcut("notes.table.rowBelow")
        danger: false
        onTriggered: if (menu._sameDocument && menu._inTable) menu.tableAction("rowBelow")
    }
    AppMenuItem {
        objectName: "text-edit-table-columnLeft"
        visible: menu._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.columnLeft")
        keyText: I18n.shortcut("notes.table.columnLeft")
        danger: false
        onTriggered: if (menu._sameDocument && menu._inTable) menu.tableAction("columnLeft")
    }
    AppMenuItem {
        objectName: "text-edit-table-columnRight"
        visible: menu._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.columnRight")
        keyText: I18n.shortcut("notes.table.columnRight")
        danger: false
        onTriggered: if (menu._sameDocument && menu._inTable) menu.tableAction("columnRight")
    }
    AppMenuItem {
        objectName: "text-edit-table-deleteRow"
        visible: menu._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.deleteRow")
        keyText: I18n.shortcut("notes.table.deleteRow")
        danger: true
        onTriggered: if (menu._sameDocument && menu._inTable) menu.tableAction("deleteRow")
    }
    AppMenuItem {
        objectName: "text-edit-table-deleteColumn"
        visible: menu._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.deleteColumn")
        keyText: I18n.shortcut("notes.table.deleteColumn")
        danger: true
        onTriggered: if (menu._sameDocument && menu._inTable) menu.tableAction("deleteColumn")
    }
    AppMenuSeparator { visible: menu._inTable; height: visible ? implicitHeight : 0 }
    AppMenuItem {
        objectName: "text-edit-select-all"
        visible: !!menu.editor
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.selectAll")
        keyText: AppController.keyText("Ctrl+A")
        enabled: !!menu.editor && menu.editor.length > 0
        onTriggered: {
            if (!menu._sameDocument || !enabled) return;
            if (menu.documentActions) menu.documentActions.selectDocument();
            else menu.editor.selectAll();
        }
    }
}
