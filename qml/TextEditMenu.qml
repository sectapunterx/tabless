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
        // Avoid allocating a full command list for every text field until
        // the first context click. Add the rows before positioning the menu.
        if (!menu.commands.item) menu.commands.setSource("TextEditCommands.qml", {host: menu});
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

    function pastePlain() {
        if (menu.markdown && typeof menu.markdown.pastePlainLines === "function" && menu.markdown.pastePlainLines()) return;
        menu.editor.paste();
    }

    function editHistory(redo: bool) {
        if (menu.markdown && typeof menu.markdown.textHistory === "function" && menu.markdown.textHistory(redo)) return;
        if (redo) menu.editor.redo();
        else menu.editor.undo();
    }

    // Even deferred menus contribute to the object's creation stack in Qt
    // 6.9. Load the command rows as their own component, once per menu.
    readonly property Loader commands: Loader {}
}
