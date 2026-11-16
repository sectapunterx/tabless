// Tabless — the brand mark and wordmark, drawn with native QML primitives
// (APP-280, renamed in APP-283). No SVG: the brand renders without Qt6::Svg
// or the qsvg plugin.
//
//   mark      a "T" whose crossbar is the lavender bar (the app icon's glyph,
//             without the tile)
//   wordmark  "Tabless", Golos Text Medium, "Tab" underlined by the same
//             lavender bar, like the active tab
//   lockup    mark + wordmark
//
// Usage:
//   BrandLogo { variant: "wordmark"; height: 22 }
//   BrandLogo { variant: "mark"; height: 32 }

import QtQuick
import TodoCpp

Item {
    id: root

    // "wordmark" | "mark" | "lockup"
    property string variant: "wordmark"
    // "dark" | "light" | "mono"
    property string theme: "dark"
    // for "mono" — the one colour of the whole logo (the tray, a print)
    property color monoColor: Brand.text

    // Geometry of the production files (design/brand-export/tabless,
    // geometry.json): the icon's "T" spans 420 × 420 of its 1024 grid, the
    // crossbar 420 × 92 on top, the stem 92 × 420 centred, both fully
    // rounded; the wordmark is 3414.25 × 925.75 font units (upem 1075), the
    // bar sits 0.135 em under the baseline and is 0.075 em thick.
    readonly property real markAspect: 1
    readonly property real wordmarkAspect: 3.69

    readonly property int _px: Math.max(8, Math.round((height > 0 ? height : implicitHeight) / 0.95))
    readonly property color _ink: theme === "light" ? "#0c0e11" : theme === "mono" ? monoColor : "#e9edf2"
    readonly property color _bar: theme === "light" ? "#5a4fb3" : theme === "mono" ? monoColor : "#b1a7f0"

    implicitHeight: 22
    implicitWidth: {
        const h = height > 0 ? height : implicitHeight;
        if (variant === "mark")
            return Math.round(h * markAspect);
        if (variant === "wordmark")
            return Math.ceil(word.contentWidth);
        return Math.round(h * markAspect) + Math.round(h * 0.4) + Math.ceil(word.contentWidth);
    }

    // ── Mark: the stem in ink, the crossbar in lavender drawn over it ──
    Item {
        id: mark
        visible: root.variant !== "wordmark"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        height: root.height
        width: Math.round(height * root.markAspect)

        readonly property int _thick: Math.max(1, Math.round(height * 92 / 420))

        Rectangle {   // stem
            width: mark._thick
            height: parent.height
            x: Math.round((parent.width - width) / 2)
            y: 0
            radius: width / 2
            color: root._ink
        }
        Rectangle {   // crossbar
            x: 0; y: 0
            width: parent.width
            height: mark._thick
            radius: height / 2
            color: root._bar
        }
    }

    // ── Wordmark ──
    Text {
        id: word
        objectName: "brand-wordmark"
        visible: root.variant !== "mark"
        anchors.left: mark.visible ? mark.right : parent.left
        anchors.leftMargin: mark.visible ? Math.round(root.height * 0.4) : 0
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: "Tabless"
        color: root._ink
        font.family: Brand.fontDisplay
        font.weight: Font.Medium
        // The x-height fills the logo's height the way the production
        // wordmark does: cap height ≈ 0.7 em. Tracking −3.5 % of that size;
        // read from root, not from `font`, which is being set here.
        font.pixelSize: root._px
        font.letterSpacing: -root._px * 0.035

        TextMetrics {
            id: tab
            font: word.font
            text: "Tab"
        }

        Rectangle {   // the bar under "Tab"
            x: 0
            width: tab.advanceWidth + word.font.letterSpacing * 2
            height: Math.max(1, Math.round(word.font.pixelSize * 0.075))
            y: word.baselineOffset + Math.round(word.font.pixelSize * 0.135)
            radius: height / 2
            color: root._bar
        }
    }
}
