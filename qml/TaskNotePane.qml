pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "DesktopKeys.js" as DesktopKeys
import TodoCpp

// An existing task's personal note in Knowledge. Browsing a second row
// never changes the active standalone note, even if both ids are identical.
ColumnLayout {
    id: pane
    objectName: "task-note-pane"
    required property NotesListPane list
    property var hit: null
    property bool saving: false
    property int selection: 0
    readonly property alias buffer: textBuffer
    readonly property string ticket: hit ? hit.key || hit.id : ""
    readonly property bool narrow: width < Theme.px(400)
    readonly property int inset: Math.min(Theme.px(24), Math.max(Theme.spMd, (width - textBuffer.textColumn) / 2))
    signal showList()
    signal linkActivated(string kind, string target)
    spacing: Theme.spMd
    enabled: pane.list.afterTaskRemoval < 0

    function show(row, edit) {
        if (!row || row.profile !== AppController.activeProfileId) return;
        const same = pane.list.sameTask(pane.hit, row);
        const request = ++pane.selection;
        pane.hit = row;
        if (!same) {
            savedFeedback.stop();
            textBuffer.resetText(AppController.taskLocalNotes(row.id));
            textBuffer.scrollToTop();
        }
        if (!edit) return;
        // The layout must have measured the selected block before it can scroll.
        Qt.callLater(() => {
            if (pane.visible && pane.selection === request && pane.list.sameTask(pane.hit, row)
                    && pane.list.taskCursor === row.id) pane.editHit();
        });
    }

    function editHit() {
        const row = pane.hit;
        if (!row || row.profile !== AppController.activeProfileId) return;
        if (!row.anchor) { textBuffer.focusEditor(); return; }
        const text = textBuffer.source.text;
        const pos = DesktopKeys.matchPosition(text, textBuffer._lineStart(text, row.line || 0), row);
        textBuffer.revealPosition(pos, text.startsWith(row.anchor, pos) ? row.anchor.length : 0);
    }

    function flush(): bool {
        if (pane.saving || !pane.hit || pane.hit.profile !== AppController.activeProfileId) return false;
        if (textBuffer.editor.activeFocus && textBuffer.editor.inputMethodComposing) InputMethod.commit();
        textBuffer.flush();
        saveDelay.stop();
        if (!textBuffer.dirty) return true;
        pane.saving = true;
        const edit = pane.list.taskEdit(pane.hit);
        textBuffer.writeNote(edit);
        const result = AppController.saveTaskDocumentText(pane.hit.profile, pane.hit.id, edit);
        if (result.saved) {
            textBuffer.acceptText(edit.notes);
            savedFeedback.restart();
        } else if (result.recovered) textBuffer.resetText(AppController.taskLocalNotes(pane.hit.id));
        pane.saving = false;
        return !!result.saved;
    }

    function refresh(row) {
        // An open editor owns its uncommitted words. A later write uses
        // the same conflict recovery as a note edited in the task itself.
        if (pane.saving || !pane.list.sameTask(pane.hit, row)) return;
        pane.hit = row;
        if (textBuffer.editor.inputMethodComposing) return;
        textBuffer.flush();
        if (textBuffer.dirty) return;
        const next = AppController.taskLocalNotes(row.id);
        if (next !== textBuffer.savedText) {
            const mark = textBuffer.caretMark();
            const editing = textBuffer.editor.activeFocus;
            textBuffer.resetText(next);
            if (textBuffer.restoreCaret(mark) && editing) textBuffer.focusEditor();
        }
    }
    Timer { id: savedFeedback; interval: 2500 }
    Timer { id: saveDelay; interval: 450; onTriggered: pane.flush() }

    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: pane.inset
        Layout.rightMargin: pane.inset
        Layout.topMargin: Theme.spLg
        spacing: Theme.spSm
        NoteToolButton {
            visible: !pane.list.visible
            glyph: "list"
            label: I18n.t("notes.showList")
            onActivated: pane.showList()
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spXs
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spSm
                TicketSource {
                    visible: !!provider
                    provider: pane.hit ? pane.hit.provider || "" : ""
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    textFormat: Text.PlainText
                    text: pane.hit ? [pane.ticket, pane.hit.instance, pane.hit.archived ? I18n.t("filter.archived") : ""]
                                .filter(Boolean).join("  ·  ") : ""
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                    color: Theme.textMuted
                    elide: Text.ElideMiddle
                }
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: pane.hit ? pane.hit.title || pane.ticket : ""
                textFormat: Text.PlainText
                font.family: Theme.fontUi
                font.pixelSize: pane.narrow ? Theme.fsSm : Theme.fsMd
                font.weight: Theme.fwTitle
                color: titleArea.hovered ? Theme.accentStrong : Theme.text
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                ClickArea {
                    id: titleArea
                    role: Accessible.Link
                    label: I18n.t("banner.openTask") + " · " + parent.text
                    onActivated: pane.list.openTaskNote(pane.hit)
                }
            }
        }
        ActionButton {
            objectName: "task-note-open-task"
            visible: !pane.narrow
            text: I18n.t("banner.openTask")
            onActivated: pane.list.openTaskNote(pane.hit)
        }
        NoteToolButton {
            objectName: "task-note-open-compact"
            visible: pane.narrow
            label: I18n.t("banner.openTask")
            glyph: "expand"
            onActivated: pane.list.openTaskNote(pane.hit)
        }
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.leftMargin: pane.inset
        Layout.rightMargin: pane.inset
        Layout.topMargin: Theme.spSm
        implicitHeight: 1
        color: Theme.border
    }
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: pane.inset
        Layout.rightMargin: pane.inset
        Layout.topMargin: Theme.spSm
        spacing: Theme.spXs
        Text {
            Layout.minimumWidth: 0
            Layout.maximumWidth: implicitWidth
            Layout.fillWidth: true
            text: I18n.t("today.myNote")
            font.family: Theme.fontDisplay
            font.pixelSize: pane.narrow ? Theme.fsLg : Theme.fsXl
            font.weight: Theme.fwHeading
            color: Theme.text
            elide: Text.ElideRight
        }
        Text {
            Layout.leftMargin: Theme.spSm
            visible: savedFeedback.running && !pane.narrow
            text: I18n.t("notes.saved")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Item { Layout.fillWidth: true; Layout.preferredWidth: 0 }
        NoteToolButton {
            objectName: "task-note-edit"
            glyph: "pen"
            label: I18n.t("notes.editTaskNote")
            onActivated: pane.editHit()
        }
        NoteToolButton {
            objectName: "task-note-copy"
            glyph: "copy"
            label: I18n.t("notes.copyTaskNote")
            enabled: textBuffer.source.length > 0
            onActivated: if (pane.flush()) pane.list.copyTaskNote(pane.hit)
        }
        NoteToolButton {
            objectName: "task-note-delete"
            glyph: "trash"
            danger: true
            label: I18n.t("notes.deleteTaskNoteTip").arg(pane.ticket)
            shortcutId: pane.list.listFocused && pane.list.taskRowSelected() ? "notes.delete" : ""
            caption: pane.width >= Theme.px(530) ? I18n.t("notes.deleteTaskNote") : ""
            enabled: textBuffer.source.length > 0 && pane.list.canClickTrash
            onActivated: if (pane.flush()) pane.list.removeTaskNote(pane.hit, textBuffer.savedText)
        }
    }
    TaskTextBuffer {
        id: textBuffer
        objectName: "task-note-editor"
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        typeToEdit: true
        menuTitle: I18n.t("taskdoc.myNotes")
        placeholder: I18n.t("taskdoc.notesPh")
        Accessible.name: I18n.t("notes.taskPreview").arg(pane.ticket)
        onModified: saveDelay.restart()
        onInternalLinkActivated: (kind, target) => {
            pane.flush();
            pane.linkActivated(kind, target);
        }
        onEscaped: {
            pane.flush();
            pane.showList();
            // The debounce may already have saved an empty buffer while it
            // still owned focus. Reconcile the list once the user leaves.
            if (!textBuffer.savedText.trim()) pane.list.refreshTaskNotes(false);
        }
        onBlockKey: event => {
            if (event.key === Qt.Key_Escape && !(event.modifiers & ~Qt.KeypadModifier)
                && !textBuffer.editor.inputMethodComposing && !textBuffer.finding) {
                event.accepted = true;
                textBuffer.escaped();
            }
        }
    }
}
