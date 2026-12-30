import QtQuick
import QtQuick.Layouts
import TodoCpp

// The button row of a Controls Dialog: buttons pushed right, the dialog's
// inset around them (design audit DES-24). A RowLayout set as `footer` took
// no margins at all — `Layout.margins` does nothing there — so its buttons
// sat on the dialog's edge. Put the buttons inside, secondary first.
Item {
    id: foot
    default property alias buttons: row.data
    // The gap above the buttons; the small-dialog template keeps them
    // close under the last field (X-Dlg-Small).
    property int topGap: Theme.inset
    property int inset: Theme.inset
    implicitHeight: row.implicitHeight + foot.topGap + foot.inset
    implicitWidth: row.implicitWidth + 2 * foot.inset
    GridLayout {
        id: row
        anchors.right: parent.right
        anchors.rightMargin: foot.inset
        anchors.top: parent.top
        anchors.topMargin: foot.topGap
        readonly property real room: Math.max(0, foot.width - 2 * foot.inset)
        readonly property bool wrap: {
            let needed = 0;
            for (const action of row.children) {
                if (!action.visible) continue;
                needed += action.implicitWidth + (needed > 0 ? columnSpacing : 0);
            }
            return room > 0 && needed > room;
        }
        columnSpacing: Theme.spMd
        rowSpacing: Theme.spSm
        columns: wrap ? 1 : Math.max(1, children.length)
        width: Math.min(room, implicitWidth)
    }
}
