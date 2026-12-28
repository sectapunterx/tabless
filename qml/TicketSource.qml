import QtQuick
import TodoCpp

Icon {
    id: source
    property string provider: ""
    name: ["jira", "gitlab", "github"].includes(provider) ? provider : "link"
    size: Theme.px(16)
    color: provider === "jira" ? Theme.jiraMark : provider === "gitlab" ? Theme.gitlabMark : Theme.text
    Accessible.ignored: false
    Accessible.name: String((AppController.providerBadges[source.provider] || {}).name || source.provider)
}
