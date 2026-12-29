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
    signal eventClicked(string id, var occurrence)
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
    function _activateZoom() {
        if (root.zoom === "month") monthLoader.active = true;
        else gridLoader.active = true;
    }
    onZoomChanged: root._activateZoom()
    Component.onCompleted: root._activateZoom()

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
            AppController.offerCoachMark("sprint", { name: String(sp.name || ""), state: String(sp.state || ""),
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
    readonly property bool trayBelow: root.width <= Theme.px(720) || root.trayW < Theme.px(90)
    readonly property bool trayCompact: root.trayBelow || root.trayW < Theme.px(180)
    readonly property bool trayOpen: (AppController.appSettings.calendar || {}).showUndated === true
    function setTrayOpen(show) {
        const settings = JSON.parse(AppController.appSettingsJson || "{}");
        settings.calendar = Object.assign({}, settings.calendar || {}, { showUndated: show });
        AppController.appSettingsJson = JSON.stringify(settings);
        if (!show) tray.armedId = "";
    }

    readonly property string emptyAction: tray.count === 0
        ? I18n.keyHint("cal.newEvent", "calendar.empty.new", "calendar.empty.newNoKey")
        : root.trayOpen ? "" : I18n.t("calendar.empty.undated").arg(tray.count)
    function useEmptyAction(showLayers: bool): void {
        if (showLayers) {
            layerMenu.open();
        } else if (tray.count === 0) {
            root.newMeetingRequested();
        } else {
            root.setTrayOpen(true);
            Qt.callLater(() => {
                if (tray.visible && tray.count > 0) tray.focusRow(0);
            });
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
        Flow {
            Layout.columnSpan: calendarLayout.columns
            Layout.fillWidth: true
            Layout.leftMargin: Theme.pagePadX
            Layout.rightMargin: Theme.pagePadX
            Layout.bottomMargin: Theme.spMd
            spacing: Theme.spSm
            PillButton {
                id: layers
                objectName: "calendar-layers"
                small: true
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
            PillButton {
                objectName: "calendar-find-meeting"
                small: true
                shortcutId: "cal.findMeeting"
                text: I18n.t("calendar.findMeeting")
                onClicked: root.findMeetingRequested()
            }
            PillButton {
                objectName: "calendar-task-filter"
                visible: root.filteringTasks
                small: true
                text: I18n.t("calendar.taskFilter")
                onClicked: root.resetFilterRequested()
            }
            PillButton {
                objectName: "calendar-source-warning"
                visible: !!root.sourceNotice
                small: true
                enabled: !!root.sourceNotice && root.sourceNotice.canRefresh && !root.sourceNotice.source.busy
                text: root.sourceNotice ? root.sourceNotice.text + (root.sourceNotice.canRefresh ? " ↻" : "") : ""
                onClicked: if (root.sourceNotice) AppController.refreshCalendarSubscription(root.sourceNotice.source.id)
            }
            PillButton {
                objectName: "calendar-tray-toggle"
                visible: tray.count > 0
                small: true
                text: I18n.t("tray.title") + " · " + tray.count
                selected: root.trayOpen
                onClicked: root.setTrayOpen(!root.trayOpen)
            }
            PillButton {
                objectName: "calendar-new-event"
                small: true
                text: "+ " + I18n.t("calendar.meeting")
                shortcutId: "cal.newEvent"
                onClicked: root.newMeetingRequested()
            }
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
                    }
                }
                Repeater {
                    model: root.sprints
                    delegate: SprintMarker {
                        required property var modelData
                        sprint: modelData
                        width: Math.min(implicitWidth, sprintRow.width)
                        onOpenRequested: anchor => {
                            sprintItems.title = modelData.name;
                            sprintItems.sprintKey = modelData.key;
                            sprintItems.showAt(anchor);
                        }
                    }
                }
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Loader {
                    id: gridLoader
                    anchors.fill: parent
                    active: false
                    visible: root.zoom !== "month"
                    sourceComponent: gridComp
                }
                Loader {
                    id: monthLoader
                    anchors.fill: parent
                    active: false
                    visible: root.zoom === "month"
                    sourceComponent: monthComp
                }
            }
        }
        UndatedTray {
            id: tray
            hostVisible: root.activeView
            Layout.fillHeight: !root.trayBelow
            Layout.fillWidth: root.trayBelow
            Layout.preferredWidth: root.trayBelow ? root.width : root.trayW
            Layout.preferredHeight: root.trayBelow ? Math.min(Theme.px(200), root.height * 0.4) : -1
            compact: root.trayCompact
            visible: root.trayOpen && tray.count > 0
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
            zoom: root.zoom === "day" ? "day" : "week"
            searchText: root.searchText
            prioritiesFilter: root.prioritiesFilter
            showArchived: root.showArchived
            layers: Theme.calendarLayers
            sourceWarning: root.sourceNotice ? root.sourceNotice.text : ""
            emptyAction: root.emptyAction
            onEmptyActionRequested: showLayers => root.useEmptyAction(showLayers)
            armedTaskId: tray.armedId
            onArmedUsed: tray.armedId = ""
            onTaskClicked: (id) => root.taskClicked(id)
            onEventClicked: (id, occurrence) => root.eventClicked(id, occurrence)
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
            searchText: root.searchText
            prioritiesFilter: root.prioritiesFilter
            showArchived: root.showArchived
            layers: Theme.calendarLayers
            sourceWarning: root.sourceNotice ? root.sourceNotice.text : ""
            emptyAction: root.emptyAction
            onEmptyActionRequested: showLayers => root.useEmptyAction(showLayers)
            armedTaskId: tray.armedId
            onArmedUsed: tray.armedId = ""
            onTaskClicked: (id) => root.taskClicked(id)
            onEventClicked: (id, occurrence) => root.eventClicked(id, occurrence)
            onDayRequested: (day) => root.dayRequested(day)
            onResetFilterRequested: root.resetFilterRequested()
        }
    }
}
