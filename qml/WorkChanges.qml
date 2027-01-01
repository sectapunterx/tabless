pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Context for one return, not a second inbox. Titles, not service metadata,
// take the user to the particular discussion, check or field that changed.
Flow {
    id: root
    required property var updates
    property string prefix: "task-update-"
    signal follow(var change)

    visible: root.updates.length > 0
    spacing: Theme.spSm
    Text {
        text: I18n.t("work.updates")
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        height: Theme.px(28)
        verticalAlignment: Text.AlignVCenter
    }
    Repeater {
        model: root.updates
        delegate: Row {
            id: entry
            required property int index
            required property var modelData
            spacing: Theme.spSm
            readonly property string source: entry.modelData.source || ""
            Text {
                id: project
                visible: !!entry.source && (entry.index === 0 || root.updates[entry.index - 1]?.source !== entry.source)
                text: entry.source
                textFormat: Text.PlainText
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                elide: Text.ElideMiddle
                color: Theme.textMuted
                height: action.height
                verticalAlignment: Text.AlignVCenter
                width: Math.min(implicitWidth, root.width * 0.4)
            }
            PillButton {
                id: action
                objectName: root.prefix + entry.modelData.kind
                text: entry.modelData.text
                actionHint: entry.source ? entry.source + " · " + text : text
                width: Math.min(implicitWidth, Math.max(0, root.width - (project.visible ? project.width + entry.spacing : 0)))
                small: true
                leftPadding: Theme.spMd + symbol.size + Theme.spSm
                Icon {
                    id: symbol
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.spMd
                    anchors.verticalCenter: parent.verticalCenter
                    size: Theme.fsSm
                    readonly property string kind: entry.modelData.kind
                    name: kind === "ci" ? (entry.modelData.state === "failed" ? "bolt" : "check")
                        : kind === "status" ? "progress" : kind === "files" ? "branch" : "message"
                    color: kind === "ci" && entry.modelData.state === "failed" ? Theme.signalUrgent : Theme.textMuted
                }
                onClicked: root.follow(entry.modelData)
            }
        }
    }
}
