pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import "PopupStack.js" as PopupStack
import TodoCpp
import "IssueType.js" as IssueKind

// A read-through view for Jira issues outside the active profile's board.
// Viewing a colleague's work must not import it, change a filter or add a link.
SmallDialog {
    id: root
    objectName: "related-issue-dialog"
    preferredWidth: Theme.px(690)
    readonly property bool topLayer: root.opened && PopupStack.isTopmost(root, QQC.Overlay.overlay)
    closePolicy: QQC.Popup.CloseOnPressOutside
    Shortcut {
        sequence: "Escape"
        autoRepeat: false
        enabled: root.opened && root.topLayer
        onActivated: root.dismissTop()
    }
    Shortcut {
        sequences: [StandardKey.Find]
        enabled: root.opened && root.showingFields && root.topLayer
        onActivated: fieldsView.findInPage()
    }
    signal openTask(string id)

    property string taskId: ""
    property string profileId: ""
    property var source: ({})
    property var issue: ({})
    property var trail: []
    property string pending: ""
    property string feedback: ""
    property bool expanded: false
    property bool directFields: false
    readonly property var fieldRows: root.details.jiraFields || []
    readonly property bool showingFields: root.expanded && root.loaded && root.fieldRows.length > 0
    property bool loaded: false
    property var creator: null
    readonly property var details: root.issue.details || ({})
    readonly property var higher: root.details.parent || ({})
    readonly property bool epic: root.details.isEpic === true || IssueKind.kind(root.issue.issueType) === "epic"
    readonly property bool subtask: root.details.isSubtask === true || IssueKind.kind(root.issue.issueType) === "subtask"
    readonly property bool canCreate: root.loaded && !root.subtask && !root.pending && root.source.write === true
    readonly property var access: {
        if (!root.taskId) return {};
        if (root.loaded && !root.subtask) return IntegrationActivity.creationAccess(AppController, root.source);
        if (root.source.key) return {};
        const account = AppController.taskTrackerConnection(root.taskId);
        if (account.missing) return {text:I18n.t(account.noSource ? "access.noSource" : "access.original").arg("Jira"), noSource:account.noSource};
        const row = IntegrationActivity.sourceRow(AppController, "jira", account);
        if (row) return {text:IntegrationActivity.connectionReason(row, "Jira"), row:row};
        const pause = IntegrationActivity.postingPause(AppController, "jira", false);
        if (pause) return {text:IntegrationActivity.pauseReason(pause, "Jira"), row:"int-card-jira"};
        return {text:I18n.t("ticketForm.connection")};
    }
    readonly property string url: String(root.issue.url || "")
    readonly property string newLabel: I18n.t(root.epic ? "ticketForm.createInEpic" : "ticketForm.createChild")

    function connection(id) {
        const matches = AppController.ticketSources(id).filter(s => s.provider === "jira" && !!s.parent);
        return matches.length === 1 ? matches[0] : {};
    }
    function current() {
        if (!root.taskId || root.profileId !== AppController.activeProfileId) return false;
        const now = root.connection(root.taskId);
        return !!now.key && now.key === root.source.key && now.address === root.source.address && now.account === root.source.account;
    }
    function start(id, item, createNow, allFields) {
        if (!id || !item || !item.key || root.visible || root.creator) return;
        if (!createNow && item.localId) {
            root.openTask(item.localId);
            return;
        }
        root.directFields = allFields === true;
        root.expanded = root.directFields;
        root.profileId = AppController.activeProfileId;
        root.taskId = id;
        root.source = root.connection(id);
        root.trail = [];
        root.issue = item;
        root.feedback = "";
        root.loaded = false;
        if (createNow && root.source.write && root.source.parent === item.key) {
            root.loaded = true;
            root.createChild(root.epic ? "epic" : "subtask");
            return;
        }
        root.open();
        root.read();
    }
    function read() {
        if (root.pending || !root.issue.key) return;
        root.feedback = "";
        root.loaded = false;
        if (!root.current()) {
            root.feedback = root.access.text || I18n.t("ticketForm.connection");
            return;
        }
        const request = String(Date.now());
        root.pending = root.source.key + "\nview:" + request;
        AppController.ticketAction(root.taskId, root.source.key, "preview",
                                   { lookup: root.issue.key, request: request });
    }
    function createChild(kind) {
        if (!root.canCreate || root.creator || !root.current()) return;
        const fresh = root.connection(root.taskId);
        if (!fresh.write) { root.source = fresh; return; }
        root.creator = createDialog.createObject(root.parent);
        root.creator.start(root.taskId, { key: root.issue.key, summary: root.issue.summary,
            project: kind === "epic" ? (fresh.project || root.issue.key.split("-")[0]) : root.issue.key.split("-")[0],
            target: fresh.key, relation: kind });
        if (root.creator && !root.creator.visible) root.creator.destroy();
    }
    function back() {
        if (!root.trail.length) { root.close(); return; }
        root.pending = "";
        root.expanded = false;
        root.issue = root.trail[root.trail.length - 1];
        root.trail = root.trail.slice(0, -1);
        root.feedback = "";
        root.loaded = true;
        closeButton.forceActiveFocus(Qt.TabFocusReason);
    }
    function dismissTop() {
        if (root.creator && root.creator.visible) return root.creator.dismissTop();
        if (!root.visible) return false;
        if (root.showingFields && fieldsView.clearFind()) return true;
        if (root.showingFields && !root.directFields) {
            root.expanded = false;
            toggleFields.forceActiveFocus(Qt.OtherFocusReason);
            return true;
        }
        root.back();
        return true;
    }

    eyebrow: ["Jira", root.issue.key, root.issue.issueType, root.issue.status].filter(Boolean).join("  ·  ")
    title: String(root.issue.summary || root.issue.key || "")
    fact: !root.showingFields && root.issue.assignee ? I18n.t("ticketForm.assignee").arg(root.issue.assignee) : ""
    factColor: Theme.textMuted
    onOpened: closeButton.forceActiveFocus(Qt.OtherFocusReason)
    onClosed: {
        root.pending = "";
        root.loaded = false;
        root.trail = [];
        root.issue = ({});
        root.source = ({});
        root.taskId = "";
    }

    Component {
        id: createDialog
        TicketDialog {
            onOpenTask: id => {
                if (root.visible) root.close();
                root.openTask(id);
            }
            onClosed: destroy()
        }
    }
    Connections {
        target: AppController
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onMrRevisionChanged() {
            if (!root.source.key) return;
            if (!root.current()) root.close();
            else root.source = root.connection(root.taskId);
        }
        function onTicketActionFinished(id: string, target: string, result: var, error: string) {
            if (!root.pending || target !== root.pending || id !== root.taskId) return;
            root.pending = "";
            if (!root.current()) { root.close(); return; }
            root.feedback = error || (!result || result.key !== root.issue.key ? I18n.t("ticketForm.changed") : "");
            if (!root.feedback) {
                root.issue = result;
                root.loaded = true;
            }
        }
    }
    PillButton {
        id: toggleFields
        objectName: "related-show-fields"
        visible: root.loaded && root.fieldRows.length > 0
        text: root.showingFields ? I18n.t("ticketForm.backToIssue")
                                 : I18n.t("ticketForm.issueFields") + " · " + root.fieldRows.length
        small: true
        onClicked: {
            root.directFields = false;
            root.expanded = !root.expanded;
        }
    }
    JiraIssueFields {
        id: fieldsView
        Layout.fillWidth: true
        fields: root.fieldRows
        visible: root.showingFields
        onVisibleChanged: if (visible) reset()
    }
    PillButton {
        objectName: "related-higher"
        visible: !root.showingFields && !!root.higher.key && root.higher.key !== root.issue.key && !root.trail.some(t => t.key === root.higher.key)
        Layout.maximumWidth: parent.width
        text: "↳ " + [IssueKind.kind(root.higher.issueType) === "epic" ? I18n.t("relations.epic") : root.higher.issueType,
                      root.higher.key, root.higher.summary].filter(Boolean).join(" · ")
        small: true
        onClicked: {
            root.trail = root.trail.concat([root.issue]);
            root.issue = root.higher;
            root.read();
        }
    }
    Text {
        objectName: "related-create-hint"
        Layout.fillWidth: true
        visible: root.loaded && !!root.access.text && !root.showingFields
        text: root.access.text || ""
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }
    SelectableText {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: !root.showingFields && !!text
        textFormat: TextEdit.PlainText
        text: root.pending ? I18n.t("ticketForm.loadingIssue") : root.feedback || String(root.issue.body || "")
        color: root.pending ? Theme.textMuted : root.feedback ? Theme.warning : Theme.text
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        wrapMode: TextEdit.Wrap
    }

    buttons: [
        PillButton {
            id: closeButton
            objectName: "related-close"
            text: I18n.t(root.trail.length ? "ticketForm.back" : "common.close")
            onClicked: root.back()
        },
        PillButton {
            objectName: "related-browser"
            visible: !!root.url && !root.access.noSource && AppController.isSafeLink(root.url)
            text: I18n.t("relations.openInTracker").arg("Jira") + " ↗"
            onClicked: AppController.openExternalLink(root.url)
        },
        PillButton {
            objectName: "related-retry"
            visible: !!root.feedback && !!root.source.key
            text: I18n.t("ticketForm.retryRelated")
            onClicked: root.read()
        },
        PillButton {
            objectName: "related-permissions"
            visible: !!root.access.row && !root.pending && !root.showingFields
            text: root.access.row === "int-write-create-jira" ? I18n.t("ticketForm.configureCreate")
                : IntegrationActivity.connectionAction(root.access.row || "")
            onClicked: {
                const row = root.access.row;
                if (!row || root.profileId !== AppController.activeProfileId || (root.source.key && !root.current())) return;
                root.close();
                AppController.trackerSettingsRequested("jira", row);
            }
        },
        PillButton {
            objectName: "related-create"
            visible: root.canCreate
            text: root.newLabel
            primary: true
            onClicked: root.createChild(root.epic ? "epic" : "subtask")
        }
    ]
}
