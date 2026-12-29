pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp
import "QueryWords.js" as QueryWords
import "TaskDates.js" as TaskDates
import "KeyRules.js" as KeyRules
import "Motion.js" as Motion

// Tasks → List (APP-263, sheets H2-List / Q-List): the tasks the query lets
// through, one row each, in groups — by date (default: Overdue, Today,
// Tomorrow, This week, Next week, Later, No date), by status, by priority or
// by profile. A row: the status shape, the key, the title, a label, P0/P1 and
// the date on the right. "No date" starts folded with its count; a group
// folded or opened stays so. The keys are the board's: j k, Return, d, s,
// m, v / Space, e; a hint bar along the bottom in the bold style.
Item {
    id: root
    objectName: "task-list-view"

    property bool activeView: true
    property string searchText: ""
    property var prioritiesFilter: ({})
    // H2-List insets rows 8px, Q-List 10px (R3-034).
    readonly property int _rowInset: Style.fills ? Theme.spMd : Theme.spLg
    property bool showArchived: false
    // tickets | flat | date | status | priority | profile | month
    property string groupBy: "date"
    readonly property bool sheet: !_archive && (groupBy === "tickets" || groupBy === "flat")
    readonly property bool byRemoteStatus: QueryWords.tokens(root.searchText).some(w => /^-?(remote|трекер):/i.test(w))
    readonly property bool modern: sheet || (!_archive && groupBy === "status")
    readonly property bool wide: list.width >= Theme.px(600)
    readonly property int statusWidth: wide ? Theme.px(132) : Theme.statusRingSize
    readonly property int dateWidth: list.width > Theme.px(860) ? Theme.px(168) : (wide ? Theme.px(126) : Theme.px(96))
    readonly property bool showDate: Workspace.listCol("date") && (!modern || list.width >= Theme.px(360))
    readonly property int actionSpace: modern && wide ? Theme.px(44) + Theme.sp2xs : 0
    property var collapsedParents: ({})
    function toggleParent(id) {
        const next = Object.assign({}, root.collapsedParents);
        if (next[id]) delete next[id]; else next[id] = true;
        root.collapsedParents = next;
        root._layout();
    }
    signal taskClicked(string id)
    signal createRequested()
    signal archiveRequested()
    // "сбросить фильтр · Esc" under a filter that found nothing (DG-160).
    signal resetFilterRequested()
    // "show them" under "all done": the default "not done" lets go (EYE-27).
    signal showDoneRequested()
    // The default "не готово" is not a search (DG-020).
    readonly property bool _searching: root.searchText.replace(/(^|\s)is:open(?=\s|$)/gi, " ").trim().length > 0
                                       || root.activePriorities.length > 0

    readonly property var activePriorities: {
        const out = [];
        for (const k in root.prioritiesFilter) if (root.prioritiesFilter[k]) out.push(k);
        return out;
    }

    // The filter as words for "Ничего под «…»" (DG-160).
    readonly property string filterLabel: QueryWords.label(root.searchText, root.activePriorities)
    readonly property bool nothingFound: root.taskCount === 0 && root._searching
    // Nothing listed, no search, yet the profile has tasks: the default "not
    // done" hides them all. "No tasks yet" read as "your tasks are gone"
    // (EYE-27).
    readonly property int hiddenByDefault: root.taskCount === 0 && !root._searching && !root._archive
                                           ? Number(AppController.statusCounts["_total"] || 0) : 0
    // The archive (X-Oth-Archive-People): the list under "is:archived".
    readonly property bool _archive: QueryWords.asksArchived(root.searchText)

    // ── Rows ─────────────────────────────────────────────────────────
    // Built in C++ (AppController.taskListRows, views/TaskListGroups) and
    // laid out by a ListView, which builds only the rows on screen: a list of
    // a few thousand tasks costs a few dozen delegates.
    property var _all: []
    property var _rows: []
    // Rows that were not on screen before the last rebuild fade in
    // (APP-175); `_seen` is Motion.arrivals' memory, never a binding.
    property var _fresh: ({})
    readonly property var _seen: ({})
    property int taskCount: 0
    property bool _archivedOnly: false

    // Folded groups by groupId; "No date" is folded until opened. Kept in
    // the UI settings, so a group stays the way it was left.
    property var _folds: ({})
    function _asObject(v) {
        return (v && typeof v === "object") ? v : ({});
    }
    function _loadFolds() {
        const s = AppController.appSettings;
        root._folds = root._asObject(s.listFolds);
    }
    // "решить" on a row's tracker mark: the same here-vs-tracker dialog the
    // card opens (R3-144). Made on first use.
    Loader {
        id: conflictLoader
        active: false
        sourceComponent: SyncConflictDialog {
            onClosed: Qt.callLater(() => { conflictLoader.active = false; })
        }
    }
    function openConflict(id) {
        conflictLoader.active = true;
        const dlg = conflictLoader.item as SyncConflictDialog;
        if (dlg) dlg.showFor(AppController.taskById(id));
    }
    // How many groups the query left. The only group is never folded: the
    // "N без даты — посмотреть и решить" link landed on one folded line, and
    // j / d / s had nothing to act on (A1-1, A2-9, A5-17).
    property int _groupCount: 0
    function isFolded(groupId) {
        if (root._groupCount <= 1) return false;
        const v = root._folds[groupId];
        return v === undefined ? groupId === "none:" : !!v;
    }
    function toggleGroup(groupId) {
        const next = Object.assign({}, root._folds);
        next[groupId] = !root.isFolded(groupId);
        root._storeFolds(next);
        root._layout();
    }
    function _storeFolds(next) {
        root._folds = next;
        let s = {};
        try { s = JSON.parse(AppController.appSettingsJson || "{}") || {}; } catch (e) { s = {}; }
        s.listFolds = next;
        AppController.appSettingsJson = JSON.stringify(s);
    }
    readonly property var foldedSelection: {
        if (!root.activeView || AppController.selectionCount === 0)
            return { rows: [], groups: {} };
        const selection = new Set(AppController.selectedTaskIds);
        const hidden = [], groups = {};
        for (const r of root._all) {
            if (r.kind !== "task" || !selection.has(r.id)) continue;
            if (!root.isFolded(r.groupId) && !(r.parentId && root.collapsedParents[r.parentId] && !root._searching)) continue;
            hidden.push(r);
            groups[r.groupId] = (groups[r.groupId] || 0) + 1;
        }
        return { rows: hidden, groups: groups };
    }
    function revealSelected() {
        const hidden = root.foldedSelection.rows;
        if (!hidden.length) return;
        const folds = Object.assign({}, root._folds);
        const parents = Object.assign({}, root.collapsedParents);
        for (const r of hidden) {
            folds[r.groupId] = false;
            if (r.parentId) delete parents[r.parentId];
        }
        root.collapsedParents = parents;
        root._storeFolds(folds);
        root._layout();
        root.revealTask(hidden[0].id);
    }

    function refresh() {
        root._all = AppController.taskListRows(root.searchText, root.activePriorities, root.showArchived, root.groupBy);
        root._archivedOnly = !root._all.length && !root.showArchived && AppController.tasks.rowCount() > 0
            && !AppController.statusCounts["_total"];
        root._layout();
    }
    function _layout() {
        let groups = 0;
        for (let i = 0; i < root._all.length; i++)
            if (root._all[i].kind === "group") groups++;
        root._groupCount = groups;
        // Where the cursor was, to keep its place when its task leaves.
        const oldIds = root._taskIds();
        const oldAt = oldIds.indexOf(root.cursorTaskId);
        const out = [];
        let n = 0;
        for (let i = 0; i < root._all.length; i++) {
            const r = root._all[i];
            if (r.kind === "task") {
                n++;
                if (r.parentId && root.collapsedParents[r.parentId] && !root._searching) continue;
                if (root.isFolded(r.groupId)) continue;
            }
            out.push(r);
        }
        const keep = list.contentY;
        const ids = [];
        for (let i = 0; i < out.length; i++) if (out[i].kind === "task") ids.push(out[i].id);
        root._fresh = Motion.arrivals(root._seen, ids);
        root._rows = out;
        root.taskCount = n;
        list.contentY = Math.min(keep, Math.max(0, list.contentHeight - list.height));
        // The cursor's task left the list (s moved it out of "без даты", d
        // finished it): the row that took its place gets the cursor, so the
        // triage loop goes on and no key acts on a task nobody sees (A1-3).
        if (root.cursorTaskId && oldAt >= 0 && ids.indexOf(root.cursorTaskId) < 0) {
            if (ids.length === 0) root.clearCursor();
            else root.cursorTaskId = ids[Math.min(oldAt, ids.length - 1)];
        }
    }
    property bool _dirtyWhileHidden: false
    Timer { id: refreshSoon; interval: 0; onTriggered: root.refresh() }
    function flushPendingSearch() {
        if (!refreshSoon.running) return;
        refreshSoon.stop();
        root.refresh();
    }
    function _refreshSoon() {
        if (!root.activeView) {
            root._dirtyWhileHidden = true;
            return;
        }
        refreshSoon.restart();
    }
    onActiveViewChanged: {
        if (root.activeView && root._dirtyWhileHidden) {
            root._dirtyWhileHidden = false;
            root.refresh();
        }
    }
    onSearchTextChanged: _refreshSoon()
    onActivePrioritiesChanged: _refreshSoon()
    onShowArchivedChanged: _refreshSoon()
    onGroupByChanged: _refreshSoon()
    Connections {
        target: AppController.tasks
        function onDataChanged() { root._refreshSoon(); }
        function onRowsInserted() { root._refreshSoon(); }
        function onRowsRemoved() { root._refreshSoon(); }
        function onModelReset() { root._refreshSoon(); }
        function onRowsMoved() { root._refreshSoon(); }
    }
    Connections {
        target: AppController
        function onStatusesChanged() { root._refreshSoon(); }
        function onTodayChanged() { root._refreshSoon(); }
        function onActiveProfileChanged() { root.collapsedParents = ({}); root._refreshSoon(); }
    }
    Component.onCompleted: { root._loadFolds(); root.refresh(); }

    // ── Cursor and selection (the board's names, so Main's keys work) ──
    property string cursorTaskId: ""
    property bool cursorVisible: false
    property string hoveredTaskId: ""
    property string _anchorId: ""
    readonly property bool cardMenuOpen: menuHost.menuOpen
    readonly property bool dialogOpen: menuHost.menuOpen

    function _taskIds() {
        const out = [];
        for (let i = 0; i < root._rows.length; i++)
            if (root._rows[i].kind === "task") out.push(root._rows[i].id);
        return out;
    }
    function _indexOfTask(id) {
        for (let i = 0; i < root._rows.length; i++)
            if (root._rows[i].kind === "task" && root._rows[i].id === id) return i;
        return -1;
    }
    property string _spotlightTaskId: ""
    property int _spotlightSeq: 0
    function revealTask(taskId) {
        root.flushPendingSearch();
        const match = root._all.find(r => r.kind === "task" && r.id === taskId);
        if (match && root.isFolded(match.groupId)) root.toggleGroup(match.groupId);
        if (root.groupBy === "tickets") {
            const child = root._all.find(r => r.id === taskId && r.parentId);
            if (child && root.collapsedParents[child.parentId]) root.toggleParent(child.parentId);
        }
        const i = root._indexOfTask(taskId);
        if (i < 0) return;
        list.positionViewAtIndex(i, ListView.Center);
        root._spotlightTaskId = taskId;
        root._spotlightSeq++;
    }
    function clearCursor() {
        root.cursorTaskId = "";
        root.cursorVisible = false;
    }
    function moveCursor(dx, dy) {
        if (dy === 0) return;
        let ids = root._taskIds();
        // Only folded groups on screen: j opens the first one rather than
        // doing nothing under a "j k выбор" hint.
        if (ids.length === 0) {
            for (let i = 0; i < root._all.length; i++) {
                if (root._all[i].kind === "group" && root.isFolded(root._all[i].groupId)) {
                    root.toggleGroup(root._all[i].groupId);
                    break;
                }
            }
            ids = root._taskIds();
        }
        if (ids.length === 0) return;
        root.cursorVisible = true;
        const at = ids.indexOf(root.cursorTaskId);
        root.cursorTaskId = at < 0 ? ids[0] : ids[Math.max(0, Math.min(ids.length - 1, at + dy))];
        root._anchorId = "";
        root._reveal();
    }
    // Shift + j / k: a range from where it started.
    function extendSelection(dy) {
        const ids = root._taskIds();
        if (ids.length === 0) return;
        root.cursorVisible = true;
        let at = ids.indexOf(root.cursorTaskId);
        if (at < 0) { root.cursorTaskId = ids[0]; return; }
        if (!root._anchorId || ids.indexOf(root._anchorId) < 0) root._anchorId = root.cursorTaskId;
        at = Math.max(0, Math.min(ids.length - 1, at + dy));
        const a = ids.indexOf(root._anchorId);
        const anchor = root._anchorId;
        root.cursorTaskId = ids[at];
        root._anchorId = anchor;
        AppController.setSelectedTaskIds(ids.slice(Math.min(a, at), Math.max(a, at) + 1));
        root._reveal();
    }
    function _reveal() {
        const i = root._indexOfTask(root.cursorTaskId);
        if (i >= 0) list.positionViewAtIndex(i, ListView.Contain);
        if (root.cursorTaskId) AppController.markTaskSeen(root.cursorTaskId);
    }
    function _actionCardId() {
        if (root.cursorTaskId && root._indexOfTask(root.cursorTaskId) >= 0) return root.cursorTaskId;
        if (AppController.selectionCount === 1) return AppController.selectedTaskIds[0];
        return root.hoveredTaskId || "";
    }
    function openCursor() {
        if (!root.cursorTaskId || root._indexOfTask(root.cursorTaskId) < 0) { root.moveCursor(0, 1); return; }
        root.taskClicked(root.cursorTaskId);
    }
    function toggleCursorSelection() {
        if (!root.cursorTaskId || root._indexOfTask(root.cursorTaskId) < 0) { root.moveCursor(0, 1); return; }
        root.cursorVisible = true;
        AppController.toggleTaskSelection(root.cursorTaskId);
    }
    // Every task the filter lets through, folded groups included, as on the
    // board: Ctrl A took 60 of 1200 here and all 1200 there, and said nothing
    // about the folded rest (A3-16, A5-24). A big delete asks first (A1-28).
    function selectAllVisible() {
        root.flushPendingSearch();
        const ids = [];
        for (let i = 0; i < root._all.length; i++)
            if (root._all[i].kind === "task") ids.push(root._all[i].id);
        AppController.setSelectedTaskIds(ids);
    }
    function archiveCursor() {
        if (AppController.selectionCount > 0) {
            AppController.setSelectedTasksArchived(AppController.selectedArchivedCount() === 0);
            return;
        }
        const id = root._actionCardId();
        if (id) AppController.setArchived(id, !AppController.taskById(id).archived);
    }
    function openCursorMenu() {
        const id = root._actionCardId();
        if (!id) { root.moveCursor(0, 1); return; }
        root.cursorTaskId = id;
        root.cursorVisible = true;
        root._reveal();
        list.forceLayout();
        const row = list.itemAtIndex(root._indexOfTask(id));
        menuHost.taskId = id;
        menuHost.anchorItem = row || root;
        menuHost.releaseMenu();
        menuHost.openMenu();
    }
    function openTaskMenu(id) {
        menuHost.taskId = id;
        menuHost.anchorItem = root;
        menuHost.releaseMenu();
        menuHost.popup();
    }
    // z a: fold the group the cursor is in.
    function toggleCursorColumn() {
        const i = root._indexOfTask(root.cursorTaskId);
        if (i < 0) return;
        const r = root._rows[i];
        if (root.sheet) {
            if (root._searching || (!r.childCount && !r.parentId)) return;
            root.cursorTaskId = r.parentId || r.id;
            root.toggleParent(root.cursorTaskId);
            root._reveal();
        } else root.toggleGroup(r.groupId);
    }
    Connections {
        target: AppController
        function onSelectedTaskIdsChanged() { if (AppController.selectionCount === 0) root._anchorId = ""; }
    }

    TaskMenuHost {
        id: menuHost
        boardKeys: true
        onOpenRequested: root.taskClicked(menuHost.taskId)
    }

    // ── Layout ───────────────────────────────────────────────────────
    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            visible: root.sheet && root.taskCount > 0
            Layout.fillWidth: true
            Layout.leftMargin: Theme.pagePadX + root._rowInset
            Layout.rightMargin: Theme.pagePadX + root._rowInset
            Layout.topMargin: Theme.spMd
            Layout.bottomMargin: Theme.spMd
            spacing: Theme.spMd
            Text {
                Layout.fillWidth: true
                text: I18n.t("ticket.section")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Text {
                Layout.preferredWidth: root.statusWidth
                text: root.wide ? (root.byRemoteStatus ? I18n.t("query.key.remote") : I18n.t("task.status")) : ""
                elide: Text.ElideRight
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Text {
                visible: root.showDate
                Layout.preferredWidth: root.dateWidth
                text: I18n.t("list.datesHeader")
                color: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsXs
            }
            Item { visible: root.wide; implicitWidth: root.actionSpace; implicitHeight: 1 }
        }

        ListView {
            id: list
            objectName: "task-list"
            Layout.fillWidth: true
            Layout.fillHeight: root.taskCount > 0
            // Rows and headers sit inset from the query bar's edge (R3-034).
            Layout.leftMargin: Theme.pagePadX
            Layout.rightMargin: Theme.pagePadX
            // Quiet rows keep to a reading width (Q-List: 900 px, DG-032).
            Layout.maximumWidth: Style.fills || root.modern ? -1 : Theme.px(900)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root._rows
            cacheBuffer: 400
            reuseItems: true
            ScrollBar.vertical: ThinScrollBar {}
            // Room under the last row for the selection bar, which covered
            // half of it (A5-25).
            footer: Item { width: 1; height: Theme.sp2xl + (AppController.selectionCount > 0 ? Theme.px(42) + Theme.sp2xl : 0) }
            TapHandler { onTapped: { AppController.clearSelection(); root.clearCursor(); } }

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool isGroup: row.modelData.kind === "group"
                readonly property bool hasChildren: !!row.modelData.childCount
                readonly property bool nested: !!row.modelData.parentId
                readonly property bool showParent: root.modern && !row.nested && !!row.modelData.parentKey
                readonly property string taskId: row.isGroup ? "" : row.modelData.id
                readonly property string returnKey: "task:" + row.taskId
                // A tracker task's sync facts, for its mark (R3-144); only a
                // own row (this profile) can be one.
                readonly property var _task: !row.isGroup && row.modelData.own !== false
                    ? AppController.taskById(row.taskId) : null
                readonly property var ticket: row._task ? (row._task.ticket || ({})) : ({})
                width: list.width
                function _arrive() {
                    if (!row.isGroup && root._fresh[row.taskId]) { row.opacity = 0; rowFade.restart(); }
                    else { rowFade.stop(); row.opacity = 1; }
                }
                Component.onCompleted: row._arrive()
                ListView.onReused: row._arrive()
                NumberAnimation { id: rowFade; target: row; property: "opacity"; to: 1; duration: Theme.durPop; easing.type: Theme.easeEnter }
                height: row.isGroup ? groupHead.implicitHeight + (row.index === 0 ? Theme.spLg : Theme.sp2xl) + Theme.spMd
                                    : root.modern ? Theme.px(row.showParent ? 67 : 53) : Theme.px(36)

                // ── a group ──
                Item {
                    id: groupHead
                    visible: row.isGroup
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Theme.spMd
                    anchors.leftMargin: root._rowInset
                    implicitHeight: headRow.implicitHeight
                    readonly property bool folded: row.isGroup && root.isFolded(row.modelData.groupId)
                    RowLayout {
                        id: headRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        spacing: Theme.spMd
                        StatusRing {
                            visible: row.isGroup && row.modelData.key === "status"
                            category: row.isGroup && row.modelData.category ? row.modelData.category : "todo"
                        }
                        SectionHeader {
                            objectName: "list-group-" + (row.isGroup ? row.modelData.groupId : "")
                            title: row.isGroup ? root.groupTitle(row.modelData) : ""
                            // H2-List 15/600, Q-List 14/500 (R3-034).
                            titleSize: Style.fills ? Theme.fsLg : Theme.px(14)
                            titleWeight: Style.fills ? Theme.fwHeading : Theme.fwTitle
                            // Quiet group titles are plain (Q-List).
                            titleColor: groupToggleCA.hovered ? Theme.accentStrong
                                      : !Style.fills ? Theme.textMuted
                                      : row.isGroup && row.modelData.key === "today" ? Theme.signalNow
                                      : row.isGroup && row.modelData.key === "overdue" ? Theme.signalUrgent
                                      : Theme.text
                            note: !row.isGroup ? ""
                                : root.foldedSelection.groups[row.modelData.groupId]
                                    ? I18n.t("selection.hidden").arg(root.foldedSelection.groups[row.modelData.groupId])
                                : groupHead.folded ? (Style.chipFill ? I18n.count(row.modelData.count, "list.tasks") + " — " + I18n.t("list.expand")
                                                                     : "· " + row.modelData.count)
                                : root.groupNote(row.modelData)
                        }
                        Item { Layout.fillWidth: true }
                    }
                    ClickArea {
                        id: groupToggleCA
                        objectName: "list-group-toggle"
                        // The only group cannot fold (isFolded).
                        enabled: row.isGroup && root._groupCount > 1
                        label: (groupHead.folded ? I18n.t("list.expand") : I18n.t("list.collapse")) + " " + (row.isGroup ? root.groupTitle(row.modelData) : "")
                        showTip: false
                        onActivated: root.toggleGroup(row.modelData.groupId)
                    }
                }

                // ── a task ──
                Rectangle {
                    id: taskRow
                    objectName: "list-row"
                    visible: !row.isGroup
                    anchors.fill: parent
                    readonly property bool cursored: root.cursorVisible && root.cursorTaskId === row.taskId
                    readonly property bool selected: AppController.selectionCount >= 0 && AppController.isTaskSelected(row.taskId)
                    radius: root.sheet ? 0 : Theme.radiusMd
                    color: taskRow.selected || taskRow.cursored ? (root.modern ? Theme.accentSoft : Theme.surfaceCard)
                         : rowHover.hovered ? Theme.surfaceCardHover
                         : row.hasChildren ? Qt.tint(Theme.surfaceCard, Theme.withAlpha(Theme.accent, 0.045))
                         : root.modern ? Theme.surfaceCard : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                    // Out of step with the tracker: the edge says so, as on
                    // the card — amber / red in bold, a plain line in quiet.
                    border.width: rowMark.conflict || rowMark.pending ? 1 : 0
                    border.color: rowMark.conflict ? (Style.urgency ? Theme.danger : Theme.borderStrong)
                                : rowMark.pending ? (Style.urgency ? Theme.warning : Theme.borderStrong)
                                : "transparent"
                    Rectangle {
                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                        anchors.leftMargin: Theme.spMd; anchors.rightMargin: Theme.spMd
                        height: 1
                        color: Theme.border
                        visible: (root.modern || Style.chipFill) && !taskRow.cursored && !taskRow.selected
                    }
                    SpotlightPulse {
                        objectName: "list-row-spotlight"
                        radius: Theme.radiusMd
                        showBar: true
                        pulseSeq: !row.isGroup && root._spotlightTaskId === row.taskId ? root._spotlightSeq : 0
                    }
                    HoverHandler {
                        id: rowHover
                        onHoveredChanged: {
                            if (hovered) root.hoveredTaskId = row.taskId;
                            else if (root.hoveredTaskId === row.taskId) root.hoveredTaskId = "";
                        }
                    }
                    RowLayout {
                        // Over the row's MouseArea, so "вернуть" takes its own click.
                        z: 1
                        anchors.fill: parent
                        anchors.leftMargin: root._rowInset
                        anchors.rightMargin: root._rowInset
                        spacing: root.modern ? Theme.spMd : Theme.spLg
                        Item {
                            visible: root.groupBy === "tickets" && !root._archive
                            Layout.preferredWidth: Theme.px(row.nested ? 34 : 20)
                            Layout.fillHeight: true
                            Rectangle {
                                visible: row.nested
                                x: Theme.px(10)
                                width: 1
                                height: row.modelData.lastChild ? Math.ceil(parent.height / 2) : parent.height
                                color: Theme.borderStrong
                            }
                            Rectangle {
                                visible: row.nested
                                x: Theme.px(10)
                                y: Math.floor(parent.height / 2)
                                height: 1
                                width: parent.width - x
                                color: Theme.borderStrong
                            }
                            Icon {
                                visible: row.hasChildren
                                anchors.centerIn: parent
                                name: root.collapsedParents[row.taskId] && !root._searching ? "chevron-right" : "chevron-down"
                                color: foldParent.hovered ? Theme.accentStrong : Theme.textMuted
                            }
                            ClickArea {
                                id: foldParent
                                objectName: "list-fold-parent"
                                visible: row.hasChildren && !root._searching
                                enabled: visible
                                label: (root.collapsedParents[row.taskId] ? I18n.t("list.expand") : I18n.t("list.collapse")) + " " + String(row.modelData.key || "")
                                onActivated: root.toggleParent(row.taskId)
                            }
                        }
                        Item {
                            visible: !root.modern || taskRow.selected || taskRow.cursored
                            Layout.preferredWidth: Theme.statusRingSize
                            Layout.preferredHeight: Theme.statusRingSize
                            StatusRing {
                                id: ring
                                visible: !taskRow.selected
                                subject: row.taskId
                                category: row.isGroup ? "todo" : (row.modelData.category || "todo")
                            }
                            // Selected: a check in a circle (form, not colour).
                            Rectangle {
                                objectName: "list-row-check"
                                visible: taskRow.selected
                                anchors.fill: parent
                                radius: width / 2
                                color: Theme.text
                                Text {
                                    anchors.centerIn: parent
                                    textFormat: Text.PlainText
                                    text: "✓"
                                    color: Theme.bg
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    font.weight: Theme.fwTitle
                                }
                            }
                            CursorBar {
                                anchors.left: parent.left
                                anchors.top: parent.bottom
                                anchors.topMargin: Theme.spXs
                                shown: taskRow.cursored
                            }
                        }
                        TicketSource {
                            visible: root.modern && !row.isGroup && provider.length > 0
                            provider: String(row.modelData.provider || "")
                        }
                        Text {
                            objectName: "list-row-key"
                            visible: (root.modern || Style.chipFill) && !root._archive && Workspace.listCol("key")
                                     && (!root.modern || list.width >= Theme.px(420))
                            Layout.preferredWidth: root.modern ? Math.min(implicitWidth, Theme.px(root.wide ? 195 : 108)) : Theme.px(68)
                            text: row.isGroup ? "" : row.modelData.key
                            textFormat: Text.PlainText
                            color: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            elide: Text.ElideMiddle
                            HoverHandler { id: keyHover }
                            ToolTip.visible: keyHover.hovered && truncated
                            ToolTip.text: text
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: Theme.sp2xs
                            Text {
                                objectName: "list-row-title"
                                Layout.fillWidth: true
                                text: row.isGroup ? "" : row.modelData.title
                                textFormat: Text.PlainText
                                color: rowMark.gone || root._archive ? Theme.textMuted : Theme.text
                                font.strikeout: rowMark.gone
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsMd
                                font.weight: row.hasChildren ? Theme.fwTitle : root._archive || root.modern ? Theme.fwBody : Theme.fwTaskTitle
                                elide: Text.ElideRight
                            }
                            Text {
                                visible: row.showParent
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: row.showParent ? "↳ " + row.modelData.parentKey + (row.modelData.parentTitle ? " · " + row.modelData.parentTitle : "") : ""
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                                elide: Text.ElideRight
                            }
                        }
                        // A merge / pull request's two dots (dogfood 2026-10-20 item 9).
                        MrDots {
                            objectName: "list-row-mr"
                            Layout.alignment: Qt.AlignVCenter
                            task: row._task
                        }
                        TrackerMark {
                            id: rowMark
                            objectName: "list-row-mark"
                            Layout.maximumWidth: Theme.px(320)
                            elide: Text.ElideRight
                            taskId: row.taskId
                            ticket: row.ticket
                            trackerName: row.ticket.provider ? String((AppController.providerBadges[row.ticket.provider] || {}).name || "") : ""
                            writeOn: IntegrationActivity.canPublishStatus(row.ticket)
                            onResolveRequested: root.openConflict(row.taskId)
                        }
                        Rectangle {
                            objectName: "list-row-label"
                            visible: !root.modern && Style.chipFill && !root._archive && !row.isGroup && String(row.modelData.label || "").length > 0
                                     && root.width >= Theme.px(560) && Workspace.listCol("label")
                            radius: Theme.radiusSm
                            color: Theme.chipBg
                            implicitWidth: Math.min(Theme.px(120), labelT.implicitWidth + 2 * Theme.spSm)
                            implicitHeight: labelT.implicitHeight + 2 * Theme.sp2xs
                            Text {
                                id: labelT
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, Theme.px(120) - 2 * Theme.spSm)
                                elide: Text.ElideRight
                                text: row.isGroup ? "" : String(row.modelData.label || "")
                                textFormat: Text.PlainText
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        Text {
                            objectName: "list-row-key-quiet"
                            visible: !root.modern && !Style.chipFill && !root._archive && Workspace.listCol("key")
                            text: row.isGroup ? "" : row.modelData.key
                            textFormat: Text.PlainText
                            color: Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                        }
                        Text {
                            objectName: "list-row-priority"
                            visible: !root.modern && !root._archive && Workspace.listCol("priority")
                            readonly property string pri: row.isGroup ? "" : String(row.modelData.priority || "")
                            Layout.preferredWidth: Theme.px(24)
                            textFormat: Text.PlainText
                            text: Theme.priorityShown(pri) ? pri : ""
                            color: Theme.priorityInk(pri)
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                        RowLayout {
                            visible: root.wide && row.hasChildren
                            spacing: Theme.spXs
                            Rectangle {
                                implicitWidth: Theme.px(42)
                                implicitHeight: Theme.px(4)
                                radius: height / 2
                                color: Theme.panel3
                                Rectangle {
                                    height: parent.height
                                    width: row.hasChildren ? parent.width * row.modelData.childrenDone / row.modelData.childCount : 0
                                    radius: parent.radius
                                    color: Theme.accent
                                }
                            }
                            Text {
                                textFormat: Text.PlainText
                                text: row.hasChildren ? row.modelData.childrenDone + "/" + row.modelData.childCount : ""
                                color: Theme.textMuted
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        RowLayout {
                            visible: root.sheet
                            Layout.preferredWidth: root.statusWidth
                            Layout.minimumWidth: root.statusWidth
                            Layout.maximumWidth: root.statusWidth
                            spacing: Theme.spXs
                            StatusRing {
                                id: statusMark
                                category: String(row.modelData.category || "todo")
                                ink: category === "done" ? Theme.success : category === "prog" ? Theme.signalNow
                                    : category === "blocked" ? Theme.signalUrgent : Theme.textMuted
                            }
                            Text {
                                visible: root.wide
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                objectName: "list-row-status-name"
                                text: root.byRemoteStatus ? String(row.modelData.remoteStatus || "—") : String(row.modelData.statusName || "")
                                elide: Text.ElideRight
                                color: statusMark.ink
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSm
                            }
                        }
                        // The archive row's facts: "APP-111 · 6 окт", the key and the
                        // day it left (R3-055).
                        Text {
                            objectName: "list-row-archived"
                            visible: root._archive
                            text: row.isGroup ? "" : root.archivedFacts(row.modelData)
                            textFormat: Text.PlainText
                            color: Theme.textDim
                            font.family: Theme.fontUi
                            font.features: Theme.tabularNums
                            font.pixelSize: Theme.fsSm
                        }
                        Column {
                            id: dateCell
                            visible: !root._archive && root.showDate
                            Layout.preferredWidth: root.modern ? root.dateWidth : root.width > Theme.px(860) ? Theme.px(176) : (root.width < Theme.px(560) ? Theme.px(96) : Theme.px(126))
                            Layout.minimumWidth: Layout.preferredWidth
                            Layout.maximumWidth: Layout.preferredWidth
                            spacing: root.modern ? Theme.sp2xs : 0
                            readonly property var dates: row.isGroup ? null : root.rowDates(row.modelData, width < Theme.px(152))
                            readonly property bool urgent: !!dates && dates.due && row.modelData.category !== "done"
                            HoverHandler { id: datesHover }
                            ToolTip.visible: datesHover.hovered && dates !== null
                            ToolTip.text: dates ? dates.full : ""
                            Text {
                                objectName: "list-row-date"
                                width: parent.width
                                elide: Text.ElideRight
                                horizontalAlignment: root.sheet ? Text.AlignLeft : Text.AlignRight
                                textFormat: Text.PlainText
                                text: dateCell.dates ? dateCell.dates.first : ""
                                color: dateCell.urgent && dateCell.dates.days < 0 ? Theme.signalUrgent
                                     : dateCell.urgent && dateCell.dates.days === 0 ? Theme.signalNow : Theme.textMuted
                                font.family: Theme.fontUi
                                font.features: Theme.tabularNums
                                font.pixelSize: root.modern && dateCell.width >= Theme.px(152) ? Theme.fsSm : Theme.fsXs
                            }
                            Text {
                                objectName: "list-row-planned-date"
                                visible: text.length > 0
                                width: parent.width
                                elide: Text.ElideRight
                                horizontalAlignment: root.sheet ? Text.AlignLeft : Text.AlignRight
                                textFormat: Text.PlainText
                                text: dateCell.dates ? dateCell.dates.second : ""
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.features: Theme.tabularNums
                                font.pixelSize: Theme.fsXs
                            }
                        }
                        // Inline quick actions on hover (timer toggle & mark done)
                        Row {
                            id: rowQuickActions
                            visible: !root._archive && !row.isGroup && row.taskId.length > 0 && (root.modern ? root.wide : rowHover.hovered)
                            Layout.preferredWidth: root.modern ? root.actionSpace : implicitWidth
                            Layout.minimumWidth: root.modern ? root.actionSpace : implicitWidth
                            opacity: rowHover.hovered ? 1 : 0
                            enabled: rowHover.hovered
                            spacing: Theme.sp2xs
                            readonly property bool timing: !!(row._task && row._task.isTiming)
                            Rectangle {
                                width: Theme.px(22); height: Theme.px(22); radius: Theme.px(11)
                                color: rowQuickActions.timing ? Theme.accentSoft : (rqaTimerCA.hovered ? Theme.panel3 : "transparent")
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: rowQuickActions.timing ? "pause" : "timer"
                                    size: Theme.px(12)
                                    color: rowQuickActions.timing ? Theme.accentStrong : (rqaTimerCA.hovered ? Theme.text : Theme.textMuted)
                                }
                                ClickArea {
                                    id: rqaTimerCA
                                    enabled: rowQuickActions.visible
                                    label: rowQuickActions.timing ? I18n.t("today.pauseFocus") : I18n.t("task.quickTimer")
                                    onActivated: {
                                        if (rowQuickActions.timing) AppController.stopTaskTimer(row.taskId);
                                        else AppController.startTaskTimer(row.taskId);
                                    }
                                }
                            }
                            Rectangle {
                                width: Theme.px(22); height: Theme.px(22); radius: Theme.px(11)
                                color: rqaDoneCA.hovered ? Theme.withAlpha(Theme.success, 0.2) : "transparent"
                                Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: "check"
                                    size: Theme.px(12)
                                    color: rqaDoneCA.hovered ? Theme.success : Theme.textMuted
                                }
                                ClickArea {
                                    id: rqaDoneCA
                                    enabled: rowQuickActions.visible
                                    label: I18n.t("task.quickDone")
                                    onActivated: AppController.toggleDone([row.taskId])
                                }
                            }
                        }
                        // The archive's main action on the current row (DG-161,
                        // X-Oth-Archive-People): "вернуть", the same restore as
                        // the task menu. No key hint: no key is bound to it.
                        Text {
                            objectName: "list-row-restore"
                            readonly property bool shown: root._archive && !row.isGroup && !!row.modelData.archived
                                                          && (taskRow.cursored || rowHover.hovered)
                            Layout.preferredWidth: restoreMetrics.advanceWidth
                            opacity: shown ? 1 : 0
                            visible: root._archive
                            textFormat: Text.PlainText
                            text: I18n.t("list.restore")
                            color: restoreCA.hovered ? Theme.text : Theme.textMuted
                            Behavior on color { ColorAnimation { duration: Theme.durTap; easing.type: Theme.easeEnter } }
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsSm
                            font.underline: restoreCA.hovered
                            TextMetrics { id: restoreMetrics; font.family: Theme.fontUi; font.pixelSize: Theme.fsSm; text: I18n.t("list.restore") }
                            ClickArea {
                                id: restoreCA
                                enabled: parent.shown
                                label: parent.text
                                onActivated: AppController.setArchived(row.taskId, false)
                            }
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: !row.isGroup
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) { root.openTaskMenu(row.taskId); return; }
                            if (mouse.modifiers & Qt.ControlModifier) {
                                AppController.toggleTaskSelection(row.taskId);
                                return;
                            }
                            if (mouse.modifiers & Qt.ShiftModifier) {
                                const ids = root._taskIds();
                                const a = Math.max(0, ids.indexOf(root.cursorTaskId));
                                const b = ids.indexOf(row.taskId);
                                AppController.setSelectedTaskIds(ids.slice(Math.min(a, b), Math.max(a, b) + 1));
                                return;
                            }
                            if (AppController.selectionCount > 0) AppController.clearSelection();
                            root.cursorTaskId = row.taskId;
                            root.cursorVisible = false;
                            root.taskClicked(row.taskId);
                        }
                    }
                    Accessible.role: Accessible.Button
                    Accessible.name: row.isGroup ? "" : row.modelData.key + " " + row.modelData.title
                }
            }
        }

        // Nothing matches the query: say so, once, in the middle (X-Err-Empty).
        Item { visible: root.taskCount === 0; Layout.fillHeight: true }
        EmptyState {
            objectName: "list-empty"
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(root.width - 96, 360)
            visible: root.taskCount === 0
            title: root.nothingFound ? I18n.t("view.empty.noMatchFor").arg(root.filterLabel)
                 : root.hiddenByDefault > 0 ? I18n.t("list.empty.allDone")
                 : root._archivedOnly ? I18n.t("board.empty.archivedTitle") : I18n.t("list.empty")
            // Where the filter would find something (A3-13).
            hint: root.nothingFound ? AppController.matchesElsewhere(root.searchText)
                : root.hiddenByDefault > 0 ? I18n.count(root.hiddenByDefault, "list.empty.hiddenDone") : ""
            line: root.nothingFound ? I18n.t("view.empty.resetFilter")
                : root.hiddenByDefault > 0 ? I18n.t("list.empty.showDone")
                : root._archivedOnly ? I18n.keyHint("view.archive", "board.empty.archivedHint", "filter.showArchived")
                : I18n.keyHint("task.new", "tasks.empty.line", "keys.row.newTask")
            lineLink: true
            onLineActivated: {
                if (root.nothingFound) root.resetFilterRequested();
                else if (root.hiddenByDefault > 0) root.showDoneRequested();
                else if (root._archivedOnly) root.archiveRequested();
                else root.createRequested();
            }
        }
        Item { visible: root.taskCount === 0; Layout.fillHeight: true }

        // The keys along the bottom (H2-List), in the bold style.
        Rectangle {
            objectName: "list-hints"
            Layout.fillWidth: true
            // The selection bar takes this place with its own keys (A5-25).
            visible: Style.keyHints && AppController.selectionCount === 0
            implicitHeight: hintRow.implicitHeight > 0 ? hintRow.implicitHeight + 2 * Theme.spLg : 0
            color: Theme.bg
            Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Theme.border }
            Flow {
                id: hintRow
                anchors.right: parent.right
                anchors.rightMargin: Theme.sp2xl
                anchors.left: parent.left
                anchors.leftMargin: Theme.sp2xl
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.spXl
                Repeater {
                    model: Style.keyHints ? root.listHints(AppController.shortcuts) : []
                    delegate: Row {
                        id: hint
                        required property var modelData
                        spacing: Theme.spXs
                        Text {
                            textFormat: Text.PlainText
                            objectName: "list-key-" + hint.modelData[1]
                            text: hint.modelData[0]
                            color: Theme.text
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.fsXs
                            font.weight: Theme.fwTitle
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.t(hint.modelData[1])
                            color: Theme.textMuted
                            font.family: Theme.fontUi
                            font.pixelSize: Theme.fsXs
                        }
                    }
                }
            }
        }
    }

    // ── Text ─────────────────────────────────────────────────────────
    // Use the effective binding, including a secondary key if the main
    // one is cleared. The classic scheme marks with Space instead of V.
    function listHints(shortcuts) {
        const chords = KeyRules.preferredBindings(shortcuts);
        function keys(action) {
            return AppController.keyText(chords[action] || "");
        }
        const move = [keys("board.cursorDown"), keys("board.cursorUp")].filter(Boolean).join(" ");
        const mark = (AppController.keymapScheme === "vim" && keys("selection.toggle")) || keys("board.toggleSelect");
        return [[move, "list.hint.move"], [keys("task.done"), "list.hint.done"], [keys("task.schedule"), "list.hint.schedule"],
                [keys("board.open"), "list.hint.open"], [keys("board.cardMenu"), "list.hint.menu"],
                [keys("hotkeys.open"), "list.hint.keys"], [mark, "list.hint.mark"]].filter(item => item[0].length > 0);
    }

    function groupTitle(g) {
        if (g.key === "status") return g.name || g.value;
        if (g.key === "priority") return g.value.length > 0 ? g.value : I18n.t("list.group.noPriority");
        if (g.key === "profile") return g.value;
        if (g.key === "month") {
            if (!g.from || !g.from.getTime) return I18n.t("list.group.none");
            const m = I18n.monthName(g.from.getMonth());
            const name = m.charAt(0).toUpperCase() + m.slice(1);
            return g.from.getFullYear() === new Date().getFullYear() ? name : name + " " + g.from.getFullYear();
        }
        return I18n.t("list.group." + g.key);
    }
    function groupNote(g) {
        // "Октябрь 6": an archive month carries its count (R3-056).
        if (g.key === "month") return String(g.count);
        const from = g.from, to = g.to;
        if (!from || !from.getTime) return "";
        if (g.key === "today" || g.key === "tomorrow") return I18n.fmtDate(from, "weekdayDay");
        if (g.key === "week") return I18n.t("list.until").arg(I18n.fmtDate(to, "weekdayDay"));
        if (g.key === "nextWeek") {
            const sameMonth = from.getMonth() === to.getMonth();
            return (sameMonth ? String(from.getDate()) : I18n.fmtDate(from, "dayMonth")) + " – " + I18n.fmtDate(to, "dayMonth");
        }
        return "";
    }
    function archivedFacts(r) {
        const c = r.changed;
        const day = c && c.getTime && !isNaN(c.getTime()) ? I18n.fmtDate(c, "dayMonth") : "";
        return day.length > 0 ? r.key + " · " + day : r.key;
    }
    // A scheduled start is a plan. Only a deadline can be overdue.
    // Two times on one day still describe two distinct commitments.
    function rowDates(r, compact) {
        const due = r.due && r.due.getTime && !isNaN(r.due.getTime());
        const plan = r.when && r.when.getTime && !isNaN(r.when.getTime());
        if (!due && !plan) return null;
        const today = AppController.today;
        const when = due ? r.due : r.when;
        const timed = due ? !!r.dueHasTime : !!r.whenHasTime;
        const days = TaskDates.daysFrom(when, today);
        const same = due && plan && TaskDates.sameSlot(when, timed, r.when, !!r.whenHasTime);
        const label = same ? "list.sameDate" : due ? "list.due" : "list.plan";
        const second = due && plan && !same;
        function dateText(d, hasTime) {
            if (!compact) return TaskDates.rowText(d, hasTime, today, !Style.fills);
            if (hasTime && TaskDates.daysFrom(d, today) === 0) return I18n.fmtTime(d);
            return I18n.fmtDate(d, "dayMonth") + (hasTime ? " " + I18n.fmtTime(d) : "");
        }
        function full(d, hasTime) {
            return I18n.fmtDate(d, "dayMonthYear") + (hasTime ? " " + I18n.fmtTime(d) : "");
        }
        return {
            due: !!due, days: days,
            first: I18n.t(label).arg(dateText(when, timed)),
            second: second ? I18n.t("list.plan").arg(dateText(r.when, r.whenHasTime)) : "",
            full: I18n.t(label).arg(full(when, timed))
                + (second ? "\n" + I18n.t("list.plan").arg(full(r.when, r.whenHasTime)) : "")
        };
    }
}
