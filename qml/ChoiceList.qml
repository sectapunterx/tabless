import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

// A chooser keeps its keyboard cursor in view when the popup is resized
// or its rows are rescaled. An explicit scroll away from that cursor lasts
// until the user moves the cursor or opens the chooser again.
ListView {
    id: view
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    // A type-ahead jump can cross thousands of rows. The default focus
    // animation leaves Enter acting on a row still far outside the viewport.
    highlightMoveDuration: 0
    highlightResizeDuration: 0
    ScrollBar.vertical: ThinScrollBar { id: bar; cue: true }

    function pageStep() {
        const h = currentItem && currentItem.height > 0 ? currentItem.height : Theme.px(32);
        return Math.max(1, Math.floor(height / (h + spacing)) - 1);
    }
    function destination(key, length) {
        const last = (length === undefined ? count : length) - 1;
        if (last < 0) return -1;
        if (key === Qt.Key_Home) return 0;
        if (key === Qt.Key_End) return last;
        const step = key === Qt.Key_PageUp ? -pageStep() : pageStep();
        return Math.max(0, Math.min(last, currentIndex + step));
    }

    property bool _scrolledAway: false
    readonly property real uiScale: Theme.scale

    // A pending resize must not undo the next wheel step. ScrollFeel writes
    // contentY directly, and a geometry update can also change contentY, so
    // remember the gesture itself. Leave scrolling to the normal handler.
    WheelHandler {
        target: null
        blocking: false
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        acceptedModifiers: Qt.NoModifier
        onWheel: event => {
            event.accepted = false;
            const dy = event.pixelDelta.y || event.angleDelta.y;
            if ((dy < 0 && !view.atYEnd) || (dy > 0 && !view.atYBeginning))
                view._scrolledAway = true;
        }
    }
    onContentYChanged: {
        if (visible && (bar.pressed || dragging || ScrollFeel.autoscrolling))
            _scrolledAway = true;
    }
    onCurrentIndexChanged: { _scrolledAway = false; scheduleReveal(); }
    onVisibleChanged: { _scrolledAway = false; scheduleReveal(); }
    function scheduleReveal() {
        if (visible) Qt.callLater(view.revealAfterResize);
    }
    function revealAfterResize() {
        if (!visible || _scrolledAway || moving || bar.pressed || height <= 0
                || currentIndex < 0 || currentIndex >= count) return;
        forceLayout();
        const row = currentItem;
        if (!row || row.y < contentY || row.y + row.height > contentY + height)
            positionViewAtIndex(currentIndex, ListView.Contain);
    }
    onWidthChanged: scheduleReveal()
    onHeightChanged: scheduleReveal()
    onUiScaleChanged: scheduleReveal()
}
