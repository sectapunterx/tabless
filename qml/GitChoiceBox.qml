pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import TodoCpp

// The chooser and the selected value share the same identity line. A
// long title must not hide the server, or the end of a worktree path.
AppComboBox {
    id: box
    property bool taskMode: false
    property string emptyText: I18n.t(taskMode ? "git.context.pick" : "git.work.select")
    readonly property var entry: currentIndex >= 0 && currentIndex < count ? model[currentIndex] : null
    textRole: taskMode ? "label" : "repoPath"
    valueRole: taskMode ? "id" : "repoPath"
    displayText: box.entry ? box.address(box.entry) : box.emptyText
    Accessible.name: I18n.t(box.taskMode ? "git.context.pick" : "git.work.select")
    Accessible.description: [box.displayText, box.entry?.title || box.entry?.branch].filter(Boolean).join(" · ")
    leftPadding: Theme.spLg
    rightPadding: box.indicator.width + 2 * Theme.spLg
    topPadding: Theme.spSm
    bottomPadding: Theme.spSm
    implicitWidth: Theme.px(280)
    implicitHeight: Math.max(Theme.px(36), implicitContentHeight + topPadding + bottomPadding)

    function baseAddress(item) {
        return [item.key || item.id, item.project, item.domain].filter(Boolean).join(" · ");
    }
    readonly property var collisions: {
        const seen = new Set(), duplicate = new Set();
        if (taskMode && model) {
            for (const option of model) {
                const key = baseAddress(option);
                if (seen.has(key)) duplicate.add(key);
                seen.add(key);
            }
        }
        return duplicate;
    }
    function address(item) {
        if (!item) return box.emptyText;
        if (!box.taskMode) return item.repoPath || box.emptyText;
        const base = baseAddress(item);
        return (box.collisions.has(base) && item.id !== item.key) ? base + " · " + item.id : base;
    }

    component Summary: Item {
        id: lines
        required property var item
        property bool selected: false
        property bool current: false
        readonly property string title: box.taskMode && item ? item.title || "" : ""
        implicitHeight: Math.max(mark.height, labels.implicitHeight)
        Icon {
            id: mark
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            name: lines.current ? "check" : box.taskMode ? "type-task" : "folder"
            size: Theme.fsMd
            color: lines.current ? Theme.accentStrong : Theme.textMuted
        }
        Column {
            id: labels
            anchors.left: mark.right
            anchors.leftMargin: Theme.spMd
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.sp2xs
            Text {
                width: parent.width
                textFormat: Text.PlainText
                text: lines.title
                visible: text.length > 0
                color: Theme.textStrong
                font.pixelSize: Theme.fsMd
                font.weight: Theme.fwTitle
                font.family: Theme.fontUi
                wrapMode: Text.Wrap
                maximumLineCount: lines.selected ? 2 : 1
                elide: Text.ElideRight
            }
            Text {
                objectName: "git-choice-address"
                width: parent.width
                textFormat: Text.PlainText
                text: box.address(lines.item)
                color: lines.item && !lines.title ? Theme.text : Theme.textMuted
                font.pixelSize: lines.item ? Theme.fsSm : Theme.fsMd
                font.family: box.taskMode || !lines.item ? Theme.fontUi : Theme.fontMono
                wrapMode: Text.Wrap
            }
            Text {
                width: parent.width
                textFormat: Text.PlainText
                text: !lines.item || box.taskMode || lines.selected ? "" : [
                    lines.item.remote ? "SSH" : "", lines.item.branch, String(lines.item.headSha || "").slice(0, 10)
                ].filter(Boolean).join(" · ")
                visible: text.length > 0
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                font.family: Theme.fontMono
                elide: Text.ElideMiddle
            }
        }
    }

    contentItem: Summary {
        item: box.entry
        selected: true
    }
    delegate: QQC.ItemDelegate {
        id: candidate
        required property int index
        required property var modelData
        width: ListView.view ? ListView.view.width : box.width
        highlighted: (box.typedIndex >= 0 ? box.typedIndex : box.highlightedIndex) === index
        Accessible.selected: box.currentIndex === index
        background: Rectangle {
            radius: Theme.radiusSm
            color: candidate.highlighted || candidate.down ? Theme.rowHighlight
                : candidate.index === box.currentIndex ? Theme.workFill : "transparent"
            border.color: candidate.highlighted ? Theme.focusRing : "transparent"
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        text: box.address(modelData)
        Accessible.name: [text, modelData.title || modelData.branch].filter(Boolean).join(" · ")
        padding: Theme.spMd
        contentItem: Summary { item: candidate.modelData; current: candidate.index === box.currentIndex }
    }
}
