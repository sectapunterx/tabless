pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Controls
import QtQuick.Layouts
import TodoCpp
import "TaskDates.js" as TaskDates
import "EventRule.js" as EventRule

Popup {
    PopupArrival { popup: root; immediate: true }
    id: root
    objectName: "quick-capture-popup"
    // Standalone it is the whole window — there is nothing behind it to
    // dim or block, so no scrim.
    modal: !root.standalone
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: 0
    // Both the in-app and standalone window use the same keyboard and mouse actions.
    margins: Theme.spSm
    // A plus in a column is a local action. The application shortcut and
    // standalone window still use the centred, unrestricted editor.
    property Item columnAnchor: null
    readonly property bool inColumn: !!columnAnchor && !standalone
    readonly property int gutter: root.inColumn ? Theme.spLg : Theme.inset
    dim: root.modal && !root.inColumn
    readonly property point anchorAt: {
        const col = root.columnAnchor, owner = root.parent;
        if (!col || !owner || !owner.width || !owner.height) return Qt.point(0, 0);
        const point = col.mapToItem(owner, 0, 0);
        return Qt.point(Math.round(Math.min(Math.max(root.margins, point.x), owner.width - width - root.margins)),
                        Math.round(Math.min(Math.max(root.margins, point.y), owner.height - height - root.margins)));
    }
    width: Theme.popupWidth(root.inColumn ? Math.max(Theme.px(352), Math.min(Theme.px(460), columnAnchor.width)) : Theme.px(600), Overlay.overlay)
    height: Theme.popupHeight(implicitHeight, Overlay.overlay)
    readonly property bool _compact: width < Theme.px(500) || (!!Overlay.overlay && Overlay.overlay.height < Theme.px(540))
    // Standalone: hosted by CaptureWindow, a small window of its own that the
    // global hotkey brings up without the main window. The popup sits at the
    // top of that window so the mention dropdown has room below it.
    property bool standalone: false
    anchors.centerIn: (root.standalone || root.inColumn) ? undefined : Overlay.overlay
    x: root.inColumn ? root.anchorAt.x : root.standalone ? Math.round((root.parent.width - root.width) / 2) : 0
    y: root.inColumn ? root.anchorAt.y : root.standalone ? Math.min(Theme.sp2xl, Math.max(Theme.spSm, (root.parent.height - height) / 2)) : 0

    Overlay.modal: ModalScrim {}

    // What was just created, for the confirmation the owner shows: a toast in
    // the app, an OS notification when captured from outside it. `taskId` is
    // the task behind it, if any, so clicking the notification can open it.
    signal captured(string title, string body, string taskId, string personId, bool simpleTask)
    // The "seen this before" hint under the field was clicked (APP-159).
    signal seenBeforeActivated(var hit)
    // Tab: the task document with what was typed (APP-266). Only in the app;
    // the standalone capture keeps Tab for moving on.
    signal openFullRequested(var draft)
    // Mode switcher: flip Ctrl+N from quick capture to the full task form,
    // carrying over typed text, chosen column, and target profile.
    signal switchToFullRequested(string text, string statusId, string pickedProfileId, var options)
    // "APP-101 is already there — open it?"
    signal openTaskRequested(string id)

    property var _preview: ({ok: false})
    // The parse of the current text (AppController.captureParse).
    property var _parsed: ({})
    // Recognised phrases taken back with a chip's ×: words again, for this
    // input only.
    property var _rejected: []
    property bool _literal: false
    readonly property bool _hasReading: root._literal || root._askLines || remind.active || root._asPing
        || !!root._parsed.ticketKey || !!root._parsed.profileAmbiguous || !!root._parsed.recurrence
        || (root._parsed.marks || []).length > 0
        || (!!root._parsed.desc && inputField.text.indexOf("//") >= 0)
    function _toggleLiteral() {
        root._literal = !root._literal;
        at.dismiss();
        root._hint = "";
        root._refreshPreview();
        if (root._askLines) root._prepareBatch();
        inputField.forceActiveFocus();
    }
    // The column the task goes to (APP-266 chip "Column").
    readonly property string _status: workflow.selected
    TaskColumns {
        id: workflow
        profileId: root._askLines ? (root._pickedProfileId || root._origin) : root._targetId
        watching: root.visible && !root._submitting
    }
    // The profile picked in the header's "in … v" menu: where the task goes,
    // the app switching there only on submit, as the Ctrl N editor does. Esc
    // leaves the app where it was (F1-new-7).
    property string _pickedProfileId: ""
    property string _openStatus: ""
    property var _beside: null
    readonly property bool inserting: !!root._beside && root._beside.status === root._status
        && root._beside.profile === root._targetId && !root._askLines && !root._asPing
    function openBeside(task, below, manual) {
        const beside = manual ? {profile: AppController.activeProfileId, status: task.status,
            id: task.id, below: below} : null;
        root._openPrefill("", task.status, "", {beside: beside}, null);
    }
    function _locate(draft) {
        draft.status = root._status;
        if (root.inserting) draft._beside = root._beside;
    }
    property string _overridePriority: ""
    // "+" on a column: the input, already pointed at that column.
    function openIn(statusId, anchor) {
        root._openPrefill("", statusId, "", null, anchor);
    }
    // Several lines came in one paste: asked once, "N tasks or one?".
    property bool _pastedLines: false
    property bool _askLines: false
    property int _prevNewlines: 0
    property string _title: ""
    // Ctrl+Shift+Enter adds and stays open for the next item; this is what the
    // last one became, shown in place of a toast the popup would cover.
    property bool keepOpen: false
    property string _lastAdded: ""
    // Enter with nothing but a date ("tomorrow") used to do nothing at all.
    property string _hint: ""
    property string _origin: ""
    property bool _submitting: false
    // The palette can hand us a new line while another one is parked.
    // Keep the older drafts in the same profile and resume them in order.
    property var _previousDrafts: []
    property var widgetRequest: null
    property var _otherDrafts: []
    property var _openOptions: null
    property var _batchRows: []
    readonly property string _commonDestination: {
        const rows = root._batchRows;
        if (!root._askLines || !rows.length || !rows[0].valid) return "";
        const first = rows[0];
        return rows.every(row => row.valid && row.kind === first.kind && row.profileId === first.profileId
                          && row.column === first.column) ? first.destination : "";
    }
    property date _batchAt: new Date()
    readonly property int _batchCursor: {
        if (!root._askLines) return -1;
        const lines = inputField.text.split("\n");
        const line = inputField.text.slice(0, inputField.cursorPosition).split("\n").length - 1;
        if (!lines[line] || !lines[line].trim()) return -1;
        return lines.slice(0, line).filter(s => s.trim().length > 0).length;
    }
    property string _contactMode: ""
    readonly property string _targetId: String(root._parsed.profileId || root._pickedProfileId || root._origin || AppController.activeProfileId)
    readonly property bool _canPing: (root._parsed.handles || []).length > 0 && !root._parsed.recurrence && !meetingBox.checked
        && root._classifyKind(root._parsed.cleanInput || "") === "contact" && !root._preview.due
    readonly property bool _asPing: root._canPing && (root._contactMode === "contact"
        || (!root._contactMode && !root._preview.ok && !remind.active && !remind.dismissed))
    // Opening the task with Tab is also a save. It must not turn a
    // contact, a meeting or lines awaiting review into a plain task.
    readonly property bool _tabTask: !root.standalone && !root._askLines && !remind.info.found && !root._asPing
        && !meetingBox.checked && !(root._pastedLines && root._lineCount() > 1)
    function _draftOptions() {
        return {text: inputField.text, picked: root._pickedProfileId, status: root._status, rejected: root._rejected, literal: root._literal,
                skipFocus: focusOffer.skipped, dismissed: remind.dismissed, choice: remind.choosing ? remind.choiceKey() : "",
                meeting: meetingBox.checked, priority: root._overridePriority, pasted: root._pastedLines,
                bookings: root._askLines ? root._batchRows.map(row => ({profileId: row.profileId, book: row.book})) : [],
                branch: root.linkBranch ? root._branch : "", contact: root._contactMode, beside: root._beside};
    }
    function _persist() {
        if (!root._origin || root._submitting) return;
        if (root.widgetRequest) {
            const options = root._draftOptions();
            options.review = true;
            if (Workspace.saveWidgetReview(root.widgetRequest, options))
                root.widgetRequest.text = options.text;
        } else root._saveDraft(root._draftOptions());
    }
    function _saveDraft(current) {
        const previous = root._previousDrafts;
        if (previous.length) {
            if (current.text && current.text.trim()) current.previous = previous;
            else {
                current = Object.assign({}, previous[0]);
                if (previous.length > 1) current.previous = previous.slice(1);
            }
        }
        AppController.saveCaptureDraft(root._origin, current);
    }
    function _refused(message) {
        root._hint = message || I18n.t("editor.err.refused");
        inputField.forceActiveFocus();
        return false;
    }
    function _pickProfile(id) {
        const batch = root._pastedLines && root._lineCount() > 1;
        if (!batch) {
            root._refreshPreview();
            // The profile menu supersedes a typed +Name. Remove just this
            // token before parsing again so the old target cannot win on Enter.
            const p = root._parsed;
            if (p.profileStart >= 0 && (p.profileAmbiguous || p.profileId !== id)) {
                inputField.remove(p.profileStart, p.profileEnd);
            }
        }
        root._pickedProfileId = id === root._origin ? "" : id;
        root._refreshPreview();
        if (root._askLines) root._prepareBatch();
    }
    function _useTarget() {
        if (root._parsed.profileAmbiguous) return root._refused(I18n.t("capture.ambiguousProfile"));
        if (!root._targetId || !AppController.profileById(root._targetId).id) return root._refused();
        const status = root._status;
        workflow.refresh();
        if (status !== root._status) return root._refused(I18n.t("capture.reviewChanges"));
        AppController.activeProfileId = root._targetId;
        return AppController.activeProfileId === root._targetId || root._refused();
    }
    function _openTask(id) {
        root._persist();
        root._submitting = true;
        try {
            if (!root._useTarget() || !AppController.taskById(id).id) return root._refused();
            root.close();
            root.openTaskRequested(id);
        } finally { root._submitting = false; }
    }
    function _remindExisting(match) {
        root._submitting = true;
        try {
            remind.refresh();
            if (!remind.active || !remind.confirmPreview()) return root._refused(I18n.t(remind.info.expired ? "self.expired" : "self.checkTime"));
            if (root._targetId !== match.profileId || !root._useTarget()) return root._refused();
            const d = remind.draft();
            if (!remind._valid(d.remindAt) || !AppController.addCapturedReminder(match, d.remindAt)) return root._refused();
            root._finish({title: remind.summaryText(d), body: match.title, taskId: match.id});
        } finally { root._submitting = false; }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            if (!root.visible || root._submitting || !root._origin || root._origin === AppController.activeProfileId) return;
            root.close();
        }
        function onFlushEditorsRequested() { if (root.opened) root._persist(); }
    }
    // A title longer than this keeps its first part; the rest becomes the
    // description (IDIOT-SHELL-16).
    readonly property int maxTitleLength: root._parsed.titleLimit || 0

    // A name alone is not an address. Preserve unresolved and ambiguous
    // handles literally, including in meeting attendees.
    function _resolvePeopleNames(handles) {
        const resolved = [];
        for (const handle of handles || []) {
            const id = AppController.personIdForHandle(handle);
            if (resolved.some(x => id ? x.id === id : x.handle === handle)) continue;
            const person = id ? AppController.personById(id) : null;
            resolved.push({id, handle, name: person && person.id ? person.name : ""});
        }
        return resolved.map(x => !x.name ? "@" + x.handle
            : resolved.some(y => x !== y && y.name === x.name) ? x.name + " @" + x.handle : x.name);
    }

    property string _urlMatchId: ""
    property string _urlMatchLabel: ""
    function _checkUrlMatch(raw) {
        const m = /https?:\/\/\S+/.exec(String(raw || ""));
        if (!m) { root._urlMatchId = ""; root._urlMatchLabel = ""; return; }
        const hit = AppController.findTaskByExternalUrl(m[0]);
        if (hit && hit.id) {
            root._urlMatchId = String(hit.id);
            root._urlMatchLabel = String(hit.key || hit.id) + (hit.title ? " · " + String(hit.title) : "");
        } else {
            root._urlMatchId = "";
            root._urlMatchLabel = "";
        }
    }

    function _refreshPreview(reference) {
        previewTimer.stop();
        const raw = inputField.text;
        const now = reference || new Date();
        let p = AppController.captureParse(raw, now, root._rejected, root._pickedProfileId || root._origin, root._literal);
        root._checkUrlMatch((p.profileId || root._pickedProfileId || root._origin) === AppController.activeProfileId ? raw : "");
        // "напомни мне …" (dogfood 2026-10-22): read now, its phrase marked.
        remind.refresh(now);
        if (remind.active) {
            p = Object.assign({}, p);
            p.marks = (p.marks || []).concat([{ start: remind.info.phraseStart, end: remind.info.phraseEnd, kind: "remind" }]);
        }
        root._parsed = p;
        const when = p.when && p.when.getTime && !isNaN(p.when.getTime()) ? p.when : null;
        const due = p.due && p.due.getTime && !isNaN(p.due.getTime()) ? p.due : null;
        _preview = {
            ok: when !== null || due !== null, raw: raw, target: root._targetId,
            // The meeting / focus block goes at "when"; a deadline alone books nothing.
            start: when, hasTime: when !== null && p.whenHasTime,
            end: p.whenEnd,
            due: due, dueHasTime: due !== null && p.dueHasTime,
            remind: p.remind && p.remind.getTime && !isNaN(p.remind.getTime()) ? p.remind : null,
            whenPast: !!p.whenPast, duePast: !!p.duePast,
            estimate: p.estimateMinutes
        };
        _title = p.title;
    }

    // Detect intent from free-text. Returns "focus" | "sync" | "ticket" | "none".
    //  focus  → schedule a focus block in the calendar
    //  sync   → schedule a meeting-style event (with созвоны)
    //  ticket → task only, NO calendar entry
    //  none   → task only, no calendar entry (default — was "focus" before)
    // Forwards to heap::text::classifyKind (C++, unit-tested).
    function _classifyKind(text) {
        return AppController.classifyTaskKind(text || "");
    }

    // "Tomorrow, Thu 1 Oct, 15:00" — the day named the way people say it when
    // it is close, then the date so it can be checked at a glance.
    function _when(d, hasTime) {
        const today = new Date();
        today.setHours(0, 0, 0, 0);
        const day = new Date(d.getFullYear(), d.getMonth(), d.getDate());
        const diff = Math.round((day - today) / 86400000);
        const rel = ["quick.day.yesterday", "quick.day.today", "quick.day.tomorrow",
                     "quick.day.afterTomorrow"][diff + 1];
        let out = rel ? I18n.t(rel) + ", " + I18n.fmtDate(d, "weekdayDay")
                      : I18n.fmtDate(d, "longWeekday");
        if (hasTime) out += ", " + I18n.fmtTime(d);
        return out;
    }
    // A chip's date as the sheet writes it: "пт, 9 окт · 11:00" (R3-098);
    // the toast keeps the relative word.
    function _chipWhen(d, hasTime) {
        let out = I18n.fmtDate(d, "weekdayDay");
        if (hasTime) out += " · " + I18n.fmtTime(d);
        return out;
    }
    // "из ветки fix/APP-105 — связать?" (R3-097): the checked-out branch,
    // offered as the new task's branch; a click takes it, a second drops it.
    property bool linkBranch: false
    readonly property string _branch: AppController.focusedBranch === "(detached HEAD)" ? "" : AppController.focusedBranch
    function _cap(t) { return t.charAt(0).toUpperCase() + t.slice(1); }

    function _recurLabel(r) { return TaskDates.recurrenceText(r); }

    function _statusName(id) {
        return workflow.nameOf(id);
    }

    // The confirmation for what a capture made, written to be read in a
    // notification: the headline says what it is and where it went, the body
    // gives the title in quotes and then only the things that were set.
    //   kind  "task" | "focus" | "meeting" | "untimedMeeting"
    //   ev    the booked event, for a meeting
    function _summary(kind: string, draft: var, ev: var): var {
        const lines = [I18n.t("quick.quote").arg(draft.title)];
        const plan = Object.assign({}, draft);  // when: plan.scheduledAt
        let title;
        if (kind === "meeting") {
            title = I18n.t("quick.done.meeting." + ev.type);
            lines.push(root._cap(root._when(plan.scheduledAt, false)) + ", "
                       + AppController.eventHourLabel(ev.start) + "–" + AppController.eventHourLabel(ev.end));
            if (ev.attendees) lines.push(I18n.t("quick.done.with").arg(ev.attendees));
        } else if (kind === "focus") {
            title = I18n.t("quick.done.focus");
            lines.push(root._cap(root._when(plan.scheduledAt, true)));
        } else {
            title = I18n.t("quick.done.task").arg(root._statusName(draft.status));
            // When and the deadline, each named (APP-245).
            if (plan.scheduledAt && plan.scheduledAt.getTime && !isNaN(plan.scheduledAt.getTime()))
                lines.push(I18n.t("quick.done.when").arg(root._when(plan.scheduledAt, plan.scheduledHasTime)));
            if (draft.dueAt && draft.dueAt.getTime && !isNaN(draft.dueAt.getTime()))
                lines.push(I18n.t("quick.done.due").arg(root._when(draft.dueAt, draft.dueHasTime)));
            if (kind === "untimedMeeting") lines.push(I18n.t("quick.done.noTime"));
        }
        if (draft.recurrence)
            lines.push(I18n.t("quick.done.repeat").arg(root._recurLabel(draft.recurrence)));
        if (root._parsed.priority || root._overridePriority)
            lines.push(I18n.t("quick.done.priority").arg(draft.priority));
        if (draft.labels && draft.labels.length > 0)
            lines.push(I18n.t("quick.done.labels").arg(draft.labels.join(", ")));
        if (root._parsed.ticketKey && draft.id === root._parsed.ticketKey)
            lines.push(I18n.t("quick.done.ticket").arg(draft.id));
        if (draft.desc) lines.push(I18n.t("quick.done.note").arg(draft.desc));
        if (kind === "meeting")
            lines.push(I18n.t("quick.done.alsoTask").arg(root._statusName(draft.status)));
        return { title: title, body: lines.join("\n"), taskId: draft.id, simpleTask: kind === "task" };
    }

    function _finish(summary) {
        const owner = root._origin;
        if (summary && !summary.batch) summary.title = root._targetName + " · " + summary.title;
        const fromWidget = !!root.widgetRequest;
        if (fromWidget) {
            Workspace.finishWidgetCapture(root.widgetRequest);
            root.widgetRequest = null;
        } else root._saveDraft({});
        inputField.clear();
        root._origin = AppController.activeProfileId;
        root._rejected = [];
        root._contactMode = "";
        root._pastedLines = false;
        root._askLines = false;
        root._batchRows = [];
        root.linkBranch = false;
        meetingBox.checked = false;
        remind.reset();
        root._overridePriority = "";
        root._hint = "";
        if (root.keepOpen) {
            // Adding in a different profile must not overwrite that
            // profile's parked capture when the next line closes.
            if (owner === AppController.activeProfileId && !fromWidget && (root.inColumn || !root._previousDrafts.length))
                root._openStatus = root._status;
            if (root.inserting && summary && summary.taskId)
                root._openOptions = {beside: Object.assign({}, root._beside, root._beside.below ? {id: summary.taskId} : {})};
            root._loadInput();
            root._lastAdded = summary ? summary.title + " — " + String(summary.body || "").split("\n")[0] : "";
            inputField.forceActiveFocus();
        } else {
            root.close();
        }
        if (summary) {
            root.captured(summary.title, summary.body, summary.taskId || "", summary.personId || "", !!summary.simpleTask);
        }
    }

    // Enter (and Ctrl+Enter) adds and closes; Ctrl+Shift+Enter adds and stays
    // open for the next one. Shift+Enter starts a new line (APP-266): the
    // lines after the first are the task's description.
    function _submitFromKey(keep) {
        root.keepOpen = keep;
        root._submit();
    }

    function _submit() {
        if (root._submitting || inputField.inputMethodComposing || !root.visible) return;
        root._submitting = true;
        try { root._saveCurrent(); } finally { root._submitting = false; }
    }
    function _saveCurrent() {
        // Recompute from the CURRENT text before reading anything. _title/
        // _preview are otherwise only refreshed on an 80ms debounce, so hitting
        // Enter right after typing (or after the mention popup rewrote the field)
        // submits stale values: the "// comment" tail is dropped, and the parsed
        // time/handles can lag a keystroke behind. Refreshing here makes submit a
        // pure function of what is on screen.
        const shown = root._preview;
        _refreshPreview();
        // Several pasted lines: one question, then the answer decides.
        if (root._pastedLines && root._lineCount() > 1) {
            root._askLines = true;
            root._prepareBatch();
            return;
        }
        if (inputField.text.trim().length === 0) {
            // Spaces and Enter did nothing without a word (IDIOT-SHELL-16).
            root._hint = I18n.t("quick.hint.empty");
            return;
        }
        if (shown.raw === inputField.text) {
            if (shown.target !== root._targetId) return root._refused(I18n.t("capture.reviewChanges"));
            const next = root._preview;
            if (!remind.active && (remind.differentMoment(shown.start, next.start)
                    || remind.differentMoment(shown.end, next.end) || remind.differentMoment(shown.due, next.due)
                    || remind.differentMoment(shown.remind, next.remind)
                    || shown.whenPast !== next.whenPast || shown.duePast !== next.duePast))
                return root._refused(I18n.t("self.checkTime"));
        }
        // A reminder to self: the line without its phrase, flagged.
        if (remind.active && !remind.confirmPreview())
            return root._refused(I18n.t(remind.info.expired ? "self.expired" : "self.checkTime"));
        if (!root._asPing && !root._status && !root._parsed.profileAmbiguous)
            return root._refused(I18n.t(remind.active ? "capture.noOpenColumn" : "column.pick"));
        if (remind.active && !root._asPing) {
            if (!root._useTarget()) return;
            root._submitReminder();
            return;
        }
        if (_title.length === 0) {
            // Say why nothing happened: a date alone is not a task.
            root._hint = I18n.t(root._preview.ok ? "quick.hint.onlyDate" : "capture.needsTitle");
            return;
        }

        if (!root._useTarget()) return;
        if (root._asPing) {
            const row = {raw: inputField.text, profileId: root._targetId, valid: true, kind: "contact", rejected: root._rejected,
                         asReminder: remind.active, choice: remind.choiceKey()};
            const who = root._resolvePeopleNames(root._parsed.handles).join(", ");
            const result = AppController.saveCaptureBatch([row], remind.reference, root._status, I18n.t("capture.undo.many"));
            if (!result.saved) return root._refused();
            const person = result.items[0];
            const moment = person.at;
            const at = remind._valid(moment) ? " · " + root._when(moment, remind.active || root._preview.hasTime) : "";
            root._finish({title: I18n.t("quick.done.ping").arg(who) + at, body: root._title, personId: person.id});
            return;
        }

        // QuickCapture tasks: the chosen column, with the id of the ticket the
        // text names ("LTE-2398 …") or the profile prefix.
        // Title, "// description", priority, #labels, the parsed date (clock
        // time included, HEAP-115) and recurrence (HEAP-77): built in C++, the
        // same draft `heap add` saves from the command line (APP-173).
        const draft = AppController.quickTaskDraft(inputField.text, remind.reference, root._rejected, root._literal);
        root._locate(draft);
        if (root._overridePriority.length > 0) draft.priority = root._overridePriority;
        if (root.linkBranch && root._branch.length > 0) draft.branch = root._branch;
        // A meeting is a task and its calendar event: one undo step for both.
        AppController.beginUndoGroup(I18n.t("quick.undo").arg(draft.id));
        try {
            root._submitTask(draft);
        } finally {
            AppController.endUndoGroup();
        }
    }

    // "напомни мне позвонить в банк" (dogfood 2026-10-22): a task flagged as
    // a reminder, at the time said or the one picked in the row.
    function _submitReminder() {
        if (remind.title.length === 0) {
            root._hint = I18n.t("self.empty");
            return;
        }
        const draft = remind.draft();
        root._locate(draft);
        if (root.linkBranch && root._branch.length > 0) draft.branch = root._branch;
        AppController.beginUndoGroup(I18n.t("quick.undo").arg(draft.id));
        try {
            if (!AppController.saveCapturedTask(draft, {})) return root._refused();
        } finally {
            AppController.endUndoGroup();
        }
        root._finish({ title: remind.summaryText(draft), body: I18n.t("quick.quote").arg(draft.title), taskId: draft.id });
    }

    // The profile the header names: the one the line names, else the app's.
    readonly property string _targetName: (!root._askLines && root._parsed && root._parsed.profileName)
                                          ? root._parsed.profileName
                                          : (AppController.profileById(root._pickedProfileId || root._origin || AppController.activeProfileId).name || "")

    function _submitTask(draft) {

        // A calendar meeting only when asked for, with the box "Also a
        // meeting" (APP-266): the time is already on the task itself and
        // shows on the day; the words "созвон"/"sync" no longer book one.
        const noTime = !(_preview && _preview.start && _preview.hasTime);
        if (noTime || !meetingBox.checked) {
            focusOffer.attach(draft);
            if (!AppController.saveCapturedTask(draft, {}))
                return root._refused(focusOffer.changed(draft) ? I18n.t("capture.focusChanged") : "");
            root._finish(root._summary("task", draft, null));
            return;
        }

        const event = AppController.captureMeetingDraft(draft, root._parsed, EventRule.fromChrono(draft.recurrence || ""));
        if (!event.id || !AppController.saveCapturedTask(draft, event)) return root._refused();
        AppController.selectedDate = event.date;
        root._finish(root._summary("meeting", draft, event));
    }

    // ── several lines ──
    function _lineCount() {
        return inputField.text.split("\n").filter(l => l.trim().length > 0).length;
    }
    function _prepareBatch(reference) {
        root._batchAt = reference || new Date();
        const previous = root._batchRows;
        const boards = new Map();
        root._batchRows = inputField.text.split("\n").filter(l => l.trim().length > 0).map((raw, index) => {
            const fallback = root._pickedProfileId || root._origin;
            const p = AppController.captureParse(raw, root._batchAt, [], fallback, root._literal);
            const profileId = p.profileId || fallback;
            if (!boards.has(profileId)) boards.set(profileId, AppController.profileById(profileId, true));
            const profile = boards.get(profileId);
            const r = root._literal ? {found:false} : AppController.reminderCapture(raw, root._batchAt, []);
            const ping = !r.found && p.handles.length > 0 && root._classifyKind(p.cleanInput) === "contact"
                && !remind._valid(p.when) && !remind._valid(p.due);
            const kind = r.found ? "reminder" : ping ? "contact" : "task";
            // A +Profile on a line can redirect it to a board with different
            // meanings for the same column ids, including Done.
            const column = ping ? "" : profileId === workflow.owner && profileId === fallback
                         ? workflow.selected : String(profile.defaultStatus || "");
            const destination = (profile.statuses || []).find(s => s.id === column);
            const choice = r.found && r.options.length ? r.options[0].key : "";
            const title = String(r.found ? r.title : p.title).trim();
            const valid = !!profile.id && !p.profileAmbiguous && title.length > 0 && !r.expired && (ping || !!destination);
            const at = r.found ? (r.timed ? r.at : r.options[0].at) : p.when;
            const time = r.found ? remind.whenText(at)
                : remind._valid(p.when) ? root._when(p.when, p.whenHasTime)
                    + (remind._valid(p.whenEnd) ? "–" + I18n.fmtTime(p.whenEnd) : "") : "";
            const deadline = !r.found && remind._valid(p.due)
                             ? I18n.t("capture.due") + " " + root._when(p.due, p.dueHasTime) : "";
            const rule = EventRule.fromChrono(p.recurrence || "");
            const canBook = valid && kind === "task" && !!p.whenHasTime && (!p.recurrence || !!rule);
            const was = previous[index];
            const book = canBook && (was && was.raw === raw && was.profileId === profileId
                                        ? !!was.book : index === 0 && meetingBox.checked);
            const target = [destination && destination.name, I18n.t(p.profileAmbiguous ? "capture.ambiguousProfile"
                           : r.expired ? "self.expired" : !ping && profile.id && !destination ? "capture.noOpenColumn"
                : valid ? "capture.row." + kind : "capture.row.invalid")].filter(Boolean).join(" · ");
            const summary = [time, deadline, !ping && p.estimateMinutes > 0 ? I18n.fmtMinutes(p.estimateMinutes) : "",
                             !ping && p.priority, !ping && (p.labels || []).map(x => "#" + x).join(" "),
                             title || raw].filter(Boolean).join(" · ");
            const fullTarget = (profile.name || "?") + " · " + target;
            const label = fullTarget + " · " + summary;
            return {raw, valid, profileId, column, kind, choice, destination:profileId === fallback ? target : fullTarget,
                    summary, label, canBook, book, rule, literal:root._literal,
                    at, due: p.due, end: p.whenEnd, reminder: p.remind,
                    past: r.found ? !!r.past : !!p.whenPast || !!p.duePast};
        });
    }
    function _submitEachLine() {
        if (root._submitting) return;
        const shown = root._batchRows;
        root._prepareBatch();
        if (shown.length && (shown.length !== root._batchRows.length || shown.some((a, i) => {
            const b = root._batchRows[i];
            return a.raw !== b.raw || a.profileId !== b.profileId || a.column !== b.column || a.valid !== b.valid || a.kind !== b.kind
                    || a.choice !== b.choice || a.book !== b.book || a.past !== b.past
                    || remind.differentMoment(a.at, b.at) || remind.differentMoment(a.end, b.end)
                    || remind.differentMoment(a.due, b.due) || remind.differentMoment(a.reminder, b.reminder);
        }))) return root._refused(I18n.t("capture.reviewChanges"));
        root._submitting = true;
        try {
            const result = AppController.saveCaptureBatch(root._batchRows, root._batchAt, root._status, I18n.t("capture.undo.many"));
            if (!result.remaining) return root._refused();
            const meetings = result.items.filter(x => x.kind === "meeting").length;
            const summary = {title: I18n.t("capture.done.many").arg(result.items.length)
                                  + (meetings > 0 ? " · " + I18n.t("capture.done.booked").arg(meetings) : ""),
                             body: "", taskId: result.last, batch: true};
            root._askLines = false;
            root._batchRows = [];
            if (result.remaining.length) {
                meetingBox.checked = false;
                inputField.text = result.remaining.join("\n");
                root._pastedLines = result.remaining.length > 1;
                if (result.saved > 0) root.captured(summary.title, "", result.last, "", false);
                root._refused(I18n.t("capture.failedRows").arg(result.saved).arg(result.remaining.length));
                inputField.cursorPosition = inputField.length;
            } else root._finish(summary);
        } finally {
            root._submitting = false;
            if (root.visible) root._persist();
        }
    }
    function _toggleBatchMeeting() {
        const index = root._batchCursor;
        const row = root._batchRows[index];
        if (!row || !row.canBook) {
            root._hint = I18n.t("capture.meeting.needTime");
            return;
        }
        const rows = root._batchRows.slice();
        rows[index] = Object.assign({}, row, {book: !row.book});
        root._batchRows = rows;
        root._hint = "";
        const rowsView = previewRows.item as ListView;
        if (rowsView) rowsView.positionViewAtIndex(index, ListView.Contain);
    }
    // "One with a description": the first line is the task, the rest its text.
    function _submitAsOne() {
        root._pastedLines = false;
        root._askLines = false;
        root._submit();
    }

    // One line for the toast (APP-266): "Created APP-12 · tomorrow 15:00 · To Do".
    function headline(taskId) {
        const t = AppController.taskById(taskId);
        if (!t || !t.id) return "";
        const parts = [t.id];
        const sch = t.scheduledAt, due = t.dueAt;
        if (sch && sch.getTime && !isNaN(sch.getTime())) parts.push(root._when(sch, t.scheduledHasTime));
        else if (due && due.getTime && !isNaN(due.getTime())) parts.push(I18n.t("capture.due") + " " + root._when(due, t.dueHasTime));
        parts.push(root._statusName(t.status));
        return I18n.t("capture.done").arg(parts.join(" · "));
    }
    // A chip's ×: its words go back into the title, for this input only.
    function rejectSpan(kind) {
        const spans = (root._parsed && root._parsed.spans) || [];
        for (let i = 0; i < spans.length; i++) {
            if (spans[i].kind !== kind) continue;
            root._rejected = root._rejected.concat([spans[i].text]);
            break;
        }
        root._refreshPreview();
        inputField.forceActiveFocus();
    }

    // Opt-in timing (HEAP_PERF_LOG=1 / --perf-log): hotkey or open() to the
    // first frame that shows the popup. Logs only; a no-op otherwise.
    onAboutToShow: AppController.perfMarkShown("capture", contentItem)
    // The command line's "nothing found · create «…»" (APP-267): the input
    // opens with those words in it.
    property string _openText: ""
    property string _openProfileId: ""
    property int _resumeIndex: 0
    function openDraft(draft) {
        if (root.visible || AppController.activeProfileId !== draft.owner) return false;
        const latest = AppController.captureDraftFor(draft.owner);
        const candidate = draft.index ? (latest.previous || [])[draft.index - 1] : latest;
        if (!candidate || candidate.text !== draft.text) return false;
        root._resumeIndex = draft.index;
        root._openPrefill("", "", "", null, null);
        return true;
    }
    function openWithText(text) {
        root._openPrefill(text, "", "", null, null);
    }
    function openWithCarry(text, statusId, pickedProfileId, options) {
        root._openPrefill(text, statusId, pickedProfileId, options, null);
    }
    // A companion or palette request can arrive with the editor already
    // visible. open() alone would skip onOpened and lose that second line.
    function _openPrefill(text, statusId, pickedProfileId, options, anchor) {
        const replacing = root.opened;
        if (replacing) {
            if (!root.widgetRequest && !anchor && !statusId && !pickedProfileId && !options
                    && root._origin === AppController.activeProfileId && text === inputField.text) {
                root.columnAnchor = null;
                inputField.forceActiveFocus();
                return;
            }
            root._persist();
            root.widgetRequest = null;
        }
        root.columnAnchor = anchor || null;
        root._openText = text || "";
        root._openStatus = statusId || "";
        root._openProfileId = pickedProfileId || "";
        root._openOptions = options || null;
        if (replacing) root._loadInput();
        else root.open();
    }
    function _requestSwitchToFull() {
        root._refreshPreview();
        if (root._parsed.profileAmbiguous) return root._refused(I18n.t("capture.ambiguousProfile"));
        const options = root._draftOptions();
        inputField.text = "";
        root.close();
        root.switchToFullRequested(options.text, options.status, options.picked, options);
    }
    onAboutToHide: {
        previewTimer.stop();
        datesHintTimer.stop();
        at.dismiss();
        root._persist();
        root.widgetRequest = null;
    }
    onClosed: {
        root.columnAnchor = null;
        // The draft keeps just the booking choices. Don't retain a second
        // parsed copy of every pasted line between captures.
        root._askLines = false;
        root._batchRows = [];
    }
    onOpened: root._loadInput()
    function _loadInput() {
        root._origin = AppController.activeProfileId;
        ++focusOffer._revision;
        root._otherDrafts = AppController.captureDraftProfiles().filter(id => id !== root._origin);
        let saved = AppController.captureDraftFor(root._origin);
        root._previousDrafts = root.widgetRequest ? [] : (saved.previous || []);
        if (root._resumeIndex > 0 && root._resumeIndex <= root._previousDrafts.length) {
            const copy = Object.assign({}, saved);
            delete copy.previous;
            const queue = [copy].concat(root._previousDrafts);
            saved = queue.splice(root._resumeIndex, 1)[0];
            root._previousDrafts = queue;
        }
        root._resumeIndex = 0;
        // An insert next to a different card must not retarget a saved draft.
        const position = root._openOptions && root._openOptions.beside;
        if (position && !root._openText && saved.text) {
            const drafts = [Object.assign({}, saved)].concat(root._previousDrafts);
            delete drafts[0].previous;
            const index = drafts.findIndex(d => d.beside && d.beside.profile === position.profile
                && d.beside.status === position.status && d.beside.id === position.id && d.beside.below === position.below);
            if (index >= 0) {
                saved = drafts.splice(index, 1)[0];
                root._previousDrafts = drafts;
                root._openOptions = null;
            }
        }
        if (root.inColumn && saved.text && (saved.status !== _openStatus || (saved.picked && saved.picked !== root._origin))) {
            // Each column resumes the corresponding draft. The global
            // capture and drafts in other columns stay in their own order.
            const copy = Object.assign({}, saved);
            delete copy.previous;
            const drafts = [copy].concat(root._previousDrafts);
            const inThisColumn = drafts.findIndex(d => d.status === _openStatus && (!d.picked || d.picked === root._origin));
            saved = inThisColumn < 0 ? {} : drafts.splice(inThisColumn, 1)[0];
            root._previousDrafts = drafts;
        }
        if (!root.widgetRequest && saved.text && (_openText.length || root._openOptions) && saved.text !== _openText) {
            const prior = Object.assign({}, saved);
            delete prior.previous;
            root._previousDrafts = [prior].concat(root._previousDrafts);
        }
        const draft = root._openOptions || (_openText.length && _openText !== saved.text ? {} : saved);
        root._openOptions = null;
        inputField.text = "";
        _preview = {ok: false};
        _parsed = ({});
        root._literal = !!draft.literal;
        root._beside = draft.beside || null;
        if (root._beside) {
            const source = AppController.taskById(root._beside.id);
            if (!source.id || source.archived || source.status !== root._beside.status
                    || root._beside.profile !== AppController.activeProfileId) root._beside = null;
        }
        focusOffer.skipped = !!draft.skipFocus;
        _rejected = draft.rejected || [];
        const preferred = _openStatus || draft.status || "";
        _openStatus = "";
        _pickedProfileId = _openProfileId || draft.picked || "";
        _openProfileId = "";
        _overridePriority = draft.priority || "";
        _contactMode = draft.contact || "";
        _pastedLines = false;
        _askLines = false;
        _batchRows = [];
        _prevNewlines = 0;
        meetingBox.checked = false;
        remind.reset();
        _title = "";
        _hint = "";
        _lastAdded = "";
        keepOpen = false;
        linkBranch = false;
        at.dismiss();
        inputField.text = _openText || draft.text || "";
        inputField.cursorPosition = inputField.length;
        root._pastedLines = !!draft.pasted;
        root.linkBranch = !!draft.branch && draft.branch === root._branch;
        meetingBox.checked = !!draft.meeting;
        root._refreshPreview();
        workflow.reset(preferred);
        remind.dismissed = !!draft.dismissed;
        remind.restoreChoice(draft.choice || "");
        if (root._pastedLines && draft.bookings && draft.bookings.length > 1
                && draft.bookings.length === root._lineCount()) {
            root._askLines = true;
            workflow.reset(preferred);
            root._prepareBatch();
            root._batchRows = root._batchRows.map((row, i) => {
                const choice = draft.bookings[i];
                const same = !!choice && choice.profileId === row.profileId;
                if (!same || (choice.book && !row.canBook)) root._hint = I18n.t("capture.reviewChanges");
                return Object.assign({}, row, {book: same && !!choice.book && row.canBook});
            });
        }
        _openText = "";
        readingArea.contentY = 0;
        inputField.forceActiveFocus();
    }

    // A profile may have many columns. Build choices on the first click,
    // never on the hotkey path, and release them with the owning popup.
    component CaptureMenu: Loader {
        id: host
        active: false
        visible: false
        function showAt(anchor: Item) {
            host.active = true;
            const menu = host.item as AppMenu;
            menu.popup(anchor, 0, anchor.height + Theme.spXs);
        }
        readonly property Connections owner: Connections {
            target: root
            enabled: host.active
            function onAboutToHide() {
                const menu = host.item as AppMenu;
                if (menu && menu.visible) menu.close();
                host.active = false;
            }
        }
    }

    // Keep an interpreted chip once shown. Changing the words can hide
    // and reveal the same chip again during a single edit.
    component ReadingChip: Loader {
        active: false
        onVisibleChanged: if (visible) active = true
        Component.onCompleted: if (visible) active = true
    }

    background: ModalSurface {}

    contentItem: ColumnLayout {
        spacing: root._compact ? Theme.spSm : Theme.spLg
        Item {
            Layout.preferredHeight: Theme.spSm
        }

        // "Tabless · new task", the profile it goes to on the right.
        RowLayout {
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
            spacing: Theme.spMd
            // The wordmark before the label, as on the quick note (R3-096).
            Item {
                visible: root.standalone
                Layout.preferredWidth: qcLogo.implicitWidth
                Layout.preferredHeight: qcLogo.height
                BrandLogo {
                    id: qcLogo
                    anchors.verticalCenter: parent.verticalCenter
                    variant: "wordmark"
                    theme: Theme.dark ? "dark" : "light"
                    height: Theme.fsSm
                }
            }
            Text {
                visible: root.standalone
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: I18n.t("capture.title")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: Theme.fwTitle
            }
            PillButton {
                objectName: "qc-column-full"
                visible: root.inColumn
                small: true
                text: I18n.t("capture.more")
                onClicked: root._requestSwitchToFull()
            }
            // Segmented mode switch (Quick | Form) when opened inside the app.
            Rectangle {
                objectName: "qc-mode-switch"
                visible: !root.standalone && !root.inColumn
                implicitWidth: qcModeRow.implicitWidth + (Style.fills ? 2 * Theme.sp2xs : 0)
                implicitHeight: Theme.px(26)
                radius: Theme.radiusMd
                color: Style.fills ? Theme.panel : "transparent"
                border.width: Style.fills ? 1 : 0
                border.color: Theme.border
                Row {
                    id: qcModeRow
                    anchors.centerIn: parent
                    spacing: Style.fills ? Theme.sp2xs : Theme.spMd
                    Item {
                        id: qcModeQuick
                        objectName: "qc-mode-quick"
                        implicitWidth: qcQuickRow.implicitWidth + (Style.fills ? 2 * Theme.spSm : Theme.spXs)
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
                            id: qcQuickRow
                            anchors.centerIn: parent
                            spacing: Theme.spXs
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "bolt"
                                size: Theme.iconSize - 4
                                color: Theme.accent
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: I18n.t("capture.mode.quick")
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
                            label: I18n.t("capture.mode.quick")
                            tip: I18n.t("capture.mode.quickTip").arg(AppController.keyText("Ctrl+Tab"))
                            role: Accessible.PageTab
                            checkable: true
                            checked: true
                            onActivated: inputField.forceActiveFocus()
                        }
                    }
                    Item {
                        id: qcModeFull
                        objectName: "qc-mode-full"
                        implicitWidth: qcFullRow.implicitWidth + (Style.fills ? 2 * Theme.spSm : Theme.spXs)
                        implicitHeight: Theme.px(22)
                        Rectangle {
                            anchors.fill: parent
                            visible: Style.fills && qcFullCA.hovered
                            radius: Theme.radiusSm
                            color: Theme.surfaceCardHover
                        }
                        Row {
                            id: qcFullRow
                            anchors.centerIn: parent
                            spacing: Theme.spXs
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "doc"
                                size: Theme.iconSize - 4
                                color: qcFullCA.hovered ? Theme.text : Theme.textDim
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                textFormat: Text.PlainText
                                text: I18n.t("capture.mode.form")
                                color: qcFullCA.hovered ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                font.weight: Theme.fwBody
                            }
                        }
                        ClickArea {
                            id: qcFullCA
                            label: I18n.t("capture.mode.form")
                            tip: I18n.t("capture.mode.formTip").arg(AppController.keyText("Ctrl+Tab"))
                            role: Accessible.PageTab
                            checkable: true
                            checked: false
                            onActivated: root._requestSwitchToFull()
                        }
                    }
                }
            }
            Text {
                objectName: "qc-insertion"
                visible: root.inserting
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: !root.inserting ? "" : I18n.t(root._beside.below ? "capture.insertBelow" : "capture.insertAbove")
                    .arg(AppController.displayKey(root._beside.id))
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                HoverHandler { id: insertionHover }
                ToolTip.visible: truncated && insertionHover.hovered
                ToolTip.text: text
            }
            Item { Layout.fillWidth: true; visible: !root.inserting }
            // "в Example ▾": the profile the task goes to; the menu opens
            // another one (the task lands in the profile the app is in).
            Item {
                id: destination
                objectName: "qc-profile"
                Layout.minimumWidth: 0
                implicitWidth: profileCaption.implicitWidth + (profileArrow.visible ? profileArrow.width + profRow.spacing : 0)
                implicitHeight: profRow.implicitHeight
                Layout.maximumWidth: Math.min(Theme.px(220), root.availableWidth * (root._compact ? 0.32 : 0.39))
                Row {
                    id: profRow
                    spacing: Theme.spXs
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        id: profileCaption
                        text: I18n.t("capture.inProfile").arg(root._targetName)
                        color: profCA.hovered || !!(root._parsed && root._parsed.profileName) ? Theme.text : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, Math.max(1, destination.width - (profileArrow.visible ? profileArrow.width + profRow.spacing : 0)))
                    }
                    Icon {
                        id: profileArrow
                        visible: profCA.enabled
                        anchors.verticalCenter: parent.verticalCenter
                        name: "chevron-down"
                        size: Theme.iconSize - 4
                        color: profCA.hovered ? Theme.text : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    }
                }
                ClickArea {
                    id: profCA
                    label: I18n.t("capture.inProfile").arg(root._targetName)
                    tip: I18n.t("capture.inProfileHint")
                    enabled: AppController.profiles.length > 1
                    onActivated: profileChoices.showAt(profRow)
                }
                CaptureMenu {
                    id: profileChoices
                    sourceComponent: AppMenu {
                        id: profileMenu
                        parent: profRow
                        objectName: "qc-profile-menu"
                        Instantiator {
                            model: AppController.profiles
                            delegate: AppMenuItem {
                                id: profItem
                                required property var modelData
                                text: profItem.modelData.name + (AppController.profiles.filter(
                                          p => p.name.trim().toLowerCase() === profItem.modelData.name.trim().toLowerCase()
                                      ).length > 1 ? " · " + profItem.modelData.id : "")
                                onTriggered: Qt.callLater(() => inputField.forceActiveFocus())
                            }
                            // The pick and its mark are wired here, in the file's
                            // scope, not inside the delegate (qmllint unqualified).
                            onObjectAdded: (idx, obj) => {
                                profileMenu.insertItem(idx, obj);
                                obj.marked = Qt.binding(() => root._askLines
                                    ? obj.modelData.id === (root._pickedProfileId || root._origin)
                                    : !root._parsed.profileAmbiguous && obj.modelData.id === root._targetId);
                                obj.triggered.connect(() => root._pickProfile(obj.modelData.id));
                            }
                            onObjectRemoved: (idx, obj) => profileMenu.removeItem(obj)
                        }
                    }
                }
            }
        }

        // A few lines tall at most; a longer text scrolls.
        ScrollView {
            id: inputScroll
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
            Layout.preferredHeight: Math.min(inputField.implicitHeight, Theme.rowH * (root._compact ? 2 : 4))
            clip: true

            TextArea {
                id: inputField
                ContextMenu.menu: TextEditMenu { editor: inputField }
                objectName: "qc-input"
                Accessible.name: I18n.t("capture.title")
                textFormat: TextEdit.PlainText
                placeholderText: I18n.t(root.inColumn ? "capture.columnTitle" : "quick.fieldPh")
                font.family: Theme.fontUi
                font.pixelSize: root._compact ? Theme.fsMd : Theme.fsXl
                font.weight: Theme.fwTitle
                wrapMode: TextEdit.Wrap
                // A line under the text, not a box (X-Oth-Capture).
                leftPadding: Theme.sp2xs
                rightPadding: Theme.sp2xs
                topPadding: Theme.spXs
                bottomPadding: Theme.spMd
                background: Item {
                    Rectangle {
                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                        height: 1
                        color: inputField.activeFocus ? Theme.withAlpha(Theme.accent, 0.62) : Theme.border
                    }
                }
                color: Theme.text
                placeholderTextColor: Theme.textDim
                selectByMouse: true
                onTextChanged: {
                    if (!inputField.length && root.opened) root._literal = false;
                    // A paste that brought line breaks with it (typed ones come
                    // one at a time, with Shift+Enter).
                    const n = (inputField.text.match(/\n/g) || []).length;
                    if (n > root._prevNewlines + 0 && n - root._prevNewlines >= 1 && !inputField._typedNewLine)
                        root._pastedLines = true;
                    if (n === 0) root._pastedLines = false;
                    root._prevNewlines = n;
                    inputField._typedNewLine = false;
                    root._askLines = false;
                    previewTimer.restart(); at.refresh(); root._hint = "";
                }
                property bool _typedNewLine: false
                // The recognised parts in colour, right in the line (APP-266).
                SpanHighlighter {
                    target: inputField.textDocument
                    spans: (root._parsed && root._parsed.marks) || []
                    // Every recognised word in the accent, as the sheet
                    // draws "завтра 11:00 p1" (R3-098).
                    colors: ({ when: Theme.accentStrong, due: Theme.accentStrong, estimate: Theme.accentStrong,
                               priority: Theme.accentStrong, label: Theme.textMuted, profile: Theme.accentStrong,
                               remind: Theme.accentStrong })
                }
                onCursorPositionChanged: at.refresh()

                // Enter and Shift+Enter both write a plain "\n" (Shift+Enter
                // in a text area is otherwise a Unicode line separator).
                function newLine() {
                    inputField._typedNewLine = true;
                    if (inputField.selectedText.length > 0)
                        inputField.remove(inputField.selectionStart, inputField.selectionEnd);
                    inputField.insert(inputField.cursorPosition, "\n");
                }

                Keys.onPressed: (e) => {
                    if (inputField.inputMethodComposing) return;
                    const enter = e.key === Qt.Key_Return || e.key === Qt.Key_Enter;
                    if (enter && e.isAutoRepeat && (!(e.modifiers & Qt.ShiftModifier)
                            || (e.modifiers & Qt.ControlModifier) || root._askLines)) {
                        e.accepted = true;
                        return;
                    }
                    // Ctrl M: "also a meeting" from the keyboard; the chip was
                    // mouse-only and Tab leaves for the document (A2-14).
                    if (e.key === Qt.Key_M && (e.modifiers & Qt.ControlModifier) && !(e.modifiers & Qt.ShiftModifier)) {
                        e.accepted = true;
                        if (e.isAutoRepeat) return;
                        if (root._askLines) {
                            root._toggleBatchMeeting();
                            return;
                        }
                        root._refreshPreview();
                        if (meetingBox.visible) meetingBox.checked = !meetingBox.checked;
                        else root._hint = I18n.t("capture.meeting.needTime");
                        return;
                    }
                    // Ctrl+Tab changes the editor. A visible suggestion must
                    // not turn a partial handle or profile into a selection.
                    if (e.key === Qt.Key_Tab && e.modifiers === Qt.ControlModifier) {
                        e.accepted = true;
                        if (!e.isAutoRepeat) {
                            at.dismiss();
                            root._requestSwitchToFull();
                        }
                        return;
                    }
                    if (at.isOpen) {
                        if (e.key === Qt.Key_Down && e.modifiers === Qt.NoModifier) {
                            at.moveSelection(+1);
                            e.accepted = true;
                            return;
                        }
                        if (e.key === Qt.Key_Up && e.modifiers === Qt.NoModifier) {
                            at.moveSelection(-1);
                            e.accepted = true;
                            return;
                        }
                        // Tab takes the highlighted suggestion and stays in the field.
                        if (e.key === Qt.Key_Tab && e.modifiers === Qt.NoModifier) {
                            // Even a stale suggestion consumes this Tab. A
                            // failed acceptance must not silently save a task.
                            if (!e.isAutoRepeat) at.accept();
                            e.accepted = true;
                            return;
                        }
                        // Plain Enter takes a suggestion only once the arrows
                        // have picked one: "#backend" is a label and "@maria" a
                        // person as typed, and Enter used to rewrite them into
                        // whichever task or id came first in the list (#TASK-2700).
                        if (enter && !(e.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) && at.navigated) {
                            at.accept();
                            e.accepted = true;
                            return;
                        }
                        // A person is picked as in every messenger: Enter on
                        // "@vik" takes the highlighted Viktor and the field
                        // stays open for the rest of the line; it created the
                        // task with a half-typed name (dogfood 2026-10-16).
                        // No match (only "add a person") still goes on to create.
                        if (enter && !(e.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))
                                && at._trigger === "@" && at.accept()) {
                            e.accepted = true;
                            return;
                        }
                        // A partial "+Ли" is never a profile: plain Enter takes
                        // the highlighted one and creates the task there, in
                        // one key (F1-new-8). Labels and people keep the rule
                        // above.
                        if (enter && !(e.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) && at._trigger === "+")
                            at.accept();
                        if (e.key === Qt.Key_Escape) {
                            at.dismiss();
                            e.accepted = true;
                            return;
                        }
                    }
                    // A reminder to self: ↓
                    // steps into the times, which then take 1 2 3 and Enter.
                    if (!root._askLines && remind.handleKey(e)) return;
                    if (DesktopKeys.atEdge(inputField, e)) return;
                    // Enter creates, Shift+Enter starts a new line (APP-266);
                    // Ctrl+Shift+Enter creates and stays open for the next.
                    if (enter) {
                        e.accepted = true;
                        const ctrl = (e.modifiers & Qt.ControlModifier) !== 0;
                        const shift = (e.modifiers & Qt.ShiftModifier) !== 0;
                        // The "N lines" question answered from the keyboard:
                        // Enter asked it again, and only the mouse reached
                        // the two answers (IDIOT-SHELL-6).
                        if (root._askLines) {
                            at.dismiss();
                            if (shift && !ctrl) root._submitAsOne();
                            else root._submitEachLine();
                            return;
                        }
                        if (shift && !ctrl) {
                            inputField.newLine();
                            return;
                        }
                        at.dismiss();
                        if (!e.isAutoRepeat) root._submitFromKey((ctrl && shift) || (root.inColumn && !ctrl && !root._asPing && !remind.active));
                        return;
                    }
                    // Tab: the task document with what was typed; outside the
                    // app it leaves the field, as from a one-line one.
                    // Not while the "N lines" question waits for its answer:
                    // Tab made one task of them behind it (IDIOT-SHELL-6).
                    if (e.key === Qt.Key_Tab && e.modifiers === Qt.NoModifier
                            && root._tabTask && inputField.text.trim().length > 0) {
                        e.accepted = true;
                        if (e.isAutoRepeat) return;
                        root._refreshPreview();
                        if (!root._tabTask) {
                            const next = inputField.nextItemInFocusChain(true);
                            if (next) next.forceActiveFocus(Qt.TabFocusReason);
                            return;
                        }
                        root._submitting = true;
                        try { if (!root._useTarget()) return; } finally { root._submitting = false; }
                        const draft = AppController.quickTaskDraft(inputField.text, new Date(), root._rejected, root._literal);
                        root._locate(draft);
                        if (root._overridePriority) draft.priority = root._overridePriority;
                        if (root.linkBranch && root._branch) draft.branch = root._branch;
                        inputField.clear();  // it goes on in the document, not as a draft
                        root.close();
                        root.openFullRequested(draft);
                        return;
                    }
                    if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) {
                        const next = inputField.nextItemInFocusChain(e.key === Qt.Key_Tab);
                        if (next) next.forceActiveFocus(e.key === Qt.Key_Tab ? Qt.TabFocusReason : Qt.BacktabFocusReason);
                        e.accepted = true;
                    }
                }
            }
        }

        // Keep the text and the action in view. Only the interpretation
        // scrolls when a paste has many labels, dates or matching tickets.
        Flickable {
            id: readingArea
            objectName: "qc-reading"
            visible: !root._askLines
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: reading.implicitHeight
            Layout.minimumHeight: Math.min(reading.implicitHeight, Theme.px(42))
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentHeight: reading.implicitHeight
            contentWidth: width
            ScrollBar.vertical: ThinScrollBar { cue: true }
            function followKeyboard() {
                if (!readingArea.visible || !readingArea.activeFocus) return;
                const f = readingArea.Window.activeFocusItem;
                if (!f || f === readingArea) return;
                const top = f.mapToItem(reading, 0, 0).y;
                if (top < contentY) contentY = Math.max(0, top - Theme.spXs);
                else if (top + f.height > contentY + height)
                    contentY = Math.min(contentHeight - height, top + f.height + Theme.spXs - height);
            }
            Connections {
                target: readingArea.Window.window
                enabled: root.opened
                function onActiveFocusItemChanged() { Qt.callLater(readingArea.followKeyboard); }
            }
            ColumnLayout {
                id: reading
                width: readingArea.width
                spacing: root._compact ? Theme.spSm : Theme.spMd
                // A pasted error this workspace has met before (APP-159).
                SeenBeforeHint {
                    Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
                    text: inputField.text
                    onActivated: (hit) => root.seenBeforeActivated(hit)
                }

                ReminderCapture {
                    id: remind
                    visible: !!remind.info.found && !root._askLines
                    Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
                    text: root._literal ? "" : inputField.text
                    rejected: root._rejected
                    forContact: root._asPing
                    onSubmitRequested: root._submitFromKey(false)
                    // "as an ordinary task": "напомни в 15:00" stays words too, not
                    // the task's own reminder (APP-319).
                    onDismissedChanged: {
                        if (remind.dismissed) {
                            root._contactMode = "task";
                            root.rejectSpan("remind");
                        }
                        else if (remind.info.found) root._refreshPreview();
                        if (root.opened) inputField.forceActiveFocus();
                    }
                }

                Timer {
                    id: previewTimer
                    interval: 80
                    repeat: false
                    onTriggered: root._refreshPreview()
                }
                // The first dates read out of the text (coach mark), once typing
                // pauses: what the two chips mean and how to take one back. The card
                // takes no keys; typing goes on in the field.
                Timer {
                    id: datesHintTimer
                    interval: 1200
                    repeat: false
                    onTriggered: {
                        if (root.opened && root._preview && (root._preview.start || root._preview.due))
                            AppController.offerCoachMark("captureDates", {});
                    }
                }
                Connections {
                    target: root
                    function on_PreviewChanged() {
                        if (root._preview && (root._preview.start || root._preview.due) && !AppController.coachMarkSeen("captureDates"))
                            datesHintTimer.restart();
                    }
                }

                // What was read, as chips (APP-266): when / due / estimate take
                // their words back with ×; priority and labels say what they set;
                // the column is picked here.
                Flow {
                    id: qcChips
                    objectName: "qc-chips"
                    // A reminder says what it read itself (ReminderCapture).
                    visible: !remind.active && !root._askLines
                    Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
                    spacing: Theme.spSm
                    CoachMarkHost {
                        // Not a chip: the Flow lays out visible items only.
                        visible: false
                        markId: "captureDates"
                        overTyping: true
                        closesWithAnchor: true
                        when: root.opened && qcChips.visible
                        anchorItem: qcChips
                        sourceComponent: CoachMark {
                            id: datesMark
                            markId: "captureDates"
                            side: "below"
                            takesFocus: false
                            closePolicy: Popup.CloseOnPressOutside
                            title: I18n.t("coach.captureDates.title")
                            body: I18n.t("coach.captureDates.body")
                            onPrimaryClicked: datesMark.finish()
                        }
                    }
                    ReadingChip {
                        visible: !!(root._preview && root._preview.start)
                        sourceComponent: PropertyChip {
                            outlined: true
                            objectName: "qc-when"
                            removeOnHover: true
                            small: false
                            removable: true
                            key: I18n.t("capture.when")
                            // The end of a range said with it ("23:00-01:00"), too.
                            readonly property bool _hasEnd: visible && root._preview.hasTime && !!root._preview.end
                                                            && !!root._preview.end.getTime && !isNaN(root._preview.end.getTime())
                            value: visible ? root._chipWhen(root._preview.start, root._preview.hasTime)
                                             + (_hasEnd ? "–" + I18n.fmtTime(root._preview.end) : "")
                                             + (root._preview.whenPast ? " · " + I18n.t("capture.past") : "") : ""
                            valueColor: visible && root._preview.whenPast ? Theme.textDim : Theme.text
                            onRemoved: root.rejectSpan("when")
                        }
                    }
                    ReadingChip {
                        visible: !!(root._preview && root._preview.due)
                        sourceComponent: PropertyChip {
                            outlined: true
                            objectName: "qc-due"
                            removeOnHover: true
                            small: false
                            removable: true
                            key: I18n.t("capture.due")
                            value: visible ? root._chipWhen(root._preview.due, root._preview.dueHasTime)
                                             + (root._preview.duePast ? " · " + I18n.t("capture.past") : "") : ""
                            valueColor: visible && root._preview.duePast ? Theme.textDim : Theme.text
                            onRemoved: root.rejectSpan("due")
                        }
                    }
                    // "напомни в 15:00" (APP-319): when the reminder comes.
                    ReadingChip {
                        visible: !!(root._preview && root._preview.remind)
                        sourceComponent: PropertyChip {
                            outlined: true
                            objectName: "qc-remind"
                            removeOnHover: true
                            small: false
                            removable: true
                            key: I18n.t("capture.remind")
                            value: visible ? root._chipWhen(root._preview.remind, true) : ""
                            onRemoved: root.rejectSpan("remind")
                        }
                    }
                    // A repeat said in the line, before Enter (A2-21): "каждый
                    // понедельник" read the same as a one-off "в понедельник".
                    ReadingChip {
                        visible: !!(root._parsed && root._parsed.recurrence)
                        sourceComponent: PropertyChip {
                            outlined: true
                            objectName: "qc-repeat"
                            small: false
                            key: I18n.t("capture.repeat")
                            value: visible ? root._recurLabel(root._parsed.recurrence) : ""
                        }
                    }
                    ReadingChip {
                        visible: !!(root._preview && root._preview.estimate > 0)
                        sourceComponent: PropertyChip {
                            outlined: true
                            objectName: "qc-estimate"
                            removeOnHover: true
                            small: false
                            removable: true
                            key: I18n.t("capture.estimate")
                            value: visible ? I18n.fmtMinutes(root._preview.estimate) : ""
                            onRemoved: root.rejectSpan("estimate")
                        }
                    }
                    ReadingChip {
                        visible: root._overridePriority.length > 0 || !!(root._parsed && root._parsed.priority)
                        sourceComponent: PropertyChip {
                            id: priorityChip
                            outlined: true
                            objectName: "qc-priority"
                            small: false
                            key: I18n.t("capture.priority")
                            value: root._overridePriority.length > 0
                                   ? root._overridePriority
                                   : (visible && root._parsed && root._parsed.priority ? root._parsed.priority : "")
                            // Plain, as the sheet writes "приоритет P1" (R3-098).
                            valueColor: Theme.text
                            onClicked: priorityChoices.showAt(priorityChip)
                            CaptureMenu {
                                id: priorityChoices
                                sourceComponent: AppMenu {
                                    parent: priorityChip
                                    objectName: "qc-pri-menu"
                                    AppMenuItem { text: "P0"; onTriggered: root._overridePriority = "P0" }
                                    AppMenuItem { text: "P1"; onTriggered: root._overridePriority = "P1" }
                                    AppMenuItem { text: "P2"; onTriggered: root._overridePriority = "P2" }
                                    AppMenuItem { text: "P3"; onTriggered: root._overridePriority = "P3" }
                                    AppMenuSeparator { visible: root._overridePriority.length > 0 }
                                    AppMenuItem {
                                        visible: root._overridePriority.length > 0
                                        text: I18n.t("capture.priorityClear")
                                        onTriggered: root._overridePriority = ""
                                    }
                                }
                            }
                        }
                    }
                    // "+Side project" (A5-21): the profile the task goes to.
                    PropertyChip {
                        outlined: true
                        objectName: "qc-profile-chip"
                        visible: !!(root._parsed && root._parsed.profileName)
                        small: false
                        key: I18n.t("capture.profile")
                        value: visible ? root._parsed.profileName : ""
                    }
                    Repeater {
                        model: (root._parsed && root._parsed.labels) || []
                        delegate: PropertyChip {
                            required property var modelData
                            outlined: true
                            small: false
                            key: I18n.t("capture.label")
                            value: "#" + modelData
                        }
                    }
                    // A meeting in the calendar only on purpose (APP-266): a chip
                    // that says "нет" until clicked (DG-130; the sheet has no switch).
                    PropertyChip {
                        id: meetingBox
                        outlined: true
                        objectName: "qc-meeting"
                        checkable: true
                        visible: !!(root._preview && root._preview.start && root._preview.hasTime)
                        small: false
                        value: I18n.t("calendar.meeting")
                        icon: meetingBox.checked ? "check" : "plus"
                        tone: meetingBox.checked && Style.fills ? Theme.accent : "transparent"
                        hint: I18n.t(meetingBox.checked ? "capture.meeting.taskOnly" : "capture.meeting.include")
                            .arg(AppController.keyText("Ctrl+M"))
                        onClicked: meetingBox.checked = !meetingBox.checked
                    }
                    PropertyChip {
                        id: columnChip
                        outlined: true
                        objectName: "qc-column"
                        small: false
                        key: I18n.t("capture.column")
                        value: root._status ? root._statusName(root._status) : I18n.t("column.pick")
                        onClicked: columnChoices.showAt(columnChip)
                        CaptureMenu {
                            id: columnChoices
                            sourceComponent: AppMenu {
                                id: columnMenu
                                parent: columnChip
                                objectName: "qc-column-menu"
                                Instantiator {
                                    model: workflow.columns
                                    delegate: AppMenuItem {
                                        id: colRow
                                        required property var modelData
                                        text: colRow.modelData.name
                                        marked: colRow.modelData.id === root._status
                                        onTriggered: {
                                            workflow.choose(colRow.modelData.id);
                                            root._hint = "";
                                        }
                                    }
                                    onObjectAdded: (idx, obj) => columnMenu.insertItem(idx, obj)
                                    onObjectRemoved: (idx, obj) => columnMenu.removeItem(obj)
                                }
                            }
                        }
                    }
                }

                // A pasted URL already belongs to an existing task: offer 1-click open.
                Text {
                    objectName: "qc-url-exists"
                    Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
                    visible: root._urlMatchId.length > 0 && !(root._parsed && root._parsed.ticketTaken)
                    textFormat: Text.PlainText
                    text: visible ? I18n.t("capture.urlExists").arg(root._urlMatchLabel) : ""
                    elide: Text.ElideRight
                    color: Theme.accent
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                    font.underline: urlMatchCA.hovered
                    ClickArea {
                        id: urlMatchCA
                        label: parent.text
                        onActivated: {
                            root._openTask(root._urlMatchId);
                        }
                    }
                }

                Repeater {
                    model: root._askLines ? [] : root._parsed.ticketMatches || []
                    delegate: RowLayout {
                        id: ticketRow
                        required property var modelData
                        Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
                        Text {
                            objectName: "qc-ticket-taken"
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: [I18n.t("capture.ticketTaken").arg(root._parsed.ticketKey), ticketRow.modelData.provider,
                                   ticketRow.modelData.title || ticketRow.modelData.id].filter(Boolean).join(" · ")
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.underline: ticketCA.hovered
                            ClickArea {
                                id: ticketCA
                                label: parent.text
                                tip: [parent.text, ticketRow.modelData.url].filter(Boolean).join("\n")
                                onActivated: root._openTask(ticketRow.modelData.id)
                            }
                        }
                        PillButton {
                            objectName: "qc-remind-existing"
                            visible: remind.active && remind.choiceKey() !== "none"
                            small: true
                            text: I18n.t("capture.remindExisting").arg(root._parsed.ticketKey)
                            onClicked: root._remindExisting(ticketRow.modelData)
                        }
                    }
                }
                PillButton {
                    objectName: "qc-contact-mode"
                    Layout.leftMargin: root.gutter
                    visible: root._canPing && !root._askLines
                    text: I18n.t(remind.active ? (root._asPing ? "capture.contactReminder" : "capture.reminderContact")
                                                  : (root._asPing ? "capture.peopleInstead" : "capture.taskInstead")).arg(root._targetName)
                    onClicked: {
                        root._contactMode = root._asPing ? "task" : "contact";
                        inputField.forceActiveFocus();
                    }
                }
                PillButton {
                    objectName: "qc-resume"
                    Layout.leftMargin: root.gutter
                    visible: root._otherDrafts.length > 0 && inputField.length === 0
                    text: visible ? I18n.t("capture.resume").arg(AppController.profileById(root._otherDrafts[0]).name) : ""
                    onClicked: {
                        const id = root._otherDrafts[0];
                        root.close();
                        AppController.activeProfileId = id;
                        Qt.callLater(() => root.open());
                    }
                }
            }
        }
        AutomaticFocus {
            id: focusOffer
            objectName: "qc-focus-offer"
            Layout.fillWidth: true
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter
            eligible: root.visible && !root._askLines && !root._asPing && !remind.active
                      && !root._preview.start && root._targetId === AppController.activeProfileId
            statusId: root._status
            minutes: root._preview.estimate || 0
        }
        Text {
            objectName: "qc-lines-destination"
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
            visible: !!root._commonDestination
            textFormat: Text.PlainText
            text: root._commonDestination
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Loader {
            id: previewRows
            active: root.opened && root._askLines
            visible: active
            Layout.fillWidth: true
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter
            Layout.preferredHeight: Theme.px(32) * Math.min(root._compact ? 4 : 6, root._batchRows.length)
            Layout.minimumHeight: Theme.px(32)
            sourceComponent: ListView {
                objectName: "qc-preview-lines"
                clip: true
                model: root._batchRows
                currentIndex: root._batchCursor
                ScrollBar.vertical: ScrollBar {}
                delegate: RowLayout {
                    id: previewLine
                    required property var modelData
                    required property int index
                    width: ListView.view.width
                    height: Theme.px(32)
                    spacing: Theme.spXs
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: root._commonDestination ? previewLine.modelData.summary : previewLine.modelData.label
                        elide: Text.ElideRight
                        color: previewLine.modelData.valid ? Theme.text : Theme.accentStrong
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        ToolTip.visible: labelHover.hovered && truncated
                        ToolTip.text: text
                        HoverHandler { id: labelHover }
                    }
                    CheckBox {
                        objectName: "qc-line-meeting-" + previewLine.index
                        visible: !!previewLine.modelData.canBook
                        text: I18n.t("calendar.meeting") + (previewLine.index === root._batchCursor
                              ? " · " + AppController.keyText("Ctrl+M") : "")
                        checked: !!previewLine.modelData.book
                        onToggled: root._batchRows[previewLine.index].book = checked
                    }
                }
            }
        }

        // Several lines pasted: one question.
        Text {
            objectName: "qc-lines-ask"
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
            visible: root._askLines
            textFormat: Text.PlainText
            text: I18n.t("capture.lines.ask").arg(root._batchRows.length)
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
        }

        // Why Ctrl+Enter did nothing, or what the last Ctrl+Shift+Enter added.
        Text {
            objectName: "qc-hint"
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
            visible: text.length > 0
            text: root._hint.length > 0 ? root._hint
                : !root._asPing && !root._askLines && root.maxTitleLength > 0 && root._title.length > root.maxTitleLength
                    ? I18n.t("capture.longTitle") : (root._lastAdded.length > 0 ? "✓ " + root._lastAdded : "")
            textFormat: Text.PlainText
            color: root._hint.length > 0 ? Theme.warning : Theme.textMuted
            font.pixelSize: Theme.fsSm
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        GridLayout {
            readonly property bool stack: root.width < Theme.px(root._askLines ? 465 : 345)
                || (!root._askLines && literalButton.visible
                    && literalButton.implicitWidth + createButton.implicitWidth + 2 * root.gutter + 3 * Theme.spMd > root.width)
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter; Layout.fillWidth: true
            Layout.bottomMargin: root._askLines || ((root.inColumn || remind.active) && !root._branch) ? Theme.spLg : 0
            columns: stack ? 1 : 4
            columnSpacing: Theme.spMd
            rowSpacing: Theme.spSm
            PillButton {
                id: literalButton
                objectName: "qc-literal"
                visible: root._hasReading && inputField.length > 0
                text: I18n.t(root._literal ? "capture.parseText" : "capture.noParsing")
                actionHint: I18n.t(root._literal ? "capture.enableParsing" : "capture.literalTaskHint")
                small: true
                onClicked: root._toggleLiteral()
            }
            Item { visible: !parent.stack; Layout.fillWidth: true }
            PillButton {
                objectName: "qc-lines-one"
                visible: root._askLines
                text: I18n.t("capture.lines.one")
                onClicked: root._submitAsOne()
            }
            PillButton {
                objectName: "qc-lines-many"
                visible: root._askLines
                primary: true
                enabled: root._batchRows.some(row => row.valid)
                text: I18n.t("capture.lines.many").arg(root._batchRows.filter(row => row.valid).length)
                onClicked: root._submitEachLine()
            }
            PillButton {
                id: createButton
                objectName: "qc-submit"
                visible: !root._askLines
                enabled: !root._submitting && inputField.text.trim().length > 0
                text: I18n.t(root._pastedLines && root._lineCount() > 1 ? "capture.checkLines"
                    : root._asPing ? "capture.addPerson" : remind.active ? "capture.addReminder"
                    : meetingBox.visible && meetingBox.checked ? "capture.addMeeting" : "capture.addTask")
                primary: true
                keyHint: root.width >= Theme.px(340) && !root._pastedLines
                    ? AppController.keyText(root.inColumn && !root._asPing && !remind.active ? "Ctrl+Enter" : "Enter") : ""
                onClicked: { at.dismiss(); root._submitFromKey(false); }
            }
        }
        RowLayout {
            visible: !root._askLines && ((!!root._branch) || (!root.inColumn && !remind.active))
            Layout.leftMargin: root.gutter; Layout.rightMargin: root.gutter
            Layout.bottomMargin: root._compact ? Theme.spMd : Theme.sp2xl
            spacing: Theme.spMd
            // The keys as separate items, spaced (R3-099).
            Flow {
                objectName: "qc-keys-hint"
                visible: !root.inColumn && !root._askLines && !remind.active
                Layout.fillWidth: true
                spacing: Theme.spMd
                Repeater {
                    // Tab (the document) and Ctrl M (a meeting) are said where
                    // they work: Tab opened the document unannounced (A2-14).
                    model: {
                        const keys = I18n.t("capture.hints").split(" · ");
                        const extra = [];
                        if (meetingBox.visible) extra.push(I18n.t("capture.hint.meeting").arg(AppController.keyText("Ctrl+M")));
                        if (at.isOpen) extra.push(I18n.t("capture.hint.pickSuggestion"));
                        if (!root.standalone) {
                            if (!at.isOpen && root._tabTask) extra.push(I18n.t("capture.hint.tab"));
                            extra.push(I18n.t("capture.hint.switch").arg(AppController.keyText("Ctrl+Tab")));
                        }
                        return keys.slice(0, keys.length - 1).concat(extra).concat(keys.slice(keys.length - 1));
                    }
                    delegate: Text {
                        required property string modelData
                        textFormat: Text.PlainText
                        text: modelData
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.features: Theme.tabularNums
                        font.pixelSize: Theme.fsXs
                    }
                }
            }
            Text {
                objectName: "qc-branch"
                Layout.maximumWidth: root.availableWidth * 0.4
                elide: Text.ElideMiddle
                visible: root._branch.length > 0
                text: root.linkBranch ? I18n.t("capture.branch.linked").arg(root._branch)
                                      : I18n.t("capture.branch.offer").arg(root._branch)
                textFormat: Text.PlainText
                color: branchCA.hovered || root.linkBranch ? Theme.text : Theme.textDim
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.underline: branchCA.hovered
                ClickArea {
                    id: branchCA
                    label: parent.text
                    checkable: true
                    checked: root.linkBranch
                    onActivated: root.linkBranch = !root.linkBranch
                }
            }
        }
    }

    MentionAutocomplete {
        id: at
        target: inputField
        enableProfiles: !root._literal
        enablePeople: !root._literal
        enableTickets: !root._literal
    }
}
