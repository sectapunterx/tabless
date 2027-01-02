pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "TaskDates.js" as TaskDates
import "Effort.js" as Effort

// A task sheet beside the active view. The document and side rail share the
// same task and navigation state. On a narrow window the rail moves inline.
// Tracker descriptions, personal notes and drafts have separate save paths.
FocusScope {
    id: root
    objectName: "task-doc"

    // The open task's id; empty = closed.
    property string taskId: ""
    property bool full: false
    // How far a toast rises so it does not sit on the bottom Done (A2-34).
    readonly property real toastLift: root.opened && doneBottom.visible ? doneBottom.height + Theme.sp2xl : 0
    readonly property bool opened: root.taskId.length > 0
    visible: root.opened
    // Slides in from the right edge (APP-175).
    transform: [arrival.shift]
    PanelArrival { id: arrival; target: root; shown: root.opened }

    // Where to put the keyboard when it closes (the view asks back).
    signal closed(string taskId)
    signal internalLinkActivated(string kind, string target)


    // The task as the model has it now. Re-read on every change to the
    // tasks, so a pull or an undo shows here at once.
    property int _rev: 0
    // Revoking permission flushes the last input synchronously. The local
    // draft emits dataChanged inside that same permission binding, so read
    // its updated model on the next frame, after the editor has closed.
    property bool _revokingEdit: false
    Timer { id: reloadAfterDraft; interval: 0; onTriggered: root._rev++ }
    Connections {
        target: AppController.tasks
        function onDataChanged() {
            if (root._revokingEdit) reloadAfterDraft.restart();
            else root._rev++;
        }
        function onRowsRemoved() { root._rev++; }
        function onRowsInserted() { root._rev++; }
        function onLayoutChanged() { root._rev++; }
        function onModelReset() { root._rev++; }
    }
    Connections {
        target: AppController
        function onTaskHistoryChanged(taskId) { if (taskId === root.taskId) root._rev++; }
        function onContextBreadcrumbChanged(taskId) { if (taskId === root.taskId) root._rev++; }
        function onBranchTodosReady(taskId, todos, message, error) {
            if (taskId === root.taskId) {
                root._branchTodos = todos || [];
                root._branchTodoStatus = message;
                root._branchTodoError = error;
            }
        }
        // A picture of the ticket's text arrived (dogfood 2026-10-20).
        function onTrackerImagesChanged() { if (root._isTicket) root._rev++; }
    }
    property var _branchTodos: []
    property string _branchTodoStatus: ""
    property bool _branchTodoError: false
    readonly property string _cycleLabel: root._rev >= 0 && root.taskId.length > 0 && AppController.devTools.wipCycleTime !== false
                                          ? AppController.taskCycleTimeLabel(root.taskId) : ""
    readonly property var _breadcrumb: root._rev >= 0 && root.taskId.length > 0 && AppController.devTools.contextBreadcrumb === true
                                       ? AppController.contextBreadcrumb(root.taskId) : ({})
    readonly property var task: root._rev >= 0 && root.taskId.length > 0 ? AppController.taskById(root.taskId) : ({})
    readonly property bool _exists: !!(root.task && root.task.id)
    readonly property var _ticket: root._exists && root.task.ticket ? root.task.ticket : ({})
    readonly property bool _isTicket: !!root._ticket.provider
    readonly property var _badge: root._isTicket ? (AppController.providerBadges[root._ticket.provider] || ({})) : ({})
    // The tracker's text as shown: Jira Server wiki markup as markdown when
    // that is on (APP-313); the stored text stays as the tracker sent it.
    // A fence right under a line of text (Jira writes them so) drew its
    // header over that line (APP-314): a blank line around each fence, for
    // the read-only tracker text only; nothing is written back.
    function _spacedFences(t) {
        const lines = String(t || "").split("\n");
        const out = [];
        let inFence = false;
        for (let i = 0; i < lines.length; i++) {
            const fence = /^\s*(```|~~~)/.test(lines[i]);
            if (fence && !inFence && out.length > 0 && out[out.length - 1].trim().length > 0) out.push("");
            out.push(lines[i]);
            if (fence) {
                inFence = !inFence;
                if (!inFence && i + 1 < lines.length && lines[i + 1].trim().length > 0) out.push("");
            }
        }
        return out.join("\n");
    }
    readonly property string _trackerText: root._isTicket && root._rev >= 0 ? AppController.trackerDescription(root.taskId) : ""
    // A field changed both here and in the tracker since the last sync: the
    // tracker's side of each, as the editor shows it (A3-8). The document
    // said nothing; only the card carried a small "решить".
    readonly property bool _hasConflict: root.hasConflictOf(root.task)
    readonly property var _conflictRows: root.conflictRowsOf(root.task)
    function hasConflictOf(task) {
        return !!(task && task.ticket && task.ticket.provider && task.ticket.conflict);
    }
    function conflictRowsOf(task) {
        if (!root.hasConflictOf(task)) return [];
        const t = task.ticket;
        const fields = t.conflicts || [];
        const out = [];
        for (let i = 0; i < fields.length; ++i) {
            const f = fields[i];
            if (f === "title") out.push({ label: I18n.t("ticket.conflict.title"), value: String(t.remoteTitle || "") });
            else if (f === "body") out.push({ label: I18n.t("ticket.conflict.body"), value: String(t.remoteBody || "") || "—" });
            else if (f === "priority") out.push({ label: I18n.t("ticket.conflict.priority"), value: String(t.remotePriority || "") });
            else if (f === "status")
                out.push({ label: I18n.t("ticket.conflict.status"),
                           value: root._statusName(String(t.remoteColumn || "")) + (t.remoteStatus ? " (" + t.remoteStatus + ")" : "") });
        }
        return out;
    }
    // Keep mine, or take the tracker's: what is typed is saved first, then
    // the fields show the outcome.
    function resolveConflict(useTracker) {
        if (!root._hasConflict) return;
        // The buttons hide once it is resolved; focus left on them was
        // stranded on an invisible control.
        const fromButton = conflictUseTracker.activeFocus || conflictKeepMine.activeFocus;
        root.flush();
        AppController.resolveTrackerConflict(root.taskId, useTracker);
        root._load();
        if (fromButton) titleField.forceActiveFocus();
    }

    // ── editing what came from the tracker (owner item 16) ──
    // Off by default per tracker (Settings → Integrations). On, the
    // description, the Smart Checklist, the title, the tracker's due date and
    // the assignee are edited here and written to the tracker; the controller
    // shows the edit on the card at once and takes it back when the tracker
    // does not take it, so nothing here applies a value itself. Every call
    // answers trackerEditFinished once.
    // Where the calls go: AppController, or a stand-in in a test.
    property var trackerApi: AppController
    // Popups belong to their chip, but a document that only reads the task
    // needs neither a calendar nor a directory search.
    readonly property DatePickerPopup trackerDuePicker: dueLoader.item as DatePickerPopup
    readonly property TrackerAssigneePicker assigneePicker: assigneeLoader.item as TrackerAssigneePicker
    function _sameCard(serial: int): bool {
        return serial === root._openSerial && root.opened && root._exists && root._loadedId === root.taskId
                && root._profileId === AppController.activeProfileId;
    }
    function _pickerReady(serial: int, field: string): bool {
        return root._sameCard(serial) && root._canEdit && !root._pending[field] && !root.trackerConfirmation?.visible;
    }
    readonly property string _provider: root._isTicket ? String(root._ticket.provider || "") : ""
    readonly property string _trackerName: String(root._badge.name || root._provider || "")
    readonly property var _connection: root._isTicket && root._rev >= 0 && AppController.appSettingsJson.length >= 0
        ? AppController.taskTrackerConnection(root.taskId) : ({})
    // A switched-off tracker (owner item 7): its cards are read only.
    readonly property bool _trackerOff: root._isTicket && (root.trackerApi.disabledTrackers || []).indexOf(root._provider) >= 0
    readonly property bool _canEdit: root._isTicket && !root._trackerOff && root._rev >= 0
                                     && AppController.appSettingsJson.length >= 0
                                     && root.trackerApi.canEditTrackerContent(root.taskId)
    // Field editing, moving a card and posting a comment have separate grants.
    readonly property var _fieldAccess: {
        if (!root._isTicket || root._canEdit) return {};
        const provider = root._provider;
        const name = root._trackerName;
        if (root._connection.noSource) return {text: I18n.t("taskdoc.noSource"), detail: I18n.t("access.noSource").arg(name)};
        if (root._connection.missing) return {text: I18n.t("taskdoc.copy"), detail: I18n.t("access.original").arg(name)};
        if (root._trackerOff) return {text: I18n.t("taskdoc.edit.trackerOff").arg(name), row: "int-enable-" + provider};
        if (root._ticket.gone) return {text: I18n.t("taskdoc.notFound"), detail: I18n.t("taskcard.gone.tip")};
        if (root._ticket.outOfScope) return {text: I18n.t("taskdoc.outside"), detail: I18n.t("ticket.lockOutside")};
        if (root._ticket.review || !root.trackerApi.trackerCanEditContent(provider))
            return {text: I18n.t("taskdoc.editAtSource").arg(name)};
        const route = IntegrationActivity.sourceRow(root.trackerApi, provider, root._connection);
        if (route) return {text: IntegrationActivity.connectionReason(route, name), row: route};
        const pause = IntegrationActivity.postingPause(root.trackerApi, provider, false);
        if (pause) return {text: I18n.t("taskdoc.editPaused"), detail: IntegrationActivity.pauseReason(pause, name), row: "int-card-" + provider};
        if (AppController.appSettingsJson.length >= 0 && !root.trackerApi.trackerContentWriteEnabled(provider))
            return {text: I18n.t("taskdoc.edit.hint"), detail: I18n.t("settings.trk.writeContent"), row: "int-write-content-" + provider};
        return {text: I18n.t("taskdoc.checkSource").arg(name)};
    }
    readonly property var _clStatuses: root._canEdit && root._rev >= 0 ? root.trackerApi.smartChecklistStatuses(root.taskId) : []

    property bool descEditing: false
    // What was sent last for the description: back in the editor when the
    // tracker did not take it, so nothing typed is lost.
    property string _descDraft: ""
    property bool _hasDescDraft: false
    property var _descOrigin: ({})
    property var _titleOrigin: ({})
    property bool _descDirty: false
    property bool _titleEdited: false
    property bool _titleDraftDirty: false
    readonly property ConfirmEdit trackerConfirmation: confirmLoader.item as ConfirmEdit
    Timer { id: trackerDraftTimer; interval: 450; onTriggered: root._stashTrackerDrafts() }
    // Fields sent and not answered yet: {description: true, …}.
    property var _pending: ({})
    // The last answer, said under the chips: {kind: ok|bad, text}.
    property var _editNote: ({})
    // A conflict to settle: {field, mine, theirs}.
    property var _conflict: null
    Timer { id: editNoteTimer; interval: 4000; onTriggered: root._editNote = ({}) }

    function _fieldLabel(field) {
        return I18n.t("taskdoc.edit.field." + (["description", "title", "due", "assignee", "checklist"].indexOf(field) >= 0 ? field : "description"));
    }
    function _setPending(field, on) {
        const p = Object.assign({}, root._pending);
        if (on) p[field] = true; else delete p[field];
        root._pending = p;
    }
    function _checklistText(items) {
        const out = [];
        for (const it of (items || [])) {
            if (!it || String(it.text || "").length === 0) continue;
            out.push(it.state === "header" ? String(it.text) : smartList.labelOf(it) + " · " + String(it.text));
        }
        return out.join("\n");
    }
    function _resetEdits() {
        root._discards = ({});
        trackerDraftTimer.stop();
        smartList.resetEditor();
        root.trackerDuePicker?.close();
        root.assigneePicker?.close();
        root.trackerConfirmation?.close();
        root.descEditing = false;
        root._descDraft = "";
        root._hasDescDraft = false;
        root._descDirty = false;
        root._descOrigin = ({});
        root._titleOrigin = ({});
        root._titleEdited = false;
        root._titleDraftDirty = false;
        root._pending = ({});
        root._editNote = ({});
        root._conflict = null;
    }

    function _draftOrigin(field: string): var {
        const preview = AppController.trackerEditPreview(root.taskId, field);
        if (preview.draft && preview.draft.version) preview.version = preview.draft.version;
        return preview;
    }
    function _resumeTrackerDrafts() {
        if (!root.opened || !root._canEdit || root._loadedId !== root.taskId
            || root._profileId !== AppController.activeProfileId) return;
        const title = root._draftOrigin("title");
        if (!root._titleEdited && !root._dirtyTitle && title.draft && title.draft.version) {
            root._titleOrigin = title;
            root._titleEdited = true;
            root._loading = true;
            titleField.text = title.draft.value;
            root._loading = false;
        }
        const desc = root._draftOrigin("description");
        if (!root.descEditing && desc.draft && desc.draft.version) {
            root._descOrigin = desc;
            root._descDraft = desc.draft.value;
            root._hasDescDraft = true;
        }
    }
    function _stashTrackerDrafts() {
        trackerDraftTimer.stop();
        if (!root.opened || root._loadedId !== root.taskId || root._profileId !== AppController.activeProfileId) return;
        if (root._titleEdited && root._titleDraftDirty) {
            root._titleDraftDirty = !AppController.saveTrackerFieldDraft(root.taskId, root._titleOrigin, titleField.text, false);
        }
        if (root.descEditing && root._descDirty) {
            root._descDraft = root.descEditor.rawText;
            root._hasDescDraft = true;
            root._descDirty = !AppController.saveTrackerFieldDraft(root.taskId, root._descOrigin, root._descDraft, false);
        }
    }
    on_CanEditChanged: {
        if (!root.opened || root._loadedId !== root.taskId || root._profileId !== AppController.activeProfileId) return;
        if (root._canEdit) {
            Qt.callLater(root._resumeTrackerDrafts);
        } else {
            const picking = root.trackerDuePicker?.visible || root.assigneePicker?.visible;
            root._revokingEdit = true;
            try {
                if (root.descEditing) root.descEditor.flush();
                root._stashTrackerDrafts();
            } finally {
                root._revokingEdit = false;
            }
            if (root._titleEdited) {
                root._loading = true;
                titleField.text = root.task.title || "";
                root._loading = false;
            }
            root._resetEdits();
            if (picking && root._exists) root.focusDocument();
        }
    }

    // The description: "Править e" opens it in the notes' editor.
    // Keep the same editor once requested. Cancelling and undoing a discard,
    // a permissions change and a late server response all reuse this field.
    function _loadDescDraft(text: string) {
        editDescLoader.active = true;
        root.descEditing = true;
        root.descEditor.load(text);
        root._descDirty = false;
    }
    function startDescEdit() {
        if (!root._canEdit || root._pending.description) return false;
        if (root.descEditing) { root.descEditor.focusEditor(); return true; }
        root.openBlock("desc");
        root._conflict = null;
        if (!root._hasDescDraft) root._descOrigin = root._draftOrigin("description");
        root._loadDescDraft(root._hasDescDraft ? root._descDraft
            : String(root.trackerApi.trackerDescriptionSource(root.taskId) || ""));
        Qt.callLater(() => { if (root.descEditing && root.descEditor) root.descEditor.focusEditor(); });
        return true;
    }
    function saveDescEdit() {
        if (!root.descEditing) return;
        root.descEditor.flush();
        root._descDirty = true;
        root._stashTrackerDrafts();
        root._askTrackerEdit("description", root._descDraft, "field", -1, root._descOrigin);
    }
    // A user can cancel with Esc before the autosave delay. Persist that exact
    // version first, so Ctrl+Z can restore it. Do not mix this with server
    // acknowledgements, which retire drafts without a user-visible undo.
    property var _discards: ({})
    function _discardField(field: string): bool {
        const description = field === "description";
        if (description && root.descEditing) root.descEditor.flush();
        root._stashTrackerDrafts();
        const origin = description ? root._descOrigin : root._titleOrigin;
        const text = description ? root.descEditor.rawText : titleField.text;
        if (!origin || !origin.address || !origin.version || (!root._titleEdited && !description))
            return true;
        const prev = AppController.pendingUndoSerial;
        const preview = Object.assign({}, origin, {undoOnDiscard: true});
        if ((description ? root._descDirty : root._titleDraftDirty)
            || !AppController.saveTrackerFieldDraft(root.taskId, preview, text, true)) {
            AppController.showToast(I18n.t("taskdoc.discardFailed"));
            return false;
        }
        const serial = AppController.pendingUndoSerial;
        if (serial && serial !== prev) {
            const map = Object.assign({}, root._discards);
            map[field] = { serial: serial, address: origin.draftAddress, restored: false };
            root._discards = map;
        }
        return true;
    }
    function _syncDiscard() {
        if (!root.opened || !root._canEdit || root._loadedId !== root.taskId
                || root._profileId !== AppController.activeProfileId) return;
        for (const field of Object.keys(root._discards)) {
            const change = root._discards[field];
            if (root._pending[field]) continue;
            const back = AppController.pendingRedoSerial === change.serial;
            const again = AppController.pendingUndoSerial === change.serial;
            if (!(back || again) || back === change.restored) continue;
            const source = root._draftOrigin(field);
            if (source.draftAddress !== change.address) continue;
            change.restored = back;
            if (back) {
                root._resumeTrackerDrafts();
            } else if (!source.draft || !source.draft.version) {
                if (field === "description" && !root._descDirty) {
                    root.descEditing = false;
                    root._clearDescState();
                } else if (field === "title" && !root._titleDraftDirty) {
                    root._showCurrentTitle();
                }
            }
        }
    }
    Connections {
        target: AppController
        enabled: root.opened && !!(root._discards.title || root._discards.description)
        function onPendingUndoChanged() { Qt.callLater(root._syncDiscard); }
    }
    function cancelDescEdit() {
        if (!root.descEditing || !root._discardField("description")) return;
        root.descEditing = false;
        root._clearDescState();
        Qt.callLater(trackerHead.focusHead);
    }
    function _dropDescDraft() {
        AppController.saveTrackerFieldDraft(root.taskId, root._descOrigin, "", true);
        root._clearDescState();
    }
    function _clearDescState() {
        root._hasDescDraft = false;
        root._descDirty = false;
        root._descDraft = "";
        root._descOrigin = ({});
    }
    function commitTitle() {
        if (!root._titleEdited) return;
        const title = String(titleField.text).replace(/\s*\n\s*/g, " ").trim();
        if (title.length === 0) { titleField.forceActiveFocus(); return; }
        if (title === root.task.title) {
            root.revertTitle();
            return;
        }
        root._stashTrackerDrafts();
        root._askTrackerEdit("title", title, "field", -1, root._titleOrigin);
    }
    function revertTitle() {
        if (!root._discardField("title")) return;
        root._showCurrentTitle();
    }
    function _showCurrentTitle() {
        root._titleOrigin = ({});
        root._titleEdited = false;
        root._titleDraftDirty = false;
        root._loading = true; titleField.text = root.task.title; root._loading = false;
    }
    function editTrackerDue(iso) {
        root._askTrackerEdit("due", iso, "field", -1, null);
    }
    function editTrackerAssignee(who) {
        root._askTrackerEdit("assignee", Object.assign({}, who), "field", -1, null);
    }
    function setChecklistStatus(index, name) {
        root._askTrackerEdit("checklist", name, "status", index, null);
    }
    function setChecklistText(index, text) {
        root._askTrackerEdit("checklist", text, "text", index, null);
    }
    function addChecklistItem(text) {
        root._askTrackerEdit("checklist", text, "add", -1, null);
    }
    function keepMyEdit() {
        if (!root._conflict) return;
        root._askTrackerEdit(root._conflict.field, root._conflict.mine, "overwrite", -1, null);
    }
    function takeTrackerEdit() {
        if (!root._conflict) return;
        const field = root._conflict.field;
        root._conflict = null;
        if (field === "description") root._dropDescDraft();
        if (field === "title") {
            AppController.saveTrackerFieldDraft(root.taskId, root._titleOrigin, "", true);
            root._showCurrentTitle();
        }
        root.trackerApi.discardTrackerEdit(root.taskId, field);
        root.focusDocument();
    }
    function dismissConflict() {
        if (!root._conflict) return;
        const field = root._conflict.field;
        root._conflict = null;
        root.trackerApi.discardTrackerEdit(root.taskId, field);
        root.focusDocument();
    }

    function _editChanged() {
        root._editNote = {kind: "bad", text: I18n.t("ticketForm.changed")};
        editNoteTimer.stop();
    }
    function _askTrackerEdit(field: string, value: var, action: string, index: int, origin: var) {
        if (!root._canEdit || root._pending[field] || root.trackerConfirmation?.visible) return;
        const target = AppController.trackerEditPreview(root.taskId, field);
        if (!target.key || (origin && target.address !== origin.address)) {
            root._editChanged();
            return;
        }
        let before = String(target.current || "");
        let after = String(value || "");
        if (action === "overwrite") before = root._conflict.theirs;
        else if (field === "assignee") after = value.id ? String(value.name || "") + " (" + value.id + ")" : "";
        else if (field === "checklist" && index >= 0) {
            const row = smartList.items[index];
            if (!row) { root._editChanged(); return; }
            before = smartList.labelOf(row) + " · " + row.text;
            after = action === "status" ? after + " · " + row.text : smartList.labelOf(row) + " · " + after;
        }
        confirmLoader.active = true;
        if (!root.trackerConfirmation) return;
        root.trackerConfirmation.plan = {
            target: target, taskId: root.taskId, value: value, field: field, action: action, index: index,
            changed: !!origin && target.version !== origin.version,
            before: before, after: after
        };
        root.trackerConfirmation.open();
    }
    function _sendTrackerEdit(plan: var) {
        if (!root.trackerConfirmation?.visible) return;
        root.trackerConfirmation.close();
        const field = plan.field;
        if (!root.opened || !root._canEdit || root._pending[field] || plan.taskId !== root.taskId
            || plan.target.key !== AppController.trackerEditPreview(root.taskId, field).key
            || (plan.action === "overwrite" && (!root._conflict || root._conflict.field !== field
                || root._conflict.theirs !== plan.before || root._conflict.mine !== plan.value))) {
            root._editChanged();
            return;
        }
        root._editNote = ({});
        root._setPending(field, true);
        if (field === "checklist") smartList.markSent(plan);
        if (plan.action === "overwrite") {
            root._conflict = null;
            root.trackerApi.overwriteTrackerEdit(root.taskId, field);
        } else if (plan.action === "status") {
            root.trackerApi.setTrackerChecklistItemStatus(root.taskId, plan.index, plan.value);
        } else if (plan.action === "text") {
            root.trackerApi.setTrackerChecklistItemText(root.taskId, plan.index, plan.value);
        } else if (plan.action === "add") {
            root.trackerApi.addTrackerChecklistItem(root.taskId, plan.value);
        } else if (field === "description") {
            root.descEditing = false;
            root.trackerApi.editTrackerDescription(root.taskId, plan.value);
            Qt.callLater(trackerHead.focusHead);
        } else {
            if (field === "title") root._titleEdited = false;
            root.trackerApi.editTrackerField(root.taskId, field, plan.value);
        }
    }
    Loader {
        id: confirmLoader
        active: false
        visible: false
        sourceComponent: ConfirmEdit {}
    }
    component ConfirmEdit: SmallDialog {
        id: fieldConfirm
        objectName: "task-doc-confirm"
        property var plan: ({})
        readonly property var target: plan.target || ({})
        title: I18n.t("taskdoc.edit.confirm").arg(root._fieldLabel(plan.field)).arg(root._trackerName)
        eyebrow: [target.profile, target.account, target.url].filter(v => !!v).join(" · ")
        fact: plan.changed ? I18n.t("taskdoc.edit.changed") : ""
        factColor: Theme.warning
        onOpened: {
            changes.contentY = 0;
            cancelEdit.forceActiveFocus(Qt.TabFocusReason);
        }
        onAccepted: fieldConfirm.close()
        onClosed: fieldConfirm.plan = ({})
        Flickable {
            id: changes
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(changeText.implicitHeight, Theme.px(210))
            contentHeight: changeText.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: QQC.ScrollBar {}
            Text {
                id: changeText
                width: changes.width - Theme.spMd
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                color: Theme.text
                text: I18n.t("taskdoc.edit.before").arg(fieldConfirm.plan.before || "—") + "\n\n"
                    + I18n.t("taskdoc.edit.after").arg(fieldConfirm.plan.after || I18n.t("taskdoc.edit.clear"))
            }
        }
        buttons: [
            PillButton {
                id: cancelEdit
                text: I18n.t("common.cancel")
                primary: true
                onClicked: fieldConfirm.close()
            },
            PillButton {
                objectName: "task-doc-confirm-send"
                text: I18n.t("taskdoc.edit.saveTo").arg(root._trackerName)
                enabled: root._canEdit && !!fieldConfirm.plan.field
                onClicked: root._sendTrackerEdit(fieldConfirm.plan)
            }
        ]
    }
    Connections {
        target: root.trackerApi
        ignoreUnknownSignals: true
        function onTrackerEditFinished(taskId: string, field: string, outcome: string, message: string, detail: var) {
            if (field === "checklist") smartList.settle(taskId, outcome);
            if (taskId !== root.taskId) return;
            root._setPending(field, false);
            if (outcome === "ok" || outcome === "unchanged") {
                // The controller settles only the submitted draft. A
                // newer one may have arrived before the server replied.
                if (field === "description" && !root.descEditing && root._hasDescDraft) {
                    if (outcome === "unchanged") root._dropDescDraft();
                    else root._clearDescState();
                }
                if (field === "title" && !root._titleEdited && root._titleOrigin.address) {
                    if (outcome === "unchanged") AppController.saveTrackerFieldDraft(root.taskId, root._titleOrigin, "", true);
                    root._titleOrigin = ({});
                }
                if (detail && detail.draftPreserved) root._resumeTrackerDrafts();
                if (outcome === "ok") {
                    root._editNote = { kind: "ok", text: I18n.t("taskdoc.edit.saved").arg(root._trackerName) };
                    editNoteTimer.restart();
                }
                return;
            }
            if (outcome === "conflict") {
                const d = detail || {};
                const list = field === "checklist";
                root._conflict = {
                    field: field,
                    mine: list ? root._checklistText(d.mine) : String(d.mine ?? ""),
                    theirs: list ? root._checklistText(d.theirs) : String(d.theirs ?? "")
                };
                editNoteTimer.stop();
                root._editNote = ({});
                conflictLoader.active = true;
                Qt.callLater(root._focusConflict, root._openSerial);
                return;
            }
            // Refused, failed, or not sent at all: said here, and the
            // description's text back in the editor.
            editNoteTimer.stop();
            root._editNote = { kind: "bad", text: String(message || "").length > 0 ? message
                                                  : I18n.t("taskdoc.edit.notSent").arg(root._trackerName) };
            if (field === "description" && root._hasDescDraft && root._canEdit) {
                root._loadDescDraft(root._descDraft);
            } else if (field === "title" && root._canEdit) {
                root._resumeTrackerDrafts();
            }
        }
    }

    function _focusConflict(serial: int) {
        const panel = conflictLoader.item as TrackerEditConflict;
        if (panel && root._conflict && root._sameCard(serial)) panel.focusFirst();
    }

    // ── opening and closing ──
    // A real edit, a step or scrolling changes the destination. Merely
    // opening a card (including under a review) must not reorder recent work.
    property var _workRef: null
    property var _returnMark: null
    property var _updates: []
    property string _workSection: ""
    property bool _visited: false
    property int _openSerial: 0
    function _sectionItem(kind) {
        if (kind === "notes") return myNotesSection;
        if (kind === "steps") return beforeNotes;
        if (kind === "body") return localDescription;
        if (kind === "check") return checkSection;
        if (kind === "desc") return descSection;
        if (kind === "comments") return commentsSection;
        return null;
    }
    function _readingSection() {
        const y = docScroll.contentY - docContent.y + Theme.spLg;
        for (const kind of ["comments", "notes", "steps", "body", "check", "desc"]) {
            const item = root._sectionItem(kind);
            if (item && item.visible && item.y <= y) return kind;
        }
        return "top";
    }
    function _visit(kind) {
        if (root._loading || !root._workRef || !root.opened || root._workRef.id !== root.taskId) return;
        root._visited = true;
        root._workSection = kind;
        rememberPosition.restart();
    }
    function _storePlace() {
        rememberPosition.stop();
        if (!root._visited || !root._workRef || root._workRef.id !== root.taskId || root._loading) return;
        const section = root._workSection || root._readingSection();
        const item = root._sectionItem(section);
        const pos = {section:section, y:docScroll.contentY, sideY:sideScroll.contentY,
                     desc:root.descExpanded, meta:root.metaOpen, comments:commentsSection.choice > 0};
        if (item && item.visible && docScroll.contentY >= item.y) pos.offset = docScroll.contentY - item.y;
        const field = section === "notes" ? personalNotes.editor : section === "body" ? body.editor
            : section === "comments" && commentDraft._shown ? commentDraft.editor : null;
        if (field) Object.assign(pos, WorkContext.caret(field));
        if (section === "steps") {
            if (checklist._focusId) pos.step = WorkContext.hash(checklist._focusId);
            else Object.assign(pos, checklist.markInput());
        }
        root._visited = false;
        if (WorkContext.history.remember(root._workRef, pos)) root._returnMark = pos;
    }
    Timer { id: rememberPosition; interval: 450; onTriggered: root._storePlace() }
    function _observePlace() {
        if (root._workRef && root._workRef.id === root.taskId)
            WorkContext.history.observe(root._workRef, relatedReviews.displayedLinks());
    }
    function _leavePlace() {
        root._storePlace();
        root._observePlace();
        if (root._workRef && WorkContext.visibleTask?.address === root._workRef.address)
            WorkContext.visibleTask = null;
        root._workRef = null;
        root._returnMark = null;
        root._workSection = "";
        root._visited = false;
        root._updates = [];
        root._openSerial++;
        root._closeLocalEditors();
    }
    function _arrive(restore) {
        root._workRef = WorkContext.history.identify("task", root.taskId);
        WorkContext.visibleTask = root._workRef;
        const previous = WorkContext.history.read("task", root.taskId);
        root._returnMark = previous.position || null;
        root._updates = WorkContext.taskChanges(root.taskId, relatedReviews.reviews, previous, root._workRef);
        if (!restore || !root._returnMark) return;
        const mark = root._returnMark, serial = root._openSerial;
        root.descExpanded = !!mark.desc;
        root.metaOpen = !!mark.meta;
        if (mark.comments) commentsSection.choice = 1;
        Qt.callLater(() => {
            if (serial !== root._openSerial || root._visited || root._jumpTarget || root._activeText || docScroll.moving) return;
            const item = root._sectionItem(mark.section);
            const y = item && item.visible && mark.offset !== undefined ? item.y + Math.min(item.height, mark.offset) : mark.y;
            root.setScrollPos(y || 0);
            sideScroll.contentY = Math.max(0, Math.min(mark.sideY || 0, sideScroll.contentHeight - sideScroll.height));
        });
    }
    function _jumpNotes() {
        const mark = root._returnMark;
        root.focusPersonalNote();
        if (mark && mark.section === "notes") WorkContext.restoreCaret(personalNotes.editor, mark);
        root._visit("notes");
    }
    function _jumpSteps(resume) {
        const mark = resume ? root._returnMark : null;
        const step = WorkContext.savedStep(checklist.items, mark);
        if (step) checklist.focusItem(step.id);
        else if (resume && checklist.stepInput.value) checklist.startAdding(mark);
        else if (root._unfinished) root.showUnfinished();
        else checklist.startAdding();
        root._visit("steps");
    }
    function _jumpComment(compose) {
        if (!commentsSection.visible) return;
        root.jumpTo("comments");
        if (compose) {
            commentDraft.continueDraft();
            if (root._returnMark && root._returnMark.section === "comments")
                WorkContext.restoreCaret(commentDraft.editor, root._returnMark);
        }
        root._visit("comments");
    }
    function resumeWork(point) {
        if (!root.opened || !WorkContext.current(point)) return;
        if (point.ref.id !== root.taskId) {
            if (WorkContext.originFor(point)?.address === root._workRef?.address)
                relatedReviews.inspect(relatedReviews.reviews.find(link => link.target === point.ref.id), "", point);
            else AppController.showToast(I18n.t("work.changed"));
            return;
        }
        if (point.change) { root.followChange(point.change); return; }
        if (point.ref.kind === "review") { threadsPanel.continueReview(point); return; }
        if (point.action === "personal") root._jumpNotes();
        else if (point.action === "steps" || point.action === "finishStep") root._jumpSteps(true);
        else if (point.action === "comment" && AppController.taskCommentDraft(root.taskId)) root._jumpComment(true);
        else if (point.action === "description" && !root._isTicket) {
            body.focusEditor();
            WorkContext.restoreCaret(body.editor, point.ref.position);
            root._requestCaret();
        }
    }
    function followChange(change) {
        if (!root._workRef || !WorkContext.history.valid(root._workRef) || !change?.task
                || (change.host || change.task).address !== root._workRef.address) return;
        root._updates = root._updates.filter(item => item.kind !== change.kind || item.task.address !== change.task.address);
        if (!WorkContext.changeCurrent(change)) { AppController.showToast(I18n.t("work.changed")); return; }
        if (change.host) {
            const link = relatedReviews.reviews.find(row => row.target === change.task.id &&
                                                        (!change.linkId || row.linkId === change.linkId));
            if (!relatedReviews.current(link) || change.address !== WorkContext.hash(link.reviewTarget.returnAddress)) {
                AppController.showToast(I18n.t("work.changed"));
                return;
            }
            if (change.event) {
                const entry = AppController.inboxAction(change.event.id, change.event.revision, "open");
                if (entry.id && entry.taskId === link.target) relatedReviews.inspect(link, "conversation", null, entry.thread);
                else AppController.showToast(I18n.t("work.changed"));
            } else relatedReviews.inspect(link, change.kind, null);
            return;
        }
        if (change.event) {
            const entry = AppController.inboxAction(change.event.id, change.event.revision, "open");
            if (entry.id) root.openInboxReason(entry);
            else AppController.showToast(I18n.t("work.changed"));
        } else if (change.kind === "comments") root._jumpComment(false);
        else if (change.kind === "status") { root._scrollTo(0); root._visit("top"); }
        else if (change.address && change.address === WorkContext.hash(threadsPanel.target.returnAddress)
                 && threadsPanel.liveReview) threadsPanel.inspect("", change.kind === "ci");
        else AppController.showToast(I18n.t("work.changed"));
    }
    // Following a subtask or another card should keep the reader's place.
    // These are positions, never copies of a task or of a draft.
    property var _previousCards: []
    property var _nextCards: []
    function _cardPosition() {
        return { id: root.taskId, scroll: root.scrollPos(), sideScroll: sideScroll.contentY, full: root.full,
            desc: root.descExpanded, meta: root.metaOpen, profile: root._profileId,
            address: root._workRef?.address, comments: commentsSection.choice };
    }
    function _clearCards() {
        root._previousCards = [];
        root._nextCards = [];
    }
    function stepCard(direction) {
        if (!root.opened || root._profileId !== AppController.activeProfileId) return false;
        const items = (direction < 0 ? root._previousCards : root._nextCards).slice();
        while (items.length) {
            const place = items.pop();
            if (place.profile !== root._profileId || place.id === root.taskId || !place.address ||
                    WorkContext.history.identify("task", place.id).address !== place.address) continue;
            if (direction < 0) {
                root._previousCards = items;
                root._nextCards = root._nextCards.concat([root._cardPosition()]);
            } else {
                root._nextCards = items;
                root._previousCards = root._previousCards.concat([root._cardPosition()]);
            }
            root.open(place.id, false, true);
            root.full = place.full;
            root.descExpanded = place.desc;
            root.metaOpen = place.meta;
            commentsSection.choice = place.comments;
            const serial = root._openSerial;
            Qt.callLater(() => {
                if (root._profileId === place.profile && root.taskId === place.id && serial === root._openSerial
                        && !root._visited && !root._jumpTarget && !docScroll.moving) {
                    root.setScrollPos(place.scroll);
                    sideScroll.contentY = Math.max(0, Math.min(place.sideScroll, sideScroll.contentHeight - sideScroll.height));
                }
            });
            return true;
        }
        return false;
    }
    function open(id, intoTitle, restoring) {
        if (!root.opened || root._profileId !== AppController.activeProfileId) root._clearCards();
        else if (!restoring && id !== root.taskId) {
            root._previousCards = root._previousCards.slice(-49).concat([root._cardPosition()]);
            root._nextCards = [];
        }
        // Re-opening this task from a search result must not reload the
        // backing model before the debounce has saved today's last edit.
        if (root.opened) root.flush();
        root._leavePlace();
        if (root.taskId !== id || root._profileId !== AppController.activeProfileId) root._doneClickAt = 0;
        root._resetEdits();
        root._loadedId = "";
        root._profileId = AppController.activeProfileId;
        root.taskId = id;
        root._load();
        root._resumeTrackerDrafts();
        // Reset the outgoing card first. Restore a validated position only
        // when there isn't a more specific navigation target.
        root.descExpanded = false;
        root.metaOpen = false;
        commentsSection.choice = -1;
        root._scrollTo(0);
        sideScroll.contentY = 0;
        root._notesLast = root._isTicket;
        root._arrive(!restoring && !intoTitle);
        if (intoTitle === true) root.focusTitle();
        else root.takeFocus();
        // The first tracker text opened says whose it is, once (coach mark).
        if (root._isTicket && root._trackerText.length > 0)
            AppController.offerCoachMark("trackerText", { taskId: id, tracker: String(root._badge.name || root._ticket.provider || "") });
    }
    // Error memory stores a zero-based line in the original text. The
    // tracker reader may have spaced code fences or converted Jira wiki.
    function revealMatch(hit) {
        if (!hit || hit.id !== root.taskId || !(hit.line >= 0)) return;
        const owner = root._profileId;
        const fromNotes = hit.section === "localNotes";
        const fromTracker = root._isTicket && !fromNotes;
        const target = fromNotes ? personalNotes : fromTracker ? root.trackerBody : body;
        if (fromTracker) root.descExpanded = true;
        Qt.callLater(() => {
            if (!root.opened || root.taskId !== hit.id || owner !== root._profileId || !target || !target.visible) return;
            const field = target.editor;
            let line = hit.line;
            if (fromTracker) {
                const raw = String(root.task.desc || "").split("\n");
                const needle = (raw[line] || "").trim();
                if (needle) {
                    const shown = field.text.split("\n");
                    let best = -1;
                    for (let i = 0; i < shown.length; ++i) {
                        if (shown[i].includes(needle) && (best < 0 || Math.abs(i - line) < Math.abs(best - line))) best = i;
                    }
                    if (best >= 0) line = best;
                }
            }
            const start = DesktopKeys.matchPosition(field.text, target._lineStart(field.text, line), hit);
            field.forceActiveFocus(Qt.ShortcutFocusReason);
            field.cursorPosition = start;
            if (fromTracker && !(hit.column >= 0)) field.select(start, target._lineEnd(field.text, line));
            if (fromNotes && hit.anchor && field.text.startsWith(hit.anchor, start))
                field.select(start, start + hit.anchor.length);
            const at = field.mapToItem(docScroll.contentItem, 0, field.positionToRectangle(start).y);
            root._scrollTo(at.y - docScroll.height / 3);
            root._requestCaret();
        });
    }
    function focusPersonalNote() {
        if (!root.opened || !root._exists || root._profileId !== AppController.activeProfileId) return;
        personalNotes.caretToEnd();
        personalNotes.focusEnd();
        root._requestCaret();
    }
    // Where the keyboard goes in the document: a task with no title yet into
    // its title; any other onto the document, where its keys work at once —
    // d is Done, / the insert menu, i the title, Esc back. Opened into the
    // title, "/" from the hint and "d" from the button were typed into it
    // (IDIOT-DOC-10, the owner's "/" report).
    function takeFocus() {
        if (String(titleField.text).trim().length === 0) root.focusTitle();
        else root.focusDocument();
    }
    // The document itself, not whatever field inside it had focus last: a
    // FocusScope hands the keyboard back to that child, a hidden chip field
    // included (IDIOT-DOC-6). The sink sits in the scope; the keys it takes
    // travel up to the document's own handlers.
    function focusDocument() {
        docFocus.forceActiveFocus();
    }
    Item {
        id: docFocus
        objectName: "task-doc-focus"
        width: 0
        height: 0
    }
    function focusTitle() {
        titleField.forceActiveFocus();
        titleField.cursorPosition = titleField.length;
    }
    // Keep document shortcuts in the text the user last worked in.
    property bool _notesLast: false
    readonly property MdBlockEditor _entry: root._isTicket ? personalNotes : body
    readonly property MdBlockEditor _currentText: root._notesLast ? personalNotes : root._entry
    function slashInsert() {
        const target = root._currentText;
        if (target.readOnly) return;
        const id = root.taskId, owner = root._profileId;
        target.appendBlock();
        Qt.callLater(() => {
            if (id === root.taskId && owner === root._profileId && target.editor.activeFocus) target.openSlashMenu();
        });
    }
    // A linked card, or a checklist item that became one: opened here.
    function openOther(id) {
        if (id && id.length > 0 && AppController.taskById(id).id) root.open(id);
    }
    function close() {
        if (!root.opened) return;
        root._closeMenus();
        root.flush();
        root._leavePlace();
        root._resetEdits();
        const id = root.taskId;
        root._clearCards();
        root.taskId = "";
        root.full = false;
        root.closed(id);
    }
    // The body's scroll, kept over a trip to Settings (dogfood 2026-10-22 #4).
    function scrollPos() { return docScroll.contentY; }
    function setScrollPos(y) { root._scrollTo(y); }
    function openInboxReason(entry) {
        if (!root.opened || root.taskId !== entry.taskId) return;
        if (entry.profile && entry.profile !== AppController.activeProfileId) return;
        if (entry.roles && AppController.reviewTarget(root.taskId).url !== entry.url) return;
        if ((entry.kind === "thread" || entry.kind === "review" || entry.kind === "ci" && threadsPanel.target.canReadCi === true) && threadsPanel.canInspect)
            threadsPanel.inspect(String(entry.thread || ""), entry.kind === "ci");
        else if (entry.kind === "comments") root.jumpTo("comments");
        else if (entry.kind === "ci") {
            root.openBlock("code");
            if (!root._sideShown) root.metaOpen = true;
            Qt.callLater(() => {
                if (!root.opened || root.taskId !== entry.taskId) return;
                const target = root.taskCi || codeBlock;
                if (root._sideShown) sideScroll.keepInView(target);
                else root._keepInView(target, 0, Theme.px(100));
            });
        }
    }
    // Write what is typed now (before a switch, a quit, a close).
    function flush() {
        if ((titleField.activeFocus && titleField.inputMethodComposing)
            || (body.editor.activeFocus && body.editor.inputMethodComposing)
            || (personalNotes.editor.activeFocus && personalNotes.editor.inputMethodComposing)
            || (root.descEditing && root.descEditor.editor.activeFocus && root.descEditor.editor.inputMethodComposing))
            InputMethod.commit();
        if (root._draft) root._draft.flush();
        if (root._plan) root._plan.flush();
        if (root.descEditing) root.descEditor.flush();
        root._stashTrackerDrafts();
        if (!root._isTicket) body.flush();
        personalNotes.flush();
        saveTimer.stop();
        if (root._dirtyTitle || body.dirty || personalNotes.dirty) root._save();
        root._storePlace();
    }
    // The plan (my checklist) and the links, asked for from "+ свойство".
    function startPlan() { if (root._plan) root._plan.startAdding(); }
    function startLink(kind) {
        // On laptops the details column lives in the folded document. An
        // input opened from + Property must be visible *before* it takes focus.
        if (!root._sideShown) root.metaOpen = true;
        relations.startAdding(kind);
    }
    function showDependencies() {
        if (!root._exists || root._profileId !== AppController.activeProfileId) return;
        if (!root._sideShown) root.metaOpen = true;
        if (!root._dependencies.waits && !root._dependencies.blocks) {
            root.startLink("blockedBy");
            return;
        }
        root.revealInput(relations);
    }
    readonly property var _dependencies: root.opened && root._exists && root._profileId === AppController.activeProfileId
        ? Planning.summary(root.taskId) : ({})

    // A task deleted while open (another view, a pull): close, and say so.
    // Checked a moment later: a model mid-update can lack the row for an
    // instant (a reset), and that is not a deletion.
    on_ExistsChanged: if (root.opened && !root._exists && root._loadedId.length > 0) Qt.callLater(root._closeIfGone)
    function _closeIfGone() {
        if (!root.opened) return;
        // A missing task returns an empty QVariantMap. A redundant truth test on
        // the map makes Qt 6.9 compile the next lookup against an untyped QVariant.
        if (AppController.taskById(root.taskId).id) { root._rev++; return; }
        // A deletion from another view can race the two typing timers.
        root.flush();
        root._closeLocalEditors();
        root.taskId = "";
        root.full = false;
        root.closed("");
    }

    // ── loading and saving ──
    property string _loadedId: ""
    // The profile the task was opened in.
    property string _profileId: ""
    property bool _loading: false
    property bool _dirtyTitle: false
    property string _savedTitle: ""
    property var _textOrigin: ({})
    property string _recoveredNote: ""
    property real _doneClickAt: 0

    function _load() {
        if (!root._exists) return;
        root._loading = true;
        root._passingThrough = false;
        root._textOrigin = { provider: root.task.externalProvider || "", url: root.task.externalUrl || "",
                             externalKey: root.task.externalKey || "" };
        root._savedTitle = root.task.title;
        titleField.text = root._savedTitle;
        body.resetText(root._isTicket ? "" : String(root.task.desc || ""));
        personalNotes.resetText(AppController.taskLocalNotes(root.taskId));
        root._loadedId = root.taskId;
        root._dirtyTitle = false;
        root._recoveredNote = "";
        root._loading = false;
    }

    // Rich mode keeps its editor alive even outside keyboard focus. A
    // visible editor can still be clean, including right after an IPC flush.
    // Wait for the new task map. A revision signal can arrive before
    // its binding has pulled the new local description from the model.
    onTaskChanged: {
        if (root._loading || !root.task || !root.task.id || root._loadedId !== root.taskId || root._profileId !== AppController.activeProfileId) return;
        if (!root._dirtyTitle && !root._titleEdited && !titleField.inputMethodComposing && root._savedTitle !== root.task.title) {
            root._loading = true;
            root._savedTitle = root.task.title;
            titleField.text = root._savedTitle;
            root._loading = false;
        }
        if (!root._isTicket) body.refreshText(String(root.task.desc || ""));
        personalNotes.refreshText(AppController.taskLocalNotes(root.taskId));
    }

    function _save() {
        if (!root.taskId || root._loadedId !== root.taskId || root._profileId !== AppController.activeProfileId) return;
        saveTimer.stop();
        const edit = Object.assign({}, root._textOrigin);
        // Keep a blank title marked unsaved until focus leaves the field.
        const title = root._cleanTitle(titleField.text);
        const saveTitle = root._dirtyTitle && title.length > 0;
        if (saveTitle) {
            edit.beforeTitle = root._savedTitle;
            edit.title = title;
        }
        if (!saveTitle && !body.dirty && !personalNotes.dirty) return;
        if (body.dirty) {
            edit.beforeDescription = body.savedText;
            edit.description = body.rawText;
        }
        personalNotes.writeNote(edit);

        const result = AppController.saveTaskDocumentText(root._profileId, root.taskId, edit);
        if (result.recovered) {
            // The newer value stayed in the task and our changes are in a
            // separate local note. Never retry against the replaced value.
            body.dirty = false;
            personalNotes.dirty = false;
            root._dirtyTitle = false;
            if (root._exists) root._load();
            root._recoveredNote = result.recovered;
        } else if (result.saved) {
            if (saveTitle) {
                root._savedTitle = title;
                root._dirtyTitle = false;
            }
            if (body.dirty) body.acceptText(edit.description);
            if (personalNotes.dirty) personalNotes.acceptText(edit.notes);
        }
    }
    Timer { id: saveTimer; interval: 600; onTriggered: root._save() }
    function _cleanTitle(t) { return String(t || "").replace(/\s*\n\s*/g, " ").trim().substring(0, 500); }
    Connections {
        target: Qt.application
        function onAboutToQuit() {
            root.flush();
            root._observePlace();
        }
    }
    // Another profile is about to be opened: what is typed goes into this
    // one's task first (PRES-1), and the document closes with it.
    Connections {
        target: AppController
        function onFlushEditorsRequested() { root.flush(); }
        function onAboutToChangeActiveNote() { if (root.opened) root.flush(); }
        function onActiveProfileChanged() {
            if (!root.opened || root._profileId === AppController.activeProfileId) return;
            root._leavePlace();
            root._resetEdits();
            root._clearCards();
            root.taskId = "";
            root.full = false;
            root.closed("");
        }
    }

    // ── fields ──
    function _setField(key, value) {
        const d = Object.assign({}, root.task);
        d._originalId = root.taskId;
        d[key] = value;
        AppController.saveTask(d);
    }
    function _statusName(id) {
        const sts = AppController.statuses;
        for (let i = 0; i < sts.length; i++) if (sts[i].id === id) return sts[i].name;
        return id;
    }
    // "Статус" in bold, "статус" in quiet (the sheets' chip keys).
    function _key(s) {
        const t = String(s || "");
        if (t.length === 0) return t;
        return t.charAt(0).toUpperCase() + t.slice(1);
    }
    function _valid(d) { return !!(d && d.getTime && !isNaN(d.getTime())); }
    function _dayDiff(d) {
        const a = new Date(d.getFullYear(), d.getMonth(), d.getDate());
        const n = new Date();
        const b = new Date(n.getFullYear(), n.getMonth(), n.getDate());
        return Math.round((a - b) / 86400000);
    }
    // "сегодня", "завтра", "вчера", else "9 окт".
    function _relDay(d) {
        const k = root._dayDiff(d);
        if (k === 0) return I18n.t("common.today").toLowerCase();
        if (k === 1) return I18n.t("common.tomorrow").toLowerCase();
        if (k === -1) return I18n.t("common.yesterday").toLowerCase();
        return I18n.fmtDate(d, "dayMonth");
    }
    // "сегодня 17:00–18:30" (the estimate gives the end), "завтра".
    // "Remind me" (APP-319): "за 15 мин", or the moment, as the chips say it.
    function _remindLabel() {
        const t = root.task;
        if (t.remindLead !== undefined && t.remindLead >= 0) return I18n.t("taskdoc.remind.lead").arg(t.remindLead);
        return root._when(t.remindAt, true, 0);
    }
    function _when(d, hasTime, minutes) {
        if (!root._valid(d)) return "";
        if (!hasTime) return root._relDay(d);
        let s = root._relDay(d) + " " + I18n.fmtTime(d);
        if (minutes > 0) s += "–" + I18n.fmtTime(new Date(d.getTime() + minutes * 60000));
        return s;
    }
    // Which properties show as chips: a set one always, an empty one only
    // when asked for with "+ property".
    property var _shown: []
    function _has(key) {
        const t = root.task;
        if (!root._exists) return false;
        switch (key) {
        // P2 is the import default. Keep explicit personal overrides visible.
        case "priority": return !root._isTicket || !!root._tv.myPriority || (!!t.priority && t.priority !== "P2");
        case "scheduled": return root._valid(t.scheduledAt);
        case "due": return root._valid(t.dueAt);
        case "labels": return (t.labels || []).length > 0;
        case "recurrence": return String(t.recurrence || "").length > 0;
        case "estimate": return root._effort.shown;
        case "tags": return root._localTags.length > 0;
        case "remind": return !!t.reminder || root._valid(t.remindAt) || (t.remindLead !== undefined && t.remindLead >= 0);
        }
        return true;
    }
    // My own layer (APP-238/239): both sides of priority and due, my tags.
    // The estimate in the card (item 19): the tracker's figures, read only,
    // and mine on the task. The chip says "spent / estimate"; the estimate is
    // mine, else the tracker's original one; spent is the tracker's logged
    // time plus my timer's.
    readonly property var _trackerEst: root._rev >= 0 && root._isTicket ? AppController.trackerEstimate(root.taskId) : ({})
    readonly property string _estProvider: root._isTicket ? String(root._ticket.provider || "") : ""
    // My timer, the running session included (a minute at a time).
    property int _clockTick: 0
    readonly property int _timerSeconds: {
        if (root._clockTick < 0 || !root._exists) return 0;
        return root.task.isTiming ? Math.max(0, AppController.elapsedSecondsFor(root.taskId))
                                  : Math.max(0, Number(root.task.trackedSeconds || 0));
    }
    Timer {
        interval: (60 - (root._timerSeconds % 60)) * 1000
        repeat: true
        running: !!root.task.isTiming && root.opened && AppController.appActive
        onRunningChanged: if (running) root._clockTick++
        onTriggered: root._clockTick++
    }
    readonly property int _timerMin: Math.floor(root._timerSeconds / 60)
    readonly property int _trackerSpent: root._trackerEst.spentMinutes || 0
    readonly property int _estMinutes: root._exists && root.task.estimateMinutes > 0 ? root.task.estimateMinutes
                                       : (root._trackerEst.originalMinutes || 0)
    readonly property var _effort: Effort.summary(root._trackerSpent + root._timerMin, root._estMinutes, root._estProvider)
    readonly property bool _hasPoints: root._trackerEst.points !== undefined
    // E in the document (Alt+E in Classic), Enter on the chip, the add
    // menu: the popover under the chip, which comes out for it.
    property bool _estChipAdded: false
    readonly property EstimatePopup estimatePopup: estimateLoader.item as EstimatePopup
    function openEstimate() {
        if (!root._sameCard(root._openSerial) || root.estimatePopup?.visible) return;
        estimateLoader.active = true;
        if (!root.estimatePopup) return;
        if (!root._visible("estimate")) {
            root._estChipAdded = true;
            root._shown = root._shown.concat(["estimate"]);
        }
        // Give the property menu its focus grab back before opening. Never
        // apply a pending shortcut to a different or re-opened document.
        Qt.callLater(root._openEstimatePopup, root._openSerial);
    }
    function _openEstimatePopup(serial: int) {
        if (root._sameCard(serial)) root.estimatePopup.openTask(root.task);
    }
    function _removeEmptyEstimate() {
        if (root._estChipAdded && !root._has("estimate"))
            root._shown = root._shown.filter((k) => k !== "estimate");
        root._estChipAdded = false;
    }
    function _closeLocalEditors() {
        root.estimatePopup?.close();
        root._removeEmptyEstimate();
        root._tagsEditing = false;
    }
    readonly property var _tv: root._rev >= 0 && root._exists ? AppController.trackerValues(root.taskId) : ({})
    readonly property bool _mine: root._isTicket && (String(root._tv.myPriority || "").length > 0 || root._valid(root._tv.myDueAt))
    readonly property var _localTags: root._exists && root.task.localTags ? root.task.localTags : []
    property bool _tagsEditing: false
    readonly property TaskLocalTags _tagsEditor: tagsLoader.item as TaskLocalTags
    function openTags(fromMenu: bool) {
        if (!root._sameCard(root._openSerial)) return;
        tagsLoader.active = true;
        if (!root._tagsEditor) return;
        root._tagsEditing = true;
        if (fromMenu) Qt.callLater(root._beginTags, root._openSerial);
        else root._beginTags(root._openSerial);
    }
    function _beginTags(serial: int) {
        if (root._tagsEditing && root._sameCard(serial)) root._tagsEditor.open();
    }
    function _visible(key) { return root._has(key) || root._shown.indexOf(key) >= 0; }
    function _releaseClosedBuffers(serial, owner) {
        if (root.opened || root._openSerial !== serial || root._profileId !== owner || root._loading) return;
        root._loading = true;
        try {
            body.releaseSavedText();
            personalNotes.releaseSavedText();
        } finally {
            root._loading = false;
        }
    }
    onTaskIdChanged: {
        // Let focus return first. A fast reopen must keep the new buffers,
        // and a destroyed sheet must also drop its deferred call.
        if (!root.taskId)
            Qt.callLater(root._releaseClosedBuffers, root._openSerial, root._profileId);
        root._closeMenus();
        root._shown = [];
        root._tagsEditing = false;
        root._branchTodos = [];
        root._branchTodoStatus = "";
    }

    // A date typed into a chip ("tomorrow 15:00", "пт"): read like the input.
    function _applyDate(field, text) {
        const s = String(text || "").trim();
        if (s.length === 0) {
            AppController.clearTaskDate(root.taskId, field);
            return;
        }
        const r = AppController.parseDateTime(s, new Date());
        if (r && r.ok) AppController.rescheduleTask(root.taskId, field, r.start, r.hasTime);
        else AppController.showToast(I18n.t("taskdoc.date.unknown").arg(s));  // it said nothing (IDIOT-DOC-15)
    }
    // Ctrl+Z with the keyboard in the document: the body's own steps first;
    // never the app's step that made this task — that deleted the task
    // under the caret (IDIOT-DOC-17).
    function undo() {
        const target = root._currentText;
        if (target.source.canUndo) {
            target.source.undo();
            target.flush();
            return;
        }
        if (AppController.undoWouldRemoveTask(root.taskId)) {
            AppController.showToast(I18n.t("taskdoc.undo.wouldDelete"));
            return;
        }
        AppController.undo();
    }
    // A single-letter key reads as the keymap writes it ("d", "t").
    function _keyOf(id) {
        const k = I18n.shortcut(id);
        return k.length === 1 ? k.toLowerCase() : k;
    }
    readonly property bool _done: AppController.statusCategory(root.task.status || "") === "done"
    readonly property bool _personalStatus: root._isTicket && !IntegrationActivity.canPublishStatus(root._ticket)
    readonly property string _statusLock: IntegrationActivity.columnLock(root._ticket)
    readonly property bool _confirmStatus: root._isTicket && !root._personalStatus && !root._statusLock
        && AppController.trackerWriteEnabled(root._provider)
    readonly property int _unfinished: root._rev >= 0 && root._exists && root.opened && !root._done
                                       ? AppController.unfinishedSteps(root.taskId) : 0
    function showUnfinished() {
        const step = root._plan && root._plan.items.find(row => !row.done);
        if (step) {
            root._plan.focusItem(step.id);
            const focused = root.Window.activeFocusItem;
            if (focused) root._keepInView(focused, 0, focused.height);
            return;
        }
        const line = String(root.task.desc || "").split("\n").findIndex(t => /^\s*[-*+]\s+\[ \]/.test(t));
        if (line >= 0) root.revealMatch({id:root.taskId, line:line});
        else smartList.revealFirstUnfinished();
    }
    function toggleCompletion() {
        if (root._statusLock) { AppController.showToast(root._statusLock); return; }
        root.flush();
        AppController.toggleDone([root.taskId]);
    }

    // ── history (DG-061): the three newest facts, said shortly ──
    readonly property var _history: root._rev >= 0 && root._exists ? AppController.taskHistory(root.taskId) : []
    function _histWhen(at, withTime) {
        const d = new Date(at);
        if (!root._valid(d)) return "";
        const day = root._relDay(d);
        return withTime && root._dayDiff(d) === 0 ? day + " " + I18n.fmtTime(d) : day;
    }
    function _isoDay(s) {
        const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(s || ""));
        return m ? I18n.fmtDate(new Date(+m[1], +m[2] - 1, +m[3]), "dayMonth") : String(s || "—");
    }
    function _histText(e) {
        const from = root._badge.name || root._ticket.provider || "";
        switch (e.kind) {
        case "created":
            if (e.sync && from.length > 0) return I18n.t("taskdoc.hist.createdFrom").arg(from);
            return I18n.t("taskdoc.hist.created");
        case "status":
            return "→ " + root._statusName(e.to);
        case "pushed": return I18n.t("taskdoc.hist.pushed").arg(root._statusName(e.to));
        case "due": return I18n.t("taskdoc.hist.due").arg(String(e.to || "").length > 0 ? root._isoDay(e.to) : "—");
        case "scheduled": return I18n.t("taskdoc.hist.scheduled").arg(String(e.to || "").length > 0 ? root._isoDay(e.to) : "—");
        case "priority": return I18n.t("taskdoc.hist.priority").arg(String(e.to || "—"));
        case "title": return I18n.t("taskdoc.hist.title");
        }
        return String(e.kind);
    }
    readonly property var _historyRows: {
        const out = [];
        const h = root._history || [];
        for (let i = 0; i < h.length && out.length < 3; i++)
            out.push(root._histWhen(h[i].at, h[i].kind === "status") + " · " + root._histText(h[i]));
        // Nothing recorded yet: the last column change, which is known.
        if (out.length === 0 && root._valid(root.task.statusChangedAt))
            out.push(root._histWhen(root.task.statusChangedAt, true) + " · → " + root._statusName(root.task.status || ""));
        return out;
    }

    // ── code (DG-061): branch, PR + CI, tracker ──
    readonly property int _prNumber: root._exists ? (root.task.prNumber || 0) : 0
    // CI of the request: the reading the card's dot and chip show too
    // (dogfood 2026-10-22). The raw prChecks was whichever of the watcher
    // and the tracker wrote last, and said "failed" beside a green card.
    readonly property var _ci: root._rev >= 0 && root._exists && AppController.mrRevision >= 0
        ? AppController.ciOf(root.taskId) : ({})
    readonly property string _ciState: String(root._ci.state || "")
    // GitLab's "!341" is a merge request, GitHub's "#341" a pull request.
    readonly property string _prWord: String(root._ci.ref || "").indexOf("!") === 0
                                      || String(root.task.prUrl || "").indexOf("/-/merge_requests/") >= 0
                                      ? I18n.t("taskdoc.mr") : I18n.t("taskdoc.pr")
    // "CI упал · 2 из 9", "CI идёт 4/7", "CI прошёл · старый пуш".
    readonly property string _ciWords: {
        const c = root._ci, s = root._ciState;
        if (s.length === 0) return "";
        if (s === "failed")
            return I18n.t("ci.state.failed") + ((c.total || 0) > 0 ? " · " + I18n.t("ci.row.of").arg(c.failed || 0).arg(c.total) : "");
        if (s === "running")
            return I18n.t("ci.state.running") + ((c.total || 0) > 0 ? " " + (c.done || 0) + "/" + c.total : "");
        if (s === "unknown" && String(c.staleState || "").length > 0)
            return I18n.t("ci.chip.stale").arg(I18n.t("ci.state." + c.staleState));
        return I18n.t("ci.state." + s);
    }
    readonly property string _ciWhen: [String(root._ci.sha || ""), String(root._ci.ago || "")].filter(x => x.length > 0).join(" · ")
    readonly property string _trackerLabel: root._isTicket
        ? ((root._badge.name || root._ticket.provider || "") + " " + (root._ticket.displayKey || root.task.externalKey || "")).trim() : ""

    readonly property var _plan: checklist
    readonly property var _draft: commentDraft

    // Esc and mouse Back dismiss one visible field before following
    // the card's history. Give the focused editor first refusal.
    function handleInputBack(): bool {
        if (!root.opened) return false;
        const fields = [root._tagsEditor, smartList, relations, sessionList, root._plan];
        for (let it = root.Window.window && root.Window.window.activeFocusItem; it; it = it.parent) {
            if (fields.includes(it) && it.visible && it.handleBack()) return true;
            if (it === root) break;
        }
        for (const field of fields) {
            if (field && field.visible && field.handleBack()) return true;
        }
        return false;
    }
    Keys.onEscapePressed: (event) => {
        if (!event.isAutoRepeat && !root.handleInputBack()) root.close();
        event.accepted = true;
    }
    // Tab walks the document and comes round inside it: it left for the
    // sidebar behind the scrim, where Esc no longer closed it (VERIFY-A-1).
    Keys.onTabPressed: (e) => { root._tabWithin(true); e.accepted = true; }
    Keys.onBacktabPressed: (e) => { root._tabWithin(false); e.accepted = true; }
    // "каждый месяц, 1-го", "по понедельникам": the rule as it is, its day
    // included (A2-22); the chip used to drop the ":1".
    function _recurLabel(r) {
        const rule = String(r || "");
        if (rule.length === 0) return "";
        // "раз в 2 недели", "по пн, ср" (B7).
        const interval = TaskDates.intervalText(rule);
        if (interval.length > 0) return interval;
        const monthly = /^every:month:(\d+)$/.exec(rule);
        if (monthly) {
            const l = I18n.t("editor.recur.monthlyOn").arg(monthly[1]);
            return l.charAt(0).toLowerCase() + l.slice(1);
        }
        const key = "taskdoc.repeat." + rule.replace("every:", "");
        const t = I18n.t(key);
        return t === key ? rule : t;
    }
    // The menu's rules: the five plain ones, the weekday and the day of the
    // month the task's own date gives, and the current rule when it is none
    // of these — so it is marked and picking it keeps it (A2-22).
    readonly property var _recurOptions: {
        const out = ["", "every:day", "every:weekday", "every:week", "every:2:week", "every:month"];
        const at = root._valid(root.task.recurrenceAnchor) ? new Date(root.task.recurrenceAnchor) : new Date();
        const dows = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
        out.push("every:" + dows[at.getDay()]);
        out.push("every:month:" + at.getDate());
        const cur = String(root.task.recurrence || "");
        if (cur.length > 0 && out.indexOf(cur) < 0) out.push(cur);
        // Any other interval, typed (B7): "every 3 weeks", "пн, ср".
        out.push("custom");
        return out;
    }
    // The "Custom interval…" row's field: the words read by the same parser
    // as quick capture; what is not a repeat stays in the field, marked.
    property bool _recurEditing: false
    property bool _recurBad: false
    // The chip the row brought out for the field, taken back when nothing
    // is set ("Repeat" with no rule under it).
    property bool _recurChipAdded: false
    function startCustomRecur() {
        root._recurChipAdded = root._shown.indexOf("recurrence") < 0;
        root._shown = root._shown.concat(["recurrence"]);
        root._recurBad = false;
        root._recurEditing = true;
        recurField.text = "";
        Qt.callLater(recurField.forceActiveFocus);
    }
    function applyCustomRecur(text) {
        const rule = AppController.recurrenceFromText(text);
        if (rule.length === 0) { root._recurBad = true; return false; }
        root._recurEditing = false;
        root._recurBad = false;
        root._setField("recurrence", rule);
        root.focusDocument();
        return true;
    }
    function cancelCustomRecur() {
        root._recurEditing = false;
        if (root._recurChipAdded && !root._has("recurrence"))
            root._shown = root._shown.filter((k) => k !== "recurrence");
        root._recurChipAdded = false;
    }
    // Each markdown editor has one stop in the document's tab order.
    function _textStop(it) {
        for (let p = it; p && p !== root; p = p.parent) {
            if (p === body) return bodyStop;
            if (p === personalNotes) return notesStop;
        }
        return null;
    }
    // The visible Tab stops under an item, in the order they are drawn.
    function _stopsIn(item) {
        if (!item || !item.visible || item === body || item === personalNotes) return [];
        let out = item.activeFocusOnTab === true && item.enabled ? [item] : [];
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) out = out.concat(root._stopsIn(kids[i]));
        return out;
    }
    // How many lines the title takes at its full size, measured apart from
    // the field so the size it picks does not feed back into it.
    TextMetrics {
        id: titleMetrics
        font.family: Theme.fontUi
        font.pixelSize: Theme.typeStep(7)
        font.weight: Theme.fwHeading
        text: titleField.text
    }
    readonly property int _titleStepsDown: {
        const w = titleField.width;
        if (w <= 0) return 0;
        // A word wrapped whole leaves the end of each line short: a fifth.
        const lines = Math.ceil(titleMetrics.advanceWidth * 1.2 / w);
        return lines > 6 ? 3 : (lines > 3 ? 2 : (lines > 2 ? 1 : 0));
    }
    // Where Tab in the text indents rather than moves on: lines selected, a
    // list item, inside a ``` fence; Shift+Tab only where there is an indent
    // to take back. Not while the keyboard is only passing through: Tab from
    // the chips into a text that opens on "- item" indented it.
    property bool _passingThrough: false
    function _tabIndents(field, forward) {
        if (root._passingThrough) return false;
        const t = String(field.text);
        const a = field.selectionStart, b = field.selectionEnd;
        if (b > a && t.substring(a, b).indexOf("\n") >= 0) return true;
        const caret = field.cursorPosition;
        const start = t.lastIndexOf("\n", caret - 1) + 1;
        let end = t.indexOf("\n", caret);
        if (end < 0) end = t.length;
        const line = t.substring(start, end);
        if (!forward && !/^\s/.test(line)) return false;
        if (/^\s*([-*+]|\d+[.)])\s/.test(line)) return true;
        const fences = t.substring(0, start).split("\n").filter(l => /^\s*```/.test(l)).length;
        return fences % 2 === 1;
    }
    function _tabWithin(forward) {
        const focus = root.Window.activeFocusItem || root;
        const stop = root._textStop(focus);
        const cur = stop || focus;
        root._passingThrough = false;
        // A text field is drawn over its markdown rows. Walk from the
        // corresponding stop, skipping the internal nodes in either direction.
        if (stop && !forward) {
            let before = [];
            for (let node = stop; node && node !== docContent && node.parent; node = node.parent) {
                const kids = node.parent.children;
                let level = [];
                for (let i = 0; i < kids.length && kids[i] !== node; i++)
                    level = level.concat(root._stopsIn(kids[i]));
                before = level.concat(before);
            }
            if (before.length > 0) {
                before[before.length - 1].forceActiveFocus(Qt.BacktabFocusReason);
                return;
            }
        }
        const fits = it => it !== docFocus && it !== cur && it.visible && !root._textStop(it);
        const reason = forward ? Qt.TabFocusReason : Qt.BacktabFocusReason;
        let next = cur.nextItemInFocusChain(forward);
        for (let n = 0; n < 200 && next; n++) {
            let inside = false;
            for (let p = next; p; p = p.parent)
                if (p === root) { inside = true; break; }
            // Out of the document: round to its other end. Shift+Tab from
            // the top went on to the board's cards behind it.
            if (!inside) break;
            if (fits(next)) {
                next.forceActiveFocus(reason);
                return;
            }
            next = next.nextItemInFocusChain(forward);
        }
        const all = root._stopsIn(root).filter(fits);
        if (all.length > 0) all[forward ? 0 : all.length - 1].forceActiveFocus(reason);
        else root.focusTitle();
    }
    // Return on the document goes into the text, at its end: the drawn
    // text gave no sign it could be typed into, and in rich the old
    // full-width toggle here never ran (body.editing is always true).
    Keys.onReturnPressed: (e) => {
        if (titleField.activeFocus || body.editor.activeFocus || personalNotes.editor.activeFocus) { e.accepted = false; return; }
        root._currentText.caretToEnd();
        root._currentText.focusEnd();
    }

    // Main supplies the window width. A freestanding document uses its own width.
    property real windowWidth: 0
    // Only as Main says: a document made alone (a test) is not narrow.
    readonly property bool _narrowWindow: root.windowWidth > 0 && Theme.taskNarrowAt(root.windowWidth)
    // Over the board (not the whole area): Main dims the board behind it.
    readonly property bool beside: !root.full
    function toggleFull() { root.full = !root.full; }
    // The UI settings, read where a binding needs them and written whole.
    readonly property var hostWindow: root.Window.window
    function openFieldSettings() {
        if (root._fieldAccess.row && root._provider && !root._canEdit)
            AppController.trackerSettingsRequested(root._provider, root._fieldAccess.row);
    }
    function _settings() {
        return AppController.appSettings;
    }
    function _writeSetting(key, value) {
        let s = {};
        try { s = JSON.parse(AppController.appSettingsJson || "{}") || {}; } catch (e) { s = {}; }
        if (value === undefined || value === null) delete s[key];
        else s[key] = value;
        AppController.appSettingsJson = JSON.stringify(s);
    }

    // Each section of the properties column folds by its heading (click or
    // Space) and stays folded for every task: kept per kind in the
    // settings (Pick-SideOpen). Folded until opened: the rare ones.
    readonly property var _foldSaved: {
        const f = root._settings().taskBlocksFolded;
        return f ? f : ({});
    }
    function _foldDefault(kind) {
        return kind === "owners" || kind === "mentions" || kind === "history" || kind === "origin";
    }
    function isOpen(kind) {
        const v = root._foldSaved[kind];
        return v === undefined ? !root._foldDefault(kind) : !v;
    }
    function toggleBlock(kind) {
        let s = {};
        try { s = JSON.parse(AppController.appSettingsJson || "{}") || {}; } catch (e) { s = {}; }
        const f = Object.assign({}, s.taskBlocksFolded && typeof s.taskBlocksFolded === "object" ? s.taskBlocksFolded : {});
        f[kind] = root.isOpen(kind);
        s.taskBlocksFolded = f;
        AppController.appSettingsJson = JSON.stringify(s);
    }
    function openBlock(kind) { if (!root.isOpen(kind)) root.toggleBlock(kind); }
    // On a narrow window the properties are a line under the chips; "Код,
    // треды, история ▾" opens what the column would hold, there.
    property bool metaOpen: false
    function toggleMeta() { root.metaOpen = !root.metaOpen; }
    // e on the document: the description into its editor (Pick-Edit).
    // The Vim keymap reads e as the estimate's key; on a ticket that can be
    // edited the document takes it (Main asks here first).
    readonly property var claimedKeys: ["task.estimate"]
    function runClaimed(id) {
        if (id !== "task.estimate" || !root._canEdit || root.descEditing) return false;
        if (String(AppController.shortcutFor("task.estimate")).toUpperCase() !== "E") return false;
        return root.startDescEdit();
    }

    // Keep reading margins on a monitor. Give that space back to the
    // title and actions in a narrow split or at a large interface scale.
    readonly property int _docMax: root._narrowWindow ? Theme.taskTextMaxNarrow : Theme.taskTextMax
    readonly property int _padX: root._wideSheet
        ? Math.max(Theme.spXl, Theme.px(44) - Math.floor((root._boxW - root._sideW - root._docW - root._spreadGap) / 2))
        : root._docW < Theme.px(416) ? Theme.spLg
        : root._docW < Theme.px(588) ? Theme.px(20)
        : root._narrowWindow || root.width < Theme.px(900) ? Theme.px(36) : Theme.px(40)
    readonly property real _lineWidth: Math.max(0, root._docW - 2 * root._padX)
    readonly property bool _shortHeader: root._lineWidth < Theme.px(492)
    readonly property bool _miniHeader: root._lineWidth < Theme.px(352)
    readonly property int _sideW: root._wideSheet ? Theme.taskSideColumnWide
        : root.full ? Theme.taskSideColumnFull : Theme.taskSideColumn
    readonly property int _sideInset: root._wideSheet ? Theme.px(32) : Theme.sp3xl
    readonly property int _contentTopPad: root._short ? Theme.spSm : root._wideSheet ? Theme.px(28) : Theme.spXl
    readonly property TaskCiPanel taskCi: taskCiHost.item as TaskCiPanel
    readonly property bool _hasCode: !!root.task.branch || root._prNumber > 0 || !!root._ciState || !!threadsPanel.target.key
    // A short panel (a 720p screen at 125 %): tighter margins.
    readonly property bool _short: root.height < Theme.px(640)
    // Give a wide sheet more room for issue relationships, while keeping
    // a line of prose readable. Centre both columns as a single unit.
    readonly property real _boxW: Math.min(root.width, Math.max(Theme.taskFullMax, Theme.px(1390)))
    readonly property bool _wideSheet: !root._narrowWindow && root._boxW > Theme.taskFullMax
    readonly property real _spreadGap: root._wideSheet ? Math.round(Math.max(0, root._boxW - root._sideW - root._docW) * 0.36) : 0
    readonly property bool _sideShown: !root._narrowWindow && root._boxW >= Theme.px(440) + root._sideW
    readonly property real _docW: Math.round(Math.min(root._docMax, root._boxW - (root._sideShown ? root._sideW : 0)))

    // A long description folds to its first lines (Redo-Sheet-Quiet),
    // "Читать целиком · ещё N экрана ↓" opens it (Pick-Expanded), per task.
    // A local task has its own description and personal notes. Neither the
    // tracker reader nor its separate draft editor is part of that workflow.
    readonly property MdBlockEditor descEditor: editDescLoader.item as MdBlockEditor
    readonly property DescriptionViewport _viewport: descClip.item as DescriptionViewport
    readonly property MdBlockEditor trackerBody: root._viewport ? root._viewport.reader : null
    readonly property real _readerHeight: root.trackerBody ? root.trackerBody.contentHeight : 0
    property bool descExpanded: false
    readonly property real _foldH: Math.min(Theme.px(200), Math.max(Theme.px(96), Math.round(docScroll.height * 0.30)))
    // Folded, the text is drawn without its pictures: they are the
    // thumbnails under it, not a big one cut off by the fold. How tall the
    // whole text is, then, is measured while it is drawn whole and kept
    // (0: not measured yet, so drawn whole).
    readonly property string _descFull: root._spacedFences(root._trackerText)
    readonly property string _descNoImages: root._descFull.replace(/!\[[^\]]*\]\([^)]*\)/g, "").replace(/\n{3,}/g, "\n\n").trim()
    // Taken once the whole text has stopped growing (its pictures load one
    // by one, each a jump): a height caught mid-load said "~30 экранов".
    property real _descFullH: 0
    on_DescFullChanged: {
        root._descFullH = 0;
        if (root._descFull.length) descMeasure.restart();
        else descMeasure.stop();
    }
    Timer {
        id: descMeasure
        interval: 250
        onTriggered: if (root.trackerBody && root.trackerBody.text === root._descFull) root._descFullH = root._readerHeight
    }
    // Clip long text immediately, without pushing notes off screen while
    // images settle. Only substitute the image-free copy once the complete
    // source was measured, so its shortened height cannot undo the fold.
    readonly property real _foldThreshold: Math.max(Theme.px(320), docScroll.height * 0.9)
    readonly property bool _descLong: Math.max(root._descFullH, root._readerHeight) > root._foldThreshold
    readonly property bool _descFolded: root._descLong && !root.descExpanded
    readonly property string _descShown: !root.descExpanded && root._descFullH > root._foldThreshold
                                         ? root._descNoImages : root._descFull
    // The pictures of the ticket's text: thumbnails under the folded text.
    readonly property var _descImages: {
        const out = [];
        const re = /!\[([^\]]*)\]\(([^)\s]+)[^)]*\)/g;
        let m;
        const t = root._trackerText;
        while ((m = re.exec(t)) !== null && out.length < 12) out.push({ alt: m[1], src: m[2] });
        return out;
    }
    // Every picture of the ticket as it is read: the description's, then
    // the comments' — the viewer steps through them in this order.
    readonly property var _imageOrder: root._descImages.map((d) => d.src).concat(trackerComments.imageSrcs)
    function foldDescription() {
        root.descExpanded = false;
        Qt.callLater(() => root._scrollTo(descSection.y));
    }

    // The rich editor lays out the text before its enclosing column grows.
    // Wait for that geometry, otherwise the old scroll limit clips long hits.
    readonly property QQC.TextArea _activeText: body.editor.activeFocus ? body.editor
        : personalNotes.editor.activeFocus ? personalNotes.editor
        : root.trackerBody && root.trackerBody.editor.activeFocus ? root.trackerBody.editor
        : root.descEditor && root.descEditor.editor.activeFocus ? root.descEditor.editor
        : commentDraft.editor.activeFocus ? commentDraft.editor : null
    property bool _caretPending: false
    on_ActiveTextChanged: {
        root._caretPending = false;
        if (root._activeText) root._visit(root._activeText === commentDraft.editor ? "comments"
            : root._activeText === personalNotes.editor ? "notes" : root._activeText === body.editor ? "body" : "desc");
        if (root._activeText === commentDraft.editor) root.revealInput(commentDraft.editor);
        if (root._activeText === personalNotes.editor || root._activeText === body.editor) {
            root._notesLast = root._activeText === personalNotes.editor;
            root._requestCaret();
        }
    }

    function _requestCaret() {
        if (!root._activeText || !root.opened) return;
        root._caretPending = true;
        Qt.callLater(root._placeCaret);
    }
    function _placeCaret() {
        const field = root._activeText;
        if (!root._caretPending || !field || !root.opened) return;
        const rect = field.cursorRectangle;
        if (docScroll.height <= 0 || field.mapToItem(docScroll.contentItem, 0, rect.y + rect.height).y > docScroll.contentHeight + 1) return;
        root._caretPending = false;
        root._keepInView(field, rect.y, rect.height);
    }
    Connections {
        target: root._activeText
        function onCursorRectangleChanged() { root._requestCaret(); }
        function onCursorPositionChanged() {
            if (root._activeText && root._activeText.activeFocus)
                root._visit(root._activeText === commentDraft.editor ? "comments"
                    : root._activeText === personalNotes.editor ? "notes" : root._activeText === body.editor ? "body" : "desc");
        }
    }

    // The one scroll of the text column.
    function _scrollTo(y) {
        root._jumpTarget = null;
        const max = Math.max(0, docScroll.contentHeight - docScroll.height);
        docScroll.contentY = Math.max(0, Math.min(y, max));
    }
    // What has the keyboard, kept in view: a caret moving down my notes, a
    // checklist row reached with Tab.
    function _keepInView(item, y, h) {
        if (!item || !docContent) return;
        const p = item.mapToItem(docScroll.contentItem, 0, y);
        const top = docScroll.contentY, bottom = top + docScroll.height;
        if (p.y < top) root._scrollTo(p.y - Theme.spLg);
        else if (p.y + h > bottom) root._scrollTo(p.y + h - docScroll.height + Theme.spLg);
    }

    // Let layouts finish placing a newly opened field and its actions.
    // The properties column moves into docScroll on a small window.
    function revealInput(item) {
        inputReveal.field = item;
        inputReveal.owner = root.taskId;
        inputReveal.restart();
    }
    Timer {
        id: inputReveal
        interval: 0
        property Item field: null
        property string owner: ""
        onTriggered: {
            if (!field || !field.visible || !root.opened || owner !== root.taskId) return;
            if (root._sideShown) sideScroll.keepInView(field);
            // The input can open below the fold. Include posting permissions
            // and controls when they fit, otherwise follow the caret.
            const showDraft = field === commentDraft.editor && field.activeFocus
                && commentDraft.height <= docScroll.height - 2 * Theme.spLg;
            if (!docScroll.moving) DesktopKeys.revealField(docScroll, showDraft ? commentDraft : field, Theme.spLg);
            field = null;
        }
    }

    // The sections of a ticket's text, top to bottom, as laid out now:
    // [{kind, top, bottom}] in the scroll's coordinates.
    readonly property var _sections: {
        const out = [];
        const add = (kind, it) => {
            if (it.visible) out.push({ kind: kind, top: it.y, bottom: it.y + it.height });
        };
        add("desc", descSection);
        add("check", checkSection);
        if ((!trackerComments.folded && trackerComments.hasAny) || commentDraft._shown) add("comments", commentsSection);
        return out;
    }
    // The sections there are, for the digits that jump to them.
    readonly property var _sectionKinds: {
        const k = [];
        if (root._isTicket && root._trackerText.length > 0) k.push("desc");
        if (smartList.totalCount > 0) k.push("check");
        if (root._isTicket && trackerComments.hasAny) k.push("comments");
        return k;
    }
    // Room under the last section, for its heading to reach the top (a
    // jump to it), when there is more than one to jump between.
    readonly property real _tailRoom: {
        const s = root._sections;
        if (!root._isTicket || s.length < 2) return Theme.sp3xl;
        return Math.max(Theme.sp3xl, docScroll.height - (docContent.implicitHeight - s[s.length - 1].top));
    }
    // The section being read: the last whose top is above the top of the
    // view; at the very end, the last one.
    readonly property string activeSection: {
        const s = root._sections;
        if (s.length === 0) return "";
        // At the very end the last one, if it starts in the upper half
        // (a short last section never reaches the top).
        if (docScroll.contentY > 0 && docScroll.atYEnd
                && s[s.length - 1].top < docScroll.contentY + docScroll.height / 2) return s[s.length - 1].kind;
        let k = s[0].kind;
        for (let i = 0; i < s.length; i++) if (s[i].top <= docScroll.contentY + Theme.spLg) k = s[i].kind;
        return k;
    }
    // The section whose heading has scrolled away: a quiet line with its
    // name stays on top of the column until the next one pushes it up
    // (Pick-Expanded: "Описание · Свернуть").
    readonly property var _sticky: {
        const s = root._sections;
        // Section offsets are relative to the padded content column.
        const y = docScroll.contentY - docContent.y;
        for (let i = 0; i < s.length; i++) {
            if (s[i].top < y && s[i].bottom > y + stickyHead.implicitHeight)
                return { kind: s[i].kind, push: Math.round(Math.min(0, s[i].bottom - y - stickyHead.implicitHeight)) };
        }
        return { kind: "", push: 0 };
    }
    // Markdown may still be measuring images or folding the description
    // after a jump. Follow the heading until the reader scrolls away.
    property Item _jumpTarget: null
    property real _jumpY: 0
    on_SectionsChanged: if (root._jumpTarget) Qt.callLater(root._alignJump)
    function _alignJump() {
        const it = root._jumpTarget;
        if (!it || !it.visible || !root.opened || docScroll.moving) {
            root._jumpTarget = null;
            return;
        }
        root._scrollTo(it.y);
        root._jumpY = docScroll.contentY;
        root._jumpTarget = it;
    }
    function jumpTo(kind) {
        if (kind === "comments") commentsSection.choice = 1;
        const it = kind === "desc" ? descSection : kind === "check" ? checkSection : commentsSection;
        if (!it.visible) return;
        docScroll.cancelFlick();
        root._jumpTarget = it;
        root._jumpY = docScroll.contentY;
        Qt.callLater(root._alignJump);
    }
    function _sectionLabel(kind) {
        if (kind === "desc") return I18n.t("taskdoc.block.desc");
        if (kind === "check") return I18n.t("taskdoc.block.check").arg(root._trackerName);
        return I18n.t("taskdoc.comments.head");
    }
    // f and 1 2 3 on the document, wherever nothing typed takes them.
    Keys.onPressed: (e) => {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        if (e.key === Qt.Key_F && !(e.modifiers & Qt.ShiftModifier)) {
            root.toggleFull();
            e.accepted = true;
            return;
        }
        // e: the description into its editor; a: a new checklist item —
        // on a ticket whose tracker takes edits from here.
        if (e.key === Qt.Key_E && !(e.modifiers & Qt.ShiftModifier) && root._canEdit && descSection.visible) {
            e.accepted = root.startDescEdit();
            return;
        }
        if (e.key === Qt.Key_A && !(e.modifiers & Qt.ShiftModifier) && root._canEdit && checkSection.visible) {
            smartList.startAdd();
            e.accepted = true;
            return;
        }
        const n = e.key - Qt.Key_1;
        const kinds = root._sectionKinds;
        if (n >= 0 && n < kinds.length && kinds.length > 1) {
            root.jumpTo(kinds[n]);
            e.accepted = true;
        }
    }

    // The sheet: the page's own ground; over the board a hairline on its
    // left edge and a shadow falling onto the board.
    Rectangle {
        anchors.fill: parent
        color: Theme.bg
        Rectangle {
            visible: root.beside
            anchors.right: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Theme.px(48)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Theme.withAlpha(Theme.taskSheetShadow, 0) }
                GradientStop { position: 1; color: Theme.taskSheetShadow }
            }
        }
        Rectangle {
            visible: root.beside
            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
            width: 1
            color: Theme.border
        }
    }
    // Clicks stay in the sheet.
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: (w) => w.accepted = false }

    // The title scrolls with the document. Its address and navigation stay
    // above both columns, including while editing a long note.
    Item {
        id: sheetHeader
        width: root.width
        height: root._short ? Theme.px(46) : root._wideSheet ? Theme.px(74) : Theme.px(58)
        readonly property string backLabel: {
            if (root._previousCards.length) return I18n.t("taskdoc.back.previous");
            switch (AppController.currentView) {
            case "board": return I18n.t("taskdoc.back.board");
            case "list": return I18n.t("taskdoc.back.list");
            case "notes": return I18n.t("taskdoc.back.notes");
            case "today": return I18n.t("taskdoc.back.today");
            case "docs": return I18n.t("taskdoc.back.docs");
            case "day": case "week": case "month": return I18n.t("taskdoc.back.calendar");
            default: return I18n.t("taskdoc.back");
            }
        }
        readonly property string sourceAddress: String(root._ticket.url || root.task.externalUrl || "")
        readonly property string externalUrl: root._connection.noSource ? "" : sourceAddress
        readonly property bool shortcutsFit: navRow.width >= Theme.px(partOfT.visible ? 615 : 464)
        readonly property bool namedShortcuts: navRow.width >= Theme.px(partOfT.visible ? 1020 : 830)
        readonly property bool ticketDiscussion: commentsSection.visible && (!commentsSection.sameReview || commentDraft._shown)
        Rectangle { anchors.bottom: parent.bottom; x: navRow.x; width: navRow.width; height: 1; color: Theme.border }
        RowLayout {
            id: navRow
            objectName: "task-doc-head"
            x: sheetRow.x + root._padX
            width: Math.max(0, sheetRow.width - root._padX - (root._sideShown ? root._sideInset : root._padX))
            anchors.verticalCenter: parent.verticalCenter
            spacing: root._miniHeader ? Theme.spXs : root._sideShown ? Theme.spLg : Theme.spSm
            Rectangle {
                objectName: "task-doc-crumbs-root"
                implicitWidth: backLabelRow.implicitWidth + Theme.spSm
                implicitHeight: Theme.px(30)
                radius: Theme.radiusMd
                color: crumbCA.hovered ? Theme.panel2 : "transparent"
                border.width: crumbCA.keyboardFocused ? 1 : 0
                border.color: Theme.focusRing
                Row {
                    id: backLabelRow
                    anchors.centerIn: parent
                    spacing: Theme.spMd
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "arrow-left"
                        size: Theme.iconSize
                        color: crumbCA.hovered ? Theme.text : Theme.textMuted
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !root._shortHeader
                        textFormat: Text.PlainText
                        text: sheetHeader.backLabel
                        color: crumbCA.hovered ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                    }
                }
                ClickArea {
                    id: crumbCA
                    label: sheetHeader.backLabel
                    tip: root._previousCards.length ? label : label + "  Esc"
                    onActivated: if (!root.stepCard(-1)) root.close()
                    Keys.onBacktabPressed: (e) => { root._tabWithin(false); e.accepted = true; }
                }
            }
            Text {
                objectName: "task-doc-crumbs"
                visible: !root._shortHeader
                text: "/"
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            TicketSource {
                visible: root._isTicket && !root._miniHeader
                provider: root._provider
                size: Theme.iconSize
            }
            RowLayout {
                objectName: "task-doc-issue-type"
                readonly property string typeName: root._isTicket ? String(root._ticket.issueType || "") : ""
                visible: !!typeName && !/^(task|задача)$/i.test(typeName) && !root._shortHeader
                    && !(partOfT.visible && /^(sub[ -]?task|подзадача)$/i.test(typeName))
                Layout.minimumWidth: 0
                Layout.fillWidth: false
                Layout.maximumWidth: Math.min(implicitWidth, Theme.px(135), root._lineWidth * 0.18)
                spacing: Theme.spXs
                IssueTypeIcon {
                    size: Theme.iconSize
                    typeName: parent.typeName
                }
                Text {
                    text: parent.typeName
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
            }
            Text {
                // The name the card shows: the tracker key (A3-10, A1-29).
                id: crumbKey
                objectName: "task-doc-crumb-id"
                textFormat: Text.PlainText
                text: root._ticket.displayKey || root.task.externalKey || root.taskId
                Layout.minimumWidth: Math.min(implicitWidth, root._lineWidth * 0.21)
                Layout.maximumWidth: Math.max(Theme.px(65), root._lineWidth * 0.38)
                elide: Text.ElideMiddle
                color: crumbIdCA.hovered || crumbIdCA.keyboardFocused ? Theme.accent : Theme.text
                font.family: Theme.fontUi
                font.pixelSize: root._miniHeader ? Theme.fsXs : Theme.fsMd
                font.weight: Theme.fwHeading
                font.underline: crumbIdCA.hovered || crumbIdCA.keyboardFocused
                ClickArea {
                    id: crumbIdCA
                    objectName: "task-doc-crumb-id-copy"
                    label: I18n.t("taskcard.copyId")
                    tip: [root._ticket.issueType, parent.text, I18n.t("taskcard.copyId.tip")].filter(Boolean).join(" · ")
                    onActivated: AppController.copyTaskKey(parent.text)
                }
            }
            HeadButton {
                id: externalButton
                objectName: "task-doc-open-external"
                visible: root._isTicket && !!sheetHeader.externalUrl && !root._shortHeader
                iconOnly: true
                icon: "arrow-out"
                text: I18n.t("taskcard.openIn").arg(root._trackerName)
                onActivated: AppController.openTaskExternal(root.taskId)
            }
            // "· часть TEL-401300 Пересчёт при смене пакета": the issue
            // it is part of, opening here or in the tracker (#12). On a
            // narrow window too (acceptance 2026-10-30: under 1500 px,
            // a 1440 window included, it was hidden); the summary
            // elides first, the key stays.
            Text {
                id: partOfT
                objectName: "task-doc-part-of"
                readonly property var rel: root._exists ? relations.tracker : ({})
                readonly property var parentIssue: partOfT.rel.parent || partOfT.rel.epic || null
                Layout.fillWidth: true
                Layout.maximumWidth: implicitWidth
                Layout.minimumWidth: Math.min(implicitWidth, partOfKeyM.advanceWidth, root._lineWidth * (root._miniHeader ? 0.22 : 0.42))
                visible: !!partOfT.parentIssue
                text: partOfT.parentIssue
                      ? (root._miniHeader ? "↳ " : "·  " + I18n.t("relations.partOf.inline") + " ")
                    + partOfT.parentIssue.key + " " + partOfT.parentIssue.summary : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: partOfCA.hovered || partOfCA.keyboardFocused ? Theme.text : Theme.textMuted
                font.underline: partOfCA.hovered || partOfCA.keyboardFocused
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                ClickArea {
                    id: partOfCA
                    label: partOfT.text
                    tip: label
                    onActivated: relations.openIssue(partOfT.parentIssue)
                }
                TextMetrics {
                    id: partOfKeyM
                    font: partOfT.font
                    text: partOfT.parentIssue ? "·  " + I18n.t("relations.partOf.inline") + " " + partOfT.parentIssue.key + " …" : ""
                }
            }
            Item { Layout.fillWidth: true }
            // Saved, or saving while the typing settles: quiet.
            Text {
                id: saveState
                objectName: "task-doc-saved"
                // Success is feedback for an edit. On first open there
                // is no local save or remote publication to announce.
                property string editingId: ""
                visible: noTitle || writing || failed || draft || publishing ||
                    (recentSave.running && editingId === root.taskId)
                onWritingChanged: {
                    if (writing) editingId = root.taskId;
                    else if (editingId && editingId === root.taskId && root.opened) recentSave.restart();
                }
                Timer { id: recentSave; interval: 2700 }
                Layout.minimumWidth: 0
                Layout.maximumWidth: Math.max(0, root._lineWidth * (root._miniHeader ? 0.40 : 0.3))
                elide: Text.ElideRight
                QQC.ToolTip.visible: truncated && saveHover.hovered
                QQC.ToolTip.text: text
                HoverHandler { id: saveHover }
                readonly property bool noTitle: root._cleanTitle(titleField.text).length === 0
                readonly property bool writing: root._dirtyTitle || body.dirty || personalNotes.dirty || root._titleDraftDirty || root._descDirty
                readonly property bool failed: writing && !saveTimer.running && !trackerDraftTimer.running
                readonly property bool draft: root._titleEdited || root._hasDescDraft
                readonly property bool publishing: Object.keys(root._pending).length > 0
                textFormat: Text.PlainText
                text: noTitle ? I18n.t("taskdoc.needsTitle")
                    : failed ? I18n.t("taskdoc.unsaved")
                    : writing ? I18n.t("taskdoc.saving")
                    : !root._isTicket ? I18n.t("taskdoc.saved")
                    : publishing ? I18n.t("taskdoc.edit.sendingShort")
                    : draft ? I18n.t("taskdoc.fieldDraft") : I18n.t("taskdoc.savedLocal")
                color: noTitle || failed ? Theme.warning : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            // Stable positions, even as the last edit is saved. The footer
            // already jumps to outstanding steps.
            HeadButton {
                objectName: "task-doc-jump-top"
                visible: sheetHeader.shortcutsFit && docScroll.contentY > titleField.height + Theme.sp3xl
                icon: "arrow-up"
                iconOnly: true
                text: I18n.t("work.jumpTop")
                onActivated: { root.focusDocument(); root._scrollTo(0); root._visit("top"); }
            }
            HeadButton {
                objectName: "task-doc-jump-note"
                visible: sheetHeader.shortcutsFit
                icon: "notebook"
                iconOnly: !sheetHeader.namedShortcuts
                text: I18n.t("work.jumpNote")
                tip: I18n.t("work.jumpNoteTip")
                onActivated: root._jumpNotes()
            }
            HeadButton {
                id: jumpDiscussion
                objectName: "task-doc-jump-comment"
                visible: sheetHeader.shortcutsFit && sheetHeader.ticketDiscussion
                readonly property bool pending: !!commentDraft._stored || commentDraft._dirty
                icon: pending ? "pen" : "message"
                iconOnly: !sheetHeader.namedShortcuts
                text: I18n.t(pending ? "work.jumpDraft" : "work.jumpReply")
                tip: I18n.t(pending ? "work.comment" : "work.jumpReplyTip")
                onActivated: root._jumpComment(pending)
            }
            HeadButton {
                id: historyButton
                objectName: "task-doc-show-history"
                visible: root._sideShown && root._historyRows.length > 0
                iconOnly: true
                icon: "clock"
                text: I18n.t("taskdoc.history")
                onActivated: {
                    root.toggleBlock("history");
                    if (historyBlock.open) Qt.callLater(() => sideScroll.keepInView(historyBlock));
                }
            }
            HeadButton {
                id: taskActions
                objectName: "task-doc-actions"
                iconOnly: true
                icon: "more"
                text: I18n.t("taskdoc.actions")
                onActivated: actionsOptions.showAt(taskActions)
            }
            // "⤢ На весь экран f", over the whole area "⤡ Панелью f".
            // Not on a narrow window: the sheet is the area there.
            HeadButton {
                objectName: "task-doc-full"
                visible: !root._narrowWindow || root.full
                iconOnly: true
                icon: root.full ? "collapse" : "expand"
                text: root.full ? I18n.t("taskdoc.toPanel") : I18n.t("taskdoc.expand")
                keyText: "f"
                tip: root.full ? I18n.t("taskdoc.panel") : I18n.t("taskdoc.full")
                onActivated: root.toggleFull()
            }
            // In every layout: a bare "Esc" hint left nothing to click.
            HeadButton {
                objectName: "task-doc-close"
                icon: "close"
                iconOnly: true
                text: I18n.t("taskdoc.closePanel")
                keyText: "Esc"
                onActivated: root.close()
            }
        }
    }

    RowLayout {
        id: sheetRow
        x: Math.round((root.width - width) / 2)
        y: sheetHeader.height
        width: root._docW + (root._sideShown ? root._sideW + root._spreadGap : 0)
        height: Math.max(0, root.height - y)
        spacing: 0

        // ── the text column ──
        ColumnLayout {
            id: docCol
            objectName: "task-doc-text"
            Layout.minimumWidth: 0
            Layout.preferredWidth: root._docW
            Layout.maximumWidth: root._docW
            Layout.fillHeight: true
            spacing: 0

            WorkChanges {
                objectName: "task-doc-updates"
                Layout.fillWidth: true
                Layout.leftMargin: root._padX
                Layout.rightMargin: root._padX
                Layout.topMargin: Theme.spXs
                updates: root._updates
                onFollow: change => root.followChange(change)
            }
            // A pull changed the text while you were in it: said quietly.
            Text {
                objectName: "task-doc-changed"
                Layout.fillWidth: true
                Layout.leftMargin: root._padX
                Layout.rightMargin: root._padX
                Layout.bottomMargin: Theme.spMd
                visible: root._recoveredNote.length > 0
                textFormat: Text.PlainText
                text: I18n.t("taskdoc.changedUnder").arg(root._recoveredNote)
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.WordWrap
            }

            ColumnLayout {
                objectName: "task-doc-conflict"
                Layout.fillWidth: true
                Layout.leftMargin: root._padX
                Layout.rightMargin: root._padX
                Layout.bottomMargin: Theme.spMd
                visible: root._hasConflict
                spacing: Theme.spXs
                Text {
                    Layout.fillWidth: true
                    text: I18n.t("ticket.conflict.head")
                    textFormat: Text.PlainText
                    color: Theme.warning
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.weight: Theme.fwTitle
                    wrapMode: Text.WordWrap
                }
                Repeater {
                    model: root._conflictRows
                    delegate: Text {
                        required property var modelData
                        Layout.fillWidth: true
                        text: modelData.label + ": " + modelData.value
                        textFormat: Text.PlainText
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        wrapMode: Text.WordWrap
                        maximumLineCount: 4
                        elide: Text.ElideRight
                    }
                }
                RowLayout {
                    spacing: Theme.spSm
                    PillButton {
                        id: conflictUseTracker
                        objectName: "task-doc-conflict-use-tracker"
                        text: I18n.t("ticket.conflict.useTracker")
                        onClicked: root.resolveConflict(true)
                    }
                    PillButton {
                        id: conflictKeepMine
                        objectName: "task-doc-conflict-keep-mine"
                        text: I18n.t("ticket.conflict.keepMine")
                        onClicked: root.resolveConflict(false)
                    }
                }
            }

            // Everything below scrolls as one: the title, the chips, the
            // description, the checklist, my notes and the comments.
            // Nothing inside scrolls on its own.
            Item {
                id: scrollHost
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Flickable {
                    id: docScroll
                    objectName: "task-doc-scroll"
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: docContent.y + docContent.implicitHeight + root._tailRoom
                    onContentHeightChanged: if (root._caretPending) Qt.callLater(root._placeCaret)
                    onHeightChanged: if (root._caretPending) Qt.callLater(root._placeCaret)
                    onMovementStarted: {
                        root._caretPending = false;
                        root._jumpTarget = null;
                    }
                    onMovementEnded: root._visit("")
                    onContentYChanged: {
                        if (docScroll.moving) root._visit("");
                        if (!root._jumpTarget) return;
                        // A shorter document can clamp contentY before the
                        // new section positions arrive. Keep that jump.
                        const limit = Math.max(0, contentHeight - height);
                        if (Math.abs(contentY - Math.min(root._jumpY, limit)) > 1)
                            root._jumpTarget = null;
                    }
                    boundsBehavior: Flickable.StopAtBounds
                    // Whole pixels: a wheel step left the column between two, and
                    // its text drawn there read stepped (owner review 2026-10-23).
                    pixelAligned: true
                    clip: true
                    QQC.ScrollBar.vertical: ThinScrollBar {}

                    ColumnLayout {
                        id: docContent
                        objectName: "task-doc-content"
                        x: root._padX
                        y: root._contentTopPad
                        width: docScroll.width - 2 * root._padX
                        spacing: 0

                        QQC.TextArea {
                            id: titleField
                            Keys.onPressed: (event) => { DesktopKeys.atEdge(titleField, event); }
                            QQC.ContextMenu.menu: TextEditMenu { editor: titleField }
                            objectName: "task-doc-title"
                            Layout.fillWidth: true
                            Layout.bottomMargin: Theme.spLg + Theme.spXs
                            wrapMode: TextEdit.Wrap
                            textFormat: TextEdit.PlainText
                            selectByMouse: true
                            color: Theme.text
                            font.family: Theme.fontDisplay
                            // The sheet's 30 px heading, a step or two down
                            // for a title of more than three lines (F3-EYES-10).
                            font.pixelSize: Theme.typeStep(7 - root._titleStepsDown)
                            font.weight: Theme.fwHeading
                            padding: 0
                            // Basic binds its own side padding; the title shares
                            // the chips' left edge (R3-037).
                            leftPadding: 0
                            rightPadding: 0
                            background: Item {}
                            placeholderText: I18n.t("taskdoc.titlePh")
                            placeholderTextColor: Theme.textDim
                            // Leaving the editor only keeps a draft. Publishing
                            // requires a separate confirmation for this issue.
                            readOnly: !!root._pending.title
                            onTextChanged: if (!root._loading) {
                                if (root._canEdit) {
                                    if (!root._titleEdited) root._titleOrigin = root._draftOrigin("title");
                                    root._titleEdited = true;
                                    root._titleDraftDirty = true;
                                    trackerDraftTimer.restart();
                                }
                                else { root._dirtyTitle = true; saveTimer.restart(); }
                            }
                            // Left empty, the stored title comes back into view
                            // rather than silently on the next open (IDIOT-DOC-15).
                            onActiveFocusChanged: {
                                if (activeFocus) return;
                                if (root._titleEdited) { root._stashTrackerDrafts(); return; }
                                if (root.opened && root._exists && root._cleanTitle(titleField.text).length === 0) {
                                    root._loading = true; titleField.text = root.task.title; root._loading = false;
                                    root._dirtyTitle = false;
                                }
                            }
                            Keys.onReturnPressed: (e) => { if (root._titleEdited) root.commitTitle(); else root._entry.focusEditor(); e.accepted = true; }
                            Keys.onEnterPressed: (e) => { if (root._titleEdited) root.commitTitle(); else root._entry.focusEditor(); e.accepted = true; }
                            // Tab moves on, as in any form; it typed a tab into
                            // the title (IDIOT-DOC-13).
                            Keys.onTabPressed: (e) => { root._tabWithin(true); e.accepted = true; }
                            Keys.onBacktabPressed: (e) => { root._tabWithin(false); e.accepted = true; }
                            // An edit for the tracker: the first Esc takes it
                            // back, the next closes as before.
                            Keys.onEscapePressed: {
                                if (root._titleEdited) { root.revertTitle(); root.focusDocument(); }
                                else root.close();
                            }
                            Keys.onDownPressed: (e) => {
                                if (titleField.text.indexOf("\n", titleField.cursorPosition) < 0
                                    && titleField.positionAt(titleField.cursorRectangle.x, titleField.cursorRectangle.y + titleField.cursorRectangle.height + 4) >= titleField.length) {
                                    root._entry.focusEditor();
                                    e.accepted = true;
                                } else e.accepted = false;
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            visible: root._titleEdited && root._canEdit
                            spacing: Theme.spSm
                            Layout.bottomMargin: Theme.spMd
                            PillButton {
                                objectName: "task-doc-title-send"
                                small: true
                                text: I18n.t("taskdoc.edit.review")
                                enabled: root._cleanTitle(titleField.text).length > 0
                                onClicked: root.commitTitle()
                            }
                            PillButton {
                                small: true
                                text: I18n.t("taskdoc.edit.cancel")
                                onClicked: root.revertTitle()
                            }
                        }

                        // Статус · Приоритет · Срок · … · + свойство
                        Flow {
                            id: chips
                            objectName: "task-doc-chips"
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            PropertyChip {
                                id: statusChip
                                objectName: "task-doc-status"
                                tone: Style.fills ? Theme.accent : "transparent"
                                key: root._key(I18n.t(root._isTicket ? "ticket.myColumn" : "taskdoc.prop.status"))
                                hint: IntegrationActivity.columnHint(root._ticket, root._connection)
                                value: root._statusName(root.task.status || "")
                                ring: AppController.statusCategory(root.task.status || "")
                                onClicked: {
                                    const locked = IntegrationActivity.columnLock(root._ticket);
                                    if (locked) AppController.showToast(locked);
                                    else statusOptions.showAt(statusChip);
                                }
                            }
                            PropertyChip {
                                id: priorityChip
                                objectName: "task-doc-priority"
                                visible: root._visible("priority")
                                key: root._key(root._isTicket ? I18n.t("taskmenu.myPriority") : I18n.t("taskdoc.prop.priority"))
                                value: root.task.priority || ""
                                // Colour only where it asks for action: P0.
                                valueColor: String(root.task.priority || "") === "P0" ? Theme.danger : Theme.text
                                onClicked: priorityOptions.showAt(priorityChip)
                            }
                            DateChip {
                                objectName: "task-doc-scheduled"
                                icon: "calendar"
                                field: "scheduled"
                                visible: root._visible("scheduled")
                                key: root._key(I18n.t("capture.when"))
                                value: root._when(root.task.scheduledAt, root.task.scheduledHasTime, root.task.blockMinutes || 0)
                            }
                            DateChip {
                                objectName: "task-doc-due"
                                icon: "flag"
                                field: "due"
                                visible: root._visible("due")
                                key: root._key(I18n.t(root._isTicket ? "taskdoc.myDue" : "capture.due"))
                                value: root._when(root.task.dueAt, root.task.dueHasTime, 0)
                                    // A deadline before the plan: a grey note, not an error.
                                    + (root._valid(root.task.dueAt) && root._valid(root.task.scheduledAt)
                                       && root.task.dueAt < root.task.scheduledAt ? " · " + I18n.t("taskdoc.dueBeforePlan") : "")
                                valueColor: !root._valid(root.task.dueAt) || root._done ? Theme.text
                                          : root._dayDiff(root.task.dueAt) < 0 ? Theme.danger
                                          : root._dayDiff(root.task.dueAt) === 0 ? Theme.warning : Theme.text
                            }
                            // The ticket's own due date and assignee, written
                            // to the tracker (owner item 16): only while it
                            // takes edits from here. "Мой срок" stays mine.
                            PropertyChip {
                                id: trackerDueChip
                                objectName: "task-doc-tracker-due"
                                visible: root._canEdit
                                key: root._key(I18n.t("taskdoc.edit.due")) + " " + root._trackerName
                                value: (root._valid(root._tv.trackerDueAt) ? root._when(root._tv.trackerDueAt, false, 0) : "—")
                                       + (root._pending.due ? " · " + I18n.t("taskdoc.edit.sendingShort") : "")
                                onClicked: {
                                    if (!root._pickerReady(root._openSerial, "due")) return;
                                    dueLoader.active = true;
                                    root.trackerDuePicker?.openAt(root._valid(root._tv.trackerDueAt) ? root._tv.trackerDueAt : null, trackerDueChip);
                                }
                                Loader {
                                    id: dueLoader
                                    active: false
                                    visible: false
                                    sourceComponent: DatePickerPopup {
                                        id: duePicker
                                        objectName: "task-doc-tracker-due-picker"
                                        parent: trackerDueChip
                                        clearable: true
                                        y: trackerDueChip.height + Theme.spXs
                                        property int serial: -1
                                        property string previewKey: ""
                                        onAboutToShow: {
                                            serial = root._openSerial;
                                            previewKey = String(AppController.trackerEditPreview(root.taskId, "due").key || "");
                                        }
                                        function choose(iso: string) {
                                            if (!visible || !root._pickerReady(serial, "due")) return;
                                            if (!previewKey || previewKey !== AppController.trackerEditPreview(root.taskId, "due").key) {
                                                root._editChanged();
                                                return;
                                            }
                                            root.editTrackerDue(iso);
                                        }
                                        onPicked: d => duePicker.choose(Qt.formatDate(d, "yyyy-MM-dd"))
                                        onCleared: duePicker.choose("")
                                        onClosed: {
                                            previewKey = "";
                                            if (trackerDueChip.visible && root._pickerReady(serial, "due")) trackerDueChip.focusChip();
                                        }
                                    }
                                }
                            }
                            PropertyChip {
                                id: assigneeChip
                                objectName: "task-doc-tracker-assignee"
                                visible: root._canEdit
                                key: root._key(I18n.t("taskdoc.edit.assignee"))
                                value: (String(root.task.assignee || "").length > 0 ? String(root.task.assignee) : "—")
                                       + (root._pending.assignee ? " · " + I18n.t("taskdoc.edit.sendingShort") : "")
                                onClicked: {
                                    if (!root._pickerReady(root._openSerial, "assignee")) return;
                                    assigneeLoader.active = true;
                                    root.assigneePicker?.openAt(assigneeChip);
                                }
                                Loader {
                                    id: assigneeLoader
                                    active: false
                                    visible: false
                                    sourceComponent: TrackerAssigneePicker {
                                        id: assigneePopup
                                        parent: assigneeChip
                                        api: root.trackerApi
                                        taskId: root.taskId
                                        current: String(root.task.assignee || "")
                                        property int serial: -1
                                        onAboutToShow: serial = root._openSerial
                                        onPicked: who => {
                                            if (root._pickerReady(serial, "assignee") && assigneePopup.valid())
                                                root.editTrackerAssignee(who);
                                        }
                                        onClosed: {
                                            if (assigneeChip.visible && root._pickerReady(serial, "assignee")) assigneeChip.focusChip();
                                        }
                                    }
                                }
                            }
                            TextChip {
                                objectName: "task-doc-labels"
                                visible: root._visible("labels")
                                key: root._key(I18n.t("taskdoc.prop.labels"))
                                value: (root.task.labels || []).map(l => l.id).join(" · ")
                                onCommitted: (text) => {
                                    const ids = String(text).split(/[\s,·]+/).map(w => w.replace(/^#/, "")).filter(w => w.length > 0);
                                    const prev = root.task.labels || [];
                                    root._setField("labels", ids.map(id => {
                                        const was = prev.find(l => l.id === id);
                                        return { id: id, color: was ? was.color : "" };
                                    }));
                                }
                            }
                            // My tags (APP-239): mine on any card, never the tracker's.
                            PropertyChip {
                                id: tagsChip
                                objectName: "task-doc-tags"
                                visible: root._visible("tags")
                                key: root._key(I18n.t("local.tags.key"))
                                value: root._localTags.map(l => "#" + l.id).join(" ")
                                onClicked: root.openTags(false)
                            }
                            PropertyChip {
                                id: recurChip
                                objectName: "task-doc-recurrence"
                                visible: root._visible("recurrence")
                                key: root._key(I18n.t("taskdoc.prop.repeat"))
                                value: root._recurLabel(root.task.recurrence)
                                onClicked: recurOptions.showAt(recurChip)
                            }
                            DesktopField {
                                id: recurField
                                objectName: "task-doc-recur-custom"
                                visible: root._recurEditing
                                width: Theme.px(280)
                                height: Theme.chipH
                                leftPadding: Theme.spMd
                                rightPadding: Theme.spMd
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                color: Theme.text
                                placeholderText: I18n.t("recur.custom.ph")
                                placeholderTextColor: Theme.textDim
                                background: Rectangle {
                                    radius: Theme.radiusMd
                                    color: Theme.panel2
                                    border.color: root._recurBad ? Theme.danger : Theme.focusRing
                                    border.width: 1
                                }
                                onTextChanged: root._recurBad = false
                                onAccepted: root.applyCustomRecur(recurField.text)
                                onActiveFocusChanged: if (!activeFocus && root._recurEditing) root.cancelCustomRecur()
                                Keys.onEscapePressed: (e) => { root.cancelCustomRecur(); root.focusDocument(); e.accepted = true; }
                                Keys.onReturnPressed: (e) => { recurField.accepted(); e.accepted = true; }
                                Keys.onEnterPressed: (e) => { recurField.accepted(); e.accepted = true; }
                                // What Enter and Esc do, and what was not read.
                                QQC.ToolTip.visible: recurField.visible && recurField.activeFocus
                                QQC.ToolTip.text: root._recurBad ? I18n.t("recur.custom.err") : I18n.t("recur.custom.hint")
                            }
                            // "Оценка 3д / 4д" (item 19); over the estimate in
                            // the warning colour with "+4ч". Empty, it waits in
                            // "+ свойство" like any empty property; E opens it here.
                            PropertyChip {
                                id: estChip
                                objectName: "task-doc-estimate"
                                visible: root._visible("estimate")
                                key: root._effort.shown ? root._key(I18n.t("capture.estimate")) : ""
                                value: root._effort.shown ? root._effort.text : root._key(I18n.t("capture.estimate"))
                                valueColor: root._effort.over ? Theme.warning : root._effort.shown ? Theme.text : Theme.textMuted
                                onClicked: root.openEstimate()
                                Loader {
                                    id: estimateLoader
                                    active: false
                                    visible: false
                                    sourceComponent: EstimatePopup {
                                        parent: estChip
                                        y: estChip.height + Theme.spXs
                                        taskId: root.taskId
                                        provider: root._estProvider
                                        providerName: root._badge.name || root._estProvider
                                        property int serial: -1
                                        onAboutToShow: serial = root._openSerial
                                        onFinished: byKey => {
                                            if (!root._sameCard(serial)) return;
                                            root._removeEmptyEstimate();
                                            if (byKey && estChip.visible) estChip.focusChip();
                                            else if (byKey) root.focusDocument();
                                        }
                                    }
                                }
                            }
                            // Story points, when the tracker has them: a number apart
                            // from time, never added to it.
                            PropertyChip {
                                objectName: "task-doc-points"
                                visible: root._hasPoints
                                outlined: true
                                value: I18n.t("estimate.points").arg(root._trackerEst.points)
                                valueColor: Theme.textMuted
                                onClicked: root.openEstimate()
                            }
                            TextChip {
                                id: remindChip
                                objectName: "task-doc-remind"
                                visible: root._visible("remind")
                                key: root._key(I18n.t(root.task.reminder ? "today.reminder" : "taskdoc.prop.remind"))
                                icon: root.task.reminder ? "bell" : ""
                                value: root._remindLabel() || (root.task.reminder ? I18n.t("today.someday") : "")
                                externalEditor: !!root.task.reminder && typeof root.hostWindow?.openScheduleFor === "function"
                                onOpenRequested: {
                                    if (!root.opened || root._profileId !== AppController.activeProfileId) return;
                                    remindChip.focusChip();
                                    root.hostWindow.openScheduleFor([root.taskId], "scheduled", remindChip);
                                }
                                QQC.ToolTip.visible: remindChip._editing
                                QQC.ToolTip.text: I18n.t("taskdoc.remind.ph")
                                // Left as it was shown: nothing to read again (a shown
                                // "15:00" read again after 15:00 would be tomorrow's).
                                onCommitted: (text) => { if (String(text) !== remindChip.value) AppController.setTaskReminder(root.taskId, text); }
                            }
                            PropertyChip {
                                objectName: "task-doc-first-step"
                                visible: root._exists && !checklist._shown && !root._done && !root._unfinished
                                add: true
                                value: I18n.t("work.step")
                                hint: I18n.t("local.checklist.add")
                                onClicked: root.startPlan()
                            }
                            PropertyChip {
                                objectName: "task-doc-dependencies"
                                visible: !!root._dependencies.waits || !!root._dependencies.blocks
                                icon: "link"
                                value: Planning.label(root._dependencies)
                                hint: Planning.description(root._dependencies)
                                valueColor: root._dependencies.waits ? Theme.warning : Theme.text
                                onClicked: root.showDependencies()
                            }
                            PropertyChip {
                                id: addChip
                                objectName: "task-doc-add"
                                add: true
                                value: I18n.t("taskdoc.addProp")
                                onClicked: addOptions.showAt(addChip)
                            }
                        }

                        // Keep the entry outside the collapsed metadata at laptop widths.
                        ColumnLayout {
                            id: reviewNarrow
                            visible: !root._sideShown && (threadsPanel.liveReview || relations.reviews.length > 0)
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg
                        }
                        Flow {
                            id: metaLine
                            objectName: "task-doc-meta-line"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg + Theme.spXs
                            visible: !root._sideShown
                            spacing: Theme.spLg
                            Row {
                                objectName: "task-doc-meta-pr"
                                visible: !threadsPanel.liveReview && root._prNumber > 0
                                spacing: Theme.spXs
                                Text {
                                    textFormat: Text.PlainText
                                    text: root._prWord
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: String(root._ci.ref || "").length > 0 ? root._ci.ref : "#" + root._prNumber
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.underline: true
                                    ClickArea {
                                        enabled: String(root.task.prUrl || "").length > 0
                                        label: parent.text
                                        onActivated: AppController.openExternalLink(String(root.task.prUrl || ""))
                                    }
                                }
                                CiMark { visible: root._ciState.length > 0; anchors.verticalCenter: parent.verticalCenter }
                                Text {
                                    visible: root._ciState.length > 0
                                    textFormat: Text.PlainText
                                    text: root._ciShort
                                    color: root._ciState === "failed" ? Theme.danger : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                            }
                            Row {
                                objectName: "task-doc-meta-threads"
                                visible: !threadsPanel.liveReview && threadsPanel.onMeCount > 0
                                spacing: Theme.spXs
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.px(7); height: width; radius: width / 2
                                    color: Theme.warning
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.count(threadsPanel.onMeCount, "taskdoc.meta.onMe")
                                    color: Theme.warning
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                            }
                            Text {
                                id: compactTimer
                                objectName: "task-doc-meta-time"
                                readonly property string action: I18n.t(root.task.isTiming ? "taskdoc.pauseTimer" : "taskcard.startTimer")
                                readonly property string shortcut: root._keyOf("task.timer")
                                width: Math.min(metaLine.width, implicitWidth)
                                text: [action, root.task.isTiming || timeBox.totalMin > 0 ? timeBox.clock : "",
                                    Style.keyHints && metaLine.width >= Theme.px(245) ? shortcut : ""].filter(Boolean).join("  ")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: compactTimerAction.hovered || compactTimerAction.keyboardFocused ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                ClickArea {
                                    id: compactTimerAction
                                    label: compactTimer.action
                                    tip: [label, timeBox.clock, compactTimer.shortcut].filter(Boolean).join("  ")
                                    onActivated: TaskTimer.request(root.Window.window, root.taskId, true)
                                }
                            }
                            Text {
                                objectName: "task-doc-cycle-time"
                                visible: root._cycleLabel.length > 0
                                textFormat: Text.PlainText
                                text: I18n.t("taskdoc.cycleTime").arg(root._cycleLabel)
                                color: Theme.textDim
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                objectName: "task-doc-postmortem"
                                visible: AppController.devTools.errorMemory !== false && root._exists && root.metaOpen
                                textFormat: Text.PlainText
                                text: I18n.t("taskdoc.postMortem")
                                color: pmCA.hovered ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.underline: pmCA.hovered
                                ClickArea {
                                    id: pmCA
                                    label: I18n.t("taskdoc.postMortem")
                                    activeFocusOnTab: false
                                    onActivated: {
                                        root.flush();
                                        AppController.savePostMortemNote(root.taskId, "", "", "");
                                    }
                                }
                            }
                            Text {
                                objectName: "task-doc-meta-more"
                                textFormat: Text.PlainText
                                text: I18n.t(threadsPanel.liveReview ? "review.details" : "taskdoc.meta.more") + (root.metaOpen ? " ▴" : " ▾")
                                color: metaCA.hovered || metaCA.keyboardFocused ? Theme.text : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                ClickArea {
                                    id: metaCA
                                    objectName: "task-doc-meta-more-area"
                                    label: I18n.t("taskdoc.meta.more")
                                    showTip: false
                                    checkable: true
                                    checked: root.metaOpen
                                    onActivated: root.toggleMeta()
                                }
                            }
                        }
                        // Opened from the line: what the properties column holds.
                        ColumnLayout {
                            id: inlineMeta
                            objectName: "task-doc-meta-inline"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg
                            visible: !root._sideShown && root.metaOpen
                            spacing: 0
                        }
                        WaitingQuestion {
                            id: waitingQuestion
                            offerWhenEmpty: false
                            taskId: root._exists && root.opened ? root.taskId : ""
                            profileId: root._profileId
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spSm
                        }
                        // Priority 2 (OFF by default): Context Breadcrumb banner.
                        Rectangle {
                            objectName: "task-doc-breadcrumb-banner"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spMd
                            visible: AppController.devTools.contextBreadcrumb === true && !!(root._breadcrumb && root._breadcrumb.note)
                            implicitHeight: bcRow.implicitHeight + Theme.spMd
                            radius: Theme.radiusSm
                            color: Theme.withAlpha(Theme.accent, 0.10)
                            border.color: Theme.withAlpha(Theme.accent, 0.35)
                            border.width: 1
                            RowLayout {
                                id: bcRow
                                anchors.fill: parent
                                anchors.margins: Theme.spSm
                                spacing: Theme.spSm
                                Text {
                                    textFormat: Text.PlainText
                                    text: I18n.t("breadcrumb.banner.prefix")
                                    color: Theme.accent
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    font.weight: Theme.fwTitle
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    text: String((root._breadcrumb && root._breadcrumb.note) || "")
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                }
                            }
                        }
                        // Priority 2 (OFF by default): Branch TODO/FIXME scanner results.
                        ColumnLayout {
                            objectName: "task-doc-branch-todos-list"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spSm
                            visible: AppController.devTools.branchTodoScan === true
                            spacing: Theme.sp2xs
                            PillButton {
                                objectName: "task-doc-scan-todos"
                                small: true
                                text: I18n.t("branchTodos.scan")
                                onClicked: AppController.scanBranchTodos(root.taskId)
                            }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: root._branchTodoStatus
                                visible: !!text
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                color: root._branchTodoError ? Theme.warning : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                ClickArea {
                                    enabled: !!root._branchTodoStatus
                                    label: parent.text
                                    tip: root._branchTodoStatus
                                    onActivated: {
                                        AppController.copyToClipboard(root._branchTodoStatus);
                                        AppController.showToast(I18n.t("settings.theme.copied"));
                                    }
                                }
                            }
                            ListView {
                                id: todoList
                                model: root._branchTodos
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.min(contentHeight, Theme.px(235))
                                visible: count > 0
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                QQC.ScrollBar.vertical: QQC.ScrollBar {}
                                delegate: RowLayout {
                                    id: todoRow
                                    required property var modelData
                                    width: todoList.width - Theme.spMd
                                    spacing: Theme.spSm
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        elide: Text.ElideMiddle
                                        text: todoRow.modelData.item
                                        ClickArea { label: parent.text; tip: parent.text }
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsXs
                                    }
                                    PillButton {
                                        small: true
                                        text: I18n.t("branchTodos.addChecklist")
                                        onClicked: AppController.addBranchTodo(root.taskId, todoRow.modelData.token, todoRow.modelData.item)
                                    }
                                }
                            }
                        }

                        // Mine over the tracker's (APP-238): what the tracker
                        // says, said quietly, and "changed in the tracker" when
                        // it moved since I set mine — never overwriting mine.
                        RowLayout {
                            objectName: "task-doc-tracker-values"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg
                            visible: root._mine
                            spacing: Theme.spMd
                            Text {
                                objectName: "task-doc-tracker-values-text"
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                textFormat: Text.PlainText
                                text: {
                                    const tv = root._tv;
                                    const bits = [];
                                    if (String(tv.myPriority || "").length > 0) bits.push(String(tv.trackerPriority || "—"));
                                    if (root._valid(tv.myDueAt))
                                        bits.push(root._valid(tv.trackerDueAt) ? I18n.t("local.tracker.due").arg(root._when(tv.trackerDueAt, tv.trackerDueHasTime, 0))
                                                                               : I18n.t("local.tracker.noDue"));
                                    return I18n.t("local.tracker.says").arg(root._badge.name || root._ticket.provider || "").arg(bits.join(", "))
                                        + (tv.priorityChanged || tv.dueChanged ? " · " + I18n.t("local.trackerChanged") : "");
                                }
                                color: root._tv.priorityChanged || root._tv.dueChanged ? Theme.warning : Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                objectName: "task-doc-keep-mine"
                                visible: !!(root._tv.priorityChanged || root._tv.dueChanged)
                                textFormat: Text.PlainText
                                text: I18n.t("local.tracker.keepMine")
                                color: keepCA.hovered ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                ClickArea { id: keepCA; label: parent.text; onActivated: AppController.acknowledgeTrackerChange(root.taskId) }
                            }
                            Text {
                                objectName: "task-doc-reset-tracker"
                                textFormat: Text.PlainText
                                text: I18n.t("local.tracker.reset")
                                color: resetCA.hovered ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                ClickArea { id: resetCA; label: parent.text; onActivated: AppController.resetToTracker(root.taskId, "") }
                            }
                        }

                        Loader {
                            id: tagsLoader
                            active: false
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg
                            visible: root._tagsEditing
                            sourceComponent: TaskLocalTags {
                                taskId: root.taskId
                                rev: root._rev
                                tags: root._localTags
                                onRevealRequested: item => root.revealInput(item)
                                onDone: {
                                    root._tagsEditing = false;
                                    if (tagsChip.visible) {
                                        tagsChip.focusChip();
                                        root.revealInput(tagsChip);
                                    } else root.focusDocument();
                                }
                            }
                        }

                        Text {
                            objectName: "task-doc-account"
                            parent: root._connection.active ? trackerFields : docContent
                            Layout.fillWidth: true
                            visible: root._isTicket && !!root._connection.label && !root._connection.missing
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            color: accountClick.hovered ? Theme.text : Theme.textMuted
                            font.underline: true
                            text: root._connection.active ? String(root._connection.label || "")
                                : I18n.t("trackerAccount.inactive").arg(String(root._connection.label || ""))
                            ClickArea {
                                id: accountClick
                                label: parent.text
                                onActivated: AppController.trackerSettingsRequested(root._provider, "int-connection-" + root._provider)
                            }
                        }

                        // Separate the tracker's own status and description from
                        // the local column and personal notes, at every width.
                        GridLayout {
                            id: trackerHead
                            objectName: "task-doc-tracker-readonly"
                            Layout.fillWidth: true
                            Layout.topMargin: root._short ? Theme.spXl : Theme.sp2xl
                            Layout.bottomMargin: Theme.spMd
                            visible: root._isTicket
                            columns: root._lineWidth < Theme.px(root._canEdit ? 715 : 525) ? 1 : 2
                            columnSpacing: Theme.sp2xl
                            rowSpacing: Theme.spSm
                            // The keyboard back onto the line (after the editor).
                            function focusHead() {
                                if (editCA.visible && editLink.visible) editCA.forceActiveFocus(Qt.TabFocusReason);
                                else root.focusDocument();
                            }
                            RowLayout {
                                Layout.minimumWidth: 0
                                Layout.fillWidth: true
                                spacing: Theme.spLg
                                Text {
                                    objectName: "task-doc-source"
                                    textFormat: Text.PlainText
                                    text: root._trackerText || root.descEditing || root._hasDescDraft
                                        ? I18n.t("taskdoc.trackerHeading").arg(root._trackerName) : root._trackerName
                                    Layout.minimumWidth: 0
                                    wrapMode: Text.Wrap
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsLg
                                    font.weight: Theme.fwHeading
                                    Accessible.role: Accessible.Heading
                                    Accessible.name: text
                                }
                                Rectangle {
                                    visible: !!root._ticket.remoteStatus
                                    implicitWidth: 1
                                    implicitHeight: Theme.fsLg
                                    color: Theme.borderStrong
                                }
                                Text {
                                    objectName: "task-doc-remote-status"
                                    visible: !!root._ticket.remoteStatus
                                    textFormat: Text.PlainText
                                    text: String(root._ticket.remoteStatus || "")
                                    Layout.minimumWidth: 0
                                    wrapMode: Text.Wrap
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                }
                                Item { Layout.fillWidth: true }
                            }
                            RowLayout {
                                Layout.minimumWidth: 0
                                Layout.alignment: trackerHead.columns === 1 ? Qt.AlignLeft : Qt.AlignRight
                                spacing: Theme.spMd
                                Text {
                                    id: editNote
                                    objectName: "task-doc-edit-note"
                                    readonly property string kind: root._editNote.kind || ""
                                    readonly property bool sending: Object.keys(root._pending).length > 0
                                    visible: root._isTicket && !root._trackerOff
                                    Layout.minimumWidth: 0
                                    textFormat: Text.PlainText
                                    text: {
                                        if (!root._canEdit) return root._fieldAccess.text || "";
                                        if (editNote.kind.length > 0) return String(root._editNote.text || "");
                                        if (editNote.sending) return I18n.t("taskdoc.edit.sending").arg(root._trackerName);
                                        if (titleField.activeFocus) return I18n.t("taskdoc.edit.titleKeys").arg(root._trackerName);
                                        if (root._hasDescDraft && !root.descEditing) return I18n.t("taskdoc.edit.draft");
                                        return I18n.t("taskdoc.edit.goesTo").arg(root._trackerName);
                                    }
                                    wrapMode: Text.Wrap
                                    // A refused edit is the one that asks for action.
                                    color: editNote.kind === "bad" ? Theme.warning : root._fieldAccess.row ? Theme.link : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.underline: !!root._fieldAccess.row
                                    ClickArea {
                                        id: editRights
                                        objectName: "task-doc-edit-settings"
                                        enabled: !!root._fieldAccess.row
                                        label: editNote.text
                                        tip: root._fieldAccess.detail || IntegrationActivity.connectionAction(root._fieldAccess.row || "")
                                        onActivated: root.openFieldSettings()
                                    }
                                }
                                // The tracker switched off in Settings: said instead.
                                Text {
                                    objectName: "task-doc-tracker-off"
                                    visible: root._trackerOff
                                    textFormat: Text.PlainText
                                    Layout.minimumWidth: 0
                                    wrapMode: Text.Wrap
                                    text: root._fieldAccess.text || ""
                                    color: root._fieldAccess.row ? Theme.link : Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.underline: !!root._fieldAccess.row
                                    ClickArea {
                                        objectName: "task-doc-enable-tracker"
                                        enabled: !!root._fieldAccess.row
                                        label: I18n.t("access.syncSettings")
                                        onActivated: root.openFieldSettings()
                                    }
                                }
                                // Why it takes no typing (APP-313), in the tip of
                                // the mark (APP-314) — while it takes none.
                                WhyMark {
                                    visible: !root._canEdit && !root._trackerOff
                                    Layout.preferredWidth: Theme.px(15)
                                    Layout.preferredHeight: Theme.px(15)
                                }
                                Text {
                                    id: editLink
                                    objectName: "task-doc-desc-edit"
                                    visible: root._canEdit && !root.descEditing && !root._pending.description
                                    text: I18n.t("taskdoc.edit.editLink") + (Style.keyHints ? "  E" : "")
                                    textFormat: Text.PlainText
                                    Layout.minimumWidth: 0
                                    wrapMode: Text.Wrap
                                    color: editCA.hovered || editCA.keyboardFocused ? Theme.text : Theme.link
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    font.underline: editCA.hovered || editCA.keyboardFocused
                                    ClickArea {
                                        id: editCA
                                        objectName: "task-doc-desc-edit-area"
                                        label: I18n.t("taskdoc.edit.editDesc").arg(root._trackerName)
                                        onActivated: root.startDescEdit()
                                    }
                                }
                            }
                        }
                        // An edit that met the tracker's own change: both
                        // versions, and which one stays.
                        Loader {
                            id: conflictLoader
                            active: false
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spLg
                            visible: !!root._conflict
                            sourceComponent: TrackerEditConflict {
                                taskId: root.taskId
                                field: root._conflict ? root._conflict.field : ""
                                fieldLabel: root._conflict ? root._fieldLabel(root._conflict.field) : ""
                                trackerName: root._trackerName
                                mine: root._conflict ? root._conflict.mine : ""
                                theirs: root._conflict ? root._conflict.theirs : ""
                                canOverwrite: !!root._conflict && root._conflict.field !== "checklist"
                                onKeepMine: root.keepMyEdit()
                                onTakeTheirs: root.takeTrackerEdit()
                                onDismissed: root.dismissConflict()
                            }
                        }

                        Loader {
                            Layout.fillWidth: true
                            Layout.topMargin: active ? Theme.spLg : 0
                            visible: active
                            active: root._provider === "sentry"
                            sourceComponent: SentryEventPanel {
                                taskId: root.taskId
                                revision: root._rev
                                onRecordDecision: (key, note) => {
                                    if (!root.opened || root.taskId !== root._loadedId || root._profileId !== AppController.activeProfileId) return;
                                    root.flush();
                                    if (key !== AppController.sentryTarget(root.taskId).key) return;
                                    const before = AppController.taskLocalNotes(root.taskId);
                                    const next = before + (before ? "\n\n" : "") + note;
                                    AppController.setTaskLocalNotes(root.taskId, next);
                                    personalNotes.refreshText(next);
                                    root.focusPersonalNote();
                                }
                            }
                        }

                        // ── Описание: the tracker's text, no heading of its
                        // own (Redo-Sheet-Quiet); read whole, a quiet line
                        // "Описание · Свернуть" over it (Pick-Expanded) ──
                        ColumnLayout {
                            id: descSection
                            objectName: "task-doc-desc"
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spXl
                            visible: root._isTicket && (root._trackerText.length > 0 || root._canEdit)
                            spacing: 0
                            // "Описание · правка … Если в Jira успели поменять —
                            // покажу обе версии" (Pick-Edit), or, read whole,
                            // "Описание … Свернуть" (Pick-Expanded).
                            SectionLine {
                                objectName: "task-doc-desc-line"
                                visible: root.descEditing || (root._descLong && root.descExpanded)
                                Layout.bottomMargin: root.descEditing ? Theme.spSm : Theme.spMd
                                ruled: !root.descEditing
                                title: root.descEditing ? I18n.t("taskdoc.edit.label") : I18n.t("taskdoc.block.desc")
                                note: root.descEditing ? I18n.t("taskdoc.edit.noSilent").arg(root._trackerName) : ""
                                action: !root.descEditing ? I18n.t("taskdoc.desc.foldShort") : ""
                                actionName: "task-doc-desc-fold"
                                onActionActivated: root.foldDescription()
                            }
                            // The editor (Pick-Edit): the description in the
                            // notes' own editor, prefilled with the tracker's
                            // text as markdown; Ctrl+Enter previews it, Esc leaves
                            // it with nothing sent.
                            ColumnLayout {
                                id: descEditBox
                                objectName: "task-doc-desc-editor"
                                visible: root.descEditing
                                Layout.fillWidth: true
                                spacing: Theme.spMd
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: Math.max(Theme.px(72), editDescLoader.height + 2 * Theme.spMd)
                                    radius: Theme.radiusLg - 2
                                    color: Theme.bg
                                    border.width: 1
                                    border.color: Theme.borderStrong
                                    Loader {
                                        id: editDescLoader
                                        active: false
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: Theme.spMd
                                        height: root.descEditor ? root.descEditor.contentHeight : 0
                                        sourceComponent: MdBlockEditor {
                                            objectName: "task-doc-desc-editor-body"
                                            scrolls: false
                                            editorViewport: docScroll
                                            noteType: true
                                            headingRules: false
                                            wholeDocument: true
                                            rich: true
                                            tailRoom: false
                                            placeholder: I18n.t("taskdoc.edit.descPh")
                                            menuTitle: I18n.t("taskdoc.edit.editDesc").arg(root._trackerName)
                                            onEdited: {
                                                if (!root.descEditing) return;
                                                root._descDirty = true;
                                                trackerDraftTimer.restart();
                                            }
                                            onEscaped: root.cancelDescEdit()
                                            onBlockKey: (event) => {
                                                const mods = event.modifiers & ~Qt.KeypadModifier;
                                                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (mods & Qt.ControlModifier)) {
                                                    root.saveDescEdit();
                                                    event.accepted = true;
                                                } else if (event.key === Qt.Key_Escape && mods === Qt.NoModifier) {
                                                    root.cancelDescEdit();
                                                    event.accepted = true;
                                                }
                                            }
                                        }
                                    }
                                }
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: Theme.spSm
                                    PillButton {
                                        objectName: "task-doc-desc-save"
                                        solid: true
                                        small: true
                                        text: I18n.t("taskdoc.edit.review")
                                        keyHint: AppController.keyText("Ctrl+Enter")
                                        onClicked: root.saveDescEdit()
                                    }
                                    PillButton {
                                        objectName: "task-doc-desc-cancel"
                                        small: true
                                        text: I18n.t("taskdoc.edit.cancel")
                                        keyHint: "Esc"
                                        onClicked: root.cancelDescEdit()
                                    }
                                }
                            }
                            // Nothing in the tracker's description yet.
                            Text {
                                objectName: "task-doc-desc-empty"
                                visible: !root.descEditing && root._trackerText.length === 0
                                textFormat: Text.PlainText
                                text: I18n.t("taskdoc.edit.descEmpty")
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            // Drawn as a note is in rich (APP-313), and only
                            // read: as tall as it is drawn (every row made, so
                            // its height is measured, not estimated); folded,
                            // a window on its first lines.
                            Loader {
                                id: descClip
                                active: root._trackerText.length > 0
                                visible: active && !root.descEditing
                                Layout.fillWidth: true
                                Layout.leftMargin: -Theme.px(24)  // the editor's own gutter
                                Layout.preferredHeight: root._descFolded ? Math.min(root._readerHeight, root._foldH)
                                                                        : root._readerHeight
                                sourceComponent: DescriptionViewport {}
                            }
                            // Folded: the screenshots as thumbnails, four a
                            // row across the text, each the picture itself
                            // cropped to fill, its name at its foot. The text's
                            // "attachments/<id>" is the stored copy: the
                            // thumbnail draws that file.
                            Flow {
                                id: thumbs
                                objectName: "task-doc-desc-thumbs"
                                readonly property int cols: Math.max(2, Math.min(4, Math.floor((thumbs.width + Theme.spSm) / (Theme.px(120) + Theme.spSm))))
                                readonly property real cellW: Math.floor((thumbs.width - (thumbs.cols - 1) * Theme.spSm) / thumbs.cols)
                                visible: root._descFolded && root._descImages.length > 0 && !root.descEditing
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spLg
                                spacing: Theme.spSm
                                Repeater {
                                    model: root._descFolded ? root._descImages : []
                                    delegate: Rectangle {
                                        id: thumb
                                        required property var modelData
                                        readonly property string src: String(thumb.modelData.src)
                                        readonly property string attId: {
                                            const name = thumb.src.replace(/^.*\//, "");
                                            return /^[0-9a-f]{32}(\.[a-z0-9]{1,12})?$/.test(name) ? name : "";
                                        }
                                        readonly property url picture: thumb.attId.length > 0 ? AppController.attachmentUrl(thumb.attId)
                                                                     : /^(file:|qrc:|image:)/.test(thumb.src) ? thumb.src : ""
                                        objectName: "task-doc-desc-thumb"
                                        width: thumbs.cellW
                                        height: Theme.px(72)
                                        radius: Theme.radiusMd
                                        color: Theme.panel2
                                        border.width: thumbCA.keyboardFocused ? 1 : 0
                                        border.color: Theme.focusRing
                                        clip: true
                                        Image {
                                            id: thumbImg
                                            objectName: "task-doc-desc-thumb-image"
                                            anchors.fill: parent
                                            visible: String(thumb.picture).length > 0 && thumbImg.status !== Image.Error
                                            source: thumb.picture
                                            asynchronous: true
                                            fillMode: Image.PreserveAspectCrop
                                            sourceSize.width: thumbs.cellW * 2
                                            opacity: thumbCA.hovered ? 1 : 0.85
                                        }
                                        // The name on a shade at the foot, readable
                                        // over any picture.
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: thumbName.implicitHeight + 2 * Theme.spXs
                                            visible: thumbImg.visible && thumbImg.status === Image.Ready
                                            gradient: Gradient {
                                                GradientStop { position: 0; color: Theme.withAlpha(Theme.bg, 0) }
                                                GradientStop { position: 1; color: Theme.withAlpha(Theme.bg, 0.8) }
                                            }
                                        }
                                        Text {
                                            id: thumbName
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.margins: Theme.spXs
                                            anchors.leftMargin: Theme.spSm
                                            anchors.rightMargin: Theme.spSm
                                            text: String(thumb.modelData.alt || thumb.src).replace(/^.*\//, "")
                                            textFormat: Text.PlainText
                                            elide: Text.ElideMiddle
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsXs
                                        }
                                        ClickArea {
                                            id: thumbCA
                                            label: String(thumb.modelData.alt || "") || I18n.t("notes.image.open")
                                            showTip: false
                                            onActivated: {
                                                if (thumb.attId.length > 0 && root.trackerBody) root.trackerBody.openImage(thumb.attId, String(thumb.modelData.alt || ""));
                                                else root.descExpanded = true;
                                            }
                                        }
                                    }
                                }
                            }
                            // "Читать целиком · ещё 2 экрана ↓".
                            QuietButton {
                                id: readAll
                                objectName: "task-doc-desc-read-all"
                                areaName: "task-doc-desc-read-all-area"
                                visible: root._descFolded && !root.descEditing
                                Layout.topMargin: Theme.spMd
                                text: I18n.t("taskdoc.desc.readAll") + " ↓"
                                onActivated: root.descExpanded = true
                            }
                            // Read whole: "Конец описания · свернуть" under a
                            // dashed line (Pick-Expanded).
                            Item {
                                objectName: "task-doc-desc-end"
                                visible: root._descLong && root.descExpanded && !root.descEditing
                                Layout.fillWidth: true
                                Layout.topMargin: Theme.spMd
                                implicitHeight: endRow.implicitHeight + 2 * Theme.spSm
                                DashedRule { anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top }
                                Row {
                                    id: endRow
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: Theme.spXs
                                    Text {
                                        textFormat: Text.PlainText
                                        text: I18n.t("taskdoc.desc.end") + " ·"
                                        color: Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsXs
                                    }
                                    Text {
                                        textFormat: Text.PlainText
                                        text: I18n.t("taskdoc.desc.foldShort")
                                        color: foldUpCA.hovered || foldUpCA.keyboardFocused ? Theme.text : Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsXs
                                        font.underline: true
                                        ClickArea { id: foldUpCA; objectName: "task-doc-desc-end-fold"; label: I18n.t("taskdoc.desc.fold"); showTip: false; onActivated: root.foldDescription() }
                                    }
                                }
                            }
                        }

                        // ── Чек-лист: the ticket's Smart Checklist ──
                        ColumnLayout {
                            id: checkSection
                            objectName: "task-doc-check"
                            Layout.fillWidth: true
                            visible: smartList.totalCount > 0 || smartList.hasDrafts
                            spacing: 0
                            SectionHead {
                                objectName: "task-doc-check-head"
                                title: I18n.t("taskdoc.block.check").arg(root._trackerName)
                                summary: root._checkSummary
                            }
                            TaskSmartChecklist {
                                id: smartList
                                Layout.fillWidth: true
                                showHead: false
                                taskId: root.taskId
                                onEditInvalidated: root._editChanged()
                                onRevealRequested: item => root.revealInput(item)
                                // Status, text and a new item to the tracker
                                // (owner item 16), while it takes edits.
                                editable: root._canEdit
                                statuses: root._clStatuses
                                onStatusPicked: (index, name) => root.setChecklistStatus(index, name)
                                onTextEdited: (index, text) => root.setChecklistText(index, text)
                                onItemAdded: (text) => root.addChecklistItem(text)
                                items: root._isTicket && root._ticket.details && root._ticket.details.smartChecklist
                                       ? root._ticket.details.smartChecklist : []
                            }
                        }

                        // Personal tasks keep their original, directly editable
                        // description. The checklist and notepad follow it in the
                        // same order as on a tracker issue.
                        TextStop {
                            id: bodyStop
                            objectName: "task-doc-body-stop"
                            visible: !root._isTicket
                            target: body
                        }
                        Item {
                            id: localDescription
                            visible: !root._isTicket
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spXl
                            implicitHeight: body.contentHeight
                            TaskText {
                                id: body
                                objectName: "task-doc-body"
                                x: -Theme.px(24)
                                width: parent.width - 2 * x
                                height: body.contentHeight
                                placeholder: I18n.t("taskdoc.edit.descPh")
                                menuTitle: I18n.t("textmenu.title.taskBody")
                            }
                        }

                        SectionDivider { visible: root._isTicket && beforeNotes.visible }
                        ColumnLayout {
                            id: beforeNotes
                            objectName: "task-doc-personal-steps"
                            Layout.fillWidth: true
                            Layout.topMargin: root._short ? Theme.spSm : Theme.spXl
                            visible: checklist._shown
                            spacing: Theme.spLg
                            TaskLocalChecklist {
                                id: checklist
                                onStepVisited: root._visit("steps")
                                onRevealRequested: item => root.revealInput(item)
                                Layout.fillWidth: true
                                taskId: root.taskId
                                rev: root._rev
                                onOpenTask: (id) => root.openOther(id)
                                onTabOut: (forward) => root._tabWithin(forward)
                            }
                            InputChoice {
                                objectName: "task-doc-plan-recovery"
                                inputState: checklist.planInput
                            }
                            InputChoice {
                                objectName: "task-doc-step-recovery"
                                inputState: checklist.stepInput
                            }
                        }

                        SectionDivider { visible: root._isTicket }
                        ColumnLayout {
                            id: myNotesSection
                            objectName: "task-doc-mynotes"
                            Layout.fillWidth: true
                            spacing: 0
                            SectionHead {
                                id: myNotesHead
                                objectName: "task-doc-mynotes-head"
                                title: I18n.t("taskdoc.myNotes")
                                // A long notepad copied into Knowledge, naming the task.
                                Text {
                                    objectName: "task-doc-notes-to-note"
                                    visible: personalNotes.source.text.trim().length > 0
                                    textFormat: Text.PlainText
                                    text: I18n.t("local.notes.toNote")
                                    color: toNoteCA.hovered ? Theme.text : Theme.textMuted
                                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    ClickArea {
                                        id: toNoteCA
                                        objectName: "task-doc-notes-to-note-area"
                                        label: parent.text
                                        onActivated: {
                                            root.flush();
                                            AppController.copyTaskNotesToNote(root.taskId);
                                        }
                                    }
                                }
                            }

                            TextStop {
                                id: notesStop
                                objectName: "task-doc-notes-stop"
                                target: personalNotes
                            }
                            Rectangle {
                                id: noteFrame
                                objectName: "task-doc-note-frame"
                                Layout.fillWidth: true
                                readonly property int inset: Theme.spXl
                                implicitHeight: personalNotes.height + 2 * inset
                                color: Theme.surfaceCard
                                border.color: personalNotes.editor.activeFocus ? Theme.focusRing : Theme.border
                                radius: Theme.radiusLg
                                HoverHandler { cursorShape: Qt.IBeamCursor }
                                // A click in the padding or below the last line
                                // should place the caret without adding blank lines.
                                TapHandler {
                                    onTapped: (point) => {
                                        const field = personalNotes.editor;
                                        const p = noteFrame.mapToItem(field, point.position.x, point.position.y);
                                        if (!field.contains(p) && !personalNotes.finding) root.focusPersonalNote();
                                    }
                                }
                                TaskText {
                                    id: personalNotes
                                    objectName: "task-doc-notes-editor"
                                    x: noteFrame.inset - Theme.px(24)
                                    y: noteFrame.inset
                                    width: Math.max(0, noteFrame.width - 2 * x)
                                    height: Math.max(Theme.px(96), personalNotes.contentHeight)
                                    placeholder: root._isTicket ? I18n.t("taskdoc.privatePh").arg(root._trackerName)
                                                                : I18n.t("taskdoc.notesPh")
                                    menuTitle: I18n.t("taskdoc.myNotes")
                                }
                            }
                        }

                        SectionDivider { visible: commentsSection.visible }
                        // ── Комментарии ──
                        ColumnLayout {
                            id: commentsSection
                            objectName: "task-doc-comments-section"
                            // A review already exposes the same conversation beside
                            // the diff. Jira comments on a linked task stay separate.
                            property int choice: -1
                            readonly property bool sameReview: !!root._ticket.review && threadsPanel.liveReview
                                && !!sheetHeader.sourceAddress && sheetHeader.sourceAddress === String(threadsPanel.target.url || "")
                            Layout.fillWidth: true
                            // Keep permission setup, read errors and old drafts reachable
                            // without reserving empty space on unsupported tickets.
                            visible: root._isTicket && (trackerComments.hasAny || commentDraft.configurable
                                || commentDraft.writable || commentDraft._shown)
                            spacing: 0
                            SectionHead {
                                objectName: "task-doc-comments-head"
                                title: I18n.t("taskdoc.trackerComments").arg(root._trackerName)
                                    + (trackerComments.total > 0 ? " · " + trackerComments.total : "")
                                collapsible: trackerComments.hasAny
                                expanded: !trackerComments.folded
                                onToggled: commentsSection.choice = trackerComments.folded ? 1 : 0
                                RowLayout {
                                    id: draftButtonHost
                                    visible: children.length > 0 && !commentDraft._shown
                                    spacing: 0
                                }
                            }
                            // Compose at the top, beside the newest comment.
                            TaskCommentDraft {
                                id: commentDraft
                                // Focus can arrive before the first layout of the new field.
                                onHeightChanged: if (commentDraft.editor.activeFocus && commentDraft.height <= docScroll.height)
                                    root.revealInput(commentDraft.editor)
                                entryHost: commentsSection.width >= Theme.px(470) ? draftButtonHost : null
                                providerId: root._ticket.provider || ""
                                account: root._connection
                                review: !!root._ticket.review
                                gone: !!root._ticket.gone
                                outsideFilter: !!root._ticket.outOfScope
                                closedReview: commentDraft.review && ["merged", "closed", "declined"].includes(String((root._ticket.details || {}).state || ""))
                                ticketKey: root._ticket.displayKey || root._ticket.key || ""
                                Layout.fillWidth: true
                                Layout.bottomMargin: commentDraft.implicitHeight > 0 ? Theme.spMd : 0
                                visible: root._isTicket
                                taskId: root._isTicket ? root.taskId : ""
                                rev: root._rev
                                trackerName: root._badge.name || root._ticket.provider || ""
                            }
                            InputChoice {
                                objectName: "task-doc-comment-recovery"
                                inputState: commentDraft.inputState
                            }
                            // The ticket's own comments, read only.
                            TaskTrackerComments {
                                id: trackerComments
                                Layout.fillWidth: true
                                folded: commentsSection.choice < 0 ? !trackerComments._error && commentsSection.sameReview
                                                                   : commentsSection.choice === 0
                                showHead: false
                                taskId: root._isTicket ? root.taskId : ""
                                active: root.opened
                                trackerName: root._badge.name || root._ticket.provider || ""
                                imageOrder: root._imageOrder
                            }
                        }

                    }
                }

                // The section being scrolled through: its name stays on top
                // of the column in a quiet line, until the next one pushes it
                // up (Pick-Expanded: "Описание … Свернуть").
                Rectangle {
                    id: stickyBox
                    objectName: "task-doc-sticky"
                    visible: root._sticky.kind.length > 0
                    x: root._padX
                    y: root._sticky.push
                    z: 2
                    width: scrollHost.width - 2 * root._padX
                    implicitHeight: stickyHead.implicitHeight
                    height: implicitHeight
                    color: Theme.bg
                    SectionLine {
                        id: stickyHead
                        objectName: "task-doc-sticky-head"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        ruled: true
                        readonly property string kind: root._sticky.kind.length > 0 ? root._sticky.kind : "desc"
                        title: root._sectionLabel(stickyHead.kind)
                        note: stickyHead.kind === "check" ? root._checkSummary
                            : stickyHead.kind === "comments" && trackerComments.total > 0 ? String(trackerComments.total) : ""
                        // A long description read whole folds from here too.
                        action: stickyHead.kind === "desc" && root._descLong && root.descExpanded ? I18n.t("taskdoc.desc.foldShort") : ""
                        actionName: "task-doc-sticky-fold"
                        onActionActivated: root.foldDescription()
                    }
                }
            }

            // Use the same fixed position as the wide column. A transient
            // message can be lifted clear of a fixed button even when the
            // content happens to end halfway through a toast.
            RemainingSteps {
                visible: !root._sideShown && root._unfinished > 0
                areaName: "task-doc-remaining-bottom"
            }
            PublishHint {
                objectName: "task-doc-publish-bottom"
                visible: !root._sideShown && root._confirmStatus
            }
            DoneButton {
                id: doneBottom
                objectName: "task-doc-done-bottom"
                visible: !root._sideShown
                Layout.topMargin: Theme.spSm
                Layout.bottomMargin: Theme.spLg
                Layout.leftMargin: root._padX
                Layout.rightMargin: root._padX
                Layout.fillWidth: true
            }
        }

        // ── the properties column: Код, Треды, Владельцы кода, Упоминается
        // в, Время, История, each folding by its heading (Pick-SideOpen);
        // Готово pinned under them, always on screen ──
        Item {
            id: sideCol
            objectName: "task-doc-side"
            Layout.fillHeight: true
            Layout.leftMargin: root._spreadGap
            Layout.minimumWidth: 0
            Layout.preferredWidth: root._sideW
            Layout.maximumWidth: root._sideW
            visible: root._sideShown
            Rectangle {
                anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                anchors.topMargin: root._contentTopPad
                anchors.bottomMargin: root._contentTopPad
                width: 1
                color: Theme.border
            }
            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 1
                spacing: 0
                Flickable {
                    id: sideScroll
                    objectName: "task-doc-side-scroll"
                    onMovementEnded: root._visit(root._workSection)
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: width
                    contentHeight: sideHolder.implicitHeight + sideHolder.y + Theme.spLg
                    boundsBehavior: Flickable.StopAtBounds
                    // Whole pixels: a wheel step left the column between two, and
                    // its text drawn there read stepped (owner review 2026-10-23).
                    pixelAligned: true
                    clip: true
                    QQC.ScrollBar.vertical: ThinScrollBar {}
                    // What has the keyboard here stays in view: a thread
                    // walked with ↑↓, a heading reached with Tab.
                    function keepInView(it) {
                        if (root._sideShown) DesktopKeys.revealField(sideScroll, it, Theme.spLg);
                    }
                    Connections {
                        target: root.Window.window
                        function onActiveFocusItemChanged() { sideScroll.keepInView(root.Window.activeFocusItem); }
                    }
                    ColumnLayout {
                        id: sideHolder
                        x: root._sideInset
                        y: root._contentTopPad
                        width: Math.max(0, sideScroll.width - 2 * root._sideInset)
                        spacing: 0
                    }
                }
                RemainingSteps {
                    visible: root._sideShown && root._unfinished > 0
                    areaName: "task-doc-remaining-side"
                }
                PublishHint {
                    id: sideConfirm
                    objectName: "task-doc-publish-side"
                }
                DoneButton {
                    id: doneSide
                    objectName: "task-doc-done-bold"
                    Layout.fillWidth: true
                    Layout.leftMargin: root._sideInset
                    Layout.rightMargin: root._sideInset
                    Layout.bottomMargin: root._short ? Theme.spSm : root._sideInset
                    Layout.topMargin: sideConfirm.visible ? Theme.spSm : Theme.spLg
                }
            }
        }

        // What the column holds: in the column, or (a narrow window) under
        // the line below the chips, opened from it.
        ColumnLayout {
            id: sideContent
            objectName: "task-doc-side-content"
            parent: root._sideShown ? sideHolder : inlineMeta
            Layout.fillWidth: true
            spacing: 0

            ColumnLayout {
                id: reviewSide
                visible: root._sideShown && (threadsPanel.liveReview || relations.reviews.length > 0)
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.sp2xl
                Loader {
                    parent: root._sideShown ? reviewSide : reviewNarrow
                    active: threadsPanel.liveReview
                    visible: active
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    sourceComponent: ReviewEntry {
                        target: threadsPanel.target
                        taskId: root.taskId
                        localBranchName: String(root.task.branch || "")
                        linkInHeader: commentsSection.sameReview && (externalButton.visible || !!root._connection.noSource)
                        ciText: root._ciState === "unknown" ? I18n.t("ci.short.pending")
                              : root._ciState ? I18n.t("ci.state." + root._ciState) : ""
                        ciState: root._ciState
                        cached: root.taskCi ? root.taskCi.cached : false
                        ciHint: [root._ciWords, root._ciWhen, root.taskCi ? root.taskCi.checkedLabel : ""].filter(Boolean).join(" · ")
                        onRequested: section => threadsPanel.inspect("", section === "ci", section === "conversation")
                        onDraftRequested: point => threadsPanel.continueReview(point)
                    }
                }
                RelatedReviews {
                    id: relatedReviews
                    parent: root._sideShown ? reviewSide : reviewNarrow
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    taskId: root.taskId
                    reviews: relations.reviews
                    onOpenTask: id => root.openOther(id)
                }
            }

            // The Jira link and fields remain available even when Code is folded.
            ColumnLayout {
                id: inlineSourceHolder
                Layout.fillWidth: true
                visible: trackerOrigin.inlineSource
                Layout.bottomMargin: Theme.spLg
            }
            ColumnLayout {
                parent: trackerOrigin.inlineSource ? inlineSourceHolder : trackerFields
                Layout.fillWidth: true
                spacing: Theme.spSm
                RowLayout {
                    id: ticketLinks
                    visible: root._isTicket
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    SideValue {
                        objectName: "task-doc-tracker"
                        value: root._trackerLabel + (sheetHeader.externalUrl ? " ↗" : "")
                        link: sheetHeader.externalUrl
                    }
                    PillButton {
                        objectName: "task-doc-all-fields"
                        visible: relations.jira && !relations.localCopy
                        small: true
                        text: I18n.t("ticketForm.issueFields")
                        onClicked: relations.viewFields(root.task)
                    }
                }
                Text {
                    objectName: "task-doc-source-scope"
                    Layout.fillWidth: true
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    text: {
                        const t = root._ticket;
                        if (!t || !t.provider) return "";
                        if (t.provider === "bitbucket") return I18n.t("settings.int.bitbucket.desc");
                        if (t.provider === "jira") {
                            const sprint = (t.details || {}).sprint || {};
                            return [sprint.name || "",
                                    sprint.id ? "#" + sprint.id : ""].filter(Boolean).join(" · ");
                        }
                        if (!["trello", "todoist", "asana", "clickup", "redmine"].includes(t.provider)) return "";
                        const d = t.details || {};
                        const lines = [];
                        if (t.project) lines.push(t.project);
                        if (d.sourceBoardId) lines.push(I18n.t("trackerScope.board").arg(d.sourceBoardId));
                        if (d.sourceListId) lines.push(I18n.t("trackerScope.list").arg(d.sourceListId));
                        if (d.parentId) lines.push(I18n.t("trackerScope.parent").arg(d.parentId));
                        if (d.unknownList) lines.push(I18n.t("trackerScope.unknownList"));
                        else if (t.remoteStatus) lines.push(d.listName || t.remoteStatus);
                        if (d.unknownDue) lines.push(I18n.t("trackerScope.unknownDue").arg(d.unknownDue));
                        if (d.recurringDue !== undefined) lines.push(I18n.t("trackerScope.repeats").arg(d.recurringDue));
                        if (d.visibilityUnknown) lines.push(I18n.t("trackerScope.invisible"));
                        else if (t.outOfScope) lines.push(I18n.t("trackerScope.filtered"));
                        return lines.join(" · ");
                    }
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                // Changes stay here: said once, under the tracker.
                Text {
                    objectName: "task-doc-local-only"
                    Layout.fillWidth: true
                    visible: trackerOrigin.inlineSource && root._ticket.provider !== "bitbucket" && !AppController.trackerWriteEnabled(root._ticket.provider || "")
                    textFormat: Text.PlainText
                    text: I18n.t("taskdoc.localOnly").arg(root._badge.name || root._ticket.provider || "")
                    wrapMode: Text.WordWrap
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
            }

            // Offline and historical requests still expose the saved source and CI.
            SideBlock {
                id: codeBlock
                objectName: "task-doc-code"
                kind: "code"
                // The live review entry already carries the branch and CI.
                title: I18n.t("taskdoc.code")
                visible: !threadsPanel.liveReview && root._hasCode
                summary: !codeBlock.open ? root._ciShort : ""
                summaryColor: root._ciState === "failed" ? Theme.danger : Theme.textMuted
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: Theme.spSm
                    rowSpacing: Theme.spSm
                    SideLabel { visible: String(root.task.branch || "").length > 0; text: I18n.t("taskdoc.branch") }
                    RowLayout {
                        visible: String(root.task.branch || "").length > 0
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        SideValue {
                            objectName: "task-doc-branch"
                            Layout.fillWidth: true
                            value: String(root.task.branch || "")
                            mono: true
                        }
                        Text {
                            objectName: "task-doc-copy-branch"
                            textFormat: Text.PlainText
                            text: I18n.t("taskdoc.copyBranchShort")
                            color: copyBranchCA.hovered ? Theme.text : Theme.textDim
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            font.underline: copyBranchCA.hovered
                            ClickArea {
                                id: copyBranchCA
                                label: I18n.t("taskdoc.copyBranch")
                                onActivated: {
                                    AppController.copyToClipboard(String(root.task.branch || ""));
                                    AppController.showToast(I18n.t("taskdoc.branchCopied"));
                                }
                            }
                        }
                    }
                    SideLabel { visible: !threadsPanel.liveReview && root._prNumber > 0; text: root._prWord }
                    // "!341  ○ CI идёт 4/9": a ring while it runs, a dot when
                    // it passed (both muted), the danger's dot when it failed.
                    SideValue {
                        objectName: "task-doc-pr"
                        visible: !threadsPanel.liveReview && root._prNumber > 0
                        value: String(root._ci.ref || ("#" + root._prNumber)) + " ↗"
                        link: String(root.task.prUrl || "")
                    }
                }
                // CI of the merge / pull request (APP-318): the failed jobs
                // and their logs, on demand.
                Text {
                    objectName: "task-ci-coverage"
                    visible: !threadsPanel.liveReview && !relations.reviews.length && !!root.task.branch
                        && root._prNumber <= 0 && !root._ciState && !threadsPanel.target.key
                    Layout.fillWidth: true
                    text: I18n.t("ci.branchOnly")
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
                Loader {
                    id: taskCiHost
                    active: threadsPanel.liveReview || root._ciState.length > 0
                            || (threadsPanel.target.open === true && threadsPanel.target.canReadCi === true)
                    visible: active && !threadsPanel.liveReview
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    sourceComponent: TaskCiPanel {
                        taskId: root.taskId
                        rev: root._rev
                        ci: root._ci
                        target: threadsPanel.target
                        summaryInEntry: threadsPanel.liveReview
                        onAccessRequested: row => {
                            const provider = threadsPanel.target.provider;
                            if (provider) AppController.trackerSettingsRequested(provider, row);
                        }
                    }
                }
            }

            // Треды: waiting on me first, then on them.
            SideBlock {
                objectName: "task-doc-threads"
                kind: "threads"
                title: I18n.t("taskdoc.block.threads")
                visible: !threadsPanel.liveReview && (threadsPanel.all.length > 0 || threadsPanel.canInspect)
                summary: {
                    const bits = [];
                    if (threadsPanel.onMeCount > 0)
                        bits.push("<font color=\"" + Theme.warning + "\">" + I18n.t("taskdoc.block.onMe").arg(threadsPanel.onMeCount) + "</font>");
                    if (threadsPanel.onThemCount > 0) bits.push(I18n.t("taskdoc.block.onThem").arg(threadsPanel.onThemCount));
                    return bits.join(" · ");
                }
                // Threads without an answer, mine to answer first.
                TaskThreadsPanel {
                    id: threadsPanel
                    showEntry: !threadsPanel.liveReview
                    Layout.fillWidth: true
                    taskId: root.taskId
                    showTitle: false
                }
            }

            // Владельцы кода: who owns the request's changes.
            SideBlock {
                objectName: "task-doc-owners"
                kind: "owners"
                title: I18n.t("taskdoc.block.owners")
                visible: ownersPanel.hasReport
                summary: ownersPanel.reason === "off" ? I18n.t("taskdoc.block.off")
                       : ownersPanel.toPing.length > 0 ? I18n.t("taskdoc.block.toPing").arg(ownersPanel.toPing.length)
                       : ownersPanel.requirements.length > 0 ? I18n.t("taskdoc.block.allSet") : ""
                TaskOwnersPanel {
                    id: ownersPanel
                    linkedReview: threadsPanel.liveReview ? String(threadsPanel.target.url || "") : ""
                    Layout.fillWidth: true
                    taskId: root.taskId
                    showTitle: false
                }
            }

            // Упоминается в: notes that name the task.
            SideBlock {
                id: mentionsBox
                objectName: "task-doc-mentions"
                kind: "mentions"
                title: I18n.t("taskdoc.mentioned")
                readonly property var notes: root._rev >= 0 ? AppController.notesMentioningTask(root.taskId) : []
                visible: mentionsBox.notes.length > 0
                summary: String(mentionsBox.notes.length)
                Repeater {
                    model: mentionsBox.notes
                    delegate: ColumnLayout {
                        id: mention
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 0
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: mention.modelData.title
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.underline: mentionCA.hovered
                            ClickArea {
                                id: mentionCA
                                label: mention.modelData.title
                                onActivated: root.internalLinkActivated("note", mention.modelData.title)
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: I18n.t("taskdoc.mention.note").arg(root._valid(mention.modelData.updated) ? root._relDay(mention.modelData.updated)
                                                                         : I18n.fmtDate(mention.modelData.updated, "dayMonth"))
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                    }
                }
            }

            // Links drawn by hand (APP-240): only while there are any.
            TaskRelations {
                id: relations
                groupReviews: !root._ticket.review && !threadsPanel.liveReview
                localCopy: !!root._connection.missing
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.sp3xl
                taskId: root.taskId
                rev: root._rev
                ticket: root._ticket
                visible: relations.shown
                onRevealRequested: item => root.revealInput(item)
                onReturnToDocument: root.focusDocument()
                trackerName: root._badge.name || root._ticket.provider || ""
                onOpenTask: (id) => root.openOther(id)
            }

            SectionDivider {
                visible: relations.shown
                Layout.topMargin: 0
                Layout.bottomMargin: Theme.sp2xl
            }
            // Elapsed time and the timer control share one row when both fit.
            SideBlock {
                id: timeBox
                objectName: "task-doc-time"
                kind: "time"
                title: I18n.t("taskdoc.time")
                readonly property int totalMin: root._timerMin
                readonly property string clock: totalMin > 0 ? AppController.formatDuration(totalMin, root._estProvider) : "0:00"
                summary: timeBox.open ? "" : timeBox.clock
                GridLayout {
                    Layout.fillWidth: true
                    columns: timeBox.width < Theme.px(254) ? 1 : 2
                    columnSpacing: Theme.spLg
                    rowSpacing: Theme.spSm
                    Text {
                        objectName: "task-doc-timer"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                        text: timeBox.clock
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.weight: Theme.fwHeading
                        font.pixelSize: Theme.typeStep(2)
                        font.features: Theme.tabularNums
                    }
                    PillButton {
                        objectName: "task-doc-timer-toggle"
                        text: root.task.isTiming ? I18n.t("taskdoc.pause") : I18n.t("taskcard.startTimer")
                        keyHint: timeBox.width >= Theme.px(302) ? root._keyOf("task.timer") : ""
                        actionHint: [text, root._keyOf("task.timer")].filter(Boolean).join("  ")
                        small: !root._wideSheet
                        onClicked: TaskTimer.request(root.Window.window, root.taskId, true)
                    }
                }
                // "оценка 4 д · потрачено 3 д".
                Text {
                    objectName: "task-doc-time-line"
                    Layout.fillWidth: true
                    visible: text.length > 0
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: (root.task.estimateMinutes || 0) > 0
                        ? I18n.t("local.card.estimate").arg(AppController.formatDuration(root.task.estimateMinutes, root._estProvider))
                        : ""
                    color: Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsXs
                }
                // Session by session (APP-251), folded.
                TaskSessions {
                    id: sessionList
                    manualHost: timeBox.width >= Theme.px(208) ? timeBox.actionHost : null
                    onRevealRequested: item => root.revealInput(item)
                    Layout.fillWidth: true
                    taskId: root.taskId
                    rev: root._rev
                }
            }

            // История: the newest facts.
            SideBlock {
                id: historyBlock
                objectName: "task-doc-history"
                kind: "history"
                title: I18n.t("taskdoc.history")
                visible: root._historyRows.length > 0 && (!historyButton.visible || historyBlock.open)
                summary: root._history.length > 0
                         ? root._history.length + " · " + root._histWhen(root._history[0].at, false)
                         : root._historyRows.length > 0 ? root._historyRows[0].split(" · ")[0] : ""
                Repeater {
                    model: root._historyRows
                    delegate: Text {
                        required property string modelData
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: modelData
                        wrapMode: Text.Wrap
                        lineHeight: 1.3
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsXs
                    }
                }
            }

            // The account and host help distinguish several instances. Keep
            // them available with the source fields instead of above the task.
            SideBlock {
                id: trackerOrigin
                objectName: "task-doc-origin"
                kind: "origin"
                readonly property bool inlineSource: !root._sideShown && root._isTicket && !threadsPanel.liveReview
                readonly property var facts: {
                    if (!root._isTicket) return [];
                    const t = root._ticket;
                    const rows = [];
                    const author = String(t.author || "").trim();
                    const milestone = String(t.milestone || "").trim();
                    const valid = date => !!(date && date.getTime && !isNaN(date.getTime()));
                    if (author) rows.push({field: "author", label: I18n.t(t.provider === "jira" ? "ticketForm.reporter" : "ticket.author"), value: author});
                    if (milestone) rows.push({field: "milestone", label: I18n.t("ticket.milestone"), value: milestone});
                    if (valid(t.createdAt))
                        rows.push({field: "created", label: I18n.t("ticket.created"), date: t.createdAt});
                    if (valid(t.updatedAt) && (!valid(t.createdAt) || t.updatedAt.getTime() !== t.createdAt.getTime()))
                        rows.push({field: "updated", label: I18n.t("ticket.updated"), date: t.updatedAt});
                    return rows;
                }
                title: I18n.t("taskdoc.origin").arg(root._trackerName)
                visible: root._isTicket && (!inlineSource || !!root.task.trackerSite || trackerOrigin.facts.length > 0 || !!root._connection.label)
                ColumnLayout {
                    id: trackerFields
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                }
                Repeater {
                    model: trackerOrigin.open ? trackerOrigin.facts : []
                    delegate: RowLayout {
                        id: fact
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        SideLabel {
                            Layout.preferredWidth: Theme.px(82)
                            text: fact.modelData.label
                            wrapMode: Text.Wrap
                        }
                        Text {
                            objectName: "task-doc-origin-" + fact.modelData.field
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: fact.modelData.date ? I18n.fmtDateTime(fact.modelData.date, "dayMonthYear") : fact.modelData.value
                            wrapMode: Text.Wrap
                            color: Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                    }
                }
                SideValue {
                    objectName: "task-doc-origin-link"
                    visible: !!root.task.trackerSite
                    value: String(root.task.trackerSite || "")
                    link: /^https?:\/\//i.test(value) ? value : ""
                }
            }
        }
    }

    // ── menus ──
    // Menu rows include keyboard navigation, shortcuts and metrics. Keep
    // them out of the first frame and reuse them after the first request.
    function _closeMenus() {
        for (const slot of [actionsOptions, statusOptions, priorityOptions, recurOptions, addOptions])
            slot.close();
    }
    PopupSlot {
        id: actionsOptions
        host: root
        factory: AppMenu {
            id: actionsMenu
            // Never apply an action to a different task if navigation or the
            // active profile changes while the menu is open.
            property string task: ""
            property string profile: ""
            onAboutToShow: {
                task = root.taskId;
                profile = AppController.activeProfileId;
            }
            function current() {
                return root._exists && task === root.taskId && profile === AppController.activeProfileId;
            }
            AppMenuItem {
                visible: !sheetHeader.shortcutsFit
                height: visible ? implicitHeight : 0
                text: I18n.t("work.jumpNoteTip")
                onTriggered: if (actionsMenu.current()) root._jumpNotes()
            }
            AppMenuItem {
                visible: !sheetHeader.shortcutsFit && sheetHeader.ticketDiscussion
                height: visible ? implicitHeight : 0
                text: jumpDiscussion.tip
                onTriggered: if (actionsMenu.current()) root._jumpComment(jumpDiscussion.pending)
            }
            AppMenuItem {
                visible: !sheetHeader.shortcutsFit && docScroll.contentY > Theme.sp3xl
                height: visible ? implicitHeight : 0
                text: I18n.t("work.jumpTop")
                onTriggered: if (actionsMenu.current()) { root.focusDocument(); root._scrollTo(0); root._visit("top"); }
            }
            AppMenuItem {
                visible: root._isTicket && !!sheetHeader.externalUrl && !externalButton.visible
                height: visible ? implicitHeight : 0
                text: I18n.t("taskcard.openIn").arg(root._trackerName)
                onTriggered: if (actionsMenu.current()) AppController.openTaskExternal(root.taskId)
            }
            AppMenuItem {
                visible: relations.jira && !relations.localCopy
                height: visible ? implicitHeight : 0
                text: I18n.t("ticketForm.issueFields")
                onTriggered: if (actionsMenu.current()) relations.viewFields(root.task)
            }
            AppMenuItem {
                text: I18n.t("taskcard.copyId")
                onTriggered: if (actionsMenu.current()) AppController.copyTaskKey(crumbKey.text)
            }
            AppMenuItem {
                visible: root._isTicket && !!sheetHeader.externalUrl
                height: visible ? implicitHeight : 0
                text: I18n.t("taskdoc.copyExternal").arg(root._trackerName)
                onTriggered: if (actionsMenu.current()) {
                    AppController.copyToClipboard(sheetHeader.externalUrl);
                    AppController.showToast(I18n.t("md.link.copied"));
                }
            }
            AppMenuItem {
                objectName: "task-doc-copy-link"
                text: I18n.t(root._isTicket ? "taskdoc.copyLocalHint" : "taskdoc.copyLink")
                onTriggered: if (actionsMenu.current()) {
                    AppController.copyToClipboard(AppController.taskDeepLink(root.taskId));
                    AppController.showToast(I18n.t("taskdoc.linkCopied"));
                }
            }
        }
    }
    PopupSlot {
        id: statusOptions
        host: root
        factory: AppMenu {
            id: statusMenu
            Instantiator {
                model: AppController.statuses
                delegate: AppMenuItem {
                    required property var modelData
                    text: modelData.name
                    marked: modelData.id === root.task.status
                    note: modelData.id === root.task.status ? I18n.t("taskdoc.now") : ""
                    onTriggered: AppController.moveTaskTo(root.taskId, modelData.id, "")
                }
                onObjectAdded: (i, o) => statusMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => statusMenu.removeItem(o)
            }
        }
    }
    PopupSlot {
        id: priorityOptions
        host: root
        factory: AppMenu {
            id: priorityMenu
            Instantiator {
                model: ["P0", "P1", "P2", "P3"]
                delegate: AppMenuItem {
                    required property string modelData
                    text: modelData
                    marked: modelData === root.task.priority
                    onTriggered: AppController.setTaskPriority(root.taskId, modelData)
                }
                onObjectAdded: (i, o) => priorityMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => priorityMenu.removeItem(o)
            }
        }
    }
    Component { id: repeatTask; RepeatTaskDialog {} }
    PopupSlot {
        id: recurOptions
        host: root
        factory: AppMenu {
            id: recurMenu
            Instantiator {
                model: root._recurOptions
                delegate: AppMenuItem {
                    required property string modelData
                    objectName: modelData === "custom" ? "task-doc-recur-custom-row" : ""
                    text: modelData === "" ? I18n.t("taskdoc.repeat.none")
                        : modelData === "custom" ? I18n.t("recur.custom") : root._recurLabel(modelData)
                    marked: String(root.task.recurrence || "") === modelData
                    onTriggered: modelData === "custom" ? root.startCustomRecur() : root._setField("recurrence", modelData)
                }
                onObjectAdded: (i, o) => recurMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => recurMenu.removeItem(o)
            }
            AppMenuSeparator {}
            AppMenuItem {
                objectName: "task-doc-repeat-now"
                text: I18n.t("repeatTask.action")
                onTriggered: {
                    root.flush();
                    const dialog = repeatTask.createObject(root.Window.window.contentItem,
                                                           { taskId: root.taskId, owner: root._profileId }) as RepeatTaskDialog;
                    if (dialog) Qt.callLater(dialog.start);
                }
            }
        }
    }
    // + свойство: the empty properties, then the local layer's extras that
    // the sheets give no place at rest (DG-061): the plan and a link.
    property var ticketDialog: null
    Component {
        id: ticketDialogComponent
        TicketDialog {
            onOpenTask: id => root.internalLinkActivated("task", id)
        }
    }
    PopupSlot {
        id: addOptions
        host: root
        factory: AppMenu {
            id: addMenu
            objectName: "task-doc-add-menu"
            Instantiator {
                model: ["scheduled", "due", "priority", "labels", "tags", "recurrence", "estimate", "remind", "waiting", "plan", "link", "ticket"]
                delegate: AppMenuItem {
                    required property string modelData
                    objectName: "task-doc-add-" + modelData
                    visible: modelData === "plan" ? !(root._plan && root._plan.visible)
                           : modelData === "waiting" ? waitingQuestion.available && !waitingQuestion.link
                           : modelData === "ticket" ? AppController.mrRevision >= 0 && AppController.ticketSources(root.taskId).length > 0
                           : modelData === "link" ? true : !root._visible(modelData)
                    height: visible ? implicitHeight : 0
                    text: modelData === "waiting" ? I18n.t("waiting.pick") : I18n.t("taskdoc.add." + modelData)
                    onTriggered: {
                        if (modelData === "waiting") {
                            // Let the menu release its pointer and focus grab before
                            // opening the picker. The next frame may show a new task.
                            const task = root.taskId;
                            const profile = root._profileId;
                            Qt.callLater(() => {
                                if (root.opened && root.taskId === task && root._profileId === profile && !waitingQuestion.link)
                                    waitingQuestion.choose();
                            });
                            return;
                        }
                        if (modelData === "plan") { root.startPlan(); return; }
                        if (modelData === "link") { root.startLink("related"); return; }
                        if (modelData === "ticket") {
                            root.flush();
                            if (!root.ticketDialog) root.ticketDialog = ticketDialogComponent.createObject(root);
                            root.ticketDialog.start(root.taskId);
                            return;
                        }
                        if (modelData === "estimate") { root.openEstimate(); return; }
                        root._shown = root._shown.concat([modelData]);
                        if (modelData === "priority") {
                            const id = root.taskId;
                            const profile = root._profileId;
                            Qt.callLater(() => {
                                if (root.opened && root.taskId === id && root._profileId === profile)
                                    priorityOptions.showAt(priorityChip);
                            });
                        }
                        if (modelData === "tags") root.openTags(true);
                        if (modelData === "remind") Qt.callLater(remindChip.clicked);
                    }
                }
                onObjectAdded: (i, o) => addMenu.insertItem(i, o)
                onObjectRemoved: (i, o) => addMenu.removeItem(o)
            }
        }
    }

    // Both versions are local. Selecting one changes the editor only.
    component InputChoice: Loader {
        id: choice
        // The competing values live in the editor model. Only their
        // presentation needs to exist while there is a choice to make.
        required property var inputState
        active: !!choice.inputState?.conflict
        visible: active
        Layout.fillWidth: true
        function choose(other: bool) {
            const shown = choice.inputState, serial = root._openSerial;
            root.flush();
            if (root._sameCard(serial)) AppController.resolveTaskInput(root.taskId, shown, other);
        }
        sourceComponent: ColumnLayout {
            spacing: Theme.spXs
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                text: I18n.t("local.input.second")
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                text: String(choice.inputState.other || I18n.t("local.input.empty"))
            }
            Flow {
                Layout.fillWidth: true
                spacing: Theme.spSm
                PillButton {
                    text: I18n.t("local.input.current")
                    onClicked: choice.choose(false)
                }
                PillButton {
                    objectName: choice.objectName + "-use"
                    text: I18n.t("local.input.other")
                    onClicked: choice.choose(true)
                }
            }
        }
    }

    component TextStop: Item {
        required property MdBlockEditor target
        Layout.preferredHeight: 0
        Layout.preferredWidth: 0
        activeFocusOnTab: true
        onActiveFocusChanged: if (activeFocus) {
            root._passingThrough = true;
            target.focusEditor();
        }
    }

    component DescriptionViewport: Item {
        readonly property alias reader: markdown
        clip: root._descFolded
        MdBlockEditor {
            id: markdown
            objectName: "task-doc-tracker-body"
            editorViewport: root._descFolded ? parent : docScroll
            anchors.left: parent.left
            anchors.right: parent.right
            height: markdown.contentHeight
            scrolls: false
            text: root._descShown
            // The whole text's height, kept for while
            // it is drawn folded without its pictures.
            onContentHeightChanged: if (markdown.text === root._descFull) descMeasure.restart()
            readOnly: true
            quietCode: true
            noteType: true
            headingRules: false
            wholeDocument: true
            rich: true
            imageTaskId: root._isTicket ? root.taskId : ""
            imageOrder: root._imageOrder
            tailRoom: false
            menuTitle: I18n.t("taskdoc.fromTracker").arg(root._badge.name || root._ticket.provider || "")
            onInternalLinkActivated: (kind, target) => root.internalLinkActivated(kind, target)
        }
        // The folded text fades into the page.
        Rectangle {
            visible: root._descFolded
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Theme.px(48)
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.withAlpha(Theme.bg, 0) }
                GradientStop { position: 1; color: Theme.bg }
            }
        }
    }

    component TaskText: TaskTextBuffer {
        id: textArea
        loading: root._loading
        scrolls: false
        // docScroll already clips this column. Clipping again at full text
        // height would make Qt build glyphs for every offscreen paragraph.
        editorViewport: docScroll
        tailRoom: false
        ghostCaret: docFocus.activeFocus && textArea === root._currentText && textArea.source.length > 0
        wholeDocument: true
        onModified: {
            if (dirty) root._visit(textArea === personalNotes ? "notes" : "body");
            saveTimer.restart();
        }
        onEscaped: root.close()
        onInternalLinkActivated: (kind, target) => root.internalLinkActivated(kind, target)
        onBlockKey: (event) => {
            const isTab = event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab;
            if (!isTab) {
                if (event.key !== Qt.Key_Shift) root._passingThrough = false;
                return;
            }
            const forward = event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier);
            if ((event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                || root._tabIndents(textArea.editor, forward)) return;
            root._tabWithin(forward);
            event.accepted = true;
        }
    }

    // "3 готово · 5 в работе · 11 осталось": words, no colours.
    readonly property string _checkSummary: {
        if (!smartList.totalCount) return "";
        if (!smartList.closedCount && !smartList.progressCount)
            return I18n.t("taskdoc.block.left").arg(smartList.totalCount);
        const bits = [I18n.t("taskdoc.block.done").arg(I18n.t("taskdoc.smart.count")
                        .arg(smartList.doneCount).arg(smartList.totalCount))];
        if (smartList.progressCount > 0) bits.push(I18n.t("taskdoc.block.progress").arg(smartList.progressCount));
        if (smartList.closedCount > smartList.doneCount)
            bits.push(I18n.t("ticket.smart.skipped").arg(smartList.closedCount - smartList.doneCount));
        return bits.join(" · ");
    }
    // "○ CI идёт", "● CI упал": the column's summary and the narrow line.
    readonly property string _ciShort: root._ciState === "running" ? I18n.t("ci.state.running")
                                     : root._ciState.length > 0 ? root._ciWords : ""

    component SectionDivider: Rectangle {
        Layout.fillWidth: true
        Layout.topMargin: root._short ? Theme.spMd : Theme.sp2xl
        implicitHeight: 1
        color: Theme.border
    }
    component SectionHead: RowLayout {
        id: sh
        property string title: ""
        property string summary: ""
        property bool collapsible: false
        property bool expanded: true
        signal toggled()
        default property alias extra: shExtra.data
        Layout.fillWidth: true
        Layout.topMargin: root._short ? Theme.spXl : Theme.sp2xl
        Layout.bottomMargin: Theme.spMd
        spacing: Theme.spMd
        Text {
            objectName: "task-section-title"
            Layout.minimumWidth: 0
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: sh.title + (sh.collapsible ? (sh.expanded ? "  ▾" : "  ▸") : "")
            textFormat: Text.PlainText
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsLg
            font.weight: Theme.fwHeading
            Accessible.role: Accessible.Heading
            Accessible.name: sh.title
            font.underline: sectionClick.hovered || sectionClick.keyboardFocused
            ClickArea {
                id: sectionClick
                objectName: sh.objectName + "-toggle"
                visible: sh.collapsible
                label: sh.title
                tip: I18n.t(sh.expanded ? "taskdoc.comments.hide" : "taskdoc.comments.show")
                onActivated: sh.toggled()
            }
        }
        Text {
            objectName: "task-section-summary"
            Layout.minimumWidth: 0
            wrapMode: Text.Wrap
            visible: sh.summary.length > 0
            text: sh.summary
            textFormat: Text.PlainText
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsXs
            font.features: Theme.tabularNums
        }
        RowLayout {
            id: shExtra
            visible: shExtra.children.length > 0
            spacing: Theme.spMd
        }
    }

    // A quiet line over a section (Pick-Expanded, Pick-Edit): its name in
    // muted 12, a note, and one action on the right; a hairline under it.
    component SectionLine: Item {
        id: sl
        property string title: ""
        property string note: ""
        property string action: ""
        property string actionName: ""
        property bool ruled: true
        signal actionActivated()
        Layout.fillWidth: true
        implicitHeight: slRow.implicitHeight + 2 * Theme.spSm
        RowLayout {
            id: slRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spMd
            Text {
                text: sl.title
                textFormat: Text.PlainText
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Item { Layout.fillWidth: true }
            Text {
                visible: sl.note.length > 0
                Layout.maximumWidth: slRow.width * 0.7
                text: sl.note
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Text {
                objectName: sl.actionName
                visible: sl.action.length > 0
                textFormat: Text.PlainText
                text: sl.action
                color: slCA.hovered || slCA.keyboardFocused ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.underline: slCA.hovered
                ClickArea {
                    id: slCA
                    objectName: sl.actionName + "-area"
                    label: sl.action
                    showTip: false
                    onActivated: sl.actionActivated()
                }
            }
        }
        Rectangle {
            visible: sl.ruled
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Theme.border
        }
    }

    // "Читать целиком · ещё 2 экрана ↓": a button that is only its words.
    // A dashed hairline ("Конец описания") painted once on Canvas.
    component DashedRule: Canvas {
        id: dr
        implicitHeight: 1
        readonly property color ruleColor: Theme.borderStrong
        onWidthChanged: requestPaint()
        onRuleColorChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const seg = Theme.spXs;
            const gap = Theme.spXs;
            ctx.fillStyle = dr.ruleColor;
            for (let x = 0; x < width; x += seg + gap) {
                ctx.fillRect(x, 0, Math.min(seg, width - x), 1);
            }
        }
    }

    // The CI's mark, as the card's: a ring while it runs, a dot when it
    // passed — both muted — and the danger's dot when it failed.
    component CiMark: Rectangle {
        readonly property bool ring: root._ciState === "running" || root._ciState === "unknown"
        readonly property color ink: root._ciState === "failed" ? Theme.danger : Theme.textMuted
        width: Theme.px(7)
        height: Theme.px(7)
        radius: width / 2
        color: ring ? "transparent" : ink
        border.width: ring ? 1.5 : 0
        border.color: ink
        Accessible.ignored: true
    }

    // A section of the properties column (Pick-SideOpen): its heading folds
    // it (click or Space), folded it is one line with its summary; what it
    // holds starts past the heading's chevron. No hairlines between them.
    component SideBlock: ColumnLayout {
        id: sb
        property string kind: ""
        property string title: ""
        property string summary: ""
        property color summaryColor: Theme.textMuted
        default property alias content: sbBody.data
        readonly property alias actionHost: sbHeaderActions
        readonly property bool open: root.isOpen(sb.kind)
        Layout.fillWidth: true
        Layout.bottomMargin: sb.open ? Theme.px(26) : Theme.spLg
        spacing: 0
        TaskBlockHead {
            Layout.fillWidth: true
            kind: sb.kind
            title: sb.title
            summary: sb.summary
            summaryColor: sb.summaryColor
            compact: true
            open: sb.open
            onToggled: root.toggleBlock(sb.kind)
            RowLayout { id: sbHeaderActions; visible: children.length > 0 && sb.open; spacing: 0 }
        }
        ColumnLayout {
            id: sbBody
            objectName: "task-block-body-" + sb.kind
            visible: sb.open
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            Layout.leftMargin: Theme.px(12)
            spacing: Theme.spMd
        }
    }

    // "Ветка" in the column's label column (64 px).
    component SideLabel: Text {
        Layout.preferredWidth: Theme.px(64)
        Layout.alignment: Qt.AlignTop
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        elide: Text.ElideRight
    }
    // Its value: text, underlined when it is a link.
    component SideValue: Text {
        id: sv
        property string value: ""
        property string link: ""
        property bool mono: false
        Layout.fillWidth: true
        text: sv.value
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Theme.text
        font.family: sv.mono ? Theme.fontMono : Theme.fontUi
        font.pixelSize: sv.mono ? Theme.fsXs : Theme.fsSm
        font.underline: sv.link.length > 0
        ClickArea {
            enabled: sv.link.length > 0
            label: sv.value
            onActivated: AppController.openExternalLink(sv.link)
        }
    }

    // Icon buttons retain a named target and shortcut in keyboard and mouse tips.
    component HeadButton: Rectangle {
        id: hb
        property bool iconOnly: false
        property string icon: ""
        property string text: ""
        property string keyText: ""
        property string tip: ""
        signal activated()
        implicitWidth: Math.max(Theme.px(root._miniHeader ? 24 : 30), hbRow.implicitWidth + 2 * Theme.spSm)
        implicitHeight: Theme.px(30)
        radius: Theme.radiusMd
        color: hbCA.hovered ? Theme.panel2 : "transparent"
        border.width: hbCA.keyboardFocused ? 1 : 0
        border.color: Theme.focusRing
        Row {
            id: hbRow
            anchors.centerIn: parent
            spacing: Theme.spSm
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: hb.icon
                size: Theme.iconSize
                color: hbCA.hovered ? Theme.text : Theme.textMuted
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: hb.text
                visible: !hb.iconOnly
                color: hbCA.hovered ? Theme.text : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
            }
            Text {
                visible: !root._shortHeader && Style.keyHints && hb.keyText.length > 0
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: hb.keyText
                color: Theme.textDim
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsXs
            }
        }
        ClickArea {
            id: hbCA
            objectName: hb.objectName + "-area"
            label: hb.text
            tip: hb.tip || (hb.iconOnly ? [hb.text, hb.keyText].filter(Boolean).join("  ") : "")
            showTip: hb.iconOnly || hb.tip.length > 0
            onActivated: hb.activated()
        }
    }

    // The (i) beside "Описание": why the tracker's text takes no typing
    // (APP-313/314), and where the first tracker text's coach mark hangs.
    component WhyMark: Rectangle {
        objectName: "task-doc-tracker-why"
        width: Theme.px(15)
        height: Theme.px(15)
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: whyCA.hovered ? Theme.textMuted : Theme.borderStrong
        // The "i" drawn, not set: a glyph sits on the font's baseline and
        // came out low and to one side.
        Column {
            anchors.centerIn: parent
            spacing: Math.max(1, Math.round(parent.height * 0.08))
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(2, Math.round(parent.parent.width * 0.14))
                height: width
                radius: width / 2
                color: whyCA.hovered ? Theme.text : Theme.textDim
            }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(2, Math.round(parent.parent.width * 0.12))
                height: Math.round(parent.parent.height * 0.36)
                radius: width / 2
                color: whyCA.hovered ? Theme.text : Theme.textDim
            }
        }
        ClickArea {
            id: whyCA
            label: root._fieldAccess.detail || I18n.t("taskdoc.fromTracker.readOnly").arg(root._trackerName)
            onActivated: {
                if (root._fieldAccess.row) root.openFieldSettings();
                else QQC.ToolTip.show(label, 6000);
            }
        }
        // The first tracker text opened (coach mark): whose text this is,
        // then where the user's own goes.
        CoachMarkHost {
            markId: "trackerText"
            inPanel: true
            when: root.opened && trackerHead.visible && !root._canEdit && !root._trackerOff
                  && String(AppController.coachMark.taskId || "") === root.taskId
            sourceComponent: TrackerTextCoachmark {
                hint: AppController.coachMark
                headAnchor: trackerHead
                notesAnchor: myNotesHead
            }
        }
    }

    component RemainingSteps: QuietButton {
        readonly property var previous: WorkContext.savedStep(checklist.items, root._returnMark)
        readonly property var nextStep: previous || checklist.items.find(t => !t.done) || null
        readonly property bool inView: beforeNotes.visible && beforeNotes.y >= docScroll.contentY
            && beforeNotes.y + beforeNotes.height <= docScroll.contentY + docScroll.height
        readonly property string counter: I18n.count(root._unfinished, "taskdoc.stepsLeft")
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: Theme.spSm
        Layout.maximumWidth: root._sideShown ? root._sideW - 2 * root._sideInset : root._lineWidth
        verticalAlignment: Text.AlignVCenter
        Layout.minimumHeight: Theme.px(26)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: !inView && nextStep ? I18n.t("work.next").arg(nextStep.text) : counter
        actionTip: [counter, nextStep ? nextStep.text : I18n.t("work.jumpStepsTip")].join(" · ")
        onActivated: root._jumpSteps(!!previous)
    }
    component PublishHint: Text {
        visible: root._confirmStatus
        Layout.fillWidth: true
        Layout.leftMargin: Theme.spLg
        Layout.rightMargin: Theme.spLg
        Layout.topMargin: Theme.spSm
        text: I18n.t("taskdoc.statusConfirm").arg(root._badge.name || root._ticket.provider || "")
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        color: Theme.textMuted
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
    }

    component DoneButton: PillButton {
        Layout.minimumWidth: 0
        // A control takes Tab itself: without these it left the document for
        // the sidebar (VERIFY-A-1).
        Keys.onTabPressed: (e) => { root._tabWithin(true); e.accepted = true; }
        Keys.onBacktabPressed: (e) => { root._tabWithin(false); e.accepted = true; }
        text: I18n.t(IntegrationActivity.taskCompletionKey(root.task, root._done, false))
        actionHint: root._isTicket ? text + "\n" + IntegrationActivity.columnHint(root._ticket, root._connection) : ""
        enabled: !root._statusLock
        shortcutId: "task.done"
        keyHint: root._sideShown || root._lineWidth >= Theme.px(224) ? root._keyOf("task.done") : ""
        // The user may be here only to read a ticket. Keep completion
        // distinct and reachable without suggesting a default submission.
        primary: false
        // A double click is one Done, not Done and back (IDIOT-DOC-20).
        onClicked: {
            const now = Date.now();
            if (now - root._doneClickAt < 500) return;
            root._doneClickAt = now;
            root.toggleCompletion();
        }
    }
    // A chip whose value is typed: a click turns it into a field.
    component TextChip: PropertyChip {
        id: tc
        signal committed(string text)
        property bool _editing: false
        property string _initial: ""
        property string _taskId: ""
        property string _profile: ""
        function finishEdit() {
            if (!tc._editing) return;
            tc._editing = false;
            if (tc._initial === tcField.text || tc._taskId !== root.taskId || tc._profile !== AppController.activeProfileId) return;
            tc.committed(tcField.text);
        }
        property bool externalEditor: false
        signal openRequested()
        onClicked: {
            if (tc.externalEditor) { tc.openRequested(); return; }
            tc._taskId = root.taskId;
            tc._profile = AppController.activeProfileId;
            tc._initial = tc.value;
            tc._editing = true;
            tcField.text = tc.value;
            tcField.forceActiveFocus();
            tcField.selectAll();
        }
        DesktopField {
            id: tcField
            visible: tc._editing
            anchors.fill: parent
            leftPadding: Theme.spMd
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            color: Theme.text
            background: Rectangle { radius: Theme.radiusMd; color: Theme.panel2; border.color: Theme.focusRing; border.width: 1 }
            onAccepted: { tc.finishEdit(); root.focusDocument(); }
            onActiveFocusChanged: if (!activeFocus) tc.finishEdit()
            // Hidden, the field kept the keyboard: what was typed went
            // nowhere and Esc no longer closed the document (IDIOT-DOC-6).
            Keys.onEscapePressed: (e) => { tc._editing = false; root.focusDocument(); e.accepted = true; }
            Keys.onReturnPressed: (e) => { tcField.accepted(); e.accepted = true; }
            Keys.onEnterPressed: (e) => { tcField.accepted(); e.accepted = true; }
        }
    }
    // A date chip: typed words ("завтра 15:00", "пт"), read like the input.
    component DateChip: TextChip {
        property string field: ""
        onCommitted: (text) => root._applyDate(field, text)
    }
}
