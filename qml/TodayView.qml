pragma ComponentBehavior: Bound
import QtQuick
import "DayPlanRows.js" as DayPlanRows
import "DesktopKeys.js" as DesktopKeys
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "Reschedule.js" as Resched
import "PlainText.js" as PlainText
import "TaskDates.js" as TaskDates

// On a wide desk the task list and appointments have independent scroll
// positions. On small screens or in the one-column workspace they share the
// chronological list. Both projections use the same rows and commands.
FocusScope {
    id: root
    objectName: "today-view"

    signal eventClicked(string id, var occurrence)
    signal eventEditRequested(var event, string initialField)
    signal createRequested(real startHour, real endHour, var day)
    signal taskClicked(string id)
    // "N tasks without a date": Tasks · List with that condition.
    signal undatedRequested()
    // "N overdue" under Deadlines: Tasks · List with overdue deadlines (APP-287).
    signal overdueRequested()
    // "ещё N" under the deadlines: Tasks · List with the deadlines it holds.
    signal deadlinesRequested(string query)
    signal recapRequested()
    signal retroRequested()
    signal devToolsRequested()
    signal standupRequested()
    signal endOfDayRequested()
    signal dailyNoteRequested()
    signal taskNoteRequested(string id, string profile)
    signal calendarRequested()
    signal inboxRequested()
    signal inboxEntryRequested(var entry)
    signal focusInlineAddRequested()
    // The first-run screen (APP-271): a task made from its line, and where
    // tasks from elsewhere come in.
    signal firstTaskCreated(string id)
    signal taskBoardRequested(string taskId)
    signal firstKeysRequested()
    signal firstCaptureRequested(string raw, var rejected)
    signal connectRequested()
    signal importRequested()
    signal exampleRequested()
    signal leaveExampleRequested()
    // "Кому написать" in full, on this person (DG-002).
    signal peopleRequested(string id)
    // The person menu's "Изменить вопрос…" (R2-063).
    signal personEditRequested(string id)
    // "+ Добавить человека" under the list: a new person to write to.
    signal personAddRequested()
    signal openCustomizerRequested()
    signal openSettingsRequested()

    readonly property bool _oneCol: root.stacked || Workspace.todayLayout === "single"
    readonly property bool _reversed: !root._oneCol && Workspace.todayLayout === "splitReversed"
    readonly property bool _anySideWidget: Workspace.todayWidgetVisible("inProgress")
        || Workspace.todayWidgetVisible("deadlines")
        || Workspace.todayWidgetVisible("people")
        || Workspace.todayWidgetVisible("undated")
        || Workspace.todayWidgetVisible("scratchpad")
        || Workspace.todayWidgetVisible("waits")
        || Workspace.todayWidgetVisible("pulse")
    readonly property bool _allHidden: !Workspace.todayShowTimeline && !root._anySideWidget

    // Every profile's tasks (A1-17, a setting): another profile's rows are
    // labelled with its name and colour and read-only here; Enter opens one
    // in its own profile.
    property bool allProfiles: Theme.todayAllProfiles
    signal otherProfileTaskClicked(string id, string profileId)
    // A task key pressed on another profile's row: it says where it lives.
    signal otherProfileKeys(string id, string profileName)
    function _isOther(t) { return !!(t && t.profileId && String(t.profileId).length > 0); }
    function dependencies(t) {
        return t?.id && !root._isOther(t) && !t.reminder && root.dayData.owner === AppController.activeProfileId
            ? Planning.summary(t.id) : ({});
    }
    function _openTask(t) {
        if (!t || !t.id) return;
        if (root._isOther(t)) root.otherProfileTaskClicked(t.id, t.profileId);
        else root.taskClicked(t.id);
    }
    function focusView() {
        const entry = firstRunHero.item as FirstRunHero;
        if (root.firstRun && entry) entry.focusInput();
        else root.forceActiveFocus();
    }
    // Main hands the keyboard to a view through takeFocus(): on the first
    // run that is the input, which looked focused and was not (PERSONA-2).
    function takeFocus() { root.focusView(); }

    CalendarCoverage {
        id: coverage
        active: root.activeView
        fromDay: root.day
        lastDay: root.day
    }
    readonly property date day: AppController.selectedDate
    readonly property bool isToday: root._sameDay(root.day, AppController.today)
    function _sameDay(a: date, b: date): bool {
        return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }

    // A small window (X-Oth-Small, DG-008): the side goes under the day, its
    // blocks side by side when they fit. The whole sheet scrolls as one.
    readonly property bool stacked: Theme.compactAt(Window.width)
    readonly property bool shortWindow: root.height > 0 && root.height < Theme.px(625)
    // Very narrow beside-IDE window (~420–560px): fold stacked side sections
    // into 1 clean vertical column instead of 3 clipped columns.
    readonly property bool veryNarrow: root.stacked && root.width < Theme.px(560)
    // The quiet drawing of the day and of the side (DG-012, DG-013).
    readonly property bool plain: Style.plainRows || root.stacked
    readonly property bool cards: Style.sideCards && !root.stacked

    // A custom one-column or quiet layout keeps its combined timeline.
    // The edit overlay describes that same timeline as a single widget.
    readonly property bool workday: root.cards && !root._oneCol && root.width >= Theme.px(860)
        && root.isToday && !root.firstRun && !Workspace.editMode && root._anySideWidget
        && Workspace.todayShowTimeline && (!root.dayEmpty || root.inProgress.length > 0)
    readonly property bool emptyPlan: root.cards && !root._oneCol && root.isToday && root.dayEmpty
        && !root.inProgress.length && !root.firstRun && !Workspace.editMode && Workspace.todayShowTimeline

    property bool activeView: true

    // Rebuilt when tasks, meetings or people change; the minute ticks too.
    // Paused while hidden so background model ticks cost nothing off-screen.
    property int _rev: 0
    property bool _dirtyWhileInactive: false
    function _bumpRev() {
        if (root.activeView) root._rev++;
        else root._dirtyWhileInactive = true;
    }
    onActiveViewChanged: {
        if (!root.activeView && firstPlanPopup.visible) firstPlanPopup.close();
        if (root.activeView && root._dirtyWhileInactive) {
            root._dirtyWhileInactive = false;
            root._rev++;
        }
    }
    // The initial snapshot already reads day and allProfiles. Their first
    // binding evaluation must not synchronously invalidate firstRun while
    // it is reading that same snapshot.
    property bool _ready: false
    Component.onCompleted: root._ready = true
    onDayChanged: if (root._ready) root._bumpRev()
    onAllProfilesChanged: if (root._ready) root._bumpRev()
    // A single pull may touch hundreds of cards. Rebuild once after the
    // batch, and update inactive pages only when they are shown again.
    function requestRefresh() {
        if (root.activeView) Qt.callLater(root._bumpRev);
        else root._dirtyWhileInactive = true;
    }
    Connections {
        target: AppController.tasks
        function onRowsMoved() { root.requestRefresh(); }
        function onLayoutChanged() { root.requestRefresh(); }
        function onDataChanged() { root.requestRefresh(); }
        function onRowsInserted() { root.requestRefresh(); }
        function onRowsRemoved() { root.requestRefresh(); }
        function onModelReset() { root.requestRefresh(); }
    }
    Connections {
        target: AppController.events
        function onDataChanged() { root.requestRefresh(); }
        function onRowsInserted() { root.requestRefresh(); }
        function onRowsRemoved() { root.requestRefresh(); }
        function onModelReset() { root.requestRefresh(); }
    }
    Connections {
        target: AppController.people
        function onDataChanged() { root.requestRefresh(); }
        function onRowsInserted() { root.requestRefresh(); }
        function onRowsRemoved() { root.requestRefresh(); }
        function onModelReset() { root.requestRefresh(); }
    }
    Connections {
        target: AppController
        function onTodayChanged() { root.requestRefresh(); Qt.callLater(root.updateDailyPreview); }
        function onCalendarTimeZoneChanged() { root.requestRefresh(); }
        function onProfilesChanged() { if (root.allProfiles) root.requestRefresh(); }
        function onActiveProfileChanged() {
            reminderPicker.close();
            if (firstPlanPopup.visible) firstPlanPopup.close();
            root.clearCursor();
            root.dailyExcerpt = "";
            root.planEditing = false;
            Qt.callLater(root.updateDailyPreview);
            root._bumpRev();
        }
        function onFocusedGitChanged() { root.requestRefresh(); }
        function onTimerStateChanged() { root.requestRefresh(); }
        function onStatusesChanged() { root.requestRefresh(); }
        function onAppActiveChanged() { if (AppController.appActive) root.requestRefresh(); }
        function onAppSettingsJsonChanged() {
            if (AppController.deadlineHorizon() !== root.dlHorizon) root.requestRefresh();
        }
    }
    Timer {
        interval: 60000; repeat: true
        running: root.visible && root.activeView && AppController.appActive
        onTriggered: root.requestRefresh()
    }

    property var _cachedDayData: AppController.todayData(root.day, root.allProfiles)
    on_RevChanged: root._cachedDayData = AppController.todayData(root.day, root.allProfiles)
    readonly property var dayData: root._cachedDayData
    // Until the first task (APP-271): the input line and a menu for tasks
    // that live elsewhere. Closed
    // before a task was made, it is here again on the next start.
    // With "Today shows: all profiles" another profile's day is still a day:
    // the first-run page hid it while this profile was empty (A1-17).
    readonly property bool firstRun: !AppController.welcomeSeen && AppController.activeProfileId !== "tabless-example"
                                     && root.dayEmpty && !root.inProgress.length
                                     && !(root.dayData.deadlines || []).length && !(root.dayData.overdue || []).length
                                     && root._rev >= 0 && AppController.tasks.rowCount() === 0
    readonly property real nowHour: {
        const n = root._rev >= 0 ? new Date() : new Date();
        return n.getHours() + n.getMinutes() / 60;
    }

    // ── text ──
    // One line of facts, only the parts that are not zero (DG-010).
    function _facts() {
        const f = root.dayData.facts || {};
        const parts = [];
        // Meetings with others (A2-33, A3-20): focus time is not one, and an
        // all-day block (a conference, an on-call duty) has its own row.
        const meetings = (root.dayData.blocks || []).filter(b => b.kind === "meeting" && b.eventType !== "focus").length;
        const focusBlocks = (root.dayData.blocks || []).filter(b => b.kind === "meeting" && b.eventType === "focus").length;
        // While one is going on, that is the day's first fact (dogfood
        // 2026-10-30), in place of how many there are.
        const on = (root.dayData.blocks || []).some(b => b.kind === "meeting" && b.eventType !== "focus" && b.ongoing);
        if (on) parts.push(I18n.t("today.meetingOn"));
        else if (meetings > 0) parts.push(I18n.count(meetings, "today.n.meetings"));
        if (focusBlocks > 0) parts.push(I18n.count(focusBlocks, "today.n.focus"));
        if ((root.dayData.allDay || []).length > 0) parts.push(I18n.count(root.dayData.allDay.length, "today.n.allDay"));
        if (root.unfinished.length > 0) parts.push(I18n.count(root.unfinished.length, "today.n.unfinished"));
        if (f.planned > 0) parts.push(I18n.count(f.planned, "today.n.planned"));
        // "Due today" only on today (A2-23): browsing another day it is that
        // day's deadlines, said as tomorrow's or as that day's.
        if (f.dueToday > 0) {
            const off = root._daysFromToday(root.day);
            parts.push(I18n.count(f.dueToday, off === 0 ? (root.plain || !Style.fills ? "today.n.dueShort" : "today.n.due")
                                              : off === 1 ? "today.n.dueTomorrow" : "today.n.dueThatDay"));
        }
        // Reminders to self are on the day too: "Nothing planned" over a
        // reminder at 01:09 said the list was empty (dogfood 2026-10-22).
        const reminders = (root.dayData.reminders || []).length;
        if (reminders > 0) parts.push(I18n.count(reminders, "today.n.reminders"));
        // A plan emptied by Done keeps what was done (A2-24).
        if (root.isToday && parts.length === 0) {
            const closed = (AppController.endOfDaySummary().closed || []).length;
            if (closed > 0) parts.push(I18n.count(closed, "today.n.closed"));
        }
        return parts.join(" · ");
    }
    // Whole days from the real today to `d` (negative before it).
    function _daysFromToday(d) {
        const t = AppController.today;
        const a = Date.UTC(d.getFullYear(), d.getMonth(), d.getDate());
        const b = Date.UTC(t.getFullYear(), t.getMonth(), t.getDate());
        return Math.round((a - b) / 86400000);
    }
    // A deadline's words on the side (A2-23, A5-18): relative to the real
    // today, whichever day is shown; a date beyond tomorrow, "overdue" past.
    function _dueWord(due) {
        const dd = new Date(due);
        const off = root._daysFromToday(dd);
        if (off === 0) return I18n.t("quick.day.today");
        if (off === 1) return I18n.t("quick.day.tomorrow");
        if (off < 0) return I18n.t("today.dueWasOn").arg(I18n.fmtDate(dd, "dayMonth"));
        return I18n.fmtDate(dd, "weekdayDay");
    }
    function _duePassed(t) {
        if (!t || !t.due) return false;
        const day = new Date(t.due);
        const offset = root._daysFromToday(day);
        return offset < 0 || (offset === 0 && !!t.dueHasTime
            && day.getHours() * 60 + day.getMinutes() < Math.round(root.nowHour * 60));
    }
    function _hm(h) {
        const hh = Math.floor(h + 1e-6), mm = Math.round((h - hh) * 60);
        return Theme.fmtHour(hh + mm / 60);
    }
    function _len(a, b) { return I18n.fmtMinutes(Math.round((b - a) * 60)); }
    // How long a row lasts: the whole meeting for one across midnight, not
    // the part of it on this day (A3-3, A6-3).
    function _rowLen(b) {
        if ((b.toNextDay || b.fromPrevDay) && b.totalMinutes > 0) return I18n.fmtMinutes(b.totalMinutes);
        return root._len(b.start || 0, b.end || 0);
    }
    // A meeting's type in the words of its editor (A2-33, A3-20): "Синк",
    // "Фокус-время"; a meeting with no type is a meeting.
    function _typeName(b, lower) {
        const ty = String(b.eventType || "");
        const s = ty.length > 0 && ty !== "none" ? I18n.t("event.type." + ty) : I18n.t("event.kind.meeting");
        return lower && s.length > 0 ? s.charAt(0).toLowerCase() + s.slice(1) : s;
    }
    // The type, unless the title already is that word ("Sync · sync").
    function _typeWord(b, lower) {
        const s = root._typeName(b, lower);
        return s.toLowerCase() === String(b.title || "").trim().toLowerCase() ? "" : s;
    }
    // The caption under a row of the day.
    function _sub(kind: string, b: var): string {
        const parts = [];
        // A reminder to self says it is one, and nothing else of a task's.
        if (b.reminder) {
            parts.push(I18n.t("today.reminder"));
            if (b.profileName) parts.push(b.profileName);
            return parts.join(" · ");
        }
        const meeting = kind !== "task";
        const depends = !meeting ? root.dependencies(b) : ({});
        if (b.unfinished)
            return [I18n.t("today.unfinishedFrom").arg(I18n.fmtDate(new Date(b.scheduledAt), "dayMonth")),
                    b.profileName, b.key || b.id, Planning.needs(depends)].filter(Boolean).join(" · ");
        if (depends.waits) parts.push(Planning.needs(depends));
        // An all-day block over several days says which days (A6-17); one
        // with no type is not called a meeting (an on-call duty is not one).
        const typed = String(b.eventType || "").length > 0 && b.eventType !== "none";
        if (kind === "allday" && b.dayCount > 1) {
            if (typed && root._typeWord(b, root.plain)) parts.push(root._typeWord(b, root.plain));
            parts.push(I18n.fmtDate(new Date(b.firstDay), "dayMonth") + "–" + I18n.fmtDate(new Date(b.lastDay), "dayMonth"));
            parts.push(I18n.t("today.dayOfSpan").arg(b.dayNo).arg(b.dayCount));
        } else if (kind === "allday" && !typed) {
            // the title says it
        } else if (root.plain) {
            // "встреча · 30 мин · Zoom", "APP-105 · 1 ч"
            // A meeting titled as its type says neither its type twice
            // nor its storage id (F3-EYES-1).
            if (meeting) { if (root._typeWord(b, true)) parts.push(root._typeWord(b, true)); }
            else parts.push(b.key || b.id);
            if (kind !== "allday" && !b.dayOnly && !root._onUntil(b)) parts.push(root._rowLen(b));
            if (!meeting && b.waiting) parts.push(I18n.t("today.waitingOn").arg(b.waiting));
        } else {
            if (meeting) { if (root._typeWord(b, false)) parts.push(root._typeWord(b, false)); }
            else {
                parts.push(b.key || b.id);
                const t = root._isOther(b) ? null : AppController.taskById(b.id);
                if (t && t.id) {
                    const ck = AppController.taskChecklist(b.id);
                    if (ck && ck.length > 0) {
                        const done = ck.filter(x => !!x.done).length;
                        parts.push(done + "/" + ck.length);
                    }
                    if (t.prNumber > 0) parts.push("PR #" + t.prNumber);
                    if (t.priority === "P0" || t.priority === "P1") parts.push(t.priority);
                }
            }
        }
        // My answer, when it is not yes: "под вопросом", "без ответа".
        if (meeting && (b.response === "tentative" || b.response === "needsAction" || b.response === "declined"))
            parts.push(I18n.t("event.response." + b.response));
        // A meeting going on says when it ends: "Синк · до 13:00".
        if (root._onUntil(b) || (root.workday && kind === "meeting" && !b.toNextDay && !b.fromPrevDay)) parts.push(I18n.t("today.untilNext").arg(root._hm(b.end)));
        // A repeating task is marked as one (A2-25).
        if (kind === "task" && !root._isOther(b)) {
            const rec = String(AppController.taskById(b.id).recurrence || "");
            if (rec.length > 0) parts.push("↻ " + TaskDates.repeatText(rec));
        }
        // A focus block is "with yourself"; its people field is a note.
        if (meeting && b.attendees && b.eventType !== "focus") parts.push(b.attendees);
        if (b.profileName) parts.push(b.profileName);
        // Kept in another zone (A6-4): its own hour there, read-only.
        if (b.srcTz) parts.push(root._hm(b.srcStart) + " " + String(b.srcTz).split("/").pop().replace(/_/g, " "));
        // Where a meeting across midnight really ends (A3-3, A6-3).
        if (b.toNextDay) parts.push(I18n.t("today.untilNextDay").arg(root._hm(b.realEnd)));
        if (b.fromPrevDay) parts.push(I18n.t("today.untilNext").arg(root._hm(b.end)));
        if (b.conflict) parts.push(root.workday || root.stacked ? I18n.t("today.overlapShort")
            : I18n.t("today.overlaps").arg(DayPlanRows.overlapTitles(b, root.dayData.blocks).join(", ")));
        return parts.join(" · ");
    }

    // A meeting going on (dogfood 2026-10-30) whose end is on this day: the
    // midnight ones already say theirs.
    function _onUntil(b) { return !!b.ongoing && !b.toNextDay && !b.fromPrevDay; }
    // "идёт · ещё 43 мин", and how much of it is gone, 0..1.
    function _onLeft(b) {
        const end = b.toNextDay ? 24 + (b.realEnd || 0) : (b.end || 0);
        return I18n.t("today.ongoingLeft").arg(I18n.fmtMinutes(Math.max(1, Math.round((end - root.nowHour) * 60))));
    }
    function _onDone(b) {
        const s = b.fromPrevDay ? (b.realStart || 0) - 24 : (b.start || 0);
        const e = b.toNextDay ? 24 + (b.realEnd || 0) : (b.end || 0);
        return e > s ? Math.max(0, Math.min(1, (root.nowHour - s) / (e - s))) : 0;
    }
    // While a meeting is going on there is no separate now-line: the card
    // is "now" (dogfood 2026-10-30).
    readonly property bool meetingOn: root.isToday && (root.dayData.blocks || []).some(b => b.ongoing)

    // The day as rows: all-day above, then by time with the free windows,
    // "now" and the end of the working day put in their places.
    readonly property var unfinished: root.isToday ? (root.dayData.unfinished || []) : []
    property bool showAllUnfinished: false
    function planToday(b) {
        if (!b || !b.unfinished || root._isOther(b)) return;
        // Don't assume yesterday's hour is still available.
        AppController.rescheduleTask(b.id, "scheduled", AppController.today, false);
    }
    readonly property var rows: {
        const d = root.dayData;
        const out = [];
        if (!d.blocks) return out;
        for (const b of d.allDay || []) out.push({ kind: "allday", start: -1, block: b });
        for (const b of root.showAllUnfinished ? root.unfinished : root.unfinished.slice(0, 3))
            out.push({ kind: "task", start: -0.75, block: b });
        // Planned for the day with no time, under the all-day row (IDIOT-CAL-10).
        for (const b of d.dayOnly || []) out.push({ kind: "task", start: -0.5, block: b });
        for (const b of d.blocks) out.push({ kind: b.kind, start: b.start, block: b });
        // Reminders to self (dogfood 2026-10-22): at their time; the ones with
        // none, or left from an earlier day, under "someday" at the bottom,
        // the first of them with a rule above it.
        let firstSomeday = true;
        for (const b of d.reminders || []) {
            if (!b.someday) { out.push({ kind: "task", start: b.start, block: b }); continue; }
            out.push({ kind: "task", start: 1000, block: firstSomeday ? Object.assign({ somedayFirst: true }, b) : b });
            firstSomeday = false;
        }
        DayPlanRows.addGaps(out, d.free, root.isToday, root.nowHour);
        if (root.isToday && !root.meetingOn && root.nowHour >= d.fromHour && root.nowHour <= Math.max(d.toHour, d.workEnd))
            out.push({ kind: "now", start: root.nowHour });
        // A lone end-of-work marker after hours creates a phantom schedule.
        if (d.workday && (!root.emptyPlan || out.length)) out.push({ kind: "end", start: d.workEnd });
        const order = { allday: 0, meeting: 1, task: 1, now: 2, free: 3, end: 4 };
        out.sort((a, b) => a.start - b.start || order[a.kind] - order[b.kind]);
        return out;
    }
    readonly property bool dayEmpty: !root.dayData.blocks || (root.dayData.blocks.length === 0 && (root.dayData.allDay || []).length === 0
                                                               && root.unfinished.length === 0 && (root.dayData.dayOnly || []).length === 0
                                                               && (root.dayData.reminders || []).length === 0)

    // Keep an explicit timer and an unambiguous checkout ahead of recency.
    // A personal note never becomes a task or changes the day's counts.
    readonly property var inProgress: root.dayData.inProgress || []
    readonly property int _defaultLead: Number(root.dayData.leadIndex ?? (root.inProgress.length ? 0 : -1))
    readonly property var resumePoint: {
        if (!root.isToday || !root.activeView || root.firstRun || Workspace.editMode || !Workspace.todayWidgetVisible("inProgress")
                || root.dayData.owner !== AppController.activeProfileId || WorkContext.revision < 0
                || AppController.mrRevision < 0 || AppController.mrThreadsRevision < 0) return null;
        const active = root.inProgress[root._defaultLead];
        if (active && active.isTiming && root._isOther(active)) return null;
        return WorkContext.preferred(active && active.isTiming ? active.id : "");
    }
    readonly property bool taskResume: !!root.resumePoint && ["task", "review"].includes(root.resumePoint.ref.kind)
    readonly property string resumeTaskId: root.taskResume
        ? WorkContext.originFor(root.resumePoint)?.id || root.resumePoint.ref.id : ""
    readonly property var resumeChanges: root.taskResume && WorkContext.revision >= 0
        ? WorkContext.taskChanges(root.resumeTaskId) : []
    readonly property int _leadIdx: {
        if (root.taskResume) {
            const index = root.inProgress.findIndex(t => !root._isOther(t) && t.id === root.resumeTaskId);
            if (index >= 0) return index;
        }
        return root._defaultLead;
    }
    readonly property bool sameResume: root.taskResume && root.showLead && !!root.lead && !root._isOther(root.lead)
        && root.resumeTaskId === root.lead.id
    readonly property bool separateResume: !!root.resumePoint && !root.sameResume
    readonly property var lead: root._leadIdx >= 0 ? root.inProgress[root._leadIdx] : null
    readonly property var otherInProgress: root.inProgress.filter((t, i) => i !== root._leadIdx)
    // Keep an active timer / checked-out task and any work that isn't
    // already visible. A closed or customised timeline is a different case.
    readonly property var _onTimeline: {
        const ids = new Set();
        if (Workspace.todayShowTimeline)
            for (const row of root.rows)
                if (row.kind === "task" && !row.block.reminder && (root.workday || (!row.block.dayOnly && !row.block.unfinished)))
                    ids.add(root._rowKey(row));
        return ids;
    }
    function _showProgressTask(t) {
        return !!t && (root._isOther(t) || t.isTiming || t.repo || !root._onTimeline.has(root._rowKey({kind: "task", block:t})));
    }
    // On a narrow desk let the current task precede the merged agenda. A
    // scheduled task stays at its hour, with one stop in keyboard navigation.
    readonly property bool compactLead: root.stacked && Style.sideCards && root.isToday && !root.firstRun
        && !Workspace.editMode && Workspace.todayWidgetVisible("inProgress") && !!root.lead
        && (!Workspace.todayShowTimeline || !root.rows.some(r => root._inPlan(r)
            && root._rowKey(r) === root._rowKey({kind: "task", block: root.lead})))
    readonly property bool showLead: root.compactLead || (root.cards && !!root.lead && (root.workday || root._showProgressTask(root.lead)))
    readonly property bool leadInPlan: root.compactLead || (root.workday && root.showLead && Workspace.todayWidgetVisible("inProgress"))
    function _isLead(t) {
        return root.leadInPlan && t.id === root.lead.id && String(t.profileId || "") === String(root.lead.profileId || "");
    }
    readonly property var leadPlan: root.leadInPlan
        ? root.rows.find(row => root._inPlan(row) && root._isLead(row.block) && !row.block.unfinished) || null : null
    readonly property var _ipLines: (root.showLead ? root.otherInProgress : root.inProgress).filter(t => root._showProgressTask(t))

    readonly property var leadDeadline: root.leadInPlan ? (root.dayData.deadlines || []).find(root._isLead) || null : null

    function _inPlan(row) {
        return row.kind === "task" && !row.block.reminder;
    }
    readonly property var planRows: root.workday ? root.rows.filter(row => root._inPlan(row) && (!root._isLead(row.block) || row.block.unfinished)) : []
    readonly property var agendaRows: root.workday ? root.rows.filter(row => !root._inPlan(row)) : root.rows
    // The existing inbox owns deduplication, profile, account and revision
    // checks. This is a shortcut to two unread events, never another queue.
    property var inboxEvents: root.workday && root.activeView ? AppController.inboxItems : []
    readonly property var dayInbox: {
        const list = [];
        if (!root.workday || !root.activeView || Style.todayExtras === "hidden") return list;
        for (const entry of root.inboxEvents) {
            if (entry.profile !== AppController.activeProfileId || entry.closed || entry.later || entry.read || !entry.taskId) continue;
            if (!["ci", "review", "thread", "comments"].includes(entry.kind)) continue;
            list.push(entry);
            if (list.length === 2) break;
        }
        return list;
    }
    function openDayEntry(entry) {
        if (!entry || entry.profile !== AppController.activeProfileId) return;
        const live = AppController.inboxAction(entry.id, entry.revision, "open");
        if (live.id) root.inboxEntryRequested(live);
        else root.inboxRequested();
    }
    function _showInWork(item) {
        if ((!root.workday && !root.stacked) || !item) return;
        const viewport = root.stacked ? dayViewport : sideFlick;
        const top = item.mapToItem(viewport.contentItem, 0, 0).y;
        const bottom = top + Math.min(item.height, viewport.height);
        if (top < viewport.contentY) viewport.contentY = Math.max(0, top);
        else if (bottom > viewport.contentY + viewport.height)
            viewport.contentY = Math.max(0, bottom - viewport.height);
    }

    // The title action is the only affordance until a draft is opened.
    // On compact layouts the editor stays beside its chronological list.
    property bool planEditing: false
    function focusPlanInput() {
        const list = root.workday ? planList : dayList;
        if (!list.footerItem) return;
        root.planEditing = true;
        root.focusInlineAddRequested();
        Qt.callLater(root.revealPlanInput);
    }
    function revealPlanInput() {
        const list = root.workday ? planList : dayList;
        if (!list.footerItem) return;
        list.forceLayout();
        list.positionViewAtEnd();
        root._showInWork(list.footerItem);
    }

    function toggleTimer(t) {
        if (t && !root._isOther(t)) TaskTimer.request(root.Window.window, t.id, true);
    }
    readonly property int _ipCap: root.leadInPlan ? 0 : 5
    property bool _ipAll: false
    readonly property int _dlCap: 8
    // Two tabs on the deadlines (dogfood 2026-10-19): "Срок сегодня" — the
    // shown day's (H2-Today-Calm) — and "Ближайшие": that day and the
    // horizon's days after it, by day (Q-List's day groups). The tab and
    // the horizon live in settings.calendar, as Settings → Calendar sets them.
    readonly property string dlTab: Theme.deadlinesTab
    readonly property int dlHorizon: root.dayData.deadlineHorizon || 7
    readonly property var deadlines: (root.dayData.deadlines || []).filter(t => !root._isLead(t) && (root.dlTab === "upcoming" || (t.dayOffset || 0) === 0))
    // What the section draws: in "Ближайшие" a day's heading and then its
    // tasks; at most _dlCap tasks, the rest behind "ещё N" in Tasks · List.
    readonly property var dlRows: {
        const out = [];
        const list = root.dayData.deadlines || [];
        const upcoming = root.dlTab === "upcoming";
        let n = 0;
        for (const d of root.dayData.deadlineDays || []) {
            if (n >= root._dlCap) break;
            if (d.count <= 0 || d.first >= list.length) continue;
            if (!upcoming && (list[d.first].dayOffset || 0) !== 0) continue;
            let heading = upcoming;
            for (let i = d.first; i < d.first + d.count && i < list.length && n < root._dlCap; i++) {
                if (root._isLead(list[i])) continue;
                if (heading) out.push({ kind: "day", key: "day:" + d.kind + ":" + d.offset, day: d });
                heading = false;
                out.push({ kind: "task", key: "task:" + list[i].id + ":" + (list[i].profileId || ""), task: list[i] });
                ++n;
            }
        }
        return out;
    }
    readonly property int dlHidden: Math.max(0, root.deadlines.length - root.dlRows.filter(r => r.kind === "task").length)
    // A day's heading, as Q-List draws one: "Завтра  пт, 23 окт",
    // "Пятница  23 окт", "2 нояб  пн".
    function dueDayTitle(d) {
        const day = new Date(d.date);
        if (d.kind === "today") return I18n.t("common.today");
        if (d.kind === "tomorrow") return I18n.t("common.tomorrow");
        if (d.kind === "weekday") {
            const w = I18n.locale.standaloneDayName(day.getDay(), Locale.LongFormat);
            return w.length > 0 ? w.charAt(0).toUpperCase() + w.slice(1) : w;
        }
        return I18n.fmtDate(day, "dayMonth");
    }
    function dueDaySub(d) {
        const day = new Date(d.date);
        if (d.kind === "today" || d.kind === "tomorrow") return I18n.fmtDate(day, "weekdayDay");
        if (d.kind === "weekday") return I18n.fmtDate(day, "dayMonth");
        return I18n.dayName(day.getDay());
    }
    // The horizon's name: "до завтра", "7 дней".
    function horizonLabel(n) {
        return n <= 1 ? I18n.t("today.horizon.tomorrow") : I18n.count(n, "today.horizon.days");
    }
    // The tab and the horizon are kept with the other calendar settings.
    function _setCalendar(key, value) {
        let s = {};
        try { s = JSON.parse(AppController.appSettingsJson || "{}") || {}; } catch (e) { s = {}; }
        const c = Object.assign({}, s.calendar || {});
        c[key] = value;
        s.calendar = c;
        AppController.appSettingsJson = JSON.stringify(s);
    }
    function setDeadlinesTab(tab) { root._setCalendar("deadlinesTab", tab === "today" ? "today" : "upcoming"); }
    function setDeadlineHorizon(n) {
        root._setCalendar("deadlineHorizon", Number(n));
        root.setDeadlinesTab("upcoming");
    }
    // "ещё N": Tasks · List with exactly what the tab counts — the shown day
    // ("Срок сегодня") or that day through the horizon's last ("Ближайшие").
    // Overdue ones are not in it: the section already shows them on top.
    function deadlinesQuery() {
        const d = root.day;
        const iso = (x) => x.getFullYear() + "-" + (x.getMonth() < 9 ? "0" : "") + (x.getMonth() + 1) + "-" + (x.getDate() < 10 ? "0" : "") + x.getDate();
        if (root.dlTab !== "upcoming") return "is:open due:" + iso(d);
        const last = new Date(d.getFullYear(), d.getMonth(), d.getDate() + root.dlHorizon);
        return "is:open due:>=" + iso(d) + " due:<=" + iso(last);
    }

    readonly property var people: Style.todayExtras === "hidden" ? [] : (root.dayData.people || [])
    // The widest word the time gutter holds, in the gutter's font.
    readonly property int timeLabelW: Math.ceil(Math.max(noTimeTM.advanceWidth, allDayTM.advanceWidth, fromPrevTM.advanceWidth)) + 1
    TextMetrics { id: noTimeTM; text: I18n.t("today.noTime"); font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
    TextMetrics { id: allDayTM; text: I18n.t("today.allDay"); font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }
    TextMetrics { id: fromPrevTM; text: I18n.t("today.fromPrev"); font.family: Theme.fontUi; font.pixelSize: Theme.fsXs }

    Keys.onPressed: (e) => {
        if (e.modifiers & Qt.AltModifier && (e.key === Qt.Key_Left || e.key === Qt.Key_Right)) return;
        if (!root.firstRun && (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) === 0) {
            if (e.text === "n" || e.text === "N" || e.text === "т" || e.text === "Т") {
                root.focusPlanInput();
                e.accepted = true;
            }
        }
    }

    function openFreeSlotMenu(anchor, startHour, endHour) {
        freeSlotMenu.slot = { day: root.day, start: startHour, end: endHour, all: root.allProfiles };
        freeSlotMenu.showAt(anchor);
    }
    WorkItemPicker {
        id: freeSlotMenu
        objectName: "today-free-menu"
        unscheduled: true
        title: I18n.t("today.free.plan")
        onSlotPicked: choice => {
            if (AppController.placeIntoTodaySlot(choice))
                root._rev++;
        }
    }

    // ── The keyboard cursor (APP-276) ────────────────────────────────
    // j / k walk the day's meetings and tasks, h / l the day before / after
    // (as [ ] do); the task keys act on the task under it. Held by key, so
    // a move or a sync leaves it on the same thing, or on its neighbour.
    property bool cursorVisible: false
    property string cursorKey: ""
    property int _cursorIdx: 0
    readonly property bool cardMenuOpen: menuHost.menuOpen || todayCi.showing || eventMenu.showing || personMenu.showing
    CiPopoverHost { id: todayCi }
    SeriesScopeDialog { id: scopeAsk }
    readonly property alias meetingMenu: eventMenu
    CalendarEventMenu {
        id: eventMenu
        viewName: "today"
        viewActive: root.activeView && root.dayData.owner === AppController.activeProfileId
        scopePrompt: scopeAsk
        onOpenRequested: (event, field) => root.eventEditRequested(event, field)
    }
    function _rowKey(r) {
        if (!r || !r.block) return "";
        // One key per row (IDIOT-CAL-7): the two parts of a meeting across
        // midnight share an id, and j looped back to the first of them.
        const b = r.block;
        return (b.reminder ? "reminder:" : r.kind === "task" ? "task:" : "event:")
            + (b.profileId ? b.profileId + ":" : "") + b.id
            + (r.kind !== "task" && b.occurrence ? "@" + b.occurrence : "")
            + (b.fromPrevDay ? ":prev" : "") + (b.toNextDay ? ":next" : "");
    }
    function _items() {
        const out = [];
        if (root.leadInPlan && (!root._onTimeline.has(root._rowKey({kind:"task", block:root.lead})) || !!root.leadPlan))
            out.push({ kind: "task", id: root.lead.id, key: root._rowKey({kind:"task", block:root.lead}),
                row: -1, lead: true, block: root.leadPlan ? root.leadPlan.block : root.lead });
        for (const list of (root.workday ? [root.planRows, root.agendaRows] : [root.rows])) {
            for (let i = 0; i < list.length; i++) {
                const r = list[i];
                if (r.kind !== "meeting" && r.kind !== "task" && r.kind !== "allday") continue;
                out.push({ kind: r.kind === "task" ? "task" : "event", id: r.block.id, key: root._rowKey(r),
                    row: i, plan: root.workday && root._inPlan(r), block: r.block });
            }
        }
        // Past the day's last row, the "N without a date" link (A1-2): it
        // was 29 Tab presses away.
        if (emptyUndated.firstLocal) {
            const task = emptyUndated.single;
            out.push({ kind: "task", id: task.id, key: "task:" + task.id, row: -1,
                block: { id: task.id, title: task.title, dayOnly: true } });
        } else if ((root.dayData.undated || 0) > 0 && !root.firstRun && Workspace.todayWidgetVisible("undated"))
            out.push({ kind: "undated", id: "", key: "undated", row: -1, block: null });
        return out;
    }
    function _cursorIndex() {
        const items = root._items();
        for (let i = 0; i < items.length; i++)
            if (items[i].key === root.cursorKey) return i;
        return -1;
    }
    function _cursorItem() {
        if (!root.cursorVisible || root.cursorKey === "") return null;
        const items = root._items();
        for (let i = 0; i < items.length; i++)
            if (items[i].key === root.cursorKey) return items[i];
        return null;
    }
    readonly property string cursorTaskId: {
        const it = root._cursorItem();
        return it && it.kind === "task" && !root._isOther(it.block) ? it.id : "";
    }
    function clearCursor() {
        root.cursorVisible = false;
        root.cursorKey = "";
    }
    function _placeIdx(i) {
        root.cursorVisible = true;
        const items = root._items();
        if (items.length === 0) {
            root.cursorKey = "";
            root._cursorIdx = 0;
            return;
        }
        const at = Math.max(0, Math.min(items.length - 1, i));
        root.cursorKey = items[at].key;
        root._cursorIdx = at;
        if (items[at].row >= 0) {
            const list = items[at].plan ? planList : dayList;
            list.positionViewAtIndex(items[at].row, ListView.Contain);
            if (items[at].plan || root.stacked) root._showInWork(list.itemAtIndex(items[at].row) || list);
        } else if (items[at].lead) root._showInWork(leadCard);
        else if (items[at].kind === "undated") root._showInWork(undatedFooter);
        if (items[at].kind === "task" && !root._isOther(items[at].block)) AppController.markTaskSeen(items[at].id);
    }
    function moveCursor(dx, dy) {
        if (dx !== 0) {
            root._step(dx);
            Qt.callLater(root._placeIdx, 0);
            return;
        }
        const at = root._cursorIndex();
        if (!root.cursorVisible || at < 0) { root._placeIdx(at < 0 && root.cursorVisible ? root._cursorIdx : 0); return; }
        root._placeIdx(at + dy);
    }
    function _reconcile() {
        if (root.cursorVisible && root.cursorKey !== "" && root._cursorIndex() < 0) root._placeIdx(root._cursorIdx);
    }
    onRowsChanged: if (root.cursorVisible) Qt.callLater(root._reconcile)
    function _actionCardId() {
        const it = root._cursorItem();
        if (it && it.kind === "task" && root._isOther(it.block)) {
            root.otherProfileKeys(it.id, it.block.profileName || "");
            return "";
        }
        if (it) return it.kind === "task" ? it.id : "";
        if (AppController.selectionCount === 1) return AppController.selectedTaskIds[0];
        return "";
    }
    function openCursor() {
        const it = root._cursorItem();
        if (!it) { root.moveCursor(0, 0); return; }
        if (it.kind === "undated") { root.undatedRequested(); return; }
        if (it.kind === "task") root._openTask(it.block);
        // The day's occurrence, not the series (IDIOT-CAL-1): Main finds it
        // by the ISO date the block carries.
        else root.eventClicked(it.id, it.block.occurrence || null);
    }
    function toggleCursorSelection() {
        const it = root._cursorItem();
        if (it && it.kind === "task" && !root._isOther(it.block)) AppController.toggleTaskSelection(it.id);
        else if (!it) root.moveCursor(0, 0);
    }
    function openCursorCi() {
        const id = root._actionCardId();
        if (!id || !AppController.ciOf(id).state) return;
        const item = root._cursorItem();
        const anchor = item && item.row >= 0 ? (item.plan ? planList : dayList).itemAtIndex(item.row) : null;
        todayCi.openAt(anchor || (item && item.lead ? leadCard : dayList), id);
    }
    function archiveCursor() {
        if (AppController.selectionCount > 0) {
            AppController.setSelectedTasksArchived(true);
            return;
        }
        const id = root._actionCardId();
        if (id) AppController.setArchived(id, true);
    }
    function openCursorEventMenu(): bool {
        const it = root._cursorItem();
        return !!it && it.kind === "event" && eventMenu.showFor(it.id, it.block.occurrence, dayList.itemAtIndex(it.row) || dayList);
    }
    function openCursorMenu() {
        if (root.openCursorEventMenu()) return;
        root.openTaskMenu(root._actionCardId());
    }
    function openTaskMenu(id) {
        if (!id) return;
        menuHost.taskId = id;
        menuHost.releaseMenu();
        menuHost.popup();
    }
    // A bell changes the alarm itself. A plan for the day would create a
    // second row and leave the notification at the old hour.
    function _moveReminder(block: var, at: date): void {
        if (!block || !block.reminder || root._isOther(block)) return;
        if (!Resched.valid(at) || at.getTime() <= Date.now()) {
            AppController.showToast(I18n.t("editor.person.err.past"));
            return;
        }
        if (!AppController.addCapturedReminder(Object.assign({}, block, {profileId: block.ownerId}), at)) {
            AppController.showToast(I18n.t("today.reminderChanged"));
            root._bumpRev();
            return;
        }
        if (!root._sameDay(at, root.day)) AppController.selectedDate = at;
        else root._bumpRev();
    }
    function _chooseReminderTime(block: var, day: date): void {
        const now = new Date();
        const first = new Date(day.getFullYear(), day.getMonth(), day.getDate(), AppController.workdayStart);
        reminderPicker.block = block;
        reminderPicker.openAt(first > now ? first : new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours() + 1), root, true);
    }
    DatePickerPopup {
        id: reminderPicker
        objectName: "today-reminder-picker"
        property var block: null
        withTimes: true
        requireTime: true
        minimumDate: AppController.today
        x: Math.max(0, (root.width - width) / 2)
        y: Math.max(0, (root.height - height) / 2)
        onPickedAt: (value, timed) => { if (timed) root._moveReminder(reminderPicker.block, value); }
        onClosed: {
            const restore = reminderPicker.block && reminderPicker.block.ownerId === AppController.activeProfileId;
            reminderPicker.block = null;
            if (restore && root.activeView && root.visible) root.forceActiveFocus();
        }
    }
    DatePickerPopup {
        id: firstPlanPopup
        objectName: "today-first-plan-picker"
        property string owner: ""
        property var reviewed: null
        withTimes: true
        anchors.centerIn: QQC.Overlay.overlay
        onPickedAt: (value, timed) => {
            if (!opened || !root.activeView || owner !== AppController.activeProfileId || !reviewed) return;
            const task = emptyUndated.currentTask();
            if (!task || task.id !== reviewed.id || task.title !== reviewed.title || task.status !== reviewed.status
                    || !AppController.rescheduleTask(reviewed.id, "scheduled", value, timed)) {
                AppController.showToast(I18n.t("first.changed"));
                return;
            }
            AppController.selectedDate = value;
            root.requestRefresh();
        }
        onClosed: {
            const restore = firstPlanPopup.owner === AppController.activeProfileId;
            firstPlanPopup.reviewed = null;
            firstPlanPopup.owner = "";
            if (!restore || !root.activeView || !root.visible) return;
            if (firstPlan.visible && emptyUndated.currentTask()) firstPlan.forceActiveFocus(Qt.TabFocusReason);
            else root.forceActiveFocus();
        }
    }

    // Shift H / L: the task a day earlier / later (the cursor follows);
    // Shift J / K: a grid step; Ctrl Shift J / K: its block longer / shorter.
    function moveSelectionOrCard(dx) {
        const it = root._cursorItem();
        if (!it || it.kind !== "task" || root._isOther(it.block)) return;
        if (it.block.reminder) {
            const day = Resched.addDays(root.day, dx);
            if (Resched.valid(it.block.remindAt)) root._moveReminder(it.block, Resched.onDay(day, it.block.remindAt, true));
            else root._chooseReminderTime(it.block, day);
            return;
        }
        const t = AppController.taskById(it.id);
        if (!t || !t.id) return;
        const r = Resched.shiftByDays(t.scheduledAt, t.scheduledHasTime, dx, root.day, AppController.today);
        if (AppController.rescheduleTask(it.id, "scheduled", r.when, r.timed))
            AppController.selectedDate = r.when;
    }
    function moveCursorCard(dx, dy) {
        const it = root._cursorItem();
        if (!it || it.kind !== "task" || dy === 0 || root._isOther(it.block)) return;
        if (it.block.reminder) {
            const at = it.block.remindAt;
            if (!Resched.valid(at) || it.block.someday) root._chooseReminderTime(it.block, root.day);
            else root._moveReminder(it.block, new Date(at.getTime() + dy * Theme.snapMinutes * 60000));
            return;
        }
        const t = AppController.taskById(it.id);
        const r = t ? Resched.shiftByTime(t.scheduledAt, t.scheduledHasTime, dy, Theme.snapMinutes) : null;
        if (r) AppController.rescheduleTask(it.id, "scheduled", r.when, true);
    }
    function resizeCursor(steps) {
        const it = root._cursorItem();
        if (!it || it.kind !== "task" || it.block.reminder || it.block.dayOnly || it.block.fromPrevDay || it.block.toNextDay
                || !Number.isFinite(it.block.start) || !Number.isFinite(it.block.end) || root._isOther(it.block)) return false;
        const step = Theme.snapMinutes / 60;
        const end = Math.min(24, it.block.end + steps * step);
        if (end - it.block.start < step - 1e-9) return false;
        return AppController.resizeTaskBlock(it.id, root.day, it.block.start, end);
    }
    PersonMenu {
        id: personMenu
        viewActive: root.activeView && root.dayData.owner === AppController.activeProfileId
        onEditRequested: (id) => root.personEditRequested(id)
        onLinksRequested: (id) => root.peopleRequested(id)
    }

    TaskMenuHost {
        id: menuHost
        anchorItem: root
        onOpenRequested: root.taskClicked(menuHost.taskId)
    }

    ColumnLayout {
        id: todayMainCol
        anchors.fill: parent
        // The sheets' main padding (R4-001): bold 28/36 (H2-Today, H2-First),
        // quiet 40/48 (H2-Today-Calm, Q-First), a small window 26/32
        // (N/X-Oth-Small).
        readonly property int _side: root.veryNarrow ? Theme.spMd : root.stacked ? Theme.sp2xl
            : root.plain ? 2 * Theme.sp3xl : Theme.sp3xl + Theme.spXl
        anchors.leftMargin: _side
        anchors.rightMargin: _side
        anchors.topMargin: root.shortWindow ? Theme.spLg : root.stacked ? Theme.sp2xl + Theme.spLg
            : root.plain ? Theme.sp3xl + Theme.sp2xl : Theme.sp2xl + Theme.spXl
        spacing: 0

        RowLayout {
            objectName: "today-example"
            visible: AppController.activeProfileId === "tabless-example"
            Layout.fillWidth: true
            Layout.bottomMargin: Theme.spMd
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: I18n.t("example.active")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
            }
            PillButton {
                objectName: "today-leave-example"
                text: I18n.t("example.leave")
                onClicked: root.leaveExampleRequested()
            }
        }

        // The date and its navigation stay together, even beside a narrow IDE.
        ColumnLayout {
            id: dayHeader
            objectName: "today-header"
            Layout.fillWidth: true
            // Leave spare height to the day or the first task's scroll area.
            Layout.fillHeight: false
            Layout.bottomMargin: root.shortWindow ? Theme.spMd : root.plain && !root.stacked ? Theme.sp3xl + Theme.spXl : Theme.sp2xl
            spacing: Theme.spXs
            readonly property bool twoRows: todayMainCol.width < Theme.px(490)
            readonly property bool namedDay: root.workday || root.emptyPlan || (root.stacked && root.isToday && !root.firstRun && !Style.plainRows)
            readonly property bool noteInMenu: root.stacked || todayMainCol.width < Theme.px(640)

            // The eyebrow: "Сегодня" in bold; quiet draws none (R2-003,
            // H2-Today-Calm): the date alone heads the day.
            RowLayout {
                visible: !dayHeader.namedDay && !Style.plainRows && ((!root.stacked && !root.shortWindow) || !root.isToday || root.dayData.workday === false)
                // One space's width before the dot, as after it: spMd
                // plus the "· " read as a double gap (EYES-9).
                spacing: Theme.spXs
                Text {
                    objectName: "today-label"
                    // Another day said its date twice, small over big (EYE-21):
                    // the small line says how far it is, or nothing.
                    readonly property int _offset: Math.round((new Date(root.day.getFullYear(), root.day.getMonth(), root.day.getDate())
                        - new Date(AppController.today.getFullYear(), AppController.today.getMonth(), AppController.today.getDate())) / 86400000)
                    visible: text.length > 0
                    textFormat: Text.PlainText
                    text: root.isToday ? I18n.t("sidebar.today")
                         : root.dayData.workday === false ? I18n.t("today.dayOff")
                         : _offset === 1 ? I18n.t("common.tomorrow") : _offset === -1 ? I18n.t("common.yesterday") : ""
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                }
                Text {
                    objectName: "today-dayoff"
                    visible: root.isToday && root.dayData.workday === false
                    textFormat: Text.PlainText
                    text: "· " + I18n.t("today.dayOff")
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                }
            }
            GridLayout {
                Layout.fillWidth: true
                columns: 4
                columnSpacing: Theme.spMd
                rowSpacing: Theme.spSm
                RowLayout {
                    Layout.row: 0
                    Layout.column: 0
                    Layout.columnSpan: dayHeader.twoRows ? 4 : 1
                    Layout.fillWidth: dayHeader.twoRows
                    Layout.minimumWidth: 0
                    spacing: root.stacked ? Theme.spMd : Theme.spXl
                    Text {
                        visible: dayHeader.namedDay
                        textFormat: Text.PlainText
                        text: I18n.t("sidebar.today")
                        color: Theme.text
                        font.family: Theme.fontDisplay
                        font.pixelSize: root.stacked ? Theme.fsDayTitleSmall : Theme.fsDayTitle
                        font.weight: Theme.fwScreenTitle
                        Accessible.role: Accessible.Heading
                        Accessible.name: text
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        wrapMode: Text.Wrap
                        objectName: "today-date"
                        textFormat: Text.PlainText
                        text: {
                            const s = I18n.fmtDate(root.day, "longWeekday");
                            return s.charAt(0).toUpperCase() + s.slice(1)
                                + (dayHeader.namedDay && root.dayData.workday === false ? " · " + I18n.t("today.dayOff") : "");
                        }
                        color: dayHeader.namedDay ? Theme.textMuted : Theme.text
                        font.family: dayHeader.namedDay ? Theme.fontUi : Theme.fontDisplay
                        font.pixelSize: dayHeader.namedDay ? Theme.fsLg : root.stacked ? Theme.fsDayTitleSmall : Theme.fsDayTitle
                        font.weight: dayHeader.namedDay ? Theme.fwBody : root.stacked ? Theme.fwHeading : Theme.fwScreenTitle
                        Accessible.role: dayHeader.namedDay ? Accessible.StaticText : Accessible.Heading
                        Accessible.name: text
                    }
                }
                Row {
                    Layout.row: dayHeader.twoRows ? 1 : 0
                    Layout.column: dayHeader.twoRows ? 0 : 1
                    spacing: Theme.spXs
                    NavBtn { objectName: "today-prev"; icon: "chevron-left"; label: I18n.t("today.prevDay"); shortcutId: "cal.prevDay"; onActivated: root._step(-1) }
                    Text {
                        objectName: "today-back"
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !root.isToday
                        readonly property string keys: I18n.shortcut("cal.today")
                        textFormat: Text.StyledText
                        text: I18n.t("common.today") + (keys.length > 0 ? "&nbsp;&nbsp;<font face=\"" + Theme.fontMono + "\">" + keys + "</font>" : "")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        font.underline: backCA.hovered
                        ClickArea { id: backCA; label: I18n.t("today.backToToday"); shortcutId: "cal.today"; onActivated: AppController.selectedDate = AppController.today }
                    }
                    NavBtn { objectName: "today-next"; icon: "chevron-right"; label: I18n.t("today.nextDay"); shortcutId: "cal.nextDay"; onActivated: root._step(1) }
                }
                Item { Layout.row: dayHeader.twoRows ? 1 : 0; Layout.column: 2; Layout.fillWidth: true }
                Row {
                    Layout.row: dayHeader.twoRows ? 1 : 0
                    Layout.column: 3
                    visible: root.isToday && !root.firstRun
                    spacing: Theme.spSm
                    PillButton {
                        objectName: "today-daily-note"
                        visible: !dayHeader.noteInMenu && !root.workday
                        small: true
                        text: I18n.t("today.dailyNote")
                        onClicked: root.dailyNoteRequested()
                    }
                    PillButton {
                        id: moreButton
                        objectName: "today-more"
                        small: true
                        text: I18n.t("sidebar.more")
                        rightPadding: Theme.spLg + Theme.spXs + moreIcon.size
                        Icon {
                            id: moreIcon
                            name: "chevron-down"
                            size: Theme.fsSm
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.spLg
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        selected: dayMenu.opened
                        onClicked: dayMenu.popup(moreButton, moreButton.width - dayMenu.width, moreButton.height + Theme.spXs)
                        AppMenu {
                            id: dayMenu
                            objectName: "today-more-menu"
                            AppMenuItem {
                                objectName: "today-daily-note-item"
                                visible: dayHeader.noteInMenu
                                height: visible ? implicitHeight : 0
                                text: I18n.t("today.dailyNote")
                                onTriggered: root.dailyNoteRequested()
                            }
                            AppMenuItem {
                                objectName: "today-standup-btn"
                                text: I18n.t("today.standupBtn")
                                shortcutId: "standup.draft"
                                onTriggered: root.standupRequested()
                            }
                            AppMenuItem {
                                objectName: "today-eod-btn"
                                text: I18n.t("today.eodBtn")
                                shortcutId: "endOfDay.open"
                                onTriggered: root.endOfDayRequested()
                            }
                            AppMenuSeparator {}
                            AppMenuItem {
                                objectName: "today-weekly-recap-btn"
                                text: I18n.t("tools.recap.title")
                                shortcutId: "recap.open"
                                onTriggered: root.recapRequested()
                            }
                            AppMenuItem {
                                objectName: "today-retro-btn"
                                visible: AppController.devTools.retrospective !== false
                                height: visible ? implicitHeight : 0
                                text: I18n.t("today.yearRecap")
                                shortcutId: "retro.open"
                                onTriggered: root.retroRequested()
                            }
                            AppMenuSeparator { visible: AppController.devTools.devUtils !== false }
                            AppMenuItem {
                                objectName: "today-devtools-btn"
                                visible: AppController.devTools.devUtils !== false
                                height: visible ? implicitHeight : 0
                                text: I18n.t("today.devtoolsBtn")
                                shortcutId: "devtools.open"
                                onTriggered: root.devToolsRequested()
                            }
                        }
                    }
                }
            }

            // One line of facts (DG-010) + calm daily progress pill when tasks exist.
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.spXs
                spacing: Theme.spMd
                Text {
                    objectName: "today-facts"
                    readonly property string factsText: root._facts()
                    visible: !root.firstRun && ((!root.emptyPlan && !emptyUndated.firstLocal) || !!coverage.notice || !!factsText)
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: factsText || I18n.t(coverage.notice ? "calendar.empty.incomplete" : "today.nothing")
                    color: root.plain || !Style.factsLine ? Theme.textDim : Theme.textMuted
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsMd
                    wrapMode: Text.WordWrap
                }
                Rectangle {
                    id: progressPill
                    objectName: "today-progress-pill"
                    readonly property int closedCount: root.isToday && root._rev >= 0 ? (AppController.endOfDaySummary().closed || []).length : 0
                    readonly property int plannedCount: (root.dayData.facts && root.dayData.facts.planned) ? Number(root.dayData.facts.planned) : 0
                    readonly property int totalCount: closedCount + plannedCount
                    readonly property real frac: totalCount > 0 ? Math.min(1, closedCount / totalCount) : 0
                    visible: root.isToday && !root.firstRun && totalCount > 0 && !root.stacked
                    implicitWidth: progRow.implicitWidth + 2 * Theme.spMd
                    implicitHeight: Theme.px(24)
                    radius: Theme.radiusPill
                    color: Theme.panel2
                    border.width: 1
                    border.color: Theme.border
                    RowLayout {
                        id: progRow
                        anchors.centerIn: parent
                        spacing: Theme.spXs
                        Rectangle {
                            Layout.preferredWidth: Theme.px(44)
                            Layout.preferredHeight: Theme.px(5)
                            radius: Theme.px(3)
                            color: Theme.panel3
                            clip: true
                            Rectangle {
                                anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                                width: Math.round(parent.width * progressPill.frac)
                                radius: parent.radius
                                color: progressPill.frac >= 1 ? Theme.success : Theme.accent
                                Behavior on width { NumberAnimation { duration: Theme.durMove; easing.type: Theme.easeEnter } }
                                Behavior on color { ColorAnimation { duration: Theme.durPop; easing.type: Theme.easeEnter } }
                            }
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t("today.progress").arg(progressPill.closedCount).arg(progressPill.totalCount)
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                    }
                }
            }
        }

        RowLayout {
            objectName: "today-calendar-warning"
            Layout.fillWidth: true
            Layout.bottomMargin: Theme.spMd
            visible: !root.firstRun && !!coverage.notice
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.warning
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                text: coverage.notice ? coverage.notice.text + " · " + I18n.t("calendar.gapsMayChange") : ""
            }
            PillButton {
                small: true
                visible: !!coverage.notice && coverage.notice.canRefresh
                enabled: !!coverage.notice && !coverage.notice.source.busy
                text: I18n.t("calsub.refresh")
                onClicked: if (coverage.notice) AppController.refreshCalendarSubscription(coverage.notice.source.id)
            }
        }

        // Offer the exact local reservation, including the two-hour cap.
        // The menu keeps an immutable proposal, so a sync cannot retarget
        // a click to a different free interval or profile.
        Flow {
            id: deepWorkBar
            objectName: "today-deep-work-bar"
            Layout.fillWidth: true
            Layout.bottomMargin: Theme.spMd
            readonly property var summary: root.activeView && root.isToday && root._rev >= 0 && AppController.devTools.deepWorkBudget === true
                                           ? AppController.deepWorkSummary(AppController.selectedDate) : ({ count: 0 })
            readonly property var offers: (summary.slots || []).filter(it => it.reserveEnd > it.start)
            readonly property var preferred: offers.find(it => it.start === summary.bestStart) || null
            visible: !root.firstRun && root.isToday && AppController.devTools.deepWorkBudget === true
            spacing: Theme.spSm
            function interval(slot) {
                return slot ? root._hm(slot.start) + "–" + root._hm(slot.reserveEnd) : "";
            }
            function reserve(slot, owner, day) {
                if (!slot || owner !== AppController.activeProfileId || !root.activeView || !root.isToday ||
                        !root._sameDay(day, AppController.today)) {
                    AppController.showToast(I18n.t("today.deepWork.changed"));
                    return;
                }
                const times = interval(slot);
                // Recheck the gap in the controller before creating the event.
                if (AppController.protectFocusBlock(day, slot.start, slot.reserveEnd, ""))
                    AppController.showToast(I18n.t("today.deepWork.protected").arg(times));
                root.requestRefresh();
            }
            Text {
                visible: !deepWorkBar.preferred || deepWorkBar.width >= implicitWidth + focusActions.implicitWidth + Theme.spMd
                width: Math.min(implicitWidth, deepWorkBar.width)
                height: Math.max(implicitHeight, focusActions.implicitHeight)
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
                text: deepWorkBar.preferred
                      ? I18n.t("today.deepWork.summary").arg(deepWorkBar.offers.length)
                      : I18n.t("today.deepWork.none")
                color: Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
            }
            Row {
                id: focusActions
                visible: !!deepWorkBar.preferred
                spacing: Theme.spXs
                PillButton {
                    id: primaryFocus
                    objectName: "today-deep-work-protect"
                    small: true
                    text: I18n.t("today.deepWork.protect").arg(deepWorkBar.interval(deepWorkBar.preferred))
                    actionHint: I18n.t("today.deepWork.hint").arg(deepWorkBar.interval(deepWorkBar.preferred))
                    property var pressedSlot: null
                    onPressed: pressedSlot = {slot:deepWorkBar.preferred, owner:AppController.activeProfileId, day:root.day}
                    onCanceled: pressedSlot = null
                    onClicked: {
                        const proposal = pressedSlot || {slot:deepWorkBar.preferred, owner:AppController.activeProfileId, day:root.day};
                        pressedSlot = null;
                        deepWorkBar.reserve(proposal.slot, proposal.owner, proposal.day);
                    }
                }
                IconButton {
                    id: chooseFocus
                    objectName: "today-deep-work-others"
                    visible: deepWorkBar.offers.length > 1
                    glyph: "▾"
                    label: I18n.t("today.deepWork.choose")
                    onActivated: {
                        focusTimes.owner = AppController.activeProfileId;
                        focusTimes.day = root.day;
                        focusTimes.snapshot = deepWorkBar.offers.filter(it => it.start !== deepWorkBar.summary.bestStart);
                        focusTimes.popup(primaryFocus, 0, primaryFocus.height);
                    }
                }
            }
            AppMenu {
                id: focusTimes
                objectName: "today-deep-work-menu"
                property string owner: ""
                property date day
                property var snapshot: []
                Instantiator {
                    model: focusTimes.snapshot
                    delegate: AppMenuItem {
                        required property var modelData
                        text: I18n.t("today.deepWork.protect").arg(deepWorkBar.interval(modelData))
                        onTriggered: deepWorkBar.reserve(modelData, focusTimes.owner, focusTimes.day)
                    }
                    onObjectAdded: (index, item) => focusTimes.insertItem(index, item)
                    onObjectRemoved: (index, item) => focusTimes.removeItem(item)
                }
            }
        }

        Flickable {
            id: firstPage
            objectName: "first-run-scroll"
            visible: root.firstRun
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 1
            contentWidth: width
            contentHeight: firstRunHero.y + firstRunHero.height + Theme.spXl
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            QQC.ScrollBar.vertical: ThinScrollBar {}
            function keepVisible() {
                if (!visible || !Window.window || !Window.window.activeFocusItem) return;
                const current = Window.window.activeFocusItem;
                let node = current;
                while (node && node !== firstRunHero) node = node.parent;
                if (!node) return;
                const y = current.mapToItem(firstPage.contentItem, 0, 0).y;
                firstPage.contentY = Math.max(0, Math.min(firstPage.contentHeight - firstPage.height,
                    Math.max(y + current.height + Theme.spMd - firstPage.height, Math.min(firstPage.contentY, y - Theme.spMd))));
            }
            Connections {
                target: firstPage.Window.window
                function onActiveFocusItemChanged() { if (firstPage.visible) Qt.callLater(firstPage.keepVisible); }
            }
            onHeightChanged: if (visible) Qt.callLater(firstPage.keepVisible)
            Loader {
                id: firstRunHero
                width: firstPage.width
                y: Math.min(Theme.px(root.plain ? 150 : 90), Math.max(0, (firstPage.height - height) / 3))
                // Creating the first task ends firstRun before the editor emits created.
                // Keep an opened form through that hand-off and never load it for returning users.
                property bool visited: false
                active: root.firstRun || visited
                onLoaded: visited = true
                sourceComponent: FirstRunHero {
                    onCreated: (id) => {
                        root.firstTaskCreated(id);
                        const profile = AppController.activeProfileId;
                        Qt.callLater(() => {
                            if (!root.visible || profile !== AppController.activeProfileId) return;
                            const index = root._items().findIndex(it => it.kind === "task" && it.id === id && !root._isOther(it.block));
                            root.focusView();
                            if (emptyUndCA.visible && emptyUndated.single && emptyUndated.single.id === id)
                                emptyUndCA.forceActiveFocus(Qt.TabFocusReason);
                            else if (index >= 0) root._placeIdx(index);
                        });
                    }
                    onReviewRequested: (raw, rejected) => root.firstCaptureRequested(raw, rejected)
                    onKeysRequested: root.firstKeysRequested()
                    onConnectRequested: root.connectRequested()
                    onImportRequested: root.importRequested()
                    onExampleRequested: root.exampleRequested()
                }
            }
        }

        Item {
            objectName: "today-empty-recovery"
            visible: !root.firstRun && root._allHidden
            Layout.fillWidth: true
            Layout.fillHeight: true
            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - Theme.sp2xl, Theme.px(460))
                implicitHeight: todayEmptyCol.implicitHeight + 2 * Theme.sp2xl
                radius: Theme.radiusXl
                color: Workspace.hasBackground ? Theme.withAlpha(Theme.surfaceCard, 0.88) : Theme.surfaceCard
                border.width: 1
                border.color: Theme.border
                ColumnLayout {
                    id: todayEmptyCol
                    anchors.fill: parent
                    anchors.margins: Theme.sp2xl
                    spacing: Theme.spMd
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.WordWrap
                        text: I18n.t("ws.empty.title")
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsLg
                        font.weight: Theme.fwHeading
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        wrapMode: Text.WordWrap
                        text: I18n.t("ws.empty.desc")
                        color: Theme.textMuted
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        PillButton {
                            objectName: "today-recovery-customize"
                            primary: true
                            solid: Style.fills
                            text: I18n.t("ws.customizeBtn")
                            onClicked: root.openCustomizerRequested()
                        }
                        PillButton {
                            objectName: "today-recovery-default"
                            text: I18n.t("ws.resetDefault")
                            onClicked: Workspace.resetToDefault(false)
                        }
                        PillButton {
                            objectName: "today-recovery-settings"
                            text: I18n.t("sidebar.settings")
                            onClicked: root.openSettingsRequested()
                        }
                    }
                }
            }
        }

        // Narrow layouts use a single scrollbar for the whole day. On a
        // wide screen each list scrolls on its own and keeps its position.
        Flickable {
            id: dayViewport
            objectName: "today-viewport"
            visible: !root.firstRun && !root._allHidden
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.minimumHeight: 1
            contentWidth: width
            contentHeight: root.stacked ? dayGrid.y + dayGrid.height + Theme.spXl : height
            interactive: root.stacked
            boundsBehavior: Flickable.StopAtBounds
            clip: root.stacked
            QQC.ScrollBar.vertical: ThinScrollBar { visible: root.stacked }
            onInteractiveChanged: contentY = 0
            function revealFocus() {
                if (!visible || !interactive || !Window.window || !Window.window.activeFocusItem) return;
                const current = Window.window.activeFocusItem;
                let node = current;
                while (node && node !== dayViewport) node = node.parent;
                if (node) root._showInWork(current);
            }
            Connections {
                target: dayViewport.Window.window
                function onActiveFocusItemChanged() {
                    if (dayViewport.visible && root.stacked) Qt.callLater(dayViewport.revealFocus);
                }
            }

            GridLayout {
                id: dayGrid
                readonly property bool agendaRight: root.workday ? !root._reversed : root._reversed
                width: dayViewport.width
                y: root.compactLead ? inProgressCol.height + Theme.spXl : 0
                height: root.stacked ? implicitHeight : dayViewport.height
                columns: root._oneCol ? 1 : 3
                rowSpacing: Theme.sp2xl
                columnSpacing: root.plain ? Theme.sp3xl + Theme.spXl : root.workday && dayViewport.width < Theme.px(1060) ? Theme.spXl : Theme.sp3xl

                Rectangle {
                    visible: root.workday
                    Layout.row: 0
                    Layout.column: 1
                    Layout.fillHeight: true
                    implicitWidth: 1
                    color: Theme.border
                }

                // ── the day ──
                ColumnLayout {
                    id: dayCol
                    visible: Workspace.todayShowTimeline
                    Layout.row: 0
                    Layout.column: dayGrid.agendaRight ? 2 : 0
                    Layout.minimumWidth: 0
                    Layout.fillWidth: true
                    Layout.fillHeight: !root.stacked
                    readonly property real readingWidth: Math.min(Theme.px(940),
                        Math.max(Theme.px(680), (root.width - 2 * todayMainCol._side) * 0.62))
                    Layout.maximumWidth: root.plain && !root._oneCol ? readingWidth : -1
                    Layout.preferredWidth: root.plain && !root._oneCol ? readingWidth : -1
                    // In a single column the link and first-task actions precede
                    // the list. Its contentHeight alone cuts them out of the
                    // layout and places People over the inline task editor.
                    spacing: 0

                    SectionHeader {
                        visible: !root.workday && !root.emptyPlan && !root.plain && !root.shortWindow
                        title: I18n.t("today.day")
                        titleColor: Theme.textDim
                    }

                    RowLayout {
                        visible: root.workday || root.compactLead || root.emptyPlan
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        SideHead {
                            text: I18n.t(root.workday ? "today.agenda" : root.emptyPlan ? "today.plan" : "today.day")
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            wrapMode: Text.Wrap
                        }
                        PillButton {
                            objectName: "today-calendar"
                            text: I18n.t("sidebar.calendar")
                            small: true
                            onClicked: root.calendarRequested()
                        }
                    }

                    // A free day (X-Err-Empty): the facts line already says
                    // "Ничего не запланировано"; here only where the undated
                    // tasks are. Its own line above the rows, so the bold
                    // "Свободно 10 ч" row never runs under it (R2-067).
                    Text {
                        id: emptyUndated
                        objectName: "today-empty"
                        readonly property var single: root.dayData.onlyUndated || null
                        // The first task can be undated. Keep it actionable after
                        // the creation toast ends, without also listing it at right.
                        readonly property bool firstLocal: visible && !!single && root.isToday
                            && !root.inProgress.length && AppController.tasks.rowCount() === 1 && !!currentTask()
                        function currentTask() {
                            if (!single || !single.id || single.profileId !== AppController.activeProfileId) return null;
                            const task = AppController.taskById(single.id);
                            return task.id === single.id && task.title === single.title && !task.externalProvider
                                && !task.someday && !task.archived && !task.reminder && !Resched.valid(task.scheduledAt)
                                && !Resched.valid(task.dueAt) && AppController.statusCategory(task.status) !== "done" ? task : null;
                        }
                        visible: !root.workday && !root.compactLead && root.dayEmpty && (root.dayData.undated || 0) > 0
                                 && (!single || single.profileId === AppController.activeProfileId)
                        Layout.fillWidth: !firstLocal
                        Layout.alignment: Qt.AlignLeft
                        Layout.minimumWidth: 0
                        Layout.topMargin: root.plain ? 0 : Theme.spMd
                        Layout.bottomMargin: root.plain ? Theme.spSm : 0
                        textFormat: Text.PlainText
                        text: single ? I18n.t("today.onlyUndated").arg(single.title)
                                     : I18n.t("today.emptyUndated").arg(root.dayData.undated || 0)
                        maximumLineCount: firstLocal ? 2 : 1
                        wrapMode: firstLocal ? Text.Wrap : Text.NoWrap
                        elide: Text.ElideRight
                        color: single ? Theme.text : Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.underline: firstLocal || emptyUndCA.hovered || emptyUndCA.keyboardFocused
                        FocusRing {
                            visible: emptyUndated.firstLocal && root.cursorVisible && root.cursorTaskId === emptyUndated.single.id
                        }
                        ClickArea {
                            id: emptyUndCA
                            objectName: "today-empty-open"
                            label: emptyUndated.text
                            showTip: emptyUndated.truncated
                            role: Accessible.Link
                            onActivated: {
                                const task = emptyUndated.single;
                                if (!task) {
                                    root.undatedRequested();
                                } else if (task.profileId === AppController.activeProfileId && task.id
                                           && AppController.taskById(task.id).id === task.id) {
                                    root.taskClicked(task.id);
                                }
                            }
                        }
                    }

                    Flow {
                        visible: emptyUndated.firstLocal
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spSm
                        Layout.bottomMargin: Theme.spMd
                        spacing: Theme.spSm
                        PillButton {
                            id: firstPlan
                            objectName: "today-first-plan"
                            text: I18n.t("first.schedule")
                            onClicked: {
                                const task = emptyUndated.currentTask();
                                if (!task || !visible) return;
                                firstPlanPopup.owner = AppController.activeProfileId;
                                firstPlanPopup.reviewed = task;
                                firstPlanPopup.openAt(root.day, root, false);
                            }
                        }
                        PillButton {
                            objectName: "today-first-done"
                            text: I18n.t("taskmenu.done")
                            actionHint: I18n.t("taskdoc.complete")
                            onClicked: {
                                const task = emptyUndated.currentTask();
                                if (!task || !visible) return;
                                AppController.toggleDone([task.id]);
                                root.forceActiveFocus();
                            }
                        }
                        PillButton {
                            objectName: "today-first-board"
                            text: I18n.t("first.board")
                            onClicked: {
                                const task = emptyUndated.currentTask();
                                if (task && visible) root.taskBoardRequested(task.id);
                            }
                        }
                    }

                    PillButton {
                        objectName: "today-unfinished-more"
                        visible: !root.workday && root.unfinished.length > 3
                        small: true
                        text: root.showAllUnfinished ? I18n.t("today.unfinishedFewer")
                                                   : I18n.t("today.unfinishedAll").arg(root.unfinished.length)
                        onClicked: root.showAllUnfinished = !root.showAllUnfinished
                    }

                    // "N more above" (A2-10): a band of its own over the rows,
                    // never over the first one's title.
                    Rectangle {
                        objectName: "today-more-above"
                        visible: root.hiddenAbove > 0 && !root.stacked
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: root.plain ? 0 : Theme.spSm
                        Layout.bottomMargin: Theme.spXs
                        implicitWidth: aboveT.implicitWidth + 2 * Theme.spMd
                        implicitHeight: aboveT.implicitHeight + Theme.spXs * 2
                        radius: height / 2
                        color: Theme.panel2
                        border.color: Theme.border
                        border.width: 1
                        Text {
                            id: aboveT
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: "↑ " + I18n.t("today.moreAbove").arg(root.hiddenAbove)
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                        }
                        ClickArea { label: aboveT.text; onActivated: dayList.positionViewAtBeginning() }
                    }

                    ListView {
                        id: dayList
                        objectName: "today-day"
                        Layout.fillWidth: true
                        Layout.fillHeight: !root.stacked
                        Layout.preferredHeight: root.stacked ? contentHeight : -1
                        Layout.topMargin: root.plain ? 0 : Theme.spMd
                        clip: true
                        spacing: root.plain ? 0 : Theme.spSm
                        interactive: !root.stacked
                        boundsBehavior: Flickable.StopAtBounds
                        model: root.agendaRows
                        QQC.ScrollBar.vertical: ThinScrollBar {}
                        delegate: DayRow {}
                        // Opened, it shows "now", not 09:00.
                        onCountChanged: Qt.callLater(root._revealNow)
                        // Inline quick-add right beneath the last item of the day
                        // (no 300px empty gap and no collision with the bottom Toast).
                        footer: root.workday ? dailyPreview : inlineComposer
                    }
                }

                // A hairline between the day and the side once it is under it.
                Rectangle {
                    visible: root._oneCol && Workspace.todayShowTimeline && sideFlick.visible
                    Layout.row: 1
                    Layout.column: 0
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Theme.border
                }

                // ── the side ──
                Flickable {
                    id: sideFlick
                    objectName: "today-side"
                    visible: root._anySideWidget
                    Layout.row: root._oneCol ? 2 : 0
                    Layout.column: !root._oneCol && !dayGrid.agendaRight && Workspace.todayShowTimeline ? (root.workday ? 2 : 1) : 0
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignTop
                    Layout.preferredWidth: root._oneCol || !Workspace.todayShowTimeline ? -1
                                         : root.workday ? Math.round((dayViewport.width - 2 * dayGrid.columnSpacing) * 0.58)
                                         : root.plain ? Math.min(Theme.px(555), root.width * 0.34)
                                         : Math.min(Theme.px(560), root.width * 0.38)
                    Layout.fillWidth: root._oneCol || !Workspace.todayShowTimeline
                    Layout.fillHeight: !root.stacked
                    Layout.preferredHeight: root.stacked ? side.implicitHeight : -1
                    Layout.topMargin: root.plain && !root.stacked ? Theme.spSm : 0
                    contentHeight: sideHost.height
                    clip: true
                    interactive: !root.stacked
                    boundsBehavior: Flickable.StopAtBounds
                    Item {
                        id: sideHost
                        width: sideFlick.width
                        height: side.implicitHeight
                    GridLayout {
                        id: side
                        // Use all the width below the day. Keep one readable column
                        // for every section that actually fits at this UI scale.
                        width: parent.width
                        columns: root.stacked ? Math.max(1, Math.min(3, Math.floor((width + columnSpacing)
                            / (Theme.px(256) + columnSpacing)))) : 1
                        rowSpacing: root.plain ? Theme.sp2xl : Theme.sp2xl + Theme.spSm
                        columnSpacing: Theme.sp3xl

                        // In progress; hidden when nothing is (DG-013, DG-014).
                        Item {
                            id: progressSlot
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: root.stacked && !root.veryNarrow ? Theme.px(280) : -1
                            Layout.fillWidth: true
                            implicitHeight: inProgressCol.implicitHeight
                            visible: !root.compactLead && Workspace.todayWidgetVisible("inProgress")
                                && (root.showLead || root._ipLines.length > 0 || root.separateResume)
                            ColumnLayout {
                                id: inProgressCol
                                objectName: "today-inprogress"
                                parent: root.compactLead ? dayViewport.contentItem : progressSlot
                                width: parent.width
                                spacing: root.cards || root.compactLead ? Theme.spMd : Theme.spSm
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spMd
                                    SideHead {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: I18n.t(root.leadInPlan || root.separateResume ? "today.resume" : root.cards ? "today.inProgress" : "today.q.inProgress")
                                        wrapMode: Text.Wrap
                                    }
                                    PillButton {
                                        objectName: "today-progress-toggle"
                                        visible: root.leadInPlan && root._ipLines.length > 0
                                        small: true
                                        selected: root._ipAll
                                        text: I18n.t(root._ipAll ? "today.otherHide" : "today.otherProgress").arg(root._ipLines.length)
                                        onClicked: root._ipAll = !root._ipAll
                                    }
                                }

                                Rectangle {
                                    id: returnRow
                                    objectName: "today-continue"
                                    visible: root.separateResume
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    implicitHeight: returnText.implicitHeight + 2 * Theme.spMd
                                    radius: Theme.radiusMd
                                    color: returnAction.hovered ? Theme.panel2 : "transparent"
                                    Column {
                                        id: returnText
                                        x: Theme.spXs
                                        width: Math.max(0, parent.width - Theme.sp2xl - Theme.iconSize)
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: Theme.spXs
                                        Text {
                                            width: parent.width
                                            textFormat: Text.PlainText
                                            text: root.resumePoint ? root.resumePoint.text : ""
                                            color: Theme.accentStrong
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            width: parent.width
                                            textFormat: Text.PlainText
                                            text: root.resumePoint ? root.resumePoint.title : ""
                                            color: Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsMd
                                            font.weight: Theme.fwHeading
                                            wrapMode: Text.Wrap
                                            maximumLineCount: 2
                                            elide: Text.ElideRight
                                        }
                                    }
                                    Icon {
                                        anchors.right: parent.right
                                        anchors.rightMargin: Theme.spXs
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: "arrow-right"
                                        color: Theme.accentStrong
                                        size: Theme.iconSize
                                    }
                                    ClickArea {
                                        id: returnAction
                                        objectName: "today-continue-action"
                                        label: root.resumePoint ? root.resumePoint.text + " · " + root.resumePoint.title : ""
                                        tip: label
                                        onActivated: WorkContext.open(root.resumePoint)
                                    }
                                }
                                WorkChanges {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    prefix: "today-update-"
                                    updates: root.separateResume ? root.resumeChanges : []
                                    onFollow: change => WorkContext.openChange(change)
                                }
                                // Resume the current task. Actions belong to its profile, not to
                                // whichever board happens to be selected after a profile switch.
                                Rectangle {
                                    id: leadCard
                                    objectName: "today-lead"
                                    visible: root.showLead
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    readonly property var t: root.lead || ({})
                                    readonly property var pr: t.repo && t.repo.pr ? t.repo.pr : null
                                    readonly property string owner: String(root.dayData.owner || "")
                                    readonly property bool own: !!t.id && !root._isOther(t) && !!owner && owner === AppController.activeProfileId
                                    readonly property var step: !own ? ({}) : point && point.step ?
                                        {next:point.step.text, nextId:point.step.id} : t.checklist || ({})
                                    readonly property var review: visible && own && root.activeView && AppController.mrRevision >= 0
                                        ? AppController.reviewTarget(t.id) : ({})
                                    readonly property bool canReview: review.connected === true && review.open === true
                                        && !review.multipleLinks && !!review.url && !!review.ref
                                    readonly property var point: root.sameResume ? root.resumePoint : null
                                    readonly property bool resumeReview: !!point && point.ref.kind === "review"
                                    readonly property bool resumeNote: !!point && point.action === "personal"
                                    readonly property int pad: root.workday && !root.shortWindow ? Theme.sp2xl + Theme.spXs : Theme.spLg
                                    implicitHeight: leadCol.implicitHeight + 2 * leadCard.pad
                                    radius: Theme.radiusXl
                                    color: leadCA.hovered ? Qt.tint(Theme.workFill, Theme.withAlpha(Theme.accent, 0.055)) : Theme.workFill
                                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                    border.width: 1
                                    border.color: Theme.workEdge
                                    FocusRing {
                                        visible: root.leadInPlan && root.cursorVisible && root.cursorKey === root._rowKey({kind:"task", block:leadCard.t})
                                    }
                                    ClickArea {
                                        id: leadCA
                                        label: leadCard.t.title || ""
                                        acceptedButtons: leadCard.own ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton
                                        onContextRequested: if (leadCard.own) root.openTaskMenu(leadCard.t.id)
                                        onActivated: if (leadCard.owner === AppController.activeProfileId) root._openTask(leadCard.t)
                                    }
                                    ColumnLayout {
                                        id: leadCol
                                        anchors.fill: parent
                                        anchors.margins: leadCard.pad
                                        spacing: root.workday && !root.shortWindow ? Theme.sp2xl : Theme.spMd
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: Theme.spSm
                                            TicketSource {
                                                visible: !!provider
                                                provider: leadCard.t.provider || ""
                                            }
                                            StatusRing {
                                                visible: !leadCard.t.provider
                                                category: leadCard.t.category || "prog"
                                            }
                                            ProfileDot { block: leadCard.t }
                                            Text {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                textFormat: Text.PlainText
                                                text: leadCard.t.key || leadCard.t.id || ""
                                                elide: Text.ElideLeft
                                                color: Theme.textMuted
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsSm
                                            }
                                            Text {
                                                objectName: "today-lead-profile"
                                                visible: root._isOther(leadCard.t)
                                                Layout.maximumWidth: leadCard.width * 0.34
                                                elide: Text.ElideRight
                                                textFormat: Text.PlainText
                                                text: leadCard.t.profileName || ""
                                                color: Theme.textMuted
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsSm
                                            }
                                            MrDots {
                                                id: leadDots
                                                objectName: "today-lead-mr"
                                                inspectable: true
                                                onInspectRequested: if (leadCard.own) todayCi.openAt(leadDots, leadCard.t.id)
                                                task: leadCard.own ? AppController.taskById(leadCard.t.id) : null
                                            }
                                            Text {
                                                visible: !leadCard.canReview && !leadDots.visible && !!leadCard.pr && leadCard.pr.number > 0
                                                textFormat: Text.PlainText
                                                text: leadCard.pr ? "#" + leadCard.pr.number : ""
                                                color: Theme.textMuted
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsXs
                                            }
                                            TimerMark { visible: !!leadCard.t.isTiming; task: leadCard.t; withIcon: true }
                                            Icon { visible: !!root.leadDeadline; name: "flag"; color: deadlineLabel.color; size: Theme.fsSm }
                                            Text {
                                                id: deadlineLabel
                                                objectName: "today-lead-deadline"
                                                visible: !!root.leadDeadline
                                                Layout.maximumWidth: leadCard.width * 0.4
                                                wrapMode: Text.Wrap
                                                textFormat: Text.PlainText
                                                text: !root.leadDeadline ? "" : root.leadDeadline.dueHasTime
                                                    ? I18n.t("today.untilTime").arg(root._dueWord(root.leadDeadline.due))
                                                        .arg(I18n.fmtTime(new Date(root.leadDeadline.due)))
                                                    : I18n.t("today.deadlineDate").arg(root._dueWord(root.leadDeadline.due))
                                                color: root._duePassed(root.leadDeadline) ? Theme.signalUrgent : Theme.signalNow
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsSm
                                            }
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            textFormat: Text.PlainText
                                            text: leadCard.t.title || ""
                                            wrapMode: Text.Wrap
                                            maximumLineCount: 3
                                            elide: Text.ElideRight
                                            color: Theme.text
                                            font.family: Theme.fontDisplay
                                            font.pixelSize: root.workday ? Theme.fs2xl : Theme.fsLg
                                            font.weight: Theme.fwHeading
                                        }
                                        DependencyCaption {
                                            objectName: "today-lead-dependencies"
                                            visible: !!summary.waits || !!summary.blocks
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            summary: root.dependencies(leadCard.t)
                                            showShortcut: false
                                            onActivated: {
                                                if (!leadCard.own) return;
                                                if (summary.waits + summary.blocks === 1 && summary.first)
                                                    root.taskClicked(summary.first);
                                                else if (typeof hostWindow?.showTaskDependencies === "function")
                                                    hostWindow.showTaskDependencies(leadCard.t.id);
                                                else root.taskClicked(leadCard.t.id);
                                            }
                                        }
                                        Text {
                                            visible: !!root.leadPlan
                                            textFormat: Text.PlainText
                                            text: !root.leadPlan ? "" : root.leadPlan.block.dayOnly ? I18n.t("today.inPlanToday")
                                                : I18n.t("today.reserved").arg(root._hm(root.leadPlan.start)).arg(root._hm(root.leadPlan.block.end))
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                            font.features: Theme.tabularNums
                                        }
                                        WorkChanges {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            prefix: "today-lead-update-"
                                            updates: root.sameResume ? root.resumeChanges : []
                                            onFollow: change => WorkContext.openChange(change)
                                        }
                                        Text {
                                            id: leadStep
                                            objectName: "today-lead-step"
                                            visible: !!leadCard.step.next
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            textFormat: Text.PlainText
                                            text: (leadCard.step.nextId ? "" : "→  ") + String(leadCard.step.next || "")
                                            wrapMode: Text.Wrap
                                            maximumLineCount: 3
                                            elide: Text.ElideRight
                                            color: stepClick.hovered ? Theme.accentStrong : Theme.text
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsMd
                                            font.weight: Theme.fwTitle
                                            leftPadding: stepMark.visible ? stepMark.width + Theme.spMd : 0
                                            ChecklistMark {
                                                id: stepMark
                                                visible: !!leadCard.step.nextId
                                                border.color: stepClick.hovered ? Theme.accentStrong : Theme.accent
                                                size: Theme.fsLg
                                                anchors.left: parent.left
                                                y: Theme.sp2xs
                                            }
                                            ClickArea {
                                                id: stepClick
                                                objectName: "today-lead-step-check"
                                                enabled: leadStep.visible && !!leadCard.step.nextId
                                                visible: enabled
                                                label: I18n.t("local.card.completeStep").arg(String(leadCard.step.next || ""))
                                                onActivated: if (enabled && leadCard.own)
                                                    AppController.toggleChecklistItem(leadCard.t.id, leadCard.step.nextId)
                                            }
                                        }
                                        Flow {
                                            id: leadActions
                                            visible: leadCard.own
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.preferredHeight: implicitHeight
                                            spacing: Theme.spSm
                                            PillButton {
                                                id: leadContinue
                                                objectName: "today-lead-continue"
                                                visible: !!leadCard.point && leadCard.point.action !== "task"
                                                small: root.shortWindow || !root.workday
                                                primary: true
                                                width: Math.min(implicitWidth, Math.max(0, leadCard.width - 2 * leadCard.pad))
                                                text: leadCard.point ? [leadCard.point.text, leadCard.resumeReview && leadCard.point.ref.id !== leadCard.t.id
                                                    ? leadCard.point.reviewKey : ""].filter(Boolean).join(" · ") : ""
                                                actionHint: leadCard.point ? leadCard.point.text + " · " + leadCard.point.title : ""
                                                onClicked: WorkContext.open(leadCard.point)
                                            }
                                            PillButton {
                                                id: leadFocus
                                                objectName: "today-lead-focus"
                                                small: root.shortWindow || !root.workday
                                                primary: !leadContinue.visible
                                                text: I18n.t(leadCard.t.isTiming ? "today.stopTimer" : "today.startTimer")
                                                leftPadding: Theme.spXl + Theme.fsMd + Theme.spSm
                                                Icon {
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: Theme.spXl
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    size: Theme.fsMd
                                                    color: parent.accentFill ? Theme.textOnAccent : Theme.text
                                                    name: leadCard.t.isTiming ? "pause" : "timer"
                                                }
                                                onClicked: if (leadCard.own) root.toggleTimer(leadCard.t)
                                            }
                                            PillButton {
                                                id: leadNote
                                                objectName: "today-lead-note"
                                                visible: !leadCard.resumeNote
                                                small: root.shortWindow || !root.workday
                                                text: I18n.t("today.myNote")
                                                leftPadding: Theme.spXl + Theme.fsMd + Theme.spSm
                                                Icon {
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: Theme.spXl
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    size: Theme.fsMd
                                                    color: Theme.text
                                                    name: "notebook"
                                                }
                                                onClicked: if (leadCard.own) root.taskNoteRequested(leadCard.t.id, leadCard.owner)
                                            }
                                            PillButton {
                                                id: leadReview
                                                objectName: "today-lead-review"
                                                visible: leadCard.canReview && !leadCard.resumeReview
                                                small: root.shortWindow || !root.workday
                                                text: I18n.t("today.review").arg(leadCard.review.ref || "")
                                                leftPadding: Theme.spMd + reviewSource.width + Theme.spSm
                                                TicketSource {
                                                    id: reviewSource
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: Theme.spMd
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    provider: leadCard.review.provider || ""
                                                    size: Theme.fsSm
                                                }
                                                onClicked: {
                                                    if (!leadCard.own || !leadCard.canReview) return;
                                                    const live = AppController.reviewTarget(leadCard.t.id);
                                                    if (!live.open || !live.connected || live.multipleLinks || live.url !== leadCard.review.url) return;
                                                    root.inboxEntryRequested({ kind: "review", taskId: leadCard.t.id,
                                                        profile: leadCard.owner, url: live.url, roles: ["review"] });
                                                }
                                            }
                                            PillButton {
                                                id: leadDone
                                                objectName: "today-lead-done"
                                                small: root.shortWindow || !root.workday
                                                // Name the destination when it fits. On a short row the
                                                // check keeps the same name for hover and screen readers.
                                                readonly property real room: leadCard.width - 2 * leadCard.pad - leadFocus.implicitWidth - leadActions.spacing
                                                    - (leadCard.resumeNote ? 0 : leadNote.implicitWidth + leadActions.spacing)
                                                    - (leadCard.canReview && !leadCard.resumeReview ? leadReview.implicitWidth + leadActions.spacing : 0)
                                                    - (leadCard.point && leadCard.point.action !== "task" ? leadContinue.implicitWidth + leadActions.spacing : 0)
                                                readonly property bool iconOnly: room < Math.ceil(doneLabel.advanceWidth)
                                                    + 2 * Theme.spXl + Theme.fsSm + Theme.spSm
                                                actionHint: leadCard.own ? IntegrationActivity.completionFor([leadCard.t.id], false) : ""
                                                text: iconOnly ? "" : actionHint
                                                leftPadding: iconOnly ? 0 : Theme.spXl + Theme.fsSm + Theme.spSm
                                                width: iconOnly ? height : implicitWidth
                                                height: iconOnly ? (small ? Theme.chipHSmall : Theme.chipH) : implicitHeight
                                                TextMetrics {
                                                    id: doneLabel
                                                    text: leadDone.actionHint
                                                    font.family: Theme.fontUi
                                                    font.pixelSize: leadDone.small ? Theme.fsSm : Theme.fsMd
                                                }
                                                Icon {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    anchors.left: parent.left
                                                    anchors.leftMargin: leadDone.iconOnly ? Math.floor((parent.width - width) / 2) : Theme.spXl
                                                    name: "check"
                                                    size: Theme.fsSm
                                                    color: Theme.text
                                                }
                                                onClicked: if (leadCard.own) AppController.toggleDone([leadCard.t.id])
                                            }
                                        }
                                    }
                                }
                                // The others in progress, as lines; quiet draws all
                                // of them this way.
                                Repeater {
                                    model: root._ipAll ? root._ipLines : root._ipLines.slice(0, root._ipCap)
                                    delegate: RowLayout {
                                        id: ipRow
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: Theme.spMd
                                        HoverHandler { id: ipHover }
                                        StatusRing {
                                            visible: !root.stacked
                                            size: Theme.statusRingSize - 2
                                            category: ipRow.modelData.category || "prog"
                                        }
                                        ProfileDot { block: ipRow.modelData }
                                        Text {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: ipRow.modelData.title
                                            elide: Text.ElideRight
                                            color: ipHover.hovered ? Theme.accentStrong : Theme.text
                                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsMd
                                            ClickArea { label: parent.text; onActivated: root._openTask(ipRow.modelData) }
                                        }
                                        MrDots {
                                            id: progressDots
                                            objectName: "today-inprogress-mr"
                                            inspectable: true
                                            onInspectRequested: todayCi.openAt(progressDots, ipRow.modelData.id)
                                            task: !root._isOther(ipRow.modelData) && ipRow.modelData.id ? AppController.taskById(ipRow.modelData.id) : null
                                        }
                                        // Whose it is, when it is another profile's (A1-17).
                                        Text {
                                            objectName: "today-inprogress-profile"
                                            visible: root._isOther(ipRow.modelData)
                                            Layout.maximumWidth: Theme.px(120)
                                            textFormat: Text.PlainText
                                            text: ipRow.modelData.profileName || ""
                                            elide: Text.ElideRight
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                        }
                                        TimerMark { visible: !!ipRow.modelData.isTiming; task: ipRow.modelData }
                                    }
                                }
                                // The rest on request: eighty lines pushed the deadlines
                                // off the screen (EYES-3).
                                Text {
                                    objectName: "today-inprogress-more"
                                    visible: !root.leadInPlan && !root._ipAll && root._ipLines.length > root._ipCap
                                    textFormat: Text.PlainText
                                    text: I18n.t("week.more").arg(root._ipLines.length - root._ipCap)
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    ClickArea { label: parent.text; onActivated: root._ipAll = true }
                                }
                            }
                        }

                        ColumnLayout {
                            id: workPlan
                            visible: root.workday
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: Theme.spSm
                            RowLayout {
                                Layout.fillWidth: true
                                SideHead {
                                    text: I18n.t("today.plan")
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    elide: Text.ElideRight
                                }
                                PillButton {
                                    objectName: "today-plan-add"
                                    visible: !root.planEditing && !(planList.footerItem && planList.footerItem.visible)
                                    small: true
                                    text: "+ " + I18n.t("common.add")
                                    onClicked: root.focusPlanInput()
                                }
                            }
                            PillButton {
                                objectName: "today-plan-unfinished-more"
                                visible: root.unfinished.length > 3
                                small: true
                                text: root.showAllUnfinished ? I18n.t("today.unfinishedFewer")
                                                            : I18n.t("today.unfinishedAll").arg(root.unfinished.length)
                                onClicked: root.showAllUnfinished = !root.showAllUnfinished
                            }
                            ListView {
                                id: planList
                                objectName: "today-plan"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredHeight: Math.min(contentHeight, Math.max(Theme.px(220), sideFlick.height * 0.53))
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                interactive: contentHeight > height + 1
                                model: root.planRows
                                delegate: DayRow {}
                                footer: root.workday ? inlineComposer : null
                                QQC.ScrollBar.vertical: ThinScrollBar {}
                            }
                        }

                        ColumnLayout {
                            objectName: "today-inbox"
                            visible: root.dayInbox.length > 0
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: Theme.spXs
                            RowLayout {
                                Layout.fillWidth: true
                                SideHead {
                                    text: I18n.t("eventLog.tab.inbox")
                                    Layout.fillWidth: true
                                }
                                PillButton {
                                    objectName: "today-inbox-open"
                                    small: true
                                    text: I18n.t("today.allInbox")
                                    onClicked: root.inboxRequested()
                                }
                            }
                            Repeater {
                                model: root.dayInbox
                                delegate: Rectangle {
                                    id: eventRow
                                    required property var modelData
                                    objectName: "today-inbox-entry-" + modelData.id
                                    readonly property bool ci: modelData.kind === "ci"
                                    readonly property string reason: WorkContext.inboxReason(modelData, false)
                                    readonly property string action: I18n.t(ci ? "today.openCi" : modelData.kind === "review"
                                        ? "today.openReview" : modelData.kind === "thread" ? "today.openThread" : "today.openComments")
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    implicitHeight: eventLine.implicitHeight + 2 * Theme.spMd
                                    color: eventCA.hovered ? Theme.surfaceCardHover : "transparent"
                                    radius: Theme.radiusMd
                                    ClickArea {
                                        id: eventCA
                                        label: eventRow.action + " · " + eventTitle.text
                                        onActivated: root.openDayEntry(eventRow.modelData)
                                    }
                                    RowLayout {
                                        id: eventLine
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        spacing: Theme.spMd
                                        TicketSource { provider: eventRow.modelData.provider || "" }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: Theme.spXs
                                            Text {
                                                id: eventTitle
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                textFormat: Text.PlainText
                                                text: eventRow.modelData.title || eventRow.reason
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsMd
                                                font.weight: Theme.fwTitle
                                                color: Theme.text
                                                elide: Text.ElideRight
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                textFormat: Text.PlainText
                                                text: [eventRow.modelData.title ? eventRow.reason : "",
                                                    eventRow.modelData.ref || eventRow.modelData.place || eventRow.modelData.taskId]
                                                    .filter(Boolean).join(" · ")
                                                font.family: Theme.fontUi
                                                font.pixelSize: Theme.fsSm
                                                color: eventRow.ci && eventRow.modelData.state === "failed" ? Theme.signalUrgent : Theme.textMuted
                                                elide: Text.ElideMiddle
                                            }
                                        }
                                        PillButton {
                                            small: true
                                            text: eventRow.action
                                            onClicked: root.openDayEntry(eventRow.modelData)
                                        }
                                    }
                                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.border }
                                }
                            }
                        }

                        // Deadlines; overdue visibly surfaced above today's due tasks.
                        ColumnLayout {
                            id: deadlinesCol
                            objectName: "today-deadlines"
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: root.stacked && !root.veryNarrow ? Theme.px(280) : -1
                            Layout.fillWidth: true
                            // Shown while either tab has something, so an empty
                            // tab is never a dead end: the other one is a Tab away.
                            visible: Workspace.todayWidgetVisible("deadlines") && ((root.dayData.deadlines || []).length > (root.leadDeadline ? 1 : 0) || (root.dayData.overdue || []).length > 0)
                            spacing: root.cards ? 0 : Theme.spSm
                            Accessible.role: Accessible.Grouping
                            Accessible.name: I18n.t("today.deadlines")
                            // The heading is the two tabs; in "Ближайшие" the
                            // horizon beside them opens its choices. Wraps in a
                            // narrow column instead of clipping.
                            Flow {
                                Layout.fillWidth: true
                                Layout.bottomMargin: root.cards ? Theme.spXs : 0
                                spacing: Theme.spMd
                                Repeater {
                                    model: [
                                        { id: "today", label: I18n.t("today.q.dueToday") },
                                        { id: "upcoming", label: I18n.t("today.dl.upcoming") }
                                    ]
                                    delegate: Item {
                                        id: dlTabItem
                                        required property var modelData
                                        readonly property bool on: root.dlTab === dlTabItem.modelData.id
                                        objectName: "today-deadlines-tab-" + dlTabItem.modelData.id
                                        implicitWidth: dlTabText.implicitWidth
                                        implicitHeight: dlTabText.implicitHeight + Theme.spXs
                                        SideHead {
                                            id: dlTabText
                                            text: dlTabItem.modelData.label
                                            color: dlTabItem.on ? Theme.text : Theme.textDim
                                        }
                                        CursorBar {
                                            anchors.left: dlTabText.left
                                            anchors.bottom: parent.bottom
                                            full: true
                                            target: dlTabText
                                            shown: dlTabItem.on
                                        }
                                        ClickArea {
                                            label: dlTabItem.modelData.label
                                            role: Accessible.PageTab
                                            checkable: true
                                            checked: dlTabItem.on
                                            onActivated: root.setDeadlinesTab(dlTabItem.modelData.id)
                                        }
                                    }
                                }
                                Item {
                                    id: horizonBtn
                                    objectName: "today-deadlines-horizon"
                                    visible: root.dlTab === "upcoming"
                                    implicitWidth: horizonRow.implicitWidth
                                    implicitHeight: horizonRow.implicitHeight + Theme.spXs
                                    Row {
                                        id: horizonRow
                                        spacing: Theme.sp2xs
                                        Text {
                                            textFormat: Text.PlainText
                                            text: root.horizonLabel(root.dlHorizon)
                                            color: Theme.textDim
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                            font.underline: horizonCA.hovered
                                        }
                                        Icon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            name: "chevron-down"
                                            size: Theme.fsSm
                                            color: Theme.textDim
                                        }
                                    }
                                    ClickArea {
                                        id: horizonCA
                                        label: I18n.t("settings.cal.deadlineHorizon") + ": " + root.horizonLabel(root.dlHorizon)
                                        onActivated: horizonMenu.popup(horizonBtn, 0, horizonBtn.height)
                                    }
                                    AppMenu {
                                        id: horizonMenu
                                        objectName: "today-deadlines-horizon-menu"
                                        Instantiator {
                                            model: AppController.deadlineHorizonChoices()
                                            delegate: AppMenuItem {
                                                id: horizonItem
                                                required property var modelData
                                                objectName: "today-horizon-" + horizonItem.modelData
                                                text: root.horizonLabel(horizonItem.modelData)
                                                marked: Number(horizonItem.modelData) === root.dlHorizon
                                                onTriggered: root.setDeadlineHorizon(horizonItem.modelData)
                                            }
                                            onObjectAdded: (index, object) => horizonMenu.insertItem(index, object)
                                            onObjectRemoved: (index, object) => horizonMenu.removeItem(object)
                                        }
                                    }
                                }
                            }
                            // Overdue count link (opens full filter) + top 3 overdue items clickable.
                            Text {
                                objectName: "today-overdue"
                                Layout.bottomMargin: root.cards ? Theme.spXs : 0
                                visible: (root.dayData.overdue || []).length > 0
                                textFormat: Text.PlainText
                                text: (Style.urgency ? I18n.count((root.dayData.overdue || []).length, "today.n.overdue")
                                                     : I18n.t("today.overdueQuiet").arg((root.dayData.overdue || []).length))
                                      + (root.cards ? " →" : "")
                                color: Style.urgency ? Theme.signalUrgent : Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.weight: Style.urgency ? Theme.fwTitle : Theme.fwBody
                                font.underline: odCA.hovered
                                ClickArea { id: odCA; label: parent.text; onActivated: root.overdueRequested() }
                            }
                            Repeater {
                                model: root.cards && !root.stacked ? (root.dayData.overdue || []).slice(0, 3) : []
                                delegate: TaskLine {
                                    id: odTaskRow
                                    required property var modelData
                                    task: odTaskRow.modelData
                                    sub: [odTaskRow.modelData.key || odTaskRow.modelData.id, String(odTaskRow.modelData.priority || "").toUpperCase()]
                                         .filter(s => s.length > 0).join(" · ")
                                    when: odTaskRow.modelData.due ? I18n.fmtDate(new Date(odTaskRow.modelData.due), "dayMonth") : ""
                                    whenSignal: true
                                }
                            }
                            Text {
                                objectName: "today-deadlines-empty"
                                visible: root.deadlines.length === 0
                                textFormat: Text.PlainText
                                text: I18n.t(root.dlTab === "upcoming" ? "today.dl.noneUpcoming" : "today.dl.noneToday")
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                            Repeater {
                                // Capped like the work in progress: thousands of rows
                                // froze the day on every change (DATA-11, EYES-3).
                                model: root.dlRows
                                delegate: ColumnLayout {
                                    id: dlRow
                                    required property var modelData
                                    readonly property bool isDay: dlRow.modelData.kind === "day"
                                    readonly property var t: dlRow.modelData.task || ({})
                                    Layout.fillWidth: true
                                    spacing: 0
                                    // A day's heading (Q-List): the name, then the date dim.
                                    Row {
                                        objectName: "today-deadlines-day"
                                        visible: dlRow.isDay
                                        topPadding: Theme.spSm
                                        spacing: Theme.spSm
                                        Accessible.role: Accessible.Heading
                                        Accessible.name: dayTitle.text + " " + daySub.text
                                        Text {
                                            id: dayTitle
                                            textFormat: Text.PlainText
                                            text: dlRow.isDay ? root.dueDayTitle(dlRow.modelData.day) : ""
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsSm
                                            font.weight: Theme.fwTitle
                                        }
                                        Text {
                                            id: daySub
                                            textFormat: Text.PlainText
                                            text: dlRow.isDay ? root.dueDaySub(dlRow.modelData.day) : ""
                                            color: Theme.textDim
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsXs
                                        }
                                    }
                                    TaskLine {
                                        objectName: "today-deadlines-task"
                                        visible: !dlRow.isDay
                                        task: dlRow.t
                                        sub: {
                                            const t = dlRow.t;
                                            const p = [];
                                            if (root.cards) p.push(t.key || t.id);
                                            // "заблокировано — ждёт ответа: Олег" (R3-002)
                                            const w = t.waiting ? I18n.t("today.waitingOn").arg(t.waiting) : "";
                                            const blocked = t.category === "blocked";
                                            if (blocked && root.cards) p.push(I18n.t("today.blocked") + (w ? " — " + w : ""));
                                            else if (w) p.push(w);
                                            else if (blocked) p.push(I18n.t("today.blocked"));
                                            if (root.cards && String(t.priority || "").length > 0) p.push(String(t.priority).toUpperCase());
                                            if (t.profileName) p.push(t.profileName);
                                            return root.stacked ? "" : p.join(" · ");
                                        }
                                        // A timed deadline always says when. A future hour today is not overdue.
                                        when: dlRow.isDay ? "" : dlRow.t.dueHasTime ? I18n.fmtTime(new Date(dlRow.t.due))
                                            : root.dlTab === "upcoming" || root.isToday ? "" : root._dueWord(dlRow.t.due)
                                        whenSignal: !dlRow.isDay && root._duePassed(dlRow.t)
                                    }
                                }
                            }
                            Text {
                                objectName: "today-deadlines-more"
                                visible: root.dlHidden > 0
                                textFormat: Text.PlainText
                                text: I18n.t("week.more").arg(root.dlHidden)
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                font.underline: dlMoreCA.hovered
                                ClickArea {
                                    id: dlMoreCA
                                    label: parent.text
                                    role: Accessible.Link
                                    onActivated: root.deadlinesRequested(root.deadlinesQuery())
                                }
                            }
                        }

                        // Whom to write. Folded in the quiet style (DG-013,
                        // DG-015) while anyone is on it; with nobody, the heading
                        // and the add link stay, so there is a way in from Today.
                        ColumnLayout {
                            id: peopleBox
                            objectName: "today-people"
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: root.stacked && !root.veryNarrow ? Theme.px(280) : -1
                            Layout.fillWidth: true
                            visible: Workspace.todayWidgetVisible("people") && Style.todayExtras !== "hidden"
                            spacing: root.cards ? 0 : Theme.spSm
                            property bool open: Style.todayExtras === "open" && !root.stacked
                            readonly property var duplicateNames: {
                                const seen = new Set(), duplicate = new Set();
                                for (const p of root.people) {
                                    if (seen.has(p.name)) duplicate.add(p.name);
                                    seen.add(p.name);
                                }
                                return duplicate;
                            }
                            readonly property bool folding: !root.cards && root.people.length > 0
                            readonly property bool shown: peopleBox.open || !peopleBox.folding
                            // Bold: a heading. Quiet: "▸ Кому написать · 2".
                            SideHead {
                                visible: !peopleBox.folding
                                Layout.bottomMargin: Theme.spXs
                                text: I18n.t("today.people")
                            }
                            Item {
                                visible: peopleBox.folding
                                Layout.fillWidth: true
                                implicitHeight: foldRow.implicitHeight
                                Row {
                                    id: foldRow
                                    spacing: Theme.spSm
                                    Icon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: peopleBox.open ? "chevron-down" : "chevron-right"
                                        size: Theme.fsSm
                                        color: Theme.textDim
                                    }
                                    Text {
                                        textFormat: Text.PlainText
                                        text: I18n.t("today.people") + " · " + root.people.length
                                        color: Theme.textDim
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                    }
                                }
                                ClickArea {
                                    objectName: "today-people-fold"
                                    label: I18n.t("today.people")
                                    checkable: true
                                    checked: peopleBox.open
                                    onActivated: peopleBox.open = !peopleBox.open
                                }
                            }
                            Repeater {
                                model: peopleBox.shown ? root.people : []
                                delegate: RowLayout {
                                    id: pr
                                    required property var modelData
                                    readonly property string displayName: modelData.name + (peopleBox.duplicateNames.has(modelData.name) ? " · @" + modelData.id : "")
                                    readonly property string wroteText: I18n.t(modelData.replyOwed ? "people.answered" : "today.wrote")
                                    Layout.fillWidth: true
                                    Layout.topMargin: root.cards ? Theme.spSm : 0
                                    Layout.bottomMargin: root.cards ? Theme.spSm : 0
                                    spacing: Theme.spMd
                                    TapHandler {
                                        objectName: "today-person-menu-tap"
                                        acceptedButtons: Qt.RightButton
                                        onTapped: personMenu.openFor(pr.modelData)
                                    }
                                    Rectangle {
                                        visible: root.cards
                                        implicitWidth: Theme.px(28); implicitHeight: Theme.px(28)
                                        radius: width / 2
                                        color: Theme.panel3
                                        Text {
                                            anchors.centerIn: parent
                                            textFormat: Text.PlainText
                                            text: String(pr.modelData.name).split(/\s+/).map(w => w.charAt(0)).join("").slice(0, 2).toUpperCase()
                                            color: Theme.textMuted
                                            font.family: Theme.fontUi
                                            font.pixelSize: Theme.fsXs
                                            font.weight: Theme.fwHeading
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.cards
                                            ? "<b>" + PlainText._esc(pr.displayName) + "</b>" + (pr.modelData.question ? " <font color=\"" + Theme.textMuted + "\">— " + PlainText._esc(pr.modelData.question) + "</font>" : "")
                                            : pr.displayName + (pr.modelData.question ? " — " + pr.modelData.question : "")
                                        textFormat: root.cards ? Text.StyledText : Text.PlainText
                                        elide: Text.ElideRight
                                        color: root.cards ? Theme.text : Theme.textMuted
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsMd
                                        ClickArea {
                                            objectName: "today-person-open"
                                            label: [pr.displayName, pr.modelData.question].filter(Boolean).join(" — ")
                                            tip: label
                                            Keys.onShortcutOverride: e => { if (personMenu.menuKey(e)) e.accepted = true; }
                                            Keys.onPressed: e => {
                                                if (!personMenu.menuKey(e)) return;
                                                e.accepted = true;
                                                if (!e.isAutoRepeat) personMenu.openFor(pr.modelData, pr);
                                            }
                                            onActivated: root.peopleRequested(pr.modelData.id)
                                        }
                                    }
                                    // "Написал": an outlined button in bold, a
                                    // text link in quiet.
                                    PillButton {
                                        objectName: "today-wrote"
                                        visible: root.cards
                                        text: pr.wroteText
                                        onClicked: AppController.setPersonState(pr.modelData.id, "pinged")
                                    }
                                    Text {
                                        objectName: "today-wrote-link"
                                        visible: !root.cards
                                        textFormat: Text.PlainText
                                        text: pr.modelData.replyOwed ? pr.wroteText : I18n.t("today.q.wrote")
                                        color: wroteCA.hovered ? Theme.text : Theme.textDim
                                        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsSm
                                        font.underline: true
                                        ClickArea { id: wroteCA; label: pr.wroteText; onActivated: AppController.setPersonState(pr.modelData.id, "pinged") }
                                    }
                                }
                            }
                            Text {
                                objectName: "today-person-add"
                                visible: peopleBox.shown
                                Layout.topMargin: root.cards && root.people.length > 0 ? Theme.spSm : 0
                                textFormat: Text.PlainText
                                text: I18n.t("people.add")
                                color: addCA.hovered ? Theme.text : Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                                ClickArea { id: addCA; label: I18n.t("people.add"); onActivated: root.personAddRequested() }
                            }
                        }

                        // The footer (DG-015): tasks without a date (bold), and
                        // the week's recap on its last working day (APP-211,
                        // owner: both styles).
                        FooterLink {
                            id: undatedFooter
                            objectName: "today-undated"
                            // Quiet shows it too while the cursor is on it (A1-2).
                            visible: !emptyUndated.firstLocal && Workspace.todayWidgetVisible("undated")
                                && (root.cards || root.cursorKey === "undated" && root.cursorVisible) && (root.dayData.undated || 0) > 0
                            FocusRing {
                                objectName: "today-undated-cursor"
                                visible: root.cursorVisible && root.cursorKey === "undated"
                            }
                            text: I18n.t("today.undatedLook").arg(I18n.count(root.dayData.undated || 0, "today.n.undated"))
                            onActivated: root.undatedRequested()
                        }
                        FooterLink {
                            objectName: "today-recap"
                            visible: root.dayData.recapDay === true
                            divider: root.cards && !((root.dayData.undated || 0) > 0)
                            text: I18n.t("today.recap")
                            onActivated: root.recapRequested()
                        }
                        // Optional Studio widgets (hidden by default)
                        ColumnLayout {
                            id: scratchpadCol
                            objectName: "today-ws-scratchpad"
                            visible: Workspace.todayWidgetVisible("scratchpad")
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            SideHead { text: I18n.t("ws.today.w.scratchpad") }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: Theme.px(96)
                                radius: Theme.radiusMd
                                color: Theme.panel2
                                border.width: 1
                                border.color: Theme.border
                                QQC.TextArea {
                                    selectByMouse: true
                                    id: scratchArea
                                    Keys.onPressed: (event) => { DesktopKeys.atEdge(scratchArea, event); }
                                    QQC.ContextMenu.menu: TextEditMenu { editor: scratchArea }
                                    anchors.fill: parent
                                    anchors.margins: Theme.spXs
                                    wrapMode: TextEdit.Wrap
                                    placeholderText: I18n.t("companion.scratchpad.hint")
                                    color: Theme.text
                                    placeholderTextColor: Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsSm
                                    background: null
                                    objectName: "today-scratchpad-input"
                                    ScratchpadBinding { id: scratchBinding; editor: scratchArea }
                                    Component.onDestruction: scratchBinding.flush()
                                }
                            }
                        }
                        ColumnLayout {
                            id: waitsCol
                            objectName: "today-ws-waits"
                            visible: Workspace.todayWidgetVisible("waits")
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            SideHead { text: I18n.t("ws.today.w.waits") }
                            Loader {
                                Layout.fillWidth: true
                                active: waitsCol.visible
                                sourceComponent: SidebarWaits {
                                    inPopover: true
                                    expandable: true
                                    limit: 5
                                    cardX: -Theme.px(300) - Theme.sp2xl
                                    onTaskRequested: id => root.taskClicked(id)
                                }
                            }
                        }
                        ColumnLayout {
                            id: pulseCol
                            objectName: "today-ws-pulse"
                            visible: Workspace.todayWidgetVisible("pulse")
                            Layout.fillWidth: true
                            spacing: Theme.spXs
                            SideHead { text: I18n.t("ws.today.w.pulse") }
                            Text {
                                textFormat: Text.PlainText
                                text: root.inProgress.length + " " + I18n.t("ws.pulse.active").toLowerCase()
                                      + " · " + root.deadlines.length + " " + I18n.t("ws.today.w.deadlines").toLowerCase()
                                color: Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: Theme.fsSm
                            }
                        }

                        Item { visible: !root.stacked; Layout.fillHeight: true }
                    }

                    // Edit Mode click-to-select + ПКМ highlight overlays for side sections
                    EditSectionOverlay { targetItem: progressSlot; blockId: "inProgress" }
                    EditSectionOverlay { targetItem: deadlinesCol;  blockId: "deadlines" }
                    EditSectionOverlay { targetItem: peopleBox;     blockId: "people" }
                    EditSectionOverlay { targetItem: undatedFooter; blockId: "undated" }
                    EditSectionOverlay { targetItem: scratchpadCol; blockId: "scratchpad" }
                    EditSectionOverlay { targetItem: waitsCol;      blockId: "waits" }
                    EditSectionOverlay { targetItem: pulseCol;      blockId: "pulse" }
                    }
                }
                // Quiet: the side stands right after the day (max 680 px), the
                // rest of the width stays empty (H2-Today-Calm).
                Item {
                    visible: !root._oneCol && root.plain && Workspace.todayShowTimeline && !root._reversed
                    Layout.row: 0
                    Layout.column: 2
                }
            }
        }
    }

    // Edit Mode overlay for Day Timeline (sits directly inside GridLayout coords mapped to root)
    EditSectionOverlay {
        id: timelineEditOverlay
        targetItem: dayCol
        blockId: "timeline"
        parent: dayViewport.contentItem
        x: dayGrid.x + dayCol.x - 10
        y: dayGrid.y + dayCol.y - 6
        width: dayCol.width + 16
        height: dayCol.height + 12
        visible: Workspace.editMode && dayGrid.visible && dayCol.visible
        z: 60
    }

    AppMenu {
        id: todayEditMenu
        objectName: "ws-today-context-menu"
        property string blockId: ""
        AppMenuItem {
            text: I18n.t("ws.menu.configureBlock")
            onTriggered: Workspace.selectTarget("today:" + todayEditMenu.blockId)
        }
        AppMenuItem {
            text: I18n.t("ws.menu.hideBlock")
            onTriggered: {
                if (todayEditMenu.blockId === "timeline") Workspace.setTodayShowTimeline(false);
                else Workspace.toggleTodayWidget(todayEditMenu.blockId);
            }
        }
        AppMenuItem {
            visible: todayEditMenu.blockId !== "timeline"
            text: I18n.t("ws.insp.moveUp")
            onTriggered: Workspace.moveTodayWidget(todayEditMenu.blockId, -1)
        }
        AppMenuItem {
            visible: todayEditMenu.blockId !== "timeline"
            text: I18n.t("ws.insp.moveDown")
            onTriggered: Workspace.moveTodayWidget(todayEditMenu.blockId, 1)
        }
        AppMenuSeparator {}
        AppMenuItem {
            text: I18n.t("ws.screen.convertToday")
            onTriggered: Workspace.setTodayCanvasMode(true)
        }
    }

    component EditSectionOverlay: Rectangle {
        id: eso
        property Item targetItem: null
        property string blockId: ""
        readonly property bool selected: Workspace.editMode && Workspace.selectedTarget === ("today:" + eso.blockId)

        objectName: "today-edit-box-" + eso.blockId
        visible: Workspace.editMode && !!(eso.targetItem && eso.targetItem.visible)
        x: eso.targetItem ? eso.targetItem.x - 4 : 0
        y: eso.targetItem ? eso.targetItem.y - 4 : 0
        width: eso.targetItem ? eso.targetItem.width + 8 : 0
        height: eso.targetItem ? eso.targetItem.height + 8 : 0
        z: 50
        radius: Theme.radiusLg
        color: eso.selected
            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.08)
            : (esoMA.containsMouse ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.04) : "transparent")
        border.width: eso.selected ? 2 : 1
        border.color: eso.selected ? Theme.accent : (esoMA.containsMouse ? Theme.borderStrong : Qt.rgba(Theme.borderStrong.r, Theme.borderStrong.g, Theme.borderStrong.b, 0.55))

        Rectangle {
            visible: eso.selected || esoMA.containsMouse
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Theme.sp2xs
            implicitWidth: esoLbl.implicitWidth + Theme.spSm
            implicitHeight: esoLbl.implicitHeight + 4
            radius: Theme.radiusSm
            color: eso.selected ? Theme.accent : Theme.panel
            border.width: eso.selected ? 0 : 1
            border.color: Theme.border
            Text {
                id: esoLbl
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: I18n.t("ws.today.w." + eso.blockId)
                color: eso.selected ? Theme.textOnAccent : Theme.textMuted
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
                font.weight: Theme.fwTitle
            }
        }

        MouseArea {
            id: esoMA
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: (m) => {
                Workspace.selectTarget("today:" + eso.blockId);
                if (m.button === Qt.RightButton) {
                    todayEditMenu.blockId = eso.blockId;
                    todayEditMenu.popup(eso, m.x, m.y);
                }
            }
        }
    }

    function _step(n) {
        const d = root.day;
        AppController.selectedDate = new Date(d.getFullYear(), d.getMonth(), d.getDate() + n);
    }
    // Opened, the day shows "now" (A2-10): from the top when the rows above
    // it fit on the screen with it, so the untimed ones planned for the day
    // are not scrolled away; else centred on it, a whole row at the top
    // (EYES-5), and "N more above" says what is up there.
    function _revealNow() {
        for (let i = 0; i < root.agendaRows.length; i++) {
            // A meeting going on is "now" while it lasts.
            const r = root.agendaRows[i];
            if (r.kind !== "now" && !(r.kind === "meeting" && r.block.ongoing)) continue;
            dayList.positionViewAtBeginning();
            dayList.forceLayout();
            const it = dayList.itemAtIndex(i);
            if (it && it.y + it.height - dayList.originY <= dayList.height) return;
            dayList.positionViewAtIndex(i, ListView.Center);
            root._snapTopRow();
            return;
        }
    }
    function _snapTopRow() {
        const top = dayList.itemAt(dayList.width / 2, dayList.contentY + 1);
        if (top && top.y < dayList.contentY - 0.5) dayList.contentY = Math.max(dayList.originY, top.y);
    }
    // The meetings and tasks above the visible part of the day.
    readonly property int hiddenAbove: {
        const y = dayList.contentY;
        if (y <= dayList.originY + 0.5 || dayList.count === 0) return 0;
        let n = 0;
        for (let i = 0; i < root.agendaRows.length; i++) {
            const r = root.agendaRows[i];
            if (r.kind !== "meeting" && r.kind !== "task" && r.kind !== "allday") continue;
            const it = dayList.itemAtIndex(i);
            if (!it || it.y < y - 0.5) n++;
            else break;
        }
        return n;
    }
    // ‹ ›: a box in bold, a bare chevron in quiet.
    component NavBtn: Rectangle {
        id: nb
        property string icon: ""
        property string label: ""
        property string shortcutId: ""
        signal activated()
        implicitWidth: Theme.chipH; implicitHeight: Theme.chipH
        radius: Theme.radiusMd
        color: nbCA.hovered && !root.plain ? Theme.panel2 : "transparent"
        Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        border.color: Theme.border
        border.width: root.plain ? 0 : 1
        Icon {
            anchors.centerIn: parent
            name: nb.icon
            size: Theme.fsMd
            color: root.plain && !nbCA.hovered ? Theme.textDim : Theme.textMuted
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        ClickArea { id: nbCA; label: nb.label; shortcutId: nb.shortcutId; onActivated: nb.activated() }
    }

    // Another profile's row (A1-17): a dot in that profile's colour before
    // the title; its name is in the caption.
    component ProfileDot: Rectangle {
        property var block: ({})
        visible: root._isOther(block)
        Layout.alignment: Qt.AlignVCenter
        implicitWidth: Theme.spSm
        implicitHeight: Theme.spSm
        radius: width / 2
        color: block && block.profileColor ? block.profileColor : Theme.textDim
    }

    // Reading today's note must not create one, change the selected note,
    // or search the vault every time a task changes or the clock ticks.
    property string dailyExcerpt: ""
    readonly property bool readsDaily: root.workday && root.activeView
    function updateDailyPreview() {
        root.dailyExcerpt = "";
        if (!root.readsDaily) return;
        const title = Qt.formatDate(AppController.today, "yyyy-MM-dd");
        const hit = AppController.resolveNoteLink("daily/" + title, false);
        if (hit.kind !== "note" || hit.title !== title) return;
        const notes = AppController.notes;
        const row = notes.indexOfId(hit.noteId);
        if (row < 0) return;
        const idx = notes.index(row, 0);
        if (notes.data(idx, notes.roleOf("folder")) !== "daily") return;
        root.dailyExcerpt = PlainText.plain(notes.data(idx, notes.roleOf("excerpt")) || "", 320);
    }
    onReadsDailyChanged: Qt.callLater(root.updateDailyPreview)
    Connections {
        target: AppController.notes
        enabled: root.readsDaily
        function onRowsInserted() { Qt.callLater(root.updateDailyPreview); }
        function onRowsRemoved() { Qt.callLater(root.updateDailyPreview); }
        function onModelReset() { Qt.callLater(root.updateDailyPreview); }
        function onDataChanged() { Qt.callLater(root.updateDailyPreview); }
    }
    Component {
        id: dailyPreview
        Item {
            width: ListView.view.width
            height: dailyColumn.implicitHeight + Theme.sp3xl
            visible: height > 0
            ColumnLayout {
                id: dailyColumn
                width: parent.width
                y: Theme.sp3xl
                spacing: Theme.spMd
                RowLayout {
                    Layout.fillWidth: true
                    SideHead { text: I18n.t("today.dailyNote"); Layout.fillWidth: true }
                    Icon { name: "notebook"; size: Theme.fsMd; color: Theme.textMuted }
                }
                Rectangle {
                    objectName: "today-daily-preview"
                    Layout.fillWidth: true
                    color: excerptArea.hovered ? Theme.surfaceCardHover : Theme.panel2
                    radius: Theme.radiusLg
                    implicitHeight: excerptText.implicitHeight + 2 * Theme.sp2xl
                    ColumnLayout {
                        id: excerptText
                        anchors.fill: parent
                        anchors.margins: Theme.sp2xl
                        spacing: Theme.spMd
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            textFormat: Text.PlainText
                            text: root.dailyExcerpt || I18n.t("today.dailyPrompt")
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            color: Theme.text
                            wrapMode: Text.Wrap
                            maximumLineCount: 4
                            elide: Text.ElideRight
                        }
                        Text {
                            text: root.dailyExcerpt ? I18n.t("today.openDaily") : I18n.t("today.addDaily")
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.weight: Theme.fwHeading
                            color: Theme.accentStrong
                        }
                    }
                    ClickArea {
                        id: excerptArea
                        label: root.dailyExcerpt ? I18n.t("today.openDaily") : I18n.t("today.addDaily")
                        showTip: false
                        onActivated: root.dailyNoteRequested()
                    }
                }
            }
        }
    }

    Component {
        id: inlineComposer
        Item {
            width: ListView.view.width
            height: visible ? inlineAddBox.implicitHeight + Theme.spLg : 0
            visible: !root.firstRun && (!root.workday || root.planEditing || !root.planRows.length || !!inlineAddInput.text)
            Connections {
                target: root
                function onFocusInlineAddRequested() { root.planEditing = true; inlineAddInput.forceActiveFocus(); }
            }
            Rectangle {
                id: inlineAddBox
                objectName: "today-inline-add-box"
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: Theme.spMd
                implicitHeight: Theme.px(root.emptyPlan ? 42 : 34)
                radius: Theme.radiusMd
                color: root.emptyPlan && Style.fills ? Theme.workFill
                    : inlineAddInput.activeFocus ? Theme.bg2 : (Style.fills ? Theme.panel : "transparent")
                border.width: 1
                border.color: inlineAddInput.activeFocus && AppController.keyboardNavigation ? Theme.focusRing
                    : root.emptyPlan && Style.fills ? Theme.workEdge : Theme.border
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                    spacing: Theme.spSm
                    Text {
                        textFormat: Text.PlainText
                        text: "+"
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                    }
                    DesktopField {
                        id: inlineAddInput
                        objectName: "today-inline-add"
                        readonly property string owner: AppController.activeProfileId
                        readonly property string draftKey: "today/" + Qt.formatDate(root.day, "yyyy-MM-dd")
                        property bool loading: true
                        function restore() {
                            loading = true;
                            text = owner ? (AppController.captureDraftFor(owner, draftKey).text || "") : "";
                            loading = false;
                        }
                        Component.onCompleted: restore()
                        onOwnerChanged: if (!loading) restore()
                        onDraftKeyChanged: if (!loading) restore()
                        onTextChanged: if (!loading && owner)
                            AppController.saveCaptureDraft(owner, text.trim().length ? {text:text} : {}, draftKey)
                        Accessible.name: placeholderText
                        Layout.fillWidth: true
                        background: Item {}
                        color: Theme.text
                        placeholderText: I18n.t(root.workday ? "today.addToPlan" : "today.quickAdd")
                        onActiveFocusChanged: if (!activeFocus) root.planEditing = false
                        placeholderTextColor: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                        selectByMouse: true
                        Keys.onEscapePressed: (e) => {
                            e.accepted = true;
                            inlineAddInput.focus = false;
                            root.planEditing = false;
                            root.forceActiveFocus();
                        }
                        Keys.onPressed: (e) => {
                            if (e.isAutoRepeat && (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)) e.accepted = true;
                        }
                        onAccepted: {
                            const raw = inlineAddInput.text.trim();
                            if (raw.length === 0) return;
                            const draft = AppController.quickTaskDraft(raw, root.day);
                            if (String(draft.title || "").trim().length === 0) {
                                AppController.showToast(I18n.t("quick.hint.empty"));
                                return;
                            }
                            if (!draft.scheduledAt || isNaN(new Date(draft.scheduledAt).getTime())) {
                                draft.scheduledAt = new Date(root.day.getFullYear(), root.day.getMonth(), root.day.getDate());
                                draft.scheduledHasTime = false;
                            }
                            if (AppController.saveCapturedTask(draft, {})) {
                                inlineAddInput.text = "";
                                if (root.workday) {
                                    root.planEditing = false;
                                    root.forceActiveFocus();
                                }
                                root._rev++;
                                root.firstTaskCreated(draft.id);
                            }
                        }
                    }
                }
            }
        }
    }

    // A heading on the side: the bold section title, or quiet's small grey
    // words.
    component SideHead: Text {
        color: root.workday || root.emptyPlan ? Theme.text : Theme.textDim
        font.family: Theme.fontUi
        font.pixelSize: root.workday || root.emptyPlan ? Theme.fsLg : root.cards ? Theme.fsMd : Theme.fsSm
        font.weight: root.cards ? Theme.fwHeading : Theme.fwBody
        Accessible.role: Accessible.Heading
        Accessible.name: text
    }

    // A running timer: an amber dot in bold, the time alone in quiet.
    component TimerMark: Row {
        id: tm
        required property var task
        property bool withIcon: false
        property double nowMs: Date.now()
        spacing: Theme.spXs
        Timer {
            interval: 1000
            repeat: true
            running: tm.visible && root.visible && root.activeView && AppController.appActive
            onRunningChanged: if (running) tm.nowMs = Date.now()
            onTriggered: tm.nowMs = Date.now()
        }
        Icon {
            visible: tm.withIcon
            anchors.verticalCenter: parent.verticalCenter
            name: "timer"
            size: Theme.fsSm
            color: Theme.accentStrong
        }
        Rectangle {
            visible: Style.urgency && !tm.withIcon
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.spSm; height: Theme.spSm; radius: width / 2
            color: Theme.signalNow
        }
        Text {
            objectName: "today-timer"
            textFormat: Text.PlainText
            text: tm.visible && tm.task ? I18n.fmtElapsed(I18n.elapsedAt(tm.task, tm.nowMs)) : ""
            color: tm.withIcon ? Theme.accentStrong : Style.urgency ? Theme.signalNow : Theme.textDim
            font.family: Theme.fontMono
            font.pixelSize: Theme.fsXs
        }
    }

    // A line at the foot of the side: a hairline above it in bold, the
    // text, → on the right.
    component FooterLink: Item {
        id: fl
        property string text: ""
        property bool divider: root.cards
        signal activated()
        Layout.columnSpan: side.columns
        Layout.fillWidth: true
        implicitHeight: flRow.implicitHeight + (root.cards ? 2 * Theme.spLg : 0)
        Rectangle {
            visible: fl.divider
            width: parent.width
            height: 1
            color: Theme.border
        }
        RowLayout {
            id: flRow
            anchors.left: parent.left
            anchors.right: root.cards ? parent.right : undefined
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spSm
            Text {
                Layout.fillWidth: root.cards
                textFormat: Text.PlainText
                text: fl.text
                color: flCA.hovered ? Theme.text : (root.cards ? Theme.textMuted : Theme.textDim)
                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                font.family: Theme.fontUi
                font.pixelSize: root.cards ? Theme.fsMd : Theme.fsSm
                font.underline: !root.cards
            }
            Icon {
                name: "arrow-right"
                size: root.cards ? Theme.fsLg : Theme.fsSm
                color: root.cards ? Theme.textMuted : Theme.textDim
            }
        }
        ClickArea { id: flCA; label: fl.text; role: Accessible.Link; onActivated: fl.activated() }
    }

    // A task line on the side: its status mark (a click = Done), title,
    // the facts under it, when on the right; a hairline under it in bold.
    component TaskLine: Item {
        id: tl
        property var task: ({})
        readonly property string completionLabel: tl.task.id && !root._isOther(tl.task)
            ? IntegrationActivity.completionFor([tl.task.id], false) : ""
        property string sub: ""
        property string when: ""
        property bool whenSignal: false
        Layout.fillWidth: true
        implicitHeight: tlRow.implicitHeight + (root.cards ? 2 * Theme.spMd : Theme.spSm)
        HoverHandler { id: tlHover }
        Rectangle {
            anchors.fill: parent
            anchors.bottomMargin: root.cards ? 1 : 0
            radius: Theme.radiusMd
            color: tlHover.hovered ? Theme.panel2 : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
        }
        RowLayout {
            id: tlRow
            anchors.left: parent.left; anchors.leftMargin: Theme.spXs
            anchors.right: parent.right; anchors.rightMargin: Theme.spXs
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spMd
            Item {
                visible: !root.stacked
                implicitWidth: Theme.statusRingSize; implicitHeight: Theme.statusRingSize
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: Theme.spXs / 2
                StatusRing { size: root.cards ? Theme.statusRingSize : Theme.statusRingSize - 2; category: tl.task.category || "todo" }
                ClickArea { enabled: !root._isOther(tl.task); label: tl.completionLabel; shortcutId: "task.done"; onActivated: AppController.toggleDone([tl.task.id]) }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: Theme.spXs / 2
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    ProfileDot { block: tl.task }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: tl.task.title || ""
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsMd
                        font.weight: root.cards ? Theme.fwTitle : Theme.fwBody
                        ClickArea { label: parent.text; onActivated: root._openTask(tl.task) }
                    }
                }
                Text {
                    visible: tl.sub.length > 0
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: tl.sub
                    elide: Text.ElideRight
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
            Row {
                readonly property bool shown: tlHover.hovered && !root.stacked && !root._isOther(tl.task) && (tl.task.id || "").length > 0
                visible: opacity > 0.01
                opacity: shown ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                spacing: Theme.sp2xs
                Rectangle {
                    width: Theme.px(22); height: Theme.px(22); radius: Theme.px(11)
                    color: tl.task.isTiming ? Theme.accentSoft : (tlTimerCA.hovered ? Theme.panel3 : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    Icon { anchors.centerIn: parent; name: tl.task.isTiming ? "pause" : "timer"; size: Theme.px(12); color: tl.task.isTiming ? Theme.accentStrong : Theme.textMuted }
                    ClickArea {
                        id: tlTimerCA
                        enabled: parent.parent.visible
                        label: tl.task.isTiming ? I18n.t("today.pauseFocus") : I18n.t("task.quickTimer")
                        onActivated: {
                            root.toggleTimer(tl.task);
                        }
                    }
                }
                Rectangle {
                    width: Theme.px(22); height: Theme.px(22); radius: Theme.px(11)
                    color: tlDoneCA.hovered ? Theme.withAlpha(Theme.success, 0.2) : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    Icon { anchors.centerIn: parent; name: "check"; size: Theme.px(12); color: tlDoneCA.hovered ? Theme.success : Theme.textMuted }
                    ClickArea {
                        id: tlDoneCA
                        enabled: parent.parent.visible
                        label: tl.completionLabel
                        onActivated: AppController.toggleDone([tl.task.id])
                    }
                }
            }
            Text {
                visible: tl.when.length > 0 && !(tlHover.hovered && !root.stacked && !root._isOther(tl.task))
                Layout.alignment: Qt.AlignTop
                textFormat: Text.PlainText
                text: tl.when
                color: tl.whenSignal ? Theme.signalUrgent : Theme.signalNow
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                font.weight: tl.whenSignal ? Theme.fwHeading : Theme.fwBody
            }
        }
        Rectangle {
            visible: root.cards
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.border
        }
    }

    // One row of the day.
    // "когда-то" under the reminders with no time; a date for one left
    // from an earlier day.
    function _somedayWord(b) {
        const at = b.remindAt ? new Date(b.remindAt) : null;
        return at && !isNaN(at.getTime()) ? I18n.fmtDate(at, "dayMonth") : I18n.t("today.someday");
    }
    // A reminder's bell in place of the status ring: amber at its time,
    // grey under "someday".
    component ReminderBell: Icon {
        required property var block
        objectName: "today-bell"
        anchors.centerIn: parent
        name: "bell"
        size: Theme.statusRingSize
        color: block.someday || block.past ? Theme.textDim : Theme.warning
    }

    component DayRow: Item {
        id: dr
        required property var modelData
        required property int index
        width: ListView.view.width
        readonly property var b: dr.modelData.block || ({})
        readonly property string completionLabel: !dr.meeting && dr.b.id && !root._isOther(dr.b)
            ? IntegrationActivity.completionFor([dr.b.id], false) : ""
        readonly property bool ownAlarm: !!dr.b.reminder && !root._isOther(dr.b) && dr.b.ownerId === AppController.activeProfileId
        readonly property string markLabel: dr.ownAlarm ? TaskDates.reminderAction(dr.b.remindAt, AppController.today, dr.b.title) : dr.completionLabel
        readonly property var hostWindow: root.Window.window
        function activateMark() {
            if (dr.meeting || root._isOther(dr.b)) return;
            if (!dr.b.reminder) { AppController.toggleDone([dr.b.id]); return; }
            if (!dr.ownAlarm) return;
            const host = dr.hostWindow;
            if (typeof host?.openScheduleFor === "function") host.openScheduleFor([dr.b.id], "scheduled", dr);
            else root._chooseReminderTime(dr.b, root.day);
        }
        Component {
            id: finishAlarm
            PillButton {
                objectName: "today-reminder-complete"
                small: true
                actionHint: dr.completionLabel
                shortcutId: "task.done"
                contentItem: Icon { name: "check"; size: Theme.fsMd; color: Theme.text }
                onClicked: if (dr.ownAlarm) AppController.toggleDone([dr.b.id])
            }
        }
        readonly property bool item: dr.modelData.kind === "meeting" || dr.modelData.kind === "task" || dr.modelData.kind === "allday"
        readonly property bool meeting: dr.modelData.kind !== "task"
        readonly property bool planRow: root.workday && root._inPlan(dr.modelData)
        readonly property string source: dr.planRow && !root._isOther(dr.b) && dr.b.id ? String((AppController.taskById(dr.b.id).ticket || {}).provider || "") : ""
        readonly property bool conflict: root.workday && !!dr.b.conflict
        readonly property bool slimAgenda: root.workday && !dr.planRow && dr.width < Theme.px(450)
        readonly property string returnKey: dr.item ? root._rowKey(dr.modelData) : ""
        // A meeting going on (dogfood 2026-10-30): the same card, quietly
        // "now" — the bar in the now colour, the time column the time now
        // with "с 12:15" under it, "идёт · ещё 43 мин" and a thin bar of
        // the time gone. No frame, no badge.
        readonly property bool ongoing: dr.modelData.kind === "meeting" && !!dr.b.ongoing && root.isToday
        // As wide as its longest word (A2-26, A6-14): "без времени" was cut
        // to "без врем…" in a 52 px gutter.
        readonly property int timeW: dr.planRow ? 0
            : root.workday && dr.modelData.kind !== "allday" && !dr.b.someday && !dr.b.fromPrevDay
            ? Theme.px(48) : Math.max(root.plain ? Theme.px(44) : Theme.px(52), root.timeLabelW)
        // Quiet: a free window is a gap, the end of the day is not drawn;
        // a small window keeps no gaps at all (DG-012, X-Oth-Small).
        implicitHeight: {
            const k = dr.modelData.kind;
            if (dr.item) {
                if (root.stacked) return Math.max(Theme.px(34), plainBody.implicitHeight + 2 * Theme.spSm);
                return root.plain ? plainBody.implicitHeight + 2 * Theme.spMd
                                  : Math.max(Theme.px(48), body.implicitHeight + 2 * Theme.spMd) + (dr.ongoing ? Theme.spSm : 0);
            }
            if (k === "now") return root.plain ? Theme.spLg : Theme.px(20);
            if (root.plain) return k === "free" && !root.stacked && (dr.modelData.end - dr.modelData.start) >= 1 ? Theme.px(22) : 0;
            return Theme.px(30);
        }
        visible: implicitHeight > 0
        // Past: the title steps down to muted; the time and the line under it
        // stay at textDim, which holds AA (a 0.55 opacity read 2.2:1, EYES-6).

        Text {
            id: timeT
            objectName: "today-time"
            visible: !dr.planRow && (dr.item || !root.plain)
            width: dr.timeW
            horizontalAlignment: root.workday ? Text.AlignLeft : Text.AlignRight
            y: dr.item && !root.stacked ? Theme.spMd + (root.plain ? Theme.spXs / 2 : Theme.spXs)
                                        : Math.round((parent.height - height) / 2)
            textFormat: Text.PlainText
            text: dr.modelData.kind === "free" && root.isToday && dr.modelData.start === root.nowHour && !root.meetingOn ? ""
                : dr.modelData.kind === "allday" ? I18n.t("today.allDay")
                : dr.ongoing ? root._hm(root.nowHour)
                : dr.b.someday ? root._somedayWord(dr.b)
                : dr.b.unfinished ? I18n.fmtDate(new Date(dr.b.scheduledAt), "dayMonth")
                : dr.b.dayOnly ? I18n.t("today.noTime")
                : dr.b.fromPrevDay ? I18n.t("today.fromPrev")
                : root._hm(dr.modelData.start)
            elide: Text.ElideRight
            color: dr.modelData.kind === "now" || dr.ongoing ? Theme.signalNow : dr.item && !root.plain ? Theme.textMuted : Theme.textDim
            // The UI font with even figures, as the week's blocks: the mono
            // font's dotted zero ran into an 8 at 11 px (A2-27).
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
        }
        // Under the time now, when the meeting going on began.
        Text {
            objectName: "today-ongoing-since"
            visible: dr.ongoing && !root.stacked
            anchors.top: timeT.bottom
            anchors.topMargin: Theme.sp2xs
            anchors.right: timeT.right
            textFormat: Text.PlainText
            text: I18n.t("today.ongoingSince").arg(root._hm(dr.b.fromPrevDay ? dr.b.realStart : dr.b.start))
            color: Theme.textDim
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
        }

        // ── bold: a meeting card with a bar, a task card with its ring ──
        Rectangle {
            id: blockBox
            visible: dr.item && !root.plain
            anchors.left: timeT.right
            anchors.leftMargin: dr.planRow ? 0 : root.workday ? Theme.spSm : Theme.spLg
            anchors.right: parent.right
            height: parent.height
            radius: Theme.radiusLg
            color: root.workday ? (drHover.hovered ? Theme.surfaceCardHover : "transparent")
                : dr.meeting && Style.fills ? Theme.meetingFill : "transparent"
            border.color: dr.meeting && Style.fills ? "transparent" : Theme.border
            border.width: root.workday ? 0 : 1
            Rectangle {
                visible: dr.planRow
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.border
            }
            Rectangle {
                visible: dr.meeting || root.workday && !!dr.b.reminder
                anchors.left: parent.left; anchors.leftMargin: root.workday ? 0 : Theme.spLg
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.cursorBarH; height: parent.height - 2 * Theme.spMd
                radius: width / 2
                color: dr.ongoing || dr.b.reminder ? Theme.signalNow : Theme.meeting
            }
            // The time gone of a meeting going on: 2 px, a dim now-tone.
            Rectangle {
                objectName: "today-ongoing-progress"
                visible: dr.ongoing
                anchors.left: parent.left
                anchors.leftMargin: Theme.spXl + Theme.spMd
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.spMd
                width: Math.round((parent.width - Theme.spXl - Theme.spMd - Theme.spLg) * root._onDone(dr.b))
                height: Theme.cursorBarH
                radius: height / 2
                color: Theme.signalNowDim
            }
            RowLayout {
                id: body
                anchors.left: parent.left
                anchors.leftMargin: dr.planRow ? 0 : root.workday ? Theme.spXl : dr.meeting ? Theme.spXl + Theme.spMd : Theme.spLg
                anchors.right: parent.right
                anchors.rightMargin: root.workday ? Theme.spXs : Theme.spLg
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: dr.ongoing ? -Theme.spSm / 2 : 0
                spacing: Theme.spMd
                Item {
                    visible: !dr.meeting
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: Theme.spXs / 2
                    implicitWidth: Theme.statusRingSize; implicitHeight: Theme.statusRingSize
                    TicketSource { visible: !!dr.source && !drHover.hovered; provider: dr.source; size: Theme.statusRingSize }
                    StatusRing { visible: !dr.b.reminder && (!dr.source || drHover.hovered); category: dr.b.category || "todo" }
                    ReminderBell { visible: !!dr.b.reminder; block: dr.b }
                    ClickArea { enabled: !root._isOther(dr.b); label: dr.markLabel; shortcutId: dr.ownAlarm ? "task.schedule" : "task.done"; onActivated: dr.activateMark() }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spXs / 2
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spSm
                        ProfileDot { block: dr.b }
                        Text {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: dr.b.title || ""
                            wrapMode: root.workday ? Text.Wrap : Text.NoWrap
                            maximumLineCount: root.workday ? 2 : 1
                            elide: Text.ElideRight
                            color: dr.b.past ? Theme.textMuted : Theme.text
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsMd
                            // The sheets set day rows at 500 (R4-003).
                            font.weight: Theme.fwTitle
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: root._sub(dr.modelData.kind, dr.b)
                        visible: text.length > 0
                        elide: Text.ElideRight
                        color: Theme.textDim
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsSm
                    }
                }
                Text {
                    objectName: dr.ongoing ? "today-ongoing-left" : ""
                    Layout.alignment: Qt.AlignTop
                    visible: dr.modelData.kind !== "allday" && !dr.b.dayOnly && !dr.b.reminder && !drActions.visible && (!root.workday || dr.planRow || dr.ongoing)
                    textFormat: Text.PlainText
                    text: dr.ongoing ? root._onLeft(dr.b) : dr.planRow ? root._hm(dr.b.start) + " – " + root._hm(dr.b.end) : root._rowLen(dr.b)
                    leftPadding: dr.planRow ? Theme.fsSm + Theme.spSm : 0
                    Icon {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        visible: dr.planRow
                        name: "calendar"
                        size: Theme.fsSm
                        color: Theme.accentStrong
                    }
                    color: dr.ongoing ? Theme.signalNowText : dr.planRow ? Theme.accentStrong : Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                // 1-click actions on Today rows (Join / Note on meetings; Timer / Tomorrow on tasks).
                Row {
                    id: drActions
                    z: 2
                    Layout.alignment: Qt.AlignVCenter
                    spacing: Theme.spXs
                    readonly property string joinUrl: dr.meeting ? AppController.meetingJoinUrl(dr.b.id) : ""
                    readonly property bool soon: dr.meeting && root.isToday && (dr.ongoing || (dr.b.start >= root.nowHour && (dr.b.start - root.nowHour) * 60 <= 15))
                    readonly property bool shown: dr.item && (dr.ownAlarm || !root.stacked && (drHover.hovered || (soon && joinUrl.length > 0)))
                    visible: opacity > 0.01
                    opacity: shown ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    Loader { active: dr.ownAlarm && !root.plain; visible: active; sourceComponent: finishAlarm }
                    PillButton {
                        // Reveal secondary actions to the left of the stable
                        // right edge. Never replace Join under the pointer.
                        objectName: "today-row-note"
                        small: root.workday
                        actionHint: I18n.t("today.meetingNote")
                        contentItem: Loader {
                            sourceComponent: dr.slimAgenda ? noteSymbol : noteWord
                            Component { id: noteSymbol; Icon { name: "notebook"; color: Theme.text; size: Theme.fsMd } }
                            Component { id: noteWord; Text { text: I18n.t("today.note"); color: Theme.text; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm } }
                        }
                        visible: dr.meeting && (drHover.hovered || drActions.soon && drActions.joinUrl.length > 0)
                        enabled: drHover.hovered
                        opacity: drHover.hovered ? 1 : 0
                        text: I18n.t("today.note")
                        onClicked: AppController.openOrCreateMeetingNote(dr.b.id, root.day, dr.b.occurrence || "")
                    }
                    PillButton {
                        objectName: "today-row-join"
                        small: root.workday
                        visible: dr.meeting && drActions.joinUrl.length > 0
                        primary: true
                        solid: Style.fills
                        text: I18n.t("today.join")
                        actionHint: I18n.t("today.join") + " · " + drActions.joinUrl
                        onClicked: AppController.openExternalLink(drActions.joinUrl)
                    }
                    PillButton {
                        id: rowTimer
                        objectName: "today-row-timer"
                        small: root.workday
                        visible: !dr.meeting && !dr.b.reminder && !root._isOther(dr.b) && drHover.hovered
                        readonly property bool timing: visible && root._rev >= 0 && !!AppController.taskById(dr.b.id).isTiming
                        actionHint: I18n.t(timing ? "today.stopTimer" : "today.startTimer")
                        contentItem: Icon { name: rowTimer.timing ? "pause" : "timer"; size: Theme.fsMd; color: Theme.text }
                        onClicked: root.toggleTimer(dr.b)
                    }
                    PillButton {
                        objectName: "today-row-tomorrow"
                        small: root.workday
                        visible: !dr.meeting && !dr.b.reminder && !root._isOther(dr.b) && drHover.hovered
                        readonly property var plan: {
                            if (!visible || dr.b.unfinished || root._rev < 0) return null;
                            const t = AppController.taskById(dr.b.id);
                            if (!t || !t.id) return null;
                            const move = Resched.shiftByDays(t.scheduledAt, t.scheduledHasTime, 1, root.day, AppController.today);
                            return {id:t.id, title:t.title || t.id, owner:AppController.activeProfileId,
                                    at:move.when, timed:move.timed, label:I18n.fmtDate(move.when, "dayMonth")};
                        }
                        text: dr.b.unfinished ? I18n.t("today.toToday")
                              : !plan || root._daysFromToday(plan.at) === 1 ? I18n.t("today.tomorrow")
                              : I18n.t("today.shiftToDay").arg(plan.label)
                        actionHint: I18n.t("today.shiftPlan").arg(I18n.fmtDate(plan ? plan.at : AppController.today, "short"))
                        onClicked: {
                            if (dr.b.unfinished) { root.planToday(dr.b); return; }
                            const p = plan;
                            if (!p || p.owner !== AppController.activeProfileId || p.id !== dr.b.id) return;
                            if (AppController.rescheduleTask(p.id, "scheduled", p.at, p.timed)) {
                                root._rev++;
                                AppController.showToast(I18n.t("today.shiftedPlan").arg(p.label).arg(p.title));
                            }
                        }
                    }
                }
            }
            HoverHandler { id: drHover }
        }

        // ── quiet: an icon, the title, the caption; one line when small ──
        RowLayout {
            id: plainBody
            visible: dr.item && root.plain
            anchors.left: timeT.right
            anchors.leftMargin: Theme.spLg
            anchors.right: parent.right
            y: root.stacked ? Math.round((parent.height - height) / 2) : Theme.spMd
            spacing: Theme.spLg
            Item {
                visible: !root.stacked || (Style.sideCards && !root.veryNarrow)
                Layout.alignment: root.stacked ? Qt.AlignVCenter : Qt.AlignTop
                Layout.topMargin: root.stacked ? 0 : Theme.spXs / 2
                implicitWidth: Theme.statusRingSize; implicitHeight: Theme.statusRingSize
                MeetingIcon { visible: dr.meeting; anchors.centerIn: parent; ink: dr.ongoing ? Theme.signalNow : Theme.textMuted }
                StatusRing { visible: !dr.meeting && !dr.b.reminder; anchors.centerIn: parent; size: Theme.statusRingSize - 1; category: dr.b.category || "todo" }
                ReminderBell { visible: !!dr.b.reminder; block: dr.b }
                ClickArea { enabled: !dr.meeting && !root._isOther(dr.b); label: dr.markLabel; shortcutId: dr.ownAlarm ? "task.schedule" : "task.done"; onActivated: dr.activateMark() }
            }
            ColumnLayout {
                visible: !root.stacked || root.veryNarrow
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.spXs / 2
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spSm
                    ProfileDot { block: dr.b }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: dr.b.title || ""
                        elide: Text.ElideRight
                        color: dr.b.past ? Theme.textMuted : Theme.text
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsLg
                    }
                }
                Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: root._sub(dr.modelData.kind, dr.b)
                    elide: Text.ElideRight
                    color: Theme.textDim
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
            }
            Text {
                visible: root.stacked && !root.veryNarrow
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: AppController.escapeHtml(dr.b.title || "") + "<font color=\"" + Theme.textDim + "\"> · " + AppController.escapeHtml(root._sub(dr.modelData.kind, dr.b)) + "</font>"
                textFormat: Text.StyledText
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsMd
                font.weight: Theme.fwTitle
            }
            // "идёт · ещё 43 мин" on the right, and quick Join on imminent meetings.
            Row {
                id: plainOngoingRow
                Layout.alignment: Qt.AlignTop
                spacing: Theme.spSm
                Loader { active: dr.ownAlarm && root.plain; visible: active; sourceComponent: finishAlarm }
                readonly property string joinUrl: dr.meeting ? AppController.meetingJoinUrl(dr.b.id) : ""
                readonly property bool soon: dr.meeting && root.isToday && (dr.ongoing || (dr.b.start >= root.nowHour && (dr.b.start - root.nowHour) * 60 <= 15))
                Text {
                    visible: dr.ongoing && !root.stacked
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root._onLeft(dr.b)
                    color: Theme.signalNowText
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsSm
                }
                PillButton {
                    objectName: "today-plan-again"
                    visible: !!dr.b.unfinished && !root._isOther(dr.b)
                    small: true
                    text: I18n.t("today.toToday")
                    onClicked: root.planToday(dr.b)
                }
                PillButton {
                    visible: plainOngoingRow.soon && plainOngoingRow.joinUrl.length > 0
                    small: true
                    text: I18n.t("today.join")
                    actionHint: I18n.t("today.join") + " · " + plainOngoingRow.joinUrl
                    onClicked: AppController.openExternalLink(plainOngoingRow.joinUrl)
                }
            }
        }

        Rectangle {
            objectName: "today-someday-rule"
            visible: !!dr.b.somedayFirst
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: Theme.border
        }
        FocusRing {
            objectName: "today-cursor"
            anchors.fill: undefined
            x: root.plain ? 0 : blockBox.x
            width: root.plain ? parent.width : blockBox.width
            height: parent.height
            visible: dr.item && root.cursorVisible && root.cursorKey.length > 0 && root.cursorKey === root._rowKey(dr.modelData)
        }
        ClickArea {
            id: rowAction
            visible: dr.item
            anchors.fill: undefined
            x: root.plain ? (root.stacked ? 0 : timeT.width + Theme.spLg + Theme.statusRingSize + Theme.spLg)
                          : blockBox.x + (dr.meeting ? 0 : Theme.spLg + Theme.statusRingSize + Theme.spMd)
            width: Math.max(0, parent.width - x - (root.plain ? plainOngoingRow.width + Theme.spSm
                                                   : drActions.visible ? drActions.width + Theme.spXl : 0))
            height: parent.height
            label: dr.b.title || ""
            tip: dr.conflict && (hovered || keyboardFocused)
                 ? label + " · " + I18n.t("today.overlaps").arg(DayPlanRows.overlapTitles(dr.b, root.dayData.blocks).join(", ")) : label
            acceptedButtons: dr.meeting || !root._isOther(dr.b) ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton
            onContextRequested: {
                if (dr.meeting) eventMenu.showFor(dr.b.id, dr.b.occurrence);
                else if (!root._isOther(dr.b) && root.dayData.owner === AppController.activeProfileId) root.openTaskMenu(dr.b.id);
            }
            Keys.onPressed: e => {
                if (dr.meeting) eventMenu.handleKey(e, dr.b.id, dr.b.occurrence, rowAction);
            }
            onActivated: dr.meeting ? root.eventClicked(dr.b.id, dr.b.occurrence || null) : root._openTask(dr.b)
        }

        // Bold: a free window and the end of the day, facts beside a dashed
        // line (a-19, H2-Today: 1px dashed, not solid).
        Shape {
            objectName: "today-free-rule"
            visible: !root.plain && (dr.modelData.kind === "free" || dr.modelData.kind === "end")
            anchors.left: timeT.right
            anchors.leftMargin: Theme.spLg
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            ShapePath {
                strokeColor: Theme.borderStrong
                strokeWidth: 1
                strokeStyle: ShapePath.DashLine
                dashPattern: [3, 3]
                fillColor: "transparent"
                startX: 0.5; startY: 0
                PathLine { x: 0.5; y: dr.height }
            }
        }
        Text {
            id: freeEndText
            visible: !root.plain && (dr.modelData.kind === "free" || dr.modelData.kind === "end")
            anchors.left: timeT.right
            anchors.leftMargin: Theme.spLg + Theme.spLg
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: dr.modelData.kind === "free"
                  ? I18n.t(coverage.notice ? "calendar.possibleGap" : "today.free").arg(root._len(dr.modelData.start, dr.modelData.end || dr.modelData.start))
                  : I18n.t("today.dayEnd")
            color: dr.modelData.kind === "free" && freeSlotCA.hovered ? Theme.accentStrong : Theme.textDim
            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsSm
            font.underline: dr.modelData.kind === "free" && freeSlotCA.hovered
            ClickArea {
                id: freeSlotCA
                visible: dr.modelData.kind === "free" && (root.isToday || root.day > AppController.today)
                label: I18n.t("today.free.plan")
                tip: I18n.t("today.free.plan")
                onActivated: root.openFreeSlotMenu(freeEndText, dr.modelData.start, dr.modelData.end)
            }
        }
        // Now: amber with a dot in bold; a thin grey line with the time on
        // the right in quiet.
        Rectangle {
            id: nowLine
            visible: dr.modelData.kind === "now"
            anchors.left: timeT.right
            anchors.leftMargin: root.plain ? Theme.spLg : Theme.spMd
            anchors.right: root.plain ? nowTime.left : parent.right
            anchors.rightMargin: root.plain ? Theme.spLg : 0
            anchors.verticalCenter: parent.verticalCenter
            height: root.plain ? 1 : 2
            color: root.plain ? Theme.borderStrong : Theme.nowLineColor
            Rectangle {
                visible: !root.plain
                width: Theme.spSm; height: Theme.spSm; radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.nowLineColor
            }
        }
        Text {
            id: nowTime
            visible: dr.modelData.kind === "now" && root.plain
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root._hm(dr.modelData.start)
            color: Theme.textDim
            font.family: Theme.fontUi
            font.features: Theme.tabularNums
            font.pixelSize: Theme.fsXs
        }
    }
}
