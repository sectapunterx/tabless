pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as QQC
import QtQuick.Layouts
import TodoCpp
import "IssueType.js" as IssueKind
import "PopupStack.js" as PopupStack

QQC.Popup {
    id: root
    objectName: "ticket-dialog"
    modal: true
    focus: true
    anchors.centerIn: QQC.Overlay.overlay
    QQC.Overlay.modal: ModalScrim {}
    readonly property bool compact: !QQC.Overlay.overlay || QQC.Overlay.overlay.width < Theme.px(1000)
                                    || QQC.Overlay.overlay.height < Theme.px(700)
    width: Theme.popupWidth(Theme.px(root.compact ? 626 : 760), QQC.Overlay.overlay)
    height: Theme.popupHeight(Math.min(Theme.px(root.compact ? 636 : 806),
        Math.max(Theme.px(214), content.implicitHeight + 2 * padding)), QQC.Overlay.overlay)
    padding: root.compact ? Theme.spXl : Theme.inset
    closePolicy: QQC.Popup.NoAutoClose
    QQC.Overlay.onPressed: if (PopupStack.isTopmost(root, QQC.Overlay.overlay)
        && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.dismissTop()
    background: ModalSurface {}
    PopupArrival { popup: root }

    signal openTask(string id)
    property var controller: AppController
    property string owner: ""
    property string taskId: ""
    property var contextIssue: ({})
    property bool changingProject: false
    readonly property bool inEpic: root.contextIssue.relation === "epic"
    readonly property bool related: !!root.contextIssue.relation
    readonly property string target: root.related
        ? root.source.key + "\n" + root.contextIssue.relation + "\n" + root.contextIssue.key
        : String(root.source.key || "")
    readonly property string relatedAction: I18n.t(root.contextIssue.relation === "epic" ? "ticketForm.createInEpic" : "ticketForm.createChild")
    property var sources: []
    property var unresolved: []
    property var source: ({})
    property var form: ({})
    property var values: ({})
    property var submitted: ({})
    property var linked: ({})
    property var choices: []
    property bool suggestedKey: false
    property int picked: -1
    property string choiceUrl: ""
    readonly property bool localCopies: root.choices.length > 0 && !!root.choices[0].choice
    readonly property var selection: root.choices[root.picked] || ({})
    property var lookups: ({})
    property string draftProject: ""
    property string lookupProject: ""
    property string checkedParent: ""
    property string typeId: ""
    property string requestedType: ""
    property bool creating: false
    property bool restoring: false
    property bool pending: false
    property string receipt: ""
    property string feedback: ""
    property string action: ""
    readonly property bool busy: root.action.length > 0
    readonly property bool jira: root.source.provider === "jira"
    readonly property bool canCreate: root.source.write === true
    readonly property bool needsGrant: {
        if (root.canCreate || !(AppController.providerBadges[root.source.provider] || {}).createsTickets) return false;
        const settings = root.controller && root.controller.appSettings || {};
        return ((settings.integrations || {})[root.source.provider] || {}).writeCreate !== true;
    }
    readonly property bool showDraft: (root.creating || root.pending) && !root.linked.linked
    readonly property bool protectedFields: root.creating && !root.pending && (Object.keys(root.values).length > 0
        || (!root.related && !!parentKey.text && parentKey.text !== String(root.source.parent || "")))
    readonly property string projectKey: root.jira ? project.text.trim().toUpperCase() : project.text.trim()
    readonly property bool needsParent: !!root.form.requiresParent && (!root.form.parent
        || root.form.parent !== parentKey.text.trim().toUpperCase())
    readonly property bool checkNeeded: !root.form.stamp || root.needsParent
    readonly property bool ready: !root.busy && !root.pending && root.canCreate && root.creating
                                  && !root.linked.linked && !root.checkNeeded && !!summary.text.trim() && details.complete
                                  && (!root.form.requiresBody || !!body.text.trim())
                                  && (root.form.description !== false || !body.text)
    readonly property var types: root.form.types || []
    readonly property string problem: {
        if (!root.showDraft || root.pending || root.busy || root.checkNeeded) return "";
        if (!summary.text.trim()) return I18n.t("ticketForm.required").arg(I18n.t("ticketForm.title"));
        if (root.form.description === false && body.text) return I18n.t("ticketForm.noBody");
        if (root.form.requiresBody && !body.text.trim()) return I18n.t("ticketForm.required").arg(I18n.t("ticketForm.body"));
        return details.feedback;
    }
    readonly property bool creatingNow: root.action === "create" || (root.action === "waiting" && root.pending)

    property var preferences: ({})
    property string appliedScope: ""
    property var people: ({})
    readonly property bool customForm: root.jira && !!root.form.formScope && root.creating && !root.pending && !root.linked.linked
    property bool revealBody: false
    property bool fromBodyTemplate: false
    property bool fromTitleTemplate: false
    function removeTemplates() {
        const restoring = root.restoring;
        root.restoring = true;
        if (root.fromBodyTemplate) body.text = "";
        if (root.fromTitleTemplate) summary.text = "";
        root.fromTitleTemplate = false;
        root.fromBodyTemplate = false;
        root.restoring = restoring;
    }
    readonly property bool hideBody: root.customForm && root.form.description === true && !root.form.requiresBody
                                     && !!(root.preferences.description || {}).hidden && !root.revealBody
    onCustomFormChanged: root.revealBody = false
    onPreferencesChanged: root.revealBody = false
    readonly property var configurable: {
        const rows = Array.from(root.form.fields || []);
        if (root.form.description === true)
            rows.unshift({ key: "description", label: I18n.t("ticketForm.body"), kind: "textarea", required: !!root.form.requiresBody });
        if (root.related)
            rows.unshift({ key: "summary", label: I18n.t("ticketForm.title"), kind: "string", required: true });
        return rows;
    }
    function fieldOptions() {
        if (!root.customForm || root.busy || !root.current()) return;
        const values = {};
        for (const f of root.configurable) {
            if (f.key === "description") values[f.key] = body.text;
            else if (f.key === "summary") values[f.key] = summary.text;
            else if (details.valid(f)) values[f.key] = String(root.values[f.key] || "");
        }
        options.start(root.configurable, values, details.names, root.preferences, [root.projectKey, typeBox.currentText].filter(Boolean).join(" · "));
    }
    function collectPeople() {
        const names = {};
        for (const f of root.form.fields || []) {
            if (f.kind !== "user" && f.kind !== "users") continue;
            for (const id of String(root.values[f.key] || "").split(",")) {
                const key = "." + id.trim();
                if (details.names[key]) names[key] = details.names[key];
            }
        }
        return names;
    }
    function restoreDefaults(result) {
        root.preferences = result.preferences || {};
        if (!result.formScope) return;
        const existing = root.appliedScope === result.formScope;
        const next = Object.assign({}, root.values);
        const names = Object.assign({}, root.people);
        const missing = [];
        if (!existing) {
            for (const key of Object.keys(root.preferences)) {
                const saved = root.preferences[key];
                if (!saved.value) continue;
                if (key === "summary" && !root.related) continue;
                const f = root.configurable.find(item => item.key === key);
                if (!f || !f.kind || f.kind !== saved.kind || (f.schemaType || "") !== (saved.schemaType || "")) {
                    missing.push(saved.label || key);
                    continue;
                }
                if (key === "summary") {
                    if (root.related && !summary.text) {
                        summary.text = saved.value;
                        root.fromTitleTemplate = true;
                    }
                    continue;
                }
                if (key === "description") {
                    if (!body.text) {
                        body.text = saved.value;
                        root.fromBodyTemplate = true;
                    }
                    continue;
                }
                if (String(next[key] || "").trim()) continue;
                if (!details.valid(f, saved.value)) {
                    missing.push(f.label);
                    continue;
                }
                next[key] = saved.value;
                if (saved.people) Object.assign(names, saved.people);
            }
        }
        root.appliedScope = result.formScope;
        root.values = next;
        root.people = names;
        details.names = names;
        if (missing.length) root.feedback = I18n.t("ticketForm.staleDefaults").arg(missing.join(", "));
    }
    JiraCreateOptions {
        id: options
        onSaveRequested: next => {
            if (!root.current() || root.busy || !root.customForm) {
                options.saving = false;
                options.error = I18n.t("ticketForm.changed");
                return;
            }
            root.action = "defaults";
            root.controller.ticketAction(root.taskId, root.target, "defaults", {
                project: root.projectKey, type: root.typeId, formScope: root.form.formScope,
                before: root.preferences, after: next
            });
        }
    }

    function accountName(entry, hideSite) {
        const site = String(entry.site || "").split(/[?#]/)[0].replace(/^https?:\/\/(?:[^/]*@)?/i, "");
        return [entry.name, entry.account !== entry.name ? entry.account : "", hideSite ? "" : site].filter(Boolean).join(" · ");
    }
    function choiceName(item, shortLabel) {
        if (item.choice) return [item.id, item.archived ? I18n.t("filter.archived") : item.column,
            shortLabel ? "" : item.title].filter(Boolean).join(" · ");
        const time = new Date(item.created || "");
        const when = isNaN(time.getTime()) ? item.created : I18n.fmtDateTime(time, "dayMonthYear");
        return [item.key, when, item.author].filter(Boolean).join(" · ");
    }
    function clearChoices() {
        root.picked = -1;
        root.choices = [];
        root.suggestedKey = false;
        root.choiceUrl = "";
    }
    function current() {
        if (!root.taskId || root.owner !== root.controller.activeProfileId) return false;
        return root.controller.ticketSources(root.taskId).some(s => s.key === root.source.key
            && s.address === root.source.address && s.account === root.source.account && s.write === root.source.write);
    }
    function pendingSources() {
        return root.sources.filter(s => root.controller.ticketDraft(root.taskId, s.key).pending).map(s => s.key);
    }
    function start(id, issue) {
        if (root.visible || !id) return;
        root.taskId = id;
        root.owner = root.controller.activeProfileId;
        root.changingProject = false;
        root.contextIssue = issue || {};
        root.sources = root.controller.ticketSources(id).filter(s => !root.related
            || (s.provider === "jira" && s.key === root.contextIssue.target && !!s.parent && s.write));
        if (!root.sources.length) {
            if (root.related) root.controller.showToast(I18n.t("ticketForm.changed"));
            root.taskId = "";
            root.contextIssue = ({});
            return;
        }
        // A lost response can belong to a different connection from the
        // first one in the list. Reopening must return to verification.
        root.unresolved = root.sources.length > 1 ? root.pendingSources() : [];
        const index = root.sources.findIndex(s => s.key === root.unresolved[0]);
        root.selectSource(Math.max(0, index));
        root.open();
    }
    function rememberSearch() {
        if (root.pending || !root.source.key) return;
        root.lookups[root.source.key] = {project: root.creating ? root.lookupProject : project.text, key: key.text};
    }
    function selectSource(i) {
        if (!root.sources[i] || root.busy) return;
        const fresh = root.controller.ticketSources(root.taskId).find(s => s.key === root.sources[i].key);
        if (!fresh || root.controller.activeProfileId !== root.owner) {
            root.close();
            return;
        }
        root.rememberSearch();
        root.restoring = true;
        root.source = fresh;
        root.linked = ({});
        root.clearChoices();
        root.feedback = "";
        root.form = ({});
        const data = root.controller.ticketDraft(root.taskId, root.target);
        const search = root.lookups[root.source.key] || {};
        root.pending = !!data.pending;
        root.receipt = String(data.receipt || "");
        root.creating = root.canCreate;
        root.action = (root.related ? (root.source.childRequests || []).includes(root.target) : root.source.busy) ? "waiting" : "";
        root.appliedScope = String(data.formScope || "");
        root.preferences = ({});
        root.people = data.people || {};
        root.fromTitleTemplate = !!data.fromTitleTemplate;
        root.fromBodyTemplate = !!data.fromBodyTemplate;
        root.typeId = String(data.type || "");
        root.values = data.values || {};
        root.draftProject = String(data.project ?? (root.related ? root.contextIssue.project : root.source.project) ?? "");
        root.lookupProject = String(search.project ?? root.draftProject);
        project.text = root.creating || root.pending ? root.draftProject : root.lookupProject;
        parentKey.text = String(root.related ? root.contextIssue.key : data.parent ?? root.source.parent ?? "");
        key.text = root.pending ? root.receipt : String(search.key || "");
        summary.text = String(data.title === undefined ? (root.related ? "" : root.controller.taskById(root.taskId).title || "") : data.title);
        body.text = String(data.body || "");
        root.restoring = false;
        if (root.opened) root.focusFirst();
    }
    function switchMode(create) {
        if (root.busy || root.pending || !root.canCreate || root.creating === create) return;
        root.clearChoices();
        if (root.creating) root.draftProject = project.text;
        else root.lookupProject = project.text;
        root.creating = create;
        project.text = create ? root.draftProject : root.lookupProject || root.draftProject;
        root.feedback = "";
        root.focusFirst();
    }
    function focusFirst() {
        if (!root.opened) return;
        scroll.contentItem.contentY = 0;
        if (root.busy) closeButton.forceActiveFocus(Qt.TabFocusReason);
        else if (root.linked.linked) openLinked.forceActiveFocus(Qt.TabFocusReason);
        else if (root.choices.length) choicesBox.forceActiveFocus(Qt.TabFocusReason);
        else if (root.receipt) lookup.forceActiveFocus(Qt.TabFocusReason);
        else if (!root.pending && !root.projectKey) project.focusField();
        else if (!root.creating || root.pending) key.focusField();
        else if (root.needsParent) parentKey.focusField();
        else if (check.visible) check.forceActiveFocus(Qt.TabFocusReason);
        else summary.input.forceActiveFocus(Qt.TabFocusReason);
    }
    function payload() {
        const data = {project: root.projectKey, type: root.typeId, title: summary.text, body: body.text,
                values: Object.assign({}, root.values),
                parent: !root.form.stamp || root.form.requiresParent ? parentKey.text.trim().toUpperCase() : "",
                stamp: root.form.stamp || ""};
        if (root.jira && (root.form.formScope || root.appliedScope)) {
            data.formScope = root.appliedScope;
            if (root.fromTitleTemplate) data.fromTitleTemplate = true;
            if (root.fromBodyTemplate) data.fromBodyTemplate = true;
            data.people = root.form.formScope ? root.collectPeople() : root.people;
        }
        if (root.related) {
            data.relation = root.contextIssue.relation;
            data.epicField = String(root.form.epicField || "");
        }
        return data;
    }
    function save() {
        if (root.visible && !root.busy && !root.restoring && root.creating && !root.pending && !root.linked.linked
            && root.taskId && root.owner === root.controller.activeProfileId)
            root.controller.saveTicketDraft(root.taskId, root.target, root.related && !summary.text && !body.text
                && !Object.keys(root.values).length ? {} : root.payload());
    }
    function editProject() {
        root.feedback = "";
        root.clearChoices();
        if (!root.creating || root.pending || root.protectedFields) return;
        root.removeTemplates();
        root.typeId = "";
        root.appliedScope = "";
        root.preferences = ({});
        root.people = ({});
        root.form = ({});
        root.values = ({});
        parentKey.text = root.related ? root.contextIssue.key : "";
        root.save();
    }
    function change(nextType) {
        if (root.busy || root.pending || !root.creating || reset.visible) return;
        root.requestedType = nextType;
        if (root.protectedFields) reset.open();
        else root.applyChange();
    }
    function applyChange() {
        const type = root.requestedType;
        root.feedback = "";
        root.values = ({});
        root.removeTemplates();
        root.typeId = type;
        root.appliedScope = "";
        root.preferences = ({});
        root.people = ({});
        root.form = type ? {types: root.types} : {};
        parentKey.text = root.related ? root.contextIssue.key : root.projectKey === root.source.project && type ? String(root.source.parent || "") : "";
        if (type) root.request("form");
        else {
            root.changingProject = root.inEpic;
            root.save();
            project.focusField();
        }
    }
    function request(which) {
        if (root.busy || !root.taskId) return;
        if (!root.current()) {
            root.close();
            return;
        }
        let data;
        if (which === "create") {
            if (!root.unchanged()) return;
            data = root.submitted;
        } else if (which === "form") {
            if (!root.creating || root.pending || !root.projectKey) return;
            root.save();
            root.checkedParent = root.related || root.form.requiresParent ? parentKey.text.trim().toUpperCase() : "";
            data = {project: root.projectKey, type: root.typeId, parent: root.checkedParent};
            if (root.related) data.relation = root.contextIssue.relation;
        } else {
            // Looking up a link never needs the separate creation draft.
            if (which === "find") {
                if (root.suggestedKey) key.text = "";
                root.clearChoices();
            }
            if (which !== "find" && root.choices.length && root.picked < 0) return;
            data = {project: root.projectKey, lookup: key.text.trim()};
            if (which !== "find" && root.localCopies) data.localChoice = root.selection.choice;
        }
        root.action = which;
        root.feedback = "";
        root.controller.ticketAction(root.taskId, root.target, which, data);
    }
    function ask() {
        if (!root.ready || confirmation.visible || reset.visible) return;
        root.save();
        root.submitted = root.payload();
        confirmation.review = [typeBox.currentText, root.submitted.parent
            ? root.submitted.parent + " · " + String(root.form.parentTitle || "") : ""].filter(Boolean).join(" · ");
        confirmation.fieldSummary = details.summary();
        confirmation.open();
    }
    function unchanged() {
        return root.ready && !!root.submitted.stamp && JSON.stringify(root.submitted) === JSON.stringify(root.payload());
    }
    function dismissTop() {
        if (options.visible) { options.dismissTop(); return true; }
        if (details.calendarOpen()) { details.closeCalendar(); return true; }
        if (!root.opened || confirmation.visible || reset.visible || leave.visible) return false;
        if (fieldQuery.visible && fieldQuery.text) { fieldQuery.text = ""; fieldQuery.focusField(); return true; }
        if (root.creatingNow) leave.open();
        else root.close();
        return true;
    }
    function focusProblem() {
        if (!root.problem || !root.showDraft || root.pending || root.busy) return;
        if (!summary.text.trim()) summary.focusField();
        else if ((root.form.requiresBody && !body.text.trim()) || (root.form.description === false && body.text)) {
            root.revealBody = true;
            body.forceActiveFocus(Qt.TabFocusReason);
        } else {
            fieldQuery.text = "";
            details.focusProblem();
        }
    }

    onOpened: {
        if (root.related && !root.busy && !root.pending) root.request("form");
        else if (root.unresolved.length > 1) sourcesBox.forceActiveFocus(Qt.TabFocusReason);
        else root.focusFirst();
    }
    onAboutToHide: {
        options.close();
        details.closeCalendar();
        confirmation.close();
        reset.close();
        leave.close();
    }
    onClosed: {
        root.taskId = "";
        root.owner = "";
        root.action = "";
        root.source = ({});
        root.preferences = ({});
        root.people = ({});
        root.appliedScope = "";
        root.contextIssue = ({});
        root.sources = [];
        root.unresolved = [];
        root.submitted = ({});
        root.form = ({});
        root.values = ({});
        root.lookups = ({});
        root.linked = ({});
        root.clearChoices();
        root.draftProject = "";
        root.lookupProject = "";
        root.checkedParent = "";
        root.receipt = "";
        root.feedback = "";
        project.text = "";
        summary.text = "";
        body.text = "";
        parentKey.text = "";
        key.text = "";
    }
    Connections {
        target: root.controller
        enabled: root.visible
        function onActiveProfileChanged() { root.close(); }
        function onMrRevisionChanged() {
            if (root.taskId && !root.current()) root.close();
        }
        function onTicketActionFinished(id: string, target: string, result: var, error: string) {
            if (id !== root.taskId) return;
            if (target !== root.target) {
                // A request left running before reopening can finish while
                // another account is selected. Update only its menu marker.
                if (root.unresolved.includes(target) && root.current()) root.unresolved = root.pendingSources();
                return;
            }
            if (!root.busy) return;
            if (!root.current()) {
                root.close();
                return;
            }
            const localSettings = root.action === "defaults";
            root.action = "";
            if (localSettings) {
                options.saving = false;
                if (error) { options.error = error; return; }
                root.preferences = result.preferences || {};
                root.feedback = "";
                options.close();
                return;
            }
            leave.close();
            root.feedback = error;
            const data = root.controller.ticketDraft(root.taskId, root.target);
            if (root.sources.length > 1 && !!data.pending !== root.pending) root.unresolved = root.pendingSources();
            root.pending = !!data.pending;
            root.receipt = String(data.receipt || "");
            if (error) {
                // A local copy can disappear while verification is running.
                // Retry from the confirmed issue key, not the vanished copy.
                if (root.localCopies) root.clearChoices();
                if (root.receipt) key.text = root.receipt;
                if (root.creating && error === I18n.t("ticketForm.changed")) root.form = ({});
                scroll.contentItem.contentY = 0;
                closeButton.forceActiveFocus(Qt.TabFocusReason);
                return;
            }
            root.clearChoices();
            if (result.localChoices || result.candidates) {
                root.choices = result.localChoices || result.candidates;
                root.choiceUrl = String(result.url || "");
                key.text = String(result.key || "");
            } else if (result.candidate) {
                key.text = result.candidate;
                root.suggestedKey = true;
                root.feedback = I18n.t("ticketForm.candidate").arg(result.candidate);
            } else if (result.linked) {
                root.linked = result;
            } else if (result.stamp) {
                root.changingProject = false;
                root.form = result;
                root.typeId = String(result.type || "");
                if (result.requiresParent && !result.parent && !!parentKey.text.trim() && !root.checkedParent) {
                    root.request("form");
                    return;
                }
                root.restoring = true;
                root.restoreDefaults(result);
                root.restoring = false;
                root.save();
            }
            root.focusFirst();
        }
    }

    SmallDialog {
        id: confirmation
        objectName: "ticket-confirm"
        property string review: ""
        property string fieldSummary: ""
        preferredWidth: Theme.px(root.compact ? 564 : 696)
        title: root.related ? I18n.t(root.inEpic ? "ticketForm.confirmEpic" : "ticketForm.confirmChild").arg(root.contextIssue.key || "")
                            : I18n.t("ticketForm.confirm")
        eyebrow: [root.accountName(root.source), root.submitted.project].filter(Boolean).join(" · ")
        fact: String(root.submitted.title || "") + (review ? "\n" + review : "")
              + (root.submitted.body ? "\n\n" + root.submitted.body : "")
              + (fieldSummary ? "\n\n" + fieldSummary : "")
        factColor: Theme.textMuted
        onOpened: cancel.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: confirmation.close()
        onClosed: { review = ""; fieldSummary = ""; }
        buttons: [
            PillButton {
                id: cancel
                text: I18n.t("common.cancel")
                onClicked: confirmation.close()
            },
            PillButton {
                objectName: "ticket-confirm-send"
                primary: true
                text: root.related ? I18n.t("ticketForm.createJira") : I18n.t("ticketForm.create")
                enabled: confirmation.opened && root.unchanged() && !!root.taskId
                onClicked: {
                    if (!enabled) return;
                    confirmation.close();
                    root.request("create");
                }
            }
        ]
    }
    SmallDialog {
        id: reset
        objectName: "ticket-change-form"
        title: I18n.t(root.requestedType ? "ticketForm.changeType" : "ticketForm.changeProject")
        fact: I18n.t("ticketForm.replaceFields") + "\n" + [parentKey.text, details.summary()].filter(Boolean).join("\n")
        onOpened: keep.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: reset.close()
        buttons: [
            PillButton { id: keep; text: I18n.t("common.cancel"); onClicked: reset.close() },
            PillButton {
                objectName: "ticket-confirm-change"
                text: I18n.t("ticketForm.resetFields")
                danger: true
                onClicked: if (reset.opened) { reset.close(); root.applyChange(); }
            }
        ]
    }
    SmallDialog {
        id: leave
        objectName: "ticket-close-pending"
        title: I18n.t("ticketForm.leave")
        fact: I18n.t("ticketForm.inFlight")
        onOpened: stay.forceActiveFocus(Qt.TabFocusReason)
        onAccepted: leave.close()
        buttons: [
            PillButton { id: stay; text: I18n.t("common.cancel"); onClicked: leave.close() },
            PillButton { text: I18n.t("review.close"); onClicked: if (leave.opened) { leave.close(); root.close(); } }
        ]
    }
    component Caption: Text {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        wrapMode: Text.Wrap
    }

    contentItem: ColumnLayout {
        id: content
        spacing: root.compact ? Theme.spMd : Theme.spXl
        Keys.onShortcutOverride: event => {
            if (event.key === Qt.Key_Escape || (event.matches(StandardKey.Find) && fieldQuery.visible))
                event.accepted = true;
        }
        Keys.onPressed: event => {
            if (event.matches(StandardKey.Find) && fieldQuery.visible) {
                event.accepted = true;
                fieldQuery.focusField();
            } else if (root.ready && (event.modifiers & Qt.ControlModifier)
                    && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                const editor = content.Window.activeFocusItem;
                const line = editor as TextInput;
                const area = editor as TextEdit;
                if ((line && line.inputMethodComposing) || (area && area.inputMethodComposing)) return;
                event.accepted = true;
                if (!event.isAutoRepeat) root.ask();
            }
        }
        Keys.onEscapePressed: event => { if (!event.isAutoRepeat) root.dismissTop(); }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spMd
            TicketSource {
                visible: !!root.source.provider
                provider: String(root.source.provider || "")
                size: Theme.px(21)
            }
            Caption {
                text: root.related ? root.relatedAction : I18n.t("taskdoc.add.ticket")
                font.weight: Theme.fwHeading
                font.pixelSize: Theme.typeStep(2)
                color: Theme.text
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            PillButton {
                id: closeButton
                objectName: "ticket-close"
                small: true
                text: I18n.t("review.close")
                onClicked: root.dismissTop()
            }
        }
        AppComboBox {
            id: sourcesBox
            objectName: "ticket-source"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            visible: root.sources.length > 1
            enabled: !root.busy
            Accessible.name: I18n.t("ticketForm.source")
            // A verification result changes just the badge, but replacing the
            // model resets ComboBox's selection. Rebind it to the same account
            // in the actual model shown in the popup.
            textRole: "title"
            valueRole: "key"
            model: root.sources.map(s => ({key: s.key, title: root.unresolved.includes(s.key)
                ? I18n.t("ticketForm.needsCheck") + " · " + root.accountName(s) : root.accountName(s)}))
            displayText: root.accountName(root.source)
            currentIndex: sourcesBox.model.findIndex(s => s.key === root.source.key)
            onActivated: index => { if (root.sources[index] && root.sources[index].key !== root.source.key) root.selectSource(index); }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            visible: !root.related && !root.pending && !root.linked.linked && root.canCreate
            enabled: !root.busy
            PillButton {
                id: createMode
                objectName: "ticket-new"
                Layout.minimumWidth: 0
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                text: I18n.t("ticketForm.new")
                Accessible.role: Accessible.PageTab
                Accessible.selected: selected
                activeFocusOnTab: activeFocus || selected
                Keys.onRightPressed: { root.switchMode(false); linkMode.forceActiveFocus(Qt.TabFocusReason); }
                selected: root.creating
                small: true
                onClicked: root.switchMode(true)
            }
            PillButton {
                id: linkMode
                objectName: "ticket-existing"
                Layout.minimumWidth: 0
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                text: I18n.t("ticketForm.existing")
                Accessible.role: Accessible.PageTab
                Accessible.selected: selected
                activeFocusOnTab: activeFocus || selected
                Keys.onLeftPressed: { root.switchMode(true); createMode.forceActiveFocus(Qt.BacktabFocusReason); }
                selected: !root.creating
                small: true
                onClicked: root.switchMode(false)
            }
        }
        QQC.ScrollView {
            id: scroll
            objectName: "ticket-form-scroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: sheet.implicitHeight + 2 * Theme.spSm
            clip: true
            contentHeight: sheet.implicitHeight + 2 * Theme.spSm
            contentWidth: availableWidth
            QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
            QQC.ScrollBar.vertical: ThinScrollBar { cue: true }
            ColumnLayout {
                id: sheet
                y: Theme.spSm
                x: Theme.spSm
                width: Math.max(1, scroll.availableWidth - 2 * Theme.spSm)
                enabled: !root.busy
                spacing: root.compact ? Theme.spMd : Theme.spXl
                TextMetrics { id: accountMeter; font: sourcesBox.font; text: root.accountName(root.source) }
                Caption {
                    visible: !root.related && !!text && (!sourcesBox.visible || accountMeter.advanceWidth + Theme.px(58) > sourcesBox.width)
                    text: root.accountName(root.source, !!root.choiceUrl || !!root.linked.url)
                }
                Caption {
                    objectName: "ticket-feedback"
                    visible: !!text
                    text: !root.pending || root.choices.length || (!root.receipt && !!root.feedback) ? root.feedback
                        : [root.feedback !== I18n.t("ticketForm.unknown") ? root.feedback : "",
                            I18n.t(root.receipt ? "ticketForm.verifyReceipt" : "ticketForm.unknown")]
                            .filter(Boolean).join("\n")
                    color: Theme.warning
                }
                Caption {
                    visible: !root.canCreate && !root.pending && !root.linked.linked
                    text: I18n.t("ticketForm.readOnly")
                }
                PillButton {
                    objectName: "ticket-permissions"
                    visible: root.needsGrant && !root.pending && !root.linked.linked
                    text: I18n.t("ticketForm.configureCreate")
                    small: true
                    onClicked: {
                        if (!root.needsGrant || !root.current()) return;
                        const provider = root.source.provider;
                        root.close();
                        root.controller.trackerSettingsRequested(provider, "int-write-create-" + provider);
                    }
                }
                Caption {
                    visible: !!root.linked.linked
                    text: (root.related ? I18n.t("ticketForm.createdChild").arg(root.linked.key || "").arg(root.contextIssue.key || "")
                                        : I18n.t("ticketForm.confirmed").arg(root.linked.key || "")) + "\n" + String(root.linked.title || "")
                          + (root.related ? "" : "\n" + String(root.linked.url || ""))
                    color: Theme.text
                }
                Caption {
                    objectName: "ticket-recovery-address"
                    visible: (root.showDraft && root.pending) || !!root.choiceUrl
                    text: root.choiceUrl || (root.receipt && root.jira ? root.receipt
                        : [root.projectKey, root.receipt ? "#" + root.receipt : ""].filter(Boolean).join(" · "))
                }
                Caption {
                    objectName: "ticket-recovery-title"
                    visible: root.showDraft && root.pending
                    text: summary.text
                    color: Theme.text
                    font.pixelSize: Theme.fsMd
                    font.weight: Theme.fwTitle
                }
                AppComboBox {
                    id: choicesBox
                    objectName: "ticket-resolution"
                    Layout.fillWidth: true
                    visible: root.choices.length > 0
                    Accessible.name: prompt
                    readonly property string prompt: I18n.t(root.localCopies ? "ticketForm.localCopies" : "ticketForm.matches")
                    model: [prompt].concat(root.choices.map(item => root.choiceName(item)))
                    currentIndex: root.picked + 1
                    displayText: root.localCopies && root.picked >= 0 ? root.choiceName(root.selection, true) : currentText
                    onActivated: index => {
                        if (!root.current() || index < 0 || index > root.choices.length) return;
                        root.picked = index - 1;
                        if (!root.localCopies) {
                            key.text = String(root.selection.key || "");
                            root.suggestedKey = root.picked >= 0;
                        }
                        root.feedback = "";
                    }
                }
                Caption {
                    visible: choicesBox.visible && root.picked >= 0 && !!text
                    text: root.localCopies ? (root.pending && root.selection.title === summary.text ? "" : root.selection.title || "")
                        : choicesBox.implicitContentWidth + Theme.px(46) > choicesBox.width ? choicesBox.currentText : ""
                }
                RowLayout {
                    visible: root.related && !root.pending && !root.linked.linked && !root.changingProject
                    Layout.fillWidth: true
                    Caption {
                        text: [root.contextIssue.key, root.form.parentTitle || root.contextIssue.summary].filter(Boolean).join(" · ")
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwTitle
                        QQC.ToolTip.visible: truncated && parentHover.hovered
                        QQC.ToolTip.text: text
                        HoverHandler { id: parentHover }
                        color: Theme.text
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    PillButton {
                        objectName: "ticket-child-project"
                        visible: root.inEpic
                        text: root.projectKey + " ▾"
                        Accessible.name: I18n.t("ticketForm.change") + " · " + root.projectKey
                        actionHint: I18n.t("ticketForm.change")
                        small: true
                        onClicked: root.change("")
                    }
                }
                GridLayout {
                    Layout.fillWidth: true
                    visible: !root.linked.linked && !root.receipt && (!root.related || root.changingProject || typeRow.visible || key.visible)
                    columns: sheet.width >= Theme.px(448) && !root.pending && (typeRow.visible || key.visible) ? 2 : 1
                    columnSpacing: Theme.spMd
                    rowSpacing: Theme.spSm
                    RowLayout {
                        visible: !root.pending && (!root.related || root.changingProject)
                        Layout.preferredWidth: 3
                        Layout.fillWidth: true
                        DialogField {
                            id: project
                            fieldName: "ticket-project"
                            maximumLength: 2147483647
                            label: I18n.t(root.jira ? "ticketForm.project" : "ticketForm.repository") + " *"
                            mono: true
                            placeholderText: root.jira ? "PAY" : "team/service"
                            onAccepted: {
                                if (project.input.inputMethodComposing) return;
                                if (!root.creating) key.focusField();
                                else if (check.visible && check.enabled) root.request("form");
                                else summary.focusField();
                            }
                            Binding { target: project.input; property: "readOnly"; value: (root.related && !root.changingProject) || root.protectedFields }
                            Connections {
                                target: project.input
                                function onTextEdited() { root.editProject(); }
                            }
                        }
                        PillButton {
                            objectName: "ticket-change-project"
                            visible: !root.related && root.protectedFields
                            Layout.alignment: Qt.AlignBottom
                            Layout.preferredHeight: project.input.implicitHeight
                            text: I18n.t("ticketForm.change")
                            small: true
                            onClicked: root.change("")
                        }
                    }
                    DialogField {
                        id: key
                        Layout.preferredWidth: 2
                        fieldName: "ticket-key"
                        maximumLength: 2147483647
                        label: I18n.t(root.jira ? "ticketForm.key" : "ticketForm.number")
                        visible: (!root.creating || root.pending) && !root.linked.linked
                        mono: true
                        placeholderText: root.jira ? (root.projectKey || "PAY") + "-211" : "211"
                        onAccepted: if (!key.input.inputMethodComposing && lookup.enabled) root.request(root.pending ? "verify" : "lookup")
                        Connections {
                            target: key.input
                            function onTextEdited() {
                                root.clearChoices();
                                root.feedback = "";
                            }
                        }
                    }
                    ColumnLayout {
                        id: typeRow
                        Layout.fillWidth: true
                        Layout.preferredWidth: 2
                        spacing: Theme.spXs
                        visible: root.showDraft && !root.pending && root.types.length > (root.related ? 1 : 0)
                        Caption { text: I18n.t("ticketForm.type"); font.pixelSize: Theme.fsXs }
                        AppComboBox {
                            id: typeBox
                            objectName: "ticket-type"
                            Accessible.name: I18n.t("ticketForm.type")
                            Layout.fillWidth: true
                            model: root.types.map(t => t.label + (t.subtask && IssueKind.kind(t.label) !== "subtask" ? " · " + I18n.t("ticketForm.child") : ""))
                            currentIndex: root.types.findIndex(t => t.id === root.typeId)
                            onActivated: index => {
                                if (index < 0 || root.typeId === root.types[index].id) return;
                                const next = root.types[index].id;
                                typeBox.currentIndex = Qt.binding(() => root.types.findIndex(t => t.id === root.typeId));
                                root.change(next);
                            }
                        }
                    }
                }
                DialogField {
                    id: parentKey
                    fieldName: "ticket-parent"
                    maximumLength: 2147483647
                    label: I18n.t("ticketForm.parent") + " *"
                    visible: !root.related && root.showDraft && !root.pending && root.form.requiresParent === true
                    mono: true
                    onAccepted: if (!parentKey.input.inputMethodComposing && check.visible && check.enabled) root.request("form")
                    Connections {
                        target: parentKey.input
                        function onTextEdited() { root.save(); }
                    }
                }
                Caption {
                    visible: parentKey.visible && !!root.form.parent && parentKey.text.trim().toUpperCase() === root.form.parent
                    text: String(root.form.parentTitle || "")
                }
                DialogField {
                    id: summary
                    fieldName: "ticket-title"
                    label: I18n.t("ticketForm.title") + " *"
                    visible: root.showDraft && !root.pending
                    maximumLength: 2147483647
                    onAccepted: {
                        if (summary.input.inputMethodComposing) return;
                        if (root.hideBody && root.form.description !== false) root.revealBody = true;
                        if (body.visible && body.enabled) body.forceActiveFocus(Qt.TabFocusReason);
                        else if (root.problem) root.focusProblem();
                        else if (check.visible) check.forceActiveFocus(Qt.TabFocusReason);
                        else reviewCreate.forceActiveFocus(Qt.TabFocusReason);
                    }
                    Connections {
                        target: summary.input
                        function onTextEdited() {
                            root.fromTitleTemplate = false;
                            root.save();
                        }
                    }
                }
                PillButton {
                    objectName: "ticket-reveal-description"
                    visible: root.showDraft && root.hideBody
                    small: true
                    text: I18n.t(body.text ? "ticketForm.showBody" : "ticketForm.addBody")
                    onClicked: {
                        root.revealBody = true;
                        body.forceActiveFocus(Qt.OtherFocusReason);
                    }
                }
                Caption {
                    visible: !root.pending && body.visible
                    text: I18n.t("ticketForm.body") + (root.form.requiresBody ? " *" : "")
                }
                QQC.TextArea {
                    id: body
                    objectName: "ticket-body"
                    Accessible.name: I18n.t("ticketForm.body")
                    visible: root.showDraft && !root.hideBody && ((!root.pending && root.form.description !== false) || !!body.text)
                    Layout.fillWidth: true
                    Layout.minimumHeight: root.pending ? 0 : Theme.px(root.compact ? 86 : root.customForm && details.fields.length > 3 ? 92 : 130)
                    readOnly: root.pending
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    color: Theme.text
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    padding: root.pending ? 0 : Theme.spLg
                    selectByMouse: true
                    placeholderText: I18n.t("ticketForm.private")
                    placeholderTextColor: Theme.textDim
                    QQC.ContextMenu.menu: TextEditMenu { editor: body }
                    Keys.onPressed: event => {
                        if (!body.inputMethodComposing && (event.modifiers & Qt.ControlModifier)
                            && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                            event.accepted = true;
                            if (!event.isAutoRepeat) root.ask();
                            return;
                        }
                        details.editKey(body, event);
                    }
                    background: FieldFrame { visible: !root.pending }
                    onCursorRectangleChanged: if (activeFocus) Qt.callLater(details.reveal)
                    onTextChanged: {
                        if (!root.restoring) root.fromBodyTemplate = false;
                        root.save();
                    }
                }
                SelectableText {
                    Layout.fillWidth: true
                    visible: root.showDraft && root.pending && !!text
                    text: root.pending ? [
                        root.typeId ? I18n.t("ticketForm.type") + " · " + (typeBox.currentText || root.typeId) : "",
                        parentKey.text ? I18n.t("ticketForm.parent") + " · " + parentKey.text : "",
                        details.summary()
                    ].filter(Boolean).join("\n") : ""
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                Rectangle {
                    visible: root.customForm && root.configurable.length > 0
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spSm
                    implicitHeight: 1
                    color: Theme.border
                }
                RowLayout {
                    visible: root.customForm && root.configurable.length > 0
                    Layout.fillWidth: true
                    Text {
                        visible: !fieldQuery.visible
                        Layout.fillWidth: true
                        text: I18n.t("ticketForm.issueFields")
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: Theme.fwHeading
                        textFormat: Text.PlainText
                        color: Theme.text
                        elide: Text.ElideRight
                    }
                    DialogField {
                        id: fieldQuery
                        visible: details.fields.length > 6
                        Layout.minimumWidth: 0
                        Layout.fillWidth: true
                        fieldName: "ticket-fields-search"
                        placeholderText: I18n.t("ticketForm.findField")
                        onTextChanged: details.query = text
                        Connections {
                            target: details
                            function onFieldsChanged() { fieldQuery.text = ""; }
                        }
                    }
                    PillButton {
                        objectName: "ticket-field-settings"
                        text: I18n.t("ticketForm.customize")
                        small: true
                        onClicked: root.fieldOptions()
                    }
                }
                TrackerFormFields {
                    id: details
                    personal: root.customForm
                    preferences: root.preferences
                    objectName: "ticket-fields"
                    Layout.fillWidth: true
                    controller: root.controller
                    scroller: scroll
                    visible: root.showDraft && !root.pending && (fields.length > 0 || unknownKeys.length > 0)
                    validated: !!root.form.stamp
                    fields: root.form.fields || []
                    taskId: root.taskId
                    address: root.target
                    project: String(root.form.project || "")
                    values: root.values
                    server: !!root.form.server
                    onEdited: next => { root.values = next; root.feedback = ""; root.save(); }
                }
            }
        }
        Caption {
            visible: root.busy || !!root.problem
            readonly property bool canFocus: !root.busy && !!root.problem && (!summary.text.trim() || !!details.focusKey
                || root.form.requiresBody && !body.text.trim() || root.form.description === false && !!body.text)
            text: root.busy ? I18n.t("ticketForm.wait") : root.problem
            color: canFocus ? Theme.link : Theme.textMuted
            font.underline: problemAction.hovered || problemAction.keyboardFocused
            ClickArea {
                id: problemAction
                objectName: "ticket-focus-problem"
                enabled: parent.canFocus
                label: parent.text
                tip: label
                onActivated: root.focusProblem()
            }
            maximumLineCount: 2
            elide: Text.ElideRight
        }
        RowLayout {
            Layout.fillWidth: true
            enabled: !root.busy
            PillButton {
                objectName: "ticket-find"
                visible: root.pending && !root.receipt
                text: I18n.t("ticketForm.find")
                onClicked: root.request("find")
            }
            Item { Layout.fillWidth: true }
            PillButton {
                id: check
                objectName: "ticket-form-check"
                visible: root.showDraft && !root.pending && root.checkNeeded
                enabled: !!root.projectKey && (!root.form.requiresParent || !!parentKey.text.trim())
                text: I18n.t(root.changingProject ? "ticketForm.checkProject" : root.related ? "ticketForm.retryRelated" : root.form.requiresParent ? "ticketForm.checkParent" : "ticketForm.checkProject")
                primary: true
                onClicked: root.request("form")
            }
            PillButton {
                id: reviewCreate
                visible: !root.pending && root.showDraft && !root.checkNeeded
                objectName: "ticket-create"
                enabled: root.ready
                Layout.minimumWidth: 0
                text: I18n.t("ticketForm.checkCreate")
                keyHint: root.availableWidth >= Theme.px(470) ? AppController.keyText("Ctrl+Enter") : ""
                actionHint: keyHint ? "" : text + "  " + AppController.keyText("Ctrl+Enter")
                primary: true
                onClicked: root.ask()
            }
            PillButton {
                id: lookup
                visible: !root.linked.linked && (!root.creating || root.pending)
                enabled: !!key.text.trim() && !!root.projectKey && (!root.choices.length || root.picked >= 0)
                objectName: "ticket-lookup"
                text: I18n.t("ticketForm.link")
                primary: true
                onClicked: root.request(root.pending ? "verify" : "lookup")
            }
            PillButton {
                id: openLinked
                objectName: "ticket-open"
                visible: !!root.linked.linked
                text: I18n.t("ticketForm.open")
                primary: true
                onClicked: {
                    if (!root.current()) return;
                    const id = root.linked.linked;
                    root.close();
                    root.openTask(id);
                }
            }
        }
    }
}
