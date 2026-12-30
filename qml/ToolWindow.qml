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
    property Window _openedFrom: null
    signal toolDismissing()
    onClosing: if (tool.visible) tool.toolDismissing()
    // Returning after an explicit dismissal must not restore a hidden main
    // window when the tool was summoned over another application.
    function dismissTool() : void {
        if (!tool.visible) return;
        const origin = tool.active ? tool._openedFrom : null;
        tool.toolDismissing();
        if (tool) tool.hide();
        if (origin && origin.visible && origin.visibility !== Window.Minimized)
            origin.requestActivate();
    }
    Shortcut {
        context: Qt.WindowShortcut
        sequences: Qt.platform.os === "windows" ? ["Ctrl+W", "Ctrl+F4"] : [StandardKey.Close]
        enabled: tool.visible
        autoRepeat: false
        onActivated: tool.dismissTool()
    }
    // A native tool window receives mouse navigation independently of Main.
    // CaptureWindow has a specialised router for its nested draft prompts.
    property bool handlesBackButton: false
    KeyRouter {
        id: toolKeys
        objectName: "tool-keys"
        window: tool
        enabled: tool.visible && !tool.handlesBackButton
        onNavButton: direction => { if (direction < 0) toolKeys.sendEscape(); }
    }
    required property int preferredWidth
    required property int preferredHeight
    property rect _area: Qt.rect(0, 0, 0, 0)
    width: _area.width > 0 ? Math.min(_area.width, preferredWidth) : preferredWidth
    height: _area.height > 0 ? Math.min(_area.height, preferredHeight) : preferredHeight

    function positionForHost(fraction: real, inset: int) : void {
        if (!tool.visible) tool._openedFrom = tool.hostWindow && tool.hostWindow.active ? tool.hostWindow : null;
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
