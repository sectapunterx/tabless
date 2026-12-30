.pragma library

// Hiding files while filtering only changes their order on screen. Every
// selection, line draft and thread still uses the original file index.
function matchingFiles(files, input) {
    const words = input.trim().toLowerCase().replace(/\\/g, "/").split(/\s+/).filter(Boolean);
    const result = [];
    for (let i = 0; i < files.length; i++) {
        const entry = files[i];
        if (!words.length || [entry.path || "", entry.oldPath || ""].some(path => {
            const lower = path.toLowerCase();
            return words.every(w => lower.includes(w));
        })) result.push(i);
    }
    return result;
}

function directory(path) {
    return path.substring(0, Math.max(0, path.lastIndexOf("/")));
}

// Keep one row per matching file. Directories with no visible children keep
// their first index only as a folder header, never as a hidden selection.
// Searching temporarily reveals matches without losing collapsed folders.
function fileTree(files, input, folded) {
    const groups = new Map();
    const matches = matchingFiles(files, input);
    for (const index of matches) {
        const folder = directory(files[index].path || "");
        if (!groups.has(folder)) groups.set(folder, []);
        groups.get(folder).push(index);
    }
    const headings = new Map(), order = [], all = [], hidden = new Set();
    const searching = input.trim().length > 0;
    for (const [folder, indices] of groups) {
        if (folder) headings.set(indices[0], folder);
        for (const index of indices) all.push(index);
        if (!searching && folder && folded.has(folder)) {
            order.push(indices[0]);
            hidden.add(indices[0]);
        } else {
            for (const index of indices) order.push(index);
        }
    }
    return {order:order, all:all, headings:headings, hidden:hidden, searching:searching};
}

// Index addresses only. Counting discussions in the file tree must not
// parse patches, render the whole feed or attach an earlier head by guess.
function discussionsInFiles(threads, provider, head, moved, files) {
    const byFile = new Map(), paths = new Map();
    if (!head || moved || !files.length) return byFile;
    for (const thread of threads) {
        if (!thread.id || !thread.path || !thread.line || thread.outdated) continue;
        const origin = location(thread, provider, head, moved, files, paths);
        if (origin.file < 0 || origin.previous) continue;
        if (!byFile.has(origin.file)) byFile.set(origin.file, []);
        byFile.get(origin.file).push(thread);
    }
    for (const list of byFile.values()) list.sort((a, b) => a.line - b.line);
    return byFile;
}

// A discussion never expands into a whole file. Reveal context from the
// same hunk only, and leave the exact line available in the code reader.
function excerpt(lines, at, expanded, side, begin) {
    if (at < 0 || !lines || at >= lines.length) return {lines:[], expandable:false};
    const result = [];
    const group = lines.row(at).group;
    const start = begin > 0 ? lines.anchor(side, begin) : -1;
    // Keep an incomplete range anchored to its known endpoint. A replacement
    // may interleave '-' and '+' rows and only one side belongs to the range.
    const first = start >= 0 && start < at && lines.row(start).group === group ? start : at;
    let expandable = false;
    for (let i = Math.max(0, at - 9); i < Math.min(lines.length, at + 10); ++i) {
        const row = lines.row(i);
        if (row.group !== group || (!row.oldNumber && !row.newNumber)) continue;
        const outside = i < at - 2 || i > at + 1;
        if (outside || row.text.length > 78) expandable = true;
        if (outside && !expanded) continue;
        const sameSide = side === "LEFT" ? row.oldNumber : row.newNumber;
        result.push({text:row.text, number:sameSide || row.newNumber || row.oldNumber, side:row.side,
                     marked:i === at || (i >= first && i < at && !!sameSide)});
    }
    return {lines:result, expandable:expandable};
}

// Each provider page can be partial just because there are other pages.
// Resolve that condition from the currently loaded window. Server limits
// and individual truncated patches are independent of pagination.
function isPartial(version, files) {
    return !!(version.limited || version.timeout || version.page > 1 || version.next ||
              files.length < version.totalFiles || files.some(f => f.partial));
}

