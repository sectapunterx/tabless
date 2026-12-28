pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import TodoCpp

// Who owns what the task's open PR/MR changes, from CODEOWNERS on the target
// branch. Requests are opt-in per forge and confirmed for an exact PR and SHA.
ColumnLayout {
    id: root
    objectName: "task-owners"
    spacing: Theme.spXs

    property string taskId: ""
    // The title line; off where a block header above names the panel.
    property bool showTitle: true

    // Opening the task asks the forge again (cached for a minute), so the
    // panel is not stuck on what the last checkout found.
    function refresh() {
        if (root.taskId.length > 0) AppController.refreshGitForTaskBranch(root.taskId);
    }
    onTaskIdChanged: { root.selection = ""; root.refresh(); }
    Component.onCompleted: root.refresh()

    property int _rev: 0
    Connections {
        target: AppController
        function onCodeOwnersChanged() { root._rev++; }
    }
    property string selection: ""
    readonly property var reports: root._rev >= 0 && root.taskId.length > 0 ? AppController.codeOwnersReports(root.taskId) : []
    readonly property int position: Math.max(0, reports.findIndex(r => r.identity === selection))
    readonly property var report: reports[position] || ({})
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
    visible: root.known || root.reason.length > 0

    QQC.ComboBox {
        id: projects
        objectName: "task-owners-projects"
        Layout.fillWidth: true
        visible: root.reports.length > 1
        model: root.reports
        textRole: "label"
        currentIndex: root.position
        onActivated: index => { root.selection = root.reports[index].identity; }
    }
    Text {
        Layout.fillWidth: true
        visible: root.known && text.length > 0
        textFormat: Text.PlainText
        text: [projects.visible ? "" : root.report.label, root.report.branch,
               root.report.baseRef ? "→ " + root.report.baseRef : "", String(root.report.headSha || "").slice(0, 10)]
              .filter(Boolean).join("  ·  ")
        wrapMode: Text.Wrap
        color: Theme.textMuted
        font.family: Theme.fontMono
        font.pixelSize: Theme.fsXs
        ClickArea {
            enabled: !!root.report.prUrl
            label: parent.text
            tip: root.report.prUrl || ""
            onActivated: AppController.openExternalLink(root.report.prUrl)
        }
    }
    Text {
        Layout.fillWidth: true
        visible: root.known && root.requirements.length > 0
        textFormat: Text.PlainText
        text: I18n.t("owners.policy")
        wrapMode: Text.Wrap
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsXs
    }
    function stateColor(s) {
        return s === "approved" ? Theme.success
             : s === "missing" ? Theme.danger
             : s === "author" ? Theme.textDim : Theme.textMuted;
    }

    // "Владельцы кода · .github/CODEOWNERS"
    RowLayout {
        visible: root.showTitle || root.report.found === true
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
            textFormat: Text.PlainText
            text: String(root.report.location || "")
            color: Theme.textDim
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsXs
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

    Text {
        objectName: "task-owners-empty"
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        visible: root.known && (root.report.found !== true || root.requirements.length === 0)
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
                visible: root.gitlab || need.modelData.optional || need.modelData.approvals > 1
                textFormat: Text.PlainText
                text: [String(need.modelData.section || ""),
                       need.modelData.optional ? I18n.t("owners.optional") : "",
                       need.modelData.approvals > 1 ? I18n.t("owners.approvals").arg(need.modelData.approvedCount).arg(need.modelData.approvals) : ""]
                      .filter(s => s.length > 0).join(" · ")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Flow {
                Layout.fillWidth: true
                spacing: Theme.spSm
                Repeater {
                    model: need.modelData.owners || []
                    delegate: Text {
                        required property var modelData
                        objectName: "task-owners-owner"
                        text: modelData.handle + " · " + I18n.t("owners.state." + modelData.state)
                        textFormat: Text.PlainText
                        color: root.stateColor(modelData.state)
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.t("owners.files").arg((need.modelData.files || []).length)
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                    ClickArea {
                        label: parent.text
                        tip: (need.modelData.files || []).slice(0, 12).join("\n")
                    }
                }
            }
            Text {
                visible: need.modelData.state === "maybe"
                textFormat: Text.PlainText
                text: I18n.t("owners.maybe")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
        }
    }

    // "Кого пингануть: @a @b   Скопировать ники"
    RowLayout {
        objectName: "task-owners-ping"
        visible: root.toPing.length > 0
        spacing: Theme.spSm
        Text {
            textFormat: Text.PlainText
            text: I18n.t("owners.toPing") + ": "
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
        }
        Text {
            objectName: "task-owners-ping-list"
            Layout.fillWidth: true
            text: root.toPing.join(" ")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsSm
        }
        Text {
            objectName: "task-owners-copy"
            textFormat: Text.PlainText
            text: I18n.t("owners.copy")
            color: copyCA.hovered ? Theme.text : Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: true
            ClickArea { id: copyCA; label: parent.text; onActivated: { AppController.copyToClipboard(root.toPing.join(" ")); AppController.showToast(I18n.t("settings.theme.copied")); } }
        }
    }
    Text {
        objectName: "task-owners-allset"
        visible: root.report.found === true && root.requirements.length > 0 && root.toPing.length === 0
        textFormat: Text.PlainText
        text: I18n.t("owners.allSet")
        color: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    RowLayout {
        visible: !!root.reviewAddress.key && root.candidates.length > 0
        enabled: !root.reviewAddress.busy
        QQC.ComboBox {
            id: reviewer
            Layout.fillWidth: true
            model: root.candidates
            Accessible.name: I18n.t("owners.reviewer")
        }
        PillButton {
            text: I18n.t("owners.request")
            enabled: reviewer.currentText.length > 0
            onClicked: {
                confirmReview.snapshot = { task: root.taskId, key: root.reviewAddress.key, head: root.report.headSha,
                                           url: root.report.prUrl, handle: reviewer.currentText, gitlab: root.gitlab };
                confirmReview.open();
            }
            QQC.Dialog {
                id: confirmReview
                property var snapshot: ({})
                parent: QQC.Overlay.overlay
                anchors.centerIn: parent
                width: Theme.popupWidth(530, parent)
                padding: Theme.inset
                focus: true
                modal: true
                QQC.Overlay.modal: ModalScrim {}
                PopupArrival { popup: confirmReview }
                background: ModalSurface {}
                header: DialogHeader { text: I18n.t("owners.request") }
                contentItem: Text {
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    text: I18n.t("owners.confirm").arg(confirmReview.snapshot.handle || "") + "\n"
                        + (confirmReview.snapshot.url || "") + "\n" + (confirmReview.snapshot.head || "")
                        + (confirmReview.snapshot.gitlab ? "\n\n" + I18n.t("owners.keep") : "")
                }
                footer: DialogFooter {
                    PillButton { text: I18n.t("common.cancel"); onClicked: confirmReview.close() }
                    PillButton {
                        primary: true
                        text: I18n.t("owners.request")
                        enabled: !root.reviewAddress.busy && root.taskId === confirmReview.snapshot.task
                            && root.reviewAddress.key === confirmReview.snapshot.key && root.report.headSha === confirmReview.snapshot.head
                            && root.toPing.includes(confirmReview.snapshot.handle)
                        onClicked: {
                            const item = confirmReview.snapshot;
                            confirmReview.close();
                            AppController.requestOwnerReview(item.task, item.key, item.url, item.head, item.handle);
                        }
                    }
                }
            }
        }
    }
}
