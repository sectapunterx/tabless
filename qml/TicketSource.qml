import QtQuick
import QtQuick.Controls.Basic as QQC
import TodoCpp

Icon {
    id: source
    property string provider: ""
    name: ["jira", "gitlab", "github"].includes(provider) ? provider : "link"
    size: Theme.px(16)
    color: provider === "jira" ? Theme.jiraMark : provider === "gitlab" ? Theme.gitlabMark : Theme.text
    readonly property string label: String((AppController.providerBadges[source.provider] || {}).name || source.provider)
    Accessible.ignored: !label
    Accessible.role: Accessible.Graphic
    Accessible.name: source.label
    HoverHandler { id: hover }
    QQC.ToolTip.visible: hover.hovered && !!source.label
    QQC.ToolTip.delay: 500
    QQC.ToolTip.text: source.label
}
