import QtQuick
import TodoCpp

// Transient orientation pulse drawn over a row, card, line, or navigation
// control when the app jumps there or launches it from another place.
// Zero idle cost: animations and timers only run while triggered.
Item {
    id: root
    anchors.fill: parent
    z: 50
    enabled: false
    visible: root.pulseOpacity > 0.001

    property real radius: Theme.radiusMd
    property color accentColor: Theme.accent
    property bool showBar: false
    property real pulseOpacity: 0
    property int pulseSeq: 0

    onPulseSeqChanged: {
        if (root.pulseSeq > 0) root.trigger();
    }

    function trigger() {
        pulseAnim.stop();
        reducedTimer.stop();
        if (Theme.reducedMotion) {
            root.pulseOpacity = 0.85;
            reducedTimer.restart();
            return;
        }
        root.pulseOpacity = 0;
        pulseAnim.restart();
    }

    Timer {
        id: reducedTimer
        interval: 900
        onTriggered: root.pulseOpacity = 0
    }

    SequentialAnimation {
        id: pulseAnim
        NumberAnimation {
            target: root
            property: "pulseOpacity"
            to: 1
            duration: Theme.durPop
            easing.type: Theme.easeEnter
        }
        NumberAnimation {
            target: root
            property: "pulseOpacity"
            to: 0.32
            duration: Theme.durPop
            easing.type: Theme.easeExit
        }
        NumberAnimation {
            target: root
            property: "pulseOpacity"
            to: 0.88
            duration: Theme.durPop
            easing.type: Theme.easeEnter
        }
        NumberAnimation {
            target: root
            property: "pulseOpacity"
            to: 0
            duration: Theme.durMove
            easing.type: Theme.easeExit
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        opacity: root.pulseOpacity
        color: Theme.withAlpha(root.accentColor, 0.14)
        border.width: 2
        border.color: Theme.withAlpha(root.accentColor, 0.85)
    }

    Rectangle {
        visible: root.showBar
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: Theme.sp2xs
        anchors.bottomMargin: Theme.sp2xs
        width: 3
        radius: 2
        color: root.accentColor
        opacity: root.pulseOpacity
    }
}
