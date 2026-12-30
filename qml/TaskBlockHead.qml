pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// The heading of a section of the task's properties column («C · тише»,
// dogfood 2026-10-23, Pick-SideOpen): "▾ Треды        1 ждёт тебя · 2 ждёшь"
// — a dim chevron, the name in muted 12 / 600, what it holds on the right in
// muted 12. A click, or Space with the keyboard on it, folds or unfolds the
// section; folded, it is this one line. What the heading stands for (`kind`)
// is what the fold is remembered by, for every task. Extra controls go on
// the right, in `actions`.
Item {
    id: root

    property string kind: ""
    property string title: ""
    // A quiet word after the title.
    property string sub: ""
    property string summary: ""
    // The summary's colour: muted, or the warning's / danger's where it
    // asks for action ("CI упал").
    property color summaryColor: Theme.textMuted
    property bool open: true
    // Kept for callers: every heading is the column's now.
    property bool compact: true
    // Controls of the section's own, beside the summary.
    default property alias actions: actionRow.data
    // Whether the summary shows while the section is open too.
    property bool summaryWhenOpen: true

    signal toggled()
    // The keyboard onto the heading (back from an editor of the section).
    function focusHead() { headCA.forceActiveFocus(Qt.TabFocusReason); }

    objectName: "task-block-head-" + root.kind
    implicitHeight: Math.max(Theme.px(26), row.implicitHeight + 2 * Theme.spXs)
    implicitWidth: row.implicitWidth
    readonly property bool _hasSummary: root.summary.length > 0 && (root.summaryWhenOpen || !root.open)
    readonly property bool _stackSummary: root._hasSummary && root.width > 0
        && root.width < Theme.px(12) + heading.implicitWidth + Theme.spMd
            + (root.sub ? subheading.implicitWidth + Theme.spSm : 0)
            + (actionRow.children.length ? actionRow.implicitWidth + Theme.spSm : 0) + detail.implicitWidth

    // The keyboard ring, and the faintest light under the pointer.
    Rectangle {
        anchors.fill: parent
        anchors.leftMargin: -Theme.spXs
        anchors.rightMargin: -Theme.spXs
        radius: Theme.radiusSm
        color: headCA.hovered ? Theme.withAlpha(Theme.text, 0.03) : "transparent"
        border.width: headCA.keyboardFocused ? 1 : 0
        border.color: Theme.focusRing
    }
    ClickArea {
        id: headCA
        objectName: "task-block-toggle-" + root.kind
        label: I18n.t("taskdoc.block.toggle").arg(root.title)
        Accessible.description: root._hasSummary ? root.summary.replace(/<[^>]*>/g, "") : ""
        showTip: heading.truncated || detail.truncated || subheading.truncated
        tip: [root.title, root.sub, Accessible.description].filter(Boolean).join(" · ")
        role: Accessible.Button
        checkable: true
        checked: root.open
        onActivated: root.toggled()
        Keys.onLeftPressed: if (root.open) root.toggled()
        Keys.onRightPressed: if (!root.open) root.toggled()
    }
    GridLayout {
        id: row
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        columns: 5
        rowSpacing: Theme.spXs
        columnSpacing: 0
        Text {
            objectName: "task-block-chevron"
            Layout.row: 0
            Layout.column: 0
            Layout.preferredWidth: Theme.px(12)
            textFormat: Text.PlainText
            text: root.open ? "▾" : "▸"
            color: headCA.hovered ? Theme.textMuted : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            Accessible.ignored: true
        }
        Text {
            id: heading
            objectName: "task-block-title"
            Layout.row: 0
            Layout.column: 1
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            text: root.title
            textFormat: Text.PlainText
            color: root.open || headCA.hovered ? Theme.text : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: root.compact && !root.open ? Theme.fsSm : Theme.fsMd
            font.weight: Theme.fwHeading
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            id: subheading
            Layout.row: 0
            Layout.column: 2
            Layout.minimumWidth: 0
            elide: Text.ElideRight
            visible: root.sub.length > 0
            Layout.leftMargin: Theme.spSm
            text: root.sub
            textFormat: Text.PlainText
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
        }
        Item {
            Layout.column: 3
            Layout.row: 0
            Layout.fillWidth: true
            visible: !root._hasSummary || root._stackSummary
        }
        Text {
            id: detail
            objectName: "task-block-summary"
            visible: root._hasSummary
            Layout.row: root._stackSummary ? 1 : 0
            Layout.column: root._stackSummary ? 1 : 3
            Layout.columnSpan: root._stackSummary ? 4 : 1
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            horizontalAlignment: root._stackSummary ? Text.AlignLeft : Text.AlignRight
            text: root.summary
            textFormat: Text.StyledText
            elide: Text.ElideRight
            color: root.summaryColor
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            font.features: Theme.tabularNums
        }
        RowLayout {
            id: actionRow
            Layout.column: 4
            Layout.row: 0
            Layout.leftMargin: Theme.spSm
            spacing: Theme.spLg
            visible: actionRow.children.length > 0
        }
    }
}
