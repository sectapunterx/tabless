pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp

// One entry in both layouts. The user can reach files, conversations and
// CI without opening the task's optional metadata. Only ↗ leaves Tabless.
GridLayout {
    id: root
    objectName: "review-entry"
    required property string taskId
    required property var target
    required property string ciText
    required property string ciState
    required property bool cached
    required property string ciHint
    signal requested(string section)

    columns: width >= Theme.px(500) ? 2 : 1
    columnSpacing: Theme.spLg
    rowSpacing: Theme.spSm
    readonly property string project: String(target.project || "")
    readonly property string ref: String(target.ref || "")
    readonly property string host: String(target.url || "").split("/")[2] || ""
    readonly property int count: target.threadCount === undefined ? -1 : Number(target.threadCount)
    readonly property bool gitlab: target.provider === "gitlab"
    readonly property string source: (gitlab ? "GitLab" : "GitHub") + " " + ref
    // Most tickets have one source. Only ask Inbox for the other open,
    // addressable reviews when this task actually has more than one link.
    readonly property var reviews: root.visible && root.target.multipleLinks === true
        ? AppController.inboxReviews().rows.filter(row => row.taskId === root.taskId && row.profile === root.target.profile) : []
    readonly property bool multiple: reviews.length > 1
    function openSource() {
        if (!root.multiple) {
            AppController.openExternalLink(root.target.url);
            return;
        }
        // Keep the list still under the pointer while a refresh is arriving.
        choices.itemsAtOpen = root.reviews;
        choices.url = root.target.url;
        choices.popup(visit, 0, visit.height + Theme.spXs);
    }
    AppMenu {
        id: choices
        objectName: "review-entry-choices"
        property var itemsAtOpen: []
        property string url: ""
        minWidth: Theme.px(260)
        Instantiator {
            model: choices.itemsAtOpen
            delegate: AppMenuItem {
                required property var modelData
                objectName: "review-entry-choice-" + modelData.ref
                text: modelData.ref
                note: modelData.branch || modelData.title
                marked: modelData.url === choices.url
                onTriggered: {
                    if (modelData.taskId === root.taskId && modelData.profile === root.target.profile)
                        AppController.openInboxReview(modelData.id, "review");
                }
            }
            onObjectAdded: (index, item) => choices.insertItem(index, item)
            onObjectRemoved: (index, item) => choices.removeItem(item)
        }
        AppMenuSeparator {}
        AppMenuItem {
            text: I18n.t("review.openExternal") + " ↗"
            onTriggered: if (choices.url === root.target.url) AppController.openExternalLink(choices.url)
        }
    }
    onTaskIdChanged: if (choices.visible) choices.close()

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.spSm
        Item {
            Layout.fillWidth: true
            implicitHeight: Math.max(Theme.px(26), remote.implicitHeight)
            implicitWidth: remote.implicitWidth
            RowLayout {
                id: remote
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(parent.width, implicitWidth)
                spacing: Theme.spXs
                Icon {
                    name: root.gitlab ? "gitlab" : "github"
                    color: Theme.text
                    size: Theme.px(16)
                }
                Text {
                    Layout.fillWidth: true
                    Layout.maximumWidth: implicitWidth
                    text: root.project || root.host
                    textFormat: Text.PlainText
                    elide: Text.ElideLeft
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.weight: Theme.fwTitle
                    font.underline: visit.hovered
                    color: Theme.text
                }
                Text {
                    text: root.ref + (root.multiple ? " ▾" : " ↗")
                    textFormat: Text.PlainText
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    color: visit.hovered ? Theme.link : Theme.textMuted
                    font.underline: visit.hovered
                }
            }
            ClickArea {
                id: visit
                anchors.fill: undefined
                width: remote.width
                height: parent.height
                objectName: "review-entry-external"
                enabled: !!root.target.url
                label: root.multiple ? I18n.t("review.choose") + " · " + root.source : root.source + " " + root.project + " ↗"
                onActivated: root.openSource()
                tip: [root.multiple ? I18n.t("review.choose") : "", root.target.account,
                      root.target.url, root.target.branch].filter(Boolean).join("\n")
            }
        }
        PillButton {
            objectName: "task-review-ci"
            visible: root.target.canReadCi === true || !!root.ciState
            small: true
            text: (root.cached && root.ciState ? I18n.t("ci.short.cached") : root.ciText || I18n.t("inbox.ci")) + " ›"
            danger: root.ciState === "failed" && !root.cached
            actionHint: root.ciHint || text
            onClicked: root.requested("ci")
        }
    }

    RowLayout {
        Layout.fillWidth: root.columns === 1
        spacing: Theme.spSm
        PillButton {
            objectName: "task-ci-review"
            Layout.fillWidth: true
            primary: true
            text: I18n.t("review.changes")
            actionHint: I18n.t("review.open") + " · " + root.source
            onClicked: root.requested("files")
        }
        PillButton {
            objectName: "task-review-discussions"
            Layout.fillWidth: true
            text: I18n.t("review.discuss") + (root.count > 0 ? " " + root.count + (root.target.discussionPartial ? "+" : "") : "")
            onClicked: root.requested("conversation")
        }
    }
}
