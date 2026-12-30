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
    property bool _reflow: false
    readonly property real uiScale: Theme.scale
    function scheduleReveal() {
        if (!visible || _reflow) return;
        _reflow = true;
        Qt.callLater(view.revealAfterResize);
    }
    // ScrollFeel writes contentY directly, so moving can stay false even
    // during a wheel gesture. Sample it after pending geometry changes.
    function recordScroll() {
        if (_reflow || !visible || currentIndex < 0 || !currentItem) return;
        const row = currentItem;
        _scrolledAway = row.y + row.height <= contentY || row.y >= contentY + height;
    }
    onCurrentIndexChanged: { _scrolledAway = false; scheduleReveal(); }
    onVisibleChanged: { _scrolledAway = false; scheduleReveal(); }
    onContentYChanged: if (visible && !_reflow) Qt.callLater(view.recordScroll)
    function revealAfterResize() {
        _reflow = false;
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
