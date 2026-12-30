import QtQuick
import TodoCpp

// The menu owns the loader. Keep selection, editor and document checks
// bound to that exact menu for the lifetime of the rows.
Item {
    id: group
    required property TextEditMenu host
    Component.onCompleted: {
        // addItem reparents each row, so take a snapshot before transferring it.
        for (const row of Array.from(group.children)) group.host.addItem(row);
    }

    AppMenuHeader {
        visible: group.host.context.length > 0
        height: visible ? implicitHeight : 0
        text: group.host.context
    }
    AppMenuItem {
        objectName: "text-edit-open-link"
        visible: !!group.host.markdown && !!group.host._target && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t(group.host._attachment ? "att.confirm.open"
            : /^(?:heap|tabless):\/\/task\//i.test(group.host._target) ? "event.task.open" : "event.a11y.openLink")
        onTriggered: if (group.host.markdown && group.host._sameDocument && group.host._target && !group.host._secret)
            group.host.markdown.openMarkdownTarget(group.host._target)
    }
    AppMenuItem {
        objectName: "text-edit-copy-link"
        visible: !!group.host.markdown && !!group.host._address && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("taskdoc.copyLink")
        onTriggered: {
            if (!group.host._sameDocument || group.host._secret || !group.host._address || group.host._address !== group.host.linkAddress(group.host._link)) return;
            AppController.copyToClipboard(group.host._address);
            AppController.showToast(I18n.t("taskdoc.linkCopied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-reveal"
        visible: group.host._attachment.length > 0 && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t(Qt.platform.os === "windows" ? "att.explorer" : Qt.platform.os === "osx" ? "att.finder" : "att.chip.reveal")
        onTriggered: if (group.host._sameDocument) AppController.revealAttachment(group.host._attachment)
    }
    AppMenuItem {
        objectName: "text-edit-copy-path"
        visible: group.host._attachment.length > 0 && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("att.copyPath")
        onTriggered: {
            if (!group.host._sameDocument) return;
            const path = AppController.attachmentPath(group.host._attachment);
            if (!path) return;
            AppController.copyToClipboard(path);
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-undo"
        visible: group.host._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.undo")
        keyText: AppController.keyText("Ctrl+Z")
        enabled: group.host._editable && !!group.host.editor.canUndo
        onTriggered: if (group.host._sameDocument && enabled) group.host.editHistory(false)
    }
    AppMenuItem {
        objectName: "text-edit-redo"
        visible: group.host._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.redo")
        keyText: AppController.keyText("Ctrl+Shift+Z")
        enabled: group.host._editable && !!group.host.editor.canRedo
        onTriggered: if (group.host._sameDocument && enabled) group.host.editHistory(true)
    }
    AppMenuSeparator { visible: group.host._editable; height: visible ? implicitHeight : 0 }
    AppMenuItem {
        objectName: "text-edit-cut"
        visible: group.host._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.cut")
        keyText: AppController.keyText("Ctrl+X")
        enabled: group.host._editable && group.host._hasSelection && !group.host._secret
        onTriggered: if (group.host._sameDocument && enabled) group.host.editor.cut()
    }
    AppMenuItem {
        objectName: "text-edit-copy"
        visible: !!group.host.editor
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.copy")
        keyText: AppController.keyText("Ctrl+C")
        enabled: group.host._hasSelection && !group.host._secret
        onTriggered: {
            if (!group.host._sameDocument || !enabled) return;
            if (group.host.documentActions) group.host.documentActions.copySelection();
            else group.host.editor.copy();
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-report"
        visible: group.host.canReport && group.host._hasSelection && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.incident.create")
        onTriggered: if (group.host._sameDocument) group.host.reportRequested()
    }
    AppMenuItem {
        objectName: "text-edit-share-report"
        visible: group.host.canShareReport && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.incident.preview")
        onTriggered: if (group.host._sameDocument) group.host.previewReportRequested()
    }
    AppMenuItem {
        objectName: "text-edit-copy-all"
        text: I18n.t("textmenu.copyAll")
        visible: !!group.host.editor && !group.host._editable && !group.host._secret
        height: visible ? implicitHeight : 0
        enabled: visible && !!group.host.editor && group.host.editor.length > 0
        onTriggered: {
            if (!group.host._sameDocument || !enabled) return;
            if (group.host.documentActions) group.host.documentActions.copyDocument();
            else AppController.copyToClipboard(group.host.editor.getText(0, group.host.editor.length));
            AppController.showToast(I18n.t("settings.theme.copied"));
        }
    }
    AppMenuItem {
        objectName: "text-edit-paste"
        visible: group.host._editable
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.paste")
        keyText: AppController.keyText("Ctrl+V")
        enabled: group.host._editable && (!!group.host.editor.canPaste || group.host._hasAttachment)
        onTriggered: {
            if (!group.host._sameDocument || !group.host._editable) return;
            if (group.host.interceptPaste) group.host.pasteRequested();
            else group.host.editor.paste();
        }
    }
    // Every field here keeps plain text or Markdown, so a paste never brings
    // formatting in; the row says so where a rich editor would differ.
    AppMenuItem {
        objectName: "text-edit-paste-plain"
        visible: group.host._editable && group.host.interceptPaste
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.pastePlain")
        keyText: AppController.keyText("Ctrl+Shift+V")
        enabled: group.host._editable && !!group.host.editor.canPaste
        onTriggered: if (group.host._sameDocument && enabled) group.host.editor.paste()
    }
    AppMenuSeparator { visible: group.host.taskLink && !group.host._secret }
    AppMenuItem {
        objectName: "text-edit-task-link"
        visible: group.host.taskLink && !group.host._secret
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.taskLink")
        keyText: "[["
        enabled: group.host._editable && !group.host.editor.inputMethodComposing
            && (group.host.editor.maximumLength === undefined || group.host.editor.length + 2 <= group.host.editor.maximumLength)
        onTriggered: {
            if (!group.host._sameDocument || !enabled) return;
            const e = group.host.editor;
            const end = e.selectionEnd;
            // Keep the text as the initial lookup. Opening the list must
            // never delete what the author selected.
            const singleLine = group.host._hasSelection && end - e.selectionStart < 160
                && !/[\r\n\[\]]/.test(e.selectedText);
            e.insert(singleLine ? e.selectionStart : end, "[[");
            e.cursorPosition = Math.min(e.length, end + 2);
            e.forceActiveFocus();
        }
    }
    // A table's rows and columns, where the caret is (notes).
    AppMenuSeparator { visible: group.host._inTable; height: visible ? implicitHeight : 0 }
    AppMenuItem {
        objectName: "text-edit-table-rowAbove"
        visible: group.host._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.rowAbove")
        keyText: I18n.shortcut("notes.table.rowAbove")
        danger: false
        onTriggered: if (group.host._sameDocument && group.host._inTable) group.host.tableAction("rowAbove")
    }
    AppMenuItem {
        objectName: "text-edit-table-rowBelow"
        visible: group.host._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.rowBelow")
        keyText: I18n.shortcut("notes.table.rowBelow")
        danger: false
        onTriggered: if (group.host._sameDocument && group.host._inTable) group.host.tableAction("rowBelow")
    }
    AppMenuItem {
        objectName: "text-edit-table-columnLeft"
        visible: group.host._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.columnLeft")
        keyText: I18n.shortcut("notes.table.columnLeft")
        danger: false
        onTriggered: if (group.host._sameDocument && group.host._inTable) group.host.tableAction("columnLeft")
    }
    AppMenuItem {
        objectName: "text-edit-table-columnRight"
        visible: group.host._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.columnRight")
        keyText: I18n.shortcut("notes.table.columnRight")
        danger: false
        onTriggered: if (group.host._sameDocument && group.host._inTable) group.host.tableAction("columnRight")
    }
    AppMenuItem {
        objectName: "text-edit-table-deleteRow"
        visible: group.host._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.deleteRow")
        keyText: I18n.shortcut("notes.table.deleteRow")
        danger: true
        onTriggered: if (group.host._sameDocument && group.host._inTable) group.host.tableAction("deleteRow")
    }
    AppMenuItem {
        objectName: "text-edit-table-deleteColumn"
        visible: group.host._inTable
        height: visible ? implicitHeight : 0
        text: I18n.t("notes.table.deleteColumn")
        keyText: I18n.shortcut("notes.table.deleteColumn")
        danger: true
        onTriggered: if (group.host._sameDocument && group.host._inTable) group.host.tableAction("deleteColumn")
    }
    AppMenuSeparator { visible: group.host._inTable; height: visible ? implicitHeight : 0 }
    AppMenuItem {
        objectName: "text-edit-select-all"
        visible: !!group.host.editor
        height: visible ? implicitHeight : 0
        text: I18n.t("textmenu.selectAll")
        keyText: AppController.keyText("Ctrl+A")
        enabled: !!group.host.editor && group.host.editor.length > 0
        onTriggered: {
            if (!group.host._sameDocument || !enabled) return;
            if (group.host.documentActions) group.host.documentActions.selectDocument();
            else group.host.editor.selectAll();
        }
    }
}
