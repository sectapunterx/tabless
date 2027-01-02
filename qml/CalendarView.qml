pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import TodoCpp

// The Calendar lens of Tasks (APP-264): Day, Week and Month as one zoom of
// the same calendar, with the "Without a date" tray beside it. The range and
// the zoom are in the header (TopBar); the grid is the week grid at one or
// seven days, or the month. Each thing is shown once: a meeting filled, a
// task with a time outlined, a deadline without one as a flag.
Item {
    id: root
    objectName: "calendar-view"

    property bool activeView: true
    // "day" | "week" | "month"
    property string zoom: "week"
    property string searchText: ""
    readonly property bool filteringTasks: searchText.replace(/(^|\s)is:open(?=\s|$)/gi, " ").trim().length > 0
        || Object.keys(root.prioritiesFilter).some(k => root.prioritiesFilter[k])
    CalendarCoverage {
        id: coverage
        active: root.activeView
        fromDay: root.calendarView ? (root.zoom === "month" ? root.calendarView.gridStart : root.calendarView.weekStart) : null
        lastDay: {
            const v = root.calendarView;
            const from = coverage.fromDay;
            if (!v || !from || !from.getFullYear) return null;
            return new Date(from.getFullYear(), from.getMonth(), from.getDate() + (root.zoom === "month" ? v.rows * 7 : v.spanDays) - 1);
        }
    }
    readonly property var sourceNotice: coverage.notice
    property var prioritiesFilter: ({})
    property bool showArchived: false

    signal taskClicked(string id)
    WorkItemPicker {
        id: sprintItems
        onPicked: id => root.taskClicked(id)
    }
    function openSprint(key, name, anchor, profile) {
        const found = key && root.sprints.filter(s => s.key === key && s.name === name);
        if (!found || found.length !== 1 || profile !== AppController.activeProfileId) {
            AppController.showToast(I18n.t("calendar.sprintChanged"));
            return;
        }
        sprintItems.title = found[0].name;
        sprintItems.sprintKey = key;
        sprintItems.showAt(anchor && anchor.visible ? anchor : sprintRow);
    }
    signal eventClicked(string id, var occurrence)
    signal eventEditRequested(var event, string initialField)
    // A slot (or a stretch) on the grid: the shell opens the event editor.
    signal createRequested(real startHour, real endHour, date day)
    signal newMeetingRequested()
    signal findMeetingRequested()
    // "+N more" on a month day: that day, zoomed in.
    signal dayRequested(date day)
    // "New task at this time" on an empty slot (DG-045): the capture, with
    // the time typed in.
    signal taskCaptureRequested(string text)
    signal scheduleRequested(string id)
    signal resetFilterRequested()

    // What the shell's keys act on (step, moves): the grid on screen.
    readonly property var calendarView: root.zoom === "month" ? monthLoader.item : gridLoader.item
    function step(dir) { if (root.calendarView) root.calendarView.step(dir); }
    // Keep each visited grid and its scroll position, but only give new
    // dates and filters to the grid in use. In particular leaving Day for
    // Month must not build seven days in the hidden grid.
    // Moving the cursor must not republish layers and priority filters:
    // reevaluating those var bindings can invalidate every cell on Qt 6.9.
    readonly property var _inputs: ({
        zoom: root.zoom, today: AppController.today,
        search: root.searchText, priorities: root.prioritiesFilter,
        archived: root.showArchived, layers: Theme.calendarLayers
    })
    property bool _ready: false
    component ZoomLoader: Loader {
        anchors.fill: parent
        active: false
        property var inputs
        property date day
        function activate(snapshot: var) {
            day = AppController.selectedDate;
            if (inputs !== snapshot) inputs = snapshot;
            if (!active) active = true;
        }
    }
    function _activateZoom() {
        if (root._inputs.zoom === "month") monthLoader.activate(root._inputs);
        else gridLoader.activate(root._inputs);
    }
    on_InputsChanged: if (root._ready && root.activeView) root._activateZoom()
    onZoomChanged: { tray.armedId = ""; tray.cancelDrag(); }
    Component.onCompleted: {
        root._ready = true;
        root._activateZoom();
    }
    onActiveViewChanged: {
        if (!activeView) tray.armedId = "";
        else if (root._ready) root._activateZoom();
    }
    Connections {
        target: AppController
        function onActiveProfileChanged() { tray.armedId = ""; }
        function onSelectedDateChanged() {
            if (!root._ready || !root.activeView) return;
            if (root.zoom === "month") monthLoader.day = AppController.selectedDate;
            else gridLoader.day = AppController.selectedDate;
        }
    }

    // The sprints ending inside the grid's range: the week (or day) from its
    // first day, the month from its first cell. Rebuilt when the tasks change.
    readonly property var sprints: {
        // calendarView is a var: the Loader's item is either view.
        const v = root.calendarView;
        if (!v || v.taskRev === undefined || v.taskRev < 0) return [];
        const month = root.zoom === "month";
        const from = month ? v.gridStart : v.weekStart;
        if (!from || !from.getFullYear) return [];
        const days = month ? v.rows * 7 : v.spanDays;
        const to = new Date(from.getFullYear(), from.getMonth(), from.getDate() + days - 1);
        return AppController.sprintMarkers(from, to);
    }

    // Main.qml's window (coachMarksAwake), or none in a test.
    readonly property var _win: root.Window.window
    onSprintsChanged: {
        // Not the start view's own first look: never on startup.
        const w = root._win;
        const awake = !w || w.coachMarksAwake === undefined || w.coachMarksAwake;
        if (awake && root.visible && root.sprints.length > 0 && !AppController.coachMarkSeen("sprint")) {
            const sp = root.sprints[0];
            AppController.offerCoachMark("sprint", { key: sp.key, profileId: AppController.activeProfileId,
                                                     name: String(sp.name || ""), state: String(sp.state || ""),
                                                     end: sp.end, tasks: Number(sp.tasks || 0) });
        }
    }

    // Keep every lane readable. If the tray cannot fit on the right, put
    // it below the grid so it still works with click-to-place and F6.
    readonly property int gridMinW: {
        const v = root.calendarView;
        return v && v.minGridW !== undefined ? v.minGridW : 0;
    }
    readonly property int trayW: Math.max(0, Math.min(Theme.px(260), root.width - root.gridMinW))
    readonly property bool trayBelow: root.width <= Theme.px(720) || root.trayW < Theme.px(tray.deadlineItems.length ? 174 : 90)
    readonly property bool trayCompact: root.trayBelow || root.trayW < Theme.px(180)
    readonly property bool trayOpen: (AppController.appSettings.calendar || {}).showUndated === true
    function setTrayOpen(show) {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.calendar = Object.assign({}, settings.calendar || {}, { showUndated: show });
        AppController.appSettingsJson = JSON.stringify(settings);
        if (!show) tray.armedId = "";
    }

    readonly property string emptyAction: tray.undatedItems.length === 0
        ? I18n.keyHint("cal.newEvent", "calendar.empty.new", "calendar.empty.newNoKey")
        : root.trayOpen ? "" : I18n.t("calendar.empty.undated").arg(tray.undatedItems.length)
    function useEmptyAction(showLayers: bool): void {
        if (showLayers) {
            layerMenu.open();
        } else if (tray.undatedItems.length === 0) {
            root.newMeetingRequested();
        } else {
            tray._wantsFocus = false;
            root.setTrayOpen(true);
            tray.focusRow(0);
        }
    }
    // The event model invalidates the calendar on the next change tick.
    // Use the same highlight and scroll path as keyboard navigation.
    function revealEvent(id, day) {
        AppController.selectedDate = day;
        if (root.calendarView && Theme.calendarLayers.meetings)
            root.calendarView.revealEvent(id);
    }

    GridLayout {
        id: calendarLayout
        anchors.fill: parent
        columns: root.trayBelow || !tray.visible ? 1 : 2
        rowSpacing: 0
        columnSpacing: 0
        // Keep creation at the same edge even when a filter, hidden layer
        // or the optional planning tray is active. Warnings have their own
        // line so a long calendar name can't displace the primary action.
        GridLayout {
            id: toolsRow
            objectName: "calendar-tools"
            Layout.columnSpan: calendarLayout.columns
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumWidth: 0
            Layout.maximumWidth: Number.POSITIVE_INFINITY
            Layout.leftMargin: split ? Theme.spMd : Theme.pagePadX
            Layout.rightMargin: split ? Theme.spMd : Theme.pagePadX
            Layout.bottomMargin: Theme.spMd
            columnSpacing: Theme.spSm
            rowSpacing: Theme.spSm
            columns: split ? 2 : 3
            readonly property bool compact: width < Theme.px(760) || root.height < Theme.px(650)
            readonly property bool split: root.width < Theme.px(485)
            PillButton {
                id: layers
                Layout.row: 0
                Layout.column: 0
                Layout.alignment: Qt.AlignLeft | Qt.AlignTop
                // Measure against the calendar. The grid derives its own maximum from this button.
                Layout.maximumWidth: toolsRow.split ? Math.max(0, root.width - 2 * Theme.spMd - create.implicitWidth - toolsRow.columnSpacing) : implicitWidth
                objectName: "calendar-layers"
                actionHint: I18n.t("calendar.visibilityHint")
                small: toolsRow.compact
                selected: layerMenu.visible || layerMenu.selectedIds.length < 4
                text: I18n.t("calendar.layers") + (layerMenu.selectedIds.length < 4
                      ? " · " + layerMenu.selectedIds.length + "/4" : "") + " ▾"
                onClicked: layerMenu.visible ? layerMenu.close() : layerMenu.open()
                ChoicePopup {
                    id: layerMenu
                    objectName: "calendar-layer"
                    choices: [
                        { id: "meetings", label: I18n.t("calendar.layer.meetings"), ink: Theme.meeting },
                        { id: "timed", label: I18n.t("calendar.layer.timed"), ink: Theme.accent },
                        { id: "reminders", label: I18n.t("calendar.layer.reminders"), ink: Theme.warning },
                        { id: "deadlines", label: I18n.t("calendar.layer.deadlines"), ink: Theme.danger }
                    ]
                    selectedIds: choices.filter(c => Theme.calendarLayers[c.id]).map(c => c.id)
                    onPicked: (id) => Theme.setCalendarLayer(id, !Theme.calendarLayers[id])
                }
            }
            Flow {
                id: secondary
                Layout.column: toolsRow.split ? 0 : 1
                Layout.columnSpan: toolsRow.split ? 2 : 1
                Layout.row: toolsRow.split ? 1 : 0
                Layout.fillWidth: true
                Layout.preferredWidth: 0
                Layout.minimumWidth: 0
                spacing: Theme.spSm
                readonly property bool narrow: width < Theme.px(295)
                readonly property bool iconSearch: width < Theme.px(195) || (root.filteringTasks && narrow)
                PillButton {
                    objectName: "calendar-find-meeting"
                    width: Math.min(secondary.iconSearch ? Theme.chipH : implicitWidth, Math.max(0, secondary.width))
                    leftPadding: secondary.iconSearch ? 0 : Theme.spMd + findIcon.width + Theme.spSm
                    Accessible.name: actionHint
                    Icon {
                        id: findIcon
                        name: "search"
                        color: Theme.textMuted
                        size: Theme.fsSm
                        anchors.left: parent.left
                        anchors.leftMargin: secondary.iconSearch ? Math.floor((parent.width - width) / 2) : Theme.spMd
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    small: toolsRow.compact
                    shortcutId: "cal.findMeeting"
                    text: secondary.iconSearch ? "" : I18n.t(secondary.narrow ? "calendar.findShort" : "calendar.findMeeting")
                    actionHint: I18n.t("calendar.findMeeting")
                    onClicked: root.findMeetingRequested()
                }
                PillButton {
                    objectName: "calendar-task-filter"
                    visible: root.filteringTasks
                    small: toolsRow.compact
                    width: Math.min(implicitWidth, secondary.width)
                    text: I18n.t(secondary.narrow ? "calendar.clearShort" : "calendar.taskFilter")
                    actionHint: I18n.t("calendar.taskFilter")
                    onClicked: root.resetFilterRequested()
                }
                PillButton {
                    objectName: "calendar-tray-toggle"
                    visible: tray.totalCount > 0
                    small: toolsRow.compact
                    width: Math.min(implicitWidth, secondary.width)
                    text: secondary.narrow ? I18n.t("calendar.planShort") + " · " + tray.totalCount : actionHint
                    actionHint: I18n.t(tray.deadlineItems.length ? "tray.plan" : "tray.title") + " · " + tray.totalCount
                    selected: root.trayOpen
                    onClicked: root.setTrayOpen(!root.trayOpen)
                }
            }
            PillButton {
                id: create
                objectName: "calendar-new-event"
                Layout.column: toolsRow.split ? 1 : 2
                Layout.row: 0
                primary: true
                Layout.alignment: Qt.AlignRight | Qt.AlignTop
                small: toolsRow.compact
                text: "+ " + I18n.t("calendar.meeting")
                actionHint: I18n.t("calendar.empty.newNoKey")
                shortcutId: "cal.newEvent"
                onClicked: root.newMeetingRequested()
            }
        }
        PillButton {
            id: sourceWarning
            objectName: "calendar-source-warning"
            visible: !!root.sourceNotice
            small: toolsRow.compact
            enabled: !!root.sourceNotice && root.sourceNotice.canRefresh && !root.sourceNotice.source.busy
            Layout.columnSpan: calendarLayout.columns
            Layout.leftMargin: Theme.pagePadX
            Layout.rightMargin: Theme.pagePadX
            Layout.maximumWidth: Math.max(0, calendarLayout.width - Theme.pagePadX * 2)
            Layout.bottomMargin: Theme.spSm
            Layout.alignment: Qt.AlignLeft
            opacity: 1
            actionHint: text
            text: root.sourceNotice ? root.sourceNotice.text + (root.sourceNotice.source.busy ? " · " + I18n.t("calsub.status.busy")
                  : root.sourceNotice.canRefresh ? " ↻" : "") : ""
            contentItem: Text {
                text: sourceWarning.text
                textFormat: Text.PlainText
                color: Theme.warning
                font.pixelSize: Theme.fsSm
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            onClicked: if (root.sourceNotice) AppController.refreshCalendarSubscription(root.sourceNotice.source.id)
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0
            // APP-255: the Jira sprints that end in the range on screen, above
            // the grid. A fact from the last pull; nothing here moves a card.
            Flow {
                id: sprintRow
                objectName: "calendar-sprints"
                Layout.fillWidth: true
                Layout.leftMargin: Theme.spMd
                Layout.rightMargin: Theme.spMd
                Layout.topMargin: Theme.spXs
                Layout.bottomMargin: Theme.spXs
                visible: root.sprints.length > 0
                spacing: Theme.spSm
                // The first Jira sprint end shown (coach mark): where the mark
                // comes from, and that it changes nothing.
                CoachMarkHost {
                    visible: false
                    markId: "sprint"
                    when: root.visible && sprintRow.visible
                    anchorItem: sprintRow
                    sourceComponent: SprintCoachmark {
                        side: "below"
                        hint: AppController.coachMark
                        onShowSprint: (key, name, anchor) => root.openSprint(key, name, anchor, hint.profileId)
                    }
                }
                Repeater {
                    model: root.sprints
                    delegate: SprintMarker {
                        required property var modelData
                        sprint: modelData
                        width: Math.min(implicitWidth, sprintRow.width)
                        onOpenRequested: anchor => root.openSprint(modelData.key, modelData.name, anchor, AppController.activeProfileId)
                    }
                }
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                ZoomLoader {
                    id: gridLoader
                    visible: root.zoom !== "month"
                    sourceComponent: gridComp
                }
                ZoomLoader {
                    id: monthLoader
                    visible: root.zoom === "month"
                    sourceComponent: monthComp
                }
            }
        }
        UnscheduledRail {
            id: tray
            includeUndated: true
            readonly property WeekView grid: root.zoom !== "month" ? gridLoader.item as WeekView : null
            days: tray.grid ? tray.grid.days : []
            reservations: tray.grid ? tray.grid.spans : []
            hostVisible: root.activeView
            Layout.fillHeight: !root.trayBelow
            Layout.fillWidth: root.trayBelow
            Layout.preferredWidth: root.trayBelow ? root.width : root.trayW
            Layout.preferredHeight: !root.trayBelow ? -1 : tray.across ? Theme.px(84)
                : Math.min(Theme.px(200), Math.max(Theme.px(tray.findable ? 138 : 103), (root.height - toolsRow.height) * 0.30))
            compact: root.trayCompact
            visible: root.trayOpen && tray.totalCount > 0
            searchText: root.searchText
            prioritiesFilter: root.prioritiesFilter
            onTaskOpened: (id) => root.taskClicked(id)
            onScheduleRequested: (id) => root.scheduleRequested(id)
        }
    }

    // A picked tray task waits for a click on the grid; Esc lets it go.
    Keys.onEscapePressed: (event) => {
        if (tray.armedId) { tray.armedId = ""; event.accepted = true; }
        else event.accepted = false;
    }

    Component {
        id: gridComp
        WeekView {
            activeView: root.activeView && root.zoom !== "month"
            chrome: false
            zoom: gridLoader.inputs.zoom
            anchorDate: gridLoader.day
            filterDay: gridLoader.inputs.today
            searchText: gridLoader.inputs.search
            prioritiesFilter: gridLoader.inputs.priorities
            showArchived: gridLoader.inputs.archived
            layers: gridLoader.inputs.layers
            sourceWarning: root.sourceNotice ? root.sourceNotice.text : ""
            emptyAction: root.emptyAction
            onEmptyActionRequested: showLayers => root.useEmptyAction(showLayers)
            armedTaskId: tray.armedId
            armedFocus: tray.focusMode
            onArmedUsed: tray.armedId = ""
            onTaskClicked: (id) => root.taskClicked(id)
            onEventClicked: (id, occurrence) => root.eventClicked(id, occurrence)
            onEventEditRequested: (event, field) => root.eventEditRequested(event, field)
            onCreateRequested: (hour, day) => root.createRequested(hour, Math.min(24, hour + 1), day)
            onCreateRangeRequested: (startHour, endHour, day) => root.createRequested(startHour, endHour, day)
            onTaskCaptureRequested: (text) => root.taskCaptureRequested(text)
            onScheduleRequested: (id) => root.scheduleRequested(id)
            onDayRequested: (day) => root.dayRequested(day)
            onResetFilterRequested: root.resetFilterRequested()
        }
    }
    Component {
        id: monthComp
        MonthView {
            activeView: root.activeView && root.zoom === "month"
            chrome: false
            anchorDate: monthLoader.day
            filterDay: monthLoader.inputs.today
            searchText: monthLoader.inputs.search
            prioritiesFilter: monthLoader.inputs.priorities
            showArchived: monthLoader.inputs.archived
            layers: monthLoader.inputs.layers
            sourceWarning: root.sourceNotice ? root.sourceNotice.text : ""
            emptyAction: root.emptyAction
            onEmptyActionRequested: showLayers => root.useEmptyAction(showLayers)
            armedTaskId: tray.armedId
            onArmedUsed: tray.armedId = ""
            onTaskClicked: (id) => root.taskClicked(id)
            onEventClicked: (id, occurrence) => root.eventClicked(id, occurrence)
            onEventEditRequested: (event, field) => root.eventEditRequested(event, field)
            onDayRequested: (day) => root.dayRequested(day)
            onResetFilterRequested: root.resetFilterRequested()
        }
    }
}
