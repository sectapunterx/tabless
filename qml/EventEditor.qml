pragma ComponentBehavior: Bound
import QtQuick
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "Attendees.js" as Attendees
import "EventRule.js" as EventRule
import "ArmGuard.js" as ArmGuard

// A meeting (X-Dlg-Event, DG-120): the same panel on the right as the task
// document, saving on its own; Esc goes back.
//
//   ▢ встреча · повторяется                            сохранено
//   1:1 с Олегом
//   Когда         пт, 9 окт · 11:00–11:30
//   Часовой пояс  местное время  (or "04:00 New York")
//   Повтор        каждую неделю по пятницам
//   Участники     Олег Т.
//   Звонок        zoom.us/j/8812… · подключиться
//   Напоминание   за 5 мин
//   Задача        + связать с задачей
//   Профиль       все профили
//   ┌ Повестка, ссылки… ┐
//   Удалить…                               изменения сохраняются сами
//
// A row's value is edited where it is drawn. "Когда" reads what is typed the
// way the quick input does ("пт 14:00", "завтра 10–11", "весь день").
// For a series, moving it, changing its rule or deleting asks "this one,
// this and following, or all" (SeriesScopeDialog); the words of a series —
// title, agenda, people, call, reminder — belong to the whole series.
// Source changes require a separate confirmation against the reviewed version.
FocusScope {
    id: root
    objectName: "event-panel"

    // ── what is open ──
    property string eventId: ""
    readonly property bool opened: root.eventId.length > 0
    visible: root.opened
    // Slides in from the right edge (APP-175).
    transform: [arrival.shift]
    PanelArrival { id: arrival; target: root; shown: root.opened }
    // Not saved yet (an old caller's draft): saving is what makes it.
    property bool _isDraft: false
    property string masterId: ""
    property var originalDate: undefined
    // Keep the source calendar day before the system zone changes. A JS
    // Date captured at midnight can then read as yesterday on this laptop.
    property string _slotDate: ""
    onOriginalDateChanged: root._slotDate = root.originalDate ? Qt.formatDate(root.originalDate, "yyyy-MM-dd") : ""
    readonly property string sourceCalendar: root._sourceRevision >= 0 && root.opened
        ? AppController.subscriptionNameOf(root.eventId.length > 0 ? root.eventId : root.masterId) : ""
    readonly property bool readOnly: root.sourceCalendar.length > 0
    property int _sourceRevision: 0
    readonly property var external: root._sourceRevision >= 0 && root.readOnly
        ? AppController.calendarActions(root.eventId) : ({})
    readonly property bool canChange: !!(root.external.actions && root.external.actions.length)
    property string pendingAction: ""
    property string pendingVersion: ""
    property double reviewedAt: 0
    function reviewStillCurrent(source) {
        return !!root.pendingAction && !!root.pendingVersion && source.version === root.pendingVersion
            && source.writeEnabled === true && !source.busy && !source.error
            && !!source.actions && source.actions.indexOf(root.pendingAction) >= 0;
    }
    property int pendingOutlookLead: -1
    function outlookLeadLabel(minutes) {
        return minutes > 0 ? I18n.t("event.reminder.before").arg(minutes) : root.reminderLabel(minutes);
    }
    onEventIdChanged: pendingAction = ""
    // Another calendar refreshing must not interrupt typing. Losing rights
    // or a new revision of this calendar invalidates the review immediately.
    onExternalChanged: {
        if (root.pendingAction && !root.reviewStillCurrent(root.external)) root.pendingAction = "";
    }
    function changeLabel(action) {
        return I18n.t("event.change." + (root.external.personal && action === "cancel" ? "remove" : action));
    }
    function refreshExternal() {
        const old = root.external;
        root._sourceRevision++;
        if (!root.readOnly) { root.forceClose(); return; }
        if (root.external.busy || old.version === root.external.version) return;
        const id = root.eventId;
        if (root._occGenerated || root.masterId) {
            const current = AppController.resolveEventOccurrence(id, root.originalDate);
            if (current.id) root.showForOccurrence(current);
            else root.close();
        } else {
            const current = AppController.eventById(id);
            if (current && current.id) root._load(current);
            else root.close();
        }
    }

    signal closed(string eventId)
    signal taskRequested(string taskId, string owner)

    // ── the meeting's fields ──
    property string type: "none"
    property var pickedDate: AppController.selectedDate
    property var pickedEndDate: AppController.selectedDate
    property real startHour: 9
    property real endHour: 10
    property bool allDay: false
    property string rule: ""
    property string taskId: ""
    property string profileId: ""
    property string context: ""
    property string location: ""
    property int reminderMinutes: -1
    property int _localAlarm: -1
    readonly property bool personalAlarm: root.readOnly && !root._isDraft && !root.allDay
        && (!root.rule || !!root.originalDate) && root._stored.response !== "declined"
    readonly property bool alertsEnabled: !AppController.appSettings.notifications
        || AppController.appSettings.notifications.meetingReminders !== false
    function _alarmKeyDate() { return root.originalDate || root._stored.date; }
    function _chooseAlarm(minutes) {
        if (root.readOnly) {
            if (root.personalAlarm && AppController.setLocalCalendarAlarm(root.eventId, root._alarmKeyDate(), minutes))
                root._localAlarm = minutes;
            return;
        }
        root.reminderMinutes = minutes;
        root._save("text");
    }
    // The zone the meeting is kept in (A6-7): "" floats (local time). The
    // fields above stay on the viewer's clock; the zone row says the start
    // there ("10:00 New York", A6-4) and picks another one.
    property string tz: ""
    property string _viewerZone: ""
    readonly property bool _foreignZone: root.tz.length > 0 && root.tz !== root._viewerZone && !AppController.isLocalZone(root.tz)
    function zoneText() {
        if (root.tz.length === 0) return I18n.t("event.zone.local");
        const city = AppController.zoneName(root.tz);
        if (!root._foreignZone) return city + " · " + I18n.t("event.zone.yours");
        const h = AppController.zoneHour(root.pickedDate, root.startHour, root.tz);
        const shift = AppController.zoneDayShift(root.pickedDate, root.startHour, root.tz);
        return Theme.fmtHour(h) + " " + city + (shift > 0 ? " · " + I18n.t("event.zone.nextDay")
                                               : shift < 0 ? " · " + I18n.t("event.zone.prevDay") : "");
    }
    // The start's date on the zone's own clock: the day its rule repeats on.
    function _zoneDate() {
        const d = root.pickedDate;
        if (!d || !d.getTime || isNaN(d.getTime())) return d;
        const shift = AppController.zoneDayShift(d, root.startHour, root.tz);
        return new Date(d.getFullYear(), d.getMonth(), d.getDate() + shift);
    }
    function openZonePicker() {
        if (root.readOnly) return;
        zonePicker.openFor(root.tz, root.pickedDate, root.startHour);
    }
    function openDayPicker() {
        if (root.readOnly || !root.opened || root._owner !== AppController.activeProfileId || whenField.inputMethodComposing) return;
        whenField.commitTime();
        if (whenField.typingTime || scopePrompt.visible || discardPrompt.visible || root._saveError) {
            if (whenField.typingTime) whenField.forceActiveFocus(Qt.TabFocusReason);
            return;
        }
        const d = root.pickedDate;
        dayPicker.targetSlot = root._inputKey();
        dayPicker.openAt(new Date(d.getFullYear(), d.getMonth(), d.getDate(), 0, Math.round(root.startHour * 60)), null, !root.allDay);
    }
    DatePickerPopup {
        id: dayPicker
        objectName: "event-day-picker"
        parent: Overlay.overlay
        anchors.centerIn: Overlay.overlay
        property string targetSlot: ""
        allowTyping: true
        withTimes: !root.allDay
        requireTime: !root.allDay
        function applySlot(value, timed) {
            if (!root.opened || root.readOnly || root._owner !== AppController.activeProfileId || targetSlot !== root._inputKey()) return;
            // The same ISO input grammar as typing in the field, independent of the display clock.
            root._whenError = root.applyWhen(timed ? Qt.formatDateTime(value, "yyyy-MM-dd HH:mm")
                                                    : Qt.formatDate(value, "yyyy-MM-dd"));
        }
        onPicked: value => applySlot(value, false)
        onPickedAt: (value, timed) => applySlot(value, timed)
        onClosed: if (root.opened && !root._loading && !scopePrompt.visible && !discardPrompt.visible)
            dayAction.forceActiveFocus(Qt.TabFocusReason)
    }
    // Another zone: the same moment, kept on that zone's clock from now on.
    // Changing the zone of an occurrence needs the same scope as changing its time.
    function _ensureSeriesScope() {
        if (root._isDraft || root.masterId || !root.rule) return;
        const master = AppController.eventSeriesMaster(root.eventId);
        if (!master || !master.rrule) return;
        root.masterId = root.eventId;
        root.originalDate = master.date;
        root._occGenerated = true;
    }
    function setZone(tz) {
        if (root.readOnly || tz === root.tz) return;
        root._ensureSeriesScope();
        root.tz = tz;
        root._save("time");
    }
    property var _stored: ({})
    readonly property bool _separatePage: !!(root._stored.imported || root._stored.conferenceUrl)
    property string _confirmedJoin: ""
    readonly property bool repeating: root.masterId.length > 0 || root.rule.length > 0
    // An occurrence the series generated (not a stored override of it). Told
    // by the occurrence itself (IDIOT-CAL-2): a generated one carries the
    // master's id, which is stored, so "is its id stored" was always yes and
    // the this / following / all question never came.
    property bool _occGenerated: false
    readonly property bool _generated: root.masterId.length > 0 && !!root.originalDate && root._occGenerated
    readonly property var types: ["none", "standup", "oneone", "sync", "focus"]
    readonly property var repeatKinds: ["never", "daily", "weekdays", "weekly", "biweekly", "monthly", "yearly", "custom"]
    readonly property var reminderChoices: [-1, -2, 0, 5, 10, 15, 30, 60]
    // "At a time…" (APP-319): kept as minutes before the start, so a series
    // reminds at the same time on each day and a moved event keeps the lead.
    property bool _remindAtEditing: false
    property bool _remindAtBad: false
    function remindLeadFor(text) {
        const m = /^\s*(\d{1,2})[:.](\d{2})\s*$/.exec(String(text || ""));
        if (!m) return -1;
        const h = parseInt(m[1]), mm = parseInt(m[2]);
        if (h > 23 || mm > 59) return -1;
        const lead = Math.round(root.startHour * 60 - (h * 60 + mm));
        return lead >= 0 ? lead : -1;
    }
    function applyRemindAt(text) {
        if (root.readOnly && !root.personalAlarm) return;
        const lead = root.remindLeadFor(text);
        if (lead < 0) { root._remindAtBad = true; return; }
        root._remindAtEditing = false;
        root._remindAtBad = false;
        root._chooseAlarm(lead);
    }
    readonly property int defaultLead: {
        const s = AppController.appSettings;
        const n = s.notifications && s.notifications.meetingLead;
        return (n === undefined || n === null) ? 5 : Number(n);
    }

    property bool _loading: false
    property bool _savedShown: true
    property var _savedDetails: ({})
    // The timer is paused while a proposed series change awaits its scope.
    // Keep that proposal separate from the text already typed into the panel.
    property var _scopeDraft: null
    property string _error: ""
    property string _saveError: ""
    property string _whenError: ""
    property string _savedRule: ""
    property bool _customOpen: false

    // ── opening and closing ──
    function _readClock(src) {
        root.pickedDate = src.date;
        root.pickedEndDate = src.endDate && src.endDate.getFullYear ? src.endDate : src.date;
        root.startHour = Number(src.start) || 0;
        root.endHour = Number(src.end) || 0;
        root.allDay = !!src.allDay;
        root.tz = src.tz || "";
    }
    function _refreshViewerClock() {
        if (!root.opened) return;
        root._viewerZone = AppController.localZoneId();
        root.pendingAction = "";
        if (zonePicker.opened) zonePicker.close();
        if (dayPicker.opened) dayPicker.close();
        if (root._isDraft) return;
        if (root._scopeDraft) {
            root._cancelProposal(root._scopeDraft);
            scopePrompt.close();
        }
        if (root.masterId && root._slotDate) {
            const p = root._slotDate.split("-");
            root.originalDate = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]));
        }
        const current = root.masterId && root.originalDate
                ? AppController.resolveEventOccurrence(root.eventId, root.originalDate)
                : AppController.eventById(root.eventId);
        if (current.id !== root.eventId) {
            root._error = I18n.t("calendar.resultChanged");
            return;
        }
        // Keep typed text, its selection and its pending autosave. Reproject
        // just the clock and the snapshot used by Esc in the scope prompt.
        root._readClock(current);
        root._stored = Object.assign({}, root._stored, { date: current.date, endDate: current.endDate,
            start: current.start, end: current.end, allDay: current.allDay, tz: current.tz });
        if (whenField.activeFocus && !whenField.typingTime) {
            whenField.text = root.whenLabel();
            whenField.selectAll();
        }
    }
    function _load(src) {
        root.pendingAction = "";
        root._loading = true;
        root._stored = src;
        root._remindAtEditing = false;
        attSuggest.dismiss();
        titleField.text = src.title || "";
        root.type = root.types.indexOf(src.type) >= 0 ? src.type : "none";
        root._viewerZone = AppController.localZoneId();
        root._readClock(src);
        attField.text = src.attendees || "";
        root._confirmedJoin = src.joinUrl || (!src.imported && /^https?:\/\//i.test(src.url || "") ? src.url : "");
        pageField.text = root._separatePage ? src.url || "" : "";
        // Imported URL is often an agenda. Show the real join destination
        // next to Join and keep its editable override separate from the page.
        const subscribed = src.id && AppController.isSubscriptionEvent(src.id);
        callField.text = subscribed ? root._confirmedJoin
                       : root._separatePage ? src.conferenceUrl || "" : src.url || "";
        // A narrow meeting panel should initially show the destination host,
        // not just the end of the invitation or a private query string.
        callField.cursorPosition = 0;
        pageField.cursorPosition = 0;
        root.location = src.location || "";
        agenda.text = src.notes || "";
        changeProfile.close();
        taskInput.visible = false;
        taskInput.text = "";
        root.taskId = src.taskId || "";
        root.profileId = src.profileId || "";
        root.context = src.context || "";
        root.reminderMinutes = src.reminderMinutes === undefined || src.reminderMinutes === null ? -1 : Number(src.reminderMinutes);
        root._localAlarm = src.id && src.date && AppController.isSubscriptionEvent(src.id)
            ? AppController.localCalendarAlarm(src.id, src.occurrenceDate || src.originalDate || src.date) : -1;
        whenField.typingTime = false;
        whenField.text = root.whenLabel();
        root._error = "";
        root._whenError = "";
        root._saveError = "";
        root._savedRule = root.rule;
        root._customOpen = false;
        root._savedDetails = root._details();
        root._savedShown = true;
        root._loading = false;
    }
    function _opened() {
        root._owner = AppController.activeProfileId;
        root._restoreCheckpoint();
        flick.contentY = 0;
        root.forceActiveFocus();
        titleField.forceActiveFocus();
        if (root._isDraft) titleField.selectAll();
        else titleField.cursorPosition = titleField.length;
    }
    // Main's way back into the panel after a menu or a popup closes: the
    // title, where Esc closes the panel (IDIOT-DOC-7).
    function takeFocus() {
        titleField.forceActiveFocus();
    }

    // An old caller's draft: shown, and made on the first save.
    function showForDraft(draft) {
        if (!draft || !draft.id || !root._switchTo(() => root.showForDraft(draft))) return;
        root._isDraft = true;
        root._occGenerated = false;
        root.masterId = draft.masterId || "";
        root.originalDate = draft.originalDate;
        root.rule = draft.rrule || "";
        root._load(draft);
        root.eventId = draft.id;
        root._opened();
    }
    // One occurrence of a series: `occ` from AppController.eventOccurrences.
    function showForOccurrence(occ, initialField) {
        if (!occ || !occ.id) return;
        if (!root._switchTo(() => root.showForOccurrence(occ, initialField))) return;
        const current = occ.masterId && (occ.occurrenceDate || occ.originalDate)
            ? AppController.resolveEventOccurrence(occ.id, occ.occurrenceDate || occ.originalDate)
            : AppController.eventById(occ.id);
        if (!current || current.id !== occ.id) {
            AppController.showToast(I18n.t("calendar.resultChanged"));
            return;
        }
        occ = Object.assign({}, occ, current);
        root._isDraft = false;
        root._occGenerated = !!occ.generated;
        root.masterId = occ.masterId || "";
        root.originalDate = occ.occurrenceDate || occ.originalDate;
        const master = root.masterId.length > 0 ? AppController.eventSeriesMaster(root.masterId) : null;
        root.rule = (master && master.rrule) ? master.rrule : (occ.rrule || "");
        root._load(occ);
        root.eventId = occ.id;
        root._opened();
        if (root.readOnly) return;
        if (initialField === "when") whenField.forceActiveFocus(Qt.TabFocusReason);
        if (initialField === "task") {
            if (!root.taskId) taskInput.visible = true;
            (taskInput.visible ? taskInput : taskLink).forceActiveFocus(Qt.TabFocusReason);
        }
    }
    function showForId(id) {
        if (!id || !AppController.eventById(id).id) return;
        if (!root._switchTo(() => root.showForId(id))) return;
        const ev = AppController.eventById(id);
        if (!ev || !ev.id) return;
        root._isDraft = false;
        root._occGenerated = false;
        root.masterId = String(ev.masterId || "");
        root.originalDate = ev.masterId ? ev.originalDate : undefined;
        root.rule = String(ev.rrule || "");
        root._load(ev);
        root.eventId = id;
        root._opened();
    }
    // The last step of leaving a panel is shared by Esc, the scrim,
     // the close icon, a note and switching directly to another meeting.
    function _switchTo(next) {
        if (!root.opened) return true;
        if (!root.flush() || root._inlineDirty()) {
            const owner = root._owner, id = root.eventId;
            if (!discardPrompt.visible) discardPrompt.ask(() => {
                if (owner !== AppController.activeProfileId || root._owner !== owner || root.eventId !== id) return;
                root._clearCheckpoint();
                root.forceClose();
                if (next) next();
            });
            return false;
        }
        root._clearCheckpoint();
        root._dismissPopups();
        return true;
    }
    function _dismissPopups() {
        for (const popup of [changeProfile, scopePrompt, zonePicker, dayPicker, typeMenu, repeatMenu, reminderMenu, taskMenu, taskPicker, profileMenu])
            if (popup.visible) popup.close();
        if (discardPrompt.visible) discardPrompt.close();
        attSuggest.dismiss();
    }
    function close() {
        if (!root.opened) return true;
        if (!root._switchTo(null)) return false;
        root.forceClose();
        return true;
    }
    function forceClose() {
        if (!root.opened) return;
        saveTimer.stop();
        root._loading = true;
        root._scopeDraft = null;
        root._dismissPopups();
        const id = root.eventId;
        root.eventId = "";
        root._owner = "";
        root._isDraft = false;
        root._loading = false;
        root.closed(id);
    }
    DiscardPrompt {
        id: discardPrompt
        objectName: "event-discard-prompt"
        fact: root._saveError || root._whenError || I18n.t("event.discardInput")
    }
    function flush() {
        if (!root.opened) return true;
        if (root._owner !== AppController.activeProfileId) return false;
        if (root._scopeDraft) {
            root._cancelProposal(root._scopeDraft);
            scopePrompt.close();
        }
        if (!saveTimer.running && root._savedShown) return true;
        return root._save("text");
    }
    function _inlineDirty() {
        return whenField.typingTime || (root._customOpen && customField.text !== root.rule)
            || (root._remindAtEditing && !!remindAtField.text) || (taskInput.visible && !!taskInput.text)
            || (root.pendingAction === "move" && movedStart.text !== movedStart.initialTime);
    }
    // A profile switch or shutdown cannot wait for the user to answer a
    // discard prompt. Keep refused and unfinished input with its original
    // profile, event, task and series slot. Never queue a provider action.
    property string _owner: ""
    property string _checkpointKey: ""
    property string _checkpointText: ""
    function _clearCheckpoint() {
        if (root._checkpointText && AppController.saveCaptureDraft(root._owner, {}, root._checkpointKey, root._checkpointText))
            root._checkpointText = "";
    }
    function _checkpoint() {
        if (!root.opened || !root._owner || root._loading || root.readOnly
                || root._owner !== AppController.activeProfileId) return;
        if (!root._scopeDraft) root.flush();
        if (root._savedShown && !root._inlineDirty()) {
            root._clearCheckpoint();
            return;
        }
        const input = { details: {}, expected: {}, time: whenField.typingTime ? whenField.text : "",
            rule: root._customOpen ? customField.text : "", link: taskInput.visible ? taskInput.text : "",
            alarm: root._remindAtEditing ? remindAtField.text : "" };
        const values = root._details();
        for (const k of Object.keys(root._savedDetails)) {
            if (root._savedDetails[k] === values[k]) continue;
            input.details[k] = values[k];
            input.expected[k] = root._savedDetails[k];
        }
        const text = JSON.stringify(input);
        if (text === root._checkpointText) return;
        if ((AppController.captureDraftFor(root._owner, root._checkpointKey).text || "") !== root._checkpointText) return;
        if (AppController.saveCaptureDraft(root._owner, { text }, root._checkpointKey, root._checkpointText))
            root._checkpointText = text;
    }
    function _inputKey() {
        return "event-edit/" + JSON.stringify([root.eventId, root.masterId, root._slotDate,
            root._savedDetails.profileId, root._savedDetails.taskId]);
    }
    function _restoreCheckpoint() {
        root._checkpointKey = root._inputKey();
        root._checkpointText = root.readOnly ? "" : AppController.captureDraftFor(root._owner, root._checkpointKey).text || "";
        if (!root._checkpointText) return;
        let input;
        try { input = JSON.parse(root._checkpointText); } catch (_) { return; }
        if (!input || !input.details || !input.expected) return;
        const saved = Object.assign({}, root._savedDetails, input.expected);
        const clock = root._stored;
        root._load(Object.assign({}, clock, input.details));
        root._stored = clock;
        root._savedDetails = saved;
        root._savedShown = Object.keys(input.details).length === 0;
        if (input.time) { whenField.typingTime = true; whenField.text = input.time; }
        if (input.rule) { root._customOpen = true; customField.text = input.rule; }
        if (input.link) { taskInput.visible = true; taskInput.text = input.link; }
        if (input.alarm) { root._remindAtEditing = true; remindAtField.text = input.alarm; }
        root._saveError = I18n.t("event.inputRecovered");
    }

    // ── reading what is typed ──
    // Free-typed time → hours since midnight, or NaN when it is not one.
    // "930" and "9.30" are 09:30, "9" is 09:00, past 24 is the day's end.
    function parseHourStrict(s) {
        const t = String(s || "").trim();
        if (t.length === 0) return NaN;
        let m = t.match(/^(\d{1,2})(\d{2})$/);
        if (m) return root._hm(parseInt(m[1]), parseInt(m[2]));
        m = t.match(/^(\d{1,2})[.,:](\d{2})$/);
        if (m) return root._hm(parseInt(m[1]), parseInt(m[2]));
        m = t.match(/^(\d{1,2})$/);
        if (m) return root._hm(parseInt(m[1]), 0);
        const r = AppController.parseDateTime(t, new Date());
        if (r && r.ok && r.hasTime && r.start) return r.start.getHours() + r.start.getMinutes() / 60.0;
        return NaN;
    }
    function _hm(h, m) {
        if (isNaN(h) || isNaN(m) || m > 59) return NaN;
        return Math.max(0, Math.min(24, h + m / 60.0));
    }
    // An end of 00:00 on the event's own day is its end, 24:00 (TIME-22).
    function parseEndStrict(s) {
        const e = root.parseHourStrict(s);
        return (e === 0 && root._spanDays() === 0) ? 24 : e;
    }
    function parseHour(s) {
        const h = root.parseHourStrict(s);
        return isNaN(h) ? 0 : h;
    }
    // "14-15", "с 14 до 15" → [start, end], else null.
    function parseHourRange(s) {
        if (!s) return null;
        const r = AppController.parseDateTime(s, new Date());
        if (r && r.ok && r.hasTime && r.start && r.end && r.end.getTime() > 0)
            return [r.start.getHours() + r.start.getMinutes() / 60.0, r.end.getHours() + r.end.getMinutes() / 60.0];
        return null;
    }
    function _spanDays() {
        const a = root.pickedDate, b = root.pickedEndDate;
        if (!a || !a.getFullYear || !b || !b.getFullYear) return 0;
        const d = Math.round((Date.UTC(b.getFullYear(), b.getMonth(), b.getDate())
                            - Date.UTC(a.getFullYear(), a.getMonth(), a.getDate())) / 86400000);
        return Math.max(0, d);
    }
    function _formatHour(h) {
        const hh = Math.floor(h);
        const mm = Math.round((h - hh) * 60);
        return String(hh).padStart(2, "0") + ":" + String(mm).padStart(2, "0");
    }

    // "пт, 9 окт · 11:00–11:30", "пт, 9 окт · весь день", "9 – 11 окт".
    function whenLabel() {
        if (!root.pickedDate || !root.pickedDate.getFullYear) return "";
        let s = I18n.fmtDate(root.pickedDate, "weekdayDay");
        if (root._spanDays() > 0) s += " – " + I18n.fmtDate(root.pickedEndDate, "weekdayDay");
        if (root.allDay) return s + " · " + I18n.t("event.allDay");
        return s + " · " + AppController.eventHourLabel(root.startHour) + "–" + AppController.eventHourLabel(root.endHour);
    }
    // What was typed into "Когда". Returns "" or why it was not understood.
    function applyWhen(text) {
        if (root.readOnly) return "";
        let t = String(text || "").trim();
        if (t.length === 0 || t === root.whenLabel()) return "";
        const allDayRe = /(весь день|целый день|all[- ]day)/i;
        const wantsAllDay = allDayRe.test(t);
        t = t.replace(allDayRe, " ").replace(/\s+/g, " ").trim();
        const len = root.endHour - root.startHour;
        let date = root.pickedDate, start = root.startHour, end = root.endHour, allDay = root.allDay;
        let span = root._spanDays();
        if (t.length > 0) {
            // A bare time or range stays on the meeting's own day.
            const ref = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 0, 0, 1);
            const r = AppController.parseDateTime(t, ref);
            if (!r || !r.ok || !r.start) return I18n.t("event.when.unknown");
            date = new Date(r.start.getFullYear(), r.start.getMonth(), r.start.getDate());
            if (r.hasTime) {
                allDay = false;
                // "10:00 New York", "в 19:00 по Москве": the meeting is kept
                // there (A6-7); the hours read are already local.
                if (r.tz && String(r.tz).length > 0) root.tz = String(r.tz);
                start = r.start.getHours() + r.start.getMinutes() / 60;
                const hasEnd = r.end && r.end.getTime && r.end.getTime() > r.start.getTime();
                // "22:00-01:00" ends the next morning (A6-2): it used to be
                // cut to the meeting's old length without a word.
                const endDay = hasEnd ? new Date(r.end.getFullYear(), r.end.getMonth(), r.end.getDate()) : date;
                const days = Math.round((endDay - date) / 86400000);
                // A typed range says the whole meeting: "10:00-11:30" after
                // "22:00-01:00" is one morning again, not Wed to Thu (REG-2).
                // A lone time keeps the meeting's length, across midnight too.
                const length = span * 24 + len > 0 ? span * 24 + len : Theme.minEventHours;
                if (hasEnd && days > 0) {
                    span = days;
                    end = r.end.getHours() + r.end.getMinutes() / 60;
                } else if (hasEnd) {
                    span = 0;
                    end = r.end.getHours() + r.end.getMinutes() / 60;
                } else if (start + length <= 24) {
                    span = 0;
                    end = start + length;
                } else {
                    span = Math.floor((start + length) / 24);
                    end = start + length - span * 24;
                }
            }
        }
        if (wantsAllDay) allDay = true;
        root._ensureSeriesScope();
        root.pickedDate = date;
        root.pickedEndDate = new Date(date.getFullYear(), date.getMonth(), date.getDate() + span);
        root.startHour = start;
        root.endHour = Math.min(24, end);
        root.allDay = allDay;
        root._save("time");
        return "";
    }

    function repeatKindOf(rule) {
        if (!rule) return "never";
        const p = EventRule.parts(rule);
        const n = p.INTERVAL ? parseInt(p.INTERVAL) : 1;
        if (p.COUNT || p.UNTIL || p.BYMONTHDAY || p.BYSETPOS) return "custom";
        if (p.FREQ === "DAILY" && n === 1 && !p.BYDAY) return "daily";
        if (p.FREQ === "WEEKLY" && n === 1 && p.BYDAY === "MO,TU,WE,TH,FR") return "weekdays";
        if (p.FREQ === "WEEKLY" && !p.BYDAY) return n === 1 ? "weekly" : n === 2 ? "biweekly" : "custom";
        if (p.FREQ === "MONTHLY" && n === 1 && !p.BYDAY) return "monthly";
        if (p.FREQ === "YEARLY" && n === 1 && !p.BYDAY) return "yearly";
        return "custom";
    }
    function ruleFor(kind) {
        switch (kind) {
        case "daily": return "FREQ=DAILY";
        case "weekdays": return "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR";
        case "weekly": return "FREQ=WEEKLY";
        case "biweekly": return "FREQ=WEEKLY;INTERVAL=2";
        case "monthly": return "FREQ=MONTHLY";
        case "yearly": return "FREQ=YEARLY";
        }
        return "";
    }
    function setRepeat(kind) {
        if (kind === "custom") { root._customOpen = true; customField.text = root.rule; customField.forceActiveFocus(); return; }
        root._customOpen = false;
        const r = root.ruleFor(kind);
        if (r === root.rule) return;
        root._ensureSeriesScope();
        root.rule = r;
        root._save("rule");
    }
    function setCustomRule(text) {
        let r = String(text || "").trim().replace(/^RRULE:/i, "");
        // Words read like the task's repeat (B7): "every 3 weeks", "пн, ср".
        if (r.length > 0 && !AppController.isValidRRule(r))
            r = EventRule.fromChrono(AppController.recurrenceFromText(r));
        if (String(text || "").trim() && (!r || !AppController.isValidRRule(r))) {
            root._error = I18n.t("editor.err.rule");
            customField.forceActiveFocus();
            return;
        }
        root._error = "";
        root._customOpen = false;
        if (r === root.rule) return;
        root._ensureSeriesScope();
        root.rule = r;
        root._save("rule");
    }

    function reminderLabel(v) {
        // Focus time does not remind unless a lead is picked for it (A2-17).
        if (v === -1 && root.type === "focus") return I18n.t("event.reminder.focusDefault");
        if (v === -1) return I18n.t("event.reminder.default").arg(root.defaultLead);
        if (v === -2) return I18n.t("event.reminder.none");
        if (v === 0) return I18n.t("event.reminder.atStart");
        // A lead set as a moment (APP-319): said as that moment.
        if (root.reminderChoices.indexOf(v) < 0 && !root.allDay) return I18n.t("event.reminder.at").arg(Theme.fmtHour(root.startHour - v / 60));
        return I18n.t("event.reminder.before").arg(v);
    }
    function typeLabel(t) {
        return t === "none" || !t ? String(I18n.t("event.kind.meeting")).toLowerCase() : String(I18n.t("event.type." + t)).toLowerCase();
    }
    function profileName(id) {
        if (!id) return I18n.t("event.profile.all");
        const p = AppController.profileById(id);
        return p && p.name ? p.name : id;
    }
    function selectProfile(id) {
        if (root.readOnly || !root.opened || id === root.profileId) return;
        if (root.taskId || (taskInput.visible && taskInput.text.trim())) {
            changeProfile.nextId = id;
            changeProfile.open();
            return;
        }
        root.setTaskTarget(id, "");
    }

    function setTaskTarget(profile, id) {
        if (!root.opened || root.readOnly || root._owner !== AppController.activeProfileId
                || (profile && !AppController.profileById(profile).id)) return false;
        const oldProfile = root.profileId, oldId = root.taskId;
        root.taskId = id;
        root.profileId = profile;
        if (!root._save("text")) {
            root.taskId = oldId;
            root.profileId = oldProfile;
            return false;
        }
        root._error = "";
        taskInput.text = "";
        taskInput.visible = false;
        return true;
    }

    SmallDialog {
        id: changeProfile
        objectName: "event-confirm-profile"
        property string nextId: ""
        readonly property bool draftLink: taskInput.visible && !!taskInput.text.trim()
        title: I18n.t(draftLink ? "event.profile.changeTitle" : "event.profile.detach")
        fact: draftLink ? I18n.t("event.profile.clearInput").arg(root.profileName(nextId))
                        : I18n.t("event.profile.transfer").arg(taskLink.text).arg(root.profileName(nextId))
        onOpened: keepProfile.forceActiveFocus(Qt.TabFocusReason)
        buttons: [
            PillButton {
                id: keepProfile
                text: I18n.t("common.cancel")
                primary: true
                onClicked: changeProfile.close()
            },
            PillButton {
                objectName: "event-confirm-unlink"
                text: I18n.t(changeProfile.draftLink ? "event.profile.change" : "event.task.unlink")
                enabled: !changeProfile.nextId || (AppController.profiles.length > 0 && !!AppController.profileById(changeProfile.nextId).id)
                onClicked: {
                    if (!changeProfile.opened || !root.opened || root.readOnly) return;
                    changeProfile.close();
                    root.setTaskTarget(changeProfile.nextId, "");
                }
            }
        ]
    }

    // ── saving ──
    function _cleanAttendees(s) {
        return String(s || "").split(",").map(x => x.trim()).filter(x => x.length > 0).join(", ");
    }
    function _details() {
        return {
            title: titleField.text.trim(),
            type: root.type,
            attendees: attField.text === root._stored.attendees ? attField.text : root._cleanAttendees(attField.text),
            taskId: root.taskId,
            profileId: root.profileId,
            context: root.context,
            location: root.location,
            url: root._separatePage ? pageField.text.trim() : callField.text.trim(),
            conferenceUrl: root._separatePage ? callField.text.trim() : "",
            notes: agenda.text,
            reminderMinutes: root.reminderMinutes
        };
    }
    function _draft() {
        return Object.assign(root._details(), {
            id: root.eventId,
            start: root.startHour,
            end: root.endHour,
            date: root.pickedDate,
            endDate: root.pickedEndDate,
            allDay: root.allDay,
            rrule: root.rule,
            masterId: root.masterId,
            originalDate: root.originalDate,
            tz: root.allDay ? "" : root.tz
        });
    }
    // `kind`: "text" (the words), "time" (when), "rule" (repeat).
    // An open editor may have outlived an import, undo or another window.
    function _current() {
        return root.masterId && root.originalDate
            ? AppController.resolveEventOccurrence(root.eventId, root.originalDate)
            : AppController.eventById(root.eventId);
    }
    function _mergeClockDraft(d) {
        if (root._isDraft) return !AppController.eventById(d.id).id;
        const current = root._current();
        const before = root._stored;
        if (!current || current.id !== d.id || current.profileId !== root._savedDetails.profileId
            || current.taskId !== root._savedDetails.taskId) return false;
        const isoDay = day => day && day.getFullYear ? Qt.formatDate(day, "yyyy-MM-dd") : "";
        if (isoDay(before.date) !== isoDay(current.date)
            || isoDay(before.endDate || before.date) !== isoDay(current.endDate || current.date)
            || Math.abs(before.start - current.start) > 1e-8 || Math.abs(before.end - current.end) > 1e-8
            || !!before.allDay !== !!current.allDay || String(before.tz || "") !== String(current.tz || "")) return false;
        const rule = root.masterId ? AppController.eventSeriesMaster(root.masterId).rrule : current.rrule;
        if (String(rule || "") !== root._savedRule) return false;
        for (const key of Object.keys(root._savedDetails)) {
            const old = root._savedDetails[key];
            if (d[key] === old) d[key] = current[key];
            else if (current[key] !== old && current[key] !== d[key]) return false;
        }
        return true;
    }
    function _save(kind) {
        if (root._loading || root.readOnly || !root.opened || root._scopeDraft || root._owner !== AppController.activeProfileId) return false;
        saveTimer.stop();
        const d = root._draft();
        if (!d.title) {
            root._saveError = I18n.t("event.err.title");
            root._savedShown = false;
            if (kind !== "text") { root._readClock(root._stored); root.rule = root._savedRule; }
            return false;
        }
        if (kind === "text" && !root._isDraft) {
            const saved = root._savedDetails;
            const changes = { expectedProfileId: saved.profileId, expectedTaskId: saved.taskId, expectedDetails: {} };
            for (const key of Object.keys(saved)) {
                if (d[key] === saved[key]) continue;
                changes[key] = d[key];
                changes.expectedDetails[key] = saved[key];
            }
            if (!AppController.updateEventDetails(root.eventId, changes)) {
                root._savedShown = false;
                root._saveError = I18n.t("event.editConflict");
                return false;
            }
            root._markSaved();
            return true;
        }
        if (root._generated && (kind === "time" || kind === "rule")) {
            const fromText = root._scopeFact(kind === "rule");
            root._scopeDraft = d;
            scopePrompt.review(d, d.date, d.start, d.end, kind === "rule" ? "save" : "move", (scope) => {
                if (root._scopeDraft !== d || root._owner !== AppController.activeProfileId) return;
                if (!root._mergeClockDraft(d)) {
                    root._cancelProposal(d);
                    root._error = I18n.t("calendar.resultChanged");
                    return;
                }
                const savedId = AppController.saveOccurrence(d, scope);
                if (!savedId) {
                    root._cancelProposal(d);
                    root._error = I18n.t("calendar.resultChanged");
                    return;
                }
                root._scopeDraft = null;
                root._refind(d, savedId);
                root._markSaved(true);
            }, () => root._cancelProposal(d), fromText);
            return true;
        }
        if (!root._mergeClockDraft(d)) {
            root._readClock(root._stored);
            root.rule = root._savedRule;
            if (!root._savedShown && !root._isDraft) root._save("text");
            root._error = I18n.t("calendar.resultChanged");
            return false;
        }
        if (root.masterId.length > 0 && root.originalDate) {
            if (!AppController.saveOccurrence(d, "this")) {
                root._readClock(root._stored);
                root.rule = root._savedRule;
                root._error = I18n.t("calendar.resultChanged");
                return false;
            }
        } else {
            AppController.saveEvent(d);
            root._isDraft = false;
        }
        root._markSaved(true);
        return true;
    }
    function _markSaved(clockChanged) {
        root._savedDetails = root._details();
        // A text-only save must not re-label a stale clock as the new one.
        if (clockChanged) {
            const updated = root._current();
            if (updated && updated.id === root.eventId) {
                root._stored = updated;
                root._readClock(updated);
            }
        } else root._stored = Object.assign({}, root._stored, root._savedDetails);
        root._savedRule = root.rule;
        root._confirmedJoin = AppController.meetingJoinUrl(root.eventId);
        root._savedShown = true;
        root._saveError = "";
        root._clearCheckpoint();
        const key = root._inputKey();
        if (key !== root._checkpointKey) {
            root._checkpointKey = key;
            root._checkpointText = "";
        }
    }
    // «1:1 с Олегом», пт 11:00 → пт 14:00
    function _scopeFact(ruleChange) {
        const s = root._stored;
        let before = I18n.fmtDate(s.date, "dayMonthYear");
        let after = I18n.fmtDate(root.pickedDate, "dayMonthYear");
        if (ruleChange) {
            const old = AppController.eventSeriesMaster(root.masterId).rrule || "";
            before += " · " + EventRule.describe(old, s.date, I18n);
            after += " · " + (root.rule ? EventRule.describe(root.rule, root.pickedDate, I18n) : I18n.t("event.repeat.none"));
        } else {
            const hours = (allDay, start, end, zone, day, last) => {
                if (allDay) return " · " + I18n.t("event.allDay");
                const later = last && Qt.formatDate(day, "yyyy-MM-dd") !== Qt.formatDate(last, "yyyy-MM-dd");
                return " " + Theme.fmtHour(start) + "–" + (later ? I18n.fmtDate(last, "dayMonthYear") + " " : "")
                    + Theme.fmtHour(end) + (zone ? " " + zone : "");
            };
            before += hours(s.allDay, s.start, s.end, s.tz, s.date, s.endDate);
            after += hours(root.allDay, root.startHour, root.endHour, root.tz, root.pickedDate, root.pickedEndDate);
        }
        return I18n.t("event.scope.fact").arg(titleField.text.trim()).arg(before).arg(after);
    }
    // An override or split may have a new id. Two events can have
    // identical titles and start times; never bind the editor by title.
    function _refind(d, savedId) {
        const day = d.date;
        // The previous night's segment has the same series id.
        const matches = AppController.eventOccurrences(day, day).filter(o => o.id === savedId
            && Qt.formatDate(o.date, "yyyy-MM-dd") === Qt.formatDate(day, "yyyy-MM-dd"));
        if (matches.length !== 1) {
            root.showForId(savedId);
            return;
        }
        const best = matches[0];
        root.eventId = best.id;
        root._occGenerated = !!best.generated;
        root.masterId = best.masterId || "";
        root.originalDate = best.masterId ? (best.occurrenceDate || best.originalDate) : undefined;
        const master = root.masterId.length > 0 ? AppController.eventSeriesMaster(root.masterId) : null;
        root.rule = master && master.rrule ? master.rrule : String(best.rrule || "");
        root._stored = best;
    }
    // Esc, a failed move and leaving the panel all discard just the proposed
    // clock/rule. A late popup callback must never touch a different meeting.
    function _cancelProposal(d) {
        if (root._scopeDraft !== d) return;
        root._scopeDraft = null;
        const s = root._stored;
        root._loading = true;
        root._readClock(s);
        root.rule = root._savedRule;
        root._loading = false;
        if (!root._savedShown) root._save("text");
    }
    function _textEdited() {
        if (root._loading || !root.opened || root.readOnly) return;
        root._savedShown = false;
        saveTimer.restart();
    }
    function deleteEvent() {
        if (!root.opened || root.readOnly || root._owner !== AppController.activeProfileId) return;
        if (root._isDraft) { root.forceClose(); return; }
        root._ensureSeriesScope();
        if (!root.flush()) return;
        const id = root.eventId;
        if (root.masterId && root.originalDate) {
            const master = root.masterId, day = root.originalDate, owner = root._owner;
            scopePrompt.ask("delete", (scope) => {
                if (root.eventId !== id || root._owner !== owner || owner !== AppController.activeProfileId) return;
                AppController.deleteOccurrence(master, day, scope);
                root.forceClose();
            }, null, titleField.text.trim() + " · " + root.whenLabel());
            return;
        }
        AppController.deleteEvent(id);
        root.forceClose();
    }

    Timer { id: saveTimer; interval: 700; onTriggered: root._save("text") }
    Connections {
        target: Qt.application
        function onAboutToQuit() { root._checkpoint(); }
    }
    Connections {
        target: AppController
        function onFlushEditorsRequested() { root._checkpoint(); }
        function onAboutToChangeActiveNote() { root._checkpoint(); }
        function onCalendarTimeZoneChanged() { root._refreshViewerClock(); }
        function onCalendarSubscriptionsChanged() { if (root.readOnly) root.refreshExternal(); }
        function onActiveProfileChanged() {
            if (!root.opened || root._owner === AppController.activeProfileId) return;
            root.forceClose();
        }
    }

    SeriesScopeDialog { id: scopePrompt }
    readonly property alias scopePrompt: scopePrompt

    // Deleting a task can detach its ordinary meetings while the editor
    // stays open. Accept that narrow change only. A reassignment, a removed
    // meeting or a change of profile must still hit the normal conflict check.
    function acceptReleasedTask() {
        const saved = root._savedDetails;
        if (!root.opened || root._owner !== AppController.activeProfileId || root._isDraft || root.readOnly
                || !root.taskId || root.taskId !== saved.taskId || root.profileId !== saved.profileId) return;
        const current = root._current();
        if (!current || current.id !== root.eventId || current.profileId !== saved.profileId || current.taskId
                || AppController.eventTaskTarget(saved.taskId, saved.profileId, true).id) return;
        if (taskMenu.visible) taskMenu.close();
        root.taskId = "";
        root._savedDetails = Object.assign({}, saved, { taskId: "" });
        root._stored = Object.assign({}, root._stored, { taskId: "" });
        const key = root._inputKey();
        const text = root._checkpointText;
        const moved = text && AppController.saveCaptureDraft(root._owner, { text }, key, "");
        if (moved) root._clearCheckpoint();
        root._checkpointKey = key;
        root._checkpointText = moved ? text : "";
    }

    ChangeTick { id: linkedTask; active: root.opened && !!root.taskId }
    Connections {
        target: AppController.tasks
        enabled: linkedTask.active
        function onRowsRemoved() { root.acceptReleasedTask(); linkedTask.bump(); }
        function onModelReset() { root.acceptReleasedTask(); linkedTask.bump(); }
        function onRowsInserted() { linkedTask.bump(); }
        function onDataChanged() { linkedTask.bump(); }
    }

    function linkTaskAddress(ref, exact) {
        if (!root.opened || root.readOnly || !taskInput.visible || root._owner !== AppController.activeProfileId) return;
        const t = AppController.eventTaskTarget(ref, root.profileId || AppController.activeProfileId, exact);
        if (!t.id) {
            root._error = I18n.t(t.ambiguous ? "event.task.ambiguous" : "event.task.notFound").arg(ref);
            return;
        }
        if (root.setTaskTarget(t.profileId, t.id)) taskLink.forceActiveFocus(Qt.TabFocusReason);
        else if (!taskInput.text) taskInput.text = ref;
    }

    WorkItemPicker {
        id: taskPicker
        objectName: "event-task-picker"
        property string targetSlot: ""
        onPicked: id => {
            if (taskPicker.targetSlot === root._inputKey() && taskSearch.visible)
                root.linkTaskAddress(id, true);
        }
    }

    function dismissTop() {
        if (!root.opened) return false;
        if (discardPrompt.visible) discardPrompt.close();
        else if (scopePrompt.visible) scopePrompt.close();
        else if (changeProfile.visible) changeProfile.close();
        else if (zonePicker.visible) zonePicker.close();
        else if (dayPicker.visible) dayPicker.close();
        else if (taskPicker.visible) taskPicker.close();
        else if (attSuggest.isOpen) attSuggest.dismiss();
        else if (root.pendingAction) { root.pendingAction = ""; root.takeFocus(); }
        else if (whenField.typingTime) {
            whenField.typingTime = false;
            whenField.text = root.whenLabel();
            root._whenError = "";
            root.takeFocus();
        } else if (root._customOpen) {
            root._customOpen = false;
            root._error = "";
            repeatLink.forceActiveFocus(Qt.TabFocusReason);
        } else if (root._remindAtEditing) {
            root._remindAtEditing = false;
            root._remindAtBad = false;
            reminderLink.forceActiveFocus(Qt.TabFocusReason);
        } else if (taskInput.visible) {
            taskInput.visible = false;
            root._error = "";
            taskLink.forceActiveFocus(Qt.TabFocusReason);
        } else root.close();
        return true;
    }
    Keys.onEscapePressed: (e) => {
        if (!e.isAutoRepeat) root.dismissTop();
        e.accepted = true;
    }

    // ── drawing ──
    Rectangle {
        anchors.fill: parent
        color: Theme.bg
        Rectangle {
            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
            width: 1
            color: Theme.border
        }
    }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: (w) => w.accepted = false }

    component RowLabel: Text {
        Layout.preferredWidth: root.labelWidth
        Layout.alignment: Qt.AlignVCenter
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        color: Theme.textMuted
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsSm
    }
    component ValueField: TextField {
        id: vf
        Layout.fillWidth: true
        leftPadding: Theme.spXs; rightPadding: Theme.spXs; topPadding: Theme.spXs; bottomPadding: Theme.spXs
        color: Theme.text
        selectionColor: Theme.segmentSelected
        selectedTextColor: Theme.segmentSelectedText
        placeholderTextColor: Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        selectByMouse: true
        readOnly: root.readOnly
        background: Rectangle {
            radius: Theme.radiusSm
            color: !vf.readOnly && (vf.activeFocus || vf.hovered) ? Theme.panel2 : "transparent"
            FocusRing { target: vf; haloInside: true; anchors.margins: -1 }
        }
        ContextMenu.menu: TextEditMenu { editor: vf }
    }
    component ValueLink: Text {
        id: vl
        signal activated()
        enabled: !root.readOnly
        property bool add: false
        property string actionIcon: "chevron-down"
        property bool showArrow: !vl.add
        Layout.fillWidth: true
        leftPadding: Theme.spXs
        rightPadding: vl.enabled && vl.showArrow ? Theme.fsSm + Theme.spSm : Theme.spXs
        topPadding: Theme.spXs
        bottomPadding: Theme.spXs
        color: vl.enabled && (vl.add || linkCA.hovered) ? Theme.accentStrong : Theme.text
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        font.family: Theme.fontUi
        font.pixelSize: Theme.fsMd
        elide: Text.ElideRight
        Accessible.role: Accessible.Button
        Accessible.name: vl.text
        Accessible.onPressAction: vl.activated()
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) vl.activated(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) vl.activated(); }
        Keys.onSpacePressed: event => { if (!event.isAutoRepeat) vl.activated(); }
        Icon {
            visible: vl.enabled && vl.showArrow
            anchors.right: parent.right
            anchors.rightMargin: Theme.spXs
            anchors.verticalCenter: parent.verticalCenter
            name: vl.actionIcon
            size: Theme.fsSm
            color: linkCA.hovered ? Theme.accentStrong : Theme.textMuted
        }
        FocusRing { target: vl }
        ClickArea {
            id: linkCA
            activeFocusOnTab: false
            Accessible.ignored: true
            enabled: vl.enabled
            label: vl.text
            onActivated: vl.activated()
        }
    }
    component FieldRow: ColumnLayout {
        id: fieldRow
        default property alias content: rowLine.data
        property bool startsGroup: false
        Layout.fillWidth: true
        spacing: 0
        Rectangle {
            visible: fieldRow.startsGroup
            Layout.fillWidth: true
            Layout.topMargin: Theme.spSm
            Layout.bottomMargin: Theme.spSm
            implicitHeight: 1
            color: Theme.border
        }
        RowLayout {
            id: rowLine
            Layout.fillWidth: true
            Layout.minimumHeight: Theme.chipH + (root.compact ? Theme.spXs : Theme.spSm)
            spacing: root.compact ? Theme.spSm : Theme.spLg
        }
    }

    readonly property bool compact: width < Theme.px(380) || height < Theme.px(610)
    readonly property real gutter: root.compact ? Theme.spXl : Theme.sp2xl
    readonly property real labelWidth: Math.min(Theme.px(115), width * .28)
    function _revealFocus() {
        if (!root.visible || !root.Window.window) return;
        const field = root.Window.window.activeFocusItem;
        let node = field;
        while (node && node !== col) node = node.parent;
        if (!node) return;
        const edit = field as TextEdit;
        const input = field as TextInput;
        const caret = edit ? edit.cursorRectangle : input ? input.cursorRectangle : null;
        const y = field.mapToItem(flick.contentItem, 0, caret ? caret.y : 0).y;
        const bottom = y + (caret ? caret.height : field.height) + Theme.spMd;
        if (y < flick.contentY + Theme.spMd) flick.contentY = Math.max(0, y - Theme.spMd);
        else if (bottom > flick.contentY + flick.height)
            flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, bottom - flick.height));
    }
    Connections {
        target: root.Window.window
        enabled: root.visible
        function onActiveFocusItemChanged() { Qt.callLater(root._revealFocus); }
    }
    RowLayout {
        id: panelHead
        objectName: "event-header"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.gutter
        anchors.rightMargin: root.gutter
        anchors.topMargin: root.compact ? Theme.spSm : Theme.spLg
        spacing: Theme.spSm
        MeetingIcon { ink: Theme.accentStrong }
        Text {
            id: kindText
            objectName: "event-kind"
            Layout.maximumWidth: Math.max(Theme.px(56), root.width - Theme.px(174))
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: root.typeLabel(root.type) + (root.repeating ? " · " + I18n.t("event.kind.repeats") : "")
            color: kindCA.hovered ? Theme.text : Theme.accentStrong
            font.weight: Theme.fwTitle
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            ClickArea {
                id: kindCA
                enabled: !root.readOnly
                label: I18n.t("editor.label.eventType") + " · " + kindText.text
                onActivated: typeMenu.popup(kindText, 0, kindText.height)
            }
            AppMenu {
                id: typeMenu
                Repeater {
                    model: root.types
                    delegate: AppMenuItem {
                        required property string modelData
                        text: root.typeLabel(modelData)
                        marked: root.type === modelData
                        onTriggered: { root.type = modelData; root._save("text"); }
                    }
                }
            }
        }
        Icon { name: "chevron-down"; visible: !root.readOnly; size: Theme.fsSm; color: Theme.accentStrong
            ClickArea { label: kindText.text; activeFocusOnTab: false; Accessible.ignored: true; onActivated: typeMenu.popup(kindText, 0, kindText.height) }
        }
        Item { Layout.fillWidth: true }
        Text {
            objectName: "event-saved"
            textFormat: Text.PlainText
            text: root.readOnly ? I18n.t(root.canChange && root.external.writeEnabled
                ? "event.change.source" : "event.readOnlyFrom").arg(root.sourceCalendar)
                : root._savedShown ? I18n.t("event.saved") : root._saveError ? "" : I18n.t("event.saving")
            color: Theme.textMuted
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            elide: Text.ElideRight
            Layout.maximumWidth: Math.min(Theme.px(220), root.width * 0.42)
        }
        IconButton {
            objectName: "event-close"
            glyph: "×"
            label: I18n.t("common.close")
            onActivated: root.close()
        }
    }

    Flickable {
        id: flick
        objectName: "event-scroll"
        anchors.top: panelHead.bottom
        anchors.bottom: panelActions.top
        anchors.bottomMargin: Theme.spMd + 1
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.gutter + 1
        anchors.rightMargin: root.gutter
        contentHeight: col.implicitHeight + col.y + Theme.spXl
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: col
            width: flick.width
            y: root.compact ? Theme.spSm : Theme.spXl
            spacing: 0

            TextArea {
                id: titleField
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                KeyNavigation.tab: whenField
                Keys.onPressed: event => { DesktopKeys.atEdge(titleField, event); }
                Keys.onReturnPressed: whenField.forceActiveFocus(Qt.TabFocusReason)
                Keys.onEnterPressed: whenField.forceActiveFocus(Qt.TabFocusReason)
                onCursorRectangleChanged: if (activeFocus) Qt.callLater(root._revealFocus)
                objectName: "event-title"
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.spMd
                leftPadding: 0; rightPadding: 0; topPadding: 0; bottomPadding: Theme.spXs
                readOnly: root.readOnly
                color: Theme.text
                placeholderText: I18n.t("event.ph.title")
                placeholderTextColor: Theme.textDim
                font.family: Theme.fontDisplay
                font.pixelSize: root.compact ? Theme.fsXl : Theme.fs2xl
                font.weight: Theme.fwScreenTitle
                selectionColor: Theme.segmentSelected
                selectedTextColor: Theme.segmentSelectedText
                selectByMouse: true
                background: Item {}
                Accessible.name: I18n.t("common.title")
                ContextMenu.menu: TextEditMenu { editor: titleField }
                onTextChanged: root._textEdited()
            }

            Text {
                objectName: "event-save-error"
                visible: text.length > 0
                Layout.fillWidth: true
                Layout.bottomMargin: Theme.spSm
                textFormat: Text.PlainText
                text: root._saveError || root._whenError
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            FieldRow {
                RowLabel { text: I18n.t("event.row.when") }
                ValueField {
                    id: whenField
                    property bool typingTime: false
                    objectName: "event-when"
                    // Keep the displayed label when focus moves to this field.
                    // Restoring the pre-binding value used to clear it after selectAll.
                    Binding on text {
                        when: !whenField.activeFocus && !whenField.typingTime
                        value: root.whenLabel()
                        restoreMode: Binding.RestoreNone
                    }
                    Accessible.name: I18n.t("event.row.when")
                    onActiveFocusChanged: if (activeFocus && !typingTime) { text = root.whenLabel(); selectAll(); }
                    onTextEdited: whenField.typingTime = true
                    function commitTime() {
                        if (root._loading || !root.opened || !typingTime || discardPrompt.visible) return;
                        // Return is followed by editingFinished. Consume the input once.
                        const input = text;
                        typingTime = false;
                        const error = root.applyWhen(input);
                        root._whenError = error;
                        if (error) {
                            typingTime = true;
                            text = input;
                            return;
                        }
                        text = root.whenLabel();
                    }
                    onAccepted: {
                        whenField.commitTime();
                        if (!root._whenError && !scopePrompt.visible) repeatLink.forceActiveFocus();
                    }
                    onEditingFinished: whenField.commitTime()
                    Keys.onEscapePressed: (e) => { root.dismissTop(); e.accepted = true; }
                    Keys.onDownPressed: e => {
                        e.accepted = !root.readOnly && !whenField.inputMethodComposing;
                        if (e.accepted && !e.isAutoRepeat) root.openDayPicker();
                    }
                }
                Rectangle {
                    visible: !root.readOnly
                    implicitWidth: Theme.chipH
                    implicitHeight: Theme.chipH
                    radius: Theme.radiusMd
                    color: dayAction.hovered || dayAction.keyboardFocused ? Theme.workFill : "transparent"
                    Icon { anchors.centerIn: parent; name: "calendar"; size: Theme.fsLg; color: Theme.accentStrong }
                    ClickArea {
                        id: dayAction
                        objectName: "event-change-day"
                        label: I18n.t(root.allDay ? "calendar.typeDate" : "event.capture.pickTime")
                        onActivated: root.openDayPicker()
                    }
                }
            }
            FieldRow {
                visible: !root.allDay
                RowLabel { text: I18n.t("common.timezone") }
                ValueLink {
                    id: zoneLink
                    objectName: "event-zone"
                    showArrow: true
                    activeFocusOnTab: true
                    text: root.zoneText()
                    // Local time is the quiet default, like "+ link a task".
                    add: root.tz.length === 0
                    font.features: Theme.tabularNums
                    Accessible.name: I18n.t("common.timezone")
                    onActivated: root.openZonePicker()
                    ZonePicker {
                        id: zonePicker
                        // Right-aligned with the row, so it stays inside the panel.
                        x: zoneLink.width - width
                        y: zoneLink.height + Theme.spXs
                        onPicked: (tz) => root.setZone(tz)
                        onClosed: if (root.opened && !root._loading && !scopePrompt.visible) zoneLink.forceActiveFocus()
                    }
                }
            }
            FieldRow {
                RowLabel { text: I18n.t("event.row.repeat") }
                ValueLink {
                    id: repeatLink
                    objectName: "event-repeat"
                    activeFocusOnTab: true
                    // A series kept in another zone repeats on that zone's
                    // days, which here can be a day off (A6-5): they are
                    // named as that zone has them, with the city beside.
                    text: root._foreignZone && root.rule.length > 0
                          ? EventRule.describe(root.rule, root._zoneDate(), I18n) + " · " + AppController.zoneName(root.tz)
                          : EventRule.describe(root.rule, root.pickedDate, I18n)
                    onActivated: repeatMenu.popup(repeatLink, 0, repeatLink.height)
                    AppMenu {
                        id: repeatMenu
                        Repeater {
                            model: root.repeatKinds
                            delegate: AppMenuItem {
                                required property string modelData
                                text: I18n.t("repeat." + modelData)
                                marked: root.repeatKindOf(root.rule) === modelData
                                onTriggered: root.setRepeat(modelData)
                            }
                        }
                    }
                }
            }
            // A rule written by hand (an import's BYSETPOS, an end date, a count).
            ValueField {
                id: customField
                objectName: "event-rule-custom"
                visible: root._customOpen
                Layout.leftMargin: root.labelWidth + Theme.spLg
                font.family: Theme.fontMono
                font.pixelSize: Theme.fsSm
                placeholderText: I18n.t("repeat.custom.ph")
                onAccepted: root.setCustomRule(customField.text)
                Keys.onEscapePressed: (e) => { root.dismissTop(); e.accepted = true; }
            }
            FieldRow {
                startsGroup: true
                visible: !!root._stored.organizer
                RowLabel { text: I18n.t("event.organizer") }
                ValueField {
                    objectName: "event-organizer"
                    readOnly: true
                    text: root._stored.organizer || ""
                }
            }
            FieldRow {
                startsGroup: !root._stored.organizer
                visible: !root.readOnly || !!attField.text
                RowLabel { text: I18n.t("event.row.people") }
                ValueField {
                    id: attField
                    objectName: "event-attendees"
                    placeholderText: I18n.t("event.ph.people")
                    onTextChanged: { if (attField.activeFocus) attSuggest.refresh(); root._textEdited(); }
                    onCursorPositionChanged: if (attField.activeFocus) attSuggest.refresh()
                    onActiveFocusChanged: attField.activeFocus ? attSuggest.refresh() : attSuggest.dismiss()
                    Keys.onPressed: (e) => {
                        if (root.readOnly || !attSuggest.isOpen) return;
                        if (e.key === Qt.Key_Down) { attSuggest.move(+1); e.accepted = true; }
                        else if (e.key === Qt.Key_Up) { attSuggest.move(-1); e.accepted = true; }
                        else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                                 && !(e.modifiers & Qt.ControlModifier)) {
                            attSuggest.accept();
                            e.accepted = true;
                        }
                    }

                    // People offered for the name under the caret.
                    Popup {
                        PopupArrival { popup: attSuggest; dialog: false }
                        id: attSuggest
                        objectName: "event-attendee-suggest"
                        property var items: []
                        property int sel: 0
                        readonly property bool isOpen: attSuggest.visible && attSuggest.items.length > 0
                        y: attField.height + 2
                        margins: Theme.spSm
                        width: Theme.popupWidth(Math.max(attField.width, 240), Overlay.overlay)
                        height: Math.min(attSuggest.items.length, 6) * Theme.rowH + 4
                        padding: Theme.sp2xs
                        focus: false
                        modal: false
                        closePolicy: Popup.NoAutoClose
                        visible: attSuggest.items.length > 0

                        function refresh() {
                            const tok = Attendees.tokenAt(attField.text, attField.cursorPosition);
                            if (root._loading || root.readOnly || attField.text === root._stored.attendees || !tok.query.trim().length) {
                                attSuggest.dismiss();
                                return;
                            }
                            attSuggest.items = Attendees.suggest(AppController.pingCandidates(), tok.query,
                                                                 Attendees.listed(attField.text, tok.start), 6,
                                                                 (q, n, h) => AppController.personMatchRank(q, n, h));
                            attSuggest.sel = 0;
                        }
                        function dismiss() { attSuggest.items = []; }
                        function move(d) { attSuggest.sel = Math.max(0, Math.min(attSuggest.items.length - 1, attSuggest.sel + d)); }
                        function accept() {
                            if (root.readOnly || !attSuggest.isOpen) return;
                            const tok = Attendees.tokenAt(attField.text, attField.cursorPosition);
                            const r = Attendees.apply(attField.text, tok, attSuggest.items[attSuggest.sel].token);
                            attField.text = r.text;
                            attField.cursorPosition = r.caret;
                            dismiss();
                        }

                        background: PopupSurface {}
                        contentItem: ListView {
                            clip: true
                            interactive: false
                            model: attSuggest.items
                            delegate: Rectangle {
                                id: sugRow
                                required property var modelData
                                required property int index
                                width: ListView.view.width
                                height: Theme.rowH
                                radius: Theme.radiusSm
                                color: sugRow.index === attSuggest.sel ? Theme.panel3 : (sugMA.hovered ? Theme.panel2 : "transparent")
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                                    spacing: Theme.spMd
                                    Text {
                                        textFormat: Text.PlainText
                                        text: sugRow.modelData.display
                                        color: Theme.text; font.pixelSize: Theme.fsSm
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    Text {
                                        visible: (sugRow.modelData.role || "").length > 0
                                        textFormat: Text.PlainText
                                        text: sugRow.modelData.role || ""
                                        color: Theme.textMuted; font.pixelSize: Theme.fsXs
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: 110
                                    }
                                }
                                ClickArea {
                                    id: sugMA
                                    label: sugRow.modelData.display
                                    onActivated: {
                                        attSuggest.sel = sugRow.index;
                                        attSuggest.accept();
                                        attField.forceActiveFocus();
                                    }
                                }
                            }
                        }
                    }
                }
            }
            TextArea {
                objectName: "event-guests"
                Layout.fillWidth: true
                visible: !!root._stored.guestDetails && attField.text === root._stored.attendees
                text: visible ? root._stored.guestDetails : ""
                wrapMode: Text.Wrap
                readOnly: true
                selectByMouse: true
                background: null
                color: Theme.textMuted
                font.pixelSize: Theme.fsSm
                font.family: Theme.fontUi
            }
            FieldRow {
                visible: !!root._stored.response
                RowLabel { text: I18n.t("event.rsvp") }
                ValueField {
                    objectName: "event-response"
                    readOnly: true
                    text: root._stored.response ? I18n.t("event.response." + root._stored.response) : ""
                }
            }
            ColumnLayout {
                objectName: "event-external"
                Layout.fillWidth: true
                visible: root.readOnly
                spacing: Theme.spSm
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: Theme.fsSm
                    color: root.external.error ? Theme.danger : Theme.textMuted
                    text: !parent.visible ? "" : root.external.busy ? I18n.t("event.change.checking")
                        : root.external.error || (root.external.kind === "link" ? I18n.t("event.change.link")
                        : root.external.canDiscover ? I18n.t("event.change.discover")
                        : !root.canChange ? I18n.t("event.change." + (root.external.reason || "noRights"))
                        : root.external.account + " · " + I18n.t(root.external.writeEnabled ? "event.change.on" : "event.change.off"))
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    PillButton {
                        objectName: "event-source-refresh"
                        small: true
                        text: I18n.t("calsub.refresh")
                        enabled: !!root.external.id && !root.external.busy
                        onClicked: AppController.refreshCalendarSubscription(root.external.id)
                    }
                    PillButton {
                        objectName: "event-source-permission"
                        small: true
                        visible: root.canChange || !!root.external.canDiscover || !!root.external.writeEnabled
                        enabled: !root.external.busy
                        text: I18n.t(root.external.writeEnabled ? "event.change.disable" : "event.change.enable")
                        onClicked: AppController.setCalendarWriteEnabled(root.external.id, !root.external.writeEnabled)
                    }
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spXs
                    visible: root.canChange && !!root.external.writeEnabled && !root.pendingAction
                    Repeater {
                        model: root.external.actions || []
                        delegate: PillButton {
                            required property string modelData
                            objectName: "event-action-" + modelData
                            small: true
                            danger: modelData === "declined" || modelData === "cancel"
                            text: root.changeLabel(modelData)
                            onClicked: {
                                root.pendingVersion = root.external.version;
                                root.reviewedAt = Date.now();
                                root.pendingAction = modelData;
                                if (modelData === "alarm") {
                                    root.pendingOutlookLead = root.external.outlookReminder;
                                    outlookAlarm.forceActiveFocus();
                                } else if (modelData === "move") {
                                    movedStart.text = Qt.formatDate(root.pickedDate, "yyyy-MM-dd") + " "
                                        + String(Math.floor(root.startHour)).padStart(2, "0") + ":"
                                        + String(Math.round(root.startHour * 60) % 60).padStart(2, "0");
                                    movedStart.initialTime = movedStart.text;
                                    movedStart.forceActiveFocus();
                                    movedStart.selectAll();
                                } else {
                                    cancelChange.forceActiveFocus();
                                }
                            }
                        }
                    }
                }
                PillButton {
                    id: outlookAlarm
                    small: true
                    objectName: "event-outlook-alarm"
                    visible: root.pendingAction === "alarm"
                    text: visible ? root.outlookLeadLabel(root.pendingOutlookLead) + " ▾" : ""
                    onClicked: outlookLeads.popup(outlookAlarm, 0, outlookAlarm.height)
                    AppMenu {
                        id: outlookLeads
                        Repeater {
                            model: root.reminderChoices.filter(v => v !== -1)
                            delegate: AppMenuItem {
                                required property int modelData
                                text: root.outlookLeadLabel(modelData)
                                marked: modelData === root.pendingOutlookLead
                                onTriggered: root.pendingOutlookLead = modelData
                            }
                        }
                    }
                }
                TextField {
                    id: movedStart
                    objectName: "event-source-start"
                    Layout.fillWidth: true
                    visible: root.pendingAction === "move"
                    placeholderText: "YYYY-MM-DD HH:mm"
                    readonly property bool validTime: {
                        if (!visible || !/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$/.test(text.trim())) return false;
                        const value = new Date(text.trim().replace(" ", "T") + ":00");
                        return !isNaN(value.getTime()) && Qt.formatDateTime(value, "yyyy-MM-dd HH:mm") === text.trim()
                               && text.trim() !== initialTime;
                    }
                    property string initialTime: ""
                    Accessible.description: I18n.t("event.change.localTime") + " · " + placeholderText
                    Accessible.name: I18n.t("event.change.localTime")
                    ContextMenu.menu: TextEditMenu { editor: movedStart }
                    onAccepted: if (confirmChange.enabled) confirmChange.forceActiveFocus()
                    selectByMouse: true
                    color: Theme.text
                    background: FieldFrame {}
                }
                Text {
                    Layout.fillWidth: true
                    visible: root.pendingAction.length > 0
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: Theme.fsSm
                    color: Theme.text
                    text: !visible ? "" : root.changeLabel(root.pendingAction) + " · " + root.external.account
                        + "\n" + titleField.text + " · " + root.whenLabel()
                        + (root.pendingAction === "move" ? "\n" + I18n.t("event.change.localTime") + " " + movedStart.text : "")
                        + (root.pendingAction === "alarm" ? "\n" + root.outlookLeadLabel(root.external.outlookReminder)
                           + " → " + root.outlookLeadLabel(root.pendingOutlookLead) : "")
                        + (root.external.series ? "\n" + I18n.t("event.change.series") : "")
                        + (root.external.recurring ? "\n" + I18n.t("event.change.single") : "")
                        + "\n" + I18n.t(root.pendingAction === "alarm" ? "event.change.alarmNote"
                            : root.external.personal ? "event.change.personal"
                            : (root.pendingAction === "move" || root.pendingAction === "cancel") ? "event.change.notify" : "event.change.reply")
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    visible: root.pendingAction.length > 0
                    PillButton {
                        id: cancelChange
                        text: I18n.t("common.cancel")
                        onClicked: root.pendingAction = ""
                    }
                    PillButton {
                        id: confirmChange
                        objectName: "event-source-confirm"
                        primary: true
                        enabled: root.reviewStillCurrent(root.external)
                            && (root.pendingAction !== "move" || movedStart.validTime)
                            && (root.pendingAction !== "alarm" || root.pendingOutlookLead !== root.external.outlookReminder)
                        text: I18n.t(root.external.personal || root.pendingAction === "alarm" ? "event.change.apply" : "event.change.send")
                        onClicked: {
                            if (ArmGuard.tooSoon(root.reviewedAt) || !root.reviewStillCurrent(root.external)) return;
                            if (AppController.submitCalendarAction(root.eventId, root.pendingVersion,
                                                               root.pendingAction, root.pendingAction === "alarm"
                                                                   ? String(root.pendingOutlookLead) : movedStart.text)) root.pendingAction = "";
                        }
                    }
                }
            }
            FieldRow {
                visible: !root.readOnly || root.location.length > 0
                RowLabel { text: I18n.t("event.location") }
                ValueField {
                    objectName: "event-location"
                    text: root.location
                    onTextEdited: { root.location = text; root._textEdited(); }
                }
            }
            FieldRow {
                visible: !root.readOnly || !!root._confirmedJoin
                RowLabel { text: I18n.t("event.row.call") }
                ValueField {
                    id: callField
                    objectName: "event-call"
                    placeholderText: root._confirmedJoin || I18n.t("event.ph.call")
                    Accessible.name: I18n.t("event.row.call")
                    onTextChanged: root._textEdited()
                }
            }
            FieldRow {
                visible: root._separatePage && (!root.readOnly || (!!pageField.text && pageField.text !== root._confirmedJoin))
                RowLabel { text: I18n.t("event.page") }
                ValueField {
                    id: pageField
                    objectName: "event-page-url"
                    Accessible.name: I18n.t("event.page")
                    placeholderText: "https://"
                    onTextChanged: root._textEdited()
                }
                PillButton {
                    objectName: "event-document"
                    visible: /^https?:\/\//i.test(pageField.text.trim()) && pageField.text.trim() !== root._confirmedJoin
                    small: true
                    text: I18n.t("reminder.open")
                    actionHint: I18n.t("event.openUrl") + " · " + pageField.text.trim()
                    onClicked: AppController.openExternalLink(pageField.text.trim())
                }
            }
            FieldRow {
                startsGroup: true
                visible: !root.allDay
                RowLabel { text: I18n.t(root.personalAlarm ? "event.reminder.personal" : "event.row.reminder") }
                ValueLink {
                    id: reminderLink
                    objectName: "event-reminder"
                    activeFocusOnTab: true
                    enabled: !root.readOnly || root.personalAlarm
                    text: !root.personalAlarm ? root.reminderLabel(root.reminderMinutes)
                        : root._localAlarm === -1 ? I18n.t("event.reminder.inherit").arg(root.reminderLabel(root.reminderMinutes))
                        : root.reminderLabel(root._localAlarm)
                    onActivated: reminderMenu.popup(reminderLink, 0, reminderLink.height)
                    AppMenu {
                        id: reminderMenu
                        Repeater {
                            model: root.reminderChoices
                            delegate: AppMenuItem {
                                required property int modelData
                                text: root.personalAlarm && modelData === -1
                                    ? I18n.t("event.reminder.inherit").arg(root.reminderLabel(root.reminderMinutes))
                                    : root.reminderLabel(modelData)
                                marked: (root.personalAlarm ? root._localAlarm : root.reminderMinutes) === modelData
                                onTriggered: root._chooseAlarm(modelData)
                            }
                        }
                        AppMenuItem {
                            objectName: "event-reminder-at"
                            visible: !root.allDay
                            height: visible ? implicitHeight : 0
                            text: I18n.t("event.reminder.atCustom")
                            onTriggered: { remindAtField.text = ""; root._remindAtEditing = true; Qt.callLater(remindAtField.forceActiveFocus); }
                        }
                    }
                }
                ValueField {
                    id: remindAtField
                    readOnly: root.readOnly && !root.personalAlarm
                    objectName: "event-reminder-at-field"
                    visible: root._remindAtEditing
                    Layout.fillWidth: false
                    Layout.preferredWidth: Theme.px(80)
                    font.family: Theme.fontMono
                    placeholderText: I18n.t("event.reminder.atPh")
                    color: root._remindAtBad ? Theme.danger : Theme.text
                    onTextChanged: root._remindAtBad = false
                    onAccepted: root.applyRemindAt(remindAtField.text)
                    Keys.onEscapePressed: (e) => { root.dismissTop(); e.accepted = true; }
                    ToolTip.visible: remindAtField.visible && root._remindAtBad
                    ToolTip.text: I18n.t("event.reminder.atBad")
                }
            }
            Text {
                Layout.fillWidth: true
                visible: root.personalAlarm || (!root.allDay && !root.alertsEnabled)
                color: root.alertsEnabled ? Theme.textMuted : Theme.warning
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                text: I18n.t(root.alertsEnabled ? "event.reminder.localOnly" : "event.reminder.disabled")
            }
            FieldRow {
                visible: !root.readOnly || root.taskId.length > 0
                RowLabel { text: I18n.t("event.row.task") }
                ValueLink {
                    id: taskLink
                    objectName: "event-task"
                    visible: !taskInput.visible
                    enabled: !root.readOnly || !!taskLink.task.id
                    actionIcon: root.readOnly ? "chevron-right" : "chevron-down"
                    activeFocusOnTab: true
                    readonly property var task: root.taskId.length > 0 && linkedTask.rev >= 0 && AppController.profiles.length >= 0
                        ? AppController.eventTaskTarget(root.taskId, root.profileId, true) : ({})
                    add: root.taskId.length === 0
                    text: root.taskId.length === 0 ? "+ " + I18n.t("event.task.link")
                        : taskLink.task.ambiguous ? I18n.t("event.task.ambiguous").arg(root.taskId)
                        : taskLink.task.id ? taskLink.task.key + " " + taskLink.task.title
                        : I18n.t("event.task.notFound").arg(root.taskId)
                    function openLinked() {
                        const target = AppController.eventTaskTarget(root.taskId, root.profileId, true);
                        if (target.id) root.taskRequested(target.id, target.profileId);
                        else root._error = I18n.t(target.ambiguous ? "event.task.ambiguous" : "event.task.notFound").arg(root.taskId);
                    }
                    onActivated: {
                        if (root.readOnly) { taskLink.openLinked(); return; }
                        if (root.taskId.length === 0) { taskInput.visible = true; taskInput.forceActiveFocus(); }
                        else taskMenu.popup(taskLink, 0, taskLink.height);
                    }
                    AppMenu {
                        id: taskMenu
                        AppMenuItem {
                            objectName: "event-task-open"
                            text: I18n.t("event.task.open")
                            enabled: !!taskLink.task.id
                            onTriggered: taskLink.openLinked()
                        }
                        AppMenuItem { text: I18n.t("event.task.unlink"); onTriggered: root.setTaskTarget(root.profileId, "") }
                    }
                }
                ValueField {
                    id: taskInput
                    objectName: "event-task-input"
                    visible: false
                    placeholderText: I18n.t("event.task.ph") + " · " + root.profileName(root.profileId || AppController.activeProfileId)
                    Accessible.name: I18n.t("event.row.task")
                    onAccepted: root.linkTaskAddress(taskInput.text.trim(), false)
                    Keys.onEscapePressed: (e) => { root.dismissTop(); e.accepted = true; }
                }
                PillButton {
                    id: taskSearch
                    objectName: "event-task-find"
                    visible: taskInput.visible && !root.readOnly && (!root.profileId || root.profileId === AppController.activeProfileId)
                    small: true
                    text: I18n.t("common.search")
                    actionHint: I18n.t("ws.widget.chooseTask")
                    onClicked: {
                        taskPicker.targetSlot = root._inputKey();
                        taskPicker.showAt(taskInput);
                    }
                }
            }
            FieldRow {
                visible: !root.readOnly || root.profileId.length > 0
                RowLabel { text: I18n.t("event.row.profile") }
                ValueLink {
                    id: profileLink
                    objectName: "event-profile"
                    activeFocusOnTab: true
                    text: root.profileName(root.profileId)
                    onActivated: profileMenu.popup(profileLink, 0, profileLink.height)
                    AppMenu {
                        id: profileMenu
                        AppMenuItem {
                            text: I18n.t("event.profile.all")
                            marked: root.profileId.length === 0
                            onTriggered: root.selectProfile("")
                        }
                        Repeater {
                            model: AppController.profiles
                            delegate: AppMenuItem {
                                required property var modelData
                                text: modelData.name
                                marked: root.profileId === modelData.id
                                onTriggered: root.selectProfile(modelData.id)
                            }
                        }
                    }
                }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.border }

            Text {
                objectName: "event-error"
                visible: root._error.length > 0
                Layout.fillWidth: true
                Layout.topMargin: Theme.spSm
                textFormat: Text.PlainText
                text: root._error
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }

            // The agenda: links, what to bring up. The meeting's notes.
            TextArea {
                id: agenda
                textFormat: TextEdit.PlainText
                onCursorRectangleChanged: if (activeFocus) Qt.callLater(root._revealFocus)
                Keys.onPressed: (event) => { DesktopKeys.atEdge(agenda, event); }
                objectName: "event-agenda"
                visible: !root.readOnly || text.length > 0
                Layout.fillWidth: true
                Layout.topMargin: Theme.spLg
                Layout.minimumHeight: root.readOnly ? 0 : Math.max(Theme.px(82), Math.min(Theme.px(190), root.height * .18))
                wrapMode: TextEdit.Wrap
                readOnly: root.readOnly
                placeholderText: I18n.t("event.ph.agenda")
                placeholderTextColor: Theme.textMuted
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                selectByMouse: true
                padding: Theme.spMd
                background: Rectangle {
                    radius: Theme.radiusMd
                    color: agenda.activeFocus ? Theme.panel : Theme.panel2
                    border.width: 1
                    border.color: agenda.activeFocus ? Theme.accent : Theme.border
                }
                ContextMenu.menu: TextEditMenu { editor: agenda }
                onTextChanged: root._textEdited()
            }

        }
    }

    RowLayout {
        id: panelActions
        objectName: "event-actions"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: root.gutter
        anchors.rightMargin: root.gutter
        anchors.bottomMargin: root.compact ? Theme.spSm : Theme.spLg
        spacing: Theme.spMd
        Rectangle {
            visible: !root.readOnly
            implicitWidth: Theme.rowH
            implicitHeight: Theme.rowH
            radius: Theme.radiusMd
            color: deleteCA.hovered || deleteCA.keyboardFocused ? Theme.panel2 : "transparent"
            Icon {
                anchors.centerIn: parent
                name: "trash"
                size: Theme.fsLg
                color: deleteCA.hovered || deleteCA.keyboardFocused ? Theme.dangerLink : Theme.textMuted
            }
            ClickArea {
                id: deleteCA
                objectName: "event-delete"
                label: I18n.t(root._isDraft ? "event.discardDraft" : root.repeating ? "event.deleteSeries" : "event.delete")
                onActivated: root.deleteEvent()
            }
        }
        Flow {
            Layout.fillWidth: true
            layoutDirection: Qt.RightToLeft
            spacing: Theme.spMd
            PillButton {
                id: joinText
                objectName: "event-join"
                readonly property string target: root._savedShown ? root._confirmedJoin : ""
                visible: root._confirmedJoin.length > 0
                enabled: target.length > 0
                primary: true
                small: root.compact
                text: I18n.t("event.join")
                actionHint: target ? text + " · " + target : text
                onClicked: {
                    if (!root.opened || !target || root._owner !== AppController.activeProfileId) return;
                    AppController.openExternalLink(/^[a-z]+:\/\//i.test(target) ? target : "https://" + target);
                }
            }
            PillButton {
                objectName: "event-meeting-note"
                visible: String(root.eventId || "").length > 0
                readonly property string sourceDay: root._slotDate
                readonly property bool hasNote: visible && AppController.meetingNoteIdFor(root.eventId, titleField.text, root.pickedDate, sourceDay).length > 0
                primary: !joinText.visible
                small: root.compact
                text: I18n.t(hasNote ? "meeting.noteOpen" : "meeting.note")
                onClicked: {
                    const eid = root.eventId;
                    const dt = root.pickedDate;
                    const original = sourceDay;
                    if (!root.close()) return;
                    AppController.openOrCreateMeetingNote(eid, dt, original);
                }
            }
        }
    }

    Rectangle {
        anchors.left: panelActions.left
        anchors.right: panelActions.right
        anchors.bottom: panelActions.top
        anchors.bottomMargin: Theme.spMd
        height: 1
        color: Theme.border
    }
}
