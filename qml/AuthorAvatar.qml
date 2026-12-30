pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import TodoCpp

// Shared by issues and code review. A failed, missing or disabled picture
// keeps the same space. The caller supplies only an approved image source.
Item {
    id: face
    required property string personName
    property string initialsName: objectName + "-initials"
    property string picture: ""
    property color surface: Theme.bg
    property color fill: Theme.panel3
    property color ink: Theme.textMuted
    readonly property bool hasPicture: avatarPic.status === Image.Ready
    readonly property string initials: {
        // A provider can supply a login or an email instead of a display
        // name. Never use an @ sign or the mail domain as the avatar.
        const name = face.personName.trim().replace(/^@+/, "");
        const words = name.includes(" ") ? name.split(/\s+/).filter(Boolean)
                                         : name.split("@")[0].split(/[._-]+/).filter(Boolean);
        if (!words.length || name === "—") return "?";
        const a = Array.from(words[0])[0];
        const b = words.length > 1 ? Array.from(words[words.length - 1])[0] : "";
        return String(a + b).toUpperCase();
    }
    implicitWidth: Theme.px(28)
    implicitHeight: implicitWidth
    Accessible.ignored: true
    Rectangle {
        anchors.fill: parent
        radius: width / 2
        visible: !face.hasPicture
        color: face.fill
        Text {
            objectName: face.initialsName
            anchors.centerIn: parent
            text: face.initials
            textFormat: Text.PlainText
            color: face.ink
            font.family: Theme.fontUi
            font.pixelSize: face.width >= Theme.px(32) ? Theme.fsSm : Theme.fsXs
            font.weight: Theme.fwHeading
        }
    }
    Image {
        id: avatarPic
        objectName: face.objectName + "-pic"
        anchors.fill: parent
        visible: face.hasPicture
        source: face.picture
        sourceSize: Qt.size(Theme.px(64), Theme.px(64))
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        smooth: true
    }
    // A solid cut-out instead of a shader. Works on software renderers too.
    Shape {
        anchors.fill: parent
        visible: face.hasPicture
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: face.surface
            strokeColor: "transparent"
            fillRule: ShapePath.OddEvenFill
            startX: 0; startY: 0
            PathLine { x: face.width; y: 0 }
            PathLine { x: face.width; y: face.height }
            PathLine { x: 0; y: face.height }
            PathLine { x: 0; y: 0 }
            PathAngleArc {
                moveToStart: true
                centerX: face.width / 2; centerY: face.height / 2
                radiusX: face.width / 2; radiusY: face.height / 2
                startAngle: 0; sweepAngle: 360
            }
        }
    }
}
