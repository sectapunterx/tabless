.pragma library

// Both Today and a day-plan widget use the same local work windows.
// The tiny offset keeps a clipped interval immediately below the now rule.
function addGaps(rows, gaps, isToday, hour) {
    for (const gap of gaps || []) {
        if (isToday && gap.end <= hour) continue;
        const clipped = isToday && gap.start < hour;
        const start = clipped ? hour + 0.0001 : gap.start;
        if (clipped && (gap.end - start) * 60 < 15) continue;
        rows.push({ kind: "free", start: start, end: gap.end });
    }
}
