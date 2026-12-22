// Thin translucent scrollbar that mirrors the design prototype's
// styles.css scrollbar treatment (6-8px thumb, fades when idle).
// Use as: ScrollBar.vertical: ThinScrollBar {}
import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

ScrollBar {
    id: sb
    policy: ScrollBar.AsNeeded
    minimumSize: 0.06
    implicitWidth: 10
    implicitHeight: 10
    // A list whose last rows are off-screen says so at rest (SCALE-1/2):
    // with the thumb hidden until hover, a clipped nav row read as the
    // end of the list. Off by default — most scroll areas show their
    // overflow in their content.
    property bool cue: false
    readonly property bool overflowing: sb.size > 0 && sb.size < 1
    // ScrollFeel animates contentY directly, which does not always set
    // ScrollBar.active; wake briefly whenever position moves.
    property bool _wake: false
    onPositionChanged: {
        if (sb.overflowing) {
            sb._wake = true;
            wakeTimer.restart();
        }
    }
    Timer {
        id: wakeTimer
        interval: 950
        onTriggered: sb._wake = false
    }

    contentItem: Item {
        implicitWidth: 10
        implicitHeight: 10

        Rectangle {
            anchors.centerIn: parent
            width: sb.orientation === Qt.Vertical ? (sb.hovered || sb.pressed ? 7 : 5) : parent.width
            height: sb.orientation === Qt.Horizontal ? (sb.hovered || sb.pressed ? 7 : 5) : parent.height
            radius: 4
            color: sb.pressed ? Theme.withAlpha(Theme.text, 0.55)
                 : sb.hovered ? Theme.withAlpha(Theme.text, 0.40)
                 :              Theme.withAlpha(Theme.text, 0.25)
            opacity: !sb.overflowing ? 0
                   : (sb.policy === ScrollBar.AlwaysOn || sb.active || sb.hovered || sb.pressed || sb._wake ? 1
                      : (sb.cue ? 0.85 : 0))
            Behavior on opacity {
                NumberAnimation {
                    duration: sb.active || sb.hovered || sb.pressed || sb._wake ? Theme.durPop : Theme.durPopOut
                    easing.type: sb.active || sb.hovered || sb.pressed || sb._wake ? Theme.easeEnter : Theme.easeExit
                }
            }
            Behavior on color  { ColorAnimation  { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            Behavior on width  { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            Behavior on height { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
    }

    background: Item {}
}
