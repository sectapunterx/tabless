import QtQuick
import TodoCpp

// The document is readable in its first frame. Wide layouts keep a short
// directional cue. In a narrow window the sidebar also folds to make room,
// so the panel opens directly at its final position.
Item {
    id: arrival
    visible: false

    required property Item target
    property bool shown: false
    readonly property Translate shift: Translate { x: 0 }
    readonly property bool stationary: Theme.reducedMotion
        || (!!arrival.target && Theme.taskNarrowAt(arrival.target.Window.window?.width || 0))

    function reset() {
        slide.stop();
        arrival.shift.x = 0;
    }
    onStationaryChanged: if (stationary) reset()
    onShownChanged: {
        reset();
        if (arrival.shown && !arrival.stationary) slide.start();
    }

    NumberAnimation {
        id: slide
        target: arrival.shift
        property: "x"
        from: Theme.panelShift
        to: 0
        duration: Theme.durTap
        easing.type: Theme.easeEnter
    }
}
