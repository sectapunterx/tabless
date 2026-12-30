.pragma library

// Keep ordinary rows compact. Only identical title/folder pairs need a
// second clue. Prefer an actual Vault path or body excerpt. Two empty or
// identical copies still need a stable way to tell them apart.
function noteHints(notes, model) {
    const first = Object.create(null);
    const duplicates = Object.create(null);
    const hints = Object.create(null);
    for (const note of notes) {
        const key = (note.title + "\n" + note.folder).toLowerCase();
        if (!first[key]) { first[key] = note; continue; }
        if (!duplicates[key]) duplicates[key] = [first[key]];
        duplicates[key].push(note);
    }
    for (const key of Object.keys(duplicates)) {
        const counts = Object.create(null);
        for (const note of duplicates[key]) {
            let hint = note.path || note.excerpt || "";
            if (!hint) {
                const index = model.indexOfId(note.id);
                if (index >= 0) hint = model.data(model.index(index, 0), model.roleOf("excerpt")) || "";
            }
            hints[note.id] = hint;
            counts[hint] = (counts[hint] || 0) + 1;
        }
        for (const note of duplicates[key]) {
            const hint = hints[note.id];
            const label = !hint || counts[hint] > 1 ? note.id.slice(-6) : hint;
            hints[note.id] = note.folder && !note.path ? note.folder + " · " + label : label;
        }
    }
    return hints;
}

// TextEdit presents CRLF as LF and normalises no-break spaces and Unicode
// separators. Preserve the actual file outside the edit, including mixed
// endings. The view and source offsets are UTF-16 indices.
function changedSpan(before, after) {
    const max = Math.min(before.length, after.length);
    // Appends and truncations are common for logs. Keep the JS work for
    // a middle edit proportional to chunks, not individual characters.
    if (after.startsWith(before) || before.startsWith(after)) return { first: max, tail: 0 };
    const chunk = 1024;
    let first = 0;
    while (first + chunk <= max && before.slice(first, first + chunk) === after.slice(first, first + chunk))
        first += chunk;
    while (first < max && before.charCodeAt(first) === after.charCodeAt(first)) ++first;
    if (first && before.charCodeAt(first - 1) >= 0xd800 && before.charCodeAt(first - 1) <= 0xdbff) --first;
    let tail = 0;
    while (tail + chunk <= max - first
            && before.slice(before.length - tail - chunk, before.length - tail) === after.slice(after.length - tail - chunk, after.length - tail))
        tail += chunk;
    while (tail < max - first && before.charCodeAt(before.length - 1 - tail) === after.charCodeAt(after.length - 1 - tail))
        ++tail;
    if (tail && before.charCodeAt(before.length - tail) >= 0xdc00 && before.charCodeAt(before.length - tail) <= 0xdfff)
        --tail;
    return { first: first, tail: tail };
}

// Only CRLF consumes two source code units for one view position. Count
// from the nearest end so continuing at the bottom of a large log is cheap.
function rawOffset(raw, length, pos) {
    if (raw.length === length || pos === 0) return pos;
    if (pos === length) return raw.length;
    if (pos <= length / 2) {
        for (let at = raw.indexOf("\r\n"); at !== -1 && at < pos; at = raw.indexOf("\r\n", at + 2))
            ++pos;
    } else {
        pos += raw.length - length;
        for (let at = raw.lastIndexOf("\r\n"); at !== -1 && at + 1 >= pos; at = raw.lastIndexOf("\r\n", at - 1)) {
            --pos;
            if (at === 0) break;
        }
    }
    return pos;
}

function withEdit(raw, before, after) {
    if (before === after) return raw;
    if (before === raw || !after.length) return after;
    const span = changedSpan(before, after);
    const start = rawOffset(raw, before.length, span.first);
    const end = rawOffset(raw, before.length, before.length - span.tail);
    let inserted = after.slice(span.first, after.length - span.tail);
    if (inserted.includes("\n") && raw.includes("\r")) {
        const replaced = raw.slice(start, end).match(/\r\n|\r|\n/g) || [];
        const prior = start > 0 ? raw.lastIndexOf("\n", start - 1) : -1;
        const ending = prior >= 0 ? (raw[prior - 1] === "\r" ? "\r\n" : "\n") : raw.match(/\r\n|\r|\n/)[0];
        let i = 0;
        inserted = inserted.replace(/\n/g, () => replaced[i++] || ending);
    }
    return raw.slice(0, start) + inserted + raw.slice(end);
}
