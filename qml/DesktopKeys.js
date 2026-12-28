.pragma library

// Qt editors can normalise CRLF and tracker markup. Resolve a match relative
// to its displayed line, checking a short source fragment before moving the
// caret. A relocated fragment must be unique to override the line hint.
function matchPosition(text, start, hit) {
    if (start < 0 || !hit || !(hit.column >= 0)) return start;
    const position = start + hit.column;
    const newline = text.indexOf("\n", start);
    const end = newline < 0 ? text.length : newline;
    const anchor = hit.anchor || "";
    if (position <= end && (!anchor || text.startsWith(anchor, position))) return position;
    if (!anchor) return start;
    const nearest = text.indexOf(anchor, start);
    if (nearest >= start && nearest < end) return nearest;
    const first = text.indexOf(anchor);
    return first >= 0 && text.indexOf(anchor, first + 1) < 0 ? first : start;
}

// Only take over on the first/last visual row. Let Qt move inside wrapped
// paragraphs, preserve the selection anchor, and leave IME and completers alone.
function atEdge(field, event) {
    const up = event.key === Qt.Key_Up;
    if ((!up && event.key !== Qt.Key_Down) || field.inputMethodComposing) return false;
    if (event.modifiers !== Qt.NoModifier && event.modifiers !== Qt.ShiftModifier) return false;
    const pos = field.cursorPosition;
    const end = up ? 0 : field.length;
    if (Math.abs(field.positionToRectangle(pos).y - field.positionToRectangle(end).y) > 1) return false;
    if (event.modifiers === Qt.ShiftModifier) {
        const anchor = pos === field.selectionStart ? field.selectionEnd : field.selectionStart;
        field.select(anchor, end);
    } else {
        field.deselect();
        field.cursorPosition = end;
    }
    event.accepted = true;
    return true;
}

// Only inspect the line around the caret when the context menu opens.
// The controller separately checks that the id exists in the attachment store.
function attachmentAt(field) {
    const pos = field.cursorPosition;
    const start = Math.max(0, pos - 1024);
    const text = field.getText(start, Math.min(field.length, pos + 1024));
    const links = /!?\[(?:\\[^\n]|[^\n\]\\])*\]\(attachments\/([a-f0-9]{32}(?:\.[a-z0-9]{1,12})?)\)/g;
    let hit;
    while ((hit = links.exec(text)) !== null) {
        if (hit.index <= pos - start && pos - start <= links.lastIndex) return hit[1];
    }
    return "";
}
