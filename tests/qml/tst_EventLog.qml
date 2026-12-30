// The event log (APP-187) and a sync's news toast (APP-180) in the real
// Main.qml: Ctrl+Shift+L opens the log, an entry takes the user to what it is
// about, and "Show" on a sync's toast filters the board to that batch.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "EventLog"
    when: windowShown

    property var win: null
    property string savedSettings: ""

    function initTestCase() {
        tc.savedSettings = AppController.appSettingsJson;
        const comp = Qt.createComponent("qrc:/qt/qml/TodoCpp/qml/Main.qml");
        tryCompare(comp, "status", Component.Ready, 5000);
        verify(comp.status === Component.Ready, comp.errorString());
        tc.win = comp.createObject(null);
        verify(tc.win !== null);
        tc.win.width = 1456;
        tc.win.height = 939;
        AppController.resetAllShortcuts();
        wait(1200);   // splash
        tc.win.requestActivate();
        AppController.currentView = "board";
        tryVerify(function () { return tc.win.activeViewItem() !== null; }, 3000);
        wait(100);
    }

    function cleanupTestCase() {
        AppController.appSettingsJson = tc.savedSettings;
        if (tc.win) tc.win.destroy();
        tc.win = null;
    }

    function init() {
        const log = tc.win._eventLog;
        if (log && log.opened) log.close();
        const t = toast();
        if (t) t.clear();
        AppController.currentView = "board";
        tc.win.searchText = "";
        tc.win.focusActiveView();
        wait(20);
    }

    function typeName(o) {
        const s = String(o);
        const i = s.indexOf("(");
        return i > 0 ? s.slice(0, i) : s;
    }
    function popup(prefix) {
        if (prefix === "EventLogDialog") return tc.win.ensureEventLog();
        const cd = tc.win.contentData;
        for (let i = 0; i < cd.length; i++) {
            const o = cd[i];
            if (o && o.opened !== undefined && o.open !== undefined && typeName(o).indexOf(prefix) === 0) return o;
        }
        return null;
    }
    function find(root, pred) {
        if (!root) return null;
        if (pred(root)) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = find(kids[i], pred);
            if (r) return r;
        }
        if (root.contentItem && root.contentItem !== root) return find(root.contentItem, pred);
        return null;
    }
    function toast() {
        return find(tc.win.contentItem, function (it) { return it.maxVisible !== undefined && it.showWithAction !== undefined; });
    }

    function test_shortcut_is_in_the_catalog() {
        compare(AppController.shortcutFor("log.open"), "Ctrl+Shift+L");
    }

    function test_inbox_is_distinct_from_the_session_log() {
        const log = popup("EventLogDialog");
        log.showInbox();
        tryCompare(log, "opened", true);
        compare(log.tab, "inbox");
        const panel = findChild(log.contentItem, "action-inbox");
        verify(!!panel);
        compare(panel.filter, "active");
        verify(!!findChild(panel, "inbox-list"));
        log.close();
        tryCompare(log, "opened", false);
        log.showNow();
        tryCompare(log, "opened", true);
        compare(log.tab, "all");
        log.close();
    }

    function test_inbox_find_and_context_menu_follow_the_item_through_refresh() {
        const log = popup("EventLogDialog");
        log.showInbox();
        tryCompare(log, "opened", true);
        const panel = log.currentInbox;
        const stamp = "2026-11-27T18:35:12Z";
        compare(panel.remoteDate(stamp), I18n.fmtDateTime(new Date(stamp), "dayMonthYear"));
        compare(panel.remoteDate("not-a-date"), "");
        compare(panel.remoteDate(""), "");
        const a = { id:"a", revision:"a1", kind:"ci", state:"failed", place:"deploy", provider:"gitlab",
                    title:"Worker rollout", ref:"!204", at:new Date(), read:false, project:"core/payments" };
        const b = { id:"b", revision:"b1", kind:"comments", actor:"Elina", provider:"jira", title:"Retry",
                    ref:"PAY-117", at:new Date(), read:true, url:"https://jira.example.test/browse/PAY-117" };
        panel.items = [a, b];
        const list = findChild(panel, "inbox-list");
        const search = findChild(panel, "inbox-review-search");
        panel.focusFirst();
        tryCompare(list, "count", 2);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        tryVerify(() => search.activeFocus);
        search.text = "204 GITLAB";
        tryCompare(list, "count", 1);
        keyClick(Qt.Key_Escape);
        tryCompare(list, "count", 2);
        verify(log.opened);
        keyClick(Qt.Key_Down);
        tryVerify(() => list.activeFocus);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_F10, Qt.ShiftModifier);
        const menu = findChild(panel, "inbox-actions");
        tryVerify(() => menu.opened);
        compare(menu.liveEntry.id, "b");
        verify(!findChild(menu, "inbox-action-github").visible);
        verify(findChild(menu, "inbox-action-unreadHere").visible);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !menu.visible);
        verify(log.opened);
        const first = findChild(list, "inbox-row-0");
        mouseClick(first, 46, 16, Qt.RightButton);
        tryVerify(() => menu.opened);
        compare(menu.liveEntry.id, "a");
        panel.items = [b, a];
        tryCompare(list, "currentIndex", 1);
        compare(menu.liveEntry.id, "a");
        panel.items = [b, Object.assign({}, a, { revision: "a2" })];
        tryVerify(() => !menu.visible);
        verify(log.opened);
        log.close();
    }

    function test_inbox_keeps_the_project_while_removing_host_and_duplicate_ref() {
        const log = popup("EventLogDialog");
        log.showInbox();
        tryCompare(log, "opened", true);
        const panel = log.currentInbox;
        const ci = {id:"c", revision:"c1", provider:"gitlab", kind:"ci", state:"failed",
                    project:"acme/api", title:"acme/api!81 Fix retry", head:"46c531090ac1",
                    url:"https://scm.test/acme/api/-/merge_requests/81", at:new Date()};
        const thread = {id:"r", revision:"n1", provider:"gitlab", kind:"thread", title:"Fix retry",
                        ref:"!81", project:"infra/api", actor:"a", place:"src/file.cpp:19", at:new Date()};
        panel.items = [ci, thread];
        const list = findChild(panel, "inbox-list");
        panel.focusFirst();
        tryCompare(list, "count", 2);
        tryVerify(() => !!list.itemAtIndex(0) && !!list.itemAtIndex(1));
        const first = list.itemAtIndex(0);
        compare(first.titleLine, "Fix retry");
        verify(first.attribution.includes("acme/api !81"));
        verify(!first.attribution.includes("scm.test"));
        verify(first.Accessible.description.includes("scm.test"));
        compare(panel.headline(thread, {text:"Please keep `retry`."}), "Please keep retry.");
        compare(panel.location(thread), "infra/api !81");
        panel.choose(1);
        const height = log.height;
        panel.items = [thread];
        panel.resume();
        tryCompare(list, "currentIndex", 0);
        compare(list.currentItem.attribution, "infra/api !81 · src/file.cpp:19");
        compare(height, log.height);
        compare(panel.location({ref:"repo/name#42", roles:["author"]}), "repo/name #42");
        keyClick(Qt.Key_Right);
        tryCompare(panel, "filter", "reviews");
        panel.switchList("unread");
        panel.switchList("reviews");
        compare(panel.lastQueue, "unread");
        log.close();
    }

    function test_event_log_find_clears_before_escape_closes_the_dialog() {
        AppController.logEvent("error", "missing config ux041");
        AppController.logEvent("warning", "provider ux042", [], "settings:integrations");
        const log = popup("EventLogDialog");
        log.showNow();
        tryCompare(log, "opened", true);
        keyClick(Qt.Key_F, Qt.ControlModifier);
        const query = findChild(log.contentItem, "event-log-search");
        tryVerify(() => query.activeFocus);
        query.text = I18n.t("eventLog.action.open");
        verify(log.entries.some(row => row.message === "provider ux042"));
        verify(!log.entries.some(row => row.message === "missing config ux041"));
        query.text = "ux041";
        compare(log.count, 1);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !query.text);
        verify(log.opened);
        keyClick(Qt.Key_Escape);
        tryVerify(() => !log.visible);
    }

    function test_shortcut_opens_the_log_newest_first() {
        AppController.logEvent("warning", "older probe notice");
        AppController.logEvent("error", "newest probe notice", [], "settings:integrations");
        keyClick(Qt.Key_L, Qt.ControlModifier | Qt.ShiftModifier);
        const log = popup("EventLogDialog");
        verify(log !== null);
        tryCompare(log, "opened", true);
        const first = log.entries[0];
        compare(first.message, "newest probe notice");
        compare(first.kind, "error");
        verify(log.count <= 100);
        // Return opens the current (newest) entry: its place in the app.
        keyClick(Qt.Key_Return);
        tryCompare(log, "opened", false);
        tryCompare(AppController, "currentView", "settings");
    }

    function test_inbox_review_scope_opens_the_selected_tracker() {
        const log = popup("EventLogDialog");
        log.showInbox();
        tryCompare(log, "opened", true);
        const panel = findChild(log.contentItem, "action-inbox");
        verify(!!panel);
        const reviews = findChild(panel, "inbox-filter-reviews");
        verify(!!reviews);
        reviews.clicked();
        compare(panel.filter, "reviews");
        compare(panel.reviews.profile, AppController.activeProfileId);
        const mine = findChild(panel, "inbox-role-author");
        verify(!!mine);
        mine.clicked();
        compare(panel.reviewRole, "author");
        const active = {provider:"github", name:"GitHub", roles:["assignee","reviewer"], active:true};
        const note = panel.reviewScope([active], "author");
        verify(note.text.indexOf("GitHub") >= 0);
        compare(note.providers[0], "github");
        verify(panel.reviewScope([active], "all") !== null);
        compare(panel.reviewScope([active], "reviewed"), null);
        compare(panel.reviewScope([Object.assign({}, active, {roles:["author"]})], "author"), null);
        compare(panel.reviewScope([Object.assign({}, active, {roles:[]})], "author").text,
                I18n.t("inbox.reviewNotEnabled").arg("GitHub"));
        const search = findChild(panel, "inbox-review-search");
        verify(!!search);
        search.text = "missing/PR-0000000000";
        compare(panel.rows.length, 0);
        compare(panel.missingScope, null, "free text filters have their own empty state");
        panel.configureSource("gitlab");
        tryCompare(log, "opened", false);
        tryCompare(AppController, "currentView", "settings");
        tryVerify(() => tc.win.activeViewItem() && tc.win.activeViewItem().pickedTracker === "gitlab", 4000);
    }

    function test_log_undo_never_changes_a_different_step() {
        const d = AppController.newTaskDraft("todo");
        d._isNew = true;
        d.id = "HISTORY-" + Date.now();
        d.title = "Local history test";
        verify(AppController.saveTask(d));
        try {
            AppController.setTaskPriority(d.id, "P0");
            const log = popup("EventLogDialog");
            log.showNow();
            tryCompare(log, "opened", true);
            const list = findChild(log.contentItem, "event-log-list");
            tryVerify(() => list.activeFocus);
            const earlier = log.entries[0];
            compare(log.actionOf(earlier), "undo");
            AppController.setTaskPriority(d.id, "P1");
            const latest = log.entries[0];
            tryCompare(list, "currentIndex", 1);
            compare(log.entries[list.currentIndex].id, earlier.id);
            keyClick(Qt.Key_Return);
            compare(AppController.pendingUndoSerial, latest.undoSerial);
            verify(log.opened);
            compare(log.actionOf(earlier), "");
            compare(log.actionOf(latest), "undo");
            AppController.logEvent("undo", "No target");
            compare(log.actionOf(AppController.eventLog[0]), "");
            log.activateEntry(latest);
            compare(log.actionOf(earlier), "undo");
            compare(log.actionOf(latest), "");
            log.activateEntry(latest);
            compare(AppController.pendingUndoSerial, earlier.undoSerial);
        } finally {
            AppController.deleteTask(d.id);
        }
    }

    function test_entry_without_a_target_stays_put() {
        AppController.logEvent("undo", "untargeted probe " + Date.now());
        const log = popup("EventLogDialog");
        log.showNow();
        tryCompare(log, "opened", true);
        verify(!log.hasTarget(log.entries[0]));
        log.activate(0);
        verify(log.opened, "an entry that leads nowhere closed the log");
        log.close();
    }

    function test_quiet_success_is_not_logged_but_a_qml_failure_is() {
        const before = AppController.eventLog.length;
        tc.win.notice("probe ok " + Date.now(), "success");
        compare(AppController.eventLog.length, before);
        tc.win.notice("probe failed " + Date.now(), "error");
        compare(AppController.eventLog[0].kind, "error");
    }

    function test_sync_news_toast_shows_the_new_cards() {
        const msg = "Jira: 5 new — HT-1 One, HT-2 Two, HT-3 Three, 2 more · 0 updated";
        AppController.syncNews(msg, ["jira-HT-1", "jira-HT-2"]);
        const t = toast();
        tryCompare(t, "count", 1);
        compare(t.message, msg);
        compare(t.actionLabel, I18n.t("sync.show"));
        AppController.currentView = "week";
        const action = find(t, function (it) { return it.objectName === "toast-action"; });
        verify(action !== null);
        mouseClick(action);
        tryCompare(AppController, "currentView", "board");
        // This synthetic batch is not the latest controller pull. Another
        // sync can finish before the user clicks, so keep the exact ids.
        compare(tc.win.searchText, "id:jira-HT-1,jira-HT-2");
    }
}
