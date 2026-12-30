pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Shared by Today, Studio and Companion. Keep the document read by this
// particular editor until its debounced edit has either saved or conflicted.
QtObject {
    id: binding
    required property var editor
    property var document: ({})
    property bool busy: false
    property bool dirty: false
    property bool inlineFeedback: false
    property bool ready: false
    readonly property string candidate: String(binding.document.candidateTitle || "")

    function reload() {
        if (!binding.ready || binding.busy || binding.dirty || !binding.editor) return;
        binding.busy = true;
        try {
            binding.document = AppController.scratchpadDocument();
            const text = binding.document.text || "";
            if (binding.editor.text !== text) binding.editor.text = text;
        } finally { binding.busy = false; }
    }

    function flush() {
        if (binding.busy || !binding.ready || !binding.dirty || !binding.editor) return true;
        binding.saveTimer.stop();
        binding.busy = true;
        try {
            const ok = AppController.saveScratchpad(binding.document, binding.editor.text);
            binding.dirty = false;
            return ok;
        } finally {
            binding.busy = false;
            binding.reload();
        }
    }

    function extract() {
        if (!binding.flush()) return I18n.t("companion.saveFailed");
        const id = binding.document.noteId || "";
        const count = id ? AppController.extractNoteActionItems(id) : 0;
        binding.reload();
        const message = count > 0 ? I18n.t("companion.extracted").arg(count) : I18n.t("companion.extractNone");
        if (!binding.inlineFeedback) AppController.showToast(message);
        return message;
    }

    property Timer saveTimer: Timer { interval: 400; onTriggered: binding.flush() }
    property Connections edits: Connections {
        target: binding.editor
        function onTextChanged() {
            if (binding.busy || !binding.ready) return;
            binding.dirty = binding.editor.text !== binding.document.text;
            if (binding.dirty) binding.saveTimer.restart();
            else binding.saveTimer.stop();
        }
        function onActiveFocusChanged() {
            if (binding.editor && !binding.editor.activeFocus) binding.flush();
        }
    }
    property Connections controller: Connections {
        target: AppController
        function onAboutToChangeActiveNote() { binding.flush(); }
        function onFlushEditorsRequested() { binding.flush(); }
        function onActiveProfileChanged() { binding.reload(); }
        function onProfilesChanged() { binding.reload(); }
        function onNotesStateChanged() {
            if (binding.document.noteId === AppController.activeNoteId) binding.reload();
        }
    }
    property Connections changes: Connections {
        target: AppController.notes
        function onModelReset() { binding.reload(); }
        function onDataChanged() { binding.reload(); }
        function onRowsInserted() { binding.reload(); }
        function onRowsRemoved() { binding.reload(); }
    }
    Component.onCompleted: {
        binding.ready = true;
        binding.reload();
    }
}
