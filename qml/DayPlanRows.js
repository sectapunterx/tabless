.pragma library

// Both Today and a day-plan widget use the same local work windows.
// The start is also passed to the slot picker. Never shift a real boundary
// to influence sorting: exactly 15 minutes must still count as 15 minutes.
function addGaps(rows, gaps, isToday, hour) {
    for (const gap of gaps || []) {
        if (isToday && gap.end <= hour) continue;
        const clipped = isToday && gap.start < hour;
        const start = clipped ? hour : gap.start;
        if (clipped && gap.end - start < 0.25 - 1e-9) continue;
        rows.push({ kind: "free", start: start, end: gap.end });
    }
}

// All-day and untimed items already have a source order. Only merge clock
// entries here. QV4 may rearrange ties when another row (such as "now")
// appears, so distinguish equal times by their original snapshot position.
function appendTimed(rows, timed) {
    if (timed.length > 1) {
        const rank = { meeting: 0, task: 0, now: 1, free: 2, end: 3 };
        const compareTime = (a, b) => a.start - b.start || rank[a.kind] - rank[b.kind];
        for (let i = 1; i < timed.length; ++i) {
            if (compareTime(timed[i - 1], timed[i]) <= 0) continue;
            for (let j = 0; j < timed.length; ++j) timed[j].sequence = j;
            timed.sort((a, b) => compareTime(a, b) || a.sequence - b.sequence);
            break;
        }
    }
    for (const row of timed) rows.push(row);
}

// A row is addressed by its position in this immutable day snapshot. Two
// profiles can carry the same key, and a recurring event can occur twice.
function overlapTitles(block, blocks) {
    const titles = [];
    if (!block.conflict) return titles;
    for (let i = 0; i < blocks.length; ++i) {
        const other = blocks[i];
        if (other.start >= block.end) break;
        if (i !== block.blockIndex && other.busy && block.start < other.end)
            titles.push(other.title);
    }
    return titles;
}
