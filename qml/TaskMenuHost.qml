pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp
import "TaskFormDraft.js" as Form

// The task's menu, the same in every view (APP-268): the board's cards, the
// list, the calendar, Today. Built on first use and parented to the item it
// opens at, with its status and priority lists. Rows per the heap 2 sheet
// X-Menus-Task, each with its key (keymap.md); a row that cannot run says why.
Item {
    id: host
    readonly property var hostWindow: host.Window.window
    visible: false

    property string taskId: ""
    // The task's map as the views have it; read from AppController when unset.
    property var task: null
    // Where the menu opens from the keyboard, and whose child it is.
    property Item anchorItem: null
    // On the board Return / E act on the card under the cursor.
    property bool boardKeys: false

    signal openRequested()
    // A view can recycle the delegate as the menu is handing focus back.
    // Keep the address of the task the user actually saw, not a row number.
    property var _target: null
    property int _revision: 0
    onTaskIdChanged: {
        host._target = null;
        host.dismissMenus();
    }
    function dismissMenus() {
        if (host.menu) host.menu._openNext = "";
        for (const m of [host.menu, host.priorityList, host.statusList])
            if (m && m.visible) m.close();
    }
    function capture() {
        ++host._revision;
        host._target = Form.context(AppController, host.taskId, "menu");
    }
    function current() {
        return host._target && host._target.task === host.taskId && Form.current(AppController, host._target);
    }
    function afterMenu(action) {
        const target = host._target;
        const win = host.hostWindow;
        if (!target || !win) return;
        Qt.callLater(() => {
            if (!win || !Form.current(AppController, target)) return;
            const id = target.task;
            if (action === "done") AppController.toggleDone([id]);
            else if (action === "dependencies") win.showTaskDependencies(id);
            else if (action === "estimate") win.openCardEstimate(id);
            else if (action === "profile") AppController.requestMoveToProfile([id]);
            else if (action === "delete") win.deleteSelectedAsk(id);
            else win.openScheduleFor([id], action);
        });
    }
    // "Перенести в профиль…": the window's picker, for this task (A5-14),
    // the same one Shift M and Ctrl K open. The menu closes first.
    function moveToProfile() {
        if (!host._target) host.capture();
        host.afterMenu("profile");
    }
    // "Решить конфликт…": the here-vs-tracker dialog, from the keyboard too;
    // the mark's "решить" link was the only way in (A3-9). Made on first use.
    Loader {
        id: conflictLoader
        active: false
        sourceComponent: SyncConflictDialog {
            onClosed: Qt.callLater(() => { conflictLoader.active = false; })
        }
    }
    function openConflict() {
        const t = host.taskId ? AppController.taskById(host.taskId) : host._t;
        if (!t || !t.id) return;
        conflictLoader.active = true;
        const dlg = conflictLoader.item as SyncConflictDialog;
        if (dlg) dlg.showFor(t);
    }
    Component { id: repeatTask; RepeatTaskDialog {} }
    function repeatPlan() {
        const id = host._t && host._t.id ? host._t.id : host.taskId;
        if (!id || !host.Window.window) return;
        const dialog = repeatTask.createObject(host.Window.window.contentItem,
                                             { taskId: id, owner: AppController.activeProfileId }) as RepeatTaskDialog;
        if (dialog) Qt.callLater(dialog.start);
    }
    signal statusPicked(string statusId)

    readonly property var _t: {
        if (host.task) return host.task;
        host._revision;
        return host.taskId ? AppController.taskById(host.taskId) : null;
    }
    readonly property bool _isArchived: !!(host._t && host._t.archived === true)
    readonly property var _ticket: (host._t && host._t.ticket) ? host._t.ticket : ({})
    readonly property bool _isTicket: !!(host._ticket.provider)
    readonly property var _badge: host._isTicket
        ? (AppController.providerBadges[host._ticket.provider] || ({}))
        : ({})
    readonly property bool _writeOn: IntegrationActivity.canPublishStatus(host._ticket)
    readonly property var _account: host.menuOpen && host._isTicket && host.taskId && AppController.appSettingsJson.length >= 0
        ? AppController.taskTrackerConnection(host.taskId) : ({})
    readonly property string _lock: IntegrationActivity.columnLock(host._ticket)
    readonly property bool _hasLink: host._isTicket && !host._account.noSource && !!host._ticket.url
    readonly property string _moveNote: !host._isTicket ? "" : host._lock.length > 0
        ? I18n.t("ticket.fixedColumn") : host._writeOn ? I18n.t("ticket.withReview") : I18n.t("taskmenu.localOnly")
    readonly property bool _isDone: !!(host._t && AppController.statusCategory(host._t.status) === "done")
    // The menu header's key: "APP-109" for a task of our own, "GitHub #482"
    // for a tracker's — the tracker's name before its key (b-15).
    readonly property string copyKey: !host._t ? "" : String(host._ticket.displayKey || host._ticket.key || host._t.id || "")
    function headerKey(): string {
        const name = host._isTicket ? String(host._badge.name || "") : "";
        return (name && host.copyKey ? name + " " : "") + host.copyKey;
    }

    readonly property bool menuOpen: !!(host.menu && host.menu.visible)
        || !!(host.statusList && host.statusList.visible)
        || !!(host.priorityList && host.priorityList.visible)

    // From the keyboard: at the item, on its first action.
    function openMenu() {
        const m = host.contextMenu();
        m.popup(host.anchorItem, Theme.spLg, Math.min(host.anchorItem ? host.anchorItem.height : 0, 28));
        m.currentIndex = 1;
    }
    // At the pointer.
    function popup() { host.contextMenu().popup(); }

    // The context menu is built on the first right-click, not with the card:
    // thirteen menu items per card were most of what a card cost, and the
    // board, the timeline and the archive build a card for every row they
    // show. contextMenu() makes it (once per card), releaseMenu() lets it go —
    // a recycled list delegate calls that when it is pooled.
    property var menu: null
    function contextMenu() {
        host.capture();
        if (!host.menu) {
            host.menu = taskMenuComponent.createObject(host.anchorItem || host);
            host.menu.subMenuRequested.connect(host.openSubMenu);
            host.menu.pushActionRequested.connect(host.runPushAction);
        }
        // The keys its rows show (APP-166), as they stand when it opens.
        host.menu.editKey = "board.open";
        host.menu.archiveKey = !host._isArchived ? "board.archive" : "";
        host.menu.pushRoute = IntegrationActivity.statusAction(AppController, host.taskId, host._ticket, host._writeOn);
        host.menu.canDropPush = host._isTicket && !!host._ticket.unsynced && host._ticket.syncState !== "pushing";
        host.menu.pushAddress = host.menu.canDropPush ? AppController.trackerStatusKey(host.taskId) : "";
        return host.menu;
    }
    function runPushAction(send) {
        if (!host.current() || !host.menu || !host.menu.pushAddress || host._ticket.syncState === "pushing"
            || host.menu.pushAddress !== AppController.trackerStatusKey(host.taskId)) return;
        if (send) IntegrationActivity.runStatusAction(AppController, host.taskId, AppController.taskById(host.taskId).ticket,
                                                      host._writeOn, host.menu.pushRoute);
        else AppController.discardTrackerPush(host.taskId);
    }
    // The status and priority lists are built the same way, on first use.
    property var statusList: null
    property var priorityList: null
    function statusMenu() {
        if (!host.statusList) {
            host.statusList = statusMenuComponent.createObject(host.anchorItem || host);
            host.statusList.back.connect(() => host.backToMenu("status"));
            host.statusList.picked.connect(sid => {
                if (!host.current() || host._lock || AppController.taskById(host.taskId).status === sid) return;
                const id = host.taskId;
                host.statusPicked(sid);
                AppController.moveTaskTo(id, sid, "");
            });
        }
        return host.statusList;
    }
    function priorityMenu() {
        if (!host.priorityList) {
            host.priorityList = priorityMenuComponent.createObject(host.anchorItem || host);
            host.priorityList.back.connect(() => host.backToMenu("priority"));
        }
        return host.priorityList;
    }
    // The status or priority list at the card, on the task's current value,
    // so an Enter straight away changes nothing.
    function openSubMenu(which) {
        if (!host._target) host.capture();
        if (!host.current()) return;
        const sub = which === "status" ? host.statusMenu() : host.priorityMenu();
        sub.popup(host.anchorItem, Theme.spLg, Math.min(host.anchorItem ? host.anchorItem.height : 0, 28));
        let cur = -1;
        if (host._t && which === "status") {
            // The rows are reordered (Done last, a separator before it), so
            // find the current column's row by its id.
            for (let i = 0; i < sub.count; i++) {
                const it = sub.itemAt(i);
                if (it && it.modelData && it.modelData.id === host._t.status) { cur = i; break; }
            }
            sub.currentIndex = cur >= 0 ? cur : 1;
            return;
        }
        if (host._t)
            cur = ["P0", "P1", "P2", "P3"].indexOf(host._t.priority);
        // Row 0 is "‹ back".
        sub.currentIndex = Math.max(0, cur) + 1;
    }
    // Left in a list: the card menu again, on the row the list came from.
    function backToMenu(which) {
        host.openMenu();
        const name = which === "status" ? "tc-menu-status" : "tc-menu-priority";
        for (let i = 0; i < host.menu.count; i++) {
            const it = host.menu.itemAt(i);
            if (it && it.objectName === name) { host.menu.currentIndex = i; break; }
        }
    }
    function releaseMenu() {
        host.dismissMenus();
        host._target = null;
        for (const k of ["menu", "statusList", "priorityList"]) {
            if (!host[k]) continue;
            host[k].destroy();
            host[k] = null;
        }
    }
    Component {
        id: taskMenuComponent
    AppMenu {
        id: taskMenu
        objectName: "tc-menu"
        // Set by contextMenu(): the catalogue ids of Return and E on the board.
        property string editKey: ""
        property string archiveKey: ""
        // A move that never reached the tracker (APP-243): send or drop it.
        // Set by contextMenu(), like the keys above.
        property string pushRoute: ""
        property string pushAddress: ""
        property bool canDropPush: false
        signal pushActionRequested(bool send)
        // Only a menu that has been built and is open needs these signals.
        readonly property Connections profileWatch: Connections {
            target: AppController
            enabled: host.menuOpen
            function onActiveProfileChanged() { host.dismissMenus(); }
        }
        readonly property Connections taskWatch: Connections {
            target: AppController.tasks
            enabled: host.menuOpen
            function onModelReset() { host.dismissMenus(); }
            function onRowsRemoved() { if (!host.current()) host.dismissMenus(); }
            function onDataChanged() {
                if (!host.current()) host.dismissMenus();
                else ++host._revision;
            }
        }
        // The context line (X-Menus-Task): the key and the title; a
        // tracker's task names its tracker too, "GitHub #482 · …" (b-15).
        AppMenuHeader {
            labelElide: Text.ElideRight
            text: host._t ? (host.headerKey() + " · " + host._t.title) : ""
        }
        AppMenuItem {
            objectName: "tc-menu-edit"
            text: I18n.t("taskmenu.open"); onTriggered: host.openRequested()
            // Return as the sheets write it: ↵.
            keyText: taskMenu.editKey.length > 0
                ? I18n.shortcut(taskMenu.editKey).replace(/^(Return|Enter)$/, "↵") : ""
        }
        // A tracker's task: "Открыть в GitHub" right under "Открыть"
        // (X-Menus-Task, R3-046).
        AppMenuItem {
            objectName: "tc-menu-open"
            visible: host._hasLink
            height: visible ? implicitHeight : 0
            shortcutId: "task.openExternal"
            text: I18n.t("taskcard.openIn").arg(host._badge.name || host._ticket.provider || "")
            onTriggered: AppController.openTaskExternal(host.taskId)
        }
        // Done in one action (APP-268); on a done task it puts it back. A
        // tracker card with writes off is done here only, and says so.
        AppMenuItem {
            objectName: "tc-menu-done"
            readonly property int unfinished: host._revision >= 0 && !host._isDone && host.taskId
                ? AppController.unfinishedSteps(host.taskId) : 0
            text: I18n.t(IntegrationActivity.taskCompletionKey(host._t, host._isDone, false))
            shortcutId: "task.done"
            enabled: !host._lock
            note: !host._isDone && !host._lock && unfinished > 0
                ? I18n.count(unfinished, "taskdoc.stepsLeft") : host._isTicket && !host._isDone && !host._writeOn && !host._lock
                    ? "" : host._moveNote
            noteTip: IntegrationActivity.columnHint(host._ticket, host._account)
            onTriggered: host.afterMenu("done")
        }
        AppMenuSeparator {}
        // A tracker's task: "Мой приоритет ›, Мой срок…, Запланировать…"
        // in that order (X-Menus-Task); a task of Tabless's own starts with
        // "Запланировать…". The rows trade places by name, so whichever is
        // shown answers to the one objectName.
        AppMenuItem {
            objectName: host._isTicket ? "tc-menu-priority" : "tc-menu-priority-ticket"
            visible: host._isTicket
            height: visible ? implicitHeight : 0
            text: I18n.t("taskmenu.myPriority")
            listProvider: () => host.priorityMenu()
            onTriggered: taskMenu._openNext = "priority"
        }
        AppMenuItem {
            objectName: host._isTicket ? "tc-menu-schedule-own" : "tc-menu-schedule"
            visible: !host._isTicket
            height: visible ? implicitHeight : 0
            shortcutId: "task.schedule"
            text: I18n.t(host._t?.reminder ? "taskmenu.reminderTime" : "taskmenu.schedule")
            enabled: !host._isDone
            note: host._isDone ? I18n.t("taskmenu.why.done") : ""
            onTriggered: host.afterMenu("scheduled")
        }
        AppMenuItem {
            objectName: "tc-menu-due"
            shortcutId: "task.due"
            text: host._isTicket ? I18n.t("taskmenu.myDue") : I18n.t("taskmenu.due")
            onTriggered: host.afterMenu("due")
        }
        AppMenuItem {
            objectName: "tc-menu-estimate"
            visible: !host._isArchived && !host._isDone && !host._t?.reminder
                     && typeof host.hostWindow?.openCardEstimate === "function"
            height: visible ? implicitHeight : 0
            text: I18n.t("plan.estimate")
            onTriggered: host.afterMenu("estimate")
        }
        AppMenuItem {
            objectName: "tc-menu-dependencies"
            visible: !host._isArchived && !host._isDone && !host._t?.reminder
                     && typeof host.hostWindow?.showTaskDependencies === "function"
            height: visible ? implicitHeight : 0
            text: I18n.t("plan.dependencies")
            keyText: host.boardKeys && host._revision >= 0 && Planning.label(Planning.summary(host.taskId)) ? "Alt" : ""
            onTriggered: host.afterMenu("dependencies")
        }
        AppMenuItem {
            objectName: host._isTicket ? "tc-menu-schedule" : "tc-menu-schedule-ticket"
            visible: host._isTicket
            height: visible ? implicitHeight : 0
            shortcutId: "task.schedule"
            text: I18n.t("taskmenu.schedule")
            enabled: !host._isDone
            note: host._isDone ? I18n.t("taskmenu.why.done") : ""
            onTriggered: host.afterMenu("scheduled")
        }
        // Status and priority without opening the editor (UX-26). Each opens
        // its own list at the item, so the keyboard can walk it too.
        // The list opens once this menu has finished closing. Opened straight
        // from the row, it came up while this menu's close was still handing
        // focus back to the board: the board kept the keys, and the list sat
        // open without them until another popup's close gave it focus back and
        // a stray Enter picked P0 (PERA-1).
        property string _openNext: ""
        signal subMenuRequested(string which)
        onClosed: {
            const which = taskMenu._openNext;
            taskMenu._openNext = "";
            if (which) taskMenu.subMenuRequested(which);
        }
        AppMenuItem {
            objectName: host._isTicket ? "tc-menu-priority-own" : "tc-menu-priority"
            visible: !host._isTicket
            height: visible ? implicitHeight : 0
            text: I18n.t("taskmenu.priority")
            listProvider: () => host.priorityMenu()
            onTriggered: taskMenu._openNext = "priority"
        }
        // A personal move and time tracking are available wherever the
        // same card opens, including issues on read-only sources.
        AppMenuItem {
            objectName: "tc-menu-status"
            enabled: !host._lock
            text: I18n.t(host._isTicket ? "ticket.myColumn" : "taskmenu.move")
            note: host._moveNote
            noteTip: IntegrationActivity.columnHint(host._ticket, host._account)
            listProvider: () => host.statusMenu()
            onTriggered: taskMenu._openNext = "status"
        }
        AppMenuItem {
            objectName: "tc-menu-timer"
            shortcutId: "task.timer"
            text: host._t && host._t.isTiming ? I18n.t("taskcard.stopTimer") : I18n.t("taskcard.startTimer")
            onTriggered: {
                if (!host._t) return;
                TaskTimer.request(host.Window.window, host._t.id, true);
            }
        }
        AppMenuSeparator { objectName: "tc-menu-ticketSep"; visible: host._isTicket }
        AppMenuSeparator { visible: !host._isTicket }
        AppMenuItem {
            objectName: "tc-menu-copyid"
            shortcutId: "task.copyId"
            text: I18n.t("taskcard.copyId")
            enabled: host.copyKey.length > 0
            onTriggered: if (host.copyKey) AppController.copyTaskKey(host.copyKey)
        }
        AppMenuItem {
            objectName: "tc-menu-copylink"
            visible: host._hasLink
            height: visible ? implicitHeight : 0
            shortcutId: "task.copyLink"
            text: I18n.t("taskcard.copyLink")
            onTriggered: { AppController.copyToClipboard(String(host._ticket.url || "")); AppController.showToast(I18n.t("md.link.copied")); }
        }
        // "Обновить из GitHub": the tracker's copy now, not at the next sync.
        AppMenuItem {
            objectName: "tc-menu-refresh"
            visible: host._isTicket && !host._account.missing
            readonly property string sourceRow: host.menuOpen && visible
                ? IntegrationActivity.sourceRow(AppController, host._ticket.provider || "", host._account) : ""
            height: visible ? implicitHeight : 0
            text: sourceRow ? IntegrationActivity.connectionAction(sourceRow)
                : I18n.t("taskmenu.refreshFrom").arg(host._badge.name || host._ticket.provider || "")
            onTriggered: {
                const provider = String(host._ticket.provider || "");
                const account = AppController.taskTrackerConnection(host.taskId);
                if (!provider || account.missing) return;
                const row = IntegrationActivity.sourceRow(AppController, provider, account);
                if (row) AppController.trackerSettingsRequested(provider, row);
                else AppController.syncProvider(provider);
            }
        }
        AppMenuItem {
            objectName: "tc-menu-resolve"
            visible: host._isTicket && !!host._ticket.conflict
            height: visible ? implicitHeight : 0
            text: I18n.t("taskmenu.resolveConflict")
            onTriggered: host.openConflict()
        }
        // A move that never reached the tracker: send it (after Tabless checks
        // the issue) or drop it and keep the column here only (APP-243).
        AppMenuItem {
            objectName: "tc-menu-send-push"
            visible: !!taskMenu.pushRoute
            height: visible ? implicitHeight : 0
            text: IntegrationActivity.statusActionLabel(taskMenu.pushRoute)
            onTriggered: taskMenu.pushActionRequested(true)
        }
        AppMenuItem {
            objectName: "tc-menu-discard-push"
            visible: taskMenu.canDropPush
            height: visible ? implicitHeight : 0
            text: I18n.t("taskcard.discardPush")
            onTriggered: taskMenu.pushActionRequested(false)
        }
        AppMenuItem {
            objectName: "tc-menu-git-context"
            visible: !!AppController.focusedRepo
            height: visible ? implicitHeight : 0
            text: I18n.t("git.context.title")
            onTriggered: AppController.showGitContext()
        }
        AppMenuItem {
            objectName: "tc-menu-branch"
            visible: !!(host._t && host._t.id)
            height: visible ? implicitHeight : 0
            shortcutId: "task.createBranch"
            text: I18n.t("taskmenu.createBranch")
            onTriggered: if (host._t && host._t.id) AppController.createBranchForTask(host._t.id)
        }
        AppMenuItem {
            objectName: "tc-menu-copybranch"
            visible: !!(host._t && host._t.id)
            height: visible ? implicitHeight : 0
            readonly property bool _has: !!(host._t && host._t.branch && String(host._t.branch).length > 0)
            shortcutId: _has ? "task.copyBranch" : ""
            text: I18n.t("taskcard.copyBranch")
            enabled: _has
            note: _has ? "" : I18n.t("taskmenu.why.noBranch")
            onTriggered: if (_has) { AppController.copyToClipboard(host._t.branch); AppController.showToast(I18n.t("settings.theme.copied")); }
        }
        AppMenuSeparator {}
        AppMenuItem {
            objectName: "tc-menu-repeat"
            text: I18n.t("repeatTask.action")
            onTriggered: host.repeatPlan()
        }
        // To another profile (A5-14). A tracker card stays in the profile
        // whose integration pulled it: its sheet has no such row, and Shift M
        // on one says why.
        AppMenuItem {
            objectName: "tc-menu-move-profile"
            readonly property bool _one: (AppController.profiles || []).length < 2
            visible: !host._isTicket
            height: visible ? implicitHeight : 0
            text: I18n.t("taskmenu.moveProfile")
            shortcutId: "task.moveProfile"
            enabled: !_one
            note: _one ? I18n.t("moveProfile.why.one") : ""
            onTriggered: host.moveToProfile()
        }
        AppMenuItem {
            objectName: "tc-menu-archive"
            visible: !host._isTicket
            height: visible ? implicitHeight : 0
            text: host._isArchived ? I18n.t("taskcard.unarchive") : I18n.t("taskcard.archive")
            shortcutId: taskMenu.archiveKey
            onTriggered: AppController.setArchived(host.taskId, !host._isArchived)
        }
        // A tracker's task leaves Tabless, not the tracker: "Hide from Tabless".
        AppMenuItem {
            objectName: "tc-menu-delete"
            danger: true
            text: host._isTicket ? I18n.t("taskmenu.hide") : I18n.t("common.delete")
            shortcutId: host._isTicket ? "" : "selection.deleteSel"
            noteTip: host._isTicket ? I18n.t("taskmenu.why.trackerDelete") : ""
            onTriggered: host.afterMenu("delete")
        }
    }
    }

    Component {
        id: statusMenuComponent
    AppMenu {
        id: statusMenu
        objectName: "tc-status-menu"
        backOnLeft: true
        // A row was picked; statusMenu() moves the task.
        signal picked(string statusId)
        // "‹ Column": back to the task's menu, like ← and Esc (APP-279).
        AppMenuItem {
            objectName: "tc-status-back"
            isBack: true
            text: "‹ " + I18n.t("taskmenu.column")
            onTriggered: statusMenu.goBack()
        }
        // The columns in order, the Done-stage ones last after a separator,
        // "Готово" with its key d (X-Menus-Task, R3-044). No number keys are
        // drawn; a digit still picks a column while the list is open.
        readonly property var _ordered: {
            const all = AppController.statuses || [];
            const open = all.filter(st => AppController.statusCategory(st.id) !== "done");
            const done = all.filter(st => AppController.statusCategory(st.id) === "done");
            return open.concat(done);
        }
        readonly property int _firstDone: {
            for (let i = 0; i < statusMenu._ordered.length; i++)
                if (AppController.statusCategory(statusMenu._ordered[i].id) === "done") return i;
            return -1;
        }
        property var _sep: null
        Component { id: statusSepComponent; AppMenuSeparator { objectName: "tc-status-doneSep" } }
        Instantiator {
            model: statusMenu._ordered
            delegate: AppMenuItem {
                required property var modelData
                required property int index
                readonly property bool isDoneStage: index === statusMenu._firstDone
                text: modelData.name
                // The current one says "сейчас", no check (X-Menus-Task).
                note: !!(host._t && host._t.status === modelData.id) ? I18n.t("taskmenu.now") : ""
                // A column by its number while the list is open.
                number: index < 9 ? index + 1 : 0
                shortcutId: isDoneStage ? "task.done" : ""
            }
            onObjectAdded: (index, object) => {
                const fd = statusMenu._firstDone;
                if (fd >= 0 && index >= fd) {
                    if (index === fd) {
                        if (!statusMenu._sep) statusMenu._sep = statusSepComponent.createObject(statusMenu.contentItem);
                        statusMenu.insertItem(index + 1, statusMenu._sep);
                    }
                    statusMenu.insertItem(index + 2, object);
                } else {
                    statusMenu.insertItem(index + 1, object);
                }
                object["triggered"].connect(() => statusMenu.picked(object["modelData"].id));
            }
            onObjectRemoved: (index, object) => {
                statusMenu.removeItem(object);
                if (statusMenu._sep && index === 0) {
                    statusMenu.removeItem(statusMenu._sep);
                    statusMenu._sep.destroy();
                    statusMenu._sep = null;
                }
            }
        }
    }
    }

    Component {
        id: priorityMenuComponent
    AppMenu {
        id: priorityMenu
        objectName: "tc-priority-menu"
        backOnLeft: true
        AppMenuItem {
            objectName: "tc-priority-back"
            isBack: true
            text: "‹ " + (host._isTicket ? I18n.t("taskmenu.myPriority") : I18n.t("taskmenu.priority"))
            onTriggered: priorityMenu.goBack()
        }
        Instantiator {
            model: ["P0", "P1", "P2", "P3"]
            delegate: AppMenuItem {
                required property string modelData
                required property int index
                text: modelData === "P0" ? "P0 · " + I18n.t("taskmenu.urgent") : modelData
                // Bold paints P0 red 600 and P1 amber (N-Menus-Task, R3-043).
                labelColor: Style.urgency && (modelData === "P0" || modelData === "P1") ? Theme.priorityInk(modelData) : "transparent"
                labelWeight: Style.urgency && modelData === "P0" ? Theme.fwHeading : Theme.fwBody
                note: !!(host._t && host._t.priority === modelData) ? I18n.t("taskmenu.now") : ""
                // 1–4, the same keys as on the cursor (keymap.md).
                shortcutId: "task.priority" + index
                number: index + 1
                onTriggered: if (host.current() && AppController.taskById(host.taskId).priority !== modelData)
                    AppController.setTaskPriority(host.taskId, modelData)
            }
            onObjectAdded: (index, object) => priorityMenu.insertItem(index + 1, object)
            onObjectRemoved: (index, object) => priorityMenu.removeItem(object)
        }
    }
    }
}
