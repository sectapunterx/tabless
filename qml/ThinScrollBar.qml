// Thin translucent scrollbar that mirrors the design prototype's
// styles.css scrollbar treatment (6-8px thumb, fades when idle).
// Use as: ScrollBar.vertical: ThinScrollBar {}
import QtQuick
import QtQuick.Controls.Basic
import TodoCpp

ScrollBar {
    id: sb
    policy: ScrollBar.AsNeeded
    hoverEnabled: true
    minimumSize: {
        const length = horizontal ? availableWidth : availableHeight;
        return length > 0 ? Math.min(0.8, Math.max(0.06, Theme.px(20) / length)) : 0.06;
    }
    padding: Theme.sp2xs
    // A list whose last rows are off-screen says so at rest (SCALE-1/2):
    // with the thumb hidden until hover, a clipped nav row read as the
    // end of the list. Off by default — most scroll areas show their
    // overflow in their content.
    property bool cue: false
    // Fractional font metrics can leave less than a pixel of travel after a
    // layout rounds the viewport. A full-height thumb there implies hidden data.
    readonly property bool overflowing: sb.size > 0 && sb.size < 1
                                        && (1 - sb.size) * (sb.horizontal ? sb.width : sb.height) > 0.5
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

    contentItem: Rectangle {
        implicitWidth: Theme.px(6)
        implicitHeight: Theme.px(6)
        radius: Math.min(width, height) / 2
        color: sb.pressed ? Theme.withAlpha(Theme.text, 0.50)
             : sb.hovered ? Theme.withAlpha(Theme.text, 0.35)
             :              Theme.withAlpha(Theme.text, 0.18)
        opacity: sb.policy === ScrollBar.AlwaysOn
                 || (sb.overflowing && (sb.active || sb.hovered || sb.pressed || sb._wake || sb.cue)) ? 1 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: sb.active || sb.hovered || sb.pressed || sb._wake ? Theme.durPop : Theme.durPopOut
                easing.type: sb.active || sb.hovered || sb.pressed || sb._wake ? Theme.easeEnter : Theme.easeExit
            }
        }
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
    }

    background: Item {}
}
