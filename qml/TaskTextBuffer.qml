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
    wikiTargets: buffer._isRich || !buffer._srcSeen.includes("[[")
        ? ({}) : AppController.wikiTargets(buffer._srcSeen, false)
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
    // The next open reloads the document from its owning task. Release
    // the two text documents and their undo data only after a clean save.
    function releaseSavedText() {
        if (buffer.dirty || buffer.editor.inputMethodComposing || buffer.rawText !== buffer.savedText
                || buffer.editor.text !== buffer._srcSeen) return;
        if (buffer.savedText.length || buffer.editor.canUndo || buffer.editor.canRedo
                || buffer.source.canUndo || buffer.source.canRedo) buffer.resetText("");
    }
    function refreshText(value: string) {
        if (value === savedText || dirty || editor.inputMethodComposing || editor.text !== buffer._srcSeen) return;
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
