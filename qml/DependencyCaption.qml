pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Keep the same line and hit target during a preview. Both directions
// survive a narrow column or a long repository name.
Item {
    id: tag
    readonly property var hostWindow: tag.Window.window
    required property var summary
    property string contextLabel: ""
    property int step: 0
    property bool preview: false
    property color ink: tag.summary.waits ? Theme.warning : Theme.accentStrong
    property bool showShortcut: true
    property bool tabStop: true
    signal activated()
    readonly property string fullText: tag.contextLabel || Planning.label(tag.summary)
    implicitWidth: Math.ceil(measure.advanceWidth) + symbol.x + symbol.width + Theme.spXs
    implicitHeight: Math.max(symbol.height, caption.implicitHeight)
    TextMetrics {
        id: measure
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        text: tag.fullText
    }
    Loader {
        id: station
        active: tag.step > 0
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: DependencyStep {
            step: tag.step
            locked: !!tag.summary.waits || !!tag.summary.held
            ink: tag.ink
        }
    }
    Icon {
        id: symbol
        x: station.active ? station.width + Theme.spXs : 0
        name: tag.summary.waits || tag.summary.held ? "lock" : "link"
        size: Theme.fsSm
        anchors.verticalCenter: parent.verticalCenter
        color: caption.color
    }
    Text {
        id: caption
        objectName: "tc-dependency-caption"
        anchors.left: symbol.right
        anchors.leftMargin: Theme.spXs
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: tag.contextLabel || (measure.advanceWidth <= width ? tag.fullText : Planning.shortLabel(tag.summary))
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
        font.underline: hit.hovered && !tag.preview
        color: hit.hovered && !tag.preview ? Theme.text : tag.ink
    }
    Item {
        width: Math.min(tag.width, tag.implicitWidth)
        height: tag.height
        ClickArea {
            id: hit
            objectName: "tc-dependencies"
            enabled: tag.visible && !!tag.fullText
            activeFocusOnTab: enabled && tag.tabStop
            label: Planning.description(tag.summary)
            tip: label + (tag.showShortcut ? "\n" + I18n.t("plan.peek") : "")
            showTip: !tag.preview
            onActivated: tag.activated()
        }
    }
}
