pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import TodoCpp

// One entry in both layouts. The user can reach files, conversations and
// CI without opening the task's optional metadata. Only ↗ leaves Tabless.
Rectangle {
    id: root
    objectName: "review-entry"
    required property string taskId
    required property var target
    required property string ciText
    required property string ciState
    required property bool cached
    required property string ciHint
    property string localBranchName: ""
    property string relatedTitle: ""
    property string shortProject: ""
    readonly property bool related: root.relatedTitle.length > 0
    signal cardRequested()
    signal unlinkRequested()
    // An MR/PR that is itself the task already has a link in its heading.
    // Keep the repository picker when there is more than one candidate.
    property bool linkInHeader: false
    signal requested(string section)
    signal draftRequested(var point)
    readonly property var pending: root.visible && root.target.draftCount > 0 && WorkContext.revision >= 0
        ? WorkContext.draftFor(root.taskId) : null

    readonly property int inset: root.width < Theme.px(310) ? Theme.spLg : Theme.inset
    readonly property string sourceBranch: String(target.branch || "")
    readonly property string targetBranch: String(target.targetBranch || "")
    readonly property bool distinctLocal: !!localBranchName && localBranchName !== sourceBranch
    readonly property bool currentCi: !!ciState && !cached
    readonly property color stateColor: !currentCi ? Theme.textMuted
                                       : ciState === "success" ? Theme.success
                                       : ciState === "failed" ? Theme.danger : Theme.textMuted
    implicitHeight: body.implicitHeight + 2 * inset
    color: Theme.surfaceCard
    radius: Theme.radiusXl
    border.width: Theme.highContrast || !Theme.dark ? 1 : 0
    border.color: Theme.borderStrong
    readonly property string project: String(target.project || "")
    readonly property string ref: WorkContext.reviewKey({ref:root.target.ref, provider:root.target.provider})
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

    component BranchLine: Item {
        id: branch
        required property string name
        property string prefix: ""
        property string destination: ""
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: Math.max(Theme.chipHSmall, branchName.implicitHeight)
        Icon {
            id: branchIcon
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            name: "branch"
            color: Theme.textDim
            size: Theme.fsMd
        }
        // On the first reveal, laying out the elided label can change its
        // own implicit width. Measure the uncut prefix independently.
        TextMetrics {
            id: prefixSize
            font: localHint.font
            text: branch.prefix
        }
        Text {
            id: localHint
            visible: !!branch.prefix
            anchors.left: branchIcon.right
            anchors.leftMargin: Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            width: visible ? Math.max(0, Math.min(Math.ceil(prefixSize.advanceWidth), branch.width / 3)) : 0
            elide: Text.ElideRight
            text: branch.prefix
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Text {
            id: branchName
            objectName: branch.prefix ? "review-local-branch" : "review-branch-name"
            anchors.left: localHint.right
            anchors.leftMargin: localHint.visible ? Theme.spSm : 0
            anchors.right: copyIcon.left
            anchors.rightMargin: Theme.spSm
            anchors.verticalCenter: parent.verticalCenter
            text: [branch.name, branch.destination].filter(Boolean).join(" → ")
            textFormat: Text.PlainText
            elide: Text.ElideMiddle
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            color: copyBranch.hovered ? Theme.link : Theme.textMuted
            font.underline: copyBranch.hovered
        }
        Icon {
            id: copyIcon
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            name: "copy"
            size: Theme.fsMd
            color: copyBranch.hovered ? Theme.text : Theme.textDim
        }
        ClickArea {
            id: copyBranch
            label: I18n.t("taskdoc.copyBranch") + " · " + branch.name
            tip: branchName.text + "\n" + label
            onActivated: {
                AppController.copyToClipboard(branch.name);
                AppController.showToast(I18n.t("taskdoc.branchCopied"));
            }
        }
    }

    GridLayout {
        id: body
        x: root.inset
        y: root.inset
        width: Math.max(0, root.width - 2 * root.inset)
        columns: root.width >= Theme.px(680) ? 2 : 1
        columnSpacing: Theme.inset
        rowSpacing: root.related ? Theme.spMd : Theme.spXl
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Theme.spSm
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spXs
                Icon {
                    visible: root.related
                    name: root.gitlab ? "gitlab" : "github"
                    color: root.gitlab ? Theme.gitlabMark : Theme.text
                    size: Theme.fsLg
                }
                Text {
                    id: caption
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: !root.related ? I18n.t("taskdoc.code") : root.shortProject && fullName.advanceWidth > root.width - 2 * root.inset
                          - (ciCell.visible ? ciCell.implicitWidth + Theme.spXs : 0) - relatedMore.width - Theme.fsLg - 2 * Theme.spXs
                          ? root.shortProject + root.ref : fullName.text
                    TextMetrics {
                        id: fullName
                        font: caption.font
                        text: WorkContext.reviewKey(root.target)
                    }
                    textFormat: Text.PlainText
                    color: cardAction.hovered ? Theme.link : Theme.text
                    font.underline: cardAction.hovered
                    font.family: Theme.fontUi
                    font.pixelSize: root.related ? Theme.fsMd : Theme.fsLg
                    font.weight: Theme.fwHeading
                    elide: root.related ? Text.ElideLeft : Text.ElideRight
                    ClickArea {
                        id: cardAction
                        enabled: root.related
                        visible: root.related
                        label: I18n.t("event.task.open") + " · " + caption.text
                        tip: [fullName.text, root.target.account, root.relatedTitle].filter(Boolean).join("\n")
                        onActivated: root.cardRequested()
                    }
                }
                Item {
                    id: ciCell
                    visible: root.target.canReadCi === true || !!root.ciState
                    implicitHeight: Theme.chipHSmall
                    implicitWidth: ciStatus.implicitWidth
                    Layout.maximumWidth: Math.max(0, (root.width - 2 * root.inset) * (root.related ? 0.47 : 0.75))
                    RowLayout {
                        id: ciStatus
                        anchors.fill: parent
                        spacing: Theme.spXs
                        Icon {
                            visible: root.currentCi && (root.ciState === "success" || root.ciState === "failed")
                            name: root.ciState === "success" ? "check" : "close"
                            color: root.stateColor
                            size: Theme.fsMd
                        }
                        Text {
                            id: ciLabel
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: root.cached && root.ciText && root.ciState !== "unknown"
                                  ? I18n.t("ci.statusBefore").arg(root.ciText) : root.ciText || I18n.t("inbox.ci")
                            font.underline: visitCi.hovered
                            color: root.stateColor
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                        Icon { name: "chevron-right"; size: Theme.fsXs; color: root.stateColor }
                    }
                    ClickArea {
                        id: visitCi
                        objectName: "task-review-ci"
                        label: I18n.t("review.openCi") + " · " + ciLabel.text
                        tip: root.ciHint || label
                        onActivated: root.requested("ci")
                    }
                }
                IconButton {
                    id: relatedMore
                    visible: root.related
                    glyph: "…"
                    label: I18n.t("taskdoc.actions")
                    restColor: "transparent"
                    onActivated: menu.popup(relatedMore, 0, relatedMore.height)
                    AppMenu {
                        id: menu
                        readonly property string source: root.taskId + "/" + String(root.target.returnAddress || "")
                        onSourceChanged: if (visible) close()
                        AppMenuItem {
                            text: I18n.t("event.task.open")
                            onTriggered: root.cardRequested()
                        }
                        AppMenuItem {
                            text: I18n.t("review.openExternal")
                            visible: root.related && !!AppController.externalUrlFor(root.taskId)
                            height: visible ? implicitHeight : 0
                            onTriggered: AppController.openExternalLink(AppController.externalUrlFor(root.taskId))
                        }
                        AppMenuItem {
                            text: I18n.t("taskdoc.copyBranch")
                            visible: !!root.sourceBranch
                            height: visible ? implicitHeight : 0
                            onTriggered: {
                                AppController.copyToClipboard(root.sourceBranch);
                                AppController.showToast(I18n.t("taskdoc.branchCopied"));
                            }
                        }
                        AppMenuItem {
                            text: I18n.t("local.link.remove")
                            onTriggered: root.unlinkRequested()
                        }
                    }
                }
            }
            QuietButton {
                visible: root.related
                areaName: "related-open-card"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.relatedTitle
                actionTip: text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                onActivated: root.cardRequested()
            }
            Item {
                visible: !root.linkInHeader || root.multiple
                Layout.fillWidth: true
                implicitHeight: Math.max(Theme.chipHSmall, remote.implicitHeight)
                RowLayout {
                    id: remote
                    anchors.fill: parent
                    spacing: Theme.spSm
                    Icon {
                        name: root.gitlab ? "gitlab" : "github"
                        color: root.gitlab ? Theme.gitlabMark : Theme.text
                        size: Theme.fsLg
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumWidth: implicitWidth
                        text: root.project || root.host
                        textFormat: Text.PlainText
                        elide: Text.ElideLeft
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwHeading
                        font.underline: visit.hovered
                        color: Theme.text
                    }
                    Text {
                        Layout.maximumWidth: Math.max(0, (root.width - 2 * root.inset) * 0.4)
                        text: root.ref
                        textFormat: Text.PlainText
                        elide: Text.ElideLeft
                        font.family: Theme.fontUi
                        font.weight: Theme.fwHeading
                        font.pixelSize: Theme.fsMd
                        color: visit.hovered ? Theme.link : Theme.text
                        font.underline: visit.hovered
                    }
                    Item { Layout.fillWidth: true; Layout.preferredWidth: 0 }
                    Icon {
                        name: root.multiple ? "chevron-down" : "arrow-out"
                        color: visit.hovered ? Theme.link : Theme.textMuted
                        size: Theme.fsLg
                    }
                }
                ClickArea {
                    id: visit
                    objectName: "review-entry-external"
                    enabled: !!root.target.url
                    label: root.multiple ? I18n.t("review.choose") + " · " + root.source : root.source + " " + root.project + " ↗"
                    onActivated: root.openSource()
                    tip: [root.multiple ? I18n.t("review.choose") : "", root.target.account,
                          root.target.url, root.target.branch].filter(Boolean).join("\n")
                }
            }
            BranchLine {
                visible: !!root.sourceBranch && !root.related
                name: root.sourceBranch
                destination: root.targetBranch
            }
            BranchLine {
                visible: root.distinctLocal
                name: root.localBranchName
                prefix: I18n.t("review.taskBranch")
            }
        }

        GridLayout {
            id: actions
            Layout.fillWidth: body.columns === 1
            Layout.minimumWidth: 0
            columns: body.columns > 1 || body.width >= changes.Layout.preferredWidth
                     + comments.Layout.preferredWidth + columnSpacing ? 2 : 1
            rowSpacing: Theme.spSm
            columnSpacing: Theme.spSm
            PillButton {
                id: changes
                objectName: "task-ci-review"
                Layout.fillWidth: true
                Layout.minimumHeight: Theme.px(36)
                Layout.preferredWidth: Math.max(Theme.px(100), implicitWidth)
                Layout.minimumWidth: 0
                primary: !root.related
                text: I18n.t("review.changes")
                actionHint: I18n.t("review.open") + " · " + root.source
                onClicked: root.requested("files")
            }
            PillButton {
                id: comments
                objectName: "task-review-discussions"
                Layout.fillWidth: true
                Layout.minimumHeight: Theme.px(36)
                Layout.preferredWidth: Math.max(Theme.px(100), implicitWidth)
                Layout.minimumWidth: 0
                text: I18n.t("review.discuss") + (root.count > 0 ? " · " + root.count + (root.target.discussionPartial ? "+" : "") : "")
                onClicked: root.requested("conversation")
            }
            PillButton {
                objectName: "task-review-continue"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.columnSpan: actions.columns
                visible: !!root.pending && root.pending.ref.kind === "review"
                text: visible ? root.pending.text : ""
                actionHint: visible ? root.pending.title : ""
                onClicked: if (root.pending) root.draftRequested(root.pending)
            }
        }
    }
}
