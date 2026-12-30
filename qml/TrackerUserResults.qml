pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp

// One result list for the ticket form and assignee picker. A display name
// alone is not a unique identifier, even inside a single Jira project.
ListView {
    id: list
    required property var users
    required property string namePrefix
    property int selection: -1
    signal chosen(int index)

    readonly property var duplicates: {
        const labels = new Set();
        const repeated = new Set();
        for (const user of list.users) {
            const label = String(user.name || "").trim().toLowerCase();
            if (labels.has(label)) repeated.add(label);
            labels.add(label);
        }
        return repeated;
    }

    function identityFor(user, name) {
        if (user.unassign) return "";
        const email = String(user.email || "");
        const id = String(user.id || "");
        return [email, !email || list.duplicates.has(name.trim().toLowerCase()) ? id : ""]
            .filter((part, i, all) => !!part && part !== name && all.indexOf(part) === i).join(" · ");
    }
    readonly property string currentLabel: {
        const user = list.users[list.selection];
        if (!user) return "";
        const name = String(user.name || user.id || "");
        return [name, list.identityFor(user, name)].filter(Boolean).join(" · ");
    }

    function moveBy(d) {
        if (list.users.length === 0) return;
        list.selection = Math.max(0, Math.min(list.users.length - 1, list.selection + d));
        list.positionViewAtIndex(list.selection, ListView.Contain);
    }
    function movePage(direction) {
        if (!list.users.length || list.height <= 0) return;
        const edge = list.indexAt(1, list.contentY + (direction > 0 ? list.height - 1 : 1));
        // A partly visible entry still belongs to the next page. Keep it
        // in view instead of jumping over it when changing pages.
        const next = edge >= 0 ? (edge === list.selection ? edge + direction : edge)
                              : direction > 0 ? list.users.length - 1 : 0;
        list.selection = Math.max(0, Math.min(list.users.length - 1, next));
        list.positionViewAtIndex(list.selection, direction > 0 ? ListView.Beginning : ListView.End);
    }


    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: list.users
    currentIndex: list.selection
    keyNavigationEnabled: false
    highlightMoveDuration: 0
    ScrollBar.vertical: ThinScrollBar {}
    delegate: Rectangle {
        id: who
        required property var modelData
        required property int index
        readonly property string name: String(who.modelData.name || who.modelData.id || "")
        readonly property string identity: list.identityFor(who.modelData, who.name)
        objectName: list.namePrefix + who.index
        width: Math.max(0, list.width - Theme.spSm)
        implicitHeight: whoRow.implicitHeight + 2 * Theme.spSm
        radius: Theme.radiusSm
        color: who.index === list.selection ? Theme.accentSoft : whoCA.hovered ? Theme.rowHighlight : "transparent"
        border.width: who.index === list.selection ? 1 : 0
        border.color: Theme.focusRing
        RowLayout {
            id: whoRow
            anchors.fill: parent
            anchors.leftMargin: Theme.spSm
            anchors.rightMargin: Theme.spSm
            spacing: Theme.spMd
            AuthorAvatar {
                visible: !who.modelData.unassign && who.width >= Theme.px(220)
                personName: who.name
                surface: who.color
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.sp2xs
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: who.name
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: who.modelData.unassign ? Theme.textMuted : Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: !!who.identity
                    text: who.identity
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
        }
        ClickArea {
            id: whoCA
            label: [who.name, who.identity].filter(Boolean).join(" · ")
            role: Accessible.ListItem
            Accessible.selected: who.index === list.selection
            showTip: false
            activeFocusOnTab: false
            onActivated: list.chosen(who.index)
        }
    }
}
