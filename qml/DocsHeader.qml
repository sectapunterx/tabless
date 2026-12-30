pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Creation is independent of the current tab. The smaller catalogues stay
// reachable from the same place without competing with pages and links.
Item {
    id: root
    objectName: "docs-header"
    property string tab: "page"
    property int pageCount: 0
    property int linkCount: 0
    signal selected(string kind)
    signal newPage()
    signal newLink()
    property bool shortWindow: false
    readonly property int inset: width < Theme.px(500) || shortWindow ? Theme.spLg : Theme.pagePadX
    readonly property bool compact: width < Theme.px(490)
    readonly property bool tiny: width < Theme.px(368)
    readonly property bool singleRow: width >= title.implicitWidth + tabs.implicitWidth + actions.implicitWidth
                                      + 2 * inset + 2 * Theme.sp2xl
    readonly property bool showTitle: root.singleRow || !root.compact || root.tiny
    readonly property int rowInset: shortWindow ? Theme.spSm : Theme.px(17)
    readonly property real firstLine: Math.max(actions.implicitHeight, root.showTitle ? title.implicitHeight : 0,
                                                root.singleRow ? tabs.implicitHeight : 0)
    implicitHeight: root.firstLine + 2 * root.rowInset + 1
        + (root.singleRow ? 0 : tabs.implicitHeight + Theme.spSm)

    component CreateButton: Rectangle {
        id: create
        required property string label
        required property string glyph
        property bool preferred: false
        signal activated()
        implicitWidth: inner.implicitWidth + 2 * (root.compact ? Theme.spMd : Theme.spXl)
        implicitHeight: Math.max(Theme.px(36), inner.implicitHeight + 2 * Theme.spSm)
        color: createCA.hovered ? Theme.surfaceCardHover
            : preferred && Style.fills ? Theme.workFill : "transparent"
        radius: Theme.radiusMd
        border.color: createCA.hovered ? Theme.borderStrong : preferred ? Theme.workEdge : Theme.border
        Row {
            id: inner
            anchors.centerIn: parent
            spacing: Theme.spSm
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: create.glyph
                size: Theme.fsMd
                color: create.preferred ? Theme.accentStrong : Theme.textMuted
            }
            Text {
                visible: !root.tiny
                text: create.label
                textFormat: Text.PlainText
                color: Theme.text
                font.family: Theme.fontUi
                font.weight: Theme.fwTitle
                font.pixelSize: Theme.fsSm
            }
        }
        ClickArea {
            id: createCA
            label: create.label
            showTip: root.tiny
            onActivated: create.activated()
        }
    }

    Text {
        id: title
        objectName: "docs-heading"
        visible: root.showTitle
        x: root.inset
        y: root.rowInset + (root.firstLine - height) / 2
        width: Math.max(0, Math.min(implicitWidth, actions.x - x - Theme.spMd))
        elide: Text.ElideRight
        text: I18n.t("siderail.docs")
        textFormat: Text.PlainText
        color: Theme.textStrong
        font.family: Theme.fontDisplay
        font.weight: Theme.fwScreenTitle
        font.pixelSize: root.compact ? Theme.fsXl : Theme.fsScreenTitle
        Accessible.role: Accessible.Heading
    }

    component SectionTab: Rectangle {
        id: tabButton
        required property string label
        required property bool selected
        property int count: -1
        property string glyph: ""
        property alias keyTarget: tabArea
        signal activated()
        implicitWidth: tabRow.implicitWidth + 2 * (root.compact ? Theme.spSm : Theme.spLg)
        implicitHeight: Math.max(Theme.px(32), tabRow.implicitHeight + Theme.spSm)
        radius: Theme.radiusSm
        color: selected ? Theme.segmentSelected : tabArea.hovered ? Theme.rowHighlight : "transparent"
        border.color: selected ? Theme.segmentSelectedLine : "transparent"
        Row {
            id: tabRow
            anchors.centerIn: parent
            spacing: Theme.spSm
            Icon {
                visible: !!tabButton.glyph && !root.compact
                name: tabButton.glyph || "doc"
                size: Theme.fsSm
                anchors.verticalCenter: parent.verticalCenter
                color: tabButton.selected ? Theme.segmentSelectedText : Theme.segmentText
            }
            Text {
                textFormat: Text.PlainText
                text: tabButton.label
                color: tabButton.selected || tabArea.hovered ? Theme.segmentSelectedText : Theme.segmentText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            Text {
                visible: tabButton.count > 0 && !root.compact
                anchors.verticalCenter: parent.verticalCenter
                text: tabButton.count
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: Theme.fsXs
            }
            Icon {
                visible: tabButton.count < 0
                anchors.verticalCenter: parent.verticalCenter
                name: "chevron-down"
                size: Theme.fsSm
                color: Theme.segmentText
            }
        }
        ClickArea {
            id: tabArea
            label: tabButton.label + (tabButton.count > 0 ? " · " + tabButton.count : "")
            role: tabButton.count >= 0 ? Accessible.PageTab : Accessible.Button
            showTip: false
            checkable: tabButton.count >= 0
            checked: tabButton.selected
            onActivated: tabButton.activated()
            Keys.onLeftPressed: root.step(tabButton, -1)
            Keys.onRightPressed: root.step(tabButton, 1)
        }
    }

    function step(from, delta) {
        const choices = [pages, links, more];
        const at = choices[(choices.indexOf(from) + choices.length + delta) % choices.length];
        if (at !== more) at.activated();
        at.keyTarget.forceActiveFocus(Qt.TabFocusReason);
    }

    Rectangle {
        id: tabs
        x: root.singleRow ? title.x + title.width + Theme.sp2xl : root.inset
        y: root.rowInset + (root.singleRow ? (root.firstLine - height) / 2 : root.firstLine + Theme.spSm)
        implicitWidth: tabStrip.implicitWidth + 2 * Theme.spXs
        implicitHeight: tabStrip.implicitHeight + 2 * Theme.spXs
        color: Theme.segmentTrack
        radius: Theme.radiusMd
        Row {
            id: tabStrip
            anchors.centerIn: parent
            spacing: Theme.sp2xs
            SectionTab {
                id: pages
                objectName: "docs-tab-page"
                glyph: "doc"
                label: I18n.t("knowledge.pages")
                count: root.pageCount
                selected: root.tab === "page"
                onActivated: root.selected("page")
            }
            SectionTab {
                id: links
                objectName: "docs-tab-ref"
                glyph: "link"
                label: I18n.t("knowledge.refs")
                count: root.linkCount
                selected: root.tab === "ref"
                onActivated: root.selected("ref")
            }
            SectionTab {
                id: more
                objectName: "docs-tab-more"
                label: root.tab === "snippet" ? I18n.t("knowledge.snippets")
                     : root.tab === "contact" ? I18n.t("knowledge.contacts") : I18n.t("sidebar.more")
                selected: root.tab === "snippet" || root.tab === "contact"
                onActivated: moreMenu.popup(more, 0, more.height)
                AppMenu {
                    id: moreMenu
                    AppMenuItem {
                        objectName: "docs-tab-snippet"
                        text: I18n.t("knowledge.snippets")
                        onTriggered: root.selected("snippet")
                    }
                    AppMenuItem {
                        objectName: "docs-tab-contact"
                        text: I18n.t("knowledge.contacts")
                        onTriggered: root.selected("contact")
                    }
                }
            }
        }
    }

    Row {
        id: actions
        x: root.showTitle ? Math.max(root.inset, root.width - implicitWidth - root.inset) : root.inset
        y: root.rowInset + (root.firstLine - height) / 2
        spacing: Theme.spMd
        CreateButton {
            objectName: "knowledge-new-page"
            label: I18n.t("docs.newPage")
            glyph: "plus"
            preferred: root.tab === "page"
            onActivated: root.newPage()
        }
        CreateButton {
            objectName: "knowledge-new-ref"
            label: I18n.t("docs.addLink")
            glyph: "link"
            preferred: root.tab === "ref"
            onActivated: root.newLink()
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        implicitHeight: 1
        color: Theme.border
    }
}
