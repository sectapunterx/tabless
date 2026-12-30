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
            if (labels.has(user.name)) repeated.add(user.name);
            labels.add(user.name);
        }
        return repeated;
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
        readonly property string identity: {
            if (who.modelData.unassign) return "";
            const email = String(who.modelData.email || "");
            const id = String(who.modelData.id || "");
            return [email, !email || list.duplicates.has(who.name) ? id : ""]
                .filter((part, i, all) => !!part && part !== who.name && all.indexOf(part) === i).join(" · ");
        }
        objectName: list.namePrefix + who.index
        width: list.width - Theme.spSm
        implicitHeight: whoRow.implicitHeight + 2 * Theme.spSm
        radius: Theme.radiusSm
        color: who.index === list.selection ? Theme.rowHighlight : whoCA.hovered ? Theme.panel2 : "transparent"
        border.width: who.index === list.selection ? 1 : 0
        border.color: Theme.focusRing
        ColumnLayout {
            id: whoRow
            anchors.fill: parent
            anchors.leftMargin: Theme.spSm
            anchors.rightMargin: Theme.spSm
            spacing: Theme.sp2xs
            Text {
                Layout.fillWidth: true
                text: who.name
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: who.modelData.unassign ? Theme.textMuted : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            Text {
                Layout.fillWidth: true
                visible: !!who.identity
                text: who.identity
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
        }
        ClickArea {
            id: whoCA
            label: [who.name, who.identity].filter(Boolean).join(" · ")
            showTip: false
            activeFocusOnTab: false
            onActivated: list.chosen(who.index)
        }
    }
}
