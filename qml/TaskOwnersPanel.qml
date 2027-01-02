pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp

// Who owns what the task's open PR/MR changes, from CODEOWNERS on the target
// branch. Requests are opt-in per forge and confirmed for an exact PR and SHA.
Loader {
    id: root
    objectName: "task-owners"
    active: root.hasReport

    property string taskId: ""
    // The title line; off where a block header above names the panel.
    property bool showTitle: true
    property string linkedReview: ""

    // Opening the task asks the forge again (cached for a minute), so the
    // panel is not stuck on what the last checkout found.
    function refresh() {
        if (root.taskId.length > 0) AppController.refreshGitForTaskBranch(root.taskId);
    }
    signal dismissPopups(bool all)
    function reset() {
        root.selection = "";
        root.selectedReviewer = "";
        root.dismissPopups(true);
    }
    onTaskIdChanged: { root.reset(); root.refresh(); }

    property int _rev: 0
    Connections {
        target: AppController
        function onCodeOwnersChanged() { root._rev++; }
        function onActiveProfileChanged() { root.reset(); root._rev++; }
    }
    property string selection: ""
    readonly property var reports: root._rev >= 0 && root.taskId.length > 0 ? AppController.codeOwnersReports(root.taskId) : []
    // A PR number, or yesterday's index in the picker, is not a project.
    // Never switch an action to a different PR when a report goes away.
    readonly property int position: root.selection ? reports.findIndex(r => r.identity === selection)
                                                   : root.reports.length === 1 ? 0 : -1
    readonly property var report: reports[position] || ({})
    readonly property bool hasReport: root.reports.some(r => !!r.reason || r.found === true
                                                          || (r.found === false && !!r.prUrl))
    property string selectedReviewer: ""
    readonly property string activeReviewer: root.selectedReviewer
        ? (root.candidates.includes(root.selectedReviewer) ? root.selectedReviewer : "")
        : root.candidates.length === 1 ? root.candidates[0] : ""
    onSelectionChanged: {
        root.selectedReviewer = "";
        root.dismissPopups(false);
    }
    readonly property bool known: root.report.found !== undefined
    readonly property var requirements: root.report.requirements || []
    readonly property var toPing: root.report.toPing || []
    readonly property var reviewAddress: root.toPing.length && root._rev >= 0 && AppController.mrRevision >= 0
        ? AppController.ownerReviewTarget(root.taskId, root.report.prUrl || "", root.report.headSha || "") : ({})
    readonly property var candidates: root.toPing.filter(s => /^@[A-Za-z0-9._-]+$/.test(s)
        || (!root.gitlab && /^@[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(s)))
    readonly property bool gitlab: root.report.flavor === "gitlab"
    // No report, but a word on why (a PR exists or a repo's branch may have
    // one): no access to the forge, a token without the right scope, not my
    // PR, the setting off. Nothing at all when there is no PR.
    readonly property string reason: String(root.report.reason || "")
    readonly property string reasonText: {
        if (root.reason.length === 0) return "";
        const key = root.reason === "noAccess" ? "owners.reason.noAccess." + (root.gitlab ? "gitlab" : "github")
                                               : "owners.reason." + root.reason;
        const s = I18n.t(key);
        return s.indexOf("%1") >= 0 ? s.arg(String(root.report.host || "")) : s;
    }
    visible: root.hasReport
    onVisibleChanged: if (!visible) root.dismissPopups(true)

    // The branch check above is needed even without a result. Only a
    // concrete report requires selectors, the file list and review form.
    sourceComponent: ColumnLayout {
        id: controls
        spacing: Theme.spXs
        readonly property bool repeatedReview: !!root.linkedReview && root.linkedReview === root.report.prUrl && !projects.visible
        Connections {
            target: root
            function onDismissPopups(all) {
                if (all) {
                    projects.popup.close();
                    reviewer.popup.close();
                }
                fileList.close();
                confirmReview.close();
            }
        }

        FontMetrics { id: projectMetrics; font: projects.font }
        AppComboBox {
            id: projects
            objectName: "task-owners-projects"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.reports.length > 1 || (root.reports.length === 1 && root.position < 0)
            model: root.reports
            textRole: "label"
            valueRole: "identity"
            currentIndex: root.position
            displayText: root.report.label || I18n.t("ticket.owners.choose")
            Accessible.name: I18n.t("ticket.owners.choose")
            onActivated: index => {
                if (index >= 0 && root.reports[index]) root.selection = root.reports[index].identity;
            }
        }
        Text {
            Layout.fillWidth: true
            visible: root.known && !controls.repeatedReview && text.length > 0
            textFormat: Text.PlainText
            text: [projects.visible && projectMetrics.advanceWidth(root.report.label || "") <= projects.availableWidth - Theme.px(18)
                   ? "" : root.report.label, root.report.branch,
                   root.report.baseRef ? "→ " + root.report.baseRef : "", String(root.report.headSha || "").slice(0, 10)]
                  .filter(Boolean).join("  ·  ")
            wrapMode: Text.Wrap
            color: Theme.textMuted
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
            ClickArea {
                enabled: !!root.report.prUrl
                label: parent.text
                tip: root.report.prUrl || ""
                onActivated: AppController.openExternalLink(root.report.prUrl)
            }
        }
        function stateColor(s) {
            return s === "approved" ? Theme.success
                 : s === "missing" ? Theme.danger
                 : s === "author" ? Theme.textDim : Theme.textMuted;
        }

        // "Владельцы кода · .github/CODEOWNERS"
        RowLayout {
            visible: root.showTitle || root.report.found === true && !!root.report.location
            Layout.fillWidth: true
            spacing: Theme.spSm
            Text {
                visible: root.showTitle
                textFormat: Text.PlainText
                text: I18n.t("owners.title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            Text {
                visible: root.report.found === true
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: [root.report.location, controls.repeatedReview ? root.report.baseRef : ""].filter(Boolean).join(" · ")
                Accessible.description: I18n.t("owners.policy")
                HoverHandler { id: policyHover }
                QQC.ToolTip.visible: policyHover.hovered
                QQC.ToolTip.text: I18n.t("owners.policy")
                QQC.ToolTip.delay: 450
                color: Theme.textMuted
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
            }
        }

        Text {
            objectName: "task-owners-reason"
            Layout.fillWidth: true
            visible: root.reason.length > 0
            text: root.reasonText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }

        PillButton {
            objectName: "task-owners-settings"
            readonly property bool gitSettings: root.reason === "off"
            readonly property string provider: root.gitlab ? "gitlab" : "github"
            // Only Main implements the settings route, not every host window.
            readonly property var host: root.Window.window
            visible: (gitSettings && !!host && typeof host.openSettingsItem === "function")
                  || ["noAccess", "noRepoAccess", "denied"].includes(root.reason) && !!root.report.flavor
            small: true
            text: I18n.t("owners.settings").arg(gitSettings ? "Git" : root.gitlab ? "GitLab" : "GitHub")
            onClicked: {
                if (!visible) return;
                if (gitSettings) host.openSettingsItem({section: "git", objectName: "settings-git-code-owners"});
                else AppController.trackerSettingsRequested(provider, "int-connection-" + provider);
            }
        }
        Text {
            objectName: "task-owners-empty"
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            visible: root.known && !root.reason && (root.report.found !== true || root.requirements.length === 0)
            textFormat: Text.PlainText
            text: root.report.found === true ? I18n.t("owners.none")
                : String(root.report.baseRef || "").length > 0 ? I18n.t("owners.notFoundIn").arg(String(root.report.baseRef))
                : I18n.t("owners.notFound")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }

        Repeater {
            model: root.requirements
            delegate: ColumnLayout {
                id: need
                required property var modelData
                objectName: "task-owners-need"
                Layout.fillWidth: true
                spacing: 0
                // GitLab: the section, and what it asks for.
                Text {
                    visible: text.length > 0 && (root.gitlab || need.modelData.optional || need.modelData.approvals > 1)
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: [String(need.modelData.section || ""),
                           need.modelData.optional ? I18n.t("owners.optional") : "",
                           need.modelData.approvals > 1 ? I18n.t("owners.approvals").arg(need.modelData.approvedCount).arg(need.modelData.approvals) : ""]
                          .filter(s => s.length > 0).join(" · ")
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Flow {
                    id: ownerFlow
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    Repeater {
                        model: need.modelData.owners || []
                        delegate: Text {
                            required property var modelData
                            objectName: "task-owners-owner"
                            width: Math.min(implicitWidth, ownerFlow.width)
                            wrapMode: Text.Wrap
                            text: modelData.handle + " · " + I18n.t("owners.state." + modelData.state)
                            font.weight: Theme.fwTitle
                            textFormat: Text.PlainText
                            color: controls.stateColor(modelData.state)
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                    }
                    Text {
                        objectName: "task-owners-files"
                        visible: (need.modelData.files || []).length > 0
                        height: Math.max(Theme.px(24), implicitHeight)
                        verticalAlignment: Text.AlignVCenter
                        textFormat: Text.PlainText
                        text: I18n.t("owners.files").arg((need.modelData.files || []).length)
                        color: filesCA.hovered || filesCA.keyboardFocused ? Theme.text : Theme.textMuted
                        font.underline: true
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        ClickArea {
                            id: filesCA
                            label: parent.text
                            showTip: false
                            onActivated: {
                                fileList.items = need.modelData.files || [];
                                fileList.origin = root.report.identity;
                                fileList.open();
                            }
                        }
                    }
                }
                Text {
                    visible: need.modelData.state === "maybe"
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: I18n.t("owners.maybe")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
        }

        // "Кого пингануть: @a @b   Скопировать ники"
        GridLayout {
            objectName: "task-owners-ping"
            id: ping
            Layout.fillWidth: true
            visible: root.toPing.length > 0
            readonly property bool stacked: root.width < Theme.px(400)
            columns: 3
            columnSpacing: Theme.spSm
            rowSpacing: Theme.spXs
            Text {
                Layout.row: 0
                Layout.column: 0
                Layout.fillWidth: ping.stacked
                Layout.minimumWidth: 0
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: I18n.t("owners.toPing")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            Text {
                objectName: "task-owners-ping-list"
                Layout.row: ping.stacked ? 1 : 0
                Layout.column: ping.stacked ? 0 : 1
                Layout.columnSpan: ping.stacked ? 3 : 1
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.toPing.join(" ")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
            }
            Text {
                objectName: "task-owners-copy"
                Layout.row: 0
                Layout.column: 2
                Layout.minimumHeight: Theme.px(24)
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                text: I18n.t("owners.copy")
                color: copyCA.hovered || copyCA.keyboardFocused ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.underline: true
                ClickArea { id: copyCA; label: parent.text; onActivated: { AppController.copyToClipboard(root.toPing.join(" ")); AppController.showToast(I18n.t("settings.theme.copied")); } }
            }
        }
        Text {
            objectName: "task-owners-allset"
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            visible: root.report.found === true && root.requirements.length > 0 && root.toPing.length === 0
            textFormat: Text.PlainText
            text: I18n.t("owners.allSet")
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        GridLayout {
            Layout.fillWidth: true
            columns: root.width < Theme.px(400) ? 1 : 2
            visible: !!root.reviewAddress.key && root.candidates.length > 0
            enabled: !root.reviewAddress.busy
            AppComboBox {
                id: reviewer
                objectName: "task-owners-reviewer"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                model: root.candidates
                currentIndex: root.candidates.indexOf(root.activeReviewer)
                displayText: root.activeReviewer || I18n.t("ticket.owners.reviewer")
                Accessible.name: I18n.t("owners.reviewer")
                onActivated: index => { root.selectedReviewer = root.candidates[index] || ""; }
            }
            PillButton {
                objectName: "task-owners-request"
                text: I18n.t("owners.request")
                enabled: !!root.activeReviewer && !!root.reviewAddress.key && !root.reviewAddress.busy
                onClicked: {
                    if (!visible || !enabled) return;
                    confirmReview.snapshot = { owner: AppController.activeProfileId, identity: root.report.identity,
                                               task: root.taskId, key: root.reviewAddress.key, head: root.report.headSha,
                                               url: root.report.prUrl, handle: root.activeReviewer, gitlab: root.gitlab };
                    confirmReview.open();
                }
            }
        }

        SmallDialog {
            id: fileList
            preferredWidth: Theme.px(680)
            objectName: "task-owners-file-list"
            parent: QQC.Overlay.overlay
            property var items: []
            property string origin: ""
            title: I18n.t("owners.files").arg(items.length)
            eyebrow: origin && root.report.identity === origin ? root.report.label : ""
            fact: items.join("\n")
            factColor: Theme.text
            onClosed: { items = []; origin = ""; }
            onOpened: closeFiles.forceActiveFocus(Qt.TabFocusReason)
            buttons: [
                PillButton { id: closeFiles; text: I18n.t("review.close"); onClicked: fileList.close() }
            ]
        }

        // A long project URL or translated title may wrap on a narrow screen.
        // Keep both actions in view and let the existing dialog scroll the facts.
        SmallDialog {
            id: confirmReview
            preferredWidth: Theme.px(590)
            objectName: "owner-review-confirm"
            parent: QQC.Overlay.overlay
            property var snapshot: ({})
            readonly property bool current: !!snapshot.key && root.taskId === snapshot.task
                && AppController.activeProfileId === snapshot.owner && root.report.identity === snapshot.identity
                && root.reviewAddress.key === snapshot.key && root.report.headSha === snapshot.head
                && root.report.prUrl === snapshot.url && root.activeReviewer === snapshot.handle
                && root.candidates.includes(snapshot.handle)
            title: I18n.t("owners.request")
            factColor: Theme.text
            fact: I18n.t("owners.confirm").arg(snapshot.handle || "") + "\n"
                + (snapshot.url || "") + "\n" + (snapshot.head || "")
                + (snapshot.gitlab ? "\n\n" + I18n.t("owners.keep") : "")
                + (current ? "" : "\n\n" + I18n.t("ticketForm.changed"))
            onOpened: reviewCancel.forceActiveFocus(Qt.TabFocusReason)
            onClosed: snapshot = ({})
            buttons: [
                PillButton {
                    id: reviewCancel
                    objectName: "owner-review-cancel"
                    text: I18n.t("common.cancel")
                    onClicked: confirmReview.close()
                },
                PillButton {
                    objectName: "owner-review-send"
                    primary: true
                    text: I18n.t("owners.request")
                    enabled: confirmReview.opened && confirmReview.current && !root.reviewAddress.busy
                    onClicked: {
                        if (!enabled) return;
                        const item = confirmReview.snapshot;
                        confirmReview.close();
                        AppController.requestOwnerReview(item.task, item.key, item.url, item.head, item.handle);
                    }
                }
            ]
        }
    }
}
