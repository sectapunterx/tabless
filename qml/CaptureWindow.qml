pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import TodoCpp
import "PopupStack.js" as PopupStack

// The global capture hotkeys fired while Tabless is not the focused window. The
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
    // A "seen this before" hint was clicked (APP-159): Tabless opens the place.
    signal seenBeforeActivated(var hit)
    signal openTaskRequested(string id)
    signal switchToFullRequested(string text, string statusId, string pickedProfileId, var options)

    // A global shortcut needs one editor immediately. Keep its draft and
    // focus history for the next summon, without creating the other editor.
    readonly property QuickCapturePopup taskPopup: taskLoader.item as QuickCapturePopup
    readonly property QuickCaptureNotesPopup notePopup: noteLoader.item as QuickCaptureNotesPopup
    readonly property bool busy: Boolean(cap.taskPopup?.visible || cap.notePopup?.visible)
    property bool _wasActive: false

    // `mode` is "task" or "note". A second press while it is up switches to the
    // other popup, or just brings the same one forward — reopening would wipe
    // what has been typed so far.
    function summon(mode) {
        const isNote = mode === "note";
        if (isNote) noteLoader.active = true;
        else taskLoader.active = true;
        const want = isNote ? cap.notePopup : cap.taskPopup;
        if (!want) return;
        const other = isNote ? cap.taskPopup : cap.notePopup;
        if (other?.visible) other.close();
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
        if (cap.taskPopup?.visible) cap.taskPopup.close();
        if (cap.notePopup?.visible) cap.notePopup.close();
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
            if (cap.notePopup && PopupStack.isTopmost(cap.notePopup, cap.Overlay.overlay)) cap.notePopup.dismissTop();
            else captureKeys.sendEscape();
        }
    }

    Loader {
        id: taskLoader
        anchors.fill: parent
        active: false
        sourceComponent: QuickCapturePopup {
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
    }
    Loader {
        id: noteLoader
        anchors.fill: parent
        active: false
        sourceComponent: QuickCaptureNotesPopup {
            objectName: "capture-note"
            standalone: true
            onClosed: Qt.callLater(cap._maybeHide)
            onCaptured: (title, body, taskId, receipt) => cap.captured(title, body, taskId, receipt)
        }
    }
}
