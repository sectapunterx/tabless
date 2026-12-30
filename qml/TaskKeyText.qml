import QtQuick
import TodoCpp

// Prefer a complete repository name and issue number to the tail of a namespace.
// Keep the full address for copy, assistive technology and disambiguation.
Text {
    id: label
    required property string fullKey
    required property real availableWidth
    readonly property int slash: fullKey.lastIndexOf("/")
    readonly property bool canShorten: slash > 0 && /[#!]\d+$/.test(fullKey)
    readonly property bool abbreviated: canShorten && !fits(fullKey)
    function fits(value: string): bool {
        return Math.ceil(measure.advanceWidth(value)) <= availableWidth;
    }
    text: {
        if (!abbreviated) return fullKey;
        const leaf = fullKey.slice(slash + 1);
        if (fits("…/" + leaf)) return "…/" + leaf;
        if (fits(leaf)) return leaf;
        // A clipped repository name is easy to mistake for another project.
        // Leave the full key on hover and copy, keep the issue number visible.
        return "…" + leaf.match(/[#!]\d+$/)[0];
    }
    textFormat: Text.PlainText
    elide: Text.ElideLeft
    wrapMode: Text.NoWrap
    font.family: Theme.fontUi
    font.features: Theme.tabularNums
    Accessible.name: fullKey

    FontMetrics { id: measure; font: label.font }
}
