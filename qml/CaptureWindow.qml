import QtQuick
import QtQuick.Window
import QtQuick.Controls
import TodoCpp
import "PopupStack.js" as PopupStack

// The global capture hotkeys fired while heap is not the focused window. The
// capture popups come up in a small window of their own, over whatever the
// user is doing, and the main window stays where it was — minimized, in the
// tray or behind other apps. Esc, a save or clicking away puts it away again.
ToolWindow {
    id: cap
    handlesBackButton: true
    objectName: "capture-window"
    preferredWidth: Theme.px(680)
    preferredHeight: Theme.px(520)

    // Forwarded from either popup: what was just created.
    signal captured(string title, string body, string taskId, var receipt)
    // A "seen this before" hint was clicked (APP-159): heap opens the place.
    signal seenBeforeActivated(var hit)
    signal openTaskRequested(string id)
    signal switchToFullRequested(string text, string statusId, string pickedProfileId, var options)

    readonly property bool busy: task.visible || note.visible
    property bool _wasActive: false

    // `mode` is "task" or "note". A second press while it is up switches to the
    // other popup, or just brings the same one forward — reopening would wipe
    // what has been typed so far.
    function summon(mode) {
        const want = mode === "note" ? note : task;
        const other = mode === "note" ? task : note;
        if (other.visible) other.close();
        if (!cap.visible) {
            cap.positionForHost(0.18, 0);
            cap._wasActive = false;
            cap.show();
        }
        cap.raise();
        cap.requestActivate();
        if (!want.visible) want.open();
    }

    function _maybeHide() {
        if (!cap.busy) cap.hide();
    }

    // Both popups persist before hiding. Leaving one alive while the main
    // window resumes its draft lets the older copy overwrite the newer one.
    function dismissCapture() {
        if (task.visible) task.close();
        if (note.visible) note.close();
    }
    onToolDismissing: cap.dismissCapture()
    onActiveChanged: {
        if (cap.active) {
            cap._wasActive = true;
            return;
        }
        if (!cap._wasActive || !cap.visible) return;
        cap.dismissCapture();
    }

    // The main router belongs to Main's QQuickWindow. A standalone capture
    // owns its own Back key, including any menu or picker over the editor.
    KeyRouter {
        id: captureKeys
        objectName: "capture-keys"
        window: cap
        enabled: cap.visible && cap.busy
        onNavButton: direction => {
            if (direction > 0) return;
            if (PopupStack.isTopmost(note, cap.Overlay.overlay)) note.dismissTop();
            else captureKeys.sendEscape();
        }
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
