pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// One task and meeting model for the full and compact focus surfaces.
// Ticking the clock never reads the task list, calendar, inbox or disk.
QtObject {
    id: state
    property bool enabled: false
    property bool includeWaits: false
    property int revision: 0
    property int breadcrumbRevision: 0
    readonly property var data: state.enabled && state.revision >= 0
                                ? AppController.companionData(state.includeWaits) : ({})
    readonly property var task: state.data.activeTask || ({})
    readonly property string profileId: String(state.task.profileId || "")
    readonly property string taskId: String(state.task.id || "")
    readonly property var meeting: state.data.nextMeeting || null
    readonly property var checklist: state.task.checklist || []
    readonly property var nextSteps: state.checklist.filter(item => !item.done)
        .concat(state.checklist.filter(item => item.done))
    readonly property string breadcrumb: {
        void(state.breadcrumbRevision);
        if (!state.enabled || !state.taskId) return "";
        return String(AppController.contextBreadcrumb(state.taskId, state.profileId).note || "");
    }

    function refresh() { if (state.enabled) state.revision++; }
    function changed() { if (state.enabled) Qt.callLater(state.refresh); }
    // The full view and floating pill keep the same session. Only visible
    // seconds tick. A single deadline still ends a timebox in the tray.
    property int timeboxMinutes: 0
    property double timeboxStartedMs: 0
    property bool timeboxAlerted: false
    property double nowMs: Date.now()
    function setTimebox(mins: int) : void {
        state.nowMs = Date.now();
        state.timeboxStartedMs = mins > 0 ? state.nowMs : 0;
        state.timeboxMinutes = mins;
        state.timeboxAlerted = false;
    }
    function extendTimebox(mins: int) : void {
        if (state.timeboxMinutes <= 0) state.setTimebox(mins);
        else {
            state.nowMs = Date.now();
            state.timeboxMinutes += mins;
            state.timeboxAlerted = false;
        }
    }
    readonly property double endsAt: timeboxMinutes > 0 && timeboxStartedMs > 0
        ? timeboxStartedMs + timeboxMinutes * 60000 : 0
    readonly property bool timeboxFinished: endsAt > 0 && nowMs >= endsAt
    readonly property real timeboxProgress: endsAt > 0
        ? Math.min(1, Math.max(0, (nowMs - timeboxStartedMs) / (timeboxMinutes * 60000))) : 0
    function updateClock() : void {
        state.nowMs = Date.now();
        if (state.timeboxFinished && !state.timeboxAlerted && AppController.immersion) {
            state.timeboxAlerted = true;
            AppController.showToast(I18n.t("focus.timebox.done"));
        }
    }
    onEnabledChanged: if (state.enabled) state.updateClock()
    property Timer deadline: Timer {
        interval: Math.max(1, state.endsAt - Date.now())
        running: AppController.immersion && state.endsAt > 0 && !state.timeboxAlerted
        onTriggered: state.updateClock()
    }
    property Timer seconds: Timer {
        interval: 1000
        repeat: true
        running: state.enabled && (!!state.task.isTiming || (!state.taskId && !state.includeWaits && AppController.immersion)
            || (state.endsAt > 0 && !state.timeboxFinished))
        onTriggered: state.updateClock()
    }
    readonly property string clockText: {
        if (state.taskId) return I18n.fmtElapsed(I18n.elapsedAt(state.task, state.nowMs));
        const start = AppController.immersionStartedAt;
        return I18n.fmtElapsed(start && start.getTime ? (state.nowMs - start.getTime()) / 1000 : 0);
    }
    function act(action, itemId) {
        if (!state.taskId) return;
        AppController.focusTaskAction(action, state.taskId, state.profileId, itemId || "");
        state.refresh();
    }
    function toggleTimer() { state.act(state.task.isTiming ? "pause" : "resume"); }

    property Timer clock: Timer {
        // Recompute the agenda when there is a minute to show. A
        // change to an event or the day also refreshes this model.
        interval: 60000
        repeat: true
        running: state.enabled && (!!state.meeting || state.includeWaits)
        onTriggered: state.refresh()
    }
    property Connections taskChanges: Connections {
        target: AppController.tasks
        function onDataChanged() { state.changed(); }
        function onModelReset() { state.changed(); }
        function onRowsInserted() { state.changed(); }
        function onRowsRemoved() { state.changed(); }
    }
    property Connections calendarChanges: Connections {
        target: AppController.events
        function onDataChanged() { state.changed(); }
        function onModelReset() { state.changed(); }
        function onRowsInserted() { state.changed(); }
        function onRowsRemoved() { state.changed(); }
    }
    property Connections controller: Connections {
        target: AppController
        function onMrThreadsChanged() { if (state.includeWaits) state.changed(); }
        function onFocusedGitChanged() { state.changed(); }
        function onAppActiveChanged() {
            if (state.enabled) state.updateClock();
            state.changed();
        }
        function onTimerStateChanged() { state.changed(); }
        function onActiveProfileChanged() { state.changed(); }
        function onTodayChanged() { state.changed(); }
        function onImmersionChanged() {
            if (!AppController.immersion) state.setTimebox(0);
            state.changed();
        }
        function onStatusesChanged() { state.changed(); }
        function onContextBreadcrumbChanged(id) {
            if (state.taskId === id) state.breadcrumbRevision++;
        }
    }
}
