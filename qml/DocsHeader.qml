pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// Creation is independent of the current tab. The smaller catalogues stay
// reachable from the same place without competing with pages and links.
GridLayout {
    id: root
    objectName: "docs-header"
    property string tab: "page"
    property int pageCount: 0
    property int linkCount: 0
    signal selected(string kind)
    signal newPage()
    signal newLink()
    property bool shortWindow: false
    // At laptop height the tabs and actions share a line when the actual
    // translated labels fit. A wider desktop keeps its separate heading.
    readonly property bool singleRow: shortWindow && width >= tabs.implicitWidth + actions.implicitWidth + 2 * inset + Theme.spXl
    readonly property int inset: width < Theme.px(500) || shortWindow ? Theme.spLg : Theme.px(24)
    readonly property bool compact: width < Theme.px(480)
    columns: singleRow ? 2 : 1
    columnSpacing: 0
    rowSpacing: 0

    component CreateButton: Rectangle {
        id: create
        required property string label
        required property string glyph
        signal activated()
        implicitWidth: inner.implicitWidth + 2 * (root.compact ? Theme.spSm : root.shortWindow ? Theme.spLg : Theme.spXl)
        implicitHeight: Math.max(Theme.px(36), inner.implicitHeight + 2 * Theme.spSm)
        color: createCA.hovered ? Theme.panel2 : Theme.panel
        radius: Theme.radiusMd
        border.color: createCA.hovered ? Theme.borderStrong : Theme.border
        Row {
            id: inner
            anchors.centerIn: parent
            spacing: Theme.spSm
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: create.glyph
                size: Theme.px(16)
                color: Theme.accentStrong
            }
            Text {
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
            showTip: false
            onActivated: create.activated()
        }
    }

    GridLayout {
        Layout.row: 0
        Layout.column: root.singleRow ? 1 : 0
        Layout.fillWidth: !root.singleRow
        Layout.alignment: root.singleRow ? Qt.AlignRight : Qt.AlignLeft
        Layout.leftMargin: root.singleRow ? 0 : root.inset
        Layout.rightMargin: root.inset
        Layout.topMargin: root.shortWindow ? Theme.spSm : Theme.sp2xl
        Layout.bottomMargin: root.shortWindow ? Theme.spSm : Theme.spMd
        columns: root.compact ? 1 : 2
        rowSpacing: Theme.spMd
        Text {
            objectName: "docs-heading"
            visible: !root.singleRow && !(root.compact && root.shortWindow)
            Layout.fillWidth: true
            text: I18n.t("siderail.docs")
            textFormat: Text.PlainText
            color: Theme.text
            font.family: Theme.fontDisplay
            font.weight: Theme.fwHeading
            font.pixelSize: Theme.px(24)
            Accessible.role: Accessible.Heading
        }
        Row {
            id: actions
            Layout.alignment: root.singleRow ? Qt.AlignRight : Qt.AlignLeft
            spacing: Theme.spMd
            CreateButton {
                objectName: "knowledge-new-page"
                label: I18n.t("docs.newPage")
                glyph: "plus"
                onActivated: root.newPage()
            }
            CreateButton {
                objectName: "knowledge-new-ref"
                label: I18n.t("docs.addLink")
                glyph: "link"
                onActivated: root.newLink()
            }
        }
    }

    component SectionTab: Item {
        id: tabButton
        required property string label
        required property bool selected
        property int count: -1
        signal activated()
        implicitWidth: tabRow.implicitWidth
        implicitHeight: root.singleRow ? Theme.px(36) + 2 * Theme.spSm : Theme.px(42)
        Row {
            id: tabRow
            anchors.centerIn: parent
            spacing: Theme.spSm
            Text {
                textFormat: Text.PlainText
                text: tabButton.label
                color: tabButton.selected || tabArea.hovered ? Theme.accentStrong : Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.weight: tabButton.selected ? Theme.fwHeading : Theme.fwBody
            }
            Text {
                visible: tabButton.count >= 0
                anchors.verticalCenter: parent.verticalCenter
                text: tabButton.count
                color: Theme.textDim
                font.family: Theme.fontUi
                font.features: Theme.tabularNums
                font.pixelSize: Theme.fsXs
            }
            Icon {
                visible: tabButton.count < 0
                anchors.verticalCenter: parent.verticalCenter
                name: "chevron-down"
                size: Theme.px(14)
                color: Theme.textDim
            }
        }
        Rectangle {
            visible: tabButton.selected
            anchors.bottom: parent.bottom
            width: parent.width
            height: Theme.px(2)
            color: Theme.accent
        }
        ClickArea {
            id: tabArea
            label: tabButton.label
            role: tabButton.count >= 0 ? Accessible.PageTab : Accessible.Button
            showTip: false
            checkable: tabButton.count >= 0
            checked: tabButton.selected
            onActivated: tabButton.activated()
        }
    }

    Row {
        id: tabs
        Layout.alignment: Qt.AlignLeft
        Layout.row: root.singleRow ? 0 : 1
        Layout.column: 0
        Layout.leftMargin: root.inset
        spacing: root.compact || root.shortWindow ? Theme.spLg : Theme.px(24)
        SectionTab {
            objectName: "docs-tab-page"
            label: I18n.t("knowledge.pages")
            count: root.pageCount
            selected: root.tab === "page"
            onActivated: root.selected("page")
        }
        SectionTab {
            objectName: "docs-tab-ref"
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
    Rectangle {
        Layout.row: root.singleRow ? 1 : 2
        Layout.column: 0
        Layout.columnSpan: root.columns
        Layout.fillWidth: true
        implicitHeight: 1
        color: Theme.border
    }
}
