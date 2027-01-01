pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// The ticket and Notes edit the same Markdown, including its original
// line endings. Commit only the changed field against the version read.
MdBlockEditor {
    id: buffer
    property string savedText: ""
    property bool dirty: false
    property bool loading: false
    signal modified()

    noteType: true
    headingRules: false
    wikiTargets: AppController.wikiTargets(buffer.source.text, false)
    rich: true
    function acceptText(value: string) {
        savedText = value;
        dirty = false;
    }
    function resetText(value: string) {
        buffer.acceptText(value);
        buffer.load(value);
        buffer.caretToEnd();
    }
    function refreshText(value: string) {
        if (value === savedText || dirty || editor.inputMethodComposing || editor.text !== source.text) return;
        savedText = value;
        if (rawText !== value) buffer.loadAtCaret(value);
    }
    function writeNote(edit) {
        if (!buffer.dirty) return;
        edit.beforeNotes = buffer.savedText;
        edit.notes = buffer.rawText;
    }
    onEdited: if (!buffer.loading) {
        dirty = rawText !== savedText;
        buffer.modified();
    }
}
