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
