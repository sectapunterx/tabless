pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import TodoCpp

// The dialog's actions stay in the footer. On a low screen or a larger
// text scale, bring the active field into the visible part of the form.
Flickable {
    id: body
    default property alias fields: column.data
    property alias columnSpacing: column.spacing
    property real scrollInset: interactive ? Theme.spMd : 0
    implicitHeight: column.implicitHeight
    contentHeight: column.implicitHeight
    contentWidth: width
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: contentHeight > height
    QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
    ColumnLayout {
        id: column
        width: Math.max(0, body.width - body.scrollInset)
        spacing: Theme.spMd
    }
    function revealFocus() {
        if (!body.visible || !body.Window.window || body.height <= 0) return;
        const field = body.Window.window.activeFocusItem;
        let item = field;
        while (item && item !== column) item = item.parent;
        if (!item || !field) return;
        const top = field.mapToItem(column, 0, 0).y;
        const bottom = top + field.height + Theme.spSm;
        const desired = top < body.contentY || field.height > body.height ? top - Theme.spSm
            : bottom > body.contentY + body.height ? bottom - body.height : body.contentY;
        body.contentY = Math.max(0, Math.min(body.contentHeight - body.height, desired));
    }
    Connections {
        target: body.Window.window
        enabled: body.visible
        function onActiveFocusItemChanged() { Qt.callLater(body.revealFocus); }
    }
    onContentHeightChanged: if (visible) Qt.callLater(body.revealFocus)
    onHeightChanged: if (visible) Qt.callLater(body.revealFocus)
    function scrollPage(event) {
        if (!interactive || event.modifiers || (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown)) return;
        contentY = Math.max(0, Math.min(contentHeight - height, contentY + (event.key === Qt.Key_PageDown ? 1 : -1) * height * 0.8));
        event.accepted = true;
    }
    Keys.onPressed: event => body.scrollPage(event)
}
