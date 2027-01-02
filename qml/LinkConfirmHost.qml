pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// The confirmation belongs to the originating editor and window. Every
// Markdown surface uses the same policy, but normal reading needs no dialog.
Loader {
    id: host
    active: false
    visible: false
    source: "LinkConfirmDialog.qml"

    function openLink(url: string) {
        if (!url) return;
        host.active = true;
        const dialog = host.item as LinkConfirmDialog;
        if (dialog) dialog.openLink(url);
    }
}
