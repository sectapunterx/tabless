import QtQuick
import QtQuick.Window
import TodoCpp

// The global capture hotkeys fired while heap is not the focused window. The
// capture popups come up in a small window of their own, over whatever the
// user is doing, and the main window stays where it was — minimized, in the
// tray or behind other apps. Esc, a save or clicking away puts it away again.
ToolWindow {
    id: cap
    objectName: "capture-window"
    preferredWidth: Theme.px(680)
    preferredHeight: Theme.px(520)

    // Forwarded from either popup: what was just created.
    signal captured(string title, string body, string taskId, var receipt)
    // A "seen this before" hint was clicked (APP-159): heap opens the place.
    signal seenBeforeActivated(var hit)
    signal openTaskRequested(string id)
    signal switchToFullRequested(string text, string statusId, string pickedProfileId, var options)

    readonly property bool busy: task.opened || note.opened
    property bool _wasActive: false

    // `mode` is "task" or "note". A second press while it is up switches to the
    // other popup, or just brings the same one forward — reopening would wipe
    // what has been typed so far.
    function summon(mode) {
        const want = mode === "note" ? note : task;
        const other = mode === "note" ? task : note;
        if (other.opened) other.close();
        if (!cap.visible) {
            cap.positionForHost(0.18, 0);
            cap._wasActive = false;
            cap.show();
        }
        cap.raise();
        cap.requestActivate();
        if (!want.opened) want.open();
    }

    function _maybeHide() {
        if (!cap.busy) cap.hide();
    }

    // Clicking away counts as dismissing it — the task popup's
    // CloseOnPressOutside, for a click that lands outside the window. A note
    // with text in it stays: it has no undo, so it waits for Esc or
    // Ctrl+Enter (Enter is a new line in both popups, APP-209).
    onActiveChanged: {
        if (cap.active) {
            cap._wasActive = true;
            return;
        }
        if (!cap._wasActive || !cap.visible) return;
        if (task.opened) task.close();
        if (note.opened && !note.hasText) note.close();
    }

    QuickCapturePopup {
        id: task
        objectName: "capture-task"
        standalone: true
        onClosed: Qt.callLater(cap._maybeHide)
        onCaptured: (title, body, taskId) => cap.captured(title, body, taskId, ({}))
        onOpenTaskRequested: (id) => cap.openTaskRequested(id)
        onSwitchToFullRequested: (text, statusId, pickedProfileId, options) =>
            cap.switchToFullRequested(text, statusId, pickedProfileId, options)
        onSeenBeforeActivated: (hit) => {
            task.close();
            cap.seenBeforeActivated(hit);
        }
    }
    QuickCaptureNotesPopup {
        id: note
        objectName: "capture-note"
        standalone: true
        onClosed: Qt.callLater(cap._maybeHide)
        onCaptured: (title, body, taskId, receipt) => cap.captured(title, body, taskId, receipt)
    }
}
