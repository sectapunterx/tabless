pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp

// Who owns what the task's open PR/MR changes, from CODEOWNERS on the target
// branch (dogfood 2026-10-19), read only: each need with its owners — who
// approved, who is asked, who is not — and "Кого пингануть" with a copy of
// the handles. Tabless asks no one for a review; pinging is the user's move.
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
    onTaskIdChanged: root.refresh()
    Component.onCompleted: { root._syncWriteEnabled(); root.refresh(); }

    property int _rev: 0
    Connections {
        target: AppController
        function onCodeOwnersChanged() { root._rev++; root._syncWriteEnabled(); }
        function onMrThreadsChanged() { root._syncWriteEnabled(); }
        function onAppSettingsJsonChanged() { root._syncWriteEnabled(); }
    }
    readonly property var report: root._rev >= 0 && root.taskId.length > 0 ? AppController.codeOwnersOf(root.taskId) : ({})
    readonly property bool known: root.report.found !== undefined
    readonly property var requirements: root.report.requirements || []
    readonly property var toPing: root.report.toPing || []
    readonly property bool gitlab: root.report.flavor === "gitlab"
    readonly property string provider: root.gitlab ? "gitlab" : "github"
    property bool writeEnabled: false
    function _syncWriteEnabled() { root.writeEnabled = AppController.forgeWriteEnabled(root.provider); }
    onProviderChanged: root._syncWriteEnabled()
    readonly property var mr: root._rev >= 0 && root.taskId.length > 0
        ? (AppController.mrRevision, AppController.mrOf({ id: root.taskId })) : ({})
    readonly property bool mrOpen: String(root.mr.state || "") === "open"
    readonly property bool mrReady: String(root.mr.merge || "") === "ready"
    property string _confirmAction: ""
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
        Text {
            objectName: "task-owners-request"
            visible: root.writeEnabled && root.toPing.length > 0
            textFormat: Text.PlainText
            text: I18n.t("owners.requestReviewer")
            color: reqCA.hovered ? Theme.accent : Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: true
            ClickArea {
                id: reqCA
                label: parent.text
                onActivated: AppController.requestMrReviewers(root.taskId, root.toPing)
            }
        }
    }
    // Opt-in Approve / Merge review actions (read-only by default).
    RowLayout {
        objectName: "task-owners-actions"
        visible: root.writeEnabled && root.mrOpen
        Layout.fillWidth: true
        spacing: Theme.spMd
        Text {
            objectName: "task-owners-approve"
            textFormat: Text.PlainText
            text: I18n.t("mr.action.approve")
            color: approveCA.hovered ? Theme.success : Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: true
            ClickArea {
                id: approveCA
                label: parent.text
                onActivated: {
                    root._confirmAction = "approve";
                    confirmPopup.open();
                }
            }
        }
        Text {
            objectName: "task-owners-merge"
            visible: root.mrReady
            textFormat: Text.PlainText
            text: I18n.t("mr.action.merge")
            color: mergeCA.hovered ? Theme.success : Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.weight: Theme.fwTitle
            font.underline: true
            ClickArea {
                id: mergeCA
                label: parent.text
                onActivated: {
                    root._confirmAction = "merge";
                    confirmPopup.open();
                }
            }
        }
    }
    QQC.Dialog {
        id: confirmPopup
        objectName: "task-owners-confirm"
        modal: true
        parent: QQC.Overlay.overlay
        x: parent ? Math.round((parent.width - width) / 2) : 0
        y: parent ? Math.round((parent.height - height) / 2) : 0
        title: root._confirmAction === "merge" ? I18n.t("mr.action.mergeConfirmTitle") : I18n.t("mr.action.approveConfirmTitle")
        standardButtons: QQC.Dialog.Ok | QQC.Dialog.Cancel
        onAccepted: {
            if (root._confirmAction === "merge") AppController.mergeMr(root.taskId);
            else if (root._confirmAction === "approve") AppController.approveMr(root.taskId);
            root._confirmAction = "";
        }
        onRejected: root._confirmAction = ""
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
}
