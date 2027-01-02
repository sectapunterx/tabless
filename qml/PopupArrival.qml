import QtQuick
import TodoCpp

// How a popup arrives (APP-175). A dialog carries more than a menu, so it
// moves at move speed and grows from just under its size while it fades
// in; a picker or a suggestion list only fades in at pop speed. No
// overshoot. Put one inside the popup:
//
//   PopupArrival { popup: root }                  // a dialog
//   PopupArrival { popup: picker; dialog: false } // a small popup
//
// Not an `enter:` transition on purpose: Qt holds `opened` false until a
// transition ends, and the code asks `opened` everywhere (which popup is
// on top, whether a press fell beside it, which capture to switch away
// from). This plays on the popup while it is already open, so keys, focus
// and `opened` are live from the first frame. A dialog closes at once.
//
// The growth is a Scale transform on the popup's own item, never
// `popup.scale`: Qt places a centred popup from its scaled size and does
// not place it again when the scale returns to 1, so a dialog that grew
// from 0.94 stayed 3 % of its size right and down of the centre and ran
// past the window edge (A6-13).
ParallelAnimation {
    id: arrival

    // A Popup or a Dialog, from either Controls import: `var`, as the two
    // namespaces type-check as different classes.
    required property var popup
    property bool dialog: true
    // Quick input needs a readable first frame. Keep the return cue on close.
    property bool immediate: false
    property Item origin: null

    readonly property Connections _watch: Connections {
        target: arrival.popup
        function onAboutToShow() {
            arrival.stop();
            arrival.origin = null;
            if (Theme.motion === 0) { arrival._rest(); return; }
            const anchor = arrival.popup.parent;
            const win = anchor ? anchor.Window.window : null;
            if (win && typeof win.markReturn === "function") {
                // A picker parented to its actual control has a meaningful
                // origin. Never highlight an entire overlay or page.
                if (arrival.dialog) arrival.origin = win.dialogOrigin();
                else if (anchor.width > 0 && anchor.height > 0 && anchor.width < win.width / 2 && anchor.height <= Theme.px(72))
                    arrival.origin = anchor;
            }
            if (arrival.immediate) { arrival._rest(); return; }
            arrival._install();
            arrival.popup.opacity = 0;
            arrival.grow = arrival.dialog ? Theme.dialogScaleFrom : 1;
            arrival.lift = arrival.dialog ? 0 : 1;
            arrival.start();
        }
        function onOpened() {
            if (!arrival.immediate && Theme.motion > 0) arrival._install();
        }
        function onAboutToHide() { arrival.stop(); arrival._rest(); }
        function onClosed() {
            const item = arrival.origin;
            arrival.origin = null;
            if (!item) return;
            Qt.callLater(function() {
                const win = item ? item.Window.window : null;
                if (win && typeof win.markReturn === "function") win.markReturn(item, "");
            });
        }
    }
    function _rest() { arrival.popup.opacity = 1; arrival.grow = 1; arrival.lift = 1; }

    // The size and subtle vertical lift the dialog animates through, 1 at rest.
    property real grow: 1
    property real lift: 1
    readonly property Scale _scale: Scale {
        origin.x: arrival.popup ? arrival.popup.width / 2 : 0
        origin.y: arrival.popup ? arrival.popup.height / 2 : 0
        xScale: arrival.grow
        yScale: arrival.grow
    }
    readonly property Translate _lift: Translate {
        y: arrival.dialog ? Math.round(Theme.spSm * (1 - arrival.lift) * Theme.motion) : 0
    }
    // The popup's item is the parent of its content item; the transforms
    // go on it once, next to any it already carries.
    function _install() {
        const content = arrival.popup ? arrival.popup.contentItem : null;
        const item = content ? content.parent : null;
        if (!item)
            return;
        const list = [];
        let hasScale = false;
        let hasLift = false;
        for (let i = 0; i < item.transform.length; ++i) {
            if (item.transform[i] === arrival._scale) hasScale = true;
            if (item.transform[i] === arrival._lift) hasLift = true;
            list.push(item.transform[i]);
        }
        if (!hasScale) list.push(arrival._scale);
        if (!hasLift) list.push(arrival._lift);
        if (!hasScale || !hasLift) item.transform = list;
    }

    NumberAnimation {
        target: arrival.popup; property: "opacity"; to: 1
        duration: arrival.dialog ? Theme.durMove : Theme.durPop
        easing.type: Theme.easeEnter
    }
    NumberAnimation {
        target: arrival; property: "grow"; to: 1
        duration: arrival.dialog ? Theme.durMove : Theme.durPop
        easing.type: Theme.easeEnter
    }
    NumberAnimation {
        target: arrival; property: "lift"; to: 1
        duration: arrival.dialog ? Theme.durMove : Theme.durPop
        easing.type: Theme.easeEnter
    }
}
