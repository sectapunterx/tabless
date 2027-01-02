pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import TodoCpp
import "QueryWords.js" as QueryWords
import "TaskViewport.js" as TaskViewport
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
    // A reply in a modal saves on each edit. Keep the saved model live, but
    // rebuild the list behind it only once when it is usable again.
    property bool deferEdits: false
    property bool _pendingEdits: false
    onDeferEditsChanged: {
        if (!root.deferEdits && root._pendingEdits)
            root._refreshSoon();
    }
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
    readonly property bool stackKey: root.modern && list.width < Theme.px(870)
    readonly property bool roomy: Theme.roomyAt(root.width, root.Window.height || root.height)
    readonly property int statusWidth: wide ? Theme.px(132) : Theme.statusRingSize
    readonly property int dateWidth: list.width > Theme.px(860) ? Theme.px(190) : (wide ? Theme.px(136) : Theme.px(102))
    readonly property int keyWidth: list.width < Theme.px(900) || !root.modern ? 0
        : Math.min(Theme.px(164), Math.round(list.width * 0.13))
    readonly property bool showDate: Workspace.listCol("date") && (!modern || list.width >= Theme.px(360))
    readonly property int actionSpace: wide ? Theme.px(44) + Theme.sp2xs : 0
    property var collapsedParents: ({})
    function toggleParent(id) {
        const next = Object.assign({}, root.collapsedParents);
        if (next[id]) delete next[id]; else next[id] = true;
        if (next[id] && root._ticketBranch && root._ticketBranch.parentId === id) {
            root.cursorTaskId = id;
            root._anchorId = "";
        }
        root.collapsedParents = next;
        root._layout();
    }
    RelatedIssueHost {
        id: relatedIssue
        onOpenTask: id => root.taskClicked(id)
    }
    signal taskClicked(string id)
    signal otherProfileTaskClicked(string id, string profileId)
    signal createRequested()
    signal archiveRequested()
    // "сбросить фильтр · Esc" under a filter that found nothing (DG-160).
    signal resetFilterRequested()
    // "show them" under "all done": the default "not done" lets go (EYE-27).
    signal showDoneRequested()
    // The default "open" filter is not a search (DG-020).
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
    property bool _doneElsewhere: false
    readonly property bool _onlyCompleted: root.hiddenByDefault > 0 || root._doneElsewhere
    // The archive (X-Oth-Archive-People): the list under "is:archived".
    readonly property bool _archive: QueryWords.asksArchived(root.searchText)

    // ── Rows ─────────────────────────────────────────────────────────
    // Built in C++ (AppController.taskListRows, views/TaskListGroups) and
    // laid out by a ListView, which builds only the rows on screen: a list of
    // a few thousand tasks costs a few dozen delegates.
    property var _rows: []
    // Assigning a QVariantList to a second QML property can convert every
    // map again. Keep the unabridged list separately only during a fold.
    property var _foldedSource: null
    function _allRows() { return root._foldedSource || root._rows; }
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
        return root._folded(groupId, null);
    }
    function _folded(groupId, header) {
        if (root._groupCount <= 1) return false;
        let v = root._folds[groupId];
        if (v === undefined && root.groupBy === "profile") {
            // Previous releases persisted this fold by profile name.
            const group = header || root._allRows().find(g => g.kind === "group" && g.groupId === groupId);
            if (group) v = root._folds["profile:" + group.value];
        }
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
        if (!root.activeView || AppController.selectionCount === 0 || !root._foldedSource)
            return { rows: [], groups: {} };
        const selection = new Set(AppController.selectedTaskIds);
        const hidden = [], groups = {};
        let folded = false;
        for (const r of root._foldedSource) {
            if (r.kind === "group") {
                folded = root._folded(r.groupId, r);
                continue;
            }
            if (r.own === false || !selection.has(r.id)) continue;
            if (!folded && !(r.parentId && root.collapsedParents[r.parentId] && !root._searching)) continue;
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

    property var _beforeFilter: null
    property var _paused: null
    function _rowKey(r) {
        return r.kind === "group" ? "group:" + r.groupId : JSON.stringify([r.profileId, r.id]);
    }
    function _keyAt(index) {
        const row = root._rows[index];
        return row ? root._rowKey(row) : "";
    }
    function _rowKeys() { return root._rows.map(r => root._rowKey(r)); }
    function _place() {
        return { owner: AppController.activeProfileId, group: root.groupBy, query: root.searchText,
                 anchor: TaskViewport.capture(list, root._rowKeys, root._keyAt) };
    }
    function _restorePlace() {
        if (!root.activeView || refreshSoon.running) return;
        // An empty result gives the available height to the empty state.
        // On the way back wait for the real viewport before moving the list.
        if (root._rows.length && (list.height <= 0 || !list.count)) return;
        const leaving = !root._searching && root._beforeFilter;
        const place = leaving || root._paused;
        root._paused = null;
        if (leaving) root._beforeFilter = null;
        if (place && place.owner === AppController.activeProfileId && place.group === root.groupBy
                && (leaving || place.query === root.searchText))
            TaskViewport.restore(list, place.anchor, root._rowKeys, root._keyAt);
    }
    function refresh() {
        // A synchronous refresh (e.g. Enter in search) consumes the same
        // pending snapshot as the next frame, including the initial one.
        refreshSoon.stop();
        root._dirtyWhileHidden = false;
        root._pendingEdits = false;
        if (root._searching && !root._beforeFilter && root.activeView)
            root._beforeFilter = root._paused || root._place();
        if (root._paused || (!root._searching && root._beforeFilter)) Qt.callLater(root._restorePlace);
        root._layout(true);
        // The profile grouping also lists inactive workspaces. Only check
        // those when empty, and never present the local count as their total.
        const empty = !root.taskCount && !root._searching && !root._archive;
        const elsewhere = empty && root.groupBy === "profile"
            && AppController.profiles.some(p => p.id !== AppController.activeProfileId && p.tasks > 0);
        root._doneElsewhere = elsewhere && !!AppController.matchesElsewhere("is:done");
        root._archivedOnly = empty && !root._doneElsewhere
            && (elsewhere || AppController.tasks.rowCount() > 0) && !AppController.statusCounts["_total"];
    }
    function _layout(reload = false) {
        const hadFold = !!root._foldedSource;
        const rows = reload
            ? AppController.taskListRows(root.searchText, root.activePriorities, root.showArchived, root.groupBy)
            : root._allRows();
        // Group headers precede exactly `count` members. The flat and
        // ticket lenses have no headers, even with multiple date buckets.
        let groups = 0;
        for (let i = 0; i < rows.length; ) {
            const header = rows[i];
            if (header.kind !== "group") break;
            groups++;
            i += 1 + Number(header.count);
        }
        root._groupCount = groups;
        // Build a projection only when an actual fold hides a row.
        const ids = [];
        const collapsed = !root._searching && root.collapsedParents;
        let out = null, folded = false;
        for (let i = 0; i < rows.length; ++i) {
            const r = rows[i];
            if (r.kind === "group") {
                folded = root._folded(r.groupId, r);
            } else if (folded || (collapsed && r.parentId && collapsed[r.parentId])) {
                if (!out) out = rows.slice(0, i);
                continue;
            } else if (r.own !== false) {
                ids.push(r.id);
            }
            if (out) out.push(r);
        }
        // Only a departing cursor needs its ordinal in the old snapshot.
        const oldAt = root.cursorTaskId && !ids.includes(root.cursorTaskId)
            ? root._taskIds().indexOf(root.cursorTaskId) : -1;
        const keep = list.contentY - list.originY;
        root._fresh = Motion.arrivals(root._seen, ids);
        if (out && (reload || !hadFold)) root._foldedSource = rows;
        else if (!out && hadFold) root._foldedSource = null;
        if (reload || out || hadFold) root._rows = out || rows;
        if (root._other && root._otherIndex() < 0) root.clearCursor();
        if (root.hoveredTaskId && !ids.includes(root.hoveredTaskId)) root.hoveredTaskId = "";
        root.taskCount = rows.length - groups;
        list.contentY = list.originY + Math.min(Math.max(0, keep), Math.max(0, list.contentHeight - list.height));
        // The cursor's task left the list (s moved it out of "без даты", d
        // finished it): the row that took its place gets the cursor, so the
        // triage loop goes on and no key acts on a task nobody sees (A1-3).
        if (root.cursorTaskId && oldAt >= 0) {
            if (ids.length === 0) root.clearCursor();
            else root.cursorTaskId = ids[Math.min(oldAt, ids.length - 1)];
        }
    }
    property bool _dirtyWhileHidden: false
    Timer { id: refreshSoon; interval: 0; onTriggered: root.refresh() }
    function flushPendingSearch() {
        if (!refreshSoon.running && (!root._pendingEdits || root.deferEdits)) return;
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
        if (!root.activeView) {
            root._paused = list.count > 0 ? root._place() : null;
            if (refreshSoon.running) {
                refreshSoon.stop();
                root._dirtyWhileHidden = true;
            }
        } else if (root._dirtyWhileHidden) {
            root._dirtyWhileHidden = false;
            root._refreshSoon();
        } else if (root._paused) Qt.callLater(root._restorePlace);
    }
    onSearchTextChanged: _refreshSoon()
    onActivePrioritiesChanged: _refreshSoon()
    onShowArchivedChanged: _refreshSoon()
    onGroupByChanged: _refreshSoon()
    Connections {
        target: AppController.tasks
        function onDataChanged() {
            if (root.deferEdits) root._pendingEdits = true;
            else root._refreshSoon();
        }
        function onRowsInserted() { root._refreshSoon(); }
        function onRowsRemoved() { root._refreshSoon(); }
        function onModelReset() { root._refreshSoon(); }
        function onRowsMoved() { root._refreshSoon(); }
    }
    Connections {
        target: AppController
        function onStatusesChanged() { root._refreshSoon(); }
        function onTodayChanged() { root._refreshSoon(); }
        function onSyncNewTaskIdsChanged() { if (root._searching) root._refreshSoon(); }
        function onProfilesChanged() { if (root.groupBy === "profile") root._refreshSoon(); }
        function onActiveProfileChanged() {
            root._beforeFilter = null;
            root._paused = null;
            root._spotlightTaskId = "";
            root.clearCursor();
            root.hoveredTaskId = "";
            root.collapsedParents = ({});
            otherMenu.close();
            listCi.close();
            // The same local id may exist in the new workspace. Discard
            // the old list before the next deferred layout can accept input.
            root._foldedSource = null;
            root._rows = [];
            root._refreshSoon();
        }
    }
    // The host binds the query and grouping once Loader.item exists,
    // after completion. Never build an unfiltered list just before it.
    Component.onCompleted: { root._loadFolds(); root._refreshSoon(); }

    // ── Cursor and selection (the board's names, so Main's keys work) ──
    property string cursorTaskId: ""
    // Cross-profile rows are navigable, but never export a task id to
    // main-window shortcuts or the local selection model.
    property var _other: null
    onCursorTaskIdChanged: if (root.cursorTaskId) root._other = null
    function _otherIndex(): int {
        if (!root._other) return -1;
        return root._rows.findIndex(r => r.kind === "task" && r.own === false
                                    && r.profileId === root._other.profileId && r.id === root._other.id);
    }
    function _focusRow(r: var) {
        root.cursorTaskId = r.own === false ? "" : r.id;
        root._other = r.own === false ? r : null;
        root.cursorVisible = true;
        root._anchorId = "";
        if (root._other && AppController.selectionCount > 0) AppController.clearSelection();
        root._reveal();
    }
    function _visit(r: var) {
        if (r && r.own === false && r.profileId && r.id) root.otherProfileTaskClicked(r.id, r.profileId);
    }
    AppMenu {
        id: otherMenu
        objectName: "list-profile-menu"
        property var rowData: null
        AppMenuItem {
            objectName: "list-open-profile"
            text: I18n.t("taskList.openOther").arg(otherMenu.rowData ? otherMenu.rowData.profile : "")
            onTriggered: root._visit(otherMenu.rowData)
        }
        AppMenuItem {
            text: I18n.t("taskcard.copyId")
            onTriggered: if (otherMenu.rowData) AppController.copyTaskKey(otherMenu.rowData.key)
        }
    }
    property bool cursorVisible: false
    property string hoveredTaskId: ""
    property string _anchorId: ""
    readonly property bool cardMenuOpen: menuHost.menuOpen || listCi.showing || otherMenu.visible
    readonly property bool dialogOpen: root.cardMenuOpen
    CiPopoverHost { id: listCi }

    function _taskIds() {
        const out = [];
        for (const row of root._rows)
            if (row.kind === "task" && row.own !== false) out.push(row.id);
        return out;
    }
    function _indexOfTask(id) {
        const rows = root._rows;
        for (let i = 0; i < rows.length; i++) {
            const row = rows[i];
            if (row.kind === "task" && row.own !== false && row.id === id) return i;
        }
        return -1;
    }
    property string _spotlightTaskId: ""
    property int _spotlightSeq: 0
    function revealTask(taskId) {
        root.flushPendingSearch();
        root._paused = null;
        if (!root._searching) root._beforeFilter = null;
        const match = root._allRows().find(r => r.kind === "task" && r.own !== false && r.id === taskId);
        if (match && root.isFolded(match.groupId)) root.toggleGroup(match.groupId);
        if (root.groupBy === "tickets" && match && match.parentId && root.collapsedParents[match.parentId])
            root.toggleParent(match.parentId);
        const i = root._indexOfTask(taskId);
        if (i < 0) return;
        list.positionViewAtIndex(i, ListView.Center);
        root._spotlightTaskId = taskId;
        root._spotlightSeq++;
    }
    function clearCursor() {
        root._other = null;
        root._anchorId = "";
        root.cursorTaskId = "";
        root.cursorVisible = false;
    }
    // Only the tickets lens has a tree. During search all matches stay
    // expanded, and a parent key on a flat row is just descriptive text.
    readonly property var _ticketBranch: {
        if (root.groupBy !== "tickets" || root._archive || root._searching
                || !root.cursorVisible || !root.cursorTaskId) return null;
        const index = root._indexOfTask(root.cursorTaskId);
        const row = root._rows[index];
        if (!row || row.own === false) return null;
        if (row.parentId) {
            const parent = root._rows[root._indexOfTask(row.parentId)];
            return parent && parent.own !== false && parent.childCount ? { parentId: row.parentId } : null;
        }
        if (!row.childCount) return null;
        if (root.collapsedParents[row.id]) return { foldedId: row.id };
        const child = root._rows[index + 1];
        return child && child.own !== false && child.parentId === row.id ? { firstChildId: child.id } : null;
    }
    function canStepTicket(dx: int): bool {
        const branch = root._ticketBranch;
        return !!branch && (dx < 0 ? !branch.foldedId : dx > 0 && !branch.parentId);
    }
    function stepTicket(dx: int): void {
        if (!root.canStepTicket(dx)) return;
        const branch = root._ticketBranch;
        root._anchorId = "";
        if (dx < 0 && branch.parentId) root.cursorTaskId = branch.parentId;
        else if (dx > 0 && branch.firstChildId) root.cursorTaskId = branch.firstChildId;
        else root.toggleParent(root.cursorTaskId);
        root._reveal();
    }
    function canToggleCursorColumn(): bool {
        return root.sheet ? !!root._ticketBranch
                          : root._groupCount > 1 && root.cursorVisible && (!!root.cursorTaskId || !!root._other);
    }
    function moveCursor(dx, dy) {
        if (dy === 0) return;
        root.flushPendingSearch();
        let rows = root._groupCount ? root._rows.filter(r => r.kind === "task") : root._rows;
        // Only folded groups on screen: j opens the first one rather than
        // doing nothing under a "j k выбор" hint.
        if (rows.length === 0) {
            for (const r of root._allRows()) {
                if (r.kind === "group" && root._folded(r.groupId, r)) {
                    root.toggleGroup(r.groupId);
                    break;
                }
            }
            rows = root._rows.filter(r => r.kind === "task");
        }
        if (!rows.length) return;
        root.cursorVisible = true;
        const at = rows.findIndex(r => root._other
                                   ? r.profileId === root._other.profileId && r.id === root._other.id
                                   : r.own !== false && r.id === root.cursorTaskId);
        root._focusRow(rows[at < 0 ? 0 : Math.max(0, Math.min(rows.length - 1, at + dy))]);
    }
    // Shift + j / k: a range from where it started.
    function extendSelection(dy) {
        root.flushPendingSearch();
        if (root._other) { root.moveCursor(0, dy); return; }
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
        const i = root._other ? root._otherIndex() : root._indexOfTask(root.cursorTaskId);
        if (i >= 0) list.positionViewAtIndex(i, ListView.Contain);
        if (root.cursorTaskId) AppController.markTaskSeen(root.cursorTaskId);
    }
    function keyboardTaskId(): string {
        return !root._other && root.cursorVisible && TaskViewport.showsTask(list, root.cursorTaskId)
            ? root.cursorTaskId : "";
    }
    function _actionCardId() {
        if (root._other) return "";
        // A click remembers where arrows resume, without silently targeting
        // shortcuts at a row whose focus ring is no longer visible.
        const cursor = root.keyboardTaskId();
        if (cursor) return cursor;
        if (AppController.selectionCount === 1) return AppController.selectedTaskIds[0];
        return TaskViewport.showsTask(list, root.hoveredTaskId) ? root.hoveredTaskId : "";
    }
    function openCursor() {
        if (root._other) { root._visit(root._other); return; }
        if (!root.cursorTaskId || root._indexOfTask(root.cursorTaskId) < 0) { root.moveCursor(0, 1); return; }
        root.taskClicked(root.cursorTaskId);
    }
    function toggleCursorSelection() {
        if (root._other) return;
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
        for (const row of root._allRows())
            if (row.kind === "task" && row.own !== false) ids.push(row.id);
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
    function openCursorCi() {
        if (root._other) return;
        const id = root._actionCardId();
        if (!id) { root.moveCursor(0, 1); return; }
        if (!AppController.ciOf(id).state) return;
        const index = root._indexOfTask(id);
        if (index < 0) return;
        root.cursorTaskId = id;
        root.cursorVisible = true;
        root._reveal();
        list.forceLayout();
        const entry = list.itemAtIndex(index);
        if (entry) listCi.openAt(entry, id);
    }
    function openCursorMenu() {
        if (root._other) {
            root._reveal();
            list.forceLayout();
            const anchor = list.itemAtIndex(root._otherIndex());
            otherMenu.rowData = root._other;
            otherMenu.popup(anchor || root, Theme.spLg, anchor ? anchor.height : Theme.spLg);
            return;
        }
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
    function openTaskMenu(id, at) {
        menuHost.taskId = id;
        menuHost.anchorItem = root;
        menuHost.releaseMenu();
        if (at) menuHost.contextMenu().popup(root, at.x, at.y);
        else menuHost.popup();
    }
    // z a: fold the group the cursor is in.
    function toggleCursorColumn() {
        const i = root._other ? root._otherIndex() : root._indexOfTask(root.cursorTaskId);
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
                text: I18n.t("list.taskHeader")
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
            onHeightChanged: if (height > 0 && (root._paused || (root._beforeFilter && !root._searching)))
                                 Qt.callLater(root._restorePlace)
            Layout.fillWidth: true
            Layout.fillHeight: root.taskCount > 0
            // Rows and headers sit inset from the query bar's edge (R3-034).
            Layout.leftMargin: Theme.pagePadX
            Layout.rightMargin: Theme.pagePadX
            // Quiet rows keep to a reading width (Q-List: 900 px, DG-032).
            Layout.maximumWidth: Style.fills || root.modern ? -1 : Theme.px(900)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            // Passing the maps as the model eagerly converts every entry
            // back to Qt. Only the delegates on screen need their row.
            model: root._rows.length
            cacheBuffer: 400
            reuseItems: true
            ScrollBar.vertical: ThinScrollBar {}
            // Room under the last row for the selection bar, which covered
            // half of it (A5-25).
            footer: Item { width: 1; height: Theme.sp2xl + (AppController.selectionCount > 0 ? Theme.px(42) + Theme.sp2xl : 0) }
            TapHandler { onTapped: { AppController.clearSelection(); root.clearCursor(); } }

            delegate: Loader {
                id: row
                required property int index
                // A shrinking result can invalidate an index before the
                // delegate is pooled. Never keep its old task actionable.
                readonly property var modelData: root._rows[row.index] || ({ id: "", key: "", title: "", own: false })
                readonly property bool isGroup: row.modelData.kind === "group"
                readonly property bool hasChildren: !!row.modelData.childCount
                readonly property bool nested: !!row.modelData.parentId
                readonly property bool showParent: root.modern && !row.nested && !!row.modelData.parentKey
                readonly property string taskId: row.modelData.id || ""
                readonly property bool elsewhere: !row.isGroup && row.modelData.own === false
                readonly property var dependencies: !row.isGroup && !root._archive && !row.elsewhere && row.taskId
                    ? Planning.summary(row.taskId) : ({})
                readonly property string returnKey: row.elsewhere || !row.taskId ? "" : "task:" + row.taskId
                // A tracker task's sync facts, for its mark (R3-144); only a
                // own row (this profile) can be one.
                readonly property var _task: row.modelData.kind === "task" && row.modelData.own !== false
                    ? AppController.taskById(row.modelData.id) : null
                readonly property var ticket: row._task ? (row._task.ticket || ({})) : ({})
                width: list.width
                property bool liveRow: false
                function _arrive() {
                    const r = row.modelData;
                    if (r.kind === "task" && r.own !== false && root._fresh[r.id]) { row.opacity = 0; rowFade.restart(); }
                    else { rowFade.stop(); row.opacity = 1; }
                }
                // A new filter of the same length updates existing delegates
                // in place, without a ListView reuse event.
                onModelDataChanged: if (row.liveRow) row._arrive()
                Component.onCompleted: { row.liveRow = true; row._arrive(); }
                ListView.onPooled: { row.liveRow = false; rowFade.stop(); }
                ListView.onReused: { row.liveRow = true; row._arrive(); }
                NumberAnimation { id: rowFade; target: row; property: "opacity"; to: 1; duration: Theme.durPop; easing.type: Theme.easeEnter }
                HoverHandler {
                    id: rowHover
                    enabled: row.liveRow && !row.isGroup
                    readonly property string currentId: row.modelData.own !== false ? (row.modelData.id || "") : ""
                    onCurrentIdChanged: if (hovered) root.hoveredTaskId = currentId
                    onHoveredChanged: {
                        if (hovered) root.hoveredTaskId = currentId;
                        else if (root.hoveredTaskId === currentId) root.hoveredTaskId = "";
                    }
                }
                // A pooled delegate can change kind. Only its current content
                // participates in layout, focus, accessibility and model lookups.
                sourceComponent: row.isGroup ? row.groupContent : row.taskId ? row.taskContent : null
                readonly property real measured: row.item ? (row.item as Item).implicitHeight : 0
                height: row.isGroup ? row.measured + (row.index === 0 ? Theme.spLg : Theme.sp2xl) + Theme.spMd
                                    : root.modern ? Math.max(Theme.px(root.roomy ? 53 : 46),
                                                 Math.ceil(row.measured) + 2 * Theme.spSm)
                                    : Math.max(Theme.px(36), Math.ceil(row.measured) + Theme.spSm)

                // ── a group ──
                readonly property Component groupContent: Item {
                    implicitHeight: groupHead.implicitHeight
                    Item {
                        id: groupHead
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: Theme.spMd
                        anchors.leftMargin: root._rowInset
                        implicitHeight: headRow.implicitHeight
                        readonly property bool folded: row.isGroup && root._folded(row.modelData.groupId, row.modelData)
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
                }

                // ── a task ──
                readonly property Component taskContent: Rectangle {
                    id: taskRow
                    objectName: "list-row"
                    implicitHeight: taskCells.implicitHeight
                    readonly property bool cursored: root.cursorVisible && (row.elsewhere
                        ? !!root._other && root._other.id === row.taskId && root._other.profileId === row.modelData.profileId
                        : !!row.taskId && root.cursorTaskId === row.taskId)
                    readonly property bool selected: !row.elsewhere && AppController.selectionCount > 0 && AppController.isTaskSelected(row.taskId)
                    radius: root.sheet ? 0 : Theme.radiusMd
                    topLeftRadius: root.sheet && row.index === 0 ? Theme.cardRadius : radius
                    topRightRadius: topLeftRadius
                    bottomLeftRadius: root.sheet && row.index === list.count - 1 ? Theme.cardRadius : radius
                    bottomRightRadius: bottomLeftRadius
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
                        visible: (root.modern || Style.chipFill) && !taskRow.cursored && !taskRow.selected && row.index < list.count - 1
                    }
                    SpotlightPulse {
                        objectName: "list-row-spotlight"
                        radius: Theme.radiusMd
                        showBar: true
                        pulseSeq: !row.isGroup && !row.elsewhere && root._spotlightTaskId === row.taskId ? root._spotlightSeq : 0
                    }
                    RowLayout {
                        id: taskCells
                        // Over the row's MouseArea, so "вернуть" takes its own click.
                        z: 1
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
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
                                y: Math.round((parent.height - taskRow.height) / 2)
                                height: row.modelData.lastChild ? Math.ceil(taskRow.height / 2) : taskRow.height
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
                            visible: !root.modern || taskRow.selected || taskRow.cursored || !!row.modelData.reminder
                            Layout.preferredWidth: Theme.statusRingSize
                            Layout.preferredHeight: Theme.statusRingSize
                            StatusRing {
                                id: ring
                                visible: !taskRow.selected && !row.modelData.reminder
                                subject: row.taskId
                                category: row.isGroup ? "todo" : (row.modelData.category || "todo")
                            }
                            Icon {
                                objectName: "list-row-reminder"
                                visible: !taskRow.selected && !!row.modelData.reminder
                                anchors.centerIn: parent
                                name: "bell"
                                size: Theme.statusRingSize
                                color: alarmEdit.hovered ? Theme.text : Theme.textMuted
                                Accessible.name: I18n.t("eventLog.src.reminder")
                                ClickArea {
                                    id: alarmEdit
                                    objectName: "list-row-reminder-edit"
                                    readonly property var host: root.Window.window
                                    enabled: !!row.modelData.reminder && !row.elsewhere && !taskRow.selected
                                        && !row.modelData.archived && row.modelData.category !== "done"
                                        && typeof alarmEdit.host?.openScheduleFor === "function"
                                    shortcutId: "task.schedule"
                                    label: enabled ? TaskDates.reminderAction(row.modelData.remindAt, AppController.today, row.modelData.title) : ""
                                    onActivated: alarmEdit.host.openScheduleFor([row.taskId], "scheduled", row)
                                }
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
                        Item {
                            // Align keys across a mixture of local and remote
                            // rows. Never add a guessed provider to a local task.
                            visible: root.modern && !row.isGroup && (root.keyWidth > 0 || !!ticketLogo.provider)
                            Layout.preferredWidth: ticketLogo.implicitWidth
                            Layout.preferredHeight: ticketLogo.implicitHeight
                            TicketSource {
                                id: ticketLogo
                                anchors.centerIn: parent
                                visible: provider.length > 0
                                provider: String(row.modelData.provider || "")
                            }
                        }
                        GridLayout {
                            id: titleCell
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            columns: root.stackKey ? 1 : 2
                            columnSpacing: Theme.spMd
                            rowSpacing: Theme.sp2xs
                            TaskKeyText {
                                objectName: "list-row-key"
                                visible: (root.modern || Style.chipFill) && !root._archive && Workspace.listCol("key")
                                         && (!root.modern || list.width >= Theme.px(420))
                                availableWidth: root.keyWidth || Theme.px(!root.modern ? 68 : root.stackKey ? 260 : 195)
                                Layout.preferredWidth: root.keyWidth || Math.min(implicitWidth, availableWidth)
                                Layout.minimumWidth: 0
                                Layout.fillWidth: root.stackKey
                                fullKey: row.isGroup ? "" : String(row.modelData.key || "")
                                color: Theme.textMuted
                                font.pixelSize: root.wide ? Theme.fsSm : Theme.fsXs
                                HoverHandler { id: keyHover }
                                ToolTip.visible: keyHover.hovered && (abbreviated || truncated)
                                ToolTip.text: fullKey
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: Theme.sp2xs
                                Text {
                                    objectName: "list-row-title"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    maximumLineCount: root.modern ? 2 : 1
                                    wrapMode: root.modern ? Text.Wrap : Text.NoWrap
                                    HoverHandler { id: titleHover }
                                    ToolTip.visible: titleHover.hovered && truncated
                                    ToolTip.text: text
                                    text: row.isGroup ? "" : row.modelData.title
                                    textFormat: Text.PlainText
                                    color: rowMark.gone || root._archive ? Theme.textMuted : Theme.text
                                    font.strikeout: rowMark.gone
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    font.weight: row.hasChildren ? Theme.fwTitle : root._archive ? Theme.fwBody : root.modern ? Theme.fwTitle : Theme.fwTaskTitle
                                    elide: Text.ElideRight
                                }
                                Loader {
                                    active: !!row.dependencies.waits || !!row.dependencies.blocks
                                    visible: active
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    sourceComponent: DependencyCaption {
                                        objectName: "list-dependencies"
                                        showShortcut: false
                                        tabStop: false
                                        summary: row.dependencies
                                        onActivated: {
                                            if (typeof hostWindow?.showTaskDependencies === "function") hostWindow.showTaskDependencies(row.taskId);
                                            else root.taskClicked(row.taskId);
                                        }
                                    }
                                }
                                Text {
                                    id: parentLabel
                                    objectName: "list-row-parent"
                                    ClickArea {
                                        objectName: "list-parent-link"
                                        enabled: row.showParent && !row.elsewhere
                                        label: parentLabel.text
                                        tip: parentLabel.text
                                        onActivated: {
                                            const links = AppController.trackerRelations(row.taskId);
                                            relatedIssue.start(row.taskId, links.parent || links.epic);
                                        }
                                    }
                                    visible: row.showParent || (!!row.modelData.reminder && !root.showDate
                                        && !root._archive && Workspace.listCol("date"))
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: row.showParent ? "↳ " + row.modelData.parentKey + (row.modelData.parentTitle ? " · " + row.modelData.parentTitle : "")
                                        : row.modelData.reminder ? TaskDates.reminderText(row.modelData.remindAt, AppController.today) : ""
                                    color: Theme.textMuted
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                    elide: Text.ElideRight
                                }
                            }
                        }
                        // A merge / pull request's two dots (dogfood 2026-10-20 item 9).
                        MrDots {
                            id: listDots
                            objectName: "list-row-mr"
                            Layout.alignment: Qt.AlignVCenter
                            task: row._task
                            inspectable: true
                            onInspectRequested: listCi.openAt(listDots, row.taskId)
                        }
                        TrackerMark {
                            id: rowMark
                            objectName: "list-row-mark"
                            Layout.maximumWidth: Math.min(Theme.px(320), list.width * 0.18)
                            elide: Text.ElideRight
                            taskId: row.elsewhere ? "" : row.taskId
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
                                visible: !root.stackKey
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
                                HoverHandler { id: statusHover; enabled: parent.truncated }
                                ToolTip.visible: statusHover.hovered && truncated
                                ToolTip.text: text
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
                            readonly property bool urgent: !!dates && dates.due && !row.modelData.archived && row.modelData.category !== "done"
                            HoverHandler { id: datesHover }
                            ToolTip.visible: datesHover.hovered && dates !== null
                            ToolTip.text: dates ? dates.full : ""
                            Text {
                                objectName: "list-row-date"
                                width: parent.width
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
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
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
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
                        // Reserve this space before hover so that the date, status and
                        // title stay put when the mouse crosses the row.
                        Item {
                            visible: row.elsewhere && root.wide && !root._archive
                            Layout.preferredWidth: root.actionSpace
                            Layout.preferredHeight: Theme.px(22)
                            Icon {
                                anchors.centerIn: parent
                                name: "chevron-right"
                                size: Theme.fsMd
                                color: taskRow.cursored || rowHover.hovered ? Theme.text : Theme.textDim
                            }
                            HoverHandler { id: otherHover }
                            ToolTip.visible: otherHover.hovered
                            ToolTip.text: I18n.t("taskList.openOther").arg(row.modelData.profile || "")
                        }
                        Row {
                            id: rowQuickActions
                            objectName: "list-row-actions"
                            visible: root.wide && !root._archive && !row.isGroup && !row.elsewhere && row.taskId.length > 0
                            Layout.preferredWidth: root.actionSpace
                            Layout.minimumWidth: root.actionSpace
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
                                        TaskTimer.request(row.Window.window, row.taskId, true);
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
                                    label: I18n.t(IntegrationActivity.taskCompletionKey(row.modelData,
                                        !!row._task && AppController.statusCategory(row._task.status || "") === "done", false))
                                    onActivated: AppController.toggleDone([row.taskId])
                                }
                            }
                        }
                        // The archive's main action on the current row (DG-161,
                        // X-Oth-Archive-People): "вернуть", the same restore as
                        // the task menu. No key hint: no key is bound to it.
                        Text {
                            objectName: "list-row-restore"
                            readonly property bool shown: root._archive && !row.isGroup && !row.elsewhere && !!row.modelData.archived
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
                            if (row.elsewhere) {
                                root._focusRow(row.modelData);
                                if (mouse.button === Qt.RightButton || (mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) {
                                    otherMenu.rowData = row.modelData;
                                    otherMenu.popup(row, mouse.x, mouse.y);
                                } else root._visit(row.modelData);
                                return;
                            }
                            if (mouse.button === Qt.RightButton) {
                                root.openTaskMenu(row.taskId, row.mapToItem(root, mouse.x, mouse.y));
                                return;
                            }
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
                        + (row.modelData.reminder ? " · " + I18n.t("today.reminder") + " " + TaskDates.reminderText(row.modelData.remindAt, AppController.today) : "")
                        + (row.elsewhere ? " · " + I18n.t("taskList.openOther").arg(row.modelData.profile) : "")
                    Accessible.onPressAction: {
                        if (row.elsewhere) root._visit(row.modelData);
                        else if (!row.isGroup) root.taskClicked(row.taskId);
                    }
                }
            }
        }

        // Nothing matches the query: say so, once, in the middle (X-Err-Empty).
        Item { visible: root.taskCount === 0; Layout.fillHeight: true }
        EmptyState {
            objectName: "list-empty"
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.max(0, Math.min(root.width - 2 * Theme.spXl, Theme.px(440)))
            visible: root.taskCount === 0
            title: root.nothingFound ? I18n.t("view.empty.noMatchFor").arg(root.filterLabel)
                 : root._onlyCompleted ? I18n.t("list.empty.allDone")
                 : root._archivedOnly ? I18n.t("board.empty.archivedTitle") : I18n.t("list.empty")
            // Where the filter would find something (A3-13).
            hint: root.nothingFound && root.groupBy !== "profile" && !root.activePriorities.length
                ? AppController.matchesElsewhere(root.searchText)
                : root.hiddenByDefault > 0 && !root._doneElsewhere ? I18n.count(root.hiddenByDefault, "list.empty.hiddenDone") : ""
            lineButton: true
            primaryAction: !root.nothingFound && !root._onlyCompleted && !root._archivedOnly
            line: I18n.t(root.nothingFound ? "query.resetFilters"
                       : root._onlyCompleted ? "list.empty.showDone"
                       : root._archivedOnly ? "filter.showArchived" : "keys.row.newTask")
            shortcutId: root.nothingFound || root._onlyCompleted ? "" : root._archivedOnly ? "view.archive" : "task.new"
            keyHint: root.nothingFound ? "Esc" : I18n.shortcut(shortcutId)
            onLineActivated: {
                if (root.nothingFound) root.resetFilterRequested();
                else if (root._onlyCompleted) root.showDoneRequested();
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
            visible: Style.keyHints && root.taskCount > 0 && AppController.selectionCount === 0
                     && (root.roomy || root.cursorVisible)
            implicitHeight: hintRow.implicitHeight > 0 ? hintRow.implicitHeight + 2 * (root.roomy ? Theme.spLg : Theme.spSm) : 0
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
                        visible: root.roomy || ["list.hint.move", "list.hint.open", "list.hint.keys"].includes(String(hint.modelData[1]))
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
        if (!due && !plan && !r.reminder) return null;
        const today = AppController.today;
        const alarm = r.reminder ? TaskDates.reminderText(r.remindAt, today) : "";
        const alarmLabel = r.reminder ? I18n.t("eventLog.src.reminder") + " · " + alarm : "";
        if (!due && !plan)
            return { due: false, days: 0, first: alarm, second: "", full: alarmLabel };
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
            second: second ? I18n.t("list.plan").arg(dateText(r.when, r.whenHasTime)) : alarm,
            full: I18n.t(label).arg(full(when, timed))
                + (second ? "\n" + I18n.t("list.plan").arg(full(r.when, r.whenHasTime)) : "")
                + (alarmLabel ? "\n" + alarmLabel : "")
        };
    }
}
