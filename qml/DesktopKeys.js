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

function scrollToY(flick, targetY) {
    if (flick.moving) flick.cancelFlick();
    flick.contentY = Math.max(flick.originY, Math.min(flick.originY + flick.contentHeight - flick.height, targetY));
}

// In a Flickable the TextArea can be as tall as the whole document. Page
// through the viewport instead, leaving one visual row of context. Preserve
// Shift's anchor across reversals and leave Ctrl+PgUp/PgDn to the note list.
function pageByKey(flick, event, field) {
    const up = event.key === Qt.Key_PageUp;
    if ((!up && event.key !== Qt.Key_PageDown) || !flick || field.inputMethodComposing) return false;
    const mods = event.modifiers & ~Qt.KeypadModifier;
    if (mods !== Qt.NoModifier && mods !== Qt.ShiftModifier) return false;
    // A popup can have keyboard focus a frame before its layouts give
    // the text viewport a size. Finish that layout for the first key
    // only, without queuing a delayed movement in a different document.
    if (flick.height < 1 || flick.width < 1) {
        const path = [];
        for (let node = flick; node; node = node.parent) path.push(node);
        for (let i = path.length - 1; i >= 0; --i) {
            if (typeof path[i].ensurePolished === "function") path[i].ensurePolished();
        }
        if (flick.height < 1) return false;
    }
    const caret = field.cursorRectangle;
    const line = Math.max(1, caret.height);
    const y = Math.max(0, Math.min(flick.height - line, field.mapToItem(flick, 0, caret.y).y));
    const delta = (up ? -1 : 1) * Math.max(line, flick.height - line);
    const hit = field.mapFromItem(flick, 0, y + delta + line / 2).y;
    const next = hit < 0 ? 0 : hit >= field.height ? field.length
               : Math.max(0, Math.min(field.length, field.positionAt(caret.x, hit)));
    if (mods === Qt.ShiftModifier) {
        const anchor = field.cursorPosition === field.selectionStart ? field.selectionEnd : field.selectionStart;
        field.select(anchor, next);
    } else {
        field.deselect();
        field.cursorPosition = next;
    }
    scrollToY(flick, flick.contentY + field.mapToItem(flick, 0, field.positionToRectangle(next).y).y - y);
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

// Move only the nearest overflowing form into view after keyboard focus
// changes. Editors can be taller than a page. For those, reveal the
// insertion point, respecting a scrollable editor's own viewport.
function revealField(flick, field, padding) {
    if (!flick || !field || !field.visible || flick.height < 1 || flick.contentHeight <= flick.height) return;
    let item = field;
    let inner = field;
    while (item && item !== flick.contentItem) {
        if (item !== field && item.contentY !== undefined && item.contentHeight !== undefined)
            inner = item;
        item = item.parent;
    }
    if (!item) return;
    const edge = Math.min(flick.height / 4, padding || 0);
    let start = inner.mapToItem(item, 0, 0).y;
    let extent = inner.height;
    if (extent > flick.height - 2 * edge) {
        if (field.cursorRectangle) {
            start = field.mapToItem(item, 0, field.cursorRectangle.y).y;
            extent = field.cursorRectangle.height;
        } else extent = Math.min(extent, flick.height - 2 * edge);
    }
    const end = start + extent + edge;
    const target = start - edge < flick.contentY ? start - edge
                 : end > flick.contentY + flick.height ? end - flick.height : flick.contentY;
    const y = Math.max(flick.originY, Math.min(flick.originY + flick.contentHeight - flick.height, target));
    if (Math.abs(flick.contentY - y) > 0.5) flick.contentY = y;
}
