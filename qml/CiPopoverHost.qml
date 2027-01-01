pragma ComponentBehavior: Bound

import QtQuick
import TodoCpp

// The pipeline reader owns a log view and a task panel. Local boards and
// empty workspaces should not pay for either when the user has no CI.
Loader {
    id: host
    active: false
    visible: false
    source: "CiPopover.qml"
    readonly property CiPopover popup: host.item as CiPopover
    readonly property bool showing: !!host.popup && host.popup.visible

    function openAt(anchor, taskId) {
        if (!anchor || !taskId) return false;
        host.active = true;
        if (!host.popup) return false;
        host.popup.openAt(anchor, taskId);
        return true;
    }

    function close() {
        if (host.popup) host.popup.close();
    }
}
