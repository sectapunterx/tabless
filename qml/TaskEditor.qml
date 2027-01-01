pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Dialogs
import TodoCpp
import "PopupStack.js" as PopupStack
import "TaskDates.js" as TaskDates

Popup {
    PopupArrival { popup: root }
    id: root
    modal: true
    focus: true
    // Esc and a click on the backdrop go through requestClose(), which asks
    // before throwing edits away (TASKS-9); Qt's own close-on-Escape would
    // drop them without a word.
    readonly property bool topLayer: root.opened && PopupStack.isTopmost(root, Overlay.overlay)
    closePolicy: Popup.NoAutoClose
    padding: 0
    // Wide enough for a description to be read, wider still while it is
    // expanded for writing; never taller than the window, with the body
    // scrolling between a fixed header and footer.
    width: Math.min(Theme.px(descExpanded ? 960 : 716), _maxW)
    height: Math.min(implicitHeight, _maxH)
    readonly property real _maxW: Theme.popupWidth(Theme.px(960), Overlay.overlay)
    readonly property real _maxH: Theme.popupHeight(Theme.px(1600), Overlay.overlay)
    readonly property bool narrow: width < Theme.px(530)
    readonly property real _gutter: narrow ? Theme.spLg : Theme.inset

    // Dimmed backdrop so the underlying app stays visible behind the popup.
    Overlay.modal: ModalScrim {}
    // A press beside the editor (APP-126); see PopupStack.js.
    Overlay.onPressed: if (root.topLayer && PopupStack.pressedOutside(root, AppController.lastPressGlobalPos())) root.requestClose()

    property var draft: ({})
    // What the fields held when the editor opened; anything else is an edit.
    property string _baseline: ""
    // Why the last Save did not go through, shown above the footer.
    property string _error: ""
    readonly property bool _archived: !!(root.draft && root.draft.archived)
    property bool isNew: false
    // Shown when opened via Ctrl+N inside the app: lets the user switch back
    // to Quick Capture while keeping what they typed.
    property bool canSwitchToQuick: false
    property var _beside: null
    signal switchToQuickRequested(string text, string statusId, string pickedProfileId, var options)
    // The "seen this before" hint under the description was clicked (APP-159).
    signal seenBeforeActivated(var hit)
    // Ctrl+click on a note, a task, a tag in the drawn description.
    signal descLinkActivated(string kind, string target)
    // "edit" | "preview" for the description. Starts on edit — the editor is
    // where you go to change things.
    // Both kept across opens: whoever likes Details open, or writes long
    // descriptions, should not have to ask again for every task.
    property bool detailsOpen: false
    property bool descExpanded: false
    readonly property bool compact: _maxH < Theme.px(720)
    readonly property real _descMinH: compact && !descExpanded ? Theme.px(84) : Theme.px(120)
    readonly property real _descMaxH: descExpanded ? Math.max(280, _maxH - 360) : 280
    // A closed Details says what it holds.
    readonly property string _detailsSummary: {
        const parts = [];
        if (branchField.text.length) parts.push("⎇ " + branchField.text);
        if (recurBox.currentIndex > 0) parts.push("↻ " + recurBox.currentText);
        if (estimateField.text.length) parts.push(estimateField.text + " min");
        const labels = root.labelsFromText(labelsField.text);
        if (labels.length) parts.push(labels.join(", "));
        if (somedayBox.checked) parts.push(I18n.t("editor.someday"));
        return parts.join("  ·  ");
    }
    // The task's files, as chips. An existing task attaches and detaches on
    // the stored task at once (each its own undo step, like a drag on the
    // board); a new one keeps them here until Create.
    property var _attachments: []
    property int _fileOwner: 0
    AttachmentImport { id: draftImport }

    function _refreshAttachments() {
        if (!root.isNew && root._originalId.length > 0)
            root._attachments = AppController.taskAttachments(root._originalId);
    }
    // File URLs from the picker, a drop or the clipboard.
    function attachUrls(urls) {
        if (!urls || urls.length === 0) return 0;
        const list = [];
        for (let i = 0; i < urls.length; ++i) list.push(urls[i]);
        if (!root.isNew && root._originalId.length > 0) {
            const n = AppController.attachFilesToTask(root._originalId, list, true);
            root._refreshAttachments();
            return n;
        }
        const owner = root._fileOwner;
        return draftImport.read(list, false, false, added => {
            if (owner !== root._fileOwner) return false;
            const next = root._attachments.slice();
            for (let j = 0; j < added.length; ++j) {
                if (!next.some(a => a.id === added[j].id)) next.push(added[j]);
            }
            root._attachments = next;
            return true;
        });
    }
    function removeAttachment(attachmentId) {
        if (!root.isNew && root._originalId.length > 0) {
            AppController.removeTaskAttachment(root._originalId, attachmentId);
            root._refreshAttachments();
            return;
        }
        root._attachments = root._attachments.filter(a => a.id !== attachmentId);
    }
    // Ctrl+V in the description with a file or an image on the clipboard: the
    // file is stored and linked where the caret is, as markdown. Returns false
    // when the clipboard holds nothing to attach, so the paste stays a paste.
    function pasteAttachment(field) {
        if (!AppController.clipboardHasAttachment()) return false;
        const files = AppController.clipboardAttachmentUrls();
        if (files.length > 0) {
            const owner = root._fileOwner, text = field.text;
            const start = field.selectionStart, end = field.selectionEnd;
            draftImport.read(files, true, false, added => {
                if (owner !== root._fileOwner || !field || field.text !== text) return false;
                field.select(start, end);
                return root._insertPastedFiles(field, added);
            });
            return true;
        }
        return root._insertPastedFiles(field, AppController.importClipboardAttachments());
    }
    function _insertPastedFiles(field: var, added: var): bool {
        if (added.length === 0) return true;
        const refs = added.map(a => a.ref).join("\n\n");
        field.remove(field.selectionStart, field.selectionEnd);
        // A pasted .csv / .xlsx is a table (APP-315), which has to start and
        // end on lines of its own.
        const pos = field.cursorPosition;
        const text = field.text;
        let before = "";
        if (pos > 0 && text.charAt(pos - 1) !== "\n") before = "\n\n";
        else if (pos > 1 && text.charAt(pos - 2) !== "\n") before = "\n";
        const after = pos < text.length && text.charAt(pos) !== "\n" ? "\n\n" : "";
        field.insert(pos, before + refs + after);
        return true;
    }

    // Undo from the toast puts a detached file back on the stored task.
    // Held as a var: Qt 6.9's qmllint reads the TaskModel type as not a QObject.
    readonly property var _taskModel: AppController.tasks
    Connections {
        target: root._taskModel
        enabled: root.opened && !root.isNew
        function onDataChanged() { root._refreshAttachments() }
    }

    FileDialog {
        id: attachDialog
        fileMode: FileDialog.OpenFiles
        title: I18n.t("att.dialog.title")
        onAccepted: root.attachUrls(selectedFiles)
    }

    // Original id at the moment of opening the editor. Used so that even if
    // the user edits idField, AppController can find and rename the existing
    // row instead of inserting a duplicate.
    property string _originalId: ""
    // The profile the editor was opened in: the task lives there, and what is
    // saved or deleted here goes there, whatever profile is active by then
    // (PRES-1).
    property string _profileId: ""
    // A new task's profile (A5-14, A5-21): the one picked in the header, or
    // the one a "+Name" in the title names; the one it was opened in by
    // default. Saving goes there, as quick capture's picker does.
    property string _pickedProfileId: ""
    property string _titleProfileId: ""
    property bool _literalTitle: false
    property bool _hasTitleSyntax: false
    // The priority a "p1" in a new task's title will give, shown in the box
    // until the box is picked by hand (EYE-10: chip P1, box still P2).
    property string _titlePriority: ""
    property bool _priorityPicked: false
    property var _newChecklist: []
    property int _checklistRev: 0
    function _checklistModelRows() {
        const rows = [];
        for (let i = 0; i < root._newChecklist.length; i++) {
            const idx = i;
            rows.push({
                label: root._newChecklist[i],
                remove: function () {
                    const next = root._newChecklist.slice();
                    next.splice(idx, 1);
                    root._newChecklist = next;
                    root._checklistRev++;
                }
            });
        }
        return rows;
    }
    readonly property string _targetProfileId: root._titleProfileId || root._pickedProfileId || root._profileId
    TaskColumns {
        id: workflow
        profileId: root._targetProfileId
        watching: root.visible
    }
    readonly property string _targetProfileName: {
        const p = AppController.profileById(root._targetProfileId);
        return p && p.name ? p.name : "";
    }
    // Takes the "+Name" out of the title: it said where, not what.
    function _cutTitleProfile() {
        if (root._literalTitle) return "";
        const p = AppController.captureParse(titleField.text || "", new Date(), []);
        const marks = p.marks || [];
        for (let i = 0; i < marks.length; i++) {
            if (marks[i].kind !== "profile") continue;
            const raw = titleField.text;
            titleField.text = (raw.slice(0, marks[i].start) + " " + raw.slice(marks[i].end)).replace(/\s+/g, " ").trim();
            return p.profileId || "";
        }
        return "";
    }
    function _chooseProfile(id) {
        const raw = titleField.text;
        const read = AppController.captureParse(raw, new Date(), [], "", root._literalTitle);
        if (read.profileStart >= 0 && (read.profileAmbiguous || read.profileId !== id))
            titleField.remove(read.profileStart, read.profileEnd);
        root._pickedProfileId = id;
        root._refreshTitleChips();
    }
    function _backToOwnProfile() {
        if (root._profileId && AppController.activeProfileId !== root._profileId)
            AppController.activeProfileId = root._profileId;
    }

    // ── Mirrored tracker issue (HEAP-117) ──
    // Empty for a locally-created task, which is what the strip keys off.
    readonly property var _ticket: (root.draft && root.draft.ticket) ? root.draft.ticket : ({})
    readonly property bool _isTicket: !!(root._ticket.provider)
    readonly property var _badge: root._isTicket
        ? (AppController.providerBadges[root._ticket.provider] || ({}))
        : ({})
    // A field both heap and the tracker changed since the last sync (audit
    // INT-4). Resolving it hides the panel for the rest of this dialog.
    property bool _conflictResolved: false
    readonly property bool _hasConflict: root._isTicket && !!root._ticket.conflict && !root._conflictResolved
    // The tracker's side of each conflicting field, as label/value pairs.
    readonly property var _conflictRows: {
        if (!root._hasConflict) return [];
        const t = root._ticket;
        const fields = t.conflicts || [];
        const out = [];
        for (let i = 0; i < fields.length; ++i) {
            const f = fields[i];
            if (f === "title") out.push({ label: I18n.t("ticket.conflict.title"), value: String(t.remoteTitle || "") });
            else if (f === "body") out.push({ label: I18n.t("ticket.conflict.body"), value: String(t.remoteBody || "") || "—" });
            else if (f === "priority") out.push({ label: I18n.t("ticket.conflict.priority"), value: String(t.remotePriority || "") });
            else if (f === "status") {
                const names = root.statusNames();
                const at = root.statusList().indexOf(String(t.remoteColumn || ""));
                out.push({ label: I18n.t("ticket.conflict.status"),
                           value: (at >= 0 ? names[at] : String(t.remoteColumn || ""))
                                  + (t.remoteStatus ? " (" + t.remoteStatus + ")" : "") });
            }
        }
        return out;
    }
    // Put the tracker's values in the fields (so Save keeps them) and on the
    // stored card, in one undoable step.
    function _takeTrackerVersion() {
        const t = root._ticket;
        const fields = t.conflicts || [];
        if (fields.indexOf("title") >= 0 && String(t.remoteTitle || "").length > 0) titleField.text = t.remoteTitle;
        if (fields.indexOf("body") >= 0) descField.text = String(t.remoteBody || "");
        if (fields.indexOf("priority") >= 0 && String(t.remotePriority || "").length > 0)
            priBox.currentIndex = Math.max(0, ["P0", "P1", "P2", "P3"].indexOf(t.remotePriority));
        if (fields.indexOf("status") >= 0) {
            const at = root.statusList().indexOf(String(t.remoteColumn || ""));
            if (at >= 0) workflow.choose(workflow.ids[at]);
        }
        AppController.resolveTrackerConflict(root._originalId, true);
        root._conflictResolved = true;
    }

    // What happened to this task (APP-165). Read on open and whenever the
    // controller says this task gained an event; never written from here.
    property bool historyOpen: false
    property int _historyRev: 0
    readonly property var _history: root._originalId && root._historyRev >= 0
        ? AppController.taskHistory(root._originalId) : []
    // The list as the fold shows it: worked out here, so the delegates only
    // read their own row.
    readonly property var _historyRows: root._history.map(e => ({ when: root._historyWhen(e.at), text: root._historyText(e) }))
    function _historyWhen(at) {
        return I18n.fmtDateTime(at, "weekdayDay");
    }
    function _statusName(id) {
        const at = root.statusList().indexOf(String(id || ""));
        return at >= 0 ? root.statusNames()[at] : String(id || "—");
    }
    function _historyText(e) {
        const v = (s) => String(s || "").length > 0 ? String(s) : "—";
        let line;
        switch (e.kind) {
        case "created":   return I18n.t(e.sync ? "history.pulled" : "history.created");
        case "pushed":    return I18n.t("history.pushed").arg(root._statusName(e.to));
        case "status":    line = I18n.t("history.status").arg(root._statusName(e.from)).arg(root._statusName(e.to)); break;
        case "title":     line = I18n.t("history.title").arg(v(e.from)).arg(v(e.to)); break;
        case "priority":  line = I18n.t("history.priority").arg(v(e.from)).arg(v(e.to)); break;
        case "due":       line = I18n.t("history.due").arg(v(e.from)).arg(v(e.to)); break;
        case "scheduled": line = I18n.t("history.scheduled").arg(v(e.from)).arg(v(e.to)); break;
        case "profile":   line = I18n.t("history.profile").arg(v(e.from)).arg(v(e.to)); break;
        default:          line = String(e.kind);
        }
        return e.sync ? I18n.t("history.viaTracker").arg(line) : line;
    }

    Connections {
        target: AppController

        function onTaskHistoryChanged(taskId) {
            if (taskId === root._originalId) root._historyRev++;
        }
    }

    function showFor(initialDraft: var, initialProfileId: var, options: var) {
        root._fileOwner++;
        _conflictResolved = false;
        historyOpen = false;
        _historyRev++;
        draft = initialDraft || {};
        isNew = !!draft._isNew;
        root._literalTitle = root.isNew && !!(options && options.literal);
        root._beside = root.isNew ? ((options && options.beside) || draft._beside || null) : null;
        focusOffer.skipped = !!(options && options.skipFocus);
        _originalId = isNew ? "" : (draft.id || "");
        _newChecklist = [];
        _checklistRev++;
        if (checklistAddField) checklistAddField.text = "";
        // Opening a card a sync brought in is seeing it (APP-180).
        if (_originalId.length > 0) AppController.markTaskSeen(_originalId);
        _profileId = AppController.activeProfileId;
        _pickedProfileId = initialProfileId || "";
        _titleProfileId = "";
        // New tasks: leave idField empty. The final id is
        // assigned on save. Edit: pre-fill with existing id (editable).
        idField.text = isNew ? "" : (draft.id || "");
        titleField.text = draft.title || "";
        descField.text = draft.desc || "";
        priBox.currentIndex = Math.max(0, ["P0", "P1", "P2", "P3"].indexOf(draft.priority || "P2"));
        _priorityPicked = false;
        branchField.text = draft.branch || "";
        // Each datetime has its own clock flag (schema v10): a date-only
        // deadline next to a timed schedule stays date-only.
        deadlineField.text = formatWhen(draft.dueAt, draft.dueHasTime);
        scheduledField.text = formatWhen(draft.scheduledAt, draft.scheduledHasTime);
        // A saved deadline-only task must stay off the plan on an unrelated edit.
        sameTime.checked = isNew && scheduledField.text.length === 0;
        root._refreshDeadlinePreview();
        labelsField.text = labelsToText(draft.labels);
        estimateField.text = draft.estimateMinutes > 0 ? String(draft.estimateMinutes) : "";
        somedayBox.checked = !!draft.someday;
        recurBox.setRecurrence(draft.recurrence || "");
        _attachments = isNew ? AppController.describeAttachments(draft.attachments || [])
                             : AppController.taskAttachments(draft.id || "");
        _error = "";
        discardPrompt.close();
        remind.reset();
        remind.rejected = options && options.rejected || [];
        if (options) {
            remind.refresh();
            remind.dismissed = !!options.dismissed;
            remind.restoreChoice(options.choice || "");
            if (options.priority) {
                priBox.currentIndex = Math.max(0, ["P0", "P1", "P2", "P3"].indexOf(options.priority));
                root._priorityPicked = true;
            }
        }
        _refreshTitleChips();
        const initialStatus = root._targetProfileId === root._profileId ? draft.status : "";
        workflow.reset(options && options.status || initialStatus || "");
        // A line already typed in quick capture belongs to the user. It
        // still needs saving even before the next character in this form.
        _baseline = (root.isNew && options && String(options.text || "").trim()) ? "" : _snapshot();
        open();
        // Keyboard-first: Ctrl+N and type. Nothing had focus, so whatever was
        // typed before reaching for the mouse went nowhere and the task was
        // saved without a title. Focus lands now, not after the enter
        // transition, so the first keystroke is not lost either. An existing
        // task opens with the caret at the end of its title.
        titleField.forceActiveFocus();
        if (isNew && titleField.text.length === 0) titleField.selectAll();
        else titleField.cursorPosition = titleField.text.length;
        // Kick a one-shot PR/state refresh for this task's branch across all
        // watched repos. Result lands on TaskModel via repoStateUpdated and
        // chips on the underlying TaskCard update without re-opening.
        if (draft.id && !isNew) AppController.refreshGitForTaskBranch(draft.id);
    }

    function _requestSwitchToQuick() {
        if (discardPrompt.visible || !root.isNew || !root.opened) return;
        if (idField.text || deadlineField.text || scheduledField.text || labelsField.text
                || estimateField.text || somedayBox.checked || recurBox.value() || root._attachments.length
                || root._newChecklist.length || checklistAddField.text.trim()) {
            discardPrompt.switching = true;
            discardPrompt.open();
            return;
        }
        root._carryToQuick();
    }

    function _carryToQuick() {
        const head = titleField.text;
        const body = descField.text;
        const carry = body.length > 0 ? (head + "\n" + body) : titleField.text;
        const st = workflow.selected;
        const prof = root._pickedProfileId;
        const options = {choice: remind.choosing ? remind.choiceKey() : "", rejected: remind.rejected, literal: root._literalTitle,
                         skipFocus: focusOffer.skipped, dismissed: remind.dismissed, branch: branchField.text, beside: root._beside,
                         priority: root._priorityPicked ? priBox.currentText : ""};
        root.close();
        root.switchToQuickRequested(carry, st, prof, options);
    }

    function _selectedStatusCategory() {
        const st = workflow.columns[statusBox.currentIndex];
        return st && st.category ? String(st.category) : "todo";
    }

    function _setDueDays(days) {
        const base = AppController.today || new Date();
        const d = new Date(base.getFullYear(), base.getMonth(), base.getDate() + days);
        deadlineField.text = root.formatDate(d);
        root._refreshDeadlinePreview();
    }

    function _setDueNextWeek() {
        const base = AppController.today || new Date();
        const delta = ((8 - base.getDay()) % 7) || 7;
        root._setDueDays(delta);
    }

    // Everything the user can change, as one comparable string.
    function _snapshot() {
        return JSON.stringify([idField.text, titleField.text, descField.text, workflow.owner, workflow.selected,
                               priBox.currentIndex, branchField.text, deadlineField.text, scheduledField.text, sameTime.checked,
                               labelsField.text, estimateField.text, somedayBox.checked, recurBox.value(),
                               root._literalTitle, root._newChecklist, checklistAddField.text,
                               // An existing task's files are saved as they are attached.
                               root.isNew ? root._attachments.map(a => a.id) : []]);
    }
    function isDirty() {
        return root.opened && root._snapshot() !== root._baseline;
    }

    // Esc and the backdrop. Clean: close. Edited: ask, keyboard first —
    // Enter saves, Ctrl+D discards, Esc keeps editing.
    function requestClose() {
        if (discardPrompt.opened) return;
        if (!root.isDirty()) { root.close(); return; }
        discardPrompt.open();
    }

    // Runs `next` once nothing typed here is left to lose: at once when the
    // editor is clean or closed, otherwise after the save/discard prompt —
    // never after "keep editing". Opening another task from a notification and
    // quitting the app used to drop the edits without asking (TASKS-18,
    // SHELL-29, audit 2026-09-30).
    property var _afterPrompt: null
    function settleThen(next) {
        if (!root.isDirty()) { next(); return; }
        discardPrompt.switching = false;
        root._afterPrompt = next;
        if (!discardPrompt.opened) discardPrompt.open();
    }
    function _runAfterPrompt() {
        const next = root._afterPrompt;
        root._afterPrompt = null;
        if (next && !root.isDirty()) next();
    }

    function statusList() {
        return workflow.ids;
    }

    function statusNames() {
        return workflow.names;
    }

    function formatDate(d) {
        if (!d || !d.getFullYear) return "";
        return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
    }

    // Renders a stored datetime back into the field. The clock part is only
    // shown when the task actually carries one — a bare date must not come back
    // as "… 00:00" and turn itself into a timed task on the next save.
    function formatWhen(d, hasTime) {
        if (!d || !d.getFullYear || isNaN(d.getTime())) return "";
        const iso = formatDate(d);
        if (!hasTime) return iso;
        return iso + " " + String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");  // machine-format: the field parses it back
    }

    // "YYYY-MM-DD" or "YYYY-MM-DD HH:MM" — the shape formatWhen writes back into
    // the field, parsed without going through the natural-language parser.
    readonly property var _isoRe: /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{2}))?$/

    function parseDate(s) {
        if (!s) return undefined;
        const r = AppController.parseDateTime(s, new Date());
        if (r && r.ok && r.start) return r.start;
        const m = root._isoRe.exec(s.trim());
        if (!m) return undefined;
        return new Date(parseInt(m[1]), parseInt(m[2]) - 1, parseInt(m[3]),
                        m[4] ? parseInt(m[4]) : 0, m[5] ? parseInt(m[5]) : 0);
    }

    // Does this field carry a clock time, as opposed to a bare date?
    function parseHasTime(s) {
        if (!s) return false;
        const r = AppController.parseDateTime(s, new Date());
        if (r && r.ok) return !!r.hasTime;
        const m = root._isoRe.exec(s.trim());
        return !!(m && m[4]);
    }

    function labelsToText(labels) {
        if (!labels || !labels.length) return "";
        const out = [];
        for (let i = 0; i < labels.length; ++i) out.push(labels[i].id);
        return out.join(", ");
    }

    // Tab on a markdown list line ("- a", "* [ ] b", "1. c") nests the item two
    // spaces deeper; Shift+Tab takes up to two back out. Returns false off a
    // list line, where Tab moves focus instead.
    readonly property var _listLineRe: /^(\s*)([-*+]|\d+[.)])\s/

    function indentListLine(field, outdent) {
        const text = field.text;
        const pos = field.cursorPosition;
        const start = text.lastIndexOf("\n", pos - 1) + 1;
        const endNl = text.indexOf("\n", pos);
        const line = text.substring(start, endNl < 0 ? text.length : endNl);
        const m = root._listLineRe.exec(line);
        if (!m) return false;
        if (outdent) {
            const n = Math.min(2, m[1].length);
            if (n > 0) {
                field.remove(start, start + n);
                field.cursorPosition = Math.max(start, pos - n);
            }
        } else {
            field.insert(start, "  ");
            field.cursorPosition = pos + 2;
        }
        return true;
    }

    function labelsFromText(s) {
        const out = [];
        const parts = (s || "").split(",");
        for (let i = 0; i < parts.length; ++i) {
            const id = parts[i].trim();
            if (id.length > 0) out.push(id);
        }
        return out;
    }

    property var _deadlinePreview: ({ok: false})
    readonly property var _titlePlan: _titleChips.find(c => c.kind === "when")
    readonly property bool _linkDates: sameTime.checked && !_titlePlan && !scheduledField.text.trim()

    function _setPlan(value) {
        sameTime.checked = false;
        scheduledField.text = value;
    }

    function _planIn(days) {
        const base = AppController.today;
        root._setPlan(root.formatDate(new Date(base.getFullYear(), base.getMonth(), base.getDate() + days)));
    }

    function _refreshDeadlinePreview() {
        const s = deadlineField.text;
        if (!s) {
            _deadlinePreview = {ok: false};
            root._refreshTitleChips();
            return;
        }
        _deadlinePreview = AppController.parseDateTime(s, new Date()) || {ok: false};
        root._refreshTitleChips();
    }

    // Forwards to heap::text::extractMeta (C++, unit-tested).
    function _extractMeta(raw) {
        if (root._literalTitle) return {head:raw, title:raw, desc:"", labels:[], handles:[]};
        return AppController.extractTaskMeta(raw || "");
    }

    // What the title field turns into on save (TASKS-10). An existing task's
    // title is saved as typed: "Critical crash on login" or a Jira "Blocker:
    // …" is a name, not quick-add syntax, and each save used to cut more of it
    // away. A new task reads the title the way quick-add does — "p0", "#billing",
    // "APP-104" and a "// note" tail become the priority, labels, id and
    // description — but only when all of them can be applied: a priority picked
    // in the box that disagrees, an id typed by hand or a ticket key already
    // taken leaves the title as typed (minus the "//" tail), so no word is lost.
    // Dates, a length and a repeat are read too, the way quick capture reads
    // them (A1-4, A5-1): "Call bank tomorrow 3pm p1" was saved with the date
    // still in the title and no date at all. `read` is _readTitle()'s answer.
    function _titleTokens(meta, typedId, read) {
        const raw = titleField.text || "";
        if (!root.isNew)
            return { title: raw.trim(), priority: "", labels: [], id: "" };
        const asTyped = { title: String(meta.head || "").trim(), priority: "", labels: [], id: "" };
        const autoPri = root.draft.priority || "P2";
        if (meta.priority && meta.priority !== priBox.currentText && (priBox.currentText !== autoPri || root._priorityPicked))
            return asTyped;
        let id = "";
        if (meta.ticketKey && meta.ticketKey !== typedId) {
            const idTyped = idField.text.trim().length > 0;
            const taken = !!AppController.taskById(meta.ticketKey).id;
            if (idTyped || taken)
                return asTyped;
            id = meta.ticketKey;
        }
        // Nothing but tokens ("p0 #ops") is not a title.
        if (String(meta.title || "").trim().length === 0)
            return asTyped;
        const out = { title: meta.title, priority: meta.priority || "", labels: meta.labels || [], id: id };
        // A date alone ("tomorrow 3pm") is not a title either: then it stays.
        const r = read || ({});
        if (String(r.title || "").trim().length > 0) {
            const valid = (d) => !!(d && d.getTime && !isNaN(d.getTime()));
            out.title = r.title;
            if (valid(r.when)) { out.when = r.when; out.whenHasTime = !!r.whenHasTime; }
            if (valid(r.due)) { out.due = r.due; out.dueHasTime = !!r.dueHasTime; }
            if (r.estimateMinutes > 0) out.estimate = r.estimateMinutes;
            if (r.recurrence) out.recurrence = r.recurrence;
        }
        return out;
    }

    // A new task's title read as quick capture reads it. A part whose own
    // field is already filled in (a deadline typed below, a plan, a length, a
    // repeat) stays words in the title: what was typed there wins.
    function _readTitle(raw) {
        if (!root.isNew || !raw || String(raw).trim().length === 0) return ({});
        const now = new Date();
        let p = AppController.captureParse(raw, now, remind.rejected, root._pickedProfileId, root._literalTitle);
        if (root._literalTitle) return p;
        const schedTyped = scheduledField.text.trim().length > 0;
        const dueTyped = deadlineField.text.trim().length > 0;
        const estTyped = (parseInt(estimateField.text || "0") || 0) > 0;
        const recurTyped = recurBox.currentIndex > 0;
        const rejected = remind.rejected.slice();
        const spans = p.spans || [];
        for (let i = 0; i < spans.length; ++i) {
            const k = spans[i].kind;
            if ((k === "when" && (schedTyped || (recurTyped && p.recurrence))) || (k === "due" && dueTyped)
                || (k === "estimate" && estTyped)
                // The editor sets no reminder of its own: "напомни в 15:00"
                // is a reminder to self (ReminderCapture) or, after a type change,
                // words in the title — never silently cut out.
                || k === "remind")
                rejected.push(spans[i].text);
        }
        if (rejected.length > 0) p = AppController.captureParse(raw, now, rejected, root._pickedProfileId);
        return p;
    }

    // What the title will give on save, as the chips quick capture shows.
    property var _titleChips: []
    function _refreshTitleChips() {
        if (!root.isNew || titleField.text.trim().length === 0) {
            root._titleChips = [];
            root._hasTitleSyntax = false;
            root._titleProfileId = "";
            root._titlePriority = "";
            return;
        }
        const meta = root._extractMeta(titleField.text);
        const typedId = idField.text.trim() || root.draft.id || "";
        const read = root._readTitle(titleField.text);
        root._titleProfileId = String(read.profileId || "");
        root._hasTitleSyntax = !!(read.ticketKey || read.desc || read.profileAmbiguous);
        const t = root._titleTokens(meta, typedId, read);
        const when = (d, hasTime) => I18n.fmtDate(d, "weekdayDay") + (hasTime ? " · " + I18n.fmtTime(d) : "");
        const chips = [];
        if (t.when) chips.push({ kind: "when", key: I18n.t("capture.when"), value: when(t.when, t.whenHasTime) });
        if (t.due) chips.push({ kind: "due", key: I18n.t("capture.due"), value: when(t.due, t.dueHasTime) });
        if (t.recurrence) chips.push({ kind: "repeat", key: I18n.t("capture.repeat"), value: root._recurText(t.recurrence) });
        if (t.estimate) chips.push({ kind: "estimate", minutes: t.estimate, key: I18n.t("capture.estimate"), value: I18n.fmtMinutes(t.estimate) });
        if (t.priority) chips.push({ kind: "priority", key: I18n.t("capture.priority"), value: t.priority });
        root._titlePriority = t.priority || "";
        for (const l of (t.labels || [])) chips.push({ kind: "label", key: I18n.t("capture.label"), value: "#" + l });
        if (read.profileName) chips.push({ kind: "profile", key: I18n.t("capture.profile"), value: String(read.profileName) });
        root._titleChips = chips;
    }
    function _recurText(r) {
        const interval = TaskDates.intervalTitle(r);
        if (interval.length > 0) return interval;
        const m = /^every:month:(\d+)$/.exec(String(r || ""));
        if (m) return I18n.t("editor.recur.monthlyOn").arg(m[1]);
        const i = recurBox._base.indexOf(r);
        return i >= 0 ? recurBox.model[i] : r;
    }

    function _mergeLabels(typed, fromTitle) {
        const out = typed.slice();
        for (const l of fromTitle) {
            if (!out.some(x => x.toLowerCase() === l.toLowerCase()))
                out.push(l);
        }
        return out;
    }

    // Resolve @handles into display names via PersonModel. Unknown handles
    // are kept as "@handle" so context isn't silently dropped.
    function _resolvePeopleNames(handles) {
        if (!handles || handles.length === 0) return [];
        const out = [];
        const known = AppController.people;
        for (let i = 0; i < handles.length; ++i) {
            const h = handles[i];
            const p = AppController.personById(h);
            if (p && p.id) { out.push(p.name || p.id); continue; }
            // Fallback: case-insensitive scan over name's first token / id.
            let matched = false;
            for (let j = 0; j < known.rowCount(); ++j) {
                const idx = known.index(j, 0);
                const id  = String(known.data(idx, Qt.UserRole + 1) || "");
                const nm  = String(known.data(idx, Qt.UserRole + 2) || "");
                const firstWord = nm.split(/\s+/)[0] || "";
                if (id.toLowerCase() === h.toLowerCase()
                    || firstWord.toLowerCase() === h.toLowerCase()) {
                    out.push(nm || id);
                    matched = true;
                    break;
                }
            }
            // "@r.losev" for Роман Лосев: a login made of one person's name.
            const byLogin = matched ? "" : AppController.personIdForHandle(h);
            if (byLogin) out.push(AppController.personById(byLogin).name || byLogin);
            else if (!matched) out.push("@" + h);
        }
        return out;
    }

    // Forwards to heap::text::classifyKind (C++, unit-tested).
    function _classifyKind(text) {
        return AppController.classifyTaskKind(text || "");
    }

    // Shared by the Save button and the Ctrl+Return shortcut. Returns whether
    // the task was saved (and the editor closed).
    function _save() {
        if (!root._commit()) return false;
        root.close();
        return true;
    }

    // Validates and saves without closing. A refusal says why and keeps the
    // draft: an unreadable date used to be saved as no date, an empty title
    // did nothing at all.
    function _commit() {
        root._error = "";
        if (titleField.text.trim().length === 0) {
            root._error = I18n.t("editor.err.title");
            titleField.forceActiveFocus();
            return false;
        }
        // "напомни мне …" in a new task's title (dogfood 2026-10-22).
        if (root.isNew) {
            const read = root._readTitle(titleField.text);
            if (read.profileAmbiguous) {
                root._error = I18n.t("capture.ambiguousProfile");
                titleField.forceActiveFocus();
                return false;
            }
            // Enter can beat the title preview. Bind the column to the
            // parsed destination before stripping the +Profile token.
            root._titleProfileId = String(read.profileId || "");
            workflow.refresh();
            if (!workflow.selected) {
                root._error = I18n.t("column.pick");
                statusBox.forceActiveFocus(Qt.TabFocusReason);
                return false;
            }
            remind.refresh();
            if (remind.active) return root._commitReminder();
        }
        if (deadlineField.text.trim().length > 0 && root.parseDate(deadlineField.text) === undefined) {
            root._error = I18n.t("editor.err.date").arg(deadlineField.text.trim());
            deadlineField.forceActiveFocus();
            return false;
        }
        if (scheduledField.text.trim().length > 0 && root.parseDate(scheduledField.text) === undefined) {
            root._error = I18n.t("editor.err.date").arg(scheduledField.text.trim());
            scheduledField.forceActiveFocus();
            return false;
        }
        // A new task goes to the profile picked for it ("+Name" in the
        // title wins), and the "+Name" leaves the title.
        if (root.isNew) {
            const target = root._targetProfileId;
            root._cutTitleProfile();
            root._profileId = target;
            root._pickedProfileId = target;
            root._titleProfileId = "";
        }
        // New tasks: if user left idField blank, fall back to the
        // auto-generated id captured in the draft. Edit: take the
        // (possibly renamed) text from idField.
        // An emptied field on an existing task keeps its id: saving a task
        // under "" made it unreachable.
        let finalId = idField.text.trim();
        if (finalId.length === 0) {
            finalId = root.isNew ? (root.draft.id || "") : root._originalId;
        }
        const meta = root._extractMeta(titleField.text);
        const inlineDesc = root.isNew ? meta.desc : "";
        const handleNames = root._resolvePeopleNames(meta.handles);
        const parsed = root._titleTokens(meta, finalId, root._readTitle(titleField.text));
        const cleanedTitle = parsed.title;
        if (parsed.id) finalId = parsed.id;

        // Typed dates take precedence over the title. Only the explicit
        // link copies a deadline entered in the form into the plan.
        const dueTyped = root.parseDate(deadlineField.text);
        const schedTyped = root.parseDate(scheduledField.text);
        const dueAt = dueTyped || parsed.due;
        const linked = sameTime.checked && !schedTyped && !parsed.when;
        const scheduledAt = schedTyped || parsed.when || (linked ? dueTyped : undefined);
        const dueHasTime = dueTyped ? root.parseHasTime(deadlineField.text) : (parsed.due ? parsed.dueHasTime : false);
        const scheduledHasTime = schedTyped ? root.parseHasTime(scheduledField.text)
                                            : (parsed.when ? parsed.whenHasTime : !!(linked && dueTyped && dueHasTime));

        const d = {
            _isNew: root.isNew,
            _profileId: root._profileId,
            // Pass the original id alongside the (possibly edited)
            // new id so saveTask can rename rather than insert a
            // duplicate row when the user changes the id field.
            _originalId: root._originalId,
            id: finalId,
            title: cleanedTitle,
            // Inline "//..." appends to the description field.
            desc: inlineDesc.length > 0
                  ? ((descField.text || "").trim().length > 0
                      ? descField.text.trim() + "\n" + inlineDesc
                      : inlineDesc)
                  : descField.text,
            priority: parsed.priority || priBox.currentText,
            status: workflow.selected,
            scheduledAt: scheduledAt,
            dueAt: dueAt,
            dueHasTime: dueHasTime,
            scheduledHasTime: scheduledHasTime,
            branch: branchField.text,
            recurrence: recurBox.value() || parsed.recurrence || "",
            // Plain names; saveTask keeps each existing label's colour.
            labels: root._mergeLabels(root.labelsFromText(labelsField.text), parsed.labels),
            estimateMinutes: parseInt(estimateField.text || "0") || parsed.estimate || 0,
            someday: somedayBox.checked
        };
        // A new task's files ride along with the draft; an existing task's
        // are on it already.
        if (root.isNew) {
            d.attachments = root._attachments.map(a => ({ id: a.id, name: a.name, size: a.size, mime: a.mime }));
        }
        // Before the undo group: a profile switch ends the undo history, and
        // inside a group it would record one profile's models against another's.
        root._backToOwnProfile();
        // A task and the meeting it books are one undo step.
        AppController.beginUndoGroup(I18n.t("editor.undo.save").arg(finalId));
        try {
            return root._saveDraft(d, cleanedTitle, handleNames);
        } finally {
            AppController.endUndoGroup();
        }
    }

    // A reminder to self: the title read without its phrase, at the time said
    // or picked; the column, description, a hand-picked priority and labels
    // typed below ride along.
    function _commitReminder() {
        if (remind.title.trim().length === 0) {
            root._error = I18n.t("self.empty");
            titleField.forceActiveFocus();
            return false;
        }
        if (!remind.confirmPreview()) {
            root._error = I18n.t(remind.info.expired ? "self.expired" : "self.checkTime");
            return false;
        }
        const target = root._targetProfileId;
        if (target !== AppController.activeProfileId) AppController.activeProfileId = target;
        if (AppController.activeProfileId !== target) {
            root._error = I18n.t("editor.err.refused");
            return false;
        }
        const d = remind.draft();
        root._profileId = String(d._targetProfileId || root._pickedProfileId || root._profileId);
        d._profileId = root._profileId;
        d.status = workflow.selected;
        if (root._beside) d._beside = root._beside;
        if (descField.text.trim().length > 0)
            d.desc = d.desc ? descField.text + "\n" + d.desc : descField.text;
        if (root._priorityPicked) d.priority = priBox.currentText;
        const typed = root.labelsFromText(labelsField.text);
        if (typed.length > 0) d.labels = root._mergeLabels(typed, d.labels || []);
        if (branchField.text.length > 0) d.branch = branchField.text;
        d.attachments = root._attachments.map(a => ({ id: a.id, name: a.name, size: a.size, mime: a.mime }));
        root._backToOwnProfile();
        AppController.beginUndoGroup(I18n.t("editor.undo.save").arg(d.id));
        try {
            if (!AppController.saveTask(d)) {
                root._error = I18n.t("editor.err.refused");
                return false;
            }
            root._saveChecklist(d.id);
        } finally {
            AppController.endUndoGroup();
        }
        return true;
    }

    function _saveDraft(d: var, cleanedTitle: string, handleNames: var): bool {
        let meeting = null;
        // The parsed clock time now lives on the task itself, so a
        // focus block is no longer needed to keep it. A "sync" still
        // means a meeting, and a meeting is a calendar event.
        if (root.isNew && d.scheduledAt && d.scheduledHasTime
            && root._deadlinePreview && root._deadlinePreview.ok
            && root._deadlinePreview.hasTime
            && root._deadlinePreview.start) {
            const kind = root._classifyKind(
                (titleField.text || "") + " "
              + (descField.text || "") + " "
              + (deadlineField.text || ""));
            const dt = d.scheduledAt;
            if (kind === "sync") {
                const startHour = dt.getHours() + dt.getMinutes() / 60.0;
                // Honour parsed range "12:00-13:00", else 30m.
                let endHour = startHour + 0.5;
                const pe = root._linkDates ? root._deadlinePreview.end : null;
                if (pe && pe.getTime && pe.getTime() > 0) {
                    const eh = pe.getHours() + pe.getMinutes() / 60.0;
                    if (eh > startHour) endHour = eh;
                }
                const ev = AppController.newEventDraft(startHour, dt);
                ev.type      = "sync";
                ev.title     = (cleanedTitle || "").substring(0, 40);
                ev.end       = endHour;
                ev.taskId    = d.id;
                ev.date      = dt;
                ev.attendees = handleNames.join(", ");
                meeting = ev;
            }
            // The calendar stays on the day the user was looking at: jumping
            // it to the task's date on save was a surprise, not a feature.
        }
        // Only a task and meeting created together can be removed as
        // one. A refused save leaves the draft in this editor.
        if (root.isNew) focusOffer.attach(d);
        if (root._beside) d._beside = root._beside;
        if (!(meeting ? AppController.saveCapturedTask(d, meeting, true) : AppController.saveTask(d))) {
            root._error = I18n.t(focusOffer.changed(d) ? "capture.focusChanged" : "editor.err.refused");
            return false;
        }
        root._saveChecklist(d.id);
        return true;
    }

    function _saveChecklist(id) {
        if (!root.isNew || !id) return;
        const pending = checklistAddField.text.trim();
        const steps = pending ? root._newChecklist.concat([pending]) : root._newChecklist;
        if (steps.length) AppController.setTaskChecklistText(id, steps.map(s => "- [ ] " + s).join("\n"));
    }

    anchors.centerIn: Overlay.overlay

    // Keyboard-first: Escape already closes, but there was no way to commit
    // without reaching for the mouse. Plain Enter belongs to the text fields
    // (and would fight the multi-line description), so Ctrl+Enter saves.
    Shortcut {
        sequences: ["Ctrl+Return", "Ctrl+Enter"]
        enabled: root.opened && !discardPrompt.visible && root.topLayer
        autoRepeat: false
        onActivated: root._save()
    }
    // Attach files without reaching for the button.
    Shortcut {
        sequence: "Ctrl+Shift+A"
        enabled: root.opened && !discardPrompt.visible && root.topLayer
        autoRepeat: false
        onActivated: attachDialog.open()
    }
    Shortcut {
        sequence: "Ctrl+Tab"
        enabled: root.opened && root.isNew && root.canSwitchToQuick && !discardPrompt.visible
                 && !descField.activeFocus && root.topLayer
        autoRepeat: false
        onActivated: root._requestSwitchToQuick()
    }

    background: ModalSurface {
        border.color: fileDrop.containsDrag ? Theme.accent : Theme.modalBorder
        border.width: fileDrop.containsDrag ? 2 : 1
        // Files dropped anywhere on the editor are attached to the task.
        DropArea {
            id: fileDrop
            objectName: "te-file-drop"
            anchors.fill: parent
            keys: ["text/uri-list"]
            onEntered: (drag) => { drag.accepted = drag.hasUrls; }
            onDropped: (drop) => {
                if (!drop.hasUrls) return;
                if (root.attachUrls(drop.urls) > 0) drop.accept(Qt.CopyAction);
            }
        }
    }

    // What the dialog is for comes first — title, status, priority, when it
    // is due and what it says — then everything else behind "Details". It
    // used to be one 480px column of every field at once, with a 70px box for
    // the description, so a real ticket's text was read through a slot.
    contentItem: ColumnLayout {
        spacing: 0
        // Esc from any field bubbles up to here (text fields do not take it).
        Keys.onEscapePressed: (e) => { e.accepted = true; root.requestClose(); }

        // Creation mode and destination stay visible while the form scrolls.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
            Layout.topMargin: root.compact ? Theme.spMd : Theme.sp2xl; Layout.bottomMargin: root.compact ? Theme.spSm : Theme.spLg
            spacing: Theme.spMd
            Text {
                Layout.minimumWidth: 0
                visible: root.isNew && (!root.canSwitchToQuick || !root.narrow)
                textFormat: Text.PlainText
                text: I18n.t("editor.new.task")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
                elide: Text.ElideRight
            }
            // Segmented mode switcher (Quick | Form) matching QuickCapturePopup.
            Rectangle {
                objectName: "te-mode-switch"
                visible: root.isNew && root.canSwitchToQuick
                implicitWidth: teModeRow.implicitWidth + (Style.fills ? 2 * Theme.sp2xs : 0)
                implicitHeight: Theme.px(26)
                radius: Theme.radiusMd
                color: Style.fills ? Theme.panel : "transparent"
                border.width: Style.fills ? 1 : 0
                border.color: Theme.border
                Row {
                    id: teModeRow
                    anchors.centerIn: parent
                    spacing: Style.fills ? Theme.sp2xs : Theme.spMd
                    Item {
                        id: teModeQuick
                        objectName: "te-mode-quick"
                        implicitWidth: teQuickRow.implicitWidth + (Style.fills ? 2 * Theme.spSm : Theme.spXs)
                        implicitHeight: Theme.px(22)
                        Rectangle {
                            anchors.fill: parent
                            visible: Style.fills && teQuickCA.hovered
                            radius: Theme.radiusSm
                            color: Theme.surfaceCardHover
                        }
                        Row {
                            id: teQuickRow
                            anchors.centerIn: parent
                            spacing: Theme.spXs
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "bolt"
                                size: Theme.iconSize - 4
                                color: teQuickCA.hovered ? Theme.text : Theme.textDim
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: I18n.t("capture.mode.quick")
                                color: teQuickCA.hovered ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                font.weight: Theme.fwBody
                            }
                        }
                        ClickArea {
                            id: teQuickCA
                            Keys.onRightPressed: teFullCA.forceActiveFocus(Qt.TabFocusReason)
                            label: I18n.t("capture.mode.quick")
                            tip: I18n.t("capture.mode.quickTip").arg(AppController.keyText("Ctrl+Tab"))
                            showTip: !discardPrompt.visible
                            role: Accessible.PageTab
                            checkable: true
                            checked: false
                            onActivated: root._requestSwitchToQuick()
                        }
                    }
                    Item {
                        id: teModeFull
                        objectName: "te-mode-full"
                        implicitWidth: teFullRow.implicitWidth + (Style.fills ? 2 * Theme.spSm : Theme.spXs)
                        implicitHeight: Theme.px(22)
                        Rectangle {
                            anchors.fill: parent
                            visible: Style.fills
                            radius: Theme.radiusSm
                            color: Theme.panel3
                            border.width: 1
                            border.color: Theme.borderStrong
                        }
                        Row {
                            id: teFullRow
                            anchors.centerIn: parent
                            spacing: Theme.spXs
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "doc"
                                size: Theme.iconSize - 4
                                color: Theme.accent
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: I18n.t("capture.mode.form")
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                font.weight: Theme.fwTitle
                            }
                        }
                        Rectangle {
                            visible: !Style.fills
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            height: 2; radius: 1
                            color: Theme.accent
                        }
                        ClickArea {
                            id: teFullCA
                            Keys.onLeftPressed: teQuickCA.forceActiveFocus(Qt.TabFocusReason)
                            label: I18n.t("capture.mode.form")
                            tip: I18n.t("capture.mode.formTip").arg(AppController.keyText("Ctrl+Tab"))
                            role: Accessible.PageTab
                            checkable: true
                            checked: true
                            onActivated: titleField.forceActiveFocus()
                        }
                    }
                }
            }
            // The local key and a mirrored issue's key can have different lengths.
            Rectangle {
                visible: !root.isNew
                implicitWidth: teIdText.implicitWidth + 2 * Theme.spSm
                Layout.maximumWidth: root.width * (root.narrow ? 0.39 : 0.33)
                implicitHeight: teIdText.implicitHeight + Theme.spXs
                radius: Theme.radiusSm
                color: Style.fills ? Theme.accentSoft : "transparent"
                border.width: Style.fills ? 0 : 1
                border.color: Theme.border
                Text {
                    id: teIdText
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - 2 * Theme.spSm)
                    elide: Text.ElideMiddle
                    // A mirrored issue is known by its tracker key, not the id the
                    // merge invented for it (HEAP-117).
                    text: root._isTicket ? (root._ticket.key || "") : idField.text
                    textFormat: Text.PlainText
                    color: Theme.accentStrong
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.fsSm
                    font.weight: Theme.fwTitle
                }
                ClickArea {
                    objectName: "te-id-copy"
                    label: I18n.t("taskcard.copyId")
                    tip: I18n.t("taskcard.copyId.tip") + (teIdText.truncated ? " · " + teIdText.text : "")
                    activeFocusOnTab: true
                    onActivated: AppController.copyTaskKey(teIdText.text)
                }
            }
            Text {
                visible: !root.isNew && (!root.narrow || !root._isTicket)
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: I18n.t("editor.edit.task")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            Item { Layout.fillWidth: true }
            // "в Работа ▾" (A5-14): where a new task goes, as quick capture
            // says it; another profile from the menu, or "+Name" in the title.
            Item {
                objectName: "te-profile"
                visible: root.isNew
                id: profileTarget
                implicitWidth: Math.min(Theme.px(220), profileLabel.implicitWidth + (profileArrow.visible ? profileArrow.width + Theme.spXs : 0))
                implicitHeight: Math.max(Theme.chipH, teProfRow.implicitHeight)
                Layout.minimumWidth: Theme.px(42)
                Layout.maximumWidth: root.width * (root.narrow ? 0.33 : 0.31)
                Row {
                    id: teProfRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.spXs
                    Text {
                        id: profileLabel
                        objectName: "te-profile-name"
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: I18n.t("capture.inProfile").arg(root._targetProfileName)
                        color: teProfCA.hovered ? Theme.text : Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        elide: Text.ElideRight
                        width: Math.max(0, profileTarget.width - (profileArrow.visible ? profileArrow.width + Theme.spXs : 0))
                    }
                    Icon {
                        id: profileArrow
                        visible: (AppController.profiles || []).length > 1
                        anchors.verticalCenter: parent.verticalCenter
                        name: "chevron-down"
                        size: Theme.iconSize - 4
                        color: teProfCA.hovered ? Theme.text : Theme.textMuted
                    }
                }
                ClickArea {
                    id: teProfCA
                    label: I18n.t("capture.inProfile").arg(root._targetProfileName)
                    tip: profileLabel.truncated ? profileLabel.text + " · " + I18n.t("capture.inProfileHint") : I18n.t("capture.inProfileHint")
                    enabled: (AppController.profiles || []).length > 1
                    onActivated: teProfileMenu.popup(teProfRow, 0, teProfRow.height + Theme.spXs)
                }
                AppMenu {
                    id: teProfileMenu
                    Instantiator {
                        model: AppController.profiles
                        delegate: AppMenuItem {
                            id: teProfItem
                            required property var modelData
                            text: teProfItem.modelData.name
                        }
                        // Wired here, where the editor is in scope.
                        onObjectAdded: (idx, obj) => {
                            teProfileMenu.insertItem(idx, obj);
                            const item = obj as AppMenuItem;
                            const id = String((AppController.profiles[idx] || {}).id || "");
                            if (!item) return;
                            item.marked = Qt.binding(() => id === root._targetProfileId);
                            item.triggered.connect(() => {
                                root._chooseProfile(id);
                                Qt.callLater(() => titleField.forceActiveFocus());
                            });
                        }
                        onObjectRemoved: (idx, obj) => teProfileMenu.removeItem(obj)
                    }
                }
            }
            PillButton {
                objectName: "te-ticket-open"
                visible: root._isTicket && !!String(AppController.externalUrlFor(root._originalId || root.draft.id || ""))
                text: (root.narrow ? String(root._badge.name || root._ticket.provider || "↗") : I18n.t("ticket.open")) + " ↗"
                actionHint: I18n.t("ticket.open")
                onClicked: AppController.openTaskExternal(root._originalId || (root.draft.id || ""))
            }
            Rectangle {
                implicitWidth: Theme.px(26)
                implicitHeight: Theme.px(26)
                radius: Theme.radiusSm
                color: teCloseCA.hovered ? Theme.surfaceCardHover : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                Icon {
                    anchors.centerIn: parent
                    name: "close"
                    size: Theme.iconSize - 2
                    color: teCloseCA.hovered ? Theme.text : Theme.textDim
                }
                ClickArea {
                    id: teCloseCA
                    label: I18n.t("editor.a11y.close")
                    tip: label + " · Esc"
                    activeFocusOnTab: true
                    onActivated: root.requestClose()
                }
            }
        }

        ScrollView {
            id: bodyScroll
            objectName: "te-body"
            ScrollBar.vertical: ThinScrollBar {
                objectName: "te-scrollbar"
                parent: bodyScroll
                x: bodyScroll.width - width
                height: bodyScroll.height
                cue: true
            }
            function followField() {
                if (root.opened && bodyScroll.activeFocus)
                    DesktopKeys.revealField(bodyScroll.contentItem, bodyScroll.Window.activeFocusItem, Theme.spLg);
            }
            Connections {
                target: bodyScroll.Window.window
                enabled: root.opened
                function onActiveFocusItemChanged() { Qt.callLater(bodyScroll.followField); }
            }
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: bodyCol.implicitHeight
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                id: bodyCol
                width: bodyScroll.availableWidth
                spacing: root.compact ? Theme.spMd : Theme.spXl

                // Identify the source before choosing between a local edit and its server value.
                Rectangle {
                    objectName: "te-ticket-strip"
                    visible: root._isTicket
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    implicitHeight: stripCol.implicitHeight + 2 * Theme.spLg
                    radius: Theme.radius
                    color: Theme.withAlpha(Theme.panel2, 0.6)
                    border.color: Theme.border
                    border.width: 1

                    ColumnLayout {
                        id: stripCol
                        anchors.fill: parent
                        anchors.margins: Theme.spLg
                        spacing: Theme.spXs
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            TicketSource { provider: String(root._ticket.provider || "") }
                            Text {
                                text: [root._badge.name || root._ticket.provider, root._ticket.project, root._ticket.remoteStatus].filter(Boolean).join(" · ")
                                textFormat: Text.PlainText
                                color: Theme.textMuted
                                font.pixelSize: Theme.fsSm
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: I18n.t("ticket.overwriteHint")
                            textFormat: Text.PlainText
                            color: Theme.textMuted
                            font.pixelSize: Theme.fsSm
                            wrapMode: Text.Wrap
                        }
                        // Both sides changed a field since the last sync: show
                        // the tracker's version and let the user pick one.
                        ColumnLayout {
                            objectName: "te-ticket-conflict"
                            visible: root._hasConflict
                            Layout.fillWidth: true
                            Layout.topMargin: Theme.spSm
                            spacing: Theme.spXs
                            Text {
                                Layout.fillWidth: true
                                text: I18n.t("ticket.conflict.head")
                                textFormat: Text.PlainText
                                color: Theme.warning
                                font.pixelSize: Theme.fsSm
                                font.weight: Theme.fwTitle
                                wrapMode: Text.WordWrap
                            }
                            Repeater {
                                model: root._conflictRows
                                delegate: SelectableText {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: modelData.label + " · " + modelData.value
                                    textFormat: TextEdit.PlainText
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    wrapMode: TextEdit.Wrap
                                }
                            }
                            GridLayout {
                                Layout.fillWidth: true
                                columns: root.narrow ? 1 : 2
                                columnSpacing: Theme.spSm
                                rowSpacing: Theme.spXs
                                PillButton {
                                    objectName: "te-conflict-use-tracker"
                                    text: I18n.t("ticket.conflict.useTracker")
                                    onClicked: root._takeTrackerVersion()
                                }
                                PillButton {
                                    objectName: "te-conflict-keep-mine"
                                    text: I18n.t("ticket.conflict.keepMine")
                                    onClicked: {
                                        AppController.resolveTrackerConflict(root._originalId, false);
                                        root._conflictResolved = true;
                                    }
                                }
                            }
                        }
                    }
                }

                // ── Title: clean document-style heading input matching QuickCapture & TaskDocument ──
                TextArea {
                    id: titleField
                    Accessible.name: I18n.t("editor.label.title")
                    ContextMenu.menu: TextEditMenu { editor: titleField }
                    objectName: "te-title"
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    placeholderText: I18n.t("editor.ph.titleShort")
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    font.family: Theme.fontUi
                    font.pixelSize: root.compact || root.narrow ? Theme.fsLg : Theme.fsXl
                    font.weight: Theme.fwHeading
                    leftPadding: Theme.sp2xs
                    rightPadding: Theme.sp2xs
                    topPadding: Theme.spXs
                    bottomPadding: Theme.spMd
                    background: Item {
                        Rectangle {
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            height: titleField.activeFocus ? 2 : 1
                            color: titleField.activeFocus ? Theme.accent : Theme.border
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        }
                    }
                    color: Theme.text
                    placeholderTextColor: Theme.textDim
                    Keys.onPressed: (event) => {
                        // Ctrl+Tab: switch back to Quick Capture seamlessly.
                        if (titleField.inputMethodComposing) return;
                        if (event.key === Qt.Key_Tab && (event.modifiers & Qt.ControlModifier)
                                && root.isNew && root.canSwitchToQuick) {
                            titleAc.dismiss();
                            event.accepted = true;
                            root._requestSwitchToQuick();
                            return;
                        }
                        // "+Na…" offers the profiles (A5-21): arrows walk the
                        // list, Tab takes one, Enter only once one is picked.
                        if (titleAc.isOpen) {
                            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                                titleAc.moveSelection(event.key === Qt.Key_Down ? 1 : -1);
                                event.accepted = true;
                                return;
                            }
                            if ((event.key === Qt.Key_Tab || ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                 && titleAc.navigated)) && titleAc.accept()) {
                                event.accepted = true;
                                return;
                            }
                            if (event.key === Qt.Key_Escape) {
                                titleAc.dismiss();
                                event.accepted = true;
                                return;
                            }
                        }
                        // A reminder to self: ↓
                        // steps into the times (ReminderCapture).
                        if (root.isNew && remind.handleKey(event)) return;
                        if (DesktopKeys.atEdge(titleField, event)) return;
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            // Ctrl+Enter is the save shortcut's. Plain Enter in a
                            // new task's title creates it, as quick capture does;
                            // it used to do nothing and say nothing (A2-11, A5-2).
                            if (!(event.modifiers & Qt.ControlModifier)) {
                                event.accepted = true;
                                if (root.isNew && !event.isAutoRepeat && !(event.modifiers & Qt.ShiftModifier)) root._save();
                            }
                            return;
                        }
                        if (event.key !== Qt.Key_Tab && event.key !== Qt.Key_Backtab) return;
                        const back = event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier);
                        const next = titleField.nextItemInFocusChain(!back);
                        if (next) next.forceActiveFocus(back ? Qt.BacktabFocusReason : Qt.TabFocusReason);
                        event.accepted = true;
                    }
                    onCursorPositionChanged: if (root.isNew) titleAc.refresh()
                    onTextChanged: {
                        if (!titleField.length && root.opened) root._literalTitle = false;
                        titleReadTimer.restart();
                        // "Give the task a title" is answered by typing one
                        // (EYE-11); it stayed red until the next save.
                        if (root._error === I18n.t("editor.err.title") && text.trim().length > 0) root._error = "";
                        if (root.isNew) titleAc.refresh();
                        if (!/[\r\n\t]/.test(text)) return;
                        const at = cursorPosition;
                        text = text.replace(/[\r\n\t]+/g, " ");
                        cursorPosition = Math.min(at, text.length);
                    }
                    MentionAutocomplete {
                        id: titleAc
                        target: titleField
                        enablePeople: false
                        enableTickets: false
                        enableProfiles: !root._literalTitle
                    }
                    Timer {
                        id: titleReadTimer
                        interval: 80
                        repeat: false
                        onTriggered: root._refreshTitleChips()
                    }
                }

                // "напомни мне …": what Enter makes, and the times when none
                // was said (dogfood 2026-10-22).
                ReminderCapture {
                    id: remind
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    text: root.isNew && !root._literalTitle ? titleField.text : ""
                    onSubmitRequested: root._save()
                }

                // What a new task's title will give on save (A1-4): the chips
                // quick capture shows, so "tomorrow 3pm p1" is seen being read.
                Flow {
                    objectName: "te-title-read"
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    visible: root.isNew && (root._literalTitle || root._hasTitleSyntax || root._titleChips.length > 0 || remind.active)
                    spacing: Theme.spSm
                    Repeater {
                        model: remind.active ? [] : root._titleChips
                        delegate: PropertyChip {
                            required property var modelData
                            objectName: "te-read-" + modelData.kind
                            outlined: true
                            small: true
                            key: modelData.key
                            value: modelData.value
                        }
                    }
                    PillButton {
                        objectName: "te-literal"
                        text: I18n.t(root._literalTitle ? "capture.parseText" : "capture.keepText")
                        small: true
                        onClicked: {
                            root._literalTitle = !root._literalTitle;
                            titleAc.dismiss();
                            remind.refresh();
                            root._refreshTitleChips();
                            titleField.forceActiveFocus();
                        }
                    }
                }

                // Keep the column, priority and both kinds of date in one group.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    implicitHeight: propsCol.implicitHeight + 2 * Theme.spLg
                    radius: Theme.radiusLg
                    color: Style.fills ? Theme.panel2 : "transparent"
                    border.width: Style.fills ? 0 : 1
                    border.color: Theme.border

                    ColumnLayout {
                        id: propsCol
                        anchors.fill: parent
                        anchors.margins: Theme.spLg
                        spacing: Theme.spMd

                        GridLayout {
                            Layout.fillWidth: true
                            columns: propsCol.width >= Theme.px(456) ? 2 : 1
                            rowSpacing: Theme.spSm
                            columnSpacing: Theme.spXl

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                FieldLabel { text: I18n.t(root._isTicket ? "ticket.myColumn" : "editor.label.status"); topPadding: 0 }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spSm
                                    StatusRing {
                                        category: root._selectedStatusCategory()
                                        size: Theme.iconSize - 1
                                    }
                                    AppComboBox {
                                        id: statusBox
                                        objectName: "te-status"
                                        Accessible.name: I18n.t(root._isTicket ? "ticket.myColumn" : "editor.label.status")
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        model: root.statusNames()
                                        displayText: currentIndex < 0 ? I18n.t("column.pick") : currentText
                                        Binding on currentIndex {
                                            value: workflow.ids.indexOf(workflow.selected)
                                        }
                                        onActivated: index => workflow.choose(workflow.ids[index])
                                    }
                                }
                            }

                            ColumnLayout {
                                spacing: Theme.spXs
                                FieldLabel { text: I18n.t(root._isTicket ? "taskmenu.myPriority" : "editor.label.priority"); topPadding: 0 }
                                // Inline 1-click P0–P3 segmented bar (API-compatible with ComboBox tests).
                                Rectangle {
                                    id: priBox
                                    objectName: "te-priority"
                                    property int currentIndex: 2
                                    readonly property var _items: ["P0", "P1", "P2", "P3"]
                                    readonly property string currentText: _items[currentIndex] || "P2"
                                    readonly property string displayText: root._titlePriority.length > 0 ? root._titlePriority : currentText
                                    signal activated(int index)
                                    onActivated: (i) => {
                                        if (i >= 0 && i < _items.length) priBox.currentIndex = i;
                                        root._priorityPicked = true;
                                        root._refreshTitleChips();
                                    }
                                    implicitWidth: priRow.implicitWidth + 2 * Theme.sp2xs
                                    implicitHeight: Theme.px(32)
                                    radius: Theme.radiusMd
                                    color: Style.fills ? Theme.panel2 : "transparent"
                                    border.width: 1
                                    border.color: Theme.border
                                    Row {
                                        id: priRow
                                        function optionAt(index: int): var { return priorityOptions.itemAt(index); }
                                        Keys.onPressed: event => {
                                            if (event.modifiers !== Qt.NoModifier) return;
                                            const step = event.key === Qt.Key_Left || event.key === Qt.Key_Up ? -1
                                                       : event.key === Qt.Key_Right || event.key === Qt.Key_Down ? 1 : 0;
                                            if (!step || !priorityOptions.count) return;
                                            const current = priBox._items.indexOf(priBox.displayText);
                                            const target = (current + step + priorityOptions.count) % priorityOptions.count;
                                            priBox.activated(target);
                                            const option = priRow.optionAt(target);
                                            if (option) option.focusOption();
                                            event.accepted = true;
                                        }
                                        anchors.centerIn: parent
                                        spacing: Theme.sp2xs
                                        Repeater {
                                            id: priorityOptions
                                            model: priBox._items
                                            delegate: Rectangle {
                                                id: priPill
                                                required property string modelData
                                                required property int index
                                                readonly property bool active: priBox.displayText === modelData
                                                function focusOption() { priCA.forceActiveFocus(Qt.TabFocusReason); }
                                                readonly property color priCol: Theme.priorityColor(modelData)
                                                implicitWidth: Theme.px(38)
                                                implicitHeight: Theme.px(26)
                                                radius: Theme.radiusSm
                                                color: active
                                                    ? (Style.fills ? Theme.withAlpha(priCol, 0.20) : Theme.panel2)
                                                    : (priCA.hovered ? Theme.surfaceCardHover : "transparent")
                                                border.width: active ? 1 : 0
                                                border.color: Style.fills ? Theme.withAlpha(priCol, 0.55) : Theme.borderStrong
                                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                                Text {
                                                    anchors.centerIn: parent
                                                    textFormat: Text.PlainText
                                                    text: priPill.modelData
                                                    color: priPill.active ? priPill.priCol
                                                         : (priCA.hovered ? Theme.text : Theme.textDim)
                                                    font.family: Theme.fontMono
                                                    font.pixelSize: Theme.fsXs
                                                    font.weight: priPill.active ? Theme.fwHeading : Theme.fwBody
                                                }
                                                ClickArea {
                                                    id: priCA
                                                    objectName: "te-priority-" + priPill.modelData
                                                    activeFocusOnTab: activeFocus || (priPill.active && visible && enabled)
                                                    label: I18n.t(root._isTicket ? "taskmenu.myPriority" : "editor.label.priority") + " " + priPill.modelData
                                                    role: Accessible.RadioButton
                                                    checkable: true
                                                    checked: priPill.active
                                                    onActivated: priBox.activated(priPill.index)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Hairline divider
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 1
                            color: Theme.border
                            opacity: 0.65
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: width >= Theme.px(500) ? 2 : 1
                            columnSpacing: Theme.spLg
                            rowSpacing: Theme.spSm
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.alignment: Qt.AlignTop
                                spacing: Theme.spSm
                                FieldLabel { text: I18n.t("editor.shortDeadline"); topPadding: 0 }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spSm
                                    TextField {
                                        id: deadlineField
                                        Accessible.name: I18n.t("editor.shortDeadline")
                                        objectName: "te-deadline"
                                        ContextMenu.menu: TextEditMenu { editor: deadlineField }
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        placeholderText: I18n.t("editor.ph.deadline")
                                        font.family: Theme.fontUi
                                        font.features: Theme.tabularNums
                                        rightPadding: deadlineField.text.length > 0 ? Theme.px(28) : Theme.spMd
                                        background: Rectangle {
                                            radius: Theme.radiusMd
                                            color: Theme.panel2
                                            border.color: deadlineField.text.length === 0
                                                ? (deadlineField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.fieldBorder)
                                                : (root._deadlinePreview && root._deadlinePreview.ok
                                                    ? Theme.accent
                                                    : Theme.danger)
                                            border.width: deadlineField.activeFocus ? 2 : 1
                                        }
                                        color: Theme.text
                                        placeholderTextColor: Theme.textDim
                                        onTextChanged: deadlinePreviewTimer.restart()
                                        onEditingFinished: {
                                            root._refreshDeadlinePreview();
                                            if (root._deadlinePreview && root._deadlinePreview.ok &&
                                                root._deadlinePreview.start) {
                                                text = root.formatWhen(root._deadlinePreview.start,
                                                                       root._deadlinePreview.hasTime);
                                            }
                                        }
                                        ToolTip.visible: (hovered || activeFocus) && text.length > 0 &&
                                            root._deadlinePreview && !root._deadlinePreview.ok
                                        ToolTip.text: I18n.t("editor.tip.unrecognized")
                                        // Clear due date button inside the field.
                                        Item {
                                            visible: deadlineField.text.length > 0
                                            anchors.right: parent.right
                                            anchors.rightMargin: Theme.spXs
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: Theme.px(20); height: Theme.px(20)
                                            Icon {
                                                anchors.centerIn: parent
                                                name: "close"
                                                size: Theme.iconSize - 4
                                                color: clearDueCA.hovered ? Theme.text : Theme.textDim
                                            }
                                            ClickArea {
                                                id: clearDueCA
                                                label: I18n.t("editor.due.clear")
                                                activeFocusOnTab: false
                                                onActivated: {
                                                    deadlineField.text = "";
                                                    root._refreshDeadlinePreview();
                                                }
                                            }
                                        }
                                    }
                                    Timer {
                                        id: deadlinePreviewTimer
                                        interval: 80
                                        repeat: false
                                        onTriggered: root._refreshDeadlinePreview()
                                    }
                                    // Calendar picker — crisp vector Icon, preserves pickerNextTo(ca.parent).
                                    Rectangle {
                                        id: deadlineCalBtn
                                        Layout.preferredWidth: Theme.px(32)
                                        Layout.preferredHeight: Theme.px(32)
                                        radius: Theme.radiusMd
                                        color: deadlineCalMA.hovered ? Theme.panel3 : Theme.panel2
                                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                        border.color: deadlineCalMA.hovered ? Theme.borderStrong : Theme.border
                                        border.width: 1
                                        Icon {
                                            anchors.centerIn: parent
                                            name: "calendar"
                                            size: Theme.iconSize - 1
                                            color: deadlineCalMA.hovered ? Theme.text : Theme.textMuted
                                        }
                                        ClickArea {
                                            id: deadlineCalMA
                                            objectName: "te-deadline-pick"
                                            label: I18n.t("editor.a11y.pickDeadline")
                                            onActivated: {
                                                const seed = (root._deadlinePreview && root._deadlinePreview.ok && root._deadlinePreview.start)
                                                    ? root._deadlinePreview.start : null;
                                                deadlinePicker.openAt(seed, deadlineCalBtn);
                                            }
                                        }
                                        DatePickerPopup {
                                            id: deadlinePicker
                                            y: parent.height + 4
                                            onPicked: (value) => {
                                                deadlineField.text = root.formatDate(value);
                                                root._refreshDeadlinePreview();
                                            }
                                        }
                                    }
                                }
                                // 1-click quick date pills
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: Theme.spXs
                                    SegChip {
                                        objectName: "te-due-today"
                                        text: I18n.t("editor.due.today")
                                        onClicked: root._setDueDays(0)
                                    }
                                    SegChip {
                                        objectName: "te-due-tomorrow"
                                        text: I18n.t("editor.due.tomorrow")
                                        onClicked: root._setDueDays(1)
                                    }
                                    SegChip {
                                        objectName: "te-due-nextweek"
                                        text: I18n.t("editor.due.nextWeek")
                                        onClicked: root._setDueNextWeek()
                                    }
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.alignment: Qt.AlignTop
                                spacing: Theme.spSm
                                FieldLabel { text: I18n.t("editor.planWhen"); topPadding: 0 }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spSm
                                    TextField {
                                        id: scheduledField
                                        objectName: "te-scheduled"
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        Accessible.name: I18n.t("editor.planWhen")
                                        ContextMenu.menu: TextEditMenu { editor: scheduledField }
                                        placeholderText: root._titlePlan ? root._titlePlan.value
                                            : root._linkDates && deadlineField.text.length ? deadlineField.text
                                            : I18n.t("editor.noPlan")
                                        placeholderTextColor: root._titlePlan || (root._linkDates && deadlineField.text.length)
                                            ? Theme.text : Theme.textDim
                                        font.family: Theme.fontUi
                                        font.features: Theme.tabularNums
                                        background: FieldBg {}
                                        color: Theme.text
                                        onTextChanged: {
                                            if (text.length > 0) sameTime.checked = false;
                                            titleReadTimer.restart();
                                        }
                                    }
                                    Rectangle {
                                        id: planCal
                                        Layout.preferredWidth: Theme.px(32)
                                        Layout.preferredHeight: Theme.px(32)
                                        radius: Theme.radiusMd
                                        color: planCA.hovered ? Theme.panel3 : Theme.panel2
                                        border.color: planCA.hovered ? Theme.borderStrong : Theme.border
                                        Icon {
                                            anchors.centerIn: parent
                                            name: "calendar"
                                            size: Theme.iconSize - 1
                                            color: planCA.hovered ? Theme.text : Theme.textMuted
                                        }
                                        ClickArea {
                                            id: planCA
                                            objectName: "te-scheduled-pick"
                                            label: I18n.t("editor.planWhen")
                                            onActivated: planPicker.openAt(root.parseDate(scheduledField.text)
                                                || (root._linkDates ? root.parseDate(deadlineField.text) : null), planCal)
                                        }
                                        DatePickerPopup {
                                            id: planPicker
                                            onPicked: (value) => root._setPlan(root.formatDate(value))
                                        }
                                    }
                                }
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: Theme.spXs
                                    SegChip {
                                        objectName: "te-plan-today"
                                        text: I18n.t("editor.due.today")
                                        onClicked: root._planIn(0)
                                    }
                                    SegChip {
                                        objectName: "te-plan-tomorrow"
                                        text: I18n.t("editor.due.tomorrow")
                                        onClicked: root._planIn(1)
                                    }
                                    SegChip {
                                        objectName: "te-plan-clear"
                                        visible: !root._titlePlan
                                        text: I18n.t("editor.noPlan")
                                        onClicked: root._setPlan("")
                                    }
                                }
                            }
                        }
                        AppSwitch {
                            id: sameTime
                            objectName: "te-link-dates"
                            visible: !root._titlePlan
                            text: I18n.t("editor.linkDates")
                            onToggled: if (checked) scheduledField.text = ""
                        }
                        Text {
                            objectName: "te-deadline-read"
                            Layout.fillWidth: true
                            visible: text.length > 0
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                            color: Theme.accentStrong
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            text: {
                                const p = root._deadlinePreview;
                                if (!p || !p.ok || !p.start) return "";
                                const when = p.hasTime ? I18n.fmtDateTime(p.start, "weekdayDayYear")
                                                       : I18n.fmtDate(p.start, "weekdayDayYear");
                                if (root._linkDates) return when + " · " + I18n.t("editor.deadline.alsoPlanned");
                                return when + (scheduledField.text.trim() || root._titlePlan ? "" : " · " + I18n.t("editor.noPlan"));
                            }
                        }
                    }
                }

                // ── Description ──
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    spacing: Theme.spSm
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spXs
                        FieldLabel { text: I18n.t("editor.label.desc"); topPadding: 0 }
                        Item { Layout.fillWidth: true }
                        SegChip {
                            id: teTemplateBtn
                            objectName: "te-template-btn"
                            visible: root.isNew
                            text: I18n.t("editor.tpl.button")
                            onClicked: teTemplateMenu.open()
                            Menu {
                                id: teTemplateMenu
                                objectName: "te-template-menu"
                                readonly property bool ru: I18n.lang === "ru"
                                function applyTpl(descMd: string, steps: list<string>) : void {
                                    const cur = descField.text.trim();
                                    descField.text = cur.length > 0 ? (cur + "\n\n" + descMd) : descMd;
                                    if (steps && steps.length > 0 && root._newChecklist.length === 0) {
                                        const arr = [];
                                        for (let i = 0; i < steps.length; i++) arr.push(steps[i]);
                                        root._newChecklist = arr;
                                        root._checklistRev++;
                                    }
                                    descField.forceActiveFocus();
                                }
                                MenuItem {
                                    text: I18n.t("editor.tpl.bug")
                                    onTriggered: teTemplateMenu.applyTpl(
                                        teTemplateMenu.ru
                                            ? "## Шаги воспроизведения\n1. \n\n## Ожидаемое поведение\n\n## Фактическое поведение\n"
                                            : "## Steps to reproduce\n1. \n\n## Expected behavior\n\n## Actual behavior\n",
                                        teTemplateMenu.ru
                                            ? ["Воспроизвести локально", "Найти причину", "Исправить и добавить тест"]
                                            : ["Reproduce locally", "Find root cause", "Fix and add test"]
                                    )
                                }
                                MenuItem {
                                    text: I18n.t("editor.tpl.feature")
                                    onTriggered: teTemplateMenu.applyTpl(
                                        teTemplateMenu.ru
                                            ? "## Цель\n\n## Критерии приёмки\n- \n"
                                            : "## Goal\n\n## Acceptance criteria\n- \n",
                                        teTemplateMenu.ru
                                            ? ["Проработать API / схему", "Реализация", "Тесты и проверка UI"]
                                            : ["Design API / schema", "Implement core change", "Tests and UI check"]
                                    )
                                }
                                MenuItem {
                                    text: I18n.t("editor.tpl.review")
                                    onTriggered: teTemplateMenu.applyTpl(
                                        teTemplateMenu.ru
                                            ? "## PR / Ветка\n\n## На что обратить внимание\n- Граничные случаи\n- Покрытие тестами\n"
                                            : "## PR / Branch\n\n## Focus areas\n- Edge cases\n- Test coverage\n",
                                        teTemplateMenu.ru
                                            ? ["Проверить дифф", "Прогнать локально", "Оставить ревью"]
                                            : ["Review diff", "Verify locally", "Post review feedback"]
                                    )
                                }
                                MenuItem {
                                    text: I18n.t("editor.tpl.investigation")
                                    onTriggered: teTemplateMenu.applyTpl(
                                        teTemplateMenu.ru
                                            ? "## Гипотезы\n- \n\n## Наблюдения / Логи\n\n## Вывод\n"
                                            : "## Hypotheses\n- \n\n## Observations / Logs\n\n## Conclusion\n",
                                        []
                                    )
                                }
                            }
                        }
                        SegChip {
                            objectName: "desc-expand"
                            iconName: root.descExpanded ? "collapse" : "expand"
                            text: root.descExpanded ? I18n.t("editor.desc.collapse")
                                                    : I18n.t("editor.desc.expand")
                            active: root.descExpanded
                            onClicked: root.descExpanded = !root.descExpanded
                        }
                    }
                    // Grows with the text, from a few lines up to a cap; past
                    // the cap it scrolls inside itself. Expand widens the dialog
                    // and lifts the cap for writing at length.
                    ScrollView {
                        id: descScroll
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.max(root._descMinH,
                                                         Math.min(root._descMaxH, descField.implicitHeight))
                        clip: true
                        // The frame on the scroll, not the text: the code box of
                        // rich drawing sits under the text and over this.
                        background: Rectangle {
                            radius: Theme.radiusLg
                            color: Style.fills ? Theme.panel : "transparent"
                            border.color: descField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                            border.width: descField.activeFocus ? 2 : 1
                        }
                        TextArea {
                            id: descField
                            Accessible.name: I18n.t("editor.label.desc")
                            ContextMenu.menu: TextEditMenu {
                                id: descMenu
                                editor: descField
                                markdown: descPreview
                                markdownDocument: root._originalId
                                onAboutToShow: descMenu.attachmentId = DesktopKeys.attachmentAt(descField)
                            }
                            PointHandler {
                                acceptedButtons: Qt.RightButton
                                onActiveChanged: {
                                    if (active && descField.selectionStart === descField.selectionEnd)
                                        descField.cursorPosition = descField.positionAt(point.position.x, point.position.y);
                                }
                            }
                            objectName: "te-desc"
                            placeholderText: I18n.t("editor.ph.desc")
                            wrapMode: TextEdit.Wrap
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            topPadding: Theme.spLg; bottomPadding: Theme.spLg
                            leftPadding: Theme.spLg; rightPadding: Theme.spLg
                            background: Item {}
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            selectByMouse: true
                            // Tab leaves the description, so Details, Save and
                            // Delete can be reached from the keyboard; it used to
                            // type a tab character and trap focus here. On a
                            // list line Tab / Shift+Tab indent and outdent the
                            // item, and Ctrl+Tab always inserts indentation.
                            // Ctrl+B / I / E / K format here, as in a note.
                            Keys.onShortcutOverride: (event) => {
                                if (descMd.claimsShortcut(event.key, event.modifiers)) event.accepted = true;
                            }
                            Keys.onPressed: (event) => {
                                if (!descField.inputMethodComposing && descPreview.historyKey(event)) return;
                                if (DesktopKeys.atEdge(descField, event)) return;
                                if (event.matches(StandardKey.Paste) && root.pasteAttachment(descField)) {
                                    event.accepted = true;
                                    return;
                                }
                                if (event.key !== Qt.Key_Tab && event.key !== Qt.Key_Backtab) {
                                    // Enter goes on with the list, the box, the quote
                                    // (as in a note). Ctrl+Enter is the dialog's
                                    // Create, never the box toggle it is in a note.
                                    const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                                    if (enter && (event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier) return;
                                    descMd.setSelection(descField.selectionStart, descField.selectionEnd);
                                    if (descMd.handleKey(event.key, event.modifiers)) event.accepted = true;
                                    return;
                                }
                                const back = event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier);
                                if (event.modifiers & Qt.ControlModifier) {
                                    descField.insert(descField.cursorPosition, "  ");
                                    event.accepted = true;
                                    return;
                                }
                                if (root.indentListLine(descField, back)) {
                                    event.accepted = true;
                                    return;
                                }
                                const next = descField.nextItemInFocusChain(!back);
                                if (next) next.forceActiveFocus(back ? Qt.BacktabFocusReason : Qt.TabFocusReason);
                                event.accepted = true;
                            }
                        }
                    }
                    // A pasted error this workspace has met before (APP-159).
                    SeenBeforeHint {
                        Layout.fillWidth: true
                        text: descField.text
                        excludeTaskId: root._originalId
                        onActivated: (hit) => root.seenBeforeActivated(hit)
                    }
                }

                // ── Inline checklist for new tasks ──
                ColumnLayout {
                    objectName: "te-new-checklist"
                    visible: root.isNew
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    spacing: Theme.spXs
                    FieldLabel {
                        text: I18n.t("cmd.preview.checklist")
                              + (root._newChecklist.length > 0 ? "  " + root._newChecklist.length : "")
                        topPadding: 0
                    }
                    Repeater {
                        model: root._checklistRev >= 0 ? root._checklistModelRows() : []
                        delegate: RowLayout {
                            id: stepRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spSm
                            ChecklistMark { size: Theme.fsSm }
                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: stepRow.modelData.label
                                color: Theme.text
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                elide: Text.ElideRight
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: "×"
                                color: rmStepCA.hovered ? Theme.text : Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                ClickArea {
                                    id: rmStepCA
                                    label: stepRow.modelData.label
                                    activeFocusOnTab: false
                                    onActivated: stepRow.modelData.remove()
                                }
                            }
                        }
                    }
                    DesktopField {
                        id: checklistAddField
                        objectName: "te-checklist-add"
                        Layout.fillWidth: true
                        implicitHeight: Theme.px(30)
                        placeholderText: I18n.t("editor.checklist.addPh")
                        color: Theme.text
                        placeholderTextColor: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        leftPadding: Theme.spMd; rightPadding: Theme.spMd
                        background: Rectangle {
                            radius: Theme.radiusMd
                            color: Style.fills ? Theme.panel : "transparent"
                            border.width: checklistAddField.activeFocus ? 2 : 1
                            border.color: checklistAddField.activeFocus && AppController.keyboardNavigation ? Theme.focusRing : Theme.border
                        }
                        Keys.onPressed: (event) => {
                            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                && (event.modifiers & ~Qt.KeypadModifier) === Qt.NoModifier) {
                                const step = checklistAddField.text.trim();
                                if (step.length > 0) {
                                    root._newChecklist = root._newChecklist.concat([step]);
                                    root._checklistRev++;
                                    checklistAddField.text = "";
                                }
                                event.accepted = true;
                            }
                        }
                    }
                }

                // ── Attachments ──
                ColumnLayout {
                    objectName: "te-attachments"
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    spacing: Theme.spSm
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        FieldLabel {
                            text: I18n.t("att.label")
                                  + (root._attachments.length > 0 ? "  " + root._attachments.length : "")
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: root._attachments.length === 0 && !root.narrow
                            textFormat: Text.PlainText
                            text: I18n.t("att.hint.task")
                            color: Theme.textDim
                            font.pixelSize: Theme.fsXs
                            // Two lines before it gives up: a longer language
                            // lost the end of the hint (APP-189).
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        Item { Layout.fillWidth: root._attachments.length > 0 || root.narrow }
                        SegChip {
                            objectName: "te-attach"
                            iconName: "attachment"
                            text: I18n.t("att.button")
                            onClicked: attachDialog.open()
                            ToolTip.visible: hovered || activeFocus
                            ToolTip.delay: 400
                            ToolTip.text: I18n.t("att.button.tip").arg(AppController.keyText("Ctrl+Shift+A"))
                        }
                    }
                    AttachmentChips {
                        id: attachmentChips
                        objectName: "te-attachment-chips"
                        visible: root._attachments.length > 0
                        Layout.fillWidth: true
                        model: root._attachments
                        onRemoveRequested: (attachmentId) => root.removeAttachment(attachmentId)
                    }
                }

                WaitingQuestion {
                    taskId: root.isNew ? "" : root._originalId
                    profileId: root._profileId
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.inset
                    Layout.rightMargin: Theme.inset
                }

                // ── Details: everything that is not needed to pick the task up ──
                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    implicitHeight: 1
                    color: Theme.border
                }
                Item {
                    id: detailsToggle
                    objectName: "te-details-toggle"
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    implicitHeight: detailsRow.implicitHeight + Theme.spSm
                    // On the Tab path between the description and the footer.
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: I18n.t("editor.details")
                    Keys.onSpacePressed: root.detailsOpen = !root.detailsOpen
                    Keys.onReturnPressed: root.detailsOpen = !root.detailsOpen
                    Keys.onEnterPressed: root.detailsOpen = !root.detailsOpen
                    FocusRing {
                        anchors.margins: -Theme.sp2xs
                        radius: Theme.radiusSm
                    }
                    RowLayout {
                        id: detailsRow
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spMd
                        Row {
                            spacing: Theme.spSm
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: root.detailsOpen ? "chevron-down" : "chevron-right"
                                size: Theme.iconSize - 3
                                color: detailsMA.containsMouse ? Theme.text : Theme.textMuted
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: I18n.t("editor.details")
                                color: detailsMA.containsMouse ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                font.weight: Theme.fwTitle
                            }
                        }
                        // What is filled in behind the fold, so a closed Details
                        // still says whether there is anything to look at.
                        Text {
                            visible: !root.detailsOpen
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: root._detailsSummary
                            color: Theme.textDim
                            font.pixelSize: Theme.fsSm
                            elide: Text.ElideRight
                        }
                    }
                    MouseArea {
                        id: detailsMA
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.detailsOpen = !root.detailsOpen
                    }
                }

                GridLayout {
                    id: detailsGrid
                    visible: root.detailsOpen
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    columns: width < Theme.px(476) ? 1 : 2
                    columnSpacing: Theme.spLg
                    rowSpacing: Theme.spSm

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        spacing: Theme.spXs
                        FieldLabel { Layout.fillWidth: true; text: I18n.t("editor.label.ticketId"); wrapMode: Text.Wrap }
                        TextField {
                            id: idField
                            Accessible.name: I18n.t("editor.label.ticketId")
                            ContextMenu.menu: TextEditMenu { editor: idField }
                            objectName: "te-id"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            // Leave the field blank for automatic assignment.
                            // Edit: pre-filled with the current id (still editable).
                            placeholderText: root.isNew ? I18n.t("editor.ph.ticketId")
                                                        : I18n.t("editor.ph.ticketIdEdit")
                            font.family: Theme.fontMono
                            background: FieldBg {}
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                            // Auto-uppercase so a hand-typed id stays canonical (matches
                            // newTaskDraft) — but only while composing a NEW one. A synced
                            // ticket's id is lowercase by construction ("github-1234", from the
                            // provider id), and uppercasing it on open made a plain Save look
                            // like a rename to saveTask: the row was silently re-keyed to
                            // GITHUB-1234, and if that id was taken, the other task was lost.
                            onTextChanged: {
                                if (!root.isNew) return;
                                const up = text.toUpperCase();
                                if (up !== text) text = up;
                            }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        spacing: Theme.spXs
                        FieldLabel { Layout.fillWidth: true; text: I18n.t("editor.label.branch"); wrapMode: Text.Wrap }
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: Theme.spXs
                            TextField {
                                id: branchField
                                Layout.minimumWidth: Theme.px(48)
                                Accessible.name: I18n.t("editor.label.branch")
                                ContextMenu.menu: TextEditMenu { editor: branchField }
                                Layout.fillWidth: true
                                placeholderText: I18n.t("editor.branch.placeholder")
                                font.family: Theme.fontMono
                                background: FieldBg {}
                                color: Theme.text
                                placeholderTextColor: Theme.textDim
                            }
                            SegChip {
                                objectName: "te-branch-current"
                                Layout.maximumWidth: Math.max(Theme.chipH, parent.width * 0.62)
                                ToolTip.visible: hovered || activeFocus
                                ToolTip.text: text
                                ToolTip.delay: 450
                                visible: AppController.focusedBranch.length > 0 && AppController.focusedBranch !== "(detached HEAD)" && branchField.text.length === 0
                                iconName: "branch"
                                text: I18n.t("editor.branch.useCurrent").arg(AppController.focusedBranch)
                                onClicked: branchField.text = AppController.focusedBranch
                            }
                        }
                    }

                    FieldLabel {
                        Layout.columnSpan: detailsGrid.columns
                        Layout.fillWidth: true
                        text: I18n.t("editor.label.recurrence")
                    }
                    AppComboBox {
                        Layout.columnSpan: detailsGrid.columns
                        id: recurBox
                        Accessible.name: I18n.t("editor.label.recurrence")
                        objectName: "te-recurrence"
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        readonly property var _base: ["", "every:day", "every:week", "every:weekday",
                                                      "every:mon", "every:tue", "every:wed", "every:thu", "every:fri",
                                                      "every:sat", "every:sun", "every:month", "every:2:week"]
                        // A rule the list does not name ("every:month:15", from
                        // capture) is shown as itself, so saving the editor
                        // does not quietly turn it into "none".
                        property string _extra: ""
                        // The last row, "Custom interval…" (B7), is not a rule:
                        // it opens a field over the box where the interval is
                        // typed ("every 3 weeks", "пн, ср").
                        readonly property var _vals: (_extra.length > 0 ? _base.concat([_extra]) : _base).concat(["custom"])
                        property int _prevIndex: 0
                        property bool _customOpen: false
                        property bool _customBad: false
                        function setRecurrence(r) {
                            _extra = (r.length > 0 && _base.indexOf(r) < 0) ? r : "";
                            currentIndex = Math.max(0, _vals.indexOf(r));
                            _customOpen = false;
                        }
                        function value() {
                            const v = _vals[currentIndex] || "";
                            return v === "custom" ? "" : v;
                        }
                        function _label(r) {
                            const interval = TaskDates.intervalTitle(r);
                            if (interval.length > 0) return interval;
                            const m = /^every:month:(\d+)$/.exec(r);
                            return m ? I18n.t("editor.recur.monthlyOn").arg(m[1]) : r;
                        }
                        function openCustom() {
                            recurBox.currentIndex = recurBox._prevIndex;
                            recurBox._customBad = false;
                            recurBox._customOpen = true;
                            recurCustomField.text = "";
                            Qt.callLater(recurCustomField.forceActiveFocus);
                        }
                        function applyCustom(text) {
                            const rule = AppController.recurrenceFromText(text);
                            if (rule.length === 0) { recurBox._customBad = true; return false; }
                            recurBox.setRecurrence(rule);
                            recurBox.forceActiveFocus();
                            return true;
                        }
                        onCurrentIndexChanged: { titleReadTimer.restart(); if (_vals[currentIndex] !== "custom") _prevIndex = currentIndex; }
                        onActivated: (i) => { if (recurBox._vals[i] === "custom") recurBox.openCustom(); }
                        // Down on the closed box steps the rules; it stops at
                        // the last one rather than opening the custom field.
                        Keys.onDownPressed: (e) => {
                            e.accepted = !recurBox.popup.visible && recurBox._vals[recurBox.currentIndex + 1] === "custom";
                        }
                        model: [I18n.t("editor.recur.none"), I18n.t("editor.recur.daily"),
                                I18n.t("editor.recur.weekly"), I18n.t("editor.recur.weekdays"),
                                I18n.t("editor.recur.everyMon"), I18n.t("editor.recur.everyTue"),
                                I18n.t("editor.recur.everyWed"), I18n.t("editor.recur.everyThu"),
                                I18n.t("editor.recur.everyFri"), I18n.t("editor.recur.everySat"),
                                I18n.t("editor.recur.everySun"), I18n.t("editor.recur.monthly"),
                                I18n.t("recur.biweekly")]
                               .concat(_extra.length > 0 ? [_label(_extra)] : [])
                               .concat([I18n.t("recur.custom")])
                        // Over the box while it is open: Enter sets the rule,
                        // Esc leaves the one there was.
                        DesktopField {
                            id: recurCustomField
                            Accessible.name: I18n.t("editor.label.recurrence")
                            objectName: "te-recurrence-custom"
                            visible: recurBox._customOpen
                            anchors.fill: parent
                            z: 2   // over the box's caret too
                            font.family: Theme.fontUi
                            color: Theme.text
                            placeholderText: I18n.t("recur.custom.ph")
                            placeholderTextColor: Theme.textDim
                            background: FieldBg {
                                border.color: recurBox._customBad ? Theme.danger : focused ? Theme.focusRing : Theme.fieldBorder
                            }
                            onTextChanged: recurBox._customBad = false
                            onAccepted: recurBox.applyCustom(recurCustomField.text)
                            onActiveFocusChanged: if (!activeFocus) recurBox._customOpen = false
                            Keys.onEscapePressed: (e) => { recurBox._customOpen = false; recurBox.forceActiveFocus(); e.accepted = true; }
                            Keys.onReturnPressed: (e) => { recurCustomField.accepted(); e.accepted = true; }
                            Keys.onEnterPressed: (e) => { recurCustomField.accepted(); e.accepted = true; }
                            ToolTip.visible: recurCustomField.visible && recurCustomField.activeFocus
                            ToolTip.text: recurBox._customBad ? I18n.t("recur.custom.err") : I18n.t("recur.custom.hint")
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        spacing: Theme.spXs
                        FieldLabel { Layout.fillWidth: true; text: I18n.t("editor.label.labels"); wrapMode: Text.Wrap }
                        TextField {
                            id: labelsField
                            Accessible.name: I18n.t("editor.label.labels")
                            ContextMenu.menu: TextEditMenu { editor: labelsField }
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            placeholderText: "backlog, infra"
                            background: FieldBg {}
                            color: Theme.text
                            placeholderTextColor: Theme.textDim
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        spacing: Theme.spXs
                        FieldLabel { Layout.fillWidth: true; text: I18n.t("editor.label.estimate"); wrapMode: Text.Wrap }
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: Theme.spMd
                            TextField {
                                id: estimateField
                                Layout.minimumWidth: Theme.px(40)
                                Accessible.name: I18n.t("editor.label.estimate")
                                onTextChanged: titleReadTimer.restart()
                                ContextMenu.menu: TextEditMenu { editor: estimateField }
                                Layout.fillWidth: true
                                placeholderText: "45"
                                font.family: Theme.fontUi
                                font.features: Theme.tabularNums
                                validator: IntValidator { bottom: 0; top: 100000 }
                                background: FieldBg {}
                                color: Theme.text
                                placeholderTextColor: Theme.textDim
                            }
                            // A toggle in the same pill style as every other button
                            // here; the stock CheckBox was a black square.
                            PillButton {
                                id: somedayBox
                                small: root.narrow
                                objectName: "te-someday"
                                checkable: true
                                selected: checked
                                text: I18n.t("editor.someday")
                                // Parking a task as "someday" files it under Backlog. Reflect
                                // that in the status box immediately; saveTask enforces it too.
                                onCheckedChanged: if (checked) {
                                    const bi = root.statusList().indexOf("backlog");
                                    if (bi >= 0) workflow.choose("backlog");
                                }
                                ToolTip.visible: hovered || visualFocus
                                ToolTip.delay: 400
                                ToolTip.text: I18n.t("editor.someday.hint")
                            }
                        }
                    }
                }

                // ── History (APP-165): what happened to this task, newest
                // first. Folded by default; the fold says how many events.
                Rectangle {
                    visible: historyToggle.visible
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    implicitHeight: 1
                    color: Theme.border
                }
                Item {
                    id: historyToggle
                    objectName: "te-history-toggle"
                    visible: !root.isNew && root._history.length > 0
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    implicitHeight: historyHead.implicitHeight + Theme.spSm
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: historyHead.text
                    Keys.onSpacePressed: root.historyOpen = !root.historyOpen
                    Keys.onReturnPressed: root.historyOpen = !root.historyOpen
                    Keys.onEnterPressed: root.historyOpen = !root.historyOpen
                    FocusRing {
                        anchors.margins: -Theme.sp2xs
                        radius: Theme.radiusSm
                    }
                    Row {
                        id: historyHeadRow
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.spSm
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: root.historyOpen ? "chevron-down" : "chevron-right"
                            size: Theme.iconSize - 3
                            color: historyMA.containsMouse ? Theme.text : Theme.textMuted
                        }
                        Text {
                            id: historyHead
                            objectName: "te-history-head"
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            text: I18n.t("editor.history").arg(root._history.length)
                            color: historyMA.containsMouse ? Theme.text : Theme.textMuted
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            font.weight: Theme.fwTitle
                        }
                    }
                    MouseArea {
                        id: historyMA
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.historyOpen = !root.historyOpen
                    }
                }
                ColumnLayout {
                    objectName: "te-history"
                    visible: root.historyOpen && historyToggle.visible
                    Layout.fillWidth: true
                    Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
                    spacing: Theme.spXs
                    Repeater {
                        model: root.historyOpen ? root._historyRows : []
                        delegate: RowLayout {
                            id: histRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Theme.spMd
                            Text {
                                textFormat: Text.PlainText
                                text: histRow.modelData.when
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.features: Theme.tabularNums
                                font.pixelSize: Theme.fsXs
                            }
                            Text {
                                objectName: "te-history-line"
                                Layout.fillWidth: true
                                text: histRow.modelData.text
                                textFormat: Text.PlainText
                                color: Theme.text
                                font.pixelSize: Theme.fsSm
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                Item { implicitHeight: 1 }
            }
        }

        // ── Footer: always on screen, however long the body gets ──
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Theme.border
        }
        AutomaticFocus {
            id: focusOffer
            objectName: "te-focus-offer"
            Layout.fillWidth: true
            Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
            Layout.topMargin: Theme.spSm
            eligible: root.visible && root.isNew && !remind.active && !somedayBox.checked
                      && !scheduledField.text.trim() && !root._titlePlan && !(sameTime.checked && deadlineField.text.trim())
                      && root._targetProfileId === AppController.activeProfileId
            statusId: workflow.selected
            minutes: parseInt(estimateField.text || "0") || (root._titleChips.find(c => c.kind === "estimate") || {}).minutes || 0
        }
        Text {
            objectName: "te-error"
            visible: root._error.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
            Layout.topMargin: Theme.spMd
            text: root._error
            textFormat: Text.PlainText
            color: Theme.danger
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }
        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: root._gutter; Layout.rightMargin: root._gutter
            Layout.topMargin: root.compact ? Theme.spMd : Theme.spLg
            Layout.bottomMargin: root.compact ? Theme.spMd : Theme.spLg
            columns: root.narrow && !root.isNew ? 1 : 2
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spSm
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: !root.isNew
                spacing: Theme.spSm
                PillButton {
                    objectName: "te-delete"
                    visible: !root.isNew
                    text: I18n.t("common.delete")
                    danger: true
                    onClicked: {
                        // Delete the row that was opened, keyed by the stable
                        // open-time id — NOT the live idField, which the user may
                        // have edited (Save threads _originalId for the same reason).
                        root._backToOwnProfile();
                        AppController.deleteTask(root._originalId);
                        root.close();
                    }
                }
                // Archive one task without leaving the editor for a menu. Pending
                // edits are saved first, so the archived task is the edited one.
                PillButton {
                    objectName: "te-archive"
                    visible: !root.isNew
                    text: root._archived ? I18n.t("editor.btn.unarchive") : I18n.t("editor.btn.archive")
                    onClicked: {
                        const wasArchived = root._archived;
                        if (root.isDirty() && !root._commit()) return;
                        const id = idField.text.trim().length > 0 ? idField.text.trim() : root._originalId;
                        root._backToOwnProfile();
                        AppController.setArchived(id, !wasArchived);
                        root.close();
                    }
                }
                Item { Layout.fillWidth: true }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.columnSpan: root.isNew ? 2 : 1
                spacing: Theme.spMd
                Item { Layout.fillWidth: true }
                PillButton {
                    objectName: "te-cancel"
                    text: I18n.t("common.cancel")
                    onClicked: root.requestClose()
                }
                PillButton {
                    objectName: "te-save"
                    text: I18n.t(root.isNew ? "editor.btn.createTask" : root._isTicket ? "editor.btn.saveHere" : "editor.btn.save")
                    keyHint: root.narrow ? "" : AppController.keyText("Ctrl+Enter")
                    actionHint: root.narrow ? AppController.keyText("Ctrl+Enter") : ""
                    primary: true
                    onClicked: root._save()
                }
            }
        }
    }

    // ── Unsaved changes: save, discard or keep editing ──
    Popup {
        PopupArrival { popup: discardPrompt }
        id: discardPrompt
        objectName: "te-discard-prompt"
        property bool switching: false
        parent: root.contentItem
        anchors.centerIn: parent
        modal: true
        focus: true
        closePolicy: switching ? Popup.CloseOnPressOutside : Popup.NoAutoClose
        padding: Theme.inset
        width: Math.min(Theme.px(500), root.width - 2 * Theme.inset)
        background: ModalSurface {}
        Overlay.modal: ModalScrim {}
        // Bare letters decided it: typing on after Esc, a word that began
        // with d discarded the task and the rest of it hit the board's keys
        // (IDIOT-DOC-19). Only Esc, Enter and Ctrl+D answer now, not in the
        // first moments, and every other key stays here.
        property real _openedAt: 0
        onOpened: { discardPrompt._openedAt = Date.now(); promptBody.forceActiveFocus(); }
        onClosed: discardPrompt.switching = false
        function dismissTop() { discardPrompt.keep(); }
        function keep() { root._afterPrompt = null; discardPrompt.close(); titleField.forceActiveFocus(); }
        function discard() {
            const transfer = discardPrompt.switching;
            discardPrompt.close();
            if (transfer) { root._carryToQuick(); return; }
            root.close();
            root._runAfterPrompt();
        }
        // A refused save keeps the editor open and the next step waiting.
        function save() { discardPrompt.close(); if (root._save()) root._runAfterPrompt(); else root._afterPrompt = null; }
        contentItem: ColumnLayout {
            id: promptBody
            spacing: Theme.spLg
            focus: true
            Keys.onPressed: (e) => {
                if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) return;  // to the buttons
                e.accepted = true;
                if (e.isAutoRepeat || Date.now() - discardPrompt._openedAt < 400) return;  // the burst it opened in
                if (e.key === Qt.Key_Escape) discardPrompt.keep();
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                    if (discardPrompt.switching) discardPrompt.keep();
                    else discardPrompt.save();
                }
                else if (e.key === Qt.Key_D && (e.modifiers & Qt.ControlModifier)) discardPrompt.discard();
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t(discardPrompt.switching ? "capture.switchTitle" : "editor.dirty.title")
                color: Theme.text
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
                wrapMode: Text.Wrap
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: I18n.t(discardPrompt.switching ? "capture.switchBody" : "editor.dirty.body")
                color: Theme.textMuted
                font.pixelSize: Theme.fsMd
                wrapMode: Text.Wrap
            }
            GridLayout {
                id: promptButtons
                Layout.fillWidth: true
                columns: discardPrompt.availableWidth < Theme.px(discardPrompt.switching ? 340 : 410) ? 1 : 4
                columnSpacing: Theme.spMd
                rowSpacing: Theme.spSm
                PillButton {
                    objectName: "te-dirty-discard"
                    text: I18n.t(discardPrompt.switching ? "capture.switchDrop" : "editor.dirty.discard")
                    keyHint: AppController.keyText("Ctrl+D")
                    danger: true
                    onClicked: discardPrompt.discard()
                }
                Item { visible: promptButtons.columns > 1; Layout.fillWidth: true }
                PillButton {
                    objectName: "te-dirty-keep"
                    text: I18n.t(discardPrompt.switching ? "capture.switchStay" : "editor.dirty.keep")
                    keyHint: "Esc"
                    primary: discardPrompt.switching
                    onClicked: discardPrompt.keep()
                }
                PillButton {
                    objectName: "te-dirty-save"
                    visible: !discardPrompt.switching
                    text: I18n.t("editor.btn.save")
                    keyHint: "↵"
                    primary: true
                    onClicked: discardPrompt.save()
                }
            }
        }
    }

    // A small toggle / action chip matching Tabless 2 surfaces.
    component SegChip: Rectangle {
        id: seg
        property string text
        property string iconName: ""
        property bool active: false
        readonly property bool hovered: segMA.containsMouse
        signal clicked()
        radius: Theme.radiusMd
        color: active ? Theme.accentSoft : (segMA.containsMouse ? Theme.surfaceCardHover : (Style.fills ? Theme.panel2 : "transparent"))
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.color: activeFocus && AppController.keyboardNavigation ? Theme.focusRing : active ? Theme.withAlpha(Theme.accent, 0.5) : Theme.border
        border.width: activeFocus ? 2 : 1
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: seg.text
        Keys.onSpacePressed: seg.clicked()
        Keys.onReturnPressed: seg.clicked()
        Keys.onEnterPressed: seg.clicked()
        Accessible.onPressAction: seg.clicked()
        implicitWidth: segT.implicitWidth + (seg.iconName.length > 0 ? segIcon.width + segRow.spacing : 0) + 2 * Theme.spSm
        implicitHeight: Math.max(Theme.px(24), segRow.implicitHeight + 6)
        Row {
            id: segRow
            anchors.centerIn: parent
            spacing: Theme.spXs
            Icon {
                id: segIcon
                visible: seg.iconName.length > 0
                anchors.verticalCenter: parent.verticalCenter
                name: seg.iconName
                size: Theme.iconSize - 4
                color: seg.active ? Theme.accentStrong : (segMA.containsMouse ? Theme.text : Theme.textDim)
            }
            Text {
                id: segT
                width: Math.max(0, seg.width - 2 * Theme.spSm - (seg.iconName.length > 0 ? segIcon.width + segRow.spacing : 0))
                elide: Text.ElideMiddle
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: seg.text
                color: seg.active ? Theme.accentStrong : (segMA.containsMouse ? Theme.text : Theme.textMuted)
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.weight: seg.active ? Theme.fwTitle : Theme.fwBody
            }
        }
        MouseArea {
            id: segMA
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: seg.clicked()
        }
    }

    // The description drawn as a note is in rich (APP-313): one text, its
    // markup shown only on the line being edited. It replaced Text / Preview.
    MdLivePreview {
        id: descPreview
        editor: descField
        controller: descMd
        documentKey: JSON.stringify([root._targetProfileId, root._fileOwner])
        flickable: descScroll.contentItem as Flickable
        headingScale: 1.3
        onInternalLinkActivated: (kind, target) => root.descLinkActivated(kind, target)
    }
    // The description's markdown keys (MdEditOps), shared with Notes.
    MarkdownEditorController {
        id: descMd
        target: descField.textDocument
        cursorPosition: descField.cursorPosition
        selectionStart: descField.selectionStart
        selectionEnd: descField.selectionEnd
        onSelectionRequested: (start, end) => {
            if (start === end) descField.cursorPosition = start;
            else descField.select(start, end);
        }
    }

    component FieldLabel: Text {
        color: Theme.textMuted
        textFormat: Text.PlainText
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
        font.weight: Theme.fwTitle
        topPadding: Theme.sp2xs
    }
    component FieldBg: FieldFrame {}

}
