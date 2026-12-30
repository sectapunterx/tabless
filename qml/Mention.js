.pragma library

// Keep readable names in notes. When two people share the same name,
// use a handle only if it resolves to the selected person. A display name
// that points at someone else is never a safe fallback.
function personToken(controller, name, id) {
    const label = String(name || id || "").trim().replace(/\s+/g, "_");
    const resolved = controller.personIdForHandle(label);
    if (resolved === id) return label;
    if (id && controller.personIdForHandle(id) === id) return id;
    return resolved ? "" : label;
}

function canCommit(editor, start, end, insert) {
    return !!editor && !editor.readOnly && !editor.inputMethodComposing
        && Number.isInteger(start) && Number.isInteger(end) && start >= 0
        && end >= start && end <= editor.length && typeof insert === "string"
        && (editor.maximumLength === undefined || editor.length - (end - start) + insert.length <= editor.maximumLength);
}

// Shared mention/reference commit helper for the Notes editor and the
// Quick-capture popups.
//
// Replaces the [start, end) span of a text editor (TextArea / TextField) with
// `insert`, using remove() + insert() rather than a wholesale
// `editor.text = …` reassignment.
//
// Why not `editor.text = before + insert + after`: assigning the whole `text`
// property resets the editor's caret to position 0 and fires onTextChanged
// synchronously mid-edit, so a cursorPosition set right afterwards does not
// stick — the user is dropped back to the start of the document. remove() +
// insert() edit the document in place and keep the caret at the edit point.
// (HEAP-65)
//
// Return the resulting caret position or -1 without mutating an invalid span.
function commit(editor, start, end, insert) {
    if (!canCommit(editor, start, end, insert)) return -1;
    editor.remove(start, end);
    editor.insert(start, insert);
    editor.cursorPosition = start + insert.length;
    return start + insert.length;
}
