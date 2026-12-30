pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Main-window buttons, shortcuts, widgets and context menus share one
// confirmation. Keep it with the window, not a row that can be recycled.
QtObject {
    id: timers
    property TimerSwitchDialog prompt: null
    // A widget can live in QQuickView as well as an ApplicationWindow.
    // The QML Window type only accepts the latter subclass here.
    property var host: null
    readonly property Component factory: Component {
        TimerSwitchDialog { objectName: "task-switch-timer" }
    }
    function request(window: var, id: string, allowPause: bool) {
        if (!window || !window.contentItem || !id || (timers.prompt && timers.prompt.visible)) return;
        if (!timers.prompt || timers.host !== window) {
            if (timers.prompt) timers.prompt.destroy();
            timers.host = window;
            timers.prompt = timers.factory.createObject(window.contentItem) as TimerSwitchDialog;
        }
        if (timers.prompt) timers.prompt.start(id, allowPause);
    }
}