// A forge can advertise one more page after a final full page.
// Keep already loaded files searchable.
// Each file remembers its provider page so a draft can reopen it directly.
function extendPage(current, page) {
    const next = page.page === (current.through || current.page) + 1;
    const prev = page.page === current.page - 1;
    if (!current.head || (!next && !prev) || ["head", "base", "start", "target"].some(k => current[k] !== page[k]))
        return null;
    if (!!page.readOnly !== !!current.readOnly || (current.readOnly
            && ["mode", "from", "to"].some(k => current[k] !== page[k]))) return null;
    if ((page.totalFiles && current.totalFiles && page.totalFiles !== current.totalFiles) ||
        (page.perPage && current.perPage && page.perPage !== current.perPage)) return null;
    const existing = new Set(current.files.map(f => f.path));
    if (page.files.some(f => existing.has(f.path))) return null;
    if (!page.files.length && !next) return null;
    const metadata = {};
    if (page.totalFiles || current.totalFiles) metadata.totalFiles = page.totalFiles || current.totalFiles;
    if (page.limited || current.limited) metadata.limited = true;
    if (page.timeout || current.timeout) metadata.timeout = true;
    const completeWindow = version => {
        if (version.page === 1 && !version.next && version.files.length < version.totalFiles)
            version.limited = true;
        version.partial = isPartial(version, version.files);
        return version;
    };
    if (!page.files.length) return completeWindow(Object.assign({}, current, metadata, {next:false}));
    const items = section => section.files.map(f => f.page ? f : Object.assign({page:section.page}, f));
    const earlier = next ? current : page;
    const later = next ? page : current;
    // Very large changes stay paged. Both directions remain available,
    // without holding every previous file in the GUI process.
    const all = items(earlier).concat(items(later));
    if (all.length > 500 || all.reduce((n, f) => n + (f.patch || "").length, 0) > 4 * 1024 * 1024)
        return completeWindow(Object.assign({}, page, metadata));
    return completeWindow(Object.assign({}, earlier, metadata, {next:later.next, through:later.through || later.page, files:all}));
}

function pathMatches(file, path, side, provider) {
    if (!path) return false;
    if (side !== "LEFT") return file.path === path;
    // GitHub review comments use the PR path even on removed lines.
    return (file.oldPath || file.path) === path || (provider === "github" && file.path === path);
}

function fileIndex(files, path, side, provider) {
    if (!path) return -1;
    let found = -1;
    for (let i=0; i<files.length; ++i) {
        if (!pathMatches(files[i], path, side, provider)) continue;
        if (found >= 0) return -2; // Ambiguous rename. Do not select the first file.
        found = i;
    }
    return found;
}

// GitLab's line is relative to the head that received the note. GitHub
// supplies the original hunk (even for an outdated discussion) and a
// separate current location. Never infer one from a similarly named file.
function location(thread, provider, head, moved, files, paths) {
    const pinned = String(thread.diffHead || "");
    const previous = !!thread.outdated || !!moved ||
        (!!thread.reviewHead && !!head && thread.reviewHead !== head) ||
        (provider === "github" && !thread.line && !!thread.originalLine) ||
        (provider === "gitlab" && !!pinned && !!head && pinned !== head);
    const matches = head && !previous && (provider === "github" || pinned === head);
    let file = -1;
    if (matches) {
        const key = paths ? JSON.stringify([thread.side,thread.path]) : "";
        if (paths && paths.has(key)) file = paths.get(key);
        else {
            file = fileIndex(files, thread.path, thread.side, provider);
            if (paths) paths.set(key, file);
        }
    }
    return {file:file >= 0 ? file : -1, previous:previous, absent:!!matches && file === -1 && !!thread.path};
}

function context(thread, provider, head, moved, files, patchRows, parseOriginal, expanded) {
    const address = location(thread, provider, head, moved, files);
    const file = address.file;
    if (file >= 0) {
        const lines = patchRows(file);
        const at = lines.anchor(thread.side, thread.line);
        if (at >= 0 || !thread.line)
            return Object.assign({file:file, at:at, previous:false}, excerpt(lines, at, expanded, thread.side, thread.startLine));
    }
    const original = thread.hunk ? parseOriginal(thread.hunk) : null;
    const at = original ? original.anchor(thread.side, thread.originalLine || thread.line) : -1;
    const originalStart = thread.originalLine ? thread.originalStartLine : thread.startLine;
    return Object.assign({file:-1, at:-1, previous:address.previous, absent:address.absent},
                         excerpt(original, at, expanded, thread.side, originalStart));
}
