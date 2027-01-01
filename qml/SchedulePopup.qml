// s / Shift S (APP-278): when the task gets done, or its deadline, typed in
// one small field — the quick input's own reading of dates ("пт 15:00",
// "завтра", "через 2 дня 10:30"; "нет" takes it off). The line under the
// field says what Enter would set, and a meeting at the same time is said
// as a fact, never as a refusal. Enter sets it (one undo step, as a drag
// does), Esc leaves everything as it was, Tab opens the calendar.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import TodoCpp
import "Reschedule.js" as Resched
import "TaskDates.js" as TaskDates

Popup {
    PopupArrival { popup: root; dialog: false }
    id: root
    objectName: "schedule-popup"
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    padding: Theme.spLg
    margins: Theme.spSm
    width: Theme.popupWidth(Theme.px(424), Overlay.overlay)

    // The tasks it sets (the selection, or the one under the cursor).
    property var taskIds: []
    property string owner: ""
    function focusInput() { input.forceActiveFocus(); }
    // "scheduled" (s) or "due" (Shift S).
    property string field: "scheduled"
    property bool explicitPlan: false
    property string chainTarget: ""
    signal chainScheduled()
    readonly property bool due: root.field === "due"
    property var sequence: []
    // The usual shortcut on a reminder moves its alarm. Only an explicit
    // plan in the document (or scheduling a selection) creates a work block.
    readonly property var reminder: !root.due && !root.explicitPlan && root.sequence.length === 1 && root.sequence[0].reminder
                                  ? root.sequence[0] : null
    readonly property string _label: I18n.t(root.reminder ? "eventLog.src.reminder" : root.due ? "schedule.label.due" : "schedule.label.when")
    property bool _stale: false
    property var _picked: null
    signal pickDateRequested(date current, bool timed)

    function _stamp(d) {
        return Resched.valid(d) ? d.getTime() : null;
    }
    function checkTargets() {
        if (root._stale || root.owner !== AppController.activeProfileId || root.taskIds.length === 0 || !root.visible) return false;
        if (root.chainTarget) {
            const order = Planning.inspect(root.chainTarget).order || [];
            if (order.length !== root.taskIds.length || order.some((id, i) => id !== root.taskIds[i])) {
                root._stale = true;
                return false;
            }
        }
        const now = AppController.taskScheduleSequence(root.taskIds);
        for (let i = 0; i < root.taskIds.length; i++) {
            const old = root.sequence[i];
            const task = now[i];
            if (!task || !old || old.id !== task.id || old.address !== task.address || old.kind !== task.kind
                    || root._changed(old, task)) {
                root._stale = true;
                return false;
            }
        }
        return true;
    }
    function _changed(old, task) {
        if (root.due) return root._stamp(old.dueAt) !== root._stamp(task.dueAt) || old.dueHasTime !== task.dueHasTime;
        if (old.reminder !== task.reminder || (root.chainTarget && (old.title !== task.title
            || old.defaultDuration !== task.defaultDuration || root._stamp(old.dueAt) !== root._stamp(task.dueAt)
            || old.dueHasTime !== task.dueHasTime))) return true;
        if (old.reminder && !root.explicitPlan) return task.closed || old.title !== task.title || old.url !== task.url
            || old.lead !== task.lead || root._stamp(old.remindAt) !== root._stamp(task.remindAt);
        return root._stamp(old.scheduledAt) !== root._stamp(task.scheduledAt) || old.scheduledHasTime !== task.scheduledHasTime
            || old.minutes !== task.minutes || old.someday !== task.someday;
    }
    function pickDate() {
        if (!root.checkTargets()) return;
        if (root.reminder) {
            const current = root.reminder.remindAt;
            const seed = Resched.valid(current) && current.getTime() > Date.now()
                ? new Date(current) : new Date(Date.now() + 3600000);
            if (root.parsed.state === "ok") {
                const d = root.parsed.when;
                seed.setFullYear(d.getFullYear(), d.getMonth(), d.getDate());
                if (root.parsed.timed) seed.setHours(d.getHours(), d.getMinutes());
            }
            root.pickDateRequested(seed, true);
            return;
        }
        if (root.parsed.state === "ok") {
            root.pickDateRequested(root.parsed.when, root.parsed.timed);
            return;
        }
        const task = root.taskIds.length === 1 ? root.sequence[0] : {};
        const date = root.due ? task.dueAt : task.scheduledAt;
        root.pickDateRequested(Resched.valid(date) ? date : AppController.selectedDate,
            !!(Resched.valid(date) && (root.due ? task.dueHasTime : task.scheduledHasTime)));
    }
    function openFor(ids, field) {
        if (!ids || ids.length === 0 || !["due", "scheduled", "plan", "chain"].includes(field)) return;
        if (field === "chain" && ids.length < 2) return;
        root.owner = AppController.activeProfileId;
        root.chainTarget = field === "chain" ? ids[ids.length - 1] : "";
        root.explicitPlan = field === "plan" || !!root.chainTarget;
        root.field = root.explicitPlan ? "scheduled" : field;
        root.taskIds = Array.from(new Set(Array.from(ids).filter(Boolean)));
        root.sequence = AppController.taskScheduleSequence(root.taskIds);
        if (root.reminder?.closed) {
            root.close();
            AppController.showToast(I18n.t("schedule.reminder.closed"));
            return;
        }
        root._stale = root.sequence.length !== root.taskIds.length;
        root._picked = null;
        input.text = "";
        open();
        root.focusInput();
        if (root.chainTarget) root.suggestStart();
    }
    // A suggestion is just an editable preview. Use Today’s actual free
    // windows (including lunch and work hours), not a guessed start time.
    function suggestStart() {
        const now = new Date();
        const step = Math.max(1, Theme.snapMinutes);
        const first = now.getHours() * 60 + now.getMinutes() + now.getSeconds() / 60;
        const today = AppController.todayData(now, Theme.todayAllProfiles);
        for (const gap of today.free || []) {
            const time = Math.ceil(Math.max(first, gap.start * 60) / step) * step;
            if (time + root._minutes <= gap.end * 60 + 1e-8) {
                root.applyDate(Resched.atHour(now, time / 60), true);
                return;
            }
        }
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() {
            root.owner = "";
            root.taskIds = [];
            root.sequence = [];
            root._picked = null;
            input.clear();
            root.close();
        }
    }

    readonly property var _noWords: ["нет", "no", "none", "-", "—", "убрать", "clear"]
    // Parked for later from s (A1-15): the plan date goes, "someday" is set.
    readonly property var _somedayWords: ["когда-нибудь", "когданибудь", "someday", "отложить"]
    function _valid(d) { return !!d && !!d.getTime && !isNaN(d.getTime()); }
    // { state: "empty" | "clear" | "unknown" | "ok", when, timed }
    function read(raw) {
        const s = String(raw || "").trim();
        if (s.length === 0) return { state: "empty" };
        if (root._noWords.indexOf(s.toLowerCase()) >= 0) return { state: "clear" };
        if (!root.due && !root.reminder && root._somedayWords.indexOf(s.toLowerCase()) >= 0) return { state: "someday" };
        const p = AppController.captureParse("x " + s, new Date(), []);
        let when = root.due ? p.due : p.when;
        let timed = root.due ? p.dueHasTime : p.whenHasTime;
        if (!root._valid(when)) {
            when = root.due ? p.when : p.due;
            timed = root.due ? p.whenHasTime : p.dueHasTime;
        }
        if (!root._valid(when)) return { state: "unknown" };
        return { state: "ok", when: when, timed: timed === true };
    }
    readonly property var parsed: root._picked || root.read(input.text)
    readonly property bool multiple: root.taskIds.length > 1
    readonly property real _minutes: root.sequence.length
        ? root.sequence[root.sequence.length - 1].offset + root.sequence[root.sequence.length - 1].minutes : 60
    readonly property bool _ordered: root.multiple && !root.due && root.parsed.state === "ok" && !!root.parsed.timed
    // A chain can contain an existing day-only plan or a fixed appointment.
    // Expose moves even when the affected row is below the fold.
    function moves(row) {
        return !!root.chainTarget && root._ordered && Resched.valid(row.scheduledAt)
            && (!row.scheduledHasTime || row.scheduledAt.getTime() !== root.parsed.when.getTime() + row.offset * 60000);
    }
    readonly property int moveCount: root.chainTarget && root._ordered
        ? root.sequence.filter(row => root.moves(row)).length : 0
    readonly property bool _overDay: root._ordered && root.parsed.when.getTime() + root._minutes * 60000 >
        Resched.addDays(Resched.dayOf(root.parsed.when), 1).getTime()

    // One planner snapshot per day, shared by the preview and all candidate slots.
    property int _revision: 0
    readonly property real _planDay: !root.due && !root.reminder && root.parsed.state === "ok" && root.parsed.timed
        ? Resched.dayOf(root.parsed.when).getTime() : NaN
    function updateBusy() { if (root.visible && !isNaN(root._planDay)) ++root._revision; }
    component PlanWatch: Connections {
        enabled: root.visible && !isNaN(root._planDay)
        function onDataChanged() { Qt.callLater(root.updateBusy); }
        function onModelReset() { Qt.callLater(root.updateBusy); }
        function onRowsInserted() { Qt.callLater(root.updateBusy); }
        function onRowsRemoved() { Qt.callLater(root.updateBusy); }
    }
    PlanWatch { target: AppController.events }
    PlanWatch { target: AppController.tasks }
    readonly property var _occupied: {
        root._revision;
        return root.visible && !isNaN(root._planDay)
            ? Resched.busyBlocks(AppController, new Date(root._planDay), root.taskIds) : [];
    }
    function _busyOn(d) {
        return root.visible && Resched.dayOf(d).getTime() === root._planDay ? root._occupied
            : Resched.busyBlocks(AppController, d, root.taskIds);
    }
    function _clash(when, minutes) {
        const start = when.getHours() + when.getMinutes() / 60;
        const matches = root._busyOn(when).filter(b => b.start < start + minutes / 60 - 1e-8 && b.end > start + 1e-8);
        if (!matches.length) return "";
        return String(matches[0].title || I18n.t("datePicker.busy"))
            + (matches.length > 1 ? " · " + I18n.t("schedule.moreConflicts").arg(matches.length - 1) : "");
    }
    function nearestFree(when, minutes, at) {
        const now = at || new Date();
        if (Resched.dayOf(when) < Resched.dayOf(now)) return null;
        const occupied = root._busyOn(when);
        const step = Math.max(1, Theme.snapMinutes);
        const stop = Math.min(24, AppController.workdayEnd) * 60;
        const earliest = Math.max(AppController.workdayStart * 60, when.getHours() * 60 + when.getMinutes(),
            Resched.sameDay(when, now) ? now.getHours() * 60 + now.getMinutes() + now.getSeconds() / 60 : 0);
        for (let m = Math.ceil(earliest / step) * step; m + minutes <= stop; m += step) {
            if (!Resched.firstConflict(occupied, m / 60, (m + minutes) / 60))
                return Resched.atHour(when, m / 60);
        }
        return null;
    }
    readonly property string _clashWith: root.visible && root.parsed.state === "ok" && root.parsed.timed && !root.due && !root.reminder
                                         ? root._clash(root.parsed.when, root._minutes) : ""
    readonly property var _free: root._clashWith.length > 0 ? root.nearestFree(root.parsed.when, root._minutes) : null
    // Whether a read date is already over at `now`: a time before now, or a
    // day before today. Said, never refused (A1-20).
    function isPast(p, at) {
        if (!p || p.state !== "ok") return false;
        const when = new Date(p.when);
        const now = new Date(at);
        if (p.timed) return when.getTime() < now.getTime();
        const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        const day = new Date(when.getFullYear(), when.getMonth(), when.getDate());
        return day.getTime() < today.getTime();
    }
    readonly property bool _past: root.isPast(root.parsed, new Date())
    function resultText() {
        if (root._stale) return I18n.t(root.reminder ? "today.reminderChanged" : "schedule.changed");
        if (root.reminder) {
            const p = root.parsed;
            if (p.state === "unknown") return I18n.t("editor.person.err.when");
            if (p.state === "clear") return I18n.t("schedule.clear.reminder");
            if (!p.timed) return I18n.t("schedule.hint.reminder");
            if (root._past) return I18n.t("editor.person.err.past");
            return I18n.fmtDate(p.when, "weekdayDay") + " · " + I18n.fmtTime(p.when);
        }
        if (root._overDay) return I18n.t("schedule.overDay");
        if (root.chainTarget && !root._ordered && root.parsed.state !== "unknown")
            return I18n.t("plan.chooseStart").arg(I18n.fmtMinutes(root._minutes));
        const out = root._resultBase();
        return root._past ? out + " · " + I18n.t("schedule.inPast") : out;
    }
    function _resultBase() {
        const p = root.parsed;
        if (p.state === "someday") return I18n.t("carry.someday");
        if (p.state === "empty") return root.due ? I18n.t("schedule.hint.due") : I18n.t("schedule.hint.when");
        if (p.state === "clear") return root.due ? I18n.t("schedule.clear.due") : I18n.t("schedule.clear.when");
        if (p.state === "unknown") return I18n.t("schedule.unknown");
        const day = I18n.fmtDate(p.when, "weekdayDay");
        if (root.due) {
            return I18n.t("schedule.due").arg(p.timed ? day + " · " + I18n.fmtTime(p.when) : day + ", " + I18n.t("schedule.noTime"));
        }
        if (!p.timed) return day + ", " + I18n.t("schedule.noTime");
        const end = new Date(p.when.getTime() + root._minutes * 60000);
        let out = day + " · " + I18n.fmtTime(p.when) + "–" + I18n.fmtTime(end)
            + " · " + I18n.fmtMinutes(root._minutes);
        if (root._clashWith.length > 0) out += " · " + I18n.t("schedule.clash").arg(root._clashWith);
        return out;
    }

    // Sets it, for every task; nothing is sent anywhere.
    function apply() {
        if (!root.checkTargets()) return false;
        if (root.chainTarget && !root._ordered) return false;
        const p = root.parsed;
        if (p.state === "someday") {
            AppController.carryTasks(root.taskIds, "someday");
            root.close();
            return true;
        }
        if (p.state !== "ok" && p.state !== "clear") return false;
        if (root._overDay) return false;
        if (!root.due && !root.reminder && p.timed) {
            const seen = root._clashWith;
            root.updateBusy();
            if (root._clashWith && seen !== root._clashWith) return false;
        }
        return root._save(p.when, p.timed, p.state === "clear");
    }
    function _save(when, timed, clear) {
        if (root.reminder) {
            if (!clear && (!timed || !Resched.valid(when) || when.getTime() <= Date.now())) {
                AppController.showToast(I18n.t(timed ? "editor.person.err.past" : "schedule.hint.reminder"));
                return false;
            }
            const ok = clear ? AppController.setTaskReminder(root.reminder.id, "")
                : root._stamp(root.reminder.remindAt) === root._stamp(when)
                  || AppController.addCapturedReminder(root.reminder, when);
            if (!ok) {
                root._stale = true;
                return false;
            }
        } else if (root.multiple) {
            if (!AppController.rescheduleTasks(root.taskIds, root.field, clear ? new Date() : when, timed === true, clear)) {
                root._stale = true;
                return false;
            }
            if (root.chainTarget) root.chainScheduled();
        } else if (clear) AppController.clearTaskDate(root.taskIds[0], root.field);
        else AppController.rescheduleTask(root.taskIds[0], root.field, when, timed === true);
        root.close();
        return true;
    }
    function applyDate(d, timed) {
        if (!Resched.valid(d) || !root.checkTargets()) return false;
        if (!root.multiple) return root._save(d, timed, false);
        // A date picker knows the starting instant, not the durations of
        // the selected tasks. Show the resulting plan before applying it.
        root._picked = {state: "ok", when: new Date(d), timed: timed === true};
        // The editable value round-trips through captureParse. The preview
        // below it follows the user's language and clock settings.
        input.text = timed ? Qt.formatDateTime(d, "yyyy-MM-dd HH:mm") : Qt.formatDate(d, "yyyy-MM-dd");
        root.focusInput();
        input.selectAll();
        return true;
    }
    function applyNearest() {
        const proposed = root._free;
        if (!proposed || !root.checkTargets()) return false;
        // The day can change while the suggestion is visible.
        root._revision++;
        if (!root._free || root._free.getTime() !== proposed.getTime()) return false;
        return root.applyDate(proposed, true);
    }

    background: PopupSurface {}

    contentItem: ColumnLayout {
        spacing: Theme.spSm
        Text {
            objectName: "schedule-heading"
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root._label
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwHeading
            wrapMode: Text.Wrap
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            visible: root.taskIds.length > 1 || (root.sequence.length === 1 && !!root.sequence[0].title)
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.chainTarget ? I18n.t("plan.chainTitle").arg(root.sequence[root.sequence.length - 1]?.key || root.chainTarget)
                : root.taskIds.length === 1 ? String(root.sequence[0]?.title || "")
                : I18n.count(root.taskIds.length, "schedule.nTasks")
                + (root.parsed.state !== "ok" ? "" : " · " + I18n.t(root.due ? "schedule.sameDue"
                    : root._ordered ? "schedule.inOrder" : "schedule.sameDay"))
            color: Theme.textDim
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            elide: Text.ElideRight
        }
        DesktopField {
            id: input
            objectName: "schedule-input"
            Layout.fillWidth: true
            color: Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsMd
            font.weight: Theme.fwBody
            selectByMouse: true
            // Clearly outlined, focused or not (R3-071); with the keyboard,
            // the focus ring as the sheet draws it (EYES-13).
            background: FieldFrame {
                color: "transparent"
                border.color: focused ? Theme.focusRing : Theme.borderStrong
            }
            placeholderText: root.reminder ? TaskDates.reminderText(root.reminder.remindAt, AppController.today)
                : I18n.t(root.due ? "schedule.exampleDue" : "schedule.exampleWhen")
            placeholderTextColor: Theme.textMuted
            Accessible.name: root._label
            onAccepted: if (!input.inputMethodComposing) root.apply()
            onTextEdited: root._picked = null
            Keys.onTabPressed: (event) => {
                if (input.inputMethodComposing) { event.accepted = false; return; }
                root.pickDate();
                event.accepted = true;
            }
            Keys.onDownPressed: (event) => { event.accepted = !input.inputMethodComposing && root.applyNearest(); }
        }
        Text {
            objectName: "schedule-result"
            Layout.fillWidth: true
            Accessible.role: root._stale || root._overDay ? Accessible.AlertMessage : Accessible.StaticText
            textFormat: Text.PlainText
            text: root.resultText()
            wrapMode: Text.Wrap
            maximumLineCount: 4
            elide: Text.ElideRight
            // Bold: an overlap in the "now" orange, a date it did not read in
            // red; quiet keeps them in text and grey (R3-069).
            color: root._stale || root._overDay || root.parsed.state === "unknown" ? (Style.urgency ? Theme.danger : Theme.textMuted)
                 : root.parsed.state === "empty" ? Theme.textMuted
                 : root._clashWith.length > 0 || root._past ? (Style.urgency ? Theme.warning : Theme.text) : Theme.text
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        Text {
            objectName: "schedule-chain-moves"
            Layout.fillWidth: true
            visible: root.moveCount > 0 && !root._overDay && !root._stale
            textFormat: Text.PlainText
            text: I18n.count(root.moveCount, "plan.moves")
            wrapMode: Text.Wrap
            color: Theme.warning
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
        }
        ListView {
            id: preview
            objectName: "schedule-sequence"
            Layout.fillWidth: true
            visible: (root._ordered || !!root.chainTarget) && !root._overDay && !root._stale
            Layout.preferredHeight: Math.min(count, 4) * Theme.px(26)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: visible ? root.sequence : []
            ScrollBar.vertical: ThinScrollBar { cue: true }
            delegate: Text {
                required property var modelData
                width: preview.width - Theme.spSm
                height: Theme.px(26)
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                required property int index
                readonly property string at: root._ordered
                    ? I18n.fmtTime(new Date(root.parsed.when.getTime() + modelData.offset * 60000)) : String(index + 1)
                readonly property string lengthLabel: I18n.fmtMinutes(modelData.minutes)
                readonly property string previous: root.moves(modelData)
                    ? I18n.t("plan.previous").arg(TaskDates.rowText(modelData.scheduledAt,
                        modelData.scheduledHasTime, AppController.today, true)) : ""
                readonly property bool late: {
                    if (!root._ordered || !Resched.valid(modelData.dueAt)) return false;
                    const limit = modelData.dueHasTime ? modelData.dueAt : Resched.addDays(Resched.dayOf(modelData.dueAt), 1);
                    return root.parsed.when.getTime() + (modelData.offset + modelData.minutes) * 60000 > limit.getTime();
                }
                text: !root.chainTarget ? at + " · " + (modelData.title || modelData.id)
                    : [at, late ? I18n.t("plan.late") : "",
                        modelData.defaultDuration ? I18n.t("plan.defaultBlock").arg(lengthLabel) : lengthLabel,
                        modelData.key || modelData.id, previous, modelData.title].filter(Boolean).join(" · ")
                elide: Text.ElideRight
                color: root.chainTarget && (late || previous) ? Theme.warning : Theme.text
                HoverHandler { id: sequenceHover }
                ToolTip.visible: sequenceHover.hovered && truncated
                ToolTip.text: text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.features: Theme.tabularNums
            }
        }
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spSm
            PillButton {
                objectName: "schedule-calendar"
                small: true
                text: I18n.t("sidebar.calendar")
                keyHint: "Tab"
                onClicked: root.pickDate()
            }
            PillButton {
                objectName: "schedule-free"
                small: true
                visible: !!root._free
                keyHint: "↓"
                text: root._free ? I18n.t("schedule.nearest").arg(I18n.fmtTime(root._free)) : ""
                onClicked: root.applyNearest()
            }
            PillButton {
                objectName: "schedule-remove-time"
                visible: !!root.reminder && Resched.valid(root.reminder.remindAt) && root.parsed.state === "empty"
                enabled: !root._stale
                small: true
                text: I18n.t("schedule.reminder.removeTime")
                onClicked: if (root.checkTargets()) root._save(null, false, true)
            }
            PillButton {
                objectName: "schedule-confirm"
                enabled: !root._overDay && !root._stale && (!root.chainTarget || root._ordered)
                    && (!root.reminder || root.parsed.state === "clear" || (!!root.parsed.timed && !root._past))
                small: true
                visible: root.parsed.state !== "empty" && root.parsed.state !== "unknown"
                primary: root._clashWith === ""
                keyHint: "Enter"
                text: root._clashWith ? I18n.t("calendar.conflict.apply") : I18n.t("common.save")
                onClicked: root.apply()
            }
        }
    }
}
