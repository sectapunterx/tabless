// Only an on-screen card can own a single-key action. A scroll can hide
// the cursor without changing the model. Walk the rendered rows, not
// every task in a project. Other profiles intentionally have no returnKey.
function showsTask(view, id) {
    if (!id || !view || !view.visible || !view.count || view.height <= 0 || view.width <= 0) return false;
    const top = view.contentY;
    const bottom = top + view.height;
    let i = view.indexAt(1, top + 0.5);
    if (i < 0) i = view.indexAt(1, top + view.spacing + 1);
    const key = "task:" + id;
    for (; i >= 0 && i < view.count; ++i) {
        const row = view.itemAtIndex(i);
        if (!row || row.y >= bottom) break;
        if (row.visible && row.y + row.height > top && row.returnKey === key) return true;
    }
    return false;
}

// A temporary filter should cost no context. Keep small, profile-local
// anchors for the few visible lists, not copies of the delegates or models.
// Absolute scroll offsets drift as text wraps, groups fold or tasks move.
// A grouped list can read one composite key directly. A board column
// supplies a single bulk call instead of crossing into C++ per row.
function capture(view, ids, keyAt) {
    if (!view || !view.count || view.height <= 0 || view.contentY <= view.originY + 0.5) return null;
    const y = view.contentY;
    let index = view.indexAt(1, y + 0.5);
    if (index < 0) index = view.indexAt(1, y + view.spacing + 1);
    const item = index >= 0 ? view.itemAtIndex(index) : null;
    if (!item) return null;
    const keys = keyAt ? null : ids();
    const at = keyAt || (i => keys[i]);
    const key = at(index);
    if (!key) return null;
    return { key: key, next: at(index + 1), previous: at(index - 1),
             index: index, offset: item.y - y };
}

function restore(view, anchor, ids, keyAt) {
    if (!view || !view.count || !anchor || !view.height) return;
    let index = anchor.index;
    if (!keyAt || keyAt(index) !== anchor.key) {
        const keys = ids();
        index = keys.indexOf(anchor.key);
        if (index < 0 && anchor.next) index = keys.indexOf(anchor.next);
        if (index < 0 && anchor.previous) index = keys.indexOf(anchor.previous);
        if (index < 0) index = Math.min(anchor.index, keys.length - 1);
    }
    if (index < 0 || index >= view.count) return;
    view.cancelFlick();
    view.forceLayout();
    view.positionViewAtIndex(index, ListView.Beginning);
    const item = view.itemAtIndex(index);
    if (!item) return;
    const end = view.originY + Math.max(0, view.contentHeight - view.height);
    const offset = Math.max(1 - item.height, anchor.offset);
    view.contentY = Math.max(view.originY, Math.min(end, item.y - offset));
}
