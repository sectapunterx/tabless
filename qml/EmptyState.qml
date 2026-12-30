pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.impl
import TodoCpp

// What a list says when it has nothing to show (APP-167): a small drawing
// from the brand icon set, monochrome in the theme's dim colour, a title and
// one line that says what to do next. `compact` is the size for a board
// column; the full size is for a whole view or pane.
Column {
    id: root
    // A brand icon by name ("heap-05-archive"), from qrc:/brand/icons.
    property string icon: ""
    // Or a line glyph from Icon.qml, drawn in thin dim strokes.
    property string glyph: ""
    property string title: ""
    property string line: ""
    property bool compact: false
    // A whole view has room for a button. A tray can use the same action as a link.
    property bool lineButton: false
    property bool primaryAction: false
    property bool lineLink: lineButton
    property string shortcutId: ""
    property string keyHint: shortcutId.length ? I18n.shortcut(shortcutId) : ""
    // A quiet fact under the line ("In other profiles: 6 in Personal").
    property string hint: ""
    signal lineActivated()
    // Whole multiples of the icons' 18px grid (APP-195), so their 1px lines
    // land on device pixels.
    readonly property int _iconSize: Theme.px(compact ? 18 : 36)

    spacing: compact ? Theme.spXs : Theme.spMd
    // Fades in rather than popping when the last card leaves.
    opacity: 0
    Component.onCompleted: opacity = 1
    Behavior on opacity { NumberAnimation { duration: Theme.durMove; easing.type: Theme.easeEnter } }

    IconImage {
        objectName: "empty-state-icon"
        visible: root.icon.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        source: root.icon.length > 0 ? "qrc:/brand/icons/" + root.icon + ".svg" : ""
        width: root._iconSize
        height: root._iconSize
        sourceSize.width: root._iconSize
        sourceSize.height: root._iconSize
        color: Theme.textDim
    }
    Icon {
        objectName: "empty-state-glyph"
        visible: root.glyph.length > 0 && root.icon.length === 0
        anchors.horizontalCenter: parent.horizontalCenter
        name: root.glyph
        size: root._iconSize
        color: Theme.textDim
    }
    Text {
        objectName: "empty-state-title"
        visible: root.title.length > 0
        width: root.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        text: root.title
        // A pasted search can be pages long. Keep its action within reach.
        maximumLineCount: root.lineButton ? 3 : undefined
        elide: root.lineButton ? Text.ElideRight : Text.ElideNone
        color: root.lineButton ? Theme.text : root.compact ? Theme.textDim : Theme.textMuted
        font.pixelSize: root.compact ? Theme.fsSm : root.lineButton ? Theme.fsLg : Theme.fsMd
        font.weight: root.lineButton ? Theme.fwHeading : Theme.fwBody
        wrapMode: Text.Wrap
    }
    Text {
        objectName: "empty-state-line"
        visible: !root.lineButton && root.line.length > 0
        width: root.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        text: root.line
        color: root.lineLink ? (lineCA.hovered ? Theme.text : Theme.link) : Theme.textDim
        font.underline: root.lineLink && (lineCA.hovered || lineCA.keyboardFocused)
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.pixelSize: root.compact ? Theme.fsXs : Theme.fsMd
        wrapMode: Text.Wrap
        ClickArea {
            id: lineCA
            objectName: root.lineButton ? "" : "empty-state-link"
            visible: root.lineLink
            label: root.line
            role: Accessible.Link
            showTip: false
            onActivated: root.lineActivated()
        }
    }
    Loader {
        anchors.horizontalCenter: parent.horizontalCenter
        active: root.lineButton && root.visible && root.line.length > 0
        visible: active
        sourceComponent: PillButton {
            objectName: "empty-state-link"
            width: Math.min(implicitWidth, root.width)
            primary: root.primaryAction
            text: root.line
            shortcutId: root.shortcutId
            keyHint: root.keyHint
            onClicked: root.lineActivated()
        }
    }
    Text {
        objectName: "empty-state-hint"
        visible: root.hint.length > 0
        width: root.width
        horizontalAlignment: Text.AlignHCenter
        textFormat: Text.PlainText
        text: root.hint
        color: Theme.textDim
        font.pixelSize: root.compact ? Theme.fsXs : Theme.fsSm
        wrapMode: Text.Wrap
    }
}
