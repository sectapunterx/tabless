// Tracker writes are opt-in, per tracker (APP-243), and a card the tracker is
// read-only for says so (APP-204). The C++ side — what is and is not sent —
// is covered by test_tracker_writes.cpp against a fake tracker.
import QtQuick
import QtQuick.Controls
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "TrackerWrites"
    when: windowShown
    visible: true
    width: 900
    height: 1400

    Item { id: host; anchors.fill: parent }

    Component {
        id: cardComp
        TaskCard { width: 360 }
    }

    property string savedSettings: ""
    function init() {
        savedSettings = AppController.appSettingsJson;
        // The profile persists between runs: start from "nothing switched on".
        AppController.appSettingsJson = "{}";
    }
    function cleanup() {
        AppController.appSettingsJson = savedSettings;
    }

    function find(root, name) {
        if (!root) return null;
        if (root.objectName === name) return root;
        const kids = root.children || [];
        for (let i = 0; i < kids.length; i++) {
            const r = find(kids[i], name);
            if (r) return r;
        }
        return null;
    }

    // Mark trackers connected: their settings rows show only then (DG-093).
    function connect(ids) {
        const s = JSON.parse(AppController.appSettingsJson || "{}");
        s.integrations = s.integrations || ({});
        for (const id of ids) s.integrations[id] = Object.assign({}, s.integrations[id], { connected: true });
        AppController.appSettingsJson = JSON.stringify(s);
    }

    function makeCard(ticketFields, taskFields) {
        const ticket = Object.assign({ provider: "gitea", key: "#5", url: "https://gitea.example.com/a/b/issues/5" },
                                     ticketFields);
        const task = Object.assign({ id: "tw-card-5", title: "Mine", desc: "", priority: "P2", status: "prog",
                                     labels: [], ticket: ticket }, taskFields || {});
        const o = cardComp.createObject(host, { task: task });
        verify(o !== null);
        return o;
    }

    // ── Settings → Integrations: one switch per tracker that can be written ──
    function test_every_writable_tracker_has_its_own_switch_off_by_default() {
        const catalog = AppController.integrationCatalog();
        connect(catalog.map((c) => c.id));
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { anchors.fill: parent }', host);
        sv.activeSection = "integrations";
        let writable = 0;
        for (let i = 0; i < catalog.length; i++) {
            const id = catalog[i].id;
            let card = null;
            sv.pickedTracker = id;
            tryVerify(function () { card = find(sv, "int-card-" + id); return card !== null; }, 2000, id + " card");
            tryVerify(function () { return card.visible; }, 1000);
            // "Запись в <tracker>": выключено | включено (DG-093).
            const sw = find(card, "int-write-status-" + id);
            const comments = find(card, "int-write-comments-" + id);
            verify(comments !== null);
            compare(comments.visible, catalog[i].writesComments === true);
            const create = find(card, "int-write-create-" + id);
            compare(create.visible, catalog[i].createsTickets === true);
            compare(comments.value, "off");
            verify(sw !== null, id + " has no write row");
            compare(sw.visible, catalog[i].writesStatus === true, id + ": write row shown on the wrong tracker");
            if (!sw.visible) continue;
            ++writable;
            compare(sw.value, "off", id + " starts switched on");
            verify(sw.label.indexOf(catalog[i].name) >= 0, id + ": the label does not name the tracker");
            verify(sw.hint.length > 0, id + " has no hint");
            // On / off is a switch at the row's right (mockup 21).
            verify(sw.asSwitch, id + ": no way to switch it on");
            verify(find(sw, "int-write-status-" + id + "-switch") !== null, id + ": the row draws no switch");
        }
        compare(writable, 5, "GitHub, GitLab, Gitea, Forgejo and Jira");
    }

    function test_switch_turns_on_only_its_own_tracker() {
        connect(["gitlab"]);
        const sv = createTemporaryQmlObject('import TodoCpp; SettingsView { anchors.fill: parent }', host);
        sv.activeSection = "integrations";
        let card = null;
        sv.pickedTracker = "gitlab";
        tryVerify(function () { card = find(sv, "int-card-gitlab"); return card !== null; }, 2000);
        const sw = find(card, "int-write-status-gitlab");
        const comments = find(card, "int-write-comments-gitlab");
        comments.clicked();
        tryCompare(comments, "value", "on");
        compare(sw.value, "off");
        comments.clicked();
        tryCompare(comments, "value", "off");
        sw.clicked();
        tryVerify(function () { return AppController.trackerWriteEnabled("gitlab"); }, 1000, "picking on did not switch it on");
        compare(AppController.trackerWriteProviders, ["gitlab"]);
        tryVerify(function () { return sw.value === "on"; }, 1000);
        sw.clicked();
        tryVerify(function () { return !AppController.trackerWriteEnabled("gitlab"); }, 1000);
    }

    function test_strings_exist_in_both_languages() {
        const keys = ["settings.integrations.writeStatus", "settings.trk.write.hint",
                      "settings.trk.writeComments.hint", "settings.trk.writeContent.hint", "settings.trk.writeCreate.hint",
                      "settings.trk.writeReviews.hint", "settings.trk.writeRequestReview.hint", "settings.trk.writeCi.hint",
                      "settings.trk.writeReadState.hint", "settings.trk.writeWorklog.hint", "trackerAccount.consequences",
                      "taskcard.trackerStatus", "taskcard.outOfScope.noSync",
                      "taskcard.unsent", "taskcard.unsent.tip", "taskcard.sendPush", "taskcard.discardPush",
                      "ticket.trackerStatus", "tracker.readOnly.open", "tracker.readOnly.archive",
                      "tracker.confirm.title", "tracker.confirm.body", "tracker.confirm.send", "tracker.writeNotice.open"];
        for (let i = 0; i < keys.length; ++i) {
            verify(I18n.dict.en[keys[i]] !== undefined, keys[i] + " missing in en");
            verify(I18n.dict.ru[keys[i]] !== undefined, keys[i] + " missing in ru");
        }
    }

    // ── The card ──
    function test_unsent_move_with_writes_off_says_not_sent() {
        const card = makeCard({ syncState: "queued", unsynced: true, queued: true });
        verify(findChild(card, "tc-mark").text.indexOf(I18n.t("taskcard.mark.unsent")) >= 0);
        verify(findChild(card, "tc-mark").tip.indexOf(I18n.t("taskcard.unsent.tip")) === 0);
        card.destroy();
        // The next sync can check this move and ask for confirmation.
        AppController.setTrackerWriteEnabled("gitea", true);
        const on = makeCard({ syncState: "queued", unsynced: true, queued: true });
        verify(findChild(on, "tc-mark").text.indexOf(I18n.t("taskcard.mark.waiting")) >= 0);
        on.destroy();
    }

    function test_menu_routes_unsent_moves_to_the_missing_grant_or_to_review() {
        function sendLabel(menu) {
            for (let i = 0; i < menu.count; ++i) {
                const item = menu.itemAt(i);
                if (item && item.objectName === "tc-menu-send-push") return item.text;
            }
            return "";
        }
        const card = makeCard({ syncState: "queued", unsynced: true, queued: true });
        const menu = card.contextMenu();
        compare(menu.pushRoute, "int-write-status-gitea");
        compare(sendLabel(menu), I18n.t("taskcard.statusAccess"));
        verify(menu.canDropPush);
        card.releaseMenu();
        card.destroy();
        AppController.setTrackerWriteEnabled("gitea", true);
        const writable = makeCard({ syncState: "queued", unsynced: true, queued: true });
        const live = writable.contextMenu();
        compare(live.pushRoute, "retry");
        compare(sendLabel(live), I18n.t("taskcard.sendPush"));
        writable.releaseMenu();
        writable.destroy();
        const archived = makeCard({provider:"redmine",syncState:"queued",unsynced:true,queued:true});
        compare(archived.contextMenu().pushRoute, "");
        compare(findChild(archived, "tc-mark").action, "");
        archived.releaseMenu();
        archived.destroy();
        const pushing = makeCard({syncState:"pushing",unsynced:true});
        const pending = pushing.contextMenu();
        compare(pending.pushRoute, "");
        verify(!pending.canDropPush);
        pushing.releaseMenu();
        pushing.destroy();
        const synced = makeCard({ syncState: "synced" });
        const m2 = synced.contextMenu();
        compare(m2.pushRoute, "");
        verify(!m2.canDropPush);
        synced.releaseMenu();
        synced.destroy();
    }

    function test_the_trackers_stage_is_in_the_tooltip_not_on_the_card() {
        const card = makeCard({ syncState: "synced", remoteStatus: "closed", remoteColumn: "done" }, { status: "prog" });
        verify(card.hoverDetails.indexOf(I18n.t("taskcard.trackerStatus").arg("closed")) >= 0,
               "the tracker's status is not told");
        verify(!findChild(card, "tc-mark").visible, "a local move reads as out of step");
        card.destroy();
        // In the column the tracker has: nothing to say.
        const same = makeCard({ syncState: "synced", remoteStatus: "closed", remoteColumn: "done" }, { status: "done" });
        verify(same.hoverDetails.indexOf(I18n.t("taskcard.trackerStatus").arg("closed")) < 0);
        same.destroy();
    }

    function test_out_of_scope_card_is_locked_only_while_writes_are_on() {
        const off = makeCard({ syncState: "synced", outOfScope: true });
        verify(!off._statusLocked, "locked with nothing written");
        off.destroy();
        AppController.setTrackerWriteEnabled("gitea", true);
        const on = makeCard({ syncState: "synced", outOfScope: true });
        verify(on._statusLocked);
        verify(on.hoverDetails.indexOf(I18n.t("taskcard.outOfScope.noSync")) >= 0, "the tooltip does not say why");
        on.destroy();
    }

    // ── "Send anyway?" ──
    function test_confirm_dialog_defaults_to_cancel() {
        const dlg = createTemporaryQmlObject('import TodoCpp; TrackerPushConfirmDialog { }', host);
        dlg.ask("tw-none", "WEB-5", "Fix it", "Jira", "In Review", "Done");
        tryCompare(dlg, "opened", true);
        // Whose ticket it is, and the question (X/N-Dlg-Conflict, R2-033).
        verify(dlg.fact.indexOf("WEB-5") >= 0 && dlg.fact.indexOf("Jira") >= 0,
               "the dialog does not name the issue and the tracker: " + dlg.fact);
        compare(dlg.title, I18n.t("tracker.notMine.outside").arg("Jira"));
        const cancel = findChild(dlg.contentItem, "trackerPushConfirmCancel");
        tryVerify(function () { return cancel.activeFocus; }, 1000, "Cancel is not the default");
        keyClick(Qt.Key_Return);
        tryCompare(dlg, "visible", false);
        // Esc cancels too.
        dlg.ask("tw-none", "WEB-5", "Fix it", "Jira", "In Review", "Done");
        tryCompare(dlg, "opened", true);
        keyClick(Qt.Key_Escape);
        tryCompare(dlg, "visible", false);
    }

    // ── Two actions on one toast: "Open in tracker" / "Archive" ──
    function test_toast_carries_two_actions() {
        const t = createTemporaryQmlObject('import TodoCpp; Toast { anchors.fill: parent }', host);
        let ran = "";
        t.showWithActions("WEB-5 is no longer in your filter", [
            { label: "Open", fn: function () { ran = "open"; } },
            { label: "Archive", fn: function () { ran = "archive"; } }
        ], 10, "warning");
        let second = null;
        tryVerify(function () { second = find(t, "toast-action-2"); return second !== null && second.visible; }, 1000);
        second.activated();
        compare(ran, "archive");
        compare(t.count, 0, "the toast stayed after its action");
    }

    Component {
        id: markApi
        QtObject {
            property string activeProfileId: "work"
            property string owner: "account-a"
            property var appSettings: ({integrations:{jira:{connected:true,profileId:"work"}}})
            property var disabledTrackers: []
            property bool activeConnection: true
            property bool writing: true
            property string result: ""
            property var task: ({id:"task",title:"Устранить таймаут после смены VPN",archived:false,
                ticket:{provider:"jira",project:"PAY",key:"PAY-211",url:"https://issues.example.test/browse/PAY-211",gone:true}})
            signal activeProfileChanged()
            function taskById(id) { return task; }
            function taskInput(id, field) { return {taskId:id,owner:owner,kind:task.ticket.review ? "review" : "issue",address:task.ticket.url || task.id}; }
            function trackerStatusKey(id) { return JSON.stringify([activeProfileId,owner,id,task.ticket.url,task.status]); }
            function trackerWriteEnabled(provider) { return writing; }
            function openExternalLink(url) { result = "open-" + url; }
            function taskTrackerConnection(id) { return {active:activeConnection}; }
            function trackerSettingsRequested(provider, row) { result = provider + "|" + row; }
            function keepGoneTicketLocally(id) { result = "local-" + id; }
            function setArchived(id, archived) { result = "archive-" + id; }
            function retryTrackerPush(id) { result = "retry-" + id; }
        }
    }
    function makeMark() {
        const mark = createTemporaryQmlObject('import QtQuick; import TodoCpp; TrackerMark { width: 120; elide: Text.ElideRight }', host);
        mark.api = createTemporaryObject(markApi, host);
        mark.taskId = "task";
        mark.ticket = mark.api.task.ticket;
        mark.trackerName = "Jira";
        return mark;
    }

    function test_failed_move_toast_rechecks_profile_account_grant_and_current_column() {
        const api = createTemporaryObject(markApi, host);
        api.task.ticket = Object.assign({}, api.task.ticket, {gone:false,unsynced:true});
        api.task.status = "prog";
        const actions = () => IntegrationActivity.failedMoveActions(api, "task");
        const retry = actions();
        compare(retry.length, 1);
        compare(retry[0].label, I18n.t("sync.retry"));
        api.activeProfileId = "other";
        retry[0].fn();
        api.activeProfileId = "work";
        api.owner = "account-b";
        retry[0].fn();
        api.owner = "account-a";
        api.activeConnection = false;
        retry[0].fn();
        api.activeConnection = true;
        api.task.status = "done";
        retry[0].fn();
        api.task.status = "prog";
        api.writing = false;
        retry[0].fn();
        compare(api.result, "");
        const grant = actions();
        compare(grant[0].label, I18n.t("taskcard.statusAccess"));
        grant[0].fn();
        compare(api.result, "jira|int-write-status-jira");
        api.writing = true;
        api.result = "";
        grant[0].fn();
        compare(api.result, "");
        const t = createTemporaryQmlObject('import TodoCpp; Toast { anchors.fill: parent }', host);
        t.showWithActions("PAY-211", actions(), 10, "error");
        tryVerify(() => !!find(t, "toast-action"));
        find(t, "toast-action").activated();
        compare(api.result, "retry-task");
        api.task.ticket.unsynced = false;
        compare(actions().length, 0);
    }

    function test_refused_review_move_cannot_open_or_archive_a_different_account() {
        const api = createTemporaryObject(markApi, host);
        api.task.ticket = Object.assign({}, api.task.ticket, {review:true,gone:false});
        const url = api.task.ticket.url;
        const actions = IntegrationActivity.readOnlyMoveActions(api, "task", url);
        compare(actions.length, 2);
        api.owner = "other";
        actions[0].fn();
        actions[1].fn();
        api.owner = "account-a";
        api.task.ticket.url = url + "-moved";
        actions[0].fn();
        actions[1].fn();
        compare(api.result, "");
        api.task.ticket.url = url;
        actions[0].fn();
        compare(api.result, "open-" + url);
        actions[1].fn();
        compare(api.result, "archive-task");
        api.task.ticket.url = "";
        compare(IntegrationActivity.readOnlyMoveActions(api, "task", "").length, 1);
    }

    function test_missing_ticket_offers_local_or_archive_and_rechecks_account() {
        const mark = makeMark();
        const action = findChild(mark, "tracker-mark-action");
        verify(action && action.activeFocusOnTab);
        action.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        tryVerify(() => !!mark.review && mark.review.opened);
        verify(mark.review.eyebrow.includes("PAY-211"));
        keyClick(Qt.Key_Escape);
        tryVerify(() => !mark.review);
        compare(mark.api.result, "");
        action.activated();
        tryVerify(() => !!mark.review && mark.review.opened);
        mark.api.owner = "other";
        findChild(mark.review, "tracker-mark-keep").clicked();
        tryVerify(() => !mark.review);
        compare(mark.api.result, "");
        action.activated();
        tryVerify(() => !!mark.review && mark.review.opened);
        findChild(mark.review, "tracker-mark-archive").clicked();
        tryVerify(() => !mark.review);
        compare(mark.api.result, "archive-task");
    }

    function test_status_link_checks_current_ticket_and_never_grants_write_access() {
        const mark = makeMark();
        const move = Object.assign({}, mark.ticket, {gone:false,unsynced:true,queued:false});
        mark.ticket = move;
        mark.activate();
        compare(mark.api.result, "", "the model is still on the missing card");
        mark.api.task.ticket = move;
        mark.activate();
        compare(mark.api.result, "jira|int-write-status-jira");
        verify(!mark.writeOn);
        mark.writeOn = true;
        mark.activate();
        compare(mark.api.result, "retry-task");
        const queued = Object.assign({}, move, {queued:true, syncState:"queued"});
        mark.api.task.ticket = queued;
        mark.ticket = queued;
        mark.api.result = "";
        mark.activate();
        compare(mark.api.result, "retry-task");
        mark.api.activeConnection = false;
        mark.activate();
        compare(mark.api.result, "jira|int-connection-jira");
        mark.api.activeConnection = true;
        mark.api.disabledTrackers = ["jira"];
        mark.activate();
        compare(mark.api.result, "jira|int-enable-jira");
        mark.api.disabledTrackers = [];
        mark.api.appSettings = {integrations:{jira:{connected:true,profileId:"other"}}};
        mark.activate();
        compare(mark.api.result, "jira|int-profile-jira");
        mark.api.appSettings = {integrations:{jira:{connected:true,profileId:"work"}}};
        mark.api.result = "";
        mark.api.task.ticket = Object.assign({}, move, {url:"https://second.example.test/browse/PAY-211"});
        mark.activate();
        compare(mark.api.result, "");
    }

    function test_generic_source_icon_keeps_the_provider_name() {
        const source = createTemporaryQmlObject('import TodoCpp; TicketSource { provider:"forgejo" }', host);
        compare(source.name, "link");
        compare(source.label, AppController.providerBadges.forgejo.name);
        source.provider = "jira";
        compare(source.name, "jira");
        compare(source.label, "Jira");
    }
}
