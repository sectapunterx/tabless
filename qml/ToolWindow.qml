pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Separate native tools stay above the current app without restoring the
// main window. On Windows, a transient child would bring up its owner too.
Window {
    id: tool
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    transientParent: null
    color: "transparent"
    title: Brand.name
    visible: false

    property Window hostWindow: null
    required property int preferredWidth
    required property int preferredHeight
    property rect _area: Qt.rect(0, 0, 0, 0)
    width: _area.width > 0 ? Math.min(_area.width, preferredWidth) : preferredWidth
    height: _area.height > 0 ? Math.min(_area.height, preferredHeight) : preferredHeight

    function positionForHost(fraction: real, inset: int) : void {
        if (tool.hostWindow && tool.hostWindow.screen) tool.screen = tool.hostWindow.screen;
        // The QML screen wrapper doesn't expose QScreen.availableGeometry.
        // Query the work area, including its origin, on every activation.
        const area = WindowPlacement.workArea(tool.hostWindow || tool);
        if (!area.width || !area.height) return;
        tool._area = area;
        tool.x = area.x + Math.round((area.width - tool.width) / 2);
        const top = Math.round(area.height * fraction) + inset;
        tool.y = area.y + Math.max(0, Math.min(top, area.height - tool.height));
    }

    // A task change, checklist or zoom can grow a visible tool. Keep its
    // controls reachable without recentering a pill the user has dragged.
    function fitVisibleTool() : void {
        if (!tool.visible) return;
        const area = WindowPlacement.workArea(tool);
        if (!area.width || !area.height) return;
        const x0 = Math.max(area.x, Math.min(tool.x, area.x + area.width - tool.width));
        const y0 = Math.max(area.y, Math.min(tool.y, area.y + area.height - tool.height));
        if (tool.x !== x0) tool.x = x0;
        if (tool.y !== y0) tool.y = y0;
    }
    onWidthChanged: tool.fitVisibleTool()
    onHeightChanged: tool.fitVisibleTool()
}
