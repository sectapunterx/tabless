import QtQuick
import TodoCpp

// The Tabless underline motif (APP-280): a short lavender bar under the start
// of a label — the active sidebar section, the active note, the keyboard
// cursor on a card or row. Not a link underline (links are thin and grey)
// and not a box. Place it under the text it marks:
//
//   CursorBar { anchors.left: label.left; anchors.top: label.bottom; shown: isActive }
Rectangle {
    id: bar
    property bool shown: true
    // A tab or a settings section underlines its whole label instead.
    property bool full: false
    property Item target: null

    visible: shown
    width: full && target ? target.width : Theme.cursorBarW
    height: Theme.cursorBarH
    radius: height / 2
    color: Theme.focusRing
    onShownChanged: {
        if (shown && !Theme.reducedMotion) {
            enterAnim.restart();
        } else {
            enterAnim.stop();
            bar.opacity = 1;
            bar.scale = 1;
        }
    }
    ParallelAnimation {
        id: enterAnim
        NumberAnimation { target: bar; property: "opacity"; from: 0; to: 1; duration: Theme.durTap; easing.type: Theme.easeEnter }
        NumberAnimation { target: bar; property: "scale"; from: 0.75; to: 1; duration: Theme.durTap; easing.type: Theme.easeEnter }
    }
}
